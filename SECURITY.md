# Security policy

## Fake "fixes"

**Watch out for fake "fixes".** We never ask anyone, in a comment, a reply or a message, to paste a command. The only download we ever point to is YUMRAM itself. Any command you might need is written on our own pages: this repository's files or our website, bmjsoftware.github.io/yumram. A fix for YUMRAM only comes as a new YUMRAM version: through YUMRAM's own update (About > Check for updates), from this repository's Releases page, or through Scoop if you installed it that way. If a comment tells you to paste a command or download anything else, don't follow it: it is not from us and may be harmful. Report the comment to GitHub with the "..." menu on it.

## Reporting a problem

Please **do not** open a public issue for a security problem. Use GitHub's private reporting instead:
**Security › Report a vulnerability** on https://github.com/bmjsoftware/YumRam. Include the YUMRAM version
(About page), what you did and what happened. You will get an answer as soon as possible.

## Supported versions

Only the latest release receives fixes. YUMRAM updates itself (About › Check for updates).

## How YUMRAM protects you

- **Updates** come only from this repository's GitHub releases. A release is installed only when (1) its manifest in
  `Signatures/` is signed (ECDSA P-256) with one of the two update keys built into `Core\Updates.ps1`, and (2) the
  download matches both the signed SHA-256 and the published one. The SHA-256 of every file is then read from the
  verified download itself and compared with what was unpacked; the new `YUMRAM.exe` is checked and held open until it
  starts, and it checks every file again right before installing and again after copying (a file changed, missing or
  added in between stops the update, and the old version is put back). A previous version is kept
  (`YUMRAM.exe --rollback`).
- **Installer** is per-user (no administrator). Releases are not code-signed yet; Windows SmartScreen may warn.
- **Administrator rights** are optional. *Start without asking* creates a scheduled task with highest
  privileges. Since 5.28.4 it runs an admin-only copy of YUMRAM in `Program Files\BMJ Software\YUMRAM NoPrompt`.
  YUMRAM checks the task and that copy in full before every start, and anything changed makes Windows ask instead.
  Choose *Ask each time* to remove it.
- **Other administrator changes** (Windows Update installs, program updates through WinGet, undoing an earlier Defender
  boost, DNS changes) run one fixed helper, `Core\Admin\SystemAdmin.ps1`, started the same hash-checked way: nothing is written
  to TEMP and run. It checks every request again, runs WinGet only from Windows' App Installer folder with Microsoft's
  signature, and writes its result into an admin-only folder (`%ProgramData%\YUMRAM\Results`).
- **VPN tunnels** are added and removed by one fixed helper, `Core\Admin\VpnAdmin.ps1`. It runs as administrator
  only after its SHA-256 is checked, and nothing is generated or compiled. The tunnel engine `YumTunnel.exe` is built
  with the release and checked by SHA-256. Private keys are kept in `%ProgramData%\YUMRAM\Vpn` (or `\WireGuard` for
  the WireGuard app), which only SYSTEM and administrators can read. On the way there, the key exists only in memory
  or in one file sealed for your Windows account (DPAPI), which YUMRAM deletes once the helper is done. The key is
  never logged and is not part of any report.
- **Privacy:** no account, no tracking. Network use, among other things: the check for a new YUMRAM (GitHub, about every 15 minutes while YUMRAM runs; it can be turned off in Settings), optional online research
  (Bing plus up to 4 trustworthy result pages), the weekly shared game-results file (GitHub, sends nothing about
  you), and only if you opt in, your game results with your PC's hardware and Windows version. Details: https://bmjsoftware.github.io/privacy.html, README › Privacy and Docs/COMMUNITY.md.

## Update signing keys

- **Two keys.** Releases are signed with the *primary* key; a *backup* key, kept offline, is trusted by every installed
  copy too. Both public keys are built into `Core\Updates.ps1` and are never removed from it: installed copies trust
  exactly those.
- **Where they are.** The primary private key is on the maintainer's PC only, encrypted for that Windows account
  (DPAPI, `%APPDATA%\BMJ Software\YUMRAM update signing\primary.key`). The backup private key is kept offline. Neither
  is ever in this repository, in CI or in a release. `Tools\Sign-UpdateManifest.ps1` refuses to publish a signature
  that does not verify against the built-in keys.
- **Rotation.** A new key is introduced by a release signed with a trusted key that adds the new public key to
  `Core\Updates.ps1`; it is used only after that release has been out long enough for installed copies to update.
- **If a key is lost or exposed.** The other key signs a release that adds a new key and stops trusting the exposed
  one; that release is announced in the changelog and on the release page. Copies too old to have the replacement
  can be updated by installing the newest `YUMRAM-Setup.exe` by hand.
- **Not yet:** the program files are not Authenticode-signed (Windows SmartScreen may warn). That is tracked in
  issue #9; until then the signed update manifest is what proves an update came from this project.
