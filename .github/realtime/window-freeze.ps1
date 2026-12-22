#requires -Version 5.1
# One-off (Engineering, 2026-12-22), GitHub's machines only. On 2 of 14 starts YUMRAM's window stopped a few seconds after
# the start while its background part went on. This starts YUMRAM several times and says for each start whether the window
# went on, and if not, which line of YUMRAM it is waiting in (read with PowerShell's own debugging connection).
# -Zip: the YUMRAM zip to test. Nothing is shared: "Share my game results" is answered No in the settings used here.
param([Parameter(Mandatory=$true)][string]$Zip,[Parameter(Mandatory=$true)][string]$Row,[Parameter(Mandatory=$true)][string]$Out,[int]$Starts=3,[int]$WatchSeconds=75)
$ErrorActionPreference='Stop'
if([string]$env:GITHUB_ACTIONS -ne 'true'){ throw 'This runs only on a GitHub Actions machine, never on a PC.' }
[void](New-Item -ItemType Directory -Path $Out -Force)
$report=Join-Path $Out 'report.txt'
function Say([string]$Text){ $line='[{0}] {1} | {2}' -f (Get-Date -Format 'HH:mm:ss'),$Row,$Text; Write-Host $line; Add-Content -LiteralPath $report -Value $line -Encoding UTF8 }

function Get-WaitingLines([int]$ProcessId){
    # The PowerShell call stack of every runspace in that process.
    $rs=$null; $ps=$null
    try{
        $ci=New-Object System.Management.Automation.Runspaces.NamedPipeConnectionInfo -ArgumentList $ProcessId
        $ci.OpenTimeout=15000
        $rs=[runspacefactory]::CreateRunspace($ci); $rs.Open()
        $ps=[powershell]::Create(); $ps.Runspace=$rs
        [void]$ps.AddScript({
            foreach($r in @(Get-Runspace)){
                $frames=@(); try{ $frames=@($r.Debugger.GetCallStack() | ForEach-Object { '{0} ({1})' -f $_.FunctionName,$_.GetScriptLocation() }) }catch{ $frames=@('not readable: '+$_.Exception.Message) }
                if($frames.Count){ 'runspace {0} {1}: {2}' -f $r.Id,$r.RunspaceAvailability,($frames -join ' < ') }
            }
        })
        $h=$ps.BeginInvoke()
        if(-not $h.AsyncWaitHandle.WaitOne(20000)){ return @('no answer in 20 s') }
        return @($ps.EndInvoke($h) | ForEach-Object { [string]$_ })
    }catch{ return @('not readable: '+$_.Exception.Message) }
    finally{ if($ps){ try{ $ps.Dispose() }catch{} }; if($rs){ try{ $rs.Dispose() }catch{} } }
}

$dir=Join-Path $Out 'app'
Expand-Archive -LiteralPath $Zip -DestinationPath $dir -Force
$exe=@(Get-ChildItem -LiteralPath $dir -Recurse -Filter 'YUMRAM.exe' | Select-Object -First 1)[0]
$root=$exe.DirectoryName
$cfg=[ordered]@{ElevationMode='Never';UpdateCheckEnabled=$false;CommunityEndpoint5287=$true;CommunityOneSwitch5289=$true;CommunityShareResults=$false;CommunityShareAsked=$true}
[IO.File]::WriteAllText((Join-Path $root 'config.json'),($cfg | ConvertTo-Json),(New-Object Text.UTF8Encoding $false))
$logFile=Join-Path $root 'YUMRAM.log'
$desktop=@(Get-Process explorer -ErrorAction SilentlyContinue | Sort-Object StartTime | Select-Object -First 1)
Say ('machine {0}, {1} processors, desktop started {2}' -f [Environment]::OSVersion.Version,[Environment]::ProcessorCount,$(if($desktop.Count){'{0:N0} s ago' -f ((Get-Date)-$desktop[0].StartTime).TotalSeconds}else{'not found'}))

$frozen=0
foreach($n in 1..$Starts){
    $before=0; if(Test-Path -LiteralPath $logFile){ $before=@(Get-Content -LiteralPath $logFile).Count }
    $age=$(if($desktop.Count){[int]((Get-Date)-$desktop[0].StartTime).TotalSeconds}else{-1})
    Start-Process -FilePath $exe.FullName -WorkingDirectory $root | Out-Null
    $app=$null; $sw=[Diagnostics.Stopwatch]::StartNew()
    while($sw.Elapsed.TotalSeconds -lt 60 -and $null -eq $app){
        Start-Sleep 1
        $app=@(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { [string]$_.CommandLine -like "*$root*YUMRAM.ps1*" } | Select-Object -First 1)[0]
    }
    if($null -eq $app){ Say ('start {0}: YUMRAM did not start' -f $n); continue }
    Start-Sleep $WatchSeconds
    $new=@(Get-Content -LiteralPath $logFile | Select-Object -Skip $before)
    $guard=@($new | Where-Object { $_ -match 'Ransomware guard on' }).Count   # the window starts it 20 s after YUMRAM
    $p=Get-Process -Id $app.ProcessId -ErrorAction SilentlyContinue
    $answers=$(if($p){ [string]$p.Responding }else{ 'process gone' })
    $first=@(Get-WaitingLines $app.ProcessId); Start-Sleep 4; $second=@(Get-WaitingLines $app.ProcessId)
    $stuck=($guard -eq 0 -or $answers -ne 'True'); if($stuck){ $frozen++ }
    Say ('start {0}: {1} | {2} s after the desktop | window answers {3} | 20 s step done {4} | last log line: {5}' -f $n,$(if($stuck){'FROZEN'}else{'went on'}),$age,$answers,($guard -gt 0),$(if($new.Count){$new[-1]}else{'none'}))
    foreach($l in $first){ Say ('   A {0}' -f $l) }
    foreach($l in $second){ Say ('   B {0}' -f $l) }
    foreach($x in @(Get-CimInstance Win32_Process | Where-Object { [string]$_.CommandLine -like "*$root*" -or [string]$_.ExecutablePath -like "$root*" })){ try{ Stop-Process -Id $x.ProcessId -Force }catch{} }
    Start-Sleep 5
}
Say ('RESULT: {0} of {1} starts frozen' -f $frozen,$Starts)
if(Test-Path -LiteralPath $logFile){ Copy-Item -LiteralPath $logFile -Destination (Join-Path $Out 'YUMRAM.log') -Force }
exit 0
