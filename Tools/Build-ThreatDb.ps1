#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
5.27.2 (user: "why don't we create our own base from these open sources"): builds YUMRAM's own threat database - extra
detection rules for YUMRAM's own scanner (Core\ScanEngine.cs). Run daily by .github/workflows/threat-db.yml.

  1. Collect  - malware-family YARA rules from open rule sets (Yara-Rules: GPL-2.0; Neo23x0 signature-base: DRL 1.1,
                credit kept in each file). Generic "suspicious", hacking-tool and exploit rules are left out on purpose:
                they flag legitimate admin tools.
  2. Compile  - 5.27.6: YUMRAM's own engine (Core\ScanEngine.cs) must read at least one rule of each file.
  3. Clean    - the whole set scans a clean corpus (Windows' own programs) with YUMRAM's engine; a rule that flags a clean
                file is switched off (yumram_disabled.txt). 5.27.9: ClamAV is no longer used anywhere (user: "remove clam av
                from program completely") - not here either. 28 Dec 2026: the rules on YUMRAM's own list
                (Core\Rules\yumram-false-alarms.txt) are switched off too. YARA Forge's set is taken whole, so a rule in
                it that names an everyday tool is switched off there, by its name.
  4. Package  - plus YUMRAM's own rules (Core\Rules\yumram-own.yar) and, when an abuse.ch Auth-Key is given,
                MalwareBazaar's recent malware hashes; zipped with a manifest and SHA-256.

  powershell -File Tools\Build-ThreatDb.ps1 -OutDir dist\threat-db [-AbuseChKey <key>] [-CleanDir C:\Windows\System32]
#>
param([string]$OutDir='',[string]$AbuseChKey='',[string[]]$CleanDir=@(),[int]$CleanMaxFiles=12000)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
if(-not $OutDir){ $OutDir=Join-Path $root 'dist\threat-db' }
# 5.27.6: the workflow passes the key as an environment variable - an empty "-AbuseChKey ''" argument made
# powershell -File stop with MissingArgument when the secret is not set, so the database was never published.
if(-not $AbuseChKey -and $env:ABUSECH_AUTH_KEY){ $AbuseChKey=$env:ABUSECH_AUTH_KEY }
if(-not $CleanDir.Count){ $CleanDir=@((Join-Path $env:windir 'System32'),(Join-Path $env:windir 'SysWOW64'),$env:ProgramFiles,${env:ProgramFiles(x86)}) | Where-Object { $_ } }
[Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$work=Join-Path $env:TEMP ('yum-threatdb-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $work | Out-Null
$rules=Join-Path $work 'rules'; New-Item -ItemType Directory $rules | Out-Null
$log=New-Object System.Collections.Generic.List[string]
function Note([string]$t){ $log.Add($t); Write-Host $t }

# --- 1. Collect -------------------------------------------------------------------------------------------------
$sources=@(
    @{Name='yararules';Zip='https://github.com/Yara-Rules/rules/archive/refs/heads/master.zip';Licence='GPL-2.0 (https://github.com/Yara-Rules/rules)';Pick={ param($rel) $rel -match '^malware[\\/][^\\/]+\.yara?$' -and $rel -notmatch '(?i)generic|_index|APT_|TOOLKIT_|Exploit' }}
    @{Name='sigbase';Zip='https://github.com/Neo23x0/signature-base/archive/refs/heads/master.zip';Licence='Detection Rule License 1.1 (https://github.com/Neo23x0/signature-base) - author credit kept';Pick={ param($rel) $rel -match '^yara[\\/](crime|mal)_[^\\/]+\.yara?$' }}
    # 5.27.6: YARA Forge "core" - rules from 40+ public repositories, already checked for quality and false alarms.
    @{Name='yaraforge';Zip='https://github.com/YARAHQ/yara-forge/releases/latest/download/yara-forge-rules-core.zip';Licence='Each rule keeps its own author and licence in its meta (YARA Forge, https://github.com/YARAHQ/yara-forge)';Pick={ param($rel) $rel -match 'yara-rules-core\.yar$' };NoTop=$true}
    # 5.27.8: ESET's published malware rules (BSD-2-Clause), one file per threat report.
    @{Name='eset';Zip='https://github.com/eset/malware-ioc/archive/refs/heads/master.zip';Licence='BSD-2-Clause (https://github.com/eset/malware-ioc) - ESET, spol. s r.o.';Pick={ param($rel) $rel -match '\.yara?$' }}
)
$picked=@()
foreach($s in $sources){
    $zip=Join-Path $work ($s.Name+'.zip'); $dir=Join-Path $work $s.Name
    Note ('Downloading {0} …' -f $s.Zip)
    $wc=New-Object Net.WebClient; $wc.Headers['User-Agent']='YUMRAM-ThreatDb'; try{ $wc.DownloadFile($s.Zip,$zip) } finally { $wc.Dispose() }
    Add-Type -AssemblyName System.IO.Compression.FileSystem; [IO.Compression.ZipFile]::ExtractToDirectory($zip,$dir)
    $top=if($s['NoTop']){ $dir }else{ @(Get-ChildItem -LiteralPath $dir -Directory)[0].FullName }
    foreach($f in @(Get-ChildItem -LiteralPath $top -Recurse -File -Include *.yar,*.yara)){
        $rel=$f.FullName.Substring($top.Length+1)
        if(-not (& $s.Pick $rel)){ continue }
        $txt=[IO.File]::ReadAllText($f.FullName)
        # 5.27.6: rules that use modules (pe, math, hash) are kept - YUMRAM's own engine reads them.
        $name=('yumram_{0}_{1}.yar' -f $s.Name,([IO.Path]::GetFileNameWithoutExtension($f.Name) -replace '[^A-Za-z0-9_-]','_'))
        $header="// From {0}`r`n// Licence: {1}`r`n// Original file: {2}`r`n" -f $s.Name,$s.Licence,($rel -replace '\\','/')
        [IO.File]::WriteAllText((Join-Path $rules $name),$header+$txt,(New-Object Text.UTF8Encoding $false))
        $picked+=$name
    }
    Note ('  {0}: {1} candidate rule files' -f $s.Name,@($picked | Where-Object { $_ -like "yumram_$($s.Name)_*" }).Count)
}
$own=Join-Path $root 'Core\Rules\yumram-own.yar'   # 5.27.6: ships with YUMRAM for its own scanner too
if(Test-Path -LiteralPath $own){ Copy-Item -LiteralPath $own -Destination (Join-Path $rules 'yumram_own.yar'); $picked+='yumram_own.yar' }

# --- 2. Compile: YUMRAM's own engine must read at least one rule of each file -----------------------------------------
Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $root 'Core\ScanEngine.cs'))) -ReferencedAssemblies 'System.IO.Compression'
$ok=@(); $bad=0; $ruleTotal=0; $ruleSkipped=0
foreach($n in $picked){
    $p=Join-Path $rules $n; $e=New-Object YumScan.Engine; $base=$e.RuleCount
    try{ $e.LoadRulesFile($p) }catch{}
    $got=$e.RuleCount-$base; $ruleSkipped+=$e.Report.Skipped
    if($got -gt 0){ $ok+=$n; $ruleTotal+=$got } else { $bad++; Remove-Item -LiteralPath $p -Force }
}
Note ('Compile check (YUMRAM engine): {0} rule files, {1:N0} rules read, {2:N0} rules use features not built yet, {3} files dropped.' -f $ok.Count,$ruleTotal,$ruleSkipped,$bad)
if(-not $ok.Count){ throw 'No rule file loads in the YUMRAM engine - nothing to publish.' }

# --- 3. Clean corpus: a rule that flags a clean Windows program is switched off (yumram_disabled.txt) ----------------------
$clean=@(foreach($d in $CleanDir){ if(Test-Path -LiteralPath $d){ Get-ChildItem -LiteralPath $d -File -Include *.exe,*.dll,*.sys,*.jar -Recurse -ErrorAction SilentlyContinue | Select-Object -First ([int]($CleanMaxFiles/[math]::Max(1,$CleanDir.Count))) | ForEach-Object FullName } })
$all=New-Object YumScan.Engine; foreach($n in $ok){ try{ $all.LoadRulesFile((Join-Path $rules $n)) }catch{} }
$fp=@{}
$all.UseHeuristics=$false; $all.RegexBudgetMs=2000   # rules only; a generous regex budget so a false alarm is not missed
$swc=[Diagnostics.Stopwatch]::StartNew()
foreach($h in @($all.ScanFilesParallel([string[]]$clean))){ if(-not $fp.ContainsKey($h.Threat)){ $fp[$h.Threat]=$h.Path } }
Note ('Clean scan: {0:N0} files in {1:N0} s on {2} processors; {3} regex strings without a literal anchor, regex budget reached on {4} files.' -f $clean.Count,$swc.Elapsed.TotalSeconds,[Environment]::ProcessorCount,$all.RegexAlwaysCount,$all.RegexBudgetHits)
$fp.Remove('EICAR_Test_File')
# 28 Dec 2026 (CEO, D-252): YUMRAM's own list of switched-off rules (Core\Rules\yumram-false-alarms.txt) goes into the database
# too, as that file's header says. So a rule put on it is off in every published version after the next daily build, not only
# after the next release. Rule names are told apart by capital letters, as the engine does. The test file's rule can't be put on it.
$ownList=Join-Path $root 'Core\Rules\yumram-false-alarms.txt'
if(-not (Test-Path -LiteralPath $ownList)){ throw 'The list of switched-off rules (Core\Rules\yumram-false-alarms.txt) is missing - nothing is built.' }
$ownOff=@([IO.File]::ReadAllLines($ownList) | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') })
if($ownOff -ccontains 'EICAR_Test_File'){ throw 'The test file''s rule is on the list of switched-off rules - nothing is built.' }
$off=New-Object 'System.Collections.Generic.SortedSet[string]' ([StringComparer]::Ordinal)
foreach($r in $fp.Keys){ [void]$off.Add($r) }
$ownAdded=@($ownOff | Where-Object { $off.Add($_) })
[IO.File]::WriteAllLines((Join-Path $rules 'yumram_disabled.txt'),[string[]]@($off))
foreach($r in ($fp.Keys | Sort-Object)){ Note ('  switched off {0}: flagged clean {1}' -f $r,$fp[$r]) }
Note ('Clean-corpus check: {0} clean Windows files scanned, {1} rule(s) switched off for false alarms.' -f $clean.Count,$fp.Count)
foreach($r in $ownAdded){ Note ('  switched off {0}: on the list Core\Rules\yumram-false-alarms.txt' -f $r) }
Note ('List of switched-off rules: {0} more rule name(s) from Core\Rules\yumram-false-alarms.txt; {1} in all.' -f $ownAdded.Count,$off.Count)

# --- 4a. 5.27.8: known-malware hashes from published threat reports (no key needed) -----------------------------------
# User: "it should just be our antivirus". ClamAV's strength is its millions of hashes; these open sources give YUMRAM's
# own engine hashes too: Neo23x0 signature-base (DRL 1.1), ESET malware-ioc (BSD-2-Clause), Cisco Talos IOCs (CC0-1.0)
# Palo Alto Unit 42 IOCs (MIT), PRODAFT malware-ioc (MIT) and Mandiant red_team_tool_countermeasures (BSD-2-Clause).
# Sophos and Volexity publish IOCs too but without a clear licence, so they are left out. A hash that matches a clean
# Windows file is dropped.
$iocHashes=@{}
$iocCount=[ordered]@{}
function Add-IocHash([string]$Hash,[string]$Source,[string]$Family){
    $h=$Hash.ToLowerInvariant(); if($iocHashes.ContainsKey($h)){ return }
    $fam=($Family -replace '[^A-Za-z0-9]+','_').Trim('_'); if($fam.Length -gt 40){ $fam=$fam.Substring(0,40).Trim('_') }; if(-not $fam){ $fam='Report' }
    $iocHashes[$h]=('YUMRAM.IOC.{0}.{1}' -f $Source,$fam); $iocCount[$Source]=1+[int]$iocCount[$Source]
}
function Get-TopFolder([string]$Base,[string]$Path){ $rel=$Path.Substring($Base.Length).TrimStart([char]92,[char]47); return ($rel -split '[\\/]')[0] }
try{
    $sbTop=@(Get-ChildItem -LiteralPath (Join-Path $work 'sigbase') -Directory)[0].FullName
    $sbFile=Join-Path $sbTop 'iocs\hash-iocs.txt'
    if([IO.File]::Exists($sbFile)){ foreach($l in [IO.File]::ReadLines($sbFile)){ $m=[regex]::Match($l,'^([0-9a-fA-F]{64}|[0-9a-fA-F]{40}|[0-9a-fA-F]{32});(.*)$'); if($m.Success){ Add-IocHash $m.Groups[1].Value 'SigBase' (($m.Groups[2].Value -split ' - ')[0]) } } }
}catch{ Note ('  signature-base hashes skipped: {0}' -f $_.Exception.Message) }
$feeds=@(
    @{Name='ESET';Zip='https://github.com/eset/malware-ioc/archive/refs/heads/master.zip';All=$true}
    @{Name='Talos';Zip='https://github.com/Cisco-Talos/IOCs/archive/refs/heads/main.zip';All=$false}
    @{Name='Unit42';Zip='https://github.com/pan-unit42/iocs/archive/refs/heads/master.zip';All=$false;Skip='^cryptocurrency_miners$'}   # a 2018 list of 629,000 miner samples: big and stale
    @{Name='Prodaft';Zip='https://github.com/prodaft/malware-ioc/archive/refs/heads/master.zip';All=$false}   # MIT; 5.27.8
    @{Name='Mandiant';Zip='https://github.com/mandiant/red_team_tool_countermeasures/archive/refs/heads/master.zip';All=$false}   # BSD-2-Clause; stolen red-team tools (2020), 5.27.8
)
foreach($fd in $feeds){
    try{
        $zip=Join-Path $work ('ioc-'+$fd.Name+'.zip'); $dir=Join-Path $work ('ioc-'+$fd.Name)
        Note ('Downloading {0} …' -f $fd.Zip)
        $wc=New-Object Net.WebClient; $wc.Headers['User-Agent']='YUMRAM-ThreatDb'; try{ $wc.DownloadFile($fd.Zip,$zip) } finally { $wc.Dispose() }
        # Only text is unpacked: some reports ship sample programs (e.g. ransomware decryptors) that an antivirus on the build machine would block.
        Add-Type -AssemblyName System.IO.Compression.FileSystem; $za=[IO.Compression.ZipFile]::OpenRead($zip)
        try{ foreach($en in $za.Entries){ if(-not $en.Name -or $en.Length -ge 50MB -or [IO.Path]::GetExtension($en.Name).ToLowerInvariant() -notin '.txt','.csv','.md','.json','.yar','.yara','.rules','.ioc','.sha256','.md5','.sha1','.xml','.html','.tsv',''){ continue }; $out=Join-Path $dir $en.FullName; [void][IO.Directory]::CreateDirectory((Split-Path $out)); try{ [IO.Compression.ZipFileExtensions]::ExtractToFile($en,$out,$true) }catch{} } } finally { $za.Dispose() }
        $top=@(Get-ChildItem -LiteralPath $dir -Directory)[0].FullName
        foreach($f in @(Get-ChildItem -LiteralPath $top -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Length -lt 50MB -and $_.Extension -notin '.zip','.png','.jpg','.gif','.pdf','.7z','.gz','.exe','.dll','.bin','.apk' })){
            $fam=Get-TopFolder $top $f.FullName
            if($fd['Skip'] -and $fam -match $fd.Skip){ continue }
            if($fam -eq $f.Name){ $fam=[IO.Path]::GetFileNameWithoutExtension($f.Name) }
            $txt=''; try{ $txt=[IO.File]::ReadAllText($f.FullName) }catch{ continue }
            # ESET lists md5/sha1/sha256 in files named samples.*; the others are reports, where only SHA-256 is taken
            # (a 32-hex value there can be a mutex or GUID, never a 64-hex one).
            $rx=if($fd.All -and $f.Name -match '^samples\.(md5|sha1)$'){'\b[0-9a-fA-F]{32}\b|\b[0-9a-fA-F]{40}\b'}else{'\b[0-9a-fA-F]{64}\b'}
            foreach($m in [regex]::Matches($txt,$rx)){ Add-IocHash $m.Value $fd.Name $fam }
        }
        Note ('  {0}: {1:N0} hashes' -f $fd.Name,[int]$iocCount[$fd.Name])
    }catch{ Note ('  {0} hashes skipped: {1}' -f $fd.Name,$_.Exception.Message) }
}
if($iocHashes.Count){
    # Clean check: a hash that belongs to a clean Windows file (a report listing a legitimate file it abused) is dropped.
    $dropped=0
    foreach($c in $clean){ try{ $h=(Get-FileHash -LiteralPath $c -Algorithm SHA256).Hash.ToLowerInvariant(); if($iocHashes.ContainsKey($h)){ $iocHashes.Remove($h); $dropped++ } }catch{} }
    [IO.File]::WriteAllLines((Join-Path $rules 'yumram_iocs.hsb'),[string[]]@($iocHashes.Keys | Sort-Object | ForEach-Object { '{0}:*:{1}:73' -f $_,$iocHashes[$_] }))
    $ok+='yumram_iocs.hsb'
    Note ('Report hashes: {0:N0} known-malware hashes from {1} ({2} dropped: they match clean Windows files).' -f $iocHashes.Count,(($iocCount.Keys | ForEach-Object { '{0} {1:N0}' -f $_,$iocCount[$_] }) -join ', '),$dropped)
}

# --- 4. Hashes (optional) and package ----------------------------------------------------------------------------------
$hashCount=0
if($AbuseChKey){
    try{
        Note 'Downloading MalwareBazaar recent SHA-256 list (abuse.ch, Auth-Key) …'
        $wc=New-Object Net.WebClient; $wc.Headers['User-Agent']='YUMRAM-ThreatDb'; $wc.Headers['Auth-Key']=$AbuseChKey
        $txt=$wc.DownloadString('https://bazaar.abuse.ch/export/txt/sha256/recent/'); $wc.Dispose()
        $hashes=@($txt -split "`r?`n" | Where-Object { $_ -match '^[0-9a-fA-F]{64}$' } | Select-Object -Unique)
        # sha256:*:name:73 lines (the .hsb layout YUMRAM's engine reads).
        [IO.File]::WriteAllLines((Join-Path $rules 'yumram_malwarebazaar.hsb'),[string[]]@($hashes | ForEach-Object { '{0}:*:YUMRAM.MalwareBazaar.{1}:73' -f $_.ToLowerInvariant(),$_.Substring(0,12).ToLowerInvariant() }))
        $hashCount=$hashes.Count; $ok+='yumram_malwarebazaar.hsb'
        Note ('  {0} malware hashes added.' -f $hashCount)
    }catch{ Note ('  MalwareBazaar skipped: {0}' -f $_.Exception.Message) }
}
New-Item -ItemType Directory $OutDir -Force | Out-Null
$stamp=(Get-Date).ToUniversalTime().ToString('yyyyMMdd')
$manifest=[ordered]@{Version=$stamp;Built=(Get-Date).ToUniversalTime().ToString('o');RuleFiles=@($ok | Where-Object { $_ -like '*.yar' }).Count;Rules=$ruleTotal;RulesSwitchedOff=$off.Count;Hashes=($hashCount+$iocHashes.Count);Files=@($ok)+@('yumram_disabled.txt');Sources=@($sources | ForEach-Object { [ordered]@{Name=$_.Name;Licence=$_.Licence} });CleanFilesScanned=$clean.Count}
[IO.File]::WriteAllText((Join-Path $rules 'yumram-threat-db.json'),($manifest | ConvertTo-Json -Depth 4),(New-Object Text.UTF8Encoding $false))
$zip=Join-Path $OutDir 'yumram-threat-db.zip'; if(Test-Path -LiteralPath $zip){ Remove-Item -LiteralPath $zip -Force }
Add-Type -AssemblyName System.IO.Compression.FileSystem; [IO.Compression.ZipFile]::CreateFromDirectory($rules,$zip)
$h=(Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
[IO.File]::WriteAllText((Join-Path $OutDir 'yumram-threat-db.sha256'),("{0}  yumram-threat-db.zip`n" -f $h))
# --- 5. 5.27.8: known-malicious browser extensions (MalExt Sentry, CC BY 4.0) - a separate release file, NOT in the zip:
# YUMRAM 5.27.7 and older refuse a zip with files they do not know, so the zip keeps its old shape.
try{
    $csv=Join-Path $work 'malext.csv'
    Note 'Downloading the known-malicious browser extension list (MalExt Sentry) …'
    $wc=New-Object Net.WebClient; $wc.Headers['User-Agent']='YUMRAM-ThreatDb'; try{ $wc.DownloadFile('https://raw.githubusercontent.com/toborrm9/malicious_extension_sentry/main/Malicious-Extensions.csv',$csv) } finally { $wc.Dispose() }
    $ids=@(& (Join-Path $PSScriptRoot 'Select-ExtensionIds.ps1') -Csv $csv)   # 22 Dec 2026: without extension-exceptions.txt; stops when the source looks broken
    $hdr=@('# Known-malicious browser extension IDs (Chrome, Edge, Brave, Opera, Vivaldi), one per line. Built '+$stamp+'.','# Extension IOC data from malext.io (malicious_extension_sentry), licensed under CC BY 4.0: https://creativecommons.org/licenses/by/4.0/','# Source: https://github.com/toborrm9/malicious_extension_sentry - modified: IDs only, without the ones in Tools/extension-exceptions.txt.')
    [IO.File]::WriteAllLines((Join-Path $OutDir 'yumram-extensions.txt'),[string[]]($hdr+$ids))
    Note ('Malicious browser extensions: {0:N0} IDs.' -f $ids.Count)
}catch{ Note ('  Malicious extension list skipped: {0}' -f $_.Exception.Message) }
[IO.File]::WriteAllLines((Join-Path $OutDir 'build-log.txt'),[string[]]$log)
Note ('Threat database {0}: {1} rule files, {2} hashes, {3:N0} KB, SHA-256 {4}' -f $stamp,$manifest.RuleFiles,$manifest.Hashes,((Get-Item $zip).Length/1KB),$h)
Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
