#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.0 (QA M3f, CEO): the Startup page's switches (Store apps, Run/StartupApproved, scheduled tasks) and Start later's
# "back to normal" said "Windows refused the change" for ANY failure. Now "Windows refused" appears only when Windows
# really said no; anything else says "Could not change it: <reason>". Everything here happens in a throw-away key,
# HKCU\Software\YUMRAM-test-<id> (the real startup entries are never touched), which is removed at the end.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
foreach($m in 'Core\TypeCache.ps1','Core\Startup.ps1','Core\StartupDelay.ps1'){ . (Join-Path $repoRoot $m) }
$tmp=Join-Path $env:TEMP ('yumstartword-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
$script:Yum.ConfigDirectory=$tmp; $script:Yum.Config['Logging']=$false
$root='Software\YUMRAM-test-'+[guid]::NewGuid().ToString('N').Substring(0,12)
$script:YumStartupApprovedRoot=$root+'\Approved'; $script:YumStoreStartupRoot=$root+'\Store'
$me=[Security.Principal.WindowsIdentity]::GetCurrent().User
function New-DeniedKey([string]$Path){
    # A key this user may read but not write: Windows itself refuses the change.
    $k=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($Path)
    try{ $acl=$k.GetAccessControl(); $acl.AddAccessRule((New-Object Security.AccessControl.RegistryAccessRule($me,[Security.AccessControl.RegistryRights]'SetValue,CreateSubKey,Delete',[Security.AccessControl.AccessControlType]::Deny))); $k.SetAccessControl($acl) }finally{ $k.Close() }
}
function Remove-DenyRules([string]$Path){
    $k=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($Path,[Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,[Security.AccessControl.RegistryRights]'ChangePermissions,ReadPermissions')
    if($k){ try{ $acl=$k.GetAccessControl(); foreach($r in @($acl.GetAccessRules($true,$false,[Security.Principal.SecurityIdentifier]))){ if($r.AccessControlType -eq 'Deny'){ [void]$acl.RemoveAccessRule($r) } }; $k.SetAccessControl($acl) }finally{ $k.Close() } }
}
$denied=@()
try{
    # ---------- the wording itself
    Assert-That ((Get-YumChangeFailedText (New-Object UnauthorizedAccessException 'Access is denied.')) -ceq 'Windows refused the change: Access is denied.') 'A denial says Windows refused.'
    Assert-That ((Get-YumChangeFailedText (New-Object Security.SecurityException 'Requested registry access is not allowed.')) -like 'Windows refused the change: *') 'A security refusal says Windows refused.'
    Assert-That ((Get-YumChangeFailedText (New-Object ComponentModel.Win32Exception 1223)) -like 'Windows refused the change: *') 'A cancelled administrator prompt counts as Windows refusing.'
    Assert-That ((Get-YumChangeFailedText (New-Object IO.IOException 'Illegal operation attempted on a registry key that has been marked for deletion.')) -ceq 'Could not change it: Illegal operation attempted on a registry key that has been marked for deletion.') 'Anything else says it could not be changed, and why.'
    Assert-That ((Get-YumChangeFailedText $null) -ceq 'Could not change it: ') 'Nothing to go on: no Windows blame.'

    # ---------- Run / StartupApproved switch (the usual startup apps)
    $app=[pscustomobject]@{Name='YumTestApp';Friendly='Test tool';HiveName='HKCU';ApprovedKey='Run';Locked=$false;NeedsAdmin=$false;Enabled=$true}
    $r=Set-YumStartupAppEnabled -App $app -Enabled $false
    Assert-That ($r.Success) ('The switch works in the test key: '+$r.Reason)
    $long=[pscustomobject]@{Name=('x'*17000);Friendly='Test tool';HiveName='HKCU';ApprovedKey='Run';Locked=$false;NeedsAdmin=$false;Enabled=$true}
    $r=Set-YumStartupAppEnabled -App $long -Enabled $false
    Assert-That (-not $r.Success -and $r.Reason -like 'Could not change it: *') ('A change Windows did not refuse is not blamed on Windows: '+$r.Reason)
    $denied+=$script:YumStartupApprovedRoot+'\Denied'; New-DeniedKey $denied[-1]
    $app.ApprovedKey='Denied'
    $r=Set-YumStartupAppEnabled -App $app -Enabled $false
    Assert-That (-not $r.Success -and $r.Reason -like 'Windows refused the change: *') ('Windows refusing still says so: '+$r.Reason)

    # ---------- Store app switch
    [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($script:YumStoreStartupRoot+'\Pkg\Task').Close()
    $store=[pscustomobject]@{Name='Pkg|Task';Friendly='Store test';HiveName='HKCU';ApprovedKey='StoreTask';Locked=$false;NeedsAdmin=$false;Enabled=$true}
    $r=Set-YumStartupAppEnabled -App $store -Enabled $false
    Assert-That ($r.Success) ('The Store switch works in the test key: '+$r.Reason)
    $store.Name='Pkg|'+('y'*300)
    $r=Set-YumStartupAppEnabled -App $store -Enabled $false
    Assert-That (-not $r.Success -and $r.Reason -like 'Could not change it: *') ('Store: a name Windows cannot take is not "Windows refused": '+$r.Reason)
    $denied+=$script:YumStoreStartupRoot+'\Pkg\Locked'; New-DeniedKey $denied[-1]
    $store.Name='Pkg|Locked'
    $r=Set-YumStartupAppEnabled -App $store -Enabled $false
    Assert-That (-not $r.Success -and $r.Reason -like 'Windows refused the change: *') ('Store: Windows refusing still says so: '+$r.Reason)

    # ---------- scheduled task switch: a task that is gone is not a refusal (and nothing real is changed)
    $task=[pscustomobject]@{Name=('\YumNoSuchTask-'+[guid]::NewGuid().ToString('N'));Friendly='Gone task';HiveName='';ApprovedKey='ScheduledTask';Locked=$false;NeedsAdmin=$false;Enabled=$false}
    $r=Set-YumStartupAppEnabled -App $task -Enabled $true
    Assert-That (-not $r.Success -and $r.Reason -like 'Could not change it: *' -and $r.Reason -notmatch 'administrator') ('A task that is gone says it could not be changed: '+$r.Reason)

    # ---------- Start later: back to normal
    $item=[pscustomobject]@{Key='';HiveName='HKCU';ApprovedKey='Run';Name=('z'*17000);Friendly='Test tool';PrevApproved='AgAAAAAAAAAAAAAA'}   # Windows' own 'on' bytes
    $r=Restore-YumDelayedApp -Item $item
    Assert-That (-not $r.Success -and $r.Reason -like 'Could not change it: *') ('Start later: not blamed on Windows when it did not refuse: '+$r.Reason)
    $item.ApprovedKey='Denied'; $item.Name='YumTestApp'
    $r=Restore-YumDelayedApp -Item $item
    Assert-That (-not $r.Success -and $r.Reason -like 'Windows refused the change: *') ('Start later: Windows refusing still says so: '+$r.Reason)

    # ---------- no other shown text blames Windows for everything
    foreach($f in 'Core\Startup.ps1','Core\StartupDelay.ps1'){ Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot $f)) -notmatch "'Windows refused the change: \{0\}' -f") ("$f no longer says 'Windows refused' for any failure.") }
}finally{
    foreach($d in $denied){ try{ Remove-DenyRules $d }catch{} }
    try{ [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($root,$false) }catch{}
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
Assert-That ($null -eq [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($root)) 'The throw-away key is gone.'
'StartupWordingTest passed: "Windows refused" only when Windows refused; otherwise "Could not change it" with the reason (Startup switches, Store apps, tasks, Start later).'
