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
    # 2b. 5.28.7: a saved empty results-server address (the old default) becomes YUMRAM's own server once.
    # (a config from before 5.28.7: the old switch and question keys, none of the newer one-time steps; 5.28.9 made the
    # two sharing switches one - Convert-YumShareSwitches.)
    foreach($k in 'CommunityEndpoint5287','CommunityOneSwitch5289','CommunityShareResults','CommunityShareAsked'){ [void]$script:Yum.Config.Remove($k) }
    $script:Yum.Config.CommunityEndpoint=''; $script:Yum.Config['CommunityShareEnabled']=$true; $script:Yum.Config['CommunityAsked']=$true; [void](Save-YumConfig)
    Initialize-YumConfig
    Assert-That (-not [bool]$script:Yum.Config.CommunityShareResults -and -not [bool]$script:Yum.Config.CommunityShareAsked) 'an old "always share" (a GitHub page) is asked again, never sent quietly'
    $script:Yum.Config.CommunityShareResults=$true; [void](Save-YumConfig); Initialize-YumConfig
    Assert-That ([bool]$script:Yum.Config.CommunityShareResults) 'a choice made after the update is kept'
    Assert-That ([string]$script:Yum.Config.CommunityEndpoint -eq 'https://yumram-results.bmjsoftware.workers.dev' -and [bool]$script:Yum.Config.CommunityEndpoint5287) ('old empty address updated once: {0}' -f $script:Yum.Config.CommunityEndpoint)
    $script:Yum.Config.CommunityEndpoint=''; [void](Save-YumConfig)
    Initialize-YumConfig
    Assert-That ([string]::IsNullOrEmpty([string]$script:Yum.Config.CommunityEndpoint)) 'an address emptied after the update is respected'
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

# 5. Defender boost: what is off is turned on, Undo puts back exactly the old values (fake settings, nothing applied).
$pref=[pscustomobject]@{PUAProtection=0;EnableNetworkProtection=2;AttackSurfaceReductionRules_Ids=@('56a863a9-875e-4185-98a7-b882c64b5ce5','be9ba2d9-53ea-4cdc-84e5-9b1eeee46550');AttackSurfaceReductionRules_Actions=@(1,2)}
$bs=Get-YumDefenderBoostStatus -Pref $pref -LsaProtected $false
Assert-That ($bs.Total -eq 7 -and $bs.On -eq 1) ("Boost status reads PUA, network protection and 5 rules: {0}/{1}" -f $bs.On,$bs.Total)
$plan=New-YumDefenderBoostPlan -Status $bs
Assert-That (@($plan.Set).Count -eq 6 -and -not @($plan.Set | Where-Object { $_.Key -eq 'asr-drivers' }).Count) 'Only protections that are off are changed.'
# 5.28.4 (#16): the changes travel as checked "key;value;guid" entries to Core\Admin\SystemAdmin.ps1 (no script is written).
$set=@(ConvertTo-YumDefenderEntries -Entries $plan.Set)
Assert-That ($set -contains 'pua;1;' -and $set -contains 'asr-lsass;1;9e6c4e1f-7d60-472f-ba1a-a39ef669e4b2') ('Boost turns on PUA and blocks the LSASS rule: '+($set -join ' '))
$un=@(ConvertTo-YumDefenderEntries -Entries $plan.Undo)
Assert-That ($un -contains 'pua;0;' -and $un -contains 'netprot;2;' -and @($un | Where-Object { $_ -match '^asr-wmi;-1;e6db77e5' }).Count -eq 1 -and $un -contains 'asr-email;2;be9ba2d9-53ea-4cdc-84e5-9b1eeee46550') ('Undo restores off / audit values and removes rules that were never set: '+($un -join ' '))
Assert-That (@(ConvertTo-YumDefenderEntries -Entries @([pscustomobject]@{Key='asr-x';Value=1;Guid="x'; Remove-Item C:\ -Recurse #"})).Count -eq 0) 'Only real GUIDs reach the administrator helper.'
$tmp2=$null; $apps=$null; $pr=$null
try{
    $tmp2=Join-Path $env:TEMP ('yum-5275b-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp2 -Force | Out-Null
    $script:Yum.ConfigDirectory=$tmp2; $script:Yum.ConfigFile=Join-Path $tmp2 'config.json'
    Save-YumDefenderUndo -Entries @([pscustomobject]@{Key='pua';Value=0;Guid='';Name='PUA'})
    Save-YumDefenderUndo -Entries @([pscustomobject]@{Key='pua';Value=1;Guid='';Name='PUA'},[pscustomobject]@{Key='netprot';Value=2;Guid='';Name='Web'})
    $u=Get-YumDefenderUndo
    Assert-That (@($u.Entries).Count -eq 2 -and [int](@($u.Entries | Where-Object { $_.Key -eq 'pua' })[0].Value) -eq 0) 'A second boost keeps the values from before the first one.'
    $row=New-YumDefenderBoostRow -Status $bs
    Assert-That ($row.Action -eq 'defboost' -and $row.Text -match '1 of 7') 'Security shows the boost line with its button.'
    Clear-YumDefenderUndo; Assert-That ($null -eq (Get-YumDefenderUndo)) 'Undo record is cleared after Undo.'

    # 6. YUMRAM Guard.
    Assert-That ((Get-YumGuardRisk 'C:\Users\x\Downloads\tool.exe') -match 'Downloads') 'Programs from Downloads are checked.'
    Assert-That ((Get-YumGuardRisk 'C:\Users\x\AppData\Local\Temp\is-AB12.tmp\setup.tmp') -eq '') 'Installer .tmp helpers are not flagged.'
    Assert-That ((Get-YumGuardRisk 'C:\Program Files\App\app.exe') -eq '' -and (Get-YumGuardRisk 'C:\ProgramData\Vendor\app.exe') -eq '') 'Program Files and ProgramData subfolders are skipped.'
    Assert-That ((Get-YumGuardRisk 'C:\ProgramData\svch0st.exe') -match 'ProgramData' -and (Get-YumGuardRisk 'C:\Users\x\Desktop\invoice.pdf.exe') -match 'double extension') 'Loose ProgramData programs and double extensions are flagged anywhere.'
    $dl=Join-Path $tmp2 'Downloads'; New-Item -ItemType Directory -Path $dl -Force | Out-Null
    $exe=Join-Path $dl 'yumguardprobe.exe'
    Add-Type -TypeDefinition 'public static class P { public static void Main(){ System.Threading.Thread.Sleep(8000); } }' -OutputAssembly $exe -OutputType ConsoleApplication
    $v=Test-YumGuardFile -Path $exe
    Assert-That ($null -ne $v -and $v.Severity -eq 'Medium' -and $v.Why -match 'not signed' -and $v.Sha256.Length -eq 64) 'An unsigned program in Downloads is flagged.'
    $signed=Join-Path $dl 'signed.exe'; Copy-Item (Join-Path $env:windir 'System32\whoami.exe') $signed
    Assert-That ($null -eq (Test-YumGuardFile -Path $signed)) 'A signed program in Downloads is not flagged.'
    # 5.27.8: every known-malware fingerprint (SHA-256 or MD5, any yumram_*.hsb) is High - wherever the program runs.
    New-Item -ItemType Directory -Path (Join-Path $tmp2 'threat-db') -Force | Out-Null
    $apps=Join-Path $env:LOCALAPPDATA ('yumguard-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $apps -Force | Out-Null
    $other=Join-Path $apps 'other.exe'; [IO.File]::WriteAllBytes($other,[byte[]](1..200)); $omd5=(Get-FileHash $other -Algorithm MD5).Hash.ToLowerInvariant()
    [IO.File]::WriteAllText((Join-Path $tmp2 'threat-db\yumram_iocs.hsb'),(('{0}:*:YUMRAM.IOC.Test.Family:73' -f $v.Sha256)+"`n"+('{0}:*:YUMRAM.IOC.Test.Md5:73' -f $omd5)+"`n"))
    $script:Yum.GuardCache.Clear(); $script:Yum.GuardHashSet=$null; $v2=Test-YumGuardFile -Path $exe
    Assert-That ($v2.Severity -eq 'High' -and $v2.Why -match 'known malware sample \(YUMRAM\.IOC\.Test\.Family\) and it runs from') ('A file in YUMRAM''s malware fingerprints is High: {0}' -f $v2.Why)
    $inApps=Join-Path $apps 'tool.exe'; Copy-Item $exe $inApps
    $v3=Test-YumGuardFile -Path $inApps; Assert-That ($v3.Severity -eq 'High' -and $v3.Why -notmatch ' and ') ('Known malware is flagged outside the usual drop places too: {0}' -f $v3.Why)
    $v4=Test-YumGuardFile -Path $other; Assert-That ($v4.Severity -eq 'High' -and $v4.Why -match 'Md5') 'An MD5 fingerprint matches too.'
    Assert-That ($null -eq (Test-YumGuardFile -Path (Join-Path $env:windir 'System32\whoami.exe'))) 'Windows'' own programs are not checked.'
    Assert-That ($script:Yum.GuardHashSet.Count -ge 2) 'Fingerprints loaded compactly.'
    Remove-Item (Join-Path $tmp2 'threat-db'),$apps -Recurse -Force; $script:Yum.GuardHashSet=$null; $script:Yum.GuardCache.Clear()
    # A real start: seed, start the probe, next tick raises one alert.
    $script:Yum.Config.GuardEnabled=$true; $script:Yum.GameSession=$null; $script:Yum.GameWasRunning=$false
    $script:Yum.GuardKnown=@{}; $script:Yum.GuardAlerts.Clear(); $script:Yum.LastGuardTick=[datetime]::MinValue; Invoke-YumGuardTick
    $pr=Start-Process -FilePath $exe -WindowStyle Hidden -PassThru; Start-Sleep -Milliseconds 700
    $script:Yum.LastGuardTick=[datetime]::MinValue; Invoke-YumGuardTick
    $al=@(Get-YumGuardAlerts | Where-Object { $_.Name -eq 'yumguardprobe.exe' })
    Assert-That ($al.Count -eq 1 -and [int]$al[0].ProcessId -eq $pr.Id) 'Guard notices the program within one tick.'
    $gr=@(ConvertTo-YumGuardRows)
    Assert-That ($gr[0].Name -eq 'YUMRAM Guard' -and @($gr | Where-Object { $_.Action -eq 'guardstop' -and $_.Text -match 'Still running' }).Count -eq 1) 'Security lists Guard and the alert with Stop and quarantine.'
    $script:Yum.GameWasRunning=$true; $script:Yum.LastGuardTick=[datetime]::MinValue; $c0=[int]$script:Yum.GuardChecked; $script:Yum.GuardKnown=@{1=$true}
    Invoke-YumGuardTick; Assert-That ([int]$script:Yum.GuardChecked -eq $c0 -and $script:Yum['GuardWaitPrograms'].Count -ge 1) 'Guard waits while a game runs: programs are only noted.'; $script:Yum['GuardWaitPrograms'].Clear()
    $script:Yum.GameWasRunning=$false
    Add-YumGuardAllowed -Sha256 $v.Sha256; Remove-YumGuardAlert -Id $al[0].Id
    Assert-That ($null -eq (Test-YumGuardFile -Path $exe) -and -not @(Get-YumGuardAlerts).Count) '"It''s mine" stops Guard asking about that file.'
    try{ $pr.Kill(); [void]$pr.WaitForExit(3000) }catch{}
    # 5.28.3: a warning whose program ended and whose file is gone clears itself; one whose file is still there stays.
    $gone=Join-Path $tmp2 'gone.exe'
    foreach($pair in @(@{P=$gone;Exists=$false},@{P=$exe;Exists=$true})){
        if($pair.Exists){}else{ [IO.File]::WriteAllText($gone,'x') ; Remove-Item -LiteralPath $gone -Force }
        [void](Add-YumGuardAlert -Path $pair.P -Name ([IO.Path]::GetFileName($pair.P)) -ProcessId 999999 -Verdict ([pscustomobject]@{Severity='Medium';Why='test';Sha256=('ab'+$pair.P.Length);Source='test'}))
    }
    $script:Yum.LastGuardTick=[datetime]::MinValue; Invoke-YumGuardTick
    $left=@(Get-YumGuardAlerts | ForEach-Object { [string]$_.Path })
    Assert-That (($left -notcontains $gone) -and ($left -contains $exe)) 'A Guard warning clears itself once its program ended and its file is gone; one whose file remains stays.'
    $script:Yum.GuardAlerts.Clear()
} finally {
    # A failed check before the Kill above left yumguardprobe.exe running (8 s), which locked it and kept the folder.
    if($pr){ try{ if(-not $pr.HasExited){ $pr.Kill() }; [void]$pr.WaitForExit(3000) }catch{} }
    foreach($d in @($tmp2,$apps)){ if($d){ Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue; if(Test-Path -LiteralPath $d){ try{ [IO.Directory]::Delete($d,$true) }catch{} } } }
}
$sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
foreach($a in "'defundo'","'guardstop'","'guardallow'","'guardtoggle'"){ Assert-That ($sp -match $a) "Security page handles $a." }
# 5.28.8 (QA): the Defender rows and the boost button are retired (YUMRAM is the antivirus); Undo of an earlier boost stays.
Assert-That ($sp -notmatch "'defboost' \{" -and $sp -match 'function Get-YumDefenderUndoRow') 'No Defender boost button; an earlier boost can still be put back.'
Assert-That ($sp -notmatch "'Core\\Defender\.ps1'") 'Security background jobs no longer load Core\Defender.ps1 (5.28.8).'
Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Controller.ps1')) -match 'Invoke-YumGuardTick' -and (Get-YumControllerWorkerModules) -contains 'Core\Guard.ps1') 'The controller worker runs Guard.'
Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1')) -match 'Invoke-YumGuardNotify') 'The window timer shows Guard notices.'
foreach($k in 'GuardKnown','GuardCache','GuardAlerts','GuardChecked','LastGuardTick'){ Assert-That ($rt.Contains($k)) "Runtime starts with $k." }

# 7. Your own VPN tunnel (WireGuard). Keys below are random test bytes, not real keys.
$k1=[Convert]::ToBase64String((1..32 | ForEach-Object { [byte](Get-Random -Maximum 256) })); $k2=[Convert]::ToBase64String((1..32 | ForEach-Object { [byte](Get-Random -Maximum 256) }))
$conf="[Interface]`n# Key for test`nPrivateKey = $k1`nAddress = 10.2.0.2/32`nDNS = 10.2.0.1`n`n[Peer]`n# NL-FREE#1`nPublicKey = $k2`nAllowedIPs = 0.0.0.0/0, ::/0`nEndpoint = nl-free-01.protonvpn.net:51820`n"
$wi=ConvertFrom-YumWireGuardConfig -Text $conf
Assert-That ($wi.Valid -and $wi.KillSwitch -and $wi.Provider -eq 'Proton VPN' -and $wi.Server -eq 'nl-free-01.protonvpn.net') ("A Proton WireGuard config is understood: {0}" -f ($wi.Problems -join ' '))
Assert-That (-not (($wi | ConvertTo-Json) -match [regex]::Escape($k1))) 'The private key is never part of what YUMRAM keeps or shows.'
$split=ConvertFrom-YumWireGuardConfig -Text ($conf -replace '0\.0\.0\.0/0, ::/0','10.0.0.0/8')
Assert-That ($split.Valid -and -not $split.KillSwitch) 'A split tunnel is shown without kill switch.'
$bad=ConvertFrom-YumWireGuardConfig -Text ($conf -replace 'DNS = 10.2.0.1',"DNS = 10.2.0.1`nPostUp = powershell -c evil")
Assert-That (-not $bad.Valid -and ($bad.Problems -join ' ') -match 'PostUp') 'Configs that run commands (as SYSTEM) are refused.'
Assert-That (-not (ConvertFrom-YumWireGuardConfig -Text 'hello world').Valid -and -not (ConvertFrom-YumWireGuardConfig -Text ($conf -replace [regex]::Escape($k1),'short')).Valid) 'Junk and damaged keys are refused.'
Assert-That ((Get-YumWireGuardTunnelName 'C:\x\NL-FREE#1 (udp).conf') -eq 'yum-NL-FREE-1-udp' -and (Get-YumWireGuardTunnelName ('C:\x\'+('a'*60)+'.conf')).Length -le 32) 'Tunnel names use only allowed characters, at most 32.'
$sd='D:(A;;CCLCSWRPWPDTLOCRRC;;;SY)(A;;CCDCLCSWRPWPDTLOCRSDRCWDWO;;;BA)S:(AU;FA;CCDCLCSWRPWPDTLOCRSDRCWDWO;;;WD)'
$nsd=Add-YumSddlAce -Sddl $sd -Ace '(A;;CCLCRPWPLORC;;;S-1-5-21-1-2-3-1001)'
Assert-That ($nsd -match '\(A;;CCLCRPWPLORC;;;S-1-5-21-1-2-3-1001\)S:\(AU' -and (Add-YumSddlAce -Sddl $nsd -Ace '(A;;CCLCRPWPLORC;;;S-1-5-21-1-2-3-1001)') -eq $nsd) 'Start/stop right is added to the DACL once, before the audit part.'
# 5.28.4 (GitHub #14): the fixed administrator helper replaced the generated scripts.
$as=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Admin\VpnAdmin.ps1'))
$e=$null; [void][System.Management.Automation.Language.Parser]::ParseInput($as,[ref]$null,[ref]$e); Assert-That (@($e).Count -eq 0) 'The WireGuard administrator helper is valid PowerShell.'
Assert-That ($as -match "/installtunnelservice" -and $as -match "S-1-5-32-544" -and $as -match 'start= demand' -and $as -notmatch 'Delete\(\$Staging') 'Add: admin-only folder, tunnel service on demand; the sealed settings are deleted by YUMRAM, never by the administrator helper.'
$tmp3=Join-Path $env:TEMP ('yum-5275c-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp3 -Force | Out-Null
try{
    $script:Yum.ConfigDirectory=$tmp3
    Add-YumWireGuardListItem -Name 'yum-probe-none' -Label 'Proton VPN (nl)' -Info $wi
    $tl=@(Get-YumWireGuardTunnels)
    Assert-That ($tl.Count -eq 1 -and -not $tl[0].Installed -and $tl[0].KillSwitch) 'A tunnel removed outside YUMRAM is shown as missing.'
    Assert-That ($null -eq (Invoke-YumWireGuardAutoConnect)) 'Auto-connect does nothing without a working tunnel.'
    Assert-That (-not ([IO.File]::ReadAllText((Get-YumWireGuardListPath)) -match [regex]::Escape($k1))) 'The tunnel list never holds the key.'
    $wr=@(New-YumWireGuardRows)
    # 5.27.6: YUMRAM's own engine needs no WireGuard app - with or without it the rows are the same.
    Assert-That (@($wr | Where-Object { $_.Action -eq 'wgforget' }).Count -eq 1 -and @($wr | Where-Object { $_.Action -eq 'wgadd' }).Count -eq 1 -and @($wr | Where-Object { $_.Action -eq 'wginstall' }).Count -eq 0) 'Rows: missing tunnel and Add another; never "install WireGuard".'
    if((Get-YumVpnEngine) -eq 'YUMRAM'){ Assert-That (@($wr | Where-Object { $_.Action -eq 'warpon' }).Count -eq 1) 'Rows: the one-click free VPN.' }
    Assert-That (Test-YumInternetReach) 'The traffic check sees the internet from this PC.'
    Remove-YumWireGuardListItem -Name 'yum-probe-none'; Assert-That (@(Get-YumWireGuardList).Count -eq 0) 'Removing a tunnel takes it off the list.'
} finally { Remove-Item -LiteralPath $tmp3 -Recurse -Force -ErrorAction SilentlyContinue }
foreach($a in "'wgadd'","'wgconnect'","'wgremove'","'wgauto'"){ Assert-That ($sp -match $a) "Security page handles $a." }
$sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
Assert-That ($sp -match 'Invoke-YumWireGuardAutoConnect' -and $sp -match "'Core\\WireGuard\.ps1'") 'Open Wi-Fi connects your tunnel; Security jobs load Core\WireGuard.ps1.'
$bsl=Get-YumDefenderBoostStatus -Pref $pref -LsaProtected $true
Assert-That ($bsl.On -eq 2 -and -not @((New-YumDefenderBoostPlan -Status $bsl).Set | Where-Object { $_.Key -eq 'asr-lsass' }).Count) 'With LSA protection on, the noisy LSASS rule is counted as covered and not added.'
Assert-That ($sp -match 'Wait-YumWireGuardTraffic' -and $sp -match 'did not answer, so YUMRAM turned it off again') 'Connect waits for real traffic; a silent server on open Wi-Fi is disconnected again (5.28.6 #38 wording).'
'Release5275Test passed.'
