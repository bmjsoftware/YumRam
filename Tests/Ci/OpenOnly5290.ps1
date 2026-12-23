#requires -Version 5.1
# QA, 22 Dec 2026 (CEO, D-042): would Windows let YUMRAM's Quick scan open Windows' own sign-in program for reading?
# GITHUB'S MACHINES ONLY. It stops at once anywhere else.
# It asks Windows for the same rights the scan asks for (0x0410) and gives the answer back at once: open, close, nothing else.
# NOTHING IS READ from any program: there is no reading function in this file. It writes down only yes/no, error numbers and counts.
param([Parameter(Mandatory=$true)][string]$Out,[switch]$Plain)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true' -and -not $Plain){ throw 'GitHub machines only.' }
if(-not (Test-Path 'C:\actions') -and -not (Test-Path 'D:\a') -and -not (Test-Path 'C:\a')){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null; $res=Join-Path $Out $(if($Plain){'plain.txt'}else{'admin.txt'}); [IO.File]::WriteAllText($res,'')
function Say([string]$T){ $l='[{0:HH:mm:ss}] {1}' -f (Get-Date).ToUniversalTime(),$T; [IO.File]::AppendAllText($res,$l+"`r`n"); Write-Output $l }
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class QaOpen {
    [DllImport("kernel32.dll", SetLastError=true)] static extern IntPtr OpenProcess(int access, bool inherit, int pid);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    // 0 = Windows allowed it (closed again at once), otherwise Windows' error number
    public static int Ask(int access, int pid) { IntPtr h = OpenProcess(access, false, pid); if (h == IntPtr.Zero) return Marshal.GetLastWin32Error(); CloseHandle(h); return 0; }
}
'@
$t0=Get-Date; $os=Get-CimInstance Win32_OperatingSystem
$adm=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$ppl='not set'; try{ $ppl=[string](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -ErrorAction Stop).RunAsPPL; if(-not $ppl){ $ppl='not set' } }catch{}
Say ('Machine: {0} build {1}; OpenOnly; administrator: {2}; LSA protection setting: {3}' -f $os.Caption,$os.BuildNumber,$adm,$ppl)
$procs=@(Get-Process); $deb=@(whoami.exe /priv | Where-Object { $_ -match 'SeDebugPrivilege' }); Say ('the right to look into other programs (SeDebugPrivilege) in the account''s list: {0}' -f $(if($deb.Count){($deb[0] -replace '\s+',' ')}else{'no'}))
$word={ param($n) if($n -eq 0){'yes'}else{"no (error $n)"} }
foreach($n in 'lsass','services','winlogon','csrss','MsMpEng'){ $p=@($procs | Where-Object { $_.ProcessName -eq $n })[0]; if(-not $p){ Say ('{0}: not running here' -f $n); continue }; Say ('{0}: opens with the scan''s rights (0x0410): {1}; with the small right (0x1000): {2}' -f $n,(& $word ([QaOpen]::Ask(0x0410,$p.Id))),(& $word ([QaOpen]::Ask(0x1000,$p.Id)))) }
$all=0; $yes=0; $sys=0; $me=(Get-Process -Id $PID).SessionId
foreach($p in $procs){ if($p.Id -le 4 -or $p.Id -eq $PID){ continue }; $all++; if([QaOpen]::Ask(0x0410,$p.Id) -eq 0){ $yes++; if($p.SessionId -ne $me){ $sys++ } } }
Say ('all running programs: {0}; open with the scan''s rights: {1}; of those in another session (Windows'' services): {2}' -f $all,$yes,$sys)
if(-not $Plain){
    Start-Sleep 20
    foreach($log in 'Security','Microsoft-Windows-Windows Defender/Operational','System'){ try{ $ev=@(Get-WinEvent -FilterHashtable @{LogName=$log;StartTime=$t0} -ErrorAction Stop | Where-Object { $_.Message -match 'lsass' }); Say ('Windows'' log "{0}": {1} new line(s) that name lsass{2}' -f $log,$ev.Count,$(if($ev.Count){', event numbers '+((@($ev | ForEach-Object Id | Select-Object -Unique)) -join ', ')})) }catch{ Say ('Windows'' log "{0}": no new lines or not readable' -f $log) } }
    $d=@(try{ Get-MpThreatDetection -ErrorAction Stop | Where-Object { $_.InitialDetectionTime -ge $t0 } }catch{}); Say ('Defender finds during the test: {0}' -f $d.Count)
    # ---- the same without administrator rights
    $f=Join-Path $Out 'plain.txt'; $me2=$PSCommandPath; $null=& runas.exe /trustlevel:0x20000 ('powershell.exe -NoProfile -ExecutionPolicy Bypass -File "{0}" -Out "{1}" -Plain' -f $me2,$Out)
    for($i=0;$i -lt 40;$i++){ Start-Sleep 2; if((Test-Path -LiteralPath $f) -and ([IO.File]::ReadAllText($f)) -match 'all running programs'){ break } }
    if(Test-Path -LiteralPath $f){ foreach($l in [IO.File]::ReadAllLines($f)){ Write-Output ($l -replace '^(\[[^\]]*\]) ','$1 WITHOUT ADMIN: ') } }else{ Say 'NOTE the part without administrator rights did not start; not tested' }
    Say 'SUMMARY: OpenOnly, nothing was read from any program'
}
