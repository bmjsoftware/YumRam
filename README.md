<div align="center">

# YUMRAM

<b>Y</b>ume's <b>U</b>ltimate <b>M</b>achine <b>R</b>escue <b>A</b>nd <b>M</b>aintenance — named for Yume 💜

**Free all-in-one PC care for Windows: RAM kept free, the CPU kept fair, junk cleaned, security checked and a free VPN — automatically.**

[![License: GPL v3](https://img.shields.io/badge/license-GPLv3-blue)](LICENSE) [![Version](https://img.shields.io/badge/version-5.29.3-a855f7)](CHANGELOG.md)
[![Platform](https://img.shields.io/badge/Windows-10%20%7C%2011-0078d4)](#requirements)
[![Stage](https://img.shields.io/badge/stage-beta-22c55e)](#status)

[Download](https://github.com/bmjsoftware/YumRam/releases/latest) · [Website](https://bmjsoftware.github.io/yumram/) · [What's new](CHANGELOG.md) · [How it works](#how-it-works) · [FAQ](#faq) · [Discord](https://discord.gg/UU6x5PxwhV)

**Known problems in YUMRAM 5.29.0:** please read [what you can do until the next version](https://github.com/bmjsoftware/YumRam/issues/158) before you use it.

If YUMRAM helped you, a ⭐ [star on GitHub](https://github.com/bmjsoftware/YumRam) helps other people find it, and helps us get the installer code-signed.

</div>

> [!IMPORTANT]
> **Windows may say "Windows protected your PC" the first time you run the installer.**
> Windows shows this for new programs that are not code-signed, and YUMRAM isn't signed yet. If you downloaded it from
> this repository's Releases page, click **More info**, then **Run anyway**. You can check the download against
> `SHA256SUMS.txt` on the release page, and all the code is here to read.
>
> **If Microsoft Defender names a threat, that is something else: don't override it.** Keep Defender on and tell us the name it
> shows. Microsoft Defender has removed YUMRAM 5.29.2, and it has flagged 5.29.1. Microsoft's answer, which version to use and
> all details: https://github.com/bmjsoftware/YumRam/issues/124

> [!WARNING]
> **Watch out for fake "fixes".** We never ask anyone, in a comment, a reply or a message, to paste a command. The only download we ever point to is YUMRAM itself. Any command you might need is written on our own pages: this repository's files or our website, bmjsoftware.github.io/yumram. A fix for YUMRAM only comes as a new YUMRAM version: through YUMRAM's own update (About > Check for updates), from this repository's Releases page, or through Scoop if you installed it that way. If a comment tells you to paste a command or download anything else, don't follow it: it is not from us and may be harmful. Report the comment to GitHub with the "..." menu on it.

<div align="center">

<img src="Docs/Screenshots/Overview.png" alt="YUMRAM Overview: RAM and CPU rings, usage graph, one-click reclaim" width="880">

</div>

## Why YUMRAM

Most "RAM cleaners" flush everything and show a big number. YUMRAM is different:

- **It keeps a goal, not a gimmick.** You say how much RAM should stay available; YUMRAM keeps it
  there by trimming only idle, identified programs — never what you are using, never your game.
- **It measures, honestly.** Every result is the Available RAM Windows really gave back, checked again
  after 5, 15 and 30 seconds. It learns what works on *your* PC.
- **It handles the CPU too.** When a background program hogs the CPU, the app or game you are using
  gets priority and whole cores — and YUMRAM checks that it actually helped.
- **It explains things in plain words.** YUMRAM tells you what programs, startup items and settings are,
  as best it knows.

## Features

| | |
|---|---|
| **Automatic care** | Keeps Available RAM above your goal with small, paced trims; backs off when the goal is out of reach. |
| **Free RAM now / Deep reclaim** | One click or <kbd>Ctrl</kbd>+<kbd>Alt</kbd>+<kbd>R</kbd> from anywhere. Only programs that are idle right now are trimmed: CPU and disk activity are checked just before acting, in every mode. Each one gives back part of its memory (bounded), not all of it, and its identity is checked again right before the trim. Deep looks at more programs, trims more, and also empties memory lists, merges identical pages and, as administrator, empties every program's memory once, but never the cache while a game runs. Every result shows what was trimmed, what was left alone and why, and how much was still free 5, 15 and 30 s later. |
| **Play with YUMRAM** | Add a game once (its program, its shortcut, or a Steam / Epic / Battle.net link) and press *Play*, or use the desktop shortcut YUMRAM makes. YUMRAM first takes memory back from programs that are idle right now, then starts the game. It never touches the game, its launcher, voice chat, overlays or anti-cheat, and treats programs it cannot identify as protected. It does none of the global operations: no whole-cache purge, no emptying every program, no modified-list flush, no file-cache trim, no memory combining. Preparation has a time budget; if it is busy, fails or takes too long, the game starts anyway. A game started elsewhere is only noticed after it starts; YUMRAM says so and never calls that a preparation. If you ask for a desktop shortcut, it takes the place of the game's own one; the original is kept and comes back when you remove the game from the list. |
| **CPU care** | ProBalance-style priority, plus *making room* on whole cores for your app or game. Adapts to your CPU (cores, SMT, efficiency cores, cache groups), laptop or desktop, battery or plugged in. |
| **Health check** | One click checks everything YUMRAM knows - protection, threats, program and driver updates, junk, free space, startup apps, Windows bloat, broken uninstall entries, the virus scanner, a restart waiting for updates, **battery wear and drive health** - and gives one score; many lines have a button that takes you to the right page (like CCleaner's Health Check or Microsoft PC Manager, without the "registry cleaning"). |
| **Diagnostics** | Crashes, freezes, black screens and unexpected restarts, explained: YUMRAM records CPU, memory, graphics, drive and temperature readings locally while it runs, and after a restart shows what Windows recorded (bug checks, hardware errors, graphics resets, drive errors, driver changes), what it could mean - with how sure that is - and what to try. One click tells it what you saw. Nothing leaves your PC. |
| **Command line** | `App\yumram.cmd status`, `health`, `updates check`, `diagnostics export`, `reclaim quick\|deep` with `--json`, `--dry-run` and fixed exit codes for scripts and support tools. See [Docs/CLI.md](Docs/CLI.md). |
| **What's running** | Live RAM and CPU per program, sortable, explained in plain words, with your own rules (*never trim*, *never hold back*). |
| **Memory-leak alerts** | Spots a program whose memory keeps rising and tells you once — restarting it gives the memory back. |
| **Windows bloat** | Removes preinstalled apps you do not need (74 known: News, Clipchamp, Solitaire, Bing Search, Paint 3D, promoted games…) and turns off 24 kinds of Windows ads, tips, nags and background extras (Start suggestions, Bing in search, Copilot, Recall, feedback pop-ups, background game recording, Edge and Chrome running in the background…). Store, Edge, Windows Update and Defender are never removed; every setting can be undone exactly; removed apps can be installed again from the Microsoft Store, but what was saved inside an app is deleted with it (YUMRAM says so first). |
| **Disk cleanup** | **Known problem: please [read this](https://github.com/bmjsoftware/YumRam/issues/154) before you clean.** Frees space from caches and leftovers (temp files, browser and app caches (never the browser's cookies or saved passwords), Store app temp files, picture previews, crash reports, old update downloads, game launcher and developer caches (Android Studio and Docker too), Microsoft Defender's old virus-list backup, old installers in Downloads (to the Recycle Bin), Steam libraries and disk-check fragments on every drive, Windows.old, Recycle Bin) — all cleaned by YUMRAM itself, never by Windows' own tools; sizes and a plain explanation first, a progress bar while it works, a list of every deleted file afterwards. Optional weekly automatic clean. *Leftovers of removed programs* (started by you, never automatic) finds what programs uninstalled earlier — also without YUMRAM — left behind: a sortable list with location, size and why, then the ones you tick go to the Recycle Bin (entries backed up). |
| **Uninstall programs** | Every desktop program and Store app with its size and install date, biggest first, searchable, with *Careful* next to the drivers, runtimes and codecs it recognizes. Runs the program's own uninstaller, then finds what it left behind (folders, shortcuts, registry settings, scheduled tasks, start-with-Windows entries) — like IObit Uninstaller or Revo. One tick box in the uninstall question (*Also remove the safe leftovers*, on by default) removes its program folder, shortcuts and start entries as soon as Windows confirms it is gone; settings, saves and documents are listed for you to decide. Each leftover is checked again right before removal. Leftovers go to the Recycle Bin and registry settings are backed up to a `.reg` file first. Each program is explained in plain words (what it is, who makes it). "Look it up" shows what it is from Windows Package Manager (winget) and its Microsoft catalogue. Only if that has no description, and "Look up unknown programs online" is on in Settings (off unless you turn it on), the program's name and publisher go to Pollinations, then to Wikipedia if Pollinations doesn't answer. An answer from Pollinations can be wrong. "Search the web" opens a Bing search in your browser. Launcher games (Steam, Epic, Battle.net, EA, Ubisoft, GOG, Riot) that their launcher no longer recognises can be removed by YUMRAM itself, backed up first. Broken entries (the program is already gone) are found and cleaned up; as administrator a restore point is made first; an uninstall history is kept. |
| **Security** | Is this PC protected? Reads **any** antivirus and VPN (not just Microsoft's), firewall, administrator prompts, Secure Boot, disk encryption, Remote Desktop, SMBv1 and Windows updates; YUMRAM's own **threat check** looks where malware hides (startup entries, scheduled tasks, services, hidden WMI triggers, hosts file, proxy, forced browser extensions); **YUMRAM's own virus scanner** - known-malware fingerprints and YARA-language rules in YUMRAM's own code, fed by a threat database built daily from open rule sets and MalwareBazaar (installed all or nothing, the last good copy kept) - runs Quick / Full / folder / USB scans with live progress, looks inside archives and hidden data streams, says exactly what it covered, and moves what it finds into its own **quarantine** (put back or delete); it can check **every new download** and every newly started program. A **ransomware guard** pauses a program that encrypts your files in bulk. These scan and watch; they do not block before a file runs, so keep Microsoft Defender on - details in [Docs/PROTECTION.md](Docs/PROTECTION.md). **VPN check**: shows what websites see of your connection, spots a VPN that leaks your real provider, warns on open Wi-Fi without a VPN, and opens or connects your VPN app. Lists every **browser extension** (Chrome, Edge, Brave, Vivaldi, Opera, Firefox) and flags ones not from the official store. Recommends non-Microsoft options. Memory integrity is only "your call" (it blocks undervolting tools). |
| **YUMRAM Guard** | **YUMRAM Guard** watches new programs as they start and warns about unsigned programs from Downloads or Temp, fake double extensions (`invoice.pdf.exe`) and known malware, and says which website a file came from. Stays quiet while you play. (A Defender boost from an earlier YUMRAM can still be undone on the Security page.) |
| **Free built-in VPN** | *Turn on free VPN* on the VPN page: one click, no account, no config file. YUMRAM makes the keys on your PC and connects through Cloudflare WARP after you accept Cloudflare's terms. It runs on **YUMRAM's own VPN engine** (WireGuard's signed driver, no WireGuard app needed) with a kill switch: while the VPN is connected, programs can't open new connections to the internet outside it (your home network, like printers, still works; in 5.29.0, pings to IPv6 addresses can still get out, see [#158](https://github.com/bmjsoftware/YumRam/issues/158)), and DNS lookups go only to the VPN's DNS servers. Prefer another country? Add a WireGuard file from Proton VPN free, Mullvad or your own server; *Get a free config* adds it the moment it downloads. Connect and disconnect without administrator prompts; YUMRAM checks traffic really flows, can connect by itself on open Wi-Fi, and never switches your connection during a game. |
| **Game sessions** | While Automatic care is on and you play, YUMRAM keeps the RAM goal it measured with the game running, tops up at most every few minutes, keeps its own background jobs quiet and leaves anti-cheat-protected games alone. Gives laptop or desktop advice (charger, graphics chip in use). *Gaming power mode* (Settings > CPU and gaming, off unless you turn it on) switches Windows to a power plan you pick, such as High performance, while a game runs. When the last game closes it puts your exact previous plan back. If you pick another plan meanwhile, it leaves yours. It is also undone after a crash, and changes nothing on battery unless you choose to. |
| **Per-game CPU profiles** | Advanced, off until you make one (Settings > CPU and gaming). A profile names a game's programs and picks its processors and, optionally, its priority. Processor choices include all but CPU 0, one thread per core, performance or efficiency cores, a cache group (for example the large 3D V-Cache die), or your own pick on a map of cores. You choose CPU Sets (a soft preference, recommended) or hard affinity. The layout comes from Windows, never from CPU numbering, and choices your CPU does not have are not offered. Priority is unchanged by default, High asks first and Real-time is never used. The profile is applied each time the game starts and put back when it closes, when you edit it, when YUMRAM closes, and after a crash. Only values YUMRAM set itself are put back. Anti-cheat refusals are reported, never bypassed. *Test this profile* compares it with Windows' own scheduling on YUMRAM's test game, by 1 % lows, and says "no clear difference" when the result is within noise. Import and export use readable JSON. |
| **Themes** | 17 themes in Settings > Appearance: Follow Windows, then Dark, Bubblegum, Lavender, Midnight, Ocean, Forest, Sunset and Crimson, each with its light twin - no look-alikes. The window outline, title bar, taskbar and tray icon, shortcuts and the mini bar follow the theme. |
| **Updates** | Programs, drivers and firmware with a newer version in one list: program updates through winget (one, the ones you **tick**, or **Update all**, with a progress bar), driver and firmware updates from the hardware makers' catalogue that Windows Update uses (installed only when you pick them), your BIOS version and age with the PC maker's support page, your graphics driver with the chip maker's page, and Windows' own waiting updates. |
| **Live readings** | RAM, CPU, GPU (busy + VRAM per graphics chip) and disk (busy, read/write, free space) as four rings on the Overview — also while monitoring is off. |
| **Floating mini bar** | A small always-on-top bar with RAM, CPU, GPU, disk and network speed you can drag anywhere, with Free RAM and hide-to-tray. Right-click it to choose what it shows, hide the buttons for a compact bar, lock it in place or make it see-through (like TrafficMonitor). |
| **Startup apps** | What starts with Windows, what it costs in RAM, and safe on/off using the same switch as Task Manager. *Advanced inventory* lists everything else that starts by itself, like Sysinternals Autoruns: services, drivers, scheduled tasks, Explorer add-ons, Windows hooks (Winlogon, AppInit, debugger redirection, LSA, WMI) and policy-forced browser extensions. It shows the publisher, signature, trigger and scope for each and has Hide Microsoft and Not signed filters. It only looks, never changes anything, and says when a category could only be partly read. |
| **Intelligence** | Identifies every process, service, installed program and app (signatures, installed-software records, services, Store packages, optional web lookup) and says what each one is *for* (which device or feature), as best it knows. Automatic care and Free RAM now only trim identified, non-protected programs. |
| **History** | Usage graph for 30 s, 5 min, 1 h and 12 h, kept across restarts. |
| **Game measurement** | *Measure games on this PC* tests each CPU care level with a test game; while you play, YUMRAM uses what worked best here. Optional, opt-in sharing of your game results (shown to you first, only what helps games run better) helps everyone with a similar PC. |
| **Tray & updates** | Lives in the tray with live RAM %, low-RAM and leak notices; checks GitHub for updates every 15 minutes and installs them by itself (SHA-256 verified, never while you play, short heads-up first; can be turned off). |

## Support YUMRAM

YUMRAM is free, with no ads, no account and no tracking. If it helps you, a tip keeps it free and growing: **[donatr.ee/bmjsoftware](https://donatr.ee/bmjsoftware)** 💜 (also the **Support YUMRAM** button on the About page).

## Screenshots

| What's running | Reclaim Center |
|---|---|
| <img src="Docs/Screenshots/WhatsRunning.png" width="430" alt="What's running: every program's RAM and CPU, explained"> | <img src="Docs/Screenshots/ReclaimCenter.png" width="430" alt="Reclaim Center: what was trimmed and what Windows gave back"> |
| **About** | **Windows bloat** |
| <img src="Docs/Screenshots/About.png" width="430" alt="About YUMRAM"> | <img src="Docs/Screenshots/WindowsBloat.png" width="430" alt="Windows bloat: preinstalled apps and ad settings"> |
| **Startup apps** | **CPU care settings** |
| <img src="Docs/Screenshots/StartupApps.png" width="430" alt="Startup apps including Store apps and sign-in tasks"> | <img src="Docs/Screenshots/Settings-CPU.png" width="430" alt="CPU care levels, this PC's layout and game measurement"> |
| **Intelligence** | **Settings** |
| <img src="Docs/Screenshots/Intelligence.png" width="430" alt="Intelligence: identity and safety of every process, service and app"> | <img src="Docs/Screenshots/Settings.png" width="430" alt="Settings"> |
| **Uninstall programs** | **Security** |
| <img src="Docs/Screenshots/Uninstaller.png" width="430" alt="Uninstall programs: sizes, dates, advice and leftover clean-up"> | <img src="Docs/Screenshots/Security.png" width="430" alt="Security: YUMRAM virus scan, any antivirus and VPN, own threat check"> |
| **Health check** | **Updates** |
| <img src="Docs/Screenshots/HealthCheck.png" width="430" alt="Health check: one score and a list of what was found"> | <img src="Docs/Screenshots/Updates.png" width="430" alt="Updates: programs, drivers, firmware and BIOS in one list"> |

These screenshots are from YUMRAM 5.28.4 and may look different from the current version. They were taken with `Tools\Capture-Screenshots.ps1` (user and computer name hidden).

## Install

1. Download **`YUMRAM-Setup-<version>.exe`** from [Releases](https://github.com/bmjsoftware/YumRam/releases/latest).
2. Run it. It installs for your user only (no administrator needed), adds YUMRAM to the Start menu and
   to **Settings › Apps** (where you can uninstall it).
3. Set your memory goal on the Overview and press **Turn on** under *Automatic care*.

> The installer is not code-signed yet, so Windows SmartScreen may say *"Windows protected your PC"*.
> Choose **More info › Run anyway**. Every release lists SHA-256 checksums in `SHA256SUMS.txt`.

**Administrator rights** make the strongest reclaim possible (file cache, memory lists, memory
combining). In **Settings › General › Administrator rights** choose *Ask each time*, *Start without
asking* (set up once; Windows asks again only if YUMRAM has to repair it) or *Never*.

**Portable:** prefer no installer? Download the `.zip`, extract anywhere and run `YUMRAM.exe`.

### No internet after you removed a VPN tunnel and uninstalled YUMRAM

This is only for you if you used the VPN in YUMRAM, removed its tunnel, have already uninstalled YUMRAM, and no website loads any more. If YUMRAM is still installed, please don't do this. Follow "Removing a VPN tunnel can leave your internet blocked" in [our list of known problems](https://github.com/bmjsoftware/YumRam/issues/158) instead.

1. On another device, download `YUMRAM-Setup-5.29.0.exe` from [our release page](https://github.com/bmjsoftware/YumRam/releases/tag/v5.29.0). Bring it over, for example on a USB stick, and install YUMRAM again. Keep the folder it suggests.
2. Open the Start menu, type `cmd`, right-click "Command Prompt" and choose "Run as administrator". If Windows asks for the password of another account, choose No and stop here: these steps don't work from an account that isn't an administrator.
3. Type this line exactly as it is here, with the quotation marks, and press Enter:

   ```
   "%LOCALAPPDATA%\Programs\YUMRAM\Core\YumTunnel.exe" --unblock yum-YUMRAM-Free-VPN
   ```

   That's for the free VPN. If you used your own VPN file, the last word is different: `yum-` and then the name of your file without `.conf`, with a `-` where there's a space. Capital and small letters count. For "Office VPN.conf" it's `yum-Office-VPN`. If the name of your file is longer than 28 characters, or has anything other than letters from A to Z, numbers and spaces in it, please stop here.
4. It should answer "OK" and how many filters it removed. Open a website to check. If it says "removed 0 filters", compare the line with the one above once more. If it's the same, please don't try other names.

**If you had to stop, or websites still don't load:** open an issue here from another device. Tell us your YUMRAM version and which step you got to. Please don't post the name or the content of your VPN file.

**If Windows Security stops the installation or the line:** please leave Windows Security on, don't press Allow, and don't restore anything. Tell us in an issue the name it shows, your YUMRAM version and when it happened.

The line starts YUMRAM's own VPN program for a moment. It removes the internet block YUMRAM made for that one tunnel, and nothing else. It doesn't connect to anything.

We never ask anyone to type a command in a comment, a reply or a message. Commands from us are only ever on our own pages.

## How it works

| | |
|---|---|
| **Trim, don't kill** | Trimming asks Windows to move a program's idle pages out of RAM. Nothing is closed and nothing is lost; the program pages back in what it needs. |
| **Available vs Free** | Available = Free + Standby cache. Deep reclaim empties the cache, so Windows' *Free* jumps by GBs — YUMRAM reports the real Available gain and tells you the difference. |
| **CPU care** | Gentle = Below Normal priority for a background hog. Balanced = also keeps it off some whole cores while you use an app (games: within 1 s) and undoes that if your app did not get more CPU. Strong = Windows Efficiency mode (Idle priority + EcoQoS). Everything is undone when the program calms down. |
| **Never trimmed** | Windows core processes, security software, drivers, your game, the window you are using, and anything unidentified. One exception, only when you press it: Deep reclaim as administrator empties every program's memory once, also programs with the rule "Never trim this program", but not while a game runs. Nothing is lost; programs can feel slower for a few seconds. |
| **Never held back** | CPU care never slows down Windows' core processes and services, Microsoft Defender, your game or the program you are using. |

Measured on a Ryzen 7 4800H laptop: a simulated 8-thread game next to a 32-thread background hog ran at
**11 FPS** with nothing, **131–135 FPS** with priority alone and **147–152 FPS** with CPU care Balanced
(153 FPS without the hog). Details in the [changelog](CHANGELOG.md).

## Modes

| Mode | What it may trim | Programs per pass |
|---|---|---|
| **Safe** | Identified, low-risk idle programs | up to 6 |
| **Balanced** (default) | Safe + programs with a valid publisher signature | up to 10 |
| **Aggressive** | Balanced + other identified programs | up to 16 |

## Privacy

- No account, no tracking. YUMRAM keeps settings, statistics and learned data in its own folder. Game results are sent only if you turn on sharing (see below).
- **Online research** (off unless you turn it on, Settings › Privacy and data): only the name, publisher and product of a
  program YUMRAM cannot identify locally is sent to Bing search; up to 4 trustworthy result pages (e.g. the publisher's site) are then opened to check the answer.
- **Update check** (every 15 minutes, can be turned off): one request to GitHub's public releases API; an update is downloaded from GitHub only when there is one.
- **Checks for program and driver updates** (when you open the Updates or the Health check page, and by itself about every 4 hours): YUMRAM asks Windows Package Manager (winget) and Windows Update. From version 5.29.3, a switch in Settings › Privacy and data turns off the checks YUMRAM makes by itself; YUMRAM 5.29.0 has no switch for this. More on our [privacy page](https://bmjsoftware.github.io/privacy.html).
- **Community game results** ([details](Docs/COMMUNITY.md)): one switch, **Share my game results** (Settings › Privacy and data), covers how your games run and your "Measure games" results. It is **off unless you turn it on**, and you see the exact text first. After your one yes it is automatic: sent after each game YUMRAM noticed (from version 5.29.3 it also notices games while Automatic care is off; before, only while it was on) and each "Measure games" (at most 5 times a day; from version 5.29.1 at least 10 minutes apart and at most 20 times a day), nothing to send by hand; turning it off stops at once and drops what was not sent yet. [Every field the server keeps, in plain words](Docs/SHARED-DATA.md): your PC's model parts (CPU, graphics card, RAM size, laptop/desktop, Windows build), each game's name and how it ran - never your IP address, time of day, user name, file paths or program list. Using other people's results for your CPU needs no switch: with the update check, YUMRAM downloads a public file of game tips once a week. It sends nothing about you and does not depend on sharing.

## Requirements

- Windows 10 or 11, 64-bit
- Windows PowerShell 5.1 and .NET Framework 4.x — both built into Windows; nothing to install

## FAQ

<details><summary><b>Is trimming RAM safe? Will my programs lose data?</b></summary>
Yes, it is safe, and no data is lost. Trimmed pages stay on disk or in the standby list and come back
when the program needs them. The program you are using and your game are never trimmed, except by Deep reclaim: as administrator it empties every
program's memory once, so programs can feel slower for a few seconds. It skips that while a game runs.
</details>

<details><summary><b>Why does Windows' "Free" memory jump more than YUMRAM reports?</b></summary>
Deep reclaim empties the standby cache, which moves it to <i>Free</i>. That cache already counted as
<i>Available</i>, so it is not extra room. YUMRAM reports the real Available gain.
</details>

<details><summary><b>My goal says "Out of reach".</b></summary>
Your goal is higher than this PC can free right now without closing programs. Lower it, close apps, or
use Aggressive mode. YUMRAM keeps trying with a back-off instead of hammering the system.
</details>

<details><summary><b>Does CPU care conflict with anti-cheat?</b></summary>
No. YUMRAM never touches the game process; it only lowers background programs.
</details>

<details><summary><b>Something went wrong.</b></summary>
Open <b>About › Log</b> (or <code>YUMRAM.log</code> in the YUMRAM folder) and
<a href="https://github.com/bmjsoftware/YumRam/issues/new/choose">open an issue</a> with the last lines.
<br><br>
Questions, ideas, or just want to talk? <a href="https://discord.gg/UU6x5PxwhV">Join us on Discord</a>.
</details>

## Development

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File Tests\Run-AllTests.ps1     # 67 tests, each in its own process
powershell -NoProfile -ExecutionPolicy Bypass -STA -File Tests\UI\FullUiProbe.ps1 -Root . -Out $env:TEMP\yum-ui
powershell -NoProfile -ExecutionPolicy Bypass -File Tools\Build-Release.ps1    # dist\: setup, zip, SHA256SUMS
```

```text
App/        entry point and module bootstrap        Launcher/   YUMRAM.exe and the installer (C#)
Core/       memory engine, CPU care, safety,        UI/         WPF pages (XAML) and their code
            intelligence, research, telemetry       Tools/      build scripts
Config/     shipped defaults                        Tests/      test suite + full UI probe
```

See [CONTRIBUTING.md](CONTRIBUTING.md), [Docs/ARCHITECTURE.md](Docs/ARCHITECTURE.md) and [SECURITY.md](SECURITY.md) and the [code signing policy](Docs/CODE-SIGNING-POLICY.md). Every release is measured against the previous one (`Tools\Compare-Versions.ps1`).

## Status

YUMRAM is **beta** software: feature-complete for everyday use and tested on real hardware. Please report anything odd with **About › Report a problem**.
## License

YUMRAM is free software, © 2026 **BMJ Software**, released under the **GNU General Public License v3.0 or later** ([LICENSE](LICENSE)).
You may use, study, share and change it; if you share a changed version, it must stay free under the same licence with its source code.
YUMRAM comes **without any warranty**. The threat database's rule sets and fingerprint feeds keep their own licences, listed in its manifest (`yumram-threat-db.json`). The ad and tracker block lists are downloaded from their makers only when you turn that switch on: Peter Lowe's list ([pgl.yoyo.org](https://pgl.yoyo.org/adservers/)) and AdAway ([adaway.org](https://adaway.org/), CC BY 3.0).
