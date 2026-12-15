#requires -Version 5.1
# G10 (CEO, 2026-12-15): with "Start without asking" on, YUMRAM 5.29.0 updating ITSELF to the candidate (5.29.1) asks
# Windows NO "Yes" - the update refreshes the admin-only copy itself, so the next start still goes through the task.
#   1  the published 5.29.0 (built from the v5.29.0 tag) is installed with its setup /S
#   2  5.29.0's own Settings code sets up Start without asking (task \YUMRAM + admin-only copy in Program Files)
#   3  the admin-only copy's OWN 5.29.0 code (as the administrator YUMRAM the task starts: its folder, its Temp)
#      offers the candidate from a local feed and installs it with its real Install-YumUpdate -> the new YUMRAM.exe
#      --apply-update (no restart)
#   4  afterwards: install and copy are the candidate, equal file by file, program-files.sha256 matches, the task still
#      starts the copy - and the user's YUMRAM (the new code) finds nothing to ask Windows about: no prompt
#   5  control: the copy one program file behind the install - now it WOULD ask (so this check can see the difference)
# Not like a real PC (also in the job summary): the runner is already administrator (no UAC question exists here); the
# signed update manifest is stood in by the feed's own SHA-256 (signing keys never go to CI). The download, unpacking,
# file list, copy refresh and the updater itself are YUMRAM's real code.
param([Parameter(Mandatory)][string]$SetupBase,[Parameter(Mandatory)][string]$NewZip,[Parameter(Mandatory)][string]$Out,
      [int]$WaitSec=180,[switch]$AllowOutsideCi)
$ErrorActionPreference='Stop'
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$fails=0; $lines=New-Object System.Collections.Generic.List[string]
function Say([string]$t){ $s=('{0:HH:mm:ss} {1}' -f (Get-Date),$t); $lines.Add($s); Write-Host $s }
function Check([bool]$ok,[string]$what,[string]$detail=''){ if(-not $ok){ $script:fails++ }; Say ('{0} {1}{2}' -f $(if($ok){'PASS'}else{'FAIL'}),$what,$(if($detail){' - '+$detail}else{''})) }

# ---- a throwaway runner only, never next to a running YUMRAM
if(-not $env:GITHUB_ACTIONS -and -not $AllowOutsideCi){ throw 'Runs only on a GitHub Actions runner (it creates the real no-prompt task and updates an installed YUMRAM).' }
$m=$null; if([Threading.Mutex]::TryOpenExisting('Local\YUMRAM-V5-SingleInstance',[ref]$m)){ $m.Dispose(); throw 'A YUMRAM is running here - not starting another.' }
if(@(Get-CimInstance Win32_Process -Filter "Name='YUMRAM.exe'").Count){ throw 'A YUMRAM.exe is running here - not starting another.' }
$admin=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if(-not $admin){ throw 'This PowerShell is not administrator: the no-prompt setup cannot be made here.' }
$existing=$null; try{ $existing=Get-ScheduledTask -TaskName 'YUMRAM' -TaskPath '\' -ErrorAction Stop }catch{}
if($existing){ throw 'A \YUMRAM task already exists here - this is not a clean runner (run this before or instead of NoPromptRefresh).' }

$ps=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$prot=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) ("BMJ Software\YUMRAM NoPrompt\$sid")
$dir=Join-Path $env:LOCALAPPDATA 'YumCiSelfUpdate\YUMRAM'
$newVer=$(if([IO.Path]::GetFileName($NewZip) -match '^YUMRAM-(.+)\.zip$'){ $Matches[1] }else{ throw "not a release zip name: $NewZip" })

function Get-Ver([string]$d){ $v=Join-Path $d 'VERSION'; if(Test-Path -LiteralPath $v){ ([IO.File]::ReadAllText($v)).Trim() }else{ '(none)' } }
function Stop-Yum{
    foreach($x in @(Get-CimInstance Win32_Process | Where-Object { [string]$_.Name -eq 'YUMRAM.exe' -or ([string]$_.CommandLine).IndexOf($dir,[StringComparison]::OrdinalIgnoreCase) -ge 0 -or ([string]$_.CommandLine).IndexOf($prot,[StringComparison]::OrdinalIgnoreCase) -ge 0 })){ if($x.ProcessId -ne $PID){ try{ Stop-Process -Id $x.ProcessId -Force }catch{} } }
}
function Get-ProgramSet([string]$root){
    # The program-file set of the admin-only copy (Core\Elevation.ps1 $script:YumProgramDirs / YumProgramFiles), read
    # from the INSTALLED code and hashed here, not by YUMRAM.
    $el=[IO.File]::ReadAllText((Join-Path $dir 'Core\Elevation.ps1'))
    $dirs=@([regex]::Matches([regex]::Match($el,'\$script:YumProgramDirs=@\(([^)]*)\)').Groups[1].Value,"'([^']+)'") | ForEach-Object { $_.Groups[1].Value })
    $files=@([regex]::Matches([regex]::Match($el,'\$script:YumProgramFiles=@\(([^)]*)\)').Groups[1].Value,"'([^']+)'") | ForEach-Object { $_.Groups[1].Value })
    if($dirs.Count -lt 4 -or $files.Count -lt 1){ throw 'could not read the program-file set from Core\Elevation.ps1' }
    $h=@{}; $sha=[Security.Cryptography.SHA256]::Create()
    try{
        foreach($d in $dirs){ $p=Join-Path $root $d; if(Test-Path -LiteralPath $p){ foreach($f in [IO.Directory]::GetFiles($p,'*',[IO.SearchOption]::AllDirectories)){ $h[$f.Substring($root.Length+1).ToLowerInvariant()]=[BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($f))).Replace('-','').ToLowerInvariant() } } }
        foreach($f in $files){ $p=Join-Path $root $f; if(Test-Path -LiteralPath $p){ $h[$f.ToLowerInvariant()]=[BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($p))).Replace('-','').ToLowerInvariant() } }
    }finally{ $sha.Dispose() }
    return $h
}

# Helper 1 (the user's YUMRAM, its installed code): set up NoPrompt exactly as Settings does, or ask its decisions.
$npHelper=Join-Path $Out 'g10-np-helper.ps1'
[IO.File]::WriteAllText($npHelper,@'
param([string]$App,[string]$Action,[string]$Json)
$ErrorActionPreference='Stop'
$r=[ordered]@{Error=''}
try{
    . (Join-Path $App 'App\Bootstrap.ps1'); Initialize-YumConfig
    if($Action -eq 'setnoprompt'){ $x=Set-YumElevationChoice -Mode NoPrompt -StartWithWindows $false; $r.Success=[bool]$x.Success; $r.Message=[string]$x.Message }
    $r.Mode=Get-YumElevationMode
    $r.NoPromptProblem=[string](Get-YumNoPromptProblem)
    $r.TaskProblem=[string](Get-YumElevatedTaskProblem)
    $r.CopyProblem=[string](Get-YumProtectedCopyProblem)
}catch{ $r.Error=$_.Exception.Message }
[IO.File]::WriteAllText($Json,(ConvertTo-Json -InputObject ([pscustomobject]$r)),(New-Object Text.UTF8Encoding $false))
'@,(New-Object Text.UTF8Encoding $true))
function Invoke-NpHelper([string]$action,[string]$tag){
    $j=Join-Path $Out ("g10-$tag.json"); if(Test-Path -LiteralPath $j){ Remove-Item -LiteralPath $j }
    $p=Start-Process -FilePath $ps -ArgumentList @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-WindowStyle','Hidden','-File',('"{0}"' -f $npHelper),'-App',('"{0}"' -f $dir),'-Action',$action,'-Json',('"{0}"' -f $j)) -PassThru -Wait -WindowStyle Hidden
    if(-not (Test-Path -LiteralPath $j)){ throw "$tag helper wrote nothing (exit $($p.ExitCode))" }
    $o=[IO.File]::ReadAllText($j) | ConvertFrom-Json
    Say ("{0} the user's YUMRAM ({1}): mode {2}; no-prompt problem '{3}'; task '{4}'; copy '{5}'{6}" -f $tag,(Get-Ver $dir),$o.Mode,$o.NoPromptProblem,$o.TaskProblem,$o.CopyProblem,$(if($o.Error){"; ERROR $($o.Error)"}else{''}))
    return $o
}

# Helper 2 (the administrator YUMRAM the task starts: the admin-only copy's own code, its own admin-only Temp, as
# start.cmd sets it): offer the candidate from a local feed and install it with the real Install-YumUpdate.
$upHelper=Join-Path $Out 'g10-update-helper.ps1'
[IO.File]::WriteAllText($upHelper,@'
param([string]$Prot,[string]$Zip,[string]$Ver,[string]$Json)
$ErrorActionPreference='Stop'
$r=[ordered]@{Error='';Status='';Latest='';Message='';Success=$false;Protected=$false;InstallRoot=''}
try{
    # exactly what App\YUMRAM.ps1 does in the admin-only copy before loading anything: the user's folder from
    # install-root.txt as YUMRAM_DATA (settings, logs, the install root), Temp = the copy's admin-only Runtime\Temp
    $d=([IO.File]::ReadAllText((Join-Path $Prot 'install-root.txt'))).Trim(); $env:YUMRAM_DATA=[IO.Path]::GetFullPath($d).TrimEnd('\')
    $env:TEMP=Join-Path $Prot 'Runtime\Temp'; $env:TMP=$env:TEMP; New-Item -ItemType Directory -Force -Path $env:TEMP | Out-Null
    . (Join-Path $Prot 'App\Bootstrap.ps1'); Initialize-YumConfig
    $r.Protected=[bool](Test-YumRunningProtected); $r.InstallRoot=[string](Get-YumInstallRoot)
    $script:G10Zip=$Zip; $script:G10Sha=(Get-FileHash -LiteralPath $Zip -Algorithm SHA256).Hash
    $script:G10Feed=(@{tag_name=('v'+$Ver);body='notes';html_url='https://example.invalid/release';assets=@(@{name=('YUMRAM-{0}.zip' -f $Ver);browser_download_url=('https://example.invalid/YUMRAM-{0}.zip' -f $Ver);digest=('sha256:'+$script:G10Sha.ToLowerInvariant())})} | ConvertTo-Json -Depth 4)
    function Invoke-YumUpdateRequest { param($Url,$OutFile) if($OutFile){ Copy-Item -LiteralPath $script:G10Zip -Destination $OutFile; return }; return $script:G10Feed }   # stands in for GitHub
    function Confirm-YumUpdateManifest { param($Version,$ZipName) return $script:G10Sha }   # stands in for the signed manifest
    $i=Get-YumUpdateInfo; $r.Status=[string]$i.Status; $r.Latest=[string]$i.Latest
    if([string]$i.Status -ne 'Available'){ throw ('not offered: {0}' -f $i.Message) }
    $x=Install-YumUpdate -Info $i -NoRestart
    $r.Success=[bool]$x.Success; $r.Message=[string]$x.Message
}catch{ $r.Error=$_.Exception.Message }
[IO.File]::WriteAllText($Json,(ConvertTo-Json -InputObject ([pscustomobject]$r)),(New-Object Text.UTF8Encoding $false))
'@,(New-Object Text.UTF8Encoding $true))

$summary=New-Object System.Collections.Generic.List[string]
try{
    Say "base $SetupBase; candidate $NewZip ($newVer); install folder $dir; admin-only copy $prot"
    # ---- 1: the published 5.29.0
    $p=Start-Process -FilePath $SetupBase -ArgumentList @('/S',('/D='+$dir),'/NoLaunch','/NoShortcuts') -PassThru -Wait
    $baseVer=Get-Ver $dir
    Check ($p.ExitCode -eq 0 -and $baseVer -ne '(none)') "1 $([IO.Path]::GetFileName($SetupBase)) /S installed" ("exit {0}, VERSION {1}" -f $p.ExitCode,$baseVer)
    # ---- 2: its own Settings code sets up Start without asking
    $s=Invoke-NpHelper 'setnoprompt' '2-setup'
    Check ([bool]$s.Success -and $s.Mode -eq 'NoPrompt' -and -not $s.NoPromptProblem) "2 $baseVer's own Settings code set up Start without asking" ([string]$s.Message)
    Check ((Get-Ver $prot) -eq $baseVer -and (Test-Path -LiteralPath (Join-Path $prot 'start.cmd'))) "2 the admin-only copy is $baseVer"
    # ---- 3: the admin-only copy updates itself to the candidate
    $j=Join-Path $Out 'g10-update.json'
    $hp=Start-Process -FilePath $ps -ArgumentList @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-WindowStyle','Hidden','-File',('"{0}"' -f $upHelper),'-Prot',('"{0}"' -f $prot),'-Zip',('"{0}"' -f $NewZip),'-Ver',$newVer,'-Json',('"{0}"' -f $j)) -PassThru -Wait -WindowStyle Hidden
    $u=$null; if(Test-Path -LiteralPath $j){ $u=[IO.File]::ReadAllText($j) | ConvertFrom-Json }
    Check ($null -ne $u -and [bool]$u.Protected -and ([string]$u.InstallRoot).TrimEnd('\') -ieq $dir.TrimEnd('\')) "3 the update runs as the admin-only copy (its own code; the install folder is the user's YUMRAM)" ("protected {0}, install root '{1}'" -f $(if($u){$u.Protected}), $(if($u){$u.InstallRoot}))
    Check ($null -ne $u -and $u.Status -eq 'Available' -and $u.Latest -eq $newVer) "3 $baseVer offers $newVer" ("{0} {1}" -f $(if($u){$u.Status}),$(if($u){$u.Latest}))
    Check ($null -ne $u -and [bool]$u.Success -and -not $u.Error) "3 Install-YumUpdate handed it to the new YUMRAM.exe" ("'{0}' {1}" -f $(if($u){$u.Message}),$(if($u -and $u.Error){'ERROR '+$u.Error}))
    $sw=[Diagnostics.Stopwatch]::StartNew()
    do{ Start-Sleep -Seconds 2; $busy=@(Get-CimInstance Win32_Process -Filter "Name='YUMRAM.exe'").Count }while(($busy -gt 0 -or (Get-Ver $dir) -ne $newVer) -and $sw.Elapsed.TotalSeconds -lt $WaitSec)
    Check ((Get-Ver $dir) -eq $newVer -and $busy -eq 0) "3 the updater finished: the user's YUMRAM is $newVer" ("VERSION {0}; updater still running {1} ({2:N0} s)" -f (Get-Ver $dir),$busy,$sw.Elapsed.TotalSeconds)
    $log=Join-Path $dir 'YUMRAM.log'; if(Test-Path -LiteralPath $log){ Copy-Item -LiteralPath $log -Destination (Join-Path $Out 'g10-YUMRAM.log') -Force }
    # ---- 4: the copy came along - the next start uses the task, no Windows "Yes"
    Check ((Get-Ver $prot) -eq $newVer) "4 the admin-only copy is $newVer too (refreshed by the update itself)" (Get-Ver $prot)
    $a=Get-ProgramSet $dir; $b=Get-ProgramSet $prot
    $diff=@(@($a.Keys)+@($b.Keys) | Sort-Object -Unique | Where-Object { $a[$_] -ne $b[$_] })
    Check ($a.Count -gt 50 -and $diff.Count -eq 0) "4 the admin-only copy equals the install file by file ($($a.Count) program files)" ("differ/missing: {0}" -f (($diff | Select-Object -First 6) -join ', '))
    $lp=Join-Path $prot 'program-files.sha256'; $okL=$false; $dL='missing'
    if(Test-Path -LiteralPath $lp){
        $rows=@([IO.File]::ReadAllText($lp).Split([char[]]"`r`n",[StringSplitOptions]::RemoveEmptyEntries)); $bad=@()
        foreach($row in $rows){ if($row -notmatch '^([0-9a-f]{64}) (.+)$'){ $bad+="row '$row'"; continue }; $k=$Matches[2]; if($a[$k] -ne $Matches[1]){ $bad+="install $k" }; if($b[$k] -ne $Matches[1]){ $bad+="copy $k" } }
        $okL=($rows.Count -eq $b.Count -and $bad.Count -eq 0); $dL=("{0} rows, copy {1} files; mismatches: {2}" -f $rows.Count,$b.Count,(($bad | Select-Object -First 4) -join ', '))
    }
    Check $okL "4 program-files.sha256 matches the copy and the install" $dL
    $t=$null; try{ $t=Get-ScheduledTask -TaskName 'YUMRAM' -TaskPath '\' -ErrorAction Stop }catch{}
    $tok=$false; $td='no task'
    if($t){ $ac=@($t.Actions); $exp=('/d /c ""{0}""' -f (Join-Path $prot 'start.cmd'))
        $tok=($ac.Count -eq 1 -and [string]$ac[0].Arguments -ceq $exp -and [string]$t.Principal.RunLevel -eq 'Highest')
        $td=("{0} {1}, run level {2}" -f $ac[0].Execute,$ac[0].Arguments,$t.Principal.RunLevel) }
    Check $tok "4 task \YUMRAM still starts the copy's start.cmd as administrator" $td
    $v=Invoke-NpHelper 'state' '4-after'
    Check (-not $v.NoPromptProblem -and -not $v.Error -and $v.Mode -eq 'NoPrompt') "4 G10: the user's YUMRAM ($newVer) finds nothing to ask Windows about - the next start uses the task, NO Windows Yes" ("'{0}'" -f $v.NoPromptProblem)
    # ---- 5: control - had the copy NOT come along, the user's YUMRAM would ask: it compares ITS program files with the
    # copy's list (as in NoPromptRefresh B), so one install file that the copy does not have makes it refuse the task
    $cf=Join-Path $dir 'UI\Themes.ps1'; $keep=[IO.File]::ReadAllBytes($cf)
    try{ Add-Content -LiteralPath $cf -Value '# G10 control: the copy does not have this' -Encoding UTF8; $c=Invoke-NpHelper 'state' '5-control' }finally{ [IO.File]::WriteAllBytes($cf,$keep) }
    Check ([bool]$c.NoPromptProblem) '5 control: with the copy one file behind the install, the user''s YUMRAM WOULD ask (so step 4 is a real check)' ("'{0}'" -f $c.NoPromptProblem)
    $summary.Add("- $baseVer -> $newVer, updated by the admin-only copy itself.")
}catch{ $fails++; Say ('FAIL stopped: '+$_.Exception.Message) }
finally{ try{ Stop-Yum }catch{} }
Say ("RESULT: {0} FAIL" -f $fails)
[IO.File]::WriteAllLines((Join-Path $Out 'result.txt'),$lines)
if($env:GITHUB_STEP_SUMMARY){
    $sm=@('### G10: self-update in "Start without asking" mode asks no Windows Yes','',('Result: **{0} FAIL**' -f $fails),'',
        'Not like a real PC:',
        '- The runner is already administrator, so no UAC question exists here; "no Yes" is YUMRAM''s own decision after the update (Get-YumNoPromptProblem is empty: the next start goes through the task).',
        '- The signed update manifest is stood in by the feed''s SHA-256 (no signing keys in CI); download, unpacking, file list, copy refresh and the updater are the real code.')+@($summary)+@('','```')+@($lines | Where-Object { $_ -match ' (PASS|FAIL|INFO) ' })+@('```')
    Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Value $sm -Encoding UTF8
}
if($fails){ exit 1 }; exit 0
