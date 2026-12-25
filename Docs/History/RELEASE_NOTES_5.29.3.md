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
- **YUMRAM notices your games with Automatic care off too.** Before, it looked for games only while Automatic care was on,
  and that is off on a new install. While it is off, YUMRAM looks for a game and at your
  free memory every few seconds and, while you play, measures memory and processor for your game session. It frees no memory, and Automatic care stays off until you turn it on.
- **If you already said yes to "Share my game results":** with Automatic care off, YUMRAM noticed no
  games, so it had none to send.
  After this update your game results go out after each game, as you agreed. If no game was ever sent from your PC, YUMRAM
  first shows you once what is sent, with a "Stop sharing" button. You can also turn off "Share my game results" in
  Settings > Privacy and data any time.
- **"Detect games automatically" off now means off.** Before, the games YUMRAM knows by name were still kept as game sessions
  and shared if you share your results. Now YUMRAM keeps no new sessions then, and games you play from then on aren't shared.
  It still checks whether a game it knows is running, only so that it doesn't disturb it.
- **If you never answered whether you want to share game results,** YUMRAM may now ask you once, after you have played a few
  games. If you said no, it doesn't ask again and nothing is sent.
- **Delete your saved game sessions.** YUMRAM keeps your last 20 game sessions on your PC, also when sharing is off. A new
  button in Settings > CPU and gaming deletes them. Sessions that haven't been shared yet are then never shared. Results you
  already shared stay with us.
- **Gaming power mode works with Automatic care off.** If you turned it on, YUMRAM now switches to the power plan you picked
  during every game it notices, and puts your own plan back afterwards.
- **The "RAM is low" notice with Automatic care off is correct now.** It used the reading from when YUMRAM started. It now
  uses the real one, comes at most once each time YUMRAM runs, and stays quiet while a game runs.
- **The browser extension check says what the list really says.** YUMRAM compares your extensions with a public list. It
  called every match "Known malicious" and told you to change your passwords, but that list names many of them for other
  reasons, such as adware or a broken store rule. YUMRAM now shows the list's own reason, and talks about passwords
  only for malware and spyware.
- **Only extensions your browser really has count as installed.** Folders of extensions you removed long ago are now shown
  as left over. Extensions you turned off say so, and the profile has the name your browser shows. If YUMRAM can't
  read the browser's own list, it says that, on the Browsers card too. "Show its folder" keeps working after the browser updates an extension.
- **The BIOS button opens your own board's page.** For ASUS boards with spaces in the name (most desktop boards), the button
  on the Updates page ended at ASUS's general support page. It now opens the BIOS page of exactly your board, after
  checking that the page is there. If it isn't, you get a web search with the full name. YUMRAM also shows the newest BIOS
  ASUS lists for these boards. MSI, ASRock and Acer: the button now looks for your model instead of a general page or an
  internal code.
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