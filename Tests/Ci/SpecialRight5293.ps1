#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# One-off (CEO, 22 Dec 2026): Windows' "debug programs" right (SeDebugPrivilege). YUMRAM's own code never asks for it, but the
# .NET part it uses to list programs is said to switch it on. Two questions, answered by counting only:
#   1  is it on in a PowerShell run as administrator, before and after programs are listed?
#   2  what of YUMRAM's work on other programs would no longer be possible without it?
# Every running program is opened with exactly the rights YUMRAM's code asks for, and closed again at once. Nothing is changed,
# paused or ended, and the right to read memory is never asked for. GitHub's machines only.
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
function Get-State{ $l=@(whoami.exe /priv /fo csv /nh | Where-Object { $_ -match 'SeDebugPrivilege' }); if(-not $l.Count){ return 'not there' }; return [string]($l[0] | ConvertFrom-Csv -Header Name,Text,State).State }
'Machine: {0}; account runs as administrator: {1}' -f [Environment]::OSVersion.VersionString,([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
'The right at the start: {0}' -f (Get-State)
$null=[Diagnostics.Process]::GetProcesses().Length
'After programs were listed: {0}' -f (Get-State)

Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class RightCount {
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    public static bool Opens(uint access, int pid) { IntPtr h = OpenProcess(access, false, pid); if (h == IntPtr.Zero) return false; CloseHandle(h); return true; }
}
'@
$kinds=[ordered]@{
    'look (name, path, times): 0x1000'=0x1000; 'CPU care, priority: 0x1200'=0x1200; 'free memory: 0x1100'=0x1100
    'pause (ransomware guard): 0x1800'=0x1800; 'end a program: 0x1001'=0x1001 }
$list=@([Diagnostics.Process]::GetProcesses() | Where-Object { $_.Id -gt 4 -and $_.Id -ne $PID } | ForEach-Object { [pscustomobject]@{Id=$_.Id;Name=$_.ProcessName} })
function Measure-All{ $r=@{}; foreach($k in $kinds.Keys){ $r[$k]=@{}; foreach($p in $list){ $r[$k][$p.Id]=[RightCount]::Opens([uint32]$kinds[$k],$p.Id) } }; return $r }
[Diagnostics.Process]::EnterDebugMode(); 'Switched on for the first count: {0}' -f (Get-State); $on=Measure-All
[Diagnostics.Process]::LeaveDebugMode(); $off1=Get-State; 'Switched off for the second count: {0}' -f $off1; $off=Measure-All
# Programs that ended meanwhile would look like a difference: they are left out.
$null=[Diagnostics.Process]::GetProcesses().Length; 'After programs were listed once more: {0}' -f (Get-State)
$still=@{}; foreach($p in [Diagnostics.Process]::GetProcesses()){ $still[$p.Id]=$true }; $list=@($list | Where-Object { $still.ContainsKey($_.Id) })
'{0} programs counted' -f $list.Count
foreach($k in $kinds.Keys){
    $a=@($list | Where-Object { $on[$k][$_.Id] }); $b=@($list | Where-Object { $off[$k][$_.Id] }); $lost=@($list | Where-Object { $on[$k][$_.Id] -and -not $off[$k][$_.Id] })
    '{0}: with the right {1}, without it {2}; only with it: {3}' -f $k,$a.Count,$b.Count,$(if($lost.Count){ (@($lost | Group-Object Name | Sort-Object Count -Descending | ForEach-Object { '{0} x{1}' -f $_.Name,$_.Count }) -join ', ') }else{ 'none' })
}
if($off1 -match '(?i)^enabled'){ 'The right could not be switched off, so the second count says nothing.'; exit 1 }
'SpecialRight5293 counted.'
