#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (D-041, promises): "recovery programs can't bring shredded files back" is looked up on the drive itself. A small drive
# in a file is made, files with a marker are put on it and shredded, and then every byte of that drive is searched for the
# markers - more than any recovery program can see. A file that was only deleted must still be found, otherwise the search
# proves nothing. It makes and attaches a drive, so it runs only on GitHub's machines, never on somebody's PC.
# -Shredder: another Core\Shredder.ps1 to try. -Report: print what was found instead of failing.
param([string]$Shredder='',[switch]$Report)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
if($env:GITHUB_ACTIONS -ne 'true'){ Write-Output 'ShredProofTest: NOT RUN here. It attaches a test drive, so it runs only on GitHub''s machines.'; return }
Assert-That ((New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) 'Attaching a drive needs administrator rights.'
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
if($Shredder){ . $Shredder }

$dir=Join-Path ([IO.Path]::GetFullPath($env:TEMP)) ('yumshredproof-'+[guid]::NewGuid().ToString('N')); [void][IO.Directory]::CreateDirectory($dir)
$vhd=Join-Path $dir 'drive.vhd'; $letter=@('Y','X','W','V','U' | Where-Object { -not [IO.Directory]::Exists($_+':\') })[0]
function Invoke-DiskPart([string[]]$Lines){
    $f=Join-Path $dir 'dp.txt'; [IO.File]::WriteAllLines($f,$Lines); $o=@(& "$env:SystemRoot\System32\diskpart.exe" /s $f); if($LASTEXITCODE -ne 0){ throw ('diskpart: '+(($o | Select-Object -Last 4) -join ' ')) }
}
function Find-Marker([string[]]$Marks){
    # Where each marker is in the drive's file: a hashtable of positions.
    $found=@{}; foreach($m in $Marks){ $found[$m]=New-Object Collections.Generic.List[long] }
    $enc=[Text.Encoding]::GetEncoding(28591); $fs=[IO.File]::Open($vhd,'Open','Read','ReadWrite'); $size=8MB; $over=128; $buf=New-Object byte[] ($size+$over); $at=0L
    try{
        while($at -lt $fs.Length){
            [void]$fs.Seek($at,'Begin'); $n=0; while($n -lt $buf.Length){ $r=$fs.Read($buf,$n,$buf.Length-$n); if($r -le 0){ break }; $n+=$r }
            $s=$enc.GetString($buf,0,$n)
            foreach($m in $Marks){ $i=$s.IndexOf($m,[StringComparison]::Ordinal); while($i -ge 0 -and $i -lt $size){ $found[$m].Add($at+$i); $i=$s.IndexOf($m,$i+1,[StringComparison]::Ordinal) } }
            $at+=$size
        }
    }finally{ $fs.Dispose() }
    return $found
}
$attached=$false
try{
    Invoke-DiskPart @("create vdisk file=`"$vhd`" maximum=200 type=fixed","select vdisk file=`"$vhd`"",'attach vdisk','create partition primary','format fs=ntfs quick label=YUMTEST',"assign letter=$letter"); $attached=$true
    $root=$letter+':\'; $mark=[ordered]@{}; $rnd=New-Object Random 5; $id=[guid]::NewGuid().ToString('N').Substring(0,12)
    $body={ param([string]$M,[int]$Size) $b=New-Object byte[] $Size; $rnd.NextBytes($b); $m1=[Text.Encoding]::ASCII.GetBytes($M); for($i=0;$i+$m1.Length -le $Size;$i+=4096){ [Array]::Copy($m1,0,$b,$i,$m1.Length) }; ,$b }
    foreach($k in 'deleted','smalldel','large','middle','small','many','readonly','compressed','sparse'){ $mark[$k]=('YUMPROOF-{0}-{1}' -f $k.ToUpperInvariant(),$id) }
    [IO.File]::WriteAllBytes($root+'deleted.bin',(& $body $mark['deleted'] 300000))
    [IO.File]::WriteAllBytes($root+'large.bin',(& $body $mark['large'] 5000000))
    [IO.File]::WriteAllBytes($root+'middle.bin',(& $body $mark['middle'] 9000))
    [IO.File]::WriteAllText($root+'small.txt',$mark['small'])          # so small that Windows keeps it inside its list of files
    [IO.File]::WriteAllText($root+'smalldel.txt',$mark['smalldel'])
    [void][IO.Directory]::CreateDirectory($root+'many'); foreach($i in 1..60){ [IO.File]::WriteAllText($root+"many\$i.txt",$mark['many']+(' y'*($i*5))) }
    [IO.File]::WriteAllText($root+'readonly.txt',$mark['readonly']+(' x'*200)); (Get-Item ($root+'readonly.txt')).IsReadOnly=$true
    [void][IO.Directory]::CreateDirectory($root+'packed'); [void](& "$env:SystemRoot\System32\compact.exe" /c "$($root)packed")
    $c=New-Object byte[] 655360; for($i=0;$i -lt 10;$i++){ [Array]::Copy((& $body $mark['compressed'] 32768),0,$c,$i*65536,32768) }; [IO.File]::WriteAllBytes($root+'packed\compressed.bin',$c)
    [IO.File]::WriteAllBytes($root+'sparse.bin',(New-Object byte[] 0)); [void](& "$env:SystemRoot\System32\fsutil.exe" sparse setflag ($root+'sparse.bin')); $s=[IO.File]::Open($root+'sparse.bin','Open','Write'); $x=& $body $mark['sparse'] 131072; $s.Write($x,0,$x.Length); [void]$s.Seek(1MB,'Current'); $s.Write($x,0,$x.Length); $s.Dispose()
    Assert-That (([int][IO.File]::GetAttributes($root+'packed\compressed.bin') -band 0x800) -and ([int][IO.File]::GetAttributes($root+'sparse.bin') -band 0x200)) 'The special files are special.'
    Invoke-DiskPart @("select vdisk file=`"$vhd`"",'detach vdisk'); $attached=$false
    $before=Find-Marker @($mark.Values); foreach($k in $mark.Keys){ Assert-That ($before[$mark[$k]].Count -gt 0) ('Before: the search finds "{0}" on the drive.' -f $k) }

    Invoke-DiskPart @("select vdisk file=`"$vhd`"",'attach vdisk'); $attached=$true
    $wait=[Diagnostics.Stopwatch]::StartNew(); while(-not [IO.File]::Exists($root+'large.bin') -and $wait.Elapsed.TotalSeconds -lt 30){ Start-Sleep -Milliseconds 300 }
    [IO.File]::Delete($root+'deleted.bin'); [IO.File]::Delete($root+'smalldel.txt')
    $say=@{}; foreach($p in 'large.bin','middle.bin','small.txt','readonly.txt','packed\compressed.bin','sparse.bin','many'){ $r=Invoke-YumShred -Paths @($root+$p); Assert-That ($r.Shredded -eq $(if($p -eq 'many'){60}else{1}) -and -not [IO.File]::Exists($root+$p) -and -not [IO.Directory]::Exists($root+$p)) ('{0}: {1}' -f $p,$r.Message); $say[[IO.Path]::GetFileNameWithoutExtension($p)]=[string]$r.Message }
    $offset=[long](Get-Partition -DriveLetter $letter).Offset
    Invoke-DiskPart @("select vdisk file=`"$vhd`"",'detach vdisk'); $attached=$false
    $after=Find-Marker @($mark.Values)

    # Which part of the drive the rest is in (Windows' own list of files, its journal, or free space)
    Invoke-DiskPart @("select vdisk file=`"$vhd`"",'attach vdisk'); $attached=$true; Start-Sleep -Seconds 2
    $left=@{}
    foreach($k in $mark.Keys){
        $where=@($after[$mark[$k]] | ForEach-Object { $cl=[long][math]::Floor(($_-$offset)/4096); $q=(@(& "$env:SystemRoot\System32\fsutil.exe" volume querycluster "$($letter):" $cl) -join ' '); if($q -match '(\\\$\w+)'){ $matches[1] }else{ 'free space' } } | Group-Object | ForEach-Object { '{0} x {1}' -f $_.Count,$_.Name })
        $left[$k]=$after[$mark[$k]].Count; Write-Output ('  {0,-11} before {1,5}, after {2,5}  {3}' -f $k,$before[$mark[$k]].Count,$left[$k],($where -join ', '))
    }
    # "Wipe free space" uses this Windows tool
    [void](& "$env:SystemRoot\System32\cipher.exe" "/w:$root"); Invoke-DiskPart @("select vdisk file=`"$vhd`"",'detach vdisk'); $attached=$false
    $wiped=Find-Marker @($mark.Values); Write-Output ('  After "Wipe free space": {0}' -f ((@($mark.Keys) | ForEach-Object { '{0} {1}' -f $_,$wiped[$mark[$_]].Count }) -join ', '))
    if($Report){ return }
    Assert-That ($left['deleted'] -gt 0) 'A file that was only deleted is still on the drive: the search works.'
    foreach($k in 'large','middle','small','many','readonly'){ Assert-That ($left[$k] -eq 0) ('Shredded, but still on the drive: {0}, {1} places.' -f $k,$left[$k]) }
    foreach($k in 'compressed','sparse'){ Assert-That ($left[$k] -eq 0 -or $say[$k] -match 'free space') ('Pieces of the {0} file are still on the drive and the result does not say so: {1}' -f $k,$say[$k]) }
    foreach($k in 'deleted','compressed'){ Assert-That ($wiped[$mark[$k]].Count -eq 0) ('"Wipe free space" overwrites it: {0}' -f $k) }
    # Pieces of very small deleted files can survive the wipe (QA, 22 Dec 2026): then every wipe text has to say so.
    if(@('smalldel','small','many' | Where-Object { $wiped[$mark[$_]].Count -gt 0 }).Count){ foreach($f in 'UI\DiskCleanupPage.ps1','UI\Xaml\DiskCleanup.xaml'){ Assert-That ([IO.File]::ReadAllText((Join-Path (Split-Path -Parent $PSScriptRoot) $f)) -match 'Pieces of very small') ('Small pieces stayed after the wipe and {0} does not say so.' -f $f) } }
}finally{
    if($attached){ try{ Invoke-DiskPart @("select vdisk file=`"$vhd`"",'detach vdisk') }catch{} }
    try{ [IO.Directory]::Delete($dir,$true) }catch{}
}
Write-Output 'ShredProofTest passed: shredded content is nowhere on the drive.'
