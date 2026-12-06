#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
5.27.6: decides when YUMRAM's own scanner can replace ClamAV (user: "remove ClamAV once ours surpasses theirs").
Scans the same folder with both engines and reports what each one found, what only one found, time and memory.

  Malware folder  -> detection: ours must find at least what ClamAV finds.
  Clean folder    -> false alarms: ours must flag nothing (System32, Program Files).

  powershell -NoProfile -ExecutionPolicy Bypass -File Tools\Compare-ScanEngines.ps1 -Folder <dir> [-Clean] [-Report <file.csv>]

ClamAV runs with its official virus list only, so the comparison is ClamAV's work against YUMRAM's work.
#>
param([Parameter(Mandatory=$true)][string]$Folder,[switch]$Clean,[string]$Report='')
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'App\Bootstrap.ps1'); Initialize-YumConfig
if(-not [IO.Directory]::Exists($Folder) -and -not [IO.File]::Exists($Folder)){ throw "Not found: $Folder" }
function Get-KeyPath([string]$p){ $i=$p.IndexOf('>'); if($i -gt 0){ $p=$p.Substring(0,$i) }; return $p.ToLowerInvariant() }

# --- ClamAV (official list only) ---------------------------------------------------------------------------------------
$clam=$null
$c=Find-YumClamAv
if($c){
    $p=Get-YumClamAvPaths
    $dbs=@(Get-ChildItem -LiteralPath $p.Database -File | Where-Object { $_.Name -match '^(main|daily|bytecode)\.(cvd|cld)$' })
    $cargs=@('-r','--infected','--no-summary','--max-filesize=200M','--max-scansize=400M')+@($dbs | ForEach-Object { '--database='+$_.FullName })+@($Folder)
    $sw=[Diagnostics.Stopwatch]::StartNew()
    $psi=New-Object Diagnostics.ProcessStartInfo; $psi.FileName=$c.ClamScan; $psi.Arguments=(($cargs | ForEach-Object { '"{0}"' -f $_ }) -join ' ')
    $psi.UseShellExecute=$false; $psi.RedirectStandardOutput=$true; $psi.RedirectStandardError=$true; $psi.CreateNoWindow=$true
    $proc=[Diagnostics.Process]::Start($psi); $err=$proc.StandardError.ReadToEndAsync()
    $peak=0; $lines=New-Object Collections.Generic.List[string]
    while($null -ne ($l=$proc.StandardOutput.ReadLine())){ $lines.Add($l); try{ $proc.Refresh(); if($proc.PeakWorkingSet64 -gt $peak){ $peak=$proc.PeakWorkingSet64 } }catch{} }
    $proc.WaitForExit()
    $hits=@(ConvertFrom-YumClamScanOutput -Lines $lines.ToArray())
    $clam=[pscustomobject]@{Found=$hits;Seconds=[math]::Round($sw.Elapsed.TotalSeconds,1);PeakMB=[math]::Round($peak/1MB)}
}else{ Write-Host 'ClamAV is not installed - YUMRAM only.' }

# --- YUMRAM ------------------------------------------------------------------------------------------------------------
$before=[GC]::GetTotalMemory($true)
$sh=[hashtable]::Synchronized(@{Cancel=$false})
$y=Invoke-YumOwnScan -Targets @($Folder) -Shared $sh
$info=Get-YumScanEngineInfo
$yum=[pscustomobject]@{Found=@($y.Found);Seconds=$y.Seconds;Files=$y.Files;MB=[math]::Round(([Diagnostics.Process]::GetCurrentProcess().PeakWorkingSet64)/1MB)}

# --- Compare -----------------------------------------------------------------------------------------------------------
$cSet=@{}; if($clam){ foreach($h in $clam.Found){ $cSet[(Get-KeyPath $h.Path)]=$h.Threat } }
$ySet=@{}; foreach($h in $yum.Found){ $k=Get-KeyPath $h.Path; if(-not $ySet.ContainsKey($k)){ $ySet[$k]=$h.Threat } }
$both=@($cSet.Keys | Where-Object { $ySet.ContainsKey($_) }); $onlyC=@($cSet.Keys | Where-Object { -not $ySet.ContainsKey($_) }); $onlyY=@($ySet.Keys | Where-Object { -not $cSet.ContainsKey($_) })
Write-Host ''
Write-Host ('Folder: {0} ({1:N0} files)' -f $Folder,$yum.Files)
Write-Host ('YUMRAM engine: {0:N0} rules, {1:N0} hashes ({2} rules skipped as unsupported)' -f $info.Rules,$info.Hashes,$info.Skipped)
if($clam){ Write-Host ('ClamAV : {0,5} found  {1,7} s  peak {2} MB' -f $cSet.Count,$clam.Seconds,$clam.PeakMB) }
Write-Host ('YUMRAM : {0,5} found  {1,7} s  peak {2} MB (whole PowerShell process)' -f $ySet.Count,$yum.Seconds,$yum.MB)
if($clam){ Write-Host ('Both: {0}   only ClamAV: {1}   only YUMRAM: {2}' -f $both.Count,$onlyC.Count,$onlyY.Count) }
if($Clean){
    Write-Host $(if($ySet.Count -eq 0){'Clean folder: YUMRAM raised no false alarm.'}else{'Clean folder: YUMRAM FALSE ALARMS - fix or drop these rules:'})
    foreach($k in $onlyY+$both){ Write-Host ('  {0}  ({1})' -f $k,$ySet[$k]) }
}else{
    $verdict=if(-not $clam){'no ClamAV to compare with'}elseif($onlyC.Count -eq 0 -and $ySet.Count -ge $cSet.Count){'YUMRAM finds everything ClamAV finds here'}else{'ClamAV still finds files YUMRAM misses'}
    Write-Host ('Verdict: {0}' -f $verdict)
}
if($Report){
    $rows=@(); foreach($k in @($cSet.Keys+$ySet.Keys | Select-Object -Unique)){ $rows+=[pscustomobject]@{File=$k;ClamAV=[string]$cSet[$k];YUMRAM=[string]$ySet[$k]} }
    $rows | Export-Csv -LiteralPath $Report -NoTypeInformation -Encoding UTF8; Write-Host ('Report: {0}' -f $Report)
}
