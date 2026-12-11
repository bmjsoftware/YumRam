#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.6 (GitHub #36, QA): the last scan's finds after an update and after a restart.
#  - the re-check after an update scans the file that HOLDS a find: a find inside a zip ("a.zip>b") or a hidden stream
#    ("x.exe:s") was dropped as "gone" while the malware was still there;
#  - a file VirusTotal already called a false alarm (cached answer) stays off the list;
#  - the Security page lists the last scan's finds after a restart, not only "N found".
# The sample is a pretend miner config built at run time (no real malware, nothing Defender removes).
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

# Which file holds a find.
Assert-That ((Get-YumScanFindHost -Path 'C:\d\a.zip>in\b.exe') -eq 'C:\d\a.zip') 'A find in an archive is held by the archive.'
Assert-That ((Get-YumScanFindHost -Path 'C:\d\a.zip>in.zip>b.exe') -eq 'C:\d\a.zip') 'A find in a nested archive is held by the outer archive.'
Assert-That ((Get-YumScanFindHost -Path 'C:\d\x.exe:hidden.dll') -eq 'C:\d\x.exe') 'A find in a hidden data stream is held by its file.'
Assert-That ((Get-YumScanFindHost -Path 'C:\d\x.exe') -eq 'C:\d\x.exe') 'A plain file holds itself.'

$tmp=$null
try{
    $tmp=Join-Path $env:TEMP ('yum-lastscan-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
    $script:Yum.ConfigDirectory=$tmp; $script:Yum.ConfigFile=(Join-Path $tmp 'config.json')
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $cfg=('{"url":"strat'+'um+tcp://pool.example:3333","donate'+'-level":1,"algo":"rand'+'omx","agent":"xm'+'rig"}')
    $zd=Join-Path $tmp 'z'; New-Item -ItemType Directory $zd | Out-Null; [IO.File]::WriteAllText((Join-Path $zd 'config.json'),$cfg)
    $zip=Join-Path $tmp 'pack.zip'; [IO.Compression.ZipFile]::CreateFromDirectory($zd,$zip); Remove-Item -LiteralPath $zd -Recurse -Force
    $loose=Join-Path $tmp 'loose-config.json'; [IO.File]::WriteAllText($loose,$cfg)
    $gone=Join-Path $tmp 'gone.exe'
    $log=Join-Path $tmp 'last-yumram-scan.txt'
    $lines=@('YUMRAM scan 2026-12-11 - test','Files: 3, found: 4',
        ('{0}>config.json: Miner_XMRig_HiddenConfig (rule)' -f $zip),
        ('{0}: Miner_XMRig_HiddenConfig (rule)' -f $loose),
        ('{0}: Some_Rule (rule)' -f $gone),
        'C:\Windows\explorer.exe>pid 1234: Some_Memory_Rule (memory)')
    [IO.File]::WriteAllLines($log,[string[]]$lines)

    # After a restart the page lists the finds whose file is still there (not memory finds, not gone files).
    $list=@(Get-YumLastScanFinds)
    Assert-That ($list.Count -eq 2) ('The last scan''s finds are listed after a restart (got {0}).' -f $list.Count)
    Assert-That (@($list | Where-Object { $_.Path -eq ($zip+'>config.json') -and $_.Threat -eq 'Miner_XMRig_HiddenConfig' -and $_.Layer -eq 'rule' }).Count -eq 1) 'The find inside the zip is listed with its threat name.'
    Assert-That (@($list | Where-Object { $null -ne $_.PSObject.Properties['Detail'] }).Count -eq 2) 'Each listed find has a Detail (the page''s rows read it).'

    # Re-check after an update: the zip is scanned again and its find stays.
    $r=Update-YumLastScanFinds
    Assert-That ([int]$r.Before -eq 4 -and [int]$r.After -eq 2) ('The find in the zip and the loose file stay, the gone file and the memory find go (before {0}, after {1}).' -f $r.Before,$r.After)
    $after=[IO.File]::ReadAllText($log)
    Assert-That ($after.Contains($zip+'>config.json: Miner_XMRig_HiddenConfig (rule)')) 'The report still lists the find inside the zip.'

    # VirusTotal already called the loose file clean (cached): it stays off the list after the re-check.
    $sha=(Get-FileHash -LiteralPath $loose -Algorithm SHA256).Hash.ToLowerInvariant()
    $rep=[pscustomobject]@{Sha256=$sha;Found=$true;Malicious=0;Suspicious=0;Engines=70;Flagged=@();FirstSeen=(Get-Date).ToUniversalTime().AddDays(-30).ToString('o');Checked=(Get-Date).ToUniversalTime().ToString('o')}
    $c=@{}; $c[$sha]=$rep; Save-YumVirusTotalCache -Cache $c
    Assert-That (Test-YumVirusTotalClean -Sha256 $sha) 'The cached VirusTotal answer calls the loose file clean.'
    [IO.File]::WriteAllLines($log,[string[]]$lines)
    # QA: the app runs this re-check in the background runspace, which loads only a few modules - run it the same way
    # (with the module list read from the Security page), so a missing module there fails this test.
    $sec=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
    $mm=[regex]::Match($sec,'param\(\[string\]\$Root,\$Y,\[string\]\$WorkText,\$A\)[^\n]*?foreach\(\$m in (?<l>[^)]+)\)')
    Assert-That $mm.Success 'The background runspace module list is found.'
    $mods=@([regex]::Matches($mm.Groups['l'].Value,"'([^']+)'") | ForEach-Object { $_.Groups[1].Value })
    Assert-That ($mods -contains 'Core\VirusTotal.ps1') 'The background runspace loads VirusTotal (the re-check uses its cached answers).'
    $ps=[powershell]::Create()
    try{
        [void]$ps.AddScript({ param([string]$Root,$Y,[string[]]$Mods) foreach($m in $Mods){ . (Join-Path $Root $m) }; $script:Yum=$Y; Update-YumLastScanFinds }).AddArgument($repoRoot).AddArgument($script:Yum).AddArgument([string[]]$mods)
        $r2=@($ps.Invoke()) | Select-Object -Last 1
        if($ps.HadErrors){ foreach($er in $ps.Streams.Error){ Write-Host ('runspace error: '+$er) } }
    }finally{ $ps.Dispose() }
    Assert-That ($null -ne $r2) 'The re-check returns a result in the background runspace.'
    Assert-That ([int]$r2.After -eq 1) ('A file VirusTotal called clean is not brought back by the re-check (after {0}).' -f $r2.After)
    $after2=[IO.File]::ReadAllText($log)
    Assert-That ($after2.Contains($zip+'>config.json') -and -not $after2.Contains($loose+': Miner')) 'The report keeps the zip find and drops the VirusTotal-clean file.'
}finally{
    if($tmp){ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue; if(Test-Path -LiteralPath $tmp){ try{ [IO.Directory]::Delete($tmp,$true) }catch{} } }
}

# Wiring: the Security page fills its list from the last scan when it opens and after the re-check.
$sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
Assert-That ($sp -match '\$state\.ClamFound=@\(@\(Get-YumLastScanFinds\)' -and $sp -match 'Update-YumClamFoundFromLog -State \$sec\.Window\.Tag') 'The Security page lists the last scan''s finds on open and after the re-check.'
# Accessibility: the Overview ring captions and state lines are readable (12, not 10).
$mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\MainWindow.xaml'))
Assert-That (-not ($mw -match 'StaticResource Caption\}" HorizontalAlignment="Center" FontSize="10"')) 'Ring captions and state lines are not 10 pt.'
# QA: at 12 pt every ring word fits inside the ring (about 52 px across at that line).
Add-Type -AssemblyName PresentationCore
$mws=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1'))
$words=@('used','paused')+@([regex]::Matches($mws,"Words @\(([^)]*)\)") | ForEach-Object { [regex]::Matches($_.Groups[1].Value,"'([^']+)'") } | ForEach-Object { $_.Groups[1].Value }) | Select-Object -Unique
$tf=New-Object Windows.Media.Typeface 'Segoe UI'
foreach($w in $words){
    $ft=New-Object Windows.Media.FormattedText($w,[Globalization.CultureInfo]::InvariantCulture,[Windows.FlowDirection]::LeftToRight,$tf,12,[Windows.Media.Brushes]::Black)
    Assert-That ($ft.WidthIncludingTrailingWhitespace -le 44) ('The ring word "{0}" fits inside the ring at 12 pt ({1:N0} px).' -f $w,$ft.WidthIncludingTrailingWhitespace)
}'LastScanFindsTest passed'
