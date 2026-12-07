// Copyright (C) 2026 BMJ Software
// YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
// 5.27.9 (user: "upgrade our antivirus to professional grade"): YUMRAM's ransomware guard - the behaviour layer the paid
// suites sell (decoy files, as Sophos CryptoGuard, Bitdefender and Malwarebytes Anti-Ransomware use). Hidden decoy files
// sit in the folders ransomware goes for first. Nothing a person does touches them; ransomware locks every file it finds.
// When a decoy is changed, renamed or copied to a locked version - or many files are renamed to one new extension within
// seconds - the guard finds the program doing it (who holds the file, else who is writing the most right now), pauses it,
// and reports it so YUMRAM can ask you: end it and quarantine it, or let it carry on. Deleting a decoy is not an alarm
// (you may tidy up); it just comes back. Windows' own core processes and YUMRAM itself are never paused.
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

namespace YumScan
{
    public class RansomIncident
    {
        public DateTime Time; public string Reason = ""; public string File = ""; public int Pid; public string Name = "";
        public string ExePath = ""; public bool Paused; public string How = "";
    }

    public class RansomGuard : IDisposable
    {
        public static readonly string[] DecoyNames = { "!YUMRAM guard - do not open.docx", "!YUMRAM guard - do not open.xlsx", "!YUMRAM guard - do not open.jpg" };
        public readonly ConcurrentQueue<RansomIncident> Incidents = new ConcurrentQueue<RansomIncident>();
        public readonly List<string> Decoys = new List<string>();
        public int RenameBurst = 12;            // files renamed to one new extension ...
        public double RenameWindowSeconds = 10; // ... within this many seconds
        public int MinWrites = 8;               // the busiest writer needs at least this many writes in the sample to be paused
        public bool Running { get { return watchers.Count > 0; } }
        public int IncidentCount;
        readonly List<FileSystemWatcher> watchers = new List<FileSystemWatcher>();
        readonly HashSet<string> decoySet = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        readonly object gate = new object();
        readonly Dictionary<string, Queue<DateTime>> renames = new Dictionary<string, Queue<DateTime>>(StringComparer.OrdinalIgnoreCase);
        DateTime lastIncident = DateTime.MinValue;
        int busy;
        Semaphore mutex; bool ownsMutex;   // a semaphore, not a mutex: a mutex lets the same thread in twice
        readonly int self = Process.GetCurrentProcess().Id;

        // ---- decoys
        public static byte[] DecoyBytes(string name)
        {
            // Fixed content per name: a short text header, then 64 KB that looks like document data. Ransomware skips files
            // that are tiny; a fixed pattern lets the guard tell "really changed" from Windows touching the date.
            var b = new byte[65536];
            byte[] head = Encoding.ASCII.GetBytes("YUMRAM ransomware guard decoy. Do not open, move or edit. It is safe to delete: YUMRAM puts it back.\r\n");
            Array.Copy(head, b, head.Length);
            uint x = 2166136261; foreach (char ch in name.ToLowerInvariant()) { x = (x ^ ch) * 16777619; }
            for (int i = head.Length; i < b.Length; i++) { x ^= x << 13; x ^= x >> 17; x ^= x << 5; b[i] = (byte)x; }
            return b;
        }

        public static bool IsIntact(string path)
        {
            // Read alongside whoever has it open (ransomware writes with the file open). Locked so nobody else may read:
            // 1 = intact, 0 = changed, -1 = locked (see CheckDecoy).
            return ReadDecoy(path) == 1;
        }

        static int ReadDecoy(string path)
        {
            try
            {
                if (!System.IO.File.Exists(path)) return 0;
                byte[] want = DecoyBytes(Path.GetFileName(path));
                using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                {
                    if (fs.Length != want.Length) return 0;
                    var have = new byte[want.Length]; int got = 0, n;
                    while (got < have.Length && (n = fs.Read(have, got, have.Length - got)) > 0) got += n;
                    if (got != want.Length) return 0;
                    for (int i = 0; i < want.Length; i++) if (have[i] != want[i]) return 0;
                    return 1;
                }
            }
            catch (FileNotFoundException) { return 0; }
            catch (IOException) { return -1; }
            catch { return 0; }
        }

        void CheckDecoy(string p)
        {
            // A decoy that stays locked for 2 s is being worked on: nothing of yours opens it.
            for (int i = 0; i < 10; i++)
            {
                Thread.Sleep(i == 0 ? 100 : 200);
                if (!System.IO.File.Exists(p)) return;   // deleted: OnDeleted puts it back
                int r = ReadDecoy(p);
                if (r == 1) return;
                if (r == 0) { Raise("changed a protected decoy file", p, null); return; }
            }
            Raise("locked a protected decoy file", p, null);
        }

        // 5.28.3 (seen on the user's desktop with 'show hidden files' on): hidden AND system, so they stay out of sight unless
        // 'hide protected operating system files' is also turned off. Ransomware lists them all the same.
        public const FileAttributes DecoyAttributes = FileAttributes.Hidden | FileAttributes.System | FileAttributes.NotContentIndexed;
        public static void PlaceDecoy(string path)
        {
            try
            {
                if (System.IO.File.Exists(path))
                {
                    int r = ReadDecoy(path);
                    if (r == 1) { try { if ((System.IO.File.GetAttributes(path) & DecoyAttributes) != DecoyAttributes) System.IO.File.SetAttributes(path, DecoyAttributes); } catch { } return; }   // intact
                    if (r != 0) return;   // still locked (tried again later)
                    System.IO.File.SetAttributes(path, FileAttributes.Normal);
                }
                System.IO.File.WriteAllBytes(path, DecoyBytes(Path.GetFileName(path)));
                System.IO.File.SetAttributes(path, DecoyAttributes);
            }
            catch { }
        }

        public static int RemoveDecoys(string[] folders)
        {
            int n = 0;
            foreach (string f in folders)
                foreach (string d in DecoyNames)
                {
                    try { string p = Path.Combine(f, d); if (System.IO.File.Exists(p)) { System.IO.File.SetAttributes(p, FileAttributes.Normal); System.IO.File.Delete(p); n++; } } catch { }
                }
            return n;
        }

        // ---- start / stop
        public bool Start(string[] folders, string mutexName)
        {
            if (Running) return true;
            if (!string.IsNullOrEmpty(mutexName))
            {
                // One guard per user: a second copy of YUMRAM would pause the same program twice.
                try { mutex = new Semaphore(1, 1, mutexName); ownsMutex = mutex.WaitOne(0); } catch { ownsMutex = false; }
                if (!ownsMutex) { if (mutex != null) { mutex.Dispose(); mutex = null; } return false; }
            }
            foreach (string folder in folders)
            {
                if (string.IsNullOrEmpty(folder) || !Directory.Exists(folder)) continue;
                for (int i = 0; i < DecoyNames.Length; i++)
                {
                    string p = Path.Combine(folder, DecoyNames[i]);
                    PlaceDecoy(p); if (System.IO.File.Exists(p) && decoySet.Add(p)) Decoys.Add(p);
                }
                try
                {
                    var w = new FileSystemWatcher(folder);
                    w.IncludeSubdirectories = true; w.InternalBufferSize = 65536;
                    w.NotifyFilter = NotifyFilters.FileName | NotifyFilters.LastWrite | NotifyFilters.Size;
                    w.Changed += OnChanged; w.Created += OnCreated; w.Deleted += OnDeleted; w.Renamed += OnRenamed;
                    w.EnableRaisingEvents = true; watchers.Add(w);
                }
                catch { }
            }
            // Windows reports writes through a file that stays open only when it closes: the decoys are also checked
            // every 2 s (nine small files read from the cache - no measurable cost).
            if (Running) poll = new Timer(delegate { Poll(); }, null, 2000, 2000);
            return Running;
        }

        Timer poll; int polling;
        void Poll()
        {
            if (Interlocked.CompareExchange(ref polling, 1, 0) != 0) return;
            try
            {
                foreach (string d in Decoys.ToArray())
                {
                    int r = ReadDecoy(d);
                    if (r == 0 && System.IO.File.Exists(d)) { Raise("changed a protected decoy file", d, null); break; }
                    if (r == -1) { CheckDecoy(d); break; }
                    if (r == 0) PlaceDecoy(d);   // gone without a Deleted event (moved away): back it comes
                }
            }
            catch { }
            finally { Interlocked.Exchange(ref polling, 0); }
        }

        public void Dispose()
        {
            if (poll != null) { poll.Dispose(); poll = null; }
            foreach (var w in watchers) { try { w.EnableRaisingEvents = false; w.Dispose(); } catch { } }
            watchers.Clear();
            if (mutex != null) { try { if (ownsMutex) mutex.Release(); } catch { } mutex.Dispose(); mutex = null; ownsMutex = false; }
        }

        // ---- events (thread pool)
        void OnChanged(object s, FileSystemEventArgs e)
        {
            if (!decoySet.Contains(e.FullPath)) return;
            string p = e.FullPath;
            ThreadPool.QueueUserWorkItem(delegate { CheckDecoy(p); });
        }

        void OnCreated(object s, FileSystemEventArgs e)
        {
            // "decoy.docx.locked" next to the decoy: an encrypted copy (the original is deleted afterwards).
            foreach (string d in Decoys)
                if (e.FullPath.Length > d.Length && e.FullPath.StartsWith(d + ".", StringComparison.OrdinalIgnoreCase)) { Raise("made a locked copy of a protected decoy file", d, e.FullPath); return; }
        }

        void OnDeleted(object s, FileSystemEventArgs e)
        {
            if (!decoySet.Contains(e.FullPath)) return;
            string p = e.FullPath;
            ThreadPool.QueueUserWorkItem(delegate { Thread.Sleep(3000); PlaceDecoy(p); });   // not an alarm: it comes back
        }

        static bool TempLike(string path)
        {
            string n = Path.GetFileName(path) ?? ""; string x = (Path.GetExtension(path) ?? "").ToLowerInvariant();
            return n.StartsWith("~") || n.StartsWith(".~") || x == "" || x == ".tmp" || x == ".temp" || x == ".bak" || x == ".crdownload" || x == ".part" || x == ".partial" || x == ".download" || x == ".opdownload" || x == ".old" || x == ".swp";
        }

        void OnRenamed(object s, RenamedEventArgs e)
        {
            if (decoySet.Contains(e.OldFullPath)) { Raise("renamed a protected decoy file to " + Path.GetFileName(e.FullPath), e.OldFullPath, e.FullPath); return; }
            string ox = Path.GetExtension(e.OldFullPath) ?? "", nx = Path.GetExtension(e.FullPath) ?? "";
            if (string.Equals(ox, nx, StringComparison.OrdinalIgnoreCase) || TempLike(e.OldFullPath) || TempLike(e.FullPath)) return;
            int count;
            lock (gate)
            {
                Queue<DateTime> q; if (!renames.TryGetValue(nx, out q)) { q = new Queue<DateTime>(); renames[nx] = q; }
                DateTime now = DateTime.UtcNow; q.Enqueue(now);
                while (q.Count > 0 && (now - q.Peek()).TotalSeconds > RenameWindowSeconds) q.Dequeue();
                count = q.Count; if (count >= RenameBurst) q.Clear();
            }
            if (count >= RenameBurst) Raise(string.Format("renamed {0} of your files to \"{1}\" within seconds", count, nx), e.FullPath, null);
        }

        // ---- finding and pausing the program
        void Raise(string reason, string file, string other)
        {
            if (Interlocked.CompareExchange(ref busy, 1, 0) != 0) return;
            try
            {
                // One alarm per attack, not one per file; meanwhile the decoys are put back as soon as they are free.
                if ((DateTime.UtcNow - lastIncident).TotalSeconds < 20) { foreach (string d in Decoys) PlaceDecoy(d); return; }
                var inc = new RansomIncident(); inc.Time = DateTime.Now; inc.Reason = reason; inc.File = file;
                int pid = 0;
                foreach (int h in Holders(other != null ? new[] { file, other } : new[] { file })) { if (Eligible(h)) { pid = h; inc.How = "had the file open"; break; } }
                if (pid == 0) { pid = BusiestWriter(); if (pid != 0) inc.How = "was writing more files than any other program"; }
                if (pid != 0)
                {
                    inc.Pid = pid; inc.ExePath = ImagePath(pid); inc.Name = Path.GetFileName(inc.ExePath);
                    if (string.IsNullOrEmpty(inc.Name)) { try { using (var p = Process.GetProcessById(pid)) inc.Name = p.ProcessName + ".exe"; } catch { inc.Name = "PID " + pid; } }
                    inc.Paused = Suspend(pid);
                }
                lastIncident = DateTime.UtcNow; Interlocked.Increment(ref IncidentCount);
                Incidents.Enqueue(inc);
                foreach (string d in Decoys) PlaceDecoy(d);   // ready for the next one
            }
            catch { }
            finally { Interlocked.Exchange(ref busy, 0); }
        }

        static readonly HashSet<string> Core = new HashSet<string>(StringComparer.OrdinalIgnoreCase) {
            "system", "registry", "idle", "smss", "csrss", "wininit", "winlogon", "services", "lsass", "lsaiso", "svchost", "dwm", "explorer",
            "fontdrvhost", "sihost", "ctfmon", "taskhostw", "runtimebroker", "searchindexer", "searchprotocolhost", "searchfilterhost",
            "msmpeng", "nissrv", "audiodg", "conhost", "memcompression", "spoolsv", "dllhost", "wudfhost", "securityhealthservice", "startmenuexperiencehost", "shellexperiencehost", "textinputhost" };

        public bool Eligible(int pid)
        {
            if (pid <= 4 || pid == self) return false;
            string path = ImagePath(pid); string name;
            try { using (var p = Process.GetProcessById(pid)) name = p.ProcessName; } catch { return false; }
            if (Core.Contains(name))
            {
                // A core name is only trusted where Windows keeps it; a copy elsewhere is a disguise.
                string win = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
                if (string.IsNullOrEmpty(path) || path.StartsWith(win + "\\", StringComparison.OrdinalIgnoreCase)) return false;
            }
            return true;
        }

        public int BusiestWriter()
        {
            var a = WriteCounts(); Thread.Sleep(400); var b = WriteCounts();
            int best = 0; ulong bestD = 0;
            foreach (var kv in b)
            {
                ulong was; if (!a.TryGetValue(kv.Key, out was) || kv.Value < was) continue;
                ulong d = kv.Value - was;
                if (d > bestD && Eligible(kv.Key)) { bestD = d; best = kv.Key; }
            }
            return bestD >= (ulong)MinWrites ? best : 0;
        }

        static Dictionary<int, ulong> WriteCounts()
        {
            var r = new Dictionary<int, ulong>();
            foreach (var p in Process.GetProcesses())
            {
                try
                {
                    IntPtr h = OpenProcess(0x1000, false, p.Id);
                    if (h != IntPtr.Zero) { IO_COUNTERS c; if (GetProcessIoCounters(h, out c)) r[p.Id] = c.WriteOperationCount; CloseHandle(h); }
                }
                catch { }
                finally { p.Dispose(); }
            }
            return r;
        }

        public static string ImagePath(int pid)
        {
            IntPtr h = OpenProcess(0x1000, false, pid); if (h == IntPtr.Zero) return "";
            try { var sb = new StringBuilder(1024); int n = sb.Capacity; return QueryFullProcessImageName(h, 0, sb, ref n) ? sb.ToString(0, n) : ""; }
            finally { CloseHandle(h); }
        }

        public static bool Suspend(int pid) { IntPtr h = OpenProcess(0x0800, false, pid); if (h == IntPtr.Zero) return false; try { return NtSuspendProcess(h) == 0; } finally { CloseHandle(h); } }
        public static bool Resume(int pid) { IntPtr h = OpenProcess(0x0800, false, pid); if (h == IntPtr.Zero) return false; try { return NtResumeProcess(h) == 0; } finally { CloseHandle(h); } }

        public static List<int> Holders(string[] files)
        {
            // Windows' Restart Manager lists the programs that have these files open.
            var r = new List<int>(); uint session; var key = new StringBuilder(64);
            if (RmStartSession(out session, 0, key) != 0) return r;
            try
            {
                if (RmRegisterResources(session, (uint)files.Length, files, 0, null, 0, null) != 0) return r;
                uint need = 0, have = 0, reasons = 0;
                int rc = RmGetList(session, out need, ref have, null, ref reasons);
                if (rc == 234 && need > 0)
                {
                    var info = new RM_PROCESS_INFO[need]; have = need;
                    if (RmGetList(session, out need, ref have, info, ref reasons) == 0) for (int i = 0; i < have; i++) r.Add(info[i].Process.dwProcessId);
                }
            }
            catch { }
            finally { RmEndSession(session); }
            return r;
        }

        // ---- Windows
        [StructLayout(LayoutKind.Sequential)] struct IO_COUNTERS { public ulong ReadOperationCount, WriteOperationCount, OtherOperationCount, ReadTransferCount, WriteTransferCount, OtherTransferCount; }
        [StructLayout(LayoutKind.Sequential)] struct RM_UNIQUE_PROCESS { public int dwProcessId; public System.Runtime.InteropServices.ComTypes.FILETIME ProcessStartTime; }
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct RM_PROCESS_INFO
        {
            public RM_UNIQUE_PROCESS Process;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string strAppName;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)] public string strServiceShortName;
            public int ApplicationType; public uint AppStatus; public uint TSSessionId; [MarshalAs(UnmanagedType.Bool)] public bool bRestartable;
        }
        [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr OpenProcess(int access, bool inherit, int pid);
        [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
        [DllImport("kernel32.dll")] static extern bool GetProcessIoCounters(IntPtr h, out IO_COUNTERS c);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool QueryFullProcessImageName(IntPtr h, int flags, StringBuilder name, ref int size);
        [DllImport("ntdll.dll")] static extern int NtSuspendProcess(IntPtr h);
        [DllImport("ntdll.dll")] static extern int NtResumeProcess(IntPtr h);
        [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)] static extern int RmStartSession(out uint session, int flags, StringBuilder key);
        [DllImport("rstrtmgr.dll")] static extern int RmEndSession(uint session);
        [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)] static extern int RmRegisterResources(uint session, uint nFiles, string[] files, uint nApps, RM_UNIQUE_PROCESS[] apps, uint nServices, string[] services);
        [DllImport("rstrtmgr.dll")] static extern int RmGetList(uint session, out uint needed, ref uint count, [In, Out] RM_PROCESS_INFO[] info, ref uint reasons);
    }
}
