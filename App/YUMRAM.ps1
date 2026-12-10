#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
# 5.28.4 (GitHub #16): the no-prompt administrator start runs an admin-only copy of YUMRAM's program files (Program
# Files, written once from Settings). That copy names the user's YUMRAM folder in install-root.txt: settings, logs and
# data stay there, and no code is ever loaded from it. Programs running as the user could otherwise steer this
# administrator PowerShell through their environment, so module paths and Temp point at Windows' own and the
# admin-only copy's folders before anything is loaded (start.cmd already cleared .NET loader variables).
$dataRoot=$root
try {
    $marker=Join-Path $root 'install-root.txt'
    if([IO.File]::Exists($marker)){
        $d=([IO.File]::ReadAllText($marker)).Trim()
        if($d -and [IO.Path]::IsPathRooted($d) -and [IO.Directory]::Exists($d)){ $dataRoot=[IO.Path]::GetFullPath($d).TrimEnd('\') }
        $env:PSModulePath=(Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\Modules')
        $tmp=Join-Path $root 'Runtime\Temp'; if(-not [IO.Directory]::Exists($tmp)){ [void][IO.Directory]::CreateDirectory($tmp) }
        $env:TEMP=$tmp; $env:TMP=$tmp
    }
} catch {}
$env:YUMRAM_DATA=$dataRoot
$log=Join-Path $dataRoot 'YUMRAM.log'

try {
Add-Type -MemberDefinition @'
[DllImport("kernel32.dll")]
public static extern IntPtr GetConsoleWindow();
[DllImport("user32.dll")]
public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
'@ -Name ConsoleWin -Namespace YumRamConsole -ErrorAction Stop
$h=[YumRamConsole.ConsoleWin]::GetConsoleWindow()
if($h -ne [IntPtr]::Zero){[void][YumRamConsole.ConsoleWin]::ShowWindow($h,0)}
} catch {}
try { $entry=('[{0}] YUMRAM launcher process started.' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff')); if(-not(Test-Path -LiteralPath $log)){New-Item -ItemType File -Path $log -Force|Out-Null}; Add-Content -LiteralPath $log -Value $entry -Encoding UTF8; Add-Content -LiteralPath (Join-Path $env:TEMP 'YUMRAM-app-startup.log') -Value $entry -Encoding UTF8 } catch {}
try {
    Add-Content -LiteralPath $log -Value ('[{0}] Bootstrap loading.' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff')) -Encoding UTF8
    . (Join-Path $root 'App\Bootstrap.ps1')
    Add-Content -LiteralPath $log -Value ('[{0}] Bootstrap loaded.' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff')) -Encoding UTF8
} catch {
    try { Add-Content -LiteralPath $log -Value ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff') + ' BOOTSTRAP ERROR: ' + $_.Exception.ToString()) -Encoding UTF8 } catch {}
    exit 1
}
try { Start-YumRamApplication } catch { try { $line=("[{0}] STARTUP ERROR: {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'),$_.Exception.ToString()); Add-Content -LiteralPath $log -Value $line -Encoding UTF8; $tempCopy=Join-Path $env:TEMP 'YUMRAM-app-startup-error.log'; Copy-Item -LiteralPath $log -Destination $tempCopy -Force -ErrorAction SilentlyContinue; Add-Content -LiteralPath (Join-Path $env:TEMP 'YUMRAM-startup.log') -Value $line -Encoding UTF8 } catch {}; exit 1 }
# 5.15.7 (real-PC test): after the window closed, background helper threads kept this process alive for over a minute,
# so the updater timed out and Windows' "start without asking" task would not start YUMRAM again. Everything is saved
# by now (the window's Closed handler), so end the process explicitly.
try { Add-Content -LiteralPath $log -Value ('[{0}] Process exit.' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff')) -Encoding UTF8 } catch {}
[Environment]::Exit(0)
