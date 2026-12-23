#requires -Version 5.1
# QA, 22 Dec 2026, line 111: YUMRAM's first look at the running programs is followed by a Defender alert on GitHub's own
# program (provjobd.exe), and the machine is lost. Which part of that look is it? GITHUB'S MACHINES ONLY.
# YUMRAM isn't installed here. Each machine does ONE plain step, once, in a separate PowerShell, and watches Defender for 4 minutes:
#   nothing     no step (control)
#   readone     reads the version text (description, maker) of GitHub's program only
#   readall     the same for the file of every running program; no program is opened
#   readothers  the same without GitHub's program
#   pathonly    asks every running program for its file name with the smallest right (0x1000); reads no file
#   both        pathonly and readall together, as 5.29.3 does
#   getprocess  Windows' own command Get-Process with Description and Company, as anyone can type it
# At the first alert the test writes down what Defender says and ends at once, so the log is kept before the machine is lost.
# No exclusion, no Defender setting other than "on". Nothing reads any program's memory. File names only, no paths, no user names.
param([Parameter(Mandatory=$true)][ValidateSet('nothing','readone','readall','readothers','pathonly','both','getprocess')][string]$Step,[Parameter(Mandatory=$true)][string]$Out,[switch]$Do,[switch]$Normal)
$ErrorActionPreference='Stop'
if(($env:GITHUB_ACTIONS -ne 'true' -and -not ($Do -and $PSScriptRoot -eq "$env:SystemDrive\Users\Public\qa")) -or (-not (Test-Path 'D:\a') -and -not (Test-Path 'C:\a'))){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null; $Out=(Resolve-Path -LiteralPath $Out).Path
if($Do){
    $ErrorActionPreference='Continue'; $n=0; $files=0; $one=$false
    function Read-One([string]$P){ $v=[Diagnostics.FileVersionInfo]::GetVersionInfo($P); [void]$v.FileDescription; [void]$v.CompanyName }
    if($Step -eq 'getprocess'){ $a=@(Get-Process | Select-Object Name,Description,Company); $n=$a.Count; $files=@($a | Where-Object { $_.Description }).Count; $one=[bool]@($a | Where-Object { $_.Name -like 'provjobd*' }).Count }
    else{
        $paths=@()
        if($Step -in 'pathonly','both'){
            Add-Type -Namespace Qa -Name Look -MemberDefinition '[DllImport("kernel32.dll")] public static extern System.IntPtr OpenProcess(uint a,bool i,int p); [DllImport("kernel32.dll")] public static extern bool CloseHandle(System.IntPtr h); [DllImport("kernel32.dll",CharSet=CharSet.Unicode)] public static extern bool QueryFullProcessImageNameW(System.IntPtr h,int f,System.Text.StringBuilder s,ref int n);'
            foreach($p in [Diagnostics.Process]::GetProcesses()){ $h=[Qa.Look]::OpenProcess(0x1000,$false,$p.Id); if($h -eq [IntPtr]::Zero){ continue }; $s=New-Object Text.StringBuilder 1024; $c=1024; if([Qa.Look]::QueryFullProcessImageNameW($h,0,$s,[ref]$c)){ $paths+=$s.ToString() }; [void][Qa.Look]::CloseHandle($h) }
            $n=$paths.Count
        }else{ $paths=@(Get-CimInstance Win32_Process | ForEach-Object { [string]$_.ExecutablePath } | Where-Object { $_ }) }
        $paths=@($paths | Sort-Object -Unique); if($Step -eq 'readone'){ $paths=@($paths | Where-Object { $_ -match '\\provjobd[^\\]*$' }) }; if($Step -eq 'readothers'){ $paths=@($paths | Where-Object { $_ -notmatch '\\provjobd[^\\]*$' }) }
        $one=[bool]@($paths | Where-Object { $_ -match '\\provjobd[^\\]*$' }).Count
        if($Step -ne 'pathonly'){ foreach($q in $paths){ try{ Read-One $q; $files++ }catch{} } }
    }
    [IO.File]::WriteAllText((Join-Path $Out 'did.txt'),("programs asked for their name: {0}; files read: {1}; GitHub's program among them: {2}; administrator: {3}" -f $n,$files,$one,([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))); exit 0
}
$script:Rows=New-Object Collections.Generic.List[object]
$tk=$null;$er=$null;$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'GuardStatus5290.ps1'),[ref]$tk,[ref]$er); if($er.Count){ throw 'helper does not parse' }
. ([scriptblock]::Create(@($ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst] -and $args[0].Name -eq 'Say'},$true))[0].Extent.Text))
function Get-Mp{ for($k=0;;$k++){ try{ return (Get-MpComputerStatus -ErrorAction Stop) }catch{ if($k -ge 20){ throw }; Start-Sleep 6 } } }
function Leaf([string]$P){ return (($P -replace '^\w+:_?','') -split '\\' | Select-Object -Last 1) }
$os=Get-CimInstance Win32_OperatingSystem; Say ('Machine: {0} build {1}; LookCause {2}; no YUMRAM' -f $os.Caption,$os.BuildNumber,$Step)
$since=Get-Date
Set-MpPreference -DisableRealtimeMonitoring $false -DisableBehaviorMonitoring $false -DisableIOAVProtection $false -DisableScriptScanning $false -MAPSReporting Advanced -SubmitSamplesConsent SendSafeSamples
$pf=Get-MpPreference; foreach($x in @($pf.ExclusionPath)){ if($x){ Remove-MpPreference -ExclusionPath $x } }; foreach($x in @($pf.ExclusionProcess)){ if($x){ Remove-MpPreference -ExclusionProcess $x } }; foreach($x in @($pf.ExclusionExtension)){ if($x){ Remove-MpPreference -ExclusionExtension $x } }
for($i=0;$i -lt 24;$i++){ $q=Get-Mp; if($q.RealTimeProtectionEnabled -and $q.BehaviorMonitorEnabled){ break }; Start-Sleep 5 }; Start-Sleep 20
$st=Get-Mp; $g=@(Get-Process -Name 'provjobd*' -ErrorAction SilentlyContinue)
Say ('Defender: definitions {0}; real-time {1}; behaviour {2}; GitHub''s program running: {3}' -f $st.AntivirusSignatureVersion,$st.RealTimeProtectionEnabled,$st.BehaviorMonitorEnabled,$g.Count)
if(-not $st.RealTimeProtectionEnabled -or -not $g.Count){ Say 'NO RESULT: Defender is not on, or GitHub''s program is not there'; exit 1 }
function Get-Alerts{ @(Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-Windows Defender/Operational';StartTime=$since;Id=1006,1007,1015,1116,1117,1118,1119} -ErrorAction SilentlyContinue | Sort-Object RecordId) }
function Show-Alert($E,[datetime]$T0){ $v=@{}; try{ foreach($q in ([xml]$E.ToXml()).Event.EventData.Data){ $v[[string]$q.Name]=[string]$q.'#text' } }catch{}
    Say ('ALERT {0:N1} s after the step, event {1}: {2}; file {3}; found by {4}; kind {5}; origin {6}; program that touched it: {7}; action {8}' -f ($E.TimeCreated-$T0).TotalSeconds,$E.Id,$v['Threat Name'],(Leaf $v['Path']),$v['Source Name'],$v['Type Name'],$v['Origin Name'],(Leaf $v['Process Name']),$v['Action Name']) }
$t0=Get-Date; $early=Get-Alerts; if($early.Count){ foreach($e in $early){ Show-Alert $e $t0 }; Say 'RESULT: alert BEFORE the step, so the step is not judged'; exit 0 }
$c=$null; if($Normal){ $me=Join-Path $Out 'look.ps1'; Copy-Item -LiteralPath $PSCommandPath -Destination $me; & icacls.exe $Out /grant '*S-1-1-0:(OI)(CI)M' /T | Out-Null; & runas.exe /trustlevel:0x20000 ('powershell.exe -NoProfile -ExecutionPolicy Bypass -File {0} -Step {1} -Out {2} -Do' -f $me,$Step,$Out) | Out-Null; Say ('started as an ordinary user, runas answered {0}' -f $LASTEXITCODE) }elseif($Step -ne 'nothing'){ $c=Start-Process powershell.exe -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "{0}" -Step {1} -Out "{2}" -Do' -f $PSCommandPath,$Step,$Out) -PassThru -WindowStyle Hidden }
$did=Join-Path $Out 'did.txt'; $said=$false
while(((Get-Date)-$t0).TotalSeconds -lt 240){
    Start-Sleep -Milliseconds 700
    if(-not $said -and (Test-Path -LiteralPath $did)){ $said=$true; Say ('step done after {0:N1} s: {1}' -f ((Get-Date)-$t0).TotalSeconds,[IO.File]::ReadAllText($did)) }
    $a=Get-Alerts; if($a.Count){ foreach($e in $a){ Show-Alert $e $t0 }; Say ('RESULT: {0}: ALERT; step reported done: {1}' -f $Step,$said); exit 0 }
}
if($Step -ne 'nothing' -and -not $said){ Say 'NO RESULT: the step did not report'; exit 1 }
Say ('RESULT: {0}: no alert in 4 minutes; GitHub''s program still running: {1}' -f $Step,[bool]@(Get-Process -Name 'provjobd*' -ErrorAction SilentlyContinue).Count); exit 0
