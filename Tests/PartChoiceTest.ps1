#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (D-047, addendum 4): "What's on my PC" tells the person about each choice by hand after which a part of Windows didn't say
# "Keep" or "Careful". The notice stays until one of its two buttons is pressed; each says what it did, and one that couldn't be saved
# changes nothing. Made-up entries in a folder of its own; the page is built, but not shown. How it gets there from a used 5.29.0,
# with the real scan: KeepAdvicePageTest.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'App\Bootstrap.ps1'); Initialize-YumConfig
. (Join-Path $root 'Core\Research.ps1')
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
$script:Yum.Config.Logging=$false; $script:Yum.Config['EnableOnlineResearch']=$false
Set-Item function:script:Save-YumConfig -Value { }
Set-Item function:script:Enter-YumPage -Value { $true }
$script:Logged=New-Object System.Collections.Generic.List[string]
Set-Item function:script:Write-YumLog -Value { param([string]$Message) $script:Logged.Add($Message) }
Set-Item function:script:Write-YumLogException -Value { param($Context,$Exception) $script:Logged.Add('ERROR '+$Context+': '+$Exception) }
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
$label={ param($Record) [string](Get-YumRecordAdvice -Record $Record).Label }
$box=Join-Path $env:TEMP ('partchoice-'+[guid]::NewGuid().ToString('N')); [void](New-Item -ItemType Directory -Path $box)
$configWas=$script:Yum.ConfigDirectory
try{
    $script:Yum.ConfigDirectory=$box; $script:Yum['ManualOrganizationsCache']=$null
    $script:Yum['IntelligenceDbFile']=Join-Path $box 'list.json'; $script:Yum.IntelligenceDb=$null; $script:Yum['IntelligencePreload']=$null
    $svchost="$env:SystemRoot\System32\svchost.exe -k netsvcs -p"
    # name, part of Windows, the choice (stored name), its risk, expected: the choice's name on the page and what the page then said ('' = no notice)
    $rows=@(
        @('Test service A',$true,'Identified Applications','App','Turn off is fine'),
        @('Test service B',$true,'User Background Apps','Background app','Turn off is fine'),
        @('Test service C',$true,'Startup Inventory','Starts with Windows','Your call'),
        @('Test service D',$true,'Security','',''),
        @('Test service E',$true,'Drivers / Hardware','',''),
        @('Test service F',$true,'Unknown / Quarantine','',''),
        @('Test service G',$false,'Identified Applications','',''),
        @('Test service H',$true,'','',''))
    $items=@(foreach($c in $rows){
        $r=[pscustomobject]@{Key=('service|'+$c[0]);Source='Service';Name=$c[0];DisplayName=$c[0];Publisher='Microsoft Corporation';Path=$svchost;Category='Windows System Components';Risk='Protected';ScanRisk='Protected';ScanKeep=$true;PartWindows=$c[1];Reason='Part of Windows';Advice='';Case='';ManualOverride=$false;ManualOrganizationUpdated='';Live=$false;StateText='Saved';Memory='—';CPU='—';PID='—';Placement='';ActionLane='';Recommendation='';Confidence=98}
        [void](Ensure-YumIntelligenceRecordSchema -Record $r)
        if($c[2]){ [void](Set-YumManualOrganization -Item $r -Category $c[2] -Placement $c[2] -ActionLane 'x'); [void](Apply-YumManualOrganizationToRecord -Record $r); Assert-That ([bool]$r.ManualOverride) ('{0} is marked by hand.' -f $c[0]) }
        $r })
    [IO.File]::WriteAllText($script:Yum['IntelligenceDbFile'],([ordered]@{Version='1';Updated=(Get-Date).ToString('o');Items=$items}|ConvertTo-Json -Depth 8))
    $open={ # as after a start of YUMRAM: nothing in memory
        $script:Yum.IntelligenceWindow=$null; $script:Yum.IntelligenceDb=$null; $script:Yum['ManualOrganizationsCache']=$null
        Show-YumIntelligence; $s=$script:Yum.IntelligenceWindow.Tag; if($null -ne $s.Timer){ $s.Timer.Stop() }; Assert-That (-not $s.Busy) 'No scan starts by itself.'; $s }
    $cards={ param($State) ,@($State.PartNotices.ItemsSource | Where-Object { $null -ne $_ }) }
    $names={ param($State) (@((& $cards $State) | ForEach-Object { $_.Name -replace '^Test service ' } | Sort-Object) -join '') }
    $record={ param($State,[string]$Name) @($State.Data.Records | Where-Object { $_.Name -eq $Name })[0] }
    $all={ param($State,[string]$Name) $r=& $record $State $Name; @($r.PSObject.Properties | Sort-Object Name | ForEach-Object { '{0}={1}' -f $_.Name,($_.Value | ConvertTo-Json -Depth 4 -Compress) }) }   # every field, whatever its place
    # A real press of a real button on the page.
    $press={ param($State,[string]$Name,[string]$Which)
        $State.PartNotices.Measure((New-Object System.Windows.Size 900,2000)); $State.PartNotices.Arrange((New-Object System.Windows.Rect 0,0,900,2000)); $State.PartNotices.UpdateLayout()
        $item=@((& $cards $State) | Where-Object { $_.Name -eq $Name })[0]; $from=$State.PartNotices.ItemContainerGenerator.ContainerFromItem($item); Assert-That ($null -ne $from) ('The notice for {0} is on the page.' -f $Name)
        $todo=New-Object System.Collections.Queue; $todo.Enqueue($from); $found=$null; $n=0
        while($todo.Count){ $v=$todo.Dequeue(); if($v -is [System.Windows.Controls.Button]){ $n++; if([string]$v.Content -ceq $Which){ $found=$v } }; for($i=0;$i -lt [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($v);$i++){ $todo.Enqueue([System.Windows.Media.VisualTreeHelper]::GetChild($v,$i)) } }
        Assert-That ($null -ne $found -and $n -eq 2) ('Two buttons, one of them "{0}": {1}' -f $Which,$n)
        $found.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
        return @((& $cards $State) | Where-Object { $_.Name -eq $Name })[0] }

    # 1. Which choices get a notice, and its words.
    $st=& $open
    Assert-That ((& $names $st) -eq 'ABC' -and [string]$st.PartNotices.Visibility -eq 'Visible') ('A notice for each choice after which it didn''t say "Keep" or "Careful": {0} ({1} entries)' -f (& $names $st),@($st.Data.Records).Count)
    foreach($c in @($rows | Where-Object { $_[3] })){
        $n=@((& $cards $st) | Where-Object { $_.Name -eq $c[0] })[0]
        Assert-That ($n.Title -ceq ('{0} is a part of Windows' -f $c[0]) -and $n.Said -ceq ('You marked it as "{0}". YUMRAM then said "{1}". That advice was wrong: please leave it on.' -f $c[3],$c[4])) ('{0}: {1}' -f $c[0],$n.Said)
        Assert-That ($n.Did -ceq 'Your choice didn''t turn anything off. At most, YUMRAM freed some of its memory. If you turned it off yourself, please turn it back on in Windows.' -and $n.Open -eq 'Visible' -and $n.Done -eq 'Collapsed') ('{0}: the rest of its words' -f $c[0])
    }
    Show-YumPartNotices -State $st; Assert-That ((& $names $st) -eq 'ABC') 'Leaving the page and coming back is not an answer.'
    $st=& $open; Assert-That ((& $names $st) -eq 'ABC' -and (Load-YumManualOrganizations).Count -eq 7) 'Neither is closing YUMRAM, and nothing has changed.'

    # 1b. Q-165: the box "Details" of a selected entry has no inner word for its risk; an old saved reason is shown in the new words.
    $was=$st.Data.Records
    foreach($why in 'Known optional background application','This name is on YUMRAM''s own list of background programs'){
        $r=[pscustomobject]@{Key='process|qa helper';Source='Process';Name='QA helper';DisplayName='QA helper';Publisher='Somebody';Path='D:\QA\helper.exe';Category='Apps';Placement='Apps';Risk='Safe to Manage';ScanRisk='Safe to Manage';ScanKeep=$false;PartWindows=$false;Reason=$why;Advice='';Case='';ManualOverride=$false}
        [void](Ensure-YumIntelligenceRecordSchema -Record $r); $st.ListView.SelectedItem=$null; $st.Data.Records=[object[]]@($r); Update-YumIntelligenceList -State $st -Force; $st.ListView.SelectedIndex=0
        $box2=[string]$st.Details.Text; Assert-That ($box2 -match '(?m)^Name: QA helper\r?$' -and $box2 -match '(?m)^Why: This name is on YUMRAM''s own list of background programs\r?$' -and $box2 -match '(?m)^Sources: ' -and $box2 -notmatch '(?i)risk:|safe to manage|optional') ('The box "Details": {0}' -f $box2)
    }
    $st.ListView.SelectedItem=$null; $st.Data.Records=$was; Update-YumIntelligenceList -State $st -Force

    # 2. Saving fails, once for each of the two files: it says so, and nothing has changed.
    foreach($which in 'Save-YumIntelligenceDb','Save-YumManualOrganizations'){
        $was=(Get-Item ('function:'+$which)).ScriptBlock; $script:failOnce=$true; $script:failReal=$was
        Set-Item ('function:script:'+$which) -Value { param([hashtable]$Database,[hashtable]$Organizations) if($script:failOnce){ $script:failOnce=$false; return $false }; if($null -ne $Database){ & $script:failReal -Database $Database }else{ & $script:failReal -Organizations $Organizations } }
        try{ foreach($b in 'Set to Keep','Leave my choice'){
            $script:failOnce=$true; $before=& $all $st 'Test service A'; $n=& $press $st 'Test service A' $b
            Assert-That ($n.Result -ceq 'That didn''t save. Nothing was changed. Please try again.' -and $n.Open -eq 'Visible' -and $n.Done -eq 'Visible') ('{0} fails, "{1}": {2}' -f $which,$b,$n.Result)
            $diff=@(Compare-Object $before (& $all $st 'Test service A') -CaseSensitive); $left=(Load-YumManualOrganizations -Force).Count
            Assert-That ($diff.Count -eq 0 -and $left -eq 7) ('{0} fails, "{1}": as it was; choices {2}, different: {3}' -f $which,$b,$left,(@($diff | ForEach-Object { $_.SideIndicator+$_.InputObject }) -join ' | '))
            Assert-That (@((Load-YumManualOrganizations).Values | Where-Object { $null -ne $_.PSObject.Properties['PartAnswered'] }).Count -eq 0) ('{0} fails, "{1}": not marked as answered' -f $which,$b)
        } }finally{ Set-Item ('function:script:'+$which) -Value $was }
    }
    Assert-That (@($script:Logged | Where-Object { $_ -like 'ERROR The answer about a part of Windows*' }).Count -eq 4 -and @($script:Logged | Where-Object { $_ -like 'ERROR*' }).Count -eq 4) ('Only those failures are in the log: {0}' -f (@($script:Logged | Where-Object { $_ -like 'ERROR*' }) -join ' / ')); $script:Logged.Clear()

    # 3. "Set to Keep": the choice is gone, the advice for parts of Windows applies.
    $n=& $press $st 'Test service A' 'Set to Keep'; $r=& $record $st 'Test service A'
    Assert-That ($n.Result -ceq 'Test service A now says "Keep".' -and $n.Open -eq 'Collapsed' -and $n.Done -eq 'Visible') ('It says what it did: {0}' -f $n.Result)
    Assert-That ((& $label $r) -eq 'Keep' -and -not [bool]$r.ManualOverride -and [string]$r.Risk -eq 'Protected' -and $null -eq (Get-YumManualOrganization -Item $r) -and (Load-YumManualOrganizations -Force).Count -eq 6) ('And did it: "{0}"' -f (& $label $r))
    # 4. "Leave my choice": the choice and its label stay.
    $n=& $press $st 'Test service B' 'Leave my choice'; $r=& $record $st 'Test service B'
    Assert-That ($n.Result -ceq 'Nothing was changed. Test service B is still marked as "Background app".' -and $n.Open -eq 'Collapsed') ('It says what it did: {0}' -f $n.Result)
    Assert-That ((& $label $r) -eq 'Turn off is fine' -and [bool]$r.ManualOverride -and [string](Get-YumManualOrganization -Item $r).Risk -eq 'Candidate') 'The choice is as it was.'
    # 5. Answered notices don't come back, neither on the next visit nor after a start; the third one is still open.
    Show-YumPartNotices -State $st; Assert-That ((& $names $st) -eq 'C') ('On the next visit: {0}' -f (& $names $st))
    $st=& $open; Assert-That ((& $names $st) -eq 'C' -and (& $label (& $record $st 'Test service A')) -eq 'Keep' -and (& $label (& $record $st 'Test service B')) -eq 'Turn off is fine') ('After a start: {0}' -f (& $names $st))
    [void](Refresh-YumIntelligenceView -State $st); Show-YumPartNotices -State $st; Assert-That ((& $names $st) -eq 'C') 'Nor when the list is read again.'
    [void](& $press $st 'Test service C' 'Set to Keep'); Show-YumPartNotices -State $st; Assert-That ((& $cards $st).Count -eq 0 -and [string]$st.PartNotices.Visibility -eq 'Collapsed') 'All answered: nothing is left on the page.'
    # 6. A new choice for the same part is a new question.
    $r=& $record $st 'Test service A'; Start-Sleep -Milliseconds 20; [void](Set-YumManualOrganization -Item $r -Category 'Identified Applications' -Placement 'Identified Applications' -ActionLane 'x'); [void](Apply-YumManualOrganizationToRecord -Record $r)
    Assert-That (Test-YumPartChoiceOpen -Record $r) 'Marked again later: asked again.'
    # Something chosen by hand that isn't running: is it a part of Windows? Asked once, of the service or the file itself.
    $some=Get-Service -Name 'EventLog'; $gone={ param($Source,$Name,$Path) [pscustomobject]@{Source=$Source;Name=$Name;Path=$Path;Publisher='Microsoft Corporation';Risk='Candidate';ManualOverride=$true} }
    Assert-That ([string](Get-YumSavedPartReason -Saved (& $gone 'Service' $some.DisplayName $svchost) -ServiceNames @{$some.DisplayName='EventLog'}) -ne '') 'The event log is a part of Windows.'
    Assert-That ([string](Get-YumSavedPartReason -Saved (& $gone 'Service' 'YUMRAM test, no such service' $svchost)) -eq '' -and [string](Get-YumSavedPartReason -Saved (& $gone 'Process' 'tool' 'C:\Users\Public\tool.exe')) -eq '') 'A name or a maker in the entry shows nothing.'
    # 7. Nothing here turns a service or a program on or off.
    foreach($f in 'Set-YumPartAnswer','Show-YumPartNotices','Set-YumPartNoticeAnswer','Set-YumPartKeep'){ Assert-That ((Get-Item ('function:'+$f)).ScriptBlock.ToString() -notmatch '(Start|Stop|Set|Suspend|Restart)-(Service|Process)|Kill\(|\bsc\.exe|Remove-Item') ('{0} only changes the list.' -f $f) }
    Assert-That (@($script:Logged | Where-Object { $_ -like 'ERROR*' }).Count -eq 0) (@($script:Logged | Where-Object { $_ -like 'ERROR*' }) -join ' / ')
    Assert-That (@($script:Logged | Where-Object { $_ -match 'Test service' }).Count -eq 0) 'The log names nothing.'
}finally{ $script:Yum.ConfigDirectory=$configWas; $script:Yum['ManualOrganizationsCache']=$null; Remove-Item -LiteralPath $box -Recurse -Force -ErrorAction SilentlyContinue }
Write-Host 'PartChoiceTest passed: 8 entries, 3 notices, both buttons, 4 failed saves, three starts.'
