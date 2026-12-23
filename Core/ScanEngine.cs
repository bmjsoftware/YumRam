// Copyright (C) 2026 BMJ Software
// YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
//
// 5.27.6: YUMRAM's own scan engine (user: "we want to create our own antivirus ... once ours surpasses theirs").
// No ClamAV, no YARA library, no Microsoft Defender: three detection layers written for YUMRAM.
//   1. Hash database   - known malware by SHA-256 / SHA-1 / MD5 ("hash:size:name" lines, the .hsb/.hdb layout).
//   2. Rule engine     - YARA-language rules: text (ascii, wide, nocase, fullword), hex (wildcards, nibbles, jumps,
//                        alternatives) and regex strings; conditions with and/or/not, counts, offsets, "N of",
//                        filesize, uintN() reads and rule references. Rules using modules (pe., math.) or "for" loops
//                        are skipped and counted, never half-evaluated.
//   3. Containers      - files inside .zip, .gz / .tgz, .tar and ISO / IMG disk images (5.27.9), archives inside
//                        archives up to 3 levels deep; every top file has an entry and byte budget (zip bombs stop).
//   4. Heuristics      - suspicious traits no signature names yet (see class Heuristics): disguised file names,
//                        packed / self-modifying programs with injection imports, script download-and-run chains.
//   5. Memory (5.27.9) - the rules on running programs' private executable memory (injected or unpacked code).
// Fast path: every literal piece of every string gives a 4-byte anchor; one pass over the file looks anchors up in a
// hash table (a 64K bitmap rejects most positions first), and only anchor hits are verified in full.
// C# 5 (the compiler in Windows PowerShell 5.1).
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;

namespace YumScan
{
    public class ScanHit
    {
        public string Path; public string Threat; public string Layer; public string Detail;
        // 5.28.4 (GitHub #15): what exactly was found - checked again before quarantine.
        public string Sha256; public string FileId; public long Size; public bool Changed;
        // 5.28.8 (GitHub #35): which rule file a rule find came from, and whether the rule was written for memory
        // snapshots (rule_usage "memory scan", tag "memory") - YUMRAM's false-alarm check uses both.
        public string RuleFile = ""; public bool MemoryRule;
    }

    // 5.28.4 (GitHub #15): file identity and handle-based quarantine moves. A quarantine opens the file once (other programs
    // may still read it but not change, rename or delete it), proves it is the same file object (volume + file ID) with the
    // same SHA-256 the scan found, and then moves THAT open file - never "whatever is at this path now". Across drives the
    // bytes are copied from the same handle, flushed, re-hashed, and only then is the original deleted through the handle.
    public class VaultResult { public bool Ok; public string Message; public string Sha256; public string FileId; public long Size; public bool Copied; public bool InUse; public bool Changed; }

    public static class FileVault
    {
        [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential, Pack = 4)]
        struct BHFI { public uint Attr; public long Created, Accessed, Written; public uint Volume, SizeHigh, SizeLow, Links, IndexHigh, IndexLow; }
        [System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError = true)]
        static extern bool GetFileInformationByHandle(Microsoft.Win32.SafeHandles.SafeFileHandle h, out BHFI info);
        [System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError = true, CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
        static extern Microsoft.Win32.SafeHandles.SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr sec, uint disp, uint flags, IntPtr tmpl);
        [System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError = true)]
        static extern bool SetFileInformationByHandle(Microsoft.Win32.SafeHandles.SafeFileHandle h, int cls, byte[] info, int size);
        const uint GENERIC_READ = 0x80000000, DELETE = 0x10000, SHARE_READ = 1, OPEN_EXISTING = 3, FLAG_OPEN_REPARSE_POINT = 0x200000, FLAG_SEQUENTIAL = 0x08000000;
        const uint ATTR_REPARSE = 0x400;
        public static bool TestForceCopy;   // tests: take the other-drive path (copy, check, delete) on one drive

        // 5.28.4 (GitHub #15): NTFS alternate data streams ("file.txt:hidden") and links.
        [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential, CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
        struct FINDSTREAM { public long Size; [System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.ByValTStr, SizeConst = 296)] public string Name; }
        [System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError = true, CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
        static extern IntPtr FindFirstStreamW(string name, int level, out FINDSTREAM data, int flags);
        [System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError = true, CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
        static extern bool FindNextStreamW(IntPtr h, out FINDSTREAM data);
        [System.Runtime.InteropServices.DllImport("kernel32.dll")] static extern bool FindClose(IntPtr h);
        [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
        struct TAGINFO { public uint Attr; public uint Tag; }
        [System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError = true)]
        static extern bool GetFileInformationByHandleEx(Microsoft.Win32.SafeHandles.SafeFileHandle h, int cls, out TAGINFO info, int size);
        // "C:\dir\file.txt:name" - a colon after the last backslash.
        public static bool IsStreamPath(string p)
        {
            if (string.IsNullOrEmpty(p)) return false;
            int c = p.LastIndexOf(':'), s = p.LastIndexOf('\\'); return c > s && c > 1;
        }
        // Named data streams of a file (not the file's own content, not Mark-of-the-Web): "name" -> size. Empty when the
        // file system has none (FAT, exFAT, network shares that do not report them).
        public static List<KeyValuePair<string, long>> NamedStreams(string path)
        {
            var l = new List<KeyValuePair<string, long>>(); FINDSTREAM d;
            IntPtr h = FindFirstStreamW(path, 0, out d, 0); if (h == new IntPtr(-1)) return l;
            try
            {
                do
                {
                    string n = d.Name ?? "";   // "::$DATA" (the file itself) or ":name:$DATA"
                    if (!n.EndsWith(":$DATA", StringComparison.OrdinalIgnoreCase)) continue;
                    n = n.Substring(1, n.Length - 7); if (n.Length == 0) continue;
                    if (string.Equals(n, "Zone.Identifier", StringComparison.OrdinalIgnoreCase)) continue;   // where it came from - metadata, not content
                    l.Add(new KeyValuePair<string, long>(n, d.Size));
                } while (FindNextStreamW(h, out d));
            }
            finally { FindClose(h); }
            return l;
        }
        // A symbolic link or junction (opening it would read another place): true. Cloud files (OneDrive), deduplicated
        // and compressed system files also carry a reparse point but are the file itself: false.
        public static bool IsLink(string path)
        {
            using (var h = CreateFileW(path, 0x80, SHARE_READ | 2 | 4, IntPtr.Zero, OPEN_EXISTING, FLAG_OPEN_REPARSE_POINT | 0x02000000, IntPtr.Zero))   // FILE_READ_ATTRIBUTES; folders need BACKUP_SEMANTICS
            {
                TAGINFO t; if (h.IsInvalid || !GetFileInformationByHandleEx(h, 9, out t, 8)) return false;
                if ((t.Attr & ATTR_REPARSE) == 0) return false;
                return t.Tag == 0xA000000C || t.Tag == 0xA0000003 || t.Tag == 0x80000023;   // symlink, junction/mount point, AF_UNIX
            }
        }
        // Online-only cloud file: reading it would download it.
        public static bool IsOnlineOnly(FileAttributes a) { return ((int)a & (0x400000 | 0x1000)) != 0; }   // RECALL_ON_DATA_ACCESS, OFFLINE
        public static FileStream OpenForScan(string path)
        {
            if (!IsStreamPath(path)) return new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 1 << 16, FileOptions.SequentialScan);
            var h = Open(path, GENERIC_READ, SHARE_READ | 2 | 4);
            if (h.IsInvalid) { int e = System.Runtime.InteropServices.Marshal.GetLastWin32Error(); h.Dispose(); throw new IOException(new System.ComponentModel.Win32Exception(e).Message); }
            return new FileStream(h, FileAccess.Read, 1 << 16, false);
        }

        // "volume-fileid|size|written|attributes" from an open handle; null when the file system cannot say.
        public static string State(Microsoft.Win32.SafeHandles.SafeFileHandle h)
        {
            BHFI i; if (h == null || h.IsInvalid || !GetFileInformationByHandle(h, out i)) return null;
            return string.Format("{0:X8}-{1:X8}{2:X8}|{3}|{4}|{5}", i.Volume, i.IndexHigh, i.IndexLow, ((long)i.SizeHigh << 32) | i.SizeLow, i.Written, i.Attr & ~0x20u);
        }
        public static string IdOf(string state) { if (state == null) return null; int k = state.IndexOf('|'); return k < 0 ? state : state.Substring(0, k); }
        static uint AttrOf(string state) { if (state == null) return 0; string[] p = state.Split('|'); uint a; return p.Length > 3 && uint.TryParse(p[3], out a) ? a : 0; }
        public static string IdentityOf(string path)
        {
            using (var h = Open(path, GENERIC_READ, SHARE_READ | 2 | 4)) return h.IsInvalid ? null : IdOf(State(h));
        }

        static Microsoft.Win32.SafeHandles.SafeFileHandle Open(string path, uint access, uint share)
        {
            return CreateFileW(path, access, share, IntPtr.Zero, OPEN_EXISTING, FLAG_OPEN_REPARSE_POINT | FLAG_SEQUENTIAL, IntPtr.Zero);
        }

        static string HashFrom(Stream s, out long n)
        {
            s.Position = 0; n = 0;
            using (var sha = new SHA256CryptoServiceProvider())
            {
                var b = new byte[1 << 20]; int r;
                while ((r = s.Read(b, 0, b.Length)) > 0) { sha.TransformBlock(b, 0, r, null, 0); n += r; }
                sha.TransformFinalBlock(new byte[0], 0, 0);
                var sb = new StringBuilder(64); foreach (byte x in sha.Hash) sb.Append(x.ToString("X2")); return sb.ToString();
            }
        }

        // FILE_RENAME_INFO for the open handle (no overwrite). Error 17 = the destination is on another drive.
        static int RenameHandle(Microsoft.Win32.SafeHandles.SafeFileHandle h, string dest)
        {
            byte[] name = Encoding.Unicode.GetBytes(dest);
            int off = IntPtr.Size == 8 ? 20 : 12;
            var info = new byte[off + name.Length + 2];
            BitConverter.GetBytes(name.Length).CopyTo(info, off - 4);
            name.CopyTo(info, off);
            return SetFileInformationByHandle(h, 3, info, info.Length) ? 0 : System.Runtime.InteropServices.Marshal.GetLastWin32Error();
        }
        // Deletes the open file (FileDispositionInfoEx, ignoring read-only; falls back to FileDispositionInfo).
        static bool DeleteHandle(Microsoft.Win32.SafeHandles.SafeFileHandle h)
        {
            if (SetFileInformationByHandle(h, 21, BitConverter.GetBytes(0x1 | 0x10), 4)) return true;
            return SetFileInformationByHandle(h, 4, new byte[] { 1, 0, 0, 0 }, 4);
        }

        // Moves the file at 'path' to 'dest' (which must not exist) only if it is still the object the scan found.
        // expectSha256 / expectFileId may be empty (no scan result to compare with, e.g. Guard or ransomware protection).
        public static VaultResult MoveVerified(string path, string dest, string expectSha256, string expectFileId)
        {
            var r = new VaultResult();
            using (var h = Open(path, GENERIC_READ | DELETE, SHARE_READ))
            {
                if (h.IsInvalid)
                {
                    int e = System.Runtime.InteropServices.Marshal.GetLastWin32Error();
                    r.InUse = e == 32 || e == 33;
                    r.Message = e == 2 || e == 3 ? "The file is not there any more." : r.InUse ? "The file is in use by another program. Close that program (or restart the PC) and try again." : e == 5 ? "Windows did not allow it (the file is in a protected folder). Run YUMRAM as administrator." : new System.ComponentModel.Win32Exception(e).Message;
                    return r;
                }
                string st = State(h); r.FileId = IdOf(st);
                if ((AttrOf(st) & ATTR_REPARSE) != 0) { r.Message = "This is a link to another file, not the file itself. Scan the folder it points to."; return r; }
                if (!string.IsNullOrEmpty(expectFileId) && r.FileId != null && !string.Equals(expectFileId, r.FileId, StringComparison.OrdinalIgnoreCase)) { r.Changed = true; r.Message = "A different file is at this place now. Scan again before moving anything."; return r; }
                using (var fs = new FileStream(h, FileAccess.Read, 1 << 16, false))
                {
                    long n; r.Sha256 = HashFrom(fs, out n); r.Size = n;
                    if (!string.IsNullOrEmpty(expectSha256) && !string.Equals(expectSha256, r.Sha256, StringComparison.OrdinalIgnoreCase)) { r.Changed = true; r.Message = "The file changed after the scan. Scan it again before moving it."; return r; }
                    if (File.Exists(dest) || Directory.Exists(dest)) { r.Message = "The destination already exists: " + dest; return r; }
                    // A data stream cannot be renamed to another file: it is copied out, checked, and the stream deleted.
                    int err = TestForceCopy || IsStreamPath(path) ? 17 : RenameHandle(h, dest);
                    if (err == 0) { r.Ok = true; return r; }
                    if (err != 17) { r.Message = new System.ComponentModel.Win32Exception(err).Message; return r; }
                    // Another drive: copy from this same open file, flush, check, then delete the original through the handle.
                    string tmp = dest + ".partial";
                    try
                    {
                        using (var o = new FileStream(tmp, FileMode.CreateNew, FileAccess.ReadWrite, FileShare.None))
                        {
                            fs.Position = 0; fs.CopyTo(o); o.Flush(true);
                            long m; string got = HashFrom(o, out m);
                            if (got != r.Sha256 || m != r.Size) throw new IOException("the copy in quarantine does not match the original");
                        }
                        File.Move(tmp, dest);
                    }
                    catch (Exception ex) { try { File.Delete(tmp); } catch { } r.Message = "Copying into quarantine failed: " + ex.Message; return r; }
                    if (!DeleteHandle(h))
                    {
                        int e = System.Runtime.InteropServices.Marshal.GetLastWin32Error();
                        try { File.Delete(dest); } catch { }
                        r.Message = "The original could not be removed (" + new System.ComponentModel.Win32Exception(e).Message + "). Nothing was changed."; return r;
                    }
                    r.Ok = true; r.Copied = true; return r;
                }
            }
        }

        // Hash of a stored quarantine file (null when it cannot be opened).
        public static string HashOf(string path)
        {
            using (var h = Open(path, GENERIC_READ, SHARE_READ))
            {
                if (h.IsInvalid) return null;
                using (var fs = new FileStream(h, FileAccess.Read, 1 << 16, false)) { long n; return HashFrom(fs, out n); }
            }
        }

        // Deletes a stored quarantine file only if it still has the recorded hash (or none was recorded).
        public static VaultResult DeleteVerified(string path, string expectSha256)
        {
            var r = new VaultResult();
            using (var h = Open(path, GENERIC_READ | DELETE, SHARE_READ))
            {
                if (h.IsInvalid) { int e = System.Runtime.InteropServices.Marshal.GetLastWin32Error(); r.Ok = e == 2; r.Message = e == 2 ? "Already gone." : new System.ComponentModel.Win32Exception(e).Message; return r; }
                using (var fs = new FileStream(h, FileAccess.Read, 1 << 16, false))
                {
                    long n; r.Sha256 = HashFrom(fs, out n); r.Size = n;
                    if (!string.IsNullOrEmpty(expectSha256) && !string.Equals(expectSha256, r.Sha256, StringComparison.OrdinalIgnoreCase)) { r.Changed = true; r.Message = "The file in quarantine is not the one that was put there; it was left alone."; return r; }
                    if (!DeleteHandle(h)) { r.Message = new System.ComponentModel.Win32Exception(System.Runtime.InteropServices.Marshal.GetLastWin32Error()).Message; return r; }
                    r.Ok = true; return r;
                }
            }
        }
    }

    public class LoadReport
    {
        public int Files; public int Rules; public int Skipped; public int Hashes; public List<string> Problems = new List<string>();
    }

    internal class Seg
    {
        public byte[] B; public byte[] M; public int MinGap; public int MaxGap;   // gap BEFORE this segment
    }

    internal class Variant
    {
        public List<Seg> Segs = new List<Seg>(); public bool NoCase; public bool FullWord;
    }

    internal class StrDef
    {
        public string Id; public int Kind; // 0 literal (text/hex), 1 regex
        public List<Variant> Variants = new List<Variant>();
        public Regex Rx; public Regex RxBig; public bool RxWide; public bool RxAscii = true; public List<byte[]> RxAnchors; public bool RxAnchorNoCase;
        public bool FullWord;
        public bool RxLongReach;   // a {n,m} bound over 1024: may reach past the window around its literal piece
        // 5.28.8 (GitHub #35): a regex with no literal of 4+ characters still needs one of these shorter ones (2-3
        // characters, lower case when the regex ignores case) in every match. Null = not known.
        public List<byte[]> RxShort;
        // 5.28.9 (GitHub #59): sets of whole literals; every match holds one literal of each set (lower case when the regex
        // ignores case; plain ASCII only). A piece of text that lacks a set cannot hold a match. Null = not known.
        public List<LitSet> RxLitSets;
    }

    internal class LitSet
    {
        public List<byte[]> L = new List<byte[]>(); public bool[] First = new bool[256]; public int Min = int.MaxValue;
        public static LitSet Make(List<string> lits)
        {
            if (lits == null || lits.Count == 0) return null;
            var s = new LitSet();
            foreach (string l in lits) { if (l.Length == 0) return null; foreach (char ch in l) if (ch > 127) return null; byte[] b = Encoding.ASCII.GetBytes(l); s.L.Add(b); s.First[b[0]] = true; s.Min = Math.Min(s.Min, b.Length); }
            return s;
        }
    }

    internal class Rule
    {
        public string Name; public string Description = ""; public bool Private; public bool Global;
        public List<StrDef> Strings = new List<StrDef>(); public Node Cond; public int Index; public bool NeedsString;
        public bool Referenced;   // another rule names this one in its condition
        public string Source = ""; public bool MemoryOnly;   // 5.28.8 (#35): its rule file; written for memory snapshots
    }

    internal class Anchor
    {
        public StrDef S; public Variant V; public int Seg; public int Off; public int Len;
        // 5.28.9 (GitHub #59): 8 bytes of the anchor's own segment, as a quick test before the full check (Verify): a
        // place where they differ cannot match. ProbeOff is counted from the anchor's position; ProbeMask 0 = no test.
        public int ProbeOff; public ulong ProbeMask, ProbeVal;
        public void SetProbe()
        {
            ProbeMask = 0; if (V == null) return;
            Seg sg = V.Segs[Seg]; int n = sg.B.Length, best = -1, bestBits = 0;
            for (int q = 0; q + 8 <= n || (q == 0 && n > 0); q++)
            {
                int bits = 0; for (int j = q; j < q + 8 && j < n; j++) { int m = sg.M[j] & (V.NoCase ? 0xDF : 0xFF); while (m != 0) { bits += m & 1; m >>= 1; } }
                if (bits > bestBits) { bestBits = bits; best = q; }
                if (q + 8 >= n) break;
            }
            if (best < 0) return;
            ulong mask = 0, val = 0;
            for (int j = 0; j < 8 && best + j < n; j++)
            {
                // In lower case a letter can be either case, so its case bit (0x20) is left out of the test.
                ulong m = (ulong)(sg.M[best + j] & (V.NoCase ? 0xDF : 0xFF));
                mask |= m << (8 * j); val |= (ulong)(sg.B[best + j] & (int)m) << (8 * j);
            }
            ProbeOff = best - Off; ProbeMask = mask; ProbeVal = val;
        }
    }

    // ------------------------------------------------------------------ condition tree
    // YARA semantics: a value that does not exist (pe.* on a file that is not a program, an offset past the end) is
    // "undefined"; it makes the comparison around it false, and "a or b" is still true when one side is.
    internal class Undef : Exception { }

    internal abstract class Node
    {
        public abstract long Eval(Ctx c);
        public virtual bool IsStr { get { return false; } }
        public virtual string EvalStr(Ctx c) { return Eval(c).ToString(); }
        public virtual double EvalDbl(Ctx c) { return Eval(c); }
        public virtual bool IsDbl { get { return false; } }
    }

    internal class Ctx
    {
        public byte[] Buf; public int Len; public long FileSize;
        public Dictionary<StrDef, List<int>> Hits; public Engine E; public Dictionary<Rule, bool> RuleDone = new Dictionary<Rule, bool>();
        public Dictionary<string, object> Vars = new Dictionary<string, object>(StringComparer.Ordinal);
        public StrDef CurStr;   // "$" inside "for ... of ... : ( ... )"
        // 5.28.4 (GitHub #11): hash.md5(offset, size) and friends, worked out once per file. Rules that compare every PE
        // section's hash with a list asked for the same hash up to 9 times each - 200 ms for some programs.
        public Dictionary<string, string> HashMemo = new Dictionary<string, string>(StringComparer.Ordinal);
        PeInfo pe; bool peDone;
        public PeInfo Pe { get { if (!peDone) { pe = PeInfo.Parse(Buf, Len); peDone = true; } return pe; } }
        public PeInfo PeOrUndef { get { PeInfo p = Pe; if (p == null) throw new Undef(); return p; } }
        public List<int> HitsOf(StrDef s) { if (s == null) s = CurStr; List<int> l; return s != null && Hits.TryGetValue(s, out l) ? l : null; }
    }

    internal class Num : Node { public long V; public Num(long v) { V = v; } public override long Eval(Ctx c) { return V; } }
    internal class Dbl : Node { public double V; public Dbl(double v) { V = v; } public override long Eval(Ctx c) { return (long)V; } public override double EvalDbl(Ctx c) { return V; } public override bool IsDbl { get { return true; } } }
    internal class StrLit : Node { public string V; public StrLit(string v) { V = v; } public override long Eval(Ctx c) { return V.Length > 0 ? 1 : 0; } public override bool IsStr { get { return true; } } public override string EvalStr(Ctx c) { return V; } }
    internal class FileSizeN : Node { public override long Eval(Ctx c) { return c.FileSize; } }
    internal class Bin : Node
    {
        public string Op; public Node A, B;
        static bool Truth(Node n, Ctx c) { try { return n.Eval(c) != 0; } catch (Undef) { return false; } }
        public override long Eval(Ctx c)
        {
            if (Op == "and") return (Truth(A, c) && Truth(B, c)) ? 1 : 0;
            if (Op == "or") return (Truth(A, c) || Truth(B, c)) ? 1 : 0;
            if (A.IsStr || B.IsStr)
            {
                string x = A.EvalStr(c), y = B.EvalStr(c);
                switch (Op)
                {
                    case "==": return string.Equals(x, y, StringComparison.Ordinal) ? 1 : 0;
                    case "!=": return string.Equals(x, y, StringComparison.Ordinal) ? 0 : 1;
                    case "iequals": return string.Equals(x, y, StringComparison.OrdinalIgnoreCase) ? 1 : 0;
                    case "contains": return x.IndexOf(y, StringComparison.Ordinal) >= 0 ? 1 : 0;
                    case "icontains": return x.IndexOf(y, StringComparison.OrdinalIgnoreCase) >= 0 ? 1 : 0;
                    case "startswith": return x.StartsWith(y, StringComparison.Ordinal) ? 1 : 0;
                    case "istartswith": return x.StartsWith(y, StringComparison.OrdinalIgnoreCase) ? 1 : 0;
                    case "endswith": return x.EndsWith(y, StringComparison.Ordinal) ? 1 : 0;
                    case "iendswith": return x.EndsWith(y, StringComparison.OrdinalIgnoreCase) ? 1 : 0;
                }
                return 0;
            }
            if (A.IsDbl || B.IsDbl)
            {
                double x = A.EvalDbl(c), y = B.EvalDbl(c);
                switch (Op)
                {
                    case "==": return x == y ? 1 : 0; case "!=": return x != y ? 1 : 0;
                    case "<": return x < y ? 1 : 0; case ">": return x > y ? 1 : 0;
                    case "<=": return x <= y ? 1 : 0; case ">=": return x >= y ? 1 : 0;
                }
            }
            long a = A.Eval(c), b = B.Eval(c);
            switch (Op)
            {
                case "==": return a == b ? 1 : 0; case "!=": return a != b ? 1 : 0;
                case "<": return a < b ? 1 : 0; case ">": return a > b ? 1 : 0;
                case "<=": return a <= b ? 1 : 0; case ">=": return a >= b ? 1 : 0;
                case "+": return a + b; case "-": return a - b; case "*": return a * b;
                case "\\": if (b == 0) throw new Undef(); return a / b;
                case "%": if (b == 0) throw new Undef(); return a % b;
                case "&": return a & b; case "|": return a | b; case "^": return a ^ b;
                case "<<": return a << (int)b; case ">>": return a >> (int)b;
            }
            return 0;
        }
        public override bool IsDbl { get { return (Op == "+" || Op == "-" || Op == "*" || Op == "\\") && (A.IsDbl || B.IsDbl); } }
        public override double EvalDbl(Ctx c)
        {
            if (!IsDbl) return Eval(c);
            double a = A.EvalDbl(c), b = B.EvalDbl(c);
            switch (Op) { case "+": return a + b; case "-": return a - b; case "*": return a * b; case "\\": if (b == 0) throw new Undef(); return a / b; }
            return 0;
        }
    }
    internal class MatchesN : Node
    {
        public Node A; public Regex Rx;
        public override long Eval(Ctx c) { try { return Rx.IsMatch(A.EvalStr(c)) ? 1 : 0; } catch (RegexMatchTimeoutException) { Engine.tCut = true; return 0; } }
    }
    internal class Un : Node
    {
        public string Op; public Node A;
        public override long Eval(Ctx c) { long a = A.Eval(c); if (Op == "not") return a == 0 ? 1 : 0; if (Op == "-") return -a; if (Op == "~") return ~a; return a; }
        public override bool IsDbl { get { return Op == "-" && A.IsDbl; } }
        public override double EvalDbl(Ctx c) { return Op == "-" ? -A.EvalDbl(c) : Eval(c); }
    }
    internal class StrRef : Node
    {
        public StrDef S; public Node At; public Node InLo, InHi;
        public override long Eval(Ctx c)
        {
            List<int> h = c.HitsOf(S); if (h == null || h.Count == 0) return 0;
            if (At != null) { long a = At.Eval(c); foreach (int o in h) if (o == a) return 1; return 0; }
            if (InLo != null) { long lo = InLo.Eval(c), hi = InHi.Eval(c); foreach (int o in h) if (o >= lo && o <= hi) return 1; return 0; }
            return 1;
        }
    }
    internal class StrCount : Node
    {
        public StrDef S; public Node InLo, InHi;
        public override long Eval(Ctx c)
        {
            List<int> h = c.HitsOf(S); if (h == null) return 0;
            if (InLo == null) return h.Count;
            long lo = InLo.Eval(c), hi = InHi.Eval(c); int n = 0; foreach (int o in h) if (o >= lo && o <= hi) n++; return n;
        }
    }
    internal class StrOffset : Node
    {
        public StrDef S; public Node I;
        public override long Eval(Ctx c) { List<int> h = c.HitsOf(S); long i = I == null ? 1 : I.Eval(c); if (h == null || i < 1 || i > h.Count) throw new Undef(); return h[(int)i - 1]; }
    }
    internal class ReadInt : Node
    {
        public int Size; public bool Signed; public bool Big; public Node Off;
        public override long Eval(Ctx c)
        {
            long o = Off.Eval(c); if (o < 0 || o + Size > c.Len) throw new Undef();
            ulong v = 0;
            for (int i = 0; i < Size; i++) { int k = Big ? i : Size - 1 - i; v = (v << 8) | c.Buf[o + k]; }
            if (!Signed) return (long)v;
            if (Size == 1) return (sbyte)v; if (Size == 2) return (short)v; return (int)v;
        }
    }
    internal class OfN : Node
    {
        public Node Quant; public int Mode; // 0 number, 1 any, 2 all, 3 none ; percent when Percent
        public bool Percent; public List<StrDef> Set; public List<Rule> RuleSet;
        public Node Body;   // "for <quant> of <set> : ( body )" - body is evaluated with "$" bound to each string
        public override long Eval(Ctx c)
        {
            int total = Set != null ? Set.Count : RuleSet.Count, n = 0;
            if (Set != null)
            {
                foreach (StrDef s in Set)
                {
                    if (Body == null) { List<int> h = c.HitsOf(s); if (h != null && h.Count > 0) n++; continue; }
                    StrDef keep = c.CurStr; c.CurStr = s;
                    try { if (Body.Eval(c) != 0) n++; } catch (Undef) { } finally { c.CurStr = keep; }
                }
            }
            else { foreach (Rule r in RuleSet) if (c.E.RuleMatches(r, c)) n++; }
            return Quantify(Mode, Quant, Percent, n, total, c);
        }
        internal static long Quantify(int mode, Node quant, bool percent, int n, int total, Ctx c)
        {
            if (mode == 1) return n >= 1 ? 1 : 0;
            if (mode == 2) return (n == total && total > 0) ? 1 : 0;
            if (mode == 3) return n == 0 ? 1 : 0;
            long q = quant.Eval(c); if (percent) q = (long)Math.Ceiling(total * q / 100.0);
            return n >= q ? 1 : 0;
        }
    }
    // for <quant> <var> in (<lo>..<hi>) : ( body )   and   for <quant> <var> in pe.sections : ( body )
    internal class ForIn : Node
    {
        public int Mode; public Node Quant; public bool Percent; public string Var; public Node Lo, Hi; public bool Sections; public List<Node> Items; public Node Body;
        public override long Eval(Ctx c)
        {
            var values = new List<object>();
            if (Sections) { foreach (PeSection s in c.PeOrUndef.Sections) values.Add(s); }
            else if (Items != null) { foreach (Node it in Items) values.Add(it.IsStr ? (object)it.EvalStr(c) : (object)it.Eval(c)); }
            else { long lo = Lo.Eval(c), hi = Hi.Eval(c); if (hi - lo > 100000) throw new Undef(); for (long i = lo; i <= hi; i++) values.Add(i); }
            int n = 0; object keep; bool had = c.Vars.TryGetValue(Var, out keep);
            try
            {
                foreach (object v in values)
                {
                    c.Vars[Var] = v;
                    try { if (Body.Eval(c) != 0) n++; } catch (Undef) { }
                    if (Mode == 1 && n > 0) break;
                }
            }
            finally { if (had) c.Vars[Var] = keep; else c.Vars.Remove(Var); }
            return OfN.Quantify(Mode, Quant, Percent, n, values.Count, c);
        }
    }
    internal class VarRef : Node
    {
        public string Name; public string Field;   // Field: section field when the variable is a pe section
        object Get(Ctx c) { object v; if (!c.Vars.TryGetValue(Name, out v)) throw new Undef(); return v; }
        public override long Eval(Ctx c)
        {
            object v = Get(c);
            if (Field != null) { PeSection s = v as PeSection; if (s == null) throw new Undef(); return s.Num(Field); }
            if (v is long) return (long)v; if (v is string) return ((string)v).Length > 0 ? 1 : 0; throw new Undef();
        }
        public bool StrHint;
        public override bool IsStr { get { return StrHint || Field == "name"; } }
        public override string EvalStr(Ctx c)
        {
            object v = Get(c);
            if (Field != null) { PeSection s = v as PeSection; if (s == null) throw new Undef(); if (Field == "name") return s.Name; return s.Num(Field).ToString(); }
            return v.ToString();
        }
    }
    internal class RuleRef : Node { public Rule R; public override long Eval(Ctx c) { return c.E.RuleMatches(R, c) ? 1 : 0; } }

    internal class Unsupported : Exception { public Unsupported(string m) : base(m) { } }

    // ------------------------------------------------------------------ modules: pe, math, hash
    internal class PeSection
    {
        public string Name = ""; public long VirtualAddress, VirtualSize, RawOffset, RawSize, Characteristics;
        public long Num(string f)
        {
            switch (f)
            {
                case "virtual_address": return VirtualAddress; case "virtual_size": return VirtualSize;
                case "raw_data_offset": return RawOffset; case "raw_data_size": return RawSize; case "characteristics": return Characteristics;
            }
            throw new Undef();
        }
    }

    // A careful reader of Windows program files (every offset checked). Only what rules ask about.
    internal class PeInfo
    {
        public long Machine, NumberOfSections, Timestamp, Characteristics, EntryPoint = -1, EntryPointRva, ImageBase, Subsystem, DllCharacteristics;
        public long SizeOfImage, SizeOfHeaders, Checksum, LinkerMajor, LinkerMinor, NumberOfSignatures, NumberOfResources, OverlayOffset, OverlaySize;
        public bool Is64, IsDotNet;
        public List<PeSection> Sections = new List<PeSection>();
        public List<string[]> Imports = new List<string[]>();   // { dll (lower), function or "", ordinal or "" }
        public List<string> Exports = new List<string>();
        public int ImportedDlls;
        string imphash;
        byte[] b; int len;

        long U16(long o) { return o >= 0 && o + 2 <= len ? (long)(b[o] | b[o + 1] << 8) : -1; }
        long U32(long o) { return o >= 0 && o + 4 <= len ? (long)(uint)(b[o] | b[o + 1] << 8 | b[o + 2] << 16 | b[o + 3] << 24) : -1; }
        long U64(long o) { long lo = U32(o), hi = U32(o + 4); return lo < 0 || hi < 0 ? -1 : (long)((ulong)lo | (ulong)hi << 32); }
        string CStr(long o, int max) { if (o < 0 || o >= len) return null; int e = (int)o; while (e < len && e - o < max && b[e] != 0) e++; return Encoding.ASCII.GetString(b, (int)o, e - (int)o); }

        public long RvaToOffset(long rva)
        {
            if (rva < 0) return -1;
            foreach (PeSection s in Sections)
            {
                long size = Math.Max(s.VirtualSize, s.RawSize);
                if (rva >= s.VirtualAddress && rva < s.VirtualAddress + size) { long o = s.RawOffset + (rva - s.VirtualAddress); return o < len ? o : -1; }
            }
            return rva < SizeOfHeaders && rva < len ? rva : -1;
        }

        public static PeInfo Parse(byte[] buf, int len)
        {
            try
            {
                if (len < 64 || buf[0] != 'M' || buf[1] != 'Z') return null;
                var p = new PeInfo(); p.b = buf; p.len = len;
                long e = p.U32(0x3C); if (e < 0 || e + 24 > len || buf[e] != 'P' || buf[e + 1] != 'E' || buf[e + 2] != 0 || buf[e + 3] != 0) return null;
                p.Machine = p.U16(e + 4); p.NumberOfSections = p.U16(e + 6); p.Timestamp = p.U32(e + 8);
                long optSize = p.U16(e + 20); p.Characteristics = p.U16(e + 22);
                long opt = e + 24; long magic = p.U16(opt); p.Is64 = magic == 0x20B;
                p.LinkerMajor = opt + 2 < len ? buf[opt + 2] : 0; p.LinkerMinor = opt + 3 < len ? buf[opt + 3] : 0;
                p.EntryPointRva = p.U32(opt + 16);
                p.ImageBase = p.Is64 ? p.U64(opt + 24) : p.U32(opt + 28);
                p.SizeOfImage = p.U32(opt + 56); p.SizeOfHeaders = p.U32(opt + 60); p.Checksum = p.U32(opt + 64);
                p.Subsystem = p.U16(opt + 68); p.DllCharacteristics = p.U16(opt + 70);
                long nDirs = p.Is64 ? p.U32(opt + 108) : p.U32(opt + 92); long dirs = p.Is64 ? opt + 112 : opt + 96;
                long secTab = opt + optSize; long lastRawEnd = p.SizeOfHeaders;
                for (int i = 0; i < Math.Min(p.NumberOfSections, 96); i++)
                {
                    long so = secTab + i * 40; if (so + 40 > len) break;
                    var s = new PeSection(); s.Name = p.CStr(so, 8) ?? "";
                    s.VirtualSize = p.U32(so + 8); s.VirtualAddress = p.U32(so + 12); s.RawSize = p.U32(so + 16); s.RawOffset = p.U32(so + 20); s.Characteristics = p.U32(so + 36);
                    p.Sections.Add(s); if (s.RawOffset + s.RawSize > lastRawEnd) lastRawEnd = s.RawOffset + s.RawSize;
                }
                p.EntryPoint = p.RvaToOffset(p.EntryPointRva);
                if (lastRawEnd < len) { p.OverlayOffset = lastRawEnd; p.OverlaySize = len - lastRawEnd; }
                Func<int, long[]> dir = delegate (int i) { if (i >= nDirs) return new long[] { 0, 0 }; return new long[] { p.U32(dirs + i * 8), p.U32(dirs + i * 8 + 4) }; };
                // imports
                long[] imp = dir(1);
                if (imp[0] > 0 && imp[1] > 0)
                {
                    long d = p.RvaToOffset(imp[0]);
                    for (int i = 0; d >= 0 && i < 512; i++, d += 20)
                    {
                        long oft = p.U32(d), nameRva = p.U32(d + 12), ft = p.U32(d + 16); if (nameRva <= 0 && oft <= 0 && ft <= 0) break;
                        string dll = p.CStr(p.RvaToOffset(nameRva), 256); if (dll == null) break; dll = dll.ToLowerInvariant(); p.ImportedDlls++;
                        long th = p.RvaToOffset(oft > 0 ? oft : ft); int step = p.Is64 ? 8 : 4;
                        for (int k = 0; th >= 0 && k < 4096; k++, th += step)
                        {
                            long v = p.Is64 ? p.U64(th) : p.U32(th); if (v == 0 || v == -1) break;
                            bool byOrd = p.Is64 ? (v & long.MinValue) != 0 : (v & 0x80000000L) != 0;
                            if (byOrd) p.Imports.Add(new[] { dll, "", (v & 0xFFFF).ToString() });
                            else { string fn = p.CStr(p.RvaToOffset(v & 0x7FFFFFFF) + 2, 512); if (fn != null) p.Imports.Add(new[] { dll, fn, "" }); }
                        }
                    }
                }
                // exports
                long[] exp = dir(0);
                if (exp[0] > 0 && exp[1] > 0)
                {
                    long ed = p.RvaToOffset(exp[0]); long nNames = p.U32(ed + 24), names = p.RvaToOffset(p.U32(ed + 32));
                    for (int i = 0; ed >= 0 && names >= 0 && i < Math.Min(nNames, 20000); i++) { string n = p.CStr(p.RvaToOffset(p.U32(names + i * 4)), 512); if (n != null) p.Exports.Add(n); }
                }
                long[] clr = dir(14); p.IsDotNet = clr[0] > 0 && clr[1] > 0;
                long[] sec = dir(4); p.NumberOfSignatures = (sec[0] > 0 && sec[1] > 0) ? 1 : 0;
                long[] res = dir(2); if (res[0] > 0 && res[1] > 0) { long ro = p.RvaToOffset(res[0]); if (ro >= 0) p.NumberOfResources = p.CountResources(ro, ro, 0); }
                return p;
            }
            catch (Exception) { return null; }
        }

        long CountResources(long root, long dirOff, int depth)
        {
            if (depth > 3) return 0;
            long n = U16(dirOff + 12) + U16(dirOff + 14); if (n < 0 || n > 4096) return 0; long count = 0;
            for (int i = 0; i < n; i++)
            {
                long off = U32(dirOff + 16 + i * 8 + 4); if (off < 0) break;
                if ((off & 0x80000000L) != 0) count += CountResources(root, root + (off & 0x7FFFFFFF), depth + 1); else count++;
            }
            return count;
        }

        public string ImpHash()
        {
            if (imphash != null) return imphash;
            var parts = new List<string>();
            foreach (string[] im in Imports)
            {
                string lib = im[0]; foreach (string x in new[] { ".dll", ".ocx", ".sys" }) if (lib.EndsWith(x)) { lib = lib.Substring(0, lib.Length - 4); break; }
                parts.Add(lib + "." + (im[1].Length > 0 ? im[1].ToLowerInvariant() : "ord" + im[2]));
            }
            using (var m = new MD5CryptoServiceProvider()) { var sb = new StringBuilder(); foreach (byte x in m.ComputeHash(Encoding.ASCII.GetBytes(string.Join(",", parts)))) sb.Append(x.ToString("x2")); imphash = sb.ToString(); }
            return imphash;
        }

        public static readonly Dictionary<string, long> Constants = new Dictionary<string, long>(StringComparer.Ordinal)
        {
            {"MACHINE_UNKNOWN",0},{"MACHINE_I386",0x14c},{"MACHINE_AMD64",0x8664},{"MACHINE_ARM",0x1c0},{"MACHINE_ARMNT",0x1c4},{"MACHINE_ARM64",0xaa64},{"MACHINE_IA64",0x200},
            {"RELOCS_STRIPPED",0x1},{"EXECUTABLE_IMAGE",0x2},{"LINE_NUMS_STRIPPED",0x4},{"LOCAL_SYMS_STRIPPED",0x8},{"AGGRESIVE_WS_TRIM",0x10},{"LARGE_ADDRESS_AWARE",0x20},
            {"BYTES_REVERSED_LO",0x80},{"MACHINE_32BIT",0x100},{"DEBUG_STRIPPED",0x200},{"REMOVABLE_RUN_FROM_SWAP",0x400},{"NET_RUN_FROM_SWAP",0x800},{"SYSTEM",0x1000},{"DLL",0x2000},{"UP_SYSTEM_ONLY",0x4000},{"BYTES_REVERSED_HI",0x8000},
            {"SUBSYSTEM_UNKNOWN",0},{"SUBSYSTEM_NATIVE",1},{"SUBSYSTEM_WINDOWS_GUI",2},{"SUBSYSTEM_WINDOWS_CUI",3},{"SUBSYSTEM_OS2_CUI",5},{"SUBSYSTEM_POSIX_CUI",7},{"SUBSYSTEM_EFI_APPLICATION",10},
            {"DYNAMIC_BASE",0x40},{"FORCE_INTEGRITY",0x80},{"NX_COMPAT",0x100},{"NO_ISOLATION",0x200},{"NO_SEH",0x400},{"NO_BIND",0x800},{"WDM_DRIVER",0x2000},{"TERMINAL_SERVER_AWARE",0x8000},{"HIGH_ENTROPY_VA",0x20},{"GUARD_CF",0x4000},
            {"SECTION_CNT_CODE",0x20},{"SECTION_CNT_INITIALIZED_DATA",0x40},{"SECTION_CNT_UNINITIALIZED_DATA",0x80},{"SECTION_MEM_DISCARDABLE",0x2000000},{"SECTION_MEM_NOT_CACHED",0x4000000},
            {"SECTION_MEM_NOT_PAGED",0x8000000},{"SECTION_MEM_SHARED",0x10000000},{"SECTION_MEM_EXECUTE",0x20000000},{"SECTION_MEM_READ",0x40000000},{"SECTION_MEM_WRITE",unchecked((long)0x80000000L)},
            {"IMAGE_DIRECTORY_ENTRY_EXPORT",0},{"IMAGE_DIRECTORY_ENTRY_IMPORT",1},{"IMAGE_DIRECTORY_ENTRY_RESOURCE",2},{"IMAGE_DIRECTORY_ENTRY_SECURITY",4},
        };

        public long Field(string f)
        {
            switch (f)
            {
                case "machine": return Machine; case "number_of_sections": return NumberOfSections; case "timestamp": return Timestamp;
                case "characteristics": return Characteristics; case "entry_point": if (EntryPoint < 0) throw new Undef(); return EntryPoint;
                case "entry_point_raw": return EntryPointRva; case "image_base": return ImageBase; case "subsystem": return Subsystem;
                case "dll_characteristics": return DllCharacteristics; case "size_of_image": return SizeOfImage; case "size_of_headers": return SizeOfHeaders;
                case "checksum": return Checksum; case "number_of_signatures": return NumberOfSignatures; case "is_signed": return NumberOfSignatures > 0 ? 1 : 0;
                case "number_of_resources": return NumberOfResources; case "number_of_imports": return ImportedDlls; case "number_of_imported_functions": return Imports.Count;
                case "number_of_exports": return Exports.Count; case "linker_version.major": return LinkerMajor; case "linker_version.minor": return LinkerMinor;
                case "overlay.offset": return OverlayOffset; case "overlay.size": return OverlaySize; case "is_pe": return 1;
            }
            long k; if (Constants.TryGetValue(f, out k)) return k;
            throw new Undef();
        }
        public static bool KnownField(string f)
        {
            return Constants.ContainsKey(f) || Array.IndexOf(new[] { "machine", "number_of_sections", "timestamp", "characteristics", "entry_point", "entry_point_raw", "image_base", "subsystem", "dll_characteristics", "size_of_image", "size_of_headers", "checksum", "number_of_signatures", "is_signed", "number_of_resources", "number_of_imports", "number_of_imported_functions", "number_of_exports", "linker_version.major", "linker_version.minor", "overlay.offset", "overlay.size", "is_pe" }, f) >= 0;
        }
    }

    internal class PeField : Node
    {
        public string F;
        public override long Eval(Ctx c)
        {
            if (F == "is_pe") return c.Pe != null ? 1 : 0;
            long k; if (PeInfo.Constants.TryGetValue(F, out k)) return k;   // constants exist for every file
            return c.PeOrUndef.Field(F);
        }
    }
    internal class PeSectionField : Node
    {
        public Node Index; public string F;
        PeSection Sec(Ctx c) { PeInfo p = c.PeOrUndef; long i = Index.Eval(c); if (i < 0 || i >= p.Sections.Count) throw new Undef(); return p.Sections[(int)i]; }
        public override long Eval(Ctx c) { return Sec(c).Num(F); }
        public override bool IsStr { get { return F == "name"; } }
        public override string EvalStr(Ctx c) { PeSection s = Sec(c); return F == "name" ? s.Name : s.Num(F).ToString(); }
    }
    internal class PeFunc : Node
    {
        public string F; public List<Node> Args = new List<Node>(); public Regex Rx1, Rx2;
        public override bool IsStr { get { return F == "imphash"; } }
        public override string EvalStr(Ctx c) { if (F == "imphash") return c.PeOrUndef.ImpHash(); return Eval(c).ToString(); }
        public override long Eval(Ctx c)
        {
            PeInfo p = c.PeOrUndef;
            switch (F)
            {
                case "is_dll": return (p.Characteristics & 0x2000) != 0 ? 1 : 0;
                case "is_32bit": return !p.Is64 ? 1 : 0;
                case "is_64bit": return p.Is64 ? 1 : 0;
                case "imports":
                    {
                        if (Rx1 != null)
                        {
                            int n = 0; foreach (string[] im in p.Imports) if (Rx1.IsMatch(im[0]) && (Rx2 == null || Rx2.IsMatch(im[1]))) n++;
                            return n;
                        }
                        string dll = Args[0].EvalStr(c).ToLowerInvariant();
                        if (Args.Count == 1) { foreach (string[] im in p.Imports) if (im[0] == dll) return 1; return 0; }
                        if (Args[1].IsStr) { string fn = Args[1].EvalStr(c); foreach (string[] im in p.Imports) if (im[0] == dll && string.Equals(im[1], fn, StringComparison.OrdinalIgnoreCase)) return 1; return 0; }
                        string ord = Args[1].Eval(c).ToString(); foreach (string[] im in p.Imports) if (im[0] == dll && im[2] == ord) return 1; return 0;
                    }
                case "exports":
                    {
                        if (Rx1 != null) { foreach (string e in p.Exports) if (Rx1.IsMatch(e)) return 1; return 0; }
                        string n = Args[0].EvalStr(c); foreach (string e in p.Exports) if (string.Equals(e, n, StringComparison.OrdinalIgnoreCase)) return 1; return 0;
                    }
                case "section_index":
                    {
                        if (Args[0].IsStr) { string n = Args[0].EvalStr(c); for (int i = 0; i < p.Sections.Count; i++) if (p.Sections[i].Name == n) return i; throw new Undef(); }
                        long a = Args[0].Eval(c); for (int i = 0; i < p.Sections.Count; i++) { var s = p.Sections[i]; if (a >= s.RawOffset && a < s.RawOffset + s.RawSize) return i; } throw new Undef();
                    }
                case "rva_to_offset": { long o = p.RvaToOffset(Args[0].Eval(c)); if (o < 0) throw new Undef(); return o; }
                case "imphash": return p.ImpHash().Length > 0 ? 1 : 0;
            }
            throw new Undef();
        }
    }
    internal class MathFunc : Node
    {
        public string F; public List<Node> Args = new List<Node>();
        public override bool IsDbl { get { return F == "entropy" || F == "mean" || F == "deviation" || F == "serial_correlation" || F == "monte_carlo_pi"; } }
        byte[] Data(Ctx c, out int off, out int n)
        {
            if (Args[0].IsStr) { byte[] s = Encoding.GetEncoding(28591).GetBytes(Args[0].EvalStr(c)); off = 0; n = s.Length; return s; }
            long o = Args[0].Eval(c), z = Args[1].Eval(c); if (o < 0 || z < 0 || o > c.Len) throw new Undef();
            off = (int)o; n = (int)Math.Min(z, c.Len - o); return c.Buf;
        }
        public override long Eval(Ctx c)
        {
            switch (F)
            {
                case "max": return Math.Max(Args[0].Eval(c), Args[1].Eval(c));
                case "min": return Math.Min(Args[0].Eval(c), Args[1].Eval(c));
                case "abs": return Math.Abs(Args[0].Eval(c));
                case "to_number": return Args[0].Eval(c) != 0 ? 1 : 0;
            }
            return (long)EvalDbl(c);
        }
        public override double EvalDbl(Ctx c)
        {
            if (!IsDbl) return Eval(c);
            int off, n; byte[] d = Data(c, out off, out n); if (n <= 0) throw new Undef();
            var cnt = new long[256]; for (int i = 0; i < n; i++) cnt[d[off + i]]++;
            if (F == "entropy") { double e = 0; foreach (long k in cnt) if (k > 0) { double q = (double)k / n; e -= q * Math.Log(q, 2); } return e; }
            if (F == "mean") { double s = 0; for (int i = 0; i < 256; i++) s += i * (double)cnt[i]; return s / n; }
            if (F == "deviation") { double m = Args[Args[0].IsStr ? 1 : 2].EvalDbl(c), s = 0; for (int i = 0; i < 256; i++) s += Math.Abs(i - m) * cnt[i]; return s / n; }
            throw new Undef();
        }
    }
    internal class HashFunc : Node
    {
        public string F; public List<Node> Args = new List<Node>();
        public override bool IsStr { get { return F != "crc32" && F != "checksum32"; } }
        byte[] Data(Ctx c)
        {
            if (Args[0].IsStr) return Encoding.GetEncoding(28591).GetBytes(Args[0].EvalStr(c));
            long o = Args[0].Eval(c), z = Args[1].Eval(c); if (o < 0 || z < 0 || o > c.Len) throw new Undef();
            int n = (int)Math.Min(z, c.Len - o); var r = new byte[n]; Buffer.BlockCopy(c.Buf, (int)o, r, 0, n); return r;
        }
        public override string EvalStr(Ctx c)
        {
            if (F != "md5" && F != "sha1" && F != "sha256") return Eval(c).ToString();
            byte[] d; int off = 0, n; string key = null;
            if (Args[0].IsStr) { d = Data(c); n = d.Length; }
            else
            {
                long o = Args[0].Eval(c), z = Args[1].Eval(c); if (o < 0 || z < 0 || o > c.Len) throw new Undef();
                d = c.Buf; off = (int)o; n = (int)Math.Min(z, c.Len - o);
                key = F + ":" + off + ":" + n; string got; if (c.HashMemo.TryGetValue(key, out got)) return got;
            }
            HashAlgorithm h = F == "md5" ? (HashAlgorithm)new MD5CryptoServiceProvider() : F == "sha1" ? (HashAlgorithm)new SHA1CryptoServiceProvider() : new SHA256CryptoServiceProvider();
            string r; using (h) { var sb = new StringBuilder(); foreach (byte x in h.ComputeHash(d, off, n)) sb.Append(x.ToString("x2")); r = sb.ToString(); }
            if (key != null) c.HashMemo[key] = r;
            return r;
        }
        public override long Eval(Ctx c)
        {
            byte[] d = Data(c);
            if (F == "checksum32") { long s = 0; foreach (byte x in d) s = (s + x) & 0xFFFFFFFF; return s; }
            if (F == "crc32") { uint crc = 0xFFFFFFFF; foreach (byte x in d) { crc ^= x; for (int k = 0; k < 8; k++) crc = (crc >> 1) ^ (0xEDB88320u & (uint)-(int)(crc & 1)); } return ~crc; }
            return EvalStr(c).Length > 0 ? 1 : 0;
        }
    }

    // ------------------------------------------------------------------ tokenizer and parser
    internal class Tok { public int T; public string S; public byte[] Raw; } // T: 0 ident,1 number,2 string,3 hex,4 regex,5 op,6 end

    internal class Parser
    {
        string src; int p;
        public Parser(string s) { src = s; }
        // 5.28.9 (GitHub #59): each parsed rule's own source text, for the clean-file memory's rule fingerprints (null = off).
        public Dictionary<Rule, string> Texts;

        static bool IsId(char ch) { return char.IsLetterOrDigit(ch) || ch == '_'; }

        void SkipWs()
        {
            while (p < src.Length)
            {
                char ch = src[p];
                if (char.IsWhiteSpace(ch)) { p++; continue; }
                if (ch == '/' && p + 1 < src.Length && src[p + 1] == '/') { while (p < src.Length && src[p] != '\n') p++; continue; }
                if (ch == '/' && p + 1 < src.Length && src[p + 1] == '*') { int e = src.IndexOf("*/", p + 2); p = e < 0 ? src.Length : e + 2; continue; }
                break;
            }
        }

        // Tokenizes lazily because "/" is a regex only right after "=" in a strings section.
        Tok Next(bool regexOk)
        {
            SkipWs();
            Tok t = new Tok();
            if (p >= src.Length) { t.T = 6; return t; }
            char ch = src[p];
            if (ch == '"')
            {
                p++; var sb = new List<byte>();
                while (p < src.Length && src[p] != '"')
                {
                    char x = src[p++];
                    if (x == '\\' && p < src.Length)
                    {
                        char e = src[p++];
                        if (e == 'n') sb.Add(10); else if (e == 't') sb.Add(9); else if (e == 'r') sb.Add(13);
                        else if (e == 'x' && p + 1 < src.Length) { sb.Add(Convert.ToByte(src.Substring(p, 2), 16)); p += 2; }
                        else sb.Add((byte)e);
                    }
                    else { foreach (byte b in Encoding.UTF8.GetBytes(x.ToString())) sb.Add(b); }
                }
                p++; t.T = 2; t.Raw = sb.ToArray(); return t;
            }
            if (ch == '{' && regexOk)
            {
                int e = src.IndexOf('}', p); if (e < 0) throw new Unsupported("unterminated hex");
                t.T = 3; t.S = src.Substring(p + 1, e - p - 1); p = e + 1; return t;
            }
            if (ch == '/' && regexOk)
            {
                int q = p + 1; var sb = new StringBuilder();
                while (q < src.Length && src[q] != '/') { if (src[q] == '\\' && q + 1 < src.Length) { sb.Append(src[q]); q++; } sb.Append(src[q]); q++; }
                q++; string flags = ""; while (q < src.Length && (src[q] == 'i' || src[q] == 's')) { flags += src[q]; q++; }
                p = q; t.T = 4; t.S = sb.ToString(); t.Raw = Encoding.ASCII.GetBytes(flags); return t;
            }
            if (char.IsDigit(ch))
            {
                int q = p; if (ch == '0' && p + 1 < src.Length && (src[p + 1] == 'x' || src[p + 1] == 'X')) { q += 2; while (q < src.Length && Uri.IsHexDigit(src[q])) q++; t.S = src.Substring(p, q - p); }
                else
                {
                    while (q < src.Length && char.IsDigit(src[q])) q++;
                    if (q + 1 < src.Length && src[q] == '.' && char.IsDigit(src[q + 1])) { q++; while (q < src.Length && char.IsDigit(src[q])) q++; }
                    t.S = src.Substring(p, q - p);
                    if (q + 1 < src.Length && (src.Substring(q, 2) == "KB" || src.Substring(q, 2) == "MB")) { t.S += src.Substring(q, 2); q += 2; }
                }
                p = q; t.T = 1; return t;
            }
            if (IsId(ch) || ch == '$' || ch == '#' || ch == '@' || ch == '!' && p + 1 < src.Length && (IsId(src[p + 1])))
            {
                int q = p + 1; while (q < src.Length && (IsId(src[q]) || src[q] == '*' || (src[q] == '.' && q + 1 < src.Length && char.IsLetter(src[q + 1])))) q++;
                t.T = 0; t.S = src.Substring(p, q - p); p = q; return t;
            }
            string[] ops = { "==", "!=", "<=", ">=", "<<", ">>", "..", "(", ")", "[", "]", "{", "}", ",", ":", "=", "<", ">", "+", "-", "*", "\\", "%", "&", "|", "^", "~", "!", "." };
            foreach (string o in ops) if (string.CompareOrdinal(src, p, o, 0, o.Length) == 0) { t.T = 5; t.S = o; p += o.Length; return t; }
            throw new Unsupported("unexpected character '" + ch + "'");
        }

        public List<Rule> ParseFile(LoadReport rep, string file)
        {
            var rules = new List<Rule>(); var byName = new Dictionary<string, Rule>(StringComparer.Ordinal);
            while (true)
            {
                SkipWs(); if (p >= src.Length) break;
                int start = p;
                try
                {
                    Tok t = Next(false);
                    if (t.T == 0 && (t.S == "import" || t.S == "include")) { Next(false); continue; }   // rules that use a module fail on their own
                    bool priv = false, glob = false;
                    while (t.T == 0 && (t.S == "private" || t.S == "global")) { if (t.S == "private") priv = true; else glob = true; t = Next(false); }
                    if (t.T != 0 || t.S != "rule") throw new Unsupported("expected 'rule'");
                    Tok name = Next(false); var r = new Rule(); r.Name = name.S; r.Private = priv; r.Global = glob;
                    t = Next(false);
                    if (t.T == 5 && t.S == ":") { do { t = Next(false); if (t.T == 0 && string.Equals(t.S, "memory", StringComparison.OrdinalIgnoreCase)) r.MemoryOnly = true; } while (t.T == 0); }
                    if (t.T != 5 || t.S != "{") throw new Unsupported("expected '{'");
                    ParseBody(r, byName);
                    if (byName.ContainsKey(r.Name)) throw new Unsupported("duplicate rule name");
                    byName[r.Name] = r; rules.Add(r);
                    if (Texts != null) Texts[r] = src.Substring(start, p - start);
                }
                catch (Exception ex)
                {
                    rep.Skipped++;
                    if (rep.Problems.Count < 200) rep.Problems.Add(Path.GetFileName(file) + ": " + ex.Message);
                    SkipRule(start);
                }
            }
            return rules;
        }

        // After a bad rule, continue at the next "rule" keyword after the closing brace of this one.
        void SkipRule(int start)
        {
            int depth = 0; int q = start; bool seen = false;
            while (q < src.Length)
            {
                char ch = src[q];
                if (ch == '"') { q++; while (q < src.Length && src[q] != '"') { if (src[q] == '\\') q++; q++; } }
                else if (ch == '/' && q + 1 < src.Length && src[q + 1] == '/') { while (q < src.Length && src[q] != '\n') q++; }
                else if (ch == '{') { depth++; seen = true; }
                else if (ch == '}') { depth--; if (seen && depth <= 0) { q++; break; } }
                q++;
            }
            p = Math.Max(q, start + 1);
        }

        void ParseBody(Rule r, Dictionary<string, Rule> byName)
        {
            string section = "";
            var strings = new Dictionary<string, StrDef>(StringComparer.Ordinal); int anon = 0;
            while (true)
            {
                SkipWs();
                int save = p; Tok t = Next(false);
                if (t.T == 6) throw new Unsupported("unexpected end");
                if (t.T == 5 && t.S == "}") break;
                if (t.T == 0 && (t.S == "meta" || t.S == "strings" || t.S == "condition") && PeekColon()) { Next(false); section = t.S; if (section == "condition") { r.Cond = ParseCondition(r, strings, byName); continue; } continue; }
                if (section == "meta")
                {
                    Next(false); // "="
                    Tok v = Next(false);
                    if (t.S == "description" && v.T == 2) r.Description = Encoding.UTF8.GetString(v.Raw);
                    if (t.S == "rule_usage" && v.T == 2 && Encoding.UTF8.GetString(v.Raw).IndexOf("memory", StringComparison.OrdinalIgnoreCase) >= 0) r.MemoryOnly = true;
                    continue;
                }
                if (section == "strings")
                {
                    if (t.T != 0 || !t.S.StartsWith("$")) throw new Unsupported("bad string name");
                    string id = t.S == "$" ? "$__anon" + (anon++) : t.S;
                    Tok eq = Next(false); if (eq.S != "=") throw new Unsupported("expected '='");
                    Tok v = Next(true);
                    var mods = new List<string>();
                    while (true) { SkipWs(); int sv = p; Tok m = Next(false); if (m.T == 0 && IsModifier(m.S)) { mods.Add(m.S); continue; } p = sv; break; }
                    StrDef sd = BuildString(id, v, mods); strings[id] = sd; r.Strings.Add(sd);
                    continue;
                }
                p = save; throw new Unsupported("unexpected '" + t.S + "'");
            }
            if (r.Cond == null) throw new Unsupported("no condition");
        }

        bool PeekColon() { SkipWs(); return p < src.Length && src[p] == ':'; }

        static bool IsModifier(string s) { return s == "ascii" || s == "wide" || s == "nocase" || s == "fullword" || s == "private" || s == "xor" || s == "base64" || s == "base64wide"; }

        static StrDef BuildString(string id, Tok v, List<string> mods)
        {
            if (mods.Contains("xor") || mods.Contains("base64") || mods.Contains("base64wide")) throw new Unsupported("xor/base64 strings");
            var sd = new StrDef(); sd.Id = id;
            bool wide = mods.Contains("wide"), ascii = mods.Contains("ascii") || !wide, nocase = mods.Contains("nocase"), full = mods.Contains("fullword");
            sd.FullWord = full;
            if (v.T == 2)
            {
                if (v.Raw.Length == 0) throw new Unsupported("empty string");
                if (ascii) sd.Variants.Add(TextVariant(v.Raw, nocase, full));
                if (wide) { var w = new byte[v.Raw.Length * 2]; for (int i = 0; i < v.Raw.Length; i++) w[i * 2] = v.Raw[i]; sd.Variants.Add(TextVariant(w, nocase, full)); }
            }
            else if (v.T == 3) { foreach (Variant hv in HexVariants(v.S)) sd.Variants.Add(hv); }
            else if (v.T == 4)
            {
                sd.Kind = 1; string flags = Encoding.ASCII.GetString(v.Raw);
                var opt = RegexOptions.CultureInvariant; if (flags.Contains("i") || nocase) opt |= RegexOptions.IgnoreCase; if (flags.Contains("s")) opt |= RegexOptions.Singleline;
                string pat = v.S.Replace("\\/", "/");
                // YARA reads x{,5} as "0 to 5 times"; .NET would look for the text "{,5}".
                pat = Regex.Replace(pat, @"(?<!\\)\{,(\d+)\}", "{0,$1}");
                try { sd.Rx = new Regex(pat, opt, TimeSpan.FromMilliseconds(250)); } catch (Exception) { throw new Unsupported("regex .NET cannot read"); }
                // 5.28.4 (GitHub #11): over a whole big file even a plain regex needs more than 250 ms - 50 of 4,000 files were
                // only partly checked for that alone. Text over 1 million characters gets 4 s; a regex that runs away still stops.
                sd.RxBig = new Regex(pat, opt, TimeSpan.FromSeconds(4));
                sd.RxWide = wide; sd.RxAscii = ascii; sd.RxLongReach = Engine.LongReach(pat); sd.RxAnchorNoCase = (opt & RegexOptions.IgnoreCase) != 0;
                List<string> lits = RequiredLiterals(pat); bool sure = lits != null;   // sure: RxReq read the whole regex
                if (lits == null) { string lit = LongestLiteral(pat); if (lit.Length >= 4) lits = new List<string> { lit }; }
                if (lits != null) { sd.RxAnchors = new List<byte[]>(); var seen = new HashSet<string>(StringComparer.Ordinal); var keys = new List<string>(); foreach (string l in lits) keys.Add(sd.RxAnchorNoCase ? l.ToLowerInvariant() : l); foreach (string l in keys) { string k = RareWindow(l, keys); if (seen.Add(k)) sd.RxAnchors.Add(Encoding.ASCII.GetBytes(k)); }
                    if (sure)
                    {
                        // The anchors' own literals first, then every other set the regex needs as well.
                        var sets = new List<LitSet>(); var made = new HashSet<string>(StringComparer.Ordinal);
                        var cands = new List<List<string>> { keys }; var more = RequiredLiteralSets(pat); if (more != null) cands.AddRange(more);
                        foreach (List<string> c in cands)
                        {
                            var lc = new List<string>(); foreach (string l in c) lc.Add(sd.RxAnchorNoCase ? l.ToLowerInvariant() : l);
                            lc.Sort(StringComparer.Ordinal); string setId = string.Join("\u0001", lc.ToArray());
                            LitSet ls = LitSet.Make(lc); if (ls != null && made.Add(setId)) sets.Add(ls);
                        }
                        if (sets.Count > 0) sd.RxLitSets = sets;
                    } }
                else
                {
                    // 5.28.8 (GitHub #35): no 4-character literal, so this regex ran over every file - one of them,
                    // \b\w+(:|\s-+>)\s%s..., was half of all the pattern time of a whole-PC scan. Its 2-3 character literals
                    // ("%s") tell which files can match at all and where (RunAlways).
                    List<string> sh = RequiredLiteralsMin(pat, 2);
                    if (sh != null && sh.Count <= 16) { sd.RxShort = new List<byte[]>(); foreach (string l in sh) sd.RxShort.Add(Encoding.ASCII.GetBytes(sd.RxAnchorNoCase ? l.ToLowerInvariant() : l)); }
                }
            }
            else throw new Unsupported("bad string value");
            return sd;
        }

        static Variant TextVariant(byte[] b, bool nocase, bool full)
        {
            var va = new Variant(); va.NoCase = nocase; va.FullWord = full;
            var s = new Seg(); s.B = nocase ? Engine.Lower(b) : b; s.M = new byte[b.Length]; for (int i = 0; i < b.Length; i++) s.M[i] = 0xFF;
            va.Segs.Add(s); return va;
        }

        // Literal run in a regex that every match must contain (outside groups with "|", classes and quantifiers).
        static string LongestLiteral(string pat)
        {
            if (pat.Contains("|")) return "";
            string best = "", cur = "";
            for (int i = 0; i < pat.Length; i++)
            {
                char ch = pat[i];
                if (ch == '\\')
                {
                    if (i + 1 < pat.Length && "\\/.()[]{}*+?^$|-".IndexOf(pat[i + 1]) >= 0) { cur += pat[i + 1]; i++; continue; }
                    if (cur.Length > best.Length) best = cur; cur = ""; i++; continue;
                }
                if ("()[]{}.^$".IndexOf(ch) >= 0) { if (cur.Length > best.Length) best = cur; cur = ""; if (ch == '[') { while (i < pat.Length && pat[i] != ']') i++; } if (ch == '{') { while (i < pat.Length && pat[i] != '}') i++; } continue; }
                if (ch == '*' || ch == '?' || ch == '+') { if (cur.Length > 0) cur = cur.Substring(0, cur.Length - 1); if (cur.Length > best.Length) best = cur; cur = ""; continue; }
                if (ch > 127) { if (cur.Length > best.Length) best = cur; cur = ""; continue; }
                cur += ch;
            }
            if (cur.Length > best.Length) best = cur;
            return best;
        }

        // 5.28.4 (GitHub #11): literals one of which every match of a regex must contain, each at least 4 characters.
        // A regex built from alternatives - (edge|chrome|opera)\.zip, (babuk|babyk)\s(ransomware|locker) - has no single
        // literal, so it used to run over every whole file: on Windows' own files that was 60% of the scan time, and one
        // file in six ran out of the regex time budget (and was only partly checked). Now each alternative is an anchor
        // and the regex only runs near one. Plain-text groups join the text around them: (ldap|dns):// gives "ldap://"
        // and "dns://". null = not sure (inline options, a branch that needs no literal): the regex then runs over the
        // whole file, as before.
        // The 4 characters of a literal least likely to turn up in ordinary files: the anchor table looks up 4 bytes, so
        // for (edge|chrome)\.zip the anchor is ".zip" (rare), not "edge" and "chro" (in many Windows programs).
        internal static string RareWindow(string s) { return RareWindow(s, null); }
        // Equally rare windows: the one most of the other alternatives share wins, so (edge|chrome|opera)\.zip gets the
        // single anchor ".zip" (was "dge.", "me.z", ... - "dge." is in every "bridge." and "edge.").
        internal static string RareWindow(string s, List<string> all)
        {
            if (s.Length <= 4) return s;
            int best = 0, bestCost = int.MaxValue, bestShared = -1;
            for (int i = 0; i + 4 <= s.Length; i++)
            {
                int cost = 0;
                for (int j = i; j < i + 4; j++)
                {
                    char ch = s[j];
                    if (ch == '\0') cost += 4; else if (ch == ' ' || ch == '\xFF') cost += 2;
                    else if ("etaoinsr".IndexOf(char.ToLowerInvariant(ch)) >= 0) cost += char.IsUpper(ch) ? 2 : 3;
                    else if (ch >= 'a' && ch <= 'z') cost += 2; else if (char.IsLetterOrDigit(ch)) cost += 1;
                }
                int shared = 0; string w = s.Substring(i, 4);
                if (all != null) foreach (string o in all) if (o.IndexOf(w, StringComparison.Ordinal) >= 0) shared++;
                if (cost < bestCost || (cost == bestCost && shared > bestShared)) { bestCost = cost; best = i; bestShared = shared; }
            }
            return s.Substring(best, 4);
        }
        internal static List<string> RequiredLiterals(string pat) { return RequiredLiteralsMin(pat, 4); }
        // 5.28.9 (#59): sets of literals that are ALL needed (one literal of each set in every match), or null.
        internal static List<List<string>> RequiredLiteralSets(string pat)
        {
            if (Regex.IsMatch(pat, @"\(\?(?!:)")) return null;
            try
            {
                var rp = new RxReq(pat); List<string> whole; List<string> r = rp.Alt(0, out whole);
                if (rp.I != pat.Length || r == null || rp.TopBranches != 1 || rp.All.Count == 0) return null;
                return rp.All;
            }
            catch (FormatException) { return null; }
        }
        internal static List<string> RequiredLiteralsMin(string pat, int min)
        {
            if (Regex.IsMatch(pat, @"\(\?(?!:)")) return null;
            try
            {
                var rp = new RxReq(pat); rp.Min = min; List<string> whole; List<string> r = rp.Alt(0, out whole);
                if (rp.I != pat.Length || r == null || r.Count == 0 || r.Count > 64) return null;
                return r;
            }
            catch (FormatException) { return null; }
        }

        internal class RxReq
        {
            readonly string p; public int I;
            public RxReq(string pat) { p = pat; }

            // The required set of the alternatives; whole = every text they can be when all are plain text (else null).
            public List<string> Alt(int depth, out List<string> whole)
            {
                if (depth > 30) throw new FormatException();
                var all = new List<string>(); bool unknown = false; whole = new List<string>();
                while (true)
                {
                    if (depth == 0) TopBranches++;
                    List<string> w; List<string> b = Seq(depth, out w);
                    if (b == null) unknown = true; else foreach (string x in b) if (!all.Contains(x)) all.Add(x);
                    if (w == null) whole = null; else if (whole != null) foreach (string x in w) if (!whole.Contains(x)) whole.Add(x);
                    if (I < p.Length && p[I] == '|') { I++; continue; }
                    break;
                }
                if (whole != null && whole.Count > 64) whole = null;
                return unknown ? null : all;
            }

            static int Shortest(List<string> s) { int m = int.MaxValue; foreach (string x in s) m = Math.Min(m, x.Length); return m; }
            // 5.28.9 (GitHub #59): every set of literals found on the top level (outside any group) when the regex has no
            // "|" there: a match holds one literal of EACH set (module\s?version: "module" and "version"), not only of
            // the set the anchors come from. TopBranches > 1 = these do not hold for the whole regex.
            public List<List<string>> All = new List<List<string>>(); public int TopBranches;
            List<string> Keep(int depth, List<string> best, List<string> c)
            {
                if (depth == 0 && c != null && c.Count > 0 && c.Count <= 64 && Shortest(c) >= Min) All.Add(new List<string>(c));
                return Better(best, c);
            }
            public int Min = 4;   // shortest literal worth keeping
            List<string> Better(List<string> best, List<string> c)
            {
                if (c == null || c.Count == 0 || c.Count > 64 || Shortest(c) < Min) return best;
                if (best == null) return c;
                int a = Shortest(best), b = Shortest(c);
                if (b > a || (b == a && c.Count < best.Count)) return c;
                return best;
            }
            static List<string> Fresh() { return new List<string> { "" }; }

            // Reads a quantifier after an atom, if there is one; true when it allows zero repeats.
            bool Quant(out bool any)
            {
                any = false; if (I >= p.Length) return false;
                char c = p[I]; bool zero = false;
                if (c == '*' || c == '?') { zero = true; any = true; I++; }
                else if (c == '+') { any = true; I++; }
                else if (c == '{')
                {
                    Match m = Regex.Match(p.Substring(I), @"^\{(\d*)(,\d*)?\}");
                    if (!m.Success || (m.Groups[1].Value.Length == 0 && !m.Groups[2].Success)) return false;
                    any = true; I += m.Length; int n; zero = m.Groups[1].Value.Length == 0 || (int.TryParse(m.Groups[1].Value, out n) && n == 0);
                }
                if (any && I < p.Length && (p[I] == '?' || p[I] == '+')) I++;   // lazy / possessive
                return zero;
            }

            public List<string> Seq(int depth, out List<string> whole)
            {
                List<string> best = null; List<string> cur = Fresh(); bool pure = true;
                while (I < p.Length && p[I] != '|' && p[I] != ')')
                {
                    char ch = p[I]; bool any;
                    if (ch == '(')
                    {
                        I++; if (I + 1 < p.Length && p[I] == '?' && p[I + 1] == ':') I += 2;
                        List<string> gw; List<string> g = Alt(depth + 1, out gw);
                        if (I >= p.Length || p[I] != ')') throw new FormatException();
                        I++; bool zero = Quant(out any);
                        if (!any && gw != null && cur.Count * gw.Count <= 64)
                        {
                            var x = new List<string>(); foreach (string a in cur) foreach (string b in gw) if (!x.Contains(a + b)) x.Add(a + b);
                            cur = x; continue;
                        }
                        pure = false; best = Keep(depth, best, cur); cur = Fresh();
                        if (!zero) best = Keep(depth, best, g);
                        continue;
                    }
                    if (ch == '[')
                    {
                        I++; if (I < p.Length && p[I] == '^') I++; if (I < p.Length && p[I] == ']') I++;
                        while (I < p.Length && p[I] != ']') { if (p[I] == '\\') I++; else if (p[I] == '-' && I + 1 < p.Length && p[I + 1] == '[') throw new FormatException(); I++; }
                        if (I >= p.Length) throw new FormatException();
                        I++; pure = false; best = Keep(depth, best, cur); cur = Fresh(); Quant(out any); continue;
                    }
                    if (ch == '*' || ch == '+' || ch == '?') throw new FormatException();
                    string lit = null;
                    if (ch == '.' || ch == '^' || ch == '$') I++;
                    else if (ch == '\\')
                    {
                        if (I + 1 >= p.Length) throw new FormatException();
                        char e = p[I + 1];
                        if (e == 'x' && I + 3 < p.Length && Uri.IsHexDigit(p[I + 2]) && Uri.IsHexDigit(p[I + 3]))
                        { int v = Convert.ToInt32(p.Substring(I + 2, 2), 16); if (v < 128) lit = ((char)v).ToString(); I += 4; }
                        else if (e == 't') { lit = "\t"; I += 2; }
                        else if (e == 'n') { lit = "\n"; I += 2; }
                        else if (e == 'r') { lit = "\r"; I += 2; }
                        else if (e == 'u' && I + 5 < p.Length && Regex.IsMatch(p.Substring(I + 2, 4), "^[0-9A-Fa-f]{4}$")) { int v = Convert.ToInt32(p.Substring(I + 2, 4), 16); if (v < 128) lit = ((char)v).ToString(); I += 6; }
                        else if (!char.IsLetterOrDigit(e) && e < 128) { lit = e.ToString(); I += 2; }
                        else if ("dDwWsSbBAZzGfvea".IndexOf(e) >= 0) I += 2;   // a class or a position: not one known character
                        else throw new FormatException();   // \1 \012 \p{..} \k<..> \cX ...: not sure, so no anchor
                    }
                    else { if (ch < 128) lit = ch.ToString(); I++; }
                    bool z = Quant(out any);
                    if (lit == null || z) { pure = false; best = Keep(depth, best, cur); cur = Fresh(); continue; }
                    for (int k = 0; k < cur.Count; k++) cur[k] += lit;
                    if (any) { pure = false; best = Keep(depth, best, cur); cur = Fresh(); }   // a+ : "a" is needed, what follows may not touch it
                }
                whole = pure ? cur : null;
                return Keep(depth, best, cur);
            }
        }

        // Hex string -> one or more variants (alternatives expanded, at most 64), each a list of segments with gaps.
        static List<Variant> HexVariants(string hex)
        {
            
            string h = Regex.Replace(hex, @"//[^\n]*|/\*.*?\*/", "", RegexOptions.Singleline);
            h = Regex.Replace(h, @"\s+", "");

            Func<string, List<List<object>>> parseSeq = null;
            parseSeq = delegate (string s)
            {
                var res = new List<List<object>>(); res.Add(new List<object>());
                int j = 0;
                while (j < s.Length)
                {
                    char c = s[j];
                    if (c == '[')
                    {
                        int e = s.IndexOf(']', j); string g = s.Substring(j + 1, e - j - 1); j = e + 1;
                        int lo, hi;
                        if (g.Contains("-")) { string[] pr = g.Split('-'); lo = pr[0].Length == 0 ? 0 : int.Parse(pr[0]); hi = pr[1].Length == 0 ? int.MaxValue : int.Parse(pr[1]); }
                        else { lo = hi = int.Parse(g); }
                        foreach (var r in res) r.Add(new int[] { lo, hi });
                        continue;
                    }
                    if (c == '(')
                    {
                        int depth = 0, e = j; for (; e < s.Length; e++) { if (s[e] == '(') depth++; else if (s[e] == ')') { depth--; if (depth == 0) break; } }
                        string inner = s.Substring(j + 1, e - j - 1); j = e + 1;
                        var alts = new List<string>(); int d2 = 0, last = 0;
                        for (int q = 0; q < inner.Length; q++) { if (inner[q] == '(') d2++; else if (inner[q] == ')') d2--; else if (inner[q] == '|' && d2 == 0) { alts.Add(inner.Substring(last, q - last)); last = q + 1; } }
                        alts.Add(inner.Substring(last));
                        var nres = new List<List<object>>();
                        foreach (var r in res) foreach (string a in alts) foreach (var tail in parseSeq(a)) { var x = new List<object>(r); x.AddRange(tail); nres.Add(x); }
                        if (nres.Count > 64) throw new Unsupported("too many hex alternatives");
                        res = nres; continue;
                    }
                    if (c == '~') throw new Unsupported("hex not-operator");
                    if (j + 1 >= s.Length) throw new Unsupported("odd hex digits");
                    char a1 = s[j], a2 = s[j + 1]; j += 2;
                    byte bv = 0, mv = 0;
                    if (a1 != '?') { bv |= (byte)(Convert.ToByte(a1.ToString(), 16) << 4); mv |= 0xF0; }
                    if (a2 != '?') { bv |= Convert.ToByte(a2.ToString(), 16); mv |= 0x0F; }
                    foreach (var r in res) r.Add(new byte[] { bv, mv });
                }
                return res;
            };
            var seqs = parseSeq(h);
            var vars = new List<Variant>();
            foreach (var seq in seqs)
            {
                var va = new Variant(); var bs = new List<byte>(); var ms = new List<byte>(); int gmin = 0, gmax = 0;
                Action flush = delegate ()
                {
                    if (bs.Count == 0) return;
                    var sg = new Seg(); sg.B = bs.ToArray(); sg.M = ms.ToArray(); sg.MinGap = gmin; sg.MaxGap = gmax; va.Segs.Add(sg);
                    bs.Clear(); ms.Clear(); gmin = 0; gmax = 0;
                };
                foreach (object o in seq)
                {
                    byte[] bm = o as byte[];
                    if (bm != null) { bs.Add(bm[0]); ms.Add(bm[1]); continue; }
                    int[] g = (int[])o;
                    if (g[0] == g[1] && g[0] <= 16) { for (int z = 0; z < g[0]; z++) { bs.Add(0); ms.Add(0); } continue; }
                    flush(); gmin = g[0]; gmax = g[1];
                }
                flush();
                if (va.Segs.Count == 0) throw new Unsupported("empty hex");
                vars.Add(va);
            }
            return vars;
        }

        // ---------------- condition
        Rule cur; Dictionary<string, StrDef> curStrings; Dictionary<string, Rule> curRules; Tok la; bool haveLa;
        Dictionary<string, bool> loopVars = new Dictionary<string, bool>(StringComparer.Ordinal);   // name -> is a pe section
        int inForOf; HashSet<string> strVars = new HashSet<string>(StringComparer.Ordinal);

        Tok Peek() { if (!haveLa) { la = Next(false); haveLa = true; } return la; }
        Tok Take() { Tok t = Peek(); haveLa = false; return t; }
        bool Is(string s) { Tok t = Peek(); return (t.T == 0 || t.T == 5) && t.S == s; }
        void Expect(string s) { Tok t = Take(); if (t.S != s) throw new Unsupported("expected '" + s + "' in condition"); }
        static readonly Encoding latin1 = Encoding.GetEncoding(28591);

        Node ParseCondition(Rule r, Dictionary<string, StrDef> strings, Dictionary<string, Rule> rules)
        {
            cur = r; curStrings = strings; curRules = rules; haveLa = false; loopVars.Clear(); inForOf = 0;
            Node n = Or();
            Tok t = Peek();
            if (!(t.T == 5 && t.S == "}")) throw new Unsupported("unsupported condition near '" + t.S + "'");
            // leave "}" for ParseBody: rewind the lookahead
            p -= 1; haveLa = false;
            return n;
        }

        Node Or() { Node a = And(); while (Is("or")) { Take(); var b = new Bin(); b.Op = "or"; b.A = a; b.B = And(); a = b; } return a; }
        Node And() { Node a = Not(); while (Is("and")) { Take(); var b = new Bin(); b.Op = "and"; b.A = a; b.B = Not(); a = b; } return a; }
        Node Not() { if (Is("not")) { Take(); var u = new Un(); u.Op = "not"; u.A = Not(); return u; } return Cmp(); }
        static readonly string[] strOps = { "contains", "icontains", "startswith", "istartswith", "endswith", "iendswith", "iequals" };
        Node Cmp()
        {
            Node a = BitOr();
            foreach (string op in new[] { "==", "!=", "<=", ">=", "<", ">" })
                if (Is(op)) { Take(); var b = new Bin(); b.Op = op; b.A = a; b.B = BitOr(); return b; }
            foreach (string op in strOps)
                if (Is(op)) { Take(); var b = new Bin(); b.Op = op; b.A = a; b.B = BitOr(); if (!a.IsStr && !b.B.IsStr) throw new Unsupported("string operator on numbers"); return b; }
            if (Is("matches")) { Take(); Regex rx = RegexArg(); var m = new MatchesN(); m.A = a; m.Rx = rx; return m; }
            return a;
        }
        Regex RegexArg()
        {
            haveLa = false; Tok t = Next(true); if (t.T != 4) throw new Unsupported("expected a regular expression");
            string flags = Encoding.ASCII.GetString(t.Raw); var opt = RegexOptions.CultureInvariant;
            if (flags.Contains("i")) opt |= RegexOptions.IgnoreCase; if (flags.Contains("s")) opt |= RegexOptions.Singleline;
            try { return new Regex(t.S.Replace("\\/", "/"), opt, TimeSpan.FromMilliseconds(250)); } catch (Exception) { throw new Unsupported("regex .NET cannot read"); }
        }
        bool NextIsRegex() { if (haveLa) return false; SkipWs(); return p < src.Length && src[p] == '/'; }
        Node BitOr() { Node a = BitXor(); while (Is("|")) { Take(); var b = new Bin(); b.Op = "|"; b.A = a; b.B = BitXor(); a = b; } return a; }
        Node BitXor() { Node a = BitAnd(); while (Is("^")) { Take(); var b = new Bin(); b.Op = "^"; b.A = a; b.B = BitAnd(); a = b; } return a; }
        Node BitAnd() { Node a = Shift(); while (Is("&")) { Take(); var b = new Bin(); b.Op = "&"; b.A = a; b.B = Shift(); a = b; } return a; }
        Node Shift() { Node a = Add(); while (Is("<<") || Is(">>")) { string op = Take().S; var b = new Bin(); b.Op = op; b.A = a; b.B = Add(); a = b; } return a; }
        Node Add() { Node a = Mul(); while (Is("+") || Is("-")) { string op = Take().S; var b = new Bin(); b.Op = op; b.A = a; b.B = Mul(); a = b; } return a; }
        Node Mul() { Node a = Unary(); while (Is("*") || Is("\\") || Is("%")) { string op = Take().S; var b = new Bin(); b.Op = op; b.A = a; b.B = Unary(); a = b; } return a; }
        Node Unary() { if (Is("-") || Is("~")) { string op = Take().S; var u = new Un(); u.Op = op; u.A = Unary(); return u; } return OfOrPrimary(); }

        // quantifier: any | all | none | <expr> [%]
        void Quantifier(out int mode, out Node quant, out bool percent)
        {
            mode = -1; quant = null; percent = false;
            if (Is("any")) { Take(); mode = 1; } else if (Is("all")) { Take(); mode = 2; } else if (Is("none")) { Take(); mode = 3; }
            else quant = Primary();
            if (quant != null && Is("%")) { Take(); percent = true; }
        }

        void StringOrRuleSet(OfN of)
        {
            if (Is("them")) { Take(); of.Set = new List<StrDef>(cur.Strings); return; }
            Expect("(");
            var set = new List<StrDef>(); var rset = new List<Rule>();
            while (true)
            {
                Tok t = Take();
                if (t.T != 0) throw new Unsupported("bad set");
                if (t.S.StartsWith("$")) { foreach (StrDef s in Match(t.S)) if (!set.Contains(s)) set.Add(s); }
                else
                {
                    bool any = false;
                    foreach (var kv in curRules) if (Wild(t.S, kv.Key)) { rset.Add(kv.Value); any = true; }
                    if (!any) throw new Unsupported("unknown rule in set");
                }
                if (Is(",")) { Take(); continue; }
                Expect(")"); break;
            }
            if (set.Count > 0 && rset.Count > 0) throw new Unsupported("mixed set");
            if (rset.Count > 0) of.RuleSet = rset; else of.Set = set;
            if ((of.Set == null || of.Set.Count == 0) && of.RuleSet == null) throw new Unsupported("empty set");
        }

        Node OfOrPrimary()
        {
            int mode; Node quant; bool percent;
            Quantifier(out mode, out quant, out percent);
            if (mode >= 0 || Is("of"))
            {
                if (!Is("of")) throw new Unsupported("expected 'of'");
                Take();
                var of = new OfN(); of.Mode = mode < 0 ? 0 : mode; of.Quant = quant; of.Percent = percent;
                StringOrRuleSet(of);
                if (Is("in") || Is("at")) throw new Unsupported("'of' with range");
                return of;
            }
            if (percent) throw new Unsupported("stray %");
            return quant;
        }

        Node ParseFor()
        {
            int mode; Node quant; bool percent;
            Quantifier(out mode, out quant, out percent);
            if (Is("of"))
            {
                Take(); var of = new OfN(); of.Mode = mode < 0 ? 0 : mode; of.Quant = quant; of.Percent = percent;
                StringOrRuleSet(of); if (of.Set == null) throw new Unsupported("'for ... of' over rules");
                Expect(":"); Expect("("); inForOf++; try { of.Body = Or(); } finally { inForOf--; } Expect(")");
                return of;
            }
            Tok v = Take(); if (v.T != 0 || v.S.Contains(".")) throw new Unsupported("bad loop variable");
            if (Is(",")) throw new Unsupported("loops over dictionaries");
            Expect("in");
            var f = new ForIn(); f.Mode = mode < 0 ? 0 : mode; f.Quant = quant; f.Percent = percent; f.Var = v.S;
            if (Is("("))
            {
                Take(); Node first = Or();
                if (Is("..")) { Take(); f.Lo = first; f.Hi = Or(); Expect(")"); }
                else { f.Items = new List<Node> { first }; while (Is(",")) { Take(); f.Items.Add(Or()); } Expect(")"); }
            }
            else if (Is("pe.sections")) { Take(); f.Sections = true; }
            else throw new Unsupported("loop over '" + Peek().S + "'");
            Expect(":"); Expect("(");
            bool had = loopVars.ContainsKey(v.S); bool keep = had && loopVars[v.S];
            loopVars[v.S] = f.Sections;
            bool strs = f.Items != null && f.Items.Exists(delegate (Node x) { return x.IsStr; }); if (strs) strVars.Add(v.S);
            try { f.Body = Or(); } finally { if (had) loopVars[v.S] = keep; else loopVars.Remove(v.S); if (strs) strVars.Remove(v.S); }
            Expect(")");
            return f;
        }

        static bool Wild(string pat, string name) { return pat.EndsWith("*") ? name.StartsWith(pat.Substring(0, pat.Length - 1), StringComparison.Ordinal) : pat == name; }

        List<StrDef> Match(string pat)
        {
            var l = new List<StrDef>();
            if (pat == "$*") { l.AddRange(cur.Strings); return l; }
            foreach (StrDef s in cur.Strings) if (Wild(pat, s.Id)) l.Add(s);
            if (l.Count == 0) throw new Unsupported("unknown string " + pat);
            return l;
        }

        StrDef One(string id)
        {
            if (id == "$") { if (inForOf > 0) return null; throw new Unsupported("'$' outside 'for ... of'"); }
            StrDef s; if (curStrings.TryGetValue(id, out s)) return s; throw new Unsupported("unknown string " + id);
        }

        List<Node> Args()
        {
            var l = new List<Node>(); Expect("(");
            if (Is(")")) { Take(); return l; }
            while (true) { l.Add(Or()); if (Is(",")) { Take(); continue; } Expect(")"); break; }
            return l;
        }

        static readonly string[] peFuncs = { "is_dll", "is_32bit", "is_64bit", "imports", "exports", "section_index", "rva_to_offset", "imphash" };

        Node Module(string s)
        {
            if (s.StartsWith("pe."))
            {
                string f = s.Substring(3);
                if (f == "sections")
                {
                    Expect("["); var sf = new PeSectionField(); sf.Index = Or(); Expect("]"); Expect(".");
                    Tok fld = Take(); sf.F = fld.S;
                    if (Array.IndexOf(new[] { "name", "virtual_address", "virtual_size", "raw_data_offset", "raw_data_size", "characteristics" }, sf.F) < 0) throw new Unsupported("pe.sections[]." + sf.F);
                    return sf;
                }
                if (Array.IndexOf(peFuncs, f) >= 0)
                {
                    var fn = new PeFunc(); fn.F = f;
                    if ((f == "imports" || f == "exports"))
                    {
                        Expect("(");
                        if (NextIsRegex())
                        {
                            fn.Rx1 = RegexArg();
                            if (Is(",")) { Take(); if (!NextIsRegex()) throw new Unsupported("pe.imports(regex, non-regex)"); fn.Rx2 = RegexArg(); }
                            Expect(")"); return fn;
                        }
                        while (true) { fn.Args.Add(Or()); if (Is(",")) { Take(); continue; } Expect(")"); break; }
                        if (fn.Args.Count == 0 || fn.Args.Count > 2 || (f == "exports" && fn.Args.Count != 1)) throw new Unsupported("pe." + f + " arguments");
                        if (!fn.Args[0].IsStr) throw new Unsupported("pe." + f + " by ordinal");
                        return fn;
                    }
                    fn.Args = Args(); return fn;
                }
                if (PeInfo.KnownField(f)) { var pf = new PeField(); pf.F = f; return pf; }
                throw new Unsupported("'" + s + "' not supported yet");
            }
            if (s.StartsWith("math."))
            {
                string f = s.Substring(5);
                if (Array.IndexOf(new[] { "entropy", "mean", "deviation", "max", "min", "abs", "to_number" }, f) < 0) throw new Unsupported("'" + s + "' not supported yet");
                var mf = new MathFunc(); mf.F = f; mf.Args = Args(); return mf;
            }
            if (s.StartsWith("hash."))
            {
                string f = s.Substring(5);
                if (Array.IndexOf(new[] { "md5", "sha1", "sha256", "crc32", "checksum32" }, f) < 0) throw new Unsupported("'" + s + "' not supported yet");
                var hf = new HashFunc(); hf.F = f; hf.Args = Args(); return hf;
            }
            int dot = s.IndexOf('.');
            if (dot > 0)
            {
                string vn = s.Substring(0, dot); bool isSec;
                if (loopVars.TryGetValue(vn, out isSec) && isSec) { var vr = new VarRef(); vr.Name = vn; vr.Field = s.Substring(dot + 1); if (Array.IndexOf(new[] { "name", "virtual_address", "virtual_size", "raw_data_offset", "raw_data_size", "characteristics" }, vr.Field) < 0) throw new Unsupported(s); return vr; }
            }
            throw new Unsupported("'" + s + "' (module) not supported yet");
        }

        Node Primary()
        {
            Tok t = Take();
            if (t.T == 1) return t.S.Contains(".") ? (Node)new Dbl(double.Parse(t.S, System.Globalization.CultureInfo.InvariantCulture)) : new Num(ParseNum(t.S));
            if (t.T == 2) return new StrLit(latin1.GetString(t.Raw));
            if (t.T == 5 && t.S == "(") { Node n = Or(); Expect(")"); return n; }
            if (t.T != 0) throw new Unsupported("unexpected '" + t.S + "'");
            string s = t.S;
            if (s == "true") return new Num(1); if (s == "false") return new Num(0);
            if (s == "filesize") return new FileSizeN();
            if (s == "entrypoint") { var ep = new PeField(); ep.F = "entry_point"; return ep; }
            if (s == "for") return ParseFor();
            if (loopVars.ContainsKey(s)) { var vr = new VarRef(); vr.Name = s; vr.StrHint = strVars.Contains(s); return vr; }
            if (s.Contains(".")) return Module(s);
            if (s.StartsWith("$"))
            {
                var r = new StrRef(); r.S = One(s);
                if (Is("at")) { Take(); r.At = BitOr(); }   // 5.27.9: YARA reads "$a at @b[1] + 16" as at (@b[1] + 16) - it was (at @b[1]) + 16, always true
                else if (Is("in")) { Take(); Expect("("); r.InLo = Or(); Expect(".."); r.InHi = Or(); Expect(")"); }
                return r;
            }
            if (s.StartsWith("#"))
            {
                var c = new StrCount(); c.S = One("$" + s.Substring(1));
                if (Is("in")) { Take(); Expect("("); c.InLo = Or(); Expect(".."); c.InHi = Or(); Expect(")"); }
                return c;
            }
            if (s.StartsWith("@"))
            {
                var o = new StrOffset(); o.S = One("$" + s.Substring(1));
                if (Is("[")) { Take(); o.I = Or(); Expect("]"); }
                return o;
            }
            if (s.StartsWith("!")) throw new Unsupported("match length");
            var m = Regex.Match(s, "^(u?)int(8|16|32)(be)?$");
            if (m.Success)
            {
                var ri = new ReadInt(); ri.Signed = m.Groups[1].Value == ""; ri.Size = int.Parse(m.Groups[2].Value) / 8; ri.Big = m.Groups[3].Value == "be";
                Expect("("); ri.Off = Or(); Expect(")"); return ri;
            }
            Rule rr; if (curRules.TryGetValue(s, out rr)) { var n = new RuleRef(); n.R = rr; rr.Referenced = true; return n; }
            throw new Unsupported("unknown identifier '" + s + "'");
        }

        static long ParseNum(string s)
        {
            long mul = 1;
            if (s.EndsWith("KB")) { mul = 1024; s = s.Substring(0, s.Length - 2); } else if (s.EndsWith("MB")) { mul = 1048576; s = s.Substring(0, s.Length - 2); }
            long v = s.StartsWith("0x", StringComparison.OrdinalIgnoreCase) ? Convert.ToInt64(s.Substring(2), 16) : long.Parse(s);
            return v * mul;
        }
    }

    // ------------------------------------------------------------------ engine
    // ------------------------------------------------------------------ layer 4: heuristics
    // Traits real-world malware shows before any signature exists, scored so that one trait alone is never enough
    // (apart from name tricks nothing legitimate uses). Ideas from how other scanners do it: ClamAV's heuristic
    // alerts (broken/packed executables), Microsoft Defender's attack-surface-reduction rules (obfuscated scripts,
    // scripts that download and launch, tampering with the antivirus, deleting shadow copies) and MITRE ATT&CK
    // (T1036 masquerading, T1027 obfuscation, T1055 process injection, T1490 inhibit recovery).
    // Indicator strings are kept reversed so this source file itself does not look like what it detects.
    internal static class Heuristics
    {
        public const int Threshold = 6;
        static string R(string x) { char[] c = x.ToCharArray(); Array.Reverse(c); return new string(c); }

        static readonly Regex DoubleExt = new Regex(@"\.(pdf|docx?|xlsx?|pptx?|rtf|txt|jpe?g|png|gif|bmp|mp3|mp4|avi|mov|wav|zip|rar|7z|html?)[\s_]*\.(exe|scr|pif|com|bat|cmd|vbs|vbe|js|jse|wsf|wsh|hta|lnk|ps1|msi|jar)$", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
        static readonly Regex PadExt = new Regex(@"\s{6,}\.(exe|scr|pif|com|bat|cmd|vbs|js|hta|lnk|ps1)$", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
        static readonly string[] ScriptExt = { ".ps1", ".psm1", ".bat", ".cmd", ".vbs", ".vbe", ".js", ".jse", ".wsf", ".wsh", ".hta", ".lnk", ".sct" };
        static readonly string[] Packers = { "upx0", "upx1", ".aspack", ".adata", ".petite", ".mpress1", ".mpress2", ".themida", ".winlice", ".vmp0", ".vmp1", ".enigma1", ".enigma2", "pec2", ".nsp0", ".nsp1", ".packed", ".y0da", "kkrunchy", ".perplex", ".spack", ".svkp", "pebundle", ".boom", ".ccg", ".charmve", ".ecode", ".edata2" };
        // 5.28.8 (QA): the encoded command may be in quotes (-Enc "...") - the old GEN_PowerShell rule caught that form.
        // 5.28.8 (GitHub #58): PowerShell also takes "/", an en dash, em dash or horizontal bar as the option dash (U+FFFD is
        // an ANSI-saved dash read as UTF-8). The dash must start a word, so paths and URLs do not count.
        const string Dash = @"(?<=^|[\s""'(,;=])[-/–—―�]";
        // QA: the options may also be an array ('-w','hidden','-enc','...'), so quotes and commas can separate them.
        static readonly Regex B64Run = new Regex(Dash + @"(e|ec|en|enc|enco|encod|encodedcommand)[""']?[\s,][\s,""']*[A-Za-z0-9+/=]{40,}", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
        static readonly Regex LongB64 = new Regex(@"[A-Za-z0-9+/]{2000,}={0,2}", RegexOptions.CultureInvariant);
        static readonly Regex Quoted = new Regex("'[^']*'|\"[^\"]*\"", RegexOptions.CultureInvariant);
        static readonly Regex Hidden = new Regex(Dash + @"(w|wi|win|window|windowstyle)[""']?[\s,][\s,""']*(hidden|1)\b", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
        static readonly Regex NoProfile = new Regex(Dash + @"(nop|noni)|\bbypass\b", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

        public static ScanHit Check(string name, byte[] buf, int len)
        {
            string file = name; int gt = file.LastIndexOf('>'); if (gt >= 0) file = file.Substring(gt + 1);
            int sl = Math.Max(file.LastIndexOf('\\'), file.LastIndexOf('/')); if (sl >= 0) file = file.Substring(sl + 1);
            bool isPe = len > 64 && buf[0] == 'M' && buf[1] == 'Z';
            // Name tricks (T1036): right-to-left override characters, or a document name hiding a program.
            if (file.IndexOf('\u202E') >= 0 || file.IndexOf('\u202D') >= 0 || file.IndexOf('\u202B') >= 0)
                return Hit(name, "Heuristic.NameTrick.RightToLeft", 10, "file name uses a hidden right-to-left character to fake its extension");
            // 5.28.5: a library file inside a package folder (node_modules, Python site-packages) is run by its tool, never
            // double-clicked, and test files there have names like "Iterator.zip.js" - not a name trick.
            bool package = name.IndexOf("\\node_modules\\", StringComparison.OrdinalIgnoreCase) >= 0 || name.IndexOf("/node_modules/", StringComparison.OrdinalIgnoreCase) >= 0
                || name.IndexOf("\\site-packages\\", StringComparison.OrdinalIgnoreCase) >= 0
                // 5.28.8 (GitHub #35): Windows and Office name a recent-items shortcut after the file opened ("photo.zip.lnk")
                || (file.EndsWith(".lnk", StringComparison.OrdinalIgnoreCase) && (name.IndexOf("\\Microsoft\\Windows\\Recent\\", StringComparison.OrdinalIgnoreCase) >= 0 || name.IndexOf("\\Microsoft\\Office\\Recent\\", StringComparison.OrdinalIgnoreCase) >= 0));
            if (!package && (DoubleExt.IsMatch(file) || PadExt.IsMatch(file)))
            {
                string ext = Path.GetExtension(file).ToLowerInvariant();
                bool real = isPe || Array.IndexOf(ScriptExt, ext) >= 0 || ext == ".jar" || ext == ".msi";
                if (real) return Hit(name, "Heuristic.NameTrick.DoubleExtension", 8, "a program named like a document or picture (" + file + ")");
            }
            if (isPe) return CheckPe(name, buf, len);
            string e2 = Path.GetExtension(file).ToLowerInvariant();
            if (Array.IndexOf(ScriptExt, e2) >= 0 && len <= 4 * 1024 * 1024) return CheckScript(name, e2, buf, len);
            return null;
        }

        static ScanHit Hit(string name, string threat, int score, string why)
        {
            var h = new ScanHit(); h.Path = name; h.Threat = threat; h.Layer = "heuristic"; h.Detail = "suspicious (score " + score + "): " + why; return h;
        }

        // 5.28.8 (#59): bounded by the file's length, not the array's - a reused read buffer is longer than the file.
        static double Entropy(byte[] b, int len, long off, long n)
        {
            if (off < 0 || n <= 0) return 0; long end = Math.Min(Math.Min(b.Length, len), off + n); if (end <= off) return 0;
            var f = new long[256]; for (long i = off; i < end; i++) f[b[i]]++;
            double t = end - off, h = 0; foreach (long c in f) if (c > 0) { double q = c / t; h -= q * Math.Log(q, 2); }
            return h;
        }

        static ScanHit CheckPe(string name, byte[] buf, int len)
        {
            PeInfo p = PeInfo.Parse(buf, len); if (p == null) return null;
            int score = 0; var why = new List<string>();
            var fns = new HashSet<string>(StringComparer.OrdinalIgnoreCase); foreach (string[] im in p.Imports) if (im[1].Length > 0) fns.Add(im[1]);
            Func<string[], bool> any = delegate (string[] xs) { foreach (string x in xs) if (fns.Contains(x)) return true; return false; };
            // T1055 process injection: allocate + write in another process + start code there.
            if (any(new[] { "VirtualAllocEx", "NtAllocateVirtualMemory", "ZwAllocateVirtualMemory" }) && any(new[] { "WriteProcessMemory", "NtWriteVirtualMemory", "ZwWriteVirtualMemory" })
                && any(new[] { "CreateRemoteThread", "CreateRemoteThreadEx", "NtCreateThreadEx", "RtlCreateUserThread", "QueueUserAPC", "NtQueueApcThread", "SetThreadContext", "NtSetContextThread" }))
            { score += 3; why.Add("imports for injecting code into other programs"); }
            if (!p.IsDotNet)
            {
                PeSection ep = null; int epi = -1;
                for (int i = 0; i < p.Sections.Count; i++) { PeSection sc = p.Sections[i]; if (p.EntryPointRva >= sc.VirtualAddress && p.EntryPointRva < sc.VirtualAddress + Math.Max(sc.VirtualSize, sc.RawSize)) { ep = sc; epi = i; break; } }
                if (ep != null && (ep.Characteristics & 0x80000000L) != 0 && (ep.Characteristics & 0x20000000L) != 0) { score += 3; why.Add("starts in a section that is both writable and executable (self-modifying)"); }
                if (ep == null && p.EntryPointRva > 0 && (p.Characteristics & 0x2000) == 0) { score += 2; why.Add("start address outside every section"); }
                else if (ep != null && epi == p.Sections.Count - 1 && p.Sections.Count > 2) { score += 1; why.Add("starts in the last section"); }
                foreach (PeSection sc in p.Sections) { if (Array.IndexOf(Packers, sc.Name.ToLowerInvariant()) >= 0) { score += 2; why.Add("packed with " + sc.Name); break; } }
                if (ep != null && ep.RawSize >= 4096 && Entropy(buf, len, ep.RawOffset, ep.RawSize) > 7.3) { score += 2; why.Add("program code is encrypted or compressed"); }
                if (fns.Count > 0 && fns.Count <= 6 && fns.Contains("GetProcAddress") && (fns.Contains("LoadLibraryA") || fns.Contains("LoadLibraryW") || fns.Contains("LoadLibraryExA") || fns.Contains("LoadLibraryExW")))
                { score += 2; why.Add("hides what it uses (only " + fns.Count + " imports, looked up at run time)"); }
                if (p.Imports.Count == 0 && p.Subsystem != 1 && (p.Characteristics & 0x2000) == 0) { score += 1; why.Add("no imports"); }
            }
            if (p.NumberOfSignatures > 0) { score -= 4; why.Add("carries a digital signature (-4)"); }
            if (score < Threshold) return null;
            return Hit(name, p.IsDotNet ? "Heuristic.Suspicious.DotNet" : "Heuristic.Suspicious.Program", score, string.Join("; ", why));
        }

        static ScanHit CheckScript(string name, string ext, byte[] buf, int len)
        {
            // Text as UTF-8 plus, when it looks like UTF-16 (PowerShell, shortcuts), the UTF-16 reading.
            // 5.28.8 (#58): UTF-8, so an en or em dash stays one character (ASCII made it three question marks).
            string t = Encoding.UTF8.GetString(buf, 0, len);
            int zeros = 0; for (int i = 1; i < Math.Min(len, 4096); i += 2) if (buf[i] == 0) zeros++;
            if (zeros > 64 || ext == ".lnk") t += "\n" + Encoding.Unicode.GetString(buf, 0, len & ~1);
            // cmd drops a caret before a letter ("p^owershell -e^nc"), so a batch file is read the way cmd reads it.
            if (ext == ".bat" || ext == ".cmd") t = t.Replace("^", "");
            string l = t.ToLowerInvariant();
            int score = 0; var why = new List<string>();
            Func<string, bool> has = delegate (string x) { return l.IndexOf(x, StringComparison.Ordinal) >= 0; };
            Func<string[], bool> any = delegate (string[] xs) { foreach (string x in xs) if (l.IndexOf(x, StringComparison.Ordinal) >= 0) return true; return false; };
            bool ps = has("powershell") || has("pwsh") || ext == ".ps1" || ext == ".psm1";
            // Download-and-run, hidden start and certutil only count when they sit on the same line (one command):
            // big legitimate scripts (YUMRAM's own included) mention downloading and starting things far apart.
            // Lines that are detection patterns (a regex listing these very commands, as security tools have) are not commands.
            var cmdLines = new List<string>();
            // On such a line only what is OUTSIDE quotes counts: a pattern keeps the words in a string, a real command
            // does not - so tacking "# (?i)" or "||||" onto a malicious line hides nothing.
            foreach (string ln in l.Split('\n'))
            {
                int bars = 0; foreach (char ch in ln) if (ch == '|') bars++;
                cmdLines.Add(bars > 8 || ln.Contains("(?i)") || ln.Contains("\\b") ? Quoted.Replace(ln, "''") : ln);
            }
            string[] lines = cmdLines.ToArray();
            Func<string[], string[], bool> sameLine = delegate (string[] a, string[] b)
            {
                foreach (string ln in lines) { bool x = false, y = false; foreach (string s in a) if (ln.IndexOf(s, StringComparison.Ordinal) >= 0) { x = true; break; } if (!x) continue; foreach (string s in b) if (ln.IndexOf(s, StringComparison.Ordinal) >= 0) { y = true; break; } if (y) return true; }
                return false;
            };
            string[] runW = { "iex", "invoke-expression", "scriptblock]::create", ".invoke()", "start-process", ".run(", "shellexecute", "rundll32", "regsvr32", "mshta", "wscript", "cscript", "start \"\"", "&& start", "& start " };
            string[] dlW = { "downloadstring", "downloaddata", "downloadfile", "invoke-webrequest", "invoke-restmethod", " iwr ", " irm ", "(iwr ", "(irm ", "|iwr ", "|irm ", "net.webclient", "start-bitstransfer", "bitsadmin /transfer", "urlcache", "msxml2.xmlhttp", "winhttp.winhttprequest", "curl ", "wget " };
            bool run = any(runW);
            bool download = any(new[] { "downloadstring", "downloaddata", "downloadfile", "invoke-webrequest", "invoke-restmethod", " iwr ", " irm ", "(iwr ", "(irm ", "net.webclient", "start-bitstransfer", "bitsadmin /transfer", "urlcache", "msxml2.xmlhttp", "winhttp.winhttprequest", "adodb.stream", "curl ", "wget " });
            if (ps && B64Run.IsMatch(t)) { score += 4; why.Add("runs a hidden base64-encoded PowerShell command"); }
            if (has("frombase64string") && (has("iex") || has("invoke-expression") || has("scriptblock]::create") || has("load("))) { score += 4; why.Add("decodes base64 and runs it"); }
            if (download && run && sameLine(dlW, runW)) { score += 4; why.Add("downloads something and runs it"); }
            // A hidden window counts with -NoProfile / -NonInteractive / Bypass, or (#58) with an encoded command on the same line.
            bool hid = false; foreach (string ln in lines) if (Hidden.IsMatch(ln) && (NoProfile.IsMatch(ln) || B64Run.IsMatch(ln))) { hid = true; break; }
            if (hid) { score += 2; why.Add("starts PowerShell hidden, without profile or policy"); }
            if (has(R("slitUismA").ToLowerInvariant()) || has(R("deliaFtinIisma").ToLowerInvariant()) || has(R("reffuBnacSismA").ToLowerInvariant())) { score += 5; why.Add("tries to switch off Windows' script scanning (AMSI)"); }
            if ((has(R("ecnereferPpM-tes").ToLowerInvariant()) && (has(R("gnirotinoMemitlaeRelbasid").ToLowerInvariant()) || has(R("gnirotinoMroivaheBelbasid").ToLowerInvariant()))) || has(R("htaPnoisulcxE- ecnereferPpM-dda").ToLowerInvariant()) || has(R("ssecorPnoisulcxE- ecnereferPpM-dda").ToLowerInvariant()))
            { score += 4; why.Add("switches off or blinds the antivirus"); }
            // T1490: each recovery-wiping command counts; two together (or wiping every shadow copy) is ransomware's routine.
            int wipe = 0;
            if (sameLine(new[] { R("eteled nimdassv") }, new[] { R("swodahs") })) wipe += sameLine(new[] { R("eteled nimdassv") }, new[] { "/all" }) ? 2 : 1;
            if (has(R("eteled ypocwodahs cimw")) || (has("win32_shadowcopy") && has(".delete("))) wipe++;
            if (has(R("golatac eteled nimdabw"))) wipe++;
            if (sameLine(new[] { "bcdedit" }, new[] { R("on delbaneyrevocer"), R("seruliafllaerongi") })) wipe++;
            if (wipe > 0) { score += wipe >= 2 ? 6 + 2 * (wipe - 2) : 4; why.Add("deletes Windows' backup copies or recovery (ransomware does this)"); }
            if (has("mshta") && (has("mshta http") || has("mshta vbscript:") || has("mshta javascript:") || has("mshta.exe http"))) { score += 3; why.Add("runs a script from the web through mshta"); }
            if (has("regsvr32") && (has("/i:http") || has("scrobj.dll"))) { score += 4; why.Add("loads a remote script through regsvr32"); }
            if (has("rundll32") && has("javascript:")) { score += 4; why.Add("runs JavaScript through rundll32"); }
            if (sameLine(new[] { "certutil" }, new[] { "-decode", "-urlcache" })) { score += 2; why.Add("uses certutil to download or decode files"); }
            int chr = Count(l, "chr("), fcc = Count(l, "fromcharcode"), conc = Count(l, "\"+\"") + Count(l, "'+'");
            if ((chr > 60 || fcc > 20 || conc > 120) && any(new[] { "execute", "eval(", "iex", "invoke-expression", ".run(" })) { score += 3; why.Add("heavily obfuscated text that is then executed"); }
            if (LongB64.IsMatch(t) && run) { score += 2; why.Add("carries a long encoded blob"); }
            if (ext == ".lnk" && ps && score > 0) { score += 2; why.Add("a shortcut that launches PowerShell"); }
            if (ext == ".hta" || ext == ".sct") { if (download) { score += 1; why.Add("an HTML application that downloads"); } }
            if (score < Threshold) return null;
            return Hit(name, "Heuristic.Suspicious.Script", score, string.Join("; ", why));
        }

        static int Count(string s, string x) { int n = 0, i = 0; while ((i = s.IndexOf(x, i, StringComparison.Ordinal)) >= 0) { n++; i += x.Length; if (n > 1000) break; } return n; }
    }

    // 5.27.8: a SHA-256, SHA-1 or MD5 as up to four 64-bit numbers plus its length (so an MD5 never equals the start of a
    // SHA-256).
    internal struct HKey : IEquatable<HKey>
    {
        public ulong A, B, C, D; public byte L;
        static int Nib(char ch) { if (ch >= '0' && ch <= '9') return ch - '0'; ch = (char)(ch | 0x20); if (ch >= 'a' && ch <= 'f') return ch - 'a' + 10; return -1; }
        public static bool TryParse(string hex, out HKey k)
        {
            k = new HKey();
            if (hex == null || (hex.Length != 64 && hex.Length != 40 && hex.Length != 32)) return false;
            ulong[] w = new ulong[4];
            for (int i = 0; i < hex.Length; i++) { int v = Nib(hex[i]); if (v < 0) return false; w[i / 16] = (w[i / 16] << 4) | (uint)v; }
            k.A = w[0]; k.B = w[1]; k.C = w[2]; k.D = w[3]; k.L = (byte)hex.Length; return true;
        }
        public bool Equals(HKey o) { return A == o.A && B == o.B && C == o.C && D == o.D && L == o.L; }
        public override bool Equals(object o) { return o is HKey && Equals((HKey)o); }
        public override int GetHashCode() { return (int)A ^ (int)(A >> 32) ^ (int)B ^ L; }
    }

    public class Engine
    {
        List<Rule> rules = new List<Rule>();
        Dictionary<uint, List<Anchor>> exact = new Dictionary<uint, List<Anchor>>(), folded = new Dictionary<uint, List<Anchor>>();
        bool[] exactPre = new bool[65536], foldedPre = new bool[65536];
        List<Anchor> shortAnchors = new List<Anchor>();   // literal pieces of 2-3 bytes (checked with IndexOf)
        List<StrDef> regexAlways = new List<StrDef>();
        // 5.27.8: hashes are kept as binary keys (about 60 bytes each instead of ~250 as strings), so hundreds of thousands
        // of known-malware hashes fit in a few MB. Names are shared: each family name is stored once.
        Dictionary<HKey, int> hashes = new Dictionary<HKey, int>();
        List<string> hashNames = new List<string>(); Dictionary<string, int> hashNameIndex = new Dictionary<string, int>(StringComparer.Ordinal);
        int c256, c1, c5;
        public LoadReport Report = new LoadReport();
        HashSet<string> disabled = new HashSet<string>(StringComparer.Ordinal);
        public int DisabledCount { get { return disabled.Count; } }
        // Rules the daily build switched off because they flagged a clean Windows file (yumram_disabled.txt).
        public void LoadDisabledFile(string path) { foreach (string l in File.ReadAllLines(path)) { string t = l.Trim(); if (t.Length > 0 && t[0] != '#') disabled.Add(t); } stateVer++; }
        public int MaxReadBytes = 64 * 1024 * 1024;
        public int MaxArchiveEntryBytes = 32 * 1024 * 1024;
        public int MaxArchiveEntries = 2000;
        public int RuleCount { get { return rules.Count; } }
        public int HashCount { get { return hashes.Count; } }
        string HashLookup(string hex) { HKey k; int i; if (hex != null && HKey.TryParse(hex, out k) && hashes.TryGetValue(k, out i)) return hashNames[i]; return null; }

        static readonly byte[] lowerMap = BuildLower();
        static byte[] BuildLower() { var m = new byte[256]; for (int i = 0; i < 256; i++) m[i] = (byte)((i >= 'A' && i <= 'Z') ? i + 32 : i); return m; }
        internal static byte[] Lower(byte[] b) { var r = new byte[b.Length]; for (int i = 0; i < b.Length; i++) r[i] = lowerMap[b[i]]; return r; }

        public Engine()
        {
            // Built in: the EICAR anti-virus test file, so every install can prove the engine works.
            LoadRulesText("rule EICAR_Test_File { meta: description = \"EICAR anti-virus test file (harmless)\" strings: $a = \"X5O!P%@AP[4\\\\PZX54(P^)7CC)7}$EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*\" condition: $a at 0 and filesize < 256 }", "builtin");
        }

        public void LoadRulesFile(string path) { LoadRulesText(File.ReadAllText(path), path); }

        public void LoadRulesText(string text, string name)
        {
            var parser = new Parser(text); parser.Texts = new Dictionary<Rule, string>(); Report.Files++;
            List<Rule> got = parser.ParseFile(Report, name);
            NoteRulePrints(got, parser.Texts, Path.GetFileName(name ?? ""));   // 5.28.9 (#59)
            foreach (Rule r in got)
            {
                try { r.Source = Path.GetFileName(name ?? ""); Index(r); r.NeedsString = r.Strings.Count > 0 && Needs(r.Cond); r.Index = rules.Count; rules.Add(r); Report.Rules++; }
                catch (Unsupported ex) { Report.Skipped++; if (Report.Problems.Count < 200) Report.Problems.Add(Path.GetFileName(name) + ": " + r.Name + ": " + ex.Message); }
            }
            stateVer++;
        }

        public void LoadHashFile(string path)
        {
            foreach (string line in File.ReadLines(path))
            {
                string l = line.Trim(); if (l.Length == 0 || l[0] == '#') continue;
                string[] parts = l.Split(':'); string h = parts[0]; string n = parts.Length >= 3 ? parts[2] : "Malware.Hash";
                HKey k; if (!HKey.TryParse(h, out k)) continue;
                int ni; if (!hashNameIndex.TryGetValue(n, out ni)) { ni = hashNames.Count; hashNames.Add(n); hashNameIndex[n] = ni; }
                if (!hashes.ContainsKey(k)) { if (h.Length == 64) c256++; else if (h.Length == 40) c1++; else c5++; }
                hashes[k] = ni; Report.Hashes++;
            }
            stateVer++;
        }

        void Index(Rule r)
        {
            foreach (StrDef s in r.Strings)
            {
                if (s.Kind == 1)
                {
                    if (s.RxAnchors == null) { regexAlways.Add(s); continue; }
                    foreach (byte[] ra in s.RxAnchors)
                    {
                        if (s.RxAscii) AddAnchor(s, null, 0, 0, ra, s.RxAnchorNoCase);
                        if (s.RxWide) AddAnchor(s, null, 0, 0, new byte[] { ra[0], 0, ra[1], 0 }, s.RxAnchorNoCase);
                    }
                    continue;
                }
                foreach (Variant v in s.Variants)
                {
                    // the longest fully-known run in any segment is the anchor
                    int bestSeg = -1, bestOff = 0, bestLen = 0;
                    for (int si = 0; si < v.Segs.Count; si++)
                    {
                        Seg sg = v.Segs[si]; int run = 0;
                        for (int i = 0; i <= sg.B.Length; i++)
                        {
                            if (i < sg.B.Length && sg.M[i] == 0xFF) { run++; continue; }
                            if (run > bestLen) { bestLen = run; bestSeg = si; bestOff = i - run; }
                            run = 0;
                        }
                    }
                    if (bestLen < 2) throw new Unsupported("string " + s.Id + " has no 2 known bytes in a row");
                    var seg = v.Segs[bestSeg]; var key = new byte[Math.Min(bestLen, 4)]; Array.Copy(seg.B, bestOff, key, 0, key.Length);
                    if (bestLen >= 4) AddAnchor(s, v, bestSeg, bestOff, key, v.NoCase);
                    else { var a = new Anchor(); a.S = s; a.V = v; a.Seg = bestSeg; a.Off = bestOff; a.Len = bestLen; shortAnchors.Add(a); }
                }
            }
        }

        void AddAnchor(StrDef s, Variant v, int seg, int off, byte[] key4, bool nocase)
        {
            var a = new Anchor(); a.S = s; a.V = v; a.Seg = seg; a.Off = off; a.Len = 4;
            uint k = (uint)(key4[0] | key4[1] << 8 | key4[2] << 16 | key4[3] << 24);
            var d = nocase ? folded : exact; var pre = nocase ? foldedPre : exactPre;
            List<Anchor> l; if (!d.TryGetValue(k, out l)) { l = new List<Anchor>(); d[k] = l; }
            l.Add(a); pre[k & 0xFFFF] = true; anchorCount++;
        }

        // ------------------------------------------------ scanning
        // True for plain text that defines YARA rules: "rule Name {" followed by a "condition:" section, with no NUL bytes
        // in the first 64 KB (so a program or a document is never treated as one).
        public static bool LooksLikeRuleSource(byte[] buf, int len)
        {
            int n = Math.Min(len, 65536); if (n < 20) return false;
            for (int i = 0; i < n; i++) if (buf[i] == 0) return false;
            string t = Encoding.UTF8.GetString(buf, 0, n);
            return System.Text.RegularExpressions.Regex.IsMatch(t, @"(?m)^\s*(private\s+|global\s+)*rule\s+[A-Za-z_][A-Za-z0-9_]*\s*(:[^{\r\n]*)?\{?\s*$") &&
                   System.Text.RegularExpressions.Regex.IsMatch(t, @"(?m)^\s*condition\s*:");
        }

        // 5.28.3 (user: "6 found ... is that referring to yumram because its not virus"): YUMRAM's own source files - its
        // scripts and tests, or saved copies of them (an editor's history keeps them without their names) - describe
        // malware to catch it (a test's pretend miner config, rule words), so the pattern rules flagged them. A text file
        // that opens with YUMRAM's licence header is YUMRAM's own source: the hash layer still checks it, the pattern
        // rules and the suspicious-script check do not.
        public static bool LooksLikeYumramSource(byte[] buf, int len)
        {
            int n = Math.Min(len, 600); if (n < 80) return false;
            for (int i = 0; i < Math.Min(len, 65536); i++) if (buf[i] == 0) return false;
            string t = Encoding.UTF8.GetString(buf, 0, n);
            return System.Text.RegularExpressions.Regex.IsMatch(t, @"\A\uFEFF?(#requires[^\r\n]*\r?\n)?(#|//) Copyright \(C\) 20\d\d BMJ Software\r?\n(#|//) YUMRAM is free software under the GNU GPL v3 or later");
        }
        // 5.28.4 (GitHub #15): files whose content or identity changed while they were read (never cached as clean).
        public int ChangedDuringScan;
        // Every find carries the SHA-256 of the exact bytes the rules looked at, the file's identity (volume + file ID) and
        // size, and whether it changed while being read - quarantine checks them again before it moves anything.
        public List<ScanHit> ScanFile(string path)
        {
            string h256, id; long size; bool changed;
            tLastH1 = null; tLastH5 = null;
            var hits = ScanFileCore(path, out h256, out id, out size, out changed);
            string top1 = tLastH1, top5 = tLastH5;   // 5.28.9 (#59): the clean-file memory keeps a piece of each hash
            if (changed) { tCut = true; System.Threading.Interlocked.Increment(ref ChangedDuringScan); }
            foreach (var h in hits) { h.Sha256 = h256; h.FileId = id; h.Size = size; h.Changed = changed; }
            // 5.28.4 (#15): hidden data streams ("file:name") are checked on their own - malware can hide there behind a
            // harmless file. Mark-of-the-Web (Zone.Identifier) is metadata and skipped. At most 16 per file, each within the
            // read limit; anything over is "not read in full" (never remembered as clean).
            if (ScanStreams && !FileVault.IsStreamPath(path))
            {
                List<KeyValuePair<string, long>> streams = null;
                try { streams = FileVault.NamedStreams(path); } catch (Exception) { }
                if (streams != null)
                {
                    int n = 0;
                    foreach (var s in streams)
                    {
                        if (s.Value <= 0) continue;
                        if (++n > 16 || s.Value > MaxReadBytes) { tCut = true; continue; }
                        string sp = path + ":" + s.Key, sh; string sid; long ss; bool sc;
                        try
                        {
                            var shits = ScanFileCore(sp, out sh, out sid, out ss, out sc);
                            System.Threading.Interlocked.Increment(ref StreamsScanned); tNested = true;
                            if (sc) { tCut = true; System.Threading.Interlocked.Increment(ref ChangedDuringScan); }
                            foreach (var h in shits) { h.Path = sp; h.Sha256 = sh; h.FileId = sid; h.Size = ss; h.Changed = sc; h.Detail = "hidden data stream \"" + s.Key + "\"; " + h.Detail; hits.Add(h); }
                        }
                        catch (Exception) { tCut = true; }
                    }
                }
            }
            tTop256 = h256; tTop1 = top1; tTop5 = top5;
            return hits;
        }
        public bool ScanStreams = true;
        public int StreamsScanned, LinksSkipped, OnlineOnlySkipped;
        // 5.28.4 (GitHub #11): files in which nothing was found but that were not read in full (archive limits, damaged or
        // unreadable parts, the rule time limit) - reported as "partly checked", never as clean; and skipped (excluded) items.
        public int PartlyRead, Excluded;
        List<ScanHit> ScanFileCore(string path, out string h256, out string fileId, out long size, out bool changed)
        {
            var hits = new List<ScanHit>();
            h256 = null; fileId = null; size = 0; changed = false;
            if (!FileVault.IsStreamPath(path) && !File.Exists(path)) return hits;
            byte[] buf; int len; string h1 = null, h5 = null;
            // Shared read (other programs keep working); the file's identity, size and write time are taken from the handle
            // before and after the read - if any of them moved, the result is marked "changed during scan".
            using (var fs = FileVault.OpenForScan(path))
            {
                string before = FileVault.State(fs.SafeFileHandle); fileId = FileVault.IdOf(before);
                long len0 = fs.Length;
                len = (int)Math.Min(len0, (long)MaxReadBytes);
                // 5.28.8 (#59): a folder scan's worker reuses one read buffer for files up to ReuseReadBytes (sized up in
                // powers of two), instead of a new array per file that waits for a full collection. Every reader stops at
                // len, never at the array's end. Other callers (single files, the parallel clean-corpus check) allocate.
                if (tReuse && len <= ReuseReadBytes)
                {
                    if (tBuf == null || tBuf.Length < len) { int sz = 1 << 20; while (sz < len) sz <<= 1; tBuf = new byte[Math.Min(sz, Math.Max(ReuseReadBytes, len))]; }
                    buf = tBuf;
                }
                else buf = new byte[len];
                using (var s256 = new SHA256CryptoServiceProvider())
                using (var s1 = new SHA1CryptoServiceProvider())
                using (var m5 = new MD5CryptoServiceProvider())
                {
                    bool w1 = c1 > 0, w5 = c5 > 0; long r0 = System.Diagnostics.Stopwatch.GetTimestamp();
                    // 5.28.6 (GitHub #35): one 1 MB read buffer per worker thread, reused (was a new one for every file).
                    var chunk = tChunk ?? (tChunk = new byte[1 << 20]); int read; long pos = 0;
                    while ((read = fs.Read(chunk, 0, chunk.Length)) > 0)
                    {
                        if (pos < len) Buffer.BlockCopy(chunk, 0, buf, (int)pos, (int)Math.Min(read, len - pos));
                        s256.TransformBlock(chunk, 0, read, null, 0); if (w1) s1.TransformBlock(chunk, 0, read, null, 0); if (w5) m5.TransformBlock(chunk, 0, read, null, 0);
                        pos += read;
                    }
                    s256.TransformFinalBlock(new byte[0], 0, 0); h256 = Hex(s256.Hash);
                    if (w1) { s1.TransformFinalBlock(new byte[0], 0, 0); h1 = Hex(s1.Hash); }
                    if (w5) { m5.TransformFinalBlock(new byte[0], 0, 0); h5 = Hex(m5.Hash); }
                    size = pos;
                    System.Threading.Interlocked.Add(ref ReadTicks, System.Diagnostics.Stopwatch.GetTimestamp() - r0);
                    System.Threading.Interlocked.Add(ref BytesRead, pos);
                }
                string after = FileVault.State(fs.SafeFileHandle);
                changed = before == null || after != before || size != len0;
                if (size < len) len = (int)size;   // truncated while read: only the bytes really read are analysed
            }
            tLastH1 = h1; tLastH5 = h5;
            string hn = null;
            hn = HashLookup(h256); if (hn == null) hn = HashLookup(h1); if (hn == null) hn = HashLookup(h5);
            if (hn != null) { var hh = new ScanHit(); hh.Path = path; hh.Threat = hn; hh.Layer = "hash"; hh.Detail = "SHA-256 " + h256; hits.Add(hh); return hits; }
            // 5.27.9: a threat-rule file (YUMRAM's own rules, a copy of them, or any YARA rule set) is a list of the words
            // malware contains, not malware - checking it against the rules flagged YUMRAM's own rules as a crypto-miner.
            if (LooksLikeRuleSource(buf, len) || LooksLikeYumramSource(buf, len)) return hits;
            ScanBuffer(path, buf, len, size, hits);
            if (hits.Count == 0)
            {
                var bud = new Budget(MaxArchiveEntries, MaxContainerBytes); long a0 = System.Diagnostics.Stopwatch.GetTimestamp();
                try {
                if (IsIso(buf, len))
                {
                    // Disk images are read from the file itself (they can be bigger than the 64 MB read buffer). 5.28.4 (#15):
                    // only when it is still the same, unchanged file; otherwise the result is marked changed.
                    try
                    {
                        using (var fs = FileVault.OpenForScan(path))
                        {
                            string now = FileVault.State(fs.SafeFileHandle);
                            if (now == null || FileVault.IdOf(now) != fileId || fs.Length != size) changed = true;
                            else { tNested = true; ScanIso(path, fs, hits, 0, bud); }
                        }
                    }
                    catch (Exception) { tCut = true; }   // 5.28.4 (#15): an image that could not be read is not "clean"
                }
                else if (size <= MaxReadBytes) ScanContainer(path, buf, len, hits, 0, bud);
                }
                finally { System.Threading.Interlocked.Add(ref ArchiveTicks, System.Diagnostics.Stopwatch.GetTimestamp() - a0); }   // #59 (includes the entries' own pattern checks)
            }
            return hits;
        }

        // ---- containers (5.27.9)
        public int MaxContainerDepth = 3;
        public long MaxContainerBytes = 256L * 1024 * 1024;   // unpacked bytes per top file
        class Budget { public int Entries; public long Bytes; public Budget(int e, long b) { Entries = e; Bytes = b; } public bool Take(long n) { if (Entries <= 0 || Bytes < n) { tCut = true; return false; } Entries--; Bytes -= n; return true; } }
        // 5.28.4: set when this thread's current file was not read in full (archive or regex budget ran out) - such a file
        // is never remembered as clean.
        [ThreadStatic] internal static bool tCut;
        [ThreadStatic] static byte[] tChunk;
        // 5.28.8 (#59): the reused read buffer, only on a folder scan's own worker threads (they end with the scan).
        [ThreadStatic] static byte[] tBuf; [ThreadStatic] static bool tReuse;
        public int ReuseReadBytes = 8 * 1024 * 1024;

        static bool IsZip(byte[] b, int len) { return len > 4 && b[0] == 'P' && b[1] == 'K' && b[2] == 3 && b[3] == 4; }
        static bool IsGzip(byte[] b, int len) { return len > 18 && b[0] == 0x1f && b[1] == 0x8b && b[2] == 8; }
        static bool IsTar(byte[] b, int len) { return len >= 512 && b[257] == 'u' && b[258] == 's' && b[259] == 't' && b[260] == 'a' && b[261] == 'r'; }
        static bool IsIsoAt(byte[] b, int len) { return len >= 0x8006 && b[0x8001] == 'C' && b[0x8002] == 'D' && b[0x8003] == '0' && b[0x8004] == '0' && b[0x8005] == '1'; }
        static bool IsIso(byte[] b, int len) { return IsIsoAt(b, len); }

        void ScanContainer(string name, byte[] buf, int len, List<ScanHit> hits, int depth, Budget bud)
        {
            if (IsZip(buf, len) || IsGzip(buf, len) || IsTar(buf, len) || IsIso(buf, len)) tNested = true;   // 5.28.9 (#59)
            if (depth >= MaxContainerDepth) return;
            try
            {
                if (IsZip(buf, len)) ScanZipInner(name, buf, len, hits, depth, bud);
                else if (IsGzip(buf, len)) ScanGzip(name, buf, len, hits, depth, bud);
                else if (IsTar(buf, len)) ScanTar(name, buf, len, hits, depth, bud);
                else if (IsIso(buf, len)) using (var ms = new MemoryStream(buf, 0, len, false)) ScanIso(name, ms, hits, depth, bud);
            }
            catch (Exception) { tCut = true; }   // damaged or unreadable: not read in full, so never remembered as clean (#15)
        }

        // One file found inside a container: fingerprint, rules, heuristics - then, if clean, look inside it too.
        void ScanInner(string name, byte[] inner, List<ScanHit> hits, int depth, Budget bud)
        {
            string ih = Sha256Of(inner); string ihn = HashLookup(ih);
            if (ihn == null && (c1 > 0 || c5 > 0))
            {
                if (c1 > 0) using (var s1 = new SHA1CryptoServiceProvider()) ihn = HashLookup(Hex(s1.ComputeHash(inner)));
                if (ihn == null && c5 > 0) using (var m5 = new MD5CryptoServiceProvider()) ihn = HashLookup(Hex(m5.ComputeHash(inner)));
            }
            if (ihn != null) { var hh = new ScanHit(); hh.Path = name; hh.Threat = ihn; hh.Layer = "hash"; hh.Detail = "SHA-256 " + ih; hits.Add(hh); return; }
            if (LooksLikeRuleSource(inner, inner.Length) || LooksLikeYumramSource(inner, inner.Length)) return;
            int before = hits.Count;
            ScanBuffer(name, inner, inner.Length, inner.Length, hits);
            if (hits.Count == before) ScanContainer(name, inner, inner.Length, hits, depth + 1, bud);
        }

        static byte[] ReadAll(Stream s, long want)
        {
            var b = new byte[want]; int off = 0, r;
            while (off < b.Length && (r = s.Read(b, off, b.Length - off)) > 0) off += r;
            if (off == b.Length) return b;
            var t = new byte[off]; Buffer.BlockCopy(b, 0, t, 0, off); return t;
        }

        // Reads at most cap bytes, whatever the archive declared (declared only sizes the first buffer); more = there was more.
        static byte[] ReadCapped(Stream s, long cap, long declared, out bool more)
        {
            more = false; var b = new byte[(int)Math.Max(1, Math.Min(cap, Math.Max(declared, 0)))]; int off = 0, r;
            while (true)
            {
                if (off == b.Length)
                {
                    int x = s.ReadByte(); if (x < 0) break;                      // honest entry: exactly its size, no copy
                    if (b.Length >= cap) { more = true; break; }                  // more than the cap: checked in part
                    var g = new byte[(int)Math.Min(cap, Math.Max(65536L, (long)b.Length * 2))]; Buffer.BlockCopy(b, 0, g, 0, off); b = g;
                    b[off++] = (byte)x; continue;
                }
                if ((r = s.Read(b, off, b.Length - off)) <= 0) break;
                off += r;
            }
            if (off == b.Length) return b;
            var t = new byte[off]; Buffer.BlockCopy(b, 0, t, 0, off); return t;
        }

        void ScanZipInner(string path, byte[] buf, int len, List<ScanHit> hits, int depth, Budget bud)
        {
            using (var ms = new MemoryStream(buf, 0, len, false))
            {
                // 5.28.9 (QA, Z6): when the table of contents (central directory) cannot be read - cut off, damaged - the
                // entries are read from their own headers the way Windows' tar.exe does. The table is read in full before
                // any entry is checked, so an entry is never checked twice.
                ZipArchive za; List<ZipArchiveEntry> entries;
                try { za = new ZipArchive(ms, ZipArchiveMode.Read); }
                catch (Exception) { ScanZipLocalHeaders(path, buf, len, hits, depth, bud); return; }
                using (za)
                {
                    try { entries = new List<ZipArchiveEntry>(za.Entries); }
                    catch (Exception) { ScanZipLocalHeaders(path, buf, len, hits, depth, bud); return; }
                    foreach (ZipArchiveEntry e in entries)
                    {
                        // 5.28.8 (CEO, with #59): an entry's declared size is never trusted - a harmful archive can say
                        // "small" and unpack to more (or say 0 and hold data). What is really unpacked is counted and stops
                        // at the cap; an entry with more than the cap, or less than it claims, is checked in part (never
                        // called clean).
                        long cap = Math.Min((long)MaxArchiveEntryBytes, bud.Bytes);
                        if (cap <= 0) { tCut = true; break; }
                        byte[] inner; bool more;
                        using (var es = e.Open()) inner = ReadCapped(es, cap, e.Length, out more);
                        if (more || inner.Length < e.Length) tCut = true;
                        if (inner.Length == 0) continue;
                        if (!bud.Take(inner.Length)) break;
                        ScanInner(path + ">" + e.FullName, inner, hits, depth, bud);
                    }
                }
            }
        }

        // ---- 5.28.9 (QA, Z6): a zip whose table of contents is cut off, read from its local file headers
        // Explorer and .NET open a zip through its table of contents at the end; a cut-off one opens in neither, but tar.exe
        // (libarchive) still unpacks it from the headers in front of each entry. These entries are read the same way:
        // header after header from the start (50 4B 03 04), stored (method 0) or deflate (8), each checked like any other
        // entry (same size, count and nesting limits). It stops - nothing is guessed - at anything else: the start of the
        // table of contents, a cut, an encrypted or unknown entry whose length is not known, a stored entry whose length
        // only follows its data (flag bit 3) without a data descriptor that matches it exactly, or a deflate entry whose
        // data descriptor does not match what was unpacked.
        // Encrypted entries (flag bit 0) are never read. The file stays "partly checked" (never clean) even when every
        // entry was read: without the table there is no telling what is missing.
        static uint ZU32(byte[] b, long p) { return (uint)(b[p] | b[p + 1] << 8 | b[p + 2] << 16 | b[p + 3] << 24); }
        static int ZU16(byte[] b, long p) { return b[p] | b[p + 1] << 8; }
        static ulong ZU64(byte[] b, long p) { return ZU32(b, p) | (ulong)ZU32(b, p + 4) << 32; }
        static uint[] crcTable;
        static uint[] CrcTable()
        {
            var t = crcTable;
            if (t == null)
            {
                t = new uint[256];
                for (uint i = 0; i < 256; i++) { uint c = i; for (int k = 0; k < 8; k++) c = (c & 1) != 0 ? 0xEDB88320u ^ (c >> 1) : c >> 1; t[i] = c; }
                crcTable = t;
            }
            return t;
        }
        static uint Crc32Of(byte[] d)
        {
            var t = CrcTable();
            uint crc = 0xFFFFFFFF; for (int i = 0; i < d.Length; i++) crc = t[(crc ^ d[i]) & 0xFF] ^ (crc >> 8);
            return ~crc;
        }

        // 5.28.9 (CEO): where a stored entry with flag bit 3 ends - its length is only in the data descriptor after it.
        // Taken ONLY on an exact match: a descriptor (with or without its own 50 4B 07 08; 8-byte sizes only when the
        // header has a zip64 extra field) whose packed and unpacked sizes are both exactly the number of bytes from the
        // data start to it, and whose CRC-32 is the CRC-32 of those bytes. A look-alike inside the data (CRC or a size
        // wrong) is passed over and the search goes on, at most limit bytes from the data start. Returns the entry's
        // length and sets end to the byte after the descriptor; -1 when there is no exact match (the walk stops there).
        // The CRC is carried along byte by byte, so the search reads each byte once.
        static long ZipStoredDescriptor(byte[] buf, int len, long data, long limit, bool zip64, out long end)
        {
            end = -1;
            var t = CrcTable(); uint run = 0xFFFFFFFF;
            for (long p = data; p - data <= limit && p + 12 <= len; p++)
            {
                ulong d = (ulong)(p - data); uint crc = ~run;
                if (ZU32(buf, p) == 0x08074b50u)
                {
                    if (p + 16 <= len && ZU32(buf, p + 4) == crc && ZU32(buf, p + 8) == d && ZU32(buf, p + 12) == d) { end = p + 16; return (long)d; }
                    if (zip64 && p + 24 <= len && ZU32(buf, p + 4) == crc && ZU64(buf, p + 8) == d && ZU64(buf, p + 16) == d) { end = p + 24; return (long)d; }
                }
                if (ZU32(buf, p) == crc && ZU32(buf, p + 4) == d && ZU32(buf, p + 8) == d) { end = p + 12; return (long)d; }
                if (zip64 && p + 20 <= len && ZU32(buf, p) == crc && ZU64(buf, p + 4) == d && ZU64(buf, p + 12) == d) { end = p + 20; return (long)d; }
                run = t[(run ^ buf[p]) & 0xFF] ^ (run >> 8);
            }
            return -1;
        }

        // Whether a local header's extra field (from..to) holds a zip64 entry (0x0001).
        static bool ZipHasZip64Extra(byte[] buf, long from, long to)
        {
            for (long x = from; x + 4 <= to; )
            {
                int id = ZU16(buf, x), sz = ZU16(buf, x + 2);
                if (x + 4 + sz > to) return false;
                if (id == 1) return true;
                x += 4 + sz;
            }
            return false;
        }

        // Where the entry after a deflate entry with flag bit 3 starts: right after its data descriptor - the one at the
        // spot where the packed data, as long as the descriptor says, ends, with the CRC and size of what was unpacked
        // (with or without its own 50 4B 07 08; 4- or 8-byte sizes). -1 when there is none (the walk stops there).
        static long ZipAfterDescriptor(byte[] buf, int len, long data, byte[] inner)
        {
            uint crc = Crc32Of(inner); ulong un = (ulong)inner.Length;
            for (long p = data; p + 12 <= len; p++)
            {
                ulong d = (ulong)(p - data);
                if (ZU32(buf, p) == 0x08074b50u)
                {
                    if (p + 16 <= len && ZU32(buf, p + 4) == crc && ZU32(buf, p + 8) == d && ZU32(buf, p + 12) == un) return p + 16;
                    if (p + 24 <= len && ZU32(buf, p + 4) == crc && ZU64(buf, p + 8) == d && ZU64(buf, p + 16) == un) return p + 24;
                }
                if (ZU32(buf, p) == crc && ZU32(buf, p + 4) == d && ZU32(buf, p + 8) == un) return p + 12;
                if (p + 20 <= len && ZU32(buf, p) == crc && ZU64(buf, p + 4) == d && ZU64(buf, p + 12) == un) return p + 20;
            }
            return -1;
        }

        void ScanZipLocalHeaders(string path, byte[] buf, int len, List<ScanHit> hits, int depth, Budget bud)
        {
            tCut = true;   // never clean: without the table of contents nobody can tell what is missing
            // Each header is passed at most once (always forward) and at most 65,535 are walked - the most a plain zip can
            // list. Entries that hold data also count against the archive's entry and byte budget, as in a readable zip.
            long pos = 0; int headers = 0;
            while (pos + 30 <= len && headers < 65535)
            {
                if (ZU32(buf, pos) != 0x04034b50u) break;   // the table of contents, a cut or anything else: the end
                headers++;
                int flags = ZU16(buf, pos + 6), method = ZU16(buf, pos + 8), nl = ZU16(buf, pos + 26), xl = ZU16(buf, pos + 28);
                long csize = ZU32(buf, pos + 18), usize = ZU32(buf, pos + 22);
                long nameAt = pos + 30, data = nameAt + nl + xl;
                if (data > len) break;
                bool desc = (flags & 8) != 0;
                if (!desc && (csize == 0xFFFFFFFFL || usize == 0xFFFFFFFFL))
                {
                    // zip64: the real sizes are in the extra field 0x0001 (unpacked, then packed size - each only when its
                    // header field says 0xFFFFFFFF). Without it the sizes cannot be known.
                    bool got = false;
                    for (long x = nameAt + nl; x + 4 <= data; )
                    {
                        int id = ZU16(buf, x), sz = ZU16(buf, x + 2); long v = x + 4;
                        if (v + sz > data) break;
                        if (id == 1)
                        {
                            long end = v + sz;
                            if (usize == 0xFFFFFFFFL && v + 8 <= end) { usize = (long)Math.Min(ZU64(buf, v), (ulong)long.MaxValue); v += 8; }
                            if (csize == 0xFFFFFFFFL && v + 8 <= end) { csize = (long)Math.Min(ZU64(buf, v), (ulong)long.MaxValue); v += 8; }
                            got = csize != 0xFFFFFFFFL && usize != 0xFFFFFFFFL; break;
                        }
                        x = v + sz;
                    }
                    if (!got) break;
                }
                string name;
                try { name = (flags & 0x800) != 0 ? Encoding.UTF8.GetString(buf, (int)nameAt, nl) : Encoding.GetEncoding(437).GetString(buf, (int)nameAt, nl); }
                catch (Exception) { name = Encoding.ASCII.GetString(buf, (int)nameAt, nl); }
                long next = -1;
                if ((flags & 1) != 0 || (method != 0 && method != 8))
                {
                    // encrypted, or packed in a way not read here: not read; passed over when its length is known
                    if (!desc && csize <= len - data) next = data + csize;
                }
                else if (method == 0 && desc)
                {
                    // stored, with its length only after the data: read only when a data descriptor matches it exactly
                    // (sizes and CRC-32), searched within the entry size cap; no exact match ends the walk (partly checked)
                    long cap = Math.Min((long)MaxArchiveEntryBytes, bud.Bytes);
                    if (cap <= 0) break;
                    long end;
                    long n = ZipStoredDescriptor(buf, len, data, Math.Min(cap, len - data), ZipHasZip64Extra(buf, nameAt + nl, data), out end);
                    if (n < 0) break;
                    if (n > 0)
                    {
                        if (!bud.Take(n)) break;
                        var inner = new byte[n]; Buffer.BlockCopy(buf, (int)data, inner, 0, (int)n);
                        ScanInner(path + ">" + name, inner, hits, depth, bud);
                    }
                    next = end;
                }
                else if (method == 0)
                {
                    long cap = Math.Min((long)MaxArchiveEntryBytes, bud.Bytes);
                    if (cap <= 0) break;
                    long have = Math.Min(csize, len - data);
                    int n = (int)Math.Min(have, cap);
                    if (n > 0)
                    {
                        if (!bud.Take(n)) break;
                        var inner = new byte[n]; Buffer.BlockCopy(buf, (int)data, inner, 0, n);
                        ScanInner(path + ">" + name, inner, hits, depth, bud);
                    }
                    if (have == csize) next = data + csize;   // otherwise the file is cut inside this entry
                }
                else
                {
                    // deflate: unpacked up to the cap. With flag bit 3 the packed length is not in the header: the stream is
                    // read until it ends, and its data descriptor says where the next entry starts.
                    long cap = Math.Min((long)MaxArchiveEntryBytes, bud.Bytes);
                    if (cap <= 0) break;
                    long inLen = desc ? len - data : Math.Min(csize, len - data);
                    bool more = false, broken = false; byte[] inner;
                    using (var o = new MemoryStream())
                    {
                        try
                        {
                            using (var src = new MemoryStream(buf, (int)data, (int)inLen, false))
                            using (var ds = new DeflateStream(src, CompressionMode.Decompress))
                            {
                                var chunk = new byte[1 << 16]; int r;
                                while ((r = ds.Read(chunk, 0, chunk.Length)) > 0)
                                {
                                    if (o.Length + r > cap) { o.Write(chunk, 0, (int)(cap - o.Length)); more = true; break; }
                                    o.Write(chunk, 0, r);
                                }
                            }
                        }
                        catch (Exception) { broken = true; }   // damaged data: what came out before it is still checked
                        inner = o.ToArray();
                    }
                    // Damaged data ends the walk (as in tar). An entry over the cap is checked in part, like in a readable
                    // zip; the next one is still found when the header gave the packed length.
                    if (!broken)
                    {
                        if (!desc) { if (inLen == csize) next = data + csize; }
                        else if (!more) next = ZipAfterDescriptor(buf, len, data, inner);
                    }
                    if (inner.Length > 0)
                    {
                        if (!bud.Take(inner.Length)) break;
                        ScanInner(path + ">" + name, inner, hits, depth, bud);
                    }
                }
                if (next <= pos) break;   // always forward: no endless loop on a crafted header
                pos = next;
            }
        }

        void ScanGzip(string path, byte[] buf, int len, List<ScanHit> hits, int depth, Budget bud)
        {
            // The unpacked size is not known up front (the trailer lies in a bomb): read at most one entry's worth.
            using (var ms = new MemoryStream(buf, 0, len, false))
            using (var gz = new GZipStream(ms, CompressionMode.Decompress))
            using (var o = new MemoryStream())
            {
                var chunk = new byte[1 << 16]; int r; long cap = Math.Min((long)MaxArchiveEntryBytes, bud.Bytes);
                while ((r = gz.Read(chunk, 0, chunk.Length)) > 0) { o.Write(chunk, 0, r); if (o.Length >= cap) break; }
                if (o.Length == 0 || !bud.Take(o.Length)) return;
                string inner = Path.GetFileName(path); int cut = inner.LastIndexOf('.'); if (cut > 0) inner = inner.Substring(0, cut);
                ScanInner(path + ">" + inner, o.ToArray(), hits, depth, bud);
            }
        }

        void ScanTar(string path, byte[] buf, int len, List<ScanHit> hits, int depth, Budget bud)
        {
            int pos = 0;
            while (pos + 512 <= len)
            {
                if (buf[pos] == 0) break;   // end of archive
                string nm = Encoding.ASCII.GetString(buf, pos, 100).TrimEnd('\0', ' ');
                string pre = Encoding.ASCII.GetString(buf, pos + 345, 155).TrimEnd('\0', ' ');
                if (pre.Length > 0) nm = pre + "/" + nm;
                long size = 0; for (int i = pos + 124; i < pos + 136; i++) { byte c = buf[i]; if (c >= '0' && c <= '7') size = size * 8 + (c - '0'); else if (c != ' ' && c != 0) break; }
                byte type = buf[pos + 156];
                int data = pos + 512;
                if ((type == '0' || type == 0) && size > 0 && size <= MaxArchiveEntryBytes && data + size <= len)
                {
                    if (!bud.Take(size)) break;
                    var inner = new byte[size]; Buffer.BlockCopy(buf, data, inner, 0, (int)size);
                    ScanInner(path + ">" + nm, inner, hits, depth, bud);
                }
                // In long: a crafted size (e.g. octal 37777777000) cast to int was -512, so pos never moved and the scan
                // spun forever. A size past the end of the buffer ends the archive.
                long next = (long)data + (size + 511) / 512 * 512;
                if (next <= pos || next > len) break;
                pos = (int)next;
            }
        }

        // ISO 9660 disk images (.iso, .img): malware arrives in them because files inside one lose the "downloaded from the
        // internet" mark. The Joliet tree (long names) is used when the image has one.
        void ScanIso(string path, Stream s, List<ScanHit> hits, int depth, Budget bud)
        {
            const int Sec = 2048;
            long rootLba = -1, rootLen = 0; bool joliet = false;
            for (int i = 16; i < 64; i++)
            {
                s.Position = (long)i * Sec; byte[] vd = ReadAll(s, Sec); if (vd.Length != Sec) return;
                if (vd[1] != 'C' || vd[2] != 'D' || vd[3] != '0' || vd[4] != '0' || vd[5] != '1') return;
                byte t = vd[0];
                if (t == 255) break;
                bool isJ = t == 2 && vd[88] == 0x25 && vd[89] == 0x2F && (vd[90] == 0x40 || vd[90] == 0x43 || vd[90] == 0x45);
                if (t == 1 && rootLba < 0 || isJ) { rootLba = BitConverter.ToUInt32(vd, 156 + 2); rootLen = BitConverter.ToUInt32(vd, 156 + 10); joliet = isJ; }
            }
            if (rootLba <= 0) return;
            var dirs = new Queue<KeyValuePair<long, long>>(); var seen = new HashSet<long>(); var names = new Queue<string>();
            dirs.Enqueue(new KeyValuePair<long, long>(rootLba, rootLen)); names.Enqueue(""); seen.Add(rootLba);
            while (dirs.Count > 0 && seen.Count < 5000)
            {
                var d = dirs.Dequeue(); string prefix = names.Dequeue();
                if (d.Value <= 0 || d.Value > 16 * 1024 * 1024 || d.Key * Sec >= s.Length) continue;
                s.Position = d.Key * Sec; byte[] dir = ReadAll(s, d.Value);
                int p = 0;
                while (p < dir.Length)
                {
                    int rl = dir[p];
                    if (rl == 0) { p = (p / Sec + 1) * Sec; continue; }   // records never cross a sector
                    if (p + 33 > dir.Length || rl < 34 || p + rl > dir.Length) break;
                    long lba = BitConverter.ToUInt32(dir, p + 2), size = BitConverter.ToUInt32(dir, p + 10);
                    int flags = dir[p + 25], nl = dir[p + 32];
                    if (!(nl == 1 && (dir[p + 33] == 0 || dir[p + 33] == 1)) && p + 33 + nl <= dir.Length)
                    {
                        string nm = joliet ? Encoding.BigEndianUnicode.GetString(dir, p + 33, nl & ~1) : Encoding.ASCII.GetString(dir, p + 33, nl);
                        int semi = nm.IndexOf(';'); if (semi >= 0) nm = nm.Substring(0, semi);
                        string full = prefix.Length > 0 ? prefix + "/" + nm : nm;
                        if ((flags & 2) != 0) { if (seen.Add(lba)) { dirs.Enqueue(new KeyValuePair<long, long>(lba, size)); names.Enqueue(full); } }
                        else if (size > 0 && size <= MaxArchiveEntryBytes && lba * Sec + size <= s.Length)
                        {
                            if (!bud.Take(size)) return;
                            s.Position = lba * Sec; byte[] inner = ReadAll(s, size);
                            ScanInner(path + ">" + full, inner, hits, depth, bud);
                        }
                    }
                    p += rl;
                }
            }
        }

        // Folder / drive scan with live progress for YUMRAM's page: Shared is the page's synchronized hashtable
        // (Files, Current, Phase, Cancel, Found = synchronized ArrayList). Junctions and links are not followed.
        public long MaxFileBytes = 200L * 1024 * 1024;
        public System.Collections.Concurrent.ConcurrentQueue<string> BigSkipped = new System.Collections.Concurrent.ConcurrentQueue<string>();   // "bytes|path"
        int bigNamed; public int BigSkippedTotal { get { return bigNamed; } }
        public int Errors, Skipped;
        // 5.28.8: how ScanTree lists a folder (null = Directory.EnumerateFiles / EnumerateDirectories). Tests use them to
        // stand in for a listing that fails part-way.
        public Func<string, IEnumerable<string>> ListFiles, ListDirs;
        public void ScanTree(string[] targets, System.Collections.Hashtable shared, string[] excludeDirs)
        {
            var found = shared["Found"] as System.Collections.IList; int files = 0; var filesShown = new int[1]; Errors = 0; Skipped = 0; CleanSkipped = 0; ChangedDuringScan = 0; StreamsScanned = 0; LinksSkipped = 0; OnlineOnlySkipped = 0; PartlyRead = 0; Excluded = 0; BigSkipped = new System.Collections.Concurrent.ConcurrentQueue<string>(); bigNamed = 0;
            var excl = new List<string>(); foreach (string x in excludeDirs ?? new string[0]) if (!string.IsNullOrEmpty(x)) excl.Add(x.TrimEnd('\\').ToLowerInvariant());
            shared["Phase"] = "Scanning";
            var stack = new Stack<string>();
            Func<bool> cancelled = delegate () { object c = shared["Cancel"]; return c is bool && (bool)c; };
            // 5.28.4 (user: "can we make full scan fast"): files are scanned on several processors while this thread walks
            // the folders; one core is left free and the workers run below normal priority, so the PC stays usable. Big
            // files go one at a time (memory). A file already found clean, unchanged since and with the same threat
            // database, is not read again (LoadCleanCache).
            // 5.28.9 (GitHub #59): after a threat-database update, remembered files are checked only against what is new.
            PrepareCleanCache();
            var gate = new MemoryGate(ScanMemoryBudget);
            long heapAtStart = GC.GetTotalMemory(false);
            Action<string> one = delegate (string f)
            {
                shared["Current"] = f;
                try
                {
                    var fi = new FileInfo(f);
                    // 5.28.4 (#15): a link is not opened (it would read a place outside what you chose to scan); an online-only
                    // cloud file is not opened either (reading it would download it). Both are counted and named in the log.
                    if (FileVault.IsOnlineOnly(fi.Attributes)) { System.Threading.Interlocked.Increment(ref OnlineOnlySkipped); goto counted; }
                    if ((fi.Attributes & FileAttributes.ReparsePoint) != 0 && FileVault.IsLink(f)) { System.Threading.Interlocked.Increment(ref LinksSkipped); goto counted; }
                    if (fi.Length > MaxFileBytes || fi.Length == 0)
                    {
                        System.Threading.Interlocked.Increment(ref Skipped);
                        // 5.28.8 (GitHub #35): a file too big to check is named in the report (a virtual disk, a game
                        // archive), never only counted - the first 500 by name, all of them in the count.
                        if (fi.Length > MaxFileBytes && System.Threading.Interlocked.Increment(ref bigNamed) <= 500) BigSkipped.Enqueue(fi.Length + "|" + f);
                    }
                    else
                    {
                        ulong key = 0; bool useCache = clean != null && fi.Length <= MaxReadBytes, known = false; Engine via = this;
                        if (useCache)
                        {
                            key = CleanKey(f, fi.Length, fi.LastWriteTimeUtc.Ticks, fi.CreationTimeUtc.Ticks); CEntry ce;
                            lock (clean) known = clean.TryGetValue(key, out ce);
                            // Remembered: skipped, or (after a database update) checked only against the new rules (via).
                            if (known) { via = CleanVerdict(key, ce); if (via == null) { System.Threading.Interlocked.Increment(ref CleanSkipped); goto counted; } }
                        }
                        // 5.28.6 (GitHub #35): a whole-PC scan grew to 3 GB. Each file takes about 5x its size while it is
                        // checked (read buffer, text copies for the patterns), so a file starts only while the files being
                        // checked fit the memory budget together; one bigger than the budget runs on its own. Only the order
                        // changes, never what is found.
                        long cost = ScanCost(f, fi.Length);
                        if (cost > ScanMemoryBudget) System.Threading.Interlocked.Increment(ref AloneRuns);
                        long g0 = System.Diagnostics.Stopwatch.GetTimestamp();
                        gate.Enter(cost);
                        System.Threading.Interlocked.Add(ref GateWaitTicks, System.Diagnostics.Stopwatch.GetTimestamp() - g0);
                        List<ScanHit> hits;
                        try { tCut = false; tNested = false; tTop256 = null; hits = via.ScanFile(f); }
                        finally
                        {
                            gate.Exit(cost);
                            // Freed big blocks are kept as gaps by .NET: ask for them to be packed at the next collection.
                            if (cost >= CompactAfterBytes && CompactAfterBytes > 0)
                                System.Runtime.GCSettings.LargeObjectHeapCompactionMode = System.Runtime.GCLargeObjectHeapCompactionMode.CompactOnce;
                            // 5.28.7 (GitHub #35): most of a whole-PC scan's peak was memory already freed but not yet
                            // collected - big files' read buffers and text copies wait for .NET's next full collection,
                            // which comes late. On the 30 biggest program files of this PC (8 workers): 1,360 MB at the
                            // peak, 393 MB with a collection after each big file, 8% more time. A collection now runs
                            // when the files checked since the last one add up to CollectAfterBytes of scan memory AND
                            // the memory in use really grew that much since the scan started - folders of small files
                            // are tidied by .NET's own cheap collections, and a full one (1-2 s with the whole threat
                            // database loaded) made them 15-25% slower. Only memory is handed back sooner: what is read
                            // and checked is the same.
                            long since = System.Threading.Interlocked.Add(ref costSinceCollect, cost - 2L * 1024 * 1024);
                            if (ForceCompact || (CollectAfterBytes > 0 && since >= CollectAfterBytes && GC.GetTotalMemory(false) - heapAtStart >= CollectAfterBytes))
                            {
                                System.Threading.Interlocked.Exchange(ref costSinceCollect, 0);
                                System.Runtime.GCSettings.LargeObjectHeapCompactionMode = System.Runtime.GCLargeObjectHeapCompactionMode.CompactOnce;
                                GC.Collect(); System.Threading.Interlocked.Increment(ref Collections);
                            }
                        }
                        foreach (ScanHit h in hits) { if (found != null) lock (found.SyncRoot) found.Add(h); }
                        if (useCache) CleanNote(key, known, hits.Count == 0 && !tCut);
                        if (hits.Count == 0 && tCut) System.Threading.Interlocked.Increment(ref PartlyRead);
                    }
                }
                catch (Exception) { System.Threading.Interlocked.Increment(ref Errors); }
                counted:
                // The count shown only goes up: workers finish out of order, and a late write of a smaller number made the
                // total wrong (35 of 41 files under load). The exact total is written again when all workers are done.
                int done = System.Threading.Interlocked.Increment(ref files);
                lock (filesShown) { if (done > filesShown[0]) { filesShown[0] = done; shared["Files"] = done; } }
            };
            int nWork = Math.Max(1, ScanThreads > 0 ? Math.Min(ScanThreads, 64) : Math.Min(Environment.ProcessorCount - 1, 8));
            var queue = new System.Collections.Concurrent.BlockingCollection<string>(4096);
            var workers = new List<System.Threading.Thread>();
            for (int w = 0; w < nWork; w++)
            {
                var th = new System.Threading.Thread(delegate ()
                {
                    tReuse = ReuseReadBytes > 0;
                    try { foreach (string f in queue.GetConsumingEnumerable()) { if (cancelled()) continue; one(f); } }
                    finally { tReuse = false; tBuf = null; }
                }, 4 * 1024 * 1024);
                th.IsBackground = true; th.Priority = System.Threading.ThreadPriority.BelowNormal; th.Start(); workers.Add(th);
            }
            Action<string> add = delegate (string f) { while (!queue.TryAdd(f, 200)) if (cancelled()) return; };
            try
            {
            for (int i = targets.Length - 1; i >= 0; i--)
            {
                string t = targets[i];
                if (File.Exists(t))
                {
                    // 5.28.3: a file named on its own (quick scan, a download, a re-check) honours the skipped folders too.
                    string lt = t.ToLowerInvariant(); bool skip = false;
                    foreach (string x in excl) if (lt.StartsWith(x + "\\")) { skip = true; break; }
                    if (!skip) add(t); else Excluded++;
                }
                else if (Directory.Exists(t)) stack.Push(t);
            }
            while (stack.Count > 0 && !cancelled())
            {
                string d = stack.Pop();
                if (excl.Contains(d.TrimEnd('\\').ToLowerInvariant())) { Excluded++; continue; }
                // 5.28.8 (audit): files and sub-folders are listed on their own. One try used to cover both, so a folder
                // whose file list failed part-way lost every sub-folder under it, and a sub-folder list that failed
                // part-way lost the ones already found. A folder that cannot be opened at all counts once.
                bool filesListed = true;
                try { foreach (string f in (ListFiles != null ? ListFiles(d) : Directory.EnumerateFiles(d))) { if (cancelled()) break; add(f); } }
                catch (Exception) { filesListed = false; System.Threading.Interlocked.Increment(ref Errors); }
                var subs = new List<string>();
                try { foreach (string s in (ListDirs != null ? ListDirs(d) : Directory.EnumerateDirectories(d))) subs.Add(s); }
                catch (Exception) { if (filesListed) System.Threading.Interlocked.Increment(ref Errors); }
                subs.Reverse();
                foreach (string s in subs)
                {
                    // Junctions and folder links are not followed; a OneDrive (cloud) folder is a real folder and is.
                    // A sub-folder whose kind cannot be read is not opened (it may be a link) and is counted, not dropped quietly.
                    try { if ((File.GetAttributes(s) & FileAttributes.ReparsePoint) != 0 && FileVault.IsLink(s)) { System.Threading.Interlocked.Increment(ref LinksSkipped); continue; } } catch (Exception) { System.Threading.Interlocked.Increment(ref Errors); continue; }
                    stack.Push(s);
                }
            }
            }
            finally { queue.CompleteAdding(); foreach (var th in workers) th.Join(); queue.Dispose(); shared["Files"] = files; MergeDeltaCounters(); TidyMemory(); }
        }

        // ---- memory budget (5.28.6, GitHub #35)
        // About how much memory checking a file needs at its peak: the bytes read, plus up to two text copies of them for
        // the patterns (Latin-1 text: 2 bytes per byte; UTF-16 text at two alignments: 1 byte per byte), plus hashing and
        // rule bookkeeping. An archive (by name) may also unpack one entry of up to MaxArchiveEntryBytes and check it.
        public long ScanMemoryBudget = 384L * 1024 * 1024;
        public long CompactAfterBytes = 32L * 1024 * 1024;
        public bool ForceCompact;   // tests: collect after every file
        // 5.28.7 (#35): 0 = only when .NET decides. 5.28.8 tried 128 MB (peak above the start on the 30 biggest program
        // files 678 -> 408 MB), but a whole-PC run (QA run4) did 4x the full collections (731 vs 180 by the Steam folder),
        // each pausing every worker 1-2 s with the threat database loaded: 18% fewer files at the same point for about
        // 50 MB less peak. Back to 384 MB; a trigger on memory actually in use comes with the 5.28.9 speed work (#59).
        public long CollectAfterBytes = 384L * 1024 * 1024;
        long costSinceCollect; public int Collections;
        static readonly HashSet<string> archiveExt = new HashSet<string>(StringComparer.OrdinalIgnoreCase) {
            ".zip", ".jar", ".war", ".ear", ".apk", ".aab", ".xpi", ".crx", ".vsix", ".nupkg", ".whl", ".egg", ".epub",
            ".docx", ".docm", ".xlsx", ".xlsm", ".pptx", ".pptm", ".odt", ".ods", ".odp", ".appx", ".msix", ".appxbundle",
            ".msixbundle", ".gz", ".tgz", ".tar", ".iso", ".img", ".kmz", ".mcpack", ".mcworld", ".pak", ".3mf", ".xps" };
        internal long ScanCost(string path, long length)
        {
            long read = Math.Min(length, (long)MaxReadBytes);
            long cost = read * 5 + 2L * 1024 * 1024;
            string ext = null; try { ext = Path.GetExtension(path); } catch (Exception) { }
            if (ext != null && archiveExt.Contains(ext))
            {
                // 5.28.8 (#59): entries are unpacked one at a time, so what an archive adds is its biggest entry (plus a
                // nested archive's own unpacking), not 8x the file. A zip's table of contents says how big each entry is;
                // the old guess kept 8 workers waiting on folders of mod jars (331 of 664 worker-seconds on one mod pack).
                // Without a readable table of contents the old guess stays. Only the order changes, never what is found.
                long nested = 0; long biggest = length <= MaxReadBytes ? ZipLargestEntry(path, length, out nested) : -1;
                if (biggest >= 0) cost += Math.Min((long)MaxArchiveEntryBytes, biggest) * 5 + (nested > 0 ? Math.Min((long)MaxArchiveEntryBytes, nested * 8) * 5 : 0);
                else cost += Math.Min((long)MaxArchiveEntryBytes, Math.Max(read, 1L) * 8) * 5;
            }
            return cost;
        }

        // The biggest unpacked entry in a zip's central directory (and the biggest entry that is itself an archive), or
        // -1 when it cannot be told (not a zip, zip64, damaged, a table over 8 MB).
        public static long ZipLargestEntry(string path, long length, out long nested)
        {
            nested = 0;
            try
            {
                if (length < 22) return -1;
                using (var fs = FileVault.OpenForScan(path))
                {
                    int tail = (int)Math.Min(length, 22L + 65535);
                    var t = new byte[tail]; fs.Seek(length - tail, SeekOrigin.Begin); if (ReadFull(fs, t) != tail) return -1;
                    int eocd = -1; for (int i = tail - 22; i >= 0; i--) if (t[i] == 0x50 && t[i + 1] == 0x4B && t[i + 2] == 5 && t[i + 3] == 6) { eocd = i; break; }
                    if (eocd < 0) return -1;
                    long cdSize = BitConverter.ToUInt32(t, eocd + 12), cdOff = BitConverter.ToUInt32(t, eocd + 16);
                    if (cdSize == 0xFFFFFFFFL || cdOff == 0xFFFFFFFFL || cdSize > 8L * 1024 * 1024 || cdOff + cdSize > length) return -1;
                    var cd = new byte[cdSize]; fs.Seek(cdOff, SeekOrigin.Begin); if (ReadFull(fs, cd) != cd.Length) return -1;
                    long max = 0; int p = 0, n = 0;
                    while (p + 46 <= cd.Length && cd[p] == 0x50 && cd[p + 1] == 0x4B && cd[p + 2] == 1 && cd[p + 3] == 2)
                    {
                        long usize = BitConverter.ToUInt32(cd, p + 24); int nl = BitConverter.ToUInt16(cd, p + 28), el = BitConverter.ToUInt16(cd, p + 30), cl = BitConverter.ToUInt16(cd, p + 32);
                        if (usize == 0xFFFFFFFFL || p + 46 + nl > cd.Length) return -1;
                        if (usize > max) max = usize;
                        int dot = -1; for (int i = p + 46 + nl - 1; i >= p + 46; i--) { if (cd[i] == '.') { dot = i; break; } if (cd[i] == '/' || cd[i] == '\\') break; }
                        if (dot >= 0 && usize > nested && archiveExt.Contains(Encoding.ASCII.GetString(cd, dot, p + 46 + nl - dot))) nested = usize;
                        p += 46 + nl + el + cl; n++;
                    }
                    return n > 0 ? max : -1;
                }
            }
            catch (Exception) { nested = 0; return -1; }
        }
        static int ReadFull(Stream s, byte[] b) { int off = 0, r; while (off < b.Length && (r = s.Read(b, off, b.Length - off)) > 0) off += r; return off; }
        internal sealed class MemoryGate
        {
            readonly long budget; long inUse; int running; readonly object sync = new object();
            public MemoryGate(long budget) { this.budget = Math.Max(1, budget); }
            public void Enter(long cost)
            {
                lock (sync)
                {
                    // Waits while others run and this file would not fit with them; alone, any file may run.
                    while (running > 0 && inUse + cost > budget) System.Threading.Monitor.Wait(sync);
                    inUse += cost; running++;
                }
            }
            public void Exit(long cost) { lock (sync) { inUse -= cost; running--; System.Threading.Monitor.PulseAll(sync); } }
            public long InUse { get { lock (sync) return inUse; } }
        }

        // 5.28.4 (GitHub #11): a big file needs several times its size while it is checked (a 40 MB program: 170 MB at
        // the peak), and .NET keeps the freed large blocks as gaps instead of handing them back - YUMRAM stayed at 1.2 GB
        // after a scan of 4,000 files. At the end of every scan the large blocks are compacted and the memory goes back to
        // Windows (1.2 GB -> 0.46 GB in that test). Doing it during the scan made the peak higher, not lower.
        static void TidyMemory()
        {
            try { System.Runtime.GCSettings.LargeObjectHeapCompactionMode = System.Runtime.GCLargeObjectHeapCompactionMode.CompactOnce; GC.Collect(); GC.WaitForPendingFinalizers(); GC.Collect(); } catch (Exception) { }
        }

        // ---- clean-file memory (5.28.4; 5.28.9: kept across threat-database updates, GitHub #59)
        // Per file a 64-bit fingerprint of path, size, change and creation time: any change to a file gives it a new
        // fingerprint, so it is read again. Until 5.28.8 the stamp held the rule and hash counts, so every daily database
        // update made the next full scan read every file again. Now each rule has a fingerprint (its own text, the
        // fingerprints of the rules it names, and whether it is switched off) and each remembered file notes the set of
        // rules it was found clean with (a "generation", at most MaxGens kept) plus the first 8 bytes of its SHA-256 (and 4
        // of its SHA-1 / MD5 when the database has those). After an update a remembered file is
        //   - skipped when every rule that can report is one it was checked with and no database hash starts like its own;
        //   - read again and checked with ONLY the new or changed rules and every hash - a small engine of just those rules
        //     and the rules they name (Subset). It finds what a full scan finds: every other rule is unchanged and found
        //     nothing in this unchanged file before, with this same engine;
        //   - checked in full when a hash starts like its own, a global rule changed, or more than DeltaMaxShare of the
        //     rules are new (a small engine then saves little).
        // Archives, disk images and files with hidden data streams hold more than their own hash, so a hash update reads
        // them again (hashes only). The stamp is the engine (CodeStamp, a hash of ScanEngine.cs) and its settings, not the
        // YUMRAM version: an update that does not touch the engine keeps the memory. Proven equal to a fresh full scan by
        // Tests\ScanCacheDeltaTest.ps1; Tools\Compare-ScanCacheDelta.ps1 checks it on real files.
        public int ScanThreads;          // 0 = processors - 1 (at most 8)
        public int CleanSkipped;
        // This scan's remembered files read again for the new rules only (DeltaChecked), for new hashes only (archives
        // and the like, HashOnlyChecked), or in full (FullRechecked; PrefixRechecks of them: a new hash starts like theirs).
        public int DeltaChecked, HashOnlyChecked, FullRechecked, PrefixRechecks;
        public double DeltaMaxShare = 0.25;
        public static string CodeStamp;   // YUMRAM sets it when it compiles this file: a hash of the file's text
        internal struct CEntry { public ulong P256; public uint P1, P5; public byte Gen, Flags; }
        const byte FNested = 1, FHas1 = 2, FHas5 = 4, FHas256 = 8;
        const int MaxGens = 8;
        internal sealed class CGen
        {
            public HashSet<ulong> Prints = new HashSet<ulong>(), Globals = new HashSet<ulong>(); public ulong HashDigest;
            public bool Full, HashChanged; public Engine Sub, HashOnly; public int NewRules;
        }
        Dictionary<ulong, CEntry> clean; List<CGen> gens; int curGen = -1; string cleanStamp, cleanBase, cleanSettings; bool cleanDirty;
        int stateVer, preparedVer = -1;
        HashSet<ulong> pre256 = new HashSet<ulong>(); HashSet<uint> pre1 = new HashSet<uint>(), pre5 = new HashSet<uint>();
        Dictionary<Rule, ulong> ruleContent = new Dictionary<Rule, ulong>(); Dictionary<Rule, Rule[]> ruleRefs = new Dictionary<Rule, Rule[]>();
        [ThreadStatic] static bool tNested; [ThreadStatic] static string tLastH1, tLastH5, tTop256, tTop1, tTop5;
        public int CleanCount { get { return clean == null ? 0 : clean.Count; } }
        public int CleanGenerations { get { return gens == null ? 0 : gens.Count; } }
        // The most new rules any remembered file is checked with again (0 = none).
        public int DeltaRuleCount { get { int n = 0; if (gens != null) foreach (CGen g in gens) if (g.Sub != null && g.NewRules > n) n = g.NewRules; return n; } }
        static ulong CleanKey(string path, long len, long mtime, long ctime)
        {
            ulong h = 14695981039346656037UL;
            foreach (char ch in path.ToLowerInvariant()) { h ^= ch; h *= 1099511628211UL; }
            foreach (long v in new[] { len, mtime, ctime }) for (int i = 0; i < 8; i++) { h ^= (byte)(v >> (8 * i)); h *= 1099511628211UL; }
            return h;
        }
        const ulong FnvOff = 14695981039346656037UL, FnvPrime = 1099511628211UL;
        static ulong Fnv(ulong h, char ch) { h ^= ch; return h * FnvPrime; }
        static ulong Fnv(ulong h, string s) { foreach (char ch in s) { h ^= ch; h *= FnvPrime; } return h; }
        static ulong Fnv(ulong h, ulong v) { for (int i = 0; i < 8; i++) { h ^= (byte)(v >> (8 * i)); h *= FnvPrime; } return h; }
        static bool IdStart(char c) { return char.IsLetter(c) || c == '_'; }
        static bool IdChar(char c) { return char.IsLetterOrDigit(c) || c == '_'; }

        // A rule's content fingerprint: its file name, its text with white space runs made one space, and the content
        // fingerprints of the rules it names. A rule can only name rules above it in the same file (that is how the
        // parser resolves names), so every word of its text that is such a rule's name (or a "Name*" set) counts as one -
        // a word that only looks like one makes the fingerprint stricter, never looser.
        void NoteRulePrints(List<Rule> got, Dictionary<Rule, string> texts, string file)
        {
            var seen = new Dictionary<string, Rule>(StringComparer.Ordinal);
            foreach (Rule r in got)
            {
                string t; if (texts == null || !texts.TryGetValue(r, out t) || t == null) t = r.Name ?? "";
                ulong h = Fnv(Fnv(FnvOff, file), '\0');
                var refs = new List<Rule>(); bool space = false;
                for (int i = 0; i < t.Length; i++)
                {
                    char c = t[i];
                    if (char.IsWhiteSpace(c)) { space = true; continue; }
                    if (space) { h = Fnv(h, ' '); space = false; }
                    if (IdStart(c) && (i == 0 || (!IdChar(t[i - 1]) && "$#@!.".IndexOf(t[i - 1]) < 0)))
                    {
                        int j = i; while (j < t.Length && IdChar(t[j])) j++;
                        string id = t.Substring(i, j - i); Rule x;
                        if (j < t.Length && t[j] == '*') { foreach (var kv in seen) if (kv.Key.StartsWith(id, StringComparison.Ordinal) && !refs.Contains(kv.Value)) refs.Add(kv.Value); }
                        else if (seen.TryGetValue(id, out x) && !refs.Contains(x)) refs.Add(x);
                        h = Fnv(h, id); i = j - 1; continue;
                    }
                    h = Fnv(h, c);
                }
                foreach (Rule x in refs) { ulong xc; ruleContent.TryGetValue(x, out xc); h = Fnv(Fnv(h, '\u0001'), xc); }
                ruleContent[r] = h; ruleRefs[r] = refs.ToArray();
                if (r.Name != null && !seen.ContainsKey(r.Name)) seen[r.Name] = r;
            }
        }
        // Content plus switched on / off: a rule switched back on is new to every remembered file.
        ulong RulePrint(Rule r)
        {
            ulong c; if (!ruleContent.TryGetValue(r, out c)) c = Fnv(FnvOff, "?" + r.Name);
            return Fnv(c, disabled.Contains(r.Name) ? 1UL : 2UL);
        }
        string SettingsStamp()
        {
            return string.Join(",", new string[] { UseHeuristics ? "h1" : "h0", ScanStreams ? "s1" : "s0", MaxReadBytes.ToString(), MaxArchiveEntryBytes.ToString(),
                MaxArchiveEntries.ToString(), MaxContainerDepth.ToString(), MaxContainerBytes.ToString() });
        }
        // Without CodeStamp: this compiled engine's own id (YUMRAM's type cache keeps one build per source text).
        static string EngineCodeId()
        {
            if (!string.IsNullOrEmpty(CodeStamp)) return CodeStamp;
            try { return "mvid:" + typeof(Engine).Assembly.ManifestModule.ModuleVersionId.ToString("N"); } catch (Exception) { return "unknown"; }
        }

        // stamp: the caller's own part (YUMRAM passes a fixed word; tests pass their own to start over). YCC1 files (5.28.4
        // to 5.28.8) have no rule fingerprints: they start empty and the next scan writes the new layout.
        public void LoadCleanCache(string file, string stamp)
        {
            clean = new Dictionary<ulong, CEntry>(); gens = new List<CGen>(); curGen = -1; preparedVer = -1; cleanDirty = false;
            cleanBase = (stamp ?? "") + "|" + EngineCodeId(); cleanSettings = SettingsStamp(); cleanStamp = cleanBase + "|" + cleanSettings;
            try
            {
                if (!File.Exists(file)) return;
                using (var r = new BinaryReader(File.OpenRead(file)))
                {
                    if (new string(r.ReadChars(4)) != "YCC2" || r.ReadString() != cleanStamp) { cleanDirty = true; return; }
                    int ng = r.ReadInt32(); if (ng < 0 || ng > MaxGens) throw new InvalidDataException();
                    for (int g = 0; g < ng; g++)
                    {
                        var cg = new CGen(); cg.HashDigest = r.ReadUInt64();
                        int np = r.ReadInt32(); if (np < 0 || np > 4000000) throw new InvalidDataException();
                        for (int i = 0; i < np; i++) cg.Prints.Add(r.ReadUInt64());
                        int nG = r.ReadInt32(); if (nG < 0 || nG > np) throw new InvalidDataException();
                        for (int i = 0; i < nG; i++) cg.Globals.Add(r.ReadUInt64());
                        gens.Add(cg);
                    }
                    int n = r.ReadInt32(); if (n < 0 || n > 20000000) throw new InvalidDataException();
                    for (int i = 0; i < n; i++)
                    {
                        var e = new CEntry(); ulong key = r.ReadUInt64(); e.Gen = r.ReadByte(); e.Flags = r.ReadByte();
                        if ((e.Flags & FHas256) != 0) e.P256 = r.ReadUInt64();
                        if ((e.Flags & FHas1) != 0) e.P1 = r.ReadUInt32();
                        if ((e.Flags & FHas5) != 0) e.P5 = r.ReadUInt32();
                        if (e.Gen < gens.Count) clean[key] = e;
                    }
                }
            }
            catch (Exception) { clean.Clear(); gens.Clear(); cleanDirty = true; }
        }
        public void SaveCleanCache(string file)
        {
            if (clean == null || !cleanDirty) return;
            string tmp = file + ".tmp";
            lock (clean)
            {
                // Only generations a remembered file still uses are written (numbered again).
                var used = new int[gens.Count]; foreach (CEntry e in clean.Values) if (e.Gen < used.Length) used[e.Gen]++;
                var map = new int[gens.Count]; var keep = new List<CGen>();
                for (int g = 0; g < gens.Count; g++) { map[g] = -1; if (used[g] > 0) { map[g] = keep.Count; keep.Add(gens[g]); } }
                int n = 0; foreach (CEntry e in clean.Values) if (e.Gen < map.Length && map[e.Gen] >= 0) n++;
                using (var w = new BinaryWriter(File.Create(tmp)))
                {
                    w.Write("YCC2".ToCharArray()); w.Write(cleanStamp); w.Write(keep.Count);
                    foreach (CGen g in keep)
                    {
                        w.Write(g.HashDigest); w.Write(g.Prints.Count); foreach (ulong p in g.Prints) w.Write(p);
                        w.Write(g.Globals.Count); foreach (ulong p in g.Globals) w.Write(p);
                    }
                    w.Write(n);
                    foreach (var kv in clean)
                    {
                        CEntry e = kv.Value; if (e.Gen >= map.Length || map[e.Gen] < 0) continue;
                        w.Write(kv.Key); w.Write((byte)map[e.Gen]); w.Write(e.Flags);
                        if ((e.Flags & FHas256) != 0) w.Write(e.P256);
                        if ((e.Flags & FHas1) != 0) w.Write(e.P1);
                        if ((e.Flags & FHas5) != 0) w.Write(e.P5);
                    }
                }
            }
            if (File.Exists(file)) File.Delete(file);
            File.Move(tmp, file); cleanDirty = false;
        }
        public void ForgetCleanCache() { clean = null; gens = null; curGen = -1; }

        // At the start of each folder scan: today's rule and hash fingerprints become the current generation, and for
        // every older generation it is worked out what its files still need (nothing, the new rules, the hashes, all).
        void PrepareCleanCache()
        {
            DeltaChecked = 0; HashOnlyChecked = 0; FullRechecked = 0; PrefixRechecks = 0;
            if (clean == null) return;
            lock (clean)
            {
                string st = SettingsStamp();
                if (st != cleanSettings) { clean.Clear(); gens.Clear(); curGen = -1; cleanSettings = st; cleanStamp = cleanBase + "|" + st; cleanDirty = true; }
                if (preparedVer == stateVer && curGen >= 0) return;
                preparedVer = stateVer;
                var prints = new HashSet<ulong>(); var globals = new HashSet<ulong>(); var printOf = new Dictionary<Rule, ulong>(); int live = 0;
                foreach (Rule r in rules)
                {
                    ulong p = RulePrint(r); printOf[r] = p; prints.Add(p); if (r.Global) globals.Add(p);
                    if (!r.Private && !disabled.Contains(r.Name)) live++;
                }
                // The hash list as one order-free number, and the first bytes of each hash for the per-file check.
                var p256 = new HashSet<ulong>(); var p1 = new HashSet<uint>(); var p5 = new HashSet<uint>(); ulong sum = 0, mix = 0;
                foreach (HKey k in hashes.Keys)
                {
                    ulong m = Fnv(Fnv(Fnv(Fnv(Fnv(FnvOff, k.A), k.B), k.C), k.D), (ulong)k.L);
                    sum += m; mix ^= m * 0x9E3779B97F4A7C15UL;
                    if (k.L == 64) p256.Add(k.A); else if (k.L == 40) p1.Add((uint)(k.A >> 32)); else p5.Add((uint)(k.A >> 32));
                }
                pre256 = p256; pre1 = p1; pre5 = p5;
                ulong hd = Fnv(Fnv(Fnv(FnvOff, sum), mix), (ulong)hashes.Count);
                curGen = -1;
                for (int g = 0; g < gens.Count; g++) if (gens[g].HashDigest == hd && gens[g].Prints.SetEquals(prints) && gens[g].Globals.SetEquals(globals)) { curGen = g; break; }
                if (curGen < 0)
                {
                    if (gens.Count >= MaxGens) DropOldestGen();
                    var ng = new CGen(); ng.Prints = prints; ng.Globals = globals; ng.HashDigest = hd; gens.Add(ng); curGen = gens.Count - 1; cleanDirty = true;
                }
                for (int g = 0; g < gens.Count; g++)
                {
                    CGen cg = gens[g]; cg.Sub = null; cg.HashOnly = null; cg.NewRules = 0; cg.Full = false; cg.HashChanged = cg.HashDigest != hd;
                    if (g == curGen) continue;
                    cg.Full = !cg.Globals.SetEquals(globals);   // a global rule limits every rule: all files again
                    if (cg.Full) continue;
                    // Rules that can report and that these files were not checked with: new, changed, naming a changed
                    // rule, or switched back on. Removed rules need nothing; private ones count through the rules naming them.
                    var fresh = new List<Rule>();
                    foreach (Rule r in rules) if (!r.Private && !disabled.Contains(r.Name) && !cg.Prints.Contains(printOf[r])) fresh.Add(r);
                    cg.NewRules = fresh.Count;
                    if (fresh.Count > 0 && fresh.Count > DeltaMaxShare * live) { cg.Full = true; continue; }
                    if (fresh.Count > 0) cg.Sub = Subset(fresh);
                    if (cg.HashChanged) cg.HashOnly = cg.Sub ?? Subset(new List<Rule>());
                }
            }
        }
        void DropOldestGen()
        {
            foreach (ulong k in new List<ulong>(clean.Keys)) { CEntry e = clean[k]; if (e.Gen == 0) clean.Remove(k); else { e.Gen--; clean[k] = e; } }
            gens.RemoveAt(0); cleanDirty = true;
        }

        // An engine with only these rules (and the rules they name), sharing this engine's hashes, switched-off list and
        // limits. Heuristics are off: they look at the file, not at rules, and found nothing in it with this same engine.
        Engine(int bare) { }
        Engine Subset(List<Rule> report)
        {
            var s = new Engine(0);
            s.hashes = hashes; s.hashNames = hashNames; s.hashNameIndex = hashNameIndex; s.c256 = c256; s.c1 = c1; s.c5 = c5; s.disabled = disabled;
            s.MaxReadBytes = MaxReadBytes; s.MaxArchiveEntryBytes = MaxArchiveEntryBytes; s.MaxArchiveEntries = MaxArchiveEntries;
            s.MaxContainerDepth = MaxContainerDepth; s.MaxContainerBytes = MaxContainerBytes; s.ScanStreams = ScanStreams; s.RunEdge = RunEdge;
            s.RegexBudgetMs = RegexBudgetMs; s.UseShortLiterals = UseShortLiterals; s.ReuseReadBytes = ReuseReadBytes; s.Cost = Cost;
            s.UseHeuristics = false;
            var need = new HashSet<Rule>(); var todo = new Stack<Rule>(report);
            while (todo.Count > 0) { Rule r = todo.Pop(); if (!need.Add(r)) continue; Rule[] rf; if (ruleRefs.TryGetValue(r, out rf)) foreach (Rule x in rf) todo.Push(x); }
            var loaded = new List<Rule>();
            foreach (Rule r in need)
            {
                if (r.Index < rules.Count && ReferenceEquals(rules[r.Index], r)) loaded.Add(r);
                else try { s.Index(r); } catch (Unsupported) { }   // a rule that did not load: the same part of its strings as in the full engine
            }
            loaded.Sort(delegate (Rule a, Rule b) { return a.Index.CompareTo(b.Index); });
            foreach (Rule r in loaded) { s.Index(r); s.rules.Add(r); }
            return s;
        }

        // What a remembered file needs now: null = nothing (skipped), this = a full check, else the engine to read it with.
        Engine CleanVerdict(ulong key, CEntry e)
        {
            if (e.Gen == curGen) return null;
            if (e.Gen >= gens.Count) { System.Threading.Interlocked.Increment(ref FullRechecked); return this; }
            CGen g = gens[e.Gen];
            if (g.Full) { System.Threading.Interlocked.Increment(ref FullRechecked); return this; }
            if (g.HashChanged && PrefixHit(e)) { System.Threading.Interlocked.Increment(ref PrefixRechecks); System.Threading.Interlocked.Increment(ref FullRechecked); return this; }
            if (g.Sub != null) { System.Threading.Interlocked.Increment(ref DeltaChecked); return g.Sub; }
            if (g.HashChanged && ((e.Flags & FNested) != 0 || MissingPrefix(e))) { System.Threading.Interlocked.Increment(ref HashOnlyChecked); return g.HashOnly; }
            // Nothing new can apply to this file: it now counts as checked with today's database.
            e.Gen = (byte)curGen; lock (clean) { clean[key] = e; cleanDirty = true; }
            return null;
        }
        bool PrefixHit(CEntry e)
        {
            return ((e.Flags & FHas256) != 0 && pre256.Contains(e.P256)) || ((e.Flags & FHas1) != 0 && pre1.Contains(e.P1)) || ((e.Flags & FHas5) != 0 && pre5.Contains(e.P5));
        }
        bool MissingPrefix(CEntry e)
        {
            return (pre256.Count > 0 && (e.Flags & FHas256) == 0) || (pre1.Count > 0 && (e.Flags & FHas1) == 0) || (pre5.Count > 0 && (e.Flags & FHas5) == 0);
        }
        // After a file was checked: remembered as clean with today's generation, or forgotten (a find, or not read in full).
        void CleanNote(ulong key, bool known, bool ok)
        {
            if (!ok || curGen < 0) { if (known) lock (clean) { if (clean.Remove(key)) cleanDirty = true; } return; }
            var e = new CEntry(); e.Gen = (byte)curGen; if (tNested) e.Flags |= FNested; HKey k;
            if (tTop256 != null && HKey.TryParse(tTop256, out k)) { e.P256 = k.A; e.Flags |= FHas256; }
            if (tTop1 != null && HKey.TryParse(tTop1, out k)) { e.P1 = (uint)(k.A >> 32); e.Flags |= FHas1; }
            if (tTop5 != null && HKey.TryParse(tTop5, out k)) { e.P5 = (uint)(k.A >> 32); e.Flags |= FHas5; }
            lock (clean) { clean[key] = e; cleanDirty = true; }
        }
        // The small engines count their own reads and pattern time; a scan reports them together.
        void MergeDeltaCounters()
        {
            if (gens == null) return;
            var seen = new HashSet<Engine>();
            foreach (CGen g in gens)
                foreach (Engine s in new Engine[] { g.Sub, g.HashOnly })
                {
                    if (s == null || !seen.Add(s)) continue;
                    ChangedDuringScan += s.ChangedDuringScan; StreamsScanned += s.StreamsScanned; RegexBudgetHits += s.RegexBudgetHits;
                    BytesRead += s.BytesRead; ReadTicks += s.ReadTicks; ArchiveTicks += s.ArchiveTicks;
                    for (int i = 0; i < PhaseTicks.Length && i < s.PhaseTicks.Length; i++) { PhaseTicks[i] += s.PhaseTicks[i]; s.PhaseTicks[i] = 0; }
                    s.ChangedDuringScan = 0; s.StreamsScanned = 0; s.RegexBudgetHits = 0; s.BytesRead = 0; s.ReadTicks = 0; s.ArchiveTicks = 0;
                }
        }

        // Many files on every processor (the daily build's clean-corpus check). The engine is read-only while scanning.
        public List<ScanHit> ScanFilesParallel(string[] files)
        {
            var all = new List<ScanHit>();
            System.Threading.Tasks.Parallel.ForEach(files, new System.Threading.Tasks.ParallelOptions { MaxDegreeOfParallelism = Environment.ProcessorCount }, f =>
            {
                try { var h = ScanFile(f); if (h.Count > 0) lock (all) all.AddRange(h); } catch (Exception) { }
            });
            return all;
        }

        public List<ScanHit> ScanBytes(string name, byte[] buf) { var hits = new List<ScanHit>(); ScanBuffer(name, buf, buf.Length, buf.Length, hits); return hits; }

        public string Sha256Of(byte[] b) { using (var s = new SHA256CryptoServiceProvider()) return Hex(s.ComputeHash(b)); }

        // ---- memory of running programs (5.27.9)
        // Malware that never touches the disk, or unpacks itself only once it runs, is visible in the program's memory.
        // Only code nobody loaded from a file is read: private, executable memory (where injected and unpacked code
        // lives). The rules run on it; the heuristics do not (they judge files). Read-only.
        // 5.29.3 (Q-121, D-042): only programs of the account YUMRAM runs in. Windows' sign-in program (lsass), everything
        // Windows marks as protected and programs of other accounts are never opened for reading; when Windows gives no
        // answer about a program, it is left out too. The look before that asks for QUERY_LIMITED (0x1000) only.
        public int MaxMemoryRegionBytes = 16 * 1024 * 1024;
        public long MaxMemoryPerProcess = 64L * 1024 * 1024;
        // The rule itself, without a program, so a test can go through every case. protection = Windows' own number for it.
        public static bool MemoryAllowed(string file, long protection, string owner, string self)
        {
            if (string.IsNullOrEmpty(file) || string.IsNullOrEmpty(owner) || string.IsNullOrEmpty(self)) return false;
            string n; try { n = Path.GetFileNameWithoutExtension(file).Trim(); } catch (ArgumentException) { return false; }
            if (n.Length == 0 || n.StartsWith("lsass", StringComparison.OrdinalIgnoreCase) || n.StartsWith("lsaiso", StringComparison.OrdinalIgnoreCase)) return false;
            if (protection != MemNative.NotProtected) return false;
            if (self == "S-1-5-18" || self == "S-1-5-19" || self == "S-1-5-20") return false;   // as Windows itself, "the same account" would be Windows' own programs
            return string.Equals(owner, self, StringComparison.Ordinal);
        }
        // Is this running program one whose memory a scan may read? Asks with the small right only.
        public static bool MemoryAllowed(int pid)
        {
            IntPtr q = MemNative.OpenProcess(0x1000, false, pid); if (q == IntPtr.Zero) return false;
            try { return MemoryAllowed(q); } finally { MemNative.CloseHandle(q); }
        }
        static bool MemoryAllowed(IntPtr q)
        {
            try { return MemoryAllowed(MemNative.ImagePath(q), MemNative.Protection(q), MemNative.Owner(q), MemNative.Self()); } catch (Exception) { return false; }
        }
        public List<ScanHit> ScanProcessMemory(int pid, string label)
        {
            var hits = new List<ScanHit>();
            // This handle stays open until the end: as long as it does, Windows can't give the number to another program.
            IntPtr q = MemNative.OpenProcess(0x1000, false, pid);
            if (q == IntPtr.Zero) { MemoryLeftAlone++; return hits; }
            IntPtr h = IntPtr.Zero;
            try
            {
                if (MemoryAllowed(q)) h = MemNative.OpenProcess(0x0400 | 0x0010, false, pid);   // query + read: the only place that asks for it
                if (h == IntPtr.Zero) { MemoryLeftAlone++; return hits; }
                MemoryProcesses++;
                // Regions are joined into one block per program (a browser has thousands of small code regions, and each
                // separate pass costs a walk over every rule - 57 s for a PC); a region that starts with a program header
                // (an injected program) is also checked on its own, so rules about "the file starts with MZ" still work.
                long addr = 0, total = 0; MemNative.MBI m; var sz = (IntPtr)System.Runtime.InteropServices.Marshal.SizeOf(typeof(MemNative.MBI));
                var seen = new HashSet<string>(StringComparer.Ordinal);
                var joined = new MemoryStream(); var gap = new byte[64];
                Action<List<ScanHit>, string> take = delegate (List<ScanHit> rh, string where) { foreach (ScanHit x in rh) if (seen.Add(x.Threat)) { x.Layer = "memory"; x.Detail = "in the memory of process " + pid + where; hits.Add(x); } };
                while (MemNative.VirtualQueryEx(h, (IntPtr)addr, out m, sz) != IntPtr.Zero)
                {
                    long b = m.BaseAddress.ToInt64(), rs = m.RegionSize.ToInt64();
                    if (rs <= 0) break;
                    bool exec = (m.Protect & 0xF0) != 0 && (m.Protect & 0x100) == 0 && (m.Protect & 0x01) == 0;   // execute*, not guard / no-access
                    if (m.State == 0x1000 && m.Type == 0x20000 && exec && rs <= MaxMemoryRegionBytes)
                    {
                        if (total + rs > MaxMemoryPerProcess) break;
                        var buf = new byte[rs]; IntPtr read;
                        if (MemNative.ReadProcessMemory(h, m.BaseAddress, buf, (IntPtr)rs, out read) && read.ToInt64() > 0)
                        {
                            int n = (int)read.ToInt64(); total += n; System.Threading.Interlocked.Add(ref MemoryBytes, n);
                            if (n > 64 && buf[0] == 'M' && buf[1] == 'Z')
                            {
                                var rh = new List<ScanHit>(); ScanBuffer(label, buf, n, n, rh, false, false);
                                take(rh, string.Format(" (a program placed at 0x{0:x})", b));
                            }
                            joined.Write(buf, 0, n); joined.Write(gap, 0, gap.Length);
                        }
                    }
                    long next = b + rs; if (next <= addr) break; addr = next;
                }
                if (joined.Length > 0)
                {
                    // Regexes with no literal anchor are left out: on tens of MB of code they only run into their time
                    // limit. Every other rule runs.
                    var rh = new List<ScanHit>(); ScanBuffer(label, joined.GetBuffer(), (int)joined.Length, joined.Length, rh, false, false);
                    take(rh, "");
                }
            }
            catch (Exception) { }
            finally { if (h != IntPtr.Zero) MemNative.CloseHandle(h); MemNative.CloseHandle(q); }
            return hits;
        }

        // Every program of this account running now (but YUMRAM itself). Shared: Phase / Current / Cancel as in ScanTree; returns the finds.
        public List<ScanHit> ScanMemory(System.Collections.Hashtable shared)
        {
            var all = new List<ScanHit>(); int self = System.Diagnostics.Process.GetCurrentProcess().Id;
            foreach (var p in System.Diagnostics.Process.GetProcesses())
            {
                try
                {
                    if (shared != null) { object c = shared["Cancel"]; if (c is bool && (bool)c) break; }
                    if (p.Id <= 4 || p.Id == self) continue;
                    string exe = MemNative.ImagePath(p.Id); if (exe.Length == 0) exe = p.ProcessName + ".exe";
                    if (shared != null) shared["Current"] = exe;
                    all.AddRange(ScanProcessMemory(p.Id, exe + ">memory (PID " + p.Id + ")"));
                }
                catch (Exception) { }
                finally { p.Dispose(); }
            }
            return all;
        }
        public int MemoryProcesses, MemoryLeftAlone; public long MemoryBytes;

        static string Hex(byte[] b) { var sb = new StringBuilder(b.Length * 2); foreach (byte x in b) sb.Append(x.ToString("x2")); return sb.ToString(); }

        void ScanBuffer(string name, byte[] buf, int len, long fileSize, List<ScanHit> hits, bool heur = true, bool rxAll = true)
        {
            long t0 = System.Diagnostics.Stopwatch.GetTimestamp();
            var found = new Dictionary<StrDef, List<int>>();
            var rxCandidates = new Dictionary<StrDef, List<int>>();   // regex strings whose literal piece was seen, and where
            AnchorPass(buf, len, found, rxCandidates);
            long t1 = System.Diagnostics.Stopwatch.GetTimestamp(); System.Threading.Interlocked.Add(ref PhaseTicks[0], t1 - t0);
            ScanShortAll(buf, len, found);
            long t2 = System.Diagnostics.Stopwatch.GetTimestamp(); System.Threading.Interlocked.Add(ref PhaseTicks[1], t2 - t1);
            // The file as text is decoded once per file (not once per regex), and regexes without a literal anchor share a
            // time budget per file - thousands of them must not make one file take seconds.
            var rt = new RxText(buf, len);
            foreach (var kv in rxCandidates)
            {
                long c0 = Cost != null ? System.Diagnostics.Stopwatch.GetTimestamp() : 0;
                RunRegexNear(kv.Key, kv.Value, buf, len, found, rt);
                if (Cost != null) AddCost("near " + kv.Key.Rx + " spots=" + (kv.Value.Count > 50 ? "many" : "few"), c0);
            }
            long t3 = System.Diagnostics.Stopwatch.GetTimestamp(); System.Threading.Interlocked.Add(ref PhaseTicks[2], t3 - t2);
            List<StrDef> live = rxAll && len <= 4 * 1024 * 1024 ? LiveAlways() : null;
            if (live != null && live.Count > 0)
            {
                // 5.28.4 (GitHub #11): the budget counts this thread's own processor time, so a busy PC (8 workers) does not
                // run out of it sooner and report more files as partly checked; 10x the budget in real time is the backstop.
                var sw = System.Diagnostics.Stopwatch.StartNew(); long cpu0 = ThreadCpuMs();
                // Start at a different rule for each file, so when the budget runs out it is never the same rules that
                // are skipped for every file; files cut short are counted (RegexBudgetHits) and reported.
                int nAlways = live.Count, first = (int)((uint)name.GetHashCode() % (uint)nAlways);
                List<int>[] occ = UseShortLiterals ? FindAllShort(buf, len) : null;   // 5.28.9 (#59): one pass for every short literal
                for (int k = 0; k < nAlways; k++) { if ((cpu0 >= 0 ? ThreadCpuMs() - cpu0 : sw.ElapsedMilliseconds) > RegexBudgetMs || sw.ElapsedMilliseconds > RegexBudgetMs * 10L) { System.Threading.Interlocked.Increment(ref RegexBudgetHits); tCut = true; break; } long a0 = Cost != null ? System.Diagnostics.Stopwatch.GetTimestamp() : 0; RunAlways(live[(first + k) % nAlways], buf, len, found, rt, occ); if (Cost != null) AddCost("always " + live[(first + k) % nAlways].Rx, a0); }
            }
            long t4 = System.Diagnostics.Stopwatch.GetTimestamp(); System.Threading.Interlocked.Add(ref PhaseTicks[3], t4 - t3);
            var ctx = new Ctx(); ctx.Buf = buf; ctx.Len = len; ctx.FileSize = fileSize; ctx.Hits = found; ctx.E = this;
            foreach (Rule r in RulesToCheck(found))
            {
                if (disabled.Contains(r.Name)) continue;
                long r0 = Cost != null ? System.Diagnostics.Stopwatch.GetTimestamp() : 0;
                bool ok; try { ok = RuleMatches(r, ctx); } catch (Exception) { ok = false; }
                if (Cost != null) AddCost("rule " + r.Name, r0);
                if (ok) { var h = new ScanHit(); h.Path = name; h.Threat = r.Name; h.Layer = "rule"; h.Detail = r.Description; h.RuleFile = r.Source; h.MemoryRule = r.MemoryOnly; hits.Add(h); }
            }
            long t5 = System.Diagnostics.Stopwatch.GetTimestamp(); System.Threading.Interlocked.Add(ref PhaseTicks[4], t5 - t4);
            if (UseHeuristics && heur)
            {
                bool named = false; foreach (ScanHit x in hits) if (x.Path == name) { named = true; break; }
                if (!named) { ScanHit hh = Heuristics.Check(name, buf, len); if (hh != null) hits.Add(hh); }
            }
        }

        // 5.28.4 (GitHub #11): time spent in each step of the pattern check, for Tools\Measure-ScanSpeed.ps1 (Stopwatch ticks):
        // 0 anchor pass, 1 short pieces, 2 regexes near their anchor, 3 regexes with no anchor, 4 rule conditions.
        public long[] PhaseTicks = new long[5];
        // 5.28.8 (#59, for QA's whole-PC runs): where a folder scan's time goes, summed over all workers (Stopwatch ticks).
        // ReadTicks = reading and hashing files, GateWaitTicks = waiting for the memory budget, ArchiveTicks = looking
        // inside archives and disk images; AloneRuns = files estimated over the whole budget, so they ran with no others.
        public long BytesRead, ReadTicks, GateWaitTicks, ArchiveTicks; public int AloneRuns;
        public static long TicksPerSecond { get { return System.Diagnostics.Stopwatch.Frequency; } }
        // Set to an empty dictionary to see what each regex and rule costs (Stopwatch ticks); null (the default) = off.
        public Dictionary<string, long> Cost;
        // With Cost on, each regex time-out adds one to "timeout ..." (a count, not ticks).
        void NoteTimeout(string what) { if (Cost == null) return; lock (Cost) { long v; Cost.TryGetValue("timeout " + what, out v); Cost["timeout " + what] = v + 1; } }
        void AddCost(string k, long t0) { long d = System.Diagnostics.Stopwatch.GetTimestamp() - t0; lock (Cost) { long v; Cost.TryGetValue(k, out v); Cost[k] = v + d; } }
        // Layer 4 on/off (on by default). Heuristic finds are "suspicious", never "known malware": the page says so.
        public bool UseHeuristics = true;

        // A rule whose condition can only be true when one of its strings was found is skipped when none was -
        // most files then cost one table pass. Anything unsure (not, or with a non-string side, none of) is evaluated.
        internal static bool Needs(Node n)
        {
            if (n is StrRef) return ((StrRef)n).S != null;
            OfN o = n as OfN;
            if (o != null) { if (o.Set == null || o.Body != null) return false; if (o.Mode == 1 || o.Mode == 2) return true; Num q = o.Quant as Num; return o.Mode == 0 && q != null && q.V >= 1; }
            Bin b = n as Bin;
            if (b != null)
            {
                if (b.Op == "and") return Needs(b.A) || Needs(b.B);
                if (b.Op == "or") return Needs(b.A) && Needs(b.B);
                Num k = b.B as Num;
                if (b.A is StrCount && ((StrCount)b.A).S != null && k != null && ((b.Op == ">" && k.V >= 0) || (b.Op == ">=" && k.V >= 1) || (b.Op == "==" && k.V >= 1))) return true;
            }
            return false;
        }

        internal bool RuleMatches(Rule r, Ctx c)
        {
            bool v; if (c.RuleDone.TryGetValue(r, out v)) return v;
            c.RuleDone[r] = false;   // a rule that refers to itself is false
            try { v = r.Cond.Eval(c) != 0; } catch (Undef) { v = false; }
            c.RuleDone[r] = v; return v;
        }

        static void AddHit(Dictionary<StrDef, List<int>> found, StrDef s, int off)
        {
            List<int> l; if (!found.TryGetValue(s, out l)) { l = new List<int>(); found[s] = l; }
            if (l.Count < 1000 && !l.Contains(off)) l.Add(off);
        }

        void Verify(Anchor a, byte[] buf, int len, int pos, Dictionary<StrDef, List<int>> found, Dictionary<StrDef, List<int>> rx)
        {
            if (a.V == null) { List<int> pl; if (!rx.TryGetValue(a.S, out pl)) { pl = new List<int>(); rx[a.S] = pl; } if (pl.Count < 1000) pl.Add(pos); return; }
            Variant v = a.V; Seg seg = v.Segs[a.Seg];
            int segStart = pos - a.Off; if (segStart < 0 || segStart + seg.B.Length > len) return;
            if (!SegAt(seg, buf, segStart, v.NoCase)) return;
            int first = MatchBack(v, a.Seg - 1, buf, segStart);
            if (first < 0) return;
            if (!MatchForward(v, a.Seg + 1, buf, len, segStart + seg.B.Length)) return;
            if (v.FullWord && !WordBounded(buf, len, first, segStart + seg.B.Length)) return;
            AddHit(found, a.S, first);
        }

        // Segments before the anchor: each must end within its gap of the next one. Returns the start of segment 0.
        int MatchBack(Variant v, int si, byte[] buf, int curStart)
        {
            if (si < 0) return curStart;
            Seg sg = v.Segs[si]; Seg nxt = v.Segs[si + 1];
            int maxEnd = curStart - nxt.MinGap, minEnd = nxt.MaxGap == int.MaxValue ? 0 : curStart - nxt.MaxGap;
            for (int end = maxEnd; end >= Math.Max(minEnd, sg.B.Length); end--)
            {
                int st = end - sg.B.Length;
                if (st >= 0 && SegAt(sg, buf, st, v.NoCase)) { int r = MatchBack(v, si - 1, buf, st); if (r >= 0) return r; }
                if (maxEnd - end > 65536) break;
            }
            return -1;
        }

        bool MatchForward(Variant v, int si, byte[] buf, int len, int prevEnd)
        {
            if (si >= v.Segs.Count) return true;
            Seg sg = v.Segs[si];
            long maxStart = sg.MaxGap == int.MaxValue ? len - sg.B.Length : Math.Min((long)len - sg.B.Length, (long)prevEnd + sg.MaxGap);
            for (long st = prevEnd + sg.MinGap; st <= maxStart; st++)
            {
                if (SegAt(sg, buf, (int)st, v.NoCase) && MatchForward(v, si + 1, buf, len, (int)st + sg.B.Length)) return true;
                if (st - prevEnd > 1048576) break;
            }
            return false;
        }

        static bool SegAt(Seg sg, byte[] buf, int st, bool nocase)
        {
            if (st < 0 || st + sg.B.Length > buf.Length) return false;
            for (int i = 0; i < sg.B.Length; i++)
            {
                byte b = nocase ? lowerMap[buf[st + i]] : buf[st + i];
                if ((b & sg.M[i]) != (sg.B[i] & sg.M[i])) return false;
            }
            return true;
        }

        static bool IsWordByte(byte b) { return (b >= '0' && b <= '9') || (b >= 'a' && b <= 'z') || (b >= 'A' && b <= 'Z') || b == '_'; }
        static bool WordBounded(byte[] buf, int len, int st, int end)
        {
            if (st > 0 && IsWordByte(buf[st - 1])) return false;
            if (st > 1 && buf[st - 1] == 0 && IsWordByte(buf[st - 2])) return false;
            if (end < len && IsWordByte(buf[end])) return false;
            if (end + 1 < len && buf[end] == 0 && IsWordByte(buf[end + 1])) return false;
            return true;
        }

        public int RunEdge = 256;

        // 5.28.9 (GitHub #59): the anchor pass was the biggest step of a first scan (100 of 200 s on 4,000 files, one
        // worker). It looked at each position twice (as written and in lower case), each through a 64 KB table that let
        // most positions through (thousands of anchors start with common byte pairs) and then a Dictionary. Now one 4-byte
        // window per position, kept up to date a byte at a time, is checked against a 256 KB bit filter of every anchor
        // (as written and lower case anchors together, by the lower-case window's hash): almost every position stops
        // there. Only the positions that pass look the window up in two open tables (as written, lower case) and check
        // the long-run rule below. The anchors, their order and the positions checked are the same, so the finds are too.
        sealed class AnchorTable
        {
            public ulong[] Filter; public int Shift;
            public uint[] EKey; public AnchorSet[] EVal; public int EMask;
            public uint[] FKey; public AnchorSet[] FVal; public int FMask;
        }
        // The anchors of one key, with their probes side by side (a hot key - four zero bytes - has dozens of anchors).
        sealed class AnchorSet
        {
            public Anchor[] A; public int[] Off; public ulong[] Mask, Val;
            public AnchorSet(List<Anchor> l)
            {
                A = l.ToArray(); Off = new int[A.Length]; Mask = new ulong[A.Length]; Val = new ulong[A.Length];
                for (int k = 0; k < A.Length; k++) { Off[k] = A[k].ProbeOff; Mask[k] = A[k].ProbeMask; Val[k] = A[k].ProbeVal; }
            }
        }
        AnchorTable anchorTable; int anchorCount, anchorTableCount = -1; readonly object anchorLock = new object();
        const int AnchorFilterBits = 21;
        static uint AnchorHash(uint k) { return (k * 0x9E3779B1u) >> (32 - AnchorFilterBits); }
        static uint FoldKey(uint k) { return (uint)(lowerMap[k & 0xFF] | lowerMap[(k >> 8) & 0xFF] << 8 | lowerMap[(k >> 16) & 0xFF] << 16 | lowerMap[k >> 24] << 24); }
        static void AnchorTableFill(Dictionary<uint, List<Anchor>> d, out uint[] keys, out AnchorSet[] vals, out int mask)
        {
            int size = 16; while (size < d.Count * 2) size <<= 1;
            keys = new uint[size]; vals = new AnchorSet[size]; mask = size - 1;
            foreach (var kv in d)
            {
                int h = (int)((kv.Key * 0x9E3779B1u) >> 7) & mask;
                while (vals[h] != null) h = (h + 1) & mask;
                keys[h] = kv.Key; vals[h] = new AnchorSet(kv.Value);
            }
        }
        AnchorTable Anchors()
        {
            AnchorTable t = anchorTable;
            if (t != null && anchorTableCount == anchorCount) return t;
            lock (anchorLock)
            {
                if (anchorTable == null || anchorTableCount != anchorCount)
                {
                    var n = new AnchorTable(); n.Shift = 32 - AnchorFilterBits; n.Filter = new ulong[(1 << AnchorFilterBits) / 64];
                    foreach (uint k in exact.Keys) { uint h = AnchorHash(FoldKey(k)); n.Filter[h >> 6] |= 1UL << (int)(h & 63); }
                    foreach (uint k in folded.Keys) { uint h = AnchorHash(k); n.Filter[h >> 6] |= 1UL << (int)(h & 63); }
                    foreach (var l in exact.Values) foreach (Anchor a in l) a.SetProbe();
                    foreach (var l in folded.Values) foreach (Anchor a in l) a.SetProbe();
                    AnchorTableFill(exact, out n.EKey, out n.EVal, out n.EMask);
                    AnchorTableFill(folded, out n.FKey, out n.FVal, out n.FMask);
                    anchorTable = n; anchorTableCount = anchorCount;
                }
                return anchorTable;
            }
        }
        static AnchorSet AnchorFind(uint[] keys, AnchorSet[] vals, int mask, uint k)
        {
            int h = (int)((k * 0x9E3779B1u) >> 7) & mask;
            while (true) { AnchorSet v = vals[h]; if (v == null) return null; if (keys[h] == k) return v; h = (h + 1) & mask; }
        }
        // Each anchor of the key in its order: its probe, then the full check. (A probe past either end of the file is not
        // a test: the full check decides.)
        void AnchorVerifyAll(AnchorSet s, byte[] buf, int len, int i, Dictionary<StrDef, List<int>> found, Dictionary<StrDef, List<int>> rxCandidates)
        {
            Anchor[] a = s.A; int[] off = s.Off; ulong[] mask = s.Mask, val = s.Val;
            for (int k = 0; k < a.Length; k++)
            {
                ulong m = mask[k];
                if (m != 0) { int p = i + off[k]; if (p >= 0 && p + 8 <= len && (BitConverter.ToUInt64(buf, p) & m) != val[k]) continue; }
                Verify(a[k], buf, len, i, found, rxCandidates);
            }
        }
        void AnchorPass(byte[] buf, int len, Dictionary<StrDef, List<int>> found, Dictionary<StrDef, List<int>> rxCandidates)
        {
            if (len < 4) return;
            AnchorTable t = Anchors(); ulong[] filter = t.Filter; int shift = t.Shift; byte[] lm = lowerMap;
            bool anyExact = exact.Count > 0, anyFolded = folded.Count > 0;
            // 5.27.9: inside a long run of one byte (zeros in memory, padding in programs) the same 4-byte key repeats at
            // every position, and every string anchored on it was checked at every one - 16 MB of zeros took 21 s. A string
            // can only match near the run's ends (its other bytes differ), so the middle of a run is skipped. (5.28.9: worked
            // out only where an anchor could start; the run is the same whole run of that byte as before.)
            int runByte = -1, runStart = 0, runEnd = 0;
            uint raw = (uint)(buf[0] << 8 | buf[1] << 16 | buf[2] << 24), fold = (uint)(lm[buf[0]] << 8 | lm[buf[1]] << 16 | lm[buf[2]] << 24);
            for (int i = 0; i + 3 < len; i++)
            {
                byte b3 = buf[i + 3];
                raw = (raw >> 8) | (uint)b3 << 24; fold = (fold >> 8) | (uint)lm[b3] << 24;
                uint h = (fold * 0x9E3779B1u) >> shift;
                if ((filter[h >> 6] & (1UL << (int)(h & 63))) == 0) continue;
                byte x0 = buf[i];
                if (x0 == buf[i + 1] && x0 == buf[i + 2] && x0 == b3)
                {
                    if (runByte != x0 || i < runStart || i >= runEnd)
                    {
                        runByte = x0; runStart = i; while (runStart > 0 && buf[runStart - 1] == x0) runStart--;
                        runEnd = i + 4; while (runEnd < len && buf[runEnd] == x0) runEnd++;
                    }
                    if (i - runStart > RunEdge && runEnd - (i + 4) > RunEdge) continue;
                }
                                // 5.28.9: each anchor's 8-byte probe first - most hits of a common anchor (four zero bytes) end there.
                if (anyExact) { AnchorSet l = AnchorFind(t.EKey, t.EVal, t.EMask, raw); if (l != null) AnchorVerifyAll(l, buf, len, i, found, rxCandidates); }
                if (anyFolded) { AnchorSet l = AnchorFind(t.FKey, t.FVal, t.FMask, fold); if (l != null) AnchorVerifyAll(l, buf, len, i, found, rxCandidates); }
            }
        }

        // 5.27.9: the 2-3 byte pieces were each searched with their own pass over the file (400 passes - 16 MB took 8 s).
        // Now one pass. 5.28.4 (GitHub #11): looked up by their first two bytes (was: the first byte - 77 pieces start
        // with "M", so every "M" in a file checked 77 of them).
        // 5.28.9 (#59): an 8 KB bit table of the pieces' first two bytes (lower case) is checked first; the two 512 KB
        // lists were looked up at every position.
        List<Anchor>[] shortExact, shortFold; ulong[] shortBits; int shortIndexed = -1; readonly object shortLock = new object();
        void ShortIndex(out List<Anchor>[] ex, out List<Anchor>[] fo)
        {
            ex = shortExact; fo = shortFold;
            if (ex != null && fo != null && shortIndexed == shortAnchors.Count) return;
            lock (shortLock)
            {
                if (shortExact == null || shortIndexed != shortAnchors.Count)
                {
                    var te = new List<Anchor>[65536]; var tf = new List<Anchor>[65536]; var bits = new ulong[1024];
                    foreach (Anchor a in shortAnchors)
                    {
                        byte[] b = a.V.Segs[a.Seg].B; int k = b[a.Off] | b[a.Off + 1] << 8;   // pieces are 2-3 known bytes
                        var t = a.V.NoCase ? tf : te; if (t[k] == null) t[k] = new List<Anchor>(); t[k].Add(a); a.SetProbe();
                        int f = a.V.NoCase ? k : lowerMap[k & 0xFF] | lowerMap[k >> 8] << 8; bits[f >> 6] |= 1UL << (f & 63);
                    }
                    shortBits = bits; shortFold = tf; shortExact = te; shortIndexed = shortAnchors.Count;
                }
                ex = shortExact; fo = shortFold;
            }
        }

        void ScanShortAll(byte[] buf, int len, Dictionary<StrDef, List<int>> found)
        {
            if (shortAnchors.Count == 0) return;
            List<Anchor>[] ex, fo; ShortIndex(out ex, out fo); Dictionary<Anchor, int> count = null;
            ulong[] bits; lock (shortLock) bits = shortBits;
            byte[] lm = lowerMap; int f16 = len > 0 ? lm[buf[0]] << 8 : 0;
            for (int i = 0; i + 1 < len; i++)
            {
                f16 = (f16 >> 8) | lm[buf[i + 1]] << 8;
                if ((bits[f16 >> 6] & (1UL << (f16 & 63))) == 0) continue;
                List<Anchor> l = ex[buf[i] | buf[i + 1] << 8], lf = fo[f16];
                if (l == null && lf == null) continue;
                for (int pass = 0; pass < 2; pass++)
                {
                    var list = pass == 0 ? l : lf; if (list == null) continue;
                    foreach (Anchor a in list)
                    {
                        if (i + a.Len > len) continue;
                        if (a.ProbeMask != 0) { int p = i + a.ProbeOff; if (p >= 0 && p + 8 <= len && (BitConverter.ToUInt64(buf, p) & a.ProbeMask) != a.ProbeVal) continue; }   // #59
                        Seg seg = a.V.Segs[a.Seg];
                        int segStart = i - a.Off; if (segStart < 0 || segStart + seg.B.Length > len) continue;   // #59: never past the file's end
                        if (!SegAt(seg, buf, segStart, a.V.NoCase)) continue;
                        int first = MatchBack(a.V, a.Seg - 1, buf, segStart); if (first < 0) continue;
                        if (!MatchForward(a.V, a.Seg + 1, buf, len, segStart + seg.B.Length)) continue;
                        if (a.V.FullWord && !WordBounded(buf, len, first, segStart + seg.B.Length)) continue;
                        if (count == null) count = new Dictionary<Anchor, int>();
                        int n; count.TryGetValue(a, out n); if (n >= 1000) continue; count[a] = n + 1;
                        AddHit(found, a.S, first);
                    }
                }
            }
        }

        // 5.28.4 (GitHub #11): only the rules that can be true are looked at - those with a string that was found, and
        // those that need no string. Going through all ~6,000 rules for every file was a quarter of the scan time.
        // 5.28.4 (GitHub #11): regexes with no anchor that belong only to switched-off rules are not run - PoetRat_Python
        // (switched off for false alarms) still cost 53 s on 4,000 files. A switched-off rule another rule names stays.
        List<StrDef> liveAlways; int liveKey = -1; readonly object liveLock = new object();
        List<StrDef> LiveAlways()
        {
            lock (liveLock)
            {
                int key = rules.Count * 7919 + disabled.Count * 31 + regexAlways.Count;
                if (liveAlways == null || liveKey != key)
                {
                    var dead = new HashSet<StrDef>();
                    foreach (Rule r in rules) if (disabled.Contains(r.Name) && !r.Referenced) foreach (StrDef s in r.Strings) dead.Add(s);
                    var l = new List<StrDef>(); foreach (StrDef s in regexAlways) if (!dead.Contains(s)) l.Add(s);
                    liveAlways = l; liveKey = key;
                }
                return liveAlways;
            }
        }
        public int RegexAlwaysLiveCount { get { return LiveAlways().Count; } }
        Dictionary<StrDef, List<Rule>> rulesByString; List<Rule> rulesNoString; int rulesIndexed = -1; readonly object rulesLock = new object();
        List<Rule> RulesToCheck(Dictionary<StrDef, List<int>> found)
        {
            Dictionary<StrDef, List<Rule>> byS; List<Rule> none;
            lock (rulesLock)
            {
                if (rulesByString == null || rulesIndexed != rules.Count)
                {
                    var m = new Dictionary<StrDef, List<Rule>>(); var n = new List<Rule>();
                    foreach (Rule r in rules)
                    {
                        if (r.Private) continue;
                        if (!r.NeedsString) { n.Add(r); continue; }
                        foreach (StrDef s in r.Strings) { List<Rule> l; if (!m.TryGetValue(s, out l)) { l = new List<Rule>(); m[s] = l; } if (!l.Contains(r)) l.Add(r); }
                    }
                    rulesNoString = n; rulesByString = m; rulesIndexed = rules.Count;
                }
                byS = rulesByString; none = rulesNoString;
            }
            if (found.Count == 0) return none;
            var pick = new HashSet<Rule>(none);
            foreach (StrDef s in found.Keys) { List<Rule> l; if (byS.TryGetValue(s, out l)) foreach (Rule r in l) pick.Add(r); }
            var res = new List<Rule>(pick); res.Sort(delegate (Rule a, Rule b) { return a.Index.CompareTo(b.Index); }); return res;
        }

        static readonly Encoding latin1 = Encoding.GetEncoding(28591);
        // Regexes without a literal piece run on every file up to 4 MB; together they get this many ms per file.
        public int RegexBudgetMs = 400; public int RegexBudgetHits;
        [System.Runtime.InteropServices.DllImport("kernel32.dll")] static extern IntPtr GetCurrentThread();
        [System.Runtime.InteropServices.DllImport("kernel32.dll")] static extern bool GetThreadTimes(IntPtr h, out long created, out long exited, out long kernel, out long user);
        static long ThreadCpuMs() { long c, e, k, u; return GetThreadTimes(GetCurrentThread(), out c, out e, out k, out u) ? (k + u) / 10000 : -1; }
        public int RegexAlwaysCount { get { return regexAlways.Count; } }
        internal class RxText
        {
            readonly byte[] b; readonly int n; string a; string[] w = new string[2];
            public RxText(byte[] buf, int len) { b = buf; n = len; }
            public string Ascii { get { if (a == null) a = latin1.GetString(b, 0, n); return a; } }
            public string Wide(int align) { if (w[align] == null) w[align] = Encoding.Unicode.GetString(b, align, (n - align) & ~1); return w[align]; }
        }
        internal static bool LongReach(string pat)
        {
            foreach (Match q in Regex.Matches(pat, @"\{(\d+)(,(\d*))?\}"))
            {
                int lo, hi;
                if (!int.TryParse(q.Groups[1].Value, out lo) || lo > 1024) return true;
                if (q.Groups[2].Success && (q.Groups[3].Value.Length == 0 ? false : (!int.TryParse(q.Groups[3].Value, out hi) || hi > 1024))) return true;
            }
            return false;
        }
        // 5.27.9: a regex string is only worth running where its literal piece turned up. Run it in a
        // window around those spots (merged when close) instead of over the whole file. A match that
        // comes near a window edge might really be longer, or rest on ^ $ \b or a look-behind - then,
        // or when the piece turned up too often, the whole text is searched as before.
        const int RxWin = 4096, RxEdge = 64, RxMaxSpots = 1000;
        void RunRegexNear(StrDef s, List<int> spots, byte[] buf, int len, Dictionary<StrDef, List<int>> found, RxText rt)
        {
            // Up to 1,000 anchor spots are recorded (Verify); at the cap there may be more, so the whole file is searched.
            // Below it the windows are used however many there are (was: over 64 meant the whole file, 40 s on 4,000 files).
            if (spots.Count >= RxMaxSpots || s.RxLongReach || len <= RxWin * 4)
            {
                // 5.28.9 (#59): each reading of the file (plain, UTF-16 at either alignment) is searched only when it holds
                // a literal of every set the regex needs - otherwise no match is possible in it.
                bool da = s.RxAscii, d0 = s.RxWide, d1 = s.RxWide;
                if (s.RxLitSets != null)
                {
                    da = da && (LiteralIn(s, buf, 0, len, 1) || SkipWasWrong(s, buf, 0, len, -1));
                    d0 = d0 && (LiteralIn(s, buf, 0, len, 2, 2) || SkipWasWrong(s, buf, 0, len, 0));
                    d1 = d1 && (LiteralIn(s, buf, 1, len, 2, 2) || SkipWasWrong(s, buf, 1, len, 1));
                    if (!da && !d0 && !d1) return;
                }
                RunRegex(s, buf, len, found, rt, da, d0, d1); return;
            }
            spots.Sort();
            var wins = new List<int[]>();
            foreach (int p in spots)
            {
                int lo = Math.Max(0, p - RxWin), hi = Math.Min(len, p + RxWin);
                if (wins.Count > 0 && lo <= wins[wins.Count - 1][1]) wins[wins.Count - 1][1] = Math.Max(wins[wins.Count - 1][1], hi);
                else wins.Add(new int[] { lo, hi });
            }
            // 5.28.4 (GitHub #11): only the window is turned into text (was: the whole file, three times - plain and two
            // UTF-16 alignments: 150 MB more for a 30 MB program, several at once with 8 workers).
            var hits = new List<int>();
            try
            {
                foreach (int[] w in wins)
                {
                    // 5.28.9 (#59): a window (or one UTF-16 reading of it) without any of the regex's whole literals holds
                    // no match, so it is not turned into text or searched - the answer would be "nothing here" anyway.
                    if (s.RxAscii && (s.RxLitSets == null || LiteralIn(s, buf, w[0], w[1], 1) || SkipWasWrong(s, buf, w[0], w[1], -1)))
                    {
                        string text = latin1.GetString(buf, w[0], w[1] - w[0]);
                        if (!WindowMatches(s, text, w[0] == 0, w[1] == len, w[0], hits, buf, len, -1)) { RunRegex(s, buf, len, found, rt); return; }
                    }
                    if (s.RxWide)
                    {
                        for (int align = 0; align < 2; align++)
                        {
                            if (len - align < 2) continue;
                            int total = (len - align) / 2;
                            int clo = Math.Max(0, (w[0] - align) / 2), chi = Math.Min(total, (w[1] - align + 1) / 2);
                            if (chi <= clo) continue;
                            if (s.RxLitSets != null && !LiteralIn(s, buf, align + clo * 2, align + chi * 2, 2, 2) && !SkipWasWrong(s, buf, align + clo * 2, align + chi * 2, align)) continue;
                            string text = Encoding.Unicode.GetString(buf, align + clo * 2, (chi - clo) * 2);
                            if (!WindowMatches(s, text, clo == 0, chi == total, clo, hits, buf, len, align)) { RunRegex(s, buf, len, found, rt); return; }
                        }
                    }
                }
            }
            catch (RegexMatchTimeoutException) { tCut = true; NoteTimeout("near " + s.Rx); return; }   // not fully checked: never remembered as clean
            int n = 0;
            foreach (int h in hits) { if (n++ >= 1000) break; AddHit(found, s, h); }
        }
        // True when, for each of the regex's literal sets (RxLitSets), one of its literals is in buf[lo..hi): step 1 = as Latin-1 text (the regex's
        // plain reading), step 2 = as UTF-16 text (each character then a 0 byte), starting at every stride-th byte from lo.
        // Ignoring case is the regex's own here: .NET lower-cases a character with the invariant culture, and no character
        // but A-Z lower-cases to an ASCII letter (Latin-1 bytes and UTF-16 characters alike), which is what lowerMap does.
        // Tests and QA: CheckLiteralSkips = true searches every piece LiteralIn ruled out anyway; a match there counts in
        // LiteralSkipMisses (it must stay 0) and the piece is searched as before.
        public bool CheckLiteralSkips; public int LiteralSkipMisses;
        // align -1 = the plain reading of buf[lo..hi), 0 or 1 = its UTF-16 reading from lo.
        bool SkipWasWrong(StrDef s, byte[] buf, int lo, int hi, int align)
        {
            if (!CheckLiteralSkips || hi <= lo) return false;
            string text = align < 0 ? latin1.GetString(buf, lo, hi - lo) : Encoding.Unicode.GetString(buf, lo, (hi - lo) & ~1);
            bool hit = s.RxBig.IsMatch(text);
            if (hit) System.Threading.Interlocked.Increment(ref LiteralSkipMisses);
            return hit;
        }
        static bool LiteralIn(StrDef s, byte[] buf, int lo, int hi, int step, int stride = 1)
        {
            foreach (LitSet ls in s.RxLitSets) if (!SetIn(ls, s.RxAnchorNoCase, buf, lo, hi, step, stride)) return false;
            return true;
        }
        static bool SetIn(LitSet ls, bool nocase, byte[] buf, int lo, int hi, int step, int stride)
        {
            byte[] lm = lowerMap; bool[] first = ls.First; List<byte[]> lits = ls.L;
            int last = hi - ls.Min * step;
            for (int p = lo; p <= last; p += stride)
            {
                // Only where a literal's first character is: one look per byte for all literals of the set together.
                if (!first[nocase ? lm[buf[p]] : buf[p]]) continue;
                foreach (byte[] lit in lits)
                {
                    if (p + lit.Length * step > hi) continue;
                    bool ok = true;
                    for (int j = 0; j < lit.Length && ok; j++)
                    {
                        byte y = buf[p + j * step]; if (nocase) y = lm[y];
                        if (y != lit[j] || (step == 2 && buf[p + j * 2 + 1] != 0)) ok = false;
                    }
                    if (ok) return true;
                }
            }
            return false;
        }
        // false = a match came near a window edge: the caller searches the whole text instead.
        bool WindowMatches(StrDef s, string text, bool atStart, bool atEnd, int baseOff, List<int> hits, byte[] buf, int len, int align)
        {
            int n = 0;
            try
            {
                for (Match m = s.Rx.Match(text); m.Success && n < 1000; m = m.NextMatch(), n++)
                {
                    if ((!atStart && m.Index < RxEdge) || (!atEnd && m.Index + m.Length > text.Length - RxEdge)) return false;
                    if (align < 0) { int off = baseOff + m.Index; if (!s.FullWord || WordBounded(buf, len, off, off + m.Length)) hits.Add(off); }
                    else hits.Add(align + (baseOff + m.Index) * 2);
                }
                return true;
            }
            finally { ReleaseText(s.Rx, text.Length); }
        }
        // 5.28.7 (GitHub #35): .NET Framework's Regex keeps the last text it searched alive until its next search: its one
        // cached runner holds the text (runtext) and, after a search that found nothing, its spare Match holds it too
        // (Match._text). Hundreds of rules each holding a different big file's text kept 0.4 GB after a scan of 15 big
        // files and 3-6 GB during a whole-PC scan. Right after a search over a big text, the runner is taken the way
        // Regex itself takes it (ExclusiveReference.Get, so never while another thread uses it), both references are
        // cleared and it is handed back. An empty search alone was not enough: it clears runtext, but the Match is only
        // reset when a search gets past its first-character check. If this .NET has other inner names, the empty search
        // is still done.
        static readonly System.Reflection.FieldInfo rxRunnerRef, rxRunText, rxRunMatch;
        static readonly System.Reflection.MethodInfo rxRefGet, rxRefRelease;
        static Engine()
        {
            try
            {
                const System.Reflection.BindingFlags F = System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic;
                var rr = typeof(Regex).GetField("runnerref", F);
                var rt = typeof(RegexRunner).GetField("runtext", F);
                var rm = typeof(RegexRunner).GetField("runmatch", F);
                if (rr == null || rt == null || rm == null) return;
                var g = rr.FieldType.GetMethod("Get", F, null, Type.EmptyTypes, null);
                var r = rr.FieldType.GetMethod("Release", F, null, new[] { typeof(object) }, null);
                if (g == null || r == null) return;
                rxRunnerRef = rr; rxRunText = rt; rxRunMatch = rm; rxRefGet = g; rxRefRelease = r;
            }
            catch (Exception) { }
        }
        internal static bool CanDropRegexText { get { return rxRefGet != null; } }
        internal static void ReleaseText(Regex rx, int textLength)
        {
            if (rx == null || textLength < 64 * 1024) return;
            try { rx.Match(string.Empty); } catch (Exception) { }
            if (rxRefGet == null) return;
            try
            {
                object er = rxRunnerRef.GetValue(rx); if (er == null) return;
                object runner = rxRefGet.Invoke(er, null);   // null: another thread is using it right now - it is left alone
                if (runner == null) return;
                try { rxRunText.SetValue(runner, null); rxRunMatch.SetValue(runner, null); }
                finally { rxRefRelease.Invoke(er, new[] { runner }); }
            }
            catch (Exception) { }
        }

        // 5.28.8 (GitHub #35): a regex with no 4-character literal. Every match holds one of its short literals (RxShort),
        // so a file without any of them cannot match and is not searched; otherwise only the text near them is (the same
        // windows, edge checks and fall-backs to the whole file as RunRegexNear). Without short literals: the whole file.
        void RunAlways(StrDef s, byte[] buf, int len, Dictionary<StrDef, List<int>> found, RxText rt)
        {
            RunAlways(s, buf, len, found, rt, UseShortLiterals && s.RxShort != null ? FindAllShort(buf, len) : null);
        }
        // 5.28.9 (#59): occ = where every short literal turned up in this file, found in one pass for all of them
        // (FindAllShort). Each regex's spots are put together from it in the same order and with the same cap as when
        // each literal was searched on its own (FindShort, one pass over the file per literal and regex).
        void RunAlways(StrDef s, byte[] buf, int len, Dictionary<StrDef, List<int>> found, RxText rt, List<int>[] occ)
        {
            if (s.RxShort == null || !UseShortLiterals) { RunRegex(s, buf, len, found, rt); return; }
            var spots = new List<int>();
            ShortLitIndex ix = occ != null ? ShortLits() : null; int[] plan;
            if (ix != null && ix.Plan.TryGetValue(s, out plan))
            {
                // plan: per literal, its plain then its UTF-16 entry (-1 = not searched); -2 ends a literal (the cap check).
                foreach (int p in plan)
                {
                    if (p == -2) { if (spots.Count >= RxMaxSpots) break; continue; }
                    if (p < 0 || occ[p] == null) continue;
                    foreach (int x in occ[p]) { if (spots.Count >= RxMaxSpots) break; spots.Add(x); }
                }
            }
            else
            {
                foreach (byte[] lit in s.RxShort)
                {
                    if (s.RxAscii) FindShort(lit, 1, buf, len, s.RxAnchorNoCase, spots);
                    if (s.RxWide) FindShort(lit, 2, buf, len, s.RxAnchorNoCase, spots);
                    if (spots.Count >= RxMaxSpots) break;
                }
            }
            if (spots.Count == 0) return;
            RunRegexNear(s, spots, buf, len, found, rt);
        }
        sealed class ShortLitIndex
        {
            public List<byte[]> Lit = new List<byte[]>(); public List<int> Step = new List<int>(); public List<bool> NoCase = new List<bool>();
            public int[][] ByKey = new int[65536][]; public ulong[] Bits = new ulong[1024];
            public Dictionary<StrDef, int[]> Plan = new Dictionary<StrDef, int[]>();
        }
        ShortLitIndex shortLits; int shortLitsKey = -1;
        ShortLitIndex ShortLits()
        {
            lock (liveLock)
            {
                if (shortLits != null && shortLitsKey == regexAlways.Count) return shortLits;
                var ix = new ShortLitIndex(); var ids = new Dictionary<string, int>(StringComparer.Ordinal); var byKey = new Dictionary<int, List<int>>();
                foreach (StrDef s in regexAlways)
                {
                    if (s.RxShort == null) continue;
                    var plan = new List<int>();
                    foreach (byte[] lit in s.RxShort)
                    {
                        for (int step = 1; step <= 2; step++)
                        {
                            if ((step == 1 && !s.RxAscii) || (step == 2 && !s.RxWide) || lit.Length == 0) { plan.Add(-1); continue; }
                            string id = step + (s.RxAnchorNoCase ? "i" : "c") + Convert.ToBase64String(lit); int e;
                            if (!ids.TryGetValue(id, out e))
                            {
                                e = ix.Lit.Count; ids[id] = e; ix.Lit.Add(lit); ix.Step.Add(step); ix.NoCase.Add(s.RxAnchorNoCase);
                                // Looked up by the first two bytes in lower case (step 2: the first character and its 0 byte).
                                int k = lit.Length * step < 2 ? -1 : (step == 2 ? lowerMap[lit[0]] : lowerMap[lit[0]] | lowerMap[lit[1]] << 8);
                                if (k < 0) k = 65536 + lowerMap[lit[0]];   // a 1-byte literal: checked at every position with that byte
                                List<int> l; if (!byKey.TryGetValue(k, out l)) { l = new List<int>(); byKey[k] = l; } l.Add(e);
                            }
                            plan.Add(e);
                        }
                        plan.Add(-2);
                    }
                    ix.Plan[s] = plan.ToArray();
                }
                var one = new List<int>[256];
                foreach (var kv in byKey)
                {
                    if (kv.Key >= 65536) { one[kv.Key - 65536] = kv.Value; continue; }
                    ix.ByKey[kv.Key] = kv.Value.ToArray(); ix.Bits[kv.Key >> 6] |= 1UL << (kv.Key & 63);
                }
                // 1-byte literals (not expected: short literals have 2-3 characters) join every key that starts with their byte.
                for (int b = 0; b < 256; b++)
                {
                    if (one[b] == null) continue;
                    for (int c = 0; c < 256; c++)
                    {
                        int k = b | c << 8; var l = new List<int>(); if (ix.ByKey[k] != null) l.AddRange(ix.ByKey[k]); l.AddRange(one[b]);
                        ix.ByKey[k] = l.ToArray(); ix.Bits[k >> 6] |= 1UL << (k & 63);
                    }
                }
                shortLits = ix; shortLitsKey = regexAlways.Count; return ix;
            }
        }
        // Every place each short literal turns up (at most RxMaxSpots each), in one pass over the file.
        List<int>[] FindAllShort(byte[] buf, int len)
        {
            ShortLitIndex ix = ShortLits(); var occ = new List<int>[ix.Lit.Count]; if (occ.Length == 0 || len == 0) return occ;
            byte[] lm = lowerMap; ulong[] bits = ix.Bits;
            for (int i = 0; i < len; i++)
            {
                int k = lm[buf[i]] | (i + 1 < len ? lm[buf[i + 1]] << 8 : 0);
                if ((bits[k >> 6] & (1UL << (k & 63))) == 0) continue;
                foreach (int e in ix.ByKey[k])
                {
                    byte[] lit = ix.Lit[e]; int step = ix.Step[e]; bool nocase = ix.NoCase[e]; int n = lit.Length * step;
                    if (i + n > len) continue;
                    bool ok = true;
                    for (int j = 0; j < lit.Length && ok; j++)
                    {
                        byte x = buf[i + j * step]; if (nocase) x = lm[x];
                        if (x != lit[j] || (step == 2 && buf[i + j * 2 + 1] != 0)) ok = false;
                    }
                    if (!ok) continue;
                    var l = occ[e] ?? (occ[e] = new List<int>());
                    if (l.Count < RxMaxSpots) l.Add(i);
                }
            }
            return occ;
        }
        public bool UseShortLiterals = true;   // tests: false = every such regex over the whole file, as before
        // Tests: the anchor-less regexes whose "matches somewhere in buf" differs between the whole-file search and RunAlways.
        public List<string> ShortLiteralMismatches(byte[] buf)
        {
            var bad = new List<string>(); int len = buf.Length; var rt = new RxText(buf, len);
            foreach (StrDef s in regexAlways)
            {
                if (s.RxShort == null) continue;
                var a = new Dictionary<StrDef, List<int>>(); var b = new Dictionary<StrDef, List<int>>();
                RunRegex(s, buf, len, a, rt); RunAlways(s, buf, len, b, rt);
                if (a.ContainsKey(s) != b.ContainsKey(s)) bad.Add(s.Rx.ToString());
            }
            return bad;
        }
        public int ShortLiteralRegexCount { get { int n = 0; foreach (StrDef s in regexAlways) if (s.RxShort != null) n++; return n; } }
        // Where lit turns up (step 2: as UTF-16 text, each character followed by a 0 byte), at most RxMaxSpots places.
        static void FindShort(byte[] lit, int step, byte[] buf, int len, bool nocase, List<int> spots)
        {
            int n = lit.Length * step; if (n == 0) return; byte b0 = lit[0];
            for (int i = 0; i + n <= len; i++)
            {
                if ((nocase ? lowerMap[buf[i]] : buf[i]) != b0) continue;
                bool ok = true;
                for (int j = 0; j < lit.Length && ok; j++)
                {
                    byte x = buf[i + j * step]; if (nocase) x = lowerMap[x];
                    if (x != lit[j] || (step == 2 && buf[i + j * 2 + 1] != 0)) ok = false;
                }
                if (ok) { spots.Add(i); if (spots.Count >= RxMaxSpots) return; }
            }
        }
        // 5.28.9 (#59): ascii, wide0, wide1 = which readings to search (a reading that cannot hold a match is left out).
        void RunRegex(StrDef s, byte[] buf, int len, Dictionary<StrDef, List<int>> found, RxText rt, bool ascii = true, bool wide0 = true, bool wide1 = true)
        {
            try
            {
                if (s.RxAscii && ascii)
                {
                    string text = rt.Ascii; int n = 0; Regex rx = text.Length > 1000000 ? s.RxBig : s.Rx;
                    for (Match m = rx.Match(text); m.Success && n < 1000; m = m.NextMatch(), n++)
                    { if (!s.FullWord || WordBounded(buf, len, m.Index, m.Index + m.Length)) AddHit(found, s, m.Index); }
                }
                if (s.RxWide)
                {
                    for (int align = 0; align < 2; align++)
                    {
                        if (len - align < 2 || !(align == 0 ? wide0 : wide1)) continue;
                        string text = rt.Wide(align); int n = 0; Regex rx = text.Length > 1000000 ? s.RxBig : s.Rx;
                        for (Match m = rx.Match(text); m.Success && n < 1000; m = m.NextMatch(), n++) AddHit(found, s, align + m.Index * 2);
                    }
                }
            }
            catch (RegexMatchTimeoutException) { tCut = true; NoteTimeout("full " + s.Rx); }
            finally { ReleaseText(s.Rx, len); ReleaseText(s.RxBig, len); }   // 5.28.6 (#35)
        }
    }

    internal static class MemNative
    {
        [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
        internal struct MBI { public IntPtr BaseAddress; public IntPtr AllocationBase; public uint AllocationProtect; public IntPtr RegionSize; public uint State; public uint Protect; public uint Type; }
        [System.Runtime.InteropServices.DllImport("kernel32.dll")] internal static extern IntPtr OpenProcess(int access, bool inherit, int pid);
        [System.Runtime.InteropServices.DllImport("kernel32.dll")] internal static extern bool CloseHandle(IntPtr h);
        [System.Runtime.InteropServices.DllImport("kernel32.dll")] internal static extern IntPtr VirtualQueryEx(IntPtr h, IntPtr addr, out MBI info, IntPtr size);
        [System.Runtime.InteropServices.DllImport("kernel32.dll")] internal static extern bool ReadProcessMemory(IntPtr h, IntPtr addr, byte[] buf, IntPtr size, out IntPtr read);
        // Everything below works with PROCESS_QUERY_LIMITED_INFORMATION (0x1000).
        internal const long NotProtected = 0xFFFFFFFE;   // PROTECTION_LEVEL_NONE
        [System.Runtime.InteropServices.DllImport("kernel32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)] static extern bool QueryFullProcessImageNameW(IntPtr h, int f, StringBuilder s, ref int n);
        [System.Runtime.InteropServices.DllImport("kernel32.dll")] static extern bool GetProcessInformation(IntPtr h, int cls, out uint info, int size);
        [System.Runtime.InteropServices.DllImport("advapi32.dll")] static extern bool OpenProcessToken(IntPtr h, int access, out IntPtr token);
        internal static string ImagePath(IntPtr h) { var s = new StringBuilder(1024); int n = s.Capacity; return QueryFullProcessImageNameW(h, 0, s, ref n) ? s.ToString() : ""; }
        internal static string ImagePath(int pid) { IntPtr h = OpenProcess(0x1000, false, pid); if (h == IntPtr.Zero) return ""; try { return ImagePath(h); } finally { CloseHandle(h); } }
        // Windows' own number for the protection of a program (ProcessProtectionLevelInfo = 7); -1 = no answer.
        internal static long Protection(IntPtr h) { uint v; return GetProcessInformation(h, 7, out v, 4) ? (long)v : -1; }
        internal static string Owner(IntPtr h)
        {
            IntPtr t; if (!OpenProcessToken(h, 0x0008, out t)) return "";   // TOKEN_QUERY
            try { using (var id = new System.Security.Principal.WindowsIdentity(t)) return id.User == null ? "" : id.User.Value; }
            catch (Exception) { return ""; }
            finally { CloseHandle(t); }
        }
        internal static string Self() { using (var id = System.Security.Principal.WindowsIdentity.GetCurrent()) return id.User == null ? "" : id.User.Value; }
    }
}
