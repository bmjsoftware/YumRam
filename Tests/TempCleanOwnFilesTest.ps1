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
    $own=@('a.webp','a.svg','a.webm','a.wmv','a.ogg','a.aac','page.html','page.htm','book.epub','disc.iso','b.tar','b.gz','b.tgz','sheet.xlsb','note.pages','report.docx','PHOTO.JPG','song.mp3','c.zip','mail.eml','save.sav','world.dat','work.bak','Word.asd','data.json','script.ps1','model.stl','x.neverheardof','.settings','tmp.txt','my.tmp.docx','README','LICENSE','my notes','f_00001a','unpacked\Makefile')
    $junk=@('a.tmp','B.TMP','setup.log','trace.etl','crash.dmp','part.cab','setup.msi','setup.exe','lib.dll','addon.node','sub\deeper\c.tmp')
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
Assert-That ($temp.Effect -match 'Every other type stays' -and $temp.Effect -match 'changed or added in the last 24 hours' -and $temp.Effect -notmatch 'opened in the last') 'The page says what is deleted and what stays.'
foreach($k in 'UserTemp','WindowsTemp','StoreTemp'){ Assert-That ((Get-YumCleanupUndoText -Key $k) -match '^No, removing them is permanent') "Can I undo it, ${k}: says no." }
# The last question (Q-050, Q-054): nothing is promised about own files that isn't true for what is ticked.
$ask={ param([string[]]$Keys) Get-YumCleanupQuestionNote -Keys $Keys }
$n=& $ask 'Browser','Logs'; Assert-That (-not $n.Own -and $n.Text -eq 'Files in use are skipped. Of your browsers only the saved copies of web pages go: cookies and saved passwords stay.') ('Caches only: {0}' -f $n.Text)
$n=& $ask 'Browser','PreviousWindows'; Assert-That ($n.Own -and $n.Text -notmatch 'saved passwords stay' -and $n.Text -match 'browser data') ('With Windows.old no promise about cookies and passwords: {0}' -f $n.Text)
$n=& $ask 'Logs'; Assert-That ($n.Text -eq 'Files in use are skipped.') ('Without the browser entry nothing is said about cookies: {0}' -f $n.Text)
# Every text a person can read about Disk cleanup, in one go: none of the old promises may come back (QA, 22 Dec).
$said=foreach($f in 'UI\Xaml\MainWindow.xaml','UI\Xaml\Uninstaller.xaml','UI\Xaml\DiskCleanup.xaml','UI\DiskCleanupPage.ps1','Core\HealthCheck.ps1','Core\DiskCleanup.ps1'){ foreach($line in [IO.File]::ReadAllLines((Join-Path $repo $f))){ if($line -notmatch '^\s*#'){ foreach($bad in 'Never your files','Safe to clean','rebuild themselves','rebuild by themselves','Your own files only when you tick','own files are never in these','never cookies, saved passwords or browser history','Your call safe','safest leftovers','safe for everyone','never touches your documents','types that could be your own files stay where they are','by itself, quietly','nothing is lost for good'){ if($line -match [regex]::Escape($bad)){ '{0}: {1}' -f $f,$bad } } } } }
Assert-That (-not @($said).Count) ('No old promise is left in the texts: {0}' -f (@($said) -join '; '))
$n=& $ask 'UserTemp'; Assert-That (-not $n.Own -and $n.Text -match 'you put in a Temp folder yourself goes too') ('Temp: {0}' -f $n.Text)
foreach($p in @('PreviousWindows','old Documents'),@('DiskCheck','pieces of your own files'),@('DriverSetup','C:\\AMD'),@('Recycle','everything in it')){ $n=& $ask $p[0]; Assert-That ($n.Own -and $n.Text -match $p[1] -and $n.Text -match 'Deleted for good') ('{0}: {1}' -f $p[0],$n.Text) }
Assert-That ((& $ask 'OldInstallers').Text -match 'so you can put them back' -and (& $ask 'OldInstallers','Recycle').Text -match 'emptied as well') 'Installers: back from the bin, unless it is emptied too.'
$all=& $ask ([string[]]@($cats | ForEach-Object { [string]$_.Key })); Assert-That ($all.Own -and @($all.Text -split "`n" | Where-Object { $_ -match '•' }).Count -eq 5) ('Select all names each of them: {0}' -f $all.Text)
# Every category whose own explanation says it can hold your files is named in the question.
foreach($c in $cats){ if((Get-YumCleanupUndoText -Key ([string]$c.Key)) -match 'your own files|old files it holds' -and [string]$c.Key -notin 'UserTemp','WindowsTemp','StoreTemp' -and (Get-YumCleanupUndoText -Key ([string]$c.Key)) -notmatch 'never in these folders'){ Assert-That ((& $ask ([string]$c.Key)).Own) ('{0} is named in the question.' -f $c.Key) } }
$pg=[IO.File]::ReadAllText((Join-Path $repo 'UI\DiskCleanupPage.ps1'))
Assert-That ($pg -match 'Get-YumCleanupQuestionNote -Keys' -and $pg -notmatch 'Your own files, cookies and passwords are never touched' -and $pg -match 'if\(\$note\.Own\)\{\[System\.Windows\.MessageBoxResult\]::No\}') 'The page asks this way, and starts on No when own files can go.'
'TempCleanOwnFilesTest passed: only program leftovers go; own files, recent files and unpacked files stay.'
