#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
if(-not (Get-Command Add-YumCompiledType -ErrorAction SilentlyContinue)){ . (Join-Path $PSScriptRoot '..\Core\TypeCache.ps1') }   # 5.15.9: compiled-helper cache
<#
YUMRAM notification-area (tray) icon (5.4).

- The icon itself shows the live RAM-in-use percentage, coloured like the main window's ring
  (purple < 70 %, amber < 85 %, red above).
- Menu: Open YUMRAM, Free RAM now, Start/Stop monitoring, Exit. Left-click or double-click opens.
- Minimizing the main window hides it to the tray when MinimizeToTray is on.
- 5.15.2: the X button keeps YUMRAM running (CloseToBackground); "Exit YUMRAM" in the tray menu quits.

Requirements met elsewhere: the main window runs with Show() + a DispatcherFrame (UI\MainWindow.ps1);
with ShowDialog(), hiding the window would end the application.
#>

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
if (-not ('YumTrayNative' -as [type])) {
    Add-YumCompiledType -TypeName 'YumTrayNative' -Source @'
using System;
using System.Runtime.InteropServices;
public static class YumTrayNative {
    [DllImport("user32.dll", SetLastError=true)] public static extern bool DestroyIcon(IntPtr hIcon);
}
'@
}

function Get-YumTrayLevel {
    param([double]$Percent)
    if($Percent -ge 85){return 'High'} elseif($Percent -ge 70){return 'Elevated'} else {return 'Normal'}
}

function New-YumTrayIconHandle {
    # Draws the percentage into a small square icon. Returns an HICON the caller must destroy.
    param([int]$Percent,[string]$Level)
    $size=[System.Windows.Forms.SystemInformation]::SmallIconSize.Width
    if($size -lt 16){$size=16}
    $bmp=New-Object System.Drawing.Bitmap($size,$size)
    $g=[System.Drawing.Graphics]::FromImage($bmp)
    try{
        $g.SmoothingMode=[System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $g.TextRenderingHint=[System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
        $g.Clear([System.Drawing.Color]::Transparent)
        $bg=switch($Level){'High'{[System.Drawing.Color]::FromArgb(248,113,113)}'Elevated'{[System.Drawing.Color]::FromArgb(251,191,36)}default{ $ah=(Convert-YumThemeHex '#A855F7').TrimStart('#'); if($ah.Length -eq 8){$ah=$ah.Substring(2)}; [System.Drawing.Color]::FromArgb([Convert]::ToInt32($ah.Substring(0,2),16),[Convert]::ToInt32($ah.Substring(2,2),16),[Convert]::ToInt32($ah.Substring(4,2),16)) }}   # 5.27.4: the theme's accent
        $fg=if($Level -eq 'Elevated'){[System.Drawing.Color]::FromArgb(17,10,23)}else{[System.Drawing.Color]::White}
        $r=[math]::Max(3,[int]($size/4))
        $path=New-Object System.Drawing.Drawing2D.GraphicsPath
        $d=$r*2;$w=$size-1;$h=$size-1
        $path.AddArc(0,0,$d,$d,180,90);$path.AddArc($w-$d,0,$d,$d,270,90);$path.AddArc($w-$d,$h-$d,$d,$d,0,90);$path.AddArc(0,$h-$d,$d,$d,90,90);$path.CloseFigure()
        $brush=New-Object System.Drawing.SolidBrush($bg);$g.FillPath($brush,$path);$brush.Dispose();$path.Dispose()
        $text=[string][math]::Min(99,[math]::Max(0,$Percent))
        $fontSize=if($text.Length -ge 2){$size*0.56}else{$size*0.66}
        $font=New-Object System.Drawing.Font('Segoe UI',[float]$fontSize,[System.Drawing.FontStyle]::Bold,[System.Drawing.GraphicsUnit]::Pixel)
        $sf=New-Object System.Drawing.StringFormat;$sf.Alignment=[System.Drawing.StringAlignment]::Center;$sf.LineAlignment=[System.Drawing.StringAlignment]::Center
        $tb=New-Object System.Drawing.SolidBrush($fg)
        $g.DrawString($text,$font,$tb,(New-Object System.Drawing.RectangleF(0,0,$size,($size+1))),$sf)
        $tb.Dispose();$sf.Dispose();$font.Dispose()
    } finally { $g.Dispose() }
    try { return $bmp.GetHicon() } finally { $bmp.Dispose() }
}

function Initialize-YumTray {
    if($null -ne $script:Yum.TrayIcon){return}
    $icon=New-Object System.Windows.Forms.NotifyIcon
    $icon.Text='YUMRAM'
    $menu=New-Object System.Windows.Forms.ContextMenuStrip
    $open=$menu.Items.Add('Open YUMRAM');$open.Font=New-Object System.Drawing.Font($open.Font,[System.Drawing.FontStyle]::Bold)
    $free=$menu.Items.Add('Free RAM now')
    $mon=$menu.Items.Add('Start monitoring')
    $mini=$menu.Items.Add('Show mini bar');$mini.ToolTipText='A small floating bar with RAM, CPU, GPU and disk. Drag it anywhere.'
    $mini.Add_Click({ try{ $mb=$script:Yum['MiniBar']; if($null -ne $mb -and $mb.Window.IsVisible){ Hide-YumMiniBar }else{ $mb=Initialize-YumMiniBar; $mb.Window.Show() } }catch{ Write-YumLogException -Context 'Tray mini bar failed' -Exception $_.Exception } })
    $script:Yum['TrayMenuMini']=$mini
    # 5.28.9 (GitHub #60): shown only while a connected VPN gets no answer (Invoke-YumVpnLivenessWatch).
    $vpn=$menu.Items.Add('Reconnect the VPN');$vpn.ToolTipText='The VPN server stopped answering. Opens the VPN page and connects again.';$vpn.Visible=$false
    $vpn.Add_Click({ try{ Invoke-YumVpnReconnectFromTray }catch{ Write-YumLogException -Context 'Tray VPN reconnect failed' -Exception $_.Exception } })
    $script:Yum['TrayMenuVpn']=$vpn
    # 5.28.9 (CEO): the kill switch keeps blocking until you choose - so the other choice is here too.
    $vpnOff=$menu.Items.Add('Turn the VPN off (internet without VPN)');$vpnOff.ToolTipText='Stops the VPN and its block, so this PC uses the internet directly again.';$vpnOff.Visible=$false
    $vpnOff.Add_Click({ try{ Invoke-YumVpnReconnectFromTray -Action wgdisconnect }catch{ Write-YumLogException -Context 'Tray VPN off failed' -Exception $_.Exception } })
    $script:Yum['TrayMenuVpnOff']=$vpnOff
    [void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
    $report=$menu.Items.Add('Report a problem…');$report.ToolTipText='Shows you the report first (no user or PC names in it), then opens GitHub''s form in your browser, filled in. It is public only after you press Create there.'
    $report.Add_Click({ [void](Open-YumReportProblem) })
    $mail=$menu.Items.Add('E-mail a problem…');$mail.ToolTipText='Opens your mail program addressed to bmjsoftware@gmail.com, with the report copied to paste in. No account needed; nothing is sent until you press Send.'
    $mail.Add_Click({ [void](Open-YumReportEmail) })
    $exit=$menu.Items.Add('Exit YUMRAM')
    $open.Add_Click({ Show-YumMainWindow })
    $free.Add_Click({ try{ if(Request-YumMemoryReclaim -Mode Quick){ $script:Yum.TrayReclaimPending=$true; Set-YumFooter 'Freeing RAM from the tray…' } }catch{ Write-YumLogException -Context 'Tray Free RAM failed' -Exception $_.Exception } })
    $mon.Add_Click({ try{ if($null -eq $script:Yum.TelemetryTimer){Start-YumMonitoring}else{Stop-YumMonitoring} }catch{ Write-YumLogException -Context 'Tray monitoring toggle failed' -Exception $_.Exception } })
    $exit.Add_Click({ $go=$true; try{ $go=((Confirm-YumExitWithPausedPrograms) -and (Confirm-YumExitWhileWiping) -and (Confirm-YumExitWithoutExe)) }catch{}; if($go){ Exit-YumApp -Reason 'tray menu' } })   # 5.28.8: asks first while a program is still paused
    $menu.Add_Opening({
        try{
            $script:Yum.TrayMenuMonitor.Text=if($null -eq $script:Yum.TelemetryTimer){'Start monitoring'}else{'Stop monitoring'}
            $script:Yum.TrayMenuFreeRam.Enabled=-not (Test-YumReclaimBusy)
            try{ $script:Yum['TrayMenuVpn'].Visible=[bool][string]$script:Yum['VpnNoAnswer']; $script:Yum['TrayMenuVpnOff'].Visible=[bool][string]$script:Yum['VpnNoAnswer'] }catch{}
            $mb=$script:Yum['MiniBar']; $script:Yum['TrayMenuMini'].Text=if($null -ne $mb -and $mb.Window.IsVisible){'Hide mini bar'}else{'Show mini bar'}
        }catch{}
    })
    $icon.ContextMenuStrip=$menu
    $icon.Add_MouseClick({ param($s,$e) if($e.Button -eq [System.Windows.Forms.MouseButtons]::Left){ Show-YumMainWindow } })
    # 5.28.9 (GitHub #60): a message can say what clicking it opens (Show-YumTrayNotice -OnClick).
    $icon.Add_BalloonTipClicked({ try{ $what=[string]$script:Yum['TrayNoticeClick']; $script:Yum['TrayNoticeClick']=''; Show-YumMainWindow; if($what -eq 'vpn'){ Show-YumVpn }elseif($what -eq 'overview'){ Open-YumPage -Key 'Overview' } }catch{} })
    $script:Yum.TrayIcon=$icon
    $script:Yum.TrayMenu=$menu
    $script:Yum.TrayMenuMonitor=$mon
    $script:Yum.TrayMenuFreeRam=$free
    $script:Yum.TrayIconHandle=[IntPtr]::Zero
    $script:Yum.TrayLastKey=''
    Update-YumTray -Percent 0 -AvailableGB 0 -Force
    $icon.Visible=$true
}

function Update-YumTray {
    # Cheap when nothing changed: the icon is only redrawn when the rounded % or the level changes.
    param([double]$Percent,[double]$AvailableGB,[switch]$Force)
    $icon=$script:Yum.TrayIcon
    if($null -eq $icon){return}
    try{
        $p=[int][math]::Round($Percent);$level=Get-YumTrayLevel -Percent $Percent
        $key="$p|$level"
        if($Force -or $key -ne [string]$script:Yum.TrayLastKey){
            $handle=New-YumTrayIconHandle -Percent $p -Level $level
            $old=$script:Yum.TrayIconHandle
            $icon.Icon=[System.Drawing.Icon]::FromHandle($handle)
            $script:Yum.TrayIconHandle=$handle
            if($old -ne [IntPtr]::Zero){[void][YumTrayNative]::DestroyIcon($old)}
            $script:Yum.TrayLastKey=$key
        }
        $state=if($null -ne $script:Yum.TelemetryTimer){'monitoring'}else{'paused'}
        $text=('YUMRAM: {0}% used, {1:N1} GB free ({2})' -f $p,$AvailableGB,$state)
        if([int]$script:Yum['OwnExeGone'] -ge 2){ $text=('YUMRAM.exe is missing - {0}% RAM used' -f $p) }   # 5.29.3 (Invoke-YumOwnExeWatch)
        if([string]$script:Yum['VpnNoAnswer']){ $text=('YUMRAM: VPN not answering - {0}% RAM used' -f $p) }   # 5.28.9 (GitHub #60)
        if($text.Length -gt 63){$text=$text.Substring(0,63)}   # NotifyIcon.Text limit on .NET Framework
        if($icon.Text -ne $text){$icon.Text=$text}
    }catch{}
}

function Show-YumMainWindow {
    $w=$script:Yum.Window
    if($null -eq $w){return}
    try{ Hide-YumMiniBar }catch{}
    try{
        if(-not $w.IsVisible){$w.Show()}
        if($w.WindowState -eq [System.Windows.WindowState]::Minimized){$w.WindowState=[System.Windows.WindowState]::Normal}
        [void]$w.Activate()
    }catch{}
    try{ if($null -ne $script:Yum['RansomWindow']){ Set-YumRansomFront } }catch{}   # 5.29.3: a question of the ransomware guard is waiting
}

function Invoke-YumSelfTrim {
    try{
        $before=(Get-Process -Id $PID).WorkingSet64
        [GC]::Collect();[GC]::WaitForPendingFinalizers();[GC]::Collect()
        $r=Invoke-YumEmptyWorkingSet -Process (Get-Process -Id $PID)
        $after=(Get-Process -Id $PID).WorkingSet64
        Write-YumLog ('Hidden in the tray: YUMRAM released its own idle memory ({0:N0} MB -> {1:N0} MB).' -f ($before/1MB),($after/1MB))
    }catch{}
}

function Hide-YumToTray {
    $w=$script:Yum.Window
    if($null -eq $w -or $null -eq $script:Yum.TrayIcon){return}
    $w.Hide()
    # 5.8.1: a RAM tool should practise what it preaches. Once hidden (and still hidden 10 s later),
    # release YUMRAM's own idle memory: one GC + trim of its own working set. Pages stay in standby.
    try{
        if($null -ne $script:Yum['SelfTrimTimer']){$script:Yum['SelfTrimTimer'].Stop()}
        $st=New-Object System.Windows.Threading.DispatcherTimer;$st.Interval=[TimeSpan]::FromSeconds(10)
        $st.Add_Tick({param($s,$e)$s.Stop();try{if(-not $script:Yum.Window.IsVisible){Invoke-YumSelfTrim}}catch{}})
        $script:Yum['SelfTrimTimer']=$st;$st.Start()
    }catch{}
    if(-not [bool]$script:Yum.TrayHintShown){
        $script:Yum.TrayHintShown=$true
        try{ $script:Yum.TrayIcon.ShowBalloonTip(4000,'YUMRAM is still running','It keeps working from the notification area. Click the icon to open it.',[System.Windows.Forms.ToolTipIcon]::Info) }catch{}
    }
}

function Exit-YumApp {
    # Really quit (tray "Exit YUMRAM", installing an update, Windows signing out). The X button only hides.
    # 5.28.9: one log line says who closed YUMRAM (the tray's Exit left none). No reason given: the calling function's name.
    param([string]$Reason='')
    if([string]::IsNullOrWhiteSpace($Reason)){
        $Reason='unknown'
        try{ $calls=@(Get-PSCallStack); if($calls.Count -gt 1 -and -not [string]::IsNullOrWhiteSpace([string]$calls[1].FunctionName) -and [string]$calls[1].FunctionName -ne '<ScriptBlock>'){ $Reason=[string]$calls[1].FunctionName } }catch{}
    }
    try{ Write-YumLog ('Exit requested: {0}.' -f $Reason) }catch{}
    $script:Yum['ExitRequested']=$true
    try{ $script:Yum.Window.Close() }catch{}
}

function Restart-YumAsAdministrator {
    # 5.15.2: one click from a page that needs administrator (Disk cleanup's Windows files, hidden system programs).
    # Uses the no-prompt task when it is set up, otherwise one Windows prompt. If the prompt is declined, nothing changes.
    if(Test-YumIsElevated){return $true}
    if(-not (Confirm-YumExitWhileWiping)){ return $false }
    try{
        if((Test-YumElevatedTaskCurrent)){
            Stop-YumSingleInstance
            if(Start-YumViaElevatedTask){ Write-YumLog 'Restarting as administrator (no-prompt task).'; Exit-YumApp; return $true }
        }
        $scriptPath=Join-Path $script:Yum.Root 'App\YUMRAM.ps1'
        $powershell=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        Stop-YumSingleInstance   # the new instance must not find this one still holding the "already running" lock
        $p=Start-Process -FilePath $powershell -Verb RunAs -WindowStyle Hidden -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}" -AskedForRights' -f $scriptPath) -WorkingDirectory $script:Yum.Root -PassThru -ErrorAction Stop   # 5.29.3 (line 255): the new one knows it was asked for
        if($null -ne $p){ Write-YumLog 'Restarting as administrator.'; Exit-YumApp; return $true }
    }catch{
        # Prompt declined or failed: take the single-instance lock back and keep running as before.
        try{ $m=New-Object System.Threading.Mutex($false,'Local\YUMRAM-V5-SingleInstance'); if($m.WaitOne(0)){ $script:Yum.SingleInstanceMutex=$m; $script:Yum.SingleInstanceOwned=$true } else { $m.Dispose() } }catch{}
        try{ Show-YumToast -Kind 'Warn' -Text 'YUMRAM keeps running without administrator.' }catch{}
    }
    return $false
}

function Test-YumCloseToBackground {
    # 5.15.2 (user request: "close should put it to task bar to run in background").
    if([bool]$script:Yum['ExitRequested']){return $false}
    $c=$script:Yum.Config['CloseToBackground']
    return (($null -eq $c) -or [bool]$c)
}

function Invoke-YumCloseToBackground {
    # With the tray icon: hide to the notification area. Without it: minimize to the taskbar (never vanish).
    $w=$script:Yum.Window
    if(Test-YumMiniBarPreferred){ Show-YumMiniBar; try{ Write-YumLog 'Window closed with X: YUMRAM keeps running as the mini bar.' }catch{}; return }
    if($null -ne $script:Yum.TrayIcon){
        $first=-not [bool]$script:Yum['CloseHintShown']; $script:Yum['CloseHintShown']=$true
        $script:Yum.TrayHintShown=$true
        Hide-YumToTray
        if($first){ try{ $script:Yum.TrayIcon.ShowBalloonTip(6000,'YUMRAM is still running','Closing the window keeps YUMRAM working in the background. Click the icon near the clock to open it; right-click it and choose Exit YUMRAM to quit.',[System.Windows.Forms.ToolTipIcon]::Info) }catch{} }
    } else {
        $w.WindowState=[System.Windows.WindowState]::Minimized
    }
    try{ Write-YumLog 'Window closed with X: YUMRAM keeps running in the background.' }catch{}
}

if (-not ('YumFlashNative' -as [type])) {
    Add-YumCompiledType -TypeName 'YumFlashNative' -Source @'
using System;
using System.Runtime.InteropServices;
public static class YumFlashNative {
    [StructLayout(LayoutKind.Sequential)]
    struct FLASHWINFO { public uint cbSize; public IntPtr hwnd; public uint dwFlags; public uint uCount; public uint dwTimeout; }
    [DllImport("user32.dll")] static extern bool FlashWindowEx(ref FLASHWINFO info);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongW")] static extern int GetWindowLong(IntPtr hwnd, int index);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongW")] static extern int SetWindowLong(IntPtr hwnd, int index, int value);
    // Takes the X (and the system menu) off a window whose question has to be answered.
    public static void HideClose(IntPtr hwnd) { if (hwnd != IntPtr.Zero) SetWindowLong(hwnd, -16, GetWindowLong(hwnd, -16) & ~0x80000); }
    // Flashes the taskbar button until the window is brought to the front (FLASHW_TRAY | FLASHW_TIMERNOFG). It never
    // takes the focus, so a game in front keeps it.
    public static bool FlashUntilFront(IntPtr hwnd) {
        if (hwnd == IntPtr.Zero) return false;
        FLASHWINFO f = new FLASHWINFO();
        f.cbSize = (uint)Marshal.SizeOf(typeof(FLASHWINFO)); f.hwnd = hwnd; f.dwFlags = 2 | 12; f.uCount = 0; f.dwTimeout = 0;
        FlashWindowEx(ref f);
        return true;
    }
}
'@
}

function Get-YumNoticeRoute {
    # 5.28.9 (TODO 185): where a message goes. With the tray icon: its balloon. Without it: a message inside YUMRAM when
    # its window is open in front; otherwise it is kept for when you next open YUMRAM, and the taskbar button flashes
    # (it never takes the focus, so a game in front is not interrupted). Pure (tested).
    param([bool]$HasTray,[bool]$Visible,[bool]$Minimized,[bool]$Active)
    if($HasTray){ return 'Balloon' }
    if($Visible -and -not $Minimized -and $Active){ return 'Toast' }
    return 'Keep'
}

function Send-YumNoticeWithoutTray {
    # No tray icon (Settings: tray icon off): the message is never dropped. Returns the route taken.
    param([string]$Title,[string]$Text,[switch]$Warning)
    $w=$script:Yum.Window
    $vis=$false; $min=$false; $act=$false
    try{ if($null -ne $w){ $vis=[bool]$w.IsVisible; $min=($w.WindowState -eq [System.Windows.WindowState]::Minimized); $act=[bool]$w.IsActive } }catch{}
    $route=Get-YumNoticeRoute -HasTray $false -Visible $vis -Minimized $min -Active $act
    $line=$(if($Text){ '{0}: {1}' -f $Title,$Text }else{ $Title })
    if($route -eq 'Toast'){ try{ Show-YumToast -Text $line -Kind $(if($Warning){'Warn'}else{'Ok'}) -Seconds 8 }catch{}; return $route }
    if($null -eq $script:Yum['HeldNotices']){ $script:Yum['HeldNotices']=New-Object System.Collections.Generic.List[object] }
    $q=$script:Yum['HeldNotices']
    for($i=$q.Count-1;$i -ge 0;$i--){ if([string]$q[$i].Title -eq $Title){ $q.RemoveAt($i) } }   # the newest of the same message
    $q.Add([pscustomobject]@{Title=$Title;Line=$line;Warning=[bool]$Warning})
    while($q.Count -gt 5){ $q.RemoveAt(0) }
    if($null -ne $w -and -not [bool]$script:Yum['HeldNoticeHook']){
        $script:Yum['HeldNoticeHook']=$true
        try{ $w.Add_Activated({ try{ [void](Show-YumHeldNotices) }catch{} }) }catch{}
    }
    if($vis){ try{ [void][YumFlashNative]::FlashUntilFront((New-Object System.Windows.Interop.WindowInteropHelper($w)).Handle) }catch{} }
    # 5.28.9 (QA/CEO): only the title goes to the log - a message's text can hold a Wi-Fi name.
    try{ Write-YumLog ('Kept for when YUMRAM is opened (no tray icon): {0}' -f $Title) }catch{}
    return $route
}

function Show-YumHeldNotices {
    # Shows what was kept while YUMRAM was in the background (when its window is next brought to the front). Returns the text.
    $q=$script:Yum['HeldNotices']; if($null -eq $q -or $q.Count -eq 0){ return '' }
    $items=@($q.ToArray()); $q.Clear()
    $warn=(@($items | Where-Object { $_.Warning }).Count -gt 0)
    $text=$(if($items.Count -eq 1){ [string]$items[0].Line }else{ 'While YUMRAM was in the background: '+((@($items | ForEach-Object { [string]$_.Title })) -join ' · ') })
    try{ Show-YumToast -Text $text -Kind $(if($warn){'Warn'}else{'Ok'}) -Seconds 10 }catch{}
    try{ Set-YumFooter (' '+$text) }catch{}
    return $text
}

function Show-YumTrayNotice {
    # -Warning: the warning icon. -OnClick (5.28.9): what clicking the message opens ('vpn' = the VPN page, 'overview' = the Overview), else the window.
    # 5.28.9 (TODO 185): without the tray icon the message is shown in YUMRAM or kept for the next time it is opened.
    param([string]$Title,[string]$Text,[switch]$Warning,[string]$OnClick='')
    if($null -eq $script:Yum.TrayIcon){ [void](Send-YumNoticeWithoutTray -Title $Title -Text $Text -Warning:$Warning); return }
    if($Text.Length -gt 250){$Text=$Text.Substring(0,247)+'...'}   # balloon text limit is 255
    if($Title.Length -gt 63){$Title=$Title.Substring(0,60)+'...'}  # balloon title limit is 63
    $script:Yum['TrayNoticeClick']=$OnClick
    try{ $script:Yum.TrayIcon.ShowBalloonTip(5000,$Title,$Text,$(if($Warning){[System.Windows.Forms.ToolTipIcon]::Warning}else{[System.Windows.Forms.ToolTipIcon]::Info})) }catch{}
}

function Show-YumOverviewBox {
    # A box at the top of the Overview: it stays, unlike the small message that goes away.
    param([string]$Name,[bool]$On)
    $b=$script:Yum.Ui[$Name]; if($null -ne $b){ $b.Visibility=$(if($On){'Visible'}else{'Collapsed'}) }
}
function Invoke-YumOwnExeWatch {
    # 5.29.3 (D-048, D-065): the open YUMRAM looks whether its YUMRAM.exe is still there: 20 seconds after the start, then every
    # 30 seconds. It is said after two looks in a row, so a file that is just being replaced is no message. Its only
    # purpose is telling the person (D-025). Words: WORDS-UNTOLD-CASES-QA, part A; the box itself is in MainWindow.xaml.
    param([datetime]$Now=(Get-Date))
    $y=$script:Yum
    if($null -eq $y['OwnExeNext']){ $y['OwnExeNext']=$Now.AddSeconds(20); return }
    if($Now -lt [datetime]$y['OwnExeNext']){ return }
    $y['OwnExeNext']=$Now.AddSeconds(30)
    if(-not (Test-YumOwnExeMissing)){ if([int]$y['OwnExeGone'] -ge 2){ Show-YumOverviewBox -Name 'ExeBanner' -On $false; Write-YumLog 'YUMRAM.exe is back.' }; $y['OwnExeGone']=0; return }
    $y['OwnExeGone']=[int]$y['OwnExeGone']+1
    if([int]$y['OwnExeGone'] -ne 2){ return }
    Write-YumLog 'YUMRAM.exe is missing from YUMRAM''s folder. YUMRAM goes on; the person was told.'
    Show-YumOverviewBox -Name 'ExeBanner' -On $true
    Show-YumTrayNotice -Title 'YUMRAM.exe is missing' -Text 'YUMRAM keeps running until you close it. After that, it can''t be opened from its icon. Click to see what to do.' -Warning -OnClick 'overview'
}
function Confirm-YumExitWithoutExe {
    # Closing by hand while YUMRAM.exe is missing asks first; "Keep it open" is the default. An update, the setup, a restart and
    # Windows shutting down don't ask.
    param([scriptblock]$Ask={ param($Text) (Show-YumConfirmOption -Title 'YUMRAM' -Heading $Text -OkText 'Close anyway' -CancelText 'Keep it open' -Warning -DefaultCancel).Ok })
    if(-not (Test-YumOwnExeMissing)){ return $true }
    return [bool](& $Ask 'YUMRAM.exe is missing, so YUMRAM can''t be opened from its icon after you close it. Close it anyway?')
}
function Invoke-YumUnfinishedUpdateWatch {
    # 5.29.3 (D-048, D-065): an update that never landed is said at YUMRAM's next start, after one try. Not when an update that
    # broke off half-way was already put right at this start and said so (config-reset-notice.txt, Q-088).
    # Words: WORDS-UNTOLD-CASES-QA, part B.
    param([datetime]$Now=(Get-Date),[datetime]$Started=(Get-Process -Id $PID).StartTime)
    $y=$script:Yum
    if($null -ne $y['UnfinishedNext'] -and $Now -lt [datetime]$y['UnfinishedNext']){ return }
    $y['UnfinishedNext']=$Now.AddSeconds(5)
    if(($Now-$Started).TotalMinutes -gt 10){ $y['UnfinishedNext']=[datetime]::MaxValue; return }   # a try of an earlier YUMRAM is found by now
    $v=Get-YumUnfinishedUpdate -Now $Now -Started $Started; if(-not $v){ return }
    Set-YumUnfinishedUpdateTold; $y['UnfinishedNext']=[datetime]::MaxValue
    $have=[string]$y.Config['Version']; Write-YumLog ('The update to {0} did not finish; this is still version {1}.' -f $v,$have)
    if([string]$y['StartNote'] -match '^The last update was interrupted'){ return }
    $head='The update to YUMRAM {0} didn''t finish.' -f $v; $first='You still have version {0}, and your settings are unchanged.' -f $have
    if($null -ne $y.Ui['UnfinishedBanner']){
        $y.Ui.UnfinishedTitle.Text=$head
        $y.Ui.UnfinishedText.Text=$first+"`n`n"+'You can try the update again. If it breaks off again, look in Windows Security, under "Protection history". If an entry there names YUMRAM, leave Windows Security on, don''t press Allow, and tell us the name it shows.'
        Show-YumOverviewBox -Name 'UnfinishedBanner' -On $true
    }
    # The message near the clock only when the window isn't on the screen: the box says it already.
    $seen=$false; try{ $seen=([bool]$y.Window.IsVisible -and $y.Window.WindowState -ne [System.Windows.WindowState]::Minimized) }catch{}
    if(-not $seen){ Show-YumTrayNotice -Title 'The last update didn''t finish' -Text ($head+' '+$first) -Warning -OnClick 'overview' }
}

function Remove-YumTray {
    $icon=$script:Yum.TrayIcon
    if($null -eq $icon){return}
    try{$icon.Visible=$false}catch{}
    try{$icon.Dispose()}catch{}
    try{$script:Yum.TrayMenu.Dispose()}catch{}
    try{ if($script:Yum.TrayIconHandle -ne [IntPtr]::Zero){[void][YumTrayNative]::DestroyIcon($script:Yum.TrayIconHandle)} }catch{}
    $script:Yum.TrayIcon=$null;$script:Yum.TrayMenu=$null;$script:Yum.TrayIconHandle=[IntPtr]::Zero
}
