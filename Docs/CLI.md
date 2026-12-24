# YUMRAM command line (schema 1)

From 5.28.4 (GitHub #20). For scripts, shortcuts, scheduled tasks and support tools. Most people never need it: the
app does all of this with one click.

```powershell
& "$env:LOCALAPPDATA\Programs\YUMRAM\App\yumram.cmd" status
```

`yumram.cmd` starts Windows PowerShell 5.1 with `-NoProfile -NonInteractive` and runs `App\Cli.ps1`. It works on
Windows 10 and 11 without administrator rights, whether or not the YUMRAM window is open. It never opens a window,
never waits for input and never asks for administrator rights.

## Commands

| Command | What it does | Changes anything? |
|---|---|---|
| `version` | YUMRAM version, command line schema, PowerShell and Windows version | No |
| `status` | Free memory, commit charge, CPU load, whether YUMRAM is running, Diagnostics recording, last health check, protection (threat database version, age and whether a last-known-good copy is kept; last virus scan; ransomware guard setting) | No |
| `health` | Runs the full health check (about 20 s) - the same checks as the Health page. `--offline` skips the online checks | No |
| `health --last` | The summary of the last health check the app saved | No |
| `updates check` | Is a newer YUMRAM available? `--apps`: programs with updates (WinGet) with exact package ID, source, and whether you put it on hold (`held`: `Version` or `Always`) | No |
| `diagnostics list` | Incidents recorded by the Diagnostics page | No |
| `diagnostics export --out <file>` | The Diagnostics report (the one the page shows), user name, profile folder and PC name replaced. `--dry-run` shows it and writes nothing; `--overwrite` replaces an existing file; `--no-hardware` skips the hardware list | Writes only the file you name |
| `reclaim quick` / `reclaim deep` | Frees RAM from idle programs, with the same engine as the Free RAM buttons. Normally, the program in front and programs that are busy at that moment aren't trimmed. `reclaim deep` is different: as administrator it also empties every program's memory once, so programs can feel slower for a few seconds. If YUMRAM isn't open, neither command notices a running game, so don't use them while you play. `--dry-run` lists what would be trimmed and changes nothing. `--timeout <s>` (5-600, default 60) | Yes, unless `--dry-run` |

When YUMRAM is running, `reclaim` is handed to it (one RAM engine at a time): the command writes
`cli-request.json` in YUMRAM's data folder and waits for `cli-result.json`. YUMRAM accepts only these two actions from
a fresh, well-formed request - nothing else can be started this way. Memory areas such as the standby cache need
administrator rights; without them they are listed under `unavailable` and the exit code is 3.

## Output

Without `--json` the output is short text for people. With `--json`, standard output is exactly one JSON document and
everything else (progress, hints) goes to standard error:

```json
{
  "schema": 1,
  "command": "status",
  "ok": true,
  "exitCode": 0,
  "generatedUtc": "2026-12-10T15:18:18Z",
  "data": { "...": "command-specific, stable field names" },
  "unavailable": [ "what could not be read, and why" ],
  "messages": [ ]
}
```

- Times are UTC (`yyyy-MM-ddTHH:mm:ssZ`); numbers are plain JSON numbers; text is UTF-8.
- A reading that is not available is `null` and is named in `unavailable` - never `0` and never "healthy".
- Field names are stable within a schema. New fields may be added; a field is only removed or changed with a new
  schema number.
- Reports leave out the user name, profile folder and PC name. Keys, tokens and VPN configuration are never printed.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | Done |
| 1 | Failed (the message says why) |
| 2 | Wrong arguments (unknown command or option, missing or invalid value, file exists without `--overwrite`) |
| 3 | Partly done - see `unavailable` |
| 4 | Not available on this PC (for example no saved health check, update server not reachable) |
| 5 | Needs administrator rights |
| 6 | Cancelled |
| 7 | Timed out (for example the running YUMRAM did not answer within `--timeout`) |
| 8 | Busy - YUMRAM is already doing it |

## Not part of the public command line

`YUMRAM.exe --scan`, `--shred`, `--play`, `--apply-update`, `--rollback` and `--uninstall` are YUMRAM's own internal
switches (right-click menu, game shortcuts, updater, uninstaller). They keep working as before but are not a contract
for scripts.
