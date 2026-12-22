#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.13: "Report a problem" (About page and tray menu).
# Opens GitHub's bug-report form in the browser with the details filled in: YUMRAM version, administrator
# mode, Windows version, CPU, RAM and the last lines of YUMRAM.log. The details are part of the address that is opened,
# so GitHub receives them when its page opens. 5.29.3 (Q-100): that is why YUMRAM shows them first, and opens the page
# only when the person says so, with the text as they left it. Only their own "Create" click makes it public
# (a GitHub account is needed). Your user name, PC name and user-folder path are replaced in the log.
# Issues opened this way start with "[From app]" so they are easy to find and triage.

function Protect-YumReportText {
    # 5.28.9 (QA on the owner's real log, CEO MUST): the copied report keeps no account ID, no other person's folder
    # name, no folder or file name outside Windows / Program Files / ProgramData, no network server or share, no
    # OneDrive organisation and no user name - not even inside a longer word. When in doubt the whole path goes
    # ("<path>"). What stays: Windows' and programs' own folders, YUMRAM's folders (as %LOCALAPPDATA% etc.), the drive
    # letter and the file type (D:\…\*.pdf), so a report still says where a problem was. Pure text (tests use it).
    param([string]$Text)
    if([string]::IsNullOrEmpty($Text)){return ''}
    $t=$Text
    foreach($pair in @(@($env:USERPROFILE,'%USERPROFILE%'),@($env:LOCALAPPDATA,'%LOCALAPPDATA%'),@($env:APPDATA,'%APPDATA%'))){
        if(-not [string]::IsNullOrWhiteSpace($pair[0])){ $t=[regex]::Replace($t,[regex]::Escape([string]$pair[0]),[string]$pair[1].Replace('$','$$'),'IgnoreCase') }
    }
    # 5.28.9 (QA/CEO, MUST): Wi-Fi names that YUMRAM 5.28.8 and older wrote to the log: everything after
    # "Open Wi-Fi warning: " to the end of the line; a quoted name anchored on the words YUMRAM wrote after it
    # (" - YUMRAM...", ": your VPN...", " is an open Wi-Fi"), so a name with quotes inside is removed whole; then any
    # other quoted name after "Wi-Fi" or before "is an open Wi-Fi". Straight and curly quotes (\u201C \u201D) alike.
    $t=[regex]::Replace($t,'(?i)(Open Wi-?Fi warning: )[^\r\n]*','$1<network>')
    $t=[regex]::Replace($t,'(?i)(Open Wi-?Fi )["\u201C\u201D][^\r\n]*["\u201C\u201D](?=( - YUMRAM|: your VPN))','$1<network>')
    $t=[regex]::Replace($t,'(?i)(: )["\u201C\u201D][^\r\n]*["\u201C\u201D](?= is an open Wi-?Fi)','$1<network>')
    $t=[regex]::Replace($t,'(?i)(Wi-?Fi\s*)["\u201C\u201D][^"\u201C\u201D\r\n]*["\u201C\u201D]','$1<network>')
    $t=[regex]::Replace($t,'(?i)["\u201C\u201D][^"\u201C\u201D\r\n]*["\u201C\u201D](?=\s+is an open Wi-?Fi)','<network>')
    # E-mail addresses that a program name or path might contain.
    $t=[regex]::Replace($t,'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}','<email>')
    # Account IDs (a local or Microsoft account, and a work or school account) - e.g. inside YUMRAM NoPrompt's folder.
    $t=[regex]::Replace($t,'(?i)\bS-1-(?:5-21|12-1)(?:-\d+)+','<account>')
    # User, PC and domain names: from 4 letters on also inside a longer word ("<name>s-laptop"); shorter ones only alone.
    foreach($pair in @(@($env:USERNAME,'<user>'),@($env:COMPUTERNAME,'<pc>'),@($env:USERDOMAIN,'<domain>'))){
        $n=[string]$pair[0]; if([string]::IsNullOrWhiteSpace($n) -or $n.Length -lt 3){ continue }
        $rx=$(if($n.Length -ge 4){[regex]::Escape($n)}else{'\b'+[regex]::Escape($n)+'\b'})
        $t=[regex]::Replace($t,$rx,[string]$pair[1],'IgnoreCase')
    }
    $t=[regex]::Replace($t,'(?i)OneDrive - [^\\/\r\n"<>|:*?]+','OneDrive - <org>')
    # The end of a name in running text is not known (names have spaces), so the last part stops at " - ", " (", ": ",
    # ", " or a double space; with no file type the whole rest of the name goes.
    $tail={ param([string]$Last)
        $m=[regex]::Match($Last,'^(?<name>.*?\.(?<ext>[A-Za-z0-9]{1,8}))(?=$|[\s,;)\]''"]|\.(?:\s|$))')
        if($m.Success){ return @{Ext=$m.Groups['ext'].Value;Rest=$Last.Substring($m.Length)} }
        $c=[regex]::Match($Last,'\s[-(:\u2013]|\s{2}|[,;)\]]')
        return @{Ext='';Rest=$(if($c.Success){$Last.Substring($c.Index)}else{''})}
    }
    $generic={ param([string]$Head,[string]$Folders,[string]$Last,[string]$Sep)
        $r=& $tail $Last
        if($r.Ext){ return ('{0}{1}*.{2}{3}' -f $Head,$(if($Folders){'…'+$Sep}else{''}),$r.Ext,$r.Rest) }
        if(-not $Folders -and -not $Last){ return $Head }
        return ('{0}<path>{1}' -f $Head,$r.Rest)
    }
    $seg='[^\\/\r\n"|:*?]'
    $t=[regex]::Replace($t,('(?i)\b(?<d>[A-Z]):(?<s>[\\/])(?<f>(?:{0}+[\\/])*)(?<l>{0}*)' -f $seg),{ param($m)
        $d=$m.Groups['d'].Value+':'; $sep=$m.Groups['s'].Value; $f=$m.Groups['f'].Value; $l=$m.Groups['l'].Value
        if($f -match '^(?i)(Windows|Program Files|Program Files \(x86\)|ProgramData)[\\/]'){ return $m.Value }
        $u=[regex]::Match($f,'^(?i)Users[\\/][^\\/]+[\\/](?<rest>.*)$')
        if($u.Success){
            $head=$d+$sep+'Users'+$sep+'<user>'+$sep; $rest=$u.Groups['rest'].Value
            $k=[regex]::Match($rest,'^(?i)(Desktop|Documents|Downloads|Pictures|Videos|Music|AppData|OneDrive(?: - <org>)?|Saved Games)[\\/]')
            if($k.Success){ $head+=$k.Value; $rest=$rest.Substring($k.Length) }
            return (& $generic $head $rest $l $sep)
        }
        if($f -match '^(?i)Users[\\/]$'){ return (& $generic ($d+$sep+'Users'+$sep) '' ('<user>'+(& $tail $l).Rest) $sep) -replace '<path>','<user>' }
        return (& $generic ($d+$sep) $f $l $sep)
    })
    # The user's own folder: AppData (programs' own files, YUMRAM's too) stays; anywhere else only the known folder.
    $t=[regex]::Replace($t,('(?i)%USERPROFILE%(?<s>[\\/])(?<f>(?:{0}+[\\/])*)(?<l>{0}*)' -f $seg),{ param($m)
        $sep=$m.Groups['s'].Value; $f=$m.Groups['f'].Value; $l=$m.Groups['l'].Value
        if($f -match '^(?i)AppData[\\/]'){ return $m.Value }
        $head='%USERPROFILE%'+$sep
        $k=[regex]::Match($f,'^(?i)(Desktop|Documents|Downloads|Pictures|Videos|Music|OneDrive(?: - <org>)?|Saved Games)[\\/]')
        if($k.Success){ $head+=$k.Value; $f=$f.Substring($k.Length) }
        elseif(-not $f -and $l -match '^(?i)(Desktop|Documents|Downloads|Pictures|Videos|Music|AppData|OneDrive(?: - <org>)?|Saved Games)\b'){ return $m.Value }
        return (& $generic $head $f $l $sep)
    })    # Network places: \\server\share\… (not \\?\ or \\.\ device paths).
    $t=[regex]::Replace($t,('\\\\(?![?.]\\)[^\\/\s"<>|]+\\(?<f>(?:{0}+\\)*)(?<l>{0}*)' -f $seg),{ param($m) & $generic '\\<server>\' $m.Groups['f'].Value $m.Groups['l'].Value '\' })
    return $t
}
function Get-YumReportDetails {
    param([int]$LogLines=30)
    $version='';try{$version=[string]$script:Yum.Config.Version}catch{}
    $mode='Not sure'
    try{ switch(Get-YumElevationMode){ 'Ask'{$mode='Ask each time'} 'NoPrompt'{$mode='Start without asking'} 'Never'{$mode='Never'} } }catch{}
    $os='Windows';$cpu='';$ram=''
    try{ $o=Get-CimInstance Win32_OperatingSystem -ErrorAction Stop; $os=('{0} {1} (build {2})' -f $o.Caption,$o.OSArchitecture,$o.BuildNumber).Trim(); $ram=('{0:N1} GB RAM' -f ([double]$o.TotalVisibleMemorySize/1MB)) }catch{}
    try{ $c=@(Get-CimInstance Win32_Processor -ErrorAction Stop)[0]; $cpu=('{0} ({1} cores / {2} threads)' -f ([string]$c.Name).Trim(),$c.NumberOfCores,$c.NumberOfLogicalProcessors) }catch{}
    $admin='';try{$admin=$(if(Test-YumIsElevated){'running as administrator'}else{'running without administrator'})}catch{}
    $battery='';try{ if(@(Get-CimInstance Win32_Battery -ErrorAction Stop).Count){$battery='laptop (has a battery)'}else{$battery='desktop (no battery)'} }catch{}
    # GitHub does not pre-fill dropdowns from the link, so the administrator setting is in this text too.
    $pc=(@($os,$cpu,$ram,$battery,$admin,('YUMRAM administrator setting: '+$mode)) | Where-Object {$_}) -join "`n"
    $log=''
    try{ $p=[string](Get-YumLogPath); if(Test-Path -LiteralPath $p){ $log=(@(Get-Content -LiteralPath $p -Tail $LogLines -ErrorAction Stop) -join "`n") } }catch{}
    return [pscustomobject]@{Version=$version;Admin=$mode;Pc=(Protect-YumReportText $pc);Log=(Protect-YumReportText $log)}
}

function Get-YumReportUrl {
    # Builds the pre-filled issue URL. GitHub accepts about 8 KB of URL, so the log is shortened from the top.
    param([string]$What='',[switch]$NoLog,$Details)
    if($null -eq $Details){$Details=Get-YumReportDetails}
    $repo='bmjsoftware/YumRam';try{if($script:Yum.Config['UpdateRepository']){$repo=[string]$script:Yum.Config['UpdateRepository']}}catch{}
    $title='[From app] '
    $build={ param([string]$LogText)
        $q=[ordered]@{template='bug_report.yml';title=$title;version=[string]$Details.Version;admin=[string]$Details.Admin;pc=[string]$Details.Pc}
        if($What){$q.what=$What}
        if($LogText){$q.log=$LogText}
        $pairs=foreach($k in $q.Keys){ '{0}={1}' -f $k,[uri]::EscapeDataString([string]$q[$k]) }
        'https://github.com/{0}/issues/new?{1}' -f $repo,($pairs -join '&')
    }
    $log=$(if($NoLog){''}else{[string]$Details.Log})
    if($log.Length -gt 5000){$log=$log.Substring($log.Length-5000);$nl=$log.IndexOf("`n");if($nl -ge 0){$log=$log.Substring($nl+1)}}   # keep the newest lines
    $url=& $build $log
    while($url.Length -gt 7500 -and $log.Length -gt 0){
        $lines=@($log -split "`n"); if($lines.Count -le 1){$log='';}else{$log=($lines[[int][math]::Ceiling($lines.Count/4)..($lines.Count-1)] -join "`n")}
        $url=& $build $log
    }
    return $url
}

function Get-YumReportText {
    # 5.28.9 (TODO 185): the same report as plain text, put on the clipboard, so it can be sent without a GitHub account.
    param($Details)
    if($null -eq $Details){$Details=Get-YumReportDetails}
    $log=[string]$Details.Log; if($log.Length -gt 5000){$log=$log.Substring($log.Length-5000)}
    return ("YUMRAM problem report`r`nYUMRAM version: {0}`r`nAdministrator setting: {1}`r`n{2}`r`n`r`nWhat happened:`r`n`r`n`r`nLast lines of the YUMRAM log:`r`n{3}" -f [string]$Details.Version,[string]$Details.Admin,([string]$Details.Pc -replace "`r?`n","`r`n"),($log -replace "`r?`n","`r`n"))
}

function Open-YumReportProblem {
    try{
        # Shown first (UI\Dialogs.ps1). No window, no details: then the empty form opens.
        $d=Show-YumReportCheck -Details (Get-YumReportDetails)
        if($null -eq $d){ try{Write-YumLog 'Report a problem: closed without opening GitHub. Nothing left this PC.'}catch{}; return $false }
        $url=Get-YumReportUrl -Details $d        # 5.28.9 (TODO 185): sending on GitHub needs a free GitHub account - said plainly, and the report is copied too.
        $copied=$false; try{ Set-Clipboard -Value (Get-YumReportText -Details $d); $copied=$true }catch{}
        Start-Process $url
        try{ if(Get-Command Show-YumToast -ErrorAction SilentlyContinue){ Show-YumToast -Seconds 10 -Text $(if($copied){'The report form is open in your browser. Sending it there needs a free GitHub account - the report is also copied, so you can paste it into an e-mail to bmjsoftware@gmail.com instead (E-mail a problem).'}else{'The report form is open in your browser. Sending it there needs a free GitHub account.'}) } }catch{}
        try{Write-YumLog 'Report a problem: opened GitHub''s bug-report form in the browser with the report you checked (it is public only after you press Create).'}catch{}
        return $true
    }catch{
        try{Write-YumLogException -Context 'Report a problem failed' -Exception $_.Exception}catch{}
        try{Start-Process 'https://github.com/bmjsoftware/YumRam/issues/new/choose'}catch{}
        return $false
    }
}

function Get-YumReportMailUrl {
    # 5.28.9 (CEO): the e-mail route needs no account. Subject only - the report itself is on the clipboard, so the
    # person sees and pastes it (a mailto body would go out unseen and is size-limited in many mail programs).
    return 'mailto:bmjsoftware@gmail.com?subject=' + [uri]::EscapeDataString('YUMRAM problem report')
}

function Open-YumReportEmail {
    # Copies the cleaned report and opens the person's mail program with the address and subject filled in.
    try{
        $copied=$false; try{ Set-Clipboard -Value (Get-YumReportText); $copied=$true }catch{}
        Start-Process (Get-YumReportMailUrl)
        try{ if(Get-Command Show-YumToast -ErrorAction SilentlyContinue){ Show-YumToast -Seconds 10 -Text $(if($copied){'Your mail program is open, addressed to bmjsoftware@gmail.com. The report is copied: paste it into the e-mail (Ctrl+V), read it, then send.'}else{'Your mail program is open, addressed to bmjsoftware@gmail.com. Say what happened and send.'}) } }catch{}
        try{Write-YumLog 'Report a problem: opened an e-mail to bmjsoftware@gmail.com (nothing is sent until you press Send).'}catch{}
        return $true
    }catch{
        try{Write-YumLogException -Context 'E-mail a problem failed' -Exception $_.Exception}catch{}
        try{ if(Get-Command Show-YumToast -ErrorAction SilentlyContinue){ Show-YumToast -Seconds 10 -Kind 'Warn' -Text 'No mail program opened. Write to bmjsoftware@gmail.com from your e-mail - the report is copied, paste it in.' } }catch{}
        return $false
    }
}