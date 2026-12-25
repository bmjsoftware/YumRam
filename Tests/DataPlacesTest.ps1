#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# D-041 (CEO, 5.29.3), Settings > Privacy and data: "Settings, logs, statistics and learned data are kept in the YUMRAM
# folder on this PC." and "The VPN's settings, key and log are in C:\ProgramData\YUMRAM." Tests\promises.txt names this test.
#  1  every function that says where YUMRAM keeps something is asked, with the YUMRAM folder moved to a made-up one
#  2  settings, the log and statistics are really written: the files are in that folder
#  3  no other place outside it with YUMRAM's name is written down in the code
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path ([IO.Path]::GetFullPath($env:TEMP)) ('yum-places-'+[guid]::NewGuid().ToString('N')); [void][IO.Directory]::CreateDirectory($tmp)
$old=@{}; foreach($n in 'ConfigDirectory','ConfigFile'){ $old[$n]=$script:Yum.$n }; $logWas=$script:Yum.Config.Logging
$pd=[Environment]::GetFolderPath('CommonApplicationData')
try{
    $script:Yum.ConfigDirectory=$tmp; $script:Yum.ConfigFile=Join-Path $tmp 'config.json'
    # ---- 1
    $inside=New-Object Collections.Generic.List[string]; $vpn=New-Object Collections.Generic.List[string]; $else=New-Object Collections.Generic.List[string]
    foreach($f in Get-ChildItem Function:\ | Where-Object { $_.Name -match '^Get-Yum\w*(Path|File|Folder|Directory|Dir)$' } | Sort-Object Name){
        $must=@($f.Parameters.Values | Where-Object { @($_.Attributes | Where-Object { $_ -is [Management.Automation.ParameterAttribute] -and $_.Mandatory }).Count }); if($must.Count){ continue }
        $v=$null; try{ $v=& $f.Name }catch{ continue }
        foreach($x in @($v)){
            if($x -isnot [string] -or $x -notmatch '^[A-Za-z]:\\'){ continue }
            if($x.StartsWith($tmp+'\',[StringComparison]::OrdinalIgnoreCase)){ $inside.Add($f.Name) }
            elseif($x.StartsWith($pd+'\YUMRAM\',[StringComparison]::OrdinalIgnoreCase)){ $vpn.Add($f.Name+' '+$x.Substring($pd.Length+8)) }
            elseif($x -match '(?i)yumram|\\yum-|BMJ'){ $else.Add($f.Name+' '+$x) }
        }
    }
    Write-Host ('In the YUMRAM folder: {0}' -f ($inside -join ', ')); Write-Host ('In ProgramData\YUMRAM: {0}' -f ($vpn -join ', ')); Write-Host ('Other: {0}' -f ($else -join ', '))
    Assert-That ($inside.Count -ge 10) ('Enough places were asked for ({0}).' -f $inside.Count)
    $odd=@($vpn | Where-Object { $_ -notmatch ' (Vpn|VpnStatus|WireGuard|Results|Work)(\\|$)' }); Assert-That ($odd.Count -eq 0) ('ProgramData\YUMRAM is for the VPN and administrator steps only: {0}' -f ($odd -join '; '))
    # Not data: YUMRAM's own program files, the admin-only copy, and the VPN's hand-over folder in Temp (sealed for this
    # account with a one-time key, removed after each step: Tests\VpnAdminSafetyTest.ps1).
    $hand=[string](Get-YumVpnStagingFolder); Assert-That ($hand.StartsWith([IO.Path]::GetTempPath(),[StringComparison]::OrdinalIgnoreCase) -and @([IO.Directory]::GetFiles($hand) | Where-Object { $_ -notmatch '\.sealed$' }).Count -eq 0) 'The hand-over folder is a temporary one, with sealed files only.'
    $odd=@($else | Where-Object { $p=($_ -split ' ',2)[1]; -not ($p.StartsWith($repo,[StringComparison]::OrdinalIgnoreCase) -or $p -match '^[A-Z]:\\Program Files\\BMJ Software(\\|$)' -or $p -eq $hand) }); Assert-That ($odd.Count -eq 0) ('YUMRAM keeps its data in the YUMRAM folder, the VPN in ProgramData: {0}' -f ($odd -join '; '))

    # ---- 2
    $script:Yum.Config.Logging=$true; Write-YumLog 'a line for this test'; [void](Save-YumConfig)
    Add-YumGameSessionRecord -Record ([pscustomobject]@{Name='Made Up';Started=(Get-Date).ToString('o');Minutes=5})
    foreach($n in 'YUMRAM.log','config.json','game-sessions.json'){ Assert-That ([IO.File]::Exists((Join-Path $tmp $n))) ('{0} is in the YUMRAM folder.' -f $n) }

    # ---- 3
    $hits=New-Object Collections.Generic.List[string]
    foreach($d in 'Core','UI','App'){ foreach($f in [IO.Directory]::GetFiles((Join-Path $repo $d),'*.ps1','AllDirectories')){
        foreach($l in [IO.File]::ReadAllLines($f)){ if($l -notmatch '^\s*#' -and $l -match "(?i)(env:(LOCALAPPDATA|APPDATA)|GetFolderPath\('(Local)?ApplicationData'\))[^;]{0,60}yumram"){ $hits.Add([IO.Path]::GetFileName($f)+': '+$l.Trim().Substring(0,[math]::Min(140,$l.Trim().Length))) } } } }
    Assert-That ($hits.Count -eq 0) ('No third place for YUMRAM''s data in the code: {0}' -f ($hits -join ' || '))
    Write-Host 'PASS: DataPlacesTest'
}finally{
    $script:Yum.Config.Logging=$logWas; foreach($n in $old.Keys){ $script:Yum.$n=$old[$n] }
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
