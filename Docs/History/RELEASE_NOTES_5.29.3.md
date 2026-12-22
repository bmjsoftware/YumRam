## YUMRAM 5.29.3 - A fix for pauses in YUMRAM's automatic work, and a more honest Security page

> **Windows may say "Windows protected your PC" when you run the installer.** Windows shows this for new programs that are not code-signed, and YUMRAM is not code-signed yet. If you downloaded it from this page, click **More info**, then **Run anyway**. You can check the download against `SHA256SUMS.txt` below, and all the code is on this page to read.
>
> **If Microsoft Defender names a threat instead, don't override it.** Keep Defender on and tell us the name it shows ([issue 124](https://github.com/bmjsoftware/YumRam/issues/124)).

**About 5.29.2 and 5.29.1:** Microsoft Defender can flag the main file of YUMRAM 5.29.2, and on some PCs that of 5.29.1, and remove it. We have changed how that file is built and how updates run. Before we publish a version, we now have Microsoft Defender check its files on a clean machine, with that day's definitions and Microsoft's cloud check. Defender on your PC can still decide differently: we can't promise that it treats 5.29.3 differently on every PC. If Defender removed your copy, run the 5.29.3 installer; your settings are kept. Please leave Defender on. Details: https://github.com/bmjsoftware/YumRam/issues/124

- **YUMRAM's window no longer stops its regular work without a word.** Now and then, while one of the small help texts
  under the mouse was open, everything the window does by itself could stand still until that text closed: no notices,
  and when it happened right after the start, no ransomware guard. The cause is fixed. If the window's regular work ever
  stops for another reason, YUMRAM notices within about a minute and a half, starts it again and writes it in its log.
- **The Security page says what is really running.** The antivirus, YUMRAM Guard and ransomware guard entries said "On"
  as soon as they were switched on. They now say "On" only while they really run. Otherwise they say what is wrong, with
  a button that starts them or restarts YUMRAM. While the page is open it follows along by itself, and the ransomware
  guard's switch shows right away. The firewall entry notices when Windows' firewall service is stopped,
  and the memory integrity entry when it is switched on but not running.
- **The browser extension check says what the list really says.** YUMRAM compares your extensions with a public list. It
  called every match "Known malicious" and told you to change your passwords, but that list names many of them for other
  reasons, such as adware or a broken store rule. YUMRAM now shows the list's own reason, and talks about passwords
  only for malware and spyware.
- **Only extensions your browser really has count as installed.** Folders of extensions you removed long ago are now shown
  as left over. Extensions you turned off say so, and the profile has the name your browser shows. If YUMRAM can't
  read the browser's own list, it says that, on the Browsers card too. "Show its folder" keeps working after the browser updates an extension.
- **YUMRAM.exe and the installer show their real build date.** Since 5.29.0 the date inside them was made up from the
  file's contents, so 5.29.2 said it was built in 1997. It is now the date and time of the code it was built from, and
  anyone can still build the same files again and compare them.
- **Updates are prepared in YUMRAM's own folder.** YUMRAM used to download and unpack an update in Windows' temporary
  folder and start it from there. It now uses its own folder (with "Start without asking",
  its protected admin-only folder, as before) and cleans it up afterwards. The update to 5.29.3 itself
  still goes the old way; every update after it goes the new way.
- **YUMRAM.exe starts YUMRAM in a simpler way.** An extra "hidden window" setting it did not need is gone. Nothing
  changes on your screen.

If you're coming from 5.29.1 or earlier, this update also includes everything in 5.29.2:
https://github.com/bmjsoftware/YumRam/releases/tag/v5.29.2

If you're coming from 5.29.0 or earlier, it also includes everything in 5.29.1:
https://github.com/bmjsoftware/YumRam/releases/tag/v5.29.1

If you're coming from 5.28.9, it also includes everything in 5.29.0:
https://github.com/bmjsoftware/YumRam/releases/tag/v5.29.0

If YUMRAM helps you, a star on GitHub helps other people find it.