#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-140). In 5.29.0 "Look this item up again" turned "Keep" into "Turn off is fine" for parts of Windows, also for the
# Windows firewall (mpssvc) and Microsoft Defender (WinDefend), and saved it. This test stays in the test set:
#  1. no look-up, normal or from scratch, takes "Keep" from what the scan protects;
#  2. the page itself, with a list as 5.29.0 saved it: it checks by itself, puts the wrong answers right, says so once, keeps
#     what the person chose, and the button changes nothing about the firewall and Defender;
#  3. (Q-141, D-047) no service of Windows says "Turn off is fine", after an ordinary look-up or one from scratch: the firewall,
#     Defender, Windows Update, DNS and printing by name, and every other one that runs here. There are no exceptions.
# No window is shown. It reads this PC and changes nothing; every file it writes is in TEMP or in this copy of YUMRAM.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'App\Bootstrap.ps1'); Initialize-YumConfig
. (Join-Path $root 'Core\Research.ps1')
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
$script:Yum.Config.Logging=$false; $script:Yum.Config['EnableOnlineResearch']=$false
Set-Item function:script:Save-YumConfig -Value { }     # no setting is saved
Set-Item function:script:Enter-YumPage -Value { $true } # the page is built, but not shown
$script:Logged=New-Object System.Collections.Generic.List[string]
Set-Item function:script:Write-YumLog -Value { param([string]$Message) $script:Logged.Add($Message) }
Set-Item function:script:Write-YumLogException -Value { param($Context,$Exception) $script:Logged.Add('ERROR '+$Context+': '+$Exception) }
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
$label={ param($Record) [string](Get-YumRecordAdvice -Record $Record).Label }
$copy={ param($Record) $Record | ConvertTo-Json -Depth 6 | ConvertFrom-Json }

# What the scan itself says, on this PC.
$scan=Invoke-YumNewSystemScan -MaxItems 500 -SkipParentMap
$keeps=@($scan.Records | Where-Object { [bool]$_.ScanKeep })
Assert-That (@($scan.Records | Where-Object { $null -eq $_.PSObject.Properties['ScanKeep'] }).Count -eq 0) 'Every record says whether the scan protects it.'
Assert-That ($keeps.Count -ge 20) ('The scan protects parts of Windows: {0}' -f $keeps.Count)
$parts=[ordered]@{}
foreach($n in 'mpssvc','WinDefend','wuauserv','Dnscache','Spooler','RpcSs','DcomLaunch','Dhcp','EventLog','CryptSvc','Schedule','BFE','SENS','Themes','ProfSvc'){
    $svc=Get-Service -Name $n -ErrorAction SilentlyContinue; $r=$null
    if($null -ne $svc){ $r=$scan.Records | Where-Object { $_.Source -eq 'Service' -and $_.Name -eq $svc.DisplayName } | Select-Object -First 1 }
    if($null -eq $r){   # not running here: as the scan writes it where it runs
        $names=@{mpssvc='Windows Defender Firewall';WinDefend='Microsoft Defender Antivirus Service';wuauserv='Windows Update';Dnscache='DNS Client';Spooler='Print Spooler'}; if(-not $names.ContainsKey($n)){ continue }
        $r=[pscustomobject]@{Key=('service|'+$n);Source='Service';Name=$names[$n];DisplayName=$names[$n];Publisher='Microsoft Corporation';Path=("$env:SystemRoot\System32\svchost.exe -k $n -p");Category='Services';Risk='Protected';ScanRisk='Protected';Confidence=98;Reason=$(if($n -eq 'mpssvc'){'Service reports it cannot be stopped'}else{'Protected Windows/security service'});Live=$true}
        Set-YumScanKeep -Records @($r); Write-Host ('  {0} is not running here: tested with a made-up entry' -f $n)
    }
    Assert-That ([bool]$r.ScanKeep -and (& $label $r) -eq 'Keep') ('{0}: the scan says "{1}", protected for good: {2}' -f $n,(& $label $r),$r.ScanKeep)
    $parts[$n]=$r
}
Assert-That (@('mpssvc','WinDefend','wuauserv','Dnscache','Spooler' | Where-Object { -not $parts.Contains($_) }).Count -eq 0) 'The firewall, Defender, Windows Update, DNS and printing are tested.'

# 1. Every look-up, normal and from scratch, also of an answer that is already wrong.
foreach($again in $false,$true){
    $res=Invoke-YumResearch -Records @($parts.Values | ForEach-Object { & $copy $_ }) -RunId ([guid]::NewGuid().ToString('N')) -ForceFreshResearch:$again
    $bad=@($res.Records | Where-Object { (& $label $_) -ne 'Keep' } | ForEach-Object { '{0}: {1}' -f $_.Name,(& $label $_) })
    Assert-That (@($res.Records).Count -eq $parts.Count -and $bad.Count -eq 0) ('Looked up{0}: {1}' -f $(if($again){' from scratch'}else{''}),($bad -join ', '))
}
$rest=@($keeps | Where-Object { $_.Source -in 'Service','App','Program' } | Select-Object -First 60)
$res=Invoke-YumResearch -Records @($rest | ForEach-Object { & $copy $_ }) -RunId ([guid]::NewGuid().ToString('N')) -ForceFreshResearch
$bad=@($res.Records | Where-Object { (& $label $_) -ne 'Keep' } | ForEach-Object { '{0}: {1}' -f $_.Name,(& $label $_) })
Assert-That ($bad.Count -eq 0) ('{0} of {1} lost "Keep" in a look-up from scratch: {2}' -f $bad.Count,$rest.Count,($bad -join ', '))

# Every service that runs here (Q-141).
$svcs=@($scan.Records | Where-Object { $_.Source -eq 'Service' }); $ofWindows=@($svcs | Where-Object { $_.Reason -match '^(Part of|Protected) Windows' })
Assert-That ($ofWindows.Count -ge 30) ('Windows'' own services are recognised: {0} of {1}' -f $ofWindows.Count,$svcs.Count)
foreach($again in $false,$true){
    $res=@((Invoke-YumResearch -Records @($svcs | ForEach-Object { & $copy $_ }) -RunId ([guid]::NewGuid().ToString('N')) -ForceFreshResearch:$again).Records)
    $green=@($res | Where-Object { $_.Publisher -match '^(Microsoft|Unknown|$)' -and (& $label $_) -eq 'Turn off is fine' } | ForEach-Object { [string]$_.Name })
    Assert-That ($res.Count -eq $svcs.Count -and $green.Count -eq 0) ('Services of Microsoft that say "Turn off is fine": {0}' -f ($green -join ', '))
    $not=@($res | Where-Object { $_.Name -in @($ofWindows | ForEach-Object { $_.Name }) -and (& $label $_) -ne 'Keep' } | ForEach-Object { '{0}: {1}' -f $_.Name,(& $label $_) })
    Assert-That ($not.Count -eq 0) ('Parts of Windows that do not say "Keep": {0}' -f ($not -join ', '))
}
$green=@($scan.Records | Where-Object { $_.Publisher -match '^Microsoft' -and (& $label $_) -eq 'Turn off is fine' } | ForEach-Object { [string]$_.Name })
Assert-That ($green.Count -eq 0) ('From Microsoft, "Turn off is fine" right after the scan: {0}' -f ($green -join ', '))

# 2. The pieces.
$dirW=[Environment]::GetFolderPath('Windows'); $dirP=[Environment]::GetFolderPath('ProgramFiles'); $dirD=[Environment]::GetFolderPath('CommonApplicationData')+'\Microsoft\Windows Defender\Platform\4.18'
foreach($c in @(
    @("$dirW\System32\a.exe",'Microsoft Corporation','','',$true), @("$dirW\System32\a.exe",'Somebody','NotSigned','',$false), @("$dirW\System32\sub\a.exe",'Microsoft Corporation','NotSigned','',$false),
    @("$dirW\System32\sub\a.exe",'','Valid','Microsoft Windows',$true), @("$dirW\Temp\a.exe",'Microsoft Corporation','Valid','Microsoft Windows',$false), @("$dirW\System32\a.exe",'DTS Inc.','Valid','Microsoft Windows Hardware Compatibility Publisher',$false),
    @("$dirD\MsMpEng.exe",'Microsoft Corporation','Valid','Microsoft Windows',$true), @("$dirD\MsMpEng.exe",'Microsoft Corporation','NotSigned','',$false), @("$dirP\Microsoft Office\a.exe",'Microsoft Corporation','Valid','Microsoft Corporation',$false),
    @("$dirP\Windows Defender\a.exe",'Microsoft Corporation','Valid','CN=Microsoft Windows Publisher, O=Microsoft Corporation',$true), @('D:\x\svchost.exe','Microsoft Corporation','Valid','Microsoft Windows',$false), @('','','','',$false))){
    Assert-That ((Test-YumWindowsFile -Path $c[0] -Company $c[1] -Signature $c[2] -Signer $c[3]) -eq $c[4]) ('A file of Windows? {0}, {1}, {2} {3}' -f $c[0],$c[1],$c[2],$c[3])
}
Assert-That ((Get-YumServiceDllPath -ServiceName 'Themes') -match '(?i)\\system32\\themeservice\.dll$' -and (Get-YumServiceDllPath -ServiceName 'YUMRAM test, no service') -eq '') 'The file behind a service in svchost.exe is found.'
$sv="$dirW\System32\svchost.exe -k x"
Assert-That ((Test-YumServiceOfWindows -ServiceName 'Themes' -Path $sv -Company 'Microsoft Corporation') -and (Test-YumServiceOfWindows -ServiceName 'LSM' -Path '') -and -not (Test-YumServiceOfWindows -ServiceName 'x' -Path "$dirP\Somebody\a.exe" -Company 'Somebody' -Signature 'Valid' -Signer 'Somebody')) 'Services of Windows and of somebody else are told apart.'
$p=Test-YumScannerProtectedProcess -Name 'notepad' -Path "$dirW\System32\notepad.exe" -Company 'Microsoft Corporation' -ProcessId 77 -ForegroundPid 77 -GamePid 0
Assert-That ($p.Protected -and $p.Reason -ne 'Foreground application') ('A program of Windows that is in front: {0}' -f $p.Reason)
$k=Get-YumProcessKind -Name 'DefenderSessionHelper' -Path "$dirD\DefenderSessionHelper.exe" -Company 'Microsoft Corporation' -HasWindow $true -Shown 'Yes'
Assert-That ((Get-YumKindAdvice -Kind $k -Name 'DefenderSessionHelper' -Path "$dirD\DefenderSessionHelper.exe" -Company 'Microsoft Corporation').Label -eq 'Keep') ('Defender''s helper on "What''s running": {0}' -f $k)
$dllWas=${function:Get-YumServiceDllPath}
try{
    Set-Item function:script:Get-YumServiceDllPath -Value { param([string]$ServiceName) 'C:\Users\Public\x.dll' }
    Assert-That (-not (Test-YumServiceOfWindows -ServiceName 'x' -Path $sv -Company 'Microsoft Corporation')) 'Somebody else''s file inside svchost.exe is not a part of Windows.'
}finally{ Set-Item function:script:Get-YumServiceDllPath -Value $dllWas }
foreach($c in @(@('Service','Microsoft Corporation','Candidate',$false,'Your call'),@('Process','Microsoft Corporation','Safe to Manage',$false,'Your call'),@('Service','Unknown','Candidate',$false,'Your call'),@('Process','Unknown','Candidate',$false,'Turn off is fine'),
    @('Service','Somebody','Candidate',$false,'Turn off is fine'),@('Service','Microsoft Corporation','Candidate',$true,'Turn off is fine'),@('Process','Microsofter Ltd','Candidate',$false,'Turn off is fine'),@('Service','Microsoft Corporation','Protected',$false,'Keep'))){
    $x=[pscustomobject]@{Name='thing';Source=$c[0];Publisher=$c[1];Risk=$c[2];Category='Identified Applications';ManualOverride=$c[3]}; Limit-YumMicrosoftAdvice -Record $x
    Assert-That ((& $label $x) -eq $c[4]) ('{0} from {1}, {2}, chosen by hand {3}: "{4}"' -f $c[0],$c[1],$c[2],$c[3],(& $label $x))
}
$old=& $copy $parts['mpssvc']; foreach($x in 'ScanRisk','ScanKeep'){ $old.PSObject.Properties.Remove($x) }
foreach($x in @(@('Risk','Candidate'),@('Category','Identified Applications'),@('Placement','Identified Applications'),@('ActionLane','Candidate under memory pressure'),@('ResearchStatus','Organized'),@('ManualOverride',$false))){ $old|Add-Member -NotePropertyName $x[0] -NotePropertyValue $x[1] -Force }
Assert-That ((& $label $old) -eq 'Turn off is fine') 'That is what 5.29.0 saved.'
Assert-That (Test-YumSavedAnswersOld -Items @($parts['WinDefend'],$old)) 'A list from 5.29.0 is recognised.'
Assert-That (-not (Test-YumSavedAnswersOld -Items @($parts['WinDefend'])) -and -not (Test-YumSavedAnswersOld)) 'A list from this version, or none, is not checked again.'
Assert-That (-not (Test-YumSavedAnswerFits -Record $parts['mpssvc'] -Saved $old)) 'The wrong answer does not replace the "Keep" of the scan.'
$hand=& $copy $old; $hand.ManualOverride=$true
Assert-That (Test-YumSavedAnswerFits -Record $parts['mpssvc'] -Saved $hand) 'What the person chose stays.'
$fake=[pscustomobject]@{Name='tool';Source='Process';Path='D:\x\tool.exe';Publisher='Intel Corporation';Risk='Protected';ScanRisk='Protected';Reason='Driver or hardware component'}
Set-YumScanKeep -Records @($fake); Assert-That (Test-YumSavedAnswerFits -Record ([pscustomobject]@{Name='tool';Risk='Unknown';ScanKeep=$false;ClaimUnproven=$true}) -Saved $old) 'For a file that only calls itself Intel, the scan has no "Keep" to defend.'
$front=[pscustomobject]@{Name='notes';Source='Process';Path='D:\x\notes.exe';Publisher='Somebody';Risk='Protected';ScanRisk='Protected';Reason='Foreground application'}
Set-YumScanKeep -Records @($front); Assert-That (-not $front.ScanKeep) 'A program that was only in front is not protected for good.'
foreach($c in @(@('Protected Windows/security service','Microsoft Corporation',$true),@('Service reports it cannot be stopped','Microsoft Corporation',$true),@('Service reports it cannot be stopped','Somebody',$false),@('Built-in Windows component (x; signature kind System)','Microsoft',$true),@('Security software','Microsoft Corporation',$true),@('Security software','Bitdefender',$false),@('Game process detected','Valve',$false),@('Microsoft runtime or component other programs need','Microsoft Corporation',$false))){
    Assert-That ((Test-YumPartOfWindows -Record ([pscustomobject]@{Reason=$c[0];Publisher=$c[1]})) -eq $c[2]) ('Part of Windows? {0}, {1}' -f $c[0],$c[1])
}
$win=[Environment]::GetFolderPath('Windows'); $host1="$win\System32\svchost.exe -k netsvcs -p"
$gone={ param([string]$Source,[string]$Name,[string]$Path,[string]$Risk='Candidate',[bool]$Hand=$false) [pscustomobject]@{Source=$Source;Name=$Name;DisplayName=$Name;Path=$Path;Publisher='Microsoft Corporation';Risk=$Risk;Category='Identified Applications';ManualOverride=$Hand;Reason='Saved earlier; not running or installed right now.'} }
foreach($c in @(@((& $gone 'Service' 'Windows Update' $host1),'Corrected'),@((& $gone 'Service' 'Themes' $host1),'Corrected'),@((& $gone 'Process' 'RuntimeBroker' "$win\System32\RuntimeBroker.exe"),'Corrected'),@((& $gone 'Service' 'Some Windows Service' $host1),'Drop'),@((& $gone 'Service' 'Some Windows Service' $host1 'Review'),'Stays'),@((& $gone 'Service' 'Windows Update' $host1 'Candidate' $true),'Stays'),@((& $gone 'Process' 'RuntimeBroker' 'D:\x\RuntimeBroker.exe'),'Stays'),@((& $gone 'Program' 'Notes' 'D:\x'),'Stays'))){
    $did=Repair-YumSavedPart -Saved $c[0] -ServiceNames @{'Windows Update'='wuauserv';'Themes'='Themes'}
    Assert-That ($did -eq $c[1] -and ($did -ne 'Corrected' -or (& $label $c[0]) -eq 'Keep')) ('{0} at {1}, not running: {2}, "{3}"' -f $c[0].Name,$c[0].Path,$did,(& $label $c[0]))
}
Assert-That ((Get-YumKeepRepairText -Count 0) -eq '' -and (Get-YumKeepRepairText -Count 1) -eq 'We corrected wrong advice for 1 part of Windows. It says "Keep" again, so please leave it on.' -and (Get-YumKeepRepairText -Count 7) -eq 'We corrected wrong advice for 7 parts of Windows. They say "Keep" again, so please leave them on.') 'The words on the page.'

# 3. The page, with a list as 5.29.0 saved it.
$box=Join-Path $env:TEMP ('keepadvice-'+[guid]::NewGuid().ToString('N')); [void](New-Item -ItemType Directory -Path $box)
$script:Yum['IntelligenceDbFile']=Join-Path $box 'list.json'; $script:Yum.IntelligenceDb=$null; $script:Yum['IntelligencePreload']=$null
$pump={ param([scriptblock]$Until,[int]$Seconds) $end=(Get-Date).AddSeconds($Seconds)
    while(-not (& $Until) -and (Get-Date) -lt $end){ $f=New-Object System.Windows.Threading.DispatcherFrame; $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(100); $t.Tag=$f; $t.Add_Tick({param($s,$e) $s.Stop(); $s.Tag.Continue=$false}); $t.Start(); [System.Windows.Threading.Dispatcher]::PushFrame($f) }
    return [bool](& $Until) }
try{
    $here=@($parts.Keys | Where-Object { $null -ne $parts[$_].PSObject.Properties['StableIdentityKey'] })   # running on this machine
    $byHand=$here | Where-Object { $_ -notin 'mpssvc','WinDefend' } | Select-Object -Last 1
    Assert-That ($here.Count -ge 5) ('Enough of these services run here: {0}' -f ($here -join ', '))
    $items=@()
    foreach($n in $here){ $w=& $copy $parts[$n]; foreach($x in 'ScanRisk','ScanKeep'){ $w.PSObject.Properties.Remove($x) }
        foreach($x in @(@('Risk','Candidate'),@('Category','Identified Applications'),@('Placement','Identified Applications'),@('ActionLane','Candidate under memory pressure'),@('Recommendation','Candidate under memory pressure'),@('ResearchStatus','Organized'),@('ResearchComplete',$true),@('ManualOverride',($n -eq $byHand)))){ $w|Add-Member -NotePropertyName $x[0] -NotePropertyValue $x[1] -Force }; $items+=$w }
    $stopped=Get-Service -Name $script:YumProtectedServices -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Stopped' } | Select-Object -First 1; $more=0
    if($null -ne $stopped){ $w=& $gone 'Service' ([string]$stopped.DisplayName) $host1; $w|Add-Member -NotePropertyName Key -NotePropertyValue 'service|stopped'; $items+=$w; $more=1 }
    $w=& $gone 'Service' 'YUMRAM test, not a real service' $host1; $w|Add-Member -NotePropertyName Key -NotePropertyValue 'service|none'; $items+=$w
    [IO.File]::WriteAllText($script:Yum['IntelligenceDbFile'],([ordered]@{Version='1';Updated=(Get-Date).ToString('o');Items=$items}|ConvertTo-Json -Depth 8))
    $expect=$here.Count-1+$more

    Show-YumIntelligence
    $st=$script:Yum.IntelligenceWindow.Tag
    Assert-That ($st.Busy -and $st.KeepCheck -and @($st.Data.Records).Count -eq 0) 'The page checks by itself and shows nothing of the old list before that.'
    Assert-That (& $pump { -not $st.Busy } 150) 'The check finishes.'
    $errs=@($script:Logged | Where-Object { $_ -like 'ERROR*' }); Assert-That ($errs.Count -eq 0) ($errs -join ' / ')
    Assert-That (-not $st.ResearchBusy -and @($script:Logged | Where-Object { $_ -match 'Research queue prepared: 0 ' }).Count -eq 1) 'Nobody pressed anything, so nothing is looked up.'
    $find={ param([string]$Name) @($st.Data.Records | Where-Object { $_.Source -eq 'Service' -and $_.Name -eq $Name }) }
    foreach($n in $here){ $r=@(& $find $parts[$n].Name); $want=$(if($n -eq $byHand){'Turn off is fine'}else{'Keep'}); Assert-That ($r.Count -eq 1 -and (& $label $r[0]) -eq $want) ('{0} after the update: {1} time(s), "{2}" instead of "{3}"' -f $n,$r.Count,(& $label $r[0]),$want) }
    if($more){ $r=@(& $find ([string]$stopped.DisplayName)); Assert-That ($r.Count -eq 1 -and (& $label $r[0]) -eq 'Keep') ('{0}, which is stopped: "{1}"' -f $stopped.Name,(& $label $r[0])) }
    Assert-That (@(& $find 'YUMRAM test, not a real service').Count -eq 0) 'An answer nothing can check is not kept.'
    Assert-That ($st.KeepRepaired.Text -eq (Get-YumKeepRepairText -Count $expect) -and [string]$st.KeepRepaired.Visibility -eq 'Visible') ('The line for {0}: "{1}"' -f $expect,$st.KeepRepaired.Text)
    $file=[IO.File]::ReadAllText($script:Yum['IntelligenceDbFile'])|ConvertFrom-Json
    Assert-That (-not (Test-YumSavedAnswersOld -Items @($file.Items)) -and @($file.Items | Where-Object { $_.Name -eq $parts[$here[0]].Name -and $_.Risk -eq 'Protected' }).Count -eq 1) 'The right answers are saved.'

    # The button "Look this item up again", for the firewall and Defender (or what runs of them here).
    foreach($n in @($here | Where-Object { $_ -in 'mpssvc','WinDefend','RpcSs' })){
        $r=@(& $find $parts[$n].Name)[0]
        if(-not $st.ListView.Items.Contains($r)){ Set-YumIntelligenceFilter -State $st -Name 'All Items'; Update-YumIntelligenceList -State $st -Force }
        $st.ListView.SelectedItem=$r; Assert-That ($null -ne $st.ListView.SelectedItem -and $st.ListView.SelectedItem.Name -eq $parts[$n].Name) ('{0} can be picked in the list.' -f $n)
        $st.ResearchSelected.IsEnabled=$true
        $st.ResearchSelected.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
        Assert-That $st.ResearchBusy ('The button starts a look-up of {0}.' -f $n)
        Assert-That (& $pump { -not $st.ResearchBusy } 120) ('The look-up of {0} finishes.' -f $n)
        $r=@(& $find $parts[$n].Name)[0]
        Assert-That ([string]$r.ResearchRunDisposition -eq 'Researched' -and (& $label $r) -eq 'Keep') ('{0} after "Look this item up again": {1}, "{2}"' -f $n,$r.ResearchRunDisposition,(& $label $r))
        Write-Host ('  {0}: the button was pressed, it says "{1}"' -f $n,(& $label $r))
    }
    # The next visit takes the line away once it has been seen; the next start checks nothing.
    $st.KeepRepairSeen=$false; Show-YumKeepRepair -State $st -Count 0; Assert-That ([string]$st.KeepRepaired.Visibility -eq 'Visible') 'Not seen yet: the line stays.'
    $st.KeepRepairSeen=$true; Show-YumKeepRepair -State $st -Count 0; Assert-That ([string]$st.KeepRepaired.Visibility -eq 'Collapsed') 'Seen: gone.'
    $st.Timer.Stop(); $script:Yum.IntelligenceWindow=$null; $script:Yum.IntelligenceDb=$null
    Show-YumIntelligence; $st2=$script:Yum.IntelligenceWindow.Tag; $st2.Timer.Stop()
    Assert-That (-not $st2.Busy -and -not $st2.KeepCheck -and @($st2.Data.Records).Count -gt 0 -and [string]$st2.KeepRepaired.Visibility -eq 'Collapsed') 'The next start shows the list at once and says nothing.'
}finally{ Remove-Item -LiteralPath $box -Recurse -Force -ErrorAction SilentlyContinue }
Write-Host ('KeepAdviceTest passed. The scan protects {0} things here; {1} answers were put right, one chosen by hand stayed.' -f $keeps.Count,$expect)
