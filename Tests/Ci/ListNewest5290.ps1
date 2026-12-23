#requires -Version 5.1
# QA, 22 Dec 2026, line 12: the published 5.29.0 loads the published threat list while Defender has its newest definitions.
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. Defender on, no exclusion, nothing of YUMRAM changed or left out.
# YUMRAM's own update function is run from the installed 5.29.0; its window isn't opened (that loses the machine, line 111).
# The answer is LOADED or BLOCKED, with Defender's version. Neither is a pass or a clearance. No answer = NO RESULT.
param([Parameter(Mandatory=$true)][string]$Out,[string]$Dir='',[switch]$Load)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true' -or (-not (Test-Path 'D:\a') -and -not (Test-Path 'C:\a'))){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null; $Out=(Resolve-Path -LiteralPath $Out).Path
if($Load){
    . (Join-Path $Dir 'App\Bootstrap.ps1'); Initialize-YumConfig
    for($k=1;;$k++){ $r=Update-YumThreatDb; if($r.Success -or $k -ge 5 -or $r.Message -notmatch "server has a problem|Try again later"){ break }; Start-Sleep 30 }; $i=Get-YumThreatDbInfo
    [IO.File]::WriteAllText((Join-Path $Out 'load.json'),([pscustomobject]@{Success=$r.Success;Changed=$r.Changed;Message=$r.Message;Version=$(if($i){[string]$i.Version}else{''});Folder=(Get-YumThreatDbFolder)} | ConvertTo-Json)); exit 0
}
function Get-Mp{ for($k=0;;$k++){ try{ return (Get-MpComputerStatus -ErrorAction Stop) }catch{ if($k -ge 20){ throw }; Start-Sleep 6 } } }   # Defender restarts itself while it updates (run 51217404192)
$script:Rows=New-Object Collections.Generic.List[object]
$tk=$null;$er=$null;$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'GuardStatus5290.ps1'),[ref]$tk,[ref]$er); if($er.Count){ throw 'helper does not parse' }
$have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
foreach($n in 'Say','Invoke-Native'){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n" }; . ([scriptblock]::Create($x.Extent.Text)) }
# ---- the published setup, compared with its published checksum
$v='5.29.0'; $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/v$v" }; if($LASTEXITCODE){ throw ($o -join ' ') }
$sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
$d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download "v$v" --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
$setup=Join-Path $d $n; $h=(Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash; if($h -ne $sha){ throw 'not the published file' }; $env:GH_TOKEN=''
$os=Get-CimInstance Win32_OperatingSystem; Say ('Machine: {0} build {1}; ListNewest; published YUMRAM {2}, setup SHA-256 {3}' -f $os.Caption,$os.BuildNumber,$v,$h.ToLowerInvariant())
# ---- Defender as on a normal PC, with its newest definitions
Set-MpPreference -DisableRealtimeMonitoring $false -DisableBehaviorMonitoring $false -DisableIOAVProtection $false -DisableScriptScanning $false -MAPSReporting Advanced -SubmitSamplesConsent SendSafeSamples
$pf=Get-MpPreference
foreach($x in @($pf.ExclusionPath)){ if($x){ Remove-MpPreference -ExclusionPath $x } }; foreach($x in @($pf.ExclusionProcess)){ if($x){ Remove-MpPreference -ExclusionProcess $x } }; foreach($x in @($pf.ExclusionExtension)){ if($x){ Remove-MpPreference -ExclusionExtension $x } }
Say ('Defender definitions as the machine came: {0}' -f (Get-Mp).AntivirusSignatureVersion)
$want=[version]'1.467.128.0'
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
$dir=Join-Path $env:LOCALAPPDATA 'QaList\YUMRAM'
$p=Start-Process -FilePath $setup -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ Show-Alerts; Say 'NO RESULT: setup did not finish'; exit 1 }
Show-Alerts; Say ('setup exit {0}; YUMRAM.exe there: {1}' -f $p.ExitCode,(Test-Path -LiteralPath (Join-Path $dir 'YUMRAM.exe')))
if(-not (Test-Path -LiteralPath (Join-Path $dir 'App\Bootstrap.ps1'))){ Say 'NO RESULT: YUMRAM is not installed'; exit 1 }
# ---- the list, with YUMRAM's own function
$er=Join-Path $Out 'load.err.txt'; $c=Start-Process powershell.exe -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "{0}" -Out "{1}" -Dir "{2}" -Load' -f $PSCommandPath,$Out,$dir) -PassThru -WindowStyle Hidden -RedirectStandardError $er -RedirectStandardOutput (Join-Path $Out 'load.out.txt'); $null=$c.Handle
if(-not $c.WaitForExit(420000)){ $c.Kill(); Show-Alerts; Say 'NO RESULT: loading did not end in 7 minutes'; exit 1 }
$jf=Join-Path $Out 'load.json'; if(-not (Test-Path -LiteralPath $jf)){ Show-Alerts; foreach($l in @([IO.File]::ReadAllLines($er) | Select-Object -First 6)){ Say ('error text: '+$l) }; Say 'NO RESULT: the function gave no answer'; exit 1 }
$j=[IO.File]::ReadAllText($jf) | ConvertFrom-Json; Say ('YUMRAM says: success {0}; "{1}"; list {2}' -f $j.Success,$j.Message,$j.Version)
$f=Join-Path ([string]$j.Folder) 'yumram_yaraforge_yara-rules-core.yar'; $there={ $ok=$false; try{ $ok=([IO.File]::Exists($f) -and [IO.File]::ReadAllBytes($f).Length -gt 1MB) }catch{}; $ok }
Say ('the rules file right after: readable {0}' -f (& $there)); Show-Alerts
Start-Sleep 180; Show-Alerts; $a3=& $there; Say ('the rules file 3 minutes later: readable {0}; Defender events so far {1}' -f $a3,$script:Alerts); $before=$script:Alerts
# ---- Defender's own look at the folder, as its regular scan does on a PC
if($a3){ try{ Start-MpScan -ScanType CustomScan -ScanPath ([string]$j.Folder) -ErrorAction Stop; Say 'Defender scanned the list folder' }catch{ Say ('NOTE Defender scan: {0}' -f $_.Exception.Message) }; Start-Sleep 45; Show-Alerts; Say ('the rules file after that scan: readable {0}; new Defender events {1}' -f (& $there),($script:Alerts-$before)) }
$end=[string](Get-Mp).AntivirusSignatureVersion
$ans=$(if($script:Alerts -gt 0){'BLOCKED or flagged'}elseif($j.Success){'LOADED, nothing flagged'}else{'NOT LOADED, Defender said nothing'})
Say ('RESULT: {0}; definitions {1} at the start, {2} at the end; list {3}; Defender events {4}' -f $ans,$def,$end,$j.Version,$script:Alerts); Say 'SUMMARY: this is an observation, not a clearance'; exit 0
