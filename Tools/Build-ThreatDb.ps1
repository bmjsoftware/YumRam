#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
5.27.2 (user: "why don't we create our own base from these open sources"): builds YUMRAM's own threat database - extra
detection rules that ClamAV loads next to its official virus list. Run daily by .github/workflows/threat-db.yml.

  1. Collect  - malware-family YARA rules from open rule sets (Yara-Rules: GPL-2.0; Neo23x0 signature-base: DRL 1.1,
                credit kept in each file). Generic "suspicious", hacking-tool and exploit rules are left out on purpose:
                they flag legitimate admin tools.
  2. Compile  - every rule file must load in ClamAV (ClamAV understands only part of YARA); files that do not, are dropped.
  3. Clean    - the whole set scans a clean corpus (Windows' own programs); a rule file that flags a clean file is dropped.
  4. Package  - plus YUMRAM's own rules (Tools\ThreatDb\yumram-own.yar) and, when an abuse.ch Auth-Key is given,
                MalwareBazaar's recent malware hashes; zipped with a manifest and SHA-256.

  powershell -File Tools\Build-ThreatDb.ps1 -ClamScan <clamscan.exe> -OutDir dist\threat-db [-AbuseChKey <key>] [-CleanDir C:\Windows\System32]
#>
param([Parameter(Mandatory=$true)][string]$ClamScan,[string]$OutDir='',[string]$AbuseChKey='',[string[]]$CleanDir=@(),[int]$CleanMaxFiles=12000)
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
)
$picked=@()
foreach($s in $sources){
    $zip=Join-Path $work ($s.Name+'.zip'); $dir=Join-Path $work $s.Name
    Note ('Downloading {0} …' -f $s.Zip)
    $wc=New-Object Net.WebClient; $wc.Headers['User-Agent']='YUMRAM-ThreatDb'; try{ $wc.DownloadFile($s.Zip,$zip) } finally { $wc.Dispose() }
    Add-Type -AssemblyName System.IO.Compression.FileSystem; [IO.Compression.ZipFile]::ExtractToDirectory($zip,$dir)
    $top=@(Get-ChildItem -LiteralPath $dir -Directory)[0].FullName
    foreach($f in @(Get-ChildItem -LiteralPath $top -Recurse -File -Include *.yar,*.yara)){
        $rel=$f.FullName.Substring($top.Length+1)
        if(-not (& $s.Pick $rel)){ continue }
        $txt=[IO.File]::ReadAllText($f.FullName)
        if($txt -match '(?m)^\s*import\s+"'){ continue }   # modules (pe, math, ...) are not supported by ClamAV
        $name=('yumram_{0}_{1}.yar' -f $s.Name,([IO.Path]::GetFileNameWithoutExtension($f.Name) -replace '[^A-Za-z0-9_-]','_'))
        $header="// From {0}`r`n// Licence: {1}`r`n// Original file: {2}`r`n" -f $s.Name,$s.Licence,($rel -replace '\\','/')
        [IO.File]::WriteAllText((Join-Path $rules $name),$header+$txt,(New-Object Text.UTF8Encoding $false))
        $picked+=$name
    }
    Note ('  {0}: {1} candidate rule files' -f $s.Name,@($picked | Where-Object { $_ -like "yumram_$($s.Name)_*" }).Count)
}
$own=Join-Path $root 'Core\Rules\yumram-own.yar'   # 5.27.6: ships with YUMRAM for its own scanner too
if(Test-Path -LiteralPath $own){ Copy-Item -LiteralPath $own -Destination (Join-Path $rules 'yumram_own.yar'); $picked+='yumram_own.yar' }

# --- 2. Compile: ClamAV must load each file on its own ----------------------------------------------------------------
$probe=Join-Path $work 'probe.txt'; [IO.File]::WriteAllText($probe,'YUMRAM threat database load test')
$ok=@(); $bad=0
foreach($n in $picked){
    $p=Join-Path $rules $n
    $ErrorActionPreference='Continue'; $out=@(& $ClamScan --no-summary ('--database='+$p) $probe 2>&1 | ForEach-Object { [string]$_ }); $ErrorActionPreference='Stop'
    if($LASTEXITCODE -in 0,1 -and -not (@($out) -match '(?i)error|malformed|can''t')){ $ok+=$n } else { $bad++; Remove-Item -LiteralPath $p -Force }
}
Note ('Compile check: {0} rule files load in ClamAV, {1} dropped.' -f $ok.Count,$bad)
if(-not $ok.Count){ throw 'No rule file loads in ClamAV - nothing to publish.' }

# --- 3. Clean corpus: drop any rule file that flags a clean Windows program ---------------------------------------------
$clean=@(foreach($d in $CleanDir){ if(Test-Path -LiteralPath $d){ Get-ChildItem -LiteralPath $d -File -Include *.exe,*.dll,*.sys -Recurse -ErrorAction SilentlyContinue | Select-Object -First ([int]($CleanMaxFiles/[math]::Max(1,$CleanDir.Count))) | ForEach-Object FullName } })
$list=Join-Path $work 'clean.txt'; [IO.File]::WriteAllLines($list,[string[]]$clean)
$fp=@{}
$ErrorActionPreference='Continue'; $out=@(& $ClamScan --no-summary --infected ('--database='+$rules) ('--file-list='+$list) 2>&1 | ForEach-Object { [string]$_ }); $ErrorActionPreference='Stop'
foreach($l in @($out)){ $m=[regex]::Match([string]$l,'^(.+?):\s+YARA\.([^.\s]+)\S*\s+FOUND'); if($m.Success){ $fp[$m.Groups[2].Value]=$m.Groups[1].Value } }
if($fp.Count){
    foreach($rule in $fp.Keys){
        foreach($n in @($ok)){ $p=Join-Path $rules $n; if((Test-Path -LiteralPath $p) -and ([IO.File]::ReadAllText($p) -match ('(?m)^\s*(private\s+|global\s+)*rule\s+'+[regex]::Escape($rule)+'\b'))){ Remove-Item -LiteralPath $p -Force; $ok=@($ok | Where-Object { $_ -ne $n }); Note ('  dropped {0}: rule {1} flagged clean {2}' -f $n,$rule,$fp[$rule]) } }
    }
}
Note ('Clean-corpus check: {0} clean Windows files scanned, {1} rule(s) with false alarms removed; {2} rule files kept.' -f $clean.Count,$fp.Count,$ok.Count)

# --- 4. Hashes (optional) and package ----------------------------------------------------------------------------------
$hashCount=0
if($AbuseChKey){
    try{
        Note 'Downloading MalwareBazaar recent SHA-256 list (abuse.ch, Auth-Key) …'
        $wc=New-Object Net.WebClient; $wc.Headers['User-Agent']='YUMRAM-ThreatDb'; $wc.Headers['Auth-Key']=$AbuseChKey
        $txt=$wc.DownloadString('https://bazaar.abuse.ch/export/txt/sha256/recent/'); $wc.Dispose()
        $hashes=@($txt -split "`r?`n" | Where-Object { $_ -match '^[0-9a-fA-F]{64}$' } | Select-Object -Unique)
        # ClamAV hash database, size unknown: sha256:*:name:73 (needs engine level 73+, ClamAV 0.98.7 and newer).
        [IO.File]::WriteAllLines((Join-Path $rules 'yumram_malwarebazaar.hsb'),[string[]]@($hashes | ForEach-Object { '{0}:*:YUMRAM.MalwareBazaar.{1}:73' -f $_.ToLowerInvariant(),$_.Substring(0,12).ToLowerInvariant() }))
        $hashCount=$hashes.Count; $ok+='yumram_malwarebazaar.hsb'
        Note ('  {0} malware hashes added.' -f $hashCount)
    }catch{ Note ('  MalwareBazaar skipped: {0}' -f $_.Exception.Message) }
}
New-Item -ItemType Directory $OutDir -Force | Out-Null
$stamp=(Get-Date).ToUniversalTime().ToString('yyyyMMdd')
$manifest=[ordered]@{Version=$stamp;Built=(Get-Date).ToUniversalTime().ToString('o');RuleFiles=@($ok | Where-Object { $_ -like '*.yar' }).Count;Hashes=$hashCount;Files=@($ok);Sources=@($sources | ForEach-Object { [ordered]@{Name=$_.Name;Licence=$_.Licence} });CleanFilesScanned=$clean.Count}
[IO.File]::WriteAllText((Join-Path $rules 'yumram-threat-db.json'),($manifest | ConvertTo-Json -Depth 4),(New-Object Text.UTF8Encoding $false))
$zip=Join-Path $OutDir 'yumram-threat-db.zip'; if(Test-Path -LiteralPath $zip){ Remove-Item -LiteralPath $zip -Force }
Add-Type -AssemblyName System.IO.Compression.FileSystem; [IO.Compression.ZipFile]::CreateFromDirectory($rules,$zip)
$h=(Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
[IO.File]::WriteAllText((Join-Path $OutDir 'yumram-threat-db.sha256'),("{0}  yumram-threat-db.zip`n" -f $h))
[IO.File]::WriteAllLines((Join-Path $OutDir 'build-log.txt'),[string[]]$log)
Note ('Threat database {0}: {1} rule files, {2} hashes, {3:N0} KB, SHA-256 {4}' -f $stamp,$manifest.RuleFiles,$hashCount,((Get-Item $zip).Length/1KB),$h)
Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
