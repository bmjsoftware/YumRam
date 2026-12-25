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
function Test-YumDriverSigner {
    # Microsoft's signature for drivers of other makers (D-047, addendum 16): exactly this name, not one that only contains it.
    param([string]$Signer)
    $m=[regex]::Match($Signer,'(?i)(?:^|,\s*)CN=("[^"]+"|[^,]+)'); $name=$(if($m.Success){$m.Groups[1].Value.Trim('"')}else{$Signer})
    return ($name.Trim() -eq 'Microsoft Windows Hardware Compatibility Publisher')
}
function Test-YumKeepFound {
    # Did the program guide or a look-up find that something is a part of Windows, security or a driver? Not when only a scan said
    # so, by the thing's own word: 5.29.0 saved that with neither, or with "Existing protected classification" as its source.
    param($Record)
    $g={param([string]$p) if($null -ne $Record -and $null -ne $Record.PSObject.Properties[$p]){$Record.$p}else{$null} }
    if([string](& $g 'KnownApp')){ return $true }
    return [bool](@(& $g 'ResearchSources') -match '(?i)^YUMRAM program guide|driver|^Security software|^Windows system (service|component)|^Known Windows system|^Protected (Microsoft|Windows) process').Count
}
function Get-YumPartClaim {
    # 5.29.3 (Q-095): does a program say it is part of Windows, security software or a hardware maker's software, and is that
    # proven? Anyone can write "Intel" into a file as its company, or call a file svchost.exe. Proven = a valid signature by
    # such a maker (or Microsoft), or a folder of Windows that only an administrator can fill. A maker's folder in Program Files isn't enough.
    # Kind: '' (says nothing of the sort), Windows, Security, Hardware or Microsoft (in the Windows folder, with Microsoft as its
    # company). SignedBy: who validly signed it, '' = nobody.
    # DriverOnly: nothing but Microsoft's signature for drivers shows it. That confirms what the guide or a look-up found, and never
    # makes a "Keep" by itself (addendum 16).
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
    $byMicrosoft=($by -match '(?i)^Microsoft (Windows|Corporation)'); $driver=($by -and (Test-YumDriverSigner -Signer $Signer)); $only=$false
    $ownMicrosoft=($byMicrosoft -and $by -notmatch '(?i)Hardware Compatibility|Third Party')
    $kind='';$who='';$proven=$false
    if($n -match '(?i)^(Idle|System|Registry|smss|csrss|wininit|services|lsass|svchost|winlogon|dwm|explorer|sihost|ctfmon|RuntimeBroker|StartMenuExperienceHost|SearchHost|SearchIndexer|ShellExperienceHost|fontdrvhost|conhost|spoolsv|dllhost|WmiPrvSE)$'){
        $kind='Windows';$who='Windows';$proven=(-not $p -or $at.Place -in 'Windows','Store' -or $ownMicrosoft)
    }
    elseif($n -match $guards){ $kind='Security';$who='a security program';$proven=(-not $p -or ($by -match $guardSigners -and ($ownMicrosoft -or $driver -or -not $byMicrosoft))); $only=($p -and $driver -and $at.Place -ne 'Drivers') }   # Windows' own driver folder shows it, whatever its name (AMD Crash Defender)
    elseif($at.Place -eq 'Drivers'){ $kind='Hardware';$who='Windows'' drivers';$proven=$true }
    elseif($at.Place -eq 'Programs' -and $at.Rest -match '(?i)^([^\\]+\\)*?(nvidia|amd|intel|realtek|logitech|corsair)(?![a-z0-9])[^\\]*\\'){ $kind='Hardware';$who=$Matches[2].ToLowerInvariant();$proven=($by -match $makers -or $ownMicrosoft -or $driver); $only=$driver }   # Q-153: a setup program picks its folder itself
    elseif([string]$Company -match $makers){ $kind='Hardware';$who=$Matches[1];$proven=($by -match $makers -or $ownMicrosoft -or $driver); $only=$driver }
    elseif($by -match $makers){ $kind='Hardware';$who=$Matches[1];$proven=$true }
    elseif(($at.InWindows -or $at.Place -eq 'Store') -and [string]$Company -match 'Microsoft|Windows'){ $kind='Microsoft';$who='Microsoft';$proven=($ownMicrosoft -or $at.Place -eq 'Store' -or ($at.Place -eq 'Windows' -and $Signature -in '','Unknown')) }   # '' = its signature wasn't read
    $text=''
    if($kind -and -not $proven){
        $text=if($kind -in 'Hardware','Microsoft'){'It says it comes from {0}, but ' -f $who}else{'It is named like a part of {0}, but ' -f $who}
        $text+=if($by){'it is signed by {0}' -f $by}elseif($kind -eq 'Windows'){'it is not in the Windows folder and Microsoft''s signature is missing'}else{'a valid signature that shows this is missing'}
    }
    return [pscustomobject]@{Kind=$kind;Who=$who;Proven=$proven;DriverOnly=[bool]($proven -and $only);SignedBy=$by;Text=$text}
}
# Programs of Windows that are there to run something else. That one of them is Microsoft's says nothing about what it runs.
$script:YumRunners='^(cmd|powershell|powershell_ise|pwsh|rundll32|regsvr32|regsvcs|regasm|installutil|msbuild|wscript|cscript|mshta|msiexec|conhost|explorer|forfiles|pcalua|schtasks|at|wmic|dllhost|bash|wsl|wt|control|hh|runas|ftp|curl|certutil|bitsadmin|scriptrunner|cmstp|odbcconf|presentationhost|syncappvpublishingserver|appvlp|mavinject|ie4uinit)\.exe$'
# Programs of other makers that run whatever file or folder they're given: their signature doesn't say who made that.
$script:YumHosts='^(javaw?|node|deno|bun|pythonw?[\d.]*|py|pyw|perl|wperl|ruby|rubyw|php|php-cgi|php-win|dotnet|electron|autohotkey\w*|autoit3\w*|lua\w*|tclsh\w*|wish\w*|r|rscript|julia)\.exe$'
# These start a program that is written somewhere else, so there is often nothing behind them in the command.
$script:YumStarters='^(nssm|srvany|winsw)[^\\]*\.exe$'
function Test-YumRunsSomethingElse {
    # Q-141, Q-143: does the command of a service or a start-up entry use a program of Windows to run something else ("cmd /c ...",
    # "rundll32 x.dll,Start"), or hand it another file? Two of Windows' own services look like that and are named here.
    # -ByWindows: only the first; "Update.exe --processStart App.exe" is a program that starts its own.
    # -DataIsFine: a program may be given a folder or a file that isn't a program, such as its settings or its log.
    param([string]$Command,[switch]$ByWindows,[switch]$DataIsFine)
    $plain=(Get-YumPlainPath -Path $Command).Replace('/','\')
    $m=[regex]::Match($plain,'(?i)^.*?([^\\"]+?\.(exe|com|cmd|bat|scr))(?=$|[\s",])'); if(-not $m.Success){ return $false }
    $file=$m.Groups[1].Value.Trim(); $rest=$plain.Substring($m.Length).Trim(' ','"',',')
    if($file -eq 'msiexec.exe' -and $rest -eq '\V'){ return $false }                                                      # Windows Installer
    if($file -eq 'dllhost.exe' -and $rest -eq '\Processid:{02D4B3F1-FD88-11D1-960D-00805FC79235}'){ return $false }       # COM+ System Application
    if($file -match '(?i)\.(com|cmd|bat|scr)$' -or $file -match ('(?i)'+$script:YumRunners)){ return $true }
    if($ByWindows){ return $false }
    if($DataIsFine){ return ($file -match ('(?i)'+$script:YumStarters) -or ($file -match ('(?i)'+$script:YumHosts) -and $rest -ne '') -or $rest -match '(?i)\\\\|https?:|\.(exe|dll|com|cmd|bat|scr|ps1|psm1|vbs|vbe|js|jse|wsf|hta|msi|cpl|lnk|url|jar|py)\b') }
    return ($rest -match '(?i)[a-z]:\\|\\\\|https?:|%[^%\s]+%|\.(exe|dll|com|cmd|bat|scr|ps1|psm1|vbs|vbe|js|jse|wsf|hta|msi|cpl|lnk|url|jar|py)\b')
}
# Where Microsoft Defender keeps its programs; only Windows itself can write there.
$script:YumDefenderPlace=([Environment]::GetFolderPath('CommonApplicationData')+'\Microsoft\Windows Defender\').ToLowerInvariant()
function Test-YumWindowsFile {
    # Q-141 (D-047): is a file part of Windows itself? It lies where only an administrator puts files, and it's validly signed as
    # Windows ("Microsoft Windows"; Office, Edge and hardware makers' drivers are signed with other names), or by Microsoft inside
    # the Windows folder. The maker's name in a file counts for nothing: whoever makes the file writes it (addendum 2 b).
    param([string]$Path,[string]$Signature='',[string]$Signer='')
    $at=Get-YumPartPlace -Path $Path; if(-not $at.Path){ return $false }
    $inside=($at.InWindows -and $at.Path -notmatch $script:YumOpenInWindows)
    if(-not ($inside -or ($at.Place -and -not $at.InWindows) -or $at.Path.StartsWith($script:YumDefenderPlace,[StringComparison]::Ordinal))){ return $false }
    return ($Signature -eq 'Valid' -and $Signer -match $(if($inside){'(?i)(^|CN=)Microsoft (Windows( Publisher)?|Corporation)(,|$)'}else{'(?i)(^|CN=)Microsoft Windows( Publisher)?(,|$)'}))
}
$script:YumFileProofs=[hashtable]::Synchronized(@{})
function Get-YumFileProof {
    # Who signed a file, read once while the file stays the same. Status '' = there is no such file.
    param([string]$Path)
    $none=[pscustomobject]@{Status='';By=''}
    if($Path -notmatch '(?i)^[a-z]:\\'){ return $none }
    try{ $f=New-Object IO.FileInfo($Path); if(-not $f.Exists){ return $none }; $key='{0}|{1}|{2}' -f $Path.ToLowerInvariant(),$f.Length,$f.LastWriteTimeUtc.Ticks }catch{ return $none }
    $o=$script:YumFileProofs[$key]; if($null -ne $o){ return $o }
    $o=Read-YumNameProof -Path $Path
    if($o.Status -ne 'Failed'){ if($script:YumFileProofs.Count -gt 3000){ $script:YumFileProofs.Clear() }; $script:YumFileProofs[$key]=$o }
    return $o
}
function Get-YumServiceCommand {
    # What a service starts, from its own registration. For services that hide it from an ordinary user. '' = not to be read.
    param([string]$ServiceName)
    if([string]::IsNullOrWhiteSpace($ServiceName)){ return '' }
    try{ return [string][Microsoft.Win32.Registry]::GetValue('HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\'+$ServiceName,'ImagePath','') }catch{ return '' }
}
function Get-YumServiceDllPath {
    # The file of a service that runs inside Windows' svchost.exe. '' = none is written there, '?' = it may not be read (whoever
    # makes a service can hide it). A service made for one sign-in ("..._18fc80") is described under its template's name.
    param([string]$ServiceName)
    $hidden=$false
    foreach($n in @(@($ServiceName,($ServiceName -replace '_[0-9a-fA-F]{4,8}$','')) | Select-Object -Unique)){
        foreach($sub in '\Parameters',''){
            $v=''; try{ $v=[string][Microsoft.Win32.Registry]::GetValue(('HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\{0}{1}' -f $n,$sub),'ServiceDll','') }catch{ $hidden=$true }
            if($v){ return (Get-YumPlainPath -Path $v) }
        }
    }
    return $(if($hidden){'?'}else{''})
}
function Test-YumServiceOfWindows {
    # Q-141 (D-047): is a service part of Windows? One that runs inside svchost.exe is only that if its own file is, too. A service
    # that hides its command from an ordinary user is looked up in its registration; hiding it is no proof.
    # -Signature and -Signer: of the program in -Path when the caller has them, else they're read here.
    param([string]$ServiceName,[string]$Path,[string]$Signature='',[string]$Signer='')
    if([string]::IsNullOrWhiteSpace($Path)){ $Path=Get-YumServiceCommand -ServiceName $ServiceName; $Signature='' }
    if([string]::IsNullOrWhiteSpace($Path) -or (Test-YumRunsSomethingElse -Command $Path)){ return $false }
    $file=(Get-YumPartPlace -Path $Path).Path
    if($Signature -in '','Unknown'){ $by=Get-YumFileProof -Path $file; $Signature=[string]$by.Status; $Signer=[string]$by.By }
    if(-not (Test-YumWindowsFile -Path $file -Signature $Signature -Signer $Signer)){ return $false }
    if($file -notmatch '\\svchost\.exe$'){ return $true }
    $dll=Get-YumServiceDllPath -ServiceName $ServiceName; if(-not $dll){ return $false }   # all of Windows' own have one (Q-153)
    $by=Get-YumFileProof -Path $dll
    return [bool](Test-YumWindowsFile -Path $dll -Signature ([string]$by.Status) -Signer ([string]$by.By))
}
function Get-YumStartupEntryProof {
    # Who signed the program a start-up entry starts. Status '' = there is none to look at: a shortcut, a file that isn't there, or
    # a program of Windows that runs something else.
    param([string]$Command)
    if([string]::IsNullOrWhiteSpace($Command) -or (Test-YumRunsSomethingElse -Command $Command -ByWindows)){ return [pscustomobject]@{Status='';By=''} }
    $file=(Get-YumPartPlace -Path $Command).Path
    if($file -notmatch '^[a-z]:\\.+\.exe$'){ return [pscustomobject]@{Status='';By=''} }
    return (Get-YumFileProof -Path $file)
}
function Test-YumStartupEntryOfWindows {
    # Q-143: is a start-up entry a part of Windows? Only the file it starts decides: where it lies and who signed it. Its name and
    # the rest of its command are written by the program itself. -Proof is for tests (else the signature is read now).
    param([string]$Command,$Proof)
    if([string]::IsNullOrWhiteSpace($Command) -or (Test-YumRunsSomethingElse -Command $Command)){ return $false }
    $file=(Get-YumPartPlace -Path $Command).Path
    if($file -notmatch '^[a-z]:\\.+\.exe$'){ return $false }
    if($null -eq $Proof){ $Proof=Get-YumFileProof -Path $file }
    return [bool](Test-YumWindowsFile -Path $file -Signature ([string]$Proof.Status) -Signer ([string]$Proof.By))
}
function Test-YumStartupAppOfWindows {
    # Q-161: the same for a row of the page "Startup apps". The row's Kind doesn't count: it says "Windows" for the folder alone (QA).
    # The signature is only read for a file in the Windows folder.
    param($App)
    if(-not (Get-YumPartPlace -Path ([string]$App.ExePath)).InWindows){ return $false }
    return (Test-YumStartupEntryOfWindows -Command $(if([string]$App.Command){[string]$App.Command}else{[string]$App.ExePath}))
}
function Test-YumFileIdentified {
    # Is a file identified by something a program can't fake: a valid signature, or its place in a Store package? Windows checks
    # the signature of the whole package and closes that folder to everybody, but the files in it often have none of their own.
    param([string]$Path,[string]$Status)
    if($Status -eq 'Valid'){ return $true }
    if($Status -ne 'NotSigned'){ return $false }
    $dir=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'WindowsApps'
    return ((Get-YumPartPlace -Path $Path).Path.StartsWith($dir+'\',[StringComparison]::OrdinalIgnoreCase))
}
function Test-YumMakerSigned {
    # D-047, addenda 13 and 15: is a file validly signed by a maker of hardware that YUMRAM knows? The makers are those the look-up knows.
    # Read from the signature only, never from a name: it confirms a "Keep" that a look-up found, it doesn't make one. Microsoft's
    # "Hardware Compatibility Publisher" counts too, as a written exception (addendum 16): drivers of other makers that Microsoft signs.
    param([string]$Signature,[string]$Signer)
    if($Signature -ne 'Valid' -or [string]::IsNullOrWhiteSpace($Signer)){ return $false }
    if(Test-YumDriverSigner -Signer $Signer){ return $true }
    $by=@([regex]::Matches($Signer,'(?i)(?:^|,\s*)(?:CN|O)=("[^"]+"|[^,]+)') | ForEach-Object { $_.Groups[1].Value.Trim('"') }) -join ' / '
    if(-not $by){ $by=$Signer.Trim() }
    return ($by -match '(?i)(?<![a-z0-9])(nvidia|advanced micro devices|amd|intel|realtek|logitech|corsair|razer|asus|asustek|micro-star|msi|dolby|dts|synaptics|elan micro-?electronics?|qualcomm|broadcom|rivet networks|mediatek|dell|hp inc|hewlett[- ]packard|lenovo|conexant|cirrus logic)(?![a-z0-9])')
}
function Set-YumMicrosoftSigned {
    # Is a program's or service's file signed by Microsoft? The scan and the look-ups ask, in the background: a big file takes a
    # while. The window only reads what is written on the record here. -Info: what the scan has read about the file already.
    param($Record,$Info=$null)
    if($null -eq $Record -or [string]$Record.Source -notin 'Process','Service' -or $null -ne $Record.PSObject.Properties['MicrosoftSigned']){ return }
    if($null -ne $Info -and [string]$Info.Signature -notin '','Unknown'){ $o=[pscustomobject]@{Status=[string]$Info.Signature;By=[string]$Info.Signer} }
    else{ $o=Get-YumFileProof -Path (Get-YumPartPlace -Path ([string]$Record.Path)).Path }
    $Record|Add-Member -NotePropertyName MicrosoftSigned -NotePropertyValue ([bool]($o.Status -eq 'Valid' -and [string]$o.By -match '^Microsoft(?![a-z])')) -Force
    if($null -eq $Record.PSObject.Properties['FileSigned'] -or $null -eq $Record.FileSigned){ $Record|Add-Member -NotePropertyName FileSigned -NotePropertyValue ([bool](Test-YumFileIdentified -Path ([string]$Record.Path) -Status ([string]$o.Status))) -Force }
    if([string]$Record.Source -eq 'Process' -and $null -eq $Record.PSObject.Properties['DriverOnly']){ $Record|Add-Member -NotePropertyName DriverOnly -NotePropertyValue ([bool]($o.Status -eq 'Valid' -and (Test-YumDriverSigner -Signer ([string]$o.By)) -and (Get-YumPartPlace -Path ([string]$Record.Path)).Place -ne 'Drivers')) -Force }
    # A service brings its own answer: inside svchost.exe the file to look at is another one.
    if([string]$Record.Source -eq 'Process' -and $null -eq $Record.PSObject.Properties['MakerShown']){ $Record|Add-Member -NotePropertyName MakerShown -NotePropertyValue ([bool]((Test-YumMakerSigned -Signature ([string]$o.Status) -Signer ([string]$o.By)) -and -not ($null -ne $Record.PSObject.Properties['ClaimUnproven'] -and [bool]$Record.ClaimUnproven))) -Force }
}
function Get-YumServiceOwnFile {
    # The file a service is really made of. For one inside svchost.exe that is its own DLL, not Microsoft's svchost.exe. '' = not
    # known: it hides that, or it uses a program of Windows or another starter to run something else.
    param([string]$ServiceName,[string]$Path)
    if([string]::IsNullOrWhiteSpace($Path)){ $Path=Get-YumServiceCommand -ServiceName $ServiceName }
    if([string]::IsNullOrWhiteSpace($Path) -or (Test-YumRunsSomethingElse -Command $Path -DataIsFine)){ return '' }
    $file=(Get-YumPartPlace -Path $Path).Path
    if($file -match '\\svchost\.exe$'){ $file=$(if($ServiceName){[string](Get-YumServiceDllPath -ServiceName $ServiceName)}else{''}); if($file -eq '?'){ $file='' } }
    return $file
}
function Test-YumServiceFileSigned {
    # Is the file of a service validly signed, by whoever? For one inside svchost.exe its own file counts, not Microsoft's; a
    # service that uses a program of Windows to run something else shows nothing. Its own log or settings in the command are fine
    # (NVIDIA's and Google's services have them).
    param([string]$ServiceName,[string]$Path)
    $file=Get-YumServiceOwnFile -ServiceName $ServiceName -Path $Path; if(-not $file){ return $false }
    return [bool](Test-YumFileIdentified -Path $file -Status ([string](Get-YumFileProof -Path $file).Status))
}
function Get-YumAdviceCase {
    # D-047, addendum 4: things that said "Keep" only by their own word: a name, a folder, what they report about themselves, or being
    # in front when YUMRAM looked. '' = none of them. It decides the label and its text only; automatic care never reads it.
    # NoStop: a service that says it can't be stopped. Front: the program in front. Game: a running program that looks like a game.
    # GameApp: an installed one. OwnApp: an app of Microsoft's that Windows lets people remove. What a person chose by hand stays.
    param($Record)
    $g={param([string]$p) if($null -ne $Record -and $null -ne $Record.PSObject.Properties[$p]){$Record.$p}else{$null} }
    if([bool](& $g 'ManualOverride')){ return '' }
    $case=[string](& $g 'Case'); $src=[string](& $g 'Source'); $game=([string](& $g 'Category') -match '(?i)game' -or [string](& $g 'Advice') -eq 'Game')
    if([string](& $g 'Advice') -eq 'Keep' -and -not $game){ return '' }   # the program guide, shown by its signature or place
    if($src -eq 'Service'){ return $(if($case -eq 'NoStop' -and [string](& $g 'Risk') -ne 'Protected'){'NoStop'}elseif($game){'Service'}else{''}) }
    if($src -eq 'Process'){ return $(if($case){$case}elseif($game){'Game'}else{''}) }
    if($src -eq 'Startup'){ return '' }
    if($game -or $case -eq 'GameApp'){ return 'GameApp' }
    if($src -eq 'App' -and [string](& $g 'Risk') -ne 'Protected' -and ([string](& $g 'Path') -match '(?i)_(8wekyb3d8bbwe|cw5n1h2txyewy)$' -or [string](& $g 'Publisher') -match '^Microsoft(?![a-z])')){ return 'OwnApp' }
    return ''
}
function Test-YumKeepNotShown {
    # Q-153 (D-047, addendum 9): "Keep" on a page is earned now, not by an answer saved earlier or by what a look-up makes of a name.
    # It is earned when today's scan protects the service or program (a part of Windows; the maker's signature for the guide, security
    # and hardware), or MakerShown: signed by a maker YUMRAM knows, so a look-up or a saved answer may say it. Just anybody isn't enough. A game isn't meant
    # here (it never says "Keep" by itself), nor a program that hides its path: a look-up checks that one through Windows.
    # DriverOnly: Microsoft's signature for drivers confirms only what the guide or a look-up found (addendum 16). -From: the saved answer.
    param($Record,[string]$Risk,[string]$Category,$From=$Record)
    $g={param([string]$p) if($null -ne $Record -and $null -ne $Record.PSObject.Properties[$p]){$Record.$p}else{$null} }
    if($Risk -ne 'Protected' -or $Category -match '(?i)game' -or [string](& $g 'ScanRisk') -in '','Protected'){ return $false }
    $src=[string](& $g 'Source'); if($src -ne 'Service' -and -not ($src -eq 'Process' -and [string](& $g 'Path'))){ return $false }
    return (-not [bool](& $g 'MakerShown') -or ([bool](& $g 'DriverOnly') -and -not (Test-YumKeepFound -Record $From)))
}
function Limit-YumMicrosoftAdvice {
    # Q-141 (D-047): what YUMRAM may say about something, whatever a look-up found. What the person chose by hand stays.
    # 1. "Turn off is fine" is never said about something made by Microsoft (by the maker shown, or by the valid signature on its
    #    file: the Azure Guest Agent shows another name), something in the Windows folder, or a service whose maker isn't known: it could be a part of Windows that YUMRAM doesn't know. It says "Your call". There is no list of
    #    exceptions; each one needs a source and QA's check first.
    # 2. A start-up entry says "Keep" when the scan found that it starts a part of Windows (Q-143). Otherwise "Your call" when its
    #    program is identified: a look-up named it, or its file is validly signed. If not, "Careful" (addendum 3). What a look-up
    #    calls a game, security or a driver only by the entry's own words isn't identified by that.
    # 3. An app of Microsoft's that Windows lets people remove says "Your call", not "Keep". For the other apps only the scan can
    #    say "Keep" (it knows the maker the Store checked); a look-up also counts words like "game" in a name.
    # 4. "Keep" for a service or program only when today's scan shows it (Test-YumKeepNotShown).
    param($Record)
    if($null -eq $Record){ return }
    $g={param([string]$p) if($null -ne $Record.PSObject.Properties[$p]){$Record.$p}else{$null} }
    if([bool](& $g 'ManualOverride')){ return }
    $by=([string](& $g 'Publisher')).Trim(); $src=[string](& $g 'Source'); $risk=[string](& $g 'Risk'); $path=[string](& $g 'Path')
    $microsoft=($by -match '^(Microsoft|Windows)(?![a-z])'); $say=''
    if(Test-YumKeepNotShown -Record $Record -Risk $risk -Category ([string](& $g 'Category'))){
        $Record.Risk='Review'; $Record|Add-Member -NotePropertyName Advice -NotePropertyValue '' -Force
        if([string](& $g 'Category') -match '(?i)security|windows|driver|hardware|protected'){ $Record.Category=$(if($src -eq 'Service'){'Services'}else{'Identified Applications'}) }
        return
    }
    if($src -eq 'Startup'){
        $keep=([bool](& $g 'ScanKeep') -or ([string](& $g 'ScanRisk') -eq 'Protected' -and [string](& $g 'Reason') -match '^Part of Windows'))
        $is=[string](& $g 'Category'); $named=($is -in 'Startup Inventory','Identified Applications','User Background Apps' -and -not (Test-YumRunsSomethingElse -Command $path -ByWindows))   # knowing cmd.exe says nothing about what it runs
        $say=$(if($keep){'Keep'}elseif($risk -eq 'Unknown' -or $is -match '(?i)^unknown'){'Careful'}elseif($named -or [bool](& $g 'StartSigned')){'YourCall'}else{'Careful'})
        if($say -eq 'Careful'){
            $Record.Risk='Unknown'; $Record|Add-Member -NotePropertyName Advice -NotePropertyValue '' -Force
            if($is -match '(?i)game|security|windows|driver|protected'){ $Record.Category='Unknown / Quarantine' }
            return
        }
    }
    elseif($src -eq 'App' -and [string](& $g 'ScanRisk') -ne 'Protected' -and ($risk -eq 'Protected' -or [string](& $g 'Advice') -in 'Keep','Game' -or
        ($risk -in 'Candidate','Safe','Safe to Manage' -and ($microsoft -or $path -match '(?i)_(8wekyb3d8bbwe|cw5n1h2txyewy)$')))){ $say='YourCall' }
    if($src -eq 'App' -and $say -eq 'YourCall' -and ([string](& $g 'Category') -match '(?i)game' -or [string](& $g 'Advice') -eq 'Game')){ $Record|Add-Member -NotePropertyName Case -NotePropertyValue 'GameApp' -Force }   # its text says so
    if($say){
        $Record.Risk=$(if($say -eq 'Keep'){'Protected'}else{'Review'})
        $Record|Add-Member -NotePropertyName Advice -NotePropertyValue $say -Force
        if($say -eq 'YourCall' -and [string](& $g 'Category') -match '(?i)game|unknown|security|windows|driver|protected'){ $Record.Category=$(if($src -eq 'Startup'){'Startup Inventory'}else{'Identified Applications'}) }
        if($say -eq 'Keep' -and [string](& $g 'Category') -match '(?i)game|unknown'){ $Record.Category='Windows System Components' }
        return
    }
    if($risk -notin 'Candidate','Safe','Safe to Manage'){ return }
    if($microsoft -or ($src -eq 'Service' -and $by -in '','Unknown') -or ($src -in 'Process','Service' -and $path -and (Get-YumPartPlace -Path $path).InWindows)){ $Record.Risk='Review'; return }
    # Not asked yet (an answer of an older version about something that isn't running): "Your call" until the next scan or look-up.
    if($src -in 'Process','Service'){ $signed=& $g 'MicrosoftSigned'; if($null -eq $signed -or [bool]$signed){ $Record.Risk='Review' } }
}
function Test-YumKnownAppShown {
    # Q-095 (QA): is a program the one from the program guide it is named after? Shown by a valid signature (by that maker, where
    # the guide's name says who it is). Where it lies shows nothing (Q-153): a setup program picks the folder and the name itself.
    param([string]$Label,[string]$Signature='',[string]$Signer='')
    if($Signature -ne 'Valid' -or [string]::IsNullOrWhiteSpace($Signer)){ return $false }
    # 5.29.3 (Q-113): the names of the running-programs guide too. A name without a maker here takes any valid signature.
    $maker=[string]@($(switch -Regex ($Label){ '^ASUS|^MyASUS'{'asus'}; '^HP |^OMEN'{'\bhp\b|hewlett|bromium'}; '^Roblox( Studio| Crash Handler| Launcher)?$'{'roblox'}; 'VB-Audio|^VoiceMeeter'{'vb-audio|burel'}
        '^NVIDIA'{'nvidia'}; '^AMD '{'advanced micro devices|\bamd\b'}; '^Logitech'{'logitech'}; '^Corsair'{'corsair'}; '^Razer'{'razer'}; '^Realtek'{'realtek'}; '^MSI '{'micro-star|\bmsi\b'}
        '^Google Chrome$'{'google'}; '^Mozilla'{'mozilla'}; '^Opera'{'opera'}; '^Brave$'{'brave'}; '^Discord$'{'discord'}; '^Steam'{'valve'}; '^Epic Games'{'epic games'}; '^Battle\.net$'{'blizzard'}; '^EA app$'{'electronic arts'}
        '^Spotify$'{'spotify'}; '^Slack$'{'slack|salesforce'}; '^Zoom$'{'zoom'}; '^Claude$'{'anthropic'}; '^Overwolf'{'overwolf'}; '^Microsoft |^Windows |^OneDrive$|^Edge |^Phone Link$|^Visual Studio Code$|^PowerShell'{'microsoft'}; default{'.'} }))[0]
    return ($Signer -match ('(?i)'+$maker) -or (Test-YumDriverSigner -Signer $Signer))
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
    return [bool](Test-YumKnownAppShown -Label $Label -Signature ([string]$Proof.Status) -Signer ([string]$Proof.By))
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
        $fits=$(if($Kind -eq 'Windows'){ $microsoft }elseif($Kind -eq 'Security'){ $microsoft -or (Get-YumPartClaim -Name $Name -Path $Path -Company '' -Signature 'Valid' -Signer $by).Proven }else{ Test-YumKnownAppShown -Label $Label -Signature 'Valid' -Signer $by })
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
function Get-YumScanReason {
    # What the scan recognized, also for something that isn't running now: its Reason then only says "Saved earlier" (Q-161).
    param($Record)
    $g={param([string]$p) if($null -ne $Record -and $null -ne $Record.PSObject.Properties[$p]){[string]$Record.$p}else{''} }
    $why=& $g 'Reason'; $kept=& $g 'ScanReason'
    if($kept -and ($why -eq '' -or $why -match '^Saved earlier')){ return $kept }
    return $why
}
function Set-YumSavedReason {
    # Something saved that isn't running now: says so, and keeps what the scan recognized.
    param($Saved)
    $why=Get-YumScanReason -Record $Saved
    if($why -and $why -notmatch '^Saved earlier'){ $Saved|Add-Member -NotePropertyName ScanReason -NotePropertyValue $why -Force }
    $Saved|Add-Member -NotePropertyName Reason -NotePropertyValue 'Saved earlier; not running or installed right now.' -Force
}
function Test-YumPartOfWindows {
    # Q-140: is something the scan protects a part of Windows itself (not a game, a hardware maker's program or a runtime)?
    param($Record)
    $g={param([string]$p) if($null -ne $Record -and $null -ne $Record.PSObject.Properties[$p]){[string]$Record.$p}else{''} }
    $why=Get-YumScanReason -Record $Record
    if($why -match '^(Part of Windows|Protected Windows/security service|Windows core process|Microsoft/Windows component|Built-in Windows component|Windows framework package)'){ return $true }
    return ((& $g 'Publisher') -match '^Microsoft' -and $why -match '^(Service reports it cannot be stopped|Security software)')
}
function Get-YumSavedPartReason {
    # Why something saved, a service or a program that isn't running now, is a part of Windows; '' = nothing shows that it is.
    param($Saved,[hashtable]$ServiceNames=@{})
    $g={param([string]$p) if($null -ne $Saved.PSObject.Properties[$p]){$Saved.$p}else{$null} }
    $src=[string](& $g 'Source'); $name=[string](& $g 'Name'); $path=[string](& $g 'Path'); $why=''
    if($src -eq 'Service'){
        $svc=[string]$ServiceNames[$name]
        if($svc -and $script:YumProtectedServices -contains $svc){ $why='Protected Windows/security service' }
        elseif($svc -and (Test-YumServiceOfWindows -ServiceName $svc -Path $path)){ $why='Part of Windows' }
    }
    elseif($src -eq 'Process'){
        $by=Get-YumFileProof -Path (Get-YumPartPlace -Path $path).Path
        $claim=Get-YumPartClaim -Name $name -Path $path -Company ([string](& $g 'Publisher')) -Signature ([string]$by.Status) -Signer ([string]$by.By)
        if($path -and $claim.Proven -and $claim.Kind -in 'Windows','Microsoft'){ $why=$(if($claim.Kind -eq 'Windows'){'Windows core process'}else{'Microsoft/Windows component'}) }
    }
    return $why
}
function Set-YumPartKeep {
    # A part of Windows says "Keep" (again).
    param($Saved,[string]$Why)
    foreach($x in @(@('Risk','Protected'),@('ScanRisk','Protected'),@('ScanKeep',$true),@('Category','Windows System Components'),@('Placement','Windows System Components'),@('ActionLane','Protect; never manage automatically'),@('Recommendation','Protect; never manage automatically'),@('Reason',$why),@('ResearchReason','Part of Windows or protected - nothing to look up.'),@('ResearchStatus','Organized'),@('ResearchComplete',$true),@('ResearchExhausted',$true),@('ResearchErrorState',''))){ $Saved|Add-Member -NotePropertyName $x[0] -NotePropertyValue $x[1] -Force }
}
function Test-YumPartChoiceOpen {
    # D-047, addendum 4: the person marked a part of Windows as something else, the page then didn't say "Keep" or "Careful", and they
    # haven't answered the notice about it yet. A later choice for the same thing is a new one (it has another time).
    param($Record)
    $g={param([string]$p) if($null -ne $Record -and $null -ne $Record.PSObject.Properties[$p]){$Record.$p}else{$null} }
    if(-not [bool](& $g 'ManualOverride') -or -not [bool](& $g 'PartWindows')){ return $false }
    if([string](& $g 'PartAnswered') -eq ('answered '+[string](& $g 'ManualOrganizationUpdated'))){ return $false }
    return ((Get-YumRecordAdvice -Record $Record).Label -notin 'Keep','Careful')
}
function Test-YumSavedKeepShown {
    # Q-153: "Keep", saved by a version before 5.29.3, about a service or program that isn't running now. Does anything but its own
    # word show it: a part of Windows, or the signature of the maker it names (security, hardware, a program from the guide)? A valid
    # signature of just anybody isn't enough (addendum 9): it is judged anew when it runs.
    param($Saved,[hashtable]$ServiceNames=@{})
    $g={param([string]$p) if($null -ne $Saved.PSObject.Properties[$p]){[string]$Saved.$p}else{''} }
    if(Get-YumSavedPartReason -Saved $Saved -ServiceNames $ServiceNames){ return $true }
    $name=& $g 'Name'; $path=& $g 'Path'; $by=& $g 'Publisher'; $svc=''
    if((& $g 'Source') -eq 'Service'){ $svc=[string]$ServiceNames[$name]; $file=Get-YumServiceOwnFile -ServiceName $svc -Path $path; if(-not $file){ return $false } }
    else{ $file=(Get-YumPartPlace -Path $path).Path }
    $proof=Get-YumFileProof -Path $file
    $claim=Get-YumPartClaim -Name $name -Path $file -Company $by -Signature ([string]$proof.Status) -Signer ([string]$proof.By)
    # Microsoft's signature for drivers alone confirms only what the guide or a look-up found (addendum 16).
    $found=((Get-YumPartPlace -Path $file).Place -eq 'Drivers' -or [string]$proof.Status -ne 'Valid' -or -not (Test-YumDriverSigner -Signer ([string]$proof.By)) -or (Test-YumKeepFound -Record $Saved))
    if($claim.Proven -and $claim.Kind -in 'Security','Hardware' -and $found){ return $true }
    $known=Get-YumKnownApp -Name $(if($svc){$svc}else{$name}) -Path $(if($svc){$name}else{$path}) -Publisher $by   # as in the scan: signed by somebody else isn't enough
    if($null -ne $known -and ($known.Risk -eq 'Protected' -or $known.Advice -eq 'Keep')){ return [bool](Test-YumKnownAppShown -Label $known.Label -Signature ([string]$proof.Status) -Signer ([string]$proof.By)) }
    if($claim.Kind -in 'Security','Hardware'){ return $false }   # it names a maker, and that one didn't sign it
    return [bool]($found -and (Test-YumMakerSigned -Signature ([string]$proof.Status) -Signer ([string]$proof.By)))
}
function Repair-YumSavedPart {
    # Q-140: a saved answer from before 5.29.3 about something that isn't running now, so the scan has no say of its own.
    # 'Corrected' = a part of Windows, it says "Keep" again. 'Drop' = it lies in the Windows folder, was called fine to turn off, and
    # nothing here can check that: it isn't kept, and the scan judges it anew when it runs. The same for a saved "Keep" of a service
    # or program that only its own word shows (Q-153). 'Stays' = everything else.
    # ServiceNames: this PC's services, shown name = its name in Windows.
    param($Saved,[hashtable]$ServiceNames=@{})
    $g={param([string]$p) if($null -ne $Saved.PSObject.Properties[$p]){$Saved.$p}else{$null} }
    if($null -ne $Saved.PSObject.Properties['ScanRisk'] -or [bool](& $g 'ManualOverride')){ return 'Stays' }
    $src=[string](& $g 'Source')
    if([string](& $g 'Risk') -eq 'Protected'){
        if($src -in 'Service','Process' -and [string](& $g 'Category') -notmatch '(?i)game'){
            $part=Get-YumSavedPartReason -Saved $Saved -ServiceNames $ServiceNames   # Q-161: older versions didn't keep that it is a part of Windows
            if($part){ $Saved|Add-Member -NotePropertyName ScanReason -NotePropertyValue $part -Force; return 'Stays' }
        }
        if($src -notin 'Service','Process' -or [string](& $g 'Category') -match '(?i)game' -or (Test-YumSavedKeepShown -Saved $Saved -ServiceNames $ServiceNames)){ return 'Stays' }
        return 'Drop'
    }
    $path=[string](& $g 'Path'); $why=Get-YumSavedPartReason -Saved $Saved -ServiceNames $ServiceNames
    if(-not $why){
        if($src -in 'Service','Process' -and [string](& $g 'Risk') -in 'Candidate','Safe to Manage' -and $path -and (Get-YumPartPlace -Path $path).InWindows){ return 'Drop' }
        return 'Stays'
    }
    Set-YumPartKeep -Saved $Saved -Why $why
    return 'Corrected'
}
function Get-YumKeepRepairText {
    # Q-140: the line on "What's on my PC" after the update has put wrong saved advice right. '' = nothing was corrected.
    # Windows: how many of them are parts of Windows. Others: drivers, games and programs that others need. The words are QA's.
    param([int]$Windows,[int]$Others=0)
    $w=[math]::Max(0,$Windows); $o=[math]::Max(0,$Others)
    if($w+$o -eq 0){ return '' }
    if($o -eq 0){
        if($w -eq 1){ return 'We corrected wrong advice for 1 part of Windows. It now says "Keep", so please leave it on.' }
        return ('We corrected wrong advice for {0} parts of Windows. They now say "Keep", so please leave them on.' -f $w)
    }
    if($w -eq 0){
        if($o -eq 1){ return 'We corrected wrong advice for 1 item. It now says "Keep", so please keep it.' }
        return ('We corrected wrong advice for {0} items, such as drivers or programs that others need. They now say "Keep", so please keep them.' -f $o)
    }
    return ('We corrected wrong advice for {0} items, such as parts of Windows and drivers. They now say "Keep", so please leave them on and keep them.' -f ($w+$o))
}
function Test-YumSavedAnswerFits {
    # Q-095: may a saved answer about a program replace what the scan just found? Not when the saved one is "Protected" and
    # the scan can't confirm that the program is what it says. Q-140: and not when the scan protects it (ScanKeep) and the saved
    # one says less, as 5.29.0 saved for the Windows firewall. What the user chose always stays.
    param($Record,$Saved)
    $g={param($o,[string]$p) if($null -ne $o -and $null -ne $o.PSObject.Properties[$p]){$o.$p}else{$null} }
    if([bool](& $g $Saved 'ManualOverride')){ return $true }
    if([bool](& $g $Record 'ScanKeep') -and [string](& $g $Saved 'Risk') -ne 'Protected'){ return $false }
    # Saved while the program was in front, or the game being played: that isn't so any more.
    if([string](& $g $Saved 'Risk') -eq 'Protected' -and [string](& $g $Record 'ScanRisk') -notin '','Protected' -and ([string](& $g $Saved 'Case') -eq 'Front' -or [string](& $g $Saved 'Reason') -match '^(Foreground application|Active game)')){ return $false }
    # Q-153: a saved "Keep" that today's scan doesn't give would stay for good. "Identify all again" leaves out what is protected already.
    if(Test-YumKeepNotShown -Record $Record -Risk ([string](& $g $Saved 'Risk')) -Category ([string](& $g $Saved 'Category')) -From $Saved){ return $false }
    if(-not [bool](& $g $Record 'ClaimUnproven')){ return $true }
    return ([string](& $g $Saved 'Risk') -ne 'Protected')
}
