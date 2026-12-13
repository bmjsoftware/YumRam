## YUMRAM 5.28.8 - A VPN that repairs itself, clearer pages, more games found

> **Windows may say "Windows protected your PC" when you run the installer. YUMRAM is not a virus.** Windows shows this for new programs that are not code-signed yet (signing is applied for). Click **More info**, then **Run anyway**. You can check the download against `SHA256SUMS.txt` below, and all the code is on this page to read.

- **Free VPN: if it stopped connecting after an earlier update, YUMRAM now notices and repairs it the next time you press Connect.** When
  YUMRAM's VPN part needs updating, the page says so in plain words before Windows asks for permission, once.
- **VPN kill switch, tighter:** while the tunnel is on, no program can get past it, not even to the VPN server: the
  old always-open path to the server is gone, and only the tunnel itself talks to it. If the server doesn't answer
  when you connect, the tunnel switches itself off within about 30 seconds and your internet comes back. The free VPN
  also tries Cloudflare's other ports, and the kill switch now covers configs that split "all traffic" into parts.
  New tunnels are always run by YUMRAM's own VPN engine; tunnels you added earlier with the WireGuard app keep
  working. The "Install WireGuard" and Proton sign-in buttons are gone: add any VPN with its WireGuard config file.
  If the server stops answering later, the tunnel stays on and keeps blocking, and the VPN page tells you to
  disconnect and connect again.
- **Looking up unknown programs online is now one switch, off unless you turn it on.** Settings says exactly what is
  sent and to whom (Bing, Pollinations.ai, Wikipedia). A program's publisher site only counts as a trusted source when
  the program is signed by that publisher.
- **Game detection:** Battle.net, HoYoPlay, Ubisoft and Rockstar games are now recognised. Steam games are found by
  their program or their Steam shortcut, and a Unity game's own program wins over online-service starters (#57).
- **Accessibility:** clearer outlines on switches, boxes and buttons in every theme, text is at least 12 px
  everywhere, the main window fits a 1366 x 768 laptop and a 1080p screen at 150 %, and YUMRAM respects Windows'
  "Animation effects" setting.
- **Fewer, clearer themes:** look-alike themes are merged (Pink and Rose into Bubblegum; Lavender into Classic purple;
  Classic light and Paper white into Light), and Ocean and Crimson have new accent colours so every theme looks
  different. A removed theme you picked switches to its closest match.
- **Plainer pages:** on Health and the Overview a warning shows one bar with its fix button; failures in Free RAM, the
  health check and the speed and stability tests say what happened and offer Try again and Copy details; error
  messages say what to press instead of pointing to a log file; "Intelligence" is now "What's on my PC"; lists on 10
  pages (Health, What's running, Reclaim center, Security, VPN, Updates, Startup apps, Uninstall programs, Windows
  bloat and Disk cleanup) show all their columns, even at the smallest window.
- **Virus scan:** catches more ways of starting PowerShell hidden (#58). Files inside zip archives are checked in
  full, even when the archive misreports their size; anything not fully checked is checked again next scan. Folder
  scans are faster and hand memory back sooner. A folder whose listing fails part-way no longer loses its sub-folders.
- **Updates:** Update all now also updates the 32-bit copy of Microsoft's .NET runtimes, which could be left behind,
  works for programs installed for one account, and explains winget's errors in plain words (#56).
- **Sharing game results is now simply on or off:** if you turn it on, results are sent automatically after each game
  (at most 5 times a day). Nothing is sent unless you say yes. If you already share your game results, they're now
  sent after each game (up to 5 times a day) instead of once a day. You can turn sharing off any time in Settings ›
  Privacy and data.
- **What's using this drive** shows where the space went; every lettered drive is included in the health check.
- **Ransomware guard:** a program it paused stays paused until you decide, also when YUMRAM closes or restarts.

Not in this release: making the very first full virus scan finish within about an hour (#59). That work continues
in 5.28.9.
