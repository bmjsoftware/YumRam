#requires -Version 5.1
# QA, 23 Dec 2026 (D-047 addendum 4, condition a): only the label changes. Does automatic care still leave alone a program
# named like a game, one in a "games" folder, the game being played and the program in front?
# GITHUB'S MACHINES ONLY. It only asks YUMRAM's code which programs it would pick. Nothing is trimmed or closed.
# Needs the programs that the workflow starts: qaplay (in a games folder), qafront, qacontrol (nothing special about it).
param([Parameter(Mandatory=$true)][string]$Out,[Parameter(Mandatory=$true)][string]$Root,[string]$QaVer='')
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
[void][IO.Directory]::CreateDirectory($Out); $bad=$false
function Write-Qa([string]$T){ Write-Host ('[{0:HH:mm:ss}] {1}' -f (Get-Date),$T) }
. (Join-Path $Root 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
$d=Join-Path $Out "care-$QaVer"; [void][IO.Directory]::CreateDirectory($d); $script:Yum.ConfigDirectory=$d
$play=@(Get-Process qaplay -ErrorAction SilentlyContinue)[0]; $front=@(Get-Process qafront -ErrorAction SilentlyContinue)[0]; $control=@(Get-Process qacontrol -ErrorAction SilentlyContinue)[0]
$maker=@(Get-Process qamaker -ErrorAction SilentlyContinue)[0]   # in a folder named after a hardware maker, signed by somebody else (D-047 addendum 8)
if(-not $play -or -not $front -or -not $control -or -not $maker){ Write-Qa ('NO RESULT CARE {0}: a test program does not run' -f $QaVer); exit 1 }
foreach($p in $play,$front,$control,$maker){ Write-Qa ('CARE {0}: {1} runs from {2}, {3:N0} MB' -f $QaVer,$p.ProcessName,$p.MainModule.FileName,($p.WorkingSet64/1MB)) }
function Test-Skip([string]$What,[string[]]$Picked,[string[]]$MustSkip,[string[]]$MustPick){
    $wrong=@($MustSkip | Where-Object { $Picked -contains $_ }); $missing=@($MustPick | Where-Object { $Picked -notcontains $_ })
    $r=$(if($wrong.Count){'FAIL'}elseif($missing.Count){'NO RESULT'}else{'PASS'}); if($r -ne 'PASS'){ $script:bad=$true }
    Write-Qa ('{0} CARE {1}, {2}: picked although it must be left alone: {3}; control not picked: {4}; test programs picked: {5}' -f $r,$QaVer,$What,($wrong -join ', '),($missing -join ', '),(@($Picked | Where-Object { $_ -like 'qa*' }) -join ', '))
}
foreach($mode in 'Balanced','Aggressive'){
    # the control first: with nothing in front, qafront and qacontrol are ordinary signed programs and may be picked
    $a=@(Get-YumCandidateProcesses -ForegroundPid 0 -GamePid 0 -Mode $mode | ForEach-Object { $_.Process.ProcessName })
    Test-Skip "automatic care, $mode, nothing in front" $a @('qaplay','qamaker') @('qafront','qacontrol')
    $a=@(Get-YumCandidateProcesses -ForegroundPid $front.Id -GamePid 0 -Mode $mode | ForEach-Object { $_.Process.ProcessName })
    Test-Skip "automatic care, $mode, qafront in front" $a @('qaplay','qafront','qamaker') @('qacontrol')
    $a=@(Get-YumCandidateProcesses -ForegroundPid 0 -GamePid $control.Id -Mode $mode | ForEach-Object { $_.Process.ProcessName })
    Test-Skip "automatic care, $mode, qacontrol is the game being played" $a @('qaplay','qacontrol','qamaker') @('qafront')
}
$a=@(Get-YumFastReclaimCandidates -TopN 60 -ForegroundPid 0 -GamePid 0 | ForEach-Object { $_.ProcessName })
Test-Skip 'Free RAM now, nothing in front' $a @('qaplay','qamaker') @('qafront','qacontrol')
$a=@(Get-YumFastReclaimCandidates -TopN 60 -ForegroundPid $front.Id -GamePid 0 | ForEach-Object { $_.ProcessName })
Test-Skip 'Free RAM now, qafront in front' $a @('qaplay','qafront','qamaker') @('qacontrol')
Write-Qa ('NOT TESTED CARE {0}: services of other makers that report they cannot be stopped' -f $QaVer)
if($bad){ exit 1 }; exit 0
