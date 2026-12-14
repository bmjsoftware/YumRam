#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
Shows the game results people chose to share (5.28.7, kind "yumram-game-sessions"): per game, how many PCs, how long
it was played, and per CPU care level the typical CPU and graphics load, lowest free memory, top-ups and heat.
Every row is checked with Test-YumGameSessionsPayload first, like YUMRAM does before sending.

Shared results are private: they live only in the maintainer's results server and are read with the EXPORT_TOKEN.
Keep exports and spreadsheets OUTSIDE this folder (they are never committed).

Sources (any of them):
  -Server <url> [-Token <export token>]  the YUMRAM results server (token sent as "Authorization: Bearer"; without
                                         -Token the YUMRAM_EXPORT_TOKEN environment variable is used)
  -ExportFile <file>                     a saved copy of that export
Options:
  -Pcs                 also list each PC (CPU, graphics card, RAM, laptop/desktop) per game
  -Csv <file>          also save the per-game table as a spreadsheet file (outside this folder)

  powershell -NoProfile -ExecutionPolicy Bypass -File Tools\Show-CommunityGames.ps1 -Server https://<worker-url> -Pcs
#>
param([string]$Server='',[string]$Token='',[string]$ExportFile='',[switch]$Pcs,[string]$Csv='',[switch]$PassThru)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$script:Yum=@{Config=@{Version=''}}
. (Join-Path $root 'Core\Community.ps1')
. (Join-Path $root 'Core\Games.ps1')   # 5.28.9: Test-YumNameHasPersonal, used by the payload check
[Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
if($Csv){ $full=[IO.Path]::GetFullPath($Csv); if($full.StartsWith(([IO.Path]::GetFullPath($root).TrimEnd('\')+'\'),[StringComparison]::OrdinalIgnoreCase)){ throw 'Save the spreadsheet outside the YUMRAM folder (shared results are never committed).' } }

$subs=New-Object System.Collections.Generic.List[object]
if($Server){
    if(-not $Token){ $Token=[string]$env:YUMRAM_EXPORT_TOKEN }
    if(-not $Token){ throw 'Give -Token or set YUMRAM_EXPORT_TOKEN (the EXPORT_TOKEN you set on the results server).' }
    # PowerShell 5.1 hands a JSON array over as one object: store it first, then go through it.
    $got=Invoke-RestMethod -Uri ('{0}/export' -f $Server.TrimEnd('/')) -Headers @{'User-Agent'='YUMRAM-Community-Viewer';'Authorization'=('Bearer '+$Token)}
    foreach($x in @($got)){ $subs.Add($x) }
}
if($ExportFile){ $got=Get-Content -LiteralPath $ExportFile -Raw | ConvertFrom-Json; foreach($x in @($got)){ $subs.Add($x) } }
$ok=@(); $rejected=0
foreach($s in $subs){ if([string]$s.Kind -ne 'yumram-game-sessions'){ continue }; if(Test-YumGameSessionsPayload -Payload $s -PersonalWords @()){ $rejected++ }else{ $ok+=$s } }
function Get-Median([object[]]$v){ $s=@($v | Where-Object { $null -ne $_ } | ForEach-Object { [double]$_ } | Sort-Object); if($s.Count -eq 0){ return $null }; $m=[int][math]::Floor($s.Count/2); if($s.Count % 2){ return [math]::Round($s[$m],1) }; return [math]::Round(($s[$m-1]+$s[$m])/2,1) }

$rows=@(); $pcRows=@()
foreach($s in $ok){ foreach($g in @($s.Games)){ $rows+=[pscustomobject]@{Game=[string]$g.Game;Care=[string]$g.CareLevel;Pc=('{0} | {1} | {2} GB | {3}' -f $s.Machine.Cpu,$s.Machine.Gpu,$s.Machine.RamGB,$(if($s.Machine.Laptop){'laptop'}else{'desktop'}));G=$g} } }
$table=foreach($byGame in @($rows | Group-Object Game | Sort-Object { -(@($_.Group | Select-Object -ExpandProperty Pc -Unique).Count) },Name)){
    foreach($byCare in @($byGame.Group | Group-Object Care | Sort-Object Name)){
        $gs=@($byCare.Group | ForEach-Object { $_.G })
        [pscustomobject]@{
            Game=$byGame.Name; CareLevel=$byCare.Name; PCs=@($byCare.Group | Select-Object -ExpandProperty Pc -Unique).Count
            Hours=[math]::Round((@($gs | ForEach-Object { [double]$_.Minutes }) | Measure-Object -Sum).Sum/60,1)
            CpuAvg=Get-Median @($gs | ForEach-Object { $_.CpuAvg }); GpuMax=Get-Median @($gs | ForEach-Object { $_.GpuMax })
            LowestFreeGB=Get-Median @($gs | ForEach-Object { $_.LowestFreeGB }); TopUps=(@($gs | ForEach-Object { [int]$_.TopUps }) | Measure-Object -Sum).Sum
            HottestC=Get-Median @($gs | ForEach-Object { $_.HottestC })
        }
    }
    if($Pcs){ foreach($pc in @($byGame.Group | Select-Object -ExpandProperty Pc -Unique)){ $pcRows+=[pscustomobject]@{Game=$byGame.Name;PC=$pc} } }
}
Write-Host ('{0} shared game results read, {1} rejected, {2} games, {3} different PCs.' -f @($subs | Where-Object { [string]$_.Kind -eq 'yumram-game-sessions' }).Count,$rejected,@($rows | Select-Object -ExpandProperty Game -Unique).Count,@($rows | Select-Object -ExpandProperty Pc -Unique).Count)
if(@($table).Count){ $table | Format-Table -AutoSize | Out-String -Width 220 | Write-Host }else{ Write-Host 'Nothing shared yet.' }
if($Pcs -and $pcRows.Count){ $pcRows | Format-Table -AutoSize | Out-String -Width 220 | Write-Host }
if($Csv -and @($table).Count){ $table | Export-Csv -LiteralPath $Csv -NoTypeInformation -Encoding UTF8; Write-Host ('Saved {0}' -f $Csv) }
if($PassThru){ return $table }
