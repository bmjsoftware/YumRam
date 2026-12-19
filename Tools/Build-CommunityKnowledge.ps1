#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
Builds Community\cpu-community.json (PUBLIC, on GitHub) from the opt-in results people shared privately with the
YUMRAM results server (Docs/COMMUNITY.md). 5.28.7: only combined numbers are published - medians and counts, and only
for a CPU (Cpus) or a game and memory group (Games) with 3 or more contributing PCs. Nothing about one person or one
PC is ever written to this file, and shared results never go to GitHub.

  -Account <id> -Namespace <id>
                       5.28.9: the results server combines the shared results itself once a day (groups of 3+ PCs only)
                       into its private key "summary:public". This reads it through Cloudflare's KV API with the
                       read-only token in YUMRAM_KV_READ_TOKEN (Tools\CommunityKv.ps1), checks it with
                       Test-YumCommunitySummary and writes it as it is - this file is the one public output.
  -SummaryFile <file>  a saved copy of that summary
  -ExportFile <file>   a saved copy of the stored results themselves (Tools\Show-CommunityGames.ps1 -SaveFile), kept
                       OUTSIDE this folder - the same numbers, combined here

Every submission must pass Test-YumCommunityPayload (the same check YUMRAM uses before sending). Per CPU and per
(game class, load) the MEDIAN 1 % low per level is stored, so one odd PC cannot move the result.

  powershell -NoProfile -ExecutionPolicy Bypass -File Tools\Build-CommunityKnowledge.ps1 -Account <account id> -Namespace <KV namespace id>
#>
param([string]$ExportFile='',[string]$Account='',[string]$Namespace='',[string]$SummaryFile='',[string]$Out='',[int]$MinPcs=3)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
# 2026-12-19 (CEO, QA): publishing is ON HOLD. A number in a game row could rest on 1 or 2 PCs (the "ran very hot"
# shares; the lowest-free-memory median), which breaks the 3-PC promise. Until the results server and this tool carry
# the "every published number from 3 or more PCs" rule (PR #112, with the 5.30.0 server change), this tool does not
# write the public file: without -Out it stops here, and -Out must name a file outside the repository (QA: naming the
# public file itself, or any file in the repository, would get round the hold).
$holdText='Publishing the public tips file is on hold (a published number could rest on fewer than 3 PCs; see PR #112). Nothing was written. For a check, give -Out <a file outside the repository>.'
if(-not $Out){ throw $holdText }
# A long-path or device prefix names the same file; take it off before comparing. The test also pins the public file itself.
$outPlain=$Out -replace '^\\\\[?.]\\UNC\\','\\' -replace '^\\\\[?.]\\',''
$outFull=[IO.Path]::GetFullPath($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($outPlain))
$rootFull=[IO.Path]::GetFullPath($root).TrimEnd('\')+'\'
if($outFull.StartsWith($rootFull,[StringComparison]::OrdinalIgnoreCase)){ throw $holdText }
$script:Yum=@{Config=@{Version=''}}
. (Join-Path $root 'Core\Community.ps1')
. (Join-Path $root 'Core\Games.ps1')   # 5.28.7: Get-YumRamBand for the Games section

if($Account -or $Namespace -or $SummaryFile){
    # 5.28.9: the server already combined the results (summary:public) - check it and publish it as it is.
    if($SummaryFile){ $doc=Get-Content -LiteralPath $SummaryFile -Raw | ConvertFrom-Json }
    else{ . (Join-Path $PSScriptRoot 'CommunityKv.ps1'); $doc=Read-YumResultsKvValue -Account $Account -Namespace $Namespace -Key 'summary:public' }
    if($null -eq $doc){ throw 'The results server has no summary yet (its first daily run makes it).' }
    $why=Test-YumCommunitySummary -Doc $doc -MinPcs $MinPcs
    if($why){ throw ('The summary was not written: {0}.' -f $why) }
    ConvertTo-Json -InputObject $doc -Depth 8 | Set-Content -LiteralPath $Out -Encoding UTF8
    Write-Host ('Summary of {0}: {1} CPUs, {2} game rows -> {3}' -f [string]$doc.Updated,@($doc.Cpus).Count,@($doc.Games).Count,$Out)
    return
}
if(-not $ExportFile){ throw 'Give -Account and -Namespace (the results server''s summary), -SummaryFile or -ExportFile.' }
$subs=New-Object System.Collections.Generic.List[object]
$authorOf=@{}   # no accounts: results arrive from the results server only
$arr=Get-Content -LiteralPath $ExportFile -Raw | ConvertFrom-Json; foreach($x in @($arr)){ [void]$subs.Add($x) }$ok=@();$rejected=0
foreach($s in $subs){ if([string]$s.Kind -eq 'yumram-game-sessions'){ continue }; if(Test-YumCommunityPayload -Payload $s){$rejected++}else{$ok+=$s} }   # 5.28.7: game results are read by Show-CommunityGames.ps1
# The same results posted twice count once.
$seen=@{};$unique=@();foreach($s in $ok){ $k=(ConvertTo-Json -InputObject $s.Results -Depth 5 -Compress)+'|'+[string]$s.Machine.Cpu; if(-not $seen.ContainsKey($k)){$seen[$k]=$true;$unique+=$s} }

# One PC, one vote (5.28.8). There is no ID, so a PC is the hardware it shared: CPU, cores, threads, cache groups,
# laptop or desktop and Windows build. A PC that shared many times counts once (its newest result); two identical PCs
# on the same Windows build also count once, so the 3-PC bar can only be under-counted, never reached by one PC.
$pcKey={ param($s) $m=$s.Machine; '{0}|{1}|{2}|{3}|{4}|{5}' -f (Get-YumCpuKey ([string]$m.Cpu)),[int]$m.Cores,[int]$m.Threads,[int]$m.CacheGroups,[bool]$m.Laptop,[string]$m.Windows }
$unique=@($unique | Group-Object { & $pcKey $_ } | ForEach-Object { @($_.Group | Sort-Object { [string]$_.Day })[-1] })
function Get-Median([double[]]$v){ $s=@($v | Sort-Object); if($s.Count -eq 0){return 0}; $m=[int][math]::Floor($s.Count/2); if($s.Count % 2){return $s[$m]}; return ($s[$m-1]+$s[$m])/2 }
$cpus=@()
foreach($g in @($unique | Group-Object { Get-YumCpuKey ([string]$_.Machine.Cpu) })){
    $first=$g.Group[0].Machine
    # 5.28.8 (QA claim check of Docs/SHARED-DATA.md): laptop, hybrid and cache groups are what most of the PCs in the
    # group said (one vote per PC, ties go to the more common default: desktop, not hybrid, the smaller cache count) -
    # never one person's value. Cores and threads are part of the CPU key's family and come from the same vote.
    $vote=Get-YumMajorityMachine -Machines @($g.Group | ForEach-Object { $_.Machine })
    $kn=@()
    $rows=@($g.Group | ForEach-Object { $_.Results })
    foreach($cg in @($rows | Group-Object { '{0}|{1}' -f $_.GameClass,$_.Load })){
        $parts=$cg.Name -split '\|'
        $low=[ordered]@{};foreach($lv in 'Off','Gentle','Balanced','Strong'){ $low[$lv]=[math]::Round((Get-Median @($cg.Group | ForEach-Object { [double]$_.Low1.$lv })),1,[MidpointRounding]::AwayFromZero) }
        $kn+=[ordered]@{GameClass=$parts[0];Load=$parts[1];Samples=$cg.Count;Low1=$low}
    }
    $cpus+=[ordered]@{Key=$g.Name;Name=[string]$first.Cpu;Cores=[int]$vote.Cores;Threads=[int]$vote.Threads;Hybrid=[bool]$vote.Hybrid;CacheGroups=[int]$vote.CacheGroups;Laptop=[bool]$vote.Laptop;Contributors=$g.Count;Knowledge=$kn}
}
# 5.28.7: publish a CPU only with 3 or more contributors - nothing about one or two PCs goes public.
$hidden=@($cpus | Where-Object { [int]$_.Contributors -lt $MinPcs }).Count
$cpus=@($cpus | Where-Object { [int]$_.Contributors -ge $MinPcs })
# 5.28.7: real games played (opt-in), per game and memory group, for every YUMRAM to use (Core\Games.ps1).
$gameSubs=@($subs | Where-Object { [string]$_.Kind -eq 'yumram-game-sessions' -and -not (Test-YumGameSessionsPayload -Payload $_ -PersonalWords @()) })   # @(): not this PC's names - the senders' were checked on their PCs
$games=@(New-YumGameKnowledge -Submissions $gameSubs -AuthorOf $authorOf -MinPcs $MinPcs)
$doc=[ordered]@{Schema=1;Updated=(Get-Date).ToString('yyyy-MM-dd');Note='Combined YUMRAM game results (medians and counts only). Built by Tools/Build-CommunityKnowledge.ps1 from opt-in results. Only CPUs and games with 3 or more contributing PCs are listed.';Cpus=$cpus;Games=$games}
ConvertTo-Json -InputObject $doc -Depth 8 | Set-Content -LiteralPath $Out -Encoding UTF8
Write-Host ('{0} submissions read, {1} rejected, {2} unique, {3} CPUs published ({7} with fewer than {8} PCs kept private), {4} game rows from {5} game results -> {6}' -f $subs.Count,$rejected,$unique.Count,$cpus.Count,$games.Count,$gameSubs.Count,$Out,$hidden,$MinPcs)
