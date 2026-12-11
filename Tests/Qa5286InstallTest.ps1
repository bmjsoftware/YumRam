#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.6 (GitHub #39, QA sweep of installing, updating, going back and removing YUMRAM):
#  - an update backs up program files only, and going back never puts stale user data back (threat-db, the VPN
#    registration, scan-clean.bin...); the launcher and Setup use the same program-file list;
#  - going back notes the version gone back from, so the automatic update leaves it alone (also after going back twice),
#    and an install that worked is not counted as a failed attempt;
#  - the uninstaller and the rollback find a running YUMRAM by its command line (also an administrator or tray-hidden one,
#    and the no-prompt admin-only copy) and ask it to close; the uninstaller removes the right-click entries, the
#    "(prepared by YUMRAM)" game shortcuts and the leftover files;
#  - the damaged-settings notice survives the restart as administrator; the no-prompt copy checks the real YUMRAM folder
#    for OneDrive; Setup refuses a OneDrive or linked folder on a first install too.
# Nothing here closes or signals a running YUMRAM, and nothing outside a temporary folder is changed.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
function Read-Text([string]$Path){ return ([IO.File]::ReadAllText($Path)).Trim() }
$t=Join-Path $env:TEMP ('yum-qa5286-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $t | Out-Null
$oldConfigDir=$script:Yum.ConfigDirectory; $oldInstallRoot=$script:Yum['InstallRoot']; $oldRoot=$script:Root
$oldOneDrive=$env:OneDrive; $standIn=$null
$up=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Updates.ps1')); $ln=[IO.File]::ReadAllText((Join-Path $repoRoot 'Launcher\YumramLauncher.cs')); $sc=[IO.File]::ReadAllText((Join-Path $repoRoot 'Launcher\YumramSetup.cs'))
try{
    $csc=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    if(-not (Test-Path -LiteralPath $csc)){ $csc=Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
    # The launcher's code, compiled with the framework C# compiler Tools\Build-Launcher.ps1 uses - as a library that is
    # only loaded and called here: a freshly built, unsigned YUMRAM.exe started from Temp is stopped by antivirus, and
    # Windows then shows an error box. Nothing in this test starts a built program.
    $lib=Join-Path $t 'launcher.dll'
    $o=& $csc /nologo /target:library ('/out:'+$lib) /reference:System.Windows.Forms.dll /reference:System.Management.dll /reference:System.IO.Compression.dll (Join-Path $repoRoot 'Launcher\YumramLauncher.cs') (Join-Path $repoRoot 'Launcher\SafeZip.cs') 2>&1
    Assert-That ($LASTEXITCODE -eq 0) ('The launcher compiles with the framework C# compiler: '+(($o | Out-String).Trim()))
    $asm=[Reflection.Assembly]::Load([IO.File]::ReadAllBytes($lib)); $L=$asm.GetType('YumramLauncher'); $nps=[Reflection.BindingFlags]'NonPublic,Public,Static'
    $call={ param($name,[object[]]$a) try{ return $L.GetMethod($name,$nps).Invoke($null,$a) }catch [Reflection.TargetInvocationException]{ throw $_.Exception.InnerException } }

    # 1. Update and rollback: program files only; user data is neither backed up nor put back.
    $inst=Join-Path $t 'installed'; $stage=Join-Path $t 'staging'
    foreach($d in "$inst\App","$inst\Core","$inst\threat-db","$inst\diagnostics","$inst\uninstall-backups","$stage\App","$stage\Core"){ New-Item -ItemType Directory $d -Force | Out-Null }
    [IO.File]::WriteAllText("$inst\YUMRAM.exe",'old exe'); [IO.File]::WriteAllText("$stage\YUMRAM.exe",'new exe')
    [IO.File]::WriteAllText("$inst\VERSION","9.9.8`r`n"); [IO.File]::WriteAllText("$inst\App\YUMRAM.ps1",'# old'); [IO.File]::WriteAllText("$inst\Core\A.ps1",'# old A')
    [IO.File]::WriteAllText("$stage\VERSION","9.9.9`r`n"); [IO.File]::WriteAllText("$stage\App\YUMRAM.ps1",'# new'); [IO.File]::WriteAllText("$stage\Core\A.ps1",'# new A')
    $data=[ordered]@{ 'threat-db\db.yar'='db'; 'diagnostics\d.txt'='diag'; 'uninstall-backups\b.reg'='reg'; 'warp-device.dat'='vpn'; 'scan-clean.bin'='clean'; 'uninstall-history.txt'='hist'; 'config.json'='{"mine":1}'; 'icon-blue.ico'='ico'; 'delayed-start.json.bak'='bak' }
    foreach($k in $data.Keys){ [IO.File]::WriteAllText((Join-Path $inst $k),$data[$k]) }
    [IO.File]::WriteAllText("$inst\update-attempts.json",'{"Version":"9.9.9","Count":1}'); [IO.File]::WriteAllText("$inst\update-rollback.json",'{"From":"9.9.9","To":"9.9.8"}')
    $rc=& $call 'ApplyUpdate' @([string[]]@('--apply-update',$stage,'--target',$inst,'--wait-pid','0','--no-restart'),[string]$inst)
    Assert-That ($rc -eq 0 -and (Read-Text "$inst\VERSION") -eq '9.9.9' -and (Read-Text "$inst\Core\A.ps1") -eq '# new A' -and (Read-Text "$inst\YUMRAM.exe") -eq 'new exe') ('The update is applied (exit {0}).' -f $rc)
    Assert-That ((Read-Text "$inst\.previous\VERSION") -eq '9.9.8' -and (Read-Text "$inst\.previous\App\YUMRAM.ps1") -eq '# old' -and (Test-Path -LiteralPath "$inst\.previous\YUMRAM.exe")) 'The previous program files are kept in .previous.'
    foreach($k in $data.Keys){
        Assert-That (-not (Test-Path -LiteralPath (Join-Path "$inst\.previous" $k))) ('User data is not copied into .previous: {0}' -f $k)
        Assert-That ((Read-Text (Join-Path $inst $k)) -eq $data[$k]) ('User data survives the update: {0}' -f $k)
    }
    Assert-That (-not (Test-Path -LiteralPath "$inst\update-attempts.json") -and -not (Test-Path -LiteralPath "$inst\update-rollback.json")) 'A successful install is not a failed attempt and ends "went back from".'
    # The user's data changes after the update; .previous holds stale data from an older backup (as 5.28.5 made them).
    [IO.File]::WriteAllText("$inst\threat-db\db.yar",'newer db'); [IO.File]::WriteAllText("$inst\update-attempts.json",'{"Version":"9.9.9","Count":1}')
    New-Item -ItemType Directory "$inst\.previous\threat-db" -Force | Out-Null
    [IO.File]::WriteAllText("$inst\.previous\threat-db\db.yar",'stale'); [IO.File]::WriteAllText("$inst\.previous\warp-device.dat",'stale'); [IO.File]::WriteAllText("$inst\.previous\uninstall-history.txt",'stale')
    $rc=& $call 'Rollback' @([string]$inst,$false)   # --rollback --no-restart (no window, no message)
    Assert-That ($rc -eq 0 -and (Read-Text "$inst\VERSION") -eq '9.9.8' -and (Read-Text "$inst\Core\A.ps1") -eq '# old A') ('Rollback puts the previous version back (exit {0}).' -f $rc)
    Assert-That ((Read-Text "$inst\threat-db\db.yar") -eq 'newer db' -and (Read-Text "$inst\warp-device.dat") -eq 'vpn' -and (Read-Text "$inst\uninstall-history.txt") -eq 'hist') 'Rollback never puts stale user data back.'
    $note=Get-Content -LiteralPath "$inst\update-rollback.json" -Raw | ConvertFrom-Json
    Assert-That ([string]$note.From -eq '9.9.9' -and [string]$note.To -eq '9.9.8') ('Rollback notes the version gone back from: {0}' -f (Read-Text "$inst\update-rollback.json"))
    Assert-That (-not (Test-Path -LiteralPath "$inst\update-attempts.json")) 'Rollback starts the attempt count afresh.'
    $rc=& $call 'Rollback' @([string]$inst,$false)
    $note=Get-Content -LiteralPath "$inst\update-rollback.json" -Raw | ConvertFrom-Json
    Assert-That ($rc -eq 0 -and [string]$note.From -eq '9.9.9') 'Going back twice still notes the newest version gone back from.'
    Assert-That ((Get-Content -LiteralPath "$inst\YUMRAM.log" -Raw) -match 'rolled back to the previous version \(9\.9\.9 -> 9\.9\.8\)') 'The rollback is logged with both versions.'

    # 2. The automatic update leaves the version gone back from alone; Install and restart still installs it.
    $script:Yum.ConfigDirectory=$inst
    $cur=[string]$script:Yum.Config['Version']
    Assert-That ((Get-YumUpdateInstallBlock -Version '9.9.9' -Root $inst) -match 'went back from version 9\.9\.9') 'The version gone back from is not installed automatically.'
    Assert-That ((Get-YumUpdateInstallBlock -Version '9.9.10' -Root $inst) -eq '') 'A newer version is installed automatically again.'
    Assert-That ((Get-YumUpdateInstallBlock -Version '9.9.9' -Root $inst) -notmatch 'OneDrive') 'The Install and restart button is not blocked by it (it only refuses OneDrive).'
    [IO.File]::WriteAllText("$inst\update-rollback.json",'{"From":"1.0.0","To":"0.9.0"}')
    Assert-That ($null -eq (Get-YumUpdateRollback) -and -not (Test-Path -LiteralPath "$inst\update-rollback.json")) ('Once YUMRAM runs that version or newer ({0}), the note goes.' -f $cur)
    [IO.File]::WriteAllText("$inst\update-attempts.json",'{"Version":"1.0.0","Count":2}')
    Assert-That ($null -eq (Get-YumUpdateAttempts) -and -not (Test-Path -LiteralPath "$inst\update-attempts.json")) 'An install that landed is not counted as a failed attempt.'
    Add-YumUpdateAttempt -Version '9.9.9'; Add-YumUpdateAttempt -Version '9.9.9'
    Assert-That ((Get-YumUpdateInstallBlock -Version '9.9.9' -Root $inst) -match 'did not work twice') 'Two real failures of a newer version still stop it.'
    # An updater stopped by antivirus at start: YUMRAM stays open, says so, and that version is not retried in a loop.
    Assert-That ((Get-YumUpdaterStartProblem -HasExited $false -ExitCode 0) -eq '') 'A running updater is fine.'
    Assert-That ((Get-YumUpdaterStartProblem -HasExited $true -ExitCode -2146232576) -match '^Windows security stopped the YUMRAM updater before it could start\. YUMRAM is still the old version and keeps working') 'Windows'' "could not be started" is explained in plain words.'
    Assert-That ((Get-YumUpdaterStartProblem -HasExited $true -ExitCode 1) -match 'stopped before it could install' -and (Get-YumUpdaterStartProblem -HasExited $true -ExitCode 0) -ne '') 'Any early stop counts.'
    Assert-That ((Get-YumUpdaterStartProblem -HasExited $true -Refused) -match '^Windows security') 'A start Windows refused counts too.'
    $stg2=Join-Path $t 'stg2'; New-Item -ItemType Directory $stg2 | Out-Null; [IO.File]::WriteAllText("$stg2\VERSION","9.9.11`r`n")
    $script:Yum['UpdateStaged']=$stg2; $script:Yum['UpdateInstallNow']=$true
    Register-YumUpdaterFailure -Staging $stg2 -Message (Get-YumUpdaterStartProblem -HasExited $true -ExitCode -2146232576)
    Assert-That ((Get-YumUpdateInstallBlock -Version '9.9.11' -Root $inst) -match 'Windows security stopped its updater') 'That version counts as failed at once, with the reason.'
    Assert-That (-not [string]$script:Yum['UpdateStaged'] -and -not [bool]$script:Yum['UpdateInstallNow']) 'The stopped update is not tried again right away.'
    Add-YumUpdateAttempt -Version '9.9.11'
    Assert-That ((Get-YumUpdateInstallBlock -Version '9.9.11' -Root $inst) -match 'Windows security stopped its updater') 'The reason is kept when the attempt is counted again.'
    $ia=[regex]::Match($up,'function Invoke-YumApplyStagedUpdate \{[\s\S]*?\n\}').Value
    Assert-That ($ia -match 'Start-Process -FilePath \$exe [^\r\n]*-PassThru' -and $ia -match "'--started-signal'" -and $ia -match 'Get-YumUpdaterStartProblem' -and $ia -match 'throw \$problem' -and $ia -match 'WaitMs') 'The updater''s start is checked before YUMRAM closes; a failed start throws.'
    Assert-That ($ln -match 'SignalStarted\(args\);[^\r\n]*\r?\n\s+// 5\.15\.7' -or $ln.IndexOf('SignalStarted(args)') -lt $ln.IndexOf('return ApplyUpdate(args, exeDir)')) 'The updater signals as soon as it runs.'
    $mwText=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1'))
    Assert-That ($mwText -match 'Invoke-YumApplyStagedUpdate[^\r\n]*\r?\n\s*Exit-YumApp') 'YUMRAM closes for an update only after the updater was confirmed (a throw skips Exit-YumApp).'
    Assert-That ((Get-YumRollbackVersion -Root $inst) -eq '9.9.8') 'The version "Go back" would put back is known.'
    Assert-That ((Get-YumRollbackVersion -Root (Join-Path $t 'none')) -eq '') 'No previous version: nothing to go back to.'
    Assert-That ($up -match 'function Invoke-YumRollback' -and $up -match "-ArgumentList '--rollback'") 'A button can start the rollback (Invoke-YumRollback).'

    # 3. NoPrompt: the OneDrive check looks at the user's YUMRAM folder, not the admin-only copy that runs.
    New-Item -ItemType Directory "$t\real\YUMRAM" -Force | Out-Null
    cmd /c mklink /J "$t\link" "$t\real" | Out-Null
    $script:Yum['InstallRoot']="$t\link\YUMRAM"
    Assert-That ((Get-YumUpdateInstallBlock -Version '9.9.10') -match 'OneDrive or linked') 'Without -Root the real YUMRAM folder (Get-YumInstallRoot) is checked.'
    $script:Yum['InstallRoot']=$oldInstallRoot

    # 4. Finding a running YUMRAM by its command line (read only: nothing is signalled or ended here).
    $runs={ param($cl,$root) [bool]$L.GetMethod('RunsYumram',$nps).Invoke($null,[object[]]@($cl,$root)) }
    $instFull=[IO.Path]::GetFullPath($inst).TrimEnd('\')
    $prot=Join-Path $t 'prot'; New-Item -ItemType Directory "$prot\App" -Force | Out-Null; [IO.File]::WriteAllText("$prot\install-root.txt",$instFull)
    $psx='"C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe"'
    Assert-That (& $runs ('{0} -NoLogo -NoProfile -File "{1}\App\YUMRAM.ps1"' -f $psx,$instFull) $instFull) 'This folder''s YUMRAM is recognised.'
    Assert-That (& $runs ('{0} -File "{1}\App\YUMRAM.ps1"' -f $psx,$prot) $instFull) 'The no-prompt admin-only copy naming this folder is recognised.'
    Assert-That (-not (& $runs ('{0} -File "{1}\App\YUMRAM.ps1"' -f $psx,"$t\other") $instFull)) 'Another YUMRAM folder is not.'
    Assert-That (-not (& $runs ('{0} -File "{1}\App\YUMRAM.ps1x"' -f $psx,$instFull) $instFull)) 'Only App\YUMRAM.ps1 itself counts.'
    Assert-That (-not (& $runs ('{0} -EncodedCommand AAAA' -f $psx) $instFull)) 'Other PowerShell windows are not YUMRAM.'
    [IO.File]::WriteAllText("$inst\App\YUMRAM.ps1",'Start-Sleep -Seconds 90')
    $standIn=Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList @('-NoProfile','-NonInteractive','-WindowStyle','Hidden','-File',('"{0}\App\YUMRAM.ps1"' -f $instFull)) -WindowStyle Hidden -PassThru
    $found=@(); $until=(Get-Date).AddSeconds(15)
    while((Get-Date) -lt $until){ $found=@($L.GetMethod('FindRunningYumram',$nps).Invoke($null,[object[]]@($instFull))); if($found -contains $standIn.Id){ break }; Start-Sleep -Milliseconds 300 }
    Assert-That ($found -contains $standIn.Id) ('The running YUMRAM of this folder is found by its command line (PID {0}; found {1}).' -f $standIn.Id,($found -join ','))
    Assert-That (@($L.GetMethod('FindRunningYumram',$nps).Invoke($null,[object[]]@([string]"$t\other"))).Count -eq 0) 'Nothing is found for another folder.'
    $standIn.Kill(); [void]$standIn.WaitForExit(10000); $standIn=$null
    Assert-That ($ln -match 'NtQueryInformationProcess\(h, 60' -and $ln -match 'OpenProcess\(0x1000') 'The command line of an administrator YUMRAM is read with the query a normal program may make.'
    Assert-That ($ln -match 'EventWaitHandle\.OpenExisting\(QuitSignal' -and $ln -match 'p\.Kill\(\)' -and $ln -match '"taskkill\.exe"\), a\.ToString\(\)\) \{ Verb = "runas"') 'It is asked to close first, then ended (one Windows prompt for an administrator YUMRAM).'
    $qs=[regex]::Match($ln,'const string QuitSignal = @"([^"]+)"').Groups[1].Value
    Assert-That ($qs -eq 'Local\YUMRAM-V5-Quit' -and $up -match [regex]::Escape("'"+$qs+"'")) 'The launcher and YUMRAM use the same close signal.'
    $app=[IO.File]::ReadAllText((Join-Path $repoRoot 'App\YUMRAM.ps1'))
    Assert-That ($app -match 'New-YumQuitSignal' -and $app -match 'Receive-YumQuitSignal' -and $app -match 'DispatcherTimer' -and $app.IndexOf('New-YumQuitSignal') -lt $app.IndexOf('Start-YumRamApplication }')) 'The running YUMRAM listens for it on the window''s thread.'
    $un=[regex]::Match($ln,'static int Uninstall\([\s\S]*?\n    \}').Value; $rb=[regex]::Match($ln,'static int Rollback\([\s\S]*?\n    \}').Value
    Assert-That ($un -match 'CloseRunningYumram\(rootFull, true\)' -and $un -notmatch 'MainWindowTitle|CloseMainWindow' -and $un.IndexOf('CloseRunningYumram') -lt $un.IndexOf('RestoreDelayedApps')) 'The uninstaller closes YUMRAM before removing anything.'
    Assert-That ($rb -match 'CloseRunningYumram\(rootFull, true\)' -and $rb -notmatch 'MainWindowTitle' -and $rb.IndexOf('CloseRunningYumram') -lt $rb.IndexOf('CopyProgramFiles')) 'The rollback closes YUMRAM before copying.'
    # Receive-YumQuitSignal: only the YUMRAM holding the "already running" lock answers (a private event, not the real one).
    $ev=New-Object Threading.EventWaitHandle($false,[Threading.EventResetMode]::AutoReset)
    $script:exitAsked=0; function Exit-YumApp { $script:exitAsked++ }
    $script:Yum.SingleInstanceOwned=$false; [void]$ev.Set()
    Assert-That (-not (Receive-YumQuitSignal -Signal $ev) -and $script:exitAsked -eq 0) 'A start that does not hold the lock ignores the signal.'
    $script:Yum.SingleInstanceOwned=$true
    Assert-That ((Receive-YumQuitSignal -Signal $ev) -and $script:exitAsked -eq 1) 'The running YUMRAM closes normally (Exit-YumApp) when asked.'
    Assert-That (-not (Receive-YumQuitSignal -Signal $ev) -and $script:exitAsked -eq 1) 'Once only.'
    $script:Yum.SingleInstanceOwned=$false; $ev.Dispose()

    # 5. Uninstall: right-click entries, game shortcuts (read from the code that writes them), leftovers.
    $keys=@(foreach($f in 'UI\SecurityPage.ps1','Core\Shredder.ps1'){ $m=[regex]::Match([IO.File]::ReadAllText((Join-Path $repoRoot $f)),'\$script:Yum(Scan|Shred)MenuKeys=@\(([^)]*)\)'); Assert-That $m.Success "Menu keys found in $f"; [regex]::Matches($m.Groups[2].Value,"'([^']+)'") | ForEach-Object { $_.Groups[1].Value } })
    $lkeys=@($L.GetField('MenuKeys',$nps).GetValue($null))
    Assert-That ($keys.Count -ge 5 -and @($keys | Where-Object { $lkeys -notcontains $_ }).Count -eq 0) ('The uninstaller knows every right-click entry YUMRAM writes: {0}' -f ($keys -join ', '))
    Assert-That ($un -match 'RemoveMenuEntries\(exePath\)' -and $ln -match 'cmd\.IndexOf\(exePath') 'They are removed - only the ones that start this YUMRAM.exe.'
    $gl=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\GameLaunch.ps1'))
    $suffix=[string]$L.GetField('GameShortcutSuffix',$nps).GetValue($null)
    Assert-That ($gl -match [regex]::Escape("'{0}"+$suffix+"'") -and $gl -match "GetFolderPath\('Desktop'\)" -and $ln -match 'SpecialFolder\.Desktop\)' -and $ln -match 'PointsInto\(ShortcutTarget\(lnk\), rootFull\)') 'The "(prepared by YUMRAM)" desktop shortcuts are removed: that name, that folder, this YUMRAM only.'
    Assert-That ($un -match 'RemoveGameShortcuts\(rootFull\)') 'Uninstall removes them.'

    # 6. Setup: the same program-file list as the launcher; no OneDrive or linked folder, also on a first install.
    $list={ param($src,$name) @([regex]::Matches([regex]::Match($src,'static readonly string\[\] '+$name+' = \{([^}]*)\}').Groups[1].Value,'"([^"]*)"') | ForEach-Object { $_.Groups[1].Value }) -join '|' }
    foreach($n in 'ProgramDirs','ProgramRootExtensions'){ Assert-That ((& $list $ln $n) -and (& $list $ln $n) -eq (& $list $sc $n)) ('Launcher and Setup agree on {0}: {1}' -f $n,(& $list $ln $n)) }
    $payload=Join-Path $t 'payload'; New-Item -ItemType Directory "$payload\App" -Force | Out-Null
    [IO.File]::WriteAllText("$payload\VERSION","9.9.9`r`n"); [IO.File]::WriteAllText("$payload\YUMRAM.exe",'stand-in'); [IO.File]::WriteAllText("$payload\App\YUMRAM.ps1",'# stand-in')
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $pz=Join-Path $t 'payload.zip'; [IO.Compression.ZipFile]::CreateFromDirectory($payload,$pz)
    $setup=Join-Path $t 'setup.dll'   # loaded and called, never started (see above)
    $refs=@('System.Windows.Forms.dll','System.Drawing.dll','System.IO.Compression.dll','System.IO.Compression.FileSystem.dll','Microsoft.CSharp.dll','System.Core.dll') | ForEach-Object { '/reference:'+$_ }
    $o=& $csc /nologo /target:library ('/out:'+$setup) ('/resource:'+$pz+',YUMRAM.zip') @refs (Join-Path $repoRoot 'Launcher\YumramSetup.cs') (Join-Path $repoRoot 'Launcher\SafeZip.cs') 2>&1
    Assert-That ($LASTEXITCODE -eq 0) ('Setup compiles: '+(($o | Out-String).Trim()))
    $S=[Reflection.Assembly]::Load([IO.File]::ReadAllBytes($setup)).GetType('YumramSetup')
    foreach($rel in 'App\YUMRAM.ps1','Core\X.ps1','Launcher\SafeZip.cs','VERSION','LICENSE','README.md','YUMRAM.exe','threat-db\db.yar','diagnostics\d.txt','uninstall-backups\b.reg','warp-device.dat','scan-clean.bin','uninstall-history.txt','config.json','YUMRAM.log','x.tmp','icon-blue.ico','YUMRAM.exe.old','.previous\VERSION','Runtime\TypeCache\a.dll'){
        $a=[bool]$L.GetMethod('IsProgramFile',$nps).Invoke($null,[object[]]@($rel)); $b=[bool]$S.GetMethod('IsProgramFile',$nps).Invoke($null,[object[]]@($rel))
        $want=($rel -match '^(App|Core|Launcher)\\' -or $rel -in 'VERSION','LICENSE','README.md','YUMRAM.exe')
        Assert-That ($a -eq $want -and $b -eq $want) ('{0} is {1}a program file for the launcher and Setup alike.' -f $rel,$(if($want){''}else{'not '}))
    }
    $problem={ param($d) [string]$S.GetMethod('InstallFolderProblem',$nps).Invoke($null,[object[]]@($d)) }
    Assert-That ((& $problem "$t\fresh\YUMRAM") -eq '') 'A plain new folder is fine.'
    Assert-That ((& $problem "$t\link\new\YUMRAM") -match 'OneDrive or behind a link') 'A new folder inside a link is refused (its parents are checked too).'
    $env:OneDrive="$t\od"
    Assert-That ((& $problem "$t\od\Desktop\YUMRAM") -match 'cannot go in OneDrive') 'A folder in OneDrive is refused even before it exists.'
    # Setup's install step itself (no shortcuts, no Settings > Apps entry), as a silent install runs it.
    $install={ param($d) try{ [void]$S.GetMethod('Install',$nps).Invoke($null,[object[]]@([string]$d,$false,$false,$false)); return '' }catch{ $e=$_.Exception; while($e.InnerException){ $e=$e.InnerException }; return $e.Message } }
    $err=& $install "$t\od\YUMRAM"
    Assert-That ($err -match 'cannot go in OneDrive' -and -not (Test-Path -LiteralPath "$t\od")) ('Setup into OneDrive refuses and creates nothing: {0}' -f $err)
    $env:OneDrive=$oldOneDrive
    $err=& $install "$t\link\new\YUMRAM"
    Assert-That ($err -match 'behind a link' -and -not (Test-Path -LiteralPath "$t\real\new")) ('Setup behind a link refuses and creates nothing: {0}' -f $err)
    $err=& $install "$t\fresh\YUMRAM"
    Assert-That (-not $err -and (Read-Text "$t\fresh\YUMRAM\VERSION") -eq '9.9.9') ('A plain folder installs: {0}' -f $err)
    [IO.File]::WriteAllText("$t\fresh\YUMRAM\warp-device.dat",'vpn'); New-Item -ItemType Directory "$t\fresh\YUMRAM\threat-db" | Out-Null; [IO.File]::WriteAllText("$t\fresh\YUMRAM\threat-db\db.yar",'db')
    $err=& $install "$t\fresh\YUMRAM"
    Assert-That (-not $err -and (Test-Path -LiteralPath "$t\fresh\YUMRAM\.previous\App\YUMRAM.ps1")) ('An upgrade keeps the previous program files: {0}' -f $err)
    Assert-That (-not (Test-Path -LiteralPath "$t\fresh\YUMRAM\.previous\warp-device.dat") -and -not (Test-Path -LiteralPath "$t\fresh\YUMRAM\.previous\threat-db") -and (Read-Text "$t\fresh\YUMRAM\warp-device.dat") -eq 'vpn') 'Setup''s backup holds no user data either, and the data stays.'

    # 7. The damaged-settings notice survives the restart as administrator and goes once the window showed it.
    $bad=Join-Path $t 'bad'; New-Item -ItemType Directory "$bad\Config" -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $repoRoot 'Config\default-config.json') -Destination "$bad\Config\default-config.json"; Copy-Item -LiteralPath (Join-Path $repoRoot 'VERSION') -Destination "$bad\VERSION"
    Set-Content -LiteralPath "$bad\config.json" -Value '{ "MinimumAvailableGB": 7.5, "Mode": ' -Encoding UTF8
    $script:Root=$bad; $script:Yum=$null
    Initialize-YumConfig   # the first start (not administrator) finds the damage, then starts again as administrator
    $notice=[string]$script:Yum['ConfigResetNotice']
    Assert-That ($notice -match 'damaged' -and (Test-Path -LiteralPath "$bad\config-reset-notice.txt")) 'The notice is kept in a small file for the next start.'
    $script:Yum=$null
    Initialize-YumConfig   # the administrator start
    Assert-That ([string]$script:Yum['ConfigResetNotice'] -eq $notice) 'The administrator start shows the same notice.'
    Clear-YumShownConfigResetNotice
    Assert-That (Test-Path -LiteralPath "$bad\config-reset-notice.txt") 'It stays while the notice has not been shown.'
    $script:Yum.SingleInstanceOwned=$true; $script:Yum['ConfigResetNotice']=''   # the window showed it
    Clear-YumShownConfigResetNotice
    Assert-That (-not (Test-Path -LiteralPath "$bad\config-reset-notice.txt")) 'Once shown, the kept notice is removed.'
    $script:Yum.SingleInstanceOwned=$false
    $script:Yum=$null
    Initialize-YumConfig
    Assert-That (-not [string]$script:Yum['ConfigResetNotice']) 'It is shown only once.'
    # Rollback is reachable without the command line: About has a "Go back" button that asks first.
    $ab=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\About.xaml')); $dl=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Dialogs.ps1'))
    Assert-That ($ab -match 'x:Name="Rollback"' -and $dl -match "FindName\('Rollback'\)" -and $dl -match 'Invoke-YumRollback' -and $dl -match 'OKCancel') 'About offers "Go back to the previous version" and asks first.'
    $mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1'))
    Assert-That ($mw -match 'went back from' -and $mw -match 'Install and restart" when you want it again') 'After going back, the update line says to press Install and restart.'
    Write-Host 'Qa5286InstallTest passed.'
}finally{
    $env:OneDrive=$oldOneDrive
    if($standIn){ try{ if(-not $standIn.HasExited){ $standIn.Kill() } }catch{} }
    try{ $script:Root=$oldRoot }catch{}
    try{ if($null -ne $script:Yum){ $script:Yum.ConfigDirectory=$oldConfigDir; $script:Yum['InstallRoot']=$oldInstallRoot } }catch{}
    try{ if(Test-Path -LiteralPath "$t\link"){ cmd /c rmdir "$t\link" 2>$null } }catch{}
    # Test launchers started from the temporary folder (none should still run).
    foreach($pr in @(Get-Process -Name 'YUMRAM' -ErrorAction SilentlyContinue)){ try{ $pp=[string]$pr.Path; if($pp -and $pp.StartsWith($t+'\',[StringComparison]::OrdinalIgnoreCase)){ $pr.Kill(); [void]$pr.WaitForExit(5000) } }catch{} }
    Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction SilentlyContinue
    if(Test-Path -LiteralPath $t){ try{ [IO.Directory]::Delete($t,$true) }catch{} }
}
