## YUMRAM 5.29.3 - A cleaner program file

> **Windows may say "Windows protected your PC" when you run the installer.** Windows shows this for new programs that are not code-signed, and YUMRAM isn't signed yet. If you downloaded it from this page, click **More info**, then **Run anyway**. You can check the download against `SHA256SUMS.txt` below, and all the code is on this page to read.
>
> **If Microsoft Defender names a threat, that is something else: don't override it.**

**About 5.29.2:** Microsoft Defender can remove YUMRAM 5.29.2. We have sent that version to Microsoft for a check and are waiting for the answer. While looking into it we found and fixed the things below. We can't promise that Defender treats 5.29.3 differently on every PC.

- **YUMRAM.exe and the installer show their real build date.** Since 5.29.0 the date inside them was made up from the
  file's contents, so 5.29.2 said it was built in 1997. It is now the date and time of the code it was built from, and
  anyone can still build the same files again and compare them.
- **Updates are prepared in YUMRAM's own folder.** YUMRAM used to download and unpack an update in Windows' temporary
  folder and start it from there. It now uses its own folder and cleans it up afterwards. The update to 5.29.3 itself
  still goes the old way; every update after it goes the new way.
- **YUMRAM.exe starts YUMRAM in a simpler way.** An extra "hidden window" setting it did not need is gone. Nothing
  changes on your screen.
- **Every release is now checked with Microsoft Defender before it is published.** If Defender finds something, or the
  check can't finish, that version isn't published.

If you're coming from 5.29.1 or earlier, this update also includes everything in 5.29.2:
https://github.com/bmjsoftware/YumRam/releases/tag/v5.29.2

If you're coming from 5.29.0 or earlier, it also includes everything in 5.29.1:
https://github.com/bmjsoftware/YumRam/releases/tag/v5.29.1

If you're coming from 5.28.9, it also includes everything in 5.29.0:
https://github.com/bmjsoftware/YumRam/releases/tag/v5.29.0

If YUMRAM helps you, a star on GitHub helps other people find it.