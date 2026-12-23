#requires -Version 5.1
# QA, 22 Dec 2026, line 80: the drive goes away in the middle of "Wipe free space" (as in a power failure). Does YUMRAM as built
# from one commit give the space back at its next start?  GITHUB'S MACHINES ONLY, on its own virtual drive, never on C: or D:.
#   function  the clean-up function itself, with the setting that the page writes before a wipe
#   start     YUMRAM is really started with that setting
param([Parameter(Mandatory=$true)][ValidateSet('function','start')][string]$Mode,[Parameter(Mandatory=$true)][string]$Out,[string]$Setup=$env:SETUP)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true' -or (-not (Test-Path 'D:\a') -and -not (Test-Path 'C:\a'))){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null; $Out=(Resolve-Path -LiteralPath $Out).Path
$script:Rows=New-Object Collections.Generic.List[object]
function Import-From([string]$File,[string[]]$Names){
    $tk=$null;$er=$null;$ast=[Management.Automation.Language.Parser]::ParseFile($File,[ref]$tk,[ref]$er); if($er.Count){ throw "$File does not parse" }
    $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
    foreach($n in $Names){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n" }; $x.Extent.Text }
}
foreach($t in @(Import-From (Join-Path $PSScriptRoot 'GuardStatus5290.ps1') @('Say','Result','Invoke-Native','Read-LogShared','Get-YumProcs'))){ . ([scriptblock]::Create($t)) }
$h=(Get-FileHash -LiteralPath $Setup -Algorithm SHA256).Hash.ToLowerInvariant(); $os=Get-CimInstance Win32_OperatingSystem
Say ('Machine: {0} build {1}; WipeNextStart {2}; built from {3}, setup SHA-256 {4}' -f $os.Caption,$os.BuildNumber,$Mode,$env:APP_COMMIT,$h)
$dir=Join-Path $env:LOCALAPPDATA 'QaWipe\YUMRAM'; $p=Start-Process -FilePath $Setup -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000) -or $p.ExitCode){ throw 'setup failed' }
$src=Join-Path $dir 'Core\Shredder.ps1'
foreach($t in @(Import-From $src @('Start-YumFreeSpaceWipe','Remove-YumFreeSpaceWipeLeftover','Test-YumFreeSpaceWipeLeftover','Clear-YumFreeSpaceWipeAtStart'))){ . ([scriptblock]::Create($t)) }
. ([scriptblock]::Create(@([IO.File]::ReadAllLines($src) | Where-Object { $_ -match '^\$script:YumWipeFolderName=' })[0]))
# ---- a virtual drive of 8 GB, letter Q
$vhd=Join-Path $env:RUNNER_TEMP 'qa-wipe.vhdx'; $dp=Join-Path $Out 'dp.txt'
function Use-DiskPart([string[]]$Lines){ [IO.File]::WriteAllLines($dp,$Lines); [void](Invoke-Native { diskpart.exe /s $dp }) }
Use-DiskPart @("create vdisk file=`"$vhd`" maximum=8192 type=expandable","select vdisk file=`"$vhd`"",'attach vdisk','convert gpt','create partition primary','format fs=ntfs quick label=QAWIPE','assign letter=Q'); Start-Sleep 5
$di=New-Object IO.DriveInfo 'Q'; if(-not $di.IsReady -or $di.VolumeLabel -ne 'QAWIPE'){ throw 'the test drive is not there' }
$own='Q:\my own file.txt'; [IO.File]::WriteAllText($own,('my own words '*2000)); $ownHash=(Get-FileHash -LiteralPath $own).Hash
$fill="Q:\$($script:YumWipeFolderName)"
function Get-Free{ [int]((New-Object IO.DriveInfo 'Q').AvailableFreeSpace/1MB) }
function Show-Drive([string]$When){ $n=0;$mb=0; if(Test-Path -LiteralPath $fill){ $a=@((New-Object IO.DirectoryInfo $fill).GetFiles()); $n=$a.Count; if($n){ $mb=[int](($a | Measure-Object Length -Sum).Sum/1MB) } }; $f=Get-Free; Say ('{0}: {1} MB free; fill folder there {2}; files seen in it {3}, {4} MB' -f $When,$f,(Test-Path -LiteralPath $fill),$n,$mb); return $f }
try{
    $free0=Show-Drive 'before'
    # ---- the drive goes away in the middle
    $w=Start-YumFreeSpaceWipe -Letter 'Q'; $sw=[Diagnostics.Stopwatch]::StartNew()
    while($sw.Elapsed.TotalSeconds -lt 120 -and -not $w.HasExited){ if($free0-(Get-Free) -gt 4000){ break }; Start-Sleep -Milliseconds 100 }
    Start-Sleep 12; $ran=-not $w.HasExited; Say ('the wipe has run {0:N0} s, still running: {1}' -f $sw.Elapsed.TotalSeconds,$ran)
    Use-DiskPart @("select vdisk file=`"$vhd`"",'detach vdisk'); $gone=-not (Test-Path 'Q:\')
    if(-not $w.HasExited){ try{ $w.Kill() }catch{}; [void]$w.WaitForExit(15000) }; Get-Process cipher -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep 5
    Use-DiskPart @("select vdisk file=`"$vhd`"",'attach vdisk'); Start-Sleep 10
    if(-not (Test-Path 'Q:\')){ Use-DiskPart @("select vdisk file=`"$vhd`"",'select partition 1','assign letter=Q'); Start-Sleep 5 }
    $free1=Show-Drive 'after the cut'; $lost=$free0-$free1; Say ('cut off in the middle: {0}; missing {1} MB' -f ($ran -and $gone),$lost)
    $judge=$ran -and $gone -and $lost -gt 500
    # ---- the next start
    $said='-'
    if($Mode -eq 'function'){
        $script:Yum=@{Config=@{WipeDrive='Q'}}; function Update-YumConfigValue{ param([string]$Name,$Value) $script:Yum.Config[$Name]=$Value }
        $said='answer "{0}", remembered drive now "{1}"' -f (Clear-YumFreeSpaceWipeAtStart),$script:Yum.Config['WipeDrive']; Start-Sleep 10
    }else{
        [IO.File]::WriteAllText((Join-Path $dir 'config.json'),(@{ElevationMode='Never';UpdateCheckEnabled=$false;WipeDrive='Q'} | ConvertTo-Json))
        Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir; $sw=[Diagnostics.Stopwatch]::StartNew(); $hit=@()
        while($sw.Elapsed.TotalSeconds -lt 300 -and -not $hit.Count){ Start-Sleep 10; try{ $hit=@(Read-LogShared (Join-Path $dir 'YUMRAM.log') | Where-Object { $_ -match 'free-space wipe|Wipe leftover' }) }catch{}; Say ('waiting {0:N0} s: YUMRAM processes {1}, folder there {2}' -f $sw.Elapsed.TotalSeconds,@(Get-YumProcs $dir).Count,(Test-Path -LiteralPath $fill)) }
        $said='log line: '+$(if($hit.Count){ ([string]$hit[0]) -replace '^\S+ \S+ ','' }else{ 'none in 5 minutes' }); Start-Sleep 10
    }
    $free2=Show-Drive 'after the next start'; Say $said
    if(-not $judge){ Say 'NO RESULT: nothing big was missing after the cut, or the wipe was not cut in the middle' }
    else{ Result 'SPACE-back' ($free2 -gt $free0-100) ('free {0} MB, before everything {1} MB, after the cut {2} MB' -f $free2,$free0,$free1); Result 'FOLDER-gone' (-not (Test-Path -LiteralPath $fill)) 'the fill folder is gone' }
    Result 'OWN-file' ((Test-Path -LiteralPath $own) -and (Get-FileHash -LiteralPath $own).Hash -eq $ownHash) 'the file that was on the drive is unchanged'
    # ---- if space is still missing: does Windows' own look (read-only, then repair) know about it?
    if($judge -and $free2 -le $free0-100){
        if($Mode -eq 'start'){ @(Get-YumProcs $dir) | ForEach-Object { try{ Stop-Process -Id $_.ProcessId -Force -ErrorAction Stop }catch{} } ; Start-Sleep 3 }
        $o=@(Invoke-Native { chkdsk.exe Q: } | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ -match 'problem|error|orphan|unindexed|available|free|correct' } | Select-Object -Last 8); foreach($l in $o){ Say ('chkdsk (look only): '+$l) }
    }
}catch{ Result 'RUN' $false ('error: '+$_.Exception.Message) }
$bad=@($script:Rows | Where-Object { -not $_.Pass }).Count; Say ('SUMMARY: WipeNextStart {0}, {1} rows, {2} failed' -f $Mode,$script:Rows.Count,$bad)
exit $(if($bad){1}else{0})
