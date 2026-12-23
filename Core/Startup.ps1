#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.7: Startup apps (IObit Startup Optimizer / Task Manager "Startup apps" parity).
#
# YUMRAM turns startup apps on/off exactly the way Windows Task Manager does: it never deletes the Run
# entry or the shortcut, it only writes the "StartupApproved" flag next to it
#   HKCU|HKLM\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\{Run|Run32|StartupFolder}
#   value = 12 bytes: byte 0 even (02) = on, odd (03) = off; bytes 4-11 = FILETIME when it was turned off.
# So every change is reversible, and YUMRAM, Task Manager and Settings > Apps > Startup always agree.
# Verified on Windows 11 (26200): Chrome/Steam/OneDrive turned off in Task Manager read 03 00 00 00 +
# FILETIME; enabled entries read 02 00 ... 00.

$script:YumStartupApprovedRoot='Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved'

function Get-YumStartupExePath {
    # Extracts the program path from a Run command line ("C:\x y\a.exe" --flag  /  C:\a.exe -b).
    param([string]$Command)
    if([string]::IsNullOrWhiteSpace($Command)){return ''}
    $c=[Environment]::ExpandEnvironmentVariables($Command.Trim())
    if($c.StartsWith('"')){ $end=$c.IndexOf('"',1); if($end -gt 1){return $c.Substring(1,$end-1)} ; return $c.Trim('"') }
    $m=[regex]::Match($c,'^(.+?\.(exe|cmd|bat|com|lnk|vbs|ps1))(\s|$)','IgnoreCase')
    if($m.Success){return $m.Groups[1].Value}
    return ($c -split '\s+')[0]
}

function Get-YumShortcutTarget {
    param([string]$Path)
    try{ $sh=New-Object -ComObject WScript.Shell; $l=$sh.CreateShortcut($Path); return [string]$l.TargetPath }catch{ return '' }
}

function Get-YumStartupApprovedState {
    # Returns @{Enabled=bool;DisabledAt=datetime/null}. No value means Windows treats the entry as on.
    param([Microsoft.Win32.RegistryKey]$Hive,[string]$SubKey,[string]$Name)
    $k=$null
    try{
        $k=$Hive.OpenSubKey(('{0}\{1}' -f $script:YumStartupApprovedRoot,$SubKey),$false)
        if($null -eq $k){return [pscustomobject]@{Enabled=$true;DisabledAt=$null}}
        $v=$k.GetValue($Name,$null)
        if($v -isnot [byte[]] -or $v.Length -lt 1){return [pscustomobject]@{Enabled=$true;DisabledAt=$null}}
        $on=(($v[0] -band 1) -eq 0)
        $at=$null
        if(-not $on -and $v.Length -ge 12){ try{ $ft=[BitConverter]::ToInt64($v,4); if($ft -gt 0){$at=[datetime]::FromFileTime($ft)} }catch{} }
        return [pscustomobject]@{Enabled=$on;DisabledAt=$at}
    }catch{ return [pscustomobject]@{Enabled=$true;DisabledAt=$null} }
    finally{ if($null -ne $k){$k.Close()} }
}

if(-not (Get-Command Get-YumPartClaim -ErrorAction SilentlyContinue)){ . (Join-Path $PSScriptRoot 'PartClaims.ps1') }   # 5.29.3 (Q-113)

$script:YumStartupRunners='(?i)^(cmd|powershell|pwsh|wscript|cscript|mshta|rundll32|regsvr32|conhost|forfiles)\.exe$'
function Get-YumStartupFileShown {
    # 5.29.3 (Q-113): a startup entry's name and company are its own words. 'Yes' = its file lies where only an administrator puts
    # programs, or has a valid signature; 'No'; 'Ask' = the signature is still being read; 'Unsure'. A program that runs whatever
    # it is given (cmd, PowerShell ...) shows nothing about the entry.
    param([string]$ExePath,[switch]$Wait)
    if([string]::IsNullOrWhiteSpace($ExePath)){ return 'Unsure' }
    if([IO.Path]::GetFileName($ExePath) -match $script:YumStartupRunners){ return 'No' }
    $at=Get-YumPartPlace -Path $ExePath; if($at.Place){ return 'Yes' }
    $p=Get-YumNameProof -Path $ExePath -Wait:$Wait
    if($null -eq $p){ return 'Ask' }
    if($p.Status -eq 'Valid'){ return 'Yes' }
    if($p.Status -in 'NotSigned','HashMismatch','NotTrusted' -or ($p.Status -eq 'UnknownError' -and $p.By)){ return 'No' }
    return 'Unsure'
}

function Get-YumStartupMaker {
    # 5.29.3 (Q-145): could YUMRAM check who made it? 'Yes' = its file has a valid signature; 'Ask' = it is still being read; else 'No'.
    # A program that runs whatever it is given says nothing about the entry. Store apps come signed.
    param([string]$ExePath,[switch]$Wait,[switch]$FromStore)
    if($FromStore){ return 'Yes' }
    if([string]::IsNullOrWhiteSpace($ExePath) -or [IO.Path]::GetFileName($ExePath) -match $script:YumStartupRunners){ return 'No' }
    $p=Get-YumNameProof -Path $ExePath -Wait:$Wait
    if($null -eq $p){ return 'Ask' }
    return $(if($p.Status -eq 'Valid'){'Yes'}else{'No'})
}

function Test-YumStartupUpdater {
    # 5.29.3 (Q-072): an entry whose job is to look for new versions. "Update.exe" alone is not one: Discord and others start
    # themselves through a file of that name, so then the entry's own name decides.
    param([string]$Name,[string]$ExePath)
    if($Name -match '(?i)updat|jusched'){ return $true }
    $base=''; try{ $base=[IO.Path]::GetFileNameWithoutExtension($ExePath) }catch{}
    return ($base -match '(?i)updat|jusched' -and $base -ne 'update')
}

function Get-YumTaskTimes {
    # When a task also runs besides at sign-in, in plain words ('' = only then).
    param($Triggers)
    $w=New-Object System.Collections.Generic.List[string]
    foreach($t in @($Triggers | Where-Object { $null -ne $_ })){
        $c=''; try{ $c=[string]$t.CimClass.CimClassName }catch{}
        $x=switch -Regex ($c){ 'Logon'{ $r=''; try{ $r=[string]$t.Repetition.Interval }catch{}; if($r){ 'again and again while you are signed in' }else{ '' } } 'Daily'{'every day'} 'Weekly'{'every week'} 'Monthly'{'every month'} 'Boot'{'when the PC starts'} 'Idle'{'when nobody uses the PC'} 'TimeTrigger'{'at a set time'} default{'at other moments'} }
        if($x -and -not $w.Contains($x)){ $w.Add($x) }
    }
    return ($w.ToArray() -join ', ')
}

function Get-YumStartupEffectText {
    # What turning this entry off does, for the page.
    param([Parameter(Mandatory=$true)]$App)
    if([string]$App.ApprovedKey -eq 'ScheduledTask'){
        $also=''; try{ $also=[string]$App.AlsoRuns }catch{}
        return ('This is a task in Windows'' Task Scheduler. Turning it off switches the whole task off: it doesn''t run when you sign in{0}, and its program can''t start it either, until you turn it back on here.' -f $(if($also){', and not at its other times ({0})' -f $also}else{''}))
    }
    if(Test-YumStartupUpdater -Name ([string]$App.Name) -ExePath ([string]$App.ExePath)){ return 'It no longer looks for new versions when you sign in. Its program may then stay on an old version until you update it yourself.' }
    return 'It will not open by itself next time you sign in, so it will not use RAM in the background. It stays installed - open it from the Start menu whenever you want. It keeps running until then if it is open now.'
}

function Get-YumStartupSuggestion {
    # Plain-language advice + whether YUMRAM lets you change it.
    # 5.29.3 (Q-145, D-047): it goes by names, so it never calls anything safe to turn off, and "Careful" stands wherever YUMRAM
    # couldn't check the file. The words are QA's (WORDS-STARTUP-PAGE-QA-v1).
    # NameShown: Get-YumNameShown's answer about its file; -Wait reads a missing signature now (never on the window's own thread).
    param([string]$Name,[string]$ExePath,[string]$Publisher,[string]$Kind,[string]$NameShown='Yes',[switch]$Wait,[switch]$FromStore,[switch]$Task)
    if($NameShown -ne 'Yes'){ return [pscustomobject]@{Level=$(if($NameShown -eq 'Ask'){'Your call'}else{'Careful'});Text=(Get-YumNameShownText -Name ([IO.Path]::GetFileNameWithoutExtension([string]$ExePath)) -Path $ExePath -Shown $NameShown);Locked=$false} }
    $n=('{0} {1} {2}' -f $Name,[IO.Path]::GetFileNameWithoutExtension([string]$ExePath),$Publisher).ToLowerInvariant()
    if($Kind -eq 'Security' -or $n -match 'securityhealth|defender|msmpeng|antivirus|vanguard|vgtray|faceit|easyanticheat|battleye'){
        $file=$(if($FromStore){'Yes'}else{Get-YumStartupFileShown -ExePath $ExePath -Wait:$Wait})   # Store apps come signed
        if($file -eq 'Ask'){ return [pscustomobject]@{Level='Your call';Text='It is named like security or anti-cheat software. YUMRAM is checking whether it is; that takes a few seconds.';Locked=$false} }
        if($file -ne 'Yes'){ return [pscustomobject]@{Level='Careful';Text='It is named like security or anti-cheat software, but its file doesn''t show that. If you don''t know it, scan your PC on the Security page before you trust it.';Locked=$false} }
        return [pscustomobject]@{Level='Keep';Text='Keep on. Security or anti-cheat software must start with Windows to protect you (or let your games run).';Locked=$true}
    }
    $maker=Get-YumStartupMaker -ExePath $ExePath -Wait:$Wait -FromStore:$FromStore
    $unknown=[pscustomobject]@{Level='Careful';Text='YUMRAM couldn''t check who made this. If you don''t know it, scan your PC on the Security page before you trust it.';Locked=$false}
    # 5.15.2: specific well-known programs (VoiceMeeter, ASUS / HP extras...) get their own advice.
    if(Get-Command Get-YumKnownApp -ErrorAction SilentlyContinue){
        $k=$null;try{ $k=Get-YumKnownApp -Name ([IO.Path]::GetFileNameWithoutExtension([string]$ExePath)) -Path ([string]$ExePath) -Publisher '' -DisplayName $Name }catch{}
        if($null -ne $k){
            if($k.Advice -eq 'YourCall'){ if($maker -eq 'No'){ return $unknown }; return [pscustomobject]@{Level='Your call';Text=('{0}: {1}' -f $k.Label,$k.What);Locked=$false} }
            if($k.Advice -eq 'Keep'){ return [pscustomobject]@{Level='Careful';Text=('Better leave it on. {0}: {1}' -f $k.Label,$k.What);Locked=$false} }
        }
    }
    # 5.29.3 (Q-072): an updater is not "only a click": without it a program can stay on a version with a security hole.
    if(Test-YumStartupUpdater -Name $Name -ExePath $ExePath){
        if(-not $FromStore -and (Get-YumStartupFileShown -ExePath $ExePath -Wait:$Wait) -eq 'No'){ return [pscustomobject]@{Level='Careful';Text='It says it updates a program, but its file doesn''t show that. If you don''t know it, scan your PC on the Security page before you trust it.';Locked=$false} }
        return [pscustomobject]@{Level='Your call';Text='Better keep it on. It looks for new versions of its program, and old versions can have security holes. Turn it off only if you update that program yourself.';Locked=$false}
    }
    if($Kind -in @('Drivers','Windows') -or $n -match 'realtek|nvidia|amd|radeon|intel|synaptics|elan|logi|lghub|razer|corsair|steelseries|asus|armoury|msi|dell|hp |lenovo|noisesuppression|audio|hidhide|touchpad'){
        if(-not $FromStore -and (Get-YumStartupFileShown -ExePath $ExePath -Wait:$Wait) -eq 'No'){ return [pscustomobject]@{Level='Careful';Text='It says it belongs to your hardware, but its file doesn''t show that. If you don''t know it, scan your PC on the Security page before you trust it.';Locked=$false} }
        return [pscustomobject]@{Level='Careful';Text='Better leave it on. By its name, it belongs to your hardware (sound, mouse, keyboard, lighting or display). Features may stop working without it.';Locked=$false}
    }
    if($maker -eq 'No'){ return $unknown }
    if($n -match 'onedrive|dropbox|googledrive|google drive|icloud|backup|vpn|proton|nordvpn|expressvpn|warp|cloudflare'){
        return [pscustomobject]@{Level='Your call';Text='Syncing, backup or VPN only works while it runs. Leave it on unless you start it yourself when you need it.';Locked=$false}
    }
    if($n -match 'steam|epic|riot|ubisoft|battle\.net|origin|eadesktop|ea app|gog|overwolf|curseforge|discord|spotify|teams|slack|zoom|skype|whatsapp|telegram|chrome|edge|opera|brave|firefox|idman|utorrent|utweb|bittorrent|ollama|docker|advanced systemcare|smartram|iobit|ccleaner|java'){
        # 5.29.3 (Q-072): a task is not the program itself, and off means off for all its times.
        if($Task){ return [pscustomobject]@{Level='Your call';Text='This is a task of the program, not the program itself, and YUMRAM can''t tell what it does. Leave it on if you aren''t sure.';Locked=$false} }
        return [pscustomobject]@{Level='Your call';Text='By its name, this is a program you can also open yourself. Turn it off only if you know it and don''t need what it does in the background, such as messages, updates or protection.';Locked=$false}
    }
    return [pscustomobject]@{Level='Your call';Text='This starts together with Windows. Turn it off only if you know what it does and don''t need it. You can turn it back on here.';Locked=$false}
}

function Get-YumStartupApps {
    # Same places Task Manager lists (Run keys incl. 32-bit, Startup folders). RunOnce entries are one-shot
    # installers and are not shown by Windows either. -SkipExtras: leave out Store apps and sign-in tasks (the
    # Startup page loads those in the background - reading Task Scheduler and the Store can take seconds).
    # -Unread (5.29.3, D-041): a list that gets the places Windows did not let YUMRAM read.
    # -NoAdvice (5.29.3, Q-145): names, switches and memory only; no signature is read for the advice.
    param([switch]$SkipExtras,[Collections.Generic.List[string]]$Unread,[switch]$NoAdvice)
    $hkcu=[Microsoft.Win32.Registry]::CurrentUser;$hklm=[Microsoft.Win32.Registry]::LocalMachine
    $sources=@(
        @{Hive=$hkcu;HiveName='HKCU';Key='Software\Microsoft\Windows\CurrentVersion\Run';Approved='Run';Scope='You'},
        @{Hive=$hklm;HiveName='HKLM';Key='Software\Microsoft\Windows\CurrentVersion\Run';Approved='Run';Scope='All users'},
        @{Hive=$hklm;HiveName='HKLM';Key='Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run';Approved='Run32';Scope='All users'}
    )
    # Process memory by exe path, one row per program (all its processes).
    $byPath=@{}
    try{
        foreach($p in @(Get-Process -ErrorAction SilentlyContinue)){
            $path='';try{$path=[string][YumRamProcActivity]::ImagePath($p.Id)}catch{}
            if([string]::IsNullOrWhiteSpace($path)){continue}
            $key=$path.ToLowerInvariant()
            if(-not $byPath.ContainsKey($key)){$byPath[$key]=[pscustomobject]@{Bytes=[int64]0;Count=0}}
            $byPath[$key].Bytes+=[int64]$p.WorkingSet64;$byPath[$key].Count++
        }
    }catch{}
    $rows=New-Object System.Collections.Generic.List[object]
    $add={
        param($Name,$Command,$ExePath,$Hive,$HiveName,$Approved,$Scope,$Location)
        $state=Get-YumStartupApprovedState -Hive $Hive -SubKey $Approved -Name $Name
        $exe=[string]$ExePath;$publisher='';$friendly='';$exists=$false
        try{ if($exe -and (Test-Path -LiteralPath $exe -PathType Leaf)){ $exists=$true; $vi=[Diagnostics.FileVersionInfo]::GetVersionInfo($exe); $publisher=[string]$vi.CompanyName; $friendly=[string]$vi.FileDescription } }catch{}
        $guide=$null;try{ $base=[IO.Path]::GetFileNameWithoutExtension($exe); if($base -and $script:YumProcessGuide -and $script:YumProcessGuide.ContainsKey($base.ToLowerInvariant())){$guide=$script:YumProcessGuide[$base.ToLowerInvariant()]} }catch{}
        # 5.29.3 (Q-113): a name from the guide counts only when the file is that program.
        $shown='Yes'; try{ if($exists -and (Get-Command Get-YumNameShown -ErrorAction SilentlyContinue)){ $shown=Get-YumNameShown -Name ([IO.Path]::GetFileNameWithoutExtension($exe)) -Path $exe -Wait:(-not $SkipExtras) } }catch{}
        if($shown -ne 'Yes'){$guide=$null;$friendly=[IO.Path]::GetFileName($exe)}
        if($null -ne $guide){$friendly=[string]$guide[0]}
        if([string]::IsNullOrWhiteSpace($friendly)){$friendly=$Name}
        $kind='App'
        try{ if(Get-Command Get-YumProcessKind -ErrorAction SilentlyContinue){ $kind=Get-YumProcessKind -Name ([IO.Path]::GetFileNameWithoutExtension($exe)) -Path $exe -Company $publisher -HasWindow:$true -IsGame:$false -Record $null -Shown $shown } }catch{}
        $mem=$null;if($exe){$mem=$byPath[$exe.ToLowerInvariant()]}
        $sugg=$(if($NoAdvice){[pscustomobject]@{Level='';Text='';Locked=$false}}else{Get-YumStartupSuggestion -Name $Name -ExePath $exe -Publisher $publisher -Kind $kind -NameShown $shown -Wait:(-not $SkipExtras)})
        $needsAdmin=($HiveName -eq 'HKLM')
        [void]$rows.Add([pscustomobject]@{
            Name=[string]$Name;Friendly=[string]$friendly;Publisher=$(if($publisher){$publisher}else{'Unknown publisher'});Command=[string]$Command;ExePath=$exe;FileExists=$exists
            HiveName=$HiveName;ApprovedKey=$Approved;Scope=$Scope;Location=$Location;Enabled=[bool]$state.Enabled;DisabledAt=$state.DisabledAt
            Running=($null -ne $mem);MemoryMB=$(if($null -ne $mem){[math]::Round($mem.Bytes/1MB,0)}else{0});ProcessCount=$(if($null -ne $mem){$mem.Count}else{0})
            Kind=$kind;Suggestion=$sugg.Level;Advice=$sugg.Text;Locked=[bool]$sugg.Locked;NeedsAdmin=$needsAdmin
        })
    }
    foreach($s in $sources){
        $k=$null
        try{
            $k=$s.Hive.OpenSubKey($s.Key,$false); if($null -eq $k){continue}
            foreach($n in $k.GetValueNames()){
                if([string]::IsNullOrWhiteSpace($n)){continue}
                $cmd=[string]$k.GetValue($n,'',[Microsoft.Win32.RegistryValueOptions]::None)
                & $add $n $cmd (Get-YumStartupExePath -Command $cmd) $s.Hive $s.HiveName $s.Approved $s.Scope ('{0}\{1}' -f $s.HiveName,$s.Key)
            }
        }catch{ if($null -ne $Unread){ $Unread.Add('programs that start with Windows') } } finally{ if($null -ne $k){$k.Close()} }
    }
    foreach($f in @(@{Path=[Environment]::GetFolderPath('Startup');Hive=$hkcu;HiveName='HKCU';Scope='You'},@{Path=[Environment]::GetFolderPath('CommonStartup');Hive=$hklm;HiveName='HKLM';Scope='All users'})){
        try{
            if(-not (Test-Path -LiteralPath $f.Path)){continue}
            foreach($file in @(Get-ChildItem -LiteralPath $f.Path -File -ErrorAction Stop)){
                if($file.Name -ieq 'desktop.ini'){continue}
                $target=if($file.Extension -ieq '.lnk'){Get-YumShortcutTarget -Path $file.FullName}else{$file.FullName}
                & $add $file.Name $file.FullName $target $f.Hive $f.HiveName 'StartupFolder' $f.Scope $f.Path
            }
        }catch{ if($null -ne $Unread){ $Unread.Add('the Startup folder') } }
    }
    # 5.15 review: Store apps that start with Windows (Task Manager lists them too) and third-party scheduled
    # tasks that run when you sign in (measured on the test PC: 7 Store entries and 13 tasks the page missed,
    # including vendor "sale" pop-up tasks).
    if(-not $SkipExtras){
        try{ foreach($r in @(Get-YumStoreStartupTasks -ByPath $byPath -NoAdvice:$NoAdvice)){ [void]$rows.Add($r) } }catch{ if($null -ne $Unread){ $Unread.Add('Store apps') } }
        try{ foreach($r in @(Get-YumSignInTasks -ByPath $byPath -Unread $Unread -NoAdvice:$NoAdvice)){ [void]$rows.Add($r) } }catch{ if($null -ne $Unread){ $Unread.Add('scheduled tasks') } }
    }
    return @($rows.ToArray() | Sort-Object @{Expression={[int](-not $_.Enabled)}},@{Expression={-[double]$_.MemoryMB}},Friendly)
}

function New-YumStartupRow {
    param([string]$Name,[string]$Friendly,[string]$Publisher,[string]$Command,[string]$ExePath,[string]$HiveName,[string]$ApprovedKey,[string]$Scope,[string]$Location,[bool]$Enabled,[bool]$NeedsAdmin,$ByPath,[string]$MemoryPrefix='',[bool]$Locked=$false,[string]$LockedWhy='',[string]$AlsoRuns='',[switch]$NoAdvice)
    $exists=$false;try{ $exists=($ExePath -and (Test-Path -LiteralPath $ExePath -PathType Leaf)) }catch{}
    if(-not $Publisher -and $exists){ try{ $Publisher=[string]([Diagnostics.FileVersionInfo]::GetVersionInfo($ExePath)).CompanyName }catch{} }
    $bytes=[int64]0;$count=0
    if($MemoryPrefix){ $pre=$MemoryPrefix.TrimEnd('\').ToLowerInvariant()+'\'; foreach($k in @($ByPath.Keys)){ if(([string]$k).StartsWith($pre)){ $bytes+=[int64]$ByPath[$k].Bytes;$count+=[int]$ByPath[$k].Count } } }
    elseif($ExePath){ $m=$ByPath[$ExePath.ToLowerInvariant()]; if($null -ne $m){$bytes=[int64]$m.Bytes;$count=[int]$m.Count} }
    $sugg=$(if($NoAdvice){[pscustomobject]@{Level='';Text='';Locked=$false}}else{Get-YumStartupSuggestion -Name $Name -ExePath $ExePath -Publisher $Publisher -Kind 'App' -Wait -FromStore:($ApprovedKey -eq 'StoreTask') -Task:($ApprovedKey -eq 'ScheduledTask')})   # 5.29.3 (Q-113): read in the background, so waiting is fine
    if($AlsoRuns -and -not [bool]$sugg.Locked){ $sugg.Text+=(' It also runs {0}.' -f $AlsoRuns) }   # 5.29.3 (Q-072)
    if($Locked){ $sugg=[pscustomobject]@{Level='Keep';Text=$LockedWhy;Locked=$true} }
    return [pscustomobject]@{
        Name=$Name;Friendly=$(if($Friendly){$Friendly}else{$Name});Publisher=$(if($Publisher){$Publisher}else{'Unknown publisher'});Command=$Command;ExePath=$ExePath;FileExists=$exists
        HiveName=$HiveName;ApprovedKey=$ApprovedKey;Scope=$Scope;Location=$Location;Enabled=$Enabled;DisabledAt=$null
        Running=($count -gt 0);MemoryMB=[math]::Round($bytes/1MB,0);ProcessCount=$count
        Kind='App';Suggestion=$sugg.Level;Advice=$sugg.Text;Locked=[bool]$sugg.Locked;NeedsAdmin=$NeedsAdmin;AlsoRuns=$AlsoRuns}
}

$script:YumStoreStartupRoot='Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData'

function Get-YumStoreStartupTasks {
    # Store/MSIX apps declare a "startup task"; its per-user state is the value Task Manager flips:
    # 0 off (default), 1 off by you, 2 on, 3 off by policy, 4 on by policy.
    param($ByPath=@{},[switch]$NoAdvice)
    $rows=New-Object System.Collections.Generic.List[object]
    $root=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($script:YumStoreStartupRoot,$false)
    if($null -eq $root){return @()}
    try{
        $pk=@{};try{ foreach($p in @(Get-AppxPackage -ErrorAction Stop)){ $pk[[string]$p.PackageFamilyName]=$p } }catch{}
        foreach($pfn in $root.GetSubKeyNames()){
            $pkey=$root.OpenSubKey($pfn,$false); if($null -eq $pkey){continue}
            try{
                foreach($task in $pkey.GetSubKeyNames()){
                    $tk=$pkey.OpenSubKey($task,$false); if($null -eq $tk){continue}
                    try{
                        $state=$tk.GetValue('State',$null); if($null -eq $state){continue}
                        $state=[int]$state; if($state -eq 0){continue}   # never set to start: Task Manager does not list it either
                        $pkg=$pk[$pfn];$loc='';$friendly='';$pub=''
                        if($null -ne $pkg){ $loc=[string]$pkg.InstallLocation; $pub=$(if([string]$pkg.Publisher -match 'CN=([^,]+)'){$Matches[1]}else{''}); try{ $props=(Get-AppxPackageManifest -Package $pkg.PackageFullName).Package.Properties; $dn=[string]$props.DisplayName; if($dn -and $dn -notmatch '^ms-resource:'){$friendly=$dn}; $pd=[string]$props.PublisherDisplayName; if($pd -and $pd -notmatch '^ms-resource:'){$pub=$pd} }catch{}; if($pub -match '^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-'){$pub=''} }
                        if(-not $friendly){ $friendly=(($pfn -split '_')[0] -split '\.')[-1] }
                        $policy=($state -in 3,4)
                        [void]$rows.Add((New-YumStartupRow -Name ('{0}|{1}' -f $pfn,$task) -Friendly $friendly -Publisher $pub -Command ('Store app startup task "{0}"' -f $task) -ExePath '' -HiveName 'HKCU' -ApprovedKey 'StoreTask' -Scope 'You' -Location 'Store app' -Enabled ($state -in 2,4) -NeedsAdmin $false -ByPath $ByPath -MemoryPrefix $loc -NoAdvice:$NoAdvice -Locked $policy -LockedWhy 'Your organisation (a Windows policy) decides whether this starts.'))
                    }finally{$tk.Close()}
                }
            }finally{$pkey.Close()}
        }
    }finally{$root.Close()}
    return @($rows.ToArray())
}

function Get-YumSignInTasks {
    # Third-party scheduled tasks that run when you sign in (not under \Microsoft\). Disabled, never deleted.
    param($ByPath=@{},[Collections.Generic.List[string]]$Unread,[switch]$NoAdvice)
    $rows=New-Object System.Collections.Generic.List[object]
    $me=[Security.Principal.WindowsIdentity]::GetCurrent().Name
    $tasks=@(Get-ScheduledTask -ErrorAction SilentlyContinue); if(-not $tasks.Count -and $null -ne $Unread){ $Unread.Add('scheduled tasks') }   # Windows always has some
    foreach($t in $tasks){
        try{
            if([string]$t.TaskPath -like '\Microsoft\*'){continue}
            if([string]$t.TaskName -eq 'YUMRAM' -and [string]$t.TaskPath -eq '\'){continue}   # YUMRAM's own no-prompt task: Settings > General
            $logon=@($t.Triggers | Where-Object { $null -ne $_ -and [string]$_.CimClass.CimClassName -eq 'MSFT_TaskLogonTrigger' })
            if($logon.Count -eq 0){continue}
            $act=@($t.Actions | Where-Object { $null -ne $_ -and $_.PSObject.Properties['Execute'] })[0]
            $exe='';$cmd=''
            if($null -ne $act){ $exe=[Environment]::ExpandEnvironmentVariables(([string]$act.Execute).Trim('"')); $cmd=('{0} {1}' -f $act.Execute,$act.Arguments).Trim() }
            $uid=[string]$t.Principal.UserId
            $mine=($uid -and ($uid -ieq $me -or $uid -ieq ($me -split '\\')[-1]))
            $needsAdmin=(-not $mine) -or ([string]$t.Principal.RunLevel -eq 'Highest')
            # 5.16.3: per-user tasks carry the account's security ID (e.g. GHelper_S-1-5-21-...); shown without it
            # (an account identifier, and unreadable). The real task name is kept for turning it on/off.
            $shownName=([string]$t.TaskName -replace '[_ -]?S-1-5-21(-\d+)+','').Trim(); if(-not $shownName){ $shownName=[string]$t.TaskName }
            $friendly=$shownName; try{ if($exe -and (Test-Path -LiteralPath $exe -PathType Leaf)){ $d=[string]([Diagnostics.FileVersionInfo]::GetVersionInfo($exe)).FileDescription; if($d){ $friendly=$(if($d -ieq $shownName){$d}else{'{0} ({1})' -f $d,$shownName}) } } }catch{}
            [void]$rows.Add((New-YumStartupRow -Name ('{0}{1}' -f $t.TaskPath,$t.TaskName) -Friendly $friendly -Publisher '' -Command $cmd -ExePath $exe -HiveName 'Task' -ApprovedKey 'ScheduledTask' -Scope $(if($mine){'You'}else{'All users'}) -Location ('Task Scheduler {0}' -f $t.TaskPath) -Enabled ([string]$t.State -ne 'Disabled') -NeedsAdmin $needsAdmin -ByPath $ByPath -NoAdvice:$NoAdvice -AlsoRuns (Get-YumTaskTimes -Triggers $t.Triggers)))
        }catch{}
    }
    return @($rows.ToArray())
}

function Set-YumStartupAppEnabled {
    # Writes the same StartupApproved flag as Task Manager. Never deletes the Run entry or shortcut.
    param([Parameter(Mandatory=$true)]$App,[Parameter(Mandatory=$true)][bool]$Enabled)
    if([bool]$App.Locked -and -not $Enabled){return [pscustomobject]@{Success=$false;Reason=('{0} is security or anti-cheat software; YUMRAM will not stop it from starting.' -f $App.Friendly)}}
    if([bool]$App.NeedsAdmin -and -not (Test-YumIsElevated)){return [pscustomobject]@{Success=$false;Reason=$(if([string]$App.ApprovedKey -eq 'ScheduledTask'){'{0} is a task for all users or one that runs with administrator rights, so changing it needs YUMRAM to run as administrator.' -f $App.Friendly}else{'{0} starts for all users, so changing it needs YUMRAM to run as administrator.' -f $App.Friendly})}}
    if([string]$App.ApprovedKey -eq 'StoreTask'){
        # Same per-user value Task Manager writes: 2 = on, 1 = off by you.
        $parts=([string]$App.Name) -split '\|',2
        $k=$null
        try{
            $k=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey(('{0}\{1}\{2}' -f $script:YumStoreStartupRoot,$parts[0],$parts[1]),$true)
            if($null -eq $k){ return [pscustomobject]@{Success=$false;Reason='This Store app no longer has a startup entry.'} }
            $k.SetValue('State',$(if($Enabled){2}else{1}),[Microsoft.Win32.RegistryValueKind]::DWord)
            try{ Write-YumLog ('Startup app {0}: Store app {1} (same switch as Task Manager).' -f $(if($Enabled){'turned ON'}else{'turned OFF'}),$App.Name) }catch{}
            return [pscustomobject]@{Success=$true;Reason=$(if($Enabled){'{0} will start with Windows again.' -f $App.Friendly}else{'{0} will no longer start with Windows. It is still installed.' -f $App.Friendly})}
        }catch{ return [pscustomobject]@{Success=$false;Reason=(Get-YumChangeFailedText $_.Exception)} }
        finally{ if($null -ne $k){$k.Close()} }
    }
    if([string]$App.ApprovedKey -eq 'ScheduledTask'){
        # Disable / enable only - the task is never deleted. While it is off nothing can run it, its own program included.
        try{
            $full=[string]$App.Name; $i=$full.LastIndexOf('\'); $tp=$full.Substring(0,$i+1); $tn=$full.Substring($i+1)
            if($Enabled){ Enable-ScheduledTask -TaskPath $tp -TaskName $tn -ErrorAction Stop | Out-Null } else { Disable-ScheduledTask -TaskPath $tp -TaskName $tn -ErrorAction Stop | Out-Null }
            try{ Write-YumLog ('Startup app {0}: scheduled task {1} (disabled/enabled, never deleted).' -f $(if($Enabled){'turned ON'}else{'turned OFF'}),$full) }catch{}
            return [pscustomobject]@{Success=$true;Reason=$(if($Enabled){'{0} is on again, at sign-in and at its other times.' -f $App.Friendly}else{'{0} is off: the whole task, not only its start when you sign in. You can turn it back on here.' -f $App.Friendly})}
        }catch{ return [pscustomobject]@{Success=$false;Reason=$(if((Test-YumAccessDenied -Exception $_.Exception) -or $_.Exception.Message -match 'denied'){'This task belongs to all users or runs with administrator rights; run YUMRAM as administrator to change it.'}else{(Get-YumChangeFailedText $_.Exception)})} }
    }
    $hive=if($App.HiveName -eq 'HKLM'){[Microsoft.Win32.Registry]::LocalMachine}else{[Microsoft.Win32.Registry]::CurrentUser}
    $k=$null
    try{
        $k=$hive.CreateSubKey(('{0}\{1}' -f $script:YumStartupApprovedRoot,[string]$App.ApprovedKey))
        $bytes=New-Object byte[] 12
        if($Enabled){ $bytes[0]=2 } else { $bytes[0]=3; [Array]::Copy([BitConverter]::GetBytes([datetime]::Now.ToFileTime()),0,$bytes,4,8) }
        $k.SetValue([string]$App.Name,$bytes,[Microsoft.Win32.RegistryValueKind]::Binary)
        try{ Write-YumLog ('Startup app {0}: {1} ({2}\{3}). Same flag as Task Manager; the entry itself was not removed.' -f $(if($Enabled){'turned ON'}else{'turned OFF'}),$App.Name,$App.HiveName,$App.ApprovedKey) }catch{}
        return [pscustomobject]@{Success=$true;Reason=$(if($Enabled){'{0} will start with Windows again.' -f $App.Friendly}else{'{0} will no longer start with Windows. It is still installed - open it yourself whenever you want.' -f $App.Friendly})}
    }catch{
        return [pscustomobject]@{Success=$false;Reason=(Get-YumChangeFailedText $_.Exception)}
    }finally{ if($null -ne $k){$k.Close()} }
}
