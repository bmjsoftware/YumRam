#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.5 (user: "it's catching a lot of stuff that aren't viruses" - 102 finds on a clean PC; "add VirusTotal too"):
#  - five rules that only flag clean files are switched off;
#  - a pattern-rule find on a validly signed program, or in YUMRAM's own files, is not counted; a fingerprint is;
#  - VirusTotal is off until the user adds their own key (kept encrypted), sends only a SHA-256, and calls a find
#    clean only when 30+ engines checked a file VirusTotal has known for a week and none flags it.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
function Save-YumConfig { return $true }   # never the real settings file

# ---- False-alarm rules
$fa=@(Get-Content (Join-Path $repoRoot 'Core\Rules\yumram-false-alarms.txt') | Where-Object { $_ -and $_ -notmatch '^\s*#' } | ForEach-Object { $_.Trim() })
foreach($n in 'rar_with_js','UPX','suspicious_packer_section','Bolonyokte','memory_shylock','Cerberus','PM_Zip_with_js','Njrat','rootkit','MALPEDIA_Win_Sadbridge_Auto','xtreme_rat','lost_door','SurtrStrings','Surtr','GEN_PowerShell'){ Assert-That ($fa -contains $n) ("{0} is switched off." -f $n) }
'False-alarm list: OK'

# ---- Which finds count
$signed=Join-Path $env:WINDIR 'explorer.exe'
Assert-That ((Get-AuthenticodeSignature -LiteralPath $signed).Status -eq 'Valid') 'explorer.exe is signed (test setup).'
$tmp=Join-Path $env:TEMP ('yum-vt-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
try{
    $plain="$tmp\unsigned.exe"; [IO.File]::WriteAllBytes($plain,[byte[]](1..64))
    $own=Join-Path $repoRoot 'Tests\StaticTest.ps1'
    $finds=@(
        [pscustomobject]@{Path=$signed;Threat='SomeRule';Layer='rule';Detail=''},
        [pscustomobject]@{Path=$signed;Threat='Known.Bad';Layer='hash';Detail=''},
        [pscustomobject]@{Path=$plain;Threat='SomeRule';Layer='rule';Detail=''},
        [pscustomobject]@{Path=$own;Threat='GEN_PowerShell';Layer='rule';Detail=''},
        [pscustomobject]@{Path="$tmp\x.zip>a.ps1";Threat='GEN_PowerShell';Layer='rule';Detail=''},
        [pscustomobject]@{Path="$tmp\chat.jsonl";Threat='GEN_PowerShell';Layer='rule';Detail=''},
        [pscustomobject]@{Path="$tmp\notes.zip>read me.TXT";Threat='LinuxAESDDoS';Layer='rule';Detail=''},
        [pscustomobject]@{Path="$tmp\data.json";Threat='Known.Bad';Layer='hash';Detail=''},
        [pscustomobject]@{Path="$tmp\t.zip>eicar.com.txt";Threat='EICAR_Test_File';Layer='rule';Detail=''},
        [pscustomobject]@{Path="$tmp\miner\config.json";Threat='Miner_XMRig_HiddenConfig';Layer='rule';Detail=''},
        [pscustomobject]@{Path="$tmp\run.log";Threat='XMRIG_Miner';Layer='rule';Detail=''},
        [pscustomobject]@{Path="$tmp\pools.txt";Threat='XMRIG_Miner';Layer='rule';Detail=''}
    )
    $sel=Select-YumCountedScanFinds -Found $finds
    $kept=@($sel.Kept | ForEach-Object { '{0}|{1}' -f $_.Path,$_.Threat })
    Assert-That ($kept -notcontains "$signed|SomeRule") 'A rule find on a signed program is not counted.'
    Assert-That ($kept -contains "$signed|Known.Bad") 'A fingerprint find on a signed program still counts.'
    Assert-That ($kept -contains "$plain|SomeRule") 'A rule find on an unsigned program still counts.'
    Assert-That ($kept -notcontains "$own|GEN_PowerShell") 'YUMRAM''s own test scripts are not counted.'
    Assert-That ($kept -contains "$tmp\x.zip>a.ps1|GEN_PowerShell") 'A script elsewhere still counts.'
    # 5.28.6 (GitHub #35): words in a text, log or data file are not a threat (it cannot run); fingerprints still count.
    Assert-That ($kept -notcontains "$tmp\chat.jsonl|GEN_PowerShell" -and $kept -notcontains "$tmp\notes.zip>read me.TXT|LinuxAESDDoS") 'A rule find in a text or data file is not counted.'
    Assert-That ($kept -contains "$tmp\data.json|Known.Bad") 'A fingerprint find in a data file still counts.'
    # 5.28.7 (QA): text files that ARE the thing still count - the EICAR test file (eicar.com.txt) and miner settings.
    Assert-That ($kept -contains "$tmp\t.zip>eicar.com.txt|EICAR_Test_File") 'The EICAR test file in a .txt still counts.'
    Assert-That ($kept -contains "$tmp\miner\config.json|Miner_XMRig_HiddenConfig") 'A miner config.json still counts.'
    # 5.28.8 (GitHub #35): a miner's settings (.json, .txt...) count; a log or chat that mentions "stratum+tcp" does not.
    Assert-That ($kept -contains "$tmp\pools.txt|XMRIG_Miner") 'A miner rule on a settings text file still counts.'
    Assert-That ($kept -notcontains "$tmp\run.log|XMRIG_Miner") 'A log that mentions a mining pool is not counted.'
    Assert-That (@($sel.Dropped | Where-Object { -not [string]$_.Why }).Count -eq 0) 'Every dropped find says why.'
    Assert-That (Test-YumInsideYumramCopy -Path (Join-Path $repoRoot 'dist\YUMRAM-5.19.1.zip>Core\x.ps1')) 'Old release zips in a YUMRAM folder are YUMRAM''s.'
    Assert-That (-not (Test-YumInsideYumramCopy -Path (Join-Path $repoRoot 'dist\evil.exe'))) 'A program file there still counts.'
    'Counted finds: OK'

    # ---- 5.28.8 (GitHub #35, scan of programs and the user's files: 213 counted finds, 7 left after these)
    $pe="$tmp\tool.bin"; [IO.File]::WriteAllBytes($pe,[byte[]](@(0x4D,0x5A)+(1..62)))
    $txt="$tmp\ecceab6692357ac0@v2"; [IO.File]::WriteAllText($txt,'powershell -nop -w hidden -enc AAAA')
    $png="$tmp\poster.png"; [IO.File]::WriteAllBytes($png,[byte[]](0x89,0x50,0x4E,0x47,0x0D,0x0A,0x1A,0x0A))
    $cache="$tmp\f_0000c1"; [IO.File]::WriteAllBytes($cache,[byte[]](0x1F,0x8B,8,0,0,0,0,0))
    Assert-That ((Test-YumScanFileIsProgram -Path $pe) -and -not (Test-YumScanFileIsProgram -Path $txt) -and -not (Test-YumScanFileIsProgram -Path $png)) 'A program is told by its first bytes, whatever its name.'
    Assert-That ((Get-YumScanFindFileKind -Path $txt) -eq 'Data' -and (Get-YumScanFindFileKind -Path $png) -eq 'Data' -and (Get-YumScanFindFileKind -Path $pe) -eq 'Run') 'Text without a name, pictures: data; a renamed program: not.'
    Assert-That ((Get-YumScanFindFileKind -Path "$cache>f_0000c1") -eq 'Data' -and (Get-YumScanFindFileKind -Path "$tmp\a.zip>inner") -eq 'Run') 'Inside a browser cache file: data; inside a real archive: counted.'
    Assert-That ((Get-YumScanFindFileKind -Path "$tmp\shop\index.php") -eq 'Web' -and (Get-YumScanFindFileKind -Path "$tmp\lib\utils.py") -eq 'Run' -and (Get-YumScanFindFileKind -Path "$tmp\x.exe") -eq 'Run') 'Website code, scripts and programs are told apart.'
    $f2=@(
        [pscustomobject]@{Path=$txt;Threat='GEN_PowerShell';Layer='rule';Detail='';RuleFile='yumram_yararules_GEN_PowerShell.yar';MemoryRule=$false},
        [pscustomobject]@{Path=$png;Threat='Ponmocup';Layer='rule';Detail='';RuleFile='yumram_yararules_MALW_Ponmocup.yar';MemoryRule=$true},
        [pscustomobject]@{Path=$pe;Threat='Datper';Layer='rule';Detail='';RuleFile='yumram_yararules_MalConfScan.yar';MemoryRule=$true},
        [pscustomobject]@{Path="$tmp\lib\utils.py";Threat='php_obf_malfunctions';Layer='rule';Detail='';RuleFile='yumram_yararules_MALW_Magento_suspicious.yar';MemoryRule=$false},
        [pscustomobject]@{Path="$tmp\shop\index.php";Threat='php_malfunctions';Layer='rule';Detail='';RuleFile='yumram_yararules_MALW_Magento_suspicious.yar';MemoryRule=$false},
        [pscustomobject]@{Path="$tmp\x.zip>a.ps1";Threat='GEN_PowerShell';Layer='rule';Detail='';RuleFile='yumram_yararules_GEN_PowerShell.yar';MemoryRule=$false},
        [pscustomobject]@{Path=$pe;Threat='Datper';Layer='memory';Detail='';RuleFile='yumram_yararules_MalConfScan.yar';MemoryRule=$true}
    )
    $s2=Select-YumCountedScanFinds -Found $f2; $k2=@($s2.Kept | ForEach-Object { '{0}|{1}|{2}' -f $_.Path,$_.Threat,$_.Layer })
    Assert-That ($k2 -notcontains "$txt|GEN_PowerShell|rule" -and $k2 -notcontains "$png|Ponmocup|rule") 'Data files (extensionless text, pictures) do not count.'
    Assert-That ($k2 -notcontains "$pe|Datper|rule" -and $k2 -contains "$pe|Datper|memory") 'A memory rule does not count on a file; in a running program''s memory it does.'
    Assert-That ($k2 -notcontains "$tmp\lib\utils.py|php_obf_malfunctions|rule" -and $k2 -contains "$tmp\shop\index.php|php_malfunctions|rule") 'Website rules count on website code only.'
    Assert-That ($k2 -contains "$tmp\x.zip>a.ps1|GEN_PowerShell|rule") 'A real script still counts.'
    # QA: Electron's packed code and browser/editor add-ons can run; a headerless payload is named by its rule.
    $sc="$tmp\update.dat"; [IO.File]::WriteAllBytes($sc,[byte[]](0xFC,0x48,0x83,0xE4,0xF0,0xE8,0xC0,0,0,0))
    Assert-That (@('app.asar','ext.crx','addon.xpi','tool.vsix' | Where-Object { (Get-YumScanFindFileKind -Path "$tmp\$_") -ne 'Run' }).Count -eq 0) 'app.asar, .crx, .xpi and .vsix can run.'
    $f3=@(
        [pscustomobject]@{Path=$sc;Threat='Some_Shellcode_Rule';Layer='rule';Detail='';RuleFile='x.yar';MemoryRule=$false},
        [pscustomobject]@{Path=$sc;Threat='CobaltStrike';Layer='rule';Detail='detect CobaltStrike Beacon in memory';RuleFile='x.yar';MemoryRule=$true},
        [pscustomobject]@{Path=$sc;Threat='Surtr_Like';Layer='rule';Detail='Strings for a family';RuleFile='x.yar';MemoryRule=$false},
        [pscustomobject]@{Path=$pe;Threat='CobaltStrike';Layer='rule';Detail='detect CobaltStrike Beacon in memory';RuleFile='x.yar';MemoryRule=$true}
    )
    $k3=@((Select-YumCountedScanFinds -Found $f3).Kept | ForEach-Object { '{0}|{1}' -f $_.Path,$_.Threat })
    Assert-That ($k3 -contains "$sc|Some_Shellcode_Rule" -and $k3 -contains "$sc|CobaltStrike" -and $k3 -notcontains "$sc|Surtr_Like" -and $k3 -notcontains "$pe|CobaltStrike") ('A payload rule counts on a headerless file; other rules there do not; a memory rule on a program does not: {0}' -f ($k3 -join ', '))
    # The engine: rule file and memory flag on each find; Windows' recent-items shortcuts are not a name trick.
    if(-not ('YumScan.Engine' -as [type])){ Add-YumCompiledType -TypeName 'YumScan.Engine' -Source ([IO.File]::ReadAllText((Get-YumScanEngineSource))) -ReferencedAssemblies @('System.IO.Compression') }
    $eng=New-Object YumScan.Engine
    $eng.LoadRulesText('rule MemTest : plugins memory { strings: $a = "yum-memory-test-1" condition: $a } rule UsageTest { meta: rule_usage = "memory scan" strings: $a = "yum-memory-test-2" condition: $a } rule FileTest { strings: $a = "yum-memory-test-3" condition: $a }','yumram_test_rules.yar')
    $tf="$tmp\probe.dat"; [IO.File]::WriteAllText($tf,'yum-memory-test-1 yum-memory-test-2 yum-memory-test-3')
    $h=@($eng.ScanFile($tf) | Where-Object { $_.Layer -eq 'rule' })
    $mem=@($h | Where-Object { $_.MemoryRule } | ForEach-Object { $_.Threat } | Sort-Object)
    Assert-That ($h.Count -eq 3 -and ($mem -join ',') -eq 'MemTest,UsageTest' -and @($h | Where-Object { $_.RuleFile -ne 'yumram_test_rules.yar' }).Count -eq 0) ('Rule finds carry their file and memory flag: {0}' -f (($h | ForEach-Object { '{0}={1}/{2}' -f $_.Threat,$_.MemoryRule,$_.RuleFile }) -join ' '))
    $rec=Join-Path $tmp 'Microsoft\Windows\Recent'; New-Item -ItemType Directory $rec -Force | Out-Null
    $lnkBytes=[byte[]](@(0x4C,0,0,0)+(1..60))
    [IO.File]::WriteAllBytes("$rec\photos.zip.lnk",$lnkBytes); [IO.File]::WriteAllBytes("$tmp\invoice.pdf.lnk",$lnkBytes)
    Assert-That (@($eng.ScanFile("$rec\photos.zip.lnk") | Where-Object { $_.Threat -like '*DoubleExtension*' }).Count -eq 0) 'A shortcut Windows made in Recent is not a name trick.'
    Assert-That (@($eng.ScanFile("$tmp\invoice.pdf.lnk") | Where-Object { $_.Threat -like '*DoubleExtension*' }).Count -eq 1) 'invoice.pdf.lnk elsewhere still is.'
    # Files too big to check are named, biggest first, with what they are (CEO: "shown to the user, never silent").
    $bd="$tmp\big"; New-Item -ItemType Directory $bd -Force | Out-Null
    [IO.File]::WriteAllBytes("$bd\ext4.vhdx",(New-Object byte[] 8192)); [IO.File]::WriteAllBytes("$bd\game.pak",(New-Object byte[] 4096)); [IO.File]::WriteAllText("$bd\small.txt",'hi')
    $eng.MaxFileBytes=2048
    $sh=[hashtable]::Synchronized(@{Files=0;Cancel=$false;Found=[Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList))})
    $eng.ScanTree([string[]]@($bd),$sh,[string[]]@())
    $bs=@(Get-YumScanBigSkipped -Engine $eng)
    Assert-That ($eng.BigSkippedTotal -eq 2 -and $bs.Count -eq 2 -and $bs[0].Kind -eq 'Virtual disk' -and $bs[0].Path -eq "$bd\ext4.vhdx" -and $bs[0].Bytes -eq 8192 -and $bs[1].Kind -eq 'Archive') ('Big files are named, biggest first: {0}' -f (($bs | ForEach-Object { '{0} {1} {2}' -f $_.Kind,$_.Bytes,$_.Path }) -join '; '))
    Assert-That ((Format-YumScanSize ([long](38.25*1GB))) -eq ('{0:N1} GB' -f 38.25) -and (Format-YumScanSize ([long](300MB))) -eq ('{0:N0} MB' -f 300)) 'Sizes read as GB or MB.'
    $eng.ScanTree([string[]]@("$bd\small.txt"),$sh,[string[]]@())
    Assert-That ($eng.BigSkippedTotal -eq 0 -and @(Get-YumScanBigSkipped -Engine $eng).Count -eq 0) 'Each scan starts its list afresh.'
    $sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1')); $ys=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\YumScan.ps1'))
    Assert-That ($sp -match 'too big to check' -and $ys -match 'Too big to check \(over 200 MB\)') 'The finished-scan line and the report both say it.'
    'False alarms from the whole scan (#35): OK'

    # ---- VirusTotal
    $old=$script:Yum.ConfigDirectory; $script:Yum.ConfigDirectory=$tmp
    $script:Yum.Config['VirusTotalKeyProtected']=''
    try{
        Assert-That (-not (Test-YumVirusTotalReady)) 'Off without a key.'
        Assert-That (@(Invoke-YumVirusTotalForFinds -Found $finds).Count -eq 0) 'Without a key nothing is asked.'
        Assert-That (-not (Invoke-YumVirusTotalLookup -Sha256 ('a'*64)).Ok) 'A lookup without a key is refused before any request.'
        Assert-That (-not (Set-YumVirusTotalKey -Key 'hello').Ok) 'A wrong key is refused with words.'
        $k=('0123456789abcdef'*4)
        Assert-That (Set-YumVirusTotalKey -Key $k).Ok 'A key is saved.'
        Assert-That ([string]$script:Yum.Config['VirusTotalKeyProtected'] -notmatch $k) 'The key is never stored as plain text.'
        # What is written to disk is the whole configuration as text: the key must not be in it, and only this Windows account can open it.
        $blob=[Convert]::FromBase64String([string]$script:Yum.Config['VirusTotalKeyProtected']); $disk=$script:Yum.Config | ConvertTo-Json -Depth 8
        Assert-That (-not $disk.Contains($k) -and -not [Text.Encoding]::UTF8.GetString($blob).Contains($k) -and -not [Text.Encoding]::Unicode.GetString($blob).Contains($k)) 'The VirusTotal key is not readable in what is saved.'
        # Windows' own mark in the sealed data (byte 40, value 4) would say: any account on this PC may open it.
        Assert-That ([BitConverter]::ToInt32($blob,0) -eq 1 -and ([BitConverter]::ToInt32($blob,40) -band 4) -eq 0) 'The VirusTotal key is sealed by Windows for this account only.'
        Assert-That ((Get-YumVirusTotalKey) -eq $k) 'The key reads back.'
        Assert-That (Set-YumVirusTotalKey -Key '').Ok 'Removing works.'
        Assert-That (-not (Test-YumVirusTotalReady)) 'Removed.'

        $now=(Get-Date).ToUniversalTime()
        $rep={ param($m,$s,$n,$days,$found=$true) [pscustomobject]@{Sha256=('b'*64);Found=$found;Malicious=$m;Suspicious=$s;Engines=$n;Flagged=@();FirstSeen=$now.AddDays(-$days).ToString('o');Checked=$now.ToString('o')} }
        Assert-That (Get-YumVirusTotalVerdict -Report (& $rep 0 0 70 400)).Clean 'Known for long, none of 70 flag it: clean.'
        Assert-That (-not (Get-YumVirusTotalVerdict -Report (& $rep 0 0 70 1)).Clean) 'Brand new to VirusTotal: not called clean.'
        Assert-That (-not (Get-YumVirusTotalVerdict -Report (& $rep 0 0 10 400)).Clean) 'Too few engines: not called clean.'
        Assert-That (-not (Get-YumVirusTotalVerdict -Report (& $rep 1 0 70 400)).Clean) 'One flag: not called clean.'
        Assert-That (Get-YumVirusTotalVerdict -Report (& $rep 30 2 70 400)).Bad 'Many flags: malware.'
        Assert-That (-not (Get-YumVirusTotalVerdict -Report (& $rep 0 0 0 0 $false)).Clean) 'Unknown file: cannot say.'

        $json=@{data=@{attributes=@{last_analysis_stats=@{malicious=2;suspicious=1;undetected=60;harmless=5};first_submission_date=1600000000;last_analysis_results=@{A=@{category='malicious';result='Trojan.X'};B=@{category='undetected';result=$null}}}}} | ConvertTo-Json -Depth 6 | ConvertFrom-Json
        $r=ConvertFrom-YumVirusTotalReport -Json $json -Sha256 ('c'*64)
        Assert-That ($r.Malicious -eq 2 -and $r.Suspicious -eq 1 -and $r.Engines -eq 68 -and @($r.Flagged).Count -eq 1) 'The report is read.'

        # Cache: a clean answer is reused without a request (no key set, so any request would fail).
        $e=(& $rep 0 0 70 400); $e.Sha256=('d'*64); $c=@{}; $c[('d'*64)]=$e; Save-YumVirusTotalCache -Cache $c
        Assert-That (Invoke-YumVirusTotalLookup -Sha256 ('D'*64)).Ok 'A cached answer is used.'
        Assert-That (Test-YumVirusTotalClean -Sha256 ('d'*64)) 'The cached answer says clean.'
    }finally{ $script:Yum.ConfigDirectory=$old }
    'VirusTotal: OK'

    # ---- Only the fingerprint goes out
    $vt=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\VirusTotal.ps1'))
    Assert-That ($vt -match "api/v3/files/'" -and $vt -notmatch '(?i)Method\s*=\s*.POST|UploadFile|UploadData|multipart') 'Only a GET for the fingerprint; nothing is uploaded.'
    $sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
    Assert-That ($sp -match "'quarantine'\{'Check with VirusTotal'\}" -and $sp -match "'quarantine'\{'virustotal'\}") 'Scan finds have a Check with VirusTotal button.'
    Assert-That ($sp -match 'Start-YumVirusTotalAfterScan -State') 'After a scan, finds are checked (with a key).'
    [xml]$x=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\VirusTotalKey.xaml'))
    $sx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Settings.xaml')); $dl=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Dialogs.ps1'))
    Assert-That ($sx -match 'x:Name="VirusTotalKey"' -and $dl -match 'Show-YumVirusTotalKeyDialog -FromSettings' -and $sp -match "FindName\('Remove'\)") 'Settings > Privacy and data can add or remove the key (removing stops the lookups).'
    'UI: OK'
}finally{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'VirusTotalTest passed'
