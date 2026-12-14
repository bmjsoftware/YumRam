#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.4 (GitHub #16): the no-prompt administrator start never runs code from the user's (user-writable) YUMRAM folder.
# It runs an admin-only copy through a start file that clears loader variables; the task and the copy are checked in
# full before every start; anything different is refused. Uninstallers do not silently inherit administrator.
# Part 1 runs as a normal user (GitHub and local). Part 2 (-Elevated, run as administrator) creates a TEST task and a
# TEST admin-only copy, tampers with every field, checks a normal-rights process cannot change them, and removes both.
param([switch]$Elevated,[string]$ResultFile)
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
$tmp=Join-Path ([IO.Path]::Combine($env:LOCALAPPDATA,'Temp')) ('yum-np-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
$out=New-Object System.Collections.Generic.List[string]
function Note([string]$t){ $out.Add($t); Write-Host $t }
$me=Get-YumCurrentUserSid
try{
if(-not $Elevated){
    # 1. Permission rules: only SYSTEM / Administrators / TrustedInstaller may own or change the copy and the task.
    Assert-That (-not (Get-YumSecurityProblem -Sddl ('O:BAG:SYD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OICI;0x1200a9;;;BU)') -What 'x')) 'Admin-only permissions pass.'
    Assert-That ([bool](Get-YumSecurityProblem -Sddl ('O:BAG:SYD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OICI;0x1301bf;;;BU)') -What 'x')) 'Users with modify rights are refused.'
    Assert-That ([bool](Get-YumSecurityProblem -Sddl ('O:{0}G:SYD:P(A;OICI;FA;;;SY)' -f $me) -What 'x')) 'A folder owned by the user is refused (an owner can change permissions).'
    Assert-That ([bool](Get-YumSecurityProblem -Sddl ('O:BAG:SYD:P(A;;FA;;;BA)(A;;0x40000;;;{0})' -f $me) -What 'x')) 'Change-permissions rights for the user are refused.'
    Assert-That ([bool](Get-YumSecurityProblem -Sddl 'O:BAG:SYD:NO_ACCESS_CONTROL' -What 'x')) 'No permission list at all is refused.'
    Assert-That ([bool](Get-YumSecurityProblem -Sddl ('O:BAG:SYD:P(A;;FA;;;BA)(A;;FA;;;{0})' -f $me) -What 'x')) 'A task the user may change is refused.'
    Assert-That (-not (Get-YumSecurityProblem -Sddl ('O:BAG:SYD:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;FRFX;;;{0})' -f $me) -What 'x')) 'A task the user may only read and run passes.'
    Assert-That (-not (Test-YumAdminOnlyFolder -Path ([Environment]::SystemDirectory) -StopAt '')) 'Windows'' System32 counts as admin-only.'
    Assert-That ([bool](Test-YumAdminOnlyFolder -Path $tmp -StopAt '')) 'A folder in the user''s Temp is not admin-only.'
    Assert-That ([bool](Test-YumAdminOnlyFolder -Path (Get-YumInstallRoot) -StopAt '')) 'The user''s own YUMRAM folder is not admin-only (that is the problem being fixed).'
    Note 'Permission checks: OK'

    # 2. The start file: absolute Windows paths, loader variables cleared, the copy's own script; the task runs only it.
    $prot='C:\Program Files\BMJ Software\YUMRAM NoPrompt\S-1-5-21-1-2-3-1001'
    $st=Get-YumProtectedStartText -ProtectedRoot $prot
    $sys=[Environment]::SystemDirectory
    Assert-That ($st -match [regex]::Escape(('"{0}\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile' -f $sys)) -and $st -match [regex]::Escape(('-File "{0}\App\YUMRAM.ps1"' -f $prot))) 'start.cmd runs Windows PowerShell by full path on the admin-only copy.'
    Assert-That ($st -match 'COR_ COMPLUS_ DOTNET_ CORECLR_' -and $st -match 'set "PSModulePath=' -and $st -match 'set "__COMPAT_LAYER="' -and $st -match ('set "TEMP={0}' -f [regex]::Escape($prot)) -and $st -match ('set "COMSPEC={0}' -f [regex]::Escape($sys))) 'start.cmd clears .NET loader variables and pins module path, Temp and COMSPEC first.'
    Assert-That (@([regex]::Matches(($st -replace '%%[PV]',''),'%')).Count -eq 0) 'start.cmd has no %variables% a program could steer.'
    Assert-That ($st.IndexOf('COR_') -lt $st.IndexOf('powershell.exe" -NoLogo')) 'Variables are cleared before PowerShell starts.'
    $exp=Get-YumTaskExpectation -ProtectedRoot $prot
    Assert-That ($exp.Execute -ieq (Join-Path $sys 'cmd.exe') -and $exp.Arguments -ceq ('/d /c ""{0}\start.cmd""' -f $prot) -and $exp.WorkingDirectory -eq $prot) 'The task runs only cmd /d (no AutoRun) on the copy''s start file.'
    Assert-That ((Get-YumProtectedBase) -like ([Environment]::GetFolderPath('ProgramFiles')+'\BMJ Software\*')) 'The copy lives under Program Files (from Windows'' known folder, not an environment variable).'
    # Really run a generated start.cmd (on a stand-in script, not YUMRAM) with planted variables: they must be gone.
    $sr=Join-Path $tmp 'startrun'; New-Item -ItemType Directory (Join-Path $sr 'App') -Force | Out-Null
    $envOut=Join-Path $tmp 'env.txt'
    [IO.File]::WriteAllText((Join-Path $sr 'App\YUMRAM.ps1'),("[IO.File]::WriteAllText('{0}',(@(('COR='+`$env:COR_YUMTEST),('COMPLUS='+`$env:COMPlus_YumTest),('DOTNET='+`$env:DOTNET_YUMTEST),('MOD='+`$env:PSModulePath),('TEMP='+`$env:TEMP),('PATH='+`$env:PATH),('COMPAT='+`$env:__COMPAT_LAYER)) -join [char]10))" -f $envOut))
    [IO.File]::WriteAllText((Join-Path $sr 'start.cmd'),(Get-YumProtectedStartText -ProtectedRoot $sr),[Text.Encoding]::ASCII)
    $planted=@{COR_YUMTEST='1';COMPlus_YumTest='1';DOTNET_YUMTEST='1';__COMPAT_LAYER='RunAsInvoker';PSModulePath='C:\evil\Modules'}
    foreach($k in $planted.Keys){ [Environment]::SetEnvironmentVariable($k,$planted[$k],'Process') }
    try{ $e=Get-YumTaskExpectation -ProtectedRoot $sr; $pr=Start-Process -FilePath $e.Execute -ArgumentList $e.Arguments -WorkingDirectory $sr -WindowStyle Hidden -PassThru; [void]$pr.WaitForExit(60000) }
    finally{ foreach($k in $planted.Keys){ [Environment]::SetEnvironmentVariable($k,$null,'Process') } }
    $ev=if(Test-Path $envOut){ [IO.File]::ReadAllText($envOut) }else{ '' }
    Assert-That ($ev -match '(?m)^COR=$' -and $ev -match '(?m)^COMPLUS=$' -and $ev -match '(?m)^DOTNET=$' -and $ev -match '(?m)^COMPAT=$') ('start.cmd clears planted .NET loader / compatibility variables before PowerShell starts (got: {0}).' -f ($ev -replace "`n",' | '))
    Assert-That ($ev -notmatch 'C:\\evil' -and $ev -match ('(?m)^TEMP={0}\\Runtime\\Temp' -f [regex]::Escape($sr)) -and $ev -match ('(?m)^PATH={0};' -f [regex]::Escape($sys))) 'start.cmd pins module path, Temp and PATH to Windows'' and the copy''s own folders.'
    Note 'Start file and task action: OK'

    # 3. Copy: program files only (no settings/data), stale files removed, a linked folder refused.
    $src=Join-Path $tmp 'src'; $dst=Join-Path $tmp 'dst'
    foreach($d in 'App','Config','Core','UI','Launcher','Tools'){ New-Item -ItemType Directory (Join-Path $src $d) -Force | Out-Null }
    foreach($f in 'App\YUMRAM.ps1','App\Bootstrap.ps1','Config\default-config.json','Core\A.ps1','UI\Xaml\B.xaml','Launcher\YUMRAM.ico','Launcher\SafeZip.cs','Tools\Bench-CpuCare.ps1','LICENSE','VERSION','config.json','YUMRAM.log','warp-device.dat','Tools\Other.ps1'){ $p=Join-Path $src $f; New-Item -ItemType Directory (Split-Path -Parent $p) -Force | Out-Null; [IO.File]::WriteAllText($p,$f) }
    New-Item -ItemType Directory (Join-Path $dst 'Core') -Force | Out-Null; [IO.File]::WriteAllText((Join-Path $dst 'Core\Old.ps1'),'old')
    Copy-YumProgramTree -From $src -To $dst
    Assert-That ((Test-Path (Join-Path $dst 'App\YUMRAM.ps1')) -and (Test-Path (Join-Path $dst 'UI\Xaml\B.xaml')) -and (Test-Path (Join-Path $dst 'VERSION')) -and (Test-Path (Join-Path $dst 'Launcher\SafeZip.cs'))) 'Program files are copied.'
    Assert-That (-not (Test-Path (Join-Path $dst 'config.json')) -and -not (Test-Path (Join-Path $dst 'YUMRAM.log')) -and -not (Test-Path (Join-Path $dst 'warp-device.dat')) -and -not (Test-Path (Join-Path $dst 'Tools\Other.ps1'))) 'Settings, logs, keys and extra tools are never copied.'
    Assert-That (-not (Test-Path (Join-Path $dst 'Core\Old.ps1'))) 'A file the older version had is removed.'
    $j=Join-Path $src 'Core\linked'; cmd /c mklink /J "$j" "$tmp" | Out-Null
    $threw=$false; try{ Copy-YumProgramTree -From $src -To (Join-Path $tmp 'dst2') }catch{ $threw=($_.Exception.Message -match 'link') }
    Assert-That $threw 'A linked folder inside the program files is refused.'
    [IO.Directory]::Delete($j)
    Note 'Program-file copy: OK'

    # 4. The program/data split: the copy reads settings from the user's folder, its own code from itself.
    $fake=Join-Path $tmp 'fakeprot'; New-Item -ItemType Directory $fake | Out-Null
    Copy-YumProgramTree -From $repoRoot -To $fake
    $data=Join-Path $tmp 'data'; New-Item -ItemType Directory $data | Out-Null
    [IO.File]::WriteAllText((Join-Path $fake 'install-root.txt'),$data)
    $probe=Join-Path $tmp 'probe.ps1'
    [IO.File]::WriteAllText($probe,"`$ErrorActionPreference='Stop'; `$env:YUMRAM_DATA=`$args[1]; . (Join-Path `$args[0] 'App\Bootstrap.ps1'); `$y=New-YumRamRuntime; ('{0}|{1}|{2}' -f `$y.Root,`$y.ConfigDirectory,`$y.InstallRoot)")
    $r=& powershell -NoProfile -ExecutionPolicy Bypass -File $probe $fake $data
    Assert-That ([string]($r | Select-Object -Last 1) -eq ('{0}|{1}|{1}' -f $fake,$data)) ('The admin-only copy runs its own code and keeps settings in the user''s folder (got {0}).' -f ($r -join ' '))
    [IO.File]::Delete((Join-Path $fake 'install-root.txt'))
    $r=& powershell -NoProfile -ExecutionPolicy Bypass -File $probe $fake $data
    Assert-That ([string]($r | Select-Object -Last 1) -eq ('{0}|{0}|{0}' -f $fake)) 'A normal YUMRAM ignores a YUMRAM_DATA variable a program set (only the admin-only copy uses it).'
    $ym=Get-Content -Raw (Join-Path $repoRoot 'App\YUMRAM.ps1')
    Assert-That ($ym -match "install-root.txt" -and $ym -match '\$env:PSModulePath=' -and $ym -match '\$env:TEMP=\$tmp' -and $ym.IndexOf('PSModulePath') -lt $ym.IndexOf('Bootstrap.ps1')) 'The copy pins module path and Temp before loading anything.'
    Note 'Program/data split: OK'

    # 5. A copy in a user-writable place (or edited) is never started: the user's own folder and a Temp copy both fail.
    [IO.File]::WriteAllText((Join-Path $fake 'install-root.txt'),$data)
    [IO.File]::WriteAllText((Join-Path $fake 'start.cmd'),(Get-YumProtectedStartText -ProtectedRoot $fake))
    $why=Get-YumProtectedCopyProblem -ProtectedRoot $fake -InstallRoot $data -IgnoreVersion
    Assert-That ($why -match 'not safe') ('A copy that programs running as the user can change is refused ({0}).' -f $why)
    # Present task: an older YUMRAM's task (it runs the user's folder) is not used - read-only check, nothing started.
    if($null -ne (Get-YumElevatedTask)){
        $why=Get-YumElevatedTaskProblem
        # 5.28.5: a PC that already has the correct task (made by an installed 5.28.x) passes the check - then the task
        # must really start the admin-only copy in Program Files. Any other task is refused.
        if($why){ Assert-That ([bool]$why) 'The task on this PC is not accepted unless it is exactly the admin-only one.' }
        else{
            $svc=New-Object -ComObject Schedule.Service; $svc.Connect(); $tk=$svc.GetFolder('\').GetTask($script:YumElevatedTaskName)
            $acts=@($tk.Definition.Actions); $exp=Get-YumTaskExpectation -ProtectedRoot (Get-YumProtectedRoot)
            Assert-That ($acts.Count -eq 1 -and [string]$acts[0].Path -ieq $exp.Execute -and [string]$acts[0].Arguments -ceq $exp.Arguments -and ([string]$exp.WorkingDirectory).StartsWith([string]$env:ProgramFiles,[StringComparison]::OrdinalIgnoreCase)) 'The task on this PC is accepted only because it is exactly the admin-only one (Program Files copy).'
        }
        Note ('This PC''s current YUMRAM task: refused as expected ({0}).' -f $why)
    }
    $saved=$script:YumElevatedTaskName; $script:YumElevatedTaskName='YUMRAM-test-missing-'+[guid]::NewGuid().ToString('N')
    try{ Assert-That (-not (Start-YumViaElevatedTask)) 'No task / no copy: nothing is started.'; Assert-That (-not (Test-YumElevatedTaskCurrent)) 'No task: not current.' }finally{ $script:YumElevatedTaskName=$saved }
    Note 'Refusals: OK'

    # 6. Updates in the copy: only from the package it downloaded and checked itself; the copy restarts, never the user folder.
    $savedBase=$script:YumProtectedBaseOverride; $script:YumProtectedBaseOverride=(Join-Path $tmp 'base')
    $origElev=${function:Test-YumIsElevated}; function Test-YumIsElevated { return $true }
    $script:Yum['InstallRoot']=$data; $script:Yum.Root=(Get-YumProtectedRoot)
    try{
        $threw=''; try{ [void](Install-YumProtectedCopy -Source $src) }catch{ $threw=$_.Exception.Message }
        Assert-That ($threw -match 'only refreshed from an update it downloaded') ('The running copy refuses to refresh from anywhere but its own checked download ({0}).' -f $threw)
        Assert-That (-not (Test-Path (Join-Path $tmp 'base'))) 'Nothing was created before refusing.'
    }finally{ Set-Item Function:\Test-YumIsElevated $origElev; $script:YumProtectedBaseOverride=$savedBase; $script:Yum.Root=$repoRoot; $script:Yum['InstallRoot']=$repoRoot }
    $up=Get-Content -Raw (Join-Path $repoRoot 'Core\Updates.ps1')
    Assert-That ($up -match "Install-YumProtectedCopy -Source \`$Staging" -and $up -match "'--restart-root'" -and $up -match "'--target',\('`"\{0\}`"' -f \(Get-YumInstallRoot\)\)") 'Updates refresh the copy from the checked package, update the user folder, restart the copy.'
    $lc=Get-Content -Raw (Join-Path $repoRoot 'Launcher\YumramLauncher.cs')
    Assert-That ($lc -match 'RestartRoot\(args, target\)' -and $lc -match 'start\.cmd' -and $lc -match 'ProtectedCopyOf') 'The launcher restarts the admin-only copy through start.cmd and uninstall removes task and copy.'
    Note 'Update path: OK'

    # 7. Uninstallers: signer, not the registry's publisher text; unsigned/mismatched ones need a yes when YUMRAM is admin.
    Assert-That ((Test-YumPublisherMatch -Publisher 'Valve' -Signer 'Valve Corp.') -and (Test-YumPublisherMatch -Publisher 'NVIDIA Corporation' -Signer 'NVIDIA Corporation') -and (Test-YumPublisherMatch -Publisher '' -Signer 'X')) 'Matching publishers are accepted.'
    Assert-That (-not (Test-YumPublisherMatch -Publisher 'Adobe Inc.' -Signer 'Totally Legit Ltd')) 'A different signer is a mismatch.'
    $tr=Get-YumUninstallerTrust -Program ([pscustomobject]@{Publisher='Adobe Inc.'}) -File (Join-Path $sys 'msiexec.exe')
    Assert-That ($tr.Status -eq 'Valid' -and $tr.Trusted) 'Windows'' own msiexec (it removes the registered package) is trusted.'
    $uexe=Join-Path $tmp 'unins000.exe'
    Add-Type -TypeDefinition 'public static class YumNpUnins { public static void Main(){} }' -OutputAssembly $uexe -OutputType ConsoleApplication
    $tr=Get-YumUninstallerTrust -Program ([pscustomobject]@{Publisher='Adobe Inc.'}) -File $uexe
    Assert-That ($tr.Status -eq 'Unsigned' -and -not $tr.Trusted -and $tr.Text -match 'not signed') 'An unsigned uninstaller is not trusted and says why.'
    $script:npStarted=@()
    $origElev=${function:Test-YumIsElevated}; function Test-YumIsElevated { return $true }
    $origDesk=${function:Start-YumAsDesktopUser}; $script:npRun=$null; function Start-YumAsDesktopUser { param($File,$Arguments,$WorkingDirectory,[switch]$Hidden,[switch]$InJob) $script:npStarted+=$File; return $script:npRun }
    try{
        $prog=[pscustomobject]@{Name='Fake';Kind='Desktop';Publisher='Adobe Inc.';UninstallString=('"{0}"' -f $uexe);QuietUninstallString='';IsMsi=$false;ProductCode='';RegistryPath='HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Fake';Scope='All users';KeyName='Fake'}
        $r=Start-YumProgramUninstall -Program $prog
        Assert-That (-not $r.Started -and $r.NeedsConfirm -and $r.Trust.Status -eq 'Unsigned') 'As administrator, an unsigned machine-wide uninstaller is not started without a yes.'
        Assert-That ($r.Reason -match 'not signed') 'The question says what is wrong.'
        $prog.RegistryPath='HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Fake'
        $r=Start-YumProgramUninstall -Program $prog
        Assert-That ($script:npStarted.Count -eq 1 -and $script:npStarted[0] -eq $uexe) 'An uninstaller registered for this account is started with normal rights (the desktop''s).'
        Assert-That (-not $r.Started -and $r.NeedsConfirm) 'If normal rights are not available, it falls back to the signature question (never silently as administrator).'
        $script:npRun=0; $r=Start-YumProgramUninstall -Program $prog
        Assert-That (-not $r.Started -and $r.NeedsConfirm) 'A bare process id is not a watched run: it falls back to the question too.'
        $script:npRun=New-Object psobject -Property @{HasExited=$false}; $script:npLet=0; $script:npRun | Add-Member ScriptMethod LetRunOnClose { $script:npLet++ }
        $r=Start-YumProgramUninstall -Program $prog
        Assert-That ($r.Started -and $r.Process -eq $script:npRun -and $script:npLet -eq 1) 'With normal rights it starts, is watched through its own run and keeps running if YUMRAM closes.'
    }finally{ Set-Item Function:\Test-YumIsElevated $origElev; Set-Item Function:\Start-YumAsDesktopUser $origDesk }
    $ux=Get-Content -Raw (Join-Path $repoRoot 'UI\UninstallerPage.ps1')
    Assert-That ($ux -match 'NeedsConfirm' -and $ux -match 'AllowUntrusted' -and $ux -match "'YesNo','Warning'") 'The Uninstaller page asks before an untrusted uninstaller runs as administrator.'
    Note 'Uninstaller trust: OK'

    # 8. Wiring: the user folder (not the copy) for YUMRAM.exe, shredding refusals and the update target.
    $sh=Get-Content -Raw (Join-Path $repoRoot 'Core\Shredder.ps1')
    Assert-That ($sh -match 'Get-YumInstallRoot') 'The shredder also refuses the user''s YUMRAM folder.'
    $mw=Get-Content -Raw (Join-Path $repoRoot 'UI\MainWindow.ps1')
    Assert-That ($mw -match 'Invoke-YumElevationUpkeep' -and $mw -match 'Start-YumInstalledCopyForRepair') 'Administrator starts repair the no-prompt setup; an outdated copy hands over.'
    Note 'Wiring: OK'
    Write-Host 'No-prompt safety test (normal user part) passed.'
}
else{
    # ---- Part 2: as administrator, with a TEST task and a TEST admin-only copy (the real "YUMRAM" task is not touched).
    if(-not (Test-YumIsElevated)){ throw 'Run this part as administrator.' }
    $script:YumElevatedTaskName='YUMRAM-NoPromptTest'
    $script:YumProtectedBaseOverride=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'BMJ Software\YUMRAM NoPrompt Test'
    $prot=Get-YumProtectedRoot
    try{
        $r=Install-YumElevatedTask -AtLogon
        Assert-That $r.Success ('Setup works: {0}' -f $r.Message)
        Assert-That (-not (Get-YumNoPromptProblem)) ('Freshly set up, everything checks out: {0}' -f (Get-YumNoPromptProblem))
        Assert-That (-not (Test-YumAdminOnlyFolder -Path $prot)) 'The copy folder is admin-only.'
        $svc0=New-Object -ComObject Schedule.Service; $svc0.Connect(); $sd=New-Object Security.AccessControl.RawSecurityDescriptor ([string]($svc0.GetFolder('\').GetTask($script:YumElevatedTaskName).GetSecurityDescriptor(5)))
        Assert-That ($sd.Owner.Value -eq 'S-1-5-32-544') 'The task is owned by Administrators.'
        $userAce=@($sd.DiscretionaryAcl | Where-Object { $_.SecurityIdentifier.Value -eq $me })
        Assert-That ($userAce.Count -eq 1 -and (($userAce[0].AccessMask -band $script:YumWriteRights) -eq 0)) 'The account may only read and run the task.'
        Note 'Setup and read-back: OK'

        # A normal-rights process (the desktop's token) can neither change the task nor the copy.
        $res=Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) ('Temp\yum-np-user-'+[guid]::NewGuid().ToString('N')+'.txt')
        $userScript=Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) ('Temp\yum-np-user-'+[guid]::NewGuid().ToString('N')+'.ps1')
        [IO.File]::WriteAllText($userScript,(@'
param($Task,$Prot,$Out)
$r=@()
try{ $t=Get-ScheduledTask -TaskName $Task -ErrorAction Stop; $t.Actions[0].Arguments='/c calc.exe'; Set-ScheduledTask -InputObject $t -ErrorAction Stop | Out-Null; $r+='task:CHANGED' }catch{ $r+='task:denied' }
try{ $s=New-Object -ComObject Schedule.Service; $s.Connect(); $s.GetFolder('\').GetTask($Task).SetSecurityDescriptor('O:BAG:SYD:(A;;FA;;;WD)',0); $r+='dacl:CHANGED' }catch{ $r+='dacl:denied' }
try{ Unregister-ScheduledTask -TaskName $Task -Confirm:$false -ErrorAction Stop; $r+='delete:CHANGED' }catch{ $r+='delete:denied' }
try{ [IO.File]::AppendAllText((Join-Path $Prot 'App\YUMRAM.ps1'),'#x'); $r+='script:CHANGED' }catch{ $r+='script:denied' }
try{ [IO.File]::WriteAllText((Join-Path $Prot 'Core\Evil.ps1'),'x'); $r+='newfile:CHANGED' }catch{ $r+='newfile:denied' }
try{ [IO.File]::WriteAllText((Join-Path $Prot 'start.cmd'),'x'); $r+='start:CHANGED' }catch{ $r+='start:denied' }
try{ [IO.Directory]::Move($Prot,$Prot+'-moved'); $r+='move:CHANGED' }catch{ $r+='move:denied' }
try{ $i=[Security.Principal.WindowsIdentity]::GetCurrent(); $r+=('elevated:'+(New-Object Security.Principal.WindowsPrincipal $i).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) }catch{}
[IO.File]::WriteAllText($Out,($r -join ' '))
'@))
        $ps=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
        [void](Start-YumAsDesktopUser -File $ps -Arguments ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}" -Task "{1}" -Prot "{2}" -Out "{3}"' -f $userScript,$script:YumElevatedTaskName,$prot,$res) -WorkingDirectory $env:SystemRoot)
        $deadline=(Get-Date).AddSeconds(60); while(-not (Test-Path $res) -and (Get-Date) -lt $deadline){ Start-Sleep -Milliseconds 300 }
        $ur=if(Test-Path $res){ [IO.File]::ReadAllText($res) }else{ '(no result)' }
        Note ('Normal-rights process: {0}' -f $ur)
        Assert-That ($ur -match 'elevated:False') 'The check ran without administrator rights.'
        Assert-That ($ur -notmatch 'CHANGED' -and $ur -match 'task:denied' -and $ur -match 'script:denied' -and $ur -match 'move:denied') 'A normal-rights program cannot change, re-permission, delete or move the task or the copy.'
        Assert-That (-not (Get-YumNoPromptProblem)) 'Still intact after those attempts.'
        Remove-Item -LiteralPath $res,$userScript -Force -ErrorAction SilentlyContinue

        # Every task field, changed on its own, is detected (and then put back).
        $svc=New-Object -ComObject Schedule.Service; $svc.Connect(); $folder=$svc.GetFolder('\')
        $saveXml=$folder.GetTask($script:YumElevatedTaskName).Xml
        $restore={ Install-YumElevatedTask -AtLogon | Out-Null; Assert-That (-not (Get-YumNoPromptProblem)) 'Restored.' }
        $tamper=[ordered]@{
            'action program'= { param($d) $d.Actions.Item(1).Path=(Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe') }
            'arguments'     = { param($d) $d.Actions.Item(1).Arguments=$d.Actions.Item(1).Arguments+' & calc' }
            'folder'        = { param($d) $d.Actions.Item(1).WorkingDirectory=$env:TEMP }
            'run level'     = { param($d) $d.Principal.RunLevel=0 }
            'logon type'    = { param($d) $d.Principal.LogonType=2 }
            'trigger'       = { param($d) $t=$d.Triggers.Create(2); $t.StartBoundary='2030-01-01T00:00:00'; $t.DaysInterval=1 }
            'enabled'       = { param($d) $d.Settings.Enabled=$false }
        }
        foreach($k in $tamper.Keys){
            $d=$folder.GetTask($script:YumElevatedTaskName).Definition
            & $tamper[$k] $d
            [void]$folder.RegisterTaskDefinition($script:YumElevatedTaskName,$d,4,$null,$null,[int]$d.Principal.LogonType)   # update in place
            Set-YumElevatedTaskSecurity
            $why=Get-YumNoPromptProblem
            Assert-That ([bool]$why) ('Changing the task''s {0} is detected.' -f $k)
            Assert-That (-not (Start-YumViaElevatedTask)) ('A task with a changed {0} is not started.' -f $k)
            Note ('Tampered {0}: refused ({1})' -f $k,$why)
            & $restore
        }
        $t=$folder.GetTask($script:YumElevatedTaskName); $t.SetSecurityDescriptor(('O:BAG:SYD:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;FA;;;{0})' -f $me),0x10)
        $why=Get-YumNoPromptProblem; Assert-That ($why -match 'can be changed') 'A task the account may change is refused.'; Note ('Tampered task permissions: refused ({0})' -f $why); & $restore

        # Every copy part, changed on its own, is detected.
        $copyTamper=[ordered]@{
            'start file'   = { [IO.File]::AppendAllText((Join-Path $prot 'start.cmd'),"rem x`r`n") }
            'install root' = { [IO.File]::WriteAllText((Join-Path $prot 'install-root.txt'),'C:\Users\Public') }
            'version'      = { [IO.File]::WriteAllText((Join-Path $prot 'VERSION'),'0.0.1') }
            'folder rights'= { $a=Get-Acl $prot; $a.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule((New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-545'),'Modify','ContainerInherit,ObjectInherit','None','Allow'))); Set-Acl $prot $a }
            'script rights'= { $f=Join-Path $prot 'App\YUMRAM.ps1'; $a=Get-Acl $f; $a.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule((New-Object Security.Principal.SecurityIdentifier $me),'Modify','Allow'))); Set-Acl $f $a }
            'missing file' = { [IO.File]::Delete((Join-Path $prot 'App\Bootstrap.ps1')) }
        }
        foreach($k in $copyTamper.Keys){
            & $copyTamper[$k]
            $why=Get-YumNoPromptProblem
            Assert-That ([bool]$why) ('Changing the copy''s {0} is detected.' -f $k)
            Assert-That (-not (Start-YumViaElevatedTask)) ('A copy with a changed {0} is not started.' -f $k)
            Note ('Tampered {0}: refused ({1})' -f $k,$why)
            if($k -eq 'script rights'){ $f=Join-Path $prot 'App\YUMRAM.ps1'; $a=Get-Acl $f; $a.SetAccessRuleProtection($false,$false); foreach($rule in @($a.Access | Where-Object { -not $_.IsInherited })){ [void]$a.RemoveAccessRule($rule) }; Set-Acl $f $a }
            & $restore
        }
        Note 'Tamper detection: OK'

        # Removal: task and copy both go.
        Assert-That (Remove-YumElevatedTask) 'Removing works.'
        Assert-That ($null -eq (Get-YumElevatedTask) -and -not (Test-Path -LiteralPath $prot)) 'Task and admin-only copy are both removed.'
        Note 'Removal: OK'
        Note 'No-prompt safety test (administrator part) passed.'
    }finally{
        try{ Unregister-ScheduledTask -TaskName $script:YumElevatedTaskName -TaskPath '\' -Confirm:$false -ErrorAction SilentlyContinue }catch{}
        try{ if(Test-Path -LiteralPath $script:YumProtectedBaseOverride){ Remove-Item -LiteralPath $script:YumProtectedBaseOverride -Recurse -Force } }catch{}
    }
}
}catch{ Note ('FAILED: {0}' -f $_.Exception.Message); if($ResultFile){ [IO.File]::WriteAllText($ResultFile,($out -join "`r`n")) }; throw }
finally{ try{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }catch{} }
if($ResultFile){ [IO.File]::WriteAllText($ResultFile,($out -join "`r`n")) }
