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
foreach($n in 'rar_with_js','UPX','suspicious_packer_section','Bolonyokte','memory_shylock','Cerberus','PM_Zip_with_js','Njrat','rootkit'){ Assert-That ($fa -contains $n) ("{0} is switched off." -f $n) }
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
        [pscustomobject]@{Path="$tmp\run.log";Threat='XMRIG_Miner';Layer='rule';Detail=''}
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
    Assert-That ($kept -contains "$tmp\run.log|XMRIG_Miner") 'A miner rule on a text file still counts.'
    Assert-That (@($sel.Dropped | Where-Object { -not [string]$_.Why }).Count -eq 0) 'Every dropped find says why.'
    Assert-That (Test-YumInsideYumramCopy -Path (Join-Path $repoRoot 'dist\YUMRAM-5.19.1.zip>Core\x.ps1')) 'Old release zips in a YUMRAM folder are YUMRAM''s.'
    Assert-That (-not (Test-YumInsideYumramCopy -Path (Join-Path $repoRoot 'dist\evil.exe'))) 'A program file there still counts.'
    'Counted finds: OK'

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
