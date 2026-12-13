# Scan speed (GitHub #11)

How fast YUMRAM's virus scanner is, how to measure it on any PC, and what was found and fixed by measuring.

## How to measure

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File Tools\Measure-ScanSpeed.ps1 -Out scan-speed.md
```

- Read only: it scans, it never moves anything.
- Default folders: `Windows\System32` and `Program Files` (every PC has them). They hold 100,000+ files, so an evenly
  spread sample of 4,000 is scanned (sorted by path, every n-th file); `-MaxFiles 0` scans everything (hours on one
  worker), `-Folder` picks other folders.
- Three runs with the same engine and threat database: **1 worker** (how 5.28.3 and earlier scanned: one file at a
  time), **the normal worker count** (5.28.4: up to 8, one core left free), and a **repeat scan** that uses the
  clean-file memory (unchanged clean files are not read again).
- It reports files, seconds, files per second, peak extra memory, files only partly checked, unreadable files and files
  taken from the clean-file memory, checks that all three runs found exactly the same things (exit 1 if not), and
  shows where the pattern-check time went.
- A progress line every 30 seconds; each run's line is written as soon as it finishes.

## Results

On the PC YUMRAM is built on (Windows 11, 4,000-file sample, full threat database of 5,917 rules), 10 December 2026:

| Run | Files | Seconds | Files/s | Peak extra memory | Partly checked | Unreadable | From clean-file memory |
|---|---|---|---|---|---|---|---|
| 1 worker, 5.28.3 engine | 4,000 | 358 | 11 | 1,764 MB | 0 | 11 | 0 |
| 1 worker | 4,000 | 205.7 | 19 | 1,128 MB | 1 | 11 | 0 |
| 8 workers | 4,000 | 43.4 | 92 | 1,154 MB | 0 | 11 | 0 |
| 8 workers, repeat scan | 4,000 | 15.9 | 251 | 42 MB | 0 | 11 | 3,983 |

Same findings in all runs (none: the three false alarms the first run found are switched off, see below). 8 workers
are 4.7x faster than 1 worker of the new engine and 8.2x faster than 5.28.3; a repeat scan 22x.

Where the time goes on 1 worker (seconds): anchor pass 99.6, 2-3 byte pieces 14.3, regexes near their anchor 51.3,
regexes with no anchor 20.5, rule conditions 8.6.

Memory: the peak comes from the biggest files - checking a 40 MB program needs about 170 MB at once, an 89 MB driver
blob 284 MB. YUMRAM now hands that memory back when a scan ends (1.25 GB -> 0.6 GB extra right after an 8-worker scan
of the sample); during the scan the peak is still about 1.2 GB. Reading big files in pieces instead of whole would
lower it and is on the list (Docs\TODO.md).

## What the measuring found (all fixed in 5.28.4)

The first run did not finish: about 2 files a second on one worker, so 70,000 files would have taken 10 hours. Profiling
each step of the pattern check showed why:

| Problem | Cost | Fix |
|---|---|---|
| 150 regex rules made of alternatives (`(a\|b)\.zip`) had no literal anchor, so each ran over every whole file | 60% of scan time; 1 file in 6 ran out of the regex time budget | One anchor per alternative (150 -> 8 regexes run everywhere); among equally rare pieces the one the alternatives share is chosen |
| Every one of the ~6,000 rules was looked at for every file | 23% | Only rules with a string that was found, plus rules that need none |
| 2-3 byte pieces were looked up by their first byte (77 start with "M") | 18% | Looked up by two bytes |
| Rules hashing every program section asked for the same hash up to 9 times | up to 200 ms per program | Each hash worked out once per file |
| A regex near its anchor turned the whole file into text three times | 150 MB more for a 30 MB program | Only the window around the anchor |
| Over 64 anchor spots meant searching the whole file | 40 s on 4,000 files for one regex | Windows up to the 1,000-spot cap |
| A regex that hit its 250 ms limit was silently counted as clean | 50 files of 4,000 not fully checked, and remembered as clean | Marked "partly checked"; text over 1 million characters gets 4 s |
| The per-file regex budget used clock time | a busy PC (8 workers) checked less | The scan thread's own processor time |
| Regexes of switched-off rules still ran | 53 s on 4,000 files (PoetRat_Python) | Skipped, unless another rule names the rule |
| Big files' memory was kept after the scan | YUMRAM stayed 1.25 GB bigger | Handed back when a scan ends (0.6 GB) |
| YARA's `{,n}` was read by .NET as the text "{,n}" | those rules could never match | Read as "0 to n times" |
| The scanned-file count with several workers | 35 of 41 under load | Exact total written when the workers are done |

It also found three false alarms on clean files (Java's Welsh locale data, DTS's signed audio driver); they are
switched off in `Core\Rules\yumram-false-alarms.txt`, which the daily database build now merges in.

## How the findings were kept the same

- The old and the new engine scanned the same 1,000 files (Windows programs, Program Files scripts and programs, INF
  files) with every rule on, including the ones switched off for false alarms: identical findings.
- Every match of every anchored regex in the real database over those files (10,055 matches, 26 regexes) was checked to
  contain one of its anchors: none was missed.
- `Tests\ScanAnchorTest.ps1`: anchors for alternatives, joined groups, `{,n}`, wide and nocase text far inside a big
  file, equal-rarity tie-breaking, hash reuse, the false-alarm list and switched-off regexes.

## Memory (5.28.7, GitHub #35)

A whole-PC scan used 3-6 GB of RAM. Measured on the 155 biggest files of this PC (8 MB to 64 MB each, 8 workers):

| | Peak extra RAM | Left after the scan | Time |
|---|---|---|---|
| Before | 6,234 MB | 3,521 MB | 1,592 s |
| After | 1,717 MB | 70 MB | 1,540 s |

Cause: after a pattern search that finds nothing, .NET Framework's `Regex` keeps the whole searched text in its cached
runner (`runtext`, and the last `Match` keeps it too). With hundreds of rules, that added up to gigabytes of old file
text that could not be freed. The engine now clears both after each search of a large text (`ReleaseText` in
`Core\ScanEngine.cs`; it skips a runner another thread is using). Findings were the same except the rules switched off
for false alarms the same day. `Tests\ScanEngineTest.ps1` checks that a scanned 40 MB text file is not kept in memory.

The peak was next. Measured on the 30 biggest program files of this PC (8 to 64 MB each, 1,600 MB, 8 workers, full
threat database, nothing found in any run):

| | Peak extra RAM | Time |
|---|---|---|
| Before | 1,360 MB | 227 s |
| Big files' text searched in 4 MB overlapping pieces, more files at once | 3,024 MB | 128 s |
| Pieces, same number of files at once as before, collection as below | 654 MB | 331 s |
| A collection after every big file (test setting `ForceCompact`) | 393 MB | 245 s |
| **5.28.7: a collection each time 384 MB of scan memory was used** | **610 MB** | **175 s** |

Most of the peak was memory already freed - big files' read buffers and text copies - waiting for .NET's own full
collection, which comes late. Folder scans now collect each time the files checked since the last one add up to
`CollectAfterBytes` (384 MB of estimated scan memory, the same as the memory budget) and the memory in use really grew that much since the scan started. Without that second condition folders of small files got full collections they did not need (1-2 s each with the whole threat database loaded); with it, 20,000 small files got 4-5 instead of 10-11, and the 30 biggest files still peaked at 749 MB. Only memory goes back sooner;
what is read and checked is unchanged, so the findings are the same by construction.

Reading big files in pieces was dropped: every 4 MB piece is a new large block, which set off many extra collections
(279 instead of 18, so it was slower), and a pattern with an open length (`.*`, `+`) can match differently when the text
is cut, so findings could change. Only one rule in the full database still needed a whole text on these files.
`Tests\ScanEngineTest.ps1` checks that a folder scan hands memory back.

## 5.28.9: a faster first pass and faster checks for common text (GitHub #59)

Goal: a first full scan in about an hour, so each worker had to get about twice as fast, with exactly the same findings.
Measured with `Tools\Measure-ScanSpeed.ps1` (4,000-file sample of System32 and Program Files, AMD Ryzen 7 4800H, threat
database 20261206, 5,917 rules):

| | 1 worker | 8 workers | First pass (anchor) | Short pieces | Regexes near their text | Regexes with no fixed text |
|---|---|---|---|---|---|---|
| Before (commit 33c598a) | 178.4 s | 45.3 s | 74.5 s | 9.9 s | 47.5 s | 9.4 s |
| Faster first pass | 104 s | 31 s | 33.7 s | 8 s | 46.9 s | 2.2 s |
| **+ checks for common text** | **81.2 s** | **25.3 s** | 34.6 s | 8 s | 23.9 s | 2.4 s |

That is 2.2x per worker (22 -> 49 files/s on one worker, 88 -> 158 files/s on 8). Peak extra memory fell too (469 -> 347
MB on one worker).

What changed in `Core\ScanEngine.cs`:

- **First pass.** Every byte position used to cost two dictionary lookups. A 256 KB bit table of all 4-byte pattern starts
  (lower case) now rules out most positions with one lookup; the rest go to open-address tables. Before the full check
  each pattern tests the 8 bytes around its start that tell the most at once (`Anchor.SetProbe`). Long runs of one byte
  (mostly zeros) are measured once instead of at every position. Patterns are still checked at the same places, in the
  same order, with the same limits, so what is found and in what order is unchanged.
- **Short pieces** (2-3 bytes) get the same kind of bit table; regexes with no fixed text search all their short pieces in
  one pass of the file instead of one pass each (`FindAllShort`).
- **Common text.** A regex is searched near the places its fixed text appears. When that text is common (`version`,
  `Connected`, zero bytes) this searched many pieces that could never match. The regex reader now lists every set of words a
  match must hold (`RequiredLiteralSets`: `module\s?version` needs `module` AND `version`), and a piece - or a whole plain or
  UTF-16 reading of a file - without one of them is skipped. Such a piece cannot hold a match, so the answer is the same.

How the same findings were proven:

- `Tools\Compare-ScanEngines.ps1` runs the old engine (commit 33c598a) and the new one on every file and compares the
  findings and the "partly checked" sets. On the 4,000-file sample: identical (3,982 files, 18 skipped as YUMRAM skips
  them). With `-AllRules` (the rules kept off for false alarms switched on as well, so 16 files have finds): identical.
  A 20,000-file sample with `-AllRules`: identical (19,938 files, 72 with finds, 62 skipped as YUMRAM skips them).
- `Tools\New-RuleCorpus.ps1` makes 3,000 test files that hold the threat database's own strings (text, hex with jumps,
  regex words, UTF-16, other letter case, near misses). Compared with `-AllRules`: identical, 2,758 files with 8,199 finds.
  It writes to `C:\YUMRAM-testdata\rule-corpus` and refuses a folder a Full scan checks (Program Files, ProgramData, the
  user folder): a corpus left in the user's Temp folder gave about 4,800 finds in QA's timed Full scan.
- The engine's own self-check (`CheckLiteralSkips`) searches every piece the common-text check skipped anyway and counts
  any match: 0 on the 4,000-file sample and in `Tests\ScanAnchorTest.ps1`.

QA overnight run (resumable; run again with the same arguments to continue; exit 0 = identical, 1 = a difference):

```
powershell -NoProfile -ExecutionPolicy Bypass -File Tools\Compare-ScanEngines.ps1 -Folder "C:\Program Files;C:\ProgramData;C:\Users\<you>"
```

## 5.28.9: memory booking for big files (GitHub #59)

In QA's timed Full scan (run7) the 8 workers kept only about 3 of 16 processors busy: they waited at the memory gate.
A file booked its whole estimated cost there (read buffer, text copies, regex work) before it was read, even when it
never needed most of it. Three changes were measured on `C:\Program Files (x86)\Steam` (91,703 files, 24.7 GB), split
into 11 chunks; each chunk ran all four ways, in a different order per chunk so no way always got a warm disk cache.
AMD Ryzen 7 4800H (16 processors), threat database 20261206. Peak is the whole process, so it includes the threat
database (237-347 MB before the scan starts).

| | Time (sum of 11 chunks) | Gate wait (worker-seconds) | Peak | Full collections | Processors busy |
|---|---|---|---|---|---|
| 5.28.8: book the whole estimate, 8 workers | 651 s | 2,136 | 772 MB | 27 | 2.6 |
| + collection ceiling 640 MB (`CollectCeilingBytes`) | 635 s | 2,118 | 1,017 MB | 6 | 2.6 |
| **A: book what reading needs, text copies when they are made (`BookTextWhenMade`)** | **462 s** | **419** | **815 MB** | 115 | 4.8 |
| A + up to 12 workers, budget 320 MB (`MaxAutoThreads` 12) | 417 s | 1,247 | 749 MB | 147 | 5.0 |

All four found the same 16 files, chunk by chunk, with no errors.

- **A ships, on by default.** 29% less time than 5.28.8 (41% without chunk02, where A happened to run first on a cold
  disk cache: 143 s there against 82-107 s for the others), gate wait down 80%, peak within 1,024 MB.
- **More workers (step B) is off** (`MaxAutoThreads` 8; the code stays). On top of A it was 10% faster with chunk02 and 5%
  slower without it, and its smaller budget brought the gate wait back. Steam's files are mostly big and simple, so the
  disk sets the pace there. It turns on only if a timed Full scan with it saves at least 10%, stays at or under 1,024 MB
  and the PC stays usable.
- **The collection ceiling is off** (`CollectCeilingBytes` 0, the 5.28.8 rule; the setting stays). It saved almost no
  time, gave the highest peak (1,017 MB) and was the only run with a file left partly checked (one file in chunk10 that
  the other three checked in full).
## Clean-file memory across threat-database updates (5.28.9, GitHub #59)

Until 5.28.8 the clean-file memory was stamped with the rule and hash counts and YUMRAM's version, so every daily
threat-database update (and every YUMRAM update) made the next full scan read and check every file again.

How it works now (`Core\ScanEngine.cs`, clean-file memory):

- Every rule has a fingerprint: its file name, its text (white space made even), the fingerprints of the rules it
  names (a rule can only name rules above it in its file, including `any of (Helper*)` sets), and whether it is
  switched off. A changed private rule therefore changes every rule that names it, however deep.
- Each remembered file notes which set of rule fingerprints it was found clean with (a "generation"; up to 8 are kept,
  so folders scanned on different days each keep theirs) and the first 8 bytes of its SHA-256 (4 bytes of its SHA-1 /
  MD5 when the database has those - the engine works them out for every file anyway).
- After an update, a remembered file is:
  - **not read** when every rule that can report is one it was checked with and no hash in the database starts like
    its own;
  - **read and checked with only the new or changed rules** (plus every hash) - a small engine holding just those rules
    and the rules they name. This finds exactly what a full scan finds: every other rule is unchanged, ran on this same
    unchanged file with this same engine and found nothing. Heuristics are not run again for the same reason;
  - **checked in full** when a new hash starts like its own, a global rule changed, or over 25% of the rules are new.
  - Archives, disk images and files with hidden data streams hold more than their own hash: a hash update reads them
    again (hashes only, no rules unless rules changed too).
- Removed rules need nothing. A rule switched back on counts as new.
- The stamp is a hash of `ScanEngine.cs` as compiled (set by `Initialize-YumScanEngineType`) plus the engine's
  limits and on/off settings - a YUMRAM update that does not touch the engine keeps the memory.
- File layout `YCC2`; a 5.28.4-5.28.8 `YCC1` file loads as empty and is written again by the next scan.

Measured on this PC, 13 December 2026: 4,000-file evenly spread sample of Program Files, 8 workers, full database
(5,917 rules), `Tools\Compare-ScanCacheDelta.ps1 -MaxFiles 4000 -KeepRegexBudget`:

| Run | Seconds | Not read | Read for new rules only | Read for new hashes only | Checked in full again | Finds |
|---|---|---|---|---|---|---|
| Full scan, old database (fills the memory) | 26.4 | 0 | 0 | 0 | 0 | 0 |
| Repeat, same database | 15.0 | 3,983 | 0 | 0 | 0 | 0 |
| After an update with 5 new / changed rules and 2,002 new hashes | 15.6 | 0 | 3,981 | 0 | 2 | 1,022 |
| Fresh full scan with that database (5.28.8 after every update) | 26.0 | 0 | 0 | 0 | 0 | 1,022 |
| After an update with 2,002 new hashes only | 15.6 | 3,606 | 0 | 375 | 2 | 3 |
| Fresh full scan with that database | 26.5 | 0 | 0 | 0 | 0 | 3 |

The simulated update changed one string of a signature-base rule and added four rules (text, regex, hex at 0, and a
deliberately common `"Microsoft Corporation" wide` rule so there were many finds to compare) plus 2,000 random
SHA-256 hashes and the SHA-256 of two sampled files ("checked in full again": their hash prefix matched). Findings were
identical with and without the memory in both runs. The floor of about 15 s in every run with the memory is one
127 MB installer .cab in the sample: files over the 64 MB read limit are never remembered and are read every scan.
Without it, the update costs about as much as a repeat scan here (files were in Windows' file cache; on a cold disk
re-reading the 3,981 files for new rules costs the disk reads, but none of the ~6,000-rule pattern work).

Proof that the results do not change:

- `Tests\ScanCacheDeltaTest.ps1`: rule set A -> B (rule added, changed, private rule changed under an unchanged rule and
  two levels down, private rule added to an unchanged `any of (Helper*)`, a rule switched back on and one switched off,
  rules with no strings and with a regex, new SHA-256 / MD5 hashes of remembered files, a new hash of a file inside a
  zip, new rule text in a zip and in a hidden data stream), then B -> A, hashes only, no hashes before, the 25%
  fall-back, a global rule, two generations at once and an old YCC1 file - each compared both ways with a fresh full
  scan.
- `Tools\Compare-ScanCacheDelta.ps1 -Folder <path> [-OldDb ...] [-NewDb ...]` does the same on real files (default:
  `threat-db.previous` against `threat-db`, each with `Core\Rules`) and exits 1 on any difference. The regex time budget
  is lifted for the comparison (on a busy PC it could cut a file short in one run and not the other).

### QA check on real data (13 December 2026)

- `Tools\Compare-ScanCacheDelta.ps1` on 6,000 real files (Program Files and System32, evenly spread): old database
  20261206 (5,917 rules, no hashes), new 20261212 (6,037 rules, 141,732 hashes). 5,955 remembered files were checked
  with the 101 new or changed rules only; 18 could not be read in any run. Same result both ways (0 finds), new
  database 45.7 s with the memory against 57.7 s fresh (1.3x); repeat with the same database 39.6 s against 53.9 s.
- Because 0 finds only proves nothing was missed where there was nothing to find, QA also planted finds in real clean
  Windows files after filling the memory: an added SHA-256, MD5 and SHA-1 (one in a subfolder), the SHA-256 of a file
  inside a zip, and a new rule for text in one file. With the memory: 5 finds; fresh full scan: the same 5. The exact
  hash path (checked in full again through the hash prefix), the nested-zip path and the new-rule-only path all reach
  remembered files.
- The faster-engine comparison (`Tools\Compare-ScanEngines.ps1`, old engine 33c598a against the new one at 2b7ab56;
  `Core\ScanEngine.cs` is unchanged since) on the 20261212 database (6,037 rules, 141,732 fingerprints) over Program
  Files, ProgramData and the user folder, all files: **identical**, exit 0 (run started 12 December, a Windows Update
  restart paused it once, finished 13 December 12:01). Regex limit 30 s, no per-file time budget, the rules kept off
  for false alarms left off (as in a real scan).
  - 770,409 files listed; 746,437 identical (7,760 with a find, 383 partly checked by both, 63 unreadable by both).
  - Different: 0. Old engine not steady: 0. Changed while compared: 0. Tool errors: 0. Not reached: 0.
  - Skipped as YUMRAM skips them: 23,972 (247 gone, 12,119 links, 11,606 over the size limit).
  - Time on the identical files (one worker each, summed): old 36,758 s, new 21,083 s - the new engine took 57% of
    the old time.
