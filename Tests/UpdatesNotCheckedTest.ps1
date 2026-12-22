#requires -Version 5.1
# 5.29.3 (Q-034): "Up to date" and "0" on the Updates page and in the Health check only after a check that worked.
#  1. WinGet's list read only in part: the rows after an unreadable line are kept, and the list is marked as not complete.
#  2. The numbers above the list: "Not checked" when a check failed, "3+" when there may be more.
#  3. The second look after an update failed: what was waiting stays in the list, and nothing says "up to date".
#  4. A program from the run without a line in the list gets one.
#  5. The Health check says "not checked" as well.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig; $script:Yum.Config.Logging=$false
. (Join-Path $repoRoot 'Core\Security.ps1'); . (Join-Path $repoRoot 'Core\DeviceUpdates.ps1'); . (Join-Path $repoRoot 'Core\HealthCheck.ps1'); . (Join-Path $repoRoot 'UI\UpdatesPage.ps1')
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
$tmp=Join-Path $env:TEMP ('yum-updnc-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
$oldDir=$script:Yum.ConfigDirectory; $script:Yum.ConfigDirectory=$tmp
function Get-YumWingetPath { return 'C:\fake\winget.exe' }
function Get-YumRuntimeArchUpdates { param($Winget,$Listed) return @() }
function Invoke-YumWingetRead { param($Winget,$Arguments) if($script:FakeStop){ throw 'The program could not be started.' }; [pscustomobject]@{Code=$script:FakeCode;Lines=$script:FakeLines} }
$script:FakeStop=$false; $script:FakeCode=0
$head=@('Name                    Id                     Version  Available Source','-------------------------------------------------------------------------')
$a='Alpha                   Vendor.Alpha           1.0      1.1       winget'
$b='Bravo                   Vendor.Bravo           2.0      2.1       winget'
$c='Charlie                 Vendor.Charlie         3.0      3.1       winget'
$odd='A line that nobody can put into any of these columns at all, whatever it is'
try{
    # ---- 1. A list read in part
    $script:FakeLines=$head+@($a,$b,'2 upgrades available.'); $o=Get-YumOutdatedApps
    Assert-That ([bool]$o.Readable -and [bool]$o.Complete -and @($o.Apps).Count -eq 2 -and [string]$o.Note -eq '') 'A list read to the end is complete.'
    $script:FakeLines=$head+@($a,$odd,$c,'3 upgrades available.'); $o=Get-YumOutdatedApps
    Assert-That (@($o.Apps).Count -eq 2 -and $o.Apps[1].Id -eq 'Vendor.Charlie') 'The rows after a line that cannot be read are kept.'
    Assert-That ([bool]$o.Readable -and -not [bool]$o.Complete -and [string]$o.Note -match 'only part') 'And the list is marked as not complete.'
    $script:FakeLines=$head+@($a,$odd,'2 upgrades available.'); $o=Get-YumOutdatedApps
    Assert-That (@($o.Apps).Count -eq 1 -and -not [bool]$o.Complete) 'The last row cannot be read: WinGet''s own number shows that one is missing.'
    $script:FakeLines=$head+@($a,$b,'2 mises a jour disponibles pour les applications installees sur cet ordinateur.','3 package(s) have version numbers that cannot be determined. Use --include-unknown to see all results.'); $o=Get-YumOutdatedApps
    Assert-That (@($o.Apps).Count -eq 2 -and [bool]$o.Complete) 'Sentences after the table are not rows, and only the first number counts.'
    $script:FakeLines=$head+@($a,'2 upgrades available.','','The following packages have an upgrade available, but require explicit targeting for upgrade:')+$head+@($b); $o=Get-YumOutdatedApps
    Assert-That (@($o.Apps).Count -eq 1 -and @($o.Pinned).Count -eq 1 -and [bool]$o.Complete) 'Programs WinGet holds back count as read.'
    $script:FakeStop=$true; $o=Get-YumOutdatedApps; $script:FakeStop=$false
    Assert-That ([bool]$o.Available -and -not [bool]$o.Readable) 'WinGet could not be started: that is "not checked", not "not installed".'
    # QA, 22 Dec 2026: WinGet's source blocked on a GitHub machine, no list from before: code 0x8A15000F and these words
    $script:FakeCode=[int]0x8A15000F; $script:FakeLines=@('Failed when opening source(s); try the ''source reset'' command if the problem persists.','An unexpected error occurred while executing the command:','0x8a15000f : Data required by the source is missing'); $o=Get-YumOutdatedApps
    Assert-That ([bool]$o.Available -and -not [bool]$o.Readable -and [string]$o.Note -match '8A15000F') 'WinGet cannot reach its source: not checked, with its code.'
    $script:FakeCode=0; $script:FakeLines=@('Failed when searching source; results will not be included: winget','No installed package found matching input criteria.'); $o=Get-YumOutdatedApps
    Assert-That (-not [bool]$o.Readable -and [string]$o.Note -match 'all of its sources') 'Code 0, but one source did not answer and there is no list: not checked.'
    $script:FakeLines=@('Echec lors de la recherche de la source : msstore')+$head+@($a,'1 upgrades available.'); $o=Get-YumOutdatedApps
    Assert-That ([bool]$o.Readable -and -not [bool]$o.Complete -and @($o.Apps).Count -eq 1 -and [string]$o.Note -match 'all of its sources') 'A list from only one of two sources, in another language: shown, and marked as not complete.'
    # QA: WinGet's first use shows the Store source's terms above the list. The source's name is in them, but nothing failed.
    $terms=@('The `msstore` source requires that you view the following agreements before using.','Terms of Transaction: https://aka.ms/microsoft-store-terms-of-transaction','The source requires the current machine''s 2-letter geographic region to be sent to the backend service to function properly (ex. "US").')
    $script:FakeLines=$terms+$head+@($a,'1 upgrades available.'); $o=Get-YumOutdatedApps; Assert-That ([bool]$o.Readable -and [bool]$o.Complete -and @($o.Apps).Count -eq 1) 'The Store''s terms above a list: a full list.'
    $script:FakeLines=$terms+@('No installed package has an available upgrade.'); $o=Get-YumOutdatedApps; Assert-That ([bool]$o.Readable -and [bool]$o.Complete) 'The Store''s terms, then nothing to update: up to date.'
    $script:FakeLines=@('Failed when searching source; results will not be included: winget')+$terms+$head+@($a,'1 upgrades available.'); $o=Get-YumOutdatedApps; Assert-That (-not [bool]$o.Complete) 'A source that failed next to the terms still counts.'
    $script:FakeLines=$terms+@('Failed when searching source; results will not be included: msstore')+$head+@($a,'1 upgrades available.'); $o=Get-YumOutdatedApps; Assert-That (-not [bool]$o.Complete) 'Also when it is the Store that failed after its terms.'
    $script:FakeLines=$terms; $o=Get-YumOutdatedApps; Assert-That (-not [bool]$o.Readable) 'Only the terms and no word about updates: not checked.'
    $script:FakeLines=@(); $o=Get-YumOutdatedApps; Assert-That (-not [bool]$o.Readable) 'No word from WinGet at all: not checked.'
    $script:FakeLines=@('','No installed package has an available upgrade.'); $o=Get-YumOutdatedApps; Assert-That ([bool]$o.Readable -and [bool]$o.Complete -and @($o.Apps).Count -eq 0) 'WinGet says there is nothing: that is up to date.'
    $cli=[IO.File]::ReadAllText((Join-Path $repoRoot 'App\Cli.ps1')); $w0=$cli.IndexOf('Asking WinGet for program updates'); $part=$cli.Substring($w0,$cli.IndexOf('$apps=@(@($o.Apps)',$w0)-$w0)
    Assert-That ($part -match '-not \[bool\]\$o\.Complete\)\{ \$un\+=') 'The command line says when it has only part of the list.'
    'List: OK'

    # ---- 2. The numbers above the list
    $row=New-YumUpdateRow -Area 'Program' -Name 'Alpha' -State 'Warning' -Action 'update' -Data ([pscustomobject]@{Name='Alpha';Id='Vendor.Alpha';Version='1.0';Available='1.1';Source='winget'})
    $new={ @{Apps=@();Devices=@();AppsDone=$true;DevicesDone=$true;AppsAvailable=$true;AppsUnread='';DevicesUnread='';Publishers=@{};Picked=@{};RawApps=@();RawPinned=@()} }
    $st=& $new; $s=Get-YumUpdatesSummary -State $st
    Assert-That ($s.Apps -eq '0' -and $s.Drivers -eq '0' -and $s.Windows -eq 'Up to date') 'Both checks worked and found nothing: 0 and up to date.'
    $st=& $new; $st.AppsUnread='x'; $st.DevicesUnread='No internet connection to Windows Update.'; $s=Get-YumUpdatesSummary -State $st
    Assert-That ($s.Apps -eq 'Not checked' -and $s.Drivers -eq 'Not checked' -and $s.Firmware -eq 'Not checked' -and $s.Windows -eq 'Not checked') 'Both checks failed: not checked, everywhere.'
    Assert-That ($s.AppsLine -match 'could not be checked' -and $s.DevicesLine -match 'No internet connection' -and ($s.AppsLine+$s.DevicesLine) -notmatch '\b0\b') 'The line under the list says so too.'
    $st.Apps=@($row); $s=Get-YumUpdatesSummary -State $st
    Assert-That ($s.Apps -eq '1+' -and $s.AppsLine -match 'at least 1') 'Some found, not all read: 1+.'
    $st=& $new; $st.AppsDone=$null; $st.DevicesDone=$null; $s=Get-YumUpdatesSummary -State $st
    Assert-That ($s.Apps -match '^checking' -and $s.Windows -match '^checking') 'Still checking.'
    'Numbers: OK'

    # ---- 3. The program lines
    $st=& $new; Update-YumProgramRowsFromState -State $st
    Assert-That (@($st.Apps).Count -eq 1 -and $st.Apps[0].Name -eq 'Every program is up to date') 'A full, empty list: up to date.'
    $st=& $new; $st.AppsUnread='YUMRAM could read only part.'; Update-YumProgramRowsFromState -State $st
    Assert-That (@($st.Apps).Count -eq 1 -and $st.Apps[0].StateText -eq 'Not checked' -and $st.Apps[0].State -eq 'Info' -and -not [bool]$st.Apps[0].Pickable) 'An empty list read in part: not checked.'
    $dr=New-YumNotCheckedRow -Area Driver -Why 'Windows Update gave no answer.'
    Assert-That ($dr.StateText -eq 'Not checked' -and $dr.Name -match 'Windows updates could not be checked' -and $dr.Text -eq 'Windows Update gave no answer.') 'Windows Update has its own line.'
    $p=@{}; foreach($n in 'Alpha','Bravo','Charlie'){ $p[$n]=[pscustomobject]@{Name=$n;Id=('Vendor.'+$n);Version='1.0';Available='1.1';Source='winget';Truncated=$false} }
    $w=@(Get-YumProgramsAfterRun -Before @($p.Alpha,$p.Bravo,$p.Charlie) -Fresh @() -FreshOk $false -Confirmed @('Vendor.Alpha'))
    Assert-That ($w.Count -eq 2 -and $w[0].Name -eq 'Bravo' -and $w[1].Name -eq 'Charlie') 'The second look failed: everything that was not confirmed still waits.'
    $w=@(Get-YumProgramsAfterRun -Before @($p.Alpha,$p.Bravo) -Fresh @($p.Bravo) -FreshOk $false -Confirmed @())
    Assert-That ($w.Count -eq 2) 'Read in part: no program twice, none lost.'
    Assert-That (@(Get-YumProgramsAfterRun -Before @($p.Alpha,$p.Bravo) -Fresh @() -FreshOk $true).Count -eq 0) 'The second look worked: its list counts.'
    'After an update: OK'

    # ---- 4. No program of the run is left out
    $run=@(foreach($n in 'Alpha','Bravo'){ New-YumUpdateRow -Area 'Program' -Name $n -State 'Warning' -Action 'update' -Data $p[$n] })
    $final=@{'Vendor.Alpha'=[pscustomobject]@{Ok=$false;Text='WinGet could not confirm the new version yet.'};'Vendor.Bravo'=[pscustomobject]@{Ok=$true;Text=''}}
    $m=@(Get-YumUnconfirmedRows -RunRows $run -Final $final -Shown @())
    Assert-That ($m.Count -eq 1 -and $m[0].Name -eq 'Alpha' -and $m[0].StateText -eq 'Not confirmed' -and $m[0].Advice -match 'could not confirm') 'A program that was not confirmed gets a line with the reason.'
    Assert-That (@(Get-YumUnconfirmedRows -RunRows $run -Final $final -Shown @($run[0])).Count -eq 0) 'Not twice.'
    'Unconfirmed: OK'

    # ---- 5. The same two answers in the Health check (the real lines of the report, with made-up answers)
    $src=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\HealthCheck.ps1'))
    $ast=[Management.Automation.Language.Parser]::ParseInput($src,[ref]$null,[ref]$null)
    $block={ param([string]$Title) $x=$ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.CommandElements.Count -ge 3 -and $n.CommandElements[1].Extent.Text -eq ("'"+$Title+"'") -and $n.CommandElements[2] -is [Management.Automation.Language.ScriptBlockExpressionAst] },$true) | Select-Object -First 1; [scriptblock]::Create($x.CommandElements[2].ScriptBlock.Extent.Text.Trim().TrimStart('{').TrimEnd('}')) }
    $programs=& $block 'Program updates'; $drivers=& $block 'Drivers and firmware'
    $script:FakeLines=@('No installed package has an available upgrade.'); $script:FakeCode=0
    Assert-That ((& $programs).State -eq 'Good') 'Health check: a full answer without updates is good.'
    $script:FakeCode=5; $h=& $programs
    Assert-That ($h.Name -eq 'Program updates not checked' -and $h.State -eq 'Info') 'Health check: WinGet failed is "not checked".'
    $script:FakeCode=0; $script:FakeLines=$head+@($odd,'1 upgrade available.'); $h=& $programs
    Assert-That ($h.Name -eq 'Program updates not checked') 'Health check: a list nobody could read is "not checked".'
    function Get-YumWindowsUpdateOffers { return $script:FakeOffers }
    $script:FakeOffers=[pscustomobject]@{Available=$true;Complete=$true;Items=@();Note=''}; Assert-That ((& $drivers).State -eq 'Good') 'Health check: Windows Update answered, nothing waiting.'
    $script:FakeOffers=[pscustomobject]@{Available=$true;Complete=$false;Items=@();Note='Windows Update answered only in part, so there may be more updates.'}; Assert-That ((& $drivers).Name -eq 'Driver updates not checked') 'Health check: half an answer is "not checked".'
    'Health check: OK'
}finally{ $script:Yum.ConfigDirectory=$oldDir; Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'UpdatesNotCheckedTest passed: "Up to date" only after a check that worked.'
