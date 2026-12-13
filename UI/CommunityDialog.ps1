#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.15: "Help everyone" - shows exactly what would be shared from "Measure games" and lets the user decide.

function Show-YumCommunityShareDialog {
    # Returns $true when the user shared. -Reason explains why it is shown (after a benchmark / from Settings).
    # 5.28.7: -Payload shares the games played on this PC; without it, those games (when there are any) or else the
    # "Measure games" results.
    # -PreTickAlways: opened by ticking "Share how my games run" in Settings, so "Always share" starts ticked (#53).
    param([string]$Reason='',$Payload=$null,[switch]$PreTickAlways)
    try{
        $payload=$Payload
        if($null -eq $payload){ try{ $payload=New-YumGameSessionsPayload -Sessions @(Get-YumGameSessionsForSharing) }catch{ $payload=$null } }
        if($null -eq $payload){ $kn=Get-YumCpuKnowledge; $payload=New-YumCommunityPayload -Knowledge $kn }
        if($null -eq $payload){ Show-YumMessage -Message 'There are no game results on this PC yet. Play a game for a few minutes while YUMRAM runs, or run Settings › CPU and gaming › "Measure games on this PC".' -Title 'YUMRAM - Share results' -Buttons 'OK' -Icon 'Information'; return $false }
        $isGames=([string]$payload.Kind -eq 'yumram-game-sessions')
        $text=ConvertTo-YumCommunityText -Payload $payload
        $cfg=Get-YumCommunityConfig
        $live=($cfg.Endpoint -match '^https://')
        $how=if($live){'It is sent privately to the YUMRAM results server over HTTPS. Only combined numbers from 3 or more PCs are ever published.'}else{'Sharing starts once the YUMRAM results server is live - nothing is sent before that. Tick "Always share" to share automatically from then on.'}
        $xaml=@"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="YUMRAM - Help make games run better" Width="640" Height="600" WindowStartupLocation="CenterOwner" ResizeMode="CanResize"
        Background="{StaticResource Bg}" Foreground="{StaticResource Text}" FontFamily="{StaticResource UiFont}" FontSize="14">
  <Grid Margin="20,16,20,14">
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <StackPanel>
      <TextBlock Text="Share your game results to help everyone?" FontSize="19" FontWeight="SemiBold" Foreground="{StaticResource Brand}" TextWrapping="Wrap"/>
      <TextBlock x:Name="Intro" Style="{StaticResource Caption}" TextWrapping="Wrap" Margin="0,6,0,10"/>
      <DockPanel Margin="0,0,0,4">
        <TextBlock DockPanel.Dock="Right" Style="{StaticResource Caption}"><Hyperlink x:Name="KeptLink" Foreground="{StaticResource Brand}" AutomationProperties.Name="What the server keeps, field by field (opens GitHub)">What the server keeps</Hyperlink></TextBlock>
        <TextBlock Text="EXACTLY WHAT WOULD BE SHARED" Style="{StaticResource StatLabel}"/>
      </DockPanel>
    </StackPanel>
    <TextBox x:Name="Data" Grid.Row="1" IsReadOnly="True" FontFamily="Consolas" FontSize="12" TextWrapping="NoWrap" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto" Background="{StaticResource Surface2}" Foreground="{StaticResource Text}" BorderThickness="0" Padding="8"/>
    <CheckBox x:Name="Always" Grid.Row="2" Content="Always share from now on (you can turn this off in Settings › Privacy and data)" Margin="0,10,0,0" Foreground="{StaticResource Text}"/>
    <DockPanel Grid.Row="3" Margin="0,12,0,0">
      <Button x:Name="Share" DockPanel.Dock="Right" Content="Share" Style="{StaticResource PrimaryButton}" MinWidth="100" Margin="8,0,0,0"/>
      <Button x:Name="NotNow" DockPanel.Dock="Right" Content="Not now" MinWidth="100"/>
      <TextBlock x:Name="How" Style="{StaticResource Caption}" TextWrapping="Wrap" VerticalAlignment="Center"/>
    </DockPanel>
  </Grid>
</Window>
"@
        $w=[Windows.Markup.XamlReader]::Parse($xaml)
        if($isGames){ $w.FindName('Intro').Text=(('{0}These numbers show how games run on PCs like yours, so YUMRAM can learn the best settings for each game and each kind of PC - for you and for everyone. Only what is shown below is shared: each game''s name, play time, CPU and graphics load, lowest free memory, memory top-ups, hottest reading and CPU care level; and your CPU, graphics card, memory size, laptop or desktop, Windows build and YUMRAM version. No files or folders, other programs, user or PC names, and no ID that identifies you.' -f $(if($Reason){$Reason+' '}else{''}))) }
        else{ $w.FindName('Intro').Text=(('{0}Other people with a CPU like yours get good game settings from these numbers before they run any benchmark. Only what is shown below is shared: your CPU model and layout, laptop or desktop, Windows build, YUMRAM version and the frame rates YUMRAM''s own test game reached. No program names, files, user or PC names, and no ID that identifies you.' -f $(if($Reason){$Reason+' '}else{''}))) }
        $w.FindName('Data').Text=$text
        $w.FindName('How').Text=$how
        if(-not $live){ $w.FindName('Share').IsEnabled=$false; $w.FindName('NotNow').Content='Close' }
        $w.FindName('Always').IsChecked=$(if($PreTickAlways){$true}elseif($isGames){[bool]$cfg.GamesShare}else{[bool]$cfg.Share})
        $state=@{Shared=$false;Window=$w;Payload=$payload;Games=$isGames}
        foreach($n in 'Share','NotNow'){ $w.FindName($n).Tag=$state }
        $w.FindName('NotNow').Add_Click({param($s,$e) $s.Tag.Window.Close()})
        # 5.28.8 (owner: "put it on github to show users exactly what is received"): every stored field in plain words.
        $w.FindName('KeptLink').Add_Click({ try{ Start-Process 'https://github.com/bmjsoftware/YumRam/blob/main/Docs/SHARED-DATA.md' }catch{} })
        $w.FindName('Share').Add_Click({param($s,$e)
            $st=$s.Tag
            $r=Send-YumCommunityResults -Payload $st.Payload
            $st.Shared=[bool]$r.Success
            # 5.28.7: only the results server confirms it arrived.
            if($r.Success -and $st.Games -and (Get-YumCommunityConfig).Endpoint -match '^https://'){ Set-YumCommunityGamesSent }
            try{ Show-YumToast -Kind $(if($r.Success){'Ok'}else{'Warn'}) -Text ([string]$r.Reason) }catch{}
            $st.Window.Close()
        })
        try{ $w.Owner=$script:Yum.Window }catch{}
        [void]$w.ShowDialog()
        if($isGames){ Update-YumConfigValue -Name CommunityGamesAsked -Value $true }else{ Update-YumConfigValue -Name CommunityAsked -Value $true }
        Update-YumConfigValue -Name $(if($isGames){'CommunityGamesShareEnabled'}else{'CommunityShareEnabled'}) -Value ([bool]$w.FindName('Always').IsChecked)
        return [bool]$state.Shared
    }catch{
        Write-YumLogException -Context 'Community share dialog failed' -Exception $_.Exception
        return $false
    }
}

function Invoke-YumCommunityAfterBenchmark {
    # Called on the UI thread once a benchmark has finished: share automatically if the user opted in,
    # ask once if they never decided, otherwise stay quiet.
    try{
        $cfg=Get-YumCommunityConfig
        if($cfg.Endpoint -notmatch '^https://'){ return }   # 5.28.7: nothing can be shared until the results server is live
        $payload=New-YumCommunityPayload -Knowledge (Get-YumCpuKnowledge)
        if($null -eq $payload){return}
        if($cfg.Share){
            $r=Send-YumCommunityResults -Payload $payload
            try{ Show-YumToast -Kind $(if($r.Success){'Ok'}else{'Warn'}) -Text ([string]$r.Reason) }catch{}
            return
        }
        $asked=$false;try{$asked=[bool]$script:Yum.Config['CommunityAsked']}catch{}
        if(-not $asked){ [void](Show-YumCommunityShareDialog -Reason 'Game measurement finished.') }
    }catch{ try{Write-YumLogException -Context 'Community after-benchmark step failed' -Exception $_.Exception}catch{} }
}

function Set-YumCommunityGamesSent {
    # Remembers which game sessions were shared, so the same ones are never sent twice.
    try{
        $last=@(Get-YumGameSessionsForSharing) | ForEach-Object { [string]$_.Started } | Sort-Object | Select-Object -Last 1
        if($last){ Update-YumConfigValue -Name CommunityGamesSentThrough -Value $last }
        Update-YumConfigValue -Name CommunityGamesLastSent -Value ((Get-Date).ToUniversalTime().ToString('o'))
    }catch{}
}

function Invoke-YumCommunityAfterGame {
    # 5.28.7: called on the UI thread after a game session was saved. Opted in: shares the new sessions quietly (only
    # through the YUMRAM results server, at most once a day - never anywhere public). Never decided: asks
    # once, after 3 or more games, when the window is on screen and no game runs. Returns $true when it is done with
    # this request ($false: try again later, e.g. the window is hidden).
    try{
        $cfg=Get-YumCommunityConfig; $c=$script:Yum.Config
        $through=''; try{ $through=[string]$c['CommunityGamesSentThrough'] }catch{}
        $new=@(Get-YumGameSessionsForSharing -Since $through)
        if($new.Count -eq 0){ return $true }
        if($cfg.GamesShare){
            if($cfg.Endpoint -notmatch '^https://'){ return $true }
            $lastSent=[datetime]::MinValue; try{ if([string]$c['CommunityGamesLastSent']){ $lastSent=[datetime]::Parse([string]$c['CommunityGamesLastSent'],[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime() } }catch{}
            if(([datetime]::UtcNow-$lastSent).TotalHours -lt 24){ return $true }   # at most one send in any 24 hours
            $payload=New-YumGameSessionsPayload -Sessions $new
            if($null -eq $payload){ return $true }
            $r=Send-YumCommunityResults -Payload $payload
            if($r.Success){ Set-YumCommunityGamesSent }else{ try{ Write-YumLog ('Community: game results not shared this time - {0}' -f $r.Reason) }catch{} }
            return $true
        }
        $asked=$false; try{ $asked=[bool]$c['CommunityGamesAsked'] }catch{}
        if($asked){ return $true }
        if($cfg.Endpoint -notmatch '^https://'){ return $true }   # 5.28.7: no point asking before the results server is live
        if(@(Get-YumGameSessionsForSharing).Count -lt 3){ return $true }
        $w=$script:Yum.Window
        if($null -eq $w -or -not $w.IsVisible -or $w.WindowState -eq [System.Windows.WindowState]::Minimized){ return $false }
        if($null -ne $script:Yum.GameSession){ return $false }
        [void](Show-YumCommunityShareDialog -Reason 'You have played a few games with YUMRAM.' -Payload (New-YumGameSessionsPayload -Sessions @(Get-YumGameSessionsForSharing -Since $through)))
        return $true
    }catch{ try{Write-YumLogException -Context 'Community after-game step failed' -Exception $_.Exception}catch{}; return $true }
}