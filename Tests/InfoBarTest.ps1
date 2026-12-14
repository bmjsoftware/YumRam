#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.8 (group 7 spec, part 1): four button looks with one job each, and one shared warning bar (InfoBar) with the fix
# button on its right. A red bar's button is the one filled button in view; amber and blue bars get an outlined one.
# The bar goes away by itself once the problem is fixed. Health check shows a failing drive and a waiting restart in it;
# the Overview's graphics-chip fix and power-plan restore use it; "Add a game..." / "New profile" are filled while their
# list is empty. Nothing here is shown on screen.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
function Invoke-Layout($El){ $El.Measure((New-Object Windows.Size 1000,800)); $El.Arrange((New-Object Windows.Rect 0,0,1000,800)); $El.UpdateLayout() }

# --- the styles
$theme=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Theme.xaml'))
foreach($k in 'InfoBar','InfoBarIcon','InfoBarText'){ Assert-That ($theme -match ('<Style x:Key="{0}"' -f $k)) "Theme.xaml has the $k style." }
Assert-That ([regex]::Match($theme,'<Style x:Key="PrimaryButton"[\s\S]*?</Style>').Value -match 'Property="Padding" Value="16,7"') 'PrimaryButton has padding 16,7.'
$ib=[regex]::Match($theme,'<Style x:Key="InfoBar"[\s\S]*?</Style>').Value
Assert-That ($ib -match 'CornerRadius" Value="4"' -and $ib -match 'Padding" Value="12,10"' -and $ib -match 'Margin" Value="0,0,0,12"') 'The bar: corners 4, padding 12,10, margin under it.'
Assert-That ($ib -match '#1FF87171' -and $ib -match '#1FFBBF24' -and $ib -match '#1F7DD3FC') 'The bar is tinted with its status colour at 12% (#1F).'
$icon=[regex]::Match($theme,'<Style x:Key="InfoBarIcon"[\s\S]*?</Style>').Value
Assert-That ($icon -match '&#xEA39;' -and $icon -match '&#xE7BA;' -and $icon -match '&#xE946;') 'The icon is EA39 (fix), E7BA (worth a look) or E946 (info).'

# --- Health page: the bars, filled and outlined buttons
[xml]$hx=Read-YumXamlText -Path (Join-Path $repoRoot 'UI\Xaml\Health.xaml')
$hw=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $hx))
$ui=@{}; foreach($n in 'Items','Act','DriveBar','DriveBarFix','RestartBar','RestartBarFix','SimpleHealth','DetailHealth','SimpleHealthItems','Score','ScoreLabel','Status','Detail','Counts','Bar','Details','ExplainTitle','ExplainText','ExplainAdviceLabel','ExplainAdvice','Known'){ $ui[$n]=$hw.FindName($n); Assert-That ($null -ne $ui[$n]) "Health page has $n." }
$root=$hw.Content; $hw.Content=$null; $host1=New-Object Windows.Controls.Border; $host1.Child=$root
$parts=Get-YumInfoBarParts -Bar $ui.DriveBar
Assert-That ([object]::ReferenceEquals($parts.Button,$ui.DriveBarFix)) 'The bar finds its own fix button.'
Assert-That ($null -ne $parts.Text -and [string]$parts.Text.Name -eq 'DriveBarText') 'The bar finds its sentence (not the icon).'
$primary=$host1.TryFindResource('PrimaryButton'); $ghost=$host1.TryFindResource('GhostButton')
$drive=New-YumHealthItem 'Hardware' 'Drive D: is reporting errors and may fail' 'Bad' 'x' 'y' 'opendrive:D:' | Set-YumHealthItemAction -Text 'Open drive D:'
$restart=New-YumHealthItem 'Windows' 'Windows needs a restart to finish installing updates' 'Warning' 'x' 'y' 'restart' | Set-YumHealthItemAction -Text 'Restart now'
$fw=New-YumHealthItem 'Security' '1 protection gap' 'Bad' 'Firewall' 'z' 'Security'
$sc=Get-YumHealthScore -Items @($drive,$restart,$fw)
$state=@{Window=$hw;Ui=$ui;Report=[pscustomobject]@{Items=@($drive,$restart,$fw);Score=$sc.Score;Label=$sc.Label;Bad=$sc.Bad;Warning=$sc.Warning;Checked=(Get-Date)};Busy=$false;SpeedRows=@()}
Assert-That ([bool](Update-YumHealthBars -State $state)) 'A failing drive shows the red bar.'
Invoke-Layout $host1
Assert-That ($ui.DriveBar.Visibility -eq 'Visible' -and [string]$ui.DriveBar.Tag -eq 'Fix') 'Drive bar shown, red.'
Assert-That ([string]$ui.DriveBarFix.Content -eq 'Open drive D:' -and [object]::ReferenceEquals($ui.DriveBarFix.Style,$primary)) 'Its button says Open drive D: and is filled.'
Assert-That ($ui.DriveBarFix.Tag.Row -eq $drive) 'The button runs that line''s action.'
$dt=$hw.FindName('DriveBarText'); $txt=(@($dt.Inlines) | ForEach-Object { $_.Text }) -join ''
Assert-That ($txt -eq 'Drive D: is reporting errors and may fail. Copy anything important from it to another drive soon.') ("The sentence (got '{0}')." -f $txt)
Assert-That ((@($dt.Inlines)[0]).FontWeight -eq [Windows.FontWeights]::SemiBold) 'The first part is bold.'
$ic=@($ui.DriveBar.Child.Children | Where-Object { $_ -is [Windows.Controls.TextBlock] -and $_.Name -ne 'DriveBarText' })[0]
Assert-That ($ic.Text -eq [string][char]0xEA39) ('The red bar shows the "fix" icon (got U+{0:X4}).' -f [int][char]$ic.Text)
Assert-That ($ui.RestartBar.Visibility -eq 'Visible' -and [string]$ui.RestartBar.Tag -eq 'Look' -and [object]::ReferenceEquals($ui.RestartBarFix.Style,$ghost) -and [string]$ui.RestartBarFix.Content -eq 'Restart now') 'Restart bar: amber, outlined Restart now.'
$ic2=@($ui.RestartBar.Child.Children | Where-Object { $_ -is [Windows.Controls.TextBlock] -and $_.Name -ne 'RestartBarText' })[0]
Assert-That ($ic2.Text -eq [string][char]0xE7BA) 'The amber bar shows the "worth a look" icon.'
# REVIEW #4: with the red bar showing, no card button is filled; without it, only the first "Fix this" card.
Set-YumHealthFilledRow -Rows @($drive,$restart,$fw) -FixBarShowing $true
Assert-That (-not $drive.Filled -and -not $fw.Filled -and -not $restart.Filled) 'While the red bar shows, its button is the only filled one.'
$fw2=New-YumHealthItem 'Security' 'Another gap' 'Bad' 'x' 'y' 'Security'
Set-YumHealthFilledRow -Rows @($restart,$fw,$fw2) -FixBarShowing $false
Assert-That ($fw.Filled -and -not $fw2.Filled -and -not $restart.Filled) 'Without it, only the first "Fix this" card is filled.'
# Fixed: the next check has no such lines - both bars go away by themselves.
$state.Report=[pscustomobject]@{Items=@($fw);Score=85;Label='Good';Bad=1;Warning=0;Checked=(Get-Date)}
Assert-That (-not (Update-YumHealthBars -State $state)) 'No failing drive, no red bar.'
Assert-That ($ui.DriveBar.Visibility -eq 'Collapsed' -and $ui.RestartBar.Visibility -eq 'Collapsed') 'Fixed problems take their bars with them.'
Update-YumHealthView -State $state
Assert-That ($fw.Filled) 'Update-YumHealthView marks the first Fix-this card filled.'
$ui.Items.SelectedItem=$fw; Update-YumHealthExplanation -State $state
Assert-That ([object]::ReferenceEquals($ui.Act.Style,$primary)) 'The Detailed panel''s button is filled for a Fix-this line...'
$ui.Items.SelectedItem=$null; $warnRow=New-YumHealthItem 'Disk' 'Junk' 'Warning' 'x' 'y' 'DiskCleanup'; $state.Report=[pscustomobject]@{Items=@($warnRow);Score=95;Label='Excellent';Bad=0;Warning=1;Checked=(Get-Date)}
Update-YumHealthView -State $state; $ui.Items.SelectedItem=$warnRow; Update-YumHealthExplanation -State $state
Assert-That ([object]::ReferenceEquals($ui.Act.Style,$ghost)) '...and outlined for a Worth-a-look line.'
$hx2=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Health.xaml'))
Assert-That ($hx2 -match 'x:Name="HAct"[^>]*GhostButton' -and $hx2 -match 'Binding="\{Binding Filled\}" Value="True"><Setter TargetName="HAct" Property="Style" Value="\{StaticResource PrimaryButton\}"') 'Simple cards: outlined, filled only when Filled.'

# --- the header's filled button steps back while a red bar shows, and comes back after
$hdr=New-Object Windows.Controls.Button; $hdr.Style=$primary
Set-YumInfoBar -Bar $ui.DriveBar -Kind Fix -Bold 'A.' -Text 'B.' -ButtonText 'Fix it now' -HeaderButton $hdr
Assert-That ([object]::ReferenceEquals($hdr.Style,$ghost)) 'A red bar makes the header''s filled button outlined.'
Hide-YumInfoBar -Bar $ui.DriveBar
Assert-That ([object]::ReferenceEquals($hdr.Style,$primary) -and $ui.DriveBar.Visibility -eq 'Collapsed') 'Hiding the bar fills it again (Restore-YumInfoBarHeader).'
Set-YumInfoBar -Bar $ui.RestartBar -Kind Info -Text 'Only text.' -NoButton
Assert-That ($ui.RestartBarFix.Visibility -eq 'Collapsed') '-NoButton hides the button.'

# --- a bar built in code
$bar=New-YumInfoBar -Owner $host1 -Kind Look -Bold 'Ransomware guard is off.' -Text 'Turn it on.' -ButtonText 'Turn on' -OnClick { }
$bp=Get-YumInfoBarParts -Bar $bar
Assert-That ([string]$bar.Tag -eq 'Look' -and [string]$bp.Button.Content -eq 'Turn on' -and [object]::ReferenceEquals($bp.Button.Style,$ghost)) 'New-YumInfoBar: amber bar, outlined Turn on.'
Assert-That ([object]::ReferenceEquals($bar.Style,$host1.TryFindResource('InfoBar'))) 'It uses the shared InfoBar style.'
Assert-That ([Windows.Automation.AutomationProperties]::GetName($bar) -eq 'Ransomware guard is off. Turn it on.') 'Screen readers hear the whole sentence.'

# --- first step on an empty page
$b=New-Object Windows.Controls.Button; [void]$root.Children.Add($b)
Set-YumFirstStepButton -Button $b -Empty $true; Assert-That ([object]::ReferenceEquals($b.Style,$primary)) 'Empty list: the first step is filled.'
Set-YumFirstStepButton -Button $b -Empty $false; Assert-That ([object]::ReferenceEquals($b.Style,$ghost)) 'Once there is something: outlined.'
$gl=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\GameLaunchDialog.ps1')); $gc=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\GameCpuProfilesDialog.ps1'))
Assert-That ($gl -match 'Set-YumFirstStepButton -Button \$State\.Ui\.AddGame' -and $gc -match 'Set-YumFirstStepButton -Button \$ui\.NewProfile') '"Add a game..." and "New profile" follow their list.'

# --- the safe question: Later / Cancel is the default answer (Confirm-YumSafeAction shows this window)
$cw=New-YumSafeConfirmWindow -Title 'YUMRAM - Restart' -Heading 'Restart now?' -Message 'Save your work first.' -OkText 'Restart now' -CancelText 'Later'
Assert-That (-not $cw.FindName('Ok').IsDefault -and $cw.FindName('Cancel').IsDefault -and $cw.FindName('Cancel').IsCancel) 'Enter and Esc choose Later.'
Assert-That ([string]$cw.FindName('Ok').Content -eq 'Restart now' -and [string]$cw.FindName('Cancel').Content -eq 'Later' -and $cw.FindName('OptionBox').Visibility -eq 'Collapsed') 'Buttons [Restart now] [Later], no tick box.'
$cw.Close()
$hp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\HealthPage.ps1'))
Assert-That ($hp -match "function Invoke-YumRestartForUpdates" -and $hp -match "Confirm-YumSafeAction -Title 'YUMRAM - Restart' -Heading 'Restart now\?'[^\r\n]*-OkText 'Restart now' -CancelText 'Later'") 'Restart now asks first.'
Assert-That ($hp -match "StartWithWindows" -and $hp -match "YUMRAM opens again after the restart") '"YUMRAM opens again" only when it starts with Windows.'
Assert-That (-not (Open-YumDriveInExplorer -Drive 'not a drive')) 'Open-YumDriveInExplorer takes only a drive letter.'
Assert-That ($hp -match "'opendrive:\*'\)\{ Open-YumDriveInExplorer" -and $hp -match "\`$pg -eq 'restart'\)\{ \[void\]\(Invoke-YumRestartForUpdates\)") 'The line buttons run them too.'
$dh=@(Get-YumDriveHealth); if($dh.Count){ Assert-That ($null -ne $dh[0].PSObject.Properties['Letters']) 'Drives carry their letters.' }

# --- Overview: the game card
$mx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\MainWindow.xaml'))
Assert-That ($mx -match 'x:Name="GamePlayOpen" Style="\{StaticResource PrimaryButton\}"') '"Play a game with YUMRAM" is the game card''s filled button.'
Assert-That ($mx -match 'x:Name="GameGpuBar" Style="\{StaticResource InfoBar\}"' -and $mx -match 'x:Name="GamePowerBar" Style="\{StaticResource InfoBar\}"') 'Graphics-chip fix and power-plan restore are warning bars.'
Assert-That ($mx -match 'x:Name="HealthLink" DockPanel.Dock="Right" Content="Run a health check" Style="\{StaticResource GhostButton\}"') 'Run a health check: outlined, no arrow.'
Assert-That ($hp -notmatch "Health \{0\} · \{1\} ›" -and $hp -notmatch "Run a health check ›") 'The Health button has no arrow.'
$mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1'))
Assert-That ($mw -match 'Set-YumInfoBar -Bar \$ui\.GameGpuBar' -and $mw -match 'Hide-YumInfoBar -Bar \$ui\.GamePowerBar') 'The Overview fills and hides the game bars.'
# --- Security and VPN: their bars are ready for the page code
$sx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Security.xaml')); $vx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Vpn.xaml'))
foreach($n in 'ProtectionBar','RansomBar','ExtensionBar'){ Assert-That ($sx -match ('x:Name="{0}" Style="\{{StaticResource InfoBar\}}"' -f $n)) "Security has $n." }
Assert-That ($vx -match 'x:Name="OpenWifiBar" Style="\{StaticResource InfoBar\}"') 'VPN has the open Wi-Fi bar.'
$sec=@(Get-YumSecurityChecks | Where-Object { $_.Name -eq 'Antivirus' }) | Select-Object -First 1
if($null -ne $sec -and [string]$sec.Action -eq 'guardon'){ Assert-That ([string]$sec.ActionText -eq 'Turn on YUMRAM protection') 'The antivirus fix says what it does.' }
'InfoBarTest passed.'
