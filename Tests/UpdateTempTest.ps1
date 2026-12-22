#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.5 (user's screen: Security "Worth a look - Guard: YUMRAM.exe ... runs from a temporary folder"):
#  - YUMRAM's own updater, checked against the signed release list, is not flagged while it runs from Temp;
#  - old update work folders are removed (35 were left in a real Temp folder), never following a link inside.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
$tmp=[IO.Path]::GetFullPath($env:TEMP).TrimEnd('\')
Assert-That (Test-YumUpdateWorkPath -Path "$tmp\YUMRAM-update-5.28.5-0123456789ab\staging\YUMRAM.exe") 'The update folder is recognised.'
Assert-That (Test-YumUpdateWorkPath -Path "$tmp\YUMRAM-update-5.27.2\staging\YUMRAM.exe") 'Older update folders too.'
Assert-That (-not (Test-YumUpdateWorkPath -Path "$tmp\evil\YUMRAM.exe")) 'Any other Temp folder is not.'
Assert-That (-not (Test-YumUpdateWorkPath -Path "$tmp\YUMRAM-update-5.28.5-0123456789ab..\..\x.exe")) 'No climbing out with ..'

$cfg=Join-Path $env:TEMP ('yum-updtmp-cfg-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $cfg | Out-Null
$cfg=[IO.Path]::GetFullPath($cfg)   # GitHub's TEMP is a short name (RUNNER~1); YUMRAM answers with full paths
$old=$script:Yum.ConfigDirectory; $made=@(); $target=$null
try{
    $script:Yum.ConfigDirectory=$cfg
    # 5.29.3: updates are unpacked in YUMRAM's own folder, not in Temp; Temp is only the spare place.
    $ownBase=Join-Path $cfg 'Runtime\Updates'
    $bases=@(Get-YumUpdateWorkBases)
    Assert-That ($bases.Count -eq 2 -and $bases[0] -eq $ownBase -and $bases[1] -eq $tmp) ('YUMRAM''s own folder comes first ({0}).' -f ($bases -join ', '))
    Assert-That (Test-YumUpdateWorkPath -Path "$ownBase\YUMRAM-update-5.29.4-0123456789ab\staging\YUMRAM.exe") 'An update folder there is recognised.'
    Assert-That (-not (Test-YumUpdateWorkPath -Path "$cfg\Runtime\YUMRAM-update-5.29.4-0123456789ab\YUMRAM.exe")) 'The same name elsewhere in YUMRAM''s folder is not.'
    # The admin-only copy never takes an update from the user's folder.
    $oldRoot=$script:Yum.Root; $prot=Join-Path $cfg 'prot'; New-Item -ItemType Directory $prot | Out-Null; [IO.File]::WriteAllText("$prot\install-root.txt",$cfg)
    try{ $script:Yum.Root=$prot; $pb=@(Get-YumUpdateWorkBases) }finally{ $script:Yum.Root=$oldRoot }
    Assert-That ($pb.Count -eq 1 -and $pb[0] -eq $tmp) 'The admin-only copy only uses its own Temp.'
    # A link in the place of the folder is never used.
    $lt=Join-Path $env:TEMP ('yum-updtmp-link-'+[guid]::NewGuid().ToString('N')); $made+=$lt; New-Item -ItemType Directory $lt,"$cfg\Runtime" | Out-Null
    cmd /c mklink /J "$ownBase" "$lt" | Out-Null
    try{ $lb=@(Get-YumUpdateWorkBases) }finally{ cmd /c rmdir "$ownBase" }
    Assert-That ($lb.Count -eq 1 -and $lb[0] -eq $tmp) 'A link put in the place of the update folder is not used.'

    # Guard: an unsigned YUMRAM.exe in an update folder is flagged unless it is the exact updater YUMRAM checked.
    $wd=Join-Path $env:TEMP ('YUMRAM-update-0.0.1-{0}' -f [guid]::NewGuid().ToString('N').Substring(0,12)); $made+=$wd
    New-Item -ItemType Directory "$wd\staging" | Out-Null; $exe="$wd\staging\YUMRAM.exe"; [IO.File]::WriteAllBytes($exe,[byte[]](1..64))
    $sha=(Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash
    $script:Yum.GuardCache=@{}
    Assert-That ($null -ne (Test-YumGuardFile -Path $exe)) 'An unknown unsigned program in an update folder is still flagged.'
    [IO.File]::WriteAllText((Get-YumTrustedUpdateExePath),(ConvertTo-Json -InputObject @($sha.ToLowerInvariant())))
    $script:Yum.GuardCache=@{}
    Assert-That ($null -eq (Test-YumGuardFile -Path $exe)) 'YUMRAM''s own checked updater is not flagged.'
    $copy="$tmp\yum-not-update-$([guid]::NewGuid().ToString('N')).exe"; Copy-Item $exe $copy; $made+=$copy
    $script:Yum.GuardCache=@{}
    Assert-That ($null -ne (Test-YumGuardFile -Path $copy)) 'The same file anywhere else in Temp is still flagged.'

    # Cleanup: old folders go, a young one and the staged one stay, a link inside is removed without emptying its target.
    $target=Join-Path $env:TEMP ('yum-updtmp-target-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $target | Out-Null; 'keep me' | Set-Content "$target\precious.txt"
    $oldD=Join-Path $env:TEMP ('YUMRAM-update-0.0.2-{0}' -f [guid]::NewGuid().ToString('N').Substring(0,12)); $made+=$oldD
    New-Item -ItemType Directory "$oldD\staging\App" | Out-Null; 'x' | Set-Content "$oldD\staging\App\a.ps1"; Set-ItemProperty "$oldD\staging\App\a.ps1" -Name IsReadOnly -Value $true
    cmd /c mklink /J "$oldD\staging\link" "$target" | Out-Null
    (Get-Item $oldD).LastWriteTime=(Get-Date).AddHours(-3)
    $young=Join-Path $env:TEMP ('YUMRAM-update-99.0.0-{0}' -f [guid]::NewGuid().ToString('N').Substring(0,12)); $made+=$young; New-Item -ItemType Directory $young | Out-Null
    # 5.29.1 (QA): the folder of the version now running was applied already - it goes at once, however new
    $done=Join-Path $env:TEMP ('YUMRAM-update-{0}-{1}' -f [string]$script:Yum.Config.Version,[guid]::NewGuid().ToString('N').Substring(0,12)); $made+=$done; New-Item -ItemType Directory "$done\staging" | Out-Null; 'x' | Set-Content "$done\staging\VERSION"
    # 5.29.3: the same rules in YUMRAM's own update folder; anything else there stays.
    $ownDone="$ownBase\YUMRAM-update-0.0.3-0123456789ab"; $ownYoung="$ownBase\YUMRAM-update-99.0.0-0123456789ab"; $ownOther="$ownBase\something-else"
    foreach($d in $ownDone,$ownYoung,$ownOther){ New-Item -ItemType Directory "$d\staging" | Out-Null; 'x' | Set-Content "$d\staging\VERSION" }
    (Get-Item $wd).LastWriteTime=(Get-Date).AddHours(-3); $script:Yum['UpdateStaged']="$wd\staging"
    [void](Remove-YumOldUpdateFolders)
    Assert-That (-not (Test-Path -LiteralPath $oldD)) 'An old update folder is removed.'
    Assert-That ((Test-Path -LiteralPath "$target\precious.txt")) 'A link inside it is removed as a link - its target keeps its files.'
    Assert-That ((Test-Path -LiteralPath $young) -and (Test-Path -LiteralPath $exe)) 'A new folder for a newer version and the staged update stay.'
    Assert-That (-not (Test-Path -LiteralPath $ownDone) -and (Test-Path -LiteralPath $ownYoung) -and (Test-Path -LiteralPath $ownOther)) 'YUMRAM''s own update folder is cleaned by the same rules, and nothing else in it is touched.'
    Assert-That (-not (Test-Path -LiteralPath $done)) ('The folder of the version now running ({0}) goes at once - it was applied.' -f $script:Yum.Config.Version)
}finally{
    $script:Yum.ConfigDirectory=$old; $script:Yum['UpdateStaged']=$null
    foreach($m in $made){ if(Test-Path -LiteralPath "$m\staging\link"){ cmd /c rmdir "$m\staging\link" 2>$null }; Remove-Item -LiteralPath $m -Recurse -Force -ErrorAction SilentlyContinue }
    foreach($x in $cfg,$target){ if($x){ Remove-Item -LiteralPath $x -Recurse -Force -ErrorAction SilentlyContinue } }
}
# The Guard card: both answers are buttons on it, and it asks the question first (user: "a little confusing").
$sx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Security.xaml')); $sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
Assert-That ($sx.Contains('x:Name="SAct2" Content="{Binding SecondText}"') -and $sp.Contains('-Second:([string]$b.Name -eq ''SAct2'')') -and $sp.Contains('''guardstop''{''It''''s mine - allow it''}; ''quarantine''{''Check with VirusTotal''}')) 'Quarantine and It''s mine are both on the Guard card.'
Assert-That ($sp.Contains('$advice=''Did you start this yourself?')) 'The Guard card asks first, the file path comes after.'
Write-Host 'UpdateTempTest passed.'
