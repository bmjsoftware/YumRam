# Competitive review (YUMRAM 5.18.0, November 2026)

How YUMRAM compares with the tools people use for the same jobs, what it does better, what it still lacks, and what
was fixed because of this review. Earlier version of this review: 5.4 (its roadmap items are marked below).

## The tools

| Job | Tools people use |
|---|---|
| Free / manage RAM | Mem Reduct, Wise Memory Optimizer, WinMemoryCleaner, Microsoft PC Manager, Razer Cortex |
| Gaming stutter (standby list) | ISLC (Intelligent Standby List Cleaner) |
| CPU priority / background hogs | Process Lasso (ProBalance) |
| Startup programs | Task Manager, Autoruns, CCleaner |
| Disk cleanup | Windows Disk Cleanup / Storage Sense, BleachBit, CCleaner |
| What's using my disk | WinDirStat, WizTree, TreeSize |
| Live readings and temperatures | Task Manager, HWiNFO, MSI Afterburner, Core Temp |
| Crashes, freezes, blue screens | Windows Reliability Monitor, Event Viewer, BlueScreenView, WhoCrashed, WinDbg, HWiNFO logging, OCCT, Microsoft PC Manager, CrystalDiskInfo, MemTest86 |
| Windows bloat | WinUtil, O&O ShutUp10++ |
| Uninstall programs + leftovers | IObit Uninstaller, Revo Uninstaller, Geek Uninstaller, Windows Settings > Apps |

## Pros - where YUMRAM is better

- **One tool instead of six:** RAM care, CPU care, startup apps, Windows bloat, disk cleanup, disk usage and live
  readings with temperatures, explained in plain words.
- **Honest numbers:** every reclaim is re-measured after Windows settles (5 / 15 / 30 s) and only real gains count;
  Mem Reduct-style tools show what was trimmed, not what was kept.
- **Goal-based, careful automation:** keeps RAM above *your* goal and backs off when it cannot help; protected,
  security, driver, game, unknown and (since 5.16.1) overclock/undervolt tools are never touched.
- **Knows every program** (signatures, installed software, Store packages, optional web research) and says what it
  is for - none of the RAM tools do this.
- **Safe disk cleanup:** sizes and explanations first, "open folder" to look, a list of every deleted file, Windows'
  own tools for system areas; never personal files, cookies or passwords (BleachBit/CCleaner can).
- **Every setting can be undone exactly** (Windows bloat settings, startup items, GPU preferences, CPU care); removed apps come back from the Microsoft Store.
- **No drivers, no account, no telemetry, free.**

## Cons - where competitors are still ahead

| Gap | Who does it | Status |
|---|---|---|
| Anti-stutter standby-list cleaning while gaming | ISLC | **Added in 5.16.4** (opt-in, administrator) |
| Fast whole-drive "what's using my disk" | WizTree (reads the NTFS file table, seconds) | 5.16.4: results appear live while scanning; a full NTFS reader is not planned (needs raw disk access) |
| Exact CPU core temperatures | HWiNFO, Core Temp (kernel drivers) | By design: Windows' thermal zone only - no kernel drivers (WinRing0 is flagged by Windows) |
| Signed program, WinGet / Scoop listing | WinMemoryCleaner, Process Lasso | Open (needs a code-signing certificate - an owner decision) |
| Command-line actions (e.g. a "Free RAM" shortcut) | WinMemoryCleaner, Mem Reduct | Done in 5.28.4 (`yumram reclaim quick\|deep`, status, health, diagnostics export; JSON and exit codes) |
| Uninstall programs from the same window, with leftover clean-up | IObit Uninstaller, Revo, CCleaner, PC Manager | **Added in 5.17.0** (own uninstaller, then leftovers to the Recycle Bin, registry backed up first). Not planned: install monitoring / snapshots (Revo Pro) and forced removal of broken programs without an uninstaller |
| Real-time per-app rules (CPU affinity, priority classes) | Process Lasso | Done for games (5.28.4, #13): per-game CPU profiles with CPU Sets or hard affinity, priority (never Real-time), import/export and an A/B test; per-app rules beyond games not planned |
| Native look and start-up time | All compiled tools start in < 1 s | Improved (5.16.0 helper cache, 5.16.2 own icon and title bar); PowerShell + WPF still needs ~3 s |

## 5.4 roadmap - where it stands

1. Tray icon with live RAM % - **done**.
2. Standby-list guard for gaming (ISLC-style) - **done in 5.16.4**.
3. Choose reclaim areas in Settings - **done**.
4. Command-line switches - done in 5.28.4 (Docs/CLI.md).
5. ProBalance-style CPU care - **done** (CPU care, with self-check and undo).
6. Code signing / WinGet - open (owner decision).

## Added in 5.18.0

| Area | Compared with | What YUMRAM does now |
|---|---|---|
| Security status | Windows Security, Norton/IObit "security scans" | Any antivirus and VPN; firewall, UAC, Secure Boot, encryption, RDP, SMBv1, updates; honest "your call" for memory integrity (blocks undervolting) |
| Malware hiding places | Sysinternals Autoruns, FRST | Own threat check of Run keys, Startup folders, tasks, services, WMI triggers, hosts, proxy, forced extensions - reports only |
| Software updater | Patch My PC, IObit Software Updater | WinGet updates bound to exact ID, source and reviewed version; skip/never per program; history; program lists; optional updates while away (5.28.4) |
| Second opinion | Emsisoft Emergency Kit, ESET Online Scanner | Optional ClamAV scan (open source; ~60% detection per Splunk 2022 - labelled as a second opinion) |
| Broken / orphaned programs | BCUninstaller (orphans), Geek (forced removal) | "Broken entry" detection via Windows Installer state and missing uninstallers; clean-up with .reg backup |
| Safety net | Revo (restore point before uninstall, history) | Restore point as administrator; uninstall history |
| Cleaning without Windows tools | BleachBit (own cleaners) | Recycle Bin, Delivery Optimization and Windows.old cleaned by YUMRAM's own code; DISM / cleanmgr removed |
| Debloat coverage | Win11Debloat, WinUtil, O&O ShutUp10++ | 74 apps, 24 settings with exact undo |

Not planned (and why): a real-time antivirus engine (needs a kernel driver and daily signatures - recommend
Bitdefender Free or keep the built-in one), a VPN service (needs servers - recommend Proton VPN / Mullvad),
cleaning WinSxS / the driver store by deleting files (breaks Windows Update and drivers).

## Added in 5.17.0

- **Uninstall programs** (user: "having ability like IObit Uninstaller"): every desktop program and Store app with
  size, install date and plain advice, biggest first, searchable. Runs the program's own uninstaller and then finds
  what it left behind. Safer than IObit / Revo's defaults: only exact-name matches, never a folder used by another
  program or with a program running in it, settings folders unticked, folders to the Recycle Bin and registry keys
  backed up to a `.reg` file you can double-click to restore. Also bundles no extra software and shows no ads (IObit
  Uninstaller's free version does both).

## Fixed because of this review (5.16.4)

- **Anti-stutter while I play** (Settings > Gaming, off by default): while a game runs and YUMRAM is administrator,
  when free memory is below 1 GB and Windows' standby cache is above 1 GB, the standby cache is emptied (at most
  every 30 s) - ISLC's default rule. Measured on the test PC: standby 5.4 GB -> 0, free 0.16 GB -> 5.5 GB; the work
  runs in the background (window thread 20-32 ms per check, every 5 s, only while a game runs).
- **What's using my disk** works like a disk analyzer should: folders appear at once, sizes fill in biggest-first
  while it scans (a full C:\ took 85 s and showed nothing until the end), Stop, the last result is remembered, and
  rows are compact.


---

# Expanded competitive benchmark — 1 December 2026

This dated review expands the 5.18-era comparison above. It is a **feature and product-positioning benchmark**, not a lab test, security certification, or claim that every edition of every product includes every feature. Capabilities and entitlements vary by edition, Windows version, region, and vendor release. The comparison below uses current vendor documentation where available and YUMRAM's current source tree on main as the baseline.

## Executive assessment

YUMRAM should position itself as a **Windows PC care and diagnostics hub**, not merely a RAM cleaner. Its product scope now crosses performance, memory, CPU scheduling, startup, Windows configuration, storage, uninstall, software and device updates, security posture, network checks, hardware readings, and game-aware behaviour.

The strongest differentiator is the combination of:
- goal-based RAM management that backs off when it cannot help, plus measured reclaim results after Windows settles;
- dynamic CPU care with foreground awareness, safeguards, restoration, and a local game benchmark;
- one health report that links findings to the page that can address them;
- safe cleanup, exact duplicate identification, uninstall leftovers with registry backup, and reversible Windows changes;
- Windows Update / driver / firmware offers, WinGet application updates, DNS testing, VPN status checks, and optional ClamAV second-opinion scanning;
- a no-account, no-telemetry, free product philosophy.

The biggest gaps are not a lack of buttons. They are **trust and distribution, diagnostic depth, CPU scheduling quality, breadth and reliability of app updates, deep startup inventory, disk-scan speed, hardware sensor coverage, and explicit recovery/automation workflows**.

Important boundary: YUMRAM is not an antivirus replacement, VPN provider, full system-image backup product, or hardware sensor suite. It should integrate with those specialists and explain the boundary honestly.

## Competitors and adjacent specialists

There are more than twenty relevant products here. They are not all direct one-for-one competitors: some are broad suites, some are specialists that define the quality bar for one feature, and some are Windows-native tools users already have.

### 1. Broad PC maintenance suites

| Product | What its own documentation says it does well | What YUMRAM should learn |
|---|---|---|
| Microsoft PC Manager | PC boost, cleanup, storage management, popup management, health check, and a toolbox. [Microsoft PC Manager](https://pcmanager.microsoft.com/en-us?channel=303406) | Simple language and a short path from health finding to action. YUMRAM should preserve more explanation, reversible actions, and evidence behind each finding. |
| CCleaner Professional | Health Check, startup management, app sleep mode, software and driver updating, automatic cleaning, disk analysis, and uninstall functions. [CCleaner feature policy](https://www.ccleaner.com/legal/products-policy) · [Professional features](https://www.ccleaner.com/ccleaner/professional) | A cohesive maintenance dashboard and scheduled maintenance are expected. YUMRAM already covers many jobs, but should make scheduling and update status more coherent. Avoid broad or opaque cleaning by default. |
| IObit Advanced SystemCare and its companion tools | A suite spanning PC cleaning and optimization, RAM optimization, privacy and web protection, driver updating, software updating, uninstalling, and other utilities. [IObit feature catalogue](https://www.iobit.com/en/features.php) | Users value a single place for related tasks. Do not copy the entire bundle or adopt aggressive registry-cleaning claims. Keep every operation narrowly scoped, explained, and reversible. |
| Glary Utilities | Junk and privacy cleaning, shortcut repair, duplicate finding, startup management, uninstalling, driver management, software updating, and disk tools. [Glary Utilities overview](https://glarysoft.com/kb/welcome-to-glary-utilities/) | The breadth of small maintenance tools is a useful benchmark. YUMRAM already covers several; add only those with clear user demand and safe tests. |
| Wise Care 365 | PC checkup, cleaner, system tune-up, privacy tools, game booster, process monitor, hardware overview, and many utilities. [Wise Care 365 feature manual](https://www.wisecleaner.com/help/wisecare365/overview/feature.html) | Its category structure makes a large feature set discoverable. YUMRAM should keep the Simple / Detailed presentation and group features by user goal rather than expose a wall of switches. |

### 2. Memory, CPU, and gaming specialists

| Product | Specialist strength | YUMRAM comparison and lesson |
|---|---|---|
| Process Lasso | ProBalance dynamically adjusts process priorities under heavy CPU load; persistent rules include priority and CPU affinity, plus CPU Limiter and Performance Mode. [Process Lasso documentation](https://bitsum.com/apps/process-lasso/docs/) · [CPU affinity guide](https://bitsum.com/apps/process-lasso/docs/rules/cpu-affinities/) | This remains the key CPU-care benchmark. YUMRAM has foreground-aware dynamic restraint and game learning, but its current make-room path uses hard affinity. Prefer Windows CPU Sets as a softer scheduling preference where supported, retaining a carefully tested fallback. |
| Razer Cortex | Game Booster can automatically activate when a game starts, manage non-essential background processes, show an FPS counter, and restore the previous state after gaming; System Booster also cleans junk. [Razer Cortex Booster](https://www.razer.com/ca-en/cortex/booster) | Game detection and automatic restore are table stakes for gaming mode. YUMRAM already has game-aware CPU/RAM care; next improve per-game explanations, before/after evidence, and safe restoration rather than indiscriminately killing background apps. |
| Intelligent Standby List Cleaner (ISLC) | A focused gaming utility with configurable standby-list and available-memory thresholds, automatic purge behavior, and timer-resolution controls. [Wagnardsoft ISLC release thread](https://www.wagnardsoft.com/forums/viewtopic.php?pubDate=20251225&t=1256) | YUMRAM already has an opt-in standby-list guard. Keep it off by default, explain what is being purged, and measure real game outcomes. Do not turn timer-resolution changes into a default tweak. |
| Mem Reduct | A small real-time memory monitor/cleaner that can clear working sets and Windows memory lists; its README notes administrator requirements and use of internal Native API features. [Mem Reduct project](https://github.com/henrypp/memreduct) | Lightweight monitoring and direct memory-area controls appeal to power users. YUMRAM's advantage should remain goal-based policy, process identification, back-off, and honest post-action measurement—not a bigger purge button. |
| WinMemoryCleaner | An open-source memory utility using Windows APIs, with selectable memory areas, command-line operation, event logging, portable use, and a documented signing/package-distribution history. [WinMemoryCleaner README](https://github.com/IgorMundstein/WinMemoryCleaner/blob/main/README.md) · [change log](https://github.com/IgorMundstein/WinMemoryCleaner/blob/main/CHANGELOG.md) | Its visible command-line operation, event logs, package-manager availability, and code signing are strong trust and automation examples. YUMRAM needs a supported CLI and signed releases. |
 
### 3. Windows setup, privacy, startup, and app deployment

| Product | Specialist strength | YUMRAM comparison and lesson |
|---|---|---|
| Chris Titus Tech WinUtil | App installation, Windows tweaks, troubleshooting, Windows Update controls, repeatable presets, automation, and custom Windows 11 image creation. It documents reversible changes and no telemetry. [WinUtil documentation](https://winutil.christitus.com/) · [user guide](https://winutil.christitus.com/guides/) | YUMRAM has bloat/privacy controls and health checks, but not a full new-PC setup or repair workbench. A small, curated repair and setup area could help; avoid becoming an unreviewed script launcher. |
| O&O ShutUp10++ | A large privacy/settings catalogue with recommendation levels, export/import profiles, undo, and restore-point support. Its current documentation describes roughly 300 settings across privacy and Windows behavior. [Feature comparison](https://manuals.oo-software.com/ooshutup10/docs/introduction/feature-comparison/) · [settings overview](https://manuals.oo-software.com/ooshutup10/en/docs/features/overview/) | YUMRAM's smaller, curated set is a safety advantage, but coverage is narrower. Improve version-aware descriptions, explain compatibility consequences, and add exportable privacy profiles before simply increasing the number of toggles. |
| Microsoft Sysinternals Autoruns | A very broad view of auto-start locations: Run keys, Startup folders, services, drivers, shell extensions, Winlogon, Explorer extensions, and more. [Autoruns documentation](https://learn.microsoft.com/en-us/sysinternals/downloads/autoruns/) | YUMRAM covers common startup locations and several threat-persistence locations. A read-only advanced inventory of additional auto-start surfaces, with signer and risk explanations, is a meaningful gap. Do not expose dangerous disable actions without backups and clear warnings. |
| Patch My PC Home Updater | Installs and updates 500+ applications, supports silent and scheduled updates, skips selected apps, suppresses restarts, and bulk-uninstalls applications. [Patch My PC Home Updater](https://patchmypc.com/product/home-updater/) | YUMRAM currently relies primarily on WinGet for application upgrades. Improve supported-app coverage by using package-manager sources safely, and add a user-controlled schedule, skip list, restart handling, and a clear update history. Do not maintain an opaque driver-download catalogue. |
| Ninite Updater | Detects apps automatically and installs available updates in the background, in bulk, without users visiting vendor websites or stepping through each installer; it emphasizes avoiding bundled junk. [Ninite Updater](https://ninite.com/updater/) · [How Ninite works](https://ninite.com/help/how-ninite-works/) | Make app maintenance low-friction. YUMRAM's update results should clearly identify app, publisher, current version, target version, source, restart requirement, and outcome; batch actions should be opt-in and auditable. |

### 4. Uninstalling and storage analysis

| Product | Specialist strength | YUMRAM comparison and lesson |
|---|---|---|
| Revo Uninstaller Pro | Forced uninstall, Hunter Mode, traced-program monitoring, uninstall logs database, multiple leftover scan levels, and backup/history tools. [Revo product features](https://www.revouninstaller.com/) · [manual](https://www.revouninstaller.com/online-manual/) | YUMRAM's uninstall path is conservative: the vendor uninstaller first, strict leftover matching, Recycle Bin for files, registry export, and history. Revo's install-tracing is an advanced gap, but should only be considered after the current conservative behavior is well tested. |
| Bulk Crap Uninstaller (BCUninstaller) | Detects registered, portable, and unregistered applications; supports bulk operations, automation, forced removal, and leftover cleanup. [BCUninstaller](https://www.bcuninstaller.com/) | YUMRAM's app inventory should improve detection completeness and bulk workflow. Keep the strict matching and backup model; never make forced removal the default. |
| WizTree | Fast disk-usage analysis based on NTFS metadata, large-file discovery, name/size/date duplicate filtering, CSV/MFT export and import, and command-line workflows. [WizTree overview](https://www.wiztree.world/about/) · [4.34 release notes](https://wiztree.world/whats-new/) | YUMRAM's live-growing results and SHA-256 exact-duplicate detection are useful. The speed gap is real. Consider an optional, elevated NTFS metadata scan with a safe directory-enumeration fallback; keep full-hash confirmation for delete candidates. |
| WinDirStat | Disk-usage treemaps, large-file and duplicate discovery, multiple local/network/cloud sources, reports and export, and interactive drill-down. [WinDirStat project](https://github.com/windirstat/windirstat) · [feature overview](https://windirstat.net/) | YUMRAM should continue improving its file/folder scan, history, filters, and drill-down. A visual treemap and saved comparisons are more valuable than a risky raw-disk-only design. |

### 5. Hardware diagnostics, security, VPN, and recovery

| Product | Specialist strength | YUMRAM comparison and lesson |
|---|---|---|
| HWiNFO | Deep hardware inventory, broad real-time sensor monitoring, custom alerts, logging, graphs, tray/OSD output, and reports. [HWiNFO capabilities](https://www.hwinfo.com/about-software/) | YUMRAM intentionally avoids kernel sensor drivers and therefore cannot promise HWiNFO-level CPU core and platform coverage. Improve sensor-source labels, history and export; consider optional integration only if the vendor interface and licence allow it. |
| Microsoft Defender Antivirus | Built into Windows, with real-time, behavior-based and heuristic protection plus cloud-delivered protection and optional PUA blocking. [Microsoft Defender overview](https://learn.microsoft.com/en-us/windows/security/operating-system-security/virus-and-threat-protection/microsoft-defender-antivirus) | YUMRAM should complement Defender, not compete as an antivirus. Detect health/tamper/protection status accurately, explain gaps, and leave always-on protection to a dedicated security product. |
| Malwarebytes | Real-time protection against malware, phishing, exploits and ransomware; browser protection, quarantine, privacy controls, and VPN options depending on plan. [Malwarebytes for Windows](https://www.malwarebytes.com/windows) | YUMRAM's optional ClamAV scanner is a second opinion, not equivalent to real-time behavioral/web protection. State this clearly and never imply that a clean manual scan replaces Defender or another active antivirus. |
| Bitdefender Total Security | Real-time anti-malware, advanced threat defense, web protection, ransomware remediation, vulnerability scanning, firewall, and related security features. [Bitdefender Total Security feature list](https://www.bitdefender.com/consumer/support/answer/121668/) | This is a security-suite benchmark, not a feature checklist YUMRAM should reproduce. Concentrate on protection status, safe configuration guidance, threat-persistence visibility, and interoperability with installed AV. |
| Proton VPN | A real VPN service and client with WireGuard/OpenVPN, kill switch, split tunneling, leak protection, custom DNS, and other network features depending on plan. [Proton VPN Windows features](https://protonvpn.com/support/install-windows-vpn) · [feature catalogue](https://protonvpn.com/support/protonvpn-features) | YUMRAM detects VPN adapters and checks the connection/leak state, but it is not a VPN client or provider. Improve verification and guidance; do not build VPN servers or claim a connected tunnel is safe without checking routing and DNS behavior. |
| Macrium Reflect | File/folder backup and full disk/partition imaging, with full, differential and incremental backup options and scheduling. [Macrium Reflect documentation](https://reflect.macrium.com/webhelp/1208.htm) | YUMRAM has targeted undo, registry backups, logs, and some restore-point usage, but no system-image recovery. Do not build a backup engine. Make pre-change recovery clearer and guide users to dedicated imaging products for full disaster recovery. |

### 6. Windows-native tools are the baseline, not optional competitors

- **Storage Sense and Cleanup recommendations** already automate temporary-file and Recycle Bin cleanup and help users identify large/unused files. YUMRAM must explain what additional safety, measurement, or control it offers instead of presenting native Windows cleanup as useless. [Microsoft Storage Sense](https://learn.microsoft.com/windows/configuration/storage/storage-sense) · [Free up drive space](https://support.microsoft.com/en-us/windows/experience/storage-filemanagement/free-up-drive-space-in-windows)
- **Windows Performance Recorder and Analyzer (WPR/WPA)** capture and inspect ETW traces for CPU, disk, power, and application performance. YUMRAM can use them as an optional diagnostics path rather than inventing a profiler. [WPR introduction](https://learn.microsoft.com/en-us/windows-hardware/test/wpt/introduction-to-wpr) · [ETW tools](https://learn.microsoft.com/en-us/windows/win32/etw/event-tracing-tools)
- **CPU Sets** are Microsoft's soft process/thread scheduling mechanism and are compatible with OS power management; they are a better direction for future "make room" behavior than relying solely on hard affinity. [CPU Sets documentation](https://learn.microsoft.com/en-us/windows/win32/procthread/cpu-sets) · [SetProcessDefaultCpuSets API](https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/nf-processthreadsapi-setprocessdefaultcpusets)

## Cross-feature scorecard: where YUMRAM is strong and where it must catch up

| Feature area | YUMRAM today | Strongest specialist benchmark | Gap / recommendation |
|---|---|---|---|
| RAM management | Goal-based automatic care, protected process classes, back-off, manual/deep reclaim, delayed measurement | Mem Reduct, WinMemoryCleaner, ISLC | Keep the safer policy model; improve CLI, diagnostics and user-visible evidence. |
| CPU fairness | Dynamic restraint, foreground restore, game awareness, local game benchmark | Process Lasso | Per-game CPU Sets / affinity / priority profiles with ownership-safe restore done (5.28.4, #13); next: real-game frame-time capture for the A/B test. |
| Gaming | Game detection, opt-in standby-list guard, CPU care and learned game profile | Razer Cortex, ISLC, Process Lasso | Add per-game action history and before/after performance evidence; never promise FPS gains without measurement. |
| Health / diagnostics | Broad one-click health report with actions and a score | Microsoft PC Manager, CCleaner, Advanced SystemCare | Show evidence, severity rationale, last checked, source, and safe fix; avoid score inflation and cosmetic "optimizations". |
| Crash / incident diagnostics | Done in 5.28.4 (GitHub #10): background recorder, unclean-session detection, Windows evidence correlation (Kernel-Power 41, bug checks, WHEA, display resets, storage, driver/update changes, dump metadata), confidence levels, user symptom kept apart, redacted export | Reliability Monitor + Event Viewer (raw, no explanation), BlueScreenView / WhoCrashed (blue screens only, dump analysis), HWiNFO (sensor logs, no correlation) | Ahead on correlation and plain language; behind WhoCrashed/WinDbg on dump stack analysis (dumps are listed, not parsed) and HWiNFO on sensor coverage (no kernel driver by design). Next: read minidump headers for the faulting driver, and record GPU clocks/power where the driver offers them. |
| Disk cleanup | Measured categories, review before clean, deleted-file log, conservative exclusions | CCleaner, Glary, Windows Storage Sense | Keep safe defaults; improve scheduling and disk-space trend history. |
| Disk usage / duplicates | Live folder/file scan, largest-first results, SHA-256 exact duplicates | WizTree, WinDirStat | Improve scan speed, filtering and saved comparisons; preserve cryptographic confirmation before deleting exact duplicates. |
| Startup / persistence | Startup apps, delayed start, task/service and threat-persistence checks | Autoruns, CCleaner | Done in 5.28.4 (GitHub #26): read-only Advanced inventory (services, drivers, tasks, Explorer add-ons, Windows hooks, WMI, policy extensions) with signatures and Hide Microsoft. Still: no new disable switches without per-location backup and undo. |
| Uninstall | Desktop/Store inventory, vendor uninstall, conservative leftovers, registry backup, history | Revo, BCUninstaller, IObit Uninstaller | Improve detection and bulk workflow; do not weaken exact-match safeguards or add forced removal by default. |
| App updates | WinGet upgrades bound to ID, source and version, re-checked before install, verified after; holds; publisher-change stop; history; export/import; opt-in unattended updates (5.28.4) | Patch My PC, Ninite, IObit Software Updater | Broaden the catalogue (portable apps) without an unreviewed mirror. |
| Driver / firmware | Windows Update offers, selected install, BIOS and GPU support links | CCleaner Driver Updater, IObit Driver Booster | Stay conservative with Microsoft/OEM sources; add clear backup/rollback guidance instead of arbitrary driver packs. |
| Privacy / debloat | Curated settings and app list with undo | O&O ShutUp10++, WinUtil | Version-aware privacy profiles, export/import, and impact warnings; don't chase a raw setting count. |
| Hardware telemetry | CPU/GPU/VRAM/disk readings and limited temperature/drive health | HWiNFO | Improve sensor-source transparency and historical graphs; do not install kernel drivers just to claim sensor coverage. |
| Security | AV/firewall/UAC/security posture, threat-persistence checks, optional ClamAV second opinion | Defender, Malwarebytes, Bitdefender | Complement active AV; strengthen status, update, and hand-off guidance. No "YUMRAM antivirus" claim. |
| Network / VPN | DNS benchmark/change, VPN presence and public-IP/leak checks, open-Wi-Fi warning | Proton VPN and dedicated network diagnostics | Add local gateway, packet loss, latency/jitter and DNS-route checks; do not claim to provide a VPN. |
| Backup / recovery | Targeted undo, registry exports, logs, selected restore-point use | Macrium Reflect | Improve recovery plan and pre-change checkpoints; integrate or recommend imaging rather than build a backup engine. |
| Automation / support | Automatic RAM care/update checks, in-app problem report, local logs | WinMemoryCleaner, WinUtil, Ninite, Patch My PC | Done in 5.28.4: documented CLI with JSON schema 1, fixed exit codes and dry-run; the Diagnostics report is exportable from it. |
| Trust / distribution | GitHub release assets and SHA-256 verification | WinMemoryCleaner signing, established vendors' signed distribution | Sign executables and installers, sign the update manifest independently, publish provenance/SBOM, and add package-manager distribution only after signing and release gates are mature. |

## Strategic decisions

### Build / improve

1. **Trust before more features.** Signed binaries and installers, signed update metadata, reproducible release evidence, clear privacy statements, and published checksums should be a top product priority. A hash hosted beside an update is useful for corruption detection but is not an independent authenticity guarantee if the release account or channel is compromised.
2. **Make diagnostics a first-class workflow.** Offer an explicitly user-started "Why is my PC slow?" session that records a small, bounded WPR/ETW trace, explains CPU/disk/memory contention, and exports a local report. Warn that traces can contain process and file metadata; never upload automatically.
3. **Upgrade CPU care safely.** Prototype CPU Sets on supported Windows versions, verify original and applied state, restore after foreground/game changes and process exit, and retain affinity fallback only where necessary. Never ship this based on static code checks alone.
4. **Make app maintenance dependable.** Improve WinGet catalogue matching, show package ID/publisher/current/target version/source, add a skip list and user-controlled schedule, detect restarts, and retain verified outcome history. Use package-manager and vendor sources rather than building an unreviewed driver or installer mirror.
5. **Improve storage investigation.** Add saved scan snapshots, comparisons, filters and a faster optional NTFS metadata path. Keep the safe fallback and SHA-256 confirmation for destructive duplicate actions.
6. **Expand startup visibility before control.** Add an advanced, read-only Autoruns-style inventory for additional persistence locations, with publisher/signature and risk context. Only add reversible disable actions with per-location tests and exact restore.
7. **Add a real network troubleshooting flow.** Build on the existing DNS/VPN features with gateway reachability, DNS resolution, latency/jitter, packet loss, route and adapter checks. Make external test endpoints visible and opt-in.
8. **Expose automation and diagnostics.** Provide documented CLI verbs, JSON output, stable exit codes, and a dry-run/read-only mode. Do not let a command-line path silently bypass the same safety checks as the GUI.
9. **Improve hardware evidence without kernel-driver creep.** Track source, freshness, sampling rate and confidence for every temperature/health value. Consider optional HWiNFO shared-memory integration only after checking its documented interface and licensing.

### Integrate or recommend — do not recreate

- Keep Windows Defender or another active security product as the real-time protection layer; ClamAV remains a separately described second-opinion scanner.
- Recommend dedicated VPN providers rather than hosting YUMRAM VPN servers.
- Use WPR/WPA or PerfView for deep profiling rather than inventing a full ETW profiler from scratch.
- Recommend dedicated disk imaging/backup products for whole-system recovery.
- Use Windows Update and OEM support channels for drivers and firmware; do not ship an untrusted "all drivers" catalogue.

### Explicitly avoid

- Generic registry cleaning/defragmentation marketed as a speed boost.
- Automatically killing applications, purging memory lists, or changing timer resolution as the default.
- Driver-pack downloads from unverified mirrors.
- Forced uninstall or bulk deletion without exact identity, review, and recovery.
- Claiming antivirus, VPN, backup, or sensor capabilities that YUMRAM does not actually provide.
- Adding features just to make a longer comparison chart.

## Evidence and limitations

This review compares documented feature scope, not independent performance or protection efficacy. The feature pages are vendor-authored; marketing performance claims are not treated as verified benchmarks. Edition-specific and regional availability can differ. YUMRAM's feature statements refer to source and documentation in the current main branch on 1 December 2026; hardware-dependent behavior still requires real-PC testing.

