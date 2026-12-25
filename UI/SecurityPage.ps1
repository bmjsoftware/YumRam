#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.18.0: Security page (Core\Security.ps1 does the work). Everything is read in background runspaces; the window
# thread only shows results. Nothing changes until the user presses a button (and Windows asks where it must).
# 5.19.0: virus scans (5.27.8: YUMRAM's own engine only, ClamAV retired) - threat database, Quick / Full / folder
# scan with live progress, quarantine (put back or delete). Program updates moved to the Updates page.

# 5.29.3: the open Security page. The window's timer asks for it before the page was ever opened, so it has to exist.
$script:YumSecurityState=$null

function Start-YumSecurityJob {
    # -Quiet (5.28.5): a background re-check that does not mark the page busy (the VPN liveness check every 30 s).
    # 5.28.6 (GitHub #38): + Core\RansomGuard.ps1 - Get-YumSecurityChecks asks Test-YumRansomGuardOn, and without it the
    # "Ransomware guard" line was silently dropped. -More adds modules one job needs (quarantine: the scan engine).
    param([hashtable]$State,[scriptblock]$Work,$Argument,[scriptblock]$Done,[switch]$Quiet,[string[]]$More=@())
    $ps=[powershell]::Create()
    [void]$ps.AddScript({
        param([string]$Root,$Y,[string]$WorkText,$Arg,[string[]]$More) try{ [void][YumRamBackground]::Enter() }catch{};
        foreach($m in @('Core\Logging.ps1','Core\Config.ps1','Core\Elevation.ps1','Core\Uninstaller.ps1','Core\Security.ps1','Core\Vpn.ps1','Core\WireGuard.ps1','Core\YumVpn.ps1','Core\ClamAv.ps1','Core\Dns.ps1','Core\VirusTotal.ps1','Core\RansomGuard.ps1')+@($More | Where-Object { $_ })){ . (Join-Path $Root $m) }
        $script:Yum=$Y
        & ([scriptblock]::Create($WorkText)) $Arg
    }.ToString()).AddArgument([string]$script:Yum.Root).AddArgument($script:Yum).AddArgument($Work.ToString()).AddArgument($Argument).AddArgument([string[]]@($More))
    $job=@{Ps=$ps;Handle=$ps.BeginInvoke();State=$State;Done=$Done;Counted=(-not $Quiet)}
    if(-not $Quiet){ $State.Jobs=[int]$State['Jobs']+1 }   # 5.18.2: the shell shows the page as busy while any job runs
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(300); $t.Tag=$job
    $t.Add_Tick({param($s,$e)
        $j=$s.Tag; if(-not $j.Handle.IsCompleted){return}; $s.Stop()
        if($j.Counted){ $j.State.Jobs=[math]::Max(0,[int]$j.State['Jobs']-1) }
        $res=@(); try{ $res=@($j.Ps.EndInvoke($j.Handle)) }catch{ try{Write-YumLogException -Context 'Security background work failed' -Exception $_.Exception}catch{} }
        try{$j.Ps.Dispose()}catch{}
        try{ & $j.Done $j.State $res }catch{ try{Write-YumLogException -Context 'Security page update failed' -Exception $_.Exception}catch{} }
    })
    $t.Start()
}

function Get-YumQuarantineQuestion {
    # The three questions about a file in quarantine (WORDS-LOST-FILES-QA, part 4).
    param([ValidateSet('save','restore','delete')][string]$Kind,$Item)
    $named=[bool][string]$Item.Original; $size=Format-YumBytes ([long]$Item.Size)
    switch($Kind){
        'save' {
            $d=''; try{ $d=('{0:d}' -f [datetime]$Item.Date) }catch{}
            $when=$(if(-not $d){ '' }elseif($Item.PSObject.Properties['Recovered'] -and [bool]$Item.Recovered){ ' YUMRAM noticed it here on {0}.' -f $d }else{ ' It was moved here on {0}.' -f $d })
            return [pscustomobject]@{Heading='Save this file to a folder?';Button='Save to a folder';Message=(('YUMRAM no longer knows its name, where it was or why it was moved here. Size: {0}.{1}' -f $size,$when)+"`n`nOnly do this if you're sure it isn't harmful.`n`n"+('It gets the name "{0}", without an ending, so a double-click doesn''t start it. It also stays in quarantine.' -f (Get-YumQuarantineCopyName -Item $Item)))}
        }
        'restore' {
            $from=$(if($Item.PSObject.Properties['PlaceFrom'] -and [string]$Item.PlaceFrom -eq 'log'){ "`n`nYUMRAM found this place in its log. Please check that it's right." }else{ '' })
            return [pscustomobject]@{Heading='Put this file back?';Button='Put it back';Message=([string]$Item.Original+$from+"`n`n"+('Why it was quarantined: {0}. Only do this if you are sure it is a false alarm.' -f $Item.Threat))}
        }
        default {
            $m=$(if($named){ [IO.Path]::GetFileName([string]$Item.Original)+"`n`n"+('It was in {0}. Why it was moved here: {1}.' -f (Split-Path ([string]$Item.Original)),$Item.Threat)+"`n`nYUMRAM can't bring it back." }
                else{ ('YUMRAM no longer knows its name or where it was. It may be one of your own files. Size: {0}.' -f $size)+"`n`nYUMRAM can't bring it back. To keep it, choose Cancel, then `"Save to a folder`"." })
            return [pscustomobject]@{Heading='Delete this file for good?';Button='Delete for good';Message=$m}
        }
    }
}
function Confirm-YumQuarantineStep {
    # Cancel is the marked button on all three: Enter alone changes nothing.
    param([string]$Kind,$Item)
    $q=Get-YumQuarantineQuestion -Kind $Kind -Item $Item
    return [bool](Show-YumConfirmOption -Title 'YUMRAM - Quarantine' -Heading $q.Heading -Message $q.Message -OkText $q.Button -CancelText 'Cancel' -Warning -DefaultCancel).Ok
}

function ConvertTo-YumQuarantineRows {
    @(Get-YumQuarantine | ForEach-Object {
        $d=$null; try{ $d=[datetime]$_.Date }catch{}
        $when=$(if($d){'  •  {0:g}' -f $d}else{''})
        if([string]::IsNullOrEmpty([string]$_.Original)){
            # A file in quarantine without its record (5.29.0 and older could lose it, line 225). Words: WORDS-LOST-FILES-QA, part 4.
            New-YumSecurityRow -Area 'Quarantine' -Name 'In quarantine: file without a name' -State 'Info' -Text ('{0}  •  SHA-256 {1}{2}' -f (Format-YumBytes ([long]$_.Size)),$_.Sha256,$when) -Advice 'YUMRAM no longer knows this file''s name or where it was. It may be harmful, or it may be one of your own files. If you aren''t sure, leave it here.' -Action 'quarsave' -ActionText 'Save to a folder' -Data $_
        } else {
            New-YumSecurityRow -Area 'Quarantine' -Name ('In quarantine: {0}' -f [IO.Path]::GetFileName([string]$_.Original)) -State 'Info' -Text ('{0}  •  was in {1}{2}' -f $_.Threat,(Split-Path ([string]$_.Original)),$when) -Advice 'It cannot run from quarantine. Delete it for good, or put it back if you are sure it is a false alarm (check it at virustotal.com first).' -Action 'restore' -ActionText 'Put it back' -Data $_
        }
    })
}

function Get-YumSecuritySection {
    # Which tab a line belongs to.
    param($Row)
    switch([string]$Row.Area){
        { $_ -in 'Protection','Windows' } { return 'Protection' }
        { $_ -in 'Threat check','Virus scan','Quarantine' } { return 'Threats' }
        'Network' { return 'Protection' }   # 5.27.7: remote access, old file sharing, open ports (the VPN has its own page)
        'Privacy' { return 'Privacy' }
        'Browser' { return 'Browsers' }
        default { return 'Protection' }
    }
}

function Get-YumVpnRowGroup {
    # VPN page: which group a line belongs to (the list keeps this order).
    param($Row)
    $a=[string]$Row.Action; $n=[string]$Row.Name
    if($a -eq 'wgauto'){ return 'Settings' }
    if($n -like 'VPN tunnel:*' -or $a -in 'warpon','warpdns','warpfix','wgadd','wgunblock','openvpn' -or $n -eq 'VPN'){ return 'Your VPN' }
    return 'Network'
}

function Test-YumVpnRowConnected {
    # A line of another VPN app that is on - also one that doesn't carry websites (Get-YumVpnStatus puts Reach in Data).
    param($Row)
    if($null -eq $Row){ return $false }
    if([string]$Row.State -eq 'Good'){ return $true }
    return ($Row.PSObject.Properties['Data'] -and $null -ne $Row.Data -and $Row.Data.PSObject.Properties['Reach'] -and [string]$Row.Data.Reach)
}

function Get-YumOtherVpnSay {
    # 5.29.3 (Q-109): the big line for another VPN app that is on. "Protected" only when websites go through it and the last
    # connection check found no leak. $null = no other VPN app is on. One that carries no or not all websites (work, school) is
    # said as that, never as a leak (QA): that websites see your own provider is how it is meant to be.
    param([hashtable]$State)
    $row=@($State['VpnApp'] | Where-Object { Test-YumVpnRowConnected -Row $_ } | Select-Object -First 1)
    if(-not $row.Count){ return $null }
    $leak=@($State['Net'] | Where-Object { $null -ne $_ -and [string]$_.Name -eq 'What websites see' -and [string]$_.State -eq 'Bad' } | Select-Object -First 1)
    $reach=$(if($row[0].PSObject.Properties['Data'] -and $null -ne $row[0].Data -and $row[0].Data.PSObject.Properties['Reach']){[string]$row[0].Data.Reach}else{''})
    if($leak.Count -and $reach -notin 'None','Part'){ return [pscustomobject]@{Head='Your VPN app is leaking';Text=[string]$leak[0].Text;Color='Warning'} }
    if([string]$row[0].State -eq 'Good'){ return [pscustomobject]@{Head='Protected by your VPN app';Text=[string]$row[0].Text;Color='Success'} }
    $head=$(switch([string]$row[0].Data.Reach){ 'Part'{'Your VPN app covers only part of your traffic'}; 'None'{'Your VPN app doesn''t cover websites'}; default{'Your VPN app is connected'} })
    return [pscustomobject]@{Head=$head;Text=[string]$row[0].Text;Color='Brand'}
}

function Get-YumVpnBlockRow {
    # 5.29.3 (Q-048, QA): the line of an internet block a VPN left behind, with or without a marker, or nothing. It comes before
    # everything except a tunnel that is on: websites can't load, so "Connect" can't help. Both views show it.
    param([object[]]$WgRows)
    $rows=@($WgRows | Where-Object { $null -ne $_ })
    if(@($rows | Where-Object { [string]$_.Action -eq 'wgdisconnect' }).Count){ return $null }
    return ($rows | Where-Object { [string]$_.Action -eq 'wgunblock' -or ([string]$_.Action -eq 'wgforget' -and [string]$_.ActionText -eq 'Remove the block') } | Select-Object -First 1)
}

function Update-YumVpnHero {
    # VPN page banner: connected or not, and the one button that matters most right now.
    param([hashtable]$State)
    $ui=$State.Ui
    $wg=@($State['Wg'] | Where-Object { $null -ne $_ })
    $on=@($wg | Where-Object { [string]$_.Action -eq 'wgdisconnect' })
    $other=@($State['VpnApp'] | Where-Object { $null -ne $_ -and ($_.State -eq 'Good' -or (Test-YumVpnRowConnected -Row $_)) -and -not $on.Count })
    $warp=@($wg | Where-Object { [string]$_.Action -eq 'warpon' })
    $first=@($wg | Where-Object { [string]$_.Action -eq 'wgconnect' } | Select-Object -First 1)
    $place=@($State['Net'] | Where-Object { $null -ne $_ -and [string]$_.Name -eq 'This network' } | Select-Object -First 1)
    $open=($place.Count -and $place[0].State -eq 'Warning')
    $ui.HeroAct.Visibility='Collapsed'; $ui.HeroAct.Tag=$null; $State['HeroAction']=''; if($ui.Contains('HeroOff')){ $ui.HeroOff.Visibility='Collapsed' }
    if($on.Count -and [string]$on[0].State -eq 'Warning'){
        # 5.28.5: on, but the server stopped answering (after sleep, or an outage). With the kill switch on this PC has
        # no internet, so it must not say "Connected". The one button turns it off, which gives the internet back.
        $ui.SumState.Text='VPN not working'
        # 5.28.9 (GitHub #60): the button reconnects (off, then on again); next to it "Turn VPN off (internet without VPN)".
        # With the kill switch on, YUMRAM never turns it off by itself (CEO): the block stays until you choose.
        $ui.SumFix.Text=$(if($on[0].Data -and -not [bool]$on[0].Data.KillSwitch){'The VPN server stopped answering, so websites may not load. Press Reconnect, or turn the VPN off.'}else{'The VPN server stopped answering. The kill switch keeps blocking, so programs can''t open new connections around the VPN. Press Reconnect, or turn the VPN off for internet without it.'})
        if($ui.Contains('HeroOff')){ $ui.HeroOff.Visibility='Visible' }
        $ui.HeroIcon.Foreground=$ui.SumState.TryFindResource('Warning')
        if($on[0].Data -and $on[0].Data.PSObject.Properties['Blocked'] -and [bool]$on[0].Data.Blocked){ $ui.SumFix.Text='The VPN stopped unexpectedly. Your internet stays blocked, so programs can''t open new connections around the VPN. Press Reconnect, or turn the VPN off for internet without it.' }
        elseif(Test-YumVpnUpdateToReconnect -Tunnel $on[0].Data){ $ui.SumFix.Text='The VPN server stopped answering. The kill switch keeps blocking, so programs can''t open new connections around the VPN. Press Update VPN and reconnect (YUMRAM''s VPN part needs an update to reconnect without opening the block - Windows asks for permission once), or turn the VPN off for internet without it.' }
        $ui.HeroAct.Content=$(if(Test-YumVpnUpdateToReconnect -Tunnel $on[0].Data){'Update VPN and reconnect'}else{'Reconnect'}); $ui.HeroAct.Tag=$on[0]; $ui.HeroAct.Visibility='Visible'; $State['HeroAction']='wgreconnect'
        # 5.28.9 (CEO, A1): a free VPN that needs a new key is repaired through the engine while the block stays (one prompt;
        # the repair updates an older engine itself) - never by turning the VPN off first.
        if(Test-YumVpnRepairNeeded -Tunnel $on[0].Data){ $ui.SumFix.Text='This free VPN needs a new key. Press Repair VPN: YUMRAM''s VPN part gets one straight from Cloudflare, outside the VPN, while the kill switch keeps blocking other programs (Windows asks for permission once). Or turn the VPN off for internet without it.'; $ui.HeroAct.Content='Repair VPN'; $State['HeroAction']='warpfix' }
        try{ Invoke-YumVpnPendingReconnect -State $State }catch{}
    } elseif($on.Count -and [string]$on[0].StateText -eq 'Connecting'){
        # 5.29.3 (Q-045): the server has not answered yet - this said "Connected".
        $ui.SumState.Text=('Connecting to {0}' -f ([string]$on[0].Name -replace '^VPN tunnel: ',''))
        $ui.SumFix.Text=[string]$on[0].Text
        $ui.HeroIcon.Foreground=$ui.SumState.TryFindResource('Brand')
        $ui.HeroAct.Content='Disconnect'; $ui.HeroAct.Tag=$on[0]; $ui.HeroAct.Visibility='Visible'
    } elseif($on.Count){
        $reach=Get-YumTunnelReach -Tunnel $on[0].Data; $old=Get-YumVpnOldEngineText -Tunnel $on[0].Data   # 5.29.3 (Q-044, Q-127)
        $ui.SumState.Text=$(if($old){'Connected, update needed - {0}'}elseif($reach -eq 'Part'){'Connected for part of your traffic - {0}'}else{'Connected - {0}'}) -f ([string]$on[0].Name -replace '^VPN tunnel: ','')
        $ui.SumFix.Text=(((Get-YumTunnelReachText -Reach $reach)+' '+$old).Trim())
        $ui.HeroIcon.Foreground=$ui.SumState.TryFindResource($(if($reach -eq 'All' -and -not $old){'Success'}else{'Brand'}))
        $ui.HeroAct.Content='Disconnect'; $ui.HeroAct.Tag=$on[0]; $ui.HeroAct.Visibility='Visible'
    } elseif($null -ne ($block=Get-YumVpnBlockRow -WgRows $wg)){
        $ui.SumState.Text='An internet block is left'
        $ui.SumFix.Text=[string]$block.Text+' '+[string]$block.Advice
        $ui.HeroIcon.Foreground=$ui.SumState.TryFindResource('Warning')
        $ui.HeroAct.Content='Remove the block'; $ui.HeroAct.Tag=$block; $ui.HeroAct.Visibility='Visible'
    } elseif($other.Count){
        $say=Get-YumOtherVpnSay -State $State
        $ui.SumState.Text=$say.Head
        $ui.SumFix.Text=$say.Text
        $ui.HeroIcon.Foreground=$ui.SumState.TryFindResource($say.Color)
    } elseif(-not $wg.Count -and -not @($State['Net']).Count){
        $ui.SumState.Text='Checking your connection…'; $ui.SumFix.Text=''
        $ui.HeroIcon.Foreground=$ui.SumState.TryFindResource('Brand')
    } else {
        $ui.SumState.Text='Not connected'
        $ui.SumFix.Text=$(if($open){'You are on an open Wi-Fi (no password) - connect before you sign in anywhere.'}else{'Your internet provider and the Wi-Fi owner can see which sites you visit.'})
        $ui.HeroIcon.Foreground=$ui.SumState.TryFindResource($(if($open){'Warning'}else{'TextMuted'}))
        if($first.Count){ $ui.HeroAct.Content=('Connect {0}' -f ([string]$first[0].Name -replace '^VPN tunnel: ','' -replace ' - .*$','')); $ui.HeroAct.Tag=$first[0]; $ui.HeroAct.Visibility='Visible' }
        elseif($warp.Count){ $ui.HeroAct.Content='Turn on the free VPN'; $ui.HeroAct.Tag=$warp[0]; $ui.HeroAct.Visibility='Visible' }
    }
}

function Get-YumVpnPlaces {
    # 5.27.8: the Location picker of the simple VPN view - the free VPN first ("Fastest"), then each country / tunnel.
    # Pure (tested): rows in, [pscustomobject]@{Label;Row;On} out.
    param([object[]]$WgRows)
    $places=@()
    $rows=@($WgRows | Where-Object { $null -ne $_ })
    foreach($r in $rows){
        if([string]$r.Action -notin 'wgconnect','wgdisconnect'){ continue }
        $warp=$false; try{ $warp=[bool](Test-YumWarpTunnel $r.Data) }catch{}
        $label=if($warp){'Fastest - free VPN (nearest location)'}else{([string]$r.Name -replace '^VPN tunnel: ','')}
        $p=[pscustomobject]@{Label=$label;Row=$r;On=([string]$r.Action -eq 'wgdisconnect');Warp=$warp}
        if($warp){ $places=@($p)+$places }else{ $places+=$p }
    }
    if(-not @($places | Where-Object { $_.Warp }).Count){
        $setup=@($rows | Where-Object { [string]$_.Action -eq 'warpon' } | Select-Object -First 1)
        if($setup.Count){ $places=@([pscustomobject]@{Label='Fastest - free VPN (nearest location)';Row=$setup[0];On=$false;Warp=$true})+$places }
    }
    return $places
}

function Update-YumVpnSimple {
    # 5.27.8 (user: "SUPER USER FRIENDLY"): the simple VPN view - one big button, Location, three cards.
    param([hashtable]$State)
    $ui=$State.Ui; if(-not $ui.Contains('SimplePanel')){ return }
    $simple=((Get-YumViewMode) -eq 'Simple')
    $ui.SimplePanel.Visibility=$(if($simple){'Visible'}else{'Collapsed'})
    $ui.DetailedPanel.Visibility=$(if($simple){'Collapsed'}else{'Visible'})
    $ui.HeroCard.Visibility=$(if($simple){'Collapsed'}else{'Visible'})
    $ui.ViewMode.Content=$(if($simple){'Detailed view'}else{'Simple view'})
    if(-not $simple){ return }
    $wg=@($State['Wg'] | Where-Object { $null -ne $_ })
    $places=@(Get-YumVpnPlaces -WgRows $wg)
    $on=@($places | Where-Object { $_.On } | Select-Object -First 1)
    $other=@($State['VpnApp'] | Where-Object { (Test-YumVpnRowConnected -Row $_) -and -not $on.Count })
    $loading=(-not $wg.Count -and -not @($State['Net']).Count)
    # Location: rebuilt only when the choices change, so a choice is never lost while the page refreshes.
    $labels=(@($places | ForEach-Object { $_.Label }) -join '|')
    if([string]$State['PlaceLabels'] -ne $labels){
        $State['PlaceBusy']=$true
        try{
            $want=$(if($on.Count){$on[0].Label}elseif($State['PlaceName']){[string]$State['PlaceName']}else{[string]$script:Yum.Config['VpnPlace']})
            $ui.Place.ItemsSource=$null; $ui.Place.ItemsSource=@($places | ForEach-Object { [string]$_.Label })
            $pick=@($places | Where-Object { $_.Label -eq $want } | Select-Object -First 1); if(-not $pick.Count -and $places.Count){ $pick=@($places[0]) }
            if($pick.Count){ $ui.Place.SelectedItem=[string]$pick[0].Label }
        } finally { $State['PlaceBusy']=$false }
        $State['PlaceLabels']=$labels
    } elseif($on.Count -and $ui.Place.SelectedItem -and [string]$ui.Place.SelectedItem -ne $on[0].Label){
        $State['PlaceBusy']=$true; try{ $ui.Place.SelectedItem=[string]$on[0].Label } finally { $State['PlaceBusy']=$false }
    }
    $ui.Place.IsEnabled=($places.Count -gt 1)
    $place=@($State['Net'] | Where-Object { $null -ne $_ -and [string]$_.Name -eq 'This network' } | Select-Object -First 1)
    $open=($place.Count -and $place[0].State -eq 'Warning')
    $block=Get-YumVpnBlockRow -WgRows $wg
    $ui.BigPower.IsEnabled=(-not $loading -and ($places.Count -gt 0 -or $null -ne $block) -and -not $State['WgConnectingNow'])
    $dead=($on.Count -and [string]$on[0].Row.State -eq 'Warning')
    if($ui.Contains('BigOff')){ $ui.BigOff.Visibility=$(if($dead){'Visible'}else{'Collapsed'}); $ui.BigOff.IsEnabled=(-not $State['WgConnectingNow']) }
    if($dead){
        # 5.28.5: see Update-YumVpnHero - on, but the server stopped answering.
        $ui.BigPower.Background=$ui.BigState.TryFindResource('Warning'); $ui.BigPower.Foreground=$ui.BigState.TryFindResource('Bg')
        $ui.BigPowerText.Text=$(if(Test-YumVpnUpdateToReconnect -Tunnel $on[0].Row.Data){'Update VPN and reconnect'}else{'Reconnect'})   # 5.28.9 (GitHub #60): see Update-YumVpnHero
        $ui.BigState.Text='VPN not working'
        $ui.BigSub.Text=$(if($on[0].Row.Data -and -not [bool]$on[0].Row.Data.KillSwitch){'The VPN server stopped answering, so websites may not load. Press Reconnect, or turn the VPN off.'}else{'The VPN server stopped answering. The kill switch keeps blocking, so programs can''t open new connections around the VPN. Press Reconnect, or turn the VPN off for internet without it.'})
        if($on[0].Row.Data -and $on[0].Row.Data.PSObject.Properties['Blocked'] -and [bool]$on[0].Row.Data.Blocked){ $ui.BigSub.Text='The VPN stopped unexpectedly. Your internet stays blocked, so programs can''t open new connections around the VPN. Press Reconnect, or turn the VPN off for internet without it.' }
        elseif(Test-YumVpnUpdateToReconnect -Tunnel $on[0].Row.Data){ $ui.BigSub.Text='The VPN server stopped answering. The kill switch keeps blocking, so programs can''t open new connections around the VPN. Press Update VPN and reconnect (YUMRAM''s VPN part needs an update to reconnect without opening the block - Windows asks for permission once), or turn the VPN off for internet without it.' }
        if(Test-YumVpnRepairNeeded -Tunnel $on[0].Row.Data){ $ui.BigSub.Text='This free VPN needs a new key. Press Repair VPN: YUMRAM''s VPN part gets one straight from Cloudflare, outside the VPN, while the kill switch keeps blocking other programs (Windows asks for permission once). Or turn the VPN off for internet without it.'; $ui.BigPowerText.Text='Repair VPN' }   # 5.28.9 (A1)
    } elseif($on.Count){
        $ui.BigPowerText.Text='Disconnect'
        $reach=Get-YumTunnelReach -Tunnel $on[0].Row.Data; $old=Get-YumVpnOldEngineText -Tunnel $on[0].Row.Data; $waiting=([string]$on[0].Row.StateText -eq 'Connecting')
        if($reach -eq 'All' -and -not $old -and -not $waiting){ $ui.BigPower.Background=$ui.BigState.TryFindResource('Success'); $ui.BigPower.Foreground=$ui.BigState.TryFindResource('Bg') }
        else{ $ui.BigPower.Background=$ui.BigState.TryFindResource('Accent'); $ui.BigPower.Foreground=(Get-YumBrush '#FFFFFE') }   # not green: green means protected
        if($waiting){ $ui.BigState.Text='Connecting'+[char]0x2026; $ui.BigSub.Text=[string]$on[0].Row.Text }   # 5.29.3 (Q-045): see Update-YumVpnHero
        else{
            # 5.29.3 (Q-044): "protected" only when everything goes through the VPN. Q-127 (QA): not above "can go past the VPN" either.
            $ui.BigState.Text=$(if($old){'Connected, update needed'}else{switch($reach){ 'All'{'You''re protected'}; 'Part'{'Connected for part of your traffic'}; default{'Connected'} }})
            $ui.BigSub.Text=(('Connected: {0}. {1} {2}' -f $on[0].Label,(Get-YumTunnelReachText -Reach $reach),$old).Trim())
        }
    } elseif($null -ne $block -and -not $State['WgConnectingNow']){
        # 5.29.3 (Q-048, QA): this view said "Press Connect" while the block kept every website from loading.
        $ui.BigPower.Background=$ui.BigState.TryFindResource('Warning'); $ui.BigPower.Foreground=$ui.BigState.TryFindResource('Bg')
        $ui.BigPowerText.Text='Remove the block'
        $ui.BigState.Text='An internet block is left'
        $ui.BigSub.Text=[string]$block.Text+' '+[string]$block.Advice
    } else {
        $ui.BigPower.Background=$ui.BigState.TryFindResource('Accent'); $ui.BigPower.Foreground=(Get-YumBrush '#FFFFFE')   # OnAccent (#5): white only where it reads on the theme's accent
        $ui.BigPowerText.Text=$(if($State['WgConnectingNow']){'Connecting…'}else{'Connect'})
        if($loading){ $ui.BigState.Text='Checking your connection…'; $ui.BigSub.Text='' }
        elseif($other.Count){ $say=Get-YumOtherVpnSay -State $State; $ui.BigState.Text=$say.Head; $ui.BigSub.Text=$say.Text }
        elseif(-not $places.Count){ $ui.BigState.Text='VPN not available'; $ui.BigSub.Text='Switch to Detailed view to add a VPN.' }
        else{
            $ui.BigState.Text='You''re not protected'
            $ui.BigSub.Text=$(if([string]$script:Yum['WarpHealth'] -eq 'Gone'){'The free VPN needs a quick repair (Cloudflare no longer knows this PC). Press Connect and YUMRAM repairs it - Windows asks for permission once.'}elseif([string]$script:Yum['WarpHealth'] -eq 'NoAnswer'){'The free VPN got no answer last time. Press Connect and YUMRAM repairs it (a new key from Cloudflare) - Windows asks for permission once.'}elseif($open){'You are on an open Wi-Fi (no password) - anyone nearby can read what is not encrypted. Press Connect - it''s free.'}else{'Your internet provider and the Wi-Fi owner can see which sites you visit. Press Connect - it''s free, with no account.'})
        }
    }
    Set-YumVpnBigPowerFit -Ui $ui
    # 5.28.6 (GitHub #38): screen readers say what the big button does now ("Connect the VPN", "Disconnect the VPN").
    try{ [System.Windows.Automation.AutomationProperties]::SetName($ui.BigPower,(Get-YumVpnBigPowerName -Text ([string]$ui.BigPowerText.Text))) }catch{}
    $seen=@($State['Net'] | Where-Object { $null -ne $_ -and [string]$_.Name -eq 'What websites see' } | Select-Object -First 1)
    $ui.TileSeen.Text=$(if($seen.Count -and [string]$seen[0].StateText -ne 'Not checked'){[string]$seen[0].Text}else{'Not checked yet. Check to see the country and provider websites see.'})
    $sp=@($State['Speed'] | Where-Object { $null -ne $_ } | Select-Object -First 1)
    $ui.TileSpeed.Text=$(if($sp.Count -and $sp[0].Data -and $sp[0].Data.Ok){ $d=$sp[0].Data; $g=@(([string]$sp[0].Text -split '\. ') | Where-Object { $_ -like 'Good for*' } | Select-Object -First 1); ('{0:N0} Mbps down  •  {1:N0} up  •  {2:N0} ms ping{3}' -f [double]$d.DownMbps,[double]$d.UpMbps,[double]$d.PingMs,$(if($g.Count){"`n"+$g[0].TrimEnd('.')+'.'}else{''})) }elseif($sp.Count -and [string]$sp[0].StateText -ne 'Not tested'){ [string]$sp[0].Text }else{'Not tested yet. About 15 seconds.'})
    $ui.TileNet.Text=$(if($place.Count){[string]$place[0].Text}elseif($loading){'Checking…'}else{'No network with internet found right now.'})
    # 5.28.4: ad and tracker blocking (Core\Dns.ps1): the same line as the list, one button.
    $ab=@($State['AdBlock'] | Where-Object { $null -ne $_ } | Select-Object -First 1)
    if($ui.Contains('TileAds')){ $ui.TileAds.Text=$(if($ab.Count){[string]$ab[0].Text}else{'Checking'+[char]0x2026}); $ui.TileAdsBtn.Content=$(if($ab.Count){[string]$ab[0].ActionText}else{'Turn on'}); $ui.TileAdsBtn.IsEnabled=[bool]$ab.Count }
    $State['AutoBusy']=$true; try{ $ui.AutoOpenWifi.IsChecked=($script:Yum.Config['VpnAutoConnectOpenWifi'] -ne $false) } finally { $State['AutoBusy']=$false }
    Update-YumOpenWifiNote -State $State
}

function Update-YumOpenWifiNote {
    # 5.29.3 (line 233): under the switch, while it is on and Windows gave no answer about this Wi-Fi.
    param([hashtable]$State)
    try{
        $ui=$State.Ui; $t=Get-YumOpenWifiSwitchNote -Rows @($State['Net']) -On ([bool]$ui.AutoOpenWifi.IsChecked)
        $ui.AutoOpenWifiNote.Text=$t; $ui.AutoOpenWifiNote.Visibility=$(if($t){'Visible'}else{'Collapsed'})
    }catch{}
}

function Set-YumWarpNeedsRepair {
    # 5.28.8: kept in the settings so "Connect repairs it" survives a restart; cleared once a repair or a connect worked.
    param([bool]$On)
    try{ if([bool]$script:Yum.Config['WarpNeedsRepair'] -ne $On){ Update-YumConfigValue -Name 'WarpNeedsRepair' -Value $On } }catch{}
}

function Invoke-YumWarpHealthWatch {
    # 5.27.8: the free VPN looks after itself - 2 minutes after YUMRAM starts and then once a day it asks Cloudflare
    # (in the background, low priority) whether this PC's free-VPN device is still registered. Only a clear "gone" counts:
    # then the VPN page's big button repairs it (one Windows prompt). Offline = nothing happens.
    $now=Get-Date
    # 5.28.8 (CEO): "Connect repairs it" survives a restart (it used to live in memory only).
    if($null -eq $script:Yum['WarpHealthStart']){ $script:Yum['WarpHealthStart']=$now; try{ if($script:Yum.Config['WarpNeedsRepair'] -and -not $script:Yum['WarpHealth']){ $script:Yum['WarpHealth']='NoAnswer' } }catch{}; return }
    $job=$script:Yum['WarpHealthJob']
    if($job){
        if(-not $job.Handle.IsCompleted){ return }
        $script:Yum['WarpHealthJob']=$null
        $res='Unknown'; try{ $res=[string](@($job.Ps.EndInvoke($job.Handle)) | Select-Object -Last 1) }catch{}
        try{ $job.Ps.Dispose() }catch{}
        $was=[string]$script:Yum['WarpHealth']
        # 5.28.8: the config runs with a key Cloudflare does not know (an earlier failed update) - the same repair as no answer.
        if($res -eq 'KeyMismatch'){ $script:Yum['WarpHealth']='NoAnswer'; Set-YumWarpNeedsRepair $true; try{ Show-YumToast -Text 'The free VPN needs a quick repair - open the VPN page and press Connect.' -Kind 'Warn' -Seconds 8 }catch{} }
        elseif($res -ne 'Ok' -or $was -ne 'NoAnswer'){ $script:Yum['WarpHealth']=$res }
        try{ Write-YumLog ('Free VPN check: {0}.' -f $res) }catch{}
        if($res -eq 'Gone' -and $was -ne 'Gone'){ try{ Show-YumToast -Text 'The free VPN needs a quick repair - open the VPN page and press Connect.' -Kind 'Warn' -Seconds 8 }catch{} }
        try{ $pg=$script:Yum.Pages['Vpn']; if($pg -and $pg.Window.Tag){ Update-YumVpnSimple -State $pg.Window.Tag } }catch{}
        return
    }
    if(($now-[datetime]$script:Yum['WarpHealthStart']).TotalSeconds -lt 120){ return }
    $last=$script:Yum['WarpHealthAt']; if($last -and ($now-[datetime]$last).TotalHours -lt 24){ return }
    $script:Yum['WarpHealthAt']=$now
    # 5.28.9: also while devices wait to be forgotten (Test-YumWarpRegistration sends those first, then says 'None').
    if(-not (Test-YumWarpCheckWanted)){ return }
    $ps=[powershell]::Create()
    [void]$ps.AddScript({ param([string]$Root,$Y) try{ [void][YumRamBackground]::Enter() }catch{}; foreach($m in 'Core\Logging.ps1','Core\Config.ps1','Core\YumVpn.ps1'){ . (Join-Path $Root $m) }; $script:Yum=$Y; Test-YumWarpRegistration }).AddArgument([string]$script:Yum.Root).AddArgument($script:Yum)
    $script:Yum['WarpHealthJob']=@{Ps=$ps;Handle=$ps.BeginInvoke()}
}

function Invoke-YumVpnLivenessWatch {
    # 5.28.9 (GitHub #60): every 10 s, from the files YumTunnel.exe writes (no service queries): the byte counters for
    # "bytes go out and nothing comes back", and when a connected tunnel stops getting answers, one tray message and a
    # "Reconnect the VPN" item in the tray menu - also with the VPN page closed. Cleared when it answers again or is off.
    $now=Get-Date; $last=$script:Yum['VpnWatchAt']; if($last -and ($now-[datetime]$last).TotalSeconds -lt 10){ return }; $script:Yum['VpnWatchAt']=$now
    # 5.28.9 (CEO, GitHub #61): once per YUMRAM start, a block left from an earlier Windows start is removed.
    try{ Start-YumVpnBootCleanup; $bj=$script:Yum['VpnBootCleanupJob']; if($null -ne $bj -and $null -ne $bj['Ps'] -and $bj.Handle.IsCompleted){ $p=$bj.Ps; $bj['Ps']=$null; try{ [void]$p.EndInvoke($bj.Handle) }finally{ $p.Dispose() }; Show-YumVpnLeftBlockNotice } }catch{ try{ Write-YumLogException -Context 'VPN boot cleanup' -Exception $_.Exception }catch{} }
    $bad=$null
    foreach($t in @(Get-YumWireGuardList)){
        $eng=$(if($t.PSObject.Properties['Engine'] -and [string]$t.Engine){[string]$t.Engine}else{'WireGuard'}); if($eng -ne 'YUMRAM'){ continue }
        $st=Get-YumOwnTunnelStatus -Name ([string]$t.Name); if($null -eq $st -or [string]$st.State -notin 'Connected','Connecting'){ continue }
        # GitHub #61: the engine is gone (restarts ran out) but its kill switch still blocks - said as such, not "No answer".
        if($(try{ [bool](Test-YumTunnelBlockedByStoppedEngine -Name ([string]$t.Name) -Now $now) }catch{ $false })){ $bad=[pscustomobject]@{Name=[string]$t.Name;Label=[string]$t.Label;Blocked=$true}; try{ $bad.Label=Get-YumVpnTunnelDisplayLabel ([pscustomobject]@{Name=[string]$t.Name;Label=[string]$t.Label;Server=[string]$t.Server;Provider=[string]$t.Provider}) }catch{}; break }
        # The engine rewrites its file every 3 s: an older file means it is not running (a crash restart is on its way, or
        # the check above says it is blocked), not that the server stopped answering.
        $upd=$null; try{ if($st.PSObject.Properties['Updated'] -and [string]$st.Updated){ $upd=[datetime]::Parse([string]$st.Updated).ToLocalTime() } }catch{}
        if($upd -and ($now-$upd).TotalSeconds -gt 15){ continue }
        $hs=$null; $started=$null
        try{ if([string]$st.LastHandshake){ $hs=[datetime]::Parse([string]$st.LastHandshake).ToLocalTime() } }catch{}
        try{ if($st.PSObject.Properties['Started'] -and [string]$st.Started){ $started=[datetime]::Parse([string]$st.Started).ToLocalTime() } }catch{}
        try{ if($st.PSObject.Properties['RxBytes']){ Add-YumTunnelTrafficSample -Name ([string]$t.Name) -Rx ([long]$st.RxBytes) -Tx ([long]$st.TxBytes) -Now $now } }catch{}
        $tun=[pscustomobject]@{Name=[string]$t.Name;Label=[string]$t.Label;Server=[string]$t.Server;Provider=[string]$t.Provider;KillSwitch=[bool]$t.KillSwitch;Engine='YUMRAM';Running=$true;Error='';LastHandshake=$hs;EngineState=[string]$st.State;Started=$started}
        $l=Get-YumTunnelLiveness -Tunnel $tun -Now $now
        if($l.Level -eq 'Warning'){ $bad=[pscustomobject]@{Name=[string]$t.Name;Label=(Get-YumVpnTunnelDisplayLabel $tun);Blocked=$false}; break }
    }
    $was=[string]$script:Yum['VpnWatchKey']; $key=$(if($bad){'{0}|{1}' -f $bad.Name,[bool]$bad.Blocked}else{''})
    $script:Yum['VpnNoAnswer']=$(if($bad){$bad.Name}else{''}); $script:Yum['VpnWatchKey']=$key
    if($bad -and $was -ne $key){
        if($bad.Blocked){
            try{ Write-YumLog ('VPN: {0} stopped unexpectedly; its kill switch still blocks.' -f $bad.Name) }catch{}
            try{ Show-YumTrayNotice -Title ('VPN stopped unexpectedly: {0}' -f $bad.Label) -Text 'Your internet stays blocked, so programs can''t open new connections around the VPN. Click here to Reconnect or turn the VPN off.' -Warning -OnClick 'vpn' }catch{}
            try{ Show-YumToast -Text ('The VPN stopped unexpectedly ({0}). Your internet stays blocked - open the VPN page to Reconnect or turn the VPN off.' -f $bad.Label) -Kind 'Warn' -Seconds 8 }catch{}
        } else {
        try{ Write-YumLog ('VPN: {0} stopped answering.' -f $bad.Name) }catch{}
        $msg='Websites may not load. Click here to Reconnect or turn the VPN off - or right-click the YUMRAM icon.'
        try{ Show-YumTrayNotice -Title ('VPN not answering: {0}' -f $bad.Label) -Text $msg -Warning -OnClick 'vpn' }catch{}
        try{ Show-YumToast -Text ('The VPN server stopped answering ({0}). Open the VPN page and press Reconnect.' -f $bad.Label) -Kind 'Warn' -Seconds 8 }catch{}
        }
        try{ $pg=$script:Yum.Pages['Vpn']; if($pg -and $pg.Window.Tag){ Update-YumWireGuardRows -State $pg.Window.Tag } }catch{}
    }
}

function Test-YumVpnRepairNeeded {
    # 5.28.9 (CEO, option C): inside the kill switch's block YUMRAM cannot reach Cloudflare to repair the free VPN, and
    # the block never gets a hole for it. So "No answer" keeps Reconnect and Turn VPN off (neither asks for permission),
    # and when YUMRAM knows a repair is needed (Cloudflare forgot this PC, or the engine runs a key Cloudflare does not
    # know) the line says so: turn the VPN off, then Connect repairs it with one Windows prompt.
    param($Tunnel)
    try{
        if($null -ne $Tunnel -and (Test-YumWarpTunnel $Tunnel)){
            return ([string]$script:Yum['WarpHealth'] -eq 'Gone' -or [bool]$script:Yum.Config['WarpNeedsRepair'] -or (Test-YumWarpKeyMismatch))
        }
    }catch{}
    return $false
}

function Invoke-YumVpnTurnOffDead {
    # 5.28.9 (CEO, GitHub #60): "Turn VPN off (internet without VPN)" - the tunnel that stopped answering is disconnected
    # (the user's choice; the same Disconnect as the list's button, no Windows prompt).
    param([hashtable]$State)
    $dead=@(@($State['Wg']) | Where-Object { $null -ne $_ -and [string]$_.Action -eq 'wgdisconnect' -and [string]$_.State -eq 'Warning' } | Select-Object -First 1)
    if(-not $dead.Count){ return }
    foreach($r in @($State.Ui.Items.ItemsSource)){ if([string]$r.Name -eq [string]$dead[0].Name){ $State.Ui.Items.SelectedItem=$r } }
    Invoke-YumSecurityAction -State $State -Action 'wgdisconnect'
}

function Invoke-YumVpnReconnectFromTray {
    # 5.28.9 (GitHub #60): the tray's "Reconnect the VPN" / "Turn the VPN off": opens the VPN page; once its list shows
    # the tunnel that stopped answering, the same step as its buttons runs (Invoke-YumVpnPendingReconnect).
    param([ValidateSet('wgreconnect','wgdisconnect')][string]$Action='wgreconnect')
    $script:Yum['VpnReconnectAsked']=Get-Date; $script:Yum['VpnTrayAction']=$Action
    try{ $pg=$script:Yum.Pages['Vpn']; if($pg -and $pg.Window.Tag){ Show-YumMainWindow; Update-YumWireGuardRows -State $pg.Window.Tag; return } }catch{}
    Show-YumMainWindow; Show-YumVpn
}

function Invoke-YumVpnPendingReconnect {
    # Runs the tray's Reconnect once the VPN page lists the tunnel as not answering (asked less than 2 minutes ago).
    param([hashtable]$State)
    $at=$script:Yum['VpnReconnectAsked']; if(-not $at){ return }
    if(((Get-Date)-[datetime]$at).TotalMinutes -gt 2){ $script:Yum['VpnReconnectAsked']=$null; return }
    if($State['WgConnectingNow']){ return }
    $dead=@(@($State['Wg']) | Where-Object { $null -ne $_ -and [string]$_.Action -eq 'wgdisconnect' -and [string]$_.State -eq 'Warning' } | Select-Object -First 1)
    if(-not $dead.Count){ return }
    $script:Yum['VpnReconnectAsked']=$null; $act=$(if([string]$script:Yum['VpnTrayAction']){[string]$script:Yum['VpnTrayAction']}else{'wgreconnect'}); $script:Yum['VpnTrayAction']=$null
    foreach($r in @($State.Ui.Items.ItemsSource)){ if([string]$r.Name -eq [string]$dead[0].Name){ $State.Ui.Items.SelectedItem=$r } }
    try{ Invoke-YumSecurityAction -State $State -Action $act }catch{ try{ Write-YumLogException -Context 'VPN reconnect from the tray' -Exception $_.Exception }catch{} }
}

function Set-YumVpnBigPowerFit {
    # 5.28.9 (QA A1, CEO): the round button is 136 px. Its label wraps (Vpn.xaml); a label that needs two lines, such as
    # "Update VPN and reconnect", gets 15 px text and a smaller icon so both lines stay inside the circle. Short labels
    # keep 17 px. Tests\VpnBigButtonLayoutTest.ps1 checks every label the page sets.
    param($Ui)
    if(-not $Ui.Contains('BigPowerText')){ return }
    $tb=$Ui['BigPowerText']; $icon=$(if($Ui.Contains('BigPowerIcon')){$Ui['BigPowerIcon']}else{$null})
    $tb.FontSize=17; if($icon){ $icon.FontSize=38 }
    $tb.Measure((New-Object System.Windows.Size([double]::PositiveInfinity,[double]::PositiveInfinity)))
    $lines=($tb.DesiredSize.Height-$tb.Margin.Top-$tb.Margin.Bottom)/(17*$tb.FontFamily.LineSpacing)   # DesiredSize includes the margin
    if($lines -gt 1.5){ $tb.FontSize=15; if($icon){ $icon.FontSize=30 } }
}

function Get-YumVpnBigPowerName {
    # Screen readers: "Connect the VPN", "Disconnect the VPN"; a label that names the VPN itself says "the VPN" once
    # ("Update the VPN and reconnect", not "Update VPN and reconnect the VPN").
    param([string]$Text)
    $t=$Text.TrimEnd([char]0x2026).Trim()
    if($t -eq 'Remove the block'){ return 'Remove the internet block' }
    if($t -match '\bVPN\b'){ return ($t -replace '\bVPN\b','the VPN') }
    return ('{0} the VPN' -f $t)
}

function Invoke-YumVpnBigPower {
    # The big button: disconnect what is connected, else connect the chosen location (setting up the free VPN once).
    param([hashtable]$State,$Place=$null)
    $places=@(Get-YumVpnPlaces -WgRows @($State['Wg']))
    $on=@($places | Where-Object { $_.On } | Select-Object -First 1)
    $chosen=@($places | Where-Object { $_.Label -eq [string]$State.Ui.Place.SelectedItem } | Select-Object -First 1)
    # 5.29.3 (Q-048, QA): a block that is left goes first; nothing can connect through it.
    $block=Get-YumVpnBlockRow -WgRows @($State['Wg'])
    if($null -eq $Place -and $null -ne $block){
        foreach($r in @($State.Ui.Items.ItemsSource)){ if([string]$r.Name -eq [string]$block.Name){ $State.Ui.Items.SelectedItem=$r } }
        if([string]$State.Ui.Items.SelectedItem.Name -ne [string]$block.Name){ return }
        $jobs=[int]$State['Jobs']; $State.Ui.BigPower.IsEnabled=$false   # one question from Windows at a time; the page's refresh switches it on again
        Invoke-YumSecurityAction -State $State
        if([int]$State['Jobs'] -le $jobs){ $State.Ui.BigPower.IsEnabled=$true }
        return
    }
    $target=$(if($null -ne $Place){$Place}elseif($on.Count){$on[0]}elseif($chosen.Count){$chosen[0]}elseif($places.Count){$places[0]}else{$null})
    if($null -eq $target){ return }
    $row=$target.Row
    foreach($r in @($State.Ui.Items.ItemsSource)){ if([string]$r.Name -eq [string]$row.Name){ $State.Ui.Items.SelectedItem=$r } }
    if([string]$State.Ui.Items.SelectedItem.Name -ne [string]$row.Name){ return }
    $State['PlaceName']=[string]$target.Label; try{ if(-not $target.On){ Update-YumConfigValue -Name VpnPlace -Value ([string]$target.Label) } }catch{}
    # The free VPN's device is gone at Cloudflare: connecting would never work, so the button repairs it instead.
    if($target.Warp -and -not $target.On -and [string]$script:Yum['WarpHealth'] -eq 'Gone' -and [string]$row.Action -eq 'wgconnect'){ Invoke-YumSecurityAction -State $State -Action 'warprepair'; return }
    # 5.28.9 (GitHub #60): on, but the server stopped answering - the button reconnects.
    # 5.28.9 (CEO, A1): a free VPN that needs a new key - repaired through the engine, the block stays.
    if($target.On -and [string]$row.State -eq 'Warning' -and (Test-YumVpnRepairNeeded -Tunnel $row.Data)){ Invoke-YumSecurityAction -State $State -Action 'warpfix'; return }
    if($target.On -and [string]$row.State -eq 'Warning'){ Invoke-YumSecurityAction -State $State -Action 'wgreconnect'; return }
    Invoke-YumSecurityAction -State $State
}

function Update-YumSecurityList {
    param([hashtable]$State)
    $ui=$State.Ui
    if([string]$State['Mode'] -eq 'Vpn'){
        # 5.27.7: the VPN page - your VPN first (tunnels, free VPN, countries), then this network, settings last.
        # Another VPN app: shown when it is installed or connected - not "no VPN installed" (the free VPN is right
        # there) and not when the connected adapter is just one of YUMRAM's own tunnels.
        $ours=@($State['Wg'] | Where-Object { [string]$_.Action -eq 'wgdisconnect' }).Count
        $app=@($State['VpnApp'] | Where-Object { $null -ne $_ -and [string]$_.Action -ne 'openvpn' -and -not ($ours -and (Test-YumVpnRowConnected -Row $_)) })
        $rows=@(@($State['Wg'])+@($app)+@($State['Net'])+@($State['Speed'])+@($State['Dns'])+@($State['AdBlock']) | Where-Object { $null -ne $_ })
        foreach($r in $rows){ $r | Add-Member -NotePropertyName Group -NotePropertyValue (Get-YumVpnRowGroup $r) -Force }
        $order=@{'Your VPN'=0;'Network'=1;'Settings'=2}
        $rows=@($rows | Sort-Object @{Expression={ $order[[string]$_.Group] }},@{Expression={ [array]::IndexOf($rows,$_) }})
        $sel=$ui.Items.SelectedItem
        $ui.Items.ItemsSource=$null; $ui.Items.ItemsSource=$rows
        if($null -ne $sel){ foreach($r in $rows){ if([string]$r.Name -eq [string]$sel.Name){ $ui.Items.SelectedItem=$r; break } } }
        try{ Update-YumVpnHero -State $State }catch{}
        try{ Update-YumVpnSimple -State $State }catch{ try{ Write-YumLogException -Context 'VPN simple view' -Exception $_.Exception }catch{} }
        if(-not [bool]$State['Busy'] -and -not [string]$State['Message'] -and -not [int]$State['Jobs'] -and (Get-YumViewMode) -eq 'Simple'){ $ui.Details.Text=('Updated {0:t}' -f (Get-Date)) }
        elseif(-not [bool]$State['Busy'] -and -not [string]$State['Message'] -and -not [int]$State['Jobs']){ $ui.Details.Text=('{0} tunnel{1}  •  {2:T}' -f @($State['Wg'] | Where-Object { [string]$_.Name -like 'VPN tunnel:*' }).Count,$(if(@($State['Wg'] | Where-Object { [string]$_.Name -like 'VPN tunnel:*' }).Count -eq 1){''}else{'s'}),(Get-Date)) }
        return
    }
    # Security: the VPN, this network and DNS are on the VPN page now.
    $checks=@($State.Checks | Where-Object { $null -ne $_ -and [string]$_.Name -ne 'VPN' })
    $rows=@(@($checks)+@($State['Guard'])+@($State.Exposure)+@($State.Threats)+@($State.Ext)+@($State.ClamFound)+@($State.Quarantine)+@(if($script:YumQuarantineBusy){ New-YumSecurityRow -Area 'Quarantine' -Name 'In quarantine' -State 'Info' -Text 'YUMRAM is still moving a file. This list may not be complete yet.' })+@($State['ClamLeft'])+@(Get-YumDefenderUndoRow)+@($State.Privacy) | Where-Object { $null -ne $_ })
    # Problems first, then the rest in their order.
    $rank=@{Bad=0;Warning=1;Info=2;Good=3}
    $rows=@($rows | Sort-Object @{Expression={ $rank[[string]$_.State] }},@{Expression={ [array]::IndexOf($rows,$_) }})
    $all=$rows
    $want='All'
    try{
        $sec=$ui['Sections']
        if($null -ne $sec){
            if($null -ne $sec.SelectedItem){ $want=[string]$sec.SelectedItem.Tag }; if(-not $want){ $want='All' }
            if($want -ne 'All'){ $rows=@($rows | Where-Object { (Get-YumSecuritySection $_) -eq $want }) }
            if((Get-YumViewMode) -eq 'Simple'){ $rows=@(Select-YumSimpleRows -Rows $rows -What 'checks') }
        }
    }catch{}
    $sel=$ui.Items.SelectedItem
    $ui.Items.ItemsSource=$null; $ui.Items.ItemsSource=$rows
    if($null -ne $sel){ foreach($r in $rows){ if([string]$r.Name -eq [string]$sel.Name -and [string]$r.Area -eq [string]$sel.Area){ $ui.Items.SelectedItem=$r; break } } }
    # 5.27.8: Simple view shows the same rows as cards, each with its own fix button.
    try{ if($ui['SimpleSec']){ $simple=((Get-YumViewMode) -eq 'Simple'); $ui.SimpleSec.Visibility=$(if($simple){'Visible'}else{'Collapsed'}); $ui.DetailSec.Visibility=$(if($simple){'Collapsed'}else{'Visible'}); $ui.SimpleItems.ItemsSource=$null; if($simple){ foreach($sr in @($rows)){ if($null -ne $sr){ $sr | Add-Member -NotePropertyName SecondText -NotePropertyValue $(switch([string]$sr.Action){ 'guardstop'{'It''s mine - allow it'}; 'quarantine'{'Check with VirusTotal'}; default{''} }) -Force } }; $ui.SimpleItems.ItemsSource=$rows } } }catch{}
    # 5.27.7: area cards - what needs a look in each area; the selected one is outlined.
    $count={ param($tag) @($all | Where-Object { (Get-YumSecuritySection $_) -eq $tag -and $_.State -in 'Bad','Warning' }).Count }
    # 5.28.6 (GitHub #38): a low-risk threat-check find (Info) made the banner red while it said "found nothing". Only
    # Bad / Warning finds count as found; low-risk ones are named as such.
    $found=@($State.Threats | Where-Object { $_.State -in 'Bad','Warning' }).Count+@($State.ClamFound).Count+@($State['Guard'] | Where-Object { $_.State -in 'Bad','Warning' }).Count
    # 5.29.3 (D-041): a check without an answer is neither fine nor a low-risk find. The headline and the cards say so.
    $isNo={ param($r) $null -ne $r.PSObject.Properties['NotMade'] -and [bool]$r.NotMade }
    $none=@($all | Where-Object { & $isNo $_ }).Count
    $noIn={ param($tag) @($all | Where-Object { (Get-YumSecuritySection $_) -eq $tag -and (& $isNo $_) }).Count }
    $noThreat=@($State.Threats | Where-Object { & $isNo $_ }).Count
    $low=@($State.Threats | Where-Object { $_.State -eq 'Info' -and -not (& $isNo $_) }).Count
    $areas=[ordered]@{
        Protection=@{Btn='AreaProtection';Val='AreaProtectionValue';Text={ param($n) if(-not @($State.Checks).Count){'checking…'}elseif($n){'{0} to fix or look at' -f $n}elseif(& $noIn 'Protection'){'{0} not checked' -f (& $noIn 'Protection')}else{'All on'} }}
        Threats=@{Btn='AreaThreats';Val='SumThreat';Text={ param($n) if($null -eq $State['ThreatDone']){'checking…'}elseif($found){'{0} found' -f $found}elseif($noThreat){'Only partly checked'}elseif($low){'Nothing urgent  •  {0} low-risk to look at' -f $low}elseif(@($State.Quarantine).Count){'Nothing found  •  {0} in quarantine' -f @($State.Quarantine).Count}else{'Nothing found'} }}
        Privacy=@{Btn='AreaPrivacy';Val='AreaPrivacyValue';Text={ param($n) if(-not @($State.Privacy).Count){'checking…'}elseif($n){'{0} to look at' -f $n}elseif(& $noIn 'Privacy'){'{0} not checked' -f (& $noIn 'Privacy')}else{'Nothing unusual'} }}
        Browsers=@{Btn='AreaBrowsers';Val='AreaBrowsersValue';Text={ param($n) if($null -eq $State['ExtDone']){'checking…'}elseif(-not $State['ExtDone']){'Could not check'}else{ Get-YumBrowsersSay -Rows @($State.Ext) -ToLookAt $n } }}
    }
    foreach($k in $areas.Keys){
        $a=$areas[$k]; $n=& $count $k
        try{
            if($ui[$a.Val]){ $ui[$a.Val].Text=[string](& $a.Text $n); $ui[$a.Val].Foreground=$ui[$a.Val].TryFindResource($(if($k -eq 'Threats' -and $found){'Danger'}elseif($n){'Warning'}else{'TextMuted'})) }
            if($ui[$a.Btn]){ $ui[$a.Btn].Tag=$(if($want -eq $k){'Selected'}else{$k}) }
        }catch{}
    }
    $titles=@{All='Everything YUMRAM checked - problems first';Protection='Protection';Threats='Threats & scans';Privacy='Privacy';Browsers='Browser extensions'}
    try{ if($ui['ListTitle']){ $ui.ListTitle.Text=$titles[$want] }; if($ui['ShowAll']){ $ui.ShowAll.Visibility=$(if($want -ne 'All'){'Visible'}else{'Collapsed'}) } }catch{}
    # The banner: one verdict.
    $bad=@($checks | Where-Object { $_.State -eq 'Bad' }).Count; $warn=@($checks | Where-Object { $_.State -eq 'Warning' }).Count
    $todo=@($all | Where-Object { $_.State -in 'Bad','Warning' }).Count
    $ui.SumState.Text=if(-not @($State.Checks).Count){'Checking your protection…'}elseif($bad -or $found){'Your PC needs attention'}elseif($todo -and $none){'A few things to look at'}elseif($todo){'Protected - a few things to look at'}elseif($none){'Nothing wrong found, but not everything was checked'}else{'Your PC is protected'}
    $ui.SumFix.Text=if(-not @($State.Checks).Count){'Reading your antivirus, firewall and Windows protections.'}elseif($todo){'{0} thing{1} to fix or look at - {2}.' -f $todo,$(if($todo -eq 1){''}else{'s'}),$(if($bad -or $found){'start with the red ones at the top of the list'}else{'none of them is urgent'})}elseif($low){'Antivirus, firewall and Windows protections are on, and the threat check found nothing urgent ({0} low-risk line{1} to look at under Threats).' -f $low,$(if($low -eq 1){''}else{'s'})}else{'Antivirus, firewall and Windows protections are on, and the threat check found nothing.'}
    if(@($State.Checks).Count -and $none){
        $say=('{0} check{1} gave no answer. Press Check again; if it stays like this, restart the PC.' -f $none,$(if($none -eq 1){''}else{'s'}))
        $ui.SumFix.Text=$(if($todo){[string]$ui.SumFix.Text+' '+$say}else{$say})
    }
    try{ $ui.HeroIcon.Foreground=$ui.SumState.TryFindResource($(if(-not @($State.Checks).Count){'Brand'}elseif($bad -or $found){'Danger'}elseif($todo){'Warning'}elseif($none){'TextMuted'}else{'Success'})) }catch{}
    if(-not [bool]$State['Busy'] -and -not [string]$State['Message']){
        $parts=@()
        if(@($State.Checks).Count){ $parts+=('{0} checks' -f @($State.Checks).Count) }else{ $parts+='checking protection…' }
        $parts+=$(if($null -eq $State['ThreatDone']){'threat check running…'}elseif($found){'threat check: {0} to look at' -f $found}elseif($noThreat){'threat check: only partly done'}elseif($low){'threat check: {0} low-risk' -f $low}else{'threat check: nothing suspicious'})
        if(@($State.Quarantine).Count){ $parts+=('{0} in quarantine' -f @($State.Quarantine).Count) }
        $ui.Details.Text=('{0}  •  {1:T}' -f ($parts -join '  •  '),(Get-Date))
    }
}

function Get-YumBrowsersSay {
    # The Browsers card, once the check is done. "Look fine" only when every browser's own list could be read (QA).
    param([object[]]$Rows,[int]$ToLookAt)
    $blind=@($Rows | Where-Object { $null -ne $_ -and [string]$_.Name -like '*: could not check which extensions are installed' }).Count
    if($ToLookAt){ return ('{0} to look at' -f $ToLookAt) }
    if($blind){ return 'Could not check' }
    if(-not @($Rows | Where-Object { $null -ne $_ }).Count){ return 'No extensions found' }
    return 'Extensions look fine'
}

function New-YumScanFindRow {
    # One scan find as a Security row. 5.27.6: heuristic finds of YUMRAM's own engine are "Suspicious" (a warning,
    # with why), not "Virus" - no signature names them, so a false alarm is likelier.
    param($Find,[string]$Engine)
    if([string]::IsNullOrEmpty($Engine)){ $Engine='YUMRAM' }
    $name=[IO.Path]::GetFileName(([string]$Find.Path -split '>')[-1])
    $heur=($Find.PSObject.Properties['Layer'] -and [string]$Find.Layer -eq 'heuristic')
    if($Find.PSObject.Properties['Layer'] -and [string]$Find.Layer -eq 'memory'){
        # 5.27.9: malware code inside a running program. Its file may be clean (something put the code into it), so the
        # answer is ending the program, not quarantining its file.
        $exe=([string]$Find.Path -split '>')[0]; $pn=[IO.Path]::GetFileName($exe)
        return (New-YumSecurityRow -Area 'Virus scan' -Name ('Malware code running inside {0}' -f $pn) -State 'Warning' -Text ('{0} - {1} ({2})' -f $Find.Threat,$Find.Detail,$exe) -Advice 'A running program holds code that matches malware - often put there by something else, so its own file can be clean. End the program, then run a Full scan and restart the PC. If it comes back, its file or what starts it is the cause.' -Action 'endproc' -ActionText 'End the program' -Data $Find -StateText 'In memory')
    }
    if($heur){
        return (New-YumSecurityRow -Area 'Virus scan' -Name ('Suspicious file: {0}' -f $name) -State 'Warning' -Text ('{0} in {1} - {2}' -f $Find.Threat,$Find.Path,$Find.Detail) -Advice 'No virus list names this file, but it behaves like malware often does. If you do not know where it came from, move it to quarantine (you can put it back). If you trust it, check it at virustotal.com.' -Action 'quarantine' -ActionText 'Move to quarantine' -Data $Find -StateText 'Suspicious')
    }
    return (New-YumSecurityRow -Area 'Virus scan' -Name ('{1} found: {0}' -f $name,$Engine) -State 'Bad' -Text ('{0} in {1}' -f $Find.Threat,$Find.Path) -Advice 'Move it to quarantine: it cannot run from there, and you can put it back if it turns out to be a false alarm. If you know the file and trust it, check it at virustotal.com.' -Action 'quarantine' -ActionText 'Move to quarantine' -Data $Find -StateText 'Virus')
}

function Get-YumDefenderUndoRow {
    # 5.28.8 (QA): the Defender rows are gone (YUMRAM is the antivirus), but a Defender boost YUMRAM made in 5.27.5-5.28.7
    # can still be put back exactly as it was - shown only while such a record exists.
    try{
        if(-not (Get-Command Get-YumDefenderUndo -ErrorAction SilentlyContinue)){ return @() }
        $u=Get-YumDefenderUndo; if($null -eq $u -or -not @($u.Entries).Count){ return @() }
        # CEO: never suggest switching Defender off - the boost only ever turned protections ON (PUA, network protection,
        # five ASR rules; no version turned real-time protection off or added exclusions), so keeping them is the advice and
        # the button is only for a protection that blocks a program you need.
        $c=@($u.Entries).Count
        return @(New-YumSecurityRow -Area 'Protection' -Name 'Defender boost (from an earlier YUMRAM)' -State 'Good' -Text ('On: an earlier YUMRAM turned on {0} extra Microsoft Defender protection{1} when you asked. Keep {2} - {3} alongside YUMRAM.' -f $c,$(if($c -eq 1){''}else{'s'}),$(if($c -eq 1){'it'}else{'them'}),$(if($c -eq 1){'it works'}else{'they work'})) -Advice 'Nothing to do. Only if one of them blocks a program you need, Undo the boost switches off just these extra protections, back to how they were before. Defender''s real-time protection and its other settings are not touched.' -Action 'defundo' -ActionText 'Undo the boost' | Add-Member -NotePropertyName Known -NotePropertyValue $true -PassThru)   # QA: Known keeps it in Simple view (Select-YumSimpleRows), so a blocked program's fix is findable
    }catch{ return @() }
}

function Update-YumClamPanel {
    # The virus-scan strip: YUMRAM's own scanner, how new its threat database is, the last scan; which buttons make sense.
    # 5.27.8 (user: "it should just be our antivirus"): ClamAV is no longer used or offered.
    param([hashtable]$State)
    $ui=$State.Ui
    if([string]$State['Mode'] -eq 'Vpn'){ return }
    $busy=[bool]$State['Busy']
    foreach($n in 'ClamQuick','ClamFull','ClamFolder'){ $ui[$n].Visibility='Visible'; $ui[$n].IsEnabled=-not $busy }
    $ui.ClamUpdate.Visibility='Visible'; $ui.ClamUpdate.IsEnabled=-not $busy; $ui.ClamUpdate.Content='Update threat database'
    $ui.ClamStop.Visibility=$(if($busy -and [string]$State['ClamOp'] -eq 'scan'){'Visible'}else{'Collapsed'})
    foreach($n in 'ClamWatch','ClamAuto','ClamUsb','ClamMenu','ClamWeekly','RansomGuardBox'){ if($ui[$n]){ $ui[$n].Visibility='Visible' } }
    if($busy){ return }   # the running operation writes the status line
    $ui.ClamBar.Visibility='Collapsed'
    # No engine load here (it compiles and reads thousands of rules): the counts come from the last scan.
    $ys=Get-YumOwnScanState; $ti=$null; try{ $ti=Get-YumThreatDbInfo }catch{}
    # 5.28.3 (user: "it said our database is old ... took me to security but nowhere to update"): the Update button was
    # a faint ghost button; when the database is missing or over a week old it becomes a main button and says so.
    $dbAge=$null; try{ if($ti -and $ti.Built){ $dbAge=((Get-Date)-[datetime]$ti.Built).TotalDays } }catch{}
    $dbOld=($null -eq $ti -or ($null -ne $dbAge -and $dbAge -gt 7))
    try{ $ui.ClamUpdate.Style=$ui.ClamUpdate.TryFindResource($(if($dbOld){'PrimaryButton'}else{'GhostButton'})) }catch{}
    $ui.ClamUpdate.Content=$(if($null -eq $ti){'Try now'}elseif($dbOld){'Update threat database now'}else{'Update threat database'})
    $counts=if($ys.Rules){': {0:N0} malware rules, {1:N0} known-malware fingerprints' -f $ys.Rules,$ys.Hashes}elseif($ti){': {0:N0} known-malware fingerprints' -f [int]$ti.Hashes}else{''}
    $last=if($ys.LastScan){'  Last scan {0:g}: {1}{2}.' -f $ys.LastScan,$(if($ys.Files){'{0:N0} files, ' -f $ys.Files}else{''}),$(if($ys.Found){'{0} found' -f $ys.Found}else{'nothing found'})}else{''}
    $db=if($ti -and $dbOld){'  •  threat database {0} is {1:N0} days old - press Update threat database now' -f $ti.Version,[math]::Floor($dbAge)}elseif($ti){'  •  threat database {0}' -f $ti.Version}else{''}
    $rg=''; try{ $rg=Get-YumRansomGuardLineText }catch{}
    # 5.28.8 (CEO): no threat list yet = said first, in plain words, with Try now - never "fully protected".
    $miss=Get-YumThreatDbMissingNote -Info $ti
    $ui.ClamStatus.Text=$(if($miss){('YUMRAM virus scanner - not fully protected yet. {0} Press Try now.{1}{2}' -f $miss,$last,$rg)}else{('YUMRAM virus scanner{0}.{1}{2}{3}' -f $counts,$last,$db,$rg)})
    $ui.SumClamRun.Text=if($miss){'Threat list missing'}elseif($ys.Found){'{0} found' -f $ys.Found}elseif($ys.LastScan){'Clean'}else{'Ready - not run'}
}

function Get-YumRansomGuardLineText {
    # What the status line says about the ransomware guard right now.
    param($Status=(Get-YumRansomGuardStatus))
    if(-not $Status.On){ return '  •  ransomware guard off' }
    if($Status.Running){ return (Get-YumRansomGuardHealthText -Status $Status) }
    return (Get-YumRansomGuardOffText)
}

function Update-YumSecurityLive {
    # 5.29.3 (Q-022): the page read its protection lines once, when it was opened, and is kept while YUMRAM runs - so it
    # went on saying "starting", "off" or "runs in your other YUMRAM window" after that had changed. This renews the
    # Antivirus, YUMRAM Guard and Ransomware guard entries and the status line when one of them says something else now.
    # Nothing slow: the other antivirus programs are the ones the last full check found. Returns $true when it changed the page.
    param([hashtable]$State,[switch]$Force)
    if($null -eq $State -or $null -eq $State['Ui'] -or [string]$State['Mode'] -eq 'Vpn'){ return $false }
    $new=@(New-YumRansomGuardRow)
    if($null -ne $script:Yum['AvProducts']){ $new+=@(New-YumAntivirusRow -Products @($script:Yum['AvProducts'])) }
    $says=@($new | ForEach-Object { '{0}: {1} {2} {3}' -f $_.Name,$_.State,$_.Text,$_.Action })+@((Get-YumRansomGuardLineText),(Get-YumRealtimeState),[string](Test-YumGameQuiet))
    $says=$says -join '|'
    if(-not $Force -and $says -eq [string]$State['LiveSays']){ return $false }
    $State['LiveSays']=$says
    $State.Checks=@(foreach($c in @($State.Checks)){ if($null -eq $c){ continue }; $n=@($new | Where-Object { $_.Name -eq $c.Name -and $_.Area -eq $c.Area }); if($n.Count){ $n[0] }else{ $c } })
    $State.Guard=@(ConvertTo-YumGuardRows)
    Update-YumClamPanel -State $State
    Update-YumSecurityList -State $State
    return $true
}

function Invoke-YumSecurityLiveTick {
    # Window timer, and the window watch when that timer has stopped for good: every 2 seconds while the page is on screen.
    $st=$script:YumSecurityState
    if($null -eq $st -or -not (Test-YumPageShowing $st['Window'])){ return }
    if($null -ne $st['LiveAt'] -and ([datetime]::UtcNow-[datetime]$st['LiveAt']).TotalSeconds -lt 2){ return }
    $st['LiveAt']=[datetime]::UtcNow
    [void](Update-YumSecurityLive -State $st)
}

function Test-YumVpnHomeKnown {
    # 5.29.3 (Q-046): was this same network checked without a VPN since YUMRAM started? Kept in memory only.
    # -Remember: it just was.
    param([switch]$Remember)
    $sig=''; try{ $sig=[string](Get-YumRealNetworkSig) }catch{}
    if($Remember){ $script:Yum['VpnHomeSeenSig']=$sig }
    return ($sig -ne '' -and [string]$script:Yum['VpnHomeSeenSig'] -eq $sig)
}

function Start-YumVpnNetworkLoad {
    # The VPN page's lines about this network and other VPN apps. -Quiet: a re-check by itself, the page isn't shown as busy.
    param([hashtable]$State,[switch]$Quiet)
    $State['NetSeen']=Get-YumNetworkSeen
    # 5.29.3 (Q-046): what websites saw before the VPN went on or off says nothing about now.
    if($State['ConnSeen'] -and [string]$State['NetSeen'] -and [string]$State['ConnSeen'] -ne [string]$State['NetSeen']){ $State['Conn']=$null; $State['ConnSeen']='' }
    Start-YumSecurityJob -State $State -Quiet:$Quiet -Argument ([pscustomobject]@{Conn=$State['Conn'];Known=[bool](Test-YumVpnHomeKnown)}) -Work { param($a) $c=$a.Conn; $pl=Get-YumNetworkPlace; $tun=@(Get-YumVpnTunnels); $vst=Get-YumVpnState; [pscustomobject]@{Net=@(New-YumVpnRows -Place $pl -Tunnels $tun -Conn $c -HomeOrgs @($vst.HomeOrgs) -HomeDns @($vst.HomeDns) -Reach (Get-YumVpnWebReach) -HomeKnown $a.Known);App=@(Get-YumVpnStatus -Conn $c)} } -Done {
        param($st,$res) $r=$res | Select-Object -Last 1; if($r){ $st.Net=@($r.Net | Where-Object { $null -ne $_ }); $st.VpnApp=@($r.App | Where-Object { $null -ne $_ }) }; Update-YumSecurityList -State $st
    }
}

function Invoke-YumVpnLiveTick {
    # Every 5 seconds while the VPN page is on screen. 5.29.3 (Q-043, Q-045): the page kept "Protected by your VPN app" after that
    # app was switched off, and its re-check of YUMRAM's own tunnel never ran: it asked a window that is never shown itself.
    param([hashtable]$State,[string]$Seen,[datetime]$Now=[datetime]::UtcNow)
    if(-not (Test-YumPageShowing -Window $State.Window) -or $State['WgLiveBusy'] -or $State['WgConnectingNow'] -or [int]$State['Jobs'] -gt 0){ return }
    if(-not $PSBoundParameters.ContainsKey('Seen')){ $Seen=Get-YumNetworkSeen }
    $changed=($Seen -and $null -ne $State['NetSeen'] -and [string]$State['NetSeen'] -ne $Seen)
    if($changed){
        # What was true for the old connection is not shown any more: the other VPN app's "connected", and what websites saw.
        $State['Conn']=$null; $State['ConnSeen']=''; $State.VpnApp=@($State['VpnApp'] | Where-Object { $null -ne $_ -and -not (Test-YumVpnRowConnected -Row $_) })
        Update-YumSecurityList -State $State
        Start-YumVpnNetworkLoad -State $State -Quiet
    }
    $on=@($State['Wg'] | Where-Object { $null -ne $_ -and [string]$_.Action -eq 'wgdisconnect' })
    if(-not $changed -and -not $on.Count){ return }
    $wait=$(if($on.Count -and [string]$on[0].State -eq 'Good'){30}else{5})   # connecting or not answering: looked at more often
    if(-not $changed -and $null -ne $State['WgLiveAt'] -and ($Now-[datetime]$State['WgLiveAt']).TotalSeconds -lt $wait-1){ return }
    $State['WgLiveAt']=$Now; $State['WgLiveBusy']=$true
    Start-YumSecurityJob -State $State -Quiet -Work { param($a) @(New-YumWireGuardRows) } -Done { param($st,$res) $st['WgLiveBusy']=$false; $rows=@($res | Where-Object { $null -ne $_ }); if($rows.Count){ $st.Wg=$rows; Update-YumSecurityList -State $st } }
}

function Start-YumSecurityLoad {
    param([hashtable]$State)
    $ui=$State.Ui
    $State.Message=''
    if([string]$State['Mode'] -eq 'Vpn'){
        # 5.27.7: the VPN page reads only its own things - your tunnels, other VPN apps, this network and DNS.
        $ui.Details.Text='Reading your VPN tunnels and this network…'
        Update-YumSecurityList -State $State
        Start-YumSecurityJob -State $State -Work { param($a) @(New-YumWireGuardRows) } -Done { param($st,$res) $st.Wg=@($res | Where-Object { $null -ne $_ }); Update-YumSecurityList -State $st }
        Start-YumVpnNetworkLoad -State $State
        Start-YumSecurityJob -State $State -Work { param($a) @(New-YumHostsBlockRow) } -Done { param($st,$res) $st.AdBlock=@($res | Where-Object { $null -ne $_ }); Update-YumSecurityList -State $st }   # 5.28.4
        Start-YumSecurityJob -State $State -Work { param($a) @(New-YumDnsRow) } -Done { param($st,$res) if(-not @($st['Dns']).Count -or [string]@($st['Dns'])[0].Action -ne 'dnsset'){ $st.Dns=@($res | Where-Object { $null -ne $_ }) }; Update-YumSecurityList -State $st }
        return
    }
    $State.Checks=@(); $State.Threats=@(); $State.ThreatDone=$null
    try{ $State.Quarantine=@(ConvertTo-YumQuarantineRows) }catch{ $State.Quarantine=@() }
    try{ $State.Guard=@(ConvertTo-YumGuardRows) }catch{ $State.Guard=@() }
    # 5.27.8: the ClamAV copy an earlier YUMRAM installed is no longer used - one click frees its space.
    $State.ClamLeft=@(); try{ $oc=Get-YumOldClamAvInfo; if($oc){ $State.ClamLeft=@(New-YumSecurityRow -Area 'Virus scan' -Name 'ClamAV is no longer needed' -State 'Info' -Text ('YUMRAM''s own scanner does all scanning now. The ClamAV copy installed earlier takes {0:N0} MB.' -f ($oc.Bytes/1MB)) -Advice 'Remove it to free the space. Files you quarantined stay in quarantine.' -Action 'clamremove' -ActionText 'Remove ClamAV' -StateText 'Not used') } }catch{}
    $ui.Details.Text='Checking your protection and looking where malware hides…'
    Update-YumSecurityList -State $State
    Update-YumClamPanel -State $State
    Start-YumSecurityJob -State $State -Work { param($a) $x=@(Get-YumSecurityChecks); $x; 'done' } -Done {
        param($st,$res)
        if(@($res | Where-Object { $_ -is [string] }).Count -eq 0){ $res=@($res)+@(New-YumSecurityRow 'Protection' 'Protection: the check broke off' 'Info' 'YUMRAM could not finish checking the protections of this PC.' 'Press Check again.' -NotMade) }   # 5.29.3 (D-041)
        $st.Checks=@($res | Where-Object { $null -ne $_ -and $_ -isnot [string] }); [void](Update-YumSecurityLive -State $st -Force)   # 5.29.3: the protection lines as they are now, not as they were when the check began
    }
    # 5.25.0: camera / microphone / location history, and programs that accept connections from the network.
    Start-YumSecurityJob -State $State -Work { param($a) [pscustomobject]@{Privacy=@(Get-YumPrivacyRows);Exposure=@(Get-YumNetworkExposureRows)} } -Done {
        param($st,$res) $r=$res | Select-Object -Last 1; if($r){ $st.Privacy=@($r.Privacy | Where-Object { $null -ne $_ }); $st.Exposure=@($r.Exposure | Where-Object { $null -ne $_ }) }; Update-YumSecurityList -State $st
    }
    # 5.22.1: browser extensions - which ones did not come from the official store.
    Start-YumSecurityJob -State $State -Work { param($a) $x=@(Get-YumBrowserExtensions); $x; 'done' } -Done { param($st,$res) $st['ExtDone']=(@($res | Where-Object { $_ -is [string] }).Count -gt 0); $found=@($res | Where-Object { $null -ne $_ -and $_ -isnot [string] }); $st.Ext=@(@(ConvertTo-YumExtensionRows -Extensions $found)+@($(if(@($found | Where-Object { $_.Browser -ne 'Firefox' }).Count){ Get-YumExtListNoteRow }))); Update-YumSecurityList -State $st }
    Start-YumSecurityJob -State $State -Work { param($a) $x=@(Get-YumThreatFindings); $x; 'done' } -Done {
        param($st,$res)
        # 5.29.3 (D-041): without 'done' the check broke off, and nothing found is no answer.
        if(@($res | Where-Object { $_ -is [string] }).Count -eq 0){ $res=@($res)+@([pscustomobject]@{Severity='Unread';Where='Not checked';What='the check broke off';Why='';Path=''}) }
        $st.Threats=@($res | Where-Object { $null -ne $_ -and $_ -isnot [string] } | ForEach-Object { ConvertTo-YumThreatRow $_ })
        if(-not $st.Threats.Count){ $st.Threats=@(New-YumSecurityRow 'Threat check' 'Threat check: nothing suspicious' 'Good' 'Startup entries, scheduled tasks, services, hidden WMI triggers, the hosts file, proxy settings and forced browser extensions look normal.' 'This is not a virus scan of your files - the button runs YUMRAM''s quick virus scan.' 'ownquick' 'Run a quick virus scan') }
        $st.ThreatDone=$true; Update-YumSecurityList -State $st
    }
}

function ConvertTo-YumThreatRow {
    param($F)
    if([string]$F.Severity -eq 'Unread'){ return (New-YumSecurityRow 'Threat check' 'Threat check: not everything was checked' 'Info' ('Not checked: {0}. Something bad there would not be shown.' -f $F.What) $(if($F.What -match 'WMI' -and -not (Test-YumIsElevated)){'Start YUMRAM as administrator, then press Check again.'}else{'Press Check again. If it stays like this, restart the PC.'}) -NotMade) }
    $st=switch([string]$F.Severity){'High'{'Bad'};'Medium'{'Warning'};default{'Info'}}
    New-YumSecurityRow 'Threat check' ('{0}: {1}' -f $F.Where,$F.What) $st ('Looks suspicious: {0}.' -f $F.Why) $(if($F.Where -like 'Starts with Windows*' -or $F.Where -eq 'Startup folder'){'Turn it off in Startup apps (reversible), then scan the file with YUMRAM (Scan a folder). If you know the program, it is fine.'}elseif($F.Where -eq 'hosts file'){'Open the hosts file and remove the line if you did not add it (needs administrator).'}else{'If you do not recognise it, run a YUMRAM virus scan before removing anything.'}) $(if($F.Path){'openloc'}else{'ownquick'}) $(if($F.Path){'Show the file'}else{'Run a quick virus scan'}) $F
}

function Update-YumSecurityExplanation {
    param([hashtable]$State)
    $ui=$State.Ui; $r=$ui.Items.SelectedItem
    if($null -eq $r){
        # 5.29.3: its line is gone (a block that was just removed): the panel kept the old text and button.
        $ui.ExplainTitle.Text='Click a line'; $ui.ExplainText.Text='Pick a line to read what it means and what to do about it.'; $ui.ExplainAdvice.Text=''
        $ui.ExplainAdviceLabel.Visibility='Collapsed'; foreach($b in $ui.Act,$ui.Act2){ $b.Visibility='Collapsed'; $b.Content='' }
        return
    }
    $ui.ExplainTitle.Text=[string]$r.Name
    $ui.ExplainText.Text=[string]$r.Text
    $ui.ExplainAdviceLabel.Visibility=$(if([string]$r.Advice){'Visible'}else{'Collapsed'})
    $ui.ExplainAdvice.Text=[string]$r.Advice
    $ui.Act.Visibility=$(if([string]$r.Action){'Visible'}else{'Collapsed'})
    $ui.Act.Content=[string]$r.ActionText
    $ui.Act.Tag=$State
    # Second button: delete for good (quarantine and ClamAV finds).
    $second=switch([string]$r.Action){ { $_ -in 'restore','quarsave' }{'Delete for good'}; { $_ -in 'wgconnect','wgdisconnect' }{'Remove this tunnel'}; 'warpon'{'Read Cloudflare''s terms ›'}; 'guardstop'{'It''s mine - allow it'}; 'defboost'{ if(Get-YumDefenderUndo){'Undo Defender boost'}else{''} };'quarantine'{'Check with VirusTotal'}; 'adblockupdate'{'Turn off'}; { $_ -in 'dnstest','dnsset' }{ if($r.Data -and $null -ne $r.Data.PSObject.Properties['Undo'] -and $r.Data.Undo){'Undo the DNS change ({0})' -f [string]$r.Data.Undo.Alias}else{''} }; 'openloc'{ if($r.Data -and $null -ne $r.Data.PSObject.Properties['Path'] -and [string]$r.Data.Path){'Check on VirusTotal ›'}else{''} }; default{''} }
    $ui.Act2.Visibility=$(if($second){'Visible'}else{'Collapsed'}); $ui.Act2.Content=$second; $ui.Act2.Tag=$State
}

function Show-YumVirusTotalKeyDialog {
    # 5.28.5: add (or remove) the user's own VirusTotal key. Returns 'saved', 'removed', 'web' or '' (closed).
    # The buttons find the window through their Tag (no closures: a closure cannot see YUMRAM's functions).
    # -FromSettings: no "Just open the website" (there is no file to look up), and Save just saves.
    param([switch]$FromSettings)
    try{
        [xml]$xaml=Read-YumXamlText -Path (Join-Path $script:Yum.Root 'UI\Xaml\VirusTotalKey.xaml')
        $w=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
        $ctx=@{Pick='';Window=$w;Box=$w.FindName('Key');Problem=$w.FindName('Problem')}
        if(Test-YumVirusTotalReady){ $w.FindName('Remove').Visibility='Visible' }
        if($FromSettings){ $w.FindName('Web').Visibility='Collapsed'; $w.FindName('Save').Content='Save' }
        foreach($n in 'GetKey','Web','Remove','Save'){ $w.FindName($n).Tag=$ctx }
        $w.FindName('GetKey').Add_Click({ try{ Start-Process $script:YumVtKeyPage }catch{} })
        $w.FindName('Web').Add_Click({ param($s,$e) $s.Tag.Pick='web'; $s.Tag.Window.Close() })
        $w.FindName('Remove').Add_Click({ param($s,$e) [void](Set-YumVirusTotalKey -Key ''); $s.Tag.Pick='removed'; $s.Tag.Window.Close() })
        $w.FindName('Save').Add_Click({ param($s,$e)
            $c=$s.Tag; $r=Set-YumVirusTotalKey -Key ([string]$c.Box.Password)
            if($r.Ok){ $c.Pick='saved'; $c.Window.Close() }else{ $c.Problem.Text=[string]$r.Text; $c.Problem.Visibility='Visible'; [void]$c.Box.Focus() }
        })
        try{ $w.Owner=$script:Yum.Window }catch{}
        $w.Add_ContentRendered({ param($s,$e) try{ [void]$s.FindName('Key').Focus() }catch{} })
        [void]$w.ShowDialog()
        return [string]$ctx.Pick
    }catch{
        try{ Write-YumLogException -Context 'VirusTotal key window failed' -Exception $_.Exception }catch{}
        return 'web'
    }
}

function Get-YumTryAgainText {
    # 5.28.6 (GitHub #38): the end of a "could not" message - the plain reason (ConvertTo-YumPlainError) and what to do,
    # said once ("...try again. - check the internet connection and try again." read twice).
    param([string]$Reason)
    $r=([string]$Reason).Trim(); if(-not $r){ $r='No answer came back.' }
    if($r -notmatch '[.!?]$'){ $r+='.' }
    if($r -notmatch '(?i)try again'){ $r+=' Check the internet connection and try again.' }
    return $r
}

function Get-YumFindFileName {
    # 5.28.6 (GitHub #38): the name of a find, also inside a zip ("a.zip>in\b.exe") or a hidden stream ("x.exe:s").
    # [IO.Path]::GetFileName throws on the ">" in .NET Framework.
    param([string]$Path)
    $n=([string]$Path -split '>')[-1]
    return $n.Substring($n.LastIndexOf([char]92)+1)
}

function Start-YumFileWork {
    # 5.28.6 (GitHub #38): hashing (VirusTotal) and moving to quarantine read the whole file, and ran on the window's
    # thread - a big find froze YUMRAM. They run in the background now (Start-YumSecurityJob, with the scan engine for
    # the quarantine), one at a time, and the button that was pressed says it is working until they are done.
    param([hashtable]$State,$Button,[string]$Busy,$Argument,[scriptblock]$Work,[scriptblock]$Done)
    if($State['FileBusy']){ $State.Ui.Details.Text='YUMRAM is still working on the last file - one moment.'; return }
    $State['FileBusy']=$true; $State['FileDone']=$Done
    $old=$null; if($null -ne $Button){ try{ $old=$Button.Content; $Button.Content=$Busy; $Button.IsEnabled=$false }catch{} }
    $State['FileButton']=@{Button=$Button;Content=$old}
    $State.Ui.Details.Text=$Busy
    try{ Start-YumSecurityJob -State $State -More 'Core\TypeCache.ps1','Core\YumScan.ps1' -Argument $Argument -Work $Work -Done { param($st,$res)
        $st['FileBusy']=$false
        $b=$st['FileButton']; $st['FileButton']=$null
        if($b -and $null -ne $b.Button){ try{ $b.Button.Content=$b.Content; $b.Button.IsEnabled=$true }catch{} }
        try{ Update-YumSecurityExplanation -State $st }catch{}   # the panel's buttons show the line selected now
        $d=$st['FileDone']; $st['FileDone']=$null
        if($d){ & $d $st $res }
    } }catch{ $State['FileBusy']=$false; if($null -ne $Button){ try{ $Button.Content=$old; $Button.IsEnabled=$true }catch{} }; throw }
}

function Start-YumVirusTotalCheck {
    # 5.28.5: asks VirusTotal about one flagged file (in the background) and shows the answer in plain words. When every
    # engine says clean, the find is no longer counted.
    param([hashtable]$State,$Row,[string]$Path,[string]$Sha256)
    $State.Ui.Details.Text=('Asking VirusTotal about {0}… (only its fingerprint is sent)' -f (Get-YumFindFileName $Path))
    Start-YumSecurityJob -State $State -Argument ([pscustomobject]@{Sha256=$Sha256;Path=$Path}) -Work {
        param($a) $r=Invoke-YumVirusTotalLookup -Sha256 $a.Sha256
        if(-not $r.Ok){ return [pscustomobject]@{Path=$a.Path;Ok=$false;Clean=$false;Text=[string]$r.Text} }
        $v=Get-YumVirusTotalVerdict -Report $r.Report
        return [pscustomobject]@{Path=$a.Path;Ok=$true;Clean=[bool]$v.Clean;Text=[string]$v.Text}
    } -Done {
        param($st,$res)
        $o=@($res | Where-Object { $_ -and $_.PSObject.Properties['Clean'] } | Select-Object -Last 1)
        if(-not $o.Count){ $st.Ui.Details.Text='VirusTotal could not be asked - try again in a minute.'; return }
        $o=$o[0]
        $st.Ui.Details.Text=('{0}: {1}' -f (Get-YumFindFileName ([string]$o.Path)),[string]$o.Text)
        try{ $st.Ui.ExplainAdvice.Text=[string]$o.Text }catch{}
        if($o.Clean){ Remove-YumVirusTotalCleanFinds -State $st -Paths @([string]$o.Path) }
    }
}

function Update-YumClamFoundFromLog {
    # 5.28.6 (GitHub #36): the page lists the last scan's finds after a restart (they were only counted: "3 found" and
    # nothing to click). A scan running now fills the list itself.
    param([hashtable]$State)
    if([bool]$State['Busy']){ return }
    $State.ClamFound=@(@(Get-YumLastScanFinds) | ForEach-Object { New-YumScanFindRow -Find $_ -Engine 'YUMRAM' })
    try{ Update-YumSecurityList -State $State }catch{}
}

function Remove-YumVirusTotalCleanFinds {
    # Drops scan finds VirusTotal called clean from the list (they stay in the scan report, with why).
    param([hashtable]$State,[string[]]$Paths)
    $set=@{}; foreach($p in @($Paths)){ if($p){ $set[$p.ToLowerInvariant()]=$true } }
    $before=@($State.ClamFound).Count
    $State.ClamFound=@(@($State.ClamFound) | Where-Object { -not ($_.Data -and $_.Data.PSObject.Properties['Path'] -and $set.ContainsKey(([string]$_.Data.Path).ToLowerInvariant())) })
    Remove-YumLastScanFind -Path @($Paths) -Why 'every scanner at VirusTotal calls it clean'
    if(@($State.ClamFound).Count -ne $before){ Update-YumSecurityList -State $State; try{ Update-YumClamPanel -State $State }catch{} }
}

function Start-YumVirusTotalAfterScan {
    # 5.28.5: with the user's own key, YUMRAM asks VirusTotal about up to 8 finds after a scan (4 a minute - about two
    # minutes, in the background) and stops counting the ones every engine calls clean.
    param([hashtable]$State,[object[]]$Found)
    if(-not @($Found).Count -or -not (Test-YumVirusTotalReady)){ return }
    Start-YumSecurityJob -State $State -Quiet -Argument ([pscustomobject]@{Found=@($Found | Select-Object Path,Threat,Layer)}) -Work {
        param($a) Invoke-YumVirusTotalForFinds -Found @($a.Found)
    } -Done {
        param($st,$res)
        $all=@($res | Where-Object { $_ -and $_.PSObject.Properties['Clean'] })
        $clean=@($all | Where-Object { $_.Clean })
        if($clean.Count){ Remove-YumVirusTotalCleanFinds -State $st -Paths @($clean | ForEach-Object { [string]$_.Path }) }
        $bad=@($all | Where-Object { $_.Bad }).Count; $fail=@($all | Where-Object { -not $_.Ok } | Select-Object -First 1)
        $msg=if($fail){ [string]$fail.Text }else{ 'VirusTotal checked {0} find(s): {1} false alarm(s) taken off the list{2}.' -f $all.Count,$clean.Count,$(if($bad){', {0} confirmed by other antivirus programs - quarantine them' -f $bad}else{''}) }
        if($all.Count){ $st.Ui.Details.Text=$msg }
    }
}

function Invoke-YumSecurityAction {
    param([hashtable]$State,[switch]$Second,[string]$Action)
    $ui=$State.Ui; $r=$ui.Items.SelectedItem
    $btn=$State['ClickButton']; $State['ClickButton']=$null   # 5.28.6 (#38): the button pressed (it shows "working…")
    if($null -eq $r -and -not $Action){return}
    $a=$(if($Action){$Action}else{[string]$r.Action})
    if($Second){ $a=switch($a){ { $_ -in 'restore','quarsave' }{'delete'}; { $_ -in 'wgconnect','wgdisconnect' }{'wgremove'}; 'warpon'{'open:'+$script:YumWarpTermsUrl}; 'guardstop'{'guardallow'}; 'defboost'{'defundo'};'quarantine'{'virustotal'}; 'adblockupdate'{'adblockoff'}; 'openloc'{'virustotal'}; { $_ -in 'dnstest','dnsset' }{'dnsundo'}; default{''} } }
    try{
        if($a -like 'open:*'){ Start-Process $a.Substring(5); return }
        switch($a){
            'vpnpower' {
                # 5.28.9 (TODO 170): the open Wi-Fi row's button - what the big VPN button does, but never a disconnect
                # (a VPN that came on since the row was made is left on).
                if(@(Get-YumVpnPlaces -WgRows @($State['Wg']) | Where-Object { $_.On }).Count){ $ui.Details.Text='Your VPN is already on.'; return }
                Invoke-YumVpnBigPower -State $State
            }
            'guardon' {
                # 5.28.7: the Antivirus row's button - YUMRAM's own real-time protection (new files + starting programs).
                $script:Yum.Config['GuardEnabled']=$true; $script:Yum.Config['GuardFiles']=$true; [void](Save-YumConfig)
                $script:Yum.GuardKnown=@{}; $script:Yum['GuardOnAt']=Get-Date
                $msg='YUMRAM protection is on - new files are checked as they arrive and programs as they start'
                $ui.Details.Text=$msg; try{ Show-YumToast -Text $msg }catch{}; try{ Write-YumLog $msg }catch{}
                $State.Guard=@(ConvertTo-YumGuardRows); Start-YumSecurityLoad -State $State
            }
            'ransomon' {
                # 5.28.9 (TODO 170): the Ransomware guard row's button - the same switch as the tick box under Scanner settings.
                Enable-YumRansomGuard
                try{ $ui.RansomGuardBox.IsChecked=$true }catch{}
                $msg=Get-YumRansomGuardSwitchText   # 5.29.3 (Q-021): says "on" only when it really started
                $ui.Details.Text=$msg; try{ Show-YumToast -Text $msg }catch{}; try{ Write-YumLog $msg }catch{}
                Start-YumSecurityLoad -State $State
            }
            'restartapp' {
                # 5.29.3 (Q-021): a part of YUMRAM has stopped. The X only hides YUMRAM, so the page restarts it with one press.
                $ui.Details.Text='Restarting YUMRAM…'
                if(-not (Restart-YumApp -Why 'a part of YUMRAM had stopped')){ $ui.Details.Text='YUMRAM could not restart by itself. Right-click its icon near the clock, choose Exit YUMRAM, then start it again.' }
            }
            'openext' {
                # 5.28.9 (TODO 170): a known-malicious extension - its browser's extensions page, at that extension.
                $d=$r.Data; $c=Get-YumExtensionPageCommand -Browser ([string]$d.Browser) -ProfileDir ([string]$d.Profile) -Id ([string]$d.Id)
                if($null -eq $c){ return }
                if($c.Exe){
                    Start-Process -FilePath $c.Exe -ArgumentList $c.Arguments
                    $ui.Details.Text=('{0} is opening its extensions page. Find {1} and click Remove.' -f $c.Browser,[string]$d.Name)
                } else {
                    try{ Set-Clipboard -Value $c.Url }catch{}
                    $ui.Details.Text=('YUMRAM could not find {0} on this PC. Open {0}, paste {1} into the address bar (it is copied) and press Enter, then click Remove on {2}.' -f $c.Browser,$c.Url,[string]$d.Name)
                }
            }
            'openvpn' { Open-YumPage -Key 'Vpn' }   # 5.28.7: YUMRAM's own VPN, not another app
            'ownquick' { Start-YumClamScanRun -State $State -Kind Quick }   # 5.28.7: YUMRAM's own scan, not another scanner
            'clamremove' {
                # 5.27.8: the ClamAV copy YUMRAM installed earlier - engine and virus list only; the quarantine stays.
                $r2=Remove-YumOldClamAv
                $ui.Details.Text=[string]$r2.Message
                if($r2.Success){ $State.ClamLeft=@(); Update-YumSecurityList -State $State }
            }
            # 5.28.8 (QA): Defender's quick scan, PUA and boost actions are gone with its rows; only Undo of an earlier boost stays.
            'defundo' {
                $u=Get-YumDefenderUndo; if($null -eq $u -or -not @($u.Entries).Count){ $ui.Details.Text='Nothing to undo.'; return }
                $ans=[System.Windows.MessageBox]::Show($script:Yum.Window,("Undo the Defender boost? Only do this if one of these blocks a program you need - keeping them is safer.`n`n{0}`n`nOnly these extra protections go back to how they were before; Defender's real-time protection is not touched. Windows asks for administrator permission." -f ((@($u.Entries) | ForEach-Object { '• '+[string]$_.Name }) -join "`n")),'YUMRAM - Defender boost',[System.Windows.MessageBoxButton]::OKCancel,[System.Windows.MessageBoxImage]::Question,[System.Windows.MessageBoxResult]::Cancel)
                if($ans -ne [System.Windows.MessageBoxResult]::OK){ return }
                Start-YumDefenderJob -State $State -Entries @($u.Entries) -IsUndo
            }
            'guardtoggle' {
                $on=-not ($script:Yum.Config['GuardEnabled'] -ne $false)
                $script:Yum.Config['GuardEnabled']=$on; [void](Save-YumConfig)
                if($on){ $script:Yum.GuardKnown=@{}; $script:Yum['GuardOnAt']=Get-Date }   # start fresh: what is already running is not re-checked
                $msg=$(if($on){'YUMRAM Guard is on - programs are checked within a few seconds of starting (while you play a game: afterwards, or after an hour of play)'}else{'YUMRAM Guard is off'})
                $ui.Details.Text=$msg; try{ Show-YumToast -Text $msg }catch{}; try{ Write-YumLog $msg }catch{}
                [void](Update-YumSecurityLive -State $State -Force); Update-YumSecurityExplanation -State $State
            }
            'guardstop' {
                $g=$r.Data; $f=[string]$g.Path
                $ans=[System.Windows.MessageBox]::Show($script:Yum.Window,("{2} to quarantine?`n`n{0}`n`nGuard flagged it because {1}. You can put it back from quarantine later." -f $f,$g.Why,$(if([int]$g.ProcessId -le 0){'Move this file'}else{'Stop this program and move it'})),'YUMRAM Guard',[System.Windows.MessageBoxButton]::OKCancel,[System.Windows.MessageBoxImage]::Warning)
                if($ans -ne [System.Windows.MessageBoxResult]::OK){ return }
                # Stop only the process that still runs this exact file (a reused process id is left alone).
                foreach($p in @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Id -eq [int]$g.ProcessId -or $_.ProcessName -eq [IO.Path]::GetFileNameWithoutExtension($f) })){
                    try{ if([string][YumRamProcActivity]::ImagePath($p.Id) -eq $f){ $p.Kill(); [void]$p.WaitForExit(3000) } }catch{}
                }
                $gs=''; if($g.PSObject.Properties['Sha256']){ $gs=[string]$g.Sha256 }   # 5.28.4 (#15): only the exact file Guard flagged
                # 5.28.6 (GitHub #38): the file is checked and moved in the background (Start-YumFileWork).
                Start-YumFileWork -State $State -Button $btn -Busy 'Moving to quarantine…' -Argument ([pscustomobject]@{Path=$f;Threat=('YUMRAM Guard: '+$g.Why);Sha256=$gs;Alert=$g}) -Work {
                    param($x) $q=Move-YumToQuarantine -Path $x.Path -Threat $x.Threat -Sha256 $x.Sha256
                    [pscustomobject]@{Path=$x.Path;Alert=$x.Alert;Success=[bool]$q.Success;Message=[string]$q.Message}
                } -Done { param($st,$res)
                    $o=@($res | Where-Object { $_ -and $_.PSObject.Properties['Success'] } | Select-Object -Last 1)
                    if(-not $o.Count){ $st.Ui.Details.Text='Not moved: YUMRAM could not finish. Try again.'; return }
                    $o=$o[0]; $st.Ui.Details.Text=[string]$o.Message; $st.Message=[string]$o.Message
                    if($o.Success -or -not [IO.File]::Exists([string]$o.Path)){ Remove-YumGuardAlertRow $o.Alert; try{ Show-YumToast -Text 'Stopped and moved to quarantine' }catch{} }
                    $st.Guard=@(ConvertTo-YumGuardRows); $st.Quarantine=@(ConvertTo-YumQuarantineRows); Update-YumSecurityList -State $st
                }
            }
            'guardallow' {
                $g=$r.Data
                Add-YumGuardAllowed -Sha256 ([string]$g.Sha256); Remove-YumGuardAlertRow $g
                $ui.Details.Text=('Guard will not ask about {0} again (unless the file changes).' -f $g.Name)
                $State.Guard=@(ConvertTo-YumGuardRows); Update-YumSecurityList -State $State
            }
            'guarddismiss' {
                foreach($id in @($r.Data.Ids)){ Remove-YumGuardAlert -Id ([string]$id) }
                $ui.Details.Text='Older Guard alerts dismissed (no file was touched).'
                $State.Guard=@(ConvertTo-YumGuardRows); Update-YumSecurityList -State $State
            }
            'wgadd' { Select-YumVpnConfigFile -State $State }
            'warpon' {
                # 5.27.6: the free built-in VPN. The user accepts Cloudflare's terms here (YUMRAM never does it for them).
                $ans=[System.Windows.MessageBox]::Show($script:Yum.Window,("Turn on YUMRAM's free VPN?`n`nIt runs on Cloudflare WARP (free, no account). YUMRAM makes the keys on this PC and registers it with Cloudflare once - no name, email or hardware ID is sent.`n`nBy pressing Yes you accept Cloudflare's terms and privacy policy:`n{0}`n{1}`n`nThen Windows asks for administrator permission once.{2}" -f $script:YumWarpTermsUrl,$script:YumWarpPrivacyUrl,$(if(Test-YumVpnGameRunning){"`n`nA game is running - connecting changes this PC's internet address and online games will disconnect."}else{''})),'YUMRAM - free VPN',[System.Windows.MessageBoxButton]::YesNo,[System.Windows.MessageBoxImage]::Question)
                if($ans -ne [System.Windows.MessageBoxResult]::Yes){ return }
                $ui.Details.Text='Setting up your free VPN…'
                Start-YumSecurityJob -State $State -Work { param($a) try{ [pscustomobject]@{Conf=(New-YumWarpConfig);Error=''} }catch{ [pscustomobject]@{Conf=$null;Error=(ConvertTo-YumPlainError $_)} } } -Done { param($st,$res)
                    $r2=$res | Select-Object -Last 1
                    if(-not $r2 -or -not $r2.Conf){ $m='The free VPN could not be set up. '+(Get-YumTryAgainText $(if($r2){[string]$r2.Error}else{''})); $st.Ui.Details.Text=$m; try{ Write-YumLog ('Free VPN: '+$m) }catch{}; return }
                    Add-YumVpnConfigFile -State $st -Path ([string]$r2.Conf.FileName) -Text ([string]$r2.Conf.Text) -NoAsk
                }
            }
            'warprepair' {
                # 5.27.8: the daily check found the free VPN's device gone at Cloudflare. Register again (the terms were
                # accepted when it was turned on) and replace the tunnel's config - one Windows prompt.
                $script:Yum['WarpHealth']=$null
                $ui.Details.Text='Repairing your free VPN…'
                Start-YumSecurityJob -State $State -Work { param($a) try{ [pscustomobject]@{Conf=(New-YumWarpConfig);Error=''} }catch{ [pscustomobject]@{Conf=$null;Error=(ConvertTo-YumPlainError $_)} } } -Done { param($st,$res)
                    $r2=$res | Select-Object -Last 1
                    if(-not $r2 -or -not $r2.Conf){ $m='The free VPN could not be repaired. '+(Get-YumTryAgainText $(if($r2){[string]$r2.Error}else{''})); $st.Ui.Details.Text=$m; try{ Write-YumLog $m }catch{}; return }
                    Add-YumVpnConfigFile -State $st -Path ([string]$r2.Conf.FileName) -Text ([string]$r2.Conf.Text) -NoAsk
                }
            }
            { $_ -in 'warpdns','warpfix' } {
                # 5.28.4: a free VPN set up before 5.27.9 gets Cloudflare's malware-blocking DNS. A new device is registered
                # and installed first; only then does Cloudflare forget the old one (declined prompt = VPN unchanged).
                # 5.28.7 'warpfix': the same swap repairs a free VPN that got no answer (user: "vpn not working" - a
                # failed 5.28.6 upgrade had left the tunnel with a key Cloudflare was told to forget).
                $State['WarpSwapFix']=($a -eq 'warpfix')
                $stale=[bool]$State['WarpKeyStale']; $State['WarpKeyStale']=$null
                # 5.28.9 (CEO, A1): the free VPN's kill switch blocks the internet, so YUMRAM cannot reach Cloudflare - the
                # VPN engine registers the new key itself (one Windows prompt) and the block stays on the whole time.
                $bt=$null; if($a -eq 'warpfix'){ try{ $bt=Get-YumWarpBlockedTunnel }catch{} }
                if($bt){
                    $ui.Details.Text='Your free VPN needs a new key, and its kill switch blocks the internet until it works. YUMRAM repairs it through the VPN itself - Windows asks for permission once.'
                    try{ $ui.Details.Dispatcher.Invoke([Action]{},[System.Windows.Threading.DispatcherPriority]::Render) }catch{}
                    $job=$null; try{ $job=Start-YumWarpBlockedRepair -Name ([string]$bt.Name) }catch{ $ui.Details.Text=('The free VPN could not be repaired. '+(ConvertTo-YumPlainError $_)); return }
                    $State['WarpBlockedJob']=$job
                    Watch-YumWireGuardJob -State $State -Job $job -Done { param($st,$res)
                        $j=$st['WarpBlockedJob']; $st['WarpBlockedJob']=$null
                        if($res -and [bool]$res.Ok){
                            # Keeping the new device talks to Cloudflare (through the repaired VPN): in the background.
                            Start-YumSecurityJob -State $st -Argument @{Job=$j;Res=$res} -Work { param($a) [bool](Complete-YumWarpBlockedRepair -Job $a.Job -Result $a.Res) } -Done { param($st2,$r2)
                                $ok=[bool]($r2 | Select-Object -Last 1)
                                if($ok){ $script:Yum['WarpHealth']=$null; $script:Yum['WarpFixTried']=$true; Set-YumWarpNeedsRepair $false }
                                try{ Write-YumLog ('Free VPN repair while blocked: {0}' -f $(if($ok){'done'}else{'connected, but the new device could not be kept'})) }catch{}
                                $st2.Ui.Details.Text=$(if($ok){'Your free VPN is repaired and connected - it has a new key from Cloudflare.'}else{'Your free VPN is connected again, but YUMRAM could not keep its new details. If it stops working, press Repair again.'})
                                try{ Update-YumVpnSimple -State $st2 }catch{}
                            }
                            return 'Your free VPN is connected with its new key. Finishing…'
                        }
                        try{ Write-YumLog ('Free VPN repair while blocked: not done: {0}' -f (@($res.Errors) -join ' ')) }catch{}
                        # 5.28.9 (CEO): Cloudflare registered a new device the repair did not use - YUMRAM tells Cloudflare to forget it.
                        if($res -and $res.PSObject.Properties['Unused'] -and [string]$res.Unused){ Start-YumSecurityJob -State $st -Quiet -Argument @{Job=$j;Res=$res} -Work { param($a) [void](Complete-YumWarpBlockedRepair -Job $a.Job -Result $a.Res) } -Done { param($st2,$r2) } }
                        try{ Update-YumVpnSimple -State $st }catch{}
                        $(if($res -and @($res.Errors).Count){ [string](@($res.Errors)[0]) }
                          else{ 'The free VPN was not repaired (Windows'' permission was not given). Your internet stays blocked - press Repair again, or Turn VPN off for internet without the VPN.' })
                    }
                    return
                }
                $ui.Details.Text=$(if($stale){'Your free VPN''s key was out of date; YUMRAM repairs it now - Windows asks for permission once.'}elseif($State['WarpSwapFix']){'Repairing your free VPN…'}else{'Turning on malware blocking for your free VPN…'})
                Start-YumSecurityJob -State $State -Work { param($a) try{ [pscustomobject]@{Conf=(New-YumWarpConfig -Replace);Error=''} }catch{ [pscustomobject]@{Conf=$null;Error=(ConvertTo-YumPlainError $_)} } } -Done { param($st,$res)
                    $r2=$res | Select-Object -Last 1
                    if(-not $r2 -or -not $r2.Conf){ $m=$(if($st['WarpSwapFix']){'The free VPN could not be repaired - nothing was changed. '}else{'Malware blocking could not be turned on - your free VPN is unchanged. '})+(Get-YumTryAgainText $(if($r2){[string]$r2.Error}else{''})); $st.Ui.Details.Text=$m; try{ Write-YumLog $m }catch{}; return }
                    $st['WarpSwap']=$r2.Conf
                    Add-YumVpnConfigFile -State $st -Path ([string]$r2.Conf.FileName) -Text ([string]$r2.Conf.Text) -NoAsk -OnResult { param($st2,[bool]$ok,$addRes)
                        $conf=$st2['WarpSwap']; $st2['WarpSwap']=$null
                        # 5.28.8: the device kept at Cloudflare is the one whose key is in the config on disk - also when the
                        # add failed after the new config was written and the old one could not be put back (ConfNew).
                        $onDisk=($ok -or ($addRes -and $addRes.PSObject.Properties['ConfNew'] -and [bool]$addRes.ConfNew))
                        if(-not $ok -and $onDisk){ try{ Write-YumLog 'Free VPN: the new config stayed in place after a failed step, so its new device is kept.' }catch{} }
                        Start-YumSecurityJob -State $st2 -Argument @{Conf=$conf;Ok=$ok;OnDisk=$onDisk} -Work { param($a) Complete-YumWarpSwap -Conf $a.Conf -Installed ([bool]$a.OnDisk); [bool]$a.Ok } -Done { param($st3,$res3)
                            $ok3=[bool]($res3 | Select-Object -Last 1)
                            if($st3['WarpSwapFix']){
                                if($ok3){ $script:Yum['WarpHealth']=$null; $script:Yum['WarpFixTried']=$true; Set-YumWarpNeedsRepair $false }
                                $st3.Ui.Details.Text=$(if($ok3){'Your free VPN is repaired - it has a new key from Cloudflare. If it does not connect, press Connect once more.'}else{'The free VPN was not repaired - nothing was changed. Press Connect to try again.'})
                                try{ Write-YumLog ('Free VPN repair after no answer: {0}' -f $(if($ok3){'done'}else{'not done, old device kept'})) }catch{}
                                try{ Update-YumVpnSimple -State $st3 }catch{}
                            } else {
                            $st3.Ui.Details.Text=$(if($ok3){'Malware blocking is on: with the free VPN connected, sites known to spread malware no longer load.'}else{'Malware blocking was not turned on - your free VPN is unchanged. Press the button again when you are ready.'})
                            try{ Write-YumLog ('Free VPN malware-blocking upgrade: {0}' -f $(if($ok3){'done'}else{'not done, old device kept'})) }catch{}
                            }
                        }
                    }
                }
            }
            # 5.28.8 (CEO): no WireGuard-app install and no Proton sign-in any more - YUMRAM's own VPN does it all.
            { $_ -in 'wgconnect','wgdisconnect' } {
                $t=$r.Data; $c=($a -eq 'wgconnect')
                # 5.27.6: connecting (or disconnecting) changes this PC's IP - an online game that is running drops.
                if((Test-YumVpnGameRunning) -and [System.Windows.MessageBox]::Show($script:Yum.Window,('A game is running. {0} the VPN changes this PC''s internet address, and online games (Phasmophobia, Steam lobbies, matches) usually disconnect you.{1}{1}Do it anyway?' -f $(if($c){'Connecting'}else{'Disconnecting'}),"`n"),'YUMRAM - VPN',[System.Windows.MessageBoxButton]::YesNo,[System.Windows.MessageBoxImage]::Warning) -ne [System.Windows.MessageBoxResult]::Yes){ return }
                # 5.28.5: starting / stopping the tunnel service waits up to 15 s per step - it ran on the window's thread
                # and froze YUMRAM ("Not responding"). Now it all runs in the background. Switching location (disconnect,
                # then connect) queues the second step until the first has finished.
                # 5.28.7: the free VPN got no answer last time - Connect repairs it (new key) instead of trying the same again.
                # 5.28.8: also when its key is not the registered one (the repair installs the shipped engine too - one prompt).
                if($c -and -not $State['WgConnectingNow'] -and (Test-YumWarpTunnel $t) -and ([string]$script:Yum['WarpHealth'] -eq 'NoAnswer' -or (Test-YumWarpKeyMismatch))){ Invoke-YumSecurityAction -State $State -Action 'warpfix'; return }
                # 5.28.8 (CEO): a tunnel added with an older YumTunnel.exe (the free VPN too, when nothing is wrong with it - no new
                # Cloudflare device): the shipped engine first (one Windows prompt, said in plain words first), then the connect
                # goes ahead by itself. The new engine reports its key ID, so a free VPN whose key Cloudflare does not know is
                # repaired right after. Asked once per window.
                if($c -and -not $State['WgConnectingNow'] -and -not $State['EngineUpdateAsked'] -and (Test-YumVpnEngineOutdated -Name ([string]$t.Name))){
                    $State['EngineUpdateAsked']=$true
                    # Said before Windows' prompt (drawn first: the prompt holds this thread until it is answered).
                    $ui.Details.Text='YUMRAM needs Windows'' permission once to update its VPN part.'; try{ $ui.Details.Dispatcher.Invoke([Action]{},[System.Windows.Threading.DispatcherPriority]::Render) }catch{}
                    $job=$null; try{ $job=Start-YumVpnEngineUpdate -Name ([string]$t.Name) }catch{ try{ Write-YumLogException -Context 'VPN engine update' -Exception $_.Exception }catch{} }
                    if($job){
                        $State['EngineUpdateRow']=$r
                        Watch-YumWireGuardJob -State $State -Job $job -Done { param($st,$res)
                            $ok=[bool]($res -and $res.Ok)
                            try{ Write-YumLog ('VPN engine update: {0}' -f $(if($ok){'done'}else{'not done: '+(@($res.Errors) -join ' ')})) }catch{}
                            # Then the Connect that was pressed (the same tunnel), on the updated - or, if refused, the current - engine.
                            $row=$st['EngineUpdateRow']; $st['EngineUpdateRow']=$null
                            if($row){ try{ $st.Ui.Items.SelectedItem=$row; Invoke-YumSecurityAction -State $st -Action 'wgconnect' }catch{ try{ Write-YumLogException -Context 'VPN connect after engine update' -Exception $_.Exception }catch{} } }
                            $(if($ok){'YUMRAM''s VPN part is updated. Connecting…'}else{'YUMRAM''s VPN part was not updated (Windows'' permission was not given) - connecting with the current one.'})
                        }
                        $ui.Details.Text='Updating YUMRAM''s VPN part…'
                        return
                    }
                }
                if($State['WgConnectingNow']){ $State['WgQueued']=[pscustomobject]@{Row=$r;Action=$a}; return }
                # 5.28.6 (GitHub #38): turned off by you = it stays off on this network (open-Wi-Fi auto-connect waits for another one).
                # 5.29.3 (Q-127): and the next Connect may ask again for the update of an old VPN part.
                if(-not $c){ $State['EngineUpdateAsked']=$false }
                if(-not $c){ Set-YumVpnAutoHold -Why 'off' }
                $ui.Details.Text=$(if($c){'Connecting {0}…' -f $t.Label}else{'Disconnecting {0}…' -f $t.Label})
                $keep=[bool]$State['WgKeepBlockNext']; $State['WgKeepBlockNext']=$null   # Reconnect of a WireGuard-app tunnel: its queued connect keeps the block
                $State.WgConnecting=$t; $State['WgConnectingNow']=$true; try{ Update-YumVpnSimple -State $State }catch{}
                Start-YumSecurityJob -State $State -Argument ([pscustomobject]@{Name=[string]$t.Name;Connect=$c;KillSwitch=[bool]$t.KillSwitch;Keep=($c -and [bool]$t.KillSwitch -and $keep)}) -Work { param($a)
                    if(-not (Set-YumWireGuardTunnelState -Name $a.Name -Connect $a.Connect)){ return [pscustomobject]@{Changed=$false;Connect=$a.Connect;Ok=$false;Off=$false} }
                    if(-not $a.Connect){ return [pscustomobject]@{Changed=$true;Connect=$false;Ok=$true;Off=$false} }
                    # 5.27.8 (user testing a Proton config: "says i have no internet"): a server that never answers +
                    # 5.28.8: 30 s - the engine tries the free VPN's other ports (6+5+5+5 s) and gives up by itself at 22 s.
                    # the kill switch = no internet at all. YUMRAM switches that tunnel off by itself so the internet
                    # comes back, and says so. The tunnel counts as connected only when traffic flows.
                    # 5.28.9 (CEO, GitHub #60): a fresh Connect from Off still gives the internet back (no worse off than before
                    # pressing it). Reconnect from a protected session does not come here (wgreconnect: in place, never turned off).
                    $ok=Wait-YumWireGuardTraffic -Seconds 30 -Name $a.Name
                    $off=$false; if(-not $ok -and -not $a.Keep){ $off=Set-YumWireGuardTunnelState -Name $a.Name -Connect $false }
                    [pscustomobject]@{Changed=$true;Connect=$true;Ok=[bool]$ok;Off=[bool]$off;KillSwitch=[bool]$a.Keep} } -Done { param($st,$res) $tt=$st.WgConnecting; $st['WgConnectingNow']=$false
                    $rr=$res | Select-Object -Last 1
                    $m=if($null -eq $rr -or -not [bool]$rr.Changed){ 'Windows did not allow it. Remove the tunnel and add it again so YUMRAM can set it up.' }
                       elseif(-not [bool]$rr.Connect){ 'VPN disconnected' }
                       elseif([bool]$rr.Ok){ 'VPN connected: {0}. Press Check my connection to see what websites see now.' -f $tt.Label }
                       elseif([bool]$rr.Off -and $(try{ [bool](Test-YumWarpTunnel $tt) }catch{ $false })){
                           # 5.28.7: never "use the free VPN instead" for the free VPN itself. First time: Connect repairs it.
                           # 5.28.8: the engine reported a key Cloudflare does not know (an earlier failed update): repaired right away.
                           if($(try{ [bool](Test-YumWarpKeyMismatch) }catch{ $false })){ $st['WarpKeyFixNow']=$true; 'Your free VPN''s key was out of date, so it could not connect. YUMRAM is repairing it now - Windows asks for permission once.' }
                           elseif($script:Yum['WarpFixTried']){ 'The free VPN still got no answer, so YUMRAM switched it off to give your internet back. This network may block VPNs (some work, school and hotel networks do) - try it on another network.' }
                           else{ $script:Yum['WarpHealth']='NoAnswer'; Set-YumWarpNeedsRepair $true; 'The free VPN did not answer, so YUMRAM switched it off to give your internet back. Press Connect again and YUMRAM repairs it - Windows asks for permission once.' } }
                       elseif([bool]$rr.Off){ 'The VPN server {0} did not answer, so YUMRAM switched it off to give your internet back. Use Fastest (the free VPN) instead.' -f $tt.Label }
                       elseif([bool]$rr.KillSwitch){ 'The VPN server {0} is not answering. The kill switch keeps blocking, so programs can''t open new connections around the VPN. Press Reconnect, or Turn VPN off for internet without the VPN.' -f $tt.Label }
                       else{ 'The VPN server {0} is not answering. Disconnect, or add a config for another server.' -f $tt.Label }
                    $st.Ui.Details.Text=$m; try{ Show-YumToast -Text $m -Kind $(if($m -match 'not answering|did not answer|did not allow'){'Warn'}else{'Ok'}) -Seconds 8 }catch{}; try{ Write-YumLog ('VPN: {0}' -f $m) }catch{}
                    # 5.28.6 (GitHub #38): a server that did not answer is not tried again by itself on this network.
                    try{ if($rr -and [bool]$rr.Connect -and -not [bool]$rr.Ok){ Set-YumVpnAutoHold -Why 'failed' } elseif($rr -and [bool]$rr.Connect){ $script:Yum['VpnAutoFail']=$null; if(Test-YumWarpTunnel $tt){ $script:Yum['WarpFixTried']=$null; Set-YumWarpNeedsRepair $false } } }catch{}   # GitHub #52: the free VPN answered - a later no-answer may be repaired again
                    try{ Update-YumVpnSimple -State $st }catch{}
                    if($st['WarpKeyFixNow']){ $st['WarpKeyFixNow']=$null; $st['WarpKeyStale']=$true; try{ Invoke-YumSecurityAction -State $st -Action 'warpfix' }catch{ try{ Write-YumLogException -Context 'Free VPN key repair' -Exception $_.Exception }catch{} } }
                    $q=$st['WgQueued']; $st['WgQueued']=$null
                    if($null -ne $q){ try{ if($q.PSObject.Properties['Keep']){ $st['WgKeepBlockNext']=[bool]$q.Keep }; foreach($x in @($st.Ui.Items.ItemsSource)){ if([string]$x.Name -eq [string]$q.Row.Name){ $st.Ui.Items.SelectedItem=$x } }; Invoke-YumSecurityAction -State $st -Action ([string]$q.Action) }catch{ try{ Write-YumLogException -Context 'Queued VPN step' -Exception $_.Exception }catch{} } }
                    else{ Update-YumWireGuardRows -State $st } }
            }
            'wgreconnect' {
                # 5.28.9 (GitHub #60, CEO): a protected session never falls back to the open internet. YUMRAM's engine
                # 5.28.9.1+ reconnects in place (the adapter and the kill switch stay; no Windows prompt) and, with the kill
                # switch on, never gives up - if the server still does not answer, the page says "No answer" again.
                if($null -eq $r -or [string]$r.Action -ne 'wgdisconnect' -or $State['WgConnectingNow']){ return }
                $t=$r.Data
                try{ Write-YumLog ('VPN: reconnecting {0} (the server stopped answering).' -f [string]$t.Name) }catch{}
                # GitHub #61: the engine stopped unexpectedly and its kill switch still blocks - starting it again takes the
                # block over (a crash restart: protected, never gives up). No prompt.
                if($t.PSObject.Properties['Blocked'] -and [bool]$t.Blocked){
                    $ui.Details.Text=('Reconnecting {0}…' -f $t.Label); $State.WgConnecting=$t; $State['WgConnectingNow']=$true; try{ Update-YumVpnSimple -State $State }catch{}
                    Start-YumSecurityJob -State $State -Argument ([pscustomobject]@{Name=[string]$t.Name}) -Work { param($a)
                        if(-not (Set-YumWireGuardTunnelState -Name $a.Name -Connect $true)){ return [pscustomobject]@{Sent=$false;Ok=$false} }
                        [pscustomobject]@{Sent=$true;Ok=[bool](Wait-YumWireGuardTraffic -Seconds 30 -Name $a.Name)} } -Done { param($st,$res) $tt=$st.WgConnecting; $st['WgConnectingNow']=$false
                        $rr=$res | Select-Object -Last 1
                        $m=if($null -eq $rr -or -not [bool]$rr.Sent){ 'Windows did not let YUMRAM start the VPN again. Press Turn VPN off for internet without the VPN.' }
                           elseif([bool]$rr.Ok){ 'VPN connected again: {0}.' -f $tt.Label }
                           else{ 'The VPN {0} is still not connected. The kill switch keeps blocking, so programs can''t open new connections around the VPN. Press Reconnect again later, or Turn VPN off for internet without the VPN.' -f $tt.Label }
                        $st.Ui.Details.Text=$m; try{ Show-YumToast -Text $m -Kind $(if($rr -and [bool]$rr.Ok){'Ok'}else{'Warn'}) -Seconds 8 }catch{}; try{ Write-YumLog ('VPN: {0}' -f $m) }catch{}
                        try{ Update-YumVpnSimple -State $st }catch{}; Update-YumWireGuardRows -State $st }
                    return
                }
                # 5.28.9 (CEO, GitHub #61): YUMRAM's engine from before 5.28.9.1 would drop the block when stopped - "Update VPN
                # and reconnect": one Windows prompt; the update keeps the block through the swap and starts the new engine.
                # No at the prompt = nothing changes (still blocked, both buttons still work).
                if(Test-YumVpnUpdateToReconnect -Tunnel $t){
                    $ui.Details.Text='YUMRAM needs Windows'' permission once to update its VPN part and reconnect.'; try{ $ui.Details.Dispatcher.Invoke([Action]{},[System.Windows.Threading.DispatcherPriority]::Render) }catch{}
                    $job=$null; $why=''
                    try{ $job=Start-YumVpnEngineUpdate -Name ([string]$t.Name) -KeepBlock }catch{ $why=$_.Exception.Message; try{ Write-YumLogException -Context 'VPN update and reconnect' -Exception $_.Exception }catch{} }
                    if(-not $job){ $ui.Details.Text='Nothing was changed: Windows'' permission was not given. The kill switch keeps blocking, so programs can''t open new connections around the VPN. Press Update VPN and reconnect again, or Turn VPN off for internet without the VPN.'; return }
                    $State.WgConnecting=$t; $State['WgConnectingNow']=$true; try{ Update-YumVpnSimple -State $State }catch{}
                    Watch-YumWireGuardJob -State $State -Job $job -Done { param($st,$res)
                        $st['WgConnectingNow']=$false; $ok=[bool]($res -and $res.Ok)
                        try{ Write-YumLog ('VPN update and reconnect: {0}' -f $(if($ok){'done'}else{'not done: '+(@($res.Errors) -join ' ')})) }catch{}
                        try{ Update-YumVpnSimple -State $st }catch{}
                        $(if($ok){'YUMRAM''s VPN part is updated and reconnecting - the kill switch stayed on the whole time.'}
                          elseif($res -and $res.PSObject.Properties['NotRun'] -and $res.NotRun){'Nothing was changed: '+(@($res.Errors) -join ' ')+' The kill switch keeps blocking - press Turn VPN off for internet without the VPN.'}
                          else{'The VPN update did not finish: '+(@($res.Errors) -join ' ')+' The kill switch keeps blocking, so programs can''t open new connections around the VPN. Press Turn VPN off for internet without the VPN.'})
                    }
                    $ui.Details.Text='Updating YUMRAM''s VPN part and reconnecting…'
                    return
                }
                if(Test-YumTunnelReconnectInPlace -Name ([string]$t.Name)){
                    $ui.Details.Text=('Reconnecting {0}…' -f $t.Label); $State.WgConnecting=$t; $State['WgConnectingNow']=$true; try{ Update-YumVpnSimple -State $State }catch{}
                    Start-YumSecurityJob -State $State -Argument ([pscustomobject]@{Name=[string]$t.Name}) -Work { param($a)
                        if(-not (Request-YumTunnelReconnect -Name $a.Name)){ return [pscustomobject]@{Sent=$false;Ok=$false} }
                        [pscustomobject]@{Sent=$true;Ok=[bool](Wait-YumWireGuardTraffic -Seconds 30 -Name $a.Name)} } -Done { param($st,$res) $tt=$st.WgConnecting; $st['WgConnectingNow']=$false
                        $rr=$res | Select-Object -Last 1
                        $m=if($null -eq $rr -or -not [bool]$rr.Sent){ 'Windows did not let YUMRAM reconnect the VPN. Press Turn VPN off, then Connect.' }
                           elseif([bool]$rr.Ok){ 'VPN connected again: {0}.' -f $tt.Label }
                           elseif([bool]$tt.KillSwitch){ 'The VPN server {0} still does not answer. The kill switch keeps blocking, so programs can''t open new connections around the VPN. Press Reconnect again later, or Turn VPN off for internet without the VPN.' -f $tt.Label }
                           else{ 'The VPN server {0} still does not answer. Press Reconnect again later, or turn the VPN off.' -f $tt.Label }
                        $st.Ui.Details.Text=$m; try{ Show-YumToast -Text $m -Kind $(if($rr -and [bool]$rr.Ok){'Ok'}else{'Warn'}) -Seconds 8 }catch{}; try{ Write-YumLog ('VPN: {0}' -f $m) }catch{}
                        try{ Update-YumVpnSimple -State $st }catch{}; Update-YumWireGuardRows -State $st }
                    return
                }
                # The WireGuard app: off, then on again (queued); its service keeps running and blocking if it fails. YUMRAM's
                # older engine (before 5.28.9.1) gives up by itself and drops its block, so there it says so honestly.
                $own=($t.PSObject.Properties['Engine'] -and [string]$t.Engine -eq 'YUMRAM')
                $State['WgQueued']=[pscustomobject]@{Row=$r;Action='wgconnect';Keep=(-not $own)}
                Invoke-YumSecurityAction -State $State -Action 'wgdisconnect'
                if(-not $State['WgConnectingNow']){ $State['WgQueued']=$null }   # the game question was answered No
                try{ Clear-YumVpnAutoHold }catch{}
            }
            'wgremove' {
                $t=$r.Data
                $ans=[System.Windows.MessageBox]::Show($script:Yum.Window,("Remove the VPN tunnel {0}?`n`nIt is disconnected and its config is deleted from this PC (keep your own copy of the .conf to add it again). Windows asks for administrator permission." -f $t.Label),'YUMRAM - VPN',[System.Windows.MessageBoxButton]::OKCancel,[System.Windows.MessageBoxImage]::Question)
                if($ans -ne [System.Windows.MessageBoxResult]::OK){ return }
                Start-YumVpnRemoval -State $State -Tunnel $t
            }
            # 5.29.3 (Q-048): a block that no tunnel is left for.
            'wgunblock' {
                try{ $job=Start-YumVpnLeftBlockRemoval }catch{ $State.Ui.Details.Text=$(if($_.Exception.Message -match 'Reinstall YUMRAM'){ 'Not removed: '+$_.Exception.Message }else{ 'Not removed: Windows'' administrator permission was not given.' }); return }
                Watch-YumWireGuardJob -State $State -Job $job -Done { param($st,$res,$d) Complete-YumVpnLeftBlockRemoval -Result $res }
            }
            'wgforget' { if(Test-YumTunnelSessionMarker -Name ([string]$r.Data.Name)){ Start-YumVpnRemoval -State $State -Tunnel $r.Data }else{ Remove-YumWireGuardListItem -Name ([string]$r.Data.Name); Update-YumWireGuardRows -State $State } }
            'wgauto' {
                $on=($script:Yum.Config['VpnAutoConnectOpenWifi'] -eq $false); $script:Yum.Config['VpnAutoConnectOpenWifi']=$on; [void](Save-YumConfig)
                $script:Yum['WifiWatchSig']=''   # look at the current network again
                Clear-YumVpnAutoHold   # 5.28.6 (#38): switched on by you = try on this network again
                try{ Show-YumToast -Text $(if($on){'Your VPN will connect by itself on open Wi-Fi'}else{'Auto-connect on open Wi-Fi turned off'}) }catch{}
                Update-YumWireGuardRows -State $State
            }
            'openapp' {
                $d=$r.Data; $exe=[string]$d.Exe
                if($exe -and [IO.File]::Exists($exe) -and $exe -match '\.exe$'){ Start-Process -FilePath $exe } elseif([string]$d.Location -and [IO.Directory]::Exists([string]$d.Location)){ Start-Process explorer.exe -ArgumentList ('"{0}"' -f $d.Location) }
            }
            'dnstest' {
                $ui.Details.Text='Testing DNS speed (about 10 seconds; nothing changes)…'
                Start-YumSecurityJob -State $State -Work { param($a) Get-YumDnsBenchmark } -Done { param($st,$res) $b=$res | Select-Object -Last 1; if($b){ $st.Dns=@(New-YumDnsRow -Bench $b); $st.Ui.Details.Text=[string]$st.Dns[0].Name }; Update-YumSecurityList -State $st; Update-YumSecurityExplanation -State $st }
            }
            { $_ -in 'dnsset','dnsundo' } {
                $d=$r.Data
                if($a -eq 'dnsset'){
                    $ad=$null; try{ $ad=$d.Bench.Adapter }catch{}; if($null -eq $ad){ $ad=Get-YumDnsAdapter }
                    if($null -eq $ad){ $ui.Details.Text='No network adapter to change.'; return }
                    $tg=$d.Target; if($null -eq $tg -or $null -eq $tg.Choice){ return }
                    $ans=[System.Windows.MessageBox]::Show($script:Yum.Window,("Use {0} for {1}?`n`n{2}`n`nWindows asks for administrator permission. Undo puts back exactly what you have now ({3})." -f $tg.Choice.Name,$ad.Alias,$tg.Choice.Note,$(if($ad.Static){$ad.Servers -join ', '}else{'automatic from your router'})),'YUMRAM - DNS',[System.Windows.MessageBoxButton]::OKCancel,[System.Windows.MessageBoxImage]::Question)
                    if($ans -ne [System.Windows.MessageBoxResult]::OK){ return }
                    $madeUndo=[bool](Save-YumDnsUndo -Adapter $ad); $u=Get-YumDnsUndo -Adapter $ad -Exact
                    if($null -eq $u){ $ui.Details.Text='DNS not changed: YUMRAM could not note down what you have now, so Undo would not work.'; return }   # 5.29.3 (Q-048)
                    $job=Start-YumDnsChange -Index $ad.Index -Servers @($tg.Choice.Primary,$tg.Choice.Secondary); $what=('Now using {0}.' -f $tg.Choice.Name)
                } else {
                    # 5.29.3 (Q-048): the adapter the button names, by the number it has now.
                    $madeUndo=$false; $u=Get-YumDnsUndo -Adapter $d.Undo -Exact; if($null -eq $u){ $ui.Details.Text='That DNS change is already undone.'; return }
                    $ix=Get-YumDnsUndoIndex -Record $u
                    if($ix -lt 1){ $ui.Details.Text=('DNS not changed: the network adapter {0} is not on this PC right now. Plug it in or turn it on, then try again.' -f [string]$u.Alias); return }
                    $job=Start-YumDnsChange -Index $ix -Servers $(if([bool]$u.Static -and @($u.Servers).Count){ @($u.Servers) }else{ @('reset') }); $what=('DNS for {0} is back to what you had.' -f [string]$u.Alias)
                }
                $ui.Details.Text='Waiting for Windows'' permission…'
                $State.DnsJob=@{Job=$job;Undo=($a -eq 'dnsundo');What=$what;MadeUndo=$madeUndo;Record=$u}
                $tm=New-Object System.Windows.Threading.DispatcherTimer; $tm.Interval=[TimeSpan]::FromMilliseconds(500); $tm.Tag=$State
                $tm.Add_Tick({param($s,$e) $st=$s.Tag; $j=$st.DnsJob; if(-not $j.Job.Proc.HasExited){ return }; $s.Stop()
                    $res=$null; try{ $res=Get-Content -LiteralPath $j.Job.ResultFile -Raw | ConvertFrom-Json; Remove-Item -LiteralPath $j.Job.ResultFile -Force -ErrorAction SilentlyContinue }catch{}
                    if($res -and $res.Ok){ if($j.Undo){ Clear-YumDnsUndo -Record $j.Record }; $msg=$j.What; try{ Write-YumLog ('DNS: {0}' -f $msg) }catch{} } else { $msg=('DNS not changed: {0}' -f $(if($res){[string]$res.Message}else{'Windows'' permission was not given.'})); if(-not $j.Undo -and $j['MadeUndo']){ Clear-YumDnsUndo -Record $j.Record } }   # 5.28.5: only a record this change made
                    $st.Ui.Details.Text=$msg; try{ Show-YumToast -Text $msg }catch{}
                    Start-YumSecurityJob -State $st -Work { param($a) Get-YumDnsBenchmark } -Done { param($st2,$res2) $b=$res2 | Select-Object -Last 1; if($b){ $st2.Dns=@(New-YumDnsRow -Bench $b) }; Update-YumSecurityList -State $st2; Update-YumSecurityExplanation -State $st2 }
                })
                $tm.Start()
            }
            { $_ -in 'adblockon','adblockupdate','adblockoff' } {
                # 5.28.4: ad and tracker blocking in the hosts file (Core\Dns.ps1, Core\Admin\SystemAdmin.ps1 Hosts).
                $on=($a -ne 'adblockoff')
                if($a -eq 'adblockon'){
                    $ans=[System.Windows.MessageBox]::Show($script:Yum.Window,"Block ads and trackers on this PC?`n`nYUMRAM downloads two well-known block lists (Peter Lowe's and AdAway - about 10,000 known ad and tracking sites) and adds them to Windows' hosts file, so they work without an extension.`n`nWindows asks for administrator permission. If a website stops working, turn it off here.",'YUMRAM - Ad and tracker blocking','OKCancel','Question')
                    if($ans -ne [System.Windows.MessageBoxResult]::OK){ return }
                }
                try{ $job=Start-YumHostsBlockChange -On $on }catch{ $ui.Details.Text='Not changed: Windows'' permission was not given.'; return }
                $ui.Details.Text=$(if($on){'Downloading the block lists and waiting for Windows'' permission…'}else{'Waiting for Windows'' permission…'})
                $State.AdBlockJob=@{Job=$job;On=$on;Started=Get-Date}
                $tm=New-Object System.Windows.Threading.DispatcherTimer; $tm.Interval=[TimeSpan]::FromMilliseconds(500); $tm.Tag=$State
                $tm.Add_Tick({param($s,$e) $st=$s.Tag; $j=$st.AdBlockJob
                    if(-not $j.Job.Proc.HasExited -and ((Get-Date)-[datetime]$j.Started).TotalMinutes -lt 5){ return }; $s.Stop()
                    $res=$null; try{ $res=Get-Content -LiteralPath $j.Job.ResultFile -Raw | ConvertFrom-Json; Remove-Item -LiteralPath $j.Job.ResultFile -Force -ErrorAction SilentlyContinue }catch{}
                    $msg=if($res -and $res.Ok){ if($j.On){ 'Ad and tracker blocking is on: {0:N0} sites blocked.' -f [int]$res.Count }else{ 'Ad and tracker blocking is off - the hosts file is back as it was.' } }
                         else{ 'Not changed: {0}' -f $(if($res -and [string]$res.Message){[string]$res.Message}else{'Windows'' permission was not given.'}) }
                    try{ Write-YumLog ('Ad and tracker blocking: {0}' -f $msg) }catch{}
                    $st.Ui.Details.Text=$msg; try{ Show-YumToast -Text $msg }catch{}
                    $st.AdBlock=@(New-YumHostsBlockRow); Update-YumSecurityList -State $st; try{ Update-YumSecurityExplanation -State $st }catch{}
                })
                $tm.Start()
            }
            'virustotal' {
                # 5.25.0: only the file's SHA-256 leaves the PC (in the address), and only on this click.
                # 5.28.6 (GitHub #38): a find inside a zip or a hidden stream is looked up by the file that holds it (it said
                # "not there any more"), and the file is hashed in the background (a big one froze the window).
                $find=[string]$r.Data.Path
                $f=$(if($find){ Get-YumScanFindHost -Path $find }else{ '' })
                if(-not $f -or -not [IO.File]::Exists($f)){ $ui.Details.Text=('The file is not there any more: {0}' -f $find); return }
                Start-YumFileWork -State $State -Button $btn -Busy ('Reading the fingerprint of {0}…' -f (Get-YumFindFileName $f)) -Argument ([pscustomobject]@{File=$f;Find=$find}) -Work {
                    param($x) $h=''; try{ $h=(Get-FileHash -LiteralPath $x.File -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant() }catch{}
                    [pscustomobject]@{File=$x.File;Find=$x.Find;Sha256=$h}
                } -Done { param($st,$res)
                    $o=@($res | Where-Object { $_ -and $_.PSObject.Properties['Sha256'] } | Select-Object -Last 1)
                    if(-not $o.Count -or -not [string]$o[0].Sha256){ $st.Ui.Details.Text='YUMRAM could not read the file (it is in use or protected). Try again in a moment.'; return }
                    $o=$o[0]
                    # 5.28.5: with the user's own VirusTotal key (optional, Settings > Privacy and data) YUMRAM asks by itself and
                    # shows the answer here. Without one it opens the file's VirusTotal page straight away - no account, no key
                    # window (user: "it needs to work for everyone").
                    if(-not (Test-YumVirusTotalReady)){
                        Start-Process ('https://www.virustotal.com/gui/file/{0}' -f [string]$o.Sha256)
                        $st.Ui.Details.Text=('Opened VirusTotal for {0} (only its fingerprint was sent, not the file). "Not found" there means nobody has uploaded this exact file yet.' -f (Get-YumFindFileName ([string]$o.File)))
                        return
                    }
                    Start-YumVirusTotalCheck -State $st -Row $null -Path ([string]$o.Find) -Sha256 ([string]$o.Sha256)
                }
            }
            'openloc' {
                if($null -ne $r.Data.PSObject.Properties['Folder']){
                    # 5.29.3 (Q-012): a browser extension - its own folder, which stays when the browser updates it.
                    if([IO.Directory]::Exists([string]$r.Data.Folder)){ Start-Process explorer.exe -ArgumentList ('"{0}"' -f [string]$r.Data.Folder) } else { $ui.Details.Text=[string]$r.Data.Gone }
                    return
                }
                $f=[string]$r.Data.Path
                if($f -and [IO.File]::Exists($f)){ Start-Process explorer.exe -ArgumentList ('/select,"{0}"' -f $f) } elseif($f){ $ui.Details.Text=('The file is not there any more: {0}' -f $f) }
            }
            'vpncheck' {
                $ui.Details.Text='Checking what websites see and who answers your name lookups (DNS)…'; $State.Message=''
                Start-YumSecurityJob -State $State -Work { param($a) $was=Get-YumNetworkSeen; $cn=Get-YumPublicConnection; [pscustomobject]@{Was=$was;Seen=(Get-YumNetworkSeen);Conn=$cn;Tunnels=@(Get-YumVpnTunnels);Place=(Get-YumNetworkPlace);Reach=(Get-YumVpnWebReach);App=@(Get-YumVpnStatus -Conn $cn)} } -Done {
                    param($st,$res) $r=$res | Select-Object -First 1; if($null -eq $r){ return }
                    # 5.29.3 (Q-046): a VPN that went on or off during the check: the answer belongs to neither.
                    if([string]$r.Was -and [string]$r.Seen -and [string]$r.Was -ne [string]$r.Seen){ $st.Conn=$null; $st['ConnSeen']=''; $st.Message='Your connection changed during the check. Press "Check my connection" again.'; $st.Ui.Details.Text=$st.Message; Start-YumVpnNetworkLoad -State $st -Quiet; return }
                    $vs=Get-YumVpnState; $homes=@($vs.HomeOrgs | Where-Object { $_ }); $homeDns=@($vs.HomeDns | Where-Object { $_ })
                    # Without a VPN, the provider websites see is yours: remember it to spot a leak later.
                    if($r.Conn.Ok -and -not @($r.Tunnels).Count){
                        # 5.28.7: without a VPN, also remember who answers your DNS lookups - a VPN that still sends them there leaks.
                        # GitHub #47: public DNS (Google, Cloudflare ...) is not remembered - only your provider's own DNS can leak;
                        # the IPv6 owner is remembered too (registries often name it differently from the IPv4 one).
                        $newHomes=@(@($homes)+@($r.Conn.Org)+@([string](Get-YumConnValue $r.Conn 'Org6')) | Where-Object { $_ } | Select-Object -Unique | Select-Object -Last 5)
                        $dnsNow=@(Get-YumConnDnsOwners $r.Conn | Where-Object { -not (Test-YumPublicDnsOwner $_) -or $newHomes -contains $_ }); $newDns=@(@($homeDns)+@($dnsNow) | Select-Object -Unique | Select-Object -Last 5)
                        if($newHomes.Count -ne $homes.Count -or $newDns.Count -ne $homeDns.Count -or @(Compare-Object $newDns $homeDns).Count){ $homes=$newHomes; $homeDns=$newDns; Save-YumVpnState -State ([pscustomobject]@{HomeOrgs=$homes;HomeDns=$homeDns;WarnedWifi=@($vs.WarnedWifi)}) }
                        if([string]$r.Conn.Org){ [void](Test-YumVpnHomeKnown -Remember) }
                    }
                    $known=[bool](Test-YumVpnHomeKnown)
                    $st.Conn=$r.Conn; $st['ConnSeen']=[string]$r.Seen
                    $st.Net=@(New-YumVpnRows -Place $r.Place -Tunnels $r.Tunnels -Conn $r.Conn -HomeOrgs $homes -HomeDns $homeDns -Reach ([string]$r.Reach) -HomeKnown $known)
                    if([string]$st['Mode'] -eq 'Vpn'){ $st.VpnApp=@($r.App | Where-Object { $null -ne $_ }) }
                    $v=Get-YumVpnVerdict -Conn $r.Conn -Tunnels $r.Tunnels -HomeOrgs $homes -HomeDns $homeDns -Reach ([string]$r.Reach) -HomeKnown $known
                    $st.Message=$v.Text; $st.Ui.Details.Text=$v.Text
                    Update-YumSecurityList -State $st
                    $row=$st.Net | Where-Object { $_.Name -eq 'What websites see' } | Select-Object -First 1; if($row){ $st.Ui.Items.SelectedItem=$row }
                }
            }
            'speedtest' {
                # 5.27.8: internet speed test (Cloudflare's public endpoints, only on this click).
                if($State['SpeedBusy']){ return }
                $State['SpeedBusy']=$true
                $ui.Details.Text='Testing your internet speed - ping, then download, then upload (about 15 seconds)…'; $State.Message=''
                try{ foreach($b in 'HeroSpeed','TileSpeedBtn'){ if($ui.Contains($b)){ $ui[$b].IsEnabled=$false } } }catch{}
                Start-YumSecurityJob -State $State -Work { param($a) [pscustomobject]@{Result=(Measure-YumInternetSpeed);VpnOn=[bool]@(Get-YumVpnTunnels).Count} } -Done {
                    param($st,$res) $st['SpeedBusy']=$false
                    try{ foreach($b in 'HeroSpeed','TileSpeedBtn'){ if($st.Ui.Contains($b)){ $st.Ui[$b].IsEnabled=$true } } }catch{}
                    $r=$res | Select-Object -First 1; if($null -eq $r){ return }
                    $row=New-YumSpeedRow -Result $r.Result -VpnOn ([bool]$r.VpnOn)
                    $st['Speed']=@($row); $st.Message=[string]$row.Text; $st.Ui.Details.Text=[string]$row.Text
                    Update-YumSecurityList -State $st
                    foreach($x in @($st.Ui.Items.ItemsSource)){ if([string]$x.Name -eq 'Internet speed'){ $st.Ui.Items.SelectedItem=$x; break } }
                }
            }
            'endproc' {
                $pidN=0; if([string]$r.Data.Path -match '\(PID (\d+)\)'){ $pidN=[int]$Matches[1] }
                $res=Stop-YumMemoryFindProcess -ProcessId $pidN -ExePath (([string]$r.Data.Path -split '>')[0])
                $ui.Details.Text=[string]$res.Message; $State.Message=[string]$res.Message
                if($res.Success){ Remove-YumLastScanFind -Path ([string]$r.Data.Path) -Why 'the program was ended'; $State.ClamFound=@($State.ClamFound | Where-Object { [string]$_.Data.Path -ne [string]$r.Data.Path }); Update-YumSecurityList -State $State; try{ Update-YumClamPanel -State $State }catch{}; try{ Show-YumToast -Text ([string]$res.Message) }catch{} }
            }
            'quarantine' {
                $qs=''; $qi=''; if($r.Data.PSObject.Properties['Sha256']){ $qs=[string]$r.Data.Sha256 }; if($r.Data.PSObject.Properties['FileId']){ $qi=[string]$r.Data.FileId }   # 5.28.4 (#15): only the exact file the scan found
                # 5.28.6 (GitHub #38): checked and moved in the background - a big file froze the window (Start-YumFileWork).
                Start-YumFileWork -State $State -Button $btn -Busy 'Moving to quarantine…' -Argument ([pscustomobject]@{Path=(([string]$r.Data.Path -split ">")[0]);Find=[string]$r.Data.Path;Threat=[string]$r.Data.Threat;Sha256=$qs;FileId=$qi}) -Work {
                    param($x) $q=Move-YumToQuarantine -Path $x.Path -Threat $x.Threat -Sha256 $x.Sha256 -FileId $x.FileId
                    [pscustomobject]@{Find=$x.Find;Success=[bool]$q.Success;Message=[string]$q.Message}
                } -Done { param($st,$res)
                    $o=@($res | Where-Object { $_ -and $_.PSObject.Properties['Success'] } | Select-Object -Last 1)
                    if(-not $o.Count){ $st.Ui.Details.Text='Not moved: YUMRAM could not finish. Try again.'; return }
                    $o=$o[0]; $st.Ui.Details.Text=[string]$o.Message; $st.Message=[string]$o.Message
                    if($o.Success){ $st.ClamFound=@($st.ClamFound | Where-Object { [string]$_.Data.Path -ne [string]$o.Find }); $st.Quarantine=@(ConvertTo-YumQuarantineRows); Update-YumSecurityList -State $st; try{ Update-YumClamPanel -State $st }catch{}; try{ Show-YumToast -Text 'Moved to quarantine' }catch{} }
                }
            }
            'restore' {
                if(-not (Confirm-YumQuarantineStep -Kind 'restore' -Item $r.Data)){ return }
                $res=Restore-YumFromQuarantine -Id ([string]$r.Data.Id); $ui.Details.Text=[string]$res.Message; $State.Message=[string]$res.Message
                $State.Quarantine=@(ConvertTo-YumQuarantineRows); Update-YumSecurityList -State $State
            }
            'quarsave' {
                if(-not (Confirm-YumQuarantineStep -Kind 'save' -Item $r.Data)){ return }
                $dlg=New-Object System.Windows.Forms.FolderBrowserDialog; $dlg.Description='Save to a folder'; $dlg.ShowNewFolderButton=$true
                if($dlg.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK){ return }
                Start-YumFileWork -State $State -Button $btn -Busy 'Saving…' -Argument ([pscustomobject]@{Id=[string]$r.Data.Id;Folder=[string]$dlg.SelectedPath}) -Work { param($x) Save-YumQuarantineCopy -Id $x.Id -Folder $x.Folder } -Done { param($st,$res)
                    $o=@($res | Where-Object { $_ -and $_.PSObject.Properties['Success'] } | Select-Object -Last 1)
                    $st.Ui.Details.Text=$(if($o.Count){ [string]$o[0].Message }else{ 'Not saved: YUMRAM could not finish. The file is still in quarantine.' }); $st.Message=[string]$st.Ui.Details.Text
                }
            }
            'delete' {
                if(-not (Confirm-YumQuarantineStep -Kind 'delete' -Item $r.Data)){ return }
                $res=Remove-YumQuarantineItem -Id ([string]$r.Data.Id); $ui.Details.Text=[string]$res.Message; $State.Message=[string]$res.Message
                $State.Quarantine=@(ConvertTo-YumQuarantineRows); Update-YumSecurityList -State $State
            }
        }
    }catch{ $ui.Details.Text=('Not done. {0}' -f (ConvertTo-YumPlainError $_)) }   # 5.28.6 (#38): plain words
}

function Test-YumThreatListOld {
    # The threat list is missing or was last checked two days ago or more: then its update no longer waits for a game.
    param([datetime]$Now=(Get-Date))
    try{ if(Get-YumThreatDbMissingNote){ return $true } }catch{}
    $at=[datetime]::MinValue; try{ $cs=Get-YumClamAvState; if($cs -and $cs.PSObject.Properties['ThreatDbChecked'] -and $cs.ThreatDbChecked){ $at=[datetime]$cs.ThreatDbChecked } }catch{}
    return (($Now-$at).TotalHours -ge 48)
}
function Invoke-YumClamBackground {
    # 5.19.2 (user: "adapt ClamAV to our program and improve it"), 5.27.8 (user: "it should just be our antivirus"): the
    # background protection runs on YUMRAM's own scanner - no ClamAV:
    #  * YUMRAM's threat database is updated once a day (on by default);
    #  * new files in Downloads are scanned a few seconds after they finish downloading (opt-in). Only files that arrive
    #    while YUMRAM runs are checked;
    #  * USB drives plugged in while YUMRAM runs (opt-in) and a weekly quick scan (opt-in).
    # Called from the window timer; never two jobs at once; nothing runs while the Security page scans.
    try{
        if(((Get-Date)-[datetime]$script:Yum['LastClamBg']).TotalSeconds -lt 10){ return }
        $script:Yum['LastClamBg']=Get-Date
        $bg=$script:Yum['ClamBg']
        if($null -eq $bg){ $bg=@{Ps=$null;Handle=$null;Op='';Seen=@{};Pending=@{};Since=(Get-Date);Files=@()}; $script:Yum['ClamBg']=$bg }
        if($null -ne $bg.Ps){
            if(-not $bg.Handle.IsCompleted){ return }
            $res=$null; try{ $res=$bg.Ps.EndInvoke($bg.Handle) | Select-Object -Last 1 }catch{}; try{ $bg.Ps.Dispose() }catch{}
            $op=$bg.Op; $bg.Ps=$null; $bg.Op=''
            if($op -eq 'update' -and $null -ne $res){ try{ Write-YumLog ([string]$res.Message) }catch{} }
            if($op -eq 'recheck'){
                # 5.28.3: the last scan's finds, checked again with this version's engine.
                try{ $script:Yum.Config['OwnScanRecheckedVersion']=[string]$script:Yum.Config['Version']; if($null -ne $res){ $script:Yum.Config['OwnScanFound']=[int]$res.After }; [void](Save-YumConfig) }catch{}
                if($null -ne $res -and [int]$res.Before -gt [int]$res.After){
                    try{ Write-YumLog ('Last scan re-checked with YUMRAM {0}: {1} of {2} find(s) were false alarms or are gone ({3} left).' -f [string]$script:Yum.Config['Version'],([int]$res.Before-[int]$res.After),[int]$res.Before,[int]$res.After) }catch{}
                    try{ Show-YumToast -Text $(if([int]$res.After -eq 0){'Your last virus scan''s finds were false alarms - nothing to do.'}else{'Your last virus scan was re-checked: {0} find(s) left.' -f [int]$res.After}) }catch{}
                    $sec=$script:Yum.Pages['Security']; if($null -ne $sec -and $null -ne $sec.Window.Tag){ try{ Update-YumClamFoundFromLog -State $sec.Window.Tag; Update-YumClamPanel -State $sec.Window.Tag }catch{} }
                }
            }
            if($op -in 'watch','usb','weekly' -and $null -ne $res){
                $found=@($res.Found)
                if($op -eq 'weekly'){ try{ Save-YumOwnScanState -Files ([int]$res.Files) -Found $found.Count -Rules ([int]$res.Rules) -Hashes ([int]$res.Hashes); Set-YumClamAvState -Values @{LastRealScan=(Get-Date).ToString('o')} }catch{} }
                $what=switch($op){ 'usb'{ [string]$bg['Source'] }; 'weekly'{ 'the weekly quick scan' }; default{ 'a new download' } }
                try{ Write-YumLog ('YUMRAM scanner checked {0} ({1} files): {2}' -f $what,[int]$res.Files,$(if($found.Count){($found | ForEach-Object { $_.Threat+' in '+$_.Path }) -join '; '}else{'clean'})) }catch{}
                if(-not $found.Count -and $op -ne 'watch'){ try{ Show-YumTrayNotice -Title 'YUMRAM - virus scan' -Text (('Nothing found in {0} ({1:N0} files checked).' -f $what,[int]$res.Files)+$($mn=Get-YumThreatDbMissingNote; if($mn){' Not a full check: '+$mn}else{''})) }catch{} }
                if($found.Count){
                    $names=($found | ForEach-Object { [IO.Path]::GetFileName([string]$_.Path) }) -join ', '
                    try{ Show-YumTrayNotice -Title 'YUMRAM found a threat' -Text ('In {0}: {1}. Open Security to move it to quarantine. Do not open it.' -f $what,$names) }catch{}
                    try{ Show-YumToast -Text ('YUMRAM found a threat in {0}' -f $names) }catch{}
                    $sec=$script:Yum.Pages['Security']
                    if($null -ne $sec -and $null -ne $sec.Window.Tag){
                        $st=$sec.Window.Tag
                        $st.ClamFound=@(@($st.ClamFound)+@($found | ForEach-Object { New-YumScanFindRow -Find $_ -Engine 'YUMRAM' }))
                        try{ Update-YumSecurityList -State $st }catch{}
                    }
                    $script:Yum['ClamWatchFound']=@(@($script:Yum['ClamWatchFound'])+$found | Where-Object { $null -ne $_ })
                }
            }
            return
        }
        $sec=$script:Yum.Pages['Security']; if($null -ne $sec -and $null -ne $sec.Window.Tag -and [bool]$sec.Window.Tag['Busy']){ return }
        $start={ param([string]$Op,[scriptblock]$Work,$Arg)
            $ps=[powershell]::Create()
            [void]$ps.AddScript({ param([string]$Root,$Y,[string]$WorkText,$A) try{ [void][YumRamBackground]::Enter() }catch{}; foreach($m in 'Core\TypeCache.ps1','Core\Logging.ps1','Core\Config.ps1','Core\ClamAv.ps1','Core\YumScan.ps1','Core\VirusTotal.ps1'){ . (Join-Path $Root $m) }; $script:Yum=$Y; & ([scriptblock]::Create($WorkText)) $A }.ToString()).AddArgument([string]$script:Yum.Root).AddArgument($script:Yum).AddArgument($Work.ToString()).AddArgument($Arg)
            $bg.Ps=$ps; $bg.Op=$Op; $bg.Handle=$ps.BeginInvoke()
        }
        # 5.27.5: nothing new starts while a game runs; pending downloads stay queued and are checked when the game closes.
        # 5.29.3: except a threat list that is missing or two days old - a game that is always open no longer holds it up.
        $quiet=$false; try{ $quiet=[bool](Test-YumGameQuiet) }catch{}
        if($quiet -and -not (Test-YumThreatListOld)){ return }
        # 1. Daily threat database (YUMRAM's rules and known-malware hashes, a few MB).
        if($script:Yum.Config['ClamAutoUpdate'] -ne $false){
            $cs=Get-YumClamAvState; $checked=[datetime]::MinValue; $try=[datetime]::MinValue
            try{ if($cs -and $cs.PSObject.Properties['ThreatDbChecked'] -and $cs.ThreatDbChecked){ $checked=[datetime]$cs.ThreatDbChecked } }catch{}
            try{ if($cs -and $cs.PSObject.Properties['AutoUpdateTry'] -and $cs.AutoUpdateTry){ $try=[datetime]$cs.AutoUpdateTry } }catch{}
            # 5.28.8 (CEO): with no threat list yet (offline, or a download failed or was refused) it tries again every
            # 30 minutes, so it arrives soon after the PC is back online; otherwise daily, and 6 hours after a failed try.
            $noDb=$false; try{ $noDb=[bool](Get-YumThreatDbMissingNote) }catch{}
            # 5.29.3 (Q-108): also when only the extension list is missing its update.
            if(($noDb -or ((Get-Date)-$checked).TotalHours -ge 24 -or (Get-YumExtListFailedHours) -gt 0) -and ((Get-Date)-$try).TotalHours -ge $(if($noDb){0.5}else{6})){
                Set-YumClamAvState -Values @{AutoUpdateTry=(Get-Date).ToString('o')}
                & $start 'update' { param($a) $r=Update-YumThreatDb; if($r.Success){ Set-YumClamAvState -Values @{ThreatDbChecked=(Get-Date).ToString('o')} }; $r } $null
                return
            }
        }
        if($quiet){ return }
        # 5.28.3: once after an update, the last scan's finds are checked again (they may have been false alarms).
        if(Test-YumLastScanFindsRecheck){ & $start 'recheck' { param($a) Update-YumLastScanFinds } $null; return }
        # 5.25.1: USB drives (opt-in) - a stick plugged in while YUMRAM runs gets its risky files checked.
        if($script:Yum.Config['ClamScanUsb'] -eq $true){
            $drives=@(Get-YumRemovableDrives)
            if($null -eq $bg['UsbSeen']){ $bg.UsbSeen=@{}; foreach($d in $drives){ $bg.UsbSeen[$d.Key]=$true } }   # already plugged in when it started: not checked
            foreach($k in @($bg.UsbSeen.Keys)){ if(@($drives | Where-Object { $_.Key -eq $k }).Count -eq 0){ [void]$bg.UsbSeen.Remove($k) } }   # unplugged: checked again next time
            $new=$drives | Where-Object { -not $bg.UsbSeen.ContainsKey($_.Key) } | Select-Object -First 1
            if($new){
                $bg.UsbSeen[$new.Key]=$true; $bg.Source=('USB drive {0}{1}' -f $new.Root.TrimEnd([char]92),$(if($new.Label){' ('+$new.Label+')'}else{''}))
                try{ Show-YumToast -Text ('YUMRAM is checking {0}…' -f $bg.Source) }catch{}
                $sh=[hashtable]::Synchronized(@{Files=0;Current='';Phase='';Cancel=$false;Kind='Usb';Found=[System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))})
                & $start 'usb' { param($a) $files=@(Get-YumUsbRiskyFiles -Root $a.Root); if(-not $files.Count){ return [pscustomobject]@{Success=$true;Files=0;Found=@()} }; Invoke-YumOwnScan -Targets $files -Shared $a.Shared } @{Root=$new.Root;Shared=$sh}
                return
            }
        }
        # 5.25.1: weekly quick scan (opt-in) - when the last scan is a week old; on mains power, never in a game.
        if($script:Yum.Config['ClamWeeklyScan'] -eq $true){
            $cs=Get-YumClamAvState; $lastTry=[datetime]::MinValue
            $lastReal=[datetime]::MinValue; try{ if($cs -and $cs.PSObject.Properties['LastRealScan']){ $lastReal=[datetime]::Parse([string]$cs.LastRealScan,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind) } }catch{}   # only finished Quick / Full scans count, not folder scans
            try{ if($cs -and $cs.PSObject.Properties['WeeklyTry']){ $lastTry=[datetime]$cs.WeeklyTry } }catch{}
            $onPower=$true; try{ $onPower=([System.Windows.Forms.SystemInformation]::PowerStatus.PowerLineStatus -ne 'Offline') }catch{}
            $gaming=((Get-YumGamePidToProtect -Snapshot $script:Yum.Snapshot) -gt 0)
            if(((Get-Date)-$lastReal).TotalDays -ge 7 -and ((Get-Date)-$lastTry).TotalHours -ge 20 -and $onPower -and -not $gaming){
                Set-YumClamAvState -Values @{WeeklyTry=(Get-Date).ToString('o')}
                $sh=[hashtable]::Synchronized(@{Files=0;Current='';Phase='';Cancel=$false;Kind='Quick';Found=[System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))})
                try{ Show-YumToast -Text 'YUMRAM weekly quick scan started (in the background)' }catch{}
                & $start 'weekly' { param($a) Invoke-YumOwnScan -Targets (Get-YumClamScanTargets -Kind Quick) -Shared $a.Shared -Memory -Whole } @{Shared=$sh}
                return
            }
        }
        # 2. New downloads.
        # 5.28.4 (#11): the real-time file check (Core\Guard.ps1) covers Downloads and more, as files arrive - this older
        # 10-second look at the top of Downloads runs only when that is off and this was switched on.
        if($script:Yum.Config['ClamWatchDownloads'] -ne $true){ return }
        if($script:Yum.Config['GuardEnabled'] -ne $false -and $script:Yum.Config['GuardFiles'] -ne $false){ return }
        $dl=if([string]$script:Yum['ClamWatchFolder']){[string]$script:Yum['ClamWatchFolder']}else{Join-Path $env:USERPROFILE 'Downloads'}; if(-not [IO.Directory]::Exists($dl)){ return }
        $now=Get-Date; $ready=@()
        foreach($f in @([IO.DirectoryInfo]::new($dl).GetFiles())){
            if($f.LastWriteTime -lt $bg.Since -or $f.Length -eq 0 -or $f.Extension -match '^(?i)\.(crdownload|part|partial|download|tmp|opdownload)$'){ continue }
            $k=$f.FullName.ToLowerInvariant(); $sig=('{0}|{1}' -f $f.Length,$f.LastWriteTimeUtc.Ticks)
            if($bg.Seen[$k] -eq $sig){ continue }
            $pd=$bg.Pending[$k]
            if($null -eq $pd -or $pd.Sig -ne $sig){ $bg.Pending[$k]=@{Sig=$sig;At=$now}; continue }
            if(($now-[datetime]$pd.At).TotalSeconds -ge 8){ $ready+=$f.FullName; $bg.Seen[$k]=$sig; [void]$bg.Pending.Remove($k) }   # unchanged for 8 s: finished downloading
        }
        if($ready.Count){
            $bg.Files=$ready
            $sh=[hashtable]::Synchronized(@{Files=0;Current='';Phase='';Cancel=$false;Kind='Watch';Found=[System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))})
            & $start 'watch' { param($a) Invoke-YumOwnScan -Targets $a.Files -Shared $a.Shared } @{Files=[string[]]$ready;Shared=$sh}
        }
    }catch{ try{ Write-YumLogException -Context 'Background virus protection failed' -Exception $_.Exception }catch{} }
}

function Find-YumNewVpnConfigs {
    # WireGuard configs in Downloads newer than -Since that YUMRAM has not added yet (newest first).
    param([datetime]$Since)
    $dl=Join-Path $env:USERPROFILE 'Downloads'; if(-not [IO.Directory]::Exists($dl)){ return @() }
    $have=@(Get-YumWireGuardList | ForEach-Object { [string]$_.Name })
    return @(Get-ChildItem -LiteralPath $dl -Filter *.conf -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -gt $Since -and $_.Length -lt 65536 -and ((Get-YumWireGuardTunnelName -FileName $_.FullName) -notin $have) } | Sort-Object LastWriteTime -Descending)
}

function Add-YumVpnConfigFile {
    # Check a WireGuard config, ask once, add it (one administrator prompt) and connect.
    # 5.28.4 (GitHub #14): -Text is a config YUMRAM made (the free VPN), kept in memory only; -Path then just names it.
    # 5.28.4: -OnResult { param($State,[bool]$Installed) } is called once, whatever happens (used by the free VPN upgrade).
    param([hashtable]$State,[string]$Path,[switch]$NoAsk,[string]$Country,[string]$Text,[scriptblock]$OnResult)
    $ui=$State.Ui
    $State['WgOnResult']=$OnResult
    $tell={ param($st,[bool]$ok) $cb=$st['WgOnResult']; $st['WgOnResult']=$null; if($cb){ try{ & $cb $st $ok }catch{ try{ Write-YumLogException -Context 'VPN add follow-up failed' -Exception $_.Exception }catch{} } } }
    if(-not $PSBoundParameters.ContainsKey('Text')){
        if((New-Object IO.FileInfo $Path).Length -gt 65536){ [void][System.Windows.MessageBox]::Show($script:Yum.Window,'This file is too big to be a WireGuard config.','YUMRAM - VPN',[System.Windows.MessageBoxButton]::OK,[System.Windows.MessageBoxImage]::Warning); return }
        $Text=[IO.File]::ReadAllText($Path)
    }
    $info=ConvertFrom-YumWireGuardConfig -Text $Text
    if(-not $info.Valid){ & $tell $State $false; [void][System.Windows.MessageBox]::Show($script:Yum.Window,("This config cannot be used:`n`n{0}" -f ($info.Problems -join "`n")),'YUMRAM - VPN',[System.Windows.MessageBoxButton]::OK,[System.Windows.MessageBoxImage]::Warning); return }
    $ans=if($NoAsk){ [System.Windows.MessageBoxResult]::OK }else{[System.Windows.MessageBox]::Show($script:Yum.Window,("Add this VPN tunnel?`n`nServer: {0}{1}`nKill switch: {2}`n`nWindows asks for administrator permission once. The config (with its private key) is kept where only administrators can read it, and from then on Connect / Disconnect is one click with no prompt - you never need the file again. It connects right away{3}." -f $info.Endpoint,$(if($info.Provider){" ($($info.Provider))"}else{''}),$(if($info.KillSwitch){'on - if the tunnel drops, programs can''t open new connections around it'}else{'off - only some traffic goes through the tunnel'}),$(if(Test-YumVpnGameRunning){' (a game is running - online games will disconnect)'}else{''})),'YUMRAM - VPN',[System.Windows.MessageBoxButton]::OKCancel,[System.Windows.MessageBoxImage]::Question) }
    if($ans -ne [System.Windows.MessageBoxResult]::OK){ & $tell $State $false; return }
    try{ $add=Start-YumWireGuardAdd -Path $Path -Text $Text }catch{ & $tell $State $false; $ui.Details.Text=('Not added: {0}' -f $(if($_.Exception.Message -match '(?i)cancel'){'Windows'' administrator permission was not given.'}else{ConvertTo-YumPlainError $_})); return }
    # 5.27.7: the country picked in YUMRAM names the tunnel when the file name does not say it.
    if($add -and $Country -and -not (Get-YumVpnConfigCountry -FileName $Path) -and (Get-YumVpnCountryName $Country)){ $add.Label=('{0} - {1}' -f (Get-YumVpnCountryName $Country),$(if($add.Info.Provider){$add.Info.Provider}else{'Proton VPN free'})) }
    $State['WgOnResult']=$null   # 5.29.3 (QA): it goes with this job, so another add or remove meanwhile can't mix them up
    Watch-YumWireGuardJob -State $State -Job $add.Job -Data @{Add=$add;OnResult=$OnResult} -Done { param($st,$res,$d) $p=$d.Add; $cb=$d.OnResult; if($cb){ try{ & $cb $st ([bool]($res -and $res.Ok)) $res }catch{} }; if($res -and $res.Ok){ Add-YumWireGuardListItem -Name $p.Name -Label $p.Label -Info $p.Info
            # The downloaded .conf holds the private key in plain text; offer to delete it (YUMRAM keeps its own protected copy).
            try{ if([IO.File]::Exists([string]$p.Source) -and [string]$p.Source -match '(?i)\\Downloads\\'){ if([System.Windows.MessageBox]::Show($script:Yum.Window,("Delete the downloaded config?`n`n{0}`n`nIt holds your VPN's private key in plain text. YUMRAM keeps its own copy where only administrators can read it; you can always download a new config from your VPN account." -f $p.Source),'YUMRAM - VPN',[System.Windows.MessageBoxButton]::YesNo,[System.Windows.MessageBoxImage]::Question) -eq [System.Windows.MessageBoxResult]::Yes){ Remove-Item -LiteralPath ([string]$p.Source) -Force } } }catch{}
            if([string]$res.State -eq 'NoAnswer'){ 'VPN tunnel added: {0}. The server did not answer yet, so YUMRAM left it switched off (your internet is normal). Press Connect to try again, or add a config for another server.' -f $p.Label }
            else { 'VPN tunnel added and connected: {0}. From now on it is one click to connect or disconnect.' -f $p.Label } } else { 'VPN tunnel not added: '+$(if($res){ @($res.Errors) -join ' ' }else{ 'Windows'' administrator permission was not given.' }) } }
}

#------------------------------------------------------------------ 5.27.7: countries (Core\WireGuard.ps1)
function Select-YumVpnConfigFile {
    # A config just downloaded is offered first (5.27.6); otherwise the file dialog.
    param([hashtable]$State)
    $new=@(Find-YumNewVpnConfigs -Since ((Get-Date).AddDays(-2)))
    if($new.Count -and [System.Windows.MessageBox]::Show($script:Yum.Window,("Use the config you downloaded?`n`n{0}" -f $new[0].Name),'YUMRAM - VPN',[System.Windows.MessageBoxButton]::YesNo,[System.Windows.MessageBoxImage]::Question) -eq [System.Windows.MessageBoxResult]::Yes){ Add-YumVpnConfigFile -State $State -Path $new[0].FullName; return }
    Add-Type -AssemblyName System.Windows.Forms
    $dlg=New-Object System.Windows.Forms.OpenFileDialog; $dlg.Title='Pick a WireGuard config (.conf)'; $dlg.Filter='WireGuard config (*.conf)|*.conf|All files (*.*)|*.*'
    if($dlg.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK){ return }
    Add-YumVpnConfigFile -State $State -Path $dlg.FileName
}

function Invoke-YumVpnConfigWatch {
    # After "Get a free config": the downloaded .conf is offered the moment it lands (window timer, every few seconds).
    $w=$script:Yum['VpnConfigWatch']; if($null -eq $w){ return }
    if((Get-Date) -gt $w.Until){ $script:Yum['VpnConfigWatch']=$null; return }
    if(((Get-Date)-[datetime]$script:Yum['LastVpnConfigWatch']).TotalSeconds -lt 3){ return }
    $script:Yum['LastVpnConfigWatch']=Get-Date
    $new=@(Find-YumNewVpnConfigs -Since $w.Since | Where-Object { ((Get-Date)-$_.LastWriteTime).TotalSeconds -gt 1 })   # finished writing
    if(-not $new.Count){ return }
    $script:Yum['VpnConfigWatch']=$null
    try{ Show-YumMainWindow }catch{}
    Add-YumVpnConfigFile -State $w.State -Path $new[0].FullName -Country ([string]$w['Country'])
}

function Get-YumRealNetworkSig {
    # 5.28.6 (GitHub #38): the network this PC is really on - each adapter that is up, except loopback and VPN tunnels
    # (any brand, YUMRAM's own included, and private networks such as Tailscale): its id, IPv4 addresses and gateways.
    # The tunnel's own adapter used to be part of it, so turning the VPN off looked like a new network and open-Wi-Fi
    # auto-connect turned it straight back on (and a dead server connected and disconnected every 35-40 s).
    # -Adapters (tests): @{Id;Name;Description;Type;Addresses;Gateways}.
    param([object[]]$Adapters=$null)
    if($null -eq $Adapters){
        $Adapters=@(foreach($n in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()){
            if([string]$n.OperationalStatus -ne 'Up'){ continue }
            $ip=$null; try{ $ip=$n.GetIPProperties() }catch{}
            [pscustomobject]@{Id=[string]$n.Id;Name=[string]$n.Name;Description=[string]$n.Description;Type=[string]$n.NetworkInterfaceType
                Addresses=@(if($ip){ $ip.UnicastAddresses | Where-Object { [string]$_.Address.AddressFamily -eq 'InterNetwork' } | ForEach-Object { [string]$_.Address } })
                Gateways=@(if($ip){ $ip.GatewayAddresses | Where-Object { [string]$_.Address.AddressFamily -eq 'InterNetwork' } | ForEach-Object { [string]$_.Address } })}
        })
    }
    $parts=@(foreach($a in @($Adapters)){
        if($null -eq $a -or [string]$a.Type -in 'Loopback','Tunnel'){ continue }
        $t=('{0} {1}' -f $a.Name,$a.Description)
        if((Get-YumVpnAdapterKind -Text $t -Type ([string]$a.Type)) -or $t -match '(?i)\byumram\b'){ continue }
        '{0}={1}/{2}' -f $a.Id,((@($a.Addresses) | Sort-Object) -join ','),((@($a.Gateways) | Sort-Object) -join ',')
    })
    return ((@($parts) | Sort-Object) -join '|')
}

function Get-YumOpenVpnPageState {
    # The VPN page's state when it has been opened, else $null (strict mode: never an unset variable).
    try{ $vp=$script:Yum.Pages['Vpn']; if($vp -and $vp.Window -and $vp.Window.Tag -is [hashtable]){ return $vp.Window.Tag } }catch{}
    return $null
}

function Set-YumVpnAutoHold {
    # 5.28.6 (GitHub #38): open-Wi-Fi auto-connect leaves this network alone - the VPN was turned off here ('off') or its
    # server did not answer ('failed'). It connects by itself again only on another network, or when you switch
    # auto-connect on again.
    param([ValidateSet('off','failed')][string]$Why,[string]$Sig=(Get-YumRealNetworkSig))
    $script:Yum['VpnAutoHold']=@{Sig=$Sig;Why=$Why;At=(Get-Date)}
}

function Clear-YumVpnAutoHold { $script:Yum['VpnAutoHold']=$null; $script:Yum['VpnAutoFail']=$null }

function Test-YumVpnAutoHeld {
    # True while auto-connect must leave this network alone. Records of another network are dropped (it really changed).
    param([string]$Sig)
    foreach($k in 'VpnAutoHold','VpnAutoFail'){ $h=$script:Yum[$k]; if($h -and [string]$h.Sig -ne $Sig){ $script:Yum[$k]=$null } }
    $h=$script:Yum['VpnAutoHold']
    return [bool]($h -and [string]$h.Sig -eq $Sig)
}

function Register-YumVpnAutoFailure {
    # A failed auto-connect backs off: one more try on this network 2 minutes later; a second failure stops it there
    # (held) and is the only one said out loud. Returns @{Count;GiveUp}.
    param([string]$Sig,[datetime]$Now=(Get-Date))
    $f=$script:Yum['VpnAutoFail']
    if($null -eq $f -or [string]$f.Sig -ne $Sig){ $f=@{Sig=$Sig;Count=0;RetryAt=$null} }
    $f.Count=[int]$f.Count+1
    $give=($f.Count -ge 2)
    $f.RetryAt=$(if($give){$null}else{$Now.AddMinutes(2)})
    $script:Yum['VpnAutoFail']=$f
    if($give){ Set-YumVpnAutoHold -Why 'failed' -Sig $Sig }
    return [pscustomobject]@{Count=[int]$f.Count;GiveUp=[bool]$give}
}

function Test-YumVpnAutoRetryDue {
    # The one more try after a failed auto-connect is due (used once).
    param([string]$Sig,[datetime]$Now=(Get-Date))
    $f=$script:Yum['VpnAutoFail']
    if($null -eq $f -or [string]$f.Sig -ne $Sig -or $null -eq $f.RetryAt){ return $false }
    if($Now -lt [datetime]$f.RetryAt){ return $false }
    $f.RetryAt=$null
    return $true
}

function Invoke-YumOpenWifiWatch {
    # 5.19.2: joined an open Wi-Fi (no password) with no VPN connected -> one notice per network. Called from the window
    # timer; cheap: the network details are read only when the network really changes.
    # 5.28.6 (GitHub #38): (1) the network is the real one (Get-YumRealNetworkSig), not the VPN's own adapter; (2) a VPN
    # you turned off - or whose server did not answer twice - stays off on this network (Set-YumVpnAutoHold); (3) all
    # the slow work (netsh, starting the tunnel, waiting for the server: up to about 35 s) runs in the background, the
    # way the VPN page's buttons do since 5.28.5 (Start-YumSecurityJob). It ran on the window's thread and froze YUMRAM.
    try{
        if($script:Yum.Config['OpenWifiWarning'] -eq $false){ return }
        if(((Get-Date)-[datetime]$script:Yum['LastWifiWatch']).TotalSeconds -lt 15){ return }
        $script:Yum['LastWifiWatch']=Get-Date
        if($script:Yum['WifiWatchBusy']){ try{ if(((Get-Date)-[datetime]$script:Yum['WifiWatchBusyAt']).TotalMinutes -lt 2){ return } }catch{ return } }   # the last look is still running
        # 5.27.6: auto-connect waited for a game - once the game is closed, look at this network again.
        if($script:Yum['WifiWatchGameSkip'] -and -not (Test-YumVpnGameRunning)){ $script:Yum['WifiWatchGameSkip']=$false; $script:Yum['WifiWatchSig']='' }
        $sig=Get-YumRealNetworkSig
        $retry=Test-YumVpnAutoRetryDue -Sig $sig
        if($sig -eq [string]$script:Yum['WifiWatchSig'] -and -not $retry){ return }
        # The VPN page is connecting or disconnecting right now: look again next time.
        $pg=Get-YumOpenVpnPageState; if($pg -and $pg['WgConnectingNow']){ return }
        $script:Yum['WifiWatchSig']=$sig
        $auto=(($script:Yum.Config['VpnAutoConnectOpenWifi'] -ne $false) -and -not (Test-YumVpnAutoHeld -Sig $sig))
        $held=$false; if($auto -and (Test-YumVpnGameRunning)){ $auto=$false; $held=$true; $script:Yum['WifiWatchGameSkip']=$true }
        $script:Yum['WifiWatchBusy']=$true; $script:Yum['WifiWatchBusyAt']=Get-Date
        Start-YumSecurityJob -State @{Jobs=0;Sig=$sig} -Quiet -Argument ([pscustomobject]@{Auto=[bool]$auto;Held=$held}) -Work { param($a)
            $pl=Get-YumNetworkPlace
            $o=[pscustomobject]@{Place=$pl;VpnUp=$false;Part=$false;Game=$false;Tried=$false;Tunnel=$null;Ok=$false;Off=$false;NoFull='';NoFullLabel=''}
            if(-not $pl.Open){ return $o }
            # 5.29.3 (Q-109): a VPN that doesn't carry websites (work, school) is no protection here. It stays as it is - no second
            # VPN is started on top of it - but you are told.
            if(@(Get-YumVpnTunnels).Count){ if((Get-YumVpnWebReach) -in 'Part','None'){ $o.Part=$true }else{ $o.VpnUp=$true }; return $o }
            # 5.29.3 (Q-107): a game holds the VPN back - you are told, when there is a VPN that would have connected.
            # 5.29.3 (line 251): only a VPN that carries all traffic connects by itself. If there is none, nothing is connected
            # and the notice says why.
            $pick=Get-YumVpnAutoChoice -Tunnels @(Get-YumWireGuardTunnels | Where-Object { $_.Installed })
            $own={ $null -ne $pick.Tunnel }
            if($a.Held){ $o.Game=[bool](& $own) }
            if(-not $a.Auto){ return $o }
            if($null -eq $pick.Tunnel -and $pick.Why){ $o.NoFull=[string]$pick.Why; $o.NoFullLabel=[string]$pick.Label; return $o }
            # 5.27.5: connect your own tunnel by itself (no prompt). It counts only once traffic flows; a server that never
            # answers is switched off again so the kill switch does not leave you without internet.
            $t=Invoke-YumWireGuardAutoConnect
            if($null -eq $t){ if(Test-YumVpnGameRunning){ $o.Game=[bool](& $own) }; return $o }   # a game that was started just now
            $o.Tried=$true; $o.Tunnel=[pscustomobject]@{Name=[string]$t.Name;Label=[string]$t.Label;Old=''}
            $o.Ok=[bool](Wait-YumWireGuardTraffic -Seconds 30 -Name ([string]$t.Name))
            if(-not $o.Ok){ $o.Off=[bool](Set-YumWireGuardTunnelState -Name ([string]$t.Name) -Connect $false) }
            else{ $o.Tunnel.Old=[string](Get-YumVpnOldEngineText -Tunnel $t) }   # 5.29.3 (Q-127)
            return $o
        } -Done { param($st,$res) Complete-YumOpenWifiWatch -Sig ([string]$st.Sig) -Result (@($res | Where-Object { $_ -and $_.PSObject.Properties['Tried'] }) | Select-Object -Last 1) }
    }catch{ $script:Yum['WifiWatchBusy']=$false; try{ Write-YumLogException -Context 'Open Wi-Fi watch failed' -Exception $_.Exception }catch{} }
}

function Complete-YumOpenWifiWatch {
    # 5.28.6 (GitHub #38): the background look is done (window thread) - say what happened, once.
    # 5.28.9 (QA/CEO, MUST): the Wi-Fi's name is shown to you (notice, toast) but never written to YUMRAM.log - the
    # log says "an open Wi-Fi network". Tests\Release513Test.ps1.
    param([string]$Sig,$Result)
    $script:Yum['WifiWatchBusy']=$false
    # Another network: said again when you are back. A Wi-Fi that only drops for a moment: again after 10 minutes at the earliest (QA).
    if(-not $Sig){ $script:Yum['WifiGameDropped']=$true }elseif([string]$script:Yum['WifiGameSaid'] -ne $Sig){ $script:Yum['WifiGameSaid']='' }
    if($null -eq $Result -or $null -eq $Result.Place -or -not $Result.Place.Open -or $Result.VpnUp){ return }
    $wifi=[string]$Result.Place.Name
    $named=('Open Wi-Fi "{0}"' -f $wifi)
    if($Result.Tried){
        $label=[string]$Result.Tunnel.Label; $m=''
        if($Result.Ok){
            $script:Yum['VpnAutoFail']=$null
            $m=('Open Wi-Fi "{0}" - YUMRAM connected your VPN ({1}).' -f $wifi,$label)
            # 5.29.3 (Q-127): connected by itself on an old VPN part (nobody was there for Windows' question): said here.
            $oldPart=$(if($Result.Tunnel.PSObject.Properties['Old']){ [string]$Result.Tunnel.Old }else{ '' })
            try{ Show-YumTrayNotice -Title 'YUMRAM - VPN connected' -Text ($m+$(if($oldPart){' YUMRAM''s VPN part needs an update. Click here to see what to do.'}else{''})) -Warning:([bool]$oldPart) -OnClick $(if($oldPart){'vpn'}else{''}) }catch{}; try{ Show-YumToast -Text ('Open Wi-Fi - VPN connected ({0})' -f $label) }catch{}
        } else {
            $f=Register-YumVpnAutoFailure -Sig $Sig
            if($f.GiveUp -or -not $Result.Off){
                # Said once: after this, no more tries and no more notices on this network.
                if(-not $Result.Off){ Set-YumVpnAutoHold -Why 'failed' -Sig $Sig }
                $m=$(if($Result.Off){ 'Open Wi-Fi "{0}": your VPN server ({1}) did not answer, so YUMRAM stopped trying on this Wi-Fi. Press Connect on the VPN page to try again - and avoid signing in anywhere until the VPN is on.' -f $wifi,$label }else{ 'Open Wi-Fi "{0}": your VPN server ({1}) did not answer and YUMRAM could not turn it off. Open the VPN page and press Turn off VPN to get your internet back.' -f $wifi,$label })
                try{ Show-YumTrayNotice -Title 'YUMRAM - VPN did not connect' -Text $m -Warning -OnClick 'vpn' }catch{}; try{ Show-YumToast -Text 'Open Wi-Fi - VPN server not answering' -Kind Warn -Seconds 6 }catch{}
            } else {
                $m=('Open Wi-Fi "{0}": your VPN server ({1}) did not answer, so YUMRAM turned it off again. It tries once more in 2 minutes.' -f $wifi,$label)
            }
        }
        try{ Write-YumLog ('An open Wi-Fi network'+$m.Substring($named.Length)) }catch{}
        try{ $pg=Get-YumOpenVpnPageState; if($pg -and $pg['Ui']){ Update-YumWireGuardRows -State $pg } }catch{}
        return
    }
    if($Result.PSObject.Properties['Game'] -and [bool]$Result.Game){
        # 5.29.3 (Q-107): said each time you join, not once per Wi-Fi name: with a small game open all day the VPN stayed off all
        # day on a Wi-Fi YUMRAM had warned about before, and nobody knew.
        $script:Yum['WifiWatchGameSkip']=$true
        if([string]$script:Yum['WifiGameSaid'] -eq $Sig -and (-not $script:Yum['WifiGameDropped'] -or ([datetime]::UtcNow-[datetime]$script:Yum['WifiGameSaidAt']).TotalMinutes -lt 10)){ return }
        $script:Yum['WifiGameSaid']=$Sig; $script:Yum['WifiGameSaidAt']=[datetime]::UtcNow; $script:Yum['WifiGameDropped']=$false
        try{ Show-YumTrayNotice -Title 'YUMRAM - open Wi-Fi' -Text ('"{0}" is an open Wi-Fi (no password) and your VPN is not on yet: a game is open, and switching the VPN could drop an online game. YUMRAM connects it when the game is closed. Click to open the VPN page if you want it on now.' -f $wifi) -Warning -OnClick 'vpn' }catch{}
        try{ Show-YumToast -Text ('Open Wi-Fi "{0}" - your VPN waits until the game is closed' -f $wifi) -Kind Warn -Seconds 6 }catch{}
        try{ Write-YumLog 'This PC joined an open Wi-Fi network (no password). A game is open, so the VPN waits until it is closed.' }catch{}
        return
    }
    # Not connected by YUMRAM (auto-connect off or held here, no tunnel): one notice per Wi-Fi name.
    $vs=Get-YumVpnState; $warned=@($vs.WarnedWifi | Where-Object { $_ })
    if($warned -contains $wifi){ return }
    Save-YumVpnState -State ([pscustomobject]@{HomeOrgs=@($vs.HomeOrgs);HomeDns=@($vs.HomeDns);WarnedWifi=@(@($warned)+@($wifi) | Select-Object -Last 50)})
    $msg=('"{0}" is an open Wi-Fi (no password) and no VPN is on. Anyone nearby can read what is not encrypted - connect your VPN first.' -f $wifi)
    if($Result.PSObject.Properties['Part'] -and [bool]$Result.Part){ $msg=('"{0}" is an open Wi-Fi (no password), and the VPN that is on does not carry all of your traffic. Anyone nearby can read what is not encrypted. {1}' -f $wifi,$script:YumOtherVpnNote) }   # 5.29.3 (Q-109)
    # 5.29.3 (line 251): nothing was connected because no VPN here carries all traffic: the notice says so.
    $noFull=''; try{ if($Result.PSObject.Properties['NoFull'] -and [string]$Result.NoFull){ $noFull=Get-YumOpenWifiNoFullText -Wifi $wifi -Why ([string]$Result.NoFull) -Label ([string]$Result.NoFullLabel) } }catch{}
    try{ Show-YumTrayNotice -Title 'YUMRAM - open Wi-Fi' -Text $(if($noFull){$noFull}else{$msg+' Click to open the VPN page, then press Connect.'}) -Warning -OnClick 'vpn' }catch{}   # 5.28.9 (TODO 170): opens the VPN page
    try{ Show-YumToast -Text ('Open Wi-Fi "{0}" - turn on your VPN' -f $wifi) }catch{}
    try{ Write-YumLog ("Warned: this PC joined an open Wi-Fi network (no password) with "+$(if($Result.PSObject.Properties['Part'] -and [bool]$Result.Part){'a VPN on that does not carry all traffic.'}elseif($noFull){ if([string]$Result.NoFull -eq 'Unknown'){'no VPN on. YUMRAM could not tell whether the VPN here carries all traffic, so it did not connect it by itself.'}else{'no VPN on. The VPN here carries only part of the traffic, so YUMRAM did not connect it by itself.'} }else{'no VPN on.'})) }catch{}
}

# ------------------------------------------------------------------ 5.27.5: YUMRAM Guard
function ConvertTo-YumGuardRows {
    $rows=@()
    $on=($script:Yum.Config['GuardEnabled'] -ne $false)
    $n=0; try{ $n=[int]$script:Yum['GuardChecked'] }catch{}
    $nf=0; try{ $fg=$script:Yum['FileGuard']; if($fg){ $nf=[int]$fg.Checked } }catch{}
    $adv='Guard works in two ways. New files: programs, scripts, installers, disk images and archives that land in Downloads, on the desktop, in temporary folders, the Public folder or the Startup folders are checked with YUMRAM''s full scanner the moment they finish writing - before you open them. Known malware (an exact fingerprint match) goes straight to quarantine, where you can put it back; anything else the scanner finds is shown here with a Quarantine button. Programs: Guard flags a program within about 3 seconds when it is not signed by its maker and runs from a place malware drops itself, pretends to be a document (invoice.pdf.exe), or matches a known malware sample. Signed programs and anything in Program Files are skipped, and it stays quiet while you play.'+"`n`n"+'Honest note: blocking a program at the very moment Windows starts it needs a driver that only antivirus makers in Microsoft''s programme get, so keep Microsoft Defender (or your antivirus) on. Nothing leaves this PC.'
    # 5.29.3 (Q-021): what is really running, not only what is switched on.
    $rt=Get-YumRealtimeState
    $state=switch($rt){ 'On'{'Good'} 'ProgramsOnly'{'Good'} 'Off'{'Info'} 'Starting'{'Info'} default{'Warning'} }
    $what=switch($rt){
        'On'           { 'On: new files are checked as they arrive and programs as they start ({0:N0} files and {1:N0} programs checked since YUMRAM started).' -f $nf,$n }
        'ProgramsOnly' { 'On for programs: they are checked as they start ({0:N0} checked since YUMRAM started). New files are not checked as they arrive - that part is switched off.' -f $n }
        'Off'          { 'Off: new files and starting programs are not checked.' }
        default        { Get-YumRealtimeStateText -State $rt }
    }
    if($rt -in 'On','ProgramsOnly' -and (Test-YumGameQuiet)){ $what+=' A game is running: files and programs that arrive now are checked once it closes, once nobody has played it for 15 minutes, or after an hour of play.' }
    if($rt -in 'Stopped','FilesStopped'){ $rows+=New-YumSecurityRow 'Protection' 'YUMRAM Guard' $state $what $adv 'restartapp' 'Restart YUMRAM' }
    else { $rows+=New-YumSecurityRow 'Protection' 'YUMRAM Guard' $state $what $adv 'guardtoggle' $(if($on){'Turn Guard off'}else{'Turn Guard on'}) }
    # 5.27.7 (user: the list looked unprofessional with many alerts): the same file started again is one line, and only
    # the newest 5 files are listed - older alerts fold into one line you can dismiss (files are never touched by that).
    $alerts=@(Get-YumGuardAlerts | Sort-Object @{Expression={ try{ [datetime]$_.Time }catch{ [datetime]::MinValue } }} -Descending)
    $groups=@($alerts | Group-Object { ([string]$_.Path).ToLowerInvariant() })
    $older=@()
    foreach($grp in $groups){
        if(@($rows).Count -gt 5){ $older+=@($grp.Group); continue }
        $a=$grp.Group[0] | Select-Object *
        $a | Add-Member -NotePropertyName AllIds -NotePropertyValue @($grp.Group | ForEach-Object { [string]$_.Id }) -Force
        # 5.28.4 (#11): ProcessId 0 = found by the real-time file check when the file arrived (not started).
        $isFile=([int]$a.ProcessId -le 0)
        $running=$false; if(-not $isFile){ try{ $pp=[Diagnostics.Process]::GetProcessById([int]$a.ProcessId); $running=-not $pp.HasExited; $pp.Dispose() }catch{} }
        $text=('{5} {0:t}{4}: {1}{2}. {3}' -f [datetime]$a.Time,$a.Why,$(if($a.Source){' - downloaded from '+$a.Source}else{''}),$(if($isFile){'Checked before it was opened.'}elseif($running){'Still running.'}else{'Not running now.'}),$(if($grp.Count -gt 1){' ({0} times)' -f $grp.Count}else{''}),$(if($isFile){'New file'}else{'Started'}))
        # 5.28.5 (user feedback: "a little confusing"): the question first, both answers are buttons on the card.
        $advice='Did you start this yourself? If not, or you are not sure: Quarantine (you can put it back later). If it is yours: It''s mine - Guard will not ask about this file again.'+"`n"+('File: {0}' -f $a.Path)
        $rows+=New-YumSecurityRow 'Threat check' ('Guard: {0}' -f $a.Name) $(if($a.Severity -eq 'High'){'Bad'}else{'Warning'}) $text $advice 'guardstop' $(if($running){'Stop it and quarantine'}else{'Quarantine the file'}) $a
    }
    if($older.Count){
        $names=@($older | ForEach-Object { [string]$_.Name } | Select-Object -Unique)
        $rows+=New-YumSecurityRow 'Threat check' ('Guard: {0} older alert{1}' -f $older.Count,$(if($older.Count -eq 1){''}else{'s'})) 'Info' ((@($names | Select-Object -First 6) -join ', ')+$(if($names.Count -gt 6){' and {0} more' -f ($names.Count-6)}else{''})) 'Older Guard alerts, folded so the list stays readable. Look at the newest ones above first. Dismissing only tidies the list - no file is stopped, moved or deleted, and Guard still checks these files if they start again.' 'guarddismiss' 'Dismiss older alerts' ([pscustomobject]@{Ids=@($older | ForEach-Object { [string]$_.Id })})
    }
    return $rows
}

function Remove-YumGuardAlertRow {
    # A Guard line can stand for several alerts of the same file (5.27.7): clear them all.
    param($Alert)
    $ids=@([string]$Alert.Id); if($Alert.PSObject.Properties['AllIds']){ $ids+=@($Alert.AllIds) }
    foreach($id in @($ids | Where-Object { $_ } | Select-Object -Unique)){ Remove-YumGuardAlert -Id $id }
}

function Invoke-YumGuardNotify {
    # Window timer: one notice per new Guard alert (the controller worker finds them).
    try{
        foreach($a in @(Get-YumGuardAlerts | Where-Object { -not $_.Shown })){
            $a.Shown=$true
            $msg=$(if([int]$a.ProcessId -le 0){ '{0} just arrived: {1}. Don''t open it - open Security to quarantine it or say it is yours.' -f $a.Name,$a.Why }else{ '{0} just started: {1}. Open Security to stop it or say it is yours.' -f $a.Name,$a.Why })
            try{ Show-YumTrayNotice -Title 'YUMRAM Guard' -Text $msg }catch{}
            try{ Show-YumToast -Text ('Guard: {0} looks suspicious - see Security' -f $a.Name) -Kind Warn -Seconds 6 }catch{}
            try{ $st=$script:YumSecurityState; if($null -ne $st -and $null -ne $st['Ui']){ $st.Guard=@(ConvertTo-YumGuardRows); Update-YumSecurityList -State $st } }catch{}
        }
        # 5.28.4 (#11): known malware the real-time file check already moved to quarantine.
        foreach($q in @($script:Yum.GuardNotices.ToArray() | Where-Object { -not $_.Shown })){
            $q.Shown=$true
            $msg=('{0} is known malware ({1}). YUMRAM moved it to quarantine before it was opened - you can put it back from Security if you are sure it is safe.' -f $q.Name,$q.Threat)
            try{ Show-YumTrayNotice -Title 'YUMRAM Guard' -Text $msg }catch{}
            try{ Show-YumToast -Text ('Guard: {0} moved to quarantine' -f $q.Name) -Kind Warn -Seconds 6 }catch{}
            try{ $st=$script:YumSecurityState; if($null -ne $st -and $null -ne $st['Ui']){ $st.Guard=@(ConvertTo-YumGuardRows); $st.Quarantine=@(ConvertTo-YumQuarantineRows); Update-YumSecurityList -State $st } }catch{}
        }
        while($script:Yum.GuardNotices.Count -gt 20){ $script:Yum.GuardNotices.RemoveAt(0) }
    }catch{}
}

function Start-YumDefenderJob {
    # Runs a Defender change as administrator, then reads the settings back to see what really changed.
    param([hashtable]$State,[object[]]$Entries,[object[]]$Undo,[switch]$IsUndo,[string[]]$Names)
    $ui=$State.Ui
    try{ $job=Start-YumDefenderChange -Entries $Entries }catch{ $ui.Details.Text='Not changed: Windows'' administrator permission was not given.'; return }
    $ui.Details.Text='Waiting for Windows'' permission…'
    $State.DefJob=@{Job=$job;Undo=@($Undo);IsUndo=[bool]$IsUndo;Want=@($Entries)}
    $tm=New-Object System.Windows.Threading.DispatcherTimer; $tm.Interval=[TimeSpan]::FromMilliseconds(500); $tm.Tag=$State
    $tm.Add_Tick({param($s,$e) $st=$s.Tag; $j=$st.DefJob; if(-not $j.Job.Proc.HasExited){ return }; $s.Stop()
        $res=$null; try{ $res=Get-Content -LiteralPath $j.Job.ResultFile -Raw | ConvertFrom-Json; Remove-Item -LiteralPath $j.Job.ResultFile -Force -ErrorAction SilentlyContinue }catch{}
        $status=Get-YumDefenderBoostStatus
        if($null -eq $res){ $msg='Not changed: Windows'' administrator permission was not given.' }
        elseif($j.IsUndo){
            # 5.28.8 (QA): judged by what Defender reads back, not by the helper finishing - a refused write (Tamper
            # Protection, a policy) keeps its entry so the line stays and Undo can be tried again.
            $left=@(Get-YumDefenderUndoLeft -Entries @($j.Want) -Status $status)
            $back=@($j.Want).Count-$left.Count
            Clear-YumDefenderUndo; if($left.Count){ Save-YumDefenderUndo -Entries $left }
            $tamper=$null; if($left.Count -and $null -ne $status){ try{ $tamper=[bool](Get-MpComputerStatus -ErrorAction Stop).IsTamperProtected }catch{} }
            $msg=Get-YumDefenderUndoMessage -Back $back -Left $left -Readable ($null -ne $status) -Tamper $tamper -Status $status
            try{ if($res.PSObject.Properties['Errors'] -and @($res.Errors).Count){ Write-YumLog ('Defender undo errors: {0}' -f (@($res.Errors) -join ' | ')) } }catch{}
        } else {
            # Keep what you had (for Undo) only for settings that really changed.
            $changed=@($j.Undo | Where-Object { $k=[string]$_.Key; $it=@($status.Items | Where-Object { $_.Key -eq $k }) | Select-Object -First 1; $it -and $it.On })
            if($changed.Count){ Save-YumDefenderUndo -Entries $changed }
            $kept=@($j.Want).Count-$changed.Count
            $msg=if($kept -le 0){ 'Defender boost is on: {0} of {1} extra protections on.' -f $status.On,$status.Total }else{ 'Defender boost: {0} turned on; Windows kept {1} as they were (Tamper Protection or a policy manages them).' -f $changed.Count,$kept }
        }
        try{ Write-YumLog ('Defender: {0}' -f $msg) }catch{}
        $st.Ui.Details.Text=$msg; $st.Message=$msg; try{ Show-YumToast -Text $msg }catch{}
        Start-YumSecurityLoad -State $st
    })
    $tm.Start()
}

# ------------------------------------------------------------------ 5.27.5: WireGuard VPN tunnels
function Update-YumWireGuardRows {
    param([hashtable]$State)
    Start-YumSecurityJob -State $State -Work { param($a) @(New-YumWireGuardRows) } -Done { param($st,$res) $st.Wg=@($res | Where-Object { $null -ne $_ }); Update-YumSecurityList -State $st; Update-YumSecurityExplanation -State $st }
}

function Show-YumVpnLeftBlockNotice {
    # 5.29.3 (Q-048): someone whose websites don't load would not look on the VPN page of a program they have just installed.
    if(-not $script:Yum['VpnLeftBlock']){ return }
    try{ Show-YumTrayNotice -Title 'Websites may not load' -Text 'An earlier YUMRAM VPN left its internet block on. Click here, then press Remove the block.' -Warning -OnClick 'vpn' }catch{}
    try{ Show-YumToast -Text 'An earlier YUMRAM VPN left its internet block on, so websites may not load. Open the VPN page and press Remove the block.' -Kind 'Warn' -Seconds 12 }catch{}
    try{ $pg=$script:Yum.Pages['Vpn']; if($pg -and $pg.Window.Tag){ Update-YumWireGuardRows -State $pg.Window.Tag } }catch{}
}

function Start-YumVpnRemoval {
    # Removes a tunnel, or the internet block one left behind, as administrator (one Windows prompt). The engine this YUMRAM
    # ships goes along, for a PC where the installed one is gone.
    param([hashtable]$State,$Tunnel)
    $par=@{Name=[string]$Tunnel.Name;Exe=[string](Find-YumWireGuard)}
    try{ $ef=Join-Path ([string]$script:Yum.Root) 'Core\YumTunnel.exe'; if([IO.File]::Exists($ef)){ $h=(Get-FileHash -LiteralPath $ef -Algorithm SHA256).Hash; $par['EngineFile']=$ef; $par['EngineHash']=$h } }catch{}
    try{ $job=Start-YumVpnAdmin -Action Remove -Parameters $par }catch{ $State.Ui.Details.Text='Not removed: Windows'' administrator permission was not given.'; return }
    Watch-YumWireGuardJob -State $State -Job $job -Data $Tunnel -Done { param($st,$res,$d) Complete-YumVpnRemoval -State $st -Tunnel $d -Result $res }
}

function Complete-YumVpnRemoval {
    # 5.29.3 (Q-048): what the administrator step really did. It used to say "removed" whatever the step reported. A tunnel whose
    # internet block (kill switch) stayed was gone from the list then, and nothing in YUMRAM looked for that block again.
    param([hashtable]$State,$Tunnel,$Result)
    if($null -eq $Result){ return 'Not removed: Windows'' administrator permission was not given.' }
    $why=(@($Result.Errors | Where-Object { $_ }) -join ' ')
    if($Result.PSObject.Properties['NotRun']){ return ('Not removed: '+$why) }
    $n=[string]$Tunnel.Name
    if(Test-YumVpnServiceThere -Name $n){ return ('Not removed: the tunnel is still on this PC. '+$(if($why){$why}else{'Restart the PC and try again.'})).Trim() }   # it stays in the list
    if(Test-YumTunnelSessionMarker -Name $n){
        # The block is still there. The unblock service removes it (no prompt, up to about 25 s, so not on the window's thread).
        Start-YumSecurityJob -State $State -Quiet -Argument $Tunnel -Work { param($a) [void](Invoke-YumVpnUnblockStopped); [pscustomobject]@{Still=[bool](Test-YumTunnelSessionMarker -Name ([string]$a.Name));Tunnel=$a} } -Done { param($st,$res)
            $r=$res | Where-Object { $_ -and $_.PSObject.Properties['Still'] } | Select-Object -Last 1
            $m=Complete-YumVpnBlockRemoval -Tunnel $(if($r){$r.Tunnel}) -Still ([bool]($null -eq $r -or $r.Still))
            try{ Write-YumLog ('VPN: {0}' -f $m) }catch{}; $st.Ui.Details.Text=$m; try{ Show-YumToast -Text $m }catch{}
            Update-YumWireGuardRows -State $st
        }
        return 'VPN tunnel removed. Removing its internet block too...'
    }
    Remove-YumVpnListEntry -Tunnel $Tunnel
    if($why){ return ('VPN tunnel removed, but not everything went well: '+$why) }
    return 'VPN tunnel removed.'
}

function Complete-YumVpnBlockRemoval {
    # -Still: the block could not be removed. The tunnel stays in the list then, with the button Remove the block; YUMRAM also
    # tries by itself after the next Windows start (Invoke-YumVpnBootCleanupFallback).
    param($Tunnel,[bool]$Still)
    if($Still){ return 'The tunnel is removed, but its internet block is still there, so websites may not load. Press Remove the block on this tunnel''s line. If that doesn''t help, restart the PC and open YUMRAM.' }
    Remove-YumVpnListEntry -Tunnel $Tunnel
    return 'VPN tunnel and its internet block removed.'
}

function Remove-YumVpnListEntry {
    param($Tunnel)
    Remove-YumWireGuardListItem -Name ([string]$Tunnel.Name); if(Test-YumWarpTunnel $Tunnel){ Remove-YumWarpRegistration }
}

function Test-YumVpnServiceThere {
    # Is one of the two engines' services for this tunnel still on the PC?
    param([string]$Name)
    foreach($s in ('YumTunnel$'+$Name),('WireGuardTunnel$'+$Name)){ try{ if(Get-Service -Name $s -ErrorAction Stop){ return $true } }catch{} }
    return $false
}

function Watch-YumWireGuardJob {
    # Waits for an administrator script (add / remove a tunnel); $Done gets the result and returns the message.
    # -Data: what the job is about. 5.29.3 (Q-048, QA): it travels with the job. It was kept in one place for the whole page, so a
    # second add or remove within about 25 seconds got the first one's result, and the wrong tunnel left the list.
    param([hashtable]$State,$Job,[scriptblock]$Done,$Data=$null)
    $State.Ui.Details.Text='Waiting for Windows'' permission…'
    $State.Jobs=[int]$State['Jobs']+1
    $tm=New-Object System.Windows.Threading.DispatcherTimer; $tm.Interval=[TimeSpan]::FromMilliseconds(500); $tm.Tag=@{State=$State;Job=$Job;Done=$Done;Data=$Data}
    $tm.Add_Tick({param($s,$e) $j=$s.Tag; $st=$j.State; if(-not $j.Job.Proc.HasExited){ return }; $s.Stop(); $st.Jobs=[math]::Max(0,[int]$st['Jobs']-1)
        # 5.28.4 (#14): the helper's report (in the admin-only status folder; it tidies those itself), and the sealed
        # settings are deleted here, by this account - never by the administrator helper.
        $res=Read-YumVpnAdminResult -Job $j.Job; Remove-YumVpnStaging -Job $j.Job
        $msg=''; try{ $msg=[string](& $j.Done $st $res $j.Data | Select-Object -Last 1) }catch{ $msg=(ConvertTo-YumPlainError $_) }
        try{ Write-YumLog ('VPN: {0}' -f $msg) }catch{}
        $st.Ui.Details.Text=$msg; try{ Show-YumToast -Text $msg }catch{}
        Update-YumWireGuardRows -State $st
    })
    $tm.Start()
}

# ------------------------------------------------------------------ ClamAV operations (one at a time)
function Start-YumClamOperation {
    # Runs $Work in a background runspace with $Shared (synchronized) for live progress; $Tick draws progress
    # every 400 ms; $Done gets the result. While it runs the page is Busy (shared bar, sidebar dot).
    param([hashtable]$State,[string]$Op,[scriptblock]$Work,$Argument,[scriptblock]$Tick,[scriptblock]$Done,$Shared)
    if([bool]$State['Busy']){ return }
    $State.Busy=$true; $State.ClamOp=$Op; $State.Message=''; $State.ClamShared=$Shared
    if($Shared.ContainsKey('Total') -and $Shared.ContainsKey('Done')){ $State.Progress=$Shared }else{ $State.Progress=$null }
    $ui=$State.Ui; $ui.ClamBar.Visibility='Visible'; $ui.ClamBar.IsIndeterminate=$true
    Update-YumClamPanel -State $State
    $ps=[powershell]::Create()
    [void]$ps.AddScript({
        param([string]$Root,$Y,[string]$WorkText,$Arg,$S) try{ [void][YumRamBackground]::Enter() }catch{};
        foreach($m in 'Core\TypeCache.ps1','Core\Logging.ps1','Core\Config.ps1','Core\ClamAv.ps1','Core\YumScan.ps1','Core\VirusTotal.ps1'){ . (Join-Path $Root $m) }   # 5.27.6: + YUMRAM's own engine
        $script:Yum=$Y
        & ([scriptblock]::Create($WorkText)) $Arg $S
    }.ToString()).AddArgument([string]$script:Yum.Root).AddArgument($script:Yum).AddArgument($Work.ToString()).AddArgument($Argument).AddArgument($Shared)
    $h=$ps.BeginInvoke()
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(400); $t.Tag=@{State=$State;Ps=$ps;Handle=$h;Tick=$Tick;Done=$Done;Shared=$Shared}
    $t.Add_Tick({param($s,$e)
        $c=$s.Tag; $st=$c.State
        if(-not $c.Handle.IsCompleted){ try{ & $c.Tick $st $c.Shared }catch{}; return }
        $s.Stop()
        $res=$null; try{ $res=$c.Ps.EndInvoke($c.Handle) | Select-Object -Last 1; if($null -eq $res){ $res=[pscustomobject]@{Success=$false;Message='it stopped without an answer.';Found=@();Files=0;Log=''} } }catch{ $res=[pscustomobject]@{Success=$false;Message=(ConvertTo-YumPlainError $_);Found=@();Files=0;Log=''} }
        try{ $c.Ps.Dispose() }catch{}
        $st.Busy=$false; $st.ClamOp=''; $st.Progress=$null
        try{ & $c.Done $st $res }catch{ try{Write-YumLogException -Context 'ClamAV page update failed' -Exception $_.Exception}catch{} }
        Update-YumClamPanel -State $st
    })
    $t.Start()
}

function Start-YumClamDbUpdate {
    param([hashtable]$State)
    $sh=[hashtable]::Synchronized(@{Step='Updating YUMRAM''s threat database…';Cancel=$false})
    Start-YumClamOperation -State $State -Op 'update' -Shared $sh -Work { param($a,$S) $r=Update-YumThreatDb; if($r.Success){ Set-YumClamAvState -Values @{ThreatDbChecked=(Get-Date).ToString('o')} }; $r } -Tick { param($st,$S) $st.Ui.ClamStatus.Text=[string]$S.Step; $st.Ui.Details.Text=[string]$S.Step } -Done { param($st,$r) $st.Message=('Virus list: {0}' -f $r.Message); $st.Ui.Details.Text=$st.Message }
}

function Get-YumEarlierFindRows {
    # 5.29.3 (line 203): the rows listed before a scan that stay after it: none after a Quick or Full scan that ran to its end,
    # otherwise all that are still there and were not found again.
    param($Result,[object[]]$Rows=@(),[object[]]$Earlier=@())
    if($Result.PSObject.Properties['Whole'] -and $Result.Whole){ return }
    $again=@($Rows | Where-Object { $_ } | ForEach-Object { [string]$_.Data.Path })
    foreach($x in @($Earlier | Where-Object { $_ })){
        $p=[string]$x.Data.Path; if($again -contains $p){ continue }
        $h=Get-YumScanFindHost -Path $p
        if(($x.Data.PSObject.Properties['Layer'] -and [string]$x.Data.Layer -eq 'memory') -or ($h -and [IO.File]::Exists($h))){ $x }
    }
}

function Start-YumClamScanRun {
    param([hashtable]$State,[ValidateSet('Quick','Full','Folder')][string]$Kind,[string]$Folder)
    # 5.28.4: one scan at a time - starting another used to relabel the running scan and clear its finds.
    if([bool]$State['Busy']){ try{ $State.Ui.Details.Text='A scan is still running. Wait for it to finish, or press Stop first.' }catch{}; return }
    # 5.27.8: a Quick scan finds its targets in the background (running programs, scheduled tasks and services take ~1 s).
    # 5.28.4: @( ), not $( ) - $( ) turned a single target into plain text and strict mode stopped every Quick scan,
    # one-folder scan and one-drive Full scan at .Count (broken since 5.27.8).
    $targets=@(if($Kind -eq 'Quick'){ 'Quick' }else{ Get-YumClamScanTargets -Kind $Kind -Folder $Folder })
    if(-not $targets.Count){ $State.Ui.Details.Text='Nothing to scan.'; return }
    $sh=[hashtable]::Synchronized(@{Files=0;Current='';Phase='Starting…';Cancel=$false;Kind=$Kind;Found=[System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))})
    $State['EarlierFound']=@($State.ClamFound); $State.ClamFound=@()
    $label=switch($Kind){'Quick'{'Quick scan'};'Full'{'Full scan'};default{'Scan of '+$Folder}}
    $State.ClamLabel=$label
    $State.ScanEngineName='YUMRAM'
    $work={ param($a,$S) if($S.Kind -eq 'Quick'){ $S.Phase='Finding programs that start with Windows…'; $a=@(Get-YumClamScanTargets -Kind Quick) }; Invoke-YumOwnScan -Targets $a -Shared $S -Memory:($S.Kind -eq 'Quick') -Whole:($S.Kind -in 'Quick','Full') }
    Start-YumClamOperation -State $State -Op 'scan' -Shared $sh -Argument $targets -Work $work -Tick {
        param($st,$S) $ui=$st.Ui
        $secs=[int]((Get-Date)-[datetime]$(if($S['Started']){$S.Started}else{Get-Date})).TotalSeconds
        $cur=[string]$S.Current; if($cur.Length -gt 70){ $cur='…'+$cur.Substring($cur.Length-69) }
        $ui.ClamStatus.Text=if([string]$S.Phase -ne 'Scanning'){'{0}: {1} ({2} s{3})' -f $st.ClamLabel,$S.Phase,$secs,''}else{'{0}: {1:N0} files checked, {2} found  •  {3}' -f $st.ClamLabel,[int]$S.Files,$S.Found.Count,$cur}
        $ui.Details.Text=('{0}: {1:N0} files checked, {2} found  •  {3} s' -f $st.ClamLabel,[int]$S.Files,$S.Found.Count,$secs)
        if($S.Found.Count -ne @($st.ClamFound).Count){ $st.ClamFound=@($S.Found | ForEach-Object { New-YumScanFindRow -Find $_ -Engine $st.ScanEngineName }); Update-YumSecurityList -State $st }
    } -Done {
        param($st,$r)
        $rows=@(@($r.Found) | ForEach-Object { New-YumScanFindRow -Find $_ -Engine $st.ScanEngineName }); $n=$rows.Count
        $st.ClamFound=@($rows+@(Get-YumEarlierFindRows -Result $r -Rows $rows -Earlier @($st['EarlierFound'])))
        $skip=0; try{ $skip=[int]$r.Errors }catch{}
        # 5.28.4 (GitHub #11): files read only in part are named, never counted as clean.
        $part=0; try{ if($r.PSObject.Properties['Coverage'] -and $r.Coverage){ $part=[int]$r.Coverage.Partly } }catch{}
        $partText=$(if($part){' ({0:N0} only partly checked - see the report)' -f $part}else{''})
        # 5.28.8 (GitHub #35): files too big to check (virtual disks, disc images) are said, never silent.
        try{ if($r.Coverage -and [int]$r.Coverage.TooBig){ $vd=[int]$r.Coverage.VirtualDisks; $partText+=(' ({0:N0} too big to check{1} - named in the report)' -f [int]$r.Coverage.TooBig,$(if($vd){', {0} of them virtual disk{1}' -f $vd,$(if($vd -eq 1){''}else{'s'})}else{''})) } }catch{}
        $st.Message=if($r.Message){('{0}: {1}' -f $st.ClamLabel,$r.Message)}else{('{0} finished: {1:N0} files{5} checked, {2}{3}{6}. Report: {4}' -f $st.ClamLabel,[int]$r.Files,$(if($n){'{0} found - see the list' -f $n}else{'nothing found'}),$(if($skip){' ({0} file{1} could not be read - in use or protected)' -f $skip,$(if($skip -eq 1){''}else{'s'})}else{''}),$r.Log,$(if($r.PSObject.Properties['MemoryChecked'] -and [int]$r.MemoryChecked){' and the memory of {0:N0} running programs' -f [int]$r.MemoryChecked}else{''}),$partText)}
        # 5.28.8 (CEO): a scan without the threat list is not a full check - the result says so.
        $miss=''; try{ $miss=Get-YumThreatDbMissingNote }catch{}
        if($miss -and -not $r.Message){ $st.Message+=(' Not a full check: {0}' -f $miss) }
        $st.Ui.Details.Text=$st.Message
        Update-YumSecurityList -State $st
        if($n){ try{ $st.Ui.Items.SelectedItem=$st.ClamFound[0] }catch{} }
        try{ Start-YumVirusTotalAfterScan -State $st -Found @($r.Found) }catch{}   # 5.28.5: with the user's own key
        try{ if($r.PSObject.Properties['Whole'] -and $r.Whole){ Save-YumOwnScanState -Files ([int]$r.Files) -Found $n -Rules ([int]$r.Rules) -Hashes ([int]$r.Hashes) } }catch{}
        try{ $k=$st['ClamShared']; if($k -and [string]$k.Kind -in 'Quick','Full' -and -not $k.Cancel){ Set-YumClamAvState -Values @{LastRealScan=(Get-Date).ToString('o')} } }catch{}   # 5.25.1: the weekly scan counts from here
        try{ Show-YumToast -Text $(if([string]$r.Message -eq 'Stopped.'){ if($n){'Scan stopped. {0} found so far. Not everything was checked.' -f $n}else{'Scan stopped. Not everything was checked.'} }elseif($r.Message){[string]$st.Message}elseif($n){'{2} found {0} threat{1}' -f $n,$(if($n -eq 1){''}else{'s'}),$st.ScanEngineName}elseif($miss){'{0}: nothing found, but the threat list hasn''t downloaded yet' -f $st.ScanEngineName}else{'{0}: nothing found' -f $st.ScanEngineName}) }catch{}
    }
}

function Select-YumSecurityArea {
    # An area card was pressed: show that area, or everything when it is already shown.
    param([hashtable]$State,[string]$Area)
    $sec=$State.Ui.Sections
    $cur=$(if($null -ne $sec.SelectedItem){[string]$sec.SelectedItem.Tag}else{'All'})
    if($Area -eq $cur){ $Area='All' }
    $i=0; foreach($ti in @($sec.Items)){ if([string]$ti.Tag -eq $Area){ $sec.SelectedIndex=$i; break }; $i++ }
}

function Show-YumVpn {
    # 5.27.7 (user: "maybe two tabs one for security one for vpn"): the VPN on its own page. Same rows, actions and
    # "What is it?" panel as before - only the free VPN, countries, your tunnels, this network and DNS.
    try {
        [xml]$xaml=Read-YumXamlText -Path (Join-Path $script:Yum.Root 'UI\Xaml\Vpn.xaml')
        $window=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
        $ui=@{}
        foreach($n in 'Items','Reload','HeroIcon','SumState','SumFix','HeroAct','HeroOff','HeroCheck','HeroSpeed','ViewMode','HeroCard','SimplePanel','DetailedPanel','BigPower','BigPowerText','BigPowerIcon','BigState','BigSub','BigOff','Place','TileSeen','TileSeenBtn','TileAds','TileAdsBtn','TileSpeed','TileSpeedBtn','TileNet','AutoOpenWifi','AutoOpenWifiNote','ListTitle','ExplainTitle','ExplainText','ExplainAdviceLabel','ExplainAdvice','Act','Act2','Close','Details'){ $ui[$n]=$window.FindName($n); if($null -eq $ui[$n]){ throw "VPN page control missing: $n" } }
        $state=@{Mode='Vpn';Window=$window;Ui=$ui;Net=@();Wg=@();VpnApp=@();Dns=@();Speed=@(New-YumSpeedRow);SpeedBusy=$false;Conn=$null;DnsJob=$null;WgJob=$null;Jobs=0;Busy=$false;Message=''}
        $window.Tag=$state; $script:YumVpnPageState=$state
        foreach($c in 'Items','Reload','Act','Act2','Close','HeroCheck','HeroSpeed','HeroOff','BigOff','ViewMode','BigPower','Place','TileSeenBtn','TileSpeedBtn','TileAdsBtn','AutoOpenWifi'){ $ui[$c].Tag=$state }; $ui.HeroAct.DataContext=$state   # HeroAct.Tag is the row it stands for
        $ui.Items.Add_SelectionChanged({param($s,$e) try{ Update-YumSecurityExplanation -State $s.Tag }catch{} })
        $ui.Act.Add_Click({param($s,$e) try{ $s.Tag['ClickButton']=$s; Invoke-YumSecurityAction -State $s.Tag }catch{} })
        $ui.Act2.Add_Click({param($s,$e) try{ $s.Tag['ClickButton']=$s; Invoke-YumSecurityAction -State $s.Tag -Second }catch{} })
        $ui.Reload.Add_Click({param($s,$e) try{ Start-YumSecurityLoad -State $s.Tag }catch{} })
        # Banner buttons: the row they stand for is selected (so its details show), then its action runs.
        $ui.HeroAct.Add_Click({param($s,$e) try{ $st=$s.DataContext; $row=$s.Tag; if($null -ne $row){ foreach($r in @($st.Ui.Items.ItemsSource)){ if([string]$r.Name -eq [string]$row.Name){ $st.Ui.Items.SelectedItem=$r } }; Invoke-YumSecurityAction -State $st -Action ([string]$st['HeroAction']) } }catch{} })
        $ui.HeroCheck.Add_Click({param($s,$e) try{ $st=$s.Tag; foreach($r in @($st.Ui.Items.ItemsSource)){ if([string]$r.Name -eq 'What websites see'){ $st.Ui.Items.SelectedItem=$r } }; Invoke-YumSecurityAction -State $st -Action 'vpncheck' }catch{} })
        # 5.27.8: simple view (one big button, Location, three cards).
        $ui.ViewMode.Add_Click({param($s,$e) try{ Switch-YumViewMode }catch{} })
        $ui.BigPower.Add_Click({param($s,$e) try{ Invoke-YumVpnBigPower -State $s.Tag }catch{ try{ Write-YumLogException -Context 'VPN button' -Exception $_.Exception }catch{} } })
        # 5.28.9 (CEO, GitHub #60): "Turn VPN off (internet without VPN)" next to Reconnect while the server does not answer.
        foreach($b in 'HeroOff','BigOff'){ $ui[$b].Add_Click({param($s,$e) try{ Invoke-YumVpnTurnOffDead -State $s.Tag }catch{ try{ Write-YumLogException -Context 'VPN turn off' -Exception $_.Exception }catch{} } }) }
        $ui.Place.Add_SelectionChanged({param($s,$e) try{
            $st=$s.Tag; if($st['PlaceBusy'] -or $null -eq $s.SelectedItem){ return }
            $p=@(Get-YumVpnPlaces -WgRows @($st['Wg']) | Where-Object { $_.Label -eq [string]$s.SelectedItem } | Select-Object -First 1); if(-not $p.Count){ return }; $p=$p[0]; $st['PlaceName']=[string]$p.Label
            # Connected to another location: switch (disconnect, then connect the new one).
            $on=@(Get-YumVpnPlaces -WgRows @($st['Wg']) | Where-Object { $_.On } | Select-Object -First 1)
            if($on.Count -and $on[0].Label -ne $p.Label){ Invoke-YumVpnBigPower -State $st -Place $on[0]; Invoke-YumVpnBigPower -State $st -Place $p }
            else{ try{ Update-YumConfigValue -Name VpnPlace -Value ([string]$p.Label) }catch{} }
        }catch{} })
        $ui.TileSeenBtn.Add_Click({param($s,$e) try{ Invoke-YumSecurityAction -State $s.Tag -Action 'vpncheck' }catch{} })
        $ui.TileSpeedBtn.Add_Click({param($s,$e) try{ Invoke-YumSecurityAction -State $s.Tag -Action 'speedtest' }catch{} })
        $ui.TileAdsBtn.Add_Click({param($s,$e) try{ $r=@($s.Tag['AdBlock'])[0]; if($r -and [string]$r.Action){ Invoke-YumSecurityAction -State $s.Tag -Action ([string]$r.Action) } }catch{} })   # 5.28.4
        $ui.AutoOpenWifi.Add_Click({param($s,$e) try{ if($s.Tag['AutoBusy']){ return }; Update-YumConfigValue -Name VpnAutoConnectOpenWifi -Value ([bool]$s.IsChecked); if($s.IsChecked){ Clear-YumVpnAutoHold; $script:Yum['WifiWatchSig']='' }; Update-YumOpenWifiNote -State $s.Tag; Show-YumToast -Text $(if($s.IsChecked){'The VPN connects by itself on open Wi-Fi.'}else{'YUMRAM only warns on open Wi-Fi.'}) }catch{} })
        $ui.HeroSpeed.Add_Click({param($s,$e) try{ $st=$s.Tag; foreach($r in @($st.Ui.Items.ItemsSource)){ if([string]$r.Name -eq 'Internet speed'){ $st.Ui.Items.SelectedItem=$r } }; Invoke-YumSecurityAction -State $st -Action 'speedtest' }catch{} })
        $ui.Close.Add_Click({param($s,$e) $s.Tag.Window.Close() })
        Start-YumSecurityLoad -State $state
        # 5.28.5: while a tunnel is on, re-read it every 30 s (quietly, off the window's thread), so "VPN not working"
        # shows when the server stops answering - the page used to keep saying "Connected" until it was reopened.
        $live=New-Object System.Windows.Threading.DispatcherTimer; $live.Interval=[TimeSpan]::FromSeconds(5); $live.Tag=$state   # 5.29.3: 5 s, Invoke-YumVpnLiveTick decides what is due
        $live.Add_Tick({param($s,$e) try{ Invoke-YumVpnLiveTick -State $s.Tag }catch{ try{ $s.Tag['WgLiveBusy']=$false; if(-not $s.Tag['LiveErrorLogged']){ $s.Tag['LiveErrorLogged']=$true; Write-YumLogException -Context 'VPN page re-check failed' -Exception $_.Exception } }catch{} } })
        $live.Start(); $state['WgLiveTimer']=$live
        $window.Add_Closed({param($s,$e) try{ $s.Tag['WgLiveTimer'].Stop() }catch{} })
        if(-not (Enter-YumPage -Key 'Vpn' -Window $window -Persistent)){
            $window.Owner=$script:Yum.Window
            [void]$window.ShowDialog()
        }
    } catch { [void](Show-YumOpenProblem -What 'The VPN page' -ErrorInfo $_ -Context 'VPN page failed' -OnRetry { Show-YumVpn }) }   # 5.28.9 (TODO 174)
}

function Show-YumSecurity {
    try {
        [xml]$xaml=Read-YumXamlText -Path (Join-Path $script:Yum.Root 'UI\Xaml\Security.xaml')
        $window=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
        $ui=@{}
        foreach($n in 'Items','Sections','ViewMode','Reload','SimpleSec','DetailSec','SimpleItems','AdminPill','AdminText','SumState','SumFix','SumThreat','SumClam','SumClamRun','HeroIcon','ScanSettings','ClamOptionsCard','AreaProtection','AreaThreats','AreaPrivacy','AreaBrowsers','AreaProtectionValue','AreaPrivacyValue','AreaBrowsersValue','ListTitle','ShowAll','ClamStatus','ClamBar','ClamOptions','ClamWatch','ClamAuto','ClamUsb','ClamWeekly','RansomGuardBox','ClamMenu','ClamQuick','ClamFull','ClamFolder','ClamUpdate','ClamStop','ExplainTitle','ExplainText','ExplainAdviceLabel','ExplainAdvice','Act','Act2','Close','Details'){ $ui[$n]=$window.FindName($n); if($null -eq $ui[$n]){ throw "Security page control missing: $n" } }
        $state=@{Mode='Security';Window=$window;Ui=$ui;Checks=@();Net=@();Ext=@();Conn=$null;Threats=@();ClamFound=@();Quarantine=@();Privacy=@();Exposure=@();Dns=@();DnsJob=$null;Guard=@();DefJob=$null;Wg=@();WgJob=$null;ThreatDone=$null;Jobs=0;Busy=$false;ClamOp='';Progress=$null;Message=''}
        $window.Tag=$state; $script:YumSecurityState=$state   # 5.27.5: Guard alerts refresh an open page
        $script:Yum['SecurityLiveCall']=[Action]{ try{ Invoke-YumSecurityLiveTick }catch{} }   # 5.29.3 (Q-022): for the window watch (Core\Guard.ps1)
        try{ $state.ClamFound=@(@(Get-YumLastScanFinds) | ForEach-Object { New-YumScanFindRow -Find $_ -Engine 'YUMRAM' }) }catch{}   # 5.28.6 (GitHub #36): last scan's finds after a restart
        $ui.ViewMode.Content=$(if((Get-YumViewMode) -eq 'Simple'){'Detailed view'}else{'Simple view'}); $ui.ViewMode.Add_Click({param($s,$e) try{ Switch-YumViewMode }catch{} })
        $ui.Sections.Tag=$state; $ui.Sections.Add_SelectionChanged({param($s,$e) try{ if($e.OriginalSource -eq $s){ Update-YumSecurityList -State $s.Tag; if($s.Tag.Ui.Items.Items.Count -and $null -eq $s.Tag.Ui.Items.SelectedItem){ $s.Tag.Ui.Items.SelectedIndex=0 } } }catch{} })   # 5.25.0 sections
        foreach($c in 'Items','Reload','Act','Act2','Close','ClamQuick','ClamFull','ClamFolder','ClamUpdate','ClamStop','ShowAll','ScanSettings'){ $ui[$c].Tag=$state }
        # 5.27.7: the area cards filter the list (press the selected one again, or Show everything, for all of it).
        foreach($c in 'AreaProtection','AreaThreats','AreaPrivacy','AreaBrowsers'){ $ui[$c].DataContext=$state; $ui[$c].Add_Click({param($s,$e) try{ Select-YumSecurityArea -State $s.DataContext -Area ($s.Name -replace '^Area','') }catch{} }) }
        # 5.27.8: a card's own button runs that line's action (the line is selected first, as in Detailed view).
        $ui.SimpleItems.Tag=$state
        $ui.SimpleItems.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent,[System.Windows.RoutedEventHandler]{param($s,$e)
            try{ $b=$e.OriginalSource; if(-not ($b -is [System.Windows.Controls.Button]) -or $null -eq $b.Tag){ return }
                 $st=$s.Tag; $row=$b.Tag
                 foreach($r in @($st.Ui.Items.ItemsSource)){ if([string]$r.Name -eq [string]$row.Name -and [string]$r.Area -eq [string]$row.Area){ $st.Ui.Items.SelectedItem=$r; break } }
                 if($null -ne $st.Ui.Items.SelectedItem -and [string]$st.Ui.Items.SelectedItem.Name -eq [string]$row.Name){ $st['ClickButton']=$b; Invoke-YumSecurityAction -State $st -Second:([string]$b.Name -eq 'SAct2') } }catch{ try{ Write-YumLogException -Context 'Security card button' -Exception $_.Exception }catch{} } })
        $ui.ShowAll.Add_Click({param($s,$e) try{ Select-YumSecurityArea -State $s.Tag -Area 'All' }catch{} })
        $ui.ScanSettings.Add_Click({param($s,$e) try{ $card=$s.Tag.Ui.ClamOptionsCard; $card.Visibility=$(if($card.Visibility -eq 'Visible'){'Collapsed'}else{'Visible'}) }catch{} })
        if(Test-YumIsElevated){ $ui.AdminPill.Visibility='Collapsed' }else{ $ui.AdminText.Text='Not administrator: a few details are hidden' }
        $ui.Items.Add_SelectionChanged({param($s,$e) try{ Update-YumSecurityExplanation -State $s.Tag }catch{} })
        $ui.Act.Add_Click({param($s,$e) try{ $s.Tag['ClickButton']=$s; Invoke-YumSecurityAction -State $s.Tag }catch{} })
        $ui.Act2.Add_Click({param($s,$e) try{ $s.Tag['ClickButton']=$s; Invoke-YumSecurityAction -State $s.Tag -Second }catch{} })
        $ui.Reload.Add_Click({param($s,$e) try{ Start-YumSecurityLoad -State $s.Tag }catch{} })
        $ui.ClamUpdate.Add_Click({param($s,$e) try{ Start-YumClamDbUpdate -State $s.Tag }catch{ $s.Tag.Ui.Details.Text=(ConvertTo-YumPlainError $_) } })
        $ui.ClamQuick.Add_Click({param($s,$e) try{ Start-YumClamScanRun -State $s.Tag -Kind Quick }catch{ $s.Tag.Ui.Details.Text=(ConvertTo-YumPlainError $_) } })
        $ui.ClamFull.Add_Click({param($s,$e) try{
            $ans=[System.Windows.MessageBox]::Show($script:Yum.Window,"Scan every file on every drive?`n`nIt uses several processor cores, so it is much quicker than before; the first full scan takes longest, later ones skip files already found clean that have not changed. The PC stays usable, and you can stop it any time.",'YUMRAM - Full scan',[System.Windows.MessageBoxButton]::OKCancel,[System.Windows.MessageBoxImage]::Question)
            if($ans -eq [System.Windows.MessageBoxResult]::OK){ Start-YumClamScanRun -State $s.Tag -Kind Full } }catch{ $s.Tag.Ui.Details.Text=(ConvertTo-YumPlainError $_) } })
        $ui.ClamFolder.Add_Click({param($s,$e) try{
            Add-Type -AssemblyName System.Windows.Forms
            $dlg=New-Object System.Windows.Forms.FolderBrowserDialog; $dlg.Description='Pick a folder or drive for YUMRAM to scan'; $dlg.ShowNewFolderButton=$false
            if($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK -and $dlg.SelectedPath){ Start-YumClamScanRun -State $s.Tag -Kind Folder -Folder $dlg.SelectedPath } }catch{ $s.Tag.Ui.Details.Text=(ConvertTo-YumPlainError $_) } })
        # 5.28.4 (#11): this switch is now the real-time file check (on by default; Core\Guard.ps1).
        $ui.ClamWatch.IsChecked=($script:Yum.Config['GuardFiles'] -ne $false -and $script:Yum.Config['GuardEnabled'] -ne $false); $ui.ClamAuto.IsChecked=($script:Yum.Config['ClamAutoUpdate'] -ne $false)
        $ui.ClamWatch.Add_Click({param($s,$e) try{ $on=[bool]$s.IsChecked; $script:Yum.Config['GuardFiles']=$on; if($on){ $script:Yum.Config['GuardEnabled']=$true; $script:Yum['GuardOnAt']=Get-Date }; [void](Save-YumConfig); try{ Show-YumToast -Text $(if($on){'New files are checked as they arrive'}else{'New files are no longer checked as they arrive'}) }catch{}; try{ [void](Update-YumSecurityLive -State $s.Tag -Force) }catch{} }catch{} })
        $ui.ClamWatch.Tag=$state; $ui.RansomGuardBox.Tag=$state
        $ui.ClamAuto.Add_Click({param($s,$e) try{ $script:Yum.Config['ClamAutoUpdate']=[bool]$s.IsChecked; [void](Save-YumConfig) }catch{} })
        # 5.25.1: USB drives and a weekly quick scan (both opt-in).
        $ui.ClamMenu.IsChecked=(Test-YumScanMenu); $ui.ClamMenu.Tag=$state
        $ui.ClamMenu.Add_Click({param($s,$e) try{ Set-YumScanMenu -On ([bool]$s.IsChecked); try{ Show-YumToast -Text $(if($s.IsChecked){'Right-click a file, folder or drive > Show more options > Scan with YUMRAM'}else{'Scan with YUMRAM removed from the right-click menu'}) }catch{} }catch{ $s.IsChecked=(Test-YumScanMenu); $s.Tag.Ui.Details.Text=(ConvertTo-YumPlainError $_) } })   # 5.27.2
        # Scanner switches (5.27.8: YUMRAM's own engine is the only scanner).
        $ui.ClamUsb.IsChecked=($script:Yum.Config['ClamScanUsb'] -eq $true); $ui.ClamWeekly.IsChecked=($script:Yum.Config['ClamWeeklyScan'] -eq $true)
        $ui.ClamUsb.Add_Click({param($s,$e) try{ $script:Yum.Config['ClamScanUsb']=[bool]$s.IsChecked; [void](Save-YumConfig); try{ Show-YumToast -Text $(if($s.IsChecked){'USB drives you plug in will be checked by YUMRAM'}else{'USB drives are no longer checked'}) }catch{} }catch{} })
        $ui.ClamWeekly.Add_Click({param($s,$e) try{ $script:Yum.Config['ClamWeeklyScan']=[bool]$s.IsChecked; [void](Save-YumConfig); try{ Show-YumToast -Text $(if($s.IsChecked){'YUMRAM will run a quick scan once a week'}else{'Weekly quick scan turned off'}) }catch{} }catch{} })
        # 5.27.9: ransomware guard (on by default; off removes the decoy files).
        $ui.RansomGuardBox.IsChecked=(Test-YumRansomGuardOn)
        $ui.RansomGuardBox.Add_Click({param($s,$e) try{ $on=[bool]$s.IsChecked; if($on){ Enable-YumRansomGuard }else{ $script:Yum.Config['RansomGuard']=$false; [void](Save-YumConfig); Stop-YumRansomGuard -RemoveDecoys }; try{ Show-YumToast -Text $(if($on){Get-YumRansomGuardSwitchText}else{'Ransomware guard off (decoy files removed)'}) }catch{}; try{ [void](Update-YumSecurityLive -State $s.Tag -Force) }catch{} }catch{} })
        $ui.ClamStop.Add_Click({param($s,$e) try{ $sh=$s.Tag['ClamShared']; if($sh){ $sh.Cancel=$true }; $s.Tag.Ui.ClamStatus.Text='Stopping…' }catch{} })
        $ui.Close.Add_Click({param($s,$e) $s.Tag.Window.Close() })
        Start-YumSecurityLoad -State $state
        if(-not (Enter-YumPage -Key 'Security' -Window $window -Persistent)){
            $window.Owner=$script:Yum.Window
            [void]$window.ShowDialog()
        }
    } catch { [void](Show-YumOpenProblem -What 'Security' -ErrorInfo $_ -Context 'Security page failed' -OnRetry { Show-YumSecurity }) }   # 5.28.9 (TODO 174)
}

# 5.27.2 (security suites: "Scan with ..." in Explorer's right-click menu): files, folders and drives. Per-user entries
# (no administrator); YUMRAM.exe --scan hands the path to the running YUMRAM through scan-request.txt.
$script:YumScanMenuKeys=@('Software\Classes\*\shell\YUMRAMScan','Software\Classes\Directory\shell\YUMRAMScan','Software\Classes\Drive\shell\YUMRAMScan')
function Test-YumScanMenu { try{ $k=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($script:YumScanMenuKeys[0]+'\command'); if($k){ $k.Close(); return $true } }catch{}; return $false }
function Set-YumScanMenu {
    param([bool]$On)
    $exe=Join-Path (Get-YumInstallRoot) 'YUMRAM.exe'
    if($On -and -not [IO.File]::Exists($exe)){ throw 'YUMRAM.exe is missing next to YUMRAM - the menu entry needs it.' }
    foreach($p in $script:YumScanMenuKeys){
        try{ [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($p,$false) }catch{}
        if(-not $On){ continue }
        $k=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($p)
        try{ $k.SetValue('MUIVerb','Scan with YUMRAM'); $k.SetValue('Icon',('"{0}",0' -f $exe)) } finally { $k.Close() }
        $c=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($p+'\command')
        try{ $c.SetValue('',('"{0}" --scan "%1"' -f $exe)) } finally { $c.Close() }
    }
    try{ Write-YumLog ('Right-click "Scan with YUMRAM": {0}.' -f $(if($On){'added'}else{'removed'})) }catch{}
}
function Repair-YumRightClickNames {
    # 5.28.9: the name was only written when the option was switched, so a menu turned on before 5.27.8 still showed
    # the old name with the retired engine in brackets. At start, an existing entry of THIS YUMRAM (its command starts with this folder's
    # YUMRAM.exe) gets the current name and icon. No entry is ever created, and an entry of another copy is left alone.
    # Returns the keys that were renamed.
    $exe=Join-Path ([string](Get-YumInstallRoot)).TrimEnd('\') 'YUMRAM.exe'
    $want=@()
    foreach($p in @($script:YumScanMenuKeys)){ $want+=,@($p,'Scan with YUMRAM') }
    try{ foreach($p in @($script:YumShredMenuKeys)){ $want+=,@($p,'Shred with YUMRAM') } }catch{}
    $done=@()
    foreach($w in $want){
        $p=[string]$w[0]; $name=[string]$w[1]; $k=$null
        try{
            $c=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($p+'\command')
            if($null -eq $c){ continue }
            try{ $cmd=([string]$c.GetValue('','')).Trim() }finally{ $c.Close() }
            if(-not ($cmd.StartsWith(('"{0}"' -f $exe),[StringComparison]::OrdinalIgnoreCase) -or $cmd.StartsWith($exe+' ',[StringComparison]::OrdinalIgnoreCase))){ continue }
            $k=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($p,$true)
            if($null -eq $k){ continue }
            $old=[string]$k.GetValue('MUIVerb','')
            if([string]::Equals($old,$name,[StringComparison]::Ordinal)){ continue }
            $k.SetValue('MUIVerb',$name); $k.SetValue('Icon',('"{0}",0' -f $exe))
            $done+=$p
            Write-YumLog ('Right-click entry renamed: "{0}" -> "{1}" ({2}).' -f $old,$name,$p)
        }catch{
            try{ Write-YumLog ('Right-click entry {0}: could not check its name ({1}).' -f $p,$_.Exception.Message) }catch{}
        }finally{ if($k){ $k.Close() } }
    }
    return $done
}
function Invoke-YumScanRequests {
    # Called from the window timer: a path from the right-click menu opens Security and scans it.
    try{
        $req=Join-Path ([string]$script:Yum.ConfigDirectory) 'scan-request.txt'
        $pending=@($script:Yum['PendingScan'] | Where-Object { $_ })
        if([IO.File]::Exists($req)){
            $lines=@([IO.File]::ReadAllLines($req) | ForEach-Object { $_.Trim() } | Where-Object { $_ -and ([IO.File]::Exists($_) -or [IO.Directory]::Exists($_)) })
            Remove-Item -LiteralPath $req -Force -ErrorAction SilentlyContinue
            $pending=@(@($pending)+$lines | Select-Object -Unique)
        }
        if(-not $pending.Count){ return }
        $script:Yum['PendingScan']=$pending
        if($script:Yum.CurrentPage -ne 'Security'){ try{ Show-YumMainWindow }catch{}; Open-YumPage -Key 'Security'; return }
        $pg=$script:Yum.Pages['Security']; if($null -eq $pg -or $null -eq $pg.Window.Tag){ return }
        $st=$pg.Window.Tag; if([bool]$st['Busy']){ return }
        $one=[string]$pending[0]; $script:Yum['PendingScan']=@($pending | Select-Object -Skip 1)
        Start-YumClamScanRun -State $st -Kind 'Folder' -Folder $one
        try{ Show-YumToast -Text ('YUMRAM is scanning {0}' -f [IO.Path]::GetFileName($one.TrimEnd('\'))) }catch{}
    }catch{ try{ Write-YumLogException -Context 'Right-click scan failed' -Exception $_.Exception }catch{} }
}
