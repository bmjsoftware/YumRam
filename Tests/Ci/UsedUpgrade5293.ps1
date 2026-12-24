#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (D-041 c): one full start from a USED 5.29.0 with everything it left behind, not from a clean machine.
# GitHub's machines ONLY: it installs, starts and closes YUMRAM.
#   1. The PUBLISHED 5.29.0 is installed and used with its OWN code: settings, a file in quarantine, an app on "Start later",
#      a Windows setting turned off, a held app update, a known problem, a game session, freed-memory totals, a note about a
#      paused program that is gone, an old update folder. Then it is started and stays open.
#   2. The new setup runs over it. YUMRAM must be open again by itself, as the new version, with no error of its own.
#   3. The NEW code must still find, and be able to undo, everything from step 1 (U1-U11).
#   4. The same start once more with every one of those files cut off in the middle (U12), the quarantine list too (U13).
# -Step seed / check / damaged are the parts that run inside the installed YUMRAM's own code; the main part calls them.
# -Step normal makes a normal Windows account and runs all of it as that account. Only there can YUMRAM open an app of "Start
# later" (U14): the desktop of GitHub's machines runs as administrator, and with that YUMRAM opens nothing for you.
param([string]$Repo='',[Parameter(Mandatory=$true)][string]$Out,[ValidateSet('all','normal','seed','check','damaged')][string]$Step='all',[string]$Installed='',[string]$OldSetup='',[string]$NewSetup='',[string]$NewVersion='',[int]$OpenSeconds=40)   # -OpenSeconds: how long 5.29.0 is open before the setup (Q-131)
$ErrorActionPreference='Stop'
if(-not $env:GITHUB_ACTIONS){ throw 'This test runs only on GitHub''s machines.' }
$run='Software\Microsoft\Windows\CurrentVersion\Run'; $approved='Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'; $appName='UsedTestApp'
$note=Join-Path $Out 'docs\note.txt'; $facts=Join-Path $Out 'facts.json'; $qCopy=Join-Path $Out 'quarantine-copy'
$isAdmin=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$o=New-Object Collections.Generic.List[object]
function Add([string]$Id,[scriptblock]$What){ try{ $r=@(& $What); $o.Add(@{Id=$Id;Pass=[bool]$r[0];Detail=[string]$r[1]}) }catch{ $o.Add(@{Id=$Id;Pass=$false;Detail=('error: '+$_.Exception.Message)}) } }
function Set-Half([string]$File){ $b=[IO.File]::ReadAllBytes($File); [IO.File]::WriteAllBytes($File,[byte[]]$b[0..([int]($b.Length/2)-1)]) }

function Get-ApprovedText{ $k=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($approved); if($null -eq $k){ return 'none' }; try{ $v=$k.GetValue($appName,$null); if($null -eq $v){ return 'none' }; return [Convert]::ToBase64String([byte[]]$v) }finally{ $k.Close() } }
function Get-TweakText($Tweak){ (@($Tweak.Values) | ForEach-Object { $k=Get-YumBloatRegistryKey -Scope $Tweak.Scope -Path $_.Path; $v='none'; if($null -ne $k){ try{ $x=$k.GetValue($_.Name,$null); if($null -ne $x){ $v=[string]$x } }finally{ $k.Close() } }; '{0}={1}' -f $_.Name,$v }) -join ';' }
function Get-OwnStart{ $k=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($run); try{ return (@($k.GetValueNames() | Where-Object { [string]$k.GetValue($_) -match 'Programs\\YUMRAM\\' } | ForEach-Object { '{0}={1}' -f $_,$k.GetValue($_) }) -join ';') }finally{ $k.Close() } }
function Get-TestTweak{ @($script:YumBloatTweaks | Where-Object { $_.Id -eq 'StartSuggestions' })[0] }
function Get-TestProblem{ New-YumHealthItem 'Battery' 'Battery is worn: 61% left' 'Warning' 'Made up for this test.' }

# ---------------------------------------------------------------- inside the installed 5.29.0: use it
if($Step -eq 'seed'){
    . (Join-Path $Installed 'App\Bootstrap.ps1'); Initialize-YumConfig
    $f=[ordered]@{}; $bad=@()
    $r=Set-YumElevationChoice -Mode 'Never' -StartWithWindows $true; if(-not $r.Success){ $bad+="start with Windows: $($r.Message)" }; $f.OwnStart=Get-OwnStart
    # The goal as the main window saves it: MemoryGoalAuto off, or YUMRAM works the goal out from the RAM again.
    foreach($x in @(@('MemoryGoalAuto',$false),@('MinimumAvailableGB',7.5),@('CleanupTargetAvailableGB',7.5),@('CpuCareLevel','Gentle'))){ Update-YumConfigValue -Name $x[0] -Value $x[1] }
    New-Item -ItemType Directory -Path (Split-Path $note) -Force | Out-Null; [IO.File]::WriteAllText($note,'A harmless note, put in quarantine by hand.')
    $f.NoteHash=(Get-FileHash -LiteralPath $note -Algorithm SHA256).Hash
    $r=Move-YumToQuarantine -Path $note -Threat 'Test'; if(-not $r.Success -or (Test-Path -LiteralPath $note)){ $bad+="quarantine: $($r.Message)" }
    $app=@(Get-YumStartupApps | Where-Object { $_.Name -eq $appName })
    if($app.Count -ne 1){ $bad+="startup app found $($app.Count) times" }else{ $r=Set-YumStartupDelay -App $app[0] -On $true -Seconds 60; if(-not $r.Success){ $bad+="start later: $($r.Reason)" } }
    $f.ApprovedDelayed=Get-ApprovedText
    # "Start later" apps are opened once per sign-in, and today's turn is over, as on a PC in use. On GitHub's machines the desktop runs
    # as administrator: there YUMRAM opens nothing for you and gives the app back to Windows. The opening itself is U14.
    $signIn=Get-YumSignInTime; if($null -eq $signIn){ $bad+='no sign-in time' }else{ [IO.File]::WriteAllText((Join-Path $Installed 'delayed-start-session.txt'),([datetime]$signIn).ToUniversalTime().ToString('o')) }
    $t=Get-TestTweak; $f.TweakBefore=Get-TweakText $t; $r=Set-YumBloatTweak -Tweak $t; if(-not $r.Success){ $bad+="windows setting: $($r.Reason)" }; $f.TweakAfter=Get-TweakText $t
    Set-YumAppHold -Id 'Used.Test' -Source 'winget' -Mode 'Always' -Name 'Used Test'
    Set-YumHealthKnown -Item (Get-TestProblem)
    Start-YumGameSession -Snapshot ([pscustomobject]@{Game=[pscustomobject]@{ProcessName='UsedTestGame';ProcessId=4};Memory=[pscustomobject]@{AvailableGB=8.0;TotalGB=16.0}}) -Name 'UsedTestGame' -Now ((Get-Date).AddMinutes(-20)); Stop-YumGameSession
    [IO.File]::WriteAllText((Join-Path $Installed 'stats.json'),'{"Day":"2026-12-20","TodayGB":1.5,"TodayRuns":2,"TotalGB":42.5,"TotalRuns":30,"BestGB":3.25,"Since":"2026-11-01"}')
    [IO.File]::WriteAllText((Join-Path $Installed 'ransom-paused.txt'),"999999|638000000000000000|0|||is still paused|acted like ransomware|C:\nowhere\a.txt|C:\nowhere\gone.exe`r`n")
    $f.QFolder=[string](Get-YumClamAvPaths).Quarantine
    $f.Bad=$bad -join ' | '; [IO.File]::WriteAllText($facts,($f | ConvertTo-Json)); exit 0
}

# ---------------------------------------------------------------- inside the new version: is all of it still there, and can it be undone
if($Step -eq 'check'){
    . (Join-Path $Installed 'App\Bootstrap.ps1'); Initialize-YumConfig
    $f=[IO.File]::ReadAllText($facts) | ConvertFrom-Json
    Add 'U3 settings kept' { $c=$script:Yum.Config; ([double]$c['MinimumAvailableGB'] -eq 7.5 -and [bool]$c['StartWithWindows'] -and (Get-OwnStart) -eq $f.OwnStart -and [string]$c['CpuCareLevel'] -eq 'Gentle' -and [string]$c['ElevationMode'] -eq 'Never'); ('goal {0}, CPU care {1}, administrator choice {2}, starts with Windows as before {3}' -f $c['MinimumAvailableGB'],$c['CpuCareLevel'],$c['ElevationMode'],((Get-OwnStart) -eq $f.OwnStart)) }
    Add 'U4 quarantine: listed, and put back whole' { $q=@(Get-YumQuarantine | Where-Object { [string]$_.Original -eq $note }); $m='not listed'; $h=''; if($q.Count -eq 1){ $m=[string](Restore-YumFromQuarantine -Id $q[0].Id).Message; if(Test-Path -LiteralPath $note){ $h=(Get-FileHash -LiteralPath $note -Algorithm SHA256).Hash } }; ($q.Count -eq 1 -and $h -eq $f.NoteHash); ('listed {0}; {1}; same content {2}' -f $q.Count,$m,($h -eq $f.NoteHash)) }
    Add 'U5 Start later: still listed, and back exactly as Windows had it' { $d=@(Get-YumDelayedStarts | Where-Object { [string]$_.Key -like "*|$appName" }); $r='not listed'; if($d.Count -eq 1){ $a=@(Get-YumStartupApps | Where-Object { $_.Name -eq $appName }); $r=[string](Set-YumStartupDelay -App $a[0] -On $false).Reason }; $now=Get-ApprovedText; ($d.Count -eq 1 -and $now -eq $f.ApprovedBefore -and @(Get-YumDelayedStarts).Count -eq 0); ('listed {0}; {1}; Windows'' own value as before {2}' -f $d.Count,$r,($now -eq $f.ApprovedBefore)) }
    Add 'U6 Windows setting: still off, and put back' { $t=Get-TestTweak; $still=((Get-TweakText $t) -eq $f.TweakAfter); $r=Set-YumBloatTweak -Tweak $t -Undo; $now=Get-TweakText $t; ($still -and $r.Success -and $now -eq $f.TweakBefore); ('still off {0}; {1}; before "{2}", now "{3}"' -f $still,$r.Reason,$f.TweakBefore,$now) }
    Add 'U7 held app update kept' { $h=@(Get-YumAppHolds | Where-Object { [string]$_.Id -eq 'Used.Test' }); ($h.Count -eq 1 -and [string]$h[0].Mode -eq 'Always'); ('held {0}' -f $h.Count) }
    Add 'U8 known problem kept' { $i=Get-TestProblem; [void](Set-YumHealthKnownStates -Items @($i)); ([bool]$i.Known); ('shown as {0}' -f $i.StateText) }
    Add 'U9 game session kept' { $s=Get-YumLastGameSession; ($null -ne $s -and [string]$s.Name -eq 'UsedTestGame' -and [double]$s.Minutes -ge 19); $(if($null -eq $s){'none'}else{'{0}, {1} minutes' -f $s.Name,$s.Minutes}) }
    Add 'U10 freed-memory total kept' { $s=[IO.File]::ReadAllText((Join-Path $Installed 'stats.json')) | ConvertFrom-Json; ([double]$s.TotalGB -ge 42.5 -and [string]$s.Since -eq '2026-11-01'); ('{0} GB since {1}' -f $s.TotalGB,$s.Since) }
    [IO.File]::WriteAllText((Join-Path $Out 'check.json'),(ConvertTo-Json -InputObject $o.ToArray() -Depth 3)); exit 0
}

# ---------------------------------------------------------------- inside the new version: 5.29.0's quarantine with a list cut off in the middle
if($Step -eq 'damaged'){
    . (Join-Path $Installed 'App\Bootstrap.ps1'); Initialize-YumConfig
    $f=[IO.File]::ReadAllText($facts) | ConvertFrom-Json; $q=[string]$f.QFolder
    function Set-Old([switch]$BothCut){ foreach($x in [IO.Directory]::GetFiles($q)){ [IO.File]::Delete($x) }; foreach($x in [IO.Directory]::GetFiles($qCopy)){ [IO.File]::Copy($x,(Join-Path $q ([IO.Path]::GetFileName($x)))) }; Set-Half (Join-Path $q 'index.json'); if($BothCut){ Set-Half (Join-Path $q 'index.json.bak') } }
    Add 'one' { if([IO.File]::Exists($note)){ [IO.File]::Delete($note) }; Set-Old; $l=@(Get-YumQuarantine); $m='not listed'; $h=''; if($l.Count -eq 1 -and [string]$l[0].Original -eq $note){ $m=[string](Restore-YumFromQuarantine -Id $l[0].Id).Message; if([IO.File]::Exists($note)){ $h=(Get-FileHash -LiteralPath $note -Algorithm SHA256).Hash } }; ($h -eq $f.NoteHash); ('list damaged, its copy whole: listed {0}, put back whole {1} ({2})' -f $l.Count,($h -eq $f.NoteHash),$m) }
    # Nothing is lost either way: YUMRAM puts the file back whole (beside the one that is there, under a name of its own), or, where
    # it can't find out where the file was, it keeps it and says so.
    Add 'two' { Set-Old -BothCut; $l=@(Get-YumQuarantine); $h=''; $can=''; $back=''; $bh=''
        if($l.Count -eq 1){ $h=[string]$l[0].Sha256; $can=[string](Restore-YumFromQuarantine -Id $l[0].Id).Message; if($can -match '^Put back: (.+?)\s*$'){ $back=$Matches[1]; if([IO.File]::Exists($back)){ $bh=(Get-FileHash -LiteralPath $back -Algorithm SHA256).Hash; if($back -ne $note){ [IO.File]::Delete($back) } } } }
        $there=@([IO.Directory]::GetFiles($q,'*.quarantine')).Count
        ($l.Count -eq 1 -and $h -eq $f.NoteHash -and (($back -and $bh -eq $f.NoteHash) -or (-not $back -and $there -eq 1 -and $can -match 'not known')))
        ('list and copy damaged: listed {0}, content whole {1}; put back says "{2}"; the file put back is whole {3}; still kept by YUMRAM {4}' -f $l.Count,($h -eq $f.NoteHash),$can,$(if($back){ $bh -eq $f.NoteHash }else{ 'nothing was put back' }),($there -eq 1)) }
    Set-Old -BothCut   # the next start finds it like this
    [IO.File]::WriteAllText((Join-Path $Out 'damaged.json'),(ConvertTo-Json -InputObject $o.ToArray() -Depth 3)); exit 0
}

# ---------------------------------------------------------------- main
if($Repo){ $Repo=(Resolve-Path -LiteralPath $Repo).Path }
if(Test-Path -LiteralPath $Out){ Remove-Item -LiteralPath $Out -Recurse -Force }
New-Item -ItemType Directory -Path $Out | Out-Null
$script:Results=New-Object System.Collections.Generic.List[object]; $script:LogFile=Join-Path $Out 'used-upgrade-5293.txt'
function Say([string]$t){ $l=('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'),$t); Write-Host $l; Add-Content -LiteralPath $script:LogFile -Value $l }
function Result([string]$Id,[bool]$Pass,[string]$Detail){ $script:Results.Add([pscustomobject]@{Id=$Id;Pass=$Pass}); Say ('{0} {1}: {2}' -f $(if($Pass){'PASS'}else{'FAIL'}),$Id,$Detail) }
# D-052: which exact files Defender saw here and what it said about them. It only writes this down; it changes nothing and fails nothing.
$script:DefenderFrom=Get-Date
function Get-Sum([string]$File){ try{ return (Get-FileHash -LiteralPath $File -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant() }catch{ return ('not readable: '+$_.Exception.Message) } }
function Say-Defender([string]$When,[string[]]$Files=@()){
    try{ $q=Get-MpComputerStatus -ErrorAction Stop; Say ('DEFENDER {0}: definitions {1} ({2}); real-time {3}' -f $When,$q.AntivirusSignatureVersion,$q.AntivirusSignatureLastUpdated,$q.RealTimeProtectionEnabled) }catch{ Say ('DEFENDER {0}: state not readable: {1}' -f $When,$_.Exception.Message) }
    foreach($x in $Files){ Say ('DEFENDER {0}: {1} SHA-256 {2}' -f $When,(Split-Path $x -Leaf),(Get-Sum $x)) }
    try{ $hits=@(Get-MpThreatDetection -ErrorAction Stop | Where-Object { $_.InitialDetectionTime -ge $script:DefenderFrom.AddSeconds(-2) }) }catch{ Say ('DEFENDER {0}: its findings are not readable for this account: {1}' -f $When,$_.Exception.Message); return }
    Say ('DEFENDER {0}: findings since the test began: {1}' -f $When,$hits.Count)
    foreach($h in $hits){
        $name='ThreatID '+$h.ThreatID; try{ $name=[string](Get-MpThreat -ThreatID $h.ThreatID -ErrorAction Stop).ThreatName }catch{}
        foreach($r in @($h.Resources)){ $path=(([string]$r) -replace '^[a-z]+:_','') -replace '->.*$',''; Say ('DEFENDER {0}: {1} at {2:HH:mm:ss}, {3}, SHA-256 {4}' -f $When,$name,$h.InitialDetectionTime,$r,(Get-Sum $path)) }
    }
}
function Invoke-Native([scriptblock]$Call){ $e=$ErrorActionPreference; $ErrorActionPreference='Continue'; try{ return @(& $Call 2>&1 | ForEach-Object { [string]$_ }) }finally{ $ErrorActionPreference=$e } }
function Invoke-Build([string]$Src,[string]$Dir){ $o=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Src 'Tools\Build-Release.ps1') -OutDir $Dir }; if($LASTEXITCODE){ throw ('Build failed: {0}' -f (($o | Select-Object -Last 5) -join ' | ')) } }
function Get-Yum{ @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { [string]$_.CommandLine -like "*$dir\App\YUMRAM.ps1*" } | ForEach-Object { [int]$_.ProcessId }) }
function Wait-Until([scriptblock]$What,[int]$Seconds){ $w=[Diagnostics.Stopwatch]::StartNew(); while($w.Elapsed.TotalSeconds -lt $Seconds){ if(& $What){ return $true }; Start-Sleep -Milliseconds 500 }; return $false }
function Test-Window{ foreach($i in Get-Yum){ $p=Get-Process -Id $i -ErrorAction SilentlyContinue; if($p -and $p.MainWindowHandle -ne [IntPtr]::Zero -and $p.Responding){ return $true } }; return $false }
function Get-LogLines{ $p=Join-Path $dir 'YUMRAM.log'; if(-not (Test-Path -LiteralPath $p)){ return @() }; $s=New-Object IO.StreamReader((New-Object IO.FileStream($p,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]'ReadWrite,Delete'))); try{ return @($s.ReadToEnd() -split "`r?`n" | Where-Object { $_ }) }finally{ $s.Dispose() } }
function Save-Picture([string]$Name){ try{ Add-Type -AssemblyName System.Windows.Forms,System.Drawing; $b=[Windows.Forms.Screen]::PrimaryScreen.Bounds; $bmp=New-Object Drawing.Bitmap $b.Width,$b.Height; $g=[Drawing.Graphics]::FromImage($bmp); $g.CopyFromScreen($b.Location,[Drawing.Point]::Empty,$b.Size); $bmp.Save((Join-Path $Out "$Name.png")); $g.Dispose(); $bmp.Dispose() }catch{ Say ('No picture: {0}' -f $_.Exception.Message) } }
# A mistake in YUMRAM's own code, as PowerShell words it. Other lines with "failed" are printed for the reader, not counted.
$codeError='is not recognized as the name|cannot be found on this object|has not been set|null-valued expression|Cannot bind (argument|parameter)|Cannot convert|Cannot index into|Exception calling|Unhandled|Cannot find an overload|Method invocation failed'
function Show-NewLines([int]$From){ $l=@(Get-LogLines | Select-Object -Skip $From); $e=@($l | Where-Object { $_ -match $codeError -and $_ -notmatch 'the desktop itself runs as administrator' });   # that one is YUMRAM's own refusal, see the seed part
    foreach($x in @($l | Where-Object { $_ -match '(?i)\berror\b|failed|could not' } | Select-Object -First 40)){ Say ('  log: {0}' -f $x) }; return ,$e }
function Invoke-Inside([string]$What){ $o=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -Step $What -Installed $dir -Out $Out }; if($LASTEXITCODE){ throw ('{0}: {1}' -f $What,(($o | Select-Object -Last 6) -join ' | ')) } }

$dir=Join-Path $env:LOCALAPPDATA 'Programs\YUMRAM'
Say ('Machine: {0}; YUMRAM runs here {1}' -f [Environment]::OSVersion.VersionString,$(if($isAdmin){'as administrator'}else{'as a normal account'}))
if(-not $OldSetup){
# The published 5.29.0: built from its tag and compared with the published checksum; only if it differs is the file downloaded.
$want='0ca3f97e2d3fe31061b8e1c8776f303a471ce96166ae3f4c3df342ad63b25c88'; $src=Join-Path $Out 'src-old'
$o=Invoke-Native { git -C $Repo worktree add --detach $src v5.29.0 }; if($LASTEXITCODE){ throw ($o -join ' ') }
Invoke-Build $src (Join-Path $Out 'old'); $OldSetup=Join-Path $Out 'old\YUMRAM-Setup-5.29.0.exe'
if((Get-FileHash -LiteralPath $OldSetup -Algorithm SHA256).Hash -ne $want){
    Say 'The tag build differs from the published 5.29.0 here; downloading the published setup.'
    $o=Invoke-Native { gh release download v5.29.0 --repo bmjsoftware/YumRam --dir (Join-Path $Out 'pub') --pattern 'YUMRAM-Setup-5.29.0.exe' }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $OldSetup=Join-Path $Out 'pub\YUMRAM-Setup-5.29.0.exe'; if((Get-FileHash -LiteralPath $OldSetup -Algorithm SHA256).Hash -ne $want){ throw 'Not the published 5.29.0.' }
}
Say '5.29.0 is the published setup (checksum compared).'
Invoke-Build $Repo (Join-Path $Out 'new'); $NewVersion=([IO.File]::ReadAllText((Join-Path $Repo 'VERSION'))).Trim(); $NewSetup=Join-Path $Out "new\YUMRAM-Setup-$NewVersion.exe"
}
$ver=$NewVersion

if($Step -eq 'normal'){
    # A made-up normal account (after RealtimeRun5293). Its password is made here, used once and never written down.
    $name='yumused'+(Get-Random -Minimum 1000 -Maximum 9999); $rng=New-Object Security.Cryptography.RNGCryptoServiceProvider; $b=New-Object byte[] 24; $rng.GetBytes($b); $rng.Dispose()
    $sec=New-Object Security.SecureString; foreach($x in $b){ $sec.AppendChar([char](35+($x % 90))) }; foreach($c in [char[]]'Aa1!'){ $sec.AppendChar($c) }; $sec.MakeReadOnly(); $b=$null
    New-LocalUser -Name $name -Password $sec -PasswordNeverExpires -AccountNeverExpires -UserMayNotChangePassword | Out-Null
    try{ Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $name -ErrorAction Stop }catch{}   # Users (normally automatic)
    $share=Join-Path $env:SystemDrive ('yumused-'+[guid]::NewGuid().ToString('N').Substring(0,8)); New-Item -ItemType Directory -Path $share | Out-Null
    $r=Invoke-Native { icacls.exe $share /grant ('{0}:(OI)(CI)M' -f $name) }; if($LASTEXITCODE){ throw ($r -join ' ') }
    foreach($x in $PSCommandPath,$OldSetup,$NewSetup){ Copy-Item -LiteralPath $x -Destination $share }
    $go=Join-Path $share 'go.ps1'
    $goText=('$env:GITHUB_ACTIONS="true"; Set-Location $PSScriptRoot'+"`r`n"+'try{{ & (Join-Path $PSScriptRoot "{0}") -Out (Join-Path $PSScriptRoot "run") -OldSetup (Join-Path $PSScriptRoot "{1}") -NewSetup (Join-Path $PSScriptRoot "{2}") -NewVersion "{3}" -OpenSeconds {4} *> (Join-Path $PSScriptRoot "words.txt") }}catch{{ [IO.File]::WriteAllText((Join-Path $PSScriptRoot "stopped.txt"),($_ | Out-String)); exit 1 }}'+"`r`n"+'exit $LASTEXITCODE') -f (Split-Path $PSCommandPath -Leaf),(Split-Path $OldSetup -Leaf),(Split-Path $NewSetup -Leaf),$NewVersion,$OpenSeconds
    [IO.File]::WriteAllText($go,$goText,(New-Object Text.UTF8Encoding $true))
    $p=Start-Process powershell.exe -Credential (New-Object Management.Automation.PSCredential(".\$name",$sec)) -LoadUserProfile -WorkingDirectory $share -PassThru -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',('"{0}"' -f $go)
    $null=$p.Handle; $end=$p.WaitForExit(1500000); $code=$(if($end){ $p.ExitCode }else{ 'no end within 25 minutes' })
    foreach($w in 'words.txt','stopped.txt'){ $w=Join-Path $share $w; if(Test-Path -LiteralPath $w){ foreach($l in Get-Content -LiteralPath $w){ Write-Host $l } } }
    foreach($x in 'used-upgrade-5293.txt','YUMRAM.log','*.png'){ Copy-Item -Path (Join-Path $share "run\$x") -Destination $Out -Force -ErrorAction SilentlyContinue }
    if(-not $end){ try{ $p.Kill() }catch{} }; Write-Host ('The run as a normal account ended with: {0}' -f $code)
    Say-Defender 'after the run as a normal account' @($OldSetup,$NewSetup)
    if([string]$code -ne '0'){ exit 1 }; exit 0
}
if(-not $isAdmin){
    # This account's own desktop program, as after signing in: YUMRAM takes the sign-in time from it.
    Start-Process (Join-Path $env:windir 'explorer.exe') | Out-Null
    if(-not (Wait-Until { @(Get-Process -Name explorer -ErrorAction SilentlyContinue | Where-Object { try{ $null -ne $_.StartTime }catch{ $false } }).Count -gt 0 } 60)){ throw 'no desktop program of this account, so no sign-in time' }
    Start-Sleep 5
}

# An app that starts with Windows, with a value of Windows' own that has to come back byte for byte.
# Each time it is opened it writes down who opened it, with which rights and with which words after its name.
$app=Join-Path $Out 'app\usedtestapp.exe'; $opened=Join-Path $Out 'app\opened.txt'; New-Item -ItemType Directory -Path (Split-Path $app) | Out-Null
Add-Type -OutputType WindowsApplication -OutputAssembly $app -TypeDefinition 'using System; using System.IO; using System.Security.Principal; class UsedTestApp { static void Main(string[] a) { var i = WindowsIdentity.GetCurrent(); File.AppendAllText(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "opened.txt"), i.Name + "|" + new WindowsPrincipal(i).IsInRole(WindowsBuiltInRole.Administrator) + "|" + string.Join(" ", a) + "\r\n"); } }'
$k=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($run); $k.SetValue($appName,('"{0}" /upn' -f $app)); $k.Close()
$k=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($approved); $k.SetValue($appName,[byte[]](2,0,0,0,17,34,51,68,85,102,119,1),[Microsoft.Win32.RegistryValueKind]::Binary); $k.Close(); $before=Get-ApprovedText

$p=Start-Process -FilePath $OldSetup -ArgumentList '/S','/NoLaunch' -PassThru; $null=$p.Handle; if(-not $p.WaitForExit(240000) -or $p.ExitCode){ Say-Defender '5.29.0 did not install' @($OldSetup); throw '5.29.0 did not install' }
Invoke-Inside 'seed'
$f=[IO.File]::ReadAllText($facts) | ConvertFrom-Json; if($f.Bad){ throw ('5.29.0 could not be used as planned: {0}' -f $f.Bad) }
$f | Add-Member -NotePropertyName ApprovedBefore -NotePropertyValue $before; [IO.File]::WriteAllText($facts,($f | ConvertTo-Json))
if($f.ApprovedDelayed -eq $before -or $f.TweakAfter -eq $f.TweakBefore -or -not $f.OwnStart){ throw 'The changes of 5.29.0 did not reach Windows, so undoing them would prove nothing.' }
$oldTemp=Join-Path ([IO.Path]::GetFullPath($env:TEMP)) 'YUMRAM-update-5.29.0-0123456789ab'; New-Item -ItemType Directory -Path $oldTemp -Force | Out-Null; [IO.File]::WriteAllText((Join-Path $oldTemp 'left.txt'),'left'); (Get-Item -LiteralPath $oldTemp).LastWriteTime=(Get-Date).AddDays(-10)
Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir | Out-Null
Say-Defender '5.29.0 started' @($OldSetup,(Join-Path $dir 'YUMRAM.exe'))
if(-not (Wait-Until { Test-Window } 120)){ Say-Defender '5.29.0 did not open'; throw '5.29.0 did not open' }; Start-Sleep $OpenSeconds; Save-Picture '1-used-5.29.0'
$old=@(Get-Yum); $from=@(Get-LogLines).Count; Say ('5.29.0 is used and open (process {0}, {1} log lines). Files it left: {2}' -f ($old -join ','),$from,((Get-ChildItem -LiteralPath $dir -File | ForEach-Object Name) -join ', '))

# 5.29.0 hears "please close" only while its window's clock runs; an open help text stops that clock (Q-021). Its guard line shows it ran.
$beat=@(@(Get-LogLines) | Select-Object -Last 20 | Where-Object { $_ -match 'Ransomware guard on' }).Count; Say ('5.29.0 before the setup: guard line among its last 20 log lines: {0} (0 = its window clock may stand still, Q-021)' -f $beat)
$asked=Get-Date; $n0=@(Get-LogLines).Count
$p=Start-Process -FilePath $NewSetup -ArgumentList '/S','/NoLaunch' -PassThru; $null=$p.Handle; $c=$(if($p.WaitForExit(240000)){ [string]$p.ExitCode }else{ 'no end within 4 minutes' })
if($c -ne '0'){
    # Q-131: why did 5.29.0 stay open? "Asked to close" there = it heard the setup but didn't finish. Not there, but other lines after
    # the start = the signal didn't arrive. No line at all after the start = its window clock stood still.
    Save-Picture '1b-setup-gave-up'; $all=@(Get-LogLines); $since=@($all | Select-Object -Skip $n0)
    Say ('Q-131: the setup started at {0:HH:mm:ss} and gave up at {1:HH:mm:ss}; 5.29.0 had been open for {2} seconds or more; log lines since: {3}; "Asked to close by YUMRAM.exe" among them: {4}' -f $asked,(Get-Date),$OpenSeconds,$since.Count,[bool]@($since | Where-Object { $_ -match 'Asked to close by YUMRAM\.exe' }).Count)
    foreach($i in $old){ $q=Get-Process -Id $i -ErrorAction SilentlyContinue; Say ('Q-131: old process {0}: there {1}; window "{2}"; answering {3}' -f $i,($null -ne $q),$(if($q){$q.MainWindowTitle}else{''}),$(if($q){$q.Responding}else{''})) }
    foreach($l in @($all | Select-Object -Last ([Math]::Max(15,$since.Count+5)))){ Say ('  5.29.0 log: {0}' -f ($l -replace '(?i)[a-z]:\\[^"|]*\\','...\')) }
}
$again=Wait-Until { (Test-Window) -and @(Get-Yum | Where-Object { $old -contains $_ }).Count -eq 0 } 120
$v=([IO.File]::ReadAllText((Join-Path $dir 'VERSION'))).Trim()
Say-Defender 'after the new setup' @($NewSetup,(Join-Path $dir 'YUMRAM.exe'))
Result 'U1 setup over the open, used 5.29.0' ($c -eq '0' -and $v -eq $ver -and $again) ('exit {0}; version there {1}; YUMRAM open again by itself {2}' -f $c,$v,$again)
if(-not $again){ Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir | Out-Null; [void](Wait-Until { Test-Window } 120) }
Start-Sleep 90; Save-Picture '2-new-version'
$e=Show-NewLines $from; Result 'U2 90 seconds with the old files' ((Test-Window) -and $e.Count -eq 0) ('window open and answering {0}; mistakes of its own in the log {1} {2}' -f (Test-Window),$e.Count,(($e | Select-Object -First 5) -join ' | '))
$lease=Join-Path $dir 'ransom-paused.txt'; $leaseText=''; if(Test-Path -LiteralPath $lease){ $leaseText=[IO.File]::ReadAllText($lease) }
Result 'U11 leftovers that mean nothing any more' ($leaseText -notmatch '999999' -and -not (Test-Path -LiteralPath $oldTemp)) ('note about the gone program still there {0}; old update folder still there {1}' -f ($leaseText -match '999999'),(Test-Path -LiteralPath $oldTemp))
foreach($i in Get-Yum){ Stop-Process -Id $i -Force -ErrorAction SilentlyContinue }; Start-Sleep 3

if(-not $isAdmin){
    # A new sign-in: today's turn is not over yet. The app must be opened once, and not again when YUMRAM starts a second time.
    $soon=Test-Path -LiteralPath $opened; $sf=Join-Path $dir 'delayed-start-session.txt'; if(Test-Path -LiteralPath $sf){ [IO.File]::Delete($sf) }
    Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir | Out-Null; $did=Wait-Until { Test-Path -LiteralPath $opened } 240; Start-Sleep 5
    foreach($i in Get-Yum){ Stop-Process -Id $i -Force -ErrorAction SilentlyContinue }; Start-Sleep 3
    Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir | Out-Null; [void](Wait-Until { Test-Window } 120); Start-Sleep 75
    foreach($i in Get-Yum){ Stop-Process -Id $i -Force -ErrorAction SilentlyContinue }; Start-Sleep 3
    $l=@(); if($did){ $l=@([IO.File]::ReadAllLines($opened)) }; $me=[Security.Principal.WindowsIdentity]::GetCurrent().Name
    Result 'U14 Start later opens the app after a new sign-in' (-not $soon -and $l.Count -eq 1 -and $l[0] -eq "$me|False|/upn") ('opened too early {0}; opened {1} time(s), by this account with normal rights and the same words {2}' -f $soon,$l.Count,($l.Count -gt 0 -and $l[0] -eq "$me|False|/upn"))
}

# The half-written copies are taken before the check undoes things, and so is a copy of the quarantine.
New-Item -ItemType Directory -Path $qCopy | Out-Null; foreach($x in [IO.Directory]::GetFiles([string]$f.QFolder)){ [IO.File]::Copy($x,(Join-Path $qCopy ([IO.Path]::GetFileName($x)))) }
$cut=@{}; foreach($x in Get-ChildItem -LiteralPath $dir -File | Where-Object { $_.Extension -in '.json','.bin' -or $_.Name -in 'ransom-paused.txt','delayed-start-session.txt' }){ $b=[IO.File]::ReadAllBytes($x.FullName); if($b.Length -gt 3){ $cut[$x.FullName]=[byte[]]$b[0..([int]($b.Length/2)-1)] } }
Invoke-Inside 'check'
foreach($r in @([IO.File]::ReadAllText((Join-Path $Out 'check.json')) | ConvertFrom-Json | ForEach-Object { $_ })){ Result ([string]$r.Id) ([bool]$r.Pass) ([string]$r.Detail) }

Invoke-Inside 'damaged'; $d=@([IO.File]::ReadAllText((Join-Path $Out 'damaged.json')) | ConvertFrom-Json | ForEach-Object { $_ })
Result 'U13 quarantine with a damaged list: nothing lost' ($d.Count -eq 2 -and @($d | Where-Object { -not $_.Pass }).Count -eq 0) (($d | ForEach-Object Detail) -join ' / ')

foreach($n in $cut.Keys){ [IO.File]::WriteAllBytes($n,$cut[$n]) }; $from=@(Get-LogLines).Count
Say ('Cut off in the middle: the quarantine list and its copy, {0}' -f (($cut.Keys | ForEach-Object { Split-Path $_ -Leaf } | Sort-Object) -join ', '))
Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir | Out-Null
# With damaged settings the choice "never ask for administrator rights" is gone too, so on a normal account Windows asks. Nobody
# answers here: Windows takes that as No after two minutes, and only then does the window come. So the wait is longer than that.
$clock=[Diagnostics.Stopwatch]::StartNew(); $open=Wait-Until { Test-Window } 240; $took=[int]$clock.Elapsed.TotalSeconds; Start-Sleep 60; Save-Picture '3-damaged-files'
$asked=@(Get-LogLines | Select-Object -Skip $from | Where-Object { $_ -match 'Requesting elevation for' }).Count; $oldKept=@(Get-ChildItem -LiteralPath $dir -Filter 'config.damaged-*.json' -File).Count
Say ('Start with damaged files: window after {0} seconds; Windows asked for administrator rights {1} time(s)' -f $took,$asked)
$kept=@([IO.Directory]::GetFiles([string]$f.QFolder,'*.quarantine')).Count
$e=Show-NewLines $from; Result 'U12 start with damaged files' ($open -and (Test-Window) -and $e.Count -eq 0 -and $kept -eq 1 -and $oldKept -eq 1) ('damaged settings file kept {5}; file in quarantine kept {4}; opened {0}; still open and answering {1}; mistakes of its own in the log {2} {3}' -f $open,(Test-Window),$e.Count,(($e | Select-Object -First 5) -join ' | '),($kept -eq 1),($oldKept -eq 1))
foreach($i in Get-Yum){ Stop-Process -Id $i -Force -ErrorAction SilentlyContinue }
Copy-Item -LiteralPath (Join-Path $dir 'YUMRAM.log') -Destination (Join-Path $Out 'YUMRAM.log') -ErrorAction SilentlyContinue

Say-Defender 'at the end' @((Join-Path $dir 'YUMRAM.exe'))
$fail=@($script:Results | Where-Object { -not $_.Pass })
Say ('SUMMARY: {0} checks, {1} failed: {2}' -f $script:Results.Count,$fail.Count,(($fail | ForEach-Object Id) -join '; '))
$should=$(if($isAdmin){13}else{14}); if($isAdmin){ Say 'NOT TESTED here: Start later opening the app (this desktop runs as administrator).' }
if($script:Results.Count -ne $should){ Say "FAIL: not all $should checks ran."; exit 1 }
exit $fail.Count
