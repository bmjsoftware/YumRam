@echo off
rem YUMRAM command line (GitHub #20). Usage: yumram --help   Contract: Docs\CLI.md
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%~dp0Cli.ps1" %*
exit /b %ERRORLEVEL%
