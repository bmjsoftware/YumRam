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
//   3. Containers      - files inside .zip archives (one level, size-capped).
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
        public Regex Rx; public bool RxWide; public bool RxAscii = true; public byte[] RxAnchor; public bool RxAnchorNoCase;
        public bool FullWord;
    }

    internal class Rule
    {
        public string Name; public string Description = ""; public bool Private; public bool Global;
        public List<StrDef> Strings = new List<StrDef>(); public Node Cond; public int Index;
    }

    internal class Anchor
    {
        public StrDef S; public Variant V; public int Seg; public int Off; public int Len;
    }

    // ------------------------------------------------------------------ condition tree
    internal abstract class Node { public abstract long Eval(Ctx c); }

    internal class Ctx
    {
        public byte[] Buf; public int Len; public long FileSize;
        public Dictionary<StrDef, List<int>> Hits; public Engine E; public Dictionary<Rule, bool> RuleDone = new Dictionary<Rule, bool>();
        public List<int> HitsOf(StrDef s) { List<int> l; return Hits.TryGetValue(s, out l) ? l : null; }
    }

    internal class Num : Node { public long V; public Num(long v) { V = v; } public override long Eval(Ctx c) { return V; } }
    internal class FileSizeN : Node { public override long Eval(Ctx c) { return c.FileSize; } }
    internal class Bin : Node
    {
        public string Op; public Node A, B;
        public override long Eval(Ctx c)
        {
            if (Op == "and") return (A.Eval(c) != 0 && B.Eval(c) != 0) ? 1 : 0;
            if (Op == "or") return (A.Eval(c) != 0 || B.Eval(c) != 0) ? 1 : 0;
            long a = A.Eval(c), b = B.Eval(c);
            switch (Op)
            {
                case "==": return a == b ? 1 : 0; case "!=": return a != b ? 1 : 0;
                case "<": return a < b ? 1 : 0; case ">": return a > b ? 1 : 0;
                case "<=": return a <= b ? 1 : 0; case ">=": return a >= b ? 1 : 0;
                case "+": return a + b; case "-": return a - b; case "*": return a * b;
                case "\\": return b == 0 ? 0 : a / b; case "%": return b == 0 ? 0 : a % b;
                case "&": return a & b; case "|": return a | b; case "^": return a ^ b;
                case "<<": return a << (int)b; case ">>": return a >> (int)b;
            }
            return 0;
        }
    }
    internal class Un : Node
    {
        public string Op; public Node A;
        public override long Eval(Ctx c) { long a = A.Eval(c); if (Op == "not") return a == 0 ? 1 : 0; if (Op == "-") return -a; if (Op == "~") return ~a; return a; }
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
        public override long Eval(Ctx c) { List<int> h = c.HitsOf(S); long i = I == null ? 1 : I.Eval(c); if (h == null || i < 1 || i > h.Count) return -1; return h[(int)i - 1]; }
    }
    internal class ReadInt : Node
    {
        public int Size; public bool Signed; public bool Big; public Node Off;
        public override long Eval(Ctx c)
        {
            long o = Off.Eval(c); if (o < 0 || o + Size > c.Len) return 0;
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
        public override long Eval(Ctx c)
        {
            int total = Set != null ? Set.Count : RuleSet.Count, n = 0;
            if (Set != null) { foreach (StrDef s in Set) { List<int> h = c.HitsOf(s); if (h != null && h.Count > 0) n++; } }
            else { foreach (Rule r in RuleSet) if (c.E.RuleMatches(r, c)) n++; }
            if (Mode == 1) return n >= 1 ? 1 : 0;
            if (Mode == 2) return (n == total && total > 0) ? 1 : 0;
            if (Mode == 3) return n == 0 ? 1 : 0;
            long q = Quant.Eval(c); if (Percent) q = (long)Math.Ceiling(total * q / 100.0);
            return n >= q ? 1 : 0;
        }
    }
    internal class RuleRef : Node { public Rule R; public override long Eval(Ctx c) { return c.E.RuleMatches(R, c) ? 1 : 0; } }

    internal class Unsupported : Exception { public Unsupported(string m) : base(m) { } }

    // ------------------------------------------------------------------ tokenizer and parser
    internal class Tok { public int T; public string S; public byte[] Raw; } // T: 0 ident,1 number,2 string,3 hex,4 regex,5 op,6 end

    internal class Parser
    {
        string src; int p;
        public Parser(string s) { src = s; }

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
                else { while (q < src.Length && char.IsDigit(src[q])) q++; t.S = src.Substring(p, q - p); if (q + 1 < src.Length && (src.Substring(q, 2) == "KB" || src.Substring(q, 2) == "MB")) { t.S += src.Substring(q, 2); q += 2; } }
                p = q; t.T = 1; return t;
            }
            if (IsId(ch) || ch == '$' || ch == '#' || ch == '@' || ch == '!' && p + 1 < src.Length && (IsId(src[p + 1])))
            {
                int q = p + 1; while (q < src.Length && (IsId(src[q]) || src[q] == '*' || (src[q] == '.' && q + 1 < src.Length && char.IsLetter(src[q + 1])))) q++;
                t.T = 0; t.S = src.Substring(p, q - p); p = q; return t;
            }
            string[] ops = { "==", "!=", "<=", ">=", "<<", ">>", "..", "(", ")", "[", "]", "{", "}", ",", ":", "=", "<", ">", "+", "-", "*", "\\", "%", "&", "|", "^", "~", "!" };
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
                    if (t.T == 5 && t.S == ":") { do { t = Next(false); } while (t.T == 0); }
                    if (t.T != 5 || t.S != "{") throw new Unsupported("expected '{'");
                    ParseBody(r, byName);
                    if (byName.ContainsKey(r.Name)) throw new Unsupported("duplicate rule name");
                    byName[r.Name] = r; rules.Add(r);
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
                try { sd.Rx = new Regex(pat, opt, TimeSpan.FromMilliseconds(250)); } catch (Exception) { throw new Unsupported("regex .NET cannot read"); }
                sd.RxWide = wide; sd.RxAscii = ascii; sd.RxAnchorNoCase = (opt & RegexOptions.IgnoreCase) != 0;
                string lit = LongestLiteral(pat); if (lit.Length >= 4) sd.RxAnchor = Encoding.ASCII.GetBytes(sd.RxAnchorNoCase ? lit.ToLowerInvariant() : lit);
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

        Tok Peek() { if (!haveLa) { la = Next(false); haveLa = true; } return la; }
        Tok Take() { Tok t = Peek(); haveLa = false; return t; }
        bool Is(string s) { Tok t = Peek(); return (t.T == 0 || t.T == 5) && t.S == s; }
        void Expect(string s) { Tok t = Take(); if (t.S != s) throw new Unsupported("expected '" + s + "' in condition"); }

        Node ParseCondition(Rule r, Dictionary<string, StrDef> strings, Dictionary<string, Rule> rules)
        {
            cur = r; curStrings = strings; curRules = rules; haveLa = false;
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
        Node Cmp()
        {
            Node a = BitOr();
            foreach (string op in new[] { "==", "!=", "<=", ">=", "<", ">" })
                if (Is(op)) { Take(); var b = new Bin(); b.Op = op; b.A = a; b.B = BitOr(); return b; }
            if (Is("contains") || Is("icontains") || Is("startswith") || Is("matches")) throw new Unsupported("string operators");
            return a;
        }
        Node BitOr() { Node a = BitXor(); while (Is("|")) { Take(); var b = new Bin(); b.Op = "|"; b.A = a; b.B = BitXor(); a = b; } return a; }
        Node BitXor() { Node a = BitAnd(); while (Is("^")) { Take(); var b = new Bin(); b.Op = "^"; b.A = a; b.B = BitAnd(); a = b; } return a; }
        Node BitAnd() { Node a = Shift(); while (Is("&")) { Take(); var b = new Bin(); b.Op = "&"; b.A = a; b.B = Shift(); a = b; } return a; }
        Node Shift() { Node a = Add(); while (Is("<<") || Is(">>")) { string op = Take().S; var b = new Bin(); b.Op = op; b.A = a; b.B = Add(); a = b; } return a; }
        Node Add() { Node a = Mul(); while (Is("+") || Is("-")) { string op = Take().S; var b = new Bin(); b.Op = op; b.A = a; b.B = Mul(); a = b; } return a; }
        Node Mul() { Node a = Unary(); while (Is("*") || Is("\\") || Is("%")) { string op = Take().S; var b = new Bin(); b.Op = op; b.A = a; b.B = Unary(); a = b; } return a; }
        Node Unary() { if (Is("-") || Is("~")) { string op = Take().S; var u = new Un(); u.Op = op; u.A = Unary(); return u; } return OfOrPrimary(); }

        Node OfOrPrimary()
        {
            int mode = -1; Node quant = null;
            if (Is("any")) { Take(); mode = 1; } else if (Is("all")) { Take(); mode = 2; } else if (Is("none")) { Take(); mode = 3; }
            else quant = Primary();
            bool percent = false;
            if (quant != null && Is("%")) { Take(); percent = true; }
            if (mode >= 0 || Is("of"))
            {
                if (!Is("of")) throw new Unsupported("expected 'of'");
                Take();
                var of = new OfN(); of.Mode = mode < 0 ? 0 : mode; of.Quant = quant; of.Percent = percent;
                if (Is("them")) { Take(); of.Set = new List<StrDef>(cur.Strings); }
                else
                {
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
                }
                if (Is("in") || Is("at")) throw new Unsupported("'of' with range");
                if ((of.Set == null || of.Set.Count == 0) && of.RuleSet == null) throw new Unsupported("empty set");
                return of;
            }
            if (percent) throw new Unsupported("stray %");
            return quant;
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

        StrDef One(string id) { StrDef s; if (curStrings.TryGetValue(id, out s)) return s; throw new Unsupported("unknown string " + id); }

        Node Primary()
        {
            Tok t = Take();
            if (t.T == 1) return new Num(ParseNum(t.S));
            if (t.T == 5 && t.S == "(") { Node n = Or(); Expect(")"); return n; }
            if (t.T != 0) throw new Unsupported("unexpected '" + t.S + "'");
            string s = t.S;
            if (s == "true") return new Num(1); if (s == "false") return new Num(0);
            if (s == "filesize") return new FileSizeN();
            if (s == "for" || s == "entrypoint" || s.Contains(".")) throw new Unsupported("'" + s + "' (modules, loops) not supported yet");
            if (s.StartsWith("$"))
            {
                var r = new StrRef(); r.S = One(s);
                if (Is("at")) { Take(); r.At = Unary(); }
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
            Rule rr; if (curRules.TryGetValue(s, out rr)) { var n = new RuleRef(); n.R = rr; return n; }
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
    public class Engine
    {
        List<Rule> rules = new List<Rule>();
        Dictionary<uint, List<Anchor>> exact = new Dictionary<uint, List<Anchor>>(), folded = new Dictionary<uint, List<Anchor>>();
        bool[] exactPre = new bool[65536], foldedPre = new bool[65536];
        List<Anchor> shortAnchors = new List<Anchor>();   // literal pieces of 2-3 bytes (checked with IndexOf)
        List<StrDef> regexAlways = new List<StrDef>();
        HashSet<string> sha256 = new HashSet<string>(StringComparer.OrdinalIgnoreCase), sha1 = new HashSet<string>(StringComparer.OrdinalIgnoreCase), md5 = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        Dictionary<string, string> hashName = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        public LoadReport Report = new LoadReport();
        public int MaxReadBytes = 64 * 1024 * 1024;
        public int MaxArchiveEntryBytes = 32 * 1024 * 1024;
        public int MaxArchiveEntries = 2000;
        public int RuleCount { get { return rules.Count; } }
        public int HashCount { get { return sha256.Count + sha1.Count + md5.Count; } }

        static readonly byte[] lowerMap = BuildLower();
        static byte[] BuildLower() { var m = new byte[256]; for (int i = 0; i < 256; i++) m[i] = (byte)((i >= 'A' && i <= 'Z') ? i + 32 : i); return m; }
        internal static byte[] Lower(byte[] b) { var r = new byte[b.Length]; for (int i = 0; i < b.Length; i++) r[i] = lowerMap[b[i]]; return r; }

        public Engine()
        {
            // Built in: the EICAR anti-virus test file, so every install can prove the engine works.
            LoadRulesText("rule YUMRAM_Test_EICAR { meta: description = \"EICAR anti-virus test file (harmless)\" strings: $a = \"X5O!P%@AP[4\\\\PZX54(P^)7CC)7}$EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*\" condition: $a at 0 and filesize < 256 }", "builtin");
        }

        public void LoadRulesFile(string path) { LoadRulesText(File.ReadAllText(path), path); }

        public void LoadRulesText(string text, string name)
        {
            var parser = new Parser(text); Report.Files++;
            List<Rule> got = parser.ParseFile(Report, name);
            foreach (Rule r in got)
            {
                try { Index(r); r.Index = rules.Count; rules.Add(r); Report.Rules++; }
                catch (Unsupported ex) { Report.Skipped++; if (Report.Problems.Count < 200) Report.Problems.Add(Path.GetFileName(name) + ": " + r.Name + ": " + ex.Message); }
            }
        }

        public void LoadHashFile(string path)
        {
            foreach (string line in File.ReadLines(path))
            {
                string l = line.Trim(); if (l.Length == 0 || l[0] == '#') continue;
                string[] parts = l.Split(':'); string h = parts[0]; string n = parts.Length >= 3 ? parts[2] : "Malware.Hash";
                if (h.Length == 64) sha256.Add(h); else if (h.Length == 40) sha1.Add(h); else if (h.Length == 32) md5.Add(h); else continue;
                hashName[h] = n; Report.Hashes++;
            }
        }

        void Index(Rule r)
        {
            foreach (StrDef s in r.Strings)
            {
                if (s.Kind == 1)
                {
                    if (s.RxAnchor == null) { regexAlways.Add(s); continue; }
                    if (s.RxAscii) AddAnchor(s, null, 0, 0, s.RxAnchor, s.RxAnchorNoCase);
                    if (s.RxWide) AddAnchor(s, null, 0, 0, new byte[] { s.RxAnchor[0], 0, s.RxAnchor[1], 0 }, s.RxAnchorNoCase);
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
            l.Add(a); pre[k & 0xFFFF] = true;
        }

        // ------------------------------------------------ scanning
        public List<ScanHit> ScanFile(string path)
        {
            var hits = new List<ScanHit>();
            FileInfo fi = new FileInfo(path);
            if (!fi.Exists) return hits;
            byte[] buf; int len; string h256 = null, h1 = null, h5 = null;
            using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 1 << 16, FileOptions.SequentialScan))
            {
                len = (int)Math.Min(fs.Length, (long)MaxReadBytes); buf = new byte[len];
                using (var s256 = new SHA256CryptoServiceProvider())
                using (var s1 = new SHA1CryptoServiceProvider())
                using (var m5 = new MD5CryptoServiceProvider())
                {
                    bool w1 = sha1.Count > 0, w5 = md5.Count > 0;
                    var chunk = new byte[1 << 20]; int read; long pos = 0;
                    while ((read = fs.Read(chunk, 0, chunk.Length)) > 0)
                    {
                        if (pos < len) Buffer.BlockCopy(chunk, 0, buf, (int)pos, (int)Math.Min(read, len - pos));
                        s256.TransformBlock(chunk, 0, read, null, 0); if (w1) s1.TransformBlock(chunk, 0, read, null, 0); if (w5) m5.TransformBlock(chunk, 0, read, null, 0);
                        pos += read;
                    }
                    s256.TransformFinalBlock(new byte[0], 0, 0); h256 = Hex(s256.Hash);
                    if (w1) { s1.TransformFinalBlock(new byte[0], 0, 0); h1 = Hex(s1.Hash); }
                    if (w5) { m5.TransformFinalBlock(new byte[0], 0, 0); h5 = Hex(m5.Hash); }
                }
            }
            string hn = null;
            if (sha256.Contains(h256)) hn = hashName[h256]; else if (h1 != null && sha1.Contains(h1)) hn = hashName[h1]; else if (h5 != null && md5.Contains(h5)) hn = hashName[h5];
            if (hn != null) { var hh = new ScanHit(); hh.Path = path; hh.Threat = hn; hh.Layer = "hash"; hh.Detail = "SHA-256 " + h256; hits.Add(hh); return hits; }
            ScanBuffer(path, buf, len, fi.Length, hits);
            if (hits.Count == 0 && len > 4 && buf[0] == 'P' && buf[1] == 'K' && buf[2] == 3 && buf[3] == 4 && fi.Length <= MaxReadBytes) ScanZip(path, buf, len, hits);
            return hits;
        }

        // Folder / drive scan with live progress for YUMRAM's page: Shared is the page's synchronized hashtable
        // (Files, Current, Phase, Cancel, Found = synchronized ArrayList). Junctions and links are not followed.
        public long MaxFileBytes = 200L * 1024 * 1024;
        public int Errors, Skipped;
        public void ScanTree(string[] targets, System.Collections.Hashtable shared, string[] excludeDirs)
        {
            var found = shared["Found"] as System.Collections.IList; int files = 0; Errors = 0; Skipped = 0;
            var excl = new List<string>(); foreach (string x in excludeDirs ?? new string[0]) if (!string.IsNullOrEmpty(x)) excl.Add(x.TrimEnd('\\').ToLowerInvariant());
            shared["Phase"] = "Scanning";
            var stack = new Stack<string>();
            Func<bool> cancelled = delegate () { object c = shared["Cancel"]; return c is bool && (bool)c; };
            Action<string> one = delegate (string f)
            {
                shared["Current"] = f;
                try
                {
                    var fi = new FileInfo(f);
                    if (fi.Length > MaxFileBytes || fi.Length == 0) { Skipped++; }
                    else foreach (ScanHit h in ScanFile(f)) { if (found != null) lock (found.SyncRoot) found.Add(h); }
                }
                catch (Exception) { Errors++; }
                files++; shared["Files"] = files;
            };
            for (int i = targets.Length - 1; i >= 0; i--)
            {
                string t = targets[i];
                if (File.Exists(t)) one(t); else if (Directory.Exists(t)) stack.Push(t);
            }
            while (stack.Count > 0 && !cancelled())
            {
                string d = stack.Pop();
                if (excl.Contains(d.TrimEnd('\\').ToLowerInvariant())) continue;
                try
                {
                    foreach (string f in Directory.EnumerateFiles(d)) { if (cancelled()) break; one(f); }
                    var subs = new List<string>(Directory.EnumerateDirectories(d)); subs.Reverse();
                    foreach (string s in subs)
                    {
                        try { if ((File.GetAttributes(s) & FileAttributes.ReparsePoint) != 0) continue; } catch (Exception) { continue; }
                        stack.Push(s);
                    }
                }
                catch (Exception) { Errors++; }
            }
        }

        public List<ScanHit> ScanBytes(string name, byte[] buf) { var hits = new List<ScanHit>(); ScanBuffer(name, buf, buf.Length, buf.Length, hits); return hits; }

        public string Sha256Of(byte[] b) { using (var s = new SHA256CryptoServiceProvider()) return Hex(s.ComputeHash(b)); }

        void ScanZip(string path, byte[] buf, int len, List<ScanHit> hits)
        {
            try
            {
                using (var ms = new MemoryStream(buf, 0, len, false))
                using (var za = new ZipArchive(ms, ZipArchiveMode.Read))
                {
                    int n = 0;
                    foreach (ZipArchiveEntry e in za.Entries)
                    {
                        if (++n > MaxArchiveEntries) break;
                        if (e.Length <= 0 || e.Length > MaxArchiveEntryBytes) continue;
                        byte[] inner = new byte[e.Length];
                        using (var es = e.Open()) { int off = 0, r; while (off < inner.Length && (r = es.Read(inner, off, inner.Length - off)) > 0) off += r; }
                        string name = path + ">" + e.FullName; string ih = Sha256Of(inner);
                        if (sha256.Contains(ih)) { var hh = new ScanHit(); hh.Path = name; hh.Threat = hashName[ih]; hh.Layer = "hash"; hh.Detail = "SHA-256 " + ih; hits.Add(hh); continue; }
                        ScanBuffer(name, inner, inner.Length, inner.Length, hits);
                    }
                }
            }
            catch (Exception) { }   // encrypted or damaged archive: nothing to say
        }

        static string Hex(byte[] b) { var sb = new StringBuilder(b.Length * 2); foreach (byte x in b) sb.Append(x.ToString("x2")); return sb.ToString(); }

        void ScanBuffer(string name, byte[] buf, int len, long fileSize, List<ScanHit> hits)
        {
            var found = new Dictionary<StrDef, List<int>>();
            var rxCandidates = new HashSet<StrDef>();
            bool anyFolded = folded.Count > 0;
            for (int i = 0; i + 3 < len; i++)
            {
                int k16 = buf[i] | buf[i + 1] << 8;
                if (exactPre[k16])
                {
                    uint k = (uint)(k16 | buf[i + 2] << 16 | buf[i + 3] << 24); List<Anchor> l;
                    if (exact.TryGetValue(k, out l)) foreach (Anchor a in l) Verify(a, buf, len, i, found, rxCandidates);
                }
                if (anyFolded)
                {
                    int f16 = lowerMap[buf[i]] | lowerMap[buf[i + 1]] << 8;
                    if (foldedPre[f16])
                    {
                        uint k = (uint)(f16 | lowerMap[buf[i + 2]] << 16 | lowerMap[buf[i + 3]] << 24); List<Anchor> l;
                        if (folded.TryGetValue(k, out l)) foreach (Anchor a in l) Verify(a, buf, len, i, found, rxCandidates);
                    }
                }
            }
            foreach (Anchor a in shortAnchors) ScanShort(a, buf, len, found);
            foreach (StrDef s in rxCandidates) RunRegex(s, buf, len, found);
            if (len <= 4 * 1024 * 1024) foreach (StrDef s in regexAlways) RunRegex(s, buf, len, found);
            var ctx = new Ctx(); ctx.Buf = buf; ctx.Len = len; ctx.FileSize = fileSize; ctx.Hits = found; ctx.E = this;
            foreach (Rule r in rules)
            {
                if (r.Private) continue;
                bool need = r.Strings.Count == 0; foreach (StrDef s in r.Strings) if (found.ContainsKey(s)) { need = true; break; }
                if (!need && !CondCanBeTrueWithoutStrings(r)) continue;
                bool ok; try { ok = RuleMatches(r, ctx); } catch (Exception) { ok = false; }
                if (ok) { var h = new ScanHit(); h.Path = name; h.Threat = r.Name; h.Layer = "rule"; h.Detail = r.Description; hits.Add(h); }
            }
        }

        // "not $a" style rules can match with no string found; they are rare and are evaluated anyway.
        static bool CondCanBeTrueWithoutStrings(Rule r) { return r.Strings.Count == 0 || r.Cond is Un || HasNot(r.Cond); }
        static bool HasNot(Node n)
        {
            if (n is Un) return ((Un)n).Op == "not" || HasNot(((Un)n).A);
            Bin b = n as Bin; if (b != null) return HasNot(b.A) || HasNot(b.B);
            OfN o = n as OfN; if (o != null) return o.Mode == 3;
            return false;
        }

        internal bool RuleMatches(Rule r, Ctx c)
        {
            bool v; if (c.RuleDone.TryGetValue(r, out v)) return v;
            c.RuleDone[r] = false;   // a rule that refers to itself is false
            v = r.Cond.Eval(c) != 0; c.RuleDone[r] = v; return v;
        }

        static void AddHit(Dictionary<StrDef, List<int>> found, StrDef s, int off)
        {
            List<int> l; if (!found.TryGetValue(s, out l)) { l = new List<int>(); found[s] = l; }
            if (l.Count < 1000 && !l.Contains(off)) l.Add(off);
        }

        void Verify(Anchor a, byte[] buf, int len, int pos, Dictionary<StrDef, List<int>> found, HashSet<StrDef> rx)
        {
            if (a.V == null) { rx.Add(a.S); return; }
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

        void ScanShort(Anchor a, byte[] buf, int len, Dictionary<StrDef, List<int>> found)
        {
            Seg seg = a.V.Segs[a.Seg]; byte b0 = seg.B[a.Off]; int n = 0;
            for (int i = 0; i + a.Len <= len; i++)
            {
                byte c0 = a.V.NoCase ? lowerMap[buf[i]] : buf[i]; if (c0 != b0) continue;
                int segStart = i - a.Off; if (segStart < 0) continue;
                if (!SegAt(seg, buf, segStart, a.V.NoCase)) continue;
                int first = MatchBack(a.V, a.Seg - 1, buf, segStart); if (first < 0) continue;
                if (!MatchForward(a.V, a.Seg + 1, buf, len, segStart + seg.B.Length)) continue;
                if (a.V.FullWord && !WordBounded(buf, len, first, segStart + seg.B.Length)) continue;
                AddHit(found, a.S, first); if (++n >= 1000) break;
            }
        }

        static readonly Encoding latin1 = Encoding.GetEncoding(28591);
        void RunRegex(StrDef s, byte[] buf, int len, Dictionary<StrDef, List<int>> found)
        {
            try
            {
                if (s.RxAscii)
                {
                    string text = latin1.GetString(buf, 0, len); int n = 0;
                    for (Match m = s.Rx.Match(text); m.Success && n < 1000; m = m.NextMatch(), n++)
                    { if (!s.FullWord || WordBounded(buf, len, m.Index, m.Index + m.Length)) AddHit(found, s, m.Index); }
                }
                if (s.RxWide)
                {
                    for (int align = 0; align < 2; align++)
                    {
                        if (len - align < 2) continue;
                        string text = Encoding.Unicode.GetString(buf, align, (len - align) & ~1); int n = 0;
                        for (Match m = s.Rx.Match(text); m.Success && n < 1000; m = m.NextMatch(), n++) AddHit(found, s, align + m.Index * 2);
                    }
                }
            }
            catch (RegexMatchTimeoutException) { }
        }
    }
}
