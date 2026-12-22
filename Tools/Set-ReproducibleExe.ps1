#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
5.29.0 (CEO, TODO "Reproducible release builds"): the stock .NET Framework compiler (csc 4.x) has no /deterministic
switch. Two builds of the same source differ in exactly three places:
  - the PE time stamp (COFF header),
  - the module ID (the metadata #GUID heap),
  - the name of one helper class, <PrivateImplementationDetails>{GUID} (the metadata #Strings heap).
The module ID and the helper's GUID come from the file's own content, the way deterministic compilers do it: the three
are blanked, the SHA-256 of the whole file is taken, and its bytes become those two (same length, so nothing moves).
5.29.3: the time stamp is the commit's own time (as on the zip's entries), so the build date Windows and antivirus
programs read is true - before, it came from the hash too and said years like 1986 or 1997. The same commit then gives
the same bytes; any other change gives other values. Running it twice changes nothing. Code, resources and the layout
are untouched. It runs before code signing (Build-Launcher.ps1, Build-Release.ps1), never on a signed file. Anything it does not expect (debug information, more than one module ID,
a file that is not a .NET exe) stops the build instead of being guessed at.
  powershell -File Tools\Set-ReproducibleExe.ps1 -Path <file.exe>
#>
param([Parameter(Mandatory=$true)][string]$Path)
$ErrorActionPreference='Stop'
$b=[IO.File]::ReadAllBytes($Path)
# The commit's time in whole seconds since 1970 (UTC): the same on every PC that builds this commit.
$commitTime=[long]0
try{ $ct=[string](& git -C (Split-Path -Parent $PSScriptRoot) log -1 --format=%ct 2>$null); if($LASTEXITCODE -eq 0 -and $ct.Trim() -match '^\d+$'){ $commitTime=[long]$ct.Trim() } }catch{}
if($commitTime -le 0 -or $commitTime -gt [int]::MaxValue){ $commitTime=[long]1767225600; Write-Host 'No git commit here: the build date is set to 2026-01-01, as on the zip entries.' }
function Read-PeU16([int]$At){ return [int][BitConverter]::ToUInt16($b,$At) }
function Read-PeU32([int]$At){ return [long][BitConverter]::ToUInt32($b,$At) }
if($b.Length -lt 0x200 -or $b[0] -ne 0x4D -or $b[1] -ne 0x5A){ throw ('{0} is not a Windows program.' -f $Path) }
$pe=[int](Read-PeU32 0x3C)
if($pe -lt 0x40 -or $pe+0x100 -gt $b.Length -or (Read-PeU32 $pe) -ne 0x4550){ throw ('{0} has no PE header.' -f $Path) }
$coff=$pe+4; $sections=Read-PeU16 ($coff+2); $optSize=Read-PeU16 ($coff+16); $opt=$coff+20
$magic=Read-PeU16 $opt
if($magic -ne 0x10B -and $magic -ne 0x20B){ throw ('{0}: unknown PE format 0x{1:X}.' -f $Path,$magic) }
$checksumAt=$opt+64
$dirs=$opt+$(if($magic -eq 0x20B){112}else{96}); $dirCount=Read-PeU32 ($opt+$(if($magic -eq 0x20B){108}else{92}))
if($dirCount -lt 15){ throw ('{0} is not a .NET program (no CLI header).' -f $Path) }
if((Read-PeU32 ($dirs+8*4)) -ne 0){ throw ('{0} is already signed - make it reproducible before signing.' -f $Path) }
if((Read-PeU32 ($dirs+8*6)) -ne 0){ throw ('{0} has debug information (built with /debug), which this does not handle.' -f $Path) }
$secTable=$opt+$optSize
function Get-PeFileOffset([long]$Rva){
    for($i=0;$i -lt $sections;$i++){
        $s=$secTable+40*$i; $va=Read-PeU32 ($s+12); $vs=Read-PeU32 ($s+8); $raw=Read-PeU32 ($s+20); $rs=Read-PeU32 ($s+16)
        if($Rva -ge $va -and $Rva -lt $va+[Math]::Max($vs,$rs)){ return [int]($Rva-$va+$raw) }
    }
    throw ('{0}: address 0x{1:X} is in no section.' -f $Path,$Rva)
}
$cli=Get-PeFileOffset (Read-PeU32 ($dirs+8*14))
$md=Get-PeFileOffset (Read-PeU32 ($cli+8))
if((Read-PeU32 $md) -ne 0x424A5342){ throw ('{0}: no .NET metadata.' -f $Path) }
$p=$md+16+[int](Read-PeU32 ($md+12)); $streamCount=Read-PeU16 ($p+2); $p+=4
$streams=@{}
for($i=0;$i -lt $streamCount;$i++){
    $off=Read-PeU32 $p; $size=Read-PeU32 ($p+4); $p+=8
    $n=New-Object Text.StringBuilder; while($b[$p] -ne 0){ [void]$n.Append([char]$b[$p]); $p++ }; $p++; while(($p % 4) -ne 0){ $p++ }
    $streams[$n.ToString()]=@{At=[int]($md+$off);Size=[int]$size}
}
if(-not $streams.ContainsKey('#GUID') -or -not $streams.ContainsKey('#Strings')){ throw ('{0}: the metadata has no #GUID or #Strings heap.' -f $Path) }
$guid=$streams['#GUID']
if($guid.Size -ne 16){ throw ('{0}: expected one module ID, found {1} bytes of IDs.' -f $Path,$guid.Size) }
$str=$streams['#Strings']
$heap=[Text.Encoding]::GetEncoding(28591).GetString($b,$str.At,$str.Size)   # Latin-1: one char per byte
$helpers=@([regex]::Matches($heap,'<PrivateImplementationDetails>\{([0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12})\}') | ForEach-Object { $str.At+$_.Groups[1].Index })
$hadChecksum=(Read-PeU32 $checksumAt) -ne 0
# Blank the three, hash the file, fill them in from the hash.
foreach($i in 0..3){ $b[$coff+4+$i]=0; $b[$checksumAt+$i]=0 }
foreach($i in 0..15){ $b[$guid.At+$i]=0 }
foreach($h in $helpers){ foreach($i in 0..35){ $b[$h+$i]=[byte][char]'0' } }
$sha=[Security.Cryptography.SHA256]::Create(); try{ $hash=$sha.ComputeHash($b) }finally{ $sha.Dispose() }
[Array]::Copy($hash,0,$b,$guid.At,16)
[Array]::Copy([BitConverter]::GetBytes([uint32]$commitTime),0,$b,$coff+4,4)
$name=[Text.Encoding]::ASCII.GetBytes((New-Object Guid (,[byte[]]$hash[0..15])).ToString('D').ToUpperInvariant())
foreach($h in $helpers){ [Array]::Copy($name,0,$b,$h,36) }
if($hadChecksum){
    # The compiler leaves it 0; should a tool ever set it, it is computed again (the Windows image checksum).
    $sum=[uint64]0
    for($i=0;$i -lt $b.Length;$i+=2){
        if($i -eq $checksumAt -or $i -eq $checksumAt+2){ continue }
        $w=[uint64]$b[$i]; if($i+1 -lt $b.Length){ $w+=[uint64]$b[$i+1]*256 }
        $sum+=$w; $sum=($sum -band 0xFFFF)+($sum -shr 16)
    }
    $sum=($sum -band 0xFFFF)+($sum -shr 16); $sum+=[uint64]$b.Length
    [Array]::Copy([BitConverter]::GetBytes([uint32]$sum),0,$b,$checksumAt,4)
}
[IO.File]::WriteAllBytes($Path,$b)
Write-Output ('Reproducible: {0} (time stamp from the commit; module ID and {1} helper name(s) from its content)' -f [IO.Path]::GetFileName($Path),$helpers.Count)
