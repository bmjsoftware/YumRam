// One-off check, GitHub's test machines only, never merged. Reads (without stopping or changing it) on what each thread of our own
// YUMRAM process is waiting when a start stands still: the .NET calls, the lock and who holds it, and the PowerShell line.
using System;
using System.Collections.Generic;
using System.Linq;
using Microsoft.Diagnostics.Runtime;

static class StartThreads {
    static int Main(string[] a) {
        int pid = int.Parse(a[0]);
        using (var dt = DataTarget.AttachToProcess(pid, 10000, AttachFlag.NonInvasive)) {
            var rt = dt.ClrVersions[0].CreateRuntime(); var heap = rt.Heap;
            Console.WriteLine("threads: " + rt.Threads.Count + "; heap readable: " + heap.CanWalkHeap);
            foreach (var t in rt.Threads) {
                if (!t.IsAlive) continue;
                var fr = t.StackTrace.Select(f => f.DisplayString).Where(s => !string.IsNullOrEmpty(s)).ToList();
                if (fr.Count == 0) continue;
                Console.WriteLine("== thread " + t.ManagedThreadId + " (" + t.OSThreadId + ") " + (t.IsSTA ? "STA " : "") + (t.IsFinalizer ? "finalizer " : "") + "locks held " + t.LockCount);
                try { foreach (var b in t.BlockingObjects) Console.WriteLine("   waits for " + b.Reason + " " + TypeAt(heap, b.Object) + " " + b.Object.ToString("x") + "; held by " + (b.HasSingleOwner && b.Owner != null ? b.Owner.ManagedThreadId.ToString() : string.Join(",", b.Owners.Where(o => o != null).Select(o => o.ManagedThreadId.ToString()).ToArray())) + (b.Taken ? " (taken)" : "")); } catch (Exception e) { Console.WriteLine("   locks: " + e.Message); }
                try { foreach (var l in ScriptLines(heap, t)) Console.WriteLine("   script: " + l); } catch (Exception e) { Console.WriteLine("   script lines: " + e.Message); }
                foreach (var s in fr.Take(45)) Console.WriteLine("   " + (s.Length > 190 ? s.Substring(0, 190) : s));
            }
            try { foreach (var b in heap.EnumerateBlockingObjects().Where(x => x.Taken || (x.Waiters != null && x.Waiters.Count > 0)).Take(40)) Console.WriteLine("lock " + b.Object.ToString("x") + " " + TypeAt(heap, b.Object) + " " + b.Reason + " held by " + string.Join(",", b.Owners.Where(o => o != null).Select(o => o.ManagedThreadId.ToString()).ToArray()) + "; waiting " + string.Join(",", b.Waiters.Where(o => o != null).Select(o => o.ManagedThreadId.ToString()).ToArray())); } catch (Exception e) { Console.WriteLine("locks: " + e.Message); }
        }
        return 0;
    }
    static string TypeAt(ClrHeap h, ulong o) { try { var t = h.GetObjectType(o); return t == null ? "?" : t.Name; } catch { return "?"; } }
    // PowerShell keeps a FunctionContext for each script function that is running; it knows the script and the line.
    static IEnumerable<string> ScriptLines(ClrHeap h, ClrThread t) {
        var seen = new HashSet<ulong>(); var res = new List<string>();
        foreach (var r in t.EnumerateStackObjects()) {
            if (r.Type == null || r.Type.Name != "System.Management.Automation.Language.FunctionContext" || !seen.Add(r.Object)) continue;
            string name = "?", where = "";
            try {
                var fn = r.Type.GetFieldByName("_functionName"); name = Convert.ToString(fn.GetValue(r.Object));
                int ix = Convert.ToInt32(r.Type.GetFieldByName("_currentSequencePointIndex").GetValue(r.Object));
                ulong arr = Convert.ToUInt64(r.Type.GetFieldByName("_sequencePoints").GetValue(r.Object));
                var at = h.GetObjectType(arr); ulong ext = Convert.ToUInt64(at.GetArrayElementValue(arr, ix)); var et = h.GetObjectType(ext);
                int off = Convert.ToInt32(et.GetFieldByName("_startOffset").GetValue(ext)); ulong ph = Convert.ToUInt64(et.GetFieldByName("_positionHelper").GetValue(ext)); var pt = h.GetObjectType(ph);
                ulong map = Convert.ToUInt64(pt.GetFieldByName("_lineStartMap").GetValue(ph)); var mt = h.GetObjectType(map); int n = mt.GetArrayLength(map), line = 0;
                for (int i = 0; i < n; i++) if (Convert.ToInt32(mt.GetArrayElementValue(map, i)) <= off) line = i + 1; else break;
                string file = Convert.ToString(pt.GetFieldByName("_filename").GetValue(ph));
                where = " " + (string.IsNullOrEmpty(file) ? "" : System.IO.Path.GetFileName(file)) + ":" + line;
            } catch (Exception e) { where = " (" + e.GetType().Name + ")"; }
            res.Add(name + where);
        }
        return res;
    }
}
