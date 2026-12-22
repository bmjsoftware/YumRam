# QA I6 privacy check (CEO rulings 2026-12-14): game names from install folders only under named libraries; a
# -Shipping game found only by its name is tracked locally but never shared; all 5 suffixes stripped.
# Part C runs short-lived copies of ping.exe under qa\i5\run with game-like names and stands in their image paths.
# CORRECTED 2026-12-14: a running YUMRAM DOES take some of them for games: names ending in -Shipping or _EAC count as
# games wherever they run (the owner's YUMRAM logged "QaGame ... ran under 30 s" at 14:59). So Part C REFUSES to run
# while any YUMRAM that is not a QA test copy is running (owner rule: no game-like process on this PC while the owner's
# YUMRAM runs); the result then says "Part C NOT RUN" and is not a full pass. Run Part C only on a PC/VM with no YUMRAM
# running (e.g. a GitHub Actions runner). Config and game-sessions.json go to a temp folder. Only the processes this
# script started are stopped.
param([Parameter(Mandatory)][string]$Repo,[string]$RunDir='C:\YUMRAM-testdata\qa\i5\run',[switch]$Ci)   # -Ci (GitHub Actions): exit 1 on any FAIL or when Part C cannot run
$ErrorActionPreference='Stop'
$fails=0; $out=New-Object System.Collections.Generic.List[string]
function Check([bool]$ok,[string]$what){ if(-not $ok){ $script:fails++ }; $out.Add(('{0} {1}' -f $(if($ok){'PASS'}else{'FAIL'}),$what)) }

. (Join-Path $Repo 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('qa-i6-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp | Out-Null
$script:Yum.ConfigDirectory=$tmp

# The worker's detection functions, loaded as they are in the product.
$src=Get-Content (Join-Path $Repo 'Core\TelemetryWorker.ps1') -Raw
$ast=[Management.Automation.Language.Parser]::ParseInput($src,[ref]$null,[ref]$null)
# 5.29.3: all of its functions and start values, not a list of names: a new helper that was not on the list made every game "not found".
$fns=@($ast.EndBlock.Statements | Where-Object { $_ -is [Management.Automation.Language.FunctionDefinitionAst] -or $_ -is [Management.Automation.Language.AssignmentStatementAst] })
. ([scriptblock]::Create(($fns | ForEach-Object { $_.Extent.Text }) -join "`n"))

# A. Install-folder titles.
$titles=[ordered]@{
  'D:\Games\Jane Smith\Binaries\Win64\Proj-Win64-Shipping.exe'=''
  'D:\Jane\Games\Secret Project 2026\Proj-Win64-Shipping.exe'=''
  'C:\Users\Jane.Smith\Games\MyStuff\run.exe'=''
  'D:\Work\ClientX_Confidential\Builds\Demo-Win64-Shipping.exe'=''
  'E:\My Games\Jane\Proj\Proj-Win64-Shipping.exe'=''
  'E:\SteamLibrary\steamapps\common\Lightyear Frontier\FarMech\Binaries\Win64\FarMech-Win64-Shipping.exe'='Lightyear Frontier'
  'C:\Program Files\Epic Games\Fortnite\FortniteGame\Binaries\Win64\FortniteClient-Win64-Shipping.exe'='Fortnite'
  'C:\XboxGames\Grounded\Content\Maine-WinGDK-Shipping.exe'='Grounded'
  'D:\GOG Games\Cyberpunk 2077\bin\x64\Cyberpunk2077.exe'='Cyberpunk 2077'
  'C:\Riot Games\VALORANT\live\VALORANT.exe'='VALORANT'
}
foreach($k in $titles.Keys){ $got=[string](Get-GameTitleFromPath -Path $k); Check ($got -eq $titles[$k]) ("A title '{0}' (want '{1}') <- {2}" -f $got,$titles[$k],$k) }

# B. Unreal helpers are never games, wherever they sit.
foreach($n in 'ShaderCompileWorker','CrashReportClient','EpicWebHelper','UnrealCEFSubProcess','UnrealEditor','UE4Editor','UnrealLightmass','UnrealPak','BootstrapPackagedGame'){
  $p="E:\SteamLibrary\steamapps\common\DREADMOOR\Engine\Binaries\Win64\$n.exe"
  $g=((Test-GameFolderPath -Name $n -Path $p) -or (Test-UnrealGameName -Name $n -Path $p))
  Check (-not $g) ("B helper {0} is not a game (got {1})" -f $n,$g) }

# B2. Suffixes: shown name and key.
$sfx=[ordered]@{ 'Proj-Win64-Shipping'='Proj'; 'Maine-WinGDK-Shipping'='Maine'; 'Game-Win64-Test'='Game'; 'TslGame_BE'='TslGame'; 'EldenRing_EAC'='EldenRing' }
foreach($k in $sfx.Keys){
  $shown=Get-YumGameShownName -ProcessName $k
  Check ($shown -eq $sfx[$k]) ("B2 shown name of {0} = '{1}' (want '{2}')" -f $k,$shown,$sfx[$k])
  Check ((Get-YumGameKey $k) -eq (Get-YumGameKey $sfx[$k])) ("B2 key {0} = key {1} ('{2}' vs '{3}')" -f $k,$sfx[$k],(Get-YumGameKey $k),(Get-YumGameKey $sfx[$k])) }

# C. End to end: detected -> session -> saved -> share payload. Guard first: never while a real YUMRAM runs.
function Get-QaRealYumram {
  $why=@()
  try{ $m=$null; if([System.Threading.Mutex]::TryOpenExisting('Local\YUMRAM-V5-SingleInstance',[ref]$m)){ $m.Dispose(); $why+='YUMRAM single-instance lock is held' } }catch [System.UnauthorizedAccessException]{ $why+='YUMRAM single-instance lock is held (admin)' }catch{}
  try{ foreach($p in @(Get-CimInstance Win32_Process -Filter "Name='YUMRAM.exe' OR Name='powershell.exe' OR Name='pwsh.exe'" -ErrorAction Stop)){
    $s=[string]$p.CommandLine+' '+[string]$p.ExecutablePath
    if($s -match 'YUMRAM\.exe|App\\YUMRAM\.ps1' -and $s -notmatch 'YUMRAM-testdata'){ $why+=('YUMRAM process {0} ({1})' -f $p.ProcessId,$p.Name) } } }catch{ $why+='could not list processes - assuming a YUMRAM may be running' }
  return ,$why
}
$realYum=Get-QaRealYumram
if($realYum.Count){
  $out.Add(('SKIPPED C: a YUMRAM that is not a QA copy is running ({0}). Part C starts game-like processes, so it does not run here.' -f ($realYum -join '; ')))
  $out; "RESULT: $fails FAIL - Part C NOT RUN (not a full pass)"; if($Ci){ exit 1 }; return
}
$Config=@{ KnownGames=@(); AutoDetectGames=$true }
$script:GameFolderCache=New-Object 'System.Collections.Generic.Dictionary[int,string]'; $script:KnownGameSet=$null
$global:FakePaths=@{}
function Get-GameImagePath { param([int]$ProcessId) if($global:FakePaths.ContainsKey($ProcessId)){ return [string]$global:FakePaths[$ProcessId] }; return '' }
function Request-YumCleanup { param([switch]$Force) return $true }
function Set-YumGamePriority { param($Process) return $true }
function Write-YumLog { param([string]$Message) }
function Update-YumGameSession { param($Snapshot) }
function Get-YumCommunityGameInfo { param($Game,$TotalGB) return $null }
function Get-Process { param([int]$Id,$ErrorAction) [pscustomobject]@{Id=$Id;ProcessName='x'} }
$runDir=$RunDir; New-Item -ItemType Directory -Force -Path $runDir | Out-Null
$cases=@(
  @{Exe='Proj-Win64-Shipping';  Path='D:\Games\Jane Smith\Binaries\Win64\Proj-Win64-Shipping.exe'; Share=$false}
  @{Exe='Demo-Win64-Shipping';  Path='D:\Work\ClientX_Confidential\Builds\Demo-Win64-Shipping.exe'; Share=$false}
    # QA 2026-12-14: a plain \Games\ folder, not a store library, not -Shipping: found only by its folder -> never shared
    @{Exe='SecretProject2026';   Path='D:\Games\Jane\SecretProject2026\SecretProject2026.exe'; Share=$false}
    @{Exe='ClientX_Confidential_Build'; Path='D:\Games\ClientX\ClientX_Confidential_Build.exe'; Share=$false}
    @{Exe='QaPuzzle';            Path='F:\Games\QaPuzzle\QaPuzzle.exe'; Share=$false}
  @{Exe='QaGame-Win64-Shipping';Path='E:\SteamLibrary\steamapps\common\QA Test Game\QaGame\Binaries\Win64\QaGame-Win64-Shipping.exe'; Share=$true; Want='QA Test Game'}
  @{Exe='QaShooter_EAC';        Path='E:\SteamLibrary\steamapps\common\QaShooter\QaShooter_EAC.exe'; Share=$true; Want='QaShooter'}
    # QA 22 Dec 2026 (Q-082): only open, never in front - no session, never shared
  @{Exe='QaCompanion';         Path='E:\SteamLibrary\steamapps\common\QaCompanion\QaCompanion.exe'; Share=$false; OnlyOpen=$true}
)
$started=New-Object System.Collections.Generic.List[object]
try{
  foreach($c in $cases){
    $exe=Join-Path $runDir ($c.Exe+'.exe'); Copy-Item "$env:SystemRoot\System32\PING.EXE" $exe -Force
    $p=Start-Process -FilePath $exe -ArgumentList '-n','60','127.0.0.1' -WindowStyle Hidden -PassThru; $started.Add($p)
    $global:FakePaths=@{ ([int]$p.Id)=$c.Path }; $script:GameFolderCache.Clear(); Start-Sleep -Milliseconds 400
    $snapGame=Get-GameSnapshot
    if([int]$snapGame.ProcessId -ne [int]$p.Id){ $out.Add(("INCONCLUSIVE C {0}: detection picked PID {1} ({2}), not ours {3}" -f $c.Exe,$snapGame.ProcessId,$snapGame.ProcessName,$p.Id)); $fails++; Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; continue }
    $script:Yum.GameSession=$null; $script:Yum.GameWasRunning=$false; $script:Yum.LastGamePid=0; $script:Yum['GameCandidate']=$null; $script:Yum['GameAutoCleanAt']=$null
    $t0=(Get-Date).AddMinutes(-5)
    # QA 22 Dec 2026 (Q-082): a game counts as played only after about half a minute in front. YUMRAM's own counting is used, with the
    # test's clock: the made-up game is "in front" the whole minute, QaCompanion never. The real window is tried in GameShare5293.ps1.
    $count=[bool](Get-Command Update-GameFront -ErrorAction SilentlyContinue); if($count){ $script:GameFront=@{}; $script:GameFrontAt=$null }
    for($i=0;$i -le 60;$i+=2){
      if($count){ [void](Update-GameFront -Hits @($snapGame) -ForegroundPid $(if($c['OnlyOpen']){0}else{[int]$p.Id}) -ForegroundPath $(if($c['OnlyOpen']){''}else{$c.Path}) -FullScreen $false -Now $t0.AddSeconds($i)) }
      Update-YumGameState -Snapshot ([pscustomobject]@{Game=$snapGame;Memory=[pscustomobject]@{AvailableGB=6.0;TotalGB=15.7};CPU=20;GPU3D=50}) -Now $t0.AddSeconds($i) -ParentOf { param($x) 0 } -IsAlive { param($x) $true } }
    $out.Add(("INFO C {0}: session '{1}'" -f $c.Exe,$(if($null -ne $script:Yum.GameSession){$script:Yum.GameSession.Name}else{'(none)'})))
    Stop-YumGameSession
    Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
  }
  $local=@(); try{ $local=@((Get-Content (Join-Path $tmp 'game-sessions.json') -Raw | ConvertFrom-Json) | ForEach-Object { $_ }) }catch{}
  $played=@($cases | Where-Object { -not $_['OnlyOpen'] }).Count
  Check ($local.Count -eq $played) ("C all {1} played games tracked locally (game-sessions.json has {0})" -f $local.Count,$played)
  if($count){ Check (-not @($local | Where-Object { [string]$_.Name -match 'QaCompanion' })) 'C a game that was only open is not kept as played' }
  $payload=New-YumGameSessionsPayload -Sessions @(Get-YumGameSessionsForSharing) -Machine ([pscustomobject]@{Cpu='QA CPU';CpuKey='qa';Cores=8;Threads=16;Hybrid=$false;Laptop=$true;Windows='26300'}) -Gpu 'QA GPU' -RamGB 16
  $text=if($null -ne $payload){ ConvertTo-Json -InputObject $payload -Depth 6 }else{ '' }
  $names=@(if($null -ne $payload){ @($payload.Games) | ForEach-Object { [string]$_.Game } })
  $out.Add(('INFO C shared game names: {0}' -f ($names -join ' | ')))
  foreach($c in $cases){
    if($c.Share){ Check ($names -contains $c.Want) ("C {0} shared as '{1}'" -f $c.Exe,$c.Want) }
    else{ $own=($c.Exe -replace '-(Win64|WinGDK)-Shipping$',''); Check (-not @($names | Where-Object { $_ -ieq $own -or $_ -ieq $c.Exe })) ("C name-only {0} has NO row in the share payload" -f $c.Exe) }
  }
  foreach($bad in 'Jane','Smith','ClientX','Confidential','Secret','Win64','Shipping','_EAC','_BE','\\'){ Check ($text -notmatch [regex]::Escape($bad).Replace('\\\\','\\')) ("C payload text has no '{0}'" -f $bad) }
}finally{
  foreach($p in $started){ try{ if(-not $p.HasExited){ $p.Kill() } }catch{} }
  Start-Sleep -Milliseconds 300
  Remove-Item -Recurse -Force $runDir -ErrorAction SilentlyContinue
  Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
}
$out; "RESULT: $fails FAIL"
if($Ci -and $fails -gt 0){ exit 1 }
