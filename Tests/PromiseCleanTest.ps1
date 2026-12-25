#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# D-041 (CEO, 5.29.3): Disk cleanup, "only caches: never your messages, logins, downloads, games, saves or settings", and
# "games, saves and settings are never touched" for the Steam libraries; browsers keep cookies and saved passwords. Tests\promises.txt names this test next to both.
# A made-up user folder with every app the list knows and a made-up Steam library. Next to each folder that is cleaned lie
# the things people care about. Then both entries are cleaned for real, and everything of the person must still be there.
# Before the clean: every folder it would go to must lie inside the made-up one. Otherwise the test stops.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path ([IO.Path]::GetFullPath($env:TEMP)) ('yum-clean-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp | Out-Null
$old=@{}; foreach($n in 'APPDATA','LOCALAPPDATA','ProgramData','USERPROFILE'){ $old[$n]=[Environment]::GetEnvironmentVariable($n) }
$oldDir=$script:Yum.ConfigDirectory; $oldFile=$script:Yum.ConfigFile
try{
    $script:Yum.ConfigDirectory=Join-Path $tmp 'cfg'; $script:Yum.ConfigFile=Join-Path $tmp 'cfg\config.json'; New-Item -ItemType Directory -Path $script:Yum.ConfigDirectory | Out-Null
    $u=Join-Path $tmp 'Users\me'; $steam=Join-Path $tmp 'Steam'
    $env:USERPROFILE=$u; $env:APPDATA=Join-Path $u 'AppData\Roaming'; $env:LOCALAPPDATA=Join-Path $u 'AppData\Local'; $env:ProgramData=Join-Path $tmp 'ProgramData'
    $script:Yum['TestSteamLibraries']=@($steam)
    function Get-ItemProperty { [CmdletBinding()]param($LiteralPath,$Path,$Name) [pscustomobject]@{SteamPath=$steam} }   # Steam's folder, as the registry would say it
    $put={ param([string]$File) New-Item -ItemType Directory -Path (Split-Path $File) -Force | Out-Null; [IO.File]::WriteAllText($File,('mine: '+$File)) }
    foreach($s in 'steamapps\shadercache\440','steamapps\temp\440','steamapps\workshop\temp'){ & $put (Join-Path $steam "$s\junk.bin") }
    foreach($s in 'steamapps\common\Game\game.exe','steamapps\common\Game\saves\slot1.sav','steamapps\downloading\440\part.bin','steamapps\workshop\content\440\1\mod.bin','steamapps\appmanifest_440.acf','userdata\1\440\remote\save.dat','userdata\1\config\localconfig.vdf','config\loginusers.vdf'){ & $put (Join-Path $steam $s) }
    & $put (Join-Path $steam 'steam.exe')
    # Apps whose folder is only on the list when it is there.
    foreach($s in 'Local\Packages\Claude_test\LocalCache\Roaming\Claude\Cache','Local\Adobe\Acrobat\DC\Cache','Roaming\GIMP\2.10\tmp'){ & $put (Join-Path $u "AppData\$s\junk.bin") }
    # Browsers: two profiles each, and Firefox.
    foreach($b in 'Local\Google\Chrome\User Data','Local\Microsoft\Edge\User Data','Local\BraveSoftware\Brave-Browser\User Data','Local\Vivaldi\User Data','Roaming\Opera Software\Opera Stable'){ foreach($s in 'Default','Profile 1'){ foreach($c in 'Cache','Code Cache','GPUCache'){ & $put (Join-Path $u "AppData\$b\$s\$c\junk.bin") } } }
    & $put (Join-Path $u 'AppData\Local\Mozilla\Firefox\Profiles\x.default\cache2\junk.bin')
    foreach($s in 'logins.json','key4.db','cookies.sqlite','places.sqlite'){ & $put (Join-Path $u "AppData\Roaming\Mozilla\Firefox\Profiles\x.default\$s") }
    $keys='AppCache','SteamLibraries','Browser'
    $roots=@(Get-YumDiskJunkCategories | Where-Object { $keys -contains $_.Key } | ForEach-Object { $_.Roots } | Where-Object { $_ })
    $out=@($roots | Where-Object { -not ([IO.Path]::GetFullPath([string]$_)).StartsWith($tmp+'\',[StringComparison]::OrdinalIgnoreCase) })
    Assert-That ($roots.Count -ge 60 -and $out.Count -eq 0) ('Every folder lies inside the made-up one ({0}); outside: {1}' -f $roots.Count,($out -join '; '))
    # Beside every cleaned folder: what must stay.
    foreach($r in $roots){
        & $put (Join-Path $r 'f_000001'); & $put (Join-Path $r 'deep\er\data_1')
        $p=Split-Path $r
        foreach($s in 'Cookies','Network\Cookies','Login Data','History','Bookmarks','settings.json','Preferences','Local Storage\leveldb\000003.log','IndexedDB\messages\1.ldb','Session Storage\1.log','downloads\mine.zip','saves\slot1.sav','Backups\note.txt'){ $f=Join-Path $p $s; if(@($roots | Where-Object { $f.StartsWith($_+'\',[StringComparison]::OrdinalIgnoreCase) }).Count -eq 0){ & $put $f } }
    }
    $inside={ param([string]$File) @($roots | Where-Object { $File.StartsWith($_+'\',[StringComparison]::OrdinalIgnoreCase) }).Count -gt 0 }
    $all=@([IO.Directory]::GetFiles($tmp,'*','AllDirectories')); $junk=@($all | Where-Object { & $inside $_ }); $mine=@($all | Where-Object { -not (& $inside $_) })
    Assert-That ($junk.Count -ge 2*$roots.Count -and $mine.Count -ge 60) ('{0} files to clean, {1} to keep.' -f $junk.Count,$mine.Count)

    $r=Invoke-YumDiskCleanup -Keys $keys
    $left=@($junk | Where-Object { [IO.File]::Exists($_) })
    Assert-That (@($r.Rows).Count -eq 3 -and $left.Count -eq 0) ('It really cleaned; left: {0}' -f ($left -join '; '))
    $gone=@($mine | Where-Object { -not [IO.File]::Exists($_) -or [IO.File]::ReadAllText($_) -cne ('mine: '+$_) })
    Assert-That ($gone.Count -eq 0) ('Everything of the person is there, unchanged. Not: {0}' -f ($gone -join '; '))
    Write-Host ('PASS: PromiseCleanTest ({0} folders, {1} files cleaned, {2} kept)' -f $roots.Count,$junk.Count,$mine.Count)
}finally{
    foreach($n in $old.Keys){ [Environment]::SetEnvironmentVariable($n,$old[$n]) }
    $script:Yum.ConfigDirectory=$oldDir; $script:Yum.ConfigFile=$oldFile; [void]$script:Yum.Remove('TestSteamLibraries')
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
