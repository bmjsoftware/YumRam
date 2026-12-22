#requires -Version 5.1
# 5.10 end to end: build a real "9.9.9" release package from this tree, install it over a temporary
# YUMRAM copy through the real checker + verifier + YUMRAM.exe updater, then roll back. Also proves that
# a tampered download is refused and that user data is never touched. Uses -AsInvoker builds (no UAC).
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
$work=$null; $linger=$null
try{
    $work=Join-Path $env:TEMP ('yum-update-test-'+[guid]::NewGuid().ToString('N'))
    $installed=Join-Path $work 'installed';$dist=Join-Path $work 'dist'
    New-Item -ItemType Directory -Path $installed,$dist -Force | Out-Null
    # 1. A "current" install (this tree) with user data in it.
    foreach($d in 'App','Config','Core','UI','Launcher','Tools'){Copy-Item -LiteralPath (Join-Path $root $d) -Destination (Join-Path $installed $d) -Recurse}
    Copy-Item -LiteralPath (Join-Path $root 'VERSION') -Destination $installed
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'Tools\Build-Launcher.ps1') -AsInvoker -Out (Join-Path $installed 'YUMRAM.exe') | Out-Null
    $userConfig='{"MinimumAvailableGB": 9.0, "Marker": "keep-me"}'
    [IO.File]::WriteAllText((Join-Path $installed 'config.json'),$userConfig)
    [IO.File]::WriteAllText((Join-Path $installed 'stats.json'),'{"TotalGB": 42.0}')
    $currentVersion=([IO.File]::ReadAllText((Join-Path $installed 'VERSION'))).Trim()

    # 2. The release package for 9.9.9 + a GitHub-shaped "latest release" document.
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'Tools\Build-Release.ps1') -Version '9.9.9' -OutDir $dist -AsInvoker | Out-Null
    $zip=Join-Path $dist 'YUMRAM-9.9.9.zip'
    Assert-That (Test-Path $zip) 'Release zip was not built.'
    $sums=[IO.File]::ReadAllText((Join-Path $dist 'SHA256SUMS.txt'))
    Assert-That ($sums -match '^[0-9a-f]{64}  YUMRAM-9\.9\.9\.zip') "SHA256SUMS format wrong: $sums"
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive=[IO.Compression.ZipFile]::OpenRead($zip)
    try{ $entries=@($archive.Entries | ForEach-Object { [string]$_.FullName }) }finally{ $archive.Dispose() }
    # ZIP tools may expose either separator on Windows; normalize before checking both required files.
    $normalizedEntries=@($entries | ForEach-Object { $_.Replace([char]92,[char]47) })
    $hasLauncher=($normalizedEntries -contains 'YUMRAM.exe')
    $hasAppScript=($normalizedEntries -contains 'App/YUMRAM.ps1')
    Assert-That ($hasLauncher -and $hasAppScript) ("The package must contain YUMRAM.exe and App/YUMRAM.ps1. Entries: {0}" -f ($normalizedEntries -join ', '))
    Assert-That (-not ($normalizedEntries | Where-Object { $_ -match '(^|/)(config|stats|intelligence-db)\.json$' })) 'The package must never contain user data.'
    $feed=Join-Path $dist 'latest.json'
    $zipUri=([uri]$zip).AbsoluteUri;$sumsUri=([uri](Join-Path $dist 'SHA256SUMS.txt')).AbsoluteUri
    # 5.27.7 (issue #9): the release is also signed - here with a throw-away test key that only this test's YUMRAM
    # trusts (put into its memory, never into config.json).
    $sigDir=Join-Path $dist 'sig'; New-Item -ItemType Directory -Path $sigDir | Out-Null
    $kp=New-Object Security.Cryptography.CngKeyCreationParameters; $kp.ExportPolicy=[Security.Cryptography.CngExportPolicies]::AllowPlaintextExport
    $tk=[Security.Cryptography.CngKey]::Create([Security.Cryptography.CngAlgorithm]::ECDsaP256,[NullString]::Value,$kp)
    $testPub=[Convert]::ToBase64String($tk.Export([Security.Cryptography.CngKeyBlobFormat]::EccPublicBlob))
    $manifest="YUMRAM update manifest v1`nversion: 9.9.9`nfile: YUMRAM-9.9.9.zip`nsha256: $((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant())`n"
    $ec=New-Object Security.Cryptography.ECDsaCng($tk); $ec.HashAlgorithm=[Security.Cryptography.CngAlgorithm]::Sha256
    [IO.File]::WriteAllText((Join-Path $sigDir 'YUMRAM-9.9.9.manifest'),$manifest); [IO.File]::WriteAllText((Join-Path $sigDir 'YUMRAM-9.9.9.manifest.sig'),[Convert]::ToBase64String($ec.SignData([Text.Encoding]::UTF8.GetBytes($manifest))))
    $ec.Dispose(); $tk.Dispose()
    $emptySig=Join-Path $dist 'nosig'; New-Item -ItemType Directory -Path $emptySig | Out-Null
    [IO.File]::WriteAllText($feed,(@{tag_name='v9.9.9';body='Test notes';html_url='https://github.com/bmjsoftware/YumRam/releases/tag/v9.9.9';assets=@(@{name='YUMRAM-9.9.9.zip';browser_download_url=$zipUri},@{name='SHA256SUMS.txt';browser_download_url=$sumsUri})} | ConvertTo-Json -Depth 4))

    # 3. Check + tampered install + real install, inside the installed copy (as YUMRAM would).
    $driver=Join-Path $work 'driver.ps1'
    @'
param([string]$Installed,[string]$Feed,[string]$Mode,[string]$SigDir,[string]$TestKey)
. (Join-Path $Installed 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$true
$script:Yum.Config['UpdateFeedUrl']=([uri]$Feed).AbsoluteUri
$script:Yum.Config['UpdateSignatureBaseUrl']=([uri]$SigDir).AbsoluteUri
$script:Yum['TestUpdateSigningKeys']=@($TestKey)
$i=Get-YumUpdateInfo
"STATUS=$($i.Status);LATEST=$($i.Latest);SHA=$($i.Sha256)"
if($Mode -eq 'unsigned'){ $r=Install-YumUpdate -Info $i -NoRestart; "UNSIGNED=$($r.Success);$($r.Message)"; exit }
if($Mode -eq 'untrusted'){ $script:Yum['TestUpdateSigningKeys']=@(); $r=Install-YumUpdate -Info $i -NoRestart; "UNTRUSTED=$($r.Success);$($r.Message)"; exit }
if($Mode -eq 'tamper'){ $i.Sha256=('0'*64); $r=Install-YumUpdate -Info $i -NoRestart; "TAMPER=$($r.Success);$($r.Message)"; exit }
if($Mode -eq 'auto'){
    # 5.15.3 automatic update path: on by default, every 6 h, never while a game runs, background download + verify.
    "AUTOON=$(Test-YumAutoUpdateEnabled)"
    $script:Yum.Config['UpdateLastCheck']=(Get-Date).AddMinutes(-16).ToString('o'); "DUE7=$(Test-YumUpdateCheckDue)"
    $script:Yum.Config['UpdateLastCheck']=(Get-Date).AddMinutes(-10).ToString('o'); "DUE5=$(Test-YumUpdateCheckDue)"
    "BLOCKIDLE=[$(Get-YumUpdateBlocker)]"
    $script:Yum.Snapshot=[pscustomobject]@{Game=[pscustomobject]@{Detected=$true;ProcessName='testgame';ProcessId=1}}; "BLOCKGAME=[$(Get-YumUpdateBlocker)]"; $script:Yum.Snapshot=$null
    $script:Yum.Config['UpdateAutoInstall']=$false; "AUTOOFF=$(Test-YumAutoUpdateEnabled)"; $script:Yum.Config['UpdateAutoInstall']=$true
    # 5.18.2: a git (developer) folder is never updated by the updater.
    $g=Join-Path $env:TEMP ('yum-git-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory (Join-Path $g '.git') -Force | Out-Null
    "GITBLOCK=$(Test-YumSourceCheckout -Root $g);$(Test-YumSourceCheckout -Root $Installed)"; Remove-Item -LiteralPath $g -Recurse -Force
    $sw=[Diagnostics.Stopwatch]::StartNew(); Start-YumUpdateDownload -Info $i; "STARTMS=$($sw.ElapsedMilliseconds)"
    $d=$null; $t=(Get-Date).AddSeconds(90); while($null -eq $d -and (Get-Date) -lt $t){ Start-Sleep -Milliseconds 300; $d=Receive-YumUpdateDownload }
    "STAGED=$($d.Success)"
    "FILES=$($d.FileList)|$($d.FileListSha256)|$($d.ExeSha256)"
    Invoke-YumApplyStagedUpdate -Staging ([string]$d.Staging) -NoRestart -FileList ([string]$d.FileList) -FileListSha256 ([string]$d.FileListSha256) -ExeSha256 ([string]$d.ExeSha256)
    "INSTALL=True"; exit
}
$r=Install-YumUpdate -Info $i -NoRestart
"INSTALL=$($r.Success);$($r.Message)"
'@ | Set-Content -LiteralPath $driver -Encoding UTF8
    $out=& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $driver -Installed $installed -Feed $feed -Mode tamper -SigDir $sigDir -TestKey $testPub
    Assert-That (($out -join "`n") -match 'STATUS=Available;LATEST=9\.9\.9;SHA=[0-9A-F]{64}') "Checker did not find the update via SHA256SUMS: $out"
    Assert-That (($out -join "`n") -match 'TAMPER=False;The update download was damaged, so YUMRAM didn''t install it') "A tampered download must be refused: $out"
    $out=& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $driver -Installed $installed -Feed $feed -Mode unsigned -SigDir $emptySig -TestKey $testPub
    Assert-That (($out -join "`n") -match 'UNSIGNED=False;Version 9\.9\.9 is not signed yet') "A release without a signed manifest must not be installed: $out"
    $out=& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $driver -Installed $installed -Feed $feed -Mode untrusted -SigDir $sigDir -TestKey $testPub
    Assert-That (($out -join "`n") -match 'UNTRUSTED=False;The signature of version 9\.9\.9 does not check out') "A manifest signed with a key YUMRAM does not trust must be refused: $out"
    Assert-That ((([IO.File]::ReadAllText((Join-Path $installed 'VERSION'))).Trim()) -eq $currentVersion) 'Nothing may change after a refused download.'
    # YUMRAM's own start-up merges new defaults into config.json; the updater must not change it after that.
    $userConfig=[IO.File]::ReadAllText((Join-Path $installed 'config.json'))
    $cfgObj=$userConfig | ConvertFrom-Json
    Assert-That ([double]$cfgObj.MinimumAvailableGB -eq 9.0) 'The user goal must survive YUMRAM start-up.'

    $out=& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $driver -Installed $installed -Feed $feed -Mode auto -SigDir $sigDir -TestKey $testPub
    $o=($out -join "`n")
    Assert-That ($o -match 'AUTOON=True') "Automatic install must be on by default: $o"
    Assert-That ($o -match 'DUE7=True' -and $o -match 'DUE5=False') "Checks must be due every 15 minutes: $o"
    Assert-That ($o -match 'BLOCKIDLE=\[\]') "Nothing should block an update on an idle PC: $o"
    Assert-That ($o -match 'BLOCKGAME=\[a game is running') "An update must never install while a game runs: $o"
    Assert-That ($o -match 'AUTOOFF=False') "The Settings switch must turn automatic install off: $o"
    Assert-That ($o -match 'GITBLOCK=True;False') "A git folder must never be updated by the updater (installed copies still are): $o"
    Assert-That ($o -match 'STARTMS=(\d+)' -and [int]$Matches[1] -lt 2000) "The download must run in the background: $o"
    Assert-That ($o -match 'STAGED=True') "Background download + SHA-256 check failed: $o"
    Assert-That ($o -match 'INSTALL=True') "Install did not start: $out"
    $deadline=(Get-Date).AddSeconds(60)
    while((Get-Date) -lt $deadline -and (([IO.File]::ReadAllText((Join-Path $installed 'VERSION'))).Trim()) -ne '9.9.9'){Start-Sleep -Milliseconds 500}
    Start-Sleep -Seconds 2
    Assert-That ((([IO.File]::ReadAllText((Join-Path $installed 'VERSION'))).Trim()) -eq '9.9.9') 'The update was not applied.'
    $deadline=(Get-Date).AddSeconds(60); while((Get-Date) -lt $deadline -and (Get-Content (Join-Path $installed 'YUMRAM.log') -Raw) -notmatch 'Updater: update applied'){ Start-Sleep -Milliseconds 300 }   # 5.28.4: the files are checked again after copying
    Assert-That ([IO.File]::ReadAllText((Join-Path $installed 'config.json')) -eq $userConfig) 'config.json must survive an update unchanged.'
    Assert-That ([IO.File]::ReadAllText((Join-Path $installed 'stats.json')) -eq '{"TotalGB": 42.0}') 'stats.json must survive an update unchanged.'
    Assert-That ((([IO.File]::ReadAllText((Join-Path $installed '.previous\VERSION'))).Trim()) -eq $currentVersion) 'The previous version must be kept in .previous.'
    Assert-That ((Get-Content (Join-Path $installed 'YUMRAM.log') -Raw) -match 'Updater: update applied') ('The updater must log what it did: '+((Get-Content (Join-Path $installed 'YUMRAM.log') -Tail 8) -join ' / '))
    # 5.28.4 (GitHub #9): the new YUMRAM.exe re-checks every staged file against the list made from the verified download.
    Assert-That ($o -match 'FILES=([^|\r\n]+)\|([0-9A-F]{64})\|([0-9A-F]{64})') "The staged update carries its checked file list: $o"
    $flPath=$Matches[1]; $flSha=$Matches[2]
    Assert-That ((Get-Content (Join-Path $installed 'YUMRAM.log') -Raw) -match 'staged files match the checked download') 'The updater re-checked every staged file.'

    # 4. Rollback.
    $p=Start-Process -FilePath (Join-Path $installed 'YUMRAM.exe') -ArgumentList '--rollback','--no-restart' -PassThru -Wait
    Assert-That ((([IO.File]::ReadAllText((Join-Path $installed 'VERSION'))).Trim()) -eq $currentVersion) 'Rollback must restore the previous version.'
    Assert-That ([IO.File]::ReadAllText((Join-Path $installed 'config.json')) -eq $userConfig) 'Rollback must not touch config.json.'
    # 5.28.5: never in a development copy - a git folder, or a git worktree where .git is a file.
    [IO.File]::WriteAllText((Join-Path $installed '.git'),'gitdir: C:/somewhere/.git/worktrees/x')
    $verBefore=([IO.File]::ReadAllText((Join-Path $installed 'VERSION'))).Trim()
    $p=Start-Process -FilePath (Join-Path $installed 'YUMRAM.exe') -ArgumentList '--rollback','--no-restart' -PassThru -Wait
    Assert-That ($p.ExitCode -eq 3 -and (([IO.File]::ReadAllText((Join-Path $installed 'VERSION'))).Trim()) -eq $verBefore) ('Rollback refuses a development copy (exit {0}).' -f $p.ExitCode)
    Remove-Item -LiteralPath (Join-Path $installed '.git') -Force
    $lc=[IO.File]::ReadAllText((Join-Path $root 'Launcher\YumramLauncher.cs')); $sc=[IO.File]::ReadAllText((Join-Path $root 'Launcher\YumramSetup.cs'))
    Assert-That (([regex]::Matches($lc,'IsDevCopy\((root|target)\)')).Count -ge 4 -and $sc -match 'File\.Exists\(Path\.Combine\(dir, "\.git"\)\)') 'Apply-update, uninstall and Setup refuse a development copy too.'
    # 5. 5.15.7 real-PC failure: the old YUMRAM's process stayed alive after its window closed; the updater gave up
    #    after 60 s and the user was left with no YUMRAM. Now it ends the lingering process and installs anyway.
    # 5.28.5: the work folder has a random name (YUMRAM-update-<version>-<random>); take the newest.
    # 5.29.3: in the installed YUMRAM's own folder, not in Temp.
    $stagedDir=Get-ChildItem -LiteralPath (Join-Path $installed 'Runtime\Updates') -Directory -Filter 'YUMRAM-update-9.9.9-*' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    $stagedExe=if($stagedDir){ Get-ChildItem -LiteralPath $stagedDir.FullName -Recurse -Filter 'YUMRAM.exe' -ErrorAction SilentlyContinue | Select-Object -First 1 }else{ $null }
    Assert-That ($null -ne $stagedExe) 'The automatic path should have left a staged 9.9.9 update.'
    $staging=$stagedExe.DirectoryName
    $linger=Start-Process powershell.exe -ArgumentList '-NoProfile','-Command','Start-Sleep -Seconds 120' -WindowStyle Hidden -PassThru
    $sw=[Diagnostics.Stopwatch]::StartNew()
    $u=Start-Process -FilePath $stagedExe.FullName -ArgumentList @('--apply-update',('"{0}"' -f $staging),'--target',('"{0}"' -f $installed),'--wait-pid',[string]$linger.Id,'--wait-seconds','3','--no-restart') -WindowStyle Hidden -PassThru -Wait
    Assert-That ($u.ExitCode -eq 0) ('Updater must succeed even when the old process lingers (exit {0}).' -f $u.ExitCode)
    Assert-That ($linger.HasExited) 'The lingering old process must be ended.'
    Assert-That ((([IO.File]::ReadAllText((Join-Path $installed 'VERSION'))).Trim()) -eq '9.9.9') 'Update applied after ending the lingering process.'
    Assert-That ((Get-Content (Join-Path $installed 'YUMRAM.log') -Raw) -match 'still running after 3 s; ending it') 'The updater logs that it ended the old process.'
    Assert-That ($sw.Elapsed.TotalSeconds -lt 30) 'It must not wait a whole minute.'
    $p=Start-Process -FilePath (Join-Path $installed 'YUMRAM.exe') -ArgumentList '--rollback','--no-restart' -PassThru -Wait
    # "Nothing to wait for" (PID 0, or a process it may not open) must not crash the updater.
    $u=Start-Process -FilePath $stagedExe.FullName -ArgumentList @('--apply-update',('"{0}"' -f $staging),'--target',('"{0}"' -f $installed),'--wait-pid','0','--no-restart') -WindowStyle Hidden -PassThru -Wait
    Assert-That ($u.ExitCode -eq 0 -and (([IO.File]::ReadAllText((Join-Path $installed 'VERSION'))).Trim()) -eq '9.9.9') ('PID 0 must just mean "nothing to wait for" (exit {0}).' -f $u.ExitCode)
    $p=Start-Process -FilePath (Join-Path $installed 'YUMRAM.exe') -ArgumentList '--rollback','--no-restart' -PassThru -Wait
    # 5.28.4 (#9): a staged file changed after the check, a file added, or a changed list: nothing is installed.
    foreach($case in 'changed','added','list'){
        $tw=Join-Path $work ('tamper-'+$case); Copy-Item -LiteralPath $staging -Destination $tw -Recurse
        $useSha=$flSha
        switch($case){
            'changed' { Add-Content -LiteralPath (Join-Path $tw 'App\YUMRAM.ps1') -Value '# swapped after the check' }
            'added'   { Set-Content -LiteralPath (Join-Path $tw 'Core\Extra.ps1') -Value 'Write-Host planted' }
            'list'    { $useSha=('0'*64) }
        }
        $u=Start-Process -FilePath (Join-Path $tw 'YUMRAM.exe') -ArgumentList @('--apply-update',('"{0}"' -f $tw),'--target',('"{0}"' -f $installed),'--wait-pid','0','--no-restart','--files',('"{0}"' -f $flPath),'--files-sha256',$useSha) -WindowStyle Hidden -PassThru -Wait
        Assert-That ($u.ExitCode -eq 1 -and (([IO.File]::ReadAllText((Join-Path $installed 'VERSION'))).Trim()) -eq $currentVersion) ('A {0} staged update is refused and nothing changes (exit {1}).' -f $case,$u.ExitCode)
    }
    $lg=Get-Content (Join-Path $installed 'YUMRAM.log') -Raw
    Assert-That ($lg -match 'App\\YUMRAM\.ps1 is not the file that was checked' -and $lg -match 'Core\\Extra\.ps1 was added after the update was checked' -and $lg -match 'list of checked update files was changed') 'Each refusal says what was wrong.'
    # A broken update leaves the installed version untouched and says so (and would start it again without --no-restart).
    $bad=Join-Path $work 'bad-staging'; Copy-Item -LiteralPath $staging -Destination $bad -Recurse; Remove-Item -LiteralPath (Join-Path $bad 'App\YUMRAM.ps1') -Force
    $u=Start-Process -FilePath (Join-Path $bad 'YUMRAM.exe') -ArgumentList @('--apply-update',('"{0}"' -f $bad),'--target',('"{0}"' -f $installed),'--wait-pid','0','--no-restart') -WindowStyle Hidden -PassThru -Wait
    Assert-That ($u.ExitCode -eq 1) 'A broken update must report failure.'
    Assert-That ((([IO.File]::ReadAllText((Join-Path $installed 'VERSION'))).Trim()) -eq $currentVersion) 'A broken update must not change the installed version.'
    Assert-That ((Get-Content (Join-Path $installed 'YUMRAM.log') -Raw) -match 'update not applied') 'A broken update is logged in the installed copy.'
    $app=[IO.File]::ReadAllText((Join-Path $root 'App\YUMRAM.ps1')); Assert-That ($app -match '\[Environment\]::Exit\(0\)') 'YUMRAM must end its process when it closes.'
    # 5.15.8 repository review: the YUMRAM.exe committed in the repo (used when running from a clone or GitHub's
    # "Download ZIP") was still the 5.15.1 launcher. It must contain the current updater.
    $rootExe=Join-Path $root 'YUMRAM.exe'
    if(Test-Path -LiteralPath $rootExe){ $exeBytes=[IO.File]::ReadAllBytes($rootExe); $exeText=[Text.Encoding]::Unicode.GetString($exeBytes)+'|'+[Text.Encoding]::Unicode.GetString($exeBytes,1,$exeBytes.Length-1); Assert-That ($exeText.Contains('still running after') -and $exeText.Contains('update not applied')) 'The repository''s YUMRAM.exe is out of date: run Tools\Build-Launcher.ps1.' }

    Write-Host ('Release 5.10 update test passed ({0} -> 9.9.9 -> {0}; tampered download refused; user data kept).' -f $currentVersion)
}finally{
    # A check that fails midway can leave the stand-in "old YUMRAM" or a test YUMRAM.exe (started from inside the work
    # folder) running, which keeps files open and the folder behind. Only processes started from the work folder are ended.
    if($linger){ try{ if(-not $linger.HasExited){ $linger.Kill() } }catch{} }
    if($work){
        foreach($pr in @(Get-Process -Name 'YUMRAM' -ErrorAction SilentlyContinue)){ try{ $pp=[string]$pr.Path; if($pp -and $pp.StartsWith($work+'\',[StringComparison]::OrdinalIgnoreCase)){ $pr.Kill(); [void]$pr.WaitForExit(5000) } }catch{} }
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
        if(Test-Path -LiteralPath $work){ Start-Sleep -Seconds 1; try{ [IO.Directory]::Delete($work,$true) }catch{} }
    }
    # 5.28.5: the fake 9.9.9 update's work folders in Temp (they showed up in Guard on a real PC). Plain folders only.
    Get-ChildItem -LiteralPath $env:TEMP -Directory -Filter 'YUMRAM-update-9.9.9*' -ErrorAction SilentlyContinue | Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } | ForEach-Object { try{ [IO.Directory]::Delete($_.FullName,$true) }catch{} }
}
