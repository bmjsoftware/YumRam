# Measuring Game preparation (GitHub #12)

How to check, on a real game, that *Play with YUMRAM* does not make loading or frame times worse, and whether any
global memory operation ever earns a place in it. The engine is `Core\MemoryReclaim.ps1` (policy per mode in
`Get-YumReclaimPolicy`), and the launch path is `Core\GameLaunch.ps1`.

## What is already measured

- **Engine (Tests\GamePrepTest.ps1):**
  - busy and unreadable programs are left alone;
  - a reused PID or a swapped program is never trimmed;
  - the game, its launcher, overlays and voice chat are kept;
  - the time budget and the action limit hold;
  - Game preparation runs no global operation;
  - Deep keeps the cache while a game runs;
  - one reclaim runs at a time;
  - Play fails open, never prepares twice, and gives a plain start when the engine is busy.
- **Partial trim on a real program:** a throwaway PowerShell holding about 600 MB is asked to give back 200 MB, gives
  back about that much, and keeps running.
- **A real preparation on the development PC (2026-12-10):** 8 idle programs gave back 813 MB, and 98 % of it was
  still free after settling. The pass took 8.4 s, most of it the first, cold identity check of the programs; YUMRAM
  warms that cache at start.

## What a real-game A/B needs

Keep everything the same between runs: the PC, the game build, the scene or save, the graphics settings, the driver,
the background programs, and whether the PC is plugged in.

| Variant | How |
|---|---|
| A. No YUMRAM work | Start the game normally with YUMRAM paused. |
| B. Light clean after start | Settings > Games: *Light RAM clean when a game is noticed* on; start the game normally. |
| C. Deep (diagnostic only) | Press *Deep RAM trim*, then start the game. |
| D. Game preparation | *Play with YUMRAM* > Play. |
| E. Isolated global operations | Run D, then one operation by hand (cache purge, file-cache trim, modified-list flush, memory combining). |

For each variant:

- Run at least **5 launches in random order**, both cold (after a restart) and warm.
- Record Available, Free, Standby and Modified memory before and after preparation, and at 5, 15, 30 and 60 s.
  YUMRAM's result already records 5, 15 and 30 s.
- Record the working set each program gave back and how much it grew back.
  YUMRAM's result rows show *ReducedMB* and *AvailableGainMB*.
- Record launch to menu, scene load, and the first interactive frame (a stopwatch is enough).
- Record hard faults and disk reads during launch and the first minutes of play:
  - WPR: `wpr -start GeneralProfile -start DiskIO`, then `wpr -stop prep.etl`;
  - or Performance Monitor: `Memory\Page Reads/sec` and `PhysicalDisk\Disk Read Bytes/sec`.
- Record frame times with [PresentMon](https://github.com/GameTechDev/PresentMon):
  `PresentMon -process_name game.exe -output_file run.csv -timed 120`. Compare the median, the 99th percentile,
  1 % / 0.1 % lows, and the number of frames over 2x the median.
- Record CPU, GPU and disk load at the same time, so that a different bottleneck is not blamed on RAM.

Do not capture the reference set (RAMMap) during normal A/B runs: it changes working sets. Do that in separate
diagnostic runs only.

## Rules for changing the default

- A global operation joins Game preparation only if repeated runs show better load times or frame-time consistency,
  with no rise in hard faults, disk reads or stutter, on more than one PC. That includes NVMe and SATA drives, laptops
  and desktops, and at least one PC with 8 GB of RAM or less.
- The in-game anti-stutter guard stays opt-in. It backs off when purges do not hold or when Windows reads clearly more
  from disk right after one, and it stops after 20 purges per game. Full standby purging is never a default.
