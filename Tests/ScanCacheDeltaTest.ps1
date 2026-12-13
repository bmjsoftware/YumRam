#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.9 (GitHub #59): the clean-file memory survives a threat-database update. A remembered file is then checked only
# against the new or changed rules and the new hashes - and that must find EXACTLY what a fresh full scan with the new
# database finds (the CEO's rule). Rule set A -> B: a rule added, a rule changed, a private rule changed under an
# unchanged rule (also two levels down), a private rule added to an unchanged rule's "any of (Helper*)", a switched-off
# rule switched back on and another switched off, new rules without strings and with a regex, new SHA-256 / MD5 hashes
# of remembered files, a new hash of a file inside a zip, a new rule's text inside a zip and in a hidden data stream.
# Every run is compared both ways (nothing missing, nothing extra) with a fresh full scan; then B -> A (the other
# direction), hashes only, a database with no hashes before, the 25% fall-back, a global rule, files remembered under
# several databases at once, and an old YCC1 file. Temp folders only.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig; $script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
Initialize-YumScanEngineType
Assert-That ([string][YumScan.Engine]::CodeStamp -match '^src:[0-9a-f]{32}$') ('The engine knows the hash of the text it was built from ({0}).' -f [YumScan.Engine]::CodeStamp)

$rulesA=@'
rule OldHit { strings: $a = "OLDHIT-MARKER" condition: $a }
rule ChangeMe { strings: $a = "CHANGEME-AAAA" condition: $a }
private rule Base { strings: $p = "BASE-OLD-MARK" condition: $p }
rule UsesBase { condition: Base }
private rule Helper1 { strings: $h = "HELPER-ONE-MARK" condition: $h }
rule AnyHelper { condition: any of (Helper*) }
private rule Deep { strings: $d = "DEEP-OLD-MARK" condition: $d }
private rule Mid { condition: Deep }
rule Top { condition: Mid }
rule Reenabled { strings: $r = "REENABLE-MARK" condition: $r }
rule TurnOff { strings: $t = "TURNOFF-MARK" condition: $t }
rule Steady { strings: $s = "STEADY-MARK" condition: $s }
rule SteadyRx { strings: $r = /steady-[0-9]{3}-rx/ condition: $r }
'@
$rulesB=@'
rule OldHit { strings: $a = "OLDHIT-MARKER" condition: $a }
rule ChangeMe { strings: $a = "CHANGEME-BBBB" condition: $a }
private rule Base { strings: $p = "BASE-NEW-MARK" condition: $p }
rule UsesBase { condition: Base }
private rule Helper1 { strings: $h = "HELPER-ONE-MARK" condition: $h }
private rule Helper2 { strings: $h = "HELPER-TWO-MARK" condition: $h }
rule AnyHelper { condition: any of (Helper*) }
private rule Deep { strings: $d = "DEEP-NEW-MARK" condition: $d }
private rule Mid { condition: Deep }
rule Top { condition: Mid }
rule Reenabled { strings: $r = "REENABLE-MARK" condition: $r }
rule TurnOff { strings: $t = "TURNOFF-MARK" condition: $t }
rule Steady { strings: $s = "STEADY-MARK" condition: $s }
rule SteadyRx { strings: $r = /steady-[0-9]{3}-rx/ condition: $r }
rule NewRule { strings: $n = "NEWRULE-MARK" condition: $n }
rule NewSize { condition: filesize == 4321 }
rule NewRx { strings: $r = /rx-[0-9]{4}-mark/ condition: $r }
'@

$tmp=Join-Path ([IO.Path]::Combine($env:LOCALAPPDATA,'Temp')) ('yum-delta-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
try{
    $root=Join-Path $tmp 'scan'; $sub=Join-Path $root 'sub'; New-Item -ItemType Directory $sub -Force | Out-Null
    $a=[Text.Encoding]::ASCII
    function Write-DeltaTestFile([string]$Name,[string]$Text){ $p=Join-Path $root $Name; [IO.File]::WriteAllText($p,$Text); return $p }
    $rnd=New-Object Random 59
    for($i=1;$i -le 6;$i++){ [void](Write-DeltaTestFile ('plain{0}.txt' -f $i) ('nothing to see here, file {0} {1}' -f $i,('x' * ($i*37)))) }
    for($i=1;$i -le 3;$i++){ [IO.File]::WriteAllText((Join-Path $sub ('deep{0}.txt' -f $i)),('a quiet file {0} NEWRULE-MARK' -f $i)) }
    $hb=New-Object byte[] 4321; $rnd.NextBytes($hb); [IO.File]::WriteAllBytes((Join-Path $root 'size4321.bin'),$hb)
    $hb2=New-Object byte[] 4000; $rnd.NextBytes($hb2); [IO.File]::WriteAllBytes((Join-Path $root 'random.bin'),$hb2)
    [void](Write-DeltaTestFile 'oldhit.txt' 'x OLDHIT-MARKER y')
    [void](Write-DeltaTestFile 'chg.txt' 'now CHANGEME-BBBB here')
    [void](Write-DeltaTestFile 'chg2.txt' 'old CHANGEME-AAAA here')
    [void](Write-DeltaTestFile 'basenew.txt' 'BASE-NEW-MARK')
    [void](Write-DeltaTestFile 'baseold.txt' 'BASE-OLD-MARK')
    [void](Write-DeltaTestFile 'helper2.txt' 'with HELPER-TWO-MARK inside')
    [void](Write-DeltaTestFile 'deepnew.txt' 'DEEP-NEW-MARK')
    [void](Write-DeltaTestFile 'deepold.txt' 'DEEP-OLD-MARK')
    [void](Write-DeltaTestFile 'reen.txt' 'REENABLE-MARK')
    [void](Write-DeltaTestFile 'turnoff.txt' 'TURNOFF-MARK')
    [void](Write-DeltaTestFile 'steady.txt' 'STEADY-MARK and steady-123-rx')
    [void](Write-DeltaTestFile 'newrule.txt' 'a NEWRULE-MARK b')
    [void](Write-DeltaTestFile 'rxfile.txt' 'see rx-2026-mark here')
    $hashFile=Write-DeltaTestFile 'hashfile.txt' 'a plain file whose SHA-256 becomes known malware'
    $md5File=Write-DeltaTestFile 'md5file.txt' 'a plain file whose MD5 becomes known malware'
    $stream=Write-DeltaTestFile 'streamhost.txt' 'an ordinary note'
    Set-Content -LiteralPath $stream -Stream 'payload' -Value 'hidden NEWRULE-MARK'
    Add-Type -AssemblyName System.IO.Compression -ErrorAction SilentlyContinue
    function New-DeltaTestZip([string]$Name,[string]$Entry,[string]$Text){
        $ms=New-Object IO.MemoryStream
        $za=New-Object IO.Compression.ZipArchive($ms,[IO.Compression.ZipArchiveMode]::Create,$true)
        $en=$za.CreateEntry($Entry); $w=New-Object IO.StreamWriter($en.Open()); $w.Write($Text); $w.Dispose(); $za.Dispose()
        [IO.File]::WriteAllBytes((Join-Path $root $Name),$ms.ToArray())
    }
    $innerText='inner plain content 77 whose hash becomes known'
    New-DeltaTestZip 'z1.zip' 'inner.txt' $innerText
    New-DeltaTestZip 'z2.zip' 'note.txt' 'zipped NEWRULE-MARK'
    function Get-DeltaTestHash([byte[]]$Bytes,[string]$Kind){
        $h=[Security.Cryptography.HashAlgorithm]::Create($Kind); try{ return (($h.ComputeHash($Bytes) | ForEach-Object { $_.ToString('x2') }) -join '') }finally{ $h.Dispose() }
    }
    $baseHashes=@(('{0}:*:Test.Random.Sha256:73' -f ('ab'*32)),('{0}:*:Test.Random.Sha1:73' -f ('cd'*20)),('{0}:*:Test.Random.Md5:73' -f ('ef'*16)))
    $newHashes=$baseHashes+@(
        ('{0}:*:Test.New.FileSha256:73' -f (Get-DeltaTestHash ([IO.File]::ReadAllBytes($hashFile)) 'SHA256')),
        ('{0}:*:Test.New.ZipInner:73' -f (Get-DeltaTestHash ($a.GetBytes($innerText)) 'SHA256')),
        ('{0}:*:Test.New.FileMd5:73' -f (Get-DeltaTestHash ([IO.File]::ReadAllBytes($md5File)) 'MD5')))
    $script:n=0
    function New-DeltaTestEngine([string]$Rules,[string[]]$Hashes,[string[]]$Off,[double]$Share=1.0){
        $e=New-Object YumScan.Engine; $e.LoadRulesText($Rules,'set.yar')
        $script:n++
        if(@($Hashes).Count){ $hf=Join-Path $tmp ('h{0}.hsb' -f $script:n); [IO.File]::WriteAllLines($hf,[string[]]$Hashes); $e.LoadHashFile($hf) }
        if(@($Off).Count){ $df=Join-Path $tmp ('d{0}.txt' -f $script:n); [IO.File]::WriteAllLines($df,[string[]]$Off); $e.LoadDisabledFile($df) }
        $e.DeltaMaxShare=$Share; $e.ScanThreads=2; $e.RegexBudgetMs=60000
        return $e
    }
    function Get-DeltaTestFinds($Engine,[string[]]$Targets=@($root)){
        $s=[hashtable]::Synchronized(@{Files=0;Cancel=$false;Found=[Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList))})
        $Engine.ScanTree([string[]]$Targets,$s,[string[]]@())
        return @($s.Found | ForEach-Object { '{0}|{1}|{2}' -f ([string]$_.Path).Substring($root.Length+1),$_.Threat,$_.Layer } | Sort-Object -Unique)
    }
    function Assert-DeltaTestSame([string[]]$Delta,[string[]]$Full,[string]$What){
        $missing=@($Full | Where-Object { $Delta -notcontains $_ }); $extra=@($Delta | Where-Object { $Full -notcontains $_ })
        Assert-That ($missing.Count -eq 0 -and $extra.Count -eq 0) ('{0}: the scan with the clean-file memory finds exactly what a fresh full scan finds. Missing: {1}. Extra: {2}.' -f $What,($missing -join '; '),($extra -join '; '))
    }
    $offA=@('Reenabled'); $offB=@('TurnOff')

    # ---- 1. A -> B with the clean-file memory, against a fresh full scan with B.
    $cf=Join-Path $tmp 'clean1.bin'
    $eA=New-DeltaTestEngine $rulesA $baseHashes $offA; $eA.LoadCleanCache($cf,'t'); $fA=Get-DeltaTestFinds $eA; $eA.SaveCleanCache($cf)
    $cachedA=$eA.CleanCount
    Assert-That ($cachedA -ge 20) ('Scan with A remembers the clean files ({0}).' -f $cachedA)
    $eB=New-DeltaTestEngine $rulesB $newHashes $offB; $eB.LoadCleanCache($cf,'t'); $dB=Get-DeltaTestFinds $eB; $eB.SaveCleanCache($cf)
    $fB=Get-DeltaTestFinds (New-DeltaTestEngine $rulesB $newHashes $offB)
    foreach($want in 'chg.txt|ChangeMe|rule','basenew.txt|UsesBase|rule','helper2.txt|AnyHelper|rule','deepnew.txt|Top|rule','reen.txt|Reenabled|rule',
        'newrule.txt|NewRule|rule','size4321.bin|NewSize|rule','rxfile.txt|NewRx|rule','hashfile.txt|Test.New.FileSha256|hash','z1.zip>inner.txt|Test.New.ZipInner|hash',
        'z2.zip>note.txt|NewRule|rule','streamhost.txt:payload|NewRule|rule','md5file.txt|Test.New.FileMd5|hash','sub\deep1.txt|NewRule|rule','steady.txt|Steady|rule','oldhit.txt|OldHit|rule'){
        Assert-That ($fB -contains $want) ('The fresh full scan with B finds {0} (the test means something). Got: {1}' -f $want,($fB -join '; '))
    }
    Assert-That (-not ($fB -match '^turnoff\.txt')) 'A rule switched off in B finds nothing.'
    Assert-DeltaTestSame $dB $fB 'A -> B'
    Assert-That ($eB.DeltaChecked -ge 15 -and $eB.DeltaRuleCount -eq 8) ('Remembered files were checked only with the 8 new or changed rules that can report ({0} files, {1} rules).' -f $eB.DeltaChecked,$eB.DeltaRuleCount)
    Assert-That ($eB.PrefixRechecks -ge 2) ('A remembered file whose SHA-256 / MD5 is a new hash is checked in full ({0}).' -f $eB.PrefixRechecks)
    $again=Get-DeltaTestFinds $eB
    Assert-DeltaTestSame $again $fB 'B again'
    Assert-That ($eB.DeltaChecked -eq 0 -and $eB.CleanSkipped -eq $eB.CleanCount -and $eB.CleanSkipped -ge 10) ('The next scan with B reads no remembered file again ({0} skipped of {1}).' -f $eB.CleanSkipped,$eB.CleanCount)
    $eB2=New-DeltaTestEngine $rulesB $newHashes $offB; $eB2.LoadCleanCache($cf,'t'); $again2=Get-DeltaTestFinds $eB2
    Assert-DeltaTestSame $again2 $fB 'B after a restart'
    Assert-That ($eB2.CleanSkipped -eq $eB.CleanCount -and $eB2.DeltaChecked -eq 0) ('The saved memory knows the files were checked with B ({0} skipped).' -f $eB2.CleanSkipped)
    'A -> B: OK'

    # ---- 2. The other direction: B -> A.
    $cf2=Join-Path $tmp 'clean2.bin'
    $e1=New-DeltaTestEngine $rulesB $newHashes $offB; $e1.LoadCleanCache($cf2,'t'); [void](Get-DeltaTestFinds $e1); $e1.SaveCleanCache($cf2)
    $e2=New-DeltaTestEngine $rulesA $baseHashes $offA; $e2.LoadCleanCache($cf2,'t'); $d2=Get-DeltaTestFinds $e2
    foreach($want in 'chg2.txt|ChangeMe|rule','baseold.txt|UsesBase|rule','deepold.txt|Top|rule','turnoff.txt|TurnOff|rule'){ Assert-That ($fA -contains $want) ('A finds {0}.' -f $want) }
    Assert-DeltaTestSame $d2 $fA 'B -> A'
    Assert-That ($e2.DeltaChecked -gt 0) ('B -> A used the new-rules-only check ({0}).' -f $e2.DeltaChecked)
    'B -> A: OK'

    # ---- 3. Hashes only (the usual daily update): unchanged plain files are not read at all; archives are, for hashes.
    $cf3=Join-Path $tmp 'clean3.bin'
    $e1=New-DeltaTestEngine $rulesA $baseHashes $offA; $e1.LoadCleanCache($cf3,'t'); [void](Get-DeltaTestFinds $e1); $e1.SaveCleanCache($cf3)
    $e3=New-DeltaTestEngine $rulesA $newHashes $offA; $e3.LoadCleanCache($cf3,'t'); $d3=Get-DeltaTestFinds $e3
    $f3=Get-DeltaTestFinds (New-DeltaTestEngine $rulesA $newHashes $offA)
    Assert-That (($f3 -contains 'z1.zip>inner.txt|Test.New.ZipInner|hash') -and ($f3 -contains 'hashfile.txt|Test.New.FileSha256|hash')) 'The new hashes are found by a full scan.'
    Assert-DeltaTestSame $d3 $f3 'Hashes only'
    Assert-That ($e3.DeltaChecked -eq 0 -and $e3.HashOnlyChecked -ge 3 -and $e3.PrefixRechecks -ge 2 -and $e3.CleanSkipped -ge 15) ('Hashes only: plain files are not read ({0} skipped), archives and the stream''s file are read for hashes only ({1}), files whose hash starts like a new one are checked in full ({2}).' -f $e3.CleanSkipped,$e3.HashOnlyChecked,$e3.PrefixRechecks)
    'Hashes only: OK'

    # ---- 4. A database that had no hashes before: the files' MD5 / SHA-1 were not worked out, so they are read again.
    $cf4=Join-Path $tmp 'clean4.bin'
    $e1=New-DeltaTestEngine $rulesA @() $offA; $e1.LoadCleanCache($cf4,'t'); [void](Get-DeltaTestFinds $e1); $e1.SaveCleanCache($cf4)
    $e4=New-DeltaTestEngine $rulesA $newHashes $offA; $e4.LoadCleanCache($cf4,'t'); $d4=Get-DeltaTestFinds $e4
    Assert-DeltaTestSame $d4 $f3 'No hashes -> hashes'
    Assert-That ($e4.HashOnlyChecked -ge 15) ('Files remembered without an MD5 are read for the hashes ({0}).' -f $e4.HashOnlyChecked)
    'No hashes before: OK'

    # ---- 5. Over 25% of the rules new (the normal setting): a full check of every remembered file, same finds.
    $cf5=Join-Path $tmp 'clean5.bin'
    $e1=New-DeltaTestEngine $rulesA $baseHashes $offA 0.25; $e1.LoadCleanCache($cf5,'t'); [void](Get-DeltaTestFinds $e1); $e1.SaveCleanCache($cf5)
    $e5=New-DeltaTestEngine $rulesB $newHashes $offB 0.25; $e5.LoadCleanCache($cf5,'t'); $d5=Get-DeltaTestFinds $e5
    Assert-DeltaTestSame $d5 $fB 'Many new rules'
    Assert-That ($e5.FullRechecked -ge 15 -and $e5.DeltaChecked -eq 0) ('8 of 12 rules new: every remembered file is checked in full ({0}).' -f $e5.FullRechecked)
    'Many new rules: OK'

    # ---- 6. A global rule changed: every remembered file is checked in full.
    $cf6=Join-Path $tmp 'clean6.bin'
    $g1=New-DeltaTestEngine ($rulesA+"`nglobal private rule SizeCap { condition: filesize < 900000 }") $baseHashes $offA; $g1.LoadCleanCache($cf6,'t'); [void](Get-DeltaTestFinds $g1); $g1.SaveCleanCache($cf6)
    $g2=New-DeltaTestEngine ($rulesA+"`nglobal private rule SizeCap { condition: filesize < 800000 }") $baseHashes $offA; $g2.LoadCleanCache($cf6,'t'); $d6=Get-DeltaTestFinds $g2
    $f6=Get-DeltaTestFinds (New-DeltaTestEngine ($rulesA+"`nglobal private rule SizeCap { condition: filesize < 800000 }") $baseHashes $offA)
    Assert-DeltaTestSame $d6 $f6 'Global rule'
    Assert-That ($g2.FullRechecked -ge 15 -and $g2.DeltaChecked -eq 0) ('A changed global rule checks every remembered file in full ({0}).' -f $g2.FullRechecked)
    'Global rule: OK'

    # ---- 7. Files remembered under two databases at once: a folder scanned with B, the rest still from A.
    $cf7=Join-Path $tmp 'clean7.bin'
    $e1=New-DeltaTestEngine $rulesA $baseHashes $offA; $e1.LoadCleanCache($cf7,'t'); [void](Get-DeltaTestFinds $e1); $e1.SaveCleanCache($cf7)
    $e7=New-DeltaTestEngine $rulesB $newHashes $offB; $e7.LoadCleanCache($cf7,'t'); [void](Get-DeltaTestFinds $e7 @($sub)); $e7.SaveCleanCache($cf7)
    $e8=New-DeltaTestEngine $rulesB $newHashes $offB; $e8.LoadCleanCache($cf7,'t')
    $d8=Get-DeltaTestFinds $e8
    Assert-That ($e8.CleanGenerations -eq 2) ('The memory keeps both databases'' rule sets ({0}).' -f $e8.CleanGenerations)
    $e8.SaveCleanCache($cf7)
    Assert-DeltaTestSame $d8 $fB 'Two generations -> B'
    $e9=New-DeltaTestEngine $rulesA $baseHashes $offA; $e9.LoadCleanCache($cf7,'t'); $d9=Get-DeltaTestFinds $e9
    Assert-DeltaTestSame $d9 $fA 'Back to A'
    'Two generations: OK'

    # ---- 8. A 5.28.8 file (YCC1) starts empty and is written in the new layout; another stamp starts over.
    $cf8=Join-Path $tmp 'clean8.bin'
    $bw=New-Object IO.BinaryWriter([IO.File]::Create($cf8)); $bw.Write('YCC1'.ToCharArray()); $bw.Write('old'); $bw.Write([int]1); $bw.Write([uint64]12345); $bw.Dispose()
    $e10=New-DeltaTestEngine $rulesA $baseHashes $offA; $e10.LoadCleanCache($cf8,'t')
    Assert-That ($e10.CleanCount -eq 0) 'An old YCC1 memory loads as empty.'
    $d10=Get-DeltaTestFinds $e10; $e10.SaveCleanCache($cf8)
    Assert-DeltaTestSame $d10 $fA 'From YCC1'
    Assert-That ($e10.CleanSkipped -eq 0 -and [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($cf8),0,4) -eq 'YCC2') 'Every file is read and the memory is written as YCC2.'
    $e11=New-DeltaTestEngine $rulesA $baseHashes $offA; $e11.LoadCleanCache($cf8,'other'); [void](Get-DeltaTestFinds $e11)
    Assert-That ($e11.CleanSkipped -eq 0 -and $e11.DeltaChecked -eq 0) 'Another stamp (another engine) starts over.'
    'Old memory file: OK'
}finally{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'ScanCacheDeltaTest passed.'
