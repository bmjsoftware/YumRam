#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-050): cleaning a Temp folder deletes only what programs leave behind. Files a person may have put or opened there
# stay, whatever their type. Works only in its own folder; the real Temp folder is never cleaned here.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$old=(Get-Date).AddDays(-3); $box=Join-Path $env:TEMP ('yum-tempclean-'+[guid]::NewGuid().ToString('N'))
$add={ param([string]$Rel,$Changed=$old,$Added=$old,$Opened=$old)
    $p=Join-Path $box $Rel; [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($p)); [IO.File]::WriteAllText($p,'0123456789')
    [IO.File]::SetCreationTime($p,$Added); [IO.File]::SetLastWriteTime($p,$Changed); [IO.File]::SetLastAccessTime($p,$Opened) }
$left={ param([string]$Rel) [IO.File]::Exists((Join-Path $box $Rel)) }
$cats=@(Get-YumDiskJunkCategories); $temp=@($cats | Where-Object Key -eq 'UserTemp')[0]
try{
    # Own files: everything Q-050 names, the types that were safe before, and types nobody thought of.
    $own=@('a.webp','a.svg','a.webm','a.wmv','a.ogg','a.aac','page.html','page.htm','book.epub','disc.iso','b.tar','b.gz','b.tgz','sheet.xlsb','note.pages','report.docx','PHOTO.JPG','song.mp3','c.zip','mail.eml','save.sav','world.dat','work.bak','Word.asd','data.json','script.ps1','model.stl','x.neverheardof','.settings','tmp.txt','my.tmp.docx')
    $junk=@('a.tmp','B.TMP','setup.log','trace.etl','crash.dmp','part.cab','setup.msi','setup.exe','lib.dll','addon.node','f_00001a','sub\deeper\c.tmp')
    foreach($f in $own+$junk){ & $add $f }
    & $add 'Temp1_holiday.zip\readme'; & $add '7zO4C1\tool.exe'; & $add 'project\.git\objects\ab12'
    $safe=@('Temp1_holiday.zip\readme','7zO4C1\tool.exe','project\.git\objects\ab12')
    # Recent: changed, added or opened today, each on its own.
    $now=Get-Date; & $add 'changed.tmp' $now; & $add 'added.tmp' $old $now; & $add 'opened.tmp' $old $old $now; $recent=@('changed.tmp','added.tmp','opened.tmp')

    $m=Invoke-YumCategoryWalk -Category $temp -Root $box
    Assert-That ($m.Files -eq $junk.Count -and $m.Deleted -eq 0) ('Measured {0} files, {1} are leftovers.' -f $m.Files,$junk.Count)
    foreach($f in $own+$junk+$safe+$recent){ Assert-That (& $left $f) "Measuring deletes nothing: $f" }
    $w=Invoke-YumCategoryWalk -Category $temp -Root $box -Delete
    foreach($f in $own){ Assert-That (& $left $f) "A file that can be someone's own was deleted: $f" }
    foreach($f in $safe){ Assert-That (& $left $f) "Unpacked from a zip, or a project's history, but deleted: $f" }
    foreach($f in $recent){ Assert-That (& $left $f) "From the last 24 hours, but deleted: $f" }
    foreach($f in $junk){ Assert-That (-not (& $left $f)) "A leftover stayed: $f" }
    Assert-That ($w.Deleted -eq $m.Files -and $w.Freed -eq $m.Bytes) 'The size shown is exactly what was removed.'

    # Store apps: the Temp folder follows the same rules, the web cache is emptied as before.
    $store=@($cats | Where-Object Key -eq 'StoreTemp')[0]
    foreach($f in 'pk\AC\Temp\pic.webp','pk\AC\Temp\x.tmp','pk\AC\INetCache\pic.webp'){ & $add $f }
    [void](Invoke-YumCategoryWalk -Category $store -Root (Join-Path $box 'pk\AC\Temp') -Delete); [void](Invoke-YumCategoryWalk -Category $store -Root (Join-Path $box 'pk\AC\INetCache') -Delete)
    Assert-That ((& $left 'pk\AC\Temp\pic.webp') -and -not (& $left 'pk\AC\Temp\x.tmp') -and -not (& $left 'pk\AC\INetCache\pic.webp')) 'Store app Temp folders keep own files; web caches are emptied.'

    # Old installers: one that was put in Downloads today isn't "downloaded more than 30 days ago", however old it is itself.
    $long=(Get-Date).AddDays(-60); $dl=Join-Path $box 'dl'; & $add 'dl\old.exe' $long $long; & $add 'dl\copied-today.exe' $long (Get-Date)
    $top=@(Get-YumTopLevelFiles -Category ([pscustomobject]@{Roots=@($dl);Patterns=@('*.exe');MinAgeHours=720}))
    Assert-That ($top.Count -eq 1 -and $top[0].Name -eq 'old.exe') 'Only the installer that has been there for 30 days.'
}finally{ Remove-Item -LiteralPath $box -Recurse -Force -ErrorAction SilentlyContinue }

# No type is on both lists, and both real Temp folders use the rules.
foreach($x in $script:YumTempCleanTypes){ Assert-That ($x.Substring(1) -notin $script:YumTempKeepExt) "On both lists: $x" }
foreach($k in 'UserTemp','WindowsTemp'){ $c=@($cats | Where-Object Key -eq $k)[0]; Assert-That ([string]$c.Temp -eq '*' -and $c.MinAgeHours -eq 24) "$k follows the Temp rules." }
Assert-That ($temp.Effect -match 'Every other type stays' -and $temp.Effect -match 'changed, added or opened in the last 24 hours') 'The page says what is deleted and what stays.'
foreach($k in 'UserTemp','WindowsTemp','StoreTemp'){ Assert-That ((Get-YumCleanupUndoText -Key $k) -match '^No, removing them is permanent') "Can I undo it, ${k}: says no." }
'TempCleanOwnFilesTest passed: only program leftovers go; own files, recent files and unpacked files stay.'
