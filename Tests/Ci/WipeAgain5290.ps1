#requires -Version 5.1
# QA, 22 Dec 2026, line 80: "Wipe free space" of the published 5.29.0 is cut off. Is the drive full, and does a second wipe remove the leftover?
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. Works on its own small virtual drive, never on C: or D:.
# It calls the same functions the button calls (Start-YumFreeSpaceWipe), taken from the installed 5.29.0; no button is pressed.
param([Parameter(Mandatory=$true)][string]$Out)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null; $Out=(Resolve-Path -LiteralPath $Out).Path
$script:Rows=New-Object Collections.Generic.List[object]
function Import-From([string]$File,[string[]]$Names){
    $tk=$null;$er=$null;$ast=[Management.Automation.Language.Parser]::ParseFile($File,[ref]$tk,[ref]$er); if($er.Count){ throw "$File does not parse" }
    $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
    foreach($n in $Names){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n" }; $x.Extent.Text }
}
foreach($t in @(Import-From (Join-Path $PSScriptRoot 'GuardStatus5290.ps1') @('Say','Result','Invoke-Native'))){ . ([scriptblock]::Create($t)) }
$n='YUMRAM-Setup-5.29.0.exe'; $o=Invoke-Native { gh api 'repos/bmjsoftware/YumRam/releases/tags/v5.29.0' }; if($LASTEXITCODE){ throw ($o -join ' ') }
$sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
$d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download v5.29.0 --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
$setup=Join-Path $d $n; $h=(Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash; if($h -ne $sha){ throw 'not the published file' }
$os=Get-CimInstance Win32_OperatingSystem; Say ('Machine: {0} build {1}; WipeAgain; YUMRAM 5.29.0, setup SHA-256 {2}, published' -f $os.Caption,$os.BuildNumber,$h.ToLowerInvariant())
$dir=Join-Path $env:LOCALAPPDATA 'QaWipe\YUMRAM'; $p=Start-Process -FilePath $setup -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000) -or $p.ExitCode){ throw 'setup failed' }
$src=Join-Path $dir 'Core\Shredder.ps1'
foreach($t in @(Import-From $src @('Start-YumFreeSpaceWipe','Remove-YumFreeSpaceWipeLeftover'))){ . ([scriptblock]::Create($t)) }
$line=@([IO.File]::ReadAllLines($src) | Where-Object { $_ -match '^\$script:YumWipeFolderName=' })[0]; . ([scriptblock]::Create($line)); Say ('the folder name in 5.29.0: {0}' -f $script:YumWipeFolderName)

# ---- a virtual drive of 8 GB, letter Q
$vhd=Join-Path $env:RUNNER_TEMP 'qa-wipe.vhdx'; $dp=Join-Path $Out 'dp.txt'
[IO.File]::WriteAllLines($dp,[string[]]@("create vdisk file=`"$vhd`" maximum=8192 type=expandable","select vdisk file=`"$vhd`"",'attach vdisk','convert gpt','create partition primary','format fs=ntfs quick label=QAWIPE','assign letter=Q'))
[void](Invoke-Native { diskpart.exe /s $dp }); Start-Sleep 5
$di=New-Object IO.DriveInfo 'Q'; if(-not $di.IsReady -or $di.VolumeLabel -ne 'QAWIPE'){ throw 'the test drive is not there' }
$own='Q:\my own file.txt'; [IO.File]::WriteAllText($own,('my own words '*2000)); $ownHash=(Get-FileHash -LiteralPath $own).Hash
$fill="Q:\$($script:YumWipeFolderName)"
function Get-Free{ [int]((New-Object IO.DriveInfo 'Q').AvailableFreeSpace/1MB) }
function Get-Fill{ if(-not (Test-Path -LiteralPath $fill)){ return 0 }; return [int](((New-Object IO.DirectoryInfo $fill).GetFiles() | Measure-Object Length -Sum).Sum/1MB) }
function Wait-Fill($W,[int]$Free,[int]$MB,[int]$Hold){   # until the wipe has taken that much, then a little longer
    $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.Elapsed.TotalSeconds -lt 120 -and -not $W.HasExited){ if($Free-(Get-Free) -gt $MB){ break }; Start-Sleep -Milliseconds 100 }
    Start-Sleep $Hold; Say ('the wipe has run {0:N1} s: {1} MB free, still running: {2}' -f $sw.Elapsed.TotalSeconds,(Get-Free),(-not $W.HasExited)); return (-not $W.HasExited)
}
function Use-DiskPart([string[]]$Lines){ [IO.File]::WriteAllLines($dp,$Lines); $o=@(Invoke-Native { diskpart.exe /s $dp } | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ -and $_ -notmatch '^(Microsoft|Copyright|On computer)' }); Say ('diskpart: '+($o -join ' / ')) }
try{
    $free0=Get-Free; Say ('before: {0} MB free, folder there: {1}' -f $free0,(Test-Path -LiteralPath $fill))
    # ---- first case: the wipe's program is ended (quit, sign out, Task Manager)
    $w=Start-YumFreeSpaceWipe -Letter 'Q'; $ran=Wait-Fill $w $free0 4000 6; if($ran){ $w.Kill(); [void]$w.WaitForExit(15000) }; Start-Sleep 15
    $f=Get-Free; Say ('ENDED: {0} MB free, folder there: {1}, files in it {2} MB' -f $f,(Test-Path -LiteralPath $fill),(Get-Fill))
    if(-not $ran){ Say 'NOTE the wipe was over before it could be ended; not judged' }else{ Result 'ENDED' ($f -gt $free0-100) ('the wipe''s program was ended: free space {0} MB, before {1} MB' -f $f,$free0) }
    # ---- second case: the drive goes away in the middle, as when the power fails
    $w=Start-YumFreeSpaceWipe -Letter 'Q'; $ran=Wait-Fill $w $free0 4000 12
    Use-DiskPart @("select vdisk file=`"$vhd`"",'detach vdisk'); $gone=-not (Test-Path 'Q:\'); Say ('drive gone: {0}' -f $gone)
    if(-not $w.HasExited){ try{ $w.Kill() }catch{}; [void]$w.WaitForExit(15000) }; Get-Process cipher -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep 5
    Use-DiskPart @("select vdisk file=`"$vhd`"",'attach vdisk'); Start-Sleep 10
    if(-not (Test-Path 'Q:\')){ Use-DiskPart @("select vdisk file=`"$vhd`"",'select partition 1','assign letter=Q'); Start-Sleep 5 }
    $free1=Get-Free; $there=Test-Path -LiteralPath $fill; Say ('POWER: {0} MB free, folder there: {1}, files in it {2} MB' -f $free1,$there,(Get-Fill))
    $cut=$ran -and $gone; $full=$there -and $free1 -lt $free0-500
    Say ('POWER: wipe cut off in the middle: {0}; the leftover takes {1} MB' -f $cut,($free0-$free1))
    # ---- a second wipe on the same drive, to the end
    $sw=[Diagnostics.Stopwatch]::StartNew(); $w=Start-YumFreeSpaceWipe -Letter 'Q'; $ended=$w.WaitForExit(900000); Start-Sleep 10
    $free2=Get-Free; Say ('second wipe ended: {0}, exit {1}, after {2:N0} s: {3} MB free, folder there: {4}, files in it {5} MB' -f $ended,$(if($ended){$w.ExitCode}else{'-'}),$sw.Elapsed.TotalSeconds,$free2,(Test-Path -LiteralPath $fill),(Get-Fill))
    if(-not $cut){ Say 'NOTE the wipe was not cut off in the middle; the second wipe is not judged' }
    elseif(-not $full){ Say 'NOTE nothing big was left after the cut, so there was nothing for the second wipe to remove; not judged' }
    else{ Result 'SECOND-wipe' ($ended -and $free2 -gt $free0-100) ('after the second wipe free {0} MB, before everything {1} MB, after the cut {2} MB' -f $free2,$free0,$free1) }
    $x=Remove-YumFreeSpaceWipeLeftover -Letter 'Q'; Say ('what the page does at the end of a wipe: called, answer {0}, folder there now: {1}' -f $x,(Test-Path -LiteralPath $fill))
    Result 'OWN-file' ((Test-Path -LiteralPath $own) -and (Get-FileHash -LiteralPath $own).Hash -eq $ownHash) 'the file that was on the drive is unchanged'
}catch{ Result 'RUN' $false ('error: '+$_.Exception.Message) }
$bad=@($script:Rows | Where-Object { -not $_.Pass }).Count; Say ('SUMMARY: WipeAgain, {0} rows, {1} failed' -f $script:Rows.Count,$bad)
exit $(if($bad){1}else{0})
