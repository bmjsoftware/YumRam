#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.6 (GitHub #37): QA sweep of cleanup, uninstaller, updates and shredder.
#  1. Disk cleanup empties the Recycle Bin BEFORE any category that sends files there (Old installers), so ticking both
#     can never lose the installers. Tried with pretend categories on throwaway folders - the real Recycle Bin and the
#     real Downloads folder are never touched.
#  2. Leftovers: a name in uninstall-history.txt no longer skips the installed-program check (a reinstalled program is
#     never offered), and a folder that changed after the uninstall gets the usual age check.
#  3. Updates: admin-retry results are read one per program; Stop also stops the queued driver / firmware installs.
#  4. Shredder: only symbolic links and junctions count as links; online-only cloud files are only deleted, and the
#     result says so instead of "cannot be recovered".
#  5. Disk cleanup text no longer says Windows' own tools do the work; the Uninstaller's source link is a real,
#     keyboard-reachable button with a screen-reader name, and no text in these windows is under 12.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
function Save-YumConfig { return $true }   # never write the real config.json from this test

$box=Join-Path $env:TEMP ('yum-qa5286-'+[guid]::NewGuid().ToString('N'))
$oldDir=$script:Yum.ConfigDirectory
New-Item -ItemType Directory -Path $box -Force | Out-Null
try{
    # ---- 1. Recycle Bin first ----
    $real=@(Get-YumDiskJunkCategories)
    $keys=@($real | ForEach-Object { [string]$_.Key })
    Assert-That ([array]::IndexOf($keys,'OldInstallers') -ge 0 -and [array]::IndexOf($keys,'Recycle') -ge 0) 'Both Old installers and Recycle Bin exist.'
    $ord=@(Get-YumDiskCleanOrder -Categories $real)
    Assert-That ($ord.Count -eq $real.Count -and [string]$ord[0].Key -eq 'Recycle') 'The Recycle Bin is cleaned first of all categories.'
    $rest=@($ord | Select-Object -Skip 1 | ForEach-Object { [string]$_.Key }); $want=@($keys | Where-Object { $_ -ne 'Recycle' })
    Assert-That (($rest -join ',') -eq ($want -join ',')) 'Every other category keeps its order.'
    Assert-That (@(Get-YumDiskCleanOrder -Categories @()).Count -eq 0) 'No categories: nothing to order.'
    $recycleCat=@($real | Where-Object { $_.Key -eq 'Recycle' })[0]
    Assert-That ([string]$recycleCat.Effect -match 'emptied first') 'The Recycle Bin explains it is emptied first.'

    # A whole clean with pretend categories on throwaway folders, ticked in the dangerous order.
    $dl=Join-Path $box 'Downloads'; $bin=Join-Path $box 'Bin'; New-Item -ItemType Directory -Path $dl,$bin -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $dl 'setup.exe'),'x'); [IO.File]::WriteAllText((Join-Path $bin 'old-deleted.txt'),'y')
    $script:Yum.ConfigDirectory=$box
    function Get-YumDiskJunkCategories {
        @([pscustomobject]@{Key='OldInstallers';Name='Pretend installers';Advice='YourCall';Admin=$false;Auto=$false;MinAgeHours=0;Patterns=@('*.exe');Roots=@($dl);Why='';Effect=''}
          [pscustomobject]@{Key='Recycle';Name='Pretend Recycle Bin';Advice='YourCall';Admin=$false;Auto=$false;MinAgeHours=0;Patterns=@();Roots=@($bin);Why='';Effect=''})
    }
    $pg=[hashtable]::Synchronized(@{})
    $res=Invoke-YumDiskCleanup -Keys @('OldInstallers','Recycle') -Progress $pg
    $rows=@($res.Rows)
    Assert-That ($rows.Count -eq 2 -and [string]$rows[0].Key -eq 'Recycle' -and [string]$rows[1].Key -eq 'OldInstallers') ('The bin is emptied before the installers move: {0}' -f (($rows | ForEach-Object { $_.Key }) -join ','))
    Assert-That ([int]$pg.Total -eq 2 -and [int]$pg.Done -eq 2 -and [bool]$pg.Finished) 'Progress counts both categories.'
    Assert-That (-not (Test-Path -LiteralPath (Join-Path $bin 'old-deleted.txt')) -and -not (Test-Path -LiteralPath (Join-Path $dl 'setup.exe'))) 'Both pretend categories were cleaned.'
    $script:Yum.ConfigDirectory=$oldDir

    # ---- 2. Leftovers and the uninstall history ----
    $prog=Join-Path $box 'Program Files'; $data=Join-Path $box 'AppData'
    New-Item -ItemType Directory -Path $prog,$data -Force | Out-Null
    $mk={ param([string]$Dir,[datetime]$When) New-Item -ItemType Directory $Dir -Force | Out-Null; $p=Join-Path $Dir 'settings.ini'; [IO.File]::WriteAllText($p,('x'*70000)); (Get-Item -LiteralPath $p).LastWriteTime=$When; (Get-Item -LiteralPath $Dir).LastWriteTime=$When }
    $now=Get-Date
    & $mk (Join-Path $prog 'Zappo Tool') $now.AddDays(-20)     # uninstalled, then installed again -> never offered
    & $mk (Join-Path $data 'Zappo Tool') $now.AddDays(-2)      # its live settings -> never offered
    & $mk (Join-Path $prog 'Gonzo Editor') $now.AddDays(-2)    # uninstalled yesterday, unchanged since -> offered
    & $mk (Join-Path $prog 'Remo App') $now.AddDays(-1)        # changed after its uninstall -> usual age check (too new)
    $fmt='yyyy-MM-dd HH:mm'; $inv=[Globalization.CultureInfo]::InvariantCulture; $tab=[string][char]9
    [IO.File]::WriteAllLines((Join-Path $box 'uninstall-history.txt'),[string[]]@('YUMRAM uninstall history (newest last)','',
        ($now.AddDays(-10).ToString($fmt,$inv)+$tab+'Zappo Tool 3.1'+$tab+'uninstalled'),
        ($now.AddDays(-1).ToString($fmt,$inv)+$tab+'Gonzo Editor 2.0'+$tab+'uninstalled'),
        ($now.AddDays(-5).ToString($fmt,$inv)+$tab+'Remo App'+$tab+'uninstalled')))
    $installed=@([pscustomobject]@{Name='Zappo Tool 3.2';Publisher='Zappo Labs';InstallLocation='';DisplayIcon='';UninstallString=''})
    $script:Yum.ConfigDirectory=$box
    $found=@(Find-YumOrphanLeftovers -Programs $installed -Roots @(@{P=$prog;Kind='Program'},@{P=$data;Kind='Data'}) -MenuFolders @() -NoSystem)
    $script:Yum.ConfigDirectory=$oldDir
    $by={ param([string]$Root,[string]$Leaf) @($found | Where-Object { [string]$_.Path -eq (Join-Path $Root $Leaf) }) | Select-Object -First 1 }
    Assert-That ($null -eq (& $by $prog 'Zappo Tool') -and $null -eq (& $by $data 'Zappo Tool')) 'A reinstalled program''s folders are never offered, even with a name in the uninstall history.'
    $g=& $by $prog 'Gonzo Editor'
    Assert-That ($null -ne $g -and [string]$g.Note -match 'Gonzo Editor, which was uninstalled') 'A folder of a program uninstalled yesterday is still offered right away.'
    Assert-That ($null -eq (& $by $prog 'Remo App')) 'A folder that changed after the uninstall gets the usual age check.'

    # ---- 3. Updates ----
    $up=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\UpdatesPage.ps1'))
    Assert-That ($up -match 'ResultFile -Raw \| ConvertFrom-Json \| ForEach-Object \{ \$_ \}') 'Admin-retry results are unrolled one per program.'
    Assert-That (-not ($up -match '@\(Get-Content -LiteralPath \$c\.Admin\.ResultFile -Raw \| ConvertFrom-Json\)')) 'The PowerShell 5.1 one-item JSON read is gone.'
    $json='[{"Id":"App.One","Code":0,"InstallerCode":0},{"Id":"App.Two","Code":0,"InstallerCode":0}]'
    $two=@($json | ConvertFrom-Json | ForEach-Object { $_ })
    Assert-That ($two.Count -eq 2 -and @($two | Where-Object { [string]$_.Id -eq 'App.Two' }).Count -eq 1) 'Two admin results are two items, each found by its Id.'
    Assert-That ($up -match "if\(\`$wu\.Count -and \[bool\]\`$c\.Prog\['Stop'\]\)" -and $up -match 'elseif\(\$wu\.Count\)\{ Start-YumWuInstallRun') 'After Stop, the queued driver / firmware installs do not start.'
    Assert-That ($up -match "-not \[bool\]\`$p\['Stop'\]\)\{") 'After Stop, no administrator retry starts either.'

    # ---- 4. Shredder ----
    Assert-That ((Get-YumShredItemKind -Attributes 0x400 -Tag ([uint32]2684354572)) -eq 'link') 'A symbolic link (0xA000000C) is a link.'
    Assert-That ((Get-YumShredItemKind -Attributes 0x410 -Tag ([uint32]2684354563)) -eq 'link') 'A junction (0xA0000003) is a link.'
    Assert-That ((Get-YumShredItemKind -Attributes 0x400 -Tag ([uint32]0)) -eq 'link') 'A reparse point whose tag cannot be read is treated as a link (never followed).'
    Assert-That ((Get-YumShredItemKind -Attributes (0x400 -bor 0x20) -Tag ([uint32]2415947802)) -eq 'file') 'A OneDrive file on this PC (cloud tag 0x9000701A) is overwritten like any file.'
    Assert-That ((Get-YumShredItemKind -Attributes (0x400 -bor 0x400000) -Tag ([uint32]2415947802)) -eq 'cloudonly') 'An online-only OneDrive file is only deleted.'
    Assert-That ((Get-YumShredItemKind -Attributes 0x20 -Tag ([uint32]0)) -eq 'file') 'A normal file is a file.'
    $sh=Join-Path $box 'shred'; New-Item -ItemType Directory -Path (Join-Path $sh 'target') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $sh 'target\keep.txt'),'keep me')
    cmd /c mklink /J (Join-Path $sh 'jn') (Join-Path $sh 'target') | Out-Null
    Assert-That ((Get-YumShredReparseTag -Path (Join-Path $sh 'jn')) -eq [uint32]2684354563) 'The junction''s tag is read as 0xA0000003.'
    [IO.File]::WriteAllText((Join-Path $sh 'plain.txt'),'secret')
    Assert-That ((Get-YumShredReparseTag -Path (Join-Path $sh 'plain.txt')) -eq [uint32]0) 'A normal file has no tag.'
    # An online-only file is stood in for by a local file marked Offline (the attribute cloud placeholders carry).
    $cloud=Join-Path $sh 'online-only.docx'; [IO.File]::WriteAllText($cloud,'cloud'); [IO.File]::SetAttributes($cloud,[IO.FileAttributes]::Offline)
    $r=Invoke-YumShred -Paths @((Join-Path $sh 'plain.txt'),$cloud,(Join-Path $sh 'jn'))
    Assert-That ([int]$r.Shredded -eq 1 -and [int]$r.Links -eq 1 -and [int]$r.CloudOnly -eq 1) ('One file shredded, the link removed and counted apart (5.29.3, line 241), one online-only file deleted: {0}' -f $r.Message)
    Assert-That (-not (Test-Path -LiteralPath $cloud) -and -not (Test-Path -LiteralPath (Join-Path $sh 'plain.txt')) -and -not (Test-Path -LiteralPath (Join-Path $sh 'jn'))) 'All three are gone.'
    Assert-That ((Get-Content -LiteralPath (Join-Path $sh 'target\keep.txt')) -eq 'keep me') 'The junction''s target is untouched.'
    Assert-That ([string]$r.Message -match 'Only deleted, not shredded: 1 file' -and [string]$r.Message -match 'nothing on this PC to overwrite') ('The result says the online-only file was only deleted: {0}' -f $r.Message)
    [IO.File]::WriteAllText($cloud,'cloud'); [IO.File]::SetAttributes($cloud,[IO.FileAttributes]::Offline)
    $r2=Invoke-YumShred -Paths @($cloud)
    Assert-That (-not ([string]$r2.Message -match 'Recovery programs can') -and [int]$r2.Shredded -eq 0) ('Only online-only files: never "cannot be recovered": {0}' -f $r2.Message)

    # ---- 5. Texts and the Uninstaller link ----
    $dc=@($real | Where-Object { $_.Key -eq 'Delivery' })[0]
    Assert-That (-not ([string]$dc.Effect -match "Windows' own")) 'Delivery Optimization no longer says Windows'' own command is used.'
    $page=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\DiskCleanupPage.ps1'))
    foreach($old in 'Windows tool, a few minutes',"Windows'' own tools find","Windows'' own tool handles it","Windows'' own tools (component store"){ Assert-That (-not $page.Contains($old)) "Disk cleanup page still says: $old" }
    $un=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\UninstallerPage.ps1'))
    Assert-That ($un -match 'OnlineSource\.Add_Click' -and -not ($un -match 'OnlineSource\.Add_MouseLeftButtonUp') -and -not ($un -match 'OnlineSource\.Text=')) 'The source link opens with a click, Enter or Space.'
    foreach($x in 'Uninstaller.xaml','StartupInventory.xaml'){
        $t=[IO.File]::ReadAllText((Join-Path $repoRoot ('UI\Xaml\'+$x)))
        foreach($m in [regex]::Matches($t,'FontSize="([0-9.]+)"')){ Assert-That ([double]::Parse($m.Groups[1].Value,[Globalization.CultureInfo]::InvariantCulture) -ge 12) ('{0}: text under 12 ({1})' -f $x,$m.Value) }
    }
    [xml]$ux=Read-YumXamlText -Path (Join-Path $repoRoot 'UI\Xaml\Uninstaller.xaml'); $w=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $ux))
    $b=$w.FindName('OnlineSource')
    Assert-That ($b -is [System.Windows.Controls.Button] -and $b.Focusable -and $b.IsTabStop) 'The source link is a keyboard-focusable button.'
    $b.Content='Source: Wikipedia - Test'
    Assert-That ([string][System.Windows.Automation.AutomationProperties]::GetName($b) -eq 'Source: Wikipedia - Test') ('Screen readers read the link text: {0}' -f [System.Windows.Automation.AutomationProperties]::GetName($b))
    [xml]$sx=Read-YumXamlText -Path (Join-Path $repoRoot 'UI\Xaml\StartupInventory.xaml'); [void][Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $sx))
}finally{
    $script:Yum.ConfigDirectory=$oldDir
    try{ $j=Join-Path $box 'shred\jn'; if([IO.Directory]::Exists($j)){ [IO.Directory]::Delete($j,$false) } }catch{}
    Get-ChildItem -LiteralPath $box -Recurse -Force -ErrorAction SilentlyContinue | ForEach-Object { try{ $_.Attributes='Normal' }catch{} }
    Remove-Item -LiteralPath $box -Recurse -Force -ErrorAction SilentlyContinue
    if(Test-Path -LiteralPath $box){ try{ [IO.Directory]::Delete($box,$true) }catch{} }
}
'Qa5286CleanupTest passed'
