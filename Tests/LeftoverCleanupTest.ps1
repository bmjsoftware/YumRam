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
    $gs=$rows[1]; Assert-That (-not $gs.Auto -and -not $gs.Ticked -and $gs.Note -match 'saves or documents') 'A program folder with a Saves folder is never automatic and not even ticked.'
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
$need=@{'Leftovers.xaml'=@('Scan','BusyStrip','BusyText','BusyBar','Summary','Items','Close','OpenBackups','Remove','Details');'ConfirmOption.xaml'=@('Icon','Heading','Message','Option','OptionText','OptionNote','Ok','Cancel');'DiskCleanup.xaml'=@('Orphans','Shred')}
foreach($k in $need.Keys){
    [xml]$xx=Read-YumXamlText -Path (Join-Path $repoRoot ('UI\Xaml\'+$k)); $w=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xx))
    foreach($n in $need[$k]){ Assert-That ($null -ne $w.FindName($n)) "$k has $n" }
}
# 5.28.4 (tester: "I thought it was part of the app description"): what an uninstall left behind is its own card,
# the program description is hidden meanwhile, and clicking another program shows that program with a way back.
[xml]$xx=Read-YumXamlText -Path (Join-Path $repoRoot 'UI\Xaml\Uninstaller.xaml'); $w=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xx))
$names=[regex]::Match($pg,"foreach\(\`$n in ('Items','Reload','BusyStrip'[^)]+)\)").Groups[1].Value -split ',' | ForEach-Object { $_.Trim("' ") }
$u=@{}; foreach($n in $names){ $u[$n]=$w.FindName($n); Assert-That ($null -ne $u[$n]) "Uninstaller.xaml has $n" }
$inside=$false; $e=$u.LeftPanel; while($null -ne $e){ if([object]::ReferenceEquals($e,$u.InfoPart)){ $inside=$true }; $e=[Windows.Media.VisualTreeHelper]::GetParent($e); if($null -eq $e){ break } }
$e=[Windows.LogicalTreeHelper]::GetParent($u.LeftPanel); while($null -ne $e){ if([object]::ReferenceEquals($e,$u.InfoPart)){ $inside=$true }; $e=[Windows.LogicalTreeHelper]::GetParent($e) }
Assert-That (-not $inside) 'The leftovers card is not part of the program description.'
$prog=[pscustomobject]@{Name='Other App';SubTitle='Maker';SizeText='9 MB';DateText='2026-11-02';Advice='Safe to remove';Why='Not needed.';InstallLocation='';UninstallString='';Kind='Win32';RegistryPath='x';DescText='An app.'}
$u.Items.ItemsSource=@($prog)
$st=@{Window=$w;Ui=$u;Busy=$false;Leftovers=@();LeftProgram=[pscustomobject]@{Name='Gone App'};LeftPending=$true}
$u.Items.SelectedItem=$null; Update-YumUninstallExplanation -State $st
Assert-That ($u.LeftPanel.Visibility -eq 'Visible' -and $u.InfoPart.Visibility -eq 'Collapsed' -and $u.LeftWaiting.Visibility -eq 'Collapsed') 'After an uninstall only the leftovers card shows.'
$u.Items.SelectedItem=$prog; Update-YumUninstallExplanation -State $st
Assert-That ($u.LeftPanel.Visibility -eq 'Collapsed' -and $u.InfoPart.Visibility -eq 'Visible' -and $u.LeftWaiting.Visibility -eq 'Visible' -and $u.LeftWaitingText.Text -match 'Gone App' -and $u.ExplainTitle.Text -eq 'Other App') 'Clicking another program shows that program, with a banner back to the open leftovers.'
$st.LeftPending=$false; Update-YumUninstallExplanation -State $st
Assert-That ($u.LeftWaiting.Visibility -eq 'Collapsed' -and $u.LeftPanel.Visibility -eq 'Collapsed') 'Once dealt with, the leftovers card and banner are gone.'
Assert-That ($pg -match 'BackToLeftovers\.Add_Click' -and $pg -match 'LeftPending=\$false; Set-YumLeftoverView') 'Show them goes back; a new uninstall closes the old card.'
Note 'Wiring: OK'
'LeftoverCleanupTest passed'
