#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.9 (owner rule: "every warning has an obvious fix button, plain words; one click, no guides"):
#  - TODO 170: the Antivirus, Ransomware guard and known-malicious extension rows, the RAM Reclaim Center without
#    administrator and Settings' "Start without asking" each have the button that fixes them;
#  - TODO 185: without the tray icon a message is shown in YUMRAM or kept for the next time it is opened (the taskbar
#    button flashes, the focus is never taken); Report a problem says it needs a GitHub account and copies the report;
#  - TODO 194: Esc closes the info window and the sharing window; the Organize menu opens from the keyboard and from a
#    visible Organize button.
# Every section runs even when an earlier one fails, so one run lists everything that is missing. Nothing on this PC is
# changed: no setting is saved, no browser, guard or restart is started (those are replaced in this test).
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
$script:Fails=New-Object System.Collections.Generic.List[string]
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
function Test-Section([string]$Name,[scriptblock]$Body){ try{ & $Body }catch{ $script:Fails.Add(('{0}: {1}{2}' -f $Name,$_.Exception.Message,$(if([string]$_.Exception.Message -notmatch '^FAIL:'){' ('+(($_.ScriptStackTrace -split "`n")[0])+')'}else{''}))) } }
function Read-RepoFile([string]$Rel){ return [IO.File]::ReadAllText((Join-Path $repoRoot $Rel)) }
function Get-FunctionText([string]$Text,[string]$Name){ $i=$Text.IndexOf("function $Name {"); if($i -lt 0){ throw "missing function $Name" }; $j=$Text.IndexOf("`nfunction ",$i+10); if($j -lt 0){ $j=$Text.Length }; return $Text.Substring($i,$j-$i) }
$noSave={ }   # stands in for Save-YumConfig: nothing is written

# ---------------------------------------------------------------- TODO 170: fix buttons
Test-Section 'Antivirus row' {
    $keepG=$script:Yum.Config['GuardEnabled']; $keepF=$script:Yum.Config['GuardFiles']
    try{
        $script:Yum.Config['GuardEnabled']=$false
        $av=@(Get-YumSecurityChecks | Where-Object { $_.Name -eq 'Antivirus' })[0]
        Assert-That ([string]$av.Action -eq 'guardon' -and [string]$av.ActionText -eq 'Turn on YUMRAM protection') ('YUMRAM protection off: the button says it turns on YUMRAM''s own protection ({0} / {1}).' -f $av.Action,$av.ActionText)
        Assert-That ([string]$av.Text -match 'YUMRAM' -and [string]$av.Text -notmatch '(?i)turn (it )?off|switch (it )?off') ('The row names YUMRAM''s own protection and never suggests turning anything off: {0}' -f $av.Text)
    } finally { $script:Yum.Config['GuardEnabled']=$keepG; $script:Yum.Config['GuardFiles']=$keepF }
}
Test-Section 'Ransomware guard row' {
    $keep=$script:Yum.Config['RansomGuard']
    try{
        $script:Yum.Config['RansomGuard']=$false
        $rg=@(Get-YumSecurityChecks | Where-Object { $_.Name -eq 'Ransomware guard' })[0]
        Assert-That ([string]$rg.Action -eq 'ransomon' -and [string]$rg.ActionText -eq 'Turn on ransomware guard') ('Off: one Turn on button ({0} / {1}).' -f $rg.Action,$rg.ActionText)
        Assert-That ("$($rg.Text) $($rg.Advice)" -notmatch '(?i)\bor off\b|turn (it )?off|switch (it )?off') ('The wording never suggests turning it off: {0} {1}' -f $rg.Text,$rg.Advice)
        $script:Yum.Config['RansomGuard']=$true
        # 5.29.3: "on" needs the running guard, not only the setting (a stand-in here).
        $script:Yum['RansomGuardObject']=[pscustomobject]@{Running=$true;Health='Healthy';Folders=(New-Object System.Collections.ArrayList);Decoys=@();IncidentCount=0;DecoyRestores=0}
        $on=@(Get-YumSecurityChecks | Where-Object { $_.Name -eq 'Ransomware guard' })[0]
        Assert-That (-not [string]$on.Action -and $on.State -eq 'Good') 'On: no button.'
    } finally { $script:Yum.Config['RansomGuard']=$keep; $script:Yum['RansomGuardObject']=$null }
    $sp=Read-RepoFile 'UI\SecurityPage.ps1'; $act=Get-FunctionText $sp 'Invoke-YumSecurityAction'
    Assert-That ($act -match "'ransomon' \{\s+[^\r\n]*\s+Enable-YumRansomGuard") 'The button runs Enable-YumRansomGuard.'
    Assert-That ($sp -match 'RansomGuardBox\.Add_Click\(\{[^\r\n]*if\(\$on\)\{ Enable-YumRansomGuard \}') 'The tick box under Scanner settings uses the same Enable-YumRansomGuard.'
}
Test-Section 'Enable-YumRansomGuard' {
    $keep=$script:Yum.Config['RansomGuard']; $script:Watched=$false
    $realSave=${function:Save-YumConfig}; $realWatch=${function:Invoke-YumRansomGuardWatch}
    try{
        Set-Item function:script:Save-YumConfig -Value $noSave
        Set-Item function:script:Invoke-YumRansomGuardWatch -Value { $script:Watched=$true }
        $script:Yum.Config['RansomGuard']=$false
        Enable-YumRansomGuard
        Assert-That ((Test-YumRansomGuardOn) -and $script:Watched -and ((Get-Date)-[datetime]$script:Yum['RansomGuardStart']).TotalSeconds -ge 20) 'Turned on, saved and started straight away (not 20 s later).'
    } finally { Set-Item function:script:Save-YumConfig -Value $realSave; Set-Item function:script:Invoke-YumRansomGuardWatch -Value $realWatch; $script:Yum.Config['RansomGuard']=$keep; $script:Yum['RansomGuardStart']=$null }
}
Test-Section 'Known-malicious extension' {
    $id='abcdefghijklmnopabcdefghijklmnop'
    $bad=New-Object 'System.Collections.Generic.HashSet[string]'; [void]$bad.Add($id)
    $x=@([pscustomobject]@{Browser='Chrome';Profile='Profile 2';Id=$id;Name='Bad helper';Version='1';FromStore=$true;Path='C:\x\a'})
    $row=@(ConvertTo-YumExtensionRows -Extensions $x -BadIds $bad -Reasons @{$id='malware'} | Where-Object { $_.State -eq 'Bad' })[0]
    Assert-That ([string]$row.Action -eq 'openext' -and [string]$row.ActionText -eq 'Open Chrome extensions' -and [string]$row.Data.Browser -eq 'Chrome' -and [string]$row.Data.Profile -eq 'Profile 2' -and [string]$row.Data.Id -eq $id) ('The row has a button that opens Chrome''s extensions page: {0} / {1}' -f $row.Action,$row.ActionText)
    Assert-That ([string]$row.Advice -match 'click Remove' -and [string]$row.Text -notmatch '\b[a-p]{32}\b') 'One plain sentence on what to click; no 32-letter ID on screen.'
    $c=Get-YumExtensionPageCommand -Browser 'Chrome' -ProfileDir 'Profile 2' -Id $id -Exe 'C:\B\chrome.exe'
    Assert-That ($c.Exe -eq 'C:\B\chrome.exe' -and $c.Arguments -eq ('--profile-directory="Profile 2" "chrome://extensions/?id={0}"' -f $id) -and $c.Url -eq ('chrome://extensions/?id={0}' -f $id)) ('Chrome is started with the page and the profile: {0}' -f $c.Arguments)
    $e=Get-YumExtensionPageCommand -Browser 'Edge' -ProfileDir 'Opera Stable' -Id 'not-an-id' -Exe ''
    Assert-That ($e.Url -eq 'edge://extensions/' -and $e.Arguments -eq '"edge://extensions/"' -and $e.Exe -eq '') 'Edge: its own page; an odd profile or ID is left out; no program found = Exe empty (the page then says what to type).'
    Assert-That ($null -eq (Get-YumExtensionPageCommand -Browser 'Netscape' -Exe '')) 'A browser YUMRAM does not know: nothing.'
    Assert-That ((Get-YumBrowserExePath -Browser 'Netscape') -eq '') 'Unknown browser: no program.'
    $act=Get-FunctionText (Read-RepoFile 'UI\SecurityPage.ps1') 'Invoke-YumSecurityAction'
    Assert-That ($act -match "'openext' \{" -and $act -match 'Start-Process -FilePath \$c\.Exe -ArgumentList \$c\.Arguments' -and $act -match 'Set-Clipboard -Value \$c\.Url') 'The button starts the browser with the page, or copies the address when the browser is not found.'
}
Test-Section 'RAM Reclaim Center without administrator' {
    $x=Read-RepoFile 'UI\Xaml\MemoryReclaim.xaml'; $d=Get-FunctionText (Read-RepoFile 'UI\Dialogs.ps1') 'Show-YumMemoryReclaim'
    Assert-That ($x -match 'x:Name="AdminRestart" Content="Restart as administrator"') 'The Center has a Restart as administrator button.'
    Assert-That ($d -match "FindName\('AdminRestart'\)" -and $d -match 'Restart-YumAsAdministrator' -and $d -notmatch 'steps skipped') 'It is shown without administrator and restarts YUMRAM; no bare "steps skipped".'
}
Test-Section 'Start without asking' {
    Assert-That ((Test-YumElevationRestartOffer -Mode 'NoPrompt' -Elevated $false -TaskCurrent $false -TaskExists $false)) 'Not set up, not administrator: the button shows.'
    Assert-That (-not (Test-YumElevationRestartOffer -Mode 'NoPrompt' -Elevated $false -TaskCurrent $true -TaskExists $true)) 'Already set up: no button.'
    Assert-That (-not (Test-YumElevationRestartOffer -Mode 'NoPrompt' -Elevated $true -TaskCurrent $false -TaskExists $false)) 'As administrator Apply does it: no button.'
    Assert-That ((Test-YumElevationRestartOffer -Mode 'Ask' -Elevated $false -TaskCurrent $true -TaskExists $true) -and -not (Test-YumElevationRestartOffer -Mode 'Ask' -Elevated $false -TaskCurrent $false -TaskExists $false)) 'Turning it off needs administrator only while it is set up.'
    Assert-That ((Read-RepoFile 'UI\Xaml\Settings.xaml') -match 'x:Name="ElevationRestart" Content="Restart as administrator"') 'Settings has the button under the choice.'
    $realE=${function:Test-YumIsElevated}; $realC=${function:Test-YumElevatedTaskCurrent}; $realT=${function:Get-YumElevatedTask}; $realU=${function:Update-YumConfigValue}; $realS=${function:Set-YumElevationChoice}
    try{
        Set-Item function:script:Test-YumIsElevated -Value { $false }; Set-Item function:script:Test-YumElevatedTaskCurrent -Value { $false }; Set-Item function:script:Get-YumElevatedTask -Value { $null }
        Set-Item function:script:Update-YumConfigValue -Value { param($Name,$Value) $script:Yum.Config[$Name]=$Value }
        $hint=Get-YumElevationHint -Mode 'NoPrompt'
        Assert-That ($hint -match 'Press Restart as administrator' -and $hint -notmatch 'Windows asks one time') ('The hint points at the button: {0}' -f $hint)
        $btn=New-Object System.Windows.Controls.Button; $cb=New-Object System.Windows.Controls.ComboBox
        foreach($tg in 'Ask','NoPrompt','Never'){ $it=New-Object System.Windows.Controls.ComboBoxItem; $it.Tag=$tg; $it.Content=$tg; [void]$cb.Items.Add($it) }
        $cb.SelectedIndex=1
        $win=[pscustomobject]@{B=$btn}; $win | Add-Member -MemberType ScriptMethod -Name FindName -Value { param($n) if($n -eq 'ElevationRestart'){ $this.B }else{ $null } }
        $ui=@{ElevationMode=$cb;ElevationHint=(New-Object System.Windows.Controls.TextBlock);StartWithWindows=(New-Object System.Windows.Controls.CheckBox)}
        Initialize-YumElevationRestart -Window $win -Ui $ui
        Assert-That ($btn.Visibility -eq 'Visible') 'Start without asking chosen, not set up: Restart as administrator shows.'
        $cb.SelectedIndex=0
        Assert-That ($btn.Visibility -eq 'Collapsed' -and $ui.ElevationHint.Text -match 'Windows asks each time') 'Ask each time chosen: the button goes and the hint follows the choice.'
        $cb.SelectedIndex=1; Update-YumElevationRestartButton -Ui $ui
        Assert-That ($btn.Visibility -eq 'Visible') 'Back to Start without asking: it shows again.'
        # The choice is saved before the restart; the administrator start finishes it once.
        $script:Yum.Config['ElevationChoicePending']=''
        Assert-That ($null -eq (Complete-YumPendingElevationChoice)) 'Nothing saved: nothing to finish.'
        $script:Yum.Config['ElevationChoicePending']='NoPrompt|True'
        Assert-That ($null -eq (Complete-YumPendingElevationChoice) -and $script:Yum.Config['ElevationChoicePending'] -eq 'NoPrompt|True') 'Not administrator yet: kept for the administrator start.'
        Set-Item function:script:Test-YumIsElevated -Value { $true }
        Set-Item function:script:Set-YumElevationChoice -Value { param($Mode,$StartWithWindows) $script:Chosen=('{0}|{1}' -f $Mode,$StartWithWindows); [pscustomobject]@{Success=$true;Message='ok'} }
        $script:Chosen=''
        $r=Complete-YumPendingElevationChoice
        Assert-That ($r.Success -and $script:Chosen -eq 'NoPrompt|True' -and -not [string]$script:Yum.Config['ElevationChoicePending']) 'As administrator: the saved choice is set up, once.'
    } finally {
        Set-Item function:script:Test-YumIsElevated -Value $realE; Set-Item function:script:Test-YumElevatedTaskCurrent -Value $realC; Set-Item function:script:Get-YumElevatedTask -Value $realT; Set-Item function:script:Update-YumConfigValue -Value $realU; Set-Item function:script:Set-YumElevationChoice -Value $realS
        $script:Yum.Config.Remove('ElevationChoicePending')
    }
    $mw=Get-FunctionText (Read-RepoFile 'UI\MainWindow.ps1') 'Start-YumElevated'
    Assert-That ($mw -match 'Complete-YumPendingElevationChoice') 'An administrator start finishes a saved choice.'
    $sd=Get-FunctionText (Read-RepoFile 'UI\Dialogs.ps1') 'Show-YumSettings'
    Assert-That ($sd -match 'Initialize-YumElevationRestart -Window \$window -Ui \$ui' -and $sd -match 'Update-YumElevationRestartButton -Ui \$u') 'Settings wires the button and updates it after Apply.'
}

# ---------------------------------------------------------------- TODO 185: messages without the tray icon; sharing
Test-Section 'Messages without the tray icon' {
    Assert-That ((Get-YumNoticeRoute -HasTray $true -Visible $false -Minimized $false -Active $false) -eq 'Balloon') 'Tray icon: its balloon.'
    Assert-That ((Get-YumNoticeRoute -HasTray $false -Visible $true -Minimized $false -Active $true) -eq 'Toast') 'No tray icon, YUMRAM open in front: a message inside YUMRAM.'
    foreach($c in @(@($true,$true,$false),@($true,$false,$false),@($false,$false,$false))){ Assert-That ((Get-YumNoticeRoute -HasTray $false -Visible $c[0] -Minimized $c[1] -Active $c[2]) -eq 'Keep') ('Minimised, behind a game or hidden: kept ({0}).' -f ($c -join ',')) }
    $realToast=${function:Show-YumToast}; $realFooter=${function:Set-YumFooter}; $keepTray=$script:Yum.TrayIcon; $keepWin=$script:Yum.Window
    try{
        Set-Item function:script:Show-YumToast -Value { param($Text,$Kind='Ok',$Seconds=3) $script:Toasts.Add(('{0}|{1}' -f $Kind,$Text)) }
        Set-Item function:script:Set-YumFooter -Value { param($Text) }
        $script:Toasts=New-Object System.Collections.Generic.List[string]
        $script:Yum.TrayIcon=$null; $script:Yum.Window=$null; $script:Yum['HeldNotices']=$null
        Show-YumTrayNotice -Title 'VPN stopped' -Text 'Your internet stays blocked.' -Warning
        Assert-That ($script:Toasts.Count -eq 0 -and $script:Yum['HeldNotices'].Count -eq 1) 'Hidden, no tray icon: the warning is kept, not dropped.'
        Show-YumTrayNotice -Title 'VPN stopped' -Text 'Still blocked.' -Warning
        Show-YumTrayNotice -Title 'Weekly clean' -Text 'Freed 2 GB.'
        Assert-That ($script:Yum['HeldNotices'].Count -eq 2) 'The same message is kept once (the newest).'
        $shown=Show-YumHeldNotices
        Assert-That ($shown -eq 'While YUMRAM was in the background: VPN stopped · Weekly clean' -and $script:Toasts[0] -like 'Warn|*') ('Shown when YUMRAM is opened, as a warning: {0}' -f $shown)
        Assert-That ((Show-YumHeldNotices) -eq '') 'Shown once.'
        $script:Toasts.Clear()
        $script:Yum.Window=[pscustomobject]@{IsVisible=$true;WindowState=[System.Windows.WindowState]::Normal;IsActive=$true}
        Show-YumTrayNotice -Title 'RAM is low' -Text 'Open What''s running.' -Warning
        Assert-That ($script:Toasts.Count -eq 1 -and $script:Toasts[0] -eq 'Warn|RAM is low: Open What''s running.') 'YUMRAM open in front: shown at once inside it.'
    } finally { Set-Item function:script:Show-YumToast -Value $realToast; Set-Item function:script:Set-YumFooter -Value $realFooter; $script:Yum.TrayIcon=$keepTray; $script:Yum.Window=$keepWin; $script:Yum['HeldNotices']=$null }
    Assert-That ($null -ne ('YumFlashNative' -as [type]) -and -not [YumFlashNative]::FlashUntilFront([IntPtr]::Zero)) 'The taskbar flash helper is there (it never takes the focus).'
    $tr=Get-FunctionText (Read-RepoFile 'UI\Tray.ps1') 'Show-YumTrayNotice'
    Assert-That ($tr -notmatch 'if\(\$null -eq \$script:Yum\.TrayIcon\)\{return\}' -and $tr -match 'Send-YumNoticeWithoutTray -Title') 'Show-YumTrayNotice no longer drops the message without a tray icon (Send-YumNoticeWithoutTray takes it).'
}
Test-Section 'Report a problem without a GitHub account' {
    $t=Get-YumReportText -Details ([pscustomobject]@{Version='9.9.9';Admin='Ask each time';Pc="Windows 11`nCPU";Log="line one`nline two"})
    Assert-That ($t -match 'YUMRAM version: 9\.9\.9' -and $t -match "Windows 11`r`nCPU" -and $t -match 'line two' -and $t -match 'What happened:') 'The report as plain text (version, PC, what happened, the last log lines).'
    $o=Get-FunctionText (Read-RepoFile 'Core\Report.ps1') 'Open-YumReportProblem'
    Assert-That ($o -match 'Set-Clipboard -Value \(Get-YumReportText' -and $o -match 'needs a free GitHub account') 'Report a problem copies the report and says plainly that GitHub needs an account.'
    Assert-That ((Read-RepoFile 'UI\Xaml\About.xaml') -match 'needs a free GitHub account') 'The About tile says so too.'
    # 5.28.9 (CEO): the e-mail route - no account; subject only, the cleaned report goes on the clipboard.
    Assert-That ((Get-YumReportMailUrl) -eq 'mailto:bmjsoftware@gmail.com?subject=YUMRAM%20problem%20report') 'E-mail a problem: addressed to bmjsoftware@gmail.com with the subject only (no body).'
    $em=Get-FunctionText (Read-RepoFile 'Core\Report.ps1') 'Open-YumReportEmail'
    Assert-That ($em -match 'Set-Clipboard -Value \(Get-YumReportText\)' -and $em -match 'Start-Process \(Get-YumReportMailUrl\)' -and $em -notmatch 'body=') 'E-mail a problem copies the cleaned report and opens the mail program.'
    Assert-That ((Read-RepoFile 'UI\Xaml\About.xaml') -match 'x:Name="EmailProblem"' -and (Read-RepoFile 'UI\Dialogs.ps1') -match "FindName\('EmailProblem'\).*Open-YumReportEmail" -and (Read-RepoFile 'UI\Tray.ps1') -match 'Open-YumReportEmail') 'The About page and the tray menu both have E-mail a problem.'
    Assert-That ((Read-RepoFile 'UI\CommunityDialog.ps1') -notmatch 'issues/new' -and (Read-RepoFile 'Core\Community.ps1') -notmatch 'github\.com/[^''"]*/issues') 'Sharing game results needs no account (it goes to YUMRAM''s results server, never a GitHub form).'
}

# ---------------------------------------------------------------- TODO 174: one plain message when something can't open
Test-Section 'Every page and window says it the same plain way' {
    $op=Get-FunctionText (Read-RepoFile 'UI\Shell.ps1') 'Show-YumOpenProblem'
    Assert-That ($op -match "couldn''t open\.' -f \`$What" -and $op -match "-Message 'Nothing was changed\.'" -and $op -match 'Show-YumProblem') 'One function: "<what> couldn''t open. Nothing was changed." with Try again and Copy details; the error goes to the log.'
    $all=''; foreach($fi in Get-ChildItem -LiteralPath (Join-Path $repoRoot 'UI') -Filter '*.ps1'){ $all+=[IO.File]::ReadAllText($fi.FullName) }
    Assert-That ($all -notmatch 'could not be opened\.`n`n\{0\}') 'No page shows "could not be opened" followed by the error''s own text any more.'
    $raw=[regex]::Matches($all,'(?:Text=|Show-YumMessage -Message )\(?[''"][^''"]*[''"]\s*(?:-f|\+)\s*\$_\.Exception\.Message')
    Assert-That ($raw.Count -eq 0) ('No error''s own text is put on screen: ' + (($raw | ForEach-Object { $_.Value }) -join ' | '))
    $calls=[regex]::Matches($all,'Show-YumOpenProblem -What ''[^\n]*?-OnRetry \{ (?:param\(\$\w+\) )?(?<fn>[A-Z][a-z]+-Yum\w+)')
    Assert-That ($calls.Count -ge 14) ('The pages and windows use it ({0} found).' -f $calls.Count)
    foreach($c in $calls){ $fn=$c.Groups['fn'].Value; Assert-That ($all -match ('function {0} \{{' -f [regex]::Escape($fn))) ('Try again opens a real function: {0}' -f $fn) }
}
# ---------------------------------------------------------------- TODO 194: Esc and the keyboard
Test-Section 'Esc closes the info and sharing windows' {
    $w=New-Object System.Windows.Window; $w.WindowStartupLocation='Manual'; $w.Left=-20000; $w.Top=-20000; $w.Width=200; $w.Height=100; $w.ShowInTaskbar=$false; $w.ShowActivated=$false
    $script:Closed=$false; $w.Add_Closed({ $script:Closed=$true })
    Enable-YumEscapeClose -Window $w
    $w.Show()
    try{
        $src=[System.Windows.PresentationSource]::FromVisual($w)
        $a=New-Object System.Windows.Input.KeyEventArgs([System.Windows.Input.Keyboard]::PrimaryDevice,$src,0,[System.Windows.Input.Key]::A); $a.RoutedEvent=[System.Windows.Input.Keyboard]::KeyDownEvent; $w.RaiseEvent($a)
        Assert-That (-not $script:Closed) 'Another key leaves it open.'
        $k=New-Object System.Windows.Input.KeyEventArgs([System.Windows.Input.Keyboard]::PrimaryDevice,$src,0,[System.Windows.Input.Key]::Escape); $k.RoutedEvent=[System.Windows.Input.Keyboard]::KeyDownEvent; $w.RaiseEvent($k)
        Assert-That ($script:Closed -and $k.Handled) 'Esc closes it.'
    } finally { if(-not $script:Closed){ $w.Close() } }
    Assert-That ((Get-FunctionText (Read-RepoFile 'UI\Dialogs.ps1') 'Show-YumInfoWindow') -match 'Enable-YumEscapeClose -Window \$window') 'The info window closes with Esc.'
    Assert-That ((Get-FunctionText (Read-RepoFile 'UI\CommunityDialog.ps1') 'Show-YumCommunityShareDialog') -match 'Enable-YumEscapeClose -Window \$w') 'The sharing window closes with Esc.'
}
Test-Section 'Organize menu from the keyboard' {
    $K=[System.Windows.Input.Key]; $M=[System.Windows.Input.ModifierKeys]
    Assert-That ((Test-YumMenuKey -Key $K::Apps) -and (Test-YumMenuKey -Key $K::F10 -Modifiers $M::Shift) -and (Test-YumMenuKey -Key $K::System -SystemKey $K::F10 -Modifiers $M::Shift)) 'The Menu key and Shift+F10 open it.'
    Assert-That (-not (Test-YumMenuKey -Key $K::F10) -and -not (Test-YumMenuKey -Key $K::System -SystemKey $K::F10) -and -not (Test-YumMenuKey -Key $K::A -Modifiers $M::Shift)) 'F10 alone or another key does not.'
    $d=Read-RepoFile 'UI\Dialogs.ps1'; $cm=Get-FunctionText $d 'Add-YumOrganizationContextMenu'
    Assert-That ($cm -match 'Add_PreviewKeyDown' -and $cm -match 'Test-YumMenuKey' -and $cm -match 'ContainerFromItem' -and $cm -match '-Below') 'The list opens the menu for the selected item from the keyboard, under that item.'
    Assert-That ((Get-FunctionText $d 'Show-YumIntelligence') -match 'Add-YumOrganizeButton -ListView \$state\.ListView -State \$state -NextTo \$state\.RefreshView') 'What''s on my PC gets the Organize button.'
}
Test-Section 'Organize button' {
    $g=New-Object System.Windows.Controls.Grid
    for($i=0;$i -lt 5;$i++){ [void]$g.ColumnDefinitions.Add((New-Object System.Windows.Controls.ColumnDefinition)) }
    $refresh=New-Object System.Windows.Controls.Button; $refresh.Content='Identify all again'; [System.Windows.Controls.Grid]::SetColumn($refresh,4); [void]$g.Children.Add($refresh)
    $count=New-Object System.Windows.Controls.TextBlock; [System.Windows.Controls.Grid]::SetColumn($count,3); [void]$g.Children.Add($count)
    $lv=New-Object System.Windows.Controls.ListView
    $b=Add-YumOrganizeButton -ListView $lv -State @{ListView=$lv} -NextTo $refresh
    Assert-That ($null -ne $b -and [string]$b.Content -eq ('Organize'+[char]0x2026) -and [System.Windows.Controls.Grid]::GetColumn($b) -eq 4 -and [System.Windows.Controls.Grid]::GetColumn($refresh) -eq 5 -and [System.Windows.Controls.Grid]::GetColumn($count) -eq 3 -and $g.ColumnDefinitions.Count -eq 6) 'An "Organize…" button sits just before the list''s own button.'
    Assert-That (-not $b.IsEnabled) 'Nothing selected: it is off.'
    $item=[pscustomobject]@{Name='x';Key='k'}; [void]$lv.Items.Add($item); $lv.SelectedItem=$item
    Assert-That ($b.IsEnabled -and [System.Windows.Automation.AutomationProperties]::GetName($b) -eq 'Organize the selected item') 'An item selected: it is on, with a name screen readers read.'
}

Test-Section 'Organize menu names (C6)' {
    # The menu shows the page's own words; the stored keys stay the code names.
    $codeNames=@('Review Queue','Unknown / Quarantine','Unknown / Quarantine for Review','Identified Applications','User Background Apps','Games / Gaming','Drivers / Hardware','Startup Inventory','Organize / Classify','Clear Manual Organization')
    $d=Read-RepoFile 'UI\Dialogs.ps1'; $menuFn=Get-FunctionText $d 'Show-YumOrganizationMenuForItem'
    $labels=New-Object System.Collections.Generic.List[string]
    foreach($m in [regex]::Matches($menuFn,"\.Header='([^']*)'")){ $labels.Add($m.Groups[1].Value) }
    if(Get-Command Get-YumOrganizeChoices -ErrorAction SilentlyContinue){
        $ch=@(Get-YumOrganizeChoices)
        foreach($c in $ch){ $labels.Add([string]$c.Label) }
        Assert-That ($ch.Count -eq 8 -and @($ch | Where-Object { $_.Category -eq 'Review Queue' -and $_.Label -eq 'Not looked up yet' }).Count -eq 1 -and @($ch | Where-Object { $_.Placement -eq 'Unknown / Quarantine for Review' }).Count -eq 1) 'The stored keys stay the same; Review Queue reads "Not looked up yet" like the rest of the page.'
        Assert-That ($menuFn -match '\$mi\.Header=\[string\]\$entry\.Label' -and $menuFn -match 'Category=\$entry\.Category;Placement=\$entry\.Placement;Action=\$entry\.Action') 'The menu shows Label and saves the keys.'
    } else {
        foreach($m in [regex]::Matches($menuFn,"@\('([^']*)','[^']*','[^']*'\)")){ $labels.Add($m.Groups[1].Value) }
    }
    $bad=@($labels | Where-Object { $codeNames -contains $_ })
    Assert-That ($labels.Count -ge 10 -and $bad.Count -eq 0) ('No menu label is a code name (found: {0}).' -f ($bad -join ', '))
    Assert-That ((Get-YumOrganizeLabel -Category 'Unknown / Quarantine for Review') -eq 'Not identified' -and (Get-YumOrganizeLabel -Category 'Security') -eq 'Security program') 'Saved choices are shown by the same names.'
    Assert-That ($d -cnotmatch "MANUAL ORGANIZATION SAVED|Organization restored: |'SAVED |RESET |is back in Review Queue" -and $d -match "foreach\(\`$item in @\(\`$State\.ManualCategory\.Items\)\)\{\`$c=Get-YumComboItemKey \`$item") '"Your decision" and its messages use the same names; the list is read by its keys.'
}

if($script:Fails.Count){ throw ("FAIL ({0}):`n - {1}" -f $script:Fails.Count,($script:Fails -join "`n - ")) }
'WarningFixButtonsTest passed.'
