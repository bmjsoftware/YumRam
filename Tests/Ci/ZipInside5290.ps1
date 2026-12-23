#requires -Version 5.1
# QA, 23 Dec 2026: the published 5.29.0 installer carries a zip as a resource. Is it the published zip, byte for byte?
# GITHUB'S MACHINES ONLY. Reads the two published files; starts neither of them.
param([Parameter(Mandatory=$true)][string]$Out)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true' -or (-not (Test-Path 'D:\a') -and -not (Test-Path 'C:\a'))){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null; $Out=(Resolve-Path -LiteralPath $Out).Path
function Say([string]$t){ Write-Host ('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'),$t) }
function Sha($Stream){ $s=[Security.Cryptography.SHA256]::Create(); ([BitConverter]::ToString($s.ComputeHash($Stream)) -replace '-','').ToLowerInvariant() }
gh release download v5.29.0 --repo bmjsoftware/YumRam --dir $Out --clobber --pattern 'YUMRAM-*5.29.0.*'; if($LASTEXITCODE){ throw 'download' }; $env:GH_TOKEN=''
$zip=Join-Path $Out 'YUMRAM-5.29.0.zip'; $set=Join-Path $Out 'YUMRAM-Setup-5.29.0.exe'
$f=[IO.File]::OpenRead($zip); $z=Sha $f; $zl=$f.Length; $f.Dispose(); $f=[IO.File]::OpenRead($set); $s=Sha $f; $f.Dispose()
Say "published zip       $z, $zl bytes"; Say "published installer $s"
if($z -ne '932e9a1e33192817ef504c5b514148e5eafedf7f57a2c74a404f97f6ab08a788' -or $s -ne '0ca3f97e2d3fe31061b8e1c8776f303a471ce96166ae3f4c3df342ad63b25c88'){ Say 'NO RESULT: not the published files'; exit 1 }
$a=[Reflection.Assembly]::ReflectionOnlyLoadFrom($set); Say ('resources in the installer: '+($a.GetManifestResourceNames() -join ', '))
$r=$a.GetManifestResourceStream('YUMRAM.zip'); if(-not $r){ Say 'NO RESULT: no zip in it'; exit 1 }; $rl=$r.Length; $h=Sha $r
Say "zip in the installer $h, $rl bytes"; $same=($h -eq $z -and $rl -eq $zl); Say "RESULT: the same bytes: $same"; exit $(if($same){0}else{1})
