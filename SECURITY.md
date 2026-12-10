# Security policy

## Reporting a problem

Please **do not** open a public issue for a security problem. Use GitHub's private reporting instead:
**Security › Report a vulnerability** on https://github.com/bmjsoftware/YumRam. Include the YUMRAM version
(About page), what you did and what happened. You will get an answer as soon as possible.

## Supported versions

Only the latest release receives fixes. YUMRAM updates itself (About › Check for updates).

## How YUMRAM protects you

- **Updates** come only from this repository's GitHub releases and are installed only if the download matches
  its published SHA-256. A previous version is kept (`YUMRAM.exe --rollback`).
- **Installer** is per-user (no administrator). Releases are not code-signed yet; Windows SmartScreen may warn.
- **Administrator rights** are optional. *Start without asking* creates a scheduled task with highest
  privileges. Since 5.28.4 it runs an admin-only copy of YUMRAM in `Program Files\BMJ Software\YUMRAM NoPrompt`.
  YUMRAM checks the task and that copy in full before every start, and anything changed makes Windows ask instead.
  Choose *Ask each time* to remove it.
- **VPN tunnels** are added and removed by one fixed helper, `Core\Admin\VpnAdmin.ps1`. It runs as administrator
  only after its SHA-256 is checked, and nothing is generated or compiled. The tunnel engine `YumTunnel.exe` is built
  with the release and checked by SHA-256. Private keys are kept in `%ProgramData%\YUMRAM\Vpn` (or `\WireGuard` for
  the WireGuard app), which only SYSTEM and administrators can read. On the way there, the key exists only in memory
  or in one file sealed for your Windows account (DPAPI), which YUMRAM deletes once the helper is done. The key is
  never logged and is not part of any report.
- **Privacy:** no account, no telemetry. Network use: the daily update check (GitHub), optional online research
  (Bing plus up to 4 trustworthy result pages), the weekly shared game-results file (GitHub, sends nothing about
  you), and only if you opt in, your game benchmark results. Details: README › Privacy and Docs/COMMUNITY.md.
