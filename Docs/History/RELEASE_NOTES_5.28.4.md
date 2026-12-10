## YUMRAM 5.28.4 - Much faster virus scans

- **Scans run on several processor cores at once**: about 5 times faster on a typical PC, and your PC stays usable while it runs.
- **Later full scans are quicker still**: files already found clean that have not changed are skipped. After a threat database update or a YUMRAM update, everything is checked again.
- **Start later is safer** (GitHub #25): an app set to start later can no longer end up not starting at all. That covers YUMRAM starting late, its own Windows start being turned off, an uninstall, or a save failing. Apps are also always opened with your normal rights, never as administrator.
- **Paused background services always come back** (GitHub #24): services YUMRAM pauses while freeing memory are now started again even if YUMRAM was closed suddenly or first started without administrator rights. A service you changed yourself in the meantime is left as you set it.
- **Safer installs and updates** (GitHub #17): the installer and the updater now check every file in the package before unpacking it. If an upgrade fails partway, your previous version is put back complete, and your settings are always kept.
- **Safer quarantine** (GitHub #15): YUMRAM now quarantines only the exact file the scan found. If the file changed or was replaced since, it asks you to scan again. If YUMRAM is closed in the middle of quarantining, putting back or deleting, it finishes cleanly next time, and no file goes missing.
- **Ransomware guard can't freeze the wrong program** (GitHub #18): it now pauses only a program Windows confirms is touching the protected files. A paused program carries on by itself after 2 minutes unless you choose End, even if YUMRAM closes or crashes. The Security page also says when a folder briefly missed changes.
