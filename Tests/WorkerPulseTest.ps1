#requires -Version 5.1
# 2026-12-15 (owner via CEO, "make it instant"): every accepted result also rewrites ONE key, "pulse", with a fresh
# random UUID, so the owner's Game Stats sees within seconds that something new arrived. The pulse holds nothing about
# the sender (not the result's ID, no time, no address, nothing from the payload), is never written for a refused send,
# and a pulse that cannot be written never changes the answer. Runs the real Server\community-worker.js in Node.js with
# a stand-in store when Node.js is there; nothing is sent. Files go to a sandbox under C:\YUMRAM-testdata on a PC.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

$src=[IO.File]::ReadAllText((Join-Path $repo 'Server\community-worker.js'))
$line='      try { await env.RESULTS.put("pulse", crypto.randomUUID(), { expiration: endOfTodayUtc() + ONE_DAY_SECONDS }); } catch { }'
Assert-That ($src.Contains($line)) 'The pulse is one random UUID, kept to the end of the next UTC day, its failure caught.'
$iSub=$src.IndexOf('await env.RESULTS.put(`sub:'); $iPulse=$src.IndexOf($line); $iOk=$src.IndexOf('return new Response(JSON.stringify({ ok: true })')
Assert-That ($iSub -gt 0 -and $iPulse -gt $iSub -and $iOk -gt $iPulse) 'The pulse is written after the result is stored and before the answer.'
Assert-That (([regex]::Matches($src,'RESULTS\.put\("pulse"')).Count -eq 1) 'The pulse is written in one place only.'
Assert-That ($src.Contains('rate counter + result + pulse = 3')) 'The header names the KV writes per accepted result.'
foreach($d in 'Docs\SHARED-DATA.md','Docs\COMMUNITY.md'){ Assert-That ([IO.File]::ReadAllText((Join-Path $repo $d)).Contains('"pulse"')) ('{0} says what the pulse is.' -f $d) }

$node=Get-Command node -ErrorAction SilentlyContinue
if(-not $node){ 'Results server pulse: Node.js not found - the source checks above passed (CI runs the rest).'; 'WorkerPulseTest passed.'; return }

. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
$base=$(if($env:GITHUB_ACTIONS){ [IO.Path]::GetTempPath() }else{ 'C:\YUMRAM-testdata' })
$tmp=Join-Path $base ('eng-workerpulse-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp -Force | Out-Null
try{
    $machine=[pscustomobject]@{Cpu='AMD Ryzen 7 5800H';CpuKey='amd ryzen 7 5800h';Cores=8;Threads=16;Hybrid=$false;Laptop=$true;Windows='Windows 11 build 26300'}
    $o=[ordered]@{Name='Game Two';Local=$false;Started=(Get-Date).AddHours(-1).ToString('o');Minutes=40;StartAvailableGB=8.2;MinAvailableGB=3.1;TopUps=1;FreedGB=0.4;CpuAvg=30;CpuMax=70;GpuMax=90;MaxTempC=80;Priority='Raised';OnBattery=$false;GpuState='Good';CareLevel='Balanced';PowerMode='Balanced';VramPeakPct=81;CommitPeakPct=57}
    $p=New-YumGameSessionsPayload -Sessions @([pscustomobject]$o) -Machine $machine -Gpu 'X' -RamGB 16
    [IO.File]::WriteAllText((Join-Path $tmp 'in.json'),(ConvertTo-YumCommunitySendText -Payload $p),(New-Object Text.UTF8Encoding $false))
    Copy-Item (Join-Path $repo 'Server\community-worker.js') (Join-Path $tmp 'worker.mjs')
    [IO.File]::WriteAllText((Join-Path $tmp 'run.mjs'),@'
import w from "./worker.mjs"; import fs from "fs";
let failPulse = false;
const store = new Map(); const exp = new Map();
const env = { RESULTS: {
  get: async k => store.get(k) ?? null,
  put: async (k, v, o) => { if (k === "pulse" && failPulse) throw new Error("429 Too Many Requests"); store.set(k, v); exp.set(k, o && o.expiration); },
  delete: async k => { store.delete(k); },
  list: async ({ prefix }) => ({ keys: [...store.keys()].filter(k => k.startsWith(prefix)).map(name => ({ name })), list_complete: true }) } };
const good = fs.readFileSync("in.json", "utf8");
const send = async (body, ip) => { const r = await w.fetch(new Request("https://x/submit", { method: "POST", body, headers: { "cf-connecting-ip": ip } }), env); return { status: r.status, body: await r.text() }; };
const subs = () => [...store.keys()].filter(k => k.startsWith("sub:"));
const out = {};
out.before = store.get("pulse") ?? null;
out.a = (await send(good, "198.51.100.7")).status; out.p1 = store.get("pulse"); out.sub1 = subs()[0];
out.b = (await send(good, "198.51.100.7")).status; out.p2 = store.get("pulse");
out.bad = (await send("{}", "198.51.100.7")).status; out.pBad = store.get("pulse");
out.big = (await send("x".repeat(17000), "198.51.100.7")).status; out.pBig = store.get("pulse");
for (let i = 0; i < 28; i++) await send(good, "198.51.100.7");
out.p30 = store.get("pulse");
out.limit = (await send(good, "198.51.100.7")).status; out.pLimit = store.get("pulse");
failPulse = true; const n = subs().length;
const f = await send(good, "203.0.113.9"); out.fail = f.status; out.failBody = f.body; out.pFail = store.get("pulse"); out.storedAnyway = subs().length === n + 1;
const day = 86400, now = Math.floor(Date.now() / 1000); out.pulseExpDays = (exp.get("pulse") - now) / day;
out.pulseHasPayload = [...store.entries()].some(([k, v]) => k === "pulse" && /Game|Ryzen|198\.51|203\.0/.test(v));
console.log(JSON.stringify(out));
'@,(New-Object Text.UTF8Encoding $false))
    Push-Location $tmp; try{ $txt=& $node.Source (Join-Path $tmp 'run.mjs') 2>&1 | Out-String }finally{ Pop-Location }
    $r=$txt | ConvertFrom-Json
    $uuid='^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
    Assert-That ($null -eq $r.before -and $r.a -eq 200 -and [string]$r.p1 -match $uuid) ('An accepted result writes the pulse, a random UUID: {0}' -f $txt)
    Assert-That (([string]$r.sub1) -notmatch [regex]::Escape([string]$r.p1)) ('The pulse is not the stored result''s ID: {0}' -f $txt)
    Assert-That ($r.b -eq 200 -and [string]$r.p2 -match $uuid -and $r.p2 -ne $r.p1) ('The next accepted result changes it: {0}' -f $txt)
    Assert-That ($r.bad -eq 400 -and $r.pBad -eq $r.p2) ('A refused result (400) leaves the pulse alone: {0}' -f $txt)
    Assert-That ($r.big -eq 413 -and $r.pBig -eq $r.p2) ('Too large (413) leaves the pulse alone: {0}' -f $txt)
    Assert-That ($r.limit -eq 429 -and $r.pLimit -eq $r.p30 -and $r.p30 -ne $r.p2) ('Over the daily limit (429) leaves the pulse alone: {0}' -f $txt)
    Assert-That ($r.fail -eq 200 -and ([string]$r.failBody).Contains('"ok":true') -and [bool]$r.storedAnyway -and $r.pFail -eq $r.p30) ('A pulse that cannot be written: still ok:true and the result kept: {0}' -f $txt)
    Assert-That ([double]$r.pulseExpDays -gt 1 -and [double]$r.pulseExpDays -le 2) ('The pulse is gone by the end of the next UTC day ({0:N2} days)' -f [double]$r.pulseExpDays)
    Assert-That (-not [bool]$r.pulseHasPayload) 'The pulse holds nothing from the payload or the address.'
    'Results server pulse: ran with Node.js.'
}finally{
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
'WorkerPulseTest passed.'
