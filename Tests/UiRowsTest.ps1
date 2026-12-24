#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.8 (test backlog, batch 1 by QA): the rows people read first on the Security, Diagnostics and Disk cleanup pages,
# the About page's support text, Intelligence's first-time intro, and the update checks that decide what gets installed.
# Each is checked for plain words, odd input (a drive that is not plugged in, a German PC, wide names) and a time limit.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Save-YumConfig { }   # this test never writes the real settings
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$n=0; function Pass { $script:n++ }
$tmp=Join-Path $env:TEMP ('yum-uirows-'+[guid]::NewGuid().ToString('N').Substring(0,8)); [void][IO.Directory]::CreateDirectory($tmp)
$sw=[Diagnostics.Stopwatch]::StartNew()
try{
# Settings copies: nested settings become plain tables, lists stay lists, a single text is not split into letters.
$h=ConvertTo-YumPlainHashtable @{A=1;B=@{C='x'};L=[Collections.ArrayList]@('one','two');T='text'}
Assert-That ($h.A -eq 1 -and $h.B.C -eq 'x' -and $h.L.Count -eq 2 -and $h.T -eq 'text' -and $h.L -is [array]) 'Plain table copy keeps nested values.'; Pass
Assert-That ($null -eq (ConvertTo-YumPlainHashtable $null) -and (ConvertTo-YumPlainHashtable 'abc') -eq 'abc') 'Nothing stays nothing; a plain value comes back as it is.'; Pass

# About page "This copy": for support, with no user name and no PC name.
$about=Get-YumAboutSupportText
Assert-That ($about -match 'Version\s+\S' -and $about -match 'Windows 1[01]' -and $about -match 'Windows PowerShell 5\.1') ("About text has the version, Windows and PowerShell: $about"); Pass
Assert-That ($about -notmatch [regex]::Escape($env:COMPUTERNAME)) 'About text never names the PC.'; Pass
if($env:USERPROFILE -and ([string]$script:Yum.Root).StartsWith($env:USERPROFILE,[StringComparison]::OrdinalIgnoreCase)){ Assert-That ($about -notmatch [regex]::Escape($env:USERPROFILE) -and $about -match '%USERPROFILE%') 'About text shows the user folder as %USERPROFILE%.'; Pass }

# Diagnostics: an incident row in plain words; a long summary is shortened with "..." and stays readable on a German PC.
$inc=[pscustomobject]@{Id='i1';Title='PC froze';FromUtc=[datetime]'2026-12-12T07:00:00Z';Confidence='Likely';NeedsSymptom=$true;UserSymptom='';Summary=('A'*200)}
$r=ConvertTo-YumDiagRow -Incident $inc
Assert-That ($r.Line.Length -eq 158 -and $r.Line.EndsWith([string][char]0x2026) -and $r.State -match 'tell YUMRAM what happened' -and $r.Title -eq 'PC froze') ('Diagnostics row: {0} / {1}' -f $r.Line.Length,$r.State); Pass
$inc.NeedsSymptom=$false; $inc.UserSymptom='Game crashed'; $inc.Summary='Short.'
$r=ConvertTo-YumDiagRow -Incident $inc
Assert-That ($r.State -match 'you answered' -and $r.Line -eq 'Short.') 'An answered incident says so.'; Pass
$c=[Threading.Thread]::CurrentThread.CurrentCulture; try{ [Threading.Thread]::CurrentThread.CurrentCulture='de-DE'; $r=ConvertTo-YumDiagRow -Incident $inc; Assert-That ($r.When -match '12\.12\.2026') ("German date: $($r.When)"); Pass } finally { [Threading.Thread]::CurrentThread.CurrentCulture=$c }

# Disk cleanup "Tidy up": two groups with counts, everything ticked (it goes to the Recycle Bin), wide names kept whole.
$wide=([string][char]0x5FAE)+([string][char]0x4FE1)
$items=@([pscustomobject]@{Kind='Empty folder';Path="C:\x\$wide";Name=$wide;Folder='C:\x';Modified='2026-12-01';Detail='no files inside'},[pscustomobject]@{Kind='Broken shortcut';Path='C:\d\Old.lnk';Name='Old.lnk';Folder='C:\d';Modified='';Detail='points to D:\gone.exe (drive not plugged in)'},[pscustomobject]@{Kind='Empty folder';Path='C:\y';Name='y';Folder='C:\';Modified='';Detail='no files inside'})
$rows=@(ConvertTo-YumTidyRows -Items $items)
Assert-That ($rows.Count -eq 3 -and @($rows | Where-Object { -not $_.Selected }).Count -eq 0) 'Every tidy-up row starts ticked.'; Pass
Assert-That ($rows[0].GroupName -match '^EMPTY FOLDERS - 2' -and @($rows | Where-Object Group -eq '2')[0].GroupName -match '^BROKEN SHORTCUTS - 1' -and $rows[0].Name -eq $wide) 'Tidy-up groups have their counts; a wide name stays whole.'; Pass
Assert-That (@($rows | Where-Object Kind -eq 'Broken shortcut')[0].Note -match 'not plugged in') 'A broken shortcut keeps its plain reason.'; Pass
Assert-That (@(ConvertTo-YumTidyRows -Items @()).Count -eq 0) 'Nothing found gives no rows.'; Pass

# Security: a found threat in plain words, with the right level and advice that fits where it was found.
$t=ConvertTo-YumThreatRow ([pscustomobject]@{Severity='High';Where='Starts with Windows (Run key)';What='odd.exe';Why='it runs from a temporary folder';Path='C:\Users\Public\Temp\odd.exe'})
Assert-That ($t.State -eq 'Bad' -and $t.StateText -eq 'Fix this' -and $t.Name -eq 'Starts with Windows (Run key): odd.exe' -and $t.Text -eq 'Looks suspicious: it runs from a temporary folder.' -and $t.Advice -match 'Startup apps' -and $t.Action -eq 'openloc' -and $t.ActionText -eq 'Show the file') ('High threat row: {0} / {1}' -f $t.State,$t.Advice); Pass
$t=ConvertTo-YumThreatRow ([pscustomobject]@{Severity='Medium';Where='Browser';What='x';Why='y';Path=''}); Assert-That ($t.State -eq 'Warning') 'Medium is "Worth a look".'; Pass
$t=ConvertTo-YumThreatRow ([pscustomobject]@{Severity='';Where='Browser';What='x';Why='y';Path=''}); Assert-That ($t.State -eq 'Info' -and $t.Action -eq 'ownquick' -and $t.ActionText -eq 'Run a quick virus scan') 'No level is only information; with no file the button offers a quick scan.'; Pass

# Security: quarantine rows - a file from a drive that is not plugged in, and a recovered file without its record.
function Get-YumQuarantine { @([pscustomobject]@{Original='Z:\Games\setup.exe';Threat='Bad.Thing';Size=5;Sha256='AB12';Date='2026-12-12T08:00:00'},[pscustomobject]@{Original='';Threat='Other';Size=2048;Sha256='CD34';Date='not a date'}) }
$q=@(ConvertTo-YumQuarantineRows)
Assert-That ($q.Count -eq 2 -and $q[0].Name -eq 'In quarantine: setup.exe' -and $q[0].Text -match 'was in Z:\\Games' -and $q[0].Area -eq 'Quarantine') ('Quarantine row: {0} / {1}' -f $q[0].Name,$q[0].Text); Pass
Assert-That ($q[1].Name -eq 'In quarantine: file without a name' -and $q[1].Text -match 'SHA-256 CD34' -and $q[1].Text -notmatch [char]0x2022+'\s*$') 'A file without its record says so; a broken date is left out, not shown wrong.'; Pass
Remove-Item Function:\Get-YumQuarantine

# Intelligence intro: shown until the first scan or "Not now"; never to someone who already has data.
$keepDb=$script:Yum.IntelligenceDbFile; $keepDone=$script:Yum.Config['IntelligenceIntroDone']
try{
  $script:Yum.Config['IntelligenceIntroDone']=$false; $script:Yum.IntelligenceDbFile=Join-Path $tmp 'none.json'
  Assert-That (Test-YumIntelligenceIntroDue) 'A new user sees the Intelligence intro.'; Pass
  [IO.File]::WriteAllText((Join-Path $tmp 'db.json'),('x'*600)); $script:Yum.IntelligenceDbFile=Join-Path $tmp 'db.json'
  Assert-That (-not (Test-YumIntelligenceIntroDue)) 'Someone with Intelligence data never sees the intro.'; Pass
  $script:Yum.IntelligenceDbFile=Join-Path $tmp 'none.json'; $script:Yum.Config['IntelligenceIntroDone']=$true
  Assert-That (-not (Test-YumIntelligenceIntroDue)) '"Not now" hides the intro for good.'; Pass
} finally { $script:Yum.IntelligenceDbFile=$keepDb; $script:Yum.Config['IntelligenceIntroDone']=$keepDone }

# Updates: where YUMRAM asks for a new version. A bad or former repository falls back to the home one.
$keepRepo=$script:Yum.Config['UpdateRepository']; $keepFeed=$script:Yum.Config['UpdateFeedUrl']
try{
  $script:Yum.Config['UpdateFeedUrl']=''
  $script:Yum.Config['UpdateRepository']='someone/else'; Assert-That ((Get-YumUpdateRepository) -eq 'someone/else') 'A moved repository is used.'; Pass
  foreach($bad in 'bigmanjer/YumRam','not a repo','../../x','a/b/c'){ $script:Yum.Config['UpdateRepository']=$bad; Assert-That ((Get-YumUpdateRepository) -eq 'bmjsoftware/YumRam') "Repository '$bad' falls back to the home one." }; Pass
  $script:Yum.Config['UpdateRepository']=''
  Assert-That ((Get-YumUpdateFeedUrl) -eq 'https://api.github.com/repos/bmjsoftware/YumRam/releases/latest') ('Feed: {0}' -f (Get-YumUpdateFeedUrl)); Pass
  $script:Yum.Config['UpdateFeedUrl']='file:///C:/mirror/latest.json'; Assert-That ((Get-YumUpdateFeedUrl) -eq 'file:///C:/mirror/latest.json') 'A set feed (tests, mirrors) wins.'; Pass
} finally { $script:Yum.Config['UpdateRepository']=$keepRepo; $script:Yum.Config['UpdateFeedUrl']=$keepFeed }

# Updates: the safe unzip is ready, and the file list catches a file that changed or was added after unpacking.
Assert-That (Get-YumSafeZipType) 'The safe unzip loads.'; Pass
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$pkg=Join-Path $tmp 'pkg'; foreach($d in "$pkg\YUMRAM-9.9.9\App","$tmp\staging\App"){ [void][IO.Directory]::CreateDirectory($d) }
foreach($p in "$pkg\YUMRAM-9.9.9","$tmp\staging"){ [IO.File]::WriteAllText("$p\App\YUMRAM.ps1",'# app'); [IO.File]::WriteAllText("$p\YUMRAM.exe",'exe'); [IO.File]::WriteAllText("$p\App\$wide.txt",'wide') }
$zip=Join-Path $tmp 'u.zip'; [IO.Compression.ZipFile]::CreateFromDirectory($pkg,$zip)
$l=New-YumUpdateFileList -Zip $zip -Staging "$tmp\staging" -Out "$tmp\files.sha256"
$lines=@([IO.File]::ReadAllLines("$tmp\files.sha256"))
Assert-That ($l.Files -eq 3 -and $lines.Count -eq 3 -and $l.Exe.Length -eq 64 -and $l.Sha256.Length -eq 64 -and ($lines -match [regex]::Escape("App\$wide.txt"))) ('File list: {0} files, exe {1}' -f $l.Files,$l.Exe); Pass
[IO.File]::WriteAllText("$tmp\staging\YUMRAM.exe",'changed')
$m=''; try{ [void](New-YumUpdateFileList -Zip $zip -Staging "$tmp\staging" -Out "$tmp\f2") }catch{ $m=$_.Exception.Message }
Assert-That ($m -eq 'YUMRAM.exe changed after it was unpacked. Nothing was installed.') "Changed file stops it: $m"; Pass
[IO.File]::WriteAllText("$tmp\staging\YUMRAM.exe",'exe'); [IO.File]::WriteAllText("$tmp\staging\extra.dll",'x')
$m=''; try{ [void](New-YumUpdateFileList -Zip $zip -Staging "$tmp\staging" -Out "$tmp\f3") }catch{ $m=$_.Exception.Message }
Assert-That ($m -match 'has 4 files, the package 3\. Nothing was installed\.') "Added file stops it: $m"; Pass
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
Assert-That ($sw.Elapsed.TotalSeconds -lt 20) ('All checks within 20 s (took {0:N1} s).' -f $sw.Elapsed.TotalSeconds)
"UiRowsTest passed ($n checks, {0:N1} s)." -f $sw.Elapsed.TotalSeconds
