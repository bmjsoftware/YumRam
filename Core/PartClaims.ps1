#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# Is a program what it says it is? Loaded by Core\Scanner.ps1 and Core\Research.ps1 themselves: What's on my PC runs its scan and
# its lookup in runspaces that load only those files.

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
    $p=(Get-YumPlainPath -Path $Path).Replace('/','\')
    try{ if($p -match '^[A-Za-z]:\\'){ $m=[regex]::Match($p,'(?i)^.+?\.(exe|dll|sys)(?=$|[\s",])'); $p=[IO.Path]::GetFullPath($(if($m.Success){$m.Value}else{$p})) } }catch{ $p='' }   # "..\" in a path says where it really is
    $o=[pscustomobject]@{Place='';InWindows=$false;Rest='';Path=$p.ToLowerInvariant()}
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
function Test-YumKnownAppShown {
    # Q-095 (QA): is a program the one from the program guide it is named after? Shown by a valid signature (by that maker, where
    # the guide's name says who it is) or by lying in this PC's Program Files or in Windows, where only an administrator puts files.
    param([string]$Label,[string]$Path,[string]$Signature='',[string]$Signer='')
    if((Get-YumPartPlace -Path $Path).Place){ return $true }
    if($Signature -ne 'Valid' -or [string]::IsNullOrWhiteSpace($Signer)){ return $false }
    $maker=$(switch -Regex ($Label){ '^ASUS|^MyASUS'{'asus'}; '^HP |^OMEN'{'\bhp\b|hewlett|bromium'}; '^Roblox$'{'roblox'}; 'VB-Audio'{'vb-audio|burel'}; default{'.'} })
    return ($Signer -match ('(?i)'+$maker) -or $Signer -match '(?i)Microsoft Windows Hardware Compatibility')
}
function Test-YumSavedAnswerFits {
    # Q-095: may a saved answer about a program replace what the scan just found? Not when the saved one is "Protected" and
    # the scan can't confirm that the program is what it says. What the user chose always stays.
    param($Record,$Saved)
    $g={param($o,[string]$p) if($null -ne $o -and $null -ne $o.PSObject.Properties[$p]){$o.$p}else{$null} }
    if(-not [bool](& $g $Record 'ClaimUnproven')){ return $true }
    if([bool](& $g $Saved 'ManualOverride')){ return $true }
    return ([string](& $g $Saved 'Risk') -ne 'Protected')
}
