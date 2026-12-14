#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.4 (GitHub #11): YUMRAM leaves Microsoft Defender and Windows Security Center intact, and never claims protection
# it does not have. Static checks over the shipped code and text; nothing is changed on this PC.
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
$code=@(Get-ChildItem -LiteralPath (Join-Path $repoRoot 'Core'),(Join-Path $repoRoot 'UI'),(Join-Path $repoRoot 'App'),(Join-Path $repoRoot 'Launcher') -Recurse -File -Include *.ps1,*.cs,*.xaml,*.cmd)
Assert-That ($code.Count -gt 50) ('Shipped code found ({0} files).' -f $code.Count)

# 1. Defender is never switched off or weakened: no Defender preference switched with a -Disable... parameter set to on,
#    no exclusions added. (Generic patterns: the exact commands would themselves be flagged by Windows' script scanning.)
$hits=@(foreach($f in $code){ $i=0; foreach($l in [IO.File]::ReadAllLines($f.FullName)){ $i++
    if($l -match '(?i)MpPreference' -and ($l -match '(?i)\s-Disable\w+\s+(\$true|1)\b' -or $l -match '(?i)\s-Exclusion\w*\s')){ '{0}:{1}: {2}' -f $f.Name,$i,$l.Trim() } } })
Assert-That ($hits.Count -eq 0) ("YUMRAM must never weaken Microsoft Defender:`n" + ($hits -join "`n"))
# 2. The Defender helper only accepts protections to turn on (or undo to the value you had); "off" values for the
#    real-time switches are not in its vocabulary.
$sa=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Admin\SystemAdmin.ps1'))
Assert-That (-not ($sa -match '(?i)-Disable\w+')) 'The administrator helper has no way to switch a Defender protection off.'

# 3. Windows Security Center is only read, never written: YUMRAM does not register as an antivirus (which would make
#    Windows turn Defender off).
$wsc=@(foreach($f in $code){ $t=[IO.File]::ReadAllText($f.FullName); if($t -match '(?i)WscRegister|WscUnRegister|wscapi\.dll|Set-CimInstance[^\r\n]*SecurityCenter|New-CimInstance[^\r\n]*SecurityCenter|SecurityCenter2[^\r\n]*\.Put\('){ $f.Name } })
Assert-That ($wsc.Count -eq 0) ('Windows Security Center must only be read: ' + ($wsc -join ', '))

# 4. No text claims real-time antivirus protection, anonymity or a country choice for the free VPN.
$claims='(?i)(real[- ]?time (antivirus|virus|malware) protection|full real[- ]?time|blocks? (viruses|malware) before (they|it) (run|open)|100\s*% (safe|protected)|completely (anonymous|protected)|stay anonymous|you are anonymous|hides your (location|country)|choose (a|any) country)'
$texts=@($code | Where-Object { $_.Extension -in '.ps1','.xaml' }) + @(Get-Item (Join-Path $repoRoot 'README.md'))
$bad=@(foreach($f in $texts){ $i=0; foreach($l in [IO.File]::ReadAllLines($f.FullName)){ $i++; $s=$l.Trim(); if($s.StartsWith('#')){ continue }; if($s -match $claims -and $s -notmatch '(?i)\b(not|no|never|without|isn''t|does not|cannot)\b'){ '{0}:{1}: {2}' -f $f.Name,$i,$s.Substring(0,[Math]::Min(160,$s.Length)) } } })
Assert-That ($bad.Count -eq 0) ("Claims YUMRAM cannot back up:`n" + ($bad -join "`n"))

# 5. The page that says what YUMRAM does and does not protect exists, is linked, and keeps its key statements.
$pm=Join-Path $repoRoot 'Docs\PROTECTION.md'; Assert-That ([IO.File]::Exists($pm)) 'Docs\PROTECTION.md exists.'
$pt=[IO.File]::ReadAllText($pm)
foreach($k in 'not a\s+real-time antivirus','keep \*\*Microsoft Defender\*\*','Not anonymity','No split tunnelling','MVI','partly checked','last known good'){ Assert-That ($pt -match $k) ('PROTECTION.md must say: {0}' -f $k) }
Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'README.md')).Contains('Docs/PROTECTION.md')) 'The README links PROTECTION.md.'
Assert-That (-not ([IO.File]::ReadAllText((Join-Path $repoRoot 'README.md')) -match '(?i)ClamAV virus scanner\*\* \(open source')) 'The README no longer describes ClamAV as built in.'
# 5.28.9 (QA claim check): the hosts block uses ad and tracker lists (Peter Lowe's, AdAway) - it is never called a malware
# block. (The 1.1.1.2 / Quad9 DNS choices and the free VPN's DNS really do block malware; those texts are not about it.)
$adTexts=@(@('UI\Xaml\Vpn.xaml','ToolTip="Blocks about 10,000 known ad and tracking sites in every browser'),
    @('UI\SecurityPage.ps1',"(Peter Lowe's and AdAway - about 10,000 known ad and tracking sites)"),
    @('Core\Dns.ps1',"How it works: YUMRAM adds about 10,000 known ad and tracking sites to Windows'' hosts file"))
foreach($a in $adTexts){ Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot $a[0])).Contains($a[1])) ('{0} says: {1}' -f $a[0],$a[1]) }
$adClaims=@(foreach($f in @($code)+@(Get-ChildItem -LiteralPath $repoRoot -File -Filter *.md)+@(Get-ChildItem -LiteralPath (Join-Path $repoRoot 'Docs') -Recurse -File -Filter *.md)){ $i=0; foreach($l in [IO.File]::ReadAllLines($f.FullName)){ $i++
    if($l -match '(?i)\b(ad|ads|tracking|tracker|trackers)\b[^.]{0,40}\bmalware\b|\bhosts\b[^.]{0,80}\bmalware\b'){ '{0}:{1}: {2}' -f $f.Name,$i,$l.Trim() } } })
# 5.28.9 (QA): the Defender boost is not offered since 5.28.8 (only an earlier boost can be undone) - no doc sells it.
foreach($d in 'README.md','Docs\PROTECTION.md'){ $dt=[IO.File]::ReadAllText((Join-Path $repoRoot $d))
    Assert-That (-not ($dt -match '(?i)Defender boost &|turns on the stronger Microsoft Defender|its Defender boost only turns')) ('{0} still offers the Defender boost as a feature.' -f $d) }
Assert-That ($adClaims.Count -eq 0) ('The ad and tracker block is called a malware block: ' + ($adClaims -join ' | '))
'ProtectionClaimsTest passed (Defender never weakened, Security Center only read, no unsupported claims, PROTECTION.md linked).'
