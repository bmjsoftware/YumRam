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
}
