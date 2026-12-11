#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
#
# 5.28.4: right-click menu cleaner (CCleaner's Tools > Startup > Context Menu, NirSoft ShellExView / ShellMenuView).
# Lists the entries that installed programs add to File Explorer's right-click menu and turns them off or back on -
# for your account only, so no administrator prompt, and nothing is ever deleted:
#   - a menu command (shell\<verb>): Windows' own LegacyDisable value hides it. YUMRAM writes it in your account's copy
#     of the key (HKCU\Software\Classes\...), marked with YumramHidden so turning it on removes exactly what was added.
#   - a menu handler (shellex\ContextMenuHandlers, a DLL that adds its own items): its class id goes in your account's
#     Shell Extensions\Blocked list, the list Explorer checks before it loads a shell extension.
# Windows' own entries (files in the Windows folder) and YUMRAM's own (set in Settings) are not listed.
$script:YumMenuPlaces=[ordered]@{
    '*'='Files'; 'AllFilesystemObjects'='Files and folders'; 'Directory'='Folders'; 'Directory\Background'='Inside a folder'
    'Folder'='Folders'; 'Drive'='Drives'; 'DesktopBackground'='Desktop'
}
$script:YumMenuBlockedKey='Software\Microsoft\Windows\CurrentVersion\Shell Extensions\Blocked'
# The words the menu shows, for well-known entries whose registry name is technical (key name -> menu text).
$script:YumMenuKnownNames=@{
    'EPP'='Scan with Microsoft Defender'; 'ANotepad++64'='Edit with Notepad++'; 'ANotepad++'='Edit with Notepad++'
    'NvCplDesktopContext'='NVIDIA Control Panel'; 'NvAppDesktopContext'='NVIDIA App'; '7-Zip'='7-Zip'; 'WinRAR'='WinRAR'
    'IObit Malware Fighter'='Scan with IObit Malware Fighter'; 'SmartDefragExtension'='Defrag with Smart Defrag'
}

function Initialize-YumMenuNative {
    if('YumMenuNative' -as [type]){ return }
    Add-Type -TypeDefinition @'
using System; using System.Text; using System.Runtime.InteropServices;
public static class YumMenuNative {
    [DllImport("shlwapi.dll", CharSet=CharSet.Unicode)] static extern int SHLoadIndirectString(string src, StringBuilder buf, int size, IntPtr reserved);
    public static string Load(string s){ var b=new StringBuilder(1024); return SHLoadIndirectString(s,b,b.Capacity,IntPtr.Zero)==0 ? b.ToString() : ""; }
}
'@
}

function Get-YumMenuText {
    # "@file.dll,-123" -> the text Windows shows; "&Open here" -> "Open here".
    param([string]$Text)
    $t=[string]$Text
    if($t.StartsWith('@')){ try{ Initialize-YumMenuNative; $t=[YumMenuNative]::Load($t) }catch{ $t='' } }
    return ($t -replace '&&','§' -replace '&','' -replace '§','&').Trim()
}

function Get-YumMenuCommandFile {
    # The program a menu command runs. A Windows host (powershell, cmd, rundll32...) counts as the file it is given.
    param([string]$Command)
    $c=[Environment]::ExpandEnvironmentVariables([string]$Command).Trim()
    if(-not $c){ return '' }
    $first=if($c.StartsWith('"')){ $c.Substring(1).Split('"')[0] }elseif($c -match '^(.+?\.(exe|com|bat|cmd))(\s|$)'){ $Matches[1] }else{ ($c -split '\s+')[0] }
    $win=[Environment]::GetFolderPath('Windows').TrimEnd('\')+'\'
    if($first -and -not [IO.Path]::IsPathRooted($first)){ $first=Join-Path ([Environment]::SystemDirectory) $first }   # "cmd.exe": found in Windows' folder
    if($first -and -not $first.StartsWith($win,[StringComparison]::OrdinalIgnoreCase)){ return $first }
    foreach($m in [regex]::Matches($c,'"([A-Za-z]:\\[^"]+)"|(?<![\w"])([A-Za-z]:\\[^\s"]+)')){
        $p=$(if($m.Groups[1].Success){$m.Groups[1].Value}else{$m.Groups[2].Value})
        if(-not $p.StartsWith($win,[StringComparison]::OrdinalIgnoreCase) -and $p -match '\.(exe|dll|ps1|vbs|js|cmd|bat|py)$'){ return $p }
    }
    return $first
}

function Get-YumMenuClassFile {
    # The DLL or program behind a class id (64-bit registration, as Explorer is 64-bit).
    param([string]$Clsid)
    if($Clsid -notmatch '^\{[0-9A-Fa-f-]{36}\}$'){ return '' }
    foreach($srv in 'InprocServer32','LocalServer32'){
        try{ $k=[Microsoft.Win32.Registry]::ClassesRoot.OpenSubKey("CLSID\$Clsid\$srv"); if($k){ try{ $v=[Environment]::ExpandEnvironmentVariables([string]$k.GetValue('')).Trim()
            if($v){ $plain=$v.Trim('"'); if($srv -eq 'InprocServer32' -or [IO.File]::Exists($plain)){ if(-not [IO.Path]::IsPathRooted($plain)){ $plain=Join-Path ([Environment]::SystemDirectory) $plain }; return $plain }; return (Get-YumMenuCommandFile -Command $v) } }finally{ $k.Close() } } }catch{}
    }
    return ''
}

function Test-YumMenuWindowsFile {
    # Windows' own: in the Windows folder and made by Microsoft. (Some programs put their menu DLL in System32 or the
    # driver store - IObit Smart Defrag, NVIDIA - and those are listed.)
    param([string]$File)
    $win=[Environment]::GetFolderPath('Windows').TrimEnd('\')+'\'
    if(-not ([string]$File).StartsWith($win,[StringComparison]::OrdinalIgnoreCase)){ return $false }
    try{ if([IO.File]::Exists($File)){ return ([string]([Diagnostics.FileVersionInfo]::GetVersionInfo($File).CompanyName) -match '(?i)microsoft') } }catch{}
    return $true
}

function Get-YumMenuBlocked {
    # Class id (lower case) -> 'You' (this account, by YUMRAM), 'You (other)' or 'All users'.
    $out=@{}
    foreach($h in @(@{K=[Microsoft.Win32.Registry]::LocalMachine;N='All users'},@{K=[Microsoft.Win32.Registry]::CurrentUser;N='You'})){
        try{ $k=$h.K.OpenSubKey($script:YumMenuBlockedKey); if($k){ try{ foreach($n in $k.GetValueNames()){ if($n -match '^\{'){ $who=$h.N; if($who -eq 'You' -and ([string]$k.GetValue($n)) -notlike 'YUMRAM*'){ $who='You (other)' }; if(-not $out.ContainsKey($n.ToLowerInvariant()) -or $who -eq 'All users'){ $out[$n.ToLowerInvariant()]=$who } } } }finally{ $k.Close() } } }catch{}
    }
    return $out
}

function Get-YumContextMenuEntries {
    # One row per entry a program adds (a command or handler shown in several places is one row).
    $blocked=Get-YumMenuBlocked
    $verbs=[ordered]@{}; $handlers=[ordered]@{}
    $hives=@(@{N='HKLM';K=[Microsoft.Win32.Registry]::LocalMachine},@{N='HKCU';K=[Microsoft.Win32.Registry]::CurrentUser})   # machine first: its key has the label
    foreach($place in $script:YumMenuPlaces.Keys){
        foreach($h in $hives){
            # Menu commands.
            try{ $sk=$h.K.OpenSubKey("Software\Classes\$place\shell") }catch{ $sk=$null }
            if($sk){ try{ foreach($n in $sk.GetSubKeyNames()){
                if($n -like 'YUMRAM*'){ continue }   # YUMRAM's own (Settings > right-click menu)
                # $own: this hive's key (label); $vk: the merged view Explorer reads (command, hidden or not).
                $vk=$null; $own=$null; try{ $vk=[Microsoft.Win32.Registry]::ClassesRoot.OpenSubKey("$place\shell\$n"); $own=$sk.OpenSubKey($n) }catch{}
                if($null -eq $vk){ if($own){ $own.Close() }; continue }
                try{
                    $cmd=''; $file=''
                    foreach($src in @($own,$vk)){ if($cmd -or $file -or $null -eq $src){ continue }
                        try{ $ck=$src.OpenSubKey('command'); if($ck){ $cmd=[string]$ck.GetValue(''); $de=[string]$ck.GetValue('DelegateExecute'); $ck.Close(); if(-not $cmd -and $de){ $file=Get-YumMenuClassFile -Clsid $de } } }catch{}
                        if(-not $cmd -and -not $file){ $eh=[string]$src.GetValue('ExplorerCommandHandler'); if($eh){ $file=Get-YumMenuClassFile -Clsid $eh } }   # Notepad++ and other modern menu commands
                        if(-not $cmd -and -not $file -and $null -ne $src.GetValue('SubCommands')){ $file=[Environment]::ExpandEnvironmentVariables(([string]$src.GetValue('Icon')).Split(',')[0].Trim('"')) }   # a submenu: its icon says whose it is
                    }
                    if(-not $file){ $file=Get-YumMenuCommandFile -Command $cmd }
                    if(-not $file -or (Test-YumMenuWindowsFile $file)){ continue }
                    $label=[string]$script:YumMenuKnownNames[$n]; if(-not $label -and $own){ $label=Get-YumMenuText ([string]$own.GetValue('MUIVerb')); if(-not $label){ $label=Get-YumMenuText ([string]$own.GetValue('')) } }; if(-not $label){ $label=$n }
                    $id=('verb|{0}|{1}' -f $n,$file).ToLowerInvariant()
                    if(-not $verbs.Contains($id)){ $verbs[$id]=[pscustomobject]@{Id=$id;Kind='Command';Key=$n;Clsid='';Label=$label;File=$file;Places=(New-Object System.Collections.Generic.List[string]);Off=$false;OffBy=''} }
                    $e=$verbs[$id]; if(-not $e.Places.Contains($place)){ $e.Places.Add($place) }; if($e.Label -eq $n -and $label -ne $n){ $e.Label=$label }
                    $hidden=($null -ne $vk.GetValue('LegacyDisable') -or $null -ne $vk.GetValue('ProgrammaticAccessOnly'))
                    if($hidden){ $e.Off=$true; $mine=$false; try{ $uk=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey("Software\Classes\$place\shell\$n"); if($uk){ $mine=($null -ne $uk.GetValue('YumramHidden')); $uk.Close() } }catch{}; if($mine){ $e.OffBy='You' }elseif(-not $e.OffBy){ $e.OffBy='Other' } }
                }finally{ $vk.Close(); if($own){ $own.Close() } }
            } }finally{ $sk.Close() } }
            # Menu handlers.
            try{ $hk=$h.K.OpenSubKey("Software\Classes\$place\shellex\ContextMenuHandlers") }catch{ $hk=$null }
            if($hk){ try{ foreach($n in $hk.GetSubKeyNames()){
                $c=''; try{ $x=$hk.OpenSubKey($n); if($x){ $c=[string]$x.GetValue(''); $x.Close() } }catch{}
                if($c -notmatch '^\{[0-9A-Fa-f-]{36}\}$'){ $c=$n }
                if($c -notmatch '^\{[0-9A-Fa-f-]{36}\}$'){ continue }
                $file=Get-YumMenuClassFile -Clsid $c
                if(-not $file -or (Test-YumMenuWindowsFile $file)){ continue }
                $id=('handler|{0}' -f $c).ToLowerInvariant()
                if(-not $handlers.Contains($id)){
                    $label=[string]$script:YumMenuKnownNames[$n]
                    if(-not $label){ try{ if([IO.File]::Exists($file)){ $vi=[Diagnostics.FileVersionInfo]::GetVersionInfo($file); $label=[string]$vi.FileDescription; if(-not $label -or $label -match '(?i)^(shell ?extension|context menu|dll)'){ $label=[string]$vi.ProductName } } }catch{} }
                    if(-not $label -and $n -notmatch '^\{'){ $label=$n }
                    if(-not $label){ try{ $label=[string]([Microsoft.Win32.Registry]::ClassesRoot.OpenSubKey("CLSID\$c").GetValue('')) }catch{} }
                    if(-not $label){ $label=[IO.Path]::GetFileNameWithoutExtension($file) }
                    $who=[string]$blocked[$c.ToLowerInvariant()]
                    $handlers[$id]=[pscustomobject]@{Id=$id;Kind='Handler';Key=$n;Clsid=$c;Label=$label.Trim();File=$file;Places=(New-Object System.Collections.Generic.List[string]);Off=[bool]$who;OffBy=$(switch($who){'You'{'You'};''{''};default{'Other'}})}
                }
                $e=$handlers[$id]; if(-not $e.Places.Contains($place)){ $e.Places.Add($place) }
            } }finally{ $hk.Close() } }
        }
    }
    foreach($e in @($verbs.Values)+@($handlers.Values)){
        $pub=''; $exists=[IO.File]::Exists([string]$e.File)
        if($exists){ try{ $vi=[Diagnostics.FileVersionInfo]::GetVersionInfo([string]$e.File); $pub=[string]$vi.CompanyName; if(-not $pub){ $pub=[string]$vi.ProductName } }catch{} }
        elseif([string]$e.File -match '(?i)\\(WindowsApps|Packages)\\([^\\_]+)_'){ $exists=$true; $pub=('Store app ({0})' -f ($Matches[2] -replace '^[0-9A-F]{8}\.','')) }   # Store apps' folders cannot be read
        $where=@($e.Places | ForEach-Object { $script:YumMenuPlaces[$_] } | Select-Object -Unique) -join ', '
        $e | Add-Member -NotePropertyName Publisher -NotePropertyValue $(if($pub){($pub -replace '\s*[<(]?\S+@\S+[>)]?','').Trim()}elseif(-not $exists){'program not found'}else{'unknown publisher'}) -Force
        $e | Add-Member -NotePropertyName Missing -NotePropertyValue (-not $exists) -Force
        $e | Add-Member -NotePropertyName Where -NotePropertyValue $where -Force
        $e
    }
}

function Set-YumContextMenuEntry {
    # Turns one entry off ($On=$false) or back on, for this account. Returns '' or why it could not.
    param([Parameter(Mandatory=$true)]$Entry,[bool]$On)
    $cu=[Microsoft.Win32.Registry]::CurrentUser
    if($Entry.Kind -eq 'Handler'){
        $c=[string]$Entry.Clsid; if($c -notmatch '^\{[0-9A-Fa-f-]{36}\}$'){ return 'Not a menu handler.' }
        if($On){
            $k=$cu.OpenSubKey($script:YumMenuBlockedKey,$true)
            if($k){ try{ foreach($n in $k.GetValueNames()){ if($n -ieq $c){ $k.DeleteValue($n,$false) } } }finally{ $k.Close() } }
            $still=[string](Get-YumMenuBlocked)[$c.ToLowerInvariant()]
            if($still -eq 'All users'){ return 'It was turned off for all users (by an administrator or another tool) - YUMRAM changes only your account.' }
            return ''
        }
        $k=$cu.CreateSubKey($script:YumMenuBlockedKey)
        try{ $k.SetValue($c,('YUMRAM: '+[string]$Entry.Label),[Microsoft.Win32.RegistryValueKind]::String) }finally{ $k.Close() }
        return ''
    }
    $msg=''
    foreach($place in @($Entry.Places)){
        $path="Software\Classes\$place\shell\$([string]$Entry.Key)"
        if($On){
            $k=$cu.OpenSubKey($path,$true)
            if($null -eq $k){ continue }
            $mark=[string]$k.GetValue('YumramHidden','')
            if($mark){
                try{ $k.DeleteValue('LegacyDisable',$false); $k.DeleteValue('YumramHidden',$false); $empty=($k.ValueCount -eq 0 -and $k.SubKeyCount -eq 0) }finally{ $k.Close() }
                if($mark -eq 'created' -and $empty){ try{ $cu.DeleteSubKey($path,$false) }catch{} }
            } else { $k.Close() }
            try{ $hk=[Microsoft.Win32.Registry]::ClassesRoot.OpenSubKey("$place\shell\$([string]$Entry.Key)"); if($hk){ if($null -ne $hk.GetValue('LegacyDisable')){ $msg='It was hidden by the program itself or for all users - YUMRAM changes only what it hid.' }; $hk.Close() } }catch{}
        } else {
            $k=$cu.OpenSubKey($path,$true); $created=$false
            if($null -eq $k){ $k=$cu.CreateSubKey($path); $created=$true }
            try{
                if(-not [string]$k.GetValue('YumramHidden','')){ $k.SetValue('YumramHidden',$(if($created){'created'}else{'added'}),[Microsoft.Win32.RegistryValueKind]::String) }
                $k.SetValue('LegacyDisable','',[Microsoft.Win32.RegistryValueKind]::String)
            }finally{ $k.Close() }
        }
    }
    return $msg
}

function Restart-YumFileExplorer {
    # Explorer reads shell extensions when it starts; Windows starts it again by itself (YUMRAM checks after 4 s).
    # 5.28.5: -NoWait only stops it - the page checks after 4 s without freezing its window (Start-YumFileExplorerIfGone).
    param([switch]$NoWait)
    try{ Get-Process -Name explorer -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq (Get-Process -Id $PID).SessionId } | Stop-Process -Force -ErrorAction SilentlyContinue }catch{}
    if($NoWait){ return }
    $end=(Get-Date).AddSeconds(4)
    while((Get-Date) -lt $end){ Start-Sleep -Milliseconds 250; if(Get-Process -Name explorer -ErrorAction SilentlyContinue){ return } }
    Start-Process -FilePath (Join-Path ([Environment]::GetFolderPath('Windows')) 'explorer.exe')
}

function Start-YumFileExplorerIfGone {
    if(-not (Get-Process -Name explorer -ErrorAction SilentlyContinue)){ Start-Process -FilePath (Join-Path ([Environment]::GetFolderPath('Windows')) 'explorer.exe') }
}
