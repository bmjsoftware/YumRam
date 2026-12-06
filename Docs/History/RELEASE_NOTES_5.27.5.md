## YUMRAM 5.27.5 - Defender boost, YUMRAM Guard, your own VPN tunnel, game sessions, Dark pink theme

- **Defender boost** (Security): one click turns on the stronger Microsoft Defender settings most PCs leave off - blocking unwanted apps, network protection, and five attack-surface rules (abused drivers, credential theft from LSASS, WMI persistence, email attachments, obfuscated scripts). Everything can be undone exactly.
- **YUMRAM Guard**: watches new programs as they start. It warns about unsigned programs started from Downloads or Temp, fake double extensions like `invoice.pdf.exe` and files on YUMRAM's malware list, and tells you which website the file came from. It stays quiet while you play.
- **Your own VPN tunnel**: add the WireGuard file from your VPN provider (Proton VPN's free plan, Mullvad or your own server) and connect or disconnect from YUMRAM - no administrator prompt each time. YUMRAM installs WireGuard for you if needed, locks the file so only administrators can read it, checks traffic really flows after connecting, and can connect by itself on open Wi-Fi.
- **Game sessions**: while you play, YUMRAM keeps the RAM goal it measured with the game running, tops up at most every 3 minutes, leaves programs that just grow back alone, keeps its own background work quiet and goes easy on anti-cheat-protected games. Laptop or desktop advice (charger, which graphics chip the game uses) and a short game report on Overview.
- **Dark pink theme**: a new theme in Settings > Appearance, the pink twin of Classic purple.
- **Fixes**: the activity log works again (tests could switch it off), and five background timers that never started (ClamAV background work, the Wi-Fi watch, health reminders and badges) now run.

### How to check the download
Compare the SHA-256 of `YUMRAM-Setup-5.27.5.exe` and `YUMRAM-5.27.5.zip` with `SHA256SUMS.txt`.