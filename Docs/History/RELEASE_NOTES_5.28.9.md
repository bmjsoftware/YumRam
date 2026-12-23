Correction, 23 December 2026: pings to IPv6 addresses can go past the VPN, see issue 158.

## YUMRAM 5.28.9 - A VPN block that holds, a faster virus scan

> **Windows may say "Windows protected your PC" when you run the installer. YUMRAM is not a virus.** Windows shows this for new programs that are not code-signed yet (signing is applied for). Click **More info**, then **Run anyway**. You can check the download against `SHA256SUMS.txt` below, and all the code is on this page to read.

- **Fixed: after installing with the setup window, YUMRAM 5.28.8 did not open.** If that happened to you, install
  5.28.9; it fixes it.
- **VPN: when the server stops answering, YUMRAM says so within about 3 minutes, also in the tray, with Reconnect and
  Turn VPN off. With the kill switch on, nothing goes around the VPN until you choose** (#60). It used to keep saying
  "Connected" for up to 5 minutes.
- **VPN kill switch, sturdier** (#61): if YUMRAM's VPN part crashes or is ended (for example in Task Manager), the block
  on traffic outside the VPN stays in place and the VPN part starts again by itself. While Windows is running, only you
  end the block: Disconnect, Turn VPN off, or removing the tunnel. After the PC restarts the block is gone and your
  internet works as normal; the VPN stays off until you press Connect (or, on an open Wi-Fi, until "Connect by itself
  on open Wi-Fi" turns it on). The kill switch lets only YUMRAM's tunnel service through; on a few PCs where Windows
  doesn't link the VPN's packets to it, other programs can still send UDP to, and receive UDP from, the VPN server's
  own address and port.
- **Updating YUMRAM's VPN part takes one Windows prompt:** if the VPN part from an earlier version needs updating,
  YUMRAM asks Windows once (on Connect, or with "Update VPN and reconnect" when the server stops answering), and the
  block stays on while it updates.
- **Virus scan: a faster scan engine. In our whole-PC test it needed about 40% less time to check the same files, and
  found the same things.** A full scan on our test PC took about 1 h 30 min, down from about 2 h 45 min.
- **Virus scan: a full scan after the daily threat-database update no longer checks every file again - only against
  the new rules.**
- **Virus scan: zips with a cut-off table of contents are read** (#73). Such a zip opens in neither File Explorer nor
  .NET; the scanner now checks the files in it from the header in front of each one. It still counts as partly checked
  and is never remembered as clean.
- **Clearer wording for program lookups:** Settings, "Look it up" and What's on my PC name the service an answer comes
  from (Windows Package Manager, Pollinations, Wikipedia) and say that an automatic answer can be wrong. Looking up
  unknown programs online stays off unless you turn it on.
- **The right-click menu now says "Scan with YUMRAM"** on PCs where it still said "Scan with YUMRAM (ClamAV)" from an
  older version. YUMRAM corrects the name when it starts.
- **Uninstall removes the ad and tracker blocking from the hosts file also when another program has the file open for a
  moment.** Before, the block could stay behind without a word. If it still can't be removed, the uninstaller now says so
  and tells you how to remove it. Uninstall asks Windows for administrator rights once for all of its steps (the VPN,
  the ad and tracker blocking and YUMRAM's no-prompt task).
- **Windows' Settings > Apps shows YUMRAM's right version** (#71). After an update inside YUMRAM, Installed apps could
  still show the old version. YUMRAM's start, its launcher and Setup now keep it in step, also when the install folder
  is written in its short form, and the log says why when Windows refuses the change.
- **Memory goal: now set from your installed RAM and mode (16 GB: 6 / 8 / 10 GB). A goal you set yourself is kept (a goal still at the old default of 4 GB is set for you once).**
  Settings and the Overview show "Set for your 16 GB PC. You can change it any time." while YUMRAM sets it.
- **Games: one session per game.** When a game's starter hands over to the game, or a game runs several programs, it
  stays one session: no new session, no priority change and no RAM clean while you play. A game counts once it has run
  30 seconds, and it ends after it has been gone for 10 seconds.
- **Laptops: the charger and graphics-chip check during games works again** (it stopped in 5.28.8). A few seconds into
  a game YUMRAM checks whether the laptop runs on battery or on its built-in graphics chip, and Windows' power mode. If
  the check fails, YUMRAM tries once more and writes one line in its log.
- **Guard: YUMRAM's own updater is no longer shown as "Worth a look" while an update installs** (the check for it,
  added in 5.28.5, did not run), **and the real-time file check leaves YUMRAM's quarantine folder alone.**
- **Shared game results (only if you turn sharing on):** a few more numbers per game (memory freed by top-ups, free
  memory at the start, the highest graphics and committed memory use, whether YUMRAM raised the priority, the graphics
  check's result and Windows' power mode), the memory installed in the PC and the graphics chip games run on. A value
  YUMRAM could not measure is left out. A game YUMRAM recognised only because its program looks like a game, and a name
  with your user or PC name in it, are never shared. If you already share, YUMRAM asks you once to keep sharing with the
  new list, and turning sharing on in Settings always asks first. The results server gives nothing out; only combined
  numbers from 3 or more PCs are published, in YUMRAM's community file on GitHub. Games played before this update are
  shared only if they are on YUMRAM's list of known games; the others stay on your PC.
- **Shared game results now name a game only from a game store's library or YUMRAM's own list of known games.**
  Other programs YUMRAM treats as games (for example in a folder called Games) are still helped on your PC but are
  never shared.
- **Privacy and data: the two game-sharing switches are now one, "Share my game results".** One yes covers the games
  you play and your "Measure games" results, and a line under the switch says when YUMRAM last shared. Turning it off
  stops sending at once and drops what was not sent yet. If only one of the two old switches was on, sharing is off
  after the update and YUMRAM asks you once with the new text; nothing is sent until you say yes.
- **"See what is shared" is easy to read:** your PC, a table of your games (played, lowest free memory, hottest,
  top-ups), the "Measure games" frame rates and what is never shared, with every other number named in words. The
  exact text that is sent is still there, one click away, with a Copy button. The question before sharing looks the
  same.
- **"Use game results shared by other people" has no switch any more:** the weekly public file of game tips (nothing
  about you is sent) now follows "Check GitHub for a new YUMRAM". If you had turned it off, it stays off; Settings
  shows that, with a Turn on button. It never depended on sharing your own results, and YUMRAM's own measurements on
  your PC still come first.
- **Settings > Appearance:** Apply with a new theme asks to restart again (it stopped asking in 5.28.7). The page names
  a saved theme that shows after a restart, the cards sit in two columns with the picked one clearly marked, and the
  arrow keys move between them.
- **Themes:** Classic purple is now Lavender, with a new Lavender light; Crimson is a true deep red; OLED black is merged
  into Dark (already near-black); the taskbar and shortcut icons follow the new colours.
- **Every warning has its fix button:** turn on YUMRAM protection, turn on ransomware guard, open the browser's
  extensions page for a known-bad extension, connect the VPN on an open Wi-Fi, and restart as administrator where a
  step needs it.
- **Plain words:** update failures, reclaim rows, end-task questions, What's on my PC lookups, VPN start problems and
  windows that fail to open no longer show raw errors or process ids. What's on my PC uses the words of its own cards
  everywhere - the Show list, the status lines, the selected item and its details ("Not looked up yet", "Checking now",
  "Lookup finished"). The full details stay in the log. Report a problem also copies a plain-text report, with Wi-Fi
  network names left out.
- **Messages with the tray icon off are no longer lost:** they show inside YUMRAM, or when it comes back to the front.
- **Keyboard:** Esc closes the info and sharing windows; the Organize menu opens with the Menu key or Shift+F10, and
  there is an "Organize..." button.
- **YUMRAM does it itself:** the battery calibration advice needs no other program, and "Look for a driver in Windows
  Update" finds and installs a newer driver made for your graphics card through YUMRAM's Windows Update step.
- **Uninstall:** YUMRAM asks Windows for a restore point first and says in plain words when Windows can't make one. An
  uninstaller registered for your account only runs with your normal rights, and it keeps running if YUMRAM closes.
- **Repair VPN while its block is on:** when the free VPN needs a new key while the kill switch is on, Repair VPN gets
  one through the VPN itself. Everything else stays blocked meanwhile, and the old setup comes back if the new key
  doesn't connect. Then YUMRAM tells Cloudflare to forget the device it registered for that key, as soon as it can
  reach Cloudflare. The daily free-VPN check keeps trying, also when the free VPN was removed in the meantime.
- **Small screens, keyboard and screen readers** (#74): every page and window fits a 1366 x 768 laptop and a
  1920 x 1080 screen at 150 %, also at YUMRAM's smallest window size. The narrow sidebar's buttons keep their icons;
  What's on my PC, Advanced startup inventory, Find duplicates and Per-game CPU profiles fit with their columns, details
  and search box; the Overview cards, the Updates title and the Stability test buttons fit. What's on my PC's summary
  cards and the sidebar's "still working" line work with Tab, Enter and Space. Tick boxes, those cards and the Security
  cards show a clear focus ring. Screen readers read the row's name on the tick boxes in Disk cleanup, Updates and
  Leftovers, and the mini bar's hide button has a name. The status line at the bottom shows at most two lines, with the
  full text on hover. The Overview's free RAM, CPU speed and free disk space shrink to fit a narrow card instead of
  being cut off. Every button, box and card has a name screen readers read, What's on my PC's summary cards included.

Not in this release: making a first full virus scan faster still (#59). That work continues in a later update.

## Known issues

- **Full virus scan on PCs with many files still takes over an hour on a typical PC.** Quick scans and scans of a
  single folder check far fewer files and finish much sooner. Faster full scans continue in a later update (#59).

If YUMRAM helps you, a star on GitHub helps other people find it.
