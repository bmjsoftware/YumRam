# SignPath Foundation: application and setup (GitHub #9)

Everything on YUMRAM's side is ready. What is left can only be done by the maintainer, because it needs the
maintainer's own accounts: apply, then add one secret and one variable to the repository. Until then releases are
built unsigned, exactly as before (`.github/workflows/release.yml` checks for the secret).

## 1. Apply (https://signpath.org/apply)

Answers to SignPath Foundation's conditions (https://signpath.org/terms), ready to paste:

| Question | Answer |
|---|---|
| Project | YUMRAM - a free all-in-one Windows PC care program (RAM, startup, cleanup, updates, security, free VPN) |
| Repository | https://github.com/bmjsoftware/YumRam |
| Download page | https://github.com/bmjsoftware/YumRam/releases (also on winget) |
| Licence | GPL-3.0-or-later, for every file (`LICENSE`, a header in every source file, checked by `Tests/LicenseTest.ps1`) |
| Proprietary parts | None. YUMRAM is PowerShell and C# compiled from this repository; it uses only Windows and .NET system libraries. WireGuard's driver is downloaded from download.wireguard.com when a VPN is first added and keeps its own signature - YUMRAM never signs it. |
| Maintained / released | Yes - released regularly since 2026 (see CHANGELOG.md and the releases page). |
| What gets signed | `YUMRAM.exe` (built from `Launcher\YumramLauncher.cs`) and `YUMRAM-Setup-<version>.exe` (from `Launcher\YumramSetup.cs`), only as built by `release.yml` on GitHub-hosted runners from a tag on `main`. |
| Build | GitHub Actions, Windows runners, `Tools\Build-Release.ps1`; all tests run in the same workflow first. |
| Team and roles | One maintainer: BigManJer (@bigmanjer) is author, reviewer and approver; outside pull requests are reviewed before merging. MFA on GitHub and SignPath. |
| Code signing policy | https://github.com/bmjsoftware/YumRam/blob/main/Docs/CODE-SIGNING-POLICY.md (linked from the README as "Code signing policy") |
| Privacy | https://bmjsoftware.github.io/privacy.html - every network feature is listed, asked about in the installer or started by the user, and can be switched off. |
| System changes / uninstall | Changes are shown before they are made and can be undone; the installer registers a normal Windows uninstall entry. |
| Not a hacking tool | YUMRAM checks the user's own PC only; it does not scan networks or other machines for vulnerabilities. |

## 2. After acceptance: set up SignPath (in SignPath's web app)

1. Project slug **`YumRam`**, with GitHub.com as the trusted build system for `bmjsoftware/YumRam`.
2. Signing policy **`release-signing`** with **manual approval** by BigManJer (every release is approved by hand).
3. Two artifact configurations. GitHub hands the files over as a zip, so each one starts with `<zip-file>`. The
   product name and version are enforced, as the Foundation's terms require:

   **`yumram-exe`**

   ```xml
   <?xml version="1.0" encoding="utf-8"?>
   <artifact-configuration xmlns="http://signpath.io/artifact-configuration/v1">
     <parameters>
       <parameter name="version" required="true" />
     </parameters>
     <zip-file>
       <pe-file path="YUMRAM.exe" product-name="YUMRAM" product-version="${version}">
         <authenticode-sign />
       </pe-file>
     </zip-file>
   </artifact-configuration>
   ```

   **`yumram-setup`**: the same, with `path="YUMRAM-Setup-${version}.exe"`.

   SignPath's editor checks the XML when it is saved. If it asks for a different spelling, use the editor's version and
   keep the slugs.

## 3. Turn it on in the repository (GitHub › Settings › Secrets and variables › Actions)

- Secret **`SIGNPATH_API_TOKEN`**: a SignPath CI user token (submitter role only). Paste it yourself.
- Variable **`SIGNPATH_ORGANIZATION_ID`**: the organisation ID shown in SignPath.
- Optional variables, only if you chose other names: `SIGNPATH_PROJECT_SLUG`, `SIGNPATH_POLICY_SLUG`,
  `SIGNPATH_EXE_CONFIG`, `SIGNPATH_SETUP_CONFIG`.

The next release tag then signs `YUMRAM.exe`, builds the zip and installer around the signed file, signs the
installer, checks all three signatures and only then publishes. Each signing request waits up to an hour for your
approval in SignPath.

## 4. After the first signed release

- Add the attribution line to `Docs/CODE-SIGNING-POLICY.md` and the release notes:
  "Free code signing provided by SignPath.io, certificate by SignPath Foundation."
- Change the policy's status line to say releases are signed from that version on.
- Test on a clean Windows 10 and 11 PC: SmartScreen, install, update from the previous version, uninstall.
