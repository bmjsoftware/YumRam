// Copyright (C) 2026 BMJ Software
// YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
// 5.28.4 (GitHub #17): safe extraction of YUMRAM's own release zip, shared by YUMRAM-Setup.exe, YUMRAM.exe (updater)
// and Core\Updates.ps1. Every entry is checked BEFORE anything is written: no rooted / drive / UNC / device paths, no
// "..", no alternate data streams (":"), no reserved DOS names (CON, NUL, COM1...), no invalid or control characters,
// no names ending in a dot or space, no duplicates (case-insensitive), no file/folder clashes; limits on the number of
// files, sizes, compression ratio, depth and path length. Extraction goes into a fresh, empty folder that is not a link
// (reparse point), and every destination is checked against the folder WITH a trailing separator - so
// "...\YUMRAM-backup\x" can never pass as being inside "...\YUMRAM".
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;

namespace YumZip
{
    public static class SafeZip
    {
        public const int MaxEntries = 5000;
        public const long MaxEntryBytes = 300L * 1024 * 1024;
        public const long MaxTotalBytes = 1024L * 1024 * 1024;
        public const int MaxDepth = 16;
        public const int MaxRelativePath = 200;
        public const double MaxRatio = 200.0;
        static readonly string[] Reserved = { "CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9", "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9" };

        // The checked relative path (backslashes), or throws InvalidDataException with the reason.
        public static string CheckEntryName(string fullName)
        {
            if (string.IsNullOrEmpty(fullName)) throw new InvalidDataException("an entry has no name");
            string rel = fullName.Replace('/', '\\');
            if (rel.StartsWith("\\") || (rel.Length > 1 && rel[1] == ':') || rel.StartsWith("\\\\")) throw new InvalidDataException("rooted path: " + fullName);
            if (rel.IndexOf(':') >= 0) throw new InvalidDataException("drive or alternate data stream: " + fullName);
            foreach (char c in rel) if (c < 32 || c == 127) throw new InvalidDataException("control character in: " + fullName);
            if (rel.IndexOfAny(Path.GetInvalidPathChars()) >= 0 || rel.IndexOfAny(new[] { '*', '?', '"', '<', '>', '|' }) >= 0) throw new InvalidDataException("invalid character in: " + fullName);
            bool dir = rel.EndsWith("\\"); string trimmed = rel.TrimEnd('\\');
            if (trimmed.Length == 0) throw new InvalidDataException("empty entry name");
            if (trimmed.Length > MaxRelativePath) throw new InvalidDataException("path too long: " + fullName);
            string[] parts = trimmed.Split('\\');
            if (parts.Length > MaxDepth) throw new InvalidDataException("folders nested too deep: " + fullName);
            foreach (string p in parts)
            {
                if (p.Length == 0 || p == "." || p == "..") throw new InvalidDataException("empty, . or .. folder in: " + fullName);
                if (p.EndsWith(".") || p.EndsWith(" ") || p.StartsWith(" ")) throw new InvalidDataException("name ending in a dot or space: " + fullName);
                string stem = p; int dot = stem.IndexOf('.'); if (dot >= 0) stem = stem.Substring(0, dot);
                foreach (string r in Reserved) if (string.Equals(stem.TrimEnd(), r, StringComparison.OrdinalIgnoreCase)) throw new InvalidDataException("reserved device name: " + fullName);
            }
            return dir ? trimmed + "\\" : trimmed;
        }

        // Checks every entry and the limits; returns the checked relative paths (files only), in archive order.
        public static List<KeyValuePair<ZipArchiveEntry, string>> CheckArchive(ZipArchive z)
        {
            if (z.Entries.Count > MaxEntries) throw new InvalidDataException("too many files in the package (" + z.Entries.Count + ")");
            var files = new List<KeyValuePair<ZipArchiveEntry, string>>();
            var names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var dirs = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            long total = 0;
            foreach (var e in z.Entries)
            {
                string rel = CheckEntryName(e.FullName);
                if (rel.EndsWith("\\")) { dirs.Add(rel.TrimEnd('\\')); continue; }
                if (!names.Add(rel)) throw new InvalidDataException("the same file is in the package twice: " + e.FullName);
                if (e.Length < 0 || e.Length > MaxEntryBytes) throw new InvalidDataException("a file is too large: " + e.FullName);
                if (e.Length > 1024 * 1024 && e.CompressedLength > 0 && (double)e.Length / e.CompressedLength > MaxRatio) throw new InvalidDataException("a file is compressed suspiciously far (" + e.FullName + ")");
                total += e.Length; if (total > MaxTotalBytes) throw new InvalidDataException("the package unpacks to more than 1 GB");
                string parent = Path.GetDirectoryName(rel);
                while (!string.IsNullOrEmpty(parent)) { dirs.Add(parent); parent = Path.GetDirectoryName(parent); }
                files.Add(new KeyValuePair<ZipArchiveEntry, string>(e, rel));
            }
            foreach (var f in files) if (dirs.Contains(f.Value)) throw new InvalidDataException("a file and a folder share the name: " + f.Value);
            return files;
        }

        // True when the path or any folder above it (up to and including stopAt) is a link / junction / reparse point.
        public static bool HasReparsePoint(string path, string stopAt)
        {
            string p = Path.GetFullPath(path).TrimEnd('\\'), stop = Path.GetFullPath(stopAt).TrimEnd('\\');
            while (!string.IsNullOrEmpty(p))
            {
                if (Directory.Exists(p) || File.Exists(p)) { if ((File.GetAttributes(p) & FileAttributes.ReparsePoint) != 0) return true; }
                if (string.Equals(p, stop, StringComparison.OrdinalIgnoreCase)) break;
                string up = Path.GetDirectoryName(p); if (up == null || up.Length >= p.Length) break; p = up;
            }
            return false;
        }

        public static bool IsInside(string root, string path)
        {
            string r = Path.GetFullPath(root).TrimEnd('\\') + "\\";
            return Path.GetFullPath(path).StartsWith(r, StringComparison.OrdinalIgnoreCase);
        }

        // Extracts into a NEW folder (it must not exist yet). Nothing is written when any entry fails the checks.
        public static int ExtractToNewFolder(Stream zipStream, string folder)
        {
            using (var z = new ZipArchive(zipStream, ZipArchiveMode.Read))
            {
                var files = CheckArchive(z);
                string root = Path.GetFullPath(folder).TrimEnd('\\');
                if (Directory.Exists(root) || File.Exists(root)) throw new IOException("the unpack folder already exists: " + root);
                string parent = Path.GetDirectoryName(root);
                if (parent != null && HasReparsePoint(parent, Path.GetPathRoot(parent))) throw new IOException("the unpack folder is behind a link: " + root);
                Directory.CreateDirectory(root);
                long written = 0;
                foreach (var f in files)
                {
                    string dest = Path.GetFullPath(Path.Combine(root, f.Value));
                    if (!IsInside(root, dest)) throw new InvalidDataException("outside the unpack folder: " + f.Value);
                    string dir = Path.GetDirectoryName(dest);
                    Directory.CreateDirectory(dir);
                    if (HasReparsePoint(dir, root)) throw new IOException("a link inside the unpack folder: " + dir);
                    using (var src = f.Key.Open())
                    using (var dst = new FileStream(dest, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                    {
                        var buf = new byte[81920]; int n; long mine = 0;
                        while ((n = src.Read(buf, 0, buf.Length)) > 0)
                        {
                            mine += n; written += n;
                            if (mine > f.Key.Length || written > MaxTotalBytes) throw new InvalidDataException("a file unpacks larger than it says: " + f.Value);
                            dst.Write(buf, 0, n);
                        }
                    }
                    try { File.SetLastWriteTime(dest, f.Key.LastWriteTime.DateTime); } catch { }
                }
                return files.Count;
            }
        }

        public static int ExtractToNewFolder(string zipPath, string folder)
        {
            using (var s = new FileStream(zipPath, FileMode.Open, FileAccess.Read, FileShare.Read)) return ExtractToNewFolder(s, folder);
        }
    }

    // 5.29.3: the files YUMRAM itself brings (Launcher\program-files.txt). YUMRAM's program folders have everyday names (Tools,
    // Config, Core...), so in a folder it shares with other things they can hold somebody's own files. Uninstalling, the backup
    // before an update and going back touch only what is on this list. Used by YUMRAM-Setup.exe and YUMRAM.exe.
    public static class ProgramList
    {
        public const string FileName = @"Launcher\program-files.txt";
        public static readonly string[] Top = { "VERSION", "LICENSE", "README.md", "CHANGELOG.md", "YUMRAM.exe" };

        // The lists found in these folders together (a newer one also names what older versions had), or null when there is none.
        public static HashSet<string> Read(params string[] folders)
        {
            HashSet<string> all = null;
            foreach (string folder in folders)
            {
                string[] lines;
                try { string f = Path.Combine(folder, FileName); if (!File.Exists(f)) continue; lines = File.ReadAllLines(f); } catch { continue; }
                foreach (string line in lines)
                {
                    string t = line.Trim(); if (t.Length == 0 || t[0] == '#') continue;
                    try { t = SafeZip.CheckEntryName(t); } catch (InvalidDataException) { continue; }
                    if (all == null) all = new HashSet<string>(Top, StringComparer.OrdinalIgnoreCase);
                    all.Add(t);
                }
            }
            return all;
        }

        // Deletes the listed files in the program folders, then the folders that are empty after that. A folder that is a link is
        // left alone with everything behind it.
        public static void Remove(string root, HashSet<string> files)
        {
            string r = Path.GetFullPath(root).TrimEnd('\\');
            var dirs = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (string rel in files)
            {
                if (rel.IndexOf('\\') < 0) continue;   // the ones at the top are handled one by one
                string f = Path.Combine(r, rel);
                if (!IsLinkBelow(r, Path.GetDirectoryName(f))) { try { if (File.Exists(f)) File.Delete(f); } catch { } }
                for (string d = Path.GetDirectoryName(rel); !string.IsNullOrEmpty(d); d = Path.GetDirectoryName(d)) dirs.Add(d);
            }
            var deepest = new List<string>(dirs); deepest.Sort((a, b) => b.Length.CompareTo(a.Length));
            foreach (string d in deepest) { string p = Path.Combine(r, d); if (!IsLinkBelow(r, p)) { try { if (Directory.Exists(p)) Directory.Delete(p, false); } catch { } } }   // false: only an empty one goes
        }

        // True when the path or a folder between it and root is a link. root itself may be one: that is where YUMRAM is.
        static bool IsLinkBelow(string root, string path)
        {
            for (string p = path; p != null && p.Length > root.Length; p = Path.GetDirectoryName(p))
                try { if (Directory.Exists(p) && (File.GetAttributes(p) & FileAttributes.ReparsePoint) != 0) return true; } catch { return true; }
            return false;
        }
    }

    // 5.29.3 (Q-088): copying program files so that a power cut half-way is noticed. A small file in the YUMRAM folder says
    // "not finished" from before the first file is copied until after the last one. YUMRAM.exe sees it at the next start and
    // puts the kept previous version (.previous) back. Used by YUMRAM-Setup.exe and YUMRAM.exe.
    public static class ProgramCopy
    {
        public const string MarkName = "update-unfinished.txt";

        // The file stays open while files are copied, so a YUMRAM started meanwhile can tell "still copying" from "stopped".
        public static FileStream Begin(string dir)
        {
            var f = new FileStream(Path.Combine(dir, MarkName), FileMode.Create, FileAccess.Write, FileShare.None);
            byte[] text = System.Text.Encoding.ASCII.GetBytes("YUMRAM is copying its program files. This file goes away when that is done.\r\n");
            f.Write(text, 0, text.Length); f.Flush(true);
            TakeNote(dir);   // from here the mark tells
            return f;
        }

        // 5.29.3 (D-048, D-065): the updater was ended after the old YUMRAM had closed and before it copied anything: nothing opened
        // again, and nobody said why. The updater leaves this note first; the installed YUMRAM (5.28.6 or newer) shows it once at its
        // next start and deletes it. Its only purpose is telling the person. A note that is already there is never touched.
        public const string NoteName = "config-reset-notice.txt";
        const string NoteStart = "The last update didn't finish.";   // Core\Config.ps1 knows this sentence too
        public static void LeaveNote(string dir)
        {
            try
            {
                // WORDS-UNTOLD-CASES-QA, part C. 400 characters at most: that is what 5.29.0 shows.
                byte[] text = System.Text.Encoding.UTF8.GetBytes(NoteStart + " You still have the version you had before, and your settings are unchanged. You can try the update again. If it breaks off again, look in Windows Security, under \"Protection history\", and tell us the name it shows. Please leave Windows Security on and don't press Allow.");
                using (var f = new FileStream(Path.Combine(dir, NoteName), FileMode.CreateNew, FileAccess.Write, FileShare.None)) { f.Write(text, 0, text.Length); f.Flush(true); }
            }
            catch { }   // there is a note already, or the folder can't be written: the update goes on
        }
        public static void TakeNote(string dir)
        {
            try { string n = Path.Combine(dir, NoteName); if (File.Exists(n) && File.ReadAllText(n).StartsWith(NoteStart, StringComparison.Ordinal)) File.Delete(n); } catch { }
        }
        public static void End(FileStream mark) { string p = mark.Name; mark.Dispose(); File.Delete(p); }

        // VERSION goes last, so the version number is never newer than the files. YUMRAM.exe goes first when a newer version
        // is put in (it knows this file) and at the very end when an older one is put back (it may not know it).
        public static List<string> Order(IEnumerable<string> files, string root, bool goingBack)
        {
            string exe = Path.Combine(root, "YUMRAM.exe"), version = Path.Combine(root, "VERSION");
            var rest = new List<string>(); string e = null, v = null;
            foreach (string f in files)
            {
                if (string.Equals(f, exe, StringComparison.OrdinalIgnoreCase)) e = f;
                else if (string.Equals(f, version, StringComparison.OrdinalIgnoreCase)) v = f;
                else rest.Add(f);
            }
            if (e != null && !goingBack) rest.Insert(0, e);
            if (v != null) rest.Add(v);
            if (e != null && goingBack) rest.Add(e);
            return rest;
        }

        // Copies one file and has Windows write it to the drive now. replaceExe: YUMRAM.exe may be running - it can't be
        // overwritten, but it can be renamed; the new one is complete before it takes the name.
        public static void Put(string from, string dest, bool replaceExe)
        {
            if (!replaceExe || !File.Exists(dest)) { File.Copy(from, dest, true); ToDrive(dest); return; }
            string fresh = dest + ".new", old = dest + ".old";
            try
            {
                File.Copy(from, fresh, true); ToDrive(fresh);
                try { if (File.Exists(old)) File.Delete(old); } catch { }
                File.Move(dest, old);
                try { File.Move(fresh, dest); } catch { File.Move(old, dest); throw; }
            }
            finally { try { if (File.Exists(fresh)) File.Delete(fresh); } catch { } }
        }
        static void ToDrive(string file) { try { using (var f = new FileStream(file, FileMode.Open, FileAccess.Write, FileShare.ReadWrite)) f.Flush(true); } catch { } }
    }
}
