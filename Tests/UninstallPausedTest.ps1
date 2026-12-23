#requires -Version 5.1
# 5.29.3 (Q-087): uninstalling YUMRAM never leaves a program frozen that the ransomware guard has paused. The uninstaller's own
# class (PausedPrograms in Launcher\YumramLauncher.cs) is compiled by itself - no YUMRAM.exe is built or started here - and the
# programs are PowerShells of this test that only wait, paused and written down by the guard's own code.
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
$root=[string](Join-Path ([IO.Path]::GetTempPath()) ('yumram-uninstall-paused-'+[guid]::NewGuid().ToString('N').Substring(0,8)))
[void][IO.Directory]::CreateDirectory($root)
$note=Join-Path $root 'ransom-paused.txt'
$kids=New-Object System.Collections.Generic.List[object]
function Start-Waiter{ $p=Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList '-NoProfile','-Command','Start-Sleep -Seconds 120' -WindowStyle Hidden -PassThru; $kids.Add($p); Start-Sleep -Milliseconds 900; return $p }
function Test-Frozen([int]$Id){ $t=@((Get-Process -Id $Id).Threads); return ($t.Count -gt 0 -and @($t | Where-Object { -not ($_.ThreadState -eq 'Wait' -and $_.WaitReason -eq 'Suspended') }).Count -eq 0) }
$had=@{Dir=$script:Yum.ConfigDirectory}
try{
    # The class, exactly as it stands in the launcher.
    $src=[IO.File]::ReadAllText((Join-Path $repoRoot 'Launcher\YumramLauncher.cs'))
    $at=$src.IndexOf('internal static class PausedPrograms'); Assert-That ($at -gt 0) 'The launcher has the class.'
    $asm=@(Add-Type -PassThru -TypeDefinition ("using System;`nusing System.Collections.Generic;`nusing System.Diagnostics;`nusing System.IO;`n"+$src.Substring($at)))
    $c=@($asm | Where-Object { $_.Name -eq 'PausedPrograms' })[0]; $any=[Reflection.BindingFlags]'NonPublic,Public,Static'
    $read={ $l=$c.GetMethod('Read',$any).Invoke($null,[object[]]@([string]$root)); ,@($l | ForEach-Object { $_ }) }
    $itemType=@($asm | Where-Object { $_.Name -eq 'Item' })[0]
    $field={ param($o,$n) $itemType.GetField($n,[Reflection.BindingFlags]'NonPublic,Public,Instance').GetValue($o.PSObject.BaseObject) }
    $script:asked=New-Object System.Collections.Generic.List[string]; $script:answers=@{}
    $settle={
        $script:asked.Clear()
        $ask=[scriptblock]{ param($i) $id=[int](& $field $i 'Pid'); $script:asked.Add([string]$c.GetMethod('Question',$any).Invoke($null,[object[]]@($i.PSObject.BaseObject))); [char]$script:answers[$id] }
        $fn=$ask -as ([Func``2].MakeGenericType($itemType,[char]))
        $a=[object[]]@([string]$root,$fn,$null); $ok=[bool]$c.GetMethod('Settle',$any).Invoke($null,$a); return [pscustomobject]@{Ok=$ok;Problem=[string]$a[2]}
    }

    # 1. Nothing paused: no question, the uninstall goes on.
    Assert-That ((& $read).Count -eq 0) 'No note: nothing paused.'
    $r=& $settle; Assert-That ($r.Ok -and $script:asked.Count -eq 0) 'No note: no question.'

    # 2. The guard pauses three programs and writes them down.
    $script:Yum.ConfigDirectory=$root; Initialize-YumRansomGuardType
    Assert-That ([YumScan.RansomGuard]::LeaseFile -eq $note) 'The guard writes the note the uninstaller reads.'
    $g=New-Object YumScan.RansomGuard
    $endFile=Join-Path $root 'its own file.exe'; [IO.File]::WriteAllText($endFile,'stands for the program to end')
    $end=Start-Waiter; $go=Start-Waiter; $keep=Start-Waiter; $free=Start-Waiter
    foreach($k in $end,$go,$keep){
        $s=[YumScan.RansomGuard]::StartTimeOf($k.Id); Assert-That ($g.SuspendLeased($k.Id,$s)) 'Paused by the guard.'
        $inc=New-Object YumScan.RansomIncident; $inc.Pid=$k.Id; $inc.StartTime=$s; $inc.ExePath=('C:\Made up\program {0}.exe' -f $k.Id); if($k.Id -eq $end.Id){ $inc.ExePath=$endFile }; $inc.Reason='changed a decoy'; $inc.How='had the file open'; $inc.File='C:\x\y.docx'
        [YumScan.RansomGuard]::RememberLease($inc)
    }
    # ... and there are two old lines: a program that is gone, and a number that belongs to another program now.
    [IO.File]::AppendAllText($note,("999999|12345|0`r`n{0}|{1}|0|||||C:\x\y.docx|C:\Made up\old.exe`r`nnonsense`r`n" -f $free.Id,([YumScan.RansomGuard]::StartTimeOf($free.Id)+77)))
    $now=& $read
    Assert-That ($now.Count -eq 3) ('Exactly the three paused programs are found, got {0}.' -f $now.Count)
    Assert-That (@($now | Where-Object { (& $field $_ 'Pid') -eq $free.Id }).Count -eq 0) 'A number that belongs to another program now is left alone.'
    foreach($k in $end,$go,$keep){ Assert-That (Test-Frozen $k.Id) 'Looking wakes nothing up.' }

    # 3. End one, let one carry on, keep YUMRAM for the third: the uninstall stops, and YUMRAM can still ask about it.
    $script:answers=@{$end.Id='E';$go.Id='R';$keep.Id='C'}
    $r=& $settle
    Assert-That (-not $r.Ok) 'Keeping YUMRAM stops the uninstall.'
    Assert-That ($r.Problem -eq '') 'That is a choice, not a problem.'
    Assert-That (Test-Frozen $keep.Id) 'The third stays paused.'
    Assert-That ([IO.File]::ReadAllText($note) -match ('(?m)^{0}\|' -f $keep.Id)) 'The third stays in the note, so YUMRAM asks about it again.'
    $q=$script:asked[0]
    Assert-That ($q.Contains($endFile) -and $q -match "isn't saved in it is lost" -and $q -match 'let it carry on' -and $q -match 'Cancel: keep YUMRAM') ('The question names the program and every answer: {0}' -f $q)

    # 4. The rest answered: every program is awake or ended, and the note is empty of them.
    $script:answers=@{$end.Id='E';$go.Id='R';$keep.Id='R'}
    $r=& $settle
    Assert-That ($r.Ok) ('Now the uninstall goes on. {0}' -f $r.Problem)
    Assert-That ($end.WaitForExit(5000)) 'The one to end has ended.'
    Assert-That ([IO.File]::Exists($endFile) -and [IO.File]::ReadAllText($endFile) -eq 'stands for the program to end') 'Its file stays on this PC, as the question says.'
    foreach($k in $go,$keep){ Assert-That (-not $k.HasExited -and -not (Test-Frozen $k.Id)) 'The others carry on.' }
    Assert-That (-not $free.HasExited -and -not (Test-Frozen $free.Id)) 'A program that was never paused is not touched.'
    Assert-That ((& $read).Count -eq 0) 'Nothing is paused any more.'
    $r=& $settle; Assert-That ($r.Ok -and $script:asked.Count -eq 0) 'Nothing is asked twice.'

    # 5. A program that closes while the question is open doesn't stop the uninstall.
    $s=[YumScan.RansomGuard]::StartTimeOf($go.Id); [IO.File]::WriteAllText($note,('{0}|{1}|0|||||C:\x\y.docx|C:\Made up\gone.exe' -f $go.Id,$s)+"`r`n")
    $ask2=[scriptblock]{ param($i) $go.Kill(); [void]$go.WaitForExit(5000); [char]'R' } -as ([Func``2].MakeGenericType($itemType,[char]))
    $a=[object[]]@([string]$root,$ask2,$null); Assert-That ([bool]$c.GetMethod('Settle',$any).Invoke($null,$a)) 'It closed by itself: go on.'

    # 5b. The note is there but can't be read (another program holds it): that is not "nothing paused".
    $cant={ [bool]$c.GetMethod('CantRead',$any).Invoke($null,[object[]]@([string]$root)) }
    Assert-That (-not (& $cant)) 'A readable note, or none, is fine.'
    [IO.File]::WriteAllText($note,('{0}|{1}|0|||||C:\x\y.docx|C:\Made up\held.exe' -f $keep.Id,[YumScan.RansomGuard]::StartTimeOf($keep.Id))+"`r`n")
    $hold=[IO.File]::Open($note,'Open','ReadWrite','None')
    try{
        Assert-That (& $cant) 'Held by another program: can''t be read.'
        $r=& $settle; Assert-That (-not $r.Ok -and $script:asked.Count -eq 0 -and $r.Problem -match "can't be read" -and $r.Problem -match 'Restart the PC') ('The uninstall stops and says so: {0}' -f $r.Problem)
    }finally{ $hold.Dispose() }
    [IO.File]::SetLastWriteTimeUtc($note,[datetime]::UtcNow.AddDays(-900)); $hold=[IO.File]::Open($note,'Open','ReadWrite','None')
    try{ Assert-That (-not (& $cant)) 'Written before Windows started: nothing in it can still be paused, so the uninstall is not blocked for good.' }finally{ $hold.Dispose() }

    # 6. The uninstaller asks before it removes anything, and a quiet one never closes YUMRAM or removes anything then.
    $u=$src.Substring($src.IndexOf('static int Uninstall(string root, bool silent)')); $u=$u.Substring(0,$u.IndexOf('internal static readonly string[] MenuKeys'))
    $blind=$u.IndexOf('silent && PausedPrograms.CantRead(rootFull)'); Assert-That ($blind -gt 0 -and $blind -lt $u.IndexOf('CloseRunningYumram(rootFull, true)')) 'Quiet: an unreadable note stops it too, before YUMRAM is closed.'
    $quiet=$u.IndexOf('silent && PausedPrograms.Read(rootFull).Count > 0'); $close=$u.IndexOf('CloseRunningYumram(rootFull, true)'); $ask=$u.IndexOf('PausedPrograms.Settle(rootFull'); $first=$u.IndexOf('RestoreDelayedApps(rootFull)'); $del=$u.IndexOf('File.Delete(')
    Assert-That ($quiet -gt 0 -and $quiet -lt $close) 'Quiet: checked before YUMRAM is closed.'
    Assert-That ($close -lt $ask -and $ask -lt $first -and $ask -lt $del) 'Asked after YUMRAM is closed and before anything is removed.'
    Assert-That ($u.Contains('silent ? (Func<PausedPrograms.Item, char>)(i => ''C'')')) 'Quiet: never ends or wakes a program by itself.'
    Assert-That ($u.Contains('MessageBoxDefaultButton.Button3')) 'Enter alone keeps YUMRAM.'
}finally{
    try{ if($g){ $g.Dispose() } }catch{}
    foreach($k in $kids){ try{ if(-not $k.HasExited){ $k.Kill() } }catch{} }
    $script:Yum.ConfigDirectory=$had.Dir
    try{ [IO.Directory]::Delete($root,$true) }catch{}
}
'UninstallPausedTest passed.'
