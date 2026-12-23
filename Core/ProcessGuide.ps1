#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
Plain-language process guide (5.5). Used by the Top Processes window to explain, in everyday words,
what a running program is, whether it is safe to close, and what YUMRAM does with it.
Kinds: Windows, Security, Hardware, Game, App, Background, Unknown.
#>
if(-not (Get-Command Get-YumPartClaim -ErrorAction SilentlyContinue)){ . (Join-Path $PSScriptRoot 'PartClaims.ps1') }   # 5.29.3 (Q-113)

$script:YumProcessGuide=@{
    'memory compression'=@('Memory Compression','Windows squeezes memory that programs are not using right now into a smaller space, so more fits in your RAM. A big number here is normal and is actually saving you memory.','Windows')
    'system'=@('Windows (System)','The core of Windows itself. Your PC cannot run without it.','Windows')
    'registry'=@('Windows Registry','Holds Windows'' settings in memory so they load fast.','Windows')
    'secure system'=@('Windows Secure System','Keeps the most sensitive parts of Windows'' own security apart from everything else on your PC.','Windows')
    'smss'=@('Windows Session Manager','Starts Windows when you turn the PC on.','Windows')
    'csrss'=@('Windows Client Server Runtime','A core part of Windows that manages windows and the console.','Windows')
    'wininit'=@('Windows Start-Up','Starts the Windows background services when the PC boots.','Windows')
    'winlogon'=@('Windows Sign-in','Handles signing in, locking and signing out.','Windows')
    'services'=@('Windows Services Manager','Starts and stops the Windows background services.','Windows')
    'lsass'=@('Windows Security Authority','Checks passwords and keeps you signed in securely.','Windows')
    'svchost'=@('Windows Service Host','Runs many small Windows services (network, audio, updates and more). Having dozens of these is normal.','Windows')
    'dwm'=@('Desktop Window Manager','Draws everything you see on the screen: windows, transparency and animations.','Windows')
    'explorer'=@('Windows Explorer','Your taskbar, Start button, desktop and File Explorer windows. Closing it makes the taskbar disappear until it restarts.','Windows')
    'searchhost'=@('Windows Search','The search box on the taskbar and in the Start menu.','Windows')
    'searchapp'=@('Windows Search','The search box on the taskbar and in the Start menu.','Windows')
    'searchindexer'=@('Windows Search Indexer','Keeps a list of your files so searching is fast.','Windows')
    'startmenuexperiencehost'=@('Start Menu','The Windows Start menu.','Windows')
    'shellexperiencehost'=@('Windows Shell','Notifications, the clock and calendar pop-up, and other taskbar panels.','Windows')
    'runtimebroker'=@('Runtime Broker','Checks that Store apps only use the permissions you gave them (camera, location...).','Windows')
    'sihost'=@('Shell Infrastructure Host','Helps the Start menu, taskbar and notifications work.','Windows')
    'taskhostw'=@('Windows Task Host','Runs small Windows tasks in the background.','Windows')
    'ctfmon'=@('Keyboard and Text Input','Handles typing, keyboard languages and the emoji panel.','Windows')
    'textinputhost'=@('Touch Keyboard and Emoji Panel','The on-screen keyboard and emoji picker.','Windows')
    'fontdrvhost'=@('Windows Font Driver','Draws the letters and fonts on your screen.','Windows')
    'audiodg'=@('Windows Audio','Processes all the sound your PC plays.','Windows')
    'spoolsv'=@('Print Spooler','Sends documents to your printer.','Windows')
    'wmiprvse'=@('WMI Provider Host','Answers questions programs ask about your PC (like YUMRAM asking how much RAM is free).','Windows')
    'dllhost'=@('COM Surrogate','A helper Windows uses to run small parts of programs safely, for example making thumbnails.','Windows')
    'conhost'=@('Console Window Host','Runs a text/command window for another program.','Windows')
    'sppsvc'=@('Windows Licensing','Software Protection: checks that Windows is activated.','Windows')
    'widgets'=@('Windows Widgets','The news, weather and widgets board.','Windows')
    'widgetservice'=@('Windows Widgets','The news, weather and widgets board.','Windows')
    'phoneexperiencehost'=@('Phone Link','Connects your phone to the PC for messages and notifications.','Background')
    'msmpeng'=@('Microsoft Defender Antivirus','Your antivirus. It scans files to keep your PC safe.','Security')
    'mpdefendercoreservice'=@('Microsoft Defender Core Service','Part of your antivirus protection.','Security')
    'nissrv'=@('Defender Network Protection','Part of Microsoft Defender that checks network traffic for attacks.','Security')
    'securityhealthservice'=@('Windows Security','The Windows Security center service.','Security')
    'securityhealthsystray'=@('Windows Security Icon','The shield icon for Windows Security in the notification area.','Security')
    'smartscreen'=@('SmartScreen','Warns you about dangerous downloads and websites.','Security')
    'vmmem'=@('Virtual Machine Memory','Memory used by a virtual machine or WSL (Linux on Windows).','Windows')
    'vmmemwsl'=@('WSL Memory','Memory used by Linux running inside Windows (WSL).','Windows')
    'vmmemcmzygote'=@('Virtual Machine Memory','Memory used by a virtual machine on this PC.','Windows')
    'onedrive'=@('OneDrive','Keeps your files synced with Microsoft''s cloud storage.','Background')
    'msedge'=@('Microsoft Edge','The Microsoft Edge web browser. Each tab and extension shows up as its own process.','App')
    'msedgewebview2'=@('Edge WebView2','Lets other apps show web pages inside their own windows (many apps use it).','Background')
    'chrome'=@('Google Chrome','The Chrome web browser. Each tab and extension is its own process, so it often uses a lot of RAM.','App')
    'firefox'=@('Mozilla Firefox','The Firefox web browser.','App')
    'opera'=@('Opera','The Opera web browser.','App')
    'opera_gx'=@('Opera GX','The Opera GX gaming web browser.','App')
    'brave'=@('Brave','The Brave web browser.','App')
    'discord'=@('Discord','Voice and text chat. Keeps running in the background so you get messages.','App')
    'steam'=@('Steam','The Steam game store and launcher.','App')
    'steamwebhelper'=@('Steam Web Helper','Steam''s built-in browser: the store, friends list and in-game overlay.','Background')
    'epicgameslauncher'=@('Epic Games Launcher','The Epic Games store and launcher.','App')
    'battle.net'=@('Battle.net','Blizzard''s game launcher.','App')
    'eadesktop'=@('EA app','EA''s game launcher.','App')
    'ms-teams'=@('Microsoft Teams','Chat and video calls for work or school.','App')
    'teams'=@('Microsoft Teams','Chat and video calls for work or school.','App')
    'spotify'=@('Spotify','Music streaming.','App')
    'slack'=@('Slack','Work chat.','App')
    'zoom'=@('Zoom','Video calls.','App')
    'code'=@('Visual Studio Code','A code editor.','App')
    'powershell'=@('Windows PowerShell','A command window. YUMRAM itself runs inside PowerShell, so one of these is YUMRAM.','App')
    'pwsh'=@('PowerShell 7','A command window.','App')
    'windowsterminal'=@('Windows Terminal','The window that hosts command prompts and PowerShell.','App')
    'claude'=@('Claude','The Claude desktop app.','App')
    'nvcontainer'=@('NVIDIA Container','Helper for your NVIDIA graphics card software (drivers, overlay, settings).','Hardware')
    'nvdisplay.container'=@('NVIDIA Display Driver Helper','Part of your NVIDIA graphics driver.','Hardware')
    'nvidia share'=@('NVIDIA Overlay','The NVIDIA in-game overlay (recording, screenshots).','Hardware')
    'nvidia app'=@('NVIDIA App','NVIDIA''s settings and driver update app.','Hardware')
    'amdrsserv'=@('AMD Radeon Software','Helper for your AMD graphics card software.','Hardware')
    'amdrssrcext'=@('AMD Radeon Software','Helper for your AMD graphics card software.','Hardware')
    'radeonsoftware'=@('AMD Radeon Software','Settings for your AMD graphics card.','Hardware')
    'atieclxx'=@('AMD Graphics Driver Helper','Part of your AMD graphics driver.','Hardware')
    'lghub'=@('Logitech G HUB','Settings for Logitech mice, keyboards and headsets.','Hardware')
    'lghub_agent'=@('Logitech G HUB Agent','Keeps your Logitech device settings working in the background.','Hardware')
    'lghub_system_tray'=@('Logitech G HUB Tray Icon','The G HUB icon in the notification area.','Hardware')
    'icue'=@('Corsair iCUE','Lighting and settings for Corsair devices.','Hardware')
    'razer synapse'=@('Razer Synapse','Settings for Razer devices.','Hardware')
    'armourycrate.service'=@('ASUS Armoury Crate','ASUS hardware control (fans, lighting, drivers).','Hardware')
    'armourycrate.usersessionhelper'=@('ASUS Armoury Crate Helper','Part of ASUS Armoury Crate.','Hardware')
    'asus_framework'=@('ASUS Framework','Part of ASUS hardware software.','Hardware')
    'rtkauduservice64'=@('Realtek Audio','Your sound card''s software.','Hardware')
    'msiafterburner'=@('MSI Afterburner','Graphics card tuning and FPS overlay.','Hardware')
    'overwolf'=@('Overwolf','A platform for in-game overlays and gaming apps.','Background')
    # 5.15.2 (user report: VoiceMeeter, Roblox beta, ASUS and HP were not recognised)
    'robloxplayerbeta'=@('Roblox','The Roblox game client. "RobloxPlayerBeta" is simply the normal Roblox player''s file name, not a test version.','Game')
    'robloxplayerlauncher'=@('Roblox Launcher','Starts and updates Roblox.','Game')
    'robloxstudiobeta'=@('Roblox Studio','The Roblox game editor.','App')
    'robloxcrashhandler'=@('Roblox Crash Handler','Part of Roblox; reports crashes.','Background')
    'bloxstrap'=@('Bloxstrap','A community launcher that starts Roblox with extra settings.','App')
    'voicemeeter'=@('VoiceMeeter','Virtual audio mixer (VB-Audio). Routes your microphone and speakers; closing it cuts your sound until you open it again.','Hardware')
    'voicemeeterpro'=@('VoiceMeeter Banana','Virtual audio mixer (VB-Audio). Routes your microphone and speakers; closing it cuts your sound until you open it again.','Hardware')
    'voicemeeter8'=@('VoiceMeeter Potato','Virtual audio mixer (VB-Audio). Routes your microphone and speakers; closing it cuts your sound until you open it again.','Hardware')
    'voicemeeter8x64'=@('VoiceMeeter Potato','Virtual audio mixer (VB-Audio). Routes your microphone and speakers; closing it cuts your sound until you open it again.','Hardware')
    'asusosd'=@('ASUS On-Screen Display','Shows the pop-up when you press Fn keys (volume, brightness).','Hardware')
    'asushotkey'=@('ASUS Fn Keys','Makes the Fn keys work.','Hardware')
    'asusoptimization'=@('ASUS Optimization (MyASUS)','Battery care, fan profiles and other MyASUS hardware settings.','Hardware')
    'asussystemanalysis'=@('ASUS System Analysis (MyASUS)','MyASUS health checks in the background. Optional.','Background')
    'asussystemdiagnosis'=@('ASUS System Diagnosis (MyASUS)','MyASUS diagnostics in the background. Optional.','Background')
    'asussoftwaremanager'=@('ASUS Software Manager (MyASUS)','Checks for ASUS app and driver updates. Optional.','Background')
    'asusswitch'=@('ASUS Switch (MyASUS Link)','Connects your phone or another ASUS PC. Optional.','Background')
    'asuswifismartconnect'=@('ASUS WiFi SmartConnect','Switches to the strongest Wi-Fi automatically. Optional.','Background')
    'armourycratecontrolinterface'=@('ASUS Armoury Crate','ASUS control for fans, performance modes and lighting.','Hardware')
    'armourycratekeycontrol'=@('ASUS Armoury Crate Keys','Makes the Armoury Crate key and keyboard shortcuts work.','Hardware')
    'hpaudioswitch'=@('HP Audio Switch','Switches between speakers and headsets.','Hardware')
    'hphotkeymonitor'=@('HP Fn Keys','Makes the Fn keys work.','Hardware')
    'omencommandcenter'=@('OMEN Gaming Hub','HP OMEN control for fans, performance modes and lighting.','Hardware')
    'sysinfocap'=@('HP System Info','HP helper that collects system information for HP support apps. Optional.','Background')
}

function Get-YumNameMeaning {
    # What a program's file name stands for: @{Label;Kind}, or $null when YUMRAM doesn't know the name.
    param([string]$Name,[string]$Path)
    $key=([string]$Name).ToLowerInvariant()
    if($script:YumProcessGuide.ContainsKey($key)){ return [pscustomobject]@{Label=[string]$script:YumProcessGuide[$key][0];Kind=[string]$script:YumProcessGuide[$key][2]} }
    if($Path -and (Get-YumPartPlace -Path $Path).InWindows){ return [pscustomobject]@{Label='';Kind='Windows'} }   # its folder says Windows
    $k=$null; try{ if(Get-Command Get-YumKnownApp -ErrorAction SilentlyContinue){ $k=Get-YumKnownApp -Name $Name } }catch{}
    if($null -ne $k){ return [pscustomobject]@{Label=[string]$k.Label;Kind='App'} }
    return $null
}

function Get-YumNameShown {
    # 5.29.3 (Q-113): anyone can call a file svchost.exe. 'Yes' = nothing speaks against what the name says (or it says nothing);
    # else 'No', 'Ask' or 'Unsure' (Test-YumNameShown). -Wait reads a missing signature now instead of in the background.
    param([string]$Name,[string]$Path,[switch]$Wait)
    if([string]::IsNullOrWhiteSpace($Path)){ return 'Yes' }
    $m=Get-YumNameMeaning -Name $Name -Path $Path; if($null -eq $m){ return 'Yes' }
    $a=@{Name=$Name;Label=$m.Label;Kind=$m.Kind;Path=$Path}
    $shown=Test-YumNameShown @a
    if($shown -eq 'Ask'){ $shown=Test-YumNameShown @a -Proof (Get-YumNameProof -Path $Path -Wait:$Wait) }
    # For "End task" (Core\Safety.ps1): the name svchost protects Windows' own file, not every file of that name.
    if($m.Kind -in 'Windows','Security'){
        if($null -eq $script:Yum['NotWindowsFiles']){ $script:Yum['NotWindowsFiles']=[hashtable]::Synchronized(@{}) }
        $file=$Path.ToLowerInvariant(); if($shown -eq 'No'){ $script:Yum['NotWindowsFiles'][$file]=$true }else{ $script:Yum['NotWindowsFiles'].Remove($file) }
    }
    return $shown
}

function Get-YumNameShownText {
    # Why YUMRAM doesn't take a program for what its name says, in plain words.
    param([string]$Name,[string]$Path,[string]$Shown)
    $m=Get-YumNameMeaning -Name $Name -Path $Path; if($null -eq $m -or $Shown -eq 'Yes'){ return '' }
    $what=$(if($m.Kind -eq 'Windows'){'a part of Windows'}elseif($m.Label){$m.Label}else{'a known program'})
    if($Shown -eq 'Ask'){ return ('YUMRAM is checking whether this really is {0}. That takes a few seconds.' -f $what) }
    $inWindows=(Get-YumPartPlace -Path $Path).InWindows
    $p=Get-YumNameProof -Path $Path
    if($Shown -eq 'Unsure'){
        if($inWindows -and $null -ne $p -and $p.Status -ne 'Failed'){ return 'It is in the Windows folder, but a valid signature from Microsoft is missing. YUMRAM can''t say whether it belongs there.' }
        return ('It is named like {0}, but YUMRAM couldn''t check whether it really is.' -f $what)
    }
    if($inWindows -and -not $m.Label -and -not ($null -ne $p -and $p.Status -eq 'Valid')){ return 'It lies in the Windows folder, but a valid signature from Microsoft is missing, and any program can put files where it lies. If you don''t know it, scan your PC on the Security page before you trust it.' }
    if($inWindows -and -not $m.Label){ return ('It lies in the Windows folder, but it is signed by {0}, not by Microsoft. That is usual for some hardware software.' -f $p.By) }
    $why=$(if($null -ne $p -and $p.Status -eq 'Valid' -and $p.By){ 'it is signed by {0}' -f $p.By }elseif($m.Kind -eq 'Windows' -and -not $inWindows){ 'it is not in the Windows folder and Microsoft''s signature is missing' }else{ 'a valid signature that shows this is missing' })
    return ('It is named like {0}, but {1}. If you don''t know it, scan your PC on the Security page before you trust it.' -f $what,$why)
}

function Get-YumProcessKind {
    # Best plain-language kind for a running program. Shown: what Get-YumNameShown said; a name that isn't shown counts for nothing.
    param([string]$Name,[string]$Path,[string]$Company,[bool]$HasWindow,[bool]$IsGame,$Record,[string]$Shown='')
    $key=([string]$Name).ToLowerInvariant()
    if($IsGame){return 'Game'}
    if(-not $Shown){ $Shown=Get-YumNameShown -Name $Name -Path $Path }
    if($Shown -ne 'Yes'){return 'Unknown'}
    if($script:YumProcessGuide.ContainsKey($key)){return [string]$script:YumProcessGuide[$key][2]}
    if($null -ne $Record){
        $cat=''
        try{$cat=[string]$Record.Category}catch{}
        if($cat -match '(?i)game'){return 'Game'}
        # Q-160: saved by a version before 5.29.3 (it doesn't say what the scan itself found): anything in front was "Protected" there, and
        # a name was enough for "Security". Not taken over, unless the person chose it. "Game" is: it only makes this page more careful.
        $g={param([string]$p) if($null -ne $Record.PSObject.Properties[$p]){[string]$Record.$p}else{''} }
        if((& $g 'ScanRisk') -or (& $g 'ManualOverride') -eq 'True'){
            if($cat -match '(?i)security'){return 'Security'}
            if($cat -match '(?i)driver|hardware'){return 'Hardware'}
            if($cat -match '(?i)windows system|protected'){return 'Windows'}
        }
    }
    if($Path -and (Get-YumPartPlace -Path $Path).InWindows){return 'Windows'}
    if($Path -and (Get-YumPartPlace -Path $Path).Path.StartsWith($script:YumDefenderPlace,[StringComparison]::Ordinal)){return 'Security'}   # Q-141: Microsoft Defender's own programs
    if([string]::IsNullOrWhiteSpace($Path) -and [string]::IsNullOrWhiteSpace($Company)){return 'Unknown'}
    if($HasWindow){return 'App'}
    return 'Background'
}

function Get-YumProcessExplanation {
    # Returns plain-language text blocks for the "What is this?" panel.
    param([string]$Name,[string]$Description,[string]$Company,[string]$Path,[string]$Kind,[bool]$Protected,[double]$MemoryMB,[int]$Count=1,[double]$TotalRamGB=0,$Record,[string]$Shown='')
    $key=([string]$Name).ToLowerInvariant()
    if(-not $Shown){ $Shown=Get-YumNameShown -Name $Name -Path $Path }
    $guide=if($Shown -eq 'Yes' -and $script:YumProcessGuide.ContainsKey($key)){$script:YumProcessGuide[$key]}else{$null}
    $title=if($Shown -ne 'Yes'){$Name+'.exe'}elseif($null -ne $guide){[string]$guide[0]}elseif(-not [string]::IsNullOrWhiteSpace($Description)){$Description}else{$Name}
    $what=if($null -ne $guide){[string]$guide[1]}else{
        switch($Kind){
            'Windows'    {'This is part of Windows itself.'}
            'Security'   {'This is part of your antivirus or security protection.'}
            'Hardware'   {'This is software for your hardware: graphics card, sound, mouse, keyboard or lighting.'}
            'Game'       {'A game that is running right now.'}
            'App'        {'A program you have open.'}
            'Background' {'A program running in the background without a window. It is often a helper for another app, an updater, or something that starts with Windows.'}
            default      {"YUMRAM could not identify this yet. Open What's on my PC and press Identify programs."}
        }
    }
    if($Shown -ne 'Yes'){$what=Get-YumNameShownText -Name $Name -Path $Path -Shown $Shown}
    elseif($null -eq $guide -and -not [string]::IsNullOrWhiteSpace($Company)){$what+=(' Made by {0}.' -f $Company)}
    if($null -ne $Record -and $Shown -eq 'Yes'){
        try{$r=[string]$Record.ResearchReason;if($Kind -eq 'Unknown' -and -not [string]::IsNullOrWhiteSpace($r)){$what+=(' Notes: {0}' -f ($r -split ';')[0])}}catch{}
    }
    $safe=switch($Kind){
        'Windows'    {'No. Windows needs it. Closing it can freeze or restart your PC.'}
        'Security'   {'No. It keeps your PC protected.'}
        'Hardware'   {'Better to leave it. Your device''s extra features (lighting, buttons, overlays) may stop until you restart.'}
        'Game'       {'Close it from inside the game so your progress is saved.'}
        'App'        {'Only if you know it and don''t need it right now. Save your work first, then close it the normal way.'}
        'Background' {'Only if you know what it is. The app it belongs to may stop working properly until it''s started again.'}
        default      {'Only if you know what it is.'}
    }
    $yum=if($Protected){'Protected: automatic care and Free RAM now leave it alone, and YUMRAM never closes it.'}else{'When RAM runs low, YUMRAM may ask Windows to move the memory it is not using out of RAM. The program keeps running normally.'}
    $size=if($MemoryMB -ge 1024){'{0:N1} GB' -f ($MemoryMB/1024)}else{'{0:N0} MB' -f $MemoryMB}
    $amount=if($MemoryMB -ge 1024){'That is a lot.'}elseif($MemoryMB -ge 300){'That is a moderate amount.'}else{'That is a small amount.'}
    $share=if($TotalRamGB -gt 0){(' ({0:N1}% of your {1:N0} GB)' -f (($MemoryMB/1024)/$TotalRamGB*100),$TotalRamGB)}else{''}
    $parts=if($Count -gt 1){(' across {0} processes' -f $Count)}else{''}
    $memory=('Using {0}{1}{2}. {3}' -f $size,$share,$parts,$amount)
    if($key -eq 'memory compression'){$memory=('Holding {0} of compressed memory{1}. This is Windows saving space, not a problem.' -f $size,$share)}
    [pscustomobject]@{Title=$title;What=$what;Safe=$safe;Yumram=$yum;Memory=$memory}
}

function Get-YumKindAdvice {
    # 5.15.2: the same four answers as Intelligence / Startup (Keep / Turn off is fine / Your call / Careful) for a
    # running program; specific well-known programs (VoiceMeeter, ASUS / HP extras...) use their own advice.
    # D-047, addendum 4: a game says "Your call" when its file is validly signed (-Signed), else "Careful"; nothing says "Turn off is
    # fine" by itself. -NotSigned: its file was read and nothing in it can be relied on, so its maker's name says nothing: "Careful".
    # Q-153: "Keep" as well. -Signer: a program named like one from the guide must be signed by that maker; its folder shows nothing.
    # -Unread: its signature couldn't be read (a program can lock its own file). Windows' own parts are known by their folder.
    param([string]$Kind,[string]$Name,[string]$Path='',[string]$Company='',[bool]$Signed=$false,[bool]$NotSigned=$false,[string]$Signer='',[bool]$Unread=$false)
    $k=$null;try{ if(Get-Command Get-YumKnownApp -ErrorAction SilentlyContinue){ $k=Get-YumKnownApp -Name $Name -Path $(if((Get-YumPartPlace -Path $Path).Place){$Path}else{''}) -Publisher $Company } }catch{}   # a folder anyone can make says nothing
    $open=($Kind -ne 'Windows' -and ($NotSigned -or ($Unread -and -not (Get-YumPartPlace -Path $Path).Path.StartsWith($script:YumDefenderPlace,[StringComparison]::Ordinal))))
    if($Signed -and $Signer -and $Kind -ne 'Windows'){ $m=Get-YumNameMeaning -Name $Name -Path $Path; if($null -ne $m -and $m.Label -and -not (Test-YumKnownAppShown -Label $m.Label -Signature 'Valid' -Signer $Signer)){ $open=$true } }
    if($Kind -eq 'Unknown'){ return [pscustomobject]@{Label='Careful';Color='#F87171'} }
    if($Kind -eq 'Game' -or ($null -ne $k -and $k.Advice -eq 'Game')){ if($Signed){ return [pscustomobject]@{Label='Your call';Color='#7DD3FC'} }; return [pscustomobject]@{Label='Careful';Color='#F87171'} }
    if($null -ne $k -and $k.Label -notin @('ASUS software','HP software')){
        if($k.Advice -eq 'YourCall'){ if($NotSigned){ return [pscustomobject]@{Label='Careful';Color='#F87171'} }; return [pscustomobject]@{Label='Your call';Color='#7DD3FC'} }
        if($open){ return [pscustomobject]@{Label='Careful';Color='#F87171'} }
        return [pscustomobject]@{Label='Keep';Color='#F9A8D4'}
    }
    switch($Kind){
        {$_ -in @('Windows','Security','Hardware')} { if($open){ return [pscustomobject]@{Label='Careful';Color='#F87171'} }; return [pscustomobject]@{Label='Keep';Color='#F9A8D4'} }
        default { if($NotSigned){ return [pscustomobject]@{Label='Careful';Color='#F87171'} }; return [pscustomobject]@{Label='Your call';Color='#7DD3FC'} }
    }
}