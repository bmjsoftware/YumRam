#requires -Version 5.1
# One-off, never merged (Q-131). GitHub's machines only. ReproducibleBuildTest says that two builds of one commit differ since the
# setup's note came in. This builds YUMRAM.exe four times and prints which bytes differ, in which part of the file, with what is
# around them. Nothing built here is started.
param([Parameter(Mandatory=$true)][string]$Repo)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'Only on GitHub''s machines.' }
$out=Join-Path $env:RUNNER_TEMP 'launcher-diff'; [void][IO.Directory]::CreateDirectory($out)
function Get-Streams([byte[]]$B){
    # name, first byte, size of the .NET metadata parts, and where the code section lies
    $u16={ param($a) [int][BitConverter]::ToUInt16($B,$a) }; $u32={ param($a) [long][BitConverter]::ToUInt32($B,$a) }
    $pe=[int](& $u32 0x3C); $coff=$pe+4; $opt=$coff+20; $magic=& $u16 $opt; $dirs=$opt+$(if($magic -eq 0x20B){112}else{96}); $sec=$opt+(& $u16 ($coff+16)); $n=& $u16 ($coff+2)
    $secs=@(for($i=0;$i -lt $n;$i++){ $s=$sec+40*$i; [pscustomobject]@{Name=[Text.Encoding]::ASCII.GetString($B,$s,8).Trim([char]0);Va=(& $u32 ($s+12));At=(& $u32 ($s+20));Size=(& $u32 ($s+16))} })
    $at={ param($rva) foreach($s in $secs){ if($rva -ge $s.Va -and $rva -lt $s.Va+$s.Size){ return [int]($rva-$s.Va+$s.At) } } }
    $cli=& $at (& $u32 ($dirs+8*14)); $md=& $at (& $u32 ($cli+8)); $res=& $at (& $u32 ($cli+24)); $p=$md+16+[int](& $u32 ($md+12)); $c=& $u16 ($p+2); $p+=4
    foreach($s in $secs){ [pscustomobject]@{Name='section '+$s.Name;At=$s.At;Size=$s.Size} }
    if($res){ [pscustomobject]@{Name='resources';At=$res;Size=(& $u32 ($cli+28))} }
    for($i=0;$i -lt $c;$i++){ $o=& $u32 $p; $z=& $u32 ($p+4); $p+=8; $t=''; while($B[$p]){ $t+=[char]$B[$p]; $p++ }; $p++; while($p % 4){ $p++ }; [pscustomobject]@{Name=$t;At=$md+$o;Size=$z} }
}
$files=@(foreach($i in 1..4){ $f=Join-Path $out "$i\YUMRAM.exe"; [void][IO.Directory]::CreateDirectory((Split-Path $f)); & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Repo 'Tools\Build-Launcher.ps1') -Out $f | Out-Null; if($LASTEXITCODE){ throw 'build failed' }; Start-Sleep 2; $f })
# Two whole packages, compared file by file.
Add-Type -AssemblyName System.IO.Compression.FileSystem
$lists=@(foreach($d in 'ra','rb'){
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Repo 'Tools\Build-Release.ps1') -Version 9.9.9 -OutDir (Join-Path $out $d) | Out-Null; if($LASTEXITCODE){ throw 'package failed' }
    $z=[IO.Compression.ZipFile]::OpenRead((Join-Path $out "$d\YUMRAM-9.9.9.zip")); $h=@{}; $sha=[Security.Cryptography.SHA256]::Create()
    foreach($e in $z.Entries){ $s=$e.Open(); $h[$e.FullName]='{0} {1}' -f $e.Length,[BitConverter]::ToString($sha.ComputeHash($s)).Replace('-','').Substring(0,16); $s.Dispose() }; $z.Dispose(); $h; Start-Sleep 2
})
'package: {0} and {1} files' -f $lists[0].Count,$lists[1].Count
foreach($n in @($lists[0].Keys)+@($lists[1].Keys) | Sort-Object -Unique){ if($lists[0][$n] -ne $lists[1][$n]){ 'package differs: {0}: {1} / {2}' -f $n,$lists[0][$n],$lists[1][$n] } }
foreach($n in 'YUMRAM-9.9.9.zip','YUMRAM-Setup-9.9.9.exe'){ '{0}: {1} / {2}' -f $n,(Get-FileHash (Join-Path $out "ra\$n")).Hash,(Get-FileHash (Join-Path $out "rb\$n")).Hash }
$a=[IO.File]::ReadAllBytes($files[0]); 'compiler: ' + [Diagnostics.FileVersionInfo]::GetVersionInfo("$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe").FileVersion
$parts=@(Get-Streams $a); $parts | ForEach-Object { 'part {0}: {1:x} size {2:x}' -f $_.Name,$_.At,$_.Size }
foreach($f in $files){ '{0} {1} {2}' -f (Split-Path (Split-Path $f) -Leaf),(Get-Item $f).Length,(Get-FileHash $f -Algorithm SHA256).Hash }
foreach($k in 1..3){
    $b=[IO.File]::ReadAllBytes($files[$k]); if($a.Length -ne $b.Length){ "1 and $($k+1): other length"; continue }
    $runs=New-Object Collections.Generic.List[object]; $from=-1
    for($i=0;$i -lt $a.Length;$i++){ if($a[$i] -ne $b[$i]){ if($from -lt 0 -or $i-$last -gt 8){ if($from -ge 0){ $runs.Add(@($from,$last)) }; $from=$i }; $last=$i } }
    if($from -ge 0){ $runs.Add(@($from,$last)) }
    '1 and {0}: {1} places differ' -f ($k+1),$runs.Count
    foreach($r in @($runs | Select-Object -First 12)){
        $in=($parts | Where-Object { $r[0] -ge $_.At -and $r[0] -lt $_.At+$_.Size } | ForEach-Object { '{0}+{1:x}' -f $_.Name,($r[0]-$_.At) }) -join ', '
        $s=[math]::Max(0,$r[0]-24); $show={ param($x) (($x[$s..([math]::Min($r[1]+24,$s+95))] | ForEach-Object { if($_ -ge 32 -and $_ -lt 127){ [string][char]$_ }else{ '<{0:x2}>' -f $_ } }) -join '') }
        '  {0:x}-{1:x} in {2}' -f $r[0],$r[1],$in; '    ' + (& $show $a); '    ' + (& $show $b)
    }
}
