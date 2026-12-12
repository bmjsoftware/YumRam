#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.7 (GitHub #51): closing the "Look it up" window during a slow lookup froze YUMRAM for up to 25 s (PowerShell's
# Stop() cannot interrupt the wait for winget). Now the running winget is killed and nothing waits. Also: stable
# Chrome is never shown as "Chrome Dev", and Visual C++ x64/x86 redistributables find their own entry.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
Add-Type -AssemblyName WindowsBase

# 1. Cancel: a 30-second "winget" (ping) is killed at once; Stop-YumProgramInfoLookup returns without waiting.
$slot=[hashtable]::Synchronized(@{Cancel=$false;Proc=$null})
$ps=[powershell]::Create()
[void]$ps.AddScript({ param([string]$Root,$Slot) . (Join-Path $Root 'Core\Logging.ps1'); . (Join-Path $Root 'Core\Uninstaller.ps1'); $script:YumWingetSlot=$Slot
    $ping=Join-Path ([Environment]::SystemDirectory) 'PING.EXE'
    $a=Invoke-YumWingetReadTimed -Winget $ping -Arguments @('-n','30','127.0.0.1') -TimeoutSec 60
    $b=Invoke-YumWingetReadTimed -Winget $ping -Arguments @('-n','30','127.0.0.1') -TimeoutSec 60
    [pscustomobject]@{A=$a;B=$b} }).AddArgument($repoRoot).AddArgument($slot)
$st=@{Ps=$ps;Handle=$ps.BeginInvoke();Slot=$slot}
$sw=[Diagnostics.Stopwatch]::StartNew(); while($null -eq $slot['Proc'] -and $sw.ElapsedMilliseconds -lt 10000){ Start-Sleep -Milliseconds 50 }
Assert-That ($null -ne $slot['Proc']) 'The running program is shared with the window.'
$sw=[Diagnostics.Stopwatch]::StartNew(); Stop-YumProgramInfoLookup -State $st; $ms=$sw.ElapsedMilliseconds
Assert-That ($ms -lt 1000) ('Closing does not wait ({0} ms).' -f $ms)
$sw=[Diagnostics.Stopwatch]::StartNew(); while(-not $st.Handle.IsCompleted -and $sw.ElapsedMilliseconds -lt 10000){ Start-Sleep -Milliseconds 50 }
Assert-That ($st.Handle.IsCompleted) ('The lookup ends within seconds, not after 30 ({0} ms).' -f $sw.ElapsedMilliseconds)
try{ $ps.Dispose() }catch{}
. (Join-Path $repoRoot 'Core\Uninstaller.ps1'); $script:YumWingetSlot=@{Cancel=$true;Proc=$null}
$c=Invoke-YumWingetReadTimed -Winget (Join-Path ([Environment]::SystemDirectory) 'PING.EXE') -Arguments @('-n','30','127.0.0.1')
Assert-That ([bool]$c.Cancelled -and @($c.Lines).Count -eq 0) 'Nothing more is asked after cancelling.'
$script:YumWingetSlot=$null

# 2. Which catalogue entry: canned winget answers.
function Get-YumWingetPath { 'C:\fake\winget.exe' }
$script:answers=@{}
function Invoke-YumWingetReadTimed { param([string]$Winget,[string[]]$Arguments,[int]$TimeoutSec=25) $script:last=($Arguments -join ' '); [pscustomobject]@{Code=0;Lines=@($script:answers[$Arguments[0]]);TimedOut=$false} }
function Format-Row([string]$a,[string]$b,[string]$c,[string]$d){ $a.PadRight(54)+$b.PadRight(30)+$c.PadRight(12)+$d }
$show={ param($n,$i) @(('Found {0} [{1}]' -f $n,$i),'Publisher: Maker','Description:','  A program.') }
$script:answers=@{
    list=@('Name          Id                    Version   Available Source','-------------------------------------------------------------------','Google Chrome Google.Chrome.Dev.EXE  158.0.1   160.0     winget')
    search=@('Name              Id                  Version Source','-------------------------------------------------------','Google Chrome     Google.Chrome       158.0   winget','Google Chrome Dev Google.Chrome.Dev   160.0   winget','Google Chrome Beta Google.Chrome.Beta 159.0  winget')
    show=(& $show 'Google Chrome' 'Google.Chrome')
}
$x=Get-YumProgramCatalogInfo -Name 'Google Chrome' -Publisher 'Google LLC'
Assert-That ($x.Ok -and $script:last -match '^show --id Google\.Chrome --exact') ('Stable Chrome is looked up as Google.Chrome, never the Dev channel: {0}' -f $script:last)
$x=Get-YumProgramCatalogInfo -Name 'Google Chrome Dev' -Publisher 'Google LLC'
Assert-That ($script:last -match '^show --id Google\.Chrome\.Dev\.EXE --exact') ('The Dev channel installed: its own entry: {0}' -f $script:last)
$script:answers=@{
    list=@('Name   Id   Version','----------------------','Other  ARP\Machine\X64\{1}  1.0')
    search=@((Format-Row 'Name' 'Id' 'Version' 'Source'),('-'*110),(Format-Row 'Microsoft Visual C++ 2015-2022 Redistributable (x64)' 'Microsoft.VCRedist.2015+.x64' '14.40.33810' 'winget'),(Format-Row 'Microsoft Visual C++ 2015-2022 Redistributable (x86)' 'Microsoft.VCRedist.2015+.x86' '14.40.33810' 'winget'))
    show=(& $show 'Microsoft Visual C++ 2015-2022 Redistributable (x64)' 'Microsoft.VCRedist.2015+.x64')
}
$x=Get-YumProgramCatalogInfo -Name 'Microsoft Visual C++ 2015-2022 Redistributable (x64) - 14.40.33810' -Publisher 'Microsoft Corporation'
Assert-That ($x.Ok -and $script:last -match '^show --id Microsoft\.VCRedist\.2015\+\.x64 --exact') ('The x64 redistributable finds the x64 entry: {0}' -f $script:last)

# The catalogue's current name for it: "Microsoft Visual C++ v14 Redistributable (x64)".
$script:calls=@()
function Invoke-YumWingetReadTimed { param([string]$Winget,[string[]]$Arguments,[int]$TimeoutSec=25) $script:calls+=,($Arguments -join ' '); $script:last=($Arguments -join ' '); [pscustomobject]@{Code=0;Lines=@($script:answers[$Arguments[0]]);TimedOut=$false} }
$script:answers.search=@((Format-Row 'Name' 'Id' 'Version' 'Source'),('-'*110),(Format-Row 'Microsoft Visual C++ v14 Redistributable (x64)' 'Microsoft.VCRedist.2015+.x64' '14.44.35211' 'winget'),(Format-Row 'Microsoft Visual C++ v14 Redistributable (x86)' 'Microsoft.VCRedist.2015+.x86' '14.44.35211' 'winget'))
$x=Get-YumProgramCatalogInfo -Name 'Microsoft Visual C++ 2015-2022 Redistributable (x64) - 14.40.33810' -Publisher 'Microsoft Corporation'
Assert-That (@($script:calls | Where-Object { $_ -match '^search --name Microsoft Visual C\+\+ v14 Redistributable ' }).Count -eq 1 -and $script:last -match '^show --id Microsoft\.VCRedist\.2015\+\.x64 --exact') ('"2015-2022" is searched as the catalogue''s "v14" and finds the x64 entry: {0}' -f ($script:calls -join ' | '))
# 3. The window uses it: on close and at the 90 s limit.
$up=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\UninstallerPage.ps1'))
Assert-That ($up -match "Add_Closed\(\{param\(\`$s,\`$e\) \`$x=\`$s\.Tag; try\{ \`$x\.Timer\.Stop\(\) \}catch\{\}; Stop-YumProgramInfoLookup -State \`$x \}\)" -and $up -match '\$s\.Stop\(\); Stop-YumProgramInfoLookup -State \$x') 'Closing and the time limit both cancel without waiting.'
Assert-That ($up -notmatch '\$x\.Ps\.Stop\(\)') 'Nothing calls the blocking Stop() on the window''s thread.'
'ProgramInfoCancelTest passed.'
