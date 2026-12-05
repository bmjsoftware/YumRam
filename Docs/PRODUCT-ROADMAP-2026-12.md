# YUMRAM product improvement roadmap — December 2026

This roadmap turns the expanded competitor benchmark into product work. It is intentionally prioritized around trust, reliability, diagnosis and user outcomes rather than feature count.

**Baseline:** YUMRAM 5.27.1 source on main, 1 December 2026. The chunked RAM-test and workflow-hardening follow-up is being reviewed separately in [PR #6](https://github.com/bmjsoftware/YumRam/pull/6). This document lists proposals, not shipped capabilities.

## Product goal

Make YUMRAM the most trustworthy Windows PC care hub for everyday users and enthusiasts: it should explain what is happening, recommend a safe action, show the evidence, preserve a way back, and verify whether the action helped.

## P0 — Trust and release discipline

| Work | Why it matters | Acceptance gate |
|---|---|---|
| Authenticode-sign YUMRAM.exe and the setup installer | A signed binary gives Windows and users a verifiable publisher identity. Open-source competitors such as WinMemoryCleaner document signing and package delivery. | The release workflow signs the final artifacts; verification checks publisher and timestamp; unsigned release artifacts are blocked or explicitly labelled development-only. |
| Independently sign update metadata | SHA-256 detects corruption, but a checksum obtained from the same release channel is not an independent authenticity proof. | A detached signature is checked against a public key embedded in the updater; wrong key, missing signature, tampering, and rollback-to-older-version tests fail closed. |
| Publish provenance and an SBOM | Users and maintainers need to know which source and dependencies produced an installer. | Release includes commit identity, build workflow identity, dependency inventory, asset hashes and automated provenance/attestation where available. |
| Hardware acceptance lane | Hosted CI does not expose every GPU, ClamAV installation, or an interactive desktop. | A documented Windows 10/11 acceptance matrix runs GPU/VRAM, ClamAV, normal-user CPU-care integration, and the full UI probe before a stable release. |
| Security and privacy boundary review | YUMRAM checks security state and offers a second-opinion scan; it is not a full AV/VPN/backup replacement. | README, in-app help and release notes state limitations clearly; no ambiguous "protected" state when an active scan or hardware capability was not available. |

## P1 — Performance diagnosis and safer CPU scheduling

### A. CPU Sets prototype

Process Lasso demonstrates the value of persistent CPU rules and adaptive CPU restraint. YUMRAM already has foreground-aware CPU care and a game benchmark, but current make-room behavior sets hard process affinity.

**Proposed work:** prototype SetProcessDefaultCpuSets on Windows 10/11. Query CPU-set topology, exclude reserved or efficiency/power-inappropriate sets unless the profile explicitly requires them, save original state, confirm the OS accepted the assignment, and restore on calm state, foreground switch, process exit, app disable, and YUMRAM shutdown. Keep a compatibility fallback only after Windows-version testing.

**Required tests:** API availability, unsupported CPU-set mappings, hybrid P/E cores, multiple processor groups, protected/system processes, permission failures, stale PID/start-time reuse, restore after forced termination, and a synthetic foreground/game workload. Compare actual app responsiveness and benchmark variance against current affinity behavior. Do not ship based on a unit test alone.

### B. Guided performance diagnosis using Windows ETW

WPR/WPA already provide detailed CPU, disk, power and application tracing.

**Proposed work:** add a user-started, time-limited diagnostic capture with a visible countdown, scope options, a local-only default, and an export preview. Explain that traces can include process names, file paths and other activity metadata. Offer a summary of CPU saturation, disk latency/queue, memory pressure, and top contributors; use WPA/PerfView-compatible ETL output for deeper diagnosis.

**Required tests:** capture cancellation, duration cap, trace-file size cap, cleanup on error, no automatic upload, explicit consent before export, and privacy redaction warnings.

## P1 — Application and device maintenance

Patch My PC and Ninite show how much work a low-friction application updater can remove for users.

**Proposed work:**
- improve WinGet matching and handling for apps installed by other channels;
- show package ID, publisher, installed version, target version, update source and restart requirements;
- maintain an explicit skip/hold list and a user-controlled schedule;
- keep update results with exit code and post-update version verification;
- add a "review all, update selected" workflow; unattended install remains opt-in;
- use Windows Update/OEM sources for drivers and firmware; provide backup/restore guidance before high-impact driver or firmware work.

**Required tests:** incorrect package match, publisher mismatch, stale manifests, no-update result, installer failure, reboot pending, rollback/restore guidance, interrupted update, and preservation of user data.

## P1 — CLI and support automation

WinMemoryCleaner, WinUtil and Ninite demonstrate the benefit of repeatable operations.

**Proposed work:** introduce a documented command-line surface with read-only status, health report JSON, update check, diagnostics export and explicitly invoked actions. Use stable exit codes and support dry-run for every destructive or system-changing command. Do not let CLI bypass GUI safety prompts or protected-process rules.

**Required tests:** machine-readable schema versioning, invalid argument behavior, non-admin behavior, cancellation, dry-run parity, exit-code contracts, and no accidental action when launched without a verb.

## P2 — Broader visibility, not riskier automation

### A. Advanced startup inventory

Use Autoruns as a discovery benchmark. Add read-only categories for more auto-start surfaces such as shell extensions, Winlogon entries, drivers and additional scheduled-task triggers. Display signer, publisher, path, persistence reason and risk. Keep risky categories read-only at first; any later disable action must have exact backups and per-location restore tests.

### B. Faster storage analysis

> **Decision (5.27.4):** dropped. The user chose to remove the Disk space page and Disk cleanup's file finder; File Explorer (and Windows Settings › Storage) does that job, and Disk cleanup opens it. Kept here for the record.

Use WizTree and WinDirStat as speed and exploration benchmarks. Add scan snapshots, compare-two-scans, filters for file types/path patterns, pause/resume, and saved CSV/JSON reports. Prototype optional NTFS metadata scanning only as a clearly labelled elevated mode, with a non-raw-disk fallback. Keep full-hash exact-duplicate verification before delete.

### C. Hardware sensor clarity

Use HWiNFO as the breadth benchmark. Improve each YUMRAM reading with source, freshness, confidence and permissions. Consider optional sensor sharing only after reviewing the vendor's documented interface, licensing and support burden. Do not install a kernel driver just to make a dashboard look more complete.

### D. Network diagnostics

Build on DNS testing and VPN status with gateway reachability, route, packet loss, jitter, TLS/DNS resolution and adapter checks. Distinguish local-network, ISP, DNS and VPN failures. Show which public test endpoints are used; no background external testing by default.

### E. Privacy profiles and accessibility

Add version-aware Recommended / Private / Strict profiles with a preview of each change, export/import, undo, and compatibility warnings. Improve keyboard navigation, screen-reader labels, high contrast and localization before dramatically expanding the tweak catalogue.

## P3 — Useful integrations

- Optional hand-off to WPR/WPA, HWiNFO, Windows Security, OEM support pages, and backup products.
- Package-manager distribution only after signed builds and reproducible release evidence are established.
- Enterprise multi-PC or remote management only after there is a clear support, privacy, update and security operating model.

These areas have high ongoing security, legal, reliability or support costs and are better handled by established products or Windows itself.

## Release gates

A feature is not complete until:
1. the user-facing behavior and its limits are documented;
2. errors, missing hardware, non-admin mode and cancellation are handled;
3. a test covers the real action and the restore path;
4. Windows PowerShell 5.1 CI is green on the exact PR head;
5. appropriate real-hardware or interactive acceptance has been performed;
6. logs/report output explain what happened without exposing private data;
7. there is a rollback or recovery story for system-changing operations.

## Source benchmark

The detailed competitor comparison and vendor links are maintained in [COMPETITIVE-REVIEW.md](COMPETITIVE-REVIEW.md). The most important primary sources for the roadmap are:

- [Process Lasso documentation](https://bitsum.com/apps/process-lasso/docs/)
- [Microsoft CPU Sets](https://learn.microsoft.com/en-us/windows/win32/procthread/cpu-sets)
- [Microsoft Windows Performance Recorder](https://learn.microsoft.com/en-us/windows-hardware/test/wpt/introduction-to-wpr)
- [Patch My PC Home Updater](https://patchmypc.com/product/home-updater/)
- [Ninite Updater](https://ninite.com/updater/)
- [Microsoft Sysinternals Autoruns](https://learn.microsoft.com/en-us/sysinternals/downloads/autoruns/)
- [WizTree](https://www.wiztree.world/about/)
- [HWiNFO](https://www.hwinfo.com/about-software/)
- [O&O ShutUp10++](https://manuals.oo-software.com/ooshutup10/docs/introduction/feature-comparison/)
- [WinUtil](https://winutil.christitus.com/)
