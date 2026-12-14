#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.9 (QA, Z6): a zip whose table of contents (central directory) is cut off opens in neither Explorer nor .NET, but
# tar.exe still unpacks its entries from the local file headers. The scanner now does the same:
#  1. Stored, deflate and deflate-with-data-descriptor entries of a cut-off zip are unpacked and checked like any entry
#     (a test marker packed inside one is found, named by the entry), also past a data descriptor and inside a zip in it.
#  2. The file stays "partly checked" - never clean, never remembered as clean - even when every entry was read.
#  3. Nothing is guessed: a stored entry whose length only follows its data is read only when its data descriptor matches
#     exactly (sizes and CRC-32); a near miss or a fake descriptor inside the data is never taken. Encrypted entries
#     are not read.
#  4. The usual limits hold (entry size cap, entry count), and garbage or damaged headers never hang or crash the scan.
# Temp folders only; the zips are built here byte by byte.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig; $script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
$tmp=Join-Path ([IO.Path]::Combine($env:LOCALAPPDATA,'Temp')) ('yum-ziphdr-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
$oldDir=$script:Yum.ConfigDirectory; $script:Yum.ConfigDirectory=$tmp
$markerA='YUMZIPHDR-TEST-MARKER-A-7731'; $markerB='YUMZIPHDR-TEST-MARKER-B-7731'
if(-not ('YumTestZipCrc' -as [type])){ Add-Type -TypeDefinition @"
public static class YumTestZipCrc {
    public static uint Of(byte[] d) { uint c = 0xFFFFFFFF; foreach (byte x in d) { c ^= x; for (int k = 0; k < 8; k++) c = (c & 1) != 0 ? 0xEDB88320u ^ (c >> 1) : c >> 1; } return ~c; }
}
"@ }
Add-Type -AssemblyName System.IO.Compression
try{
    Initialize-YumFileVault
    $e=New-Object YumScan.Engine
    $e.LoadRulesText(('rule YumZipHdrA {{ strings: $a = "{0}" condition: $a }}' -f $markerA)+"`r`n"+('rule YumZipHdrB {{ strings: $a = "{0}" condition: $a }}' -f $markerB),'ziphdr.yar')
    $mk={ [hashtable]::Synchronized(@{Files=0;Cancel=$false;Found=[Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList))}) }
    $ascii=[Text.Encoding]::ASCII

    # ---- zip building: each entry is @{Name;Data;Method (0 stored, 8 deflate);Desc (flag bit 3: sizes after the data);Flags}
    function Get-Deflated([byte[]]$Data){ $ms=New-Object IO.MemoryStream; $ds=New-Object IO.Compression.DeflateStream($ms,[IO.Compression.CompressionMode]::Compress,$true); $ds.Write($Data,0,$Data.Length); $ds.Dispose(); return ,$ms.ToArray() }
    function New-Entry([string]$Name,[byte[]]$Data,[int]$Method=8,[bool]$Desc=$false,[int]$Flags=0){ return @{Name=$Name;Data=$Data;Method=$Method;Desc=$Desc;Flags=$Flags} }
    # Returns @{Bytes = the whole zip; TocAt = where its table of contents starts}
    function New-ZipBytes([object[]]$Entries){
        $ms=New-Object IO.MemoryStream; $w=New-Object IO.BinaryWriter($ms); $cd=New-Object IO.MemoryStream; $cw=New-Object IO.BinaryWriter($cd)
        foreach($en in $Entries){
            [byte[]]$packed=$en.Data; if($en.Method -eq 8){ $packed=Get-Deflated $en.Data }
            $crc=[YumTestZipCrc]::Of($en.Data); $nm=$ascii.GetBytes($en.Name); $fl=$en.Flags -bor $(if($en.Desc){8}else{0}); $at=[uint32]$ms.Position
            $w.Write([uint32]0x04034b50); $w.Write([uint16]20); $w.Write([uint16]$fl); $w.Write([uint16]$en.Method); $w.Write([uint16]0); $w.Write([uint16]0x21)
            if($en.Desc){ $w.Write([uint32]0); $w.Write([uint32]0); $w.Write([uint32]0) } else { $w.Write([uint32]$crc); $w.Write([uint32]$packed.Length); $w.Write([uint32]$en.Data.Length) }
            $w.Write([uint16]$nm.Length); $w.Write([uint16]0); $w.Write($nm); $w.Write($packed)
            if($en.Desc){ $w.Write([uint32]0x08074b50); $w.Write([uint32]$crc); $w.Write([uint32]$packed.Length); $w.Write([uint32]$en.Data.Length) }
            $cw.Write([uint32]0x02014b50); $cw.Write([uint16]20); $cw.Write([uint16]20); $cw.Write([uint16]$fl); $cw.Write([uint16]$en.Method); $cw.Write([uint16]0); $cw.Write([uint16]0x21)
            $cw.Write([uint32]$crc); $cw.Write([uint32]$packed.Length); $cw.Write([uint32]$en.Data.Length); $cw.Write([uint16]$nm.Length); $cw.Write([uint16]0); $cw.Write([uint16]0)
            $cw.Write([uint16]0); $cw.Write([uint16]0); $cw.Write([uint32]0); $cw.Write([uint32]$at); $cw.Write($nm)
        }
        $w.Flush(); $cw.Flush(); $toc=[uint32]$ms.Position; $cdb=$cd.ToArray(); $w.Write($cdb)
        $w.Write([uint32]0x06054b50); $w.Write([uint16]0); $w.Write([uint16]0); $w.Write([uint16]$Entries.Count); $w.Write([uint16]$Entries.Count); $w.Write([uint32]$cdb.Length); $w.Write([uint32]$toc); $w.Write([uint16]0); $w.Flush()
        return @{Bytes=$ms.ToArray();TocAt=[int]$toc}
    }
    # Writes the zip with its table of contents cut off: right where it starts, or (-KeepHalfToc) half-way through it.
    function New-CutZip([string]$Path,[object[]]$Entries,[switch]$KeepHalfToc){
        $z=New-ZipBytes $Entries; $keep=$z.TocAt; if($KeepHalfToc){ $keep+=[int](($z.Bytes.Length-$z.TocAt)/2) }
        $b=New-Object byte[] $keep; [Array]::Copy($z.Bytes,$b,$keep); [IO.File]::WriteAllBytes($Path,$b); return $z
    }
    function Test-Ascii([byte[]]$B,[string]$S){ return $ascii.GetString($B).Contains($S) }
    # Scans one file on its own (a folder scan, so "partly checked" is counted).
    function Invoke-OneScan([string]$File){
        $d=Join-Path $tmp ('one-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $d | Out-Null; Move-Item -LiteralPath $File -Destination $d
        $s=& $mk; $e.ScanTree([string[]]@($d),$s,[string[]]@())
        return [pscustomobject]@{Found=@($s.Found | ForEach-Object { [string]$_.Path.Substring($d.Length+1) });Threats=@($s.Found | ForEach-Object { [string]$_.Threat });Partly=$e.PartlyRead;Errors=$e.Errors;Files=[int]$s.Files}
    }
    $filler=[string]::Join(' ',@(1..400 | ForEach-Object { 'line {0} of an ordinary text file' -f ($_ % 7) }))
    $harm1=$ascii.GetBytes('hello from a readme'); $harm2=$ascii.GetBytes($filler); $harm3=$ascii.GetBytes($filler+' log end')
    $payA=$ascii.GetBytes($filler+' '+$markerA+' '+$filler); $payB=$ascii.GetBytes($filler+' '+$markerB+' '+$filler)

    # ---- 0. The zips are real zips: the whole one opens in .NET and reads back; the cut-off one does not open.
    $all=@((New-Entry 'readme.txt' $harm1 0),(New-Entry 'notes.txt' $harm2 8),(New-Entry 'log.txt' $harm3 8 $true),(New-Entry 'payload.txt' $payA 8))
    $z=New-ZipBytes $all
    $za=New-Object IO.Compression.ZipArchive((New-Object IO.MemoryStream(,$z.Bytes)),[IO.Compression.ZipArchiveMode]::Read)
    try{ foreach($en in $all){ $x=$za.GetEntry($en.Name); $r=New-Object IO.StreamReader($x.Open()); $t=$r.ReadToEnd(); $r.Dispose(); Assert-That ($t -eq $ascii.GetString($en.Data)) ('The whole test zip reads back {0} in .NET.' -f $en.Name) } }finally{ $za.Dispose() }
    $cut=New-Object byte[] $z.TocAt; [Array]::Copy($z.Bytes,$cut,$z.TocAt); $ex=$null
    try{ $za=New-Object IO.Compression.ZipArchive((New-Object IO.MemoryStream(,$cut)),[IO.Compression.ZipArchiveMode]::Read); [void]$za.Entries; $za.Dispose() }catch{ $ex=$_ }
    Assert-That ($null -ne $ex) 'A zip cut off before its table of contents does not open in .NET.'
    Assert-That (-not (Test-Ascii $cut $markerA)) 'The packed marker is not readable in the zip''s raw bytes (only unpacking finds it).'
    'Test zips: OK'

    # ---- 1. Stored, deflate and deflate-with-descriptor entries are walked; the marker after them is found.
    $p=Join-Path $tmp 'mixed.zip'; [void](New-CutZip $p $all)
    $r=Invoke-OneScan $p
    Assert-That (($r.Found -contains 'mixed.zip>payload.txt') -and ($r.Threats -like '*YumZipHdrA*')) ('A deflate entry after stored, deflate and data-descriptor entries of a cut-off zip is found: '+($r.Found -join ', '))
    Assert-That ($r.Errors -eq 0) 'No error.'
    # A deflate entry with a data descriptor is itself unpacked; half a table of contents left at the end is no problem.
    $p=Join-Path $tmp 'desc.zip'; [void](New-CutZip $p @((New-Entry 'readme.txt' $harm1 0),(New-Entry 'payload.txt' $payB 8 $true),(New-Entry 'after.txt' $harm2 0)) -KeepHalfToc)
    $r=Invoke-OneScan $p
    Assert-That (($r.Found -contains 'desc.zip>payload.txt') -and ($r.Threats -like '*YumZipHdrB*')) ('A deflate entry with a data descriptor in a cut-off zip is found: '+($r.Found -join ', '))
    # A zip inside a cut-off zip is opened too (same nesting as any entry).
    $innerZip=(New-ZipBytes @((New-Entry 'payload.txt' $payA 8))).Bytes
    $p=Join-Path $tmp 'nested.zip'; [void](New-CutZip $p @((New-Entry 'inner.zip' $innerZip 0)))
    $r=Invoke-OneScan $p
    Assert-That ($r.Found -contains 'nested.zip>inner.zip>payload.txt') ('A zip inside a cut-off zip is checked: '+($r.Found -join ', '))
    'Entries found: OK'

    # ---- 2. Every entry read and nothing found: still partly checked, never remembered as clean.
    $hd=Join-Path $tmp 'harmless'; New-Item -ItemType Directory $hd | Out-Null
    [void](New-CutZip (Join-Path $hd 'harmless.zip') @((New-Entry 'readme.txt' $harm1 0),(New-Entry 'notes.txt' $harm2 8),(New-Entry 'log.txt' $harm3 8 $true)))
    [IO.File]::WriteAllText((Join-Path $hd 'plain.txt'),'plain')
    $cf=Join-Path $tmp 'clean.bin'
    $e.LoadCleanCache($cf,'zh1'); $s=& $mk; $e.ScanTree([string[]]@($hd),$s,[string[]]@()); $e.SaveCleanCache($cf)
    Assert-That (@($s.Found).Count -eq 0 -and $e.PartlyRead -eq 1) ('A harmless cut-off zip is partly checked ({0} found, {1} partly).' -f @($s.Found).Count,$e.PartlyRead)
    $e.LoadCleanCache($cf,'zh1'); $s=& $mk; $e.ScanTree([string[]]@($hd),$s,[string[]]@())
    Assert-That ($e.CleanSkipped -eq 1 -and $e.PartlyRead -eq 1) ('Only the plain file is remembered as clean; the cut-off zip is read again ({0} skipped as clean).' -f $e.CleanSkipped)
    $e.LoadCleanCache((Join-Path $tmp 'none.bin'),'zh2')
    'Partly checked: OK'

    # ---- 3. Nothing guessed: a stored entry with its length after the data (flag bit 3) is read only when a data
    # descriptor right after it matches EXACTLY (both sizes = the bytes before it, CRC-32 of those bytes); anything else
    # ends the walk. An encrypted entry is not read.
    # One stored entry 'inner.zip' with flag bit 3 ($Data, then the descriptor bytes $Desc), then (unless -Alone) a
    # deflate entry 'after.txt' holding marker B.
    function New-StoredDescZip([string]$Path,[byte[]]$Data,[byte[]]$Desc,[switch]$Zip64,[switch]$Alone){
        $ms=New-Object IO.MemoryStream; $w=New-Object IO.BinaryWriter($ms); $nm=$ascii.GetBytes('inner.zip')
        $w.Write([uint32]0x04034b50); $w.Write([uint16]45); $w.Write([uint16]8); $w.Write([uint16]0); $w.Write([uint16]0); $w.Write([uint16]0x21)
        $w.Write([uint32]0); $w.Write([uint32]0); $w.Write([uint32]0); $w.Write([uint16]$nm.Length); $w.Write([uint16]$(if($Zip64){20}else{0})); $w.Write($nm)
        if($Zip64){ $w.Write([uint16]1); $w.Write([uint16]16); $w.Write([uint64]0); $w.Write([uint64]0) }
        $w.Write($Data); $w.Write($Desc)
        if(-not $Alone){ $after=New-ZipBytes @((New-Entry 'after.txt' $payB 8)); $w.Write($after.Bytes,0,$after.TocAt) }; $w.Flush()
        [IO.File]::WriteAllBytes($Path,$ms.ToArray())
    }
    # A data descriptor: optional 50 4B 07 08, CRC-32, packed size, unpacked size (4 bytes each, or 8 with -Wide).
    function Get-Desc([uint32]$Crc,[uint64]$Packed,[uint64]$Unpacked,[switch]$NoSig,[switch]$Wide){
        $ms=New-Object IO.MemoryStream; $w=New-Object IO.BinaryWriter($ms)
        if(-not $NoSig){ $w.Write([uint32]0x08074b50) }; $w.Write([uint32]$Crc)
        if($Wide){ $w.Write([uint64]$Packed); $w.Write([uint64]$Unpacked) } else { $w.Write([uint32]$Packed); $w.Write([uint32]$Unpacked) }
        $w.Flush(); return ,$ms.ToArray()
    }
    # The stored entry holds a small zip with marker A deflated in it, so the marker is not in the outer zip's raw bytes:
    # it is found only when the stored entry is really read (and then its own zip).
    $zA=New-ZipBytes @((New-Entry 'payload.txt' $payA 8)); $innerA=$zA.Bytes
    Assert-That (-not (Test-Ascii $innerA $markerA)) 'The stored entry''s marker is packed (not readable in the raw bytes).'
    $crcA=[YumTestZipCrc]::Of($innerA); $nA=[uint64]$innerA.Length
    $read={ param($Name,$Why) $r=Invoke-OneScan (Join-Path $tmp $Name)
        Assert-That (($r.Found -contains ($Name+'>inner.zip>payload.txt')) -and ($r.Threats -like '*YumZipHdrA*')) ('{0}: the stored entry is read and the marker in it found: {1}' -f $Why,($r.Found -join ', '))
        Assert-That (($r.Found -contains ($Name+'>after.txt')) -and ($r.Threats -like '*YumZipHdrB*')) ('{0}: the walk goes on right after the descriptor: {1}' -f $Why,($r.Found -join ', '))
        Assert-That ($r.Errors -eq 0) ('{0}: no error.' -f $Why) }
    $stops={ param($Name,$Why) $r=Invoke-OneScan (Join-Path $tmp $Name)
        Assert-That ($r.Found.Count -eq 0 -and $r.Partly -eq 1 -and $r.Errors -eq 0) ('{0}: not read, the walk stops there (partly checked): {1}' -f $Why,($r.Found -join ', ')) }
    # Exact matches: with the signature, without it, and the 8-byte sizes of an entry with a zip64 extra field.
    New-StoredDescZip (Join-Path $tmp 'sd-exact.zip') $innerA (Get-Desc $crcA $nA $nA); & $read 'sd-exact.zip' 'Exact descriptor'
    New-StoredDescZip (Join-Path $tmp 'sd-nosig.zip') $innerA (Get-Desc $crcA $nA $nA -NoSig); & $read 'sd-nosig.zip' 'Exact descriptor without its signature'
    New-StoredDescZip (Join-Path $tmp 'sd-zip64.zip') $innerA (Get-Desc $crcA $nA $nA -Wide) -Zip64; & $read 'sd-zip64.zip' 'Exact zip64 descriptor'
    # An exact match with nothing found: every entry read, still partly checked (never clean).
    $crcH=[YumTestZipCrc]::Of($harm2); $nH=[uint64]$harm2.Length
    New-StoredDescZip (Join-Path $tmp 'sd-harmless.zip') $harm2 (Get-Desc $crcH $nH $nH) -Alone; & $stops 'sd-harmless.zip' 'Exact descriptor, harmless entry'
    # Near misses: never read.
    New-StoredDescZip (Join-Path $tmp 'sd-badcrc.zip') $innerA (Get-Desc ($crcA -bxor 1) $nA $nA); & $stops 'sd-badcrc.zip' 'Wrong CRC'
    New-StoredDescZip (Join-Path $tmp 'sd-badpacked.zip') $innerA (Get-Desc $crcA ($nA+1) $nA); & $stops 'sd-badpacked.zip' 'Wrong packed size'
    New-StoredDescZip (Join-Path $tmp 'sd-badunpacked.zip') $innerA (Get-Desc $crcA $nA ($nA-1)); & $stops 'sd-badunpacked.zip' 'Unpacked size not the packed size'
    New-StoredDescZip (Join-Path $tmp 'sd-wide-nozip64.zip') $innerA (Get-Desc $crcA $nA $nA -Wide); & $stops 'sd-wide-nozip64.zip' '8-byte sizes without a zip64 extra field'
    # Fake descriptors inside the data (right sizes but the wrong CRC; the right CRC but the wrong sizes) are skipped
    # and the real one after them is used: the walk goes on right after the real one (after.txt is found).
    $pre=[byte[]]($innerA[0..($zA.TocAt-1)]); $crcPre=[YumTestZipCrc]::Of($pre); $nPre=[uint64]$pre.Length
    $fake1=Get-Desc ($crcPre -bxor 0x80) $nPre $nPre
    $mid=[byte[]]($pre+$fake1); $fake2=Get-Desc ([YumTestZipCrc]::Of($mid)) ([uint64]$mid.Length+1) ([uint64]$mid.Length)
    $fdata=[byte[]]($mid+$fake2+$harm1); $nF=[uint64]$fdata.Length
    New-StoredDescZip (Join-Path $tmp 'sd-fake.zip') $fdata (Get-Desc ([YumTestZipCrc]::Of($fdata)) $nF $nF); & $read 'sd-fake.zip' 'Fake descriptors in the data, then the real one'
    # Fakes only (the real one's CRC wrong too): stops.
    New-StoredDescZip (Join-Path $tmp 'sd-fakeonly.zip') $fdata (Get-Desc ([YumTestZipCrc]::Of($fdata) -bxor 1) $nF $nF); & $stops 'sd-fakeonly.zip' 'Only fake descriptors'
    # The search keeps to the entry size cap: an exact descriptor further away than the cap is not read.
    $old=$e.MaxArchiveEntryBytes; $e.MaxArchiveEntryBytes=[int]$nA-1
    try{ New-StoredDescZip (Join-Path $tmp 'sd-overcap.zip') $innerA (Get-Desc $crcA $nA $nA); & $stops 'sd-overcap.zip' 'Descriptor past the entry size cap' }finally{ $e.MaxArchiveEntryBytes=$old }
    $p=Join-Path $tmp 'locked.zip'; [void](New-CutZip $p @((New-Entry 'secret.txt' $payA 8 $false 1),(New-Entry 'payload.txt' $payB 8)))
    $r=Invoke-OneScan $p
    Assert-That (($r.Threats -like '*YumZipHdrB*') -and -not ($r.Threats -like '*YumZipHdrA*')) ('An encrypted entry is not read and passed over by its length; the next one is checked: '+($r.Threats -join ', '))
    'No guessing: OK'

    # ---- 4. Limits: the entry size cap and the entry count apply; many empty headers are walked, not counted.
    $big=New-Object byte[] 2000000; $mb=$ascii.GetBytes($markerA); [Array]::Copy($mb,0,$big,$big.Length-$mb.Length,$mb.Length)
    $p=Join-Path $tmp 'bomb.zip'; [void](New-CutZip $p @((New-Entry 'big.bin' $big 8 $true)))
    $old=$e.MaxArchiveEntryBytes; $e.MaxArchiveEntryBytes=200000
    try{ $r=Invoke-OneScan $p }finally{ $e.MaxArchiveEntryBytes=$old }
    Assert-That ($r.Found.Count -eq 0 -and $r.Partly -eq 1) ('An entry bigger than the cap is read only up to it (partly checked): '+($r.Found -join ', '))
    # With its packed length in the header, the entry after one over the cap is still checked (as in a readable zip).
    $p=Join-Path $tmp 'bomb2.zip'; [void](New-CutZip $p @((New-Entry 'big.bin' $big 8),(New-Entry 'payload.txt' $payB 8)))
    $old=$e.MaxArchiveEntryBytes; $e.MaxArchiveEntryBytes=200000
    try{ $r=Invoke-OneScan $p }finally{ $e.MaxArchiveEntryBytes=$old }
    Assert-That (($r.Found -contains 'bomb2.zip>payload.txt') -and -not ($r.Threats -like '*YumZipHdrA*')) ('Over the cap: that entry in part, the next one in full: '+($r.Found -join ', '))
    $five=@(1..5 | ForEach-Object { New-Entry ('f{0}.txt' -f $_) $harm2 8 }) + @(New-Entry 'payload.txt' $payA 8)
    $p=Join-Path $tmp 'count.zip'; [void](New-CutZip $p $five)
    $old=$e.MaxArchiveEntries; $e.MaxArchiveEntries=3
    try{ $r=Invoke-OneScan $p }finally{ $e.MaxArchiveEntries=$old }
    Assert-That ($r.Found.Count -eq 0 -and $r.Partly -eq 1) ('The entry count limit applies: '+($r.Found -join ', '))
    # 2,500 empty entries, then the marker: empty entries cost nothing (as with a readable zip), the marker is found.
    $one=(New-ZipBytes @((New-Entry 'e' ([byte[]]@()) 0))); $hl=$one.TocAt; $last=New-ZipBytes @((New-Entry 'payload.txt' $payA 8))
    $n=2500; $mz=New-Object byte[] ($hl*$n+$last.TocAt); for($i=0;$i -lt $n;$i++){ [Array]::Copy($one.Bytes,0,$mz,$i*$hl,$hl) }; [Array]::Copy($last.Bytes,0,$mz,$hl*$n,$last.TocAt)
    $p=Join-Path $tmp 'many.zip'; [IO.File]::WriteAllBytes($p,$mz)
    $r=Invoke-OneScan $p
    Assert-That ($r.Found -contains 'many.zip>payload.txt') ('An entry after 2,500 empty ones is found: '+($r.Found -join ', '))
    # 70,000 empty headers: the walk stops at 65,535 headers (the most a plain zip lists) and ends quickly.
    $n=70000; $mz=New-Object byte[] ($hl*$n+$last.TocAt); for($i=0;$i -lt $n;$i++){ [Array]::Copy($one.Bytes,0,$mz,$i*$hl,$hl) }; [Array]::Copy($last.Bytes,0,$mz,$hl*$n,$last.TocAt)
    $p=Join-Path $tmp 'endless.zip'; [IO.File]::WriteAllBytes($p,$mz)
    $sw=[Diagnostics.Stopwatch]::StartNew(); $r=Invoke-OneScan $p; $sw.Stop()
    Assert-That ($r.Found.Count -eq 0 -and $r.Partly -eq 1 -and $sw.Elapsed.TotalSeconds -lt 30) ('70,000 headers: the walk stops at its limit ({0:N1} s): {1}' -f $sw.Elapsed.TotalSeconds,($r.Found -join ', '))
    'Limits: OK'

    # ---- 5. Garbage and damaged headers: no hang, no crash, partly checked.
    $gd=Join-Path $tmp 'garbage'; New-Item -ItemType Directory $gd | Out-Null
    $rnd=New-Object Random 5289
    $g=New-Object byte[] 50000; $rnd.NextBytes($g); $g[0]=0x50; $g[1]=0x4B; $g[2]=3; $g[3]=4; [IO.File]::WriteAllBytes((Join-Path $gd 'random.zip'),$g)
    # A header that says deflate with a data descriptor, followed by random bytes; one that says zip64 without its sizes;
    # one whose name runs past the end of the file.
    $h=New-Object byte[] 30; [BitConverter]::GetBytes([uint32]0x04034b50).CopyTo($h,0)
    $d1=[byte[]]$h.Clone(); [BitConverter]::GetBytes([uint16]8).CopyTo($d1,6); [BitConverter]::GetBytes([uint16]8).CopyTo($d1,8); $tail=New-Object byte[] 20000; $rnd.NextBytes($tail)
    [IO.File]::WriteAllBytes((Join-Path $gd 'desc-garbage.zip'),[byte[]]($d1+$tail))
    $d2=[byte[]]$h.Clone(); [BitConverter]::GetBytes([uint32]4294967295).CopyTo($d2,18); [BitConverter]::GetBytes([uint32]4294967295).CopyTo($d2,22)
    [IO.File]::WriteAllBytes((Join-Path $gd 'zip64-nosizes.zip'),[byte[]]($d2+$tail))
    $d3=[byte[]]$h.Clone(); [BitConverter]::GetBytes([uint16]65535).CopyTo($d3,26); [IO.File]::WriteAllBytes((Join-Path $gd 'long-name.zip'),[byte[]]($d3+(New-Object byte[] 100)))
    # 150 harmless cut-off zips with random bytes changed (the first header's signature kept).
    $base=(New-CutZip (Join-Path $tmp 'base.zip') @((New-Entry 'readme.txt' $harm1 0),(New-Entry 'notes.txt' $harm2 8),(New-Entry 'log.txt' $harm3 8 $true),(New-Entry 'more.txt' $harm1 8)))
    $bb=[IO.File]::ReadAllBytes((Join-Path $tmp 'base.zip'))
    for($i=0;$i -lt 150;$i++){ $m=[byte[]]$bb.Clone(); for($k=0;$k -lt 1+$rnd.Next(6);$k++){ $m[4+$rnd.Next($m.Length-4)]=[byte]$rnd.Next(256) }; [IO.File]::WriteAllBytes((Join-Path $gd ('fuzz{0:000}.zip' -f $i)),$m) }
    $sw=[Diagnostics.Stopwatch]::StartNew(); $s=& $mk; $e.ScanTree([string[]]@($gd),$s,[string[]]@()); $sw.Stop()
    $nG=@(Get-ChildItem -LiteralPath $gd -File).Count
    Assert-That ([int]$s.Files -eq $nG -and $e.Errors -eq 0) ('Every damaged zip is scanned without an error ({0} of {1}, {2} errors).' -f $s.Files,$nG,$e.Errors)
    Assert-That (@($s.Found).Count -eq 0 -and $e.PartlyRead -eq $nG) ('Every damaged zip is partly checked, none clean ({0} of {1}; found: {2}).' -f $e.PartlyRead,$nG,(@($s.Found | ForEach-Object { $_.Path }) -join ', '))
    Assert-That ($sw.Elapsed.TotalSeconds -lt 60) ('The damaged zips take {0:N1} s.' -f $sw.Elapsed.TotalSeconds)
    'Damaged headers: OK'
}
finally{ $script:Yum.ConfigDirectory=$oldDir; Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'ZipLocalHeadersTest passed'
