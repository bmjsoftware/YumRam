Correction, 23 December 2026: pings to IPv6 addresses can go past the VPN, see issue 158.

## YUMRAM 5.27.6 - Free built-in VPN, YUMRAM's own VPN and scan engines, more themes

- **Free built-in VPN**: press *Turn on free VPN* on the Security page. No account, no config file, no data limit. YUMRAM makes the keys on your PC and connects through Cloudflare WARP once you accept Cloudflare's terms. Your IP is hidden and DNS can't leak. Removing it also removes the device from Cloudflare.
- **YUMRAM's own VPN engine**: tunnels now run on YUMRAM's own engine using WireGuard's signed driver, with a kill switch and DNS leak blocking. You no longer need the WireGuard app. A tunnel shows as connected only once the server answers, and a tunnel that fails says why.
- **One-step VPN config for other countries**: *Get a free config* opens Proton VPN's page, and YUMRAM adds the file the moment it downloads.
- **VPN and games**: YUMRAM never switches your connection by itself while you play, so you won't get dropped from online matches. If you press Connect or Disconnect during a game, it asks you first.
- **YUMRAM's own scan engine (beta)**: Quick, Full and folder scans now work without ClamAV. YUMRAM uses its own hash database, YARA-language rules, zip support and checks for disguised, packed or download-and-run programs. Its threat database is rebuilt every day.
- **More themes**: a true pink, plus Rose, Bubblegum, Lavender, Ocean, Sunset and Crimson. Every dark theme now has a light twin, light themes get a light title bar, and your shortcuts take on the theme's icon.
- **Fixes**: Leftovers no longer mistakes an in-use folder for an orphaned one when it sees a short 8.3 path.

### How to check the download
Compare the SHA-256 of `YUMRAM-Setup-5.27.6.exe` and `YUMRAM-5.27.6.zip` with `SHA256SUMS.txt`.