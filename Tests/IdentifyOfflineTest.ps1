#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# D-041 (CEO, 5.29.3): "Identify my programs" goes online only with "Look up unknown programs online" on. Measured on GitHub's
# machines (run 51325135906): with the switch off it still ran "winget list", and winget contacted Microsoft's servers.
# Here winget is a stand-in that counts its starts. The real measurement: Tests\Ci\IdentifyOffline5293.ps1.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
. (Join-Path $repo 'Core\Research.ps1')
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$script:Starts=0
function Start-StandInWinget { $script:Starts++; 'Name            Id                Version  Source'; '-----------------------------------------------'; 'Sample Player   Sample.Player     1.2.3    winget' }
function Get-Command { [CmdletBinding()]param([Parameter(Position=0)][string[]]$Name)
    if($Name -contains 'winget.exe'){ return [pscustomobject]@{Source='Start-StandInWinget'} }
    Microsoft.PowerShell.Core\Get-Command @PSBoundParameters }

Assert-That (-not [bool]$script:Yum.Config.EnableOnlineResearch) 'The switch comes off.'
$script:YumResearchWinGetInventory=$null
Assert-That ($null -eq (Get-YumWinGetResearch -Name 'Sample Player') -and $script:Starts -eq 0) 'With the online switch off, identifying programs never starts winget.'
$script:Yum.Config.EnableOnlineResearch=$true
$r=Get-YumWinGetResearch -Name 'Sample Player'
Assert-That ($script:Starts -eq 1 -and $null -ne $r -and $r.ExactName) 'With the switch on it asks winget, also right after it was off.'
[void](Get-YumWinGetResearch -Name 'Another'); Assert-That ($script:Starts -eq 1) 'One start for a whole run.'
$script:Yum.Config.EnableOnlineResearch=$false
Assert-That ($null -eq (Get-YumWinGetResearch -Name 'Sample Player') -and $script:Starts -eq 1) 'Switched off again: not even the list from before is used.'

# The look-up has no other way to winget.
$src=[IO.File]::ReadAllText((Join-Path $repo 'Core\Research.ps1'))
Assert-That (([regex]::Matches($src,'Get-Command winget\.exe')).Count -eq 1) 'Core\Research.ps1 starts winget in one place only.'
Write-Host 'PASS: IdentifyOfflineTest'
