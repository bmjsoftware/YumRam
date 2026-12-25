#requires -Version 5.1
# 5.28.7: "Find duplicates" is back as its own window, opened from Disk cleanup's header (it left the page in 5.27.4).
#  1. The window and the button load with the app's theme and are wired; the automatic clean never runs it.
#  2. Safety: folders inside another one are searched once, the same file is never offered as a copy of itself, hard
#     links are one file, Windows.old / setup / launcher / unpacked-program folders are skipped, program files are
#     never ticked for you, game
#     and program folders are skipped on every drive, and a copy edited since the search is never removed.
#  3. The window searches in the background (live progress, Stop), groups copies under one heading each, ticks all but
#     the oldest, moves ticked copies to the Recycle Bin and drops groups left with one file. Tidy-up the same way.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
try{ (Get-Process -Id $PID).PriorityClass='Idle' }catch{}
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
function Wait-YumTestIdle([hashtable]$State,[int]$Seconds=90){
    # Runs the window's timers until its background job is done.
    $sw=[Diagnostics.Stopwatch]::StartNew()
    do{
        $f=New-Object System.Windows.Threading.DispatcherFrame
        $done={ $f.Continue=$false }.GetNewClosure()
        $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(100); $t.Tag=$f
        $t.Add_Tick({param($s,$e) $s.Stop(); $s.Tag.Continue=$false })
        $t.Start(); [System.Windows.Threading.Dispatcher]::PushFrame($f)
        if($sw.Elapsed.TotalSeconds -gt $Seconds){ throw 'The window did not finish in time.' }
    } while($State.Busy)
}
$tmp=Join-Path $env:TEMP ('yum-dw-'+[guid]::NewGuid().ToString('N'))
$t2=Join-Path $env:TEMP ('yum-dw2-'+[guid]::NewGuid().ToString('N'))
# GitHub's temp folder is a short 8.3 name (C:\Users\RUNNER~1\...); the finders give paths back in long form. A shortcut
# reads a folder back in its long form, so both test folders are made long here.
function ConvertTo-LongTestPath([string]$Path){ [void][IO.Directory]::CreateDirectory($Path); $w=New-Object -ComObject WScript.Shell; $l=Join-Path $Path 'probe.lnk'; $s=$w.CreateShortcut($l); $s.TargetPath=$Path; $s.Save(); $r=[string]$w.CreateShortcut($l).TargetPath; [IO.File]::Delete($l); return $r }
$tmp=ConvertTo-LongTestPath $tmp; $t2=ConvertTo-LongTestPath $t2
try{
    New-Item -ItemType Directory "$tmp\a","$tmp\b","$tmp\a\inner","$tmp\SteamLibrary\common","$tmp\tidy\empty\deeper","$tmp\tidy\full" | Out-Null

    # 1. Files load and are wired.
    [xml]$xx=Read-YumXamlText -Path (Join-Path $repoRoot 'UI\Xaml\Duplicates.xaml'); $w=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xx))
    foreach($n in 'Heading','Intro','Scan','Mode','Where','BusyStrip','BusyText','BusyBar','Stop','Summary','Items','Close','Remove','Details'){ Assert-That ($null -ne $w.FindName($n)) "Duplicates.xaml has $n" }
    [xml]$dx=Read-YumXamlText -Path (Join-Path $repoRoot 'UI\Xaml\DiskCleanup.xaml'); $dw=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $dx))
    Assert-That ($null -ne $dw.FindName('Duplicates') -and [string]$dw.FindName('Duplicates').Content -match 'Duplicates') 'Disk cleanup has the Duplicates button.'
    $dp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\DiskCleanupPage.ps1'))
    Assert-That ($dp -match "'Orphans','Duplicates'" -and $dp -match '\$ui\.Duplicates\.Add_Click\(\{param\(\$s,\$e\) try\{ Show-YumDuplicateFinder \}') 'The button opens the window.'
    $auto=[regex]::Match($dp,'(?s)function Invoke-YumDiskAutoCleanIfDue \{.*?\r?\n\}').Value
    Assert-That ($auto.Length -gt 0 -and $auto -notmatch 'Dup') 'The automatic clean never runs the duplicate finder.'

    # 2. Safety.
    $roots=@(Get-YumDistinctRoots -Path @("$tmp\a\inner","$tmp\a",$tmp,"$tmp\a","$tmp\missing",''))
    # The temp folder may come as a short 8.3 name (GitHub: C:\Users\RUNNER~1\...); the roots are in their long form.
    $tmpLong=@(Get-YumDistinctRoots -Path @($tmp))[0]
    Assert-That ($roots.Count -eq 1 -and $roots[0].TrimEnd('\') -ieq ([string]$tmpLong).TrimEnd('\')) ('Nested and repeated folders become one: {0} (expected {1})' -f ($roots -join '; '),$tmpLong)
    Assert-That (@(Get-YumDistinctRoots -Path @("$tmp\a","$tmp\ab")).Count -eq 1) 'A folder that does not exist is dropped.'
    New-Item -ItemType Directory "$tmp\ab" | Out-Null
    Assert-That (@(Get-YumDistinctRoots -Path @("$tmp\a","$tmp\ab")).Count -eq 2) 'A folder whose name only starts the same is not inside the other.'
    $mine=@(Get-YumUserFolders); Assert-That ($mine.Count -ge 1 -and @($mine | Where-Object { -not [IO.Directory]::Exists($_) }).Count -eq 0) 'Your folders exist.'
    $bytes=New-Object byte[] (2MB); (New-Object Random 7).NextBytes($bytes)
    [IO.File]::WriteAllBytes("$tmp\a\inner\only.bin",$bytes)                     # the only one of its kind
    $b2=New-Object byte[] (3MB); (New-Object Random 8).NextBytes($b2)
    [IO.File]::WriteAllBytes("$tmp\a\movie.mp4",$b2); [IO.File]::WriteAllBytes("$tmp\b\movie copy.mp4",$b2); [IO.File]::WriteAllBytes("$tmp\b\movie (2).mp4",$b2)
    [IO.File]::SetCreationTimeUtc("$tmp\a\movie.mp4",[datetime]::UtcNow.AddHours(-3)); [IO.File]::SetCreationTimeUtc("$tmp\b\movie copy.mp4",[datetime]::UtcNow.AddHours(-2)); [IO.File]::SetCreationTimeUtc("$tmp\b\movie (2).mp4",[datetime]::UtcNow.AddHours(-1))
    [IO.File]::WriteAllBytes("$tmp\SteamLibrary\common\game.pak",$bytes)          # same as only.bin, but in a game library
    $g=@(Find-YumDuplicateFiles -Path @($tmp,"$tmp\a","$tmp\a\inner",$tmp))
    Assert-That ($g.Count -eq 1 -and @($g[0].Files).Count -eq 3) ('Overlapping folders: the movie''s 3 copies only, never a file as its own copy or a game file: {0} groups' -f $g.Count)
    Assert-That (@($g[0].Files | ForEach-Object { $_.Path } | Select-Object -Unique).Count -eq 3) 'Every copy is a different file.'
    $rows=@(ConvertTo-YumDuplicateRows -Groups $g)
    Assert-That ($rows[0].GroupName -match '^3 copies of movie\.mp4\s+-\s+3 MB each\s+-\s+6 MB in extra copies$') ('Group heading: {0}' -f $rows[0].GroupName)
    Assert-That (-not $rows[0].Selected -and $rows[1].Selected -and $rows[2].Selected -and $rows[0].Note -match 'Oldest') 'The oldest copy stays unticked.'
    # A copy edited after the search is kept.
    $c=$b2.Clone(); $c[100]=$c[100] -bxor 1; [IO.File]::WriteAllBytes("$tmp\b\movie (2).mp4",$c)
    $rm=Remove-YumDuplicateCopies -Rows $rows -NoRecycleBin
    Assert-That ($rm.Removed -eq 1 -and (Test-Path -LiteralPath "$tmp\b\movie (2).mp4") -and -not (Test-Path -LiteralPath "$tmp\b\movie copy.mp4") -and @($rm.Failed | Where-Object { $_ -match 'changed since the search' }).Count -eq 1) ('A copy changed since the search is kept (removed {0}; {1})' -f $rm.Removed,($rm.Failed -join '; '))
    # Every copy ticked, the first one already gone: the copy that exists stays.
    [IO.File]::WriteAllBytes("$tmp\b\movie copy.mp4",$b2); [IO.File]::WriteAllBytes("$tmp\b\movie (2).mp4",$b2)
    $rows=@(ConvertTo-YumDuplicateRows -Groups @(Find-YumDuplicateFiles -Path $tmp)); foreach($r in $rows){ $r.Selected=$true }
    [IO.File]::Delete([string]$rows[0].Path)
    [void](Remove-YumDuplicateCopies -Rows $rows -NoRecycleBin)
    Assert-That (@($rows | Where-Object { Test-Path -LiteralPath $_.Path }).Count -eq 1) 'With every copy ticked and one already gone, one copy still stays.'

    # 2b. QA (98cea65): what a whole-drive search must leave alone.
    $big=New-Object byte[] (2MB); (New-Object Random 11).NextBytes($big)
    New-Item -ItemType Directory "$t2\Users\me\Documents" | Out-Null
    [IO.File]::WriteAllBytes("$t2\Users\me\Documents\tax.pdf",$big)
    foreach($n in 'Windows.old\Users\me\Documents','$Windows.~BT\x','$SysReset\x','EA Games\x','Ubisoft\x','Battle.net\x','Rockstar Games\x','Amazon Games\x','Games\x','Program Files\App','Program Files (Arm)\App','SteamLibrary\steamapps\common\G','Epic Games\G'){
        New-Item -ItemType Directory (Join-Path $t2 $n) -Force | Out-Null; [IO.File]::WriteAllBytes((Join-Path (Join-Path $t2 $n) 'tax.pdf'),$big)
    }
    [IO.File]::SetCreationTimeUtc("$t2\Windows.old\Users\me\Documents\tax.pdf",[datetime]::UtcNow.AddYears(-1))
    # A program unpacked in Downloads: its parts and copies are left out.
    New-Item -ItemType Directory "$t2\Downloads\Tool\data","$t2\Downloads\Tool\cache\empty" -Force | Out-Null
    [IO.File]::WriteAllBytes("$t2\Downloads\Tool\tool.exe",[byte[]](1..10)); [IO.File]::WriteAllBytes("$t2\Downloads\Tool\a.dll",[byte[]](1..10)); [IO.File]::WriteAllBytes("$t2\Downloads\Tool\b.dll",[byte[]](1..10))
    [IO.File]::WriteAllBytes("$t2\Downloads\Tool\data\tax.pdf",$big)
    $g2=@(Find-YumDuplicateFiles -Path $t2)
    Assert-That ($g2.Count -eq 0) ('Windows.old, setup folders, launchers, game libraries, Program Files on any drive and unpacked programs are skipped: {0}' -f (@($g2 | ForEach-Object { $_.Files | ForEach-Object { $_.Path } }) -join '; '))
    # Program files found outside a program folder are listed but never ticked for you.
    $lib=New-Object byte[] (1MB+5); (New-Object Random 12).NextBytes($lib)
    [IO.File]::WriteAllBytes("$t2\Users\me\Documents\engine.dll",$lib); [IO.File]::WriteAllBytes("$t2\Users\me\engine.dll",$lib)
    [IO.File]::SetCreationTimeUtc("$t2\Users\me\engine.dll",[datetime]::UtcNow.AddDays(-1))
    $pr=@(ConvertTo-YumDuplicateRows -Groups @(Find-YumDuplicateFiles -Path $t2))
    Assert-That ($pr.Count -eq 2 -and @($pr | Where-Object { $_.Selected }).Count -eq 0 -and $pr[1].Note -match 'Program file') ('Program files are not ticked: {0}' -f (@($pr | ForEach-Object { '{0}={1}' -f $_.Name,$_.Selected }) -join ', '))
    Remove-Item -LiteralPath "$t2\Users\me\engine.dll","$t2\Users\me\Documents\engine.dll" -Force
    # Hard links are one file: never a group.
    New-Item -ItemType HardLink -Path "$t2\Users\me\tax link.pdf" -Value "$t2\Users\me\Documents\tax.pdf" | Out-Null
    Assert-That ((Get-YumFileId -Path "$t2\Users\me\tax link.pdf") -eq (Get-YumFileId -Path "$t2\Users\me\Documents\tax.pdf") -and (Get-YumFileId -Path "$t2\Users\me\tax link.pdf") -ne (Get-YumFileId -Path "$tmp\a\inner\only.bin")) 'File IDs match for hard links only.'
    Assert-That (@(Find-YumDuplicateFiles -Path $t2).Count -eq 0) 'A hard link is not offered as a copy (removing it frees nothing).'
    # Tidy-up uses the same list: empty folders in skipped places, launchers or unpacked programs are never offered.
    foreach($n in 'Windows.old\Users\me\Empty','SteamLibrary\steamapps\downloading','Epic Games\Launcher\Logs','XboxGames\G\Empty','Program Files\App\plugins','EA Games\Empty'){ New-Item -ItemType Directory (Join-Path $t2 $n) -Force | Out-Null }
    New-Item -ItemType Directory "$t2\Users\me\Old empty" | Out-Null
    $ef=@(Find-YumEmptyFolders -Path $t2 | ForEach-Object { $_.Path })
    Assert-That ($ef.Count -eq 1 -and $ef[0] -eq "$t2\Users\me\Old empty") ('Tidy-up skips the same places: {0}' -f ($ef -join '; '))

    # #48 retest: a folder you search is never skipped as a program, even with setup.exe and runtime .dll files at the top.
    New-Item -ItemType Directory "$t2\Dl\photos","$t2\Dl\old" -Force | Out-Null
    foreach($n in 'setup.exe','msvcp140.dll','vcruntime140.dll'){ [IO.File]::WriteAllBytes("$t2\Dl\$n",[byte[]](1..10)) }
    $ph=New-Object byte[] (2MB); (New-Object Random 13).NextBytes($ph); [IO.File]::WriteAllBytes("$t2\Dl\photo.jpg",$ph); [IO.File]::WriteAllBytes("$t2\Dl\photos\photo.jpg",$ph)
    Assert-That (@(Find-YumDuplicateFiles -Path "$t2\Dl").Count -eq 1) 'A searched folder with setup.exe and two .dll files at the top is still searched.'
    Assert-That (@(Find-YumEmptyFolders -Path "$t2\Dl" | Where-Object { $_.Path -eq "$t2\Dl\old" }).Count -eq 1) 'Tidy-up searches it too.'
    Remove-Item -LiteralPath "$t2\Dl" -Recurse -Force
    # #48 retest: a copy that has another name (hard link) frees nothing - never ticked, not counted; a group where nothing frees space is not listed.
    New-Item -ItemType Directory "$t2\hl\sub" -Force | Out-Null
    $hb=New-Object byte[] (3MB); (New-Object Random 14).NextBytes($hb)
    [IO.File]::WriteAllBytes("$t2\hl\sub\three.bin",$hb); [IO.File]::SetCreationTimeUtc("$t2\hl\sub\three.bin",[datetime]::UtcNow.AddDays(-2))
    [IO.File]::WriteAllBytes("$t2\hl\one.bin",$hb); [IO.File]::SetCreationTimeUtc("$t2\hl\one.bin",[datetime]::UtcNow.AddDays(-1))
    New-Item -ItemType HardLink -Path "$t2\hl\two.bin" -Value "$t2\hl\one.bin" | Out-Null
    Assert-That ((Get-YumFileLinkCount -Path "$t2\hl\one.bin") -eq 2 -and (Get-YumFileLinkCount -Path "$t2\hl\sub\three.bin") -eq 1) 'Link counts are read.'
    Assert-That (@(Find-YumDuplicateFiles -Path "$t2\hl").Count -eq 0) 'Only a hard-linked copy: nothing would be freed, so no group.'
    [IO.File]::WriteAllBytes("$t2\hl\four.bin",$hb)
    $hg=@(Find-YumDuplicateFiles -Path "$t2\hl"); $hr=@(ConvertTo-YumDuplicateRows -Groups $hg)
    $one=@($hr | Where-Object { $_.Name -eq 'one.bin' }); $four=@($hr | Where-Object { $_.Name -eq 'four.bin' })
    Assert-That ($hg.Count -eq 1 -and $hg[0].Wasted -eq 3MB -and $one.Count -eq 1 -and -not $one[0].Selected -and $one[0].Note -match 'another name' -and $four[0].Selected -and $hr[0].GroupName -match '3 MB in extra copies$') ('Hard-linked copy not ticked or counted: {0}; {1}' -f $hr[0].GroupName,(@($hr | ForEach-Object { '{0}={1}' -f $_.Name,$_.Selected }) -join ', '))
    Remove-Item -LiteralPath "$t2\hl" -Recurse -Force
    # 3. The window.
    [IO.File]::WriteAllBytes("$tmp\a\movie.mp4",$b2); [IO.File]::WriteAllBytes("$tmp\b\movie copy.mp4",$b2); [IO.File]::WriteAllBytes("$tmp\b\movie (2).mp4",$b2)
    [IO.File]::SetCreationTimeUtc("$tmp\a\movie.mp4",[datetime]::UtcNow.AddHours(-3))
    $st=Show-YumDuplicatesWindow -NoShow
    $choices=@($st.Ui.Where.Items | ForEach-Object { $_.Tag })
    Assert-That ($choices[0].Kind -eq 'Mine' -and $choices[-1].Kind -eq 'Pick' -and $st.Ui.Where.SelectedIndex -eq 0 -and @($choices | Where-Object { $_.Kind -eq 'Drive' }).Count -ge 1 -and [string]$st.Ui.Where.Items[0].Content -like 'Your folders (*') 'Where: your folders first (chosen), then each drive, then Choose a folder.'
    Assert-That ([string]$st.Ui.Mode.SelectedItem.Tag -eq 'Dup' -and -not $st.Ui.Remove.IsEnabled) 'Starts on duplicate files, nothing to remove yet.'
    $it=New-Object System.Windows.Controls.ComboBoxItem; $it.Content=$tmp; $it.Tag=[pscustomobject]@{Label=$tmp;Paths=@($tmp);Kind='Folder'}; $st.Ui.Where.Items.Insert(1,$it); $st.Ui.Where.SelectedIndex=1
    Start-YumDupScan -State $st
    Assert-That ($st.Busy -and $st.Ui.BusyStrip.Visibility -eq 'Visible' -and -not $st.Ui.Scan.IsEnabled -and -not $st.Ui.Where.IsEnabled) 'While searching: progress shows and the choices are locked.'
    Wait-YumTestIdle -State $st
    Assert-That ($st.Ui.BusyStrip.Visibility -eq 'Collapsed' -and $st.Ui.Scan.IsEnabled) 'Progress hides when done.'
    Assert-That (@($st.Rows).Count -eq 3 -and $st.Ui.Summary.Text -match '^1 file has copies - the extra copies use 6 MB') ('Found: {0} rows; {1}' -f @($st.Rows).Count,$st.Ui.Summary.Text)
    $gv=[System.Windows.Data.CollectionViewSource]::GetDefaultView($st.Ui.Items.ItemsSource)
    Assert-That ($gv.Groups.Count -eq 1) 'One heading per file.'
    Assert-That ($st.Ui.Remove.IsEnabled -and [string]$st.Ui.Remove.Content -eq 'Move 2 ticked to the Recycle Bin (6 MB)') ('Remove button: {0}' -f $st.Ui.Remove.Content)
    foreach($r in $st.Rows){ if($r.Name -eq 'movie (2).mp4'){ $r.Selected=$false } }; Update-YumDupSummary -State $st
    Assert-That ([string]$st.Ui.Remove.Content -eq 'Move 1 ticked to the Recycle Bin (3 MB)') 'Unticking updates the button.'
    Start-YumDupRemoval -State $st   # hidden window: no question
    Wait-YumTestIdle -State $st
    Assert-That (-not (Test-Path -LiteralPath "$tmp\b\movie copy.mp4") -and (Test-Path -LiteralPath "$tmp\a\movie.mp4") -and (Test-Path -LiteralPath "$tmp\b\movie (2).mp4")) 'Only the ticked copy was moved.'
    Assert-That ($st.Ui.Summary.Text -ceq 'Moved 1 to the Recycle Bin. They still take up space until you empty it.' -and $st.Ui.Summary.Text -notmatch 'freed' -and $st.RemovedCount -eq 1) ('After moving: {0}' -f $st.Ui.Summary.Text)
    Assert-That (@($st.Rows).Count -eq 2 -and $st.Rows[0].GroupName -match '^2 copies of movie\.mp4') 'The heading counts what is left.'
    Initialize-YumRecycleType; Assert-That ([YumRecycle]::InBin("$tmp\b\movie copy.mp4",[datetime]::UtcNow.AddMinutes(-10))) 'The copy is in the Recycle Bin.'
    $st.Rows[1].Selected=$true; Start-YumDupRemoval -State $st; Wait-YumTestIdle -State $st
    Assert-That (@($st.Rows).Count -eq 0 -and (Test-Path -LiteralPath "$tmp\a\movie.mp4")) 'A group with one file left leaves the list; the file stays.'
    # Stop: the search ends and says so.
    Start-YumDupScan -State $st; $st.Shared.Cancel=$true; Wait-YumTestIdle -State $st
    Assert-That ($st.Stopped -and $st.Ui.Summary.Text -match '^Stopped') 'Stop ends the search and says so.'
    # Tidy-up.
    $st.Ui.Mode.SelectedIndex=1
    Assert-That (@($st.Rows).Count -eq 0 -and $st.Ui.Intro.Text -match 'empty') 'Switching to tidy-up clears the list.'
    [IO.File]::WriteAllText("$tmp\tidy\full\keep.txt",'x')
    Start-YumDupScan -State $st; Wait-YumTestIdle -State $st
    $empty=@($st.Rows | Where-Object { $_.Kind -eq 'Empty folder' })
    Assert-That (@($empty | Where-Object { $_.Path -eq "$tmp\tidy\empty" }).Count -eq 1 -and @($empty | Where-Object { $_.Path -like "$tmp\tidy\full*" }).Count -eq 0 -and @($empty | Where-Object { -not $_.Selected }).Count -eq 0) ('Empty folders found and ticked: {0}' -f (@($empty | ForEach-Object { $_.Path }) -join '; '))
    foreach($r in $st.Rows){ $r.Selected=($r.Path -eq "$tmp\tidy\empty") }
    Start-YumDupRemoval -State $st; Wait-YumTestIdle -State $st
    Assert-That (-not (Test-Path -LiteralPath "$tmp\tidy\empty") -and (Test-Path -LiteralPath "$tmp\tidy\full\keep.txt") -and @($st.Rows | Where-Object { $_.Path -eq "$tmp\tidy\empty" }).Count -eq 0) 'The ticked empty folder went to the Recycle Bin; the rest stays.'
    'DuplicatesWindowTest passed.'
} finally {
    try{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }catch{}
    try{ Remove-Item -LiteralPath $t2 -Recurse -Force -ErrorAction SilentlyContinue }catch{}
    try{ Initialize-YumRecycleType; [void][YumRecycle]::PurgeFrom($tmp) }catch{}
}
