#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# D-045: a rebuilt virus list is tried out before anybody gets it (.github/workflows/threat-db.yml).
# On one of GitHub's machines, with Microsoft Defender on, no exclusion and its newest definitions, the PUBLISHED YUMRAM loads
# the new list with its own update function. The only difference from a real PC: the list comes from this machine itself,
# because it isn't published yet. The window isn't opened (that loses GitHub's machine).
# -Account normal does the installing and loading as a normal Windows account made for this.
# Ends with 0 = loaded and nothing reported, 1 = reported or not loaded (the list isn't published), 2 = no result (run it again),
# 3 = held: Defender reported something and it isn't clear what (somebody reads the log first). 1 and 3 are final for this list:
# result.json keeps them, and ThreatListVerdict.ps1 refuses the list whatever a second try says.
# Nothing here changes the list. A clean result is an observation on this machine, never a clearance.
param([ValidateSet('all','part','serve')][string]$Step='all',[string]$List='',[Parameter(Mandatory=$true)][string]$Out,
    [ValidateSet('admin','normal')][string]$Account='admin',[string]$Setup='',[string]$Sums='',[string]$JobName='',[int]$Port=8765)
$ErrorActionPreference='Stop'
if(($env:GITHUB_ACTIONS -ne 'true' -and $PSScriptRoot -notlike '*\yumlist-*') -or (-not (Test-Path 'D:\a') -and -not (Test-Path 'C:\a'))){ throw 'This check runs only on GitHub''s machines.' }

# ---------------------------------------------------------------- the list, handed out on this machine only
if($Step -eq 'serve'){
    $l=New-Object Net.HttpListener; $l.Prefixes.Add("http://localhost:$Port/"); $l.Start()
    while($true){
        $c=$l.GetContext(); $name=[IO.Path]::GetFileName($c.Request.Url.AbsolutePath); $f=Join-Path $List $name
        try{
            if($name -eq 'list.json'){
                $assets=@(Get-ChildItem -LiteralPath $List -File | ForEach-Object { [ordered]@{name=$_.Name;size=$_.Length;digest=('sha256:'+(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant());browser_download_url="http://localhost:$Port/$($_.Name)"} })
                $b=[Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject @{assets=$assets} -Depth 4)); $c.Response.ContentType='application/json'
            }elseif([IO.File]::Exists($f)){ $b=[IO.File]::ReadAllBytes($f) }else{ $c.Response.StatusCode=404; $b=[byte[]]@() }
            $c.Response.ContentLength64=$b.Length; $c.Response.OutputStream.Write($b,0,$b.Length)
        }catch{}finally{ try{ $c.Response.Close() }catch{} }
    }
}

# ---------------------------------------------------------------- install the published YUMRAM and load the list (either account)
if($Step -eq 'part'){
    $r=[ordered]@{Setup='';Success=$false;Message='';Version='';Folder='';Sha='';ExtSha='';ExtPath='';ExtCount=0;Error=''}; $file=Join-Path $Out 'load.json'
    try{
        $dir=Join-Path $env:LOCALAPPDATA 'Programs\YUMRAM'
        $p=Start-Process -FilePath $Setup -ArgumentList '/S','/NoLaunch' -PassThru; $null=$p.Handle
        $r.Setup=$(if($p.WaitForExit(300000)){ [string]$p.ExitCode }else{ 'no end within 5 minutes' })
        if(-not (Test-Path -LiteralPath (Join-Path $dir 'App\Bootstrap.ps1'))){ throw 'YUMRAM is not installed' }
        . (Join-Path $dir 'App\Bootstrap.ps1'); Initialize-YumConfig
        $script:YumThreatDbApi="http://localhost:$Port/list.json"
        $u=Update-YumThreatDb; $i=Get-YumThreatDbInfo; $s=Get-YumClamAvState
        $r.Success=[bool]$u.Success; $r.Message=[string]$u.Message; $r.Folder=[string](Get-YumThreatDbFolder)
        if($i){ $r.Version=[string]$i.Version }; if($s -and $s.PSObject.Properties['ThreatDbSha']){ $r.Sha=[string]$s.ThreatDbSha }
        if($s -and $s.PSObject.Properties['ExtListSha']){ $r.ExtSha=[string]$s.ExtListSha }; $r.ExtPath=[string](Get-YumBadExtensionListPath); $r.ExtCount=[int](Get-YumBadExtensionIds).Count
    }catch{ $r.Error=$_.Exception.Message }
    [IO.File]::WriteAllText($file,($r | ConvertTo-Json)); exit 0
}

# ---------------------------------------------------------------- main
New-Item -ItemType Directory -Path $Out -Force | Out-Null; $Out=(Resolve-Path -LiteralPath $Out).Path; $List=(Resolve-Path -LiteralPath $List).Path
$log=Join-Path $Out 'result.txt'; $os=Get-CimInstance Win32_OperatingSystem; $server=$null; $defs='not read'; $defsEnd='not read'
function Say([string]$t){ $x='[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'),$t; Write-Host $x; Add-Content -LiteralPath $log -Value $x }
function Invoke-Native([scriptblock]$Call){ $e=$ErrorActionPreference; $ErrorActionPreference='Continue'; try{ return @(& $Call 2>&1 | ForEach-Object { [string]$_ }) }finally{ $ErrorActionPreference=$e } }
function Get-Mp{ for($k=0;;$k++){ try{ return (Get-MpComputerStatus -ErrorAction Stop) }catch{ if($k -ge 20){ throw }; Start-Sleep 6 } } }   # Defender restarts itself while it updates
function Stop-Check([int]$Code,[string]$Text){
    if($server){ try{ $server.Kill() }catch{} }
    [IO.File]::WriteAllText((Join-Path $Out 'result.json'),([ordered]@{Name=$JobName;Attempt=[int]$env:GITHUB_RUN_ATTEMPT;Code=$Code;Text=$Text;Files=$Sums;Definitions=@($defs,$defsEnd)} | ConvertTo-Json))
    $what=@{0='CLEAN';1='NOT PUBLISHED';2='NO RESULT';3='HELD, READ THIS LOG'}[$Code]; Say ('RESULT: {0}: {1}; definitions {2} at the start, {3} at the end' -f $what,$Text,$defs,$defsEnd)
    if($env:GITHUB_STEP_SUMMARY){ Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Encoding UTF8 -Value ('**{0}** ({1}, {2} account): {3}. Definitions {4} to {5}. List {6}. An observation, not a clearance.' -f $what,$os.Caption,$Account,$Text,$defs,$defsEnd,$sha.Substring(0,[Math]::Min(12,$sha.Length))) }
    exit $Code
}
$zip=Join-Path $List 'yumram-threat-db.zip'; $sha=(Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
# Every file that would be published, not only the zip: the names and checksums the build wrote down.
$have=(@(Get-ChildItem -LiteralPath $List -File | Sort-Object Name | ForEach-Object { '{0}={1}' -f $_.Name,(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant() }) -join ';')
if($Sums -and $Sums -cne $have){ throw 'These are not the files the build made.' }; $Sums=$have
if(-not (Test-Path -LiteralPath (Join-Path $List 'yumram-threat-db.sig'))){ throw 'The list has no signature.' }
Say ('Machine: {0} build {1}, {2} account; list SHA-256 {3}' -f $os.Caption,$os.BuildNumber,$Account,$sha)

# "next: ..." before each long step: when a machine hangs, its log ends with the step it hung in.
try{
    Say 'next: "never send samples"'
    # Samples are never sent from this machine: set first, read back, and go on only when Windows took it.
    function Test-NeverSend($Value){ return ("$Value" -eq '2') }
    try{ Set-MpPreference -SubmitSamplesConsent NeverSend -ErrorAction Stop }catch{ Say ('setting "never send samples": {0}' -f $_.Exception.Message) }
    $consentNow=$null; try{ $consentNow=(Get-MpPreference -ErrorAction Stop).SubmitSamplesConsent }catch{}
    Say ('Defender on this machine: sample sending reads "{0}" (2 = never send)' -f $consentNow)
    if(-not (Test-NeverSend $consentNow)){ Stop-Check 2 'not checked: Windows did not take "never send samples" on this machine' }
    Write-Host '::notice title=Defender on this machine::samples not sent; not equal to a home PC with Windows'' defaults'   # said with every result of this check
    # ---- the published YUMRAM, compared with its published checksum
    Say 'next: which version is published'
    $o=Invoke-Native { gh api "repos/$env:GITHUB_REPOSITORY/releases/latest" }; if($LASTEXITCODE){ Stop-Check 2 'the published version could not be read' }
    $rel=($o -join "`n") | ConvertFrom-Json; $a=@($rel.assets | Where-Object { [string]$_.name -match '^YUMRAM-Setup-[\d.]+\.exe$' })[0]
    if(-not $a -or [string]$a.digest -notmatch '^sha256:([0-9a-f]{64})$'){ Stop-Check 2 'no published setup with a checksum' }; $want=$Matches[1]
    # ---- Defender as on a normal PC, with its newest definitions
    Say 'next: Defender as on a normal PC'
    Set-MpPreference -DisableRealtimeMonitoring $false -DisableBehaviorMonitoring $false -DisableIOAVProtection $false -DisableScriptScanning $false -MAPSReporting Advanced -SubmitSamplesConsent NeverSend
    $pf=Get-MpPreference
    foreach($x in @($pf.ExclusionPath)){ if($x){ Remove-MpPreference -ExclusionPath $x } }; foreach($x in @($pf.ExclusionProcess)){ if($x){ Remove-MpPreference -ExclusionProcess $x } }; foreach($x in @($pf.ExclusionExtension)){ if($x){ Remove-MpPreference -ExclusionExtension $x } }
    Say 'next: fetching the newest definitions'
    $fetched=$false; for($i=1;$i -le 6;$i++){ try{ Update-MpSignature -ErrorAction Stop; $fetched=$true; break }catch{ Say ('fetching the definitions, try {0}: {1}' -f $i,$_.Exception.Message); Start-Sleep 40 } }
    if(-not $fetched){ $defs=[string](Get-Mp).AntivirusSignatureVersion; Stop-Check 2 'the newest definitions could not be fetched' }
    for($i=0;$i -lt 24;$i++){ $q=Get-Mp; if($q.RealTimeProtectionEnabled -and $q.BehaviorMonitorEnabled){ break }; Start-Sleep 5 }; Start-Sleep 15
    $st=Get-Mp; $pf=Get-MpPreference; $left=@(@($pf.ExclusionPath)+@($pf.ExclusionProcess)+@($pf.ExclusionExtension) | Where-Object { $_ }).Count; $defs=[string]$st.AntivirusSignatureVersion
    $mp=Join-Path $env:ProgramFiles 'Windows Defender\MpCmdRun.exe'
    # Asked again for up to 3 minutes: right after new definitions the first question can fail (run 51321709606). Without the cloud there is no result.
    Say 'next: cloud check'
    for($i=1;$i -le 9;$i++){ $cloud=(Invoke-Native { & $mp -ValidateMapsConnection }) -join ' '; $cloudOk=($LASTEXITCODE -eq 0); if($cloudOk){ break }; Say ('cloud check, try {0}: {1}' -f $i,$cloud.Trim()); Start-Sleep 20 }
    Say ('Defender: definitions {0}, {1} day(s) old; real-time {2}; behaviour {3}; cloud check reached {4}; exclusions {5}' -f $defs,$st.AntivirusSignatureAge,$st.RealTimeProtectionEnabled,$st.BehaviorMonitorEnabled,$cloudOk,$left)
    if(-not $st.RealTimeProtectionEnabled -or $left -or -not $cloudOk -or [int]$st.AntivirusSignatureAge -gt 1){ Stop-Check 2 'Defender is not as on a normal, up-to-date PC' }
    $since=Get-Date; $script:Last=0; $script:Known=@{}; $script:Reports=New-Object Collections.Generic.List[object]
    function Read-Reports{   # name, action and file name only, no paths
        foreach($e in @(Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-Windows Defender/Operational';StartTime=$since} -ErrorAction SilentlyContinue | Where-Object { $_.RecordId -gt $script:Last -and $_.Id -in 1006,1007,1008,1015,1116,1117,1118,1119,5001 } | Sort-Object RecordId)){
            $script:Last=$e.RecordId; $q=@{}; try{ foreach($z in ([xml]$e.ToXml()).Event.EventData.Data){ $q[[string]$z.Name]=[string]$z.'#text' } }catch{}
            $script:Reports.Add([pscustomobject]@{Id=$e.Id;Threat=[string]$q['Threat Name'];Path=[string]$q['Path']})
            Say ('Defender {0:HH:mm:ss} event {1}: {2}, {3}, {4}' -f $e.TimeCreated,$e.Id,$q['Threat Name'],$q['Action Name'],(([string]$q['Path']) -split '\\' | Select-Object -Last 1))
        }
    }
    $eventsOnly=${function:Read-Reports}
    function Read-Reports{
        # Defender's own list as a second source: once (run 51319635084) it had blocked a file and its event log said nothing for 2 minutes.
        & $eventsOnly
        foreach($d in @(Get-MpThreatDetection -ErrorAction SilentlyContinue | Where-Object { $_.InitialDetectionTime -ge $since })){
            if($script:Known[[string]$d.DetectionID]){ continue }; $script:Known[[string]$d.DetectionID]=$true; $n=''; try{ $n=[string](Get-MpThreat -ThreatID $d.ThreatID -ErrorAction Stop).ThreatName }catch{ $n='ThreatID '+$d.ThreatID }; $p=(@($d.Resources) -join ';')
            $script:Reports.Add([pscustomobject]@{Id=0;Threat=$(if($p -match 'eicar\.com' -and $n -match '^ThreatID'){'EICAR (by its file name)'}else{$n});Path=$p}); Say ('Defender''s own list: {0}, {1}' -f $n,($p -split '\\' | Select-Object -Last 1))
        }
    }
    function Test-Reports{   # stops the check when Defender reported something
        Read-Reports; $rep=@($script:Reports | Where-Object { $_.Threat -notmatch 'EICAR' }); if(-not $rep.Count){ return }   # the harmless test file at the end doesn't count here
        $defsEnd=[string](Get-Mp).AntivirusSignatureVersion; $names=(@($rep | ForEach-Object { $_.Threat } | Where-Object { $_ } | Select-Object -Unique) -join ', ')
        if(@($rep | Where-Object { $_.Path -match '(?i)threat-db|yum-tdb-|yumram_' }).Count){ Stop-Check 1 ('Defender reported the list ({0})' -f $names) }
        if(@($rep | Where-Object { $_.Path -match '(?i)yumram' }).Count){ Stop-Check 1 ('Defender reported the published YUMRAM itself ({0}): tell the CEO at once' -f $names) }
        # No file named, or only PowerShell: it could still be about the list, so nobody gets the list before the log is read.
        if(@($rep | Where-Object { $_.Id -ne 5001 -and ($_.Path -notmatch '\\' -or $_.Path -match '(?i)powershell|pwsh|amsi|yumlist-|CmdLine') }).Count){ Stop-Check 3 ('Defender reported something without a clear file ({0})' -f $names) }
        Stop-Check 2 ('Defender reported a file that is neither YUMRAM nor the list, or was switched off ({0})' -f $names)
    }

    # ---- install and load, as this account or as a normal one
    $share=Join-Path $env:SystemDrive ('yumlist-'+[guid]::NewGuid().ToString('N').Substring(0,8)); New-Item -ItemType Directory -Path $share | Out-Null
    Say 'next: downloading the published setup'
    $o=Invoke-Native { gh release download ([string]$rel.tag_name) --repo $env:GITHUB_REPOSITORY --dir $share --pattern ([string]$a.name) }; if($LASTEXITCODE){ Test-Reports; Stop-Check 2 'the published setup could not be downloaded' }
    $Setup=Join-Path $share ([string]$a.name); if((Get-FileHash -LiteralPath $Setup -Algorithm SHA256).Hash -ne $want){ Stop-Check 2 'the setup is not the published file' }
    Say ('YUMRAM {0}, the published setup (checksum compared)' -f $rel.tag_name); $env:GH_TOKEN=''
    Copy-Item -LiteralPath $PSCommandPath -Destination $share; $me=Join-Path $share (Split-Path $PSCommandPath -Leaf)
    $server=Start-Process powershell.exe -WindowStyle Hidden -PassThru -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$PSCommandPath`"",'-Step','serve','-List',"`"$List`"",'-Out',"`"$Out`"",'-Port',$Port
    $up=$false; for($i=0;$i -lt 40 -and -not $up;$i++){ try{ $up=(@((Invoke-RestMethod -Uri "http://localhost:$Port/list.json" -TimeoutSec 5).assets).Count -gt 0) }catch{ Start-Sleep 1 } }; if(-not $up){ Test-Reports; Stop-Check 2 'the list could not be handed out on this machine' }
    $arg=@('-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$me`"",'-Step','part','-Out',"`"$share`"",'-Setup',"`"$Setup`"",'-Port',$Port)
    if($Account -eq 'normal'){
        Say 'next: starting it as the normal account'
        # A normal account made for this. Its password is made here, used once and never written down.
        $name='yumlist'+(Get-Random -Minimum 1000 -Maximum 9999); $rng=New-Object Security.Cryptography.RNGCryptoServiceProvider; $b=New-Object byte[] 24; $rng.GetBytes($b); $rng.Dispose()
        $sec=New-Object Security.SecureString; foreach($x in $b){ $sec.AppendChar([char](35+($x % 90))) }; foreach($c in [char[]]'Aa1!'){ $sec.AppendChar($c) }; $sec.MakeReadOnly(); $b=$null
        New-LocalUser -Name $name -Password $sec -PasswordNeverExpires -AccountNeverExpires -UserMayNotChangePassword | Out-Null
        try{ Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $name -ErrorAction Stop }catch{}
        $o=Invoke-Native { icacls.exe $share /grant ('{0}:(OI)(CI)M' -f $name) }; if($LASTEXITCODE){ throw ($o -join ' ') }
        $p=Start-Process powershell.exe -Credential (New-Object Management.Automation.PSCredential(".\$name",$sec)) -LoadUserProfile -WorkingDirectory $share -PassThru -ArgumentList $arg
    }else{ $p=Start-Process powershell.exe -WindowStyle Hidden -WorkingDirectory $share -PassThru -ArgumentList $arg }
    Say 'next: installing YUMRAM and loading the list, 15 minutes at most'
    $null=$p.Handle; if(-not $p.WaitForExit(900000)){ try{ $p.Kill() }catch{}; Test-Reports; Stop-Check 2 'loading did not end within 15 minutes' }
    $jf=Join-Path $share 'load.json'; if(-not (Test-Path -LiteralPath $jf)){ Test-Reports; Stop-Check 2 'the loading part gave no answer' }
    $j=[IO.File]::ReadAllText($jf) | ConvertFrom-Json
    Say ('setup ended with {0}; YUMRAM says: success {1}, "{2}"; list {3}; the new list is in use: {4}{5}' -f $j.Setup,$j.Success,$j.Message,$j.Version,($j.Sha -eq $sha),$(if($j.Error){'; error: '+$j.Error}else{''}))
    Test-Reports
    if($j.Error){ Stop-Check 2 'YUMRAM could not be installed or started for this' }
    if(-not $j.Success -or $j.Sha -ne $sha){ Stop-Check 1 'YUMRAM did not load the list' }
    # The list of harmful browser extensions is a file of its own; YUMRAM skips it without a word when something is wrong with it.
    $xf=Join-Path $List 'yumram-extensions.txt'; $xsha=''
    if(Test-Path -LiteralPath $xf){
        $xsha=(Get-FileHash -LiteralPath $xf -Algorithm SHA256).Hash.ToLowerInvariant(); $xn=@([IO.File]::ReadAllLines($xf) | Where-Object { $_ -match '^[a-p]{32}$' }).Count
        Say ('extensions file: {0} entries; YUMRAM reads {1} from {2}; the new one is in use: {3}' -f $xn,$j.ExtCount,(Split-Path ([string]$j.ExtPath) -Leaf),($j.ExtSha -eq $xsha))
        if($j.ExtSha -ne $xsha -or [int]$j.ExtCount -ne $xn -or $j.ExtPath -ne (Join-Path ([string]$j.Folder) 'extensions.txt')){ Stop-Check 1 'YUMRAM did not load the extensions file' }
    }else{ Say 'no extensions file in this build; the one that is online stays' }

    # ---- every file of the list, right after, after 3 minutes, and after Defender's own scan of the folder
    Add-Type -AssemblyName System.IO.Compression.FileSystem; $files=@{}; $za=[IO.Compression.ZipFile]::OpenRead($zip); $hash=[Security.Cryptography.SHA256]::Create()
    try{ foreach($e in $za.Entries){ $s=$e.Open(); try{ $files[$e.Name]=[BitConverter]::ToString($hash.ComputeHash($s)) }finally{ $s.Dispose() } } }finally{ $za.Dispose() }
    if($xsha){ $files['extensions.txt']=[BitConverter]::ToString($hash.ComputeHash([IO.File]::ReadAllBytes($xf))) }
    function Get-Gone{ @($files.Keys | Where-Object { $ok=$false; try{ $s=[IO.File]::OpenRead((Join-Path ([string]$j.Folder) $_)); try{ $ok=([BitConverter]::ToString($hash.ComputeHash($s)) -eq $files[$_]) }finally{ $s.Dispose() } }catch{}; -not $ok }) }
    $g=@(Get-Gone); Say ('{0} files in the list; not whole right after: {1} {2}' -f $files.Count,$g.Count,($g -join ', ')); Test-Reports; if($g.Count){ Stop-Check 1 'files of the list are missing or changed' }
    Say 'next: 3 minutes of waiting, then the files again'
    Start-Sleep 180; Test-Reports; $g=@(Get-Gone); Say ('3 minutes later, not whole: {0}' -f $g.Count); if($g.Count){ Stop-Check 1 'files of the list went missing' }
    Say 'next: Defender scans the list folder'
    try{ Start-MpScan -ScanType CustomScan -ScanPath ([string]$j.Folder) -ErrorAction Stop; Say 'Defender scanned the list folder; next: the files again' }catch{ Test-Reports; Stop-Check 2 ('Defender could not scan the folder: '+$_.Exception.Message) }
    Start-Sleep 45; Test-Reports; $g=@(Get-Gone); Say ('after that scan, not whole: {0}' -f $g.Count); if($g.Count){ Stop-Check 1 'files of the list went missing after the scan' }

    # ---- is Defender awake? The harmless antivirus test file must be reported, or "nothing reported" means nothing
    Say 'next: the harmless test file'
    try{ Invoke-WebRequest -Uri 'https://secure.eicar.org/eicar.com' -OutFile (Join-Path $share 'eicar.com') -UseBasicParsing; [void][IO.File]::ReadAllBytes((Join-Path $share 'eicar.com')) }catch{ Say ('the test file: {0}' -f $_.Exception.Message) }
    $seen=$false; $t0=Get-Date; for($i=0;$i -lt 60 -and -not $seen;$i++){ Start-Sleep 5; Read-Reports; $seen=@($script:Reports | Where-Object { $_.Threat -match 'EICAR' }).Count -gt 0 }
    $defsEnd=[string](Get-Mp).AntivirusSignatureVersion
    Test-Reports
    if($seen){ Say ('the test file was reported after {0:N0} s' -f ((Get-Date)-$t0).TotalSeconds) }
    else{ $err=@(); $l=@(Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-Windows Defender/Operational';StartTime=$since} -ErrorAction SilentlyContinue -ErrorVariable err); Say ('Defender''s event log since the start: {0} entries ({1}); {2}' -f $l.Count,((@($l | Group-Object Id | ForEach-Object { '{0} x{1}' -f $_.Name,$_.Count })) -join ', '),(@($err | Select-Object -First 1) -join '')) }
    if(-not $seen){ Stop-Check 2 'Defender did not report the harmless test file, so it may be asleep' }
    Stop-Check 0 ('the published YUMRAM {0} loaded all {1} files and Defender reported none of them; it did report the test file' -f $rel.tag_name,$files.Count)
}catch{
    Say ('stopped: {0}' -f $_.Exception.Message); if(Get-Command Test-Reports -ErrorAction SilentlyContinue){ try{ Test-Reports }catch{} }; Stop-Check 2 'the check itself stopped'
}
