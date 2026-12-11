## YUMRAM 5.28.6 - A full bug sweep: cleanup, VPN, updates and uninstall

> **Windows may say "Windows protected your PC" when you run the installer. YUMRAM is not a virus.** Windows shows this for new programs that are not code-signed yet (signing is applied for). Click **More info**, then **Run anyway**. You can check the download against `SHA256SUMS.txt` below, and all the code is on this page to read.

- **Disk cleanup never loses your old installers**: they were sent to the Recycle Bin and then emptied with it in the same clean. The Recycle Bin is now emptied first.
- **VPN stays off on open Wi-Fi** once you turn it off there, and a server that doesn't answer is tried once more, then left with one notice instead of reconnecting over and over. No freeze when it connects on its own.
- **Go back to the previous version**: a new button in About. A version you went back from is not installed again until you press Install.
- **Uninstalling YUMRAM is complete**: the "Scan with YUMRAM" and "Shred with YUMRAM" right-click entries and the game shortcuts YUMRAM made are removed, and a running YUMRAM is closed first.
- **Updates are safer**: your data is never copied into the backup of the old version, and if Windows security stops the updater, YUMRAM stays open on the old version and says so.
- **Settings asks before losing changes** you didn't apply.
- **Security page**: buttons that did nothing in Simple view work, the Ransomware guard line shows again, moving a find to quarantine or checking it with VirusTotal no longer freezes the window, and errors are in plain words.
- **Easier to read**: faint text is readable in all 25 themes.
- **Health and Diagnostics**: "Mark as known" works in Simple view, test buttons start the first time, the memory goal can't be set above your RAM, and the after-game report has a real graphics reading.
- **Nothing waits for ever**: the Windows Update check gives up after 90 seconds with a plain message.
