## YUMRAM 5.28.0 - Our own antivirus only, a much simpler VPN page, cards on Security and Health, speed test, file shredder

- **Ransomware guard**: hidden decoy files in Documents, Desktop and Pictures. A program that starts locking them is paused at once and you choose: end it and quarantine it, or let it carry on. On by default (Security page > Scanner settings).
- **The scanner looks inside more**: ISO / IMG disk images, .gz, .tgz, .tar and archives inside archives.
- **Quick scan checks running programs' memory** for malware that never touched the disk.
- **Faster scans with the full threat database** (150 Windows programs: 56 s to 37 s), same finds as before.
- **No false alarms on YUMRAM itself**: copies of YUMRAM's own threat rules were reported as a crypto-miner ("CoinMiner"). Rule files are now recognised and never reported, and finds are named after the malware, not YUMRAM. Microsoft Store apps no longer set off the "suspicious script" check.
- **ClamAV is gone for good**: the old copy an earlier YUMRAM installed (about 300 MB) is removed by itself; your quarantine is kept.
- **VPN: one free VPN, no country list**: the 10 slower Proton countries are gone; the free VPN (Cloudflare, nearest location) is the one to use. A VPN file of your own still works.
- **The free VPN blocks known malware sites** with Cloudflare's malware-blocking DNS (new setups and after a repair).
- **Taskbar icon follows your theme again.**

- **Our own antivirus, no more ClamAV**: every scan (Quick, Full, folder, Watch Downloads, USB sticks, the weekly scan and *Scan with YUMRAM* in the right-click menu) runs on YUMRAM's own engine. If an older version installed ClamAV, the Security page offers *Remove ClamAV*; your quarantine is kept.
- **135,000 known-malware fingerprints** from open sources (ESET, Cisco Talos, Palo Alto Unit 42, signature-base, PRODAFT, Mandiant), checked against thousands of clean Windows files before they ship. YUMRAM Guard now checks new programs against all of them.
- **Quick scan checks where malware hides**: programs that start with Windows and scheduled tasks, besides Downloads, Desktop, Temp and Startup.
- **A much simpler VPN page**: in Simple view one big Connect button and three cards. No tunnel list.
- **The free VPN looks after itself**: YUMRAM checks it after start and once a day, and repairs it in one click if Cloudflare forgot it.
- **No more "no internet" from a silent VPN server**: a server that never answers is switched off by itself.
- **Internet speed test** on the VPN page: download, upload, ping and jitter in about 15 seconds.
- **Cards instead of lists in Simple view** on the Security and Health check pages, each with its own fix button.
- **File shredder** on the Disk Cleanup page (and in the right-click menu if you want it): deleted files cannot be brought back. It refuses Windows, program folders and whole drives.
- **No more lag during scans, updates and cleaning**: background work runs in Windows' background mode.
- **Windows bloat: the 2025-2026 AI features and ads** for Windows, Edge, Chrome and Brave can be switched off.
- **Known-malicious browser extensions** in Chrome, Edge, Brave, Opera and Vivaldi are reported.
- **Settings are safer**: nothing is saved when one box is wrong, messages name the box in plain words, and leaving with changes you did not apply asks first. Reset defaults now matches a new install.
- **Empty lists say so** instead of showing a blank box.
- **Safer uninstall**: leftovers never include drives or Windows/program folders, and uninstalling YUMRAM removes its VPN tunnels too.
- **Fixed**: Quick and Full scans from the Security page scanned the wrong path; *Scan with YUMRAM* did nothing without ClamAV; garbled "Windows…" text in the Quick scan status.

### How to check the download
Compare the SHA-256 of `YUMRAM-Setup-5.27.9.exe` and `YUMRAM-5.27.9.zip` with `SHA256SUMS.txt`.
