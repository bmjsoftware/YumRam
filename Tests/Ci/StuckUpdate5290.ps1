#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# YUMRAM QA, 23 Dec 2026 (Q-131, D-048): two ways to update a published 5.29.0 whose window clock stands still (an open help text).
# GitHub's machines ONLY: it installs, opens and closes YUMRAM, installs Scoop and moves the mouse pointer.
#   Scoop    5.29.0 from our real Scoop bucket is open, then "scoop update yumram" to the new build: first with the window clock
#            running, then with it standing still. Seen: does Scoop notice the open YUMRAM, which version is there afterwards, what
#            opens at the next start, are a setting, a file in quarantine and an undo record still there.
#   Updater  the new YUMRAM.exe gets the same hand-over YUMRAM's own update gives it, while 5.29.0 stands still and can't close.
# FACT lines say what happened and judge nothing. The functions from Get-Window to Stop-Clock are Engineering's
# (Tests\Ci\HelpTextUpdate5293.ps1, dd38764), unchanged.
param([Parameter(Mandatory=$true)][string]$Out,[Parameter(Mandatory=$true)][string]$Zip,[Parameter(Mandatory=$true)][string]$NewVersion,[Parameter(Mandatory=$true)][ValidateSet('Scoop','Updater')][string]$Case)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'This test runs only on GitHub''s machines.' }
if(Test-Path -LiteralPath $Out){ Remove-Item -LiteralPath $Out -Recurse -Force }; [void][IO.Directory]::CreateDirectory($Out)
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes,WindowsBase,System.Windows.Forms,System.Drawing,System.IO.Compression.FileSystem
Add-Type -Namespace Yum -Name Pointer -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y); [DllImport("user32.dll")] public static extern void mouse_event(uint f,int x,int y,uint d,System.UIntPtr e); [DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); [DllImport("user32.dll")] public static extern bool SetForegroundWindow(System.IntPtr h);'
[void][Yum.Pointer]::SetProcessDPIAware()
$dir=Join-Path $env:LOCALAPPDATA 'Programs\YUMRAM'; $script:Bad=0; $script:Ran=0; $script:Log=Join-Path $Out 'stuck-update.txt'
$A=[Windows.Automation.AutomationElement]; $T=[Windows.Automation.TreeScope]
function Say([string]$t){ $l='[{0:HH:mm:ss}] {1}' -f (Get-Date),($t -replace '(?i)[a-z]:\\Users\\[^\\\s"]+','<profile>'); Write-Host $l; Add-Content -LiteralPath $script:Log -Value $l }
function Result([string]$Id,[bool]$Pass,[string]$Detail){ $script:Ran++; if(-not $Pass){ $script:Bad++ }; Say ('{0} {1}: {2}' -f $(if($Pass){'PASS'}else{'FAIL'}),$Id,$Detail) }
function Wait-Until([scriptblock]$What,[int]$Seconds){ $w=[Diagnostics.Stopwatch]::StartNew(); while($w.Elapsed.TotalSeconds -lt $Seconds){ if(& $What){ return $true }; Start-Sleep -Milliseconds 500 }; return $false }
# The only YUMRAM on this machine is the one this test opens, so the folder isn't compared (Scoop's folder is a link).
function Get-Yum{ @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { [string]$_.CommandLine -like '*\App\YUMRAM.ps1*' } | ForEach-Object { [int]$_.ProcessId }) }
function Get-Window{ foreach($i in Get-Yum){ $p=Get-Process -Id $i -ErrorAction SilentlyContinue; if($p -and $p.MainWindowHandle -ne [IntPtr]::Zero){ return $p } }; return $null }
function Get-LogLines{ $p=Join-Path $dir 'YUMRAM.log'; if(-not (Test-Path -LiteralPath $p)){ return @() }; $s=New-Object IO.StreamReader((New-Object IO.FileStream($p,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]'ReadWrite,Delete'))); try{ return @($s.ReadToEnd() -split "`r?`n" | Where-Object { $_ }) }finally{ $s.Dispose() } }
function Show-Log([int]$Last,[string]$When){ Say ('5.29.0''s own log, {0}:' -f $When); foreach($l in @(Get-LogLines | Select-Object -Last $Last)){ Say ('    {0}' -f ($l -replace '(?i)[a-z]:\\[^"|]*\\','...\')) } }
function Save-Picture([string]$Name){ try{ $b=[Windows.Forms.Screen]::PrimaryScreen.Bounds; $m=New-Object Drawing.Bitmap $b.Width,$b.Height; $g=[Drawing.Graphics]::FromImage($m); $g.CopyFromScreen($b.Location,[Drawing.Point]::Empty,$b.Size); $m.Save((Join-Path $Out "$Name.png")); $g.Dispose(); $m.Dispose() }catch{ Say ('No picture: {0}' -f $_.Exception.Message) } }
function Move-To([int]$X,[int]$Y){ [void][Yum.Pointer]::SetCursorPos($X,$Y); Start-Sleep -Milliseconds 100; [Yum.Pointer]::mouse_event(1,1,0,0,[UIntPtr]::Zero); Start-Sleep -Milliseconds 100; [Yum.Pointer]::mouse_event(1,-1,0,0,[UIntPtr]::Zero) }
function Move-Away{ $b=[Windows.Forms.Screen]::PrimaryScreen.Bounds; Move-To 2 ($b.Height-2) }   # the corner of the taskbar
function Test-ClockRuns{
    # True = a window timer took the signal. When none did, the signal is taken back here, so nothing is left waiting.
    $ev=[Threading.EventWaitHandle]::OpenExisting('Local\YUMRAM-V5-ShowWindow')
    try{
        [void]$ev.Set(); Start-Sleep -Milliseconds 3500; if(-not $ev.WaitOne(0)){ return $true }   # taken: it runs
        [void]$ev.Set(); Start-Sleep 9; return (-not $ev.WaitOne(0))   # still there: looked at once more, for longer
    }finally{ $ev.Dispose() }
}
function Find-In($From,[string]$Name,$Type){ $c=New-Object Windows.Automation.PropertyCondition($A::NameProperty,$Name); if($Type){ $c=New-Object Windows.Automation.AndCondition($c,(New-Object Windows.Automation.PropertyCondition($A::ControlTypeProperty,$Type))) }; return $From.FindFirst($T::Descendants,$c) }
function Get-HelpTexts{
    $w=Get-Window; if($null -eq $w){ return @() }
    $c=New-Object Windows.Automation.AndCondition((New-Object Windows.Automation.PropertyCondition($A::ProcessIdProperty,[int]$w.Id)),(New-Object Windows.Automation.PropertyCondition($A::ControlTypeProperty,[Windows.Automation.ControlType]::ToolTip)))
    return @(foreach($x in @($A::RootElement.FindAll($T::Descendants,$c))){ try{ ([string]$x.Current.Name -replace '\s+',' ').Trim() }catch{} })
}
function Open-Old{
    foreach($i in Get-Yum){ Stop-Process -Id $i -Force -ErrorAction SilentlyContinue }; Start-Sleep 4
    Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir | Out-Null
    if(-not (Wait-Until { $null -ne (Get-Window) } 120)){ throw '5.29.0 did not open' }
}
function Test-Stopped{ return (-not (Test-ClockRuns) -and -not (Test-ClockRuns)) }
function Stop-Clock([string]$Case){
    # The clock of 5.29.0 stops when a help text without a time limit opens while another of the window's timers is late.
    # First way: YUMRAM is started with the pointer on its Security button. The window is busy with its own start then, and
    # nothing is forced: this is what a person's pointer does when it happens to lie there.
    $button=New-Object Windows.Automation.PropertyCondition($A::AutomationIdProperty,'Security'); $spot=$null; $seen=0
    for($try=1;$try -le 12;$try++){
        Move-Away; if($spot -and $try % 2 -eq 0){ Move-To $spot.X $spot.Y }
        Open-Old; $b=$null; $clock=[Diagnostics.Stopwatch]::StartNew()
        while($null -eq $b -and $clock.Elapsed.TotalSeconds -lt 60){ try{ $b=$A::FromHandle((Get-Window).MainWindowHandle).FindFirst($T::Descendants,$button) }catch{}; if($null -eq $b){ Start-Sleep -Milliseconds 300 } }
        if($null -eq $b){ throw 'the Security button of 5.29.0 was not found' }
        [void][Yum.Pointer]::SetForegroundWindow((Get-Window).MainWindowHandle); $r=$b.Current.BoundingRectangle
        $spot=[pscustomobject]@{X=[int]($r.X+$r.Width/2);Y=[int]($r.Y+$r.Height/2)}; Move-To $spot.X $spot.Y
        Start-Sleep 25; $tips=@(Get-HelpTexts); if($tips.Count){ $seen++ }
        if($try -le 3){ Say ('{0}: start {1}, pointer on the Security button: help text open {2}' -f $Case,$try,[bool]$tips.Count); Save-Picture ('{0}-start-{1}' -f $Case,$try) }
        if($tips.Count -and (Test-Stopped)){
            Say ('{0}: the window clock of 5.29.0 stands still BY ITSELF (start {1}): only the pointer was put on a button while YUMRAM opened, nothing kept the window busy. Help text "{2}"' -f $Case,$try,$tips[0].Substring(0,[Math]::Min(60,$tips[0].Length))); return $true
        }
    }
    Say ('{0}: help text open at {1} of 12 starts, the clock ran on each time' -f $Case,$seen)
    # Second way: buttons and lines with a help text, one after the other, minutes after the start. In two of three tries a second
    # PowerShell keeps the window busy by asking for its contents, as a screen reader does. The log says which it was.
    Start-Sleep 30; $opened=0; $busy=[powershell]::Create(); $box=[hashtable]::Synchronized(@{Go=$false;Stop=$false;Handle=(Get-Window).MainWindowHandle;Asked=0})
    [void]$busy.AddScript({ param($B) Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes; $E=[Windows.Automation.AutomationElement]
        while(-not $B.Stop){ if($B.Go){ try{ [void]$E::FromHandle($B.Handle).FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition).Count; $B.Asked++ }catch{} }else{ Start-Sleep -Milliseconds 20 } } }).AddArgument($box); $h=$busy.BeginInvoke()
    try{
        $w=$A::FromHandle((Get-Window).MainWindowHandle); $frame=$w.Current.BoundingRectangle
        $places=@(foreach($e in @($w.FindAll($T::Descendants,[Windows.Automation.Condition]::TrueCondition))){ try{ $c=$e.Current; $r=$c.BoundingRectangle; if([string]$c.HelpText -and -not $c.IsOffscreen -and $r.Width -gt 8 -and $r.Height -gt 8 -and $frame.Contains($r)){ [pscustomobject]@{X=[int]($r.X+[Math]::Min(20,$r.Width/2));Y=[int]($r.Y+$r.Height/2)} } }catch{} })
        if($places.Count -lt 3){ Say ('{0}: only {1} places with a help text' -f $Case,$places.Count); return $false }
        for($try=1;$try -le 180;$try++){
            Move-Away; $box.Go=$false; Start-Sleep -Milliseconds (500+(Get-Random -Maximum 900)); $forced=($try % 3 -ne 0); $p=$places[$try % $places.Count]
            $box.Go=$forced; Move-To $p.X $p.Y; Start-Sleep -Milliseconds 2600; $box.Go=$false; Start-Sleep -Milliseconds 300
            $tips=@(Get-HelpTexts); if($tips.Count){ $opened++ }
            if($tips.Count -and (Test-Stopped)){
                $why=$(if($forced){'THE WINDOW WAS KEPT BUSY FROM OUTSIDE BY THIS TEST, so this one did not happen by itself'}else{'nothing kept the window busy at this try'})
                Say ('{0}: the window clock of 5.29.0 stands still (try {1}). {2}. Help text "{3}"' -f $Case,$try,$why,$tips[0].Substring(0,[Math]::Min(60,$tips[0].Length))); return $true
            }
        }
        Say ('{0}: help text open in {1} of 180 tries; the window was asked for its contents {2} times' -f $Case,$opened,$box.Asked); return $false
    }finally{ $box.Stop=$true; try{ [void]$busy.EndInvoke($h) }catch{}; $busy.Dispose() }
}

function Get-FileVersion([string]$Root){ $p=Join-Path $Root 'VERSION'; if(Test-Path -LiteralPath $p){ return ([IO.File]::ReadAllText($p)).Trim() }; return 'none' }
function Close-Yum([string]$When){
    # The same request the setup sends: YUMRAM closes itself, as with "Exit YUMRAM".
    if(-not @(Get-Yum).Count){ return $true }
    try{ $ev=[Threading.EventWaitHandle]::OpenExisting('Local\YUMRAM-V5-Quit'); [void]$ev.Set(); $ev.Dispose() }catch{ Say ('{0}: no close signal: {1}' -f $When,$_.Exception.Message) }
    $w=[Diagnostics.Stopwatch]::StartNew(); $ok=Wait-Until { @(Get-Yum).Count -eq 0 } 60; Say ('{0}: closed by itself: {1} after {2:N0} s' -f $When,$ok,$w.Elapsed.TotalSeconds); return $ok
}
function Say-Defender([string]$When){ try{ foreach($d in @(Get-MpThreatDetection -ErrorAction Stop)){ $n=(Get-MpThreat -ThreatID $d.ThreatID -ErrorAction SilentlyContinue).ThreatName; Say ('DEFENDER {0}: {1} at {2:HH:mm:ss}' -f $When,$n,$d.InitialDetectionTime) } }catch{ Say ('Defender''s list could not be read {0}' -f $When) } }

# ---------------------------------------------------------------- Scoop
function Invoke-Scoop([string[]]$Words,[int]$Seconds=600){
    # Hidden and with its text in a file: a console window under the pointer would close the help text.
    $n=[guid]::NewGuid().ToString('N').Substring(0,6); $o=Join-Path $Out "scoop-$n.out"; $e=Join-Path $Out "scoop-$n.err"
    $p=Start-Process powershell.exe -ArgumentList (@('-NoProfile','-ExecutionPolicy','Bypass','-File',('"{0}"' -f (Join-Path $env:USERPROFILE 'scoop\shims\scoop.ps1')))+$Words) -WindowStyle Hidden -RedirectStandardOutput $o -RedirectStandardError $e -PassThru; $null=$p.Handle
    $c=$(if($p.WaitForExit($Seconds*1000)){ [string]$p.ExitCode }else{ try{ $p.Kill() }catch{}; 'no end in time' })
    $t=@(@([IO.File]::ReadAllLines($o))+@([IO.File]::ReadAllLines($e)) | Where-Object { $_.Trim() }); Say ('scoop {0}: ended with {1}' -f ($Words -join ' '),$c); foreach($l in $t){ Say ('    {0}' -f $l) }
    return ,$t
}
function Set-Manifest([string]$Version){
    $f=Join-Path $env:USERPROFILE 'scoop\buckets\bmj\bucket\yumram.json'
    if($Version -eq '5.29.0'){ [IO.File]::WriteAllText($f,$script:Published); return }
    # Only on this machine: the manifest as our bucket will have it, with the new version, its zip on this machine and its checksum.
    $j=$script:Published | ConvertFrom-Json; $h=(Get-FileHash -LiteralPath $Zip -Algorithm SHA256).Hash.ToLowerInvariant()
    $t=$script:Published.Replace(('"version": "{0}"' -f $j.version),('"version": "{0}"' -f $Version)).Replace([string]$j.url,('http://localhost:18431/YUMRAM-{0}.zip' -f $Version)).Replace([string]$j.hash,$h)
    $k=$t | ConvertFrom-Json; if([string]$k.version -ne $Version -or [string]$k.hash -ne $h -or [string]$k.url -notmatch '^http://localhost'){ throw 'the manifest for the new version was not written' }
    [IO.File]::WriteAllText($f,$t)
}
function Get-Kept{
    # What a person would miss: the setting changed below, a file in quarantine, an undo record. Looked for where YUMRAM reads them.
    $c=$null; try{ $c=[IO.File]::ReadAllText((Join-Path $dir 'config.json')) | ConvertFrom-Json }catch{}
    return [pscustomobject]@{ Setting=($null -ne $c -and $c.PSObject.Properties['UpdateCheckEnabled'] -and -not [bool]$c.UpdateCheckEnabled); Quarantine=(Test-Path -LiteralPath (Join-Path $dir 'scan-quarantine\qa-file.txt')); Undo=(Test-Path -LiteralPath (Join-Path $dir 'uninstall-backups\qa-file.txt')) }
}
function Say-Kept([string]$When){ $k=Get-Kept; Say ('FACT {0}: setting still as chosen {1}; file in quarantine there {2}; undo record there {3}' -f $When,$k.Setting,$k.Quarantine,$k.Undo); return $k }
function Test-Scoop([bool]$Stuck){
    $id=$(if($Stuck){'SCOOP-STUCK'}else{'SCOOP-OPEN'}); Say ('---- {0}' -f $id); Move-Away
    if(Test-Path -LiteralPath (Join-Path $env:USERPROFILE 'scoop\apps\yumram')){ [void](Invoke-Scoop @('uninstall','yumram')) }
    $keep=Join-Path $env:USERPROFILE 'scoop\persist\yumram'; if(Test-Path -LiteralPath $keep){ Remove-Item -LiteralPath $keep -Recurse -Force }
    Set-Manifest '5.29.0'; [void](Invoke-Scoop @('install','bmj/yumram')); if((Get-FileVersion $dir) -ne '5.29.0'){ throw "${id}: 5.29.0 is not there after the installation" }
    # a first normal use, then a choice of the person and two files YUMRAM keeps
    Open-Old; Start-Sleep 40; if(-not (Close-Yum "$id first use")){ throw "${id}: 5.29.0 did not close after its first use" }
    $cf=Join-Path $dir 'config.json'; $c=[IO.File]::ReadAllText($cf) | ConvertFrom-Json; if($c.PSObject.Properties['UpdateCheckEnabled']){ $c.UpdateCheckEnabled=$false }else{ $c | Add-Member UpdateCheckEnabled $false }
    [IO.File]::WriteAllText($cf,($c | ConvertTo-Json -Depth 12),(New-Object Text.UTF8Encoding $false))
    foreach($d in 'scan-quarantine','uninstall-backups'){ [void][IO.Directory]::CreateDirectory((Join-Path $dir $d)); [IO.File]::WriteAllText((Join-Path $dir "$d\qa-file.txt"),'QA test file') }
    if($Stuck){ if(-not (Stop-Clock $id)){ throw "${id}: the clock never stopped, so there is no result" } }else{ Open-Old; Start-Sleep 40; Say ('{0}: the window clock runs: {1}' -f $id,(Test-ClockRuns)) }
    $k0=Say-Kept "$id before the update"; if(-not ($k0.Setting -and $k0.Quarantine -and $k0.Undo)){ throw "${id}: the three marks were not there before the update, so there is no result" }
    $old=@(Get-Yum); $n=@(Get-LogLines).Count; Save-Picture "$id-1-before"
    Set-Manifest $NewVersion; $said=Invoke-Scoop @('update','yumram'); Save-Picture "$id-2-after-scoop"
    $saw=[bool]@($said | Where-Object { $_ -match 'still running|Running process detected' }).Count; $v=Get-FileVersion $dir; $same=((@(Get-Yum) -join ',') -eq ($old -join ',') -and $old.Count -eq 1)
    Say ('FACT {0}: Scoop noticed the open YUMRAM: {1}; version in Scoop''s folder now: {2}; the same 5.29.0 is still open: {3}' -f $id,$saw,$v,$same)
    if($Stuck){ Say ('FACT {0}: the window clock still stood still after Scoop: {1}' -f $id,(Test-Stopped)) }
    [void](Say-Kept "$id right after Scoop")
    # what a person does next: starts YUMRAM again, the pointer isn't on YUMRAM any more
    Move-Away; Start-Sleep 20; Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir | Out-Null; Start-Sleep 30; $now=@(Get-Yum); Save-Picture "$id-3-started-again"
    Say ('FACT {0}: after starting YUMRAM again: {1} open; the 5.29.0 from before among them: {2}' -f $id,$now.Count,[bool]@($now | Where-Object { $_ -in $old }).Count)
    foreach($l in @(@(Get-LogLines) | Select-Object -Last 14)){ Say ('    log: {0}' -f $l) }
    $left=Join-Path $env:USERPROFILE 'scoop\apps\yumram\5.29.0\YUMRAM.log'; if(Test-Path -LiteralPath $left){ foreach($l in @(Get-Content -LiteralPath $left -Tail 6)){ Say ('    log in the old folder: {0}' -f $l) } }
    # closed and opened: this has to be the new version, with everything kept
    $closed=Close-Yum "$id after the update"; $k1=Say-Kept "$id 5.29.0 closed"; if(-not $closed){ foreach($i in Get-Yum){ Stop-Process -Id $i -Force -ErrorAction SilentlyContinue } }
    $n=@(Get-LogLines).Count; Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir | Out-Null; $up=Wait-Until { $null -ne (Get-Window) } 120; Start-Sleep 40; Save-Picture "$id-4-new-version"
    foreach($l in @(@(Get-LogLines) | Select-Object -Skip $n -First 25)){ Say ('    new log: {0}' -f $l) }
    $k2=Say-Kept "$id the new version is open"; $v=Get-FileVersion $dir; $fresh=@(Get-Yum | Where-Object { $_ -notin $old }).Count
    if($saw){ Say ('FACT {0}: Scoop did not update because YUMRAM was open' -f $id) }
    else{ Result "$id the new version opens after 5.29.0 was closed" ($up -and $fresh -eq 1 -and $v -eq $NewVersion) ('window {0}; new processes {1}; version {2}' -f $up,$fresh,$v) }
    Result "$id nothing the person had is lost" ($k2.Setting -and $k2.Quarantine -and $k2.Undo) ('setting {0}, quarantine {1}, undo record {2}' -f $k2.Setting,$k2.Quarantine,$k2.Undo)
    Result "$id 5.29.0 closes when asked, once the pointer is away" $closed 'after the update by Scoop'
    [void](Close-Yum "$id end"); foreach($i in Get-Yum){ Stop-Process -Id $i -Force -ErrorAction SilentlyContinue }; Start-Sleep 4
}

try{
    Say ('Machine: {0}; case {1}; new version {2}' -f (Get-CimInstance Win32_OperatingSystem).Caption,$Case,$NewVersion)
    if($Case -eq 'Scoop'){
        $dir=Join-Path $env:USERPROFILE 'scoop\apps\yumram\current'
        $web=Start-Job -ArgumentList $Zip { param($Zip) $l=New-Object Net.HttpListener; $l.Prefixes.Add('http://localhost:18431/'); $l.Start(); $b=[IO.File]::ReadAllBytes($Zip)
            while($true){ $c=$l.GetContext(); try{ $c.Response.ContentType='application/zip'; $c.Response.ContentLength64=$b.Length; if($c.Request.HttpMethod -ne 'HEAD'){ $c.Response.OutputStream.Write($b,0,$b.Length) }; $c.Response.Close() }catch{} } }
        [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
        $i=Join-Path $Out 'scoop-install.ps1'; Invoke-WebRequest 'https://raw.githubusercontent.com/ScoopInstaller/Install/master/install.ps1' -OutFile $i -UseBasicParsing
        $e=$ErrorActionPreference; $ErrorActionPreference='Continue'; foreach($l in @(powershell.exe -NoProfile -ExecutionPolicy Bypass -File $i -RunAsAdmin 2>&1)){ Say ('    {0}' -f $l) }; $ErrorActionPreference=$e
        [void](Invoke-Scoop @('config','last_update',(Get-Date).ToString('o')))
        [void](Invoke-Scoop @('bucket','add','bmj','https://github.com/bmjsoftware/scoop-bucket'))
        $script:Published=[IO.File]::ReadAllText((Join-Path $env:USERPROFILE 'scoop\buckets\bmj\bucket\yumram.json')); $pv=[string]($script:Published | ConvertFrom-Json).version; if($pv -ne '5.29.0'){ throw "our Scoop bucket holds $pv, not 5.29.0" }
        Test-Scoop $false; Test-Scoop $true; $want=6
    }else{
        $want=3; $o=Join-Path $Out 'pub'; $e=$ErrorActionPreference; $ErrorActionPreference='Continue'; $m=@(gh release download v5.29.0 --repo $env:GITHUB_REPOSITORY --dir $o --pattern 'YUMRAM-Setup-5.29.0.exe' 2>&1); $ErrorActionPreference=$e; if($LASTEXITCODE){ throw ($m -join ' ') }
        $s=Join-Path $o 'YUMRAM-Setup-5.29.0.exe'; if((Get-FileHash -LiteralPath $s -Algorithm SHA256).Hash -ne '0ca3f97e2d3fe31061b8e1c8776f303a471ce96166ae3f4c3df342ad63b25c88'){ throw 'Not the published 5.29.0.' }
        Move-Away; $p=Start-Process -FilePath $s -ArgumentList '/S','/NoLaunch' -PassThru; $null=$p.Handle; if(-not $p.WaitForExit(240000) -or $p.ExitCode){ throw '5.29.0 did not install' }
        Open-Old; Start-Sleep 40; if(-not (Close-Yum 'first use')){ throw '5.29.0 did not close after its first use' }
        if(-not (Stop-Clock 'UPDATER')){ throw 'the clock never stopped, so there is no result' }
        $old=@(Get-Yum); if($old.Count -ne 1){ throw 'not exactly one YUMRAM is open' }; $n=@(Get-LogLines).Count; Save-Picture 'UPDATER-1-before'
        $st=Join-Path $env:TEMP ('YUMRAM-update-{0}-{1}\staging' -f $NewVersion,[guid]::NewGuid().ToString('N').Substring(0,12)); [IO.Compression.ZipFile]::ExtractToDirectory($Zip,$st)
        if(-not (Test-Path -LiteralPath (Join-Path $st 'App\YUMRAM.ps1'))){ $st=@(Get-ChildItem -LiteralPath $st -Directory)[0].FullName }
        $w=[Diagnostics.Stopwatch]::StartNew(); $u=Start-Process -FilePath (Join-Path $st 'YUMRAM.exe') -ArgumentList '--apply-update',('"{0}"' -f $st),'--target',('"{0}"' -f $dir),'--wait-pid',([string]$old[0]) -WorkingDirectory $st -PassThru; $null=$u.Handle
        $c=$(if($u.WaitForExit(180000)){ [string]$u.ExitCode }else{ 'no end within 3 minutes' }); $sec=$w.Elapsed.TotalSeconds
        $up=Wait-Until { @(Get-Yum | Where-Object { $_ -notin $old }).Count -eq 1 -and $null -ne (Get-Window) } 120; Start-Sleep 30; Save-Picture 'UPDATER-2-after'; Move-Away
        foreach($l in @(@(Get-LogLines) | Select-Object -Skip $n -First 40)){ Say ('    log: {0}' -f $l) }
        $ended=[bool]@(Get-LogLines | Select-Object -Skip $n | Where-Object { $_ -match 'was still running after' }).Count
        Result 'UPDATER the update goes through although 5.29.0 stands still' ($c -eq '0' -and (Get-FileVersion $dir) -eq $NewVersion) ('ended with {0} after {1:N0} s; version there {2}; the updater had to end 5.29.0: {3}' -f $c,$sec,(Get-FileVersion $dir),$ended)
        Result 'UPDATER 5.29.0 is gone and the new version is open' ($up -and -not @(Get-Yum | Where-Object { $_ -in $old }).Count) ('open now: {0}' -f @(Get-Yum).Count)
        Result 'UPDATER the window clock of the new version runs' (Test-ClockRuns) 'the pointer is away'
    }
}catch{ $script:Bad++; $want=$(if($Case -eq 'Scoop'){6}else{3}); Say ('NO RESULT: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); Save-Picture 'no-result' }
finally{ Say-Defender 'at the end'; foreach($i in Get-Yum){ Stop-Process -Id $i -Force -ErrorAction SilentlyContinue }; Get-Job | Remove-Job -Force -ErrorAction SilentlyContinue }
Say ('SUMMARY {0}: {1} of {2} checks ran, {3} not passed' -f $Case,$script:Ran,$want,$script:Bad)
if($script:Bad -or $script:Ran -ne $want){ exit 1 }; exit 0
