#requires -Version 5.1
# 5.27.8 (audit): "Remove YUMRAM and its settings" must remove every file and folder YUMRAM writes next to itself.
# Every name the code joins to the settings folder has to be in the launcher's OwnFiles / OwnDirs (or OwnFilePatterns),
# and uninstall must stop and remove YUMRAM's own VPN tunnels and forget the free VPN's device.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}

$cs=[IO.File]::ReadAllText((Join-Path $root 'Launcher\YumramLauncher.cs'))
function Get-CsList([string]$Name){
    $m=[regex]::Match($cs,'static readonly string\[\] '+$Name+' = \{([^}]*)\}')
    if(-not $m.Success){ throw "$Name not found in YumramLauncher.cs" }
    return @([regex]::Matches($m.Groups[1].Value,'"([^"]+)"') | ForEach-Object { $_.Groups[1].Value.ToLowerInvariant() })
}
$files=Get-CsList 'OwnFiles'; $dirs=Get-CsList 'OwnDirs'; $patterns=Get-CsList 'OwnFilePatterns'

# Names joined to the settings folder anywhere in the code: Join-Path $script:Yum.ConfigDirectory 'x' and
# Join-Path ([string]$script:Yum.ConfigDirectory) 'x'. Only the first part counts (threat-db\file -> threat-db).
$names=New-Object System.Collections.Generic.HashSet[string]
$rx=[regex]"Join-Path\s+\(?(\[string\])?\`$script:Yum\.ConfigDirectory\)?\s+'([^']+)'"
foreach($f in @(Get-ChildItem -LiteralPath (Join-Path $root 'Core'),(Join-Path $root 'UI'),(Join-Path $root 'App') -Recurse -File -Filter *.ps1)){
    foreach($m in $rx.Matches([IO.File]::ReadAllText($f.FullName))){ [void]$names.Add(($m.Groups[2].Value -split '[\\/]')[0].ToLowerInvariant()) }
}
Assert-That ($names.Count -ge 20) ('Expected many settings-folder names, found {0} - the pattern no longer matches the code' -f $names.Count)
$missing=@(foreach($n in $names){ if($files -contains $n -or $dirs -contains $n){ continue }; if(@($patterns | Where-Object { $n -like $_ }).Count){ continue }; $n })
Assert-That ($missing.Count -eq 0) ('Uninstall would leave these behind - add them to OwnFiles/OwnDirs in Launcher\YumramLauncher.cs: {0}' -f ($missing -join ', '))

# Data seen in a real settings folder that the code builds without a literal name.
foreach($n in 'warp-device.dat','wireguard-tunnels.json','disk-usage-last.json','license'){ Assert-That ($files -contains $n) ('OwnFiles is missing {0}' -f $n) }
foreach($n in 'threat-db','uninstall-backups','scan-quarantine'){ Assert-That ($dirs -contains $n) ('OwnDirs is missing {0}' -f $n) }
Assert-That ($patterns -contains 'icon-*.ico') 'Themed icons (icon-<colour>.ico) must be removed'

# The VPN: tunnels stopped and removed, the free VPN's device forgotten, a declined prompt explained.
Assert-That ($cs -match 'RemoveVpn\(rootFull') 'Uninstall must call RemoveVpn'
Assert-That ($cs -match "YumTunnel\$\*" -and $cs -match "sc\.exe'?\)? delete") 'Uninstall must stop and delete the YumTunnel services'
Assert-That ($cs -match 'Remove-YumWarpRegistration') 'Uninstall must forget the free VPN device at Cloudflare'
Assert-That ($cs -match 'administrator prompt was declined') 'A declined administrator prompt must be explained'
# The release package's files are removed too.
$rel=[IO.File]::ReadAllText((Join-Path $root 'Tools\Build-Release.ps1'))
foreach($n in 'README.md','CHANGELOG.md','LICENSE'){ if($rel -match [regex]::Escape("'"+$n+"'")){ Assert-That ($files -contains $n.ToLowerInvariant()) ('The release ships {0} but uninstall does not remove it' -f $n) } }
'UninstallListTest passed ({0} settings-folder names checked)' -f $names.Count
