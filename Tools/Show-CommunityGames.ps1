#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
Shows the game results people chose to share (5.28.7, kind "yumram-game-sessions"): per game, how many PCs, how long
it was played, and per CPU care level the typical CPU and graphics load, lowest free memory, top-ups and heat.
Every row is checked with Test-YumGameSessionsPayload first, like YUMRAM does before sending.

Shared results are private: they live only in the results server's Cloudflare KV store. 5.28.9: the server has no
export any more; this reads the store through Cloudflare's own KV API with the owner's READ-ONLY API token (only the
permission "Workers KV Storage: Read"). Keep saved copies and spreadsheets OUTSIDE this folder (never committed).

Sources (any of them):
  -Account <id> -Namespace <id> [-Token <token>]  the KV store (without -Token the YUMRAM_KV_READ_TOKEN environment
                                                 variable is used; the token is sent only to api.cloudflare.com)
  -ExportFile <file>                             a saved copy (-SaveFile)
Options:
  -Pcs                 also list each PC (CPU, graphics card, RAM, laptop/desktop) per game
  -Csv <file>          also save the per-game table as a spreadsheet file (outside this folder)
  -SaveFile <file>     also save the results read (for Tools\Build-CommunityKnowledge.ps1 -ExportFile; outside this folder)

  powershell -NoProfile -ExecutionPolicy Bypass -File Tools\Show-CommunityGames.ps1 -Account <account id> -Namespace <KV namespace id> -Pcs
#>
param([string]$Account='',[string]$Namespace='',[string]$Token='',[string]$ExportFile='',[switch]$Pcs,[string]$Csv='',[string]$SaveFile='',[switch]$PassThru)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$script:Yum=@{Config=@{Version=''}}
. (Join-Path $root 'Core\Community.ps1')
. (Join-Path $root 'Core\Games.ps1')   # 5.28.9: Test-YumNameHasPersonal, used by the payload check
[Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
foreach($f in @($Csv,$SaveFile | Where-Object { $_ })){ $full=[IO.Path]::GetFullPath($f); if($full.StartsWith(([IO.Path]::GetFullPath($root).TrimEnd('\')+'\'),[StringComparison]::OrdinalIgnoreCase)){ throw 'Save it outside the YUMRAM folder (shared results are never committed).' } }
. (Join-Path $PSScriptRoot 'CommunityKv.ps1')

$subs=New-Object System.Collections.Generic.List[object]
if($Account -or $Namespace){ foreach($x in @(Read-YumResultsKv -Account $Account -Namespace $Namespace -Token $Token)){ $subs.Add($x) } }
if($SaveFile){ ConvertTo-Json -InputObject @($subs.ToArray()) -Depth 8 | Set-Content -LiteralPath $SaveFile -Encoding UTF8 }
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
