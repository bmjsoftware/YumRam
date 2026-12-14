// YUMRAM results server (Cloudflare Worker + Workers KV). Free tier is enough.
// Receives opt-in game results from YUMRAM (POST /submit) and lets the maintainer export them
// Two kinds: "yumram-game-benchmark" (Measure games) and, from 5.28.7, "yumram-game-sessions" (real games played:
// game name, play time, CPU/graphics load, lowest free RAM, top-ups, hottest reading, CPU care level, plus the PC's
// CPU, graphics card, RAM size, laptop/desktop, Windows build). Only the fields listed in clean*() are ever stored.
// 5.28.9: per game also FreedGB, StartFreeGB, GpuCheck, Priority, PowerMode, VramPeakPct and CommitPeakPct - numbers in
// fixed steps or fixed choices only (validateSessions); a value the app could not measure is left out, never stored.
// (GET /export with the secret token in an "Authorization: Bearer" header). Deploy steps: Docs/COMMUNITY.md.
// Shared results are private: /export is the only way to read them, and only with EXPORT_TOKEN.
//
// Privacy: stores only the JSON YUMRAM showed the user. The client IP is never stored; it is only used,
// hashed with that day's own random salt, to limit submissions to 5 per address per day. The salt is made by the
// first request of each UTC day and deleted after 48 hours, so nobody (the maintainer included) can later test an
// address against a counter key. Every expiry is set to the end of a UTC day, so nothing stored shows a time of day:
// the salt and the counters go at the end of the next UTC day, shared results at the end of today plus 2 years.
// Keep Workers logging off.
//
// Bindings: KV namespace "RESULTS"; secret "EXPORT_TOKEN".

const MAX_BYTES = 16384;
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

function validateSessions(p) {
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

// True only for "Authorization: Bearer <EXPORT_TOKEN>". Both sides are hashed first and compared byte by byte without
// stopping early, so the time taken says nothing about the token. A token in the address (?token=) is not accepted.
async function exportAllowed(req, env) {
  if (!env.EXPORT_TOKEN) return false;
  const m = /^Bearer (.+)$/.exec(req.headers.get("authorization") || "");
  if (!m) return false;
  const [a, b] = await Promise.all([m[1], env.EXPORT_TOKEN].map(async t => new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(t)))));
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a[i] ^ b[i];
  return diff === 0;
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
      if (n >= 5) return bad("daily limit reached", 429);
      await env.RESULTS.put(rlKey, String(n + 1), { expiration: endOfTodayUtc() + ONE_DAY_SECONDS });
      await env.RESULTS.put(`sub:${day}:${crypto.randomUUID()}`, JSON.stringify(p.Kind === "yumram-game-sessions" ? cleanSessions(p) : clean(p)), { expiration: endOfTodayUtc() + KEEP_RESULTS_SECONDS });
      return new Response(JSON.stringify({ ok: true }), { headers: { "content-type": "application/json" } });
    }
    if (req.method === "GET" && url.pathname === "/export") {
      if (!(await exportAllowed(req, env))) return bad("forbidden", 403);
      const out = []; let cursor;
      do {
        const page = await env.RESULTS.list({ prefix: "sub:", cursor });
        for (const k of page.keys) { const v = await env.RESULTS.get(k.name); if (v) out.push(JSON.parse(v)); }
        cursor = page.list_complete ? undefined : page.cursor;
      } while (cursor);
      return new Response(JSON.stringify(out), { headers: { "content-type": "application/json", "cache-control": "no-store" } });
    }
    return new Response("YUMRAM results server", { status: 200 });
  }
};
