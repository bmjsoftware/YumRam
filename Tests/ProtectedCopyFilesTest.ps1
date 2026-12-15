#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.30.0 (CEO, 2026-12-14): the published 5.28.9 setup, installed over a 5.28.9 test build, updated only the user's
# folder - the admin-only copy (no-prompt start) compared VERSION alone and kept running the test build. The copy now keeps
# the SHA-256 of every program file it was made with (program-files.sha256) and is out of date when one of them differs
# from the user's YUMRAM, also with the same VERSION; the next administrator start rebuilds it.
# Runs as a normal user, in %TEMP% only: the admin-only folder and permission checks are stood in for (a Temp folder can
# never be admin-only, and a real admin-only ACL could not be removed again without administrator). Never touches the
# real task, the real copy in Program Files or the YUMRAM that is running.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path $env:TEMP ('yum-copyfiles-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
try{
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
$script:RealRuntime=${function:New-YumRamRuntime}; function New-YumRamRuntime { $r=& $script:RealRuntime; $r.ConfigDirectory=$tmp; return $r }
Initialize-YumConfig; $script:Yum.Config.Logging=$false

function New-Tree([string]$Root,[hashtable]$Files){ foreach($k in $Files.Keys){ $p=Join-Path $Root $k; [void][IO.Directory]::CreateDirectory((Split-Path -Parent $p)); [IO.File]::WriteAllText($p,[string]$Files[$k]) } }
$base=@{'App\YUMRAM.ps1'='app';'App\Bootstrap.ps1'='boot';'Config\default-config.json'='{}';'Core\A.ps1'='a';'UI\Xaml\Theme.xaml'='<lavender/>';'Launcher\YUMRAM.ico'='ico';'Launcher\SafeZip.cs'='zip';'Tools\Bench-CpuCare.ps1'='bench';'LICENSE'='gpl';'VERSION'='5.28.9'}

# ---------- the list: every program file, sorted, lower case; never settings, logs, keys or other tools
$inst=Join-Path $tmp 'install'; New-Tree $inst $base
New-Tree $inst @{'config.json'='{"x":1}';'YUMRAM.log'='log';'warp-device.dat'='key';'Tools\Other.ps1'='other';'Runtime\TypeCache\x.dll'='dll'}
$list=Get-YumProgramFileList -Root $inst
$rows=@($list -split "`r`n" | Where-Object { $_ })
Assert-That ($rows.Count -eq $base.Count) ('One line per program file ({0} lines for {1} files).' -f $rows.Count,$base.Count)
$paths=@($rows | ForEach-Object { $_.Substring(65) })
Assert-That (($paths -join ',') -ceq ((@($base.Keys | ForEach-Object { $_.ToLowerInvariant() }) | Sort-Object) -join ',')) 'Sorted, lower-case paths of exactly the program files.'
Assert-That (@($rows | Where-Object { $_ -notmatch '^[0-9a-f]{64} \S' }).Count -eq 0) 'Each line is a SHA-256 and a path.'
Assert-That (@($paths | Where-Object { $_ -in 'config.json','yumram.log','warp-device.dat','tools\other.ps1' -or $_ -like 'runtime\*' }).Count -eq 0) 'Settings, logs, keys, other tools and caches are never listed.'
Assert-That ((Get-YumProgramFileList -Root $inst) -ceq $list) 'The same files give the same list.'

# ---------- comparing a list with a folder
Assert-That ((Get-YumProgramListProblem -ListText $list -Root $inst) -eq '') 'The folder it was made from matches.'
[IO.File]::WriteAllText((Join-Path $inst 'Tools\Leftover.ps1'),'x'); New-Tree $inst @{'Core\Dropped.ps1'='an older version had this'}
Assert-That ((Get-YumProgramListProblem -ListText $list -Root $inst) -eq '') 'Files only the user''s folder has (left by older versions - the setup and the updater never remove them) do not count.'
[IO.File]::WriteAllText((Join-Path $inst 'UI\Xaml\Theme.xaml'),'<test build/>')
Assert-That ((Get-YumProgramListProblem -ListText $list -Root $inst) -eq 'ui\xaml\theme.xaml differs') 'A changed program file is found.'
[IO.File]::WriteAllText((Join-Path $inst 'UI\Xaml\Theme.xaml'),'<lavender/>'); [IO.File]::Delete((Join-Path $inst 'Core\A.ps1'))
Assert-That ((Get-YumProgramListProblem -ListText $list -Root $inst) -eq 'core\a.ps1 is missing') 'A missing program file is found.'
[IO.File]::WriteAllText((Join-Path $inst 'Core\A.ps1'),'a')
Assert-That ((Get-YumProgramListProblem -ListText '' -Root $inst) -match 'no list') 'No list is reported.'
Assert-That ((Get-YumProgramListProblem -ListText 'not a list' -Root $inst) -match 'damaged') 'A damaged list is reported.'
Assert-That ((Get-YumProgramListProblem -ListText (('0'*64)+' ..\..\windows\win.ini') -Root $inst) -match 'damaged') 'A list never reaches outside the folder.'
Assert-That ((Get-YumProgramListProblem -ListText (('0'*64)+' c:\windows\win.ini') -Root $inst) -match 'damaged') 'A list never names a full path.'
foreach($bad in '\windows\win.ini','/windows/win.ini','core/../../x.ps1','core\..\..\x.ps1','..'){ Assert-That ((Get-YumProgramListProblem -ListText (('0'*64)+' '+$bad) -Root $inst) -match 'damaged') ("A list never reaches outside the folder ($bad).") }

# ---------- the admin-only copy (stood-in permission checks, a Temp base folder)
$script:Orig=@{}; foreach($n in 'Test-YumIsElevated','Test-YumAdminOnlyFolder','Get-YumSecurityProblem','Set-YumAdminOnlyAcl','Test-YumRunningProtected'){ $script:Orig[$n]=(Get-Item "Function:\$n").ScriptBlock }
function Test-YumIsElevated { return $true }
function Test-YumAdminOnlyFolder { param($Path,$StopAt) return '' }
function Get-YumSecurityProblem { param($Sddl,$What) return '' }
function Set-YumAdminOnlyAcl { param($Path) }
function Test-YumRunningProtected { return $false }
$savedBase=$script:YumProtectedBaseOverride; $script:YumProtectedBaseOverride=(Join-Path $tmp 'base')
$savedRoot=$script:Yum.Root
try{
    $script:Yum.Root=$inst
    $prot=Install-YumProtectedCopy -Source $inst -InstallRoot $inst
    Assert-That ($prot.StartsWith((Join-Path $tmp 'base'),[StringComparison]::OrdinalIgnoreCase)) 'The test copy is in the Temp base folder.'
    $kept=[IO.File]::ReadAllText((Join-Path $prot 'program-files.sha256'))
    Assert-That ($kept -ceq (Get-YumProgramFileList -Root $prot)) 'The copy keeps the list of its own program files.'
    Assert-That ($kept -match ' core\\dropped\.ps1' -and $kept -notmatch 'leftover') 'Made from the user''s folder, the copy also has (and lists) the old program files only that folder has; other tools are never copied.'
    Assert-That ((Get-YumProtectedCopyProblem -ProtectedRoot $prot -InstallRoot $inst) -eq '') 'A fresh copy matches.'

    # The CEO's case: the same VERSION reinstalled with other files - out of date, and the reason hands over for the repair.
    [IO.File]::WriteAllText((Join-Path $inst 'UI\Xaml\Theme.xaml'),'<published 5.28.9/>')
    $why=Get-YumProtectedCopyProblem -ProtectedRoot $prot -InstallRoot $inst
    Assert-That ($why -match 'other program files' -and $why -match 'ui\\xaml\\theme\.xaml differs') ('Same VERSION, one changed file: the copy is out of date ({0}).' -f $why)
    Assert-That ($why -match 'version') 'The reason names the version, so the admin-only copy hands over to the user''s YUMRAM for the repair (Start-YumInstalledCopyForRepair).'
    Assert-That ([bool](Get-YumProtectedCopyProblem -ProtectedRoot $prot -InstallRoot $inst) -and -not (Get-YumProtectedCopyProblem -ProtectedRoot $prot -InstallRoot $inst -IgnoreVersion)) 'Only the version check (not the safety check) finds it.'
    # ... and the next administrator start rebuilds it (what Invoke-YumElevationUpkeep runs).
    [void](Install-YumProtectedCopy -Source $inst -InstallRoot $inst)
    Assert-That ([IO.File]::ReadAllText((Join-Path $prot 'UI\Xaml\Theme.xaml')) -eq '<published 5.28.9/>') 'Rebuilt: the copy has the new file.'
    Assert-That ((Get-YumProtectedCopyProblem -ProtectedRoot $prot -InstallRoot $inst) -eq '') 'Rebuilt: the copy matches again.'

    # A copy made by an older YUMRAM (no list): out of date once, with "version" in the reason, and rebuilt like any other.
    [IO.File]::Delete((Join-Path $prot 'program-files.sha256'))
    $why=Get-YumProtectedCopyProblem -ProtectedRoot $prot -InstallRoot $inst
    Assert-That ($why -match 'older YUMRAM' -and $why -match 'version') ('A copy without a list is out of date ({0}).' -f $why)
    [void](Install-YumProtectedCopy -Source $inst -InstallRoot $inst); Assert-That ((Get-YumProtectedCopyProblem -ProtectedRoot $prot -InstallRoot $inst) -eq '') 'Rebuilt with a list.'

    # An in-app update: the copy is refreshed from the checked package (no leftovers); the user's folder gets the same
    # package on top of its old files. That must match - no extra Windows prompt after an update.
    $pkg=Join-Path $tmp 'package'; $pkgFiles=$base.Clone(); $pkgFiles['VERSION']='5.30.0'; $pkgFiles['Core\New.ps1']='new'; $pkgFiles['UI\Xaml\Theme.xaml']='<5.30.0/>'; New-Tree $pkg $pkgFiles
    $script:Yum.Root=$prot; function Test-YumRunningProtected { return $true }
    [void][IO.Directory]::CreateDirectory((Join-Path $prot 'Runtime\Temp')); $staged=Join-Path $prot 'Runtime\Temp\update'; New-Tree $staged $pkgFiles
    [void](Install-YumProtectedCopy -Source $staged -InstallRoot $inst)
    Assert-That ([IO.File]::ReadAllText((Join-Path $prot 'program-files.sha256')) -notmatch 'leftover|dropped') 'Refreshed from the package, the copy lists only the package''s files.'
    Assert-That ((Get-YumProtectedCopyProblem -ProtectedRoot $prot -InstallRoot $inst) -match 'version 5\.30\.0, your YUMRAM is 5\.28\.9') 'Before the user''s folder is updated, the copy is a newer version.'
    New-Tree $inst $pkgFiles   # what the updater does to the user's folder: copies the package over, removes nothing
    Assert-That (Test-Path (Join-Path $inst 'Core\Dropped.ps1')) 'The user''s folder still has the old leftovers.'
    Assert-That ((Get-YumProtectedCopyProblem -ProtectedRoot $prot -InstallRoot $inst) -eq '') 'After the update the copy matches, leftovers and all - no extra prompt.'
    $script:Yum.Root=$inst; function Test-YumRunningProtected { return $false }

    # A copy that stopped half-way never matches: the list goes before the copy starts and comes back only once it is complete.
    $el=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Elevation.ps1'))
    $fn=[regex]::Match($el,'(?s)function Install-YumProtectedCopy \{.*?\n\}').Value
    Assert-That ($fn.IndexOf('[IO.File]::Delete($list)') -ge 0 -and $fn.IndexOf('[IO.File]::Delete($list)') -lt $fn.IndexOf('Copy-YumProgramTree -From $src -To $prot') -and $fn.IndexOf('WriteAllText($list') -gt $fn.IndexOf('Copy-YumProgramTree -From $src -To $prot')) 'The list is removed before copying and written after it.'
    Assert-That ($fn -match 'Get-YumProgramListProblem -ListText \$kept -Root \$src') 'The new copy is checked against what it was made from before its list is written.'
}finally{
    foreach($n in @($script:Orig.Keys)){ Set-Item "Function:\$n" $script:Orig[$n] }
    $script:YumProtectedBaseOverride=$savedBase; $script:Yum.Root=$savedRoot
}
# ---------- what the check adds to a start (CEO: report the number from the runner). A no-prompt start runs it at most
# twice: in the user's YUMRAM before it starts the task, and in the admin-only copy itself. Measured on this checkout's
# real program files; reported, not asserted (shared runners vary).
$realList=Get-YumProgramFileList -Root $repoRoot
$ms=@(); for($i=0;$i -lt 9;$i++){ $sw=[Diagnostics.Stopwatch]::StartNew(); $d=Get-YumProgramListProblem -ListText $realList -Root $repoRoot; $sw.Stop(); Assert-That ($d -eq '') 'The checkout matches its own list.'; $ms+=$sw.Elapsed.TotalMilliseconds }
$warm=@($ms | Select-Object -Skip 1 | Sort-Object); $median=$warm[[int][Math]::Floor($warm.Count/2)]
$timing='{0} files, first {1:0} ms, median {2:0} ms, max {3:0} ms, per start ~{4:0} ms' -f @($realList -split "`r`n" | Where-Object { $_ }).Count,$ms[0],$median,$warm[-1],($ms[0]+$median)
# The runner shows only the last line (160 characters), so the timing leads it.
"Passed; program-file check: $timing. The admin-only copy is rebuilt when a listed file differs, also with the same version."
}finally{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
