#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
5.29.3: the release gate. Scans the built files with Microsoft Defender, with today's definitions, BEFORE anything is
published (.github/workflows/release.yml). Any finding, and any scan that does not finish, stops the release.

GitHub's Windows machines come with Defender turned down: C:\ and D:\ are skipped, archives are not opened and the cloud
check is off. A scan there passes anything. So this first puts normal settings back (it only ever turns protection up),
updates the definitions, and must find the harmless antivirus test file from eicar.org - alone and in a zip - before a
"clean" answer counts.

If a release file is found: nothing is published. The file goes to Microsoft for a check; the build is not changed or
repeated until one gets past. Once Microsoft has cleared it, the release workflow is started again for the same tag. The
build is reproducible, so the draft it makes has exactly the files that were checked.

A pass is not a promise: it says what this machine found with today's definitions. A home PC, with real-time protection
and its own cloud check, can still decide differently, today or later.

Runs only on GitHub's throwaway machines: scanning a release file on somebody's own PC can make Defender remove the
YUMRAM installed there.
  -Dir dist -Version 5.29.3    scan the zip, everything in it, and the installer
  -Known <folder>              only report what Defender says about each file in it (a finding does not fail): shows
                               whether this machine sees what users' PCs see
  -TestCloudUnreachable        only for the test of this gate: acts as if the cloud check could not be reached. It can only
                               make this refuse, never pass; release.yml never uses it (DefenderGateTest)
#>
param([string]$Dir,[string]$Version,[string]$Known,[switch]$TestCloudUnreachable)
$ErrorActionPreference='Stop'
if([string]$env:GITHUB_ACTIONS -ne 'true'){ throw 'This runs only on a GitHub Actions machine, never on a PC.' }
if(-not $Known -and (-not $Dir -or -not $Version)){ throw 'Give -Dir and -Version, or -Known.' }
$work=Join-Path $env:RUNNER_TEMP ('defender-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $work | Out-Null
$report=New-Object System.Collections.Generic.List[string]
function Say([string]$Text){ $report.Add($Text); Write-Host $Text }

function Get-MpCmdRun{
    # The newest scanner Windows has: ...\Platform\4.18.x\MpCmdRun.exe, else the one that came with Windows.
    $best=$null; $platform=Join-Path $env:ProgramData 'Microsoft\Windows Defender\Platform'
    if(Test-Path -LiteralPath $platform){
        $best=Get-ChildItem -LiteralPath $platform -Directory | Where-Object { $_.Name -match '^4\.\d+\.\d+\.\d+' -and (Test-Path -LiteralPath (Join-Path $_.FullName 'MpCmdRun.exe')) } |
            Sort-Object { [version]($_.Name -replace '-.*$','') } -Descending | Select-Object -First 1
    }
    $exe=$(if($best){ Join-Path $best.FullName 'MpCmdRun.exe' }else{ Join-Path $env:ProgramFiles 'Windows Defender\MpCmdRun.exe' })
    if(-not (Test-Path -LiteralPath $exe)){ throw 'Microsoft Defender is not on this machine, so the release cannot be checked. Nothing is published.' }
    return $exe
}
function Invoke-Mp([string[]]$Arguments){
    $eap=$ErrorActionPreference; $ErrorActionPreference='Continue'
    try{ $o=& $script:mp @Arguments 2>&1; $code=$LASTEXITCODE }finally{ $ErrorActionPreference=$eap }
    return [pscustomobject]@{Code=[int]$code;Text=(($o | ForEach-Object { "$_" }) -join "`n")}
}
function Get-NamedFiles([string]$Text){
    # D-052: every file Defender names, with its checksum, so a report can be tied to an exact file. "x.zip->y" is y inside x.zip.
    # Reads only; a file that can't be read is still listed.
    foreach($p in @([regex]::Matches($Text,'(?mi)^\s*(?:container)?file\s*:\s*(.+?)\s*$') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)){
        $file=($p -split '->')[0]; $sum='not readable'
        try{ $sum=(Get-FileHash -LiteralPath $file -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant() }catch{}
        $name=$p; if($name.StartsWith($script:work+'\',[StringComparison]::OrdinalIgnoreCase)){ $name=$name.Substring($script:work.Length+1) }
        '  Defender names: {0}  SHA-256{1} {2}' -f $name,$(if($p -match '->'){' of the archive'}else{''}),$sum
    }
}
function Get-Verdict([string]$Path){
    # Found = Defender named a threat; Clean = it said there is none. Anything else is an error, never a pass.
    # -DisableRemediation: report only, the file stays as it is (and skipped folders are scanned too).
    $r=Invoke-Mp @('-Scan','-ScanType','3','-File',$Path,'-DisableRemediation')
    $names=@([regex]::Matches($r.Text,'(?m)^\s*Threat\s+:\s*(.+?)\s*$') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
    $state='Error'
    if($names.Count -or $r.Code -eq 2){ $state='Found' }
    elseif($r.Code -eq 0 -and $r.Text -match 'found no threats'){ $state='Clean' }
    return [pscustomobject]@{State=$state;Names=$names;Code=$r.Code;Text=$r.Text}
}

try{
    # Samples are never sent from this machine: set first, read back, and go on only when Windows took it.
    function Test-NeverSend($Value){ return ("$Value" -eq '2') }
    try{ Set-MpPreference -SubmitSamplesConsent NeverSend -ErrorAction Stop }catch{ Say ('setting "never send samples": {0}' -f $_.Exception.Message) }
    $consentNow=$null; try{ $consentNow=(Get-MpPreference -ErrorAction Stop).SubmitSamplesConsent }catch{}
    Say ('Defender on this machine: sample sending reads "{0}" (2 = never send)' -f $consentNow)
    if(-not (Test-NeverSend $consentNow)){ throw 'Not checked: Windows did not take "never send samples" on this machine, so no file is scanned here.' }
    Write-Host '::notice title=Defender on this machine::samples not sent; not equal to a home PC with Windows'' defaults'   # said with every result of this check
    if($TestCloudUnreachable){ Say 'TEST: cloud check reported as unreachable' }
    # ---- normal settings, as on a user's PC
    $was=Get-MpPreference
    foreach($x in @($was.ExclusionPath)){ if($x){ Remove-MpPreference -ExclusionPath $x } }
    foreach($x in @($was.ExclusionExtension)){ if($x){ Remove-MpPreference -ExclusionExtension $x } }
    foreach($x in @($was.ExclusionProcess)){ if($x){ Remove-MpPreference -ExclusionProcess $x } }
    Set-MpPreference -DisableArchiveScanning $false -DisableBlockAtFirstSeen $false -MAPSReporting Advanced -SubmitSamplesConsent NeverSend -PUAProtection Enabled
    $mp=Get-MpCmdRun
    $u=Invoke-Mp @('-SignatureUpdate')
    if($u.Code -ne 0){ $u=Invoke-Mp @('-SignatureUpdate','-MMPC') }
    if($u.Code -ne 0){ throw ("Defender's definitions could not be updated (code {0}): {1}" -f $u.Code,$u.Text) }
    $mp=Get-MpCmdRun   # an update can bring a newer scanner
    $s=Get-MpComputerStatus; $now=Get-MpPreference; $left=@(@($now.ExclusionPath)+@($now.ExclusionExtension)+@($now.ExclusionProcess) | Where-Object { $_ })
    Say ('Defender: definitions {0} ({1:yyyy-MM-dd HH:mm}), engine {2}' -f $s.AntivirusSignatureVersion,$s.AntivirusSignatureLastUpdated,$s.AMEngineVersion)
    Say ('Real-time protection on this machine: {0}' -f $(if([bool]$s.RealTimeProtectionEnabled){ 'on' }else{ 'off' }))   # every result names it
    if(-not $s.AMServiceEnabled -or -not $s.AntivirusEnabled){ throw 'Defender is switched off on this machine, so the release cannot be checked.' }
    if(((Get-Date)-$s.AntivirusSignatureLastUpdated).TotalHours -gt 48){ throw 'Defender''s definitions are more than two days old, so the release cannot be checked.' }
    if($left.Count){ throw ('Not checked: Defender still skips {0}' -f ($left -join ', ')) }
    if($now.DisableArchiveScanning -or [int]$now.MAPSReporting -eq 0 -or $now.DisableBlockAtFirstSeen){ throw ('Not checked: Defender''s normal settings did not come back (archives off {0}, cloud {1}, first-seen check off {2}).' -f $now.DisableArchiveScanning,$now.MAPSReporting,$now.DisableBlockAtFirstSeen) }
    # It was only just switched on, so it gets up to three minutes to connect. Without it there is never a pass.
    for($try=1;$try -le 10;$try++){
        if($TestCloudUnreachable){ $maps=[pscustomobject]@{Code=1;Text='TEST'}; break }
        $maps=Invoke-Mp @('-ValidateMapsConnection')
        if($maps.Code -eq 0){ break }
        if($try -eq 1){ Say ('Cloud check: no connection yet (code {0}): {1}' -f $maps.Code,($maps.Text -replace '\s+',' ')) }
        if($try -lt 10){ Start-Sleep -Seconds 20 }
    }
    Say ('Cloud check: {0}' -f $(if($maps.Code -eq 0){'reachable'}else{'NOT reachable (code '+$maps.Code+')'}))
    if($maps.Code -ne 0){ throw 'Not checked: Defender''s cloud check could not be reached. Users'' PCs use it, so a scan without it says too little. Start the workflow again later.' }

    # ---- can this scan find anything? The harmless antivirus test file, from its official source.
    [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
    $test=Join-Path $work 'control'; New-Item -ItemType Directory -Path $test | Out-Null
    foreach($f in 'eicar.com','eicar_com.zip'){
        $to=Join-Path $test $f
        Invoke-WebRequest -Uri ('https://secure.eicar.org/{0}' -f $f) -OutFile $to -UseBasicParsing
        $v=Get-Verdict $to
        Say ('Control {0}: {1} {2}' -f $f,$v.State,($v.Names -join ', ')); foreach($n in @(Get-NamedFiles $v.Text)){ Say $n }
        if($v.State -ne 'Found'){ throw ('Defender did not find the test file {0}, so its answer means nothing here (code {1}): {2}' -f $f,$v.Code,$v.Text) }
    }

    if($Known){
        foreach($f in @(Get-ChildItem -LiteralPath $Known -File | Sort-Object Name)){
            $v=Get-Verdict $f.FullName
            Say ('Known file {0} (SHA-256 {1}): {2} {3}' -f $f.Name,(Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash.ToLowerInvariant(),$v.State,($v.Names -join ', ')); foreach($n in @(Get-NamedFiles $v.Text)){ Say $n }
        }
        return
    }

    # ---- the release: YUMRAM.exe, everything else in the zip, the zip and the installer
    $zip=Join-Path $Dir ('YUMRAM-{0}.zip' -f $Version); $setup=Join-Path $Dir ('YUMRAM-Setup-{0}.exe' -f $Version)
    foreach($f in $zip,$setup){ if(-not (Test-Path -LiteralPath $f)){ throw ('Missing {0}' -f $f) } }
    $zip=(Resolve-Path -LiteralPath $zip).Path; $setup=(Resolve-Path -LiteralPath $setup).Path
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $un=Join-Path $work 'package'; [IO.Compression.ZipFile]::ExtractToDirectory($zip,$un)
    $exe=Join-Path $un 'YUMRAM.exe'; if(-not (Test-Path -LiteralPath $exe)){ throw 'The zip has no YUMRAM.exe.' }
    $found=@(); $errors=@()
    foreach($t in @(@('YUMRAM.exe',$exe),@('everything in the zip',$un),@([IO.Path]::GetFileName($zip),$zip),@([IO.Path]::GetFileName($setup),$setup))){
        $v=Get-Verdict $t[1]
        Say ('{0}: {1} {2}' -f $t[0],$v.State,($v.Names -join ', ')); foreach($n in @(Get-NamedFiles $v.Text)){ Say $n }
        if($v.State -eq 'Found'){ $found+=('{0} ({1})' -f $t[0],($v.Names -join ', ')) }
        elseif($v.State -ne 'Clean'){ $errors+=('{0} (code {1}): {2}' -f $t[0],$v.Code,$v.Text) }
    }
    foreach($f in $exe,$zip,$setup){ Say ('SHA-256 {0}  {1}' -f (Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash.ToLowerInvariant(),[IO.Path]::GetFileName($f)) }
    if($found.Count){ throw ('Microsoft Defender flags this release: {0}. Nothing is published. Send the file to Microsoft for a check; do not change or repeat the build to get past it.' -f ($found -join '; ')) }
    if($errors.Count){ throw ('The scan did not finish, so nothing is published: {0}' -f ($errors -join '; ')) }
    Say 'Microsoft Defender finds nothing in this release.'
}finally{
    if($env:GITHUB_STEP_SUMMARY){ Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Encoding UTF8 -Value (@('### Microsoft Defender check','','```')+@($report)+@('```')) }
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
