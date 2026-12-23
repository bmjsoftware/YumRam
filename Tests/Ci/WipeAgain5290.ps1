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

# ---- a virtual drive of 3 GB, letter Q
$vhd=Join-Path $env:RUNNER_TEMP 'qa-wipe.vhdx'; $dp=Join-Path $Out 'dp.txt'
[IO.File]::WriteAllLines($dp,[string[]]@("create vdisk file=`"$vhd`" maximum=3072 type=expandable","select vdisk file=`"$vhd`"",'attach vdisk','convert gpt','create partition primary','format fs=ntfs quick label=QAWIPE','assign letter=Q'))
[void](Invoke-Native { diskpart.exe /s $dp }); Start-Sleep 5
$di=New-Object IO.DriveInfo 'Q'; if(-not $di.IsReady -or $di.VolumeLabel -ne 'QAWIPE'){ throw 'the test drive is not there' }
$own='Q:\my own file.txt'; [IO.File]::WriteAllText($own,('my own words '*2000)); $ownHash=(Get-FileHash -LiteralPath $own).Hash
$fill="Q:\$($script:YumWipeFolderName)"
function Get-Free{ [int]((New-Object IO.DriveInfo 'Q').AvailableFreeSpace/1MB) }
function Get-Fill{ if(-not (Test-Path -LiteralPath $fill)){ return 0 }; return [int](((New-Object IO.DirectoryInfo $fill).GetFiles() | Measure-Object Length -Sum).Sum/1MB) }
try{
    $free0=Get-Free; Say ('before: {0} MB free, folder there: {1}' -f $free0,(Test-Path -LiteralPath $fill))
    # ---- first wipe, cut off while it fills the drive (as by a shutdown)
    $w=Start-YumFreeSpaceWipe -Letter 'Q'; $sw=[Diagnostics.Stopwatch]::StartNew(); $f=0
    while($sw.Elapsed.TotalSeconds -lt 120 -and -not $w.HasExited){ $f=$free0-(Get-Free); if($f -gt 1500){ break }; Start-Sleep -Milliseconds 100 }
    $cut=-not $w.HasExited; if($cut){ $w.Kill(); [void]$w.WaitForExit(15000) }; Get-Process cipher -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep 20
    $free1=Get-Free; $there=Test-Path -LiteralPath $fill
    Say ('cut off after {0:N1} s: {1} MB free, folder there: {2}, files in it {3} MB' -f $sw.Elapsed.TotalSeconds,$free1,$there,(Get-Fill))
    Result 'CUT-control' ($cut -and $there -and $free1 -lt $free0-500) ('control: the cut-off wipe left its folder and took {0} MB' -f ($free0-$free1))
    # ---- second wipe on the same drive, to the end
    $sw.Restart(); $w=Start-YumFreeSpaceWipe -Letter 'Q'; $ended=$w.WaitForExit(900000); Start-Sleep 10
    $free2=Get-Free; $still=Test-Path -LiteralPath $fill
    Say ('second wipe ended: {0}, exit {1}, after {2:N0} s: {3} MB free, folder there: {4}' -f $ended,$(if($ended){$w.ExitCode}else{'-'}),$sw.Elapsed.TotalSeconds,$free2,$still)
    if(-not ($cut -and $there)){ Say 'NOTE the control failed; the second wipe is not judged' }
    else{ Result 'SECOND-wipe' ($ended -and -not $still -and $free2 -gt $free0-50) ('after the second wipe the folder is gone: {0}; free {1} MB, before everything {2} MB' -f (-not $still),$free2,$free0) }
    Result 'OWN-file' ((Test-Path -LiteralPath $own) -and (Get-FileHash -LiteralPath $own).Hash -eq $ownHash) 'the file that was on the drive is unchanged'
}catch{ Result 'RUN' $false ('error: '+$_.Exception.Message) }
$bad=@($script:Rows | Where-Object { -not $_.Pass }).Count; Say ('SUMMARY: WipeAgain, {0} rows, {1} failed' -f $script:Rows.Count,$bad)
exit $(if($bad){1}else{0})
