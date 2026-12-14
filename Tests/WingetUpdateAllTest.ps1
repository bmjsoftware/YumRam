#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.8 (GitHub #56): what the real Update all run on 5.28.7 showed - programs installed for one Windows account
# (0x8A15007D) are retried with the signed-in user's normal rights from the administrator copy; winget's codes come
# in plain words with what to do; "needs administrator rights" is never said when YUMRAM already has them; and a
# program listed as x86 and x64 under one ID is updated as the build it is.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$n=0; function Pass { $script:n++ }
$sw=[Diagnostics.Stopwatch]::StartNew()
$d=Join-Path $env:TEMP ('yum-wg56-'+[guid]::NewGuid().ToString('N').Substring(0,8)); [void][IO.Directory]::CreateDirectory($d)
try{
# --- (1) installed for one account: explained, not "needs administrator", marked for the normal-rights retry
foreach($c in 0x8A15007D,0x8A150056){ $r=Get-YumWingetResult -Code ([int]$c -bor 0) -Elevated
    Assert-That ($r.AsUser -and -not $r.TryAdmin -and -not $r.Ok -and $r.Text -match 'your Windows account only' -and $r.Text -notmatch 'needs administrator') ('{0}: one account, plain words: {1}' -f $r.Hex,$r.Text) }; Pass
Assert-That ((Get-YumWingetResult -Code ([int]0x8A150019 -bor 0)).TryAdmin) '0x8A150019 (command needs administrator) is still retried as administrator from the normal copy.'; Pass

# --- (2) every winget code in plain words with what to do - never a bare "winget reported 0x..."
$codes=@(0x8A150008,0x8A150010,0x8A150011,0x8A150014,0x8A15002B,0x8A15002D,0x8A15002E,0x8A15003A,0x8A15004F,0x8A150068,0x8A15006D,0x8A150041,0x8A15000A,0x8A150045,0x8A150049,0x8A150086,0x8A15007D,0x8A150056,0x8A150101,0x8A150102,0x8A150105,0x8A150107,0x8A12345F)
foreach($c in $codes){ $r=Get-YumWingetResult -Code ([int]$c -bor 0)
    Assert-That ($r.Text -and $r.Text -notmatch 'winget reported' -and $r.Text.Trim().EndsWith('.') -and $r.Text.Length -le 260) ('{0} in plain words: "{1}"' -f $r.Hex,$r.Text) }; Pass
$u=Get-YumWingetResult -Code ([int]0x8A12345F -bor 0)
Assert-That ($u.Text -match '0x8A12345F' -and $u.Text -match 'Update again later|check for updates') 'An unknown code still says what to do, and names the code for support.'; Pass

# --- (3) OpenOffice 1603 when YUMRAM is already administrator: close the program, no second "as administrator" try
$a=Get-YumWingetResult -Code ([int]0x8A150006 -bor 0) -InstallerCode 1603 -Elevated
Assert-That (-not $a.TryAdmin -and $a.Text -match 'already has administrator rights' -and $a.Text -match 'close it') ('1603 as administrator: "{0}"' -f $a.Text); Pass
$b=Get-YumWingetResult -Code ([int]0x8A150006 -bor 0) -InstallerCode 1603
Assert-That ($b.TryAdmin -and $b.Text -match 'administrator') '1603 without administrator rights is still retried as administrator.'; Pass
Assert-That (-not (Get-YumWingetResult -Code -1 -Elevated).TryAdmin) 'Already administrator: nothing is retried "as administrator".'; Pass

# --- (4) x86 / x64 under one ID: the build comes from the name and goes to winget
$cases=@{ 'Microsoft Windows Desktop Runtime 10.0.15 (x86)'='x86'; 'Microsoft Windows Desktop Runtime 10.0.16 (x64)'='x64'; 'Some Tool (arm64)'='arm64'; 'Other Tool 64-bit'='x64'; 'Deno'=''; 'FFmpeg for yt-dlp'=''; 'x86 Emulator Pro'='' }
foreach($k in $cases.Keys){ Assert-That ((Get-YumWingetArchitecture -Name $k) -eq $cases[$k]) ('Build of "{0}" = "{1}" (got "{2}")' -f $k,$cases[$k],(Get-YumWingetArchitecture -Name $k)) }; Pass
$g=@(Get-YumWingetUpgradeArguments -Id 'Microsoft.DotNet.DesktopRuntime.10' -Source 'winget' -Version '10.0.16' -Architecture 'x86')
Assert-That (($g -join ' ') -match '--architecture x86') 'winget is told to update the x86 build.'; Pass
Assert-That ((@(Get-YumWingetUpgradeArguments -Id 'A.B' -Architecture 'mips') -join ' ') -notmatch 'architecture') 'An unknown build is never passed on.'; Pass

# --- (5) the normal-rights retry: only from the administrator copy, only after the one-account code, never unsafe text
$fake=Join-Path $d 'winget.cmd'; [IO.File]::WriteAllText($fake,"@exit /b -1978335107`r`n")   # 0x8A15007D
$script:Retried=0
function Test-YumIsElevated { $true }
function Invoke-YumWingetAsDesktopUser { param($Winget,$Arguments,$Stop,$TimeoutMinutes) $script:Retried++; $script:RetryArgs=@($Arguments); $r=Get-YumWingetResult -Code 0; $r | Add-Member -NotePropertyName RanAsUser -NotePropertyValue $true -Force; $r }
$r=Invoke-YumWingetUpgrade -Winget $fake -Id 'DenoLand.Deno' -Source 'winget' -Version '2.9.9' -Name 'Deno' -TimeoutMinutes 1
Assert-That ($script:Retried -eq 1 -and $r.Ok -and [bool]$r.RanAsUser -and ($script:RetryArgs -join ' ') -match '^upgrade --id DenoLand\.Deno --exact --source winget --version 2\.9\.9') 'Administrator copy: a one-account program is updated again with the user''s normal rights, same command.'; Pass
function Test-YumIsElevated { $false }
$r=Invoke-YumWingetUpgrade -Winget $fake -Id 'DenoLand.Deno' -Name 'Deno' -TimeoutMinutes 1
Assert-That ($script:Retried -eq 1 -and $r.AsUser -and -not $r.Ok) 'Normal copy: no second run; the plain one-account note is shown.'; Pass
Remove-Item Function:\Test-YumIsElevated,Function:\Invoke-YumWingetAsDesktopUser
. (Join-Path $repoRoot 'Core\DeviceUpdates.ps1'); . (Join-Path $repoRoot 'Core\Elevation.ps1')
Assert-That ($null -eq (Invoke-YumWingetAsDesktopUser -Winget $fake -Arguments @('upgrade','--id','A&calc'))) 'Nothing but plain words reaches the command line.'; Pass
Assert-That ($null -eq (Invoke-YumWingetAsDesktopUser -Winget 'C:\nope\"x.exe' -Arguments @('upgrade'))) 'An odd or missing winget path is refused.'; Pass
# QA 2026-12-12: the no-prompt copy's TEMP is a protected folder under Program Files the user cannot write to.
$saveTemp=$env:TEMP; $env:TEMP=(Join-Path $env:ProgramFiles 'BMJ Software\YUMRAM NoPrompt\S-1\Runtime\Temp')
try{ $ut=Get-YumDesktopUserTempFolder; Assert-That (-not $ut.StartsWith($env:ProgramFiles,[StringComparison]::OrdinalIgnoreCase) -and $ut -ieq (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'Temp')) ('The normal-rights output goes to the user''s own temp folder: {0}' -f $ut) }finally{ $env:TEMP=$saveTemp }; Pass
$dv=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\DeviceUpdates.ps1'))
Assert-That ($dv -match 'Join-Path \(Get-YumDesktopUserTempFolder\) \(''yumram-winget-user-' -and $dv -notmatch 'Join-Path \$env:TEMP \(''yumram-winget-user-') 'The output path never comes from YUMRAM''s own TEMP.'; Pass
# No result from the normal-rights run (it could not write, or ended early) = the plain one-account note, not "code 1".
$fake2=Join-Path $d 'nothing.cmd'; [IO.File]::WriteAllText($fake2,"@exit /b 1`r`n")
Add-YumDesktopUserType; $cmdExe=Join-Path $env:WINDIR 'System32\cmd.exe'
# The stand-in starts with this test's own rights (a test cannot borrow the desktop's token), in a job like the real one.
function Start-YumAsDesktopUser { param($File,$Arguments,$WorkingDirectory,[switch]$Hidden,[switch]$InJob) [YumStart.DesktopUser]::StartInJob($cmdExe,('/d /c "{0}"' -f $fake2),$null,$true,$false) }
Assert-That ($null -eq (Invoke-YumWingetAsDesktopUser -Winget $fake -Arguments @('upgrade','--id','DenoLand.Deno') -TimeoutMinutes 1)) 'A run that leaves no result gives way to the plain one-account note.'; Pass
Remove-Item Function:\Start-YumAsDesktopUser; . (Join-Path $repoRoot 'Core\StartupDelay.ps1')

# --- (5b) 5.28.9 (H, CEO; QA: a reused process id): the normal-rights run is ONE job object. Stop and the time limit end
#     exactly the processes in it - a process outside it survives even when its parent id is the run's; a normal end
#     leaves what the run opened; YUMRAM closing mid-run ends what is left. No parent-id search, no Kill() by id.
$kidOf={ param([int]$ParentId,[string]$Name) $t=[Diagnostics.Stopwatch]::StartNew()
    while($t.Elapsed.TotalSeconds -lt 20){ $k=@(Get-CimInstance Win32_Process -Filter ("ParentProcessId={0}" -f $ParentId) | Where-Object { $_.Name -ieq $Name }); if($k.Count){ return [Diagnostics.Process]::GetProcessById([int]$k[0].ProcessId) }; Start-Sleep -Milliseconds 200 }
    throw ('No {0} started under {1}.' -f $Name,$ParentId) }
$gone={ param($P) $P.WaitForExit(5000) }
# a) Stop: winget's stand-in (waitfor, which waits until it is ended) and the cmd around it both end.
$script:runRoot=$null; $script:runKid=$null
function Start-YumAsDesktopUser { param($File,$Arguments,$WorkingDirectory,[switch]$Hidden,[switch]$InJob)
    $r=[YumStart.DesktopUser]::StartInJob($File,$Arguments,$WorkingDirectory,$true,$false)
    $script:runRoot=[Diagnostics.Process]::GetProcessById($r.Pid); $script:runKid=& $kidOf $r.Pid 'waitfor.exe'; return $r }
$waitfor=Join-Path $env:WINDIR 'System32\waitfor.exe'
$stopNow=[hashtable]::Synchronized(@{Stop=$true})
$r=Invoke-YumWingetAsDesktopUser -Winget $waitfor -Arguments @('YumramJobTest'+[guid]::NewGuid().ToString('N').Substring(0,8)) -Stop $stopNow -TimeoutMinutes 1
Assert-That ($null -ne $r -and -not $r.Ok -and (& $gone $script:runKid) -and (& $gone $script:runRoot)) 'Stop ends the run''s whole job: winget''s stand-in and its cmd.'; Pass
# b) A normal end: the result is read; the run's job is let go.
function Start-YumAsDesktopUser { param($File,$Arguments,$WorkingDirectory,[switch]$Hidden,[switch]$InJob) [YumStart.DesktopUser]::StartInJob($File,$Arguments,$WorkingDirectory,$true,$false) }
$r=Invoke-YumWingetAsDesktopUser -Winget (Join-Path $env:WINDIR 'System32\PING.EXE') -Arguments @('127.0.0.1') -TimeoutMinutes 1
Assert-That ($null -ne $r -and $r.Ok -and [bool]$r.RanAsUser) 'A run that ends by itself gives its result.'; Pass
Remove-Item Function:\Start-YumAsDesktopUser; . (Join-Path $repoRoot 'Core\StartupDelay.ps1')
# c) QA's case: a process whose parent id is the run's, but which is NOT in the run's job, survives Stop.
$root=Start-Process -FilePath $cmdExe -ArgumentList '/d /c ping -n 60 127.0.0.1 >nul' -WindowStyle Hidden -PassThru
$outside=& $kidOf $root.Id 'PING.EXE'   # started before the job existed, so outside it
$j=[YumStart.JobRun]::Adopt($root.Id); $j.Kill()
$survived=-not $outside.HasExited
try{ Assert-That ((& $gone $root) -and $survived) 'Stop ends only the job: a program with the run''s parent id outside the job keeps running.' }finally{ try{ $outside.Kill() }catch{} }; Pass
# d) A normal end leaves what the run opened (an installer that reopens its app); e) YUMRAM closing mid-run ends it.
$j=[YumStart.DesktopUser]::StartInJob($cmdExe,'/d /c start "" /b ping -n 60 127.0.0.1 >nul',$null,$true,$false)
$opened=& $kidOf $j.Pid 'PING.EXE'; $t=[Diagnostics.Stopwatch]::StartNew(); while(-not $j.HasExited -and $t.Elapsed.TotalSeconds -lt 10){ Start-Sleep -Milliseconds 100 }
$j.Release(); Start-Sleep -Milliseconds 700
try{ Assert-That (-not $opened.HasExited) 'After a normal end, what the run opened keeps running.' }finally{ try{ $opened.Kill() }catch{} }; Pass
$j=[YumStart.DesktopUser]::StartInJob($cmdExe,'/d /c ping -n 60 127.0.0.1 >nul',$null,$true,$false)
$left=& $kidOf $j.Pid 'PING.EXE'; $j.Dispose()
Assert-That (& $gone $left) 'If YUMRAM closes mid-run, Windows ends what is left of the run.'; Pass
$dv=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\DeviceUpdates.ps1'))
$fn=[regex]::Match($dv,'function Invoke-YumWingetAsDesktopUser \{[\s\S]*?\r?\n\}\r?\n').Value
Assert-That ($fn.Length -gt 500 -and $fn -match 'Start-YumAsDesktopUser [^\r\n]*-InJob' -and $fn -match '\$run\.Kill\(\)' -and $fn -match '\$run\.Release\(\)' -and $fn -notmatch 'ParentProcessId|GetProcessById|Stop-Process|\$p\.Kill') 'The normal-rights run uses its job only - no parent-id search, no ending by process id.'; Pass

# --- (6) QA probe56c: the 32-bit .NET runtime winget's own list leaves out - found by YUMRAM, updated only when safe
$dr='Microsoft.DotNet.DesktopRuntime.10'
$nm=@{ 'Microsoft Windows Desktop Runtime 10.0.15 (x86)'="$dr|10.0.15|x86"; 'Microsoft Windows Desktop Runtime - 10.0.16 (x64)'="$dr|10.0.16|x64"; 'Microsoft .NET Runtime - 8.0.34 (x64)'='Microsoft.DotNet.Runtime.8|8.0.34|x64'; 'Microsoft ASP.NET Core 8.0.34 - Shared Framework (x64)'='Microsoft.DotNet.AspNetCore.8|8.0.34|x64'; 'Microsoft Windows Desktop Runtime 10.0.15'=''; 'Microsoft .NET SDK 10.0.404 (x64)'='' }
foreach($k in $nm.Keys){ $c=ConvertFrom-YumRuntimeEntryName $k; $got=$(if($c){'{0}|{1}|{2}' -f $c.Id,$c.Version,$c.Arch}else{''}); Assert-That ($got -eq $nm[$k]) ('"{0}" -> "{1}" (got "{2}")' -f $k,$nm[$k],$got) }; Pass
# The runtime's own entries, not its parts: a part of 10.0.15 x64 left behind does not count as an x64 copy.
$ent=@([pscustomobject]@{DisplayName='Microsoft Windows Desktop Runtime 10.0.15 (x86)';SystemComponent=0},[pscustomobject]@{DisplayName='Microsoft Windows Desktop Runtime 10.0.16 (x64)';SystemComponent=0},[pscustomobject]@{DisplayName='Microsoft Windows Desktop Runtime - 10.0.14 (x64)';SystemComponent=1},[pscustomobject]@{DisplayName='Microsoft Windows Desktop Runtime 10.0.13 (x86)';SystemComponent=0})
$cp=@(Get-YumRuntimeInstalledCopies -Entries $ent)
Assert-That ((Get-YumRuntimeCopyVersion -Id $dr -Arch 'x86' -Copies @(Get-YumRuntimeInstalledCopies -Entries $ent)) -eq '10.0.15' -and (Get-YumRuntimeCopyVersion -Id $dr -Arch 'arm64' -Copies @(Get-YumRuntimeInstalledCopies -Entries $ent)) -eq '') 'The result check reads that build''s own version ('''' when there is none).'; Pass
$rk=Get-YumRuntimeArchKind -Id 'Microsoft.DotNet.AspNetCore.8'
Assert-That ($rk.Kind -eq 'AspNetCore' -and $rk.Major -eq 8 -and $rk.Folder -eq 'Microsoft.AspNetCore.App' -and $null -eq (Get-YumRuntimeArchKind -Id 'Microsoft.DotNet.SDK.10') -and $null -eq (Get-YumRuntimeArchKind -Id 'Microsoft.VCRedist.2015+.x86')) 'Only the three per-build .NET runtime IDs are handled (VC++ has one ID per build already).'; Pass
Assert-That ($cp.Count -eq 2 -and @($cp | Where-Object { $_.Arch -eq 'x86' })[0].Version -eq '10.0.15' -and @($cp | Where-Object { $_.Arch -eq 'x64' })[0].Version -eq '10.0.16') ('One copy per build, newest: '+(($cp | ForEach-Object { $_.Arch+' '+$_.Version }) -join ', ')); Pass
# winget wraps long lines: the installer link is found across the break, for exactly that build and major.
$show=@('Found Microsoft Windows Desktop Runtime 10.0 [Microsoft.DotNet.DesktopRuntime.10]','Version: 10.0.16','Installer:','  Installer Type: burn','  Installer Url: https://download.microsoft.com/download/91e2a7be/d49dfee0-7254-46d2-b187-d','2a3680c256e/windowsdesktop-runtime-10.0.16-win-x86.exe','  Installer SHA256: 4c2f5f10')
$of=Get-YumRuntimeInstallerOffer -Lines $show -Id $dr -Arch 'x86'
Assert-That ($of -and $of.Version -eq '10.0.16' -and $of.Url -like 'https://download.microsoft.com/*/windowsdesktop-runtime-10.0.16-win-x86.exe') ('The x86 installer is read from a wrapped line: '+$(if($of){$of.Url}else{'none'})); Pass
Assert-That ($null -eq (Get-YumRuntimeInstallerOffer -Lines $show -Id $dr -Arch 'x64')) 'An x86 installer is never taken for the x64 copy.'; Pass
Assert-That ($null -eq (Get-YumRuntimeInstallerOffer -Lines $show -Id 'Microsoft.DotNet.DesktopRuntime.11' -Arch 'x86')) 'An installer of another major is never taken.'; Pass
Assert-That ($null -eq (Get-YumRuntimeInstallerOffer -Lines $show -Id 'Microsoft.DotNet.Runtime.10' -Arch 'x86')) 'A Desktop Runtime installer is never taken for the .NET Runtime.'; Pass
# QA's guard: --force only when the name says the build, it is older in the same major, and that installer exists.
$ok=[pscustomobject]@{Version='10.0.16';Url='https://download.microsoft.com/x/windowsdesktop-runtime-10.0.16-win-x86.exe'}
$x64=[pscustomobject]@{Version='10.0.16';Url='https://download.microsoft.com/x/windowsdesktop-runtime-10.0.16-win-x64.exe'}
$n86='Microsoft Windows Desktop Runtime - 10.0.15 (x86)'
Assert-That (Test-YumRuntimeForceInstall -Id $dr -Name $n86 -Installed '10.0.15' -Target '10.0.16' -Offer $ok) 'All conditions hold: the guarded install is allowed.'; Pass
$no=[ordered]@{
    'arch mismatch'=@{Id=$dr;Name=$n86;Installed='10.0.15';Target='10.0.16';Offer=$x64}
    'no installer for that build'=@{Id=$dr;Name=$n86;Installed='10.0.15';Target='10.0.16';Offer=$null}
    'same version'=@{Id=$dr;Name=$n86;Installed='10.0.16';Target='10.0.16';Offer=$ok}
    'newer installed'=@{Id=$dr;Name=$n86;Installed='10.0.17';Target='10.0.16';Offer=$ok}
    'different major'=@{Id=$dr;Name=$n86;Installed='10.0.15';Target='11.0.1';Offer=[pscustomobject]@{Version='11.0.1';Url='https://x/windowsdesktop-runtime-11.0.1-win-x86.exe'}}
    'name without (x86)'=@{Id=$dr;Name='Microsoft Windows Desktop Runtime - 10.0.15';Installed='10.0.15';Target='10.0.16';Offer=$ok}
    'offer of another version'=@{Id=$dr;Name=$n86;Installed='10.0.15';Target='10.0.17';Offer=$ok}
    'name of another runtime'=@{Id='Microsoft.DotNet.Runtime.10';Name=$n86;Installed='10.0.15';Target='10.0.16';Offer=$ok}
    'not a runtime ID'=@{Id='Contoso.App';Name=$n86;Installed='10.0.15';Target='10.0.16';Offer=$ok}
}
foreach($k in $no.Keys){ $p=$no[$k]; Assert-That (-not (Test-YumRuntimeForceInstall @p)) ('No --force when: '+$k) }; Pass
# Detection end to end with a stand-in winget: the x86 copy behind is offered (once), the current x64 copy is not.
$fw=Join-Path $d 'wgshow.cmd'; [IO.File]::WriteAllText($fw,"@echo off`r`necho Version: 10.0.16`r`necho   Installer Url: https://download.microsoft.com/download/91e2a7be/d49dfee0-7254-46d2-b187-d`r`necho 2a3680c256e/windowsdesktop-runtime-10.0.16-win-%6.exe`r`n")
$cop=@([pscustomobject]@{Id=$dr;Version='10.0.15';Arch='x86'},[pscustomobject]@{Id=$dr;Version='10.0.16';Arch='x64'})
$ru=@(Get-YumRuntimeArchUpdates -Winget $fw -Copies $cop)
Assert-That ($ru.Count -eq 1 -and $ru[0].Id -eq $dr -and $ru[0].Version -eq '10.0.15' -and $ru[0].Available -eq '10.0.16' -and (Get-YumWingetArchitecture -Name $ru[0].Name) -eq 'x86') ('The 32-bit copy winget leaves out is offered: '+(($ru | ForEach-Object { $_.Name+' -> '+$_.Available }) -join '; ')); Pass
$listed=@([pscustomobject]@{Name='Microsoft Windows Desktop Runtime - 10.0.15 (x86)';Id=$dr;Version='10.0.15';Available='10.0.16'})
Assert-That (@(Get-YumRuntimeArchUpdates -Winget $fw -Copies $cop -Listed $listed).Count -eq 0) 'A build winget already lists is not offered twice.'; Pass
# x86 and x64 are two rows (results, selection and the proof never mix them up).
$k86=Get-YumUpdateRowKey $ru[0]; $k64=Get-YumUpdateRowKey ([pscustomobject]@{Id=$dr;Name='Microsoft Windows Desktop Runtime - 10.0.15 (x64)'})
Assert-That ($k86 -eq "$dr|x86" -and $k64 -eq "$dr|x64" -and (Get-YumUpdateRowKey ([pscustomobject]@{Id='DenoLand.Deno';Name='Deno (x64)'})) -eq 'DenoLand.Deno' -and (Get-YumUpdateRowKey @{Id='A.B';Name='B'}) -eq 'A.B') 'Row keys: one per runtime build, one per other program.'; Pass
Assert-That ((New-YumUpdateRow -Area 'Program' -Name 'x' -State 'Warning' -Text '' -Advice '' -Data $ru[0]).Key -ne (New-YumUpdateRow -Area 'Program' -Name 'x' -State 'Warning' -Text '' -Advice '' -Data ([pscustomobject]@{Id=$dr;Name='Microsoft Windows Desktop Runtime - 10.0.15 (x64)'})).Key) 'The x86 and x64 rows can be ticked separately.'; Pass
$fresh=@([pscustomobject]@{Id=$dr;Name='Microsoft Windows Desktop Runtime - 10.0.15 (x64)';Version='10.0.15';Available='10.0.16'})
Assert-That ((Resolve-YumUpdateOutcome -Result (Get-YumWingetResult -Code 0) -Id $dr -Key "$dr|x86" -OldVersion '10.0.15' -Fresh $fresh -Installed '10.0.16') -eq 'Updated') 'The x64 row still waiting does not make the updated x86 row "not updated".'; Pass
Assert-That ((Resolve-YumUpdateOutcome -Result (Get-YumWingetResult -Code 0) -Id $dr -Key "$dr|x64" -OldVersion '10.0.15' -Fresh $fresh -Installed '10.0.15') -eq 'NotChanged') 'The x64 row is judged by the x64 copy.'; Pass
# (b) No matching installer: true words, no "own updater", no administrator retry (that helper has no build choice).
$empty=Join-Path $d 'wgempty.cmd'; [IO.File]::WriteAllText($empty,"@echo off`r`necho Version: 10.0.99`r`n")
$ri=Invoke-YumRuntimeArchInstall -Winget $empty -Id $dr -Name 'Microsoft Windows Desktop Runtime - 10.0.15 (x86)' -Version '10.0.99' -TimeoutMinutes 1
Assert-That (-not $ri.Ok -and -not $ri.TryAdmin -and $ri.Text -match '32-bit copy of this runtime' -and $ri.Text -notmatch 'own updater|installed another way') ('No guarded install, true words: '+$ri.Text); Pass
$dv=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\DeviceUpdates.ps1')); $all=$dv+[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Admin\SystemAdmin.ps1'))
Assert-That ($all -notmatch 'ignore-security-hash' -and ([regex]::Matches($all,"'--force'")).Count -eq 1 -and $dv -match "if\(\`$res\.Hex -eq '0x8A15002B'\)\{ return \(Invoke-YumRuntimeArchInstall") '--force only in the guarded runtime install, never --ignore-security-hash.'; Pass
$sd=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\StartupDelay.ps1'))
Assert-That ($sd -match 'CreateEnvironmentBlock\(out env, nt, false\)' -and $sd -match 'flags \|= 0x400') 'winget gets the user''s own environment (their TEMP for downloads).'; Pass
Assert-That ($sd -match 'si\.flags = 1; si\.show = 0; flags \|= 0x10' -and $sd -match '\[switch\]\$Hidden') 'The normal-rights start can run winget without a window.'; Pass
$up=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\UpdatesPage.ps1'))
Assert-That ($up -match "'Core\\StartupDelay\.ps1'" -and ([regex]::Matches($up,'Invoke-YumWingetUpgrade [^\r\n]*-Name \(\[string\]\$a\.Name\)')).Count -eq 2) 'Update all loads the normal-rights start and passes each program''s name.'; Pass
} finally { Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue }
Assert-That ($sw.Elapsed.TotalSeconds -lt 60) ('All checks within 60 s (took {0:N1} s).' -f $sw.Elapsed.TotalSeconds)
"WingetUpdateAllTest passed ($n checks, {0:N1} s)." -f $sw.Elapsed.TotalSeconds