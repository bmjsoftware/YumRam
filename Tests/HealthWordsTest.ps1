#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (line 206): Health check sentences that said more than YUMRAM knows. One made-up case for each. Nothing on this
# PC is read: the restart, battery and update states are passed in.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
. (Join-Path $repoRoot 'Core\HealthCheck.ps1')
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

# 1. programs up to date, some skipped
Assert-That ((Get-YumUpToDateText -Skipped 2) -ceq 'No newer versions found, apart from 2 you chose to skip.') ('Skipped programs are named. Got: {0}' -f (Get-YumUpToDateText -Skipped 2))
Assert-That ((Get-YumUpToDateText -Skipped 0) -ceq 'winget found no newer versions.' -and (Get-YumUpToDateText -Skipped -3) -ceq 'winget found no newer versions.') 'Nothing skipped: the sentence stays as it was.'

# 2. who waits for the restart
Assert-That ((Get-YumRestartPendingKind -WindowsWaits $true -Operations @()) -eq 'Windows') 'Windows'' own updates wait.'
Assert-That ((Get-YumRestartPendingKind -WindowsWaits $true -Operations @('\??\C:\Program Files\Made Up\a.dll')) -eq 'Windows') 'Both wait: it is said as Windows'' own.'
Assert-That ((Get-YumRestartPendingKind -WindowsWaits $false -Operations @('\??\C:\Program Files\Made Up\a.dll','')) -eq 'Program') 'Only a program''s files wait.'
Assert-That ((Get-YumRestartPendingKind -WindowsWaits $false -Operations @('\??\C:\Windows\System32\made-up.dll')) -eq 'Program') 'A file in the Windows folder left by an installer counts the same.'
Assert-That ((Get-YumRestartPendingKind -WindowsWaits $false -Operations @('\??\C:\Users\Made Up\AppData\Local\Temp\x.tmp')) -eq '') 'Leftover temporary files alone: no restart is asked for.'
Assert-That ((Get-YumRestartPendingKind -WindowsWaits $false -Operations @()) -eq '') 'Nothing waits.'

$w=@(Get-YumRestartHealthItem -Kind 'Windows' -Uptime ([timespan]::FromDays(1)))
Assert-That ($w.Count -eq 1 -and [string]$w[0].Name -ceq 'Windows needs a restart to finish installing updates' -and [string]$w[0].Text -ceq 'Windows installed updates that only take effect after a restart.' -and [string]$w[0].Page -eq 'restart') 'Windows'' own restart: the line stays as it was.'
$p=@(Get-YumRestartHealthItem -Kind 'Program' -Uptime ([timespan]::FromDays(1)))
Assert-That ($p.Count -eq 1 -and [string]$p[0].Name -ceq 'A restart is needed to finish an installation.' -and [string]$p[0].Text -ceq 'A program left files that Windows replaces at the next start.' -and [string]$p[0].Advice -ceq 'Restart when it suits you. Save your work first.') ('A program''s restart: its own words. Got: {0} / {1} / {2}' -f $p[0].Name,$p[0].Text,$p[0].Advice)
Assert-That ([string]$p[0].Page -eq 'restart' -and [string]$p[0].State -eq 'Warning' -and ([string]$p[0].Name+[string]$p[0].Text+[string]$p[0].Advice) -notmatch '(?i)update') 'It keeps the Restart now button and says nothing about updates.'
$n=@(Get-YumRestartHealthItem -Kind '' -Uptime $null)
Assert-That ($n.Count -eq 1 -and [string]$n[0].Name -ceq 'Restart not checked' -and [bool]$n[0].NotMade) 'Windows didn''t say how long the PC has been on: "not checked", never fine.'
$d=@(Get-YumRestartHealthItem -Kind '' -Uptime ([timespan]::FromDays(9)))
Assert-That ($d.Count -eq 1 -and [string]$d[0].Name -ceq 'On for 9 days without a restart' -and [string]$d[0].Text -ceq 'Shutting down doesn''t always start Windows fresh. Restart does.') ('Days without a restart. Got: {0}' -f $(if($d.Count){$d[0].Text}else{'no line'}))
Assert-That (@(Get-YumRestartHealthItem -Kind '' -Uptime ([timespan]::FromDays(2))).Count -eq 0) 'On for two days and nothing waits: no line.'

# the bar on the Health page follows the line
$bw=Get-YumRestartBarWords -Name ([string]$w[0].Name); $bp=Get-YumRestartBarWords -Name ([string]$p[0].Name)
Assert-That ($bw.Bold -ceq 'Windows needs a restart' -and $bw.Text -ceq 'to finish installing updates.') 'The bar for Windows'' own restart.'
Assert-That ($bp.Bold -ceq 'A restart is needed' -and $bp.Text -ceq 'to finish an installation.' -and ($bp.Bold+$bp.Text) -notmatch '(?i)update') 'The bar for a program''s restart doesn''t speak of updates.'
$hp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\HealthPage.ps1'))
Assert-That ($hp.Contains('$rw=Get-YumRestartBarWords -Name ([string]$restart.Name)') -and $hp.Contains('-Bold $rw.Bold -Text $rw.Text')) 'The Health page takes the bar''s words from there.'

# 3. a battery that is there, but without readings
Assert-That (@(Get-YumBatteryNoReadingsItem -Charge $null).Count -eq 0) 'No battery: no line.'
$cs=Get-YumBatteryChargeState -Battery @([pscustomobject]@{BatteryStatus=2;EstimatedChargeRemaining=80})
Assert-That ($null -ne $cs) 'The made-up battery is seen as a battery.'
$b=@(Get-YumBatteryNoReadingsItem -Charge $cs)
Assert-That ($b.Count -eq 1 -and [string]$b[0].Name -ceq 'Battery not checked' -and [string]$b[0].Text -ceq 'Windows gave no readings for this battery.' -and [bool]$b[0].NotMade -and [string]$b[0].State -ne 'Good') 'A battery without readings: "Battery not checked", and it never counts as fine.'

# 4. the sentences changed in place
$hc=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\HealthCheck.ps1')); $sec=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Security.ps1')); $ux=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Updates.xaml'))
Assert-That ($hc.Contains("'Windows updates need free space, and a nearly full drive can slow the PC down. Clean junk on the Disk cleanup page first,")) 'Drive almost full: the new first sentence, then as before.'
Assert-That ($hc.Contains("'New versions often fix security holes. Tick them on the Updates page and press Update selected.'") -and $ux.Contains('New versions often fix security holes, and new drivers fix crashes')) 'Waiting updates: both places say what new versions do.'
Assert-That ($sec.Contains("'Open Windows Update and install what is waiting. Updates close security holes.'")) 'Windows updates on the Security page.'
Assert-That ($hc.Contains("-join ', ') 'The Security page explains each one and says what to do.' 'Security'")) 'Protection gaps: only the sentence that says where to look.'
foreach($f in @(@('Core\HealthCheck.ps1',$hc),@('Core\Security.ps1',$sec),@('UI\Xaml\Updates.xaml',$ux))){
    Assert-That ($f[1] -notmatch '(?i)most attacks|open to attacks|Windows updates fail and the PC slows down|only Restart starts fresh') ('{0} holds none of the old sentences.' -f $f[0])
}
Assert-That ($hc.Contains('Get-YumRestartHealthItem -Kind (Get-YumRestartPendingKind) -Uptime $up') -and $hc.Contains('else{ Get-YumBatteryNoReadingsItem -Charge (Get-YumBatteryChargeState) }') -and $hc.Contains('(Get-YumUpToDateText -Skipped $skipped206)')) 'The check itself uses the tested lines.'

Write-Host 'HealthWordsTest: PASS'
