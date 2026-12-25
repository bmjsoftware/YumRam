#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-088): an update that stops half-way (power cut) is noticed at the next start. The copying itself, shared by
# YUMRAM-Setup.exe and YUMRAM.exe (Launcher\SafeZip.cs, ProgramCopy). Works in its own folder; builds and starts nothing.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
if(-not ('YumZip.ProgramCopy' -as [type])){ Add-Type -Path (Join-Path $repo 'Launcher\SafeZip.cs') -ReferencedAssemblies 'System.IO.Compression' }
$t=Join-Path $env:TEMP ('yum-programcopy-'+[guid]::NewGuid().ToString('N')); $a=Join-Path $t 'new'; $b=Join-Path $t 'inst'
New-Item -ItemType Directory -Path "$a\App","$b" -Force | Out-Null
try{
    # The order: the version number is never newer than the files.
    $files=[string[]]@("$a\VERSION","$a\README.md","$a\YUMRAM.exe","$a\App\YUMRAM.ps1","$a\App\VERSION")
    $in=[YumZip.ProgramCopy]::Order($files,$a,$false); $back=[YumZip.ProgramCopy]::Order($files,$a,$true)
    Assert-That ($in.Count -eq 5 -and $in[0] -eq "$a\YUMRAM.exe" -and $in[4] -eq "$a\VERSION") ('A new version: YUMRAM.exe first, VERSION last: {0}' -f ($in -join ', '))
    Assert-That ($back.Count -eq 5 -and $back[3] -eq "$a\VERSION" -and $back[4] -eq "$a\YUMRAM.exe") ('Going back: YUMRAM.exe at the very end: {0}' -f ($back -join ', '))
    Assert-That ([YumZip.ProgramCopy]::Order([string[]]@("$a\README.md"),$a,$false).Count -eq 1) 'Folders without the two files work too.'

    # The mark is there while copying, says "busy" to others, and goes at the end.
    $mark=Join-Path $b ([YumZip.ProgramCopy]::MarkName); $m=[YumZip.ProgramCopy]::Begin($b)
    Assert-That ([IO.File]::Exists($mark)) 'The mark is there before the first file.'
    $busy=$false; try{ $x=New-Object IO.FileStream($mark,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None); $x.Dispose() }catch{ $busy=$true }
    Assert-That $busy 'While files are copied nobody else can take the mark.'
    $second=$false; try{ $x=[YumZip.ProgramCopy]::Begin($b); $x.Dispose() }catch{ $second=$true }
    Assert-That $second 'Two updates at the same time are not possible.'
    [YumZip.ProgramCopy]::End($m); Assert-That (-not [IO.File]::Exists($mark)) 'The mark goes when everything is copied.'
    $m=[YumZip.ProgramCopy]::Begin($b); $m.Dispose(); Assert-That ([IO.File]::Exists($mark)) 'Stopped half-way: the mark stays.'

    # D-065: the updater's note for a YUMRAM that is opened after the updater was ended. The installed version shows 400 characters at most.
    $n=Join-Path $a ([YumZip.ProgramCopy]::NoteName); Assert-That ([YumZip.ProgramCopy]::NoteName -eq 'config-reset-notice.txt') 'It is the file that 5.28.6 and newer show.'
    [YumZip.ProgramCopy]::LeaveNote($a); $x=[IO.File]::ReadAllText($n)
    Assert-That ($x -match "^The last update didn't finish\. You still have the version you had before" -and $x -match "don't press Allow\.$" -and $x.Length -le 400) ('The whole note fits: {0} characters.' -f $x.Length)
    Assert-That ($x -notmatch '(?i)(Windows Security|Defender|antivirus) (has )?(removed|deleted|took|blocked|quarantined)') 'It names no culprit as a fact.'
    $m=[YumZip.ProgramCopy]::Begin($a); Assert-That (-not [IO.File]::Exists($n)) 'Copying begins: the note goes, the mark tells from here.'; [YumZip.ProgramCopy]::End($m)
    [IO.File]::WriteAllText($n,'Your settings file was damaged.'); [YumZip.ProgramCopy]::LeaveNote($a); $m=[YumZip.ProgramCopy]::Begin($a); [YumZip.ProgramCopy]::End($m)
    Assert-That ([IO.File]::ReadAllText($n) -eq 'Your settings file was damaged.') 'Another note is never overwritten and never deleted.'
    [IO.File]::Delete($n); [YumZip.ProgramCopy]::LeaveNote("$a\not there"); [YumZip.ProgramCopy]::TakeNote("$a\not there")   # no error

    # Copying one file; YUMRAM.exe is replaced by renaming, whole or not at all.
    [IO.File]::WriteAllText("$a\YUMRAM.exe",'new'); [IO.File]::WriteAllText("$b\YUMRAM.exe",'old'); [IO.File]::WriteAllText("$a\VERSION",'2')
    [YumZip.ProgramCopy]::Put("$a\VERSION","$b\VERSION",$false); Assert-That ([IO.File]::ReadAllText("$b\VERSION") -eq '2') 'A plain file is copied.'
    [YumZip.ProgramCopy]::Put("$a\YUMRAM.exe","$b\YUMRAM.exe",$true)
    Assert-That ([IO.File]::ReadAllText("$b\YUMRAM.exe") -eq 'new' -and [IO.File]::ReadAllText("$b\YUMRAM.exe.old") -eq 'old' -and -not [IO.File]::Exists("$b\YUMRAM.exe.new")) 'YUMRAM.exe is renamed and replaced.'
    $failed=$false; try{ [YumZip.ProgramCopy]::Put("$a\missing.exe","$b\YUMRAM.exe",$true) }catch{ $failed=$true }
    Assert-That ($failed -and [IO.File]::ReadAllText("$b\YUMRAM.exe") -eq 'new' -and -not [IO.File]::Exists("$b\YUMRAM.exe.new")) 'When the new one cannot be copied, the old one stays.'

    # Both programs use it, and the uninstall takes its files along.
    $ln=[IO.File]::ReadAllText((Join-Path $repo 'Launcher\YumramLauncher.cs')); $sc=[IO.File]::ReadAllText((Join-Path $repo 'Launcher\YumramSetup.cs'))
    foreach($x in @('launcher',$ln),@('setup',$sc)){ Assert-That ($x[1] -match 'ProgramCopy\.Begin\(' -and $x[1] -match 'ProgramCopy\.End\(mark\)' -and $x[1] -match 'ProgramCopy\.Order\(' -and $x[1] -match 'ProgramCopy\.Put\(' -and $x[1] -match 'ProgramCopy\.MarkName') ('The {0} copies this way.' -f $x[0]) }
    Assert-That ($ln.Contains('"'+[YumZip.ProgramCopy]::MarkName+'"') -and $ln.Contains('"YUMRAM.exe.new"')) 'The uninstall removes both files.'
    Write-Host 'ProgramCopyTest passed: order, mark, replacing YUMRAM.exe.'
}finally{ Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction SilentlyContinue }
