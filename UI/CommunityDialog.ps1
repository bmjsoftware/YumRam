#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.15: "Help everyone" - shows exactly what would be shared from "Measure games" and lets the user decide.
# 5.28.8 (owner: "we should have it send data after each game closes" and "manual submittiiong can beremoved and just be
# automatic user shouldnt have to worry or be responsible for that"): sharing is one on/off choice. Off by default; the
# one-time question (with the exact text) is the only way it turns on besides the Settings switch. When on, new results
# are sent quietly after each game (and after each "Measure games"), at most 5 times a day - the results server's own
# limit, counted by the same UTC day so a send is never refused. Nothing is sent without that one yes.
# 5.28.9 (owner: one game-sharing switch instead of three): "Share my game results" covers both kinds - the games you
# play and the "Measure games" results. The question and "See what is shared" always show both. Turning it off stops
# sending at once and drops what was not sent yet. Using other people's results is a separate choice (Settings ›
# CPU and gaming) and never depends on sharing.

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

function Set-YumCommunityLastShared {
    # YUMRAM's own record of the last send, for the "Last shared" line in Settings. Nothing is sent for it.
    param([string]$What)
    Update-YumConfigValue -Name CommunityLastSharedAt -Value ((Get-Date).ToUniversalTime().ToString('o'))
    Update-YumConfigValue -Name CommunityLastSharedWhat -Value $What
}

function Get-YumCommunityLastSharedText {
    # Settings › Privacy and data, under the switch: "Last shared: <date, time>, 2 games" or "Nothing shared yet."
    $c=$script:Yum.Config
    $at=''; $what=''; try{ $at=[string]$c['CommunityLastSharedAt']; $what=[string]$c['CommunityLastSharedWhat'] }catch{}
    if([string]::IsNullOrWhiteSpace($at)){ return 'Nothing shared yet.' }
    $t=$null; try{ $t=[datetime]::Parse($at,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime() }catch{ return 'Nothing shared yet.' }
    $w=switch -regex ($what){
        '^games:1$'      { '1 game'; break }
        '^games:(\d+)$'  { ('{0} games' -f $Matches[1]); break }
        '^bench$'        { 'benchmark results'; break }
        default          { 'game results' }
    }
    return ('Last shared: {0}, {1}.' -f $t.ToString('g'),$w)
}

function Get-YumShareResultsIntro {
    # Everything "Share my game results" sends, in plain words - the question window, "See what is shared" and Settings
    # (UI\Xaml\Settings.xaml, pinned by CommunityGamesTest) say the same.
    return ('These numbers show how games run on PCs like yours, so YUMRAM can learn the best settings for each game and each kind of PC - for you and for everyone. Only what is shown below is shared. After each game you play: the game''s name, play time, CPU and graphics load, free memory at the start and the lowest free memory, memory top-ups and how much they freed, the highest graphics memory and committed memory use (in steps of 5 %), hottest reading, CPU care level, whether YUMRAM raised the game''s priority, the graphics check''s result (Good / Bad / Auto / Unknown) and Windows'' power mode; with your CPU, graphics card, memory size, laptop or desktop, Windows build and YUMRAM version. After "Measure games": your CPU model and layout, laptop or desktop, Windows build, YUMRAM version and the frame rates YUMRAM''s own test game reached. No files or folders, other programs, user or PC names, times of day, and no ID that identifies you.')
}

function Get-YumCommunityShareDialogText {
    # The question window's words (Show-YumCommunityShareDialog): always both kinds - the games (-Games, or "Nothing played
    # yet") and the "Measure games" results (-Bench, or "Nothing measured yet").
    param([string]$Reason='',$Games=$null,$Bench=$null,[switch]$ViewOnly,[switch]$ReAsk)
    $nl=[Environment]::NewLine
    $gt=if($null -ne $Games){ ConvertTo-YumCommunityText -Payload $Games }else{ 'Nothing played yet. After each game you play, its numbers (as listed above) are what is shared.' }
    $bt=if($null -ne $Bench){ ConvertTo-YumCommunityText -Payload $Bench }else{ 'Nothing measured yet. After each "Measure games" (Settings › CPU and gaming), its results (as listed above) are what is shared.' }
    $text=('--- Games you play ---'+$nl+$gt+$nl+$nl+'--- After "Measure games" ---'+$nl+$bt)
    $cfg=Get-YumCommunityConfig
    $live=($cfg.Endpoint -match '^https://')
    $how=if($live){ 'When sharing is on, YUMRAM sends new results by itself after each game you play and after each "Measure games" (at most 5 times a day), privately to the YUMRAM results server over HTTPS. Only combined numbers from 3 or more PCs are ever published. Nothing already sent can be linked to you (no ID), and the server deletes each result 2 years after it arrives. Turn it off any time in Settings › Privacy and data - nothing more is sent, and what was not sent yet is dropped.' }else{ 'Nothing is sent until the YUMRAM results server is live.' }
    $title=if($ViewOnly){'What is shared when sharing is on'}elseif($ReAsk){'Game sharing now sends a few more numbers - keep sharing?'}else{'Share your game results automatically to help everyone?'}
    $lead=$(if($Reason){$Reason+' '}else{''})
    $intro=$lead+(Get-YumShareResultsIntro)
    return [pscustomobject]@{Head=$title;Intro=$intro;Data=$text;How=$how;Yes=$(if($ReAsk){'Keep sharing'}else{'Yes, share automatically'});No=$(if($ReAsk){'Stop sharing'}else{'No thanks'});Buttons=$(if($ViewOnly){@('Close')}else{@('No','Yes')})}
}

function Get-YumSharePayloads {
    # What a yes sends right now: the games not sent yet (never those played before sharing was last turned off) and
    # the "Measure games" results; $null for a kind with nothing. -All: every game kept on this PC ("See what is shared").
    param([switch]$All)
    $g=$null; try{ $since=$(if($All){''}else{ Get-YumGamesShareSince }); $g=New-YumGameSessionsPayload -Sessions @(Get-YumGameSessionsForSharing -Since $since) }catch{}
    $b=$null; try{ $b=New-YumCommunityPayload -Knowledge (Get-YumCpuKnowledge) }catch{}
    return [pscustomobject]@{Games=$g;Bench=$b}
}

function Invoke-YumShareResultsSwitchOn {
    # Settings › "Share my game results" ticked: always the one question first, with exactly what Yes sends (both kinds,
    # or "Nothing played / measured yet"). Yes turns it on; No thanks or closing the window leaves it off.
    $p=Get-YumSharePayloads
    return [bool](Show-YumCommunityShareDialog -Games $p.Games -Bench $p.Bench -Reason 'This is what is shared.')
}

function Show-YumCommunityShareDialog {
    # Ask mode (default): the one-time question with the exact text. "Yes, share automatically" turns sharing on and sends
    # what is there now; "No thanks" keeps it off and the question never comes back. Returns $true for yes.
    # -ViewOnly (Settings > "See what is shared..."): the same text, read-only, with only Close - nothing can be sent here.
    # -Games / -Bench: what to show; ViewOnly without them shows every game kept on this PC and the "Measure games" results.
    # -ReAsk (5.28.9, CEO I4): sharing is on, but the list of what is sent grew - asked once: Keep sharing / Stop sharing.
    param([string]$Reason='',$Games=$null,$Bench=$null,[switch]$ViewOnly,[switch]$ReAsk)
    try{
        if($ViewOnly -and $null -eq $Games -and $null -eq $Bench){ $p=Get-YumSharePayloads -All; $Games=$p.Games; $Bench=$p.Bench }
        $words=Get-YumCommunityShareDialogText -Reason $Reason -Games $Games -Bench $Bench -ViewOnly:$ViewOnly -ReAsk:$ReAsk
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
        Set-YumCommunityChoice -On ([bool]$state.Yes)
        return [bool]$state.Yes
    }catch{
        Write-YumLogException -Context 'Community share dialog failed' -Exception $_.Exception
        return $false
    }
}

function Set-YumCommunityChoice {
    # The one yes or no: remembered, never asked again. Yes turns sharing on (both kinds) and sends what the question
    # showed (within the daily limit). No thanks keeps it off; Stop sharing (it was on) also drops what was not sent.
    param([bool]$On)
    Update-YumConfigValue -Name CommunityShareAsked -Value $true
    if(-not $On){
        if([bool](Get-YumCommunityConfig).ShareResults){ Set-YumShareResultsOff }
        else{ Update-YumConfigValue -Name CommunityShareResults -Value $false }
        return
    }
    Update-YumConfigValue -Name CommunityShareResults -Value $true
    Update-YumConfigValue -Name CommunityGamesListVersion -Value $script:YumGamesShareListVersion
    $tried=$false; $ok=$true; $why=New-Object System.Collections.Generic.List[string]
    foreach($r in @((Send-YumCommunityGamesNow),(Send-YumCommunityBenchNow))){
        if($null -ne $r -and [bool]$r.Tried){ $tried=$true; if(-not [bool]$r.Success){ $ok=$false }; $why.Add([string]$r.Reason) }
    }
    if($tried){ try{ Show-YumToast -Kind $(if($ok){'Ok'}else{'Warn'}) -Text ($why -join ' / ') }catch{} }
}

function Set-YumShareResultsOff {
    # "Share my game results" off (Settings, No thanks, Stop sharing): nothing more is sent from now on, and what was not
    # sent yet is dropped - games played before this moment are never sent (Get-YumGamesShareSince).
    Update-YumConfigValue -Name CommunityShareResults -Value $false
    Update-YumConfigValue -Name CommunityShareAsked -Value $true
    Update-YumConfigValue -Name CommunityShareFrom -Value ((Get-Date).ToUniversalTime().ToString('o'))
}

function Send-YumCommunityBenchNow {
    # The "Measure games" results, when sharing is on. Returns Tried / Success / Reason.
    $cfg=Get-YumCommunityConfig
    if(-not $cfg.ShareResults -or $cfg.Endpoint -notmatch '^https://'){ return [pscustomobject]@{Tried=$false;Success=$false;Reason='sharing is off or the results server is not live'} }
    if((Get-YumCommunitySendsToday) -ge $script:YumCommunityDailySends){ return [pscustomobject]@{Tried=$false;Success=$false;Reason='already sent 5 times today - the next send takes these too'} }
    $payload=New-YumCommunityPayload -Knowledge (Get-YumCpuKnowledge)
    if($null -eq $payload){ return [pscustomobject]@{Tried=$false;Success=$false;Reason='nothing to send'} }
    $r=Send-YumCommunityResults -Payload $payload
    if($r.Success){ Add-YumCommunitySend; Set-YumCommunityLastShared -What 'bench' }else{ try{ Write-YumLog ('Community: benchmark results not shared this time - {0}' -f $r.Reason) }catch{} }
    return [pscustomobject]@{Tried=$true;Success=[bool]$r.Success;Reason=[string]$r.Reason}
}

function Send-YumCommunityGamesNow {
    # The game sessions not sent yet, when sharing is on. At most 5 sends a day (the results server's own limit): games
    # after the 5th wait for the next day's first send, so nothing is lost. A failed send changes nothing, so the next
    # game sends those sessions too. Never a game played before sharing was last turned off. Returns Tried / Success / Reason.
    $cfg=Get-YumCommunityConfig
    if(-not $cfg.ShareResults -or $cfg.Endpoint -notmatch '^https://'){ return [pscustomobject]@{Tried=$false;Success=$false;Reason='sharing is off or the results server is not live'} }
    if(-not (Test-YumGamesShareListAgreed)){ return [pscustomobject]@{Tried=$false;Success=$false;Reason='waiting for your answer about the new list of what is shared'} }   # 5.28.9 (I4)
    if((Get-YumCommunitySendsToday) -ge $script:YumCommunityDailySends){ return [pscustomobject]@{Tried=$false;Success=$false;Reason='already sent 5 times today - the next send takes these too'} }
    $new=@(Get-YumGameSessionsForSharing -Since (Get-YumGamesShareSince))
    if($new.Count -eq 0){ return [pscustomobject]@{Tried=$false;Success=$false;Reason='nothing new to send'} }
    $payload=New-YumGameSessionsPayload -Sessions $new
    if($null -eq $payload){ return [pscustomobject]@{Tried=$false;Success=$false;Reason='nothing new to send'} }
    $r=Send-YumCommunityResults -Payload $payload
    if($r.Success){ Add-YumCommunitySend; Set-YumCommunityGamesSent -Sessions $new; Set-YumCommunityLastShared -What ('games:{0}' -f @($payload.Games).Count) }else{ try{ Write-YumLog ('Community: game results not shared this time - {0}' -f $r.Reason) }catch{} }
    return [pscustomobject]@{Tried=$true;Success=[bool]$r.Success;Reason=[string]$r.Reason}
}

function Invoke-YumCommunityAfterBenchmark {
    # Called on the UI thread once "Measure games" has finished: sent by itself when sharing is on, asked once (both
    # kinds) when the user never decided, otherwise nothing.
    try{
        $cfg=Get-YumCommunityConfig
        if($cfg.Endpoint -notmatch '^https://'){ return }   # 5.28.7: nothing can be shared until the results server is live
        if($cfg.ShareResults){
            $r=Send-YumCommunityBenchNow
            if([bool]$r.Tried){ try{ Show-YumToast -Kind $(if($r.Success){'Ok'}else{'Warn'}) -Text ([string]$r.Reason) }catch{} }
            return
        }
        $asked=$false;try{$asked=[bool]$script:Yum.Config['CommunityShareAsked']}catch{}
        if($asked){ return }
        $p=Get-YumSharePayloads
        if($null -ne $p.Bench){ [void](Show-YumCommunityShareDialog -Reason 'Game measurement finished.' -Games $p.Games -Bench $p.Bench) }
    }catch{ try{Write-YumLogException -Context 'Community after-benchmark step failed' -Exception $_.Exception}catch{} }
}

function Set-YumCommunityGamesSent {
    # Remembers which game sessions were shared (the newest start time sent), so the same ones are never sent twice.
    param([object[]]$Sessions=@(Get-YumGameSessionsForSharing))
    try{
        $last=$null; $lastAt=[datetime]::MinValue
        foreach($s in @($Sessions)){ try{ $t=[datetime]::Parse([string]$s.Started,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime(); if($t -gt $lastAt){ $lastAt=$t; $last=[string]$s.Started } }catch{} }
        if($last){ Update-YumConfigValue -Name CommunityGamesSentThrough -Value $last }
    }catch{}
}

function Invoke-YumCommunityAfterGame {
    # Called on the UI thread shortly after a game session was saved. Sharing on: sends the new sessions quietly (only to
    # the YUMRAM results server, at most 5 times a day). Never decided: asks once (both kinds), after 3 or more games,
    # when the window is on screen and no game runs. Turned off: nothing. Returns $true when it is done with this request
    # ($false: try again later, e.g. the window is hidden).
    try{
        $cfg=Get-YumCommunityConfig; $c=$script:Yum.Config
        if($cfg.ShareResults -and -not (Test-YumGamesShareListAgreed)){
            # 5.28.9 (CEO, I4): sharing was turned on for the older, shorter list - ask once with the new one, when the
            # window is on screen and no game runs. No game is sent until the answer; closing the window = Stop sharing.
            if($cfg.Endpoint -notmatch '^https://'){ return $true }
            $p=Get-YumSharePayloads
            if($null -eq $p.Games){ return $true }
            $w=$script:Yum.Window
            if($null -eq $w -or -not $w.IsVisible -or $w.WindowState -eq [System.Windows.WindowState]::Minimized){ return $false }
            if($null -ne $script:Yum.GameSession){ return $false }
            [void](Show-YumCommunityShareDialog -ReAsk -Reason 'You share your game results. YUMRAM now also shares the few numbers below that help tell what makes games stutter.' -Games $p.Games -Bench $p.Bench)
            return $true
        }
        if($cfg.ShareResults){ [void](Send-YumCommunityGamesNow); return $true }
        $asked=$false; try{ $asked=[bool]$c['CommunityShareAsked'] }catch{}
        if($asked){ return $true }
        if($cfg.Endpoint -notmatch '^https://'){ return $true }   # 5.28.7: no point asking before the results server is live
        if(@(Get-YumGameSessionsForSharing -Since (Get-YumGamesShareSince)).Count -eq 0){ return $true }
        if(@(Get-YumGameSessionsForSharing).Count -lt 3){ return $true }
        $w=$script:Yum.Window
        if($null -eq $w -or -not $w.IsVisible -or $w.WindowState -eq [System.Windows.WindowState]::Minimized){ return $false }
        if($null -ne $script:Yum.GameSession){ return $false }
        $p=Get-YumSharePayloads
        [void](Show-YumCommunityShareDialog -Reason 'You have played a few games with YUMRAM.' -Games $p.Games -Bench $p.Bench)
        return $true
    }catch{ try{Write-YumLogException -Context 'Community after-game step failed' -Exception $_.Exception}catch{}; return $true }
}
