#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.0 (CEO, TODO "Reproducible release builds"): two builds of one commit give the same files, so SHA256SUMS can be
# compared as a whole. Zip entries carry the commit's own time in one fixed order; Tools\Set-ReproducibleExe.ps1 sets
# the three values the .NET Framework compiler makes new on every build (PE time stamp, module ID, one helper class
# name) - the time stamp to the commit's time (5.29.3), the others from the file's own content - and nothing else. Nothing built here is started: the exes are only loaded
# into this test to run a method of theirs (CI's Release510UpdateTest starts the real ones).
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
Add-Type -AssemblyName System.IO.Compression,System.IO.Compression.FileSystem
$ps=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$csc=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$repro=Join-Path $repoRoot 'Tools\Set-ReproducibleExe.ps1'
$tmp=Join-Path $env:TEMP ('yum-repro-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp | Out-Null
function Get-Sha([string]$Path){ return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }
function Invoke-Repro([string]$Path){
    $eap=$ErrorActionPreference; $ErrorActionPreference='Continue'   # a refusal is written to the error stream
    $o=& $ps -NoProfile -ExecutionPolicy Bypass -File $repro -Path $Path 2>&1; $code=$LASTEXITCODE
    $ErrorActionPreference=$eap
    return [pscustomobject]@{Ok=($code -eq 0);Text=(($o | ForEach-Object { "$_" }) -join ' ')}
}
function Get-Fingerprint([string]$Exe){ $o=@(& $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot 'Tools\Get-ReleaseCodeFingerprint.ps1') -Path $Exe 2>&1); return ([string]$o[-1]).Trim() }
function New-Exe([string]$Source,[string]$Out,[string[]]$Extra=@()){
    $dir=Split-Path -Parent $Out; New-Item -ItemType Directory $dir -Force | Out-Null; $cs=Join-Path $dir 'p.cs'; [IO.File]::WriteAllText($cs,$Source)   # same file name: it is part of the program
    $o=& $csc /nologo /target:exe /optimize+ ('/out:'+$Out) @Extra $cs 2>&1
    Assert-That ($LASTEXITCODE -eq 0) ('A small test program compiles: '+(($o | Out-String).Trim()))
}
try{
    # ---------- two release builds of this commit (a few seconds apart) are the same, file for file
    foreach($d in 'a','b'){
        & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot 'Tools\Build-Release.ps1') -Version 9.9.9 -OutDir (Join-Path $tmp $d) | Out-Null
        Assert-That ($LASTEXITCODE -eq 0) "Build $d works."
        Start-Sleep -Seconds 2   # another clock time: before 5.29.0 this alone made other bytes
    }
    $sumA=[IO.File]::ReadAllText((Join-Path $tmp 'a\SHA256SUMS.txt')); $sumB=[IO.File]::ReadAllText((Join-Path $tmp 'b\SHA256SUMS.txt'))
    Assert-That ($sumA -ceq $sumB) ("Two builds of one commit give the same SHA256SUMS:`n$sumA`n$sumB")
    foreach($n in 'YUMRAM-9.9.9.zip','YUMRAM-Setup-9.9.9.exe'){ Assert-That ((Get-Sha (Join-Path $tmp "a\$n")) -eq (Get-Sha (Join-Path $tmp "b\$n"))) "$n is the same in both builds." }

    # ---------- the zip: the commit's time on every entry, in one fixed order
    $ct=[DateTimeOffset]::Parse(([string](& git -C $repoRoot log -1 --format=%cI)).Trim(),[Globalization.CultureInfo]::InvariantCulture).ToUniversalTime()
    $za=[IO.Compression.ZipFile]::OpenRead((Join-Path $tmp 'a\YUMRAM-9.9.9.zip'))
    try{
        $names=@($za.Entries | ForEach-Object { $_.FullName })
        $bad=@($za.Entries | Where-Object { $_.LastWriteTime.DateTime -ne $ct.DateTime.AddSeconds(-($ct.Second % 2)) })   # zip times have 2-second steps
        Assert-That ($bad.Count -eq 0) ('Every zip entry has the commit time {0:u}: {1}' -f $ct,(($bad | Select-Object -First 3 | ForEach-Object { '{0} {1}' -f $_.FullName,$_.LastWriteTime }) -join ', '))
        $sorted=[string[]]$names.Clone(); [Array]::Sort($sorted,[StringComparer]::Ordinal)
        Assert-That ([Linq.Enumerable]::SequenceEqual([string[]]$names,$sorted)) 'The zip entries are in ordinal order (the same on every PC).'
        Assert-That ($names -contains 'YUMRAM.exe' -and $names -contains 'App/YUMRAM.ps1') 'The zip holds the program.'
        $e=$za.GetEntry('YUMRAM.exe'); $s=$e.Open(); $ms=New-Object IO.MemoryStream; try{ $s.CopyTo($ms) }finally{ $s.Dispose() }
        $exeBytes=$ms.ToArray()
    }finally{ $za.Dispose() }

    # ---------- 5.29.3: the build date in both programs is the commit's own time, not a made-up one
    $wantStamp=[long]$ct.ToUnixTimeSeconds()
    foreach($pair in @(@('YUMRAM.exe',$exeBytes),@('the installer',[IO.File]::ReadAllBytes((Join-Path $tmp 'a\YUMRAM-Setup-9.9.9.exe'))))){
        $pb=[byte[]]$pair[1]; $got=[long][BitConverter]::ToUInt32($pb,[BitConverter]::ToInt32($pb,0x3C)+8)
        Assert-That ($got -eq $wantStamp) ('The build date of {0} is the commit time ({1}, expected {2}).' -f $pair[0],$got,$wantStamp)
    }

    # ---------- the patched programs load and run their code (never started as programs)
    $L=[Reflection.Assembly]::Load($exeBytes); $nps=[Reflection.BindingFlags]'NonPublic,Public,Static'
    $vd=[string](Join-Path $tmp 'vd'); New-Item -ItemType Directory $vd | Out-Null; [IO.File]::WriteAllText((Join-Path $vd 'VERSION'),"9.9.9`r`n")
    Assert-That (([string]$L.GetType('YumramLauncher').GetMethod('ReadVersion',$nps).Invoke($null,@($vd))) -eq '9.9.9') 'The reproducible YUMRAM.exe loads and runs its code.'
    $mvid=$L.ManifestModule.ModuleVersionId
    $helper=@($L.GetTypes() | Where-Object { $_.Name -like '<PrivateImplementationDetails>*' })
    Assert-That ($helper.Count -le 1) 'At most one compiler helper class.'
    if($helper.Count){ Assert-That ($helper[0].Name -ceq ('<PrivateImplementationDetails>{{{0}}}' -f $mvid.ToString('D').ToUpperInvariant())) ('The helper class is named after the module ID ({0}).' -f $helper[0].Name) }
    $S=[Reflection.Assembly]::Load([IO.File]::ReadAllBytes((Join-Path $tmp 'a\YUMRAM-Setup-9.9.9.exe')))
    Assert-That (([string]$S.GetType('YumramSetup').GetMethod('ReadEmbeddedVersion',$nps).Invoke($null,@())) -eq '9.9.9') 'The reproducible installer loads and reads the zip it carries.'

    # ---------- Set-ReproducibleExe: only the three values change, and the code stays the same
    $src='class P{static int[] T={1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16}; static void Main(){System.Console.WriteLine(T.Length+"one");}}'
    New-Exe $src (Join-Path $tmp 'c1\p.exe'); Start-Sleep -Seconds 2; New-Exe $src (Join-Path $tmp 'c2\p.exe')
    $raw1=[IO.File]::ReadAllBytes((Join-Path $tmp 'c1\p.exe'))
    Assert-That ((Get-Sha (Join-Path $tmp 'c1\p.exe')) -ne (Get-Sha (Join-Path $tmp 'c2\p.exe'))) 'The compiler alone builds other bytes each time (why this is needed).'
    $fpRaw=Get-Fingerprint (Join-Path $tmp 'c1\p.exe')
    foreach($n in 'c1','c2'){ $r=Invoke-Repro (Join-Path $tmp "$n\p.exe"); Assert-That $r.Ok ("Set-ReproducibleExe works on $n.exe: "+$r.Text); Assert-That ($r.Text -match '1 helper name') ('The helper class (made for the array) is named from the content: '+$r.Text) }
    Assert-That ((Get-Sha (Join-Path $tmp 'c1\p.exe')) -eq (Get-Sha (Join-Path $tmp 'c2\p.exe'))) 'After it, both builds are the same bytes.'
    Assert-That ((Get-Fingerprint (Join-Path $tmp 'c1\p.exe')) -eq $fpRaw) 'The code is unchanged (same fingerprint before and after).'
    $fixed=[IO.File]::ReadAllBytes((Join-Path $tmp 'c1\p.exe')); $diff=0; for($i=0;$i -lt $raw1.Length;$i++){ if($raw1[$i] -ne $fixed[$i]){ $diff++ } }
    Assert-That ($raw1.Length -eq $fixed.Length -and $diff -le 56) ('Only the three values change: same length, {0} bytes differ (at most 4+16+36).' -f $diff)
    $h=Get-Sha (Join-Path $tmp 'c1\p.exe'); $r=Invoke-Repro (Join-Path $tmp 'c1\p.exe'); Assert-That ($r.Ok -and (Get-Sha (Join-Path $tmp 'c1\p.exe')) -eq $h) 'Running it twice changes nothing.'
    New-Exe ($src -replace 'one','two') (Join-Path $tmp 'c3\p.exe'); $r=Invoke-Repro (Join-Path $tmp 'c3\p.exe')
    $m1=[Reflection.Assembly]::Load([IO.File]::ReadAllBytes((Join-Path $tmp 'c1\p.exe'))).ManifestModule.ModuleVersionId
    $m3=[Reflection.Assembly]::Load([IO.File]::ReadAllBytes((Join-Path $tmp 'c3\p.exe'))).ManifestModule.ModuleVersionId
    Assert-That ($r.Ok -and $m1 -ne $m3 -and $m1 -ne [guid]::Empty) 'Other code gets another module ID (never a blank one).'
    $out=& (Join-Path $env:SystemRoot 'System32\cmd.exe') /c ('"{0}"' -f (Join-Path $tmp 'c1\p.exe'))
    Assert-That ([string]$out -eq '16one') ('A reproducible small test program runs ({0}).' -f $out)

    # ---------- what it does not expect stops the build
    [IO.File]::WriteAllText((Join-Path $tmp 'text.exe'),'not a program')
    $r=Invoke-Repro (Join-Path $tmp 'text.exe'); Assert-That (-not $r.Ok -and $r.Text -match 'not a Windows program') ('A non-program is refused: '+$r.Text)
    New-Exe $src (Join-Path $tmp 'c4\p.exe') @('/debug+'); $r=Invoke-Repro (Join-Path $tmp 'c4\p.exe')
    Assert-That (-not $r.Ok -and $r.Text -match 'debug information') ('A build with debug information is refused: '+$r.Text)
    $sg=[IO.File]::ReadAllBytes((Join-Path $tmp 'c2\p.exe')); $pe=[BitConverter]::ToInt32($sg,0x3C); $sg[$pe+24+96+8*4]=1; [IO.File]::WriteAllBytes((Join-Path $tmp 'signed.exe'),$sg)
    $r=Invoke-Repro (Join-Path $tmp 'signed.exe'); Assert-That (-not $r.Ok -and $r.Text -match 'already signed') ('A signed program is never changed: '+$r.Text)

    # ---------- both build scripts use it, before signing
    $bl=[IO.File]::ReadAllText((Join-Path $repoRoot 'Tools\Build-Launcher.ps1')); $br=[IO.File]::ReadAllText((Join-Path $repoRoot 'Tools\Build-Release.ps1'))
    Assert-That ($bl -match "Set-ReproducibleExe\.ps1'\) -Path \`$Out") 'Build-Launcher.ps1 makes YUMRAM.exe reproducible.'
    Assert-That ($br -match "Set-ReproducibleExe\.ps1'\) -Path \`$setupExe" -and $br.IndexOf('Set-ReproducibleExe') -gt $br.IndexOf('Building the installer failed')) 'Build-Release.ps1 makes the installer reproducible after compiling it.'
    Assert-That ($br -match '\$entry\.LastWriteTime=\$entryTime' -and $br -notmatch '\$entry\.LastWriteTime=\$file\.LastWriteTime') 'Zip entries no longer take the checkout''s file times.'
}finally{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'ReproducibleBuildTest passed: two builds of one commit give the same SHA256SUMS; only the PE time stamp, module ID and helper name are set, the code is unchanged and runs.'
