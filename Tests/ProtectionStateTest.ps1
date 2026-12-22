#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-021): the Security page says "On" only for protection that is really running, otherwise "not running" and why -
# in the list and in the status line - and "tries again" only while something really does.
# Reads and writes nothing outside this process; the guard objects are stand-ins, no decoy file is made.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
function New-FakeStatus([bool]$On,[bool]$Running,[object[]]$Folders=@()){ [pscustomobject]@{On=$On;Running=$Running;Health='Healthy';Folders=$Folders;Decoys=9;Alarms=0;DecoyRestores=0} }

$realLock=${function:Test-YumNamedLock}; $realAge=${function:Get-YumAppAgeSeconds}; $realGame=${function:Test-YumGameQuiet}
$script:Elsewhere=$false; $script:AppRuns=$false; $script:Age=3600.0; $script:GameOn=$false
Set-Item function:script:Test-YumNamedLock -Value { param([string]$Name,[switch]$Semaphore) if($Semaphore){ return $script:Elsewhere }; return $script:AppRuns }
Set-Item function:script:Get-YumAppAgeSeconds -Value { return $script:Age }
Set-Item function:script:Test-YumGameQuiet -Value { return $script:GameOn }
try{
    $script:Yum.Config['RansomGuard']=$true; $script:Yum.Config['GuardEnabled']=$true; $script:Yum.Config['GuardFiles']=$true
    $script:Yum['RansomGuardProblem']=$null; $script:Yum['RansomGuardStart']=$null

    # 1. The window's timer: alive, stopped, and busy with a question that waits for an answer.
    Assert-That (-not (Test-YumWindowTimerStopped)) 'Without a window there is no stopped timer.'
    $script:Yum.UiTimer=[pscustomobject]@{Name='stand-in'}
    $script:Yum['WindowTickUtc']=[datetime]::UtcNow.AddSeconds(-5); $script:Yum['WindowTickBusy']=$false
    Assert-That (-not (Test-YumWindowTimerStopped)) 'A turn 5 seconds ago: alive.'
    $script:Yum['WindowTickUtc']=[datetime]::UtcNow.AddMinutes(-10)
    Assert-That (Test-YumWindowTimerStopped) 'No turn for 10 minutes: stopped.'
    $script:Yum['WindowTickBusy']=$true
    Assert-That (-not (Test-YumWindowTimerStopped)) 'A turn that is still going on is not a stopped timer.'
    $script:Yum['WindowTickBusy']=$false

    # 2. Ransomware guard: the list entry.
    $row=New-YumRansomGuardRow -Status (New-FakeStatus $true $true) -Problem $null -TimerStopped $false
    Assert-That ($row.State -eq 'Good' -and $row.Text -match '^On: ' -and -not $row.Action) ('Running: {0}' -f $row.Text)
    $row=New-YumRansomGuardRow -Status (New-FakeStatus $true $false) -Problem $null -TimerStopped $true
    Assert-That ($row.State -eq 'Warning' -and $row.Text -match '^Not running: ' -and $row.Action -eq 'restartapp' -and $row.Text -match 'Press Restart YUMRAM' -and $row.Text -notmatch 'tries again|trying') ('The found case (switched on, never started, timer stopped) is said: {0}' -f $row.Text)
    $row=New-YumRansomGuardRow -Status (New-FakeStatus $true $true) -Problem $null -TimerStopped $true
    Assert-That ($row.State -eq 'Warning' -and $row.Text -notmatch '^On: ' -and $row.Text -match 'has stopped') ('Running, but nobody would ask: {0}' -f $row.Text)
    $row=New-YumRansomGuardRow -Status (New-FakeStatus $true $false) -Problem 'Access is denied.' -TimerStopped $false
    Assert-That ($row.Text -match '^Not running: Access is denied\. YUMRAM tries again every 10 minutes' -and $row.Action -eq 'ransomon') ('A failed start: why, and that it really tries again: {0}' -f $row.Text)
    $script:Elsewhere=$true
    $row=New-YumRansomGuardRow -Status (New-FakeStatus $true $false) -Problem 'another' -TimerStopped $false
    Assert-That ($row.State -eq 'Good' -and $row.Text -match 'other YUMRAM window') 'Another copy really runs it.'
    $script:Elsewhere=$false
    $row=New-YumRansomGuardRow -Status (New-FakeStatus $true $false) -Problem 'another' -TimerStopped $false
    Assert-That ($row.State -eq 'Warning' -and $row.Text -match '^Not running: ' -and $row.Action -eq 'ransomon') ('The other copy has closed: {0}' -f $row.Text)
    $script:Yum['RansomGuardStart']=Get-Date
    $row=New-YumRansomGuardRow -Status (New-FakeStatus $true $false) -Problem $null -TimerStopped $false
    Assert-That ($row.StateText -eq 'Starting' -and $row.Text -match '^Starting') 'The first seconds: starting.'
    $script:Yum['RansomGuardStart']=(Get-Date).AddMinutes(-5)
    $row=New-YumRansomGuardRow -Status (New-FakeStatus $true $false) -Problem $null -TimerStopped $false
    Assert-That ($row.State -eq 'Warning' -and $row.Text -match '^Not running: it did not start') ('Not for ever "starting": {0}' -f $row.Text)
    $missed=[pscustomobject]@{Folder='C:\Users\x\Documents';State='Degraded';Detail='too many changes at once';Lost=1}
    $row=New-YumRansomGuardRow -Status (New-FakeStatus $true $true @($missed)) -Problem $null -TimerStopped $false
    Assert-That ($row.State -eq 'Warning' -and $row.Text -match 'Documents' -and $row.Text -match 'missed') ('A folder that cannot be watched right now is said: {0}' -f $row.Text)
    $row=New-YumRansomGuardRow -Status (New-FakeStatus $false $false) -Problem $null -TimerStopped $false
    Assert-That ($row.Text -match '^Off: ' -and $row.Action -eq 'ransomon') 'Switched off: off, with its button.'

    # 3. The status line says the same.
    $line=Get-YumRansomGuardOffText -Problem $null -Started $null -TimerStopped $true -Elsewhere $false
    Assert-That ($line -match 'NOT running' -and $line -match 'press Restart YUMRAM in the list below' -and $line -notmatch 'tries again|trying') ('Status line, timer stopped: {0}' -f $line)
    $line=Get-YumRansomGuardOffText -Problem 'Access is denied.' -Started (Get-Date) -TimerStopped $true -Elsewhere $false
    Assert-That ($line -notmatch 'tries again') ('Nothing tries again once the timer has stopped: {0}' -f $line)
    $line=Get-YumRansomGuardOffText -Problem $null -Started (Get-Date).AddMinutes(-5) -TimerStopped $false -Elsewhere $false
    Assert-That ($line -match 'NOT running' -and $line -notmatch 'trying') ('Status line, never started: {0}' -f $line)

    # The message after "Turn on" says what happened, not what was asked for.
    $script:Yum['RansomGuardProblem']='Access is denied.'; $script:Yum['WindowTickUtc']=[datetime]::UtcNow
    $said=Get-YumRansomGuardSwitchText; Assert-That ($said -match 'switched on\. Not running: Access is denied' -and $said -notmatch 'guard is on') ('It did not start: {0}' -f $said)
    $script:Yum['RansomGuardProblem']=$null
    Assert-That ((Test-YumRansomGuardLate -Started (Get-Date).AddMinutes(-2)) -and -not (Test-YumRansomGuardLate -Started (Get-Date)) -and (Test-YumRansomGuardLate -Started $null)) 'Late after a minute, or when the program has run for long and it was never asked.'
    foreach($s in 'Starting','FilesStopped','Stopped','AppClosed','AppOpen'){ Assert-That ((Get-YumRealtimeStateText -State $s) -match 'YUMRAM''s own antivirus') ('There is a sentence for {0}.' -f $s) }

    # 4. The guard is found from another runspace too (the Security page's checks run in one), through the shared table.
    $script:Yum['RansomGuardObject']=[pscustomobject]@{Running=$true;Health='Healthy';Folders=(New-Object System.Collections.ArrayList);Decoys=@(1,2,3);IncidentCount=0;DecoyRestores=0}
    $ps=[powershell]::Create()
    try{
        [void]$ps.AddScript({ param($Root,$Y) foreach($m in 'Core\Logging.ps1','Core\Config.ps1','Core\Security.ps1','Core\RansomGuard.ps1'){ . (Join-Path $Root $m) }; $script:Yum=$Y; (Get-YumRansomGuardStatus).Running }).AddArgument($repoRoot).AddArgument($script:Yum)
        Assert-That ([bool](@($ps.Invoke())[-1])) 'The background check sees the running guard.'
    } finally { $ps.Dispose(); $script:Yum['RansomGuardObject']=$null }
    Assert-That (-not (Get-YumRansomGuardStatus).Running) 'No guard object: not running.'

    # 5. The real-time check.
    $script:Yum['WindowTickUtc']=[datetime]::UtcNow
    $watch=@{Watch=[pscustomobject]@{Folders=@('C:\Users\x\Downloads')};Checked=0}
    $script:Yum.LastGuardTick=Get-Date; $script:Yum['FileGuard']=$watch
    Assert-That ((Get-YumRealtimeState) -eq 'On') 'It checked just now and watches folders: on.'
    $av=@(Get-YumSecurityChecks | Where-Object { $_.Name -eq 'Antivirus' })[0]
    Assert-That ($av.Text -match '^On: ') ('Antivirus entry, running: {0}' -f $av.Text)
    $gr=@(ConvertTo-YumGuardRows)[0]; Assert-That ($gr.State -eq 'Good' -and $gr.Text -match '^On: ') 'YUMRAM Guard entry, running.'
    $script:GameOn=$true; $gr=@(ConvertTo-YumGuardRows)[0]; $script:GameOn=$false
    Assert-That ($gr.Text -match 'once it closes') ('During a game it says that checks wait: {0}' -f $gr.Text)
    $script:Yum['FileGuard']=$null
    Assert-That ((Get-YumRealtimeState) -eq 'FilesStopped') 'Programs yes, files no.'
    $script:Yum.LastGuardTick=(Get-Date).AddMinutes(-30); $script:Yum['FileGuard']=$watch
    Assert-That ((Get-YumRealtimeState) -eq 'Stopped') 'No check for half an hour: stopped.'
    $av=@(Get-YumSecurityChecks | Where-Object { $_.Name -eq 'Antivirus' })[0]
    Assert-That ($av.Action -eq 'restartapp' -and $av.State -in 'Bad','Warning' -and $av.Text -match '^Not running: ' -and $av.Text -notmatch '^On: ') ('Antivirus entry, stopped: {0}' -f $av.Text)
    $gr=@(ConvertTo-YumGuardRows)[0]; Assert-That ($gr.Action -eq 'restartapp' -and $gr.State -eq 'Warning' -and $gr.Text -match '^Not running: ') ('YUMRAM Guard entry, stopped: {0}' -f $gr.Text)
    $script:Age=20.0; Assert-That ((Get-YumRealtimeState) -eq 'Starting') 'Right after the start: starting.'; $script:Age=3600.0
    $script:Yum['GuardOnAt']=Get-Date; Assert-That ((Get-YumRealtimeState) -eq 'Starting') 'Switched on a moment ago: starting.'; $script:Yum['GuardOnAt']=$null
    $script:Yum.LastGuardTick=Get-Date; $script:Yum['WindowTickUtc']=[datetime]::UtcNow.AddMinutes(-10)
    $av=@(Get-YumSecurityChecks | Where-Object { $_.Name -eq 'Antivirus' })[0]
    Assert-That ($av.Action -eq 'restartapp' -and $av.State -eq 'Warning' -and $av.Text -match 'shows its warnings has stopped') ('It checks, but its warnings would not be shown: {0}' -f $av.Text)
    $rg=@(Get-YumSecurityChecks | Where-Object { $_.Name -eq 'Ransomware guard' })[0]
    Assert-That ($rg.Text -match '^Not running: ') ('Ransomware entry in the same case: {0}' -f $rg.Text)
    $script:Yum.Config['GuardFiles']=$false; Assert-That ((Get-YumRealtimeState) -eq 'ProgramsOnly') 'New files switched off, programs checked.'; $script:Yum.Config['GuardFiles']=$true
    $script:Yum.Config['GuardEnabled']=$false; Assert-That ((Get-YumRealtimeState) -eq 'Off') 'Switched off: off.'; $script:Yum.Config['GuardEnabled']=$true

    # 6. The command line: nothing runs in that process, so it says what YUMRAM's own window does.
    $script:Yum.UiTimer=$null; $script:Yum.LastGuardTick=[datetime]::MinValue; $script:Yum['FileGuard']=$null
    Assert-That ((Get-YumRealtimeState) -eq 'AppClosed') 'YUMRAM closed.'
    Assert-That ((New-YumRansomGuardRow -Status (New-FakeStatus $true $false) -Problem $null).Text -match '^Not running: ') 'Closed: the ransomware guard is not running.'
    $script:AppRuns=$true; $script:Elsewhere=$true
    Assert-That ((Get-YumRealtimeState) -eq 'AppOpen') 'YUMRAM open.'
    Assert-That ((New-YumRansomGuardRow -Status (New-FakeStatus $true $false) -Problem $null).State -eq 'Good') 'Open and guarding.'
} finally {
    Set-Item function:script:Test-YumNamedLock -Value $realLock; Set-Item function:script:Get-YumAppAgeSeconds -Value $realAge; Set-Item function:script:Test-YumGameQuiet -Value $realGame
    $script:Yum.UiTimer=$null
}
# The X only hides YUMRAM, so no text sends people there; the button does the restart.
$sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
Assert-That ($sp -match "(?s)'restartapp' \{.{0,300}Restart-Yum(App) -Why") 'The Restart YUMRAM button restarts it.'
foreach($f in 'Core\Security.ps1','Core\RansomGuard.ps1','Core\Guard.ps1'){ Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot $f)) -notmatch '(?i)close YUMRAM and start it again') ('{0} no longer says to close YUMRAM.' -f $f) }
# 7. The real look at a named lock.
$n='Local\YUMRAM-Test-'+[guid]::NewGuid().ToString('N')
Assert-That (-not (Test-YumNamedLock -Name $n -Semaphore)) 'A lock nobody holds is not there.'
$sem=New-Object Threading.Semaphore(1,1,$n); try{ Assert-That (Test-YumNamedLock -Name $n -Semaphore) 'A lock that is held is there.' }finally{ $sem.Dispose() }
Assert-That ((Get-YumAppAgeSeconds) -gt 0) 'The age of this process.'
# 7a. The window's timer runs before the Security page was ever opened (found on GitHub in the real window: an error in the log).
$early=''; try{ Invoke-YumSecurityLiveTick }catch{ $early=$_.Exception.Message }
Assert-That ($early -eq '') ('No error while the Security page was never opened: {0}' -f $early)
# 7b. Q-022: an open page follows what happens - with the real page's controls, not a copy of its text.
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
[xml]$sx=Read-YumXamlText -Path (Join-Path $repoRoot 'UI\Xaml\Security.xaml')
$win=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $sx))
$ui=@{}; foreach($m in [regex]::Matches($sx.OuterXml,'x:Name="(\w+)"')){ $k=$m.Groups[1].Value; $c=$win.FindName($k); if($null -ne $c){ $ui[$k]=$c } }
$realStatus=${function:Get-YumRansomGuardStatus}; $realLock=${function:Test-YumNamedLock}; $realShowing=${function:Test-YumPageShowing}
$script:Status=New-FakeStatus $true $false; $script:Elsewhere=$true
$view=[string]$script:Yum.Config['ViewMode']
try{
    Set-Item function:script:Get-YumRansomGuardStatus -Value { return $script:Status }
    Set-Item function:script:Test-YumNamedLock -Value { param([string]$Name,[switch]$Semaphore) return $script:Elsewhere }
    Set-Item function:script:Test-YumPageShowing -Value { param($Window) return $script:Showing }
    $script:Yum.Config['ViewMode']='Detailed'; $script:Yum.UiTimer=[pscustomobject]@{Name='stand-in'}; $script:Yum['WindowTickUtc']=[datetime]::UtcNow; $script:Yum['WindowTickBusy']=$false
    $script:Yum['RansomGuardProblem']='another'; $script:Yum['AvProducts']=@()
    $st=@{Mode='Security';Ui=$ui;Window=$win;Checks=@((New-YumSecurityRow 'Protection' 'Firewall' 'Good' 'On'),(New-YumRansomGuardRow),(New-YumAntivirusRow));Guard=@();Exposure=@();Threats=@();Ext=@();ClamFound=@();Quarantine=@();Privacy=@();ThreatDone=$true;Message='';Busy=$false}
    function Get-ShownRow([string]$Name){ return @($ui.Items.ItemsSource | Where-Object { $_.Name -eq $Name })[0] }
    Assert-That ((Get-YumRansomGuardLineText -Status (New-FakeStatus $false $false)) -match 'ransomware guard off') 'The status line: off.'
    Assert-That (Update-YumSecurityLive -State $st) 'The first look fills the page.'
    Assert-That ($ui.ClamStatus.Text -match 'other YUMRAM window') ('Another copy runs it: {0}' -f $ui.ClamStatus.Text)
    Assert-That (-not (Update-YumSecurityLive -State $st)) 'Nothing changed: the page is left alone.'
    $script:Elsewhere=$false
    Assert-That (Update-YumSecurityLive -State $st) 'The other copy has closed: the page changes.'
    Assert-That ($ui.ClamStatus.Text -match 'NOT running' -and (Get-ShownRow 'Ransomware guard').Text -match '^Not running: ') ('Both say so: {0}' -f $ui.ClamStatus.Text)
    $script:Status=New-FakeStatus $true $true; $script:Yum['RansomGuardProblem']=$null
    $script:YumSecurityState=$st; $script:Showing=$false; $st['LiveAt']=$null; Invoke-YumSecurityLiveTick
    Assert-That ((Get-ShownRow 'Ransomware guard').Text -match '^Not running: ') 'A page nobody looks at is not touched.'
    $script:Showing=$true; Invoke-YumSecurityLiveTick
    Assert-That ($ui.ClamStatus.Text -notmatch 'NOT running' -and (Get-ShownRow 'Ransomware guard').Text -match '^On: ') ('It took over: {0}' -f $ui.ClamStatus.Text)
    $script:Status=New-FakeStatus $false $false; Invoke-YumSecurityLiveTick
    Assert-That ((Get-ShownRow 'Ransomware guard').Text -match '^On: ') 'At most every 2 seconds.'
    $st['LiveAt']=$null; Invoke-YumSecurityLiveTick
    Assert-That ($ui.ClamStatus.Text -match 'ransomware guard off' -and (Get-ShownRow 'Ransomware guard').Text -match '^Off: ') ('Switched off: {0}' -f $ui.ClamStatus.Text)
    $script:Yum.Config['GuardEnabled']=$false; [void](Update-YumSecurityLive -State $st)
    Assert-That ((Get-ShownRow 'Antivirus').Text -match 'protection is off' -and (Get-ShownRow 'YUMRAM Guard').Text -match '^Off: ') 'The antivirus and YUMRAM Guard entries follow too.'
    $script:Yum.Config['GuardEnabled']=$true
    Assert-That ((Get-ShownRow 'Firewall').Text -eq 'On') 'The other entries stay.'
    # The window's timer has stopped for good: the watch asks the window itself, from another thread.
    $script:Status=New-FakeStatus $true $true; $st['LiveAt']=$null; $script:Yum.Window=$win
    $script:Yum['SecurityLiveCall']=[Action]{ try{ Invoke-YumSecurityLiveTick }catch{} }
    $script:Yum['WindowTickUtc']=[datetime]::UtcNow.AddMinutes(-10)
    $script:Yum['WindowWatch']=@{SinceUtc=[datetime]::UtcNow;Still=0;Restarts=5;RestartTurns=-1L;GaveUp=$true;Told1=$true;Told10=$true}
    $ps=[powershell]::Create()
    try{
        [void]$ps.AddScript({ param($Root,$Y) foreach($m in 'Core\Logging.ps1','Core\Config.ps1','Core\Guard.ps1'){ . (Join-Path $Root $m) }; $script:Yum=$Y; foreach($i in 1..20){ Invoke-YumWindowWatch } }).AddArgument($repoRoot).AddArgument($script:Yum)
        [void]$ps.Invoke(); Assert-That ($ps.Streams.Error.Count -eq 0) ('No errors in the watch: {0}' -f ($ps.Streams.Error -join '; '))
    }finally{ $ps.Dispose() }
    $win.Dispatcher.Invoke([Action]{},[System.Windows.Threading.DispatcherPriority]::ApplicationIdle)
    Assert-That ((Get-ShownRow 'Ransomware guard').Action -eq 'restartapp') ('An open page offers Restart YUMRAM by itself: {0}' -f (Get-ShownRow 'Ransomware guard').Text)
}finally{
    Set-Item function:script:Get-YumRansomGuardStatus -Value $realStatus; Set-Item function:script:Test-YumNamedLock -Value $realLock; Set-Item function:script:Test-YumPageShowing -Value $realShowing
    $script:Yum.Config['ViewMode']=$view; $script:Yum.Config['GuardEnabled']=$true; $script:Yum.UiTimer=$null; $script:Yum.Window=$null
    foreach($k in 'SecurityLiveCall','WindowWatch','AvProducts','RansomGuardProblem'){ $script:Yum[$k]=$null }; $script:YumSecurityState=$null; $win.Close()
}
foreach($p in "RansomGuardBox\.Add_Click\(.+Update-YumSecurityLive -State \`$s\.Tag -Force","ClamWatch\.Add_Click\(.+Update-YumSecurityLive -State \`$s\.Tag -Force",'RansomGuardBox\.Tag=\$state'){ Assert-That ($sp -match $p) ('The switches renew the page: {0}' -f $p) }
Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1')) -match 'try\{ Invoke-YumSecurityLiveTick \}') 'The window''s timer keeps an open page up to date.'
Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'UI\UpdatesPage.ps1')) -match "\`$Key -eq 'Security'.+Update-YumSecurityLive") 'Coming back to the page renews it.'
# 8. Restart YUMRAM: the ransomware guard is handed over before the new copy starts, and taken back when it does not start.
# (The guard's start is only a stand-in here, so its name is put together: CoverageTest must not count it as tested.)
$script:Steps=New-Object Collections.Generic.List[string]; $script:NewCopy=$true
$real=@{}; foreach($f in 'Stop-YumSingleInstance','Resume-YumSingleInstance','Stop-YumRansomGuard',('Start-YumRansom'+'Guard'),'Exit-YumApp'){ $real[$f]=(Get-Item ('function:'+$f)).ScriptBlock }
try{
    Set-Item function:script:Stop-YumSingleInstance -Value { $script:Steps.Add('lock off') }
    Set-Item function:script:Resume-YumSingleInstance -Value { $script:Steps.Add('lock back') }
    Set-Item function:script:Stop-YumRansomGuard -Value { $script:Steps.Add('guard off') }
    Set-Item function:script:Start-YumRansomGuard -Value { $script:Steps.Add('guard back'); return $true }
    Set-Item function:script:Exit-YumApp -Value { $script:Steps.Add('exit') }
    Set-Item function:script:Start-Process -Value { $script:Steps.Add('new copy'); if(-not $script:NewCopy){ throw 'not started (test)' }; return 'new copy' }
    Assert-That (Restart-YumApp -Why 'test') 'The restart worked.'
    Assert-That (($script:Steps -join ', ') -eq 'lock off, guard off, new copy, exit') ('Handed over first: {0}' -f ($script:Steps -join ', '))
    $script:Steps.Clear(); $script:NewCopy=$false
    Assert-That (-not (Restart-YumApp -Why 'test')) 'The new copy did not start: no restart.'
    Assert-That (($script:Steps -join ', ') -eq 'lock off, guard off, new copy, lock back, guard back') ('Taken back: {0}' -f ($script:Steps -join ', '))
    $script:Steps.Clear(); $script:Yum.Config['RansomGuard']=$false
    Assert-That (-not (Restart-YumApp -Why 'test') -and -not $script:Steps.Contains('guard back')) 'Switched off by you: it stays off.'
}finally{
    Remove-Item function:Start-Process -ErrorAction SilentlyContinue
    foreach($f in @($real.Keys)){ Set-Item ('function:script:'+$f) -Value $real[$f] }
    $script:Yum.Config['RansomGuard']=$true
}
$n='Local\YUMRAM-Test-'+[guid]::NewGuid().ToString('N')
$script:Yum.SingleInstanceMutex=$null; $script:Yum.SingleInstanceOwned=$false
Resume-YumSingleInstance -Name $n
Assert-That ([bool]$script:Yum.SingleInstanceOwned -and (Test-YumNamedLock -Name $n)) 'The "already running" lock is taken back.'
Stop-YumSingleInstance
Assert-That (-not [bool]$script:Yum.SingleInstanceOwned -and -not (Test-YumNamedLock -Name $n)) 'And let go again.'
'ProtectionStateTest passed.'
