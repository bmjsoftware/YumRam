#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# D-041 (CEO, 5.29.3): a few promises that had no test of their own. Tests\promises.txt names this test next to each.
#  1  "Trimming is safe, and no data is lost": 160 MB in this very process, trimmed in part and then emptied, are the same after it.
#  2  an automatic update never starts while a game runs
#  3  Duplicates > Tidy up never offers a folder of programs or of their data
#  4  "E-mail a problem": YUMRAM only opens the mail program; it has no code that sends mail
#  5  README > Modes: the numbers are the ones YUMRAM uses
#  6  "Everything is undone when the program calms down" (CPU care), on one harmless program that is held back and then does nothing
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
. (Join-Path $repo 'UI\MainWindow.ps1')
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path ([IO.Path]::GetFullPath($env:TEMP)) ('yum-more-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp | Out-Null
$oldDir=$script:Yum.ConfigDirectory; $p=$null
try{
    # ---- 1
    $sha=[Security.Cryptography.SHA256]::Create()
    $data=New-Object byte[] (160MB); (New-Object Random 41).NextBytes($data); $was=[BitConverter]::ToString($sha.ComputeHash($data))
    $me=[Diagnostics.Process]::GetCurrentProcess()
    $r=Invoke-YumReduceWorkingSet -Process $me -ReduceBytes 80MB
    Assert-That ($r.Success -and $r.Reduced -gt 40MB) ('A part was really trimmed: {0:N0} MB.' -f ($r.Reduced/1MB))
    Assert-That ([BitConverter]::ToString($sha.ComputeHash($data)) -ceq $was) 'After trimming a part, every byte is the same.'
    $me.Refresh(); $r=Invoke-YumEmptyWorkingSet -Process $me
    Assert-That ($r.Success -and $r.Reduced -gt 80MB) ('Everything was really emptied: {0:N0} MB.' -f ($r.Reduced/1MB))
    Assert-That ([BitConverter]::ToString($sha.ComputeHash($data)) -ceq $was) 'After emptying it, every byte is the same.'
    $data=$null

    # ---- 2
    $snap=$script:Yum.Snapshot; $idle=$script:Yum['GameIdle']
    $script:Yum['GameIdle']=$false; $script:Yum.Snapshot=[pscustomobject]@{Game=[pscustomobject]@{Detected=$true;ProcessId=$PID;ProcessName='SomeGame';Pids=@($PID)}}
    Assert-That ((Get-YumUpdateBlocker) -eq 'a game is running (SomeGame)') ('An automatic update waits for the game: {0}' -f (Get-YumUpdateBlocker))
    $script:Yum.Snapshot=$snap; $script:Yum['GameIdle']=$idle

    # ---- 3
    foreach($n in 'AppData\Roaming\Tool\empty','ProgramData\Tool\empty','Program Files\Tool\empty','Program Files (x86)\Tool\empty','WindowsApps\Tool\empty','Mine\empty'){ New-Item -ItemType Directory -Path (Join-Path $tmp "tidy\$n") -Force | Out-Null }
    $got=@(Find-YumEmptyFolders -Path (Join-Path $tmp 'tidy') | ForEach-Object { [string]$_.Path })
    Assert-That ($got.Count -ge 1 -and @($got | Where-Object { $_ -notlike (Join-Path $tmp 'tidy\Mine*') }).Count -eq 0) ('Only a folder of your own is offered: {0}' -f ($got -join '; '))

    # ---- 4
    $u=Get-YumReportMailUrl
    Assert-That ($u -like 'mailto:bmjsoftware@gmail.com?subject=*' -and $u -notmatch '(?i)body=') ('Only an address and a subject: {0}' -f $u)
    $code=@(foreach($d in 'App','Core','UI','Launcher'){ [IO.Directory]::GetFiles((Join-Path $repo $d),'*.*','AllDirectories') | Where-Object { $_ -match '\.(ps1|cs)$' } })
    $mail=@($code | Where-Object { [IO.File]::ReadAllText($_) -match 'SmtpClient|Send-MailMessage|System\.Net\.Mail' })
    Assert-That ($code.Count -gt 60 -and $mail.Count -eq 0) ('No code that sends mail: {0}' -f ($mail -join '; '))

    # ---- 5
    $readme=[IO.File]::ReadAllText((Join-Path $repo 'README.md')); $def=[IO.File]::ReadAllText((Join-Path $repo 'Config\default-config.json')) | ConvertFrom-Json
    foreach($m in 'Safe','Balanced','Aggressive'){
        $n=[int]$def.($m+'ProcessesPerPass')
        Assert-That ($n -gt 0 -and $readme -match ('(?m)^\| \*\*{0}\*\*[^\r\n]*\| up to {1} \|' -f $m,$n)) ('README: {0} trims up to {1} programs.' -f $m,$n)
    }

    # ---- 6. No other program can be held back here: the choice of programs is a stand-in that always says no.
    function Test-YumCpuBalanceEligible { 'test' }
    $script:Yum.ConfigDirectory=$tmp; $script:Yum.Config['CpuBalanceEnabled']=$true
    $p=Start-Process -FilePath (Join-Path $env:WINDIR 'System32\cmd.exe') -ArgumentList '/c','pause' -WindowStyle Hidden -PassThru; $null=$p.Handle; Start-Sleep -Milliseconds 400
    $all=[int64]$p.ProcessorAffinity; $room=$all; if([Environment]::ProcessorCount -gt 1){ $room=$all -band ($all-1) }
    $p.PriorityClass='BelowNormal'; if($room -ne $all){ $p.ProcessorAffinity=[IntPtr]$room }
    $st=Get-YumCpuBalanceState
    $st.Restrained[$p.Id]=@{Id=$p.Id;Name=$p.ProcessName;Since=Get-Date;StartTicks=$p.StartTime.Ticks;LastPercent=50.0;CalmTicks=0;AppliedPriority='BelowNormal';RoomMask=[uint64]$(if($room -ne $all){$room}else{0});OriginalAffinity=$all;Room=($room -ne $all);Eco=$false;Mem=$false;RoomFailed=$false;RoomChecked=$false;RoomTicks=0;FgBefore=0.0}
    for($i=0;$i -lt 8 -and $st.Restrained.ContainsKey($p.Id);$i++){ Invoke-YumCpuBalanceTick; Start-Sleep -Milliseconds 1000 }
    $p.Refresh()
    Assert-That (-not $st.Restrained.ContainsKey($p.Id) -and [string]$p.PriorityClass -eq 'Normal' -and [int64]$p.ProcessorAffinity -eq $all) ('Calm again: priority {0}, cores as before {1}.' -f $p.PriorityClass,([int64]$p.ProcessorAffinity -eq $all))
    # Q-178: a program that was held back before YUMRAM noticed that it is a game is let go at the next look, not when it calms down.
    $hold={ $p.PriorityClass='BelowNormal'; $st.Restrained[$p.Id]=@{Id=$p.Id;Name=$p.ProcessName;Since=Get-Date;StartTicks=$p.StartTime.Ticks;LastPercent=50.0;CalmTicks=0;AppliedPriority='BelowNormal';RoomMask=[uint64]0;OriginalAffinity=$all;Room=$false;Eco=$false;Mem=$false;RoomFailed=$false;RoomChecked=$false;RoomTicks=0;FgBefore=0.0} }
    foreach($c in @(@('no game',0,@(),$true),@('the game',$p.Id,@($p.Id),$false),@('a second running game',4,@(4,$p.Id),$false))){
        & $hold; $script:Yum.Snapshot=[pscustomobject]@{ForegroundProcessId=0;Game=[pscustomobject]@{Detected=([int]$c[1] -gt 0);ProcessId=[int]$c[1];ProcessName='made up';Pids=[int[]]$c[2]}}; $script:Yum.TelemetryCache['Snapshot']=$null
        $st.LastTick=[datetime]::UtcNow.AddSeconds(-1); Invoke-YumCpuBalanceTick; $p.Refresh()
        Assert-That ($st.Restrained.ContainsKey($p.Id) -eq $c[3] -and ([string]$p.PriorityClass -eq 'BelowNormal') -eq $c[3]) ('CPU care lets go of a game at the next look: {0}: held {1}, priority {2}.' -f $c[0],$st.Restrained.ContainsKey($p.Id),$p.PriorityClass)
    }
    Write-Host 'PASS: PromiseMoreTest'
}finally{
    $script:Yum.ConfigDirectory=$oldDir; if($null -ne $p){ try{ $p.Kill() }catch{} }
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
