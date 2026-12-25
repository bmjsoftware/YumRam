# What YUMRAM's game sharing sends and keeps

Sharing game results is **off** until you turn it on. One switch, **Share my game results** (Settings > Privacy and
data), covers both kinds below. Before anything is sent, YUMRAM shows you the exact text of both ("Exactly what is
shared") and asks once: **Yes, share automatically** or **No thanks**. Nothing is sent without that one yes. Once it is
on, new results are sent by themselves after each game YUMRAM noticed and after each "Measure games" (at most 5 sends a day; from version 5.29.1 game results at least 10 minutes apart and at most 20 sends a day). From version 5.29.3 YUMRAM notices games with Automatic care on or off; before, only while it was on. Turning off "Share my game results" is what stops sending.
You never have to send anything yourself, and Settings > Privacy and data > "See what is shared" shows it any
time, in plain words, with the exact text one click away. Turning it off stops sending at once and drops what was not sent yet.
If you said yes before version 5.29.3 and no game was ever sent from your PC, YUMRAM first shows you once what is sent, with a
"Stop sharing" button. No game is sent before that notice has been on your screen.
This page shows what the YUMRAM results
server keeps from it, field by field. The proof is the server's own code, which is short and public:
[`Server/community-worker.js`](../Server/community-worker.js). The server keeps only the fields listed in its two
`clean` functions (`cleanSessions()` and `clean()`); anything else that arrives is dropped.

The examples below are **made up**. They show the shape of a stored result, not anyone's real data.

## What stays on your PC

YUMRAM keeps your last 20 game sessions in a file on your PC (`game-sessions.json`, in YUMRAM's data folder), also when
sharing is off. From version 5.29.3 it does this with Automatic care on or off, so more PCs have this file. Nothing in it
leaves your PC unless you said yes to sharing.

From version 5.29.3, while you play, YUMRAM also writes the running session to a second file next to it once a minute
(`game-session-running.json`), so that it isn't lost when YUMRAM or the PC is closed before the game. It holds the same
numbers. It is removed when the game closes, when you turn off "Detect games automatically" and with "Delete saved game
sessions". While a game is running, the file is written again within a minute. After a sudden end it is saved as a normal
session at the next start. If you restart YUMRAM during a game, that game counts as two sessions.

From version 5.29.3 a game counts as played only once it has been in front for about half a minute, and only the time you play
it counts. A game that is only open gets no session and is never shared. With **This isn't a game** (Overview) you can take a
program off the games: no session of it is kept from then on, and those already saved aren't shared. YUMRAM remembers its name
and place in its settings file on your PC. That list is never shared.

If you turn off "Detect games automatically" (Settings > CPU and gaming), then from version 5.29.3 YUMRAM keeps no new game
sessions, and games you play from then on aren't shared, even when "Share my game results" is on. A game that is running when
you turn it off isn't kept either. YUMRAM still checks whether a game it knows is running, only so that it doesn't disturb it:
it doesn't trim or slow down that game, and its own background jobs wait. Nothing about that is written down or sent. Sessions
saved before you turned it off stay until you delete them, and those not sent yet can still be shared while sharing is on. To
stop that, turn off sharing or delete the saved sessions.

To delete them: Settings > CPU and gaming > **Delete saved game sessions** (from version 5.29.3). Sessions that haven't
been shared yet are then never shared. Results you already shared stay on our server (see below how to have those deleted).
Your game settings, your "Measure games" results and YUMRAM's log stay on your PC too, and the log can still name games you
played.

## 1. Games you played ("yumram-game-sessions")

Sent after each game YUMRAM noticed (from version 5.29.3 with Automatic care on or off, before only while it was on; at most 5 times a day; from version 5.29.1 at least 10 minutes apart and at most 20 times a day) once you said yes to "Share my game
results" (Settings > Privacy and data, or the question after you play or after "Measure games"). If you said yes before
YUMRAM 5.28.9, results keep going out with only the fields you agreed to then (no FreedGB, StartFreeGB, GpuCheck,
Priority, PowerMode, VramPeakPct or CommitPeakPct) until YUMRAM has shown you those once, in a notice on its window
("OK" or "Turn off sharing"); from then on they are sent too. The list may grow again later: new numbers are always
shown to you once before they are added, and you can turn sharing off any time.

```json
{
  "Schema": 1,
  "Kind": "yumram-game-sessions",
  "App": "5.28.9",
  "Day": "2026-12-17",
  "Machine": {
    "Cpu": "Example CPU 8-Core Processor",
    "CpuKey": "example cpu 8-core processor",
    "Cores": 8,
    "Threads": 16,
    "Hybrid": false,
    "Laptop": false,
    "Windows": "Windows 11 build 26100",
    "Gpu": "Example Graphics 4060",
    "RamGB": 32
  },
  "Games": [
    {
      "Game": "Example game",
      "CareLevel": "Balanced",
      "Sessions": 3,
      "Minutes": 145,
      "CpuAvg": 38,
      "CpuMax": 91,
      "GpuMax": 99,
      "LowestFreeGB": 6.4,
      "TopUps": 2,
      "HottestC": 78,
      "OnBattery": false,
      "FreedGB": 1.3,
      "StartFreeGB": 9.5,
      "GpuCheck": "Good",
      "Priority": true,
      "PowerMode": "Balanced",
      "VramPeakPct": 85,
      "CommitPeakPct": 60
    }
  ]
}
```

| Field | What it means | Example |
|---|---|---|
| Schema, Kind | The format version and which kind of result this is | `1`, `yumram-game-sessions` |
| App | The YUMRAM version that sent it | `5.28.8` |
| Day | The date the server received it (UTC). The date only, never the time | `2026-12-17` |
| Machine.Cpu | Your processor's model name, without "(R)", "(TM)", the clock speed or "with ... Graphics" | `Example CPU 8-Core Processor` |
| Machine.CpuKey | The processor's name as Windows gives it, in lower case and without "(R)", "(TM)" and "(C)", used to group PCs with the same processor. It can include the clock speed or "with ... Graphics" | `example cpu 8-core processor` |
| Machine.Cores, Threads | How many cores and threads the processor has | `8`, `16` |
| Machine.Hybrid | Whether the processor mixes fast and efficient cores | `false` |
| Machine.Laptop | Whether the PC is a laptop | `false` |
| Machine.Windows | The Windows version and build number | `Windows 11 build 26100` |
| Machine.Gpu | The model name of the graphics chip games run on (on a PC with two, the faster one) | `Example Graphics 4060` |
| Machine.RamGB | How much memory (RAM) is installed in the PC, in GB | `32` |
| Games[].Game | The game's name: its folder name in a game store's library (Steam, Epic, GOG, Xbox, EA, Ubisoft, Riot, Rockstar, Amazon, HoYoPlay), from version 5.29.3 the name Epic's own launcher gives it when it is installed somewhere else, YUMRAM's name for a game it knows, or its program's name (letters, digits, spaces and . _ + - only). A game YUMRAM recognised only because its program looks like a game is never shared, and neither is a name with your user or PC name in it | `Example game` |
| Games[].CareLevel | YUMRAM's CPU care level while you played | `Balanced` |
| Games[].Sessions, Minutes | How many times you played it and for how long in total | `3`, `145` |
| Games[].CpuAvg, CpuMax | Average and highest processor load while playing, in % | `38`, `91` |
| Games[].GpuMax | Highest graphics card load while playing, in % | `99` |
| Games[].LowestFreeGB | The least free memory there was while playing, in GB | `6.4` |
| Games[].TopUps | How many times YUMRAM freed memory while you played | `2` |
| Games[].HottestC | The hottest temperature reading while playing, in °C | `78` |
| Games[].OnBattery | Whether a laptop was on battery at some point | `false` |
| Games[].FreedGB | How much memory YUMRAM's top-ups freed in total, in GB, rounded to 0.1 | `1.3` |
| Games[].StartFreeGB | How much memory was free when the game started, in GB, rounded to 0.5 | `9.5` |
| Games[].GpuCheck | On a PC with two graphics chips, the result of YUMRAM's check of which one the game uses: Good, Bad, Auto or Unknown (never the game's folder or the check's text) | `Good` |
| Games[].Priority | Whether YUMRAM raised the game's priority (true or false) | `true` |
| Games[].PowerMode | Windows' power mode while you played: Best performance, Balanced, Best power efficiency or Unknown (never a power plan's own name) | `Balanced` |
| Games[].VramPeakPct | The highest graphics memory use while playing, in %, in steps of 5 | `85` |
| Games[].CommitPeakPct | The highest committed memory use (memory plus page file) while playing, in %, in steps of 5 | `60` |

A value YUMRAM could not measure on your PC is left out. It is never sent or stored as 0. (Results sent by YUMRAM
5.28.8 and older may show `null` for such a value.)

## 2. "Measure games" results ("yumram-game-benchmark")

Sent after each Settings > CPU and gaming > "Measure games" once you said yes to "Share my game results". These come from YUMRAM's own test games,
not from games you own.

```json
{
  "Schema": 1,
  "Kind": "yumram-game-benchmark",
  "App": "5.28.8",
  "Day": "2026-12-17",
  "Machine": {
    "Cpu": "Example CPU 8-Core Processor",
    "CpuKey": "example cpu 8-core processor",
    "Cores": 8,
    "Threads": 16,
    "Hybrid": false,
    "CacheGroups": 1,
    "Laptop": false,
    "Windows": "Windows 11 build 26100"
  },
  "Results": [
    {
      "GameClass": "Heavy",
      "Game": "Heavy",
      "Load": "Saturating",
      "GameCpuShare": 42.5,
      "Low1": { "Off": 61.2, "Gentle": 70.4, "Balanced": 74.9, "Strong": 73.1 },
      "Avg": { "Off": 88.0, "Gentle": 95.3, "Balanced": 98.7, "Strong": 97.2 }
    }
  ]
}
```

| Field | What it means | Example |
|---|---|---|
| Schema, Kind, App, Day | As above | |
| Machine.Cpu | The processor's full name as Windows gives it. It can include "(R)", "(TM)", the clock speed or "with ... Graphics" | |
| Machine.CpuKey, Cores, Threads, Hybrid, Laptop, Windows | As above | |
| Machine.CacheGroups | How many groups of cores share their own cache (most processors: 1) | `1` |
| Results[].GameClass | How heavy the test game was: Light, Medium or Heavy | `Heavy` |
| Results[].Game | Which of YUMRAM's four test games ran: Light, Medium, Heavy or AllCores (anything else is refused) | `Heavy` |
| Results[].Load | The background load it ran against: Half (half the threads busy), Saturating (all busy) or Bursty (all threads, half the time) | `Saturating` |
| Results[].GameCpuShare | How much of the processor the test game used with nothing else running, in % | `42.5` |
| Results[].Low1 | The frame rate of the slowest 1 % of frames, for each CPU care level | `74.9` (Balanced) |
| Results[].Avg | The average frame rate for each CPU care level (`null` if it was not measured; a single level that was not measured is `0`) | `98.7` (Balanced) |

## 3. What is never stored

- **Your IP address.** It is used only to allow at most 30 results per address per day. For that, the server mixes the
  address with the date and that day's random "salt" and keeps only the scrambled result (a SHA-256 hash) next to a
  counter. The salt is made fresh each day and deleted at the end of the next UTC day (24 to 48 hours later). After that,
  nobody, including us, can tell which address a counter belonged to. The counters are deleted at the same time.
  Until the salt is deleted, someone who can read the server's private store could find out an address by trying all
  possible ones.
- **The time of day.** Each result is stored with the date only, and every deletion is set to the end of a day, so even the expiry times
  show no time of day.
- **Your user name, PC name, e-mail or any account.** None of these is sent. A game whose name holds your user or PC
  name is left out, and the server refuses names that look like a PC name or a user folder.
- **File paths, folders or your other programs.** None of these is sent; only the names of the games you played.
- **Anything you were not shown.** The server drops every field that is not in the tables above.

Cloudflare, which runs the server, handles the connection the way any website host does. The server's own logging is
kept off.

## 4. How long results are kept, and who can read them

- Each result is deleted automatically at the end of the day, **2 years** after it arrived. The monthly record described
  below is kept a little longer.
- The server also keeps one key, **"pulse"**: a random code that changes whenever a new result arrives, so BMJ
  Software sees new results sooner. It holds no time, no address and nothing about you or your results (not even which
  result came in), and it is deleted at the end of the next UTC day.
- Results are **private**. The server has no page and no download that gives out one person's results. Only the YUMRAM
  maintainer can look into the store, through Cloudflare's own tools, with a read-only key that is never in the app or
  in this repository. The maintainer keeps a private copy of the game results on their own PC, to look at them.
- Once a day, the server adds the results of the day before to a record for that month, in its private store. It shows
  that record to nobody. For each game, the record has one entry for each kind of PC (processor name, memory group,
  laptop or desktop), with the game's name, the minutes, how often YUMRAM freed memory, the lowest free memory and the
  hottest reading. If only one PC of that kind played the game, that entry holds the numbers of that one PC. Results of
  "Measure games" are copied into the record as they are. What YUMRAM publishes (one file on GitHub) is only **combined numbers from 3 or more PCs** (for example, the best CPU care level for a kind of processor, or how much memory a game leaves free on
  16 GB PCs), never one person's result. A month's record is deleted 2 years
  after its newest result (the combined file published on GitHub keeps its history; it holds only groups of 3
  or more PCs). Facts about the processor that are published with it
  (laptop or desktop, how many cores and cache groups) are what most of those PCs said, never one PC's answer.

## 5. Changing your mind

Turn sharing off any time in Settings > Privacy and data. To have a result you already sent removed, e-mail
bmjsoftware@gmail.com with the day you sent it (UTC) and your processor name, plus your graphics card and one game you
played if you shared game results. The server keeps no name, address or account, so these are what we can match on, and
we will delete the matching results. At the moment, we can't take them out of the monthly record described in section 4.
What was already added there stays until that record is deleted. A very similar result from someone else on the same day could be removed with it. Please use e-mail rather than a GitHub issue, so your PC details do not
have to be posted in public.
