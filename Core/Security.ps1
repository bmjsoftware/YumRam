#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.18.0: Security - is this PC protected, and is anything hiding where malware hides?
#
# Research (Docs/COMPETITIVE-REVIEW.md, November 2026):
#   - 5.28.7: YUMRAM has its own antivirus (real-time file and program checks, scanner, daily threat database,
#     ransomware guard) and its own free VPN; the Antivirus and VPN rows show those and only list other products
#     you already have (Windows Security Center) - nothing else is recommended or linked.
#   - Own threat check (no outside engine): the persistence places malware uses (MITRE ATT&CK T1547.001 Run keys /
#     Startup folder, T1053.005 scheduled tasks, T1543.003 services, T1546.003 WMI event subscriptions), a hijacked
#     hosts file or proxy, browser policies that force extensions. Like Sysinternals Autoruns / FRST, in plain words.
#     It only reports - nothing is deleted; "Startup apps" turns startup items off reversibly.
#   - Virus scans: YUMRAM's own scanner (Core\YumScan.ps1, 5.27.8 replaced ClamAV).
#   - Memory integrity is shown as "your call" only: it blocks undervolting tools such as ThrottleStop.

# Other VPN apps YUMRAM recognises (to say what is installed or connected - YUMRAM has its own VPN, so it does not
# recommend or open them; 5.28.7, user: "do it itself ... not rely on other programs").
$script:YumSecurityVpnApps=@(
    @{M='(?i)^Proton ?VPN';N='Proton VPN'}
    @{M='(?i)^Mullvad VPN';N='Mullvad VPN'}
    @{M='(?i)^WireGuard';N='WireGuard'}
    @{M='(?i)^Windscribe';N='Windscribe'}
    @{M='(?i)^NordVPN';N='NordVPN'}
    @{M='(?i)^ExpressVPN';N='ExpressVPN'}
    @{M='(?i)^Surfshark';N='Surfshark'}
    @{M='(?i)Private Internet Access';N='Private Internet Access'}
    @{M='(?i)^OpenVPN';N='OpenVPN'}
)

# 5.28.7: YUMRAM's own protection and VPN are what the page offers - no other products or their websites.
$script:YumSecurityAdvice=[ordered]@{
    Antivirus='YUMRAM''s own antivirus is built in and free, with no account: new files are checked as they arrive (Downloads, desktop, temporary and startup folders), programs are checked within a few seconds of starting (during a game, once it closes), the virus scanner uses a threat database updated every day, and the ransomware guard pauses a program that starts locking your files. Microsoft Defender, built into Windows, can keep running next to it.'
    Vpn='A VPN encrypts the internet traffic that goes through it, so others on a public Wi-Fi and your internet provider can''t read it. YUMRAM has its own free VPN on the VPN page: one click connects, with no account.'
}
function New-YumSecurityRow {
    param([string]$Area,[string]$Name,[string]$State,[string]$Text,[string]$Advice='',[string]$Action='',[string]$ActionText='',$Data=$null,[string]$StateText='',[switch]$NotMade)
    # NotMade (5.29.3, Q-064): the check gave no answer, so the simple view never counts it as fine.
    # State: Good / Warning / Bad / Info. Action: an id the page knows how to run (never runs by itself).
    if(-not $StateText){ $StateText=switch($State){'Good'{'Good'};'Warning'{'Worth a look'};'Bad'{'Fix this'};default{'Info'}} }
    [pscustomobject]@{Area=$Area;Name=$Name;State=$State;Text=$Text;Advice=$Advice;Action=$Action;ActionText=$ActionText;Data=$Data;StateText=$StateText;NotMade=[bool]$NotMade}
}


# ------------------------------------------------------------------ 5.29.3 (Q-021): what is really running, not what is switched on
# The Security page said "On" from the settings alone, also when the guard had never started. These read the real state.
# YUMRAM's window leaves the time of its timer's last turn in $script:Yum['WindowTickUtc'] (UI\MainWindow.ps1); the
# controller leaves LastGuardTick; the ransomware guard itself is in $script:Yum['RansomGuardObject'].
function Test-YumWindowTimerStopped {
    # $true: this is YUMRAM with its window, and the window's regular timer has not had a turn for over 90 seconds.
    # A turn that is still going on (a question it opened waits for an answer) is not a stopped timer.
    if($null -eq $script:Yum['UiTimer'] -or $null -eq $script:Yum['WindowTickUtc'] -or [bool]$script:Yum['WindowTickBusy']){ return $false }
    return (([datetime]::UtcNow-[datetime]$script:Yum['WindowTickUtc']).TotalSeconds -gt 90)
}
function Get-YumAppAgeSeconds { try{ return ((Get-Date)-[Diagnostics.Process]::GetCurrentProcess().StartTime).TotalSeconds }catch{ return 9999.0 } }
function Test-YumNamedLock {
    # $true when another program (or this one) holds that named lock open now. No access to it also means it is there.
    param([string]$Name,[switch]$Semaphore)
    $h=$null
    try{
        $there=$(if($Semaphore){ [Threading.Semaphore]::TryOpenExisting($Name,[ref]$h) }else{ [Threading.Mutex]::TryOpenExisting($Name,[ref]$h) })
        if($h){ $h.Dispose() }
        return [bool]$there
    }catch [UnauthorizedAccessException]{ return $true }catch{ return $false }
}
function Get-YumRealtimeState {
    # YUMRAM's own real-time check: Off / On / ProgramsOnly (new-file check switched off) / Starting / FilesStopped /
    # Stopped, and from the command line, where nothing runs in this process: AppClosed / AppOpen.
    if($script:Yum.Config['GuardEnabled'] -eq $false){ return 'Off' }
    $files=($script:Yum.Config['GuardFiles'] -ne $false)
    $last=[datetime]::MinValue; try{ $last=[datetime]$script:Yum['LastGuardTick'] }catch{}
    $idle=((Get-Date)-$last).TotalSeconds
    $watching=$false; try{ $fg=$script:Yum['FileGuard']; $watching=($null -ne $fg -and $null -ne $fg.Watch -and @($fg.Watch.Folders).Count -gt 0) }catch{}
    if($idle -le 180 -and ($watching -or -not $files)){ return $(if($files){'On'}else{'ProgramsOnly'}) }
    if($null -eq $script:Yum['UiTimer']){ return $(if(Test-YumNamedLock -Name 'Local\YUMRAM-V5-SingleInstance'){'AppOpen'}else{'AppClosed'}) }
    $new=((Get-YumAppAgeSeconds) -lt 60)
    if(-not $new -and $null -ne $script:Yum['GuardOnAt']){ $new=(((Get-Date)-[datetime]$script:Yum['GuardOnAt']).TotalSeconds -lt 30) }   # switched on just now
    if($new){ return 'Starting' }
    return $(if($idle -le 180){'FilesStopped'}else{'Stopped'})
}
function Get-YumRealtimeStateText {
    # The sentence for each state that is not Off / On / ProgramsOnly.
    param([string]$State)
    switch($State){
        'Starting'     { 'Starting: YUMRAM''s own antivirus begins to check within a minute.' }
        'FilesStopped' { 'Only partly running: programs are checked as they start, but YUMRAM''s own antivirus is not checking new files as they arrive. Press Restart YUMRAM.' }
        'Stopped'      { 'Not running: YUMRAM''s own antivirus is switched on, but it has stopped checking. Press Restart YUMRAM.' }
        'AppClosed'    { 'Not running: YUMRAM is closed, so YUMRAM''s own antivirus checks nothing. It runs while YUMRAM is open.' }
        'AppOpen'      { 'Switched on: YUMRAM''s own antivirus checks new files and programs while YUMRAM is open. Its Security page shows whether it is running right now.' }
        default        { '' }
    }
}
function New-YumRansomGuardRow {
    # The "Ransomware guard" line: "On" only when the guard is really running.
    param($Status=(Get-YumRansomGuardStatus),[object]$Problem=$script:Yum['RansomGuardProblem'],[bool]$TimerStopped=(Test-YumWindowTimerStopped))
    $advice='Ransomware usually locks every file it can reach, the decoys too. When a program locks a decoy file, YUMRAM pauses that program within moments and asks you what to do.'
    $what='hidden decoy files in Documents, Desktop and Pictures. A program that locks them is paused within moments and you choose what happens.'
    $restart='Press Restart YUMRAM.'
    if(-not $Status.On){ return (New-YumSecurityRow 'Protection' 'Ransomware guard' 'Warning' 'Off: there are no decoy files in Documents, Desktop and Pictures, so a program that starts locking your files is not paused.' $advice 'ransomon' 'Turn on ransomware guard') }
    if($Status.Running){
        if($TimerStopped){ return (New-YumSecurityRow 'Protection' 'Ransomware guard' 'Warning' ('Running, but the part of YUMRAM that asks you what to do has stopped. '+$restart) $advice 'restartapp' 'Restart YUMRAM') }
        $bad=@($Status.Folders | Where-Object { $_.State -in 'Degraded','Unavailable' })
        if($bad.Count){ return (New-YumSecurityRow 'Protection' 'Ransomware guard' 'Warning' ('Running, but changes can be missed right now in {0} ({1}).' -f $bad[0].Folder,([string]$bad[0].Detail).TrimEnd('.')) $advice) }
        return (New-YumSecurityRow 'Protection' 'Ransomware guard' 'Good' ('On: '+$what) $advice)
    }
    $elsewhere=Test-YumNamedLock -Name 'Local\YUMRAM-RansomGuard' -Semaphore
    if($null -eq $script:Yum['UiTimer']){   # the command line: the guard runs in YUMRAM's window, not here
        if($elsewhere){ return (New-YumSecurityRow 'Protection' 'Ransomware guard' 'Good' ('On: '+$what) $advice) }
        return (New-YumSecurityRow 'Protection' 'Ransomware guard' 'Warning' 'Not running: it is switched on, but it runs only while YUMRAM is open.' $advice)
    }
    if($elsewhere -and [string]$Problem -eq 'another'){ return (New-YumSecurityRow 'Protection' 'Ransomware guard' 'Good' ('On, in your other YUMRAM window: '+$what) $advice) }
    if($TimerStopped){ return (New-YumSecurityRow 'Protection' 'Ransomware guard' 'Warning' ('Not running: the part of YUMRAM that starts it has stopped. '+$restart) $advice 'restartapp' 'Restart YUMRAM') }
    if([string]$Problem -eq 'another'){ return (New-YumSecurityRow 'Protection' 'Ransomware guard' 'Warning' 'Not running: another YUMRAM window ran it and has closed. This one takes over within 10 minutes, or right away with the button.' $advice 'ransomon' 'Start it now') }
    if([string]$Problem){ return (New-YumSecurityRow 'Protection' 'Ransomware guard' 'Warning' ('Not running: {0}. YUMRAM tries again every 10 minutes.' -f ([string]$Problem).TrimEnd('.')) $advice 'ransomon' 'Try again now') }
    if(Test-YumRansomGuardLate){ return (New-YumSecurityRow 'Protection' 'Ransomware guard' 'Warning' 'Not running: it did not start. Press Start it now.' $advice 'ransomon' 'Start it now') }
    return (New-YumSecurityRow 'Protection' 'Ransomware guard' 'Info' 'Starting: it comes on about 20 seconds after YUMRAM opens.' $advice -StateText 'Starting')
}
function ConvertFrom-YumProductState {
    # Windows Security Center productState: bits 12-15 scanner on (1 or 3), bits 4-7 definitions out of date.
    param([uint32]$State)
    $scanner=($State -shr 12) -band 0xF; $defs=($State -shr 4) -band 0xF
    [pscustomobject]@{On=($scanner -eq 1 -or $scanner -eq 3);UpToDate=($defs -eq 0)}
}

function Get-YumAntivirusProducts {
    # Every antivirus registered with Windows Security Center (Bitdefender, ESET, Norton, Defender...).
    $out=@()
    try{
        foreach($p in @(Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName AntiVirusProduct -ErrorAction Stop)){
            $s=ConvertFrom-YumProductState ([uint32]$p.productState)
            $out+=[pscustomobject]@{Name=[string]$p.displayName;On=$s.On;UpToDate=$s.UpToDate;Exe=[string]$p.pathToSignedProductExe;IsMicrosoft=([string]$p.displayName -match '(?i)Windows Defender|Microsoft Defender')}
        }
    }catch{}
    return $out
}

function New-YumAntivirusRow {
    # The "Antivirus" line. 5.29.3 (Q-021): its own function, so an open Security page can renew it without the slow checks.
    param([object[]]$Products=@())
    # 5.28.8 (group 7, 1b): YUMRAM Guard counts as the antivirus - Bad (the red warning bar) only when it is off and no other
    # antivirus is on; the button says what it does: Turn on protection (turning on is safe, so no question first).
    # --- Antivirus: YUMRAM's own (5.28.7, user: "do it itself") - real-time file check + program check (YUMRAM Guard),
    # the scanner and the ransomware guard. Other antivirus programs registered with Windows are listed, never offered.
    $av=@($Products | Where-Object { $null -ne $_ })
    $on=@($av | Where-Object On)
    $yOn=($script:Yum.Config['GuardEnabled'] -ne $false -and $script:Yum.Config['GuardFiles'] -ne $false)
    # 5.28.7 (QA #45): say which part is off. GuardEnabled is the master switch (off = nothing is checked, Guard.ps1);
    # with it on, the Security page can turn off just the new-file checks (ClamWatch).
    $yOffPart=if($script:Yum.Config['GuardEnabled'] -eq $false){'YUMRAM''s own real-time protection is off.'}else{'YUMRAM does not check new files as they arrive (that part of its protection is off).'}
    $third=@($on | Where-Object { -not $_.IsMicrosoft })
    $stale=@($on | Where-Object { -not $_.UpToDate })
    $names=@($on | ForEach-Object { if($_.IsMicrosoft){'Microsoft Defender (built into Windows)'}else{$_.Name} })
    $also=$(if($names.Count){' Also on: {0}.{1}' -f ($names -join ', '),$(if($stale.Count){' Its virus list is out of date - open it and update.'}else{''})}else{''})
    $clash=$(if($third.Count -gt 1){' Two other real-time antivirus programs fight each other and slow the PC - keep one.'}else{''})
    # 5.29.3 (Q-021): switched on is not the same as running (Get-YumRealtimeState).
    $rt=Get-YumRealtimeState
    if($yOn -and $rt -eq 'On' -and (Test-YumWindowTimerStopped)){
        return (New-YumSecurityRow 'Protection' 'Antivirus' 'Warning' ('YUMRAM''s own antivirus is checking, but the part of YUMRAM that shows its warnings has stopped. Press Restart YUMRAM.'+$also+$clash) $script:YumSecurityAdvice.Antivirus 'restartapp' 'Restart YUMRAM')
    } elseif($yOn -and $rt -ne 'On'){
        $st=switch($rt){ 'Starting'{'Info'} 'AppOpen'{$(if($clash -or $stale.Count){'Warning'}else{'Good'})} 'AppClosed'{'Warning'} default{$(if($on.Count){'Warning'}else{'Bad'})} }
        return (New-YumSecurityRow 'Protection' 'Antivirus' $st ((Get-YumRealtimeStateText -State $rt)+$also+$clash) $script:YumSecurityAdvice.Antivirus $(if($rt -in 'Stopped','FilesStopped'){'restartapp'}else{''}) $(if($rt -in 'Stopped','FilesStopped'){'Restart YUMRAM'}else{''}) -StateText $(if($rt -eq 'Starting'){'Starting'}else{''}))
    } elseif($yOn){
        return (New-YumSecurityRow 'Protection' 'Antivirus' $(if($clash -or $stale.Count){'Warning'}else{'Good'}) ('On: YUMRAM''s own antivirus checks new files as they arrive and programs as they start.'+$also+$clash) $script:YumSecurityAdvice.Antivirus)
    } elseif($on.Count){
        return (New-YumSecurityRow 'Protection' 'Antivirus' 'Warning' ($yOffPart+$also+$clash) $script:YumSecurityAdvice.Antivirus 'guardon' 'Turn on YUMRAM protection')
    } else {
        # 5.28.9 (TODO 170): the red row counts YUMRAM's own protection and its one button turns it on (the 'guardon' action).
        return (New-YumSecurityRow 'Protection' 'Antivirus' $(if($yOffPart -like '*real-time protection is off.'){'Bad'}else{'Warning'}) $(if($yOffPart -like '*real-time protection is off.'){'YUMRAM''s own real-time protection is off: new files are not checked as they arrive, and programs are not checked as they start.'}else{$yOffPart}) $script:YumSecurityAdvice.Antivirus 'guardon' 'Turn on YUMRAM protection')
    }
}

function Get-YumSecurityChecks {
    # The status rows. Read-only, ~1-3 s (runs in the background). Works without administrator; a few details need it.
    $rows=New-Object System.Collections.Generic.List[object]
    # 5.27.5: inline check - the Security page's background runspace does not load Core\Native.ps1, so
    # Test-YumIsElevated was missing there and the exclusions line never showed, even as administrator.
    $admin=$false; try{ $admin=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) }catch{}
    # Kept for New-YumAntivirusRow on an open Security page.
    $script:Yum['AvProducts']=@(Get-YumAntivirusProducts)
    [void]$rows.Add((New-YumAntivirusRow -Products @($script:Yum['AvProducts'])))
    # 5.28.8 (QA): no Microsoft Defender rows any more (real-time scanning, tamper protection, PUA, folder lock, boost,
    # exclusions) - YUMRAM is the antivirus (Defender and ClamAV retired 2026-12-06). Defender, when on, is named in the
    # Antivirus line above; a boost YUMRAM made earlier can still be undone (Get-YumDefenderUndoRow, UI\SecurityPage.ps1).
    # 5.27.9: YUMRAM's own ransomware guard (Core\RansomGuard.ps1).
    # 5.28.9 (TODO 170): off has its own Turn on button (the 'ransomon' action, Enable-YumRansomGuard).
    # 5.29.3 (Q-021): "On" only when the guard is really running (New-YumRansomGuardRow).
    try{ [void]$rows.Add((New-YumRansomGuardRow)) }catch{}
    # 5.29.3 (D-041): a check that failed used to leave its line out, and Health check then said "Protection is on". Now it says so.
    $none={ param([string]$Area,[string]$Name) [void]$rows.Add((New-YumSecurityRow $Area $Name 'Info' 'Not checked: Windows gave YUMRAM no answer.' 'Press Check again. If it stays like this, restart the PC.' -NotMade)) }
    # --- Firewall
    # 5.29.3: the switches say "on" even when the firewall's service has been stopped, and then nothing is blocked. With the
    # service stopped the switches may not answer at all, so it is asked first and counts in both cases (Q-118).
    $svc=$null; try{ $svc=[string](Get-Service -Name MpsSvc -ErrorAction Stop).Status }catch{}
    $still={ param([string]$Text) [void]$rows.Add((New-YumSecurityRow 'Protection' 'Firewall' 'Bad' $Text 'Restart the PC. If it says this again, open the firewall settings: they show what is wrong.' 'open:windowsdefender://network' 'Open firewall settings')) }
    try{
        $fw=@(Get-NetFirewallProfile -ErrorAction Stop)
        $off=@($fw | Where-Object { -not $_.Enabled } | ForEach-Object { [string]$_.Name })
        if(-not $fw.Count){ throw 'no profiles' }
        if(-not $off.Count -and -not $svc){ [void]$rows.Add((New-YumSecurityRow 'Protection' 'Firewall' 'Info' 'Switched on. Windows did not say whether it is running.' 'Press Check again.' 'open:windowsdefender://network' 'Open firewall settings' -NotMade)) }
        elseif(-not $off.Count -and $svc -ne 'Running'){ & $still 'Not running: it is switched on, but Windows'' firewall service is stopped.' } else {
        [void]$rows.Add((New-YumSecurityRow 'Protection' 'Firewall' $(if($off.Count){'Bad'}else{'Good'}) $(if($off.Count){'Off for: '+($off -join ', ')+'.'}else{'On for every network (home, work and public Wi-Fi).'}) $(if($off.Count){'Turn it back on - it blocks attacks from the network.'}else{''}) 'open:windowsdefender://network' 'Open firewall settings')) }
    }catch{ if($svc -and $svc -ne 'Running'){ & $still 'Not running: Windows'' firewall service is stopped.' }else{ & $none 'Protection' 'Firewall' } }
    # --- Administrator prompts
    try{
        $sys=Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -ErrorAction Stop
        $uac=[int]$sys.EnableLUA; $level=$(if($null -ne $sys.PSObject.Properties['ConsentPromptBehaviorAdmin']){[int]$sys.ConsentPromptBehaviorAdmin}else{5})
        $st=if($uac -ne 1){'Bad'}elseif($level -eq 0){'Bad'}else{'Good'}
        [void]$rows.Add((New-YumSecurityRow 'Windows' 'Administrator prompts (UAC)' $st $(if($uac -ne 1){'Off: any program can change Windows without asking.'}elseif($level -eq 0){'Set to "never notify": programs get administrator rights silently.'}else{'On: programs must ask before changing Windows.'}) $(if($st -ne 'Good'){'Set User Account Control back to the default level.'}else{''}) 'open:useraccountcontrolsettings' 'Open the setting'))
    }catch{ & $none 'Windows' 'Administrator prompts (UAC)' }
    # --- Secure Boot, disk encryption, memory integrity
    try{ $sb=(Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State' -ErrorAction Stop).UEFISecureBootEnabled
         [void]$rows.Add((New-YumSecurityRow 'Windows' 'Secure Boot' $(if([int]$sb -eq 1){'Good'}else{'Warning'}) $(if([int]$sb -eq 1){'On: only signed software can start before Windows (stops boot-level malware).'}else{'Off: turn it on in the BIOS/UEFI settings.'}))) }catch [Management.Automation.ItemNotFoundException]{}catch{ & $none 'Windows' 'Secure Boot' }   # not there: an older PC without it
    try{
        $shell=New-Object -ComObject Shell.Application
        $bl=$shell.NameSpace(($env:SystemDrive+'\')).Self.ExtendedProperty('System.Volume.BitLockerProtection')
        # 1 = on, 2 = off, 3 = encrypting/decrypting or suspended, $null = not available on this edition/PC.
        $txt=switch([int]$bl){1{'On: the Windows drive is encrypted, which helps keep your files private if the PC is stolen.'};3{'Paused or in progress.'};2{'Off: anyone with the drive can read your files.'};default{'Not available on this PC.'}}
        [void]$rows.Add((New-YumSecurityRow 'Windows' 'Disk encryption' $(switch([int]$bl){1{'Good'};2{'Warning'};default{'Info'}}) $txt $(if([int]$bl -eq 2){'Laptops: turn on Device encryption / BitLocker (Settings > Privacy & security). Keep the recovery key somewhere safe.'}else{''}) 'open:ms-settings:deviceencryption' 'Open the setting'))
    }catch{ & $none 'Windows' 'Disk encryption' }
    try{
        $hv=Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' -ErrorAction SilentlyContinue
        $on2=($null -ne $hv -and [int]$hv.Enabled -eq 1)
        # 5.29.3: switched on is not yet running (it starts at the next restart, and not at all on some PCs).
        $live=$null; if($on2){ try{ $live=(@((Get-CimInstance -Namespace 'root\Microsoft\Windows\DeviceGuard' -ClassName Win32_DeviceGuard -OperationTimeoutSec 10 -ErrorAction Stop).SecurityServicesRunning) -contains 2) }catch{} }
        [void]$rows.Add((New-YumSecurityRow 'Windows' 'Memory integrity (core isolation)' 'Info' $(if(-not $on2){'Off.'}elseif($null -eq $live){'Switched on. Windows did not say whether it is running.'}elseif($live){'On.'}else{'Switched on, but not running. It starts after Windows restarts, if this PC can use it.'}) 'Your call. It makes kernel malware harder, but it also blocks undervolting / overclocking tools such as ThrottleStop and some old drivers. If you tune your CPU or GPU, leaving it off is normal.' 'open:windowsdefender://coreisolation' 'Open the setting'))
    }catch{}
    # --- Network exposure
    try{ $rdp=[int](Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' -ErrorAction Stop).fDenyTSConnections
         [void]$rows.Add((New-YumSecurityRow 'Network' 'Remote Desktop' $(if($rdp -eq 0){'Warning'}else{'Good'}) $(if($rdp -eq 0){'On: this PC accepts remote sign-ins from the network.'}else{'Off: nobody can sign in to this PC remotely.'}) $(if($rdp -eq 0){'Turn it off unless you use it (scammers and attackers target it).'}else{''}) $(if($rdp -eq 0){'open:ms-settings:remotedesktop'}else{''}) $(if($rdp -eq 0){'Open the setting'}else{''}))) }catch{ & $none 'Network' 'Remote Desktop' }
    try{ $smb=Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\mrxsmb10' -ErrorAction SilentlyContinue
         if($null -ne $smb){ [void]$rows.Add((New-YumSecurityRow 'Network' 'Old file sharing (SMBv1) on this PC' $(if([int]$smb.Start -ne 4){'Bad'}else{'Good'}) $(if([int]$smb.Start -ne 4){'This PC''s own setting: SMBv1 is installed and can run - the old protocol WannaCry spread through. (Read from Windows on this PC only.)'}else{'SMBv1 is installed but disabled.'}) $(if([int]$smb.Start -ne 4){'Remove "SMB 1.0/CIFS File Sharing Support" in Windows Features.'}else{''}))) } }catch{}
    # --- Updates
    try{
        $last=@(Get-HotFix -ErrorAction Stop | Where-Object { $_.InstalledOn } | Sort-Object InstalledOn -Descending | Select-Object -First 1)
        if($last.Count){ $days=[int]((Get-Date)-[datetime]$last[0].InstalledOn).TotalDays
            [void]$rows.Add((New-YumSecurityRow 'Windows' 'Windows updates' $(if($days -gt 60){'Bad'}elseif($days -gt 35){'Warning'}else{'Good'}) ('Last update installed {0} ({1} days ago).' -f ([datetime]$last[0].InstalledOn).ToString('d MMM yyyy'),$days) $(if($days -gt 35){'Open Windows Update and install what is waiting. Updates close security holes.'}else{''}) 'open:ms-settings:windowsupdate' 'Open Windows Update')) }
        else{ & $none 'Windows' 'Windows updates' }
    }catch{ & $none 'Windows' 'Windows updates' }
    # --- VPN
    foreach($r in @(Get-YumVpnStatus)){ [void]$rows.Add($r) }
    return $rows.ToArray()
}

function Get-YumVpnAdapterKind {
    # 5.28.6 (GitHub #38): what a network adapter is. Tailscale and ZeroTier are private networks between your own
    # devices, not privacy VPNs - web traffic does not go through them - so they never count as "Protected by your VPN
    # app". Pure (tested): 'Vpn', 'Private' or ''.
    param([string]$Text,[string]$Type='')
    if($Text -match '(?i)\b(tailscale|zerotier)\b'){ return 'Private' }
    if($Type -eq 'Ppp' -or $Text -match '(?i)\b(vpn|yumram|wireguard|wintun|openvpn|tap-windows|proton|nordlynx|mullvad|expressvpn|surfshark|windscribe)\b'){ return 'Vpn' }
    return ''
}

function Get-YumNetworkSeen {
    # 5.29.3 (Q-043): which connections are up and which one websites use, as one text. The VPN page compares it with the last
    # one: when another VPN app goes on or off, it reads its lines again. Kept in memory only. A connected UDP socket sends
    # nothing; Windows only says which address it would use.
    $up=@(); $web=''
    try{ $up=@([System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() | Where-Object { [string]$_.OperationalStatus -eq 'Up' } | ForEach-Object { '{0}/{1}' -f $_.Id,$_.Name } | Sort-Object) }catch{ return '' }
    $s=$null
    try{
        $s=New-Object Net.Sockets.Socket([Net.Sockets.AddressFamily]::InterNetwork,[Net.Sockets.SocketType]::Dgram,[Net.Sockets.ProtocolType]::Udp)
        $s.Connect('1.1.1.1',53); $web=[string]$s.LocalEndPoint.Address
    }catch{}finally{ if($null -ne $s){ $s.Dispose() } }
    return ((@($up)+@($web)) -join '|')
}

function Get-YumWebSources {
    # 5.29.3 (Q-109): the PC's own address Windows would use for websites, asked for a few addresses spread over the internet
    # (some VPNs carry only part of it). A connected UDP socket sends nothing. V6 is '' when there is no IPv6 way out.
    $ask={ param([Net.Sockets.AddressFamily]$Family,[string]$To)
        $s=$null
        try{ $s=New-Object Net.Sockets.Socket($Family,[Net.Sockets.SocketType]::Dgram,[Net.Sockets.ProtocolType]::Udp); $s.Connect($To,443); ([string]$s.LocalEndPoint.Address -split '%')[0] }catch{ '' }finally{ if($null -ne $s){ $s.Dispose() } }
    }
    $v4=@(foreach($to in '23.1.1.1','52.1.1.1','104.16.1.1','142.250.1.1','151.101.1.1','199.1.1.1'){ & $ask ([Net.Sockets.AddressFamily]::InterNetwork) $to })
    return [pscustomobject]@{V4=@($v4 | Where-Object { $_ });V6=[string](& $ask ([Net.Sockets.AddressFamily]::InterNetworkV6) '2606:4700:4700::1111')}
}

function Get-YumUpAdapters {
    # The connections that are up, with their own addresses.
    return @(foreach($n in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()){
        if([string]$n.OperationalStatus -ne 'Up'){ continue }
        $ip=$null; try{ $ip=$n.GetIPProperties() }catch{}
        [pscustomobject]@{Name=[string]$n.Name;Description=[string]$n.Description;Type=[string]$n.NetworkInterfaceType;Addresses=@(if($ip){ $ip.UnicastAddresses | ForEach-Object { ([string]$_.Address -split '%')[0] } })}
    })
}

function Get-YumVpnReach {
    # Pure (tested): do websites go through a VPN that is up? 'All', 'Part', 'None', 'Unknown', or 'AllButIPv6': IPv4 goes
    # through it, and IPv6 has a way around it. '' = no VPN is up.
    param([object[]]$Adapters,$Sources)
    $vpn=@($Adapters | Where-Object { $null -ne $_ -and (Get-YumVpnAdapterKind -Text ('{0} {1}' -f $_.Name,$_.Description) -Type ([string]$_.Type)) -eq 'Vpn' })
    if(-not $vpn.Count){ return '' }
    $own=@($vpn | ForEach-Object { if($_.PSObject.Properties['Addresses']){ $_.Addresses } } | Where-Object { $_ })
    $v4=@(if($null -ne $Sources){ $Sources.V4 | Where-Object { $_ } })
    if(-not $own.Count -or -not $v4.Count){ return 'Unknown' }
    $through=@($v4 | Where-Object { $own -contains $_ }).Count
    if($through -eq 0){ return 'None' }
    if($through -lt $v4.Count){ return 'Part' }
    if([string]$Sources.V6 -and $own -notcontains [string]$Sources.V6){ return 'AllButIPv6' }
    return 'All'
}

function Get-YumVpnWebReach { try{ return (Get-YumVpnReach -Adapters @(Get-YumUpAdapters) -Sources (Get-YumWebSources)) }catch{ return 'Unknown' } }

function Get-YumVpnStatus {
    # Connected VPN tunnels (any brand) and VPN apps installed but not connected.
    # 5.28.6 (GitHub #38): -Adapters (@{Name;Description;Type}) and -Programs let the tests pass their own. Tailscale /
    # ZeroTier alone are an Info line (a private network), never "Connected".
    # 5.29.3 (Q-109): a VPN that is up is Good only when websites really go through it (a work VPN carries only work).
    # -Sources: see Get-YumWebSources; made-up adapters without it are only named, not judged. -Conn: the last connection check -
    # when it found no IPv6, nothing goes around the VPN that way.
    param([object[]]$Adapters=$null,[object[]]$Programs=$null,$Sources=$null,$Conn=$null)
    $rows=@()
    $up=@(); $priv=@(); $reach='All'
    try{
        if($null -eq $Adapters){ $Adapters=@(Get-YumUpAdapters); if($null -eq $Sources){ $Sources=Get-YumWebSources } }
        if($null -ne $Sources){ $reach=Get-YumVpnReach -Adapters $Adapters -Sources $Sources }
        if($reach -eq 'AllButIPv6' -and $null -ne $Conn -and $Conn.PSObject.Properties['Ip6'] -and [bool]$Conn.Ok -and -not [string]$Conn.Ip6){ $reach='All' }
        foreach($n in @($Adapters)){
            $t=('{0} {1}' -f $n.Name,$n.Description)
            switch(Get-YumVpnAdapterKind -Text $t -Type ([string]$n.Type)){
                'Vpn' { $up+=[string]$n.Description }
                'Private' { $priv+=$(if($t -match '(?i)zerotier'){'ZeroTier'}else{'Tailscale'}) }
            }
        }
    }catch{}
    $priv=@($priv | Select-Object -Unique)
    $privNote=$(if($priv.Count){' {0} is on too: a private network between your own devices, not a privacy VPN - web traffic does not go through it.' -f ($priv -join ' and ')}else{''})
    $apps=@()
    try{ if($null -eq $Programs){ $Programs=@(Get-YumInstalledPrograms) }; foreach($p in @($Programs)){ foreach($v in $script:YumSecurityVpnApps){ if([string]$p.Name -match $v.M){ $apps+=[pscustomobject]@{Name=$v.N;Exe=[string]$p.DisplayIcon;Location=[string]$p.InstallLocation} } } } }catch{}
    $apps=@($apps | Sort-Object Name -Unique)
    if($up.Count){
        $names=(($up | Select-Object -Unique) -join ', ')
        $say=$(switch($reach){
            'Part'{ @('Info','Part of traffic',' Only part of what this PC sends goes through it. Some websites use your normal connection.') }
            'None'{ @('Info','Not for websites',' Websites do not go through it, they use your normal connection. That is usual for a work or school VPN.') }
            'AllButIPv6'{ @('Info','Check IPv6',' Websites go through it, but this PC also has an IPv6 connection beside it. Many VPN apps block that themselves. Press "Check my connection" to be sure.') }
            'Unknown'{ @('Info','Not sure',' YUMRAM could not see whether websites go through it. Press "Check my connection".') }
            default{ @('Good','Good','') }
        })
        $rows+=New-YumSecurityRow 'Network' 'VPN' $say[0] (('Connected: {0}.' -f $names)+$say[2]) $script:YumSecurityAdvice.Vpn -StateText $say[1] -Data ([pscustomobject]@{Reach=$reach})
    } elseif($apps.Count){
        $rows+=New-YumSecurityRow 'Network' 'VPN' 'Info' (('Not connected. {0} is installed too.' -f (($apps | ForEach-Object Name) -join ', '))+$privNote) ('Connect on public Wi-Fi (cafés, hotels, airports) or whenever you want privacy. '+$script:YumSecurityAdvice.Vpn) 'openvpn' 'Open YUMRAM VPN ›'
    } elseif($priv.Count){
        $rows+=New-YumSecurityRow 'Network' 'VPN' 'Info' ('{0} is on: a private network between your own devices, not a privacy VPN. Web traffic does not go through it, so websites and your internet provider still see your own connection.' -f ($priv -join ' and ')) ('It connects your own PCs and phones to each other. To hide your browsing on public Wi-Fi, use a VPN as well. '+$script:YumSecurityAdvice.Vpn) 'openvpn' 'Open YUMRAM VPN ›' $null 'Private network'
    } else {
        $rows+=New-YumSecurityRow 'Network' 'VPN' 'Info' 'Not connected.' $script:YumSecurityAdvice.Vpn 'openvpn' 'Open YUMRAM VPN ›'
    }
    return $rows
}

# ------------------------------------------------------------------ own threat check
$script:YumThreatPathRx='(?i)\\(AppData\\Local\\Temp|Windows\\Temp|Downloads|Users\\Public|\$Recycle\.Bin|ProgramData)\\[^\\]+\.(exe|dll|scr|bat|cmd|vbs|js|ps1|hta)\b|\\AppData\\Roaming\\[^\\]+\.(exe|dll|scr|vbs|js|ps1|hta)\b'
# 5.28.8 (GitHub #58): "/", an en dash, em dash or horizontal bar work as PowerShell's option dash too.
$script:YumThreatCmdRx='(?i)(powershell|pwsh)(\.exe)?\b.*\s[-/–—―](e|ec|en|enc|enco|encod|encodedcommand)\s|\bmshta(\.exe)?\b.*(http|javascript|vbscript)|\bregsvr32(\.exe)?\b.*/i:\s*http|\brundll32(\.exe)?\b.*javascript|\bcertutil(\.exe)?\b.*-urlcache|\bbitsadmin(\.exe)?\b.*/transfer|(wscript|cscript)(\.exe)?\b.*\\(Temp|AppData|Downloads)\\'

function Test-YumThreatCommand {
    # Why a startup command looks like malware ('' = it does not). Pure text check, used by the tests too.
    param([string]$Command)
    if([string]::IsNullOrWhiteSpace($Command)){ return '' }
    $Command=$Command.Replace('^','')   # 5.28.8 (#58): cmd drops carets ("p^owershell -e^nc"), so read it the way cmd does
    if($Command -match $script:YumThreatCmdRx){ return 'runs a hidden or downloaded script (a trick malware uses)' }
    if($Command -match $script:YumThreatPathRx){ return 'starts a program straight from a temporary, download or shared folder (where malware drops itself)' }
    return ''
}

function Get-YumFileSigner {
    param([string]$Path)
    try{ $s=Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop; if($s.Status -eq 'Valid'){ return ([string]$s.SignerCertificate.Subject -replace '^CN="?([^",]+).*$','$1') } }catch{}
    return ''
}

function Get-YumExeFromCommand {
    param([string]$Command)
    $c=[Environment]::ExpandEnvironmentVariables($Command.Trim())
    if($c.StartsWith('"')){ $e=$c.IndexOf('"',1); if($e -gt 1){ return $c.Substring(1,$e-1) } }
    $m=[regex]::Match($c,'(?i)^(.+?\.(exe|com|bat|cmd|vbs|js|ps1|scr))(\s|$)'); if($m.Success){ return $m.Groups[1].Value }
    return ($c -split '\s+')[0]
}

function Get-YumThreatFindings {
    # Looks where malware hides. Returns findings with Severity (High / Medium / Low), Where, What, Why. Read-only.
    # 5.29.3 (D-041): one with Severity "Unread" names the places that could not be read: nothing found there is no answer.
    $out=New-Object System.Collections.Generic.List[object]; $unread=New-Object System.Collections.Generic.List[string]
    function Add-Unread([string]$What){ if(-not $unread.Contains($What)){ [void]$unread.Add($What) } }
    function Add-Finding([string]$Sev,[string]$Where,[string]$What,[string]$Why,[string]$Path=''){ [void]$out.Add([pscustomobject]@{Severity=$Sev;Where=$Where;What=$What;Why=$Why;Path=$Path}) }
    # 1. Run / RunOnce keys and Startup folders (T1547.001).
    foreach($k in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run','HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce','HKLM:\Software\Microsoft\Windows\CurrentVersion\Run','HKLM:\Software\Microsoft\Windows\CurrentVersion\RunOnce','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'){
        try{
            $props=Get-ItemProperty -Path $k -ErrorAction Stop
            foreach($p in $props.PSObject.Properties){
                if($p.Name -like 'PS*'){continue}
                $cmd=[string]$p.Value; $why=Test-YumThreatCommand $cmd
                if($why){ $exe=Get-YumExeFromCommand $cmd; $sig=if([IO.File]::Exists($exe)){Get-YumFileSigner $exe}else{''}
                    Add-Finding $(if($sig){'Low'}else{'High'}) ('Starts with Windows ({0})' -f ($k -replace '^HK(CU|LM):\\Software\\','')) ('{0}: {1}' -f $p.Name,$cmd) ($why+$(if($sig){" - but it is signed by $sig"}else{' and it is not signed'})) $exe }
            }
        }catch [Management.Automation.ItemNotFoundException]{}catch{ Add-Unread 'programs that start with Windows' }
    }
    foreach($dir in @([Environment]::GetFolderPath('Startup'),[Environment]::GetFolderPath('CommonStartup'))){
        try{ foreach($f in [IO.Directory]::GetFiles($dir)){
            $ext=[IO.Path]::GetExtension($f).ToLowerInvariant()
            if($ext -in '.vbs','.js','.jse','.wsf','.hta','.ps1','.bat','.cmd','.scr'){ Add-Finding 'Medium' 'Startup folder' ([IO.Path]::GetFileName($f)) 'a script that runs at every sign-in (normal programs use shortcuts here)' $f }
            elseif($ext -eq '.lnk'){ try{ $t=(New-Object -ComObject WScript.Shell).CreateShortcut($f); $why=Test-YumThreatCommand ('"{0}" {1}' -f $t.TargetPath,$t.Arguments); if($why){ Add-Finding 'High' 'Startup folder' ([IO.Path]::GetFileName($f)) $why $t.TargetPath } }catch{ Add-Unread 'shortcuts in the Startup folder' } }
        } }catch [IO.DirectoryNotFoundException]{}catch{ if($dir){ Add-Unread 'the Startup folder' } }
    }
    # 2. Scheduled tasks outside Microsoft's own folder (T1053.005).
    try{
        $tasks=@(Get-ScheduledTask -ErrorAction SilentlyContinue); if(-not $tasks.Count){ Add-Unread 'scheduled tasks' }   # Windows always has some
        foreach($t in @($tasks | Where-Object { $_.TaskPath -notlike '\Microsoft\*' -and $_.State -ne 'Disabled' })){
            foreach($a in @($t.Actions)){
                if(-not $a.PSObject.Properties['Execute']){continue}
                $cmd=('"{0}" {1}' -f [Environment]::ExpandEnvironmentVariables([string]$a.Execute),[string]$a.Arguments); $why=Test-YumThreatCommand $cmd
                if($why){ $exe=[Environment]::ExpandEnvironmentVariables([string]$a.Execute); $sig=if([IO.File]::Exists($exe)){Get-YumFileSigner $exe}else{''}
                    Add-Finding $(if($sig){'Low'}else{'High'}) 'Scheduled task' ('{0}{1}' -f $t.TaskPath,$t.TaskName) ($why+$(if($sig){" - signed by $sig"}else{''})) $exe }
            }
        }
    }catch{ Add-Unread 'scheduled tasks' }
    # 3. Services running from user / temp folders (T1543.003).
    try{
        foreach($s in @(Get-CimInstance -ClassName Win32_Service -ErrorAction Stop)){
            $pn=[string]$s.PathName; if(-not $pn){continue}
            if($pn -match '(?i)\\(Users\\[^\\]+\\(AppData|Downloads|Desktop)|Windows\\Temp|ProgramData\\[^\\]+\.exe)'){
                $exe=Get-YumExeFromCommand $pn; $sig=if([IO.File]::Exists($exe)){Get-YumFileSigner $exe}else{''}
                Add-Finding $(if($sig){'Low'}else{'High'}) 'Windows service' ('{0} ({1})' -f $s.DisplayName,$s.Name) ('a service that runs from a user or temporary folder'+$(if($sig){" - signed by $sig"}else{' and is not signed'})) $exe
            }
        }
    }catch{ Add-Unread 'services' }
    # 4. WMI event subscriptions that run commands or scripts (T1546.003) - almost never legitimate on a home PC.
    try{
        foreach($c in @(Get-CimInstance -Namespace 'root/subscription' -ClassName __EventConsumer -ErrorAction Stop)){
            $cls=[string]$c.CimClass.CimClassName
            if($cls -in 'CommandLineEventConsumer','ActiveScriptEventConsumer'){
                $what=if($cls -eq 'CommandLineEventConsumer'){[string]$c.CommandLineTemplate}else{'script: '+([string]$c.ScriptText).Substring(0,[Math]::Min(80,([string]$c.ScriptText).Length))}
                if($c.Name -match '(?i)^SCM Event Log Consumer$'){continue}
                Add-Finding 'High' 'Hidden WMI trigger' ('{0}: {1}' -f $c.Name,$what) 'a hidden trigger that runs a command by itself - a classic way malware survives restarts'
            }
        }
    }catch{ Add-Unread 'hidden WMI triggers' }
    # 5. Hosts file redirecting well-known sites.
    try{
        $hosts=Join-Path $env:windir 'System32\drivers\etc\hosts'
        foreach($line in [IO.File]::ReadAllLines($hosts)){
            $l=$line.Trim(); if(-not $l -or $l.StartsWith('#')){continue}
            $parts=$l -split '\s+'; if($parts.Count -lt 2){continue}
            $ip=$parts[0]; $names=$parts[1..($parts.Count-1)] | Where-Object { $_ -notmatch '^#' }
            foreach($n in $names){
                if($n -match '(?i)(^|\.)(google|bing|microsoft|windowsupdate|update\.microsoft|bitdefender|malwarebytes|eset|kaspersky|avast|norton|mcafee|paypal|bank|amazon|apple|facebook|steam|discord|virustotal)\.' -and $ip -notin '0.0.0.0','127.0.0.1','::1'){
                    Add-Finding 'High' 'hosts file' ('{0} -> {1}' -f $n,$ip) 'sends a well-known site to a different address (used to fake bank or update sites)' $hosts
                }
            }
        }
    }catch [IO.FileNotFoundException]{}catch{ Add-Unread 'the hosts file' }
    # 6. A proxy or proxy script set for your account (redirects all web traffic).
    try{
        $is=Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction Stop
        if($is.PSObject.Properties['ProxyEnable'] -and [int]$is.ProxyEnable -eq 1 -and $is.PSObject.Properties['ProxyServer'] -and [string]$is.ProxyServer){ Add-Finding 'Medium' 'Web proxy' ([string]$is.ProxyServer) 'all your web traffic goes through this proxy - fine if you or your work set it up, a hijack if not' }
        if($is.PSObject.Properties['AutoConfigURL'] -and [string]$is.AutoConfigURL){ Add-Finding 'Medium' 'Web proxy script' ([string]$is.AutoConfigURL) 'a script decides where your web traffic goes - fine at work, a hijack at home' }
    }catch [Management.Automation.ItemNotFoundException]{}catch{ Add-Unread 'proxy settings' }
    # 7. Browser policies that force extensions (adware installs itself this way).
    foreach($pk in 'HKLM:\SOFTWARE\Policies\Google\Chrome\ExtensionInstallForcelist','HKCU:\SOFTWARE\Policies\Google\Chrome\ExtensionInstallForcelist','HKLM:\SOFTWARE\Policies\Microsoft\Edge\ExtensionInstallForcelist','HKCU:\SOFTWARE\Policies\Microsoft\Edge\ExtensionInstallForcelist','HKLM:\SOFTWARE\Policies\BraveSoftware\Brave\ExtensionInstallForcelist'){
        try{ $p=Get-ItemProperty -Path $pk -ErrorAction Stop
             foreach($v in $p.PSObject.Properties){ if($v.Name -like 'PS*'){continue}; Add-Finding 'Medium' ('Browser policy ({0})' -f $(if($pk -match 'Edge'){'Edge'}elseif($pk -match 'Brave'){'Brave'}else{'Chrome'})) ([string]$v.Value) 'an extension the browser is forced to install and you cannot remove - adware does this; fine only on a work PC' } }catch [Management.Automation.ItemNotFoundException]{}catch{ Add-Unread 'browser policies' }
    }
    if($unread.Count){ Add-Finding 'Unread' 'Not checked' ($unread -join ', ') 'Windows did not let YUMRAM read this' }
    return @($out.ToArray() | Sort-Object @{Expression={ switch($_.Severity){'High'{0};'Medium'{1};'Unread'{3};default{2}} }})
}

# ------------------------------------------------------------------ 5.22.1: browser extension audit
# Every extension in Chrome, Edge, Brave, Vivaldi, Opera and Firefox, and whether it came from the official store.
# Sideloaded extensions (not from a store) are a common way adware and data-stealers get into browsers.
$script:YumStoreUpdateRx='(?i)^https://(clients2\.google\.com/service/update2/crx|edge\.microsoft\.com/extensionwebstorebase|extension-updates\.opera\.com)'

function Get-YumJsonProp {
    # Strict-mode safe: a missing property is '' instead of an error (manifests differ a lot).
    param($Obj,[string]$Name)
    if($null -eq $Obj){ return '' }; $p=$Obj.PSObject.Properties[$Name]; if($null -eq $p){ return '' }; return $p.Value
}

function Get-YumExtensionName {
    param([string]$Dir,$Manifest)
    $n=[string](Get-YumJsonProp $Manifest 'name')
    if($n -match '^__MSG_(.+)__$'){
        $key=$Matches[1]
        foreach($loc in @('en','en_US','en_GB',[string](Get-YumJsonProp $Manifest 'default_locale')) | Where-Object { $_ } | Select-Object -Unique){
            $f=Join-Path $Dir ('_locales\{0}\messages.json' -f $loc)
            try{ if([IO.File]::Exists($f)){ $m=Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json; foreach($pp in $m.PSObject.Properties){ if($pp.Name -ieq $key){ return [string](Get-YumJsonProp $pp.Value 'message') } } } }catch{}
        }
    }
    return $n
}

function Get-YumDictValue {
    # One value of a parsed browser file (dictionaries whose names keep upper and lower case apart), $null when it isn't there.
    param($Dict,[string]$Name)
    if($Dict -is [Collections.Generic.IDictionary[string,object]] -and $Dict.ContainsKey($Name)){ return ,$Dict[$Name] }
    return $null
}

function Read-YumBrowserFile {
    # A browser's own settings file, opened so that the browser can keep writing it. $null when it can't be read. Not
    # ConvertFrom-Json: Windows PowerShell refuses files that hold the same name in upper and lower case, and these do.
    param([string]$Path)
    try{
        Add-Type -AssemblyName System.Web.Extensions
        $fs=New-Object IO.FileStream($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
        try{ $text=(New-Object IO.StreamReader($fs,[Text.Encoding]::UTF8)).ReadToEnd() }finally{ $fs.Dispose() }
        $js=New-Object Web.Script.Serialization.JavaScriptSerializer; $js.MaxJsonLength=[int]::MaxValue; $js.RecursionLimit=500
        $d=$js.DeserializeObject($text)
        if($d -is [Collections.Generic.IDictionary[string,object]]){ return ,$d }
    }catch{}
    return $null
}

function Get-YumProfileNames {
    # Folder -> the name the browser shows for that profile ("Profile 1" -> "Work"). Often a person's name: shown on the
    # page only, never written to YUMRAM.log or a report.
    param([string]$Root)
    $names=@{}; $f=Join-Path $Root 'Local State'; if(-not [IO.File]::Exists($f)){ return $names }
    $cache=Get-YumDictValue (Get-YumDictValue (Read-YumBrowserFile $f) 'profile') 'info_cache'
    if($null -ne $cache){ foreach($k in @($cache.Keys)){ $n=[string](Get-YumDictValue $cache[$k] 'name'); if($n){ $names[[string]$k]=$n } } }
    return $names
}

function Get-YumExtensionStates {
    # 5.29.3 (Q-012): which extensions this profile really has, from the browser's own list. Only the installed and
    # turned-off state is used, nothing else from those files. Known is $false when a file could not be read or holds no list.
    # QA: where the browser keeps a "Secure Preferences", the list in there has to be read; notes in the other file are no proof.
    # A list without one installed extension proves nothing either (browsers bring some of their own).
    param([string]$ProfileDir)
    $map=@{}; $lists=0; $failed=$false
    foreach($n in 'Secure Preferences','Preferences'){
        $f=Join-Path $ProfileDir $n; if(-not [IO.File]::Exists($f)){ continue }
        $d=Read-YumBrowserFile $f; if($null -eq $d){ $failed=$true; continue }
        $set=Get-YumDictValue (Get-YumDictValue $d 'extensions') 'settings'; if($null -eq $set){ if($n -eq 'Secure Preferences'){ $failed=$true }; continue }
        $lists++
        foreach($id in @($set.Keys)){
            $e=$set[$id]; $state=Get-YumDictValue $e 'state'; $why=Get-YumDictValue $e 'disable_reasons'
            if($null -eq $state -and $null -eq $why -and $null -eq (Get-YumDictValue $e 'path') -and $null -eq (Get-YumDictValue $e 'location')){ continue }   # a note about an extension, not an installed one
            if([string]$state -eq '2'){ continue }   # 2 = the person removed it
            $off=([string]$state -eq '0' -or @($why | Where-Object { $null -ne $_ -and [string]$_ -ne '0' }).Count -gt 0)
            if($off -or -not $map.ContainsKey([string]$id)){ $map[[string]$id]=$(if($off){'Off'}else{'On'}) }
        }
    }
    return [pscustomobject]@{Known=($lists -gt 0 -and $map.Count -gt 0 -and -not $failed);Map=$map}
}

function Get-YumVersionFolderKey {
    # Sorts "10.0_0" after "9.0_0" (as text it came before).
    param([string]$Name)
    return ((@($Name -split '[._]') | ForEach-Object { $_.PadLeft(12,'0') }) -join '')
}

function Get-YumBrowserExtensions {
    # State: On / Off (turned off) / Left (files only, the browser doesn't have it) / Unknown (the browser's list can't be read).
    param([hashtable]$Roots)   # tests pass their own; default = this PC's browsers
    $la=$env:LOCALAPPDATA; $ra=$env:APPDATA
    if(-not $Roots){ $Roots=[ordered]@{Chrome=(Join-Path $la 'Google\Chrome\User Data');Edge=(Join-Path $la 'Microsoft\Edge\User Data');Brave=(Join-Path $la 'BraveSoftware\Brave-Browser\User Data');Vivaldi=(Join-Path $la 'Vivaldi\User Data');Opera=(Join-Path $ra 'Opera Software\Opera Stable')} }
    $out=New-Object System.Collections.Generic.List[object]
    foreach($b in $Roots.Keys){
        $root=[string]$Roots[$b]; if(-not [IO.Directory]::Exists($root)){ continue }
        $profiles=@(); if([IO.Directory]::Exists((Join-Path $root 'Extensions'))){ $profiles+=$root }
        $profiles+=@([IO.Directory]::GetDirectories($root) | Where-Object { (Split-Path $_ -Leaf) -match '^(Default|Profile \d+)$' })
        $names=Get-YumProfileNames -Root $root
        foreach($pr in $profiles){
            $ext=Join-Path $pr 'Extensions'; if(-not [IO.Directory]::Exists($ext)){ continue }
            $folder=Split-Path $pr -Leaf; $states=Get-YumExtensionStates -ProfileDir $pr
            foreach($idDir in [IO.Directory]::GetDirectories($ext)){
                $id=Split-Path $idDir -Leaf; if($id -eq 'Temp'){ continue }
                $ver=[IO.Directory]::GetDirectories($idDir) | Sort-Object { Get-YumVersionFolderKey (Split-Path $_ -Leaf) } -Descending | Select-Object -First 1; if(-not $ver){ continue }
                $m=$null; try{ $m=Get-Content -LiteralPath (Join-Path $ver 'manifest.json') -Raw -Encoding UTF8 | ConvertFrom-Json }catch{ continue }
                $name=Get-YumExtensionName -Dir $ver -Manifest $m
                $store=([string](Get-YumJsonProp $m 'update_url') -match $script:YumStoreUpdateRx)
                $state=$(if($states.Map.ContainsKey($id)){ $states.Map[$id] }elseif($states.Known){'Left'}else{'Unknown'})
                $out.Add([pscustomobject]@{Browser=$b;Profile=$folder;ProfileName=[string]$names[$folder];Id=$id;Name=$name;Version=[string](Get-YumJsonProp $m 'version');FromStore=$store;Path=$ver;Folder=$idDir;State=$state})
            }
        }
    }
    # Firefox: extensions.json lists add-ons with Mozilla's signature state (2+ = signed).
    $ff=Join-Path $ra 'Mozilla\Firefox\Profiles'
    if([IO.Directory]::Exists($ff)){
        foreach($pr in [IO.Directory]::GetDirectories($ff)){
            $j=Join-Path $pr 'extensions.json'; if(-not [IO.File]::Exists($j)){ continue }
            try{ $d=Get-Content -LiteralPath $j -Raw -Encoding UTF8 | ConvertFrom-Json }catch{ continue }
            foreach($a in @((Get-YumJsonProp $d 'addons') | Where-Object { $null -ne $_ -and (Get-YumJsonProp $_ 'type') -eq 'extension' -and (Get-YumJsonProp $_ 'location') -eq 'app-profile' })){
                $out.Add([pscustomobject]@{Browser='Firefox';Profile=(Split-Path $pr -Leaf);Id=[string]$a.id;Name=[string](Get-YumJsonProp (Get-YumJsonProp $a 'defaultLocale') 'name');Version=[string](Get-YumJsonProp $a 'version');FromStore=([int](Get-YumJsonProp $a 'signedState') -ge 2);Path=[string](Get-YumJsonProp $a 'path')})
            }
        }
    }
    return $out.ToArray()
}

function Get-YumBadExtensionIds {
    # 5.27.8: known-malicious extension IDs (MalExt Sentry, CC BY 4.0 - see the file's header): the daily copy in
    # <settings>\threat-db\extensions.txt, else the one shipped in Core\Rules. Cached until the file changes.
    # 5.29.3: a daily copy that is empty or damaged (fewer than 100 IDs, the least a download must hold) is not used: the
    # check then works with the list that came with YUMRAM, and the next update downloads the daily one again.
    param([string]$Path)
    $shipped=''
    if(-not $Path){
        $Path=Join-Path $PSScriptRoot 'Rules\malicious-extensions.txt'
        try{ $d=Join-Path ([string]$script:Yum.ConfigDirectory) 'threat-db\extensions.txt'; if([IO.File]::Exists($d)){ $shipped=$Path; $Path=$d } }catch{}
    }
    $set=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    if(-not [IO.File]::Exists($Path)){ return ,$set }
    $stamp=('{0}|{1}' -f $Path,(New-Object IO.FileInfo $Path).LastWriteTimeUtc.Ticks)
    if($script:YumBadExtStamp -eq $stamp -and $null -ne $script:YumBadExtSet){ return ,$script:YumBadExtSet }
    foreach($l in [IO.File]::ReadLines($Path)){ $t=$l.Trim(); if($t -match '^[a-p]{32}$'){ [void]$set.Add($t) } }
    if($shipped -and $set.Count -lt 100 -and [IO.File]::Exists($shipped)){
        $set.Clear(); foreach($l in [IO.File]::ReadLines($shipped)){ $t=$l.Trim(); if($t -match '^[a-p]{32}$'){ [void]$set.Add($t) } }
    }
    $script:YumBadExtSet=$set; $script:YumBadExtStamp=$stamp
    return ,$set
}
$script:YumBadExtSet=$null; $script:YumBadExtStamp=''

# 5.28.9 (TODO 170): a known-malicious extension gets a button that opens that browser's own extensions page. Windows
# cannot open chrome://extensions and the like by itself (Start-Process), so the browser's program is started with the
# address; --profile-directory picks the profile the extension is in, and ?id= scrolls to it.
$script:YumBrowserExtPages=@{
    Chrome=@{Exe='chrome.exe';Url='chrome://extensions/';Dirs=@('Google\Chrome\Application')}
    Edge=@{Exe='msedge.exe';Url='edge://extensions/';Dirs=@('Microsoft\Edge\Application')}
    Brave=@{Exe='brave.exe';Url='brave://extensions/';Dirs=@('BraveSoftware\Brave-Browser\Application')}
    Vivaldi=@{Exe='vivaldi.exe';Url='vivaldi://extensions/';Dirs=@('Vivaldi\Application')}
    Opera=@{Exe='opera.exe';Url='opera://extensions/';Dirs=@('Programs\Opera','Opera')}
}

function Get-YumBrowserExePath {
    # The browser's program: Windows' App Paths entry (read only), else its usual install folders. '' when not found.
    param([string]$Browser)
    $b=$script:YumBrowserExtPages[$Browser]; if($null -eq $b){ return '' }
    foreach($hive in 'HKCU:','HKLM:'){
        try{ $v=[string](Get-ItemProperty -LiteralPath ('{0}\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\{1}' -f $hive,$b.Exe) -ErrorAction Stop).'(default)'; $v=$v.Trim('"'); if($v -and [IO.File]::Exists($v)){ return $v } }catch{}
    }
    foreach($root in @($env:LOCALAPPDATA,$env:ProgramFiles,${env:ProgramFiles(x86)}) | Where-Object { $_ }){
        foreach($d in $b.Dirs){ $p=Join-Path (Join-Path $root $d) $b.Exe; if([IO.File]::Exists($p)){ return $p } }
    }
    return ''
}

function Get-YumExtensionPageCommand {
    # What opens a browser's extensions page: @{Browser;Exe;Arguments;Url}. Exe is '' when the browser was not found
    # (the page then says what to type). $null for a browser YUMRAM does not know. -Exe lets the tests pass their own.
    param([string]$Browser,[string]$ProfileDir='',[string]$Id='',$Exe=$null)
    $b=$script:YumBrowserExtPages[$Browser]; if($null -eq $b){ return $null }
    $url=[string]$b.Url; if($Id -match '^[a-p]{32}$'){ $url+=('?id='+$Id) }
    if($null -eq $Exe){ $Exe=Get-YumBrowserExePath -Browser $Browser }
    $args2=@(); if($ProfileDir -match '^(Default|Profile \d+)$'){ $args2+=('--profile-directory="{0}"' -f $ProfileDir) }; $args2+=('"{0}"' -f $url)
    return [pscustomobject]@{Browser=$Browser;Exe=[string]$Exe;Arguments=($args2 -join ' ');Url=$url}
}

# 5.29.3 (Q-013): the outside list gives a reason for every extension, and most aren't "malicious" (of 9,138 on 22 Dec 2026,
# 2,589 are malware or spyware). The words say what the list says and nothing more. "Change your passwords" only where the
# reason is about harm to the person's data. The reasons are in a file of their own: YUMRAM 5.29.2 and older refuse the ID
# list when a line holds anything but an ID.
$script:YumExtReasons=@{
    'malware'=@{State='Bad';Words='Known malicious extension';Why='It is on a public list of harmful extensions, as malware.'}
    'spyware'=@{State='Bad';Words='Known malicious extension (spyware)';Why='It is on a public list of harmful extensions, as spyware.'}
    'search-hijacking'=@{State='Warning';Words='On a public list: takes over your searches';Why='A public list of unwanted extensions names it for taking over web searches.'}
    'adware'=@{State='Warning';Words='On a public list: adware';Why='A public list of unwanted extensions calls it adware.'}
    'bundled'=@{State='Warning';Words='On a public list: brings unwanted software along';Why='A public list of unwanted extensions names it for bringing unwanted software along.'}
    'unwanted'=@{State='Warning';Words='On a public list: possibly unwanted';Why='A public list calls it potentially unwanted software.'}
    'vulnerable'=@{State='Warning';Words='On a public list: serious security hole';Why='A public list says it has a critical security hole.'}
    'policy'=@{State='Warning';Words='On a watch list: removed for a policy violation';Why='A public watch list says it was removed for a policy violation. The list doesn''t say which rule.'}
    'suspicious'=@{State='Warning';Words='On a watch list: called suspicious';Why='A public watch list calls it suspicious, although the store still had it. The list gives no other reason.'}
    'not-approved'=@{State='Warning';Words='On a watch list: not on the approved list';Why='A public watch list only says that the store has it and that it isn''t on their approved list.'}
    'unknown'=@{State='Warning';Words='On a watch list: removed from the store, reason not given';Why='A public watch list says it was removed from the store and that the reason isn''t known.'}
    ''=@{State='Warning';Words='On a public list of harmful or unwanted extensions';Why='A public list of harmful or unwanted extensions names it. YUMRAM doesn''t have the reason yet.'}
}

function Get-YumExtensionReason {
    # The list's reason for one extension: the daily file, then the one shipped with YUMRAM. '' when neither has it. The shipped
    # one is as old as this YUMRAM: used only for an extension the daily file doesn't name.
    param([string]$Id,[string[]]$Paths)
    if($Id -notmatch '^[a-p]{32}$'){ return '' }
    if(-not $Paths){
        $Paths=@(); try{ $Paths+=(Join-Path ([string]$script:Yum.ConfigDirectory) 'threat-db\extension-reasons.txt') }catch{}
        $Paths+=(Join-Path $PSScriptRoot 'Rules\extension-reasons.txt')
    }
    foreach($p in $Paths){
        try{ if([IO.File]::Exists($p)){ $m=[regex]::Match([IO.File]::ReadAllText($p),('(?m)^{0} ([a-z-]+)\r?$' -f $Id)); if($m.Success -and $script:YumExtReasons.ContainsKey($m.Groups[1].Value)){ return $m.Groups[1].Value } } }catch{}
    }
    return ''
}

function Get-YumExtensionPlace {
    # "profile Work (folder Profile 1)": the name the browser shows, and the folder. Only the folder when there is no name.
    param($Extension)
    if([string]$Extension.Browser -eq 'Firefox'){ return ('profile {0}' -f $Extension.Profile) }
    $n=[string](Get-YumJsonProp $Extension 'ProfileName')
    if($n){ return ('profile {0} (folder {1})' -f $n,$Extension.Profile) }
    return ('folder {0}' -f $Extension.Profile)
}

function Get-YumExtensionFolderData {
    # For "Show folder": the extension's own folder. It stays the same when the browser updates the extension.
    param($Extension)
    $f=[string](Get-YumJsonProp $Extension 'Folder'); if(-not $f){ $f=[string]$Extension.Path }
    return [pscustomobject]@{Folder=$f;Gone=('{0} removed or updated it since the last check. Press Check again.' -f $Extension.Browser)}
}

function New-YumListedExtensionRow {
    # One extension that is on the outside list. Never Good or Info, whatever its state.
    param($Extension,[string]$Reason='')
    $x=$Extension; $r=$script:YumExtReasons[$Reason]; if($null -eq $r){ $r=$script:YumExtReasons[''] }
    $harm=([string]$r.State -eq 'Bad'); $state=[string](Get-YumJsonProp $x 'State'); $place=Get-YumExtensionPlace $x; $name=('{0}: {1}' -f $x.Browser,$x.Name)
    if($state -eq 'Left'){
        $text=$(if($harm){'Files of a known harmful extension are still on disk; it is not installed in {0}' -f $x.Browser}else{'Left-over files of an extension on a public list; it is not installed in {0}' -f $x.Browser})
        $advice=('{0} You can delete its folder: close {1}, press "Show folder" and delete the folder named {2}.{3}' -f $r.Why,$x.Browser,$x.Id,$(if($harm){' If you typed passwords while it was installed, change them.'}else{''}))
        return (New-YumSecurityRow 'Browser' $name 'Warning' ('{0}  •  {1}' -f $text,$place) $advice 'openloc' 'Show folder' (Get-YumExtensionFolderData $x))
    }
    $text=[string]$r.Words
    if($state -eq 'Off'){ $text+='  •  turned off' }elseif($state -eq 'Unknown'){ $text+='  •  could not check whether it is installed' }
    $do=('press "Open {0} extensions", find {1} and click Remove.' -f $x.Browser,$x.Name)
    $advice=$(if($harm){'{0} P{1} Then change passwords you typed while it was installed.' -f $r.Why,$do.Substring(1)}elseif($Reason -eq 'vulnerable'){'{0} If there is no update for it, {1}' -f $r.Why,$do}else{'{0} The list says itself that it can contain mistakes. If you use it, whether to keep it is your decision. If not, {1}' -f $r.Why,$do})
    return (New-YumSecurityRow 'Browser' $name ([string]$r.State) ('{0}  •  {1}' -f $text,$place) $advice 'openext' ('Open {0} extensions' -f $x.Browser) ([pscustomobject]@{Browser=[string]$x.Browser;Profile=[string]$x.Profile;Id=[string]$x.Id;Name=[string]$x.Name}))
}

function Get-YumExtListNoteRow {
    # 5.29.3 (Q-108): says that the list of harmful extensions is an old one, once it could not be updated for two days.
    param([datetime]$Now=(Get-Date))
    $h=0; try{ $h=[double](Get-YumExtListFailedHours -Now $Now) }catch{}
    if($h -lt 48){ return }
    return (New-YumSecurityRow -Area 'Browser' -Name 'The list of harmful browser extensions is an old one' -State 'Warning' -StateText 'Old list' -Text ('YUMRAM couldn''t update it for {0:N0} days, so newly found harmful extensions may be missing here.' -f [math]::Floor($h/24)) -Advice 'Press Update threat database in Virus scan. YUMRAM also tries again by itself.')
}

function ConvertTo-YumExtensionRows {
    # -Reasons (id -> reason) and -BadIds are for the tests; without them YUMRAM's own lists are used.
    param([object[]]$Extensions,$BadIds=$null,[hashtable]$Reasons=$null)
    if($null -eq $BadIds){ $BadIds=Get-YumBadExtensionIds }
    $rows=@()
    foreach($x in @($Extensions | Where-Object { $_.Browser -ne 'Firefox' -and $BadIds.Contains([string]$_.Id) })){
        $rows+=New-YumListedExtensionRow -Extension $x -Reason $(if($null -ne $Reasons){ [string]$Reasons[[string]$x.Id] }else{ Get-YumExtensionReason -Id ([string]$x.Id) })
    }
    $rows=@(@($rows | Where-Object { $_.State -eq 'Bad' })+@($rows | Where-Object { $_.State -ne 'Bad' }))
    foreach($g in @($Extensions | Group-Object Browser)){
        $left=@($g.Group | Where-Object { [string](Get-YumJsonProp $_ 'State') -eq 'Left' }); $all=@($g.Group | Where-Object { [string](Get-YumJsonProp $_ 'State') -ne 'Left' })
        $blind=(@($all | Where-Object { [string](Get-YumJsonProp $_ 'State') -eq 'Unknown' }).Count -gt 0)
        $listed=@($all | Where-Object { $g.Name -ne 'Firefox' -and $BadIds.Contains([string]$_.Id) }).Count
        $side=@($all | Where-Object { -not $_.FromStore -and ($g.Name -eq 'Firefox' -or -not $BadIds.Contains([string]$_.Id)) })
        if($blind){
            $rows+=New-YumSecurityRow -NotMade 'Browser' ('{0}: could not check which extensions are installed' -f $g.Name) 'Info' ('YUMRAM could not read {0}''s own list of extensions. It shows the ones whose files are on this PC.' -f $g.Name) ('Some of them may be left over from earlier. Close {0} and press Check again.' -f $g.Name)
        }
        if($all.Count){
            $names=(($all | Select-Object -First 8 | ForEach-Object { '{0}{1}' -f $_.Name,$(if([string](Get-YumJsonProp $_ 'State') -eq 'Off'){' (turned off)'}else{''}) }) -join ', ')+$(if($all.Count -gt 8){', …'}else{''})
            # 5.28.6 (GitHub #38): the summary is Info - one sideloaded extension was counted twice (this line and its own).
            $rows+=New-YumSecurityRow 'Browser' ('{0} extensions' -f $g.Name) $(if($side.Count -or $listed -or $blind){'Info'}else{'Good'}) ('{0} {1}: {2}' -f $all.Count,$(if($blind){'found'}else{'installed'}),$names) $(if($side.Count){'Most extensions come from the browser''s own store. The ones listed separately did not - check them.'}elseif($listed){'The ones on a public list have a line of their own - check them. Remove any you no longer use - every extension can read the pages you visit.'}else{'All come from the official store. Remove any you no longer use - every extension can read the pages you visit.'}) '' '' $null $(if($side.Count){'{0} not from store' -f $side.Count}else{''})
        }
        foreach($x in $side){
            $off=$(if([string](Get-YumJsonProp $x 'State') -eq 'Off'){'  •  turned off'}else{''})
            $rows+=New-YumSecurityRow 'Browser' ('{0}: {1}' -f $g.Name,$x.Name) 'Warning' ('Not from the official store{0}  •  version {1}  •  {2}' -f $off,$x.Version,(Get-YumExtensionPlace $x)) ('Sideloaded extensions are a common way adware and data-stealers get in. If you did not add it yourself (for example as a developer), remove it in the browser''s extensions page, then run a YUMRAM scan.{0}' -f $(if($g.Name -ne 'Firefox'){' Its folder is named {0}.' -f $x.Id}else{''})) 'openloc' 'Show its folder' $(if($g.Name -eq 'Firefox'){[pscustomobject]@{Path=[string]$x.Path}}else{Get-YumExtensionFolderData $x}) 'Not from store'
        }
        foreach($x in @($left | Where-Object { -not $BadIds.Contains([string]$_.Id) })){
            $rows+=New-YumSecurityRow 'Browser' ('{0}: {1}' -f $g.Name,$x.Name) 'Info' ('Left-over folder, not installed in {0}  •  {1}' -f $g.Name,(Get-YumExtensionPlace $x)) ('{0} doesn''t have this extension any more; only its files are still on disk. The folder is named {1}.' -f $g.Name,$x.Id) 'openloc' 'Show folder' (Get-YumExtensionFolderData $x) 'Left over'
        }
    }
    return $rows
}

# ClamAV lives in Core\ClamAv.ps1 (5.19.0).

# ------------------------------------------------------------------ software updates (winget)
# 5.28.4 (GitHub #19): WinGet's tables are read without depending on the language or on character widths.
#  - A table is the line of dashes and the header line above it; the columns start where the header words start, in
#    WinGet's fixed order Name, Id, Version, Available, Source (any language: "Nom", "Verfügbar" ...).
#  - Positions are display columns: Chinese, Japanese and Korean letters and emoji take two (WinGet pads by width).
#  - A value WinGet shortened ("…") is marked Truncated - such a row is never updated, because its ID is not exact.
#  - Output that has a table YUMRAM cannot read gives Readable=$false ("cannot verify"), never a guessed package.
function Get-YumCellWidth {
    param([int]$Code)
    if($Code -ge 0x1100 -and ($Code -le 0x115F -or ($Code -ge 0x2E80 -and $Code -le 0xA4CF -and $Code -ne 0x303F) -or ($Code -ge 0xAC00 -and $Code -le 0xD7A3) -or ($Code -ge 0xF900 -and $Code -le 0xFAFF) -or ($Code -ge 0xFE30 -and $Code -le 0xFE4F) -or ($Code -ge 0xFF00 -and $Code -le 0xFF60) -or ($Code -ge 0xFFE0 -and $Code -le 0xFFE6) -or ($Code -ge 0x1F300 -and $Code -le 0x1FAFF) -or ($Code -ge 0x20000 -and $Code -le 0x3FFFD))){ return 2 }
    return 1
}
function Split-YumWingetLine {
    # Cuts one table line at display columns $Starts (ascending). Returns one trimmed string per column.
    param([string]$Line,[int[]]$Starts)
    $cells=New-Object string[] $Starts.Count; for($k=0;$k -lt $cells.Count;$k++){ $cells[$k]='' }
    $col=0; $i=0; $sb=New-Object Text.StringBuilder; $cur=0
    while($i -lt $Line.Length){
        $cp=[int]$Line[$i]; $len=1
        if([char]::IsHighSurrogate($Line[$i]) -and $i+1 -lt $Line.Length){ $cp=[char]::ConvertToUtf32($Line[$i],$Line[$i+1]); $len=2 }
        while($cur+1 -lt $Starts.Count -and $col -ge $Starts[$cur+1]){ $cells[$cur]=$sb.ToString().Trim(); [void]$sb.Clear(); $cur++ }
        [void]$sb.Append($Line,$i,$len); $col+=Get-YumCellWidth $cp; $i+=$len
    }
    $cells[$cur]=$sb.ToString().Trim()
    return ,$cells
}
function Test-YumWingetRowShape {
    # A table row has a space just before every column it reaches (WinGet always pads); a sentence does not.
    param([string]$Line,[int[]]$Starts)
    $need=@{}; for($k=1;$k -lt $Starts.Count;$k++){ $need[$Starts[$k]-1]=$true }
    $col=0
    for($i=0;$i -lt $Line.Length;$i++){
        $wd=Get-YumCellWidth ([int]$Line[$i])
        for($c=$col;$c -lt $col+$wd;$c++){ if($need.ContainsKey($c) -and -not [char]::IsWhiteSpace($Line[$i])){ return $false } }
        $col+=$wd
    }
    return $true
}
function Read-YumWingetTables {
    # Every table in WinGet's output: @{Header;Starts;Rows=@(string[]);Skipped;Said}. Lines are the printed lines (progress
    # removed). 5.29.3 (Q-034): one line YUMRAM can't read no longer ends the list without a word. Skipped = lines between the
    # rows that could not be read; Said = the number in WinGet's own sentence after the table ("4 upgrades available."), or -1.
    param([string[]]$Lines)
    $tables=@()
    for($i=1;$i -lt $Lines.Count;$i++){
        if([string]$Lines[$i] -notmatch '^-{10,}\s*$'){ continue }
        $h=[string]$Lines[$i-1]; if(-not $h.Trim()){ continue }
        $starts=@(); $col=0; $prevSpace=$true
        for($j=0;$j -lt $h.Length;$j++){ $sp=[char]::IsWhiteSpace($h[$j]); if(-not $sp -and $prevSpace){ $starts+=$col }; $prevSpace=$sp; $col+=Get-YumCellWidth ([int]$h[$j]) }
        $rows=@(); $skipped=0; $said=-1
        for($k=$i+1;$k -lt $Lines.Count;$k++){
            $l=[string]$Lines[$k]
            if(-not $l.Trim()){ break }
            if($k+1 -lt $Lines.Count -and [string]$Lines[$k+1] -match '^-{10,}\s*$'){ break }   # the next table's header
            $w=0; foreach($ch in $l.ToCharArray()){ $w+=Get-YumCellWidth ([int]$ch) }
            if(($starts.Count -ge 2 -and $w -le $starts[1]) -or -not (Test-YumWingetRowShape -Line $l -Starts $starts)){
                # A sentence after the table, or a row that can't be read: it is a row when more rows follow.
                $more=$false
                if($starts.Count -ge 3){
                    for($m=$k+1;$m -lt $Lines.Count;$m++){
                        $nl=[string]$Lines[$m]; if(-not $nl.Trim() -or ($m+1 -lt $Lines.Count -and [string]$Lines[$m+1] -match '^-{10,}\s*$')){ break }
                        if(Test-YumWingetRowShape -Line $nl -Starts $starts){ $nc=Split-YumWingetLine -Line $nl -Starts $starts; if($nc.Count -ge 3 -and [string]$nc[1] -and [string]$nc[1] -notmatch '\s' -and [string]$nc[2]){ $more=$true; break } }
                    }
                }
                if($more){ $skipped++; continue }
                for($m=$k;$m -lt $Lines.Count -and ([string]$Lines[$m]).Trim();$m++){ if([string]$Lines[$m] -match '^\s*(\d{1,5})\s'){ $said=[int]$Matches[1]; break } }
                break
            }
            $rows+=,(Split-YumWingetLine -Line $l -Starts $starts)
        }
        $tables+=[pscustomobject]@{Header=$h;Starts=$starts;Rows=$rows;Skipped=$skipped;Said=$said}
    }
    return $tables
}
function ConvertTo-YumWingetPackageRows {
    # Table -> packages (Name, Id, Version, Available, Source, Truncated). Needs at least Name, Id, Version.
    param($Table,[string]$Source='')
    $out=@()
    if($null -eq $Table -or @($Table.Starts).Count -lt 3){ return $out }
    foreach($c in @($Table.Rows)){
        $name=[string]$c[0]; $id=[string]$c[1]; $ver=[string]$c[2]
        # 5 columns: ... Available Source. 4: ... Available (one source, or "--source" given). 3: Name Id Version.
        $av=$(if($c.Count -ge 4){ [string]$c[3] }else{ '' })
        $src=$(if($c.Count -ge 5){ [string]$c[4] }else{ $Source })
        if(-not $name -or -not $id){ continue }
        $trunc=($name.Contains([string][char]0x2026) -or $id.Contains([string][char]0x2026) -or $ver.Contains([string][char]0x2026) -or $av.Contains([string][char]0x2026))
        $out+=[pscustomobject]@{Name=$name;Id=$id;Version=$ver;Available=$av;Source=$src;Truncated=$trunc}
    }
    return $out
}
function ConvertFrom-YumWingetUpgradeTable {
    # "winget upgrade" output -> the packages with an update (first table). Kept for older callers and tests.
    param([string[]]$Lines)
    $t=@(Read-YumWingetTables -Lines $Lines | Where-Object { @($_.Starts).Count -ge 4 })
    if(-not $t.Count){ return @() }
    return @(ConvertTo-YumWingetPackageRows -Table $t[0] | Where-Object { $_.Available -and $_.Id -notmatch '\s' })
}

function Get-YumSignedWingetPath {
    # 5.28.7: winget.exe inside Windows' App Installer package (Program Files\WindowsApps, an admin-only folder) with
    # Microsoft's valid signature - the same rule as the administrator helper (Get-SysWinget, Core\Admin\SystemAdmin.ps1).
    $apps=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'WindowsApps'
    $cand=@()
    try{ $cand+=@(Get-AppxPackage -Name 'Microsoft.DesktopAppInstaller' -ErrorAction Stop | Where-Object { $_.Publisher -match '(^|, )O=Microsoft Corporation(,|$)' } | Sort-Object Version -Descending | ForEach-Object { [string]$_.InstallLocation }) }catch{}
    try{ $cand+=@([IO.Directory]::GetDirectories($apps,'Microsoft.DesktopAppInstaller_*_8wekyb3d8bbwe') | Sort-Object -Descending) }catch{}
    foreach($d in $cand){
        if(-not $d -or -not $d.StartsWith($apps+'\',[StringComparison]::OrdinalIgnoreCase)){ continue }
        $w=Join-Path $d 'winget.exe'
        if(-not [IO.File]::Exists($w)){ continue }
        try{ $sig=Get-AuthenticodeSignature -LiteralPath $w; if($sig.Status -eq 'Valid' -and $sig.SignerCertificate -and $sig.SignerCertificate.Subject -match '(^|, )O=Microsoft Corporation(,|$)'){ return $w } }catch{}
    }
    return ''
}
function Get-YumWingetPath {
    # 5.28.7 (user: "update all - nothing"): YUMRAM started without a prompt as administrator runs with PATH cut to
    # Windows' own folders, so "winget.exe" from PATH is not there. As administrator winget is taken only from Windows'
    # signed App Installer package, never from PATH (that would be the per-user alias in your profile, which any program
    # running as you can replace). As you: PATH first (the normal alias), then the package.
    $admin=$false; try{ $admin=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) }catch{}
    if($admin){ return (Get-YumSignedWingetPath) }
    $w=Get-Command winget.exe -ErrorAction SilentlyContinue
    if($w){ return [string]$w.Source }
    return (Get-YumSignedWingetPath)
}
function Invoke-YumWingetRead {
    # Runs a read-only winget command; returns @{Code;Lines} (progress removed, UTF-8).
    param([Parameter(Mandatory=$true)][string]$Winget,[string[]]$Arguments)
    $prev=[Console]::OutputEncoding
    try{ [Console]::OutputEncoding=[Text.Encoding]::UTF8; $out=@(& $Winget @Arguments 2>$null); $code=$LASTEXITCODE }finally{ [Console]::OutputEncoding=$prev }
    $lines=@($out | ForEach-Object { ([string]$_ -split "`r")[-1] })
    return [pscustomobject]@{Code=[int]$code;Lines=$lines}
}

function Get-YumOutdatedApps {
    # Programs with a newer version (winget, built into Windows 10/11). ~5-15 s; runs in the background.
    # Apps: updates WinGet offers. Pinned: updates WinGet holds back because of a pin ("explicit targeting" table).
    # Readable=$false: WinGet answered with something YUMRAM could not read - nothing is shown rather than guessed.
    # Complete=$false (5.29.3, Q-034): only part of the list could be read. A program that is missing from it is then not "up to date".
    $w=Get-YumWingetPath
    if(-not $w){ return [pscustomobject]@{Available=$false;Readable=$true;Complete=$false;Apps=@();Pinned=@();Note='winget (App Installer) is not installed.'} }
    try{
        $r=Invoke-YumWingetRead -Winget $w -Arguments @('upgrade','--accept-source-agreements','--disable-interactivity')
        $tables=@(Read-YumWingetTables -Lines $r.Lines)
        $apps=@(); $pinned=@(); $complete=$true; $note=''
        # 5.29.3 (Q-034): with more than one source, WinGet carries on when one can't be reached. It ends with code 0 and only
        # says so in a line above the list, in Windows' language; the source's own name in it is never translated.
        # On its first use WinGet also names the Store's source above the list, to show that source's terms: that sentence has a
        # link right below it. It isn't a source that failed (QA), and terms alone are no answer either.
        $before=@(); foreach($l in @($r.Lines)){ if([string]$l -match '^-{10,}\s*$'){ $before=@($before | Select-Object -SkipLast 1); break }; if(([string]$l).Trim()){ $before+=[string]$l } }
        $said=@(); for($i=0;$i -lt $before.Count;$i++){
            if($before[$i] -match 'https?://|"US"'){ continue }
            if($i+1 -lt $before.Count -and $before[$i+1] -match 'https?://'){ continue }
            $said+=$before[$i]
        }
        $before=$said
        $missed=(@($before | Where-Object { $_ -cmatch '(?<![\w.-])(winget|msstore)(?![\w-])' }).Count -gt 0)
        if($tables.Count){
            $first=$tables[0]
            if(@($first.Starts).Count -lt 4){ return [pscustomobject]@{Available=$true;Readable=$false;Complete=$false;Apps=@();Pinned=@();Note='YUMRAM could not read WinGet''s list on this PC, so it shows no program updates rather than guess. Use WinGet or each program''s own updater.'} }
            $apps=@(ConvertTo-YumWingetPackageRows -Table $first)
            if($tables.Count -ge 2){ $pinned=@(ConvertTo-YumWingetPackageRows -Table $tables[1]) }
            $all=0; foreach($t in $tables){ $all+=@($t.Rows).Count }
            $complete=($first.Skipped -eq 0 -and $first.Said -le $all -and $apps.Count -eq @($first.Rows).Count -and @($apps | Where-Object { -not $_.Available }).Count -eq 0)
            if($missed){ $complete=$false; $note='WinGet could not reach all of its sources, so there may be more updates.' }
        } elseif($r.Code -eq 0 -and ($missed -or $before.Count -eq 0)){
            return [pscustomobject]@{Available=$true;Readable=$false;Complete=$false;Apps=@();Pinned=@();Note=$(if($missed){'WinGet could not reach all of its sources, so YUMRAM can''t tell whether there are updates.'}else{'WinGet gave no answer.'})}
        } elseif($r.Code -ne 0){
            return [pscustomobject]@{Available=$true;Readable=$false;Complete=$false;Apps=@();Pinned=@();Note=('WinGet could not check for updates (0x{0:X8}).' -f $r.Code)}
        }
        $apps=@($apps | Where-Object { $_.Available })
        # 5.28.8 (#56): a 32-bit (or other) build of a .NET runtime that winget's list leaves out (one ID for every build).
        if(Get-Command Get-YumRuntimeArchUpdates -ErrorAction SilentlyContinue){ try{ $apps+=@(Get-YumRuntimeArchUpdates -Winget $w -Listed $apps) }catch{} }
        return [pscustomobject]@{Available=$true;Readable=$true;Complete=$complete;Apps=$apps;Pinned=$pinned;Note=$(if($complete){''}elseif($note){$note}else{'YUMRAM could read only part of WinGet''s list, so there may be more updates.'})}
    }catch{ return [pscustomobject]@{Available=$true;Readable=$false;Complete=$false;Apps=@();Pinned=@();Note=$_.Exception.Message} }
}

# 5.25.0 (user: "better security page"; Windows' privacy dashboard, GlassWire, TCPView): which apps used the camera,
# microphone and location, and which programs accept connections from the network. Read-only, no administrator.
function ConvertFrom-YumFileTimeSafe { param($Value) try{ $v=[int64]$Value; if($v -gt 0){ return [datetime]::FromFileTime($v) } }catch{}; return $null }
function Format-YumAgo {
    param([datetime]$When)
    $s=((Get-Date)-$When).TotalSeconds
    if($s -lt 90){ return 'just now' }; if($s -lt 3600){ return ('{0:N0} minutes ago' -f ($s/60)) }; if($s -lt 172800){ return ('{0:N0} hours ago' -f ($s/3600)) }
    if($s -lt 5184000){ return ('{0:N0} days ago' -f ($s/86400)) }; return $When.ToString('d MMM yyyy',[Globalization.CultureInfo]::InvariantCulture)
}
function Get-YumPrivacyAccess {
    # Windows records when each app last used a sensitive device (Settings > Privacy & security > Camera / Microphone /
    # Location > "Recent activity"). One entry per app (newest), with whether it is using it right now.
    # -Unread (5.29.3, D-041): a list that gets the capability's name when Windows did not let YUMRAM read the record.
    param([string]$Capability,[Collections.Generic.List[string]]$Unread)
    $base='HKCU:\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\'+$Capability
    $out=@{}
    $add={ param([string]$App,[string]$Path,$Props)
        if(-not $Props -or $null -eq $Props.PSObject.Properties['LastUsedTimeStart']){ return }
        $start=ConvertFrom-YumFileTimeSafe $Props.LastUsedTimeStart; if(-not $start){ return }
        $stopRaw=0; try{ $stopRaw=[int64]$Props.LastUsedTimeStop }catch{}
        $now=($stopRaw -eq 0)
        $key=$App.ToLowerInvariant()
        if(-not $out.ContainsKey($key) -or $out[$key].Last -lt $start){ $out[$key]=[pscustomobject]@{App=$App;Path=$Path;Last=$start;InUse=$now} }
    }
    try{
        foreach($k in @(Get-ChildItem -LiteralPath $base -ErrorAction Stop)){
            if($k.PSChildName -eq 'NonPackaged'){
                foreach($n in @(Get-ChildItem -LiteralPath $k.PSPath -ErrorAction SilentlyContinue)){
                    $path=$n.PSChildName.Replace('#','\'); $p=$null; try{ $p=Get-ItemProperty -LiteralPath $n.PSPath -ErrorAction Stop }catch{}
                    $app=[IO.Path]::GetFileNameWithoutExtension($path); try{ $vi=[Diagnostics.FileVersionInfo]::GetVersionInfo($path); if($vi.FileDescription){ $app=([string]$vi.FileDescription).Trim() } }catch{}
                    & $add $app $path $p
                }
            } else {
                $p=$null; try{ $p=Get-ItemProperty -LiteralPath $k.PSPath -ErrorAction Stop }catch{}
                $app=($k.PSChildName -replace '_[a-z0-9]{13}$','' -replace '^Microsoft\.','' -replace '^[0-9A-F]+\.','' -replace '([a-z])([A-Z])','$1 $2')
                & $add $app '' $p
            }
        }
    }catch [Management.Automation.ItemNotFoundException]{}catch{ if($null -ne $Unread){ $Unread.Add($Capability) } }
    return @($out.Values | Sort-Object Last -Descending)
}
function Test-YumOddProgramPlace {
    # Programs that use a camera or listen on the network from Temp, Downloads or a bare AppData folder are unusual.
    param([string]$Path)
    if(-not $Path){ return $false }
    $p=$Path.ToLowerInvariant()
    # (PowerShell gives -and and -or the same precedence: group explicitly.)
    $temp=($p -like '*\appdata\local\temp\*' -or $p -like '*\windows\temp\*' -or $p.StartsWith(([IO.Path]::GetFullPath($env:TEMP)).ToLowerInvariant()+'\'))
    $roamingRoot=($p -like '*\appdata\roaming\*' -and $p.Split('\').Count -le 6)
    return ($temp -or ($p -like '*\downloads\*') -or $roamingRoot)
}
function Get-YumPrivacyRows {
    $rows=@()
    foreach($c in @(@{Cap='webcam';Name='Camera';Url='ms-settings:privacy-webcam'},@{Cap='microphone';Name='Microphone';Url='ms-settings:privacy-microphone'},@{Cap='location';Name='Location';Url='ms-settings:privacy-location'})){
        $no=New-Object Collections.Generic.List[string]; $apps=@(Get-YumPrivacyAccess -Capability $c.Cap -Unread $no)
        if($no.Count){ $rows+=New-YumSecurityRow -Area 'Privacy' -Name ('{0}: not checked' -f $c.Name) -State 'Info' -Text 'Windows did not let YUMRAM read which apps used it.' -Advice 'Press Check again, or look in Windows'' privacy settings.' -Action ('open:'+$c.Url) -ActionText ('Open {0} privacy settings ›' -f $c.Name.ToLower()) -NotMade; continue }
        $now=@($apps | Where-Object { $_.InUse })
        $odd=@($apps | Where-Object { Test-YumOddProgramPlace $_.Path })
        $recent=@($apps | Where-Object { ((Get-Date)-$_.Last).TotalDays -le 30 })
        $list=(@($apps | Select-Object -First 10 | ForEach-Object { '{0} - {1}{2}' -f $_.App,(Format-YumAgo $_.Last),$(if($_.InUse){' (now)'}else{''}) }) -join "`n")
        if(-not $apps.Count){ $rows+=New-YumSecurityRow -Area 'Privacy' -Name ('{0}: no app has used it' -f $c.Name) -State 'Good' -Text 'Windows has no record of an app using it.' -Advice 'Nothing to do.' -Action ('open:'+$c.Url) -ActionText ('Open {0} privacy settings ›' -f $c.Name.ToLower()); continue }
        $state=if($odd.Count){'Warning'}elseif($now.Count){'Info'}else{'Good'}
        $name=if($now.Count){ '{0} in use now: {1}' -f $c.Name,(($now | ForEach-Object App) -join ', ') }else{ '{0}: {1} app{2} used it, {3} in the last 30 days' -f $c.Name,$apps.Count,$(if($apps.Count -eq 1){''}else{'s'}),$recent.Count }
        $text=('Last: {0} ({1}).' -f $apps[0].App,(Format-YumAgo $apps[0].Last))
        $adv=('Apps that used it (newest first):{0}{1}{0}{0}' -f "`n",$list)
        $adv+=if($odd.Count){ ('Unusual: {0} ran from a temporary or download folder - spyware often does that. If you do not know it, block it in the settings and scan it on the Security page.' -f (($odd | ForEach-Object App) -join ', ')) }else{ 'If you see an app you do not expect, block it in Windows'' privacy settings (the button) - nothing else changes.' }
        $rows+=New-YumSecurityRow -Area 'Privacy' -Name $name -State $state -Text $text -Advice $adv -Action ('open:'+$c.Url) -ActionText ('Open {0} privacy settings ›' -f $c.Name.ToLower()) -StateText $(if($state -eq 'Good'){'Checked'}elseif($state -eq 'Info'){'In use'}else{'Worth a look'})
    }
    return $rows
}
function Get-YumNetworkExposure {
    # Programs that accept connections from other computers (listening on a network address, not only on this PC).
    # 5.28.6 (GitHub #38): -Listeners (@{LocalAddress;LocalPort;OwningProcess}) lets the tests pass their own.
    param([object[]]$Listeners=$null)
    $windows=@('system','svchost','lsass','wininit','services','spoolsv','mdnsresponder','searchindexer')
    $by=@{}
    try{
        if($null -eq $Listeners){ $Listeners=@(Get-NetTCPConnection -State Listen -ErrorAction Stop) }
        foreach($c in @($Listeners)){
            if([string]$c.LocalAddress -in '127.0.0.1','::1'){ continue }
            $p=$null; try{ $p=Get-Process -Id $c.OwningProcess -ErrorAction Stop }catch{}
            $n=if($p){$p.ProcessName}else{'pid '+$c.OwningProcess}
            if($windows -contains $n.ToLowerInvariant()){ continue }
            $path=''; try{ $path=[string][YumRamProcActivity]::ImagePath($c.OwningProcess) }catch{}
            if(-not $by.ContainsKey($n)){ $by[$n]=[pscustomobject]@{Name=$n;Path=$path;Ports=New-Object System.Collections.Generic.List[int];Company=$(try{[string][Diagnostics.FileVersionInfo]::GetVersionInfo($path).CompanyName}catch{''})} }
            if(-not $by[$n].Ports.Contains([int]$c.LocalPort)){ [void]$by[$n].Ports.Add([int]$c.LocalPort) }
        }
    }catch{ return $null }
    # 5.28.6 (GitHub #38): ,@() - with no program listening, @() came back as $null (= "could not read") and the
    # "no program accepts connections" line never showed.
    return ,@($by.Values | Sort-Object Name)
}
function Get-YumNetworkExposureRows {
    param([object[]]$Listeners=$null)
    $ex=$(if($PSBoundParameters.ContainsKey('Listeners')){ Get-YumNetworkExposure -Listeners $Listeners }else{ Get-YumNetworkExposure })
    if($null -eq $ex){ return @(New-YumSecurityRow -Area 'Network' -Name 'This PC: open connections not checked' -State 'Info' -Text 'Windows gave YUMRAM no list of programs that accept connections from the network.' -Advice 'Press Check again.' -NotMade) }   # 5.29.3 (D-041)
    $ex=@($ex)
    if(-not $ex.Count){ return @(New-YumSecurityRow -Area 'Network' -Name 'This PC: no program accepts connections from the network' -State 'Good' -Text 'Only Windows'' own services are listening (local check of this PC).' -Advice 'Nothing to do - other computers cannot connect to your programs.') }
    # 5.28.6 (GitHub #38): a program whose path Windows does not show (a SYSTEM service, without administrator) is not
    # "from a temporary or download folder" - only a path that really is there counts.
    $odd=@($ex | Where-Object { $_.Path -and (Test-YumOddProgramPlace $_.Path) })
    $list=(@($ex | ForEach-Object { '{0} - port {1}{2}' -f $_.Name,(($_.Ports | Sort-Object) -join ', '),$(if($_.Company){'  ({0})' -f $_.Company}else{''}) }) -join "`n")
    $state=if($odd.Count){'Warning'}else{'Info'}
    return @(New-YumSecurityRow -Area 'Network' -Name ('This PC: {0} program{1} accept{2} connections from the network' -f $ex.Count,$(if($ex.Count -eq 1){''}else{'s'}),$(if($ex.Count -eq 1){'s'}else{''})) -State $state -Text ((@($ex | Select-Object -First 4 | ForEach-Object Name)) -join ', ') -Advice ('A local, read-only check of this PC: YUMRAM reads Windows'' own list of programs on this computer that wait for connections - it never contacts or probes other computers.{0}{0}Listening on this PC:{0}{1}{0}{0}Games, Steam, Spotify and sharing apps do this for local features (Steam downloads from your other PCs, casting). Your firewall still decides who may connect. If you do not know a program here, look it up in What''s on my PC or close it.{2}' -f "`n",$list,$(if($odd.Count){' Unusual: {0} runs from a temporary or download folder.' -f (($odd | ForEach-Object Name) -join ', ')}else{''})) -Action 'open:ms-settings:windowsdefender' -ActionText 'Open Windows Security ›' -StateText $(if($state -eq 'Info'){'Your call'}else{'Worth a look'}))
}
