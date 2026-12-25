#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3: one alarm per change. A protected decoy file that can't be put back yet (a program still has it open) stays as it
# was changed; that is not a new alarm every 20 seconds. A change that IS new still raises one, also with the same content
# after the file was put back. Part 2 (GitHub's machines only, it starts two small programs): a second program that has a
# decoy open inside the 20 seconds after an alarm is paused too, and nothing more is raised while both stay paused.
# Temp folders only; nothing here touches a person's own folders.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Wait-YumIncident($g,[int]$Seconds=10){ $inc=$null; $end=(Get-Date).AddSeconds($Seconds); while((Get-Date) -lt $end){ if($g.Incidents.TryDequeue([ref]$inc)){ return $inc }; Start-Sleep -Milliseconds 200 }; return $null }
function Wait-Until([scriptblock]$Cond,[int]$Seconds=10){ $end=(Get-Date).AddSeconds($Seconds); while((Get-Date) -lt $end){ if(& $Cond){ return $true }; Start-Sleep -Milliseconds 200 }; return [bool](& $Cond) }
function Get-Notes($g){ $all=@(); $n=$null; while($g.Notes.TryDequeue([ref]$n)){ $all+=$n }; return ,$all }
function Write-Decoy($Stream,[byte]$Fill){ $b=New-Object byte[] 4096; for($i=0;$i -lt $b.Length;$i++){ $b[$i]=$Fill }; $Stream.Position=0; $Stream.Write($b,0,$b.Length); $Stream.Flush() }

$root=$null; $g=$null; $fs=$null
$kids=New-Object System.Collections.Generic.List[object]
try{
    $root=Join-Path ([IO.Path]::GetTempPath()) ('yum-gsc-'+[guid]::NewGuid().ToString('N')); [void][IO.Directory]::CreateDirectory($root)
    $cfg=Join-Path $root 'settings'; [void][IO.Directory]::CreateDirectory($cfg); $script:Yum.ConfigDirectory=$cfg
    Initialize-YumRansomGuardType
    $watched=Join-Path $root 'docs'; [void][IO.Directory]::CreateDirectory($watched)
    $g=New-Object YumScan.RansomGuard
    Assert-That ($g.Start([string[]]@($watched),('Local\YUMRAM-RansomGuard-GSC-'+$PID))) 'The guard starts on the test folder.'
    Assert-That ($g.Decoys.Count -ge 3) 'The test folder has its decoys.'
    $d0=$g.Decoys[0]

    # ---- Part 1: this test itself keeps the decoy open (it is never paused: the guard doesn't pause its own program).
    # 1. A change raises the alarm.
    $fs=[IO.File]::Open($d0,'Open','ReadWrite','Read')   # others may read, not write: it can't be put back while this is open
    Write-Decoy $fs 65
    $inc=Wait-YumIncident $g 10
    Assert-That ($null -ne $inc -and $inc.Reason -match 'changed a protected decoy') 'A changed decoy raises the alarm.'
    Assert-That (-not [YumScan.RansomGuard]::IsIntact($d0)) 'The decoy can''t be put back while it is held open (that is the case being tried).'
    [void](Get-Notes $g)

    # 2. THE FAULT: the decoy stays as it is for 26 seconds. Nothing changed anew, so there is no second alarm.
    $again=Wait-YumIncident $g 26
    Assert-That ($null -eq $again) ('A decoy that stays as it was changed is not a new alarm (got one: {0}).' -f $(if($again){$again.Reason}else{''}))
    Assert-That ($g.IncidentCount -eq 1) ('One alarm so far, counted {0}.' -f $g.IncidentCount)
    $notes=Get-Notes $g
    Assert-That (@($notes | Where-Object { $_ -match 'changed again' }).Count -eq 0) ('The log doesn''t say "changed again" when nothing did: {0}' -f ($notes -join ' / '))
    Assert-That (-not [YumScan.RansomGuard]::IsIntact($d0)) 'It is still changed, so the quiet was not because it had been put back.'

    # 3. THE OTHER WAY ROUND: it is changed anew (other content). That IS a new alarm.
    Write-Decoy $fs 66
    $inc2=Wait-YumIncident $g 10
    Assert-That ($null -ne $inc2 -and $inc2.Reason -match 'changed a protected decoy') 'A decoy that is changed anew raises a new alarm.'
    $again=Wait-YumIncident $g 24
    Assert-That ($null -eq $again -and $g.IncidentCount -eq 2) 'And again only one alarm for that change.'

    # 4. Let go: it is put back. The same content once more is a new alarm (what was kept about the old one is gone).
    $fs.Dispose(); $fs=$null
    Assert-That (Wait-Until { [YumScan.RansomGuard]::IsIntact($d0) } 8) 'Once nothing holds it, the decoy is put back.'
    Start-Sleep -Milliseconds 2500
    $s=[IO.File]::Open($d0,'Open','ReadWrite','ReadWrite'); try{ Write-Decoy $s 66 }finally{ $s.Dispose() }
    $inc3=Wait-YumIncident $g 10
    Assert-That ($null -ne $inc3 -and $inc3.Reason -match 'changed a protected decoy' -and $g.IncidentCount -eq 3) 'After it was put back, the very same content is a new alarm.'
    Assert-That (Wait-Until { [YumScan.RansomGuard]::IsIntact($d0) } 8) 'And it is put back again.'
    Write-Host 'Part 1 (one alarm per change): PASS'

    # ---- Part 2: two programs (GitHub's machines only).
    if($env:GITHUB_ACTIONS -ne 'true'){
        Write-Host 'Part 2 (a second program inside the 20 seconds): NOT CHECKED here; it starts programs and runs on GitHub''s machines only.'
    }else{
        while($null -ne (Wait-YumIncident $g 1)){ }
        Start-Sleep -Seconds 21   # past the 20 seconds of part 1's last alarm
        function Start-Holder([string]$Decoy){
            $code='$fs=[IO.File]::Open(''DECOYPATH'',''Open'',''ReadWrite'',''ReadWrite''); $b=New-Object byte[] 4096; (New-Object Random).NextBytes($b); $fs.Position=0; $fs.Write($b,0,$b.Length); $fs.Flush(); Start-Sleep -Seconds 300'.Replace('DECOYPATH',$Decoy)
            $p=Start-Process powershell.exe -ArgumentList '-NoProfile','-Command',$code -WindowStyle Hidden -PassThru; $kids.Add($p); return $p
        }
        $a=Start-Holder $g.Decoys[1]
        $ia=Wait-YumIncident $g 40
        Assert-That ($null -ne $ia -and $ia.Pid -eq $a.Id -and [bool]$ia.Paused) ('The first program is named and paused (got: {0}, paused {1}).' -f $(if($ia){$ia.Name}else{'no alarm'}),$(if($ia){$ia.Paused}else{''}))
        $sw=[Diagnostics.Stopwatch]::StartNew()
        $b=Start-Holder $g.Decoys[2]
        $ib=Wait-YumIncident $g 17
        if($null -eq $ib){
            if(-not [YumScan.RansomGuard]::IsIntact($g.Decoys[2])){ throw 'FAIL: a second program changed a decoy inside the 20 seconds and no alarm named it.' }
            throw 'NO RESULT: this machine was too slow to start the second program inside the 20 seconds.'
        }
        Assert-That ($sw.Elapsed.TotalSeconds -lt 19) 'The second alarm came inside the 20 seconds.'
        Assert-That ($ib.Pid -eq $b.Id -and [bool]$ib.Paused -and [YumScan.RansomGuard]::HasLease($b.Id,$ib.StartTime)) ('The second program is named and paused inside the 20 seconds (got: {0}, paused {1}).' -f $ib.Name,$ib.Paused)
        Assert-That ([YumScan.RansomGuard]::HasLease($a.Id,$ia.StartTime)) 'The first program stays paused.'
        # Both stay paused and keep their decoys open: nothing changes anew, so nothing more is raised.
        $more=Wait-YumIncident $g 26
        Assert-That ($null -eq $more) ('With both paused, there is no further alarm (got: {0}; program "{1}").' -f $(if($more){$more.Reason}else{''}),$(if($more){$more.Name}else{''}))
        Write-Host 'Part 2 (a second program inside the 20 seconds): PASS'
    }
}finally{
    if($fs){ try{ $fs.Dispose() }catch{} }
    if($g){ try{ $g.Dispose() }catch{} }
    foreach($k in $kids){ try{ if(-not $k.HasExited){ [void][YumScan.RansomGuard]::Resume($k.Id); $k.Kill() } }catch{} }
    foreach($k in $kids){ try{ [void]$k.WaitForExit(3000) }catch{} }
    if($root){ Start-Sleep -Milliseconds 300; Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }
}
Write-Host 'GuardSameChangeTest: PASS'
