#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.6 (GitHub #40): QA sweep of Health check, Diagnostics, Overview, Settings, games, tray and themes.
#  1. Health buttons say "Open Disk cleanup" (not "DiskCleanup") even in the background job, where the page titles
#     are not loaded.
#  2. A known problem stays known when its count goes between 1 and 2+ ("1 gap" / "3 gaps"), and keys saved by older
#     versions still match.
#  3. "Virus scan done recently" is not Good when the last scan found something: Worth a look, with Open Security.
#  4. Simple view cards have "Mark as known"; marking works from a card (window built, never shown).
#  5. Diagnostics > Tests: a test asked for while the health check runs is queued and starts when it is done.
#  6. Play with YUMRAM: a message while YUMRAM is hidden goes to a tray notice.
#  7. The last-game report only shows graphics % measured during the game; the GPU is read while a game runs.
#  8. Settings refuses a memory goal above the installed RAM (same check as the Overview box).
#  9. Saying No to "High" game priority puts the saved choice back.
# 10. The mini bar's remembered spot counts on every screen, not only the main one.
# 11. Disk cleanup: the right-click shred switch sits under "Shred files", and the subtitle no longer says "Never your files".
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
function Save-YumConfig { return $true }   # never write the real config.json from this test

$box=Join-Path $env:TEMP ('yum-qa5286h-'+[guid]::NewGuid().ToString('N'))
$oldDir=$script:Yum.ConfigDirectory
$oldWindow=$script:Yum.Window
$oldPages=$script:Yum.Pages
$oldLastGpu=$script:Yum.TelemetryCache['LastGpu']
New-Item -ItemType Directory -Path $box -Force | Out-Null
try{
    $script:Yum.ConfigDirectory=$box

    # ---- 1. Friendly page names without Get-YumPageTitle ----
    Assert-That ((Get-YumHealthPageName -Key 'DiskCleanup') -eq 'Disk cleanup') 'DiskCleanup reads "Disk cleanup".'
    foreach($k in 'Startup','WindowsBloat','Uninstaller','Security','Vpn','Updates'){ Assert-That ((Get-YumHealthPageName -Key $k) -eq (Get-YumPageTitle -Key $k)) "Built-in page name for $k matches the sidebar." }
    $saved=${function:Get-YumPageTitle}
    Remove-Item -Path function:Get-YumPageTitle
    try{ $hi=New-YumHealthItem 'Disk' 'Junk' 'Warning' 'x' 'y' 'DiskCleanup' }finally{ Set-Item -Path function:Get-YumPageTitle -Value $saved }
    Assert-That ([string]$hi.ActionText -like 'Open Disk cleanup*') ('Background job button text: {0}' -f $hi.ActionText)

    # ---- 2. Known-problem keys ignore counts and plurals; old keys still match ----
    $one=New-YumHealthItem 'Security' '1 protection gap' 'Bad' 'x'
    $three=New-YumHealthItem 'Security' '3 protection gaps' 'Bad' 'x'
    Assert-That ((Get-YumHealthItemKey $one) -eq (Get-YumHealthItemKey $three)) ('"1 gap" and "3 gaps" share a key ({0} / {1}).' -f (Get-YumHealthItemKey $one),(Get-YumHealthItemKey $three))
    Assert-That ((Get-YumHealthItemKey (New-YumHealthItem 'Programs' '1 broken uninstall entry' 'Info' 'x')) -eq (Get-YumHealthItemKey (New-YumHealthItem 'Programs' '4 broken uninstall entries' 'Info' 'x'))) '"entry" and "entries" share a key.'
    Assert-That ((Get-YumHealthItemKey $one) -ne (Get-YumHealthItemKey (New-YumHealthItem 'Security' '1 suspicious startup item' 'Bad' 'x'))) 'Different problems keep different keys.'
    $k1=Get-YumHealthItemKey $three; Assert-That ((ConvertTo-YumHealthKey $k1) -eq $k1) 'A new key stays the same when read again.'
    # A key saved by 5.28.5 for "1 protection gap", and the battery key as it is in a real file.
    $old=@([pscustomobject]@{Key='security|# protection gap';Name='1 protection gap';Since='2026-12-01T10:00:00'},[pscustomobject]@{Key='hardware|battery is badly worn';Name='Battery is badly worn';Since='2026-12-01T10:00:00'})
    [IO.File]::WriteAllText((Join-Path $box 'health-known.json'),(ConvertTo-Json -InputObject $old -Depth 3),(New-Object Text.UTF8Encoding $false))
    $bat=New-YumHealthItem 'Hardware' 'Battery is badly worn' 'Bad' 'x'
    $arr=@(Set-YumHealthKnownStates -Items @($three,$bat))
    Assert-That ([bool]$arr[0].Known -and [string]$arr[0].StateText -eq 'Known problem') 'An old saved key still marks "3 protection gaps" as known.'
    Assert-That ([bool]$arr[1].Known) 'The old battery key still matches.'
    Set-YumHealthKnown -Item $three -Known $false
    Assert-That (@(Get-YumHealthKnown | Where-Object { [string]$_.Key -like 'security*' }).Count -eq 0) 'Counting it again removes the old saved key too.'
    Set-YumHealthKnown -Item $one -Known $true
    $arr=@(Set-YumHealthKnownStates -Items @((New-YumHealthItem 'Security' '2 protection gaps' 'Bad' 'x')))
    Assert-That ([bool]$arr[0].Known) 'Marked at 1 gap, still known at 2 gaps.'

    # ---- 3. Virus scan with finds ----
    $ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $repoRoot 'Core\HealthCheck.ps1'),[ref]$null,[ref]$null)
    $cmd=$ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.CommandElements.Count -ge 3 -and $n.CommandElements[1].Extent.Text -eq "'Virus scan'" },$true) | Select-Object -First 1
    Assert-That ($null -ne $cmd) 'The virus scan check is found.'
    $scanCheck=$cmd.CommandElements[2].ScriptBlock.GetScriptBlock()
    function Get-YumThreatDbInfo { [pscustomobject]@{Built=(Get-Date);Version='test'} }
    $script:FakeScan=[pscustomobject]@{LastScan=(Get-Date).AddDays(-1);Files=10;Found=6;Rules=1;Hashes=1}
    function Get-YumOwnScanState { $script:FakeScan }
    $r=@(& $scanCheck)[0]
    Assert-That ([string]$r.State -eq 'Warning' -and [string]$r.Page -eq 'Security' -and [string]$r.ActionText -like 'Open Security*') ('A scan that found 6 is Worth a look with Open Security ({0}, {1}).' -f $r.State,$r.ActionText)
    Assert-That ([string]$r.Name -notmatch 'done recently') 'It no longer says "Virus scan done recently".'
    $script:FakeScan.Found=0
    $r=@(& $scanCheck)[0]
    Assert-That ([string]$r.State -eq 'Good' -and [string]$r.Text -match 'nothing found') 'A clean recent scan stays Good.'

    # ---- 4. Simple view: Mark as known on the cards ----
    $hx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Health.xaml'))
    Assert-That ($hx -match 'x:Name="HKnown"' -and $hx -match 'Binding OriginalState\}" Value="Bad"><Setter TargetName="HKnown"' -and $hx -match 'Binding Known\}" Value="True"><Setter TargetName="HKnown"') 'Health cards have a Mark as known button for problems.'
    [xml]$hxml=Read-YumXamlText -Path (Join-Path $repoRoot 'UI\Xaml\Health.xaml'); $win=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $hxml))
    $ui=@{}; foreach($n in 'Items','Reload','SpeedTest','Known','ViewMode','SimpleHealth','DetailHealth','SimpleHealthItems','Score','ScoreLabel','Status','Detail','Counts','Bar','ExplainTitle','ExplainText','ExplainAdviceLabel','ExplainAdvice','Act','Close','Details'){ $ui[$n]=$win.FindName($n); Assert-That ($null -ne $ui[$n]) "Health control $n" }
    $worn=New-YumHealthItem 'Hardware' 'Battery is wearing' 'Warning' 'x'
    $good=New-YumHealthItem 'Disk' 'Enough free space' 'Good' 'x'
    $sc=Get-YumHealthScore -Items @($worn,$good)
    $st=@{Window=$win;Ui=$ui;Report=[pscustomobject]@{Items=@($worn,$good);Score=$sc.Score;Label=$sc.Label;Bad=$sc.Bad;Warning=$sc.Warning;Checked=(Get-Date)};Busy=$false;SpeedBusy=$false;SpeedRows=@()}
    $before=[int]$st.Report.Score
    Switch-YumHealthKnown -State $st -Item $worn
    Assert-That ([int]$st.Report.Score -gt $before -and [bool]@($st.Report.Items | Where-Object { $_.Name -eq 'Battery is wearing' })[0].Known) ('Marking from a card raises the score ({0} -> {1}).' -f $before,$st.Report.Score)
    $page=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\HealthPage.ps1'))
    Assert-That ($page -match "Name -eq 'HKnown'\)\{ Switch-YumHealthKnown") 'The card button is wired to Switch-YumHealthKnown.'

    # ---- 5. Diagnostics test buttons queue the test ----
    $script:Ran=@()
    function Start-YumSpeedTest { param([hashtable]$State) $script:Ran+='speed' }
    function Start-YumStabilityRun { param([hashtable]$State) $script:Ran+='stability' }
    function Open-YumPage { param([string]$Key) }
    $hs=@{Busy=$true;SpeedBusy=$false;Ui=@{Details=[pscustomobject]@{Text=''}}}
    $script:Yum.Pages=@{Health=[pscustomobject]@{Window=[pscustomobject]@{Tag=$hs}}}
    Invoke-YumDiagHealthTest -Which 'stability'
    Assert-That ([string]$hs['PendingTest'] -eq 'stability' -and $script:Ran.Count -eq 0) 'Asked while the check runs: queued, not dropped.'
    Start-YumHealthPendingTest -State $hs
    Assert-That ($script:Ran.Count -eq 0) 'Still waiting while the check runs.'
    $hs.Busy=$false; Start-YumHealthPendingTest -State $hs
    Assert-That (($script:Ran -join ',') -eq 'stability' -and -not $hs['PendingTest']) 'Starts once the check is done, once.'
    Invoke-YumDiagHealthTest -Which 'speed'
    Assert-That (($script:Ran -join ',') -eq 'stability,speed') 'Not busy: the test starts at once.'
    Assert-That ($page -match '(?s)Update-YumHealthView -State \$st\s+try\{ if\(\$null -ne \$res\).{0,120}Start-YumHealthPendingTest -State \$st') 'The health check runs the queued test when it ends.'

    # ---- 6. Play with YUMRAM while hidden ----
    $script:Notes=@()
    function Show-YumTrayNotice { param([string]$Title,[string]$Text) $script:Notes+=$Text }
    function Show-YumToast { param([string]$Kind,[string]$Text,$Seconds) }
    function Set-YumFooter { param([string]$Text) }
    $script:Yum.Window=$null
    & $script:YumGameLaunchApi.Notify 'Test game is not in Play with YUMRAM any more.'
    Assert-That ($script:Notes.Count -eq 1) 'Hidden: the message shows as a tray notice.'
    $script:Yum.Window=[pscustomobject]@{IsVisible=$true;WindowState='Normal'}
    & $script:YumGameLaunchApi.Notify 'Started.'
    Assert-That ($script:Notes.Count -eq 1) 'Window on screen: no tray notice.'
    $script:Yum.Window=$oldWindow

    # ---- 7. Graphics in the last-game report ----
    $snap=[pscustomobject]@{Memory=[pscustomobject]@{AvailableGB=8.0};CPU=20.0;GPU3D=77.0;Game=[pscustomobject]@{ProcessName='testgame';ProcessId=999999;Detected=$true}}
    $script:Yum.TelemetryCache['LastGpu']=(Get-Date).AddMinutes(-5)
    Start-YumGameSession -Snapshot $snap; $script:Yum.GameSession.NextSample=(Get-Date).AddSeconds(-1)
    Update-YumGameSession -Snapshot $snap; Stop-YumGameSession
    Assert-That ($null -eq $script:Yum.GameSessionLast.GpuMax) 'A graphics reading from before the game is not reported.'
    Start-YumGameSession -Snapshot $snap; $script:Yum.GameSession.Started=(Get-Date).AddSeconds(-2); $script:Yum.GameSession.NextSample=(Get-Date).AddSeconds(-1)
    $script:Yum.TelemetryCache['LastGpu']=Get-Date
    Update-YumGameSession -Snapshot $snap; Stop-YumGameSession
    Assert-That ([double]$script:Yum.GameSessionLast.GpuMax -eq 77) 'A graphics reading taken during the game is reported.'
    $script:Yum.GameSessionLast=$null
    $mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1'))
    Assert-That ($mw -match "\`$null -ne \`$script:Yum\.GameSession" -and $mw -match "TelemetryCache\['UiWantsGpu'\]=\`$wantGpu") 'The GPU is read while a game runs, even with YUMRAM hidden.'

    # ---- 8. Memory goal never above the installed RAM ----
    $ram=[pscustomobject]@{TotalGB=16.0;AvailableGB=8.0}
    Assert-That ((Test-YumGoalFitsRam -GB 8 -Memory $ram) -and (Test-YumGoalFitsRam -GB 16 -Memory $ram)) 'A goal up to the installed RAM fits.'
    Assert-That (-not (Test-YumGoalFitsRam -GB 1000 -Memory $ram) -and -not (Test-YumGoalFitsRam -GB 0 -Memory $ram) -and -not (Test-YumGoalFitsRam -GB 4 -Memory $null)) 'Above the RAM, zero or unknown RAM: refused.'
    $dlg=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Dialogs.ps1'))
    Assert-That ($dlg -match 'Test-YumGoalFitsRam -GB \(\[double\]\$vals\.MinimumAvailableGB\)') 'Settings > Apply uses the same check.'
    Assert-That ($mw -match 'if\(-not \(Test-YumGoalFitsRam -GB \$v -Memory \$m\)\)') 'The Overview box uses it too.'

    # ---- 9. Game priority: No keeps the saved choice ----
    Assert-That ((Get-YumGamePriorityIndex -Stored 'High') -eq 3 -and (Get-YumGamePriorityIndex -Stored 'AboveNormal') -eq 2 -and (Get-YumGamePriorityIndex -Stored 'KeepExisting') -eq 0 -and (Get-YumGamePriorityIndex -Stored '') -eq 1) 'Saved priority -> box row.'
    $h=([regex]::Match($mw,'PriorityBox\.Add_SelectionChanged\(.*')).Value
    Assert-That ($h -match 'SelectedIndex=\(Get-YumGamePriorityIndex -Stored \(\[string\]\$script:Yum\.Config\.GamePriority\)\)' -and $h -notmatch "GamePriority -Value 'KeepExisting'") 'No to High restores the saved choice and saves nothing.'

    # ---- 10. Mini bar on a second screen ----
    $areas=@([pscustomobject]@{Left=0;Top=0;Right=1920;Bottom=1040},[pscustomobject]@{Left=1920;Top=0;Right=3840;Bottom=1040})
    Assert-That (Test-YumMiniBarSpot -Left 2500 -Top 900 -Areas $areas) 'A spot on the second screen is kept.'
    Assert-That (Test-YumMiniBarSpot -Left 100 -Top 100 -Areas $areas) 'A spot on the main screen is kept.'
    Assert-That (-not (Test-YumMiniBarSpot -Left 5000 -Top 100 -Areas $areas) -and -not (Test-YumMiniBarSpot -Left 3820 -Top 100 -Areas $areas)) 'Off every screen (or too far right to grab): moved back.'
    $wa=Get-YumScreenWorkAreas   # an array (return ,$out)
    Assert-That ($wa.Count -ge 1 -and [double]$wa[0].Right -gt [double]$wa[0].Left) ('Screens read: {0}.' -f $wa.Count)
    $mbs=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MiniBar.ps1'))
    Assert-That ($mbs -match 'Test-YumMiniBarSpot -Left \(\[double\]\$left\) -Top \(\[double\]\$top\) -Areas \(Get-YumScreenWorkAreas\)') 'The mini bar checks every screen.'

    # ---- 11. Disk cleanup page text and the shred switch ----
    [xml]$dx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\DiskCleanup.xaml'))
    $ns=New-Object Xml.XmlNamespaceManager $dx.NameTable; $ns.AddNamespace('w','http://schemas.microsoft.com/winfx/2006/xaml/presentation'); $ns.AddNamespace('x','http://schemas.microsoft.com/winfx/2006/xaml')
    $sm=$dx.SelectSingleNode("//w:CheckBox[@x:Name='ShredMenu']",$ns)
    Assert-That ($null -ne $sm -and $null -eq $sm.ParentNode.SelectSingleNode("w:Button",$ns) -and $null -ne $sm.ParentNode.SelectSingleNode("w:TextBlock[@Text='Disk cleanup']",$ns)) 'The right-click shred switch sits under the page title, out of the button row (5.28.7).'
    Assert-That (@($dx.SelectNodes("//w:DockPanel/w:StackPanel[@DockPanel.Dock='Right']/*",$ns) | Where-Object { $_.LocalName -ne 'Button' }).Count -eq 0) 'The header row holds buttons only, in one line.'
    Assert-That ($null -eq $dx.SelectSingleNode("//w:CheckBox[@x:Name='AutoClean']/following-sibling::w:CheckBox[@x:Name='ShredMenu']",$ns)) 'It left the weekly clean card.'
    Assert-That ($null -ne $sm.SelectSingleNode(".//w:TextBlock[@TextWrapping='Wrap']",$ns)) 'Its text wraps instead of being cut off.'
    $dt=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\DiskCleanup.xaml'))
    Assert-That ($dt -notmatch 'Never your files' -and $dt -match 'can hold your own files: read them before you tick them') 'The subtitle no longer promises "Never your files".'
    [xml]$dxl=Read-YumXamlText -Path (Join-Path $repoRoot 'UI\Xaml\DiskCleanup.xaml'); $dw=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $dxl))
    Assert-That ($null -ne $dw.FindName('ShredMenu') -and $null -ne $dw.FindName('Shred')) 'Disk cleanup still loads with both controls.'
}finally{
    $script:Yum.ConfigDirectory=$oldDir
    $script:Yum.Window=$oldWindow
    $script:Yum.Pages=$oldPages
    try{ $script:Yum.TelemetryCache['LastGpu']=$oldLastGpu }catch{}
    $script:Yum.GameSession=$null
    Remove-Item -LiteralPath $box -Recurse -Force -ErrorAction SilentlyContinue
    if(Test-Path -LiteralPath $box){ try{ [IO.Directory]::Delete($box,$true) }catch{} }
}
# QA 5.28.6: Settings asks about unapplied changes again (Asked existed only after the first ask, so strict mode threw).
$dlg=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Dialogs.ps1'))
Assert-That ($dlg.Contains('$state.Asked=$false; $window.Tag=$state') -and $dlg.Contains('[bool]$st[''Asked'']')) 'Settings leave check works under strict mode.'
# QA 5.28.6, user 5.28.7 ("don't really like buttons being on top"): the Disk cleanup header buttons are one centred
# row of equal buttons (the right-click switch moved under the title, see section 11).
$dcx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\DiskCleanup.xaml'))
Assert-That ($dcx.Contains('<WrapPanel x:Name="HeaderButtons" Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center"')) 'Disk cleanup header buttons are centred (and move under the title when the window is narrow, #49).'
foreach($nm in 'Orphans','Shred','Wipe','UsageExplorer','Reload'){ Assert-That ($dcx -notmatch ('x:Name="{0}" VerticalAlignment="Top"' -f $nm)) ("Disk cleanup header button {0} is not pinned to the top." -f $nm) }
# 5.28.7 (user: "the check mark looks junky"): the tick is centred in its box with rounded ends.
$thx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Theme.xaml'))
Assert-That ($thx -match 'x:Name="Mark"[^>]*StrokeEndLineCap="Round"[^>]*HorizontalAlignment="Center" VerticalAlignment="Center"') 'The check box tick is centred with rounded ends.'
# 5.28.7: settings that apply at once are switches (Microsoft: a tick box is for choosing items, a switch for on/off).
Assert-That ($thx.Contains('<Style x:Key="Switch" TargetType="CheckBox">')) 'Theme has the shared switch style.'
foreach($nm in 'ShredMenu','AutoClean'){ Assert-That ($dcx -match ('x:Name="{0}" Style="\{{StaticResource Switch\}}"' -f $nm)) ("Disk cleanup {0} is a switch." -f $nm) }
'Qa5286HealthTest passed'
