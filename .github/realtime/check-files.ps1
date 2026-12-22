#requires -Version 5.1
# One-off, read only (QA, 22 Dec 2026): are the kept files of the finished 5.29.3 really what the commit says?
#  a) SHA256SUMS.txt itself: its lines, its length, its line ends, and its SHA-256 measured from the file
#  b) every file in the ZIP against the same path in git at the commit, byte by byte. Nothing is unpacked or started.
param([Parameter(Mandatory=$true)][string]$Dir,[Parameter(Mandatory=$true)][string]$Commit,[string]$Version='5.29.3')
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.IO.Compression,System.IO.Compression.FileSystem
$sha=[Security.Cryptography.SHA256]::Create()
function Get-Sha([byte[]]$Bytes){ return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant() }
function Get-GitBytes([string]$Path){
    # exactly what git stores ("git show <commit>:<path>"), read as bytes; $null when git has no such file
    $i=New-Object Diagnostics.ProcessStartInfo 'git',('cat-file blob "{0}:{1}"' -f $Commit,$Path)
    $i.UseShellExecute=$false; $i.RedirectStandardOutput=$true; $i.RedirectStandardError=$true; $i.WorkingDirectory=(Get-Location).Path
    $p=[Diagnostics.Process]::Start($i); $m=New-Object IO.MemoryStream; $p.StandardOutput.BaseStream.CopyTo($m); [void]$p.StandardError.ReadToEnd(); $p.WaitForExit()
    if($p.ExitCode -ne 0){ return $null }
    return ,$m.ToArray()
}
function Remove-CrBeforeLf([byte[]]$Bytes){
    $o=New-Object IO.MemoryStream
    for($n=0;$n -lt $Bytes.Length;$n++){ if($Bytes[$n] -eq 13 -and $n+1 -lt $Bytes.Length -and $Bytes[$n+1] -eq 10){ continue }; $o.WriteByte($Bytes[$n]) }
    return ,$o.ToArray()
}

'== a) SHA256SUMS.txt'
$sums=(Resolve-Path (Join-Path $Dir 'SHA256SUMS.txt')).Path; $b=[IO.File]::ReadAllBytes($sums)
[IO.File]::ReadAllLines($sums) | ForEach-Object { 'line: '+$_ }
'length {0} bytes, {1} LF, {2} CR, first byte {3}' -f $b.Length,@($b | Where-Object { $_ -eq 10 }).Count,@($b | Where-Object { $_ -eq 13 }).Count,$b[0]
'SUMS-FILE {0}' -f (Get-Sha $b)
foreach($f in "YUMRAM-Setup-$Version.exe","YUMRAM-$Version.zip"){ 'FILE {0} {1}' -f (Get-Sha ([IO.File]::ReadAllBytes((Resolve-Path (Join-Path $Dir $f)).Path))),$f }

'== b) the ZIP against git at '+$Commit
$same=0; $ends=0; $diff=@(); $onlyZip=@(); $inZip=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
$za=[IO.Compression.ZipFile]::OpenRead((Resolve-Path (Join-Path $Dir "YUMRAM-$Version.zip")).Path)
try{
    foreach($e in $za.Entries){
        $m=New-Object IO.MemoryStream; $s=$e.Open(); try{ $s.CopyTo($m) }finally{ $s.Dispose() }
        $z=$m.ToArray(); $name=$e.FullName; if(-not $inZip.Add($name)){ throw "Twice in the ZIP: $name" }
        $g=Get-GitBytes $name
        if($null -eq $g){ $onlyZip+=('{0} ({1} bytes, {2})' -f $name,$z.Length,(Get-Sha $z)); continue }
        $hz=Get-Sha $z; $hg=Get-Sha $g
        if($hz -eq $hg){ $same++; continue }
        if((Get-Sha (Remove-CrBeforeLf $z)) -eq (Get-Sha (Remove-CrBeforeLf $g))){ $ends++; continue }
        $diff+=('{0} (zip {1}, git {2})' -f $name,$hz,$hg)
    }
}finally{ $za.Dispose() }
$all=@(git -c core.quotepath=off ls-tree -r --name-only $Commit); if($LASTEXITCODE -ne 0){ throw 'git could not list the commit' }
$meant='^(App|Config|Core|UI)/|^(README\.md|CHANGELOG\.md|LICENSE|VERSION|Launcher/YUMRAM\.ico|Launcher/SafeZip\.cs|Tools/Bench-CpuCare\.ps1)$'
$missing=@($all | Where-Object { $_ -match $meant -and -not $inZip.Contains($_) })
$rest=@($all | Where-Object { $_ -notmatch $meant -and -not $inZip.Contains($_) })
'COUNT in the ZIP {0}' -f $inZip.Count
'COUNT same bytes as git {0}' -f $same
'COUNT same text, only the line ends differ (git keeps LF, Windows builds with CRLF: .gitattributes) {0}' -f $ends
'COUNT different {0}' -f $diff.Count
$diff | ForEach-Object { 'DIFFERENT '+$_ }
'COUNT only in the ZIP {0}' -f $onlyZip.Count
$onlyZip | ForEach-Object { 'ONLY-IN-ZIP '+$_ }
'COUNT only in git, although the ZIP should have it {0}' -f $missing.Count
$missing | ForEach-Object { 'MISSING '+$_ }
'COUNT only in git, never packed (tests, docs, build tools...) {0}' -f $rest.Count
$rest | ForEach-Object { if($_.Contains('/')){ $_.Split('/')[0]+'/' }else{ $_ } } | Group-Object | Sort-Object Name | ForEach-Object { 'NOT-PACKED {0} {1}' -f $_.Name,$_.Count }
'END'
