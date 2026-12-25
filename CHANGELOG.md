# Changelog

# YUMRAM 5.29.3 — A fix for pauses in YUMRAM's automatic work, and a more honest Security page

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
  Games saved before that can still be shared while sharing is on. To stop that, turn off sharing or delete the saved sessions.
  YUMRAM still checks whether a game it knows is running, only so that it doesn't disturb it.
- **If you never answered whether you want to share game results,** YUMRAM may now ask you once, after you have played a few
  games. If you said no, it doesn't ask again and nothing is sent.
- **Delete your saved game sessions.** YUMRAM keeps your last 20 game sessions on your PC, also when sharing is off. A new
  button in Settings > CPU and gaming deletes them. Sessions that haven't been shared yet are then never shared. Results you
  already shared stay with us.
- **Gaming power mode works with Automatic care off.** If you turned it on, YUMRAM now switches to the power plan you picked
  during every game it notices, and puts your own plan back afterwards.
- **Games that were not shared, and nobody said why.** Three things were behind that. Epic games in a folder not called
  "Epic Games" weren't noticed: YUMRAM now also reads Epic's own list of installed games on your PC. A game that was still
  running when YUMRAM or the PC was closed was lost: it is now kept (up to a minute of its end can be missing), and what
  wasn't sent yet goes out soon after YUMRAM starts, if you share your results. And if your
  last game wasn't shared, Settings > Privacy and data now says why, in plain words.
- **Two games at once, or a small companion game that is open all day.** YUMRAM treated any open game as being played. While a
  desktop companion from Steam was open, new files and programs weren't checked, and list updates and the weekly clean waited,
  even for the whole day. Now a game counts as played while it is in front or something is full screen, and for 15 minutes after
  that. A game that is only open in the background no longer holds anything back. Files that arrive while you play are now
  also checked when YUMRAM or the PC was closed before the game was: YUMRAM looks for them at its next start.
- **With two games open, both are left alone.** Before, only one of them was safe from trimming and CPU care. The game you
  really play also stays the one YUMRAM follows when you look at another window, so its session isn't cut in two.
- **A companion that is only open isn't counted as played.** A game gets a session, a light clean and a place in the shared
  results only once it has been in front for about half a minute, and only the time you play counts.
- **Guard no longer waits without end.** After an hour of play it checks what has arrived, then waits again. Programs that
  started while you played are now checked too, also if they have ended since. Until now they were skipped, although the
  Guard line promised a check afterwards. A threat list that is two days old is updated even while a game is open.
- **New button "This isn't a game"** under the running game on the Overview. YUMRAM then treats it like any other program.
  Settings > CPU and gaming brings it back.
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
- **Reset in Settings no longer turns "Look up unknown programs online" on.** That switch is off unless you turn it on, but
  Reset on the "Privacy and data" page, or for all pages, followed by Apply switched it on. Reset now always uses the values
  YUMRAM comes with. If the switch is on when you update, YUMRAM turns it off and asks you once; nothing is looked up before
  you answer.
- **Settings keeps every number you pick.** A few values, such as 30 seconds between cleanups or 3 programs per round, went
  back to YUMRAM's own value at the next start.
- **Cleaning temporary files leaves your own files alone.** Disk cleanup promised to keep documents, pictures, videos, music
  and archives in the Temp folders, but some types weren't on its list and were deleted for good, for example .webp and .svg
  pictures, .webm and .wmv videos, .html pages and .iso files. Now only file types that programs leave behind are deleted, and
  every other type stays, also a file without any ending. A file added in the last 24 hours stays too, however old the file itself is.
- **The question before a cleanup says what can be lost.** It promised "Your own files are never touched" for everything, also
  for Windows.old, which can hold your old Documents. It now names what goes for good, and starts on No when that can be yours.
  The same promise is gone from the menu, the page's heading, the Health check and "Can I undo it?".
- **VPN: an IPv6 ping no longer goes past the VPN's block.** On a connection with IPv6, a program that sent a ping could get
  past the kill switch and show your own IPv6 address. Of these messages, YUMRAM's VPN part now lets out only the ones
  IPv6 needs to find your router and neighbours. The next time you press Connect, Windows asks once for
  permission to update the VPN part. Until that is done, the VPN page says so, and also the notice when YUMRAM connects by itself
  on an open Wi-Fi.
- **The VPN page no longer says more than is true.** With a VPN file from work or home that carries only part of the traffic,
  it said "You're protected. Everything this PC sends is encrypted". Now it asks YUMRAM's VPN itself how much it carries, says so
  when only part goes through it, and says "to the internet", because your home network stays outside the VPN. While a
  VPN is still waiting for its server, it says "Connecting" instead of "Connected".
- **The VPN page follows by itself.** After another VPN app was switched off, it kept saying "Protected by your VPN app" until
  you pressed Check again. While the page is open, it now notices such a change within a few seconds. It also shows by itself
  when YUMRAM's own VPN stops or starts answering.
- **"Protected by your VPN app" only when websites go through it.** A work or school VPN often carries only work traffic,
  and YUMRAM still said you were protected. The VPN page now asks Windows which way websites take and says when they use
  your normal connection. The warning about open Wi-Fi now also comes when only such a VPN is on.
- **"VPN working" only when YUMRAM knows it.** "Check my connection" said so whenever it found no leak, also when it had
  never seen your own connection. It now needs proof that websites go through the VPN; otherwise it says it can't tell yet
  and how to find out. An older check is dropped when your VPN goes on or off.
- **Open Wi-Fi while a game is open: you are told.** YUMRAM doesn't switch the VPN during a game, because that can drop an
  online game. On a Wi-Fi it knew, it said nothing about that. Now it says so each time you join, and connects once the
  game is closed.
- **The shredder no longer destroys a file you didn't pick.** One file can have two names in two folders (a "hard link").
  Shredding one of them destroyed the file in the other folder too. Now YUMRAM removes only the name you picked, leaves the
  file whole in the other folder, and tells you so before and after. If Windows can't say whether a file has a second name, the
  file is left alone. The window also stays usable while YUMRAM counts a large folder before asking.
- **"Close program" gives you time to save.** When the program was asking "Save changes?", YUMRAM offered to force it closed
  after about a second and didn't mention that question. Now it waits, tells you that the program may be waiting for your
  answer, has another window open or only runs on in the background, and "No" is the preselected choice.
- **Automatic program updates leave open programs alone.** When Windows didn't say which folder a program is in, YUMRAM took it
  as closed and could update it while it was open. Now YUMRAM looks in more places, and when it still can't tell, the
  program waits for you. If you open a program while its update is still downloading, the update stops. The Updates page names
  the programs that were left alone and why. (Automatic updates are off unless you turned them on.)
- **What's on my PC no longer takes a program's word for who made it.** A program that only wrote "Intel", "AMD" or
  "NVIDIA" into its own file, or was called like a part of Windows or a security program, was shown as "Keep" and
  98 % sure. The same went for a file that was only named like VoiceMeeter or an ASUS or HP tool. Now a matching signature or
  the right protected folder has to show it. Otherwise the list says "Careful"
  and why, and YUMRAM still leaves the program alone. "ESET" inside another word, such as "Reset", no longer counts.
- **Uninstalling no longer leaves a program frozen.** When the ransomware guard has paused a program that you haven't
  decided about yet, the uninstall asks first: end it, let it carry on, or keep YUMRAM. Before, YUMRAM was removed
  without a word and the program stayed frozen. A quiet uninstall can't ask, so it removes nothing in that case.
  The same when YUMRAM's note about paused programs can't be read: the uninstall says so and asks you to restart first.
- **The uninstall says what it deletes for good.** When there are files in YUMRAM's quarantine, or backups of registry,
  task and startup entries that it removed with other programs, the question now names them and how to keep them. Before,
  they went without a word. A quiet uninstall can't ask, so it leaves them where they are.
- **Undo for DNS works for every network.** YUMRAM noted what you had only for the first network you changed. After a change
  on Wi-Fi and one on the cable, Undo put back Wi-Fi only. Each network now has its own Undo. The uninstall also says
  that the DNS you chose stays, and what you had before.
- **Uninstalling gives every "Start later" app back to Windows.** An app with a brace in its path or command, such as
  {1A2B...}, was skipped and no longer opened when you signed in.
- **"Report a problem" shows the report before anything leaves your PC.** The details are part of the GitHub page's
  address, so GitHub received them as soon as the page opened. Now you see and can change them first, and the page opens
  only after your click.
- **Removing a VPN tunnel says what really happened.** YUMRAM always said "removed". If the tunnel's internet block could
  not be taken away, nothing looked for it again and websites could stay blocked. YUMRAM now removes the block itself,
  tells you when it can't, and tries again after a restart. The uninstaller finds such a block too.
- **"Up to date" only after a check that worked.** When Windows Update or WinGet gave no answer, the Updates page could
  still say "Up to date" or 0, and after a failed update "Every program is up to date". It now says "Not checked" and why.
  The same goes for a list YUMRAM could read only in part, for an answer from only some of WinGet's sources, and for the
  Health check. A program whose update could not be
  confirmed stays in the list.
- **Find duplicates: what you move can really be got back.** YUMRAM looked at each file by itself. Many files together could
  be more than the Recycle Bin holds, and Windows then deletes the oldest ones in it for good. YUMRAM now moves only as much
  as fits and leaves the rest where it is. If the Recycle Bin is nearly full, it says so before you press OK. Old installers
  and leftovers of removed programs follow the same rule.
- **Find duplicates leaves other people's files alone.** On a PC with several accounts, a search of the whole drive could
  tick files in someone else's folders. Those folders and the shared Public folder are now left out. A file on a shared drive
  that belongs to someone else is shown, never ticked.
- **The shredder says when it could not get to everything.** A folder Windows didn't let YUMRAM open was skipped without a
  word, and the result still said the files cannot be recovered. YUMRAM now says so before you press OK and again in the
  result, with the name of the folder.
- **The shredder leaves nothing of small files behind, and says what it can't overwrite.** From very small text files, a copy of the text could stay in Windows' own journal on
  the drive after shredding. YUMRAM now overwrites them in a way that removes that too. Files that Windows keeps
  compressed can't be overwritten in place: their old content stays in the free space for a while. YUMRAM now says so
  before you press OK and again in the result. The question also names copies in other places, such as a backup, OneDrive
  or a Windows restore point. A test now searches a whole test drive, byte by byte, after shredding.
- **Uninstalling one copy of a program leaves the other copy alone.** With the 32-bit and the 64-bit version of the same
  program installed, removing one could also take the folder, the settings or the list entry of the other. YUMRAM now
  tells them apart and never offers what the other copy uses.
- **Saves and mods outside Program Files are no longer ticked for removal.** After a game in a folder such as D:\Games or in
  a Steam library was uninstalled, its folder was ticked although only saves or mods were left in it. It is now listed
  under Check first.
- **"Find leftovers" only calls a folder empty when it is empty.** Folders with plug-ins or other files were ticked as safe
  because they held no program. They now need your own tick and a question follows, and folders with parts registered in
  Windows are left out.
- **Windows bloat says what goes with an app.** Removing a preinstalled app also deletes what was saved inside it: Clipchamp
  projects, Sticky Notes, old OneNote notes, game progress. The page said "Your files are not touched". It now names what
  can be lost before you confirm, and an app you have used is no longer part of "Remove all safe ones".
- **Health check no longer calls a drive healthy when Windows doesn't know.** Such a drive is now shown as "Drive health not
  known", with the advice to keep a backup.
- **What's running no longer trusts a program's name alone.** Any file called "svchost.exe", in any folder, was shown as
  part of Windows, with "Keep", and couldn't be closed there; any "spotify.exe" was shown as Spotify. Now the name counts
  only when the file lies where Windows or an administrator put it, or when its maker signed it. Anything else gets its own line,
  marked "Worth a look", with the reason. That includes programs started from Windows' own Temp folder, where any program can
  put files. Startup apps follows the same rule: a program that only calls itself
  security software is no longer locked on.
- **Setup updates the YUMRAM you have.** It always offered the standard folder. With YUMRAM in another folder, it made a second
  copy with new settings and said your settings were kept. Now it finds the folder, shows the privacy choices saved there, and
  asks before it makes a second copy.
- **Setup closes an open YUMRAM first.** The old version kept running, and what you chose in setup could be lost. Now
  YUMRAM is asked to close, which saves your settings, and opens again afterwards. If it doesn't close, nothing is changed
  and setup says so.
- **A power cut during an update is put right.** It could leave a mix of old and new files. YUMRAM notices that at the next start, goes back
  to the version it kept, and tells you.
- **Health check doesn't call something fine that it couldn't check.** When a check failed or gave no answer, the simple view counted it with the ones that are fine, and the top of the page said "All good". Such checks now have a line of their own with their names, and the page, the Overview and the message at the end say how many were not checked. "No Windows bloat left" and "0 apps" only show when Windows really gave a list of apps.
- **The same for the Security page and Startup apps.** When Windows gave no answer about the firewall, the administrator
  prompts, remote sign-ins or updates, that line was simply missing and the top of the page could still say "Your PC is
  protected". The threat check said "nothing suspicious" about places it had not been able to read. Now each such line
  says "Not checked", the threat check names the places, and the top of the page says that not everything was checked.
- **YUMRAM no longer says "no Bluetooth on this PC" when it doesn't know.** If Windows gave no list of the PC's devices,
  Windows bloat could call the Bluetooth, print or card reader service not needed. Now it says nothing about them then.
- **Startup apps no longer calls updaters "safe to turn off".** An updater keeps its program free of known security holes, so YUMRAM now says to keep it on. For a scheduled task the page says that turning it off switches the whole task off, with its other times, and no longer recommends it.
- **The list of harmful browser extensions is updated even when GitHub limits YUMRAM's questions.** YUMRAM then got the virus rules another way, but not this list, and still said everything was current. It now gets both. If the list can't be updated, YUMRAM says so, tries again after a few hours, and after two days the Security page shows that the list is an old one.
- **Wiping free space gives the space back when it is cut off.** Closing YUMRAM or shutting down during a wipe left the folder that fills the drive behind. YUMRAM now asks before it closes, stops the wipe and frees the space. After a power cut it does that at its next start.
- **YUMRAM's own update waits until its work is done.** It could restart YUMRAM in the middle of a virus scan or while programs were being updated. It now waits for all of YUMRAM's work and says what it is waiting for.
- **An internet block a VPN left behind can be removed.** If the VPN's internet block could not be removed, YUMRAM now shows it on the VPN page with a **Remove the block** button. It also finds blocks that earlier versions left behind, even after YUMRAM was uninstalled and installed again. The uninstaller checks that the block is gone, and if it isn't, it tells you what to do.
- **YUMRAM.exe and the installer show their real build date.** Since 5.29.0 the date inside them was made up from the
  file's contents, so 5.29.2 said it was built in 1997. It is now the date and time of the code it was built from, and
  anyone can still build the same files again, with the same version of the compiler, and compare them.
- **Updates are prepared in YUMRAM's own folder.** YUMRAM used to download and unpack an update in Windows' temporary
  folder and start it from there. It now uses its own folder (with "Start without asking",
  its protected admin-only folder, as before) and cleans it up afterwards. The update to 5.29.3 itself
  still goes the old way; every update after it goes the new way.
- **YUMRAM.exe starts YUMRAM in a simpler way.** An extra "hidden window" setting it did not need is gone. Nothing
  changes on your screen.
- **Sentences that promised too much are corrected.** Settings said that statistics are never sent, though game results are
  sent if you chose to share them. It also said a game's desktop shortcut is never changed, though YUMRAM changes it when
  you ask for that. Windows bloat said it never touches Edge, Windows Update or services; it never removes them, but it can
  change some of their settings when you choose to. Each sentence like these is now on a list with the test that proves it.
- **Identifying programs no longer uses winget.** "Identify my programs" said "offline", but it also asked Windows
  Package Manager (winget) for its list, and winget contacted Microsoft's servers, even with "Look up unknown programs
  online" off. YUMRAM no longer uses winget for this. With that switch off, YUMRAM looks nothing up online when it
  identifies programs. When YUMRAM identifies a program for the first time, it now says "Your call" more often instead of
  "Turn off is fine", because it has one source less to be sure what the program is. Programs it has already identified
  keep their answer when you update.
- **YUMRAM no longer calls parts of Windows fine to turn off.** On "What's on my PC", many services of Windows said
  "Turn off is fine". "Look this item up again" could also change "Keep" to that, even for the Windows firewall and
  Microsoft Defender. That was wrong. Parts of Windows now say "Keep", and wrong answers from before are corrected after
  the update. If you turned something off because of it, please turn it back on in Windows.
- **YUMRAM is now stricter about saying "Keep".** On "What's on my PC" and "What's running", some games, services and
  start-up programs said "Keep" only because of their name, their folder or what they report about themselves. They now say
  "Your call" or "Careful". That doesn't mean you should turn them off or remove them. For installed programs, "Keep" can
  still go by the name and maker in Windows' list of installed programs, which YUMRAM doesn't check. YUMRAM's automatic
  memory care still leaves the games it recognises alone.
- **"Startup apps" no longer calls programs safe to turn off.** YUMRAM went by names there, so it could say this even
  about virus protection. It now says "Your call" or "Careful" and tells you what to think about first. If you turned off
  a security program or an updater because of it, please select it on that page and press "Turn back on".
- **"Windows bloat" no longer calls apps safe to remove.** YUMRAM can't know whether you use an app, so it now says "Your
  call". Windows services on that page no longer say "Turn off (recommended)" either.
- **"Start only when needed" no longer stops printing without telling you.** In 5.29.0, YUMRAM offered it for Windows'
  print service and said printing would still start it. On some versions of Windows it doesn't. YUMRAM now offers it only
  where Windows has its own rule for starting the service. If you pressed it in an earlier version and printing may not
  work, the Health check tells you how to put it back.
- **"What's on my PC" now lists the Windows firewall and other core services without administrator rights too.** Before,
  it left some of them out.
- **The update no longer leaves you without YUMRAM when the old version doesn't answer.** Version 5.29.0 could fail to close
  when the mouse rested on one of its buttons. The update then gave up, and YUMRAM could close a little later without opening
  again. Now the setup shows a small note at the mouse, which can help YUMRAM close. If it still doesn't close, your old
  version stays open and a message says what to do.
- **YUMRAM no longer misses a quick answer from the VPN server.** After "Reconnect" or "Repair VPN", it could miss the answer
  when the server was very near. "Repair VPN" then put the old settings back, and the internet could stay blocked until you
  turned the VPN off.
- **A switch for the update check of your programs and drivers.** YUMRAM looks for these updates about 3 minutes after it
  starts and then about every 4 hours, and no page offered a way to turn that off. Settings > Privacy and data now has the
  switch and says what is contacted. It stays on unless you turn it off, and the check installs nothing. Settings and
  About no longer say that every feature that goes online has its own switch.
- An old setting that no page shows, IntelligentServiceCleanupEnabled, is no longer used.
- **A Microsoft Defender check before publishing.** Before we publish a version, we now have Microsoft Defender check its
  files on a clean machine, with that day's definitions and Microsoft's cloud check. Defender on your PC can still decide
  differently.

# YUMRAM 5.29.2 — Automatic care that knows when to stop

Correction, 23 December 2026: automatic care can still empty a program you are using, for example one that is open but quiet at that moment. It takes less only from a program that is working when YUMRAM looks, and not when memory runs very low. And waiting doesn't change your goal; a goal that YUMRAM set by itself still follows the mode you choose.

- **Automatic care leaves alone a program that takes its memory straight back.** About half a minute after each
  trim, YUMRAM looks at the program again. If half or more of what was freed is back, automatic care leaves that
  program alone for 15 minutes, then 60, then 4 hours if it keeps happening. Trimming it again would only slow it
  down. This holds on the desktop and while a game runs. Your own clicks on Free RAM now are never held back.
- **A program you are using is no longer emptied for a small gap.** When a program is working and only a little more
  free memory is needed, automatic care takes only what the gap needs from it.
- **When the memory goal can't be reached, automatic care waits instead of trying again and again.** After three
  automatic cleans in a row miss the goal without getting closer, it waits 5 minutes, then 15, then 60 before it
  tries again. It tries sooner when memory gets shorter, when the goal changes, or when memory runs very low. The
  log says why it is waiting. Your goal is never changed.
- **A clean that could not run is not counted as a miss.** For example, when the processor is very busy. The log
  says so, at most once every 10 minutes.
- **Memory figures keep their decimals.** Each automatic clean counted what it freed in whole GB, so a real gain of
  0.2 to 0.4 GB counted as nothing and 0.7 GB as 1 GB. The main window's "memory in use" figure and share were also
  worked out from a whole number of GB. Both now use the exact amount, and so do the "freed" figures in the log, the
  session report and shared game results, and the wait between automatic cleans.

If you're coming from 5.29.0 or earlier, this update also includes everything in 5.29.1:
https://github.com/bmjsoftware/YumRam/releases/tag/v5.29.1

If you're coming from 5.28.9, it also includes everything in 5.29.0:
https://github.com/bmjsoftware/YumRam/releases/tag/v5.29.0

If YUMRAM helps you, a star on GitHub helps other people find it.# YUMRAM 5.29.1 — Game results after every game

- **Game results go out after each game, all day.** If you share your game results, each game's results are sent
  when it closes - at least 10 minutes apart and at most 20 sends a day; anything more goes with the next send. The
  results server now takes up to 30 sends a day from one internet address (it was 5), so a home with more than one PC has
  room for more.
- **Sharing is one simple choice: on or off.** Sharing no longer waits for an answer for people who already share.
  When the list of shared numbers grows, YUMRAM shows you the new numbers once, with an example from your PC, in a
  notice with "OK" and "Turn off sharing" - closing it keeps sharing on. The new numbers are only added after that
  notice has been on your screen; until then the numbers you already saw keep going out.
- **If your sharing is off, it stays off.** YUMRAM never turns it on without your own yes. If the 5.28.9 update turned
  your sharing off, YUMRAM asks you once whether to share again; no means it stays off.
- **The question about sharing now says how the list may grow:** what is new is always shown to you before it is
  added, and you can turn sharing off any time in Settings > Privacy and data.
- **The results server's daily limit no longer shows as a problem.** Results it can't take that day go with the next
  day's first send; nothing is lost.
- **After an update with "Start without asking" on, the update's leftover folder is removed at the next start.** It
  stayed in YUMRAM's admin-only copy (about 1.5 MB).

If you're coming from 5.28.9, this update also includes everything in 5.29.0:
https://github.com/bmjsoftware/YumRam/releases/tag/v5.29.0

If YUMRAM helps you, a star on GitHub helps other people find it.
# YUMRAM 5.29.0 — Updates that land, shared results that say why

- **The loading bar stays on its own page.** If you left a page while it was still working (for example a scan) for
  the Overview, Settings, About, Reclaim center or What's running, its loading bar could stay over that page's cards
  and text. Every page now has its own bar, shown only while that page works.
- **Installing a version over a test build of the same number now updates everything.** With "start without a
  prompt" on, YUMRAM runs from an admin-only copy. That copy compared only the version number, so a setup with the
  same number left it on the old files. It now checks every program file and is rebuilt when one differs. Updates
  from inside YUMRAM still never ask Windows an extra time; after installing with the setup, YUMRAM asks Windows once
  to rebuild the copy.
- **Shared game results: YUMRAM now says why nothing was sent.** Thanks for reporting this.
  - If you shared results with an earlier version, YUMRAM asks once about the few new numbers it shares now. That
    question used to come only right after a game, with the window open; if YUMRAM stayed in the tray, nothing was
    sent and nothing said why. Now it asks the next time its window is on screen, and Settings > Privacy and data says
    "Paused" with a "Review and keep sharing" button until you answer.
  - If the 5.28.9 update turned sharing off (because only one of the two old switches was on), Settings says so, with
    "Review what is shared", and YUMRAM asks again the next time its window is on screen.
  - Nothing is sent without your answer, and the question always shows exactly what is shared.
  - A send that did not work now shows in Settings ("Last try did not work") and, at most once a day, as a notice;
    the log has the results server's reason. YUMRAM tries again after your next game.
  - Results are sent without layout spaces (the same content you see before you agree), so a PC with many games is no
    longer over the results server's size limit. A very large send goes in parts: the oldest games first, the rest
    with the next send. A game that does not pass the checks is left out on its own instead of stopping the whole
    send, and a game that stays on your PC (not from a game store's library and not a game YUMRAM knows) is named in
    the log.
- **Test builds always make way for the release.** Test builds now carry a version such as 5.29.0-r1 (About shows
  it), which counts as older than 5.29.0, so the update check offers and installs the release. Going back from a test
  build no longer holds the release back (from 5.28.9 or older, press Install and restart once).
- **The real-time file guard no longer checks YUMRAM's own update while it is unpacked.** It skips only the files
  YUMRAM itself has just checked against the signed fingerprint, and only while they are unchanged. A copy anywhere
  else, a changed file or a file added to the update folder is still checked.
- **Clearer messages when a change can't be made:**
  - Start without a prompt: "Windows refused" now appears only when Windows really said no; any other problem says
    "Could not set it up" with the reason. The log says "could not be repaired" when a repair did not work (it used to
    say "repaired").
  - Startup apps and Start later: "Windows refused the change" only when Windows really refused; any other problem
    says "Could not change it" with the reason.
- **Release files can be rebuilt exactly on the same kind of build machine.** Building the same version twice there
  gives the same files. A build on another kind of machine can differ.
- **Privacy: the results server's request logs are switched off.** Cloudflare's request logs for it were on until
  December 15, 2026 (00:33 UTC); they are off now and stay off, and older entries are deleted automatically by
  December 22 (see SHARED-DATA.md).
- **Thanks:** to Sir Penguin and fyuziekun on Discord - both are now in About > Thanks.

Not in this release: making a first full virus scan faster still (#59), and the VPN block across Fast Startup and
hibernate on a real PC. Both continue in a later update.

If YUMRAM helps you, a star on GitHub helps other people find it.
# YUMRAM 5.28.9 — A VPN block that holds, a faster virus scan

Correction, 23 December 2026: pings to IPv6 addresses can go past the VPN, see issue 158.

- **Fixed: after installing with the setup window, YUMRAM 5.28.8 did not open.** If that happened to you, install
  5.28.9; it fixes it.
- **VPN: when the server stops answering, YUMRAM says so within about 3 minutes, also in the tray, with Reconnect and
  Turn VPN off. With the kill switch on, nothing goes around the VPN until you choose** (#60). It used to keep saying
  "Connected" for up to 5 minutes.
- **VPN kill switch, sturdier** (#61): if YUMRAM's VPN part crashes or is ended (for example in Task Manager), the block
  on traffic outside the VPN stays in place and the VPN part starts again by itself. While Windows is running, only you
  end the block: Disconnect, Turn VPN off, or removing the tunnel. After the PC restarts the block is gone and your
  internet works as normal; the VPN stays off until you press Connect (or, on an open Wi-Fi, until "Connect by itself
  on open Wi-Fi" turns it on). The kill switch lets only YUMRAM's tunnel service through; on a few PCs where Windows
  doesn't link the VPN's packets to it, other programs can still send UDP to, and receive UDP from, the VPN server's
  own address and port.
- **Updating YUMRAM's VPN part takes one Windows prompt:** if the VPN part from an earlier version needs updating,
  YUMRAM asks Windows once (on Connect, or with "Update VPN and reconnect" when the server stops answering), and the
  block stays on while it updates.
- **Virus scan: a faster scan engine. In our whole-PC test it needed about 40% less time to check the same files, and
  found the same things.** A full scan on our test PC took about 1 h 30 min, down from about 2 h 45 min.
- **Virus scan: a full scan after the daily threat-database update no longer checks every file again - only against
  the new rules.**
- **Virus scan: zips with a cut-off table of contents are read** (#73). Such a zip opens in neither File Explorer nor
  .NET; the scanner now checks the files in it from the header in front of each one. It still counts as partly checked
  and is never remembered as clean.
- **Clearer wording for program lookups:** Settings, "Look it up" and What's on my PC name the service an answer comes
  from (Windows Package Manager, Pollinations, Wikipedia) and say that an automatic answer can be wrong. Looking up
  unknown programs online stays off unless you turn it on.
- **The right-click menu now says "Scan with YUMRAM"** on PCs where it still said "Scan with YUMRAM (ClamAV)" from an
  older version. YUMRAM corrects the name when it starts.
- **Uninstall removes the ad and tracker blocking from the hosts file also when another program has the file open for a
  moment.** Before, the block could stay behind without a word. If it still can't be removed, the uninstaller now says so
  and tells you how to remove it. Uninstall asks Windows for administrator rights once for all of its steps (the VPN,
  the ad and tracker blocking and YUMRAM's no-prompt task).
- **Windows' Settings > Apps shows YUMRAM's right version** (#71). After an update inside YUMRAM, Installed apps could
  still show the old version. YUMRAM's start, its launcher and Setup now keep it in step, also when the install folder
  is written in its short form, and the log says why when Windows refuses the change.
- **Memory goal: now set from your installed RAM and mode (16 GB: 6 / 8 / 10 GB). A goal you set yourself is kept (a goal still at the old default of 4 GB is set for you once).**
  Settings and the Overview show "Set for your 16 GB PC. You can change it any time." while YUMRAM sets it.
- **Games: one session per game.** When a game's starter hands over to the game, or a game runs several programs, it
  stays one session: no new session, no priority change and no RAM clean while you play. A game counts once it has run
  30 seconds, and it ends after it has been gone for 10 seconds.
- **Laptops: the charger and graphics-chip check during games works again** (it stopped in 5.28.8). A few seconds into
  a game YUMRAM checks whether the laptop runs on battery or on its built-in graphics chip, and Windows' power mode. If
  the check fails, YUMRAM tries once more and writes one line in its log.
- **Guard: YUMRAM's own updater is no longer shown as "Worth a look" while an update installs** (the check for it,
  added in 5.28.5, did not run), **and the real-time file check leaves YUMRAM's quarantine folder alone.**
- **Shared game results (only if you turn sharing on):** a few more numbers per game (memory freed by top-ups, free
  memory at the start, the highest graphics and committed memory use, whether YUMRAM raised the priority, the graphics
  check's result and Windows' power mode), the memory installed in the PC and the graphics chip games run on. A value
  YUMRAM could not measure is left out. A game YUMRAM recognised only because its program looks like a game, and a name
  with your user or PC name in it, are never shared. If you already share, YUMRAM asks you once to keep sharing with the
  new list, and turning sharing on in Settings always asks first. The results server gives nothing out; only combined
  numbers from 3 or more PCs are published, in YUMRAM's community file on GitHub. Games played before this update are
  shared only if they are on YUMRAM's list of known games; the others stay on your PC.
- **Shared game results now name a game only from a game store's library or YUMRAM's own list of known games.**
  Other programs YUMRAM treats as games (for example in a folder called Games) are still helped on your PC but are
  never shared.
- **Privacy and data: the two game-sharing switches are now one, "Share my game results".** One yes covers the games
  you play and your "Measure games" results, and a line under the switch says when YUMRAM last shared. Turning it off
  stops sending at once and drops what was not sent yet. If only one of the two old switches was on, sharing is off
  after the update and YUMRAM asks you once with the new text; nothing is sent until you say yes.
- **"See what is shared" is easy to read:** your PC, a table of your games (played, lowest free memory, hottest,
  top-ups), the "Measure games" frame rates and what is never shared, with every other number named in words. The
  exact text that is sent is still there, one click away, with a Copy button. The question before sharing looks the
  same.
- **"Use game results shared by other people" has no switch any more:** the weekly public file of game tips (nothing
  about you is sent) now follows "Check GitHub for a new YUMRAM". If you had turned it off, it stays off; Settings
  shows that, with a Turn on button. It never depended on sharing your own results, and YUMRAM's own measurements on
  your PC still come first.
- **Settings > Appearance:** Apply with a new theme asks to restart again (it stopped asking in 5.28.7). The page names
  a saved theme that shows after a restart, the cards sit in two columns with the picked one clearly marked, and the
  arrow keys move between them.
- **Themes:** Classic purple is now Lavender, with a new Lavender light; Crimson is a true deep red; OLED black is merged
  into Dark (already near-black); the taskbar and shortcut icons follow the new colours.
- **Every warning has its fix button:** turn on YUMRAM protection, turn on ransomware guard, open the browser's
  extensions page for a known-bad extension, connect the VPN on an open Wi-Fi, and restart as administrator where a
  step needs it.
- **Plain words:** update failures, reclaim rows, end-task questions, What's on my PC lookups, VPN start problems and
  windows that fail to open no longer show raw errors or process ids. What's on my PC uses the words of its own cards
  everywhere - the Show list, the status lines, the selected item and its details ("Not looked up yet", "Checking now",
  "Lookup finished"). The full details stay in the log. Report a problem also copies a plain-text report, with Wi-Fi
  network names left out.
- **Messages with the tray icon off are no longer lost:** they show inside YUMRAM, or when it comes back to the front.
- **Keyboard:** Esc closes the info and sharing windows; the Organize menu opens with the Menu key or Shift+F10, and
  there is an "Organize..." button.
- **YUMRAM does it itself:** the battery calibration advice needs no other program, and "Look for a driver in Windows
  Update" finds and installs a newer driver made for your graphics card through YUMRAM's Windows Update step.
- **Uninstall:** YUMRAM asks Windows for a restore point first and says in plain words when Windows can't make one. An
  uninstaller registered for your account only runs with your normal rights, and it keeps running if YUMRAM closes.
- **Repair VPN while its block is on:** when the free VPN needs a new key while the kill switch is on, Repair VPN gets
  one through the VPN itself. Everything else stays blocked meanwhile, and the old setup comes back if the new key
  doesn't connect. Then YUMRAM tells Cloudflare to forget the device it registered for that key, as soon as it can
  reach Cloudflare. The daily free-VPN check keeps trying, also when the free VPN was removed in the meantime.
- **Small screens, keyboard and screen readers** (#74): every page and window fits a 1366 x 768 laptop and a
  1920 x 1080 screen at 150 %, also at YUMRAM's smallest window size. The narrow sidebar's buttons keep their icons;
  What's on my PC, Advanced startup inventory, Find duplicates and Per-game CPU profiles fit with their columns, details
  and search box; the Overview cards, the Updates title and the Stability test buttons fit. What's on my PC's summary
  cards and the sidebar's "still working" line work with Tab, Enter and Space. Tick boxes, those cards and the Security
  cards show a clear focus ring. Screen readers read the row's name on the tick boxes in Disk cleanup, Updates and
  Leftovers, and the mini bar's hide button has a name. The status line at the bottom shows at most two lines, with the
  full text on hover. The Overview's free RAM, CPU speed and free disk space shrink to fit a narrow card instead of
  being cut off. Every button, box and card has a name screen readers read, What's on my PC's summary cards included.

Not in this release: making a first full virus scan faster still (#59). That work continues in a later update.

## Known issues

- **Full virus scan on PCs with many files still takes over an hour on a typical PC.** Quick scans and scans of a
  single folder check far fewer files and finish much sooner. Faster full scans continue in a later update (#59).

# YUMRAM 5.28.8 — A VPN that repairs itself, clearer pages, more games found

Correction, 23 December 2026: pings to IPv6 addresses can go past the VPN, see issue 158.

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
# YUMRAM 5.28.7 — Updates that start, a lighter virus scan, our own stability and VPN checks

- **Update all and Update work again** (#43) when YUMRAM starts without the Windows prompt: that copy could not find
  winget for the update step. winget is found the same way everywhere, and as administrator only Microsoft's signed
  App Installer copy is used. An update that can't start shows a yellow notice for 7 seconds and is logged.
- **Whole-PC virus scans use far less memory** (#35): .NET's pattern search kept every searched file's text, so a
  whole-PC scan grew to 3-6 GB; that text is now dropped. Freed memory is handed back during the scan when it really
  grew, so the peak on the 30 biggest program files fell from 1,360 MB to about 750 MB. What is found is unchanged.
- **Fewer false alarms on text files** (#35), three weak rules switched off; test-virus and other real finds in text
  files still count.
- **Stability test, all our own** (#44): a graphics card test and 15-minute / 1-hour runs, with no outside program. A
  graphics driver reset fails the test, a card that overruns its time is told apart from Stop, and Stop keeps the
  finished parts.
- **Security** (#45): the Antivirus and VPN rows count YUMRAM's own protection and say which part is off; the master
  switch off is fully off.
- **Recycle Bin** (#46): nothing is deleted for good while saying "moved"; paths of 260+ characters and drive letters
  that point to a folder are left alone; Windows' "Access Denied" box no longer appears, and as administrator a locked
  leftover folder is unlocked and moved.
- **VPN** (#47, #52): YUMRAM's own connection and leak check (no third-party test website); no false IPv6 or DNS leak with YUMRAM's
  own VPN, and your own provider's DNS always counts. Adding a tunnel works again (a check of the tunnel service's
  permissions failed on every PC), and the free VPN repairs itself when its server doesn't answer.
- **Find duplicates is back** (#48) in its own window: it never keeps only the Windows.old copy, skips launchers and
  unpacked programs, never skips a searched folder as a program, and hard links (which free nothing) are not offered.
- **Disk cleanup** (#49): header buttons move under the title when the window is narrow; on/off settings are switches.
- **Play with YUMRAM** (#50): the desktop shortcut swap only takes the game's own shortcut (same program and
  arguments), keeps it when the game is renamed, and puts the original back.
- **Uninstaller: Look it up** (#51) opens a window that says what a program is; closing it never waits, and Chrome and
  the Visual C++ 2015-2022 runtimes find their right entry.
- **Games** (#53): Steam, Epic and Xbox games are noticed (launchers and mod tools are not games). Sharing how your
  games run is optional, has its own switch in Settings > Privacy and data, and is off by default.
- **Shared results stay private**: shared game and benchmark results go only to YUMRAM's own results server (Share no
  longer opens a public GitHub page); sharing is off unless you turn it on, and the public file lists only combined
  numbers from 3 or more PCs.
- **Easier to use**: buttons look like buttons, a cleaner check mark, shorter Disk cleanup labels, and a theme only
  asks to restart when it is new (#52).
- **Tests** pass on GitHub again (six checks assumed a normal user and long folder names).
# YUMRAM 5.28.6 — A full bug sweep: cleanup, VPN, updates and uninstall

A usability review went through every page and found 42 problems (GitHub #37-#41); all are fixed.

- **Disk cleanup never loses your old installers** (#37): old installers went to the Recycle Bin and were then emptied
  with it in the same clean. The Recycle Bin is now emptied first. Program updates that need administrator are matched
  again, Stop no longer starts queued Windows Update installs, the shredder is honest about OneDrive (online-only)
  files and links, and the Windows tools and keyboard links say what they do.
- **VPN on open Wi-Fi** (#38): once you turn the VPN off on a network it stays off there; a server that doesn't answer
  is tried once more after 2 minutes, then left with one notice instead of reconnecting over and over. Connecting on
  its own no longer freezes the window for 15 s. Tailscale and ZeroTier are shown as private networks, not as
  "Protected by your VPN".
- **Security page** (#38): Simple-view buttons that did nothing (Choose an antivirus, Second-opinion scanners) work,
  the Ransomware guard line shows again, a low-risk find no longer turns the banner red, and moving a find to
  quarantine or checking it with VirusTotal runs in the background (big finds froze the window). Errors are in plain
  words.
- **Go back to the previous version** (#39): a new button in About. A version you went back from is not installed again
  until you press Install.
- **Uninstalling YUMRAM is complete** (#39): the "Scan with YUMRAM" and "Shred with YUMRAM" right-click entries and the
  game shortcuts YUMRAM made are removed, the update and leftover files go too, and a running YUMRAM is closed first
  (nothing is removed while it still runs).
- **Updates are safer** (#39): Setup, the updater and going back share one list of program files, so your data is never
  copied into (or restored from) the backup of the old version. If Windows security stops the new launcher, YUMRAM
  stays open on the old version, says so and counts a failed try. Setup refuses OneDrive folders. The "settings file
  was damaged" notice is kept until it has been shown.
- **Settings asks before losing changes** (#41): leaving Settings with changes you didn't apply asks again (an error
  had silently skipped the question).
- **Health, Overview and Diagnostics** (#40): "Mark as known" works in Simple view, the Diagnostics test buttons start
  the first time, the memory goal can't be set above your RAM, "Virus scan done recently" is no longer Good when the
  scan found threats, the "Play with YUMRAM" shortcut tells you when YUMRAM is in the tray, and the after-game report
  has a real graphics reading.
- **Easier to read** (#40): faint text reaches 4.5:1 contrast in all 25 themes; the Overview ring words fit.
- **Nothing waits for ever** (#35): the Windows Update check gives up after 90 seconds with a plain message (it had no
  time limit and could keep the Updates page and the health check waiting).
- **Tests** (#35): UpdatesTest and StartupInventoryTest no longer depend on the internet or slow Windows answers (13 s ->
  4 s and 21 s -> 7 s), so they can't fail a release build again.

# YUMRAM 5.28.5 — Far fewer false virus alarms, and a bug sweep

- **Far fewer false alarms in virus scans** (user: "our virus scanner said found 100 so virus which is incorrect"):
  every one of the 102 finds on a clean PC was checked by hand, and the scanner was fixed for each kind. Five rules that
  matched ordinary files (RAR game packs mentioning ".js", compressed programs, words like "index.html", Tor's state
  file) are switched off. A pattern rule or a heuristic guess alone no longer counts against a program its maker
  validly signed (Chrome, Overwolf, GPU-Z, ASUS, HidHide's updater). Copies of YUMRAM's own virus database, YUMRAM's
  own test files and library files such as `node_modules\...\Iterator.zip.js` are not reported. Known-malware
  fingerprints always count, wherever the file is. Every find that is not counted is listed in the scan report with why.
- **Check with VirusTotal**: every file a scan flags has a "Check with VirusTotal" button that opens that file's page on
  VirusTotal (about 70 antivirus programs) in one click - no account. Only the file's SHA-256 fingerprint is sent, never
  the file. Optional: with your own free VirusTotal key (Settings > Privacy and data) YUMRAM asks VirusTotal by itself
  after each scan and takes false alarms off the list.
- **No frozen window**: connecting or disconnecting the VPN, Install and restart, Settings > Apply and Restart File
  Explorer now run in the background.
- **Program updates can't hang forever**: a 30-minute limit per update and a Stop button on the progress bar. Store apps
  Windows refuses to remove say why straight away.
- **Recycle Bin honesty**: leftovers and old installers on a drive without a Recycle Bin (USB sticks, network drives, or
  a bin that is off or too small) are left alone with the reason, instead of being deleted for good while YUMRAM said
  "moved to the Recycle Bin".
- **Your settings are never silently reset**: a damaged settings file is kept as config.damaged-<time>.json and you are
  told, instead of being overwritten with defaults.
- **Uninstall leftovers**: "Safe to remove" holds only what is clearly the program's; registry settings and ProgramData
  folders that may hold your files are under "Check first". The window no longer fails to open when one group is empty.
- **VPN not working is shown**: a tunnel that is on but whose server stopped answering shows "VPN not working" with a
  "Turn off VPN" button, instead of "You're protected".
- **Opening YUMRAM from the tray or a shortcut** shows the running window before any administrator prompt; saying no
  to Windows opens YUMRAM without administrator instead of an error.
- **Safety fixes**: the file shredder only unlinks a folder link (junction) and never shreds what it points to; a
  crafted .tar file can no longer make a scan spin forever; the update folder in Temp has a random name and a planted
  link there can't empty another folder; a free-space wipe is refused on USB sticks and memory cards (flash only wears
  out); a failed DNS change never clears the undo record of an earlier change.
- **Updates**: no endless restart loop when YUMRAM sits in a OneDrive folder - a version that failed to install twice is
  not tried again. Uninstall also removes YUMRAM's new update and VirusTotal files.

# YUMRAM 5.28.4 — Much faster virus scans

- **Right-click menu cleaner** (Startup page > Right-click menu): everything programs add when you right-click a file,
  a folder or the desktop - Git, Notepad++, NVIDIA, antivirus scanners, Store apps - in one list, with what it is and
  who made it. Turn off what you never use: only your account changes, no administrator prompt, nothing is deleted,
  and Turn on puts it back exactly. Leftovers of removed programs are pointed out. Windows' own entries are not listed.
- **Ad and tracker blocking** (VPN page): one switch blocks about 10,000 known ad and tracking sites in every
  browser and app, through Windows' hosts file - no extension, no account. Two compact, hand-checked lists (Peter
  Lowe's and AdAway) keep lookups fast; sites Windows, updates and the VPN need are never blocked. Windows asks for
  administrator permission; Turn off (or uninstalling YUMRAM) removes exactly YUMRAM's lines.
- **Startup impact per program** (Startup page): a new column says how much each startup program costs when you sign
  in - High, Medium or Low, from the processor time and data it used in the first 90 seconds (Task Manager's own
  thresholds), averaged over your last 5 sign-ins. Hover it for the numbers. Measured only when YUMRAM starts with
  Windows; nothing is sent anywhere.
- **New files are checked the moment they arrive** (GitHub #11): programs, scripts, installers, disk images and
  archives that land in Downloads, on the desktop, in temporary folders, the Public folder or the Startup folders are
  scanned by YUMRAM's full scanner about 2 seconds after they finish writing - before you open them. Known malware goes
  straight to quarantine (you can put it back); anything else the scanner finds shows up in Guard with a Quarantine
  button. On by default ("Check new files as they arrive" on the Security page), costs nothing while no files arrive,
  frees its memory after 10 quiet minutes and waits while you play.
- **Quick scan works again** (broken since 5.27.8): starting a Quick scan, a scan of one folder (also from the right-click
  menu) or a Full scan on a PC with one drive stopped at once with "The property 'Count' cannot be found" - nothing
  was scanned. Found by the full UI test; `Tests\ScanStartTest.ps1` now starts all three the way the app does.
- **Malware blocking for older free VPNs**: a free VPN set up before 5.27.9 gets a "Turn on malware blocking" button on
  the VPN page. The old setup stays in place until the new one is installed, so saying no to Windows changes nothing.
- **Wipe free space** (Disk cleanup): overwrites a hard drive's free space with Windows' own tool, so files deleted
  earlier can't be recovered either (like CCleaner Drive Wiper and Eraser). Says how long it takes, can be stopped and
  cleans up after itself. Not offered on SSDs, where Windows already erases deleted files and a wipe only wears the drive.
- **Empty lists explain themselves**: an empty list on 13 pages now says what fills it there and which button to press
  (e.g. "No updates listed - press Check again") instead of one shared note.
- **Signed threat database** (GitHub #11): the daily build signs the database with its own key and YUMRAM checks the
  signature, the SHA-256 and the build time before installing; an older database is never installed over a newer one,
  and once a signed database has been seen an unsigned one is refused. (Signing starts once the build key is set up.)
- **One scan at a time**: starting a scan while another was still stopping renamed the running scan and cleared its
  finds; now it says "A scan is still running" and leaves the running scan alone.
- **A restore point before a driver or firmware update** (like IObit Driver Booster): the Updates page asks Windows
  for one before it installs, so a bad driver can be undone with System Restore. It never blocks the install; the result
  says whether one was made (Windows makes at most one a day, and none when System Restore is off).
- **New Settings, About and Diagnostics pages** (user: "needs whole redesign"; compared with Windows 11 Settings,
  PowerToys, Chrome, Firefox, VS Code, Malwarebytes, CCleaner 7, Bitdefender, Discord, Steam, Spotify, Reliability
  Monitor, HWiNFO, WhoCrashed, OCCT and IObit Advanced SystemCare, Driver Booster and Uninstaller):
  - Settings: a sidebar with icons, each page in titled groups, On/Off switches instead of tick boxes, wider spacing and
    a footer that stays put; every setting, search and Reset work as before. Fixed the garbled "Play with YUMRAM…".
  - About: name, version and update status together with one "Check for updates" button; large links for What's new
    (new: the release notes), Report a problem, Privacy policy and Project page; privacy switches one per line; the
    Ctrl+number list showed the wrong pages (Security, Updates…) - it now shows what each key really opens.
  - Diagnostics: a status line in words and colour, tiles with icons, real tabs, friendly empty lists, each graph with
    its value now in big next to its name, and each test showing how long it takes and how hard it works the PC.
- **Scans use several processor cores** (user: "can we make full scan fast"): the folder walk feeds up to 8 workers
  (one core left free, below-normal priority so the PC stays usable; big files one at a time). Program Files\Common
  Files with the full rule set: 39.9 s on one core, 7.9 s now; the 150-program check went from 37.8 s to 8.7 s.
- **Clean files are remembered**: a file found clean is not read again until it changes (path, size, change and creation
  time), the threat database is updated or YUMRAM is updated - the second full scan mostly reads what is new. Files only
  partly checked (time or archive limits) are never remembered. 8 bytes per file in scan-clean.bin.
- **Each file is checked about 2.6x faster** (GitHub #11; found by the new speed check, `Tools\Measure-ScanSpeed.ps1`):
  - regex rules made of alternatives (`(a|b)\.zip`) used to run over every whole file - 60% of the time, and 1 file in
    6 ran out of the regex time budget and was only partly checked; now each alternative is an anchor (150 -> 8 regexes
    run everywhere) and 1 file in 4,000 runs out of time;
  - only rules whose strings were found are evaluated (was: all ~6,000 for every file); section hashes are worked out
    once per file; 2-3 byte pieces are looked up by two bytes, not one;
  - YARA's `{,n}` ("0 to n times") was read by .NET as the text "{,n}" - those rules could never match; fixed.
  - 1,000 Windows and Program Files files with every rule on: 177 s -> 68 s, identical findings; 4,000 files from
    System32 and Program Files: 358 s on one worker before, 206 s now, 43 s with 8 workers (8x), 16 s on a repeat scan.
    Method and numbers: `Docs\SCAN-BENCHMARK.md`.
- **The scanned-file count could come out too low** with several workers (35 of 41 under load); fixed.
- **Less memory while scanning**: a regex checked near its anchor turned the whole file into text three times (150 MB
  more for a 30 MB program, several at once with 8 workers); now only the few KB around the anchor are. And .NET kept
  the freed blocks of big files after a scan (YUMRAM stayed 1.25 GB bigger); they are handed back when a scan ends
  (0.6 GB). While a scan reads big files with 8 workers it can still use about 1.2 GB.
- **Fewer files only partly checked, and none silently**: a regex that hit its 250 ms limit gave up quietly and the
  file was counted - and remembered - as clean; it is now "partly checked". The cause was mostly size, not runaway
  regexes: over a whole big file a plain regex needs longer, so text over 1 million characters gets 4 s. Regexes near
  their anchor use windows up to the 1,000-spot cap (was: over 64 spots meant the whole file). The per-file budget
  counts the scan thread's own processor time, so a busy PC (8 workers) is not cut short sooner.
- **Switched-off rules cost nothing**: their anchor-less regexes still ran on every file (PoetRat_Python alone: 53 s on
  4,000 files) - now skipped, unless another rule names the switched-off one.
- **Three false alarms switched off** (found by the speed check on this PC): "Warp"/"WarpStrings" flagged Java's Welsh
  locale data (the word "wyle"), "Cerberus" flagged DTS's signed audio driver (the word "cerberus"). New
  `Core\Rules\yumram-false-alarms.txt`: read at every start and merged by the daily database build, which now also
  checks Java archives (.jar) on its clean machine.- **Start later can no longer strand or elevate an app** (GitHub #25):
  - the record (with Windows' exact previous StartupApproved bytes, and the program's signer or SHA-256) is saved,
    read back and swapped in atomically *before* the Windows entry is switched off; if Windows refuses, it is taken back;
  - "Start normally" restores those exact bytes; a damaged list falls back to the copy from the last good save;
  - a YUMRAM that starts more than 8 minutes after sign-in still opens the apps (once per sign-in - a restart does not
    open them twice);
  - turning off "Start YUMRAM with Windows", and uninstalling YUMRAM, put every delayed app back to normal startup;
  - before opening, the startup entry must still have the same command and the program the same signer (or hash),
    otherwise the app is given back to Windows instead;
  - an elevated YUMRAM opens the apps with the desktop user's normal token (CreateProcessWithTokenW from Explorer's
    token), never its own administrator token; if that is not possible, the app goes back to Windows.
  - Tests\StartLaterSafetyTest.ps1 covers all of the above.
- **Services stopped for a moment are always started again** (GitHub #24): a recovery journal (state.json, written
  atomically) keeps one entry per service - when it was stopped, its start type then and the Windows boot. Recovery runs
  in the YUMRAM that keeps running (after the administrator relaunch), not the short-lived first instance that used to
  use the record up without rights; each entry is removed only once its service runs again, failures stay for the next
  try ("needs administrator rights"). A service that is gone, already running, disabled, reconfigured since, or from
  before a restart is left as it is. The file is treated as untrusted (size, names, duplicates, 64 entries max).
  Tests\ServiceRecoveryTest.ps1.
- **Installer and updater unpack safely and upgrade all-or-nothing** (GitHub #17): new Launcher\SafeZip.cs, used by
  YUMRAM-Setup.exe, YUMRAM.exe and the in-app updater. Every entry is checked before anything is written (no rooted,
  drive, UNC or device paths, no "..", no ":" streams, no reserved names, no control/invalid characters, no trailing
  dot/space, no duplicates or case/file-folder clashes; limits on count, size, ratio, depth and path length) and the
  containment check uses a trailing separator (the old prefix check let "...\YUMRAM-backup\x" pass as inside
  "...\YUMRAM"). Setup unpacks into a fresh folder, checks VERSION and the main files, builds the backup as
  .previous-new before replacing .previous, then copies in; if copying fails the old version is put back. Links /
  junctions in the way are refused. Tests\InstallerSafetyTest.ps1 (unsafe names, collisions, junction, zip bomb, an
  upgrade keeping user data, a locked file rolling back).
- **Quarantine moves only the exact file that was found, and survives being interrupted** (GitHub #15, part 1): every
  scan find carries the SHA-256 of the bytes the rules checked, the file's identity (volume + file ID) and size; a file
  that changes while it is read is marked "changed during scan" (never remembered as clean, counted in the scan log).
  Quarantine (Core\ScanEngine.cs FileVault) opens the file once, proves it is that file with that hash, and moves the
  open file - a file replaced or edited since the scan is left alone with "scan again". Across drives it copies from the
  same handle, flushes, re-hashes, and only then deletes the original. index.json is journaled (Prepared / Done /
  Restoring / Deleting), written via temp file + read-back + replace with a .bak; an interrupted step is settled on the
  next look, a payload without a record shows as "recovered" (delete button) instead of vanishing, and a damaged index
  is read from its backup. Put back and delete check the stored hash first; put back never overwrites. Links are not
  quarantined. Tests\QuarantineSafetyTest.ps1.
- **The scan covers hidden data streams and says what it did not read** (GitHub #15, part 2): NTFS alternate data
  streams ("file.txt:hidden") are scanned on their own (Mark-of-the-Web is metadata and skipped); a find there is
  quarantined as that stream only - copied out, checked against the scan's hash, then removed - and put back as a
  separate "<file>.<stream>.restored" file, never written into the file. Junctions and file links are no longer
  followed (they could read outside what you chose to scan; OneDrive folders are real folders and are still scanned);
  online-only cloud files are not opened (that would download them). A damaged archive or disk image is "not read in
  full" and never remembered as clean. Quarantined files get their own permissions: you can read and delete them, not
  run or change them (a program that takes the permissions back is still caught by the hash check). The scan log counts
  streams checked, links not followed and online-only files. Tests\ScanCoverageTest.ps1.
- **Ransomware guard fails safe** (GitHub #18): each folder's watcher now reports lost changes (buffer overflow or
  errors): the folder shows as degraded on the Security page, the watcher is rebuilt with growing pauses, and the decoys
  are re-checked - a decoy renamed while changes were lost is still an alarm instead of being quietly put back. A program
  is paused only when Windows' Restart Manager says it holds the affected file - never for being "the busiest writer"
  (now only named as a suspect, nothing paused). Every incident is tied to the process ID and its start time, re-checked
  before pause, resume and end, so a recycled ID is never touched. Every pause is a 2-minute lease: the program carries
  on by itself unless you choose End - enforced by the guard's timer, on close (YUMRAM now stops the guard when it
  exits), by a separate watchdog (Core\RansomWatchdog.ps1) if YUMRAM crashes, and from the lease file at the next start.
  A temp file or download finishing into its real name (dropping an extension) no longer counts toward a rename burst
  (a git-style checkout raised a false alarm). End now quarantines only the exact program file that was running at the alarm (SHA-256 and file ID
  read right after the pause, then #15's verified move); a file replaced since then, or one that could not be read, is
  left alone with "scan it". Tests\RansomGuardFailSafeTest.ps1.
- **"Start without asking" no longer runs files other programs can change** (GitHub #16, part 1): the no-prompt task
  ran App\YUMRAM.ps1 from the user's own (user-writable) YUMRAM folder as administrator, so any program running as the
  user could change those files and get administrator through it. Now:
  - Setup (one Windows prompt) copies only the program files to an admin-only folder,
    Program Files\BMJ Software\YUMRAM NoPrompt\<user SID>. The folder has explicit, non-inherited permissions (SYSTEM
    and Administrators full control, Users read/run), which are read back after they are set. Settings, logs and data
    stay in the user's folder (install-root.txt); no code is loaded from there.
  - The task runs `cmd.exe /d` on the copy's start.cmd. This clears what a program running as the user could plant to
    load code into the administrator PowerShell (.NET profiler/loader variables, PSModulePath, PATH, Temp, COMSPEC,
    the Windows folder names, the compatibility layer), then starts the copy. The copy keeps Temp in its own folder,
    so its helper scripts are admin-only too.
  - Before every no-prompt start, YUMRAM checks the task's program, arguments, folder, account, sign-in type, run
    level, triggers, on/off state and permissions, plus the copy's folder and file permissions, start file, owner
    folder and version. Anything different is not started: Windows asks once instead, and that administrator start
    repairs it. The old task (5.28.3 and earlier) is replaced automatically at its next start.
  - The task's permissions are set to owner Administrators, with the account allowed only to read and run it.
  - In-app updates refresh the copy from the downloaded, signature-checked package (in the copy's admin-only Temp),
    then update the user's folder and restart the copy (YUMRAM.exe `--restart-root`). A YUMRAM changed another way
    no longer matches, so the copy hands over and Windows asks once.
  - Uninstall removes the task and the copy.
  - When YUMRAM runs as administrator, a program registered for this account only gets its uninstaller started with
    the account's normal rights. Any other uninstaller must have a valid signature that matches its listed publisher
    (Windows' msiexec/rundll32 count as matching), otherwise the Uninstaller page shows the file and signer and asks first.
  - winget is also found in Program Files when PATH is limited.
  - Tests\NoPromptSafetyTest.ps1 has two parts. The normal-user part (also on GitHub) covers the permission rules, the
    start file (really run with planted variables), the program/data split, refusals, the update path and uninstaller
    trust. The `-Elevated` part, run on a real PC as administrator, covers setup and read-back, a normal-rights process
    failing to change the task or the copy, every task and copy field tampered one at a time and refused, and removal.
  - Part 2 (below) moves the per-feature administrator scripts to one fixed, hash-checked helper; signing it is #9.
- **Every administrator change runs fixed, checked code** (GitHub #16, part 2): Windows Update installs, WinGet
  updates, the Defender boost and DNS changes used to write a small script to TEMP and run it as administrator - a
  script any program running as you could swap while Windows' prompt was open. They now run one fixed helper shipped
  with YUMRAM (Core\Admin\SystemAdmin.ps1) through the same hash-checked start as the VPN helper (read once, SHA-256
  checked, exactly those bytes run). The helper checks every entry again (update IDs, package IDs, sources, versions,
  Defender settings and values, rule GUIDs, IP addresses), runs WinGet only from Windows' App Installer folder with
  Microsoft's signature (a program path passed in is no longer used), writes nothing into your TEMP, and puts its
  result in an admin-only folder (ProgramData\YUMRAM\Results, readable by you). Without administrator rights it
  refuses to work in folders it cannot secure. Uninstall removes those folders. Signing the helpers with a code-signing
  certificate is part of #9. Tests\SystemAdminHelperTest.ps1.
- **An update is installed exactly as it was checked** (GitHub #9): the download was checked against the signed
  manifest, but the unpacked files then sat in TEMP until installing, where another program running as you could swap
  one. Now the SHA-256 of every file is read from the verified download itself and compared with what was unpacked; the
  new YUMRAM.exe is checked and held open until it starts; and it checks every file again right before installing and
  again after copying. A file changed, missing or added in between stops the update and keeps (or puts back) the
  current version. SECURITY.md now describes the signed manifest, the real update-check interval (about every 15
  minutes, can be turned off) and how the two update keys are kept, rotated and replaced. Code signing with a
  certificate is still open in #9. Tests\Release510UpdateTest.ps1.
- **Threat database updates are all or nothing** (GitHub #11): a new database used to be copied over the old one file
  by file, so an update that stopped halfway (power cut, full disk, a file in use) could leave half a database. Now the
  whole new database is checked first - only YUMRAM's file names, exactly the files its manifest lists, every rule and
  hash file loads in YUMRAM's scanner - then swapped in as one folder. The one in use stays untouched until then and is
  kept as the last known good copy (threat-db.previous); an update cut off in the middle of the swap is undone at the
  next start. The database's sources and licences stay in its manifest. Tests\ThreatDbInstallTest.ps1 (failure
  injection: bad, incomplete, unloadable, interrupted).
- **A scan says exactly what it covered** (GitHub #11): the report ends with one line that puts every file in a group -
  clean, with a find, partly checked, unreadable, skipped, excluded - and also counts the rules the scanner cannot run.
  "Partly checked" (very large or damaged archives, unreadable parts, the rule time limit) is never counted as clean,
  and the finish message names it. Tests\ScanCoverageTest.ps1.
- **YUMRAM says plainly what protects you** (GitHub #11): a new page, Docs/PROTECTION.md, says what the scanner,
  program watcher, ransomware guard, quarantine and free VPN do and do not do (no blocking before a file runs, so keep
  Microsoft Defender on; the VPN is not anonymity and has no country choice or split tunnelling), how a scan reports its
  coverage, how the threat database is installed, and why real-time blocking (WESP, an AMSI provider, a minifilter)
  waits for code signing (#9) and Microsoft's antivirus programme. The README no longer says ClamAV is built in.
- **A ransomware guard that is not running says so** (GitHub #11): switched on but not running used to show nothing on
  the Security page; it now says "starting", "runs in your other YUMRAM window", or that it could not start and why
  (it tries again every 10 minutes). `yumram.cmd status` reports the threat database version, age and last good copy,
  the last scan and whether the guard is on.
- **The VPN says "Connected" only while the server answers** (GitHub #11): a tunnel used to show Connected whenever its
  Windows service ran, even when the VPN server had stopped answering - and with the kill switch on, the PC then had no
  internet at all. YUMRAM's engine records the server's last answer every 3 s; no answer for 5 minutes (or none a minute
  after connecting) now shows "No answer" with what to do, and a fresh connection shows "Connecting". Tests\VpnTest.ps1.
- **Microsoft Defender and Windows Security Center stay intact** (GitHub #11): a new test checks the shipped code never
  switches a Defender protection off or adds an exclusion, only reads Windows Security Center (registering there would
  make Windows turn Defender off), and that no text claims real-time antivirus protection, anonymity or a country choice
  YUMRAM does not offer. Tests\ProtectionClaimsTest.ps1.
- **The Diagnostics button in the sidebar works** (GitHub #10 follow-up): the new Diagnostics button was not in the main
  window's control list, so clicking it did nothing. Tests\IdentifyAndAdviceTest.ps1 checks every sidebar button.
- **VPN setup as administrator runs only checked, fixed code** (GitHub #14):
  - **Fixed helper:** adding or removing a tunnel used to write a generated PowerShell script to TEMP and run it as
    administrator. It also compiled the tunnel service from the program folder, and staged the config (private key
    included) as plain text in TEMP. All of that is now one fixed helper, `Core\Admin\VpnAdmin.ps1`, started through
    `Start-YumVerifiedAdminScript` (Core\Elevation.ps1). The administrator PowerShell reads the helper once, checks its
    SHA-256 against the hash taken before Windows asked, and runs exactly those bytes. A helper changed in between
    exits with 87 and does nothing. Parameters travel as base64 JSON, and PSModulePath is reset to Windows' own.
  - **Prebuilt engine:** `YumTunnel.exe` is built with the release (`Tools\Build-VpnEngine.ps1` writes
    Core\YumTunnel.exe and Core\YumTunnel.source-sha256.txt) and is no longer compiled as administrator, which also
    closes the compiler's temp-file race in the user's TEMP. It is copied into the admin-only folder and used only if
    its SHA-256 there matches. The old version is kept as YumTunnel.previous.exe until the swap is done.
  - **Sealed config:** the config goes to the helper sealed for this Windows account (DPAPI with a one-time 32-byte
    key), with its SHA-256, in a staging folder limited to this account, SYSTEM and administrators. The helper unseals
    it in memory and refuses it if the hash differs. The free VPN's config now stays in memory and is never written to
    a file. Plain-text configs and scripts left in TEMP by earlier versions are removed. The administrator helper never
    deletes anything in the user's folders, since that could be redirected; YUMRAM deletes the sealed file itself.
  - **Strict config check:** `Test-YumWgConfigText` is the same text in Core\WireGuard.ps1 (before the prompt) and
    in the helper (on the exact text installed), and a test fails if they differ. It allows only the settings both
    engines understand: PrivateKey, ListenPort, Address, DNS, MTU, PublicKey, PresharedKey, AllowedIPs, Endpoint and
    PersistentKeepalive. Each value must be valid (keys, CIDRs, IPs or DNS search domains, host:port, port and MTU
    ranges). It refuses PreUp/PostUp/PreDown/PostDown, unknown settings or sections, duplicates, a second [Interface],
    configs over 64 KB and binary data. Tunnel names must match WireGuard's `[A-Za-z0-9_=+.-]{1,32}`.
  - **Folders:** every folder the helper writes (ProgramData\YUMRAM, \Vpn, \VpnStatus, \WireGuard) is made
    admin-owned with explicit, non-inherited rights, then read back. Any user can create folders in ProgramData, so a
    folder made by someone else first is taken over: links in it are removed, never followed, and items not owned by
    administrators are given to Administrators with only the folder's rights.
  - **Driver and app:** the driver is downloaded from a fixed address (no longer a parameter) into the admin-only
    folder and checked for WireGuard LLC's signature there. The WireGuard app is run as administrator only from Program
    Files and with WireGuard LLC's signature. Folders come from Windows, not environment variables, and tools run by
    full path.
  - **Service:** it is created with `obj= LocalSystem` set explicitly (adapter creation and the kill switch's firewall
    filters need it; WireGuard's own tunnel services run the same way) and a properly quoted program path. Its rights
    are set fresh: this account may only query, start and stop it. The program path, account, rights and registry key
    rights are read back.
  - **Results:** the helper reports into the admin-only status folder. If it writes no report, the page says why
    (changed helper, folder that could not be made safe).
  - **Uninstall:** YUMRAM.exe removes the VPN folders with `rd /s /q`, which deletes a folder link without going into it.
  - Tests\VpnAdminSafetyTest.ps1 has two parts. The normal-user part covers the helper's contents, the config check
    (19 bad configs refused, the same text in both places), sealed transfer (no plain key, hash or swap refused,
    one-time key needed), the hash-checked start (parameters arrive exactly, a changed helper is not run), service
    rights rules, the prebuilt engine matching its source, and the wiring. The `-Elevated` part (run as administrator, not yet run at this commit) uses test folders and
    a test service: a trap set up by a normal-rights program is defused, a normal-rights program cannot change
    anything, and the service reads back correctly with tampering caught.
  - Still open in #14: Authenticode signing of YumTunnel.exe and the helper (needs #9); a less privileged service
    account than LocalSystem was not adopted (not measured as workable for adapter and filter creation).
- **Uninstall: what a program left behind opens in its own window** (tester feedback: "I thought it was part of the app
  description"; researched against Revo, IObit, Geek Uninstaller, Advanced Uninstaller PRO, BCUninstaller, Wise, HiBit,
  AppCleaner and Pearcleaner - most give leftovers their own step):
  - Right after an uninstall, only when something needs your decision, *What X left behind* opens - the same window as
    Disk cleanup's leftovers. When the tick box already removed everything safe, one line says so and nothing opens.
  - Two labelled groups with their size, like BCUninstaller and Pearcleaner: **Safe to remove** (ticked) and **Check
    first - may hold your settings, saves or files**. A row keeps its group when you tick or untick it.
  - No extra "Remove N leftovers?" question for safe items: folders go to the Recycle Bin and entries are backed up, so
    it can be undone (Nielsen Norman Group: confirm only what matters). Ticked *Check first* items are asked about by name.
  - **Leftovers of removed programs** is now also a link at the top of the Uninstall page (the list of all leftovers,
    also ones removed without YUMRAM). The "not administrator" note there is shorter, with the details in its tooltip.
- **Uninstall: one tick box removes the safe leftovers; the old-leftovers scan moved to Disk cleanup** (GitHub #21):
  - The uninstall question has **Also remove the safe leftovers it leaves behind**, on by default and only for this
    uninstall (UI\Xaml\ConfirmOption.xaml, `Show-YumConfirmOption`). Nothing extra happens until Windows no longer lists
    the program; the background job checks that once more before removing anything. If the uninstaller is cancelled or
    fails, or the program is still registered, nothing is cleaned.
  - Removed automatically (`Set-YumLeftoverAutoFlags`): only what is clearly the program's and holds nothing personal.
    That is its folder inside Program Files or AppData\Local\Programs, its Start menu folder and shortcuts, its tasks
    and start-with-Windows entries, and its installed-programs entry. Program folders are looked into first
    (`Get-YumFolderPersonalHint`). Saves, office documents, password databases or a Saves/Screenshots folder mean
    "not ticked, look first". Pictures, music, text or archives, or too many files to judge, mean "ticked but not
    automatic".
  - Always left for review: AppData/ProgramData settings folders, registry settings, top-of-drive and shared folders.
    The panel says what was removed, what was skipped and why, and lists the rest for a decision.
  - Every removal, automatic or ticked by hand, checks each item again first (`Get-YumLeftoverRecheckProblem`). An
    item is skipped and reported as not removed if it has become a link, is a protected folder, or an installed
    program now uses it, or a program runs from it. Locked and refused items were already reported that way.
    Folders and shortcuts still go to the Recycle Bin, and registry entries, tasks and startup values are still backed up.
  - **Leftovers of removed programs** is now in Disk cleanup (header button, UI\Xaml\Leftovers.xaml). Its list can be
    sorted by location, type, program and size. The scan runs only when you start it, never in the weekly automatic
    clean. The Uninstaller page no longer has its own copy.
  - Tests\LeftoverCleanupTest.ps1: which leftovers are automatic, the re-check (a junction made after the scan is not
    followed and its target is untouched, a folder another program now uses is kept and reported), the wiring, and the
    new windows loading with the app theme.
- **Advanced startup inventory** (GitHub #26): the Startup page has an **Advanced inventory** button. It opens a
  read-only list of everything that starts by itself or stays across restarts, in the spirit of Sysinternals Autoruns
  (`Core\StartupInventory.ps1`, `UI\Xaml\StartupInventory.xaml`). The places it reads come from a fixed list:
  - Sign-in: Run and RunOnce for this account, all users and 32-bit; policy Run; Startup folders (shortcuts followed);
    Active Setup; other accounts that are signed in now (HKEY_USERS - another account's registry file is never loaded).
  - Services that start automatically (delayed), by trigger, or are turned off, with their account, whether they run
    now, and the DLL behind shared svchost services.
  - Boot, system and automatic drivers.
  - Every scheduled task, through the Task Scheduler's own reader: triggers, program and COM actions, account and
    highest rights, on/off.
  - Explorer context-menu handlers, icon overlays, shell service objects and browser helper objects.
  - Winlogon (Userinit, Shell, Notify), AppInit and AppCert DLLs, debugger redirection (IFEO) and silent-exit
    monitors, BootExecute, LSA packages, print monitors, and WMI event subscriptions.
  - Chrome, Edge and Brave extensions forced by policy.
  - Each entry shows its file (quotes, variables, `\SystemRoot`, `\??\`, rundll32/regsvr32 and bare names resolved),
    signature (Valid, Unsigned, Invalid, File missing, protected folder, link not followed), publisher, version, scope
    and exact source. 64-bit and 32-bit registry places are read explicitly, also from 32-bit PowerShell.
  - Every category says Complete, Partial (with why, e.g. "run as administrator"), Access denied or Not available. An
    empty list is never shown as proof that nothing is there.
  - Filters: category, scope, search, **Hide Microsoft** (on by default; nothing is dropped), Not signed only, Turned
    on only; sortable columns. Details: SHA-256 on request, Show the file, Copy details, Save list as CSV. The
    Security page's own threat check (`Test-YumThreatCommand`) is shown for each entry, with a link to Security.
    Unsigned does not mean harmful, and there is no separate verdict.
  - Reading runs in the background, entries appear as each category finishes, there is a Stop button, and closing
    the window stops it. It takes about 10 s on a typical PC.
  - Look only: there are no change buttons. Tests\StartupInventoryTest.ps1 snapshots Run keys, StartupApproved, every
    service's start type and path, and every task before and after a full scan and requires them to be identical. It
    also checks the code has no registry, service or task write calls, and covers fixture keys (on/off flag, policy,
    missing file, unsigned, unreadable key), services and drivers, task XML (including a malformed one), a tampered
    signed file, and the 64-bit view.
- **Gaming power mode** (GitHub #27): Settings > CPU and gaming has a new opt-in switch (off by default) that uses a faster
  Windows power plan while a detected game runs (`Core\GamePower.ps1`).
  - Choose from the plans Windows already has: High performance is suggested when installed, and a separate plan can
    be set for battery (default: no change on battery). PCs with only Balanced are told so and pointed to Windows'
    own Power mode. YUMRAM never creates, deletes or edits plans or hidden processor settings.
  - Plans are identified by GUID through powrprof (`PowerGetActiveScheme` / `PowerSetActiveScheme` /
    `PowerEnumerate`), never by localized names.
  - The plan from before is written to `game-power.json` before switching. When the last game closes, YUMRAM puts
    it back, but only if it still owns the change: a plan picked by the user or another program during the game
    wins, and YUMRAM does not switch again for that game.
  - Unplugging mid-game puts the user's plan back unless a battery plan was picked; plugging in again reapplies.
  - Closing YUMRAM restores the plan. After a crash or forced close, the next start restores it, or keeps managing
    if the game is still running. A damaged state file is dropped.
  - A switch Windows refuses is tried once and reported, never retried during that game. A plan that is missing is
    never applied.
  - The Overview game card shows the plan in use for the game and a **Put my power plan back now** button (it
    stays back for the rest of that game). Each switch or restore shows a short note and is logged.
  - The uninstall removes `game-power.json`. The old rule "YUMRAM never changes power plans" is narrowed: only
    Gaming power mode may pick the active plan, and nothing may edit plans (Tests\ResponsivenessTest.ps1).
  - Tests\GamePowerModeTest.ps1 runs every case against a simulated PC and only reads the real plan: off by default,
    exact restore, plan already in use, user change mid-game, battery and charger, two games, crash, damaged file,
    turned off mid-game, YUMRAM closing, put back now, missing plan, refused switch, old plan deleted. It also checks
    Settings with this PC's real plans.
- **Settings and About, redesigned** (GitHub #23).
  - **Settings** now has six categories in a list on the left, with search:
    - General: start and close, shortcut, administrator rights, updates.
    - Appearance.
    - Memory.
    - CPU and gaming.
    - Privacy and data: each online purpose has its own switch and its own explanation, plus the privacy policy, the
      update setting and the YUMRAM folder.
    - Advanced: cleanup timing, the per-mode thresholds, CPU care thresholds and sampling intervals (these used to
      sit among everyday choices).
  - Search matches a setting's name, its explanation, its group and its page. Name matches come first. Picking a
    result opens the page, scrolls to the setting and focuses it. Escape clears the search, Down moves into the
    results and Enter opens one.
  - An "Unsaved changes" marker follows every edit and clears on Apply or on undo.
  - **Reset…** asks first and can reset only the page you are on, or every page. Nothing is saved until Apply. The
    theme, the administrator choice and "Start with Windows" are never reset. The theme is labelled as saved when
    picked.
  - Every text box and choice has a screen-reader name, and defaults are shown in the explanations.
  - All control names and setting keys are unchanged, so nothing is migrated and nothing is reset.
  - **About** is short and factual: identity, then Updates (check now, plus the true integrity state: signed update
    list and SHA-256, and the program files are not code-signed yet, see #9), then What YUMRAM does (five lines
    instead of fourteen tiles), then Privacy.
    - Privacy shows the switches as they are set on this PC now, links to the privacy policy and has a "Change in
      Settings" button.
    - "This copy" gives the version, folders (as %USERPROFILE%), administrator state, Windows build, PowerShell and
      .NET, with a Copy button. The user and PC names are never included.
    - It also has the shortcuts, and the licence and credits (WireGuard driver, Cloudflare WARP).
    - The old "Checks GitHub once a day" text was wrong: it is about every 15 minutes.
  - Tests\SettingsAboutLayoutTest.ps1 drives both pages in real WPF:
    - Every control is present.
    - Categories and placements are as listed above.
    - Search reaches every visible setting.
    - The unsaved-changes marker and both reset modes behave as described.
    - Screen-reader names are set and the minimum size is usable.
    - The About details contain no user or PC name, privacy matches the settings, and there are no signing claims.
- **Shared game results: one account, one vote** (Tools\Build-CommunityKnowledge.ps1). From GitHub issues, each
  account now counts once per CPU (its newest result), so no single account can reach the 3-contributor bar alone.
  Issues closed as "not planned" (spam) are skipped. Seven junk "[Benchmark]" issues (pasted code, never valid
  results) were closed. CommunityTest covers it.
- **Per-game CPU profiles** (GitHub #13). Advanced, under Settings > CPU and gaming > *Per-game CPU profiles…*, off
  until you make one (`Core\GameCpuProfiles.ps1`, `UI\GameCpuProfilesDialog.ps1`).
  - **Topology** is read from Windows: GetSystemCpuSetInformation for group, logical processor, core, cache group,
    NUMA node, efficiency class and parked state, and GetLogicalProcessorInformationEx for L3 sizes. The editor
    shows it as a map of cores. Nothing is inferred from CPU numbering, and a preset appears only when the layout
    has it:
    - all but CPU 0, and all but CPU 0 + 1 (named "the whole first core" when they are SMT siblings);
    - one thread per core (only with SMT);
    - performance or efficiency cores (only on hybrid CPUs);
    - each cache group, with the large-cache (X3D) die found by its size;
    - your own pick.
  - **How it is applied:** CPU Sets (recommended, soft) and hard affinity (advanced, one processor group) are
    separate choices. Priority is unchanged by default; Below normal, Normal and Above normal are available, and
    High asks first. Real-time is refused by validation, has no entry in the priority list, and is refused by the
    native helper as well. A wait after start (0-300 s) handles games that reset their settings while loading.
    Programs are matched by exact .exe name, and helper programs can be listed too.
  - **Safety:**
    - Originals are written to `game-cpu-state.json` before each change, keyed by PID plus process start time, so a
      reused PID is never touched.
    - Settings are put back when the program closes, when the profile is turned off, edited or deleted, when YUMRAM
      closes, and at the next start after a crash.
    - Only values YUMRAM set are restored. If the game or another tool changes one, YUMRAM reports it and leaves it.
    - Each process gets one attempt; YUMRAM never reapplies in a loop.
    - If Windows refuses, YUMRAM reports "protected by its anti-cheat", leaves nothing half-done, and never injects
      or bypasses anything.
  - **One owner per process:**
    - CPU care leaves profile programs alone, and makes no "make room" core moves while a profile limits a game.
    - A profile's priority replaces the global game priority for that game.
  - **Test this profile…** runs `Tools\Bench-CpuCare.ps1 -CpuProfileTest` in about 7 minutes. YUMRAM's own test
    game runs with Windows deciding and with the profile's processors:
    - CPU care is off, so only one thing changes.
    - Runs are in random order each round, 3 rounds, with and without a background load.
    - Results are judged by 1 % lows. A result counts only if the difference is at least 10 % and the runs do not
      overlap. One run per side never decides, and "no clear difference" is said plainly.
    - Nothing is adopted automatically.
  - Profiles can be imported and exported as readable JSON (schema 1). Each imported profile is checked before
    use, and a damaged file is skipped.
  - Tests\GameCpuProfilesTest.ps1 covers:
    - simulated hybrid, X3D (large cache on the second die), no-SMT and two-group PCs;
    - every validation rule and the import/export round trip;
    - the engine: waiting, ownership, PID reuse, anti-cheat, live edits and crash recovery;
    - CPU care and game-priority precedence, and the verdict rules;
    - a real round trip on a throwaway ping.exe.

  Limit: the A/B test uses YUMRAM's test game, not your game (no GPU, driver or anti-cheat). Real-game frame-time
  capture (PresentMon) is not built in.
- **RAM reclaim engine reworked; Play with YUMRAM prepares memory before a game starts** (GitHub #12).
  - **One shared engine:** Free RAM now, Deep RAM trim and Game preparation use the same engine
    (`Core\MemoryReclaim.ps1`). Each mode is only a policy (`Get-YumReclaimPolicy`): how many programs, how big a
    trim, how strict.
  - **Recent activity, not lifetime averages:**
    - CPU time and read/write bytes of every candidate are sampled over 0.5-0.75 s right before acting.
    - A program that is busy now is left alone in every mode. Deep no longer bypasses this when started by hand.
    - A program whose activity cannot be read counts as busy.
  - **Partial trims:** the existing `Invoke-YumReduceWorkingSet` was checked and is now the default.
    - Each program gives back a bounded share: Free RAM 25 % (at most 512 MB), Deep 50 % (2 GB), Game preparation
      40 % (1 GB). Half of that for a program that pulled its memory straight back last time.
    - Emptying a whole working set is an exception: Deep only, with the new `ReclaimAllowFullEmpty` setting (off), and
      only for a program that held a trim well before.
  - **Identity:** PID, creation time and executable path are checked again immediately before each trim. The game
    state, the foreground app and the protection rules are checked again too.
  - **Kept in every mode:** overlays, capture/streaming tools and GPU tools.
  - **Kept in Game preparation:** voice chat, launchers and their helpers, anti-cheat, and programs YUMRAM cannot
    classify.
  - **Results:** every row says what was trimmed (what was asked and what was given back) or why a program was left
    alone.
  - **Deep while a game runs:** the standby cache is now kept too, like the file cache and the modified list already
    were.
  - **Play with YUMRAM** (main window > Game protection, and Settings > CPU and gaming):
    - Add a game once: a program, a .lnk/.url shortcut, or a Steam / Epic / Battle.net / Ubisoft / EA / GOG / Riot
      link. Each launch method is checked, and launcher shortcuts are never rewritten.
    - *Play* runs Game preparation on the controller worker, then starts the game with the user's normal rights. That
      means idle programs only, partial trims and an 8 s budget, with no whole-cache purge, no emptying every
      program, no modified-list flush, no file-cache trim and no memory combining.
    - It fails open: if preparation is busy, fails or takes over 12 s, the game starts anyway. It never prepares
      while a game already runs.
    - *Put a shortcut on my desktop* makes `YUMRAM.exe --play "<name>"`. YUMRAM.exe hands the name to the running
      copy through `play-request.txt`, or starts YUMRAM, with no UAC prompt.
  - **Games started anywhere else:** the old *Free RAM when a game starts* is now *Light RAM clean when a game is
    noticed*. It runs after the game started, is logged as post-start detection, and is skipped when Play prepared
    memory for that launch.
  - **Anti-stutter while I play:** still opt-in, now bounded.
    - The wait between purges doubles (up to 8 min) when a purge did not hold for 90 s, or when page reads jumped
      afterwards.
    - It relaxes after 5 quiet minutes and stops after 20 purges in one game.
  - **Measuring on a real game:** `Docs\GAME-PREP-BENCHMARK.md` describes the real-game A/B procedure (PresentMon,
    WPR, randomized cold/warm launches) and the rule for adding a global operation.
  - **Tests:** the new Tests\GamePrepTest.ps1 covers:
    - busy, unreadable, PID-reused and swapped programs, and the kept programs;
    - the time budget and action limit;
    - no global operations in Game preparation, and serialization;
    - Play's fail-open, no-second-preparation and plain-start paths, bad targets, and the shortcut request;
    - a real partial trim on this PC.

  Limit: frame times have not yet been measured on real games. Until they are, Game preparation stays the
  conservative version described above.
- **Diagnostics page: crashes, freezes, black screens and restarts, explained** (GitHub #10). New page in the sidebar's
  Insight group, next to Intelligence. Health check (one-shot snapshot) and Updates (installing drivers) stay as they are.
  - **Recorder** (Core\Diagnostics.ps1): its own background runspace, owned by the app - it keeps going on every other
    page and in the tray, and never touches the CPU/RAM care workers or the Overview sampler. Every 10 s it reads CPU,
    memory, committed memory, graphics load and memory, drive activity and response time, and the CPU-area and NVIDIA
    temperatures through the live-reading functions; every 30 s it appends them to a daily CSV. A reading the PC does not
    offer is an empty field, never 0. Measured on the test laptop: about 30-50 ms per reading at below-normal priority.
    Kept 7 days (1-30) and at most 25 MB; damaged lines and files are skipped or set aside.
  - **Sessions:** start, heartbeat and a clean-end marker (exit, update, Windows signing out or shutting down). At the
    next start a session without its marker is examined with Windows' own records: Kernel-Power 41 (bug check code,
    power button), bug check 1001, unexpected (6008) and planned (1074, 6006, Kernel-General 13) shutdowns, WHEA,
    display resets (4101, LiveKernelEvent), disk/NVMe/NTFS errors, driver installs and Windows updates in the 3 days
    before, crash dump files (name, time and size only) and the last 10 minutes of readings.
  - **Honest results:** each incident keeps what was recorded (with its source), the user's own answer, possible
    explanations (with what supports and what contradicts them), what is not known, and ordered next steps - with a
    confidence: Confirmed, Strong evidence, Possible or Insufficient evidence. A planned restart or a YUMRAM update is
    no incident; YUMRAM ending while Windows kept running is told apart; Kernel-Power 41 alone is never a cause.
  - **One small question** when the end is unclear (a banner on Overview and a card on the page, never a pop-up):
    Blue screen / black screen / froze / restarted / powered off / only YUMRAM closed / something else / not sure.
    The answer is stored apart from the evidence and only adds matching next steps.
  - **While YUMRAM runs:** every 10 minutes new WHEA, graphics-reset, drive and program-crash records become incidents;
    a burst is one incident, a program that keeps crashing is one incident that counts, single retried reads are not.
  - **Tabs:** Overview (recording state, incidents, evidence coverage as "x of y sources", system snapshot),
    Monitoring (15 min / 1 h / 24 h graphs with source, unit, interval and last reading; gaps are drawn as gaps),
    Incidents (timeline and technical details), Hardware & drivers (inventory and 30 days of driver/update changes,
    links to Updates) and Tests (the existing speed, stability and OCCT tests on Health check, and Windows Memory
    Diagnostic - all started by the user).
  - **Private:** nothing is uploaded. *Export report* shows exactly what the file contains (user name, profile folder
    and PC name replaced) and the user chooses where to save it. *Delete recorded readings and incidents* in Manage
    recording.
  - **Tests:** Tests\DiagnosticsTest.ps1 (sessions, storage, retention, every classification rule, live incidents, the
    user's answer, recovery and the event scan through swappable sources, redaction, and the recorder on the real PC);
    Tests\UI\FullUiProbe.ps1 opens the page, its tabs and graphs, leaves and comes back, and checks the question banner.

  Limit: recording runs while YUMRAM runs. A total freeze or a power cut can stop it before the last readings are
  saved, and Windows itself may not get to write its records - then the page says what is missing.
- **Still no telemetry - now guarded by a test; opt-in statistics designed, not built** (GitHub #22).
  - Docs\PRIVACY-DIAGNOSTICS-DESIGN.md: every feature that uses the network today, what it sends and its own switch;
    the proposed *Share anonymous reliability statistics* programme (off for everyone, daily summary only, an
    allow-list data dictionary of bands and counts mapped to six product questions, exact-bytes preview, bounded queue,
    no device id, receipts for deletion, 30-day raw retention); and what must be decided and tested before anything
    is enabled.
  - Tests\NetworkInventoryTest.ps1 fails when a file starts using the network without being added to that
    inventory, when a sharing switch is on by default or an upload endpoint is configured, and when Diagnostics,
    the live readings or the problem report gain a network call.
- **Command line for scripts and support tools** (GitHub #20). `App\yumram.cmd` with `version`, `status`, `health`,
  `updates check`, `diagnostics list|export` and `reclaim quick|deep`; `--json` gives one schema-1 document on standard
  output (UTC times, `null` + `unavailable` instead of fake zeros), fixed exit codes, `--dry-run` for every change
  (the reclaim dry run is the real engine with its two acting calls swapped). With YUMRAM open, `reclaim` is handed to
  the app so only one RAM engine acts. Never waits for input, never opens a window, never writes settings. Contract:
  `Docs\CLI.md`; tests: `Tests\CliTest.ps1`.
- **Program updates you can trust** (GitHub #19). Each update names the exact WinGet package and its source (and the
  publisher once read); the update is bound to that source and to the version you saw (`--source`, `--version`) and is
  re-checked right before it starts - a different version or a vanished package stops it. WinGet tables are read by
  column position in any display language (also wide CJK letters); shortened IDs, pinned packages and unreadable
  output are shown but never guessed. *Skip this version* / *Never update this* per program (Update all, the Health
  check and automatic updates respect them). A publisher that changed since YUMRAM first saw the package stops the
  update until you have checked it. History of every attempt; "Updated" only when WinGet confirms the new version (a
  failed re-check is now "not confirmed" instead of "updated"). *Save program list* / *Install from a list* (strict
  reading: valid IDs from sources this PC has, nothing else from the file; every program shown and chosen by you).
  *Update automatically while I am away* (off by default): only programs you have updated with YUMRAM before, same
  source and publisher, not on hold, not open, no agreement accepted for you; only after 10 minutes away, on mains
  power, no game, no pending restart or other installation. Tests: `Tests\AppUpdatesTest.ps1`. The elevated WinGet
  helper moves to the shared broker with #16.

# YUMRAM 5.28.3 — VPN page opens again, taskbar icon in your theme's colour

- **The taskbar icon follows the theme for real** (user: "taskbar still shows bar purple"): Windows' taskbar remembers the
  icon per program identity and kept showing YUMRAM's first (purple) one. Each accent colour now has its own identity
  (YUMRAM.App.<colour>), and YUMRAM's own shortcuts carry it too, so pins show and group with the themed icon.
- **Theme icons match the theme**: the icon was shifted from #A855F7 although it is magenta, so Midnight came out indigo.
  It is now shifted from its real colour (Midnight blue, Forest green, Crimson red); new files icon-v2-<colour>.ico.
- **Fixed: the VPN page did not open** (user: "vpn page dont work"): it still looked for the country button removed in
  5.27.9. A test now checks that every control a page looks up is in its layout.
- **Ransomware guard decoys stay out of sight** with "show hidden files" on: hidden and system now.
- **No more false alarms on YUMRAM's own files** (user: "virusscan says 6 found ... its not virus"): copies of YUMRAM's
  source (its licence header first) are no longer checked by the pattern rules, and a file named on its own now honours
  skipped folders (quarantine, WindowsApps). The old "6 found" is re-checked once after updating and cleared.
- **Threat database installs even when GitHub's API is busy**: it falls back to the direct release download and checks
  its SHA-256, so the rule and hash lists actually reach the PC.
- **Update threat database is easy to find** (user: "took me to security but no where to update"): when the database is
  missing or over a week old the button becomes a main button, "Update threat database now", and the status says how old.
  The Health check warning's button now updates it directly instead of only opening Security.
- **Guard warnings clear themselves** (user: "picking up the program it should never"): a warning whose program has
  ended and whose file is gone (short-lived helpers in Temp) leaves the list on its own; the log keeps the record.
- **Old YUMRAM shortcuts tidied**: a shortcut to a removed copy (its YUMRAM.exe and folder gone) is deleted.

# YUMRAM 5.28.2 — Our own antivirus only, no false alarms on YUMRAM itself, a much simpler VPN page, cards on Security and Health, speed test, file shredder

5.27.8 to 5.28.1 were built but never published (a test failed on GitHub's machine each time), so 5.28.2 brings everything below.

- **Ransomware guard** (user: "upgrade our antivirus to professional grade"): hidden decoy files sit in Documents,
  Desktop and Pictures, as the paid suites do. A program that changes, locks or renames them - or renames many of your
  files to one new extension within seconds - is paused at once (YUMRAM finds the program holding the file, else the
  one writing the most) and YUMRAM asks: end it and quarantine it, or let it carry on. Windows' core processes and YUMRAM
  are never paused; deleting a decoy is no alarm (it comes back). On by default, a switch under Scanner settings; turning
  it off or uninstalling removes the decoys.
- **The scanner looks inside more**: ISO and IMG disk images (malware ships in them because their files lose the
  "downloaded from the internet" mark), .gz, .tgz and .tar, and archives inside archives up to three deep. Every file
  has a size and entry budget, so a zip bomb cannot stall a scan.
- **Quick scan checks running programs' memory**: code that never touched the disk, or that a program unpacks only once
  it runs, is checked with YUMRAM's rules (only code no file loaded - where injected and unpacked malware lives; YUMRAM
  never checks itself). A find offers "End the program" - its own file may be clean.
- **Scans are faster with the full threat database**: long runs of zeros, 2-3 byte pieces and pattern rules (now run
  only around where their fixed part turned up) no longer slow big files down - 150 Windows programs went from 56 s to
  37 s, the memory of every running program takes about 16 s, and a 16 MB file of zeros 21 s to under 2 s. Checked
  against the old engine on 150 test blocks: the same finds, nothing lost. Tried with the full database: no false alarm
  on any running program.
- **Fixed**: a rule written "$a at @b[1] + 16" was read as "($a at @b[1]) + 16" and matched far too easily.
- **RAM Reclaim no longer says "Ready" twice**: the top line says what to press, the footer what Free RAM does.
- **No more false "CoinMiner" alarm** (user: "wtf is coinminer ... it should never flag its own program"): the scanner
  checked YUMRAM's own rule file - a list of the words crypto-miners contain - and reported copies of it as a miner. A
  threat-rule file is now recognised and never reported, and YUMRAM's own tests build their pretend miner at run time.
  Finds are named after the malware (*Miner_XMRig_HiddenConfig*, *Heuristic.Suspicious.Script*), not "YUMRAM_...".
- **No false alarm on Microsoft Store apps**: the WindowsApps folder (signed packages only Windows can write to) is
  skipped - its scripts set off the "suspicious script" check.
- **ClamAV is gone for good** (user: "remove clam av we dont need it anymore"): the old ClamAV copy an earlier YUMRAM
  installed (about 300 MB) is removed by itself a minute after start - no button to find; your quarantine is kept. No
  message mentions ClamAV scanning any more.
- **VPN: the 10 free countries are gone** (user: "thers all slow incompared to cloudflare"): no country menu, no Proton
  sign-up. The free VPN (Cloudflare, nearest location) is the one to use; a VPN file of your own still works.
- **The free VPN blocks known malware sites**: it now looks sites up with Cloudflare's malware-blocking DNS
  (1.1.1.2 - same speed and privacy as 1.1.1.1, no content filter). For new free VPN setups and after a repair.
- **Taskbar icon follows the theme again**: each copy of YUMRAM recolours only its own shortcuts. A second copy on
  another theme (or a test run) used to put the installed copy's shortcuts - and with them its taskbar icon - back to
  its own colour.


- **Health check Simple view = cards**: each line is a card with its own button (Open Disk cleanup, Open Updates...),
  like the Security page. Detailed view keeps the list with the "What is it?" panel.
- **Settings are safer to change**: Apply checks every box first and saves nothing if one is wrong (it used to save
  the boxes before the wrong one, and could keep a Safe/Balanced/Aggressive order that made no sense). Messages name
  the box in plain words ("Cleanup: Rest time for each program (s)") instead of an internal name. Leaving Settings
  with changes you did not apply now asks whether to save them. Reset defaults now matches a new install (it used to
  turn on closing background apps). Message colours follow the theme.
- **Empty lists say so**: every list page (Updates, Startup apps, Uninstall, Disk cleanup, Windows bloat, Security,
  VPN, Intelligence, RAM Reclaim, Health) shows a short note instead of a blank box while it is empty.
- **Our own antivirus, no more ClamAV** (user: "we are still using clam av when it should just be our antivirus"):
  every scan now runs on YUMRAM's own engine: Quick, Full and folder scans, *Watch Downloads*, USB sticks, the weekly
  background scan, the daily threat-database update and *Scan with YUMRAM* in the right-click menu. YUMRAM no longer
  downloads ClamAV or its virus list. If an older version installed ClamAV, the Security page offers *Remove ClamAV*
  to free its space; your quarantine is kept.
- **135,000 known-malware fingerprints**: the daily threat database now adds the published file hashes from ESET,
  Cisco Talos, Palo Alto Unit 42 and signature-base (all open, no account needed), plus ESET's malware rules. Every
  hash is checked against thousands of clean Windows files before it ships. The engine stores hashes compactly, so
  the larger list loads fast and uses little memory.
- **Health check**: the *ClamAV* item is now *Virus scan*: it warns when the threat database is over a week old or no
  scan has run for two weeks.
- **Windows bloat: the 2025-2026 AI features and ads** (researched against Win11Debloat and Microsoft's, Google's and
  Brave's policy lists): new switches for Click to Do, AI in Notepad, AI in Paint (Cocreator, Image Creator,
  generative fill and erase), Microsoft 365 ads on Settings Home, the Phone Link panel in Start, uploading Windows
  updates to other PCs, Copilot and AI in Edge, Edge's news feed / Rewards / default-browser nags, Gemini and AI in
  Chrome (also stops its multi-GB on-device model) and Brave's Rewards / Wallet / VPN / Leo. Chrome and Brave switches
  appear only when that browser is installed. Every switch can be undone.
- **Known-malicious browser extensions**: the Security page now checks your Chrome, Edge, Brave, Opera and Vivaldi
  extensions against about 9,000 extensions caught stealing data, injecting ads or hijacking searches (MalExt Sentry,
  CC BY 4.0). A match is *Fix this*, even when it came from the store, because many were pulled from the store only
  after people installed them. YUMRAM ships a copy and the daily threat database update brings the newest list (a small
  separate file, checked against GitHub's SHA-256; only extension IDs are accepted).
- **A much simpler VPN page** (user: "SUPER USER FRIENDLY ... i dont like having a list of tunnels"): in Simple view the
  page is one big Connect button, a *Location* picker (*Fastest - free VPN* first, then any countries you added) and
  three small cards: what websites see, your internet speed and this network, with *Connect by itself on open Wi-Fi*.
  Choosing another location while connected switches over by itself. The full list is still under *Detailed view*.
- **No more lag during scans, updates and cleaning** (user: "program is laggy when running scans updating or
  cleaning"): all of YUMRAM's background work (scans, threat-database updates, cleaning, the shredder, app updates,
  uninstall scans, startup and Windows bloat checks) now runs in Windows' background mode, with low CPU, disk and memory
  priority, the way Windows' own indexer does it. Your games and programs, and YUMRAM's own window, come first. The
  benchmarks still run at normal priority so their scores stay true.
- **Security page, Simple view: one card per thing that needs you**, with its fix button right on the card (*Turn off*,
  *Open Windows Update*…) and a short "what to do" under it - no more clicking a line and looking for the button on
  the right. Detailed view keeps the full list and the *What is it?* panel.
- **The free VPN looks after itself**: two minutes after YUMRAM starts and then once a day, YUMRAM asks Cloudflare (in
  the background) whether this PC's free VPN is still registered. If Cloudflare has forgotten it, YUMRAM says so and
  the VPN page's big button repairs it in one click (Windows asks for permission once). When offline, nothing happens.
  New network call: one read-only request to api.cloudflareclient.com with the free VPN's own device token.
- **No more "no internet" from a silent VPN server**: when a VPN server (for example a Proton config) does not answer
  within 20 seconds, the kill switch used to leave the PC with no internet at all. YUMRAM now switches that tunnel
  off by itself, so the internet comes back, and suggests the free VPN or another country.
- Fixed: the Quick scan's status showed garbled characters instead of "Windows…".
- **Internet speed test** on the VPN page: *Test my speed* measures download, upload, ping and jitter in about 15
  seconds and says in plain words what your connection is good for (4K video, video calls, online games, streaming).
  It uses Cloudflare's public speed test (no account, no ads) and runs only when you press the button. Sizes adapt to
  your speed, so a slow line is not flooded. If a VPN is on, it says the result is through the VPN.
- **File shredder** on the Disk Cleanup page: *Shred files…* deletes files so recovery tools cannot bring them back
  (overwritten with random data, cut to zero, renamed, then deleted - one pass, as NIST recommends for modern drives).
  Turn on *Shred with YUMRAM in the right-click menu* to shred files and whole folders from File Explorer. YUMRAM
  always asks first, and never shreds Windows, your programs, YUMRAM itself, a whole drive or your main folders. It
  says honestly when a file is on an SSD (which can keep old copies inside; drive encryption covers that) or in
  OneDrive (which keeps deleted files online for 30 days).
- **More known-malware fingerprints**: PRODAFT (MIT) and Mandiant (BSD-2-Clause) reports join the threat database.
  Sophos and Volexity publish fingerprints too, but without a clear licence, so they are left out. The build unpacks
  only text from these reports, never the sample programs some of them include.
- **YUMRAM Guard knows all 135,000 fingerprints**: Guard checked new programs only against the MalwareBazaar list,
  which is empty without an abuse.ch key. Now every new program outside the Windows folder is compared with all of
  YUMRAM's known-malware fingerprints (SHA-256 and MD5), and a match is flagged wherever it runs, with the malware's
  name. Each program file is hashed once; the list takes about 6 MB of memory.
- **Quick scan checks where malware hides**: besides Downloads, Desktop, Temp and Startup, a Quick scan now checks
  the files behind Run and RunOnce entries, programs running right now, scheduled tasks and services (Windows' own
  files are skipped). For a script or DLL started by a Windows host (wscript, PowerShell, rundll32) it checks the
  script or DLL itself.
- **Fixed**: Quick and Full scans from the Security page passed their folders to the scanner as one joined path, so
  they checked almost nothing (folder scans, the weekly scan and Watch Downloads were fine).
- **Fixed**: *Scan with YUMRAM* in the right-click menu did nothing unless ClamAV was installed.
- **Safer leftovers after uninstall**: YUMRAM never offers to delete a drive root, a folder that holds Windows, Program
  Files or your user folders, or a game library such as `steamapps\common`. Folders at the top of a drive are listed
  unticked with a note.
- **Uninstalling YUMRAM removes everything it made**: its VPN tunnels (services and files) are stopped and removed,
  the free VPN device is forgotten, and every data file YUMRAM writes is deleted.
- **VPN driver check**: the WireGuard driver is trusted only when its signature is valid and signed by WireGuard LLC
  exactly.

# YUMRAM 5.27.7 — Signed updates, VPN countries, a new Security page and its own VPN page, readable themes, more disk cleanup

Correction, 23 December 2026: setup shows only some of the features that connect on their own. YUMRAM also checks for program and driver updates by itself, see our privacy page: https://bmjsoftware.github.io/privacy.html

- **More disk cleanup** (user: "research multiple disk cleaners, at least 8, one being BleachBit"): compared with
  BleachBit, CCleaner, Microsoft PC Manager, Windows Storage Sense, Wise Disk Cleaner, PrivaZer, Glary Utilities,
  Czkawka, WizTree and the winapp2 list. New: Battle.net and GOG Galaxy web caches (App caches); Android Studio
  and Docker Desktop caches (Developer caches); Windows Update traces, upgrade setup logs and Microsoft
  Defender's support logs older than 30 days (Old Windows logs); *Microsoft Defender: backup of the previous virus
  list* (never its protection history or quarantine); and *Old installers in Downloads* - setup files older than 30
  days, only directly in Downloads (never inside a folder), moved to the Recycle Bin, never ticked for you.
  Left out on purpose: the hibernation file (needs a Windows tool), Prefetch (cleaning it slows start-up), WinSxS and
  the Installer folder (unsafe), and Office's upload cache (can hold unsynced files).
- **Signed updates** (#9): the updater installs a release only after its manifest checks out against BMJ Software's
  own signing key (ECDSA P-256, two keys built in). The manifest is stored next to the code on GitHub, separately from
  the release files. An unsigned, tampered, replayed or wrong-version manifest is refused, and so is a download whose
  SHA-256 does not match the signed one.
- **Installer privacy choices**: setup shows the three features that connect on their own (update check, online
  research, shared results), with a link to the privacy policy. Silent installs take `/NoUpdateCheck`,
  `/NoOnlineResearch` and `/NoSharedResults`.
- **VPN countries** (user: "adding at least 10 countrys"): *Choose a country* lists Proton VPN's 10 free countries.
  A tunnel is named after its country, taken from the config's file name only (never looked up online). Tunnels
  added earlier get their country too.
- **New Security page** (user: "security tab looks unprofessional, do research"): laid out like the security suites'
  dashboards. One status banner gives the verdict and the main scan button. Four area cards (Protection, Threats &
  scans, Privacy, Browsers) filter the list, and problems come first. The scanner's options are folded behind
  *Scanner settings*. Repeated Guard alerts for the same file are one line with a count; only the newest five files
  are listed, and older alerts fold into one line you can dismiss (no file is touched).
- **VPN page** (user: "maybe two tabs one for security one for vpn"): the VPN has its own sidebar page. A connection
  banner shows Connect, Disconnect or Turn on the free VPN, plus Choose a country and Check my connection. Below it:
  your tunnels and countries, this network and DNS, and settings last. An open Wi-Fi in the health check now leads
  here.
- **Readable in every theme** (user: "minimize overlay some are hard to read ... for every theme"): the mini bar's
  numbers were drawn in a pale tint that vanished on light themes (contrast 1:1). They now use the theme's text
  colour, the bar track follows the theme, and *See-through* fades only the background. Every theme's text colours
  are now checked against every background (WCAG AA 4.5:1, 3:1 for hints). A colour that falls short, such as a pale
  Windows accent with *Follow Windows*, is darkened or lightened until it passes.
- **Fixed**: adding a VPN config stopped with "catch is not recognized" after a successful add (since the countries
  change). Its error handling is back, with a test.

# YUMRAM 5.27.6 — Free built-in VPN, YUMRAM's own VPN engine, YUMRAM's own scan engine (beta), more themes

Correction, 23 December 2026: pings to IPv6 addresses can go past the VPN, see issue 158.

- **Free built-in VPN** (user: "should be programed in so user doesnt have to feel unconfortable"): *Turn on free
  VPN* on the Security page. YUMRAM makes a WireGuard key pair on this PC (its own X25519, checked against RFC 7748's
  test vectors), and after the user accepts Cloudflare's terms in YUMRAM registers the public key once with
  Cloudflare WARP (`api.cloudflareclient.com`; device type "Windows", model "PC", no name, email or hardware ID),
  builds the config itself and runs it on YUMRAM's own engine. The device token is kept DPAPI-encrypted in
  `warp-device.dat`; removing the free VPN also removes the device at Cloudflare. Free, no data limit, no account.
  Live-tested: the public IP changes to Cloudflare's (`warp=on`), outside DNS is blocked, and disconnecting restores
  the normal connection.
- **YUMRAM's own VPN engine**: the `YumTunnel` service runs WireGuard's signed driver (WireGuardNT) directly, with a
  kill switch and DNS leak blocking in the Windows Filtering Platform (local network reachable unless turned off).
  No WireGuard app is needed; tunnels added under 5.27.5 keep working on the app. The driver's signature is checked
  after it is copied into the administrators-only folder. A tunnel counts as connected only after the server's
  handshake; a failed tunnel stops its service and keeps the reason, and *Connect* starts it fresh.
- **One-step VPN config**: *Get a free config* opens Proton VPN's page and YUMRAM adds the `.conf` the moment it
  lands in Downloads; *Add* offers a just-downloaded config first. Proton and other providers stay available for
  other countries.
- **VPN and games** (user: "make sure no vpn casue issue with gaming"): a new IP mid-match drops online games, so
  open-Wi-Fi auto-connect waits while a game runs (and retries after it), and *Connect*/*Disconnect* ask first.
- **YUMRAM's own scan engine (beta)**: hash database, a YARA-language rule engine (pe, math and hash modules, for
  loops, string operators, YARA's undefined semantics), zip archives and heuristics for disguised names, packed or
  injecting programs and hidden download-and-run scripts, all in YUMRAM's own code (no ClamAV, YARA library or
  Defender). Quick, Full and folder scans use it when chosen or when ClamAV is not installed. Rules come from YUMRAM's
  daily-built threat database (open YARA rule sets including YARA Forge core, false-alarm rules switched off by name,
  MalwareBazaar hashes), stored in its own `threat-db` folder. Slow rules share a per-file time budget whose start
  rotates per file; partly-checked files are reported in the scan log. Junk such as `# (?i)` on a malicious script
  line no longer hides it.
- **Themes**: pink is now a true pink (hue 328); new Rose, Bubblegum, Lavender, Ocean, Sunset and Crimson; every dark
  theme has a light twin (Pink light, Midnight light, Paper white, ...) built from one lightness ladder. Light themes
  get a light title bar; the taskbar pin and Start menu and desktop shortcuts take the theme's icon.
- **Fixes**: Leftovers compares folder paths in full form (8.3 short names made an in-use folder look orphaned); the
  release workflow never replaces published files. Tests run several at a time (full suite 371 s → 183 s).

# YUMRAM 5.27.5 — Defender boost, YUMRAM Guard, WireGuard VPN manager, game sessions, Dark pink theme

- **Defender boost** (user: "Guard + Defender boost"): Security offers PUA protection, network protection and five
  ASR rules (abused drivers, LSASS credential theft, WMI persistence, email executables, obfuscated scripts) in one
  elevated step; the values found first are saved to `defender-boost-undo.json` so *Undo* puts them back exactly.
  The LSASS rule counts as covered when LSA protection (RunAsPPL) is on.
- **YUMRAM Guard**: the background controller diffs the process list every 3 s and checks each new program once
  (signature, SHA-256 against YUMRAM's MalwareBazaar list, Mark of the Web download source). Unsigned programs in
  Downloads/Temp, double extensions and known hashes raise a notice; *Allow* remembers a file. Quiet during games.
- **WireGuard VPN manager** (user: "wat about vpn"): add a `.conf`, which is validated (no PreUp/PostUp scripts),
  copied to `%ProgramData%\YUMRAM\WireGuard` with an administrators-only ACL and installed as an on-demand tunnel
  service whose DACL lets the current user start and stop it, so connect and disconnect need no elevation. A TCP
  reachability check follows each connect; optional auto-connect on open Wi-Fi disconnects again if no traffic flows.
  WireGuard itself is installed through winget on request.
- **Game sessions**: measured in-game RAM goal, top-ups at most every 3 minutes, an emergency floor, regrowing
  programs left alone, anti-cheat-aware priority changes, quiet background jobs, laptop/desktop detection with
  charger and graphics-chip checks, and a local game report on Overview.
- **Dark pink theme** (user: "need pink theme aswell"): Classic purple's palette rotated to pink with a hot-pink
  F43F86 accent, checked for contrast like the other themes.
- **Fixes**: the activity log is back on (tests could save Logging off into the real config); five timer keys were
  never initialised, so ClamAV background work, the Wi-Fi watch, health reminders and badges failed every tick; the
  Security page's administrator check now works in its background job.

# YUMRAM 5.27.4 — Themes everywhere, remove stuck launcher games, free AI lookups

- **Themes everywhere** (user: "overlay … icon and like purple outline of program … missed with themes"; "icon still
  showing purple in task bar after clicking forest"): the DWM caption and border colour, the window, taskbar and
  tray icons (hue-shifted to the theme accent, cached as `icon-<ACCENT>.ico`) and the mini bar follow the theme.
- **Forced removal of launcher games** (user: "call of duty … opens steam but steam shows it's not installed"):
  Steam, Epic, Battle.net, Ubisoft Connect, EA app, GOG Galaxy and Riot Client entries are recognised. YUMRAM offers
  to open the launcher or remove the game itself; Steam games are found through every library's appmanifest or,
  without one, the matching `steamapps\common` folder. The entry is backed up before it is removed.
- **Free AI lookups** (user: "use an AI instead of Wikipedia … needs to be free … otherwise Google AI Mode"):
  *Look it up* asks Pollinations' keyless free tier (one answer per 45 s, labelled as possibly wrong, cached 30 days)
  and falls back to Wikipedia. *Ask Google AI* opens Google AI Mode in the browser.
- **Disk cleanup** (user: "remove the bottom file finder, make it professional"): one full-height list and a
  details pane, an administrator info bar, and *Open in File Explorer* in the header. The Usage, Duplicates and
  Tidy tabs are gone; *Open in File Explorer* covers that. The Disk space page from 5.27.3 is removed
  too (File Explorer does that job). Page headers are one line (details behind the (i)), in sentence case.
- **Overview**: the right column is regrouped into Free up RAM, Automatic care (one *Turn on / Turn off* button,
  memory goal and mode) and CPU care.
- **Loading bar** (user: "move top loading bar under small boxes"): it sits under the page's summary cards.
- GitHub: PR #6 (chunked RAM stability test) and PR #8 (roadmap docs) were merged, and the threat-db workflow's
  checkout is pinned to a commit SHA.
# YUMRAM 5.27.3 — Disk space explorer, leftovers of removed programs, every drive

- **Disk space** (user: "a better way to view files, like Windows Explorer"; "investigate TreeSize"): a new page that
  works like TreeSize / WizTree. A multi-threaded measuring engine (`Core/DiskSpace.ps1`, FindFirstFileEx with large
  fetch) fills a folder tree as it goes (C: with 250 GB in about 25 s). Click through folders Explorer-style with Back
  / Up / address bar, biggest first, share bars, file counts and last change; also Biggest files, Kinds of files and
  Age of files. Every drive is listed. Removing moves items to the Recycle Bin after a confirmation. Windows,
  drive roots and your main personal folders can never be removed from here.
- **Leftovers of removed programs** (user: "show additional deleted files like IObit Uninstaller"): Uninstall programs
  finds what earlier uninstalls left behind. That covers program and settings folders nothing installed, running or
  registered uses, broken shortcuts, and scheduled tasks and start-with-Windows entries whose program is gone.
  Folders show their file count and size. Only safe items are ticked: empty program folders and entries pointing to
  missing files. Tasks and entries are backed up (.xml / .reg) before removal. Program leftovers also include tasks and
  startup entries now.
- **Disk cleanup on every drive** (user: "disk cleanup for more than one drive"): new categories for Steam libraries
  on any drive (shader caches and temp, found from Steam's own library list) and for chkdsk's FOUND.000 fragments on
  every drive. The free-space card lists the other drives, and *Every drive, Explorer-style* opens Disk space.
- **Loading bars** (user: "loading bar on Disk cleanup … swap the one for the Uninstall page"): Disk cleanup shows
  its progress strip while measuring (category, n of n, found so far). Uninstall programs got the same strip, with
  real steps for the leftover search and a moving band while a program's own uninstaller runs. Uninstall's
  description now uses the full width.
- **First-run Intelligence offer** (user: "a notification if the user has never used it, to go to the Intelligence
  centre and run it"): a banner on Overview with *Run Intelligence scan* (one click opens it and starts the scan) and
  *Not now*. It is never auto-run, because the scan researches unknown items online. It is hidden for good after
  the first scan.
- **BIOS: straight to the update** (user: "BIOS update doesn't take you to the direct updating page"): on ASUS PCs
  Updates asks ASUS's support data (the list behind the model's BIOS tab) for the newest BIOS. *Latest* when yours
  is current; otherwise *Update available* and a button that downloads ASUS's own Windows BIOS updater from ASUS's server
  (dlcdnets.asus.com only). The check runs in the background with the rest of the Updates page.
- **Donate link** moved to donatr.ee/bmjsoftware (old links are rewritten).

# YUMRAM 5.27.2 — YUMRAM's own threat database, Scan with YUMRAM

- **YUMRAM threat database** (user: "why don't we create our own base from these open sources"): extra malware rules
  that ClamAV loads next to its official virus list, rebuilt every day on GitHub (`Tools/Build-ThreatDb.ps1`,
  `.github/workflows/threat-db.yml`) the way antivirus labs do it: malware-family YARA rules from open rule sets
  (Yara-Rules, GPL-2.0; Neo23x0 signature-base, DRL 1.1 - credit kept), YUMRAM's own rules (first one: hidden XMRig
  crypto-miners from cracked games), every file compile-checked in ClamAV and tested against 12,000 clean Windows and
  Program Files programs - any rule with a false alarm is dropped (3 caught on the first build). Malware hashes from
  abuse.ch join once its free Auth-Key is set as a GitHub secret. Downloaded with the virus list, SHA-256 checked,
  switchable off in Security › ClamAV. Measured: scans are not slower with it.
- **Scan with YUMRAM** (right-click menu; every security suite has it): right-click a file, folder or USB drive
  (Windows 11: Show more options) and ClamAV checks it straight away in YUMRAM. Opt-in in Security › ClamAV; for
  your account only, no administrator.
- **Runs on top of 5.27.1** (the stability-test, duplicate and packaging fixes made on GitHub).

# YUMRAM 5.27.1 — Stability and reliability fixes

- **More reliable RAM stability testing:** the RAM test uses 64 MiB blocks instead of one potentially oversized .NET Framework array, so the full requested amount can be checked on Windows PowerShell 5.1 without the default single-object size limit. If Windows genuinely cannot allocate the blocks, YUMRAM reports RAM as not tested instead of implying a pass or faulty RAM. CPU and RAM errors already detected remain visible if the test is cancelled or RAM allocation fails.
- **More consistent duplicate cleanup:** metadata is refreshed before choosing the retained copy; exact duplicates are ordered by UTC creation time with a full-path tie-breaker, so the same original is kept when filesystem timestamps have coarse precision.
- **Safer release packaging:** staged file paths are normalized and checked against the staging directory before being added to the ZIP. Regression tests verify that the launcher and app script are present and that user configuration, statistics, and intelligence data are excluded.

# YUMRAM 5.27.0 — Start apps later, a built-in stability test, Simple / Detailed view, known problems

- **Start 1 minute after sign-in** (Startup apps; Autoruns / Startup Delayer): an app that does not need to be there the
  second you sign in is switched off the Windows way and YUMRAM opens it a minute later, once the desktop is ready -
  no administrator, no scheduled task. *Start normally* undoes it exactly.
- **Ready after sign-in**: every time Windows starts, YUMRAM times how long after you sign in the PC settles, keeps the
  last 20, and shows it on Startup apps and in the Health check - so you can see what startup changes did.
- **Built-in stability test** (Health check; user: "instead of OCCT, build what we need"): 60 seconds with every CPU
  thread checking its answers (like Prime95 / OCCT), then RAM patterns (like MemTest), while temperature and clock
  speed are watched for overheating and throttling. OCCT stays the optional choice for hour-long tests.
- **Known problems** (user: "the worn battery is a problem I can't fix now - mark it so it doesn't drag the health
  score"): any problem line can be marked as known - it stays in the list, labelled "Known problem", but no longer
  lowers the score. One click counts it again.
- **Simple / Detailed view** (Health check and Security; user: "simple for people who don't know computers, detailed
  for people like me"): Simple shows only what needs you plus one line for everything that is fine; Detailed shows
  every check with all its numbers. Remembered.
- **Program updates that still fail** (user: "OpenOffice still won't update"): OpenOffice's installer refuses without
  administrator rights and then fails with 1603 while Windows waits for a restart. YUMRAM now also counts files queued
  for the next start as "restart pending" (it missed those), says "Restart first" on such updates, and otherwise offers
  *Get it from the website* - the program's official page from winget's catalogue.
- **Support YUMRAM**: About shows the current donation goal (worded in settings, `DonateGoalText`), and after "Free RAM" frees 1 GB or more a short, honest note mentions that YUMRAM is free and ad-free - at most once a week, never at start-up or in a game, switchable off in About. Nothing is sent anywhere. YUMRAM stays free.
- **Roadmap**: options for YUMRAM's own antivirus and VPN (Docs/ROADMAP-SECURITY-SUITE.md). YUMRAM stays free.
# YUMRAM 5.26.0 — DNS speed test and one-click switch

Research this round: what CCleaner, Advanced SystemCare, Wise Care, Glary, O&O ShutUp10, WinUtil, Process Lasso,
ISLC, Autoruns, Bulk Crap Uninstaller and GRC's DNS Benchmark offer that YUMRAM did not.

- **DNS speed** (Security › Network; GRC DNS Benchmark / Wise Care's network optimizer): every new website starts with
  a DNS lookup. *Test DNS speed* (about 10 seconds, read-only) measures your current DNS against Cloudflare, Google,
  Quad9 and AdGuard - the median of real lookups straight to each server. When another one is clearly faster (25 %
  and 15 ms), or one that also blocks malware is just as fast, one button switches the network you use (Windows asks
  for permission), and **Undo** puts back exactly what you had - automatic from the router, or your own servers. A
  VPN tunnel is never changed; YUMRAM explains that the VPN answers lookups while it is on.
- **Version details on YUMRAM.exe and the installer**: Properties › Details now show version, BMJ Software and the
  licence (taken from VERSION at build time) - needed for code signing, and Windows SmartScreen trusts it more.
- **Releases built by GitHub** (`.github/workflows/release.yml`): a version tag builds YUMRAM on GitHub's own Windows
  machines, runs every test and attaches the zip, installer and SHA256SUMS.txt - the step before code signing.
- **Clearer Security wording**: the open-connections and SMBv1 lines say plainly that they are a local, read-only check
  of this PC (YUMRAM never contacts or probes other computers).
- **Donations**: PayPal added next to Donatr (GitHub's Sponsor button).
# YUMRAM 5.25.1 — ClamAV checks USB drives and runs a weekly scan

- **USB drives** (security suites' "scan removable drives"; opt-in in Security › ClamAV): a USB stick or memory card
  plugged in while YUMRAM runs gets the files that can run checked - programs, scripts, shortcuts, autorun, Office
  files with macros, archives - up to 3,000 files, four folders deep, so a photo stick takes seconds. A note says what
  was found (or that it is clean); finds go to the Security page with Move to quarantine.
- **Weekly quick scan** (opt-in): when the last Quick or Full scan is a week old, ClamAV runs a quick scan in the
  background - only on mains power and never during a game - and tells you the result.
# YUMRAM 5.25.0 — New home on GitHub, a better Security page

- **Updates keep working after the move** (user: "the repository got moved - users that have the program must not be
  left behind"): YUMRAM now lives at **github.com/bmjsoftware/YumRam**. The updater asks the new address first and the
  old one as a fallback (GitHub forwards it), and a saved old address is moved to the new one by itself. Every link in
  the program (report a problem, project page, community data, the installer's "about" link, the README) points to the
  new home.
- **Security page in sections** (user: "better security page", "add more tabs if needed"): All • Protection • Threats &
  scans • Network • Privacy • Browsers, each showing how many lines need a look.
- **Privacy**: which apps used your **camera, microphone and location**, and when (newest first), whether one is using
  it right now, and a warning when the app runs from a temporary or download folder - with a button to Windows'
  privacy settings to block it.
- **Network exposure** (TCPView / GlassWire-style): which programs accept connections from other computers, on which
  ports, besides Windows' own services.
- **Check on VirusTotal**: suspicious files found by the threat check get a second button that opens VirusTotal for
  the file - only its SHA-256 leaves the PC, and only when you click.
# YUMRAM 5.24.0 — Updates that finish for real, forced uninstall, speed & latency test, file types

Your TODO list this round, plus research into Revo Uninstaller, TreeSize, AIDA64's latency test and OCCT.

- **Program updates finish, or say why** (user: "OpenOffice won't update", "TranslucentTB showed not updated, then
  gone", "wait for the response before confirming"): OpenOffice failed every time with code 1603 because its
  installer needs administrator rights and ran without them. Now winget's own result is read and explained in plain
  words; programs that need administrator rights are retried together behind **one** Windows permission prompt; and a
  line only says **Updated ✓** after YUMRAM has read the installed version again. Programs whose installer "succeeds"
  without changing the version are named (they update themselves), and an update that removed the old version but did
  not install the new one says so.
- **Update count stays current**: the Updates badge refreshes in the background every 4 hours (read-only, never in a
  game; `UpdatesAutoCheck=false` turns it off), and coming back to the Updates page re-checks when the list is older
  than 20 minutes - no more pressing Check again.
- **Intelligence** (user: "always leaves 5/6 Microsoft items for review", "reload doesn't work", "couldn't research
  Roblox or VoiceMeeter"): Windows' per-user services ("Clipboard User Service_18fc80") get a new suffix every sign-in,
  so old copies piled up unresearched - they now have one stable name and old copies are removed; saved items that are
  not running (a stopped service) are researched too. **Re-check all** replaces Reload and really researches every item
  from scratch. Research now uses YUMRAM's program guide, so RobloxPlayerBeta, VoiceMeeter and similar files are
  identified (Roblox as a protected game).
- **Forced uninstall** (user: "uninstall couldn't find Roblox"; Revo Uninstaller): programs with a Start menu or
  desktop shortcut but no entry in Windows' installed-programs list are listed as "not in Windows' list". YUMRAM
  removes them itself - folder, shortcuts and settings, shown first, files to the Recycle Bin, registry backed up.
  On the test PC it found 966 MB GitHub Desktop had left behind.
- **BIOS** (users: "BIOS date incorrect", "takes you to the download centre"): Windows' BIOS date was shifted to the
  day before by the time zone, and a numeric date (06/03 vs 03/06) read as months off. The firmware's own date is
  shown spelled out ("built 16 Jun 2026"), explained as the build date, and the button opens **this model's BIOS
  page** (ASUS by model code, Dell and Lenovo by service tag).
- **Speed & latency test** (Health check; user: "show RAM latency, same with CPU and GPU"): RAM latency and L1/L2/L3
  cache latency measured with a random pointer chase (like AIDA64), RAM type / speed / channels and its standard CAS
  latency, and the graphics card's PCIe link (gen and lanes, now and maximum). **OCCT** (user: "incorporate OCCT"):
  opened when installed, otherwise installed with winget in one click for full stress tests (free, not open source,
  so not bundled).
- **File types** (Disk cleanup › What's using my disk; TreeSize-style): every file in the measured folder grouped by
  kind - videos, pictures, games, installers, programs… - with share bars. No extra disk time.
- **Runs for nothing** (user: "not bloat, but processes doing nothing"): services that start with Windows for hardware
  this PC does not have (no printer, Bluetooth, card reader, fingerprint reader, location off…) appear in Windows bloat,
  where each can be set to start only when needed (exact Undo); the Health check also names windowless background
  programs that sit idle while holding memory.
- **Licence**: YUMRAM is free software under the **GNU GPL v3 or later** (LICENSE, a header in every source file, the
  About page, and the licence in the release zip).
# YUMRAM 5.23.0 — Hardware health, browser extension audit, tidy up, more app caches

Research this round: BleachBit's open-source cleaner definitions (110 programs), Czkawka (open-source duplicate /
empty-folder / broken-file finder), and what security suites check in browsers.

- **Hardware health in the Health check** (user: "do more than just cleaners"): **battery wear** - how much charge it
  still holds compared with new, from Windows' battery report (no administrator) - and **drive health** from Windows'
  storage status (wear and temperature too when running as administrator). A badly worn battery or failing drive is a
  "fix this" line with plain advice.
- **Browser extension audit** (Security): every extension in Chrome, Edge, Brave, Vivaldi, Opera and Firefox, with
  real names (localized names resolved). Extensions that did not come from the official store (or, in Firefox, are
  not signed by Mozilla) get their own line - a common way adware and data-stealers get in - with Show its folder.
- **Tidy up** (Disk cleanup › What's using my disk, Czkawka-style): **broken shortcuts** on the Desktop and in the
  Start menu (pointing to programs that are gone; ticked) and **empty folders** in the folder you choose (not ticked -
  programs sometimes expect them; app-data, dot- and program folders are never offered). Ticked ones go to the
  Recycle Bin.
- **More app caches** from BleachBit's definitions: Slack, Claude desktop, Java, Adobe Reader, GIMP, VLC album art,
  Zoom logs and Microsoft Office diagnostic logs - caches and logs only (never recordings, messages or settings;
  Claude Code's own data is never touched).
- **Weekly health check reminder**: a tray note when the last check is more than 7 days old (not right after start,
  at most every 3 days, never during a game; `HealthReminder=false` turns it off).
- **Problems solved, not worked around** (user: "don't work around problems, solve problems"):
  - *Battery reading*: a single reading can be far off - on a real laptop the charge gauge jumped between 10% and
    64% week to week. YUMRAM now uses Windows' capacity history: one value per week (that week's highest, since a
    gauge that has not seen a full charge reads low), median over 6 months - 45% on that laptop instead of 10% - and
    says when the gauge is unstable, with how to calibrate it.
  - *Free RAM shortcut taken*: when Ctrl+Alt+R (or the shortcut you chose) is taken by another program, YUMRAM uses the
    first free alternative (Ctrl+Alt+Shift+R, Ctrl+Alt+F10, Ctrl+Shift+F10) and says so, instead of having no shortcut.
  - *Browser extensions*: names with ™ or — were garbled (extension files are UTF-8 without a BOM and Windows
    PowerShell read them as ANSI); now read as UTF-8. Checked on a real Chrome with three profiles (12 extensions).
- The guard test that YUMRAM never changes power plans now allows exactly one read-only command (the battery report).
- Tests: HardwareExtensionsTidyTest (fake browser profile, real dead shortcut, empty-folder rules, tidy removal,
  battery/drive readings, caches); the UI test runs Tidy up.

# YUMRAM 5.22.0 — Organized sidebar with badges, a better mini bar, no double bars, donations

- **Sidebar in sections** (user: "organize it better like an expert"): MONITOR (Overview, Health check, What's
  running, Reclaim Center), CLEAN UP (Disk cleanup, Uninstall programs, Startup apps, Windows bloat), PROTECT
  (Security, Updates), KNOW YOUR PC (Intelligence) - grouped the way Windows 11's own navigation is. The list scrolls on
  short windows; the headings hide in the compact (icons-only) sidebar.
- **Count badges** (like CCleaner's 2026 menu): Health check shows how many things to fix (red), Security how many to fix
  or look at, Updates how many updates are waiting - from the open pages, or the last health check.
- **Better mini bar** (user request; like TrafficMonitor): right-click to choose what it shows (RAM, CPU, GPU, disk,
  network), hide the buttons for a compact numbers-only bar, lock it in place, or make it 85% / 70% see-through. Free
  RAM, Open and Hide are in the menu too. Remembered in the settings; it never ends up empty.
- **No double loading bars** (user: "I don't want double loading bars"): on the Intelligence page the sidebar no longer
  repeats the scan with a second bar - the sidebar line is only for work on a page you are not looking at.
- **Donations**: YUMRAM's page is donatr.ee/bigmanjer - the **Support YUMRAM** button on the About page, a README
  section and GitHub's Sponsor button (`.github/FUNDING.yml`). Settings saved with an empty link use this page; `off`
  hides the button.
- **Cleaner Overview**: the header shows the Free RAM shortcut only when it works; "the shortcut is used by another
  program" is shown in Settings instead.
- Tests: the UI test checks the mini bar menu (items, buttons, see-through, lock, never empty) with pictures of both
  looks, one bar on the Intelligence page, and the Support button's link.

# YUMRAM 5.21.1 — Health score on the Overview, ready for donations

- **Health score on the Overview**: the header shows the last health check ("✚ Health 75 · 1 to fix ›"), orange when
  something needs fixing or the check is more than a week old; click it to open the Health check. It updates as soon
  as a check finishes.
- **Support YUMRAM button** (About): appears once a donation link is set (`DonateUrl` in the settings). Only https links
  to known donation sites are used - GitHub Sponsors, Ko-fi, Buy Me a Coffee, Liberapay, Open Collective, PayPal.me,
  Patreon - so a wrong or tampered setting can never send anyone elsewhere. Hidden until then.
- Double-checked: the 5.21.0 installer installs silently into a test folder with all files, every page's layout opens
  from the installed copy, and the updater's developer-folder guard stays off for installed copies.
- Tests: donation link rules (accepted sites; http, look-alike domains and non-donation pages refused); the UI test
  checks the Overview health link.

# YUMRAM 5.21.0 — One-click health check, duplicate file finder

Compared with CCleaner, Wise Care 365, Glary Utilities, Advanced SystemCare and Microsoft PC Manager, the two things
YUMRAM was missing were a one-click health check that ties every tool together and a duplicate file finder.

- **Health check** (new page under Overview): one click runs every check YUMRAM has - protection gaps, the threat
  check, ClamAV (installed, virus list, last scan), program updates, driver and firmware updates, a restart waiting
  for updates, long uptime, junk, free space on the Windows drive, startup apps safe to turn off, Windows bloat,
  broken uninstall entries and open Wi-Fi without a VPN - and gives one score (100 minus 15 per problem and 5 per
  thing worth a look, capped so one area cannot sink it). Each line says what it means and opens the page that fixes
  it. It runs in the background with its own progress bar ("Checking Program updates… 4 of 12"); a check that fails
  becomes a line, never a broken report. Left out on purpose: "registry cleaning" (no measurable gain, a known cause
  of breakage).
- **Duplicates** (Disk cleanup › What's using my disk): finds exact copies - same size, same first/last 64 KB, same
  full SHA-256 - of files of 1 MB and more in the folder you choose, biggest waste first. The oldest copy of each is
  kept, the others are ticked; **Move ticked copies to Recycle Bin** shows the total, and one copy is always kept even
  if you tick them all. Windows, program folders, links, `.git` and `node_modules` are skipped.
- Tests: HealthAndDuplicatesTest (score rules, an offline health report with every check, true copies only, one copy
  always kept); the UI test runs the health check (its own bar, no second bar), opens a line's page and finds
  duplicates in a test folder.

# YUMRAM 5.20.0 — VPN check, ClamAV on its own, update what you tick, one loading bar, sharper text

- **VPN check** (Security page; user: "what are we doing about VPN?"). *What websites see* - press **Check my
  connection** and YUMRAM shows the country and network provider websites see (asked from Mullvad's public connection
  check, works with any VPN, only when you press it), and spots a **leak**: VPN connected but websites still see your
  own provider. *This network*: open Wi-Fi (no password) without a VPN is flagged, and YUMRAM warns once per open
  network from the tray. The VPN line opens your VPN app, or connects Mullvad directly. **Full leak test in the
  browser ›** opens the DNS-leak check. Wi-Fi details are read from the saved network profile when Windows' Location
  setting is off.
- **ClamAV works on its own** (user: "adapt ClamAV and improve it"): **Check new downloads automatically** (opt-in) -
  each new file in Downloads is scanned once it finishes downloading, a threat gives a tray notice and a line in
  Security; **Update the virus list every day** (on). A scan that could not read a few files counts as finished and
  says how many.
- **Update selected** (user: "ability to update all or selected"): tick-boxes on programs, drivers and firmware,
  **Select all**, **Update selected (n)** - programs one after another, then drivers and firmware together with one
  Windows permission prompt - and **Update all programs**.
- **One loading bar** (user: Intelligence had two bars): the shared bar at the top of a page only shows when the page
  has no bar of its own (Intelligence's activity card, a disk clean, a ClamAV scan, an install).
- **Sharper text** (user: "double check fonts"): Windows 11's own UI font (Segoe UI Variable; Segoe UI on Windows 10),
  titles in its Display cut, and a tidier size scale (10.5 → 11, 12.5 → 12, 13.5 → 14, 23 → 24; numbers in cards 22).
- **GUI review fixes:** What's running's last column header was cut off; About lists Security and ClamAV, Updates and
  Windows bloat; the Free RAM result on the Overview has room for three lines.
- **Uninstall:** a program file that only names its framework ("Electron", "Squirrel", "Java(TM) Platform SE binary")
  or repeats the program's name is no longer shown as its description.
- Tests: VpnTest (Wi-Fi text, leak verdicts, rows), ClamAV background watch, description rules; the UI test checks
  the VPN rows, the ClamAV switches, tick / select all / untick on Updates, and one bar during a ClamAV scan.

# YUMRAM 5.19.1 — The update button becomes a progress bar

- **Updating shows as a loading bar** (user: the "Update to …" button should switch to a loading bar while it
  updates). On the Updates page the button is replaced, while it works, by a bar that says what is being installed
  ("Updating FFmpeg to 9.1…"), "n of N" for Update all, and the time so far; the button comes back when it is done.
  Driver and firmware installs show the same bar.
- The list marks each program as it goes: **Updating…**, then **Updated ✓** or **Not updated**, and the row keeps its
  place in the list; the PROGRAMS count only counts what still needs updating.
- Tests: the UI test simulates an update (nothing is installed) and checks the bar, the count, the row and the button
  coming back.

# YUMRAM 5.19.0 — ClamAV built in; a new Updates page for programs, drivers and firmware

- **ClamAV is YUMRAM's virus scanner** (user: "go with ClamAV since it's open source"). The Security page has a ClamAV
  panel: **Install ClamAV** downloads the official Windows build from Cisco Talos' GitHub releases, checks it against
  the SHA-256 GitHub publishes, and unpacks only the program files (no debug symbols, no installer, no administrator)
  into YUMRAM's own folder; **Update virus list** runs freshclam into that folder (about 110 MB the first time);
  **Quick scan** (Downloads, Desktop, Temp, Startup folders and every program that starts with Windows), **Full scan**
  (every fixed drive) and **Scan a folder…** run with live progress (files checked, what is being scanned) and a
  **Stop** button. Finds appear in the list with **Move to quarantine**; quarantined files are kept under a name that
  cannot run and can be **put back** or **deleted for good**. Honest notes stay: ClamAV scans when you ask (no
  real-time guard on Windows) and independent tests find it catches fewer threats than commercial antivirus.
- **New Updates page** (user: "we need one for updating programs and drivers and firmware"). One list:
  program updates (winget; one at a time or **Update all programs** with progress), driver and firmware updates
  from the hardware makers' catalogue Windows Update uses (read without administrator; installed only the one you
  pick, Windows asks for permission; firmware warns to plug in the charger), the BIOS / UEFI version and its age with
  a link to the PC maker's support page (ASUS, Dell, HP, Lenovo, Acer, MSI, Gigabyte, ASRock, Surface, Samsung,
  Razer), the graphics driver with the chip maker's page, and Windows' own waiting updates (left to Windows Update).
  Program updates moved here from Security. The page is kept alive like the others.
- Fixes found by the new tests: lookups that took the first item of an empty list stopped the page in PowerShell's
  strict mode; a list `.Add()` leaked a number into the scan result.
- Tests: ClamAvTest (package filter, scan targets, a real scan with a harmless custom signature, quarantine move /
  put back / delete), UpdatesTest (rows for driver / firmware / BIOS / graphics / Windows, maker links, the install
  script refuses anything but update IDs, live read-only lookups); the UI test scans a folder with ClamAV, quarantines
  the find, and opens the Updates page.

# YUMRAM 5.18.2 — Pages keep working when you leave them; one loading bar, one scan button

- **Pages no longer reset** (user: "when you click off a page in the middle of a task the screen resets"). Disk
  cleanup, Uninstall programs, Security, Startup apps and Windows bloat now stay alive like Intelligence always did
  (the Windows 11 "page cache" pattern): a clean, an uninstall, a security check or an app update keeps running while
  you look at another page, and the page comes back exactly as you left it.
- **You can see work running elsewhere**: a dot after the page's name in the sidebar (hover it to read what it is
  doing) and a line with a progress bar above Settings - click it to go back to that page.
- **One loading bar** (user: "why can't we have all loading bars the same"): every page shows the same bar in the same
  place - the top of the page - while it works. Every bar in YUMRAM now has the same look (6 px, rounded, accent
  colour). "Working, length unknown" is now a moving band; before it was a still, half-faded bar that looked frozen.
- **One scan button, one place** (user: "scan button should be in the same place"): "Check again" / "Run scan" is the
  right-most button in the page header on every page, with the same style. The Done / Close buttons are gone from
  pages inside the main window (the sidebar is how you move; on a kept page they would have thrown the page away).
- **Updater fix**: YUMRAM never updates itself over a git (developer) folder any more - a running copy installed
  5.18.1 over uncommitted work. Installed copies update as before.
- Tests: the UI test starts a Security check, leaves for Disk cleanup, checks the page is kept with its dot and
  sidebar line, comes back to the finished results, and checks the shared bar; the update test covers the git guard.

# YUMRAM 5.18.1 — Uninstall explains every program

- **What is it?** (user: "explain each item, or a quick Google search, so the user can decide without researching").
  Every program in Uninstall programs now says in plain words what it is - its own file description plus a category
  (game, game launcher, runtime other programs need, hardware software, browser, chat, PC cleaner...) and who makes
  it - before our advice. **Look it up** shows a short Wikipedia summary right in the panel (only the program's name
  is sent, only when you click; the article must clearly be about that program, otherwise YUMRAM says so; cached 30
  days; follows the online-research setting). **Search the web ›** opens a search in your browser.
- Tests: categories and descriptions; the UI test looks up League of Legends and shows the summary.

# YUMRAM 5.18.0 — Security page, better uninstall, disk cleanup without Windows' tools, much more Windows bloat

- **New page: Security** (sidebar). Reads the protection you have - **any** antivirus (Bitdefender, ESET, Norton… via
  Windows Security Center, not only Microsoft's), firewall, administrator prompts, Secure Boot, disk encryption,
  Remote Desktop, SMBv1, Windows updates and your VPN (any brand; installed VPN apps can be opened). Defender
  details only when Defender is the one protecting you (real-time, virus list age, tamper protection, adware / PUA
  blocking with a one-click turn-on, ransomware protection, exclusions). Memory integrity is shown as "your call"
  only - it blocks undervolting tools such as ThrottleStop.
- **YUMRAM's own threat check** (no outside engine): the places malware hides - Run keys and Startup folders,
  scheduled tasks, services running from user/temp folders, hidden WMI triggers, a hijacked hosts file or proxy,
  browser policies forcing extensions - with signer checks; it only reports. Tested with a fake malware-style entry.
- **App updates**: lists programs with a newer version (22 on the test PC) and updates one on request.
- **ClamAV (open source)**: optional second-opinion scan of Downloads when you install ClamAV yourself (its virus
  list is kept in YUMRAM's folder - no administrator). Honest note in the app: ~60% detection in an independent test.
- **Recommendations without Microsoft**: Bitdefender Free; avoid Avast/AVG (FTC 2024) and Kaspersky (US ban 2024);
  second-opinion scanners (Emsisoft, ESET Online Scanner, AdwCleaner, ClamAV); Proton VPN / Mullvad (open-source,
  audited apps). Links open the official sites; nothing is downloaded by YUMRAM.
- **Uninstall programs - fixed** (user report: an uninstalled program stayed in the list and an empty table with
  only a header and "OK" appeared). Programs listed twice (64- and 32-bit entry) are now one line; an entry whose
  program is gone (Windows Installer no longer knows it, or its uninstaller file is missing) is shown as
  **Broken entry** with "Clean up broken entry…" (entry backed up to .reg, then removed, plus leftovers) - like
  BCUninstaller's orphans / Geek's forced removal. 32-bit entries are backed up from their real WOW6432Node path. The
  empty leftovers table is hidden. A program whose folder still has files is never called broken.
- **Uninstall**: a Windows restore point first when YUMRAM runs as administrator (like Revo); **History** button
  (uninstall-history.txt).
- **Disk cleanup without Windows' tools** (owner: "I want the program to do it, not Windows"): DISM component
  clean-up and Windows Disk Cleanup (cleanmgr) are gone; the Recycle Bin and Delivery Optimization are cleaned by
  YUMRAM's own code; **Windows.old** and upgrade leftovers are removed by YUMRAM itself (takes ownership where Windows
  locked files; links never followed). Storage Sense link removed. Side effect: the Recycle Bin size is now right -
  Windows reported deleted folders as 0 bytes (12 KB shown vs 979 MB really there on the test PC).
- **Windows bloat**: 28 more apps (Bing Search, Paint 3D, 3D Viewer, OneNote for Windows 10, Mobile Plans, promoted
  games and apps…) and 12 more settings (Microsoft account nags in Start, feedback pop-ups, suggested actions,
  background game recording, recent files in Start / File Explorer, Spotlight desktop icon, Task View button, big
  search box, activity history, Edge startup boost / background / sidebar / shopping, Chrome background mode) - all
  undoable exactly. Research: Win11Debloat, WinUtil, O&O ShutUp10++.
- Tests: new SecurityTest; UninstallerTest (broken entries), DiskCleanupTest (forced delete, no Windows tools),
  WindowsBloatTest; the UI test opens Security.
# YUMRAM 5.17.2 — YUMRAM now stands for "Yume's Ultimate Machine Rescue And Maintenance"

- **The name has a meaning** (owner's choice): **Y**ume's **U**ltimate **M**achine **R**escue **A**nd
  **M**aintenance - named for Yume. Shown on the About page (under the name, with "Named for Yume 💜") and at the
  top of the README. The program, installer, settings and updates keep the name YUMRAM, so nothing changes for
  anyone who has it installed.
- About: the keyboard shortcuts now include Disk cleanup (Ctrl+9) and Uninstall programs (Ctrl+0).

# YUMRAM 5.17.1 — Disk cleanup: progress bar, "finished", list updates by itself

- **Progress bar while cleaning** (user: "loading bar indicating when clean is finished, then update automatically").
  Disk cleanup used to show only "Cleaning 7 categories…" in the footer until it was done - with Windows' own tools
  that can be minutes with no sign of life. Now a bar in the "Safe to clean" header shows which category is being
  cleaned, how many are done, how much is freed so far and the time ("Cleaning: Browser caches… 3 of 7 • 412 MB •
  14 s"; Windows' own tools say "a few minutes"). When it ends the bar turns green - "Finished - freed X. Updating
  the list…" - the list is measured again by itself and the bar then says "List updated" with how long it took.
  "Check again" hides it. In the header line, so the list keeps all its room.
- Tests: the disk cleanup test checks the progress counts (without deleting anything); the UI test checks the bar
  mid-clean, runs the real clean flow end to end (on categories that are skipped without administrator) and checks
  that it ends "finished" with the list re-measured.
# YUMRAM 5.17.0 — Uninstall programs (with leftover clean-up)

- **New page: Uninstall programs** (sidebar, <kbd>Ctrl</kbd>+<kbd>0</kbd>; user: "having ability like IObit
  Uninstaller"). Lists every desktop program (all users and this account) and every Store app with its size and
  install date, biggest first, with search, sort (size / name / date) and plain advice: *Careful* for drivers,
  hardware tools, runtimes (.NET, Visual C++, DirectX) and codecs; *Your call* with a note for anti-cheat and
  antivirus. Windows updates, system components and child entries are hidden. Measured on the test PC: 98 desktop
  programs in about 0.15 s, 37 Store apps read in the background.
- **Uninstall** runs the program's own uninstaller (Windows Installer programs with `msiexec /x`, Store apps with
  Windows' own removal); Windows asks for administrator approval when the program needs it. YUMRAM waits until
  Windows no longer lists the program (also for uninstallers that hand off to a copy and exit) and can stop waiting.
- **Leftovers**: afterwards YUMRAM looks for what was left behind - the install folder, folders with the program's
  exact name in Program Files / ProgramData / AppData, Start menu and desktop shortcuts, and its registry settings -
  and lists them with sizes. Strict on purpose: never a folder with a merely similar name, a shared folder
  (Microsoft, Common Files...), a folder another installed program uses, or one with a program running from it.
  Settings folders in AppData are listed but not ticked (they may hold your own files). Folders and shortcuts go to
  the **Recycle Bin**; registry keys are first saved to a `.reg` file (double-click to restore, "Open backups");
  a list of what was removed is kept in `uninstall-last.txt`.
- YUMRAM cannot uninstall itself while it runs; for YUMRAM the page points to Settings > Apps.
- New test `Tests\UninstallerTest.ps1`: installs a fake program for this account only, uninstalls it with its own
  uninstaller, checks that exactly the right leftovers are found and ticked (a similar-named folder and a folder used
  by another program are not), removes them, and restores the registry backup. The UI test checks the new page.
- README: feature row and picture; competitor review and architecture updated.
# YUMRAM 5.16.4 — "What's using my disk" really works; anti-stutter while gaming; competitor review

- **What's using my disk, rebuilt** (user: "that whole section doesn't really work"). Measured: a scan of C:\ took
  85 s on the test PC (983,000 files) and showed nothing until the very end, the page never scanned by itself, and
  only about two rows fit. Now the folders appear at once and each gets its size as soon as it is measured
  (biggest first, "15 of 18 folders done"), Scan becomes **Stop** while it runs, double-click / Up start a new scan
  right away, the last result is remembered (also after a restart), the section has its own status line and more
  room, and folder rows take one line. Checked on the test PC's screen: C:\ (Program Files (x86) 129 GB, Users
  86 GB...), double-click into a folder (2 s), biggest files.
- **Anti-stutter while I play** (Settings > Gaming, **off by default**, administrator): ISLC-style - while a game runs,
  when free memory is below 1 GB and Windows' standby cache is above 1 GB, the standby cache is emptied, at most
  every 30 s. Measured: standby 5.4 GB -> 0, free 0.16 GB -> 5.5 GB; the clearing and the first opening of the
  memory counters run in the background (window thread 20-32 ms per check, every 5 s, only while a game runs).
- **Competitor review updated** (`Docs/COMPETITIVE-REVIEW.md`): pros, cons and what is still open versus Mem Reduct,
  ISLC, Process Lasso, WizTree/WinDirStat, BleachBit/CCleaner, HWiNFO, PC Manager and others.
# YUMRAM 5.16.3 — Disk cleanup "Select all" really ticks everything; startup names without account IDs

- **Fix: Disk cleanup "Select all" left some categories unticked** (user: "Select all doesn't tick everything"). It
  skipped categories with nothing to clean right now (on the test PC: Crash dumps, Graphics driver installer
  leftovers, Recycle Bin), so it looked broken. It now ticks every category that is not locked (locked = needs
  administrator), and rebuilds the list so every box shows its tick. The UI test now checks the real tick boxes on
  screen, scrolling row by row; it fails on 5.16.2's code (naming those three) and passes now.
- **Startup apps: names no longer show the Windows account's security ID** (e.g. `GHelper_S-1-5-21-...` is shown as
  `GHelper`) - unreadable and an account identifier that does not belong on screen or in screenshots. The real task
  name is still used to turn it on or off. Found in the full visual check (user: "double check everything visual and
  functions"); the startup test checks it.
- Disk cleanup: more space between "Clean selected" and "Select all". About mentions temperatures.
- README pictures re-taken (5.16.3: flat labels, temperatures, Select all, clean startup names).
# YUMRAM 5.16.2 — looks like YUMRAM, not PowerShell; temperatures; flat labels; Disk cleanup Select all

User: "make it not look like a PowerShell program - the top bar and the taskbar". YUMRAM runs inside Windows
PowerShell, so Windows showed PowerShell's blue icon in the title bar and on the taskbar, grouped YUMRAM with other
PowerShell windows, and "Pin to taskbar" pinned PowerShell. Seen on the test PC's screen, then fixed:
- **YUMRAM's icon** in the title bar and on the taskbar (every YUMRAM window, dialogs included).
- **Its own taskbar identity** (AppUserModelID `YUMRAM.App`): its own taskbar button, and pinning it pins
  `YUMRAM.exe` with YUMRAM's name and icon.
- **A dark title bar in YUMRAM's colours** (dark purple bar, light text, purple border) instead of the Windows accent
  colour (orange on the test PC). Windows 11; Windows 10 gets Windows' dark title bar.
- New `UI\WindowChrome.ps1`; the responsiveness test checks the icon, colours and identity are applied.
- **Temperatures** (user: "showing temps would be nice"), top-right on the CPU, GPU and Disk cards, green / amber /
  red: CPU area from Windows' thermal zone counter, NVIDIA graphics from the NVIDIA driver (`nvml.dll`) - read only
  while the chip is awake (busy or holding memory) so a sleeping laptop GPU is never woken (shows "asleep"), disks
  from Windows' drive health data (administrator; some drives do not report it). No extra drivers: tools that read
  CPU sensors directly install kernel drivers (e.g. WinRing0, which Windows now flags). Read in the background
  sampler every ~5 s (disks every 60 s); test PC: CPU 84-93 °C under load, GPU 73-76 °C.
- **Flat status labels** (user: "no circle/oval bubbles, looks like PowerPoint"): "On target", "Watching", "ACTIVE",
  sidebar mode and monitoring state are plain coloured text; advice tags in lists are small rectangles.
- **Disk cleanup: Select all** (ticks every category that can be cleaned; click again to untick) and **fix: a tick
  disappeared when the list was scrolled** (the list re-reads each row when it redraws; ticks were not stored on the
  row - the clean itself used the right list). The UI test checks both.

# YUMRAM 5.16.1 — Overview graph fixed; overclock/undervolt tools left alone; pages open faster; new screenshots

- **Fix: the Overview graph stayed empty in 5.16.0.** When the graph code was sped up, one line was lost; the graph
  then failed on every redraw (strict mode) and the error was caught silently. Found while re-taking the README
  pictures (user: "double check graphs working?"). The UI test now checks that the graph really draws lines.
  **Correction to the 5.16.0 notes:** its "graph 38 -> 4 ms" and "window thread 17 % -> 11 %" were measured with the
  broken graph (it failed before drawing). Measured again with the fix: graph **38 -> ~13 ms** per redraw (the live
  30-second view is now built in one compiled call per line); window thread with the Overview open about the same
  as 5.15.9. The start-up and hidden-in-tray gains of 5.16.0 do not involve the graph and stand.
- **Overclock / undervolt tools are never touched** (user: "I may have undervolted my GPU and overclocked my CPU").
  YUMRAM never changes clocks, voltages, power limits, fan curves or power plans (a test now checks there is no
  power-plan code). In addition, the tools that apply those settings - MSI Afterburner / RTSS, AMD Ryzen Master,
  Radeon Software, NVIDIA app, ThrottleStop, Intel XTU, EVGA Precision, ASUS GPU Tweak / Armoury Crate, Legion
  Toolkit, OMEN / Alienware / MSI Center, FanControl, HWiNFO and others - are now never trimmed by RAM care or Free
  RAM and never held back by CPU care, whatever the settings say.
- **Fix: Settings > CPU > "Never hold back" could show `system.collections.specialized.ordereddictionary`.** A name
  list loaded from config.json could lose its shape (PowerShell turns `[]` into nothing and a one-item list into a bare
  value), was saved as `{}`, shown as a .NET type name and saved back as an entry when Apply was pressed (found on
  the test PC's real config while taking the screenshots). Lists now keep their shape, and on start the four name
  lists drop such entries (harmless - no program has that name - but wrong).
- Live readings: CPU and disk are read before the GPU adapter list (which compiles a helper the first time), so the
  Overview shows numbers sooner on a busy PC.
- **Screenshots:** the README gallery shows 5.16.1, now with Disk cleanup. `Tools\Capture-Screenshots.ps1` takes
  them from the real app and hides the Windows user and computer name.

| Opening (test PC, real data) | 5.16.0 | 5.16.1 |
|---|---|---|
| Intelligence (first time) | 1.1-1.3 s | **0.6 s** |
| What's running | 0.8-1.1 s | **0.7 s** |
| Window up and responding after start | ~5 s | **3.3 s** |

- **Intelligence:** building the list asked "is there a manual decision for this program?" for every record (~1 ms
  each, ~600 ms for 521 records) even with no saved decisions. With none saved it is skipped; with decisions the
  same lookup runs as before (identity keys are now remembered, file path built without a slow cmdlet). Merge:
  ~740 ms -> ~170-210 ms.
- **What's running:** program details (path, description, company) are kept for the whole session and read once in
  the background after start, instead of reading ~100 program files each time the page opens.
- **Repository:** ARCHITECTURE (5.16: background readers, responsiveness rule, helper cache, live readings off the
  UI thread) and CONTRIBUTING (UI test, Actions run by hand, new rules for slow calls and C# helpers) updated;
  GitHub checked: 0 open issues/PRs, all three branches on the same commit, 12 published releases with assets.

# YUMRAM 5.16.0 — starts 2.5 s faster, uses less CPU in the background

Measured on the test PC against 5.15.9 (same machine, same data):

| | 5.15.9 | 5.16.0 |
|---|---|---|
| Loading the program (every start after the first) | 3.7-4.2 s | **1.4-1.5 s** |
| Overview graph, per redraw (twice a second) | 38 ms | **4 ms** |
| Window thread while the Overview is open | 17 % of a core | **11 %** |
| Whole YUMRAM, Overview open, monitoring on | 26-34 % of a core | **21 %** (1.3 % of the whole CPU) |
| Whole YUMRAM, hidden in the tray, monitoring on | 13 % of a core | **~10 %** (0.6 % of the whole CPU) |

- **Compiled helpers are cached.** Every start compiled the same 11 small C# helpers (each start of the C# compiler
  took 220-430 ms - ~3 s per start). They are now compiled once into `Runtime\TypeCache` inside YUMRAM's folder
  and loaded from there (~10-20 ms each). The name carries a hash of the code, so an update compiles changed helpers
  once; a missing or damaged file falls back to the old compile. Never packaged, kept across updates.
- **The Overview graph** builds its lines in compiled code from number arrays (was a PowerShell object per point).
- **Rings** are only redrawn when their value (0.1 %) or colour changes.
- **CPU cards** are drawn at most once a second (CPU care ticks once a second) and not while YUMRAM is hidden.
- Found while measuring: the first ~40 s after start YUMRAM's background start-up work (workers, caches, preload)
  uses about a third of a core; steady state is the numbers above.

# YUMRAM 5.15.9 — no more "Not responding" after start, much less lag

User report: "program lagging, at first it said not responding, then responded" - "should run with minimal lag to no
lag". Measured with a new freeze meter (a watcher asks the window for an empty job every 50 ms at input priority and
records every wait over 200 ms) on a copy of the test PC's real data, every page opened in turn:

| Moment | 5.15.8 | 5.15.9 |
|---|---|---|
| ~2 s after the window appears (the "Not responding") | 4,742 ms | **232 ms** |
| Every What's running refresh (every 2 s) | up to 716 ms | **under 200 ms** |
| Opening What's running | 1,769 ms | 805 ms |
| Opening Intelligence | 1,408 ms | 1,095 ms |
| Reclaim Center / Settings / Disk cleanup / About | up to 605 ms | under 200 ms |

- **Live readings (CPU, GPU, VRAM, disk) are taken in the background.** Windows opens these counters slowly the first
  time (GPU 1.5 s, CPU 1.1 s, disk/adapters 0.65 s) and that happened on the window thread. A background sampler now
  reads them every ~2 s while the Overview or mini bar is on screen; the window only copies the latest numbers.
- **CPU details (name, laptop/desktop) come from a one-off background query** instead of WMI on the window thread
  (~1 s, asked from two places on the Overview).
- **The Intelligence database is preloaded in the background** shortly after start (0.6-0.7 s with 521 records) and
  is no longer reloaded when Intelligence opens; a preload never replaces a database the window already has.
- **What's running:** CPU time of every process in one system call and main windows in one window walk (was one call
  per process, ~226 here) - the 2-second refresh no longer stutters.
- **Intelligence list:** the record check reuses one defaults table (2x faster, same result) and manual decisions
  are not re-checked on disk ~200 times in a row.
- New **ResponsivenessTest** keeps this work off the window thread (67 tests).

# YUMRAM 5.15.8 — more disk space found, repository brought up to date

- **Disk cleanup 15 -> 18 categories** (researched against BleachBit, CCleaner and Storage Sense; every location
  checked to be a re-creatable cache). On the test PC this finds **0.95 GB more (2.26 -> 3.21 GB)**; measuring takes
  ~0.3 s longer (background, the window does not wait).
  - **Store app temporary files** - only the `AC\Temp` and `AC\INetCache` folders of Microsoft Store apps, files
    older than 24 hours.
  - **Developer download caches** (pip, NuGet, npm, pnpm cache, Yarn, Go build cache) - *your call*: the next build
    downloads/compiles once more. Never projects, installed packages or the pnpm store projects link to.
  - **Old app updater downloads** (Edge / Chrome updaters' installer copies) - administrator, only files older than
    7 days.
  - **App caches** now also cover Steam's logs and crash reports and classic Teams.
  - Deliberately **not** cleaned (researched): `ProgramData\Package Cache` and `Windows\Installer` (needed to repair
    and uninstall programs), Maven/Gradle/Go module stores, Office's document cache (can hold unsynced files).
  - None of the new categories is part of the weekly automatic clean unless you tick them.
- **Repository:** the `YUMRAM.exe` committed in the repo (used when running from a clone or "Download ZIP") was still
  the 5.15.1 launcher without the 5.15.7 updater fix - rebuilt, and a test now fails if it falls behind again. README
  (update check every 15 minutes with automatic install, disk cleanup list) and ARCHITECTURE (GPU memory & network
  module, updater, Windows' own clean-up tools) brought up to date.

# YUMRAM 5.15.7 — automatic updates fixed (found by the first real update)

- **Fix: an automatic update could leave you with no YUMRAM.** First real-world update (5.15.5 -> 5.15.6 on the test
  PC): YUMRAM found, downloaded and verified 5.15.6 and closed its window, but its process stayed alive for over a
  minute (background helper threads). The updater gave up after 60 s with an error box, and Windows' "start without
  asking" task would not start YUMRAM again while the old process was still there - so nothing was running.
  - YUMRAM now **ends its process right after its window closes** (everything is saved by then). Measured: 13 ms.
  - The updater **ends a lingering old YUMRAM after 30 s** instead of giving up, and copes with a process it may not
    inspect (e.g. an administrator YUMRAM watched by a normal updater; that used to crash it).
  - If an update cannot be applied, the updater **starts the installed version again** and logs why - no blocking
    error box, no YUMRAM-less PC. The in-app updater simply tries again later.
- **Real end-to-end test:** a copy of YUMRAM started like a user would, found a local test release, downloaded and
  verified it, gave the 10-second heads-up, closed, was updated and started again as the new version - unattended,
  36 s. The automated update test now also covers a lingering old process, "nothing to wait for" and a broken update.
- Coming from 5.15.4-5.15.6: the new updater (inside the 5.15.7 package) handles the old version's lingering process,
  so the update goes through.

# YUMRAM 5.15.6 — updates as soon as they come out

- **Checks every 15 minutes** (was every 6 hours; GitHub allows ~60 unauthenticated checks an hour from one address,
  so 4 an hour is well inside it) and **installs right away** - only a running game (and YUMRAM's own work: Free RAM,
  an Intelligence scan, a disk clean, Measure games) makes it wait. It no longer waits for "a quiet moment" while you
  use YUMRAM; with the window open it gives a 10-second heads-up first. Settings: "Install new versions as soon as
  they come out".

# YUMRAM 5.15.5 — automatic updates, safer and honest disk cleanup, network speed

- **Real-PC disk cleanup test** (test PC, without administrator, default ticks only): temp files 759 MB, browser
  caches 663 MB, picture previews 141 MB, crash dumps 45 MB, app caches 136 MB - 17,000 files in 35 s. YUMRAM said
  1.7 GB freed, but the Windows drive gained 1.2 GB: Windows lets a program "delete" a file that another program still
  has open (Chrome's cache, Explorer's previews), and that space only returns when the program closes.
- **Fix:** a file is now deleted only when no program has it open (an exclusive open must succeed first); otherwise it
  is skipped as "in use". The reported number now matches the real gain (re-test: reported = real), and open
  programs are never disturbed. New test: a file open the way Chrome opens its cache is skipped, then cleaned once
  closed.
- The confirm box names open programs that hold caches ("Open now: Chrome, Discord, Steam - close them first for the
  biggest result").
- **Safer Temp cleaning** (user: "how do you know you're not deleting important things?"): files a person may have
  opened straight from an e-mail or a zip land in Temp, so documents, pictures, videos, music, archives and key files
  there are never touched, nor the folders Windows unpacks when you open a zip ("Temp1_..."). New test.
- **Spotify left out of app caches:** its folder can hold the songs you downloaded for offline listening.
- **Driver installer folders (C:\AMD, C:\NVIDIA) are "your call"**, not ticked by default - someone could have saved
  their own files there.
- **Look first, see after:** "Open folder - look before cleaning" opens each category's folder (or the Recycle Bin)
  in File Explorer; "See what was deleted" opens the exact list of files the last clean removed (category, file,
  size), written after every clean, automatic ones included.
- **Network speed on the mini bar** (download / upload, all adapters, like IObit's floating monitor), read in the
  background once a second only while the mini bar is shown.
- **Windows Storage Sense status** in Disk cleanup with a link to its settings: Windows' own long-term cleaner (old
  Recycle Bin items, old Downloads by your choice, OneDrive files made online-only) is shown rather than duplicated.

# YUMRAM 5.15.4 — updates install themselves (never published on its own; shipped in 5.15.5)

- **Automatic updates** (user: "whenever an update becomes available it gets updated"). YUMRAM now checks GitHub
  every 6 hours while it runs (was once a day and only at start-up, so a copy living in the tray for days never
  looked again), downloads a new version in the background (the window no longer freezes while downloading),
  checks its SHA-256, and installs it at the first quiet moment: never while a game runs, Free RAM, an Intelligence
  scan, a disk clean or Measure games is working, and not while you are clicking in YUMRAM. YUMRAM restarts the way
  it was (hidden in the tray or the mini bar if it was hidden); settings and data are kept and the previous version
  stays in `.previous` for rollback. On by default; Settings > General > "Install new versions automatically" turns
  it off (then the banner asks, as before). A download that fails is retried later (at most 3 times per session).
- Tests: the end-to-end update test now runs the automatic path (background download + verify + apply + rollback)
  and checks the 6-hour timing, the "never while gaming" rule and the Settings switch.
- Note: copies on 5.15.3 or older still show the banner once; from 5.15.4 on, updates install themselves.

# YUMRAM 5.15.3 — Disk cleanup button fix, deeper disk cleanup, graphics memory (VRAM) help

Compared with 5.15.2 (test PC: Ryzen 7 4800H, RTX 3050 Laptop + Radeon iGPU):

- **Fix: the Disk cleanup sidebar button did nothing** (it was not in the main window's control list; Ctrl+9 worked).
  New test: every sidebar button is registered; the UI probe clicks the real button.
- **Fix (Intelligence): "signer matches publisher" never counted** - the certificate subject was compared against the
  publisher the wrong way round. Now the publisher's distinctive words must be in the certificate's CN / O (generic
  words such as Inc / LLC never match alone). Exact developer-signed packages from a publisher with an installed
  program (Notepad++, WinRAR, AMD shell extensions) are identified. Fresh admin scan: 4 -> 0 Unknown.
- **Disk cleanup 9 -> 15 categories:** app caches (Discord, Spotify, Steam, Epic, Teams, VS Code), graphics driver
  installer leftovers, Windows logs older than 30 days, Windows Update clean-up via `DISM /StartComponentCleanup`
  (no /ResetBase), old driver packages and Windows.old via Windows' own Disk Cleanup handlers (`cleanmgr /sagerun`,
  flags removed afterwards; *your call*). "Restart as administrator" button when categories are locked.
- **Graphics memory (VRAM):** Windows' video memory manager owns VRAM; no program can free another's. YUMRAM now shows
  per-program VRAM and chip in What's running with where to turn hardware acceleration off, can move a background
  program to the power-saving chip on two-chip laptops (Windows' per-app setting, exact undo), warns once per game
  when the gaming chip is >= 90 % full, and lists the biggest users in the GPU tile tooltip. Read in a background
  runspace every 3 s only while needed.
- Clearer Settings labels, About lists the new features, "what is it for" explains Windows building blocks; Startup
  apps no longer shows the previous program's text after the selection is cleared.
- Tests: 66 (new VramTest); UI probe 82 steps.

# YUMRAM 5.15.2 — Intelligence fixes, Disk cleanup, floating mini bar, clearer Overview, plain words everywhere

Compared with 5.15.1 (measured on the test PC: Ryzen 7 4800H, RTX 3050 Laptop + Radeon iGPU):

- **CPU speed, CPU % and GPU now update while monitoring is off** (was "-- GHz", "--" and a frozen GPU).
  The Overview reads cheap Windows counters every 2 s while it is on screen (13-40 ms per read; nothing while
  hidden or on another page).
- **GPU card explained and VRAM added.** "GPU 3D" is now "GPU busy (3D)" with a tooltip (how hard the graphics
  chip's 3D engine works - Task Manager's "3D" graph). VRAM in use / total is shown per graphics chip, because
  laptops have two (busy % can come from the built-in chip while the gaming card idles).
- **Intelligence scan is easy to see:** big status, what is being looked at in plain words ("Now looking at:
  X - looking it up online on trusted sites"), a full-width bar with a percentage, a highlighted frame, and a
  "Scanning / Researching 12/40" bar in the sidebar on every page (click it to open Intelligence).
- **Scan finds everything, 4x faster:** every process, service and Store app (was the first 80 of each, which
  hid small programs like VoiceMeeter) plus classic installed programs (Settings > Apps; never scanned before).
  Signature checks run once per file, 6 at a time. Test PC: 240 items in 39.5 s -> 603 items in 8.9 s.
  Background services that hide their path from a non-admin app are matched to their service file and
  signature-checked: "Unknown" items 46 -> 18.
- **Known programs:** Roblox ("RobloxPlayerBeta" is the normal player), Bloxstrap, VoiceMeeter (all editions),
  VB-Cable, ASUS (Armoury Crate, Fn keys, touchpad, MyASUS parts) and HP (Support Assistant, Insights Analytics,
  HSA helpers, OMEN Gaming Hub, Wolf Security, printer apps) get a plain description and advice. A name alone
  never makes an unverified file trusted (it stays Unknown with a hint). Online research trusts asus.com,
  hp.com, vb-audio.com, roblox.com and other PC / device makers' sites.
- **Intelligence: Open file location** and **Look it up online** for the selected item.
- **One advice vocabulary everywhere:** *Keep* (pink), *Turn off is fine* (green), *Your call* (blue),
  *Careful* (red, not identified), with a legend on Startup apps and Windows bloat and an "Our advice" badge in
  Intelligence and What's running. Startup shows "Turn off (recommended)", "Keep on (required)",
  "Keep on (device)", "Your call"; Windows bloat "Remove (recommended)" / "Turn off (recommended)" / "Your call".
- **Intelligence identifies installed programs again (big fix).** Research read only 3 of the ~265 installed
  programs on the test PC: one program without a version number made a strict-mode error drop the rest of that
  registry hive. On a fresh first scan WinRAR, Git, GPU-Z, CPU-Z, Notepad++, the NVIDIA and Realtek drivers and
  ~40 more ended "Unknown". Fresh first scan on the test PC: **48 -> 21 Unknown, 0 left in Review**; the 21 left are
  hidden system processes whose file a non-admin app cannot read (run as administrator to identify them).
  Installed driver packages from hardware makers are now filed under Drivers / Hardware (advice: Keep).
- **Fix: a second copy of a program could show "Unknown".** When research reused a result found earlier in the
  same scan (a second Chrome / Discord / Steam process), the item inherited the previous item's status.
- **Research 3.75x faster:** 30 items 60 s -> 16 s; a fresh first scan's research ~10 min -> 3.5 min (312 items,
  test PC). Signatures are checked 6 at a time up front, each file is hashed once, the installed-program /
  service / Store / WinGet lists are split into words once per run instead of once per item, and the 4 MB cache
  and live checkpoint are written at most every 2 s instead of after every item.
- **Disk cleanup page (new, Ctrl+9):** like BleachBit / CCleaner, but every category shows its size and a plain
  explanation before anything is removed, and it never touches your files, cookies, saved passwords or browser
  history: temporary files (yours and Windows'), web browser caches (Chrome, Edge, Brave, Opera, Vivaldi,
  Firefox), picture previews, game shader caches (your call), crash dumps and error reports, Windows Update
  downloads older than 10 days, Delivery Optimization (Windows' own command) and the Recycle Bin (your call).
  Junctions / links are never followed, files in use and temp files newer than a day are skipped. Optional
  weekly automatic clean of the safest leftovers (off by default). Test PC: 2.4 GB found without admin
  (+2.5 GB of old Windows Update files with admin).
- **"What's using my disk"** (like WinDirStat / WizTree): biggest folders with share bars (double-click to go
  deeper, Up to go back) and the 50 biggest files, with Open location. YUMRAM never deletes your files there.
- **Fix: Settings > Apply no longer stops** when the administrator choice cannot be changed without admin (it
  used to save nothing else); the reason is shown in amber next to that choice.
- **Overview reorganised** (user: "cluttered, hard to understand"): the top row answers "what is my PC doing
  right now?" with four matching ring tiles - RAM free, CPU, Graphics (GPU) and Disk. Below: the History graph on
  the left and everything you can do on the right (Free RAM, automatic care, game, RAM freed, CPU care, goal).
- **Disk like Task Manager:** busy % (active time) ring, read / write speed, response time, SSD / NVMe / USB,
  free space on the Windows drive with a warning bar (red above 90 % full); per-disk details on hover (~24 ms
  per read).
- **The X button keeps YUMRAM running** in the notification area (or the taskbar when the tray icon is off);
  "Exit YUMRAM" in the tray menu, installing an update and Windows sign-out still quit. Opening YUMRAM again
  brings back the hidden window instead of an "already running" box. Settings: "The X button keeps YUMRAM
  running in the background".
- **Floating mini bar:** a small always-on-top bar (RAM, CPU, GPU, disk + Free RAM / Open / hide-to-tray) you
  can drag anywhere; the position is remembered. Open it from the Overview's "Mini bar" button or the tray
  menu, or make minimize / close use it (Settings). Reads only while visible.
- **"What is it for?"** for every item in Intelligence, What's running and Startup apps: the Windows service
  description or the file's own description, the product and maker, and the device or feature it serves
  ("Used for: sound: your speakers, headphones and microphone", "your touchpad", "the Fn keys", "anti-cheat for
  online games", ...). 70 % of running items on the test PC get a device / feature answer.
- **Plain words everywhere:** Intelligence columns "Our advice" (Keep / Turn off is fine / Your call / Careful)
  and "Checked?" instead of Risk / Status; tiles Identified / Never touched / Not checked yet / Not identified /
  Already known / Will retry. Reclaim Center: "Free for programs", "Taken from idle apps", "Real gain last
  time", plain reasons. Status bar "Live readings" instead of telemetry timings; CPU settings without jargon.
- CPU care while gaming steps in from 50 % whole-PC load (was 70 %): the focused re-test showed games starved
  at 50-55 % total load with nothing held back.
- Costs / trade-offs: the scan uses up to 6 threads for a few seconds; the Intelligence list is longer (all
  items, not 240). The research engine version is now 5.15.2, so items an older version left "Unknown" are
  researched once more (with the fixes above) on the next scan; saved categories update then.
- Tests: 65 (new LiveReadingsTest, IdentifyAndAdviceTest, PurposeAndMiniBarTest, DiskCleanupTest); UI probe 82
  steps (paused readings, rings, disk cleanup, mini bar, X button, advice badge, scan visibility), also run as
  administrator. GitHub Actions workflow is manual-only while the account's billing lock is on.

# YUMRAM 5.15.1 — CPU load reading fix, readable Store publishers, docs

- **Fix: CPU care thought an idle PC was ~100 % busy.** The one-call process snapshot (5.15.0) includes the System
  Idle Process, whose CPU time is idle time. It is no longer counted (found from a screenshot: the CPU care card
  said "PC at 99 %" while the CPU ring showed 11 %). New test: an idle PC must read as idle.
- Startup apps: Store apps show their real publisher (e.g. "Apple Inc." instead of a package ID).
- About page: up-to-date privacy and Startup texts. New `SECURITY.md`; `Docs/ARCHITECTURE.md` rewritten for 5.15;
  README screenshot gallery of every page. UI probe also captures the Startup page.

# YUMRAM 5.15.0 — Windows bloat, audit fixes

- **Windows bloat page** (sidebar, Ctrl+8). *Preinstalled apps*: only apps on a curated list are ever offered
  (Microsoft News, Clipchamp, Solitaire, Office hub, Tips, Feedback Hub, retired apps like Cortana and Skype,
  promoted games…), each marked **Remove** or **Your call** with a plain-word reason. Store, Edge, Terminal,
  Photos, Calculator, Notepad, Paint, Xbox Identity, App Installer, frameworks and non-removable packages are
  never offered. Removal is for your account (no administrator); as administrator also for new user accounts.
  Every removal is listed, and "Get it back" opens its Microsoft Store page. *Settings*: 12 ad / tip /
  suggestion / AI settings (Start suggestions, silent installs of promoted apps, lock-screen and Settings ads,
  Explorer promotions, advertising ID, Bing in Start search, Copilot, Recall, Widgets and minimum diagnostic
  data as whole-PC policies). The exact original value is saved before each change and Undo restores it
  (value **and** type; values that did not exist are deleted again). App scans and removals run off the UI
  thread. Research: Win11Debloat and winutil (both MIT) safety lists and undo model; no code copied.
- **Game CPU benchmark and learning** (`Tools\Bench-CpuCare.ps1`, Settings › CPU › *Measure games on this PC*).
  A test game (N job threads, every frame timed: average FPS, 1 % lows, p99 frame time) runs next to test
  background loads (half the CPU, saturating, bursty) with CPU care Off / Gentle / Balanced / Strong. Results
  are saved as `cpu-knowledge.json`; while a detected game is in front, CPU care uses the level that gave
  clearly better (≥ 10 %, medians of repeated runs) 1 % lows for that kind of game and load on **this** PC. No file = no change.
  CPU care pauses while the benchmark runs. `-Validate` replays the learned cases with adaptation on.
- **CPU care reacts in time under full load.** The benchmark showed it acting 4–14 s late: each check took
  0.6–4.3 s because it asked WMI for every busy program's parent (0.24 s idle, **1.7 s** under load) and opened
  ~250 processes one by one for CPU time (~0.4 s). Now one `NtQuerySystemInformation` call returns CPU time,
  parent, session, start time and memory of every process (**3.9 ms**), leak sampling runs after the
  decisions, and the worker warms up at start (the very first check under load took ~10 s).
- **Make room could fail with an error** in strict mode: records lacked `RoomFailed`/`RoomChecked`/`RoomTicks`/
  `FgBefore`, so the benchmark recorded zero make-room actions. Records are complete now; measured: medium
  test game vs a saturating hog, Off 3.9 FPS → Balanced 150 FPS → Strong 176 FPS (1 % low 102, as with no hog).
- **Startup apps: Store apps and sign-in tasks.** The page listed only Run keys and Startup folders. It now also
  lists Store/MSIX app startup tasks (same per-user switch as Task Manager) and third-party scheduled tasks
  that run when you sign in (turned off, never deleted). Test PC: 16 entries the page had missed, including
  vendor "sale" pop-up tasks. They load in the background so the page opens at once.
- **Review fixes:** every shared-state key a background thread writes now exists from the start (the shared
  dictionary was changing shape while other threads read it); the log rotates at 5 MB; RAM care's candidate
  scoring reuses CPU care's per-second CPU figures instead of a WMI query that took 0.46–0.78 s per call; the
  online-research privacy text now says that up to 4 trustworthy result pages are opened to check an answer
  (it said "nothing else"); uninstall says Windows-bloat settings stay off and how to undo them first.
- **Audit fixes** (see `Docs/AUDIT-AND-RESEARCH-2026-11.md`): automatic care no longer flushes the modified
  page list (file-cache assist at most every 10 min); automatic care closes listed apps only if you opt in;
  stale-PID guard before trimming; Free RAM busy-state race fixed.
- Tests: `WindowsBloatTest` (catalog safety, matching, removal with a stand-in remover, exact undo on a test
  registry key), `Release515Test`; UI probe opens the new page (60/60 steps).
# YUMRAM 5.14.0 — Beta: big programs trimmed in chunks, clearer graph, "applied" confirmations

YUMRAM is now **beta**.

- **Goal reached even when one program is huge.** Automatic care never trimmed a program bigger than its
  per-pass budget (Balanced 2 GB), so one large browser tab — measured here: a 2.7 GB Chrome renderer, the
  top-ranked candidate — was skipped forever. Small programs were trimmed, refilled within a minute, and a
  reachable 6 GB goal sat at 4.6–5.5 GB. Now such a program is trimmed **in chunks** (only what the budget
  and the gap allow, once a minute at most) with a soft working-set limit. **Measured on this PC:** the tab
  went 2,931 → 1,332 MB and Available RAM 4.9 → 5.8 GB. Free RAM now / Deep reclaim still trim in full.
- **CPU care no longer pauses or misleads RAM care.** (1) RAM care skipped every pass while total CPU was
  ≥ 90 %; a background program CPU care had already slowed down still filled idle CPU, so RAM care stopped
  for as long as it ran. CPU used by held-back programs no longer counts. (2) A program CPU care lowered to
  Below Normal / Idle got a "low priority = idle" trim bonus, although it is busy and its memory faults
  straight back — that bonus is gone for programs CPU care holds back.
- **Graph: two lanes instead of four crossing lines.** Top: Available RAM with your goal as a dashed line
  (below the line = below goal). Bottom: CPU and GPU. Available and RAM-in-use mirrored each other and
  crossed near 50 %; CPU and GPU sat on top of each other. Gaps in the history now show as gaps instead of
  long straight lines. Same in 30 s, 5 min, 1 h and 12 h.
- **"Applied" confirmations.** A short pop-up confirms the memory goal ("Memory goal set to 6 GB", with a
  warning when it is above what is reachable now), Settings › Apply and Mode changes.
- Tests: new `Release514Test` (chunked plan + a real 1.6 GB test program trimmed by ~600 MB with no hard
  limit left, CPU-care rules, graph, confirmations, beta).
# YUMRAM 5.13.0 — Report a problem, safer uninstall, working issue forms

- **Report a problem** (About page and tray menu): opens GitHub's bug form in the browser, filled in with
  the YUMRAM version, administrator mode, Windows version, CPU, RAM, laptop/desktop and the last 30 log lines.
  Your user name, PC name, user-folder paths and e-mail addresses are replaced before anything leaves YUMRAM.
  Nothing is posted until you press Create on GitHub (a GitHub account is needed). Titles start with
  `[From app]` so these reports are easy to find.
- **Issue forms fixed.** The bug-report and feature-request forms had a YAML error, so GitHub hid them and
  (with blank issues off) nobody but the owner could open an issue. Rewritten and checked.

- **Uninstall removes only YUMRAM.** Before, `YUMRAM.exe --uninstall` deleted the whole folder YUMRAM was
  in — if the portable zip had been extracted straight into Downloads or the Desktop, that folder went with
  it. It also removed *every* YUMRAM shortcut, sign-in entry, no-prompt task and Settings › Apps entry, even
  ones belonging to another copy. Now it deletes only YUMRAM's own files and folders, removes the folder only
  if it is then empty, removes only shortcuts/entries/task that point at this copy, and refuses to run in a
  development (git) folder. **Tested:** a fake Downloads folder kept the user's own files and folders; a second
  install kept its sign-in and Apps entries; a normal install was fully removed.
- **Release zip uses `/` in paths** (the ZIP standard). Windows PowerShell wrote `App\YUMRAM.ps1`, which
  7-Zip warns about and macOS/Linux extract as flat file names. The installer and in-app updater read both.
- **Checked against the live 5.12.0 release:** a 5.11 copy finds 5.12.0, downloads it, verifies the SHA-256
  and stages it.

# YUMRAM 5.12.0 — Leak alerts, memory combining, 12 h history, no UAC prompt (branch `visual-overhaul`)

- **No administrator prompt every time** (Settings › General › Administrator rights):
  *Ask each time* (default) · *Start without asking* — one-time setup creates a scheduled task that runs
  YUMRAM with highest privileges, and YUMRAM starts through it. **Verified here:** started from a
  non-administrator shell, the task ran as administrator with no prompt · *Never* — run without the
  admin-only steps. *Start YUMRAM when I sign in* uses the task (no prompt) or the normal Run entry.
  YUMRAM.exe no longer forces UAC itself. Trade-off stated in Settings: with *Start without asking*, any
  program running as you could change YUMRAM's files and get administrator through the task.
- **Memory-leak alerts.** Microsoft's guidance: a leak shows as private memory rising steadily, not as
  a big number. YUMRAM samples every program's private memory once a minute (30 min kept, on the CPU care
  worker's existing process list) and flags a program that grew ≥ 400 MB and ≥ 40 %, mostly upward, and
  is still at its peak. One tray notice per program; *What's running* shows "Growing +X GB" and explains
  that closing and reopening it gives the memory back. Nothing is closed automatically.
- **Memory combining** (Windows 10/11; Mem Reduct's "combine memory lists"): identical memory pages are
  kept once. **Measured here:** first run combined 261 MB, Available +0.26 GB in 3.5 s; repeats within
  minutes found only 10–16 MB. So Deep always combines, Free RAM now every 15 min, automatic care every
  30 min. Administrator only.
- **History graph:** 30 s / 5 min / 1 h / **12 h** buttons. A point every 5 s (also while hidden in the
  tray); 12 h kept and saved as 1-minute averages when YUMRAM closes, so a restart keeps it.
- **Low-RAM warning:** a tray notice (at most hourly) when Available stays 1 GB+ under the goal for 2
  minutes and automatic care is off or cannot fix it.
- **Your rules per program** in *What's running*: "Never trim this program" and "Never hold back its CPU".
- Tests: new `Release512Test` (leak heuristic + a real leaking test program flagged, combining wiring,
  12 h history save/load, elevation choices, rules).
- **A real program:** `YUMRAM-Setup-<version>.exe` (≈300 KB, built by `Tools\Build-Release.ps1`).
  Installs for the current user to `%LOCALAPPDATA%\Programs\YUMRAM` (no administrator), adds Start menu
  (+ optional desktop) shortcuts and an entry in **Settings › Apps** with version, publisher, icon and
  Uninstall; reinstalling keeps settings and statistics; in-app updates keep the Apps version current.
  `YUMRAM.exe --uninstall` closes YUMRAM and removes shortcuts, the sign-in entry, the no-prompt task,
  the Apps entry and the folder. Tested: install → reinstall (settings kept) → uninstall (all removed).
- **Smaller download:** the release package holds only YUMRAM.exe, App, Core, UI, Config, VERSION and
  two docs (46 files); build scripts, launcher sources, tests and old .cmd/.vbs launchers stay in the
  repository.
- **GitHub page:** README rewritten (screenshots, features, install, how it works with measured numbers,
  privacy, FAQ, development); bug-report and feature-request forms.

# YUMRAM 5.11.0 — CPU care: automatic help for the CPU, like the RAM goal (branch `visual-overhaul`)

**Research** (primary sources): Task Manager's Efficiency mode = Idle priority + EcoQoS; Microsoft
measured 14–76 % better responsiveness against a background CPU hog. EcoQoS was tuned first for Intel
10th/11th-gen mobile, Ryzen 5000 mobile and Qualcomm. ProBalance (Process Lasso) = Below Normal; its
"Efficiency mode while restrained" is off by default. Process Lasso's CPU Limiter constrains affinity;
anti-cheat blocks opening game processes. Dual-cache-group / X3D users report moving background work off
the game's cores keeps 1 % lows higher. Open source: EnergyStar (EcoQoS for background apps, reacts to
the foreground event), Seanox Process Balancer. Laptop vs desktop matters (shared power/heat budget).

**Measured on this PC** (Ryzen 7 4800H laptop: 8 cores / 16 threads, 2 cache groups of 4 cores, AC):
- Priority alone fixes stutter (wake 5.1 → 2.0 ms) but not speed: SMT siblings are still shared.
- **EcoQoS: no measurable effect on this Zen 2 chip** (same clocks, same work) — as expected from
  Microsoft's tuning list.
- Keeping a hog off one whole cache group made a 4-thread job 35 % faster than priority alone.
- **Simulated 8-thread game** with a 32-thread hog — no hog 153 FPS (1 % low 131); CPU care off 11 FPS;
  Gentle (priority only) 131–135 FPS / 1 % low 75; **Balanced 147–152 FPS / 1 % low 97–123**.

**What it does** (Settings › CPU; Overview card "CPU care"):
- **Gentle** = Below Normal (CPU balance, 5.8). **Balanced** (default) = + *make room*: a hog that keeps
  going while you actively use an app (8 s; a game: 1 s) is kept off whole cores so your app gets full
  cores — then YUMRAM **checks your app really got more CPU and undoes it if not**. **Strong** = Efficiency
  mode for hogs (Idle priority + EcoQoS + low memory priority so Windows drops their cached pages first),
  room after 3 s. A laptop **on battery uses Strong** automatically (can be turned off).
- **No CPU database:** Windows reports the exact layout at runtime — cores, SMT siblings, efficiency
  cores, cache groups. Hybrid Intel: hogs go to the efficiency cores. Several cache groups (AMD CCX/CCD,
  X3D): your app keeps the largest-cache group. Otherwise half the cores. Never splits a core.
- **App switches are instant:** a Windows foreground hook (idea from EnergyStar) wakes CPU care, so a
  program you click on gets its priority back within milliseconds.
- Everything is undone when the program calms down, when you switch to it, when CPU care is turned off,
  when YUMRAM closes, and after a crash (saved state) — only on the same process and only where nobody
  else changed it since.
- **Found while measuring and fixed:** a flip-flop where making room lowered PC load, which looked
  "calm", restored the hog, which took everything again.
- Tests: new `Release511CpuCareTest` (profile, never splits a core, full undo incl. crash recovery,
  leaves others' changes alone).

**CPU shown like RAM, and a visual pass** (dataviz rules: one axis per chart, meters carry severity with
a same-colour track, state written as a word, text in text colour):
- **Overview:** RAM and CPU cards side by side with the same layout — a ring (meter) each, then the
  headline: Available RAM / goal on one side, **CPU speed (GHz), processes, threads, cores, busiest
  programs and what CPU care is doing** on the other (Windows' own counters, the ones Task Manager uses).
  Actions (Free RAM now, Deep reclaim, Automatic care) share one card.
- **Live graph fixed:** RAM was auto-zoomed while CPU/GPU were 0–100 % on the same chart (two scales;
  58 % RAM was drawn near the top). Every line is now on one true 0–100 % scale with 0/50/100 % labels;
  new data enters from the right; title "Live usage". Legend and stat values in text colour (the dot
  carries the series colour). The quick-stats card no longer repeats what the rings show.
- Status pills say "On target / Below goal / Out of reach" instead of "[OK] / [LOW] / [OUT OF REACH]".

**Deep reclaim numbers** (user report: "said 2.90 GB but free RAM jumped a lot more"): Windows has two
"free" numbers. Deep empties the standby cache, so **Free** (Resource Monitor) jumps by GBs, but that
cache already counted as **Available**. The result now says so with both numbers, and if Available keeps
rising after the result (Windows finishing), it reports the highest gain ("kept rising to +X GB after
N s") and counts it in RAM freed. The Reclaim Center's broken "System cache: N/A" / "Commit: N/A"
cards are now **Standby cache** and **Free (unused)** — Available = Free + Standby at a glance. Steps that
need administrator show "Skipped" instead of a red "Failed"; buttons in sentence case.

# YUMRAM 5.10.0 — YUMRAM.exe and updates from GitHub (branch `visual-overhaul`)

Research: PS2EXE builds (script wrapped in its own PowerShell host) are repeatedly flagged by antivirus
ML engines, per file hash, so every release again; established updaters check GitHub Releases, verify
a SHA-256 before replacing anything, use a separate updater process, and keep the old version.

- **YUMRAM.exe** (25 KB, `Launcher\YumramLauncher.cs`, built by `Tools\Build-Launcher.ps1` with the
  .NET Framework C# compiler — no SDK). Starts the readable scripts with no console window, asks for
  administrator itself (the UAC prompt says "YUMRAM"), has the YUMRAM icon. Not code-signed yet.
- **Updates:** once a day in the background (Settings › General, on by default, can be turned off)
  YUMRAM asks `api.github.com/repos/bigmanjer/YumRam/releases/latest` (generic User-Agent, nothing about
  you). An *Update available* banner on the Overview and a *Check for updates* button in About.
  *Install and restart*: download → **SHA-256 must match** (GitHub's asset digest or `SHA256SUMS.txt`;
  no hash = no install) → package VERSION must match the tag → the new YUMRAM.exe waits for YUMRAM to
  close, backs up program files to `.previous`, copies the update in (config, statistics, learned data
  and logs are never touched; a failed copy restores the old files) and starts YUMRAM again.
  `YUMRAM.exe --rollback` goes back.
- **Releases:** `Tools\Build-Release.ps1` → `dist\YUMRAM-<version>.zip` (program files + exe, never user
  data) + `SHA256SUMS.txt`. Today the repo has no release, so the check says so.
- **Fixed:** starting with monitoring paused left the Overview at "--" (target, stats, graph) — the first
  snapshot never bumped the version counter. Runtime files `stats.json` / `cpu-balance.json` were
  accidentally committed in 5.8/5.9; now untracked and ignored.
- Tests: new `Release510UpdateTest` builds a real 9.9.9 package and installs it over a temporary copy
  through the real checker, verifier and exe: 5.10.0 → 9.9.9 → rollback → 5.10.0, tampered download
  refused, user data unchanged. 52/52 pass; full UI probe 53 steps, 0 failures.

# YUMRAM 5.9.0 — Lighter YUMRAM, CPU you can see (branch `visual-overhaul`)

A RAM tool should not be heavy itself. Measured YUMRAM's own cost at idle (goal met, monitoring on,
CPU balance on), then fixed what the measurements pointed at:

| YUMRAM itself, idle | before | after |
|---|---|---|
| Overview on screen | ~24 % of one core | ~14 % |
| Hidden in the tray | ~9 % of one core | ~8 % |
| Own memory when hidden in the tray | ~270 MB | ~120 MB |

- GPU % (display-only, the costliest sample at ~0.25 s CPU each) is sampled only while the Overview is
  on screen. The "reachable RAM" estimate refreshes every 2 min instead of 30 s while nobody sees it.
- Nothing is redrawn while hidden or on another page (history keeps recording, so the graph is whole
  when you come back); the screen timer slows to 1 s while hidden; the graph uses plain loops instead
  of pipelines.
- Hidden in the tray for 10 s, YUMRAM releases its own idle memory (GC + trim of its own working set).

CPU visuals (there was little more than one % number):
- **What's running** (was "What's using RAM"): live CPU column with bars per program (all its
  processes together, same delta method as Task Manager), **Sort by RAM / CPU**, a **CPU now** card with
  a load bar and the busiest program, a **How busy is it?** answer in plain words, and programs CPU
  balance is holding back are marked in amber ("CPU held back"). Small programs that are busy on the
  CPU now appear even under 15 MB.
- Overview's CPU balance card shows the busiest programs right now.
- Full UI probe: 53 steps (adds CPU card, How busy, sort by CPU). A hotkey already owned by another
  running YUMRAM is reported, not treated as an error.

# YUMRAM 5.8.0 — CPU balance (ProBalance-style) (branch `visual-overhaul`)

Last big competitor gap: Process Lasso's ProBalance. Researched from Bitsum's own documentation: it
temporarily lowers a background CPU hog's priority class to Below Normal, restores it when the
condition passes, ignores the foreground app and processes with a non-Normal priority, and works by
lowering offenders rather than boosting the foreground ("far safer").

- **CPU balance** (Overview card, Settings › CPU; on by default). Its own worker checks once a second
  (~25–40 ms of work). When total CPU ≥ 70 % and a background program uses ≥ 10 % of all cores for 2 s,
  it is lowered to Below Normal; it is restored after 3 s under 4 % or when the PC drops below 50 %,
  the moment you switch to it, when CPU balance is turned off, and when YUMRAM closes. Never touched:
  the foreground app and other processes of the same app or its children, the detected game, YUMRAM,
  Windows core processes, services, protected/excluded programs, programs with their own priority.
  Only undoes its own change (same process instance, still Below Normal); a crash leaves a small file
  so the next start puts anything left behind back to Normal.
- **Measured on this PC** (16 threads, CPU hog with 32 busy threads at Normal priority, PC at 97 %),
  wake-up delay of a normal program: idle 1.8 ms avg / 4.7 ms max; hog without CPU balance 33.8 ms /
  82.9 ms; hog with CPU balance 2.0 ms / 2.7 ms. Held back 4.6 s after the hog started, restored ~4 s
  after it went quiet.
- Found while measuring and fixed before release: a blanket "skip anything in C:\Windows" rule and the
  trim list's `powershell` entry made real hogs (scripts) ineligible; the worker's own check took
  366 ms under full load until its thread was raised one notch; crash recovery missed entries because
  of the PowerShell 5.1 `ConvertFrom-Json` array quirk.
- Right after Start Monitoring the status said "Paused" (and after a pause, "Telemetry delayed")
  until the first sample arrived; it now says "Starting…".
- About lists CPU balance and privacy. Tests: new `Release58CpuBalanceTest`; 50/50 pass. Full UI probe
  (51 steps, covers the card, toggle and Settings › CPU): 0 failures.

# YUMRAM 5.7.1 — Full bug test of every view and setting (branch `visual-overhaul`)

A new UI test (`Tests\UI\FullUiProbe.ps1`) drives the real app through every page, setting, button and
tray item (49 steps, temporary config). What it and a settings audit found, all fixed:

- **Free RAM now waited behind automatic care.** With a goal out of reach, a Free RAM / Deep / hotkey
  request could wait minutes for the remaining automatic passes. Automatic care now stops at once to
  let it run.
- **"0 actions completed" with no explanation** when automatic care had already trimmed everything; the
  result now says nothing was left to trim and why.
- **Settings that did nothing:** *Target hysteresis* was saved but never used — automatic care now aims
  that far above the goal (0–2 GB) so creeping memory does not re-trigger it seconds later. The
  *optional services* switch only shows when you have approved services, and the unused *system
  inventory scanner* options are hidden.
- **GPU interval** Reset gave 3 s and accepted 0.5 s, but YUMRAM never samples faster than 5 s; the
  range is now 5–60 s with default 5.
- **Applies immediately:** tray icon on/off (was "next time YUMRAM opens") and sampling intervals
  (monitoring restarts itself; used to say "restart monitoring").
- **Sidebar mode badge** did not follow a mode change made in Settings.
- **About** now lists Startup apps, the one-window layout, the keyboard shortcuts (with your actual
  hotkey), and the privacy line matches what research really sends (name, publisher, product to Bing).
- Tests: new `Release57FixesTest`; 49/49 pass. UI probe: 49/49 steps, no errors in the log.

# YUMRAM 5.7.0 — Startup apps, honest Deep reclaim numbers (branch `visual-overhaul`)

Next competitor gap: IObit's Startup Optimizer and Windows Task Manager's "Startup apps".

- **Startup apps page** (sidebar, `Ctrl+4`). Lists what Task Manager lists (Run keys incl. 32-bit,
  Startup folders) with what each one uses in RAM right now, its publisher, and plain-language advice:
  *Turn off* (launchers, chat, updaters, browsers' background start), *Your call* (sync, backup, VPN),
  *Careful* (hardware helpers for audio, mouse, lighting), *Keep* (security and anti-cheat, locked).
  Turning one off writes the same `StartupApproved` flag as Task Manager (`03` + time; on = `02`), so
  nothing is deleted, the date shows as "off since", and Task Manager / Settings › Apps › Startup agree.
  "All users" entries need administrator; the page says so instead of failing.
- **Deep reclaim reports its real gain.** Measured as administrator: emptying every working set leaves
  GBs on the modified list that Windows writes out 3–5 s later, so Deep showed +1.38 GB while the real
  gain was +3.46 GB. Deep now waits (max 6 s, typically ~2.5 s) for that before measuring: shown
  +2.33 GB vs measured +2.30 GB. Measured Free RAM now as administrator: +1.64 GB, +1.26 GB kept at 30 s.
- **Paused is not an error.** With monitoring off, the status said "Telemetry delayed" and the sidebar
  and tray froze at "--%". It now says Paused and keeps RAM readings live with one cheap read every 2 s.
- Shortcuts are now `Ctrl+1`…`Ctrl+7` (Startup apps is 4, Intelligence 5, Settings 6, About 7).
- Tests: new `Release57StartupTest` (uses a throw-away registry value, cleaned up); all pass.

# YUMRAM 5.6.0 — One window, global shortcut, freed-RAM counter (branch `visual-overhaul`)

Compared against IObit Advanced SystemCare / Smart RAM, Wise Memory Optimizer, Mem Reduct, Process
Lasso and Razer Cortex; this release closes the gaps that mattered for everyday use.

- **One window with a sidebar.** Overview, What's using RAM, Reclaim Center, Intelligence, Settings
  and About are pages in the main window instead of separate pop-ups (the Windows 11 Task Manager /
  Fluent NavigationView pattern: left pane for 5–10 equal sections, Settings at the bottom). The
  sidebar always shows mode, monitoring state and RAM in use, shrinks to icons below 1240 px (or with
  the ☰ button), and `Ctrl+1`…`Ctrl+6` switch pages. Done/Close on a page returns to Overview.
  Intelligence stays alive in the background, so scans and research keep running while you look at
  other pages and it reopens instantly.
- **Global shortcut for Free RAM now** (Mem Reduct has one): `Ctrl+Alt+R` by default, works while
  YUMRAM is minimised to the tray or a game is in front; a tray notice reports the result. Change or
  turn it off in Settings › General. If another program already owns the shortcut, Settings says so.
- **RAM freed by YUMRAM** card (IObit / Wise show this): today and all-time totals, counted from the
  measured Available RAM gain after Windows settles — not trimmed working set, which overstates it.
  Saved in `stats.json`.
- Already on par: free-when-below-threshold (memory goal), skip-when-CPU-busy (`MaxCPUPercent`),
  memory-area choice and game-aware protection.
- Tests: new `Release56ShellTest`; 47/47 pass.

# YUMRAM 5.5.0 — Stays at target, no more Unknowns, plain-language process view (branch `visual-overhaul`)

Memory (from the 5.4 field test: Deep gained +1.2 to +3.5 GB, Free RAM Now +0.3 GB, and automatic
care logged "Target not reachable" every 30-120 s just under a 9 GB goal):
- **Free RAM Now is much closer to Deep.** It now also trims the system file cache (pages move to
  standby, so files stay cached) and flushes the modified list, and considers 24 processes / 12 trims
  (was 16 / 8). Deep alone still purges standby and empties every working set at once.
- **Automatic care keeps up.** When trimming alone falls short, it runs the same file-cache +
  modified-list step (administrator only, never during a game, at most every 45 s). The "reachable"
  estimate includes it.
- **Per-pass limits were silently capped** at 4 / 6 / 10 (Safe / Balanced / Aggressive), so higher
  values in Settings did nothing. Caps are now 10 / 16 / 24; defaults raised to 6 / 10 / 16, clean
  interval 30 → 15 s (old defaults migrate; your own values are kept).

Intelligence:
- **Unknowns resolved on this PC: 0 left (was 2-8).** Protected processes (audiodg, sppsvc,
  SearchProtocolHost, NVIDIA containers, Gaming Services) hide their path from non-admin programs;
  YUMRAM now finds the binary through its Windows service or System32 and lets Windows verify the
  signature. Microsoft's own Store package IDs resolve as Windows components.
- **Research could stop working for good**: a status file left by a closed or crashed run made every
  later Run Scan think research was still running. Status files now carry the process id, and per-item
  results no longer end the run early.
- **Manual decisions now work visibly**: choosing a category resolves the item (risk + status) instead
  of leaving it "Unknown"; "Review Queue" now means reset (it used to pin items as Unknown forever).
- Clicking a summary card switches the Show view and outlines the card; the selected item gets a
  header, the decision panel starts from the item's current category, the search box has a hint, and
  there is a result count. Status appears once (activity strip) instead of four times.
- Saved records that are still Unknown are re-checked on Run Scan, not only running programs.

Windows:
- **What's using my RAM** (was Top memory processes): one row per program (Chrome's 17 processes = 1
  row), memory bars, plain type labels, updates itself every 2 s without losing your selection
  (Pause available), and a "What is this?" panel in everyday words: what it is, how much RAM, can I
  close it, what YUMRAM does with it, where it is, and **Show in File Explorer**.
- **RAM Reclaim Center**: the two options side by side with exactly what each does, an administrator
  badge, coloured results, clearer empty state.
- **Main window**: all tools in the header (the Tools card was below the fold).
- **About**: feature tiles and quick links (YUMRAM folder, log, project page).

Tests: 46/46 (new Release55BehaviorTest; two text-contract tests updated for the new code).

# YUMRAM 5.4.0 — Visual overhaul and faster, more complete research (branch `visual-overhaul`)

Design (researched against Microsoft PC Manager, Wise Memory Optimizer, IObit and Windows 11
guidance; see `Docs/COMPETITIVE-REVIEW.md`, screenshots in `Docs/Screenshots/before|after`):
- One shared theme (`UI/Xaml/Theme.xaml`) for every window: Windows 11 type scale, 4 px grid,
  AA contrast; tables, scrollbars, tabs, group boxes and buttons no longer fall back to white/grey
  Windows defaults.
- Main window reorganized: Available RAM with a RAM-in-use ring, automatic care, and one primary
  "Free RAM now" at the top; graph plus side panel below; no overlapping labels.
- Reclaim Center, Settings (now in tabs), Top Processes, About and Intelligence reorganized.

Tray icon (new, `UI/Tray.ps1`):
- The notification-area icon shows live RAM in use as a number, coloured like the main ring
  (purple, amber from 70 %, red from 85 %); tooltip shows % used and GB free.
- Right-click: Open YUMRAM, Free RAM now (result shown as a notification), Start/Stop monitoring,
  Exit. Left-click opens the window.
- Minimizing hides YUMRAM to the tray (Settings → General: "Show RAM % in the notification area",
  "Minimize to the notification area"; both on by default). The main window now runs its own
  message loop instead of `ShowDialog()`, which would have exited YUMRAM when hidden.
- Icon redraws only when the rounded % changes; tested for GDI/USER handle leaks.

Research:
- All 6 previous Unknowns on the test PC resolve: Store/System packages now use Windows' own
  publisher and signature data (the scanner stored the publisher ID hash before).
- Online verification works for the first time: the trust check assigned to the read-only `$host`
  variable and scored every site 0. The publisher's own domain now counts as authoritative.
- About 3x faster on real items: one `winget list` per run instead of one winget.exe per item
  (whose exact-match flag never worked), cached executable paths, parallel web requests, and
  linear-time text matching (one vendor page took 85 s, now ~1 s).
- Unknown results are re-checked once when the research engine improves.
- Game detection no longer matches "EA" inside words like "Search".

Tests: 45/45 (new ResearchSpeedAndIdentityTest, TrayIconTest; pitfall scan flags assignments to automatic variables).

# YUMRAM 5.3.3 — Alpha: GitHub-ready

- **Settings → Privacy** switch for online research (on by default; it sends unidentified
  programs' names to Bing). Previously there was no way to turn it off in the app.
- **"Start monitoring automatically" now works.** 5.2.x forced it off at every launch.
- `config.json`, logs and learned data are no longer shipped; the first launch creates
  `config.json` from defaults (tested).
- New `Tests\PowerShell51PitfallScanTest.ps1`: an AST scan for the seven PS 5.1 bug patterns
  found in this release cycle (it flags 19 issues in the original 5.2.90 code, 0 now).
- GitHub Actions workflow (`windows-latest`, Windows PowerShell 5.1), `.gitattributes` for CRLF,
  `CONTRIBUTING.md`, current `Docs/ARCHITECTURE.md`; 96 historical audit files moved to
  `Docs/History`. Release notes are now this `CHANGELOG.md`.

# YUMRAM 5.3.2 — Alpha: learns each PC, shows what is reachable

- **Per-PC learned retention.** Only part of a trimmed working set becomes Available RAM, and the
  share differs per machine. Every settled reclaim/cleanup pass that trims >= 200 MB updates a
  running average saved in `reclaim-learning.json` (bounded 15-90%; default 40% until 2 samples).
  First real run here: samples 45/42/28/38/35% -> 38%, matching the hand measurement (38-40%).
- **Trim planner uses the learned ratio** instead of a fixed 40%.
- **"Reachable ≈ X GB"** on the target line: current Available + (memory the current mode may trim
  x learned retention). The status shows **[OUT OF REACH]** when the target is above it, and the
  tooltip explains the numbers. Setting a target above it shows a note and resets the back-off.
- Tests: 42/42 (new RetentionLearningTest).

# YUMRAM 5.3.1 — Alpha: lag, settings, and reclaim strength

Measured on the developer's 16 GB Windows 11 PC with the real program running.

## Lag
| While monitoring | 5.3.0 | 5.3.1 |
|---|---|---|
| YUMRAM CPU (idle) | 77% of a core | 14% of a core |
| UI work per refresh | 25 ms avg, 298 ms worst | 4.6 ms avg, 24 ms worst |
| Free RAM / Deep Reclaim | froze the window | runs on the background worker |

- GPU usage was read with `Get-Counter`, costing ~1.4 s of CPU every 3 s. Now read directly
  (~0.27 s) and at most every 5 s.
- The telemetry aux loop republished a snapshot every 200 ms, so the UI redrew the graph ~4x/s and
  the graph only held ~15 s of history. It now publishes only when GPU/game data changes.
- Game detection uses a hash-set lookup (~6x less CPU).
- Automatic maintenance backs off (30 s, doubling to 2 min) when the target cannot be reached,
  instead of re-scanning every 1-4 s forever.
- Per-process cooldown actually works now (it was checked but never recorded), so a busy app is
  no longer trimmed on every pass and immediately paged back in.

## Settings
- **Saved settings were ignored at every launch** (present since 5.2.x): the config merge bound an
  ordered dictionary to a `[hashtable]` parameter, which made a copy, so the app always started on
  defaults (e.g. a 10 GB target came back as 4 GB). Fixed, with a regression test.
- Modes retuned. Safe mode could never trim anything (score floor 65 was unreachable); Balanced
  skipped most mid-size apps. New floors: Safe 34, Balanced 24, Aggressive 12; larger per-pass
  budgets. Balanced now also trims "Review" processes with a valid publisher signature.
- Old default values are migrated (2/3/5 processes per pass -> 3/5/8, Free RAM actions 3 -> 8,
  GPU interval 3 s -> 5 s); values you changed yourself are kept.

## Reclaim strength
- **Free RAM Now / Deep Reclaim never trimmed a process** in 5.3.0: a helper rejected `$null`
  (no reclaim history yet), so every candidate was skipped. Now: +0.45 to +0.90 GB per click here.
- Trimmed memory reaches "Available" 1-2 s later and only ~40% of it (measured). Cleanup now
  plans with that ratio and waits 1.5 s before judging a pass, instead of seeing ~0 gain and
  escalating into fallback churn.
- Learning now records how much of each trim stayed trimmed, deprioritizing apps that page
  straight back in (it previously penalized every process after two samples).
- Deep reclaim flushes the modified list *after* trimming (5.3.0 flushed first, too early).
- Free RAM Now uses the Intelligence classifier, so it no longer trims protected items such as
  Steam's web helper (game overlay).

Result with Balanced + 10 GB target: automatic maintenance gained +0.74 GB (was +0.07 GB).
Tests: 41/41 (new: ConfigPersistenceTest; reclaim test now checks real candidates).

# YUMRAM 5.3.0 — Alpha (consolidated from 5.2.74 and 5.2.90)

5.2.90 is the base. 5.2.74's only unique feature (the Cleanup Preview window) was intentionally
replaced by the RAM Reclaim Center in 5.2.80 and is not restored. This release makes the core
features actually run; several were silently dead in 5.2.90. Full analysis: `Docs/REVIEW-5.3.0.md`.

## Fixed: features that never worked
- **Automatic target maintenance never ran.** The controller used `System.Timers.Timer` with a
  PowerShell scriptblock; on Windows PowerShell 5.1 those handlers fire on threads with no
  runspace and never execute. It now runs in a runspace worker (`Core\Controller.ps1`), which also
  revives queued Safe Optimization requests.
- **Auto-clean on game start and the game priority boost never ran.** Nothing called
  `Update-YumGameState`; the controller worker now calls it every second while monitoring.
- **FREE RAM NOW / DEEP RAM RECLAIM always failed.** `-TopN (if(...){16}else{10})` ran a command
  named `if`. Behind that: `@($genericList)` "Argument types do not match" and `Measure-Object .Sum`
  on empty input under StrictMode.
- **Automatic cleanup could not select or trim processes.** `Sort-Object -Ascending` (no such
  parameter) threw in every trim plan; the trim log line divided an array (comma binds tighter
  than `/`) and aborted the pass after the first trim; one large idle process could never be
  chosen when RAM was only slightly below target.
- **Reclaim verification (5s/15s/30s) never ran and always showed "Pending".**

## Fixed: other bugs
- Ten messages showed a literal `` `n `` instead of a line break.
- Research progress text threw a FormatException (3 placeholders, 2 arguments).
- Research lost the executable identity of services/startup items with quoted arguments.
- Negative NTSTATUS codes threw when formatted, hiding the real error.
- `Update-YumSnapshotMemory` wrote a snapshot that readers immediately overwrote.
- Stopping monitoring now also stops automatic maintenance; on exit the controller stops before
  optional services are restored.

## Improved
- Reclaim Center no longer rebuilds its table every second or runs WMI on the UI thread.
- Per-step reclaim measurements use the fast native snapshot (no WMI per trimmed process).
- Tests: 40/40 passing (was 12/37). New `Tests\Run-AllTests.ps1` and three behavioral tests.
- All sources normalized to UTF-8 BOM + CRLF.

## Upgrade note
`ResearchEngineVersion` changed, so the first Intelligence scan re-researches cached items.

# YUMRAM 5.2.90 — UI, Telemetry and Reclaim Verification

- Telemetry metrics now distinguish unavailable from zero.
- Reclaim results include non-blocking retained-effect verification at 5s, 15s, and 30s.

## Fixed
- Responsive RAM Reclaim Center sizing and narrower table layout.
- Corrected Cache and Commit telemetry to use Windows `GetPerformanceInfo`; unavailable metrics display `N/A` instead of false zeroes.
- Added non-blocking 5s/15s/30s reclaim-effectiveness verification and retained-gain reporting.
- Added native memory-list API bindings and privilege handling required by Deep Reclaim.
- Improved main-dashboard wording so below-target memory is not automatically described as emergency pressure.
- Kept the preview scan removed from RAM Reclaim Center startup.

# YUMRAM 5.2.87 — Stability Contract Cleanup

## Fixed
- Synchronized `VERSION`, default configuration `Version`, and `ResearchEngineVersion`.
- Removed duplicate UI helper implementations from `UI/Dialogs.ps1`; canonical core implementations are now authoritative.
- Converted release-version regression assertions to derive the expected version from the canonical `VERSION` file.
- Moved historical release/audit documents into `Docs/History` where applicable.
- Preserved the RAM Reclaim Center runtime fixes and Research State UI removal.

## Release policy
`VERSION` is the source of truth for the active YUMRAM release. Tests and runtime configuration must consume it rather than hard-code historical versions.

# YUMRAM 5.2.86 — RAM Reclaim Center Runtime Fix

## Fixed
- Corrected RAM Reclaim Center button handlers.
- The action handlers now receive the shared reclaim state instead of reading a nonexistent `Button.Tag`.
- Corrected Close handler to close the owning window.
- Added a regression test for the state-binding bug that caused `Progress` and `FreeRam` property errors.

## Runtime diagnosis
This fixes the 5.2.85 error:
`The property 'Progress' cannot be found on this object.`
and the follow-on:
`The property 'FreeRam' cannot be found on this object.`

# YUMRAM 5.2.86 — Windows PowerShell Encoding Fix

## Fixed
- Converted all PowerShell source (`.ps1`, `.psm1`) to UTF-8 with BOM for Windows PowerShell 5.1.
- Preserved emoji and non-ASCII UI/log text without parser corruption.
- Converted WPF XAML files to UTF-8 with BOM for consistent parsing.
- This specifically fixes `UI\MainWindow.ps1` failures where `💜` was decoded as mojibake (`ðŸ’œ`) and caused a PowerShell ParseException.

## Validation
- No PowerShell source file is emitted as UTF-8 without BOM.
- Launcher remains ANSI/no BOM.

# YUMRAM 5.2.83 — Launcher Reliability Fix

## Fixed
- Removed the UTF-8 BOM from `Launch-YUMRAM.cmd`; the Windows CMD interpreter now sees `@echo off` correctly.
- Launcher no longer overwrites `YUMRAM.log` after an application failure.
- Launcher/startup diagnostics remain in `%TEMP%\YUMRAM-startup.log`.
- The application owns `YUMRAM.log`, preserving the real PowerShell exception and application diagnostics.

## Validation
- CMD file: no UTF-8 BOM.
- Destructive startup-log-to-application-log copy: absent.

