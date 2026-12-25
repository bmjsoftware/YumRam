#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (D-048, D-065): nobody is left without a word when an update didn't finish or YUMRAM.exe is gone.
#  1. YUMRAM.exe missing: seen in YUMRAM's own folder only; after two looks a box on the Overview and one message near the clock.
#  2. Closing by hand asks first then; the Health check has a line.
#  3. An update that never landed is said at the next start after one try, once, and never together with another note on it.
# In made-up folders and with the real page, which is never shown; nothing of YUMRAM on this PC is read or changed.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$script:tray=New-Object Collections.ArrayList; $script:logged=New-Object Collections.ArrayList
function Show-YumTrayNotice { param([string]$Title,[string]$Text,[switch]$Warning,[string]$OnClick='') [void]$script:tray.Add([pscustomobject]@{Title=$Title;Text=$Text;OnClick=$OnClick}) }
function Write-YumLog { param([string]$Message) [void]$script:logged.Add($Message) }
$blames='(?i)(Windows Security|Defender|antivirus) (has )?(removed|deleted|took|blocked|quarantined)'
$t=Join-Path $env:TEMP ('yum-untold-'+[guid]::NewGuid().ToString('N')); $inst=Join-Path $t 'YUMRAM'; New-Item -ItemType Directory "$inst\App","$inst\Launcher" -Force | Out-Null
[IO.File]::WriteAllText("$inst\App\YUMRAM.ps1",'# app')
$exe="$inst\YUMRAM.exe"; $put={ [IO.File]::WriteAllText($exe,'made up') }
[xml]$x=Read-YumXamlText -Path (Join-Path $repoRoot 'UI\Xaml\MainWindow.xaml'); $page=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $x))
$oldDir=$script:Yum.ConfigDirectory; $oldFile=$script:Yum.ConfigFile; $oldUi=$script:Yum['Ui']; $oldVer=$script:Yum.Config['Version']; $oldWin=$script:Yum['Window']; $oldIcon=$script:Yum['TrayIcon']; $oldKey=$script:Yum['TrayLastKey']
try{
    $script:Yum['InstallRoot']=$inst; $script:Yum.ConfigDirectory=$inst
    $script:Yum['Ui']=[ordered]@{}; foreach($n in 'ExeBanner','UnfinishedBanner','UnfinishedTitle','UnfinishedText','UnfinishedOk'){ $script:Yum.Ui[$n]=$page.FindName($n); Assert-That ($null -ne $script:Yum.Ui[$n]) "The page has $n." }
    $shown={ param([string]$Name) [string]$script:Yum.Ui[$Name].Visibility -eq 'Visible' }
    $words={ param($Panel) (@($Panel.Children | ForEach-Object { (New-Object System.Windows.Documents.TextRange $_.ContentStart,$_.ContentEnd).Text }) -join "`n") }
    Assert-That (-not (& $shown 'ExeBanner') -and -not (& $shown 'UnfinishedBanner')) 'Both boxes are hidden at the start.'

    # ---- 1. the look
    Assert-That (Test-YumOwnExeMissing) 'YUMRAM.exe is gone from the folder: seen.'
    & $put; Assert-That (-not (Test-YumOwnExeMissing)) 'YUMRAM.exe is there: nothing to say.'
    Remove-Item -LiteralPath $exe
    Assert-That (-not (Test-YumOwnExeMissing -Root "$t\not there")) 'A folder that can''t be reached is no answer.'
    [IO.File]::WriteAllText("$inst\Launcher\YumramLauncher.cs",'// source'); Assert-That (-not (Test-YumOwnExeMissing)) 'A copy of the source code never had a YUMRAM.exe.'; Remove-Item "$inst\Launcher\YumramLauncher.cs"
    $at=[datetime]'2026-12-24T10:00:00'
    Invoke-YumOwnExeWatch -Now $at; Invoke-YumOwnExeWatch -Now $at.AddSeconds(10)
    Assert-That ([int]$script:Yum['OwnExeGone'] -eq 0) 'The first look comes 20 seconds after the start.'
    Invoke-YumOwnExeWatch -Now $at.AddSeconds(21)
    Assert-That ($script:tray.Count -eq 0 -and -not (& $shown 'ExeBanner')) 'One look alone says nothing: the file may just be being replaced.'
    Invoke-YumOwnExeWatch -Now $at.AddSeconds(52)
    Assert-That ((& $shown 'ExeBanner') -and $script:tray.Count -eq 1 -and $script:tray[0].OnClick -eq 'overview') 'After the second look: the box, and one message near the clock that opens the Overview.'
    foreach($s in 90,150,600){ Invoke-YumOwnExeWatch -Now $at.AddSeconds($s) }
    Assert-That ((& $shown 'ExeBanner') -and $script:tray.Count -eq 1 -and @($script:logged | Where-Object { $_ -match 'YUMRAM\.exe is missing' }).Count -eq 1) 'The box stays; the message and the log line come once.'
    # The text of the icon near the clock (a stand-in icon; its picture isn't redrawn while the number stays the same).
    $script:Yum['TrayIcon']=[pscustomobject]@{Text='';Icon=$null}; $script:Yum['TrayLastKey']='50|'+[string](Get-YumTrayLevel -Percent 50)
    Update-YumTray -Percent 50 -AvailableGB 8; Assert-That ($script:Yum['TrayIcon'].Text -eq 'YUMRAM.exe is missing - 50% RAM used') ('The icon says it: {0}' -f $script:Yum['TrayIcon'].Text)
    & $put; Invoke-YumOwnExeWatch -Now $at.AddSeconds(640); Assert-That (-not (& $shown 'ExeBanner')) 'The file is back: the box goes.'
    Update-YumTray -Percent 50 -AvailableGB 8; Assert-That ($script:Yum['TrayIcon'].Text -match '^YUMRAM: 50% used') 'And the icon says the usual.'; $script:Yum['TrayIcon']=$oldIcon
    Remove-Item -LiteralPath $exe; Invoke-YumOwnExeWatch -Now $at.AddSeconds(680); Assert-That (-not (& $shown 'ExeBanner')) 'Gone again: again two looks.'
    Invoke-YumOwnExeWatch -Now $at.AddSeconds(720); Assert-That ((& $shown 'ExeBanner') -and $script:tray.Count -eq 2) 'Back and gone again: said again.'
    $w=& $words $script:Yum.Ui.ExeBanner.Child
    foreach($s in "YUMRAM.exe is missing from YUMRAM's folder.","YUMRAM keeps running until you close it. After that, it can't be opened from its icon.",'under "Protection history"',"If there is one: leave Windows Security on, don't press Allow, and don't restore anything.","If there is none: run YUMRAM's setup again. It puts the file back and keeps your settings."){ Assert-That ($w.Contains($s)) "The box says: $s  (it reads: $w)" }
    Assert-That ($w -notmatch $blames) 'The box names nobody as a fact.'
    Assert-That ($script:tray[0].Text.Length -le 250 -and $script:tray[0].Title -eq 'YUMRAM.exe is missing' -and $script:tray[0].Text -match 'can''t be opened from its icon\. Click to see what to do\.$' -and $script:tray[0].Text -notmatch $blames) 'The message fits.'

    # ---- 2. closing by hand, and the Health check
    $script:asked=''
    Assert-That (-not (Confirm-YumExitWithoutExe -Ask { param($q) $script:asked=$q; $false }) -and $script:asked -match 'can''t be opened from its icon after you close it\. Close it anyway\?') 'Missing: closing asks first, and "Keep it open" keeps it open.'
    Assert-That (Confirm-YumExitWithoutExe -Ask { param($q) $true }) '"Close anyway" closes.'
    $trayText=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Tray.ps1')); Assert-That ($trayText -match "-OkText 'Close anyway' -CancelText 'Keep it open' -Warning -DefaultCancel") '"Keep it open" is the default button.'
    $ast=[Management.Automation.Language.Parser]::ParseInput([IO.File]::ReadAllText((Join-Path $repoRoot 'Core\HealthCheck.ps1')),[ref]$null,[ref]$null)
    $cmd=@($ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.CommandElements.Count -eq 3 -and $n.CommandElements[0].Extent.Text -eq '$add' -and $n.CommandElements[1].Extent.Text -eq "'YUMRAM itself'" },$true))
    Assert-That ($cmd.Count -eq 1) 'The Health check has the step.'
    $step=[scriptblock]::Create($cmd[0].CommandElements[2].ScriptBlock.EndBlock.Extent.Text)
    $rows=@(& $step); Assert-That ($rows.Count -eq 1 -and $rows[0].State -eq 'Bad' -and $rows[0].StateText -eq 'Missing' -and $rows[0].Name -eq 'YUMRAM''s own program file') 'Missing: one line that says so.'
    & $put; Assert-That (@(& $step).Count -eq 0 -and (Confirm-YumExitWithoutExe -Ask { param($q) throw 'asked' })) 'There: no line and no question.'

    # ---- 3. an update that never landed
    $script:Yum.Config['Version']='5.29.3'; $script:tray.Clear(); $script:Yum['StartNote']=$null
    $p=Get-YumUpdateAttemptsPath; Assert-That ($p -eq "$inst\update-attempts.json") 'The made-up folder is used.'
    $start=(Get-Date).AddMinutes(-3); $ago={ param([int]$Minutes) $a=Get-Content -LiteralPath $p -Raw | ConvertFrom-Json; $a.Last=(Get-Date).AddMinutes(-$Minutes).ToString('o'); ($a | ConvertTo-Json) | Set-Content -LiteralPath $p -Encoding UTF8 }
    $next={ $script:Yum['UnfinishedNext']=$null; $script:tray.Clear(); Show-YumOverviewBox -Name 'UnfinishedBanner' -On $false; Invoke-YumUnfinishedUpdateWatch -Started $start }   # the next start
    $said={ (& $shown 'UnfinishedBanner') -and $script:tray.Count -eq 1 }; $quiet={ -not (& $shown 'UnfinishedBanner') -and $script:tray.Count -eq 0 }
    $script:Yum['Window']=[pscustomobject]@{IsVisible=$false;WindowState='Normal'}
    & $next; Assert-That ((& $quiet) -and (Get-YumUnfinishedUpdate -Started $start) -eq '') 'No try: nothing to say.'
    Add-YumUpdateAttempt -Version '5.29.4'
    Assert-That ((Get-YumUnfinishedUpdate -Started $start) -eq '') 'A try of this YUMRAM itself is not over yet.'
    Assert-That ((Get-YumUnfinishedUpdate -Started (Get-Date).AddSeconds(5)) -eq '') 'A try of seconds ago can still be running.'
    & $ago 5; Assert-That ((Get-YumUnfinishedUpdate -Started $start) -eq '5.29.4') 'One try of an earlier YUMRAM that never landed is found.'
    & $next; Assert-That (& $said) 'Said at the next start after ONE try.'
    $u=$script:Yum.Ui; Assert-That ($u.UnfinishedTitle.Text -eq 'The update to YUMRAM 5.29.4 didn''t finish.' -and $u.UnfinishedText.Text -match '^You still have version 5\.29\.3, and your settings are unchanged\.' -and $u.UnfinishedText.Text -match 'tell us the name it shows\.$' -and $u.UnfinishedText.Text -notmatch $blames) 'With both versions, and nobody named as a fact.'
    Assert-That ($script:tray[0].Text.Length -le 250 -and $script:tray[0].OnClick -eq 'overview' -and $script:tray[0].Title -eq 'The last update didn''t finish') 'The message fits and opens the Overview.'
    & $next; Assert-That (& $quiet) 'The start after that says nothing.'
    Assert-That ([int](Get-YumUpdateAttempts).Count -eq 1) 'The count stays: one failed try is tried again.'
    Add-YumUpdateAttempt -Version '5.29.4'; & $ago 5; & $next; Assert-That ((& $said) -and [int](Get-YumUpdateAttempts).Count -eq 2) 'A second try is counted and said again.'
    Add-YumUpdateAttempt -Version '5.29.4'; & $ago 5; $script:Yum['StartNote']='The last update was interrupted, so YUMRAM went back to version 5.29.3.'; & $next
    Assert-That ((& $quiet) -and (Get-YumUnfinishedUpdate -Started $start) -eq '') 'YUMRAM.exe already put a half update right and said so: not twice.'
    $script:Yum['StartNote']=$null; Add-YumUpdateAttempt -Version '5.29.4'; Set-YumUnfinishedUpdateTold; & $ago 5; & $next; Assert-That (& $quiet) 'What was said is not said again.'
    $script:Yum['Window']=[pscustomobject]@{IsVisible=$true;WindowState='Normal'}; Add-YumUpdateAttempt -Version '5.29.4'; & $ago 5; & $next
    Assert-That ((& $shown 'UnfinishedBanner') -and $script:tray.Count -eq 0) 'With the window open the box is enough.'
    $script:Yum['Window']=[pscustomobject]@{IsVisible=$true;WindowState='Minimized'}; Add-YumUpdateAttempt -Version '5.29.4'; & $ago 5; & $next; Assert-That (& $said) 'Minimized, the message comes too.'
    Add-YumUpdateAttempt -Version '5.29.4'; & $ago 5; $script:Yum.Config['Version']='5.29.4'; & $next
    Assert-That ((& $quiet) -and -not (Test-Path -LiteralPath $p)) 'After an update that worked nothing is said.'
    # A failure YUMRAM said itself, while it stayed open.
    $script:Yum.Config['Version']='5.29.3'; New-Item -ItemType Directory "$t\staged" | Out-Null; [IO.File]::WriteAllText("$t\staged\VERSION",'5.29.4')
    Register-YumUpdaterFailure -Staging "$t\staged" -Message 'Windows security stopped it.'; & $ago 5; & $next; Assert-That (& $quiet) 'Said when it happened: not again at the next start.'
    # The updater's own note is for versions before 5.29.3; any other note is shown as before.
    $note="$inst\config-reset-notice.txt"; $oldRoot=$script:DataRoot; $script:DataRoot=$inst   # the start reads its files from there
    foreach($c in @("The last update didn't finish. You still have the version you had before.",$true,''),@("The last update didn't finish. You still have the version you had before.",$false,'shown'),@('Your settings file was damaged.',$true,'shown')){
        [IO.File]::WriteAllText($note,$c[0]); if($c[1]){ Add-YumUpdateAttempt -Version '5.29.4' }elseif(Test-Path -LiteralPath $p){ Remove-Item -LiteralPath $p }
        try{ Initialize-YumConfig }finally{ $script:Yum.Config.Logging=$false }; Assert-That ([string]$script:Yum.ConfigDirectory -eq $inst) 'The start reads the made-up folder.'
        Assert-That ([bool][string]$script:Yum['ConfigResetNotice'] -eq [bool]$c[2] -and [string]$script:Yum['StartNote'] -eq $c[0]) ('"{0}", a try is written down {1}' -f $c[0],$c[1])
    }

    $script:DataRoot=$oldRoot

    # ---- 4. all of it is wired in
    $mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1'))
    Assert-That ($mw -match 'try\{ Invoke-YumOwnExeWatch \}' -and $mw -match 'try\{ Invoke-YumUnfinishedUpdateWatch \}' -and $mw -match '-and \(Confirm-YumExitWithoutExe\)\)\)\{ \$e\.Cancel=\$true \}' -and $mw -match "'ExeBanner','UnfinishedBanner'" -and $mw -match 'UnfinishedOk\.Add_Click') 'The window looks, shows both boxes, and asks before it closes.'
    # No question when it isn't the person who closes: the setup, the uninstaller, going back and an update end in Exit-YumApp, and Windows' own shutdown message sets the same mark.
    Assert-That ($mw -match "elseif\(-not \[bool\]\`$script:Yum\['ExitRequested'\] -and -not \(" -and $mw -match "\`$msg -eq 0x11 -or \`$msg -eq 0x16\)\{ \`$script:Yum\['ExitRequested'\]=\`$true" -and $trayText -match "(?s)function Exit-YumApp \{.*?\`$script:Yum\['ExitRequested'\]=\`$true") 'Asked by a program or by Windows: no question.'
    Assert-That ($trayText -match "elseif\(\`$what -eq 'overview'\)\{ Open-YumPage -Key 'Overview' \}") 'A click on the message opens the Overview.'
}finally{
    $script:Yum.ConfigDirectory=$oldDir; $script:Yum.ConfigFile=$oldFile; $script:Yum['Ui']=$oldUi; $script:Yum.Config['Version']=$oldVer; $script:Yum['InstallRoot']=$null; $script:Yum['Window']=$oldWin; $script:Yum['TrayIcon']=$oldIcon; $script:Yum['TrayLastKey']=$oldKey; $script:Yum['OwnExeGone']=0
    try{ $page.Close() }catch{}
    Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host 'UntoldUpdateTest passed.'
