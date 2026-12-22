#requires -Version 5.1
# 5.22.1: browser extension audit (fake browser profile), broken shortcuts and empty folders (temp folder), tidy removal,
# battery / drive health readings, more app caches and the health reminder switch.
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
$tmp=Join-Path $env:TEMP ('yum-hxt-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
try{
    # 1. Browser extensions: one from the Chrome Web Store, one sideloaded with a localized name.
    $ud=Join-Path $tmp 'User Data'; $a=Join-Path $ud 'Default\Extensions\aaaa\1.0'; $b=Join-Path $ud 'Default\Extensions\bbbb\2.0'
    New-Item -ItemType Directory $a,$b,(Join-Path $b '_locales\en') | Out-Null
    # Real manifests are UTF-8 without a BOM - names with ™ or — must read correctly (bug found on a real PC).
    [IO.File]::WriteAllText((Join-Path $a 'manifest.json'),('{"name":"Good Blocker'+[char]0x2122+' '+[char]0x2014+' test","version":"1.0","update_url":"https://clients2.google.com/service/update2/crx"}'),(New-Object Text.UTF8Encoding $false))
    '{"name":"__MSG_appName__","version":"2.0","default_locale":"en"}' | Set-Content (Join-Path $b 'manifest.json') -Encoding UTF8
    '{"appName":{"message":"Shady Coupons"}}' | Set-Content (Join-Path $b '_locales\en\messages.json') -Encoding UTF8
    # 5.29.3 (Q-012): the browser's own list says which ones are installed.
    [IO.File]::WriteAllText((Join-Path $ud 'Default\Preferences'),'{"extensions":{"settings":{"aaaa":{"state":1},"bbbb":{"state":1}}}}',(New-Object Text.UTF8Encoding $false))
    $x=@(Get-YumBrowserExtensions -Roots @{Chrome=$ud})
    Assert-That ($x.Count -eq 2) ("Two extensions found: {0}" -f $x.Count)
    Assert-That (@($x | Where-Object { $_.Name -eq ('Good Blocker'+[char]0x2122+' '+[char]0x2014+' test') }).Count -eq 1) ('UTF-8 names read correctly: {0}' -f (($x | ForEach-Object Name) -join ' | '))
    $side=@($x | Where-Object { -not $_.FromStore })
    Assert-That ($side.Count -eq 1 -and $side[0].Name -eq 'Shady Coupons') ("Sideloaded one found with its real name: {0}" -f (($side | ForEach-Object Name) -join ','))
    $rows=@(ConvertTo-YumExtensionRows -Extensions $x)
    # 5.28.6 (GitHub #38): the summary is Info, so one sideloaded extension counts once (its own Warning line).
    Assert-That ($rows.Count -eq 2 -and $rows[0].State -eq 'Info' -and $rows[1].State -eq 'Warning' -and $rows[1].StateText -eq 'Not from store' -and $rows[1].Action -eq 'openloc') 'Summary line + one warning line with Show its folder.'
    Assert-That (@($rows | Where-Object { $_.State -in 'Bad','Warning' }).Count -eq 1) 'One sideloaded extension is counted once.'
    # 5.27.8: known-malicious extensions (MalExt Sentry list) are "Fix this", even from the store.
    $good=@($x | Where-Object { $_.FromStore })[0]
    $bad=New-Object 'System.Collections.Generic.HashSet[string]'; [void]$bad.Add([string]$good.Id)
    $rows2=@(ConvertTo-YumExtensionRows -Extensions $x -BadIds $bad -Reasons @{([string]$good.Id)='malware'})
    Assert-That ($rows2[0].State -eq 'Bad' -and $rows2[0].Text -match 'Known malicious') ('A listed extension is Fix this: {0}' -f $rows2[0].Name)
    $shipped=Get-YumBadExtensionIds -Path (Join-Path $repoRoot 'Core\Rules\malicious-extensions.txt')
    Assert-That ($shipped.Count -ge 1000) ('The shipped list loads: {0} IDs' -f $shipped.Count)
    Assert-That ((Test-YumBadExtensionListText -Text ("# c`nabcdefghijklmnopabcdefghijklmnop`n")) -eq 1 -and (Test-YumBadExtensionListText -Text ("abcdefghijklmnopabcdefghijklmnop`n<script>")) -eq 0) 'A downloaded list must hold only extension IDs.'
    Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Rules\malicious-extensions.txt')) -match 'CC BY 4\.0' ) 'The list keeps its CC BY 4.0 credit.'

    # 2. Broken shortcuts.
    Assert-That (Test-YumBrokenShortcut -Target 'C:\Definitely\Not\Here\app.exe') 'Missing local program = broken.'
    Assert-That (-not (Test-YumBrokenShortcut -Target (Join-Path $env:windir 'notepad.exe'))) 'Existing program = fine.'
    foreach($t in '','https://example.com','\\server\share\app.exe','shell:AppsFolder\x'){ Assert-That (-not (Test-YumBrokenShortcut -Target $t)) "Not called broken: '$t'" }
    $lf=Join-Path $tmp 'links'; New-Item -ItemType Directory $lf | Out-Null
    $sh=New-Object -ComObject WScript.Shell
    $l1=$sh.CreateShortcut((Join-Path $lf 'Gone.lnk')); $l1.TargetPath='C:\YumGone\nothing.exe'; $l1.Save()
    $l2=$sh.CreateShortcut((Join-Path $lf 'Notepad.lnk')); $l2.TargetPath=(Join-Path $env:windir 'notepad.exe'); $l2.Save()
    $bs=@(Find-YumBrokenShortcuts -Folders @($lf))
    Assert-That ($bs.Count -eq 1 -and $bs[0].Name -eq 'Gone') ("Only the dead shortcut: {0}" -f (($bs | ForEach-Object Name) -join ','))

    # 3. Empty folders: a\b (empty) counts, c has a file, AppData and dot-folders are never offered.
    $ef=Join-Path $tmp 'ef'; New-Item -ItemType Directory "$ef\a\b","$ef\c","$ef\AppData\x","$ef\.cache\y" | Out-Null; 'x' | Set-Content "$ef\c\file.txt"
    $e=@(Find-YumEmptyFolders -Path $ef)
    Assert-That ($e.Count -eq 1 -and $e[0].Name -eq 'a') ("Only 'a' (with its empty sub-folder) is offered: {0}" -f (($e | ForEach-Object Name) -join ','))

    # 4. Tidy removal (temp only, no Recycle Bin): removes the ticked ones, skips a folder that got a file.
    $rows=@($bs[0] | Select-Object *,@{n='Selected';e={$true}})+@($e[0] | Select-Object *,@{n='Selected';e={$true}})
    $r=Remove-YumTidyItems -Rows $rows -NoRecycleBin
    Assert-That ($r.Removed -eq 2 -and -not (Test-Path "$ef\a") -and -not (Test-Path (Join-Path $lf 'Gone.lnk')) -and (Test-Path (Join-Path $lf 'Notepad.lnk'))) ('Ticked items removed, others kept: {0}' -f $r.Removed)

    # 5. Hardware readings (live, read-only).
    $bh=Get-YumBatteryHealth; if($null -ne $bh){ Assert-That ($bh.Percent -ge 0 -and $bh.Percent -le 100 -and $bh.DesignWh -gt 0) 'Battery health in range.' }
    $dh=@(Get-YumDriveHealth); Assert-That ($dh.Count -ge 1 -and [string]$dh[0].Health) 'Drive health read.'
    # 5.29.3 (Q-063): healthy only when Windows says so.
    $mkd={ param($H,$W=$null,$L=@('D:')) Get-YumDriveHealthItem -Drive ([pscustomobject]@{Letters=$L;Name='Zz';Media='SSD';Health=$H;Status='';SizeGB=1;Wear=$W;TempC=$null}) }
    foreach($h in 'Unknown','','5'){ $i=& $mkd $h; Assert-That ($i.State -eq 'Info' -and $i.Name -match 'not known' -and $i.Name -match 'D:' -and $i.Advice -match 'backup') ("Health '{0}' is not healthy: {1}" -f $h,$i.Name) }
    Assert-That ((& $mkd 'Healthy').State -eq 'Good' -and (& $mkd 'Healthy' 90).State -eq 'Warning' -and (& $mkd 'Unknown' 90).State -eq 'Warning' -and (& $mkd 'Warning').State -eq 'Warning') 'Healthy and worn drives as before.'
    Assert-That ((& $mkd 'Unhealthy').State -eq 'Bad' -and (& $mkd 'Unhealthy' $null @()).Name -match 'failing' -and (& $mkd 'Unknown' $null @()).Name -eq 'Drive health not known: Zz') 'A failing drive stays red.'

    # 6. More app caches (BleachBit-derived) are listed; nothing from Claude Code's own data.
    $ac=(Get-YumDiskJunkCategories | Where-Object Key -eq 'AppCache').Roots
    Assert-That (@($ac | Where-Object { $_ -like '*Slack\Cache' }).Count -eq 1 -and @($ac | Where-Object { $_ -like '*Java\Deployment\cache' }).Count -ge 1) 'Slack and Java caches are included.'
    Assert-That (@($ac | Where-Object { $_ -match '\\\.claude\\' -or $_ -match 'claude-cli' }).Count -eq 0) 'Claude Code data is never offered.'

    # 7. Health reminder switch exists.
    Assert-That ([bool](Get-Command Invoke-YumHealthReminder -ErrorAction SilentlyContinue)) 'Health reminder is wired.'
}finally{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
Write-Host ("HardwareExtensionsTidyTest passed. Battery: {0}; drives: {1}." -f $(if($bh){'{0}% of new' -f $bh.Percent}else{'none'}),(($dh | ForEach-Object { $_.Name+' '+$_.Health }) -join ', '))
