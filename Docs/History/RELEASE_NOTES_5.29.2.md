Correction, 23 December 2026: automatic care can still empty a program you are using, for example one that is open but quiet at that moment. It takes less only from a program that is working when YUMRAM looks, and not when memory runs very low. And waiting doesn't change your goal; a goal that YUMRAM set by itself still follows the mode you choose.

## YUMRAM 5.29.2 - Automatic care that knows when to stop

> **Windows may say "Windows protected your PC" when you run the installer. YUMRAM is not a virus.** Windows shows this for new programs that are not code-signed yet (signing is applied for). Click **More info**, then **Run anyway**. You can check the download against `SHA256SUMS.txt` below, and all the code is on this page to read.

- **Automatic care leaves alone a program that takes its memory straight back.** About half a minute after each
  trim, YUMRAM looks at the program again. If half or more of what was freed is back, automatic care leaves that
  program alone for 15 minutes, then 60, then 4 hours if it keeps happening. Trimming it again would only slow it
  down. This holds on the desktop and while a game runs. Your own clicks on Free RAM now are never held back.
- **A program you are using is no longer emptied for a small gap.** When a program is working and only a little more
  free memory is needed, automatic care takes only what the gap needs from it.
- **When the memory goal can't be reached, automatic care waits instead of trying again and again.** After three
  automatic cleans in a row miss the goal without getting closer, it waits 5 minutes, then 15, then 60 before it
  tries again. It tries sooner when memory gets shorter, when the goal changes, or when memory runs very low. The
  log says why it is waiting. Your goal is never changed.
- **A clean that could not run is not counted as a miss.** For example, when the processor is very busy. The log
  says so, at most once every 10 minutes.
- **Memory figures keep their decimals.** Each automatic clean counted what it freed in whole GB, so a real gain of
  0.2 to 0.4 GB counted as nothing and 0.7 GB as 1 GB. The main window's "memory in use" figure and share were also
  worked out from a whole number of GB. Both now use the exact amount, and so do the "freed" figures in the log, the
  session report and shared game results, and the wait between automatic cleans.

If you're coming from 5.29.0 or earlier, this update also includes everything in 5.29.1:
https://github.com/bmjsoftware/YumRam/releases/tag/v5.29.1

If you're coming from 5.28.9, it also includes everything in 5.29.0:
https://github.com/bmjsoftware/YumRam/releases/tag/v5.29.0

If YUMRAM helps you, a star on GitHub helps other people find it.