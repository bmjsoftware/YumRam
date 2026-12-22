# Opt-in product diagnostics - design and privacy review (GitHub #22)

Status: **design only. Nothing in this document is collected or sent by any YUMRAM release.** There is no analytics
endpoint, no setting and no queue in the app. `Tests\NetworkInventoryTest.ps1` fails if a file starts using the network
without being added to the reviewed inventory below. The test also fails if a sharing switch is on by default. The
programme can ship only when every point in [Before anything is enabled](#before-anything-is-enabled) is done.

YUMRAM's promise stays the same: free, no account, no ads, and nothing leaves the PC unless the user turns a specific
feature on or presses a specific button.

## 1. What goes over the network today (5.28.4)

Each line is its own feature with its own control. Nothing here is "telemetry", and none of them is bundled with
another.

| Feature | Where | What is sent | Control (default) |
|---|---|---|---|
| Check for YUMRAM updates | `Core\Updates.ps1` | A request for public GitHub release information (api.github.com); downloads the signed update when the user installs it | Settings > General > Updates (on) |
| Threat database updates | `Core\ClamAv.ps1` | A request for the public `threat-db` release on GitHub; download only (the database and its signature file, `yumram-threat-db.sig`) | Security page, when the threat database is updated (download only) |
| Online research for unidentified programs | `Core\Research.ps1`, `Core\Uninstaller.ps1` | The program, publisher and product names of an item YUMRAM cannot identify (search and encyclopedia queries); never files, paths or the user's name | Settings > Privacy and data (on; the setting says exactly what is sent) |
| Community game benchmarks - share | `Core\Community.ps1` | A benchmark result (CPU model and bands, Windows build, frame rates) the user sees first; sent privately to the YUMRAM results server only (never GitHub); with no server configured nothing is sent. Only combined numbers from 3+ PCs are published | Settings > Privacy and data, "Share my game results" - one switch with the game results below since 5.28.9 (off; asked once after a game measurement or 3 games, with a preview of both) |
| Community game results - share (5.28.7) | `Core\Community.ps1`, `UI\CommunityDialog.ps1` | For the games played on the PC: game name, sessions, minutes, CPU and graphics load, lowest free RAM, RAM top-ups, hottest reading, CPU care level; and the CPU, graphics card, RAM size, laptop or desktop, Windows build and YUMRAM version. Never paths, other programs, user or PC names, IDs or times of day. The user sees the exact text first. After the one yes (5.28.8: sharing is simply on or off, no manual send), new sessions go to the results server privately after each game, at most 5 times a day; without a server nothing is sent. Never put on GitHub; only combined numbers from 3+ PCs are published | Settings > Privacy and data, "Share my game results" - the same one switch (off; asked once after 3 games or a game measurement, with a preview of both) |
| Community game benchmarks - use shared results | `Core\Community.ps1` | A weekly download of the public results file from GitHub | Settings > General, "Check GitHub for a new YUMRAM" (on; download only; never depends on sharing; no switch of its own since 5.28.9, a saved "off" is kept) |
| VirusTotal second opinion (5.28.5) | `Core\VirusTotal.ps1` | Only the SHA-256 fingerprint of a file YUMRAM flagged, with the user's own VirusTotal API key (www.virustotal.com, API v3, file report); never the file, its name or its path; nothing is uploaded. Without a key, the button opens the file's VirusTotal page in the browser (fingerprint in the address) | Off until the user adds their own free key (Security page, Check with VirusTotal); then after each scan, up to 8 finds |
| Driver and BIOS updates | `Core\DeviceUpdates.ps1` | Windows Update queries through Windows; maker support pages open in the browser | Updates page (on demand) |
| VPN and speed test | `Core\Vpn.ps1`, `Core\YumVpn.ps1`, `Core\WireGuard.ps1`, `Core\Admin\VpnAdmin.ps1` | Free VPN registration and tunnel; a connection check to 1.1.1.1 and 9.9.9.9 (port 443, no data sent) before and after connecting; speed test against Cloudflare's public test endpoints | VPN page (on demand) |
| Ad and tracker blocking (5.28.4) | `Core\Dns.ps1`, `Core\Admin\SystemAdmin.ps1` | Nothing about the user: when the user turns it on or presses Update the list, the administrator helper downloads two public block lists from fixed addresses (pgl.yoyo.org, adaway.org) and writes them to the hosts file | VPN page (off) |
| Report a problem | `Core\Report.ps1` | YUMRAM shows the report first. After the user's click it opens a pre-filled GitHub issue in the browser: GitHub receives the text then, and it is public after GitHub's own button | About (on demand) |
| Diagnostics (crash and freeze recorder, #10) | `Core\Diagnostics.ps1` | **Nothing.** Local files only; export saves a text file the user chooses where to put | Diagnostics page |

## 2. The proposed programme: "Share anonymous reliability statistics"

One separate switch, **off for new and existing installs**, never re-enabled by an update, reset, repair or config
migration. Declining it changes nothing else in YUMRAM, and YUMRAM never asks about it again.

### 2.1 The questions it must answer (every field maps to one)

- Q1. Which features fail most often, and on which Windows builds?
- Q2. Which actions are often cancelled, unavailable or blocked by permissions?
- Q3. Which scans, updates and cleanups are slow, and on what broad kind of PC?
- Q4. Do RAM and CPU actions keep their benefit, or does it fade quickly?
- Q5. Which settings screens keep producing validation errors?
- Q6. Which hardware and driver combinations keep hitting unsupported paths?

### 2.2 Data dictionary (schema 1) - an allow-list; anything else is rejected on both ends

One **daily summary** at most, never a stream of events. Payload cap: 8 KB.

| Field | Type / values | Question |
|---|---|---|
| `schema` | `1` | - |
| `app` | YUMRAM version, e.g. `5.29.0` | all |
| `channel` | `release` \| `test` | all |
| `os` | `win10` \| `win11` + build family (e.g. `26100`) | Q1, Q6 |
| `arch` | `x64` \| `arm64` | Q1 |
| `device` | `laptop` \| `desktop` \| `unknown` | Q3 |
| `cpu` | vendor (`intel` \| `amd` \| `other`) + core band (`1-4`, `5-8`, `9-16`, `17+`) | Q3, Q6 |
| `ram` | band (`<8`, `8-15`, `16-31`, `32+` GB) | Q3, Q4 |
| `gpu` | vendor (`nvidia` \| `amd` \| `intel` \| `other`) - only when a graphics feature failed | Q6 |
| `admin` | `user` \| `admin` \| `noprompt` | Q2 |
| `features[]` | `{key, started, completed, partial, cancelled, failed, unavailable, denied}` counts per feature key from a fixed list (`ram_reclaim`, `deep_reclaim`, `game_prep`, `cpu_care`, `disk_scan`, `disk_clean`, `security_scan`, `quarantine`, `app_update`, `driver_scan`, `startup_change`, `uninstall`, `vpn_connect`, `settings_apply`, `diag_recorder`) | Q1, Q2 |
| `errors[]` | `{key, category, code}` - category from a fixed list, code = Win32/HRESULT number only; at most 20 | Q1, Q6 |
| `durations[]` | `{key, band}` - `<1s`, `1-10s`, `10-60s`, `1-5m`, `5m+` | Q3 |
| `reclaim` | gain bands kept after 30 s (`none`, `<256MB`, `256MB-1GB`, `1GB+`) and the share that faded | Q4 |
| `validation[]` | `{screen, count}` - settings page key only, never the typed value | Q5 |
| `receipt` | random 128-bit value, new for every send, shown to the user | deletion |

**Never collected**, also not "just in case": user, PC or domain name, email, account or SID, machine GUID, any
permanent install or device id, serial numbers, MAC/SSID/BSSID, precise location, program, process, service, game or
window names, command lines, file or folder names, registry paths or values, URLs, search terms, VPN configs or keys,
tokens or secrets, crash or memory dumps, screenshots, clipboard, environment variables, and log text. No fingerprint
built from many precise hardware fields: everything above is a band or a vendor.

A network request shows the sender's IP address to the server and the networks in between while it is delivered.
YUMRAM's wording must not claim otherwise. The server must not store IP addresses with the data.

### 2.3 On the PC

- Counters live in memory and in a small local file (`stats-queue.json`) of at most 7 daily summaries. The oldest is
  dropped, so no network failure can grow it.
- **Preview data** shows the exact bytes that will be sent - the same buffer that is sent, not a second rendering.
- **Off** stops collecting immediately and deletes the queue. **Clear** deletes the queue without turning it off.
- HTTPS only, to one fixed BMJ Software endpoint compiled into the release (not configurable to another host). No
  API secret in the client.
- No retries in a loop: one attempt a day, then the next day. A failed, slow, rate-limited or strange answer never
  touches any other feature.
- The receipt of each send is listed under Settings > Privacy, with "ask to delete this submission".

### 2.4 One-time diagnostic report (support)

Stays user-started and local-first:
- the Diagnostics page (#10) builds a redacted text report and shows it before saving;
- *Report a problem* shows the report, then opens a pre-filled GitHub issue that the user submits themselves.

Neither sends anything by itself. Full logs, ETW traces and dumps are never attached by YUMRAM. If a "send this
report" button is ever added, it needs its own preview, its own consent and the same endpoint rules as above. It must
never go through the statistics endpoint.

### 2.5 Server and data lifecycle (to be decided by BMJ Software before anything ships)

- Operator: BMJ Software. Host and processors are named in the privacy notice (for example a Cloudflare Worker like
  `Server\community-worker.js`, with storage location stated).
- Strict schema validation on the server: unknown fields, oversize payloads and free text are rejected.
- Rate limits and abuse protection without keeping raw IP addresses. Anything short-lived needed for abuse protection
  is documented with its lifetime.
- Raw summaries are kept **30 days** and then only aggregates (counts per version / build / band) for **24 months**.
- Deletion by receipt within the 30 days. After that the data is only in aggregates and cannot be tied to anyone.
- Access to raw records limited to maintainers and logged. The incident response and deletion procedure are written
  down.

### 2.6 Consent text (draft)

> **Share anonymous reliability statistics** (off)
> Once a day YUMRAM can send a small summary of which of its features worked, failed or were slow, with your Windows
> version and broad PC type (for example "laptop, 8-15 GB RAM"). It never includes your name, files, programs, games,
> browsing or anything that identifies this PC. [Preview data] [What exactly is sent and why] [Clear]
> It goes to BMJ Software (operator, host: …), raw summaries are deleted after 30 days. Turning this off deletes
> anything not sent yet. YUMRAM works exactly the same either way.

## Before anything is enabled

1. BMJ Software approves this data dictionary and the questions (no field without a question).
2. Hosting, processors, storage location, retention and deletion are decided and published in the privacy notice, and
   in About and Settings with the same words. The business-side session owns the privacy page and winget listing and
   is told first.
3. Server schema, sample payload and retention policy are public for review (in this repository).
4. Tests exist and pass:
   - no statistics traffic when off, including after an upgrade, reset, repair, restart and network retry;
   - each purpose has its own consent, and turning one on does not turn another on;
   - the preview is byte-for-byte what is sent;
   - unknown fields and secrets are rejected by the client and the server;
   - redaction cases: user, PC and domain names, emails, profile paths, command lines, registry values, VPN keys,
     URLs, and hostile log text;
   - turning it off stops sending and deletes the queue;
   - a network or server failure, a bad answer and rate limiting never affect other features, and the queue stays
     bounded.
5. `Tests\NetworkInventoryTest.ps1` is updated in the same change, with the new file and host listed in section 1.

Until then the answer to "does YUMRAM collect usage data?" stays: **no**.
