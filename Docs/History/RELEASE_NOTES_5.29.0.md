## YUMRAM 5.29.0 - Updates that always land, shared results that say why

> **Windows may say "Windows protected your PC" when you run the installer. YUMRAM is not a virus.** Windows shows this for new programs that are not code-signed yet (signing is applied for). Click **More info**, then **Run anyway**. You can check the download against `SHA256SUMS.txt` below, and all the code is on this page to read.

- **The loading bar stays on its own page.** If you left a page while it was still working (for example a scan) for
  the Overview, Settings, About, Reclaim center or What's running, its loading bar could stay over that page's cards
  and text. Every page now has its own bar, shown only while that page works. Thanks for reporting this.
- **Installing a version over a test build of the same number now updates everything.** With "start without a
  prompt" on, YUMRAM runs from an admin-only copy. That copy compared only the version number, so a setup with the
  same number left it on the old files. It now checks every program file and is rebuilt when one differs. Updates
  from inside YUMRAM still never ask Windows an extra time; after installing with the setup, YUMRAM asks Windows once
  to rebuild the copy. Thanks for reporting this.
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
- **Release files can be rebuilt exactly.** Building the same version twice now gives the same files, which makes it
  possible to check a release against its published source.
- **Privacy: the results server's request logs are switched off.** Cloudflare's request logs for it were on until
  December 15, 2026 (00:33 UTC); they are off now and stay off, and older entries are deleted automatically by
  December 22 (see SHARED-DATA.md).
- **Thanks:** to Sir Penguin and fyuziekun on Discord - both are now in About > Thanks.

Not in this release: making a first full virus scan faster still (#59), and the VPN block across Fast Startup and
hibernate on a real PC. Both continue in a later update.

If YUMRAM helps you, a star on GitHub helps other people find it.