#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3: setup finds the YUMRAM that is there and shows its privacy choices (Q-084), an open YUMRAM is asked to close first
# (Q-085), and an update that stopped half-way is put right at the next start (Q-088). The launcher and the setup are
# compiled as libraries and called; no built program is started (Tests\Ci\SetupUpgrade5293.ps1 does that on GitHub).
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$t=Join-Path ([IO.Path]::GetFullPath($env:TEMP)) ('yum-setupupgrade-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $t -Force | Out-Null
$nps=[Reflection.BindingFlags]'NonPublic,Public,Static'; $npi=[Reflection.BindingFlags]'NonPublic,Public,Instance'
$put={ param([string]$File,[string]$Text) $d=Split-Path -Parent $File; if(-not (Test-Path -LiteralPath $d)){ New-Item -ItemType Directory -Path $d -Force | Out-Null }; [IO.File]::WriteAllText($File,$Text) }
$get={ param([string]$File) if([IO.File]::Exists($File)){ ([IO.File]::ReadAllText($File)).Trim() }else{ '(missing)' } }
$standIn=$null
try{
    $csc=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'; if(-not (Test-Path -LiteralPath $csc)){ $csc=Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
    & $put "$t\payload\VERSION" "9.9.9`r`n"; & $put "$t\payload\YUMRAM.exe" 'stand-in 9'; & $put "$t\payload\App\YUMRAM.ps1" '# nine'
    Add-Type -AssemblyName System.IO.Compression.FileSystem; Add-Type -AssemblyName System.Windows.Forms,System.Drawing
    [IO.Compression.ZipFile]::CreateFromDirectory("$t\payload","$t\payload.zip")
    $o=& $csc /nologo /target:library "/out:$t\launcher.dll" /reference:System.Windows.Forms.dll /reference:System.Management.dll /reference:System.IO.Compression.dll "$repo\Launcher\YumramLauncher.cs" "$repo\Launcher\SafeZip.cs"
    Assert-That ($LASTEXITCODE -eq 0) ('The launcher compiles: {0}' -f ($o -join ' '))
    $o=& $csc /nologo /target:library "/out:$t\setup.dll" "/resource:$t\payload.zip,YUMRAM.zip" /reference:System.Windows.Forms.dll /reference:System.Drawing.dll /reference:System.IO.Compression.dll /reference:System.IO.Compression.FileSystem.dll /reference:Microsoft.CSharp.dll /reference:System.Core.dll "$repo\Launcher\YumramSetup.cs" "$repo\Launcher\SafeZip.cs"
    Assert-That ($LASTEXITCODE -eq 0) ('The setup compiles: {0}' -f ($o -join ' '))
    $L=[Reflection.Assembly]::Load([IO.File]::ReadAllBytes("$t\launcher.dll")).GetType('YumramLauncher'); $S=[Reflection.Assembly]::Load([IO.File]::ReadAllBytes("$t\setup.dll")).GetType('YumramSetup')
    $lc={ param([string]$Name,[object[]]$With) $L.GetMethod($Name,$nps).Invoke($null,$With) }; $su={ param([string]$Name,[object[]]$With) $S.GetMethod($Name,$nps).Invoke($null,$With) }

    # 1. Q-084: the folder YUMRAM is in.
    & $put "$t\own place\App\YUMRAM.ps1" '# old'
    Assert-That ([string](& $su 'UsableInstall' @([string]"$t\own place\")) -eq "$t\own place") 'The registered folder is used, also without YUMRAM.exe in it.'
    foreach($no in '',"$t\nothing here",'::bad<>'){ Assert-That ($null -eq (& $su 'UsableInstall' @([string]$no))) ('No YUMRAM there: "{0}"' -f $no) }
    Assert-That ([string](& $su 'PickedFolder' @([string]"$t\own place")) -eq "$t\own place" -and [string](& $su 'PickedFolder' @([string]"$t\payload.d")) -eq "$t\payload.d\YUMRAM") 'Browse: a YUMRAM folder is used itself, another one gets a YUMRAM folder.'
    # 5.29.3: a folder typed in that holds other things: YUMRAM gets its own folder there. Not one that is empty, new, or YUMRAM's.
    & $put "$t\shared\Tools\mine.txt" 'mine'; & $put "$t\damaged\YUMRAM.log" 'x'; New-Item -ItemType Directory -Path "$t\empty" -Force | Out-Null
    Assert-That ([string](& $su 'TargetFolder' @([string]"$t\shared")) -eq "$t\shared\YUMRAM" -and [string](& $su 'TargetFolder' @([string]"$t\shared\")) -eq "$t\shared\YUMRAM") 'Other things there: its own folder.'
    Assert-That ([string](& $su 'TargetFolder' @([string]([IO.Path]::GetPathRoot($t)))) -eq (Join-Path ([IO.Path]::GetPathRoot($t)) 'YUMRAM')) 'Never right on a drive.'
    foreach($same in "$t\own place","$t\damaged","$t\empty","$t\not there yet"){ Assert-That ([string](& $su 'TargetFolder' @([string]$same)) -eq $same) ('Used itself: {0}' -f $same) }
    Assert-That ([IO.File]::ReadAllText("$repo\Launcher\YumramSetup.cs") -match '(?s)dir = TargetFolder\(dir\);.*real = TargetFolder\(path\.Text\);.*!SameFolder\(have, real\).*path\.Text = real;') 'The quiet setup and the window both use it.'
    Assert-That ([bool](& $su 'SameFolder' @([string]"$t\own place\",[string]"$t\OWN PLACE")) -and -not [bool](& $su 'SameFolder' @([string]"$t\a",[string]"$t\b"))) 'The same folder, written differently, is the same.'
    & $put "$t\own place\config.json" '{ "UpdateCheckEnabled": false, "EnableOnlineResearch": true, "OnlineLookupsOptIn5288": true }'
    & $put "$t\before 5288\config.json" '{ "UpdateCheckEnabled": true, "EnableOnlineResearch": true }'
    Assert-That (-not [bool](& $su 'UpdatesTick' @([string]"$t\own place")) -and [bool](& $su 'ResearchTick' @([string]"$t\own place"))) 'The two ticks show what is saved in that folder.'
    Assert-That ([bool](& $su 'UpdatesTick' @([string]"$t\new")) -and -not [bool](& $su 'ResearchTick' @([string]"$t\new")) -and -not [bool](& $su 'ResearchTick' @([string]"$t\before 5288"))) 'A new folder shows the normal ones; the old default does not count as a choice.'

    # The window itself, never shown: choosing another folder shows that folder's choices, unless the person has clicked one.
    $form=[Activator]::CreateInstance($S.GetNestedType('SetupForm',$nps),$npi,$null,[object[]]@([string]"$t\new"),$null)
    try{
        $f={ param([string]$Name) $form.GetType().GetField($Name,$npi).GetValue($form) }
        $path=& $f 'path'; $upd=& $f 'updates'; $res=& $f 'research'
        Assert-That ($upd.Checked -and -not $res.Checked) 'New folder: the normal choices.'
        $path.Text="$t\own place"; Assert-That (-not $upd.Checked -and $res.Checked) 'The folder with a YUMRAM: its choices.'
        Assert-That (@($form.Controls | Where-Object { $_.Text -eq 'Install to (YUMRAM is already here and will be updated)' }).Count -eq 1) 'The window says that YUMRAM is there.'
        # The line under the folder field says where YUMRAM really goes, and nothing covers it.
        $where=& $f 'where'; $leave={ [void]$path.GetType().GetMethod('OnLeave',$npi).Invoke($path,[object[]]@([EventArgs]::Empty)) }
        $path.Text="$t\shared"; & $leave; Assert-That ($where.Text -eq "This folder has other things in it, so YUMRAM gets its own folder: $t\shared\YUMRAM") ('Shared folder: {0}' -f $where.Text)
        $path.Text="$t\own place"; & $leave; Assert-That ($where.Text -eq "YUMRAM will be installed in $t\own place" -and @($form.Controls | Where-Object { $_ -ne $where -and $_.Bounds.IntersectsWith($where.Bounds) }).Count -eq 0) ('Own folder: {0}' -f $where.Text)
        $path.Text="$t\new"; $upd.GetType().GetMethod('OnClick',$npi).Invoke($upd,[object[]]@([EventArgs]::Empty))
        Assert-That (-not $upd.Checked) 'Unticked by the person.'
        $path.Text="$t\before 5288"; Assert-That (-not $upd.Checked -and -not $res.Checked) 'A choice made in the window stays when the folder changes.'
        $st=& $f 'status'; $was=$form.ClientSize.Height; $still=[string]$S.GetField('StillOpen',$nps).GetValue($null); [void]$form.GetType().GetMethod('Problem',$npi).Invoke($form,[object[]]@($still))
        $need=[Windows.Forms.TextRenderer]::MeasureText($st.Text,$st.Font,(New-Object Drawing.Size ($st.Width-8),0),[Windows.Forms.TextFormatFlags]::WordBreak).Height
        Assert-That ($st.Text -eq ('Could not install: '+$still) -and $need -gt 52 -and $st.Height -ge $need -and $st.Bottom -le $form.ClientSize.Height -and $form.ClientSize.Height -gt $was) ('The whole message fits: needs {0}, has {1}' -f $need,$st.Height)
        [void]$form.GetType().GetMethod('Problem',$npi).Invoke($form,[object[]]@('The disk is full.')); Assert-That ($st.Text -eq 'Could not install: The disk is full.') 'Every other problem says that it could not install.'
        Assert-That ($still -match '^YUMRAM didn''t close, so nothing was changed\. Your old version is still open\. Please move the mouse away from YUMRAM''s window, wait a few seconds, and try again\.' -and $still -match 'choose "Exit YUMRAM", and try again\.$') 'The words QA wrote.'
    }finally{ $form.Dispose() }

    # 2. Q-131: the note at the pointer can't take the keyboard, isn't in Alt+Tab, and the pointer is always on it. Never shown here.
    $note=[Activator]::CreateInstance($L.GetNestedType('ClosingNote',$nps),$npi,$null,$null,$null)
    try{
        $style=[int]$note.GetType().GetProperty('CreateParams',$npi).GetValue($note,$null).ExStyle
        Assert-That (($style -band 0x08000088) -eq 0x08000088 -and [bool]$note.GetType().GetProperty('ShowWithoutActivation',$npi).GetValue($note,$null) -and -not $note.ShowInTaskbar) ('The note never becomes the active window: {0:x}' -f $style)
        Assert-That ($note.Bounds.Contains([Windows.Forms.Cursor]::Position) -and $note.Text -eq 'YUMRAM is closing for the update' -and -not $note.Visible) ('The pointer is on the note: {0}' -f $note.Bounds)
    }finally{ $note.Dispose() }
    $src=[IO.File]::ReadAllText("$repo\Launcher\YumramLauncher.cs"); Assert-That ($src -notmatch 'SetCursorPos|mouse_event|SendInput|SetForegroundWindow') 'Setup never moves the pointer, clicks, or puts a window in front.'

    # Q-085: only the YUMRAM of this folder is asked, it is never ended, and "still open" is said.
    $signal='Local\YUMRAM-V5-Quit'
    & $put "$t\open\App\YUMRAM.ps1" ('param([switch]$Deaf); $e=New-Object Threading.EventWaitHandle($false,[Threading.EventResetMode]::AutoReset,"'+$signal+'"); [IO.File]::WriteAllText("'+$t+'\up.txt","up"); if($Deaf){ Start-Sleep 300 }; [void]$e.WaitOne(120000)')
    $ps=Join-Path $PSHOME 'powershell.exe'
    if($env:GITHUB_ACTIONS){   # the signal is the real one: never on a PC where YUMRAM may be open
        Assert-That ([int](& $lc 'CloseForSetup' @([string]"$t\open")) -eq 6) 'Nothing of this folder is open.'
        $standIn=Start-Process -FilePath $ps -ArgumentList @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',('"{0}\open\App\YUMRAM.ps1"' -f $t)) -WindowStyle Hidden -PassThru
        $w=[Diagnostics.Stopwatch]::StartNew(); while(-not (Test-Path -LiteralPath "$t\up.txt") -and $w.Elapsed.TotalSeconds -lt 60){ Start-Sleep -Milliseconds 200 }
        Assert-That ([int](& $lc 'CloseForSetup' @([string]"$t\own place")) -eq 6 -and -not $standIn.HasExited) 'A YUMRAM in another folder is left alone.'
        Assert-That ([int](& $lc 'CloseForSetup' @([string]"$t\open")) -eq 0 -and $standIn.WaitForExit(5000)) 'The YUMRAM of this folder is asked and closes.'
        Remove-Item -LiteralPath "$t\up.txt" -Force
        # The two below never close, and with the real times this test needs more than its 120 s. The real times are checked here
        # and waited out by Tests\Ci\SetupStuck5293.ps1.
        $times=@{SetupWaitMs=@(45000,9000);NoteAfterMs=@(10000,3000);LookAgainMs=@(4000,1000);HeardWaitMs=@(25000,3000)}
        foreach($k in $times.Keys){ $fld=$L.GetField($k,$nps); Assert-That ([int]$fld.GetValue($null) -eq $times[$k][0]) ('Setup waits as decided: {0}' -f $k); $fld.SetValue($null,[int]$times[$k][1]) }
        $standIn=Start-Process -FilePath $ps -ArgumentList @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',('"{0}\open\App\YUMRAM.ps1"' -f $t),'-Deaf') -WindowStyle Hidden -PassThru
        $w=[Diagnostics.Stopwatch]::StartNew(); while(-not (Test-Path -LiteralPath "$t\up.txt") -and $w.Elapsed.TotalSeconds -lt 60){ Start-Sleep -Milliseconds 200 }
        Assert-That ([int](& $lc 'CloseForSetup' @([string]"$t\open")) -eq 4 -and -not $standIn.HasExited) 'One that does not close is not ended, and setup hears it.'
        $e=[Threading.EventWaitHandle]::OpenExisting($signal); try{ Assert-That (-not $e.WaitOne(0)) 'The request is taken back, so it does not close later by itself (Q-131).' }finally{ $e.Dispose() }
        Assert-That ((& $get "$t\open\YUMRAM.log") -match '(?s)The request to close was taken back\..*It stays open, and nothing was changed\.') 'The log says so, and that it looked again afterwards.'
        $standIn.Kill(); [void]$standIn.WaitForExit(5000); $standIn=$null
        # One that has heard the request and still doesn't close: setup doesn't claim that the request was taken back.
        Remove-Item -LiteralPath "$t\up.txt" -Force
        & $put "$t\open\App\YUMRAM.ps1" ('$e=New-Object Threading.EventWaitHandle($false,[Threading.EventResetMode]::AutoReset,"'+$signal+'"); [IO.File]::WriteAllText("'+$t+'\up.txt","up"); [void]$e.WaitOne(120000); Start-Sleep 300')
        $standIn=Start-Process -FilePath $ps -ArgumentList @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',('"{0}\open\App\YUMRAM.ps1"' -f $t)) -WindowStyle Hidden -PassThru
        $w=[Diagnostics.Stopwatch]::StartNew(); while(-not (Test-Path -LiteralPath "$t\up.txt") -and $w.Elapsed.TotalSeconds -lt 60){ Start-Sleep -Milliseconds 200 }
        Assert-That ([int](& $lc 'CloseForSetup' @([string]"$t\open")) -eq 7 -and -not $standIn.HasExited) 'One that heard it but stays open is another answer.'
        $standIn.Kill(); [void]$standIn.WaitForExit(5000); $standIn=$null
    }

    # 3. Q-088: stopped half-way.
    $mark='update-unfinished.txt'
    $mixed={ param([string]$Name,[bool]$Kept) $d="$t\$Name"; & $put "$d\App\YUMRAM.ps1" '# half new'; & $put "$d\VERSION" '5.1.0'; & $put "$d\YUMRAM.exe" 'exe new'; & $put "$d\config.json" '{ "Mine": 1 }'; & $put "$d\$mark" 'x'
        if($Kept){ & $put "$d\.previous\App\YUMRAM.ps1" '# whole old'; & $put "$d\.previous\VERSION" '5.0.0'; & $put "$d\.previous\YUMRAM.exe" 'exe old' }; return $d }
    $d=& $mixed 'cut' $true
    Assert-That ($null -eq (& $lc 'FinishInterruptedUpdate' @([string]$d))) 'YUMRAM can start.'
    Assert-That ((& $get "$d\App\YUMRAM.ps1") -eq '# whole old' -and (& $get "$d\VERSION") -eq '5.0.0' -and (& $get "$d\YUMRAM.exe") -eq 'exe old' -and (& $get "$d\config.json") -match 'Mine' -and -not (Test-Path -LiteralPath "$d\$mark")) 'The version that worked is back, settings untouched, mark gone.'
    Assert-That ((& $get "$d\config-reset-notice.txt") -match 'went back to version 5\.0\.0' -and (& $get "$d\YUMRAM.log") -match 'interrupted') 'YUMRAM will say so, and the log has it.'
    $d=& $mixed 'cut first' $false
    Assert-That ([string](& $lc 'FinishInterruptedUpdate' @([string]$d)) -match 'run YUMRAM-Setup again' -and (Test-Path -LiteralPath "$d\$mark")) 'Nothing to go back to: it says what to do, and does not start.'
    $L.GetField('InterruptedWaitMs',$nps).SetValue($null,600)
    $d=& $mixed 'copying' $true; $hold=New-Object IO.FileStream("$d\$mark",[IO.FileMode]::Open,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try{ Assert-That ([string](& $lc 'FinishInterruptedUpdate' @([string]$d)) -match 'being updated right now' -and (& $get "$d\App\YUMRAM.ps1") -eq '# half new') 'While an update is copying, nothing is touched.' }finally{ $hold.Dispose() }
    & $put "$t\plain\App\YUMRAM.ps1" '# fine'; Assert-That ($null -eq (& $lc 'FinishInterruptedUpdate' @([string]"$t\plain"))) 'Without the mark nothing happens.'

    # D-065: an update that stops before it copied anything leaves its note; a note that is there stays as it is.
    $d="$t\noted"; & $put "$d\App\YUMRAM.ps1" '# old'; & $put "$d\VERSION" '5.0.0'; & $put "$d\YUMRAM.exe" 'exe old'; $pk="$t\half package"; & $put "$pk\App\YUMRAM.ps1" '# new'; & $put "$pk\VERSION" '5.1.0'
    $go={ $e=''; try{ [void](& $lc 'ApplyUpdate' @([string[]]@('--apply-update',$pk,'--target',$d,'--wait-pid','0','--no-restart'),[string]$pk)) }catch{ $e=[string]$_.Exception }; $e }
    Assert-That ((& $go) -match 'YUMRAM\.exe missing') 'A package without YUMRAM.exe is not installed.'
    Assert-That ((& $get "$d\config-reset-notice.txt") -match "didn't finish" -and (& $get "$d\VERSION") -eq '5.0.0' -and -not (Test-Path -LiteralPath "$d\$mark")) 'The old version will say that the update didn''t finish.'
    & $put "$d\config-reset-notice.txt" 'Another note.'; [void](& $go); Assert-That ((& $get "$d\config-reset-notice.txt") -eq 'Another note.') 'A note that is there is never overwritten.'

    # Line 182: "Finish" in the setup's window when YUMRAM.exe is gone, or can't be started.
    $say={ param([bool]$Start) [string](& $su 'AfterFinish' @([string]$d,$Start)) }
    Assert-That ((& $say $false) -eq '') 'The file is there and nothing is to be opened: nothing to say.'
    Assert-That ((& $say $true) -match "Windows didn't open YUMRAM: \S.*\n\nPlease try to open YUMRAM yourself\.") 'A start that fails is said in the setup, not by Windows'' error window.'   # a made-up file, Windows can't run it
    Remove-Item -LiteralPath "$d\YUMRAM.exe"
    foreach($opens in $true,$false){ $x=& $say $opens; Assert-That ($x -match 'YUMRAM\.exe is no longer' -and $x -match 'Protection history' -and $x -match 'run this setup again' -and $x -notmatch '(?i)Windows Security (has )?(removed|deleted|took|blocked)') 'Gone: said, with both ways on, and nobody is named as a fact.' }
    Assert-That ([IO.File]::ReadAllText("$repo\Launcher\YumramSetup.cs") -match 'string trouble = AfterFinish\(path\.Text, launch\.Checked\)') '"Finish" uses it.'
    # Line 182, silent (D-068): setup looks once a second for so many seconds, and ends as soon as the file is gone.
    $f="$t\look me.txt"; & $put $f 'x'; $sw=[Diagnostics.Stopwatch]::StartNew()
    Assert-That ((& $su 'StaysThere' @([string]$f,[int]2)) -and $sw.Elapsed.TotalSeconds -ge 1.5) 'The file stays: looked for the whole time.'
    $job=[powershell]::Create().AddScript('param($f) Start-Sleep -Milliseconds 1500; Remove-Item -LiteralPath $f').AddArgument($f); $h=$job.BeginInvoke(); $sw.Restart()
    Assert-That (-not (& $su 'StaysThere' @([string]$f,[int]60)) -and $sw.Elapsed.TotalSeconds -lt 30) 'The file goes: said at once, not after the minute.'
    [void]$job.EndInvoke($h); $job.Dispose()
    Assert-That (-not (& $su 'StaysThere' @([string]$f,[int]0))) 'A file that isn''t there is seen without waiting.'
    $x=[IO.File]::ReadAllText("$repo\Launcher\YumramSetup.cs"); Assert-That ($x -match 'launch = true(, \w+ = \w+)*; int look = 60;' -and $x -match 'if \(!launch && !StaysThere\(' -and $x -match 'FileGone = 20;') 'A minute, only with /NoLaunch, and with its own exit code.'

    # Setup over such a folder: the new version goes in, and the kept version stays the whole old one, never the mix.
    if($env:GITHUB_ACTIONS){   # Install looks for an open YUMRAM first
        $d=& $mixed 'again' $true; [void](& $su 'Install' @([string]$d,$false,$false,$false))
        Assert-That ((& $get "$d\VERSION") -eq '9.9.9' -and (& $get "$d\App\YUMRAM.ps1") -eq '# nine' -and (& $get "$d\.previous\App\YUMRAM.ps1") -eq '# whole old' -and -not (Test-Path -LiteralPath "$d\$mark")) 'Setup repairs it and keeps the good old version.'
        # 5.29.3: files YUMRAM didn't bring are neither backed up nor touched.
        $d="$t\beside"; & $put "$d\App\YUMRAM.ps1" '# five'; & $put "$d\VERSION" '5.0.0'; & $put "$d\YUMRAM.exe" 'exe five'; & $put "$d\Launcher\program-files.txt" "App/YUMRAM.ps1`r`n"; & $put "$d\Tools\mine.txt" 'mine'; & $put "$d\other.exe" 'other'
        [void](& $su 'Install' @([string]$d,$false,$false,$false))
        Assert-That ((& $get "$d\VERSION") -eq '9.9.9' -and (& $get "$d\.previous\App\YUMRAM.ps1") -eq '# five' -and (& $get "$d\Tools\mine.txt") -eq 'mine' -and -not (Test-Path -LiteralPath "$d\.previous\Tools") -and -not (Test-Path -LiteralPath "$d\.previous\other.exe")) 'The backup holds YUMRAM''s files only.'
        # A copy that fails puts the old files back (VERSION itself is the file in use here, so it never changed).
        $d="$t\locked"; & $put "$d\App\YUMRAM.ps1" '# five'; & $put "$d\VERSION" '5.0.0'; & $put "$d\YUMRAM.exe" 'exe five'
        $lock=New-Object IO.FileStream("$d\VERSION",[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read); $said=''
        try{ [void](& $su 'Install' @([string]$d,$false,$false,$false)) }catch{ $e=$_.Exception; while($e.InnerException){ $e=$e.InnerException }; $said=$e.Message }finally{ $lock.Dispose() }
        Assert-That ($said -and (& $get "$d\VERSION") -eq '5.0.0' -and (& $get "$d\App\YUMRAM.ps1") -eq '# five') ('A file that is in use stops it, the old version is there: {0}' -f $said)
    }
    Write-Host 'SetupUpgradeTest passed.'
}finally{
    if($standIn){ try{ if(-not $standIn.HasExited){ $standIn.Kill() } }catch{} }
    Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction SilentlyContinue
}
