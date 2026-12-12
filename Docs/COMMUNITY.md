# Community game results — how sharing works

YUMRAM can learn which CPU care level gives the best game frame rates on a PC (**Settings › CPU › Measure
games on this PC**). Sharing those results lets everyone with a similar CPU get good settings before they
measure anything themselves.

## Real games you play (5.28.7)

YUMRAM notices a game when it runs from a game library folder (Steam, Epic, GOG, Xbox, EA, Ubisoft, Riot or any
"Games" folder) or is on the known-games list, and keeps a short record of each session on your PC. After three
games it asks once - with the exact text - whether you want to share these numbers so YUMRAM can learn the best
settings for each game on each kind of PC. Only what helps games run better is shared:

**Per game:** its name, number of sessions and minutes played, average and highest CPU load, highest graphics load,
lowest free memory, memory top-ups, the hottest reading and the CPU care level in use.
**Per PC:** CPU model and layout, graphics card, memory size, laptop or desktop, Windows build, YUMRAM version.
**Never:** files or folders, other programs, user or PC names, accounts, addresses, IDs or times of day.

With "always share" on and a results server configured, new sessions are shared quietly at most once a day and never
twice. Without a server nothing is sent at all.

To see what people shared (maintainer):

```powershell
$env:YUMRAM_EXPORT_TOKEN = '<EXPORT_TOKEN>'   # sent as an Authorization header, never in the address
powershell -NoProfile -ExecutionPolicy Bypass -File Tools\Show-CommunityGames.ps1 -Server https://<worker-url> -Pcs -Csv $env:USERPROFILE\Desktop\game-results.csv
```

## For users — it is your choice

| Setting (Settings › Privacy) | Default | What it does |
|---|---|---|
| **Help everyone: share my game benchmark results** | **Off** | After "Measure games", YUMRAM shows the exact text and shares it only if you press **Share** (or automatically if you ticked "always share"). |
| **Use game results shared by other people with the same CPU** | On | Once a week YUMRAM downloads a public file from GitHub (`Community/cpu-community.json`). The request carries nothing about you. |

**Shared:** CPU model and layout (cores, threads, hybrid, cache groups), laptop or desktop, Windows build,
YUMRAM version, and the frame rates YUMRAM's own test game reached with each CPU care level.
**Never shared:** program names, files, paths, user or PC names, accounts, location, any ID that identifies you.

**How shared results are used:** only while a detected game is in front, only when at least **3** people with
your CPU (or the same CPU layout) contributed, only when one level was clearly better (≥ 10 % higher median 1 % lows),
and only until your own PC has measured games — your own measurements always win.

## For the maintainer

### Privacy: who sees what
- **Owner only:** each person's shared results. They live only in the results server's Cloudflare KV store and are
  read only through `GET /export` with `Authorization: Bearer <EXPORT_TOKEN>` (compared in constant time; a token in the
  address is refused). There is no other read path. Exports and spreadsheets are saved outside the repository and are
  never committed (`.gitignore` also blocks `yumram-results*.json`, `results-export*.json`, `game-results*.csv`).
- **Public:** `Community/cpu-community.json` holds only combined numbers (medians and counts) for CPUs and games with
  3 or more contributing PCs. Nothing about one person or one PC.
- Shared results never go to GitHub (5.28.7 removed the old GitHub-issue route).

### Results server (users need no account)
`Server/community-worker.js` is a Cloudflare Worker (the free plan is enough):

1. Create a free Cloudflare account (only you can do this), then **Workers & Pages › Create › Worker**.
2. Paste `Server/community-worker.js`.
3. **Storage › KV › Create namespace** (e.g. `yumram-results`) and bind it to the worker as `RESULTS`.
4. Worker **Settings › Variables**: add secret `EXPORT_TOKEN` (a long random string). Leave Workers logging off.
5. Deploy and note the URL (e.g. `https://yumram-results.<you>.workers.dev`).
6. Ship it as the default `CommunityEndpoint` in `Config/default-config.json` (no path; YUMRAM adds `/submit`). Done in
   5.28.7: `https://yumram-results.bmjsoftware.workers.dev`. `Tests\NetworkInventoryTest.ps1` allows only that address.
Collect and publish:

```powershell
Invoke-WebRequest "https://<worker-url>/export" -Headers @{ Authorization = "Bearer $env:YUMRAM_EXPORT_TOKEN" } -OutFile $env:TEMP\yumram-results.json
powershell -NoProfile -ExecutionPolicy Bypass -File Tools\Build-CommunityKnowledge.ps1 -ExportFile $env:TEMP\yumram-results.json
Remove-Item $env:TEMP\yumram-results.json
git add Community/cpu-community.json; git commit -m "Community results update"; git push
```

The server stores only the cleaned JSON and deletes it at the end of the day it arrived plus 2 years (every expiry is
set to the end of a UTC day, so nothing stored shows a time of day); the IP address is never stored (it is hashed
with that day's own random salt, which is deleted at the end of the next UTC day like the counters, only
to limit each address to 5 submissions a day). Every submission is checked for plausible values on the
client, on the server and again by the builder; the builder stores medians, so one odd or fake result cannot
move a CPU's advice.
