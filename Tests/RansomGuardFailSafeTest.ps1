#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.4 (GitHub #18): the ransomware guard fails safe. Lost changes (watcher error / overflow) show as "degraded" and are
# recovered; a decoy renamed while changes were lost is still an alarm; a busy writer that holds none of the files is never
# paused; a paused program carries on by itself when the lease runs out, when the guard stops, and - through the watchdog
# process - when YUMRAM is gone; a wrong start time (recycled process ID) is never resumed or ended. Temp folders only.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
function Wait-YumIncident($g,[int]$Seconds=10){ $inc=$null; $end=(Get-Date).AddSeconds($Seconds); while((Get-Date) -lt $end){ if($g.Incidents.TryDequeue([ref]$inc)){ return $inc }; Start-Sleep -Milliseconds 100 }; return $null }
function Wait-Until([scriptblock]$Cond,[int]$Seconds=10){ $end=(Get-Date).AddSeconds($Seconds); while((Get-Date) -lt $end){ if(& $Cond){ return $true }; Start-Sleep -Milliseconds 200 }; return [bool](& $Cond) }
function Test-Suspended([int]$Id){ try{ $p=Get-Process -Id $Id -ErrorAction Stop; $th=@($p.Threads); return ($th.Count -gt 0 -and @($th | Where-Object { $_.ThreadState -ne 'Wait' -or [string]$_.WaitReason -ne 'Suspended' }).Count -eq 0) }catch{ return $false } }
function Start-Sleeper { return (Start-Process powershell.exe -ArgumentList '-NoProfile','-Command','Start-Sleep -Seconds 300' -WindowStyle Hidden -PassThru) }
$root=$null
$kids=New-Object System.Collections.Generic.List[object]; $g=$null
try{
    $root=Join-Path ([IO.Path]::GetTempPath()) ('yum-rgfs-'+[guid]::NewGuid().ToString('N')); [void][IO.Directory]::CreateDirectory($root)
    $cfg=Join-Path $root 'settings'; [void][IO.Directory]::CreateDirectory($cfg); $script:Yum.ConfigDirectory=$cfg
    Initialize-YumRansomGuardType
    Assert-That ([YumScan.RansomGuard]::LeaseFile -eq (Join-Path $cfg 'ransom-paused.txt') -and [IO.File]::Exists([YumScan.RansomGuard]::WatchdogScript)) 'The lease file and the watchdog are set up.'
    $mx='Local\YUMRAM-RansomGuard-FS-'+$PID
    $watched=Join-Path $root 'docs'; [void][IO.Directory]::CreateDirectory($watched)

    # 1. Lost changes: the folder shows as degraded, the watcher is rebuilt, the strip never says plain "on" meanwhile.
    $g=New-Object YumScan.RansomGuard
    Assert-That ($g.Start([string[]]@($watched),$mx) -and $g.Health -eq 'Healthy') 'The guard starts healthy.'
    $g.SimulateWatcherError(0)
    Assert-That ($g.Health -eq 'Degraded' -and $g.Folders[0].State -eq 'Degraded' -and $g.Folders[0].Detail -match 'missed' -and $g.WatcherErrors -eq 1) 'A watcher overflow marks the folder degraded.'
    $script:YumRansomGuard=$g
    Assert-That ((Get-YumRansomGuardHealthText) -match 'docs: too many changes' -and (Get-YumRansomGuardStatus).Health -eq 'Degraded') 'The Security page says which folder missed changes.'
    # A decoy renamed while nobody listens is still an alarm (not quietly put back).
    $d0=$g.Decoys[0]; [IO.File]::SetAttributes($d0,'Normal'); Rename-Item -LiteralPath $d0 -NewName ([IO.Path]::GetFileName($d0)+'.locked')
    $inc=Wait-YumIncident $g 10
    Assert-That ($null -ne $inc -and $inc.Reason -match 'renamed a protected decoy' -and $inc.Reason -match '\.locked') ('A decoy renamed while changes were lost raises the alarm (got: {0}).' -f $(if($inc){$inc.Reason}else{'nothing'}))
    Assert-That (Wait-Until { $g.Health -eq 'Healthy' } 10) 'The watcher is rebuilt and the folder is healthy again.'
    $notes=@(); $n=$null; while($g.Notes.TryDequeue([ref]$n)){ $notes+=$n }
    Assert-That (@($notes | Where-Object { $_ -match 'watching .* again' }).Count -ge 1) 'Rebuilding the watcher is written to the log.'
    $script:YumRansomGuard=$null; $g.Dispose(); $g=$null

    # 2. A busy writer that holds none of the files is named as a suspect at most - never paused.
    $busy=Start-Process powershell.exe -ArgumentList '-NoProfile','-Command',('$f=Join-Path ''ROOTDIR'' ''busy.bin''; for($i=0;$i -lt 3000;$i++){ [IO.File]::WriteAllText($f,[string]$i); Start-Sleep -Milliseconds 5 }'.Replace('ROOTDIR',$root)) -WindowStyle Hidden -PassThru; $kids.Add($busy)
    Start-Sleep -Seconds 2
    $g=New-Object YumScan.RansomGuard; $g.MinWrites=1
    Assert-That ($g.Start([string[]]@($watched),$mx)) 'The guard starts again.'
    $sub=Join-Path $watched 'photos'; [void][IO.Directory]::CreateDirectory($sub)
    1..14 | ForEach-Object { $f=Join-Path $sub "img$_.jpg"; [IO.File]::WriteAllText($f,'x'); Rename-Item -LiteralPath $f -NewName "img$_.jpg.crypted" }
    $inc=Wait-YumIncident $g 8
    Assert-That ($null -ne $inc -and $inc.Reason -match 'renamed 1[0-9] of your files') 'The rename burst raises the alarm.'
    Assert-That (-not $inc.Pid -and -not $inc.Paused -and -not (Test-Suspended $busy.Id)) ('The busiest writer is not paused (suspect: {0}).' -f $inc.SuspectName)
    $t=Get-YumRansomIncidentText -Incident $inc; Assert-That ($t -match 'nothing was paused') 'The message says nothing was paused.'
    $g.Dispose(); $g=$null

    # 2b. Ordinary bulk work raises no alarm: unzipping, a git-style checkout (write temp, rename into place), finished downloads.
    $g=New-Object YumScan.RansomGuard
    Assert-That ($g.Start([string[]]@($watched),$mx)) 'The guard starts for the bulk-work checks.'
    $src=Join-Path $root 'zipsrc'; [void][IO.Directory]::CreateDirectory($src); 1..60 | ForEach-Object { [IO.File]::WriteAllText((Join-Path $src "photo$_.jpg"),"img $_") }
    Add-Type -AssemblyName System.IO.Compression.FileSystem; $zp=Join-Path $root 'photos.zip'; [IO.Compression.ZipFile]::CreateFromDirectory($src,$zp)
    [IO.Compression.ZipFile]::ExtractToDirectory($zp,(Join-Path $watched 'unzipped'))
    $repo=Join-Path $watched 'repo'; [void][IO.Directory]::CreateDirectory($repo)
    1..40 | ForEach-Object { $tmpf=Join-Path $repo ".file$_.cs.lock"; [IO.File]::WriteAllText($tmpf,"class C$_ {}"); Move-Item -LiteralPath $tmpf -Destination (Join-Path $repo "file$_.cs") }
    $dl=Join-Path $watched 'downloads'; [void][IO.Directory]::CreateDirectory($dl)
    1..20 | ForEach-Object { $c=Join-Path $dl "setup$_.exe.crdownload"; [IO.File]::WriteAllText($c,'x'); Rename-Item -LiteralPath $c -NewName "setup$_.exe" }
    Assert-That ($null -eq (Wait-YumIncident $g 4)) 'Unzipping, a git-style checkout and finished downloads raise no alarm.'
    $g.Dispose(); $g=$null
    # 3. Leases: a paused program carries on by itself; Dispose resumes; identity is checked.
    $g=New-Object YumScan.RansomGuard
    Assert-That ($g.Start([string[]]@($watched),$mx)) 'The guard starts for the lease tests.'
    $k1=Start-Sleeper; $kids.Add($k1); Start-Sleep -Milliseconds 800
    $s1=[YumScan.RansomGuard]::StartTimeOf($k1.Id)
    Assert-That (-not $g.SuspendLeased($k1.Id,$s1+1,60) -and -not (Test-Suspended $k1.Id)) 'A wrong start time (a recycled process ID) is never paused.'
    Assert-That ($g.SuspendLeased($k1.Id,$s1,3) -and (Test-Suspended $k1.Id)) 'The right process is paused.'
    Assert-That ([IO.File]::ReadAllText([YumScan.RansomGuard]::LeaseFile) -match ('^{0}\|{1}\|' -f $k1.Id,$s1)) 'The pause is written to the lease file.'
    Assert-That (Wait-Until { -not (Test-Suspended $k1.Id) } 10) 'When the lease runs out, it carries on by itself.'
    Assert-That (-not [YumScan.RansomGuard]::HasLease($k1.Id,$s1) -and -not [IO.File]::Exists([YumScan.RansomGuard]::LeaseFile)) 'The lease is gone afterwards.'
    Assert-That (-not [YumScan.RansomGuard]::EndProcess($k1.Id,$s1+1) -and -not $k1.HasExited) 'End with a wrong start time ends nothing.'
    [void]$g.SuspendLeased($k1.Id,$s1,120)
    $g.Dispose(); $g=$null
    Assert-That (-not (Test-Suspended $k1.Id)) 'Stopping the guard (closing YUMRAM) resumes every paused program.'

    # 4. YUMRAM gone: the watchdog resumes it. (A stand-in "YUMRAM" process is ended while the program is paused.)
    $g=New-Object YumScan.RansomGuard
    Assert-That ($g.Start([string[]]@($watched),$mx)) 'The guard starts for the watchdog test.'
    $fake=Start-Sleeper; $kids.Add($fake); $k2=Start-Sleeper; $kids.Add($k2); Start-Sleep -Milliseconds 800
    $s2=[YumScan.RansomGuard]::StartTimeOf($k2.Id)
    Assert-That ($g.SuspendLeased($k2.Id,$s2,120) -and (Test-Suspended $k2.Id)) 'Paused for the watchdog test.'
    $wd=Start-Process powershell.exe -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',('"{0}"' -f [YumScan.RansomGuard]::WatchdogScript),'-Parent',$fake.Id,'-TargetPid',$k2.Id,'-StartTime',$s2,'-Seconds',120,'-LeaseFile',('"{0}"' -f [YumScan.RansomGuard]::LeaseFile) -WindowStyle Hidden -PassThru
    $kids.Add($wd); Start-Sleep -Seconds 4
    Assert-That (Test-Suspended $k2.Id) 'While "YUMRAM" runs and the lease is open, the watchdog waits.'
    $fake.Kill()
    Assert-That (Wait-Until { -not (Test-Suspended $k2.Id) } 15) 'When YUMRAM is gone, the watchdog resumes the paused program.'
    Assert-That (Wait-Until { $wd.HasExited } 10) 'The watchdog then exits.'
    $g.Dispose(); $g=$null

    # 5. A pause left in the lease file by a crashed YUMRAM is settled at the next start - only for the same instance.
    Add-Type -Name YumSusp -Namespace T -MemberDefinition '[DllImport("ntdll.dll")] public static extern int NtSuspendProcess(IntPtr h); [DllImport("kernel32.dll")] public static extern IntPtr OpenProcess(int a, bool i, int p); [DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr h);'
    function Suspend-Raw([int]$Id){ $hp=[T.YumSusp]::OpenProcess(0x0800,$false,$Id); [void][T.YumSusp]::NtSuspendProcess($hp); [void][T.YumSusp]::CloseHandle($hp) }
    $k3=Start-Sleeper; $kids.Add($k3); $k4=Start-Sleeper; $kids.Add($k4); Start-Sleep -Milliseconds 800
    Suspend-Raw $k3.Id; Suspend-Raw $k4.Id   # as a crashed YUMRAM would leave them
    $s3=[YumScan.RansomGuard]::StartTimeOf($k3.Id); $s4=[YumScan.RansomGuard]::StartTimeOf($k4.Id)
    [IO.File]::WriteAllLines([YumScan.RansomGuard]::LeaseFile,[string[]]@(('{0}|{1}|0' -f $k3.Id,$s3),('{0}|{1}|0' -f $k4.Id,($s4+12345))))
    $g=New-Object YumScan.RansomGuard; [void]$g.Start([string[]]@($watched),$mx)
    Assert-That (-not (Test-Suspended $k3.Id)) 'At start, a program left paused by a crashed YUMRAM is resumed.'
    Assert-That (Test-Suspended $k4.Id) 'A stale record never resumes a different process that reused the ID.'
    Assert-That (-not [IO.File]::Exists([YumScan.RansomGuard]::LeaseFile)) 'The settled records are removed.'
    [void][YumScan.RansomGuard]::Resume($k4.Id)
    $g.Dispose(); $g=$null
    # 5b. End quarantines only the exact program file seen at the alarm (hash + file ID read then, #15's verified move).
    $bin=Join-Path $root 'bin'; [void][IO.Directory]::CreateDirectory($bin)
    function Start-Fakeware([string]$Name){ $exe=Join-Path $bin $Name; Copy-Item -LiteralPath (Join-Path $env:windir 'System32\PING.EXE') -Destination $exe -Force; $p=Start-Process $exe -ArgumentList '-n','300','127.0.0.1' -WindowStyle Hidden -PassThru; $kids.Add($p); Start-Sleep -Milliseconds 600; return $p }
    function New-Incident($p,[string]$Exe,[switch]$NoIdentity){ $i=New-Object YumScan.RansomIncident; $i.Pid=$p.Id; $i.StartTime=[YumScan.RansomGuard]::StartTimeOf($p.Id); $i.ExePath=$Exe; $i.Name=[IO.Path]::GetFileName($Exe); $i.Reason='test'
        if(-not $NoIdentity){ $s=''; $f=''; [YumScan.RansomGuard]::ExeIdentity($Exe,[ref]$s,[ref]$f); $i.ExeSha256=$s; $i.ExeFileId=$f }; return $i }
    $pa=Start-Fakeware 'fakeware-a.exe'; $ea=Join-Path $bin 'fakeware-a.exe'; $ia=New-Incident $pa $ea
    Assert-That ($ia.ExeSha256 -eq (Get-FileHash -LiteralPath $ea -Algorithm SHA256).Hash -and $ia.ExeFileId -match '^[0-9A-F]{8}-[0-9A-F]{16}$') 'The running program file is identified (SHA-256 + file ID) at the alarm.'
    $r=Invoke-YumRansomIncidentAction -Incident $ia -Action End
    Assert-That ($pa.WaitForExit(5000) -and -not [IO.File]::Exists($ea) -and $r.Message -match 'moved to quarantine') ('End stops it and quarantines that exact file: '+$r.Message)
    $qi=@(Get-YumQuarantine | Where-Object { $_.Original -eq $ea })[0]; Assert-That ($qi -and $qi.Sha256 -eq $ia.ExeSha256) 'The quarantine record carries the alarm-time hash.'
    $pb=Start-Fakeware 'fakeware-b.exe'; $eb=Join-Path $bin 'fakeware-b.exe'; $ib=New-Incident $pb $eb -NoIdentity
    $r=Invoke-YumRansomIncidentAction -Incident $ib -Action End
    Assert-That ($pb.WaitForExit(5000) -and [IO.File]::Exists($eb) -and $r.Message -match 'not moved to quarantine') 'Without the alarm-time identity, the file is not moved (fail closed).'
    $pc=Start-Fakeware 'fakeware-c.exe'; $ec=Join-Path $bin 'fakeware-c.exe'; $ic=New-Incident $pc $ec
    $ic.ExeSha256=('0'*64)   # stands for: the file at that path is no longer the one that ran
    $r=Invoke-YumRansomIncidentAction -Incident $ic -Action End
    Assert-That ($pc.WaitForExit(5000) -and [IO.File]::Exists($ec) -and $r.Message -match 'changed or replaced') ('A replaced program file is left alone: '+$r.Message)
    'End + quarantine: OK'
    # 6. Wiring.
    $mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1')); Assert-That ($mw -match 'try\{Stop-YumRansomGuard\}catch\{\}') 'Closing YUMRAM stops the guard (which resumes paused programs).'
    $ps=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\RansomGuard.ps1')); Assert-That ($ps -match 'ResumeLeased' -and $ps -match 'EndProcess' -and $ps -notmatch 'Stop-Process -Id') 'Resume and End are identity-checked.'
    $l=[IO.File]::ReadAllText((Join-Path $repoRoot 'Launcher\YumramLauncher.cs')); Assert-That ($l.Contains('"ransom-paused.txt"')) 'The uninstaller removes the lease file.'
    Write-Host 'RansomGuardFailSafeTest passed (degraded folders, lost-rename alarm, no busiest-writer pause, leases, watchdog, crash settle, recycled IDs, identity-bound End + quarantine).'
}finally{
    if($g){ try{ $g.Dispose() }catch{} }
    foreach($k in $kids){ try{ if(-not $k.HasExited){ [void][YumScan.RansomGuard]::Resume($k.Id); $k.Kill() } }catch{} }
    foreach($k in $kids){ try{ [void]$k.WaitForExit(3000) }catch{} }   # the fakeware copies in bin\ stay locked until they exit
    $script:YumRansomGuard=$null
    # The quarantined fakeware keeps its locked permissions (read + delete only). Remove-Item -Force first resets file
    # attributes, which those permissions refuse, so the folder was left behind; Directory.Delete needs only delete.
    if($root){ Start-Sleep -Milliseconds 300; Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue; if(Test-Path -LiteralPath $root){ try{ [IO.Directory]::Delete($root,$true) }catch{} } }
}
