# YUMRAM to-do list

The working list. New ideas are added as they come up; finished items move to "Done" with the week they shipped.

## How releases work now (from 2026-12-06)

- **One update a week.** Improvements are committed during the week and pushed together once a week, as one release.
- The plan: **keep improving every section, and keep comparing YUMRAM against more than 10 competing programs** (the
  table below). Every gap a competitor covers and YUMRAM doesn't goes on this list, and stays free.
- YUMRAM is free forever and meant to be the one program a PC needs: no paid tiers, no locks, no sign-ups.
- **Before tagging:** run Actions > setup-window-first-start > Run workflow on main. It must be green (the real setup
  window, Finish, and YUMRAM opens).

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
- [x] Bug sweep fixes (2026-12-10): shredder never follows a picked folder link; crafted .tar no longer hangs the
      scanner; Leftovers/Startup/Health "Junk files" no longer crash on an empty list; a damaged config.json is kept
      aside with a notice and a non-number setting falls back to its default; the update work folder has a random name;
      game CPU profiles restore every process after a crash and the game history reads (and repairs) correctly;
      "Research this item again" comes back after research
- [x] Leftovers: only what is clearly the program's and holds nothing personal is under "Safe to remove"; the VPN page says
      "VPN not working - Turn off VPN" when the server stops answering (re-checked every 30 s); opening YUMRAM while it
      runs brings its window back without an administrator prompt, and saying No to that prompt opens YUMRAM without it
- [x] Nothing too big for the Recycle Bin (or on a drive without one) is "moved to the Recycle Bin" any more - it is left
      alone and said so; free-space wipe refuses USB sticks and memory cards; a failed DNS change keeps your original
      DNS for Undo; no update loop from OneDrive folders (and a version that failed twice is not retried); the launcher
      and Setup never roll back, update, uninstall or install over a git folder or worktree
- [x] No more frozen window on VPN connect/disconnect, Install and restart, Settings Apply or Restart File Explorer
      (which now asks first, as it closes folder windows and stops copies)
- [x] Program updates have a Stop button and a 30-minute limit; Store app removal says why at once; programs on an
      unplugged drive are no longer "broken"; Guard does not flag YUMRAM's own checked updater, old update folders
      are cleaned from Temp, and the Guard card has both answers (Quarantine / It's mine) as buttons

## To do

### Filed after 5.28.9 shipped (CEO, 2026-12-14)

- [x] **On or after 2026-12-23: remove the logging correction from Docs/SHARED-DATA.md** (CEO, 2026-12-15). The note
  under "3. What is never stored" says Cloudflare request logging was on until 2026-12-15 00:33 UTC; the kept entries
  are gone 7 days later. Remove the note and its comment line, nothing else.
- [x] **Reproducible release builds** (about 2-3 h). Building the same commit twice gives different files today, so the
  post-publish check has to compare the unpacked files one by one instead of whole-file SHA-256s.
  - 2026-12-22: this holds per kind of build machine only. The same commit gave two different installers on windows-2022
    (d850afc0) and windows-2025 (d2915db4). Compare a release with a build on the same image.
  - Zip entry times come from the checkout's file times (Tools\Build-Release.ps1, `$entry.LastWriteTime`). Use one fixed
    time instead, the commit's own time (`git log -1 --format=%cI`).
  - The stock .NET Framework compiler (csc 4.x, C# 5) has no /deterministic switch (checked 2026-12-14). Each build gets
    a new PE time stamp and a new module ID in YUMRAM.exe, and the installer carries the zip. So either zero those fields
    after compiling (and test that the exe still runs and its hash is then stable), or add Tools\Compare-Release.ps1,
    which ignores just those fields. Done = two builds of one commit give the same SHA256SUMS, or the compare tool
    says "same" with nothing ignored but those fields.
- [x] **5.29.0 - the real-time file guard skips YUMRAM's own update, safely** (about 3 h with tests). The file guard
  watches %TEMP% and scans every file YUMRAM unpacks into `%TEMP%\YUMRAM-update-<version>-<12 hex>\` while it updates
  itself (QA 2026-12-14: 5.28.8's scanner found nothing in the 5.28.9 package, so no harm today). Skip a file only when
  both hold: the folder is the work folder this YUMRAM itself made this time (Test-YumUpdateWorkPath, never just a
  matching name), and the file's SHA-256 matches the checked package (the signed manifest's zip, Add-YumTrustedUpdateExe).
  Tests: a copy of the folder name elsewhere is still scanned; a file changed inside the real folder is still scanned;
  the same YUMRAM.exe copied to another Temp folder is still flagged by the process Guard (QA's 3/3 check stays).
- [x] **Test builds must carry a version the real release replaces** (CEO, 2026-12-14; about 1-2 h). The owner's PC
  ran the r11 test build labelled 5.28.9; the updater sees the published 5.28.9 as the same version and never installs
  it, so the owner did not get the themes. Fix: pre-release and sitting builds get a pre-release version below the
  final one (for example 5.28.9-r11, which the updater treats as older than 5.28.9), set by Build-Release.ps1 from a
  -PreRelease name and shown in About. The updater's version compare must rank a release above every pre-release of the
  same number, and a test pins that (QA). Test: a 5.28.9-r11 install offers and installs the published 5.28.9. For a PC
  already on a same-numbered test build (the owner's now): a reinstall with the published setup fixes it at once.
- [ ] **MUST before 5.30.0 - the page loading bar sometimes runs through the summary cards** (owner bug report,
  2026-12-14 18:09, published 5.28.9, Reclaim center: "loading bar throw words and numbers"; screenshot
  C:\YUMRAM-testdata\ceo\owner-reclaim-busybar-20261214-1809.webp, where the bar crosses "Free for programs 7.14 GB").
  About half a day with the test.
  - Root cause (QA reproduced it with C:\YUMRAM-testdata\qa\busybar\busybar.ps1, the published 5.28.9 Shell code on
    the real XAML in a hidden window): Update-YumPageBusyUi only touches the shared PageBusyBar when the page on
    screen is in $script:YumPersistentPages (UI\Shell.ps1, top). Leave a busy page (the owner had Updates busy) for
    Reclaim center, What's running, Settings, About or the Overview, and the bar is neither hidden nor re-placed: it
    keeps the old page's height, still animating, even after the work ends. Updates busy -> Reclaim at the smallest
    window puts it at y 155-161, through the cards (y 112-183): the owner's screenshot. 31 FAILs across those pages.
  - Also: (b) pages without cards (Health, VPN, Settings) keep it at the top, where it lies on the page header once
    the page is scrolled at small sizes; (c) between the 400 ms ticks it can sit on the cards for a moment when a
    summary line appears or wraps or the window is resized (flicker on pages whose text keeps changing).
  - Fix, all three:
    1) Hide the bar whenever the page on screen is not working, also on pages outside the persistent list, and in
       Enter-YumPage on every page change.
    2) Take the absolute placement out: each page has its own thin bar in the gap under its own card row, and the
       shared code only shows or hides it, so it moves with the page (no measuring, no 400 ms lag).
    3) Pages without cards: a reserved strip at the top that nothing scrolls under.
  - Fixing only the placement does NOT fix the owner's bug: part 1 (hide it off the busy page) is the actual fix.
  - Test: QA's must-pass C:\YUMRAM-testdata\qa\MUST-PASS-5.30.0.md M1a-c, 0 FAIL on every page at 4 window sizes.
    Run QA's harness (busybar.ps1 -App <folder>; results in qa\busybar\out\result.txt) against the branch before
    handing over, and build the runner UI test on it (no YUMRAM there, like setup-window-first-start). Cases:
    (1) leave a busy page for EVERY other page, the Overview included: no bar unless that page works, none once
    nothing works; (2) busy before the Summary text, then fill it; (3) scroll and resize down to 900 x 560;
    (4) pages without cards. Lay the window out on a hidden HwndSource: a plain offscreen Measure/Arrange leaves
    IsVisible false, no card row is found and every check passes without testing anything. Never on the owner's PC.
  - Handover: the harness measures the shared PageBusyBar. Give every per-page bar one shared name pattern or style
    and tell QA before verifying, so QA adapts the harness first (a run must not go green just because the shared
    bar is gone).
- [ ] **5.30.0 - a reinstall of the same version also refreshes the administrator-only copy** (CEO, 2026-12-14; about
  2 h with a test). On the owner's PC the published 5.28.9 setup, installed over the r11 test build (also "5.28.9"),
  updated only the user folder. Get-YumProtectedCopyProblem (Core\Elevation.ps1) compares only VERSION, so the
  no-prompt copy in Program Files kept running r11 code (no Lavender) until the CEO cleared its VERSION by hand.
  Fix: write a SHA-256 of the program-file list next to VERSION in both places and compare that too (or have the setup
  mark the copy out of date). Test: same VERSION with one changed file is reported as out of date and rebuilt. With
  the test-build versions above (5.28.9-r11), a test build and the release always differ as well. Real users moving to
  a new version are not affected.
- [ ] **5.30.0 - "Enjoying YUMRAM?" ask for a GitHub star** (owner idea via CEO; about 1 day with tests and QA's word
  check). Rules (GitHub's Acceptable Use Policies: automated or rewarded stars are rank abuse):
  - YUMRAM never stars anything itself, never asks for a GitHub login or token, and never rewards a star. Everyone gets
    the same buttons (no "happy users only" gating).
  - A small banner on the Overview, NOT a pop-up window. It shows once, and only after real value: 7+ days since install
    AND a good moment (a clean that freed 1 GB or more, 3 games played with YUMRAM, or a finished clean scan). Never
    during a game, and never right after an error or a failed step.
  - Text: "Enjoying YUMRAM? A star on GitHub helps other people find it." Buttons: "Star on GitHub" (opens
    github.com/bmjsoftware/YumRam), "Something's not right" (a new GitHub issue, or Discussions), "Not now" (once more
    after 30+ days, at most 2 times ever), "Don't ask again".
  - A "Star YUMRAM on GitHub" link always in About and Settings.
  - Only a local record of what was clicked; nothing is sent. The privacy page needs no change (a site opens only when
    clicked).

### Do it ourselves (user 2026-12-11: "whole point of the program is to do it itself like OCCT ... not rely on other programs")

Audit of every place YUMRAM hands a job to another program or product (Windows' own parts - winget, Windows Update,
Memory Diagnostic - are fine). Most visible first.

- [x] **Stress test**: OCCT no longer found, offered or installed. YUMRAM's own test now covers CPU, RAM, the graphics
      card and its memory (Direct3D 11 compute, every answer checked) and both together (power supply), for 2 minutes,
      15 minutes or 1 hour, with a Stop button (Core\Benchmark.ps1, UI\HealthPage.ps1, Tests\OwnStressTest.ps1).
- [x] (5.28.7) **Antivirus row recommends other products** (Bitdefender, Avast, AVG, Kaspersky) with "Choose an antivirus" and
      "Open X website ›" links (Core\Security.ps1:17-42, 80-87; UI\SecurityPage.ps1:431-455). YUMRAM has its own
      antivirus: done - the row counts YUMRAM's real-time protection, its button turns it on, no product links.
- [x] (5.28.7, now "Run a quick virus scan") **"Second-opinion scanners" button** on the threat check (Emsisoft, ESET, AdwCleaner) (UI\SecurityPage.ps1:406, 414).
- [x] (5.28.7, now "Open YUMRAM VPN") **VPN row recommends Proton / Mullvad / Windscribe** and launches their apps ("Open Proton VPN", "Connect Mullvad
      VPN") (Core\Security.ps1:17-33, 189-196; Core\Vpn.ps1:206-214; UI\SecurityPage.ps1:855-860). YUMRAM has its own VPN.
- [x] (done in 5.28.8: the install and Proton sign-in buttons are gone, new tunnels always use YUMRAM's own engine, the advice names no provider; tunnels added with the WireGuard app earlier keep working) **Old WireGuard-app paths**: `wginstall` (winget install WireGuard / wireguard.com), `wgget` (Proton sign-in),
      the WireGuard-app engine (Core\WireGuard.ps1, VpnAdmin.ps1:409-431), Proton/Mullvad config advice
      (WireGuard.ps1:401-424, SecurityPage.ps1:1074).
- [x] (5.28.7) **VPN page checks use Mullvad's site** ("Check my connection" = am.i.mullvad.net, "Full leak test" opens
      mullvad.net) (Core\Vpn.ps1:12, 76-84; SecurityPage.ps1:587): done - YUMRAM's own check: address + country (Cloudflare trace page, IPv4 and IPv6), network owner (registries' RDAP), which DNS servers answer (whoami names); finds IPv4, IPv6 and DNS leaks.
- [ ] (5.28.9, CEO 2026-12-13) **VirusTotal** on every scan find ("Check on VirusTotal ›", key dialog, Settings section; its verdict can drop a
      find) (Core\VirusTotal.ps1, Core\YumScan.ps1:292-299, UI\SecurityPage.ps1:429, 524-578, 587, 843-845).
- [x] (5.28.9, CEO 2026-12-13) **Graphics driver "Open driver download page ›"** (NVIDIA / AMD / Intel DSA) (Core\DeviceUpdates.ps1:76-83, 621):
      find and install the newest driver from the maker ourselves. - done: the button is "Look for a driver in Windows Update" -
      Windows Update's own driver search in the background (90 s limit), matched to the card by its hardware IDs; found = the line
      becomes the driver update and installs the usual Windows Update way; not found = "Windows has no newer driver for this
      device." The makers' download links are gone (Find-YumDeviceDriverUpdate, Tests\UpdatesTest.ps1 4b).
- [x] (5.28.9, CEO 2026-12-13) **Battery charge limit advice names MyASUS / Lenovo Vantage / Dell Power Manager** (Core\HealthCheck.ps1:154-156):
      set the limit ourselves where the laptop's firmware allows it. - done: Windows has no charge-limit setting that works on every
      laptop, so the advice is gone; the battery line says only what YUMRAM sees (wear, charge gauge) and names no other program
      (Get-YumBatteryHealthItem, Tests\BatteryAdviceTest.ps1). CEO follow-up: the calibration advice says a charge limit stopping at
      about 80% has to be off for it (no app names); when Windows' own battery reading shows plugged in, not charging and below about
      95%, it adds one line that a charge limit is on (Get-YumBatteryChargeState).
- [ ] (5.28.9, CEO 2026-12-13) **Graphics link read with nvidia-smi** (Core\Benchmark.ps1:66-73, NVIDIA only): read the PCIe link speed/width
      from Windows' device properties for every graphics card.
- [x] (done in 5.28.8, CEO 2026-12-13: remove, or a clear opt-in) **"Ask Google AI ›" / "Look it up online"** (Uninstaller, Intelligence) and the Wikipedia / Pollinations lookups. - Google AI Mode removed; one switch "Look up unknown ones online" (Bing, Pollinations.ai, Wikipedia), off by default, switched off once for everyone (setup used to tick it), its tooltip names what goes where; Search the web = a plain Bing search on a click.
- [x] (done in 5.28.8) Startup tooltips "like CCleaner's Context Menu tool", "like Sysinternals Autoruns" (UI\Xaml\Startup.xaml:23-24) - now say what the buttons do, no other program named.
- Stays (no way around it): BIOS files come from the PC maker; the free VPN's servers (Cloudflare WARP) and the
  WireGuardNT driver it loads; block lists and DNS services are data, not programs.

### From the user (2026-12-06)

- [ ] **VPN countries without an account**: Bitmask/Riseup and VPN Gate are free with no account but use OpenVPN, which YUMRAM's engine doesn't run yet - research adding OpenVPN (licence, driver, signed binaries). Free WireGuard configs with no account don't exist (Proton needs an account; Windscribe's no-account API is paid).
- [x] **Page audit leftovers (2026-12-06)**: Settings keeps the expert-only numbers in its own Advanced section (redesign); per-page empty-list wording done in 5.28.4 (13 lists, UI\Shell.ps1).
- [x] (5.28.8: 168b13c - the window logs how late it was every 5 minutes when it lagged; numbers come from real use, a fix follows only where they show lag) **Other pages that still lag**: measure the window's own timer work during long jobs (the job timers redraw
      every 250-400 ms).

### Bug and ease-of-use sweep (2026-12-10, whole program, 5.28.4)

Code review of every page (nothing was run). (V) = checked by hand, with a PowerShell 5.1 repro where it says so.

- [x] (5.28.5) **Virus scan false alarms** (user: "it's catching a lot of stuff that aren't viruses" - 102 finds on a clean PC,
      none real): rar_with_js, UPX, suspicious_packer_section, Bolonyokte and memory_shylock switched off (Core\Rules\yumram-false-alarms.txt);
      a pattern-rule find on a validly signed program, or in a YUMRAM copy's own scripts/zips, is not counted (listed in the report
      with why; known-malware fingerprints always count). Re-check of the 23 flagged files: 1 left (a heuristic on the HidHide updater).
- [x] (5.28.5) **VirusTotal second opinion** (user: "add VirusTotal too"): opt-in with the user's own free key (encrypted, DPAPI),
      SHA-256 only, never uploads. Scan finds get "Check with VirusTotal"; with a key, up to 8 finds are checked after each scan
      and the ones every engine calls clean drop off the list. Privacy inventory updated (Core\VirusTotal.ps1). Not yet tried
      against the real VirusTotal API (no key on the build PC).

**Fix first: can destroy data, hang, or break security**

- [x] (V, fixed for 5.28.5) **Shredder follows a linked folder**: picking a junction (e.g. a game moved to another drive) shreds the real
      folder behind it. Get-YumShredRefusal/Get-YumShredFiles never check the picked folder itself for ReparsePoint
      (Core\Shredder.ps1:34-37, 102-105). Fix: a link is only unlinked, never walked.
- [x] (V, fixed for 5.28.5) **Scanner hangs forever on a crafted .tar**: entry size 37777777000 (octal) casts to -512, pos never moves
      (Core\ScanEngine.cs:2002). The guard core stays stuck and later files go unscanned. Fix: long math, stop when pos does not move forward.
- [x] (V, fixed for 5.28.5) **Leftovers window crashes when a group is empty**: `@(empty | Measure-Object -Property SizeMB -Sum).Sum`
      throws under strict mode (repro in PS 5.1). UI\DiskCleanupPage.ps1:392, 420, 444; UI\UninstallerPage.ps1:399-400;
      UI\StartupPage.ps1:44. Fix: sum with a plain loop; add an empty-group test to LeftoverCleanupTest.
- [x] (fixed for 5.28.5) **Leftovers "Safe to remove" uses Ticked instead of Auto**: registry settings keys and ProgramData folders land
      in the Safe group and skip the "may hold your files" question (UI\UninstallerPage.ps1:380, UI\DiskCleanupPage.ps1:403).
- [x] (V, fixed for 5.28.5) **Damaged config.json is overwritten with defaults**: load failure only logs, then Save-YumConfig writes
      defaults over it (Core\Config.ps1:338-342, 397); a non-number in MinimumAvailableGB throws uncaught at :393 and
      YUMRAM silently does not start. Fix: keep config.corrupt-<date>.json, toast "Settings were reset", validate numbers.
- [x] (V, fixed for 5.28.5) **Update work folder in Temp has a guessable name** and is cleared with Remove-Item -Recurse -Force while
      elevated: a junction planted there gets its target emptied (Core\Updates.ps1:333-335). Fix: random name under
      Runtime\Temp, refuse links, delete with [IO.Directory]::Delete.
- [x] (fixed for 5.28.5) **VPN says "You're protected" when the tunnel is dead** (after sleep or a WARP outage, kill switch blocks the
      internet): hero and Simple view never look at Get-YumTunnelLiveness (UI\SecurityPage.ps1:78-82, 152-156).
      Fix: "VPN not working - Reconnect / Turn off".
- [x] (fixed for 5.28.5) **Opening YUMRAM while it's in the tray**: elevation runs before the single-instance check, so the window never
      comes back (no-prompt mode) or the UAC prompt appears every click (UI\MainWindow.ps1:937-945). Saying No to UAC
      shows "Startup Error" with raw .NET text and quits (:53-67). Fix: signal the running copy first; on No, run without admin.
- [x] (fixed for 5.28.5) **Updater loops forever from a OneDrive folder**: the launcher refuses reparse-point paths, the failure count
      is in memory only, so it re-downloads and restarts every ~15 min (Launcher\YumramLauncher.cs:48-55, 185).
- [x] (fixed for 5.28.5) **Rollback/apply/uninstall from the repo**: `--rollback`, `--apply-update` and Setup /D= have no .git check,
      Uninstall misses a worktree's .git file (Launcher\YumramLauncher.cs:155-165, 244-260, 362; YumramSetup.cs:96-121).

**Bugs**

- [x] (V, fixed for 5.28.5) **Game CPU profiles not restored after a crash** with 2+ game processes: `@(... | ConvertFrom-Json)` wraps
      the array as one item in PS 5.1 (repro: count=1) (Core\GameCpuProfiles.ps1:497). Same bug garbles the
      last-game history (Core\Games.ps1:255-265). Fix: assign first, as CpuBalance.ps1:337 does.
- [x] (V, fixed for 5.28.5) **"Research this item again" greys out for good** after one use; only RunResearch is re-enabled
      (UI\Dialogs.ps1:1849 vs 2661).
- [x] (fixed for 5.28.5) **"Recycle Bin" can be a silent permanent delete** for items bigger than the bin (OnlyErrorDialogs)
      (Core\Uninstaller.ps1:1111-1113, Core\DiskCleanup.ps1:458).
- [x] (fixed for 5.28.5) **Free-space wipe allowed on unknown drive types and USB sticks**: only Kind 'SSD' is refused
      (Core\Shredder.ps1:173-175). Allow HDD only.
- [x] (fixed for 5.28.5) **DNS undo record deleted** when a later DNS change fails or is cancelled (UI\SecurityPage.ps1:611, Core\Dns.ps1:82-88).
- [x] (done in 5.28.8, group 1: 3e4a8a1, c9825e4, 83deb70) **Ransom guard resumes a paused suspect after 120 s** even when nobody answered (Core\RansomGuard.cs:55, 398-435).
- [x] (fixed for 5.28.5) **Window freezes**: VPN connect/disconnect (15-30 s, SecurityPage.ps1:543-569), "Install and restart"
      (MainWindow.ps1:574-583), every Settings Apply re-registers the elevation task and saves config ~40 times
      (Dialogs.ps1:1011-1032), Restart Explorer (ContextMenu.ps1:196-201).
- [x] (fixed for 5.28.5) **winget update can hang forever** (Start-Process -Wait waits for the app the installer relaunches; no timeout,
      no Stop) (Core\DeviceUpdates.ps1:234).
- [x] (fixed for 5.28.5) **Store app removal failure never explained** - 10 min of "waiting..." then "cancelled" (UI\UninstallerPage.ps1:262-285).
- [x] (fixed for 5.28.5) **Programs on an unplugged drive flagged as broken entries** and Health suggests removing them
      (Core\Uninstaller.ps1:236). Use Test-YumLocalFileMissing.
- [x] (done in 5.28.8, group 4) **Read failures shown as "nothing found"**: right-click menu (ContextMenuDialog.ps1:54-58) and Leftovers (DiskCleanupPage.ps1:442-446).
- [x] (done in 5.28.8, group 4: action messages stay 8 s) **Footer messages vanish in 0.25 s** - the monitor tick overwrites them ("Free RAM failed", "Update not installed") (MainWindow.ps1:440).
- [x] (done in 5.28.8, group 4; CPU balance fields too) **Memory goal breaks on comma-decimal Windows** ("4,5") (MainWindow.ps1:740). Settings already handles it (Dialogs.ps1:1007).
- [x] (done in 5.28.8, group 1) **"Always share my results" saved even on Not now** (UI\CommunityDialog.ps1:66-67).
- [x] (done in 5.28.8, group 1) **Setup's privacy choices lost** if the first run is a CLI call (Cli.ps1 stubs Save-YumConfig, install-choices.json is still deleted) (Core\Config.ps1:312-324).
- [x] (done in 5.28.8, group 4) **Game Launch window drops unsaved changes** on close when the entry has a problem; Remove has no confirm (GameLaunchDialog.ps1:34-39, 61-62).
- [x] (done in 5.28.8, group 4: Defender rows/actions gone, Undo of an earlier boost kept; ClamAv.ps1 stays loaded - it now holds YUMRAM's own threat database and quarantine) **Security leftovers from the old engines**: Defender rows/boost/PUA/exclusions still shown and Defender.ps1 +
      ClamAv.ps1 still loaded by every security job (SecurityPage.ps1:14, 407, 427-454, 996-1022; Security.ps1:89-109).
- **Smaller** (9, CEO group 6):
  - [x] (done in 5.28.8, group 6) CPU card reads Restrained.Values without a lock (MainWindow.ps1:698) - also the CPU care summary and Free RAM; Get-YumCpuBalanceHeld
  - [x] (done in 5.28.8, group 6) Guard watchdog Ps.Stop() can block (Guard.ps1:386) - BeginStop, set aside, freed once stopped
  - [x] (done in 5.28.8, group 6) One access-denied folder skips the whole subtree (ScanEngine.cs:2133) - files and sub-folders listed on their own; a part-way failure keeps what was found
  - [x] (done in 5.28.8, group 6) Kill switch only for /0 routes (VpnTunnel.cs:468-470) - full = AllowedIPs cover every address (0.0.0.0/1 + 128.0.0.0/1 too); WireGuard's own app keeps its exact-/0 rule
  - [x] (done in 5.28.8, group 1: d9028ba, 6c077e6, a976a25) Unsigned threat database accepted until a signed one was seen; CI signer
        published unsigned if the key was missing (ClamAv.ps1:116-118, Sign-ThreatDb.ps1:16)
  - [x] (done in 5.28.8, group 1: ccfc91d) Sign-UpdateManifest signed whatever GitHub serves without comparing to a local build
  - [x] (done in 5.28.8, group 1: a89da5d) Old-repo update fallback on any error (now only on "not found") and file: URLs accepted
        (now https only; file: only for a feed set on this PC) (Updates.ps1:53-61, 170-191)
  - [x] (done in 5.28.8, group 6) GamePower drops the record if restoring the plan fails (GamePower.ps1:153-162) - keeps it, retries each minute up to 10 times
  - [x] (done in 5.28.8, group 6: deleted) Four dialogs in Dialogs.ps1:135-416, 1185-1426 are never opened (delete or wire up)

**Ease of use (owner rule: every warning has an obvious fix button, plain words)**

- [ ] (5.28.9; in 5.28.8 Free RAM without administrator says what was skipped and has Restart as administrator, f9e41ba) **Warnings with no fix button**: Antivirus "Bad" only links to other products and doesn't count YUMRAM Guard
      (Security.ps1:31-42, 79-80); ransomware guard off, bad browser extension, open Wi-Fi (Security.ps1:111, 373,
      Vpn.ps1:218); [restart pending and drive failing already have buttons on Health: HealthPage.ps1:86-93]; "Not administrator: steps skipped" and
      Deep without admin (Dialogs.ps1:2757, MemoryReclaim.ps1:637); "Start without asking" not elevated (Dialogs.ps1:1017-1021).
- [ ] (5.28.9, CEO release cut 2026-12-13) **Raw errors and jargon shown to users**: VPN error codes (WireGuard.ps1:157, 230, VpnTunnel.cs:459-471),
      update failures with hashes (Updates.ps1:202, 342-343), NTSTATUS/SetProcessWorkingSetSizeEx in reclaim rows
      (MemoryReclaim.ps1:324, 525), research stack traces and "Complete: True" (Dialogs.ps1:1787, 2216, 2235), "PID",
      "WS reduced | Shortfall", "candidates/passes", "check YUMRAM.log" with no button (9 places in Dialogs.ps1).
- [ ] **Main actions styled as faint ghost buttons**: power plan restore, graphics-chip fix, Play a game, Run a
      health check (MainWindow.xaml:209, 472-476), Check my connection, Update threat database (Vpn.xaml:42,
      Security.xaml:82), Add a game / New profile / Save (GameLaunches.xaml:23, 70, GameCpuProfiles.xaml:25).
- [x] (done in 5.28.8, group 4: Get-YumCleanupUndoText) **Disk cleanup promises are wrong for some categories**: "Nothing to undo / your files are never here" also on
      Windows.old, FOUND.000, C:\AMD, C:\NVIDIA (DiskCleanupPage.ps1:182, 219).
- [x] (fixed for 5.28.5) **Restart File Explorer without asking** (closes all folder windows, aborts copies) (ContextMenuDialog.ps1:93-94).
- [x] (5.28.8, 67f9c61: "Not looked up yet" everywhere, no "Intelligence" on screen) **Intelligence uses two names for the same thing** (cards "Not checked yet" vs list "Review Queue") (Intelligence.xaml:81, 196).
- [ ] (5.28.9, CEO release cut 2026-12-13) **Warnings lost when the tray icon is off** (Tray.ps1:216); "Share" needs a GitHub account (Community.ps1:87-94).

**Accessibility**

- [x] **White on accent fails contrast** (done in 5.28.8, #5: OnAccent text at 4.5:1 or more in all 17 themes, hover and pressed included) in every theme (Dark 4.23:1, Classic 3.96, hover 2.97, Bubblegum 3.39,
      Midnight 3.68; need 4.5) (Theme.xaml:132-144). Add an on-accent text colour checked to 4.5:1.
- [x] (5.28.8, group 7: 900x560 minimum, WindowFitTest; what is still cut off is in PageLayoutTest's 5.28.9 list) **Window does not fit at 150% on 1080p or 125% on 768p**: MinWidth 1060 / MinHeight 720 and no Overview
      scroll (MainWindow.xaml:12, Shell.ps1:405-406). Lower to ~900x560, add a ScrollViewer.
- [x] (5.28.8, group 7: MinimumTextSizeTest) **Text under 12px** (ring captions 10px, graph axis 9.5px, badges 11px, mini bar 11.5px) (MainWindow.xaml:272-349, MiniBar.ps1:30-42).
- [ ] (5.28.9, CEO release cut 2026-12-13) **Keyboard/screen reader**: Intelligence summary cards and the sidebar "still working" panel are mouse-only;
      VPN power button and mini bar "-" have no AutomationProperties.Name; list-row checkboxes unnamed
      (DiskCleanup.xaml:79, Leftovers.xaml:41-43, Updates.xaml:62); Security cards and CheckBox template have no
      focus ring (Security.xaml:22, Theme.xaml:243-264); organize menu right-click only; Escape doesn't close
      InfoDialog/Community; footer status lines cut off (NoWrap).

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

- [x] Scan memory: 5.28.7 (#35) fixed the 3-6 GB leak (left after a scan: 3,521 MB -> 70 MB) and brought the peak under 1 GB
  (1,360 MB -> 610 MB on the 30 biggest program files) by handing freed memory back during the scan. Reading big files in
  pieces was tried and dropped: no lower peak, 46% slower, and patterns with an open length could match differently
  (Docs\SCAN-BENCHMARK.md).
- [ ] **A test for everything (user 2026-12-12: "there should be a test for everything ... runs efficiently, looks as
  expected, user friendly") - 5.28.8**: measured 2026-12-12: 563 of 1,392 functions (40%) are never named by any test,
  most in the windows (Dialogs 33, MainWindow 24, DiagnosticsPage 22, DiskCleanupPage 22, SecurityPage 18, Shell 16,
  UninstallerPage 15) and Diagnostics 18, Uninstaller 18, Updates 14, Research 14. Plan: (1) a CoverageTest that fails
  when a new function has no test (with a short allow-list for thin wrappers), (2) per page: every button does what it
  says, every message is plain words (no codes, no file names unless asked), every list has its empty text, (3) a time
  limit on every user-facing action, (4) real-data checks like the Steam library one (D:/E: libraries not plugged in).
- [x] (done in 5.28.8 under #56: 6a85ed3, fb123d2, 20a203c) **Update all: what the real run on 5.28.7 showed (QA 2026-12-12, #43 passed: 3 of 7 updated) - 5.28.8**:
  (1) Deno and FFmpeg-for-yt-dlp fail every time with 0x8A15007D (winget: not allowed from an administrator context for
  packages installed for one user). The no-prompt copy always runs as administrator, so run winget for user-scope packages
  un-elevated as the signed-in user, or leave them out there with a plain note - never offer something that cannot work.
  (2) Map known winget codes to plain words plus what to do (no bare "winget reported 0x8A15007D").
  (3) OpenOffice 0x8A150006 / 1603 says "usually it needs administrator rights" while YUMRAM already is: as administrator,
  say "close OpenOffice and try again". (4) Windows Desktop Runtime 10.0.15 (x86) stays "NotChanged" after 10.0.16
  installs side by side - check, so it is not offered forever.
- [x] **5.28.8 release notes must name #57** (Steam games in Play with YUMRAM: found by program or Steam shortcut, 99344b0; a Unity game's own program wins over online-service starters, 296b383). QA-verified 2026-12-12.
- [ ] **5.28.8 release notes: one line for the themes** (owner via CEO, 2026-12-12: "we only need thebubblg gum dark and
  light ... i dont ant duplicates"; Design's Docs/Design/THEMES-2026-12.md, CEO-approved; done in code): "Fewer, clearer
  themes: look-alike themes are merged (Pink and Rose into Bubblegum; Lavender into Classic purple; Classic light and
  Paper white into Light), and Ocean and Crimson have new accent colours so every theme looks different. A removed
  theme you picked switches to its closest match." Goes into the 5.28.8 CHANGELOG section and release notes at the freeze.
- [ ] **5.28.8 release notes: sharing** (CEO, 2026-12-13; done in code, ba35863): "Sharing game results is now simply on
  or off: if you turn it on, results are sent automatically after each game (at most 5 times a day). Nothing is sent
  unless you say yes." Directly under it, for people who had "always share" on in 5.28.7: "If you already share your
  game results, they're now sent after each game (up to 5 times a day) instead of once a day. You can turn sharing off
  any time in Settings › Privacy and data."
- [ ] **5.28.8 release notes: lines approved by the CEO on 2026-12-13** (QA claim-checks each at the freeze; all done in code):
  - "Game detection: Battle.net, HoYoPlay, Ubisoft and Rockstar games are now recognised." (6704474, 7ebcd91, 4a19987)
  - "Accessibility: clearer outlines on switches, boxes and buttons in every theme, and YUMRAM respects Windows'
    'Animation effects' setting." (73672ef, edd4f8c, b27c691)
  - "Virus scan: catches more ways of starting PowerShell hidden (GitHub #58)." (629db2a, b6b9b28, f69dd84)
  - "Virus scan: files inside zip archives are now checked in full, even when the archive misreports their size;
    anything not fully checked is checked again next scan." (f69dd84)
  - "Updates: Update all now also updates the 32-bit copy of Microsoft's .NET runtimes, which could be left behind
    (GitHub #56)." (20a203c; #56 stays open until QA's live retest: 32-bit 10.0.15 put back, real Update all, ends on 10.0.16)
  - "Free VPN: if it stopped connecting after an earlier update, YUMRAM now notices and repairs it by itself."
    (CEO 2026-12-13; VPN key fix commit - a 5.28.6 malware-blocking swap that failed left a config whose key Cloudflare had deleted)
- [x] **5.28.8 #5 (OnAccent) - also Follow Windows' accent** (done 2026-12-12): button text 4.5:1 at rest, hover and
  pressed in all 17 themes; a Windows accent too close to the window is shaded (the owner's orange FF8C00 on light
  Windows becomes B16100: 4.18:1 on the window, white text 4.59:1); status colours 4.5:1; System exception dropped.
- [x] (done on pr/game-results, #78, 2026-12-14: daily cron -> month:<yyyy-mm> running totals -> summary:public at GET /summary + summary:overview counts; the builder reads /summary; YUMRAM itself still reads the GitHub file - reading /summary would be a new network call, not done) **5.28.9 - the results server combines shared results itself** (owner via CEO, 2026-12-12: "Yes, automatic"; start
  after the 5.28.8 freeze work): a daily Cloudflare cron in Server/community-worker.js builds Cpus/Games numbers in the
  Community/cpu-community.json shape from the sub: entries - only groups of 3+ different PCs, medians and counts only -
  into KV, served at public GET /summary; a private counts-only overview key for the CEO's Monday report (tell the CEO
  its name); Update-YumCommunityKnowledge reads /summary weekly with today's schema check and falls back to the GitHub
  file; /export and EXPORT_TOKEN leave the normal flow (keep 403 or remove - say which); stay inside Cloudflare free
  limits as entries grow (running totals instead of re-reading everything; tell the CEO the entry count of the first
  limit); tests; SHARED-DATA.md and COMMUNITY.md wording for QA's claim check; send the CEO the final file and cron
  setting to deploy on the owner's go.
- [x] **5.28.9 (#59 items 1-3) - full scan speed, QA passed, merged to main** (2026-12-13):
  item 1 clean-file memory survives the daily threat-database update (wt-scancache db0a14b; QA: Tools\Compare-ScanCacheDelta.ps1);
  items 2-3 faster first pass and common-text checks, 2.2x per worker on the 4,000-file sample, same finds on 20,000 files
  (wt-scanspeed e7149cf, c95bf69; QA overnight Compare-ScanEngines on 770,409 files: identical, new engine 57% of the old time). Release-note lines:
  - "Virus scan: a full scan after the daily threat-database update no longer checks every file again - only against the new rules."
  - "Virus scan: a faster scan engine. In our whole-PC test it needed about 40% less time to check the same files, and found the same things." (final wording, QA + CEO 2026-12-13; no whole-scan time until QA's timed Full scan)
- [x] **After 5.28.9 - a real "setup window -> Finish -> YUMRAM opens" check on GitHub** (CEO, 2026-12-14; not tonight).
  Done 2026-12-14: .github/workflows/setup-window-first-start.yml with QA's Tests/Ci scripts (also runs on PRs that
  touch the launcher, App, Core or the build).
  5.28.8 shipped a setup-window install that never opened (fixed in 5.28.9, PR #88), and QA can't truly test that path
  on the owner's PC: a second YUMRAM only signals the running one to show its window. Add a manual (workflow_dispatch)
  GitHub Actions workflow on a Windows runner; QA writes and checks the steps:
  - run the real setup window by UI automation and press Finish with "Start YUMRAM" ticked;
  - check that the main window appears, and that yumram.log has "Startup phase: loading main UI" and no STARTUP ERROR;
  - repeat for the repair path: a 5.28.8 window install, then the new setup over it.
  From the next release it is a required check before tagging (add it to the release steps).
- [ ] **5.30.0 - VPN block across Fast Startup and hibernate, on a real PC** (owner via CEO, 2026-12-13; QA's P3/P4): moved
  out of 5.28.9, and hibernation stays off on the test PC until then. 5.28.9 ships with QA's simulated check of
  NewBootAfterResume (VpnTunnel.cs: BootType 0 or 1 with a boot event, or a new BootId = a new start, the block is lifted;
  the same BootId with no boot event, or with boot type 2 (resume from hibernate) = keep the block; VpnEngineTest checks the same inputs).
- [ ] **5.30.0 (#59) - the 1-hour full scan: scan memory (pr/scan-memory, local) and QA's timed run8** (owner, 2026-12-13:
  5.28.9 ships without the 1-hour goal; this work ships in 5.30.0, and #59 stays open until then). First idea (QA run4, 2026-12-12): CollectAfterBytes
  128 MB did 4x the full collections of 384 MB (731 vs 180 by the Steam folder, about 2,000 s in), each pausing all
  workers 1-2 s with the threat database loaded - 18% fewer files at that point for about 50 MB less peak. 5.28.8 is
  back at 384 MB. Try instead: a full collection only when GC.GetTotalMemory above the start passes a ceiling (e.g.
  600-700 MB), with the bytes-read spacing as a floor; reuse read buffers (ArrayPool - only SegAt and Entropy read
  buf.Length). Bench on Program Files (x86)\Steam with the chunk-alternating A/B, not only the 15k sample (the big
  files are what trigger collections).
- [ ] **5.28.9 - layout findings left at the 5.28.8 cut** (CEO 2026-12-13; the list is in Tests\PageLayoutTest.ps1, $known5289, 32 entries; the test fails when one is fixed so the list shrinks): the compact sidebar's icons are clipped (13 of 20 px) below 1100 px; What's on my PC's counter labels, search hint and sideways-scrolling list; Overview's "-- GHz" / "-- GB" / "Graphics (GPU)" at 900 px (the test does not apply the 2x2 card layout - check that first); Startup inventory and Game CPU profiles open bigger than a 1366x768 or 150% screen, and Startup inventory's columns and search hint; Duplicates' columns at 900x460; Updates' "Updates waiting" title; the Stability test's three choice buttons (460 vs 446 px).
- [ ] **5.28.9 - VpnTunnelNamesTest covers only 9 of 33 pages** (QA, 2026-12-12): its "every control a page looks up is
  in its XAML" check only sees `foreach($n in '...'){ $ui[$n]=$window.FindName($n)` within 6 lines of the XAML load.
  Missed: Settings, About, DiskCleanup (no space after "{"), Startup, WindowsBloat, Diagnostics, Intelligence,
  MemoryReclaim, GameCpuProfiles, GameLaunches, ProgramInfo, the Dialogs.ps1 dialogs, MainWindow, and 93 single
  FindName('X') calls in 8 files. Match both forms loosely so every page is covered and the test keeps its promise.
- [ ] **5.28.9 - VPN: say "No answer" sooner, also in the tray** (done on branch wt-vpn60, waiting for QA: 3 minutes with bytes out and none back; tray message, tray "Reconnect the VPN" and "Turn the VPN off (internet without VPN)", page buttons Reconnect and Turn VPN off; CEO ruling: with the kill switch on, a protected session is never turned off by itself - Reconnect works in place on engine 5.28.9.1 (#61, wt-vpn61); only a fresh Connect that never gets an answer gives the internet back. Release note: "VPN: when the server stops answering, YUMRAM says so within about 3 minutes, also in the tray, with Reconnect and Turn VPN off. With the kill switch on, nothing goes around the VPN until you choose.") (#60; QA probe61, 2026-12-13): once the server has answered, the engine
  never gives up (VpnTunnel.cs Run loop: no port retry, no re-resolve); the status stays Connected and the page only warns
  after 5 minutes without a handshake. Warn after ~3 minutes (WireGuard re-handshakes every 2 minutes while traffic flows) or
  when bytes received stop while bytes sent grow; the same text in the tray with a Reconnect button. QA drafts the issue.
- [ ] **5.28.9 - VPN kill switch survives an engine crash** (#61; CEO security hardening, 2026-12-13): the filters are in a dynamic
  WFP session, so a crashed or killed YumTunnel.exe takes the kill switch with it. Persistent filters removed on Disconnect,
  plus service recovery; never a leak window between crash and restart.
  Done on branch wt-vpn61 (engine 5.28.9.1, not pushed): persistent per-tunnel filters, crash restarts, BootId session marker, Blocked state, reconnect control 128, --block/--unblock/--boot-cleanup, YumTunnelUnblock; waiting for QA's elevated live test.
  probe65 (2026-12-13) failed safe at the update step: the start-up safety task was "\YUMRAM\VPN boot cleanup <name>", but YUMRAM's
  no-prompt start is the task \YUMRAM, so Windows cannot make a \YUMRAM\ folder ("The system cannot find the path specified").
  Fix (pr/vpn-boot-task-name, engine 5.28.9.2): top-level "\YUMRAM VPN boot cleanup <name>" in VpnAdmin.ps1, VpnTunnel.cs and the
  uninstaller (which also removes the old name); waiting for QA's re-pin and a new probe65.
- [ ] **5.29.x - VPN: repair the free VPN without leaving the block** (CEO, 2026-12-13; 5.28.9 ships option C: "turn the VPN off, then Connect repairs it"): the Cloudflare registration (POST /reg, and the "forget" call after a No at the prompt) is made by the engine itself (YumTunnel.exe, already allowed by its app id), asked through the control channel the user already has. Permit scoped to that program + TCP 443 + the resolved addresses of api.cloudflareclient.com, only while the request runs. Never a rule for other programs (Cloudflare anycast: any site behind it would be reachable). QA: a normal program on the physical adapter still cannot reach api.cloudflareclient.com or any Cloudflare site during a repair; a No changes nothing.
- [ ] **5.28.9 - release-note line for the kill switch (#61)** (CEO, 2026-12-13; QA claim-checks it against engine 5.28.9.1): "the kill switch lets only YUMRAM's tunnel service through; on a few PCs where Windows doesn't link the VPN's packets to it, other programs can still send UDP to, and receive UDP from, the VPN server's own address and port."
- [ ] **5.28.9 - release-note line for the lookup wording** (CEO, 2026-12-13; pr/no-ai-wording): "clearer wording for program lookups". No text a person sees calls YUMRAM's own program lookup "AI" (README, Look it up, Settings, What's on my PC); Tests\LookupWordingTest.ps1 keeps it so.
- [ ] **5.28.9 - "Update VPN and reconnect" + YumTunnelUnblock** (CEO, approved 2026-12-13): on engines before 5.28.9.1 the "No answer" button updates the engine in one prompt (check file, install YumTunnelUnblock, --block persistent filters, same-boot marker, stop old, swap and start). YumTunnelUnblock (LocalSystem, demand, ignores arguments, user RP WP LC RC) removes only YUMRAM's filters of tunnels that are not running; only an explicit user action starts it (Turn VPN off, Disconnect, removing a tunnel), never YUMRAM by itself. Nothing installs 5.28.9.1 on the owner's PC before QA's A test.
- [ ] **5.28.9 - QA tool Block-VpnServer.ps1: bytes-after-block baseline** (QA, 2026-12-13): take the baseline after a status
  write (wait 3.5 s) or from the driver (Move-VpnPeer -Show), not right away. QA-only tool, outside the repo.
- [x] (done in 5.28.8, group 6: What's using this drive window - UI\DiskUsageDialog.ps1; Health, Overview and drive lines share Get-YumDiskFullness, under 10% almost full / under 15% getting full) **a full drive other than C: needs its own button** (QA, 2026-12-12): "Open Disk cleanup" barely helps on
  a full D: (the junk is on C:; only D:'s Recycle Bin is freed). Give that health line a button that opens D: itself, or
  better (do it ourselves) bring back an in-app biggest-folders view - Get-YumDiskUsage exists but has no page. Also
  line up the thresholds: the dashboard says "almost full" under 10% free, the health check warns under 15%.
  (Rounding was fixed in 5.28.8: percent free rounds down.)
- [x] (done in 5.28.8, group 6) **unknown saved theme name** (QA, 2026-12-12; not new): a saved name YUMRAM never had (e.g. 'Nonsense')
  still draws Classic's dark colours and no card is ticked in Settings. Map it to System (Follow Windows) in
  Resolve-YumThemeName and rewrite the config, like the merged names.
- [ ] **5.30.0 - Game smoothness** (CEO 2026-12-14, design only, no code yet): average FPS, 1% lows and stutter count
  per game (frame times via ETW, PresentMon-style, no injection). Needs a safe way to open the trace (admin service or
  Performance Log Users) and a security review.
- [x] (done on pr/game-results, #78, 2026-12-14; Game Stats reads KV with a read-only token, Tools\CommunityKv.ps1) **5.28.9 - results server: remove /export** (CEO 2026-12-13): under the "Yes, automatic" plan nobody downloads
  individual results, so take the /export route (and exportAllowed) out of Server/community-worker.js; the CEO deletes
  the EXPORT_TOKEN secret when that deploys. Tools/Build-CommunityKnowledge.ps1 reads an export today - decide with
  the CEO what builds Community/cpu-community.json instead - DECIDED (owner's "Yes, automatic" plan, BMJ-Software
  SCHEDULE.md line 41 and OPERATIONS.md results-server section): a daily Worker cron publishes only groups of 3+ PCs
  (medians, counts) at a public read-only /summary, plus a private counts-only overview key for the Monday report;
  the builder reads /summary. Update Docs/COMMUNITY.md and SHARED-DATA.md. Deploy + rollback steps to the CEO as for 61529aa.
- [x] (done in 5.28.8, group 6: 61529aa, live on yumram-results as version 9d1f291e on 2026-12-13; rollback 62eb1801) **results server hardening** (QA claim check of Docs/SHARED-DATA.md, 2026-12-12; not urgent): the server
  does not check a benchmark result's Game against Light/Medium/Heavy (any 20 characters pass; the app only sends the
  class); a published CPU entry takes Laptop/Hybrid/CacheGroups from the first PC in its group - use a majority vote so
  it is never one person's value. Deploy the worker only with the CEO (Docs/COMMUNITY.md), and update SHARED-DATA.md.
- [x] **5.28.8 (done, moved up by the CEO) - GitHub #58: hidden PowerShell start, more forms** (QA 2026-12-12, samples in QA's encps.ps1; the details stay
  here, not on GitHub). Missed today (and in 5.28.7): an .hta that runs PowerShell hidden with an encoded command but no
  -nop; "/" as the option dash; an en/em dash as the dash; carets in .bat/.cmd ("p^owershell -e^nc"). Plan: B64Run plus
  Hidden on one line is enough; [-/–—―] as the dash in B64Run and Hidden; strip ^ from .bat/.cmd lines first.
  "-ec <b64>" alone (not hidden) stays unflagged - installers use it. Keep N01-N06 clean (QA's normal samples).
- [ ] **5.28.9 or later (CEO 2026-12-12, approved; reader idea on the false-alarms article, no public date promised)** -
  order: the regression set FIRST (target 5.28.9, Dec 24), then the drivers (5.28.9 or 5.29.0, after Design #1 and #2).
  Record the LOLDrivers licence result here before importing anything; if unclear, ship with Microsoft's list only.
  QA confirms "no privacy page change" when it checks that release. CHANGELOG + release notes of the release that ships
  - **Signed but vulnerable drivers** (idea from `@userxnom` (dev.to)). Today Select-YumCountedScanFinds drops a rule match on a validly signed file to
    "Not counted" (report only). A signature says who made a file, not that it is safe. For .sys drivers: check the file's
    hash against (a) Microsoft's vulnerable-driver blocklist - Windows already keeps it on every PC at
    C:\Windows\System32\CodeIntegrity\driversipolicy.p7b (signed policy, needs parsing) and Microsoft publishes the XML -
    and/or (b) the open LOLDrivers list (check the licence before bundling). Import both at build time in
    Tools/Build-ThreatDb.ps1 into the signed threat database, so user PCs make no new network call. A match shows on
    Security as "Worth a look" (not counted, not red) with Show in folder / It's fine, hide it. Size: about 2-3 days
    (1 import + DB field, 0.5 scan + Security row, 0.5-1 tests incl. a signed-driver case and the privacy-page check).
  - **Permanent false-alarm regression set** (idea from `@userxnom` (dev.to)). On every rules update (where the daily clean-Windows set is already
    scanned), also scan a fixed set that looks like the old false alarms: public copies or synthetic equivalents,
    nothing from the owner's PC (QA's 2026-12-11 export stays local; it only shows the kinds: signed updaters like
    Overwolf's and HidHide's, and YUMRAM's own scripts and old release zips). The rules update fails if any is counted
    as a threat. QA helps build it. Size: about 1-2 days.
- [ ] **Design picks (CEO 2026-12-12, from Docs/Design/REVIEW-2026-12.md)** - after #35, #56 and the tests, which stay first:
  - 5.28.8: #5 readable button text in every theme (+ a theme contrast test); #3 "Restart as administrator" bar on Security,
    Startup, Windows bloat and Reclaim center (reuse Disk cleanup's bar); #4 Simple view emphasis (filled button only on
    "Fix this", outlined on "Worth a look", none on "Good") - the first to drop if 5.28.8 is too full (tell the CEO);
    #6 small-laptop window size only if there is room before Wednesday's freeze.
  - 5.28.9: #1 Health check buttons that do the fix (a confirm step before anything that deletes or installs) and
    #2 "Let's check your PC" banner on Overview (read-only until [Fix them]), after #56 is retested.
- [ ] **5.28.9 (CEO 2026-12-13): zips with a cut-off table of contents, read the way Windows' tar.exe does** (QA, Z6): a
  zip whose central directory is cut off opens in neither Explorer nor .NET (YUMRAM: "partly checked", never clean - true),
  but `tar -xf` still extracts its entries from the local headers. When ZipArchive cannot read the directory, walk the
  local headers (50 4B 03 04, name, method 0/8, sizes; data-descriptor flag = deflate until the stream ends / next
  header), check each entry as usual, and keep the file "partly checked". No guessing: exactly what tar would extract.
  QA's sample (kept outside the repo): Desktop\Projects\YUMRAM-scan35\zip-samples\Z6-broken-toc-stored.zip (one stored
  run.bat, harmless); zip59.ps1 in the same folder rebuilds all 11 zip cases (-Rt <copy of YUMRAM> -Dir <scratch folder>).
  Not before #59 is done.
- [ ] **Faster full scan (user 2026-12-12: "its taking to long" - 5.28.8)**: a whole-PC scan of this PC (858,000 files, 673,000 of
  them in the user folder: WSL, Python environments, caches) ran over 2 hours and reached only 465,000 files. Measured: only
  4-6 of 16 processor threads busy, disk 3% busy, 15 workers no faster than 8, so the brake is inside the scanner. Next:
  profile where a worker waits (the single folder-walking thread, the shared progress table written for every file, .NET
  pauses from the many short-lived file buffers - reuse one read buffer per worker), skip files that cannot carry code
  only where that is safe, and show a time estimate. Then rerun the whole-PC false-alarm check of #35 to the end and go
  through its finds (215 raw finds when it was stopped; the tester's list: Wimmie / WimmieStrings on UnityPlayer.dll and
  System.Web*.dll, win_exe_njRAT on mscorlib - signed files, dropped by the signature check but checked on every scan).

### Waiting on the owner or an outside party (GitHub #9, #11 - code side done 2026-12-10)

- [ ] **Code signing** (#9): code side done (signing policy, gated SignPath steps in `release.yml`, `Tests/CodeSigningWorkflowTest.ps1`). Applied to SignPath Foundation 2026-12-10; they said no on 2026-12-11 (not well known enough yet). No application is open.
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
- [x] Every release: sign the manifest, push Signatures\, tell the business side (done each release since 5.27.8).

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
