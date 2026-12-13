# Build spec for 5.28.8, group 7 (ease of use and accessibility): buttons, minimum sizes, Intelligence names, plain words

The CEO asked for these on 13 December 2026, for Engineering's group 7. Everything here can be built directly, and each part ends with **Done when**.

This spec sits on top of these, already approved for 5.28.8:
- REVIEW #3 (info bar with "Restart as administrator")
- REVIEW #4 (button follows card status)
- REVIEW #6 (window size)
- #5 (OnAccent, done)
- A1 (`ControlBorder` 3:1)

Where they overlap, this page gives the final numbers. The 5.28.9 spec (`SPEC-5.28.9-LOOK.md`) stays as planned.

---

## 1. Buttons

### 1a. Four button looks, one job each

| Style | Look | Use it for |
|---|---|---|
| `PrimaryButton` | Filled `Accent`, `OnAccent` text, SemiBold 14, padding 16,7, min height 34, corners 4 | **The** main action of a page, a dialog or a form: "Free RAM now", "Check my PC", "Save", "Connect". **One per page area** (header, dialog, form). |
| `GhostButton` (secondary) | Filled `Surface2`, **1 px `ControlBorder` (3:1, from A1)**, `Text` colour, SemiBold 14, padding 14,6, corners 4. Hover: `SurfaceHover` fill and `Accent` border. | Every other real action. |
| `QuietButton` | See-through, muted text | Only small pickers (graph range, sort order), as today. |
| `ScanButton` | As today | "Check again", top-right of the page header, as today. |

**Why main buttons look faint today:**
- Several main actions use `GhostButton`, whose border is `LineStrong`, only 1.5–2.3:1 against the card.
- The A1 change (`GhostButton` and the default Button border become `ControlBorder`) makes every secondary button a clearly outlined box.
- The places below change style, so the real main actions are filled.

| Place | Today | Becomes | Why |
|---|---|---|---|
| Overview game card, "Play a game with YUMRAM…" (`MainWindow.xaml:474`) | Ghost | **Primary** | It is the game card's main action. |
| Overview game card, "Use the [graphics chip] for this game" (`GameGpuFix`, `:472`) | Ghost | **Fix button** (1b) | It fixes a found problem. |
| Overview game card, "Put my power plan back now" (`GamePowerRestore`, `:476`) | Ghost | **Fix button** (1b) | It only shows when something needs undoing. |
| Overview, "Run a health check ›" (`HealthLink`, `:209`) | Ghost | Ghost (stays) | Overview's main action is "Free RAM now". This is secondary, and A1 makes it visible. Drop the "›": an arrow means "go to a page", and this runs the check. |
| VPN, "Check my connection" (`Vpn.xaml:42`) | Ghost | Ghost (stays) | "Connect" is the VPN page's main action. |
| Security, "Update threat database" (`Security.xaml:82`) | Ghost | **Fix button** when the database is out of date; Ghost otherwise | It is a fix only when there is a problem. |
| Game launches, "Add a game…" (`GameLaunches.xaml:25`) | Ghost | **Primary** while the list is empty, Ghost once there is a game | The first step on an empty page must be obvious. |
| Game CPU profiles, "New profile" (`GameCpuProfiles.xaml:26`) | Ghost | Same rule as "Add a game" | Same reason. |
| Both "Save" buttons | Primary | No change | Already right; `TODO.md` can tick these. |

### 1b. The fix button and the warning bar it sits in

Every warning that YUMRAM can fix gets the **same warning bar**, with the fix button on its right. This is REVIEW #3's info bar, made into one shared style `InfoBar` in `Theme.xaml` and used for all ~10 places below.

**The warning bar:**
- A Border with corners 4 and padding 12,10, margin 0,0,0,12.
- Background: the status colour at 12% opacity over the card (`#1F` alpha). Border: 1 px of the status colour.
- **Left:** the status icon, 16 px, in the status colour. Use the shapes from the 5.28.9 spec A3, already available in both icon fonts:
  - `EA39` for something to fix
  - `E7BA` for worth a look
  - `E946` for info
- **Middle:** one sentence in the `Text` colour (Body 14), not in the status colour, so it reads well on the tint. A bold first part is allowed: "**Ransomware guard is off.** Turn it on to protect your Documents and Pictures."
- **Right:** the fix button, vertically centred, 12 px from the text.
- It sits at the top of the section it belongs to, and pushes the content down; it never floats over it.
- It has no close X while the problem is still there. It goes away by itself once fixed, and the result line shows ("Ransomware guard is on").

**The fix button's look follows how urgent the bar is (same as REVIEW #4):**
- **Fix this** (red): `PrimaryButton`, filled. If the page header also has a filled button, the bar's button wins and the header's becomes Ghost while the bar is showing. There's still only one filled button in view.
- **Worth a look** (amber) and **Info**: `GhostButton`.
- **Button text** is a verb with its object, 1–3 words, sentence case, saying exactly what happens. Never "Fix", "OK" or "Go". Never "›" unless it only opens another page.

**The ~10 places:**

| Where (`Docs/TODO.md`) | Bar | Sentence | Button | What the click does |
|---|---|---|---|---|
| Security: antivirus "Bad", which doesn't count YUMRAM's own protection (`Security.ps1:31-42, 79-80`) | Red, only if YUMRAM's protection is also off | "**Real-time protection is off.** Files you open aren't being checked." | Turn on protection | Turns YUMRAM's protection on. No confirm (turning on is safe). **First count YUMRAM Guard as an antivirus**, so this bar never shows while it is on. |
| Security: ransomware guard off (`Security.ps1:111`) | Amber | "**Ransomware guard is off.** It stops unknown programs changing your Documents and Pictures." | Turn on | Turns it on. |
| Security: harmful browser extension (`Security.ps1:373`) | Red | "**[Name] in [Browser] is known to be harmful.**" | Remove extension | Confirm first (safety rule 1): "Remove [Name] from [Browser]? [Browser] will close and reopen." |
| VPN: open Wi-Fi (`Vpn.ps1:218`) | Amber | "**This Wi-Fi has no password.** Others on it could see what you do." | Turn on VPN | Connects YUMRAM's VPN. |
| Health: restart pending (`HealthCheck.ps1:127-135`) | Amber | "**Windows needs a restart** to finish installing updates." | Restart now | Confirm: "Restart now? Save your work first. YUMRAM opens again after the restart." The buttons are [Restart now] [Later]. |
| Health: drive failing (`HealthCheck.ps1:127-135`) | Red | "**Drive [D:] is reporting errors and may fail.** Copy anything important from it to another drive soon." | Open drive [D:] | Opens the drive in File Explorer, Windows' own file window, so the user can copy their files. A one-click copy tool is for later (see the end). |
| Reclaim: "Not administrator: * steps skipped" (`Dialogs.ps1:2757`) | Info | REVIEW #3: "Deep clean and 3 more steps need administrator rights." | Restart as administrator | One Windows prompt, then YUMRAM opens on the same page. |
| Reclaim: Deep without admin (`MemoryReclaim.ps1:637`) | Info | Same bar as the row above; show it once, not twice. | Restart as administrator | Same. |
| Settings: "Start without asking" not set up (`Dialogs.ps1:1017-1021`) | Info | "**YUMRAM asks for administrator rights each time it starts.** Set it up once to start without asking." | Set it up now | One Windows prompt. |
| Overview game card: graphics-chip fix and power-plan restore | Info | Keep the current sentences. | "Use [chip] for this game" / "Put my power plan back" | As today. Only the look changes, to the bar. |

### Done when
- On every page, at most one filled button is visible at a time. A red warning bar's button counts as that one.
- Every warning in the table shows the bar with its button, in Dark and Light.
- Each button does what its text says, and the bar disappears after a successful fix.
- Secondary buttons are clearly boxes. The border measures at least 3:1 against the card in all 17 themes (A1's test covers it).
- "Add a game…" is filled while the game list is empty and outlined once a game is added.

---

## 2. Minimum sizes

### 2a. Text: 12 px is the smallest, everywhere
- **The rule:**
  - Nothing smaller than **12 px Regular**.
  - Labels that must be small (graph axes, ring captions, badges, mini bar) use **12 px**.
  - SemiBold small labels are also 12 px.
- **When a label doesn't fit at 12 px**, shorten the words or let it wrap. Never shrink the text.
  - Ring captions: "used", "busy", "free", one word each.
  - Graph axis: every second value only.
  - Badges: numbers only, with "99+" above 99.
- **Places, from `Docs/TODO.md`:**
  - Ring captions 10 px (`MainWindow.xaml:272-349`)
  - Graph axis 9.5 px
  - Badges 11 px
  - Mini bar 11.5 px (`MiniBar.ps1:30-42`)
  - The other 11 and 11.5 px TextBlocks: 17 places at 11 px and 6 at 11.5 px across the XAML.
- **Add a test:** no `FontSize` below 12 in `UI/Xaml/*.xaml` or in the `FontSize=` set from `UI/*.ps1`.

### 2b. Window: fits a 1080p screen at 150% and a 1366 × 768 laptop

**The sums:**
- 1920 × 1080 at 150% gives 1280 × 720 in WPF units. Minus the 48-unit taskbar, that leaves **1280 × 672**.
- A 1366 × 768 laptop at 125% gives 1093 × 614, minus the taskbar: **1093 × 566**.
- The window, title bar included, must fit inside both.

**Main window:**
- `MinWidth="900"` and `MinHeight="560"`, as REVIEW #6 said.
- **First open:** 1280 × 800, but never more than 90% of the screen's work area, and centred.
- **Saved size and position:** if they don't fit the current screen (a monitor was unplugged, or scaling changed), shrink and move the window onto the screen.

**Every other window** (Intelligence 1100 × 720, Duplicates 1000 wide, and every dialog):
- MinWidth at most 900, MinHeight at most 560.
- Opening size: at most 90% of the work area.

**Scrolling:**
- Every page's content sits in a vertical `ScrollViewer`, Overview included.
- The page header (title and the Check-again button) stays fixed above it.
- No sideways scroll at 900 wide, except inside data tables.

**Narrow windows:**
- Below 1100 wide, the sidebar folds to icons only. The hamburger brings back the names, and each icon keeps its tooltip and screen-reader name.
- Below 1000 wide, Overview's four number cards wrap to 2 × 2.
- Dialog buttons ([Save] [Cancel]) sit in a footer that stays visible. The dialog body scrolls; the buttons never scroll away.

### Done when
- At 1920 × 1080 with Windows scale 150%, YUMRAM opens fully on screen, and every page's bottom can be scrolled to and clicked.
  - QA can test this on any PC at 150%, by resizing the window to 1280 × 672.
- At 900 × 560: nothing is cut off, the sidebar is icons, and Overview's cards are 2 × 2.
- No dialog is taller than the screen at 150%.
- No text under 12 px in a screenshot of any page, and the new test passes.

---

## 3. Names for the two Intelligence jobs

**Today:** one page, "Intelligence" (Settings and the first-run banner also say "Intelligence scan"), does two different jobs under unclear names:
1. **Run scan** finds every program, service, app, driver and startup item on this PC and says what it is, using what YUMRAM already knows. It works offline.
2. **Automatic research** looks up the items YUMRAM doesn't know **online**. It sends names to the internet.

People can't tell which one goes online. The cards also use two names for the same group ("Not checked yet" vs "Review Queue").

**New names:**

| Today | New | Notes |
|---|---|---|
| Page and sidebar: "Intelligence" / "Intelligence Center" | **What's on my PC** | It says what the page shows. It also avoids "intelligence", which reads like marketing. Sidebar group "Insight" stays. |
| "Run scan" / "Run Intelligence scan" | **Identify programs** | Job 1: on this PC, offline. |
| "Automatic research" (switch) | **Look up unknown ones online** | Job 2. A switch with an On/Off label (REVIEW #9). Tooltip: "Sends only the name and publisher of programs YUMRAM doesn't know, to find out what they are. Nothing else leaves this PC." **The bug tester checks this claim against the code before release.** |
| "Re-check all" | **Identify all again** | Tooltip: "Ignores what YUMRAM remembered and checks every item again. Takes a few minutes." |
| Settings: "Let Intelligence scan this PC (…)" | **Let YUMRAM identify the programs on this PC** | |
| First-run banner button "Run Intelligence scan" | **Identify my programs** | |
| Cards "Not checked yet" and list "Review Queue" | **Not looked up yet** | Both places use the one name. |
| "Smart Intelligence could not be opened" (`Dialogs.ps1:2041`) | **"What's on my PC" couldn't open.** | Plus the plain-words rule in 4. |
| About > shortcuts "Ctrl+5 Intelligence" | Ctrl+5 What's on my PC | |

The code names (`Show-YumIntelligence`, the config keys, the XAML file name) stay. Only words people see change.

### Done when
- The word "Intelligence" appears nowhere a user can see: UI, tooltips, messages, Settings, About, toasts.
- The two jobs read differently, and only the second mentions "online".
- One name, "Not looked up yet", in both the cards and the list.

---

## 4. Plain words instead of codes and jargon

**The rule, in one line:** say what happened, in words the person uses, and give the button that fixes it. Codes go into the log, not onto the screen.

### Do
1. **Use this shape:** "[What happened.] [Why, if it helps.] [Button]".
   - "Couldn't connect to the VPN server. Your internet may be down. [Try again]"
2. **Use the names people see:** program names, "drive D:", "Wi-Fi", "graphics memory".
3. **Write sizes as people know them:** "312 MB", "1.2 GB", "58%". Pick the unit for the number: 1.2 GB, not 1,228 MB.
4. **Start buttons with a verb:** "Try again", "Restart as administrator", "Open drive D:".
5. **Use sentence case and short sentences**, one idea each.
6. **Say what YUMRAM did, with the real result:** "Freed 2.4 GB", "3 startup apps turned off".
7. **For details a bug report needs** (a code, a file path, a stack trace), use a small **Copy details** button next to the message. It copies the technical text for "Report a problem". The text itself is not shown.

### Don't
1. **No error codes or numbers from Windows:** `0x80070005`, `NTSTATUS`, `HRESULT`, VPN error codes.
2. **No function or API names:** `SetProcessWorkingSetSizeEx`, `WinVerifyTrust`.
3. **No hashes, stack traces, or "Complete: True"-style values.**
4. **No engineer words:**

| Instead of | Write |
|---|---|
| PID | (leave it out; "process number" only in a Details view) |
| WS / working set | memory in use |
| Standby list | cached memory |
| Shortfall | still to free |
| Candidates / passes | programs checked |
| Elevated / UAC | administrator rights |
| Hash mismatch | "The download was damaged, so YUMRAM didn't install it. [Try again]" |
| Access denied | "Windows didn't allow this without administrator rights. [Restart as administrator]" |

5. **No "check YUMRAM.log" without a button.** If the log helps, give an **Open log** button. Better: Copy details.
6. **No alarming or marketing words:**
   - Not "critical", "danger", "infected!", "AI", "smart", "intelligent", "ultimate", "boost!".
   - Calm and exact instead: "Fix this", "Worth a look", "Found 2 harmful files".
7. **No blame:** "Couldn't save the file", not "You entered an invalid path".

### The ~20 places (`Docs/TODO.md`, "Raw errors and jargon shown to users")

| Place | Today | After |
|---|---|---|
| VPN errors (`WireGuard.ps1:157, 230`, `VpnTunnel.cs:459-471`) | Error codes | Plain sentence + [Try again] + Copy details. Example: "Couldn't connect to the VPN server. [Try again]". |
| Update failures (`Updates.ps1:202, 342-343`) | Hash text | "The update for [Program] didn't download correctly, so it wasn't installed. [Try again]" |
| Reclaim rows (`MemoryReclaim.ps1:324, 525`) | NTSTATUS, `SetProcessWorkingSetSizeEx` | "[Program]: Windows didn't allow this one" (row muted). With several: one line under the list, "4 programs couldn't be trimmed because Windows protects them. That's normal." |
| Research (`Dialogs.ps1:1787, 2216, 2235`) | Stack traces, "Complete: True" | "Couldn't look up [name] online this time. It's tried again next time." / "Done: 42 programs identified." |
| Reclaim summary | "WS reduced \| Shortfall" | "Freed 1.8 GB · 300 MB still to free" |
| Reclaim detail | "candidates / passes" | "Checked 37 programs" |
| 9 × "check YUMRAM.log" (`Dialogs.ps1`) | Sentence only | Message + **Copy details** (and **Open log** where an expert needs it). |
| Memory screens | REVIEW #10 table | As REVIEW #10. |

**The bug tester claim-checks every new sentence** that says what YUMRAM did or why (for example "That's normal", "tried again next time") against the code before release.

### Done when
- No message on screen contains a hex code, an API name, a hash, "PID", "WS", "Shortfall", "candidates" or "Complete: True".
  - A grep of `UI/` and `Core/` user-facing strings for `0x`, `NTSTATUS`, `Exception`, `PID`, `.log` finds only log writes and Copy-details text.
- Every failure message has a button: Try again, a fix, or Copy details.

---

## Not in this spec
- **A one-click "copy my files to another drive" tool** for failing drives. Until it exists, the bar opens the drive in File Explorer. This is a feature for the backlog, for the CEO to prioritise.
- **Renaming code identifiers.** Only user-visible words change.
