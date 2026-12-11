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
