#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.17.0 (user: "consider an ability like IObit Uninstaller - I'd uninstall that program if YUMRAM did that").
# Uninstall programs the safe way, then clean what they leave behind:
#  - The list is Windows' own (the Uninstall registry keys: all users 64/32-bit + this account) plus Store apps.
#  - Uninstalling runs the program's OWN uninstaller (what Settings > Apps runs); Store apps are removed the way
#    Windows removes them. YUMRAM never deletes a program's files itself.
#  - Only after Windows confirms the program is gone, leftovers are searched: folders and registry keys named
#    exactly after the program (or publisher\program), never shared folders, never anything another installed
#    program or a running process uses.
#  - Removing leftovers is undoable: folders and shortcuts go to the Recycle Bin, registry keys are exported to a .reg
#    backup first (double-click it to restore). Every removal is listed.

$script:YumMsiInstaller=$null   # Windows Installer COM object, created on first use (strict mode: must exist)
$script:YumUninstallRoots=@(
    @{Hive='HKLM';View='Registry64';Path='SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall';Scope='All users'},
    @{Hive='HKLM';View='Registry32';Path='SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall';Scope='All users'},
    @{Hive='HKCU';View='Default';Path='SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall';Scope='This account'}
)
# Folder / key names that are shared by many programs or by Windows: never offered as a leftover.
$script:YumUninstallNeverNames=@('microsoft','windows','common files','windowsapps','intel','google','nvidia','nvidia corporation','amd','advanced micro devices','realtek','programs','packages','temp','tmp','cache','classes','policies','wow6432node','clients','registeredapplications','software','system','system32','syswow64','users','public','default','appdata','local','roaming','locallow','programdata','program files','program files (x86)','start menu','startup','desktop','documents','downloads','microsoft corporation','apple','apple inc.','mozilla','oracle','java','python','steam','valve','epic games','riot games','asus','asustek','logitech','dell','hp','lenovo','acer','msi','corsair','razer','adobe','autodesk','unity','node','nodejs','git','npm','nuget','dotnet','.net','updates','update','installer','setup','uninstall','data','config','settings','logs','tools','apps','games','driver','drivers','shared','support')

function ConvertTo-YumCleanProgramName {
    # "Mozilla Firefox (x64 en-US)" -> "Mozilla Firefox"; "7-Zip 24.08 (x64)" -> "7-Zip"; "Discord" -> "Discord".
    param([string]$Name)
    $n=[string]$Name
    $n=$n -replace '\s*\((x64|x86|64-bit|32-bit|amd64|arm64)[^)]*\)',''
    $n=$n -replace '\s+v?\d+(\.\d+){1,3}[a-z]?(\s.*)?$',''
    $n=$n -replace '\s+(x64|x86|64-bit|32-bit)$',''
    return $n.Trim(' ','-','_','.')
}
function ConvertTo-YumCleanPublisher {
    param([string]$Publisher)
    return (([string]$Publisher) -replace '[,]?\s+(Inc\.?|LLC|Ltd\.?|Limited|Corporation|Corp\.?|GmbH|Co\.?|S\.A\.|B\.V\.|AG|Pty)$','' -replace '[,]?\s+(Inc\.?|LLC|Ltd\.?)$','').Trim(' ',',','.')
}

function Get-YumProgramAdvice {
    # Plain advice per program: Careful (other programs or your devices may need it) / Your call.
    param([string]$Name,[string]$Publisher)
    $n=[string]$Name; $p=[string]$Publisher
    if($n -match '(?i)Visual C\+\+|\.NET( |$)|Windows Desktop Runtime|ASP\.NET|DirectX|WebView2|Java\(TM\)|^Java \d|Redistributable|Runtime(\s|$)|Python Launcher|Windows SDK|Windows Software Development Kit|Windows Package Manager|App Installer'){ return @{Advice='Careful';Why='Other programs and games use this. Removing it can stop them from starting - keep it unless you know nothing needs it.'} }
    if($p -match '(?i)NVIDIA|Advanced Micro Devices|^AMD|Intel|Realtek|ASUS|ASUSTeK|Logitech|Synaptics|ELAN|Dolby|Waves|Qualcomm|MediaTek|Broadcom|Killer|Razer|Corsair|SteelSeries|HP Inc|Hewlett|Dell|Lenovo|Acer|MSI|Micro-Star|Microsoft Corporation' -and $n -match '(?i)driver|graphics|audio|chipset|PhysX|HD Audio|Bluetooth|Wireless|Wi-?Fi|LAN|Ethernet|touchpad|armoury|framework|control center|software|G HUB|iCUE|Synapse|firmware|update|management engine|serial io|rapid storage|optimizer|service|MyASUS|Audio Control|Radeon'){ return @{Advice='Careful';Why='Software for your hardware (graphics, sound, keyboard, mouse, Wi-Fi or the laptop itself). Removing it can switch off features or the device - keep it unless you replaced the device.'} }
    if($n -match '(?i)Video Extension|Image Extension|Media Extension|HEIF|HEVC|AV1|Codec|Web Media'){ return @{Advice='Careful';Why='A video or picture format Windows uses to play some videos and open some pictures. Removing it can stop those from playing.'} }
    if($n -match '(?i)Vanguard|Easy Anti-?Cheat|BattlEye|FACEIT|anti-?cheat'){ return @{Advice='Your call';Why='Anti-cheat software: games that need it will not start without it (they usually reinstall it).'} }
    if($n -match '(?i)antivirus|anti-virus|Defender|Kaspersky|Norton|McAfee|Avast|AVG|Bitdefender|ESET|Malwarebytes|Sophos|Trend Micro|Webroot'){ return @{Advice='Your call';Why='Security software. Make sure Windows Defender or another antivirus protects you after removing it.'} }
    return @{Advice='Your call';Why='Remove it if you no longer use it. Its own uninstaller runs, and YUMRAM then looks for what it left behind.'}
}

#------------------------------------------------------------------ 5.18.1: what is this program?
# User: "explain each item, or a quick Google search, so the user can read what the program is and decide without
# researching themselves". Offline first (the program's own file description + a plain category), and on request a
# short Wikipedia summary (only the program's name is sent) or a web search in the browser.
$script:YumProgramKinds=@(
    @{M='(?i)visual c\+\+|redistributable|\.net (runtime|desktop runtime|framework)|microsoft \.net|directx|java\(tm\)|\bjava\b.*(update|runtime)|webview2|windows app sdk|vc_?redist|runtime';K='Runtime';T='A building block other programs need to run (a "runtime"). You never open it yourself - removing it can stop games or apps from starting.'}
    @{M='(?i)\b(sdk|development kit|git\b|github desktop|visual studio|vs ?code|python \d|node\.js|nodejs|jdk|android studio|docker|wsl|cmake|msys|mingw|powershell \d)';K='Developer tool';T='A tool for writing or building software. If you do not program, you probably do not need it.'}
    @{M='(?i)driver|chipset|realtek|nvidia|amd software|radeon|intel\(r\)|intel .*(management|graphics|serial|rapid)|synaptics|elan|dolby|waves|bluetooth|wi-?fi|ethernet|touchpad|firmware|armoury|myasus|asus|lenovo vantage|hp (support|smart)|dell (update|supportassist)|logitech|g hub|razer|corsair|icue|steelseries';K='Hardware';T='Software for a part of your PC (graphics, sound, network, keyboard, mouse, laptop controls). Removing it can switch features off.'}
    @{M='(?i)^steam\b|epic games launcher|battle\.net|ea app|origin|ubisoft connect|uplay|gog galaxy|riot client|rockstar games launcher|xbox app|overwolf|curseforge|itch|playnite|amazon games';K='Game launcher';T='A game store / launcher: it installs, updates and starts games. Removing it can also remove or break the games it manages.'}
    @{M='(?i)riot games|valve|epic games|ubisoft|electronic arts|blizzard|activision|rockstar|bethesda|cd projekt|mojang|roblox|bandai|capcom|square enix|sega|2k|bungie|respawn|ea sports|\bgame\b|league of legends|valorant|fortnite|minecraft|teamfight|counter-strike|genshin|overwatch';K='Game';T='A game.'}
    @{M='(?i)google chrome|mozilla firefox|microsoft edge|brave|opera( gx)?|vivaldi|waterfox|librewolf|tor browser|chromium';K='Web browser';T='A web browser.'}
    @{M='(?i)discord|teams|zoom|skype|slack|whatsapp|telegram|signal|messenger|teamspeak|mumble|element';K='Chat / calls';T='A chat, voice or video-call app.'}
    @{M='(?i)\bvlc\b|spotify|itunes|obs studio|audacity|k-lite|ffmpeg|handbrake|media player|potplayer|mpc-hc|winamp|foobar|plex|kodi|davinci|premiere|after effects|photoshop|lightroom|gimp|krita|paint\.net|blender|clipchamp|capcut';K='Media / creative';T='An app for music, video, photos or recording.'}
    @{M='(?i)microsoft (office|365)|word|excel|powerpoint|outlook|onenote|libreoffice|openoffice|wps office|adobe acrobat|acrobat reader|foxit|notepad\+\+|sumatra|thunderbird';K='Office / documents';T='An app for documents, PDFs or e-mail.'}
    @{M='(?i)onedrive|dropbox|google drive|icloud|mega(sync)?|box drive|pcloud|nextcloud|syncthing|backblaze|macrium|acronis|veeam';K='Cloud / backup';T='Syncs or backs up your files. Make sure your files are safe elsewhere before removing it.'}
    @{M='(?i)vpn|wireguard|openvpn|tailscale|zerotier|antivirus|anti-virus|malwarebytes|bitdefender|norton|mcafee|kaspersky|eset|avast|avg|sophos|webroot|hitmanpro|emsisoft';K='Security / VPN';T='Security software or a VPN. If it is your antivirus, make sure another one protects you after removing it.'}
    @{M='(?i)iobit|advanced systemcare|driver booster|smart defrag|ccleaner|wise (care|disk|registry)|glary|auslogics|ashampoo winoptimizer|avast cleanup|razer cortex|pc manager|reimage|restoro|outbyte|driver easy|drivermax|slimware';K='PC cleaner / optimizer';T='A PC cleaner or optimizer. YUMRAM already does these jobs; several of these tools bundle extra software or push paid upgrades.'}
    @{M='(?i)7-zip|winrar|peazip|bandizip|cpu-z|gpu-z|hwinfo|hwmonitor|afterburner|rivatuner|crystaldisk|throttlestop|winDirStat|wiztree|treesize|everything|powertoys|autohotkey|sharex|greenshot|lightshot|teamviewer|anydesk|rustdesk|putty|winscp|filezilla|qbittorrent|utorrent|idm|internet download manager|revo|geek uninstaller|bulk crap';K='Utility';T='A small tool (zip files, system info, screenshots, remote access, downloads...).'}
)

function Get-YumProgramKind {
    param([string]$Name,[string]$Publisher)
    $t=('{0} {1}' -f $Name,$Publisher)
    foreach($k in $script:YumProgramKinds){ if($t -match $k.M){ return [pscustomobject]@{Kind=$k.K;Text=$k.T} } }
    return $null
}

function Get-YumProgramMainExe {
    # The program's own .exe: its icon file if that is an .exe, else an .exe in its folder named like the program.
    param($Program)
    $icon=[Environment]::ExpandEnvironmentVariables([string]$Program.DisplayIcon).Trim('"')
    if($icon -match '\.exe$' -and [IO.File]::Exists($icon) -and $icon -notmatch '(?i)\\(unins\w*|uninstall\w*|setup|installer)\.exe$'){ return $icon }
    $loc=[string]$Program.InstallLocation
    if($loc -and [IO.Directory]::Exists($loc)){
        try{
            $exes=@([IO.Directory]::GetFiles($loc,'*.exe') | Where-Object { [IO.Path]::GetFileName($_) -notmatch '(?i)^(unins|uninstall|setup|update|updater|crash|helper)' })
            $clean=(ConvertTo-YumCleanProgramName ([string]$Program.Name)) -replace '\s',''
            $best=$exes | Where-Object { ([IO.Path]::GetFileNameWithoutExtension($_)) -like ('*{0}*' -f $clean.Substring(0,[Math]::Min(6,$clean.Length))) } | Select-Object -First 1
            if($best){ return $best }; if($exes.Count -eq 1){ return $exes[0] }
        }catch{}
    }
    return ''
}

function Test-YumUsefulFileDescription {
    # 5.19.2: a program file's own description is shown only when it says something new. Many apps are built on a
    # framework that names the file after itself (GitHub Desktop said "Electron"), or just repeat the program name.
    param([string]$Description,[string]$Name)
    $d=([string]$Description).Trim(); if($d.Length -le 3){ return $false }
    $generic='^(?i)(electron|squirrel|nw\.?js|node(\.js)?|chromium|cef(sharp)?|java\(tm\) platform se binary|openjdk platform binary|microsoft \.net host|\.net host|python|pythonw|qt\d*|unity|unreal engine|wrapper|bootstrapper|stub|launcher|setup|installer|uninstall(er)?|update(r)?|application|app|main|program)(\s+(app|application|binary|host|helper))?$'
    if($d -match $generic){ return $false }
    # One short code word ("LGHUB") says less than the program's name.
    if($d -notmatch '\s' -and $d.Length -lt ([string]$Name).Length){ return $false }
    $norm={ param($s) (([string]$s).ToLowerInvariant() -replace '\s+v?\d[\w\.\-]*$','' -replace '\b(application|app|utility|program|software|client|tool)\b','' -replace '[^a-z0-9]','') }
    $dn=& $norm $d; $nn=& $norm $Name
    if(-not $dn -or $dn -eq $nn -or ($nn -and ($nn.Contains($dn) -or $dn.Contains($nn)))){ return $false }
    return $true
}

function Get-YumProgramDescription {
    # Offline, instant: what the program is, in plain words.
    param($Program)
    $name=[string]$Program.Name; $pub=[string]$Program.Publisher
    if([string]$Program.Kind -eq 'Store'){ $kind=Get-YumProgramKind -Name $name -Publisher $pub; return ('A Microsoft Store app{0}.{1}' -f $(if($pub){' from '+$pub}else{''}),$(if($kind){' '+$kind.Text}else{''})) }   # 5.29.3 (line 187): no promise that the app can be got back
    $parts=@()
    $exe=Get-YumProgramMainExe -Program $Program
    $fileDesc=''
    if($exe){ try{ $vi=[Diagnostics.FileVersionInfo]::GetVersionInfo($exe); $fileDesc=([string]$vi.FileDescription).Trim() }catch{} }
    $known=$null; try{ if(Get-Command Get-YumKnownApp -ErrorAction SilentlyContinue){ $known=Get-YumKnownApp -Name $(if($exe){[IO.Path]::GetFileNameWithoutExtension($exe)}else{$name}) -Path $exe -Publisher $pub -DisplayName $name } }catch{}
    if($null -ne $known -and [string]$known.What){ $parts+=('{0}: {1}' -f $known.Label,$known.What) }
    elseif(Test-YumUsefulFileDescription -Description $fileDesc -Name $name){ $parts+=('Its program file calls itself "{0}".' -f $fileDesc) }
    $kind=Get-YumProgramKind -Name $name -Publisher $pub
    if($kind){ $parts+=$kind.Text }
    if($pub){ $parts+=('Made by {0}.' -f $pub.Trim().TrimEnd('.')) }
    if(-not $parts.Count){ $parts+='YUMRAM has no description for this one - use "Look it up".' }
    return ($parts -join ' ')
}

function Get-YumProgramInfoCachePath { return (Join-Path ([string]$script:Yum.ConfigDirectory) 'program-info-cache.json') }

function Get-YumProgramAiSummary {
    # 5.27.4 (user: "use an AI instead of Wikipedia ... needs to be free"): a short plain answer from Pollinations'
    # free, keyless text service (OpenAI-compatible, anonymous tier, best effort). Only the program's name and
    # publisher are sent, only when you press "Look it up" with online lookups on. Returns @{Ok; Text} or Ok=$false.
    param([string]$Name,[string]$Publisher='',[int]$TimeoutSec=25)
    $fail=[pscustomobject]@{Ok=$false;Text='';RetryAfter=0}
    if(-not $Name){ return $fail }
    $who=if($Publisher){ ' (publisher: {0})' -f $Publisher }else{ '' }
    $body=@{model='openai';private=$true;messages=@(
        @{role='system';content='You help ordinary Windows users decide whether to keep or uninstall programs. Answer in plain English, at most 3 short sentences, no lists, no markdown: what the program is and who makes it, what it is used for, and what stops working when it is removed. If you do not recognise the program, reply exactly: UNKNOWN'},
        @{role='user';content=('Windows program: "{0}"{1}' -f $Name,$who)})} | ConvertTo-Json -Depth 5 -Compress
    try{
        [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
        $r=Invoke-RestMethod -Uri 'https://text.pollinations.ai/openai' -Method Post -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body)) -Headers @{'User-Agent'='YUMRAM-PC-care'} -TimeoutSec $TimeoutSec -UseBasicParsing
        $txt=[string]@($r.choices)[0].message.content
        $txt=($txt -replace '[\*#`_]+','' -replace '\s+',' ').Trim()
        if(-not $txt -or $txt -match '^\W*UNKNOWN\W*$' -or $txt.Length -lt 25){ return $fail }
        if($txt.Length -gt 600){ $txt=$txt.Substring(0,597).TrimEnd()+'...' }
        return [pscustomobject]@{Ok=$true;Text=$txt;RetryAfter=0}
    }catch{
        # The free tier answers one question every 45 seconds per internet connection (HTTP 402 FREE_LIMIT).
        $msg=$_.Exception.Message; try{ if($_.ErrorDetails -and [string]$_.ErrorDetails.Message){ $msg=[string]$_.ErrorDetails.Message } }catch{}; if($msg -notmatch 'FREE_LIMIT') { try{ $resp=$_.Exception.Response; if($null -ne $resp){ $sr=New-Object IO.StreamReader($resp.GetResponseStream()); $msg=$sr.ReadToEnd(); $sr.Dispose() } }catch{} }
        if($msg -match 'FREE_LIMIT'){ $fail.RetryAfter=$(if($msg -match '(?i)retry after (\d+)\s*s'){[int]$Matches[1]}else{45}) }
        try{ Write-YumLog ('Pollinations lookup unavailable: {0}' -f ($msg -replace '\s+',' ').Substring(0,[Math]::Min(200,($msg -replace '\s+',' ').Length))) }catch{}
        return $fail
    }
}

function Get-YumProgramOnlineSummary {
    # A short Wikipedia summary - only the program's name goes out, only when you ask. The article must really be
    # about this program (its name's words in the title), otherwise nothing is shown. Cached for 30 days.
    param([string]$Name,[string]$Publisher='')
    $clean=((ConvertTo-YumCleanProgramName $Name) -replace '\s+v?\d[\w\.\-]*$','').Trim()   # no version numbers ("CurseForge 1.328.0-43478")
    if(-not $clean -or $clean.Length -lt 2){ return [pscustomobject]@{Ok=$false;Text='No name to look up.';Url='';Title=''} }
    $cachePath=Get-YumProgramInfoCachePath; $cache=@{}
    try{ if([IO.File]::Exists($cachePath)){ $j=Get-Content -LiteralPath $cachePath -Raw | ConvertFrom-Json; foreach($p in $j.PSObject.Properties){ $cache[$p.Name]=$p.Value } } }catch{}
    $key=$clean.ToLowerInvariant()
    if($cache.ContainsKey($key)){ $c=$cache[$key]; try{ if(((Get-Date)-[datetime]$c.At).TotalDays -lt 30 -and ([bool]$c.Ok -or ((Get-Date)-[datetime]$c.At).TotalDays -lt 1)){ $src=''; if($c.PSObject.Properties['Source']){ $src=[string]$c.Source }elseif([string]$c.Url){ $src='Wikipedia' }; return [pscustomobject]@{Ok=[bool]$c.Ok;Text=[string]$c.Text;Url=[string]$c.Url;Title=[string]$c.Title;Source=$src} } }catch{} }   # a "no answer" is retried after a day
    $ai=Get-YumProgramAiSummary -Name $clean -Publisher (ConvertTo-YumCleanPublisher $Publisher)
    if($ai.Ok){
        $result=[pscustomobject]@{Ok=$true;Text=$ai.Text;Url='';Title='';Source='AI'}
        try{ $cache[$key]=@{Ok=$true;Text=$result.Text;Url='';Title='';Source='AI';At=(Get-Date).ToString('o')}; ($cache | ConvertTo-Json -Depth 4) | Set-Content -LiteralPath $cachePath -Encoding UTF8 }catch{}
        return $result
    }
    $result=[pscustomobject]@{Ok=$false;Text=$(if([int]$ai.RetryAfter -gt 0){'Pollinations answers one question every 45 seconds - try again in {0} s.' -f [int]$ai.RetryAfter}else{'No clear answer about "{0}" online.' -f $clean});Url='';Title='';Source=''}
    try{
        [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
        $headers=@{'User-Agent'='YUMRAM-PC-care/5.18'}
        $words=@(($clean.ToLowerInvariant() -split '[^a-z0-9]+') | Where-Object { $_.Length -ge 2 -and $_ -notin 'the','for','and','x64','x86','bit','64','32' })
        foreach($q in @($(if($Publisher){'{0} {1} software' -f $clean,(ConvertTo-YumCleanPublisher $Publisher)}),('{0} software' -f $clean),$clean) | Where-Object { $_ }){
            $u='https://en.wikipedia.org/w/api.php?action=query&list=search&srlimit=5&format=json&srsearch='+[uri]::EscapeDataString($q)
            $s=Invoke-RestMethod -Uri $u -Headers $headers -TimeoutSec 8 -UseBasicParsing
            foreach($hit in @($s.query.search)){
                $title=[string]$hit.title; $tl=$title.ToLowerInvariant()
                $hits=@($words | Where-Object { $tl -match ('\b{0}\b' -f [regex]::Escape($_)) }).Count
                if($words.Count -and ($hits / $words.Count) -ge 0.6 -and $tl -notmatch '\(disambiguation\)|^list of'){
                    $sum=Invoke-RestMethod -Uri ('https://en.wikipedia.org/api/rest_v1/page/summary/'+[uri]::EscapeDataString($title.Replace(' ','_'))) -Headers $headers -TimeoutSec 8 -UseBasicParsing
                    if([string]$sum.type -eq 'disambiguation' -or -not [string]$sum.extract){ continue }
                    $sent=@([regex]::Split([string]$sum.extract,'(?<=[.!?])\s+') | Select-Object -First 3) -join ' '
                    if($sent.Length -gt 520){ $sent=$sent.Substring(0,517)+'...' }
                    $result=[pscustomobject]@{Ok=$true;Text=$sent;Url=[string]$sum.content_urls.desktop.page;Title=$title;Source='Wikipedia'}
                    break
                }
            }
            if($result.Ok){ break }
        }
    }catch{ return [pscustomobject]@{Ok=$false;Text=('Could not get an answer online ({0}).' -f $_.Exception.Message);Url='';Title='';Source=''} }
    if(-not $result.Ok -and [int]$ai.RetryAfter -gt 0){ return $result }   # busy, not "unknown": nothing saved
    try{ $cache[$key]=@{Ok=$result.Ok;Text=$result.Text;Url=$result.Url;Title=$result.Title;Source=[string]$result.Source;At=(Get-Date).ToString('o')}; ($cache | ConvertTo-Json -Depth 4) | Set-Content -LiteralPath $cachePath -Encoding UTF8 }catch{}
    return $result
}

# ---- 5.28.7 (user: "look it up should show in a pop-up; I'd rather the program retrieve the information than call
# Google, but that's a nice fallback"): what a program is, from Windows' own package catalogue (winget) - the same
# catalogue the Updates page uses. Only when that has no description: the free AI answer / Wikipedia (online lookups
# setting, off unless turned on). Search the web (Bing, in your browser) is the last resort, on a click.

function Invoke-YumWingetReadTimed {
    # A read-only winget command with a hard time limit (winget can hang on a slow source). @{Code;Lines;TimedOut}.
    param([Parameter(Mandatory=$true)][string]$Winget,[string[]]$Arguments,[int]$TimeoutSec=25)
    $psi=New-Object Diagnostics.ProcessStartInfo
    $psi.FileName=$Winget; $psi.UseShellExecute=$false; $psi.CreateNoWindow=$true
    $psi.RedirectStandardOutput=$true; $psi.RedirectStandardError=$true; $psi.StandardOutputEncoding=[Text.Encoding]::UTF8
    $psi.Arguments=(@($Arguments | ForEach-Object { if([string]$_ -match '[\s"]'){ '"{0}"' -f ([string]$_).Replace('"','') }else{ [string]$_ } }) -join ' ')
    # GitHub #51: the "Look it up" window can cancel - it sets Cancel and kills the running winget through this slot,
    # so closing the window never waits for winget.
    $slot=$null; try{ $slot=$script:YumWingetSlot }catch{}
    if($null -ne $slot -and $slot['Cancel']){ return [pscustomobject]@{Code=-1;Lines=@();TimedOut=$true;Cancelled=$true} }
    $pr=[Diagnostics.Process]::Start($psi)
    try{
        if($null -ne $slot){ $slot['Proc']=$pr; if($slot['Cancel']){ try{ $pr.Kill() }catch{} } }
        $outTask=$pr.StandardOutput.ReadToEndAsync(); [void]$pr.StandardError.ReadToEndAsync()
        if(-not $pr.WaitForExit($TimeoutSec*1000)){ try{ $pr.Kill() }catch{}; return [pscustomobject]@{Code=-1;Lines=@();TimedOut=$true} }
        $pr.WaitForExit()
        $lines=@(([string]$outTask.Result) -split "`n" | ForEach-Object { ([string]$_).TrimEnd("`r") -split "`r" | Select-Object -Last 1 })
        return [pscustomobject]@{Code=[int]$pr.ExitCode;Lines=$lines;TimedOut=$false}
    } finally { if($null -ne $slot){ $slot['Proc']=$null }; try{ $pr.Dispose() }catch{} }
}

function ConvertFrom-YumWingetShow {
    # "winget show" (English) -> @{Name;Id;Publisher;Author;Description;Homepage;License;Tags;Version}. Read=$false when
    # it could not be read (another display language, no package).
    param([string[]]$Lines)
    $h=[ordered]@{Read=$false;Name='';Id='';Publisher='';Author='';Description='';Homepage='';PublisherUrl='';License='';Tags=@();Version=''}
    $key=''; $desc=New-Object Collections.Generic.List[string]; $tags=New-Object Collections.Generic.List[string]
    foreach($l in @($Lines)){
        $l=[string]$l
        $m=[regex]::Match($l,'^Found (?<n>.+?) \[(?<i>[^\]]+)\]\s*$'); if($m.Success){ $h.Name=$m.Groups['n'].Value; $h.Id=$m.Groups['i'].Value; continue }
        if($l -match '^\s' -and $key){
            $v=$l.Trim(); if(-not $v){ continue }
            if($key -eq 'Description'){ $desc.Add($v) } elseif($key -eq 'Tags'){ $tags.Add($v) }
            continue
        }
        $m=[regex]::Match($l,'^(?<k>[A-Z][A-Za-z ]+):\s*(?<v>.*)$')
        if(-not $m.Success){ $key=''; continue }
        $key=$m.Groups['k'].Value.Trim(); $v=$m.Groups['v'].Value.Trim()
        switch($key){
            'Version' { $h.Version=$v } 'Publisher' { $h.Publisher=$v } 'Author' { $h.Author=$v } 'License' { $h.License=$v }
            'Description' { if($v){ $desc.Add($v) } } 'Short Description' { if($v -and -not $desc.Count){ $desc.Add($v) } }
            'Homepage' { if($v -match '^https?://\S+$'){ $h.Homepage=$v } } 'Publisher Url' { if($v -match '^https?://\S+$'){ $h.PublisherUrl=$v } }
        }
    }
    $d=(($desc -join ' ') -replace '\s+',' ').Trim(); if($d.Length -gt 900){ $d=$d.Substring(0,897).TrimEnd()+'...' }
    $h.Description=$d; $h.Tags=@($tags | Select-Object -First 8)
    $h.Read=[bool]($h.Id -and ($h.Description -or $h.Publisher))
    return [pscustomobject]$h
}

function Get-YumProgramCatalogInfo {
    # The installed program's entry in winget's catalogue: first "winget list --name" (what winget matched to this
    # installed program), then "winget search --name" with the exact name only (never a guess). @{Ok;Info;Why}.
    param([string]$Name,[string]$Publisher='',[int]$TimeoutSec=25)
    $no={ param($w) [pscustomobject]@{Ok=$false;Info=$null;Why=$w} }
    $clean=((ConvertTo-YumCleanProgramName $Name) -replace '\s+v?\d[\w\.\-]*$','' -replace '\s*\((x64|x86|64-bit|32-bit)\)\s*$','').Trim()
    if(-not $clean -or $clean.Length -lt 2){ return (& $no 'No name to look up.') }
    $w=''; try{ $w=Get-YumWingetPath }catch{}
    if(-not $w){ return (& $no 'Windows'' package catalogue (winget / App Installer) is not on this PC.') }
    $pick=$null; $nameL=$clean.ToLowerInvariant(); $fullL=([string]$Name).Trim().ToLowerInvariant()
    # GitHub #51: "Microsoft Visual C++ 2015-2022 Redistributable (x64) - 14.40" is "... Redistributable (x64)" there.
    $archL=$nameL; $am=[regex]::Match([string]$Name,'\((x64|x86|arm64|64-bit|32-bit)\)'); if($am.Success){ $archL=('{0} {1}' -f $nameL,$am.Value.ToLowerInvariant()) }
    $names=@($nameL,$fullL,$archL)
    # The catalogue calls the Visual C++ 2015-2019 / 2015-2022 runtime "Microsoft Visual C++ v14 Redistributable (x64)".
    $find=$clean
    if($nameL -match '^microsoft visual c\+\+ 2015-20(17|19|22) redistributable$'){ $find='Microsoft Visual C++ v14 Redistributable'; $names+=@('microsoft visual c++ v14 redistributable'); if($am.Success){ $names+=('microsoft visual c++ v14 redistributable {0}' -f $am.Value.ToLowerInvariant()) } }
    # GitHub #51: winget list pairs stable Chrome with Google.Chrome.Dev - a test channel never stands for the normal program.
    $preRx='(?i)\b(dev|beta|canary|nightly|preview|insiders?|ptb)\b'; $wantPre=($clean -match $preRx)
    $ok={ param($r) $r.Id -and -not $r.Truncated -and ($r.Id -match '^[A-Za-z0-9][A-Za-z0-9.+_-]{0,127}$') -and $r.Id -notmatch '^(ARP|MSIX)\\' -and ($wantPre -or -not (([string]$r.Id -replace '\.',' ') -match $preRx -or [string]$r.Name -match $preRx)) }
    $r=Invoke-YumWingetReadTimed -Winget $w -Arguments @('list','--name',$clean,'--source','winget','--accept-source-agreements','--disable-interactivity') -TimeoutSec $TimeoutSec   # 5.28.8 (CEO): never the Microsoft Store service
    if($r.TimedOut){ return (& $no 'Windows'' package catalogue did not answer in time.') }
    $rows=@(); foreach($tb in @(Read-YumWingetTables -Lines $r.Lines)){ $rows+=@(ConvertTo-YumWingetPackageRows -Table $tb) }
    # With no update column, "winget list" prints Name Id Version Source - the source then sits where Available would.
    foreach($x in $rows){ if(-not [string]$x.Source -and [string]$x.Available -match '^(winget|msstore)$'){ $x.Source=[string]$x.Available } }
    $rows=@($rows | Where-Object { & $ok $_ })   # ARP\ / MSIX\ ids are only Windows' own list, not the catalogue
    $pick=$rows | Where-Object { $_.Name.ToLowerInvariant() -in $names } | Select-Object -First 1
    if(-not $pick -and $rows.Count -eq 1){ $pick=$rows[0] }
    if(-not $pick){
        $r=Invoke-YumWingetReadTimed -Winget $w -Arguments @('search','--name',$find,'--source','winget','--accept-source-agreements','--disable-interactivity') -TimeoutSec $TimeoutSec
        if($r.TimedOut){ return (& $no 'Windows'' package catalogue did not answer in time.') }
        $rows=@(); foreach($tb in @(Read-YumWingetTables -Lines $r.Lines)){ $rows+=@(ConvertTo-YumWingetPackageRows -Table $tb -Source 'winget') }
        $rows=@($rows | Where-Object { & $ok $_ })
        $pick=$rows | Where-Object { $_.Name.ToLowerInvariant() -in $names } | Select-Object -First 1
        # "search" also lists packages that only mention the name: only an exact name counts, or a single result from
        # the same publisher.
        if(-not $pick -and $rows.Count -eq 1 -and $Publisher -and $rows[0].Id -match ('^'+[regex]::Escape(((ConvertTo-YumCleanPublisher $Publisher) -split '\s+')[0])+'\.')){ $pick=$rows[0] }
    }
    if(-not $pick){ return (& $no ('"{0}" is not in Windows'' package catalogue.' -f $clean)) }
    $a=@('show','--id',[string]$pick.Id,'--exact'); if([string]$pick.Source -and ([string]$pick.Source -match '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$')){ $a+=@('--source',[string]$pick.Source) }
    $r=Invoke-YumWingetReadTimed -Winget $w -Arguments ($a+@('--accept-source-agreements','--disable-interactivity')) -TimeoutSec $TimeoutSec
    if($r.TimedOut){ return (& $no 'Windows'' package catalogue did not answer in time.') }
    $info=ConvertFrom-YumWingetShow -Lines $r.Lines
    if(-not $info.Read){ return (& $no 'Windows'' package catalogue has no description for it.') }
    return [pscustomobject]@{Ok=$true;Info=$info;Why=''}
}

function Get-YumProgramInfo {
    # Everything "Look it up" shows: the catalogue first; the free AI answer / Wikipedia only when the catalogue has no
    # description and online lookups are on. @{Catalog; Online; OnlineOff}.
    param([string]$Name,[string]$Publisher='',[bool]$Online=$true)
    $cat=$null; try{ $cat=Get-YumProgramCatalogInfo -Name $Name -Publisher $Publisher }catch{ $cat=[pscustomobject]@{Ok=$false;Info=$null;Why=$_.Exception.Message} }
    $onl=$null
    $cancel=$false; try{ $cancel=[bool]($null -ne $script:YumWingetSlot -and $script:YumWingetSlot['Cancel']) }catch{}
    if(-not ($cat.Ok -and [string]$cat.Info.Description) -and $Online -and -not $cancel){ try{ $onl=Get-YumProgramOnlineSummary -Name $Name -Publisher $Publisher }catch{} }
    return [pscustomobject]@{Catalog=$cat;Online=$onl;OnlineOff=(-not $Online)}
}
function Get-YumProgramSearchUrl {
    param([string]$Name,[string]$Publisher='')
    $q=('{0} {1}' -f ((ConvertTo-YumCleanProgramName $Name) -replace '\s+v?\d[\w\.\-]*$',''),(ConvertTo-YumCleanPublisher $Publisher)).Replace('  ',' ')
    # 5.28.8 (CEO): no more Google AI Mode button - a plain Bing search with only the name and publisher, opened in your browser
    # when you press Search the web (the same search service the online lookups name).
    return ('https://www.bing.com/search?q={0}' -f [uri]::EscapeDataString($q))
}

function Get-YumMsiProductState {
    # 5.18.0: Windows Installer's own answer for a product code: 5 = installed; anything else = not installed (an
    # entry in the list without the program behind it). $null when Windows Installer cannot be asked.
    param([string]$ProductCode)
    if($ProductCode -notmatch '^\{[0-9A-Fa-f\-]{36}\}$'){ return $null }
    try{
        if($null -eq $script:YumMsiInstaller){ $script:YumMsiInstaller=New-Object -ComObject WindowsInstaller.Installer }
        return [int]$script:YumMsiInstaller.GetType().InvokeMember('ProductState','GetProperty',$null,$script:YumMsiInstaller,@($ProductCode))
    }catch{ return $null }
}

function Get-YumUninstallEntryProblem {
    # 5.18.0 (user report: an uninstalled program stayed in the list): an entry is "broken" when the program behind it
    # is gone - Windows Installer no longer knows the product, or its uninstaller file is missing. Like BCUninstaller's
    # "orphaned" and Geek's "forced removal" cases. Returns '' when the entry is fine.
    param([bool]$IsMsi,[string]$ProductCode,[string]$UninstallString,[string]$Location='')
    # Safety: a program whose install folder still holds files is never called broken.
    try{ if($Location -and -not [IO.Directory]::Exists($Location) -and ([string]$Location).Trim('"') -match '^[A-Za-z]:\\' -and -not (Test-YumLocalFileMissing -Path (([string]$Location).Trim('"')))){ return '' } }catch{}   # 5.28.5: its drive is not plugged in
    try{ if($Location -and [IO.Directory]::Exists($Location) -and @([IO.Directory]::EnumerateFileSystemEntries($Location) | Select-Object -First 1).Count){ return '' } }catch{}
    $code=$ProductCode
    if(-not $code -and $UninstallString -match '(?i)msiexec(\.exe)?["]?\s+/[IX]\s*(\{[0-9A-F\-]{36}\})'){ $code=$Matches[2] }
    if($code){
        $st=Get-YumMsiProductState -ProductCode $code
        if($null -ne $st -and $st -ne 5){ return 'Windows Installer no longer has this program - only its entry in the list is left.' }
        return ''
    }
    try{
        $f=[Environment]::ExpandEnvironmentVariables([string](Split-YumCommandLine -Command $UninstallString).File).Trim('"')
        # 5.28.5: only on a fixed drive that is plugged in - a program on an unplugged USB drive (or a network drive) is not broken.
        if($f -and (Test-YumLocalFileMissing -Path $f)){
            return 'Its uninstaller is gone - only its entry in the list is left.'
        }
    }catch{}
    return ''
}

function Get-YumInstalledPrograms {
    # Windows' installed-programs list (the same entries as Settings > Apps), without Windows parts and updates.
    $out=New-Object System.Collections.Generic.List[object]
    $seen=@{}
    foreach($r in $script:YumUninstallRoots){
        $base=$null; $key=$null
        try{
            $hive=if($r.Hive -eq 'HKLM'){[Microsoft.Win32.RegistryHive]::LocalMachine}else{[Microsoft.Win32.RegistryHive]::CurrentUser}
            $base=[Microsoft.Win32.RegistryKey]::OpenBaseKey($hive,[Microsoft.Win32.RegistryView]$r.View)
            $key=$base.OpenSubKey($r.Path)
            if($null -eq $key){ continue }
            foreach($sub in $key.GetSubKeyNames()){
                $k=$null
                try{
                    $k=$key.OpenSubKey($sub); if($null -eq $k){continue}
                    $name=[string]$k.GetValue('DisplayName'); if([string]::IsNullOrWhiteSpace($name)){continue}
                    if([int]($k.GetValue('SystemComponent',0)) -eq 1){continue}
                    if($null -ne $k.GetValue('ParentKeyName')){continue}
                    $rt=[string]$k.GetValue('ReleaseType'); if($rt -match '(?i)update|hotfix'){continue}
                    if($name -match '^(?i)(Security )?Update for |^Hotfix for |\(KB\d+\)'){continue}
                    $un=[string]$k.GetValue('UninstallString'); $quiet=[string]$k.GetValue('QuietUninstallString')
                    $isMsi=([int]($k.GetValue('WindowsInstaller',0)) -eq 1) -and ($sub -match '^\{[0-9A-Fa-f\-]{36}\}$')
                    if([string]::IsNullOrWhiteSpace($un) -and -not $isMsi){continue}
                    $ver=[string]$k.GetValue('DisplayVersion'); $pub=[string]$k.GetValue('Publisher')
                    # 5.18.0: the real key (32-bit entries live under WOW6432Node) - what a backup / removal must use.
                    $entry=if($r.Hive -eq 'HKLM' -and $r.View -eq 'Registry32'){ 'HKLM\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\'+$sub }else{ '{0}\{1}\{2}' -f $r.Hive,$r.Path,$sub }
                    $problem=Get-YumUninstallEntryProblem -IsMsi $isMsi -ProductCode $(if($isMsi){$sub}else{''}) -UninstallString $un -Location (([string]$k.GetValue('InstallLocation')).Trim().Trim('"').TrimEnd('\'))
                    $loc=([string]$k.GetValue('InstallLocation')).Trim().Trim('"').TrimEnd('\')
                    $icon=([string]$k.GetValue('DisplayIcon')) -replace ',\s*-?\d+$','' -replace '"',''
                    # 5.29.3 (Q-056): what each entry of a program listed twice points to - the other one may be a real second copy.
                    $copies=@([pscustomobject]@{Name=$name;EntryPath=$entry;InstallLocation=$loc;DisplayIcon=$icon;UninstallString=$un;Broken=[bool]$problem})
                    $dedupe=('{0}|{1}' -f $name,$ver).ToLowerInvariant()
                    if($seen.ContainsKey($dedupe)){
                        # The same program listed twice (64- and 32-bit key, or all users and this account): show one
                        # line, prefer the working entry, remember the others (a stale copy stays behind after uninstall).
                        $first=$out[[int]$seen[$dedupe]]
                        $first.OtherEntries=@(@($first.OtherEntries)+$entry); $copies=@(@($first.Copies)+$copies); $first.Copies=$copies
                        if($first.Broken -and -not $problem){ $first.OtherEntries=@(@($first.OtherEntries | Where-Object { $_ -ne $entry })+$first.EntryPath) } else { continue }
                    }
                    $kb=$k.GetValue('EstimatedSize'); $mb=if($null -ne $kb){[math]::Round([double]$kb/1024,0)}else{$null}
                    $date=$null; $d=[string]$k.GetValue('InstallDate'); if($d -match '^\d{8}$'){ try{ $date=[datetime]::ParseExact($d,'yyyyMMdd',$null) }catch{} }
                    $adv=if($problem){ @{Advice='Broken entry';Why=($problem+' "Clean up" removes the entry (backed up first) and anything it left behind.')} }else{ Get-YumProgramAdvice -Name $name -Publisher $pub }
                    $row=[pscustomobject]@{
                        Kind='Desktop';Name=$name;Publisher=$pub;Version=$ver;SizeMB=$mb;InstallDate=$date;InstallLocation=$loc;DisplayIcon=$icon
                        UninstallString=$un;QuietUninstallString=$quiet;IsMsi=$isMsi;ProductCode=$(if($isMsi){$sub}else{''})
                        Scope=$r.Scope;RegistryPath=('{0}\{1}\{2}' -f $r.Hive,$r.Path,$sub);RegistryView=$r.View;KeyName=$sub
                        EntryPath=$entry;OtherEntries=@();Copies=$copies;Broken=[bool]$problem
                        Advice=$adv.Advice;Why=$adv.Why;PackageFullName=''}
                    if($seen.ContainsKey($dedupe)){ $row.OtherEntries=$first.OtherEntries; $out[[int]$seen[$dedupe]]=$row; continue }
                    $seen[$dedupe]=$out.Count
                    [void]$out.Add($row)
                }catch{} finally{ if($null -ne $k){$k.Dispose()} }
            }
        }catch{} finally{ if($null -ne $key){$key.Dispose()}; if($null -ne $base){$base.Dispose()} }
    }
    return $out.ToArray()
}

function Get-YumStoreApps {
    # Store apps of this account that can be removed (not frameworks, not part of Windows). Windows' own package
    # manager gives the real names ("Paint 3D", not Microsoft.MSPaint): 158 packages in ~0.1 s on the test PC.
    $out=New-Object System.Collections.Generic.List[object]
    try{
        $pm=[Windows.Management.Deployment.PackageManager,Windows.Management.Deployment,ContentType=WindowsRuntime]::new()
        foreach($p in $pm.FindPackagesForUser('')){
            try{
                if([bool]$p.IsFramework -or [bool]$p.IsResourcePackage -or [bool]$p.IsBundle){continue}
                if([string]$p.SignatureKind -notin @('Store','Developer')){continue}
                $id=[string]$p.Id.Name
                if($id -match '^(?i)Microsoft\.(Windows\.|UI\.|VCLibs|NET\.|DesktopAppInstaller|StorePurchaseApp|WindowsStore|SecHealthUI|Services\.Store|WindowsAppRuntime|WinAppRuntime|Xbox\.?(TCUI|GameOverlay|GamingOverlay|IdentityProvider|SpeechToTextOverlay)|GamingServices|LanguageExperiencePack|ApplicationCompatibilityEnhancements|MicrosoftEdge|Edge\.)'){continue}
                $display=[string]$p.DisplayName; if([string]::IsNullOrWhiteSpace($display) -or $display -match '^ms-resource:'){ $display=$id }
                if($display -match '(?i)DDLM|Runtime|Framework|Language Experience Pack'){continue}
                $pub=[string]$p.PublisherDisplayName
                $date=$null; try{ $date=$p.InstalledDate.LocalDateTime }catch{}
                $loc=''; try{ $loc=[string]$p.InstalledPath }catch{}
                $adv=Get-YumProgramAdvice -Name $display -Publisher $pub
                [void]$out.Add([pscustomobject]@{
                    Kind='Store';Name=$display;Publisher=$pub;Version=('{0}.{1}.{2}.{3}' -f $p.Id.Version.Major,$p.Id.Version.Minor,$p.Id.Version.Build,$p.Id.Version.Revision);SizeMB=$null;InstallDate=$date;InstallLocation=$loc;DisplayIcon=''
                    UninstallString='';QuietUninstallString='';IsMsi=$false;ProductCode='';Scope='This account';RegistryPath='';RegistryView='';KeyName=''
                    Advice=$adv.Advice;Why=$(if($adv.Advice -eq 'Careful'){$adv.Why}else{'A Microsoft Store app. Removing it works like "Uninstall" in Settings > Apps: what is saved inside it is deleted too.'});PackageFullName=[string]$p.Id.FullName})
            }catch{}
        }
    }catch{}
    return $out.ToArray()
}
function Get-YumUnlistedPrograms {
    # 5.24.0 (user: "uninstall couldn't find Roblox"; Revo's "forced uninstall"): programs that have a Start menu or
    # desktop shortcut but no entry in Windows' installed-programs list (portable apps, per-user installers that never
    # registered or lost their entry - Roblox is a common one). Each becomes a row with Kind='Unlisted' that YUMRAM
    # removes itself (folder, shortcuts, settings - shown first, folders to the Recycle Bin, registry backed up).
    param([object[]]$Registered=@())
    $out=New-Object System.Collections.Generic.List[object]
    $shell=$null; try{ $shell=New-Object -ComObject WScript.Shell }catch{ return $out.ToArray() }
    $roots=@(
        @{Path=(Join-Path $env:LOCALAPPDATA 'Programs');Scope='This account'},
        @{Path=$env:LOCALAPPDATA;Scope='This account'},
        @{Path=$env:APPDATA;Scope='This account'},
        @{Path=$env:ProgramFiles;Scope='All users'},
        @{Path=${env:ProgramFiles(x86)};Scope='All users'}
    ) | Where-Object { $_.Path }
    # Folders that registered programs use: their install folder, uninstaller and icon.
    $used=New-Object System.Collections.Generic.List[string]
    foreach($o in @($Registered)){
        foreach($p in @([string]$o.InstallLocation,[string]$o.DisplayIcon,[string](Split-YumCommandLine -Command ([string]$o.UninstallString)).File)){
            if($p -and $p.Length -gt 3){ try{ $full=[IO.Path]::GetFullPath([Environment]::ExpandEnvironmentVariables($p.Trim().Trim('"'))); if([IO.File]::Exists($full)){ $full=[IO.Path]::GetDirectoryName($full) }; [void]$used.Add($full.TrimEnd('\').ToLowerInvariant()) }catch{} }
        }
    }
    $menus=@((Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'),(Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'),[Environment]::GetFolderPath('Desktop'),[Environment]::GetFolderPath('CommonDesktopDirectory')) | Where-Object { $_ -and [IO.Directory]::Exists($_) }
    $byFolder=@{}
    foreach($m in $menus){
        $links=@(); try{ $links=[IO.Directory]::GetFiles($m,'*.lnk',[IO.SearchOption]::AllDirectories) }catch{}
        foreach($lnk in $links){
            try{
                $target=[string]$shell.CreateShortcut($lnk).TargetPath
                if(-not $target -or $target -notmatch '(?i)\.exe$' -or -not [IO.File]::Exists($target)){ continue }
                $t=([IO.Path]::GetFullPath($target)).ToLowerInvariant()
                if($t.StartsWith(($env:windir).ToLowerInvariant()+'\') -or $t -match '\\windowsapps\\'){ continue }
                $root=$roots | Where-Object { $t.StartsWith(([string]$_.Path).TrimEnd('\').ToLowerInvariant()+'\') } | Select-Object -First 1
                if($null -eq $root){ continue }
                $rest=$t.Substring(([string]$root.Path).TrimEnd('\').Length+1); $first=$rest.Split('\')[0]
                if(-not $first -or $first -eq 'programs' -or $first -match '^(microsoft|windows|internet explorer|temp|packages|common files|windowsapps|yumram|wsl|reference assemblies|msbuild|dotnet|modifiablewindowsapps)' -or $script:YumUninstallNeverNames -contains $first){ continue }
                $folder=Join-Path ([string]$root.Path).TrimEnd('\') $first; $low=$folder.ToLowerInvariant()
                $isUsed=$false; foreach($u in $used){ if($u -eq $low -or $u.StartsWith($low+'\') -or $low.StartsWith($u+'\')){ $isUsed=$true; break } }
                if($isUsed){ continue }
                $name=[IO.Path]::GetFileNameWithoutExtension($lnk)
                if($name -match '(?i)^(uninstall|remove|readme|help|manual|website|license)\b|\buninstall\b'){ continue }
                if(-not $byFolder.ContainsKey($low)){ $byFolder[$low]=@{Folder=$folder;Scope=$root.Scope;Names=New-Object System.Collections.Generic.List[string];Exe=$target} }
                [void]$byFolder[$low].Names.Add($name)
            }catch{}
        }
    }
    foreach($e in $byFolder.Values){
        try{
            $name=@($e.Names | Sort-Object Length | Select-Object -First 1)[0]
            $vi=$null; try{ $vi=[Diagnostics.FileVersionInfo]::GetVersionInfo([string]$e.Exe) }catch{}
            $pub=if($vi -and $vi.CompanyName){([string]$vi.CompanyName).Trim()}else{''}
            if($pub -match '^(?i)Microsoft' -and -not ([string]$e.Folder).ToLowerInvariant().StartsWith(([string]$env:LOCALAPPDATA).ToLowerInvariant()+'\')){ continue }   # Windows components in Program Files
            $ver=if($vi -and $vi.ProductVersion){([string]$vi.ProductVersion).Trim()}else{''}
            $date=$null; try{ $date=[IO.Directory]::GetCreationTime([string]$e.Folder) }catch{}
            $adv=Get-YumProgramAdvice -Name $name -Publisher $pub
            [void]$out.Add([pscustomobject]@{
                Kind='Unlisted';Name=$name;Publisher=$pub;Version=$ver;SizeMB=(Get-YumFolderSizeMB -Path ([string]$e.Folder) -MaxFiles 50000);InstallDate=$date;InstallLocation=[string]$e.Folder;DisplayIcon=[string]$e.Exe
                UninstallString='';QuietUninstallString='';IsMsi=$false;ProductCode='';Scope=$e.Scope;RegistryPath='';RegistryView='';KeyName=''
                EntryPath='';OtherEntries=@();Broken=$false
                Advice=$adv.Advice;Why=$(if($adv.Advice -eq 'Careful'){$adv.Why}else{'Not in Windows'' installed-programs list, so Settings > Apps cannot remove it. YUMRAM can: it shows its folder, shortcuts and settings first, puts the files in the Recycle Bin and backs up registry keys.'});PackageFullName=''})
        }catch{}
    }
    return $out.ToArray()
}

function Split-YumCommandLine {
    # "C:\Program Files\X\uninst.exe" /S  -> exe + args; also unquoted paths with spaces (find the .exe).
    param([string]$Command)
    $c=([string]$Command).Trim()
    if($c.StartsWith('"')){ $e=$c.IndexOf('"',1); if($e -gt 1){ return [pscustomobject]@{File=$c.Substring(1,$e-1);Arguments=$c.Substring($e+1).Trim()} } }
    $m=[regex]::Match($c,'(?i)^(.+?\.(exe|cmd|bat))(\s+(.*))?$')
    if($m.Success){ return [pscustomobject]@{File=$m.Groups[1].Value.Trim();Arguments=$m.Groups[4].Value.Trim()} }
    $sp=$c.IndexOf(' '); if($sp -gt 0){ return [pscustomobject]@{File=$c.Substring(0,$sp);Arguments=$c.Substring($sp+1).Trim()} }
    return [pscustomobject]@{File=$c;Arguments=''}
}

function Get-YumUninstallCommand {
    # What Settings > Apps would run. Windows Installer packages: msiexec /x {code} (not /i, which opens "modify").
    param($Program)
    if([string]$Program.Kind -eq 'Store'){ return $null }
    if([bool]$Program.IsMsi -and [string]$Program.ProductCode){ return [pscustomobject]@{File=(Join-Path $env:windir 'System32\msiexec.exe');Arguments=('/x {0}' -f $Program.ProductCode)} }
    $u=[string]$Program.UninstallString
    if($u -match '(?i)msiexec(\.exe)?["]?\s+/[IX]\s*(\{[0-9A-F\-]{36}\})'){ return [pscustomobject]@{File=(Join-Path $env:windir 'System32\msiexec.exe');Arguments=('/x {0}' -f $Matches[2])} }
    return (Split-YumCommandLine -Command $u)
}

function Test-YumProgramStillInstalled {
    param($Program)
    try{
        if([string]$Program.Kind -eq 'Store'){ return $null -ne (Get-AppxPackage -ErrorAction SilentlyContinue | Where-Object { $_.PackageFullName -eq [string]$Program.PackageFullName } | Select-Object -First 1) }
        if([string]$Program.Kind -eq 'Unlisted'){ return [IO.Directory]::Exists([string]$Program.InstallLocation) }
        $parts=([string]$Program.RegistryPath).Split('\',2)
        $hive=if($parts[0] -eq 'HKLM'){[Microsoft.Win32.RegistryHive]::LocalMachine}else{[Microsoft.Win32.RegistryHive]::CurrentUser}
        $view=if([string]$Program.RegistryView){[Microsoft.Win32.RegistryView][string]$Program.RegistryView}else{[Microsoft.Win32.RegistryView]::Default}
        $base=[Microsoft.Win32.RegistryKey]::OpenBaseKey($hive,$view)
        try{ $k=$base.OpenSubKey($parts[1]); if($null -eq $k){ return $false }; $k.Dispose() } finally { $base.Dispose() }
        # 5.18.0: the entry can outlive the program (Windows Installer already removed it): then it is gone.
        $code=[string]$Program.ProductCode
        if(-not $code -and [string]$Program.UninstallString -match '(?i)msiexec(\.exe)?["]?\s+/[IX]\s*(\{[0-9A-F\-]{36}\})'){ $code=$Matches[2] }
        if($code){ $st=Get-YumMsiProductState -ProductCode $code; if($null -ne $st -and $st -ne 5){ return $false } }
        return $true
    }catch{ return $true }
}

function Test-YumPublisherMatch {
    # 5.28.4 (GitHub #16): does the signer name agree with the publisher Windows lists (a shared real word)?
    # $true when either has no usable words (nothing to compare).
    param([string]$Publisher,[string]$Signer)
    $norm={ param($t) @((([string]$t).ToLowerInvariant() -replace '[^a-z0-9]',' ') -split '\s+' | Where-Object { $_.Length -ge 3 -and $_ -notin @('inc','corp','corporation','ltd','llc','gmbh','limited','the','and','software','technologies','technology','company','sas','srl','pty','plc','group','games','studio','studios','labs','systems') }) }
    $a=@(& $norm $Publisher); $b=@(& $norm $Signer)
    if(-not $a.Count -or -not $b.Count){ return $true }
    foreach($w in $a){ if($b -contains $w){ return $true } }
    return $false
}

function Get-YumUninstallerTrust {
    # 5.28.4 (GitHub #16): who really signed the uninstaller file - the registry's Publisher is only text anyone can
    # write. Checked right before it starts. Status: Valid / Unsigned / Invalid / Missing; Trusted: a valid signature
    # that agrees with the listed publisher (or Windows' own msiexec/rundll32, which run the registered package).
    param($Program,[string]$File)
    $o=[pscustomobject]@{File=$File;Status='Missing';Signer='';Publisher=[string]$Program.Publisher;Trusted=$false;Text='its file is missing'}
    if(-not $File -or -not [IO.File]::Exists($File)){ return $o }
    try{
        $s=Get-AuthenticodeSignature -LiteralPath $File -ErrorAction Stop
        if($s.Status -eq 'Valid' -and $s.SignerCertificate){ $o.Status='Valid'; $o.Signer=$s.SignerCertificate.GetNameInfo([Security.Cryptography.X509Certificates.X509NameType]::SimpleName,$false) }
        elseif($s.Status -eq 'NotSigned' -or ($null -eq $s.SignerCertificate -and [string]$s.Status -in 'UnknownError','NotSupportedFileFormat')){ $o.Status='Unsigned' }   # .cmd/.bat cannot carry a signature: Windows says UnknownError
        else{ $o.Status='Invalid' }
    }catch{ $o.Status='Invalid' }
    $inWindows=$false; try{ $inWindows=([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($File)).TrimEnd('\') -ieq [Environment]::SystemDirectory.TrimEnd('\')) }catch{}
    $match=($o.Status -eq 'Valid') -and ($inWindows -or (Test-YumPublisherMatch -Publisher $o.Publisher -Signer $o.Signer))
    $o.Trusted=$match
    $o.Text=switch($o.Status){
        'Valid'{ if($match){ 'signed by {0}' -f $o.Signer }else{ 'signed by {0}, but Windows lists its publisher as "{1}"' -f $o.Signer,$o.Publisher } }
        'Unsigned'{ 'not signed, so nobody vouches for who made it' }
        default{ 'signed, but the signature does not check out (the file was changed or damaged)' }
    }
    return $o
}

function ConvertTo-YumStoreRemoveText {
    # 5.28.5: why Windows did not remove a Store app, in plain words (it used to wait 10 minutes and say "cancelled").
    param([string]$Message,[int]$HResult=0)
    $m=[string]$Message; $h=('0x{0:X8}' -f $HResult)
    if($m -match '0x80073D02' -or $h -eq '0x80073D02'){ return 'It is open right now. Close it (also in the tray), then press Uninstall again.' }
    if($m -match '0x80073CF1' -or $h -eq '0x80073CF1'){ return 'Windows says it is already gone. Press Check again to refresh the list.' }
    if($m -match '0x80070005|Access is denied' -or $h -eq '0x80070005'){ return 'Windows only lets an administrator remove it (it is installed for every account). Start YUMRAM as administrator, then press Uninstall again.' }
    if($m -match '0x80073CFA|part of Windows|cannot be uninstalled|NonRemovable' -or $h -eq '0x80073CFA'){ return 'Windows does not allow removing this app - it is part of Windows (or your PC maker set it so). It can still be turned off or hidden: see the Windows bloat page.' }
    if($m -match '0x80073D19' -or $h -eq '0x80073D19'){ return 'It is installed for other accounts too. Windows removed it for you only if it could - start YUMRAM as administrator to remove it for everyone.' }
    $first=(($m -split '(?<=[.!?])\s|\r?\n')[0]).Trim(); if($first.Length -gt 160){ $first=$first.Substring(0,160)+'…' }
    return $(if($first){ 'Windows did not remove it: {0}' -f $first }else{ 'Windows did not remove it and did not say why. Try again after a restart, or remove it in Settings > Apps.' })
}
function Receive-YumStoreRemoveError {
    # The error of a finished Store-app removal job ('' when it finished without one). Disposes the job.
    param($Job)
    $msg=''; $hr=0
    try{ [void]$Job.Ps.EndInvoke($Job.Handle) }catch{ $ex=$_.Exception; while($ex.InnerException){ $ex=$ex.InnerException }; $msg=[string]$ex.Message; $hr=[int]$ex.HResult }
    try{ if(-not $msg -and $Job.Ps.Streams.Error.Count){ $er=$Job.Ps.Streams.Error[0]; $msg=[string]$er.Exception.Message; $hr=[int]$er.Exception.HResult } }catch{}
    try{ $Job.Ps.Dispose() }catch{}
    if(-not $msg){ return '' }
    try{ Write-YumLog ('Store app removal failed: {0}' -f $msg) }catch{}
    return (ConvertTo-YumStoreRemoveText -Message $msg -HResult $hr)
}

function Start-YumProgramUninstall {
    # Starts the program's own uninstaller (Windows asks for permission when it needs administrator).
    # Returns @{Process; Started; Reason}. Store apps are removed in the background.
    # 5.28.4 (GitHub #16): when YUMRAM runs as administrator, an uninstaller would inherit that. A program registered for
    # this account only gets its uninstaller started with the account's normal rights; any other uninstaller must have
    # a valid signature that matches its listed publisher, or the result asks first (NeedsConfirm; -AllowUntrusted).
    param($Program,[switch]$AllowUntrusted)
    if([string]$Program.Kind -eq 'Store'){
        $ps=[powershell]::Create()
        [void]$ps.AddScript({ param($Full) Remove-AppxPackage -Package $Full -ErrorAction Stop }).AddArgument([string]$Program.PackageFullName)
        return [pscustomobject]@{Started=$true;Process=$null;Job=@{Ps=$ps;Handle=$ps.BeginInvoke()};Reason='Removing the Store app…'}
    }
    if([string]$Program.Kind -eq 'Unlisted'){ return [pscustomobject]@{Started=$false;Process=$null;Job=$null;Reason='Not in Windows'' list - YUMRAM removes it itself (forced uninstall).'} }
    $cmd=Get-YumUninstallCommand -Program $Program
    if($null -eq $cmd -or [string]::IsNullOrWhiteSpace([string]$cmd.File)){ return [pscustomobject]@{Started=$false;Process=$null;Job=$null;Reason='This program has no uninstaller registered with Windows.'} }
    try{
        $file=[Environment]::ExpandEnvironmentVariables([string]$cmd.File)
        if($file -match '^(?i)(msiexec|rundll32)(\.exe)?$'){ $file=Join-Path ([Environment]::SystemDirectory) ($file.ToLowerInvariant().Replace('.exe','')+'.exe') }
        if(-not [IO.File]::Exists($file) -and $file -notmatch '(?i)msiexec'){ return [pscustomobject]@{Started=$false;Process=$null;Job=$null;Reason=('Its uninstaller is missing ({0}). The program may already be gone - YUMRAM can still look for leftovers.' -f $file)} }
        if(Test-YumIsElevated){
            if(([string]$Program.RegistryPath -like 'HKCU\*') -and (Get-Command Start-YumAsDesktopUser -ErrorAction SilentlyContinue)){
                # 5.28.9 (H follow-up, CEO): watched through its own process handle (JobRun.HasExited), never
                # Get-Process -Id - by then the id could be a later program's. It keeps running if YUMRAM closes.
                $run=$null; try{ $run=Start-YumAsDesktopUser -File $file -Arguments ([string]$cmd.Arguments) -WorkingDirectory ([IO.Path]::GetDirectoryName($file)) -InJob }catch{ $run=$null }
                # Only a real run counts (a JobRun with its own process handle); anything else falls back to the question.
                if($null -ne $run -and $null -ne $run.PSObject.Properties['HasExited'] -and $null -ne $run.PSObject.Methods['LetRunOnClose']){
                    try{ $run.LetRunOnClose() }catch{}
                    Write-YumLog ('Uninstall: started the uninstaller of {0} with your normal rights - it is registered for this account only ({1} {2}).' -f $Program.Name,$file,$cmd.Arguments)
                    return [pscustomobject]@{Started=$true;Process=$run;Job=$null;Reason=('{0}''s uninstaller is open - follow its steps.' -f $Program.Name)}
                }
            }
            $trust=Get-YumUninstallerTrust -Program $Program -File $file
            if(-not $trust.Trusted -and -not $AllowUntrusted){
                return [pscustomobject]@{Started=$false;Process=$null;Job=$null;NeedsConfirm=$true;Trust=$trust;Reason=('{0}''s uninstaller is {1}.' -f $Program.Name,$trust.Text)}
            }
            if(-not $trust.Trusted){ Write-YumLog ('Uninstall: you chose to start the uninstaller of {0} although it is {1} ({2}).' -f $Program.Name,$trust.Text,$file) }
        }
        $p=if([string]::IsNullOrWhiteSpace([string]$cmd.Arguments)){ Start-Process -FilePath $file -PassThru -ErrorAction Stop }else{ Start-Process -FilePath $file -ArgumentList ([string]$cmd.Arguments) -PassThru -ErrorAction Stop }
        Write-YumLog ('Uninstall: started the uninstaller of {0} ({1} {2}).' -f $Program.Name,$file,$cmd.Arguments)
        return [pscustomobject]@{Started=$true;Process=$p;Job=$null;Reason=('{0}''s uninstaller is open - follow its steps.' -f $Program.Name)}
    }catch{
        $msg=$_.Exception.Message; if($msg -match '(?i)cancel'){ $msg='Windows'' permission prompt was cancelled.' }
        return [pscustomobject]@{Started=$false;Process=$null;Job=$null;Reason=('The uninstaller did not start: {0}' -f $msg)}
    }
}

function Get-YumFolderSizeMB {
    param([string]$Path,[int]$MaxFiles=200000)
    $s=[int64]0;$n=0
    try{ foreach($f in [IO.Directory]::EnumerateFiles($Path,'*',[IO.SearchOption]::AllDirectories)){ try{ $s+=(New-Object IO.FileInfo($f)).Length }catch{}; if(++$n -ge $MaxFiles){break} } }catch{}
    return [math]::Round($s/1MB,1)
}

function Get-YumProgramLauncher {
    # 5.27.4 (user: Call of Duty "said to follow the uninstaller, it opens Steam but Steam shows it's not installed"):
    # the game launcher that manages a program, from its uninstall command or entry name; '' when none.
    param($Program)
    $u=[string]$Program.UninstallString; $k=[string]$Program.KeyName
    if($u -match '(?i)^"?steam://' -or $u -match '(?i)steam\.exe"?\s+steam://uninstall' -or $k -match '^Steam App \d+$'){ return 'Steam' }
    if($u -match '(?i)com\.epicgames\.launcher://'){ return 'Epic Games Launcher' }
    if($u -match '(?i)battle\.net(\.exe)?|Blizzard Uninstaller|battlenet://'){ return 'Battle.net' }
    if($u -match '(?i)uplay://|ubisoft connect|upc\.exe'){ return 'Ubisoft Connect' }
    if($u -match '(?i)origin2?://|EADesktop|EA Desktop|EAInstaller|eadm'){ return 'EA app' }
    if($u -match '(?i)goggalaxy://|GalaxyClient'){ return 'GOG Galaxy' }
    if($u -match '(?i)RiotClientServices'){ return 'Riot Client' }
    return ''
}

function Find-YumSteamGameFolder {
    # A Steam game's folder when Windows' entry does not name one. Steam's own record (appmanifest_<id>.acf, its
    # "installdir") wins; without it (Steam then says "not installed"), the one folder in a library's steamapps\common
    # whose name starts with the game's name, if no other Steam game owns that folder. Returns @{Folder; Manifest}.
    param([string]$AppId,[string]$Name)
    $steam=''; foreach($k in 'HKCU:\Software\Valve\Steam','HKLM:\SOFTWARE\WOW6432Node\Valve\Steam','HKLM:\SOFTWARE\Valve\Steam'){ try{ $v=(Get-ItemProperty -LiteralPath $k -ErrorAction Stop); $s=[string]$(if($v.PSObject.Properties['SteamPath']){$v.SteamPath}elseif($v.PSObject.Properties['InstallPath']){$v.InstallPath}); if($s){ $steam=$s.Replace('/','\'); break } }catch{} }
    if(-not $steam){ $steam=Join-Path ${env:ProgramFiles(x86)} 'Steam' }
    $libs=New-Object System.Collections.Generic.List[string]
    try{ $vdf=Join-Path $steam 'steamapps\libraryfolders.vdf'; if([IO.File]::Exists($vdf)){ foreach($m in [regex]::Matches([IO.File]::ReadAllText($vdf),'"path"\s+"([^"]+)"')){ $libs.Add($m.Groups[1].Value.Replace('\\','\')) } } }catch{}; $libs.Add($steam)   # last: the library file spells the path as it is on disk
    $owned=@{}; $candidates=New-Object System.Collections.Generic.List[string]
    $clean=(ConvertTo-YumCleanProgramName $Name) -replace '[^\w\s\-\.]',''; $clean=$clean.Trim()
    $libSeen=@{}   # case-insensitive: the registry gives "c:/program files (x86)/steam", the library file "C:\Program Files (x86)\Steam"
    foreach($l in @($libs)){ try{ $key=([IO.Path]::GetFullPath($l)).TrimEnd('\').ToLowerInvariant() }catch{ continue }; if($libSeen.ContainsKey($key)){ continue }; $libSeen[$key]=$true
        try{
            $apps=Join-Path $l 'steamapps'; if(-not [IO.Directory]::Exists($apps)){ continue }
            foreach($acf in [IO.Directory]::GetFiles($apps,'appmanifest_*.acf')){
                $txt=''; try{ $txt=[IO.File]::ReadAllText($acf) }catch{ continue }
                if($txt -match '"installdir"\s+"([^"]+)"'){ $dir=Join-Path (Join-Path $apps 'common') $Matches[1]
                    if([IO.Path]::GetFileName($acf) -eq ('appmanifest_{0}.acf' -f $AppId)){ return @{Folder=$(if([IO.Directory]::Exists($dir)){$dir}else{''});Manifest=$acf} }
                    $owned[$dir.ToLowerInvariant()]=$true }
            }
            $common=Join-Path $apps 'common'
            if($clean.Length -ge 4 -and [IO.Directory]::Exists($common)){ foreach($d in [IO.Directory]::GetDirectories($common)){ $leaf=[IO.Path]::GetFileName($d); if($leaf -eq $clean -or $leaf.StartsWith($clean+' ',[StringComparison]::OrdinalIgnoreCase) -or $leaf -eq ($clean -replace '\s','')){ $candidates.Add($d) } } }
        }catch{}
    }
    $free=@($candidates | Where-Object { -not $owned.ContainsKey($_.ToLowerInvariant()) })
    if($free.Count -eq 1){ return @{Folder=$free[0];Manifest=''} }
    return @{Folder='';Manifest=''}
}

function Get-YumLeftoverForbiddenFolders {
    # Folders leftover cleanup never removes as a whole (lower case, no trailing \).
    $up=$env:USERPROFILE
    $list=@($env:windir,$env:SystemDrive,$env:ProgramFiles,${env:ProgramFiles(x86)},$env:ProgramW6432,$env:ProgramData,$env:APPDATA,$env:LOCALAPPDATA,$up,$env:PUBLIC,$env:OneDrive,
        (Join-Path $env:LOCALAPPDATA 'Programs'),(Split-Path -Parent $up),
        (Join-Path $up 'AppData'),(Join-Path $up 'AppData\LocalLow'),(Join-Path $up 'Desktop'),(Join-Path $up 'Documents'),(Join-Path $up 'Downloads'),(Join-Path $up 'Pictures'),(Join-Path $up 'Music'),(Join-Path $up 'Videos'),(Join-Path $up 'Saved Games'))
    foreach($pf in @($env:ProgramFiles,${env:ProgramFiles(x86)})){ if($pf){ $list+=(Join-Path $pf 'Common Files'); $list+=(Join-Path $pf 'WindowsApps') } }
    foreach($k in 'Desktop','MyDocuments','MyPictures','MyMusic','MyVideos','CommonDesktopDirectory','CommonDocuments','StartMenu','CommonStartMenu','Programs','CommonPrograms'){ try{ $list+=[Environment]::GetFolderPath($k) }catch{} }
    return @($list | Where-Object { $_ } | ForEach-Object { ([string]$_).TrimEnd('\').ToLowerInvariant() } | Select-Object -Unique)
}

function Get-YumFolderDepth {
    # D:\ -> 0, D:\Games -> 1, D:\Games\Foo -> 2 (UNC: \server\share counts as the root).
    param([string]$Full)
    $root=[IO.Path]::GetPathRoot($Full); if(-not $root){ return 0 }
    $rest=$Full.Substring($root.Length).Trim('\')
    if(-not $rest){ return 0 }
    return @($rest.Split('\') | Where-Object { $_ }).Count
}

function Test-YumLeftoverFolderAllowed {
    # 5.27.8 (audit): may this folder be offered as a leftover at all?
    param([string]$Full,[string[]]$Forbidden=@(Get-YumLeftoverForbiddenFolders))
    $low=$Full.TrimEnd('\').ToLowerInvariant()
    if((Get-YumFolderDepth -Full $low) -lt 1){ return $false }                                   # a drive root or share
    if($Forbidden -contains $low){ return $false }
    foreach($p in $Forbidden){ if($p.StartsWith($low+'\')){ return $false } }                 # holds a protected folder
    $leaf=[IO.Path]::GetFileName($low)
    if($leaf -in 'steamapps','common','steamlibrary','steam','games','program files','program files (x86)','users','windows','windowsapps','xboxgames','epic games','gog games','riot games'){ return $false }
    if($low -like '*\steamapps' -or $low -like '*\steamapps\common' -or $low -like '*\steamlibrary'){ return $false }
    return $true
}

function Get-YumProgramPlaces {
    # Where a program (or one entry of it) lives, as far as Windows' list says: its install folder, its icon and its
    # uninstaller (lower case).
    param($Program)
    $get={ param([string]$N) if($Program.PSObject.Properties[$N]){ [string]$Program.$N }else{ '' } }
    $out=New-Object System.Collections.Generic.List[string]
    foreach($p in @((& $get 'InstallLocation'),((& $get 'DisplayIcon') -replace ',\s*-?\d+$',''),[string](Split-YumCommandLine -Command (& $get 'UninstallString')).File)){
        if($p -and $p.Length -gt 3){ try{ [void]$out.Add(([IO.Path]::GetFullPath([Environment]::ExpandEnvironmentVariables($p.Trim().Trim('"')))).TrimEnd('\').ToLowerInvariant()) }catch{} }
    }
    return $out.ToArray()
}

function Get-YumProgramHome {
    # The one folder a program lives in: its install folder, otherwise where its uninstaller or its icon is. '' = not known.
    param($Program)
    $places=@(Get-YumProgramPlaces -Program $Program); $win=([string]$env:windir).ToLowerInvariant()+'\'
    if($Program.PSObject.Properties['InstallLocation'] -and ([string]$Program.InstallLocation).Length -gt 3 -and $places.Count){ return $places[0] }
    foreach($p in @($places | Select-Object -Last 1)+@($places | Select-Object -First 1)){ if($p -and -not $p.StartsWith($win)){ return [IO.Path]::GetDirectoryName($p) } }
    return ''
}

function Test-YumSameProgram {
    # Is -Other the program that is being removed, or another one? 5.29.3 (Q-056): the 32-bit and the 64-bit copy of a program
    # often have the same name and the same key text. They are two programs, unless both live in the same folder (one
    # installer that wrote two entries).
    param($Program,$Other)
    $get={ param($O,[string]$N) if($null -ne $O -and $O.PSObject.Properties[$N]){ [string]$O.$N }else{ '' } }
    $a=& $get $Program 'EntryPath'; $b=& $get $Other 'EntryPath'
    if($a -and $b){
        if($a -eq $b){ return $true }
        if((& $get $Program 'Name') -ne (& $get $Other 'Name')){ return $false }
        $h=Get-YumProgramHome -Program $Program
        return [bool]($h -and $h -eq (Get-YumProgramHome -Program $Other))
    }
    return ((& $get $Program 'RegistryPath') -eq (& $get $Other 'RegistryPath') -and (& $get $Program 'Name') -eq (& $get $Other 'Name'))
}

function Get-YumOtherCopies {
    # Everything in the installed list that is not -Program itself, second copies behind one line included. Entries whose
    # program is gone are left out.
    param($Program,$Programs)
    foreach($o in @($Programs)){
        if($null -eq $o){ continue }
        if($null -eq $Program -or -not (Test-YumSameProgram -Program $Program -Other $o)){ $o }
        if($o.PSObject.Properties['Copies']){ foreach($c in @($o.Copies)){ if($null -ne $c -and [string]$c.EntryPath -ne [string]$o.EntryPath -and -not [bool]$c.Broken -and ($null -eq $Program -or -not (Test-YumSameProgram -Program $Program -Other $c))){ $c } } }
    }
}

function Find-YumProgramLeftovers {
    # What an uninstalled program left behind - strict name matches only. Returns rows
    # @{Type=Folder|Shortcut|Registry; Path; Display; SizeMB; Ticked; Note}.
    param($Program,$OtherPrograms=$null)
    $rows=New-Object System.Collections.Generic.List[object]
    $seen=@{}
    $name=ConvertTo-YumCleanProgramName ([string]$Program.Name)
    $pub=ConvertTo-YumCleanPublisher ([string]$Program.Publisher)
    $locLeaf=if([string]$Program.InstallLocation){[IO.Path]::GetFileName(([string]$Program.InstallLocation).TrimEnd('\'))}else{''}
    $names=@(@($name,$locLeaf,([string]$Program.Name)) | Where-Object { $_ -and $_.Length -ge 4 -and $script:YumUninstallNeverNames -notcontains $_.ToLowerInvariant() } | Select-Object -Unique)
    # Short or shared names (Git, Steam) are not searched by name; its registered install folder is still checked.
    if($null -eq $OtherPrograms){ $OtherPrograms=@(Get-YumInstalledPrograms) }
    # Folders still used by programs that remain installed (their install folder, uninstaller or icon lives there).
    $others=@(Get-YumOtherCopies -Program $Program -Programs $OtherPrograms)
    $used=@(Get-YumLeftoverUsedFolders -Except $Program -Programs $OtherPrograms)
    # 5.29.3 (Q-056): another copy of it is still installed (32-bit next to 64-bit): what is found by name alone may be that copy's.
    $twin=@($others | Where-Object { -not ($_.PSObject.Properties['Broken'] -and [bool]$_.Broken) -and $name -and (ConvertTo-YumCleanProgramName ([string]$_.Name)) -ieq $name }).Count -gt 0
    $twinNote='another copy of it is still installed and may use this - look first'
    $forced=($Program.PSObject.Properties['Forced'] -and [bool]$Program.Forced)
    $progRoots=@(Get-YumProgramRoots)
    $running=@(); try{ $running=@(Get-Process -ErrorAction SilentlyContinue | ForEach-Object { try{ ([string][YumRamProcActivity]::ImagePath($_.Id)).ToLowerInvariant() }catch{} } | Where-Object { $_ }) }catch{}
    $forbidden=@(Get-YumLeftoverForbiddenFolders)
    $addFolder={ param([string]$Path,[string]$Why)
        try{
            if(-not $Path -or -not [IO.Directory]::Exists($Path)){return}
            $full=([IO.Path]::GetFullPath($Path)).TrimEnd('\'); $low=$full.ToLowerInvariant()
            if($seen.ContainsKey($low)){return}
            if($forbidden -contains $low){return}
            # 5.27.8 (audit): never a drive root (an entry whose install folder is "D:\"), never a folder that holds a
            # protected one (C:\Users), never a game library or shared component root.
            if(-not (Test-YumLeftoverFolderAllowed -Full $full -Forbidden $forbidden)){return}
            if($low.StartsWith(($env:windir).ToLowerInvariant()+'\')){return}
            if($script:YumUninstallNeverNames -contains ([IO.Path]::GetFileName($full)).ToLowerInvariant()){return}
            try{ if(([IO.File]::GetAttributes($full) -band [IO.FileAttributes]::ReparsePoint) -ne 0){return} }catch{return}
            # 5.27.4: a forced removal's own install folder may sit inside another program's folder (Steam games live in
            # Steam\steamapps\common); only a program installed in it (or in a folder below it) still protects it.
            $inside=($Why -eq 'its install folder' -and $Program.PSObject.Properties['Forced'] -and [bool]$Program.Forced)
            foreach($u in $used){ if($u -eq $low -or $u.StartsWith($low+'\') -or (-not $inside -and $low.StartsWith($u+'\'))){ return } }
            foreach($r in $running){ if($r.StartsWith($low+'\')){ return } }
            $seen[$low]=$true
            # AppData folders hold its settings and sometimes your own files (templates, saves): listed, not ticked.
            $userData=($low.StartsWith(([string]$env:APPDATA).ToLowerInvariant()+'\') -or $low.StartsWith(([string]$env:LOCALAPPDATA).ToLowerInvariant()+'\') -or $low.StartsWith((Join-Path $env:USERPROFILE 'AppData\LocalLow').ToLowerInvariant()+'\')) -and $Why -ne 'its install folder' -and -not $low.StartsWith((Join-Path $env:LOCALAPPDATA 'Programs').ToLowerInvariant()+'\')
            # 5.27.8 (audit): a folder right at the top of a drive (D:\Games) may hold more than this program: listed, not ticked.
            $topLevel=(Get-YumFolderDepth -Full $full) -lt 2
            $st=Get-YumFolderStats -Path $full -MaxFiles 200000
            # 5.29.3 (Q-057): a game or program outside Program Files (D:\Games\Name), or in a Steam library: its uninstaller is
            # done, so what is still in its folder was mostly put there later - saves, mods, settings. Only an empty one is ticked.
            $kept=($Why -eq 'its install folder' -and -not $forced -and ($st.Files -gt 0 -or $st.Unread) -and (-not @($progRoots | Where-Object { $low.StartsWith($_) }).Count -or $low -like '*\steamapps\common\*'))
            $shared=($twin -and $Why -ne 'its install folder')
            [void]$rows.Add([pscustomobject]@{Type='Folder';Path=$full;Display=$full;SizeMB=$st.SizeMB;Files=$st.Files;Unread=$st.Unread;Ticked=(-not $userData -and -not $topLevel -and -not $kept -and -not $shared);Note=$(if($shared){$twinNote}elseif($kept){'what is left in its folder may be your saves, mods or settings - look first'}elseif($userData){'its settings and data - may include your own files; tick if you are sure'}elseif($topLevel){'a folder at the top of a drive - check it holds only this program before ticking'}else{$Why})})
        }catch{}
    }
    if([string]$Program.Kind -ne 'Store' -and [string]$Program.InstallLocation){ & $addFolder ([string]$Program.InstallLocation) 'its install folder' }
    # 5.27.4: a Steam game whose entry names no folder (Call of Duty) - find it in the Steam libraries.
    elseif([string]$Program.KeyName -match '^Steam App (\d+)$'){ try{ $sg=Find-YumSteamGameFolder -AppId $Matches[1] -Name ([string]$Program.Name); if($sg.Folder){ & $addFolder ([string]$sg.Folder) 'its install folder' }; if($sg.Manifest -and [IO.File]::Exists($sg.Manifest)){ [void]$rows.Add([pscustomobject]@{Type='Shortcut';Path=$sg.Manifest;Display=$sg.Manifest;SizeMB=0;Ticked=$true;Note='Steam''s record of the game'}) } }catch{} }
    # 5.27.4: a Steam game also has Steam's record of it (appmanifest_<id>.acf) in the library's steamapps folder.
    try{ if([string]$Program.KeyName -match '^Steam App (\d+)$' -and [string]$Program.InstallLocation -match '(?i)^(.+\\steamapps)\\common\\'){ $acf=Join-Path $Matches[1] ('appmanifest_{0}.acf' -f ([string]$Program.KeyName -replace '\D','')); if([IO.File]::Exists($acf)){ [void]$rows.Add([pscustomobject]@{Type='Shortcut';Path=$acf;Display=$acf;SizeMB=0;Ticked=$true;Note='Steam''s record of the game'}) } } }catch{}
    $roots=@($env:ProgramFiles,${env:ProgramFiles(x86)},$env:ProgramData,$env:APPDATA,$env:LOCALAPPDATA,(Join-Path $env:LOCALAPPDATA 'Programs'),(Join-Path $env:USERPROFILE 'AppData\LocalLow')) | Where-Object { $_ } | Select-Object -Unique
    foreach($root in $roots){
        foreach($n in $names){
            & $addFolder (Join-Path $root $n) 'named after it'
            if($pub -and $pub.Length -ge 3 -and $script:YumUninstallNeverNames -notcontains $pub.ToLowerInvariant()){ & $addFolder (Join-Path (Join-Path $root $pub) $n) 'its publisher''s folder for it' }
        }
    }
    # Start menu folders / shortcuts and desktop shortcuts that point into its install folder or carry its name.
    $loc=([string]$Program.InstallLocation).TrimEnd('\').ToLowerInvariant()
    $shell=$null; try{ $shell=New-Object -ComObject WScript.Shell }catch{}
    $menus=@((Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'),(Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'),[Environment]::GetFolderPath('Desktop'),[Environment]::GetFolderPath('CommonDesktopDirectory')) | Where-Object { $_ -and [IO.Directory]::Exists($_) }
    foreach($m in $menus){
        foreach($n in $names){ $d=Join-Path $m $n; if([IO.Directory]::Exists($d)){ & $addFolder $d 'its Start menu folder' } }
        try{
            foreach($lnk in [IO.Directory]::GetFiles($m,'*.lnk',[IO.SearchOption]::AllDirectories)){
                try{
                    if($seen.ContainsKey($lnk.ToLowerInvariant())){continue}
                    $target=''; if($null -ne $shell){ $target=[string]$shell.CreateShortcut($lnk).TargetPath }
                    $base=[IO.Path]::GetFileNameWithoutExtension($lnk)
                    $byTarget=($loc.Length -gt 3 -and $target -and $target.ToLowerInvariant().StartsWith($loc+'\'))
                    $byName=(@($names | Where-Object { $base -ieq $_ }).Count -gt 0) -and ($target -and -not [IO.File]::Exists($target))
                    if($byTarget -or $byName){ $seen[$lnk.ToLowerInvariant()]=$true; [void]$rows.Add([pscustomobject]@{Type='Shortcut';Path=$lnk;Display=$lnk;SizeMB=0;Ticked=$true;Note='a shortcut to it'}) }
                }catch{}
            }
        }catch{}
    }
    # Registry: Software\<name> and Software\<publisher>\<name> (this account and all users), and a stale uninstall entry.
    $keys=New-Object System.Collections.Generic.List[string]
    foreach($n in $names){
        foreach($h in 'HKCU','HKLM'){
            foreach($sw in 'SOFTWARE','SOFTWARE\WOW6432Node'){
                if($h -eq 'HKCU' -and $sw -ne 'SOFTWARE'){continue}
                [void]$keys.Add(('{0}\{1}\{2}' -f $h,$sw,$n))
                if($pub -and $pub.Length -ge 3 -and $script:YumUninstallNeverNames -notcontains $pub.ToLowerInvariant()){ [void]$keys.Add(('{0}\{1}\{2}\{3}' -f $h,$sw,$pub,$n)) }
            }
        }
    }
    foreach($k in @($keys | Select-Object -Unique)){
        try{ if(Test-Path -LiteralPath ('Registry::'+$k.Replace('HKCU\','HKEY_CURRENT_USER\').Replace('HKLM\','HKEY_LOCAL_MACHINE\'))){ [void]$rows.Add([pscustomobject]@{Type='Registry';Path=$k;Display=$k;SizeMB=0;Ticked=(-not $twin);Note=$(if($twin){$twinNote}else{'its settings in the registry'})}) } }catch{}
    }
    # Its entries in the installed-programs list that are still there (5.18.0: also the second copy many installers
    # write, and entries whose program Windows Installer already removed - those are safe to remove and ticked).
    if([string]$Program.Kind -ne 'Store'){
        $gone=(-not (Test-YumProgramStillInstalled -Program $Program)) -or ($Program.PSObject.Properties['Broken'] -and [bool]$Program.Broken) -or ($Program.PSObject.Properties['Forced'] -and [bool]$Program.Forced)
        $entries=@(@($(if($Program.PSObject.Properties['EntryPath'] -and $Program.EntryPath){[string]$Program.EntryPath}else{[string]$Program.RegistryPath}))+@($(if($Program.PSObject.Properties['OtherEntries']){$Program.OtherEntries}else{@()})) | Where-Object { $_ } | Select-Object -Unique)
        foreach($e in $entries){
            if(@($others | Where-Object { $_.PSObject.Properties['EntryPath'] -and [string]$_.EntryPath -eq $e -and -not ($_.PSObject.Properties['Broken'] -and [bool]$_.Broken) }).Count){ continue }   # 5.29.3 (Q-056): the entry of a copy that is still installed
            try{
                if(-not (Test-Path -LiteralPath ('Registry::'+$e.Replace('HKCU\','HKEY_CURRENT_USER\').Replace('HKLM\','HKEY_LOCAL_MACHINE\')))){ continue }
                [void]$rows.Add([pscustomobject]@{Type='Registry';Path=$e;Display=($e+'  (its entry in the installed-programs list)');SizeMB=0;Ticked=$gone
                    Note=$(if($Program.PSObject.Properties['Forced'] -and [bool]$Program.Forced){'its entry in the installed-programs list (backed up first)'}elseif($gone){'its entry in the installed-programs list - the program itself is gone'}else{'still listed as installed - tick only if its uninstaller finished'})})
            }catch{}
        }
    }
    # 5.27.3 (user: "show additional deleted files like IObit Uninstaller"): also its scheduled tasks and start-with-
    # Windows entries - only ones that start a file inside its install folder, or carry its name and start a file that
    # no longer exists.
    $isMine={ param([string]$File,[string]$Label)
        if(-not $File){ return $false }
        if($loc.Length -gt 3 -and $File.ToLowerInvariant().StartsWith($loc+'\')){ return $true }
        return ((@($names | Where-Object { $Label -like ('*'+$_+'*') }).Count -gt 0) -and (Test-YumLocalFileMissing -Path $File))
    }
    foreach($t in @(Get-YumTaskLaunches)){ if(& $isMine $t.File $t.Name){ [void]$rows.Add((New-YumTaskLeftoverRow -Task $t -Note 'a scheduled task that starts it')) } }
    foreach($r in @(Get-YumRunEntries)){ if(& $isMine $r.File $r.Value){ [void]$rows.Add((New-YumRunLeftoverRow -Entry $r -Note 'starts it with Windows')) } }
    Set-YumLeftoverAutoFlags -Rows $rows.ToArray()
    return $rows.ToArray()
}

$script:YumPersonalFileStrong=@('.sav','.save','.savegame','.sl2','.ess','.doc','.docx','.xls','.xlsx','.ppt','.pptx','.odt','.ods','.psd','.kdbx','.pst','.ost')
$script:YumPersonalFileWeak=@('.txt','.rtf','.csv','.pdf','.mp4','.mov','.jpg','.jpeg','.heic','.raw','.wav','.mp3','.flac','.zip','.7z','.rar')
function Get-YumFolderPersonalHint {
    # 5.28.4 (GitHub #21): may a program folder hold the user's own things? 'Strong': saves, office documents, password
    # databases, mail, or a Saves / Screenshots / Mods folder. 'Weak': pictures, video, music, text, archives, a Profiles /
    # Backups folder, or more than 4000 entries (too many to judge). '' = nothing like that. Unreadable = 'Strong'.
    param([string]$Path)
    try{
        if(-not [IO.Directory]::Exists($Path)){ return '' }
        $n=0; $weak=$false
        foreach($f in [IO.Directory]::EnumerateFileSystemEntries($Path,'*',[IO.SearchOption]::AllDirectories)){
            $n++; if($n -gt 4000){ return 'Weak' }
            $leaf=[IO.Path]::GetFileName($f)
            if([IO.Directory]::Exists($f)){
                if($leaf -match '^(saves?|savegames?|saved ?games|my documents|screenshots|mods)$'){ return 'Strong' }
                if($leaf -match '^(saved|profiles?|userdata|user data|documents|backups?)$'){ $weak=$true }
                continue
            }
            $ext=[IO.Path]::GetExtension($f).ToLowerInvariant()
            if($script:YumPersonalFileStrong -contains $ext){ return 'Strong' }
            if($script:YumPersonalFileWeak -contains $ext -and $leaf -notmatch '^(readme|license|licence|eula|changelog|changes|notice|copying|third.?party|credits|history|version)'){ $weak=$true }
        }
        return $(if($weak){'Weak'}else{''})
    }catch{ return 'Strong' }
}

function Get-YumProgramRoots {
    # The folders programs are installed in by default (lower case, with a trailing \).
    return @(@($env:ProgramFiles,${env:ProgramFiles(x86)},$env:ProgramW6432,(Join-Path $env:LOCALAPPDATA 'Programs')) | Where-Object { $_ } | ForEach-Object { ([string]$_).TrimEnd('\').ToLowerInvariant()+'\' } | Select-Object -Unique)
}

function Set-YumLeftoverAutoFlags {
    # 5.28.4 (GitHub #21): which leftovers "Also remove the safe leftovers" removes without a second question. Only what
    # is clearly this program's and holds nothing personal: its install folder (or a folder named after it) inside
    # Program Files or AppData\Local\Programs, its Start menu folder and shortcuts, its scheduled tasks and start-with-
    # Windows entries, and its entry in the installed-programs list. Settings folders (AppData, ProgramData), registry
    # settings, top-of-drive and shared folders, and folders with saves or documents always stay for review.
    param($Rows)
    $progRoots=@(Get-YumProgramRoots)
    $menuRoots=@(@((Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'),(Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs')) | ForEach-Object { ([string]$_).TrimEnd('\').ToLowerInvariant()+'\' })
    foreach($r in @($Rows)){
        $auto=$false
        try{
            $low=([string]$r.Path).ToLowerInvariant()
            if([string]$r.Type -eq 'Folder'){
                $inProg=@($progRoots | Where-Object { $low.StartsWith($_) }).Count -gt 0
                $inMenu=@($menuRoots | Where-Object { $low.StartsWith($_) }).Count -gt 0
                $hint=''; if($inProg -or $inMenu -or [bool]$r.Ticked){ $hint=Get-YumFolderPersonalHint -Path ([string]$r.Path) }
                if($hint -eq 'Strong'){
                    # Saves or documents inside: not ticked, never removed without a look (5.29.3: outside Program Files too).
                    $r.Ticked=$false; if([string]$r.Note -notmatch 'look first'){ $r.Note=([string]$r.Note+' - it holds saves, mods or documents that may be yours: look first') }
                }
                $auto=[bool]$r.Ticked -and ($inProg -or $inMenu) -and -not $hint
            }
            elseif([string]$r.Type -eq 'Shortcut'){ $auto=[bool]$r.Ticked -and $low.EndsWith('.lnk') }
            elseif([string]$r.Type -in 'Task','Startup'){ $auto=[bool]$r.Ticked }
            elseif([string]$r.Type -eq 'Registry'){ $auto=[bool]$r.Ticked -and ([string]$r.Display -like '*(its entry in the installed-programs list)*') }
        }catch{ $auto=$false }
        $r | Add-Member -NotePropertyName Auto -NotePropertyValue $auto -Force
    }
}

function Add-YumLeftoverRowText {
    # Display text for leftover rows (Uninstaller panel and Disk cleanup's leftover window): ShortPath, Line2, Kind.
    param($Rows)
    foreach($r in @($Rows)){
        $short=[string]$r.Path; foreach($pair in @(@($env:LOCALAPPDATA,'%LOCALAPPDATA%'),@($env:APPDATA,'%APPDATA%'),@($env:ProgramData,'%ProgramData%'),@($env:USERPROFILE,'%USERPROFILE%'))){ if($pair[0] -and $short.StartsWith($pair[0],[StringComparison]::OrdinalIgnoreCase)){ $short=$pair[1]+$short.Substring($pair[0].Length); break } }
        if([string]$r.Type -in 'Task','Startup'){ $short=[string]$r.Display }
        $kind=switch([string]$r.Type){'Folder'{'Folder'};'Shortcut'{'Shortcut'};'Task'{'Scheduled task'};'Startup'{'Start-with-Windows entry'};default{'Registry'}}
        # 5.27.3: how much is inside a folder (IObit lists every file; YUMRAM shows the count and size per folder).
        $files=if($r.PSObject.Properties['Unread'] -and [bool]$r.Unread){'could not be read in full, '}elseif($r.PSObject.Properties['Files'] -and [int]$r.Files -gt 0){'{0:N0} files, ' -f [int]$r.Files}elseif([string]$r.Type -eq 'Folder' -and [double]$r.SizeMB -le 0){'empty, '}else{''}
        $size=if([double]$r.SizeMB -gt 0){'{0:N1} MB' -f [double]$r.SizeMB}else{''}
        $inner=('{0}{1}' -f $files,$size).Trim(' ',',')
        $r | Add-Member -NotePropertyName ShortPath -NotePropertyValue $short -Force
        $r | Add-Member -NotePropertyName Kind -NotePropertyValue $kind -Force
        $r | Add-Member -NotePropertyName SizeText -NotePropertyValue $(if([double]$r.SizeMB -gt 0){'{0:N1} MB' -f [double]$r.SizeMB}else{''}) -Force
        $r | Add-Member -NotePropertyName Line2 -NotePropertyValue ('{0}{1} - {2}' -f $kind,$(if($inner){' ('+$inner+')'}else{''}),$r.Note) -Force
    }
}

if(-not ('YumRamLongPath' -as [type])){
    if(-not (Get-Command Add-YumCompiledType -ErrorAction SilentlyContinue)){ . (Join-Path $PSScriptRoot 'TypeCache.ps1') }
    Add-YumCompiledType -TypeName 'YumRamLongPath' -Source @"
using System; using System.Text; using System.Runtime.InteropServices;
public static class YumRamLongPath {
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode)] static extern uint GetLongPathNameW(string s, StringBuilder b, uint n);
    public static string Get(string p) { StringBuilder b = new StringBuilder(1024); uint r = GetLongPathNameW(p, b, 1024); return (r > 0 && r < 1024) ? b.ToString() : null; }
}
"@
}
function Get-YumLongPath {
    # C:\Users\RUNNER~1\x -> C:\Users\runneradmin\x. Works for paths that no longer exist too (the part that exists is
    # expanded, the rest kept). Returns the full path unchanged when there is no short name in it.
    param([string]$Path)
    if(-not $Path){ return '' }
    $full=$Path; try{ $full=[IO.Path]::GetFullPath($Path) }catch{ return $Path }
    if($full -notmatch '~'){ return $full }
    $head=$full.TrimEnd('\'); $tail=''
    while($head -and $head.Length -gt 3){
        $l=$null; try{ $l=[YumRamLongPath]::Get($head) }catch{}
        if($l){ return $(if($tail){ Join-Path $l $tail }else{ $l }) }
        $leaf=[IO.Path]::GetFileName($head); $tail=$(if($tail){ Join-Path $leaf $tail }else{ $leaf }); $head=[IO.Path]::GetDirectoryName($head)
    }
    return $full
}

function Get-YumLeftoverRecheckProblem {
    # 5.28.4 (GitHub #21): checks one leftover again right before it is removed (time passes between the scan and the
    # click). Returns '' when it is still safe, otherwise why it is skipped. -Used: folders installed programs use;
    # -Running: paths of running programs (both lower case).
    param($Item,[string[]]$Used=@(),[string[]]$Running=@(),[string[]]$Forbidden=@(Get-YumLeftoverForbiddenFolders))
    $type=[string]$Item.Type; $path=[string]$Item.Path
    # The same spelling on both sides: 8.3 short names (C:\Users\RUNNER~1) become long names.
    $norm={ param([string]$P) (Get-YumLongPath $P).TrimEnd('\').ToLowerInvariant() }
    $Used=@($Used | Where-Object { $_ } | ForEach-Object { & $norm $_ }); $Running=@($Running | Where-Object { $_ } | ForEach-Object { & $norm $_ })
    if($type -in 'Folder','Shortcut'){
        $isDir=($type -eq 'Folder')
        if(-not $(if($isDir){[IO.Directory]::Exists($path)}else{[IO.File]::Exists($path)})){ return '' }   # gone: reported as already gone
        try{ if(([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint) -ne 0){ return 'skipped: it became a link to another place since the scan' } }catch{ return 'skipped: it can no longer be read' }
        if($isDir){
            $full=''; try{ $full=(Get-YumLongPath ([IO.Path]::GetFullPath($path))).TrimEnd('\') }catch{ return 'skipped: not a valid folder any more' }
            $low=$full.ToLowerInvariant()
            if(-not (Test-YumLeftoverFolderAllowed -Full $full -Forbidden $Forbidden)){ return 'skipped: a protected or shared folder' }
            if($low.StartsWith(([string]$env:windir).ToLowerInvariant()+'\')){ return 'skipped: a Windows folder' }
            foreach($u in @($Used)){ if($u -eq $low -or $u.StartsWith($low+'\')){ return 'skipped: an installed program uses it now' } }
            $run=@($Running | Where-Object { $_.StartsWith($low+'\') } | ForEach-Object { [IO.Path]::GetFileName($_) } | Select-Object -Unique)
            if($run.Count){ return ('skipped: {0} is running from it' -f ($run -join ', ')) }
        }
    }
    return ''
}

function Get-YumLeftoverUsedFolders {
    # Folders that installed programs (other than -Except) use: install folders, uninstallers, icons (lower case).
    param($Except=$null,$Programs=$null)
    if($null -eq $Programs){ $Programs=@(Get-YumInstalledPrograms) }
    $used=New-Object System.Collections.Generic.List[string]
    foreach($o in @(Get-YumOtherCopies -Program $Except -Programs $Programs)){   # 5.29.3 (Q-056): a second copy counts too
        foreach($p in @(Get-YumProgramPlaces -Program $o)){ [void]$used.Add($p) }
    }
    return $used.ToArray()
}

#------------------------------------------------------------------ 5.27.3: leftovers of programs removed earlier
# Like IObit Uninstaller's leftover scan: what programs uninstalled long ago (with or without YUMRAM) left behind.
# Safety first - something is only listed when nothing still installed, running, or registered uses it:
#  - its name does not match any installed program or publisher, no installed program, service, driver, scheduled
#    task, start-with-Windows entry or running process points into it, and it is not a Windows or shared folder;
#  - program folders (Program Files) are listed when they have not changed for 30 days and ticked only when they are
#    empty (5.29.3, Q-055: plug-ins for another program hold no .exe either); settings folders (AppData, ProgramData) are only listed when unchanged for 180 days and never ticked;
#  - shortcuts, scheduled tasks and start-with-Windows entries are listed only when the file they start is gone.
# Removal is the same as after an uninstall: Recycle Bin, and a backup of every registry entry and task.
$script:YumOrphanNeverPrefixes=@('microsoft','windows','msbuild','reference assemblies','dotnet','modifiablewindowsapps','internet explorer','uninstall information','package cache','packages','regid.','ssh','crashdumps','d3dscache','connecteddevicesplatform','comms','placeholdertilelogofolder','publishers','virtualstore','isolatedstorage','squirreltemp','pip','npm-cache','fontconfig','history','inetcache','elevateddiagnostics','assembly','deliveryoptimization','usoshared','usoprivate','ssh','gamedvr','peernetworking','backup','identities','media player','yumram','nuget','nvidia','amd','intel','realtek','dell','hp','lenovo','asus','packageinstaller','winget','mozilla','google','adobe','apple','oracle','java','python','node','git','steam','epic','riot','valve','discord','spotify','zoom','teams','onedrive','skype','office','edge','chrome','opera','brave','vivaldi','firefox','common files','common','installshield','softwaredistribution','diagnostics','desktop.ini','temp','tmp','cache','logs','log','programs','start menu','default','public','all users')
function ConvertTo-YumNameKey { param([string]$Text) return (([string]$Text).ToLowerInvariant() -replace '[^a-z0-9]','') }
function Test-YumLocalFileMissing {
    # True only for a full path on a fixed local drive whose file is really gone (never for a USB stick or network
    # drive that is just not plugged in, and never for system programs like rundll32 that start something else).
    param([string]$Path)
    try{
        $p=[Environment]::ExpandEnvironmentVariables(([string]$Path).Trim().Trim('"'))
        if($p -notmatch '^[A-Za-z]:\\'){ return $false }
        if($p -match '(?i)\\(rundll32|cmd|powershell|pwsh|wscript|cscript|mshta|msiexec|explorer|conhost|regsvr32)\.exe$'){ return $false }
        $root=[IO.Path]::GetPathRoot($p); $d=New-Object IO.DriveInfo($root)
        if($d.DriveType -ne [IO.DriveType]::Fixed -or -not $d.IsReady){ return $false }   # type first: an offline network drive never stalls (5.28.8)
        return (-not [IO.File]::Exists($p) -and -not [IO.Directory]::Exists($p))
    }catch{ return $false }
}
function Get-YumFolderStats {
    # Size, file count, whether it holds programs (.exe), and when anything in it last changed - one pass.
    param([string]$Path,[int]$MaxFiles=20000)
    # Unread = a folder in it could not be opened, so the numbers are not all of it.
    $s=[int64]0;$n=0;$exe=0;$unread=$false;$newest=[datetime]::MinValue
    try{ $newest=[IO.Directory]::GetLastWriteTime($Path) }catch{}
    try{
        foreach($f in [IO.Directory]::EnumerateFiles($Path,'*',[IO.SearchOption]::AllDirectories)){
            try{ $fi=New-Object IO.FileInfo($f); $s+=$fi.Length; if($fi.LastWriteTime -gt $newest){ $newest=$fi.LastWriteTime }; if($fi.Extension -ieq '.exe'){ $exe++ } }catch{}
            if(++$n -ge $MaxFiles){ break }
        }
    }catch{ $unread=$true }
    return [pscustomobject]@{SizeMB=[math]::Round($s/1MB,1);Files=$n;Exe=$exe;Newest=$newest;Capped=($n -ge $MaxFiles);Unread=$unread}
}
function Get-YumTaskLaunches {
    # Scheduled tasks outside \Microsoft\ and the file each one starts.
    $out=New-Object System.Collections.Generic.List[object]
    try{
        foreach($t in @(Get-ScheduledTask -ErrorAction Stop | Where-Object { [string]$_.TaskPath -notlike '\Microsoft\*' })){
            foreach($a in @($t.Actions)){
                try{ $exe=[string]$a.Execute; if(-not $exe){continue}; [void]$out.Add([pscustomobject]@{Name=[string]$t.TaskName;TaskPath=[string]$t.TaskPath;File=[Environment]::ExpandEnvironmentVariables($exe.Trim('"'))}) }catch{}
            }
        }
    }catch{}
    return $out.ToArray()
}
function Get-YumRunEntries {
    # Start-with-Windows entries (Run keys of this account and all users) and the file each one starts.
    $out=New-Object System.Collections.Generic.List[object]
    foreach($k in 'HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Run','HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Run','HKLM\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'){
        try{
            $item=Get-Item -LiteralPath ('Registry::'+$k.Replace('HKCU\','HKEY_CURRENT_USER\').Replace('HKLM\','HKEY_LOCAL_MACHINE\')) -ErrorAction Stop
            foreach($v in @($item.GetValueNames() | Where-Object { $_ })){
                $cmd=[string]$item.GetValue($v); if(-not $cmd){continue}
                [void]$out.Add([pscustomobject]@{Key=$k;Value=[string]$v;Command=$cmd;File=[Environment]::ExpandEnvironmentVariables([string](Split-YumCommandLine -Command $cmd).File)})
            }
        }catch{}
    }
    return $out.ToArray()
}
function New-YumTaskLeftoverRow { param($Task,[string]$Note) return [pscustomobject]@{Type='Task';Path=($Task.TaskPath+$Task.Name);Display=('Scheduled task: '+$Task.Name);SizeMB=0;Ticked=$true;Note=$Note;TaskPath=$Task.TaskPath;TaskName=$Task.Name} }
function New-YumRunLeftoverRow { param($Entry,[string]$Note) return [pscustomobject]@{Type='Startup';Path=($Entry.Key+'\'+$Entry.Value);Display=('Starts with Windows: '+$Entry.Value);SizeMB=0;Ticked=$true;Note=$Note;Key=$Entry.Key;Value=$Entry.Value} }

function Get-YumRegisteredParts {
    # Files Windows has registered as parts of programs (COM parts such as right-click menus, codecs and plug-ins, App Paths)
    # and the folders in PATH: something may still load them although no installed program owns the folder (5.29.3, Q-055).
    $out=New-Object System.Collections.Generic.HashSet[string]
    foreach($hive in 'LocalMachine','CurrentUser'){ foreach($view in 'Registry64','Registry32'){
        $base=$null
        try{
            $base=[Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]$hive,[Microsoft.Win32.RegistryView]$view)
            $ids=$base.OpenSubKey('SOFTWARE\Classes\CLSID')
            if($null -ne $ids){ try{ foreach($id in $ids.GetSubKeyNames()){ foreach($n in 'InprocServer32','LocalServer32'){
                $k=$null; try{ $k=$ids.OpenSubKey($id+'\'+$n); if($null -ne $k){ $v=[string]$k.GetValue(''); if($v.Length -gt 3){ [void]$out.Add($(if($n -eq 'LocalServer32'){[string](Split-YumCommandLine -Command $v).File}else{$v.Trim('"')})) } } }catch{}finally{ if($null -ne $k){ $k.Dispose() } }
            } } }finally{ $ids.Dispose() } }
            $apps=$base.OpenSubKey('SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths')
            if($null -ne $apps){ try{ foreach($id in $apps.GetSubKeyNames()){ $k=$null; try{ $k=$apps.OpenSubKey($id); $v=[string]$k.GetValue(''); if($v.Length -gt 3){ [void]$out.Add($v.Trim('"')) } }catch{}finally{ if($null -ne $k){ $k.Dispose() } } } }finally{ $apps.Dispose() } }
        }catch{}finally{ if($null -ne $base){ $base.Dispose() } }
    } }
    foreach($t in 'Machine','User'){ foreach($p in ([string][Environment]::GetEnvironmentVariable('PATH',$t)).Split(';')){ if($p.Trim().Length -gt 3){ [void]$out.Add($p.Trim().Trim('"')) } } }
    return @($out)
}
function Find-YumOrphanLeftovers {
    # Returns the same rows as Find-YumProgramLeftovers, plus Program (who left it, when known).
    # -Roots / -MenuFolders / -NoSystem / -Registered: for tests (other folders; skip services, tasks, startup entries and
    # registered parts; these registered parts instead).
    # -Progress (synchronized hashtable): Current / Done / Total for the page's progress strip.
    param($Programs=$null,[int]$MaxSeconds=90,$Roots=$null,$MenuFolders=$null,[switch]$NoSystem,[hashtable]$Progress,[string[]]$Registered=@())
    $sw=[Diagnostics.Stopwatch]::StartNew()
    $step={ param([string]$Text,[int]$Done) if($null -ne $Progress){ $Progress.Current=$Text; $Progress.Done=$Done } }
    if($null -ne $Progress){ $Progress.Total=10 }
    & $step 'what is still installed, running or starting with Windows' 0
    if($null -eq $Programs){ $Programs=@(Get-YumInstalledPrograms) }
    $rows=New-Object System.Collections.Generic.List[object]
    # What is still in use: install folders, uninstallers, icons, services, drivers, tasks, startup entries, processes.
    $used=New-Object System.Collections.Generic.List[string]
    $addUsed={ param([string]$P) try{ $p=[Environment]::ExpandEnvironmentVariables(([string]$P).Trim().Trim('"')); if($p.Length -gt 3 -and $p -match '^[A-Za-z]:\\'){ $full=([IO.Path]::GetFullPath($p)).TrimEnd('\').ToLowerInvariant(); [void]$used.Add($full) } }catch{} }
    $keys=New-Object System.Collections.Generic.HashSet[string]
    foreach($c in @(Get-YumOtherCopies -Program $null -Programs $Programs)){ foreach($p in @(Get-YumProgramPlaces -Program $c)){ & $addUsed $p } }   # 5.29.3 (Q-056): second copies too
    foreach($o in @($Programs)){
        foreach($p in @([string]$o.InstallLocation,([string]$o.DisplayIcon -replace ',\s*-?\d+$',''),[string](Split-YumCommandLine -Command ([string]$o.UninstallString)).File)){ & $addUsed $p }
        foreach($n in @([string]$o.Name,(ConvertTo-YumCleanProgramName ([string]$o.Name)),(ConvertTo-YumCleanPublisher ([string]$o.Publisher)))){ $k=ConvertTo-YumNameKey $n; if($k.Length -ge 4){ [void]$keys.Add($k) } }
    }
    $tasks=@(); $runs=@()
    if(-not $NoSystem){
        try{ foreach($s in @(Get-CimInstance Win32_Service -ErrorAction Stop)){ & $addUsed ([string](Split-YumCommandLine -Command ([string]$s.PathName)).File) } }catch{}
        try{ foreach($s in @(Get-CimInstance Win32_SystemDriver -ErrorAction Stop)){ & $addUsed ([string]$s.PathName -replace '^\\\?\?\\','') } }catch{}
        $tasks=@(Get-YumTaskLaunches); $runs=@(Get-YumRunEntries)
        $Registered=@(Get-YumRegisteredParts)
    }
    foreach($p in @($Registered)){ & $addUsed $p }
    foreach($t in $tasks){ & $addUsed $t.File }; foreach($r in $runs){ & $addUsed $r.File }
    try{ foreach($pr in @(Get-Process -ErrorAction SilentlyContinue)){ try{ & $addUsed ([string][YumRamProcActivity]::ImagePath($pr.Id)) }catch{} } }catch{}
    # Programs YUMRAM uninstalled before (uninstall-history.txt): a folder with that name is surely theirs.
    # 5.28.6 (GitHub #37): with the time of the newest uninstall, so a folder that changed after it (the program came
    # back) is no longer treated as "left by a program that was uninstalled".
    $removed=@{}
    try{ $h=Join-Path ([string]$script:Yum.ConfigDirectory) 'uninstall-history.txt'; if([IO.File]::Exists($h)){ foreach($line in [IO.File]::ReadAllLines($h)){ $parts=$line -split "`t"; if($parts.Count -ge 2){ $nm=ConvertTo-YumCleanProgramName $parts[1]; $k=ConvertTo-YumNameKey $nm; if($k.Length -ge 4){
        # Written with Get-Date -Format, so the time separator follows the PC's language: invariant first, then local.
        $when=[datetime]::MinValue; $ds=([string]$parts[0]).Trim()
        try{ $when=[datetime]::ParseExact($ds,'yyyy-MM-dd HH:mm',[Globalization.CultureInfo]::InvariantCulture) }catch{ try{ $when=[datetime]::ParseExact($ds,'yyyy-MM-dd HH:mm',[Globalization.CultureInfo]::CurrentCulture) }catch{} }
        if(-not $removed.ContainsKey($k) -or $when -gt $removed[$k].When){ $removed[$k]=[pscustomobject]@{Name=$nm;When=$when} } } } } } }catch{}
    $isNever={ param([string]$Leaf) $l=$Leaf.ToLowerInvariant(); if($l.StartsWith('.') -or $l.StartsWith('{')){ return $true }; if($script:YumUninstallNeverNames -contains $l){ return $true }; foreach($pre in $script:YumOrphanNeverPrefixes){ if($l.StartsWith($pre)){ return $true } }; return $false }
    $matchesInstalled={ param([string]$Leaf) $k=ConvertTo-YumNameKey $Leaf; if($k.Length -lt 3){ return $true }; foreach($i in $keys){ if($i.Contains($k) -or ($k.Length -ge 5 -and $k.Contains($i))){ return $true } }; return $false }
    $inUse={ param([string]$Low) foreach($u in $used){ if($u -eq $Low -or $u.StartsWith($Low+'\') -or $Low.StartsWith($u+'\')){ return $true } }; return $false }
    $now=Get-Date
    $scanRoots=@(
        @{P=$env:ProgramFiles;Kind='Program'},@{P=${env:ProgramFiles(x86)};Kind='Program'},@{P=(Join-Path $env:LOCALAPPDATA 'Programs');Kind='Program'},
        @{P=$env:ProgramData;Kind='Data'},@{P=$env:APPDATA;Kind='Data'},@{P=$env:LOCALAPPDATA;Kind='Data'},@{P=(Join-Path $env:USERPROFILE 'AppData\LocalLow');Kind='Data'}
    ) | Where-Object { $_.P -and [IO.Directory]::Exists($_.P) }
    if($null -ne $Roots){ $scanRoots=@($Roots) }
    $seenRoot=@{}
    if($null -ne $Progress){ $Progress.Total=@($scanRoots).Count+2 }
    $ri=0
    foreach($r in $scanRoots){
        $ri++; & $step ('folders in '+[string]$r.P) $ri
        $rl=([string]$r.P).TrimEnd('\').ToLowerInvariant(); if($seenRoot.ContainsKey($rl)){continue}; $seenRoot[$rl]=$true
        $dirs=@(); try{ $dirs=@([IO.Directory]::GetDirectories($r.P)) }catch{}
        foreach($d in $dirs){
            if($sw.Elapsed.TotalSeconds -gt $MaxSeconds){ break }
            try{
                # 5.27.6: GetFullPath on both sides - it expands 8.3 short names (C:\Users\RUNNER~1), which the
                # in-use list gets, so a folder an installed program uses was listed when the root was a short path.
                $leaf=[IO.Path]::GetFileName($d); $low=([IO.Path]::GetFullPath($d)).TrimEnd('\').ToLowerInvariant()
                if($low -eq (Join-Path $env:LOCALAPPDATA 'Programs').ToLowerInvariant()){ continue }
                if(& $isNever $leaf){ continue }
                if(([IO.File]::GetAttributes($d) -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::System)) -ne 0){ continue }
                # 5.28.6 (GitHub #37): a name in the uninstall history no longer skips the installed-program check: a
                # program that was reinstalled is installed again, so its folders are its live files, never leftovers.
                $key=ConvertTo-YumNameKey $leaf
                if(& $matchesInstalled $leaf){ continue }
                if(& $inUse $low){ continue }
                $st=Get-YumFolderStats -Path $d
                # The history only counts while nothing in the folder changed after that uninstall (an hour's grace for
                # the uninstaller itself); otherwise the usual age checks below apply.
                $byHistory=($removed.ContainsKey($key) -and $removed[$key].When -gt [datetime]::MinValue -and $st.Newest -le $removed[$key].When.AddHours(1))
                $age=($now-$st.Newest).TotalDays
                if($r.Kind -eq 'Program'){
                    if($age -lt 30 -and -not $byHistory){ continue }
                    $tick=($st.Files -eq 0 -and -not $st.Unread)   # 5.29.3 (Q-055): only a really empty one
                    $note=if($byHistory){'left by {0}, which was uninstalled' -f $removed[$key].Name}elseif($st.Exe -gt 0){'holds programs that no installed program owns - maybe one copied here without installing: check before removing'}elseif($tick){'empty program folder no installed program owns'}else{'program folder no installed program owns - may hold plug-ins or files another program uses: check before removing'}
                } else {
                    if($age -lt 180 -and -not $byHistory){ continue }
                    if($st.SizeMB -lt 0.05 -and $st.Files -gt 0 -and -not $byHistory){ continue }
                    $tick=$false
                    $note=if($byHistory){'settings of {0}, which was uninstalled - may include your own files' -f $removed[$key].Name}else{'settings no installed program owns, unchanged for {0} - may include your own files (saves, templates): tick if you are sure' -f $(if($age -ge 365){'{0:N0} years' -f [math]::Floor($age/365)}else{'{0:N0} months' -f [math]::Floor($age/30)})}
                }
                [void]$rows.Add([pscustomobject]@{Type='Folder';Path=$d;Display=$d;SizeMB=$st.SizeMB;Files=$st.Files;Unread=$st.Unread;Ticked=$tick;Note=$note})
            }catch{}
        }
    }
    # Shortcuts (Start menu, desktop) whose program is gone.
    & $step 'shortcuts, scheduled tasks and start-with-Windows entries' ($ri+1)
    $shell=$null; try{ $shell=New-Object -ComObject WScript.Shell }catch{}
    if($null -ne $shell){
        $menus=@((Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'),(Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'),[Environment]::GetFolderPath('Desktop'),[Environment]::GetFolderPath('CommonDesktopDirectory')) | Where-Object { $_ -and [IO.Directory]::Exists($_) } | Select-Object -Unique
        if($null -ne $MenuFolders){ $menus=@($MenuFolders) }
        foreach($m in $menus){
            try{ foreach($lnk in [IO.Directory]::GetFiles($m,'*.lnk',[IO.SearchOption]::AllDirectories)){
                try{ $target=[string]$shell.CreateShortcut($lnk).TargetPath; if($target -and (Test-YumLocalFileMissing -Path $target)){ [void]$rows.Add([pscustomobject]@{Type='Shortcut';Path=$lnk;Display=$lnk;SizeMB=0;Ticked=$true;Note=('a shortcut to {0}, which is gone' -f [IO.Path]::GetFileName($target))}) } }catch{}
            } }catch{}
        }
    }
    foreach($t in $tasks){ if(Test-YumLocalFileMissing -Path $t.File){ [void]$rows.Add((New-YumTaskLeftoverRow -Task $t -Note ('a scheduled task that starts {0}, which is gone' -f [IO.Path]::GetFileName($t.File)))) } }
    foreach($e in $runs){ if(Test-YumLocalFileMissing -Path $e.File){ [void]$rows.Add((New-YumRunLeftoverRow -Entry $e -Note ('would start {0} with Windows, but it is gone' -f [IO.Path]::GetFileName($e.File)))) } }
    return $rows.ToArray()
}

function New-YumRestorePoint {
    # 5.18.0 (like Revo Uninstaller): a Windows restore point before an uninstall, so a bad uninstaller can be undone
    # with System Restore. Needs administrator and System Restore turned on; Windows makes at most one per 24 hours
    # by default (then the newest one stays the safety net). Returns a sentence for the user.
    param([string]$Description)
    if(-not (Test-YumIsElevated)){ return 'No restore point (needs administrator).' }
    try{
        $before=@(Get-ComputerRestorePoint -ErrorAction SilentlyContinue).Count
        Checkpoint-Computer -Description $Description -RestorePointType APPLICATION_UNINSTALL -ErrorAction Stop -WarningAction SilentlyContinue
        $after=@(Get-ComputerRestorePoint -ErrorAction SilentlyContinue).Count
        if($after -gt $before){ return 'Restore point made first.' }
        return 'Windows skipped the restore point (it makes at most one a day) - the latest one is the safety net.'
    }catch{
        # 5.28.9 (H follow-up, CEO): "off" only when Windows says so ("service" also matched the shadow copy
        # service's own errors); any other failure in plain words - Windows' own text only goes to the log.
        try{ Write-YumLog ('Restore point before an uninstall: Windows said: {0}' -f $_.Exception.Message) }catch{}
        if($_.Exception.Message -match '(?i)disabled|turned off|is off'){ return 'No restore point: System Restore is off on this PC.' }
        return 'No restore point this time: Windows could not make one.'
    }
}

function Add-YumUninstallHistory {
    # 5.18.0 (like Revo's uninstall history): one line per uninstall and clean-up, in uninstall-history.txt.
    param([string]$Name,[string]$Version,[string]$What)
    try{
        $f=Join-Path $script:Yum.ConfigDirectory 'uninstall-history.txt'
        if(-not [IO.File]::Exists($f)){ [IO.File]::WriteAllLines($f,[string[]]@('YUMRAM uninstall history (newest last)','')) }
        [IO.File]::AppendAllLines($f,[string[]]@(("{0}`t{1}{2}`t{3}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm'),$Name,$(if($Version){' '+$Version}else{''}),$What)))
    }catch{}
}

function Get-YumUninstallBackupDirectory {
    $d=Join-Path $script:Yum.ConfigDirectory 'uninstall-backups'
    if(-not [IO.Directory]::Exists($d)){ [void][IO.Directory]::CreateDirectory($d) }
    return $d
}

function Initialize-YumLockCheckType {
    # 5.27.4: Windows' Restart Manager names the programs that have a file open (also DLLs loaded by Explorer or a service).
    if('YumFileLocks' -as [type]){ return }
    Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text;
public static class YumFileLocks {
  [StructLayout(LayoutKind.Sequential)] struct RM_UNIQUE_PROCESS { public int dwProcessId; public System.Runtime.InteropServices.ComTypes.FILETIME ProcessStartTime; }
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] struct RM_PROCESS_INFO {
    public RM_UNIQUE_PROCESS Process;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst=256)] public string strAppName;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst=64)] public string strServiceShortName;
    public int ApplicationType; public uint AppStatus; public uint TSSessionId; [MarshalAs(UnmanagedType.Bool)] public bool bRestartable; }
  [DllImport("rstrtmgr.dll", CharSet=CharSet.Unicode)] static extern int RmStartSession(out uint h, int flags, StringBuilder key);
  [DllImport("rstrtmgr.dll")] static extern int RmEndSession(uint h);
  [DllImport("rstrtmgr.dll", CharSet=CharSet.Unicode)] static extern int RmRegisterResources(uint h, uint nFiles, string[] files, uint nApps, IntPtr apps, uint nSvc, string[] svcs);
  [DllImport("rstrtmgr.dll")] static extern int RmGetList(uint h, out uint needed, ref uint count, [In, Out] RM_PROCESS_INFO[] info, ref uint reasons);
  public static string[] Lockers(string[] files) {
    var names = new List<string>(); if (files == null || files.Length == 0) return names.ToArray();
    uint h; var key = new StringBuilder(64);
    if (RmStartSession(out h, 0, key) != 0) return names.ToArray();
    try {
      if (RmRegisterResources(h, (uint)files.Length, files, 0, IntPtr.Zero, 0, null) != 0) return names.ToArray();
      uint needed = 0, count = 0, reasons = 0;
      int r = RmGetList(h, out needed, ref count, null, ref reasons);
      if (r == 234 && needed > 0) {
        var info = new RM_PROCESS_INFO[needed]; count = needed;
        r = RmGetList(h, out needed, ref count, info, ref reasons);
        if (r == 0) for (int i = 0; i < count; i++) {
          string n = info[i].strAppName;
          if (!String.IsNullOrEmpty(info[i].strServiceShortName)) n = n + " (service " + info[i].strServiceShortName + ")";
          if (!String.IsNullOrEmpty(n) && !names.Contains(n)) names.Add(n);
        }
      }
    } finally { RmEndSession(h); }
    return names.ToArray();
  }
}
'@
}

function Get-YumPathLockers {
    # Programs that have a file in this folder (or this file) open. Checks up to 1500 files; empty when nothing holds them.
    param([string]$Path)
    try{
        Initialize-YumLockCheckType
        $files=@(if([IO.Directory]::Exists($Path)){ [IO.Directory]::EnumerateFiles($Path,'*',[IO.SearchOption]::AllDirectories) | Select-Object -First 1500 }elseif([IO.File]::Exists($Path)){ $Path })
        if($files.Count -eq 0){ return @() }
        return @([YumFileLocks]::Lockers([string[]]$files))
    }catch{ return @() }
}

function Remove-YumPathToRecycleBin {
    # 5.27.4: never shows Windows' own "file is open" box. Waits a little for a program (often the uninstaller itself,
    # still finishing in the background) to let go, then moves the folder or file to the Recycle Bin.
    param([string]$Path,[switch]$File,[int]$Tries=4,[int]$WaitSeconds=3)
    $exists={ if($File){ [IO.File]::Exists($Path) }else{ [IO.Directory]::Exists($Path) } }
    if(-not (& $exists)){ return [pscustomobject]@{Ok=$true;Why='already gone (its uninstaller removed it)'} }
    $lock=@()
    for($i=1;$i -le $Tries;$i++){
        $lock=@(Get-YumPathLockers -Path $Path)
        if(-not (& $exists)){ return [pscustomobject]@{Ok=$true;Why='already gone (its uninstaller removed it)'} }
        if($lock.Count -eq 0){ break }
        if($i -lt $Tries){ Start-Sleep -Seconds $WaitSeconds }
    }
    if($lock.Count -gt 0){
        return [pscustomobject]@{Ok=$false;Why=('not removed: a file in it is in use by {0}. Close it (or restart Windows), then use Disk cleanup > "Leftovers…".' -f ($lock -join ', '))}
    }
    # 5.28.5: what cannot go to the Recycle Bin is not removed (Windows would delete it for good without asking).
    $room=Get-YumRecycleBinRoom -Path $Path
    if(-not $room.Fits){ return [pscustomobject]@{Ok=$false;Why=('not removed: {0}, so removing it could not be undone. If you are sure, delete it yourself in File Explorer.' -f $room.Why)} }
    try{
        # 5.28.7: no Windows box (the old call showed "Folder Access Denied" and the job waited); a folder a removed
        # program locked is opened for Administrators first (Move-YumToRecycleBin, Core\Config.ps1).
        $kept=Move-YumToRecycleBin -Path $Path -Unlock:(-not $File)
        return [pscustomobject]@{Ok=$true;Why=$(if($kept){'moved to the Recycle Bin'}else{'removed for good - Windows could not keep a copy in the Recycle Bin'})}
    }catch{
        if(-not (& $exists)){ return [pscustomobject]@{Ok=$true;Why='already gone (its uninstaller removed it)'} }
        $lock=@(Get-YumPathLockers -Path $Path)
        if($lock.Count -gt 0){ return [pscustomobject]@{Ok=$false;Why=('not removed: in use by {0}. Close it (or restart Windows), then try again.' -f ($lock -join ', '))} }
        return [pscustomobject]@{Ok=$false;Why=('not removed: {0}' -f ([string]$_.Exception.Message -replace '^left alone: ',''))}
    }
}

function Test-YumUninstallHelperRunning {
    # Uninstallers (Inno Setup, NSIS, InstallShield) often start a copy of themselves from %TEMP% and exit at once;
    # that copy keeps deleting files after Windows already stopped listing the program.
    try{
        foreach($p in @(Get-Process -ErrorAction SilentlyContinue)){
            $n=[string]$p.ProcessName
            if($n -match '^(_iu\w+|_un\w+|Au_|Un_A|Un_\w?|unins\d{3}|uninst\w*|\w*uninstall\w*)(\.tmp)?$' -and $n -notmatch '^YUMRAM'){ return $true }
        }
    }catch{}
    return $false
}

function Remove-YumProgramLeftovers {
    # Folders / shortcuts -> Recycle Bin; registry keys -> exported to a .reg backup, then removed. Returns a report.
    # 5.28.4 (GitHub #21): every item is checked again first (link, protected folder, now used by an installed or running
    # program); skipped, locked or refused items are reported as not removed. -OtherPrograms: the installed list (tests).
    param($Program,$Items,$OtherPrograms=$null)
    Add-Type -AssemblyName Microsoft.VisualBasic
    $stamp=Get-Date -Format 'yyyyMMdd-HHmmss'
    $safe=(([string]$Program.Name) -replace '[^\w\.\- ]','_').Trim(); if($safe.Length -gt 40){$safe=$safe.Substring(0,40)}
    $bdir=Join-Path (Get-YumUninstallBackupDirectory) ('{0} {1}' -f $stamp,$safe)
    Start-YumRecycleBatch   # 5.29.3 (Q-051): what is moved together must also fit in the Recycle Bin together
    $done=New-Object System.Collections.Generic.List[object]
    $used=@(); $running=@(); $forbidden=@(Get-YumLeftoverForbiddenFolders)
    if(@($Items | Where-Object { [string]$_.Type -eq 'Folder' }).Count){
        $used=@(Get-YumLeftoverUsedFolders -Except $Program -Programs $OtherPrograms)
        try{ $running=@(Get-Process -ErrorAction SilentlyContinue | ForEach-Object { try{ ([string][YumRamProcActivity]::ImagePath($_.Id)).ToLowerInvariant() }catch{} } | Where-Object { $_ }) }catch{}
    }
    foreach($it in @($Items)){
        $ok=$false;$why=''
        $problem=Get-YumLeftoverRecheckProblem -Item $it -Used $used -Running $running -Forbidden $forbidden
        if($problem){ [void]$done.Add([pscustomobject]@{Type=$it.Type;Path=$it.Path;Removed=$false;Result=$problem}); continue }
        try{
            switch([string]$it.Type){
                'Folder'   { $rr=Remove-YumPathToRecycleBin -Path ([string]$it.Path); $ok=[bool]$rr.Ok; $why=[string]$rr.Why }
                'Shortcut' { $rr=Remove-YumPathToRecycleBin -Path ([string]$it.Path) -File; $ok=[bool]$rr.Ok; $why=[string]$rr.Why }
                'Registry' {
                    if(-not [IO.Directory]::Exists($bdir)){ [void][IO.Directory]::CreateDirectory($bdir) }
                    $file=Join-Path $bdir (('{0}.reg' -f ($done.Count+1)))
                    $p=Start-Process -FilePath (Join-Path $env:windir 'System32\reg.exe') -ArgumentList @('export',('"{0}"' -f $it.Path),('"{0}"' -f $file),'/y') -WindowStyle Hidden -Wait -PassThru
                    if($p.ExitCode -ne 0 -or -not [IO.File]::Exists($file)){ $why='not removed: the backup could not be made'; break }
                    Remove-Item -LiteralPath ('Registry::'+([string]$it.Path).Replace('HKCU\','HKEY_CURRENT_USER\').Replace('HKLM\','HKEY_LOCAL_MACHINE\')) -Recurse -Force -ErrorAction Stop
                    $ok=$true; $why=('removed (backup: {0})' -f $file)
                }
                'Task' {
                    # 5.27.3: the task is saved as .xml first (Task Scheduler > Import Task puts it back).
                    if(-not [IO.Directory]::Exists($bdir)){ [void][IO.Directory]::CreateDirectory($bdir) }
                    $file=Join-Path $bdir (('{0} task.xml' -f ($done.Count+1)))
                    $xml=Export-ScheduledTask -TaskName ([string]$it.TaskName) -TaskPath ([string]$it.TaskPath) -ErrorAction Stop
                    [IO.File]::WriteAllText($file,[string]$xml,[Text.Encoding]::Unicode)
                    Unregister-ScheduledTask -TaskName ([string]$it.TaskName) -TaskPath ([string]$it.TaskPath) -Confirm:$false -ErrorAction Stop
                    $ok=$true; $why=('removed (backup: {0} - Task Scheduler > Import Task)' -f $file)
                }
                'Startup' {
                    # 5.27.3: the whole Run key is exported first, then only this one value is removed.
                    if(-not [IO.Directory]::Exists($bdir)){ [void][IO.Directory]::CreateDirectory($bdir) }
                    $file=Join-Path $bdir (('{0} startup.reg' -f ($done.Count+1)))
                    $p=Start-Process -FilePath (Join-Path $env:windir 'System32\reg.exe') -ArgumentList @('export',('"{0}"' -f $it.Key),('"{0}"' -f $file),'/y') -WindowStyle Hidden -Wait -PassThru
                    if($p.ExitCode -ne 0 -or -not [IO.File]::Exists($file)){ $why='not removed: the backup could not be made'; break }
                    Remove-ItemProperty -LiteralPath ('Registry::'+([string]$it.Key).Replace('HKCU\','HKEY_CURRENT_USER\').Replace('HKLM\','HKEY_LOCAL_MACHINE\')) -Name ([string]$it.Value) -Force -ErrorAction Stop
                    $ok=$true; $why=('removed (backup: {0})' -f $file)
                }
            }
        }catch{ $why=('not removed: {0}' -f $_.Exception.Message) }
        [void]$done.Add([pscustomobject]@{Type=$it.Type;Path=$it.Path;Removed=$ok;Result=$why})
    }
    try{
        $log=Join-Path $script:Yum.ConfigDirectory 'uninstall-last.txt'
        $lines=@(('YUMRAM - leftovers of {0} removed {1}' -f $Program.Name,(Get-Date -Format 'yyyy-MM-dd HH:mm')),'Folders and shortcuts are in the Recycle Bin; registry backups (.reg) can be double-clicked to restore, tasks (.xml) imported in Task Scheduler.','')+@($done | ForEach-Object { "{0}`t{1}`t{2}" -f $_.Type,$_.Path,$_.Result })
        [IO.File]::WriteAllLines($log,[string[]]$lines)
    }catch{}
    Write-YumLog ('Uninstall: leftovers of {0}: {1} removed, {2} skipped.' -f $Program.Name,@($done | Where-Object Removed).Count,@($done | Where-Object { -not $_.Removed }).Count)
    Add-YumUninstallHistory -Name ([string]$Program.Name) -Version ([string]$Program.Version) -What ('{0} leftovers removed ({1} kept)' -f @($done | Where-Object Removed).Count,@($done | Where-Object { -not $_.Removed }).Count)
    return $done.ToArray()
}
