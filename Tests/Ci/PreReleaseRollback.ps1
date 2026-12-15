#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# YUMRAM CI - going back from a test build (Tests\Ci\PreReleaseRollback.ps1, run by .github\workflows\noprompt-refresh.yml).
# QA 2026-12-14 (after #98): a REAL YUMRAM.exe --rollback from a -rN install. ONLY for a throwaway GitHub Actions runner:
# it runs built YUMRAM.exe files (--apply-update, --rollback; with --no-restart, so YUMRAM itself never starts and no
# window opens). Refuses outside GitHub Actions (unless -AllowOutsideCi) and when a YUMRAM runs. Everything happens in
# a new temp folder, removed at the end; nothing is installed for Windows (no setup, no shortcuts, no task).
#   1  an older build (OldZip, today's code) is put in the temp folder (its zip, as a plain copy)
#   2  the test build (PreZip, e.g. 5.28.9-r11) is put over it by its own YUMRAM.exe --apply-update -> .previous = older
#   3  YUMRAM.exe --rollback --no-restart: back to the older build; update-rollback.json keeps the -rN in From
#   4  the installed code, asked about the published release (ReleaseDir, e.g. 5.28.9) from a local feed: it is offered
#      and installs automatically - it is newer than the test build gone back from - while the test build is held back
#   5  control: the note as it was written before 5.29.0 (From without -rN) does hold the release back, so this check
#      sees the difference
param([Parameter(Mandatory)][string]$OldZip,[Parameter(Mandatory)][string]$PreZip,[Parameter(Mandatory)][string]$ReleaseDir,
      [Parameter(Mandatory)][string]$Out,[switch]$AllowOutsideCi)
$ErrorActionPreference='Stop'
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$fails=0; $lines=New-Object System.Collections.Generic.List[string]
function Say([string]$t){ $s=('{0:HH:mm:ss} {1}' -f (Get-Date),$t); $lines.Add($s); Write-Host $s }
function Check([bool]$ok,[string]$what,[string]$detail=''){ if(-not $ok){ $script:fails++ }; Say ('{0} {1}{2}' -f $(if($ok){'PASS'}else{'FAIL'}),$what,$(if($detail){' - '+$detail}else{''})) }

# ---- refuse anywhere but a throwaway runner, and never next to a running YUMRAM
if(-not $env:GITHUB_ACTIONS -and -not $AllowOutsideCi){ throw 'Runs only on a GitHub Actions runner (it runs built YUMRAM.exe files).' }
$m=$null; if([Threading.Mutex]::TryOpenExisting('Local\YUMRAM-V5-SingleInstance',[ref]$m)){ $m.Dispose(); throw 'A YUMRAM is running here - not going on.' }
if(@(Get-CimInstance Win32_Process -Filter "Name='YUMRAM.exe'").Count){ throw 'A YUMRAM.exe is running here - not going on.' }

function Get-ZipVersion([string]$p){ if([IO.Path]::GetFileName($p) -match '^YUMRAM-(\d+\.\d+\.\d+(?:-r\d{1,4})?)\.zip$'){ return $Matches[1] }; throw "not a YUMRAM zip: $p" }
function Get-Ver([string]$d){ $v=Join-Path $d 'VERSION'; if(Test-Path -LiteralPath $v){ ([IO.File]::ReadAllText($v)).Trim() }else{ '(none)' } }
$oldVer=Get-ZipVersion $OldZip; $preVer=Get-ZipVersion $PreZip
if($preVer -notmatch '-r\d{1,4}$'){ throw "PreZip must be a test build (-rN), not $preVer" }
$relVer=$preVer -replace '-r\d{1,4}$',''
$relZip=Join-Path $ReleaseDir ("YUMRAM-$relVer.zip"); $relSums=Join-Path $ReleaseDir 'SHA256SUMS.txt'
if(-not (Test-Path -LiteralPath $relZip) -or -not (Test-Path -LiteralPath $relSums)){ throw "the release $relVer (zip and SHA256SUMS.txt) is not in $ReleaseDir" }
if([version]$oldVer -ge [version]$relVer){ throw "the older build ($oldVer) must be older than the release ($relVer)" }

$work=Join-Path ([IO.Path]::GetTempPath()) ('yum-ci-prerollback-'+[guid]::NewGuid().ToString('N'))
$inst=Join-Path $work 'YUMRAM'; $stage=Join-Path $work 'stage'
New-Item -ItemType Directory -Force -Path $work | Out-Null
Add-Type -AssemblyName System.IO.Compression.FileSystem
$ps=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
# A small hidden helper that loads the INSTALLED YUMRAM's own code and asks it about the published release.
$driver=Join-Path $work 'ask.ps1'
[IO.File]::WriteAllText($driver,@'
param([string]$App,[string]$Feed,[string]$Pre,[string]$Json)
$ErrorActionPreference='Stop'
$r=[ordered]@{Error=''}
try{
    . (Join-Path $App 'App\Bootstrap.ps1'); Initialize-YumConfig
    $script:Yum.Config['UpdateFeedUrl']=([uri]$Feed).AbsoluteUri
    $r.ConfigDir=[string]$script:Yum.ConfigDirectory
    $i=Get-YumUpdateInfo
    $r.Status=[string]$i.Status; $r.Current=[string]$i.Current; $r.Latest=[string]$i.Latest; $r.Sha=[string]$i.Sha256; $r.Message=[string]$i.Message
    $rb=Get-YumUpdateRollback; $r.NoteFrom=$(if($rb){ [string]$rb.From }else{ '' })
    $r.Block=[string](Get-YumUpdateInstallBlock -Version ([string]$i.Latest) -Root $App)
    $r.BlockPre=[string](Get-YumUpdateInstallBlock -Version $Pre -Root $App)
}catch{ $r.Error=$_.Exception.Message }
[IO.File]::WriteAllText($Json,(ConvertTo-Json -InputObject ([pscustomobject]$r)),(New-Object Text.UTF8Encoding $false))
'@,(New-Object Text.UTF8Encoding $true))
function Invoke-Ask([string]$tag){
    $j=Join-Path $work ("ask-$tag.json")
    $p=Start-Process -FilePath $ps -ArgumentList @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',('"{0}"' -f $driver),'-App',('"{0}"' -f $inst),'-Feed',('"{0}"' -f $feed),'-Pre',$preVer,'-Json',('"{0}"' -f $j)) -PassThru -Wait -WindowStyle Hidden
    if(-not (Test-Path -LiteralPath $j)){ throw "$tag helper wrote nothing (exit $($p.ExitCode))" }
    Copy-Item -LiteralPath $j -Destination $Out -Force
    $o=[IO.File]::ReadAllText($j) | ConvertFrom-Json
    Say ("{0} YUMRAM's own view: {1}, current {2}, latest {3}; note from '{4}'; held '{5}'; test build held '{6}'{7}" -f $tag,$o.Status,$o.Current,$o.Latest,$o.NoteFrom,$o.Block,$o.BlockPre,$(if($o.Error){"; ERROR $($o.Error)"}else{''}))
    return $o
}

try{
    Say "older build $oldVer ($OldZip); test build $preVer ($PreZip); published release $relVer ($ReleaseDir); folder $inst"
    # ---- 1. the older build
    [IO.Compression.ZipFile]::ExtractToDirectory($OldZip,$inst)
    $cfg='{"Marker": "keep-me"}'; [IO.File]::WriteAllText((Join-Path $inst 'config.json'),$cfg)
    Check ((Get-Ver $inst) -eq $oldVer) "1 the older build $oldVer is in place" (Get-Ver $inst)

    # ---- 2. the test build over it, by its own updater
    [IO.Compression.ZipFile]::ExtractToDirectory($PreZip,$stage)
    $p=Start-Process -FilePath (Join-Path $stage 'YUMRAM.exe') -ArgumentList @('--apply-update',('"{0}"' -f $stage),'--target',('"{0}"' -f $inst),'--wait-pid','0','--no-restart') -WindowStyle Hidden -PassThru -Wait
    Check ($p.ExitCode -eq 0 -and (Get-Ver $inst) -eq $preVer -and (Get-Ver (Join-Path $inst '.previous')) -eq $oldVer) "2 the test build $preVer went over it (YUMRAM.exe --apply-update); .previous holds $oldVer" ("exit {0}; VERSION {1}; .previous {2}" -f $p.ExitCode,(Get-Ver $inst),(Get-Ver (Join-Path $inst '.previous')))

    # ---- 3. the real rollback
    $p=Start-Process -FilePath (Join-Path $inst 'YUMRAM.exe') -ArgumentList '--rollback','--no-restart' -WindowStyle Hidden -PassThru -Wait
    Check ($p.ExitCode -eq 0 -and (Get-Ver $inst) -eq $oldVer) "3 YUMRAM.exe --rollback went back to $oldVer" ("exit {0}; VERSION {1}" -f $p.ExitCode,(Get-Ver $inst))
    $np=Join-Path $inst 'update-rollback.json'; $raw=''; $note=$null
    if(Test-Path -LiteralPath $np){ $raw=[IO.File]::ReadAllText($np); Copy-Item -LiteralPath $np -Destination (Join-Path $Out 'update-rollback-written.json') -Force; try{ $note=$raw | ConvertFrom-Json }catch{} }
    Check ($null -ne $note -and [string]$note.From -ceq $preVer -and [string]$note.To -ceq $oldVer) "3 the rollback note keeps the -rN: From $preVer, To $oldVer" ($raw -replace '\s+',' ')
    Check ([IO.File]::ReadAllText((Join-Path $inst 'config.json')) -ceq $cfg) '3 settings (config.json) were not touched'
    $lg=Join-Path $inst 'YUMRAM.log'; if(Test-Path -LiteralPath $lg){ Copy-Item -LiteralPath $lg -Destination (Join-Path $Out 'YUMRAM.log') -Force }

    # ---- 4. the published release is still offered
    $feed=Join-Path $work 'latest.json'
    [IO.File]::WriteAllText($feed,(@{tag_name=('v'+$relVer);body='CI';html_url=('https://github.com/bmjsoftware/YumRam/releases/tag/v'+$relVer);assets=@(@{name=[IO.Path]::GetFileName($relZip);browser_download_url=([uri]$relZip).AbsoluteUri},@{name='SHA256SUMS.txt';browser_download_url=([uri]$relSums).AbsoluteUri})} | ConvertTo-Json -Depth 4))
    $a=Invoke-Ask '4'
    Check (-not $a.Error -and ([string]$a.ConfigDir).TrimEnd('\') -ieq $inst) '4 the installed copy reads its notes from its own folder (where YUMRAM.exe wrote the note)' ("'{0}'" -f $a.ConfigDir)
    Check ([string]$a.NoteFrom -ceq $preVer) "4 YUMRAM reads the note as gone back from $preVer" ("'{0}'" -f $a.NoteFrom)
    Check ($a.Status -eq 'Available' -and [string]$a.Latest -eq $relVer -and [string]$a.Current -eq $oldVer -and [string]$a.Sha -match '^[0-9A-F]{64}$') "4 the published $relVer is offered to $oldVer" ("{0}: {1}" -f $a.Status,$a.Message)
    Check ([string]$a.Block -eq '') "4 $relVer installs automatically: going back from the test build $preVer does not hold the release back" ("'{0}'" -f $a.Block)
    Check ([string]$a.BlockPre -match 'you went back from version') "4 the test build $preVer itself waits for Install and restart" ("'{0}'" -f $a.BlockPre)

    # ---- 5. control: the note as written before 5.29.0 (the -rN cut off) holds the release back
    [IO.File]::WriteAllText($np,("{{`r`n  `"From`": `"{0}`",`r`n  `"To`": `"{1}`"`r`n}}`r`n" -f $relVer,$oldVer),(New-Object Text.UTF8Encoding $false))
    $c=Invoke-Ask '5'
    Check (-not $c.Error -and [string]$c.Block -match ('you went back from version '+[regex]::Escape($relVer))) "5 control: a note without the -rN holds $relVer back - this check sees the difference" ("'{0}'" -f $c.Block)
}catch{ $fails++; Say ('FAIL stopped: '+$_.Exception.Message) }
finally{
    foreach($x in @(Get-CimInstance Win32_Process | Where-Object { [string]$_.ExecutablePath -like ($work+'\*') })){ try{ Stop-Process -Id $x.ProcessId -Force }catch{} }
    try{ [IO.Directory]::Delete($work,$true) }catch{ Say ('INFO the temp folder could not be removed: '+$_.Exception.Message) }
}
# QA (#102): what this does NOT cover. The "older" build here is today's code under 5.28.7. A real older release (5.28.9 and
# earlier) reads the note "From 5.28.9-r11" as 5.28.9, so after going back to it 5.28.9 is offered with "Install and
# restart" (one click) instead of automatically. Shipped code cannot change; only -rN testers meet it.
Say 'INFO not covered: going back to a REAL older release (5.28.9 or earlier) - it reads "From 5.28.9-r11" as 5.28.9 and offers 5.28.9 with Install and restart (one click), not automatically. Only -rN testers meet it; shipped code cannot change.'
Say ("RESULT: {0} FAIL" -f $fails)
[IO.File]::WriteAllLines((Join-Path $Out 'result.txt'),$lines)
if($env:GITHUB_STEP_SUMMARY){
    $sm=@('### Going back from a test build (-rN)','',('Result: **{0} FAIL**' -f $fails),'','```')+@($lines | Where-Object { $_ -match ' (PASS|FAIL|INFO) ' })+@('```')
    Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Value $sm -Encoding UTF8
}
if($fails){ exit 1 }; exit 0
