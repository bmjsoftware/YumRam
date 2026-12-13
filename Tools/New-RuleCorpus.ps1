#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
  5.28.9 (GitHub #59): makes a folder of made-up test files that hold the threat database's OWN strings, so that
  Tools\Compare-ScanEngines.ps1 sees thousands of rule matches instead of the handful a clean PC gives. Every file is
  filler (text, program-like bytes, zero runs) with the strings of several rules put in at random places: text strings
  as written, in other letter case and as UTF-16; hex strings with their unknown bytes and jumps filled at random; the
  literal pieces of regex strings; half of the files start like a Windows program ("MZ"). Nothing here runs: the files
  are only data for the comparison (a scanner will flag many of them - delete the folder afterwards).
  The folder must be outside a Full scan's folders (Program Files, Program Files (x86), ProgramData and the user
  folder): QA's timed Full scan of 13 December 2026 counted about 4,800 finds in a corpus left in the user's Temp
  folder. The default is C:\YUMRAM-testdata\rule-corpus; a folder inside those is refused.
  Usage: Tools\New-RuleCorpus.ps1 [-Out <empty folder>] [-Files 3000] [-Seed 59]
  Then:  Tools\Compare-ScanEngines.ps1 -Folder <that folder> -AllRules
#>
param([string]$Out='C:\YUMRAM-testdata\rule-corpus',[int]$Files=3000,[int]$Seed=59,[int]$RulesPerFile=8)
$ErrorActionPreference='Stop'
$Out=[IO.Path]::GetFullPath($Out)
foreach($scope in @($env:USERPROFILE,$env:ProgramFiles,${env:ProgramFiles(x86)},$env:ProgramW6432,$env:ProgramData)){
    if(-not $scope){ continue }
    $s=[IO.Path]::GetFullPath($scope).TrimEnd('\')+'\'
    if(($Out.TrimEnd('\')+'\').StartsWith($s,[StringComparison]::OrdinalIgnoreCase)){ throw "The folder $Out is inside $scope, which a Full scan checks: its made-up finds would show up there. Use a folder such as C:\YUMRAM-testdata\rule-corpus." }
}
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
if([IO.Directory]::Exists($Out) -and @([IO.Directory]::GetFileSystemEntries($Out)).Count){ throw "The folder $Out is not empty." }
[void][IO.Directory]::CreateDirectory($Out)
$e=Initialize-YumScanEngine
if(-not ('YumCorpus.Maker' -as [type])){
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Reflection;
using System.Text;
namespace YumCorpus
{
    public static class Maker
    {
        const BindingFlags F = BindingFlags.Instance | BindingFlags.NonPublic | BindingFlags.Public;
        static object Get(object o, string n) { var t = o.GetType(); var f = t.GetField(n, F); if (f != null) return f.GetValue(o); return t.GetProperty(n, F).GetValue(o, null); }
        // For each rule, a list of byte pieces that match (or nearly match) its strings.
        public static List<List<byte[]>> Pieces(object engine, int seed)
        {
            var rnd = new Random(seed); var all = new List<List<byte[]>>();
            foreach (object r in (System.Collections.IEnumerable)Get(engine, "rules"))
            {
                var mine = new List<byte[]>();
                foreach (object s in (System.Collections.IEnumerable)Get(r, "Strings"))
                {
                    int kind = (int)Get(s, "Kind");
                    if (kind == 1)
                    {
                        var sets = Get(s, "RxLitSets") as System.Collections.IEnumerable; bool wide = (bool)Get(s, "RxWide");
                        if (sets == null) continue;
                        var sb = new List<byte>();
                        foreach (object ls in sets)
                        {
                            var lits = (List<byte[]>)Get(ls, "L"); byte[] lit = lits[rnd.Next(lits.Count)];
                            foreach (byte b in lit) { byte x = rnd.Next(3) == 0 && b >= 'a' && b <= 'z' ? (byte)(b - 32) : b; sb.Add(x); if (wide) sb.Add(0); }
                            sb.Add((byte)' '); if (wide) sb.Add(0);
                        }
                        mine.Add(sb.ToArray());
                        continue;
                    }
                    foreach (object v in (System.Collections.IEnumerable)Get(s, "Variants"))
                    {
                        bool nocase = (bool)Get(v, "NoCase"); var bytes = new List<byte>();
                        foreach (object g in (System.Collections.IEnumerable)Get(v, "Segs"))
                        {
                            int min = (int)Get(g, "MinGap"), max = (int)Get(g, "MaxGap");
                            int gap = max == int.MaxValue ? min + rnd.Next(64) : min + rnd.Next(Math.Min(max - min, 64) + 1);
                            if (bytes.Count > 0) for (int i = 0; i < gap; i++) bytes.Add((byte)rnd.Next(256));
                            byte[] b = (byte[])Get(g, "B"), m = (byte[])Get(g, "M");
                            for (int i = 0; i < b.Length; i++)
                            {
                                byte x = (byte)((b[i] & m[i]) | (rnd.Next(256) & ~m[i]));
                                if (nocase && x >= 'a' && x <= 'z' && rnd.Next(2) == 0) x = (byte)(x - 32);
                                bytes.Add(x);
                            }
                        }
                        // Now and then a near miss: one byte changed.
                        if (bytes.Count > 4 && rnd.Next(8) == 0) bytes[rnd.Next(bytes.Count)] ^= 0x01;
                        mine.Add(bytes.ToArray());
                    }
                }
                if (mine.Count > 0) all.Add(mine);
            }
            return all;
        }
        const string Text = " etaoinshrdlucmfwypvbgkETAOIN.,\r\n";
        public static byte[] File(List<List<byte[]>> rules, int seed, int perFile)
        {
            var rnd = new Random(seed); int size = rnd.Next(4) == 0 ? rnd.Next(20000, 300000) : rnd.Next(500, 16000);
            var b = new byte[size];
            int kind = rnd.Next(3);
            for (int i = 0; i < size; i++)
                b[i] = kind == 0 ? (byte)Text[rnd.Next(Text.Length)] : kind == 1 ? (byte)rnd.Next(256) : (rnd.Next(4) == 0 ? (byte)rnd.Next(256) : (byte)0);
            for (int z = rnd.Next(6); z > 0; z--) { int at = rnd.Next(size), n = rnd.Next(4, 700); for (int i = at; i < Math.Min(size, at + n); i++) b[i] = 0; }
            if (rnd.Next(2) == 0 && size > 64) { b[0] = (byte)'M'; b[1] = (byte)'Z'; b[0x3C] = 0x40; }
            for (int k = 0; k < perFile; k++)
            {
                var r = rules[rnd.Next(rules.Count)];
                foreach (byte[] p in r)
                {
                    if (rnd.Next(5) == 0 || p.Length >= size) continue;
                    int at = rnd.Next(size - p.Length); Buffer.BlockCopy(p, 0, b, at, p.Length);
                }
            }
            return b;
        }
    }
}
'@
}
$pieces=[YumCorpus.Maker]::Pieces($e,$Seed)
for($i=0;$i -lt $Files;$i++){
    $sub=Join-Path $Out ('{0:D3}' -f [int][Math]::Floor($i/500)); if(-not [IO.Directory]::Exists($sub)){ [void][IO.Directory]::CreateDirectory($sub) }
    [IO.File]::WriteAllBytes((Join-Path $sub ('t{0:D5}.bin' -f $i)),[YumCorpus.Maker]::File($pieces,$Seed*100000+$i,$RulesPerFile))
}
'{0:N0} test files from {1:N0} rules in {2}' -f $Files,$pieces.Count,$Out
