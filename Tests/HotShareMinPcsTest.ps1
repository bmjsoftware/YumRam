#requires -Version 5.1
# 2026-12-19 (QA): a game's "ran very hot" shares (HotLaptopShare / HotDesktopShare) come only from 3 or more PCs of that
# kind. A row needs 3 PCs in total, so it can hold 1 or 2 laptops: their share would tell one player how the other's PC
# ran. Below 3 of a kind the share is null ("not known") - present and null, because every published YUMRAM reads a
# missing field as an error and loses the whole row, and null as "no tip". Checked on all three sides: YUMRAM's own
# builder, the results server (the real Server\community-worker.js in Node.js, with a stand-in store; nothing is sent)
# and Tools\Build-CommunityKnowledge.ps1, which leaves the shares out of a summary that does not carry the rule
# (HotShareMinPcs). Files go to a sandbox under C:\YUMRAM-testdata on a PC.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

# ---- 1. the results server's source
$src=[IO.File]::ReadAllText((Join-Path $repo 'Server\community-worker.js'))
Assert-That ($src.Contains('const HOT_SHARE_MIN_PCS = MIN_PCS;')) 'The share minimum is the 3-PC minimum.'
Assert-That ($src.Contains('HotLaptopShare: lap.length >= HOT_SHARE_MIN_PCS ?') -and $src.Contains('HotDesktopShare: desk.length >= HOT_SHARE_MIN_PCS ?')) 'Both shares need 3 or more PCs of their kind.'
Assert-That ($src -notmatch 'lap\.length \?' -and $src -notmatch 'desk\.length \?') 'No share from "any PC of that kind" is left.'
Assert-That ($src.Contains('HotShareMinPcs: HOT_SHARE_MIN_PCS')) 'The summary says which minimum its shares were made with.'

. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false

# ---- 2. YUMRAM's own builder (New-YumGameKnowledge)
$mkSub={ param([string]$cpu,[bool]$lap,[double]$hot) [pscustomobject]@{Schema=1;Kind='yumram-game-sessions';App='5.29.1';Day='2026-12-18';Machine=[pscustomobject]@{Cpu=$cpu;CpuKey=$cpu.ToLower();Cores=8;Threads=16;Hybrid=$false;Laptop=$lap;Windows='Windows 11 build 26100';Gpu='GPU';RamGB=16};Games=@([pscustomobject]@{Game='SHAREGAME';CareLevel='Balanced';Sessions=1;Minutes=60;CpuAvg=40;CpuMax=80;GpuMax=99;LowestFreeGB=4.0;TopUps=0;HottestC=$hot;OnBattery=$false})} }
# QA's case: 3 PCs, 2 laptops, 1 of them very hot; the one desktop very hot too.
$three=@((& $mkSub 'CPU A' $true 96),(& $mkSub 'CPU B' $true 80),(& $mkSub 'CPU C' $false 91))
$kn=@(New-YumGameKnowledge -Submissions $three)
Assert-That ($kn.Count -eq 1 -and [int]$kn[0].Pcs -eq 3) ('3 PCs make one row ({0})' -f $kn.Count)
$k=$kn[0]
Assert-That ($k.Contains('HotLaptopShare') -and $null -eq $k.HotLaptopShare) ('2 laptops, 1 hot: no laptop share ({0})' -f (ConvertTo-Json $k -Compress))
Assert-That ($k.Contains('HotDesktopShare') -and $null -eq $k.HotDesktopShare) ('1 desktop, hot: no desktop share ({0})' -f (ConvertTo-Json $k -Compress))
$kText=ConvertTo-Json $k -Compress
Assert-That ($kText.Contains('"HotLaptopShare":null') -and $kText.Contains('"HotDesktopShare":null')) ('Written as null, not left out and not 0: {0}' -f $kText)
# 3 laptops (1 hot) and 3 desktops (none hot): real shares, and 0 means "3 or more, none ran hot".
$six=@((& $mkSub 'CPU A' $true 96),(& $mkSub 'CPU B' $true 80),(& $mkSub 'CPU C' $true 81),(& $mkSub 'CPU D' $false 70),(& $mkSub 'CPU E' $false 71),(& $mkSub 'CPU F' $false 72))
$k6=@(New-YumGameKnowledge -Submissions $six)[0]
Assert-That ([int]$k6.Pcs -eq 6 -and [double]$k6.HotLaptopShare -eq 0.33 -and $null -ne $k6.HotDesktopShare -and [double]$k6.HotDesktopShare -eq 0) ('3 of a kind give a share: {0}' -f (ConvertTo-Json $k6 -Compress))
# A laptop without a temperature reading does not count towards the 3.
$noReading=@((& $mkSub 'CPU A' $true 96),(& $mkSub 'CPU B' $true 97),(& $mkSub 'CPU C' $true 0))
$kNo=@(New-YumGameKnowledge -Submissions $noReading)[0]
Assert-That ([int]$kNo.Pcs -eq 3 -and $null -eq $kNo.HotLaptopShare) ('3 laptops, only 2 with a reading: no share ({0})' -f (ConvertTo-Json $kNo -Compress))

# ---- 3. what YUMRAM does with such a row (Get-YumCommunityGameInfo): null and "left out" are "not known"
$doc=(ConvertTo-Json -InputObject ([pscustomobject]@{Schema=1;Cpus=@();Games=@([pscustomobject]$k)}) -Depth 6) | ConvertFrom-Json
$info=Get-YumCommunityGameInfo -Game 'SHAREGAME' -TotalGB 16 -Doc $doc
Assert-That ($null -ne $info -and [int]$info.Pcs -eq 3 -and -not [bool]$info.HotLaptops -and -not [bool]$info.HotDesktops -and -not [bool]$info.RunsLow) 'A row with null shares is still used, with no "runs hot" tip.'
$row={ param($extra) $o=[ordered]@{Game='SHAREGAME';RamBand='16';Pcs=3;Hours=3.0}; foreach($e in $extra.GetEnumerator()){ $o[$e.Key]=$e.Value }; (ConvertTo-Json -InputObject ([pscustomobject]@{Schema=1;Cpus=@();Games=@([pscustomobject]$o)}) -Depth 6) | ConvertFrom-Json }
$iMissing=Get-YumCommunityGameInfo -Game 'SHAREGAME' -TotalGB 16 -Doc (& $row ([ordered]@{LowFreeGB=1.0;TopUpsPerHour=0}))
Assert-That ($null -ne $iMissing -and [bool]$iMissing.RunsLow -and -not [bool]$iMissing.HotLaptops -and -not [bool]$iMissing.HotDesktops) 'A row without the share fields is still used (low memory tip kept, no "runs hot" tip).'
$iNoLow=Get-YumCommunityGameInfo -Game 'SHAREGAME' -TotalGB 16 -Doc (& $row ([ordered]@{LowFreeGB=$null;TopUpsPerHour=0;HotLaptopShare=$null;HotDesktopShare=$null}))
Assert-That ($null -ne $iNoLow -and -not [bool]$iNoLow.RunsLow) 'No measured lowest free memory is not "runs low" (null is not 0 GB).'
$iTops=Get-YumCommunityGameInfo -Game 'SHAREGAME' -TotalGB 16 -Doc (& $row ([ordered]@{LowFreeGB=$null;TopUpsPerHour=2.5;HotLaptopShare=0.5;HotDesktopShare=0.49}))
Assert-That ([bool]$iTops.RunsLow -and [bool]$iTops.HotLaptops -and -not [bool]$iTops.HotDesktops) 'Real values still work: 2+ top-ups an hour, half the laptops very hot.'

# ---- 4. the check a summary must pass before it is written
$sum={ param($lap,$desk) [pscustomobject]@{Schema=1;Updated='2026-12-19';Note='x';Cpus=@();Games=@([pscustomobject]@{Game='ShareGame';RamBand='16';Pcs=3;Hours=2.5;LowFreeGB=5.5;TopUpsPerHour=0.4;HotLaptopShare=$lap;HotDesktopShare=$desk})} }
Assert-That ((Test-YumCommunitySummary -Doc (& $sum $null $null)) -eq '') ('null shares pass: {0}' -f (Test-YumCommunitySummary -Doc (& $sum $null $null)))
Assert-That ((Test-YumCommunitySummary -Doc (& $sum 0.33 0)) -eq '') 'shares between 0 and 1 pass'
Assert-That ((Test-YumCommunitySummary -Doc (& $sum 1.5 0)) -ne '' -and (Test-YumCommunitySummary -Doc (& $sum 0 -0.1)) -ne '') 'a share outside 0 to 1 is refused'

# ---- 5. the builder tool: a summary that does not carry the rule gets no shares
$base=$(if($env:GITHUB_ACTIONS){ [IO.Path]::GetTempPath() }else{ 'C:\YUMRAM-testdata' })
$tmp=Join-Path $base ('eng-hotshare-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp -Force | Out-Null
try{
    $tool=Join-Path $repo 'Tools\Build-CommunityKnowledge.ps1'
    $build={ param([string]$name,$docIn)
        $in=Join-Path $tmp ($name+'-in.json'); $outFile=Join-Path $tmp ($name+'-out.json')
        [IO.File]::WriteAllText($in,(ConvertTo-Json -InputObject $docIn -Depth 6),(New-Object Text.UTF8Encoding $false))
        $null=& powershell -NoProfile -ExecutionPolicy Bypass -File $tool -SummaryFile $in -Out $outFile 2>&1
        [IO.File]::ReadAllText($outFile) }
    # the real case: REPO, 3 PCs, HotLaptopShare 0.5 = 2 laptops, one of them very hot
    $old=& $sum 0.5 0
    $oldText=& $build 'old' $old; $oldDoc=$oldText | ConvertFrom-Json
    Assert-That ($null -eq $oldDoc.Games[0].HotLaptopShare -and $null -eq $oldDoc.Games[0].HotDesktopShare -and $oldDoc.Games[0].PSObject.Properties['HotLaptopShare'] -and [double]$oldDoc.Games[0].LowFreeGB -eq 5.5) ('A summary without HotShareMinPcs: both shares null, the rest kept: {0}' -f $oldText)
    $low=& $sum 0.5 0; $low | Add-Member NoteProperty HotShareMinPcs 2
    $lowDoc=(& $build 'low' $low) | ConvertFrom-Json
    Assert-That ($null -eq $lowDoc.Games[0].HotLaptopShare) 'A summary made with a smaller minimum: shares left out too.'
    $new=& $sum 0.33 $null; $new | Add-Member NoteProperty HotShareMinPcs 3
    $newDoc=(& $build 'new' $new) | ConvertFrom-Json
    Assert-That ([double]$newDoc.Games[0].HotLaptopShare -eq 0.33 -and $null -eq $newDoc.Games[0].HotDesktopShare -and [int]$newDoc.HotShareMinPcs -eq 3) 'A summary that carries the rule keeps its shares.'

    # ---- 6. the results server itself
    $node=Get-Command node -ErrorAction SilentlyContinue
    if(-not $node){ 'Hot shares: Node.js not found - the results server''s source checks above passed (CI runs the rest).'; 'HotShareMinPcsTest passed.'; return }
    $post={ param([string]$cpu,[bool]$lap,[string]$game,[int]$hot)
        $machine=[pscustomobject]@{Cpu=$cpu;CpuKey=$cpu.ToLower();Cores=8;Threads=16;Hybrid=$false;Laptop=$lap;Windows='Windows 11 build 26300'}
        $o=[ordered]@{Name=$game;Local=$false;Started=(Get-Date).AddHours(-1).ToString('o');Minutes=40;StartAvailableGB=8.2;MinAvailableGB=3.1;TopUps=1;FreedGB=0.4;CpuAvg=30;CpuMax=70;GpuMax=90;MaxTempC=$hot;Priority='Raised';OnBattery=$false;GpuState='Good';CareLevel='Balanced';PowerMode='Balanced';VramPeakPct=81;CommitPeakPct=57}
        ConvertTo-YumCommunitySendText -Payload (New-YumGameSessionsPayload -Sessions @([pscustomobject]$o) -Machine $machine -Gpu 'X' -RamGB 16) }
    $posts=@(
        (& $post 'AMD Ryzen 7 5800H' $true 'Small Game' 96),(& $post 'Intel Core i7-12700H' $true 'Small Game' 80),(& $post 'AMD Ryzen 5 5600X' $false 'Small Game' 91),
        (& $post 'AMD Ryzen 7 5800H' $true 'Big Game' 96),(& $post 'Intel Core i7-12700H' $true 'Big Game' 80),(& $post 'AMD Ryzen 9 5900HX' $true 'Big Game' 81),
        (& $post 'AMD Ryzen 5 5600X' $false 'Big Game' 70),(& $post 'Intel Core i5-12400' $false 'Big Game' 71),(& $post 'AMD Ryzen 7 5700X' $false 'Big Game' 72))
    [IO.File]::WriteAllText((Join-Path $tmp 'posts.json'),(ConvertTo-Json -InputObject @($posts) -Depth 3),(New-Object Text.UTF8Encoding $false))
    Copy-Item (Join-Path $repo 'Server\community-worker.js') (Join-Path $tmp 'worker.mjs')
    [IO.File]::WriteAllText((Join-Path $tmp 'run.mjs'),@'
import w from "./worker.mjs"; import fs from "fs";
const store = new Map();
const env = { RESULTS: {
  get: async k => store.get(k) ?? null,
  put: async (k, v) => { store.set(k, v); },
  delete: async k => { store.delete(k); },
  list: async ({ prefix }) => ({ keys: [...store.keys()].filter(k => k.startsWith(prefix)).sort().map(name => ({ name })), list_complete: true }) } };
const posts = JSON.parse(fs.readFileSync("posts.json", "utf8"));
const codes = []; let ip = 0;
for (const body of posts) codes.push((await w.fetch(new Request("https://x/submit", { method: "POST", body, headers: { "cf-connecting-ip": "10.0.0." + (++ip) } }), env)).status);
const n0 = new Date(); const tomorrow = Date.UTC(n0.getUTCFullYear(), n0.getUTCMonth(), n0.getUTCDate() + 1, 0, 15);
const jobs = []; await w.scheduled({ scheduledTime: tomorrow }, env, { waitUntil: p => jobs.push(p) }); await Promise.all(jobs);
const text = store.get("summary:public") ?? "null";
console.log(JSON.stringify({ codes, text, summary: JSON.parse(text) }));
'@,(New-Object Text.UTF8Encoding $false))
    Push-Location $tmp; try{ $txt=& $node.Source (Join-Path $tmp 'run.mjs') 2>&1 | Out-String }finally{ Pop-Location }
    $r=$txt | ConvertFrom-Json
    Assert-That (@($r.codes | Where-Object { $_ -ne 200 }).Count -eq 0 -and @($r.codes).Count -eq 9) ('Every test result is accepted: {0}' -f $txt)
    Assert-That ([int]$r.summary.HotShareMinPcs -eq 3) ('The server''s summary carries the rule: {0}' -f $txt)
    $small=@($r.summary.Games | Where-Object { $_.Game -eq 'Small Game' }) | Select-Object -First 1
    $big=@($r.summary.Games | Where-Object { $_.Game -eq 'Big Game' }) | Select-Object -First 1
    Assert-That ($null -ne $small -and [int]$small.Pcs -eq 3 -and $null -eq $small.HotLaptopShare -and $null -eq $small.HotDesktopShare) ('Server, 3 PCs with 2 laptops (1 hot) and 1 desktop: no shares: {0}' -f $txt)
    Assert-That (([string]$r.text).Contains('"HotLaptopShare":null') -and ([string]$r.text).Contains('"HotDesktopShare":null')) ('... written as null, not left out: {0}' -f $r.text)
    Assert-That ($null -ne $big -and [int]$big.Pcs -eq 6 -and [double]$big.HotLaptopShare -eq 0.33 -and $null -ne $big.HotDesktopShare -and [double]$big.HotDesktopShare -eq 0) ('Server, 3 laptops (1 hot) and 3 desktops (none hot): shares 0.33 and 0: {0}' -f $txt)
    # the tool takes the server's own summary as it is
    $srvDoc=(& $build 'server' $r.summary) | ConvertFrom-Json
    $srvBig=@($srvDoc.Games | Where-Object { $_.Game -eq 'Big Game' }) | Select-Object -First 1
    Assert-That ([double]$srvBig.HotLaptopShare -eq 0.33) 'The builder keeps the shares of the server''s new summary.'
    'Hot shares: ran the results server with Node.js.'
}finally{
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
'HotShareMinPcsTest passed.'
