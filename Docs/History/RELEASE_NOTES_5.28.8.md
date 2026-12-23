Correction, 23 December 2026: pings to IPv6 addresses can go past the VPN, see issue 158.

## YUMRAM 5.28.8 - A VPN that repairs itself, clearer pages, more games found

> **Windows may say "Windows protected your PC" when you run the installer. YUMRAM is not a virus.** Windows shows this for new programs that are not code-signed yet (signing is applied for). Click **More info**, then **Run anyway**. You can check the download against `SHA256SUMS.txt` below, and all the code is on this page to read.

- **Free VPN: if it stopped connecting after an earlier update, YUMRAM now notices and repairs it the next time you press Connect.** When
  YUMRAM's VPN part needs updating, the page says so in plain words before Windows asks for permission, once.
- **VPN kill switch, tighter:** while the tunnel is on, programs can't get past it: the old always-open path to the
  VPN server is gone, and normally only the tunnel itself talks to the server. On a few PCs where Windows doesn't link
  the VPN's packets to the tunnel, other programs can still send UDP to, and receive UDP from, the VPN server's own address and port. If the server doesn't answer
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

## Known issues (being fixed in 5.28.9)

- **Full virus scan is slow on PCs with many files:** on a PC with about 900,000 files it can take around
  2 to 3 hours and use up to about 1.3 GB of memory. Quick scans and scans of a single folder check far fewer
  files and finish much sooner. 5.28.9 aims to bring full scans down to about an hour and under 1 GB (#59).
- **VPN status after the server stops answering:** if the VPN server stops answering while you're connected,
  the page and the tray can keep saying "Connected" for up to 5 minutes. Your internet stays blocked during that
  time, so nothing goes around the VPN. After 5 minutes the VPN page says "No answer". Disconnect and connect
  again to fix it.
- **VPN block if YUMRAM's VPN part is closed unexpectedly:** if its background part is ended (for example by an
  administrator in Task Manager) or crashes, the block on traffic outside the VPN ends with it until you connect
  again. 5.28.9 is planned to keep the block in place in that case.
- **Some windows and lists on small screens:** the main window fits a 1366 x 768 laptop, but the Per-game CPU
  profiles and Advanced startup inventory windows can open larger than a small screen. The Find duplicates and
  Advanced startup inventory lists can cut off a column, and at the smallest window size some sidebar names
  and a few labels are cut off.
- **Keyboard and screen readers:** some cards and buttons can only be used with a mouse, and some buttons and
  boxes have no name for screen readers yet.
- **Some warnings have no fix button yet:** for example ransomware guard off, a browser extension to remove or an
  open Wi-Fi network on the Security and VPN pages. The antivirus warning only links to other
  products and doesn't count YUMRAM's own guard yet.
