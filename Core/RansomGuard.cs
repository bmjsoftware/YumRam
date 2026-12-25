// Copyright (C) 2026 BMJ Software
// YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
// 5.27.9 (user: "upgrade our antivirus to professional grade"): YUMRAM's ransomware guard - the behaviour layer the paid
// suites sell (decoy files, as Sophos CryptoGuard, Bitdefender and Malwarebytes Anti-Ransomware use). Hidden decoy files
// sit in the folders ransomware goes for first. Nothing a person does touches them; ransomware locks every file it finds.
// When a decoy is changed, renamed or copied to a locked version - or many files are renamed to one new extension within
// seconds - the guard finds the program doing it (Windows' Restart Manager: who holds the file), pauses it, and reports it
// so YUMRAM can ask you: end it and quarantine it, or let it carry on.
// 5.28.4 (GitHub #18): fail-safe. (1) Each folder's watcher reports lost changes (buffer overflow / errors): the folder is
// shown as "degraded", the watcher is rebuilt with growing pauses, and the decoys are re-checked - a decoy that vanished
// while changes were lost is looked for under a new name instead of being quietly put back. (2) A program is paused only
// when Windows says it holds the affected file - never because it was "the busiest writer" (that is only named as a
// suspect, nothing is paused). Every incident is tied to the process ID AND its start time, re-checked right before
// pause, resume and end, so a recycled ID is never touched. (3) 5.28.8 (QA/CEO): a paused program stays paused until you
// decide - End, or let it carry on. No timer resumes it, and neither does closing or a crash: the pause is kept in a file and
// the next start asks again (it used to carry on by itself after 2 minutes). Deleting a decoy is not an alarm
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
        public long StartTime;                     // 5.28.4 (#18): process creation time (FILETIME) - identity with Pid
        public bool Restored;                      // 5.28.8: still paused from earlier (YUMRAM closed or the guard was off) - asked again
        public string[] Others = new string[0];    // 5.29.3: other programs that had one of the files open and weren't paused
        public string SuspectName = "", SuspectPath = "";   // busiest writer when nobody held the file: named, NOT paused
        public string ExeSha256 = "", ExeFileId = "";   // 5.28.4 (#18): the program file as it was at the alarm - End quarantines only that file
    }

    public class FolderHealth
    {
        public string Root = ""; public string State = "Healthy"; public string Detail = ""; public DateTime Since = DateTime.Now;
        public int Lost; public int Retries; public bool Network;
        internal FileSystemWatcher Watcher; internal DateTime NextTry = DateTime.MaxValue;
    }

    public class RansomGuard : IDisposable
    {
        public static readonly string[] DecoyNames = { "!YUMRAM guard - do not open.docx", "!YUMRAM guard - do not open.xlsx", "!YUMRAM guard - do not open.jpg" };
        public readonly ConcurrentQueue<RansomIncident> Incidents = new ConcurrentQueue<RansomIncident>();
        public readonly List<string> Decoys = new List<string>();
        public int RenameBurst = 12;            // files renamed to one new extension ...
        public double RenameWindowSeconds = 10; // ... within this many seconds
        public int MinWrites = 8;               // the busiest writer needs this many writes in the sample to be named as a suspect
        public bool Running { get { return started; } }
        public int IncidentCount, DecoyRestores, WatcherErrors;
        public readonly List<FolderHealth> Folders = new List<FolderHealth>();
        public readonly ConcurrentQueue<string> Notes = new ConcurrentQueue<string>();   // for the log (decoy put back, watcher rebuilt)
        bool started;
        readonly HashSet<string> reported = new HashSet<string>(StringComparer.OrdinalIgnoreCase);   // renamed decoys already reported
        readonly HashSet<string> decoySet = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        readonly object gate = new object();
        readonly Dictionary<string, Queue<KeyValuePair<DateTime, string>>> renames = new Dictionary<string, Queue<KeyValuePair<DateTime, string>>>(StringComparer.OrdinalIgnoreCase);
        DateTime lastIncident = DateTime.MinValue;
        int busy; bool dropNoted;
        // 5.29.3: a decoy that can't be put back yet (a paused program still has it open) stays as it was changed. The alarm about
        // it has been raised: the same state is not a new alarm. Per decoy, what it held when its alarm was raised; and the
        // programs an alarm named in the last 20 seconds. Both under lock (alarmed).
        readonly Dictionary<string, string> alarmed = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        readonly Dictionary<string, DateTime> named = new Dictionary<string, DateTime>();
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
                if (r == 0) { if (!KnownChange(p)) Raise("changed a protected decoy file", p, null); return; }
            }
            if (!KnownChange(p)) Raise("locked a protected decoy file", p, null);
        }

        // What a decoy holds now: its length and a checksum, "locked" when nobody else may read it, "" when it is gone.
        static string DecoyState(string path)
        {
            try
            {
                if (!System.IO.File.Exists(path)) return "";
                using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                using (var sha = System.Security.Cryptography.SHA256.Create())
                {
                    long len = fs.Length, left = Math.Min(len, 8L * 1024 * 1024); var buf = new byte[65536]; int n;
                    while (left > 0 && (n = fs.Read(buf, 0, (int)Math.Min((long)buf.Length, left))) > 0) { sha.TransformBlock(buf, 0, n, null, 0); left -= n; }
                    sha.TransformFinalBlock(buf, 0, 0);
                    return len + ":" + BitConverter.ToString(sha.Hash);
                }
            }
            catch (FileNotFoundException) { return ""; }
            catch (IOException) { return "locked"; }
            catch { return "?"; }
        }

        // A program that has the file open, may be paused, isn't paused yet and wasn't named by an alarm in the last 20 seconds.
        bool Fresh(KeyValuePair<int, long> h)
        {
            if (!Eligible(h.Key) || HasLease(h.Key, h.Value)) return false;
            DateTime t; lock (alarmed) { return !(named.TryGetValue(h.Key + "|" + h.Value, out t) && (DateTime.UtcNow - t).TotalSeconds < 20); }
        }
        bool FreshHolder(string[] files) { foreach (var h in Holders(files)) if (Fresh(h)) return true; return false; }

        // True when this decoy is exactly as it was when its alarm was raised. One that can't be read counts as the same only
        // while no program that isn't paused has it open.
        bool KnownChange(string d)
        {
            string was; lock (alarmed) { if (!alarmed.TryGetValue(d, out was)) return false; }
            string now = DecoyState(d);
            if (now != was) return false;
            return now.IndexOf(':') > 0 || !FreshHolder(new[] { d });
        }

        // Put back when it is free; once it is whole again, a later change is a new alarm whatever it holds.
        void PutBack(string d)
        {
            PlaceDecoy(d);
            bool any; lock (alarmed) any = alarmed.ContainsKey(d);
            if (any && ReadDecoy(d) == 1) lock (alarmed) alarmed.Remove(d);
        }

        // After an alarm: every decoy that is still changed and has no program left to pause belongs to this alarm.
        void NoteAlarmed()
        {
            foreach (string d in Decoys.ToArray())
            {
                string s = "";
                if (ReadDecoy(d) != 1 && System.IO.File.Exists(d) && !FreshHolder(new[] { d })) s = DecoyState(d);
                lock (alarmed) { if (s == "") alarmed.Remove(d); else alarmed[d] = s; }
            }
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
                var fh = new FolderHealth(); fh.Root = folder;
                try { fh.Network = folder.StartsWith(@"\\") || new DriveInfo(Path.GetPathRoot(folder)).DriveType == DriveType.Network; } catch { }
                lock (Folders) Folders.Add(fh);
                if (!Watch(fh)) { fh.NextTry = DateTime.UtcNow.AddSeconds(2); }
            }
            lock (Folders) started = Folders.Count > 0;
            if (!started) { ReleaseMutex(); return false; }
            // Windows reports writes through a file that stays open only when it closes: the decoys are also checked
            // every 2 s (nine small files read from the cache - no measurable cost).
            poll = new Timer(delegate { Poll(); }, null, 2000, 2000);
            return true;
        }

        bool Watch(FolderHealth fh)
        {
            try
            {
                var w = new FileSystemWatcher(fh.Root);
                w.IncludeSubdirectories = true; w.InternalBufferSize = 65536;
                w.NotifyFilter = NotifyFilters.FileName | NotifyFilters.LastWrite | NotifyFilters.Size;
                w.Changed += OnChanged; w.Created += OnCreated; w.Deleted += OnDeleted; w.Renamed += OnRenamed;
                w.Error += delegate(object s, ErrorEventArgs e) { OnWatcherError(fh, e.GetException()); };
                w.EnableRaisingEvents = true;
                fh.Watcher = w; fh.NextTry = DateTime.MaxValue;
                if (fh.State != "Healthy") { Notes.Enqueue("Ransomware guard: watching " + fh.Root + " again (" + fh.State.ToLowerInvariant() + ": " + fh.Detail + ")."); }
                fh.State = fh.Network ? "Limited" : "Healthy"; fh.Detail = fh.Network ? "a network folder: Windows can miss changes there" : ""; fh.Since = DateTime.Now; fh.Retries = 0;
                return true;
            }
            catch (Exception ex) { SetDegraded(fh, "Unavailable", "cannot be watched: " + ex.Message); return false; }
        }

        void SetDegraded(FolderHealth fh, string state, string detail)
        {
            fh.State = state; fh.Detail = detail; fh.Since = DateTime.Now;
            int wait = Math.Min(300, 2 << Math.Min(fh.Retries, 8)); fh.Retries++;   // 2, 4, 8 ... s, at most 5 min
            fh.NextTry = DateTime.UtcNow.AddSeconds(wait);
            if (fh.Retries > 5) fh.State = "Unavailable";
        }

        // FileSystemWatcher.Error: the change buffer overflowed or the folder went away - changes were missed.
        void OnWatcherError(FolderHealth fh, Exception ex)
        {
            Interlocked.Increment(ref WatcherErrors); fh.Lost++;
            var w = fh.Watcher; fh.Watcher = null;
            if (w != null) { try { w.EnableRaisingEvents = false; w.Dispose(); } catch { } }
            SetDegraded(fh, "Degraded", ex is InternalBufferOverflowException ? "too many changes at once - some were missed" : "watching stopped (" + (ex == null ? "unknown error" : ex.GetType().Name + ": " + ex.Message) + ")");
            Notes.Enqueue("Ransomware guard: " + fh.Root + " - " + fh.Detail + "; re-checking the decoys and watching again shortly.");
            lock (gate) renames.Clear();   // counts across a gap would be wrong either way
            ThreadPool.QueueUserWorkItem(delegate { Reconcile(); });
        }

        // Tests: the same path a real overflow takes.
        public void SimulateWatcherError(int folder) { FolderHealth fh; lock (Folders) fh = Folders[folder]; OnWatcherError(fh, new InternalBufferOverflowException("simulated")); }

        // "Healthy" when every folder is watched, "Degraded" when changes may be missed somewhere, "Off" when not started.
        public string Health
        {
            get
            {
                if (!started) return "Off";
                lock (Folders) { foreach (var f in Folders) if (f.State == "Degraded" || f.State == "Unavailable") return "Degraded"; foreach (var f in Folders) if (f.State == "Limited") return "Limited"; }
                return "Healthy";
            }
        }

        Timer poll; int polling;
        void Poll()
        {
            if (Interlocked.CompareExchange(ref polling, 1, 0) != 0) return;
            try
            {
                FolderHealth[] fs; lock (Folders) fs = Folders.ToArray();
                foreach (var fh in fs) if (fh.Watcher == null && DateTime.UtcNow >= fh.NextTry && Directory.Exists(fh.Root)) { if (Watch(fh)) Reconcile(); }
                Reconcile();
            }
            catch { }
            finally { Interlocked.Exchange(ref polling, 0); }
        }

        // Every decoy: there, intact, hidden. One that vanished is looked for under a new name first (a rename whose event
        // was lost is still an alarm); only a plain delete is put back quietly - and noted.
        void Reconcile()
        {
            foreach (string d in Decoys.ToArray())
            {
                int r = ReadDecoy(d);
                if (r == 1) { lock (alarmed) alarmed.Remove(d); continue; }
                // 5.29.3: still as it was when its alarm was raised (the paused program has it open): tried again, no new alarm.
                if (r == 0 && System.IO.File.Exists(d)) { if (KnownChange(d)) { PutBack(d); continue; } Raise("changed a protected decoy file", d, null); return; }
                if (r == -1) { if (KnownChange(d)) continue; CheckDecoy(d); return; }
                if (r == 0)
                {
                    string renamed = null;
                    try { foreach (string f in Directory.GetFiles(Path.GetDirectoryName(d), Path.GetFileName(d) + ".*")) { bool isNew; lock (reported) isNew = reported.Add(f); if (!string.Equals(f, d, StringComparison.OrdinalIgnoreCase) && isNew) { renamed = f; break; } } } catch { }
                    if (renamed != null) { Raise("renamed a protected decoy file to " + Path.GetFileName(renamed), d, renamed); return; }
                    PlaceDecoy(d); Interlocked.Increment(ref DecoyRestores);
                    Notes.Enqueue("Ransomware guard: decoy " + d + " was gone (deleted or moved) - put back.");
                }
            }
        }

        void ReleaseMutex() { if (mutex != null) { try { if (ownsMutex) mutex.Release(); } catch { } mutex.Dispose(); mutex = null; ownsMutex = false; } }

        public void Dispose()
        {
            if (poll != null) { poll.Dispose(); poll = null; }
            FolderHealth[] fs; lock (Folders) fs = Folders.ToArray();
            foreach (var fh in fs) { var w = fh.Watcher; fh.Watcher = null; if (w != null) { try { w.EnableRaisingEvents = false; w.Dispose(); } catch { } } }
            started = false;
            // 5.28.8: a paused program stays paused when the guard stops - YUMRAM asks again (PendingIncidents).
            ReleaseMutex();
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
                if (e.FullPath.Length > d.Length && e.FullPath.StartsWith(d + ".", StringComparison.OrdinalIgnoreCase)) { lock (reported) reported.Add(e.FullPath); Raise("made a locked copy of a protected decoy file", d, e.FullPath); return; }
        }

        void OnDeleted(object s, FileSystemEventArgs e)
        {
            if (!decoySet.Contains(e.FullPath)) return;
            string p = e.FullPath;
            ThreadPool.QueueUserWorkItem(delegate { Thread.Sleep(3000); PutBack(p); Interlocked.Increment(ref DecoyRestores); });   // not an alarm: it comes back
        }

        static bool TempLike(string path)
        {
            string n = Path.GetFileName(path) ?? ""; string x = (Path.GetExtension(path) ?? "").ToLowerInvariant();
            return n.StartsWith("~") || n.StartsWith(".~") || x == "" || x == ".tmp" || x == ".temp" || x == ".bak" || x == ".crdownload" || x == ".part" || x == ".partial" || x == ".download" || x == ".opdownload" || x == ".old" || x == ".swp";
        }

        void OnRenamed(object s, RenamedEventArgs e)
        {
            if (decoySet.Contains(e.OldFullPath)) { lock (reported) reported.Add(e.FullPath); Raise("renamed a protected decoy file to " + Path.GetFileName(e.FullPath), e.OldFullPath, e.FullPath); return; }
            string ox = Path.GetExtension(e.OldFullPath) ?? "", nx = Path.GetExtension(e.FullPath) ?? "";
            if (string.Equals(ox, nx, StringComparison.OrdinalIgnoreCase) || TempLike(e.OldFullPath) || TempLike(e.FullPath)) return;
            // 5.28.4 (#18, found by the bulk-work test): a temp file or download finishing into its real name drops an extension
            // ("file.cs.lock" / ".file.cs.tmp" -> "file.cs"); ransomware adds or swaps one. Finishing is not counted.
            string on = (Path.GetFileName(e.OldFullPath) ?? "").TrimStart('.', '~'), nn = Path.GetFileName(e.FullPath) ?? "";
            if (nn.Length > 0 && on.StartsWith(nn + ".", StringComparison.OrdinalIgnoreCase)) return;
            int count; string[] recent = null;
            string key = ((FileSystemWatcher)s).Path + "|" + nx;   // 5.28.4 (#18): per watched folder and extension
            lock (gate)
            {
                Queue<KeyValuePair<DateTime, string>> q; if (!renames.TryGetValue(key, out q)) { q = new Queue<KeyValuePair<DateTime, string>>(); renames[key] = q; }
                DateTime now = DateTime.UtcNow; q.Enqueue(new KeyValuePair<DateTime, string>(now, e.FullPath));
                while (q.Count > 0 && (now - q.Peek().Key).TotalSeconds > RenameWindowSeconds) q.Dequeue();
                count = q.Count;
                if (count >= RenameBurst) { var l = new List<string>(); foreach (var kv in q) l.Add(kv.Value); recent = l.GetRange(Math.Max(0, l.Count - 16), Math.Min(16, l.Count)).ToArray(); q.Clear(); }
            }
            if (recent != null) RaiseMany(string.Format("renamed {0} of your files to \"{1}\" within seconds", count, nx), e.FullPath, recent);
        }

        // ---- finding and pausing the program
        void Raise(string reason, string file, string other) { RaiseMany(reason, file, other != null ? new[] { file, other } : new[] { file }); }

        void RaiseMany(string reason, string file, string[] evidence)
        {
            if (Interlocked.CompareExchange(ref busy, 1, 0) != 0) return;
            try
            {
                // One alarm per attack, not one per file; meanwhile the decoys are put back as soon as they are free.
                // 5.29.3: a program that has one of these files open and isn't paused yet is paused within those 20 seconds too.
                if ((DateTime.UtcNow - lastIncident).TotalSeconds < 20 && !FreshHolder(evidence))
                {
                    if (!dropNoted) { dropNoted = true; Notes.Enqueue("Ransomware guard: files changed again within 20 seconds of the last alarm (something " + reason + ")."); }
                    foreach (string d in Decoys) PutBack(d); return;
                }
                dropNoted = false;
                var inc = new RansomIncident(); inc.Time = DateTime.Now; inc.Reason = reason; inc.File = file;
                // Only a program Windows says holds one of these files is paused (Restart Manager gives its ID and start time).
                // 5.29.3: one that is paused already keeps its file open and isn't the one changing it now - it is passed over. The
                // others that had the file open are named: the one that was paused may only have been reading it.
                var others = new List<string>();
                var holders = Holders(evidence);
                // One that no alarm has named in the last 20 seconds comes first, so a program that couldn't be paused doesn't
                // stand in front of the next one.
                foreach (var h in holders) { if (Fresh(h)) { inc.Pid = h.Key; inc.StartTime = h.Value; inc.How = "had the file open"; break; } }
                foreach (var h in holders)
                {
                    if (!Eligible(h.Key) || HasLease(h.Key, h.Value) || (h.Key == inc.Pid && h.Value == inc.StartTime)) continue;
                    if (inc.Pid == 0) { inc.Pid = h.Key; inc.StartTime = h.Value; inc.How = "had the file open"; continue; }
                    string on = Path.GetFileName(ImagePath(h.Key)); if (string.IsNullOrEmpty(on)) on = "PID " + h.Key;
                    if (!others.Contains(on)) others.Add(on);
                }
                inc.Others = others.ToArray();
                if (inc.Pid != 0)
                {
                    inc.ExePath = ImagePath(inc.Pid); inc.Name = Path.GetFileName(inc.ExePath);
                    if (string.IsNullOrEmpty(inc.Name)) { try { using (var p = Process.GetProcessById(inc.Pid)) inc.Name = p.ProcessName + ".exe"; } catch { inc.Name = "PID " + inc.Pid; } }
                    inc.Paused = SuspendLeased(inc.Pid, inc.StartTime);
                    ExeIdentity(inc.ExePath, out inc.ExeSha256, out inc.ExeFileId);   // after the pause: stop it first, then record which file it is
                    if (inc.Paused) RememberLease(inc);   // so a later start can still ask, with the same file identity
                    lock (alarmed) named[inc.Pid + "|" + inc.StartTime] = DateTime.UtcNow;
                }
                // The busiest writer is only a suspect (it may be a backup or a game update). With a paused program: who goes on writing.
                {
                    int b = BusiestWriter();
                    if (b != 0 && b != inc.Pid) { inc.SuspectPath = ImagePath(b); inc.SuspectName = Path.GetFileName(inc.SuspectPath); if (string.IsNullOrEmpty(inc.SuspectName)) inc.SuspectName = "PID " + b; }
                }
                lastIncident = DateTime.UtcNow; Interlocked.Increment(ref IncidentCount);
                Incidents.Enqueue(inc);
                foreach (string d in Decoys) PutBack(d);   // ready for the next one
                NoteAlarmed();
            }
            catch { }
            finally { Interlocked.Exchange(ref busy, 0); }
        }

        // ---- process identity and pauses (5.28.4, #18; 5.28.8: a pause lasts until you decide)
        // <settings>\ransom-paused.txt: one line per paused program - "pid|starttime|0|sha256|fileid|how|reason|file|exepath"
        // (| cannot be part of a Windows path or file name). It survives YUMRAM closing or crashing, so the next start asks
        // again; nothing resumes a paused program except your "let it carry on".
        public static string LeaseFile;
        class Lease { public string Sha = "", Fid = "", How = "", Reason = "", File = "", ExePath = ""; }
        static readonly object leaseGate = new object();
        static readonly Dictionary<string, Lease> leases = new Dictionary<string, Lease>();
        static string LeaseKey(int pid, long start) { return pid + "|" + start; }

        // Start time of the process now behind this ID (FILETIME), 0 when it cannot be read.
        public static long StartTimeOf(int pid)
        {
            IntPtr h = OpenProcess(0x1000, false, pid); if (h == IntPtr.Zero) return 0;
            try { long c, e, k, u; return GetProcessTimes(h, out c, out e, out k, out u) ? c : 0; } finally { CloseHandle(h); }
        }

        // Opens the process and acts only if it is still the same instance (same start time) - on that same handle.
        static bool OnSame(int pid, long start, int access, Func<IntPtr, bool> act)
        {
            if (pid <= 4 || start == 0) return false;
            IntPtr h = OpenProcess(access | 0x1000, false, pid); if (h == IntPtr.Zero) return false;
            try { long c, e, k, u; if (!GetProcessTimes(h, out c, out e, out k, out u) || c != start) return false; return act(h); }
            finally { CloseHandle(h); }
        }

        // Pauses that exact program instance and records it; it stays paused until End or "let it carry on".
        public bool SuspendLeased(int pid, long start)
        {
            if (!OnSame(pid, start, 0x0800, h => NtSuspendProcess(h) == 0)) return false;
            lock (leaseGate) { leases[LeaseKey(pid, start)] = new Lease(); SaveLeases(); }
            return true;
        }

        // What the question needs after a restart (the alarm-time file identity, why and where), kept with the pause.
        public static void RememberLease(RansomIncident inc)
        {
            if (inc == null || inc.Pid == 0) return;
            lock (leaseGate)
            {
                Lease l; if (!leases.TryGetValue(LeaseKey(inc.Pid, inc.StartTime), out l)) return;
                l.Sha = Clean(inc.ExeSha256); l.Fid = Clean(inc.ExeFileId); l.How = Clean(inc.How); l.Reason = Clean(inc.Reason); l.File = Clean(inc.File); l.ExePath = Clean(inc.ExePath);
                SaveLeases();
            }
        }
        static string Clean(string s) { return (s ?? "").Replace("|", "/").Replace("\r", " ").Replace("\n", " "); }

        public static bool HasLease(int pid, long start) { lock (leaseGate) return leases.ContainsKey(LeaseKey(pid, start)); }

        // "Let it carry on": resumes only that same program instance (never a recycled ID) and forgets the pause.
        public static bool ResumeLeased(int pid, long start)
        {
            lock (leaseGate) { if (leases.Remove(LeaseKey(pid, start))) SaveLeases(); }
            return OnSame(pid, start, 0x0800, h => NtResumeProcess(h) == 0);
        }

        // "End it": only the same process instance; the pause is forgotten.
        public static bool EndProcess(int pid, long start)
        {
            bool ok = OnSame(pid, start, 0x0001, h => TerminateProcess(h, 1));
            lock (leaseGate) { if (leases.Remove(LeaseKey(pid, start))) SaveLeases(); }
            return ok;
        }

        static void SaveLeases()
        {
            if (string.IsNullOrEmpty(LeaseFile)) return;
            try
            {
                var lines = new List<string>();
                foreach (var kv in leases) { var l = kv.Value; lines.Add(string.Join("|", new[] { kv.Key, "0", l.Sha, l.Fid, l.How, l.Reason, l.File, l.ExePath })); }
                if (lines.Count == 0) { if (System.IO.File.Exists(LeaseFile)) System.IO.File.Delete(LeaseFile); return; }
                string tmp = LeaseFile + ".tmp"; System.IO.File.WriteAllLines(tmp, lines.ToArray());
                if (System.IO.File.Exists(LeaseFile)) System.IO.File.Replace(tmp, LeaseFile, null); else System.IO.File.Move(tmp, LeaseFile);
            }
            catch { }
        }

        // 5.28.8: programs still paused and waiting for your answer - from an earlier YUMRAM that closed or crashed, or from
        // a guard that was switched off. Only the same process instance (ID + start time) still running counts; records
        // of programs that are gone (or whose ID now belongs to another program) are dropped, and nothing is resumed here.
        public static RansomIncident[] PendingIncidents()
        {
            var list = new List<RansomIncident>();
            if (string.IsNullOrEmpty(LeaseFile)) return list.ToArray();
            lock (leaseGate)
            {
                try
                {
                    if (System.IO.File.Exists(LeaseFile))
                        foreach (string line in System.IO.File.ReadAllLines(LeaseFile))
                        {
                            string[] p = line.Split('|'); int pid; long start;
                            if (p.Length < 2 || !int.TryParse(p[0], out pid) || !long.TryParse(p[1], out start)) continue;
                            string key = LeaseKey(pid, start);
                            if (!leases.ContainsKey(key))
                            {
                                var l = new Lease();
                                if (p.Length >= 9) { l.Sha = p[3]; l.Fid = p[4]; l.How = p[5]; l.Reason = p[6]; l.File = p[7]; l.ExePath = p[8]; }
                                leases[key] = l;
                            }
                        }
                }
                catch { }
                foreach (string key in new List<string>(leases.Keys))
                {
                    string[] k = key.Split('|'); int pid = int.Parse(k[0]); long start = long.Parse(k[1]);
                    if (StartTimeOf(pid) != start) { leases.Remove(key); continue; }   // gone, or the ID was reused
                    var l = leases[key];
                    var inc = new RansomIncident(); inc.Time = DateTime.Now; inc.Pid = pid; inc.StartTime = start; inc.Paused = true;
                    inc.ExeSha256 = l.Sha; inc.ExeFileId = l.Fid; inc.File = l.File;
                    inc.ExePath = string.IsNullOrEmpty(l.ExePath) ? ImagePath(pid) : l.ExePath; inc.Name = Path.GetFileName(inc.ExePath);
                    if (string.IsNullOrEmpty(inc.Name)) inc.Name = "PID " + pid;
                    inc.Reason = string.IsNullOrEmpty(l.Reason) ? "acted like ransomware" : l.Reason;
                    inc.How = string.IsNullOrEmpty(l.How) ? "is still paused" : l.How;
                    inc.Restored = true;
                    list.Add(inc);
                }
                SaveLeases();
            }
            return list.ToArray();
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

        // 5.28.4 (#18 + #15): SHA-256 and file identity ("volume-fileid", the same form as FileVault) read through ONE handle,
        // so a later End quarantines only this exact file (FileVault.MoveVerified). Empty when it cannot be read.
        public static void ExeIdentity(string path, out string sha256, out string fileId)
        {
            sha256 = ""; fileId = "";
            if (string.IsNullOrEmpty(path)) return;
            try
            {
                using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 1 << 16))
                {
                    BHFI i; if (!GetFileInformationByHandle(fs.SafeFileHandle, out i)) return;
                    string id = string.Format("{0:X8}-{1:X8}{2:X8}", i.Volume, i.IndexHigh, i.IndexLow);
                    using (var sha = System.Security.Cryptography.SHA256.Create())
                    {
                        byte[] hash = sha.ComputeHash(fs); var sb = new StringBuilder(64); foreach (byte b in hash) sb.Append(b.ToString("X2"));
                        sha256 = sb.ToString(); fileId = id;
                    }
                }
            }
            catch { sha256 = ""; fileId = ""; }
        }

        public static string ImagePath(int pid)
        {
            IntPtr h = OpenProcess(0x1000, false, pid); if (h == IntPtr.Zero) return "";
            try { var sb = new StringBuilder(1024); int n = sb.Capacity; return QueryFullProcessImageName(h, 0, sb, ref n) ? sb.ToString(0, n) : ""; }
            finally { CloseHandle(h); }
        }

        // Tests / last-resort clean-up only; the guard itself uses SuspendLeased / ResumeLeased / EndProcess (identity-checked).
        public static bool Resume(int pid) { IntPtr h = OpenProcess(0x0800, false, pid); if (h == IntPtr.Zero) return false; try { return NtResumeProcess(h) == 0; } finally { CloseHandle(h); } }

        public static List<KeyValuePair<int, long>> Holders(string[] files)
        {
            // Windows' Restart Manager lists the programs that have these files open - with each one's start time.
            var r = new List<KeyValuePair<int, long>>(); uint session; var key = new StringBuilder(64);
            if (RmStartSession(out session, 0, key) != 0) return r;
            try
            {
                if (RmRegisterResources(session, (uint)files.Length, files, 0, null, 0, null) != 0) return r;
                uint need = 0, have = 0, reasons = 0;
                int rc = RmGetList(session, out need, ref have, null, ref reasons);
                if (rc == 234 && need > 0)
                {
                    var info = new RM_PROCESS_INFO[need]; have = need;
                    if (RmGetList(session, out need, ref have, info, ref reasons) == 0) for (int i = 0; i < have; i++) r.Add(new KeyValuePair<int, long>(info[i].Process.dwProcessId, ((long)(uint)info[i].Process.ProcessStartTime.dwHighDateTime << 32) | (uint)info[i].Process.ProcessStartTime.dwLowDateTime));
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
        [StructLayout(LayoutKind.Sequential, Pack = 4)] struct BHFI { public uint Attr; public long Created, Accessed, Written; public uint Volume, SizeHigh, SizeLow, Links, IndexHigh, IndexLow; }
        [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetFileInformationByHandle(Microsoft.Win32.SafeHandles.SafeFileHandle h, out BHFI info);
        [DllImport("kernel32.dll")] static extern bool GetProcessIoCounters(IntPtr h, out IO_COUNTERS c);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool QueryFullProcessImageName(IntPtr h, int flags, StringBuilder name, ref int size);
        [DllImport("kernel32.dll")] static extern bool GetProcessTimes(IntPtr h, out long created, out long exited, out long kernel, out long user);
        [DllImport("kernel32.dll")] static extern bool TerminateProcess(IntPtr h, uint code);
        [DllImport("ntdll.dll")] static extern int NtSuspendProcess(IntPtr h);
        [DllImport("ntdll.dll")] static extern int NtResumeProcess(IntPtr h);
        [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)] static extern int RmStartSession(out uint session, int flags, StringBuilder key);
        [DllImport("rstrtmgr.dll")] static extern int RmEndSession(uint session);
        [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)] static extern int RmRegisterResources(uint session, uint nFiles, string[] files, uint nApps, RM_UNIQUE_PROCESS[] apps, uint nServices, string[] services);
        [DllImport("rstrtmgr.dll")] static extern int RmGetList(uint session, out uint needed, ref uint count, [In, Out] RM_PROCESS_INFO[] info, ref uint reasons);
    }
}
