#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# One-off, reads only: how many entries would change from "Your call" to "Careful" if a maker's name in an unsigned file no longer counts?
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'App\Bootstrap.ps1'); Initialize-YumConfig
. (Join-Path $root 'Core\Research.ps1')
$script:Yum.Config.Logging=$false; $script:Yum.Config['EnableOnlineResearch']=$false
$names=[bool]$env:GITHUB_ACTIONS
$scan=Invoke-YumNewSystemScan -MaxItems 500
$rows=@($scan.Records); 'records: {0}' -f $rows.Count
foreach($src in 'Process','Service'){
    $of=@($rows | Where-Object { [string]$_.Source -eq $src }); $change=@(); $labels=@{}
    foreach($r in $of){
        Limit-YumMicrosoftAdvice -Record $r; $say=(Get-YumRecordAdvice -Record $r).Label; $labels[$say]=1+[int]$labels[$say]
        if($say -ne 'Your call'){ continue }
        $path=[string]$r.Path; if($src -eq 'Service'){ $signed=[bool]$r.FileSigned }else{ $signed=($path -and (Get-YumFileProof -Path $path).Status -eq 'Valid') }
        if(-not $signed){ $change+=$r }
    }
    '{0}: {1} entries, now: {2}; would change: {3}' -f $src,$of.Count,(($labels.GetEnumerator() | Sort-Object Name | ForEach-Object { '{0} {1}' -f $_.Name,$_.Value }) -join ', '),$change.Count
    '{0}: different names that would change: {1}' -f $src,@($change | ForEach-Object { [string]$_.Name } | Sort-Object -Unique).Count
    if($names){ foreach($r in $change){ '  {0} | {1} | {2}' -f $r.Name,$r.Publisher,$r.Path } }
}
'Count finished.'
