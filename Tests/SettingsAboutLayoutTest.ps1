#requires -Version 5.1
# 5.28.4 (GitHub #23): the Settings and About pages, driven for real (WPF, not shown on screen).
#  Settings: six categories with search, every control still there and reachable by search, unsaved-changes marker,
#  reset of one page or all (asks first; theme / administrator / start with Windows untouched), screen-reader names.
#  About: this copy without the user name, privacy switches as set now, no claim of code signing that is not done.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig; $script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
$tmp=Join-Path $env:TEMP ('yum-sa-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
$oldDir=$script:Yum.ConfigDirectory; $script:Yum.ConfigDirectory=$tmp
$global:YumTestOk=$false; $global:YumTestPageOnly=$false; $global:YumTestAsked=$null
function Enter-YumPage { param($Key,$Window) $global:YumTestWindow=$Window; return $true }
function Show-YumConfirmOption { param($Title,$Heading,$Message,$Option,$OptionNote,$Checked,$OkText,[switch]$Warning) $global:YumTestAsked=@{Message=$Message;Option=$Option}; return @{Ok=[bool]$global:YumTestOk;Checked=[bool]$global:YumTestPageOnly} }
try{
    # --- Settings ---
    $code=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Dialogs.ps1'))
    $names=@([regex]::Match($code,"\`$names=@\(([^)]*)\)").Groups[1].Value -split ',' | ForEach-Object { $_.Trim().Trim("'") } | Where-Object { $_ })
    # D-041: "Nothing is saved until you press Apply, and Close without Apply keeps your current settings." Compared at the end.
    $oldCfgFile=$script:Yum.ConfigFile; $script:Yum.ConfigFile=Join-Path $tmp 'config.json'; [IO.File]::WriteAllText($script:Yum.ConfigFile,'as it was'); $cfgWas=$script:Yum.Config | ConvertTo-Json -Depth 8
    Show-YumSettings
    $w=$global:YumTestWindow; $st=$w.Tag; $sh=$st.Shell; $u=$st.Ui
    foreach($n in $names){ Assert-That ($null -ne $w.FindName($n)) "Settings.xaml lost the control $n (setting keys must not go unreachable)." }
    Assert-That ($sh.Pages.Items.Count -eq 6 -and $sh.Nav.Items.Count -eq 6) 'Six categories, one list entry each.'
    $headers=@($sh.Pages.Items | ForEach-Object { [string]$_.Header }); Assert-That (($headers -join '|') -eq 'General|Appearance|Memory|CPU and gaming|Privacy and data|Advanced') ('Categories: '+($headers -join ', '))
    for($i=0;$i -lt 6;$i++){ $sh.Nav.SelectedIndex=$i; Assert-That ($sh.Pages.SelectedIndex -eq $i) "The list opens page $i." }
    Assert-That (@($sh.Pages.ItemContainerStyle.Setters | Where-Object { $_.Property.Name -eq 'Visibility' -and [string]$_.Value -eq 'Collapsed' }).Count -eq 1) 'The old tab headers are hidden (the list on the left is the only navigation).'
    # Where things live now.
    $expect=@{UpdateCheckEnabled='General';ElevationMode='General';GlobalHotkey='General';ThemeList='Appearance';MinimumAvailable='Memory';Mode='Memory';CpuBalanceEnabled='CPU and gaming';GamePowerMode='CPU and gaming';EnableOnlineResearch='Privacy and data';UpdatesAutoCheck='Privacy and data';CommunityShareResults='Privacy and data';CommunityLastShared='Privacy and data';TelemetryInterval='Advanced';CleanInterval='Advanced';CpuSystemPercent='Advanced';SafePressure='Advanced'}
    foreach($k in $expect.Keys){ $p=Get-YumSettingsPageOf ($w.FindName($k)); Assert-That ($null -ne $p -and [string]$p.Header -eq $expect[$k]) ("{0} is on {1}, expected {2}" -f $k,$(if($p){$p.Header}else{'nothing'}),$expect[$k]) }
    # Every visible setting can be found by search.
    $idx=@($sh.Index); Assert-That ($idx.Count -ge 40) ('Search index: '+$idx.Count)
    foreach($k in @($u.Keys)){
        $c=$u[$k]; if($c -isnot [System.Windows.Controls.Control] -or $c -is [System.Windows.Controls.Button]){ continue }
        if($c -isnot [System.Windows.Controls.TextBox] -and $c -isnot [System.Windows.Controls.CheckBox] -and $c -isnot [System.Windows.Controls.ComboBox]){ continue }
        if(-not (Test-YumSettingsShown $c)){ continue }
        $found=@($idx | Where-Object { $t=$_.Target; ($t -eq $c) -or ($t -is [System.Windows.Controls.Panel] -and $t.Children.Contains($c)) })
        $inTable=($k -match 'Pressure$|Pass$')   # the per-mode table has one heading for all six boxes
        Assert-That ($found.Count -ge 1 -or $inTable -or $k -eq 'GlobalHotkey') "Search cannot reach $k."
    }
    foreach($q in @(@('bing','EnableOnlineResearch'),@('power plan','GamePowerMode'),@('tray','ShowTrayIcon'),@('administrator','ElevationMode'),@('sampling','TelemetryInterval'))){
        $sh.SettingsSearch.Text=$q[0]; $hits=@($sh.SearchResults.ItemsSource)
        Assert-That (@($hits | Where-Object { $t=$_.Target; $t.Name -eq $q[1] -or ($t -is [System.Windows.Controls.Panel] -and @($t.Children | Where-Object { $_.Name -eq $q[1] }).Count) }).Count -ge 1 -and $sh.Nav.Visibility -eq 'Collapsed') ("Search '{0}' finds {1}." -f $q[0],$q[1])
    }
    $sh.SettingsSearch.Text='qqqzzz'; Assert-That ($sh.SearchNone.Visibility -eq 'Visible') 'No match says so.'
    $sh.SettingsSearch.Text='rest time'; Show-YumSettingsTarget -Shell $sh -Entry @($sh.SearchResults.ItemsSource)[0]; Assert-That ($sh.Pages.SelectedIndex -eq 5 -and $sh.Nav.SelectedIndex -eq 5) 'Picking a result opens its page.'
    $sh.SettingsSearch.Text=''; Assert-That ($sh.Nav.Visibility -eq 'Visible' -and $sh.SearchResults.Visibility -eq 'Collapsed') 'Clearing the search shows the categories again.'
    # Unsaved changes.
    Assert-That ($sh.Unsaved.Visibility -eq 'Collapsed') 'Nothing unsaved when opened.'
    $orig=$u.MinimumAvailable.Text; $u.MinimumAvailable.Text='6.5'; Assert-That ($sh.Unsaved.Visibility -eq 'Visible') 'An edit shows "Unsaved changes".'
    $u.MinimumAvailable.Text=$orig; Assert-That ($sh.Unsaved.Visibility -eq 'Collapsed') 'Undoing the edit clears it.'
    $u.ShowTrayIcon.IsChecked=-not [bool]$u.ShowTrayIcon.IsChecked; $u.ShowTrayIcon.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
    Assert-That ($sh.Unsaved.Visibility -eq 'Visible') 'A tick box change shows it too.'
    $u.ShowTrayIcon.IsChecked=-not [bool]$u.ShowTrayIcon.IsChecked; $u.ShowTrayIcon.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
    # Reset: asks first; one page or all; theme / administrator / start with Windows untouched.
    $sh.Nav.SelectedIndex=5; $u.CleanInterval.Text='99'; $u.MinimumAvailable.Text='7'
    $elev=$u.ElevationMode.SelectedIndex; $sw=$u.StartWithWindows.IsChecked
    $global:YumTestOk=$false; Reset-YumSettingsPage -State $st; Assert-That ($u.CleanInterval.Text -eq '99') 'Cancelled reset changes nothing.'
    Assert-That ($global:YumTestAsked.Option -eq 'Only the Advanced page' -and $global:YumTestAsked.Message -match 'Nothing is saved until you press Apply') 'Reset asks first and says nothing is saved yet.'
    $global:YumTestOk=$true; $global:YumTestPageOnly=$true; Reset-YumSettingsPage -State $st
    Assert-That ($u.CleanInterval.Text -eq '15' -and $u.MinimumAvailable.Text -eq '7') 'Page reset: this page only.'
    $global:YumTestPageOnly=$false; Reset-YumSettingsPage -State $st
    # 5.28.9 (G1): a full reset makes the memory goal automatic again (the one for this PC; 4.0 only when the RAM is unknown).
    $wantGoal='4.0'; $ag=Get-YumAutoMemoryGoalGB -InstalledGB (Get-YumInstalledRamGB) -Mode 'Balanced'; if($ag -gt 0){ $wantGoal=$ag.ToString('0.##',[Globalization.CultureInfo]::InvariantCulture) }
    Assert-That ($u.MinimumAvailable.Text -eq $wantGoal -and [bool]$st.GoalAuto -and $u.ElevationMode.SelectedIndex -eq $elev -and $u.StartWithWindows.IsChecked -eq $sw -and $sh.Unsaved.Visibility -eq 'Visible') 'Full reset: every page, but not the administrator choice or start with Windows; marked unsaved.'
    Assert-That ($code -match 'Update-YumSettingsUnsaved -State \$sender\.Tag') 'Apply clears the marker.'
    # Everything is changed on every page, and still nothing is saved: not while it is open, not after Close.
    $turned=0; foreach($k in @($u.Keys)){ $c=$u[$k]; if($c -is [System.Windows.Controls.TextBox]){ $c.Text='77'; $turned++ }elseif($c -is [System.Windows.Controls.CheckBox]){ $c.IsChecked=-not [bool]$c.IsChecked; $turned++ }elseif($c -is [System.Windows.Controls.ComboBox] -and $c.Items.Count -gt 1){ $c.SelectedIndex=($c.SelectedIndex+1) % $c.Items.Count; $turned++ } }
    Assert-That ($turned -ge 40) ('Boxes changed: '+$turned)
    $same={ ($script:Yum.Config | ConvertTo-Json -Depth 8) -ceq $cfgWas -and [IO.File]::ReadAllText($script:Yum.ConfigFile) -ceq 'as it was' }
    Assert-That (& $same) 'Nothing is saved before Apply: not by a change, not by Reset.'
    $st.Asked=$true; $w.Close()
    Assert-That (& $same) 'Close without Apply keeps the settings as they were.'
    $script:Yum.ConfigFile=$oldCfgFile
    # Screen readers: every visible text box and choice has a name.
    [xml]$sx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Settings.xaml'))
    $ns=New-Object Xml.XmlNamespaceManager $sx.NameTable; $ns.AddNamespace('p','http://schemas.microsoft.com/winfx/2006/xaml/presentation'); $ns.AddNamespace('x','http://schemas.microsoft.com/winfx/2006/xaml')
    foreach($el in @($sx.SelectNodes('//p:TextBox|//p:ComboBox',$ns))){
        $nm=$el.GetAttribute('Name','http://schemas.microsoft.com/winfx/2006/xaml'); if($nm -in 'CleanupTarget','ScannerMaxItems'){ continue }   # hidden
        Assert-That ([bool]$el.GetAttribute('AutomationProperties.Name')) "$nm has no screen-reader name."
    }
    Assert-That ([double]$sx.Window.MinWidth -ge 760 -and [double]$sx.Window.MinHeight -ge 540) 'Usable minimum size.'
    # --- About ---
    Show-YumAbout
    $a=$global:YumTestWindow
    foreach($n in 'Version','NameMeaning','Dedication','DonateGoal','SupportNotes','CheckUpdates','UpdateStatus','Integrity','Capabilities','SupportInfo','CopyInfo','PrivacyState','PrivacyDetails','PrivacySettings','HotkeyKeys','HotkeyText','OpenFolder','OpenLog','OpenProject','ReportProblem','WhatsNew','Donate','Close'){ Assert-That ($null -ne $a.FindName($n)) "About.xaml: $n" }
    $info=[string]$a.FindName('SupportInfo').Text
    Assert-That ($info -match [regex]::Escape([string]$script:Yum.Config.Version) -and $info -match 'Windows (10|11)' -and $info -match 'PowerShell 5\.1' -and $info -match 'administrator') ('This copy: '+$info)
    Assert-That (-not ($env:USERNAME -and $info -match [regex]::Escape('\'+$env:USERNAME+'\')) -and $info -notmatch [regex]::Escape([string]$env:COMPUTERNAME)) 'No user name or PC name in the support details.'
    $script:Yum.Config['UpdatesAutoCheck']=$false; Assert-That ((Get-YumAboutPrivacyText) -match 'looking for program and driver updates off') 'Privacy shows the switch for program and driver updates.'; $script:Yum.Config['UpdatesAutoCheck']=$true
    $script:Yum.Config['EnableOnlineResearch']=$false; Assert-That ((Get-YumAboutPrivacyText) -match 'looking up unknown programs online off') 'Privacy shows the switches as set now.'
    $script:Yum.Config['EnableOnlineResearch']=$true;  Assert-That ((Get-YumAboutPrivacyText) -match 'looking up unknown programs online on' -and (Get-YumAboutPrivacyText) -match 'checks for a new YUMRAM (on \((with the weekly game tips file|game tips file off)\)|off)  •' -and (Get-YumAboutPrivacyText) -match 'sharing your game results (on|off)\.' -and (Get-YumAboutPrivacyText) -notmatch 'benchmark|how your games run') 'Each purpose separately: the game tips file with the update check, and sharing your own (one switch, 5.28.9).'
    $ax=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\About.xaml'))
    Assert-That ($ax -match 'not yet signed with a code-signing certificate' -and $ax -notmatch '(?i)digitally signed by|Authenticode-signed') 'About does not claim code signing that is not done yet (GitHub #9).'
    Assert-That ($ax -notmatch 'Style="\{StaticResource Tile\}"') 'The wall of feature tiles is gone.'
    Assert-That ($code -match "privacy\.html" -and $code -match "SettingsPage'\]=4; Open-YumPage -Key 'Settings'") 'Privacy policy link and the way to Privacy settings.'
    $a.Close()
    'SettingsAboutLayoutTest passed'
}finally{
    $script:Yum.ConfigDirectory=$oldDir; Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
