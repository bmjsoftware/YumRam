# Community game results — how sharing works

YUMRAM can learn which CPU care level gives the best game frame rates on a PC (**Settings › CPU › Measure
games on this PC**). Sharing those results lets everyone with a similar CPU get good settings before they
measure anything themselves.

## Real games you play (5.28.7)

YUMRAM notices a game when it runs from a game library folder (Steam, Epic, GOG, Xbox, EA, Ubisoft, Riot, Battle.net,
HoYoPlay, Rockstar, Amazon Games or any "Games" folder) or is on the known-games list, and keeps a short record of each session on your PC.
After three games it asks once - with the exact text - whether you want to share these numbers automatically so YUMRAM can learn
the best settings for each game on each kind of PC ("Yes, share automatically" or "No thanks"; closing the window counts as
No thanks, and you are not asked again). Only what helps games run better is shared:

**Per game:** its name, number of sessions and minutes played, average and highest CPU load, highest graphics load,
lowest free memory, memory top-ups, the hottest reading and the CPU care level in use.
**Per PC:** CPU model and layout, graphics card, memory size, laptop or desktop, Windows build, YUMRAM version.
**Never:** files or folders, other programs, user or PC names, accounts, addresses, IDs or times of day.

Sharing is one on/off choice. Once you said yes, new sessions are sent by themselves after each game YUMRAM noticed (it notices games while Automatic care is on) (5.29.1:
at least 10 minutes apart and at most 20 times a day; the results server takes 30 a day per internet address; games
beyond that go with the next send). A result counts as shared only once the results server has confirmed it, so YUMRAM
never sends one again on purpose; if that confirmation is lost on the way (a timeout or a dropped connection), the same
result can arrive more than once. The list of numbers may grow: YUMRAM always shows you what is new,
once, before it is added (a notice with "OK" and "Turn off sharing"; closing it is OK), and you can turn sharing off any
time in Settings › Privacy and data.
There is no manual send: Settings › Privacy and data › "See what is shared" only shows it, in plain words with the exact text one click away. Without a results
server nothing is sent at all.

To see what people shared (maintainer, "Game Stats"; 5.28.9: the server has no export, this reads its KV store through
Cloudflare's own API with a read-only token):

```powershell
# The read-only API token goes in the YUMRAM_KV_READ_TOKEN environment variable (set it in Windows' environment
# variables, not on the command line, so it stays out of PowerShell's history). It is sent only to api.cloudflare.com.
powershell -NoProfile -ExecutionPolicy Bypass -File Tools\Show-CommunityGames.ps1 -Account <account id> -Namespace <KV namespace id> -Pcs -Csv $env:USERPROFILE\Desktop\game-results.csv
```

## For users — it is your choice

| Setting | Default | What it does |
|---|---|---|
| **Share my game results** (Settings › Privacy and data) | **Off** | One switch for both kinds: how your games run and your "Measure games" results. After three games YUMRAM noticed (it notices games while Automatic care is on), or when "Measure games" finishes (whichever comes first), YUMRAM shows the exact text of both and asks once. After a yes, new results are sent by themselves after each game and each "Measure games" (at most 5 times a day; from version 5.29.1 at least 10 minutes apart and at most 20 times a day). Turning it off stops at once and drops what was not sent yet. One mistake of ours: up to and including YUMRAM 5.29.2, turning it off may not be saved, for example when another program is using YUMRAM's settings file at that moment. Sharing can then be on again after you close YUMRAM and open it again, and games you played in between can be sent too. [Point 53 on our list of known problems](https://github.com/bmjsoftware/YumRam/issues/158) says how to see whether your choice was kept. |
| **Check GitHub for a new YUMRAM** (Settings › General) - no switch of its own since 5.28.9 | On | Once a week it also downloads the public game tips file from GitHub (`Community/cpu-community.json`). The request carries nothing about you, and it does not depend on sharing your own. Turned off before 5.28.9 ("Use game results shared by other people"): it stays off. |

**Shared:** CPU model and layout (cores, threads, hybrid, cache groups), laptop or desktop, Windows build,
YUMRAM version, and the frame rates YUMRAM's own test game reached with each CPU care level.
**Never shared:** program names, files, paths, user or PC names, accounts, location, any ID that identifies you.

**How shared results are used:** only while a detected game is in front, only when at least **3** people with
your CPU (or the same CPU layout) contributed, only when one level was clearly better (≥ 10 % higher median 1 % lows),
and only until your own PC has measured games — your own measurements always win.

## For the maintainer

### Privacy: who sees what
- **Owner only:** each person's shared results. They live in the results server's Cloudflare KV store. 5.28.9: the
  server itself never serves them (no export); the owner reads the store through Cloudflare's KV API with an API token
  that has only "Workers KV Storage: Read" (`Tools\Show-CommunityGames.ps1`). Saved copies and spreadsheets stay outside
  the repository and are never committed (`.gitignore` also blocks `yumram-results*.json`, `results-export*.json`,
  `game-results*.csv`). The private key `summary:overview` holds counts only (results per kind, days, PCs, rows
  published and kept back) for the weekly report.
- **Public:** only `Community/cpu-community.json` on GitHub: combined numbers (medians and counts) for CPUs and games
  with 3 or more contributing PCs. Nothing about one person or one PC. The server answers only `POST /submit` (404 to
  everything else); its daily combined numbers (`summary:public`) stay in its private store until the owner publishes
  them with the builder.
- Shared results never go to GitHub (5.28.7 removed the old GitHub-issue route).

### Results server (users need no account)
`Server/community-worker.js` is a Cloudflare Worker (the free plan is enough):

1. Create a free Cloudflare account (only you can do this), then **Workers & Pages › Create › Worker**.
2. Paste `Server/community-worker.js`.
3. **Storage › KV › Create namespace** (e.g. `yumram-results`) and bind it to the worker as `RESULTS`.
4. Worker **Settings › Triggers › Cron Triggers**: add one a day, `15 0 * * *` (00:15 UTC). It folds each finished day
   into the month's totals (`month:<yyyy-mm>`, read once) and writes `summary:public` and `summary:overview` (both
   private; nothing is served). Workers logging stays off (see **Logging** below). 5.28.9: the `EXPORT_TOKEN` secret is no longer used - delete it.
   Free-plan limits: KV writes (1,000 a day) are reached first, at about 490 results a day (each result writes its
   counter and itself); the daily job's own work is a few reads and 2-3 writes.
5. Deploy and note the URL (e.g. `https://yumram-results.<you>.workers.dev`).
6. Ship it as the default `CommunityEndpoint` in `Config/default-config.json` (no path; YUMRAM adds `/submit`). Done in
   5.28.7: `https://yumram-results.bmjsoftware.workers.dev`. `Tests\NetworkInventoryTest.ps1` allows only that address.

**Logging (CEO, 2026-12-15).** Cloudflare's request logs can hold the IP address of whoever contacts the server, and
SHARED-DATA.md says we never keep it. So in **Worker › Settings › Observability**, Logs is off, and "Include invocation
logs" and "Persist logs" are unticked too (otherwise switching Logs on brings them straight back). Traces, Logpush and
Tail Workers stay off as well. `Server/wrangler.toml` pins all of this for wrangler deploys; `Tests\WorkerLogsOffTest.ps1`
fails if it stops doing so.
- **After any deploy** (a paste in the dashboard or `wrangler deploy`), open **Worker › Settings › Observability** and
  read it back: Logs off, invocation logs and persist unticked, nothing else switched on. Note the new version ID and
  that the read-back was done.
- **Turning Worker logging back on is a privacy change.** It needs the privacy page (and SHARED-DATA.md) updated first
  and the CEO's OK. Not even for debugging: use a test Worker without real users instead.
Collect and publish (on hold since 2026-12-19: the tool stops without `-Out` until every published number is made from
3 or more PCs; with `-Out <file outside the repository>` it builds a file for checking only):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File Tools\Build-CommunityKnowledge.ps1 -Account <account id> -Namespace <KV namespace id>
git add Community/cpu-community.json; git commit -m "Community results update"; git push
```

The server stores the cleaned JSON and deletes it at the end of the day it arrived plus 2 years. Once a day it also adds
the day's results to the month's record, which is deleted 2 years after its newest result (every expiry is
set to the end of a UTC day, so nothing stored shows a time of day); the IP address itself is never stored (it is hashed
with that day's own random salt, which is deleted at the end of the next UTC day like the counters, only
to limit each address to 30 submissions a day). Until the salt is deleted, someone who can read the server's private
store could find out an address by trying all possible ones. Each accepted submission also rewrites one key, "pulse", with a
fresh random code (no time, no address, nothing from the result; deleted at the end of the next UTC day), so the
owner's Game Stats sees new results within seconds without listing keys. Every submission is checked for plausible values on the
client, on the server and again by the builder; the builder stores medians, so one odd or fake result cannot
move a CPU's advice. The server's summary uses the same rules as the builder (one key per game, a value of 0 or less
is "not measured", a PC is its CPU + memory group + laptop/desktop, halves rounded away from zero on both sides); `Tests\CommunityGamesTest.ps1` checks that both
give the same numbers.
