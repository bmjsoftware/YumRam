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
function Get-YumPartClaim {
    # 5.29.3 (Q-095): does a program say it is part of Windows, security software or a hardware maker's software, and is that
    # proven? Anyone can write "Intel" into a file as its company, or call a file svchost.exe. Proven = a valid signature by
    # such a maker (or Microsoft), or a folder of that maker or of Windows that only an administrator can fill.
    # Kind: '' (says nothing of the sort), Windows, Security or Hardware. SignedBy: who validly signed it, '' = nobody.
    # A program that hides its path from YUMRAM runs with higher rights than YUMRAM; its name is taken as it is.
    param([string]$Name,[string]$Path,[string]$Company,[string]$Signature='',[string]$Signer='')
    $n=([string]$Name).Trim() -replace '(?i)\.exe$',''
    $p=(Get-YumPlainPath -Path $Path).ToLowerInvariant()
    $by=''
    if($Signature -eq 'Valid' -and -not [string]::IsNullOrWhiteSpace($Signer)){
        # a certificate's full subject: only its name and organisation count, not its city or street
        $by=@([regex]::Matches($Signer,'(?i)(?:^|,\s*)(?:CN|O)=("[^"]+"|[^,]+)') | ForEach-Object { $_.Groups[1].Value.Trim('"') }) -join ' / '
        if(-not $by){ $by=$Signer.Trim() }
    }
    $win=(([string]$env:SystemRoot).TrimEnd('\')+'\').ToLowerInvariant()
    $inWindows=($p.StartsWith($win) -and $p.Substring($win.Length) -notmatch '^(temp|tasks|tracing|debug)\\|^(system32|syswow64)\\(tasks|spool\\drivers\\color)\\')
    $makers='(?i)(?<![a-z0-9])(nvidia|advanced micro devices|amd|intel|realtek|logitech|corsair)(?![a-z0-9])'
    $guards='(?i)MsMpEng|SecurityHealth|Antimalware|Defender|Malwarebytes|CrowdStrike|Sentinel|Bitdefender|Avast|Sophos|McAfee|Webroot|(?<![a-z])(ESET(?!up)|AVG)'   # short ones only at the start of a word
    $guardSigners='(?i)(?<![a-z0-9])(microsoft|malwarebytes|crowdstrike|sentinelone|sentinel labs|eset|bitdefender|avast|avg|gen digital|nortonlifelock|sophos|mcafee|musarubra|trellix|webroot|open text)(?![a-z0-9])'
    $byMicrosoft=($by -match '(?i)^Microsoft (Windows|Corporation)')
    $kind='';$who='';$proven=$false
    if($n -match '(?i)^(Idle|System|Registry|smss|csrss|wininit|services|lsass|svchost|winlogon|dwm|explorer|sihost|ctfmon|RuntimeBroker|StartMenuExperienceHost|SearchHost|SearchIndexer|ShellExperienceHost|fontdrvhost|conhost|spoolsv|dllhost|WmiPrvSE)$'){
        $kind='Windows';$who='Windows';$proven=(-not $p -or $inWindows -or $byMicrosoft)
    }
    elseif($n -match $guards){ $kind='Security';$who='a security program';$proven=(-not $p -or $by -match $guardSigners) }
    elseif($p.StartsWith($win+'system32\drivers\') -or $p.StartsWith($win+'system32\driverstore\')){ $kind='Hardware';$who='Windows'' drivers';$proven=$true }
    elseif($p -match '^[a-z]:\\program files( \(x86\))?\\([^\\]+\\)*?(nvidia|amd|intel|realtek|logitech|corsair)(?![a-z0-9])[^\\]*\\'){ $kind='Hardware';$who=$Matches[3];$proven=$true }
    elseif([string]$Company -match $makers){ $kind='Hardware';$who=$Matches[1];$proven=($by -match $makers -or $byMicrosoft) }
    elseif($by -match $makers){ $kind='Hardware';$who=$Matches[1];$proven=$true }
    $text=''
    if($kind -and -not $proven){
        $text=if($kind -eq 'Hardware'){'It says it comes from {0}, but ' -f $who}else{'It is named like a part of {0}, but ' -f $who}
        $text+=if($by){'it is signed by {0}' -f $by}elseif($kind -eq 'Windows'){'it is not in the Windows folder and Microsoft''s signature is missing'}else{'a valid signature that shows this is missing'}
    }
    return [pscustomobject]@{Kind=$kind;Who=$who;Proven=$proven;SignedBy=$by;Text=$text}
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
