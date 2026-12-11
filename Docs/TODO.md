# YUMRAM to-do list

The working list. New ideas are added as they come up; finished items move to "Done" with the week they shipped.

## How releases work now (from 2026-12-06)

- **One update a week.** Improvements are committed during the week and pushed together once a week, as one release.
- The plan: **keep improving every section, and keep comparing YUMRAM against more than 10 competing programs** (the
  table below). Every gap a competitor covers and YUMRAM doesn't goes on this list, and stays free.
- YUMRAM is free forever and meant to be the one program a PC needs: no paid tiers, no locks, no sign-ups.

## Next weekly push (planned: week of 2026-12-13)

Committed locally, waiting for the weekly push:

- [x] Simple VPN page: one big Connect button, Location picker, three cards (no tunnel list in Simple view)
- [x] No lag during scans, updates and cleaning: background work runs in Windows' background mode
- [x] Fixed garbled "Windowsâ€¦" in the Quick scan status
- [x] A VPN server that never answers is switched off by itself, so the internet comes back
- [x] Security page Simple view: cards with their own fix button
- [x] Free VPN checks itself at launch and daily; one-click repair if Cloudflare forgot it
- [x] Health check Simple view: cards with their own button
- [x] Settings: nothing saved when a box is wrong, plain-word errors, asks before throwing away changes, Reset defaults fixed
- [x] Empty lists show a short note instead of a blank box

## To do

### From the user (2026-12-06)

- [ ] **VPN countries without an account**: Bitmask/Riseup and VPN Gate are free with no account but use OpenVPN, which YUMRAM's engine doesn't run yet - research adding OpenVPN (licence, driver, signed binaries). Free WireGuard configs with no account don't exist (Proton needs an account; Windscribe's no-account API is paid).
- [x] **Page audit leftovers (2026-12-06)**: Settings keeps the expert-only numbers in its own Advanced section (redesign); per-page empty-list wording done in 5.28.4 (13 lists, UI\Shell.ps1).
- [ ] **Other pages that still lag**: measure the window's own timer work during long jobs (the job timers redraw
      every 250-400 ms).

## To do

### Gaps found against competitors

- [x] **Free-space wipe** (5.28.4, Disk cleanup > Wipe free space; hard drives only, cipher /w): overwrite a hard drive's free space so files deleted earlier can't be recovered either
      (CCleaner Drive Wiper, Eraser). Hard drives only; on SSDs explain encryption instead.
- [ ] **Undelete**: find recently deleted files on a drive and bring them back (Recuva, Glary File Undelete).
- [x] **Right-click menu cleaner** (5.28.4, Startup page > Right-click menu): menu commands and menu add-ons that programs
      add, turned off for your account (LegacyDisable / `Shell Extensions\Blocked`), Turn on puts them back. Not yet:
      the *Open with* list and Windows 11's packaged (Store app) menu entries.
- [x] **Disk space map**: already on Disk cleanup ("What's using my disk": biggest folders with drill-down and biggest files) since 5.15.2.
- [x] **Driver updates check** (Updates page; 5.28.4 adds a restore point first, like Driver Booster): show outdated drivers from Windows Update's own driver catalog (IObit Driver Booster,
      Snappy Driver Installer). No third-party driver downloads.
- [x] **Program updater**: already on the Updates page (winget, Skip this version / Never update this, history; #19).
      Check how much of this the Updates page already covers.
- [x] **Hosts-file ad and tracker blocking** (5.28.4, VPN page): one switch, about 10,000 sites (Peter Lowe + AdAway), undo and uninstall remove it (AdGuard, Wise Care 365 privacy).
- [ ] **Temperature and fan readings** where Windows exposes them (HWiNFO, Core Temp, Speccy).
- [x] **Scheduled cleanup**: already on Disk cleanup (opt-in weekly automatic clean of the safest categories) since 5.15.2.
- [x] **Startup impact** (5.28.4, Startup page column; Task Manager's thresholds, last 5 sign-ins averaged): how much each startup program costs at sign-in (Autoruns, Advanced SystemCare).
- [ ] **Browser privacy cleanup**: cookies and history per browser, keep-list for sites you stay signed in to
      (CCleaner, BleachBit).
- [x] **Ransomware folder guard** (5.27.9): decoy files + rename-burst check; the program is paused and you choose
      (Malwarebytes, Bitdefender Free).
- [ ] **Web protection**: block known malicious sites with the threat database's URL lists (Malwarebytes Browser Guard,
      Avast Web Shield).

- [x] **Existing free VPN setups: switch their DNS to 1.1.1.2** (5.28.4: "Turn on malware blocking" on the VPN page; the old device is kept until the new one is installed) (malware blocking). The tunnel file is in ProgramData (administrator only), so it needs the elevated tunnel helper; today only new setups and repairs get it.
- [ ] **Antivirus, professional grade (user 2026-12-06)**: research and add, free and key-free - done in 5.27.9: ISO/IMG, gz, tar, nested archives, running programs' memory, ransomware guard, faster matching (memory checked with the full database: no false alarms); still to do: 7z/rar (needs an LZMA/RAR decoder of our own), AMSI script scanning, boot-time scan of startup files, cloud hash reputation without a key.

- [ ] Scan memory: read files over 16 MB in pieces (with overlap) instead of whole - a scan with 8 workers still peaks
  near 1.2 GB on big programs and driver blobs (Docs\SCAN-BENCHMARK.md). Must keep findings identical.

### Waiting on the owner or an outside party (GitHub #9, #11 - code side done 2026-12-10)

- [ ] **Code signing** (#9): code side done (signing policy, gated SignPath steps in `release.yml`, `Tests/CodeSigningWorkflowTest.ps1`). Applied to SignPath Foundation 2026-12-10 - waiting for their answer.
      Owner: apply with the answers in `Docs/SIGNPATH-APPLICATION.md`, set up SignPath, add SIGNPATH_API_TOKEN and
      SIGNPATH_ORGANIZATION_ID, then clean-machine tests on Windows 10/11 (SmartScreen, install/upgrade/rollback).
- [x] **Sign the threat database** (#11): done 2026-12-10 - secret added, threat-db run #10 published the first
      signed database (checked with YUMRAM's own code). Keep the key file offline (USB stick or password manager).
- [ ] **Blocking at the moment a file opens** (#11; the user-mode real-time file check is done in 5.28.4): WESP needs MVI membership + an Artifact Signing WESP profile; an AMSI provider
      needs code signing; a minifilter driver is not planned. Revisit once #9 is done (Docs/PROTECTION.md).
      needs code signing. Revisit once #9 is done (Docs/PROTECTION.md).
- [ ] **Independent test** of the scanner by an outside lab (#11).

### Ongoing

- [ ] Keep the threat database growing (more open, key-free feeds; check each licence).
- [ ] Re-research Windows bloat each Windows release (new AI features, new ads) and add switches.
- [ ] Refresh screenshots for the website and store pages.
- [ ] Rework how programs are identified on the CPU and RAM pages.
- [ ] Offline backup of the update-signing key.
- [ ] 5.27.8 release: sign the manifest, push Signatures\, send hashes to the business side.

## Competitors we compare against

| Program | What it does well | YUMRAM status |
|---|---|---|
| CCleaner | Cleanup, browser cleanup, right-click menu, drive wiper, scheduled cleaning | Cleanup ✓ · right-click menu ✓ (5.28.4) · wiper, schedule: to do |
| BleachBit | Deep app-cache cleaning, shredder | App caches ✓ · shredder: to do |
| Glary Utilities | All-in-one: undelete, shredder, context menu, duplicates | Duplicates ✓ · context menu ✓ (5.28.4) · undelete, shredder: to do |
| Wise Care 365 | Cleanup, privacy, startup, system tune-up | Mostly ✓ · hosts blocking ✓ (5.28.4) |
| IObit Advanced SystemCare | One-click care, startup boot time, light/dark skins. Reviewers dislike its Pro upsell and "install our other programs" buttons | One click ✓ · themes ✓ · no upsell or bundled offers ✓ · boot time: to do |
| IObit Driver Booster | Outdated drivers in one list, restore point before installing, scan on start (can be turned off) | Drivers and firmware from Windows Update ✓ · restore point first ✓ (5.28.4) · no third-party driver sites (on purpose) |
| IObit Uninstaller | Uninstall with leftovers, bundled-software and browser-plugin removal, install monitor | Leftovers ✓ · browser extensions: check · install monitor: to do |
| IObit Malware Fighter | Malware scan, browser and ransomware guard | Own engine ✓ · ransomware guard ✓ · browser guard: malware-blocking DNS ✓ |
| Revo Uninstaller | Uninstall plus leftovers | ✓ (leftovers found and restorable) |
| Malwarebytes Free | Malware scan, browser guard, ransomware | Own engine ✓ · ransomware guard ✓ (5.27.9) · web protection: malware-blocking DNS on the free VPN ✓ |
| Avast / AVG Free | Antivirus, web shield, Wi-Fi inspector | Own engine + Guard ✓ · web shield: to do |
| Bitdefender Free | Antivirus, ransomware remediation | Own engine ✓ · ransomware guard ✓ (5.27.9) |
| Microsoft PC Manager | Boost, cleanup, Defender status | ✓ |
| O&O ShutUp10++ / Win11Debloat | Privacy and bloat switches | ✓ (bloat switches, all undoable) |
| Proton VPN Free / Cloudflare WARP | Free VPN | ✓ (built-in free VPN) |
| Speedtest by Ookla | Speed test | ✓ (from this week) |
| Patch My PC / Ninite / UniGetUI | App updates | Updates page · check gaps |
| WizTree / TreeSize | Disk space map | To do |
| Recuva | Undelete | To do |
| HWiNFO / CrystalDiskInfo | Sensors, drive health | Drive and battery health ✓ · temperatures: to do |
| Autoruns / Process Explorer | Startup and process detail | Startup ✓ · boot impact: to do |
| Process Lasso | CPU scheduling | CPU care ✓ |

## Done

- Week of 2026-12-06: own antivirus only (ClamAV retired), 135,000 malware fingerprints, Guard checks them, Quick scan
  checks startup programs, AI and ads switches for Windows, Edge, Chrome and Brave, known-malicious browser extensions.
