#requires -Version 5.1
# Regression (present since 5.2.x): Merge-YumHashtable took [hashtable] parameters. The config is an
# [ordered] dictionary, so PowerShell passed a converted copy and every saved user setting was lost:
# the app started on defaults at every launch (e.g. a 10 GB target came back as 4 GB).
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot  # not $root: Bootstrap sets $script:Root, the same variable
$tmp=Join-Path $env:TEMP ('yumram-config-test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path (Join-Path $tmp 'Config') -Force | Out-Null
try {
    Copy-Item (Join-Path $repoRoot 'Config\default-config.json') (Join-Path $tmp 'Config\default-config.json')
    Copy-Item (Join-Path $repoRoot 'VERSION') (Join-Path $tmp 'VERSION')
    $user=Get-Content (Join-Path $repoRoot 'Config\default-config.json') -Raw | ConvertFrom-Json
    $user.MinimumAvailableGB=7.5
    $user.Version='5.3.0'             # written by an old version: only then are old defaults raised (Q-039)
    $user.Mode='Safe'
    $user.Logging=$false
    $user.SafeProcessesPerPass=4      # custom (not the old default 2) -> must survive migration
    $user.BalancedProcessesPerPass=3  # old default -> must be migrated to 5
    $user.StartMonitoringAutomatically=$true   # 5.2.x forced this off on every launch
    $user.EnableOnlineResearch=$false          # privacy switch in Settings must stick
    $user | ConvertTo-Json -Depth 8 | Set-Content (Join-Path $tmp 'config.json') -Encoding UTF8

    . (Join-Path $repoRoot 'App\Bootstrap.ps1')
    $script:Root=$tmp
    Initialize-YumConfig
    $c=$script:Yum.Config
    if([double]$c.MinimumAvailableGB -ne 7.5){throw "Saved target was not loaded: got $($c.MinimumAvailableGB)"}
    if([string]$c.Mode -ne 'Safe'){throw "Saved mode was not loaded: got $($c.Mode)"}
    if([int]$c.SafeProcessesPerPass -ne 4){throw "Custom SafeProcessesPerPass was overwritten: $($c.SafeProcessesPerPass)"}
    if([int]$c.BalancedProcessesPerPass -ne 10){throw "Old-default BalancedProcessesPerPass was not migrated to the 5.5 default 10: $($c.BalancedProcessesPerPass)"}
    if(-not [bool]$c.StartMonitoringAutomatically){throw 'StartMonitoringAutomatically was forced off at startup.'}
    if([bool]$c.EnableOnlineResearch){throw 'EnableOnlineResearch=false was not honoured.'}
    # And the change must persist through a save + reload.
    Update-YumConfigValue -Name MinimumAvailableGB -Value 9
    Initialize-YumConfig
    if([double]$script:Yum.Config.MinimumAvailableGB -ne 9){throw "Changed target did not persist across restart: $($script:Yum.Config.MinimumAvailableGB)"}
    # Q-039: a value the person picks stays, also when it is what an old version came with. Two starts, every such value.
    $picked=@{SafeProcessesPerPass=3;BalancedProcessesPerPass=5;AggressiveProcessesPerPass=8;MinimumCleanIntervalSeconds=30;GPUIntervalSeconds=3.0;AutoMemoryAreaAssistSeconds=45;ReclaimMaxProcessActions=3;ResearchInterItemDelayMs=250}
    foreach($k in $picked.Keys){ Update-YumConfigValue -Name $k -Value $picked[$k] }
    foreach($n in 1,2){ Initialize-YumConfig; foreach($k in $picked.Keys){ if([double]$script:Yum.Config[$k] -ne [double]$picked[$k]){ throw ("{0}: picked {1}, after start {2} it is {3}" -f $k,$picked[$k],$n,$script:Yum.Config[$k]) } } }
    foreach($ver in '','5.15.3','not a version'){
        $old=Get-Content (Join-Path $tmp 'config.json') -Raw | ConvertFrom-Json; $old.MinimumCleanIntervalSeconds=30
        if($ver){ $old.Version=$ver }else{ $old.PSObject.Properties.Remove('Version') }
        $old | ConvertTo-Json -Depth 8 | Set-Content (Join-Path $tmp 'config.json') -Encoding UTF8
        Initialize-YumConfig; if([int]$script:Yum.Config.MinimumCleanIntervalSeconds -ne 15){ throw ("Settings from an old version ({0}) were not raised." -f $ver) }
    }
    $old=Get-Content (Join-Path $tmp 'config.json') -Raw | ConvertFrom-Json; $old.MinimumCleanIntervalSeconds=30; $old.Version='5.29.2'; $old | ConvertTo-Json -Depth 8 | Set-Content (Join-Path $tmp 'config.json') -Encoding UTF8
    Initialize-YumConfig; if([int]$script:Yum.Config.MinimumCleanIntervalSeconds -ne 30){ throw 'An update from 5.29.2 changed a picked value.' }
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

# Fresh download: config.json is not in the repository; the first launch must create it from defaults.
$fresh=Join-Path $env:TEMP ('yumram-fresh-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path (Join-Path $fresh 'Config') -Force | Out-Null
try {
    Copy-Item (Join-Path $repoRoot 'Config\default-config.json') (Join-Path $fresh 'Config\default-config.json')
    Copy-Item (Join-Path $repoRoot 'VERSION') (Join-Path $fresh 'VERSION')
    $script:Root=$fresh
    Initialize-YumConfig
    if(-not (Test-Path -LiteralPath (Join-Path $fresh 'config.json'))){throw 'First launch did not create config.json.'}
    $defaults=Get-Content (Join-Path $repoRoot 'Config\default-config.json') -Raw | ConvertFrom-Json
    # 5.28.9 (G1): a first run sets the goal from the installed RAM and the mode (the default only when the RAM is unknown).
    $want=[double]$defaults.MinimumAvailableGB; $ag=Get-YumAutoMemoryGoalGB -InstalledGB (Get-YumInstalledRamGB) -Mode ([string]$script:Yum.Config.Mode); if($ag -gt 0){ $want=$ag }
    if(-not [bool]$script:Yum.Config.MemoryGoalAuto -or [double]$script:Yum.Config.MinimumAvailableGB -ne $want){throw ('Fresh config does not use the automatic goal: {0}, expected {1}.' -f $script:Yum.Config.MinimumAvailableGB,$want)}
    if([string]$script:Yum.Config.Version -ne (Get-Content (Join-Path $repoRoot 'VERSION') -Raw).Trim()){throw 'Fresh config version does not match VERSION.'}
} finally { Remove-Item -LiteralPath $fresh -Recurse -Force -ErrorAction SilentlyContinue }

# 5.28.5: a damaged config.json is kept (not silently overwritten) and the user is told; a non-number in a number
# setting goes back to its default instead of stopping YUMRAM from starting.
$bad=Join-Path $env:TEMP ('yumram-bad-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path (Join-Path $bad 'Config') -Force | Out-Null
try {
    Copy-Item (Join-Path $repoRoot 'Config\default-config.json') (Join-Path $bad 'Config\default-config.json')
    Copy-Item (Join-Path $repoRoot 'VERSION') (Join-Path $bad 'VERSION')
    Set-Content (Join-Path $bad 'config.json') -Value '{ "MinimumAvailableGB": 7.5, "Mode": ' -Encoding UTF8
    $script:Root=$bad; $script:Yum=$null
    Initialize-YumConfig
    $kept=@(Get-ChildItem -LiteralPath $bad -Filter 'config.damaged-*.json')
    if($kept.Count -ne 1){throw 'A damaged config.json was not kept aside.'}
    if((Get-Content -LiteralPath $kept[0].FullName -Raw) -notmatch '"Mode":\s*$'){throw 'The kept copy is not the damaged file.'}
    if(-not [string]$script:Yum['ConfigResetNotice']){throw 'The user is not told that settings were reset.'}

    $user=Get-Content (Join-Path $repoRoot 'Config\default-config.json') -Raw | ConvertFrom-Json
    $user.MinimumAvailableGB='abc'; $user.Mode='Safe'
    $user | ConvertTo-Json -Depth 8 | Set-Content (Join-Path $bad 'config.json') -Encoding UTF8
    Initialize-YumConfig
    $defaults=Get-Content (Join-Path $repoRoot 'Config\default-config.json') -Raw | ConvertFrom-Json
    if([double]$script:Yum.Config.MinimumAvailableGB -ne [double]$defaults.MinimumAvailableGB){throw "A non-number target did not fall back to the default: $($script:Yum.Config.MinimumAvailableGB)"}
    if([string]$script:Yum.Config.Mode -ne 'Safe'){throw 'The other saved settings were lost along with the bad one.'}
} finally { Remove-Item -LiteralPath $bad -Recurse -Force -ErrorAction SilentlyContinue }
Write-Output 'PASS: saved settings load at startup, persist across restart, only old defaults migrate, and a fresh download creates its config.'
