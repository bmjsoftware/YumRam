#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# The daily lists' checksum file: the line of the zip stays exactly as the installed versions look for it, and the lines
# of the two extension lists come under it. Everything is a made-up folder: no internet, nothing published.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tool=Join-Path $repoRoot 'Tools\Add-ExtensionChecksums.ps1'
$tmp=Join-Path $env:TEMP ('yum-extsum-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp,"$tmp\pub","$tmp\part","$tmp\none","$tmp\bad" | Out-Null
try{
    # How the installed versions find the zip's checksum: this very expression, read out of the program's own file.
    $src=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\ClamAv.ps1'))
    $find='(?m)^([0-9a-fA-F]{64})\s+\*?yumram-threat-db\.zip\s*$'
    Assert-That ($src.Contains("-match '$find'")) 'The program looks for the line of the zip with the expression this test uses.'

    [IO.File]::WriteAllText("$tmp\pub\yumram-extensions.txt","# list`n"+('a'*32)+"`n")
    [IO.File]::WriteAllText("$tmp\pub\yumram-extension-reasons.txt","# reasons`n"+('a'*32)+" malware`n")
    [IO.File]::WriteAllText("$tmp\pub\yumram-threat-db.zip",'not a real one')
    $zipSha=(Get-FileHash "$tmp\pub\yumram-threat-db.zip" -Algorithm SHA256).Hash.ToLowerInvariant()
    $plain=("{0}  yumram-threat-db.zip`n" -f $zipSha)   # as Tools\Build-ThreatDb.ps1 writes it
    Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'Tools\Build-ThreatDb.ps1')).Contains('("{0}  yumram-threat-db.zip`n" -f $h)')) 'The daily build writes the zip''s line the way this test starts from.'
    $sum="$tmp\pub\yumram-threat-db.sha256"; [IO.File]::WriteAllText($sum,$plain)

    # 1. Both lists built today.
    $out=@(& $tool -Dir "$tmp\pub")
    $text=[IO.File]::ReadAllText($sum)
    Assert-That ($out.Count -eq 3 -and $text.StartsWith($plain)) 'Three lines; the line of the zip is the first and unchanged, byte for byte.'
    Assert-That ($text -match $find -and $Matches[1] -eq $zipSha) 'An installed version still finds the zip''s checksum, and it is the same one.'
    Assert-That (@([regex]::Matches($text,$find)).Count -eq 1) 'It finds exactly one such line.'
    Assert-That ($out[1] -eq ((Get-FileHash "$tmp\pub\yumram-extensions.txt" -Algorithm SHA256).Hash.ToLowerInvariant()+'  yumram-extensions.txt') -and $out[2] -eq ((Get-FileHash "$tmp\pub\yumram-extension-reasons.txt" -Algorithm SHA256).Hash.ToLowerInvariant()+'  yumram-extension-reasons.txt')) 'Each list''s line holds that file''s SHA-256.'
    Assert-That (-not $text.Contains("`r") -and $text.EndsWith("`n") -and -not $text.Contains("`n`n")) 'Line ends as before, no empty line.'
    [void](& $tool -Dir "$tmp\pub"); Assert-That ([IO.File]::ReadAllText($sum) -eq $text) 'Run twice: the same file.'

    # 2. A list that was not built today keeps the line of the published one; one that was never published gets none.
    [IO.File]::WriteAllText("$tmp\part\yumram-threat-db.sha256",$plain)
    $keep=[pscustomobject]@{assets=@([pscustomobject]@{name='yumram-extensions.txt';digest=('sha256:'+('a'*64))})}
    $out=@(& $tool -Dir "$tmp\part" -Published $keep 6>$null)
    Assert-That ($out.Count -eq 2 -and $out[0] -eq $plain.TrimEnd() -and $out[1] -eq (('a'*64)+'  yumram-extensions.txt')) 'A list not built today keeps the line of the published one.'
    [IO.File]::WriteAllText("$tmp\none\yumram-threat-db.sha256",$plain)
    $out=@(& $tool -Dir "$tmp\none" 6>$null)
    Assert-That ($out.Count -eq 1 -and [IO.File]::ReadAllText("$tmp\none\yumram-threat-db.sha256") -eq $plain) 'With no list at all the file stays exactly as it was.'

    # 3. Without the line of the zip nothing is written.
    [IO.File]::WriteAllText("$tmp\bad\yumram-threat-db.sha256","something else`n")
    $threw=$false; try{ [void](& $tool -Dir "$tmp\bad") }catch{ $threw=$true }
    Assert-That ($threw -and [IO.File]::ReadAllText("$tmp\bad\yumram-threat-db.sha256") -eq "something else`n") 'A checksum file without the zip''s line stops the step and is left alone.'

    # 4. The daily build does it after the signature and just before publishing.
    $wf=[IO.File]::ReadAllText((Join-Path $repoRoot '.github\workflows\threat-db.yml'))
    Assert-That ($wf.IndexOf('Add-ExtensionChecksums.ps1') -gt $wf.IndexOf('No signature - nothing is published') -and $wf.IndexOf('Add-ExtensionChecksums.ps1') -lt $wf.IndexOf('gh release upload')) 'The daily build adds the lines just before publishing.'
}finally{
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host 'ExtensionChecksumsTest: PASS'
