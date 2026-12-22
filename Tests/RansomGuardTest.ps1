#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.27.9: ransomware guard - decoys are placed hidden and intact, one guard per user, deleting a decoy is no alarm (it comes
# back), a program that locks a decoy is found and paused, a burst of renames to one new extension raises the alarm,
# Office-style saves do not, YUMRAM and Windows' core processes are never paused. Runs in a temp folder only.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
function Wait-YumIncident($g,[int]$Seconds=10){ $inc=$null; $end=(Get-Date).AddSeconds($Seconds); while((Get-Date) -lt $end){ if($g.Incidents.TryDequeue([ref]$inc)){ return $inc }; Start-Sleep -Milliseconds 100 }; return $null }
$root=Join-Path ([IO.Path]::GetTempPath()) ('yum-rg-'+[guid]::NewGuid().ToString('N')); [void][IO.Directory]::CreateDirectory($root)
$cfgDir=$root+'-settings'; [void][IO.Directory]::CreateDirectory($cfgDir); $script:Yum.ConfigDirectory=$cfgDir   # the pause file never lands in real settings
$child=$null; $g=$null; $g2=$null
try{
    Initialize-YumRansomGuardType
    $mx='Local\YUMRAM-RansomGuard-Test-'+$PID
    $g=New-Object YumScan.RansomGuard
    Assert-That ($g.Start([string[]]@($root),$mx)) 'The guard starts.'
    Assert-That ($g.Decoys.Count -eq 3) 'Three decoys are placed.'
    foreach($d in $g.Decoys){ Assert-That ([YumScan.RansomGuard]::IsIntact($d)) "Decoy intact: $d"; Assert-That (([IO.File]::GetAttributes($d) -band ([IO.FileAttributes]::Hidden -bor [IO.FileAttributes]::System)) -eq ([IO.FileAttributes]::Hidden -bor [IO.FileAttributes]::System)) 'Decoys are hidden and marked as system files (out of sight even with hidden files shown).'; Assert-That ((Get-Item -LiteralPath $d -Force).Length -ge 65536) 'Decoys are not tiny (ransomware skips tiny files).' }
    $g2=New-Object YumScan.RansomGuard
    Assert-That (-not $g2.Start([string[]]@($root),$mx)) 'A second copy of YUMRAM does not guard the same folders twice.'
    $g2.Dispose(); $g2=$null

    # Deleting a decoy: no alarm, it comes back.
    $d0=$g.Decoys[0]; [IO.File]::SetAttributes($d0,'Normal'); [IO.File]::Delete($d0)
    Assert-That ($null -eq (Wait-YumIncident $g 5)) 'Deleting a decoy is not an alarm.'
    Assert-That ([YumScan.RansomGuard]::IsIntact($d0)) 'A deleted decoy comes back.'

    # Office-style save (document renamed to .tmp and back) and a few renames: no alarm.
    $doc=Join-Path $root 'letter.docx'; [IO.File]::WriteAllText($doc,'x'); Rename-Item -LiteralPath $doc -NewName 'letter.tmp'; Rename-Item -LiteralPath (Join-Path $root 'letter.tmp') -NewName 'letter.docx'
    1..5 | ForEach-Object { $f=Join-Path $root "few$_.txt"; [IO.File]::WriteAllText($f,'x'); Rename-Item -LiteralPath $f -NewName "few$_.md" }
    Assert-That ($null -eq (Wait-YumIncident $g 3)) 'Saving a document and renaming a few files is not an alarm.'

    # A "ransomware" child process locks a decoy: it is found and paused.
    $d1=$g.Decoys[1]
    $code='$fs=[IO.File]::Open(''DECOYPATH'',''Open'',''ReadWrite'',''ReadWrite''); $b=New-Object byte[] 4096; (New-Object Random).NextBytes($b); for($i=0;$i -lt 600;$i++){ $fs.Position=0; $fs.Write($b,0,$b.Length); $fs.Flush(); Start-Sleep -Milliseconds 20 }'.Replace('DECOYPATH',$d1)
    $child=Start-Process powershell.exe -ArgumentList '-NoProfile','-Command',$code -WindowStyle Hidden -PassThru
    $inc=Wait-YumIncident $g 15
    Assert-That ($null -ne $inc) 'Locking a decoy raises the alarm.'
    Assert-That ($inc.Pid -eq $child.Id) ("The program locking it is found (got {0} {1}, {2})." -f $inc.Pid,$inc.Name,$inc.How)
    Assert-That ($inc.Paused) 'It is paused at once.'
    Assert-That ($inc.Reason -match 'decoy') 'The reason says what it did.'
    $t=Get-YumRansomIncidentText -Incident $inc; Assert-That ($t -match 'paused' -and $t -match 'quarantine') 'The question explains it and offers quarantine.'
    $r=Invoke-YumRansomIncidentAction -Incident $inc -Action Resume; Assert-That ($r.Success) 'Let it carry on resumes it.'
    $r=Invoke-YumRansomIncidentAction -Incident $inc -Action End; Assert-That ($r.Success -and $r.Message -match 'ended') 'End stops it.'
    Assert-That ($r.Message -notmatch 'quarantine') 'A Windows program (powershell.exe) is ended, never quarantined.'
    Start-Sleep -Milliseconds 500; Assert-That ($child.HasExited) 'The program is gone.'
    $child=$null
    Start-Sleep -Seconds 3; foreach($d in $g.Decoys){ Assert-That ([YumScan.RansomGuard]::IsIntact($d)) 'Decoys are put back after an alarm.' }
    $g.Dispose(); $g=$null

    # A burst of renames to one new extension (decoys untouched): alarm.
    $sub=Join-Path $root 'photos'; [void][IO.Directory]::CreateDirectory($sub)
    $g=New-Object YumScan.RansomGuard; $g.MinWrites=[int]::MaxValue   # nothing on this PC gets paused by the test
    Assert-That ($g.Start([string[]]@($root),$mx)) 'The guard starts again.'
    1..14 | ForEach-Object { $f=Join-Path $sub "img$_.jpg"; [IO.File]::WriteAllText($f,'x'); Rename-Item -LiteralPath $f -NewName "img$_.jpg.crypted" }
    $inc=Wait-YumIncident $g 5
    Assert-That ($null -ne $inc -and $inc.Reason -match 'renamed 1[0-9] of your files' -and $inc.Reason -match '\.crypted') 'Many files renamed to one new extension raise the alarm.'
    Assert-That (-not $inc.Pid -and -not $inc.Paused) 'Nobody is paused when no program stands out.'
    Assert-That ((Get-YumRansomIncidentText -Incident $inc) -match 'Full scan') 'Without a program it says what to do.'

    Assert-That (-not $g.Eligible($PID)) 'YUMRAM itself is never paused.'
    $ex=@(Get-Process explorer -ErrorAction SilentlyContinue | Select-Object -First 1); if($ex.Count){ Assert-That (-not $g.Eligible($ex[0].Id)) 'Explorer is never paused.' }
    $g.Dispose(); $g=$null
    Assert-That ([YumScan.RansomGuard]::RemoveDecoys([string[]]@($root)) -eq 3) 'Turning it off removes the decoys.'
}finally{
    if($child -and -not $child.HasExited){ try{ [void][YumScan.RansomGuard]::Resume($child.Id) }catch{}; try{ $child.Kill() }catch{} }
    if($g){ $g.Dispose() }; if($g2){ $g2.Dispose() }
    Start-Sleep -Milliseconds 300; try{ Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction Stop }catch{}
    try{ Remove-Item -LiteralPath $cfgDir -Recurse -Force -ErrorAction Stop }catch{}
}
# Wiring: on by default, a switch on the Security page, a status row, the window timer, and the uninstaller removes decoys.
Assert-That (Test-YumRansomGuardOn) 'On by default.'
$x=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Security.xaml')); Assert-That ($x -match 'x:Name="RansomGuardBox"') 'Security page has the switch.'
$m=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1')); Assert-That ($m -match 'Invoke-YumRansomGuardWatch') 'The window timer runs the guard.'
$l=[IO.File]::ReadAllText((Join-Path $repoRoot 'Launcher\YumramLauncher.cs')); foreach($n in [YumScan.RansomGuard]::DecoyNames){ Assert-That ($l.Contains($n)) "The uninstaller removes $n." }
$s=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Security.ps1')); Assert-That ($s -match "'Ransomware guard'") 'The Security list shows the guard.'
# 5.28.4 (GitHub #11): on but not running is never shown as on - starting, another window, or the reason it failed.
Assert-That ((Get-YumRansomGuardOffText -Problem $null -Started (Get-Date)) -match 'starting') 'Just switched on: starting.'
Assert-That ((Get-YumRansomGuardOffText -Problem 'another' -Started (Get-Date).AddMinutes(-5) -Elsewhere $true) -match 'other YUMRAM window') 'Another copy guards.'
Assert-That ((Get-YumRansomGuardOffText -Problem 'Access is denied.' -Started (Get-Date).AddMinutes(-5)) -match 'NOT running \(Access is denied\) - YUMRAM tries again') 'A failed start says why and that it retries.'
$sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1')); Assert-That ($sp.Contains('$rg=Get-YumRansomGuardLineText') -and $sp -match '(?s)function Get-YumRansomGuardLineText \{.{0,400}return \(Get-YumRansomGuardOffText\)') 'The Security page shows it (5.29.3: ProtectionStateTest looks at the real page).'
Write-Host 'RansomGuardTest passed (decoys, one guard per user, locker found and paused, rename burst, safe processes, not-running state).'
