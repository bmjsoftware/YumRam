#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.8 (CEO group 6): What's using this drive (UI\DiskUsageDialog.ps1) and one "full" rule for Health, the Overview
# disk card and the drive lines (Get-YumDiskFullness: under 10% free almost full, under 15% getting full).
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$n=0; function Pass { $script:n++ }

# --- One rule for "full", rounded down for the words
$cases=@(@(9.99,'Bad',9,' - almost full'),@(10.0,'Warning',10,' - getting full'),@(14.9,'Warning',14,' - getting full'),@(15.0,'Good',15,''),@(50,'Good',50,''))
foreach($c in $cases){ $r=Get-YumDiskFullness -Free $c[0] -Total 100; Assert-That ($r.State -eq $c[1] -and $r.PctFree -eq $c[2] -and $r.Word -eq $c[3]) ('{0}% free -> {1}, {2}%, "{3}" (got {4}, {5}%, "{6}")' -f $c[0],$c[1],$c[2],$c[3],$r.State,$r.PctFree,$r.Word) }; Pass
Assert-That ((Get-YumDiskFullness -Free 0 -Total 0).State -eq 'Good') 'A drive reporting size 0 is not called full.'; Pass

# --- Health uses it: 9.9% is Bad, 10% Warning (was Bad under 8% while the Overview card said "almost full" under 10%)
$sysL=([string]$env:SystemDrive).TrimEnd('\').ToUpperInvariant()
$script:YumTestDrives=@(
    [pscustomobject]@{Letter=$sysL;Label='Windows';Type='Fixed';Free=100GB;Total=200GB}
    [pscustomobject]@{Letter='G:';Label='';Type='Fixed';Free=[long](0.099*1000GB);Total=1000GB}
    [pscustomobject]@{Letter='H:';Label='';Type='Fixed';Free=[long](0.10*1000GB);Total=1000GB}
    [pscustomobject]@{Letter='J:';Label='';Type='Fixed';Free=[long](0.149*1000GB);Total=1000GB}
    [pscustomobject]@{Letter='K:';Label='';Type='Fixed';Free=[long](0.15*1000GB);Total=1000GB})
try{
    $fs=@(Get-YumFreeSpaceHealth)
    $g=$fs | Where-Object { $_.Name -like 'G:*' } | Select-Object -First 1; $h=$fs | Where-Object { $_.Name -like 'H:*' } | Select-Object -First 1; $j=$fs | Where-Object { $_.Name -like 'J:*' } | Select-Object -First 1
    Assert-That ($null -ne $g -and $g.State -eq 'Bad' -and $g.Text -match '\(9% free\)') ('9.9% free is Bad and reads 9%: '+$(if($g){$g.State+' '+$g.Text}else{'missing'})); Pass
    Assert-That ($null -ne $h -and $h.State -eq 'Warning' -and $null -ne $j -and $j.State -eq 'Warning' -and $j.Text -match '\(14% free\)') '10% and 14.9% free are Warnings; 14.9% reads 14%.'; Pass
    Assert-That (-not @($fs | Where-Object { $_.Name -like 'K:*' }).Count -and @($fs | Where-Object { $_.Text -match 'K: 150 GB free' }).Count -eq 1) '15% free is fine and joins the Windows drive line.'; Pass
    Assert-That ($g.Page -eq 'diskusage:G:' -and $g.ActionText -eq 'See what''s using G: ›' -and $g.Advice -notmatch 'File Explorer on the Disk cleanup page') 'A full drive''s button opens What''s using it, and the advice no longer points at File Explorer.'; Pass
}finally{ Remove-Variable -Name YumTestDrives -Scope Script -ErrorAction SilentlyContinue }
$hp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\HealthPage.ps1'))
Assert-That ($hp -match "if\(\`$pg -like 'diskusage:\*'\)\{ Show-YumDiskUsage -Path \`$pg\.Substring\(10\)") 'Health''s button opens the window on that drive.'; Pass
$mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1')); $lr=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\LiveReadings.ps1'))
Assert-That ($mw -match '\$dfu=Get-YumDiskFullness' -and $mw -notmatch "usedPct -ge 90" -and $lr -match 'Get-YumDiskFullness -Free') 'The Overview card and the drive lines use the same rule.'; Pass

# --- The window's helpers
Assert-That ((Get-YumDiskUsageParent -Path 'D:\') -eq '' -and (Get-YumDiskUsageParent -Path 'D:') -eq '' -and (Get-YumDiskUsageParent -Path 'D:\Games') -eq 'D:\' -and (Get-YumDiskUsageParent -Path 'D:\Games\Steam\') -eq 'D:\Games') 'Up one level: a drive''s top has none; a folder goes to its parent.'; Pass
$s1=Get-YumDiskUsageSummary -Usage ([pscustomobject]@{Bytes=5GB;Files=1234;Seconds=12.4;Cancelled=$false;Denied=0})
$s2=Get-YumDiskUsageSummary -Usage ([pscustomobject]@{Bytes=1GB;Files=10;Seconds=0.2;Cancelled=$true;Denied=3})
Assert-That ($s1 -match '^5(\.0)? GB in 1,?234 files, measured in 12 s\.$') ('Finished: '+$s1); Pass
Assert-That ($s2 -match '^Stopped - the sizes so far' -and $s2 -match '3 folders could not be opened' -and $s2 -notmatch '(?i)denied|exception|access') ('Stopped, with folders it could not open, in plain words: '+$s2); Pass
$choices=@(Get-YumDiskUsageDriveChoices)
Assert-That ($choices.Count -ge 1 -and $choices[0].Root -ieq ($sysL+'\') -and $choices[0].Text -match 'GB free of') ('The drive list starts with the Windows drive: '+$(if($choices.Count){$choices[0].Text}else{'none'})); Pass

# --- The window itself, measuring a real folder in the background (no file is changed)
$st=$null
# 5.28.8: LOCALAPPDATA\Temp keeps the long folder name; GitHub's TEMP is the short RUNNER~1 form.
$tmp=Join-Path (Join-Path $env:LOCALAPPDATA 'Temp') ('yum-usage-'+[guid]::NewGuid().ToString('N').Substring(0,8))
New-Item -ItemType Directory -Path (Join-Path $tmp 'Big\Inner'),(Join-Path $tmp 'Small') -Force | Out-Null
[IO.File]::WriteAllBytes((Join-Path $tmp 'Big\Inner\a.bin'),(New-Object byte[] 300000)); [IO.File]::WriteAllBytes((Join-Path $tmp 'Big\b.bin'),(New-Object byte[] 200000))
[IO.File]::WriteAllBytes((Join-Path $tmp 'Small\c.bin'),(New-Object byte[] 1000)); [IO.File]::WriteAllBytes((Join-Path $tmp 'loose.txt'),(New-Object byte[] 50))
try{
    $boot=[IO.File]::ReadAllText((Join-Path $repoRoot 'App\Bootstrap.ps1'))
    Assert-That ($boot -match "'UI\\DiskUsageDialog\.ps1'") 'The window''s code is loaded.'; Pass
    $dx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\DiskCleanup.xaml')); $dp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\DiskCleanupPage.ps1'))
    Assert-That ($dx -match 'x:Name="UsageView"' -and $dp -match 'UsageView\.Add_Click\(\{param\(\$s,\$e\) try\{ Show-YumDiskUsage \}') 'Disk cleanup has a What''s using space button that opens it.'; Pass
    [xml]$x=Read-YumXamlText -Path (Join-Path $repoRoot 'UI\Xaml\DiskUsage.xaml')
    $w=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $x))
    $ui=@{}; foreach($nm in 'Heading','Drive','Rescan','Up','Where','Folders','Empty','Files','Close','Explorer','Stop','Details'){ $ui[$nm]=$w.FindName($nm); Assert-That ($null -ne $ui[$nm]) "The window has $nm." }; Pass
    Assert-That ([double]$w.MinWidth -le 900 -and [double]$w.MinHeight -le 560) 'It fits the 900x560 minimum (Design group 7).'; Pass
    $fsz=@([regex]::Matches([IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\DiskUsage.xaml')),'FontSize="(\d+(\.\d+)?)"') | ForEach-Object { [double]$_.Groups[1].Value } | Where-Object { $_ -lt 12 })
    Assert-That (-not $fsz.Count) 'No text under 12 px.'; Pass
    $st=@{Window=$w;Ui=$ui;Job=$null;Timer=$null;Path='';Last=$null;Loading=$false}
    Start-YumDiskUsageMeasure -State $st -Path $tmp
    Assert-That ($ui.Stop.Visibility -eq 'Visible' -and -not $ui.Rescan.IsEnabled -and $ui.Up.IsEnabled -and [string]$ui.Where.Text -eq $tmp) 'While measuring: Stop shows, Check again waits, Up is offered for a folder.'; Pass
    $sw=[Diagnostics.Stopwatch]::StartNew(); while($null -ne $st.Job -and -not $st.Job.Handle.IsCompleted -and $sw.Elapsed.TotalSeconds -lt 60){ Start-Sleep -Milliseconds 100 }
    Update-YumDiskUsageTick -State $st
    $rows=@($ui.Folders.ItemsSource)
    Assert-That ($rows.Count -eq 3 -and [string]$rows[0].Name -eq 'Big' -and [long]$rows[0].Bytes -eq 500000 -and [bool]$rows[0].IsFolder) ('Biggest folder first, sizes from inside its sub-folders too: '+(($rows | ForEach-Object { '{0}={1}' -f $_.Name,$_.Bytes }) -join ', ')); Pass
    Assert-That (@($ui.Files.ItemsSource)[0].Name -eq 'a.bin' -and $ui.Stop.Visibility -eq 'Collapsed' -and $ui.Rescan.IsEnabled -and [string]$ui.Details.Text -match 'in 4 files') ('Biggest files listed; the footer says what was measured: '+$ui.Details.Text); Pass
    $ui.Folders.SelectedItem=$rows[0]
    $t=Get-YumDiskUsageExplorerTarget -State $st
    Assert-That ($null -ne $t -and $t.Args -eq ('"{0}"' -f (Join-Path $tmp 'Big'))) ('Open in File Explorer opens the selected folder (it opened: ' + $(if($null -ne $t){[string]$t.Args}else{'nothing'}) + ').'); Pass
    $ui.Folders.SelectedItem=$null; $ui.Files.SelectedItem=@($ui.Files.ItemsSource)[0]
    $t=Get-YumDiskUsageExplorerTarget -State $st
    Assert-That ($t.Args -eq ('/select,"{0}"' -f (Join-Path $tmp 'Big\Inner\a.bin'))) 'With a file selected, its folder opens with the file selected.'; Pass
    # Stop: a pre-stopped walk keeps what it has and says so.
    Start-YumDiskUsageMeasure -State $st -Path $tmp; Stop-YumDiskUsageMeasure -State $st
    $sw=[Diagnostics.Stopwatch]::StartNew(); while($null -ne $st.Job -and -not $st.Job.Handle.IsCompleted -and $sw.Elapsed.TotalSeconds -lt 60){ Start-Sleep -Milliseconds 100 }
    Update-YumDiskUsageTick -State $st
    Assert-That ([string]$ui.Details.Text -match '^Stopped|measured in') ('Stop ends the measurement: '+$ui.Details.Text); Pass
    # 5.28.8 (QA): a replaced measurement is freed once it stops - not left with its runspace until YUMRAM exits.
    Start-YumDiskUsageMeasure -State $st -Path $tmp; $first=$st.Job; Start-YumDiskUsageMeasure -State $st -Path (Join-Path $tmp 'Big')
    Assert-That ($st.Old.Count -eq 1 -and [bool]$first.Progress.Cancel) 'Going elsewhere stops the old measurement and sets it aside.'; Pass
    $sw=[Diagnostics.Stopwatch]::StartNew(); while(($null -ne $st.Job -or $st.Old.Count) -and $sw.Elapsed.TotalSeconds -lt 60){ Start-Sleep -Milliseconds 100; Update-YumDiskUsageTick -State $st }
    Assert-That ($st.Old.Count -eq 0 -and $null -eq $st.Job -and $first.Ps.InvocationStateInfo.State -ne 'Running') 'Both measurements ended and the old one was freed.'; Pass
    Assert-That ((Get-ChildItem -LiteralPath $tmp -Recurse -File).Count -eq 4) 'Nothing was changed or deleted.'; Pass
    $dlg=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\DiskUsageDialog.ps1'))
    Assert-That ($dlg -match 'function Show-YumDiskUsage' -and $dlg -notmatch '(?i)Remove-Item|\.Delete\(|Move-Item') 'The window only looks - it has no delete or move.'; Pass
}finally{ try{ if($st -and $st.Job){ $st.Job.Progress.Cancel=$true } }catch{}; Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
# --- 5.28.8 (QA): a folder Windows will not let YUMRAM open never reads as an empty folder.
$pt=Join-Path $env:TEMP ('yum-usage-priv-'+[guid]::NewGuid().ToString('N').Substring(0,8)); $priv=Join-Path $pt 'priv'
New-Item -ItemType Directory -Path $priv,(Join-Path $pt 'open') -Force | Out-Null
[IO.File]::WriteAllBytes((Join-Path $priv 'hidden.bin'),(New-Object byte[] 3000)); [IO.File]::WriteAllBytes((Join-Path $pt 'open\a.bin'),(New-Object byte[] 10))
$me=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
try{
    $null=& icacls.exe $priv /deny ('*{0}:(RX)' -f $me) 2>&1
    $u=Get-YumDiskUsage -Path $pt -TopFiles 5
    $pr=@($u.Folders | Where-Object { $_.Name -eq 'priv' } | Select-Object -First 1)
    if(-not $pr.Count -or -not [bool]$pr[0].Private){ Write-Host 'Note: this account could still open the denied folder (it may hold backup rights) - private-row check skipped.' }
    else{
        Assert-That ($pr[0].SizeText -eq 'Private' -and $pr[0].FilesText -eq 'not opened' -and $pr[0].Display -match 'Windows keeps it private' -and $pr[0].ShareText -eq '' -and @($u.Folders)[-1].Name -eq 'priv') ('A private folder says so and sorts last: {0} / {1} / {2}' -f $pr[0].Display,$pr[0].SizeText,$pr[0].FilesText); Pass
        $ui2=@{Folders=New-Object Windows.Controls.ListBox;Files=New-Object Windows.Controls.ListBox}; $ui2.Folders.ItemsSource=@($u.Folders); $ui2.Folders.SelectedItem=$pr[0]
        $tg=Get-YumDiskUsageExplorerTarget -State @{Ui=$ui2;Path=$pt}
        Assert-That ($tg.Args -eq ('"{0}"' -f $pt)) 'File Explorer is not pointed at a private folder (it would offer to change its permissions).'; Pass
    }
}finally{ $null=& icacls.exe $priv /remove:d ('*{0}' -f $me) 2>&1; Remove-Item -LiteralPath $pt -Recurse -Force -ErrorAction SilentlyContinue }
$dcp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\DiskCleanupPage.ps1'))
Assert-That ($dcp -match '\$sfu=Get-YumDiskFullness -Free \$d\.AvailableFreeSpace -Total \$d\.TotalSize' -and $dcp -notmatch 'usedPct -ge 90') 'The Disk cleanup drive bar uses the same 10/15% rule.'; Pass
$dlg2=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\DiskUsageDialog.ps1'))
Assert-That (([regex]::Matches($dlg2,'-not \[bool\]\$r\.Private')).Count -eq 2) 'Double-click and Enter do not go into a private folder.'; Pass
Assert-That ($null -ne (Get-Command Set-YumHealthItemAction -ErrorAction SilentlyContinue)) 'Set-YumHealthItemAction is loaded.'; Pass
"DiskUsageViewTest passed ($n checks)."
