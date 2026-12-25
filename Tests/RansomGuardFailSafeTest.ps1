#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.4 (GitHub #18): the ransomware guard fails safe. Lost changes (watcher error / overflow) show as "degraded" and are
# recovered; a decoy renamed while changes were lost is still an alarm; a busy writer that holds none of the files is never
# paused; 5.28.8: a paused program stays paused until someone decides (no timer, not on close or crash) and is asked about
# again at the next start; a wrong start time (recycled process ID) is never resumed or ended. Temp folders only.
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
    Assert-That ([YumScan.RansomGuard]::LeaseFile -eq (Join-Path $cfg 'ransom-paused.txt') -and -not [IO.File]::Exists((Join-Path $repoRoot 'Core\RansomWatchdog.ps1'))) 'The pause file is set up; there is no watchdog that resumes paused programs.'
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
    # 3. 5.28.8 (QA/CEO): a paused program stays paused until someone decides - no timer, not when the guard stops
    #    (YUMRAM closing), not when YUMRAM crashes; the next start asks again. Identity is checked throughout.
    $g=New-Object YumScan.RansomGuard
    Assert-That ($g.Start([string[]]@($watched),$mx)) 'The guard starts for the pause tests.'
    $k1=Start-Sleeper; $kids.Add($k1); Start-Sleep -Milliseconds 800
    $s1=[YumScan.RansomGuard]::StartTimeOf($k1.Id)
    Assert-That (-not $g.SuspendLeased($k1.Id,$s1+1) -and -not (Test-Suspended $k1.Id)) 'A wrong start time (a recycled process ID) is never paused.'
    Assert-That ($g.SuspendLeased($k1.Id,$s1) -and (Test-Suspended $k1.Id)) 'The right process is paused.'
    $i1=New-Object YumScan.RansomIncident; $i1.Pid=$k1.Id; $i1.StartTime=$s1; $i1.ExePath='C:\fake\locker.exe'; $i1.Reason='renamed 14 of your files to ".crypted" within seconds'; $i1.File=(Join-Path $watched 'a.jpg'); $i1.How='had the file open'; $i1.ExeSha256=('A'*64); $i1.ExeFileId='0000ABCD-0000000000001234'
    [YumScan.RansomGuard]::RememberLease($i1)
    $line=[IO.File]::ReadAllText([YumScan.RansomGuard]::LeaseFile)
    Assert-That ($line -match ('^{0}\|{1}\|0\|A{{64}}\|0000ABCD-0000000000001234\|had the file open\|renamed 14' -f $k1.Id,$s1) -and $line.Contains('C:\fake\locker.exe')) ('The pause and what the question needs are kept in the file: '+$line)
    Start-Sleep -Seconds 4   # (lease timers used to resume here)
    Assert-That ((Test-Suspended $k1.Id) -and [YumScan.RansomGuard]::HasLease($k1.Id,$s1)) 'No timer lets it carry on.'
    $g.Dispose(); $g=$null
    Assert-That ((Test-Suspended $k1.Id) -and [IO.File]::Exists([YumScan.RansomGuard]::LeaseFile)) 'Stopping the guard (closing YUMRAM) keeps it paused and remembered.'
    Assert-That (-not [YumScan.RansomGuard]::EndProcess($k1.Id,$s1+1) -and -not $k1.HasExited) 'End with a wrong start time ends nothing.'
    Assert-That (-not [YumScan.RansomGuard]::ResumeLeased($k1.Id,$s1+1) -and (Test-Suspended $k1.Id)) '"Carry on" with a wrong start time resumes nothing.'

    # 4. The next start (or the guard switched off): every program still paused is asked about again - only the same
    #    instance still running; stale records are dropped and never resume anything.
    $k4=Start-Sleeper; $kids.Add($k4); Start-Sleep -Milliseconds 800
    Add-Type -Name YumSusp -Namespace T -MemberDefinition '[DllImport("ntdll.dll")] public static extern int NtSuspendProcess(IntPtr h); [DllImport("kernel32.dll")] public static extern IntPtr OpenProcess(int a, bool i, int p); [DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr h);'
    function Suspend-Raw([int]$Id){ $hp=[T.YumSusp]::OpenProcess(0x0800,$false,$Id); [void][T.YumSusp]::NtSuspendProcess($hp); [void][T.YumSusp]::CloseHandle($hp) }
    Suspend-Raw $k4.Id; $s4=[YumScan.RansomGuard]::StartTimeOf($k4.Id)
    [IO.File]::AppendAllText([YumScan.RansomGuard]::LeaseFile,('{0}|{1}|0' -f $k4.Id,($s4+12345))+"`r`n")   # an old record whose ID now belongs to another program
    [IO.File]::AppendAllText([YumScan.RansomGuard]::LeaseFile,('{0}|{1}|0' -f 999999,12345)+"`r`n")         # a program that is gone
    $pend=@([YumScan.RansomGuard]::PendingIncidents())
    Assert-That ($pend.Count -eq 1 -and $pend[0].Pid -eq $k1.Id -and $pend[0].Paused -and $pend[0].Restored -and $pend[0].Name -eq 'locker.exe' -and $pend[0].ExeSha256 -eq ('A'*64) -and $pend[0].ExeFileId -eq '0000ABCD-0000000000001234' -and $pend[0].Reason -match 'renamed 14') ('Still paused from before: asked again, with the alarm-time details ({0}).' -f $pend.Count)
    Assert-That ((Test-Suspended $k1.Id) -and (Test-Suspended $k4.Id)) 'Reading them resumes nothing.'
    $left=[IO.File]::ReadAllText([YumScan.RansomGuard]::LeaseFile)
    Assert-That ($left -match ('^{0}\|{1}\|' -f $k1.Id,$s1) -and $left -notmatch '999999' -and $left -notmatch ('(?m)^{0}\|' -f $k4.Id)) 'Stale records are dropped; the real pause stays.'
    # QA NO-GO (5.28.8): a pause kept by 5.28.7 ("pid|start|0" - no file name, no reason) must be asked about, not crash.
    $k5=Start-Sleeper; $kids.Add($k5); Start-Sleep -Milliseconds 800; Suspend-Raw $k5.Id; $s5=[YumScan.RansomGuard]::StartTimeOf($k5.Id)
    [IO.File]::AppendAllText([YumScan.RansomGuard]::LeaseFile,('{0}|{1}|0' -f $k5.Id,$s5)+"`r`n")
    $old=@([YumScan.RansomGuard]::PendingIncidents() | Where-Object { $_.Pid -eq $k5.Id })
    Assert-That ($old.Count -eq 1 -and $old[0].Restored -and $old[0].Name -eq 'powershell.exe' -and [string]$old[0].File -eq '') ('A 5.28.7 pause is found again ({0}).' -f $old.Count)
    $t5=Get-YumRansomIncidentText -Incident $old[0]
    Assert-That ($t5 -match 'This program is still paused: powershell\.exe' -and $t5 -match 'It stays paused until you choose\.' -and $t5 -notmatch 'Something' -and $t5 -notmatch 'It \.' -and $t5 -notmatch '``n' -and $t5 -notmatch ' in \.') ('A pause with no file name or reason gets a clean question: '+$t5)
    $script:answer='Keep'; $script:askedNames=@()
    Assert-That ((Confirm-YumExitWithPausedPrograms -Ask { param($i) $script:askedNames+=$i.Name; 'Keep' }) -and $script:askedNames -contains 'powershell.exe') 'The exit question handles it too.'
    $r5=Invoke-YumRansomIncidentAction -Incident $old[0] -Action Resume
    Assert-That ($r5.Success -and -not (Test-Suspended $k5.Id) -and -not [YumScan.RansomGuard]::HasLease($k5.Id,$s5)) 'Answering it resumes it and forgets the record.'
    $t1=Get-YumRansomIncidentText -Incident $pend[0]
    Assert-That ($t1 -match 'This program is still paused: locker\.exe' -and $t1.Contains("`n`nSomething renamed 14") -and $t1 -match 'stays paused until you choose' -and $t1 -notmatch 'by itself') 'The question says it stays paused until you choose.'
    # CEO (5.28.8): exiting YUMRAM with a program still paused asks first: End / carry on / keep it paused and close / don't close.
    $asked=@(); $ask={ param($i) $script:askedNames+=$i.Name; $script:answer }
    $script:askedNames=@(); $script:answer='Cancel'
    Assert-That (-not (Confirm-YumExitWithPausedPrograms -Ask $ask) -and $script:askedNames.Count -eq 1 -and $script:askedNames[0] -eq 'locker.exe' -and (Test-Suspended $k1.Id)) '"Don''t close" stops the exit; nothing changes.'
    $script:answer='Keep'
    Assert-That ((Confirm-YumExitWithPausedPrograms -Ask $ask) -and (Test-Suspended $k1.Id) -and [IO.File]::Exists([YumScan.RansomGuard]::LeaseFile)) '"Keep it paused and close" closes; it stays paused and remembered.'
    $still=@(Get-YumRansomPausedNow); Assert-That ($still.Count -eq 1 -and $still[0].Pid -eq $k1.Id) 'The program kept paused is still listed as waiting for an answer.'
    # The real question window: it names the program, and its buttons give the answer (a timer presses "Keep it paused and close").
    Initialize-YumTheme
    $seen=@{Head='';Buttons=''}
    $tm=New-Object System.Windows.Threading.DispatcherTimer; $tm.Interval=[TimeSpan]::FromMilliseconds(300); $tm.Tag=$seen
    $tm.Add_Tick({param($s,$e) foreach($win in @([System.Windows.Application]::Current.Windows)){ if($win.Title -eq 'YUMRAM ransomware guard'){ $s.Stop(); $s.Tag.Head=[string][System.Windows.Automation.AutomationProperties]::GetName($win.FindName('Body')); $s.Tag.Buttons=(@('End','Resume','Keep','Cancel' | ForEach-Object { [string]$win.FindName($_).Content }) -join '|'); $win.FindName('Keep').RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) } } })
    $tm.Start()
    $choice=Show-YumRansomExitChoice -Incident $still[0]; $tm.Stop()
    Assert-That ($choice -eq 'Keep' -and $seen.Head -eq 'A suspicious program is still paused: locker.exe' -and $seen.Buttons -eq "End it|Let it carry on|Keep it paused and close|Don't close") ('The exit question shows the program and its four answers ({0} / {1} / {2}).' -f $choice,$seen.Head,$seen.Buttons)
    $script:answer='Resume'
    Assert-That ((Confirm-YumExitWithPausedPrograms -Ask $ask) -and -not (Test-Suspended $k1.Id) -and -not [IO.File]::Exists([YumScan.RansomGuard]::LeaseFile)) 'Only "let it carry on" resumes it, and the record is gone.'
    $script:askedNames=@(); Assert-That ((Confirm-YumExitWithPausedPrograms -Ask $ask) -and $script:askedNames.Count -eq 0) 'With nothing paused, exiting asks nothing.'
    Assert-That (@(Get-YumRansomPausedNow).Count -eq 0) 'Nothing is listed as paused any more.'
    $tray=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Tray.ps1')); $mwx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1')); $rgx=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\RansomGuard.ps1'))
    Assert-That ($tray.Contains('$go=((Confirm-YumExitWithPausedPrograms) -and (Confirm-YumExitWhileWiping) -and (Confirm-YumExitWithoutExe)) }catch{}; if($go){ Exit-YumApp -Reason ''tray menu'' }') -and $mwx.Contains("elseif(-not [bool]`$script:Yum['ExitRequested'] -and -not ((Confirm-YumExitWithPausedPrograms) -and (Confirm-YumExitWhileWiping) -and (Confirm-YumExitWithoutExe))){ `$e.Cancel=`$true }")) 'The tray''s Exit and a real window close both ask first.'
    Assert-That ($rgx.Contains('A suspicious program is still paused: {0}') -and $rgx.Contains('Content="End it"') -and $rgx.Contains('Content="Let it carry on"') -and $rgx.Contains('Content="Keep it paused and close"') -and $rgx.Contains('Content="Don''t close"')) 'The exit question offers End, carry on, keep paused and close, and don''t close.'
    [void][YumScan.RansomGuard]::Resume($k4.Id)
    # The guard switched off with an alarm not yet asked: it is kept and asked (the program stays paused).
    $script:Yum['RansomPending']=$null
    $g=New-Object YumScan.RansomGuard; [void]$g.Start([string[]]@($watched),$mx); $script:YumRansomGuard=$g
    $iq=New-Object YumScan.RansomIncident; $iq.Pid=$k1.Id; $iq.StartTime=$s1; $g.Incidents.Enqueue($iq)
    Stop-YumRansomGuard; $g=$null
    Assert-That ($null -ne $script:Yum['RansomPending'] -and $script:Yum['RansomPending'].Count -eq 1) 'An alarm not asked yet is kept when the guard stops.'
    Add-YumRansomPending $iq; Assert-That ($script:Yum['RansomPending'].Count -eq 1) 'The same paused program is asked about once.'
    Assert-That ((Get-YumRansomPausedFile) -eq [YumScan.RansomGuard]::LeaseFile) 'YUMRAM and the guard use the same pause file.'
    $script:Yum['RansomPending']=$null    # 5b. End quarantines only the exact program file seen at the alarm (hash + file ID read then, #15's verified move).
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
    $mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1')); Assert-That ($mw -match 'try\{Stop-YumRansomGuard\}catch\{\}') 'Closing YUMRAM stops the guard (paused programs stay paused and are asked about at the next start).'
    $ps=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\RansomGuard.ps1')); Assert-That ($ps -match 'ResumeLeased' -and $ps -match 'EndProcess' -and $ps -notmatch 'Stop-Process -Id') 'Resume and End are identity-checked.'
    $w=[regex]::Match($ps,'(?s)function Invoke-YumRansomGuardWatch \{.*?\n\}').Value
    Assert-That ($w.IndexOf('PendingIncidents()') -gt 0 -and $w.IndexOf('PendingIncidents()') -lt $w.IndexOf('if(-not (Test-YumRansomGuardOn))') -and $w.IndexOf('Show-YumRansomIncident -Incident $inc') -lt $w.IndexOf('if(-not (Test-YumRansomGuardOn))')) 'Programs still paused are asked about first, even with the guard switched off.'
    $cs=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\RansomGuard.cs'))
    Assert-That ($cs -notmatch 'ExpireLeases|ResumeAllLeases|SettleLeaseFile|LeaseSeconds|WatchdogScript') 'Nothing in the guard resumes a paused program by itself.'
    $sh=[regex]::Match($ps,'(?s)function Show-YumRansomIncident \{.*?\n\}').Value
    Assert-That ($sh.Contains('$q=$null; try{ $q=Get-YumRansomQuestion -Incident $Incident }catch{') -and $sh.Contains('if(-not $q){ $q=Get-YumRansomQuestion -Incident ([pscustomobject]@{Pid=[int]$Incident.Pid;') -and $sh.IndexOf('if(-not $q)') -lt $sh.IndexOf('New-YumRansomWindow')) 'QA: if the full text cannot be made, the question is still asked with a plain text.'
    $l=[IO.File]::ReadAllText((Join-Path $repoRoot 'Launcher\YumramLauncher.cs')); Assert-That ($l.Contains('"ransom-paused.txt"')) 'The uninstaller removes the lease file.'
    Write-Host 'RansomGuardFailSafeTest passed (degraded folders, lost-rename alarm, no busiest-writer pause, pauses kept until you decide, asked again after a restart, recycled IDs, identity-bound End + quarantine).'
}finally{
    if($g){ try{ $g.Dispose() }catch{} }
    foreach($k in $kids){ try{ if(-not $k.HasExited){ [void][YumScan.RansomGuard]::Resume($k.Id); $k.Kill() } }catch{} }
    foreach($k in $kids){ try{ [void]$k.WaitForExit(3000) }catch{} }   # the fakeware copies in bin\ stay locked until they exit
    $script:YumRansomGuard=$null
    # The quarantined fakeware keeps its locked permissions (read + delete only). Remove-Item -Force first resets file
    # attributes, which those permissions refuse, so the folder was left behind; Directory.Delete needs only delete.
    if($root){ Start-Sleep -Milliseconds 300; Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue; if(Test-Path -LiteralPath $root){ try{ [IO.Directory]::Delete($root,$true) }catch{} } }
}
