#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.25.0: the project moved to github.com/bmjsoftware/YumRam - updates and links follow it, the old address stays a
# fallback; Security page sections, privacy (camera / microphone / location), network exposure, VirusTotal by hash.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
foreach($m in 'Core\Updates.ps1','Core\Security.ps1'){ . (Join-Path $repoRoot $m) }

# --- the move
$script:Yum.Config['UpdateFeedUrl']=''
$script:Yum.Config['UpdateRepository']='bigmanjer/YumRam'
$urls=@(Get-YumUpdateFeedUrls)
Assert-That ($urls[0] -eq 'https://api.github.com/repos/bmjsoftware/YumRam/releases/latest') 'A saved old address asks the new home first.'
Assert-That (@($urls | Where-Object { $_ -match 'bigmanjer/YumRam' }).Count -eq 1) 'The old address stays a fallback.'
$script:Yum.Config['UpdateRepository']='someone/Fork'
Assert-That ((@(Get-YumUpdateFeedUrls))[0] -match 'someone/Fork') 'A deliberately chosen repository (a fork) is respected.'
$script:Yum.Config['UpdateFeedUrl']='file:///C:/nothing.json'
Assert-That (@(Get-YumUpdateFeedUrls).Count -eq 1) 'A test / mirror feed is used alone.'
$script:Yum.Config['UpdateFeedUrl']=''
$def=Get-Content -LiteralPath (Join-Path $repoRoot 'Config\default-config.json') -Raw | ConvertFrom-Json
Assert-That ([string]$def.UpdateRepository -eq 'bmjsoftware/YumRam' -and [string]$def.CommunityFeedUrl -match 'bmjsoftware/YumRam') 'New installs use the new home.'
$left=@(Get-ChildItem (Join-Path $repoRoot 'Core'),(Join-Path $repoRoot 'UI'),(Join-Path $repoRoot 'Launcher'),(Join-Path $repoRoot 'Tools') -Recurse -File -Include *.ps1,*.cs,*.xaml | Where-Object { [IO.File]::ReadAllText($_.FullName) -match 'github\.com/bigmanjer|bigmanjer/YumRam' -and $_.Name -ne 'Updates.ps1' })
Assert-That ($left.Count -eq 0) ('Old GitHub address still used in: {0}' -f (($left | ForEach-Object Name) -join ', '))

# Fallback really falls back: a dead first address, a working second (local files).
$dir=Join-Path $env:TEMP ('yum525-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $dir | Out-Null
try{
    $good=Join-Path $dir 'good.json'; [IO.File]::WriteAllText($good,'{"tag_name":"v1.0.0","body":"","html_url":"x","assets":[]}')
    $script:Yum.Config['UpdateFeedUrl']=('file:///'+$good.Replace('\','/'))   # this PC's own setting: a local test feed
    function Get-YumUpdateFeedUrls { return @(('file:///'+(Join-Path $dir 'missing.json').Replace('\','/')),('file:///'+$good.Replace('\','/'))) }
    $i=Get-YumUpdateInfo
    Assert-That ([string]$i.Latest -eq '1.0.0' -and $i.Status -eq 'UpToDate') ('The second address answers when the first is not found ({0}: {1}).' -f $i.Status,$i.Message)
    # 5.28.8 (QA): any other failure (offline, rate limit, server error) stops - the former home is not asked.
    function Get-YumUpdateFeedUrls { return @(('file:///'+$dir.Replace('\','/')),('file:///'+$good.Replace('\','/'))) }
    $i=Get-YumUpdateInfo
    Assert-That ($i.Status -eq 'Error' -and -not [string]$i.Latest) ('A failure other than "not found" does not move on to the next address ({0}: {1}).' -f $i.Status,$i.Message)
} finally { $script:Yum.Config['UpdateFeedUrl']=''; Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }

# 5.28.8 (QA safety item): only https:// - a file: address only when this PC's own settings name a local feed or mirror.
$script:Yum.Config['UpdateFeedUrl']=''; $script:Yum.Config['UpdateSignatureBaseUrl']=''
Assert-That ((Test-YumUpdateUrlAllowed -Url 'https://github.com/bmjsoftware/YumRam/releases/download/v1/YUMRAM-1.zip') -and -not (Test-YumUpdateUrlAllowed -Url 'file:///C:/Windows/win.ini') -and -not (Test-YumUpdateUrlAllowed -Url 'http://example.com/x.zip') -and -not (Test-YumUpdateUrlAllowed -Url '\\server\share\x.zip')) 'Without a local test feed only https:// is fetched.'
$err=''; try{ [void](Invoke-YumUpdateRequest -Url 'file:///C:/Windows/win.ini') }catch{ $err=$_.Exception.Message }
Assert-That ($err -match 'only over HTTPS') ('A file: address from a release answer is refused ({0}).' -f $err)
$err=''; try{ [void](Invoke-YumUpdateRequest -Url 'http://127.0.0.1:1/x.json') }catch{ $err=$_.Exception.Message }
Assert-That ($err -match 'only over HTTPS') 'A plain http:// address is refused before any connection.'
$script:Yum.Config['UpdateSignatureBaseUrl']='file:///C:/mirror/Signatures'; Assert-That (Test-YumUpdateUrlAllowed -Url 'file:///C:/mirror/x.zip') 'A local mirror set in this PC''s own settings may use file: (tests, offline mirrors).'
$script:Yum.Config['UpdateSignatureBaseUrl']=''

# --- Security: privacy, exposure, sections, VirusTotal
$pr=@(Get-YumPrivacyRows)
Assert-That ($pr.Count -eq 3 -and @($pr | Where-Object { $_.Area -ne 'Privacy' -or [string]$_.Action -notlike 'open:ms-settings:privacy-*' }).Count -eq 0) 'Camera, microphone and location each get a Privacy line with a settings button.'
Assert-That ((Format-YumAgo ((Get-Date).AddHours(-3))) -eq '3 hours ago' -and (Format-YumAgo ((Get-Date).AddDays(-5))) -eq '5 days ago') 'Times read like people talk.'
Assert-That (Test-YumOddProgramPlace "$env:TEMP\x\evil.exe") 'A program in Temp is unusual.'
Assert-That (-not (Test-YumOddProgramPlace 'C:\Program Files\Google\Chrome\Application\chrome.exe')) 'A program in Program Files is not.'
$ex=@(Get-YumNetworkExposureRows)
Assert-That ($ex.Count -le 1 -and ($ex.Count -eq 0 -or $ex[0].Area -eq 'Network')) 'Network exposure is one Network line.'
$sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
Assert-That ($sp -match 'function Get-YumSecuritySection' -and $sp -match "'virustotal'" -and $sp -match 'virustotal\.com/gui/file/\{0\}' -and $sp -match 'Get-FileHash') 'Sections and the VirusTotal hash lookup are wired.'
Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Security.xaml')) -match 'x:Name="Sections"') 'The Security page has its section tabs.'
# --- 5.25.1: USB drives and the weekly scan
. (Join-Path $repoRoot 'Core\ClamAv.ps1')
$ud=Join-Path $env:TEMP ('yumusb-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory "$ud\a\b\c\d\e" | Out-Null
try{
    foreach($n in 'setup.exe','photo.jpg','autorun.inf','a\run.lnk','a\b\c\d\e\deep.exe'){ [IO.File]::WriteAllText((Join-Path $ud $n),'x') }
    $risky=@(Get-YumUsbRiskyFiles -Root $ud | ForEach-Object { [IO.Path]::GetFileName($_) })
    Assert-That (($risky -contains 'setup.exe') -and ($risky -contains 'autorun.inf') -and ($risky -contains 'run.lnk') -and ($risky -notcontains 'photo.jpg') -and ($risky -notcontains 'deep.exe')) ('USB check picks files that can run, four folders deep: {0}' -f ($risky -join ', '))
    Assert-That (@(Get-YumUsbRiskyFiles -Root $ud -MaxFiles 1).Count -eq 1) 'The USB check is capped.'
} finally { Remove-Item -LiteralPath $ud -Recurse -Force -ErrorAction SilentlyContinue }
Assert-That ($sp -match "ClamScanUsb" -and $sp -match "ClamWeeklyScan" -and $sp -match "PowerLineStatus" -and $sp -match 'Get-YumRemovableDrives') 'USB and weekly scans are wired, weekly only on mains power.'
Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1')).Contains('-in ''Quick'',''Full'' -and -not $k.Cancel){ Set-YumClamAvState -Values @{LastRealScan')) 'The weekly scan counts from the last Quick / Full scan.'
Write-Host 'Release525Test passed (new GitHub home with fallback, Security sections, privacy, exposure, VirusTotal).'
