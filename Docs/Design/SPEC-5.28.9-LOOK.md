# Build spec for 5.28.9: focus ring, status shapes, score reasons, tray status

The CEO approved these on 12 December 2026, and they come from `LOOK-2026-12.md` (A2, A3, C1, C2). This page is what Engineering builds from and QA tests against. Each part ends with **Done when**: the checks QA runs.

Two rules hold for all four parts:
- No change to what YUMRAM does. These are looks, words and one tray behaviour.
- Calm words. "Fix this" and "Protection is off" are fine; nothing scarier than that.

---

## A2. One keyboard focus ring

### Today
- `FocusVisualStyle="{x:Null}"` switches Windows' focus outline off in 8 places: `Theme.xaml` at 116 (Button) and 286 (Switch), `MainWindow.xaml:28` (NavButton), `Security.xaml:22`, `Settings.xaml:16` and `:75`, `About.xaml:22`, and `Diagnostics.xaml:21`.
- Some templates draw their own focus mark instead by changing the border on `IsKeyboardFocused`: `Theme.xaml:124` (accent-hover border, which looks like hover), `Theme.xaml:310` (switch track), `Diagnostics.xaml:33`, `Settings.xaml:90` and `Uninstaller.xaml:123`.
- `PrimaryButton` gets a 1 px white border, which is thin and invisible on light themes.

### Build
1. Add one focus-ring style to `Theme.xaml`. WPF only shows a `FocusVisualStyle` when focus came from the keyboard, which is what we want; mouse clicks show nothing.

```xml
<Style x:Key="YumFocusRing">
  <Setter Property="Control.Template"><Setter.Value><ControlTemplate>
    <Grid Margin="-3" SnapsToDevicePixels="True">
      <Rectangle RadiusX="6" RadiusY="6" Stroke="{StaticResource Text}" StrokeThickness="2"/>
      <Rectangle RadiusX="5" RadiusY="5" Margin="2" Stroke="{StaticResource Bg}" StrokeThickness="1"/>
    </Grid>
  </ControlTemplate></Setter.Value></Setter>
</Style>
```

   - The outer ring is 2 px in the main text colour. The inner ring is 1 px in the page colour, so the ring shows on any fill: on a filled accent button, on a light card and on a dark card.
   - It sits 3 px outside the control, so it never covers the text.
   - Radius 6 follows the 4 px controls. Add `YumFocusRingCard` with radius 10 for cards and list rows with 8 px corners, if any can take focus.
2. Replace every `FocusVisualStyle="{x:Null}"` in the list above with `{StaticResource YumFocusRing}`. Also set it in the default styles for CheckBox, ComboBox, TextBox (outer ring only; the caret already shows focus), ListViewItem, ListBoxItem, TreeViewItem, TabItem and Expander, and on Hyperlinks in TextBlocks.
3. Remove the template triggers that faked focus by changing the border: `Theme.xaml:124`, `Theme.xaml:310`, `Diagnostics.xaml:33` and `Settings.xaml:90`, plus the 1 px white border trigger in `PrimaryButton`. Hover stays as it is, so hover and focus now look different.
   - `Uninstaller.xaml:123` (the link) keeps its colour change and also gets the ring.
4. Nav items: the ring goes round the whole nav row. The selected page keeps its own marker, so a focused but not selected row shows only the ring.
5. If a sticky bar or info bar would cover the focused control, the page scrolls it into view (`BringIntoView` on `GotKeyboardFocus` inside ScrollViewers). This is WCAG 2.4.11.

### Done when
- Press Tab from the start of every page. Every control that can be clicked shows the same ring, in the following themes:
  - Dark, Light, Bubblegum, Bubblegum light and OLED black.
  - One more dark theme and one more light theme.
- No control is skipped silently.
- A mouse click shows no ring.
- On a filled button (Check my PC, Fix them) the ring is plainly visible around the button, in both light and dark themes.
- Hover and keyboard focus look different on the same button.
- The ring is never cut off at the edge of a card, except where a ScrollViewer edge clips it by 1–3 px. Log those, but they don't block the release.

---

## A3. Every status shows a shape, a word and a colour

### Today
- Statuses are coloured words (Health's `HSt`, the Detailed list's Status column, Security, Overview, VPN, Updates, Startup) or coloured dots (`Diagnostics.xaml:71`).
- On the light themes, the status colours `Success 15803D`, `Warning B45309` and `Danger DC2626` all have **the same lightness**: luminance 0.159, 0.159 and 0.167. Without hue, which is how red-green colour blindness sees them (about 1 man in 12), all three look the same.

### Build
1. **One status look, used everywhere.**
   - Add a style `StatusBadge` to `Theme.xaml`: an icon glyph (`IconFont`, 16 px) followed 6 px later by the word (14 px SemiBold), both in the status colour.
   - Add one helper in `UI/` that every page calls, for example `Get-YumStatusLook -State <state>`. It returns the glyph, the colour role and the default word.

| State in code | Word | Glyph | Shape | Colour role |
|---|---|---|---|---|
| `Good` | Good | `E930` | circle with check | Success |
| `Warning` | Worth a look | `E7BA` | triangle with ! | Warning |
| `Bad` | Fix this | `EA39` | circle with X | Danger |
| `Info` | Info | `E946` | circle with i | Info |
| Known problem (`Known`) | Known problem | `E946` | circle with i | Muted |
| Off, not checked, not tested | the page's own word | `EA3A` | empty circle | Muted |

   - All glyphs exist in Segoe Fluent Icons (Windows 11) and Segoe MDL2 Assets (Windows 10).
   - Words come from the item (`StateText`), so a page may say "Turned off" or "Up to date". **The shape always comes from the state, never from the word.**

2. **Screen readers** read the word once, never the icon character. Set `AutomationProperties.Name` on the badge to the word, and hide the glyph TextBlock from the accessibility tree.

3. **Where, in this release:**
   - Health: Simple cards (`HSt`), the Detailed list's Status column and the side panel.
   - Security: every protection row.
   - Overview: the status line and every check row.
   - VPN: the connection state (Connected = Good, Not connected = Off, Problem = Fix this).
   - Updates and Startup: the status chips.
   - Diagnostics: replace the coloured dot (`Diagnostics.xaml:71`) with the badge.

   Other pages switch over when they are next touched. Log any you find in QA, but they don't block 5.28.9.

4. **Light-theme status colours: different lightness.** Change `$lightStatus` in `Get-YumThemeRoleSet` (`UI/Themes.ps1`):

| Role | Now | New | Luminance |
|---|---|---|---|
| Success | `15803D` | `14532D` (deep green) | 0.159 → 0.065 |
| Warning | `B45309` | `92400E` (deep amber-brown) | 0.159 → 0.098 |
| Danger | `DC2626` | `C81E1E` (red) | 0.167 → 0.133 |

   - Green is now clearly the darkest, so Good and Fix this differ in lightness as well as hue.
   - All three still read as green, amber and red, and pass 4.5:1 on every light background. REVIEW #5 raises status text to 4.5 in 5.28.8.
   - In three light themes (Bubblegum light, Midnight light, Crimson light) the contrast repair darkens Danger to about `B01A1A`. I checked that the Success/Danger gap stays at least 1.3:1 there; today it is 1.04:1.
   - Warning and Danger stay close in lightness, because Danger can't get any lighter and still pass 4.5:1. The shape tells them apart.
   - Leave `SuccessLight`, `WarningLight` and `DangerLight` as they are.
   - Dark themes don't change: green `4ADE80` and red `F87171` already differ (luminance 0.55 vs 0.33).

5. **Add a test** in `Tests/`: in every light theme after the contrast repair, Success vs Danger is at least **1.3:1**, and each status colour is at least 4.5:1 on Bg, Bg2, Surface, Surface2, Surface3 and Hover.

### Done when
- Every place in step 3 shows shape + word + colour, in Light and Dark.
- In a greyscale screenshot (Windows Settings > Accessibility > Colour filters > Greyscale), on Light:
  - Good, Worth a look and Fix this can still be told apart by shape.
  - Good and Fix this also look different in lightness.
- Narrator reads "Fix this", not a symbol name or a box character.
- The new test passes in every light theme.

---

## C1. The Health score lists what's lowering it

### Today
- The score is 100 minus 15 for each "Fix this" (at most 60) and minus 5 for each "Worth a look" (at most 35), from `Get-YumHealthScore` in `Core/HealthCheck.ps1`.
- The score card shows the number, a label and counts, but not which items cost points. That makes a score feel alarming and unexplained, which is the main complaint about Wise Care 365's Health Index.

### Build
1. In the score card (`Health.xaml`, the `Grid.Column="1"` StackPanel), below `Detail` and above the progress bar, add a short list headed **"What's lowering your score"** (Caption style, muted).
2. One row per item with State `Bad` or `Warning`, Bad first, then Warning, each group in list order. Each row has:
   - The status badge from A3, the icon only, 16 px.
   - The item's `Name`, in body text.
   - The points it costs, right-aligned and muted: "−15" or "−5".
   - The item's button, the same text and action as its card (`ActionText`, which becomes the fix verb with REVIEW #1). It is a small `GhostButton`, not a filled one; the page keeps one filled button.
3. Show **at most 3 rows**. If there are more, a last line "and 4 more below" scrolls to the first of them in the list. Clicking a row's name also scrolls to and selects that item.
4. When the caps apply (more than 4 problems, or more than 7 things worth a look), add one muted line under the rows: "Problems count for up to 60 points, things worth a look up to 35."
5. Known problems never cost points. If there are any, add one muted line: "2 known problems don't count."
6. Special cases:
   - **Score 100:** "Nothing is lowering your score." in the Success colour with the Good shape, and no rows.
   - **Not checked yet, or checking:** the list is hidden. The card shows what it shows today.
   - **Simple view:** same list. In All details the list is also there, because both views share the score card.
7. Accessibility:
   - Each row's name for screen readers is "Name, costs 15 points".
   - The heading uses `AutomationProperties.HeadingLevel` 2, if the .NET version allows it; otherwise leave it.

### Done when
- With a known setup (for example one drive at 93% full = Fix this, and one Worth a look):
  - The score is 80.
  - The list shows the two rows in that order with −15 and −5.
  - Each button does the same as the same item's card button.
- With 6 problems, the list shows 3 rows, "and 3 more below", and the cap line. The score matches `Get-YumHealthScore`.
- Mark one problem as known: its row disappears, the score goes up by 15, and "1 known problem doesn't count" appears. The singular wording must be right.
- At 100, only "Nothing is lowering your score." shows.

---

## C2. The tray icon shows when protection is off

### Today
- The tray icon is the memory percentage, coloured by memory level (`UI/Tray.ps1`, `New-YumTrayIconHandle`).
- The tooltip reads "YUMRAM: 42% used, 9.1 GB free (monitoring)". The tray never says when protection is off.
- The Windows Security complaint we want to avoid is a tray icon and app that disagree.

### Build
1. **What counts.** Only protection problems that leave the PC open right now:
   - YUMRAM's real-time protection is off.
   - Ransomware guard is off after the user turned it on (`Test-YumRansomGuardOn`).
   - The threat database is older than the Health check's "Fix this" limit.

   Not memory, disk, updates or "Worth a look". The tray is for "you need to act".
2. **One source of truth.** The tray reads the same checks the Security page and Health use (`Get-YumSecurityChecks`), never its own copy, so the tray, Security and Health always agree.
   - Re-check every 60 seconds, as a cheap check that never starts a full health check.
   - Re-check at once after any protection switch changes in YUMRAM.
3. **The icon:**
   - The memory number stays.
   - Add a badge in the top-right corner, about half the icon's size: a filled circle in the Danger colour, a 1 px outline in the icon's background colour, and a white "!" drawn in the badge.
   - Draw it at the tray icon's real size (`SmallIconSize`), so it stays sharp at 125%, 150% and 200%.
4. **The tooltip** (63 characters at most on .NET Framework): when a problem counts, the tooltip names it instead of memory.
   - "YUMRAM: real-time protection is off. Click to fix." (51 characters)
   - "YUMRAM: ransomware guard is off. Click to fix."
   - "YUMRAM: threat database is out of date. Click to fix."
   - With more than one: "YUMRAM: 2 protection problems. Click to fix."
5. **Clicking the icon** while a problem counts opens YUMRAM on the Security page, with the problem's row scrolled into view and focused (A2 ring). Without a problem, the click does what it does today.
6. **The tray menu's first item**, only while a problem counts, does the fix directly: "Turn real-time protection back on", or "Update the threat database".
   - Turning protection on needs no confirm (REVIEW safety rule 1).
   - When it's done, the badge goes away on the next check.
7. **One notification per change, never repeated.**
   - When protection goes from on to off, show one balloon: title "Real-time protection is off", text "Click to turn it back on."
   - No balloon again until it has been on and gone off again.
   - Respect Windows "Do not disturb", which Windows already does for balloons.
   - If the user turned it off themselves inside YUMRAM, still show the badge and tooltip, but no balloon.
8. **When everything is fine,** the icon and tooltip are exactly as today.

### Done when
- Turn real-time protection off in YUMRAM:
  - Within 60 seconds, or at once, the badge appears.
  - The tooltip reads the line above.
  - Security and Health both show the same problem.
  - No balloon appears, because the user did it.
- Turn it on from the tray menu item: the badge goes, and Security shows it on.
- Protection stopped by something other than the user shows exactly one balloon.
- The badge is sharp at 100%, 150% and 200% display scale, in the light and dark taskbar.
- With no protection problem, the tray looks and reads exactly as in 5.28.8.

---

## Order and size

| Part | Size | Depends on |
|---|---|---|
| A3 light status colours + test | S | REVIEW #5 (status text 4.5:1, 5.28.8) |
| A2 focus ring | S–M | — |
| A3 status badge on the pages listed | M | — |
| C1 score reasons | S–M | A3 badge; REVIEW #1 for the fix verbs, otherwise "Open …" until then |
| C2 tray status | M | A3 shapes are not needed; the badge is drawn |

If time runs short, ship A2, A3 and C1. C2 is the one that can move to the next release without leaving anything half done.
