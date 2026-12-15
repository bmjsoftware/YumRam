#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.0 (CEO, 2026-12-14): the owner's PC ran the r11 test build labelled 5.28.9; the updater saw the published 5.28.9
# as the same version and never installed it. Test builds now carry a pre-release version (5.28.9-r11, from
# Build-Release.ps1 -PreRelease r11) that ranks below the release of the same number, so the release replaces them.
# Nothing is started: the package is only built, and the update is only staged (-NoLaunch) from throw-away folders.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$base=[IO.Path]::Combine($env:LOCALAPPDATA,'Temp')
$tmp=Join-Path $base ('yum-prerel-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
$savedTemp=$env:TEMP; $savedTmp=$env:TMP
try{
$cfg=Join-Path $tmp 'config'; New-Item -ItemType Directory $cfg | Out-Null
$env:TEMP=Join-Path $tmp 'temp'; $env:TMP=$env:TEMP; New-Item -ItemType Directory $env:TEMP | Out-Null
# A YUMRAM folder whose VERSION is a test build (program files from this checkout).
$app=Join-Path $tmp 'app'; foreach($d in 'App','Config','Core','UI'){ Copy-Item -LiteralPath (Join-Path $repoRoot $d) -Destination (Join-Path $app $d) -Recurse }
[IO.File]::WriteAllText((Join-Path $app 'VERSION'),"5.28.9-r11`r`n")
. (Join-Path $app 'App\Bootstrap.ps1')
$script:RealRuntime=${function:New-YumRamRuntime}; function New-YumRamRuntime { $r=& $script:RealRuntime; $r.ConfigDirectory=$cfg; return $r }
Initialize-YumConfig; $script:Yum.Config.Logging=$false
Assert-That ([string]$script:Yum.ConfigDirectory -eq $cfg) 'The test writes only to its own settings folder.'

# ---------- the running version: the test build keeps its -rN (About shows it)
Assert-That ([string]$script:Yum.Config.Version -ceq '5.28.9-r11') ('A test build runs as 5.28.9-r11 ({0}).' -f $script:Yum.Config.Version)
Assert-That ([string]$script:Yum.Config.ResearchEngineVersion -ceq '5.28.9') 'The research engine version stays the number alone.'
$dlg=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Dialogs.ps1'))
Assert-That ($dlg -match "'Version \{0\} beta.*-f \[string\]\`$script:Yum\.Config\.Version") 'About shows the full running version.'

# ---------- ranking
$order=@('5.28.8','5.28.9-r1','5.28.9-r9','5.28.9-r10','5.28.9-r11','5.28.9','5.28.10-r1','5.28.10','5.29.0')
for($i=0;$i -lt $order.Count;$i++){ for($j=0;$j -lt $order.Count;$j++){
    $want=[Math]::Sign($i.CompareTo($j))
    Assert-That ((Compare-YumVersion -A $order[$i] -B $order[$j]) -eq $want) ('{0} vs {1} should be {2}.' -f $order[$i],$order[$j],$want)
} }
Assert-That ((Compare-YumVersion -A 'v5.28.9' -B '5.28.9') -eq 0) 'A tag with v is the same version.'
$vp=Get-YumVersionParts '5.28.9-r11'; Assert-That ($vp.Number -eq [version]'5.28.9' -and $vp.Pre -ceq 'r11') 'Get-YumVersionParts splits 5.28.9-r11.'
$vp=Get-YumVersionParts 'v5.29.0'; Assert-That ($vp.Number -eq [version]'5.29.0' -and $vp.Pre -ceq '') 'Get-YumVersionParts reads a release tag.'
foreach($bad in '','5','5.28.9-beta','5.28.9-r','5.28.9 r11','x'){ Assert-That ($null -eq (Compare-YumVersion -A $bad -B '5.28.9')) ('"{0}" is not a version.' -f $bad) }

# ---------- the update check: a 5.28.9-r11 install is offered the published 5.28.9 ...
$src=Join-Path $tmp 'pkg-src'
foreach($k in 'App\YUMRAM.ps1','Core\A.ps1'){ $p=Join-Path $src $k; [void][IO.Directory]::CreateDirectory((Split-Path -Parent $p)); [IO.File]::WriteAllText($p,'# '+$k) }
[IO.File]::WriteAllText((Join-Path $src 'VERSION'),"5.28.9`r`n"); [IO.File]::WriteAllBytes((Join-Path $src 'YUMRAM.exe'),[byte[]](0x4D,0x5A,1,2,3))
Add-Type -AssemblyName System.IO.Compression.FileSystem
$script:Pkg=Join-Path $tmp 'YUMRAM-5.28.9.zip'; [IO.Compression.ZipFile]::CreateFromDirectory($src,$script:Pkg)
$script:PkgSha=(Get-FileHash -LiteralPath $script:Pkg -Algorithm SHA256).Hash
$script:Feed=(@{tag_name='v5.28.9';body='notes';html_url='https://github.com/bmjsoftware/YumRam/releases/tag/v5.28.9';assets=@(@{name='YUMRAM-5.28.9.zip';browser_download_url='https://example.invalid/YUMRAM-5.28.9.zip';digest=('sha256:'+$script:PkgSha.ToLowerInvariant())})} | ConvertTo-Json -Depth 4)
function Invoke-YumUpdateRequest { param($Url,$OutFile) if($OutFile){ Copy-Item -LiteralPath $script:Pkg -Destination $OutFile; return }; return $script:Feed }   # stands in for GitHub
function Confirm-YumUpdateManifest { param($Version,$ZipName) return $script:PkgSha }   # stands in for the signed manifest
$i=Get-YumUpdateInfo
Assert-That ($i.Status -eq 'Available' -and $i.Latest -eq '5.28.9' -and $i.Current -ceq '5.28.9-r11') ('5.28.9-r11 is offered 5.28.9 ({0}, {1} -> {2}: {3}).' -f $i.Status,$i.Current,$i.Latest,$i.Message)
Assert-That ([string]$i.Message -ceq 'Version 5.28.9 is available (you have 5.28.9-r11).') ('The offer names the test build, not the same number twice: {0}' -f $i.Message)   # QA, 5.29.0 finals
# ... and installs it (staged by the real Install-YumUpdate; nothing is started).
$r=Install-YumUpdate -Info $i -NoLaunch
Assert-That ([bool]$r.Success) ('The published 5.28.9 installs over 5.28.9-r11 ({0}).' -f $r.Message)
Assert-That (([IO.File]::ReadAllText((Join-Path $r.Staging 'VERSION'))).Trim() -eq '5.28.9') 'What it stages is 5.28.9.'
# Other running versions.
foreach($case in @(@('5.28.9','UpToDate'),@('5.29.0-r1','UpToDate'),@('5.28.10','UpToDate'),@('5.28.8','Available'),@('5.28.9-r1','Available'))){
    $script:Yum.Config.Version=$case[0]; $s=(Get-YumUpdateInfo).Status
    Assert-That ($s -eq $case[1]) ('Running {0}, the published 5.28.9 is {1} (got {2}).' -f $case[0],$case[1],$s)
}

# ---------- the notes the updater keeps: on the test build, 5.28.9 is not installed yet
$script:Yum.Config.Version='5.28.9-r11'
[IO.File]::WriteAllText((Get-YumUpdateAttemptsPath),'{"Version":"5.28.9","Count":1,"Last":"2026-12-14T10:00:00"}')
Assert-That ($null -ne (Get-YumUpdateAttempts)) 'On 5.28.9-r11 an attempt to install 5.28.9 is still counted.'
$script:Yum.Config.Version='5.28.9'
Assert-That ($null -eq (Get-YumUpdateAttempts) -and -not (Test-Path (Get-YumUpdateAttemptsPath))) 'On 5.28.9 it worked, and the note goes.'
$script:Yum.Config.Version='5.28.9-r11'
[IO.File]::WriteAllText((Get-YumUpdateRollbackPath),'{"From":"5.28.9","To":"5.28.9-r11"}')
Assert-That ($null -ne (Get-YumUpdateRollback)) 'Gone back from 5.28.9 to the test build: 5.28.9 is not installed again by itself.'
$script:Yum.Config.Version='5.28.9'
Assert-That ($null -eq (Get-YumUpdateRollback)) 'Back on 5.28.9, the rollback note goes.'
# Gone back FROM the test build: the published 5.28.9 is newer, so it is not held back; 5.28.9-r11 itself is.
$script:Yum.Config.Version='5.28.8'
[IO.File]::WriteAllText((Get-YumUpdateRollbackPath),'{"From":"5.28.9-r11","To":"5.28.8"}')
$rb=Get-YumUpdateRollback
Assert-That ($null -ne $rb -and $rb.From -ceq '5.28.9-r11') ('The note keeps the test build''s -rN ({0}).' -f $(if($rb){$rb.From}))
Assert-That ((Get-YumUpdateInstallBlock -Version '5.28.9') -notmatch 'went back') 'Gone back from 5.28.9-r11, the published 5.28.9 still installs by itself.'
Assert-That ((Get-YumUpdateInstallBlock -Version '5.28.9-r11') -match 'went back') '5.28.9-r11 itself waits for Install and restart.'
Remove-Item -LiteralPath (Get-YumUpdateRollbackPath) -Force
# "Go back to the previous version" names a test build with its -rN.
$prev=Join-Path $tmp 'root\.previous'; New-Item -ItemType Directory (Join-Path $prev 'App') -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $prev 'App\YUMRAM.ps1'),'#'); [IO.File]::WriteAllText((Join-Path $prev 'VERSION'),"5.28.9-r11`r`n")
Assert-That ((Get-YumRollbackVersion -Root (Join-Path $tmp 'root')) -ceq '5.28.9-r11') 'The previous version is shown as 5.28.9-r11.'

# ---------- YUMRAM.exe --rollback writes the same versions (the launcher's code, loaded as a library - never started)
$csc=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$lib=Join-Path $tmp 'launcher.dll'
$co=& $csc /nologo /target:library ('/out:'+$lib) /reference:System.Windows.Forms.dll /reference:System.Management.dll /reference:System.IO.Compression.dll (Join-Path $repoRoot 'Launcher\YumramLauncher.cs') (Join-Path $repoRoot 'Launcher\SafeZip.cs') 2>&1
Assert-That ($LASTEXITCODE -eq 0) ('The launcher compiles: '+(($co | Out-String).Trim()))
$L=([Reflection.Assembly]::Load([IO.File]::ReadAllBytes($lib))).GetType('YumramLauncher'); $nps=[Reflection.BindingFlags]'NonPublic,Public,Static'
$readV=$L.GetMethod('ReadVersion',$nps); $note=$L.GetMethod('WriteRollbackNote',$nps); $key=$L.GetMethod('TryVersionKey',$nps)
Assert-That ($null -ne $readV -and $null -ne $note -and $null -ne $key) 'The launcher has ReadVersion, WriteRollbackNote and TryVersionKey.'
$vd=[string](Join-Path $tmp 'vd'); New-Item -ItemType Directory $vd | Out-Null
foreach($c in @(@("5.28.9-r11`r`n",'5.28.9-r11'),@("5.28.9`r`n",'5.28.9'),@('5.28.9-beta','5.28.9'),@('5.28.9-r11x','5.28.9'),@('nope',''))){
    [IO.File]::WriteAllText((Join-Path $vd 'VERSION'),$c[0]); $got=[string]$readV.Invoke($null,@($vd))
    Assert-That ($got -ceq $c[1]) ('The launcher reads VERSION "{0}" as "{1}" (got "{2}").' -f $c[0].Trim(),$c[1],$got)
}
# The launcher ranks versions like Compare-YumVersion does.
$rank={ param($v) $a=New-Object object[] 3; $a[0]=$v; if(-not $key.Invoke($null,$a)){ return $null }; return @($a[1],$a[2]) }
for($i=0;$i -lt $order.Count-1;$i++){
    $x=& $rank $order[$i]; $y=& $rank $order[$i+1]
    Assert-That ($null -ne $x -and $null -ne $y -and (($x[0] -lt $y[0]) -or ($x[0] -eq $y[0] -and $x[1] -lt $y[1]))) ('The launcher ranks {0} below {1}.' -f $order[$i],$order[$i+1])
}
# Going back twice keeps the newest "From" - a release outranks its test builds.
$nr=[string](Join-Path $tmp 'nr'); New-Item -ItemType Directory $nr | Out-Null; $np=Join-Path $nr 'update-rollback.json'
$note.Invoke($null,@($nr,'5.28.9-r11','5.28.8')) | Out-Null
Assert-That (((ConvertFrom-Json ([IO.File]::ReadAllText($np))).From) -ceq '5.28.9-r11') 'The launcher notes "from 5.28.9-r11".'
$note.Invoke($null,@($nr,'5.28.9-r9','5.28.8')) | Out-Null
Assert-That (((ConvertFrom-Json ([IO.File]::ReadAllText($np))).From) -ceq '5.28.9-r11') 'An older test build does not replace the newer one noted.'
$note.Invoke($null,@($nr,'5.28.9','5.28.9-r11')) | Out-Null
Assert-That (((ConvertFrom-Json ([IO.File]::ReadAllText($np))).From) -ceq '5.28.9') 'The release replaces a test build of its number.'
$note.Invoke($null,@($nr,'5.28.9-r11','5.28.8')) | Out-Null
Assert-That (((ConvertFrom-Json ([IO.File]::ReadAllText($np))).From) -ceq '5.28.9') 'A test build does not replace the release noted.'

# ---------- the build: -PreRelease r11 makes a 5.28.9-r11 package (built, never started)
$vi=& (Join-Path $repoRoot 'Tools\New-VersionInfo.ps1') -Version '5.28.9-r11' -Out (Join-Path $tmp 'vi.cs')
$vt=[IO.File]::ReadAllText($vi)
Assert-That ($vt -match 'AssemblyFileVersion\("5\.28\.9\.0"\)' -and $vt -match 'AssemblyInformationalVersion\("5\.28\.9-r11"\)') 'Windows file details: number 5.28.9.0, product version 5.28.9-r11.'
$dist=Join-Path $tmp 'dist'
$out=& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot 'Tools\Build-Release.ps1') -Version '5.28.9' -PreRelease 'r11' -OutDir $dist -AsInvoker 2>&1
Assert-That ($LASTEXITCODE -eq 0 -or $null -eq $LASTEXITCODE) ('The test build is made: {0}' -f (($out | Select-Object -Last 3) -join ' | '))
$zip=Join-Path $dist 'YUMRAM-5.28.9-r11.zip'
Assert-That ((Test-Path $zip) -and (Test-Path (Join-Path $dist 'YUMRAM-Setup-5.28.9-r11.exe'))) 'The files are named 5.28.9-r11.'
$za=[IO.Compression.ZipFile]::OpenRead($zip)
try{
    $rd={ param($n) $e=$za.GetEntry($n); $s=New-Object IO.StreamReader($e.Open()); try{ $s.ReadToEnd() }finally{ $s.Dispose() } }
    Assert-That ((& $rd 'VERSION').Trim() -ceq '5.28.9-r11') 'The package''s VERSION is 5.28.9-r11.'
    $dc=& $rd 'Config/default-config.json'
    Assert-That ($dc -match '"Version":\s*"5\.28\.9-r11"' -and $dc -match '"ResearchEngineVersion":\s*"5\.28\.9"') 'Its default settings carry the same version.'
}finally{ $za.Dispose() }
foreach($bad in @(@('-PreRelease','beta'),@('-Version','5.28.9-r11','-PreRelease','r12'),@('-Version','5.28.9-rc1'))){
    $eap=$ErrorActionPreference; $ErrorActionPreference='Continue'   # the refusal is written to the error stream
    $o=& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot 'Tools\Build-Release.ps1') @bad -OutDir (Join-Path $tmp 'bad') -AsInvoker 2>&1
    $ErrorActionPreference=$eap
    Assert-That ($LASTEXITCODE -ne 0 -and -not (Test-Path (Join-Path $tmp 'bad\*.zip'))) ('Build-Release refuses {0}.' -f ($bad -join ' '))
}
"PreReleaseVersionTest passed: 5.28.9-r11 ranks below 5.28.9, is offered and installs it, and Build-Release -PreRelease makes it."
}finally{
    $env:TEMP=$savedTemp; $env:TMP=$savedTmp
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
