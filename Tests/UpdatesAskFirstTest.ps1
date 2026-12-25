#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# D-041 (CEO, 5.29.3), Updates page: "Nothing is installed until you press a button, unless you turn on "Update automatically
# while I'm away"". The page's own background work runs here with everything in favour of updating (you are away, a program and
# a driver are waiting) and with made-up modules that write down when they are asked to install. So this test installs nothing.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path ([IO.Path]::GetFullPath($env:TEMP)) ('yum-ask-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path (Join-Path $tmp 'Core') | Out-Null
# 5.29.3 (D-046, QA): whoever had already set UpdatesAutoCheck to false in config.json (the changelog of 5.24.0 names it) keeps it off
# after the update. YUMRAM's own start reads a settings file of 5.29.0 here, once with the entry and once without.
$script:RealRuntime=${function:New-YumRamRuntime}; $script:SavedIn=$tmp
function New-YumRamRuntime { $y=& $script:RealRuntime; $y.ConfigDirectory=$script:SavedIn; return $y }
foreach($c in @(@('{"Version":"5.29.0","UpdatesAutoCheck":false}',$false),@('{"Version":"5.29.0"}',$true))){
    [IO.File]::WriteAllText((Join-Path $tmp 'config.json'),$c[0]); Initialize-YumConfig
    Assert-That ([string]$script:Yum.ConfigFile -eq (Join-Path $tmp 'config.json') -and [bool]$script:Yum.Config['UpdatesAutoCheck'] -eq $c[1]) ('After the update the check for updates by itself stays as it was set: {0}' -f $c[0])
}
${function:New-YumRamRuntime}=$script:RealRuntime; [IO.File]::Delete((Join-Path $tmp 'config.json')); Initialize-YumConfig; $script:Yum.Config.Logging=$false
$oldRoot=$script:Yum.Root; $oldDir=$script:Yum.ConfigDirectory; $oldFile=$script:Yum.ConfigFile; $mark=Join-Path $tmp 'installed.txt'; $asked=Join-Path $tmp 'looked.txt'
try{
    $script:Yum.Root=$tmp; $script:Yum.ConfigDirectory=$tmp; $script:Yum.ConfigFile=Join-Path $tmp 'config.json'
    foreach($m in 'Logging','Config','Elevation','Uninstaller','Security','HealthCheck'){ [IO.File]::WriteAllText((Join-Path $tmp "Core\$m.ps1"),'') }
    [IO.File]::WriteAllText((Join-Path $tmp 'Core\DeviceUpdates.ps1'),(@'
function Get-YumWingetPath { 'none' }
function Get-YumAppHolds { }
function Get-YumAppHold { param($App,$Holds) }
function Get-YumOutdatedApps { [IO.File]::AppendAllText('LOOKED','x'); [pscustomobject]@{Available=$true;Readable=$true;Apps=@([pscustomobject]@{Id='A.B';Name='A';Source='winget'});Note=''} }
function Get-YumWindowsUpdateOffers { [pscustomobject]@{Available=$true;Items=@([pscustomobject]@{Kind='Driver'})} }
function Invoke-YumAutoAppUpdates { param($Winget) [IO.File]::AppendAllText('MARK','x'); [pscustomobject]@{Updated=@();Open=@();CantTell=@();New=@();Failed=@();Text=''} }
function Invoke-YumWingetUpgrade { [IO.File]::AppendAllText('MARK','x') }
function Start-YumWuInstall { [IO.File]::AppendAllText('MARK','x') }
'@).Replace('LOOKED',$asked).Replace('MARK',$mark))
    # You are away, no game, winget is there: nothing stands in the way of an update except the switch.
    function Test-YumAutoAppUpdateConditions { [pscustomobject]@{Ok=$true;Reason=''} }
    function Get-YumWingetPath { 'none' }
    function Get-YumGamePidToProtect { 0 }
    function Invoke-YumWingetUpgrade { [IO.File]::AppendAllText($mark,'x') }
    function Start-YumWuInstall { [IO.File]::AppendAllText($mark,'x') }
    function Invoke-Rounds([int]$Hours){
        # The window calls this again and again; between the rounds the clock of each part is put back, as if hours had gone by.
        foreach($i in 1..$Hours){
            $script:Yum['StartedAt']=(Get-Date).AddHours(-9); foreach($k in 'UpdatesBg','AppAutoBg'){ $b=$script:Yum[$k]; if($b -and $b.Contains('Checked')){ $b.Checked=(Get-Date).AddHours(-9) }; if($b -and $b.Contains('Tried')){ $b.Tried=(Get-Date).AddHours(-9) } }
            Invoke-YumUpdatesBackground
            foreach($k in 'UpdatesBg','AppAutoBg'){ $b=$script:Yum[$k]; if($b -and $b.Handle){ [void]$b.Handle.AsyncWaitHandle.WaitOne(20000) } }
        }
    }
    $def=New-YumConfigFromDefaults; Assert-That (-not [bool]$def['AppAutoUpdate']) '"Update automatically while I''m away" is off until you turn it on.'
    $script:Yum.Config['UpdatesAutoCheck']=$true; $script:Yum.Config['AppAutoUpdate']=$false; $script:Yum['UpdatesBg']=$null; $script:Yum['AppAutoBg']=$null
    Invoke-Rounds 6
    Assert-That ([IO.File]::Exists($asked) -and [int]$script:Yum['UpdatesBg'].Count -eq 2) 'It did look, and found the program and the driver (else this proves nothing).'
    Assert-That (-not [IO.File]::Exists($mark)) 'Looking for updates installs nothing.'
    # The control: the same with the switch on does start the automatic updates.
    $script:Yum.Config['AppAutoUpdate']=$true; Invoke-Rounds 2
    Assert-That ([IO.File]::Exists($mark)) 'With the switch on, the automatic updates start (so the test would have seen them).'

    # 5.29.3 (D-046): "When off, YUMRAM asks only when you use the Updates or Health check page, or if you turned on ..."
    $wait={ foreach($k in 'UpdatesBg','AppAutoBg'){ $b=$script:Yum[$k]; if($b -and $b.Handle){ [void]$b.Handle.AsyncWaitHandle.WaitOne(20000) } }; Invoke-YumUpdatesBackground }
    & $wait; $script:Yum.Config['AppAutoUpdate']=$false; Assert-That ([bool](New-YumConfigFromDefaults)['UpdatesAutoCheck']) 'The check by itself comes switched on.'
    $script:Yum.Config['UpdatesAutoCheck']=$false; Invoke-Rounds 1; [IO.File]::Delete($asked); Invoke-Rounds 6
    Assert-That (-not [IO.File]::Exists($asked) -and $null -eq $script:Yum['UpdatesBg']) 'Switched off, YUMRAM asks for no updates by itself, and no old number stays next to Updates.'
    # "... or if you turned on "Update automatically while I'm away"": that part has its own switch and still asks.
    foreach($x in [IO.Directory]::GetFiles($tmp,'app-update-auto.json','AllDirectories')){ [IO.File]::Delete($x) }   # it runs once a day at most, and has run above
    [IO.File]::Delete($mark); $script:Yum['AppAutoBg']=$null; $script:Yum.Config['AppAutoUpdate']=$true; Invoke-Rounds 2
    Assert-That ([IO.File]::Exists($mark) -and -not [IO.File]::Exists($asked)) 'With the check switched off, only "Update automatically while I''m away" still asks, when you turned it on.'
    & $wait; $script:Yum.Config['AppAutoUpdate']=$false
    $script:Yum.Config['UpdatesAutoCheck']=$true; Invoke-Rounds 2; Assert-That ([IO.File]::Exists($asked)) 'Switched on again, it asks again.'

    # Who can install at all: the automatic run above, and the functions behind the page's buttons.
    $by=New-Object Collections.Generic.List[string]
    foreach($f in @(Get-ChildItem -LiteralPath (Join-Path $repo 'Core'),(Join-Path $repo 'UI'),(Join-Path $repo 'App') -Filter *.ps1 -Recurse)){
        $t=$null; $e=$null; $ast=[Management.Automation.Language.Parser]::ParseFile($f.FullName,[ref]$t,[ref]$e)
        foreach($c in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and [string]$n.GetCommandName() -in 'Invoke-YumWingetUpgrade','Start-YumWuInstall','Start-YumWuInstallRun','Start-YumProgramUpdates','Invoke-YumUpdatesAction','Invoke-YumAutoAppUpdates' },$true)){
            $p=$c.Parent; $button=$false
            while($p -and $p -isnot [Management.Automation.Language.FunctionDefinitionAst]){ if($p -is [Management.Automation.Language.InvokeMemberExpressionAst] -and [string]$p.Member -eq 'Add_Click'){ $button=$true }; $p=$p.Parent }
            $by.Add(('{0} < {1}' -f $c.GetCommandName(),$(if($button){'a button'}elseif($p){$p.Name}else{'?'}))) } }
    $list=(@($by | Sort-Object -Unique) -join '; '); Write-Host $list
    $known='Invoke-YumAutoAppUpdates < Invoke-YumUpdatesBackground','Invoke-YumWingetUpgrade < Invoke-YumAutoAppUpdates','Invoke-YumWingetUpgrade < Start-YumProgramUpdates','Start-YumWuInstall < Start-YumWuInstallRun','Start-YumWuInstallRun < Start-YumProgramUpdates','Start-YumProgramUpdates < Invoke-YumUpdatesAction','Start-YumWuInstallRun < Invoke-YumUpdatesAction','Start-YumProgramUpdates < a button','Start-YumWuInstallRun < a button','Invoke-YumUpdatesAction < a button'
    $new=@($by | Sort-Object -Unique | Where-Object { $known -cnotcontains $_ }); Assert-That ($new.Count -eq 0) ('A new way to install: only a button may lead there. '+($new -join '; '))
    'UpdatesAskFirstTest passed.'
}finally{
    $script:Yum.Root=$oldRoot; $script:Yum.ConfigDirectory=$oldDir; $script:Yum.ConfigFile=$oldFile; Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
