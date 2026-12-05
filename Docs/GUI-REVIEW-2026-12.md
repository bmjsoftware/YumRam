# YUMRAM GUI review, December 2026

YUMRAM's screens compared with the programs people use instead, and with Microsoft's own design rules for Windows 11
(Fluent). The rules at the end are what every page follows from 5.27.4 on.

## Compared with

| Program | What its screen does well | What it does badly |
|---|---|---|
| Windows 11 Settings | Grouped side menu, one-line page titles, cards with a label and a control, nothing shouts | Hides detail several clicks deep |
| Microsoft PC Manager | One big action on Home, a health summary, quiet neutral colours | Little explanation of what a button does |
| CCleaner 7 | New Fluent-style look, light / dark / automatic theme, badges on the menu | Reviews call it unstable, with pushed upsells on every screen |
| Advanced SystemCare 19 | Big score and a single "Scan" button | Gaudy colours, ads, "fix all" with no detail |
| UniGetUI | Clean lists, a toolbar of short verbs with icons, the sidebar can be rearranged | Dense for beginners |
| Revo / IObit Uninstaller | List plus a details pane, a clear "Uninstall" button | Upsell banners; IObit pre-ticks things |
| Bulk Crap Uninstaller | Lots of information in one list, colour plus pattern for colour-blind users | "More functional than attractive", nothing explained |
| System Informer, HWiNFO | Data density, dark mode | Look like 2005, made for experts only |
| Wise Care 365, Glary | Simple and uncluttered | Dated: square edges, many small icons |
| Chris Titus winutil (also PowerShell + WPF) | One window, tabs, quick | Looks like a script, with no explanations |

## YUMRAM: pros (keep these)

1. **It explains everything in plain words.** Every page has a "What is it? / What happens? / Can I undo it?" pane.
   None of the competitors do this; it is YUMRAM's signature.
2. **The layout is the same on every page:** a title, four number cards, a list on the left and details on the right.
   Once you know one page, you know all of them, like Windows Settings.
3. **Status is a word, not only a colour** ("Fix this", "Worth a look", "Good"), so it works for colour-blind people.
   Microsoft asks for this, and BCU has to add patterns to get the same effect.
4. **Nothing is pushed:** no ads, no upsell banners, no pre-ticked risky items.
5. **Themes:** Dark, Light, Follow Windows and more. CCleaner 7 only added light / dark / auto this year.

## YUMRAM: cons (fixed in 5.27.4 unless noted)

1. **Page headers were paragraphs.** They ran 2-3 lines plus a colour legend line, which pushed the content down
   about 60 px on every page. Microsoft says to keep text short, at 50-60 characters a line.
   → One short line under the title. The full explanation and the legend show when you point at it ((i)).
2. **ALL CAPS labels everywhere** ("WHAT IS IT?", "SAFE TO CLEAN", "1 THING TO FIX"). Windows 11 uses sentence case
   everywhere, and caps read as shouting and are slower to read.
   → Sentence case ("What is it?"), semibold, like Windows Settings.
3. **A rainbow of card labels:** each number card had its own label colour (blue, yellow, green, purple), and colour
   then means nothing. Microsoft says to use the accent "sparingly" and keep status colours for status only.
   → Labels are muted grey. Colour is left for status (red / amber / green) and for the one main button.
4. **Emoji and text symbols as icons** (↻ 🔍 📂 ＋ ⏱ 💜 ✓ ⚠). They look different on every PC, can't take the theme's
   colour and look playful. Every professional Windows app uses one line-icon set.
   → Windows' own icon font (Segoe Fluent Icons, or Segoe MDL2 Assets on Windows 10). It ships with Windows and
   follows the theme's colours.
5. **The side menu** was 15 items in 4 groups, some of them mixed. → Regrouped by job in part 1 (Home, Performance,
   Storage, Protection, Insight).
6. **Heavy emphasis:** bold purple titles, an accent border round the Health score, and accent-coloured detail
   titles. → Plain semibold titles (part 1), and the score card uses a normal border.
7. **Corners of 6, 8, 10 and 12 px mixed.** → 4 px on controls and 8 px on cards, as Microsoft specifies (part 1).
8. Warnings such as "Not administrator…" floated as yellow text next to the title. → Disk cleanup now has an info
   bar under the header (warning icon, one sentence, "Restart as administrator"). *(Later: the other pages.)*
9. *(Later)* The status bar at the bottom repeats the sidebar's RAM status.
10. **Disk cleanup tried to be two programs.** A junk cleaner on top and a file finder (biggest folders and files, file
    types, duplicates, tidy up) squeezed underneath, each list half-height. → The file finder was removed (File
    Explorer does that job; "Open in File Explorer" sits in the header). The "Safe to clean" list fills the page next
    to the details pane, and "Done" became a plain button so "Clean selected" is the only filled one.
11. **Overview's right column was five cards of different shapes** that scrolled off the screen (the memory goal was
    below the fold). → Three cards, one job each: *Free up RAM* (button, result, RAM freed), *Automatic care*
    (on/off, goal, mode, game running) and *CPU care*. Labels and controls sit in rows like Windows Settings.

## Do

- **One title (28 semibold) and one short line under it.** Detail goes in a tooltip or in the details pane.
- **Sentence case** for every label, button and heading.
- **Only one filled accent button per page**: the page's main action. Others are outlined or plain text.
- **Icons from Windows' icon font**, 16 px, in the text colour. Use an icon only where it helps you spot something.
- **Short verbs on buttons:** "Clean selected", "Check again", "Uninstall".
- **Status as a word plus a colour**, never colour alone.
- **Spacing on a 4 px grid:** 8 between buttons, 12 between cards, 16 inside a card (Microsoft's values).
- **Neutral surfaces**, with lighter layers for raised things. No pure black outside the OLED theme.
- **Explain in the details pane**, not the header: the pane is YUMRAM's strength.

## Don't

- No emoji in the interface. (In release notes and posts they're fine.)
- No ALL CAPS, no bold for emphasis (use semibold), no long lines of text.
- No colour as decoration: purple is for "you can click this" and "selected", red / amber / green only for status.
- No pushed actions, upsells or pre-ticked risky items. This is what people hate in CCleaner and IObit.
- No text under 12 px (Microsoft's minimum).
- No "Fix all" without showing what will change.

## Sources

Microsoft Learn: Typography, Spacing, Rounded corners, Color, Segoe Fluent Icons font, NavigationView, and Guidelines
for app settings. Reviews: BetaNews (CCleaner 7, ASC 19), Windows Central (PC Manager), Neowin (UniGetUI redesign),
TechRadar (BCU, Glary, Wise Care), NN/g (progressive disclosure), Toptal (dark UI).
