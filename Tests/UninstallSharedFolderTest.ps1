#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3: YUMRAM in a folder with other things (the zip unpacked in Downloads, a tools drive). Uninstalling deletes YUMRAM's own
# files and nothing else, also in folders with everyday names like Tools, Config or Core. The classes that do it are compiled by
# themselves and work on a made-up folder in TEMP; no YUMRAM.exe is built or started.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$box=Join-Path ([IO.Path]::GetFullPath($env:TEMP)) ('yumram-shared-'+[guid]::NewGuid().ToString('N').Substring(0,8)); $root=Join-Path $box 'place'; $far=Join-Path $box 'far'
$put={ param([string]$Rel,[string]$Text='x',[string]$In=$root) $f=Join-Path $In $Rel; [void][IO.Directory]::CreateDirectory((Split-Path -Parent $f)); [IO.File]::WriteAllText($f,$Text) }
$there={ param([string]$Rel,[string]$In=$root) $f=Join-Path $In $Rel; [IO.File]::Exists($f) -or [IO.Directory]::Exists($f) }
$listFile=Join-Path $repo 'Launcher\program-files.txt'

# 1. The list names every file that ships, once.
$list=@([IO.File]::ReadAllLines($listFile) | Where-Object { $_ -and -not $_.StartsWith('#') })
$ships=@(foreach($d in 'App','Config','Core','UI'){ Get-ChildItem -LiteralPath (Join-Path $repo $d) -Recurse -File | ForEach-Object { $_.FullName.Substring($repo.Length+1).Replace('\','/') } })+@('Launcher/SafeZip.cs','Launcher/YUMRAM.ico','Launcher/program-files.txt','Tools/Bench-CpuCare.ps1')
if((Get-Command git -ErrorAction SilentlyContinue) -and (Test-Path -LiteralPath (Join-Path $repo '.git'))){ $known=@(& git -C $repo ls-files -- App Config Core UI); $ships=@($ships | Where-Object { $known -contains $_ -or $_ -match '^(Launcher|Tools)/' }) }   # not what only lies around here
$missing=@($ships | Where-Object { $list -notcontains $_ })
Assert-That ($ships.Count -gt 100 -and -not $missing.Count) ('Uninstalling would leave these behind - add them to Launcher\program-files.txt: {0}' -f ($missing -join ', '))
Assert-That (@($list | Sort-Object -Unique).Count -eq $list.Count) 'Every name once.'
Assert-That (-not @($list | Where-Object { $_ -notmatch '^(App|Config|Core|UI|Launcher|Tools)/' }).Count) 'Only files in the program folders.'
$pack=[IO.File]::ReadAllText((Join-Path $repo 'Tools\Build-Release.ps1'))
Assert-That ($pack.Contains("'Launcher\program-files.txt'")) 'The list ships with the program.'
$shipsTools=@([regex]::Matches($pack,'Join-Path \$root ''((?:Launcher|Tools)\\[^'']+)''\) -Destination \(Join-Path \$stage') | ForEach-Object { $_.Groups[1].Value.Replace('\','/') })
Assert-That ($shipsTools.Count -ge 4 -and -not @($shipsTools | Where-Object { $list -notcontains $_ }).Count) ('Everything packed from Launcher and Tools is on it: {0}' -f ($shipsTools -join ', '))

try{
    $cs=[IO.File]::ReadAllText((Join-Path $repo 'Launcher\YumramLauncher.cs'))
    $a=$cs.IndexOf('internal static class OwnFolder'); $b=$cs.IndexOf('internal static class PausedPrograms'); Assert-That ($a -gt 0 -and $b -gt $a) 'The launcher has the class.'
    $refs=@('System.IO.Compression'); if($PSVersionTable.PSVersion.Major -le 5){ $refs+='System.Core' }
    [void](Add-Type -PassThru -ReferencedAssemblies $refs -TypeDefinition ([IO.File]::ReadAllText((Join-Path $repo 'Launcher\SafeZip.cs'))))
    $own=@(Add-Type -PassThru -ReferencedAssemblies @($refs | Where-Object { $_ -eq 'System.Core' }) -TypeDefinition ("using System;`nusing System.IO;`nusing System.Collections.Generic;`n"+$cs.Substring($a,$b-$a)) | Where-Object { $_.Name -eq 'OwnFolder' })[0]; $any=[Reflection.BindingFlags]'NonPublic,Public,Static'
    $names={ param([string]$Name) $m=[regex]::Match($cs,'static readonly string\[\] '+$Name+'\s*=\s*\{(.*?)\};','Singleline'); Assert-That $m.Success ('The list {0} is found.' -f $Name); ,[string[]]@([regex]::Matches(($m.Groups[1].Value -replace '//[^\n]*',''),'"([^"]+)"') | ForEach-Object { $_.Groups[1].Value }) }
    $ownFiles=& $names 'OwnFiles'; $ownDirs=& $names 'OwnDirs'; $programDirs=& $names 'ProgramDirs'
    foreach($no in @($programDirs)+@('Runtime','diagnostics','dist')){ Assert-That ($ownDirs -notcontains $no) ('No whole folder with an everyday name: {0}' -f $no) }

    # 2. A folder that YUMRAM shares: every file it ships, what it writes, and somebody's own files right beside them.
    foreach($rel in $list){ & $put $rel.Replace('/','\') }
    Copy-Item -LiteralPath $listFile -Destination (Join-Path $root 'Launcher\program-files.txt') -Force
    $written='config.json','config.json.tmp','config.json~RF1a2b3c.TMP','YUMRAM.log','icon-blue.ico','config.damaged-1.json','research-live-results-7.tmp','diagnostics\diag-state.json','diagnostics\diag-samples-20261224.csv','Runtime\Research-Diagnostics.log','Runtime\TypeCache\YumScan.Engine-0123456789abcdef.dll','Runtime\TypeCache\YumMem-0123456789abcdef.dll.77.tmp','Runtime\research-queue-1.json','Runtime\Updates\YUMRAM-update-5.29.4\VERSION'
    foreach($rel in $written){ & $put $rel }; & $put 'config.json' '{"UIRefreshIntervalSeconds":1}'
    & $put 'README.md' '# YUMRAM'; & $put 'CHANGELOG.md' '# My own changes'; & $put 'LICENSE' 'GNU'; & $put 'VERSION' '5.29.3'; & $put 'YUMRAM.exe'
    $mine='Tools\mine.ps1','Tools\sub\mine.txt','Config\settings.ini','Core\notes.txt','UI\Xaml\mine.xaml','App\my app.txt','Launcher\games.lnk','dist\build.zip','Runtime\jre\java.dll','Runtime\TypeCache\other.dll','diagnostics\report.docx','work.tmp','photo.jpg','stats.json','history.json','state.json','clamav\mine.txt'
    foreach($rel in $mine){ & $put $rel 'mine' }
    # Windows PowerShell hands a list made with New-Object over in a wrapper that .NET's Invoke doesn't take: each value is
    # unwrapped first (a for loop, so an array among the values stays one value).
    $call={ param([string]$Name,[object[]]$With) $plain=New-Object object[] $With.Count; for($i=0;$i -lt $With.Count;$i++){ $v=$With[$i]; if($v -is [psobject]){ $v=$v.PSObject.BaseObject }; $plain[$i]=$v }; $own.GetMethod($Name,$any).Invoke($null,$plain) }
    $ours=New-Object Collections.Generic.List[string]; $others=New-Object Collections.Generic.List[string]
    $sort={ param($Brought,[bool]$Alone,[bool]$After) $ours.Clear(); $others.Clear(); [void](& $call 'Sort' @([string]$root,$Brought,[string[]]@(),[string[]]$programDirs,[string[]]$ownDirs,[string[]]$ownFiles,$Alone,$After,$ours,$others)) }
    $read=[YumZip.ProgramList]::Read([string[]]@($root)); Assert-That ($read.Contains('Core\Guard.ps1') -and $read.Contains('VERSION') -and $read.Count -eq ($list.Count+5)) ('The list is read: {0}' -f $read.Count)
    & $sort $read $false $false
    foreach($rel in $mine){ $top=$rel.Split('\')[0]; Assert-That ($others -contains $rel -or $others -contains $top) ('The question knows it stays: {0}' -f $rel); Assert-That ($ours -notcontains $rel) ('Not counted as YUMRAM''s: {0}' -f $rel) }
    foreach($rel in @($list | ForEach-Object { $_.Replace('/','\') })+$written+@('README.md','VERSION')){ Assert-That ($ours -contains $rel -and $others -notcontains $rel) ('Counted as YUMRAM''s: {0}' -f $rel) }
    Assert-That ((& $call 'Question' @($others,[string]$root)) -eq ("`n`nOther files in this folder stay: "+$root)) 'The question says that other files stay, and where.'
    [YumZip.ProgramList]::Remove([string]$root,$read)
    [void]$own.GetMethod('RemoveFiles',$any).Invoke($null,[object[]]@([string]$root,[string[]]$ownFiles,$false))
    & $sort $read $false $true
    Assert-That ($ours.Count -eq 0 -and $others.Count -gt 0) ('Afterwards only other files are left: {0}' -f ($ours -join ', '))
    Assert-That ((& $call 'Ending' @($ours,$others,[string]$root,'L')) -eq ("YUMRAM has been removed. Other files were in its folder, and YUMRAM left them there:`n"+$root)) 'The ending says so.'
    foreach($rel in $mine){ Assert-That ((& $there $rel) -and [IO.File]::ReadAllText((Join-Path $root $rel)) -eq 'mine') ('Somebody''s own file stays: {0}' -f $rel) }
    foreach($rel in $list+$written+@('README.md','VERSION')){ Assert-That (-not (& $there $rel.Replace('/','\'))) ('YUMRAM''s file goes: {0}' -f $rel) }
    Assert-That ((& $there 'CHANGELOG.md') -and (& $there 'LICENSE')) 'A text at the top that doesn''t name YUMRAM may be another program''s.'
    Assert-That (-not (& $there 'Core\Admin') -and -not (& $there 'Runtime\Updates') -and (& $there 'Runtime')) 'Folders go when they are empty, only then.'

    # 3. YUMRAM alone in its folder: nothing but YUMRAM.exe is left, which its last step removes.
    [IO.Directory]::Delete($root,$true); foreach($rel in $list){ & $put $rel.Replace('/','\') }; foreach($rel in $written){ & $put $rel }; & $put 'clamav\last-scan.txt'; Copy-Item -LiteralPath $listFile -Destination (Join-Path $root 'Launcher\program-files.txt') -Force
    & $put 'README.md' '# YUMRAM'; & $put 'CHANGELOG.md' '# YUMRAM'; & $put 'LICENSE' 'GNU'; & $put 'VERSION' '5.29.3'; & $put 'YUMRAM.exe'
    $read=[YumZip.ProgramList]::Read([string[]]@($root)); $clam=[string[]]@('clamav\last-scan.txt')
    Assert-That ([bool](& $call 'Only' @([string]$root,[string[]]$programDirs,[string[]]$ownDirs,[string[]]$ownFiles))) 'Nothing foreign is there.'
    $ours.Clear(); $others.Clear(); [void](& $call 'Sort' @([string]$root,$read,$clam,[string[]]$programDirs,[string[]]$ownDirs,[string[]]$ownFiles,$true,$false,$ours,$others))
    Assert-That ($others.Count -eq 0 -and $ours -contains 'config.json' -and $ours -contains 'clamav\last-scan.txt') ('Everything is YUMRAM''s, a damaged settings file too: {0}' -f ($others -join ', '))
    Assert-That ((& $call 'Question' @($others,[string]$root)) -eq '') 'Then the question says nothing about other files.'
    [IO.Directory]::Delete((Join-Path $root 'clamav'),$true)
    # A file that is in use can't be deleted: the ending names it and doesn't say YUMRAM is gone.
    $busy=[IO.File]::Open((Join-Path $root 'config.json'),'Open','Read','None')
    try{
        [YumZip.ProgramList]::Remove([string]$root,$read); [void]$own.GetMethod('RemoveFiles',$any).Invoke($null,[object[]]@([string]$root,[string[]]$ownFiles,$true)); & $sort $read $true $true
        Assert-That (($ours -join ',') -eq 'config.json') ('Left: {0}' -f ($ours -join ', '))
        $said=[string](& $call 'Ending' @($ours,$others,[string]$root,'C:\T\log.txt'))
        Assert-That ($said -eq ("YUMRAM isn't fully removed. These files couldn't be deleted:`nconfig.json`n`nThey're in "+$root+". Restart your PC, then you can delete these files yourself. The full list is in C:\T\log.txt.")) ('Said: {0}' -f $said)
        Assert-That ((& $call 'LogLine' @($ours,$others,[string]$root)).EndsWith((Join-Path $root 'config.json'))) 'The record has the whole path.'
    }finally{ $busy.Dispose() }
    $seven=New-Object Collections.Generic.List[string]; 1..7 | ForEach-Object { $seven.Add("f$_") }; $said=[string](& $call 'Ending' @($seven,$others,[string]$root,'L'))
    Assert-That ($said.Contains("f5`nand 2 more") -and -not $said.Contains('f6')) 'Five names at most, then how many more.'
    Assert-That ((& $call 'Ending' @((New-Object Collections.Generic.List[string]),(New-Object Collections.Generic.List[string]),[string]$root,'L')) -eq 'YUMRAM has been removed.') 'Everything gone, nothing else there.'
    [void]$own.GetMethod('RemoveFiles',$any).Invoke($null,[object[]]@([string]$root,[string[]]$ownFiles,$true))
    $left=@([IO.Directory]::GetFileSystemEntries($root) | ForEach-Object { [IO.Path]::GetFileName($_) }); Assert-That (($left -join ',') -eq 'YUMRAM.exe') ('Left: {0}' -f ($left -join ', '))

    # 4. A program folder that is a link: what is behind it stays.
    & $put 'Guard.ps1' 'far' $far; & $put 'Core\x' 'x'; [IO.Directory]::Delete((Join-Path $root 'Core'),$true)
    $null=& cmd.exe /c mklink /J "$root\Core" "$far"; Assert-That (& $there 'Core\Guard.ps1') 'The link works.'
    [YumZip.ProgramList]::Remove([string]$root,[YumZip.ProgramList]::Read([string[]]@($repo)))
    Assert-That ([IO.File]::ReadAllText((Join-Path $far 'Guard.ps1')) -eq 'far') 'Nothing is deleted through a link.'
    [IO.Directory]::Delete((Join-Path $root 'Core'))

    # 5. Lines that point elsewhere count for nothing, and without a list the folders go only when nothing foreign is there.
    & $put 'Launcher\program-files.txt' "..\..\far\Guard.ps1`r`nC:\Windows\win.ini`r`n/etc`r`nCore/Guard.ps1`r`n"
    $read=[YumZip.ProgramList]::Read([string[]]@($root)); Assert-That ($read.Count -eq 6 -and $read.Contains('Core\Guard.ps1')) ('Only the good line: {0}' -f ($read -join ', '))
    Assert-That ($null -eq [YumZip.ProgramList]::Read([string[]]@($far,"$box\not there"))) 'No list: said.'
    $only={ [bool]$own.GetMethod('Only',$any).Invoke($null,[object[]]@([string]$root,[string[]]$programDirs,[string[]]$ownDirs,[string[]]$ownFiles)) }
    & $put 'config.json'; Assert-That (& $only) 'Only YUMRAM''s things.'; & $put 'photo.jpg'; Assert-That (-not (& $only)) 'Something else is there.'

    # 6. The uninstaller, the backup and going back use the list.
    $u=$cs.Substring($cs.IndexOf('static int Uninstall(string root, bool silent)')); $u=$u.Substring(0,$u.IndexOf('internal static readonly string[] MenuKeys'))
    Assert-That ($u.Contains('if (brought != null) YumZip.ProgramList.Remove(rootFull, brought);') -and $u.Contains('bool alone = OwnFolder.Only(rootFull, ProgramDirs, OwnDirs, OwnFiles);') -and $u.Contains('else if (alone) foreach') -and $u.Contains('OwnFolder.RemoveFiles(rootFull, OwnFiles, alone);') -and $u.Contains('MessageBox.Show(OwnFolder.Ending(own, other, rootFull,')) 'Uninstall.'
    Assert-That ([regex]::Matches($cs,'CopyProgramFiles\([^;]*, null\);').Count -eq 1 -and $cs.Contains('CopyProgramFiles(staging, target, false, false, null);')) 'Only the checked package is copied whole.'
}finally{
    try{ if([IO.Directory]::Exists("$root\Core") -and ([IO.File]::GetAttributes("$root\Core") -band [IO.FileAttributes]::ReparsePoint)){ [IO.Directory]::Delete("$root\Core") } }catch{}
    try{ [IO.Directory]::Delete($box,$true) }catch{}
}
'UninstallSharedFolderTest passed.'
