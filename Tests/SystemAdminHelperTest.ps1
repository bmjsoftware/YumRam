#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.4 (GitHub #16): Windows Update, WinGet, Defender and DNS changes run one fixed, hash-checked administrator helper
# (Core\Admin\SystemAdmin.ps1) instead of a script written to TEMP.
#  1. No feature writes a script and runs it as administrator any more.
#  2. The helper checks every entry itself (IDs, sources, versions, settings, values, GUIDs, IP addresses).
#  3. WinGet: only the exact package arguments; a program path passed in is never used.
#  4. Started for real (without administrator rights): it refuses to work in folders it cannot secure, or (on a
#     runner that is administrator) writes its result into the admin-only results folder.
# Nothing on this PC is changed: the system commands are stand-ins.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig; $script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
$tmp=Join-Path $env:TEMP ('yum-sysadm-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
try{
    # ---- 1. No script written to TEMP and run as administrator
    foreach($f in 'Core\DeviceUpdates.ps1','Core\Dns.ps1','Core\Defender.ps1'){
        $t=[IO.File]::ReadAllText((Join-Path $repoRoot $f))
        Assert-That ($t -notmatch '-Verb RunAs' -and $t -match 'Start-YumSystemAdmin') ('{0} runs its administrator work through the fixed helper.' -f $f)
    }
    $helper=Join-Path $repoRoot 'Core\Admin\SystemAdmin.ps1'
    $pe=$null; [void][System.Management.Automation.Language.Parser]::ParseFile($helper,[ref]$null,[ref]$pe); Assert-That (@($pe).Count -eq 0) 'The helper is valid PowerShell.'
    $text=[IO.File]::ReadAllText($helper)
    Assert-That ($text -notmatch '\$env:TEMP' -and $text -notmatch 'Get-Command winget' -and $text -notmatch 'Invoke-Expression') 'The helper never writes to TEMP, never finds WinGet on PATH, never runs text as code.'
    'No TEMP scripts: OK'

    # ---- 2./3. The helper's own checks (loaded without an action: nothing runs)
    . ([scriptblock]::Create($text.TrimStart([char]0xFEFF)))
    $script:SysWork=$tmp
    $script:Calls=New-Object System.Collections.Generic.List[string]
    function Set-MpPreference { param($PUAProtection,$EnableNetworkProtection,$ErrorAction) $script:Calls.Add(('Set PUA={0} Net={1}' -f $PUAProtection,$EnableNetworkProtection)) }
    function Add-MpPreference { param($AttackSurfaceReductionRules_Ids,$AttackSurfaceReductionRules_Actions,$ErrorAction) $script:Calls.Add(('Add {0} {1}' -f $AttackSurfaceReductionRules_Ids,$AttackSurfaceReductionRules_Actions)) }
    function Remove-MpPreference { param($AttackSurfaceReductionRules_Ids,$ErrorAction) $script:Calls.Add(('Remove {0}' -f $AttackSurfaceReductionRules_Ids)) }
    $Entries='pua;1;,asr-lsass;1;9e6c4e1f-7d60-472f-ba1a-a39ef669e4b2,asr-wmi;-1;e6db77e5-3df2-4cf1-b95a-636979351e5b,asr-x;1;not-a-guid,evil;1;,pua;7;,netprot;2;;extra'
    $r=Invoke-SysDefender
    Assert-That (($script:Calls -join '|') -eq 'Set PUA=Enabled Net=|Add 9e6c4e1f-7d60-472f-ba1a-a39ef669e4b2 Enabled|Remove e6db77e5-3df2-4cf1-b95a-636979351e5b') ('Defender: only known settings with known values and real GUIDs: '+($script:Calls -join '|'))
    Assert-That (-not $r.Ok -and @($r.Errors).Count -eq 4) ('Every refused entry is reported ({0}).' -f @($r.Errors).Count)

    $script:Calls.Clear()
    function Set-DnsClientServerAddress { param($InterfaceIndex,$ServerAddresses,[switch]$ResetServerAddresses,$ErrorAction) $script:Calls.Add(('Dns {0} {1} {2}' -f $InterfaceIndex,(@($ServerAddresses) -join '+'),[bool]$ResetServerAddresses)) }
    function Clear-DnsClientCache { param($ErrorAction) }
    $Index='12'; $Servers='1.1.1.1,1.1.1.1; calc,evil.example,1.0.0.1'; $r=Invoke-SysDns
    Assert-That ($r.Ok -and $script:Calls[0] -eq 'Dns 12 1.1.1.1+1.0.0.1 False') ('DNS: only real IP addresses are set: '+$script:Calls[0])
    $Index='x'; $r=Invoke-SysDns; Assert-That (-not $r.Ok) 'DNS: not an adapter number - nothing set.'
    $Index='3'; $Servers='reset'; $script:Calls.Clear(); [void](Invoke-SysDns); Assert-That ($script:Calls[0] -eq 'Dns 3  True') 'DNS: reset to automatic.'

    $Ids="x';calc;'"; $r=Invoke-SysWindowsUpdate; Assert-That ($r.Message -match 'No valid update' -and $r.Done -eq 0) 'Windows Update: anything but an update ID is refused.'
    # 5.28.4 (like IObit Driver Booster): a restore point before drivers are installed - before the download, never instead of it.
    $sa=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Admin\SystemAdmin.ps1')); $wu=$sa.Substring($sa.IndexOf('function Invoke-SysWindowsUpdate'))
    Assert-That ($wu.IndexOf('Get-SysRestorePoint') -gt 0 -and $wu.IndexOf('Get-SysRestorePoint') -lt $wu.IndexOf('CreateUpdateDownloader') -and $sa -match 'DEVICE_DRIVER_INSTALL') 'A restore point is made before a driver update is installed.'
    # 5.28.9 (H, CEO): a restore point that fails is said in plain words with what to do; Windows' own text only goes to
    # the log (RestorePointError). Stand-ins for Windows' commands: nothing is made on this PC.
    $script:rpErr=''; $script:rpCount=3
    function Get-ComputerRestorePoint { param($ErrorAction) @(1..$script:rpCount) }
    function Checkpoint-Computer { param($Description,$RestorePointType,$ErrorAction,$WarningAction) if($script:rpErr){ throw $script:rpErr }; $script:rpCount++ }
    Assert-That ((Get-SysRestorePoint) -eq 'Restore point made first.' -and $script:SysRestoreError -eq '') 'Restore point made.'
    function Checkpoint-Computer { param($Description,$RestorePointType,$ErrorAction,$WarningAction) if($script:rpErr){ throw $script:rpErr } }
    Assert-That ((Get-SysRestorePoint) -match 'at most one a day') 'Windows skipped it (one a day).'
    $script:rpErr='0x80042306: The shadow copy provider had an unexpected error while trying to process the specified operation.'
    $t=Get-SysRestorePoint
    Assert-That ($t -ceq 'No restore point this time: Windows could not make one. If the new driver causes trouble, open Device Manager, pick the device and choose Roll Back Driver.' -and $t -notmatch '0x|shadow' -and $script:SysRestoreError -match 'shadow copy') ('A failed restore point in plain words with what to do: {0}' -f $t)
    $script:rpErr='System Restore is disabled.'
    $t=Get-SysRestorePoint
    Assert-That ($t -ceq 'No restore point: System Restore is off on this PC. If the new driver causes trouble, open Device Manager, pick the device and choose Roll Back Driver.') ('System Restore off: {0}' -f $t)
    Remove-Item Function:\Get-ComputerRestorePoint,Function:\Checkpoint-Computer
    Assert-That ($wu -match '\$res\.RestorePointError=\[string\]\$script:SysRestoreError' -and $sa -match "RestorePoint='';RestorePointError=''") 'Windows'' own text is kept apart for the log.'
    $upg=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\UpdatesPage.ps1'))
    Assert-That ($upg -match "Write-YumLog \('Restore point before a driver update: Windows said: \{0\}' -f \[string\]\`$res\.RestorePointError\)") 'YUMRAM writes Windows'' own text to its log, not to the message.'

    $script:Runs=New-Object System.Collections.Generic.List[object]
    function Get-SysWinget { return 'C:\Program Files\WindowsApps\Microsoft.DesktopAppInstaller_1.0.0.0_x64__8wekyb3d8bbwe\winget.exe' }
    function Start-Process { param($FilePath,$ArgumentList,$WindowStyle,[switch]$PassThru,[switch]$Wait,$RedirectStandardOutput) $script:Runs.Add([pscustomobject]@{File=$FilePath;Args=(@($ArgumentList) -join ' ')}); [IO.File]::WriteAllText($RedirectStandardOutput,'Installer failed with exit code: 1603'); $o=[pscustomobject]@{ExitCode=0;Handle=1}; $o | Add-Member -MemberType ScriptMethod -Name WaitForExit -Value { param($ms) $true }; $o | Add-Member -MemberType ScriptMethod -Name Kill -Value { }; $o }   # 5.28.5: waited with WaitForExit (time limit)
    $Ids='Mozilla.Firefox;winget;130.0,Git.Git;winget;;install,bad id;winget,Vendor.Tool;win get,Vendor.Tool;winget;1 & calc,A.B;winget;1;evil,A.B;winget;1;;x'
    $r=@(Invoke-SysWinget)
    Assert-That ($script:Runs.Count -eq 2 -and $r.Count -eq 2) ('WinGet: only the two valid entries run ({0}).' -f $script:Runs.Count)
    Assert-That ($script:Runs[0].Args -eq 'upgrade --id Mozilla.Firefox --exact --source winget --version 130.0 --silent --accept-package-agreements --accept-source-agreements --disable-interactivity') ('Bound upgrade: '+$script:Runs[0].Args)
    Assert-That ($script:Runs[1].Args -match '^install --id Git\.Git --exact --source winget --silent' -and $script:Runs[1].Args -notmatch '--version') 'From a list: install the newest version.'
    Assert-That ($r[0].InstallerCode -eq 1603 -and @(Get-ChildItem -LiteralPath $tmp -Filter 'winget-*.txt').Count -eq 0) 'The installer''s code is read, and the output file is removed.'
    Assert-That ($text.Contains('StartsWith($apps+''\''') -and $text.Contains('O=Microsoft Corporation')) 'WinGet must be inside Windows'' app folder and signed by Microsoft.'
    Remove-Item function:Start-Process,function:Get-SysWinget; . ([scriptblock]::Create($text.TrimStart([char]0xFEFF)))
    $real=Get-SysWinget
    if($real){ Assert-That ($real -like "$env:ProgramFiles\WindowsApps\Microsoft.DesktopAppInstaller_*\winget.exe") ('This PC''s WinGet: '+$real) } else { '  (WinGet not installed here)' }
    'Checks: OK'

    # ---- 4. Started for real, without administrator rights (or as administrator on a runner)
    $isAdmin=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    $job=Start-YumSystemAdmin -Action Winget -Parameters @{Ids='bad id'} -NoElevate
    Assert-That ($job.Proc.WaitForExit(60000)) 'The helper finishes.'
    $code=$job.Proc.ExitCode
    if($isAdmin){
        Assert-That ($code -eq 0 -and [IO.File]::Exists($job.ResultFile)) ('As administrator the result is written ({0}).' -f $code)
        Assert-That ($job.ResultFile.StartsWith((Get-YumAdminResultsFolder)) -and ([IO.Directory]::GetAccessControl((Get-YumAdminResultsFolder))).AreAccessRulesProtected) 'The results folder is admin-only.'
    } else {
        Assert-That ($code -eq 4 -and -not [IO.File]::Exists($job.ResultFile)) ('Without administrator rights it refuses to work in folders it cannot secure (exit {0}).' -f $code)
    }
    'Start: OK'
}
finally{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'SystemAdminHelperTest passed'
