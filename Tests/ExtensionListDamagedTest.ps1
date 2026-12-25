#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3: the daily list of harmful browser extensions, emptied or damaged on this PC. The update notices it (the copy no
# longer holds what its SHA-256 says) and downloads it again; until then the extension check works with the list that
# came with YUMRAM, never with an empty one; and when it can't be downloaded, YUMRAM says so. Everything comes from a
# made-up folder: no internet.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path $env:TEMP ('yum-extd-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp,"$tmp\pub","$tmp\conf" | Out-Null
$oldDir=$script:Yum.ConfigDirectory; $oldFile=$script:Yum.ConfigFile
$script:Yum.ConfigDirectory="$tmp\conf"; $script:Yum.ConfigFile="$tmp\conf\config.json"
try{
    $id={ param([int]$n) $s=''; for($k=0;$k -lt 32;$k++){ $s+=[string][char](97+(($n+$k*($n%7+1)) % 16)) }; $s }
    $ids=@(1..200 | ForEach-Object { & $id $_ } | Select-Object -Unique); Assert-That ($ids.Count -ge 105) 'Enough made-up IDs.'
    $shippedSet=Get-YumBadExtensionIds -Path (Join-Path $repoRoot 'Core\Rules\malicious-extensions.txt')
    $mine=@($ids | Where-Object { -not $shippedSet.Contains($_) } | Select-Object -First 1); Assert-That ($mine.Count -eq 1 -and $shippedSet.Count -ge 100) 'A made-up ID that the list in YUMRAM doesn''t hold.'
    $mine=[string]$mine[0]
    $pubList="$tmp\pub\yumram-extensions.txt"; $pubWhy="$tmp\pub\yumram-extension-reasons.txt"
    [IO.File]::WriteAllText($pubList,("# list`n"+($ids -join "`n")+"`n"))
    [IO.File]::WriteAllText($pubWhy,("# reasons`n"+((@($ids) | ForEach-Object { "$_ malware" }) -join "`n")+"`n"))
    $shaL=(Get-FileHash $pubList -Algorithm SHA256).Hash.ToLowerInvariant(); $shaW=(Get-FileHash $pubWhy -Algorithm SHA256).Hash.ToLowerInvariant()
    $rel=[pscustomobject]@{assets=@(
        [pscustomobject]@{name='yumram-extensions.txt';size=(Get-Item $pubList).Length;digest=('sha256:'+$shaL);browser_download_url=([Uri]$pubList).AbsoluteUri},
        [pscustomobject]@{name='yumram-extension-reasons.txt';size=(Get-Item $pubWhy).Length;digest=('sha256:'+$shaW);browser_download_url=([Uri]$pubWhy).AbsoluteUri})}
    $dest=Join-Path (Get-YumThreatDbFolder) 'extensions.txt'; $destWhy=Join-Path (Get-YumThreatDbFolder) 'extension-reasons.txt'
    $whole={ ((Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash -eq $shaL) -and (Get-YumBadExtensionIds).Contains($mine) }

    # 0. The helper by itself.
    Assert-That (-not (Test-YumListFileIs -Path $dest -Sha $shaL)) 'A file that isn''t there is not the list.'
    Assert-That ((Test-YumListFileIs -Path $pubList -Sha $shaL) -and (Test-YumListFileIs -Path $pubList -Sha $shaL.ToUpperInvariant())) 'The file with exactly that content is.'
    Assert-That (-not (Test-YumListFileIs -Path $pubList -Sha $shaW) -and -not (Test-YumListFileIs -Path $pubList -Sha '')) 'Another checksum, or none, is not.'

    # 1. Installed: exactly the published bytes; not downloaded again while it is whole.
    Assert-That ((Update-YumExtensionLists -Release $rel) -eq '' -and (& $whole)) 'The list is installed as published.'
    Assert-That (-not (Update-YumBadExtensionList -Release $rel) -and -not (Update-YumExtensionReasons -Release $rel)) 'While the copies are whole, nothing is downloaded again.'

    # 2. Emptied (as with YUMRAM closed). The check never works with an empty list; the update brings the daily one back.
    [IO.File]::WriteAllBytes($dest,(New-Object byte[] 0))
    $now=Get-YumBadExtensionIds
    Assert-That ($now.Count -ge 100 -and $now.Count -eq $shippedSet.Count -and -not $now.Contains($mine)) ('With the daily list emptied the check uses the list that came with YUMRAM ({0} IDs), never an empty one.' -f $now.Count)
    Assert-That ((Update-YumExtensionLists -Release $rel) -eq '' -and (& $whole)) 'The update notices the emptied list and downloads it again.'

    # 3. Not a list any more.
    [IO.File]::WriteAllText($dest,'something else')
    Assert-That ((Get-YumBadExtensionIds).Count -eq $shippedSet.Count) 'A file that is no list is not used either.'
    Assert-That ((Update-YumExtensionLists -Release $rel) -eq '' -and (& $whole)) 'It is downloaded again.'

    # 4. Cut short (fewer than 100 IDs left).
    [IO.File]::WriteAllText($dest,("# list`n"+(@($ids | Select-Object -First 40) -join "`n")+"`n"))
    Assert-That ((Get-YumBadExtensionIds).Count -eq $shippedSet.Count) 'A list cut short is not used.'
    Assert-That ((Update-YumExtensionLists -Release $rel) -eq '' -and (& $whole)) 'It is downloaded again.'

    # 5. One line taken out: still looks like a list, but it is not what was published.
    [IO.File]::WriteAllText($dest,("# list`n"+(@($ids | Where-Object { $_ -ne $mine }) -join "`n")+"`n"))
    Assert-That (-not (Get-YumBadExtensionIds).Contains($mine)) 'The line is really gone (the case being tried).'
    Assert-That ((Update-YumExtensionLists -Release $rel) -eq '' -and (& $whole)) 'The update notices one missing line and downloads the list again.'

    # 6. Gone altogether.
    [IO.File]::Delete($dest)
    Assert-That ((Get-YumBadExtensionIds).Count -eq $shippedSet.Count) 'Without a daily list the check uses the list that came with YUMRAM.'
    Assert-That ((Update-YumExtensionLists -Release $rel) -eq '' -and (& $whole)) 'It is downloaded again.'

    # 7. The reasons, emptied: downloaded again too.
    [IO.File]::WriteAllBytes($destWhy,(New-Object byte[] 0))
    Assert-That ((Update-YumExtensionReasons -Release $rel) -and (Get-FileHash -LiteralPath $destWhy -Algorithm SHA256).Hash -eq $shaW) 'The emptied list of reasons is downloaded again.'

    # 8. Emptied AND it can't be downloaded: YUMRAM says so, and the check still has a list.
    [IO.File]::WriteAllBytes($dest,(New-Object byte[] 0)); Rename-Item -LiteralPath $pubList -NewName 'away.txt'
    $why=Update-YumExtensionLists -Release $rel
    Assert-That ([string]$why -ne '') 'When the emptied list can''t be downloaded, the update says that it was not updated.'
    Assert-That ([string](Get-YumClamAvState).ExtListFailed -ne '') 'And YUMRAM remembers since when.'
    Assert-That ((Get-YumBadExtensionIds).Count -eq $shippedSet.Count) 'The check still works with the list that came with YUMRAM.'
    Rename-Item -LiteralPath "$tmp\pub\away.txt" -NewName 'yumram-extensions.txt'
    Assert-That ((Update-YumExtensionLists -Release $rel) -eq '' -and (& $whole) -and [string](Get-YumClamAvState).ExtListFailed -eq '') 'Once it can be downloaded again, it is, and the note is gone.'

    # 9. A published list that is not what its checksum says is still refused, and the whole copy stays.
    [IO.File]::AppendAllText($pubList,(('b'*32)+"`n"))
    $why=Update-YumExtensionLists -Release $rel
    Assert-That ((& $whole)) 'A download that doesn''t match its checksum is never needed while the copy is whole.'
    [IO.File]::WriteAllBytes($dest,(New-Object byte[] 0))
    $why=Update-YumExtensionLists -Release $rel
    Assert-That ([string]$why -match 'SHA-256' -and (Get-Item -LiteralPath $dest).Length -eq 0 -and (Get-YumBadExtensionIds).Count -eq $shippedSet.Count) 'A download that doesn''t match its checksum is refused; the check keeps the list that came with YUMRAM.'
}finally{
    $script:Yum.ConfigDirectory=$oldDir; $script:Yum.ConfigFile=$oldFile
    $script:YumBadExtSet=$null; $script:YumBadExtStamp=''
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host 'ExtensionListDamagedTest: PASS'
