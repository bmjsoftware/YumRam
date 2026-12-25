#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3: Disk cleanup never starts in a folder that is a link to another place, nor in a "Temp" folder that is really something
# else. A made-up user folder in TEMP; only the crash dump and Temp entries are cleaned, and only after every folder they
# would go to was found inside the made-up one.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path ([IO.Path]::GetFullPath($env:TEMP)) ('yum-moved-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp | Out-Null
$old=@{}; foreach($n in 'TEMP','APPDATA','LOCALAPPDATA','ProgramData','USERPROFILE','windir'){ $old[$n]=[Environment]::GetEnvironmentVariable($n) }
$oldDir=$script:Yum.ConfigDirectory; $oldFile=$script:Yum.ConfigFile; $links=New-Object System.Collections.Generic.List[string]
$put={ param([string]$File) [void][IO.Directory]::CreateDirectory((Split-Path $File)); [IO.File]::WriteAllText($File,'mine'); $f=New-Object IO.FileInfo $File; $f.LastWriteTime=$f.CreationTime=$f.LastAccessTime=(Get-Date).AddDays(-9) }
Initialize-YumDiskWalkType   # before TEMP points into the made-up folder
$link={ param([string]$At,[string]$To) [void][IO.Directory]::CreateDirectory((Split-Path $At)); $null=& cmd.exe /c mklink /J "$At" "$To"; Assert-That ([IO.Directory]::Exists($At)) 'The link is there.'; $links.Add($At) }
$cat={ param([string]$Key) @(Get-YumDiskJunkCategories | Where-Object { $_.Key -eq $Key })[0] }
$clean={ param([string]$Key)
    $out=@((& $cat $Key).Roots | Where-Object { -not ([IO.Path]::GetFullPath([string]$_)).StartsWith($tmp+'\',[StringComparison]::OrdinalIgnoreCase) })
    Assert-That ($out.Count -eq 0) ('Every folder lies inside the made-up one; outside: {0}' -f ($out -join '; ')); [void](Invoke-YumDiskCleanup -Keys $Key) }
try{
    $script:Yum.ConfigDirectory=Join-Path $tmp 'cfg'; $script:Yum.ConfigFile=Join-Path $tmp 'cfg\config.json'; New-Item -ItemType Directory -Path $script:Yum.ConfigDirectory | Out-Null
    $u=Join-Path $tmp 'Users\me'; $la=Join-Path $u 'AppData\Local'
    $env:USERPROFILE=$u; $env:APPDATA=Join-Path $u 'AppData\Roaming'; $env:LOCALAPPDATA=$la; $env:ProgramData=Join-Path $tmp 'ProgramData'; $env:windir=Join-Path $tmp 'Windows'; $env:TEMP=Join-Path $la 'Temp'
    function Get-ItemProperty { [CmdletBinding()]param($LiteralPath,$Path,$Name) throw 'nothing there' }   # no Steam, Downloads where it always is
    $far=Join-Path $tmp 'other drive\Stuff'; foreach($f in 'thesis.docx','game.dmp','sub\photo.jpg','setup.exe','old.log'){ & $put (Join-Path $far $f) }
    $farThere={ @([IO.Directory]::GetFiles($far,'*','AllDirectories')).Count -eq 5 }

    # 1. Where they always are: cleaned, and in the crash dump folder nothing but crash dumps.
    & $put (Join-Path $la 'CrashDumps\app.exe.123.dmp'); & $put (Join-Path $la 'CrashDumps\note.txt'); & $put (Join-Path $la 'Microsoft\Windows\WER\ReportArchive\a\Report.wer'); & $put (Join-Path $la 'Temp\left.tmp')
    $new=Join-Path $la 'CrashDumps\today.exe.5.dmp'; & $put $new; [IO.File]::SetLastWriteTime($new,(Get-Date).AddDays(-6)); [IO.File]::SetCreationTime($new,(Get-Date).AddDays(-6))
    & $clean 'Crash'; & $clean 'UserTemp'
    Assert-That ([IO.File]::Exists($new) -and (& $cat 'Crash').MinAgeHours -eq 168) 'A crash dump from the last seven days stays.'
    Assert-That (-not [IO.File]::Exists((Join-Path $la 'CrashDumps\app.exe.123.dmp')) -and -not [IO.File]::Exists((Join-Path $la 'Microsoft\Windows\WER\ReportArchive\a\Report.wer')) -and -not [IO.File]::Exists((Join-Path $la 'Temp\left.tmp'))) 'Leftovers go.'
    Assert-That ([IO.File]::Exists((Join-Path $la 'CrashDumps\note.txt'))) 'Something else among the crash dumps stays.'

    # 2. Moved with a link: nothing behind it goes, the size says 0, and the page says why.
    [IO.Directory]::Delete((Join-Path $la 'CrashDumps'),$true); & $link (Join-Path $la 'CrashDumps') $far
    [IO.Directory]::Delete((Join-Path $la 'Temp'),$true); & $link (Join-Path $la 'Temp') $far
    foreach($k in 'Crash','UserTemp'){ & $clean $k; Assert-That (& $farThere) ('Behind the link everything is still there: {0}' -f $k); Assert-That (@((& $cat $k).LeftAlone).Count -eq 1) ('Known as left alone: {0}' -f $k) }
    Assert-That ([YumDiskWalk]::Walk((Join-Path $la 'CrashDumps'),[string[]]@(),0,$true).Deleted -eq 0 -and (& $farThere)) 'The walker itself refuses too.'
    $m=@(Measure-YumDiskJunk | Where-Object { $_.Key -eq 'UserTemp' })[0]; Assert-That ($m.Bytes -eq 0 -and -not $m.Selected -and $m.AllLeftAlone -and $m.SubTitle -eq 'left alone: unusual place') ('The page: {0}' -f $m.SubTitle)
    # The crash dump folder is a link, the error reports beside it are where they always are: the same is said everywhere.
    & $put (Join-Path $la 'Microsoft\Windows\WER\ReportArchive\b\Report.wer'); $dumps=Join-Path $la 'CrashDumps'
    $m=@(Measure-YumDiskJunk | Where-Object { $_.Key -eq 'Crash' })[0]; Assert-That ($m.SubTitle -eq '1 files, part left alone' -and -not $m.AllLeftAlone) ('A part of it: {0}' -f $m.SubTitle)
    $say=Get-YumLeftAloneText -Items $m.LeftAlone
    Assert-That ($say -eq ("YUMRAM leaves this folder alone: $dumps`nIt, or a folder above it, is a link to another place. Files of your own may be there. It leads to $far.`n`nIf you want to clean it, open the folder and delete what you don't need yourself.")) ('On the right: {0}' -f $say)
    $script:Yum.Config.Logging=$true; try{ $r=@((Invoke-YumDiskCleanup -Keys 'Crash').Rows)[0] }finally{ $script:Yum.Config.Logging=$false }
    Assert-That ($r.Left -eq "left alone: $dumps" -and $r.Deleted -eq 1 -and (& $farThere)) ('After cleaning: {0}' -f $r.Left)
    Assert-That (@([IO.File]::ReadAllLines((Get-YumDiskCleanupLogPath)) | Where-Object { $_.EndsWith("left alone: $dumps") }).Count -eq 1) 'In the list of deleted files.'
    Assert-That ([IO.File]::ReadAllText((Join-Path $script:Yum.ConfigDirectory 'YUMRAM.log')).Contains("left alone: $dumps.")) 'In the log.'
    Assert-That ((Get-YumLeftAloneText -Items @()) -eq '' -and (Get-YumLeftAloneNote -Items @()) -eq '') 'Nothing left alone: nothing is said.'
    Assert-That ((Get-YumLeftAloneText -Items @([pscustomobject]@{Folder='D:\';Why='Drive';Target=''})) -match "a whole drive" -and (Get-YumLeftAloneText -Items @([pscustomobject]@{Folder='D:\X';Why='Name';Target=''})) -match "its name doesn't show that") 'The other two reasons.'
    # The page: no tick where everything is left alone, a line in the question, and "Look in the folder first" opens that folder.
    $page=[IO.File]::ReadAllText((Join-Path $repo 'UI\DiskCleanupPage.ps1')); $ast=[Management.Automation.Language.Parser]::ParseInput($page,[ref]$null,[ref]$null)
    foreach($fn in 'Get-YumDiskPickable'){ . ([scriptblock]::Create($ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fn },$true).Extent.Text)) }
    $pick=@(Get-YumDiskPickable -State @{Rows=@([pscustomobject]@{Key='a';Locked=$false;AllLeftAlone=$true},[pscustomobject]@{Key='b';Locked=$false;AllLeftAlone=$false},[pscustomobject]@{Key='c';Locked=$true;AllLeftAlone=$false})}); Assert-That ($pick.Count -eq 1 -and $pick[0].Key -eq 'b') 'Ticks.'
    Assert-That ([IO.File]::ReadAllText((Join-Path $repo 'UI\Xaml\DiskCleanup.xaml')).Contains('Binding="{Binding AllLeftAlone}" Value="True"><Setter TargetName="Pick" Property="IsEnabled" Value="False"/>')) 'The tick is off.'
    Assert-That ($page.Contains('Part of `"{0}`" is left alone: {1}') -and $page.Contains('$roots=@($it.LeftAlone |') -and $page.Contains('+$_.Left+'')''')) 'The question, the folder button and "Last clean".'

    # 3. Windows' TEMP setting points at something else.
    foreach($t in ([Environment]::GetFolderPath('Windows')),([IO.Path]::GetPathRoot($tmp))){   # only listed here, never cleaned
         $env:TEMP=$t; Assert-That (@((& $cat 'UserTemp').Roots).Count -eq 0) ('Not a Temp folder: {0}' -f $t) }
    foreach($yes in 'D:\Temp','D:\tmp','C:\Windows\Temp','C:\Users\ME~1\AppData\Local\Temp\2','E:\WinTemp','E:\my temp','E:\Temporary files'){ Assert-That (Test-YumTempFolderName -Path $yes) ('A Temp folder: {0}' -f $yes) }
    foreach($no in 'D:\','D:\Templates','D:\Stuff','D:\Attempts','C:\Users\me\Documents',''){ Assert-That (-not (Test-YumTempFolderName -Path $no)) ('No Temp folder: {0}' -f $no) }

    # 4. As administrator a link further up counts too; above the user's folder it doesn't (only an administrator can put one there).
    $env:TEMP=Join-Path $la 'Temp'; $real=Join-Path $tmp 'real'; & $put (Join-Path $real 'WER\ReportQueue\x.wer'); [void][IO.Directory]::CreateDirectory((Join-Path $la 'Other')); & $link (Join-Path $la 'Other\Windows') $real
    $q=Join-Path $la 'Other\Windows\WER\ReportQueue'
    Assert-That ((Test-YumCleanupFolder -Path $q -Elevated $false) -and -not (Test-YumCleanupFolder -Path $q -Elevated $true)) 'A link on the way.'
    $u2=Join-Path $tmp 'linked users'; & $link $u2 (Join-Path $tmp 'Users'); [void][IO.Directory]::CreateDirectory((Join-Path $la 'D3DSCache'))
    Assert-That (Test-YumCleanupFolder -Path (Join-Path $u2 'me\AppData\Local\D3DSCache') -Elevated $true -Bases @((Join-Path $u2 'me'))) 'Moved user folders are still cleaned.'
    $p=Get-YumCleanupFolderProblem -Path $q -Elevated $true; Assert-That ($p.Why -eq 'Link' -and $p.Target -eq (Join-Path $real 'WER\ReportQueue')) ('Where a link further up leads: {0}' -f $p.Target)
    Assert-That ((Get-YumCleanupFolderProblem -Path 'C:\').Why -eq 'Drive' -and (Get-YumCleanupFolderProblem -Path 'x').Why -eq 'Other') 'The other reasons.'
    foreach($no in 'C:\','C:','\\server\share'){ Assert-That (-not (Test-YumCleanupFolder -Path $no)) ('Never a whole drive: {0}' -f $no) }
    Assert-That (Test-YumCleanupFolder -Path (Join-Path $tmp 'not there')) 'A folder that isn''t there is no reason to say anything.'

    # 5. Every category goes through it; only Downloads may be a moved folder.
    $c=@(Select-YumCleanupFolders -Categories @([pscustomobject]@{Key='A';Roots=@((Join-Path $la 'CrashDumps'))},[pscustomobject]@{Key='B';TopOnly=$true;Roots=@((Join-Path $la 'CrashDumps'))}))
    Assert-That (@($c[0].Roots).Count -eq 0 -and @($c[0].LeftAlone).Count -eq 1 -and @($c[1].Roots).Count -eq 1) 'Taken out of one, kept in the other.'
    Assert-That (@(Get-YumDiskJunkCategories | Where-Object { $null -eq $_.PSObject.Properties['LeftAlone'] }).Count -eq 0) 'Every category was looked at.'
}finally{
    foreach($n in $old.Keys){ [Environment]::SetEnvironmentVariable($n,$old[$n]) }
    $script:Yum.ConfigDirectory=$oldDir; $script:Yum.ConfigFile=$oldFile
    foreach($l in $links){ try{ [IO.Directory]::Delete($l) }catch{} }   # the links first, never what is behind them
    if(-not @($links | Where-Object { [IO.Directory]::Exists($_) }).Count){ try{ [IO.Directory]::Delete($tmp,$true) }catch{} }
}
'CleanupMovedFolderTest passed.'
