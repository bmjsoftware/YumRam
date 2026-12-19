// YUMRAM results server (Cloudflare Worker + Workers KV). Free tier is enough.
// Receives opt-in game results from YUMRAM (POST /submit) and, once a day, combines them itself (scheduled()).
// Two kinds: "yumram-game-benchmark" (Measure games) and, from 5.28.7, "yumram-game-sessions" (real games played:
// game name, play time, CPU/graphics load, lowest free RAM, top-ups, hottest reading, CPU care level, plus the PC's
// CPU, graphics card, RAM size, laptop/desktop, Windows build). Only the fields listed in clean*() are ever stored.
// 5.28.9: per game also FreedGB, StartFreeGB, GpuCheck, Priority, PowerMode, VramPeakPct and CommitPeakPct - numbers in
// fixed steps or fixed choices only (validateSessions); a value the app could not measure is left out, never stored.
// 5.28.9 (owner's "Yes, automatic" plan): there is no export any more, and nothing is read from this server: it
// answers POST /submit and 404 to everything else. A daily Cron Trigger folds each finished day's results into monthly
// totals and keeps only combined numbers - groups of 3 or more different PCs - in the private key "summary:public"
// (the shape of Community/cpu-community.json). The owner reads the store only through Cloudflare's own KV API with a
// read-only key (Tools\Build-CommunityKnowledge.ps1 publishes summary:public on GitHub after its checks; that file is
// the one public output). Deploy steps: Docs/COMMUNITY.md.
//
// Privacy: stores only the JSON YUMRAM showed the user. The client IP is never stored; it is only used,
// hashed with that day's own random salt, to limit submissions to 30 per address per day (5.29.1, was 5: YUMRAM sends after each game, a home may have several PCs). The salt is made by the
// first request of each UTC day and deleted after 48 hours, so nobody (the maintainer included) can later test an
// address against a counter key. Every expiry is set to the end of a UTC day, so nothing stored shows a time of day:
// the salt and the counters go at the end of the next UTC day, shared results at the end of today plus 2 years.
// 2026-12-15 (owner via CEO, "make it instant"): every accepted result also rewrites ONE key, "pulse", with a fresh random
// UUID (not the result's ID, no time, no address, nothing from the payload), so the owner's Game Stats can see within
// seconds that something new arrived without listing keys (free tier: 1,000 lists a day). It is deleted at the end of
// the next UTC day. KV writes per accepted result: rate counter + result + pulse = 3 (free tier: 1,000 a day). A pulse
// that cannot be written (KV takes about 1 write per second per key) never changes the answer to the sender.
// Keep Workers logging off.
//
// Bindings: KV namespace "RESULTS". Trigger: one Cron Trigger a day (e.g. "15 0 * * *").

const MAX_BYTES = 16384;
const PER_ADDRESS_PER_DAY = 30;   // 5.29.1 (owner via CEO): was 5
const LEVELS = ["Off", "Gentle", "Balanced", "Strong"];

function bad(msg, status = 400) { return new Response(JSON.stringify({ ok: false, error: msg }), { status, headers: { "content-type": "application/json" } }); }

const CARE = ["Off", "Gentle", "Balanced", "Strong"];
const GPU_CHECK = ["Good", "Bad", "Auto", "Unknown"];
const POWER_MODE = ["Best performance", "Balanced", "Best power efficiency", "Unknown"];
const num = (v, lo, hi) => v === null || v === undefined || (typeof v === "number" && v >= lo && v <= hi);
const absent = v => v === null || v === undefined;
// A number in lo..hi that is a whole multiple of step (0.5 GB, 5 %), or absent.
const stepped = (v, lo, hi, step) => absent(v) || (typeof v === "number" && v >= lo && v <= hi && Math.abs(v / step - Math.round(v / step)) < 1e-9);
// Copies only the values that are there: nothing unmeasured is stored as 0 or null.
function put(o, k, v) { if (!absent(v)) o[k] = v; return o; }

// A Windows-made PC name ("DESKTOP-4F2K9QX", "LAPTOP-...") or a "Users" folder in a game name.
const personalName = n => /(desktop|laptop)-[a-z0-9]{5,}/i.test(n) || /(^|[^a-z])users([^a-z]|$)/i.test(n);

// 5.28.9 (CEO): YUMRAM 5.28.8 sent 0 or "" for a value it could not measure (RamGB 0, HottestC 0, an empty graphics
// name, CpuMax 0 with no CpuAvg). Such a value is "not measured": accepted, and dropped before it is checked or stored.
function dropUnmeasured(p) {
  const m = p && p.Machine && typeof p.Machine === "object" ? p.Machine : null;
  if (m) {
    if (m.RamGB === "" || (typeof m.RamGB === "number" && m.RamGB <= 0)) delete m.RamGB;
    if (m.Gpu === "") delete m.Gpu;
  }
  for (const g of Array.isArray(p && p.Games) ? p.Games : []) {
    if (!g || typeof g !== "object") continue;
    for (const k of Object.keys(g)) if (k !== "Game" && g[k] === "") delete g[k];
    for (const k of ["HottestC", "GpuMax", "LowestFreeGB"]) if (typeof g[k] === "number" && g[k] <= 0) delete g[k];
    if (g.CpuMax === 0 && absent(g.CpuAvg)) delete g.CpuMax;
  }
  return p;
}

function validateSessions(p) {
  dropUnmeasured(p);
  const m = p.Machine || {};
  if (typeof m.Cpu !== "string" || !m.Cpu.trim() || m.Cpu.length > 120) return "cpu";
  if (!(m.Threads >= 1 && m.Threads <= 512 && m.Cores >= 1 && m.Cores <= m.Threads)) return "cores";
  if (m.Gpu !== undefined && (typeof m.Gpu !== "string" || m.Gpu.length > 120)) return "gpu";
  if (!num(m.RamGB, 0, 4096) || (!absent(m.RamGB) && !Number.isInteger(m.RamGB))) return "ram";
  const gs = Array.isArray(p.Games) ? p.Games : [];
  if (gs.length < 1 || gs.length > 40) return "games";
  for (const g of gs) {
    if (typeof g.Game !== "string" || !/^[A-Za-z0-9 ._+\-]{1,60}$/.test(g.Game)) return "game";
    // 5.28.9: a name that looks like a PC or a user folder is refused, as in the app (Test-YumNameHasPersonal). The app
    // also refuses its own user and PC name before sending - the server cannot know those.
    if (personalName(g.Game)) return "game";
    if (!CARE.includes(g.CareLevel)) return "care";
    if (!(g.Sessions >= 1 && g.Sessions <= 1000 && g.Minutes >= 1 && g.Minutes <= 100000)) return "sessions";
    if (!num(g.CpuAvg, 0, 100) || !num(g.CpuMax, 0, 100) || !num(g.GpuMax, 0, 100)) return "load";
    if (!num(g.HottestC, 5, 125) || !num(g.LowestFreeGB, 0, 4096) || !num(g.TopUps, 0, 100000)) return "values";
    // 5.28.9
    if (!stepped(g.FreedGB, 0, 100000, 0.1) || !stepped(g.StartFreeGB, 0, 4096, 0.5)) return "memory";
    if (!absent(g.GpuCheck) && !GPU_CHECK.includes(g.GpuCheck)) return "gpucheck";
    if (!absent(g.Priority) && typeof g.Priority !== "boolean") return "priority";
    if (!absent(g.PowerMode) && !POWER_MODE.includes(g.PowerMode)) return "powermode";
    if (!stepped(g.VramPeakPct, 0, 100, 5) || !stepped(g.CommitPeakPct, 0, 100, 5)) return "peaks";
  }
  return null;
}

function cleanSessions(p) {
  const m = p.Machine;
  return {
    Schema: 1, Kind: p.Kind, App: String(p.App || "").slice(0, 20), Day: new Date().toISOString().slice(0, 10),
    Machine: put(put({ Cpu: m.Cpu.trim(), CpuKey: String(m.CpuKey || m.Cpu).toLowerCase().slice(0, 120), Cores: m.Cores, Threads: m.Threads, Hybrid: !!m.Hybrid, Laptop: !!m.Laptop, Windows: String(m.Windows || "").slice(0, 40) },
      "Gpu", m.Gpu ? String(m.Gpu).slice(0, 120) : null), "RamGB", m.RamGB > 0 ? m.RamGB : null),
    Games: p.Games.map(g => {
      const o = { Game: g.Game, CareLevel: g.CareLevel, Sessions: g.Sessions | 0, Minutes: g.Minutes | 0, TopUps: g.TopUps | 0, OnBattery: !!g.OnBattery };
      for (const k of ["CpuAvg", "CpuMax", "GpuMax", "HottestC"]) put(o, k, g[k]);
      put(o, "LowestFreeGB", g.LowestFreeGB > 0 ? g.LowestFreeGB : null);
      for (const k of ["FreedGB", "StartFreeGB", "GpuCheck", "Priority", "PowerMode", "VramPeakPct", "CommitPeakPct"]) put(o, k, g[k]);
      return o;
    })
  };
}

function validate(p) {
  if (p && p.Schema === 1 && p.Kind === "yumram-game-sessions") return validateSessions(p);
  if (!p || p.Schema !== 1 || p.Kind !== "yumram-game-benchmark") return "wrong format";
  const m = p.Machine || {};
  if (typeof m.Cpu !== "string" || !m.Cpu.trim() || m.Cpu.length > 120) return "cpu";
  if (!(m.Threads >= 1 && m.Threads <= 512 && m.Cores >= 1 && m.Cores <= m.Threads)) return "cores";
  const rs = Array.isArray(p.Results) ? p.Results : [];
  if (rs.length < 1 || rs.length > 40) return "results";
  for (const r of rs) {
    if (!["Light", "Medium", "Heavy"].includes(r.GameClass)) return "class";
    if (!["Half", "Saturating", "Bursty"].includes(r.Load)) return "load";
    // 5.28.8: the test game is one of YUMRAM's own four (older copies sent none). Any other text was kept as-is.
    if (r.Game !== undefined && r.Game !== null && r.Game !== "" && !["Light", "Medium", "Heavy", "AllCores"].includes(r.Game)) return "game";
    for (const lv of LEVELS) { const v = r.Low1 && r.Low1[lv]; if (!(v > 0 && v <= 5000)) return "fps"; }
  }
  // Only these keys are kept - anything else a modified client might add is dropped.
  return null;
}

function clean(p) {
  const m = p.Machine;
  return {
    Schema: 1, Kind: p.Kind, App: String(p.App || "").slice(0, 20), Day: new Date().toISOString().slice(0, 10),
    Machine: { Cpu: m.Cpu.trim(), CpuKey: String(m.CpuKey || m.Cpu).toLowerCase().slice(0, 120), Cores: m.Cores, Threads: m.Threads, Hybrid: !!m.Hybrid, CacheGroups: m.CacheGroups | 0, Laptop: !!m.Laptop, Windows: String(m.Windows || "").slice(0, 40) },
    Results: p.Results.map(r => ({ GameClass: r.GameClass, Game: r.Game || "", Load: r.Load, GameCpuShare: +r.GameCpuShare || 0,
      Low1: Object.fromEntries(LEVELS.map(l => [l, +r.Low1[l]])), Avg: r.Avg ? Object.fromEntries(LEVELS.map(l => [l, +r.Avg[l] || 0])) : null }))
  };
}

const ONE_DAY_SECONDS = 86400;
const KEEP_RESULTS_SECONDS = 63072000;   // 2 years

// The end of today (UTC) in seconds: expiries count from here, never from the moment something arrived.
function endOfTodayUtc() {
  const n = new Date();
  return Math.floor(Date.UTC(n.getUTCFullYear(), n.getUTCMonth(), n.getUTCDate() + 1) / 1000);
}

// The salt for one UTC day: 32 random bytes made by that day's first request, gone at the end of the next UTC day.
async function daySalt(env, day) {
  const key = `salt:${day}`;
  let s = await env.RESULTS.get(key);
  if (!s) {
    s = [...crypto.getRandomValues(new Uint8Array(32))].map(b => b.toString(16).padStart(2, "0")).join("");
    await env.RESULTS.put(key, s, { expiration: endOfTodayUtc() + ONE_DAY_SECONDS });
  }
  return s;
}

async function sha256(text) {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return [...new Uint8Array(d)].map(b => b.toString(16).padStart(2, "0")).join("");
}

// ---- 5.28.9: the daily summary (owner's "Yes, automatic" plan) ----
// Once a day each finished UTC day's results are folded, once, into that month's running totals ("month:<yyyy-mm>"):
// per game, memory group and kind of PC (CPU + memory group + laptop/desktop - no graphics name, no exact RAM) the play
// time, top-ups, lowest free memory and hottest reading; the "Measure games" results as stored. Then the months (at most
// 25) are combined into:
//  - "summary:public" (private in KV until the owner publishes it): the shape of Community/cpu-community.json - medians
//    and counts only, and only for a CPU or a game and memory group with 3 or more different PCs (MIN_PCS). A game's
//    "ran very hot" share needs 3 or more laptops (or desktops) of its own, else it is null (HotShareMinPcs).
//  - "summary:overview" (private, for the owner's report): counts only.
// The same rules as YUMRAM's own builder (Core\Community.ps1 New-YumGameKnowledge and Get-YumCommunityGameTitle,
// Tools\Build-CommunityKnowledge.ps1): one key per game (gameKey = Get-YumGameKey), a value of 0 or less is "not
// measured" and never counted. A month's totals are deleted 2 years after its newest result, like the results.
const MIN_PCS = 3;
const HOT_SHARE_MIN_PCS = MIN_PCS;   // also written into the summary (HotShareMinPcs): the builder publishes shares only with it
const ALIAS = { farmech: "lightyearfrontier", marvel: "marvelrivals" };
const KNOWN_TITLES = { lightyearfrontier: "Lightyear Frontier", marvelrivals: "Marvel Rivals" };
const SUFFIX = /(_(be|eac)|-(win64|win32|wingdk)-(shipping|test))$/i;

function gameKey(name) {
  const n = String(name || "").trim().toLowerCase().replace(/\.exe$/, "").replace(/_(be|eac)$/, "")
    .replace(/-(win64|win32|wingdk)-(shipping|test)$/, "").replace(/[^a-z0-9]/g, "");
  return ALIAS[n] || n;
}
const cleanName = n => String(n).replace(/[^A-Za-z0-9 ._+\-]/g, "").trim().slice(0, 60);
// The one name a game is published under: the name people know, else a name with a space, else one without the
// Unreal / anti-cheat ending; the most used first. names: { name: times seen }.
function gameTitle(names) {
  const c = new Map();
  for (const [raw, k] of Object.entries(names || {})) { const n = String(raw).replace(/\.exe$/i, ""); if (n) c.set(n, (c.get(n) || 0) + k); }
  const ns = [...c.keys()].sort((a, b) => (c.get(b) - c.get(a)) || (a.toLowerCase() < b.toLowerCase() ? -1 : a.toLowerCase() > b.toLowerCase() ? 1 : 0));
  if (!ns.length) return "";
  const known = KNOWN_TITLES[gameKey(ns[0])];
  if (known) return cleanName(known);
  const pick = ns.find(n => n.includes(" ") && !SUFFIX.test(n)) || ns.find(n => !SUFFIX.test(n)) || ns[0].replace(SUFFIX, "");
  return cleanName(pick);
}
const measured = v => (typeof v === "number" && Number.isFinite(v) && v > 0 ? v : null);
function ramBand(gb) { const g = measured(gb); if (g === null) return ""; return g <= 9 ? "8" : g <= 17 ? "16" : g <= 33 ? "32" : "64+"; }
// Half away from zero, step for step like PowerShell 5.1's [math]::Round(v, d, [MidpointRounding]::AwayFromZero) that
// the builder uses (.NET Framework: v * 10^d, then the whole part plus one when the fraction is .5 or more), so both
// give the same numbers - Math.round would round -0.5 up and differs on doubles. 63 min = 1.05 h -> 1.1 on both sides.
const round = (v, d) => { const f = 10 ** d; const x = v * f; const t = Math.trunc(x); return (Math.abs(x - t) >= 0.5 ? t + Math.sign(x) : t) / f; };
function median(xs) {
  const s = xs.filter(x => x !== null && x !== undefined).map(Number).sort((a, b) => a - b);
  if (!s.length) return null;
  const i = Math.floor(s.length / 2);
  return s.length % 2 ? s[i] : (s[i - 1] + s[i]) / 2;
}
const cpuKey = n => String(n || "").trim().toLowerCase().replace(/\s+/g, " ").replace(/\(r\)|\(tm\)|\(c\)/g, "");
const dayEnd = d => Math.floor(Date.UTC(+d.slice(0, 4), +d.slice(5, 7) - 1, +d.slice(8, 10) + 1) / 1000);

async function listKeys(env, prefix) {
  const out = []; let cursor;
  do {
    const page = await env.RESULTS.list({ prefix, cursor });
    for (const k of page.keys) out.push(k.name);
    cursor = page.list_complete ? undefined : page.cursor;
  } while (cursor);
  return out;
}

// Adds one day's stored results to a month's totals (t).
async function foldDay(env, day, t) {
  for (const name of await listKeys(env, `sub:${day}:`)) {
    const v = await env.RESULTS.get(name); if (!v) continue;
    let p; try { p = JSON.parse(v); } catch { continue; }
    if (p.Kind === "yumram-game-sessions") {
      t.Sessions++;
      const m = p.Machine || {}; const band = ramBand(m.RamGB); if (!band) continue;
      const pc = `${String(m.CpuKey || "")}|${band}|${!!m.Laptop}`;
      for (const g of Array.isArray(p.Games) ? p.Games : []) {
        const gk = gameKey(g.Game); if (!gk || personalName(String(g.Game || ""))) continue;
        const id = `${gk}|${pc}`;
        const e = t.Games[id] || (t.Games[id] = { Key: gk, Band: band, Pc: pc, Laptop: !!m.Laptop, Names: {}, Minutes: 0, TopUps: 0, Low: null, Hot: null });
        e.Names[g.Game] = (e.Names[g.Game] || 0) + 1;
        e.Minutes += +g.Minutes || 0; e.TopUps += +g.TopUps || 0;
        const lo = measured(g.LowestFreeGB), hot = measured(g.HottestC);
        if (lo !== null) e.Low = e.Low === null ? lo : Math.min(e.Low, lo);
        if (hot !== null) e.Hot = e.Hot === null ? hot : Math.max(e.Hot, hot);
      }
    } else if (p.Kind === "yumram-game-benchmark") {
      t.Benchmarks++;
      t.Bench.push({ Day: String(p.Day || day), Machine: p.Machine, Results: p.Results });
    }
  }
  t.Days.push(day);
}

// The "Games" rows from the months' totals (New-YumGameKnowledge's rules).
function gameRows(months) {
  const perPc = new Map();
  for (const mo of months) for (const e of Object.values(mo.Games || {})) {
    const id = `${e.Key}|${e.Pc}`; const a = perPc.get(id);
    if (!a) { perPc.set(id, { ...e, Names: { ...e.Names } }); continue; }
    for (const [n, k] of Object.entries(e.Names)) a.Names[n] = (a.Names[n] || 0) + k;
    a.Minutes += e.Minutes; a.TopUps += e.TopUps;
    if (e.Low !== null) a.Low = a.Low === null ? e.Low : Math.min(a.Low, e.Low);
    if (e.Hot !== null) a.Hot = a.Hot === null ? e.Hot : Math.max(a.Hot, e.Hot);
  }
  const groups = new Map();
  for (const e of perPc.values()) { const k = `${e.Key}|${e.Band}`; (groups.get(k) || groups.set(k, []).get(k)).push(e); }
  const rows = []; let kept = 0;
  for (const pcs of groups.values()) {
    if (pcs.length < MIN_PCS) { kept++; continue; }
    const names = {}; for (const e of pcs) for (const [n, k] of Object.entries(e.Names)) names[n] = (names[n] || 0) + k;
    const mins = pcs.reduce((s, e) => s + e.Minutes, 0), tops = pcs.reduce((s, e) => s + e.TopUps, 0);
    const lap = pcs.filter(e => e.Laptop && e.Hot !== null), desk = pcs.filter(e => !e.Laptop && e.Hot !== null);
    const low = median(pcs.map(e => e.Low));
    rows.push({ Game: gameTitle(names), RamBand: pcs[0].Band, Pcs: pcs.length, Hours: round(mins / 60, 1),
      LowFreeGB: low === null ? null : round(low, 1), TopUpsPerHour: mins > 0 ? round(tops / (mins / 60), 2) : 0,
      // 2026-12-19 (QA): a share only from 3 or more PCs of that kind (HOT_SHARE_MIN_PCS). A row of 3 PCs can hold 1 or
      // 2 laptops: their share would tell one player how the other's PC ran. null = not enough PCs of that kind (YUMRAM
      // reads null as "no tip"; it is never 0, which means "3 or more, none ran hot").
      HotLaptopShare: lap.length >= HOT_SHARE_MIN_PCS ? round(lap.filter(e => e.Hot >= 95).length / lap.length, 2) : null,
      HotDesktopShare: desk.length >= HOT_SHARE_MIN_PCS ? round(desk.filter(e => e.Hot >= 90).length / desk.length, 2) : null });
  }
  rows.sort((a, b) => (b.Pcs - a.Pcs) || (a.Game.toLowerCase() < b.Game.toLowerCase() ? -1 : a.Game.toLowerCase() > b.Game.toLowerCase() ? 1 : 0));
  return { rows, kept };
}

// The "Cpus" rows from the "Measure games" results (Tools\Build-CommunityKnowledge.ps1's rules): the same results
// posted twice count once, one vote per PC (its newest), machine facts by majority, median 1 % lows.
function cpuRows(months) {
  const seen = new Set(), uniq = [];
  for (const mo of months) for (const s of mo.Bench || []) {
    if (!s || !s.Machine || !Array.isArray(s.Results)) continue;
    const k = JSON.stringify(s.Results) + "|" + s.Machine.Cpu; if (!seen.has(k)) { seen.add(k); uniq.push(s); }
  }
  const pcKey = s => { const m = s.Machine; return [cpuKey(m.Cpu), m.Cores | 0, m.Threads | 0, m.CacheGroups | 0, !!m.Laptop, String(m.Windows || "")].join("|"); };
  const newest = new Map();
  for (const s of uniq) { const k = pcKey(s); const a = newest.get(k); if (!a || String(s.Day) >= String(a.Day)) newest.set(k, s); }
  const byCpu = new Map();
  for (const s of newest.values()) { const k = cpuKey(s.Machine.Cpu); (byCpu.get(k) || byCpu.set(k, []).get(k)).push(s); }
  const pick = vals => { const c = new Map(); for (const v of vals) c.set(v, (c.get(v) || 0) + 1); return [...c.keys()].sort((a, b) => (c.get(b) - c.get(a)) || (a < b ? -1 : a > b ? 1 : 0))[0]; };
  const pad = n => String(n | 0).padStart(4, "0");
  const cpus = []; let kept = 0;
  for (const [key, g] of byCpu) {
    if (g.length < MIN_PCS) { kept++; continue; }
    const ms = g.map(s => s.Machine);
    const [cores, threads] = pick(ms.map(m => `${pad(m.Cores)}|${pad(m.Threads)}`)).split("|").map(Number);
    const kn = []; const byClass = new Map();
    for (const r of g.flatMap(s => s.Results)) { const k = `${r.GameClass}|${r.Load}`; (byClass.get(k) || byClass.set(k, []).get(k)).push(r); }
    for (const [k, rs] of byClass) {
      const [cls, load] = k.split("|");
      kn.push({ GameClass: cls, Load: load, Samples: rs.length, Low1: Object.fromEntries(LEVELS.map(l => [l, round(median(rs.map(r => +((r.Low1 || {})[l]) || 0)) || 0, 1)])) });
    }
    cpus.push({ Key: key, Name: String(ms[0].Cpu), Cores: cores, Threads: threads, Hybrid: pick(ms.map(m => String(!!m.Hybrid))) === "true",
      CacheGroups: +pick(ms.map(m => pad(m.CacheGroups))), Laptop: pick(ms.map(m => String(!!m.Laptop))) === "true", Contributors: g.length, Knowledge: kn });
  }
  return { cpus, kept };
}

async function buildSummary(env, now) {
  const today = new Date(now).toISOString().slice(0, 10);
  const days = [...new Set((await listKeys(env, "sub:")).map(k => k.slice(4, 14)))].filter(d => d < today).sort();
  const months = new Map();
  for (const name of await listKeys(env, "month:")) { const v = await env.RESULTS.get(name); if (v) { try { months.set(name.slice(6), JSON.parse(v)); } catch { } } }
  for (const d of days) {
    const mk = d.slice(0, 7);
    const t = months.get(mk) || { Month: mk, Days: [], Sessions: 0, Benchmarks: 0, Games: {}, Bench: [] };
    if (t.Days.includes(d)) continue;
    await foldDay(env, d, t);
    months.set(mk, t);
    await env.RESULTS.put(`month:${mk}`, JSON.stringify(t), { expiration: Math.max(...t.Days.map(dayEnd)) + KEEP_RESULTS_SECONDS });
  }
  const all = [...months.values()];
  const g = gameRows(all), c = cpuRows(all);
  const doc = { Schema: 1, Updated: today, Note: "Combined YUMRAM game results (medians and counts only). Built by the YUMRAM results server once a day from opt-in results. Only CPUs and games with 3 or more contributing PCs are listed.", HotShareMinPcs: HOT_SHARE_MIN_PCS, Cpus: c.cpus, Games: g.rows };
  await env.RESULTS.put("summary:public", JSON.stringify(doc));
  const pcs = new Set(); for (const mo of all) for (const e of Object.values(mo.Games || {})) pcs.add(e.Pc);
  await env.RESULTS.put("summary:overview", JSON.stringify({ Kind: "yumram-results-overview", Updated: today,
    Days: all.reduce((s, m) => s + m.Days.length, 0), Sessions: all.reduce((s, m) => s + m.Sessions, 0), Benchmarks: all.reduce((s, m) => s + m.Benchmarks, 0),
    GamePcs: pcs.size, GameRows: g.rows.length, GameRowsKeptBack: g.kept, Cpus: c.cpus.length, CpusKeptBack: c.kept }));
  return doc;
}

export default {
  async fetch(req, env) {
    const url = new URL(req.url);
    if (req.method === "POST" && url.pathname === "/submit") {
      const body = await req.text();
      if (body.length > MAX_BYTES) return bad("too large", 413);
      let p; try { p = JSON.parse(body); } catch { return bad("not json"); }
      const err = validate(p); if (err) return bad(err);
      const day = new Date().toISOString().slice(0, 10);
      const who = await sha256((req.headers.get("cf-connecting-ip") || "") + day + (await daySalt(env, day)));
      const rlKey = `rl:${day}:${who}`;
      const n = parseInt((await env.RESULTS.get(rlKey)) || "0", 10);
      if (n >= PER_ADDRESS_PER_DAY) return bad("daily limit reached", 429);
      await env.RESULTS.put(rlKey, String(n + 1), { expiration: endOfTodayUtc() + ONE_DAY_SECONDS });
      await env.RESULTS.put(`sub:${day}:${crypto.randomUUID()}`, JSON.stringify(p.Kind === "yumram-game-sessions" ? cleanSessions(p) : clean(p)), { expiration: endOfTodayUtc() + KEEP_RESULTS_SECONDS });
      try { await env.RESULTS.put("pulse", crypto.randomUUID(), { expiration: endOfTodayUtc() + ONE_DAY_SECONDS }); } catch { }   // the pulse: see the header
      return new Response(JSON.stringify({ ok: true }), { headers: { "content-type": "application/json" } });
    }
    // 5.28.9 (CEO): nothing else - no export, no summary, no page. Everything but POST /submit is 404.
    return bad("not found", 404);
  },
  // The daily Cron Trigger.
  async scheduled(event, env, ctx) {
    ctx.waitUntil(buildSummary(env, event && event.scheduledTime ? event.scheduledTime : Date.now()));
  }
};
