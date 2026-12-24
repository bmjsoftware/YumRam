#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (D-041, rule b): every check is broken here on purpose, one source at a time, and must then say "not checked".
#  1. Health check: each step of the report is in the list below with what it reads. A new step without an entry fails.
#  2. Security: each line that could not be read stays on the page and says so; the threat check names what it missed.
#  3. The headlines and cards of the Security page, and the status line of Startup apps, never look fine then.
#  4. A list of devices that Windows did not give is not "no Bluetooth on this PC".
# Read-only: Windows' own commands are replaced inside this test by ones that fail; nothing on the PC is changed.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
$bad=New-Object System.Collections.Generic.List[string]

# A stand-in that fails, for as long as $Do runs. $With: other stand-ins (name -> code).
function Invoke-Broken {
    param([string[]]$Source,[scriptblock]$Do,[hashtable]$With=@{})
    $old=@{}; $all=@{}; foreach($n in $Source){ $all[$n]=[scriptblock]::Create("throw 'broken on purpose: $n'") }; foreach($n in $With.Keys){ $all[$n]=$With[$n] }
    foreach($n in $all.Keys){ $old[$n]=$(if(Test-Path "function:\$n"){ (Get-Item "function:\$n").ScriptBlock }else{ $null }); Set-Item "function:script:$n" -Value $all[$n] }
    try{ @(& $Do) }finally{ foreach($n in $all.Keys){ if($null -ne $old[$n]){ Set-Item "function:script:$n" -Value $old[$n] }else{ Remove-Item "function:\$n" -ErrorAction SilentlyContinue } } }
}
$isNo={ param($r) $null -ne $r.PSObject.Properties['NotMade'] -and [bool]$r.NotMade }

# ---- 1. The report, step by step
$ast=[Management.Automation.Language.Parser]::ParseInput([IO.File]::ReadAllText((Join-Path $repoRoot 'Core\HealthCheck.ps1')),[ref]$null,[ref]$null)
$steps=@{}
foreach($c in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.InvocationOperator -eq 'Ampersand' -and $n.CommandElements.Count -eq 3 -and $n.CommandElements[0].Extent.Text -eq '$add' },$true)){ $steps[[string]$c.CommandElements[1].Value]=$c.CommandElements[2].ScriptBlock.GetScriptBlock() }
Assert-That ($steps.Count -ge 16) ('Steps found in the report: {0}' -f $steps.Count)
$fwOn={ @([pscustomobject]@{Name='Private';Enabled=$true},[pscustomobject]@{Name='Public';Enabled=$true}) }
$breaks=@(
    @{Step='Protection';Source='Get-NetFirewallProfile'}, @{Step='Protection';Source='Get-Service';With=@{'Get-NetFirewallProfile'=$fwOn}}, @{Step='Protection';Source='Get-ItemProperty'}, @{Step='Protection';Source='Get-HotFix'}, @{Step='Protection';Source='Get-YumSecurityChecks'}
    @{Step='Threat check';Source='Get-ScheduledTask'}, @{Step='Threat check';Source='Get-CimInstance'}, @{Step='Threat check';Source='Get-ItemProperty'}, @{Step='Threat check';Source='Get-YumThreatFindings'}
    @{Step='Virus scan';Source='Get-YumOwnScanState'}
    @{Step='Program updates';Source='Get-YumOutdatedApps'}, @{Step='Drivers and firmware';Source='Get-YumWindowsUpdateOffers'}
    @{Step='Restart';Source='Get-CimInstance';With=@{'Test-YumRestartPending'={ $false }}}
    @{Step='Drives';Source='Get-PhysicalDisk'}
    @{Step='Junk files';Source='Get-YumDiskJunkCategories'}, @{Step='Junk files';Source='';With=@{'Measure-YumDiskJunk'={ }}}
    @{Step='Free space';Source='Get-YumLocalDrives'}
    @{Step='Startup apps';Source='Get-ScheduledTask'}, @{Step='Startup apps';Source='Get-ChildItem'}
    @{Step='Windows bloat';Source='Get-AppxPackage'}
    @{Step='Idle services and programs';Source='Get-CimInstance'}, @{Step='Idle services and programs';Source='Get-Process'}
    @{Step='Network';Source='Get-YumNetworkPlace'}
)
# These say nothing at all without an answer, and why that is right:
$silent=@{
    'Battery'='no answer and no battery look the same in Windows'' report; a PC without a battery must not get a line'
    'Start-up speed'='YUMRAM''s own timing; there is none until Windows has started once with YUMRAM'
    'YUMRAM itself'='speaks only when YUMRAM.exe is gone from a folder that can be read, and never says that all is well'
    'Installed programs'='speaks only when it finds a broken entry, and never says that all is well'
}
$listed=@(@($breaks | ForEach-Object { $_.Step })+@($silent.Keys) | Select-Object -Unique)
foreach($n in $steps.Keys){ if($listed -notcontains $n){ $bad.Add(('Health check: the step "{0}" has no entry in this test. Say what it reads, so it can be broken.' -f $n)) } }
foreach($n in $listed){ if(-not $steps.ContainsKey($n)){ $bad.Add(('Health check: "{0}" is in this test but not in the report.' -f $n)) } }
foreach($b in $breaks){
    if(-not $steps.ContainsKey($b.Step)){ continue }
    $with=$(if($b.ContainsKey('With')){ $b.With }else{ @{} }); $rows=@(); $threw=$false
    try{ $rows=@(Invoke-Broken -Source @($b.Source | Where-Object { $_ }) -With $with -Do $steps[$b.Step] | Where-Object { $null -ne $_ }) }catch{ $threw=$true }   # the report turns that into "not checked"
    $what='{0} without {1}' -f $b.Step,$(if($b.Source){$b.Source}else{'an answer'})
    if($threw){ "  $what`: not checked"; continue }
    if(-not @($rows | Where-Object { & $isNo $_ }).Count){ $bad.Add(('{0}: no line says so. It shows: {1}' -f $what,$(if($rows.Count){ ($rows | ForEach-Object { '[{0}] {1}' -f $_.State,$_.Name }) -join ' / ' }else{'nothing'}))) }
    if(@($rows | Where-Object { $_.State -eq 'Good' }).Count){ $bad.Add(('{0}: still says "{1}".' -f $what,(@($rows | Where-Object { $_.State -eq 'Good' })[0].Name))) }
    "  $what`: $(@($rows | Where-Object { & $isNo $_ } | ForEach-Object { $_.Name }) -join ' / ')"
}
# A threat list whose date can't be read is not a fresh one.
$v=@(Invoke-Broken -Source @() -With @{'Get-YumOwnScanState'={ [pscustomobject]@{LastScan=(Get-Date);Found=0} };'Get-YumThreatDbInfo'={ [pscustomobject]@{Version='1';Built='not a date'} }} -Do $steps['Virus scan'])
if($v.Count -ne 1 -or $v[0].State -eq 'Good'){ $bad.Add('Virus scan: a threat list without a readable date counts as fine.') }
'Health check: done'

# ---- 2. Security: the line stays and says so
foreach($c in @('Get-NetFirewallProfile','Firewall'),@('Get-ItemProperty','Administrator prompts (UAC)'),@('Get-ItemProperty','Secure Boot'),@('Get-ItemProperty','Remote Desktop'),@('Get-HotFix','Windows updates')){
    $r=@(Invoke-Broken -Source $c[0] -Do { Get-YumSecurityChecks } | Where-Object { $_.Name -eq $c[1] })
    if($r.Count -ne 1 -or -not (& $isNo $r[0]) -or $r[0].State -ne 'Info'){ $bad.Add(('Security: "{0}" without {1} does not say "not checked".' -f $c[1],$c[0])) }
}
# The firewall's service is stopped: that is an answer, also when the firewall's own list can't be read.
foreach($off in @{'Get-Service'={ [pscustomobject]@{Status='Stopped'} };'Get-NetFirewallProfile'=$fwOn},@{'Get-Service'={ [pscustomobject]@{Status='Stopped'} };'Get-NetFirewallProfile'={ throw 'broken on purpose' }}){
    $r=@(Invoke-Broken -Source @() -With $off -Do { Get-YumSecurityChecks } | Where-Object { $_.Name -eq 'Firewall' })
    if($r.Count -ne 1 -or $r[0].State -ne 'Bad' -or $r[0].Text -notmatch '^Not running'){ $bad.Add('Security: the firewall''s service is stopped, and its line is not red.') }
}
$t=@(Invoke-Broken -Source 'Get-ScheduledTask','Get-CimInstance','Get-ItemProperty' -Do { Get-YumThreatFindings } | Where-Object { $_.Severity -eq 'Unread' })
if($t.Count -ne 1){ $bad.Add('Threat check: no line for what could not be read.') }else{
    foreach($w in 'programs that start with Windows','scheduled tasks','services','hidden WMI triggers','proxy settings','browser policies'){ if($t[0].What -notmatch [regex]::Escape($w)){ $bad.Add("Threat check: does not name '$w'.") } }
    $row=ConvertTo-YumThreatRow $t[0]; if(-not (& $isNo $row) -or $row.State -ne 'Info' -or $row.Name -match 'nothing suspicious'){ $bad.Add('Threat check: its line on the page is wrong.') }
}
$e=@(Invoke-Broken -Source 'Get-NetTCPConnection' -Do { Get-YumNetworkExposureRows }); if($e.Count -ne 1 -or -not (& $isNo $e[0])){ $bad.Add('Open connections: nothing says "not checked".') }
$p=@(Invoke-Broken -Source 'Get-ChildItem' -Do { Get-YumPrivacyRows }); if($p.Count -ne 3 -or @($p | Where-Object { -not (& $isNo $_) }).Count){ $bad.Add('Camera, microphone, location: not all three say "not checked".') }
$pu=New-Object Collections.Generic.List[string]; [void]@(Invoke-Broken -Source 'Get-ChildItem' -Do { Get-YumPrivacyAccess -Capability 'webcam' -Unread $pu }); if($pu.Count -ne 1 -or $pu[0] -ne 'webcam'){ $bad.Add('Camera: the record that could not be read is not named.') }
'Security: done'

# ---- 3. Headlines
$ui=@{}; foreach($n in 'SumState','SumFix','HeroIcon','Details','SumThreat','AreaProtectionValue','AreaPrivacyValue','AreaBrowsersValue'){ $ui[$n]=New-Object Windows.Controls.TextBlock }; $ui.Items=New-Object Windows.Controls.ListView
$fw=New-YumSecurityRow 'Protection' 'Firewall' 'Good' 'On'; $no=New-YumSecurityRow 'Protection' 'Firewall' 'Info' 'Not checked' -NotMade; $look=New-YumSecurityRow 'Windows' 'Disk encryption' 'Warning' 'Off'
$unread=ConvertTo-YumThreatRow ([pscustomobject]@{Severity='Unread';Where='Not checked';What='services';Why='';Path=''}); $low=New-YumSecurityRow 'Threat check' 'Low one' 'Info' 'x'
$draw={ param($Checks,$Threats) $s=@{Mode='Security';Ui=$ui;Checks=@($Checks);Guard=@();Exposure=@();Threats=@($Threats);Ext=@();ClamFound=@();Quarantine=@();ClamLeft=@();Privacy=@();ThreatDone=$true;ExtDone=$true;Busy=$false;Message='';Jobs=0}; Update-YumSecurityList -State $s; $ui.SumState.Text+' | '+$ui.SumFix.Text+' | '+$ui.AreaProtectionValue.Text+' | '+$ui.SumThreat.Text+' | '+$ui.Details.Text }
$undoRow=${function:Get-YumDefenderUndoRow}; function Get-YumDefenderUndoRow { }
try{
    $x=& $draw $fw @(); if($x -notmatch '^Your PC is protected' -or $x -notmatch 'All on' -or $x -match 'no answer|not checked'){ $bad.Add("Everything answered: $x") }
    $x=& $draw $no @(); if($x -match 'is protected|All on|are on,' -or $x -notmatch 'not everything was checked' -or $x -notmatch '1 check gave no answer' -or $x -notmatch '1 not checked'){ $bad.Add("Firewall unread: $x") }
    $x=& $draw $fw $unread; if($x -match 'is protected|Nothing found|low-risk|nothing suspicious|found nothing' -or $x -notmatch 'Only partly checked' -or $x -notmatch 'only partly done'){ $bad.Add("Threat check unread: $x") }
    $x=& $draw @($no,$look) @(); if($x -match '(?i)protected' -or $x -notmatch '^A few things to look at' -or $x -notmatch '1 check gave no answer'){ $bad.Add("Unread and something to look at: $x") }
    $x=& $draw $fw $low; if($x -notmatch '1 low-risk' -or $x -match 'no answer'){ $bad.Add("A low-risk find: $x") }
}finally{ if($undoRow){ Set-Item function:script:Get-YumDefenderUndoRow -Value $undoRow } }
# Startup apps: the places that could not be read are named, also those of the background read.
$su=New-Object Collections.Generic.List[string]; [void]@(Invoke-Broken -Source 'Get-ScheduledTask','Get-ChildItem' -Do { Get-YumStartupApps -Unread $su })
foreach($w in 'scheduled tasks','the Startup folder'){ if($su -notcontains $w){ $bad.Add("Startup apps: '$w' is not named.") } }
$sui=@{}; foreach($n in 'SumOn','SumOff','SumRam','SumSuggest','Details'){ $sui[$n]=New-Object Windows.Controls.TextBlock }; $sui.Items=New-Object Windows.Controls.ListView
$explain=${function:Update-YumStartupExplanation}; function Update-YumStartupExplanation { param($State) }
try{
    [void]@(Invoke-Broken -Source 'Get-ChildItem' -Do { Update-YumStartupList -State @{Ui=$sui;Extras=@();ExtrasUnread=@('scheduled tasks')} })
    if($sui.Details.Text -notmatch '^Not checked: the Startup folder, scheduled tasks\.'){ $bad.Add('Startup apps page: '+$sui.Details.Text) }
    Update-YumStartupList -State @{Ui=$sui;Extras=@()}; if($sui.Details.Text -match 'Not checked'){ $bad.Add('Startup apps page, everything read: '+$sui.Details.Text) }
}finally{ Set-Item function:script:Update-YumStartupExplanation -Value $explain }
# The panel next to the list: when its line is gone, its text and buttons go too.
foreach($n in 'ExplainTitle','ExplainText','ExplainAdvice','ExplainAdviceLabel'){ $ui[$n]=New-Object Windows.Controls.TextBlock }; foreach($n in 'Act','Act2'){ $ui[$n]=New-Object Windows.Controls.Button }
$gone=New-YumSecurityRow 'VPN' 'Internet block' 'Bad' 'Left behind' 'Press it.' 'wgunblock' 'Remove the block'; $st=@{Ui=$ui}
$ui.Items.ItemsSource=@($gone); $ui.Items.SelectedItem=$gone; Update-YumSecurityExplanation -State $st
if($ui.Act.Content -ne 'Remove the block' -or $ui.Act.Visibility -ne 'Visible'){ $bad.Add('Panel: the button of the selected line does not show.') }
$ui.Items.ItemsSource=$null; $ui.Items.ItemsSource=@($fw); Update-YumSecurityExplanation -State $st
if([string]$ui.Act.Content -or $ui.Act.Visibility -eq 'Visible' -or $ui.ExplainTitle.Text -ne 'Click a line' -or $ui.ExplainText.Text -match 'Left behind'){ $bad.Add('Panel: it still shows a line that is gone.') }
'Headlines: done'

# ---- 4. No device list is not "no Bluetooth"
$n=@(Invoke-Broken -Source 'Get-CimInstance' -With @{'Test-YumBloatTweakUndoable'={ $false }} -Do { Get-YumIdleServiceTweaks } | Where-Object { $_.Name -match ' - no ' })
if($n.Count){ $bad.Add('Without a device list it says: '+(($n | ForEach-Object { $_.Name }) -join ' / ')) }
if($null -ne (@(Invoke-Broken -Source @() -With @{'Get-CimInstance'={ }} -Do { Get-YumPresentDeviceClasses })[0])){ $bad.Add('An empty device list counts as a list.') }
'Devices: done'

if($bad.Count){ foreach($b in $bad){ "FAIL: $b" }; throw ('{0} broken checks still look fine, or are not covered.' -f $bad.Count) }
'BrokenChecksTest passed: a broken check always says so.'
