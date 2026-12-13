#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.7 (user: "look it up should show in a pop-up; I'd rather the program retrieve the information than call Google,
# but it's a nice fallback"): Uninstaller > Look it up opens a window filled from Windows' package catalogue (winget);
# the free AI answer / Wikipedia only when that has nothing; "Ask Google AI" last. winget is never run here.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

# 1. "winget show" is read: name, id, description (several lines), homepage, licence, tags; the Installer part ignored.
$show=@('Found Steam [Valve.Steam]','Version: 2.10.91.91','Publisher: Valve Corporation','Publisher Url: https://www.valvesoftware.com/','Author: Valve Corporation','Moniker: steam','Description:','  Steam is the ultimate destination for playing games.','  Steam is a video game store.','Homepage: https://store.steampowered.com/about/','License: Proprietary','Documentation:','  Refunds: https://store.steampowered.com/steam_refunds/','Tags:','  game','  store','Installer:','  Installer Type: nullsoft','  Installer Url: https://cdn.example/SteamSetup.exe')
$i=ConvertFrom-YumWingetShow -Lines $show
Assert-That ($i.Read -and $i.Id -eq 'Valve.Steam' -and $i.Name -eq 'Steam') 'Name and id read.'
Assert-That ($i.Description -eq 'Steam is the ultimate destination for playing games. Steam is a video game store.') ('The description lines are joined: {0}' -f $i.Description)
Assert-That ($i.Homepage -eq 'https://store.steampowered.com/about/' -and $i.License -eq 'Proprietary' -and $i.Publisher -eq 'Valve Corporation') 'Homepage, licence and publisher read.'
Assert-That ((@($i.Tags) -join ',') -eq 'game,store') 'Tags read; the documentation and installer lines are not tags.'
Assert-That (-not (ConvertFrom-YumWingetShow -Lines @('Keine Pakete gefunden.')).Read) 'Another language or no package: not read (never guessed).'

# 2. Which catalogue entry belongs to the installed program (winget itself is replaced by canned answers).
$script:calls=@()
function Get-YumWingetPath { 'C:\fake\winget.exe' }
$listSteam=@('Name       Id                      Version    Source','-----------------------------------------------------','Steam      Valve.Steam             2.10.91.91 winget','SteamPatch ARP\User\X64\SteamPatch 1.0.5      ')
$listArp=@('Name       Id                        Version','-------------------------------------------------','SteamPatch ARP\User\X64\SteamPatch   1.0.5')
$searchMany=@('Name          Id                 Version Match       Source','----------------------------------------------------------------','Tool Pro      Some.ToolPro       1.0     Tag: tool   winget','Tool Helper   Other.ToolHelper   2.0     Tag: tool   winget')
$script:answers=@{}
function Invoke-YumWingetReadTimed { param([string]$Winget,[string[]]$Arguments,[int]$TimeoutSec=25) $script:calls+=,($Arguments -join ' '); $k=$Arguments[0]; $a=$script:answers[$k]; if($a -eq 'TIMEOUT'){ return [pscustomobject]@{Code=-1;Lines=@();TimedOut=$true} }; return [pscustomobject]@{Code=0;Lines=@($a);TimedOut=$false} }
$script:answers=@{list=$listSteam;show=$show;search=@()}
$r=Get-YumProgramCatalogInfo -Name 'Steam' -Publisher 'Valve Corporation'
Assert-That ($r.Ok -and $r.Info.Id -eq 'Valve.Steam') 'Steam: the installed match from "winget list".'
Assert-That ($script:calls[-1] -match '^show --id Valve\.Steam --exact --source winget') ('Then "winget show" for that exact id: {0}' -f $script:calls[-1])
$script:calls=@(); $script:answers=@{list=$listArp;show=$show;search=$searchMany}
$r=Get-YumProgramCatalogInfo -Name 'Tool' -Publisher 'Nobody'
Assert-That (-not $r.Ok -and $r.Why -match 'not in Windows'' package catalogue' -and @($script:calls | Where-Object { $_ -match '^show' }).Count -eq 0) 'No exact name in the search: nothing is shown (never a guess).'
$script:answers=@{list=$listArp;show=$show;search=@('Name   Id            Version Source','-------------------------------------','Tool   Acme.Tool     1.0     winget')}
$r=Get-YumProgramCatalogInfo -Name 'Tool 3.2' -Publisher 'Acme'
Assert-That ($r.Ok) 'An exact name in the catalogue search (version number left out) is used.'
$script:answers=@{list='TIMEOUT'}
$r=Get-YumProgramCatalogInfo -Name 'Steam'
Assert-That (-not $r.Ok -and $r.Why -match 'did not answer in time') 'A catalogue that hangs is stopped and said plainly.'

# 3. The order: catalogue first; AI / Wikipedia only without a catalogue description and with online lookups on.
$script:online=0
function Get-YumProgramOnlineSummary { param([string]$Name,[string]$Publisher) $script:online++; [pscustomobject]@{Ok=$true;Text='An AI answer.';Url='';Title='';Source='AI'} }
$script:answers=@{list=$listSteam;show=$show}
$x=Get-YumProgramInfo -Name 'Steam' -Online $true
Assert-That ($x.Catalog.Ok -and $null -eq $x.Online -and $script:online -eq 0) 'Found in the catalogue: nothing is sent anywhere else.'
$script:answers=@{list=$listArp;search=@()}
$x=Get-YumProgramInfo -Name 'SteamPatch' -Online $true
Assert-That (-not $x.Catalog.Ok -and $x.Online.Ok -and $script:online -eq 1) 'Not in the catalogue: the free AI answer / Wikipedia.'
$x=Get-YumProgramInfo -Name 'SteamPatch' -Online $false
Assert-That ($null -eq $x.Online -and $x.OnlineOff -and $script:online -eq 1) 'Online lookups off: nothing is sent.'

# 4. The window.
$prog=[pscustomobject]@{Name='Steam';Publisher='Valve Corporation';SubTitle='Valve Corporation · 2.10';SizeText='400 MB';DateText='3 May 2026';Why='Keep it if you play games from Steam.';DescText='A game store.'}
$fake=@{Ui=@{Items=[pscustomobject]@{SelectedItem=$prog}}}
$st=Show-YumProgramInfoWindow -State $fake -NoShow
Assert-That ($st.Ui.Heading.Text -eq 'Steam' -and $st.Ui.What.Text -eq 'A game store.' -and $st.Ui.Advice.Text -match 'Keep it' -and $st.Ui.Advice.Text -match '400 MB') 'It opens with what YUMRAM knows itself and its advice.'
$script:answers=@{list=$listSteam;show=$show}
Set-YumProgramInfoResult -State $st -Result (Get-YumProgramInfo -Name 'Steam' -Online $true)
Assert-That ($st.Ui.What.Text -match 'ultimate destination' -and $st.Ui.Source.Text -match 'package catalogue \(winget\): Valve\.Steam' -and $st.Ui.BusyStrip.Visibility -eq 'Collapsed') 'Then the catalogue''s description, with where it came from.'
Assert-That ($st.Ui.Homepage.Visibility -eq 'Visible' -and $st.Url -eq 'https://store.steampowered.com/about/' -and $st.Ui.FactsText.Text -match 'Licence: Proprietary') 'Maker''s website and details shown.'
$st=Show-YumProgramInfoWindow -State $fake -NoShow
Set-YumProgramInfoResult -State $st -Result ([pscustomobject]@{Catalog=[pscustomobject]@{Ok=$false;Info=$null;Why='"Steam" is not in Windows'' package catalogue.'};Online=$null;OnlineOff=$true})
Assert-That ($st.Ui.What.Text -eq 'A game store.' -and $st.Ui.Source.Text -match 'Looking up unknown programs online is off' -and $st.Ui.Source.Text -match 'Search the web' -and $st.Ui.Homepage.Visibility -ne 'Visible') 'Nothing found: YUMRAM''s own note stays and Search the web is offered.'
$up=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\UninstallerPage.ps1'))
Assert-That ($up -match "ProgramInfo\.xaml" -and $up -match 'if\(\$sec -lt 90\)\{ return \}' -and $up -match 'Stop-YumProgramInfoLookup -State \$x') 'The window has a time limit and stops the lookup when closed or late.'

# 5. The background job's modules load on their own and have what the lookup needs.
$ps=[powershell]::Create()
try{
    [void]$ps.AddScript({ param([string]$Root) foreach($m in 'Core\Logging.ps1','Core\Config.ps1','Core\Security.ps1','Core\Uninstaller.ps1'){ . (Join-Path $Root $m) }; @('Get-YumProgramInfo','Get-YumProgramCatalogInfo','Get-YumWingetPath','Read-YumWingetTables','ConvertTo-YumWingetPackageRows','Get-YumProgramOnlineSummary','ConvertTo-YumCleanProgramName','ConvertTo-YumCleanPublisher') | Where-Object { -not (Get-Command $_ -ErrorAction SilentlyContinue) } }).AddArgument($repoRoot)
    $missing=@($ps.Invoke())
    Assert-That ($missing.Count -eq 0 -and -not $ps.HadErrors) ('The background lookup has every function it needs (missing: {0}).' -f ($missing -join ', '))
} finally { $ps.Dispose() }
'ProgramInfoTest passed.'
