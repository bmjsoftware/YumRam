Correction, 23 December 2026: setup shows only some of the features that connect on their own. YUMRAM also checks for program and driver updates by itself, see our privacy page: https://bmjsoftware.github.io/privacy.html

## YUMRAM 5.27.7 - Signed updates, a new Security page and its own VPN page, VPN countries, more disk cleanup

- **Signed updates**: YUMRAM now installs an update only if it is signed with BMJ Software's own key and its files match the signed SHA-256. A tampered or unsigned download is refused.
- **New Security page**: one banner tells you if your PC is protected, with the scan button right there. Four cards (Protection, Threats & scans, Privacy, Browsers) filter the list, and problems come first. Repeated alerts about the same file are now one line.
- **VPN has its own page**: connect, disconnect or turn on the free VPN from one banner, see your tunnels and countries, this network and DNS.
- **VPN countries**: *Choose a country* lists Proton VPN's 10 free countries, and each tunnel is named after its country.
- **More disk cleanup**: Battle.net and GOG Galaxy caches, Android Studio and Docker Desktop caches, old Windows Update and Defender logs, Microsoft Defender's backup of its previous virus list, and *Old installers in Downloads* (setup files older than 30 days, moved to the Recycle Bin, never ticked for you).
- **Readable in every theme**: the mini bar and every theme's text now pass contrast checks, including with a pale Windows accent colour.
- **Installer privacy choices**: setup shows the three features that connect on their own, with a link to the privacy policy. Silent installs take `/NoUpdateCheck`, `/NoOnlineResearch` and `/NoSharedResults`.
- **Fixed**: adding a VPN config no longer shows an error after it was added successfully.

### How to check the download
Compare the SHA-256 of `YUMRAM-Setup-5.27.7.exe` and `YUMRAM-5.27.7.zip` with `SHA256SUMS.txt`.
