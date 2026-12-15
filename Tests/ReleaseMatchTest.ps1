#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.8 (QA safety item): Sign-UpdateManifest compares what GitHub serves with a build made here before signing.
# Two builds of the same code match, also when the exes differ in bytes but not in code (code signing changes the bytes;
# 5.29.0: two unsigned builds of one commit are now the same bytes, Tests\ReproducibleBuildTest.ps1); a changed script, an extra file,
# a different YUMRAM.exe and an installer carrying another zip are each refused. The signer runs the check.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
Add-Type -AssemblyName System.IO.Compression,System.IO.Compression.FileSystem
$check=Join-Path $repoRoot 'Tools\Test-ReleaseMatchesTag.ps1'
$tmp=Join-Path $env:TEMP ('yum-relmatch-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp | Out-Null
function Invoke-Match([string]$Zip,[string]$Setup){ try{ return [string](& $check -Zip $Zip -Setup $Setup -Version 9.9.9 -LocalDir (Join-Path $tmp 'b')) }catch{ return 'REFUSED: '+$_.Exception.Message } }
function Edit-ZipCopy([string]$From,[string]$To,[scriptblock]$Change){ Copy-Item -LiteralPath $From -Destination $To; $za=[IO.Compression.ZipFile]::Open($To,'Update'); try{ & $Change $za }finally{ $za.Dispose() } }
function Set-ZipEntry($Za,[string]$Name,[byte[]]$Bytes){ $e=$Za.GetEntry($Name); if($e){ $e.Delete() }; $n=$Za.CreateEntry($Name); $s=$n.Open(); try{ $s.Write($Bytes,0,$Bytes.Length) }finally{ $s.Dispose() } }
try{
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot 'Tools\Build-Release.ps1') -Version 9.9.9 -OutDir (Join-Path $tmp 'a') | Out-Null
    Assert-That ($LASTEXITCODE -eq 0) 'Build a failed.'
    # Build b carries the same YUMRAM.exe with other bytes (its PE time stamp changed), as a signed exe on GitHub has.
    $za=Join-Path $tmp 'a\YUMRAM-9.9.9.zip'; $sa=Join-Path $tmp 'a\YUMRAM-Setup-9.9.9.exe'; $zb=Join-Path $tmp 'b\YUMRAM-9.9.9.zip'
    $zr=[IO.Compression.ZipFile]::OpenRead($za); try{ $s=$zr.GetEntry('YUMRAM.exe').Open(); $ms=New-Object IO.MemoryStream; try{ $s.CopyTo($ms) }finally{ $s.Dispose() } }finally{ $zr.Dispose() }
    $ex=$ms.ToArray(); $ts=[BitConverter]::ToInt32($ex,0x3C)+8; $ex[$ts]=$ex[$ts] -bxor 0xFF; $other=Join-Path $tmp 'other-bytes.exe'; [IO.File]::WriteAllBytes($other,$ex)
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot 'Tools\Build-Release.ps1') -Version 9.9.9 -OutDir (Join-Path $tmp 'b') -SignedExe $other | Out-Null
    Assert-That ($LASTEXITCODE -eq 0) 'Build b failed.'
    Assert-That ((Get-FileHash $za).Hash -ne (Get-FileHash $zb).Hash) 'The two builds differ in bytes (as on GitHub vs. here).'
    $r=Invoke-Match $za $sa
    Assert-That ($r -match '^Matches the tag') ('Two builds of the same code match: '+$r)

    $bad=Join-Path $tmp 'script.zip'; Edit-ZipCopy $za $bad { param($z) Set-ZipEntry $z 'Core/Updates.ps1' ([Text.Encoding]::UTF8.GetBytes('# changed')) }
    $r=Invoke-Match $bad $sa; Assert-That ($r -match 'REFUSED: Core/Updates\.ps1 in the published zip differs') ('A changed script is refused: '+$r)
    $bad=Join-Path $tmp 'extra.zip'; Edit-ZipCopy $za $bad { param($z) Set-ZipEntry $z 'Core/Extra.ps1' ([Text.Encoding]::UTF8.GetBytes('x')) }
    $r=Invoke-Match $bad $sa; Assert-That ($r -match 'REFUSED: .*files the tag does not build: Core/Extra\.ps1') ('An extra file is refused: '+$r)
    $bad=Join-Path $tmp 'missing.zip'; Edit-ZipCopy $za $bad { param($z) $z.GetEntry('LICENSE').Delete() }
    $r=Invoke-Match $bad $sa; Assert-That ($r -match 'REFUSED: .*lacks files the tag builds: LICENSE') ('A missing file is refused: '+$r)
    $bad=Join-Path $tmp 'exe.zip'; Edit-ZipCopy $za $bad { param($z) Set-ZipEntry $z 'YUMRAM.exe' ([IO.File]::ReadAllBytes($sa)) }
    $r=Invoke-Match $bad $sa; Assert-That ($r -match 'REFUSED: YUMRAM\.exe in the published zip is not the code the tag builds') ('Another YUMRAM.exe is refused: '+$r)
    $r=Invoke-Match $zb $sa; Assert-That ($r -match 'REFUSED: The zip inside the published installer is not the published zip') ('An installer carrying another zip is refused: '+$r)

    $sig=[IO.File]::ReadAllText((Join-Path $repoRoot 'Tools\Sign-UpdateManifest.ps1'))
    Assert-That ($sig.Contains("Test-ReleaseMatchesTag.ps1') -Zip `$files[0] -Setup `$files[1] -Version `$Version") -and $sig.IndexOf('Test-ReleaseMatchesTag.ps1') -lt $sig.IndexOf('ProtectedData]::Unprotect')) 'The signer compares with a local build before it touches the key.'
}finally{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'ReleaseMatchTest passed (two builds match; changed, extra and missing files, another YUMRAM.exe and a swapped installer zip refused; the signer runs the check).'
