#requires -Version 5.1
# 5.29.1 (owner via CEO: "just have it automatically send after closure of each game"): the results server takes 30
# sends per internet address per UTC day (was 5), so a PC that sends after each game - and a home with several PCs
# behind one address - is not cut off. Everything else stays: 16 KB, the checks, logging off (WorkerLogsOffTest).
# Runs the real Server\community-worker.js in Node.js with a stand-in store when Node.js is there; nothing is sent.
# Its files go to a sandbox under C:\YUMRAM-testdata on a PC (never the owner's Temp, which YUMRAM's Guard watches).
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

$src=[IO.File]::ReadAllText((Join-Path $repo 'Server\community-worker.js'))
Assert-That ($src.Contains('const PER_ADDRESS_PER_DAY = 30;')) 'The limit is 30 sends per address per day.'
Assert-That ($src.Contains('if (n >= PER_ADDRESS_PER_DAY) return bad("daily limit reached", 429);') -and $src -notmatch 'n >= \d') 'The check uses that one number (no second, hard-coded limit).'
Assert-That ($src.Contains('to limit submissions to 30 per address per day')) 'The privacy note at the top says 30.'
foreach($d in 'Docs\SHARED-DATA.md','Docs\COMMUNITY.md'){ $dt=[IO.File]::ReadAllText((Join-Path $repo $d)); Assert-That ($dt -notmatch '\b5 (results|submissions) (per address )?(a|per) day') ('{0} no longer says 5 a day.' -f $d) }
Assert-That ([IO.File]::ReadAllText((Join-Path $repo 'Docs\SHARED-DATA.md')).Contains('at most 30 results per address per day')) 'SHARED-DATA.md says 30 per address per day.'
Assert-That ($src.Contains('const MAX_BYTES = 16384;') -and $src.Contains('if (body.length > MAX_BYTES) return bad("too large", 413);')) 'The 16 KB limit is unchanged.'

$node=Get-Command node -ErrorAction SilentlyContinue
if(-not $node){ 'Results server limit: Node.js not found - the source checks above passed (CI runs the rest).'; 'WorkerDailyLimitTest passed.'; return }

. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
$base=$(if($env:GITHUB_ACTIONS){ [IO.Path]::GetTempPath() }else{ 'C:\YUMRAM-testdata' })
$tmp=Join-Path $base ('eng-workerlimit-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp -Force | Out-Null
try{
    $machine=[pscustomobject]@{Cpu='AMD Ryzen 7 5800H';CpuKey='amd ryzen 7 5800h';Cores=8;Threads=16;Hybrid=$false;Laptop=$true;Windows='Windows 11 build 26300'}
    $s=[pscustomobject]([ordered]@{Name='Game Two';Local=$false;Started=(Get-Date).AddHours(-1).ToString('o');Minutes=40;StartAvailableGB=8.2;MinAvailableGB=3.1;TopUps=1;FreedGB=0.4;CpuAvg=30;CpuMax=70;GpuMax=90;MaxTempC=80;Priority='Raised';OnBattery=$false;GpuState='Good';CareLevel='Balanced';PowerMode='Balanced';VramPeakPct=81;CommitPeakPct=57})
    $p=New-YumGameSessionsPayload -Sessions @($s) -Machine $machine -Gpu 'X' -RamGB 16
    Assert-That ((Test-YumGameSessionsPayload -Payload $p -PersonalWords @()) -eq '') 'A normal result passes the app''s own check.'
    [IO.File]::WriteAllText((Join-Path $tmp 'in.json'),(ConvertTo-YumCommunitySendText -Payload $p),(New-Object Text.UTF8Encoding $false))
    Copy-Item (Join-Path $repo 'Server\community-worker.js') (Join-Path $tmp 'worker.mjs')
    [IO.File]::WriteAllText((Join-Path $tmp 'run.mjs'),@'
import w from "./worker.mjs"; import fs from "fs";
const store = new Map(); const env = { RESULTS: { get: async k => store.get(k) ?? null, put: async (k, v) => { store.set(k, v); }, delete: async k => { store.delete(k); }, list: async ({ prefix }) => ({ keys: [...store.keys()].filter(k => k.startsWith(prefix)).map(name => ({ name })), list_complete: true }) } };
const body = fs.readFileSync("in.json", "utf8");
const send = async ip => (await w.fetch(new Request("https://x/submit", { method: "POST", body, headers: { "cf-connecting-ip": ip } }), env)).status;
const a = []; for (let i = 0; i < 31; i++) a.push(await send("198.51.100.7"));
const b = await send("203.0.113.9");
const kept = [...store.keys()].filter(k => k.startsWith("sub:")).length;
const ips = [...store.keys()].some(k => k.includes("198.51.100.7") || k.includes("203.0.113.9")) || [...store.values()].some(v => String(v).includes("198.51.100.7"));
console.log(JSON.stringify({ a, b, kept, ips }));
'@,(New-Object Text.UTF8Encoding $false))
    Push-Location $tmp; try{ $out=& $node.Source (Join-Path $tmp 'run.mjs') 2>&1 | Out-String }finally{ Pop-Location }
    $r=$out | ConvertFrom-Json
    $first=@($r.a | Select-Object -First 30); $last=@($r.a)[30]
    Assert-That (@($first | Where-Object { $_ -ne 200 }).Count -eq 0) ('Sends 1-30 from one address are taken: {0}' -f $out)
    Assert-That ($last -eq 429) ('The 31st from the same address that day is refused (429): {0}' -f $out)
    Assert-That ($r.b -eq 200) ('Another address is counted on its own: {0}' -f $out)
    Assert-That ($r.kept -eq 31 -and -not [bool]$r.ips) ('Only the 31 taken results are kept, and no address is stored: {0}' -f $out)
    'Results server limit: ran with Node.js (30 taken, the 31st refused).'
}finally{
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
'WorkerDailyLimitTest passed.'
