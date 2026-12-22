#requires -Version 5.1
# 5.29.3 (Q-055, Q-056, Q-057): leftover cleanup keeps its hands off a second copy that is still installed, off saves and
# mods outside Program Files, and off folders that only hold plug-ins.
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
$tag=[guid]::NewGuid().ToString('N').Substring(0,8); $box=Join-Path ([IO.Path]::GetFullPath($env:TEMP)) ('yum-copies-'+$tag)
$reg="HKCU:\Software\ZzqTwin$tag"; $oldPf=$env:ProgramFiles; $oldPf86=${env:ProgramFiles(x86)}; $oldPfW=$env:ProgramW6432; $oldApp=$env:APPDATA; $oldLocal=$env:LOCALAPPDATA
try{
    # 1. Two copies (Q-056): same name, same key text, one in each Program Files.
    $pf=Join-Path $box 'Program Files'; $pf86=Join-Path $box 'Program Files (x86)'; $n="ZzqTwin$tag"
    foreach($d in "$pf\$n","$pf86\$n"){ New-Item -ItemType Directory -Path $d -Force | Out-Null; [IO.File]::WriteAllText("$d\core.dll",'x') }
    New-Item -Path $reg -Force | Out-Null
    $env:ProgramFiles=$pf; ${env:ProgramFiles(x86)}=$pf86; $env:ProgramW6432=$pf
    # Temp is inside AppData on most PCs, and YUMRAM never ticks a folder there by itself. The made-up Program Files must not
    # count as AppData, so AppData is made up too. The check right below shows that the rule itself still holds.
    $env:APPDATA=Join-Path $box 'AppData\Roaming'; $env:LOCALAPPDATA=Join-Path $box 'AppData\Local'
    New-Item -ItemType Directory -Path "$env:LOCALAPPDATA\$n" -Force | Out-Null; [IO.File]::WriteAllText("$env:LOCALAPPDATA\$n\settings.ini",'x')
    $mk={ param([string]$Name,[string]$Entry,[string]$Folder,[bool]$Broken=$false,[string]$Uninst='') [pscustomobject]@{Kind='Desktop';Name=$Name;Publisher='';Version='1';InstallLocation=$Folder;DisplayIcon='';UninstallString=$Uninst;RegistryPath='HKLM\SOFTWARE\X\'+$n;RegistryView='Registry32';KeyName=$n;ProductCode='';EntryPath=$Entry;OtherEntries=@();Broken=$Broken} }
    $p32=& $mk $n 'HKLM\SOFTWARE\WOW6432Node\X\T' "$pf86\$n"; $p64=& $mk $n 'HKLM\SOFTWARE\X\T' "$pf\$n"
    Assert-That (-not (Test-YumSameProgram -Program $p32 -Other $p64) -and (Test-YumSameProgram -Program $p32 -Other $p32)) 'Same name and key text, other folder: two programs.'
    $same=& $mk $n 'HKLM\SOFTWARE\X\T' "$pf86\$n"; Assert-That (Test-YumSameProgram -Program $p32 -Other $same) 'Two entries for the same folder: one program.'
    Assert-That (-not (Test-YumSameProgram -Program $p32 -Other (& $mk 'Else' 'HKLM\SOFTWARE\X\E' "$pf86\$n"))) 'Another name is another program.'
    $o1=[pscustomobject]@{Name='A';RegistryPath='HKCU\a'}; Assert-That ((Test-YumSameProgram -Program $o1 -Other $o1) -and -not (Test-YumSameProgram -Program $o1 -Other ([pscustomobject]@{Name='A';RegistryPath='HKCU\b'}))) 'Without entries: key and name decide.'
    $rows=@(Find-YumProgramLeftovers -Program $p32 -OtherPrograms @($p64)); $say=($rows | ForEach-Object { '{0} {1} {2}' -f $_.Type,$_.Path,$_.Ticked }) -join ' | '
    Assert-That (@($rows | Where-Object { $_.Path -ieq "$pf\$n" }).Count -eq 0) "The other copy's folder is never listed: $say"
    Assert-That (@($rows | Where-Object { $_.Path -ieq "$pf86\$n" -and $_.Ticked }).Count -eq 1) "Its own folder still is: $say"
    $rk=@($rows | Where-Object { $_.Type -eq 'Registry' -and $_.Path -like "HKCU\*\$n" }); Assert-That ($rk.Count -eq 1 -and -not $rk[0].Ticked -and $rk[0].Note -match 'another copy') 'Settings both copies share are not ticked.'
    # The other copy names no folder: what is found by name is listed, never ticked and never automatic.
    $rows=@(Find-YumProgramLeftovers -Program $p32 -OtherPrograms @((& $mk $n 'HKLM\SOFTWARE\X\T' '' $false 'MsiExec.exe /X{0}'))); $by=@($rows | Where-Object { $_.Path -ieq "$pf\$n" })
    Assert-That ($by.Count -eq 1 -and -not $by[0].Ticked -and -not $by[0].Auto -and $by[0].Note -match 'another copy') 'Found by name only: look first.'
    # Gone for good: as before.
    $rows=@(Find-YumProgramLeftovers -Program $p32 -OtherPrograms @()); Assert-That (@($rows | Where-Object { $_.Type -eq 'Registry' -and $_.Ticked }).Count -eq 1 -and @($rows | Where-Object { $_.Path -ieq "$pf\$n" -and $_.Ticked }).Count -eq 1) 'No other copy: ticked as before.'
    $ad=@($rows | Where-Object { $_.Path -ieq "$env:LOCALAPPDATA\$n" }); Assert-That ($ad.Count -eq 1 -and -not $ad[0].Ticked) 'Its folder in AppData is listed, never ticked by itself.'
    # Behind one line in the list (same version too): the second copy still counts, a broken one does not.
    $line=& $mk $n 'HKLM\SOFTWARE\WOW6432Node\X\T' "$pf86\$n"; $line | Add-Member -NotePropertyName Copies -NotePropertyValue @($line,$p64)
    $used=@(Get-YumLeftoverUsedFolders -Except $p32 -Programs @($line)); Assert-That ($used.Count -eq 1 -and $used[0] -eq "$pf\$n".ToLowerInvariant()) ('Second copy behind the same line: {0}' -f ($used -join ','))
    $bad=& $mk $n 'HKLM\SOFTWARE\X\T' "$pf\$n" $true; $line.Copies=@($line,$bad); Assert-That (@(Get-YumLeftoverUsedFolders -Except $p32 -Programs @($line)).Count -eq 0) 'A broken entry protects nothing.'
    Assert-That (@(Get-YumOtherCopies -Program $null -Programs @($p32,$p64,$null)).Count -eq 2) 'Nothing excepted: all.'
    $item=[pscustomobject]@{Type='Folder';Path="$pf\$n"}; $res=@(Remove-YumProgramLeftovers -Program $p32 -Items @($item) -OtherPrograms @($p64)); Assert-That (-not $res[0].Removed -and [IO.File]::Exists("$pf\$n\core.dll")) ('Even when asked for: {0}' -f $res[0].Result)
    # Its entry in the list: that of a copy still installed is not offered, a real one in Windows' list is read with its place.
    $entry='HKCU\Software\ZzqTwin'+$tag; $me=& $mk 'Zzq Other Name' 'HKCU\Software\Nowhere' "$pf86\$n"; $me.OtherEntries=@($entry)
    $live=& $mk 'Zzq Other Name' $entry "$pf\$n"
    Assert-That (@(Find-YumProgramLeftovers -Program $me -OtherPrograms @($live) | Where-Object { $_.Path -eq $entry -and $_.Display -like '*installed-programs list*' }).Count -eq 0) 'The entry of the copy that stays is not offered.'
    Assert-That (@(Find-YumProgramLeftovers -Program $me -OtherPrograms @() | Where-Object { $_.Path -eq $entry -and $_.Display -like '*installed-programs list*' }).Count -eq 1) 'A stale second entry still is.'
    Assert-That (@(Get-YumInstalledPrograms | Where-Object { @($_.Copies).Count -lt 1 -or @($_.Copies | Where-Object { $_.EntryPath -eq $null }).Count }).Count -eq 0) 'Every line of the real list knows its copies.'
    Assert-That ((Get-YumProgramHome -Program ([pscustomobject]@{UninstallString='"D:\Zz\App\unins000.exe" /S'})) -eq 'd:\zz\app' -and (Get-YumProgramHome -Program ([pscustomobject]@{UninstallString=($env:windir+'\System32\msiexec.exe /X{1}')})) -eq '') 'Its home from its uninstaller, never a Windows folder.'
    Assert-That (@(Get-YumProgramPlaces -Program ([pscustomobject]@{InstallLocation='D:\Zz\App\';DisplayIcon='D:\Zz\App\a.exe,0'})) -contains 'd:\zz\app\a.exe') 'Places.'
    Assert-That (@(Get-YumProgramRoots) -contains ($pf.ToLowerInvariant()+'\')) 'Program folders.'

    # 2. A game outside Program Files (Q-057).
    $game=Join-Path $box 'Games\Zzq Quest'; $g=[pscustomobject]@{Kind='Desktop';Name='Zzq Quest';Publisher='';InstallLocation=$game;DisplayIcon='';UninstallString='';RegistryPath='HKCU\g';KeyName='g'}
    $look={ param($Prog=$g) @(Find-YumProgramLeftovers -Program $Prog -OtherPrograms @() | Where-Object { $_.Path -ieq [string]$Prog.InstallLocation }) }
    New-Item -ItemType Directory -Path "$game\data" -Force | Out-Null; $r=@(& $look); Assert-That ($r.Count -eq 1 -and $r[0].Ticked) 'Nothing left in it: ticked.'
    [IO.File]::WriteAllText("$game\data\slot1.dat",'my game'); $r=@(& $look); Assert-That ($r.Count -eq 1 -and -not $r[0].Ticked -and -not $r[0].Auto -and $r[0].Files -eq 1 -and $r[0].Note -match 'saves, mods') 'Anything left in it: look first.'
    Add-YumLeftoverRowText -Rows $r; Assert-That ($r[0].Line2 -match '1 files' -and $r[0].Line2 -notmatch 'empty') ('A small file is not "empty": {0}' -f $r[0].Line2)
    $f=$g.PSObject.Copy(); $f | Add-Member -NotePropertyName Forced -NotePropertyValue $true; $r=@(& $look $f); Assert-That ($r[0].Ticked) 'YUMRAM removes the whole program itself: ticked.'
    New-Item -ItemType Directory -Path "$game\Mods" | Out-Null; $r=@(& $look $f); Assert-That (-not $r[0].Ticked -and $r[0].Note -match 'look first') 'With mods in it: look first, also then.'
    $st=Join-Path $pf86 'Steam\steamapps\common\Zzq Steam'; New-Item -ItemType Directory -Path $st -Force | Out-Null; [IO.File]::WriteAllText("$st\slot.dat",'x'); $s=$g.PSObject.Copy(); $s.InstallLocation=$st
    $r=@(& $look $s); Assert-That ($r.Count -eq 1 -and -not $r[0].Ticked -and -not $r[0].Auto) 'A Steam game inside Program Files is a game too.'

    # 3. Old folders nothing owns (Q-055).
    $old=(Get-Date).AddDays(-400); $pr=Join-Path $box 'Old'
    foreach($x in 'Zzq Plugins','Zzq Empty','Zzq Registered','Zzq Closed'){ New-Item -ItemType Directory -Path "$pr\$x" -Force | Out-Null; if($x -ne 'Zzq Empty'){ [IO.File]::WriteAllText("$pr\$x\part.dll",'x'); (Get-Item "$pr\$x\part.dll").LastWriteTime=$old } }
    New-Item -ItemType Directory -Path "$pr\Zzq Closed\in" | Out-Null; Remove-Item "$pr\Zzq Closed\part.dll"
    $user=[Security.Principal.WindowsIdentity]::GetCurrent().User; $deny=New-Object Security.AccessControl.FileSystemAccessRule($user,[Security.AccessControl.FileSystemRights]::ListDirectory,[Security.AccessControl.AccessControlType]::Deny)
    $acl=[IO.Directory]::GetAccessControl("$pr\Zzq Closed\in"); $acl.AddAccessRule($deny); [IO.Directory]::SetAccessControl("$pr\Zzq Closed\in",$acl)
    foreach($x in 'Zzq Plugins','Zzq Empty','Zzq Registered','Zzq Closed'){ (Get-Item "$pr\$x").LastWriteTime=$old }
    try{ $o=@(Find-YumOrphanLeftovers -Programs @() -Roots @(@{P=$pr;Kind='Program'}) -MenuFolders @() -NoSystem -Registered @("$pr\Zzq Registered\part.dll")) }
    finally{ $acl=[IO.Directory]::GetAccessControl("$pr\Zzq Closed\in"); [void]$acl.RemoveAccessRule($deny); [IO.Directory]::SetAccessControl("$pr\Zzq Closed\in",$acl) }
    $t=@{}; foreach($x in $o){ $t[[IO.Path]::GetFileName([string]$x.Path)]=$x }
    Assert-That (-not $t['Zzq Plugins'].Ticked -and $t['Zzq Plugins'].Note -match 'plug-ins') 'Plug-ins: listed, look first.'
    Assert-That ($t['Zzq Empty'].Ticked) 'Really empty: ticked.'
    Assert-That (-not $t.ContainsKey('Zzq Registered')) 'Holds a part Windows has registered: not listed.'
    Assert-That (-not $t['Zzq Closed'].Ticked -and $t['Zzq Closed'].Unread) 'Could not be read: never called empty.'
    $env:ProgramFiles=$oldPf; ${env:ProgramFiles(x86)}=$oldPf86; $env:ProgramW6432=$oldPfW
    $sw=[Diagnostics.Stopwatch]::StartNew(); $parts=@(Get-YumRegisteredParts); $ms=$sw.ElapsedMilliseconds
    Assert-That ($parts.Count -gt 100 -and @($parts | Where-Object { $_ -match '(?i)\\system32\\' }).Count -gt 20) ('Registered parts are read: {0}' -f $parts.Count)
    'LeftoverCopiesTest passed ({0} registered parts in {1} ms)' -f $parts.Count,$ms
}finally{
    $env:APPDATA=$oldApp; $env:LOCALAPPDATA=$oldLocal
    $env:ProgramFiles=$oldPf; ${env:ProgramFiles(x86)}=$oldPf86; $env:ProgramW6432=$oldPfW
    Remove-Item -Path $reg -Recurse -Force -ErrorAction SilentlyContinue; Remove-Item -LiteralPath $box -Recurse -Force -ErrorAction SilentlyContinue
}
