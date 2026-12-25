#requires -Version 5.1
# 5.28.4 (GitHub #21): "Also remove the safe leftovers" when uninstalling, and the leftover scan in Disk cleanup.
#  1. Only leftovers clearly the program's and holding nothing personal are removed automatically.
#  2. Every leftover is checked again right before removal: a link, a protected folder, a folder an installed or
#     running program uses now - skipped and reported as not removed (never counted as removed).
#  3. The page wiring: tick box in the uninstall question, removal only once Windows no longer lists the program,
#     one home for the leftover scan (Disk cleanup), never part of the automatic clean.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
function Note([string]$Text){ Write-Host ('  '+$Text) }

$box=Join-Path $env:TEMP ('yum-lc-'+[guid]::NewGuid().ToString('N'))
$savedPF=$env:ProgramFiles
try{
    # A pretend Program Files, so the rules can be tested without touching the real one.
    $pf=Join-Path $box 'PF'; New-Item -ItemType Directory -Path $pf -Force | Out-Null
    $env:ProgramFiles=$pf
    $mk={ param([string]$Dir,[string[]]$Files) New-Item -ItemType Directory -Path $Dir -Force | Out-Null; foreach($f in @($Files)){ $p=Join-Path $Dir $f; New-Item -ItemType Directory -Path (Split-Path -Parent $p) -Force | Out-Null; [IO.File]::WriteAllText($p,'x') } }
    & $mk (Join-Path $pf 'Plain App') @('readme.txt','lib\old.dll')
    & $mk (Join-Path $pf 'Game With Saves') @('saves\slot1.dat')
    & $mk (Join-Path $pf 'Doc App') @('notes.docx')
    & $mk (Join-Path $pf 'Pics App') @('shot.jpg')
    & $mk (Join-Path $env:APPDATA ('yum-lc-test-'+[IO.Path]::GetFileName($box))) @('s.json')
    $appdata=Join-Path $env:APPDATA ('yum-lc-test-'+[IO.Path]::GetFileName($box))
    $row={ param([string]$Type,[string]$Path,[bool]$Ticked,[string]$Display='') [pscustomobject]@{Type=$Type;Path=$Path;Display=$(if($Display){$Display}else{$Path});SizeMB=0;Ticked=$Ticked;Note='test'} }
    $rows=@(
        (& $row 'Folder' (Join-Path $pf 'Plain App') $true),
        (& $row 'Folder' (Join-Path $pf 'Game With Saves') $true),
        (& $row 'Folder' (Join-Path $pf 'Doc App') $true),
        (& $row 'Folder' (Join-Path $pf 'Pics App') $true),
        (& $row 'Folder' $appdata $false),
        (& $row 'Folder' $appdata.Replace('yum-lc-test-','yum-lc-ticked-') $true),
        (& $row 'Shortcut' (Join-Path $box 'App.lnk') $true),
        (& $row 'Shortcut' (Join-Path $box 'appmanifest_1.acf') $true),
        (& $row 'Registry' 'HKCU\SOFTWARE\Zzq Test' $true),
        (& $row 'Registry' 'HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Zzq' $true 'HKCU\...\Zzq  (its entry in the installed-programs list)'),
        (& $row 'Registry' 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Zzq2' $false 'HKLM\...\Zzq2  (its entry in the installed-programs list)'),
        ([pscustomobject]@{Type='Task';Path='\Zzq';Display='Scheduled task: Zzq';SizeMB=0;Ticked=$true;Note='t';TaskPath='\';TaskName='Zzq'}),
        ([pscustomobject]@{Type='Startup';Path='HKCU\Run\Zzq';Display='Starts with Windows: Zzq';SizeMB=0;Ticked=$true;Note='t';Key='HKCU\Run';Value='Zzq'})
    )
    Set-YumLeftoverAutoFlags -Rows $rows
    $auto=@{}; foreach($r in $rows){ $auto[[string]$r.Path]=[bool]$r.Auto }
    Assert-That ($auto[(Join-Path $pf 'Plain App')]) 'A program folder in Program Files with only program files is removed automatically.'
    $gs=$rows[1]; Assert-That (-not $gs.Auto -and -not $gs.Ticked -and $gs.Note -match 'saves, mods or documents') 'A program folder with a Saves folder is never automatic and not even ticked.'
    $da=$rows[2]; Assert-That (-not $da.Auto -and -not $da.Ticked) 'A program folder with a document is never automatic and not ticked.'
    $pa=$rows[3]; Assert-That (-not $pa.Auto -and $pa.Ticked) 'A program folder with pictures is not automatic (stays ticked for review).'
    Assert-That (-not $rows[4].Auto -and -not $rows[5].Auto) 'Settings folders in AppData are never automatic, ticked or not.'
    Assert-That ($rows[6].Auto -and -not $rows[7].Auto) 'Shortcuts (.lnk) are automatic; other files are not.'
    Assert-That (-not $rows[8].Auto) 'Registry settings are never automatic.'
    Assert-That ($rows[9].Auto -and -not $rows[10].Auto) 'Its ticked entry in the installed-programs list is automatic; an unticked one is not.'
    Assert-That ($rows[11].Auto -and $rows[12].Auto) 'Its scheduled tasks and start-with-Windows entries are automatic.'
    Note 'Automatic choice: OK'

    # 2. Checked again right before removal.
    $forb=@(Get-YumLeftoverForbiddenFolders)
    $plain=[pscustomobject]@{Type='Folder';Path=(Join-Path $pf 'Plain App')}
    Assert-That ((Get-YumLeftoverRecheckProblem -Item $plain -Forbidden $forb) -eq '') 'An unchanged leftover passes the check.'
    Assert-That ((Get-YumLeftoverRecheckProblem -Item $plain -Used @((Join-Path $pf 'Plain App\app.exe').ToLowerInvariant()) -Forbidden $forb) -match 'installed program') 'A folder an installed program uses now is skipped.'
    # 8.3 short names (C:\Users\RUNNER~1 on GitHub's machines): the same folder in either spelling is recognised.
    $pfShort=''; try{ $pfShort=(New-Object -ComObject Scripting.FileSystemObject).GetFolder($env:ProgramFiles).ShortPath }catch{}
    if($pfShort -and $pfShort -ne $env:ProgramFiles){ $gone=Get-YumLongPath (Join-Path $pfShort 'Gone App\x.exe'); Assert-That ($gone -notmatch '~' -and $gone -eq (Join-Path (Get-YumLongPath $env:ProgramFiles) 'Gone App\x.exe')) ('Short names become long, also for paths that are gone: '+$pfShort) }
    try{ $short=(New-Object -ComObject Scripting.FileSystemObject).GetFolder((Join-Path $pf 'Plain App')).ShortPath }catch{ $short='' }
    if($short -and $short -ne (Join-Path $pf 'Plain App')){ Assert-That ((Get-YumLeftoverRecheckProblem -Item $plain -Used @((Join-Path $short 'app.exe')) -Forbidden $forb) -match 'installed program') ('Short-name spelling of a used folder: '+$short) }
    Assert-That ((Get-YumLeftoverRecheckProblem -Item $plain -Running @((Join-Path $pf 'Plain App\run.exe').ToLowerInvariant()) -Forbidden $forb) -match 'running') 'A folder a program runs from now is skipped.'
    Assert-That ((Get-YumLeftoverRecheckProblem -Item ([pscustomobject]@{Type='Folder';Path=$env:USERPROFILE}) -Forbidden $forb) -match 'protected') 'A protected folder is skipped.'
    Assert-That ((Get-YumLeftoverRecheckProblem -Item ([pscustomobject]@{Type='Folder';Path=(Join-Path $box 'gone')}) -Forbidden $forb) -eq '') 'A folder that is already gone is not an error.'
    # A folder that became a link (junction) since the scan: skipped, the place it points to is untouched.
    $target=Join-Path $box 'Precious'; & $mk $target @('keep.txt')
    $link=Join-Path $pf 'Linked App'
    $null=& cmd.exe /d /c mklink /J "$link" "$target"
    Assert-That (Test-Path -LiteralPath $link) 'Test junction made.'
    $li=[pscustomobject]@{Type='Folder';Path=$link}
    Assert-That ((Get-YumLeftoverRecheckProblem -Item $li -Forbidden $forb) -match 'link') 'A folder that became a link is skipped.'
    $script:Yum.ConfigDirectory=$box
    $done=@(Remove-YumProgramLeftovers -Program ([pscustomobject]@{Name='Zzq Test';Version='';Publisher='';RegistryPath='';}) -Items @($li,$plain,([pscustomobject]@{Type='Folder';Path=(Join-Path $pf 'Doc App')})) -OtherPrograms @([pscustomobject]@{Name='Other';RegistryPath='HKLM\Other';InstallLocation=(Join-Path $pf 'Doc App');DisplayIcon='';UninstallString=''}))
    $byPath=@{}; foreach($d in $done){ $byPath[[string]$d.Path]=$d }
    Assert-That (-not $byPath[$link].Removed -and $byPath[$link].Result -match 'link' -and [IO.File]::Exists((Join-Path $target 'keep.txt'))) 'The link is not removed and the folder it points to is untouched.'
    Assert-That ($byPath[(Join-Path $pf 'Plain App')].Removed -and -not (Test-Path -LiteralPath (Join-Path $pf 'Plain App'))) ('The safe folder is removed: '+$byPath[(Join-Path $pf 'Plain App')].Result)
    Assert-That (-not $byPath[(Join-Path $pf 'Doc App')].Removed -and $byPath[(Join-Path $pf 'Doc App')].Result -match 'installed program' -and (Test-Path -LiteralPath (Join-Path $pf 'Doc App'))) 'A folder another installed program now uses is reported as not removed.'
    Note 'Check before removal: OK'
}finally{
    $env:ProgramFiles=$savedPF
    try{ $l=Join-Path $box 'PF\Linked App'; if(Test-Path -LiteralPath $l){ [IO.Directory]::Delete($l) } }catch{}
    Remove-Item -LiteralPath $box -Recurse -Force -ErrorAction SilentlyContinue
    # QA: empty this test's own items from the user's Recycle Bin (its folders are uniquely named).
    try{ Initialize-YumRecycleType; [void][YumRecycle]::PurgeFrom($box); [void][YumRecycle]::PurgeFrom((Join-Path $env:APPDATA ('yum-lc-test-'+[IO.Path]::GetFileName($box)))) }catch{}
    Get-ChildItem -LiteralPath $env:APPDATA -Directory -Filter 'yum-lc-test-*' -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
}

# 3. Wiring.
$pg=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\UninstallerPage.ps1'))
$ux=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Uninstaller.xaml'))
$dp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\DiskCleanupPage.ps1'))
$dx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\DiskCleanup.xaml'))
Assert-That ($pg -match 'Show-YumConfirmOption' -and $pg -match 'Also remove the safe leftovers' -and $pg -match '\$State\.AutoLeftovers=\[bool\]\$ans\.Checked') 'The uninstall question has the tick box.'
Assert-That ($pg -match "Auto=\[bool\]\`$State\['AutoLeftovers'\]" -and $pg -match "-Auto:\(\[bool\]\`$c\['Auto'\]\)") 'The choice is carried to the moment Windows no longer lists the program.'
Assert-That ($pg -match 'if\(\$A -and -not \(Test-YumProgramStillInstalled -Program \$P\)\)') 'Nothing is removed automatically while the program is still installed.'
Assert-That ($pg -notmatch 'FindOrphans|Start-YumOrphanSearch' -and $ux -notmatch 'FindOrphans') 'The Uninstaller page no longer has its own leftover scan.'
Assert-That ($dx -match 'x:Name="Orphans"' -and $dp -match 'function Show-YumOrphanLeftovers' -and $dp -match 'GridViewColumnHeader') 'Disk cleanup has the leftover scan, sortable.'
$auto=[regex]::Match($dp,'(?s)function Invoke-YumDiskAutoCleanIfDue \{.*?\r?\n\}').Value
Assert-That ($auto.Length -gt 0 -and $auto -notmatch 'Orphan|ProgramLeftovers') 'The automatic clean never runs the leftover scan.'
foreach($x in 'Leftovers.xaml','ConfirmOption.xaml','DiskCleanup.xaml','Uninstaller.xaml'){ [void][xml][IO.File]::ReadAllText((Join-Path $repoRoot ('UI\Xaml\'+$x))) }
# The windows load with the app's theme and have every name the code uses.
$need=@{'Leftovers.xaml'=@('Heading','Intro','Scan','BusyStrip','BusyText','BusyBar','Summary','Items','Close','OpenBackups','Remove','Details');'ConfirmOption.xaml'=@('Icon','Heading','Message','Option','OptionText','OptionNote','Ok','Cancel');'DiskCleanup.xaml'=@('Orphans','Shred')}
foreach($k in $need.Keys){
    [xml]$xx=Read-YumXamlText -Path (Join-Path $repoRoot ('UI\Xaml\'+$k)); $w=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xx))
    foreach($n in $need[$k]){ Assert-That ($null -ne $w.FindName($n)) "$k has $n" }
}
# 5.28.4 (tester: "I thought it was part of the app description"): after an uninstall the leftovers open in their own
# window (the same one as Disk cleanup's), grouped Safe to remove / Check first, and only when there is something to decide.
$mkRow={ param($p,$tick,$mb,$auto=$tick) [pscustomobject]@{Path=$p;Type='Folder';Ticked=$tick;Auto=$auto;SizeMB=$mb;Note='test';Files=0} }
$wr=@((& $mkRow 'C:\Test\Gone App' $true 41),(& $mkRow 'C:\Users\x\AppData\Roaming\Gone App' $false 2),(& $mkRow 'C:\Test\Gone App 2' $true 0))
$ws=Show-YumLeftoverWindow -Program ([pscustomobject]@{Name='Gone App';Version='';Publisher=''}) -Rows $wr -Summary 'Summary here.' -NoShow
Assert-That ($ws.Ui.Heading.Text -eq 'What Gone App left behind' -and $ws.Ui.Scan.Visibility -eq 'Collapsed' -and $ws.Ui.Summary.Text -eq 'Summary here.' -and $ws.RemovedCount -eq 0) 'After an uninstall: its own window, named after the program, no scan button.'
$gv=[System.Windows.Data.CollectionViewSource]::GetDefaultView($ws.Ui.Items.ItemsSource)
Assert-That ($gv.Groups.Count -eq 2 -and [string]$gv.Groups[0].Name -like 'SAFE TO REMOVE*(2 items, 41.0 MB)' -and [string]$gv.Groups[1].Name -like 'CHECK FIRST*(1 item, 2.0 MB)') 'Two labelled groups with counts and sizes, safe first.'
$wr[0].Ticked=$false; Set-YumOrphanRows -State $ws -Rows @($ws.Rows)
Assert-That (@($ws.Rows | Where-Object { [bool]$_.Safe }).Count -eq 2) 'Unticking does not move a row to the other group.'
# 5.28.5: ticked but not clearly safe (registry settings, ProgramData) goes under Check first, where removing asks first.
$mix=Show-YumLeftoverWindow -Program ([pscustomobject]@{Name='Gone App';Version='';Publisher=''}) -Rows @((& $mkRow 'C:\Test\Gone App' $true 41),(& $mkRow 'C:\ProgramData\Gone App' $true 3 $false)) -Summary 'Mixed.' -NoShow
$pd=@($mix.Rows | Where-Object { $_.Path -eq 'C:\ProgramData\Gone App' }) | Select-Object -First 1
Assert-That ($null -ne $pd -and -not [bool]$pd.Safe -and [bool]$pd.Ticked) 'A ticked leftover that is not clearly safe is listed under Check first (still ticked).'
# 5.28.5: one empty group (only an AppData folder left) or nothing ticked threw under strict mode (Measure-Object .Sum).
$one=Show-YumLeftoverWindow -Program ([pscustomobject]@{Name='Gone App';Version='';Publisher=''}) -Rows @((& $mkRow 'C:\Users\x\AppData\Roaming\Gone App' $false 2)) -Summary 'Only one.' -NoShow
Assert-That (@($one.Rows).Count -eq 1) 'A window with one empty group opens.'
foreach($r in $one.Rows){ $r.Ticked=$false }; Set-YumOrphanRows -State $one -Rows @($one.Rows)
Assert-That ((Get-YumLeftoverGroupName -Title 'SAFE TO REMOVE' -Rows @()) -like 'SAFE TO REMOVE*(0 items)') 'An empty group is named without a crash.'
Assert-That ($dp -match '\$risky=@\(\$items \| Where-Object \{ -not \[bool\]\$_\.Safe \}\)' -and $dp -notmatch 'Remove \{0\} leftovers of removed programs\{1\}\?') 'No extra question for safe leftovers; only ticked Check first items are asked about.'
Assert-That ($pg -match 'if\(@\(\$review\)\.Count -eq 0\)' -and $pg -match 'Show-YumLeftoverWindow -Program \$Program' -and $ux -notmatch 'x:Name="LeftPanel"' -and $pg -match 'AllLeftovers\.Add_Click\(\{param\(\$s,\$e\) try\{ Show-YumOrphanLeftovers') 'The Uninstaller opens the window only when something is left, and links to all leftovers.'

Note 'Wiring: OK'
'LeftoverCleanupTest passed'
