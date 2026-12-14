// Copyright (C) 2026 BMJ Software
// YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
// YUMRAM-Setup.exe - per-user installer (5.12). The release zip is embedded as a resource.
// Installs to %LOCALAPPDATA%\Programs\YUMRAM (no administrator), adds Start menu (+ optional desktop)
// shortcuts and an entry in Settings > Apps (HKCU ...\Uninstall\YUMRAM) whose Uninstall runs
// "YUMRAM.exe --uninstall". Reinstalling/upgrading keeps the user's settings and data (root *.json / *.log).
//   /S            silent      /D=<folder>   install folder      /NoShortcuts  /NoRegister  /NoLaunch
//   /NoUpdateCheck  /NoOnlineResearch  /NoSharedResults   switch off a feature that contacts a service on its own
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
        bool silent = false, shortcuts = true, register = true, launch = true;
        var off = new System.Collections.Generic.List<string>();
        string dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), @"Programs\YUMRAM");
        foreach (var a in args)
        {
            if (a.Equals("/S", StringComparison.OrdinalIgnoreCase)) silent = true;
            else if (a.StartsWith("/D=", StringComparison.OrdinalIgnoreCase)) dir = a.Substring(3).Trim('"');
            else if (a.Equals("/NoShortcuts", StringComparison.OrdinalIgnoreCase)) shortcuts = false;
            else if (a.Equals("/NoRegister", StringComparison.OrdinalIgnoreCase)) register = false;
            else if (a.Equals("/NoLaunch", StringComparison.OrdinalIgnoreCase)) launch = false;
            else if (a.Equals("/NoUpdateCheck", StringComparison.OrdinalIgnoreCase)) off.Add("UpdateCheckEnabled");
            else if (a.Equals("/NoOnlineResearch", StringComparison.OrdinalIgnoreCase)) off.Add("EnableOnlineResearch");
            else if (a.Equals("/NoSharedResults", StringComparison.OrdinalIgnoreCase)) off.Add("CommunityUseShared");
        }
        try { Version = ReadEmbeddedVersion(); } catch { Version = "?"; }
        if (silent)
        {
            // A silent upgrade without switches keeps the choices already made; each switch turns its feature off.
            try { Install(dir, shortcuts, false, register); if (off.Count > 0) WriteChoices(dir, off.Contains(ChoiceKeys[0]) ? false : (bool?)null, off.Contains(ChoiceKeys[1]) ? false : (bool?)null, off.Contains(ChoiceKeys[2]) ? false : (bool?)null); if (launch) Start(dir); return 0; }
            catch (Exception ex) { Console.Error.WriteLine(ex.Message); return 1; }
        }
        Application.EnableVisualStyles();
        using (var f = new SetupForm(dir)) { Application.Run(f); return f.Result; }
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
    static void CopyTree(string from, string to, bool renameRunningExe)
    {
        var files = new System.Collections.Generic.List<string>(Directory.GetFiles(from, "*", SearchOption.TopDirectoryOnly));
        foreach (string d in ProgramDirs) { string p = Path.Combine(from, d); if (Directory.Exists(p)) files.AddRange(Directory.GetFiles(p, "*", SearchOption.AllDirectories)); }
        foreach (string file in files)
        {
            string rel = file.Substring(from.Length).TrimStart('\\');
            if (!IsProgramFile(rel)) continue;
            string dest = Path.Combine(to, rel);
            if (YumZip.SafeZip.HasReparsePoint(Path.GetDirectoryName(dest), to)) throw new IOException("a link inside the install folder: " + Path.GetDirectoryName(dest));
            Directory.CreateDirectory(Path.GetDirectoryName(dest));
            if (renameRunningExe && File.Exists(dest) && string.Equals(Path.GetFileName(dest), "YUMRAM.exe", StringComparison.OrdinalIgnoreCase))
            {
                try { if (File.Exists(dest + ".old")) File.Delete(dest + ".old"); } catch { }
                File.Move(dest, dest + ".old"); // works even while YUMRAM.exe runs
            }
            File.Copy(file, dest, true);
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
            bool upgrade = File.Exists(Path.Combine(dir, @"App\YUMRAM.ps1"));
            string previous = Path.Combine(dir, ".previous"), fresh = Path.Combine(dir, ".previous-new");
            if (upgrade)
            {
                if (Directory.Exists(fresh)) Directory.Delete(fresh, true);
                CopyTree(dir, fresh, false);
                if (!File.Exists(Path.Combine(fresh, @"App\YUMRAM.ps1"))) throw new IOException("The backup of the current version is incomplete. Nothing was changed.");
                if (Directory.Exists(previous)) Directory.Delete(previous, true);
                Directory.Move(fresh, previous);
            }
            try { CopyTree(staging, dir, true); }
            catch
            {
                if (upgrade) { try { CopyTree(previous, dir, true); } catch { } }
                throw;
            }
        }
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

    // Only true/false for the three known keys; null = leave that setting as it is.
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

    public static void Start(string dir) { Process.Start(new ProcessStartInfo(Path.Combine(dir, "YUMRAM.exe")) { WorkingDirectory = dir, UseShellExecute = true }); }

    class SetupForm : Form
    {
        public int Result = 1;
        TextBox path; CheckBox desktop, launch, updates, research, shared; Button go, cancel; Label status;
        public SetupForm(string dir)
        {
            Text = "YUMRAM Setup"; FormBorderStyle = FormBorderStyle.FixedDialog; MaximizeBox = false; MinimizeBox = false;
            StartPosition = FormStartPosition.CenterScreen; ClientSize = new Size(520, 488); Font = new Font("Segoe UI", 9.5f);
            BackColor = Color.FromArgb(24, 16, 33); ForeColor = Color.FromArgb(240, 232, 248);
            try { Icon = Icon.ExtractAssociatedIcon(Assembly.GetExecutingAssembly().Location); } catch { }
            var title = new Label { Text = "YUMRAM " + Version, Font = new Font("Segoe UI Semibold", 18f), AutoSize = true, Location = new Point(24, 20), ForeColor = Color.FromArgb(207, 168, 255) };
            var sub = new Label { Text = "Keeps RAM and CPU free for what you are using. Installs for you only - no administrator needed.\nYour settings and statistics are kept when you reinstall or update.", AutoSize = false, Size = new Size(470, 58), Location = new Point(26, 64), ForeColor = Color.FromArgb(190, 180, 205) };
            var lbl = new Label { Text = "Install to", AutoSize = true, Location = new Point(26, 136) };
            path = new TextBox { Text = dir, Location = new Point(26, 158), Size = new Size(380, 26), BackColor = Color.FromArgb(36, 26, 48), ForeColor = ForeColor, BorderStyle = BorderStyle.FixedSingle };
            var browse = new Button { Text = "Browse...", Location = new Point(414, 156), Size = new Size(80, 28), FlatStyle = FlatStyle.Flat };
            browse.Click += (s, e) => { using (var fb = new FolderBrowserDialog { SelectedPath = path.Text }) if (fb.ShowDialog(this) == DialogResult.OK) path.Text = Path.Combine(fb.SelectedPath, "YUMRAM"); };
            desktop = new CheckBox { Text = "Desktop shortcut", Checked = true, AutoSize = true, Location = new Point(26, 198) };
            launch = new CheckBox { Text = "Start YUMRAM when setup finishes", Checked = true, AutoSize = true, Location = new Point(26, 224) };
            // Privacy (issue #9): what contacts a service on its own, switchable before YUMRAM first runs.
            var priv = new Label { Text = "Privacy - these connect on their own (you can change them later in Settings):", AutoSize = false, Size = new Size(470, 20), Location = new Point(26, 260), ForeColor = Color.FromArgb(207, 168, 255) };
            updates = new CheckBox { Text = "Check GitHub for YUMRAM updates", Checked = CurrentChoice(dir, ChoiceKeys[0], true), AutoSize = true, Location = new Point(26, 284) };
            // 5.28.8 (CEO): opt-in. A saved "on" counts only after 5.28.8 switched the old default off once
            // (OnlineLookupsOptIn5288) - before that it was setup's own tick, not the user's choice.
            research = new CheckBox { Text = "Look up unknown programs online (Bing, Pollinations.ai, Wikipedia)", Checked = CurrentChoice(dir, "OnlineLookupsOptIn5288", false) && CurrentChoice(dir, ChoiceKeys[1], false), AutoSize = true, Location = new Point(26, 310) };
            shared = new CheckBox { Text = "Download other players' shared game results (GitHub)", Checked = CurrentChoice(dir, ChoiceKeys[2], true), AutoSize = true, Location = new Point(26, 336) };
            var note = new Label { Text = "Sharing your own results stays off unless you choose it. The VPN, virus scanner and look-ups only connect when you use them.", AutoSize = false, Size = new Size(470, 36), Location = new Point(26, 362), ForeColor = Color.FromArgb(190, 180, 205) };
            var policy = new LinkLabel { Text = "Read the privacy policy", AutoSize = true, Location = new Point(26, 400), LinkColor = Color.FromArgb(207, 168, 255), ActiveLinkColor = Color.White };
            policy.LinkClicked += (s, e) => { try { Process.Start(new ProcessStartInfo(PrivacyUrl) { UseShellExecute = true }); } catch { } };
            status = new Label { Text = "", AutoSize = false, Size = new Size(300, 52), Location = new Point(26, 436), ForeColor = Color.FromArgb(134, 239, 172) };
            go = new Button { Text = "Install", Location = new Point(330, 438), Size = new Size(80, 32), FlatStyle = FlatStyle.Flat, BackColor = Color.FromArgb(168, 85, 247), ForeColor = Color.White };
            cancel = new Button { Text = "Cancel", Location = new Point(416, 438), Size = new Size(80, 32), FlatStyle = FlatStyle.Flat };
            cancel.Click += (s, e) => Close();
            go.Click += (s, e) =>
            {
                if (go.Text == "Finish") { Result = 0; if (launch.Checked) Start(path.Text); Close(); return; }
                go.Enabled = false; cancel.Enabled = false; status.ForeColor = Color.FromArgb(240, 232, 248); status.Text = "Installing..."; Refresh();
                try { Install(path.Text, true, desktop.Checked, true); WriteChoices(path.Text, updates.Checked, research.Checked, shared.Checked); status.ForeColor = Color.FromArgb(134, 239, 172); status.Text = "Installed. YUMRAM is in the Start menu and in Settings > Apps."; go.Text = "Finish"; go.Enabled = true; }
                catch (Exception ex) { status.ForeColor = Color.FromArgb(248, 113, 113); status.Text = "Could not install: " + ex.Message; go.Enabled = true; cancel.Enabled = true; }
            };
            Controls.AddRange(new Control[] { title, sub, lbl, path, browse, desktop, launch, priv, updates, research, shared, note, policy, status, go, cancel });
            AcceptButton = go; CancelButton = cancel;
        }
    }
}
