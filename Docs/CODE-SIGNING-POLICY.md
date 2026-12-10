# Code signing policy

Status: **YUMRAM's program files are not code-signed yet.** This policy is published ahead of signing so that it is in
place when a signing provider accepts the project (GitHub issue #9). The SignPath Foundation attribution below is added
only once SignPath has accepted YUMRAM - until then nothing in YUMRAM, its installer or its website says it is signed.

## What gets signed

Only files built from this repository's own source, by the release workflow (`.github/workflows/release.yml`) from a
tagged commit on `main`:

- `YUMRAM.exe` (the launcher, built from `Launcher\`),
- `YUMRAM-Setup-<version>.exe` (the installer, built from `Launcher\YumramSetup.cs`).

Third-party files are never signed with YUMRAM's certificate. YUMRAM downloads WireGuard's driver from
download.wireguard.com only when a VPN tunnel is first added; it keeps its maker's own signature.

## Team and roles

YUMRAM is made by one person, so one person holds every role:

| Role | Who |
|---|---|
| Author / committer | BigManJer ([@bigmanjer](https://github.com/bigmanjer)), BMJ Software |
| Reviewer | BigManJer - changes from anyone else (pull requests) are reviewed before they are merged |
| Approver (approves each signing request) | BigManJer |

Every account with these roles uses multi-factor authentication on GitHub and on the signing provider.

## How a release is approved

1. All tests run on GitHub (`.github/workflows/tests.yml`, Windows PowerShell 5.1) and must pass on the commit.
2. The release is tagged from `main`; the release workflow builds it on GitHub's own runners - never on a personal PC.
3. The approver checks the version, the changelog and the test run, then approves the signing request.
4. After publishing, the update manifest (version, file names, SHA-256) is signed with BMJ Software's own update key
   (`Tools\Sign-UpdateManifest.ps1`); YUMRAM's updater installs nothing whose manifest signature does not check out.
   This is separate from code signing and already in place (see `SECURITY.md`).

A signing request is refused when the tests did not pass, the build did not come from the release workflow, or the files
are not exactly the ones the workflow built.

The release workflow already contains the signing steps; they switch on once the repository has the SignPath secret
and variable (`Docs/SIGNPATH-APPLICATION.md`). They sign `YUMRAM.exe` first, build the zip and installer around the
signed file, sign the installer, and check every signature before anything is published.

## Privacy

This program will not transfer any information to other networked systems unless specifically requested by the user or
the person installing or operating it. The installer asks about update checks, online research for unknown programs
and downloading shared game results (each also has a switch in Settings › Privacy); the virus database's daily update
has its own switch on the Security page; the VPN, speed test and reports run only when the user starts them. No tracking, analytics or ads. Every network
feature, what it sends and to whom: [privacy policy](https://bmjsoftware.github.io/privacy.html).

## Attribution (only after acceptance)

Once accepted by SignPath Foundation, this line is added here and on the release page:

> Free code signing provided by SignPath.io, certificate by SignPath Foundation.

## Contact

Security problems: see `SECURITY.md`. Everything else: bmjsoftware@gmail.com or a GitHub issue.
