#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.21.0: one-click PC health check (what CCleaner "Health Check", Microsoft PC Manager "Health check" and Advanced
# SystemCare's one-click scan do), built from YUMRAM's own checks: protection gaps, threat check, program / driver /
# firmware updates, junk, free space, startup apps, Windows bloat, broken uninstall entries, virus scans, open Wi-Fi,
# a restart waiting for updates and long uptime. Read-only: many lines have a button to the right page.
# Deliberately NOT included: "registry cleaning" - it gives no measurable speed-up and is a known cause of breakage.

# 5.28.6 (GitHub #40): the background health job does not load UI\Shell.ps1, so Get-YumPageTitle is missing there and
# the button read "Open DiskCleanup ›". The same friendly names, built in.
function Get-YumHealthPageName {
    param([string]$Key)
    $names=@{Overview='Overview';Health='Health check';Processes="What's running";ReclaimCenter='Reclaim Center';Startup='Startup apps';WindowsBloat='Windows bloat';DiskCleanup='Disk cleanup';Uninstaller='Uninstall programs';Security='Security';Vpn='VPN';Updates='Updates';Intelligence="What's on my PC";Diagnostics='Diagnostics';Settings='Settings';About='About'}
    if($Key -and $names.ContainsKey($Key)){ return $names[$Key] }
    return $Key
}

function New-YumHealthItem {
    param([string]$Area,[string]$Name,[string]$State,[string]$Text,[string]$Advice='',[string]$Page='',[string]$StateText='',[int]$Count=0,[switch]$NotMade,[object[]]$Parts=@())
    # Parts (5.29.3, line 204): what the line is about, one by one (New-YumHealthPart), so "Mark as known" is about exactly these.
    # NotMade (5.29.3, Q-064): this check gave no answer. Such a line never counts as fine.
    if(-not $StateText){ $StateText=switch($State){'Good'{'Good'};'Warning'{'Worth a look'};'Bad'{'Fix this'};default{'Info'}} }
    $pt=if($Page -and (Get-Command Get-YumPageTitle -ErrorAction SilentlyContinue)){ Get-YumPageTitle -Key $Page }else{ Get-YumHealthPageName -Key $Page }
    [pscustomobject]@{Area=$Area;Name=$Name;State=$State;StateText=$StateText;Text=$Text;Advice=$Advice;Page=$Page;ActionText=$(if($Page){'Open {0} ›' -f $pt}else{''});Count=$Count;Known=$false;OriginalState=$State;OriginalStateText=$StateText;OriginalAdvice=$Advice;NotMade=[bool]$NotMade;Parts=@($Parts | Where-Object { $_ })}
}
function New-YumHealthPart {
    # One gap, startup item or find. The Id is a short checksum: it goes into health-known.json, where no path has to stand.
    # Numbers in it don't count, so the same gap with another number stays the same one (GitHub #40); a find's path is exact.
    param([string]$Id,[string]$Name,[switch]$Loose)
    $x=$(if($Loose){ ConvertTo-YumHealthKey $Id }else{ $Id.ToLowerInvariant() })
    $sha=[Security.Cryptography.SHA256]::Create(); try{ $h=([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($x))) -replace '-','').Substring(0,16).ToLowerInvariant() }finally{ $sha.Dispose() }
    return [pscustomobject]@{Id=$h;Name=$Name}
}

function Get-YumHealthNotMade {
    # 5.29.3 (Q-064): the lines of checks that gave no answer (also on the Security page). Always an array.
    param([object[]]$Items)
    return ,@($Items | Where-Object { $null -ne $_ -and $null -ne $_.PSObject.Properties['NotMade'] -and [bool]$_.NotMade })
}

function Get-YumHealthScore {
    # 100 minus 15 per real problem and 5 per thing worth a look (a single area cannot sink the score alone).
    param([object[]]$Items)
    $bad=@($Items | Where-Object { $_.State -eq 'Bad' }).Count; $warn=@($Items | Where-Object { $_.State -eq 'Warning' }).Count
    $s=100-[math]::Min(60,15*$bad)-[math]::Min(35,5*$warn)
    $label=if($s -ge 90){'Excellent'}elseif($s -ge 75){'Good'}elseif($s -ge 55){'Needs attention'}else{'Needs care'}
    return [pscustomobject]@{Score=[int][math]::Max(0,$s);Label=$label;Bad=$bad;Warning=$warn}
}

function Get-YumBatteryHealth {
    # 5.22.1: how much charge the battery still holds compared with new (Windows' battery report; no admin needed).
    # $null on desktops / when Windows has no battery data.
    $x=Join-Path $env:TEMP ('yum-battery-'+[guid]::NewGuid().ToString('N')+'.xml')
    try{
        $null=& powercfg.exe /batteryreport /xml /output $x 2>&1
        if(-not [IO.File]::Exists($x)){ return $null }
        [xml]$b=[IO.File]::ReadAllText($x)
        $bat=@($b.BatteryReport.Batteries.Battery) | Select-Object -First 1
        if($null -eq $bat -or -not [double]$bat.DesignCapacity){ return $null }
        $design=[double]$bat.DesignCapacity
        # 5.23.0 (found on a real laptop): one reading can be far off - the battery's charge gauge drifts (10% one week,
        # 60% the next). Use the median of the last 90 days of Windows' capacity history, and say when the gauge is
        # unstable (it needs a calibration: charge to 100%, run down to ~5%, charge to 100% again).
        # One value per week (Windows logs daily some weeks and weekly others - a run of daily readings must not outweigh
        # months of weekly ones): the week's highest reading, since a gauge that has not seen a full charge reads low.
        $since=(Get-Date).AddDays(-182); $weeks=@{}
        foreach($h in @($b.BatteryReport.History.HistoryEntry)){ try{ $d=[datetime]$h.StartDate; $v=[double]$h.FullChargeCapacity; if($d -ge $since -and $v -gt 0){ $k=[int][math]::Floor(($d-[datetime]'2000-01-03').TotalDays/7); if(-not $weeks.ContainsKey($k) -or $v -gt $weeks[$k]){ $weeks[$k]=$v } } }catch{} }
        $vals=@($weeks.Values)
        $now=[double]$bat.FullChargeCapacity
        $full=$now; $minP=$null; $maxP=$null; $unstable=$false
        if($vals.Count -ge 4){
            $s=@($vals | Sort-Object); $full=$s[[int][math]::Floor($s.Count/2)]
            $minP=[math]::Round(100*$s[0]/$design); $maxP=[math]::Round(100*$s[-1]/$design)
            $unstable=(($maxP-$minP) -ge 30)
        }
        $pct=[math]::Round(100.0*$full/$design)
        return [pscustomobject]@{Percent=[int][math]::Min(100,$pct);NowPercent=[int][math]::Min(100,[math]::Round(100*$now/$design));MinPercent=$minP;MaxPercent=$maxP;Unstable=$unstable;Samples=$vals.Count;DesignWh=[math]::Round($design/1000,1);FullWh=[math]::Round($full/1000,1);Cycles=[int]$bat.CycleCount;Name=([string]$bat.Id).Trim()}
    }catch{ return $null }
    finally{ try{ if([IO.File]::Exists($x)){ [IO.File]::Delete($x) } }catch{} }
}

function Get-YumBatteryChargeState {
    # 5.28.9 (CEO, TODO 68): is the laptop plugged in, is it charging, and how full is it - Windows' own battery reading
    # (Win32_Battery BatteryStatus and EstimatedChargeRemaining; read-only, no administrator). -Battery = stand-in
    # readings for tests. $null = no battery or no reading. PluggedIn / Charging are $null when Windows does not say.
    # BatteryStatus: 1 = on battery, 2 = plugged in (not necessarily charging), 3 = full, 4 / 5 = low / critical on
    # battery, 6-9 = charging; anything else (10, 11 "partly charged") says nothing about the charger.
    param([object[]]$Battery=$null)
    if($null -eq $Battery){ try{ $Battery=@(Get-CimInstance Win32_Battery -ErrorAction Stop) }catch{ return $null } }
    $b=@($Battery | Where-Object { $null -ne $_ }) | Select-Object -First 1
    if($null -eq $b){ return $null }
    $st=0; try{ $st=[int]$b.BatteryStatus }catch{}
    $pct=$null; try{ if($null -ne $b.EstimatedChargeRemaining){ $pct=[int]$b.EstimatedChargeRemaining } }catch{}
    $plugged=if($st -in 2,3,6,7,8,9){ $true }elseif($st -in 1,4,5){ $false }else{ $null }
    $charging=if($st -in 6,7,8,9){ $true }elseif($st -in 1,2,3,4,5){ $false }else{ $null }
    return [pscustomobject]@{PluggedIn=$plugged;Charging=$charging;Percent=$pct;Status=$st}
}

function Get-YumBatteryHealthItem {
    # The Health check's battery line, from Get-YumBatteryHealth's reading ($null = no battery: no line).
    # 5.28.9 (TODO 68, "do it ourselves"): the advice no longer sends people to a laptop maker's app for a charge limit.
    # Windows has no setting or documented interface for a charge limit that works on every laptop, so the line says
    # only what YUMRAM sees - how worn the battery is - and names no other program.
    # -Charge (Get-YumBatteryChargeState): plugged in, not charging and below about 95% = the laptop stops charging
    # before full, so a charge limit is on; the calibration advice then says to turn it off for the calibration.
    param($Battery,$Charge=$null)
    $b=$Battery
    if($null -eq $b){ return }
    $txt=('Holds about {0}% of its charge when new ({1} of {2} Wh, typical of the last 6 months){3}{4}' -f $b.Percent,$b.FullWh,$b.DesignWh,$(if($b.Unstable){'  •  readings jump between {0}% and {1}% (today {2}%)' -f $b.MinPercent,$b.MaxPercent,$b.NowPercent}else{''}),$(if($b.Cycles){'  •  {0} charge cycles' -f $b.Cycles}else{''}))
    $cal=' Its charge gauge is unreliable (readings jump week to week): calibrate it - charge it full (if the PC stops charging at about 80%, a battery-care charge limit is on - turn it off for this), use it on battery down to about 5%, then charge it full again in one go. The reading is usually right again after that.'
    $limited=$false
    if($null -ne $Charge){ try{ $limited=($Charge.PluggedIn -eq $true -and $Charge.Charging -eq $false -and $null -ne $Charge.Percent -and [int]$Charge.Percent -lt 95) }catch{} }
    if($limited){ $cal+=' Your laptop stops charging before full, so a charge limit is on. Turn it off for the calibration and back on afterwards.' }
    if($b.Percent -lt 50){ New-YumHealthItem 'Hardware' 'Battery is badly worn' 'Bad' $txt ('It holds about half or less of what it did when new, so it runs out much sooner. A replacement battery brings the full time back; until then keep the charger nearby.'+$(if($b.Unstable){$cal}else{''})) '' }
    elseif($b.Percent -lt 80){ New-YumHealthItem 'Hardware' 'Battery is wearing' 'Warning' $txt ('Normal ageing: it holds less than when it was new, so it runs out a little sooner.'+$(if($b.Unstable){$cal}else{''})) '' }
    elseif($b.Unstable){ New-YumHealthItem 'Hardware' 'Battery gauge needs calibrating' 'Warning' $txt $cal.Trim() '' }
    else{ New-YumHealthItem 'Hardware' 'Battery is in good shape' 'Good' $txt '' '' }
}

function Get-YumDriveHealth {
    # Windows' own health status per drive; wear and temperature too when YUMRAM runs as administrator.
    @(Get-PhysicalDisk -ErrorAction SilentlyContinue | ForEach-Object {
        $rel=$null; try{ $rel=$_ | Get-StorageReliabilityCounter -ErrorAction Stop }catch{}
        # 5.28.8 (group 7): the drive letters on it, so a failing drive is named the way people see it ("drive D:").
        $letters=@(); try{ $letters=@(Get-Partition -DiskNumber ([int]$_.DeviceId) -ErrorAction Stop | Where-Object { [string]$_.DriveLetter -match '^[A-Za-z]$' } | ForEach-Object { ([string]$_.DriveLetter).ToUpperInvariant()+':' } | Sort-Object) }catch{}
        [pscustomobject]@{Letters=$letters;Name=[string]$_.FriendlyName;Media=[string]$_.MediaType;Health=[string]$_.HealthStatus;Status=[string]$_.OperationalStatus;SizeGB=[int]($_.Size/1GB);Wear=$(if($rel -and $null -ne $rel.Wear){[int]$rel.Wear}else{$null});TempC=$(if($rel -and $rel.Temperature){[int]$rel.Temperature}else{$null})}
    })
}

function Get-YumDriveHealthItem {
    # One line of the Health check for one drive. 5.29.3 (Q-063): "healthy" only when Windows says so. A drive Windows knows
    # nothing about (many USB and RAID drives) was shown as healthy, in green.
    param($Drive)
    $d=$Drive
    $extra=@(); if($null -ne $d.Wear){ $extra+=('{0}% worn' -f $d.Wear) }; if($d.TempC){ $extra+=('{0} °C' -f $d.TempC) }
    $txt=('{0} ({1}, {2} GB){3}' -f $d.Name,$d.Media,$d.SizeGB,$(if($extra.Count){'  •  '+($extra -join ', ')}else{''}))
    # 5.28.8 (group 7, 1b): named by its letter, with a button that opens it in File Explorer to copy files off.
    $dl=@($d.Letters) | Select-Object -First 1
    if($d.Health -eq 'Unhealthy' -and $dl){ New-YumHealthItem 'Hardware' ('Drive {0} is reporting errors and may fail' -f $dl) 'Bad' $txt ('Copy anything important from {0} to another drive soon, then plan to replace it.' -f $dl) ('opendrive:'+$dl) | Set-YumHealthItemAction -Text ('Open drive {0}' -f $dl) }
    elseif($d.Health -eq 'Unhealthy'){ New-YumHealthItem 'Hardware' ('Drive failing: {0}' -f $d.Name) 'Bad' $txt 'Windows reports this drive as failing. Copy anything important from it to another drive soon, then plan to replace it.' '' }
    elseif($d.Health -eq 'Warning' -or ($null -ne $d.Wear -and $d.Wear -ge 80)){ New-YumHealthItem 'Hardware' ('Drive wearing out: {0}' -f $d.Name) 'Warning' $txt 'Keep a backup of your files; consider replacing the drive in the next months.' '' }
    elseif($d.Health -eq 'Healthy'){ New-YumHealthItem 'Hardware' ('Drive healthy: {0}' -f $d.Name) 'Good' $txt '' '' }
    else{ New-YumHealthItem -NotMade 'Hardware' ('Drive health not known: {0}' -f $(if($dl){'{0} ({1})' -f $d.Name,$dl}else{$d.Name})) 'Info' $txt 'Windows can''t tell how healthy this drive is, so YUMRAM can''t either. Keep a backup of your files on another drive.' '' }
}

function Get-YumRestartPendingKind {
    # 5.29.3 (line 206): WHO waits for the restart. 'Windows' = Windows' own updates; 'Program' = only files a program
    # left for Windows to replace at the next start; '' = nothing waits. The two stand-in parameters are for the test.
    param($WindowsWaits=$null,$Operations=$null)
    if($null -eq $WindowsWaits){
        $WindowsWaits=$false
        foreach($k in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired','HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'){ if(Test-Path -LiteralPath $k){ $WindowsWaits=$true } }
    }
    if([bool]$WindowsWaits){ return 'Windows' }
    if($null -eq $Operations){
        $Operations=@(); try{ $Operations=@((Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -ErrorAction Stop).PendingFileRenameOperations | Where-Object { $_ }) }catch{}
    }
    # Only files in Windows or Program Files count; deleting leftover Temp files at the next start is routine.
    if(@(@($Operations) | Where-Object { [string]$_ -match '(?i)\\Windows\\|\\Program Files' }).Count){ return 'Program' }
    return ''
}
function Get-YumRestartHealthItem {
    # 5.29.3 (line 206): the Health check's line about restarting, from what waits and how long the PC has been on
    # ($null = Windows didn't say). Nothing is returned when no line is needed. Tested.
    param([string]$Kind,$Uptime)
    # 5.28.8 (group 7, 1b): Restart now (asks first) on the line and on the page's warning bar.
    if($Kind -eq 'Windows'){ return (New-YumHealthItem 'Windows' 'Windows needs a restart to finish installing updates' 'Warning' 'Windows installed updates that only take effect after a restart.' 'Restart when it suits you - until then some fixes are not active. Save your work first.' 'restart' | Set-YumHealthItemAction -Text 'Restart now') }
    if($Kind -eq 'Program'){ return (New-YumHealthItem 'Windows' 'A restart is needed to finish an installation.' 'Warning' 'A program left files that Windows replaces at the next start.' 'Restart when it suits you. Save your work first.' 'restart' | Set-YumHealthItemAction -Text 'Restart now') }
    if($null -eq $Uptime){ return (New-YumHealthItem 'Windows' 'Restart not checked' 'Info' 'Windows did not say how long this PC has been on.' 'Run the check again.' -NotMade) }
    if($Uptime.TotalDays -gt 7){ return (New-YumHealthItem 'Windows' ('On for {0:N0} days without a restart' -f $Uptime.TotalDays) 'Info' 'Shutting down doesn''t always start Windows fresh. Restart does.' 'A restart now and then clears leaks and finishes updates.' '' 'Tip') }
}
function Get-YumRestartBarWords {
    # 5.29.3 (line 206): the words of the Health page's restart bar follow the line: Windows' own updates, or a program's
    # installation. Tested.
    param([string]$Name)
    if($Name -eq 'A restart is needed to finish an installation.'){ return [pscustomobject]@{Bold='A restart is needed';Text='to finish an installation.'} }
    return [pscustomobject]@{Bold='Windows needs a restart';Text='to finish installing updates.'}
}
function Get-YumUpToDateText {
    # 5.29.3 (line 206): "up to date" names the programs the person chose to skip, when one of them has a newer version.
    param([int]$Skipped)
    if($Skipped -gt 0){ return ('No newer versions found, apart from {0} you chose to skip.' -f $Skipped) }
    return 'winget found no newer versions.'
}
function Get-YumBatteryNoReadingsItem {
    # 5.29.3 (line 206): a battery is there (-Charge, from Get-YumBatteryChargeState) but Windows' battery report gave no
    # readings. Said as not checked - never as nothing. No battery: no line.
    param($Charge)
    if($null -eq $Charge){ return }
    return (New-YumHealthItem 'Hardware' 'Battery not checked' 'Info' 'Windows gave no readings for this battery.' '' '' -NotMade)
}
function Test-YumRestartPending {
    return ((Get-YumRestartPendingKind) -ne '')
}

function Set-YumHealthItemAction {
    # A line whose button is not a page (New-YumHealthItem names pages): its own button text.
    param([Parameter(ValueFromPipeline=$true)]$Item,[string]$Text)
    process{ if($null -ne $Item){ $Item.ActionText=$Text; $Item } }
}

function Get-YumFreeSpaceHealth {
    # Free space on the Windows drive and on every other drive with a letter (5.28.8); Get-YumHealthReport runs it.
    # 5.28.8 (owner: "it really only registars one drive usally os drive but shouldnt it do all"): every ready drive
    # with a letter is checked and named; recovery and restore partitions have no letter and are never looked at.
    $drives=@(Get-YumLocalDrives); $ok=New-Object System.Collections.Generic.List[string]
    foreach($o in @($drives | Where-Object { -not $_.IsSystem })){
        # 5.28.8: Get-YumDiskFullness - the same 10% / 15% rule as the Overview card; percent free is rounded down.
        $fu=Get-YumDiskFullness -Free $o.Free -Total $o.Total; $pf=$fu.PctFree; $full=100-$pf
        $otxt=('{0:N0} GB free of {1:N0} GB on {2}{3} ({4}% free)' -f ($o.Free/1GB),($o.Total/1GB),$o.Letter,$(if($o.Label){' ('+$o.Label+')'}else{''}),$pf)
        # The button opens What's using this drive (UI\DiskUsageDialog.ps1): Disk cleanup's junk is mostly on C:, so on
        # another drive the space comes back by moving or deleting its own big folders.
        if($fu.State -eq 'Bad'){ New-YumHealthItem 'Disk' ('{0} is {1}% full' -f $o.Letter,$full) 'Bad' $otxt ('Almost no room left on {0} - programs and games saved there can fail to save or update. See what is using it, then move or delete what you no longer need.' -f $o.Letter) ('diskusage:'+$o.Letter) | Set-YumHealthItemAction -Text ('See what''s using {0} ›' -f $o.Letter) }
        elseif($fu.State -eq 'Warning'){ New-YumHealthItem 'Disk' ('{0} is {1}% full' -f $o.Letter,$full) 'Warning' $otxt ('Keep some room free on {0} so games and programs there can update. See what is using it to find the biggest folders.' -f $o.Letter) ('diskusage:'+$o.Letter) | Set-YumHealthItemAction -Text ('See what''s using {0} ›' -f $o.Letter) }
        else{ $ok.Add(('{0} {1:N0} GB free' -f $o.Letter,($o.Free/1GB))) }
    }
    $sysT=@($drives | Where-Object { $_.IsSystem } | Select-Object -First 1)
    if($sysT.Count){ $s0=$sysT[0]; $pct=100.0*$s0.Free/$s0.Total; $txt=('{0:N0} GB free of {1:N0} GB on {2} ({3}%)' -f ($s0.Free/1GB),($s0.Total/1GB),$s0.Letter,[math]::Floor($pct)) }
    else{ $sd=$env:SystemDrive; $d=[IO.DriveInfo]::new($sd); $pct=100.0*$d.AvailableFreeSpace/$d.TotalSize; $txt=('{0:N0} GB free of {1:N0} GB on {2} ({3}%)' -f ($d.AvailableFreeSpace/1GB),($d.TotalSize/1GB),$sd,[math]::Floor($pct)) }
    if($ok.Count){ $txt+=('; ' + ($ok -join ', ')) }
    $sfu=Get-YumDiskFullness -Free ($pct) -Total 100
    if($sfu.State -eq 'Bad'){ New-YumHealthItem 'Disk' 'The Windows drive is almost full' 'Bad' $txt 'Windows updates need free space, and a nearly full drive can slow the PC down. Clean junk on the Disk cleanup page first, then use What''s using space there to find the biggest folders to move or delete.' 'DiskCleanup' }
    elseif($sfu.State -eq 'Warning'){ New-YumHealthItem 'Disk' 'The Windows drive is getting full' 'Warning' $txt 'Keep at least 15% free so updates and the page file have room.' 'DiskCleanup' }
    else{ New-YumHealthItem 'Disk' 'Enough free space' 'Good' $txt '' 'DiskCleanup' }
}

function Get-YumHealthReport {
    # Runs every check; $Progress (synchronized hashtable) gets Done/Total/Step for the progress bar. Each check is
    # isolated: one that fails becomes an Info line, never a broken report. -Offline skips the internet checks.
    param($Progress,[switch]$Offline)
    $checks=New-Object System.Collections.Generic.List[object]
    $add={ param([string]$Step,[scriptblock]$Do) $checks.Add(@{Step=$Step;Do=$Do}) }
    & $add 'Protection' {
        $c=@(Get-YumSecurityChecks); $bad=@($c | Where-Object { $_.State -eq 'Bad' }); $warn=@($c | Where-Object { $_.State -eq 'Warning' })
        $no=@($c | Where-Object { $_.PSObject.Properties['NotMade'] -and $_.NotMade })   # 5.29.3 (D-041): no answer is not "on"
        if($no.Count){ New-YumHealthItem 'Security' 'Protection only partly checked' 'Info' ('Not checked: {0}.' -f (($no | ForEach-Object Name) -join ', ')) 'Open Security and press Check again.' 'Security' -NotMade }
        if($bad.Count){ New-YumHealthItem 'Security' ('{0} protection gap{1}' -f $bad.Count,$(if($bad.Count -eq 1){''}else{'s'})) 'Bad' (($bad | ForEach-Object Name) -join ', ') 'The Security page explains each one and says what to do.' 'Security' -Count $bad.Count -Parts @($bad | ForEach-Object { New-YumHealthPart -Id ([string]$_.Name) -Name ([string]$_.Name) -Loose }) }
        elseif($warn.Count){ New-YumHealthItem 'Security' ('{0} protection setting{1} worth a look' -f $warn.Count,$(if($warn.Count -eq 1){''}else{'s'})) 'Warning' (($warn | ForEach-Object Name) -join ', ') 'Safer if you change them; each one is explained on the Security page.' 'Security' -Count $warn.Count -Parts @($warn | ForEach-Object { New-YumHealthPart -Id ([string]$_.Name) -Name ([string]$_.Name) -Loose }) }
        elseif(-not $no.Count){ New-YumHealthItem 'Security' 'Protection is on' 'Good' ('{0} checks: antivirus, firewall, administrator prompts and more.' -f $c.Count) '' 'Security' }
    }
    & $add 'Threat check' {
        $all=@(Get-YumThreatFindings); $f=@($all | Where-Object { $_.Severity -in 'High','Medium' }); $no=@($all | Where-Object { $_.Severity -eq 'Unread' })
        if($no.Count){ New-YumHealthItem 'Security' 'Threat check only partly done' 'Info' ('Not checked: {0}.' -f $no[0].What) 'Open Security and press Check again.' 'Security' -NotMade }
        if($f.Count){ New-YumHealthItem 'Security' ('{0} suspicious startup item{1}' -f $f.Count,$(if($f.Count -eq 1){''}else{'s'})) $(if(@($f | Where-Object { $_.Severity -eq 'High' }).Count){'Bad'}else{'Warning'}) (($f | Select-Object -First 3 | ForEach-Object { $_.What }) -join ', ') 'Something starts from a place malware likes. Look at it on the Security page and scan it with YUMRAM.' 'Security' -Count $f.Count -Parts @($f | ForEach-Object { New-YumHealthPart -Id ('{0}|{1}|{2}' -f $_.Where,$_.What,$_.Path) -Name ([string]$_.What) }) }
        elseif(-not $no.Count){ New-YumHealthItem 'Security' 'Nothing suspicious starts with Windows' 'Good' 'Startup entries, tasks, services, the hosts file and browser policies look normal.' '' 'Security' }
    }
    # 5.27.8 (user: "it should just be our antivirus"): YUMRAM's own scanner and its threat database, no ClamAV.
    & $add 'Virus scan' {
        $ys=Get-YumOwnScanState; $last=$ys.LastScan
        $ti=$null; try{ $ti=Get-YumThreatDbInfo }catch{}
        $age=$null; try{ if($ti -and $ti.Built){ $age=((Get-Date)-[datetime]$ti.Built).TotalDays } }catch{}
        # 5.28.6 (GitHub #40): finds need a look on the Security page. 5.29.3 (lines 203, 205): for as long as they are still there,
        # also when the last scan is old or the threat list is missing.
        if([int]$ys.Found -gt 0){
            $left=@(); try{ $left=@(Get-YumScanFindsLeft) }catch{}
            New-YumHealthItem 'Security' ('The last virus scan found {0} thing{1}' -f [int]$ys.Found,$(if([int]$ys.Found -eq 1){''}else{'s'})) 'Warning' $(if($last){'Last scan {0:d}: {1} found.' -f $last,[int]$ys.Found}else{'{0} found.' -f [int]$ys.Found}) 'Open Security to see what was found, then remove it or keep it if you trust it.' 'Security' -Count ([int]$ys.Found) -Parts @($left | ForEach-Object { New-YumHealthPart -Id ('{0}|{1}' -f ($_.Path -replace ' \(PID \d+\)$',''),$_.Threat) -Name ([IO.Path]::GetFileName((Get-YumScanFindHost -Path $_.Path))) })
        }
        # 5.28.8 (CEO): no threat list yet - said plainly, with Try now (it also retries by itself).
        if($null -eq $ti){
            $hi=New-YumHealthItem 'Security' 'The threat list hasn''t downloaded yet' 'Warning' 'YUMRAM will try again when you''re online.' 'The YUMRAM virus scan is not fully protecting this PC until it arrives. Press Try now.' 'threatdb'
            $hi.ActionText='Try now ›'; $hi
        }
        elseif($null -eq $age -or $age -gt 7){   # 5.29.3 (D-041): a list without a readable date is not a fresh one
            # 5.28.3: the button updates it directly (Invoke-YumHealthAction 'threatdb'), not only opens Security.
            $hi=New-YumHealthItem 'Security' 'YUMRAM''s threat database is old' 'Warning' ('Threat database {0}.' -f $ti.Version) 'Press Update threat database - it downloads today''s malware rules and fingerprints (a few MB).' 'threatdb'
            $hi.ActionText='Update threat database ›'; $hi
        }
        elseif($null -eq $last -or ((Get-Date)-$last).TotalDays -gt 14){ New-YumHealthItem 'Security' 'No virus scan for a while' 'Warning' $(if($last){'Last scan {0:d}.' -f $last}else{'No scan has run to its end yet.'}) 'Run a Quick scan on the Security page (a few minutes).' 'Security' }
        elseif([int]$ys.Found -gt 0){}
        else{ New-YumHealthItem 'Security' 'Virus scan done recently' 'Good' ('Last scan {0:d}: nothing found.' -f $last) '' 'Security' }
    }
    if(-not $Offline){
        & $add 'Program updates' {
            $o=Get-YumOutdatedApps; $full=([bool]$o.Readable -and [bool]$o.Complete); $why=[string]$o.Note
            # 5.28.4 (#19): programs you put on hold ("Skip this version", "Never update this") do not count.
            $all206=@($o.Apps).Count
            try{ if(Get-Command Get-YumAppHold -ErrorAction SilentlyContinue){ $hl=@(Get-YumAppHolds); $o=[pscustomobject]@{Available=$o.Available;Apps=@(@($o.Apps) | Where-Object { $null -eq (Get-YumAppHold -App $_ -Holds $hl) })} } }catch{}
            $skipped206=[math]::Max(0,$all206-@($o.Apps).Count)   # 5.29.3 (line 206): programs with a newer version that the person chose to skip
            if(-not $o.Available){ New-YumHealthItem 'Updates' 'Program updates not checked' 'Info' 'winget (App Installer) is not installed.' '' 'Updates' -NotMade }
            elseif(@($o.Apps).Count){ New-YumHealthItem 'Updates' ('{0} program update{1} waiting' -f @($o.Apps).Count,$(if(@($o.Apps).Count -eq 1){''}else{'s'})) $(if(@($o.Apps).Count -ge 10){'Bad'}else{'Warning'}) ((@($o.Apps) | Select-Object -First 4 | ForEach-Object Name) -join ', ') 'New versions often fix security holes. Tick them on the Updates page and press Update selected.' 'Updates' -Count @($o.Apps).Count }
            elseif(-not $full){ New-YumHealthItem 'Updates' 'Program updates not checked' 'Info' $(if($why){$why}else{'WinGet gave no answer YUMRAM could read.'}) 'Open Updates and press Check again.' 'Updates' -NotMade }   # 5.29.3 (Q-034)
            else{ New-YumHealthItem 'Updates' 'Programs are up to date' 'Good' (Get-YumUpToDateText -Skipped $skipped206) '' 'Updates' }
        }
        & $add 'Drivers and firmware' {
            $w=Get-YumWindowsUpdateOffers
            $d=@($w.Items | Where-Object { $_.Kind -in 'Driver','Firmware' })
            if(-not $w.Available){ New-YumHealthItem 'Updates' 'Driver updates not checked' 'Info' ([string]$w.Note) '' 'Updates' -NotMade }
            elseif($d.Count){ New-YumHealthItem 'Updates' ('{0} driver / firmware update{1} waiting' -f $d.Count,$(if($d.Count -eq 1){''}else{'s'})) 'Warning' (($d | Select-Object -First 2 | ForEach-Object Title) -join ', ') 'From the hardware makers, through Windows Update. Install the ones you pick on the Updates page.' 'Updates' -Count $d.Count }
            elseif($w.PSObject.Properties['Complete'] -and -not [bool]$w.Complete){ New-YumHealthItem 'Updates' 'Driver updates not checked' 'Info' ([string]$w.Note) '' 'Updates' -NotMade }
            else{ New-YumHealthItem 'Updates' 'Drivers are up to date' 'Good' 'Windows Update has no newer drivers or firmware for this PC.' '' 'Updates' }
        }
    }
    & $add 'Restart' {
        $up=$null; try{ $up=(Get-Date)-(Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).LastBootUpTime }catch{}
        Get-YumRestartHealthItem -Kind (Get-YumRestartPendingKind) -Uptime $up   # 5.29.3 (line 206)
    }
    & $add 'Drives' {
        $drives=@(Get-YumDriveHealth)
        foreach($d in $drives){ Get-YumDriveHealthItem -Drive $d }
        if(-not $drives.Count){ New-YumHealthItem 'Hardware' 'Drive health not known' 'Info' 'Windows gave no information about the drives in this PC.' 'Keep a backup of your files on another drive.' '' -NotMade }
    }
    & $add 'Battery' {
        $bh=Get-YumBatteryHealth
        if($null -ne $bh){ Get-YumBatteryHealthItem -Battery $bh -Charge (Get-YumBatteryChargeState) }
        else{ Get-YumBatteryNoReadingsItem -Charge (Get-YumBatteryChargeState) }   # 5.29.3 (line 206): a battery without readings is "not checked"
    }
    & $add 'Junk files' {
        $all=@(Measure-YumDiskJunk); if(-not $all.Count){ throw 'YUMRAM could not look at the junk folders.' }
        $j=@($all | Where-Object { $_.Advice -eq 'Clean' -and -not $_.Locked })
        $b=[long](Get-YumSum -Items $j -Property Bytes)
        $txt=Format-YumBytes $b
        if($b -ge 2GB){ New-YumHealthItem 'Disk' ('{0} of junk can be cleaned' -f $txt) 'Warning' 'Temporary files, caches and old logs of Windows and your programs.' 'Clean it on the Disk cleanup page - you see every size first.' 'DiskCleanup' }
        elseif($b -ge 300MB){ New-YumHealthItem 'Disk' ('{0} of junk can be cleaned' -f $txt) 'Info' 'Temporary files, caches and old logs of Windows and your programs.' '' 'DiskCleanup' 'Optional' }
        else{ New-YumHealthItem 'Disk' 'Little junk' 'Good' ('{0} of caches and temporary files.' -f $txt) '' 'DiskCleanup' }
    }
    & $add 'Free space' { Get-YumFreeSpaceHealth
    }
    & $add 'Startup apps' {
        $no=New-Object Collections.Generic.List[string]
        # 5.29.3 (Q-145): how many start, not which are "safe to turn off": YUMRAM can't know that.
        $s=@(Get-YumStartupApps -Unread $no -NoAdvice | Where-Object { $_.Enabled })
        if($no.Count){ New-YumHealthItem 'Startup' 'Startup apps only partly checked' 'Info' ('Not checked: {0}.' -f ((@($no) | Select-Object -Unique) -join ', ')) 'Open Startup apps and press Check again.' 'Startup' -NotMade }
        if($s.Count){ $mb=[int](($s | Measure-Object MemoryMB -Sum).Sum); New-YumHealthItem 'Startup' $(if($s.Count -eq 1){'1 app starts with Windows'}else{'{0} apps start with Windows' -f $s.Count}) 'Info' ('{0}{1}' -f (($s | Select-Object -First 4 | ForEach-Object Friendly) -join ', '),$(if($mb){'  •  using {0} MB now' -f $mb}else{''})) 'Open Startup apps to see what they do. Turn one off only if you know it and don''t need it.' 'Startup' }
        elseif(-not $no.Count){ New-YumHealthItem 'Startup' 'No startup apps are on' 'Good' 'Nothing on the Startup apps page starts with Windows.' '' 'Startup' }
    }
    & $add 'Windows bloat' {
        # 5.29.3 (Q-064): no app list from Windows is not "no apps left".
        $bl=Get-YumWindowsBloatList; $a=@($bl.Apps)   # all of them: "none left" is only true without a single one (Q-058)
        if(-not $bl.Read){ New-YumHealthItem 'Windows' 'Preinstalled apps not checked' 'Info' 'Windows gave YUMRAM no list of installed apps.' 'Open Windows bloat and press Check again.' 'WindowsBloat' -NotMade }
        $t=@(Get-YumWindowsBloatTweakRows | Where-Object { $_.Suggest -eq 'Recommended' -and [string]$_.State -ne 'Off' -and -not ($_.Scope -eq 'Machine' -and -not (Test-YumIsElevated)) })
        if($a.Count -or $t.Count){ New-YumHealthItem 'Windows' $(if($bl.Read){'{0} preinstalled app{1}, {2} ad setting{3} on' -f $a.Count,$(if($a.Count -eq 1){''}else{'s'}),$t.Count,$(if($t.Count -eq 1){''}else{'s'})}else{'{0} ad setting{1} on' -f $t.Count,$(if($t.Count -eq 1){''}else{'s'})}) 'Info' ((@($a | ForEach-Object Name)+@($t | ForEach-Object Name) | Select-Object -First 4) -join ', ') 'On the Windows bloat page, you can remove apps you don''t use and turn off ads. Settings can be undone. You can install an app again from the Microsoft Store if it still offers it, but without what was saved in it.' 'WindowsBloat' 'Optional' }
        elseif($bl.Read){ New-YumHealthItem 'Windows' 'No Windows bloat left' 'Good' 'The preinstalled apps and ad settings YUMRAM knows are gone or off.' '' 'WindowsBloat' }
    }
    # 5.24.0 (user: "not bloat but unneeded processes doing nothing"): services for hardware this PC lacks, and
    # windowless programs that sit idle while holding memory.
    & $add 'Idle services and programs' {
        $dev=Get-YumPresentDeviceClasses; $procs=@(Get-Process -ErrorAction SilentlyContinue).Count
        if($null -eq $dev -or -not $procs){ New-YumHealthItem 'Windows' 'Idle services and programs only partly checked' 'Info' ('Not checked: {0}.' -f (@($(if($null -eq $dev){'the devices of this PC'}),$(if(-not $procs){'running programs'}) | Where-Object { $_ }) -join ', ')) 'Run the check again.' -NotMade }
        $all=@(Get-YumWindowsBloatTweakRows -Tweaks @(Get-YumIdleServiceTweaks -Classes $dev))
        # 5.29.3 (Q-148, D-051): an older version set the print service so, and this Windows has no rule for starting it.
        $stuck=@($all | Where-Object { [string]$_.Suggest -eq 'Press Undo' })
        if(@($stuck | Where-Object { [string]$_.Tweak.Id -eq 'SvcSpooler' }).Count){ New-YumHealthItem 'Windows' 'Printing may not work' 'Warning' 'Print Spooler' 'YUMRAM set the print service to start only when needed, but this Windows doesn''t start it by itself. On the Windows bloat page, click "Print Spooler", press "Undo" and restart the PC.' 'WindowsBloat' }
        $sv=@($all | Where-Object { [string]$_.State -ne 'Off' -and (Test-YumServiceStartsItself -Service (([string]$_.Tweak.Id).Substring(3))) })
        $ip=@(Get-YumIdleProcesses)
        $mb=0; foreach($x in $ip){ $mb+=[int]$x.MB }   # (Measure-Object on an empty list has no Sum under strict mode)
        if($sv.Count){ New-YumHealthItem 'Windows' $(if($sv.Count -eq 1){'1 Windows service could start only when needed'}else{'{0} Windows services could start only when needed' -f $sv.Count}) 'Info' (($sv | Select-Object -First 4 | ForEach-Object Name) -join ', ') 'They start with Windows. On the Windows bloat page, you can read what each one does and set it to start only when needed. Undo puts it back.' 'WindowsBloat' 'Optional' -Count $sv.Count }
        if($ip.Count){ New-YumHealthItem 'Programs' ('{0} background program{1} idle, holding {2:N0} MB' -f $ip.Count,$(if($ip.Count -eq 1){''}else{'s'}),$mb) $(if($mb -ge 500){'Warning'}else{'Info'}) (($ip | Select-Object -First 5 | ForEach-Object { '{0} ({1} MB)' -f $_.Label,$_.MB }) -join ', ') 'No window, and almost no work since they started (under 0.1 % of the processor) - yet they keep their memory. If you do not need them always running, turn off their start with Windows on the Startup apps page, or close them from the tray.' 'Startup' -Count $ip.Count }
        if($null -ne $dev -and $procs -and -not $sv.Count -and -not $ip.Count -and -not $stuck.Count){ New-YumHealthItem 'Windows' 'No idle extras found' 'Good' 'No services for missing hardware, and no idle background programs holding memory.' }
    }
    # 5.27.0: how long after sign-in the PC is ready (YUMRAM times it every time Windows starts).
    & $add 'Start-up speed' {
        $rs=$null; try{ $rs=Get-YumReadySummary }catch{}
        if($rs -and [int]$rs.Count -gt 0){
            $sec=[int]$rs.Average
            $st=if($sec -le 45){'Good'}elseif($sec -lt 90){'Info'}else{'Warning'}
            New-YumHealthItem 'Startup' ('Ready {0} s after you sign in' -f $sec) $st ([string]$rs.Text) $(if($st -eq 'Good'){'Quick start.'}else{'Turn off apps you do not need at sign-in, or let YUMRAM start them a minute later ("Start 1 minute after sign-in" on the Startup apps page) - the desktop is usable sooner and they still open.'}) 'Startup' $(if($st -eq 'Good'){'Quick'}elseif($st -eq 'Info'){'OK'}else{'Slow start'})
        }
    }
    & $add 'YUMRAM itself' {
        # 5.29.3 (D-065): WORDS-UNTOLD-CASES-QA, part A. What to do stands in the box on the Overview.
        if(Test-YumOwnExeMissing){ New-YumHealthItem 'YUMRAM' 'YUMRAM''s own program file' 'Bad' 'YUMRAM can''t be opened from its icon after you close it.' '' '' 'Missing' }
    }
    & $add 'Installed programs' {
        $br=@(Get-YumInstalledPrograms | Where-Object { [bool]$_.Broken })
        if($br.Count){ New-YumHealthItem 'Programs' ('{0} broken uninstall entr{1}' -f $br.Count,$(if($br.Count -eq 1){'y'}else{'ies'})) 'Info' (($br | Select-Object -First 3 | ForEach-Object Name) -join ', ') 'The program is gone but its entry stayed in the list. Clean it up on the Uninstall page.' 'Uninstaller' 'Optional' }
    }
    & $add 'Network' {
        $pl=Get-YumNetworkPlace; $tun=@(Get-YumVpnTunnels)
        # 5.29.3 (D-041): on Wi-Fi, but Windows did not say which network - then "open Wi-Fi" can't be ruled out.
        $air=@(); try{ $air=@([Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() | Where-Object { $_.OperationalStatus -eq 'Up' -and $_.NetworkInterfaceType -eq 'Wireless80211' -and $_.GetIPProperties().GatewayAddresses.Count }) }catch{}
        if($air.Count -and -not $pl.Wifi){ New-YumHealthItem 'Network' 'Wi-Fi not checked' 'Info' 'Windows did not tell YUMRAM whether this Wi-Fi has a password.' 'If you joined it without a password, connect your VPN.' 'Vpn' -NotMade }
        if($pl.Open -and -not $tun.Count){ New-YumHealthItem 'Network' 'Open Wi-Fi without a VPN' 'Warning' ('"{0}" has no password.' -f $pl.Name) 'Anyone nearby can read unencrypted traffic. Connect your VPN.' 'Vpn' }
        elseif($pl.Open -and (Get-YumVpnWebReach) -in 'Part','None'){ New-YumHealthItem 'Network' 'Open Wi-Fi, and your VPN does not cover websites' 'Warning' ('"{0}" has no password.' -f $pl.Name) 'Anyone nearby can read unencrypted traffic, and the VPN that is on does not carry all of yours. Connect one that does. While YUMRAM''s VPN is on, your other VPN may not work.' 'Vpn' }   # 5.29.3 (Q-109)
    }
    if($Progress){ $Progress.Total=$checks.Count; $Progress.Done=0 }
    $items=New-Object System.Collections.Generic.List[object]
    foreach($c in $checks){
        if($Progress){ $Progress.Step=[string]$c.Step; if($Progress['Cancel']){ break } }
        try{ foreach($r in @(& $c.Do)){ if($null -ne $r){ $items.Add($r) } } }
        catch{ $items.Add((New-YumHealthItem 'YUMRAM' ('{0}: not checked' -f $c.Step) 'Info' $_.Exception.Message -NotMade)) }
        if($Progress){ $Progress.Done=[int]$Progress.Done+1 }
    }
    $arr=@(Set-YumHealthKnownStates -Items $items.ToArray())   # 5.27.0: problems you marked as known do not lower the score
    $score=Get-YumHealthScore -Items $arr
    $items=New-Object System.Collections.Generic.List[object]; foreach($x in $arr){ $items.Add($x) }
    return [pscustomobject]@{Items=$items.ToArray();Score=$score.Score;Label=$score.Label;Bad=$score.Bad;Warning=$score.Warning;Checked=(Get-Date)}
}

# 5.27.0 (user: "battery being worn is an issue I can't fix right now - an ignore button, or mark it so the user knows it
# is a problem but it should not affect PC health"; like Windows Security's Dismiss and CCleaner's Ignore): a problem you
# mark as known stays in the list, labelled "Known problem", but no longer lowers the score. One click counts it again.
# 5.28.6 (GitHub #40): "1 protection gap" and "3 protection gaps" gave different keys, so a known problem stopped being
# known when its count changed. Keys now drop plurals too ("gaps" -> "gap", "entries" -> "entry"); keys saved by older
# versions go through the same step when they are read, so they keep matching.
function ConvertTo-YumHealthKey {
    param([string]$Key)
    $k=(([string]$Key) -replace '\d[\d.,%]*','#' -replace '#(\s*#)+','#').Trim().ToLowerInvariant()
    return [regex]::Replace($k,'[a-z]+',{ param($m) $w=$m.Value; if($w.Length -ge 5 -and $w.EndsWith('ies')){ $w.Substring(0,$w.Length-3)+'y' }elseif($w.Length -ge 4 -and $w.EndsWith('s') -and -not $w.EndsWith('ss')){ $w.Substring(0,$w.Length-1) }else{ $w } })
}
function Get-YumHealthItemLegacyKey { param($Item) return ('{0}|{1}' -f [string]$Item.Area,(([string]$Item.Name) -replace '[\d.,%]+','#').Trim()).ToLowerInvariant() }
function Get-YumHealthItemKey { param($Item) return (ConvertTo-YumHealthKey (Get-YumHealthItemLegacyKey $Item)) }
function Get-YumHealthKnownPath { return (Join-Path ([string]$script:Yum.ConfigDirectory) 'health-known.json') }
function Get-YumHealthKnown { try{ $p=Get-YumHealthKnownPath; if([IO.File]::Exists($p)){ $o=Get-Content -LiteralPath $p -Raw | ConvertFrom-Json; return @(@($o) | ForEach-Object { $_ } | Where-Object { $null -ne $_ }) } }catch{}; return @() }
function Get-YumHealthPartIds { param($Item) if($null -ne $Item -and $Item.PSObject.Properties['Parts']){ foreach($p in @($Item.Parts)){ if($null -ne $p){ if($p -is [string]){ $p }else{ [string]$p.Id } } } } }
function Set-YumHealthKnown {
    param([Parameter(Mandatory=$true)]$Item,[bool]$Known=$true)
    $k=Get-YumHealthItemKey $Item
    $list=@(Get-YumHealthKnown | Where-Object { (ConvertTo-YumHealthKey ([string]$_.Key)) -ne $k })   # old and new key forms
    if($Known){ $list+=[pscustomobject]@{Key=$k;Name=[string]$Item.Name;Since=(Get-Date).ToString('o');Parts=@(Get-YumHealthPartIds $Item)} }
    [IO.File]::WriteAllText((Get-YumHealthKnownPath),(ConvertTo-Json -InputObject @($list) -Depth 3),(New-Object Text.UTF8Encoding $false))
}
function Set-YumHealthKnownStates {
    # Marks matching problems as known (State Info, "Known problem") and un-marks the rest; returns the items.
    param([object[]]$Items)
    $known=@{}; foreach($x in @(Get-YumHealthKnown)){ $known[(ConvertTo-YumHealthKey ([string]$x.Key))]=$x }   # 5.28.6: old saved keys match too
    foreach($i in @($Items)){
        if($null -eq $i){ continue }
        foreach($n in 'Known','OriginalState','OriginalStateText','OriginalAdvice'){ if($null -eq $i.PSObject.Properties[$n]){ $i | Add-Member -NotePropertyName $n -NotePropertyValue $(if($n -eq 'Known'){$false}elseif($n -eq 'OriginalState'){[string]$i.State}elseif($n -eq 'OriginalAdvice'){[string]$i.Advice}else{[string]$i.StateText}) -Force } }
        $k=Get-YumHealthItemKey $i
        $isProblem=([string]$i.OriginalState -in 'Bad','Warning')
        # 5.29.3 (line 204): a gap, startup item or find that wasn't there when the line was marked makes it count again. A mark
        # from an older version doesn't say which ones it was about: the ones there now are taken as marked.
        $new=@()
        if($isProblem -and $known.ContainsKey($k)){
            $ids=@(Get-YumHealthPartIds $i)
            if($ids.Count){
                if($known[$k].PSObject.Properties['Parts'] -and @($known[$k].Parts).Count){ $had=@(Get-YumHealthPartIds $known[$k]); $new=@($i.Parts | Where-Object { $had -notcontains [string]$_.Id }) }
                else{
                    $known[$k] | Add-Member -NotePropertyName Parts -NotePropertyValue $ids -Force
                    if(-not (Get-Variable YumConfigNotSaved -Scope Script -ValueOnly -ErrorAction SilentlyContinue)){ try{ [IO.File]::WriteAllText((Get-YumHealthKnownPath),(ConvertTo-Json -InputObject @($known.Values) -Depth 3),(New-Object Text.UTF8Encoding $false)) }catch{} }   # the command line saves nothing
                }
            }
        }
        if($new.Count){
            $i.Known=$false; $i.State=[string]$i.OriginalState; $i.StateText=[string]$i.OriginalStateText
            $i.Advice=('{0} You marked an earlier problem of this kind as known. This one is new: {1}.' -f [string]$i.OriginalAdvice,((@($new | ForEach-Object { [string]$_.Name } | Select-Object -Unique)) -join ', ')).Trim()
        } elseif($isProblem -and $known.ContainsKey($k)){
            if(-not [bool]$i.Known){
                $since=''; try{ $since=' on {0}' -f ([datetime]$known[$k].Since).ToString('d MMM yyyy',[Globalization.CultureInfo]::InvariantCulture) }catch{}
                $i.Known=$true; $i.State='Info'; $i.StateText='Known problem'
                $i.Advice=('You marked this as a known problem{0}, so it no longer lowers the health score. It is still a real problem - fix it when you can. ' -f $since)+[string]$i.OriginalAdvice
            }
        } elseif([bool]$i.Known){
            $i.Known=$false; $i.State=[string]$i.OriginalState; $i.StateText=[string]$i.OriginalStateText
            $i.Advice=[string]$i.OriginalAdvice
        }
    }
    return @($Items)
}