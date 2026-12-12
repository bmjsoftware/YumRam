#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
Shows the game results people chose to share (5.28.7, kind "yumram-game-sessions"): per game, how many PCs, how long
it was played, and per CPU care level the typical CPU and graphics load, lowest free memory, top-ups and heat.
Every row is checked with Test-YumGameSessionsPayload first, like YUMRAM does before sending.

Sources (any of them):
  -Server <url> -Token <export token>   the YUMRAM results server (GET <server>/export?token=...)
  -ExportFile <file>                    a saved copy of that export
  -GitHubIssues                         "[Game results]" issues (label "benchmark") in the YUMRAM repository
  -IssuesFile <file>                    a saved copy of the issues API answer (tests, offline)
Options:
  -Pcs                 also list each PC (CPU, graphics card, RAM, laptop/desktop) per game
  -Csv <file>          also save the per-game table as a spreadsheet file

  powershell -NoProfile -ExecutionPolicy Bypass -File Tools\Show-CommunityGames.ps1 -GitHubIssues
#>
param([string]$Server='',[string]$Token='',[string]$ExportFile='',[switch]$GitHubIssues,[string]$IssuesFile='',[string]$Repo='bmjsoftware/YumRam',[switch]$Pcs,[string]$Csv='',[switch]$PassThru)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$script:Yum=@{Config=@{Version=''}}
. (Join-Path $root 'Core\Community.ps1')
[Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$subs=New-Object System.Collections.Generic.List[object]
if($Server){
    if(-not $Token){ throw 'Give -Token (the EXPORT_TOKEN you set on the results server).' }
    foreach($x in @(Invoke-RestMethod -Uri ('{0}/export?token={1}' -f $Server.TrimEnd('/'),[uri]::EscapeDataString($Token)) -Headers @{'User-Agent'='YUMRAM-Community-Viewer'})){ $subs.Add($x) }
}
if($ExportFile){ foreach($x in @(Get-Content -LiteralPath $ExportFile -Raw | ConvertFrom-Json)){ $subs.Add($x) } }
$fromIssues={ param($issues)
    foreach($i in @($issues)){
        if([string]$i.state_reason -eq 'not_planned'){ continue }
        $m=[regex]::Match([string]$i.body,'(?s)```json\s*(\{.*\})\s*```'); if(-not $m.Success){ $m=[regex]::Match([string]$i.body,'(?s)(\{.*"Kind"\s*:\s*"yumram-game-sessions".*\})') }
        if($m.Success){ try{ $subs.Add(($m.Groups[1].Value | ConvertFrom-Json)) }catch{} }
    }
}
if($IssuesFile){ & $fromIssues (Get-Content -LiteralPath $IssuesFile -Raw | ConvertFrom-Json) }
if($GitHubIssues){
    for($page=1;$page -le 10;$page++){
        $issues=Invoke-RestMethod -Uri ('https://api.github.com/repos/{0}/issues?labels=benchmark&state=all&per_page=100&page={1}' -f $Repo,$page) -Headers @{'User-Agent'='YUMRAM-Community-Viewer';'Accept'='application/vnd.github+json'}
        if(@($issues).Count -eq 0){ break }
        & $fromIssues $issues
    }
}

$ok=@(); $rejected=0
foreach($s in $subs){ if([string]$s.Kind -ne 'yumram-game-sessions'){ continue }; if(Test-YumGameSessionsPayload -Payload $s){ $rejected++ }else{ $ok+=$s } }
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
