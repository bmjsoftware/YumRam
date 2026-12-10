#requires -Version 5.1
# 5.28.4 (GitHub #10): Diagnostics - local incident recording and analysis.
#  1. Sessions: start, heartbeat and the clean-end marker; an unclean previous session is handed over once.
#  2. Readings: CSV round trip keeps "not available" empty (never 0); damaged lines skipped; time filter; retention
#     by age and by size; damaged JSON files are set aside and never crash anything.
#  3. What a previous session's end means (deterministic, from synthetic Windows records): planned shutdown and
#     YUMRAM-only ends are no crash alarm; bug checks are named; Kernel-Power 41 alone is never a cause; the power
#     button, WHEA, graphics resets, storage errors, heat and recent driver changes become evidence with confidence.
#  4. Incidents while YUMRAM runs: bursts merge into one; the user's answer is stored apart from the evidence.
#  5. Recovery and the event scan through swappable sources (no real event log needed); the report is redacted.
#  6. This PC, for real: one reading, the Windows logs, and the recorder itself (start, record, clean stop).
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig; $script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
$tmp=Join-Path $env:TEMP ('yum-diag-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
$oldDir=$script:Yum.ConfigDirectory; $script:Yum.ConfigDirectory=$tmp
$realApi=$script:YumDiagApi.Clone()
function New-Ev([datetime]$Time,[string]$Provider,[int]$Id,[string]$Message='',[hashtable]$Data=@{},[string]$Log='System'){
    [pscustomobject]@{Time=$Time;Log=$Log;Provider=$Provider;Id=$Id;Kind=(Get-YumDiagEventKind -Provider $Provider -Id $Id -Message $Message);Level='Error';LevelNum=$(if($Provider -in 'disk','Ntfs'){3}else{2});Message=$Message;Data=$Data}
}
try{
    # ---- 1. Sessions
    $script:Yum['DiagSession']=$null
    Assert-That ($null -eq (Start-YumDiagSession)) 'First start: nothing to examine.'
    $first=$script:Yum['DiagSession']
    $prev=Start-YumDiagSession
    Assert-That ($null -ne $prev -and [string]$prev.Id -eq [string]$first.Id -and -not [bool]$prev.Clean) 'A session without its marker is handed over at the next start.'
    Stop-YumDiagSession -Reason 'exit'
    Assert-That ([bool](Read-YumDiagJson 'diag-session.json').Clean) 'The clean-end marker is written.'
    Assert-That ($null -eq (Start-YumDiagSession)) 'After a clean exit nothing is examined.'
    Assert-That (@((Read-YumDiagJson 'diag-sessions.json').Sessions).Count -eq 2) 'Earlier sessions are kept as history.'
    $hb0=[datetime](Read-YumDiagJson 'diag-session.json').Heartbeat; Start-Sleep -Milliseconds 30; Update-YumDiagHeartbeat
    Assert-That ([datetime](Read-YumDiagJson 'diag-session.json').Heartbeat -gt $hb0) 'The heartbeat moves.'
    'Sessions: OK'

    # ---- 2. Readings and storage
    $t0=[datetime]::UtcNow.AddMinutes(-5)
    $s1=[pscustomobject]@{Time=$t0;CpuPct=12.5;MemPct=40;AvailMB=8000;CommitPct=33.3;GpuPct=$null;VramMB=$null;DiskPct=3;DiskMs=0.4;CpuTempC=$null;GpuTempC=$null}
    $s2=[pscustomobject]@{Time=$t0.AddSeconds(10);CpuPct=0;MemPct=41;AvailMB=7990;CommitPct=33.4;GpuPct=5;VramMB=900;DiskPct=0;DiskMs=0;CpuTempC=47;GpuTempC=$null}
    Add-YumDiagSamples -Samples @($s1,$s2)
    $csv=@(Get-ChildItem -LiteralPath (Get-YumDiagDir) -Filter 'diag-samples-*.csv')[0].FullName
    [IO.File]::AppendAllText($csv,"garbage line`r`n2026-01-01T00:00:00Z,1,2`r`n")
    $back=@(Get-YumDiagSamples -FromUtc $t0.AddMinutes(-1))
    Assert-That ($back.Count -eq 2) ('Two readings back, damaged lines skipped: {0}' -f $back.Count)
    Assert-That ($null -eq $back[0].GpuPct -and $null -eq $back[0].CpuTempC) 'A reading that was not available stays empty, never 0.'
    Assert-That ($back[1].CpuPct -eq 0 -and $back[1].CpuTempC -eq 47 -and $back[0].CpuPct -eq 12.5) 'A real 0 stays 0 and values survive the round trip.'
    Assert-That (@(Get-YumDiagSamples -FromUtc $t0.AddSeconds(5)).Count -eq 1) 'Time filter.'
    $dir=Get-YumDiagDir
    foreach($d in 1..12){ $p=Join-Path $dir ('diag-samples-{0}.csv' -f [datetime]::UtcNow.AddDays(-$d).ToString('yyyyMMdd')); [IO.File]::WriteAllText($p,('x'*(600KB))) }
    Invoke-YumDiagRetention -Days 7 -MaxMB 2
    $left=@(Get-ChildItem -LiteralPath $dir -Filter 'diag-samples-*.csv' | Sort-Object Name)
    Assert-That ($left.Count -ge 1 -and $left.Count -le 4) ('Retention: older than 7 days removed, then oldest days until 2 MB fits ({0} left).' -f $left.Count)
    Assert-That ([IO.File]::Exists($csv)) 'Today is never removed by the size limit.'
    [IO.File]::WriteAllText((Join-Path $dir 'diag-incidents.json'),'{ not json')
    Assert-That (@(Get-YumDiagIncidents).Count -eq 0 -and [IO.File]::Exists((Join-Path $dir 'diag-incidents.json.damaged'))) 'A damaged incident file is set aside, not a crash.'
    'Readings and storage: OK'

    # ---- 3. What the previous session's end means
    $hb=[datetime]::UtcNow.AddMinutes(-20); $boot=$hb.AddMinutes(3)
    $prev=[pscustomobject]@{Id='p1';Started=$hb.AddHours(-2).ToString('o');Heartbeat=$hb.ToString('o');Clean=$false;Reason='';Version='x'}
    $r=Get-YumDiagIncidentFromEvidence -Previous $prev -BootUtc $boot -Events @((New-Ev $hb.AddSeconds(20) 'User32' 1074 'The process wininit.exe has initiated the restart'),(New-Ev $hb.AddSeconds(40) 'EventLog' 6006 'The Event log service was stopped.'))
    Assert-That ($null -eq $r) 'A planned Windows restart is not an incident.'
    $r=Get-YumDiagIncidentFromEvidence -Previous $prev -BootUtc $boot -Events @((New-Ev $boot.AddSeconds(30) 'Microsoft-Windows-Kernel-Power' 41 'The system has rebooted without cleanly shutting down first.' @{BugcheckCode='278';PowerButtonTimestamp='0'}))
    Assert-That ($r.Kind -eq 'BlueScreen' -and $r.Confidence -eq 'Confirmed' -and $r.Title -match 'VIDEO_TDR_FAILURE') ('The bug check in Kernel-Power 41 is named: '+$r.Title)
    Assert-That (@($r.NextSteps | Where-Object { $_.Page -eq 'Updates' }).Count -ge 1) 'A blue screen points to driver updates on the Updates page.'
    $r=Get-YumDiagIncidentFromEvidence -Previous $prev -BootUtc $boot -Events @((New-Ev $boot.AddSeconds(30) 'Microsoft-Windows-WER-SystemErrorReporting' 1001 'The computer has rebooted from a bugcheck. The bugcheck was: 0x00000124 (0x0000000000000000, ...).'))
    Assert-That ($r.Title -match 'WHEA_UNCORRECTABLE_ERROR' -and @($r.NextSteps | Where-Object { $_.Text -match 'overclock' }).Count -ge 1) 'Bug check 0x124 is named and suggests undoing overclocks.'
    Assert-That (@($r.Possible | Where-Object { $_.Confidence -eq 'Confirmed' }).Count -eq 0) 'What usually causes a stop code is never "confirmed".'
    $r=Get-YumDiagIncidentFromEvidence -Previous $prev -BootUtc $boot -Events @((New-Ev $boot.AddSeconds(30) 'Microsoft-Windows-Kernel-Power' 41 'x' @{BugcheckCode='0';PowerButtonTimestamp='133800000000000000'}))
    Assert-That ($r.Kind -eq 'ForcedPowerOff' -and [bool]$r.NeedsSymptom -and $r.Confidence -eq 'Strong evidence') 'Holding the power button is recognised and the user is asked what they saw.'
    $r=Get-YumDiagIncidentFromEvidence -Previous $prev -BootUtc $boot -Events @((New-Ev $boot.AddSeconds(30) 'Microsoft-Windows-Kernel-Power' 41 'x' @{BugcheckCode='0';PowerButtonTimestamp='0'}))
    Assert-That ($r.Kind -eq 'UnexpectedRestart' -and $r.Confidence -eq 'Insufficient evidence' -and [bool]$r.NeedsSymptom) 'Kernel-Power 41 alone: insufficient evidence, ask the user.'
    Assert-That (@($r.Possible).Count -eq 0 -and @($r.Gaps | Where-Object { $_ -match 'cannot point to a cause' }).Count -eq 1) 'Kernel-Power 41 alone is never turned into a cause; the page says so.'
    Assert-That (@($r.Gaps | Where-Object { $_ -match 'No YUMRAM readings' }).Count -eq 1) 'Missing readings are named as a gap.'
    $r=Get-YumDiagIncidentFromEvidence -Previous $prev -BootUtc $boot -Events @()
    Assert-That ($r.Kind -eq 'Unknown' -and [bool]$r.NeedsSymptom) 'No Windows record at all: unknown, ask the user.'
    $smp=@(foreach($k in 0..20){ [pscustomobject]@{Time=$hb.AddSeconds(-10*$k);CpuPct=90;MemPct=60;AvailMB=4000;CommitPct=97;GpuPct=99;VramMB=7000;DiskPct=5;DiskMs=1;CpuTempC=$(if($k -eq 2){98}else{80});GpuTempC=$null} })
    $ev=@((New-Ev $boot.AddSeconds(30) 'Microsoft-Windows-Kernel-Power' 41 'x' @{BugcheckCode='0';PowerButtonTimestamp='0'}),(New-Ev $hb.AddMinutes(-1) 'Microsoft-Windows-WHEA-Logger' 18 'A fatal hardware error has occurred.'),
          (New-Ev $hb.AddMinutes(-3) 'Display' 4101 'Display driver nvlddmkm stopped responding and has successfully recovered.'),(New-Ev $hb.AddMinutes(-5) 'disk' 153 'The IO operation was retried.'),
          (New-Ev $hb.AddDays(-1) 'Microsoft-Windows-UserPnp' 20001 'Driver Management concluded the process to install driver nvlddmkm'))
    $r=Get-YumDiagIncidentFromEvidence -Previous $prev -BootUtc $boot -Events $ev -Samples $smp -Coverage @{'Crash dump files'=@{Available=$false;Reason='Windows keeps crash dump files for administrators only.'}}
    $pt=(@($r.Possible) | ForEach-Object Text) -join ' | '
    Assert-That ($pt -match 'hardware fault' -and $pt -match 'graphics driver' -and $pt -match 'drive' -and $pt -match 'Overheating' -and $pt -match 'page file' -and $pt -match 'recent driver') ('Every piece of evidence becomes a possible explanation: '+$pt)
    Assert-That ((@($r.Possible | Where-Object { $_.Text -match 'hardware fault' })[0].Confidence) -eq 'Strong evidence') 'A fatal WHEA error is strong evidence, not proof.'
    Assert-That (@($r.Facts | Where-Object { $_.Text -match 'Last 10 minutes: CPU up to 90 %' -and $_.Text -match '98' }).Count -eq 1) 'The last readings are part of the facts.'
    Assert-That (@($r.Gaps | Where-Object { $_ -match 'administrators only' }).Count -eq 1) 'A source that could not be read is named.'
    Assert-That (@($r.Timeline).Count -ge 3 -and @($r.Technical).Count -ge 1) 'Timeline and technical details are filled.'
    $early=[pscustomobject]@{Id='p2';Started=$hb.AddHours(-2).ToString('o');Heartbeat=$hb.ToString('o');Clean=$false;Reason='';Version='x'}
    $r=Get-YumDiagIncidentFromEvidence -Previous $early -BootUtc $hb.AddHours(-3) -Events @()
    Assert-That ($r.Kind -eq 'YumramEnded' -and -not [bool]$r.NeedsSymptom -and $r.Summary -match 'kept running') 'Windows kept running: only YUMRAM ended, no crash alarm.'
    $r=Get-YumDiagIncidentFromEvidence -Previous $early -BootUtc $hb.AddHours(-3) -Events @((New-Ev $hb.AddSeconds(5) 'Application Error' 1000 'Faulting application name: powershell.exe, version: 10.0' @{} 'Application'))
    Assert-That ($r.Summary -match 'YUMRAM itself crashed') 'A crash of YUMRAM itself is told apart.'
    $r=Get-YumDiagIncidentFromEvidence -Previous $early -BootUtc $hb.AddHours(-3) -Events @((New-Ev $hb.AddSeconds(20) 'User32' 1074 'shutdown'))
    Assert-That ($null -eq $r) 'Fast Startup (uptime kept) with a planned shutdown is no incident.'
    'Previous-session analysis: OK'

    # ---- 4. Incidents while YUMRAM runs; the user's answer
    $now=[datetime]::UtcNow
    $burst=@(foreach($k in 1..30){ New-Ev $now.Date.AddHours($now.Hour).AddSeconds($k) 'Microsoft-Windows-WHEA-Logger' 19 'A corrected hardware error has occurred.' })
    $live=@(Get-YumDiagLiveIncidents -Events ($burst+@((New-Ev $now 'Display' 4101 'Display driver stopped responding'),(New-Ev $now 'Application Error' 1000 'Faulting application name: game.exe, version 1' @{} 'Application'))))
    Assert-That ($live.Count -eq 3) ('30 corrected WHEA records are one incident, plus graphics and the program: {0}' -f $live.Count)
    Assert-That (@($live | Where-Object { $_.Kind -eq 'AppCrash' -and $_.Title -match 'game\.exe' }).Count -eq 1) 'The crashed program is named.'
    Add-YumDiagIncidents -New $live; Add-YumDiagIncidents -New @(Get-YumDiagLiveIncidents -Events $burst)
    Assert-That (@(Get-YumDiagIncidents).Count -eq 3) 'The same burst seen again is merged, not doubled.'
    $warn=@(foreach($k in 1..3){ New-Ev $now.AddSeconds($k) 'disk' 153 'The IO operation was retried.' })
    Assert-That (@(Get-YumDiagLiveIncidents -Events $warn).Count -eq 0) 'A few retried drive reads (warnings) are not an incident.'
    Assert-That (@(Get-YumDiagLiveIncidents -Events ($warn+@(foreach($k in 4..6){ New-Ev $now.AddSeconds($k) 'disk' 153 'retried' }))).Count -eq 1) 'Many of them in an hour are.'
    Add-YumDiagIncidents -New @(Get-YumDiagLiveIncidents -Events @((New-Ev $now.AddDays(-2) 'Application Error' 1000 'Faulting application name: game.exe, version 1' @{} 'Application')))
    $gc=@(Get-YumDiagIncidents | Where-Object { $_.Kind -eq 'AppCrash' })
    Assert-That ($gc.Count -eq 1 -and @($gc[0].Facts).Count -eq 2 -and $gc[0].Summary -match '2 crash') 'The same program crashing again within a week is one incident that counts.'
    $ask=Get-YumDiagIncidentFromEvidence -Previous $prev -BootUtc $boot -Events @((New-Ev $boot.AddSeconds(30) 'Microsoft-Windows-Kernel-Power' 41 'x' @{BugcheckCode='0';PowerButtonTimestamp='0'}))
    Add-YumDiagIncidents -New @($ask)
    Set-YumDiagSymptom -Id $ask.Id -Symptom 'BlackScreen'
    $got=@(Get-YumDiagIncidents | Where-Object { $_.Id -eq $ask.Id })[0]
    Assert-That ($got.UserSymptom -eq 'BlackScreen' -and -not [bool]$got.NeedsSymptom -and $got.Confidence -eq 'Insufficient evidence') 'The answer is stored as the user''s report and does not change the evidence.'
    Assert-That (@($got.NextSteps | Where-Object { $_.Text -match 'graphics driver' }).Count -ge 1) 'A black screen adds the graphics steps.'
    $threw=$false; try{ Set-YumDiagSymptom -Id $ask.Id -Symptom 'Hacked' }catch{ $threw=$true }; Assert-That $threw 'Only the offered answers are accepted.'
    'Live incidents and answers: OK'

    # ---- 5. Recovery and the event scan (swapped sources), the report
    Clear-YumDiagData
    Assert-That (@(Get-YumDiagIncidents).Count -eq 0) 'Delete removes every incident.'
    $script:YumDiagApi.Boot={ $boot }.GetNewClosure(); $script:YumDiagApi.Now={ [datetime]::UtcNow }
    $script:YumDiagApi.Events={ param($Log,$S,$E) if($Log -eq 'System'){ @{Rows=@((New-Ev $boot.AddSeconds(30) 'Microsoft-Windows-Kernel-Power' 41 'x' @{BugcheckCode='0';PowerButtonTimestamp='0'}));Available=$true;Reason=''} }else{ @{Rows=@();Available=$false;Reason='Access denied'} } }.GetNewClosure()
    $script:YumDiagApi.Dumps={ param($S,$E) @{Rows=@();Available=$false;Reason='Windows keeps crash dump files for administrators only.'} }
    $script:Yum['DiagAsk']=''
    $inc=Invoke-YumDiagRecovery -Previous $prev
    Assert-That ($inc.Kind -eq 'UnexpectedRestart' -and [string]$script:Yum['DiagAsk'] -eq [string]$inc.Id) 'Recovery stores the incident and asks the user once.'
    Assert-That (@($inc.Gaps | Where-Object { $_ -match 'Application event log: Access denied' }).Count -eq 1) 'An event log that could not be read is named.'
    $script:YumDiagApi.Events={ param($Log,$S,$E) if($Log -eq 'System'){ @{Rows=@((New-Ev ([datetime]::UtcNow.AddMinutes(-2)) 'stornvme' 129 'Reset to device was issued.'));Available=$true;Reason=''} }else{ @{Rows=@();Available=$true;Reason=''} } }
    Assert-That ((Invoke-YumDiagEventScan) -eq 1 -and @(Get-YumDiagIncidents | Where-Object { $_.Kind -eq 'StorageError' }).Count -eq 1) 'The event scan finds a storage error while YUMRAM runs.'
    Assert-That ($null -ne (Read-YumDiagJson 'diag-state.json').LastScan) 'The scan remembers where it stopped.'
    $txt=Get-YumDiagReportText -Incidents @(Get-YumDiagIncidents) -Hardware ([ordered]@{Windows=@("C:\Users\$env:USERNAME\x on $env:COMPUTERNAME")})
    Assert-That ($txt -match 'Nothing was sent' -and $txt -match 'Possible explanations|Next steps' -and $txt -notmatch [regex]::Escape($env:USERNAME) -and $txt -notmatch [regex]::Escape($env:COMPUTERNAME)) 'The report is complete and has no user or PC name.'
    'Recovery, scan and report: OK'

    # ---- 6. This PC, for real
    $script:YumDiagApi=$realApi.Clone()
    $live=@{Gpu=$null;Temps=$null;TempsAt=[datetime]::MinValue}
    [void](Get-YumDiagSample -Live $live); Start-Sleep -Milliseconds 600
    $sw=[Diagnostics.Stopwatch]::StartNew(); $one=Get-YumDiagSample -Live $live; $ms=$sw.Elapsed.TotalMilliseconds
    Assert-That ($null -ne $one.CpuPct -and $null -ne $one.MemPct -and [double]$one.AvailMB -gt 0 -and $null -ne $one.CommitPct) 'CPU and memory are read on every PC.'
    ('One reading took {0:N0} ms (GPU {1}, drives {2}, CPU-area temp {3})' -f $ms,$(if($null -ne $one.GpuPct){'yes'}else{'no'}),$(if($null -ne $one.DiskPct){'yes'}else{'no'}),$(if($null -ne $one.CpuTempC){'yes'}else{'no'}))
    Assert-That ($ms -lt 1500) ('A reading is cheap enough for every 10 seconds ({0:N0} ms).' -f $ms)
    $sys=Get-YumDiagWindowsEvents -Log System -StartUtc ([datetime]::UtcNow.AddDays(-7)) -EndUtc ([datetime]::UtcNow)
    Assert-That ([bool]$sys.Available) ('The System event log is readable: '+$sys.Reason)
    ('System log, last 7 days: {0} relevant record(s)' -f @($sys.Rows).Count)
    $script:Yum['DiagSession']=$null; Remove-Item -LiteralPath (Join-Path (Get-YumDiagDir) 'diag-session.json') -Force -ErrorAction SilentlyContinue
    Start-YumDiagRecorder
    $ok=$false; for($k=0;$k -lt 60;$k++){ Start-Sleep -Milliseconds 250; if([int]$script:Yum['DiagRecorder'].Shared.Samples -ge 1){ $ok=$true; break } }
    Assert-That $ok ('The recorder takes readings in the background: '+[string]$script:Yum['DiagRecorder'].Shared.Error)
    Assert-That ((Get-YumDiagStatus).State -eq 'Recording locally') ('Status: '+(Get-YumDiagStatus).State)
    $tick=[double]$script:Yum['DiagRecorder'].Shared.TickMs
    Stop-YumDiagRecorder -Reason 'exit'
    Assert-That ([bool](Read-YumDiagJson 'diag-session.json').Clean -and $null -eq $script:Yum['DiagRecorder']) 'Stopping writes the clean-end marker.'
    Assert-That (@(Get-YumDiagSamples -FromUtc ([datetime]::UtcNow.AddMinutes(-2))).Count -ge 1) 'What was recorded is on disk after the stop.'
    ('Recorder: one reading in the background took {0:N0} ms' -f $tick)
    'This PC: OK'
    'DiagnosticsTest passed'
} finally {
    try{ Stop-YumDiagRecorder }catch{}
    $script:YumDiagApi=$realApi
    $script:Yum.ConfigDirectory=$oldDir
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
