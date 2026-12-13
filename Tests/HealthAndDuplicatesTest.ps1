#requires -Version 5.1
# 5.21.0: health check (score, items, offline report) and duplicate finder (true copies only, one copy always kept).
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
$tmp=Join-Path $env:TEMP ('yum-hd-'+[guid]::NewGuid().ToString('N'))
try{
# 5.28.6 (GitHub #35): the folder is made inside the try, so the finally always removes it.
New-Item -ItemType Directory "$tmp\a","$tmp\b","$tmp\c" | Out-Null
    # 1. Score.
    $g=New-YumHealthItem 'Disk' 'ok' 'Good' 'x'; $w=New-YumHealthItem 'Disk' 'w' 'Warning' 'x' '' 'DiskCleanup'; $b=New-YumHealthItem 'Security' 'b' 'Bad' 'x' '' 'Security'
    Assert-That ((Get-YumHealthScore -Items @($g,$g)).Score -eq 100) 'All good = 100.'
    $s=Get-YumHealthScore -Items @($g,$w,$b); Assert-That ($s.Score -eq 80 -and $s.Bad -eq 1 -and $s.Warning -eq 1) ("One problem and one warning = 80, got {0}" -f $s.Score)
    Assert-That ((Get-YumHealthScore -Items @(1..10 | ForEach-Object { $b })).Score -eq 40) 'Problems are capped (score never below 40 from problems alone).'
    Assert-That ($w.ActionText -match '^Open .+ ›$' -and $w.Page -eq 'DiskCleanup') 'Every line opens its page.'
    # 1b. 5.28.8 (owner: "it really only registars one drive usally os drive but shouldnt it do all"): every drive with a
    # letter is checked and named; partitions without a letter (recovery, restore) and network drives never are. The
    # owner's PC has one drive, so a fake list: C: half full, D: 95% full, a USB stick, a letterless recovery partition.
    $sysL=([string]$env:SystemDrive).TrimEnd('\').ToUpperInvariant()
    $script:YumTestDrives=@(
        [pscustomobject]@{Letter=$sysL;Label='Windows';Type='Fixed';Free=100GB;Total=200GB}
        [pscustomobject]@{Letter='D:';Label='Games';Type='Fixed';Free=50GB;Total=1000GB}
        [pscustomobject]@{Letter='E:';Label='USB';Type='Removable';Free=8GB;Total=16GB}
        [pscustomobject]@{Letter='';Label='RECOVERY';Type='Fixed';Free=0;Total=1GB}
        [pscustomobject]@{Letter='Z:';Label='NAS';Type='Network';Free=1GB;Total=100GB})
    try{
        $ld=@(Get-YumLocalDrives); Assert-That (($ld.Letter -join ',') -eq ($sysL+',D:')) ('Fixed lettered drives only, Windows drive first (got {0}).' -f ($ld.Letter -join ','))
        Assert-That ((@(Get-YumLocalDrives -Removable).Letter -join ',') -eq ($sysL+',D:,E:')) 'With -Removable the USB stick is counted too; never the recovery partition or the network drive.'
        Assert-That ((Get-YumLocalDrivesFree) -eq (158GB)) 'Space freed is measured over every local drive (C: + D: + USB).'
        $fs=@(Get-YumFreeSpaceHealth)
        $dItem=@($fs | Where-Object { $_.Name -eq 'D: is 95% full' })
        Assert-That ($dItem.Count -eq 1 -and $dItem[0].State -eq 'Bad' -and $dItem[0].Text -match 'D: \(Games\)' -and $dItem[0].Page -eq 'diskusage:D:' -and $dItem[0].ActionText -eq 'See what''s using D: ›') ('A nearly full second drive is named and its button shows what is using it (5.28.8; got: {0}).' -f (($fs | ForEach-Object { $_.Name+'='+$_.State }) -join '; '))
        $cItem=@($fs | Where-Object { $_.Name -eq 'Enough free space' }); Assert-That ($cItem.Count -eq 1 -and $cItem[0].Text -match ('on '+$sysL)) 'The Windows drive keeps its own line.'
        Assert-That (-not @($fs | Where-Object { $_.Text -match 'E:|Z:|RECOVERY' }).Count) 'USB, network and letterless partitions are not health findings.'
        Assert-That ($dItem[0].Advice -notmatch '::' -and $dItem[0].Advice -match 'See what is using it' -and $dItem[0].Advice -notmatch 'using my disk') ('The advice names a real button, no double colon (got: {0}).' -f $dItem[0].Advice)
        Assert-That (-not ([IO.File]::ReadAllText((Join-Path $repoRoot 'Core\HealthCheck.ps1')) -match 'What''''s using my disk')) 'No advice points to a view YUMRAM does not have.'
        # Percent free is rounded down, so the words never look better than the state: 14.9% free is "14%" (a Warning).
        $script:YumTestDrives=@($script:YumTestDrives[0],[pscustomobject]@{Letter='D:';Label='';Type='Fixed';Free=149GB;Total=1000GB})
        $w=@(Get-YumFreeSpaceHealth | Where-Object { $_.Name -like 'D:*' }); Assert-That ($w.Count -eq 1 -and $w[0].State -eq 'Warning' -and $w[0].Text -match '\(14% free\)' -and $w[0].Name -eq 'D: is 86% full') ('14.9% free reads 14% (got: {0} / {1}).' -f $w[0].Name,$w[0].Text)
        # A `subst` drive is a folder of another drive: left out, never named instead of the real one, never counted twice.
        # Two real drives with the same sizes (two new, identical disks) both stay (QA).
        $script:YumTestDrives=@($script:YumTestDrives[0],[pscustomobject]@{Letter='B:';Label='';Type='Fixed';Free=50GB;Total=1000GB;Subst=$true},[pscustomobject]@{Letter='D:';Label='';Type='Fixed';Free=50GB;Total=1000GB},[pscustomobject]@{Letter='E:';Label='';Type='Fixed';Free=50GB;Total=1000GB})
        Assert-That ((@(Get-YumLocalDrives).Letter -join ',') -eq ($sysL+',D:,E:')) ('The subst B: is left out; identical D: and E: both stay (got {0}).' -f (@(Get-YumLocalDrives).Letter -join ','))
        Assert-That (@(Get-YumFreeSpaceHealth | Where-Object { $_.Name -like 'B:*' }).Count -eq 0) 'A full drive is never reported under its subst letter.'
        Initialize-YumRecycleType; Assert-That (-not [YumRecycle]::IsSubst($sysL+'\')) 'The real Windows drive is not a subst drive.'
        $script:YumTestDrives=@($script:YumTestDrives[0],[pscustomobject]@{Letter='D:';Label='';Type='Fixed';Free=500GB;Total=1000GB})
        $fs=@(Get-YumFreeSpaceHealth); Assert-That ($fs.Count -eq 1 -and $fs[0].State -eq 'Good' -and $fs[0].Text -match 'D: 500 GB free') 'Drives with room: one Good line that names them all.'
        $dl=Format-YumDiskLines ([pscustomobject]@{Disks=@();Drives=@([pscustomobject]@{Letter=$sysL;FreeGB=100;TotalGB=200},[pscustomobject]@{Letter='D:';FreeGB=50;TotalGB=1000})}) -SkipDrive $sysL
        Assert-That ($dl -match 'D:  50 GB free of 1,?000 GB - almost full' -and $dl -notmatch [regex]::Escape($sysL)) ('The dashboard lists the other drive and says it is almost full (got: {0}).' -f $dl)
        $dlg=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\DiskCleanupPage.ps1'))
        Assert-That ($dlg -match 'All \{0\} drives together gained \{1\}') 'After a cleanup the page says what all drives gained.'
    } finally { Remove-Variable -Name YumTestDrives -Scope Script -ErrorAction SilentlyContinue }
    # An offline network drive (a NAS while away) or a CD drive is never asked IsReady - that can stall for seconds or spin
    # up a disc. Fake DriveInfo objects count every IsReady read.
    $script:IsReadyReads=@{}
    function New-FakeDriveInfo([string]$Name,[string]$Type,[long]$Free,[long]$Total){
        $o=[pscustomobject]@{Name=$Name;DriveType=$Type;VolumeLabel='';AvailableFreeSpace=$Free;TotalSize=$Total}
        $o | Add-Member -MemberType ScriptProperty -Name IsReady -Value ([scriptblock]::Create("`$script:IsReadyReads['$Name']=1+[int]`$script:IsReadyReads['$Name']; `$true"))
        $o
    }
    $script:YumTestDriveInfos=@((New-FakeDriveInfo ($sysL+'\') 'Fixed' 100GB 200GB),(New-FakeDriveInfo 'D:\' 'Fixed' 50GB 1000GB),(New-FakeDriveInfo 'E:\' 'Removable' 8GB 16GB),(New-FakeDriveInfo 'Z:\' 'Network' 1GB 100GB),(New-FakeDriveInfo 'R:\' 'CDRom' 1GB 4GB),((New-FakeDriveInfo 'S:\' 'Fixed' 50GB 1000GB) | Add-Member -NotePropertyName IsSubst -NotePropertyValue $true -PassThru))
    try{
        Assert-That ((@(Get-YumLocalDrives).Letter -join ',') -eq ($sysL+',D:')) 'Real-style drive list: fixed drives only.'
        [void](Get-YumLocalDrives -Removable); [void](Get-YumFreeSpaceHealth); [void](Get-YumLocalDrivesFree)
        Assert-That (-not $script:IsReadyReads.ContainsKey('Z:\') -and -not $script:IsReadyReads.ContainsKey('R:\')) ('The network and CD drives were never asked IsReady (reads: {0}).' -f (($script:IsReadyReads.Keys | Sort-Object) -join ','))
        Assert-That ($script:IsReadyReads.ContainsKey('D:\') -and $script:IsReadyReads.ContainsKey('E:\')) 'Fixed and USB drives are still checked.'
    } finally { Remove-Variable -Name YumTestDriveInfos -Scope Script -ErrorAction SilentlyContinue }
    # Everywhere in the program: a line that asks IsReady asks the drive type first (Shredder, Uninstaller and Duplicates
    # used to ask IsReady first - QA, 5.28.8).
    $late=@(foreach($f in @(Get-ChildItem -LiteralPath (Join-Path $repoRoot 'Core'),(Join-Path $repoRoot 'UI'),(Join-Path $repoRoot 'App') -Filter *.ps1 -Recurse -File)){
        $n=0; foreach($line in [IO.File]::ReadAllLines($f.FullName)){ $n++; if($line.TrimStart().StartsWith('#')){ continue }; $i=$line.IndexOf('.IsReady'); if($i -lt 0){ continue }; $t=$line.IndexOf('DriveType'); if($t -lt 0 -or $t -gt $i){ '{0}:{1}' -f $f.Name,$n } }
    })
    Assert-That ($late.Count -eq 0) ('IsReady is asked before the drive type: ' + ($late -join ', '))
    # 2. Offline report (no internet checks) runs and every line is well formed.
    $pr=[hashtable]::Synchronized(@{Done=0;Total=0;Step=''})
    $sw=[Diagnostics.Stopwatch]::StartNew(); $r=Get-YumHealthReport -Progress $pr -Offline
    Assert-That ($pr.Done -eq $pr.Total -and $pr.Total -ge 8) ("Progress counts every check ({0}/{1})" -f $pr.Done,$pr.Total)
    Assert-That (@($r.Items).Count -ge 6 -and $r.Score -ge 0 -and $r.Score -le 100) ("Report: {0} items, score {1}" -f @($r.Items).Count,$r.Score)
    foreach($i in $r.Items){ Assert-That ($i.State -in 'Good','Warning','Bad','Info' -and [string]$i.Name -and [string]$i.Area) ("Bad item: {0}" -f $i.Name) }
    Assert-That (@($r.Items | Where-Object { $_.Name -like '*not checked*' }).Count -eq 0) ('A check failed: {0}' -f ((@($r.Items | Where-Object { $_.Name -like '*not checked*' }) | ForEach-Object { $_.Name+': '+$_.Text }) -join '; '))
    $ms=$sw.ElapsedMilliseconds
    # 3. Duplicates: three true copies + a same-size file that differs in one byte (not a copy) + small copies (ignored).
    $bytes=New-Object byte[] (2MB); (New-Object Random 9).NextBytes($bytes)
    [IO.File]::WriteAllBytes("$tmp\a\photo.jpg",$bytes)
    [IO.File]::WriteAllBytes("$tmp\b\photo (1).jpg",$bytes)
    [IO.File]::WriteAllBytes("$tmp\c\photo copy.jpg",$bytes)
    # Set distinct creation times explicitly: some virtualized filesystems have coarse timestamp resolution.
    [IO.File]::SetCreationTimeUtc("$tmp\a\photo.jpg",[datetime]::UtcNow.AddMinutes(-3))
    [IO.File]::SetCreationTimeUtc("$tmp\b\photo (1).jpg",[datetime]::UtcNow.AddMinutes(-2))
    [IO.File]::SetCreationTimeUtc("$tmp\c\photo copy.jpg",[datetime]::UtcNow.AddMinutes(-1))
    $d=$bytes.Clone(); $d[1500000]=$d[1500000] -bxor 1; [IO.File]::WriteAllBytes("$tmp\b\other.jpg",$d)
    [IO.File]::WriteAllBytes("$tmp\a\small.txt",[byte[]](1..200)); [IO.File]::WriteAllBytes("$tmp\b\small.txt",[byte[]](1..200))
    $sh=[hashtable]::Synchronized(@{Phase='';Files=0;Total=0;Done=0;Groups=0;Cancel=$false})
    $groups=@(Find-YumDuplicateFiles -Path $tmp -Shared $sh)
    Assert-That ($groups.Count -eq 1 -and @($groups[0].Files).Count -eq 3 -and $groups[0].Wasted -eq 4MB) ("One group of 3 true copies: {0} groups" -f $groups.Count)
    $expectedKeep=[IO.Path]::GetFullPath((Join-Path $tmp 'a\photo.jpg'))
    $actualKeep=[IO.Path]::GetFullPath([string]$groups[0].Files[0].Path)
    $created=@("$tmp\a\photo.jpg","$tmp\b\photo (1).jpg","$tmp\c\photo copy.jpg" | ForEach-Object { $fi=Get-Item -LiteralPath $_; '{0}={1:o}' -f $fi.FullName,$fi.CreationTimeUtc })
    $keepMatches=[string]::Equals($actualKeep,$expectedKeep,[StringComparison]::OrdinalIgnoreCase)
    Assert-That $keepMatches ("The oldest copy is the one kept. Expected: {0}; actual: {1}; creation times: {2}" -f $expectedKeep,$actualKeep,($created -join '; '))
    $rows=@(ConvertTo-YumDuplicateRows -Groups $groups)
    Assert-That (-not $rows[0].Selected -and $rows[1].Selected -and $rows[2].Selected) 'Copies ticked, original not.'
    # Ticking every copy still keeps one.
    foreach($x in $rows){ $x.Selected=$true }
    $rm=Remove-YumDuplicateCopies -Rows $rows -NoRecycleBin
    $left=@("$tmp\a\photo.jpg","$tmp\b\photo (1).jpg","$tmp\c\photo copy.jpg" | Where-Object { Test-Path -LiteralPath $_ }).Count
    Assert-That ($rm.Removed -eq 2 -and $left -eq 1 -and (Test-Path "$tmp\b\other.jpg")) ("One copy always kept (removed {0}, left {1})" -f $rm.Removed,$left)
    # 3b. 5.21.1 donation link: only https links to known donation sites; empty = no button.
    $keep=$script:Yum.Config['DonateUrl']
    $script:Yum.Config['DonateUrl']=''; Assert-That ((Get-YumDonateUrl) -eq 'https://donatr.ee/bmjsoftware/') 'Empty setting = YUMRAM''s own Donatr page.'; $script:Yum.Config['DonateUrl']='https://donatr.ee/bigmanjer'; Assert-That ((Get-YumDonateUrl) -eq 'https://donatr.ee/bmjsoftware/') 'The old Donatr page (saved by 5.27 and older) becomes the new one.'
    foreach($ok in 'https://donatr.ee/bmjsoftware/','https://ko-fi.com/yumram','https://github.com/sponsors/bigmanjer','https://www.buymeacoffee.com/yumram','https://liberapay.com/yumram'){ $script:Yum.Config['DonateUrl']=$ok; Assert-That ((Get-YumDonateUrl) -like 'https://*') "Accepted: $ok" }
    foreach($bad in 'off','http://ko-fi.com/x','https://evil.example/ko-fi.com','https://github.com/bigmanjer/YumRam','javascript:alert(1)','https://ko-fi.com.evil.example/x'){ $script:Yum.Config['DonateUrl']=$bad; Assert-That ((Get-YumDonateUrl) -eq '') "Refused: $bad" }
    $script:Yum.Config['DonateUrl']=$keep
    Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\About.xaml')) -match 'x:Name="Donate"[^>]*Visibility="Collapsed"') 'Support button exists and is hidden until a link is set.'
    $def=Get-Content (Join-Path $repoRoot 'Config\default-config.json') -Raw | ConvertFrom-Json; $script:Yum.Config['DonateUrl']=[string]$def.DonateUrl; Assert-That ((Get-YumDonateUrl) -eq 'https://donatr.ee/bmjsoftware/') ('Default donation link is the YUMRAM Donatr page: {0}' -f (Get-YumDonateUrl)); $script:Yum.Config['DonateUrl']=$keep
    # 4. Wiring.
    $sh2=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Shell.ps1'))
    Assert-That ($sh2 -match "'Health'\{Show-YumHealth\}" -and $sh2 -match "YumPersistentPages=@\('Health'") 'Health page reachable and kept alive.'
    Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\MainWindow.xaml')) -match 'x:Name="Health"') 'Sidebar button exists.'
    $dx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\DiskCleanup.xaml')); foreach($n in 'DupScan','UsageTabs','TidyScan'){ Assert-That ($dx -notmatch ('x:Name="{0}"' -f $n)) "5.27.4: the file finder ($n) left Disk cleanup; File Explorer does that job" }
    # 5.27.8: Simple view = cards with their own button; Detailed keeps the list and the side panel.
    $hx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Health.xaml')); $hp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\HealthPage.ps1'))
    Assert-That ($hx -match 'x:Name="SimpleHealth"' -and $hx -match 'x:Name="DetailHealth"' -and $hx -match 'x:Name="SimpleHealthItems"' -and $hx -match 'Content="\{Binding ActionText\}" Tag="\{Binding\}"') 'Health cards exist with their own button.'
    Assert-That ($hp -match 'SimpleHealthItems\.AddHandler' -and $hp -match 'SimpleHealthItems\.ItemsSource=\$rows') 'Health cards are wired.'
    [xml]$hxx=Read-YumXamlText -Path (Join-Path $repoRoot 'UI\Xaml\Health.xaml'); $hw=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $hxx))
    Assert-That ($null -ne $hw.FindName('SimpleHealthItems')) 'The Health page loads with its cards.'; $hw.Close()
}finally{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
Write-Host ("HealthAndDuplicatesTest passed. Offline health check: score {0} ({1}), {2} items in {3} ms; duplicates found and one copy kept." -f $r.Score,$r.Label,@($r.Items).Count,$ms)
