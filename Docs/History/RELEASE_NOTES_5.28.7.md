## YUMRAM 5.28.7 - Updates that start, a lighter virus scan, our own stability and VPN checks

> **Windows may say "Windows protected your PC" when you run the installer. YUMRAM is not a virus.** Windows shows this for new programs that are not code-signed yet (signing is applied for). Click **More info**, then **Run anyway**. You can check the download against `SHA256SUMS.txt` below, and all the code is on this page to read.

- **Update all and Update work again** when YUMRAM starts without the Windows prompt. If an update can't start, a yellow notice says why and stays long enough to read.
- **Whole-PC virus scans use far less memory**: they no longer grow to several gigabytes, and the peak on the biggest files is under 1 GB.
- **Fewer false alarms** on text files, while the real finds in them still count.
- **Stability test, all our own**: a graphics card test plus 15-minute and 1-hour runs, with no outside program needed. A graphics driver reset fails the test, and Stop keeps what was already finished.
- **VPN**: our own connection and leak check (no third-party test website), no false IPv6 or DNS leak warnings with YUMRAM's own VPN, adding a tunnel works again, and the free VPN repairs itself when its server doesn't answer.
- **Recycle Bin moves are safe**: nothing is deleted for good while YUMRAM says "moved", paths Windows can't keep a copy of are left alone, and Windows' "Access Denied" box no longer appears.
- **Find duplicates is back** in its own window, and it never keeps only the Windows.old copy.
- **Uninstaller: Look it up** opens a window that says what a program is, and closing it never waits.
- **Play with YUMRAM** swaps only the game's own desktop shortcut, and keeps it when you rename the game.
- **Games from Steam, Epic and Xbox are noticed.** Sharing how your games run is optional, has its own switch and is off until you turn it on. Shared game results go only to YUMRAM's own results server and stay private - sharing is off unless you turn it on, and the public file lists only combined numbers from 3 or more PCs.
- **Easier to use**: buttons look like buttons, a cleaner check mark, header buttons move under the title in narrow windows, and a theme only asks to restart when it is new.
