#requires -Version 5.1
# QA 2026-12-22 (incident D-025 / Q-011): the 5.29.3 update and repair paths, on a GitHub Windows machine ONLY.
# It builds, installs, starts and updates real YUMRAM.exe files, so it must never run on a real PC with YUMRAM.
# Cases (TEST-PLAN.md in QA's folder):
#   R2 build date = commit time   R1 two builds of one commit are identical (with -Files: the tag builds exactly the given files)
#   C7 the published 5.28.9 setup over a 5.29.2 without YUMRAM.exe (possible fallback); C8 the same with "Start without asking"
#   A0 5.29.0 -> candidate (restart) and A9 5.28.9 -> candidate, on their own updaters; all old versions are the PUBLISHED files
#   A1 5.29.1 -> 5.29.3 and A2 5.29.2 -> 5.29.3 on the OLD updater (through Temp), A2 also restarts YUMRAM
#   B1 5.29.2 with YUMRAM.exe + shortcut removed (as after a Defender removal), "running" (the driver stands in) -> update
#   B3 rollback after B1   B2 the same as B1 with "Start without asking" (admin-only copy + task)
#   C1 5.29.2 with YUMRAM.exe + shortcut removed, not running -> the 5.29.3 installer repairs it, settings kept
#   C2 the same with "Start without asking": the first start through the task refreshes the admin-only copy
#   C3 the 5.29.1 installer over a 5.29.2 whose YUMRAM.exe was removed (issue 124's advice); C4 the same with "Start without asking"
#   D1 5.29.3 -> 9.9.9 through Runtime\Updates (nothing in Temp; cleaned; other Runtime files kept)
#   D3 a staged file changed / added / deleted before applying: nothing installed, the log says why
#   D5 Runtime is a file / Runtime\Updates is a link / Runtime is a link: Temp is used, nothing written through a link
#   D6 "Start without asking" on 5.29.3: the admin-only copy never uses the user's Runtime\Updates
#   W2 no console window appears when YUMRAM.exe starts YUMRAM
# Signing: a throw-away test key that only the driver's own YUMRAM trusts (in memory), as Tests\Release510UpdateTest.ps1.
# The real automatic-update timer is not exercised (the driver calls the same Install-YumUpdate the timer calls).
param([Parameter(Mandatory=$true)][string]$Repo,[Parameter(Mandatory=$true)][string]$Out,[string]$Only='',[string]$Files='')
$ErrorActionPreference='Stop'
$Repo=(Resolve-Path -LiteralPath $Repo).Path
if(Test-Path -LiteralPath $Out){ Remove-Item -LiteralPath $Out -Recurse -Force }
New-Item -ItemType Directory -Path $Out | Out-Null
$script:Results=New-Object System.Collections.Generic.List[object]
$script:LogFile=Join-Path $Out 'update-paths-5293.txt'
function Say([string]$t){ $l=('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'),$t); Write-Host $l; Add-Content -LiteralPath $script:LogFile -Value $l }
function Result([string]$Id,[bool]$Pass,[string]$Detail){ $script:Results.Add([pscustomobject]@{Id=$Id;Pass=$Pass;Detail=$Detail}); Say ('{0} {1}: {2}' -f $(if($Pass){'PASS'}else{'FAIL'}),$Id,$Detail) }
function Want([string]$Id){ return (-not $Only -or ($Only -split ',') -contains $Id) }
# Windows PowerShell 5.1 turns a native program's redirected stderr (2>&1) into a terminating error under Stop (run #2
# stopped on git's "Preparing worktree"). Native calls whose output is read go through this, with Continue.
function Invoke-Native([scriptblock]$Call){ $e=$ErrorActionPreference; $ErrorActionPreference='Continue'; try{ return @(& $Call 2>&1 | ForEach-Object { [string]$_ }) }finally{ $ErrorActionPreference=$e } }
$admin=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
Say ("Machine: {0}; elevated: {1}; TEMP: {2}" -f [Environment]::OSVersion.VersionString,$admin,$env:TEMP)
try{ $s=Get-MpComputerStatus; $p=Get-MpPreference; Say ('Defender (read only): real-time {0}, behavior {1}, protection updates {2} ({3}), MAPS {4}, samples {5}' -f $s.RealTimeProtectionEnabled,$s.BehaviorMonitorEnabled,$s.AntivirusSignatureVersion,$s.AntivirusSignatureLastUpdated,$p.MAPSReporting,$p.SubmitSamplesConsent) }catch{ Say ('Defender state could not be read: {0}' -f $_.Exception.Message) }

# ---------------------------------------------------------------- builds
function Invoke-Build([string]$Src,[string]$Dir,[string]$Version=''){
    $a=@('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $Src 'Tools\Build-Release.ps1'),'-OutDir',$Dir); if($Version){ $a+=@('-Version',$Version) }
    $bo=Invoke-Native { powershell.exe @a }; if($LASTEXITCODE){ throw ('Build failed in {0} (exit {1}): {2}' -f $Src,$LASTEXITCODE,(($bo | Select-Object -Last 5) -join ' | ')) }
    $v=$(if($Version){$Version}else{([IO.File]::ReadAllText((Join-Path $Src 'VERSION'))).Trim()})
    $z=Join-Path $Dir ("YUMRAM-{0}.zip" -f $v); $s=Join-Path $Dir ("YUMRAM-Setup-{0}.exe" -f $v)
    if(-not (Test-Path $z) -or -not (Test-Path $s)){ throw ('Build in {0} made no zip or setup for {1}' -f $Src,$v) }
    return [pscustomobject]@{Version=$v;Zip=$z;Setup=$s;Dir=$Dir}
}
# D-026 (2026-12-22): -Files <folder> = the draft's exact YUMRAM-<v>.zip, YUMRAM-Setup-<v>.exe and SHA256SUMS.txt. They
# are copied, checked against that SHA256SUMS.txt (the run stops on any difference) and used as the candidate. -Repo
# stays the tag's source: R1 then proves the tag builds exactly these files, R2 reads their dates, 9.9.9 is built from it.
function Get-Checked([string]$Dir,[string]$Version,[string]$To,[string]$What){
    New-Item -ItemType Directory -Path $To -Force | Out-Null
    $sums=@(Get-Content -LiteralPath (Join-Path $Dir 'SHA256SUMS.txt') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    foreach($n in @("YUMRAM-$Version.zip","YUMRAM-Setup-$Version.exe",'SHA256SUMS.txt')){ Copy-Item -LiteralPath (Join-Path $Dir $n) -Destination (Join-Path $To $n) -Force }
    $h=@{}
    foreach($n in @("YUMRAM-$Version.zip","YUMRAM-Setup-$Version.exe")){ $h[$n]=(Get-FileHash -LiteralPath (Join-Path $To $n) -Algorithm SHA256).Hash.ToLowerInvariant(); if($sums -notcontains ('{0}  {1}' -f $h[$n],$n)){ throw ('{0}: {1} ({2}) is not the file in its SHA256SUMS.txt' -f $What,$n,$h[$n]) } }
    Say ('{0} {1}: zip {2}, setup {3}, SHA256SUMS.txt {4} (both match it)' -f $What,$Version,$h["YUMRAM-$Version.zip"],$h["YUMRAM-Setup-$Version.exe"],(Get-FileHash -LiteralPath (Join-Path $To 'SHA256SUMS.txt') -Algorithm SHA256).Hash.ToLowerInvariant())
    return [pscustomobject]@{Version=$Version;Zip=(Join-Path $To "YUMRAM-$Version.zip");Setup=(Join-Path $To "YUMRAM-Setup-$Version.exe");Dir=$To}
}
# The versions people have now must be the PUBLISHED files: real-time run 51008397667 showed tag builds on windows-2022
# differ from them. To keep the public download counts honest, the old version is first built from its tag and compared
# with the published files' SHA-256 that the release API gives (asset "digest"; reading it downloads nothing). Equal =
# it IS the published file. Different = the published zip and setup are downloaded and checked against that digest
# (and the run says so). Needs GH_TOKEN (read-only).
function Get-PublishedDigests([string]$Tag){
    $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }
    if($LASTEXITCODE){ throw ('release {0}: {1}' -f $Tag,($o -join ' ')) }
    $r=($o -join "`n") | ConvertFrom-Json; if($r.draft){ throw ('{0} is a draft, not a published release' -f $Tag) }
    $m=@{}; foreach($a in @($r.assets)){ if([string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $m[[string]$a.name]=$Matches[1] } }
    return $m
}
function Get-PublishedOld([string]$Tag){
    $v=$Tag.TrimStart('v'); $names=@("YUMRAM-$v.zip","YUMRAM-Setup-$v.exe")
    $dg=Get-PublishedDigests $Tag; foreach($n in $names){ if(-not $dg[$n]){ throw ('{0}: the release gives no SHA-256 for {1}' -f $Tag,$n) } }
    $wt=Join-Path $Out ("src-$Tag"); $o=Invoke-Native { git -C $Repo worktree add --detach $wt $Tag }; if($LASTEXITCODE){ throw ('worktree {0}: {1}' -f $Tag,($o -join ' ')) }
    $b=$null; try{ $b=Invoke-Build $wt (Join-Path $Out "b-$v") }catch{ Say ('{0}: tag build failed ({1}); using the published files' -f $Tag,$_.Exception.Message) }
    try{ [void](Invoke-Native { git -C $Repo worktree remove --force $wt }) }catch{}
    if($b){
        $same=@($names | Where-Object { (Get-FileHash -LiteralPath (Join-Path $b.Dir $_) -Algorithm SHA256).Hash.ToLowerInvariant() -eq $dg[$_] }).Count -eq 2
        if($same){ Say ('{0}: the tag build here IS the published zip ({1}) and setup ({2}); nothing downloaded' -f $Tag,$dg[$names[0]],$dg[$names[1]]); return $b }
        Say ('{0}: the tag build here differs from the published files; downloading the published zip and setup' -f $Tag)
    }
    $d=Join-Path $Out ("pub-$v")
    $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $names[0] --pattern $names[1] }
    if($LASTEXITCODE){ throw ('download {0}: {1}' -f $Tag,($o -join ' ')) }
    foreach($n in $names){ $h=(Get-FileHash -LiteralPath (Join-Path $d $n) -Algorithm SHA256).Hash.ToLowerInvariant(); if($h -ne $dg[$n]){ throw ('{0}: downloaded {1} ({2}) is not the published file ({3})' -f $Tag,$n,$h,$dg[$n]) } }
    Say ('{0}: published zip {1} and setup {2} downloaded and checked' -f $Tag,$dg[$names[0]],$dg[$names[1]])
    return [pscustomobject]@{Version=$v;Zip=(Join-Path $d $names[0]);Setup=(Join-Path $d $names[1]);Dir=$d}
}
$repoVersion=([IO.File]::ReadAllText((Join-Path $Repo 'VERSION'))).Trim()
if($Files){
    Say ('Candidate = the given files in {0} (not built here)' -f $Files)
    $new=Get-Checked (Resolve-Path -LiteralPath $Files).Path $repoVersion (Join-Path $Out 'b-new') 'Candidate (given)'
} else {
    Say 'Building the candidate from -Repo'
    $new=Invoke-Build $Repo (Join-Path $Out 'b-new')
}
Say 'Old versions: the published 5.29.2, 5.29.1, 5.29.0 and 5.28.9; 9.9.9 (D cases) built from -Repo'
$old2=Get-PublishedOld 'v5.29.2'; $old1=Get-PublishedOld 'v5.29.1'; $script:Old0=Get-PublishedOld 'v5.29.0'; $old9=Get-PublishedOld 'v5.28.9'
$v999=Invoke-Build $Repo (Join-Path $Out 'b-999') '9.9.9'
Say ('Candidate {0}; old {1}, {2}, {3} and {4}' -f $new.Version,$old2.Version,$old1.Version,$script:Old0.Version,$old9.Version)

Add-Type -AssemblyName System.IO.Compression.FileSystem
function Get-ZipMap([string]$Zip){
    $m=@{}; $za=[IO.Compression.ZipFile]::OpenRead($Zip)
    try{ foreach($e in $za.Entries){ if($e.FullName.EndsWith('/')){ continue }; $st=$e.Open(); try{ $sh=[Security.Cryptography.SHA256]::Create(); $m[$e.FullName.Replace('/','\')]=[BitConverter]::ToString($sh.ComputeHash($st)).Replace('-','') }finally{ $st.Dispose() } } }finally{ $za.Dispose() }
    return $m
}
function Get-ZipEntryBytes([string]$Zip,[string]$Name){ $za=[IO.Compression.ZipFile]::OpenRead($Zip); try{ $e=$za.GetEntry($Name); $ms=New-Object IO.MemoryStream; $st=$e.Open(); try{ $st.CopyTo($ms) }finally{ $st.Dispose() }; return ,$ms.ToArray() }finally{ $za.Dispose() } }
function Compare-Install([string]$Dir,$Map){
    $bad=@(); foreach($k in $Map.Keys){ $f=Join-Path $Dir $k; if(-not (Test-Path -LiteralPath $f)){ $bad+="missing $k"; continue }; if((Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash -ne $Map[$k]){ $bad+="different $k" } }
    return ,$bad
}
$mapNew=Get-ZipMap $new.Zip; $map999=Get-ZipMap $v999.Zip

# ---------------------------------------------------------------- R2 / R1
if(Want 'R2'){ try{
    $ct=[long]((& git -C $Repo log -1 --format=%ct).Trim())
    $ok=$true; $d=@()
    foreach($pair in @(@('YUMRAM.exe',(Get-ZipEntryBytes $new.Zip 'YUMRAM.exe')),@('installer',[IO.File]::ReadAllBytes($new.Setup)))){ $b=[byte[]]$pair[1]; $st=[long][BitConverter]::ToUInt32($b,[BitConverter]::ToInt32($b,0x3C)+8); $d+=('{0} {1}' -f $pair[0],[DateTimeOffset]::FromUnixTimeSeconds($st).UtcDateTime.ToString('u')); if($st -ne $ct){ $ok=$false } }
    $ob=[byte[]](Get-ZipEntryBytes $old2.Zip 'YUMRAM.exe'); $os=[long][BitConverter]::ToUInt32($ob,[BitConverter]::ToInt32($ob,0x3C)+8); $d+=('(published 5.29.2, for the notes: {0})' -f [DateTimeOffset]::FromUnixTimeSeconds($os).UtcDateTime.ToString('u'))
    Result 'R2' $ok ('commit {0}; {1}' -f [DateTimeOffset]::FromUnixTimeSeconds($ct).UtcDateTime.ToString('u'),($d -join '; '))
}catch{ Result 'R2' $false $_.Exception.Message } }
if(Want 'R1'){ try{
    $again=Invoke-Build $Repo (Join-Path $Out 'b-new-again')
    $h=@{}; foreach($b in $new,$again){ $h[$b.Dir]=@((Get-FileHash $b.Zip).Hash,(Get-FileHash $b.Setup).Hash,(Get-FileHash -InputStream (New-Object IO.MemoryStream(,(Get-ZipEntryBytes $b.Zip 'YUMRAM.exe')))).Hash) }
    $same=(($h[$new.Dir] -join ',') -eq ($h[$again.Dir] -join ','))
    Result 'R1' $same ('{2}zip, installer, YUMRAM.exe: {0} vs {1}' -f ($h[$new.Dir] -join ' '),($h[$again.Dir] -join ' '),$(if($Files){'given files vs this machine''s build of -Repo: '}else{'two builds of -Repo: '}))
}catch{ Result 'R1' $false $_.Exception.Message } }

# ---------------------------------------------------------------- feeds (test key, in memory only)
function New-Feed([object]$Build,[string]$Dir){
    New-Item -ItemType Directory -Path $Dir -Force | Out-Null; $sig=Join-Path $Dir 'sig'; New-Item -ItemType Directory -Path $sig -Force | Out-Null
    $kp=New-Object Security.Cryptography.CngKeyCreationParameters; $kp.ExportPolicy=[Security.Cryptography.CngExportPolicies]::AllowPlaintextExport
    $tk=[Security.Cryptography.CngKey]::Create([Security.Cryptography.CngAlgorithm]::ECDsaP256,[NullString]::Value,$kp)
    $pub=[Convert]::ToBase64String($tk.Export([Security.Cryptography.CngKeyBlobFormat]::EccPublicBlob))
    $zn=[IO.Path]::GetFileName($Build.Zip); $sha=(Get-FileHash -LiteralPath $Build.Zip -Algorithm SHA256).Hash.ToLowerInvariant()
    $man="YUMRAM update manifest v1`nversion: $($Build.Version)`nfile: $zn`nsha256: $sha`n"
    $ec=New-Object Security.Cryptography.ECDsaCng($tk); $ec.HashAlgorithm=[Security.Cryptography.CngAlgorithm]::Sha256
    [IO.File]::WriteAllText((Join-Path $sig "YUMRAM-$($Build.Version).manifest"),$man); [IO.File]::WriteAllText((Join-Path $sig "YUMRAM-$($Build.Version).manifest.sig"),[Convert]::ToBase64String($ec.SignData([Text.Encoding]::UTF8.GetBytes($man)))); $ec.Dispose(); $tk.Dispose()
    $sums=Join-Path (Split-Path $Build.Zip) 'SHA256SUMS.txt'
    $feed=Join-Path $Dir 'latest.json'
    [IO.File]::WriteAllText($feed,(@{tag_name="v$($Build.Version)";body='QA test';html_url="https://github.com/bmjsoftware/YumRam/releases/tag/v$($Build.Version)";assets=@(@{name=$zn;browser_download_url=([uri]$Build.Zip).AbsoluteUri;digest="sha256:$sha"},@{name='SHA256SUMS.txt';browser_download_url=([uri]$sums).AbsoluteUri})} | ConvertTo-Json -Depth 4))
    return [pscustomobject]@{Feed=$feed;Sig=$sig;Key=$pub}
}
$feedNew=New-Feed $new (Join-Path $Out 'feed-new'); $feed999=New-Feed $v999 (Join-Path $Out 'feed-999')

# ---------------------------------------------------------------- the driver: the installed copy's own updater code
$driver=Join-Path $Out 'driver.ps1'
@'
param([string]$Installed,[string]$Mode,[string]$Feed='',[string]$SigDir='',[string]$TestKey='',[string]$Json='')
$ErrorActionPreference='Stop'
function Emit($o){ Write-Output ('RESULT=' + ($o | ConvertTo-Json -Compress -Depth 4)) }
try{
    . (Join-Path $Installed 'App\Bootstrap.ps1'); Initialize-YumConfig
    $script:Yum.Config.Logging=$true
    if($Feed){ $script:Yum.Config['UpdateFeedUrl']=([uri]$Feed).AbsoluteUri; $script:Yum.Config['UpdateSignatureBaseUrl']=([uri]$SigDir).AbsoluteUri; $script:Yum['TestUpdateSigningKeys']=@($TestKey) }
    switch($Mode){
        'install'   { $i=Get-YumUpdateInfo; $r=Install-YumUpdate -Info $i -NoRestart; Emit @{Success=$r.Success;Message=$r.Message;Staging=[string]$r.Staging;Latest=[string]$i.Latest} }
        'restart'   { $i=Get-YumUpdateInfo; $r=Install-YumUpdate -Info $i; Emit @{Success=$r.Success;Message=$r.Message;Staging=[string]$r.Staging;Latest=[string]$i.Latest} }
        'stage'     { $i=Get-YumUpdateInfo; $r=Install-YumUpdate -Info $i -NoLaunch; Emit @{Success=$r.Success;Message=$r.Message;Staging=[string]$r.Staging;FileList=[string]$r.FileList;FileListSha256=[string]$r.FileListSha256;ExeSha256=[string]$r.ExeSha256} }
        'apply'     { $s=Get-Content -LiteralPath $Json -Raw | ConvertFrom-Json; $m='started'; try{ Invoke-YumApplyStagedUpdate -Staging $s.Staging -NoRestart -FileList $s.FileList -FileListSha256 $s.FileListSha256 -ExeSha256 $s.ExeSha256 }catch{ $m=$_.Exception.Message }; Emit @{Message=$m} }
        'cleanup'   { $n=Remove-YumOldUpdateFolders; Emit @{Removed=$n} }
        'bases'     { $b=@(); if(Get-Command Get-YumUpdateWorkBases -ErrorAction SilentlyContinue){ $b=@(Get-YumUpdateWorkBases) }; Emit @{Bases=$b} }
        'noprompt'  { $r=Set-YumElevationChoice -Mode NoPrompt -StartWithWindows $false; Emit @{Success=$r.Success;Message=$r.Message;Prot=(Get-YumProtectedRoot)} }
    }
}catch{ Emit @{Success=$false;Message=('DRIVER ERROR: '+$_.Exception.Message)} }
'@ | Set-Content -LiteralPath $driver -Encoding UTF8
function Invoke-Driver([string]$Installed,[string]$Mode,$Feed=$null,[string]$Json='',[hashtable]$Env=@{}){
    $a=@('-NoProfile','-ExecutionPolicy','Bypass','-File',$driver,'-Installed',$Installed,'-Mode',$Mode)
    if($Feed){ $a+=@('-Feed',$Feed.Feed,'-SigDir',$Feed.Sig,'-TestKey',$Feed.Key) }; if($Json){ $a+=@('-Json',$Json) }
    $saved=@{}; foreach($k in $Env.Keys){ $saved[$k]=[Environment]::GetEnvironmentVariable($k); [Environment]::SetEnvironmentVariable($k,[string]$Env[$k]) }
    try{ $o=Invoke-Native { powershell.exe @a } }finally{ foreach($k in $saved.Keys){ [Environment]::SetEnvironmentVariable($k,$saved[$k]) } }
    $line=@($o | Where-Object { $_ -like 'RESULT=*' } | Select-Object -Last 1)
    if(-not $line){ throw ('driver {0} gave no result: {1}' -f $Mode,(($o | Select-Object -Last 5) -join ' | ')) }
    return ($line[0].Substring(7) | ConvertFrom-Json)
}
function Wait-Version([string]$Dir,[string]$Want,[int]$Seconds=120){ $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.Elapsed.TotalSeconds -lt $Seconds){ try{ if(([IO.File]::ReadAllText((Join-Path $Dir 'VERSION'))).Trim() -eq $Want){ return $true } }catch{}; Start-Sleep -Milliseconds 500 }; return $false }
function Install-Setup([string]$Setup,[string]$Dir){ $p=Start-Process -FilePath $Setup -ArgumentList @('/S',"/D=$Dir",'/NoLaunch') -Wait -PassThru; if($p.ExitCode){ throw ('setup exit {0}' -f $p.ExitCode) }; if(-not (Test-Path (Join-Path $Dir 'YUMRAM.exe'))){ throw 'setup left no YUMRAM.exe' } }
$startLnk=Join-Path ([Environment]::GetFolderPath('Programs')) 'YUMRAM.lnk'
function New-UserData([string]$Dir){ [IO.File]::WriteAllText((Join-Path $Dir 'config.json'),'{"Marker":"keep-me-5293","ElevationMode":"Never"}'); [IO.File]::WriteAllText((Join-Path $Dir 'stats.json'),'{"TotalGB": 42.5}') }
function Test-UserData([string]$Dir){ $c=[IO.File]::ReadAllText((Join-Path $Dir 'config.json')); $s=[IO.File]::ReadAllText((Join-Path $Dir 'stats.json')); return (($c -match 'keep-me-5293') -and ($s -eq '{"TotalGB": 42.5}')) }
function Get-LogSince([string]$Dir,[datetime]$Since){ $f=Join-Path $Dir 'YUMRAM.log'; if(-not (Test-Path $f)){ return @() }; return @(Get-Content -LiteralPath $f | Where-Object { $_ -match '^\[(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)' -and [datetime]$Matches[1] -ge $Since.AddSeconds(-1) }) }
function Get-TempUpdateFolders{ return @(Get-ChildItem -LiteralPath $env:TEMP -Directory -Filter 'YUMRAM-update-*' -ErrorAction SilentlyContinue | ForEach-Object Name) }
function Stop-YumIn([string]$Dir){ Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='YUMRAM.exe' OR Name='cmd.exe'" | Where-Object { [string]$_.CommandLine -like "*$Dir*" } | ForEach-Object { try{ Stop-Process -Id $_.ProcessId -Force }catch{} } }
function Remove-NoPrompt{ try{ Unregister-ScheduledTask -TaskName YUMRAM -TaskPath '\' -Confirm:$false -ErrorAction Stop }catch{}; $b=Join-Path $env:ProgramFiles 'BMJ Software\YUMRAM NoPrompt'; if(Test-Path $b){ Get-ChildItem $b -Directory | ForEach-Object { Stop-YumIn $_.FullName; Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue } } }
function Get-ProtEnv([string]$Prot,[string]$UserDir){ $t=Join-Path $Prot 'Runtime\Temp'; New-Item -ItemType Directory -Path $t -Force | Out-Null; return @{TEMP=$t;TMP=$t;YUMRAM_DATA=$UserDir} }
# Defined before A0 (line order matters in a script: run 51013740232 failed A0 with "Get-Old0 is not recognized").
function Get-Old0{ if(-not $script:Map290){ $script:Map290=Get-ZipMap $script:Old0.Zip }; return $script:Old0 }   # the PUBLISHED 5.29.0 (downloaded above), for A0, C5 and C6

# ---------------------------------------------------------------- A1 / A2 / B1 / B3: the old updater
function Test-OldUpdate([string]$Id,$Old,[switch]$RemoveExe,[switch]$Restart){
    $dir=Join-Path $Out ("i-$Id"); Install-Setup $Old.Setup $dir; New-UserData $dir
    if($RemoveExe){ Remove-Item -LiteralPath (Join-Path $dir 'YUMRAM.exe') -Force; if(Test-Path $startLnk){ Remove-Item -LiteralPath $startLnk -Force } }
    $t0=Get-Date; $tempBefore=Get-TempUpdateFolders
    $r=Invoke-Driver $dir $(if($Restart){'restart'}else{'install'}) $feedNew
    if(-not $r.Success){ Result $Id $false ('update did not start: {0}' -f $r.Message); return $dir }
    $ok=Wait-Version $dir $new.Version 180
    $bad=Compare-Install $dir $mapNew
    $prev=''; try{ $prev=([IO.File]::ReadAllText((Join-Path $dir '.previous\VERSION'))).Trim() }catch{}
    $apps=''; try{ $apps=[string](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\YUMRAM').DisplayVersion }catch{}
    $stopped=@(Get-LogSince $dir $t0 | Where-Object { $_ -match 'Windows security stopped the YUMRAM updater' })
    $running=$true
    if($Restart){ $running=$false; $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.Elapsed.TotalSeconds -lt 60 -and -not $running){ $running=[bool](Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { [string]$_.CommandLine -like "*$dir*YUMRAM.ps1*" }); Start-Sleep 1 }; Stop-YumIn $dir; Start-Sleep 2 }
    $cl=Invoke-Driver $dir 'cleanup'; $tempAfter=@(Get-TempUpdateFolders | Where-Object { $tempBefore -notcontains $_ })
    $pass=($ok -and $bad.Count -eq 0 -and (Test-UserData $dir) -and $prev -eq $Old.Version -and $apps -eq $new.Version -and $stopped.Count -eq 0 -and $running -and $tempAfter.Count -eq 0)
    $exeBack=Test-Path (Join-Path $dir 'YUMRAM.exe')
    Result $Id $pass ('from {0}: version ok {1}; files differing {2} {3}; settings kept {4}; .previous {5}; Apps entry {6}; staged in {7}; YUMRAM.exe present {8}; Start menu shortcut present {9}; restarted {10}; Temp folders left {11}; "stopped" lines {12}' -f $Old.Version,$ok,$bad.Count,(($bad | Select-Object -First 3) -join ','),(Test-UserData $dir),$prev,$apps,$r.Staging,$exeBack,(Test-Path $startLnk),$running,($tempAfter -join ','),$stopped.Count)
    return $dir
}
if(Want 'A1'){ try{ [void](Test-OldUpdate 'A1' $old1) }catch{ Result 'A1' $false $_.Exception.Message } }
if(Want 'A2'){ try{ [void](Test-OldUpdate 'A2' $old2 -Restart) }catch{ Result 'A2' $false $_.Exception.Message } }
# D-026 (Engineering): 5.29.0 is "latest" now, so 5.29.0 -> candidate is the most common update; 5.28.9 too. Both PUBLISHED.
if(Want 'A0'){ try{ [void](Test-OldUpdate 'A0' (Get-Old0) -Restart) }catch{ Result 'A0' $false $_.Exception.Message } }
if(Want 'A9'){ try{ [void](Test-OldUpdate 'A9' $old9) }catch{ Result 'A9' $false $_.Exception.Message } }
$b1dir=$null
if(Want 'B1'){ try{ $b1dir=Test-OldUpdate 'B1' $old2 -RemoveExe; $u=''; try{ $u=[string](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\YUMRAM').UninstallString }catch{}; Result 'B1-uninstall-entry' ($u -match [regex]::Escape((Join-Path $b1dir 'YUMRAM.exe')) -and (Test-Path (Join-Path $b1dir 'YUMRAM.exe'))) ('UninstallString {0} (read only, not run)' -f $u) }catch{ Result 'B1' $false $_.Exception.Message } }
if((Want 'B3') -and $b1dir){ try{
    $p=Start-Process -FilePath (Join-Path $b1dir 'YUMRAM.exe') -ArgumentList '--rollback','--no-restart' -PassThru -Wait
    # .previous was made from a 5.29.2 whose YUMRAM.exe had been removed, so the rollback cannot bring that exe back.
    # PASS: 5.29.2 program files back, a working YUMRAM.exe present (which one is reported), settings kept.
    $v=([IO.File]::ReadAllText((Join-Path $b1dir 'VERSION'))).Trim(); $m2=Get-ZipMap $old2.Zip; $m2.Remove('YUMRAM.exe'); $bad=Compare-Install $b1dir $m2
    $exe=Join-Path $b1dir 'YUMRAM.exe'; $which='missing'; if(Test-Path $exe){ $h=(Get-FileHash $exe).Hash; $which=$(if($h -eq $mapNew['YUMRAM.exe']){'the 5.29.3 one'}elseif($h -eq (Get-ZipMap $old2.Zip)['YUMRAM.exe']){'the 5.29.2 one'}else{'another'}) }
    Result 'B3' ($v -eq $old2.Version -and $bad.Count -eq 0 -and (Test-Path $exe) -and (Test-UserData $b1dir)) ('rollback exit {0}; version {1}; other files differing from 5.29.2 {2}; YUMRAM.exe {3}; settings kept {4}' -f $p.ExitCode,$v,$bad.Count,$which,(Test-UserData $b1dir))
}catch{ Result 'B3' $false $_.Exception.Message } }

# ---------------------------------------------------------------- B2 / C2 / D6: "Start without asking"
function New-NoPromptInstall([string]$Id,$Build){
    Remove-NoPrompt; $dir=Join-Path $Out ("i-$Id"); Install-Setup $Build.Setup $dir; New-UserData $dir
    $r=Invoke-Driver $dir 'noprompt'; if(-not $r.Success){ throw ('NoPrompt setup failed: {0}' -f $r.Message) }
    if(-not (Get-ScheduledTask -TaskName YUMRAM -TaskPath '\' -ErrorAction SilentlyContinue)){ throw 'no YUMRAM task after NoPrompt setup' }
    return [pscustomobject]@{Dir=$dir;Prot=[string]$r.Prot}
}
# Run #3 (B2): the admin-only copy holds only App, Config, Core, UI and the files in Core\Elevation.ps1's
# $script:YumProgramFiles - never YUMRAM.exe, README.md or CHANGELOG.md. Compared against that set only.
function Get-ProtMap($Map){ $m=@{}; foreach($k in $Map.Keys){ if($k -match '^(App|Config|Core|UI)\\' -or $k -in @('Launcher\YUMRAM.ico','Launcher\SafeZip.cs','Tools\Bench-CpuCare.ps1','LICENSE','VERSION')){ $m[$k]=$Map[$k] } }; return $m }
# Run #3 (C2, C4): GitHub's desktop runs as administrator, so the admin-only copy cannot hand over to the user's YUMRAM
# with normal rights. On a user's PC the hand-over ends in ONE Windows question (Start-YumInstalledCopyForRepair). So:
# step 1 the task start must NOTICE the out-of-date copy (log); step 2 an administrator start of the user's YUMRAM
# (what Windows' yes gives) must refresh the copy. The hand-over itself is not provable here and is not claimed.
function Test-NoPromptRepair([string]$Id,$Np,$Want,$Map){
    $t0=Get-Date; & schtasks.exe /Run /TN YUMRAM | Out-Null; Start-Sleep 25
    $seen=@(Get-LogSince $Np.Dir $t0 | Where-Object { $_ -match 'No-prompt start:' } | Select-Object -First 2)
    Stop-YumIn $Np.Dir; Stop-YumIn $Np.Prot
    $t1=Get-Date; Start-Process -FilePath (Join-Path $Np.Dir 'YUMRAM.exe') -WorkingDirectory $Np.Dir | Out-Null
    $ok=Wait-Version $Np.Prot $Want.Version 180
    Start-Sleep 5; Stop-YumIn $Np.Dir; Stop-YumIn $Np.Prot
    $pv=''; try{ $pv=([IO.File]::ReadAllText((Join-Path $Np.Prot 'VERSION'))).Trim() }catch{}
    $badP=Compare-Install $Np.Prot (Get-ProtMap $Map)
    $elev=@(Get-LogSince $Np.Dir $t0 | Where-Object { $_ -match 'Requesting elevation' })
    Result $Id ($seen.Count -gt 0 -and $ok -and $badP.Count -eq 0 -and (Test-TaskPointsAt $Np.Prot) -and (Test-UserData $Np.Dir)) ('task start noticed the old copy {0} ({1}); after an administrator start the copy is {2} (wanted {3}), differing {4} {5}; task points at the copy {6}; settings kept {7}; elevation requests logged {8} (a user''s PC: one Windows question by design; the hand-over is not provable on GitHub)' -f ($seen.Count -gt 0),($seen -join ' / '),$pv,$Want.Version,$badP.Count,(($badP | Select-Object -First 3) -join ','),(Test-TaskPointsAt $Np.Prot),(Test-UserData $Np.Dir),$elev.Count)
}
function Test-TaskPointsAt([string]$Prot){ $t=Get-ScheduledTask -TaskName YUMRAM -TaskPath '\' -ErrorAction SilentlyContinue; if(-not $t){ return $false }; return ((($t.Actions | ForEach-Object { "$($_.Execute) $($_.Arguments)" }) -join ' ') -like "*$Prot*") }
if(Want 'B2'){ if(-not $admin){ Result 'B2' $false 'SKIPPED: the machine is not elevated' } else { try{
    $np=New-NoPromptInstall 'B2' $old2
    Remove-Item -LiteralPath (Join-Path $np.Dir 'YUMRAM.exe') -Force; if(Test-Path $startLnk){ Remove-Item -LiteralPath $startLnk -Force }
    $t0=Get-Date
    $r=Invoke-Driver $np.Prot 'install' $feedNew '' (Get-ProtEnv $np.Prot $np.Dir)
    $ok=($r.Success -and (Wait-Version $np.Dir $new.Version 180) -and (Wait-Version $np.Prot $new.Version 30))
    $badU=Compare-Install $np.Dir $mapNew; $badP=Compare-Install $np.Prot (Get-ProtMap $mapNew)
    $elev=@(Get-LogSince $np.Dir $t0 | Where-Object { $_ -match 'Requesting elevation' })
    Result 'B2' ($ok -and $badU.Count -eq 0 -and $badP.Count -eq 0 -and (Test-TaskPointsAt $np.Prot) -and $elev.Count -eq 0 -and (Test-UserData $np.Dir)) ('update via admin-only copy: {0}; user folder differing {1}; admin-only copy differing {2}; task points at the copy {3}; elevation requests {4}; settings kept {5}; staged in {6}' -f $r.Message,$badU.Count,$badP.Count,(Test-TaskPointsAt $np.Prot),$elev.Count,(Test-UserData $np.Dir),$r.Staging)
}catch{ Result 'B2' $false $_.Exception.Message }finally{ Remove-NoPrompt } } }

# ---------------------------------------------------------------- C1 / C2: the installer repairs
if(Want 'C1'){ try{
    $dir=Join-Path $Out 'i-C1'; Install-Setup $old2.Setup $dir; New-UserData $dir
    $decoyDir=[Environment]::GetFolderPath('MyDocuments'); $decoy=Join-Path $decoyDir '!YUMRAM guard - do not open.docx'; [IO.File]::WriteAllText($decoy,'qa decoy stand-in'); $dh=(Get-FileHash $decoy).Hash
    Remove-Item -LiteralPath (Join-Path $dir 'YUMRAM.exe') -Force; if(Test-Path $startLnk){ Remove-Item -LiteralPath $startLnk -Force }
    Install-Setup $new.Setup $dir
    $bad=Compare-Install $dir $mapNew; $apps=''; try{ $apps=[string](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\YUMRAM').DisplayVersion }catch{}
    $decoyOk=((Get-FileHash $decoy).Hash -eq $dh); Remove-Item -LiteralPath $decoy -Force
    Result 'C1' ($bad.Count -eq 0 -and (Test-UserData $dir) -and (Test-Path $startLnk) -and $apps -eq $new.Version -and $decoyOk) ('files differing {0}; settings kept {1}; Start menu shortcut back {2}; Apps entry {3}; decoy stand-in untouched {4}' -f $bad.Count,(Test-UserData $dir),(Test-Path $startLnk),$apps,$decoyOk)
}catch{ Result 'C1' $false $_.Exception.Message } }
if(Want 'C2'){ if(-not $admin){ Result 'C2' $false 'SKIPPED: the machine is not elevated' } else { try{
    $np=New-NoPromptInstall 'C2' $old2
    Remove-Item -LiteralPath (Join-Path $np.Dir 'YUMRAM.exe') -Force
    Install-Setup $new.Setup $np.Dir
    Test-NoPromptRepair 'C2' $np $new $mapNew
}catch{ Result 'C2' $false $_.Exception.Message }finally{ Remove-NoPrompt } } }

# ---------------------------------------------------------------- C3 / C4: issue 124's advice "install 5.29.1" over a 5.29.2
# whose YUMRAM.exe Defender removed (YUMRAM closed, as the issue says). Added 2026-12-22 at Engineering's request.
$map291=Get-ZipMap $old1.Zip
if(Want 'C3'){ try{
    $dir=Join-Path $Out 'i-C3'; Install-Setup $old2.Setup $dir; New-UserData $dir
    Remove-Item -LiteralPath (Join-Path $dir 'YUMRAM.exe') -Force; if(Test-Path $startLnk){ Remove-Item -LiteralPath $startLnk -Force }
    Install-Setup $old1.Setup $dir
    $bad=Compare-Install $dir $map291; $apps=''; try{ $apps=[string](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\YUMRAM').DisplayVersion }catch{}
    $extra=@(Get-ChildItem -LiteralPath $dir -Recurse -File | Where-Object { $_.FullName -notmatch '\\(\.previous|Runtime)\\' } | ForEach-Object { $_.FullName.Substring($dir.Length+1) } | Where-Object { -not $map291.ContainsKey($_) -and $_ -notmatch '^[^\\]+\.(json|log|txt)$' })
    # It must also start: YUMRAM 5.29.1 runs from the repaired folder (ElevationMode Never in the test settings).
    $p0=Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir -PassThru; $run=$false; $sw=[Diagnostics.Stopwatch]::StartNew()
    while($sw.Elapsed.TotalSeconds -lt 40 -and -not $run){ $run=[bool](Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { [string]$_.CommandLine -like "*$dir*YUMRAM.ps1*" }); Start-Sleep 1 }
    Start-Sleep 5; $err=@(Get-LogSince $dir (Get-Date).AddMinutes(-2) | Where-Object { $_ -match '(?i)startup error|exception|failed' } | Select-Object -First 3); Stop-YumIn $dir
    Result 'C3' ($bad.Count -eq 0 -and (Test-UserData $dir) -and (Test-Path $startLnk) -and $apps -eq $old1.Version -and $run) ('5.29.1 setup over 5.29.2 without YUMRAM.exe: files differing from 5.29.1 {0} {1}; 5.29.2-only files left {2} ({3}); settings kept {4}; Start menu shortcut {5}; Apps entry {6}; starts {7}; error lines {8}' -f $bad.Count,(($bad | Select-Object -First 3) -join ','),$extra.Count,(($extra | Select-Object -First 5) -join ','),(Test-UserData $dir),(Test-Path $startLnk),$apps,$run,($err -join ' / '))
}catch{ Result 'C3' $false $_.Exception.Message } }
if(Want 'C5'){ try{
    # 2026-12-22 (CEO): the affected PC also flags 5.29.1, so 5.29.0 may become the advice. Same as C3 with 5.29.0.
    $old0=Get-Old0; $map290=$script:Map290
    $dir=Join-Path $Out 'i-C5'; Install-Setup $old2.Setup $dir; New-UserData $dir
    Remove-Item -LiteralPath (Join-Path $dir 'YUMRAM.exe') -Force; if(Test-Path $startLnk){ Remove-Item -LiteralPath $startLnk -Force }
    Install-Setup $old0.Setup $dir
    $bad=Compare-Install $dir $map290; $apps=''; try{ $apps=[string](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\YUMRAM').DisplayVersion }catch{}
    $p0=Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir -PassThru; $run=$false; $sw=[Diagnostics.Stopwatch]::StartNew()
    while($sw.Elapsed.TotalSeconds -lt 40 -and -not $run){ $run=[bool](Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { [string]$_.CommandLine -like "*$dir*YUMRAM.ps1*" }); Start-Sleep 1 }
    Start-Sleep 5; Stop-YumIn $dir
    Result 'C5' ($bad.Count -eq 0 -and (Test-UserData $dir) -and (Test-Path $startLnk) -and $apps -eq $old0.Version -and $run) ('5.29.0 setup over 5.29.2 without YUMRAM.exe: files differing from 5.29.0 {0} {1}; settings kept {2}; Start menu shortcut {3}; Apps entry {4}; starts {5}' -f $bad.Count,(($bad | Select-Object -First 3) -join ','),(Test-UserData $dir),(Test-Path $startLnk),$apps,$run)
}catch{ Result 'C5' $false $_.Exception.Message } }
if(Want 'C4'){ if(-not $admin){ Result 'C4' $false 'SKIPPED: the machine is not elevated' } else { try{
    $np=New-NoPromptInstall 'C4' $old2
    Remove-Item -LiteralPath (Join-Path $np.Dir 'YUMRAM.exe') -Force
    Install-Setup $old1.Setup $np.Dir
    Test-NoPromptRepair 'C4' $np $old1 $map291
}catch{ Result 'C4' $false $_.Exception.Message }finally{ Remove-NoPrompt } } }
if(Want 'C6'){ if(-not $admin){ Result 'C6' $false 'SKIPPED: the machine is not elevated' } else { try{
    $old0=Get-Old0
    $np=New-NoPromptInstall 'C6' $old2
    Remove-Item -LiteralPath (Join-Path $np.Dir 'YUMRAM.exe') -Force
    Install-Setup $old0.Setup $np.Dir
    Test-NoPromptRepair 'C6' $np $old0 $script:Map290
}catch{ Result 'C6' $false $_.Exception.Message }finally{ Remove-NoPrompt } } }
# 2026-12-22 (CEO): 5.28.9 is the possible fallback. Nobody is pointed at it before C7 has passed. C7 = C5 with the
# PUBLISHED 5.28.9 setup; C8 = C6 with it (QA FALLBACK-5289.md E: the same one-question hand-over as 5.29.0).
$map289=Get-ZipMap $old9.Zip
if(Want 'C7'){ try{
    $dir=Join-Path $Out 'i-C7'; Install-Setup $old2.Setup $dir; New-UserData $dir
    Remove-Item -LiteralPath (Join-Path $dir 'YUMRAM.exe') -Force; if(Test-Path $startLnk){ Remove-Item -LiteralPath $startLnk -Force }
    Install-Setup $old9.Setup $dir
    $bad=Compare-Install $dir $map289; $apps=''; try{ $apps=[string](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\YUMRAM').DisplayVersion }catch{}
    $extra=@(Get-ChildItem -LiteralPath $dir -Recurse -File | Where-Object { $_.FullName -notmatch '\\(\.previous|Runtime)\\' } | ForEach-Object { $_.FullName.Substring($dir.Length+1) } | Where-Object { -not $map289.ContainsKey($_) -and $_ -notmatch '^[^\\]+\.(json|log|txt)$' })
    $t0=Get-Date; $p0=Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir -PassThru; $run=$false; $sw=[Diagnostics.Stopwatch]::StartNew()
    while($sw.Elapsed.TotalSeconds -lt 40 -and -not $run){ $run=[bool](Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { [string]$_.CommandLine -like "*$dir*YUMRAM.ps1*" }); Start-Sleep 1 }
    Start-Sleep 5; $err=@(Get-LogSince $dir $t0 | Where-Object { $_ -match '(?i)startup error|exception|failed' } | Select-Object -First 3); Stop-YumIn $dir
    Result 'C7' ($bad.Count -eq 0 -and (Test-UserData $dir) -and (Test-Path $startLnk) -and $apps -eq $old9.Version -and $run) ('5.28.9 setup over 5.29.2 without YUMRAM.exe: files differing from 5.28.9 {0} {1}; newer files left {2} ({3}); settings kept {4}; Start menu shortcut {5}; Apps entry {6}; starts {7}; error lines {8}' -f $bad.Count,(($bad | Select-Object -First 3) -join ','),$extra.Count,(($extra | Select-Object -First 5) -join ','),(Test-UserData $dir),(Test-Path $startLnk),$apps,$run,($err -join ' / '))
}catch{ Result 'C7' $false $_.Exception.Message } }
if(Want 'C8'){ if(-not $admin){ Result 'C8' $false 'SKIPPED: the machine is not elevated' } else { try{
    $np=New-NoPromptInstall 'C8' $old2
    Remove-Item -LiteralPath (Join-Path $np.Dir 'YUMRAM.exe') -Force
    Install-Setup $old9.Setup $np.Dir
    Test-NoPromptRepair 'C8' $np $old9 $map289
}catch{ Result 'C8' $false $_.Exception.Message }finally{ Remove-NoPrompt } } }
# ---------------------------------------------------------------- D: 5.29.3 -> 9.9.9 (the new update folder)
function New-CandidateInstall([string]$Id){ $dir=Join-Path $Out ("i-$Id"); Install-Setup $new.Setup $dir; New-UserData $dir; return $dir }
if(Want 'D1'){ try{
    $dir=New-CandidateInstall 'D1'; $tc=Join-Path $dir 'Runtime\TypeCache'; New-Item -ItemType Directory $tc -Force | Out-Null; $mk=Join-Path $tc 'qa-marker.bin'; [IO.File]::WriteAllBytes($mk,[byte[]](1..200)); $mh=(Get-FileHash $mk).Hash
    $tb=Get-TempUpdateFolders
    $r=Invoke-Driver $dir 'install' $feed999
    $ok=($r.Success -and (Wait-Version $dir '9.9.9' 180)); $bad=Compare-Install $dir $map999
    $own=([string]$r.Staging).StartsWith((Join-Path $dir 'Runtime\Updates\'),[StringComparison]::OrdinalIgnoreCase)
    $tn=@(Get-TempUpdateFolders | Where-Object { $tb -notcontains $_ })
    $cl=Invoke-Driver $dir 'cleanup'
    $left=@(Get-ChildItem -LiteralPath (Join-Path $dir 'Runtime\Updates') -Directory -Filter 'YUMRAM-update-*' -ErrorAction SilentlyContinue)
    $mkOk=((Test-Path $mk) -and (Get-FileHash $mk).Hash -eq $mh)
    Result 'D1' ($ok -and $bad.Count -eq 0 -and $own -and $tn.Count -eq 0 -and $left.Count -eq 0 -and $mkOk -and (Test-UserData $dir)) ('updated {0}; files differing {1}; staged in Runtime\Updates {2} ({3}); new Temp folders {4}; left in Runtime\Updates after cleanup {5}; other Runtime file kept {6}; settings kept {7}' -f $ok,$bad.Count,$own,$r.Staging,$tn.Count,$left.Count,$mkOk,(Test-UserData $dir))
}catch{ Result 'D1' $false $_.Exception.Message } }
foreach($case in @(@('D3a','change'),@('D3b','add'),@('D3c','delete'))){ if(-not (Want $case[0])){ continue }; try{
    $dir=New-CandidateInstall $case[0]; $t0=Get-Date
    $s=Invoke-Driver $dir 'stage' $feed999; if(-not $s.Success){ throw ('stage failed: {0}' -f $s.Message) }
    $st=[string]$s.Staging; $name=''
    switch($case[1]){
        'change' { $name='YUMRAM.ps1'; Add-Content -LiteralPath (Join-Path $st 'App\YUMRAM.ps1') -Value '# changed after the check' }
        'add'    { $name='qa-extra.ps1'; [IO.File]::WriteAllText((Join-Path $st 'App\qa-extra.ps1'),'Write-Host planted'); New-Item -ItemType Directory (Join-Path $st 'QaNew') | Out-Null; [IO.File]::WriteAllText((Join-Path $st 'QaNew\x.txt'),'planted') }
        'delete' { $name='Themes.ps1'; Remove-Item -LiteralPath (Join-Path $st 'UI\Themes.ps1') -Force }
    }
    $j=Join-Path $Out ("stage-{0}.json" -f $case[0]); ($s | ConvertTo-Json) | Set-Content -LiteralPath $j -Encoding UTF8
    $a=Invoke-Driver $dir 'apply' $null $j
    Start-Sleep -Seconds 45
    $v=([IO.File]::ReadAllText((Join-Path $dir 'VERSION'))).Trim(); $bad=Compare-Install $dir $mapNew
    $why=@(Get-LogSince $dir $t0 | Where-Object { $_ -match '(?i)updat' -and $_ -match [regex]::Escape($name) })
    $any=@(Get-LogSince $dir $t0 | Where-Object { $_ -match '(?i)^\[[^\]]+\] Updat' } | Select-Object -Last 3)
    Result $case[0] ($v -eq $new.Version -and $bad.Count -eq 0 -and $why.Count -gt 0) ('{0} {1}: apply said "{2}"; version {3}; install differs from 5.29.3 in {4} files; log names the file {5}; last update lines: {6}' -f $case[1],$name,$a.Message,$v,$bad.Count,($why.Count -gt 0),($any -join ' / '))
}catch{ Result $case[0] $false $_.Exception.Message } }
function New-Junction([string]$Link,[string]$Target){ New-Item -ItemType Directory -Path $Target -Force | Out-Null; & cmd.exe /c mklink /J "$Link" "$Target" | Out-Null; if(-not ((Get-Item -LiteralPath $Link -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)){ throw "no junction at $Link" } }
foreach($case in @(@('D5a','file'),@('D5b','updates-link'),@('D5c','runtime-link'))){ if(-not (Want $case[0])){ continue }; try{
    $dir=New-CandidateInstall $case[0]; $rt=Join-Path $dir 'Runtime'; if(Test-Path $rt){ Remove-Item -LiteralPath $rt -Recurse -Force }
    $tgt=Join-Path $Out ("linktarget-{0}" -f $case[0]); $sent=$null
    switch($case[1]){
        'file'         { [IO.File]::WriteAllText($rt,'not a folder') }
        'updates-link' { New-Item -ItemType Directory $rt | Out-Null; New-Junction (Join-Path $rt 'Updates') $tgt }
        'runtime-link' { New-Junction $rt $tgt }
    }
    if($case[1] -ne 'file'){ $sent=Join-Path $tgt 'sentinel.txt'; [IO.File]::WriteAllText($sent,'keep') }
    $r=Invoke-Driver $dir 'install' $feed999
    $ok=($r.Success -and (Wait-Version $dir '9.9.9' 180))
    $inTemp=([string]$r.Staging).StartsWith(([IO.Path]::GetFullPath($env:TEMP).TrimEnd('\')+'\'),[StringComparison]::OrdinalIgnoreCase)
    # Run #3: YUMRAM writes its compiled helpers to Runtime\TypeCache at every start (TypeCache.ps1, as in 5.29.2), link
    # or not. That is not the update. Fail only on update files written through the link; list everything found.
    $tgtOk=$true; $found=@()
    if($sent){ $found=@(Get-ChildItem -LiteralPath $tgt -Force -Recurse | ForEach-Object { $_.FullName.Substring($tgt.Length).TrimStart('\') } | Where-Object { $_ -ne 'sentinel.txt' })
        $upd=@($found | Where-Object { $_ -match '(?i)(^|\\)(YUMRAM-update-[^\\]*|Updates)(\\|$)' })
        $tgtOk=((Test-Path $sent) -and $upd.Count -eq 0) }
    [void](Invoke-Driver $dir 'cleanup')
    Result $case[0] ($ok -and $inTemp -and $tgtOk) ('{0}: updated {1}; staged in Temp {2} ({3}); no update files through the link {4}; other files there: {5}' -f $case[1],$ok,$inTemp,$r.Staging,$tgtOk,$(if($found.Count){ (($found | Select-Object -First 6) -join ', ')+$(if($found.Count -gt 6){' ...'}else{''}) }else{'none'}))
}catch{ Result $case[0] $false $_.Exception.Message } }
if(Want 'D6'){ if(-not $admin){ Result 'D6' $false 'SKIPPED: the machine is not elevated' } else { try{
    $np=New-NoPromptInstall 'D6' $new
    $r=Invoke-Driver $np.Prot 'install' $feed999 '' (Get-ProtEnv $np.Prot $np.Dir)
    $ok=($r.Success -and (Wait-Version $np.Dir '9.9.9' 180) -and (Wait-Version $np.Prot '9.9.9' 30))
    $userUpd=Test-Path (Join-Path $np.Dir 'Runtime\Updates')
    $inProt=([string]$r.Staging).StartsWith($np.Prot+'\',[StringComparison]::OrdinalIgnoreCase)
    $w=$true; try{ $u=New-Object Security.Principal.NTAccount("$env:USERDOMAIN\$env:USERNAME"); $acl=Get-Acl -LiteralPath $np.Prot; $w=[bool]($acl.Access | Where-Object { [string]$_.IdentityReference -eq [string]$u.Value -and ($_.FileSystemRights -band [Security.AccessControl.FileSystemRights]::Write) -and $_.AccessControlType -eq 'Allow' }) }catch{}
    Result 'D6' ($ok -and -not $userUpd -and $inProt -and -not $w) ('updated both {0}; user Runtime\Updates made {1}; staged inside the admin-only copy {2} ({3}); user may write the copy (ACL read) {4}' -f $ok,$userUpd,$inProt,$r.Staging,$w)
}catch{ Result 'D6' $false $_.Exception.Message }finally{ Remove-NoPrompt } } }

# ---------------------------------------------------------------- W2: no console window at start
if(Want 'W2'){ try{
    Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text;
public static class QaWin {
  delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc f, IntPtr l);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  public static List<string> Visible() { var r = new List<string>(); EnumWindows((h, l) => { if (IsWindowVisible(h)) { var s = new StringBuilder(256); GetClassName(h, s, 256); uint p; GetWindowThreadProcessId(h, out p); r.Add(s.ToString() + "|" + p); } return true; }, IntPtr.Zero); return r; }
}
'@
    $dir=New-CandidateInstall 'W2'; $before=@([QaWin]::Visible())
    $consoles=New-Object System.Collections.Generic.HashSet[string]; $yumWin=$false
    $p=Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir -PassThru
    $sw=[Diagnostics.Stopwatch]::StartNew()
    while($sw.Elapsed.TotalSeconds -lt 25){
        foreach($w in [QaWin]::Visible()){ if($before -contains $w){ continue }; $cls=$w.Split('|')[0]; if($cls -in 'ConsoleWindowClass','CASCADIA_HOSTING_WINDOW_CLASS'){ [void]$consoles.Add($w) }; if($cls -like 'HwndWrapper*'){ $yumWin=$true } }
        Start-Sleep -Milliseconds 100
    }
    $alive=[bool](Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { [string]$_.CommandLine -like "*$dir*YUMRAM.ps1*" })
    $args0=[string](Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { [string]$_.CommandLine -like "*$dir*YUMRAM.ps1*" } | Select-Object -First 1).CommandLine
    Stop-YumIn $dir
    Result 'W2' ($consoles.Count -eq 0 -and $alive -and $args0 -notmatch '(?i)-WindowStyle') ('console windows seen {0} {1}; YUMRAM running {2}; YUMRAM window seen {3}; PowerShell started without -WindowStyle {4}' -f $consoles.Count,(($consoles | Select-Object -First 3) -join ','),$alive,$yumWin,($args0 -notmatch '(?i)-WindowStyle'))
}catch{ Result 'W2' $false $_.Exception.Message } }

# ---------------------------------------------------------------- summary
$fail=@($script:Results | Where-Object { -not $_.Pass })
Say ('SUMMARY: {0} checks, {1} failed: {2}' -f $script:Results.Count,$fail.Count,(($fail | ForEach-Object Id) -join ', '))
$script:Results | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $Out 'update-paths-5293.json') -Encoding UTF8
exit $fail.Count
