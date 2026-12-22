#requires -Version 5.1
# Q-019 (CEO, 22 Dec 2026): from 5.29.3 on games are noticed with Automatic care off too. Someone who said yes to sharing
# earlier, but from whose PC no game was ever sent, sees once what is sent, with "Stop sharing", before the first game goes out.
#  1  who gets the notice, and who does not
#  2  no game is sent before it, not while it is open, and never because of a hidden window or during a game
#  3  it counts as seen after 2 seconds in one piece in front, or after a button or the X; YUMRAM closing does not count
#  4  "OK" sends what waited, once; "Stop sharing" sends nothing and drops it; the notice about new numbers never follows
#  5  the words, in the window and in Settings
#  6  the real window (only on GitHub: it opens on the screen)
# Stand-ins only: nothing is sent, no file outside a temp folder.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false; $script:Yum.Config['CommunityEndpoint']=''
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('yum-firstsend-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp | Out-Null
$savedDir=$script:Yum.ConfigDirectory
try{
    $script:Yum.ConfigDirectory=$tmp
    $script:Logged=New-Object System.Collections.Generic.List[string]
    function Write-YumLog { param([string]$Message) $script:Logged.Add($Message) }
    function Update-YumConfigValue { param($Name,$Value) $script:Yum.Config[$Name]=$Value }
    function Show-YumToast { param($Kind,$Text) }
    function Get-YumCommunityMachine { [pscustomobject]@{Cpu='AMD Ryzen 7 5800H';CpuKey='amd ryzen 7 5800h';Cores=8;Threads=16;Hybrid=$false;Laptop=$true;Windows='Windows 11 build 26300'} }
    function Get-YumCommunityGpuName { 'X' }
    function Get-YumCommunityRamGB { 16 }
    $script:Sent=New-Object System.Collections.Generic.List[object]
    function Send-YumCommunityResults { param($Payload,$Poster) $script:Sent.Add(((ConvertTo-YumCommunityText -Payload $Payload) | ConvertFrom-Json)); return [pscustomobject]@{Success=$true;Reason='ok'} }
    $c=$script:Yum.Config
    $ses={ param($name,[int]$minutesAgo,[bool]$local=$false) [ordered]@{Name=$name;Local=$local;Started=[datetime]::UtcNow.AddMinutes(-$minutesAgo).ToString('o');Minutes=30;StartAvailableGB=8.2;MinAvailableGB=3.1;TopUps=1;FreedGB=0.4;CpuAvg=30;CpuMax=70;GpuMax=90;MaxTempC=80;Priority='Raised';OnBattery=$false;GpuState='Good';CareLevel='Balanced';PowerMode='Balanced';VramPeakPct=81;CommitPeakPct=57} }
    $save={ param([object[]]$list) ConvertTo-Json -InputObject $list -Depth 4 | Set-Content -LiteralPath (Join-Path $tmp 'game-sessions.json') -Encoding UTF8 }
    $shown=[pscustomobject]@{IsVisible=$true;WindowState=[System.Windows.WindowState]::Normal}
    # an earlier yes, no game ever sent, one game waiting, the window on screen
    $reset={
        foreach($k in @($c.Keys | Where-Object { $_ -like 'Community*' })){ $c.Remove($k) }
        $c['CommunityEndpoint']='https://results.example.test'; $c['CommunityShareResults']=$true; $c['CommunityShareAsked']=$true; $c['CommunityGamesListVersion']=$script:YumGamesShareListVersion
        foreach($k in 'CommunityReAskQueued','CommunityGamesPending','CommunityFirstSendOpen','ExitRequested'){ $script:Yum[$k]=$null }
        $script:Yum.Window=$shown; $script:Yum.GameSession=$null; $script:Sent.Clear(); $script:Logged.Clear(); & $save @((& $ses 'Game One' 40))
    }
    $realDialog=${function:Show-YumCommunityShareDialog}
    # the stand-in answers the way the real window does: through Complete-YumFirstSendNotice
    $script:Dlg=New-Object System.Collections.Generic.List[object]; $script:Press='OK'; $script:SentWhileOpen=$null
    function Show-YumCommunityShareDialog {
        param($Reason,$Games,$Bench,[switch]$ViewOnly,[switch]$ReAsk,[switch]$FirstSend)
        $script:Dlg.Add([pscustomobject]@{First=[bool]$FirstSend;ReAsk=[bool]$ReAsk;Games=$Games})
        if(-not $FirstSend){ if($ReAsk){ [void](Set-YumShareNoticeShown) }; return $true }
        if($script:Press -eq 'Fails'){ return $false }
        $st=@{Yes=($script:Press -eq 'OK');Off=($script:Press -eq 'Stop');Seen=$false;Since=$null}
        $script:Yum['CommunityFirstSendOpen']=$true; $script:SentWhileOpen=Send-YumCommunityGamesNow; $script:Yum['CommunityFirstSendOpen']=$false
        return (Complete-YumFirstSendNotice -State $st)
    }

    # ---- 1: who gets it
    & $reset; Assert-That (Test-YumFirstSendNoticeWaiting) 'An earlier yes and no game ever sent: the notice waits.'
    foreach($no in @(@{K='CommunityShareResults';V=$false;N='sharing off'},@{K='CommunityEndpoint';V='';N='no results server'},@{K='CommunityFirstSendNotice';V=$true;N='already seen'},@{K='CommunityGamesSentThrough';V='2026-12-20T10:00:00Z';N='a game was sent before'},@{K='CommunityLastSharedWhat';V='games:2';N='the last send had games'},@{K='CommunityLastSharedWhat';V='games';N='an old record of a game send'})){
        & $reset; $c[$no.K]=$no.V; Assert-That (-not (Test-YumFirstSendNoticeWaiting)) ('No notice: {0}.' -f $no.N)
    }
    & $reset; $c['CommunityLastSharedWhat']='bench'; Assert-That (Test-YumFirstSendNoticeWaiting) 'Only "Measure games" results were sent: the notice still comes before the first game.'
    & $reset; $c['CommunityShareResults']=$false; $c['CommunityShareAsked']=$false; Set-YumCommunityChoice -On $true
    Assert-That (-not (Test-YumFirstSendNoticeWaiting) -and $script:Sent.Count -eq 1) 'A yes given now showed everything already: no second window, and it is sent.'

    # ---- 2: nothing goes out before it
    & $reset; $r=Send-YumCommunityGamesNow
    Assert-That (-not [bool]$r.Tried -and $script:Sent.Count -eq 0 -and $r.Reason -match 'shown once what is sent') 'A send before the notice does nothing and says why.'
    foreach($st in @(@{W=$null;G=$null;N='tray only'},@{W=[pscustomobject]@{IsVisible=$false;WindowState=[System.Windows.WindowState]::Normal};G=$null;N='hidden'},@{W=[pscustomobject]@{IsVisible=$true;WindowState=[System.Windows.WindowState]::Minimized};G=$null;N='minimized'},@{W=$shown;G=[pscustomobject]@{Name='Game'};N='a game runs'})){
        & $reset; $script:Dlg.Clear(); $script:Yum.Window=$st.W; $script:Yum.GameSession=$st.G
        Assert-That (-not (Invoke-YumCommunityAfterGame) -and $script:Dlg.Count -eq 0 -and $script:Sent.Count -eq 0 -and (Test-YumFirstSendNoticeWaiting)) ('{0}: no notice, nothing sent, it waits.' -f $st.N)
    }
    & $reset; $script:Dlg.Clear(); & $save @((& $ses 'Own Game' 40 $true))
    Assert-That ((Invoke-YumCommunityAfterGame) -and $script:Dlg.Count -eq 0 -and (Test-YumFirstSendNoticeWaiting)) 'Only a game that is never shared: no notice.'
    & $reset; Assert-That ((Request-YumShareReAskAtStart) -and [bool]$script:Yum['CommunityGamesPending'] -and @($script:Logged | Where-Object { $_ -match 'YUMRAM shows once what is sent' }).Count -eq 1) 'At the start a waiting game queues the notice, and the log says it once.'
    & $reset; & $save @(); Assert-That (-not (Request-YumShareReAskAtStart) -and -not [bool]$script:Yum['CommunityGamesPending']) 'At the start with nothing to send: nothing is queued.'

    # ---- 3: when it counts as seen
    & $reset; $t=[datetime]::UtcNow; $s=@{Seen=$false;Since=$null;Off=$false;Yes=$false}
    Assert-That (-not (Update-YumFirstSendNoticeSeen -State $s -OnScreen $true -Now $t) -and -not (Update-YumFirstSendNoticeSeen -State $s -OnScreen $true -Now $t.AddSeconds(1.9)) -and (Test-YumFirstSendNoticeWaiting)) 'Not after 1.9 seconds.'
    Assert-That (-not (Update-YumFirstSendNoticeSeen -State $s -OnScreen $false -Now $t.AddSeconds(1.95)) -and -not (Update-YumFirstSendNoticeSeen -State $s -OnScreen $true -Now $t.AddSeconds(5)) -and (Test-YumFirstSendNoticeWaiting)) 'Hidden in between: it starts from zero.'
    Assert-That ((Update-YumFirstSendNoticeSeen -State $s -OnScreen $true -Now $t.AddSeconds(7)) -and -not (Test-YumFirstSendNoticeWaiting)) 'After 2 seconds in one piece it counts.'
    & $reset; $c['CommunityGamesListVersion']=$null; Set-YumFirstSendNoticeSeen
    Assert-That (-not (Test-YumFirstSendNoticeWaiting) -and (Test-YumGamesShareListAgreed) -and @($script:Logged | Where-Object { $_ -match 'Sharing notice shown' }).Count -eq 1) 'Seen: it does not come again, the list it showed counts, and the log says it once.'
    & $reset; $script:Yum['ExitRequested']=$true
    Assert-That (-not (Complete-YumFirstSendNotice -State @{Seen=$false;Since=$null;Off=$false;Yes=$false}) -and (Test-YumFirstSendNoticeWaiting) -and [bool]$c['CommunityShareResults']) 'YUMRAM closed it: not seen, sharing stays as it was, it comes again.'
    & $reset; Assert-That ((Complete-YumFirstSendNotice -State @{Seen=$false;Since=$null;Off=$false;Yes=$false}) -and -not (Test-YumFirstSendNoticeWaiting) -and [bool]$c['CommunityShareResults']) 'Closed with the X right away: seen, and sharing stays on.'

    # ---- 4: the two answers
    & $reset; $script:Dlg.Clear(); $script:Press='OK'
    Assert-That ((Invoke-YumCommunityAfterGame) -and $script:Dlg.Count -eq 1 -and $script:Dlg[0].First -and @($script:Dlg[0].Games.Games).Count -eq 1) 'A calm moment: the notice, with the game that waits.'
    Assert-That (-not [bool]$script:SentWhileOpen.Tried -and $script:Sent.Count -eq 1 -and [string]@($script:Sent[0].Games)[0].Game -eq 'Game One') 'Nothing while it is open; after OK the game goes out.'
    & $save @((& $ses 'Game One' 40),(& $ses 'Game Two' 5)); $c['CommunityLastGamesSendAt']=$null
    Assert-That ((Invoke-YumCommunityAfterGame) -and $script:Dlg.Count -eq 1 -and $script:Sent.Count -eq 2) 'The next game is sent without a window: it comes once.'
    & $reset; $script:Dlg.Clear(); $script:Press='Stop'
    Assert-That ((Invoke-YumCommunityAfterGame) -and $script:Sent.Count -eq 0 -and -not [bool]$c['CommunityShareResults']) '"Stop sharing": nothing is sent and sharing is off.'
    $script:Yum['CommunityReAskQueued']=$null
    Assert-That (-not (Request-YumShareReAskAtStart) -and -not (Test-YumShareReAskWaiting) -and -not (Test-YumShareOffByUpdate)) 'After "Stop sharing" no other question comes.'
    Set-YumCommunityChoice -On $true; Assert-That ($script:Sent.Count -eq 0) 'On again later: a game from before "Stop sharing" is never sent.'
    # the 5.29.1 notice about new numbers waits too: only one window, and it counts for both
    foreach($press in 'OK','Stop'){
        & $reset; $c['CommunityGamesListVersion']=$null; $script:Dlg.Clear(); $script:Press=$press
        Assert-That (-not (Test-YumShareReAskWaiting)) 'Both waiting: only the notice before the first game counts.'
        [void](Invoke-YumCommunityAfterGame); $c['CommunityLastGamesSendAt']=$null; [void](Invoke-YumCommunityAfterGame)
        Assert-That ($script:Dlg.Count -eq 1 -and $script:Dlg[0].First -and (Test-YumGamesShareListAgreed)) ('{0}: one window, the newest list counts as seen.' -f $press)
        if($press -eq 'OK'){ Assert-That (@($script:Sent[0].Games)[0].PSObject.Properties.Name -contains 'PowerMode') 'OK: sent with the whole list the notice showed.' }
        $script:Yum['CommunityReAskQueued']=$null; Assert-That (-not (Request-YumShareReAskAtStart) -or $press -eq 'OK') ('{0}: nothing comes at the next start.' -f $press)
        Assert-That (-not (Test-YumShareReAskWaiting) -and -not (Test-YumFirstSendNoticeWaiting)) ('{0}: neither notice waits any more.' -f $press)
    }
    & $reset; $script:Press='Fails'; Assert-That ((Invoke-YumCommunityAfterGame) -and $script:Sent.Count -eq 0 -and (Test-YumFirstSendNoticeWaiting)) 'A window that fails: nothing is sent, it still waits.'
    # Settings' button opens the same notice; what waited goes out afterwards
    & $reset; $script:Dlg.Clear(); $script:Press='OK'
    Assert-That ((Invoke-YumShareReview) -and $script:Dlg.Count -eq 1 -and $script:Dlg[0].First -and [bool]$script:Yum['CommunityGamesPending']) 'Settings: the same notice, then the waiting game is queued.'

    # ---- 5: the words
    & $reset; $p=Get-YumSharePayloads; $w=Get-YumCommunityShareDialogText -FirstSend -Games $p.Games -Bench $p.Bench
    Assert-That ($w.Head -eq 'Before your first game results are shared' -and $w.Yes -eq 'OK' -and $w.No -eq 'Stop sharing' -and (@($w.Buttons) -join ',') -eq 'No,Yes') 'Title and buttons.'
    Assert-That ($w.Intro -match '^You said yes to sharing your game results\. No game has been sent from this PC so far\.' -and $w.Intro -match 'Everything that is sent is shown below, nothing else\.$' -and $w.Data -match 'Game One') 'The text says why it comes, and shows the game.'
    Assert-That ($w.How -match 'If you close this window, sharing stays on, because you said yes to it\. To stop, press "Stop sharing" here') 'It says what closing it does.'
    Assert-That ((Get-YumCommunityShareStatusText) -match '^On\. Before the first game goes out, YUMRAM shows you once what is sent') 'Settings says it waits.'
    $btn=[pscustomobject]@{Content='';Visibility=''}; Update-YumShareSettingsRow -Last $null -Button $btn
    Assert-That ($btn.Visibility -eq 'Visible' -and $btn.Content -match '^Show what is sent') 'Settings: the button is there.'
    $c['CommunityFirstSendNotice']=$true; Update-YumShareSettingsRow -Last $null -Button $btn
    Assert-That ($btn.Visibility -eq 'Collapsed' -and (Get-YumCommunityShareStatusText) -notmatch 'Before the first game') 'Seen: button and line are gone.'

    # ---- 6: the real window
    if($env:GITHUB_ACTIONS -eq 'true'){
        ${function:Show-YumCommunityShareDialog}=$realDialog
        Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
        # a real main window behind it; one timer acts on the open notice like a person would
        [void](Initialize-YumTheme)
        $main=New-Object System.Windows.Window; $main.Title='first send test'; $main.Width=900; $main.Height=700; $main.Show(); $main.Activate() | Out-Null
        $script:Act=@{Main=$main;After=0.0;Do='';Opened=$null;SeenAt=$null;SentOpen=$null;Found=$false}
        $ticker=New-Object System.Windows.Threading.DispatcherTimer; $ticker.Interval=[TimeSpan]::FromMilliseconds(100)
        $ticker.Add_Tick({
            $a=$script:Act; $d=@($a.Main.OwnedWindows)[0]; if($null -eq $d){ return }
            if($null -eq $a.Opened){ $a.Opened=[datetime]::UtcNow; $a.Found=$true; [void]$d.Activate() }
            $sec=([datetime]::UtcNow-$a.Opened).TotalSeconds
            if($null -eq $a.SeenAt -and -not (Test-YumFirstSendNoticeWaiting)){ $a.SeenAt=$sec; $a.SentOpen=[bool](Send-YumCommunityGamesNow).Tried }
            if($sec -lt $a.After){ return }
            if($a.Do -eq 'Close'){ $d.Close(); return }
            if($a.Do -eq 'Exit'){ $script:Yum['ExitRequested']=$true; $d.Close(); return }
            $d.FindName($a.Do).RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
        })
        $open={ param([string]$do,[double]$after) & $reset; $script:Yum.Window=$main; foreach($k in 'Opened','SeenAt','SentOpen'){ $script:Act[$k]=$null }; $script:Act.Found=$false; $script:Act.Do=$do; $script:Act.After=$after; $ticker.Start(); try{ return [bool](Show-YumCommunityShareDialog -FirstSend -Games (Get-YumSharePayloads).Games) }finally{ $ticker.Stop() } }
        try{
            $on=& $open 'Yes' 4
            Assert-That ($script:Act.Found -and $on -and $null -ne $script:Act.SeenAt -and $script:Act.SeenAt -ge 1.8 -and -not $script:Act.SentOpen -and $script:Sent.Count -eq 0) ('Real window: counted as seen after about 2 seconds in front ({0}), nothing sent while it is open.' -f $script:Act.SeenAt)
            $on=& $open 'No' 0.5; Assert-That ($script:Act.Found -and -not $on -and -not [bool]$c['CommunityShareResults'] -and $script:Sent.Count -eq 0) 'Real window: "Stop sharing" turns it off.'
            $on=& $open 'Close' 0.5; Assert-That ($script:Act.Found -and $on -and $null -eq $script:Act.SeenAt -and -not (Test-YumFirstSendNoticeWaiting) -and [bool]$c['CommunityShareResults']) 'Real window: closed with the X: seen, sharing stays on.'
            $on=& $open 'Exit' 0.5; Assert-That ($script:Act.Found -and -not $on -and (Test-YumFirstSendNoticeWaiting) -and [bool]$c['CommunityShareResults']) 'Real window: YUMRAM closing is no answer.'
            Assert-That (-not [bool]$script:Yum['CommunityFirstSendOpen']) 'Real window: closed, so sending is free again.'
        }finally{ $main.Close() }
    }
    'PASS: no game is sent before the person has seen once what is sent.'
}finally{
    $script:Yum.ConfigDirectory=$savedDir; $script:Yum['ExitRequested']=$false
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
