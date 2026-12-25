// Copyright (C) 2026 BMJ Software
// YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
// YUMRAM-Setup.exe - per-user installer (5.12). The release zip is embedded as a resource.
// Installs to the folder YUMRAM is already in, else %LOCALAPPDATA%\Programs\YUMRAM (no administrator), adds Start menu (+ optional desktop)
// shortcuts and an entry in Settings > Apps (HKCU ...\Uninstall\YUMRAM) whose Uninstall runs
// "YUMRAM.exe --uninstall". Reinstalling/upgrading keeps the user's settings and data (root *.json / *.log).
//   /S            silent      /D=<folder>   install folder      /NoShortcuts  /NoRegister  /NoLaunch
//   /NoUpdateCheck  /NoOnlineResearch  /NoSharedResults   switch off a feature that contacts a service on its own
//   /Look=<seconds>   with /S /NoLaunch: how long setup looks whether YUMRAM.exe is still there before it ends (60; 5.29.3)
//   Exit codes: 0 installed, 1 not installed (the reason is in the error output), 20 installed, but YUMRAM.exe is gone again (5.29.3)
//   (5.28.9: /NoSharedResults has no checkbox any more - the weekly game tips file follows the update check - and
//   still keeps that file off.)
//   (5.27.7, issue #9: the privacy policy and these choices are shown before installing; see PrivacyUrl).
// Build: Tools\Build-Release.ps1 (csc /resource:YUMRAM-<ver>.zip,YUMRAM.zip).
using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Windows.Forms;
using Microsoft.Win32;

[assembly: AssemblyTitle("YUMRAM Setup")]
[assembly: AssemblyProduct("YUMRAM")]
[assembly: AssemblyCompany("BMJ Software")]

static class YumramSetup
{
    static string Version = "";
    public const string PrivacyUrl = "https://bmjsoftware.github.io/privacy.html";
    // Written to install-choices.json; YUMRAM applies it once at its next start (Core\Config.ps1 Import-YumInstallChoices).
    public static readonly string[] ChoiceKeys = { "UpdateCheckEnabled", "EnableOnlineResearch", "CommunityUseShared" };

    [STAThread]
    static int Main(string[] args)
    {
        bool silent = false, shortcuts = true, register = true, launch = true, asked = false; int look = 60;
        var off = new System.Collections.Generic.List<string>();
        string dir = InstalledFolder() ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), @"Programs\YUMRAM");
        foreach (var a in args)
        {
            if (a.Equals("/S", StringComparison.OrdinalIgnoreCase)) silent = true;
            else if (a.StartsWith("/D=", StringComparison.OrdinalIgnoreCase)) { dir = a.Substring(3).Trim('"'); asked = true; }
            else if (a.Equals("/NoShortcuts", StringComparison.OrdinalIgnoreCase)) shortcuts = false;
            else if (a.Equals("/NoRegister", StringComparison.OrdinalIgnoreCase)) register = false;
            else if (a.Equals("/NoLaunch", StringComparison.OrdinalIgnoreCase)) launch = false;
            else if (a.StartsWith("/Look=", StringComparison.OrdinalIgnoreCase)) { int n; if (int.TryParse(a.Substring(6), out n) && n >= 0 && n <= 600) look = n; }
            else if (a.Equals("/NoUpdateCheck", StringComparison.OrdinalIgnoreCase)) off.Add("UpdateCheckEnabled");
            else if (a.Equals("/NoOnlineResearch", StringComparison.OrdinalIgnoreCase)) off.Add("EnableOnlineResearch");
            else if (a.Equals("/NoSharedResults", StringComparison.OrdinalIgnoreCase)) off.Add("CommunityUseShared");
        }
        dir = TargetFolder(dir);
        try { Version = ReadEmbeddedVersion(); } catch { Version = "?"; }
        if (silent)
        {
            // A silent upgrade without switches keeps the choices already made; each switch turns its feature off.
            // /NoLaunch: a YUMRAM that was open and had to close for the upgrade is opened again all the same (5.29.3).
            try { Install(dir, shortcuts, false, register); if (asked) Console.WriteLine("Installed in " + dir); if (off.Count > 0) WriteChoices(dir, off.Contains(ChoiceKeys[0]) ? false : (bool?)null, off.Contains(ChoiceKeys[1]) ? false : (bool?)null, off.Contains(ChoiceKeys[2]) ? false : (bool?)null); if (launch || (ClosedRunning && File.Exists(Path.Combine(dir, "YUMRAM.exe")))) Start(dir);
                // Nobody opens YUMRAM now (winget), so nothing would tell that its program file went a moment later (line 182, D-068).
                if (!launch && !StaysThere(Path.Combine(dir, "YUMRAM.exe"), look)) { Console.Error.WriteLine(AfterFinish(dir, false)); return FileGone; }
                return 0; }
            catch (Exception ex) { Console.Error.WriteLine(ex.Message); return 1; }
        }
        Application.EnableVisualStyles();
        using (var f = new SetupForm(dir)) { Application.Run(f); return f.Result; }
    }

    // 5.29.3 (Q-084): the folder YUMRAM is installed in (Settings > Apps knows it), or null. Setup always offered the standard
    // folder, so a YUMRAM somewhere else got a second copy beside it, with new settings.
    public static string InstalledFolder()
    {
        try
        {
            using (var k = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Uninstall\YUMRAM"))
                return k == null ? null : UsableInstall(k.GetValue("InstallLocation", "") as string);
        }
        catch { return null; }
    }
    internal static string UsableInstall(string dir)
    {
        try { dir = Path.GetFullPath((dir ?? "").Trim().Trim('"')).TrimEnd('\\'); return HasYumram(dir) ? dir : null; } catch { return null; }
    }
    // Without YUMRAM.exe too: antivirus may have taken exactly that file, and setup is how people get it back.
    internal static bool HasYumram(string dir) { try { return File.Exists(Path.Combine(dir, @"App\YUMRAM.ps1")); } catch { return false; } }
    // The folder picked with Browse: a YUMRAM folder is used itself, in any other one YUMRAM gets its own folder.
    internal static string PickedFolder(string picked) { return HasYumram(picked) ? picked : Path.Combine(picked, "YUMRAM"); }
    // 5.29.3: a folder typed in, or given with /D=, that holds other things: YUMRAM gets its own folder there too. It used to go
    // right between them, over files of the same name. A YUMRAM that is damaged or only partly removed counts as YUMRAM's.
    internal static string TargetFolder(string dir)
    {
        try
        {
            string full = Path.GetFullPath((dir ?? "").Trim().Trim('"'));
            if (HasYumram(full) || !Directory.Exists(full)) return dir;
            foreach (string own in new[] { ".git", "YUMRAM.exe", "YUMRAM.log", YumZip.ProgramCopy.MarkName, YumZip.ProgramList.FileName, @"clamav\quarantine", "uninstall-backups" })
                if (File.Exists(Path.Combine(full, own)) || Directory.Exists(Path.Combine(full, own))) return dir;
            if (Path.GetDirectoryName(full) != null && Directory.GetFileSystemEntries(full).Length == 0) return dir;
            return Path.Combine(full, "YUMRAM");
        }
        catch { return dir; }   // Install says what is wrong with it
    }
    // Under the folder field, before Install is pressed (WORDS-LOST-FILES-QA, part 2).
    internal static string WhereText(string typed)
    {
        string real = TargetFolder(typed);
        return (real == typed ? "YUMRAM will be installed in " : "This folder has other things in it, so YUMRAM gets its own folder: ") + real;
    }
    internal static bool SameFolder(string a, string b)
    {
        try { return string.Equals(Path.GetFullPath(a).TrimEnd('\\'), Path.GetFullPath(b).TrimEnd('\\'), StringComparison.OrdinalIgnoreCase); } catch { return false; }
    }
    // What the two privacy ticks show for a folder: the choices saved there, else setup's normal ones.
    internal static bool UpdatesTick(string dir) { return CurrentChoice(dir, ChoiceKeys[0], true); }
    // 5.28.8 (CEO): opt-in. A saved "on" counts only after 5.28.8 switched the old default off once
    // (OnlineLookupsOptIn5288) - before that it was setup's own tick, not the user's choice.
    internal static bool ResearchTick(string dir) { return CurrentChoice(dir, "OnlineLookupsOptIn5288", false) && CurrentChoice(dir, ChoiceKeys[1], false); }

    // 5.29.3 (Q-085): a YUMRAM that stays open while its files are replaced keeps running the old version and writes its own
    // settings over the choices made here. It is asked to close (it saves first); if it stays open, nothing is changed.
    public static bool ClosedRunning;
    // 5.29.3 (Q-131): the pointer moving away is what frees a YUMRAM that can't answer; its own Exit works then too. The words are
    // QA's (D-048). They are true only when YUMRAM never got the request to close, or it was taken back, and YUMRAM was seen open after that (code 4).
    internal const string StillOpen = "YUMRAM didn't close, so nothing was changed. Your old version is still open. Please move the mouse away from YUMRAM's window, wait a few seconds, and try again. If that doesn't help, right-click YUMRAM's icon near the clock, choose \"Exit YUMRAM\", and try again.";
    static void CloseRunning(string staging, string dir)
    {
        try { using (System.Threading.Mutex.OpenExisting(@"Local\YUMRAM-V5-SingleInstance")) { } }
        catch (System.Threading.WaitHandleCannotBeOpenedException) { return; }   // no YUMRAM is open
        catch (UnauthorizedAccessException) { }                                  // open as administrator
        int code = 7;
        try
        {
            // The new YUMRAM.exe looks whether the open one is the one in this folder, and asks only that one.
            using (var p = Process.Start(new ProcessStartInfo(Path.Combine(staging, "YUMRAM.exe"), "--close-running --target \"" + dir + "\"") { UseShellExecute = false, CreateNoWindow = true }))
                if (p.WaitForExit(90000)) code = p.ExitCode;
        }
        catch (System.ComponentModel.Win32Exception) { }
        if (code == 6) return;   // another folder's YUMRAM
        if (code == 4) throw new IOException(StillOpen);
        if (code != 0) throw new IOException("YUMRAM is still open. Close it (right-click its icon near the clock > Exit) and try again. Nothing was changed.");
        ClosedRunning = true;
    }

    static Stream Payload() { return Assembly.GetExecutingAssembly().GetManifestResourceStream("YUMRAM.zip"); }

    static string ReadEmbeddedVersion()
    {
        using (var z = new ZipArchive(Payload(), ZipArchiveMode.Read))
        {
            var e = z.GetEntry("VERSION");
            using (var r = new StreamReader(e.Open())) return r.ReadToEnd().Trim();
        }
    }

    // 5.28.4 (GitHub #17): the package is checked and unpacked into a fresh folder next to the install (Launcher\SafeZip.cs:
    // no entry can land outside it, nothing is written if one entry is unsafe), its VERSION and main files are checked,
    // the current program files are backed up to .previous (built as .previous-new first, so the last good backup is
    // never deleted before the new one is complete), and only then copied in. If copying fails, the backup is put back:
    // the result is the old complete version or the new complete version, never a mix. User data is never overwritten.
    // 5.28.6 (GitHub #39): program files only - the same two lists as Launcher\YumramLauncher.cs (the in-app updater and
    // its rollback; Tests\Qa5286InstallTest.ps1 checks that they match). Everything else in the folder is the user's and is
    // never copied over, never part of the backup and never put back.
    static readonly string[] ProgramDirs = { "App", "Config", "Core", "UI", "Launcher", "Tools" };
    static readonly string[] ProgramRootExtensions = { "", ".md", ".exe" };   // VERSION, LICENSE, README.md, CHANGELOG.md, YUMRAM.exe
    internal static bool IsProgramFile(string relative)
    {
        int slash = relative.IndexOf('\\');
        if (slash >= 0)
        {
            string top = relative.Substring(0, slash);
            foreach (string d in ProgramDirs) if (string.Equals(d, top, StringComparison.OrdinalIgnoreCase)) return true;
            return false;
        }
        string ext = Path.GetExtension(relative);
        foreach (string e in ProgramRootExtensions) if (string.Equals(e, ext, StringComparison.OrdinalIgnoreCase)) return true;
        return false;
    }
    // only (5.29.3): the names to copy, YUMRAM's own list; null = every program file (setup's own package, or no list to be found).
    static void CopyTree(string from, string to, bool renameRunningExe, bool goingBack, System.Collections.Generic.HashSet<string> only)
    {
        var files = new System.Collections.Generic.List<string>(Directory.GetFiles(from, "*", SearchOption.TopDirectoryOnly));
        foreach (string d in ProgramDirs) { string p = Path.Combine(from, d); if (Directory.Exists(p)) files.AddRange(Directory.GetFiles(p, "*", SearchOption.AllDirectories)); }
        foreach (string file in YumZip.ProgramCopy.Order(files, from, goingBack))
        {
            string rel = file.Substring(from.Length).TrimStart('\\');
            if (!IsProgramFile(rel) || (only != null && !only.Contains(rel))) continue;
            string dest = Path.Combine(to, rel);
            if (YumZip.SafeZip.HasReparsePoint(Path.GetDirectoryName(dest), to)) throw new IOException("a link inside the install folder: " + Path.GetDirectoryName(dest));
            Directory.CreateDirectory(Path.GetDirectoryName(dest));
            YumZip.ProgramCopy.Put(file, dest, renameRunningExe && string.Equals(rel, "YUMRAM.exe", StringComparison.OrdinalIgnoreCase));
        }
    }

    public static void Install(string dir, bool startMenu, bool desktop, bool register)
    {
        dir = Path.GetFullPath(dir).TrimEnd('\\');
        // 5.28.6 (GitHub #39): a first install only looked at the folder itself, which did not exist yet - so YUMRAM could
        // go into OneDrive (or a linked folder), where it can never update itself. Its parent folders count too.
        string why = InstallFolderProblem(dir);
        if (why != null) throw new IOException(why);
        string parent = Path.GetDirectoryName(dir);
        if (parent != null) Directory.CreateDirectory(parent);
        // 5.28.5: never install over a development copy (a git folder, or a worktree where .git is a file).
        if (Directory.Exists(Path.Combine(dir, ".git")) || File.Exists(Path.Combine(dir, ".git"))) throw new IOException("This folder is a development copy of YUMRAM (git); choose another folder. Nothing was changed: " + dir);
        string staging = dir + ".setup-" + Guid.NewGuid().ToString("N").Substring(0, 8);
        bool closed = false;
        string installed = Version;   // 5.28.9: Settings > Apps shows the package's own VERSION
        try
        {
            YumZip.SafeZip.ExtractToNewFolder(Payload(), staging);
            foreach (string need in new[] { "VERSION", "YUMRAM.exe", @"App\YUMRAM.ps1" })
                if (!File.Exists(Path.Combine(staging, need))) throw new InvalidDataException("The installer package is incomplete (" + need + " missing). Nothing was changed.");
            string v = File.ReadAllText(Path.Combine(staging, "VERSION")).Trim();
            if (Version != "?" && Version != "" && v != Version) throw new InvalidDataException("The package says version " + v + " but the installer is " + Version + ". Nothing was changed.");
            installed = v;
            Directory.CreateDirectory(dir);
            bool upgrade = HasYumram(dir);
            string previous = Path.Combine(dir, ".previous"), fresh = Path.Combine(dir, ".previous-new");
            if (upgrade) { ClosedRunning = false; CloseRunning(staging, dir); closed = ClosedRunning; }
            // 5.29.3 (Q-088): after an interrupted update the files here are a mix: never a backup, the one from before is kept.
            bool mixed = File.Exists(Path.Combine(dir, YumZip.ProgramCopy.MarkName));
            bool canGoBack = mixed ? HasYumram(previous) : upgrade;
            var ours = YumZip.ProgramList.Read(staging, dir);
            if (upgrade && !mixed)
            {
                if (Directory.Exists(fresh)) Directory.Delete(fresh, true);
                CopyTree(dir, fresh, false, false, ours);
                if (!File.Exists(Path.Combine(fresh, @"App\YUMRAM.ps1"))) throw new IOException("The backup of the current version is incomplete. Nothing was changed.");
                if (Directory.Exists(previous)) Directory.Delete(previous, true);
                Directory.Move(fresh, previous);
            }
            FileStream mark = YumZip.ProgramCopy.Begin(dir);
            try { CopyTree(staging, dir, true, false, null); }
            catch
            {
                // Without a version to put back, or when that fails too, the mark stays: YUMRAM.exe says so at its next start.
                bool back = false;
                if (canGoBack) { try { CopyTree(previous, dir, true, true, ours); back = true; } catch { } }
                if (back) YumZip.ProgramCopy.End(mark); else mark.Dispose();
                throw;
            }
            YumZip.ProgramCopy.End(mark);
        }
        catch { if (closed) { try { Start(dir); } catch { } } throw; }   // the YUMRAM that was open is opened again
        finally { try { if (Directory.Exists(staging)) Directory.Delete(staging, true); } catch { } }
        string exe = Path.Combine(dir, "YUMRAM.exe");
        if (startMenu) Shortcut(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), "YUMRAM.lnk"), exe, dir);
        if (desktop) Shortcut(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), "YUMRAM.lnk"), exe, dir);
        if (register)
        {
            using (var k = Registry.CurrentUser.CreateSubKey(@"Software\Microsoft\Windows\CurrentVersion\Uninstall\YUMRAM"))
            {
                k.SetValue("DisplayName", "YUMRAM");
                k.SetValue("DisplayVersion", installed);
                k.SetValue("Publisher", "YUMRAM contributors");
                k.SetValue("DisplayIcon", exe + ",0");
                k.SetValue("InstallLocation", dir);
                k.SetValue("UninstallString", "\"" + exe + "\" --uninstall");
                k.SetValue("QuietUninstallString", "\"" + exe + "\" --uninstall /S");
                k.SetValue("URLInfoAbout", "https://github.com/bmjsoftware/YumRam");
                k.SetValue("NoModify", 1, RegistryValueKind.DWord);
                k.SetValue("NoRepair", 1, RegistryValueKind.DWord);
                k.SetValue("EstimatedSize", (int)(DirSize(dir) / 1024), RegistryValueKind.DWord);
                k.SetValue("InstallDate", DateTime.Now.ToString("yyyyMMdd"));
            }
        }
    }

    // 5.28.6 (GitHub #39): null when YUMRAM can be installed (and later update itself) in this folder; otherwise why not, in
    // plain words. Refused: a OneDrive folder (also before it exists) and a folder that is - or sits inside - a link.
    public static string InstallFolderProblem(string dir)
    {
        const string pick = "Please choose another folder.";
        string full;
        try { full = Path.GetFullPath(dir).TrimEnd('\\'); } catch { return "This is not a usable folder. " + pick; }
        foreach (string v in new[] { "OneDrive", "OneDriveConsumer", "OneDriveCommercial" })
        {
            string od = Environment.GetEnvironmentVariable(v);
            if (string.IsNullOrEmpty(od)) continue;
            try { od = Path.GetFullPath(od).TrimEnd('\\'); } catch { continue; }
            if (od.Length > 3 && (string.Equals(full, od, StringComparison.OrdinalIgnoreCase) || full.StartsWith(od + "\\", StringComparison.OrdinalIgnoreCase)))
                return "YUMRAM cannot go in OneDrive: it could not update itself there. " + pick;
        }
        try { if (YumZip.SafeZip.HasReparsePoint(full, Path.GetPathRoot(full))) return "This folder is in OneDrive or behind a link, where YUMRAM could not update itself. " + pick; }
        catch { }
        return null;
    }

    // Only true/false for the three known keys; null = leave that setting as it is (the window never sets "shared").
    public static void WriteChoices(string dir, bool? updates, bool? research, bool? shared)
    {
        var parts = new System.Collections.Generic.List<string>();
        bool?[] v = { updates, research, shared };
        for (int i = 0; i < ChoiceKeys.Length; i++) if (v[i].HasValue) parts.Add("  \"" + ChoiceKeys[i] + "\": " + (v[i].Value ? "true" : "false"));
        if (parts.Count == 0) return;
        File.WriteAllText(Path.Combine(dir, "install-choices.json"), "{\r\n" + string.Join(",\r\n", parts.ToArray()) + "\r\n}\r\n");
    }

    // The value already saved in an existing YUMRAM's config.json (an upgrade shows what the user chose before).
    public static bool CurrentChoice(string dir, string key, bool fallback)
    {
        try
        {
            string cfg = Path.Combine(dir, "config.json");
            if (!File.Exists(cfg)) return fallback;
            var m = System.Text.RegularExpressions.Regex.Match(File.ReadAllText(cfg), "\"" + key + "\"\\s*:\\s*(true|false)");
            return m.Success ? m.Groups[1].Value == "true" : fallback;
        }
        catch { return fallback; }
    }

    static long DirSize(string d) { long s = 0; foreach (var f in Directory.GetFiles(d, "*", SearchOption.AllDirectories)) { try { s += new FileInfo(f).Length; } catch { } } return s; }

    static void Shortcut(string lnk, string target, string workDir)
    {
        Type t = Type.GetTypeFromProgID("WScript.Shell");
        dynamic sh = Activator.CreateInstance(t);
        dynamic sc = sh.CreateShortcut(lnk);
        sc.TargetPath = target; sc.WorkingDirectory = workDir; sc.IconLocation = target + ",0";
        sc.Description = "YUMRAM - keeps RAM and CPU free for what you are using";
        sc.Save();
    }

    // 5.29.3 (line 182, D-068): looks once a second, for so many seconds; ends at once when the file is gone. It only looks: nothing
    // is done to keep the file or to put it back (D-025).
    internal const int FileGone = 20;   // winget's entry gives this code the address of our help (ExpectedReturnCodes)
    internal static bool StaysThere(string file, int seconds)
    {
        for (int i = 0; ; i++) { if (!File.Exists(file)) return false; if (i >= seconds) return true; System.Threading.Thread.Sleep(1000); }
    }
    // 5.29.3 (line 182): what to tell the person after "Finish", or null. YUMRAM.exe can be gone again by then, and a start that
    // fails was left to Windows' own error window. Its only purpose is telling (D-025). Words: WORDS-UNTOLD-CASES-QA, part E.
    internal static string AfterFinish(string dir, bool start)
    {
        string exe = Path.Combine(dir, "YUMRAM.exe"), why = null;
        if (start && File.Exists(exe)) { try { Start(dir); } catch (Exception ex) { why = ex.Message; } }
        if (!File.Exists(exe)) return "Setup finished, but YUMRAM.exe is no longer in YUMRAM's folder, so YUMRAM can't be opened. Look in Windows Security, under \"Protection history\". If an entry names YUMRAM, leave Windows Security on, don't press Allow, and tell us the name it shows. If there is none, run this setup again.";
        return why == null ? null : "Setup finished, but Windows didn't open YUMRAM: " + why + "\n\nPlease try to open YUMRAM yourself. If that doesn't work either, tell us what Windows says.";
    }
    public static void Start(string dir) { Process.Start(new ProcessStartInfo(Path.Combine(dir, "YUMRAM.exe")) { WorkingDirectory = dir, UseShellExecute = true }); }

    class SetupForm : Form
    {
        public int Result = 1;
        TextBox path; CheckBox desktop, launch, updates, research; Button go, cancel; Label status, where; string whereFor;
        bool updatesSet, researchSet;   // ticked or unticked by the person: a change of folder leaves it
        public SetupForm(string dir)
        {
            Text = "YUMRAM Setup"; FormBorderStyle = FormBorderStyle.FixedDialog; MaximizeBox = false; MinimizeBox = false;
            StartPosition = FormStartPosition.CenterScreen; ClientSize = new Size(520, 488); Font = new Font("Segoe UI", 9.5f);
            BackColor = Color.FromArgb(24, 16, 33); ForeColor = Color.FromArgb(240, 232, 248);
            try { Icon = Icon.ExtractAssociatedIcon(Assembly.GetExecutingAssembly().Location); } catch { }
            var title = new Label { Text = "YUMRAM " + Version, Font = new Font("Segoe UI Semibold", 18f), AutoSize = true, Location = new Point(24, 20), ForeColor = Color.FromArgb(207, 168, 255) };
            var sub = new Label { Text = "Keeps RAM and CPU free for what you are using. Installs for you only - no administrator needed.\nYour settings and statistics are kept when you reinstall or update.", AutoSize = false, Size = new Size(470, 58), Location = new Point(26, 64), ForeColor = Color.FromArgb(190, 180, 205) };
            var lbl = new Label { Text = FolderLabel(dir), AutoSize = true, Location = new Point(26, 136) };
            path = new TextBox { Text = dir, Location = new Point(26, 158), Size = new Size(380, 26), BackColor = Color.FromArgb(36, 26, 48), ForeColor = ForeColor, BorderStyle = BorderStyle.FixedSingle };
            var browse = new Button { Text = "Browse...", Location = new Point(414, 156), Size = new Size(80, 28), FlatStyle = FlatStyle.Flat };
            browse.Click += (s, e) => { using (var fb = new FolderBrowserDialog { SelectedPath = path.Text }) if (fb.ShowDialog(this) == DialogResult.OK) { path.Text = PickedFolder(fb.SelectedPath); ShowWhere(); } };
            where = new Label { AutoSize = false, Size = new Size(468, 36), Location = new Point(26, 188), ForeColor = Color.FromArgb(190, 180, 205) };
            path.Leave += (s, e) => ShowWhere();
            desktop = new CheckBox { Text = "Desktop shortcut", Checked = true, AutoSize = true, Location = new Point(26, 198) };
            launch = new CheckBox { Text = "Start YUMRAM when setup finishes", Checked = true, AutoSize = true, Location = new Point(26, 224) };
            // Privacy (issue #9): what contacts a service on its own, switchable before YUMRAM first runs.
            var priv = new Label { Text = "Privacy - these connect on their own (you can change them later in Settings):", AutoSize = false, Size = new Size(470, 20), Location = new Point(26, 260), ForeColor = Color.FromArgb(207, 168, 255) };
            updates = new CheckBox { Text = "Check GitHub for YUMRAM updates (and a weekly file of game tips)", Checked = UpdatesTick(dir), AutoSize = true, Location = new Point(26, 284) };
            research = new CheckBox { Text = "Look up unknown programs online (Bing, Pollinations.ai, Wikipedia)", Checked = ResearchTick(dir), AutoSize = true, Location = new Point(26, 310) };
            updates.Click += (s, e) => updatesSet = true;
            research.Click += (s, e) => researchSet = true;
            path.TextChanged += (s, e) =>
            {
                lbl.Text = FolderLabel(path.Text);
                if (!updatesSet) updates.Checked = UpdatesTick(path.Text);
                if (!researchSet) research.Checked = ResearchTick(path.Text);
            };
            var note = new Label { Text = "Sharing your own results stays off unless you choose it. YUMRAM also downloads its virus list by itself; you can turn that off on the Security page.", AutoSize = false, Size = new Size(470, 36), Location = new Point(26, 342), ForeColor = Color.FromArgb(190, 180, 205) };
            var policy = new LinkLabel { Text = "Read the privacy policy", AutoSize = true, Location = new Point(26, 380), LinkColor = Color.FromArgb(207, 168, 255), ActiveLinkColor = Color.White };
            policy.LinkClicked += (s, e) => { try { Process.Start(new ProcessStartInfo(PrivacyUrl) { UseShellExecute = true }); } catch { } };
            status = new Label { Text = "", AutoSize = false, Size = new Size(300, 52), Location = new Point(26, 436), ForeColor = Color.FromArgb(134, 239, 172) };
            go = new Button { Text = "Install", Location = new Point(330, 438), Size = new Size(80, 32), FlatStyle = FlatStyle.Flat, BackColor = Color.FromArgb(168, 85, 247), ForeColor = Color.White };
            cancel = new Button { Text = "Cancel", Location = new Point(416, 438), Size = new Size(80, 32), FlatStyle = FlatStyle.Flat };
            cancel.Click += (s, e) => Close();
            go.Click += (s, e) =>
            {
                if (go.Text == "Finish")
                {
                    string trouble = AfterFinish(path.Text, launch.Checked); Result = trouble == null ? 0 : 1;
                    if (trouble != null) MessageBox.Show(this, trouble, "YUMRAM Setup", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                    Close(); return;
                }
                // Enter in the folder field: the line under it wasn't there yet, so it comes first when YUMRAM goes somewhere else.
                bool seen = whereFor == path.Text; ShowWhere();
                string have = InstalledFolder(), real = TargetFolder(path.Text);
                if (!seen && real != path.Text) return;
                if (have != null && !SameFolder(have, real) && MessageBox.Show(this, "YUMRAM is already installed in\n" + have + "\n\nThis sets up a second copy in\n" + real + "\n\nThe second copy has its own settings, not the ones you have now. The Start menu and Settings > Apps will open that one; the first copy stays in its folder.\n\nSet up a second copy?", "YUMRAM Setup", MessageBoxButtons.YesNo, MessageBoxIcon.Question, MessageBoxDefaultButton.Button2) != DialogResult.Yes) return;
                go.Enabled = false; cancel.Enabled = false; path.Enabled = false; browse.Enabled = false;
                path.Text = real; ShowWhere();
                status.ForeColor = Color.FromArgb(240, 232, 248); status.Text = HasYumram(path.Text) ? "Installing... YUMRAM closes for this if it is open." : "Installing..."; Refresh();
                try { Install(path.Text, true, desktop.Checked, true); WriteChoices(path.Text, updates.Checked, research.Checked, null); status.ForeColor = Color.FromArgb(134, 239, 172); status.Text = "Installed. YUMRAM is in the Start menu and in Settings > Apps."; go.Text = "Finish"; go.Enabled = true; }
                catch (Exception ex) { Problem(ex.Message); go.Enabled = true; cancel.Enabled = true; path.Enabled = true; browse.Enabled = true; }
            };
            foreach (Control c in new Control[] { desktop, launch, priv, updates, research, note, policy, status, go, cancel }) c.Top += 36;
            ClientSize = new Size(ClientSize.Width, ClientSize.Height + 36); ShowWhere();
            Controls.AddRange(new Control[] { title, sub, lbl, path, browse, where, desktop, launch, priv, updates, research, note, policy, status, go, cancel });
            AcceptButton = go; CancelButton = cancel;
        }
        void ShowWhere() { whereFor = path.Text; where.Text = WhereText(path.Text); }
        // The whole message is readable: the window grows with it.
        internal void Problem(string why)
        {
            status.ForeColor = Color.FromArgb(248, 113, 113); status.Text = "Could not install: " + why;
            int need = TextRenderer.MeasureText(status.Text, status.Font, new Size(status.Width - 8, 0), TextFormatFlags.WordBreak).Height + 6, more = need - status.Height;
            if (more > 0) { ClientSize = new Size(ClientSize.Width, ClientSize.Height + more); status.Height = need; }
        }
        static string FolderLabel(string dir) { return HasYumram(dir) ? "Install to (YUMRAM is already here and will be updated)" : "Install to"; }
    }
}
