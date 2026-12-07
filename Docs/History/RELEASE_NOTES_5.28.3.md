## YUMRAM 5.28.3 - VPN page opens again, taskbar icon in your theme's colour

- **Fixed: the VPN page would not open** (it still looked for the removed country button).
- **The taskbar icon follows the theme for real**: Windows remembers a program's taskbar icon and kept showing YUMRAM's first one (purple) whatever theme you picked. Each theme colour now has its own taskbar identity, so the icon changes with the theme. Pinned YUMRAM shortcuts follow too.
- **Theme icons are the theme's colour**: they were shifted from the wrong starting colour, so blue themes came out violet. Midnight is now blue, Forest green, Crimson red.
- **Ransomware guard decoys stay out of sight**: with "show hidden files" on they showed on the desktop; they are now also marked as system files.
- **No more false alarms on YUMRAM itself**: copies of YUMRAM's own files are no longer flagged, and your old "6 found" is checked again once and cleared.
- **The threat database installs reliably**: when GitHub's API is busy it downloads straight from the release and checks it. When the database is old, the Security page shows a clear "Update threat database now" button, and the Health check warning's button updates it in one click.
- **Guard warnings clear themselves**: a warning about a program that has already stopped and whose file is gone (short-lived helpers in Temp) leaves the list by itself.
- **Old YUMRAM shortcuts removed**: shortcuts to a removed copy of YUMRAM are deleted, so only the installed one stays.
