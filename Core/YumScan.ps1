#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.27.6 (user: "we want to create our own antivirus ... remove whatever we are temporarily using ... once ours
# surpasses theirs"): YUMRAM's own scanner. The engine (Core\ScanEngine.cs) is YUMRAM's code: known-malware hashes,
# a YARA-language rule engine and zip archives - no ClamAV, no YARA library, no Microsoft Defender. Rules: YUMRAM's own
# (Core\Rules) plus the daily-built YUMRAM threat database (<settings>\threat-db). 5.27.8: the only scanner - ClamAV is
# no longer used (user: "it should just be our antivirus").
# 5.27.9: a Quick scan also reads the memory of the programs running now (ScanMemory); 5.29.3: only of this account's own programs.

$script:YumScanEngine=$null; $script:YumScanEngineStamp=''

function Get-YumScanEngineSource { return (Join-Path $PSScriptRoot 'ScanEngine.cs') }

function Initialize-YumScanEngineType {
    # Compiles the engine once per process. 5.28.9 (GitHub #59): the engine is told a hash of the exact text it was
    # built from (CodeStamp) - the clean-file memory is kept while the engine is the same, whatever YUMRAM's version.
    if('YumScan.Engine' -as [type]){ return }
    $src=[IO.File]::ReadAllText((Get-YumScanEngineSource))
    Add-YumCompiledType -TypeName 'YumScan.Engine' -Source $src -ReferencedAssemblies @('System.IO.Compression')
    $sha=[Security.Cryptography.SHA256]::Create()
    try{ [YumScan.Engine]::CodeStamp='src:'+(($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($src)) | Select-Object -First 16 | ForEach-Object { $_.ToString('x2') }) -join '') }finally{ $sha.Dispose() }
}

function Initialize-YumScanEngine {
    # Builds (or reuses) the engine with every rule and hash file loaded. Cached until a rule file changes.
    param([switch]$Force)
    Initialize-YumScanEngineType
    $files=@()
    $own=Join-Path $PSScriptRoot 'Rules'
    # 5.29.3 (Q-018): Windows PowerShell ignores -Include next to -LiteralPath, so every text file here was read as rules.
    if([IO.Directory]::Exists($own)){ $files+=@(Get-ChildItem -LiteralPath $own -File -Recurse | Where-Object { $_.Extension -in '.yar','.yara','.hsb','.hdb' -or $_.Name -eq 'yumram-false-alarms.txt' }) }
    $db=$null; try{ $db=Get-YumThreatDbFolder }catch{}
    if($db -and [IO.Directory]::Exists($db)){ $files+=@(Get-ChildItem -LiteralPath $db -File | Where-Object { ($_.Name -match '^yumram_.+\.(yar|yara|hsb|hdb)$' -and $_.Name -ne 'yumram_own.yar') -or $_.Name -eq 'yumram_disabled.txt' }) }
    $stamp=(@($files | Sort-Object FullName | ForEach-Object { '{0}|{1}|{2}' -f $_.FullName,$_.Length,$_.LastWriteTimeUtc.Ticks }) -join ';')
    if(-not $Force -and $script:YumScanEngine -and $script:YumScanEngineStamp -eq $stamp){ return $script:YumScanEngine }
    $e=New-Object YumScan.Engine
    foreach($f in $files){
        try{ if($f.Name -in 'yumram_disabled.txt','yumram-false-alarms.txt'){ $e.LoadDisabledFile($f.FullName) } elseif($f.Extension -in '.hsb','.hdb'){ $e.LoadHashFile($f.FullName) } else { $e.LoadRulesFile($f.FullName) } }
        catch{ [void]$e.Report.Problems.Add(('{0}: {1}' -f $f.Name,$_.Exception.Message)) }
    }
    $script:YumScanEngine=$e; $script:YumScanEngineStamp=$stamp
    return $e
}

function Get-YumScanEngineInfo {
    $e=Initialize-YumScanEngine
    return [pscustomobject]@{Rules=$e.RuleCount;Skipped=$e.Report.Skipped;Hashes=$e.HashCount;Files=$e.Report.Files;Problems=@($e.Report.Problems)}
}

function Test-YumScanFile {
    # One file: @(@{Path;Threat;Layer;Detail}).
    param([Parameter(Mandatory=$true)][string]$Path)
    $e=Initialize-YumScanEngine
    return @($e.ScanFile($Path))
}

function Test-YumInsideYumramCopy {
    # True for a script, text or archive file (or a file inside such an archive) in a folder that is a YUMRAM copy:
    # it (or a folder up to 6 levels above) holds App\YUMRAM.ps1 and Core\YumScan.ps1.
    param([string]$Path)
    $file=([string]$Path -split '>',2)[0]
    if($file -notmatch '(?i)\.(ps1|psm1|psd1|xaml|cs|json|txt|md|yar|yara|zip|log)$'){ return $false }
    try{
        $d=[IO.Path]::GetDirectoryName($file)
        for($i=0;$i -lt 7 -and $d;$i++){
            if([IO.File]::Exists((Join-Path $d 'App\YUMRAM.ps1')) -and [IO.File]::Exists((Join-Path $d 'Core\YumScan.ps1'))){ return $true }
            $d=[IO.Path]::GetDirectoryName($d)
        }
    }catch{}
    return $false
}

function Test-YumThreatDbCopy {
    # 5.28.5: True for a copy of YUMRAM's threat database somewhere else (a backup, an older download): a file named
    # yumram-threat-db.json, or yumram-threat-db.zip whose entries are all rule and fingerprint lists (no programs or
    # scripts), or a find inside such a zip. Those files list virus signatures on purpose; they cannot run.
    param([string]$Path)
    $file=([string]$Path -split '>',2)[0]
    $n=[IO.Path]::GetFileName($file)
    if($n -ieq 'yumram-threat-db.json'){ return $true }
    if($n -ine 'yumram-threat-db.zip'){ return $false }
    try{
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
        $z=[IO.Compression.ZipFile]::OpenRead($file)
        try{ foreach($en in $z.Entries){ if($en.Name -and $en.Name -notmatch '(?i)\.(json|yar|yara|hsb|hdb|txt|md)$'){ return $false } }; return $true }finally{ $z.Dispose() }
    }catch{ return $false }
}

function Get-YumScanSigner {
    # The signer's name when a file carries a valid Authenticode signature, else ''. -Cache: a hashtable reused per scan.
    param([string]$Path,[hashtable]$Cache)
    if($Cache -and $Cache.ContainsKey($Path)){ return [string]$Cache[$Path] }
    $by=''
    try{ $s=Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop; if($s.Status -eq 'Valid' -and $s.SignerCertificate){ $cn=[string]$s.SignerCertificate.GetNameInfo([Security.Cryptography.X509Certificates.X509NameType]::SimpleName,$false); $by=$(if($cn){$cn}else{'its maker'}) } }catch{}
    if($Cache){ $Cache[$Path]=$by }
    return $by
}

function Test-YumScanFileIsProgram {
    # 5.28.8 (GitHub #35): True when a file's first bytes are a program's (Windows MZ, Linux ELF, Java class or macOS
    # Mach-O) or a script with "#!" - whatever its name. Unreadable = True (count it, to be safe).
    param([string]$Path)
    try{
        $fs=[IO.File]::Open($Path,'Open','Read','ReadWrite,Delete')
        try{ $b=New-Object byte[] 4; $n=$fs.Read($b,0,4) }finally{ $fs.Dispose() }
        if($n -lt 2){ return $false }
        if(($b[0] -eq 0x4D -and $b[1] -eq 0x5A) -or ($b[0] -eq 0x23 -and $b[1] -eq 0x21)){ return $true }
        if($n -ge 4){ $m=[BitConverter]::ToUInt32($b,0); if($m -in 0x464C457F,0xBEBAFECA,0xFEEDFACE,0xFEEDFACF,0xCEFAEDFE,0xCFFAEDFE){ return $true } }
        return $false
    }catch{ return $true }
}

function Get-YumScanFindFileKind {
    # 5.28.8 (GitHub #35, whole-PC scan): what a rule find's file is, from its last name part (the file itself, a file
    # inside an archive, a hidden stream's host). 'Web' = website code or e-mail; 'Run' = Windows (or a tool it ships)
    # runs it or opens code in it - programs, scripts, shortcuts, Office and PDF files, archives; 'Data' = anything else
    # that is not a program by its first bytes (pictures, databases, caches, game data, dictionaries, extensionless text).
    param([string]$Path)
    $parts=[string]$Path -split '>'
    $leaf=($parts[-1] -replace '^.*[\\/]','') -replace ':.*$',''
    $ext=[IO.Path]::GetExtension($leaf).TrimStart('.').ToLowerInvariant()
    if($ext -match '^(php\d?|phtml|phar|inc|aspx?|ashx|asmx|jspx?|cfm|cgi|pl|pm|m?js|cjs|s?html?|xhtml|hta|svg|eml|msg|mbox)$'){ return 'Web' }
    if($ext -match '^(exe|dll|sys|scr|cpl|ocx|com|pif|msi|msp|mst|msix|appx|appxbundle|efi|drv|mui|bat|cmd|ps1|psm1|psd1|ps1xml|vbs|vbe|jse|wsf|wsh|wsc|sct|lnk|url|scf|reg|inf|jar|class|pyw?|py[cdoz]|rb|lua|sh|bash|so|ko|dylib|elf|apk|dex|mht|mhtml|xml|xslt?|do[ct][mx]?|xl[stam]|xls[bmx]|xlt[mx]|xlam|pp[ast][mx]?|pptx|potm|ppsx|ppam|rtf|pdf|one|onepkg|chm|hlp|iso|img|vhdx?|zip|rar|7z|asar|crx|xpi|vsix|nupkg|whl|egg|cab|gz|tgz|tar|bz2|xz|lzh|arj|ace|swf|xll|wll|iqy|slk|application|appref-ms|settingcontent-ms|library-ms|search-ms|gadget|xbap|msc|diagcab|website|job)$'){ return 'Run' }
    # A name with no known kind: the file itself is checked by its first bytes. Inside a container, only when the
    # container is itself a data file (a browser cache entry that holds compressed text); a file in a real archive
    # (.zip, .jar...) or a hidden stream is counted as before.
    if([string]$Path -match '^[A-Za-z]:\\.*:'){ return 'Run' }
    if($parts.Count -gt 1){ if($ext -eq '' -and (Get-YumScanFindFileKind -Path $parts[0]) -eq 'Data'){ return 'Data' }; return 'Run' }
    if(-not (Test-YumScanFileIsProgram -Path $Path)){ return 'Data' }
    return 'Run'
}

function Format-YumScanSize {
    param([long]$Bytes)
    if($Bytes -ge 1GB){ return ('{0:N1} GB' -f ($Bytes/1GB)) }
    return ('{0:N0} MB' -f ($Bytes/1MB))
}

function Get-YumScanBigSkipped {
    # 5.28.8 (GitHub #35, CEO: "shown to the user, never silent"): the files a scan did not read because they are over
    # 200 MB - biggest first, each with what it is. A virtual disk (WSL, Hyper-V, VirtualBox, VMware) holds a whole
    # computer; the programs inside it are checked when they run there.
    param($Engine)
    $out=@(foreach($s in @($Engine.BigSkipped.ToArray())){
        $i=([string]$s).IndexOf('|'); if($i -lt 1){ continue }
        $p=([string]$s).Substring($i+1); $ext=[IO.Path]::GetExtension($p).ToLowerInvariant()
        $kind=$(if($ext -in '.vhd','.vhdx','.avhd','.avhdx','.vmdk','.vdi','.qcow2','.hdd'){'Virtual disk'}elseif($ext -in '.iso','.img'){'Disc image'}elseif($ext -in '.zip','.7z','.rar','.pak','.cab','.tar','.gz'){'Archive'}else{'Large file'})
        [pscustomobject]@{Path=$p;Bytes=[long]([string]$s).Substring(0,$i);Kind=$kind}
    })
    return @($out | Sort-Object Bytes -Descending)
}

function Select-YumCountedScanFinds {
    # 5.28.5 (user: "it's catching a lot of stuff that aren't viruses" - 102 finds on a clean PC, none real). A RULE find
    # is not counted when:
    #  - the program is validly signed by its maker (Authenticode) - a pattern rule alone is weak evidence against a
    #    signed program (Chrome's helper, Overwolf's updater); a known-malware FINGERPRINT (hash) always counts;
    #  - it is in YUMRAM's own folder or its threat database, whose files hold virus signatures and attack examples on
    #    purpose (its tests, old release zips, the rules themselves).
    # Returns @{Kept;Dropped} - Dropped items carry Why.
    param([object[]]$Found)
    $kept=New-Object System.Collections.Generic.List[object]; $dropped=New-Object System.Collections.Generic.List[object]
    $own=@(); foreach($p in @([string]$script:Yum.Root,(Join-Path ([string]$script:Yum.ConfigDirectory) 'threat-db'))){ try{ if($p){ $own+=([IO.Path]::GetFullPath($p).TrimEnd('\')+'\') } }catch{} }
    $sig=@{}
    foreach($h in @($Found)){
        if($null -eq $h){ continue }
        $why=''
        if([string]$h.Layer -eq 'rule'){
            $path=[string]$h.Path
            foreach($o in $own){ if($path.StartsWith($o,[StringComparison]::OrdinalIgnoreCase)){ $why='part of YUMRAM itself (its own files hold virus signatures and test examples)'; break } }
            # Another YUMRAM copy (a developer's folder, old release zips): only its scripts, text and archives - a program
            # file there is still counted.
            if(-not $why -and (Test-YumInsideYumramCopy -Path $path)){ $why='part of a YUMRAM copy (its scripts hold attack examples for its own tests)' }
            if(-not $why -and (Test-YumThreatDbCopy -Path $path)){ $why='a copy of YUMRAM''s threat database (it holds virus signatures on purpose)' }
            # 5.28.6 (GitHub #35): a text, log or data file cannot run - a chat log or a note that mentions malware words
            # ("powershell -nop -w hidden -enc", "Hacker") matched script and malware rules. Applies to the file itself, a
            # file inside an archive and a hidden stream alike (the last part of the name). Fingerprints still count.
            # 5.28.7 (QA): two kinds of text file ARE the thing a rule looks for, so they always count: the EICAR antivirus
            # test file (eicar.org hands it out as eicar.com.txt) and crypto-miner settings (XMRig's is config.json, so
            # .json is not on the list at all).
            # 5.28.8 (GitHub #35): a miner's settings file (.json, .conf...) still counts - a chat log or note that merely
            # mentions "stratum+tcp" does not.
            $leaf=(([string]$path -split '>')[-1] -replace '^.*[\\/]','') -replace ':.*$',''
            $minerConf=([string]$h.Threat -match '(?i)xmrig|miner|monero|cryptonight|coinhive' -and $leaf -match '(?i)\.(json|conf|cfg|ini|ya?ml|toml|txt)$')
            if(-not $why -and [string]$h.Threat -notmatch '(?i)eicar' -and -not $minerConf){
                if($leaf -match '(?i)\.(txt|log|md|markdown|jsonl|ndjson|csv|tsv)$'){ $why='a text or log file - it cannot run, so words in it that a rule looks for are not a threat' }
            }
            # 5.28.8 (GitHub #35, whole-PC scan): rules written for searching a running program's memory (JPCERT's
            # MalConfScan, "memory" rules) match ordinary code and data in files.
            # QA (5.28.8): code with no file header (shellcode, a beacon) is kept in a .bin or .dat and read by a side-loaded
            # DLL - a rule that names such a payload still counts on a data file, and a memory rule (a raw payload looks
            # like memory) does too. On run2's 872,235 files no such rule hit a data file.
            $kind=''; $payload=(('{0} {1}' -f $h.Threat,$h.Detail) -match '(?i)shellcode|beacon|stager|payload|meterpreter|loader')
            if(-not $why -and $h.PSObject.Properties['MemoryRule'] -and [bool]$h.MemoryRule){
                $kind=Get-YumScanFindFileKind -Path $path
                if(-not ($payload -and $kind -eq 'Data')){ $why='a rule written for searching a program''s memory while it runs - on a file it matches ordinary code' }
            }
            if(-not $why -and [string]$h.Threat -notmatch '(?i)eicar' -and -not $minerConf){
                if(-not $kind){ $kind=Get-YumScanFindFileKind -Path $path }
                $rf=$(if($h.PSObject.Properties['RuleFile']){ [string]$h.RuleFile }else{ '' })
                # Website and e-mail rules (Magento shop skimmers, PHP mailers): "eval(", "base64_decode(", "X-PHP-Script"
                # are everyday words in Python, Vim and Perl files - they count only on website code and e-mails.
                if($rf -match '(?i)_(Magento_[a-z]+|Mailers)\.yara?$' -and $kind -ne 'Web'){ $why='a rule for website code or e-mails - this file is neither' }
                # A file that is not a program by its name or its first bytes cannot run: a picture, a database, a browser
                # cache, game data or a dictionary holding words a rule looks for is not a threat.
                elseif($kind -eq 'Data' -and -not $payload){ $why='a data file (not a program or script) - it cannot run, so words in it that a rule looks for are not a threat' }
            }
            # The file itself (not a file inside an archive, not a hidden stream) - its signature.
            if(-not $why -and $path -notmatch '>' -and $path -notmatch '^[A-Za-z]:\\.*:' -and $path -match '(?i)\.(exe|dll|sys|msi|ocx|scr|cpl)$'){
                $by=Get-YumScanSigner -Path $path -Cache $sig
                if($by){ $why=('validly signed by {0} - a pattern rule alone is not enough against a signed program' -f $by) }
            }
        }elseif([string]$h.Layer -eq 'heuristic'){
            # 5.28.5 (user: "our virus scanner said found 100 so virus which is incorrect"): a heuristic is a guess from
            # traits (a packed section, an odd name) - not counted against a program its maker validly signed, nor against
            # a hidden data stream of such a program in Program Files (only an administrator can write there; HidHide's
            # updater keeps its updater.dll that way). Fingerprints and rules still count there.
            $path=[string]$h.Path
            if($path -notmatch '>'){
                $host1=$path; $stream=$false
                if($path -match '^(?<f>[A-Za-z]:\\[^:]+):[^\\]+$'){ $host1=$Matches['f']; $stream=$true }
                $pf=@(); foreach($v in @($env:ProgramFiles,${env:ProgramFiles(x86)},$env:ProgramW6432)){ if($v){ $pf+=($v.TrimEnd('\')+'\') } }
                $inPf=$false; foreach($o in $pf){ if($host1.StartsWith($o,[StringComparison]::OrdinalIgnoreCase)){ $inPf=$true } }
                if($host1 -match '(?i)\.(exe|dll|sys|msi|ocx|scr|cpl)$' -and (-not $stream -or $inPf)){
                    $by=Get-YumScanSigner -Path $host1 -Cache $sig
                    if($by){ $why=$(if($stream){ 'a hidden part of a program validly signed by {0} in Program Files - a heuristic guess alone is not enough there' -f $by }else{ 'validly signed by {0} - a heuristic guess alone is not enough against a signed program' -f $by }) }
                }
            }
        }
        if($why){ $dropped.Add(($h | Select-Object *,@{n='Why';e={$why}})) }else{ $kept.Add($h) }
    }
    return [pscustomobject]@{Kept=$kept.ToArray();Dropped=$dropped.ToArray()}
}

function Invoke-YumOwnScan {
    # Runs a scan for the Security page and background jobs: $Shared gets Files, Current, Phase and
    # Found (Path, Threat); returns @{Success;Files;Found;Message;Log;Errors;Seconds}.
    # 5.29.3 (line 203): -Whole = a Quick or Full scan. Only one that ran to its end replaces the finds listed before; after
    # any other scan they stay in the report, and so in the list and the Health check, until they are dealt with.
    param([string[]]$Targets,$Shared,[switch]$Memory,[switch]$Whole)
    if($null -eq $Shared){ $Shared=[hashtable]::Synchronized(@{Cancel=$false;Found=[Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList))}) }
    if($null -eq $Shared['Found']){ $Shared['Found']=[Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList)) }
    $Shared.Phase='Loading YUMRAM''s rules…'; $Shared.Files=0; $Shared.Started=Get-Date
    $sw=[Diagnostics.Stopwatch]::StartNew()
    $e=Initialize-YumScanEngine
    $exclude=@()
    try{ $exclude+=(Get-YumClamAvPaths).Quarantine }catch{}
    try{ $exclude+=(Join-Path $script:Yum.ConfigDirectory 'scan-quarantine') }catch{}
    # 5.27.9: Microsoft Store apps live in WindowsApps, which only Windows can write to (signed packages only); their scripts
    # set off the "suspicious script" check (slideshowNative.js). Nothing else can put a file there.
    try{ if($env:ProgramFiles){ $exclude+=(Join-Path $env:ProgramFiles 'WindowsApps') } }catch{}
    $budget0=$e.RegexBudgetHits   # the engine is reused: count this scan only
    # 5.28.4 (user: "can we make full scan fast"): files found clean before and unchanged since are not read again
    # (Core\ScanEngine.cs, clean-file memory). 5.28.9 (GitHub #59): kept across threat-database and YUMRAM updates - after
    # the daily database update a remembered file is checked only against the new rules and hashes; the engine's own
    # stamp (a hash of ScanEngine.cs and its settings) still starts it over when the engine changes.
    $cleanFile=$null
    try{
        $cleanFile=Join-Path $script:Yum.ConfigDirectory 'scan-clean.bin'
        $e.LoadCleanCache($cleanFile,'yumram')
    }catch{ $cleanFile=$null; try{ $e.ForgetCleanCache() }catch{} }
    $e.ScanTree([string[]]$Targets,$Shared,[string[]]$exclude)
    if($cleanFile){ try{ $e.SaveCleanCache($cleanFile) }catch{} }
    # 5.27.9: a Quick scan also reads the memory of the programs running now (code that never touched the disk).
    $memCount=0; $memLeft=0
    if($Memory -and -not $Shared['Cancel']){
        $Shared.Phase='Checking the programs running now (memory)…'
        $m0=$e.MemoryProcesses; $l0=$e.MemoryLeftAlone; $mem=@($e.ScanMemory($Shared)); $memCount=$e.MemoryProcesses-$m0; $memLeft=$e.MemoryLeftAlone-$l0
        foreach($h in $mem){ [void]$Shared.Found.Add($h) }
    }
    $partly=[int]($e.RegexBudgetHits-$budget0)
    # 5.28.5: rule finds on signed programs and in YUMRAM's own folder are not counted (listed in the report instead).
    $sel=Select-YumCountedScanFinds -Found @($Shared.Found)
    foreach($d in @($sel.Dropped)){ foreach($x in @($Shared.Found.ToArray())){ if([string]$x.Path -eq [string]$d.Path -and [string]$x.Threat -eq [string]$d.Threat){ $Shared.Found.Remove($x) } } }
    $found=@($sel.Kept)
    $detFiles=@($found | Where-Object { [string]$_.Layer -ne 'memory' } | ForEach-Object { [string]$_.Path } | Select-Object -Unique).Count
    $skippedAll=[int]$e.Skipped+[int]$e.LinksSkipped+[int]$e.OnlineOnlySkipped
    $tooBig=0; $vdisk=0; try{ $tooBig=[int]$e.BigSkippedTotal; $vdisk=@(Get-YumScanBigSkipped -Engine $e | Where-Object { $_.Kind -eq 'Virtual disk' }).Count }catch{}
    $cov=[pscustomobject]@{Detected=$detFiles;Partly=[int]$e.PartlyRead;Unreadable=[int]$e.Errors;Skipped=$skippedAll;TooBig=$tooBig;VirtualDisks=$vdisk;Excluded=[int]$e.Excluded;UnsupportedRules=[int]$e.Report.Skipped
        Clean=[Math]::Max(0,[int]$Shared.Files-$detFiles-[int]$e.PartlyRead-[int]$e.Errors-$skippedAll)}
    $stopped=[bool]$Shared['Cancel']; $ranToEnd=([bool]$Whole -and -not $stopped)
    $log=$null
    try{
        $log=Join-Path $script:Yum.ConfigDirectory 'last-yumram-scan.txt'
        $earlier=@(); if(-not $ranToEnd){ $earlier=@(Get-YumScanFindsLeft | Where-Object { $p=[string]$_.Path; $l=[string]$_.Line; -not @($found | Where-Object { [string]$_.Path -eq $p -or ('{0}: {1} ({2})' -f $_.Path,$_.Threat,$_.Layer) -eq $l }).Count }) }
        $lines=@(('YUMRAM scan {0:u} - engine: {1:N0} rules, {2:N0} hashes' -f (Get-Date),$e.RuleCount,$e.HashCount),('Scanned: '+($Targets -join '; ')),('Files: {0:N0}, found: {1}, unreadable: {2}, skipped (empty or over 200 MB): {3}, unchanged since checked clean: {5:N0}, {4:N1} s' -f [int]$Shared.Files,$found.Count,$e.Errors,$e.Skipped,$sw.Elapsed.TotalSeconds,$e.CleanSkipped))
        if($memCount -or $memLeft){ $lines+=('Memory of {0:N0} of your running programs checked. {1:N0} left alone: Windows'' sign-in program, protected programs, other accounts'' programs and those Windows gave no answer about.' -f $memCount,$memLeft) }
        # 5.28.9 (#59): after a threat-database update, files checked clean before are only checked against what is new.
        try{ if($e.DeltaChecked -or $e.HashOnlyChecked -or $e.FullRechecked){ $lines+=('Checked clean before, so only checked against the threat database''s new rules ({3:N0}) and hashes: {0:N0} file(s); only against its new hashes: {1:N0}; in full again: {2:N0}.' -f $e.DeltaChecked,$e.HashOnlyChecked,$e.FullRechecked,$e.DeltaRuleCount) } }catch{}
        # 5.28.8 (#59): where the time went, summed over all workers - for support and speed work.
        try{ $tps=[double][YumScan.Engine]::TicksPerSecond; $pt=@($e.PhaseTicks | ForEach-Object { '{0:N0}' -f ($_/$tps) }) -join '/'
            $lines+=('Time (all workers): reading {0:N0} s for {1:N0} MB, waiting for memory {2:N0} s, inside archives {3:N0} s, patterns {4} s, {5:N0} file(s) ran alone, {6:N0} memory clean-up(s).' -f ($e.ReadTicks/$tps),($e.BytesRead/1MB),($e.GateWaitTicks/$tps),($e.ArchiveTicks/$tps),$pt,$e.AloneRuns,$e.Collections) }catch{}
        if($e.ChangedDuringScan){ $lines+=('{0:N0} file(s) changed while they were being checked (another program was writing them); they are checked again next scan and must be scanned again before quarantine.' -f $e.ChangedDuringScan) }   # 5.28.4 (#15)
        if($e.StreamsScanned){ $lines+=('{0:N0} hidden data stream(s) (NTFS alternate data streams) checked as well.' -f $e.StreamsScanned) }
        $big=@(Get-YumScanBigSkipped -Engine $e)
        if($big.Count){
            $lines+=('Too big to check (over 200 MB) - not read, never called clean: {0:N0} file(s){1}' -f [int]$cov.TooBig,$(if([int]$cov.TooBig -gt $big.Count){' (the first {0} named)' -f $big.Count}else{''}))
            foreach($b in $big){ $lines+=('  {0}, {1}: {2}' -f $b.Kind,(Format-YumScanSize $b.Bytes),$b.Path) }
        }
        if($e.LinksSkipped){ $lines+=('{0:N0} link(s) or junction(s) not followed (they point to another place).' -f $e.LinksSkipped) }
        if($e.OnlineOnlySkipped){ $lines+=('{0:N0} online-only cloud file(s) not opened (reading them would download them); they are checked once they are on this PC.' -f $e.OnlineOnlySkipped) }
        if($partly){ $lines+=('{0:N0} large file(s) reached the time limit for the slowest rules and were checked by the rest (a different set each file).' -f $partly) }
        # 5.28.4 (GitHub #11): every file ends in one of these groups - no file is called clean that was not read in full.
        if($e.PartlyRead){ $lines+=('{0:N0} file(s) were checked only in part (very large or damaged archives, unreadable parts, or the rule time limit): nothing was found in what was read, but they are not counted as clean and are read again next scan.' -f $e.PartlyRead) }
        if($e.Excluded){ $lines+=('{0:N0} folder(s) or file(s) skipped on purpose (YUMRAM''s quarantine, Microsoft Store apps).' -f $e.Excluded) }
        if($e.Report.Skipped){ $lines+=('{0:N0} rule(s) in the threat database use features YUMRAM''s scanner does not support and were left out ({1:N0} rules in use).' -f $e.Report.Skipped,$e.RuleCount) }
        $lines+=('Result: {0:N0} clean, {1:N0} with a find, {2:N0} partly checked, {3:N0} unreadable, {4:N0} skipped (empty or over 200 MB, links, online-only), {5:N0} excluded.' -f $cov.Clean,$cov.Detected,$cov.Partly,$cov.Unreadable,$cov.Skipped,$cov.Excluded)
        foreach($h in $found){ $lines+=('{0}: {1} ({2})' -f $h.Path,$h.Threat,$h.Layer) }
        if($earlier.Count){ $lines+=('Found by an earlier scan and still there ({0}):' -f $earlier.Count); foreach($h in $earlier){ $lines+=[string]$h.Line } }
        if(@($sel.Dropped).Count){ $lines+=('Not counted ({0}): a rule matched, but -' -f @($sel.Dropped).Count); foreach($h in @($sel.Dropped)){ $lines+=('  {0} [{1}]: {2}' -f $h.Path,$h.Threat,$h.Why) } }
        [IO.File]::WriteAllLines($log,[string[]]$lines)
    }catch{}
    return [pscustomobject]@{Success=$true;Files=[int]$Shared.Files;Found=$found;Message=$(if($stopped){'Stopped.'}else{''});Whole=$ranToEnd;Log=$log;Errors=$e.Errors;Seconds=[math]::Round($sw.Elapsed.TotalSeconds,1);Rules=$e.RuleCount;Hashes=$e.HashCount;PartlyChecked=$partly;MemoryChecked=$memCount;Coverage=$cov}
}

function Test-YumOwnScanEngine {
    # 5.27.8 (user: "we are still using clam av when it should just be our antivirus"): YUMRAM's own scanner is the only
    # scanner. Kept as a function so older callers keep working.
    return $true
}

function Get-YumOwnScanState {
    # LastScan = the last Quick or Full scan that ran to its end. Found = the listed finds that are still there (lines 203, 205).
    $cfg=$script:Yum.Config; $last=$null; $files=[int]$cfg['OwnScanFiles']; $found=[int]$cfg['OwnScanFound']
    try{ if($cfg['OwnScanLast']){ $last=[datetime]::Parse([string]$cfg['OwnScanLast'],[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind) } }catch{}
    if($null -ne $last -and [string]$cfg['OwnScanWhole'] -ne [string]$cfg['OwnScanLast']){
        # Saved by an older version, which also kept the date of a stopped scan or of one folder. The weekly scan's own note
        # was only ever written by a Quick or Full scan that ran to its end.
        $real=$null; try{ $s=Get-YumClamAvState; if($s -and $s.PSObject.Properties['LastRealScan'] -and $s.LastRealScan){ $real=([datetime]$s.LastRealScan).ToLocalTime() } }catch{}
        if($null -eq $real){ $last=$null }elseif($real -lt $last.ToLocalTime().AddMinutes(-1)){ $last=$real; $files=0 }
    }
    try{ if([IO.File]::Exists((Join-Path $script:Yum.ConfigDirectory 'last-yumram-scan.txt'))){ $found=@(Get-YumScanFindsLeft).Count } }catch{}
    return [pscustomobject]@{LastScan=$last;Files=$files;Found=$found;Rules=[int]$cfg['OwnScanRules'];Hashes=[int]$cfg['OwnScanHashes']}
}

function Test-YumLastScanFindsRecheck {
    # 5.28.3 (user: "virusscan says 6 found - is that referring to yumram"): the count on the Security page is from the
    # last scan, and stays after an update that stops those false alarms. Once per version, the files listed in the last
    # scan are checked again with the new engine (see Update-YumLastScanFinds).
    $cfg=$script:Yum.Config
    return ([int](Get-YumOwnScanState).Found -gt 0 -and [string]$cfg['OwnScanRecheckedVersion'] -ne [string]$cfg['Version'])
}

function Get-YumScanFindHost {
    # The file on disk that holds a find: the archive for "a.zip>b.exe", the file for a hidden stream "x.exe:s".
    param([string]$Path)
    $f=([string]$Path -split '>',2)[0]
    if($f -match '^(?<h>[A-Za-z]:\\[^:]+):[^\\]+$'){ $f=$Matches['h'] }
    return $f
}

function Read-YumLastScanLog {
    # The last scan report split into its head lines and its finds (Line, Path, Threat, Layer).
    param([string]$Path=(Join-Path $script:Yum.ConfigDirectory 'last-yumram-scan.txt'))
    $head=New-Object System.Collections.Generic.List[string]; $finds=New-Object System.Collections.Generic.List[object]
    if([IO.File]::Exists($Path)){
        foreach($l in @([IO.File]::ReadAllLines($Path))){
            if($l -match '^(?<p>[A-Za-z]:\\.+?|\\\\.+?): (?<t>[^:]+?) \((?<y>[a-z]+)\)$'){ $finds.Add([pscustomobject]@{Line=$l;Path=$Matches['p'];Threat=$Matches['t'];Layer=$Matches['y']}) }
            elseif($l -match '^(?<p>.+?): (?<t>[^:]+?) \((?<y>memory)\)$'){ $finds.Add([pscustomobject]@{Line=$l;Path='';Threat=$Matches['t'];Layer='memory'}) }
            else{ $head.Add($l) }
        }
    }
    return [pscustomobject]@{Head=[string[]]$head.ToArray();Finds=[object[]]$finds.ToArray()}
}

function Get-YumScanFindsLeft {
    # The report's finds nobody has dealt with yet: the file that holds one is still on this PC, or it was in a program's
    # memory and Windows hasn't started again since (then that program is gone).
    param([string]$Path=(Join-Path $script:Yum.ConfigDirectory 'last-yumram-scan.txt'))
    $out=New-Object System.Collections.Generic.List[object]; $boot=$null
    foreach($f in @((Read-YumLastScanLog -Path $Path).Finds)){
        if([string]$f.Layer -eq 'memory'){
            if($null -eq $boot){ $boot=[datetime]::MinValue; try{ $boot=[datetime](Get-YumBootTime) }catch{} }
            if([IO.File]::GetLastWriteTime($Path) -gt $boot){ $out.Add($f) }
        }else{ $h=Get-YumScanFindHost -Path $f.Path; if($h -and [IO.File]::Exists($h)){ $out.Add($f) } }
    }
    return $out.ToArray()
}

function Remove-YumLastScanFind {
    # A find was dealt with although its file is still there (its program was ended, or VirusTotal calls the file clean): it
    # no longer counts. The report keeps it, with why.
    param([string[]]$Path,[string]$Why)
    $log=Join-Path $script:Yum.ConfigDirectory 'last-yumram-scan.txt'
    try{
        $p=Read-YumLastScanLog -Path $log; $gone=@($p.Finds | Where-Object { $Path -contains [string]$_.Path }); if(-not $gone.Count){ return }
        $when=[IO.File]::GetLastWriteTime($log)
        $lines=@($p.Head)+@($p.Finds | Where-Object { $gone -notcontains $_ } | ForEach-Object { [string]$_.Line })+@($gone | ForEach-Object { '  {0} [{1}]: {2}' -f $_.Path,$_.Threat,$Why })
        [IO.File]::WriteAllLines($log,[string[]]$lines); [IO.File]::SetLastWriteTime($log,$when)
    }catch{ try{ Write-YumLogException -Context 'Scan report not updated' -Exception $_.Exception }catch{} }
}

function Get-YumLastScanFinds {
    # 5.28.6 (GitHub #36): the last scan's finds as scan finds (Path, Threat, Layer, Detail), so the Security page lists
    # them - with Quarantine and VirusTotal buttons - after YUMRAM restarts, not only "N found". Finds in a program's
    # memory (it has restarted since) and finds whose file is gone are left out.
    $out=New-Object System.Collections.Generic.List[object]
    foreach($f in @((Read-YumLastScanLog).Finds)){
        if([string]$f.Layer -eq 'memory' -or -not $f.Path){ continue }
        $h=Get-YumScanFindHost -Path $f.Path; if(-not $h -or -not [IO.File]::Exists($h)){ continue }
        $out.Add([pscustomobject]@{Path=[string]$f.Path;Threat=[string]$f.Threat;Layer=[string]$f.Layer;Detail=''})
    }
    return $out.ToArray()
}

function Update-YumLastScanFinds {
    # Re-checks every file the last scan listed with today's engine and skipped folders; a file that is gone, now clean,
    # or a find in a program's memory (that program has since closed or restarted) is dropped. Rewrites the list in
    # last-yumram-scan.txt and returns @{Before;After;Dropped}. Runs in the background (it loads the rules).
    $log=Join-Path $script:Yum.ConfigDirectory 'last-yumram-scan.txt'
    if(-not [IO.File]::Exists($log)){ return [pscustomobject]@{Before=0;After=0;Dropped=@()} }
    $parsed=Read-YumLastScanLog -Path $log
    $head=$parsed.Head; $finds=$parsed.Finds
    # 5.28.6 (GitHub #36): a find inside an archive ("a.zip>b.exe") or a hidden data stream ("x.exe:s") is re-checked by
    # scanning the file that holds it - checking that the find's own path exists dropped it as "gone" while the malware
    # was still there.
    $files=@($finds | Where-Object { $_.Layer -ne 'memory' -and $_.Path } | ForEach-Object { Get-YumScanFindHost -Path $_.Path } | Where-Object { $_ -and [IO.File]::Exists($_) } | Select-Object -Unique)
    $still=@{}
    if($files.Count){
        $sh=[hashtable]::Synchronized(@{Files=0;Current='';Phase='';Cancel=$false;Kind='Recheck';Found=[Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList))})
        $e=Initialize-YumScanEngine
        $exclude=@(); try{ $exclude+=(Get-YumClamAvPaths).Quarantine }catch{}; try{ $exclude+=(Join-Path $script:Yum.ConfigDirectory 'scan-quarantine') }catch{}
        try{ if($env:ProgramFiles){ $exclude+=(Join-Path $env:ProgramFiles 'WindowsApps') } }catch{}
        $e.ScanTree([string[]]$files,$sh,[string[]]$exclude)
        foreach($h in @((Select-YumCountedScanFinds -Found @($sh.Found)).Kept)){ $still[[string]$h.Path]=$true }   # 5.28.5: same rule as a scan
    }
    $kept=@($finds | Where-Object { $_.Layer -ne 'memory' -and $_.Path -and $still.ContainsKey($_.Path) })
    # 5.28.6 (GitHub #36): a file VirusTotal already called a false alarm (its answer is cached) stays off the list.
    if($kept.Count -and (Get-Command Test-YumVirusTotalClean -ErrorAction SilentlyContinue)){
        $vt=$null; try{ $vt=Get-YumVirusTotalCache }catch{}
        if($vt -and $vt.Count){
            $kept=@($kept | Where-Object {
                $p=[string]$_.Path; if($p -match '>' -or $p -match '^[A-Za-z]:\\.*:' -or -not [IO.File]::Exists($p)){ return $true }
                $sha=''; try{ $sha=(Get-FileHash -LiteralPath $p -Algorithm SHA256 -ErrorAction Stop).Hash }catch{ return $true }
                -not (Test-YumVirusTotalClean -Sha256 $sha -Cache $vt) })
        }
    }
    $dropped=@($finds | Where-Object { $kept -notcontains $_ })
    try{
        $out=New-Object System.Collections.Generic.List[string]; foreach($l in $head){ $out.Add($l) }
        if($dropped.Count){ $out.Add(('Re-checked {0:u} with YUMRAM {1}: {2} of {3} find(s) were false alarms or are gone.' -f (Get-Date),[string]$script:Yum.Config['Version'],$dropped.Count,$finds.Count)) }
        foreach($k in $kept){ $out.Add($k.Line) }
        [IO.File]::WriteAllLines($log,[string[]]$out)
    }catch{}
    return [pscustomobject]@{Before=$finds.Count;After=$kept.Count;Dropped=@($dropped | ForEach-Object { $_.Line })}
}

function Save-YumOwnScanState {
    # Only for a Quick or Full scan that ran to its end.
    param([int]$Files,[int]$Found,[int]$Rules,[int]$Hashes)
    $cfg=$script:Yum.Config
    $cfg['OwnScanLast']=(Get-Date).ToString('o'); $cfg['OwnScanFiles']=$Files; $cfg['OwnScanFound']=$Found
    $cfg['OwnScanWhole']=$cfg['OwnScanLast']
    if($Rules){ $cfg['OwnScanRules']=$Rules; $cfg['OwnScanHashes']=$Hashes }
    [void](Save-YumConfig)
}

function Stop-YumMemoryFindProcess {
    # 5.27.9: ends the program a memory find was in - only if that process ID still belongs to the same program (IDs are
    # reused), never YUMRAM itself. Explorer comes back by itself (Windows restarts the desktop).
    param([int]$ProcessId,[string]$ExePath)
    if($ProcessId -le 4 -or $ProcessId -eq $PID){ return [pscustomobject]@{Success=$false;Message='YUMRAM does not end that one.'} }
    $p=$null; try{ $p=Get-Process -Id $ProcessId -ErrorAction Stop }catch{ return [pscustomobject]@{Success=$true;Message='That program has already closed.'} }
    $now=''; try{ $now=[string][YumRamProcActivity]::ImagePath($p.Id) }catch{}; if(-not $now){ $now=[string]$p.ProcessName+'.exe' }
    if($ExePath -and $now -and -not [string]::Equals($now,$ExePath,[StringComparison]::OrdinalIgnoreCase) -and -not [string]::Equals([IO.Path]::GetFileName($now),[IO.Path]::GetFileName($ExePath),[StringComparison]::OrdinalIgnoreCase)){
        return [pscustomobject]@{Success=$true;Message='That program has already closed (another one has its number now, so it was left alone).'}
    }
    try{ Stop-Process -Id $ProcessId -Force -ErrorAction Stop }catch{ return [pscustomobject]@{Success=$false;Message=('Windows did not let YUMRAM end {0}: {1} Run YUMRAM as administrator and try again.' -f [IO.Path]::GetFileName($now),$_.Exception.Message)} }
    try{ Write-YumLog ('Virus scan: ended {0} (PID {1}) - malware code in its memory.' -f $now,$ProcessId) }catch{}
    return [pscustomobject]@{Success=$true;Message=('{0} was ended. Run a Full scan and restart the PC.' -f [IO.Path]::GetFileName($now))}
}
