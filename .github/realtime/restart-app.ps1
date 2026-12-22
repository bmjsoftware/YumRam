#requires -Version 5.1
# One-off (Engineering, 2026-12-22), GitHub's machines only: does "Restart YUMRAM" bring YUMRAM and its ransomware guard back?
#   A  normal window: YUMRAM's own restart function (Restart-YumApp) is called on the window's thread, as the button does.
#   B  stopped window: the window's timer is stopped on purpose and the watchdog is told it has used up its restarts. Then
#      the Security page is opened and its own "Restart YUMRAM" button is pressed. A deliberate state, not a natural one.
# Parts A and B reach into YUMRAM through PowerShell's own debugging connection. Nothing is shared.
param([Parameter(Mandatory=$true)][string]$Zip,[Parameter(Mandatory=$true)][string]$Row,[Parameter(Mandatory=$true)][string]$Out)
$ErrorActionPreference='Stop'
if([string]$env:GITHUB_ACTIONS -ne 'true'){ throw 'This runs only on a GitHub Actions machine, never on a PC.' }
[void](New-Item -ItemType Directory -Path $Out -Force)
$report=Join-Path $Out 'report.txt'
function Say([string]$Text){ $line='[{0}] {1} | {2}' -f (Get-Date -Format 'HH:mm:ss'),$Row,$Text; Write-Host $line; Add-Content -LiteralPath $report -Value $line -Encoding UTF8 }
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes

# Runs inside YUMRAM, on a runspace of its own.
$inside={
    param([string]$Do)
    $any=[Reflection.BindingFlags]'Instance,Static,Public,NonPublic'
    $r1=Get-Runspace -Id 1
    $ec=$null; foreach($n in 'ExecutionContext','GetExecutionContext'){ if($null -eq $ec){ $pr=$r1.GetType().GetProperty($n,$any); if($pr){ $ec=$pr.GetValue($r1,$null) } } }
    $ss=$ec.GetType().GetProperty('EngineSessionState',$any).GetValue($ec,$null)
    $yum=$null; $fn=$null
    foreach($scopeName in 'CurrentScope','ScriptScope','GlobalScope'){
        $sc=$ss.GetType().GetProperty($scopeName,$any).GetValue($ss,$null)
        while($null -ne $sc){
            $vars=$sc.GetType().GetProperty('Variables',$any).GetValue($sc,$null); if($null -eq $yum -and $vars.ContainsKey('Yum')){ $yum=$vars['Yum'].Value }
            $fns=$sc.GetType().GetProperty('FunctionTable',$any).GetValue($sc,$null); if($null -eq $fn -and $fns.ContainsKey('Restart-YumApp')){ $fn=$fns['Restart-YumApp'] }
            $sc=$sc.GetType().GetProperty('Parent',$any).GetValue($sc,$null)
        }
    }
    if($null -eq $yum){ 'settings table not found'; return }
    $timer=$yum['UiTimer']; $disp=$timer.Dispatcher
    if($Do -eq 'restart'){
        if($null -eq $fn){ 'Restart-YumApp not found'; return }
        $act=[Management.Automation.LanguagePrimitives]::ConvertTo($fn.ScriptBlock,[Action])
        [void]$disp.BeginInvoke($act,[Windows.Threading.DispatcherPriority]::Normal,[object[]]@()); 'asked for the restart'; return
    }
    if($Do -eq 'stop'){
        $w=$yum['WindowWatch']; if($null -eq $w){ 'the watchdog has not started yet'; return }
        $w.Restarts=99; $timer.Stop(); 'the window''s timer is stopped, the watchdog has no restarts left'; return
    }
}
function Invoke-Inside([int]$ProcessId,[string]$Do){
    $rs=$null; $ps=$null
    try{
        $ci=New-Object System.Management.Automation.Runspaces.NamedPipeConnectionInfo -ArgumentList $ProcessId
        $ci.OpenTimeout=15000
        $rs=[runspacefactory]::CreateRunspace($ci); $rs.Open()
        $ps=[powershell]::Create(); $ps.Runspace=$rs
        [void]$ps.AddScript($inside.ToString()).AddArgument($Do)
        $h=$ps.BeginInvoke()
        if(-not $h.AsyncWaitHandle.WaitOne(30000)){ return 'no answer in 30 s' }
        return ((@($ps.EndInvoke($h) | ForEach-Object { [string]$_ })+@($ps.Streams.Error | Select-Object -First 3 | ForEach-Object { 'error: '+[string]$_ })) -join '; ')
    }catch{ return ('not reachable: '+$_.Exception.Message) }
    finally{ if($ps){ try{ $ps.Dispose() }catch{} }; if($rs){ try{ $rs.Dispose() }catch{} } }
}

$dir=Join-Path $Out 'app'
Expand-Archive -LiteralPath $Zip -DestinationPath $dir -Force
$exe=@(Get-ChildItem -LiteralPath $dir -Recurse -Filter 'YUMRAM.exe' | Select-Object -First 1)[0]
$root=$exe.DirectoryName
$cfg=[ordered]@{ElevationMode='Never';UpdateCheckEnabled=$false;CommunityEndpoint5287=$true;CommunityOneSwitch5289=$true;CommunityShareResults=$false;CommunityShareAsked=$true}
[IO.File]::WriteAllText((Join-Path $root 'config.json'),($cfg | ConvertTo-Json),(New-Object Text.UTF8Encoding $false))
$logFile=Join-Path $root 'YUMRAM.log'
function Get-NewLines([int]$Skip){ if(Test-Path -LiteralPath $logFile){ @(Get-Content -LiteralPath $logFile | Select-Object -Skip $Skip) } }
function Get-App { @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { [string]$_.CommandLine -like "*$root*YUMRAM.ps1*" } | ForEach-Object { [int]$_.ProcessId }) }
function Stop-All { foreach($x in @(Get-CimInstance Win32_Process | Where-Object { [string]$_.CommandLine -like "*$root*" -or [string]$_.ExecutablePath -like "$root*" })){ try{ Stop-Process -Id $x.ProcessId -Force }catch{} }; Start-Sleep 4 }
function Wait-Line([int]$Skip,[string]$Pattern,[int]$Seconds){ $w=[Diagnostics.Stopwatch]::StartNew(); while($w.Elapsed.TotalSeconds -lt $Seconds){ if(@(Get-NewLines $Skip | Where-Object { $_ -match $Pattern }).Count){ return [int]$w.Elapsed.TotalSeconds }; Start-Sleep 1 }; return -1 }
function Start-Fresh {
    $skip=@(Get-NewLines 0).Count
    Start-Process -FilePath $exe.FullName -WorkingDirectory $root | Out-Null
    if((Wait-Line $skip 'Ransomware guard on' 120) -lt 0){ Say 'the guard did not come on after the first start: cannot test'; return 0 }
    $a=@(Get-App); if($a.Count -ne 1){ Say ('{0} copies are running, expected 1: cannot test' -f $a.Count); return 0 }
    return $a[0]
}
# After the press: the old copy is gone, exactly one new copy runs, and its guard is on within 60 seconds.
function Test-After([string]$Part,[int]$Old,[int]$Skip){
    $s=Wait-Line $Skip 'Ransomware guard on' 60
    $now=@(Get-App); $gone=($null -eq (Get-Process -Id $Old -ErrorAction SilentlyContinue))
    foreach($l in @(Get-NewLines $Skip | Select-Object -First 30)){ Say ('   {0} log {1}' -f $Part,([string]$l).Substring(0,[math]::Min(170,([string]$l).Length))) }
    $h=$null; $lock=[Threading.Semaphore]::TryOpenExisting('Local\YUMRAM-RansomGuard',[ref]$h); if($h){ $h.Dispose() }
    $ok=($s -ge 0 -and $gone -and $now.Count -eq 1 -and $now[0] -ne $Old -and $lock)
    Say ('{0}: {1}: guard on again after {2} s, old copy gone {3}, copies running {4}, guard lock held {5}' -f $(if($ok){'PASS'}else{'FAIL'}),$Part,$s,$gone,$now.Count,$lock)
    if(-not $ok){ $script:Failed++ }
}
function Find-Named($From,[string]$Name){ $From.FindFirst([Windows.Automation.TreeScope]::Descendants,(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::NameProperty,$Name))) }
function Get-Window([int]$ProcessId){
    foreach($w in @([Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Children,(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ProcessIdProperty,$ProcessId))))){
        $b=$w.FindFirst([Windows.Automation.TreeScope]::Descendants,(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::AutomationIdProperty,'Security'))); if($b){ return [pscustomobject]@{Win=$w;Btn=$b} }
    }
}
$script:Failed=0
Say ('machine {0}' -f [Environment]::OSVersion.Version)

foreach($round in 1..3){
    $old=Start-Fresh; if($old -eq 0){ $script:Failed++; Stop-All; continue }
    $skip=@(Get-NewLines 0).Count
    Say ('A{0}: {1}' -f $round,(Invoke-Inside $old 'restart'))
    Test-After ('A{0} normal window' -f $round) $old $skip
    Stop-All
}

$old=Start-Fresh
if($old -eq 0){ $script:Failed++ }else{
    Start-Sleep 10
    Say ('B: {0}' -f (Invoke-Inside $old 'stop'))
    Start-Sleep 110   # the page calls the timer stopped after 90 seconds
    $w=Get-Window $old; $btn=$null
    if($null -eq $w){ Say 'B: no window with a Security button found' }else{
        ([Windows.Automation.InvokePattern]$w.Btn.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern)).Invoke()
        $sw=[Diagnostics.Stopwatch]::StartNew()
        while($sw.Elapsed.TotalSeconds -lt 60 -and $null -eq $btn){ Start-Sleep 2; $btn=Find-Named $w.Win 'Restart YUMRAM' }
        foreach($e in @($w.Win.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition))){ try{ $n=[string]$e.Current.Name; if($n -match '(?i)not running|Restart YUMRAM'){ Say ('   B page: {0}' -f ($n -replace '\s+',' ')) } }catch{} }
    }
    if($null -eq $btn){ Say 'FAIL: B: the button "Restart YUMRAM" was not found on the Security page'; $script:Failed++ }else{
        while($null -ne $btn -and $btn.Current.ControlType -ne [Windows.Automation.ControlType]::Button){ $btn=[Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($btn) }
        $skip=@(Get-NewLines 0).Count
        # The press ends this YUMRAM, so an error from the closing window is not a result; what follows is.
        try{ ([Windows.Automation.InvokePattern]$btn.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern)).Invoke(); Say 'B: pressed Restart YUMRAM' }catch{ Say ('B: pressing it answered: {0}' -f $_.Exception.Message) }
        Test-After 'B stopped window, the button itself' $old $skip
    }
}
Stop-All
Say ('RESULT: {0} failed' -f $script:Failed)
if(Test-Path -LiteralPath $logFile){ Copy-Item -LiteralPath $logFile -Destination (Join-Path $Out 'YUMRAM.log') -Force }
exit $script:Failed
