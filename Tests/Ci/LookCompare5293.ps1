#requires -Version 5.1
# QA, 22 Dec 2026, line 111: does GitHub's machine keep answering while YUMRAM runs as administrator with Defender on?
# GITHUB'S MACHINES ONLY. It stops at once anywhere else.
#   none  without YUMRAM                    (control: the machine must stay)
#   old   the published 5.29.0              (control: this one was lost in earlier runs)
#   new   5.29.3 as built from one commit   (the question)
# Same length and steps for all: Defender on, no exclusion, 11 minutes. Nothing of YUMRAM is changed or left out. A lost machine
# leaves no log; it shows as a cancelled or failed job. A pass is only: 11 minutes over, YUMRAM still running, Defender still on.
param([Parameter(Mandatory=$true)][ValidateSet('none','old','new')][string]$Mode,[Parameter(Mandatory=$true)][string]$Out,[string]$Setup=$env:SETUP,[string]$SetupSha=$env:SETUPSHA,[string]$Version=$env:SETUPVER,[int]$Seconds=660)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null; $Out=(Resolve-Path -LiteralPath $Out).Path
$script:Rows=New-Object Collections.Generic.List[object]
$tk=$null;$er=$null;$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'GuardStatus5290.ps1'),[ref]$tk,[ref]$er); if($er.Count){ throw 'helper does not parse' }
$have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
foreach($n in 'Say','Result','Invoke-Native','Read-LogShared','Get-YumProcs'){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n" }; . ([scriptblock]::Create($x.Extent.Text)) }

$h='-'; $src='no YUMRAM'
if($Mode -eq 'new'){
    if($SetupSha -notmatch '^[0-9a-fA-F]{64}$'){ throw 'a built setup needs -SetupSha' }
    $h=(Get-FileHash -LiteralPath $Setup -Algorithm SHA256).Hash; if($h -ne $SetupSha){ throw 'not the expected setup' }; $src="built from $env:APP_COMMIT"
}elseif($Mode -eq 'old'){
    $Version='5.29.0'; $n="YUMRAM-Setup-$Version.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/v$Version" }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
    $d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download "v$Version" --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $Setup=Join-Path $d $n; $h=(Get-FileHash -LiteralPath $Setup -Algorithm SHA256).Hash; if($h -ne $sha){ throw 'not the published file' }; $src='published (equals the release digest)'
}
$env:GH_TOKEN=''
$os=Get-CimInstance Win32_OperatingSystem; $adm=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
Say ('Machine: {0} build {1}; LookCompare {2}; YUMRAM {3}, setup SHA-256 {4}, {5}; administrator {6}' -f $os.Caption,$os.BuildNumber,$Mode,$Version,$h.ToLowerInvariant(),$src,$adm)

# Defender as on a normal PC: everything on, no exclusion.
Set-MpPreference -DisableRealtimeMonitoring $false -DisableBehaviorMonitoring $false -DisableIOAVProtection $false -DisableScriptScanning $false -MAPSReporting Advanced -SubmitSamplesConsent SendSafeSamples
$pf=Get-MpPreference
foreach($x in @($pf.ExclusionPath)){ if($x){ Remove-MpPreference -ExclusionPath $x } }
foreach($x in @($pf.ExclusionProcess)){ if($x){ Remove-MpPreference -ExclusionProcess $x } }
foreach($x in @($pf.ExclusionExtension)){ if($x){ Remove-MpPreference -ExclusionExtension $x } }
Start-Sleep 20
$pf=Get-MpPreference; $left=@(@($pf.ExclusionPath)+@($pf.ExclusionProcess)+@($pf.ExclusionExtension) | Where-Object { $_ }).Count
$st=Get-MpComputerStatus; $onStart=[bool]$st.RealTimeProtectionEnabled
Say ('Defender: real-time {0}, behaviour {1}, exclusions left {2}, rules {3}' -f $onStart,$st.BehaviorMonitorEnabled,$left,$st.AntivirusSignatureVersion)

$since=Get-Date; $dir=Join-Path $env:LOCALAPPDATA 'QaLook\YUMRAM'; $script:Last=0; $script:Alerts=0
function Show-Alerts{   # name, action and file name only, no paths
    foreach($e in @(Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-Windows Defender/Operational';StartTime=$since} -ErrorAction SilentlyContinue | Where-Object { $_.RecordId -gt $script:Last -and $_.Id -in 1006,1007,1008,1116,1117,1118,1119,5001 } | Sort-Object RecordId)){
        $script:Last=$e.RecordId; $script:Alerts++; $v=@{}; try{ foreach($q in ([xml]$e.ToXml()).Event.EventData.Data){ $v[[string]$q.Name]=[string]$q.'#text' } }catch{}
        Say ('NOTE Defender {0:HH:mm:ss} event {1}: {2}, {3}, {4}' -f $e.TimeCreated,$e.Id,$v['Threat Name'],$v['Action Name'],(([string]$v['Path']) -split '\\' | Select-Object -Last 1))
    }
}
if($Mode -ne 'none'){
    $p=Start-Process -FilePath $Setup -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ Show-Alerts; throw 'setup did not finish in 5 min' }
    $there=Test-Path -LiteralPath (Join-Path $dir 'YUMRAM.exe'); Say ('setup exit {0}; YUMRAM.exe there: {1}' -f $p.ExitCode,$there); Show-Alerts
    if($p.ExitCode -ne 0 -or -not $there){ Say 'FAIL installed: YUMRAM is not installed, so nothing is compared'; exit 1 }
    # The same two settings as in the earlier comparison: no question from Windows, no update in between.
    [IO.File]::WriteAllText((Join-Path $dir 'config.json'),(@{ElevationMode='Never';UpdateCheckEnabled=$false} | ConvertTo-Json))
    Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir; Say 'YUMRAM started'
}
$t0=Get-Date; $i=0; $seen=0; $max=0.0; $prev=Get-Date
while(((Get-Date)-$t0).TotalSeconds -lt $Seconds){
    Start-Sleep 5; $i++; $gap=((Get-Date)-$prev).TotalSeconds; $prev=Get-Date; if($gap -gt $max){ $max=$gap }
    Show-Alerts
    if($i % 6 -eq 0){
        $n=0; if($Mode -ne 'none'){ $n=@(Get-YumProcs $dir).Count; if($n){ $seen++ } }
        Say ('still here after {0} s; YUMRAM processes {1}; free memory {2} MB; longest pause so far {3:N0} s' -f [int]((Get-Date)-$t0).TotalSeconds,$n,[int]((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory/1024),$max)
    }
}
$onEnd=[bool](Get-MpComputerStatus).RealTimeProtectionEnabled
Result 'defender-on' ($onStart -and $onEnd -and $left -eq 0) ('real-time on at the start {0} and at the end {1}, exclusions {2}, alerts {3}' -f $onStart,$onEnd,$left,$script:Alerts)
Result 'machine-stays' $true ('the machine answered for {0} s; longest pause {1:N0} s' -f [int]((Get-Date)-$t0).TotalSeconds,$max)
if($Mode -ne 'none'){
    $n=@(Get-YumProcs $dir).Count; $lg=@(Read-LogShared (Join-Path $dir 'YUMRAM.log')); $err=@($lg | Where-Object { $_ -match '\[ERROR\]' }).Count
    Result 'yumram-runs' ($n -gt 0 -and $seen -gt 0) ('YUMRAM processes at the end {0}; seen running in {1} looks; error lines in its log {2}' -f $n,$seen,$err)
}
$f=@($script:Rows | Where-Object { -not $_.Pass }).Count
Say ('SUMMARY: LookCompare {0}, {1} rows, {2} failed, Defender alerts {3}' -f $Mode,$script:Rows.Count,$f,$script:Alerts)
exit $(if($f){1}else{0})
