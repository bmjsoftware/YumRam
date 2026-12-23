#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# Is a program what it says it is? Loaded by Core\Scanner.ps1 and Core\Research.ps1 themselves: What's on my PC runs its scan and
# its lookup in runspaces that load only those files.

$script:YumPartClaimsFile=$PSCommandPath
$script:YumPartPlaces=[hashtable]::Synchronized(@{})
# Folders inside the Windows folder that anyone can put files into (Q-065).
$script:YumOpenInWindows='^[a-z]:\\[^\\]+\\(temp|tasks|tracing|debug|system32\\(tasks|spool\\drivers\\color)|syswow64\\tasks)\\'

function Get-YumPlainPath {
    # A program's path without quotes and the short forms Windows uses for services ("\??\C:\...", "\SystemRoot\...").
    param([string]$Path)
    $p=([string]$Path).Trim().TrimStart('"').Trim()
    if(-not $p){ return '' }
    try{ $p=[Environment]::ExpandEnvironmentVariables($p) }catch{}
    if($p.StartsWith('\??\')){ $p=$p.Substring(4) }
    $win=([string]$env:SystemRoot).TrimEnd('\')
    if($p -match '(?i)^\\?systemroot\\'){ $p=$win+'\'+($p -replace '(?i)^\\?systemroot\\','') }
    elseif($p -match '(?i)^system32\\'){ $p=$win+'\'+$p }
    return $p
}
function Get-YumPartPlace {
    # Which protected folder a program lies in, '' = none (QA: turned the right way round, only folders known to be closed to
    # ordinary users count; Windows has many inside it that are not). Windows: in Windows, System32 or SysWOW64 itself, or in a
    # SystemApps folder. Drivers: where Windows keeps them. Store: a Store app published by Microsoft (the letters at the end of the
    # folder are made from who signed it). Programs: this PC's own Program Files, not a folder of that name on another drive.
    # InWindows: anywhere in the Windows folder. The folders come from Windows itself, not from variables a user can set.
    param([string]$Path)
    $o=$script:YumPartPlaces[$Path]; if($null -ne $o){ return $o }   # asked for every running program every 2 s
    $p=(Get-YumPlainPath -Path $Path).Replace('/','\')
    try{ if($p -match '^[A-Za-z]:\\'){ $m=[regex]::Match($p,'(?i)^.+?\.(exe|dll|sys)(?=$|[\s",])'); $p=[IO.Path]::GetFullPath($(if($m.Success){$m.Value}else{$p})) } }catch{ $p='' }   # "..\" in a path says where it really is
    $o=[pscustomobject]@{Place='';InWindows=$false;Rest='';Path=$p.ToLowerInvariant()}
    if($script:YumPartPlaces.Count -gt 5000){ $script:YumPartPlaces.Clear() }; $script:YumPartPlaces[$Path]=$o
    $under={ param([string]$Dir) $d=$Dir.TrimEnd('\'); if($d -and $p.StartsWith($d+'\',[StringComparison]::OrdinalIgnoreCase)){ $p.Substring($d.Length+1) }else{ $null } }
    $rest=& $under ([Environment]::GetFolderPath('Windows'))
    if($null -ne $rest){
        $o.InWindows=$true
        if($rest -match '(?i)^((system32|syswow64)\\)?[^\\]+$|^systemapps\\[^\\]+\\'){ $o.Place='Windows' }
        elseif($rest -match '(?i)^system32\\(drivers\\(umdf\\)?[^\\]+$|driverstore\\filerepository\\)'){ $o.Place='Drivers' }
        return $o
    }
    foreach($dir in @([Environment]::GetFolderPath('ProgramFiles'),[Environment]::GetFolderPath('ProgramFilesX86'))){
        $rest=& $under $dir; if($null -eq $rest){ continue }
        if($rest -match '(?i)^windowsapps\\'){ if($rest -match '(?i)^windowsapps\\[^\\]+__(8wekyb3d8bbwe|cw5n1h2txyewy)\\'){ $o.Place='Store' } }
        else{ $o.Place='Programs'; $o.Rest=$rest }
        break
    }
    return $o
}
function Get-YumPartClaim {
    # 5.29.3 (Q-095): does a program say it is part of Windows, security software or a hardware maker's software, and is that
    # proven? Anyone can write "Intel" into a file as its company, or call a file svchost.exe. Proven = a valid signature by
    # such a maker (or Microsoft), or a folder of that maker or of Windows that only an administrator can fill.
    # Kind: '' (says nothing of the sort), Windows, Security, Hardware or Microsoft (in the Windows folder, with Microsoft as its
    # company). SignedBy: who validly signed it, '' = nobody.
    # A program that hides its path from YUMRAM runs with higher rights than YUMRAM; its name is taken as it is.
    param([string]$Name,[string]$Path,[string]$Company,[string]$Signature='',[string]$Signer='')
    $n=([string]$Name).Trim() -replace '(?i)\.exe$',''
    $at=Get-YumPartPlace -Path $Path; $p=$at.Path
    if(-not $p -and -not [string]::IsNullOrWhiteSpace($Path)){ $p=[string]$Path }
    $by=''
    if($Signature -eq 'Valid' -and -not [string]::IsNullOrWhiteSpace($Signer)){
        # a certificate's full subject: only its name and organisation count, not its city or street
        $by=@([regex]::Matches($Signer,'(?i)(?:^|,\s*)(?:CN|O)=("[^"]+"|[^,]+)') | ForEach-Object { $_.Groups[1].Value.Trim('"') }) -join ' / '
        if(-not $by){ $by=$Signer.Trim() }
    }
    $makers='(?i)(?<![a-z0-9])(nvidia|advanced micro devices|amd|intel|realtek|logitech|corsair)(?![a-z0-9])'
    $guards='(?i)MsMpEng|SecurityHealth|Antimalware|Defender|Malwarebytes|CrowdStrike|Sentinel|Bitdefender|Avast|Sophos|McAfee|Webroot|(?<![a-z])(ESET(?!up)|AVG)'   # short ones only at the start of a word
    $guardSigners='(?i)(?<![a-z0-9])(microsoft|malwarebytes|crowdstrike|sentinelone|sentinel labs|eset|bitdefender|avast|avg|gen digital|nortonlifelock|sophos|mcafee|musarubra|trellix|webroot|open text)(?![a-z0-9])'
    $byMicrosoft=($by -match '(?i)^Microsoft (Windows|Corporation)')   # also signs hardware makers' drivers
    $ownMicrosoft=($byMicrosoft -and $by -notmatch '(?i)Hardware Compatibility|Third Party')
    $kind='';$who='';$proven=$false
    if($n -match '(?i)^(Idle|System|Registry|smss|csrss|wininit|services|lsass|svchost|winlogon|dwm|explorer|sihost|ctfmon|RuntimeBroker|StartMenuExperienceHost|SearchHost|SearchIndexer|ShellExperienceHost|fontdrvhost|conhost|spoolsv|dllhost|WmiPrvSE)$'){
        $kind='Windows';$who='Windows';$proven=(-not $p -or $at.Place -in 'Windows','Store' -or $ownMicrosoft)
    }
    elseif($n -match $guards){ $kind='Security';$who='a security program';$proven=(-not $p -or $by -match $guardSigners) }
    elseif($at.Place -eq 'Drivers'){ $kind='Hardware';$who='Windows'' drivers';$proven=$true }
    elseif($at.Place -eq 'Programs' -and $at.Rest -match '(?i)^([^\\]+\\)*?(nvidia|amd|intel|realtek|logitech|corsair)(?![a-z0-9])[^\\]*\\'){ $kind='Hardware';$who=$Matches[2].ToLowerInvariant();$proven=$true }
    elseif([string]$Company -match $makers){ $kind='Hardware';$who=$Matches[1];$proven=($by -match $makers -or $byMicrosoft) }
    elseif($by -match $makers){ $kind='Hardware';$who=$Matches[1];$proven=$true }
    elseif(($at.InWindows -or $at.Place -eq 'Store') -and [string]$Company -match 'Microsoft|Windows'){ $kind='Microsoft';$who='Microsoft';$proven=($at.Place -in 'Windows','Store' -or $ownMicrosoft) }
    $text=''
    if($kind -and -not $proven){
        $text=if($kind -in 'Hardware','Microsoft'){'It says it comes from {0}, but ' -f $who}else{'It is named like a part of {0}, but ' -f $who}
        $text+=if($by){'it is signed by {0}' -f $by}elseif($kind -eq 'Windows'){'it is not in the Windows folder and Microsoft''s signature is missing'}else{'a valid signature that shows this is missing'}
    }
    return [pscustomobject]@{Kind=$kind;Who=$who;Proven=$proven;SignedBy=$by;Text=$text}
}
# Programs of Windows that are there to run something else. That one of them is Microsoft's says nothing about what it runs.
$script:YumRunners='^(cmd|powershell|powershell_ise|pwsh|rundll32|regsvr32|regsvcs|regasm|installutil|msbuild|wscript|cscript|mshta|msiexec|conhost|explorer|forfiles|pcalua|schtasks|at|wmic|dllhost|bash|wsl|wt|control|hh|runas|ftp|curl|certutil|bitsadmin|scriptrunner|cmstp|odbcconf|presentationhost|syncappvpublishingserver|appvlp|mavinject|ie4uinit)\.exe$'
function Test-YumRunsSomethingElse {
    # Q-141, Q-143: does the command of a service or a start-up entry use a program of Windows to run something else ("cmd /c ...",
    # "rundll32 x.dll,Start"), or hand it another file? Two of Windows' own services look like that and are named here.
    param([string]$Command)
    $plain=(Get-YumPlainPath -Path $Command).Replace('/','\')
    $m=[regex]::Match($plain,'(?i)^.*?([^\\"]+?\.(exe|com|cmd|bat|scr))(?=$|[\s",])'); if(-not $m.Success){ return $false }
    $file=$m.Groups[1].Value.Trim(); $rest=$plain.Substring($m.Length).Trim(' ','"',',')
    if($file -eq 'msiexec.exe' -and $rest -eq '\V'){ return $false }                                                      # Windows Installer
    if($file -eq 'dllhost.exe' -and $rest -eq '\Processid:{02D4B3F1-FD88-11D1-960D-00805FC79235}'){ return $false }       # COM+ System Application
    if($file -match '(?i)\.(com|cmd|bat|scr)$' -or $file -match ('(?i)'+$script:YumRunners)){ return $true }
    return ($rest -match '(?i)[a-z]:\\|\\\\|https?:|%[^%\s]+%|\.(exe|dll|com|cmd|bat|scr|ps1|psm1|vbs|vbe|js|jse|wsf|hta|msi|cpl|lnk|url|jar|py)\b')
}
# Where Microsoft Defender keeps its programs; only Windows itself can write there.
$script:YumDefenderPlace=([Environment]::GetFolderPath('CommonApplicationData')+'\Microsoft\Windows Defender\').ToLowerInvariant()
function Test-YumWindowsFile {
    # Q-141 (D-047): is a file part of Windows itself? It lies where only an administrator puts files, and it's signed as Windows
    # ("Microsoft Windows"; Office, Edge and hardware makers' drivers are signed with other names), or it's Microsoft's and lies
    # in Windows or System32 itself.
    param([string]$Path,[string]$Company='',[string]$Signature='',[string]$Signer='')
    $at=Get-YumPartPlace -Path $Path; if(-not $at.Path){ return $false }
    $inside=($at.InWindows -and $at.Path -notmatch $script:YumOpenInWindows)
    if(-not ($inside -or ($at.Place -and -not $at.InWindows) -or $at.Path.StartsWith($script:YumDefenderPlace,[StringComparison]::Ordinal))){ return $false }
    if($Signature -eq 'Valid' -and $Signer -match $(if($inside){'(?i)(^|CN=)Microsoft (Windows( Publisher)?|Corporation)(,|$)'}else{'(?i)(^|CN=)Microsoft Windows( Publisher)?(,|$)'})){ return $true }
    return ($at.Place -eq 'Windows' -and $Company -match '^Microsoft( |$)')
}
function Get-YumServiceDllPath {
    # The file of a service that runs inside Windows' svchost.exe. '' = Windows doesn't say. A service made for one sign-in
    # ("..._18fc80") is described under its template's name.
    param([string]$ServiceName)
    foreach($n in @(@($ServiceName,($ServiceName -replace '_[0-9a-fA-F]{4,8}$','')) | Select-Object -Unique)){
        foreach($sub in '\Parameters',''){
            $v=''; try{ $v=[string][Microsoft.Win32.Registry]::GetValue(('HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\{0}{1}' -f $n,$sub),'ServiceDll','') }catch{}
            if($v){ return (Get-YumPlainPath -Path $v) }
        }
    }
    return ''
}
function Test-YumServiceOfWindows {
    # Q-141 (D-047): is a service part of Windows? One that runs inside svchost.exe is only that if its own file is. A service whose
    # file Windows keeps to itself is one of its own.
    param([string]$ServiceName,[string]$Path,[string]$Company='',[string]$Signature='',[string]$Signer='')
    if([string]::IsNullOrWhiteSpace($Path)){ return $true }
    if(Test-YumRunsSomethingElse -Command $Path){ return $false }
    if(-not (Test-YumWindowsFile -Path $Path -Company $Company -Signature $Signature -Signer $Signer)){ return $false }
    if((Get-YumPartPlace -Path $Path).Path -notmatch '\\svchost\.exe$'){ return $true }
    $dll=Get-YumServiceDllPath -ServiceName $ServiceName; if(-not $dll){ return $true }
    $made=''; try{ $made=[string][Diagnostics.FileVersionInfo]::GetVersionInfo($dll).CompanyName }catch{}
    if(Test-YumWindowsFile -Path $dll -Company $made){ return $true }
    $by=Read-YumNameProof -Path $dll
    return [bool](Test-YumWindowsFile -Path $dll -Company $made -Signature ([string]$by.Status) -Signer ([string]$by.By))
}
function Test-YumStartupEntryOfWindows {
    # Q-143: is a start-up entry a part of Windows? Only the file it starts decides: where it lies and who signed it. Its name and
    # the rest of its command are written by the program itself. -Proof is for tests (else the signature is read now).
    param([string]$Command,$Proof)
    if([string]::IsNullOrWhiteSpace($Command) -or (Test-YumRunsSomethingElse -Command $Command)){ return $false }
    $file=(Get-YumPartPlace -Path $Command).Path
    if($file -notmatch '^[a-z]:\\.+\.exe$'){ return $false }
    if($null -eq $Proof){ if(-not [IO.File]::Exists($file)){ return $false }; $Proof=Read-YumNameProof -Path $file }
    return [bool](Test-YumWindowsFile -Path $file -Signature ([string]$Proof.Status) -Signer ([string]$Proof.By))
}
function Limit-YumMicrosoftAdvice {
    # Q-141 (D-047): what YUMRAM may say about something, whatever a look-up found. What the person chose by hand stays.
    # 1. "Turn off is fine" is never said about something made by Microsoft, something in the Windows folder, or a service whose
    #    maker isn't known: it could be a part of Windows that YUMRAM doesn't know. It says "Your call". There is no list of
    #    exceptions; each one needs a source and QA's check first.
    # 2. A start-up entry says "Keep" when the scan found that it starts a part of Windows, and "Your call" otherwise (Q-143).
    # 3. An app of Microsoft's that Windows lets people remove says "Your call", not "Keep". For the other apps only the scan can
    #    say "Keep" (it knows the maker the Store checked); a look-up also counts words like "game" in a name.
    param($Record)
    if($null -eq $Record){ return }
    $g={param([string]$p) if($null -ne $Record.PSObject.Properties[$p]){$Record.$p}else{$null} }
    if([bool](& $g 'ManualOverride')){ return }
    $by=([string](& $g 'Publisher')).Trim(); $src=[string](& $g 'Source'); $risk=[string](& $g 'Risk'); $path=[string](& $g 'Path')
    $microsoft=($by -match '^(Microsoft|Windows)(?![a-z])'); $say=''
    if($src -eq 'Startup'){
        $keep=([bool](& $g 'ScanKeep') -or ([string](& $g 'ScanRisk') -eq 'Protected' -and [string](& $g 'Reason') -match '^Part of Windows'))
        $say=$(if($keep){'Keep'}else{'YourCall'})
    }
    elseif($src -eq 'App' -and [string](& $g 'ScanRisk') -ne 'Protected' -and ($risk -eq 'Protected' -or [string](& $g 'Advice') -in 'Keep','Game' -or
        ($risk -in 'Candidate','Safe','Safe to Manage' -and ($microsoft -or $path -match '(?i)_(8wekyb3d8bbwe|cw5n1h2txyewy)$')))){ $say='YourCall' }
    if($say){
        $Record.Risk=$(if($say -eq 'Keep'){'Protected'}else{'Review'})
        $Record|Add-Member -NotePropertyName Advice -NotePropertyValue $say -Force
        if($say -eq 'YourCall' -and [string](& $g 'Category') -match '(?i)game|unknown|security|windows|driver|protected'){ $Record.Category=$(if($src -eq 'Startup'){'Startup Inventory'}else{'Identified Applications'}) }
        if($say -eq 'Keep' -and [string](& $g 'Category') -match '(?i)game|unknown'){ $Record.Category='Windows System Components' }
        return
    }
    if($risk -notin 'Candidate','Safe','Safe to Manage'){ return }
    if($microsoft -or ($src -eq 'Service' -and $by -in '','Unknown') -or ($src -in 'Process','Service' -and $path -and (Get-YumPartPlace -Path $path).InWindows)){ $Record.Risk='Review' }
}
function Test-YumKnownAppShown {
    # Q-095 (QA): is a program the one from the program guide it is named after? Shown by a valid signature (by that maker, where
    # the guide's name says who it is) or by lying in this PC's Program Files or in Windows, where only an administrator puts files.
    param([string]$Label,[string]$Path,[string]$Signature='',[string]$Signer='')
    if((Get-YumPartPlace -Path $Path).Place){ return $true }
    if($Signature -ne 'Valid' -or [string]::IsNullOrWhiteSpace($Signer)){ return $false }
    # 5.29.3 (Q-113): the names of the running-programs guide too. A name without a maker here takes any valid signature.
    $maker=[string]@($(switch -Regex ($Label){ '^ASUS|^MyASUS'{'asus'}; '^HP |^OMEN'{'\bhp\b|hewlett|bromium'}; '^Roblox( Studio| Crash Handler| Launcher)?$'{'roblox'}; 'VB-Audio|^VoiceMeeter'{'vb-audio|burel'}
        '^NVIDIA'{'nvidia'}; '^AMD '{'advanced micro devices|\bamd\b'}; '^Logitech'{'logitech'}; '^Corsair'{'corsair'}; '^Razer'{'razer'}; '^Realtek'{'realtek'}; '^MSI '{'micro-star|\bmsi\b'}
        '^Google Chrome$'{'google'}; '^Mozilla'{'mozilla'}; '^Opera'{'opera'}; '^Brave$'{'brave'}; '^Discord$'{'discord'}; '^Steam'{'valve'}; '^Epic Games'{'epic games'}; '^Battle\.net$'{'blizzard'}; '^EA app$'{'electronic arts'}
        '^Spotify$'{'spotify'}; '^Slack$'{'slack|salesforce'}; '^Zoom$'{'zoom'}; '^Claude$'{'anthropic'}; '^Overwolf'{'overwolf'}; '^Microsoft |^Windows |^OneDrive$|^Edge |^Phone Link$|^Visual Studio Code$|^PowerShell'{'microsoft'}; default{'.'} }))[0]
    return ($Signer -match ('(?i)'+$maker) -or $Signer -match '(?i)Microsoft Windows Hardware Compatibility')
}
function Test-YumOwnEntryShown {
    # Q-095 (QA): an entry in the list of installed programs that any program can write uses a name from the program guide.
    # Shown only when the file it points to has that program's own file name and is signed by its maker. Its folder says nothing
    # here: the entry could point at any file. -Proof is for tests (else the signature is read now).
    param([string]$Label,[string]$File,$Proof)
    if([string]::IsNullOrWhiteSpace($File) -or $File -notmatch '(?i)\.exe$'){ return $false }
    $k=Get-YumKnownApp -Name ([IO.Path]::GetFileNameWithoutExtension($File))
    if($null -eq $k -or $k.Label -ne $Label){ return $false }
    if($null -eq $Proof){ $Proof=Read-YumNameProof -Path $File }
    return [bool](Test-YumKnownAppShown -Label $Label -Path '' -Signature ([string]$Proof.Status) -Signer ([string]$Proof.By))
}
function Limit-YumOwnWordPlacement {
    # Q-095 (QA): what a look-up may say about such an entry: never "part of Windows, a driver, security or a game", because all it has is
    # the entry's own word; and with a name from the guide (Advice 'SaysSo') no more than "Your call". Changes the placement it gets.
    param($Record,$Placement)
    $g={param($o,[string]$p) if($null -ne $o -and $null -ne $o.PSObject.Properties[$p]){$o.$p}else{$null} }
    if([string](& $g $Record 'Source') -ne 'Program' -or -not [bool](& $g $Record 'ClaimUnproven')){ return $Placement }
    $is=[string](& $g $Placement 'Placement'); $says=([string](& $g $Record 'Advice') -eq 'SaysSo')
    if(-not $is -or $is -eq 'Unknown / Quarantine for Review' -or -not ($says -or $is -in 'Security','Windows System Components','Drivers / Hardware','Games / Gaming')){ return $Placement }
    foreach($x in @(@('Placement','Identified Applications'),@('ActionLane','Review until identity is corroborated'),@('Confidence',[math]::Min(69,[int](& $g $Placement 'Confidence'))))){ $Placement|Add-Member -NotePropertyName $x[0] -NotePropertyValue $x[1] -Force }
    return $Placement
}
function Test-YumScannedPartHolds {
    # 5.29.3 (QA): the scan marked something as protected ("Keep"). May a look-up from scratch take that away? It did, for example
    # for Microsoft's runtimes, because a look-up only counts what it finds. Now only when the program isn't what it says it is.
    # $true = the scan's "Keep" stays. A program that was only in front, or the game being played, isn't a lasting "Keep"; a service
    # that only says it can't be stopped needs its signature to show who made it.
    param($Record,[string]$Company,[string]$Signature,[string]$Signer)
    $g={param([string]$p) if($null -ne $Record -and $null -ne $Record.PSObject.Properties[$p]){$Record.$p}else{$null} }
    $scan=[string](& $g 'ScanRisk'); if(-not $scan){ $scan=[string](& $g 'Risk') }
    if($scan -ne 'Protected' -or [bool](& $g 'ClaimUnproven')){ return $false }
    $why=[string](& $g 'Reason'); if($why -match '^(Foreground application|Active game)'){ return $false }
    if($why -match '^Part of Windows'){ return $true }   # Q-141: the scan looked at the file itself
    $claim=Get-YumPartClaim -Name ([string](& $g 'Name')) -Path ([string](& $g 'Path')) -Company $Company -Signature $Signature -Signer $Signer
    $checked=($Signature -and $Signature -ne 'Unknown')
    if($claim.Kind -and -not $claim.Proven -and ($checked -or $claim.Kind -eq 'Windows')){ return $false }
    if($why -match 'cannot be stopped'){ return [bool]($claim.Kind -and $claim.Proven) }
    return $true
}
function Get-YumScannedPartPlacement {
    # The placement for something that keeps the scan's "Keep" (Test-YumScannedPartHolds).
    param($Record,$Placement)
    $g={param($o,[string]$p) if($null -ne $o -and $null -ne $o.PSObject.Properties[$p]){$o.$p}else{$null} }
    if([string](& $g $Placement 'Placement') -in 'Security','Windows System Components','Drivers / Hardware','Games / Gaming'){ return $Placement }
    $about=[string](& $g $Record 'Category')+' '+[string](& $g $Record 'Reason')
    $is=switch -Regex ($about){ '(?i)\bgames?\b'{'Games / Gaming';break} '(?i)driver|hardware'{'Drivers / Hardware';break} '(?i)security'{'Security';break} default{'Windows System Components'} }
    return [pscustomobject]@{Placement=$is;ActionLane=$(if($is -eq 'Games / Gaming'){'Protect during gaming'}else{'Protect; never manage automatically'});Confidence=92;ResearchReason=[string](& $g $Record 'Reason');EvidenceSources=@(& $g $Placement 'EvidenceSources');ResearchLinks=@(& $g $Placement 'ResearchLinks')}
}
function Test-YumNameShown {
    # 5.29.3 (Q-113): is a program the one its file name says? 'Yes'; 'No' = it lies elsewhere and its signature is missing or
    # somebody else's; 'Ask' = its signature hasn't been read yet; 'Unsure' = it couldn't be read, or the file is in the Windows
    # folder without one. Kind: what the name stands for (Windows and Security need Microsoft or a security maker).
    param([string]$Name,[string]$Label,[string]$Kind,[string]$Path,$Proof)
    if([string]::IsNullOrWhiteSpace($Path)){ return 'Yes' }   # Windows hides it even from an administrator: its own protected parts
    $at=Get-YumPartPlace -Path $Path
    if($at.Place -in 'Windows','Store'){ return 'Yes' }
    if($Kind -ne 'Windows' -and $at.Place){ return 'Yes' }
    if($null -eq $Proof){ return 'Ask' }
    $status=[string]$Proof.Status; $by=[string]$Proof.By
    if($status -eq 'Valid' -and $by){
        $microsoft=($by -match '(?i)^Microsoft ' -and $by -notmatch '(?i)Hardware Compatibility|Third Party')
        $fits=$(if($Kind -eq 'Windows'){ $microsoft }elseif($Kind -eq 'Security'){ $microsoft -or (Get-YumPartClaim -Name $Name -Path $Path -Company '' -Signature 'Valid' -Signer $by).Proven }else{ Test-YumKnownAppShown -Label $Label -Path $Path -Signature 'Valid' -Signer $by })
        return $(if($fits){'Yes'}else{'No'})
    }
    # A check that failed says nothing about the file. Signed with a certificate Windows doesn't trust counts as a result.
    # Q-065: anyone can put a file into some folders inside Windows (Temp ...): there it is a "no" too.
    $open=($at.InWindows -and $at.Path -match $script:YumOpenInWindows)
    if(($at.InWindows -and -not $open) -or -not ($status -in 'NotSigned','HashMismatch','NotTrusted' -or ($status -eq 'UnknownError' -and $by))){ return 'Unsure' }
    return 'No'
}
function Read-YumNameProof {
    # Reads who signed a file. Slow for a big one: in the background, or where waiting is fine.
    param([string]$Path)
    $r=[pscustomobject]@{Status='Failed';By='';At=[datetime]::UtcNow}
    try{ $s=Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop; if($s.SignerCertificate){ $r.By=[string]$s.SignerCertificate.GetNameInfo([Security.Cryptography.X509Certificates.X509NameType]::SimpleName,$false) }; $r.Status=[string]$s.Status }catch{}
    return $r
}
function Get-YumNameProof {
    # What is known about a file's signature in this session; $null = not read yet, and then it is asked for in the background.
    # -Wait reads it now. A check that failed is tried again after a minute.
    param([string]$Path,[switch]$Wait)
    if([string]::IsNullOrWhiteSpace($Path)){ return $null }
    foreach($t in 'NameProofs','NameProofsWanted'){ if($null -eq $script:Yum[$t]){ $script:Yum[$t]=[hashtable]::Synchronized(@{}) } }
    $key=$Path.ToLowerInvariant(); $have=$script:Yum['NameProofs'][$key]
    if($null -ne $have -and ($have.Status -ne 'Failed' -or ([datetime]::UtcNow-$have.At).TotalSeconds -lt 60)){ return $have }
    if($Wait){ $have=Read-YumNameProof -Path $Path; $script:Yum['NameProofs'][$key]=$have; return $have }
    $script:Yum['NameProofsWanted'][$key]=$Path
    Start-YumNameProofWork
    return $have
}
function Test-YumNameProofBusy {
    # Is a signature still being read in the background?
    $w=$script:Yum['NameProofWork']
    return ($null -ne $w -and -not $w.Handle.IsCompleted)
}
function Start-YumNameProofWork {
    # One background worker at a time reads the signatures that are wanted.
    if(Test-YumNameProofBusy){ return }
    $w=$script:Yum['NameProofWork']
    if($null -ne $w){ $script:Yum['NameProofWork']=$null; try{ [void]$w.Ps.EndInvoke($w.Handle) }catch{}; try{ $w.Ps.Dispose() }catch{} }
    if($null -eq $script:Yum['NameProofsWanted'] -or $script:Yum['NameProofsWanted'].Count -eq 0){ return }
    $ps=[powershell]::Create()
    [void]$ps.AddScript({
        param($Wanted,$Proofs,[string]$File) try{ [void][YumRamBackground]::Enter() }catch{}
        . $File
        while($Wanted.Count){ foreach($k in @($Wanted.Keys)){ $Proofs[$k]=Read-YumNameProof -Path ([string]$Wanted[$k]); $Wanted.Remove($k) } }
    }).AddArgument($script:Yum['NameProofsWanted']).AddArgument($script:Yum['NameProofs']).AddArgument($script:YumPartClaimsFile)
    $script:Yum['NameProofWork']=@{Ps=$ps;Handle=$ps.BeginInvoke()}
}
function Test-YumSavedAnswersOld {
    # Q-140: are there saved answers from a version before 5.29.3? Those records don't say yet what the scan itself found.
    param([object[]]$Items=@())
    foreach($i in $Items){ if($null -ne $i -and $null -eq $i.PSObject.Properties['ScanRisk']){ return $true } }
    return $false
}
function Test-YumPartOfWindows {
    # Q-140: is something the scan protects a part of Windows itself (not a game, a hardware maker's program or a runtime)?
    param($Record)
    $g={param([string]$p) if($null -ne $Record -and $null -ne $Record.PSObject.Properties[$p]){[string]$Record.$p}else{''} }
    $why=& $g 'Reason'
    if($why -match '^(Part of Windows|Protected Windows/security service|Windows core process|Microsoft/Windows component|Built-in Windows component|Windows framework package)'){ return $true }
    return ((& $g 'Publisher') -match '^Microsoft' -and $why -match '^(Service reports it cannot be stopped|Security software)')
}
function Repair-YumSavedPart {
    # Q-140: a saved answer from before 5.29.3 about something that isn't running now, so the scan has no say of its own.
    # 'Corrected' = a part of Windows, it says "Keep" again. 'Drop' = it lies in the Windows folder, was called fine to turn off, and
    # nothing here can check that: it isn't kept, and the scan judges it anew when it runs. 'Stays' = everything else.
    # ServiceNames: this PC's services, shown name = its name in Windows.
    param($Saved,[hashtable]$ServiceNames=@{})
    $g={param([string]$p) if($null -ne $Saved.PSObject.Properties[$p]){$Saved.$p}else{$null} }
    if($null -ne $Saved.PSObject.Properties['ScanRisk'] -or [bool](& $g 'ManualOverride') -or [string](& $g 'Risk') -eq 'Protected'){ return 'Stays' }
    $src=[string](& $g 'Source'); $name=[string](& $g 'Name'); $path=[string](& $g 'Path'); $why=''
    if($src -eq 'Service'){
        $svc=[string]$ServiceNames[$name]
        if($svc -and $script:YumProtectedServices -contains $svc){ $why='Protected Windows/security service' }
        elseif($svc -and (Test-YumServiceOfWindows -ServiceName $svc -Path $path -Company ([string](& $g 'Publisher')))){ $why='Part of Windows' }
    }
    elseif($src -eq 'Process'){
        $claim=Get-YumPartClaim -Name $name -Path $path -Company ([string](& $g 'Publisher'))
        if($path -and $claim.Proven -and $claim.Kind -in 'Windows','Microsoft'){ $why=$(if($claim.Kind -eq 'Windows'){'Windows core process'}else{'Microsoft/Windows component'}) }
    }
    if(-not $why){
        if($src -in 'Service','Process' -and [string](& $g 'Risk') -in 'Candidate','Safe to Manage' -and $path -and (Get-YumPartPlace -Path $path).InWindows){ return 'Drop' }
        return 'Stays'
    }
    foreach($x in @(@('Risk','Protected'),@('ScanRisk','Protected'),@('ScanKeep',$true),@('Category','Windows System Components'),@('Placement','Windows System Components'),@('ActionLane','Protect; never manage automatically'),@('Recommendation','Protect; never manage automatically'),@('Reason',$why),@('ResearchReason','Part of Windows or protected - nothing to look up.'),@('ResearchStatus','Organized'),@('ResearchComplete',$true),@('ResearchExhausted',$true),@('ResearchErrorState',''))){ $Saved|Add-Member -NotePropertyName $x[0] -NotePropertyValue $x[1] -Force }
    return 'Corrected'
}
function Get-YumKeepRepairText {
    # Q-140: the line on "What's on my PC" after the update has put wrong saved advice right. '' = nothing was corrected.
    # Windows: how many of them are parts of Windows. Others: drivers, games and programs that others need. The words are QA's.
    param([int]$Windows,[int]$Others=0)
    $w=[math]::Max(0,$Windows); $o=[math]::Max(0,$Others)
    if($w+$o -eq 0){ return '' }
    if($o -eq 0){
        if($w -eq 1){ return 'We corrected wrong advice for 1 part of Windows. It says "Keep" again, so please leave it on.' }
        return ('We corrected wrong advice for {0} parts of Windows. They say "Keep" again, so please leave them on.' -f $w)
    }
    if($w -eq 0){
        if($o -eq 1){ return 'We corrected wrong advice for 1 item. It says "Keep" again, so please keep it.' }
        return ('We corrected wrong advice for {0} items, such as drivers or programs that others need. They say "Keep" again, so please keep them.' -f $o)
    }
    return ('We corrected wrong advice for {0} items, such as parts of Windows and drivers. They say "Keep" again, so please leave them on and keep them.' -f ($w+$o))
}
function Test-YumSavedAnswerFits {
    # Q-095: may a saved answer about a program replace what the scan just found? Not when the saved one is "Protected" and
    # the scan can't confirm that the program is what it says. Q-140: and not when the scan protects it (ScanKeep) and the saved
    # one says less, as 5.29.0 saved for the Windows firewall. What the user chose always stays.
    param($Record,$Saved)
    $g={param($o,[string]$p) if($null -ne $o -and $null -ne $o.PSObject.Properties[$p]){$o.$p}else{$null} }
    if([bool](& $g $Saved 'ManualOverride')){ return $true }
    if([bool](& $g $Record 'ScanKeep') -and [string](& $g $Saved 'Risk') -ne 'Protected'){ return $false }
    if(-not [bool](& $g $Record 'ClaimUnproven')){ return $true }
    return ([string](& $g $Saved 'Risk') -ne 'Protected')
}
