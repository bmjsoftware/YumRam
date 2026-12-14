#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.4 (GitHub #15, part 2): what a scan covers is explicit.
#  1. Hidden NTFS data streams ("file.txt:name") are scanned on their own; Mark-of-the-Web (Zone.Identifier) is metadata.
#  2. A find in a stream is quarantined as that stream only (the file itself stays), verified; put back comes back as a
#     separate file next to it, never written into the file.
#  3. A quarantined file cannot be run or changed by your programs (own permissions); put back gives normal permissions.
#  4. Junctions and file links are not followed (they would read outside what you chose); counted in the log.
#  5. A damaged archive is "not read in full": never remembered as clean, counted as partly checked (#11).
# Temp folders only.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig; $script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
$tmp=Join-Path ([IO.Path]::Combine($env:LOCALAPPDATA,'Temp')) ('yum-cov-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
$oldDir=$script:Yum.ConfigDirectory; $script:Yum.ConfigDirectory=$tmp
$marker='YUMCOV-TEST-MARKER-4417'
try{
    Initialize-YumFileVault
    $e=New-Object YumScan.Engine; $e.LoadRulesText(('rule YumCovTest {{ strings: $a = "{0}" condition: $a }}' -f $marker),'cov.yar')
    $root=Join-Path $tmp 'scan'; New-Item -ItemType Directory $root | Out-Null
    $mk={ [hashtable]::Synchronized(@{Files=0;Cancel=$false;Found=[Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList))}) }

    # ---- 1. Streams
    $host1=Join-Path $root 'notes.txt'; [IO.File]::WriteAllText($host1,'just some notes')
    Set-Content -LiteralPath $host1 -Stream 'payload' -Value ('hidden '+$marker)
    $zone=Join-Path $root 'download.txt'; [IO.File]::WriteAllText($zone,'a download')
    Set-Content -LiteralPath $zone -Stream 'Zone.Identifier' -Value ("[ZoneTransfer]`r`nZoneId=3`r`nReferrerUrl="+$marker)
    $st=@([YumScan.FileVault]::NamedStreams($host1)); Assert-That ($st.Count -eq 1 -and $st[0].Key -eq 'payload') 'The hidden stream is listed by name.'
    Assert-That (@([YumScan.FileVault]::NamedStreams($zone)).Count -eq 0) 'Mark-of-the-Web is not listed as content.'
    $h=@($e.ScanFile($host1))
    Assert-That ($h.Count -eq 1 -and $h[0].Path -eq ($host1+':payload') -and $h[0].Detail -match 'hidden data stream') ('A find in a hidden stream names the stream: '+$(if($h){$h[0].Path}else{'nothing'}))
    $streamSha=(Get-FileHash -InputStream ([IO.MemoryStream]::new([Text.Encoding]::ASCII.GetBytes(('hidden '+$marker)+"`r`n"))) -Algorithm SHA256).Hash
    Assert-That ($h[0].Sha256 -eq $streamSha) 'The find carries the hash of the stream''s own bytes.'
    Assert-That (@($e.ScanFile($zone)).Count -eq 0) 'Mark-of-the-Web is not scanned as a payload.'
    $s=& $mk; $e.ScanTree([string[]]@($root),$s,[string[]]@())
    Assert-That (@($s.Found).Count -eq 1 -and $e.StreamsScanned -ge 1) ('A folder scan checks streams too ({0} found, {1} streams).' -f @($s.Found).Count,$e.StreamsScanned)
    'Streams: OK'

    # ---- 1b. 5.28.8 (#59): a folder scan's workers reuse one read buffer. A small file checked after a bigger one must
    # never see the bigger file's leftover bytes: here the small file ends with the first half of the marker and the big
    # one has the whole marker exactly where the small file stops, so reading past the small file's end would "find" it.
    $mb=[Text.Encoding]::ASCII.GetBytes($marker); $half=12; $smallLen=1000000
    foreach($order in @(@('a-big.bin','b-small.bin'),@('b-big.bin','a-small.bin'))){
        $rd=Join-Path $tmp ('reuse-'+$order[0]); New-Item -ItemType Directory $rd | Out-Null
        $big=New-Object byte[] 3000000; [Array]::Copy($mb,0,$big,$smallLen-$half,$mb.Length); [IO.File]::WriteAllBytes((Join-Path $rd $order[0]),$big)
        $small=New-Object byte[] $smallLen; [Array]::Copy($mb,0,$small,$smallLen-$half,$half); [IO.File]::WriteAllBytes((Join-Path $rd $order[1]),$small)
        $e.ScanThreads=1; $s=& $mk; $e.ScanTree([string[]]@($rd),$s,[string[]]@()); $e.ScanThreads=0
        $paths=@($s.Found | ForEach-Object { Split-Path -Leaf $_.Path })
        Assert-That ($paths.Count -eq 1 -and $paths[0] -eq $order[0]) ('Reused read buffer: only the big file is found ({0}).' -f ($paths -join ', '))
    }
    'Reused read buffer: OK'

    # ---- 1c. 5.28.8 (#59): an archive's memory estimate comes from its table of contents (biggest entry, biggest nested
    # archive), so folders of mod jars are not held to one file at a time. Unreadable or non-zip: -1 (the old guess stays).
    Add-Type -AssemblyName System.IO.Compression,System.IO.Compression.FileSystem
    $zp=Join-Path $tmp 'toc.jar'; $fs=[IO.File]::Create($zp)
    try{ $za=New-Object IO.Compression.ZipArchive($fs,[IO.Compression.ZipArchiveMode]::Create)
        foreach($en in @(@('a/One.class',1000),@('b/Big.class',300000),@('META-INF/jars/inner.jar',50000),@('c/notes.txt',20))){
            $st=$za.CreateEntry($en[0]).Open(); $st.Write((New-Object byte[] $en[1]),0,$en[1]); $st.Dispose() }
        $za.Dispose() }finally{ $fs.Dispose() }
    $nested=[long]0; $big=[YumScan.Engine]::ZipLargestEntry($zp,(Get-Item $zp).Length,[ref]$nested)
    Assert-That ($big -eq 300000 -and $nested -eq 50000) ('A jar''s biggest entry and biggest nested archive are read from its table of contents ({0}, {1}).' -f $big,$nested)
    $nz=Join-Path $tmp 'not-a.zip'; [IO.File]::WriteAllBytes($nz,(New-Object byte[] 5000))
    Assert-That ([YumScan.Engine]::ZipLargestEntry($nz,5000,[ref]$nested) -eq -1) 'A file that is not a zip gives -1 (the old estimate is used).'
    $cut=Join-Path $tmp 'cut.jar'; $bytes=[IO.File]::ReadAllBytes($zp); [IO.File]::WriteAllBytes($cut,$bytes[0..($bytes.Length-30)])
    Assert-That ([YumScan.Engine]::ZipLargestEntry($cut,($bytes.Length-29),[ref]$nested) -eq -1) 'A cut-off zip gives -1.'
    'Archive estimate: OK'

    # ---- 1d. 5.28.8 (CEO): an archive's own sizes are only used to schedule work, never trusted as the limit.
    function New-CovZip([string]$Path,[string]$Entry,[byte[]]$Data,[bool]$Stored){
        $fs=[IO.File]::Create($Path); try{ $za=New-Object IO.Compression.ZipArchive($fs,[IO.Compression.ZipArchiveMode]::Create)
            $lvl=$(if($Stored){[IO.Compression.CompressionLevel]::NoCompression}else{[IO.Compression.CompressionLevel]::Optimal})
            $st=$za.CreateEntry($Entry,$lvl).Open(); $st.Write($Data,0,$Data.Length); $st.Dispose(); $za.Dispose() }finally{ $fs.Dispose() } }
    function Find-CovIndex([byte[]]$B,[byte[]]$Sig){ for($i=$B.Length-$Sig.Length;$i -ge 0;$i--){ $ok=$true; for($j=0;$j -lt $Sig.Length;$j++){ if($B[$i+$j] -ne $Sig[$j]){ $ok=$false; break } }; if($ok){ return $i } }; return -1 }
    $payload=[Text.Encoding]::ASCII.GetBytes(('x'*5000)+' '+$marker+' '+('y'*5000))
    # (a) A lying size: the entry says it unpacks to 10 bytes, the marker sits after byte 5,000.
    $ld=Join-Path $tmp 'lying'; New-Item -ItemType Directory $ld | Out-Null; $lz=Join-Path $ld 'small.zip'
    New-CovZip $lz 'pay.txt' $payload $false
    $zb=[IO.File]::ReadAllBytes($lz); [BitConverter]::GetBytes([uint32]10).CopyTo($zb,22)
    $cdi=Find-CovIndex $zb ([byte[]](0x50,0x4B,1,2)); [BitConverter]::GetBytes([uint32]10).CopyTo($zb,$cdi+24); [IO.File]::WriteAllBytes($lz,$zb)
    $lh=@($e.ScanFile($lz))
    Assert-That (@($lh | Where-Object { $_.Path -like '*>pay.txt' }).Count -eq 1) ('An entry that lies about its size is unpacked in full and its content found: '+(($lh | ForEach-Object { $_.Path }) -join ', '))
    # (b) A broken table of contents: the archive cannot be opened as a zip. It is never called clean (partly checked),
    # and a stored entry's bytes are still found by the whole-file check. 5.28.9 (QA, Z6): its entries are read from
    # their own headers (as tar.exe does), so the packed entry is found too (Tests\ZipLocalHeadersTest.ps1).
    $bd=Join-Path $tmp 'broken'; New-Item -ItemType Directory $bd | Out-Null
    $bz=Join-Path $bd 'packed.zip'; New-CovZip $bz 'pay.txt' $payload $false
    $sz=Join-Path $bd 'stored.zip'; New-CovZip $sz 'pay.txt' $payload $true
    $hz=Join-Path $bd 'harmless.zip'; New-CovZip $hz 'notes.txt' ([Text.Encoding]::ASCII.GetBytes('x'*5000)) $false
    foreach($z in $bz,$sz,$hz){ $b=[IO.File]::ReadAllBytes($z); $ei=Find-CovIndex $b ([byte[]](0x50,0x4B,5,6)); [BitConverter]::GetBytes([uint32]0x7FFFFFF0).CopyTo($b,$ei+16); [IO.File]::WriteAllBytes($z,$b) }
    $p0=$e.PartlyRead; $s=& $mk; $e.ScanTree([string[]]@($bd),$s,[string[]]@())
    $bf=@($s.Found | ForEach-Object { Split-Path -Leaf $_.Path })
    Assert-That ($bf -contains 'stored.zip') ('A stored entry in a broken zip is still found: '+($bf -join ', '))
    Assert-That (@($s.Found | Where-Object { $_.Path -like '*packed.zip>pay.txt' }).Count -eq 1) ('A packed entry in a broken zip is found from its own header: '+(($s.Found | ForEach-Object { $_.Path }) -join ', '))
    Assert-That (($e.PartlyRead-$p0) -ge 1) ('A broken zip with nothing found is counted as partly checked, never clean ({0}).' -f ($e.PartlyRead-$p0))
    'Lying archives: OK'

    # ---- 2. Quarantine a stream (verified), put it back as its own file
    $q=Move-YumToQuarantine -Path $h[0].Path -Threat 'YumCovTest' -Sha256 $h[0].Sha256 -FileId $h[0].FileId
    Assert-That ([bool]$q.Success) ('The stream is quarantined: '+$q.Message)
    Assert-That ([IO.File]::ReadAllText($host1) -eq 'just some notes' -and @([YumScan.FileVault]::NamedStreams($host1)).Count -eq 0) 'Only the stream was removed; the file itself is untouched.'
    $qi=@(Get-YumQuarantine | Where-Object { $_.Id -eq $q.Id })[0]
    Assert-That ($qi.Sha256 -eq $streamSha -and $qi.Original -eq ($host1+':payload')) 'The record names the stream and its hash.'
    $payload=Join-Path (Get-YumClamAvPaths).Quarantine ($q.Id+'.quarantine')

    # ---- 3. Payload permissions
    $acl=[IO.File]::GetAccessControl($payload); $me=[Security.Principal.WindowsIdentity]::GetCurrent().User
    $mine=@($acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]) | Where-Object { $_.IdentityReference -eq $me -and $_.AccessControlType -eq 'Allow' })
    $rights=0; foreach($r in $mine){ $rights=$rights -bor [int]$r.FileSystemRights }
    Assert-That ($acl.AreAccessRulesProtected) 'The quarantined file does not inherit the folder''s permissions.'
    Assert-That (($rights -band 0x20) -eq 0 -and ($rights -band 0x2) -eq 0 -and ($rights -band 0x4) -eq 0 -and ($rights -band 0x10000) -ne 0) ('You can read and delete it, not run or change it (rights 0x{0:X}).' -f $rights)
    # An administrator keeps full control by design (GitHub's test machine runs as one); the rights above are what count there.
    if(-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){ $ex=$null; try{ [IO.File]::AppendAllText($payload,'x') }catch{ $ex=$_ }; Assert-That ($null -ne $ex) 'Writing into the quarantined file is refused.' }
    $r=Restore-YumFromQuarantine -Id $q.Id
    $back=$host1+'.payload.restored'
    Assert-That ([bool]$r.Success -and [IO.File]::Exists($back) -and [IO.File]::ReadAllText($back) -match $marker) ('Put back: a separate file next to it: '+$r.Message)
    Assert-That (@([YumScan.FileVault]::NamedStreams($host1)).Count -eq 0) 'Put back never writes into the file.'
    Assert-That (-not ([IO.File]::GetAccessControl($back)).AreAccessRulesProtected) 'A file put back has normal (inherited) permissions again.'
    Remove-Item -LiteralPath $back -Force
    # A changed stream is left alone.
    Set-Content -LiteralPath $host1 -Stream 'payload' -Value ('hidden '+$marker)
    $h2=@($e.ScanFile($host1))[0]; Set-Content -LiteralPath $host1 -Stream 'payload' -Value ('changed '+$marker)
    $q2=Move-YumToQuarantine -Path $h2.Path -Threat 'YumCovTest' -Sha256 $h2.Sha256 -FileId $h2.FileId
    Assert-That (-not $q2.Success -and [bool]$q2.Changed -and @([YumScan.FileVault]::NamedStreams($host1)).Count -eq 1) 'A stream changed since the scan is not moved.'
    Remove-Item -LiteralPath $host1 -Stream 'payload'
    'Quarantine and permissions: OK'

    # ---- 4. Links
    $outside=Join-Path $tmp 'outside'; New-Item -ItemType Directory $outside | Out-Null
    [IO.File]::WriteAllText((Join-Path $outside 'secret.txt'),$marker)
    New-Item -ItemType Junction -Path (Join-Path $root 'jump') -Target $outside | Out-Null
    Assert-That ([YumScan.FileVault]::IsLink((Join-Path $root 'jump')) -and -not [YumScan.FileVault]::IsLink($root)) 'A junction is recognised as a link; a folder is not.'
    $fileLink=$false; try{ New-Item -ItemType SymbolicLink -Path (Join-Path $root 'secret-link.txt') -Target (Join-Path $outside 'secret.txt') -ErrorAction Stop | Out-Null; $fileLink=$true }catch{}
    $s=& $mk; $e.ScanTree([string[]]@($root),$s,[string[]]@())
    Assert-That (@($s.Found).Count -eq 0 -and $e.LinksSkipped -ge $(if($fileLink){2}else{1})) ('Links are not followed ({0} found, {1} links skipped, file link test: {2}).' -f @($s.Found).Count,$e.LinksSkipped,$fileLink)
    'Links: OK'

    # ---- 5. A damaged archive is never remembered as clean
    $cz=Join-Path $tmp 'cz'; New-Item -ItemType Directory $cz | Out-Null
    $zipBytes=[byte[]](0x50,0x4B,0x03,0x04)+[byte[]](1..4000 | ForEach-Object { [byte](($_*37) % 251) })
    [IO.File]::WriteAllBytes((Join-Path $cz 'broken.zip'),$zipBytes)
    [IO.File]::WriteAllText((Join-Path $cz 'plain.txt'),'plain')
    $cf=Join-Path $tmp 'clean.bin'
    $e.LoadCleanCache($cf,'c1'); $s=& $mk; $e.ScanTree([string[]]@($cz),$s,[string[]]@()); $e.SaveCleanCache($cf)
    $e.LoadCleanCache($cf,'c1'); $s=& $mk; $e.ScanTree([string[]]@($cz),$s,[string[]]@())
    Assert-That ($e.CleanSkipped -eq 1) ('Only the plain file is remembered as clean; the damaged archive is read again ({0} skipped).' -f $e.CleanSkipped)
    Assert-That ($e.PartlyRead -eq 1) ('The damaged archive is counted as partly checked ({0}).' -f $e.PartlyRead)
    $s=& $mk; $e.ScanTree([string[]]@($cz,(Join-Path $cz 'plain.txt')),$s,[string[]]@($cz))
    Assert-That ($e.Excluded -eq 2 -and [int]$s.Files -eq 0) ('Excluded folders and files are counted, not scanned ({0}).' -f $e.Excluded)
    'Damaged archives: OK'

    # ---- 5b. (GitHub #11) The scan result puts every file in one group, and the finish message names partly checked files.
    $r=Invoke-YumOwnScan -Targets @($cz)
    $cv=$r.Coverage
    Assert-That ($cv.Clean -eq 1 -and $cv.Partly -eq 1 -and $cv.Detected -eq 0 -and $cv.Unreadable -eq 0) ('Coverage: {0}' -f ($cv | ConvertTo-Json -Compress))
    $logText=[IO.File]::ReadAllText($r.Log)
    Assert-That ($logText.Contains('Result: 1 clean, 0 with a find, 1 partly checked') -and $logText.Contains('checked only in part')) "The report lists the groups: $logText"
    $sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
    $a=$sp.IndexOf('        $skip=0; try{ $skip=[int]$r.Errors }catch{}'); $b=$sp.IndexOf("`n",$sp.IndexOf('$st.Message=if($r.Message)',$a))
    Assert-That ($a -ge 0 -and $b -gt $a) 'The finish message code is where it was.'
    $st=@{ClamLabel='Virus scan'}; $n=0
    . ([scriptblock]::Create($sp.Substring($a,$b-$a)))
    Assert-That ($st.Message -like 'Virus scan finished: * files checked, nothing found (1 only partly checked - see the report). Report: *') ('Finish message: {0}' -f $st.Message)
    'Coverage groups: OK'

    # ---- 5b. 5.28.8 (audit): a folder whose file list fails part-way still has its sub-folders scanned, and a sub-folder
    # list that fails part-way keeps the ones it found (one try covered both before). Stand-in listings that fail after
    # their first entry, like a drive that stops answering.
    if(-not ('YumTestFlakyList2' -as [type])){ Add-Type -TypeDefinition @"
using System; using System.Collections.Generic; using System.IO; using System.Linq;
public static class YumTestFlakyList2 {
    static IEnumerable<string> FirstThenFail(string[] items) { yield return items[0]; throw new UnauthorizedAccessException("stand-in: listing stopped"); }
    public static Func<string, IEnumerable<string>> Files(string root) { return d => d == root ? FirstThenFail(Directory.GetFiles(d).OrderBy(x => x, StringComparer.Ordinal).ToArray()) : Directory.EnumerateFiles(d); }
    public static Func<string, IEnumerable<string>> Dirs(string root) { return d => d == root ? FirstThenFail(Directory.GetDirectories(d).OrderBy(x => x, StringComparer.Ordinal).ToArray()) : Directory.EnumerateDirectories(d); }
    public static Func<string, IEnumerable<string>> Never() { return d => { throw new UnauthorizedAccessException("no"); }; }
}
"@ }
    $fr=Join-Path $tmp 'flaky'; foreach($sd in 'a','b','b\deep','c'){ New-Item -ItemType Directory (Join-Path $fr $sd) -Force | Out-Null }
    foreach($fp in 'one.txt','two.txt','a\in-a.txt','b\deep\in-deep.txt','c\in-c.txt'){ [IO.File]::WriteAllText((Join-Path $fr $fp),('x '+$marker)) }
    $e.ListFiles=[YumTestFlakyList2]::Files($fr)
    $s=& $mk; $e.ScanTree([string[]]@($fr),$s,[string[]]@())
    $got=@($s.Found | ForEach-Object { [IO.Path]::GetFileName([string]$_.Path) } | Sort-Object -Unique)
    Assert-That (($got -join ',') -eq 'in-a.txt,in-c.txt,in-deep.txt,one.txt' -and $e.Errors -eq 1) ('File list failed part-way: every sub-folder still scanned, one error (found {0}; errors {1}).' -f ($got -join ','),$e.Errors)
    $e.ListFiles=$null; $e.ListDirs=[YumTestFlakyList2]::Dirs($fr)
    $s=& $mk; $e.ScanTree([string[]]@($fr),$s,[string[]]@())
    $got=@($s.Found | ForEach-Object { [IO.Path]::GetFileName([string]$_.Path) } | Sort-Object -Unique)
    Assert-That (($got -join ',') -eq 'in-a.txt,one.txt,two.txt' -and $e.Errors -eq 1) ('Sub-folder list failed part-way: the files and the folder found before it are scanned (found {0}; errors {1}).' -f ($got -join ','),$e.Errors)
    $e.ListFiles=[YumTestFlakyList2]::Never(); $e.ListDirs=[YumTestFlakyList2]::Never()
    $s=& $mk; $e.ScanTree([string[]]@($fr),$s,[string[]]@()); $e.ListFiles=$null; $e.ListDirs=$null
    Assert-That (@($s.Found).Count -eq 0 -and $e.Errors -eq 1) ('A folder that cannot be opened at all counts once (errors {0}).' -f $e.Errors)
    'Folder listing: OK'

    # ---- 6. Wiring
    $ys=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\YumScan.ps1'))
    Assert-That ($ys -match 'StreamsScanned' -and $ys -match 'LinksSkipped' -and $ys -match 'OnlineOnlySkipped') 'The scan log says what was checked and what was not.'
}
finally{ $script:Yum.ConfigDirectory=$oldDir; try{ cmd /c rmdir (Join-Path $tmp 'scan\jump') 2>$null }catch{}; Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'ScanCoverageTest passed'
