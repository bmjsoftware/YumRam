# YUMRAM architecture (5.16)

YUMRAM is a Windows PowerShell 5.1 + WPF desktop app with a small C# launcher and installer. It runs as one
process with one UI thread and four background runspaces that share one state object.

## Processes and threads

```text
YUMRAM.exe (C# launcher)  ->  powershell.exe -STA App\YUMRAM.ps1  (hidden console; or via the "YUMRAM" scheduled
                               task when "Start without asking" is chosen)

shared state: $script:Yum (ordered dictionary; every key a worker writes exists from start - Core\Config.ps1)

 UI thread (WPF)                 Telemetry Core runspace        Controller runspace         CPU care runspace
 DispatcherTimer 0.25 s:         memory + CPU every 0.5 s       wakes <= 1 s or on request   wakes 1 s or on app switch
 reads snapshots, draws pages;   Telemetry Aux runspace:        - Free RAM / Deep requests   (SetWinEventHook foreground)
 pages hosted in one window      GPU (only while Overview is    - automatic RAM care         - CPU care (priority, make
 (UI\Shell.ps1)                  visible), game, foreground     - reachable-RAM estimate       room, EcoQoS, learned level)
                                                                                             - leak watch (1/min)
 short-lived runspaces: update check, community download, Windows bloat scan/removal, Startup extras
 background readers (5.15.9+, so the UI thread never waits for Windows): live CPU/GPU/disk counters (~2 s, only while
   the Overview or mini bar asks), VRAM per program + network, Intelligence database preload, program details
   (path/description/company) warm-up, CPU name/laptop query
```

Only the UI thread touches WPF objects; workers publish data into `$script:Yum` and the UI timer renders it.

**Responsiveness rule (5.15.9):** nothing that can wait on Windows (performance counters, WMI/CIM, file version
info, large JSON) runs on the UI thread; it runs in a background reader and the UI copies the latest result.
`Tests\ResponsivenessTest.ps1` guards this. The UI test (`Tests\UI\FullUiProbe.ps1`) drives every page.

## Modules (`App\Bootstrap.ps1` load order)

| Area | Files | Notes |
|---|---|---|
| Base | `Core\TypeCache.ps1`, `Core\Logging.ps1`, `Core\Config.ps1`, `Core\Native.ps1` | compiled C# helpers cached as DLLs in `Runtime\TypeCache` (`Add-YumCompiledType`, name = type + source hash; ~3 s faster start); log with 5 MB rotation; defaults merged with the user's `config.json` (old defaults migrated, user choices kept); Win32 interop (working sets, memory lists, memory combining, priority/EcoQoS) |
| RAM | `Core\Telemetry*.ps1`, `Core\Controller.ps1`, `Core\Cleanup.ps1`, `Core\MemoryReclaim.ps1`, `Core\Safety.ps1`, `Core\Games.ps1` | goal maintenance with hysteresis/back-off; candidates = identified, non-protected programs, re-checked by start time before acting; smallest-first plan, big programs trimmed in chunks (`SetProcessWorkingSetSizeEx`, soft limits); Free/Deep reclaim verified after 5/15/30 s; learned retention ratio |
| CPU | `Core\CpuBalance.ps1`, `Core\LeakWatch.ps1` | one `NtQuerySystemInformation` snapshot per second; Gentle / Balanced (make room) / Strong (Efficiency mode); self-check undo; learned level while gaming from `cpu-knowledge.json`; crash-safe restore file |
| Knowledge | `Core\Intelligence.ps1`, `Core\Research.ps1`, `Core\Scanner.ps1`, `Core\ProcessGuide.ps1` | identity (path, signer, hash), risk lanes, manual organisation, user-triggered scan (every process/service/app + installed programs, signatures checked once per file in parallel, known-apps catalog, one advice vocabulary) and optional online research |
| Windows | `Core\Startup.ps1`, `Core\WindowsBloat.ps1`, `Core\Bloatware.ps1`, `Core\Elevation.ps1` | startup items (Run keys, Startup folders, Store startup tasks, sign-in scheduled tasks); Windows bloat apps/settings with exact undo; opt-in closing of listed background apps; admin modes |
| Distribution | `Core\Updates.ps1`, `Core\Report.ps1`, `Core\Community.ps1` | GitHub release check every 15 min, background download + SHA-256 verify, automatic install when nothing blocks it (game, Free RAM, scans, disk clean) via the launcher's `--apply-update` (waits for the old process, ends it after 30 s, keeps `.previous`, restarts the installed version if anything fails); "Report a problem" pre-filled issue; opt-in game-result sharing and weekly shared file |
| Live readings | `Core\LiveReadings.ps1` | Overview CPU % / speed / GPU busy / VRAM per chip (counters + DXGI) and disk busy / speed / free space (PhysicalDisk counters), read by a background sampler (`Start-YumLiveSampler`) every ~2 s only while the Overview or mini bar asks; the UI reads `Get-YumLiveReading` (never waits); works with monitoring off |
| What is it for | `Core\Purpose.ps1` | Plain "what is it / used for which device" text from the catalog, service descriptions and file version info; cached; used by Intelligence, What's running and Startup apps |
| GPU memory & network | `Core\Vram.ps1` | VRAM per program ('GPU Process Memory' counters) and network speed, sampled in a background runspace; optional watch that tells you which app holds VRAM; per-app "use the fast GPU" preference (`UserGpuPreferences`) with exact undo. No API frees another program's VRAM - Windows (WDDM) owns it |
| Mini bar | `UI\MiniBar.ps1` | Small always-on-top floating bar (RAM / CPU / GPU / disk, Free RAM, Open, hide to tray); position saved as MiniBarLeft / MiniBarTop |
| Uninstall programs | `Core\Uninstaller.ps1`, `UI\UninstallerPage.ps1` | Programs from the Uninstall registry keys (HKLM 64/32-bit, HKCU; system components, updates and child entries hidden) plus Store apps (WinRT PackageManager, background runspace); runs the program's own uninstaller (`msiexec /x` for Windows Installer, `Remove-AppxPackage` for Store apps) and waits until Windows no longer lists it; strict leftover search (exact name / install folder / publisher\name, Start menu and desktop shortcuts, Software registry keys; never shared folders, folders used by other programs or with running processes; AppData unticked); folders and shortcuts to the Recycle Bin, registry keys exported to `uninstall-backups\*.reg` first; log in `uninstall-last.txt` |
| Security | `Core\Security.ps1`, `UI\SecurityPage.ps1` | Status of any antivirus (Security Center) and VPN, firewall, UAC, Secure Boot, encryption, RDP, SMBv1, updates; own threat check (Run keys, Startup folders, tasks, services, WMI consumers, hosts, proxy, forced extensions; signer check); winget updates; optional ClamAV with its database in the YUMRAM folder. All reads in background runspaces |
| Defender boost (undo only, since 5.28.8) | `Core\Defender.ps1` (+ Security page) | Reads PUA protection, network protection and five ASR rules (Microsoft's three standard-protection rules plus email programs and script-launched downloads) with `Get-MpPreference`; turns on only what is off through a small elevated script; reads the settings back (Tamper Protection or policy can keep them); `defender-boost-undo.json` keeps the values from before the first boost for an exact Undo. Since 5.28.8 YUMRAM no longer offers the boost; one made by 5.27.5-5.28.7 is shown on the Security page with its Undo. |
| YUMRAM Guard | `Core\Guard.ps1` (controller worker + Security page) | User-mode program-start check every 3 s (process-list diff): an unsigned `.exe/.scr/.com/.pif` in Downloads, Temp, Public, the Recycle Bin or loose in ProgramData / AppData\Roaming, a double extension, or a SHA-256 in `yumram_malwarebazaar.hsb` raises an alert (with the Mark-of-the-Web source). Cached per file; quiet during games; Stop and quarantine or "It's mine" (SHA-256 allow list in `GuardAllowed`). |
| VPN tunnels | `Core\WireGuard.ps1` (+ Security page, open Wi-Fi watch) | Connects WireGuard configs the user brings (Proton VPN free, Mullvad, own server). Checks the config (no PreUp/PostUp, keys never kept or shown), adds it through an elevated script: `%ProgramData%\YUMRAM\WireGuard` (SYSTEM + Administrators only), `wireguard /installtunnelservice`, service on demand, start/stop right for this account in the service DACL. Connect / Disconnect and auto-connect on open Wi-Fi need no prompt. `wireguard-tunnels.json` keeps name, server, kill switch, date. WireGuard itself is installed through winget on request. |
| ClamAV | `Core\ClamAv.ps1` (+ Security page) | Installs the official ClamAV build from Cisco's GitHub (SHA-256 from GitHub's digest, program files only) into `<settings>\clamav\engine`; freshclam keeps the virus list in `clamav\database`; clamscan runs with `--file-list` and streamed output for live progress; quarantine in `clamav\quarantine` with an index (move / put back / delete). |
| Updates | `Core\DeviceUpdates.ps1`, `UI\UpdatesPage.ps1` | Program updates (winget, from `Core\Security.ps1`), driver and firmware offers from the Windows Update Agent API (read-only search; install of picked update IDs through a small elevated script), BIOS (Win32_BIOS) with the maker's support page, graphics drivers (Win32_VideoController). |
| Disk cleanup | `Core\DiskCleanup.ps1`, `UI\DiskCleanupPage.ps1` | Cache / leftover categories measured then cleaned by a compiled walker (`YumDiskWalk`: never follows reparse points, skips files in use, minimum file age); Windows' own tools for system areas (DISM StartComponentCleanup, cleanmgr `/sagerun`); a list of every deleted file (`disk-cleanup-last.txt`); folder / biggest-file analysis; opt-in weekly auto clean from the UI timer (checked every 30 min, work in a background runspace) |
| UI | `UI\Shell.ps1`, `UI\MainWindow.ps1`, `UI\Dialogs.ps1`, `UI\*Page.ps1`, `UI\Tray.ps1`, `UI\WindowChrome.ps1`, `UI\Xaml\*` | one window with a sidebar (Ctrl+1..8), tray, global hotkey, toasts; YUMRAM's own icon, taskbar identity (AppUserModelID `YUMRAM.App`, pin = YUMRAM.exe) and dark title bar (DWM) instead of PowerShell's |

## Data files (next to YUMRAM; never in the release package)

`config.json`, `stats.json`, `history.json`, `state.json`, `cpu-balance.json` (crash-safe CPU care restore),
`reclaim-learning.json`, `intelligence-db.json`, `research-*.json`, `manual-organizations.json`,
`cpu-knowledge.json` (this PC's game benchmark), `cpu-community.json` (shared results),
`windows-bloat-undo.json`, `windows-bloat-history.json`, `cpu-bench\`, `YUMRAM.log` (+ `YUMRAM.old.log`).
The installer keeps them on reinstall/update; `YUMRAM.exe --uninstall` removes exactly these and YUMRAM's
program folders, and the folder itself only if it is then empty.

## Launcher, installer, updates

- `Launcher\YumramLauncher.cs` -> `YUMRAM.exe`: start, `--apply-update` (backup to `.previous`, copy, restart),
  `--rollback`, `--uninstall` (only this copy's entries).
- `Launcher\YumramSetup.cs` -> `YUMRAM-Setup-<v>.exe`: per-user install to `%LOCALAPPDATA%\Programs\YUMRAM`.
- `Tools\Build-Release.ps1`: zip (forward-slash paths) + setup + `SHA256SUMS.txt` in `dist\`.

## Measurement tools

- `Tools\Bench-CpuCare.ps1` - test game vs test loads x CPU care levels, repeated runs, medians.
- `Tools\Compare-Versions.ps1` - the same benchmark on the previous release and the new code (gains and losses).
- `Tools\Build-CommunityKnowledge.ps1` - builds `Community\cpu-community.json` from shared results.

## Tests

`Tests\Run-AllTests.ps1` runs every test in its own process; `Tests\UI\FullUiProbe.ps1` drives the real app
(every page, setting and button that does not open external windows) and saves screenshots.
