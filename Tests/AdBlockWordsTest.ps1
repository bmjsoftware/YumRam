#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (line 9): the ad and tracker block says what it does: known sites, on this PC, and some ads still show.
# It no longer says "in every browser and app". Made-up states only: the hosts file of this PC is not read or changed.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$still='Some ads still show, for example video ads on YouTube and Twitch.'

# 1. off
$off=New-YumHostsBlockRow -Status ([pscustomobject]@{On=$false;Added=$null;Count=0})
Assert-That ([string]$off.Text -ceq ('Block about 10,000 known ad and tracking sites on this PC. Free, no extension, no account. '+$still)) ('Off: the row says what it would do and what it can''t. Got: {0}' -f $off.Text)

# 2. on, with a list from today
$on=New-YumHostsBlockRow -Status ([pscustomobject]@{On=$true;Added=(Get-Date);Count=10123})
$when=(Get-Date).ToString('d MMM yyyy',[Globalization.CultureInfo]::InvariantCulture)
Assert-That ([string]$on.Text -ceq (('{0:N0} known ad and tracking sites are blocked on this PC (list from {1}). ' -f 10123,$when)+$still)) ('On: the number, "on this PC" and what still shows. Got: {0}' -f $on.Text)

# 3. on, but the day the list was added is not known (an older or damaged note): still the same sentence, no error
$noDay=New-YumHostsBlockRow -Status ([pscustomobject]@{On=$true;Added=$null;Count=7})
Assert-That ([string]$noDay.Text -ceq ('7 known ad and tracking sites are blocked on this PC (list from an earlier day). '+$still)) ('On without a day: said as "an earlier day". Got: {0}' -f $noDay.Text)

# 4. on with an old list: the warning row doesn't promise more either
$old=New-YumHostsBlockRow -Status ([pscustomobject]@{On=$true;Added=(Get-Date).AddDays(-400);Count=9000})
foreach($r in $off,$on,$noDay,$old){ foreach($t in [string]$r.Text,[string]$r.Advice,[string]$r.Name){ Assert-That ($t -notmatch '(?i)every browser|every app|browser and app|app and browser') ('No row says it works everywhere. Got: {0}' -f $t) } }
Assert-That ([string]$off.Advice -match [regex]::Escape('sends them nowhere (0.0.0.0). Lists:')) ('"How it works" ends its first sentence after the address. Got: {0}' -f $off.Advice)

# 5. the other places that spoke of every browser and app
$dns=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Dns.ps1')); $vpn=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Vpn.xaml')); $sec=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
foreach($f in @(@('Core\Dns.ps1',$dns),@('UI\Xaml\Vpn.xaml',$vpn),@('UI\SecurityPage.ps1',$sec))){ Assert-That ($f[1] -notmatch '(?i)browser and app|app and browser') ('{0} holds no "browser and app".' -f $f[0]) }
Assert-That ($dns.Contains("Note='Blocks known ad and tracking sites; some ads still show, and some sites may break.'")) 'The AdGuard DNS choice says that some ads still show.'
Assert-That ($vpn.Contains('ToolTip="Blocks about 10,000 known ad and tracking sites (Windows'' hosts file).')) 'The button''s tooltip names the sites and the hosts file, nothing more.'
Assert-That ($sec.Contains('so they work without an extension.') -and $sec.Contains("'Ad and tracker blocking is on: {0:N0} sites blocked.'")) 'The question and the message after switching on promise no more than that.'

Write-Host 'AdBlockWordsTest: PASS'
