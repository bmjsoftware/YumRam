#requires -Version 5.1
# 5.27.5 (in-game test with Helldivers 2): YUMRAM's activity log was off. Tests had saved Logging=false into the real
# config.json, and Bootstrap wrote 50 lines per start (also per test) past the 5 MB rotation.
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$log=Join-Path $repoRoot 'YUMRAM.log'
$before= if(Test-Path -LiteralPath $log){ (Get-Item -LiteralPath $log).Length } else { -1 }
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
$after= if(Test-Path -LiteralPath $log){ (Get-Item -LiteralPath $log).Length } else { -1 }
Assert-That ($before -eq $after) ("Loading YUMRAM from a test writes nothing to the real log ({0} -> {1} bytes)." -f $before,$after)
$boot=[IO.File]::ReadAllText((Join-Path $repoRoot 'App\Bootstrap.ps1'))
Assert-That ($boot -notmatch "Bootstrap module: \{1\}") 'Bootstrap no longer logs one line per module.'
Assert-That ($boot -match 'Length -gt 5MB') 'Bootstrap log lines follow the 5 MB rotation.'

$tmp=Join-Path $env:TEMP ('yum-5275-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path (Join-Path $tmp 'Config') -Force | Out-Null
try{
    Copy-Item (Join-Path $repoRoot 'Config\default-config.json') (Join-Path $tmp 'Config\default-config.json')
    Copy-Item (Join-Path $repoRoot 'VERSION') (Join-Path $tmp 'VERSION')
    # 1. One-time repair: Logging=false without the marker comes back on.
    $u=Get-Content (Join-Path $repoRoot 'Config\default-config.json') -Raw | ConvertFrom-Json; $u.Logging=$false
    $u | ConvertTo-Json -Depth 8 | Set-Content (Join-Path $tmp 'config.json') -Encoding UTF8
    $script:Root=$tmp; Initialize-YumConfig
    Assert-That ([bool]$script:Yum.Config.Logging -and [bool]$script:Yum.Config.LoggingRepaired5275) 'Logging switched off by old tests is turned back on once.'
    # 2. After the repair, a deliberate false is kept.
    $script:Yum.Config.Logging=$false; [void](Save-YumConfig)
    Initialize-YumConfig
    Assert-That (-not [bool]$script:Yum.Config.Logging) 'Logging=false set after the repair is respected.'
    # 3. A test never saves into the real YUMRAM folder; a temp folder still saves.
    Assert-That (-not (Test-YumTestWritingRealConfig)) 'Saving into a temp folder is allowed.'
    $script:Yum.ConfigDirectory=$repoRoot; $script:Yum.ConfigFile=Join-Path $repoRoot 'config.json'
    Assert-That (Test-YumTestWritingRealConfig) 'Saving into the real YUMRAM folder from a test is detected.'
    $real=$script:Yum.ConfigFile; $h0= if(Test-Path -LiteralPath $real){ (Get-FileHash -LiteralPath $real).Hash } else { '' }
    $script:Yum.Config.Logging=$false; [void](Save-YumConfig)
    $h1= if(Test-Path -LiteralPath $real){ (Get-FileHash -LiteralPath $real).Hash } else { '' }
    Assert-That ($h0 -eq $h1) 'The real config.json is untouched by a test save.'

    # 4. Game sessions (in-game test: 16 GB laptop, 8 GB goal, Helldivers 2 holding ~4.5 GB).
    $script:Yum.ConfigDirectory=$tmp; $script:Yum.ConfigFile=Join-Path $tmp 'config.json'
    $script:Yum.Config.Logging=$false; $script:Yum.Config.MinimumAvailableGB=8.0; $script:Yum.Config.GameMinimumAvailableGB=2.0; $script:Yum.Config.GameTopUpMinutes=3
    $mem=[pscustomobject]@{AvailableGB=5.5;TotalGB=15.4;UsedGB=9.9;UsedPercent=64.0}
    $snap=[pscustomobject]@{Memory=$mem;CPU=30.0;GPU3D=90.0;ForegroundProcessId=0;Game=[pscustomobject]@{Detected=$true;ProcessId=999999;ProcessName='probegame'}}
    Start-YumGameSession -Snapshot $snap
    $s=$script:Yum.GameSession; $s.Checked=$true
    Assert-That ((Get-YumEffectiveGoalGB) -eq 8.0) 'Before it is measured the normal goal stays (the start-of-game clean aims for it).'
    Assert-That (Test-YumGameRamHold -Snapshot $snap) 'Automatic freeing waits while the game goal is being measured.'
    $s.Started=(Get-Date).AddSeconds(-30); $s.NextSample=[datetime]::MinValue
    Update-YumGameSession -Snapshot $snap
    Assert-That ([bool]$s.GoalMeasured -and [math]::Abs((Get-YumEffectiveGoalGB)-5.2) -lt 0.01) ("Game goal = what the PC reaches with the game running (5.5 - 0.25 GB): {0}" -f (Get-YumEffectiveGoalGB))
    Assert-That (-not (Get-YumPressureDecision -Memory $mem -Mode Balanced).ShouldClean) 'At the game goal there is nothing to clean (before: below the 8 GB goal every pass).'
    Assert-That (Test-YumGameRamHold -Snapshot $snap) 'At or above the game goal automatic freeing waits.'
    $low=[pscustomobject]@{Memory=[pscustomobject]@{AvailableGB=4.0;TotalGB=15.4;UsedGB=11.4;UsedPercent=74.0};CPU=30.0;GPU3D=90.0;ForegroundProcessId=0;Game=$snap.Game}
    Assert-That (-not (Test-YumGameRamHold -Snapshot $low)) 'Below the game goal one top-up is allowed.'
    Add-YumGameSessionTopUp -Result ([pscustomobject]@{AvailableImprovementGB=0.4})
    Assert-That (Test-YumGameRamHold -Snapshot $low) 'The next top-up waits GameTopUpMinutes.'
    $crit=[pscustomobject]@{Memory=[pscustomobject]@{AvailableGB=1.5;TotalGB=15.4;UsedGB=13.9;UsedPercent=90.0};CPU=30.0;GPU3D=90.0;ForegroundProcessId=0;Game=$snap.Game}
    Assert-That (-not (Test-YumGameRamHold -Snapshot $crit)) 'Below the game floor (2 GB) YUMRAM acts at once.'
    $s.NextSample=[datetime]::MinValue; Update-YumGameSession -Snapshot ([pscustomobject]@{Memory=[pscustomobject]@{AvailableGB=7.0;TotalGB=15.4;UsedGB=8.4;UsedPercent=55.0};CPU=30.0;GPU3D=90.0;ForegroundProcessId=0;Game=$snap.Game})
    Assert-That ([math]::Abs((Get-YumEffectiveGoalGB)-6.8) -lt 0.01) 'When the game gives memory back the game goal rises again.'
    Assert-That (Test-YumGameQuiet) 'YUMRAM is quiet (background jobs wait) while a game runs.'
    # Anti-cheat: a refused priority change is remembered; YUMRAM does not keep trying.
    $script:Yum.Config.GamePriority='AboveNormal'; $script:Yum.GamePriorityBlocked['probegame']=$true
    $fake=Get-Process -Id $PID; $saved=$fake.ProcessName
    $script:Yum.GamePriorityBlocked[$saved.ToLowerInvariant()]=$true
    Assert-That (-not (Set-YumGamePriority -Process $fake) -and [string]$s.Priority -eq 'Blocked') 'A game whose anti-cheat refused the priority change is not asked again.'
    $s.OnBattery=$true; $s.Device='Laptop'; $s.MaxTempC=96
    $adv=@(Get-YumGameSessionAdvice -Session $s)
    Assert-That (@($adv | Where-Object { $_ -match 'anti-cheat' }).Count -eq 1 -and @($adv | Where-Object { $_ -match 'charger' }).Count -eq 1 -and @($adv | Where-Object { $_ -match 'vents' }).Count -eq 1) ("Advice: anti-cheat, charger, laptop cooling: {0}" -f ($adv -join ' | '))
    $s.Device='Desktop'; $adv2=@(Get-YumGameSessionAdvice -Session $s)
    Assert-That (@($adv2 | Where-Object { $_ -match 'case fans' }).Count -eq 1) 'Desktop heat advice talks about coolers and case fans.'
    $s.Started=(Get-Date).AddMinutes(-3)
    Stop-YumGameSession
    Assert-That ($null -eq $script:Yum.GameSession -and -not (Test-YumGameQuiet) -and (Get-YumEffectiveGoalGB) -eq 8.0) 'When the game closes the normal goal and background jobs come back.'
    $last=Get-YumLastGameSession
    Assert-That ($null -ne $last -and $last.Name -eq 'probegame' -and [int]$last.TopUps -eq 1 -and (Test-Path -LiteralPath (Join-Path $tmp 'game-sessions.json'))) 'The session report is kept on this PC (game-sessions.json).'
    $line=Format-YumGameSessionLine -Session $last
    Assert-That ($line -match 'probegame' -and $line -match '1 RAM top-up \(0\.4 GB\)' -and $line -match '96 °C') ("Overview line: {0}" -f $line)
    $kind=Get-YumDeviceKind
    Assert-That ($kind -in 'Laptop','Desktop') ("This PC is a {0}." -f $kind)
    $gc=Get-YumGameGpuCheck -ExePath 'C:\NoSuchGame\game.exe'
    Assert-That ($null -eq $gc -or [string]$gc.State -in 'Auto','Good','Bad','Unknown') 'Graphics-chip check answers or stays silent on single-GPU PCs.'
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
foreach($f in 'UI\SecurityPage.ps1','UI\DiskCleanupPage.ps1','Core\Controller.ps1'){ Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot $f)) -match 'Test-YumGameQuiet') ("$f waits while a game runs.") }
Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Cleanup.ps1')) -match 'EwmaGainRatio -lt 0\.10') 'Programs that grew straight back are skipped during games.'
Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\MainWindow.xaml')) -match 'x:Name="GameGpuFix"') 'Overview offers the graphics-chip fix.'
# Timer keys read as [datetime] must exist from the start ([datetime]$null throws: the feature silently never ran).
$rt=New-YumRamRuntime
foreach($k in 'LastClamBg','LastWifiWatch','LastHealthReminderTick','LastHealthLink','NavBadgeRefresh','LastDiskAutoCheck'){ Assert-That ($rt.Contains($k) -and $rt[$k] -is [datetime]) "Runtime starts with $k." }
'Release5275Test passed.'
