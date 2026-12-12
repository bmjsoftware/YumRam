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
function Start-YumAsDesktopUser { param($File,$Arguments,$WorkingDirectory,[switch]$Hidden) (Start-Process -FilePath $fake2 -WindowStyle Hidden -PassThru).Id }
Assert-That ($null -eq (Invoke-YumWingetAsDesktopUser -Winget $fake -Arguments @('upgrade','--id','DenoLand.Deno') -TimeoutMinutes 1)) 'A run that leaves no result gives way to the plain one-account note.'; Pass
Remove-Item Function:\Start-YumAsDesktopUser; . (Join-Path $repoRoot 'Core\StartupDelay.ps1')
$sd=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\StartupDelay.ps1'))
Assert-That ($sd -match 'CreateEnvironmentBlock\(out env, nt, false\)' -and $sd -match 'flags \|= 0x400') 'winget gets the user''s own environment (their TEMP for downloads).'; Pass
Assert-That ($sd -match 'si\.flags = 1; si\.show = 0; flags = 0x10' -and $sd -match '\[switch\]\$Hidden') 'The normal-rights start can run winget without a window.'; Pass
$up=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\UpdatesPage.ps1'))
Assert-That ($up -match "'Core\\StartupDelay\.ps1'" -and ([regex]::Matches($up,'Invoke-YumWingetUpgrade [^\r\n]*-Name \(\[string\]\$a\.Name\)')).Count -eq 2) 'Update all loads the normal-rights start and passes each program''s name.'; Pass
} finally { Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue }
Assert-That ($sw.Elapsed.TotalSeconds -lt 60) ('All checks within 60 s (took {0:N1} s).' -f $sw.Elapsed.TotalSeconds)
"WingetUpdateAllTest passed ($n checks, {0:N1} s)." -f $sw.Elapsed.TotalSeconds