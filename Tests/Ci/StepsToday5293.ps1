#requires -Version 5.1
# QA, 22 Dec 2026 (CEO order 13:58): do the "what a person can do today" steps really help in the published YUMRAM 5.29.0?
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. Nothing in YUMRAM is built or changed.
# Every part has two kinds of rows, seen on the same machine in the same run:
#   WITHOUT  the step is not taken. PASS = the known problem was really there (else the WITH row proves nothing)
#   WITH     the step is taken. PASS = the problem stayed away or ended
# A WITH row is only judged when its WITHOUT row saw the problem. Anything else is a NOTE, never a pass.
#   -Part Pause      Q-021 and Q-022: a help text is open under the pointer, the ransomware guard doesn't run and the Security
#                    page says "On". Step: move the pointer away from YUMRAM. Then a second start, pointer away.
#   -Part Companion  Q-082: a companion from a Steam folder is open, a new file isn't looked at. Step: close the companion.
#   -Part Weekly     Q-050: the weekly clean takes own files from Temp. Step: switch it off on the page, with the real switch.
#                    (The two ticks on the page are tried in TempClean5293.ps1, row UNTICK-advice.)
# Needs GuardStatus5290.ps1, SecurityPage5293.ps1, CompanionGame5293.ps1 and TempClean5293.ps1 next to it.
param(
    [Parameter(Mandatory=$true)][string]$Out,
    [Parameter(Mandatory=$true)][ValidateSet('Pause','Companion','Weekly')][string]$Part,
    [string]$Setup='',[string]$SetupSha='',[string]$Tag='v5.29.0',[string]$Version='',
    [int]$Starts=8,[int]$Wanted=3   # Pause: at most 8 starts, enough when the problem was seen 3 times
)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0; $script:Notes=0

function Import-From([string]$File,[string[]]$Names,[switch]$Types){
    $f=Join-Path $PSScriptRoot $File; $tk=$null; $er=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($f,[ref]$tk,[ref]$er); if($er.Count){ throw "$File does not parse" }
    $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
    foreach($n in $Names){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n in $File" }; $x.Extent.Text }
    if($Types){ foreach($l in [IO.File]::ReadAllLines($f)){ if($l -match '^Add-Type '){ $l } } }
}
foreach($t in @(Import-From 'GuardStatus5290.ps1' @('Say','Result','Invoke-Native','Read-LogShared','Get-LogSince','Get-YumProcs','Get-DecoysNow','Remove-Decoys','Get-WindowAnswer','Find-All','Move-Pointer','Move-PointerToTaskbar','Get-YumToolTips','Find-SecurityButton','Get-AllNames','Read-SecurityPage','Get-GuardState','Get-PhaseState') -Types)){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SecurityPage5293.ps1' @('Note','Finish','Set-Config','Stop-Yum','Start-Yum','Get-El','Invoke-El','Save-Picture'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'CompanionGame5293.ps1' @('Add-NewFile','Start-Tool','Wait-Log','Start-Buddy','Stop-Buddy'))){ . ([scriptblock]::Create($t)) }
Add-Type -AssemblyName System.Drawing
$pics=Join-Path $Out 'pictures'; New-Item -ItemType Directory -Path $pics -Force | Out-Null

# ---- the setup: a kept file with its checksum, or the published one checked against the release
if($Setup){
    if($SetupSha -notmatch '^[0-9a-fA-F]{64}$'){ throw 'a kept setup needs -SetupSha' }
    $h=(Get-FileHash -LiteralPath $Setup -Algorithm SHA256).Hash; if($h -ne $SetupSha){ throw "not the expected setup ($h)" }; $v=$Version; $src='kept file, checksum right'
} else {
    $v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
    $d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $Setup=Join-Path $d $n; $h=(Get-FileHash -LiteralPath $Setup -Algorithm SHA256).Hash; if($h -ne $sha){ throw 'not the published file' }; $src='published (equals the release digest)'
}
$os=Get-CimInstance Win32_OperatingSystem
Say ('Machine: {0} build {1}; StepsToday; YUMRAM {2}, setup SHA-256 {3}, {4}' -f $os.Caption,$os.BuildNumber,$v,$h.ToLowerInvariant(),$src)
$dir=Join-Path $env:LOCALAPPDATA 'QaSteps\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'; $cfgFile=Join-Path $dir 'config.json'
$p=Start-Process -FilePath $Setup -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
if($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw ('setup exit {0}' -f $p.ExitCode) }

# ==================================================================== Pause (Q-021, Q-022)
if($Part -eq 'Pause'){
    Set-Config; $seen=0
    # The top line as it stands on the screen, without pressing anything: the public text says it changes by itself.
    function Read-TopLine($Win,[int[]]$Pids){ foreach($x in @(Get-AllNames $Win $Pids)){ if($x -match '(?i)(ransomware guard (on|off|starting|runs|NOT running)[^\u2022]*)'){ return $Matches[1].Trim() } }; return '' }
    for($i=1;$i -le $Starts -and $seen -lt $Wanted;$i++){
        try{
            Stop-Yum; Remove-Decoys; Move-PointerToTaskbar
            $t0=Get-Date; Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir | Out-Null
            $sb=$null; $pids=@(); $sw=[Diagnostics.Stopwatch]::StartNew()
            while($sw.Elapsed.TotalSeconds -lt 90 -and -not $sb){ Start-Sleep -Milliseconds 500; $pids=@(Get-YumProcs $dir | ForEach-Object { [int]$_.ProcessId }); if($pids.Count){ $sb=Find-SecurityButton $pids } }
            if(-not $sb){ Note ('start {0}: no window within 90 s; not judged' -f $i); continue }
            try{ [void][QaIn.U]::SetForegroundWindow([IntPtr]$sb.Win.Current.NativeWindowHandle) }catch{}
            $script:Win=$sb.Win; $rc=$sb.Btn.Current.BoundingRectangle; $th=Get-Date; Move-Pointer ([int]($rc.X+$rc.Width/2)) ([int]($rc.Y+$rc.Height/2))
            Say ('start {0}: pointer put on the Security button {1:N1} s after launch' -f $i,($th-$t0).TotalSeconds); Start-Sleep 90
            $pids=@(Get-YumProcs $dir | ForEach-Object { [int]$_.ProcessId })
            $h=Get-PhaseState ('start {0}, help text open 90 s' -f $i) $th $t0 $pids -ReadPage; Save-Picture ('PAUSE-{0}-1-open' -f $i)
            if($h.Guard -or -not $h.TipAfter){ Say ('start {0}: not counted (guard running {1}, help text still open {2}); a help text stops the window only sometimes' -f $i,$h.Guard,$h.TipAfter); continue }
            # nothing is touched for another minute: does it end by itself?
            Start-Sleep 60; $k=Get-PhaseState ('start {0}, one minute more, nothing touched' -f $i) $th $t0 $pids
            if($k.Guard){ Say ('start {0}: not counted, it ended by itself' -f $i); continue }
            $seen++; $row=[string]$h.Page.Row; $top=[string]$h.Page.Top
            Result ("WITHOUT-Q021-$i") $true ('help text open {0:N0} s and nothing done: the guard is not running ({1})' -f ((Get-Date)-$th).TotalSeconds,(Get-GuardState $t0).Text)
            if($row -match '^On:'){ Result ("WITHOUT-Q022-$i") $true ('at that time the entry says "{0}" and the top line "{1}"' -f $row,$top) }else{ Note ('start {0}: the entry reads "{1}", so Q-022 was not seen here' -f $i,$row) }
            Result ("TOPLINE-$i") ($top -match '(?i)not running') ('while the guard is not running the top line says so: "{0}"' -f $top)
            # ---- the step: the pointer leaves YUMRAM. No key, no click.
            $tm=Get-Date; Move-PointerToTaskbar; $up=-1; for($s=0;$s -lt 60;$s+=3){ Start-Sleep 3; if((Get-GuardState $t0).Running){ $up=[int]((Get-Date)-$tm).TotalSeconds; break } }
            $left=60-[int]((Get-Date)-$tm).TotalSeconds; if($left -gt 0){ Start-Sleep $left }
            $line=Read-TopLine $sb.Win $pids; Save-Picture ('PAUSE-{0}-2-moved' -f $i); $o=Get-PhaseState ('start {0}, pointer moved away' -f $i) $tm $t0 $pids -ReadPage
            Result ("WITH-Q021-$i") ($up -ge 0 -and $o.Guard) ('pointer moved away: the guard ran after {0} s (-1 = not within 60 s), help text open {1}' -f $up,$o.Tip)
            Result ("WITH-Q022-$i") ($o.Guard -and [string]$o.Page.Row -match '^On:' -and [string]$o.Page.Top -match '(?i)guard on' -and [string]$o.Page.Top -notmatch '(?i)not running|starting') ('entry "{0}", top line "{1}", guard running {2}' -f $o.Page.Row,$o.Page.Top,$o.Guard)
            Result ("LINE-BY-ITSELF-$i") ($line -match '(?i)guard on' -and $line -notmatch '(?i)not running|starting') ('one minute after the pointer moved, nothing pressed, the top line says: "{0}"' -f $line)
            # ---- YUMRAM ended and started again, pointer away the whole time
            Stop-Yum; Remove-Decoys; $t1=Get-Date; Start-Yum; $g=Get-GuardState $t1; if(-not $g.Running){ Start-Sleep 30; $g=Get-GuardState $t1 }; $p2=Read-SecurityPage $script:Pids
            Result ("WITH-AGAIN-$i") ($g.Running -and [string]$p2.Row -match '^On:' -and [string]$p2.Top -notmatch '(?i)not running|starting') ('started again with the pointer away: guard running {0} ({1}); entry "{2}", top line "{3}"' -f $g.Running,$g.Text,$p2.Row,$p2.Top)
        }catch{ Result ("PAUSE-$i") $false ('error: '+$_.Exception.Message) }
    }
    if($seen -lt 1){ Note 'the problem was not seen in any start, so the step is NOT shown to help' }; Say ('the problem was seen in {0} starts' -f $seen)
}

# ==================================================================== Companion (Q-082)
if($Part -eq 'Companion'){
    try{
        # ---- the companion: a 160 x 90 window in the corner, always on top, that never takes the keyboard
        $csc=Join-Path $env:windir 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'; $made=Join-Path $Out 'made'; New-Item -ItemType Directory -Path $made -Force | Out-Null
        $lib=Join-Path $env:SystemDrive 'QaLibrary\steamapps\common\Desk Buddy'; New-Item -ItemType Directory -Path $lib -Force | Out-Null; $buddy=Join-Path $lib 'DeskBuddy.exe'
        [IO.File]::WriteAllText((Join-Path $made 'buddy.cs'),'using System; using System.Drawing; using System.Windows.Forms; class Buddy : Form { protected override bool ShowWithoutActivation { get { return true; } } Buddy() { Text = "Desk Buddy"; FormBorderStyle = FormBorderStyle.None; TopMost = true; ShowInTaskbar = false; StartPosition = FormStartPosition.Manual; Size = new Size(160, 90); BackColor = Color.SeaGreen; var a = Screen.PrimaryScreen.WorkingArea; Location = new Point(a.Right - 170, a.Bottom - 100); Controls.Add(new Label { Text = "Desk Buddy", ForeColor = Color.White, Dock = DockStyle.Fill, TextAlign = ContentAlignment.MiddleCenter }); } [STAThread] static void Main() { Application.Run(new Buddy()); } }')
        [IO.File]::WriteAllText((Join-Path $made 'tool.cs'),'class Tool { static void Main() { System.Threading.Thread.Sleep(60000); } }')
        $o=Invoke-Native { & $csc /nologo /target:winexe "/out:$buddy" (Join-Path $made 'buddy.cs') }; if(-not (Test-Path -LiteralPath $buddy)){ throw ('the companion could not be made: '+($o -join ' ')) }
        $tool=Join-Path $made 'tool.exe'; $o=Invoke-Native { & $csc /nologo /target:winexe "/out:$tool" (Join-Path $made 'tool.cs') }; if(-not (Test-Path -LiteralPath $tool)){ throw ('the program could not be made: '+($o -join ' ')) }
        
        $lines=@(); $script:Bytes=@{}; $db=Join-Path $dir 'threat-db'; New-Item -ItemType Directory -Path $db -Force | Out-Null; $seed=100
        foreach($n in 'before','open1','after1','open2','after2'){
            $seed++; $b=New-Object byte[] 8192; (New-Object Random $seed).NextBytes($b); $script:Bytes[$n]=$b
            $lines+=('{0}:*:YUMRAM.QA.Signature:73' -f [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($b)).Replace('-','').ToLowerInvariant())
        }
        [IO.File]::WriteAllText((Join-Path $db 'yumram_qa.hsb'),($lines -join "`n"))
        $down=Join-Path $env:USERPROFILE 'Downloads'; New-Item -ItemType Directory -Path $down -Force | Out-Null; $script:BuddyProc=$null
        $file='qa-{0}\.exe is known malware'; $prog='Guard: .*qa-tool-{0}\.exe'
        Set-Config @{StartMonitoringAutomatically=$true;ClamAutoUpdate=$false}; Start-Yum
        $t=Get-Date; [void](Add-NewFile 'before'); Start-Tool 'before'; $bf=Wait-Log $t ($file -f 'before') 180; $bp=Wait-Log $t ($prog -f 'before') 30
        Result 'CONTROL' ($bf -and $bp) ('no companion yet: new file looked at {0}, started program looked at {1}' -f $bf,$bp)
        if(-not ($bf -and $bp)){ Note 'the control failed, so nothing else is judged' }else{
            foreach($r in 1,2){
                $t=Get-Date; Start-Buddy; if(-not (Wait-Log $t 'Game detected: DeskBuddy' 180)){ Note "round ${r}: YUMRAM did not take the companion for a game; not judged"; Stop-Buddy; continue }
                # twice as long as the control may take
                $t=Get-Date; [void](Add-NewFile "open$r"); Start-Tool "open$r"; $of=Wait-Log $t ($file -f "open$r") 360; $op=Wait-Log $t ($prog -f "open$r") 5; Save-Picture "COMPANION-$r-open"
                if($of -or $op){ Note "round ${r}: with the companion open the file was looked at ($of), the program too ($op); the problem was not seen, the step is not judged"; Stop-Buddy; continue }
                Result "WITHOUT-Q082-$r" $true 'companion left open 6 more minutes: neither the new file nor the started program was looked at'
                $t=Get-Date; Stop-Buddy; $wf=Wait-Log $t ($file -f "open$r") 180
                Result "WITH-WAITING-$r" $wf ('companion closed: the file that waited was looked at within 3 minutes: {0}' -f $wf)
                $t=Get-Date; [void](Add-NewFile "after$r"); Start-Tool "after$r"; $af=Wait-Log $t ($file -f "after$r") 180; $ap=Wait-Log $t ($prog -f "after$r") 30; Save-Picture "COMPANION-$r-closed"
                Result "WITH-NEW-$r" ($af -and $ap) ('after closing: the next new file was looked at {0}, the next started program {1}' -f $af,$ap)
                Say ('round {0}: the program that ran and ended while the companion was open was looked at later: {1} (information)' -f $r,(Wait-Log $t ($prog -f "open$r") 5))
            }
        }
    }catch{ Result 'COMPANION' $false ('error: '+$_.Exception.Message) }
    foreach($l in @(Get-LogSince $logf (Get-Date).AddHours(-2) | Where-Object { $_ -match 'Game detected|Game closed|Guard:|Real-time' } | Select-Object -Last 40)){ Say ('YUMRAM''S LOG '+$l) }
    try{ Stop-Buddy }catch{}
}

# ==================================================================== Weekly (Q-050, second half of the step)
if($Part -eq 'Weekly'){
    $qaTemp=Join-Path $env:LOCALAPPDATA 'QaTempClean\Temp'; $oldTemp=$env:TEMP; $oldTmp=$env:TMP; $A=[Windows.Automation.AutomationElement]; $TS=[Windows.Automation.TreeScope]
    $own='picture.webp','drawing.svg','clip.webm','song.ogg','page.html','book.epub','backup.tar'; $junk='leftover.tmp'; $cfgFile=Join-Path $dir 'config.json'
    function New-Own{ if(Test-Path -LiteralPath $qaTemp){ Remove-Item -LiteralPath $qaTemp -Recurse -Force }; New-Item -ItemType Directory -Path $qaTemp -Force | Out-Null; $b=New-Object byte[] 40960; (New-Object Random 5).NextBytes($b); foreach($n in $own+$junk){ $f=Join-Path $qaTemp $n; [IO.File]::WriteAllBytes($f,$b); [IO.File]::SetLastWriteTime($f,(Get-Date).AddDays(-3)) } }
    function Start-Here{ $env:TEMP=$qaTemp; $env:TMP=$qaTemp; try{ Start-Yum }finally{ $env:TEMP=$oldTemp; $env:TMP=$oldTmp } }
    function Get-Gone{ return @($own+$junk | Where-Object { -not (Test-Path -LiteralPath (Join-Path $qaTemp $_)) }) }
    function Set-LastClean([string]$When){ $c=[IO.File]::ReadAllText($cfgFile) | ConvertFrom-Json; $c | Add-Member -NotePropertyName DiskCleanupLast -NotePropertyValue $When -Force; [IO.File]::WriteAllText($cfgFile,($c | ConvertTo-Json -Depth 12),(New-Object Text.UTF8Encoding $false)) }
    $due=(Get-Date).AddDays(-8).ToString('s'); $freed='Disk cleanup.*: freed'
    try{
        # WITHOUT: weekly clean on, last clean 8 days ago
        New-Own; Set-Config @{DiskAutoClean=$true;DiskCleanupLast=$due}; $t=Get-Date; Start-Here; $ran=Wait-Log $t $freed 900; $took=[int]((Get-Date)-$t).TotalSeconds; Start-Sleep 20; $gone=@(Get-Gone); $mine=@($gone | Where-Object { $_ -ne $junk })
        if(-not $ran -or -not $mine.Count){ Note ('weekly clean on: ran {0}, own files gone {1}; the problem was not seen, the step is not judged' -f $ran,$mine.Count) }else{
            Result 'WITHOUT-Q050-weekly' $true ('weekly clean on: it ran by itself within {0} s and deleted {1} of {2} own files: {3}' -f $took,$mine.Count,$own.Count,($mine -join ', '))
            # WITH: a clean was made just now, so nothing is due; the person switches it off on the page with the real switch
            Stop-Yum; New-Own; Set-Config @{DiskAutoClean=$true;DiskCleanupLast=(Get-Date).ToString('s')}; Start-Here; Invoke-El (Get-El 'DiskCleanup'); Start-Sleep 20
            $c=New-Object Windows.Automation.AndCondition((New-Object Windows.Automation.PropertyCondition($A::ControlTypeProperty,[Windows.Automation.ControlType]::CheckBox)),(New-Object Windows.Automation.PropertyCondition($A::NameProperty,'Automatic weekly clean')))
            $box=$null; for($i=0;$i -lt 24 -and -not $box;$i++){ $box=$script:Win.FindFirst($TS::Descendants,$c); if(-not $box){ Start-Sleep 5 } }; if(-not $box){ throw 'the switch "Automatic weekly clean" was not found' }
            $tp=[Windows.Automation.TogglePattern]$box.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern); $was=[string]$tp.Current.ToggleState; Save-Picture 'WEEKLY-1-on'
            Add-Type -AssemblyName System.Windows.Forms; try{ [void][QaIn.U]::SetForegroundWindow([IntPtr]$script:Win.Current.NativeWindowHandle) }catch{}; $box.SetFocus(); Start-Sleep 1; [Windows.Forms.SendKeys]::SendWait(' '); Start-Sleep 5; $now=[string]$tp.Current.ToggleState; Save-Picture 'WEEKLY-2-off'
            $saved=([IO.File]::ReadAllText($cfgFile) | ConvertFrom-Json).DiskAutoClean; Say ('the switch was {0}, is {1} after the space key; saved: {2}' -f $was,$now,$saved)
            if($was -ne 'On' -or $now -ne 'Off'){ Note 'the switch could not be turned off by the keyboard; the step is not judged' }else{
                # the same week-old state as in WITHOUT, the saved switch stays as the person left it
                Stop-Yum; Set-LastClean $due; $keep=([IO.File]::ReadAllText($cfgFile) | ConvertFrom-Json); Say ('before the start: weekly clean {0}, last clean {1}' -f $keep.DiskAutoClean,$keep.DiskCleanupLast)
                $t=Get-Date; Start-Here; $wait=[Math]::Max(600,3*$took); $ran2=Wait-Log $t $freed $wait; $gone2=@(Get-Gone); Save-Picture 'WEEKLY-3-after'
                Result 'WITH-Q050-weekly' (-not $ran2 -and -not $gone2.Count) ('switched off on the page, clean due for a day, watched {0} s: a clean ran {1}; files gone: {2} {3}' -f $wait,$ran2,$gone2.Count,($gone2 -join ', '))
            }
        }
    }catch{ Result 'WEEKLY' $false ('error: '+$_.Exception.Message) }
}
Say ('pictures: {0}; QA looks at each one' -f @(Get-ChildItem $pics).Count); try{ Move-PointerToTaskbar }catch{}; Stop-Yum
if(@($script:Rows | Where-Object { $_.Id -like 'WITH-*' }).Count -eq 0){ Result 'EVIDENCE' $false 'no step was judged in this run' }
Finish
