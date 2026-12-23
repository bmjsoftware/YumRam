#requires -Version 5.1
# QA, 23 Dec 2026: the published YUMRAM-5.29.0.zip and the YUMRAM.exe inside it, looked at by Defender with its newest definitions.
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. Defender on, no exclusion, the published file unchanged.
# An observation, not a clearance. No answer = NO RESULT. Last step: the standard harmless test file, so a silent Defender is noticed.
param([Parameter(Mandatory=$true)][string]$Out)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true' -or (-not (Test-Path 'D:\a') -and -not (Test-Path 'C:\a'))){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null; $Out=(Resolve-Path -LiteralPath $Out).Path
function Get-Mp{ for($k=0;;$k++){ try{ return (Get-MpComputerStatus -ErrorAction Stop) }catch{ if($k -ge 20){ throw }; Start-Sleep 6 } } }   # Defender restarts itself while it updates (run 51217404192)
$script:Rows=New-Object Collections.Generic.List[object]
$tk=$null;$er=$null;$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'GuardStatus5290.ps1'),[ref]$tk,[ref]$er); if($er.Count){ throw 'helper does not parse' }
$have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
foreach($n in 'Say','Invoke-Native'){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n" }; . ([scriptblock]::Create($x.Extent.Text)) }
$os=Get-CimInstance Win32_OperatingSystem; Say ('Machine: {0} build {1}; ZipLook' -f $os.Caption,$os.BuildNumber)
# ---- Defender as on a normal PC, with its newest definitions
Set-MpPreference -DisableRealtimeMonitoring $false -DisableBehaviorMonitoring $false -DisableIOAVProtection $false -DisableScriptScanning $false -MAPSReporting Advanced -SubmitSamplesConsent SendSafeSamples
$pf=Get-MpPreference
foreach($x in @($pf.ExclusionPath)){ if($x){ Remove-MpPreference -ExclusionPath $x } }; foreach($x in @($pf.ExclusionProcess)){ if($x){ Remove-MpPreference -ExclusionProcess $x } }; foreach($x in @($pf.ExclusionExtension)){ if($x){ Remove-MpPreference -ExclusionExtension $x } }
Say ('Defender definitions as the machine came: {0}' -f (Get-Mp).AntivirusSignatureVersion)
$want=[version]'1.467.135.0'
for($i=1;$i -le 6;$i++){
    try{ Update-MpSignature -ErrorAction Stop }catch{ Say ('NOTE fetching the definitions, try {0}: {1}' -f $i,$_.Exception.Message) }
    if([version](Get-Mp).AntivirusSignatureVersion -ge $want){ break }; Start-Sleep 40
}
for($i=0;$i -lt 24;$i++){ $q=Get-Mp; if($q.RealTimeProtectionEnabled -and $q.BehaviorMonitorEnabled){ break }; Start-Sleep 5 }; Start-Sleep 15   # Defender needs some seconds to switch on (run 51216955578 looked too early)
$st=Get-Mp; $pf=Get-MpPreference; $left=@(@($pf.ExclusionPath)+@($pf.ExclusionProcess)+@($pf.ExclusionExtension) | Where-Object { $_ }).Count; $def=[string]$st.AntivirusSignatureVersion
Say ('Defender for the test: definitions {0} (newest known {1}: {2}); real-time {3}; behaviour {4}; exclusions {5}' -f $def,$want,([version]$def -ge $want),$st.RealTimeProtectionEnabled,$st.BehaviorMonitorEnabled,$left)
if(-not $st.RealTimeProtectionEnabled -or $left){ Say 'NO RESULT: Defender is not as on a normal PC'; exit 1 }
$since=Get-Date; $script:Last=0; $script:Alerts=0
function Show-Alerts{   # name, action and file name only, no paths
    foreach($e in @(Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-Windows Defender/Operational';StartTime=$since} -ErrorAction SilentlyContinue | Where-Object { $_.RecordId -gt $script:Last -and $_.Id -in 1006,1007,1008,1116,1117,1118,1119,5001 } | Sort-Object RecordId)){
        $script:Last=$e.RecordId; $script:Alerts++; $q=@{}; try{ foreach($z in ([xml]$e.ToXml()).Event.EventData.Data){ $q[[string]$z.Name]=[string]$z.'#text' } }catch{}
        Say ('Defender {0:HH:mm:ss} event {1}: {2}, {3}, {4}' -f $e.TimeCreated,$e.Id,$q['Threat Name'],$q['Action Name'],(([string]$q['Path']) -split '\\' | Select-Object -Last 1))
    }
}
$mpc=Join-Path $env:ProgramFiles 'Windows Defender\MpCmdRun.exe'
$o=Invoke-Native { & $mpc -ValidateMapsConnection }; Say ('Defender cloud: exit {0}; {1}' -f $LASTEXITCODE,(($o | Where-Object { $_ } | Select-Object -Last 1)))
# ---- the published zip, downloaded while Defender watches
$v='5.29.0'; $n="YUMRAM-$v.zip"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/v$v" }; if($LASTEXITCODE){ throw ($o -join ' ') }
$sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
$d=Join-Path $env:USERPROFILE 'Downloads\qa'; $o=Invoke-Native { gh release download "v$v" --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; $dl=$LASTEXITCODE; $env:GH_TOKEN=''
$zip=Join-Path $d $n; Start-Sleep 5; Show-Alerts
if($dl -or -not (Test-Path -LiteralPath $zip)){ Say ('the zip is not there (download answered {0})' -f $dl); Say ('RESULT: {0}' -f $(if($script:Alerts){'BLOCKED at the download'}else{'NO RESULT'})); exit 1 }
$h=(Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant(); Say ('zip SHA-256 {0}; same as published: {1}' -f $h,($h -eq $sha)); if($h -ne $sha){ throw 'not the published file' }
Set-Content -LiteralPath $zip -Stream Zone.Identifier -Value "[ZoneTransfer]`r`nZoneId=3"   # marked as downloaded, as a browser does
function Scan([string]$What,[string]$Path){ $b=$script:Alerts; try{ Start-MpScan -ScanType CustomScan -ScanPath $Path -ErrorAction Stop; Start-Sleep 25; Show-Alerts; Say ('{0}: scanned by Defender; new events {1}' -f $What,($script:Alerts-$b)) }catch{ Show-Alerts; Say ('{0}: SCAN FAILED: {1}; new events {2}' -f $What,$_.Exception.Message,($script:Alerts-$b)); $script:Bad++ } }
$script:Bad=0; Scan '1 the zip' $zip
# ---- unpacked
$dir=Join-Path $d 'YUMRAM'; $er=''; try{ Expand-Archive -LiteralPath $zip -DestinationPath $dir -Force }catch{ $er=$_.Exception.Message }
Start-Sleep 20; Show-Alerts; $exe=@(Get-ChildItem -LiteralPath $dir -Recurse -Filter YUMRAM.exe -ErrorAction SilentlyContinue)[0]
Say ('2 unpacked: {0} files; YUMRAM.exe there: {1} {2}' -f @(Get-ChildItem -LiteralPath $dir -Recurse -File).Count,[bool]$exe,$er)
if($exe){
    try{ Set-Content -LiteralPath $exe.FullName -Stream Zone.Identifier -Value "[ZoneTransfer]`r`nZoneId=3"; Say ('YUMRAM.exe SHA-256 {0}' -f (Get-FileHash -LiteralPath $exe.FullName -Algorithm SHA256).Hash.ToLowerInvariant()) }catch{ Say ('YUMRAM.exe can''t be read: {0}' -f $_.Exception.Message) }
    Scan '3 YUMRAM.exe alone' $exe.FullName; Scan '4 the unpacked folder' $dir
    # ---- started once, without its window: asked to apply an update that isn't there, into an empty folder (it writes one log line and ends)
    $t=Join-Path $d 'empty'; New-Item -ItemType Directory -Path $t -Force | Out-Null; $b=$script:Alerts
    try{ $si=New-Object Diagnostics.ProcessStartInfo $exe.FullName,('--apply-update "{0}" --target "{1}" --no-restart' -f (Join-Path $d 'nothing'),$t); $si.UseShellExecute=$false; $p=[Diagnostics.Process]::Start($si); $done=$p.WaitForExit(90000); if(-not $done){ $p.Kill() }; Say ('5 YUMRAM.exe started: ended by itself {0}, exit {1}' -f $done,$(if($done){$p.ExitCode}else{'none'})) }catch{ Say ('5 YUMRAM.exe did NOT start: {0}' -f $_.Exception.Message) }
    Start-Sleep 180; Show-Alerts; Say ('3 minutes later: new events {0}; YUMRAM.exe still there {1}; zip still there {2}' -f ($script:Alerts-$b),(Test-Path -LiteralPath $exe.FullName),(Test-Path -LiteralPath $zip))
}
$end=[string](Get-Mp).AntivirusSignatureVersion; $al=$script:Alerts
# ---- would it have spoken at all? The antivirus industry's standard harmless test text (EICAR)
$c=Join-Path $d 'standard-test.txt'; try{ [IO.File]::WriteAllText($c,('X5O!P%@AP[4\PZX54(P^)7CC)7}$'+'EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*')); $null=[IO.File]::ReadAllBytes($c) }catch{}
for($i=0;$i -lt 12 -and $script:Alerts -eq $al;$i++){ Start-Sleep 5; Show-Alerts }; $ctl=$script:Alerts -gt $al; Say ('control, the standard test file: Defender reported it {0}' -f $ctl)
$ans=$(if($al){'REPORTED by Defender'}elseif(-not $exe -or $script:Bad -or -not $ctl){'NO RESULT'}else{'NOTHING REPORTED'})
Say ('RESULT: {0}; events {1}; definitions {2} at the start, {3} at the end; scans that failed {4}' -f $ans,$al,$def,$end,$script:Bad); Say 'SUMMARY: this is an observation, not a clearance'; exit $(if($ans -eq 'NO RESULT'){1}else{0})
