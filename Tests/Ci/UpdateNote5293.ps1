#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (D-048, D-065, case 2): the update from the PUBLISHED 5.29.0 is ended after 5.29.0 has closed and before a file is copied.
# GitHub's machines ONLY: it starts, ends and closes YUMRAM and its updater.
#   N1  while the old YUMRAM is still open there is no note (a running 5.29.0 deletes that file every second)
#   N2  the updater is ended: the note is there, 5.29.0's files are untouched
#   N3  5.29.0 is opened: its window shows the note
#   N4  opened again: not shown a second time
#   N5  a note that was there before is not overwritten
#   N6  the same update, not ended: the new version is in and no note is left
# A machine where the updater got further than wanted before it could be ended is "no result" for N2 to N4, not a pass.
param([Parameter(Mandatory=$true)][string]$Repo,[Parameter(Mandatory=$true)][string]$Out)
$ErrorActionPreference='Stop'
if(-not $env:GITHUB_ACTIONS){ throw 'This test runs only on GitHub''s machines.' }
$Repo=(Resolve-Path -LiteralPath $Repo).Path; New-Item -ItemType Directory -Path $Out -Force | Out-Null
$log=Join-Path $Out 'update-note-5293.txt'; $script:Failed=0; $script:NoResult=0
function Say([string]$t){ $l=('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'),$t); Write-Host $l; Add-Content -LiteralPath $log -Value $l }
function Result([string]$Id,[bool]$Pass,[string]$Detail){ if(-not $Pass){ $script:Failed++ }; Say ('{0} {1}: {2}' -f $(if($Pass){'PASS'}else{'FAIL'}),$Id,$Detail) }
function Invoke-Native([scriptblock]$Call){ $e=$ErrorActionPreference; $ErrorActionPreference='Continue'; try{ return @(& $Call 2>&1 | ForEach-Object { [string]$_ }) }finally{ $ErrorActionPreference=$e } }
function Wait-Until([scriptblock]$What,[int]$Seconds){ $w=[Diagnostics.Stopwatch]::StartNew(); while($w.Elapsed.TotalSeconds -lt $Seconds){ if(& $What){ return $true }; Start-Sleep -Milliseconds 300 }; return $false }
# D-052, D-058: whether real-time protection was on, and which exact file was reported. It changes nothing and fails nothing.
$from=Get-Date
function Say-Defender([string]$When){
    try{ $q=Get-MpComputerStatus -ErrorAction Stop; Say ('DEFENDER {0}: definitions {1}; real-time {2}' -f $When,$q.AntivirusSignatureVersion,$q.RealTimeProtectionEnabled) }catch{ Say ('DEFENDER {0}: state not readable' -f $When) }
    foreach($h in @(try{ Get-MpThreatDetection -ErrorAction Stop | Where-Object { $_.InitialDetectionTime -ge $from } }catch{})){ $n=''; try{ $n=[string](Get-MpThreat -ThreatID $h.ThreatID -ErrorAction Stop).ThreatName }catch{}; Say ('DEFENDER {0}: {1}: {2}' -f $When,$n,(@($h.Resources) -join ' ; ')) }
}

$dir=Join-Path $env:LOCALAPPDATA 'Programs\YUMRAM'; $note=Join-Path $dir 'config-reset-notice.txt'; $mark=Join-Path $dir 'update-unfinished.txt'
$zip=Join-Path $Out 'YUMRAM-5.29.0.zip'
$o=Invoke-Native { gh release download v5.29.0 --repo bmjsoftware/YumRam --dir $Out --pattern 'YUMRAM-5.29.0.zip' }; if($LASTEXITCODE){ throw ($o -join ' ') }
if((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne '932e9a1e33192817ef504c5b514148e5eafedf7f57a2c74a404f97f6ab08a788'){ throw 'Not the published 5.29.0.' }
$new=Join-Path $Out 'new'; $o=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Repo 'Tools\Build-Release.ps1') -OutDir $new }; if($LASTEXITCODE){ throw ('Build failed: {0}' -f (($o | Select-Object -Last 5) -join ' | ')) }
$ver=([IO.File]::ReadAllText((Join-Path $Repo 'VERSION'))).Trim(); $newZip=Join-Path $new "YUMRAM-$ver.zip"; Say ("5.29.0 is the published zip (checksum compared); the new one is this branch, version $ver.")
Add-Type -AssemblyName System.IO.Compression.FileSystem,UIAutomationClient,UIAutomationTypes,System.Windows.Forms,System.Drawing
function Expand-To([string]$Zip,[string]$To){
    if(Test-Path -LiteralPath $To){ Remove-Item -LiteralPath $To -Recurse -Force }; [IO.Compression.ZipFile]::ExtractToDirectory($Zip,$To)
    if(-not (Test-Path -LiteralPath (Join-Path $To 'App\YUMRAM.ps1'))){ $d=@(Get-ChildItem -LiteralPath $To -Directory)[0].FullName; Get-ChildItem -LiteralPath $d -Force | Move-Item -Destination $To; Remove-Item -LiteralPath $d }
}
function Reset-Old{ Expand-To $zip $dir; $o=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $seed $dir }; if($LASTEXITCODE){ throw ('5.29.0 could not be prepared: {0}' -f ($o -join ' ')) } }
# 5.29.0's own code answers its first question (administrator: never), so the window opens by itself.
$seed=Join-Path $Out 'seed.ps1'; [IO.File]::WriteAllText($seed,'param($d) $ErrorActionPreference="Stop"; . (Join-Path $d "App\Bootstrap.ps1"); Initialize-YumConfig; $r=Set-YumElevationChoice -Mode "Never" -StartWithWindows $false; if(-not $r.Success){ $r.Message; exit 1 }; exit 0',(New-Object Text.UTF8Encoding $true))
function Get-Yum{ @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { [string]$_.CommandLine -like "*$dir\App\YUMRAM.ps1*" } | ForEach-Object { [int]$_.ProcessId }) }
function Stop-Yum{ foreach($i in Get-Yum){ Stop-Process -Id $i -Force -ErrorAction SilentlyContinue }; [void](Wait-Until { @(Get-Yum).Count -eq 0 } 20); Start-Sleep 1 }
function Save-Picture([string]$Name){ try{ $b=[Windows.Forms.Screen]::PrimaryScreen.Bounds; $bmp=New-Object Drawing.Bitmap $b.Width,$b.Height; $g=[Drawing.Graphics]::FromImage($bmp); $g.CopyFromScreen($b.Location,[Drawing.Point]::Empty,$b.Size); $bmp.Save((Join-Path $Out "$Name.png")); $g.Dispose(); $bmp.Dispose() }catch{ Say ('no picture {0}: {1}' -f $Name,$_.Exception.Message) } }
# Opens YUMRAM and reads its window until the words are seen there or the time is over. Returns opened / seen.
function Open-AndRead([string]$Words,[int]$Seconds,[string]$Picture){
    Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir | Out-Null
    $cond=New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::Text)
    $w=[Diagnostics.Stopwatch]::StartNew(); $opened=$false; $seen=''
    while($w.Elapsed.TotalSeconds -lt $Seconds -and -not $seen){
        foreach($i in Get-Yum){
            $h=[IntPtr]::Zero; try{ $h=(Get-Process -Id $i -ErrorAction Stop).MainWindowHandle }catch{}; if($h -eq [IntPtr]::Zero){ continue }
            $opened=$true
            try{ foreach($e in [Windows.Automation.AutomationElement]::FromHandle($h).FindAll([Windows.Automation.TreeScope]::Descendants,$cond)){ $n=[string]$e.Current.Name; if($n -like "*$Words*" -and -not $e.Current.IsOffscreen){ $seen=$n; break } } }catch{}
        }
        Start-Sleep -Milliseconds 400
    }
    Save-Picture $Picture
    return @{Opened=$opened;Seen=$seen}
}
# Starts the new updater for a stand-in "old YUMRAM" and ends it as soon as $Until is true. Returns what was there before the stand-in closed.
function Start-CutUpdate([scriptblock]$Until){
    $stage=Join-Path $Out ('staged-'+[guid]::NewGuid().ToString('N').Substring(0,6)); Expand-To $newZip $stage
    $old=Start-Process -FilePath powershell.exe -ArgumentList '-NoProfile','-Command','Start-Sleep 300' -WindowStyle Hidden -PassThru
    $u=Start-Process -FilePath (Join-Path $stage 'YUMRAM.exe') -ArgumentList @('--apply-update',('"{0}"' -f $stage),'--target',('"{0}"' -f $dir),'--wait-pid',[string]$old.Id,'--no-restart') -PassThru; $null=$u.Handle
    Start-Sleep 5; $r=@{Early=(Test-Path -LiteralPath $note);Waiting=(-not $u.HasExited)}
    $old.Kill(); $w=[Diagnostics.Stopwatch]::StartNew()
    while($w.Elapsed.TotalSeconds -lt 60 -and -not $u.HasExited){ if(& $Until){ break } }
    $r.Alive=-not $u.HasExited; if($r.Alive){ try{ $u.Kill() }catch{} }; [void]$u.WaitForExit(10000); $r.Code=$u.ExitCode
    return $r
}
function Get-Ver{ ([IO.File]::ReadAllText((Join-Path $dir 'VERSION'))).Trim() }
function Get-Text{ if(Test-Path -LiteralPath $note){ [IO.File]::ReadAllText($note) }else{ '' } }

Say-Defender 'at the start'
$got=$false
for($try=1;$try -le 3 -and -not $got;$try++){
    Reset-Old; $sum=(Get-FileHash -LiteralPath (Join-Path $dir 'YUMRAM.exe') -Algorithm SHA256).Hash
    $r=Start-CutUpdate { [IO.File]::Exists($note) }
    Say ('try {0}: the updater waited for the old YUMRAM {1}; ended while it worked {2}; copying had begun {3}' -f $try,$r.Waiting,$r.Alive,(Test-Path -LiteralPath $mark))
    $got=$r.Waiting -and $r.Alive -and -not (Test-Path -LiteralPath $mark) -and (Get-Ver) -eq '5.29.0'
}
if(-not $got){ $script:NoResult++; Say 'NO RESULT N1 to N4: the updater could not be ended before it copied.'; Say-Defender 'no result' }
else{
    Result 'N1 no note while the old YUMRAM is open' (-not $r.Early) ('note there {0}' -f $r.Early)
    $x=Get-Text; $same=(Get-FileHash -LiteralPath (Join-Path $dir 'YUMRAM.exe') -Algorithm SHA256).Hash -eq $sum
    Result 'N2 ended before copying: the note is there, 5.29.0 is whole' ($x -match "^The last update didn't finish\." -and $x -match '5\.29\.0' -and $same) ('note "{0}"; YUMRAM.exe unchanged {1}' -f $x,$same)
    $a=Open-AndRead "The last update didn't finish" 150 '1-note-in-5.29.0'
    Result 'N3 5.29.0 shows it in its window' ([bool]$a.Seen) ('window open {0}; read there: "{1}"' -f $a.Opened,$a.Seen)
    $gone=Wait-Until { -not (Test-Path -LiteralPath $note) } 20; Stop-Yum
    $b=Open-AndRead "The last update didn't finish" 75 '2-opened-again'; Stop-Yum
    Result 'N4 once only' ($gone -and $b.Opened -and -not $b.Seen) ('note deleted after showing {0}; window open {1}; read there again: "{2}"' -f $gone,$b.Opened,$b.Seen)
    Say-Defender 'after 5.29.0'
}
Reset-Old; [IO.File]::WriteAllText($note,'A note from before.')
$r=Start-CutUpdate { [IO.Directory]::Exists((Join-Path $dir '.previous-new')) -or [IO.Directory]::Exists((Join-Path $dir '.previous')) }
Result 'N5 a note from before stays as it is' ((Get-Text) -eq 'A note from before.' -and $r.Alive) ('note "{0}"; ended while it worked {1}' -f (Get-Text),$r.Alive)
Reset-Old; $r=Start-CutUpdate { $false }
Result 'N6 the whole update: no note is left' ((Get-Ver) -eq $ver -and -not (Test-Path -LiteralPath $note) -and -not (Test-Path -LiteralPath $mark) -and $r.Code -eq 0) ('version there {0}; note there {1}; exit {2}' -f (Get-Ver),(Test-Path -LiteralPath $note),$r.Code)
Say-Defender 'at the end'; Stop-Yum
Say ('{0} failed, {1} without a result' -f $script:Failed,$script:NoResult)
if($script:Failed -or $script:NoResult){ exit 1 }; exit 0
