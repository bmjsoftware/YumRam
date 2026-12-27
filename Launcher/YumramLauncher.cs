// Copyright (C) 2026 BMJ Software
// YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
// YUMRAM.exe - small native launcher and updater (5.10).
//
// Why a real launcher instead of PS2EXE: PS2EXE wraps the script in its own PowerShell host, and
// antivirus machine-learning engines repeatedly flag those builds (per file hash, so every release
// again). This launcher only starts Windows PowerShell with the readable scripts next to it.
//
//   YUMRAM.exe                     start YUMRAM (no console window). The manifest asks for
//                                  administrator, so the UAC prompt says "YUMRAM".
//   YUMRAM.exe --apply-update <staging> --target <folder> --wait-pid <pid> [--no-restart] [--restart-root <folder>]
//                                  wait for YUMRAM to close, back up the current program files to
//                                  <folder>\.previous, copy the verified update in (user data is
//                                  never overwritten), then start YUMRAM again.
//   YUMRAM.exe --rollback          close YUMRAM, put the program files from .previous back and note the version gone
//                                  back from (update-rollback.json), so it is not installed again automatically.
//
// Build: Tools\Build-Launcher.ps1 (uses the C# compiler that ships with .NET Framework 4).
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Windows.Forms;

[assembly: AssemblyTitle("YUMRAM")]
[assembly: AssemblyProduct("YUMRAM")]
[assembly: AssemblyDescription("YUMRAM launcher and updater")]
[assembly: AssemblyCompany("BMJ Software")]

static class YumramLauncher
{
    // 5.28.6 (GitHub #39): what an update backs up to .previous, installs, and a rollback puts back - program files only.
    // Everything else in the YUMRAM folder is the user's (settings, logs, threat-db, uninstall-backups, diagnostics, the
    // VPN registration warp-device.dat, scan-clean.bin, uninstall-history.txt...): it used to be copied into .previous on
    // every update and put back - stale - by a rollback. Launcher\YumramSetup.cs has the same two lists
    // (Tests\Qa5286InstallTest.ps1 checks that they match).
    static readonly string[] ProgramDirs = { "App", "Config", "Core", "UI", "Launcher", "Tools" };
    static readonly string[] ProgramRootExtensions = { "", ".md", ".exe" };   // VERSION, LICENSE, README.md, CHANGELOG.md, YUMRAM.exe
    // 5.28.6 (GitHub #39): YUMRAM.exe --rollback notes the version it went back from here, so the automatic update does
    // not install that version again (Core\Updates.ps1 Get-YumUpdateRollback).
    const string RollbackNote = "update-rollback.json";
    const string QuitSignal = @"Local\YUMRAM-V5-Quit";   // a running YUMRAM closes normally when this is set (Core\Updates.ps1)

    [STAThread]
    static int Main(string[] args)
    {
        string exeDir = AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\');
        try
        {
            CleanupOldExe(exeDir);
            string mode = args.Length > 0 ? args[0].ToLowerInvariant() : "";
            if (mode == "--apply-update")
            {
                SignalStarted(args);   // 5.28.6 (GitHub #39)
                // 5.15.7: an update that cannot be applied must never leave the user without YUMRAM. Log it and start the
                // version that is installed (no blocking error box - the in-app updater tries again later).
                try { return ApplyUpdate(args, exeDir); }
                catch (Exception ex)
                {
                    string target = Arg(args, "--target");
                    string logDir = string.IsNullOrEmpty(target) ? exeDir : target.Trim('"');
                    Log(logDir, "Updater: update not applied (" + ex.Message + "); starting the installed version again.");
                    try { if (Array.IndexOf(args, "--no-restart") < 0 && File.Exists(Path.Combine(logDir, @"App\YUMRAM.ps1"))) StartYumram(RestartRoot(args, logDir)); } catch { }
                    return 1;
                }
            }
            if (mode == "--rollback") return Rollback(exeDir, Array.IndexOf(args, "--no-restart") < 0);
            if (mode == "--close-running") return CloseForSetup(Arg(args, "--target"));   // 5.29.3 (Q-085)
            if (mode == "--uninstall") return Uninstall(exeDir, Array.IndexOf(args, "/S") >= 0);
            if (mode == "--scan") return ScanRequest(args, exeDir, "scan-request.txt");
            if (mode == "--shred") return ScanRequest(args, exeDir, "shred-request.txt");
            if (mode == "--play") return PlayRequest(args, exeDir);
            SetAppsVersion(exeDir, true);   // 5.28.9: also after an update made by an older YUMRAM
            return StartYumram(exeDir);
        }
        catch (Exception ex)
        {
            Log(exeDir, "Launcher error: " + ex);
            MessageBox.Show("YUMRAM could not start.\n\n" + ex.Message + "\n\nDetails: YUMRAM.log", "YUMRAM", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }

    // 5.28.6 (GitHub #39): tells the YUMRAM that started this updater that it really runs. Antivirus can stop a new updater
    // the moment it starts; that YUMRAM then stays open instead of closing (Core\Updates.ps1 Invoke-YumApplyStagedUpdate).
    static void SignalStarted(string[] args)
    {
        string name = Arg(args, "--started-signal");
        if (string.IsNullOrEmpty(name) || name.Length > 100 || !name.StartsWith(@"Local\YUMRAM-V5-UpdaterStarted-", StringComparison.Ordinal)) return;
        try { using (var ev = System.Threading.EventWaitHandle.OpenExisting(name)) ev.Set(); } catch { }
    }

    static string Arg(string[] args, string name)
    {
        for (int i = 0; i < args.Length - 1; i++) if (string.Equals(args[i], name, StringComparison.OrdinalIgnoreCase)) return args[i + 1];
        return null;
    }

    // 5.28.4 (GitHub #16): after an update made by the no-prompt admin-only copy, that copy starts again (already
    // refreshed from the same checked package), never the user's folder with administrator rights.
    static string RestartRoot(string[] args, string target)
    {
        try
        {
            string r = Arg(args, "--restart-root");
            if (string.IsNullOrEmpty(r)) return target;
            r = Path.GetFullPath(r.Trim('"')).TrimEnd('\\');
            string pf = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles).TrimEnd('\\') + @"\BMJ Software\YUMRAM NoPrompt\";
            string ir = Path.Combine(r, "install-root.txt");
            if (r.StartsWith(pf, StringComparison.OrdinalIgnoreCase) && File.Exists(Path.Combine(r, "start.cmd")) && File.Exists(ir)
                && string.Equals(File.ReadAllText(ir).Trim().TrimEnd('\\'), Path.GetFullPath(target.Trim('"')).TrimEnd('\\'), StringComparison.OrdinalIgnoreCase))
                return r;
        }
        catch { }
        return target;
    }

    // 5.27.2: "Scan with YUMRAM" in the right-click menu: YUMRAM.exe --scan <file, folder or drive>. The path is handed
    // to the YUMRAM that is running (a request file + its "show window" signal) or YUMRAM is started and finds it.
    // 5.27.8: "Shred with YUMRAM" uses the same hand-over with shred-request.txt; YUMRAM always asks before shredding.
    static int ScanRequest(string[] args, string exeDir, string requestFile)
    {
        var lines = new System.Collections.Generic.List<string>();
        for (int i = 1; i < args.Length; i++)
        {
            string p = (args[i] ?? "").Trim().Trim('"');
            if (p.Length == 2 && p[1] == ':') p += "\\";
            if (p.Length > 0 && (File.Exists(p) || Directory.Exists(p))) lines.Add(Path.GetFullPath(p));
        }
        if (lines.Count == 0) return 1;
        File.AppendAllLines(Path.Combine(exeDir, requestFile), lines, new System.Text.UTF8Encoding(false));
        try
        {
            using (var ev = System.Threading.EventWaitHandle.OpenExisting(@"Local\YUMRAM-V5-ShowWindow")) ev.Set();
            return 0;
        }
        catch (System.Threading.WaitHandleCannotBeOpenedException) { }
        catch (UnauthorizedAccessException) { }
        return StartYumram(exeDir);
    }

    // 5.28.4 (GitHub #12): the "<game> (prepared by YUMRAM)" desktop shortcut: YUMRAM.exe --play "<name>". The name goes
    // to the running YUMRAM through play-request.txt (its window timer reads it, without showing the window); if YUMRAM
    // is not running it is started and finds the request. YUMRAM prepares memory, then starts the game.
    static int PlayRequest(string[] args, string exeDir)
    {
        string name = args.Length > 1 ? (args[1] ?? "").Trim().Trim('"') : "";
        if (name.Length == 0 || name.Length > 60 || name.IndexOfAny(new[] { '\r', '\n' }) >= 0) return 1;
        try { File.WriteAllText(Path.Combine(exeDir, "play-request.txt"), name + Environment.NewLine, new System.Text.UTF8Encoding(false)); } catch { return 1; }
        bool running = false;
        try { using (System.Threading.Mutex.OpenExisting(@"Local\YUMRAM-V5-SingleInstance")) running = true; }
        catch (System.Threading.WaitHandleCannotBeOpenedException) { }
        catch (UnauthorizedAccessException) { running = true; }
        return running ? 0 : StartYumram(exeDir);
    }

    // 5.29.3 (Q-088): the last update or installation stopped half-way (power cut, PC switched off). null = YUMRAM can start,
    // otherwise what to tell the user. The version that worked before is put back from .previous; settings are not touched.
    internal static string FinishInterruptedUpdate(string root)
    {
        string mark = Path.Combine(root, YumZip.ProgramCopy.MarkName);
        if (!File.Exists(mark) || IsDevCopy(root)) return null;
        FileStream hold = null;
        var sw = Stopwatch.StartNew();
        while (hold == null)
        {
            try { hold = new FileStream(mark, FileMode.Open, FileAccess.ReadWrite, FileShare.None); }
            catch (FileNotFoundException) { return null; }   // that update has just finished
            catch (IOException) { if (sw.ElapsedMilliseconds > InterruptedWaitMs) return "YUMRAM is being updated right now. Please start it again in a minute."; System.Threading.Thread.Sleep(300); }
        }
        try
        {
            string previous = Path.Combine(root, ".previous");
            if (!File.Exists(Path.Combine(previous, @"App\YUMRAM.ps1"))) { hold.Dispose(); return "The last installation of YUMRAM was interrupted, so program files may be missing.\n\nPlease run YUMRAM-Setup again. Your settings are kept."; }
            CopyProgramFiles(previous, root, false, true, YumZip.ProgramList.Read(root, previous));
            string v = ReadVersion(root);
            YumZip.ProgramCopy.End(hold);
            Log(root, "Updater: the last update was interrupted; the previous version" + (v.Length > 0 ? " (" + v + ")" : "") + " was put back.");
            // Shown once by YUMRAM's window (Core\Config.ps1 reads this file).
            try { string n = Path.Combine(root, "config-reset-notice.txt"); if (!File.Exists(n)) File.WriteAllText(n, "The last update was interrupted, so YUMRAM went back to version " + v + ". Your settings are unchanged. You can install the update again.", new System.Text.UTF8Encoding(false)); } catch { }
            return null;
        }
        catch (Exception ex)
        {
            hold.Dispose();
            return "The last update of YUMRAM was interrupted, and the version before it could not be put back:\n" + ex.Message + "\n\nPlease run YUMRAM-Setup again. Your settings are kept.";
        }
    }
    internal static int InterruptedWaitMs = 90000;

    static int StartYumram(string root)
    {
        string script = Path.Combine(root, @"App\YUMRAM.ps1");
        string ps = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), @"WindowsPowerShell\v1.0\powershell.exe");
        string stop = FinishInterruptedUpdate(root);
        if (stop != null) { Log(root, "Launcher: " + stop); MessageBox.Show(stop, "YUMRAM", MessageBoxButtons.OK, MessageBoxIcon.Warning); return 1; }
        if (!File.Exists(script)) throw new FileNotFoundException("App\\YUMRAM.ps1 is missing next to YUMRAM.exe.", script);
        if (!File.Exists(ps)) throw new FileNotFoundException("Windows PowerShell 5.1 was not found.", ps);
        // 5.29.3: no "-WindowStyle Hidden" - CreateNoWindow below already means there is no console window to hide.
        var psi = new ProcessStartInfo(ps, "-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"" + script + "\"");
        // 5.28.4 (GitHub #16): the no-prompt admin-only copy starts through its own start.cmd (clears loader variables).
        string startCmd = Path.Combine(root, "start.cmd");
        if (File.Exists(startCmd) && File.Exists(Path.Combine(root, "install-root.txt")))
            psi = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "cmd.exe"), "/d /c \"\"" + startCmd + "\"\"");
        psi.UseShellExecute = false;
        psi.CreateNoWindow = true;
        psi.WorkingDirectory = root;
        Process.Start(psi);
        return 0;
    }

    static int ApplyUpdate(string[] args, string exeDir)
    {
        string staging = Arg(args, "--apply-update");
        string target = Arg(args, "--target");
        string waitPid = Arg(args, "--wait-pid");
        bool restart = Array.IndexOf(args, "--no-restart") < 0;
        if (string.IsNullOrEmpty(staging) || string.IsNullOrEmpty(target)) throw new ArgumentException("--apply-update needs <staging> and --target <folder>.");
        staging = Path.GetFullPath(staging).TrimEnd('\\');
        target = Path.GetFullPath(target).TrimEnd('\\');
        if (!File.Exists(Path.Combine(staging, @"App\YUMRAM.ps1"))) throw new InvalidOperationException("The update package is incomplete (App\\YUMRAM.ps1 missing).");
        if (!File.Exists(Path.Combine(target, @"App\YUMRAM.ps1"))) throw new InvalidOperationException("The target folder is not a YUMRAM folder: " + target);
        if (IsDevCopy(target)) throw new InvalidOperationException("The target folder is a development copy (git folder); nothing was changed.");   // 5.28.5

        int pid;
        int waitSeconds = 30; int ws; if (int.TryParse(Arg(args, "--wait-seconds"), out ws) && ws > 0) waitSeconds = ws;
        if (int.TryParse(waitPid, out pid) && pid > 0)
        {
            // 5.15.7 (real-PC test): YUMRAM's window closed but its process stayed alive >60 s (background helper
            // threads), the updater gave up, and the user was left with no YUMRAM at all. Now: wait, then end the old
            // process if it is still there; and never fail just because the old process cannot be inspected.
            if (!WaitForProcessExit(pid, waitSeconds * 1000))
            {
                Log(target, "Updater: the old YUMRAM (PID " + pid + ") was still running after " + waitSeconds + " s; ending it.");
                try { var lingering = Process.GetProcessById(pid); if (string.Equals(lingering.ProcessName, "powershell", StringComparison.OrdinalIgnoreCase)) { lingering.Kill(); lingering.WaitForExit(10000); } } catch (Exception ex) { Log(target, "Updater: could not end it (" + ex.Message + "); continuing."); }
            }
        }
        Log(target, "Updater: applying update from " + staging);

        // 5.28.4 (GitHub #17): neither the staged update nor the install folder may be (or sit behind) a link / junction,
        // and the staged files must be a complete package before anything in the install is touched.
        if (YumZip.SafeZip.HasReparsePoint(staging, Path.GetPathRoot(staging))) throw new InvalidOperationException("The update folder is behind a link; nothing was changed.");
        if (YumZip.SafeZip.HasReparsePoint(target, Path.GetPathRoot(target))) throw new InvalidOperationException("The YUMRAM folder is a link; nothing was changed.");
        // 5.29.3 (D-048, D-065): ended from here on, the old YUMRAM says at its next start that the update didn't finish.
        // Not earlier: a YUMRAM that is still open deletes this file (App\YUMRAM.ps1).
        YumZip.ProgramCopy.LeaveNote(target);
        foreach (string need in new[] { "VERSION", "YUMRAM.exe", @"App\YUMRAM.ps1" }) if (!File.Exists(Path.Combine(staging, need))) throw new InvalidOperationException("The update package is incomplete (" + need + " missing); nothing was changed.");
        foreach (string d in Directory.GetDirectories(staging, "*", SearchOption.AllDirectories)) if ((File.GetAttributes(d) & FileAttributes.ReparsePoint) != 0) throw new InvalidOperationException("The update package contains a link (" + d + "); nothing was changed.");
        // 5.28.4 (GitHub #9): every staged file must still be the one the updater checked against the signed download -
        // no file changed, missing or added since (the list's own SHA-256 comes on the command line).
        Dictionary<string, string> checkedFiles = null;
        string fileList = Arg(args, "--files");
        if (!string.IsNullOrEmpty(fileList))
        {
            checkedFiles = ReadFileList(fileList, Arg(args, "--files-sha256"));
            VerifyFiles(staging, checkedFiles, true, "Before installing");
            Log(target, "Updater: " + checkedFiles.Count + " staged files match the checked download.");
        }

        // 1) Back up the current program files (not user data) to .previous. 5.28.4 (#17): built as .previous-new and
        // checked first - the last good backup is only replaced once the new one is complete.
        // 5.29.3 (Q-088): after an interrupted update the files here are a mix; the good backup from before it is kept.
        string previous = Path.Combine(target, ".previous"), fresh = Path.Combine(target, ".previous-new");
        var ours = YumZip.ProgramList.Read(staging, target);   // 5.29.3: other people's files in these folders are never backed up or put back
        if (Directory.Exists(fresh)) Directory.Delete(fresh, true);
        if (!(File.Exists(Path.Combine(target, YumZip.ProgramCopy.MarkName)) && File.Exists(Path.Combine(previous, @"App\YUMRAM.ps1"))))
        {
            Directory.CreateDirectory(fresh);
            CopyProgramFiles(target, fresh, true, false, ours);
            if (!File.Exists(Path.Combine(fresh, @"App\YUMRAM.ps1"))) throw new InvalidOperationException("The backup of the current version is incomplete; nothing was changed.");
            if (Directory.Exists(previous)) Directory.Delete(previous, true);
            Directory.Move(fresh, previous);
        }

        // 2) Copy the update in. The running YUMRAM.exe cannot be overwritten, but it can be renamed.
        FileStream mark = YumZip.ProgramCopy.Begin(target);
        try
        {
            CopyProgramFiles(staging, target, false, false, null);
            if (checkedFiles != null) VerifyFiles(target, checkedFiles, false, "After installing");   // 5.28.4 (#9): what landed is what was checked
        }
        catch (Exception ex)
        {
            Log(target, "Updater: copy failed, restoring the previous version: " + ex.Message);
            try { CopyProgramFiles(previous, target, false, true, ours); } catch { mark.Dispose(); throw; }   // the mark stays: the next start tries again
            YumZip.ProgramCopy.End(mark);
            YumZip.ProgramCopy.LeaveNote(target);   // the version from before is back, and it says so when it opens
            throw;
        }
        YumZip.ProgramCopy.End(mark);
        Log(target, "Updater: update applied. Previous version kept in .previous (YUMRAM.exe --rollback).");
        // 5.28.6 (GitHub #39): an install that worked is not a failed attempt, and a version installed on purpose ends
        // "went back from this version".
        foreach (string note in new[] { "update-attempts.json", RollbackNote }) { try { string p = Path.Combine(target, note); if (File.Exists(p)) File.Delete(p); } catch { } }
        SetAppsVersion(target, false);
        if (restart) StartYumram(RestartRoot(args, target));
        return 0;
    }

    // 5.12: keep Settings > Apps showing the right version after an in-app update (5.28.6: and after going back).
    // 5.28.9: the entry's version could stay stale after an update - when the write failed, an empty catch hid why.
    // Now what happened is logged (with the process's rights), and the launcher's
    // normal start and YUMRAM's own start (Core\Updates.ps1 Sync-YumAppsEntryVersion) keep the version in step too.
    // Returns "set", "same", "no entry", "other folder" or "failed". quietIfOther: a portable copy next to an installed
    // one is normal at start, so that is not logged there.
    internal static string SetAppsVersion(string target, bool quietIfOther)
    {
        string result, note;
        try
        {
            using (var k = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Uninstall\YUMRAM", true))
            {
                if (k == null) return "no entry";
                string loc = ((k.GetValue("InstallLocation", "") as string) ?? "").TrimEnd('\\');
                if (!string.Equals(FullPathKey(loc), FullPathKey(target), StringComparison.OrdinalIgnoreCase))
                {
                    if (quietIfOther) return "other folder";
                    result = "other folder"; note = "it points at \"" + loc + "\", not at \"" + target.TrimEnd('\\') + "\"; left as it is";
                }
                else
                {
                    string v = File.ReadAllText(Path.Combine(target, "VERSION")).Trim();
                    string old = (k.GetValue("DisplayVersion", "") as string) ?? "";
                    if (string.Equals(old, v, StringComparison.Ordinal)) return "same";
                    k.SetValue("DisplayVersion", v);
                    result = "set"; note = "version " + (old.Length > 0 ? old : "(none)") + " -> " + v;
                }
            }
        }
        catch (Exception ex) { result = "failed"; note = "could not set the version (" + ex.GetType().Name + ": " + ex.Message + ")"; }
        Log(target, "Apps entry: " + note + " [" + ProcessRights() + "].");
        return result;
    }

    // The same folder written two ways is the same folder: a short (8.3) name such as C:\Users\RUNNER~1 and its long form
    // (GetFullPath expands short names on .NET Framework), "." parts and a trailing backslash.
    internal static string FullPathKey(string p)
    {
        if (string.IsNullOrEmpty(p)) return "";
        string f;
        try { f = Path.GetFullPath(p); } catch (Exception) { return p.TrimEnd('\\'); }
        // Also when this .NET leaves a short name as it is: the long form Windows has for a folder that exists.
        try { var sb = new System.Text.StringBuilder(1024); uint n = GetLongPathNameW(f, sb, (uint)sb.Capacity); if (n > 0 && n < sb.Capacity) f = sb.ToString(); } catch (Exception) { }
        return f.TrimEnd('\\');
    }
    [System.Runtime.InteropServices.DllImport("kernel32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
    static extern uint GetLongPathNameW(string shortPath, System.Text.StringBuilder longPath, uint size);

    static string ProcessRights()
    {
        string admin = "?";
        try { admin = new System.Security.Principal.WindowsPrincipal(System.Security.Principal.WindowsIdentity.GetCurrent()).IsInRole(System.Security.Principal.WindowsBuiltInRole.Administrator) ? "administrator" : "not administrator"; } catch { }
        return admin + ", " + (Environment.Is64BitProcess ? "64-bit" : "32-bit");
    }

    static string ReadVersion(string dir)
    {
        try
        {
            // 5.29.0: a test build keeps its -rN (5.28.9-r11), so going back from it never holds back the release 5.28.9.
            string v = File.ReadAllText(Path.Combine(dir, "VERSION")).Trim();
            var m = System.Text.RegularExpressions.Regex.Match(v, @"^\d+(\.\d+){1,3}(-r\d{1,4}(?![0-9A-Za-z]))?");
            Version n; int pre; return m.Success && TryVersionKey(m.Value, out n, out pre) ? m.Value : "";
        }
        catch { return ""; }
    }

    // 5.28.6 (GitHub #39): the version gone back from. Going back twice keeps the newest one noted (the second rollback
    // goes from the old version to itself), so the automatic update still leaves that version alone.
    // 5.29.0 (CEO): "5.28.9" or a test build "5.28.9-r11", which ranks below 5.28.9 (pre = int.MaxValue for a release).
    // Core\Updates.ps1 Compare-YumVersion ranks them the same way.
    internal static bool TryVersionKey(string text, out Version number, out int pre)
    {
        number = null; pre = int.MaxValue;
        var m = System.Text.RegularExpressions.Regex.Match(text ?? "", @"^(\d+(?:\.\d+){1,3})(?:-r(\d{1,4}))?$");
        if (!m.Success || !Version.TryParse(m.Groups[1].Value, out number)) return false;
        if (m.Groups[2].Success) pre = int.Parse(m.Groups[2].Value);
        return true;
    }

    static void WriteRollbackNote(string root, string from, string to)
    {
        Version f, old; int fp, op;
        if (!TryVersionKey(from, out f, out fp)) return;
        string path = Path.Combine(root, RollbackNote);
        try
        {
            if (File.Exists(path))
            {
                var m = System.Text.RegularExpressions.Regex.Match(File.ReadAllText(path), "\"From\"\\s*:\\s*\"([0-9.]+(?:-r[0-9]{1,4})?)\"");
                if (m.Success && TryVersionKey(m.Groups[1].Value, out old, out op) && (old > f || (old == f && op > fp))) { from = m.Groups[1].Value; }
            }
        }
        catch { }
        File.WriteAllText(path, "{\r\n  \"From\": \"" + from + "\",\r\n  \"To\": \"" + to + "\",\r\n  \"At\": \"" + DateTime.Now.ToString("o") + "\"\r\n}\r\n", new System.Text.UTF8Encoding(false));
    }

    // --- 5.28.6 (GitHub #39): closing a running YUMRAM before uninstalling or going back ---------------------------------
    // The administrator YUMRAM's command line is hidden from WMI for a normal program, and a YUMRAM hidden in the tray has
    // no main window - so the uninstaller found nothing, and YUMRAM kept running from a half-deleted folder. Now every
    // Windows PowerShell is asked for its command line with the query a normal program may make of an administrator
    // process of the same user; YUMRAM is the one running this folder's App\YUMRAM.ps1 (or the no-prompt admin-only copy
    // that names this folder). It is first asked to close normally (QuitSignal: it saves and puts back what it changed),
    // then ended; an administrator YUMRAM that a normal program may not end is ended after one Windows prompt.
    [System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError = true)]
    static extern IntPtr OpenProcess(int access, bool inherit, int pid);
    [System.Runtime.InteropServices.DllImport("kernel32.dll")]
    static extern bool CloseHandle(IntPtr handle);
    [System.Runtime.InteropServices.DllImport("ntdll.dll")]
    static extern int NtQueryInformationProcess(IntPtr process, int infoClass, IntPtr info, int length, out int returned);

    static string CommandLineOf(int pid)
    {
        IntPtr h = OpenProcess(0x1000, false, pid);   // PROCESS_QUERY_LIMITED_INFORMATION
        if (h == IntPtr.Zero) return null;
        try
        {
            int len;
            NtQueryInformationProcess(h, 60, IntPtr.Zero, 0, out len);   // 60 = ProcessCommandLineInformation (Windows 8.1+)
            if (len <= 0 || len > 1 << 20) return null;
            IntPtr buf = System.Runtime.InteropServices.Marshal.AllocHGlobal(len);
            try
            {
                if (NtQueryInformationProcess(h, 60, buf, len, out len) != 0) return null;
                int chars = (ushort)System.Runtime.InteropServices.Marshal.ReadInt16(buf) / 2;
                IntPtr text = System.Runtime.InteropServices.Marshal.ReadIntPtr(buf, IntPtr.Size);   // UNICODE_STRING.Buffer
                return text == IntPtr.Zero ? null : System.Runtime.InteropServices.Marshal.PtrToStringUni(text, chars);
            }
            finally { System.Runtime.InteropServices.Marshal.FreeHGlobal(buf); }
        }
        catch { return null; }
        finally { CloseHandle(h); }
    }

    static string WmiCommandLine(int pid)
    {
        try
        {
            using (var s = new System.Management.ManagementObjectSearcher("SELECT CommandLine FROM Win32_Process WHERE ProcessId=" + pid))
                foreach (System.Management.ManagementObject o in s.Get()) return o["CommandLine"] as string;
        }
        catch { }
        return null;
    }

    // True when the command line starts the App\YUMRAM.ps1 of this YUMRAM folder, or of the no-prompt admin-only copy
    // whose install-root.txt names this folder.
    internal static bool RunsYumram(string commandLine, string rootFull)
    {
        if (string.IsNullOrEmpty(commandLine)) return false;
        const string tail = @"\App\YUMRAM.ps1";
        int at = 0;
        while ((at = commandLine.IndexOf(tail, at, StringComparison.OrdinalIgnoreCase)) > 0)
        {
            int end = at + tail.Length;
            if (end == commandLine.Length || commandLine[end] == '"' || commandLine[end] == ' ')
            {
                // Every place the folder could start (a drive letter or \\server), back to the opening quote.
                for (int i = at - 1; i >= 0 && commandLine[i] != '"'; i--)
                {
                    bool drive = i + 2 < at && char.IsLetter(commandLine[i]) && commandLine[i + 1] == ':' && commandLine[i + 2] == '\\';
                    bool unc = i + 1 < at && commandLine[i] == '\\' && commandLine[i + 1] == '\\' && (i == 0 || commandLine[i - 1] != '\\');
                    if ((drive || unc) && IsThisYumram(commandLine.Substring(i, at - i), rootFull)) return true;
                }
            }
            at = end;
        }
        return false;
    }

    static bool IsThisYumram(string scriptRoot, string rootFull)
    {
        try
        {
            scriptRoot = Path.GetFullPath(scriptRoot).TrimEnd('\\');
            if (string.Equals(FullPathKey(scriptRoot), FullPathKey(rootFull), StringComparison.OrdinalIgnoreCase)) return true;   // 5.28.9 (QA): short or long form, the same folder
            string ir = Path.Combine(scriptRoot, "install-root.txt");
            return File.Exists(ir) && string.Equals(FullPathKey(File.ReadAllText(ir).Trim()), FullPathKey(rootFull), StringComparison.OrdinalIgnoreCase);
        }
        catch { return false; }
    }

    static List<int> FindRunningYumram(string rootFull)
    {
        var found = new List<int>();
        foreach (var p in Process.GetProcessesByName("powershell"))
        {
            try
            {
                if (p.Id == Process.GetCurrentProcess().Id) continue;
                string cl = CommandLineOf(p.Id) ?? WmiCommandLine(p.Id);
                if (RunsYumram(cl, rootFull)) found.Add(p.Id);
            }
            catch { }
            finally { p.Dispose(); }
        }
        return found;
    }

    static List<int> StillRunning(List<int> pids)
    {
        var alive = new List<int>();
        foreach (int pid in pids) { try { using (var p = Process.GetProcessById(pid)) { if (!p.HasExited) alive.Add(pid); } } catch (ArgumentException) { } catch { alive.Add(pid); } }
        return alive;
    }

    static List<int> WaitGone(List<int> pids, int timeoutMs)
    {
        var sw = Stopwatch.StartNew();
        var alive = StillRunning(pids);
        while (alive.Count > 0 && sw.ElapsedMilliseconds < timeoutMs) { System.Threading.Thread.Sleep(300); alive = StillRunning(alive); }
        return alive;
    }

    // True when no YUMRAM of this folder is running any more. mayAsk: Windows may ask once to end an administrator YUMRAM.
    internal static bool CloseRunningYumram(string rootFull, bool mayAsk) { return CloseRunningYumram(rootFull, mayAsk, true, 20000); }
    static bool CloseRunningYumram(string rootFull, bool mayAsk, bool mayEnd, int waitMs)
    {
        var pids = FindRunningYumram(rootFull);
        if (pids.Count == 0) return true;
        Log(rootFull, "Closing the running YUMRAM (process " + string.Join(", ", pids) + ").");
        bool asked = false;
        try { using (var ev = System.Threading.EventWaitHandle.OpenExisting(QuitSignal, System.Security.AccessControl.EventWaitHandleRights.Modify)) asked = ev.Set(); }
        catch { }
        var alive = mayEnd ? WaitGone(pids, waitMs) : WaitGoneForSetup(rootFull, pids, waitMs, asked);
        if (mayEnd) foreach (int pid in alive) { try { using (var p = Process.GetProcessById(pid)) { p.Kill(); p.WaitForExit(5000); } } catch { } }
        alive = StillRunning(alive);
        if (alive.Count > 0 && mayAsk)
        {
            var a = new System.Text.StringBuilder("/F /T");
            foreach (int pid in alive) a.Append(" /PID ").Append(pid);
            try
            {
                var k = Process.Start(new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "taskkill.exe"), a.ToString()) { Verb = "runas", UseShellExecute = true, WindowStyle = ProcessWindowStyle.Hidden });
                if (k != null) k.WaitForExit(30000);
            }
            catch { }
            alive = WaitGone(alive, 10000);
        }
        if (alive.Count > 0) Log(rootFull, "YUMRAM is still running (process " + string.Join(", ", alive) + ").");
        return alive.Count == 0;
    }

    // 5.29.3 (Q-131, D-048): a YUMRAM up to 5.29.2 reads the request with its window clock, and that clock can stand still while a
    // help text is open under the mouse pointer. A window that appears there closes the help text, and the clock runs again. So after
    // 10 seconds setup says there, for a few seconds, what is going on (twice at most). When YUMRAM stays open all the same, the
    // request is taken back: otherwise it would close later, when the pointer moves, with nothing to open it again.
    // It says that it gave up only after it has seen, a few seconds later, that YUMRAM really is still open. If it closed in that
    // moment, the update goes on.
    internal static int SetupWaitMs = 45000, NoteAfterMs = 10000, LookAgainMs = 4000, HeardWaitMs = 25000;
    static bool nothingAsked;   // YUMRAM never got the request, or it was taken back
    static List<int> WaitGoneForSetup(string rootFull, List<int> pids, int waitMs, bool asked)
    {
        var sw = Stopwatch.StartNew();
        var alive = WaitGone(pids, Math.Min(NoteAfterMs, waitMs));
        // A YUMRAM before 5.28.6 can't be asked at all: no note then (it would say that YUMRAM is closing), and no longer wait.
        for (int i = 0; asked && alive.Count > 0 && i < 2 && sw.ElapsedMilliseconds < waitMs; i++)
        {
            if (PointerIsOn(alive))
            {
                Log(rootFull, "It is still open after " + sw.ElapsedMilliseconds / 1000 + " seconds; a small note is shown at the mouse pointer.");
                try { ClosingNote.ShowFor(4000); } catch { }
            }
            alive = WaitGone(alive, (int)Math.Max(0, Math.Min(i == 0 ? 12000 : waitMs, waitMs - sw.ElapsedMilliseconds)));
        }
        if (alive.Count == 0) return alive;
        nothingAsked = !asked || TakeBackQuit();
        if (!nothingAsked) return WaitGone(alive, HeardWaitMs);   // it has heard the request and is closing
        Log(rootFull, asked ? "YUMRAM did not answer. The request to close was taken back." : "YUMRAM could not be asked to close.");
        alive = WaitGone(alive, LookAgainMs);
        Log(rootFull, alive.Count == 0 ? "It has closed in the meantime, so the update goes on." : "It stays open, and nothing was changed.");
        return alive;
    }

    // True when the request was still waiting: nobody has heard it, and now nobody will.
    internal static bool TakeBackQuit()
    {
        try { using (var ev = System.Threading.EventWaitHandle.OpenExisting(QuitSignal, System.Security.AccessControl.EventWaitHandleRights.Modify | System.Security.AccessControl.EventWaitHandleRights.Synchronize)) return ev.WaitOne(0); }
        catch { return false; }
    }

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern IntPtr WindowFromPoint(System.Drawing.Point point);
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern uint GetWindowThreadProcessId(IntPtr window, out int pid);

    // The note appears only on YUMRAM's own window, never over another program (a game, or something being typed in).
    static bool PointerIsOn(List<int> pids)
    {
        try
        {
            IntPtr w = WindowFromPoint(Cursor.Position); int pid;
            return w != IntPtr.Zero && GetWindowThreadProcessId(w, out pid) != 0 && pids.Contains(pid);
        }
        catch { return false; }   // no desktop
    }

    // It never becomes the active window, so the keyboard stays where it is; it moves and clicks nothing and goes away by itself.
    internal sealed class ClosingNote : Form
    {
        internal const string Words = "YUMRAM is closing for the update";
        internal ClosingNote()
        {
            FormBorderStyle = FormBorderStyle.None; ShowInTaskbar = false; StartPosition = FormStartPosition.Manual; AutoScaleMode = AutoScaleMode.None;
            Text = Words; Font = new System.Drawing.Font("Segoe UI", 10.5f); BackColor = System.Drawing.Color.FromArgb(28, 20, 38); ForeColor = System.Drawing.Color.White;
            var size = TextRenderer.MeasureText(Words, Font);
            Controls.Add(new Label { Text = Words, Dock = DockStyle.Fill, TextAlign = System.Drawing.ContentAlignment.MiddleCenter });
            var at = Cursor.Position; var screen = Screen.FromPoint(at).Bounds;
            int w = size.Width + size.Height * 2, h = size.Height * 3;
            // The pointer is always on it, also at the edge of the screen.
            Bounds = new System.Drawing.Rectangle(Math.Max(screen.Left, Math.Min(at.X - h / 2, screen.Right - w)), Math.Max(screen.Top, Math.Min(at.Y - h / 2, screen.Bottom - h)), w, h);
        }
        protected override bool ShowWithoutActivation { get { return true; } }
        protected override CreateParams CreateParams { get { var p = base.CreateParams; p.ExStyle |= 0x08000000 | 0x80 | 0x8; return p; } }   // no activation, not in Alt+Tab, on top
        internal static void ShowFor(int ms)
        {
            using (var note = new ClosingNote())
            {
                note.Show();
                var sw = Stopwatch.StartNew();
                while (sw.ElapsedMilliseconds < ms) { Application.DoEvents(); System.Threading.Thread.Sleep(20); }
                note.Close();
            }
        }
    }

    // 5.29.3 (Q-085): YUMRAM-Setup.exe asks this before it replaces files. YUMRAM is only asked to close (it saves first), never
    // ended. 0 = it was open and has closed, 6 = no YUMRAM of this folder is open, 4 = it is still open and never got the request, or
    // it was taken back, 7 = it is still open, and it may have heard the request.
    static int CloseForSetup(string target)
    {
        try
        {
            string rootFull = Path.GetFullPath(target.Trim('"')).TrimEnd('\\');
            if (FindRunningYumram(rootFull).Count == 0) return 6;
            return CloseRunningYumram(rootFull, false, false, SetupWaitMs) ? 0 : nothingAsked ? 4 : 7;
        }
        catch { return 7; }
    }

    // True when the process is gone (or cannot be found). Works even when the process may not be opened (e.g. an
    // administrator YUMRAM watched by a normal updater): then it polls the process list instead.
    static bool WaitForProcessExit(int pid, int timeoutMs)
    {
        var sw = Stopwatch.StartNew();
        try { var p = Process.GetProcessById(pid); try { return p.WaitForExit(timeoutMs); } catch (System.ComponentModel.Win32Exception) { } catch (InvalidOperationException) { return true; } }
        catch (ArgumentException) { return true; }
        while (sw.ElapsedMilliseconds < timeoutMs)
        {
            bool alive = false; try { Process.GetProcessById(pid); alive = true; } catch (ArgumentException) { }
            if (!alive) return true;
            System.Threading.Thread.Sleep(500);
        }
        return false;
    }

    // 5.28.5: a development copy (a git folder, or a git worktree where .git is a file) is never overwritten or removed
    // by the launcher - an auto-update once overwrote work in the repo YUMRAM runs from.
    internal static bool IsDevCopy(string dir)
    {
        try { string g = Path.Combine(dir.Trim('"').TrimEnd('\\'), ".git"); return Directory.Exists(g) || File.Exists(g); }
        catch { return false; }
    }

    static int Rollback(string root, bool restart)
    {
        if (IsDevCopy(root))
        {
            Log(root, "Rollback refused: this is a development copy (git folder).");
            if (restart) MessageBox.Show("This is a development copy of YUMRAM (a git folder). Nothing was changed - use git to go back.", "YUMRAM", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return 3;
        }
        string previous = Path.Combine(root, ".previous");
        if (!File.Exists(Path.Combine(previous, @"App\YUMRAM.ps1")))
        {
            if (restart) MessageBox.Show("There is no previous version to go back to.", "YUMRAM", MessageBoxButtons.OK, MessageBoxIcon.Information);   // 5.28.6: none with --no-restart
            return 2;
        }
        // 5.28.6 (GitHub #39): the running YUMRAM is found and closed also when it runs as administrator or hidden in the
        // tray (it used to look for a visible window titled YUMRAM only); nothing is changed while it still runs.
        string rootFull = Path.GetFullPath(root).TrimEnd('\\');
        if (!CloseRunningYumram(rootFull, true))
        {
            if (restart) MessageBox.Show("YUMRAM is still running, so nothing was changed.\n\nClose YUMRAM (right-click its icon near the clock > Exit) and try again.", "YUMRAM", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return 4;
        }
        string from = ReadVersion(rootFull), to = ReadVersion(previous);
        FileStream mark = YumZip.ProgramCopy.Begin(root);   // 5.29.3 (Q-088): stopped half-way, the next start finishes it
        try { CopyProgramFiles(previous, root, false, true, YumZip.ProgramList.Read(root, previous)); } catch { mark.Dispose(); throw; }
        YumZip.ProgramCopy.End(mark);
        // 5.28.6 (GitHub #39): remember the version gone back from - the automatic update installed it again at its next
        // check - and start the attempt count afresh (the install that worked had been counted as a failed one).
        try { WriteRollbackNote(rootFull, from, to); } catch (Exception ex) { Log(root, "Updater: could not note the version gone back from (" + ex.Message + ")."); }
        try { string att = Path.Combine(rootFull, "update-attempts.json"); if (File.Exists(att)) File.Delete(att); } catch { }
        SetAppsVersion(rootFull, false);
        Log(root, "Updater: rolled back to the previous version" + (to.Length > 0 ? " (" + (from.Length > 0 ? from + " -> " : "") + to + ")" : "") + ".");
        if (restart) StartYumram(root);
        return 0;
    }

    // 5.28.4 (GitHub #9): "SHA256 relative\path" per line, written by the updater from the verified download. The file is
    // read once; its bytes must have the SHA-256 given on the command line before anything in it is used.
    static Dictionary<string, string> ReadFileList(string path, string expectSha256)
    {
        if (string.IsNullOrEmpty(expectSha256) || expectSha256.Length != 64) throw new InvalidOperationException("The list of checked update files has no fingerprint; nothing was changed.");
        byte[] bytes = File.ReadAllBytes(path);
        if (!string.Equals(Sha256Hex(bytes), expectSha256, StringComparison.OrdinalIgnoreCase)) throw new InvalidOperationException("The list of checked update files was changed; nothing was changed.");
        var map = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (string raw in System.Text.Encoding.UTF8.GetString(bytes).Split('\n'))
        {
            string l = raw.TrimEnd('\r'); if (l.Length == 0) continue;
            if (l.Length < 66 || l[64] != ' ') throw new InvalidOperationException("The list of checked update files is damaged; nothing was changed.");
            string rel = l.Substring(65);
            if (rel.StartsWith("\\") || rel.Contains("..") || rel.Contains(":")) throw new InvalidOperationException("The list of checked update files is damaged; nothing was changed.");
            map[rel] = l.Substring(0, 64);
        }
        if (map.Count == 0) throw new InvalidOperationException("The list of checked update files is empty; nothing was changed.");
        return map;
    }

    static string Sha256Hex(byte[] b)
    {
        using (var s = System.Security.Cryptography.SHA256.Create()) return BitConverter.ToString(s.ComputeHash(b)).Replace("-", "");
    }

    static string FileSha256(string path)
    {
        using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read))
        using (var s = System.Security.Cryptography.SHA256.Create()) return BitConverter.ToString(s.ComputeHash(fs)).Replace("-", "");
    }

    // exact: no other file may be there (the staged package). Otherwise only the files the copy puts in place are checked.
    static void VerifyFiles(string root, Dictionary<string, string> map, bool exact, string when)
    {
        foreach (var kv in map)
        {
            if (!exact && !IsCopied(kv.Key)) continue;
            string f = Path.Combine(root, kv.Key);
            if (!File.Exists(f)) throw new InvalidOperationException(when + ": " + kv.Key + " is missing; nothing was changed.");
            if (!string.Equals(FileSha256(f), kv.Value, StringComparison.OrdinalIgnoreCase)) throw new InvalidOperationException(when + ": " + kv.Key + " is not the file that was checked; nothing was changed.");
        }
        if (exact)
            foreach (string f in Directory.GetFiles(root, "*", SearchOption.AllDirectories))
                if (!map.ContainsKey(f.Substring(root.Length).TrimStart('\\'))) throw new InvalidOperationException(when + ": " + f.Substring(root.Length).TrimStart('\\') + " was added after the update was checked; nothing was changed.");
    }

    static bool IsCopied(string rel) { return IsProgramFile(rel); }

    // 5.28.6 (GitHub #39): a file in one of the program folders, or a program file at the top (no extension, .md, .exe).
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

    // The program files of a folder: the top-level files and the program folders (user data folders are not even walked).
    static List<string> ProgramFilesIn(string root)
    {
        var list = new List<string>(Directory.GetFiles(root, "*", SearchOption.TopDirectoryOnly));
        foreach (string d in ProgramDirs) { string p = Path.Combine(root, d); if (Directory.Exists(p)) list.AddRange(Directory.GetFiles(p, "*", SearchOption.AllDirectories)); }
        return list;
    }

    // only (5.29.3): the names to copy, YUMRAM's own list; null = every program file (a checked package, or no list to be found).
    static void CopyProgramFiles(string from, string to, bool backup, bool goingBack, HashSet<string> only)
    {
        foreach (string file in YumZip.ProgramCopy.Order(ProgramFilesIn(from), from, goingBack))
        {
            string rel = file.Substring(from.Length).TrimStart('\\');
            if (!IsProgramFile(rel) || (only != null && !only.Contains(rel))) continue;
            string dest = Path.Combine(to, rel);
            Directory.CreateDirectory(Path.GetDirectoryName(dest));
            YumZip.ProgramCopy.Put(file, dest, !backup && string.Equals(rel, "YUMRAM.exe", StringComparison.OrdinalIgnoreCase));
        }
    }

    // 5.28.4 (GitHub #16): the admin-only copy a no-prompt task runs (its working folder), or null when it is not one.
    static string ProtectedCopyOf(string taskXml)
    {
        int a = taskXml.IndexOf("<WorkingDirectory>", StringComparison.OrdinalIgnoreCase), b = taskXml.IndexOf("</WorkingDirectory>", StringComparison.OrdinalIgnoreCase);
        if (a < 0 || b <= a) return null;
        string wd = taskXml.Substring(a + 18, b - a - 18).Trim().TrimEnd('\\');
        string pf = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles).TrimEnd('\\') + @"\BMJ Software\YUMRAM NoPrompt\";
        if (!wd.StartsWith(pf, StringComparison.OrdinalIgnoreCase) || wd.IndexOf('"') >= 0 || wd.Substring(pf.Length).IndexOf('\\') >= 0) return null;
        return File.Exists(Path.Combine(wd, "install-root.txt")) ? wd : null;
    }

    static void CleanupOldExe(string dir)
    {
        try { string old = Path.Combine(dir, "YUMRAM.exe.old"); if (File.Exists(old)) File.Delete(old); } catch { }
    }

    // 5.12: uninstall (Settings > Apps). Closes YUMRAM, removes shortcuts, the sign-in entry, the no-prompt
    // scheduled task, the Apps entry and the folder. 5.28.9 (F4): everything that needs administrator rights (the
    // no-prompt task, VPN tunnels, the hosts block) is one step - one Windows prompt, only when one of them is there.
    static int Uninstall(string root, bool silent)
    {
        string script = Path.Combine(root, @"App\YUMRAM.ps1");
        if (!File.Exists(script) || IsDevCopy(root))
        {
            if (!silent) MessageBox.Show(IsDevCopy(root) ? "This is a development copy of YUMRAM (a git folder). Nothing was removed." : "This folder does not look like a YUMRAM install. Nothing was removed.", "Uninstall YUMRAM", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return 3;
        }
        // 5.15: Windows settings turned off on the Windows bloat page stay off after uninstalling (that is usually
        // wanted), but their undo record goes with YUMRAM - so say so while the user can still undo them.
        string bloatNote = "";
        try { string u = Path.Combine(root, "windows-bloat-undo.json"); if (File.Exists(u) && new FileInfo(u).Length > 10) bloatNote = "\n\nWindows settings you turned off on the Windows bloat page stay off. To turn them back on, choose No, open YUMRAM > Windows bloat and press Undo first."; } catch { }
        // 5.12.1: touch only THIS copy. Another install (or a portable copy) keeps its shortcuts, sign-in
        // entry, task and Apps entry. 5.29.3: every single file is looked at: YUMRAM's own ones go, everything else stays, also
        // inside folders like Tools or Config (OwnFolder.Sort). The folder could be Downloads or a tools drive.
        string rootFull = Path.GetFullPath(root).TrimEnd('\\');
        var brought = YumZip.ProgramList.Read(rootFull, Path.Combine(rootFull, ".previous"));
        bool alone = OwnFolder.Only(rootFull, ProgramDirs, OwnDirs, OwnFiles);
        var own = new System.Collections.Generic.List<string>(); var other = new System.Collections.Generic.List<string>();
        OwnFolder.Sort(rootFull, brought, UninstallKeepsake.ClamFiles(rootFull), ProgramDirs, OwnDirs, OwnFiles, alone, false, own, other);
        string forGood = UninstallKeepsake.Note(root);   // what is deleted for good
        if (!silent && MessageBox.Show("Remove YUMRAM and its settings from this PC?" + OwnFolder.Question(other, rootFull) + forGood + UninstallKeepsake.DnsNote(root, false) + bloatNote, "Uninstall YUMRAM", MessageBoxButtons.YesNo, MessageBoxIcon.Question, MessageBoxDefaultButton.Button2) != DialogResult.Yes) return 2;
        // 5.29.3 (Q-087): a quiet uninstall can't ask about a program the ransomware guard has paused, so it changes nothing.
        if (silent && PausedPrograms.CantRead(rootFull))
        {
            UninstallLog(PausedPrograms.CantReadText.Replace("\n\n", " "));
            return 5;
        }
        if (silent && PausedPrograms.Read(rootFull).Count > 0)
        {
            UninstallLog("Nothing was removed: the ransomware guard has paused a program, and only you can decide about it. Open YUMRAM and answer its question, then uninstall again.");
            return 5;
        }
        // 5.28.6 (GitHub #39): YUMRAM is closed first - also when it runs as administrator or hidden in the tray, which the
        // old check (WMI command line + main window) could not see. While it still runs nothing is removed.
        if (!CloseRunningYumram(rootFull, true))
        {
            if (!silent) MessageBox.Show("YUMRAM is still running, so nothing was removed.\n\nClose YUMRAM (right-click its icon near the clock > Exit) and run the uninstall again.", "Uninstall YUMRAM", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return 4;
        }
        // 5.29.3 (Q-087): decided before anything is removed - with YUMRAM gone nothing would ever wake a paused program up.
        string pausedProblem;
        if (!PausedPrograms.Settle(rootFull, silent ? (Func<PausedPrograms.Item, char>)(i => 'C') : AskPaused, out pausedProblem))
        {
            bool cantRead = pausedProblem == PausedPrograms.CantReadText;
            UninstallLog(cantRead ? pausedProblem.Replace("\n\n", " ") : "Nothing was removed: a program the ransomware guard paused is still paused.");
            if (!silent) MessageBox.Show(cantRead ? pausedProblem : (pausedProblem.Length > 0 ? pausedProblem + "\n\n" : "") + PausedPrograms.KeptText, "Uninstall YUMRAM", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return 5;
        }
        RestoreDelayedApps(rootFull);
        string exePath = Path.Combine(rootFull, "YUMRAM.exe");
        foreach (var f in new[] { Environment.SpecialFolder.Programs, Environment.SpecialFolder.DesktopDirectory })
        { try { string lnk = Path.Combine(Environment.GetFolderPath(f), "YUMRAM.lnk"); if (File.Exists(lnk) && PointsInto(ShortcutTarget(lnk), rootFull)) File.Delete(lnk); } catch { } }
        try { using (var k = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run", true)) { if (k != null && ((k.GetValue("YUMRAM") as string) ?? "").IndexOf(rootFull, StringComparison.OrdinalIgnoreCase) >= 0) k.DeleteValue("YUMRAM", false); } } catch { }
        RemoveMenuEntries(exePath);    // 5.28.6 (GitHub #39)
        RemoveGameShortcuts(rootFull); // 5.28.6 (GitHub #39)
        // 5.28.9 (F4): the no-prompt task is only looked up here; it goes in the one administrator step below.
        string prot;
        string taskPart = NoPromptTaskPart(script, rootFull, out prot);
        try
        {
            bool ours = false;
            using (var k = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Uninstall\YUMRAM"))
            { if (k != null) ours = string.Equals(FullPathKey((k.GetValue("InstallLocation") as string) ?? ""), FullPathKey(rootFull), StringComparison.OrdinalIgnoreCase); }
            if (ours) Microsoft.Win32.Registry.CurrentUser.DeleteSubKeyTree(@"Software\Microsoft\Windows\CurrentVersion\Uninstall\YUMRAM", false);
        }
        catch { }
        // 5.27.8 (audit): the free VPN's device is forgotten at Cloudflare (needs this user's key, so before the files go).
        ForgetWarpDevice(rootFull);
        // 5.28.9 (F4, CEO ruling): the no-prompt task, YUMRAM's VPN tunnels (services, keys and status in ProgramData) and
        // the ad and tracker block in the hosts file (5.28.4) go in ONE administrator step - one Windows prompt.
        string vpnNote = RemoveAdminParts(rootFull, script, taskPart, prot, silent);
        // 5.27.9: the ransomware guard's hidden decoy files (Documents, Desktop, Pictures).
        foreach (var sf in new[] { Environment.SpecialFolder.MyDocuments, Environment.SpecialFolder.Desktop, Environment.SpecialFolder.MyPictures })
            foreach (var dn in new[] { "!YUMRAM guard - do not open.docx", "!YUMRAM guard - do not open.xlsx", "!YUMRAM guard - do not open.jpg" })
            { try { string p = Path.Combine(Environment.GetFolderPath(sf), dn); if (File.Exists(p)) { File.SetAttributes(p, FileAttributes.Normal); File.Delete(p); } } catch { } }
        // 5.29.3 (Q-083): a quiet uninstall can't say that quarantined files and backups go for good, so it leaves them.
        string kept = silent ? UninstallKeepsake.KeptNote(rootFull) : "";
        if (kept.Length > 0) UninstallLog(kept);
        string dns = silent ? UninstallKeepsake.DnsNote(rootFull, true) : "";   // 5.29.3 (Q-048)
        if (dns.Length > 0) UninstallLog(dns);
        // 5.29.3: the program folders by YUMRAM's own list of files. Whole folders called Tools, Config, Core... used to go, with
        // everything else in them, when YUMRAM shared its folder with other things.
        if (brought != null) YumZip.ProgramList.Remove(rootFull, brought);
        else if (alone) foreach (var d in ProgramDirs) UninstallKeepsake.DeleteFolder(rootFull, d, silent);
        foreach (var d in OwnDirs) UninstallKeepsake.DeleteFolder(rootFull, d, silent);
        OwnFolder.RemoveFiles(rootFull, OwnFiles, alone);
        // 5.29.3: what is still there decides what is said. YUMRAM.exe goes a few seconds later and doesn't count.
        own.Clear(); other.Clear();
        OwnFolder.Sort(rootFull, brought, UninstallKeepsake.ClamFiles(rootFull), ProgramDirs, OwnDirs, OwnFiles, alone, true, own, other);
        if (silent) own.RemoveAll(f => f.StartsWith(@"clamav\quarantine\", StringComparison.OrdinalIgnoreCase) || f.StartsWith(@"uninstall-backups\", StringComparison.OrdinalIgnoreCase));   // kept on purpose, see above
        if (silent || own.Count > 0) UninstallLog(OwnFolder.LogLine(own, other, rootFull));
        // This exe cannot delete itself while running: a short-lived cmd removes it, then the folder only if empty.
        try { Process.Start(new ProcessStartInfo("cmd.exe", "/c ping -n 3 127.0.0.1 >nul & del /f /q \"" + exePath + "\" & rmdir \"" + rootFull + "\"") { CreateNoWindow = true, UseShellExecute = false, WorkingDirectory = Path.GetTempPath() }); } catch { }
        if (!silent) MessageBox.Show(OwnFolder.Ending(own, other, rootFull, Path.Combine(Path.GetTempPath(), "YUMRAM-uninstall.log")) + vpnNote, "Uninstall YUMRAM", MessageBoxButtons.OK, own.Count > 0 ? MessageBoxIcon.Warning : MessageBoxIcon.Information);
        return 0;
    }

    static char AskPaused(PausedPrograms.Item i)
    {
        var a = MessageBox.Show(PausedPrograms.Question(i), "Uninstall YUMRAM", MessageBoxButtons.YesNoCancel, MessageBoxIcon.Warning, MessageBoxDefaultButton.Button3);
        return a == DialogResult.Yes ? 'E' : a == DialogResult.No ? 'R' : 'C';
    }

    // 5.28.6 (GitHub #39): "Scan with YUMRAM" (UI\SecurityPage.ps1 YumScanMenuKeys) and "Shred with YUMRAM"
    // (Core\Shredder.ps1 YumShredMenuKeys) in Explorer's right-click menu - this account's entries only, and only those
    // that start THIS YUMRAM.exe (another copy keeps its own).
    internal static readonly string[] MenuKeys = {
        @"Software\Classes\*\shell\YUMRAMScan", @"Software\Classes\Directory\shell\YUMRAMScan", @"Software\Classes\Drive\shell\YUMRAMScan",
        @"Software\Classes\*\shell\YUMRAMShred", @"Software\Classes\Directory\shell\YUMRAMShred" };
    internal static void RemoveMenuEntries(string exePath)
    {
        foreach (string key in MenuKeys)
        {
            try
            {
                bool ours = false;
                using (var k = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(key))
                {
                    if (k == null) continue;
                    string icon = (k.GetValue("Icon") as string) ?? "", cmd = "";
                    using (var c = k.OpenSubKey("command")) { if (c != null) cmd = (c.GetValue("") as string) ?? ""; }
                    ours = cmd.IndexOf(exePath, StringComparison.OrdinalIgnoreCase) >= 0 || (cmd.Length == 0 && icon.IndexOf(exePath, StringComparison.OrdinalIgnoreCase) >= 0);
                }
                if (ours) Microsoft.Win32.Registry.CurrentUser.DeleteSubKeyTree(key, false);
            }
            catch { }
        }
    }

    // 5.28.6 (GitHub #39): the "<game> (prepared by YUMRAM).lnk" desktop shortcuts (Core\GameLaunch.ps1
    // New-YumGameShortcut) - only that name, only on this account's desktop, only when it starts THIS YUMRAM.exe.
    internal const string GameShortcutSuffix = " (prepared by YUMRAM).lnk";
    internal static void RemoveGameShortcuts(string rootFull)
    {
        try
        {
            string desk = Environment.GetFolderPath(Environment.SpecialFolder.Desktop);
            if (string.IsNullOrEmpty(desk) || !Directory.Exists(desk)) return;
            foreach (string lnk in Directory.GetFiles(desk, "*" + GameShortcutSuffix, SearchOption.TopDirectoryOnly))
            {
                try { if (Path.GetFileName(lnk).EndsWith(GameShortcutSuffix, StringComparison.OrdinalIgnoreCase) && PointsInto(ShortcutTarget(lnk), rootFull)) File.Delete(lnk); } catch { }
            }
        }
        catch { }
        RestoreGameShortcuts(rootFull);
    }

    // 5.28.7: "Put a shortcut on my desktop" swaps a game's own desktop shortcut for one that starts it through YUMRAM
    // (same name and picture) and keeps the original in <YUMRAM folder>\Game shortcuts\Desktop or \Public desktop
    // (Core\GameLaunch.ps1 Get-YumGameDesktopFolders). Uninstall puts every original back and removes YUMRAM's one -
    // only when it starts THIS YUMRAM.
    internal static void RestoreGameShortcuts(string rootFull)
    {
        var places = new[] {
            new[] { "Desktop", Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory) },
            new[] { "Public desktop", Environment.GetFolderPath(Environment.SpecialFolder.CommonDesktopDirectory) } };
        foreach (var p in places)
        {
            try
            {
                string kept = Path.Combine(Path.Combine(rootFull, "Game shortcuts"), p[0]), desk = p[1];
                if (string.IsNullOrEmpty(desk) || !Directory.Exists(desk) || !Directory.Exists(kept)) continue;
                foreach (string b in Directory.GetFiles(kept))
                {
                    try
                    {
                        string ours = Path.Combine(desk, Path.GetFileNameWithoutExtension(b) + ".lnk");
                        if (File.Exists(ours) && PointsInto(ShortcutTarget(ours), rootFull)) File.Delete(ours);
                        string back = Path.Combine(desk, Path.GetFileName(b));
                        if (!File.Exists(back)) File.Copy(b, back);
                        if (File.Exists(back)) File.Delete(b);   // 5.29.3: one that couldn't be put back stays where it is kept
                    }
                    catch { }
                }
            }
            catch { }
        }
    }

    // 5.28.6 (GitHub #39): results of the checked administrator helper (Core\Elevation.ps1 Get-YumAdminResultsFolder) and
    // its work folder - admin-only, so they go with the same administrator step as the VPN tunnels.
    static bool HasAdminLeftovers()
    {
        string pd = Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData);
        foreach (string d in new[] { @"YUMRAM\Results", @"YUMRAM\Work" }) { if (Directory.Exists(Path.Combine(pd, d))) return true; }
        return false;
    }

    // 5.29.3 (Q-048): the internet block of a removed tunnel is still there: its "<name>.session" without its service.
    static bool VpnBlockLeft()
    {
        try
        {
            string dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), @"YUMRAM\VpnStatus");
            foreach (string f in Directory.GetFiles(dir, "*.session"))
                using (var k = Microsoft.Win32.Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Services\YumTunnel$" + Path.GetFileNameWithoutExtension(f))) { if (k == null) return true; }
        }
        catch { }
        return false;
    }

    static bool HasOwnTunnels()
    {
        try { using (var k = Microsoft.Win32.Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Services")) { if (k != null) foreach (string n in k.GetSubKeyNames()) { if (n.StartsWith("YumTunnel$", StringComparison.OrdinalIgnoreCase)) return true; } } } catch { }
        string pd = Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData);
        foreach (string d in new[] { @"YUMRAM\Vpn", @"YUMRAM\VpnStatus", @"YUMRAM\WireGuard" }) { if (Directory.Exists(Path.Combine(pd, d))) return true; }
        return false;
    }

    static string PowerShellExe { get { return Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe"); } }

    // A PowerShell single-quoted string. All four single-quote characters PowerShell knows are doubled.
    internal static string PsQuote(string s)
    {
        var b = new System.Text.StringBuilder("'");
        foreach (char c in s ?? "") { b.Append(c); if (c == '\'' || c == '\u2018' || c == '\u2019' || c == '\u201A' || c == '\u201B') b.Append(c); }
        return b.Append('\'').ToString();
    }

    // The free VPN (Cloudflare WARP): YUMRAM's own code sends the delete request with the stored, user-encrypted token
    // (this user, no administrator rights).
    static void ForgetWarpDevice(string rootFull)
    {
        // 5.28.9: also devices a failed repair left (warp-forget.dat) - Remove-YumWarpRegistration forgets them first.
        if ((!File.Exists(Path.Combine(rootFull, "warp-device.dat")) && !File.Exists(Path.Combine(rootFull, "warp-forget.dat"))) || !File.Exists(Path.Combine(rootFull, @"App\Bootstrap.ps1"))) return;
        try
        {
            string boot = Path.Combine(rootFull, @"App\Bootstrap.ps1").Replace("'", "''");
            string cmd = "$ErrorActionPreference='SilentlyContinue'; . '" + boot + "'; Initialize-YumConfig; Remove-YumWarpRegistration";
            var p = Process.Start(new ProcessStartInfo(PowerShellExe, "-NoProfile -ExecutionPolicy Bypass -EncodedCommand " + Convert.ToBase64String(System.Text.Encoding.Unicode.GetBytes(cmd))) { CreateNoWindow = true, UseShellExecute = false, WindowStyle = ProcessWindowStyle.Hidden });
            if (p != null && !p.WaitForExit(30000)) { try { p.Kill(); } catch { } }
        }
        catch { }
    }

    // 5.28.9 (F4): YUMRAM's no-prompt scheduled task when it belongs to this copy - the PowerShell part that removes it in
    // the one administrator step, or null when there is no task of ours. prot = the admin-only copy that goes with it.
    static string NoPromptTaskPart(string appScript, string rootFull, out string prot)
    {
        prot = null;
        try
        {
            var q = Process.Start(new ProcessStartInfo("schtasks.exe", "/Query /TN YUMRAM /XML") { CreateNoWindow = true, UseShellExecute = false, RedirectStandardOutput = true });
            string xml = q.StandardOutput.ReadToEnd();
            q.WaitForExit(10000);
            if (q.ExitCode != 0) return null;
            const string head = "$ErrorActionPreference='SilentlyContinue'\n$sys=[Environment]::SystemDirectory\n";
            const string del = "& (Join-Path $sys 'schtasks.exe') /Delete /TN YUMRAM /F 2>&1 | Out-Null; $dc=$LASTEXITCODE\n" +
                               "if($dc -ne 0){ throw ('schtasks /Delete ended with exit {0}' -f $dc) }\n";
            if (xml.IndexOf(appScript, StringComparison.OrdinalIgnoreCase) >= 0) return head + del;
            // 5.28.4 (GitHub #16): the no-prompt task runs an admin-only copy in Program Files\BMJ Software\YUMRAM
            // NoPrompt\<SID>, which names this folder in install-root.txt. Task and copy go together. The copy is deleted
            // with rd /s /q (a folder link is removed without going into it).
            string p = ProtectedCopyOf(xml);
            if (p == null || !string.Equals(FullPathKey(File.ReadAllText(Path.Combine(p, "install-root.txt")).Trim()), FullPathKey(rootFull), StringComparison.OrdinalIgnoreCase)) return null;
            prot = p;
            return head +
                "& (Join-Path $sys 'schtasks.exe') /End /TN YUMRAM 2>&1 | Out-Null\n" +
                "$p=" + PsQuote(p) + "\n" +
                "& (Join-Path $sys 'schtasks.exe') /Delete /TN YUMRAM /F 2>&1 | Out-Null; $dc=$LASTEXITCODE\n" +
                "if([IO.Directory]::Exists($p)){ & (Join-Path $sys 'cmd.exe') /d /c rd /s /q \"$p\" }\n" +
                "if($dc -ne 0){ throw ('schtasks /Delete ended with exit {0}' -f $dc) }\n" +
                "if([IO.Directory]::Exists($p)){ throw ('The admin-only copy is still there: '+$p) }\n";
        }
        catch { prot = null; return null; }
    }

    // 5.28.9 (F4, CEO ruling): the no-prompt task, YUMRAM's VPN tunnels and the hosts block are removed in ONE
    // administrator step (UninstallAdminScript), so Windows asks once. Each part reports on its own (AdminResultName;
    // the hosts part also HostsResultName); a failed part does not stop the others; the hosts part tries a second time
    // inside the step. Afterwards each part is checked and logged, and the user is told what is left - also with /S.
    // Returns the notes for the final message ("" when all went well).
    internal const string AdminResultName = "YUMRAM-uninstall-admin";
    internal const int AdminStepWaitMs = 240000;
    static string RemoveAdminParts(string rootFull, string appScript, string taskPart, string prot, bool silent)
    {
        // 5.28.6 (GitHub #39): also ProgramData\YUMRAM\Results and Work.
        bool tunnels = HasOwnTunnels();
        string vpnPart = (tunnels || HasAdminLeftovers()) ? VpnRemovalPart : null;
        string hosts = Path.Combine(Environment.SystemDirectory, @"drivers\etc\hosts");
        bool hostsPart = false;
        try { hostsPart = File.Exists(hosts) && HostsHasBlock(hosts); } catch { }
        if (taskPart == null && vpnPart == null && !hostsPart) return "";
        // 5.28.9 (QA/CEO, F): fresh result files with random names, made here (not elevated) - see NewResultFile.
        string resultFile = NewResultFile(Path.GetTempPath(), AdminResultName), hostsResult = NewResultFile(Path.GetTempPath(), HostsResultName);
        UninstallLog("administrator step results: " + (resultFile.Length > 0 ? Path.GetFileName(resultFile) : "none") + ", " + (hostsResult.Length > 0 ? Path.GetFileName(hostsResult) : "none"));
        var parts = new List<string>();
        if (taskPart != null) parts.Add("no-prompt task");
        if (vpnPart != null) parts.Add("VPN tunnels");
        if (hostsPart) parts.Add("hosts file");
        UninstallLog("administrator step: one prompt for " + string.Join(", ", parts.ToArray()));
        string script = UninstallAdminScript(taskPart, vpnPart, hostsPart, null, hostsResult, resultFile);
        int code = -1;
        try
        {
            var p = Process.Start(new ProcessStartInfo(PowerShellExe, "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -EncodedCommand " + Convert.ToBase64String(System.Text.Encoding.Unicode.GetBytes(script))) { Verb = "runas", UseShellExecute = true, WindowStyle = ProcessWindowStyle.Hidden });
            if (p != null && p.WaitForExit(AdminStepWaitMs)) code = p.ExitCode;
            else UninstallLog("administrator step: not finished after " + (AdminStepWaitMs / 1000) + " s - what is done so far is checked");
        }
        catch (System.ComponentModel.Win32Exception e)
        {
            if (e.NativeErrorCode == 1223)
            {
                // Declined: nothing ran, so nothing was removed.
                UninstallLog("administrator step: the prompt was declined - nothing was removed");
                if (taskPart != null) UninstallLog("no-prompt task: the administrator prompt was declined - still there");
                if (vpnPart != null) UninstallLog("VPN tunnels: the administrator prompt was declined - still there");
                if (hostsPart) UninstallLog("hosts file: try 1 of " + HostsTries + " - the administrator prompt was declined - still there");
                return DeclinedNote(taskPart != null, vpnPart != null, tunnels, hostsPart);
            }
            UninstallLog("administrator step: could not start: " + e.Message);
            if (hostsPart) UninstallLog("hosts file: try 1 of " + HostsTries + " - the removal could not start: " + e.Message);
        }
        catch (Exception e)
        {
            UninstallLog("administrator step: could not start: " + e.Message);
            if (hostsPart) UninstallLog("hosts file: try 1 of " + HostsTries + " - the removal could not start: " + e.Message);
        }
        string note = "";
        if (taskPart != null)
        {
            string again;
            bool left = NoPromptTaskPart(appScript, rootFull, out again) != null || (prot != null && Directory.Exists(prot));
            UninstallLog("no-prompt task: " + (left ? "still there" : "removed") + " - " + PartLine(resultFile, "task"));
            if (left) note += TaskLeftNote;
        }
        if (vpnPart != null)
        {
            bool left = HasOwnTunnels();
            UninstallLog("VPN tunnels: " + (left ? "still there" : "removed") + " - " + PartLine(resultFile, "vpn"));
            if (VpnBlockLeft()) note += VpnBlockNote; else if (left) note += VpnLeftNote;
        }
        if (hostsPart) note += HostsAfterStep(hosts, hostsResult, code, silent);
        return note;
    }

    internal const string TaskLeftNote = "\n\nYUMRAM's \"Start without asking\" task could not be removed. Run the uninstall again, or delete the task named YUMRAM in Task Scheduler as an administrator.";
    internal const string VpnBlockNote = "\n\nYUMRAM's VPN is removed, but its internet block is still on, so websites may not load. Restart the PC. If websites still don't load, install YUMRAM again, open its VPN page and press \"Remove the block\".";
    internal const string VpnLeftNote = "\n\nYUMRAM's VPN tunnels could not all be removed. Restart the PC and run the uninstall again, or remove the YumTunnel services as an administrator.";

    // The notes when the one administrator prompt was declined (nothing ran).
    internal static string DeclinedNote(bool task, bool vpn, bool tunnels, bool hosts)
    {
        string note = "";
        if (task) note += "\n\nYUMRAM's \"Start without asking\" task stays because the administrator prompt was declined. Run the uninstall again and choose Yes at the prompt to remove it.";
        if (vpn) note += tunnels
            ? "\n\nYUMRAM's VPN tunnels were not removed because the administrator prompt was declined. They stay on until you restart, and their files stay in C:\\ProgramData\\YUMRAM. Run the uninstall again and choose Yes at the prompt to remove them."
            : "\n\nA few YUMRAM files stay in C:\\ProgramData\\YUMRAM because the administrator prompt was declined. Run the uninstall again and choose Yes at the prompt to remove them.";
        if (hosts) note += "\n\nYUMRAM's ad and tracker blocking stays in the hosts file because the administrator prompt was declined." + HostsManualSteps;
        return note;
    }

    // 5.28.9 (QA/CEO, F): a result file for the administrator step: a NEW, empty file with a random name, made here
    // without administrator rights (FileMode.CreateNew never opens something already there), in a folder that is not a
    // link. The elevated step writes only into such a file (ResultLineFunction), so a link someone prepared in TEMP
    // can never send an administrator's write somewhere else. "" = none (the step then reports nowhere).
    internal static string NewResultFile(string dir, string prefix)
    {
        try
        {
            if ((File.GetAttributes(dir) & FileAttributes.ReparsePoint) != 0) return "";
            string p = Path.Combine(dir, prefix + "-" + Guid.NewGuid().ToString("N") + ".txt");
            using (new FileStream(p, FileMode.CreateNew, FileAccess.Write, FileShare.Read)) { }
            return p;
        }
        catch { return ""; }
    }

    // 5.28.9 (QA/CEO, F): how the administrator scripts write a result line. The file must already be there (made by
    // NewResultFile), empty when first opened, a plain file with one name only (no symbolic link, junction or hard
    // link - fsutil counts its names) in a folder that is not a link. It is checked once it is open, and kept open
    // without delete sharing while the script runs, so it cannot be swapped for something else. Otherwise nothing is
    // written. Tests\HostsBlockTest.ps1.
    internal const string ResultLineFunction =
            "$script:YumOut=@{}\n" +
            "function Add-YumResultLine([string]$p,[string]$line){ $ErrorActionPreference='Continue'; if(-not $p){ return }; try{\n" +
            "if(-not $script:YumOut.ContainsKey($p)){ $script:YumOut[$p]=$null\n" +
            "$d=[IO.Path]::GetDirectoryName($p); if(([IO.File]::GetAttributes($d) -band [IO.FileAttributes]::ReparsePoint) -ne 0){ return }\n" +
            "$fs=New-Object IO.FileStream($p,[IO.FileMode]::Open,[IO.FileAccess]::Write,[IO.FileShare]::Read)\n" +
            "$ok=$false; try{ $n=@(& (Join-Path ([Environment]::SystemDirectory) 'fsutil.exe') hardlink list $p 2>$null | Where-Object { $_ }).Count; $ok=(((([IO.File]::GetAttributes($p)) -bor ([IO.File]::GetAttributes($d))) -band [IO.FileAttributes]::ReparsePoint) -eq 0) -and $fs.Length -eq 0 -and $n -eq 1 }catch{}\n" +
            "if(-not $ok){ $fs.Dispose(); return }\n" +
            "$w=New-Object IO.StreamWriter($fs,(New-Object Text.UTF8Encoding $false)); $w.AutoFlush=$true; $script:YumOut[$p]=$w }\n" +
            "$w=$script:YumOut[$p]; if($null -ne $w){ $w.WriteLine($line) } }catch{} }\n";

    // The line one part of the administrator step wrote to its result file ("no result line" when there is none).
    internal static string PartLine(string file, string part)
    {
        try { string[] lines = File.ReadAllLines(file); for (int i = lines.Length - 1; i >= 0; i--) if (lines[i].IndexOf(" | " + part + " | ", StringComparison.Ordinal) >= 0) return lines[i].Trim(); } catch { }
        return "no result line";
    }

    // YUMRAM's own tunnels: services YumTunnel$<name> (SYSTEM), their keys and status under ProgramData.
    // 5.28.4 (GitHub #14): folders come from Windows (not environment variables), tools by full path, and folders
    // are deleted with rd /s /q, which removes a folder link without going into it (Windows PowerShell's
    // Remove-Item -Recurse can follow one and delete what it points to). 5.28.9 (F4): a part of the one administrator
    // step; it fails (throws) when a service or folder is still there.
    internal const string VpnRemovalPart =
            "$ErrorActionPreference='SilentlyContinue'\n" +
            "$sys=[Environment]::SystemDirectory\n" +
            "$pd=Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'YUMRAM'\n" +
            // 5.29.3 (Q-048): also a tunnel that was removed but whose internet block stayed: only its "<name>.session" is left.
            "$names=@(Get-Service -Name 'YumTunnel$*' | ForEach-Object { $_.Name.Substring(10) }) + @(Get-ChildItem -LiteralPath (Join-Path $pd 'Vpn') -Filter '*.conf' | ForEach-Object { $_.BaseName }) + @(Get-ChildItem -LiteralPath (Join-Path $pd 'VpnStatus') -Filter '*.session' | ForEach-Object { $_.BaseName })\n" +
            "Get-Service -Name 'YumTunnel$*' | ForEach-Object { Stop-Service -Name $_.Name -Force; & (Join-Path $sys 'sc.exe') delete $_.Name | Out-Null }\n" +
            // 5.28.9 (GitHub #61): a crashed engine's kill switch outlives its service; the engine removes each tunnel's.
            // 5.28.9.2 (probe65): the start-up safety task's top-level name, and the old \YUMRAM\ one in case it was ever made.
            // 5.29.3 (Q-048, QA): its answer counts. A block that stays (busy, or no engine) used to lose the engine, the service and
            // its marker, and with them every way to remove it. Now the engine and the marker stay and a one-time task tries again
            // at the next Windows start (the same task the VPN update uses; it deletes itself).
            "$eng=@('YumTunnel.exe','YumUnblock.exe' | ForEach-Object { Join-Path $pd ('Vpn\\'+$_) } | Where-Object { [IO.File]::Exists($_) }); $stuck=@()\n" +
            "foreach($n in ($names | Where-Object { $_ -cmatch '^[A-Za-z0-9_=+.-]{1,32}$' } | Sort-Object -Unique)){ $ses=Join-Path $pd ('VpnStatus\\'+$n+'.session'); $ok=($eng.Count -eq 0 -and -not [IO.File]::Exists($ses))\n" +
            "foreach($try in 1,2){ foreach($e in $eng){ if($ok){ break }; $global:LASTEXITCODE=-1; try{ & $e --unblock $n | Out-Null }catch{}; $ok=($LASTEXITCODE -eq 0 -or ($LASTEXITCODE -eq 2 -and -not [IO.File]::Exists($ses))) }; if($ok -or $eng.Count -eq 0){ break }; if($try -eq 1){ Start-Sleep -Seconds 3 } }\n" +
            "foreach($tn in ('\\YUMRAM VPN boot cleanup '+$n),('\\YUMRAM\\VPN boot cleanup '+$n)){ & (Join-Path $sys 'schtasks.exe') /Delete /TN $tn /F 2>&1 | Out-Null }\n" +
            "if(-not $ok){ $stuck+=$n; if($eng.Count){ if(-not [IO.File]::Exists($ses)){ try{ [IO.File]::WriteAllText($ses,'bootid=0') }catch{} }; & (Join-Path $sys 'schtasks.exe') /Create /F /TN ('\\YUMRAM VPN boot cleanup '+$n) /SC ONSTART /RU SYSTEM /RL HIGHEST /TR ('\\\"'+$eng[-1]+'\\\" --boot-cleanup '+$n) 2>&1 | Out-Null } } }\n" +
            "if(Get-Service -Name 'YumTunnelUnblock'){ Stop-Service -Name 'YumTunnelUnblock' -Force; & (Join-Path $sys 'sc.exe') delete 'YumTunnelUnblock' | Out-Null }\n" +
            "foreach($d in 'Vpn','VpnStatus','WireGuard','Results','Work'){ $p=Join-Path $pd $d; if(-not [IO.Directory]::Exists($p)){ continue }\n" +
            "if($stuck.Count -and $d -like 'Vpn*'){ foreach($f in [IO.Directory]::GetFiles($p)){ $k=[IO.Path]::GetFileName($f); if($k -notin 'YumTunnel.exe','YumUnblock.exe' -and $k -notin @($stuck | ForEach-Object { $_+'.session' })){ try{ [IO.File]::Delete($f) }catch{} } } }\n" +
            "else{ & (Join-Path $sys 'cmd.exe') /d /c rd /s /q \"$p\" } }\n" +
            "if($stuck.Count){ throw ('The internet block is still there: '+($stuck -join ', ')) }\n" +
            "if([IO.Directory]::Exists($pd) -and -not [IO.Directory]::EnumerateFileSystemEntries($pd).GetEnumerator().MoveNext()){ [IO.Directory]::Delete($pd,$false) }\n" +
            "$left=@(@(Get-Service -Name 'YumTunnel$*' | ForEach-Object { $_.Name }) + @('Vpn','VpnStatus','WireGuard','Results','Work' | Where-Object { [IO.Directory]::Exists((Join-Path $pd $_)) }))\n" +
            "if($left.Count){ throw ('Still there: '+($left -join ', ')) }\n";

    // 5.28.4: ad and tracker blocking - YUMRAM's block in the hosts file goes too (one administrator prompt, only when
    // the block is there). Same rule as Core\Admin\SystemAdmin.ps1: a block without its end line stops at the first
    // line that is not one of its own, and everything else in the file stays byte for byte.
    const string HostsBlockStart = "# >>> YUMRAM ad and tracker blocking - start";
    const string HostsManualSteps = " To remove it, open C:\\Windows\\System32\\drivers\\etc\\hosts as an administrator and delete everything from the \"YUMRAM ad and tracker blocking - start\" line to the \"end\" line.";
    // 5.28.9 (QA uninstall test): the removal script writes one line per try to this file in TEMP (it outlives the
    // uninstall): "<time> | <removed|no block|still there|failed|link, left alone> | exit <n> | read tries <n> |
    // write tries <n> | <error text or empty>".
    const string HostsResultName = "YUMRAM-uninstall-hosts";   // 5.28.9 (F): + "-<random>.txt", NewResultFile
    // 5.28.9 (F4): the hosts part of the one administrator step runs the removal up to this often (the second time 3 s
    // after a try that ended with exit 1 or 3), all inside the same step - no second prompt, no question in between.
    internal const int HostsTries = 2;
    internal const int HostsRetryDelayMs = 3000;
    // 5.28.9 (QA uninstall test): before, the exit code was never read, so a failed write ended silently and the block
    // stayed. Now the exit code, the result file and the hosts file itself are checked, and what is left is said plainly
    // - also with /S. code = the administrator step's exit code (= the hosts part's last exit code; -1 = not known).
    static string HostsAfterStep(string hosts, string resultFile, int code, bool silent)
    {
        string[] lines = new string[0];
        try { lines = File.ReadAllLines(resultFile); } catch { }
        code = HostsFinalCode(lines, code);
        bool still = code != 0;
        try { still = HostsHasBlock(hosts); } catch { }
        foreach (string l in HostsLogLines(lines, code, still)) UninstallLog(l);
        if (!still) return "";
        string note = HostsResultNote(code, true);
        UninstallLog("hosts file: still there - the user was told how to remove it: " + note.Trim().Replace("\n", " "));
        // With /S nobody may be there (winget, a script): the notice closes itself after 2 minutes; the text is in the log.
        if (silent) ShowTimedNotice(note.Trim(), "Uninstall YUMRAM", HostsNoticeSeconds);
        return note;
    }

    internal const int HostsNoticeSeconds = 120;

    // A message with an OK button that closes itself after `seconds` (a MessageBox would wait for ever).
    internal static void ShowTimedNotice(string text, string caption, int seconds)
    {
        try
        {
            using (var f = new Form())
            using (var t = new Timer())
            {
                f.Text = caption; f.FormBorderStyle = FormBorderStyle.FixedDialog; f.MaximizeBox = false; f.MinimizeBox = false;
                f.StartPosition = FormStartPosition.CenterScreen; f.TopMost = true; f.ShowInTaskbar = true;
                f.AutoSize = true; f.AutoSizeMode = AutoSizeMode.GrowAndShrink; f.Padding = new Padding(16);
                var panel = new FlowLayoutPanel { FlowDirection = FlowDirection.TopDown, AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink };
                panel.Controls.Add(new Label { Text = text, AutoSize = true, MaximumSize = new System.Drawing.Size(520, 0), Margin = new Padding(0, 0, 0, 12) });
                var ok = new Button { Text = "OK", DialogResult = DialogResult.OK, AutoSize = true, Anchor = AnchorStyles.Right };
                panel.Controls.Add(ok);
                f.Controls.Add(panel); f.AcceptButton = ok; f.CancelButton = ok;
                t.Interval = Math.Max(1, seconds) * 1000;
                t.Tick += delegate { t.Stop(); f.Close(); };
                f.Shown += delegate { t.Start(); };
                f.ShowDialog();
            }
        }
        catch { }
    }

    // The exit code a "... | exit <n> | ..." result line names (fallback when there is none).
    static int LineExit(string line, int fallback)
    {
        var m = System.Text.RegularExpressions.Regex.Match(line ?? "", @"\| exit (-?\d+) \|");
        int c;
        return m.Success && int.TryParse(m.Groups[1].Value, out c) ? c : fallback;
    }

    // The hosts part's last exit code: the step's own exit code, or - when that is not known (timed out) - the last
    // result line's.
    internal static int HostsFinalCode(string[] lines, int stepCode)
    {
        if (stepCode >= 0 && stepCode <= 3) return stepCode;
        for (int i = (lines ?? new string[0]).Length - 1; i >= 0; i--) if (lines[i].Trim().Length > 0) return LineExit(lines[i], stepCode);
        return stepCode;
    }

    // One log line per try inside the step: "hosts file: try N of 2 - exit X - removed|still there - <result line>". The
    // last try is judged by the hosts file itself (stillThere), an earlier one by its exit code (it was tried again
    // because it failed).
    internal static List<string> HostsLogLines(string[] lines, int code, bool stillThere)
    {
        var tries = new List<string>();
        foreach (string l in lines ?? new string[0]) if (l.Trim().Length > 0) tries.Add(l.Trim());
        var r = new List<string>();
        if (tries.Count == 0) { r.Add("hosts file: try 1 of " + HostsTries + " - exit " + code + " - " + (stillThere ? "still there" : "removed") + " - no result line"); return r; }
        for (int i = 0; i < tries.Count; i++)
        {
            bool last = i == tries.Count - 1;
            int c = LineExit(tries[i], last ? code : -1);
            bool still = last ? stillThere : c != 0;
            r.Add("hosts file: try " + (i + 1) + " of " + HostsTries + " - exit " + c + " - " + (still ? "still there" : "removed") + " - " + tries[i]);
        }
        return r;
    }

    static bool HostsHasBlock(string hosts)
    {
        return File.ReadAllText(hosts, System.Text.Encoding.GetEncoding(28591)).Contains(HostsBlockStart);
    }

    // The last line the removal script wrote to its result file ("no result line" when there is none).
    internal static string LastLine(string file)
    {
        try { string[] lines = File.ReadAllLines(file); for (int i = lines.Length - 1; i >= 0; i--) if (lines[i].Trim().Length > 0) return lines[i].Trim(); } catch { }
        return "no result line";
    }

    // What the uninstaller says when the block is still there after the removal ran (exit 2 = the hosts file is a link
    // and is left alone; anything else = Windows did not let YUMRAM change it).
    internal static string HostsResultNote(int code, bool stillThere)
    {
        if (!stillThere) return "";
        return "\n\nYUMRAM's ad and tracker blocking is still in the hosts file" + (code == 2 ? ", because the file is a link, which YUMRAM leaves alone." : ". Windows did not let YUMRAM change the file (another program was probably using it).") + HostsManualSteps;
    }

    // The hosts removal as a PowerShell function, Invoke-YumHostsRemoval, that returns its exit code. Its one input is the
    // hosts file (empty = the real one); resultFile is only where it reports (empty = nowhere). Tests\HostsBlockTest.ps1
    // runs it on copies. Same rule as Core\Admin\SystemAdmin.ps1: a block without its end line stops at the first line
    // that is not one of its own, and everything else stays byte for byte. 5.28.9 (QA uninstall test): a file in use
    // (IOException) is read and written again for up to 10 s; the result is read back. Exit 0 = removed or no block,
    // 1 = failed (error text in the result file), 2 = a link, left alone, 3 = still there after writing.
    internal static string HostsBlockFunction(string hostsPath, string resultFile)
    {
        string path = string.IsNullOrEmpty(hostsPath) ? "Join-Path ([Environment]::SystemDirectory) 'drivers\\etc\\hosts'" : PsQuote(hostsPath);
        return
            "function Invoke-YumHostsRemoval {\n" +
            "$ErrorActionPreference='Stop'\n" +
            "$h=" + path + "\n" +
            "$rf=" + PsQuote(resultFile) + "; $cr=0; $cw=0\n" +
            "function Done([int]$c,[string]$what,[string]$err){ Add-YumResultLine $rf ('{0:yyyy-MM-dd HH:mm:ss} | {1} | exit {2} | read tries {3} | write tries {4} | {5}' -f (Get-Date),$what,$c,$cr,$cw,(($err -replace '[\\r\\n]+',' ').Trim())); return $c }\n" +
            "try{\n" +
            "if(([IO.File]::GetAttributes($h) -band [IO.FileAttributes]::ReparsePoint) -ne 0){ return (Done 2 'link, left alone' '') }\n" +
            "$e=[Text.Encoding]::GetEncoding(28591)\n" +
            "for(;;){ $cr++; try{ $raw=[IO.File]::ReadAllBytes($h); break }catch [System.IO.IOException]{ if($cr -ge 20){ throw }; Start-Sleep -Milliseconds 500 } }\n" +
            "$t=$e.GetString($raw)\n" +
            "if(-not $t.Contains('" + HostsBlockStart + "')){ return (Done 0 'no block' '') }\n" +
            "$b=New-Object Text.StringBuilder; $i=0; $s=$false\n" +
            "while($i -lt $t.Length){ $n=$t.IndexOf([char]10,$i); $j=$(if($n -lt 0){$t.Length}else{$n+1}); $r=$t.Substring($i,$j-$i); $l=$r.TrimEnd([char]13,[char]10); $i=$j; if(-not $s -and $l.StartsWith('# >>> YUMRAM ad and tracker blocking')){ $s=$true; continue }; if($s){ if($l.StartsWith('# <<< YUMRAM ad and tracker blocking')){ $s=$false; continue }; if($l -match '^(0\\.0\\.0\\.0[ \\t]+\\S+|#.*)$'){ continue }; $s=$false }; [void]$b.Append($r) }\n" +
            "$x=$e.GetBytes($b.ToString())\n" +
            "for(;;){ $cw++; try{ [IO.File]::WriteAllBytes($h,$x); break }catch [System.IO.IOException]{ if($cw -ge 20){ throw }; Start-Sleep -Milliseconds 500 } }\n" +
            "for($k=1;;$k++){ try{ $raw=[IO.File]::ReadAllBytes($h); break }catch [System.IO.IOException]{ if($k -ge 20){ throw }; Start-Sleep -Milliseconds 500 } }\n" +
            "if($e.GetString($raw).Contains('" + HostsBlockStart + "')){ return (Done 3 'still there' 'The block was still in the file after writing.') }\n" +
            "try{ Clear-DnsClientCache | Out-Null }catch{}\n" +
            "return (Done 0 'removed' '')\n" +
            "}catch{ $m=$_.Exception; while($m.InnerException){ $m=$m.InnerException }; return (Done 1 'failed' $m.Message) }\n" +
            "}\n";
    }

    // The hosts removal on its own, run once: its exit code is the function's.
    internal static string HostsBlockScript(string hostsPath, string resultFile)
    {
        return "$ErrorActionPreference='Stop'\n" + ResultLineFunction + HostsBlockFunction(hostsPath, resultFile) + "exit ([int]@(Invoke-YumHostsRemoval)[-1])\n";
    }

    // 5.28.9 (F4, CEO ruling): the ONE administrator script of the uninstall. It reads nothing from its command line:
    // taskPart and vpnPart are PowerShell the launcher built from fixed paths (null = that part is not needed), the
    // hosts part works on hostsPath only (empty = the real hosts file). Each part runs in its own try, so a failed part
    // does not stop the others, and writes one line to resultFile:
    //   "<time> | task|vpn | exit <0|1> | removed|failed | <error text or empty>"
    //   "<time> | hosts | exit <0-3> | tries <n> | <error text or empty>"
    // The hosts part writes its own line per try to hostsResultFile (format at HostsResultName) and is run a second time,
    // HostsRetryDelayMs later, when a try ends with exit 1 or 3. The step's exit code is the hosts part's last one (0
    // when there is no hosts part). Order: task, hosts, VPN (stopping services can take longest).
    internal static string UninstallAdminScript(string taskPart, string vpnPart, bool hostsPart, string hostsPath, string hostsResultFile, string resultFile)
    {
        var s = new System.Text.StringBuilder();
        s.Append("$ErrorActionPreference='Stop'\n");
        s.Append(ResultLineFunction);
        s.Append("$ar=" + PsQuote(resultFile) + "; $hc=0\n");
        s.Append("function Note([string]$part,[int]$c,[string]$what,[string]$err){ Add-YumResultLine $ar ('{0:yyyy-MM-dd HH:mm:ss} | {1} | exit {2} | {3} | {4}' -f (Get-Date),$part,$c,$what,(($err -replace '[\\r\\n]+',' ').Trim())) }\n");
        if (taskPart != null) s.Append(AdminPart("task", taskPart));
        if (hostsPart)
        {
            s.Append(HostsBlockFunction(hostsPath, hostsResultFile));
            s.Append("$hc=-1; $ht=0\n");
            s.Append("try{ while($ht -lt " + HostsTries + "){ $ht++; $hc=[int]@(Invoke-YumHostsRemoval)[-1]; if($hc -ne 1 -and $hc -ne 3){ break }; if($ht -lt " + HostsTries + "){ Start-Sleep -Milliseconds " + HostsRetryDelayMs + " } }; Note 'hosts' $hc ('tries '+$ht) '' }catch{ $hc=1; Note 'hosts' 1 ('tries '+$ht) $_.Exception.Message }\n");
        }
        if (vpnPart != null) s.Append(AdminPart("vpn", vpnPart));
        s.Append("exit $hc\n");
        return s.ToString();
    }

    // One part of the administrator script: its own scope, output dropped, a throw = failed.
    static string AdminPart(string name, string code)
    {
        return "try{ & {\n" + code + "\n} | Out-Null; Note '" + name + "' 0 'removed' '' }catch{ Note '" + name + "' 1 'failed' $_.Exception.Message }\n";
    }
    // The uninstaller's own short record (the YUMRAM folder and its log are gone by the end): %TEMP%\YUMRAM-uninstall.log.
    static void UninstallLog(string line)
    {
        try { File.AppendAllText(Path.Combine(Path.GetTempPath(), "YUMRAM-uninstall.log"), "[" + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + "] " + line + Environment.NewLine); } catch { }
    }

    // 5.28.4 (#25): apps set to "Start later" were switched off in Windows' startup list and opened by YUMRAM - with
    // YUMRAM gone nobody would open them, so they go back exactly as Windows had them (the StartupApproved bytes saved in
    // delayed-start.json, or no value). Only this user's entries (HKCU); all-users entries need administrator.
    static void RestoreDelayedApps(string root)
    {
        foreach (string name in new[] { "delayed-start.json", "delayed-start.json.bak" })
        {
            string text;
            try { string f = Path.Combine(root, name); if (!File.Exists(f)) continue; text = File.ReadAllText(f); } catch { continue; }
            var objs = JsonText.Objects(text);   // 5.29.3: also when a command or name holds a brace
            if (objs.Count == 0 && text.Trim().Length > 2) continue;   // unreadable: try the backup
            foreach (System.Text.RegularExpressions.Match o in objs)
            {
                try
                {
                    string key = JsonField(o.Value, "Key"); if (key == null) continue;
                    string[] p = key.Split(new[] { '|' }, 3);
                    string hive = JsonField(o.Value, "HiveName") ?? p[0], approved = JsonField(o.Value, "ApprovedKey") ?? (p.Length > 1 ? p[1] : null), val = JsonField(o.Value, "Name") ?? (p.Length > 2 ? p[2] : null);
                    if (hive != "HKCU" || string.IsNullOrEmpty(approved) || string.IsNullOrEmpty(val) || approved == "StoreTask" || approved == "ScheduledTask") continue;
                    string prev = JsonField(o.Value, "PrevApproved");
                    using (var k = Microsoft.Win32.Registry.CurrentUser.CreateSubKey(@"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\" + approved))
                    {
                        byte[] b = null; try { if (!string.IsNullOrEmpty(prev)) b = Convert.FromBase64String(prev); } catch { }
                        if (b != null && b.Length > 0 && b[0] != 3) k.SetValue(val, b, Microsoft.Win32.RegistryValueKind.Binary);
                        else if (prev != null && prev.Length == 0) k.DeleteValue(val, false);
                        else { var on = new byte[12]; on[0] = 2; k.SetValue(val, on, Microsoft.Win32.RegistryValueKind.Binary); }
                    }
                }
                catch { }
            }
            return;
        }
    }
    static string JsonField(string obj, string field)
    {
        var m = System.Text.RegularExpressions.Regex.Match(obj, "\"" + field + "\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"");
        if (!m.Success) return null;
        try { return System.Text.RegularExpressions.Regex.Unescape(m.Groups[1].Value); } catch { return m.Groups[1].Value; }
    }

    // Everything a YUMRAM install contains or creates (release package + runtime data). Nothing else is deleted.
    // 5.27.8 (audit): every data file and folder YUMRAM writes next to itself (Tests\UninstallListTest.ps1 fails when a new
    // one is missing here), plus the themed icons (icon-<colour>.ico).
    // 5.28.6 (GitHub #39): + threat-db.previous / threat-db.new (Core\ClamAv.ps1 builds them as $d+'.previous'), kept damaged
    // settings (config.damaged-<time>.json), unfinished saves (*.tmp), CPU profile tests, the rollback note and the
    // damaged-settings notice - the YUMRAM folder was never removed because of them.
    // 5.29.3: only folders whose name nobody else would use go whole. The program folders go by Launcher\program-files.txt, and
    // Runtime, diagnostics and *.tmp by the names YUMRAM gives its files there (OwnFolder below).
    static readonly string[] OwnDirs = { ".previous", "cpu-bench",
        "threat-db", "clamav", "uninstall-backups", "scan-quarantine", ".previous-new", "threat-db.previous", "threat-db.new",
        "Game shortcuts" };   // 5.28.7: kept originals of swapped game shortcuts - put back by RemoveGameShortcuts first
    static readonly string[] OwnFiles = { "VERSION", "README.md", "CHANGELOG.md", "LICENSE", "YUMRAM.exe.old", "YUMRAM.exe.new", "update-unfinished.txt", "update-rollback.json", "config-reset-notice.txt", "cli-request.json", "cli-result.json", "cli-result.json.tmp", "app-update-holds.json", "app-update-known.json", "app-update-history.json", "app-update-auto.json",
        "warp-device.dat", "warp-forget.dat", "wireguard-tunnels.json", "vpn-state.json", "uninstall-history.txt", "uninstall-last.txt",
        "disk-cleanup-last.txt", "disk-usage-last.json", "health-known.json", "health-last.json", "last-yumram-scan.txt", "update-attempts.json", "update-trusted.json", "virustotal-cache.json",
        "last-scan.txt", "last-update.txt", "scan-list.txt", "scan-request.txt", "shred-request.txt", "play-request.txt", "game-launches.json", "program-info-cache.json",
        "defender-boost-undo.json", "delayed-start.json", "dns-undo.json", "dns-undo-more.json", "game-sessions.json", "game-session-running.json", "game-power.json", "game-cpu-profiles.json", "game-cpu-state.json", "install-choices.json",
        "ready-after-signin.json", "startup-impact.json", "delayed-start.json.tmp", "delayed-start.json.bak", "delayed-start-session.txt", "scan-clean.bin", "scan-clean.bin.tmp", "ransom-paused.txt", "ransom-paused.txt.tmp",
        "config.json", "state.json", "stats.json", "history.json", "cpu-balance.json", "reclaim-learning.json", "intelligence-db.json",
        "manual-organizations.json", "research-cache.json", "research-history.json", "research-status.json",
        "research-live-results.json", "research-live-results.tmp", "YUMRAM.log", "YUMRAM.old.log", "start-step-window.txt", "start-step-worker.txt", "Research-Diagnostics.log",
        "YUMRAM-app-startup.log", "YUMRAM-app-startup-error.log", "YUMRAM-startup.log", "YUMRAM-launcher.log",
        "cpu-knowledge.json", "cpu-community.json", "windows-bloat-undo.json", "windows-bloat-history.json" };

    static string ShortcutTarget(string lnk)
    {
        object sh = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell"));
        object sc = sh.GetType().InvokeMember("CreateShortcut", System.Reflection.BindingFlags.InvokeMethod, null, sh, new object[] { lnk });
        return (string)sc.GetType().InvokeMember("TargetPath", System.Reflection.BindingFlags.GetProperty, null, sc, null);
    }

    static bool PointsInto(string path, string dir)
    {
        if (string.IsNullOrEmpty(path)) return false;
        try { return Path.GetFullPath(path).StartsWith(dir + "\\", StringComparison.OrdinalIgnoreCase); } catch { return false; }
    }

    static void Log(string root, string line)
    {
        try { File.AppendAllText(Path.Combine(root, "YUMRAM.log"), "[" + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss.fff") + "] " + line + Environment.NewLine); } catch { }
    }
}

// 5.29.3: which files next to YUMRAM.exe are YUMRAM's own, for a folder that also holds other things (Downloads, a tools drive).
// Tests\UninstallSharedFolderTest.ps1 compiles this class by itself.
internal static class OwnFolder
{
    static readonly string[] OwnFilePatterns = { "icon-*.ico", "config.damaged-*.json", "cpu-profile-test-*.json", "research-live-results*.tmp" };
    static readonly string[] Parts = { @"diagnostics\diag-*", @"Runtime\research-queue-*.json", @"Runtime\research-config-*.json", @"Runtime\Research-Diagnostics.log", @"Runtime\TypeCache\Yum*-????????????????.dll", @"Runtime\TypeCache\Yum*-????????????????.dll.*.tmp" };
    const string UpdateFolders = @"Runtime\Updates";   // YUMRAM-update-<version>... inside

    // Names that other programs use as well, and what always stands in YUMRAM's file of that name.
    static readonly string[][] Marks = { new[] { "config.json", "\"UIRefreshIntervalSeconds\"" }, new[] { "stats.json", "\"TodayGB\"" }, new[] { "history.json", "{\"T\":\"20" }, new[] { "state.json", "\"Services\"" } };
    static bool Mine(string root, string name, bool alone)
    {
        if (name.EndsWith(".md", StringComparison.Ordinal)) return Says(Path.Combine(root, name), "YUMRAM");
        if (!alone) foreach (string[] m in Marks) if (m[0] == name) return !File.Exists(Path.Combine(root, name)) || Says(Path.Combine(root, name), m[1]);
        return true;
    }

    // alone: nothing but YUMRAM's things are next to YUMRAM.exe (Only), so its settings go also when they are damaged.
    internal static void RemoveFiles(string root, string[] files, bool alone)
    {
        foreach (string f in files)
        {
            if (f == "LICENSE" || !Mine(root, f, alone)) continue;
            Delete(Path.Combine(root, f)); Delete(Path.Combine(root, f + ".tmp"));
            DeleteAll(root, f + "~RF*.TMP");   // Windows' own name for a save that was cut off
        }
        foreach (string p in OwnFilePatterns) DeleteAll(root, p);
        foreach (string p in Parts) { string d = Path.Combine(root, Path.GetDirectoryName(p)); if (!IsLink(d) && !IsLink(Path.Combine(root, p.Substring(0, p.IndexOf('\\'))))) DeleteAll(d, Path.GetFileName(p)); }
        string updates = Path.Combine(root, UpdateFolders);
        if (!IsLink(Path.GetDirectoryName(updates)) && !IsLink(updates))
        {
            try { foreach (string d in Directory.GetDirectories(updates, "YUMRAM-update-*")) { try { Directory.Delete(d, true); } catch { } } } catch { }
            DeleteAll(updates, "YUMRAM-*");
        }
        foreach (string d in new[] { updates, Path.Combine(root, @"Runtime\TypeCache"), Path.Combine(root, "Runtime"), Path.Combine(root, "diagnostics") }) { try { if (!IsLink(d)) Directory.Delete(d, false); } catch { } }   // only an empty one goes
        // The licence text names no program, so it could be another one's. It goes when nothing but YUMRAM.exe is left beside it.
        try { if (Array.TrueForAll(Directory.GetFileSystemEntries(root), p => Is(p, "LICENSE") || Is(p, "YUMRAM.exe"))) Delete(Path.Combine(root, "LICENSE")); } catch { }
    }

    // Every file in YUMRAM's folder is one of two kinds: YUMRAM's own, or somebody else's. A folder that isn't YUMRAM's counts as
    // one and isn't looked into. In neither list: YUMRAM.exe, which goes last, and the licence text (see RemoveFiles).
    // clam: YUMRAM's files in the folder "clamav". after: the kept game shortcuts are back on the desktop; what is still there
    // couldn't be put back and stays.
    internal static void Sort(string root, HashSet<string> brought, ICollection<string> clam, string[] programDirs, string[] ownDirs, string[] files, bool alone, bool after, List<string> own, List<string> other)
    {
        string[] all; try { all = Directory.GetFileSystemEntries(root); } catch { return; }
        var clamSet = new HashSet<string>(clam, StringComparer.OrdinalIgnoreCase);
        foreach (string p in all)
        {
            string name = Path.GetFileName(p);
            if (!Directory.Exists(p))
            {
                if (Is(p, "YUMRAM.exe") || Is(p, "LICENSE")) continue;
                (TopFile(root, name, files, alone) ? own : other).Add(name);
            }
            else if (IsLink(p)) other.Add(name);
            else if (Has(programDirs, name)) Walk(root, name, f => brought == null || brought.Contains(f), own, other);
            else if (Is(p, "Runtime") || Is(p, "diagnostics")) Walk(root, name, IsPart, own, other);
            else if (Is(p, "clamav")) Walk(root, name, f => clamSet.Contains(f), own, other);
            else if (Is(p, "Game shortcuts")) Walk(root, name, f => !after, own, other);
            else if (Has(ownDirs, name)) Walk(root, name, f => true, own, other);
            else other.Add(name);
        }
    }
    static void Walk(string root, string dir, Func<string, bool> mine, List<string> own, List<string> other)
    {
        try
        {
            string full = Path.Combine(root, dir);
            foreach (string f in Directory.GetFiles(full)) { string rel = Path.Combine(dir, Path.GetFileName(f)); (mine(rel) ? own : other).Add(rel); }
            foreach (string d in Directory.GetDirectories(full)) { string rel = Path.Combine(dir, Path.GetFileName(d)); if (IsLink(d)) other.Add(rel); else Walk(root, rel, mine, own, other); }
        }
        catch { other.Add(dir); }   // can't be looked into: nothing in it is deleted by its name, so it stays
    }
    static bool TopFile(string root, string name, string[] files, bool alone)
    {
        foreach (string f in files)
            if (string.Equals(name, f, StringComparison.OrdinalIgnoreCase) || string.Equals(name, f + ".tmp", StringComparison.OrdinalIgnoreCase) || Like(name, f + "~RF*.TMP")) return Mine(root, f, alone);
        return Array.Exists(OwnFilePatterns, p => Like(name, p));
    }
    static bool IsPart(string rel)
    {
        foreach (string p in Parts) if (string.Equals(Path.GetDirectoryName(rel), Path.GetDirectoryName(p), StringComparison.OrdinalIgnoreCase) && Like(Path.GetFileName(rel), Path.GetFileName(p))) return true;
        return Like(rel, UpdateFolders + @"\YUMRAM-update-*\*") || (string.Equals(Path.GetDirectoryName(rel), UpdateFolders, StringComparison.OrdinalIgnoreCase) && Like(Path.GetFileName(rel), "YUMRAM-*"));
    }
    static bool Like(string name, string pattern)
    {
        return System.Text.RegularExpressions.Regex.IsMatch(name, @"\A" + System.Text.RegularExpressions.Regex.Escape(pattern).Replace(@"\*", ".*").Replace(@"\?", ".") + @"\z", System.Text.RegularExpressions.RegexOptions.IgnoreCase | System.Text.RegularExpressions.RegexOptions.Singleline);
    }
    static bool Has(string[] names, string name) { return Array.Exists(names, n => string.Equals(n, name, StringComparison.OrdinalIgnoreCase)); }

    // What the uninstaller says (WORDS-LOST-FILES-QA).
    internal static string Question(List<string> other, string folder) { return other.Count == 0 ? "" : "\n\nOther files in this folder stay: " + folder; }
    internal static string Ending(List<string> own, List<string> other, string folder, string log)
    {
        if (own.Count > 0)
        {
            string names = string.Join("\n", own.GetRange(0, Math.Min(5, own.Count)).ToArray()) + (own.Count > 5 ? "\nand " + (own.Count - 5) + " more" : "");
            return "YUMRAM isn't fully removed. These files couldn't be deleted:\n" + names + "\n\nThey're in " + folder + ". Restart your PC, then you can delete these files yourself. The full list is in " + log + ".";
        }
        return "YUMRAM has been removed." + (other.Count > 0 ? " Other files were in its folder, and YUMRAM left them there:\n" + folder : "");
    }
    internal static string LogLine(List<string> own, List<string> other, string folder)
    {
        if (own.Count > 0) return "YUMRAM isn't fully removed. Still there: " + string.Join("; ", own.ConvertAll(f => Path.Combine(folder, f)).ToArray());
        return "YUMRAM was removed." + (other.Count > 0 ? " Other files were left in " + folder + "." : "");
    }

    // True when everything next to YUMRAM.exe is YUMRAM's.
    internal static bool Only(string root, string[] programDirs, string[] ownDirs, string[] files)
    {
        try
        {
            var known = new HashSet<string>(files, StringComparer.OrdinalIgnoreCase) { "YUMRAM.exe", "Runtime", "diagnostics", "dist" };
            known.UnionWith(programDirs); known.UnionWith(ownDirs);
            foreach (string f in files)
            {
                known.Add(f + ".tmp");
                foreach (string t in Directory.GetFiles(root, f + "~RF*.TMP")) known.Add(Path.GetFileName(t));   // 5.29.3: what a cut-off save of one of them leaves, as RemoveFiles and Sort know it
            }
            foreach (string p in OwnFilePatterns) foreach (string f in Directory.GetFiles(root, p)) known.Add(Path.GetFileName(f));
            return Array.TrueForAll(Directory.GetFileSystemEntries(root), p => known.Contains(Path.GetFileName(p)));
        }
        catch { return false; }
    }

    static bool Is(string path, string name) { return string.Equals(Path.GetFileName(path), name, StringComparison.OrdinalIgnoreCase); }
    static bool IsLink(string dir) { try { return (File.GetAttributes(dir) & FileAttributes.ReparsePoint) != 0; } catch { return false; } }
    static bool Says(string file, string what) { try { return File.ReadAllText(file).IndexOf(what, StringComparison.Ordinal) >= 0; } catch { return false; } }
    static void Delete(string file) { try { if (File.Exists(file)) File.Delete(file); } catch { } }
    static void DeleteAll(string dir, string pattern) { try { foreach (string f in Directory.GetFiles(dir, pattern)) Delete(f); } catch { } }
}

// 5.29.3 (Q-087): programs the ransomware guard has paused (Core\RansomGuard.cs writes ransom-paused.txt, one line each:
// "pid|starttime|0|sha256|fileid|how|reason|file|exepath"). Uninstalling used to delete that note and leave the program frozen.
// Tests\UninstallPausedTest.ps1 compiles this class by itself.
internal static class PausedPrograms
{
    internal sealed class Item { public int Pid; public long Start; public string Path = "", Line = ""; }

    internal const string KeptText = "Nothing was removed, and the program is still paused.\n\nOpen YUMRAM again: it asks about the program. Or restart the PC, which closes the program. Then run the uninstall again.";

    internal const string CantReadText = "Nothing was removed. YUMRAM's note about programs the ransomware guard has paused can't be read, so the uninstaller can't tell whether a program is still paused.\n\nRestart the PC (choose Restart, not Shut down) and run the uninstall again. A restart closes every paused program.";

    [System.Runtime.InteropServices.DllImport("kernel32.dll")] static extern ulong GetTickCount64();
    [System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr OpenProcess(int access, bool inherit, int pid);
    [System.Runtime.InteropServices.DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [System.Runtime.InteropServices.DllImport("kernel32.dll")] static extern bool GetProcessTimes(IntPtr h, out long created, out long exited, out long kernel, out long user);
    [System.Runtime.InteropServices.DllImport("kernel32.dll")] static extern bool TerminateProcess(IntPtr h, uint code);
    [System.Runtime.InteropServices.DllImport("ntdll.dll")] static extern int NtResumeProcess(IntPtr h);

    static string FileOf(string root) { return System.IO.Path.Combine(root, "ransom-paused.txt"); }

    // Acts only when the number still belongs to the same program (same start time), on that same handle.
    static bool OnSame(Item i, int access, Func<IntPtr, bool> act)
    {
        if (i.Pid <= 4 || i.Start == 0) return false;
        IntPtr h = OpenProcess(access | 0x1000, false, i.Pid);
        if (h == IntPtr.Zero) return false;
        try { long c, e, k, u; return GetProcessTimes(h, out c, out e, out k, out u) && c == i.Start && act(h); }
        finally { CloseHandle(h); }
    }

    // A note that is there but can't be read is not "nothing paused" (QA). One written before Windows started is: a restart ended
    // every program in it, so nobody is kept from uninstalling for good.
    internal static bool CantRead(string root)
    {
        for (int t = 0; ; t++)
        {
            try { File.ReadAllLines(FileOf(root)); return false; }
            catch (FileNotFoundException) { return false; }
            catch (DirectoryNotFoundException) { return false; }
            catch { if (t < 4) { System.Threading.Thread.Sleep(250); continue; } }   // YUMRAM may be writing it
            try { DateTime w = File.GetLastWriteTimeUtc(FileOf(root)); return w.Year < 2000 || w > DateTime.UtcNow.AddMilliseconds(-(double)GetTickCount64()); } catch { return true; }
        }
    }

    // Programs in the note that are still open. One Windows won't let us look at counts when its name still fits.
    internal static List<Item> Read(string root)
    {
        var list = new List<Item>();
        string[] lines;
        try { if (!File.Exists(FileOf(root))) return list; lines = File.ReadAllLines(FileOf(root)); } catch { return list; }
        foreach (string line in lines)
        {
            string[] p = line.Split('|'); var i = new Item(); i.Line = line;
            if (p.Length < 2 || !int.TryParse(p[0], out i.Pid) || !long.TryParse(p[1], out i.Start)) continue;
            if (p.Length >= 9) i.Path = p[8];
            string name = null; try { using (var pr = Process.GetProcessById(i.Pid)) { if (!HasEnded(pr)) name = pr.ProcessName; } } catch { }
            if (name == null) continue;
            bool same = OnSame(i, 0, h => true);
            if (!same)
            {
                IntPtr h = OpenProcess(0x1000, false, i.Pid);
                if (h != IntPtr.Zero) { CloseHandle(h); continue; }   // readable, and another program: the paused one is gone
                if (!string.Equals(name, System.IO.Path.GetFileNameWithoutExtension(i.Path), StringComparison.OrdinalIgnoreCase)) continue;
            }
            if (i.Path.Length == 0) i.Path = name;
            list.Add(i);
        }
        return list;
    }
    static bool HasEnded(Process p) { try { return p.HasExited; } catch { return false; } }

    internal static string Question(Item i)
    {
        return "YUMRAM paused this program because it acted like ransomware, and it is still paused:\n\n" + i.Path +
            "\n\nPlease decide before YUMRAM is removed. Afterwards nothing could wake it up." +
            "\n\nYes: end it. What isn't saved in it is lost. Its file stays on this PC." +
            "\nNo: it is yours - let it carry on." +
            "\nCancel: keep YUMRAM and decide later.";
    }

    // Asks about each one ('E' end, 'R' let it carry on, anything else: keep YUMRAM). True = none is paused any more.
    internal static bool Settle(string root, Func<Item, char> ask, out string problem)
    {
        problem = "";
        if (CantRead(root)) { problem = CantReadText; return false; }
        foreach (var i in Read(root))
        {
            char a = ask(i);
            if (a != 'E' && a != 'R') return false;
            bool ok = a == 'E' ? OnSame(i, 0x0001, h => TerminateProcess(h, 1)) : OnSame(i, 0x0800, h => NtResumeProcess(h) == 0);
            if (!ok && (CantRead(root) || Read(root).Exists(x => x.Line == i.Line)))   // it may simply have closed while the question was open
            {
                problem = (a == 'E' ? "Windows did not let the uninstaller end this program:\n\n" : "Windows did not let the uninstaller wake this program up:\n\n") + i.Path;
                return false;
            }
            Forget(root, i.Line);
        }
        return true;
    }

    // Only the answered one leaves the note, so YUMRAM still asks about the others when the uninstall stops here.
    static void Forget(string root, string line)
    {
        try
        {
            var left = new List<string>(File.ReadAllLines(FileOf(root))); left.Remove(line);
            if (left.Count == 0) File.Delete(FileOf(root)); else File.WriteAllLines(FileOf(root), left.ToArray());
        }
        catch { }
    }
}

// 5.29.3 (Q-083): what an uninstall deletes for good and the user may still want - files in quarantine, and the backups of
// registry entries, tasks and startup entries that YUMRAM's leftover search removed (.reg and .xml, usable without YUMRAM).
// Tests\UninstallSaysTest.ps1 compiles this class by itself.
internal static class UninstallKeepsake
{
    static int Count(string dir, params string[] patterns)
    {
        int n = 0;
        try { if (Directory.Exists(dir)) foreach (string x in patterns) n += Directory.GetFiles(dir, x, SearchOption.AllDirectories).Length; } catch { n = Math.Max(n, 1); }   // unreadable: say it rather than not
        return n;
    }
    static string QuarantineDir(string root) { return Path.Combine(root, @"clamav\quarantine"); }
    static string BackupDir(string root) { return Path.Combine(root, "uninstall-backups"); }
    internal static int Quarantined(string root) { return Count(QuarantineDir(root), "*.quarantine"); }
    internal static int Backups(string root) { return Count(BackupDir(root), "*.reg", "*.xml"); }

    // Added to the question before anything is removed; empty when there is nothing to lose.
    internal static string Note(string root)
    {
        int q = Quarantined(root), b = Backups(root); string s = "";
        if (q > 0) s += "\n\n" + (q == 1 ? "1 file in YUMRAM's quarantine is" : q + " files in YUMRAM's quarantine are") + " deleted for good. If you still need " + (q == 1 ? "it" : "one") + ", choose No and put it back on YUMRAM's Security page first.";
        if (b > 0) s += "\n\n" + (b == 1 ? "1 backup" : b + " backups") + " of registry, task and startup entries that YUMRAM removed with other programs " + (b == 1 ? "is" : "are") + " deleted for good. To keep " + (b == 1 ? "it" : "them") + ", choose No and copy this folder first:\n" + BackupDir(root);
        return s;
    }

    internal static string KeptNote(string root)
    {
        string s = "";
        if (Quarantined(root) > 0) s += " " + QuarantineDir(root);
        if (Backups(root) > 0) s += " " + BackupDir(root);
        return s.Length == 0 ? "" : "Kept, because a quiet uninstall can't ask (delete them yourself if you don't need them):" + s;
    }

    // 5.29.3 (Q-048): DNS servers chosen in YUMRAM keep working without it, but the note of what was there before goes with
    // YUMRAM. So it is said, with what was there, while Undo is still possible. quiet: the line for the record. "" = no change.
    internal static string DnsNote(string root, bool quiet)
    {
        string list = "";
        try
        {
            string notes = "";   // the oldest change, then the others (Core\Dns.ps1 Save-YumDnsUndoList)
            foreach (string n in new[] { "dns-undo.json", "dns-undo-more.json" }) { string p = Path.Combine(root, n); if (File.Exists(p)) notes += File.ReadAllText(p) + "\n"; }
            foreach (System.Text.RegularExpressions.Match o in JsonText.Objects(notes))
            {
                var a = System.Text.RegularExpressions.Regex.Match(o.Value, @"""Alias""\s*:\s*""((?:[^""\\]|\\.)*)""");
                if (!a.Success) continue;
                string was = "";
                if (System.Text.RegularExpressions.Regex.IsMatch(o.Value, @"""Static""\s*:\s*true"))
                    foreach (System.Text.RegularExpressions.Match s in System.Text.RegularExpressions.Regex.Matches(System.Text.RegularExpressions.Regex.Match(o.Value, @"""Servers""\s*:\s*\[([^\]]*)\]").Groups[1].Value, @"""([0-9A-Fa-f.:]+)""")) was += (was.Length > 0 ? ", " : "") + s.Groups[1].Value;
                list += (list.Length > 0 ? "; " : "") + System.Text.RegularExpressions.Regex.Unescape(a.Groups[1].Value) + " (before: " + (was.Length > 0 ? was : "automatic, from your router") + ")";
            }
        }
        catch { }
        if (list.Length == 0) return "";
        if (quiet) return "The DNS servers chosen in YUMRAM stay in use: " + list + ". To go back, change them in Windows' network settings.";
        return "\n\nThe DNS servers you chose in YUMRAM stay in use: " + list + ". To go back, choose No, open YUMRAM > Security, select the DNS line and press \"Undo the DNS change\" first.";
    }

    // 5.29.3: the files in "clamav" that YUMRAM put there: the quarantine, two small records and, from before 5.27.8, a whole
    // ClamAV, which the settings file YUMRAM wrote for it points to. Somebody's own ClamAV can lie in a folder of that name too.
    internal static System.Collections.Generic.List<string> ClamFiles(string root)
    {
        var l = new System.Collections.Generic.List<string>(); string p = Path.Combine(root, "clamav");
        try
        {
            if (!Directory.Exists(p) || IsLink(p)) return l;
            foreach (string x in new[] { "*.quarantine", "index.json*" }) Add(l, root, Path.Combine(p, "quarantine"), x, false);
            foreach (string x in new[] { "last-scan.txt", "state.json", "state.json.tmp" }) Add(l, root, p, x, false);
            if (OldClam(p)) { Add(l, root, p, "freshclam.conf", false); Add(l, root, Path.Combine(p, "engine"), "*", true); Add(l, root, Path.Combine(p, "database"), "*", true); }
        }
        catch { }
        return l;
    }
    static bool OldClam(string clamav) { try { string f = Path.Combine(clamav, "freshclam.conf"); return File.Exists(f) && File.ReadAllText(f).IndexOf("clamav\\database\"", StringComparison.OrdinalIgnoreCase) >= 0; } catch { return false; } }
    static void Add(System.Collections.Generic.List<string> l, string root, string dir, string pattern, bool deep)
    {
        if (!Directory.Exists(dir) || IsLink(dir)) return;
        foreach (string f in Directory.GetFiles(dir, pattern)) l.Add(f.Substring(root.TrimEnd('\\').Length + 1));
        if (deep) foreach (string d in Directory.GetDirectories(dir)) Add(l, root, d, pattern, true);
    }
    static bool IsLink(string dir) { try { return (File.GetAttributes(dir) & FileAttributes.ReparsePoint) != 0; } catch { return true; } }
    // Only empty folders go, the deepest first.
    static void Prune(string dir)
    {
        try { if (!Directory.Exists(dir) || IsLink(dir)) return; foreach (string d in Directory.GetDirectories(dir)) Prune(d); Directory.Delete(dir, false); } catch { }
    }

    // Deletes one of YUMRAM's own folders. keep: leave quarantined files and backups where they are.
    internal static void DeleteFolder(string root, string name, bool keep)
    {
        try
        {
            string p = Path.Combine(root, name);
            if (!Directory.Exists(p)) return;
            if (keep && name == "uninstall-backups" && Backups(root) > 0) return;
            if (name == "clamav")
            {
                bool leave = keep && Quarantined(root) > 0, old = OldClam(p); if (IsLink(p)) return;
                foreach (string f in ClamFiles(root)) { if (!(leave && f.StartsWith(@"clamav\quarantine\", StringComparison.OrdinalIgnoreCase))) { try { File.Delete(Path.Combine(root, f)); } catch { } } }
                if (old) { Prune(Path.Combine(p, "engine")); Prune(Path.Combine(p, "database")); }
                foreach (string d in new[] { Path.Combine(p, "quarantine"), p }) { try { Directory.Delete(d, false); } catch { } }   // only when empty
                return;
            }
            if (name == "Game shortcuts") { Prune(p); return; }   // the kept shortcuts are back on the desktop; one that isn't stays
            Directory.Delete(p, true);
        }
        catch { }
    }
}

// The single records in one of YUMRAM's own JSON lists. A brace inside quotes belongs to the text: the first pattern stopped
// at it, so an app with one in its command was skipped and stayed off after the uninstall (5.29.3).
internal static class JsonText
{
    internal static System.Text.RegularExpressions.MatchCollection Objects(string text)
    {
        return System.Text.RegularExpressions.Regex.Matches(text, @"\{(?:""(?:[^""\\]|\\.)*""|[^{}""])*\}");
    }
}
