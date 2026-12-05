# YUMRAM 5.27.1 — Stability and reliability fixes

This is a maintenance release focused on correctness and safer packaging.

## Fixes

- **More reliable RAM stability test:** the RAM test uses 64 MiB blocks rather than one potentially oversized .NET Framework array, allowing the full test size to be checked under Windows PowerShell 5.1. If Windows genuinely cannot allocate the blocks, YUMRAM marks RAM as **Not tested** instead of reporting a misleading zero-error pass or implying faulty RAM. CPU or RAM calculation errors already detected remain visible if the test is cancelled or RAM allocation fails.
- **Duplicate-file retention:** YUMRAM refreshes file metadata and orders identical copies by UTC creation time, then by full path. This makes the retained oldest copy deterministic on filesystems with coarse timestamp precision.
- **Release archive integrity:** The ZIP builder derives entry names from normalized full paths and rejects any file outside its staging directory. Release tests verify the executable and application script are included and that user configuration, statistics, and intelligence data are not packaged.

## Compatibility

- Existing user settings and data are preserved by the updater.
- No new permissions or background services are introduced.

## Verify the download

Compare the SHA-256 values for `YUMRAM-Setup-5.27.1.exe` and `YUMRAM-5.27.1.zip` with their entries in `SHA256SUMS.txt`.
