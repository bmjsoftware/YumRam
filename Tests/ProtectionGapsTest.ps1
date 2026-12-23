#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# D-041 (CEO, 5.29.3), Health check: "These leave the PC open to attacks. The Security page explains each one and says what
# to do." It said "fixes most with one button" before, but only one of the five has a button that fixes it by itself.
# Every serious finding at once, from made-up answers of Windows: each has its explanation and says what to do.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
function Get-YumAntivirusProducts { @() }
function Get-YumVpnStatus { param($Conn) @() }
function Get-Service { [CmdletBinding()]param([string]$Name) [pscustomobject]@{Name=$Name;Status='Running'} }
function Get-NetFirewallProfile { [CmdletBinding()]param() foreach($n in 'Domain','Private','Public'){ [pscustomobject]@{Name=$n;Enabled=$false} } }
function Get-HotFix { [CmdletBinding()]param() [pscustomobject]@{InstalledOn=(Get-Date).AddDays(-200)} }
function Get-ItemProperty { [CmdletBinding()]param([string]$Path,[string]$LiteralPath)
    switch -Wildcard ($Path){ '*Policies\System'{ return [pscustomobject]@{EnableLUA=0;ConsentPromptBehaviorAdmin=0} }; '*mrxsmb10'{ return [pscustomobject]@{Start=2} } }
    Microsoft.PowerShell.Management\Get-ItemProperty @PSBoundParameters }
$script:Yum.Config['GuardEnabled']=$false
$bad=@(Get-YumSecurityChecks | Where-Object { $_.State -eq 'Bad' }); $names=@($bad | ForEach-Object Name | Sort-Object)
Assert-That (($names -join '|') -eq 'Administrator prompts (UAC)|Antivirus|Firewall|Old file sharing (SMBv1) on this PC|Windows updates') ('All five serious findings are here: {0}' -f ($names -join ', '))
foreach($b in $bad){ Assert-That ($b.Text.Length -gt 20 -and $b.Advice.Length -gt 20) ('Each protection gap is explained and says what to do: {0} | {1} | {2}' -f $b.Name,$b.Text,$b.Advice) }
# A new serious finding must come through here too.
$src=(Get-Command Get-YumSecurityChecks).Definition; $n=@([regex]::Matches($src,"New-YumSecurityRow '[^']+' '([^']+)'[^\r\n]*?'Bad'") | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
$new=@($n | Where-Object { $_ -notin $names }); Assert-That ($n.Count -ge 3 -and $new.Count -eq 0) ('A serious finding this test does not know: {0}' -f ($new -join ', '))
Write-Host ('PASS: ProtectionGapsTest ({0})' -f ($names -join ', '))
