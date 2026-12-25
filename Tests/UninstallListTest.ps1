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
$dirs+=@('diagnostics','runtime')   # 5.29.3: emptied by the names of YUMRAM's files in them (Tests\UninstallSharedFolderTest.ps1)

# Names joined to the settings folder anywhere in the code: Join-Path $script:Yum.ConfigDirectory 'x' and
# Join-Path ([string]$script:Yum.ConfigDirectory) 'x'. Only the first part counts (threat-db\file -> threat-db).
$names=New-Object System.Collections.Generic.HashSet[string]
$rx=[regex]"Join-Path\s+\(?(\[string\])?\`$script:Yum\.ConfigDirectory\)?\s+'([^']+)'"
foreach($f in @(Get-ChildItem -LiteralPath (Join-Path $root 'Core'),(Join-Path $root 'UI'),(Join-Path $root 'App') -Recurse -File -Filter *.ps1)){
    foreach($m in $rx.Matches([IO.File]::ReadAllText($f.FullName))){ [void]$names.Add(($m.Groups[2].Value -split '[\\/]')[0].ToLowerInvariant()) }
}
Assert-That ($names.Count -ge 20) ('Expected many settings-folder names, found {0} - the pattern no longer matches the code' -f $names.Count)
# 5.28.6 (GitHub #39): names built from a settings-folder path were missed - threat-db.previous and threat-db.new come from
# $d=Join-Path ... 'threat-db' (or a function returning it) followed by $d+'.previous'; config.damaged-<time>.json and
# cpu-profile-test-<game>.json from ('name-{0}.json' -f ...). A {n} placeholder becomes * and must match a pattern.
$cfgJoin="Join-Path\s+\(?(?:\[string\])?\`$script:Yum\.ConfigDirectory\)?\s+"
$rxFmt=[regex]($cfgJoin+"\('([^']+)'\s+-f")
$rxVarJoin=[regex]('\$(\w+)\s*=\s*'+$cfgJoin+"'([^'\\]+)'")
$built=New-Object System.Collections.Generic.HashSet[string]
$srcFiles=@(Get-ChildItem -LiteralPath (Join-Path $root 'Core'),(Join-Path $root 'UI'),(Join-Path $root 'App') -Recurse -File -Filter *.ps1)
$fnName=@{}   # function -> settings-folder name it returns
foreach($f in $srcFiles){
    $t=[IO.File]::ReadAllText($f.FullName)
    foreach($m in $rxFmt.Matches($t)){ [void]$built.Add((($m.Groups[1].Value -split '[\\/]')[0] -replace '\{\d+(:[^}]*)?\}','*').ToLowerInvariant()) }
    foreach($fm in [regex]::Matches($t,'(?ms)^function\s+([\w-]+)\s*\{(.*?)^\}')){
        $vj=$rxVarJoin.Match($fm.Groups[2].Value)
        if($vj.Success -and $fm.Groups[2].Value -match ('return\s+\$'+$vj.Groups[1].Value+'\b')){ $fnName[$fm.Groups[1].Value]=$vj.Groups[2].Value.ToLowerInvariant() }
    }
}
foreach($f in $srcFiles){
    $t=[IO.File]::ReadAllText($f.FullName)
    # Each "$var + 'suffix'" is read with the latest assignment of $var before it in the same file.
    $assign=New-Object System.Collections.Generic.List[object]
    foreach($m in $rxVarJoin.Matches($t)){ $assign.Add([pscustomobject]@{At=$m.Index;Var=$m.Groups[1].Value;Name=$m.Groups[2].Value.ToLowerInvariant()}) }
    foreach($fn in $fnName.Keys){ foreach($m in [regex]::Matches($t,'\$(\w+)\s*=\s*'+[regex]::Escape($fn)+'\b')){ $assign.Add([pscustomobject]@{At=$m.Index;Var=$m.Groups[1].Value;Name=$fnName[$fn]}) } }
    foreach($m in [regex]::Matches($t,"\`$(\w+)\s*\+\s*'([^']+)'")){
        $a=@($assign | Where-Object { $_.Var -eq $m.Groups[1].Value -and $_.At -lt $m.Index } | Sort-Object At | Select-Object -Last 1)
        if($a.Count){ [void]$built.Add(((($a[0].Name+$m.Groups[2].Value) -split '[\\/]')[0]).ToLowerInvariant()) }   # only the first part counts
    }
}
Assert-That ($built.Contains('threat-db.previous') -and $built.Contains('threat-db.new')) ('Names built with + are found (threat-db.previous, threat-db.new); found: {0}' -f (@($built) -join ', '))
Assert-That ($built.Contains('config.damaged-*.json')) 'Names built with -f are found (config.damaged-*.json).'
$missingBuilt=@(foreach($n in $built){ if($files -contains $n -or $dirs -contains $n){ continue }; if(@($patterns | Where-Object { $n -like $_ -or $_ -eq $n }).Count){ continue }; $n })
Assert-That ($missingBuilt.Count -eq 0) ('Uninstall would leave these built names behind - add them to OwnFiles/OwnDirs/OwnFilePatterns in Launcher\YumramLauncher.cs: {0}' -f ($missingBuilt -join ', '))
foreach($n in 'threat-db.previous','threat-db.new'){ Assert-That ($dirs -contains $n) ('OwnDirs is missing {0}' -f $n) }
foreach($n in 'config.damaged-*.json','research-live-results*.tmp'){ Assert-That ($patterns -contains $n) ('OwnFilePatterns is missing {0}' -f $n) }
Assert-That ($cs -match 'HasAdminLeftovers\(\)' -and $cs -match "'Vpn','VpnStatus','WireGuard','Results','Work'") 'ProgramData\YUMRAM\Results and Work go too (with the administrator step).'
$missing=@(foreach($n in $names){ if($files -contains $n -or $dirs -contains $n){ continue }; if(@($patterns | Where-Object { $n -like $_ }).Count){ continue }; $n })
Assert-That ($missing.Count -eq 0) ('Uninstall would leave these behind - add them to OwnFiles/OwnDirs in Launcher\YumramLauncher.cs: {0}' -f ($missing -join ', '))

# Data seen in a real settings folder that the code builds without a literal name.
foreach($n in 'warp-device.dat','warp-forget.dat','wireguard-tunnels.json','disk-usage-last.json','license'){ Assert-That ($files -contains $n) ('OwnFiles is missing {0}' -f $n) }
foreach($n in 'threat-db','uninstall-backups','scan-quarantine'){ Assert-That ($dirs -contains $n) ('OwnDirs is missing {0}' -f $n) }
Assert-That ($patterns -contains 'icon-*.ico') 'Themed icons (icon-<colour>.ico) must be removed'

# The VPN: tunnels stopped and removed, the free VPN's device forgotten, a declined prompt explained.
Assert-That ($cs -match 'ForgetWarpDevice\(rootFull\);' -and $cs -match 'RemoveAdminParts\(rootFull, ' -and $cs -match '\? VpnRemovalPart : null') 'Uninstall must remove the VPN (in the one administrator step)'
Assert-That ($cs -match "YumTunnel\$\*" -and $cs -match "sc\.exe'?\)? delete") 'Uninstall must stop and delete the YumTunnel services'
Assert-That ($cs -match 'Remove-YumWarpRegistration') 'Uninstall must forget the free VPN device at Cloudflare'
Assert-That ($cs -match 'administrator prompt was declined') 'A declined administrator prompt must be explained'
# The release package's files are removed too.
$rel=[IO.File]::ReadAllText((Join-Path $root 'Tools\Build-Release.ps1'))
foreach($n in 'README.md','CHANGELOG.md','LICENSE'){ if($rel -match [regex]::Escape("'"+$n+"'")){ Assert-That ($files -contains $n.ToLowerInvariant()) ('The release ships {0} but uninstall does not remove it' -f $n) } }
'UninstallListTest passed ({0} settings-folder names and {1} built names checked)' -f $names.Count,$built.Count
