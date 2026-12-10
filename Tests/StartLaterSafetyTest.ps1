#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.4 (GitHub #25): Start later never strands an app or opens it with administrator rights - the record is saved
# before Windows' entry is switched off, Start normally restores the exact previous state, a damaged list falls back to
# its backup, a late YUMRAM still opens the apps (once per sign-in), a changed entry or program is given back to Windows.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
foreach($m in 'Core\TypeCache.ps1','Core\Startup.ps1','Core\StartupDelay.ps1'){ . (Join-Path $repoRoot $m) }
$tmp=Join-Path $env:TEMP ('yumlater-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
$script:Yum.ConfigDirectory=$tmp; $script:Yum.Config['StartWithWindows']=$true
$name='YumTestLater-'+[guid]::NewGuid().ToString('N').Substring(0,8)
$apKey='Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'
function Get-TestBytes { $k=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($apKey); try{ if($k){ return ,($k.GetValue($name)) } }finally{ if($k){$k.Close()} }; return $null }
function Set-TestBytes([byte[]]$b){ $k=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($apKey); try{ if($null -eq $b){ $k.DeleteValue($name,$false) }else{ $k.SetValue($name,$b,[Microsoft.Win32.RegistryValueKind]::Binary) } }finally{ $k.Close() } }
$exe=Join-Path $tmp 'tool.exe'; [IO.File]::WriteAllText($exe,'unsigned test program A')
$app=[pscustomobject]@{Name=$name;Friendly='Test tool';HiveName='HKCU';ApprovedKey='Run';Command=('"{0}" --tray' -f $exe);ExePath=$exe;Locked=$false;NeedsAdmin=$false;Enabled=$true}
try{
    # 1. The list cannot be saved -> nothing changes in Windows.
    $script:Yum.ConfigDirectory=Join-Path $exe 'not-a-folder'
    $r=Set-YumStartupDelay -App $app -On $true
    Assert-That (-not $r.Success -and $null -eq (Get-TestBytes)) ('A Start later list that cannot be saved leaves the app starting normally: {0}' -f $r.Reason)
    $script:Yum.ConfigDirectory=$tmp

    # 2. On -> saved first with the exact previous state (no value); off -> the value is removed again (exact).
    $r=Set-YumStartupDelay -App $app -On $true
    $rec=@(Get-YumDelayedStarts)
    Assert-That ($r.Success -and (Get-TestBytes)[0] -eq 3 -and $rec.Count -eq 1 -and $rec[0].PrevApproved -eq '' -and $rec[0].PSObject.Properties['PrevApproved']) 'Start later saves the record (with the previous state) and switches the Windows entry off.'
    Assert-That ([string]$rec[0].Sha256 -or [string]$rec[0].Signer) 'The program''s identity (signer or SHA-256) is remembered.'
    $r=Set-YumStartupDelay -App $app -On $false
    Assert-That ($r.Success -and $null -eq (Get-TestBytes) -and -not @(Get-YumDelayedStarts).Count) 'Start normally restores the exact previous state (no value) and removes the record.'

    # 3. A previous "on" value with its own bytes comes back byte for byte.
    $orig=[byte[]](6,0,0,0,1,2,3,4,5,6,7,8); Set-TestBytes $orig
    [void](Set-YumStartupDelay -App $app -On $true)
    [void](Set-YumStartupDelay -App $app -On $false)
    Assert-That ([Convert]::ToBase64String((Get-TestBytes)) -eq [Convert]::ToBase64String($orig)) 'The previous StartupApproved bytes are restored exactly.'
    Set-TestBytes $null

    # 4. Windows refuses (locked app) -> no record is left behind.
    $locked=$app.PSObject.Copy(); $locked.Locked=$false; $locked.NeedsAdmin=$true; $locked.HiveName='HKLM'
    if(-not (Test-YumIsElevated)){ $r=Set-YumStartupDelay -App $locked -On $true; Assert-That (-not $r.Success -and -not @(Get-YumDelayedStarts).Count) 'When Windows refuses, the record is not kept.' }

    # 5. A damaged list falls back to the backup of the last good save.
    [void](Set-YumStartupDelay -App $app -On $true)
    Save-YumDelayedStarts -Items @(Get-YumDelayedStarts)   # second save -> .bak holds the good list
    [IO.File]::WriteAllText((Get-YumDelayedStartPath),'{ this is not json')
    Assert-That (@(Get-YumDelayedStarts).Count -eq 1) 'A damaged Start later list is read from its backup.'

    # 6. Restore all (YUMRAM's own sign-in start turned off, uninstall): the app starts normally again.
    $all=Restore-YumAllDelayedStarts -Why 'test'
    Assert-That ($all.Restored -eq 1 -and $null -eq (Get-TestBytes) -and -not @(Get-YumDelayedStarts).Count) 'Restore all puts every delayed app back to normal Windows startup.'
    $el=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Elevation.ps1'))
    Assert-That ($el -match 'Restore-YumAllDelayedStarts') 'Turning off "Start with Windows" restores delayed apps first.'
    $ln=[IO.File]::ReadAllText((Join-Path $repoRoot 'Launcher\YumramLauncher.cs'))
    Assert-That ($ln -match 'RestoreDelayedApps\(rootFull\)') 'Uninstalling YUMRAM restores delayed apps.'

    # 7. YUMRAM starts 30 minutes after sign-in: the apps are still opened (once per sign-in).
    [void](Set-YumStartupDelay -App $app -On $true)
    $script:opened=@()
    $script:fakeSignIn=(Get-Date).AddMinutes(-30); function Get-YumSignInTime { return $script:fakeSignIn }
    function Start-YumDelayedApp { param($Item,$Apps) $script:opened+=[string]$Item.Key }
    function Get-YumCpuTotalPercent { return 5 }
    $script:Yum['StartupWatch']=$null; Invoke-YumStartupWatch
    Assert-That ($script:opened.Count -eq 1) 'A YUMRAM that starts late still opens the delayed apps.'
    $script:Yum['StartupWatch']=$null; $script:opened=@(); Invoke-YumStartupWatch
    Assert-That ($script:opened.Count -eq 0) 'A YUMRAM restart in the same session does not open them a second time.'
    Remove-Item Function:\Start-YumDelayedApp,Function:\Get-YumSignInTime,Function:\Get-YumCpuTotalPercent
    . (Join-Path $repoRoot 'Core\StartupDelay.ps1')

    # 8. Before opening: a changed startup command, or a different program, gives the app back to Windows.
    $item=@(Get-YumDelayedStarts)[0]
    $changed=$app.PSObject.Copy(); $changed.Command='"C:\Other\evil.exe"'
    Start-YumDelayedApp -Item $item -Apps @($changed)
    Assert-That ($null -eq (Get-TestBytes) -and -not @(Get-YumDelayedStarts).Count) 'A changed startup command is not opened by YUMRAM; the app goes back to Windows.'
    [void](Set-YumStartupDelay -App $app -On $true)
    $item=@(Get-YumDelayedStarts)[0]
    [IO.File]::WriteAllText($exe,'unsigned test program B (replaced)')
    Start-YumDelayedApp -Item $item -Apps @($app)
    Assert-That ($null -eq (Get-TestBytes) -and -not @(Get-YumDelayedStarts).Count) 'A replaced program file is not opened by YUMRAM; the app goes back to Windows.'
    $gone=$app.PSObject.Copy(); $gone.Name='Gone'
    [void](Set-YumStartupDelay -App $app -On $true); $item=@(Get-YumDelayedStarts)[0]
    Start-YumDelayedApp -Item $item -Apps @($gone)
    Assert-That (-not @(Get-YumDelayedStarts).Count) 'An app whose startup entry is gone (uninstalled) is dropped from the list.'
    Set-TestBytes $null

    # 9. As administrator, the app is opened with the desktop user's normal rights.
    $src=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\StartupDelay.ps1'))
    Assert-That ($src -match 'if\(Test-YumIsElevated\)\{\s*try\{ \$procId=Start-YumAsDesktopUser') 'An elevated YUMRAM opens delayed apps through the desktop user''s token.'
    if(Test-YumIsElevated){
        $procId=$null; try{ $procId=Start-YumAsDesktopUser -File (Join-Path $env:windir 'System32\cmd.exe') -Arguments '/c ping -n 3 127.0.0.1 >nul' }catch{ if($_.Exception.Message -notmatch 'no desktop|desktop itself runs as administrator'){ throw } }
        if($procId){ Assert-That (-not [YumStart.DesktopUser]::IsElevated($procId)) 'A delayed app started by an elevated YUMRAM is not elevated.'; $how='elevated: child not elevated' }
        else{ $how='elevated, no normal desktop here (build machine): not opened, which gives the app back to Windows' }
    } else { $how='not elevated: normal start' }
    Write-Host ("StartLaterSafetyTest passed ({0})." -f $how)
} finally {
    Set-TestBytes $null
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
