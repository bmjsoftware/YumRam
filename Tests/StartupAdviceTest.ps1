#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-072): Startup apps tells the truth about updaters and scheduled tasks.
#  1. An updater is never "Safe to turn off. It only saves you a click"; a program that starts through Update.exe is no updater.
#  2. For a task the page says the whole task goes off, with its other times; a task is never recommended to turn off.
# The tasks are made up; no real startup entry or task is changed.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

# ---- 1. Updaters (the files lie in Program Files, where only an administrator puts programs)
$pf=$env:ProgramFiles; $signed=[pscustomobject]@{Status='Valid';By='Made up';At=[datetime]::UtcNow}   # the files don't exist: as if they were signed
function Get-YumNameProof { param([string]$Path,[switch]$Wait) return $signed }
foreach($x in @('SunJavaUpdateSched','Common Files\Java\Java Update\jusched.exe'),@('Opera auto-update','Opera\autoupdate\opera_autoupdate.exe'),@('BraveSoftware Update','BraveSoftware\Update\BraveUpdate.exe'),@('Epic updater','Epic\Update.exe'),@('OneDrive Standalone Update Task','Microsoft OneDrive\OneDriveStandaloneUpdater.exe')){
    $exe=Join-Path $pf $x[1]
    Assert-That (Test-YumStartupUpdater -Name $x[0] -ExePath $exe) ('{0} is an updater.' -f $x[0])
    $s=Get-YumStartupSuggestion -Name $x[0] -ExePath $exe -Publisher '' -Kind 'App' -Wait
    Assert-That ($s.Level -eq 'Your call' -and $s.Text -match '^Better keep it on' -and $s.Text -match 'security holes' -and $s.Text -notmatch 'only saves you a click') ('{0}: {1} / {2}' -f $x[0],$s.Level,$s.Text)
}
Assert-That (-not (Test-YumStartupUpdater -Name 'Discord' -ExePath 'C:\Users\me\AppData\Local\Discord\Update.exe')) 'Discord starts itself through Update.exe: no updater.'
Assert-That (-not (Test-YumStartupUpdater -Name 'Steam' -ExePath (Join-Path $pf 'Steam\steam.exe'))) 'Steam is no updater.'
$s=Get-YumStartupSuggestion -Name 'Discord' -ExePath (Join-Path $pf 'Discord\Update.exe') -Publisher 'Discord Inc.' -Kind 'App' -Wait; Assert-That ($s.Level -eq 'Your call' -and $s.Text -notmatch 'Better keep it on') 'Discord is your call, not an updater.'
$s=Get-YumStartupSuggestion -Name 'Steam' -ExePath (Join-Path $pf 'Steam\steam.exe') -Publisher 'Valve' -Kind 'App' -Wait; Assert-That ($s.Level -eq 'Your call') 'So is Steam.'
function Get-YumStartupFileShown { param([string]$ExePath,[switch]$Wait) return 'No' }
$s=Get-YumStartupSuggestion -Name 'Java Updater' -ExePath 'C:\Users\me\AppData\Roaming\x\updater.exe' -Publisher '' -Kind 'App' -Wait; Assert-That ($s.Text -match 'scan your PC' -and $s.Text -notmatch 'keep it on') 'A file that only calls itself an updater is not recommended.'
. (Join-Path $repoRoot 'Core\Startup.ps1')
$e=Get-YumStartupEffectText -App ([pscustomobject]@{ApprovedKey='Run';Name='SunJavaUpdateSched';ExePath='C:\x\jusched.exe'}); Assert-That ($e -match 'no longer looks for new versions') 'What happens: an updater.'
$e=Get-YumStartupEffectText -App ([pscustomobject]@{ApprovedKey='Run';Name='Steam';ExePath='C:\x\steam.exe'}); Assert-That ($e -match 'open it from the Start menu') 'What happens: a program, as before.'
'Updaters: OK'

# ---- 2. Tasks
$trig={ param([string]$Kind,[string]$Every='') [pscustomobject]@{CimClass=[pscustomobject]@{CimClassName=('MSFT_Task{0}' -f $Kind)};Repetition=[pscustomobject]@{Interval=$Every}} }
Assert-That ((Get-YumTaskTimes -Triggers @((& $trig 'LogonTrigger'))) -eq '') 'Only at sign-in: nothing else.'
Assert-That ((Get-YumTaskTimes -Triggers @((& $trig 'LogonTrigger'),(& $trig 'DailyTrigger'),(& $trig 'DailyTrigger'),(& $trig 'BootTrigger'))) -eq 'every day, when the PC starts') 'Every other time once.'
Assert-That ((Get-YumTaskTimes -Triggers @((& $trig 'LogonTrigger' 'PT1H'))) -eq 'again and again while you are signed in') 'A repeating task.'
Assert-That ((Get-YumTaskTimes -Triggers @((& $trig 'EventTrigger'))) -eq 'at other moments' -and (Get-YumTaskTimes -Triggers $null) -eq '') 'Anything else is said too.'
$mk={ param([string]$Name,[string]$Exe,$Triggers) [pscustomobject]@{TaskPath='\';TaskName=$Name;State='Ready';Triggers=$Triggers;Actions=@([pscustomobject]@{Execute=$Exe;Arguments=''});Principal=[pscustomobject]@{UserId=[Security.Principal.WindowsIdentity]::GetCurrent().Name;RunLevel='Limited'}} }
function Get-ScheduledTask { param($ErrorAction) return @((& $mk 'Vendor Updater' (Join-Path $pf 'Vendor\VendorUpdate.exe') @((& $trig 'LogonTrigger'),(& $trig 'DailyTrigger'))),(& $mk 'Opera helper' (Join-Path $pf 'Opera\opera.exe') @((& $trig 'LogonTrigger'))),(& $mk 'Not at sign-in' (Join-Path $pf 'x\x.exe') @((& $trig 'DailyTrigger')))) }
$rows=@(Get-YumSignInTasks); Assert-That ($rows.Count -eq 2) ('Tasks that run at sign-in: {0}' -f $rows.Count)
$u=$rows[0]; $o=$rows[1]
Assert-That ($u.AlsoRuns -eq 'every day' -and $u.Suggestion -eq 'Your call' -and $u.Advice -match '^Better keep it on' -and $u.Advice -match 'It also runs every day\.$') ('An updater task: {0}' -f $u.Advice)
Assert-That ($o.Suggestion -eq 'Your call' -and $o.Advice -match 'a task of the program, not the program itself') ('A task of a browser is not recommended to turn off: {0}' -f $o.Advice)
$e=Get-YumStartupEffectText -App $u; Assert-That ($e -match 'switches the whole task off' -and $e -match 'not at its other times \(every day\)' -and $e -match 'can''t start it either') ('What happens: {0}' -f $e)
Assert-That ((Get-YumStartupEffectText -App $o) -notmatch 'other times') 'No other times, none named.'
$sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\StartupPage.ps1')); $sc=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Startup.ps1'))
Assert-That ($sp -match 'Turn the whole task off' -and $sp -match 'Get-YumStartupEffectText -App \$a') 'The page uses it, and the button says it.'
Assert-That ($sc -match 'is off: the whole task, not only its start when you sign in' -and $sc -notmatch 'can still run it on demand') 'The message after it too.'
'Tasks: OK'
'StartupAdviceTest passed: updaters are not "only a click", and a task goes off as a whole.'
