## YUMRAM 5.28.5 - Far fewer false virus alarms, and a bug sweep

> **Windows may say "Windows protected your PC" when you run the installer. YUMRAM is not a virus.** Windows shows this for new programs that are not code-signed yet (signing is applied for). Click **More info**, then **Run anyway**. You can check the download against `SHA256SUMS.txt` below, and all the code is on this page to read.

- **Far fewer false alarms in virus scans**: on a clean PC the scanner reported 102 finds. Every one was checked and the scanner fixed for each kind. Programs signed by their maker (Chrome, Overwolf, GPU-Z, ASUS, HidHide), game packs, compressed programs and copies of YUMRAM's own virus list are no longer flagged. Known viruses are still always caught.
- **Check with VirusTotal**: every flagged file has a button that opens its VirusTotal page (about 70 antivirus programs) in one click, with no account. Only the file's fingerprint is sent, never the file. With your own free VirusTotal key (optional, Settings > Privacy and data), YUMRAM checks finds by itself after each scan.
- **No frozen window** when connecting the VPN, installing an update, applying Settings or restarting File Explorer.
- **Program updates can't hang forever**: a 30-minute limit and a Stop button.
- **Your settings are never silently reset**: a damaged settings file is kept and you are told.
- **Recycle Bin honesty**: files on drives without a Recycle Bin are no longer deleted for good while YUMRAM said "moved to the Recycle Bin".
- **Uninstall leftovers**: "Safe to remove" holds only what is clearly the program's; anything that may hold your settings or files is under "Check first".
- **VPN not working is shown** with a one-click "Turn off VPN", instead of "You're protected".
- **Safety fixes**: the shredder never follows a folder link, a crafted .tar file can't stall a scan, the update folder can't be abused, and a free-space wipe is refused on USB sticks and memory cards.
- **No endless update loop** when YUMRAM sits in a OneDrive folder.
