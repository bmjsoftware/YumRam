#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-108): when GitHub's API turns YUMRAM down, the browser extension list is updated the second way too, with its
# SHA-256, and when it can't be, YUMRAM says so instead of "current". Everything comes from a made-up folder: no internet.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path $env:TEMP ('yum-ext2-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp,"$tmp\pub","$tmp\conf" | Out-Null
$oldDir=$script:Yum.ConfigDirectory; $oldFile=$script:Yum.ConfigFile; $oldApi=$script:YumThreatDbApi
$script:Yum.ConfigDirectory="$tmp\conf"; $script:Yum.ConfigFile="$tmp\conf\config.json"
try{
    # ---- 1. The checksum file as it is published
    $id={ param([int]$n) $s=''; for($k=0;$k -lt 32;$k++){ $s+=[string][char](97+(($n+$k*($n%7+1)) % 16)) }; $s }
    $ids=@(1..200 | ForEach-Object { & $id $_ } | Select-Object -Unique); Assert-That ($ids.Count -ge 100) 'Enough made-up IDs.'
    [IO.File]::WriteAllText("$tmp\pub\yumram-extensions.txt",("# list`n"+($ids -join "`n")+"`n"))
    [IO.File]::WriteAllText("$tmp\pub\yumram-extension-reasons.txt",("# reasons`n"+((@($ids) | ForEach-Object { "$_ malware" }) -join "`n")+"`n"))
    [IO.File]::WriteAllText("$tmp\pub\yumram-threat-db.zip",'not a real one')
    $zipSha=(Get-FileHash "$tmp\pub\yumram-threat-db.zip" -Algorithm SHA256).Hash.ToLowerInvariant()
    $sum="$tmp\pub\yumram-threat-db.sha256"; $plain=("{0}  yumram-threat-db.zip`n" -f $zipSha); [IO.File]::WriteAllText($sum,$plain)
    $out=@(& (Join-Path $repoRoot 'Tools\Add-ExtensionChecksums.ps1') -Dir "$tmp\pub"); Assert-That ($out.Count -eq 3) 'Three lines: the zip and the two lists.'
    $text=[IO.File]::ReadAllText($sum); Assert-That ($text -match '(?m)^([0-9a-fA-F]{64})\s+\*?yumram-threat-db\.zip\s*$' -and $Matches[1] -eq $zipSha) 'Versions 5.28.3 to 5.29.2 still find the line of the zip.'
    [void](& (Join-Path $repoRoot 'Tools\Add-ExtensionChecksums.ps1') -Dir "$tmp\pub"); Assert-That ([IO.File]::ReadAllText($sum) -eq $text) 'Run twice: the same file.'
    New-Item -ItemType Directory "$tmp\part" | Out-Null; [IO.File]::WriteAllText("$tmp\part\yumram-threat-db.sha256",$plain)
    $keep=[pscustomobject]@{assets=@([pscustomobject]@{name='yumram-extensions.txt';digest=('sha256:'+('a'*64))})}
    $out=@(& (Join-Path $repoRoot 'Tools\Add-ExtensionChecksums.ps1') -Dir "$tmp\part" -Published $keep 6>$null); Assert-That ($out.Count -eq 2 -and $out[1] -eq (('a'*64)+'  yumram-extensions.txt')) 'A list not built today keeps the line of the published one.'
    $wf=[IO.File]::ReadAllText((Join-Path $repoRoot '.github\workflows\threat-db.yml')); Assert-That ($wf.IndexOf('Add-ExtensionChecksums.ps1') -gt $wf.IndexOf('No signature - nothing is published') -and $wf.IndexOf('Add-ExtensionChecksums.ps1') -lt $wf.IndexOf('gh release upload')) 'The daily build does it just before publishing.'
    'Checksum file: OK'

    # ---- 2. The list the second way
    $base=([Uri]"$tmp\pub").AbsoluteUri; $rel=ConvertFrom-YumListChecksums -Text $text -Base $base
    Assert-That (@($rel.assets).Count -eq 3 -and @((ConvertFrom-YumListChecksums -Text ("{0}  other.exe`n" -f ('b'*64)) -Base $base).assets).Count -eq 0) 'Only the files YUMRAM knows.'
    Assert-That ((Update-YumExtensionLists -Release $rel) -eq '') 'Updated.'
    Assert-That ([IO.File]::ReadAllText((Get-YumBadExtensionListPath)) -eq [IO.File]::ReadAllText("$tmp\pub\yumram-extensions.txt") -and (Get-YumBadExtensionListPath) -like "$tmp\*") 'The new list is in use.'
    Assert-That ((Get-YumExtListFailedHours) -eq 0 -and $null -eq (Get-YumExtListNoteRow)) 'Nothing to say.'
    [IO.File]::AppendAllText("$tmp\pub\yumram-extensions.txt",('p'*32)+"`n"); $bad=ConvertFrom-YumListChecksums -Text ($text -replace '(?m)^[0-9a-f]{64}(  yumram-extensions\.txt)$',(('c'*64)+'$1')) -Base $base
    $why=Update-YumExtensionLists -Release $bad; Assert-That ($why -match 'SHA-256' -and [IO.File]::ReadAllText((Get-YumBadExtensionListPath)) -notmatch ('p'*32)) ('A list that doesn''t match its checksum is refused, and said: {0}' -f $why)
    $why=Update-YumExtensionLists -Release (ConvertFrom-YumListChecksums -Text $plain -Base $base); Assert-That ($why -match 'no checksum') 'No line for it (as published until now): said.'
    $first=[string](Get-YumClamAvState).ExtListFailed; Assert-That ((Get-YumExtListFailedHours) -gt 0 -and $null -eq (Get-YumExtListNoteRow)) 'It is tried again sooner; no line on the page in the first two days.'
    [void](Update-YumExtensionLists -Release $bad); Assert-That ([string](Get-YumClamAvState).ExtListFailed -eq $first) 'The first failure counts.'
    $row=Get-YumExtListNoteRow -Now (Get-Date).AddDays(3).AddMinutes(5); Assert-That ($row.State -eq 'Warning' -and $row.StateText -eq 'Old list' -and $row.Text -match 'for 3 days') ('After that the Security page says it: {0}' -f $row.Text)
    [void](Update-YumExtensionLists -Release $rel 3>$null); $ok=ConvertFrom-YumListChecksums -Text ("{0}  yumram-extensions.txt`n" -f (Get-FileHash "$tmp\pub\yumram-extensions.txt" -Algorithm SHA256).Hash) -Base $base
    Assert-That ((Update-YumExtensionLists -Release $ok) -eq '' -and (Get-YumExtListFailedHours) -eq 0) 'Works again: the note is gone.'
    'Second way: OK'

    # ---- 3. The whole update with an API that turns YUMRAM down: the message says what was not updated
    function Invoke-RestMethod { throw 'The remote server returned an error: (403) Forbidden.' }
    function Get-YumThreatDbInfo { [pscustomobject]@{Version='made up';RuleFiles=7;Hashes=0;Built=(Get-Date).ToString('o')} }
    $script:YumThreatDbApi="$tmp\pub"   # not a GitHub address, so the second way reads from this folder
    Set-YumClamAvState -Values @{ThreatDbSha=$zipSha}
    [IO.File]::WriteAllText($sum,$plain); $r=Update-YumThreatDb
    Assert-That ($r.Success -and $r.Message -match 'is current' -and $r.Message -match 'list of harmful browser extensions was not updated: GitHub gave no checksum') ('Not only "current": {0}' -f $r.Message)
    [void](& (Join-Path $repoRoot 'Tools\Add-ExtensionChecksums.ps1') -Dir "$tmp\pub"); $r=Update-YumThreatDb
    Assert-That ($r.Success -and $r.Message -match 'is current' -and $r.Message -notmatch 'not updated' -and [IO.File]::ReadAllText((Get-YumBadExtensionListPath)) -match ('p'*32)) ('With the checksum the list comes the second way too: {0}' -f $r.Message)
    $sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1')); Assert-That ($sp -match 'Get-YumExtListNoteRow' -and $sp -match '-ge 24 -or \(Get-YumExtListFailedHours\) -gt 0') 'The page shows the note, and the daily update tries again after six hours.'
    'Whole update: OK'
}finally{ $script:YumThreatDbApi=$oldApi; $script:Yum.ConfigDirectory=$oldDir; $script:Yum.ConfigFile=$oldFile; Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'ExtensionListBothWaysTest passed: the extension list comes both ways, and an old one is said.'
