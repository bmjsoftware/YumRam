#requires -Version 5.1
# 5.29.3 (Q-083): before YUMRAM is uninstalled, the question names what goes for good: files in quarantine and the backups of
# entries YUMRAM removed with other programs. A quiet uninstall leaves them. The uninstaller's own class (UninstallKeepsake in
# Launcher\YumramLauncher.cs) is compiled by itself and works on a made-up folder in TEMP; no YUMRAM.exe is built or started.
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
$root=[string](Join-Path ([IO.Path]::GetTempPath()) ('yumram-uninstall-says-'+[guid]::NewGuid().ToString('N').Substring(0,8)))
$had=$script:Yum.ConfigDirectory
function New-Text([string]$Rel){ $f=Join-Path $root $Rel; [void][IO.Directory]::CreateDirectory((Split-Path -Parent $f)); [IO.File]::WriteAllText($f,'x') }
function Test-There([string]$Rel){ $f=Join-Path $root $Rel; return ([IO.File]::Exists($f) -or [IO.Directory]::Exists($f)) }
try{
    [void][IO.Directory]::CreateDirectory($root)
    $src=[IO.File]::ReadAllText((Join-Path $repoRoot 'Launcher\YumramLauncher.cs'))
    $at=$src.IndexOf('internal static class UninstallKeepsake'); Assert-That ($at -gt 0) 'The launcher has the class.'
    $asm=@(Add-Type -PassThru -WarningAction SilentlyContinue -TypeDefinition ("using System;`nusing System.IO;`n"+$src.Substring($at)))
    $c=@($asm | Where-Object { $_.Name -eq 'UninstallKeepsake' })[0]; $any=[Reflection.BindingFlags]'NonPublic,Public,Static'
    function Get-Said([string]$Name){ return [string]$c.GetMethod($Name,$any).Invoke($null,[object[]]@([string]$root)) }
    function Remove-Own([string]$Dir,[bool]$Quiet){ [void]$c.GetMethod('DeleteFolder',$any).Invoke($null,[object[]]@([string]$root,[string]$Dir,[bool]$Quiet)) }

    # 1. The class looks where YUMRAM really keeps them.
    $script:Yum.ConfigDirectory=$root
    $q=(Get-YumClamAvPaths).Quarantine; $b=Get-YumUninstallBackupDirectory
    Assert-That ($q -eq (Join-Path $root 'clamav\quarantine') -and $b -eq (Join-Path $root 'uninstall-backups')) ('Same folders: {0}; {1}' -f $q,$b)

    # 2. Nothing in them: nothing is said, and a quiet uninstall keeps nothing.
    New-Text 'clamav\quarantine\index.json'
    Assert-That ((Get-Said 'Note') -eq '' -and (Get-Said 'KeptNote') -eq '') 'Empty: the question stays as it was.'
    Remove-Own 'clamav' $true; Remove-Own 'uninstall-backups' $true
    Assert-That (-not (Test-There 'clamav') -and -not (Test-There 'uninstall-backups')) 'Empty: a quiet uninstall deletes both folders.'

    # 3. One of each, then more.
    New-Text ('clamav\quarantine\{0}.quarantine' -f ('a'*32)); New-Text 'clamav\quarantine\index.json'; New-Text 'uninstall-backups\20261222-101010 Some app\1.reg'
    $n=Get-Said 'Note'
    Assert-That ($n -match "1 file in YUMRAM's quarantine is deleted for good" -and $n -match 'choose No and put it back' -and $n -match '1 backup of registry' -and $n.Contains($b)) ('One of each: {0}' -f $n)
    New-Text ('clamav\quarantine\{0}.quarantine' -f ('b'*32)); New-Text 'uninstall-backups\20261222-101010 Some app\2 task.xml'; New-Text 'uninstall-backups\20261222-111111 Other\1 startup.reg'
    $n=Get-Said 'Note'
    Assert-That ($n -match "2 files in YUMRAM's quarantine are deleted for good" -and $n -match '3 backups of registry') ('More: {0}' -f $n)

    # 4. Quiet: both stay, everything else goes, and the record says where they are.
    New-Text 'clamav\last-scan.txt'; New-Text 'clamav\engine\old.dll'; New-Text 'clamav\freshclam.conf'; New-Text 'diagnostics\a.txt'
    [IO.File]::WriteAllText((Join-Path $root 'clamav\freshclam.conf'),('DatabaseDirectory "{0}"' -f (Join-Path $root 'clamav\database')))   # the ClamAV an older YUMRAM set up
    $k=Get-Said 'KeptNote'; Assert-That ($k.Contains($q) -and $k.Contains($b)) ('The record names both: {0}' -f $k)
    foreach($d in 'clamav','uninstall-backups','diagnostics'){ Remove-Own $d $true }
    Assert-That ((Test-There ('clamav\quarantine\{0}.quarantine' -f ('a'*32))) -and (Test-There 'clamav\quarantine\index.json')) 'Quiet: quarantine stays, with its list.'
    Assert-That (Test-There 'uninstall-backups\20261222-101010 Some app\2 task.xml') 'Quiet: the backups stay.'
    Assert-That (-not (Test-There 'clamav\last-scan.txt') -and -not (Test-There 'clamav\engine') -and -not (Test-There 'diagnostics')) 'Quiet: everything else goes.'

    # 5. Asked and answered with Yes: everything goes, as the question said.
    foreach($d in 'clamav','uninstall-backups'){ Remove-Own $d $false }
    Assert-That (-not (Test-There 'clamav') -and -not (Test-There 'uninstall-backups')) 'After Yes both are gone.'

    # A ClamAV that YUMRAM didn't set up, in a folder of the same name: YUMRAM's own files go, the rest stays.
    foreach($f in 'clamav\engine\clamd.exe','clamav\freshclam.conf','clamav\mine.txt','clamav\quarantine\mine.txt','clamav\last-scan.txt','clamav\quarantine\index.json'){ New-Text $f }
    Remove-Own 'clamav' $false
    foreach($f in 'clamav\engine\clamd.exe','clamav\freshclam.conf','clamav\mine.txt','clamav\quarantine\mine.txt'){ Assert-That (Test-There $f) ('Somebody else''s file stays: {0}' -f $f) }
    foreach($f in 'clamav\last-scan.txt','clamav\quarantine\index.json'){ Assert-That (-not (Test-There $f)) ('YUMRAM''s file goes: {0}' -f $f) }
    # A kept game shortcut that is still there couldn't be put back on the desktop: it stays.
    New-Text 'Game shortcuts\Desktop\Game.lnk'; [void][IO.Directory]::CreateDirectory((Join-Path $root 'Game shortcuts\Public desktop')); Remove-Own 'Game shortcuts' $false
    Assert-That ((Test-There 'Game shortcuts\Desktop\Game.lnk') -and -not (Test-There 'Game shortcuts\Public desktop')) 'A shortcut that is still kept stays; empty folders go.'

    # 6. The uninstaller uses it: in the question, and for every folder it deletes.
    $u=$src.Substring($src.IndexOf('static int Uninstall(string root, bool silent)')); $u=$u.Substring(0,$u.IndexOf('internal static readonly string[] MenuKeys'))
    Assert-That ($u.Contains('string forGood = UninstallKeepsake.Note(root);') -and $u.Contains('"Remove YUMRAM and its settings from this PC?" + OwnFolder.Question(other, rootFull) + forGood + UninstallKeepsake.DnsNote(root, false)')) 'It is in the question.'
    Assert-That ($u -match 'MessageBoxButtons\.YesNo, MessageBoxIcon\.Question, MessageBoxDefaultButton\.Button2\) != DialogResult\.Yes\) return 2;') 'No is always the marked button (D-099): Enter never removes YUMRAM.'
    Assert-That ($u.Contains('foreach (var d in OwnDirs) UninstallKeepsake.DeleteFolder(rootFull, d, silent);') -and -not $u.Contains('Directory.Delete(')) 'No folder is deleted past it.'
}finally{
    $script:Yum.ConfigDirectory=$had
    try{ [IO.Directory]::Delete($root,$true) }catch{}
}
'UninstallSaysTest passed.'
