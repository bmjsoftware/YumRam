# What YUMRAM protects, and what it does not

This page says exactly what YUMRAM's security features do today, so nobody relies on protection that is not there.
It replaces the old plan in `ROADMAP-SECURITY-SUITE.md`, which was written while YUMRAM still used ClamAV (retired
2026-12-06). Tracked in GitHub issue #11.

## In one paragraph

YUMRAM has its own virus scanner, a real-time file check, a program watcher, a ransomware guard, quarantine and a
free VPN. The file check reads new programs, scripts, installers and archives shortly after they land in the
places malware arrives, and moves known malware to quarantine. While a game is open, new files wait. Still, YUMRAM is **not a
real-time antivirus**: nothing on Windows lets an ordinary program block a file *at the moment* it runs or opens without a
kernel driver or Microsoft's antivirus programme (see "Real-time blocking" below), so a file that is run straight away,
or arrives somewhere YUMRAM does not watch, is not stopped by YUMRAM. So keep **Microsoft Defender** (or
another real-time antivirus) on. YUMRAM never turns it off. (Earlier versions offered a Defender boost that only turned
extra Defender protections on; YUMRAM no longer offers it, and a boost made earlier can still be undone on the Security page.)

## What each part does

| Part | What it does | What it does not do |
|---|---|---|
| **Virus scanner** (Security > Scan) | Reads files on request or on a schedule (Quick, Full, a folder, USB sticks, new downloads) and checks them against YUMRAM's malware rules (YARA) and known-malware fingerprints (SHA-256/MD5). Looks inside zip, gzip, tar, ISO and nested archives, and NTFS hidden data streams. A Quick scan also reads the memory of your own running programs: not of Windows' sign-in program, programs Windows marks as protected or programs of other accounts, so harmful code that is only in their memory is not found. If YUMRAM was started with another account's administrator password, it reads that account's programs, not yours. | Does not stop a file from opening or running. Does not follow links or junctions, and does not download online-only cloud files to read them. |
| **Real-time file check** (Guard, 5.28.4) | Windows tells YUMRAM about every new or changed file in Downloads, on the desktop (not its subfolders), in the temporary folders, the Public folder and the Startup folders (no polling). Programs, scripts, installers, disk images, archives and macro documents are scanned with the full scanner once they stop changing (about 2 seconds after a download finishes). An exact known-malware fingerprint is moved to quarantine at once (restorable; can be switched to ask first); a rule or behaviour match becomes a Guard alert with a one-click Quarantine. The scanner loads on the first new file and is freed after 10 quiet minutes; while you play a game, files wait until it closes or nobody has played it for 15 minutes, and an hour at most; more than 400 new files in 10 minutes (an install) are left to the next scan. | Does not lock the file while it checks, so a file opened within those seconds can still run. Does not watch other folders or drives (USB sticks have their own check). Never moves a file on a rule match without your click. |
| **Program watcher** (Guard) | Sees a newly started program within about 3 seconds and checks it: known-malware fingerprints anywhere outside the Windows folder, unsigned programs started from places malware drops itself, `name.pdf.exe` tricks. Offers to stop and quarantine it. | Cannot block before the program starts. Never stops or moves anything without your click. |
| **Ransomware guard** | Watches your document folders and decoy files. A program that encrypts or renames files in bulk is paused (only one Windows confirms is touching those files) and you decide. | Not a backup. A network folder can miss changes, and the strip on the Security page says so. |
| **Quarantine** | Moves exactly the file that was found (checked by SHA-256 and file ID) into a folder your programs cannot run or change. Put back restores it. | Does not "clean" an infected file; it moves it. |
| **Free VPN** | One click, no account: a WireGuard tunnel to Cloudflare WARP. IPv4 traffic (and IPv6 when the network has it) goes through it, and a kill switch (Windows Filtering Platform rules) blocks new connections outside the tunnel while it is up (in 5.29.0, pings to IPv6 addresses can still get out, see issue 158). The connection to Cloudflare is encrypted, so the Wi-Fi owner and the internet provider can't read what goes through it. | Not anonymity: websites still see roughly your country, and Cloudflare carries the traffic. No country choice (for that, import a Proton VPN or other WireGuard config). No split tunnelling: you can't choose programs that go around the tunnel. |

Nothing is uploaded on its own: no files, no file samples, no scan results, no reports. The only security-related
network use is downloading the threat database and extension list from this project's GitHub releases, the VPN's
registration with Cloudflare when you switch it on. (A find suggests checking the file on virustotal.com yourself;
YUMRAM sends nothing there.)

## How a scan reports what it covered

Every scan report (`last-yumram-scan.txt`, linked when a scan finishes) ends with one line that puts every file in a
group:

- **clean** - read in full, nothing found;
- **with a find** - see the list;
- **partly checked** - nothing found in the part that was read, but not all of it could be read (very large or damaged
  archives, unreadable parts, the time limit for the slowest rules). Never counted as clean, never remembered as clean,
  read again next scan, and named in the finish message;
- **unreadable** - in use or protected;
- **skipped** - empty or over 200 MB, links, online-only cloud files;
- **excluded** - YUMRAM's quarantine and Microsoft Store apps.

The report also counts rules in the threat database that YUMRAM's scanner cannot run.

**Faster repeat scans** skip a file only when it was read in full and found clean before, and its path, size and
both timestamps are unchanged, with the same YUMRAM version, rules, fingerprints and threat database. Any of those
changing makes every file count as new. (YUMRAM does not use the NTFS change journal for this, so it needs no
administrator rights and has no journal gaps to get wrong.)

## The threat database

- Built every day on GitHub (`Tools/Build-ThreatDb.ps1`) from open rule sets and fingerprint feeds; every rule is
  first run against thousands of clean Windows programs, and rules that hit one are switched off. The manifest in the
  database (`yumram-threat-db.json`) lists each source and its licence, the build time and every file.
- YUMRAM installs it only when the download matches the SHA-256 GitHub publishes for it, and **all or nothing**: the
  new database must contain only YUMRAM's file names and exactly the files its manifest lists, and every rule and
  fingerprint file must load in YUMRAM's scanner. Only then is the whole folder swapped in. The database in use is
  untouched until that moment and is kept as the last known good copy (`threat-db.previous`); an update cut off in the
  middle of the swap is undone at the next start.
- Signed (5.28.4): the daily build signs it with its own key (an ECDSA P-256 key kept as a GitHub Actions secret, not
  the update key, which never leaves the maintainer's PC). YUMRAM installs a signed database only when the signature,
  the SHA-256 and the build time check out and it is not older than the one installed; once it has seen a signed
  database it refuses unsigned ones. Every daily build has been signed since 2026-12-10.

## YUMRAM checks itself

- An old or missing threat database turns the Update button on the Security page into the main button.
- The antivirus, YUMRAM Guard and ransomware guard entries on the Security page say "On" only while that part is really
  running (since 5.29.3; earlier versions showed only whether it was switched on). Otherwise the entry says what is
  wrong, and where YUMRAM can do something about it, it has a button. An open page follows by itself. The simple view
  leaves out entries that are fine.
- Ransomware guard: the line at the top of the Security page also says when a folder is limited or degraded, when the
  guard is still starting, when another YUMRAM window runs it, or that it could not start and why.
- `yumram.cmd status` (see `Docs/CLI.md`) reports the threat database version, age and whether a last known good copy
  is kept, the last virus scan, and whether the ransomware guard is switched on.
- Updates of YUMRAM itself are checked against a signed manifest and every file is checked again before and after it
  is installed (`SECURITY.md`).

## Real-time blocking: why YUMRAM does not do it (yet)

Blocking a file before it opens or runs needs Windows' help at the kernel level. The routes, as of December 2026:

- **Windows Endpoint Security Platform (WESP)** - Microsoft's new shared driver with a user-mode API for process,
  file, registry and other events, with block/allow only for some event types. It is in **preview** (Windows 11
  builds from October 2026). Production access requires **Microsoft Virus Initiative (MVI) membership** and an **Azure
  Artifact Signing certificate profile for WESP**, with the main program signed directly by that profile. YUMRAM has no
  code-signing certificate yet (issue #9) and is not an MVI member, so WESP is not available to it. Microsoft's test
  path is explicitly not for production. Decision: no WESP work until #9 is done and MVI eligibility is confirmed.
- **AMSI provider** (script scanning for PowerShell, Windows Script Host, Office macros) - needs a signed native COM
  provider registered for every user. Waits for code signing (#9).
- **A file-system minifilter driver** - a separate, large kernel project that needs Microsoft's driver signing and
  the kind of crash and compatibility testing a small free project cannot honestly promise. Not planned.

What YUMRAM does instead, in user mode (5.28.4): the real-time file check above. It uses Windows' own file change
notifications, so it costs nothing while no files arrive, and it acts in the seconds after a file is written - before
most people open a download - but it cannot hold a file closed while it looks.

Until one of these is in place, YUMRAM will not describe itself as real-time antivirus protection, and it leaves
Microsoft Defender in charge of real-time blocking. YUMRAM does not register with Windows Security Center, so it never
makes Windows switch Defender off.

## Independent testing

YUMRAM's scanner has not been tested by an independent lab (AV-TEST, AV-Comparatives, SE Labs). Its tests are in this
repository: `Tests/ScanEngineTest.ps1` (rule language, archives, memory, no false alarms on Windows' own programs),
`Tests/ScanCoverageTest.ps1`, `Tests/ThreatDbInstallTest.ps1`, `Tests/VirusScanTest.ps1`,
`Tests/QuarantineSafetyTest.ps1`, `Tests/RansomGuardTest.ps1`, `Tests/RansomGuardFailSafeTest.ps1`, and the VPN
tests (`Tests/VpnEngineTest.ps1`, `Tests/VpnTest.ps1`, `Tests/VpnAdminSafetyTest.ps1`).
