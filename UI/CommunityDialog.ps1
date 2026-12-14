#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.15: "Help everyone" - shows exactly what would be shared from "Measure games" and lets the user decide.
# 5.28.8 (owner: "we should have it send data after each game closes" and "manual submittiiong can beremoved and just be
# automatic user shouldnt have to worry or be responsible for that"): sharing is one on/off choice. Off by default; the
# one-time question (with the exact text) is the only way it turns on besides the Settings switches. When on, new results
# are sent quietly after each game (and after each "Measure games"), at most 5 times a day - the results server's own
# limit, counted by the same UTC day so a send is never refused. Nothing is sent without that one yes.

$script:YumCommunityDailySends=5

function Get-YumCommunitySendsToday {
    # Successful sends today, counted by the UTC day like the results server (5 per address per day).
    $day=[datetime]::UtcNow.ToString('yyyy-MM-dd')
    $c=$script:Yum.Config
    $d=''; try{ $d=[string]$c['CommunitySendDay'] }catch{}
    if($d -ne $day){ return 0 }
    $n=0; try{ $n=[int]$c['CommunitySendCount'] }catch{}
    return $n
}

function Add-YumCommunitySend {
    $n=(Get-YumCommunitySendsToday)+1
    Update-YumConfigValue -Name CommunitySendDay -Value ([datetime]::UtcNow.ToString('yyyy-MM-dd'))
    Update-YumConfigValue -Name CommunitySendCount -Value $n
}

function Get-YumCommunityShareDialogText {
    # The question window's words (Show-YumCommunityShareDialog). -NothingPlayed (5.28.9, CEO): "Share how my games run"
    # ticked before any game was played - the same question and the same list of what is shared, with "Nothing played
    # yet" where the games would be. -NothingMeasured: the same for "Share my game benchmark results" before any
    # "Measure games" run.
    param([string]$Reason='',$Payload=$null,$Extra=$null,[switch]$ViewOnly,[switch]$ReAsk,[switch]$NothingPlayed,[switch]$NothingMeasured)
    $isGames=[bool]$NothingPlayed -or ((-not $NothingMeasured) -and [string]$Payload.Kind -eq 'yumram-game-sessions')
    if($NothingPlayed){ $text=('Nothing played yet.'+[Environment]::NewLine+[Environment]::NewLine+'After each game you play, its numbers (the list above) are what is shared - you can see them any time in Settings › Privacy and data › "See what is shared".') }
    elseif($NothingMeasured){ $text=('Nothing measured yet.'+[Environment]::NewLine+[Environment]::NewLine+'After each "Measure games" (Settings › CPU and gaming), its results (the list above) are what is shared - you can see them any time in Settings › Privacy and data › "See what is shared".') }
    else{
        $text=ConvertTo-YumCommunityText -Payload $Payload
        if($null -ne $Extra){ $text+=([Environment]::NewLine+[Environment]::NewLine+'--- After "Measure games" ---'+[Environment]::NewLine+(ConvertTo-YumCommunityText -Payload $Extra)) }
    }
    $cfg=Get-YumCommunityConfig
    $live=($cfg.Endpoint -match '^https://')
    $when=if($isGames){'after each game you play'}else{'after each "Measure games"'}
    $how=if($live){('When sharing is on, YUMRAM sends new results by itself {0} (at most 5 times a day), privately to the YUMRAM results server over HTTPS. Only combined numbers from 3 or more PCs are ever published. Turn it off any time in Settings › Privacy and data.' -f $when)}else{'Nothing is sent until the YUMRAM results server is live.'}
    $title=if($ViewOnly){'What is shared when sharing is on'}elseif($ReAsk){'Game sharing now sends a few more numbers - keep sharing?'}else{'Share your game results automatically to help everyone?'}
    $lead=$(if($Reason){$Reason+' '}else{''})
    if($isGames){ $intro=('{0}These numbers show how games run on PCs like yours, so YUMRAM can learn the best settings for each game and each kind of PC - for you and for everyone. Only what is shown below is shared: each game''s name, play time, CPU and graphics load, free memory at the start and the lowest free memory, memory top-ups and how much they freed, the highest graphics memory and committed memory use (in steps of 5 %), hottest reading, CPU care level, whether YUMRAM raised the game''s priority, the graphics check''s result (Good / Bad / Auto / Unknown) and Windows'' power mode; and your CPU, graphics card, memory size, laptop or desktop, Windows build and YUMRAM version. No files or folders, other programs, user or PC names, times of day, and no ID that identifies you.' -f $lead) }
    else{ $intro=('{0}Other people with a CPU like yours get good game settings from these numbers before they run any benchmark. Only what is shown below is shared: your CPU model and layout, laptop or desktop, Windows build, YUMRAM version and the frame rates YUMRAM''s own test game reached. No program names, files, user or PC names, and no ID that identifies you.' -f $lead) }
    return [pscustomobject]@{IsGames=$isGames;Head=$title;Intro=$intro;Data=$text;How=$how;Yes=$(if($ReAsk){'Keep sharing'}else{'Yes, share automatically'});No=$(if($ReAsk){'Stop sharing'}else{'No thanks'});Buttons=$(if($ViewOnly){@('Close')}else{@('No','Yes')})}
}

function Invoke-YumGamesShareSwitchOn {
    # Settings › "Share how my games run" ticked (5.28.7 #53 / 5.28.8 / 5.28.9 CEO): always the one question first - with the
    # games Yes will send, or "Nothing played yet". Yes turns it on; No thanks or closing the window leaves it off.
    $pl=$null; try{ $pl=New-YumGameSessionsPayload -Sessions @(Get-YumGameSessionsForSharing -Since ([string]$script:Yum.Config['CommunityGamesSentThrough'])) }catch{}   # 5.28.8 (QA): shows exactly what Yes sends
    if($null -eq $pl){ return [bool](Show-YumCommunityShareDialog -NothingPlayed -Reason 'This is what is shared.') }
    return [bool](Show-YumCommunityShareDialog -Payload $pl -Reason 'This is what is shared.')
}

function Invoke-YumBenchShareSwitchOn {
    # Settings › "Share my game benchmark results" ticked (5.28.9 CEO): the same - the "Measure games" results Yes sends,
    # or "Nothing measured yet". Yes turns it on; No thanks or closing the window leaves it off.
    $pl=$null; try{ $pl=New-YumCommunityPayload -Knowledge (Get-YumCpuKnowledge) }catch{}
    if($null -eq $pl){ return [bool](Show-YumCommunityShareDialog -NothingMeasured -Reason 'This is what is shared.') }
    return [bool](Show-YumCommunityShareDialog -Payload $pl -Reason 'This is what is shared.')
}

function Show-YumCommunityShareDialog {
    # Ask mode (default): the one-time question with the exact text. "Yes, share automatically" turns sharing on and sends
    # what is there now; "No thanks" keeps it off and the question never comes back. Returns $true for yes.
    # -ViewOnly (Settings > "See what is shared..."): the same text, read-only, with only Close - nothing can be sent here.
    # -Payload: what to show (game sessions, or "Measure games" results); without it the games played on this PC, or else
    # the "Measure games" results (ViewOnly shows both when there are both).
    # -ReAsk (5.28.9, CEO I4): sharing is on, but the list of what is sent grew - asked once: Keep sharing / Stop sharing.
    # -NothingPlayed (5.28.9, CEO): the same question before any game was played (Get-YumCommunityShareDialogText).
    # -NothingMeasured: the same for the "Measure games" results.
    param([string]$Reason='',$Payload=$null,[switch]$ViewOnly,[switch]$ReAsk,[switch]$NothingPlayed,[switch]$NothingMeasured)
    try{
        $payload=$Payload; $extra=$null; $nothing=([bool]$NothingPlayed -or [bool]$NothingMeasured)
        if($null -eq $payload -and -not $nothing){
            $gp=$null; try{ $gp=New-YumGameSessionsPayload -Sessions @(Get-YumGameSessionsForSharing) }catch{}
            $bp=$null; try{ $bp=New-YumCommunityPayload -Knowledge (Get-YumCpuKnowledge) }catch{}
            if($null -ne $gp){ $payload=$gp; if($ViewOnly){ $extra=$bp } }else{ $payload=$bp }
        }
        if($null -eq $payload -and -not $nothing){ Show-YumMessage -Message 'There are no game results on this PC yet. Play a game for a few minutes while YUMRAM runs, or run Settings › CPU and gaming › "Measure games on this PC".' -Title 'YUMRAM - Shared game results' -Buttons 'OK' -Icon 'Information'; return $false }
        $words=Get-YumCommunityShareDialogText -Reason $Reason -Payload $payload -Extra $extra -ViewOnly:$ViewOnly -ReAsk:$ReAsk -NothingPlayed:$NothingPlayed -NothingMeasured:$NothingMeasured
        $isGames=$words.IsGames
        $xaml=@"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="YUMRAM - Help make games run better" UseLayoutRounding="True" Width="640" Height="600" WindowStartupLocation="CenterOwner" ResizeMode="CanResize"
        Background="{StaticResource Bg}" Foreground="{StaticResource Text}" FontFamily="{StaticResource UiFont}" FontSize="14">
  <Grid Margin="20,16,20,14">
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <StackPanel>
      <TextBlock x:Name="Head" FontSize="19" FontWeight="SemiBold" Foreground="{StaticResource Brand}" TextWrapping="Wrap"/>
      <TextBlock x:Name="Intro" Style="{StaticResource Caption}" TextWrapping="Wrap" Margin="0,6,0,10"/>
      <DockPanel Margin="0,0,0,4">
        <TextBlock DockPanel.Dock="Right" Style="{StaticResource Caption}"><Hyperlink x:Name="KeptLink" Foreground="{StaticResource Brand}" AutomationProperties.Name="What the server keeps, field by field (opens GitHub)">What the server keeps</Hyperlink></TextBlock>
        <TextBlock Text="EXACTLY WHAT IS SHARED" Style="{StaticResource StatLabel}"/>
      </DockPanel>
    </StackPanel>
    <TextBox x:Name="Data" AutomationProperties.Name="Exactly what is shared" Grid.Row="1" IsReadOnly="True" FontFamily="Consolas" FontSize="12" TextWrapping="NoWrap" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto" Background="{StaticResource Surface2}" Foreground="{StaticResource Text}" BorderThickness="0" Padding="8"/>
    <StackPanel Grid.Row="2" Margin="0,12,0,0">
      <TextBlock x:Name="How" Style="{StaticResource Caption}" TextWrapping="Wrap" Margin="0,0,0,10"/>
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
        <Button x:Name="No" Content="No thanks" MinWidth="110"/>
        <Button x:Name="Yes" Content="Yes, share automatically" Style="{StaticResource PrimaryButton}" MinWidth="190" Margin="8,0,0,0"/>
        <Button x:Name="Close" Content="Close" MinWidth="110" Margin="8,0,0,0"/>
      </StackPanel>
    </StackPanel>
  </Grid>
</Window>
"@
        $w=[Windows.Markup.XamlReader]::Parse($xaml)
        $w.FindName('Head').Text=$words.Head
        $w.FindName('Intro').Text=$words.Intro
        $w.FindName('Data').Text=$words.Data
        $w.FindName('How').Text=$words.How
        $w.FindName('Yes').Content=$words.Yes; $w.FindName('No').Content=$words.No
        foreach($n in 'Yes','No'){ $w.FindName($n).Visibility=$(if($ViewOnly){'Collapsed'}else{'Visible'}) }
        $w.FindName('Close').Visibility=$(if($ViewOnly){'Visible'}else{'Collapsed'})
        $state=@{Yes=$false;Window=$w}
        foreach($n in 'Yes','No','Close'){ $w.FindName($n).Tag=$state }
        $w.FindName('Yes').Add_Click({param($s,$e) $s.Tag.Yes=$true; $s.Tag.Window.Close()})
        $w.FindName('No').Add_Click({param($s,$e) $s.Tag.Window.Close()})
        $w.FindName('Close').Add_Click({param($s,$e) $s.Tag.Window.Close()})
        # 5.28.8 (owner: "put it on github to show users exactly what is received"): every stored field in plain words.
        $w.FindName('KeptLink').Add_Click({ try{ Start-Process 'https://github.com/bmjsoftware/YumRam/blob/main/Docs/SHARED-DATA.md' }catch{} })
        # 5.28.9: Esc closes it like the other dialogs (here that is "No thanks", the same as closing the window).
        try{ Enable-YumEscapeClose -Window $w }catch{ $w.Add_KeyDown({param($s,$e) if($e.Key -eq [System.Windows.Input.Key]::Escape){ $e.Handled=$true; $s.Close() } }) }
        try{ $w.Owner=$script:Yum.Window }catch{}
        [void]$w.ShowDialog()
        if($ViewOnly){ return $false }
        # Closing the window without an answer counts as "No thanks" (re-ask: "Stop sharing"): the question is never pushed again.
        Set-YumCommunityChoice -Games:$isGames -On ([bool]$state.Yes)
        return [bool]$state.Yes
    }catch{
        Write-YumLogException -Context 'Community share dialog failed' -Exception $_.Exception
        return $false
    }
}

function Set-YumCommunityChoice {
    # The one yes or no: remembered, never asked again. Yes turns sharing on and sends what is there now (within the
    # daily limit); No keeps it off.
    param([switch]$Games,[bool]$On)
    if($Games){ Update-YumConfigValue -Name CommunityGamesAsked -Value $true; Update-YumConfigValue -Name CommunityGamesShareEnabled -Value $On; Update-YumConfigValue -Name CommunityGamesListVersion -Value $script:YumGamesShareListVersion }
    else{ Update-YumConfigValue -Name CommunityAsked -Value $true; Update-YumConfigValue -Name CommunityShareEnabled -Value $On }
    if(-not $On){ return }
    $r=$(if($Games){ Send-YumCommunityGamesNow }else{ Send-YumCommunityBenchNow })
    if($null -ne $r -and [bool]$r.Tried){ try{ Show-YumToast -Kind $(if($r.Success){'Ok'}else{'Warn'}) -Text ([string]$r.Reason) }catch{} }
}

function Send-YumCommunityBenchNow {
    # The "Measure games" results, when sharing them is on. Returns Tried / Success / Reason.
    $cfg=Get-YumCommunityConfig
    if(-not $cfg.Share -or $cfg.Endpoint -notmatch '^https://'){ return [pscustomobject]@{Tried=$false;Success=$false;Reason='sharing is off or the results server is not live'} }
    if((Get-YumCommunitySendsToday) -ge $script:YumCommunityDailySends){ return [pscustomobject]@{Tried=$false;Success=$false;Reason='already sent 5 times today - the next send takes these too'} }
    $payload=New-YumCommunityPayload -Knowledge (Get-YumCpuKnowledge)
    if($null -eq $payload){ return [pscustomobject]@{Tried=$false;Success=$false;Reason='nothing to send'} }
    $r=Send-YumCommunityResults -Payload $payload
    if($r.Success){ Add-YumCommunitySend }else{ try{ Write-YumLog ('Community: benchmark results not shared this time - {0}' -f $r.Reason) }catch{} }
    return [pscustomobject]@{Tried=$true;Success=[bool]$r.Success;Reason=[string]$r.Reason}
}

function Send-YumCommunityGamesNow {
    # The game sessions not sent yet, when sharing how games run is on. At most 5 sends a day (the results server's own
    # limit): games after the 5th wait for the next day's first send, so nothing is lost. A failed send changes nothing,
    # so the next game sends those sessions too. Returns Tried / Success / Reason.
    $cfg=Get-YumCommunityConfig
    if(-not $cfg.GamesShare -or $cfg.Endpoint -notmatch '^https://'){ return [pscustomobject]@{Tried=$false;Success=$false;Reason='sharing is off or the results server is not live'} }
    if(-not (Test-YumGamesShareListAgreed)){ return [pscustomobject]@{Tried=$false;Success=$false;Reason='waiting for your answer about the new list of what is shared'} }   # 5.28.9 (I4)
    if((Get-YumCommunitySendsToday) -ge $script:YumCommunityDailySends){ return [pscustomobject]@{Tried=$false;Success=$false;Reason='already sent 5 times today - the next send takes these too'} }
    $through=''; try{ $through=[string]$script:Yum.Config['CommunityGamesSentThrough'] }catch{}
    $new=@(Get-YumGameSessionsForSharing -Since $through)
    if($new.Count -eq 0){ return [pscustomobject]@{Tried=$false;Success=$false;Reason='nothing new to send'} }
    $payload=New-YumGameSessionsPayload -Sessions $new
    if($null -eq $payload){ return [pscustomobject]@{Tried=$false;Success=$false;Reason='nothing new to send'} }
    $r=Send-YumCommunityResults -Payload $payload
    if($r.Success){ Add-YumCommunitySend; Set-YumCommunityGamesSent -Sessions $new }else{ try{ Write-YumLog ('Community: game results not shared this time - {0}' -f $r.Reason) }catch{} }
    return [pscustomobject]@{Tried=$true;Success=[bool]$r.Success;Reason=[string]$r.Reason}
}

function Invoke-YumCommunityAfterBenchmark {
    # Called on the UI thread once "Measure games" has finished: sent by itself when sharing is on, asked once when the
    # user never decided, otherwise nothing.
    try{
        $cfg=Get-YumCommunityConfig
        if($cfg.Endpoint -notmatch '^https://'){ return }   # 5.28.7: nothing can be shared until the results server is live
        if($cfg.Share){
            $r=Send-YumCommunityBenchNow
            if([bool]$r.Tried){ try{ Show-YumToast -Kind $(if($r.Success){'Ok'}else{'Warn'}) -Text ([string]$r.Reason) }catch{} }
            return
        }
        $asked=$false;try{$asked=[bool]$script:Yum.Config['CommunityAsked']}catch{}
        if(-not $asked -and $null -ne (New-YumCommunityPayload -Knowledge (Get-YumCpuKnowledge))){ [void](Show-YumCommunityShareDialog -Reason 'Game measurement finished.' -Payload (New-YumCommunityPayload -Knowledge (Get-YumCpuKnowledge))) }
    }catch{ try{Write-YumLogException -Context 'Community after-benchmark step failed' -Exception $_.Exception}catch{} }
}

function Set-YumCommunityGamesSent {
    # Remembers which game sessions were shared (the newest start time sent), so the same ones are never sent twice.
    param([object[]]$Sessions=@(Get-YumGameSessionsForSharing))
    try{
        $last=$null; $lastAt=[datetime]::MinValue
        foreach($s in @($Sessions)){ try{ $t=[datetime]::Parse([string]$s.Started,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind); if($t -gt $lastAt){ $lastAt=$t; $last=[string]$s.Started } }catch{} }
        if($last){ Update-YumConfigValue -Name CommunityGamesSentThrough -Value $last }
        Update-YumConfigValue -Name CommunityGamesLastSent -Value ((Get-Date).ToUniversalTime().ToString('o'))
    }catch{}
}

function Invoke-YumCommunityAfterGame {
    # Called on the UI thread shortly after a game session was saved. Sharing on: sends the new sessions quietly (only to
    # the YUMRAM results server, at most 5 times a day). Never decided: asks once, after 3 or more games, when the window
    # is on screen and no game runs. Turned off: nothing. Returns $true when it is done with this request ($false: try
    # again later, e.g. the window is hidden).
    try{
        $cfg=Get-YumCommunityConfig; $c=$script:Yum.Config
        if($cfg.GamesShare -and -not (Test-YumGamesShareListAgreed)){
            # 5.28.9 (CEO, I4): sharing was turned on for the older, shorter list - ask once with the new one, when the
            # window is on screen and no game runs. Nothing is sent until the answer; closing the window = Stop sharing.
            if($cfg.Endpoint -notmatch '^https://'){ return $true }
            $pl=$null; try{ $pl=New-YumGameSessionsPayload -Sessions @(Get-YumGameSessionsForSharing) }catch{}
            if($null -eq $pl){ return $true }
            $w=$script:Yum.Window
            if($null -eq $w -or -not $w.IsVisible -or $w.WindowState -eq [System.Windows.WindowState]::Minimized){ return $false }
            if($null -ne $script:Yum.GameSession){ return $false }
            [void](Show-YumCommunityShareDialog -ReAsk -Reason 'You share how your games run. YUMRAM now also shares the few numbers below that help tell what makes games stutter.' -Payload $pl)
            return $true
        }
        if($cfg.GamesShare){ [void](Send-YumCommunityGamesNow); return $true }
        $asked=$false; try{ $asked=[bool]$c['CommunityGamesAsked'] }catch{}
        if($asked){ return $true }
        if($cfg.Endpoint -notmatch '^https://'){ return $true }   # 5.28.7: no point asking before the results server is live
        $through=''; try{ $through=[string]$c['CommunityGamesSentThrough'] }catch{}
        if(@(Get-YumGameSessionsForSharing -Since $through).Count -eq 0){ return $true }
        if(@(Get-YumGameSessionsForSharing).Count -lt 3){ return $true }
        $w=$script:Yum.Window
        if($null -eq $w -or -not $w.IsVisible -or $w.WindowState -eq [System.Windows.WindowState]::Minimized){ return $false }
        if($null -ne $script:Yum.GameSession){ return $false }
        [void](Show-YumCommunityShareDialog -Reason 'You have played a few games with YUMRAM.' -Payload (New-YumGameSessionsPayload -Sessions @(Get-YumGameSessionsForSharing -Since $through)))
        return $true
    }catch{ try{Write-YumLogException -Context 'Community after-game step failed' -Exception $_.Exception}catch{}; return $true }
}
