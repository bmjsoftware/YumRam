#requires -Version 5.1
# QA, 22 Dec 2026 (Q-048, CEO's question): a VPN tunnel was removed, its block stayed, and YUMRAM was uninstalled. Is there a way
# back WITHOUT a command, by installing the same YUMRAM again? Published version, taken from WayBack5293 (run 51177760377, all passed).
# GITHUB'S MACHINES ONLY: it takes the machine's internet away for a few minutes at a time. It stops at once anywhere else.
#   AGAIN-1  installing again is enough to get the Windows service "YUMRAM VPN unblock" back
#   AGAIN-2  installed again, then any VPN file is added (its server can't be reached), then that service is started
#   AGAIN-3  the same with a file of the same name as the removed tunnel
#   ORD-1    the account that added the tunnel, without administrator rights, may start the service
#   ORD-2    another account without administrator rights may not (the service's rights name one account; here that name is swapped)
# AGAIN rows are judged only when the internet was really gone before. ORD rows start the service by code, not by a click.
# A helper outside this script gives the internet back after 8 minutes whatever happens, or GitHub would lose the machine.
# Needs GuardStatus5290.ps1 and SecurityPage5293.ps1 next to it.
param(
    [Parameter(Mandatory=$true)][string]$Out,
    [string]$Setup='',[string]$SetupSha='',[string]$Tag='v5.29.0',[string]$Version=''
)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only: this test takes the internet away.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='WayBackAgain'
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0; $script:Notes=0

function Import-From([string]$File,[string[]]$Names,[switch]$Types){
    $f=Join-Path $PSScriptRoot $File; $tk=$null; $er=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($f,[ref]$tk,[ref]$er); if($er.Count){ throw "$File does not parse" }
    $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
    foreach($n in $Names){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n in $File" }; $x.Extent.Text }
    if($Types){ foreach($l in [IO.File]::ReadAllLines($f)){ if($l -match '^Add-Type '){ $l } } }
}
foreach($t in @(Import-From 'GuardStatus5290.ps1' @('Say','Result','Invoke-Native','Read-LogShared','Get-LogSince','Get-YumProcs','Get-WindowAnswer','Find-All','Move-Pointer','Move-PointerToTaskbar','Find-SecurityButton','Get-AllNames') -Types)){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SecurityPage5293.ps1' @('Note','Finish','Set-Config','Stop-Yum','Start-Yum','Get-El','Invoke-El','Save-Picture'))){ . ([scriptblock]::Create($t)) }
Add-Type -AssemblyName System.Drawing; Add-Type -AssemblyName System.ServiceProcess
$pics=Join-Path $Out 'pictures'; New-Item -ItemType Directory -Path $pics -Force | Out-Null

# ---- the setup: a kept file with its checksum, or the published one checked against the release
if($Setup){
    if($SetupSha -notmatch '^[0-9a-fA-F]{64}$'){ throw 'a kept setup needs -SetupSha' }
    $h=(Get-FileHash -LiteralPath $Setup -Algorithm SHA256).Hash; if($h -ne $SetupSha){ throw "not the expected setup ($h)" }; $v=$Version; $src='kept file, checksum right'
} else {
    $v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
    $d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $Setup=Join-Path $d $n; $h=(Get-FileHash -LiteralPath $Setup -Algorithm SHA256).Hash; if($h -ne $sha){ throw 'not the published file' }; $src='published (equals the release digest)'
}
$os=Get-CimInstance Win32_OperatingSystem
Say ('Machine: {0} build {1}; WayBackAgain; YUMRAM {2}, setup SHA-256 {3}, {4}' -f $os.Caption,$os.BuildNumber,$v,$h.ToLowerInvariant(),$src)
$dir=Join-Path $env:LOCALAPPDATA 'QaWayBackAgain\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'
$p=Start-Process -FilePath $Setup -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
if($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw ('setup exit {0}' -f $p.ExitCode) }

# ---- the two tunnels, added by YUMRAM's own published code in a process of its own
$hp=Join-Path $Out 'tunnels.ps1'
[IO.File]::WriteAllText($hp,'param([string]$Dir,[string]$Work)
$ErrorActionPreference="Stop"; . (Join-Path $Dir "App\Bootstrap.ps1"); Initialize-YumConfig
$a=New-YumWgKeyPair; $b=New-YumWgKeyPair
$ca="[Interface]`nPrivateKey = $($a.Private)`nAddress = 10.77.1.2/32`nDNS = 10.77.2.1`nListenPort = 51902`n`n[Peer]`nPublicKey = $($b.Public)`nAllowedIPs = 0.0.0.0/0`nEndpoint = 127.0.0.1:51901`nPersistentKeepalive = 15`n"
$cb="[Interface]`nPrivateKey = $($b.Private)`nAddress = 10.77.2.1/32`nListenPort = 51901`n`n[Peer]`nPublicKey = $($a.Public)`nAllowedIPs = 10.77.1.2/32`nEndpoint = 127.0.0.1:51902`nPersistentKeepalive = 15`n"
# both at the same time: a tunnel that gets no answer for 22 s gives up, and only the other one can answer it
$stat=Join-Path $env:ProgramData "YUMRAM\VpnStatus"
function Get-Run([string]$N){ return [string](Get-Service -Name ("YumTunnel`$"+$N) -ErrorAction SilentlyContinue | ForEach-Object { $_.Status }) }
function Get-Told([string]$N){ try{ return [string](([IO.File]::ReadAllText((Join-Path $stat ($N+".json"))) | ConvertFrom-Json).State) }catch{ return "nothing" } }
$j1=Start-YumWireGuardAdd -Path (Join-Path $Work "qa-server.conf") -Text $cb
for($i=0;$i -lt 360;$i++){ if((Get-Run $j1.Name) -eq "Running" -or $null -ne (Read-YumVpnAdminResult -Job $j1.Job)){ break }; Start-Sleep -Milliseconds 500 }
$j2=Start-YumWireGuardAdd -Path (Join-Path $Work "qa-full.conf") -Text $ca
$r1=$null; $r2=$null; $again=0
for($i=0;$i -lt 180 -and ($null -eq $r1 -or $null -eq $r2);$i++){
    Start-Sleep 1; if($null -eq $r1){ $r1=Read-YumVpnAdminResult -Job $j1.Job }; if($null -eq $r2){ $r2=Read-YumVpnAdminResult -Job $j2.Job }
    if($null -ne $r1 -and $null -eq $r2 -and (Get-Run $j1.Name) -ne "Running"){ $again++; Start-Service -Name ("YumTunnel`$"+$j1.Name) -ErrorAction SilentlyContinue }
}
Remove-YumVpnStaging -Job $j1.Job; Remove-YumVpnStaging -Job $j2.Job
foreach($q in @(@("qa-server",$r1),@("qa-full",$r2))){ if($null -eq $q[1]){ "INFO $($q[0]): the helper gave no answer" }else{ "INFO $($q[0]): the helper said ok=$($q[1].Ok) $(@($q[1].Errors) -join " ")" } }
"INFO qa-server started again $again times"; if($null -eq $r2 -or -not $r2.Ok){ "ADD qa-full: ok=False"; exit 1 }
for($i=0;$i -lt 20 -and -not ((Get-Told $j1.Name) -eq "Connected" -and (Get-Told $j2.Name) -eq "Connected");$i++){ Start-Sleep 1 }
foreach($j in $j1,$j2){ "ADD $($j.Name): ok=$((Get-Run $j.Name) -eq "Running" -and (Get-Told $j.Name) -eq "Connected") service $(Get-Run $j.Name), engine says $(Get-Told $j.Name), full=$($j.Info.FullTunnel) killswitch=$($j.Info.KillSwitch)" }
Add-YumWireGuardListItem -Name $j2.Name -Label "QA full" -Info $j2.Info
',(New-Object Text.UTF8Encoding $false))
# a copy of the engine for the helper: an uninstall deletes YUMRAM's own
$spare=Join-Path $Out 'engine-for-the-helper.exe'; Copy-Item -LiteralPath (Join-Path $dir 'Core\YumTunnel.exe') -Destination $spare
$full='yum-qa-full'; $srv='yum-qa-server'; $svcFull='YumTunnel$'+$full; $svcSrv='YumTunnel$'+$srv; $eng=Join-Path $env:ProgramData 'YUMRAM\Vpn\YumTunnel.exe'

# ---- the helper that gives the internet back by itself
$rp=Join-Path $Out 'rescue.ps1'
[IO.File]::WriteAllText($rp,'param([string]$Mark,[string]$Eng,[string]$Full)
Start-Sleep 480
try{ [IO.File]::WriteAllText($Mark,(Get-Date).ToString("HH:mm:ss")) }catch{}
for($i=0;$i -lt 3;$i++){ Stop-Service -Name ("YumTunnel$"+$Full) -Force -ErrorAction SilentlyContinue; if(Test-Path -LiteralPath $Eng){ & $Eng --unblock $Full | Out-Null; Stop-Service -Name "YumTunnel`$yum-qa-other" -Force -ErrorAction SilentlyContinue; & $Eng --unblock yum-qa-other | Out-Null }; Start-Sleep 20 }',(New-Object Text.UTF8Encoding $false))
$script:Helper=$null; $script:Mark=''
function Start-Helper([string]$Case){ $script:Mark=Join-Path $Out "rescue-$Case.txt"; $script:Helper=Start-Process powershell.exe -WindowStyle Hidden -PassThru -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',('"{0}"' -f $rp),'-Mark',('"{0}"' -f $script:Mark),'-Eng',('"{0}"' -f $spare),'-Full',$full }
function Stop-Helper{ if($script:Helper -and -not $script:Helper.HasExited){ try{ $script:Helper.Kill() }catch{} }; $script:Helper=$null }
function Test-Port([string]$To){ $c=New-Object Net.Sockets.TcpClient; try{ $a=$c.BeginConnect($To,443,$null,$null); if(-not $a.AsyncWaitHandle.WaitOne(4000)){ return $false }; $c.EndConnect($a); return $true }catch{ return $false }finally{ $c.Close() } }
# the internet counts as there only when an address answers AND a name can be looked up and answers
function Test-Net{ if(-not ((Test-Port '1.1.1.1') -or (Test-Port '8.8.8.8'))){ return $false }; Clear-DnsClientCache -ErrorAction SilentlyContinue; return (Test-Port 'github.com') }
function Wait-Net([int]$Seconds){ $w=[Diagnostics.Stopwatch]::StartNew(); while($w.Elapsed.TotalSeconds -lt $Seconds){ if(Test-Net){ return [int]$w.Elapsed.TotalSeconds }; Start-Sleep 2 }; return -1 }
function Get-Engine{ $st=$null; try{ $st=[IO.File]::ReadAllText((Join-Path $env:ProgramData "YUMRAM\VpnStatus\$full.json")) | ConvertFrom-Json }catch{}; $s=Get-Service -Name $svcFull -ErrorAction SilentlyContinue; return ('service {0}, engine says {1}' -f $(if($s){$s.Status}else{'missing'}),$(if($st){$st.State}else{'nothing'})) }
function Set-Block{   # the tunnel on, as after Connect
    $q=Get-Service -Name $svcSrv; if($q.Status -ne 'Running'){ Start-Service -Name $svcSrv }
    $s=New-Object System.ServiceProcess.ServiceController $svcFull; if($s.Status -ne 'Running'){ $s.Start([string[]]@('connect')); $s.WaitForStatus('Running',[TimeSpan]::FromSeconds(30)) }; $s.Dispose()
    for($i=0;$i -lt 20;$i++){ if((Get-Engine) -match 'Connected'){ break }; Start-Sleep 2 }; Say ('VPN on: '+(Get-Engine))
}
function Break-Engine{  # an engine that ended and doesn't come back. Windows restarts it after every crash (second run, 22 Dec), so its restart rule is taken away first.
    $o=Invoke-Native { & sc.exe failure $svcFull reset= 0 actions= '""' }; Say ('restart rule taken away: exit code {0}' -f $LASTEXITCODE)
    $id=[int](Get-CimInstance Win32_Service -Filter "Name='$svcFull'").ProcessId; if($id){ Stop-Process -Id $id -Force -ErrorAction SilentlyContinue }
    $dead=$true; for($i=0;$i -lt 20;$i++){ Start-Sleep 2; if([int](Get-CimInstance Win32_Service -Filter "Name='$svcFull'").ProcessId){ $dead=$false; break } }
    Say ('engine ended, 40 s watched: '+(Get-Engine)); return $dead
}
function Start-Unblock{  # as "Start" in the Services window. The service ends by itself after its work, which Start-Service reports as an error.
    $c=New-Object System.ServiceProcess.ServiceController 'YumTunnelUnblock'; $said='started'
    try{ $c.Start() }catch{ $e=$_.Exception; while($e.InnerException){ $e=$e.InnerException }; $said='not started: '+$e.Message }
    try{ Start-Sleep 1; $c.Refresh(); if($c.Status -ne 'Stopped'){ $c.WaitForStatus('Stopped',[TimeSpan]::FromSeconds(30)) } }catch{ $said+='; still running after 30 s' }finally{ $c.Dispose() }
    $w=Get-CimInstance Win32_Service -Filter "Name='YumTunnelUnblock'"; Say ('"YUMRAM VPN unblock": {0}; now {1}, exit code {2}' -f $said,$w.State,$w.ExitCode)
    $l=Join-Path $env:ProgramData 'YUMRAM\VpnStatus\YumTunnel-tools.log'; if(Test-Path -LiteralPath $l){ foreach($x in @(Get-Content -LiteralPath $l | Where-Object { $_ -match 'unblock service' } | Select-Object -Last 6)){ Say ('TOOLS LOG '+$x) } }
}
function Test-Gone([string]$Case){ $a=Test-Net; Start-Sleep 15; $b=Test-Net; $gone=(-not $a -and -not $b); Say ('{0}: internet there {1}, 15 s later {2}' -f $Case,$a,$b); if(-not $gone){ Note "${Case}: the internet was not gone, so the way back is not judged" }; return $gone }
function Close-Case([string]$Case,[int]$Took,[string]$What){
    $late=Test-Path -LiteralPath $script:Mark; Stop-Helper
    if($late){ Note ("${Case}: the helper had to step in, so this way did not bring the internet back within 8 minutes"); Result $Case $false ($What+': not within the time') ; return }
    $hold=$false; if($Took -ge 0){ Start-Sleep 30; $hold=Test-Net }
    Result $Case ($Took -ge 0 -and $hold) ('{0}: internet back after {1} s (-1 = not within the wait), still there 30 s later {2}; {3}' -f $What,$Took,$hold,(Get-Engine))
}
function Restore-Net([string]$Case){ if(-not (Test-Net)){ Stop-Service -Name $svcFull -Force -ErrorAction SilentlyContinue; [void](Invoke-Native { & $spare --unblock $full }); Stop-Service -Name 'YumTunnel$yum-qa-other' -Force -ErrorAction SilentlyContinue; [void](Invoke-Native { & $spare --unblock yum-qa-other }); Say ('{0}: internet given back by the test: {1}' -f $Case,(Wait-Net 60)) }; Stop-Helper }
function Open-Vpn{ Start-Yum; Invoke-El (Get-El 'Vpn'); Start-Sleep 12; $script:Win.FindFirst([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition) | Out-Null }
function Get-Words{ $r=@(); foreach($i in 'BigState','BigSub','BigPowerText'){ $e=Get-El $i; if($e){ $r+=('"'+([string]$e.Current.Name -replace '\s+',' ').Trim()+'"') } }; return ($r -join ' / ') }
function Test-Shown($El){ if(-not $El){ return $false }; try{ return (-not $El.Current.IsOffscreen -and $El.Current.IsEnabled) }catch{ return $false } }

$ready=$false
try{
    if(-not (Test-Net)){ throw 'this machine has no internet before the test' }
    Set-Config @{ViewMode=$null}; Start-Helper 'add'
    $o=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $hp -Dir $dir -Work $Out }; $o | Where-Object { [string]$_ -match '^(ADD|INFO)|rror' } | Select-Object -First 12 | ForEach-Object { Say ([string]$_) }
    if(@($o | Where-Object { [string]$_ -match '^ADD .*ok=True' }).Count -ne 2){ Note 'the two tunnels could not be added on this machine; nothing is judged' }
    else{ $ready=$true; Say ('after adding: '+(Get-Engine)) }
}catch{ Result 'ADD' $false ('error: '+$_.Exception.Message) }finally{ Restore-Net 'ADD' }

$rm=Join-Path $Out 'remove.ps1'
[IO.File]::WriteAllText($rm,'param([string]$Dir,[string]$Name)
$ErrorActionPreference="Stop"; . (Join-Path $Dir "App\Bootstrap.ps1"); Initialize-YumConfig
$j=Start-YumVpnAdmin -Action Remove -Parameters @{Name=$Name;Exe=[string](Find-YumWireGuard)}
$r=$null; for($i=0;$i -lt 60 -and $null -eq $r;$i++){ Start-Sleep 2; $r=Read-YumVpnAdminResult -Job $j }
if($r -and -not $r.PSObject.Properties["NotRun"]){ Remove-YumWireGuardListItem -Name $Name }
"REMOVE: answer=$($null -ne $r) ok=$($r.Ok) errors: $(@($r.Errors) -join " ")"; "REMOVE: tunnels in the list now: $(@(Get-YumWireGuardList).Count)"',(New-Object Text.UTF8Encoding $false))
function Invoke-Uninstall{
    $q=[string](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\YUMRAM').QuietUninstallString; if($q -notmatch '^"([^"]+)"\s*(.*)$'){ throw 'no uninstall entry' }
    $x=Start-Process -FilePath $Matches[1] -ArgumentList $Matches[2] -PassThru; [void]$x.WaitForExit(180000); Start-Sleep 5; Say ('uninstalled, exit code {0}; program still there {1}; VPN services left: {2}' -f $x.ExitCode,(Test-Path (Join-Path $dir 'YUMRAM.exe')),(@(Get-Service -Name 'YumTunnel*' -ErrorAction SilentlyContinue | ForEach-Object Name) -join ', '))
}
function Install-Again{ $x=Start-Process -FilePath $Setup -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $x.WaitForExit(180000) -or $x.ExitCode -ne 0){ throw 'setup did not finish' } }
function New-Fresh{
    Stop-Yum; if(Test-Path (Join-Path $dir 'YUMRAM.exe')){ Invoke-Uninstall }; Install-Again; Set-Config @{ViewMode=$null}
    $o=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $hp -Dir $dir -Work $Out }; $o | Where-Object { [string]$_ -match '^(ADD|INFO)|rror' } | Select-Object -First 12 | ForEach-Object { Say ([string]$_) }
    if(@($o | Where-Object { [string]$_ -match '^ADD .*ok=True' }).Count -ne 2){ throw 'the two tunnels could not be added again' }
}
function Remove-Stuck([string]$Case){   # $true = tunnel gone and block still on
    $sec=New-Object Security.AccessControl.MutexSecurity; $sec.SetSecurityDescriptorSddlForm('O:BAD:P(A;;GA;;;SY)(A;;GA;;;BA)'); $made=$false
    $m=[Threading.Mutex]::new($false,('Global\YUMRAM-VPN-WFP-'+$full),[ref]$made,$sec); if(-not $m.WaitOne(15000)){ $m.Dispose(); throw 'the lock could not be taken' }
    try{ $o=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $rm -Dir $dir -Name $full }; $o | Where-Object { [string]$_ -match '^REMOVE|rror' } | Select-Object -First 8 | ForEach-Object { Say ("${Case} "+[string]$_) } }finally{ $m.ReleaseMutex(); $m.Dispose() }
    $svc=[bool](Get-Service -Name $svcFull -ErrorAction SilentlyContinue); $conf=Test-Path (Join-Path $env:ProgramData "YUMRAM\Vpn\$full.conf"); Say ("${Case}: after removing: service there $svc, config there $conf"); return (-not $svc -and -not $conf)
}
$ad=Join-Path $Out 'addfile.ps1'
[IO.File]::WriteAllText($ad,'param([string]$Dir,[string]$Work,[string]$File,[string]$Server)
$ErrorActionPreference="Stop"; . (Join-Path $Dir "App\Bootstrap.ps1"); Initialize-YumConfig
$a=New-YumWgKeyPair; $b=New-YumWgKeyPair
$c="[Interface]`nPrivateKey = $($a.Private)`nAddress = 10.77.9.2/32`nDNS = 1.1.1.1`n`n[Peer]`nPublicKey = $($b.Public)`nAllowedIPs = 0.0.0.0/0`nEndpoint = $Server`n"
$j=Start-YumWireGuardAdd -Path (Join-Path $Work $File) -Text $c
$r=$null; for($i=0;$i -lt 60 -and $null -eq $r;$i++){ Start-Sleep 2; $r=Read-YumVpnAdminResult -Job $j.Job }; Remove-YumVpnStaging -Job $j.Job
"ADDFILE $($j.Name): answer=$($null -ne $r) ok=$($r.Ok) state=$($r.State) errors: $(@($r.Errors) -join " ")"',(New-Object Text.UTF8Encoding $false))
function Get-UnblockService{ return [bool](Get-Service -Name 'YumTunnelUnblock' -ErrorAction SilentlyContinue) }
function Invoke-Again([string]$Case,[string]$File,[string]$Server,[switch]$Alone){
    Start-Helper $Case; New-Fresh; Stop-Helper; Start-Helper $Case; Set-Block; $dead=Break-Engine
    if(-not $dead){ Note "${Case}: the engine came back; not judged"; return }
    if(-not (Remove-Stuck $Case)){ Note "${Case}: the tunnel was not removed; not judged"; return }
    Invoke-Uninstall; if(-not (Test-Gone $Case)){ return }
    Install-Again; Start-Yum; Start-Sleep 20; $s=Get-UnblockService; $w=Test-Net; Say ('{0}: installed again and started: service "YUMRAM VPN unblock" there {1}, internet there {2}' -f $Case,$s,$w)
    if($Alone){ Result 'AGAIN-1' ($s -or $w) ('installing again is enough: service there {0}, internet there {1}' -f $s,$w); Save-Picture 'AGAIN-1' }
    Stop-Yum; if($w){ Note "${Case}: the internet was back before the file was added; not judged"; return }
    $o=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $ad -Dir $dir -Work $Out -File $File -Server $Server }; $o | Where-Object { [string]$_ -match '^ADDFILE|rror' } | Select-Object -First 8 | ForEach-Object { Say ("${Case} "+[string]$_) }
    $w=Test-Net; Say ('{0}: file added: service there {1}, internet there {2}' -f $Case,(Get-UnblockService),$w)
    if($w){ Close-Case $Case 0 'installed again, VPN file added; the internet was back without the service' ; return }
    if(-not (Get-UnblockService)){ Result $Case $false 'the service was still missing after a VPN file was added'; return }
    Start-Unblock; $t=Wait-Net 90; Close-Case $Case $t 'installed again, VPN file added, "YUMRAM VPN unblock" started'
}
# starts the service without administrator rights and says what Windows answered
$bu=Join-Path $env:LOCALAPPDATA 'qa-basic.ps1'; $ba=Join-Path $env:LOCALAPPDATA 'qa-basic.txt'
[IO.File]::WriteAllText($bu,'param([string]$To)
Add-Type -AssemblyName System.ServiceProcess; $admin=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$said="started"; try{ (New-Object System.ServiceProcess.ServiceController "YumTunnelUnblock").Start() }catch{ $e=$_.Exception; while($e.InnerException){ $e=$e.InnerException }; $said="refused: "+$e.Message }
[IO.File]::WriteAllText($To,("admin={0}; {1}" -f $admin,$said))',(New-Object Text.UTF8Encoding $false))
function Start-AsBasic{
    if(Test-Path -LiteralPath $ba){ Remove-Item -LiteralPath $ba -Force }
    $o=Invoke-Native { & runas.exe /trustlevel:0x20000 ('powershell.exe -NoProfile -ExecutionPolicy Bypass -File "{0}" -To "{1}"' -f $bu,$ba) }
    for($i=0;$i -lt 30 -and -not (Test-Path -LiteralPath $ba);$i++){ Start-Sleep 2 }; Start-Sleep 2
    if(-not (Test-Path -LiteralPath $ba)){ return ('no answer; runas exit code {0}' -f $LASTEXITCODE) }; return [IO.File]::ReadAllText($ba)
}
if($ready){
    try{ Invoke-Again 'AGAIN-2' 'qa-other.conf' 'vpn-qa.invalid:51820' -Alone }catch{ Result 'AGAIN-2' $false ('error: '+$_.Exception.Message) }finally{ Restore-Net 'AGAIN-2' }
    try{ Invoke-Again 'AGAIN-3' 'qa-full.conf' '127.0.0.1:51901' }catch{ Result 'AGAIN-3' $false ('error: '+$_.Exception.Message) }finally{ Restore-Net 'AGAIN-3' }
    try{
        if(-not (Get-UnblockService)){ Note 'ORD: no unblock service on this machine; not judged' }
        else{
            $x=Start-AsBasic; Say ('ORD-1: '+$x)
            if($x -notmatch 'admin=False'){ Note 'ORD: no process without administrator rights could be made; not judged' }
            else{
                Result 'ORD-1' ($x -match 'started') ('the account that added the tunnel, without administrator rights: '+$x); Start-Sleep 10
                $sd=((Invoke-Native { & sc.exe sdshow YumTunnelUnblock }) -join '').Trim(); $me=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
                if(-not $sd.Contains($me)){ Note 'ORD-2: the service does not name this account; not judged' }
                else{ $o=Invoke-Native { & sc.exe sdset YumTunnelUnblock ($sd.Replace($me,'S-1-5-21-1111111111-1111111111-1111111111-1001')) }; Say ('ORD-2: rights swapped, exit code {0}' -f $LASTEXITCODE)
                    $y=Start-AsBasic; Result 'ORD-2' ($y -match 'admin=False; refused') ('another account without administrator rights: '+$y); $o=Invoke-Native { & sc.exe sdset YumTunnelUnblock $sd } }
            }
        }
    }catch{ Result 'ORD' $false ('error: '+$_.Exception.Message) }
}
$tl=Join-Path $env:ProgramData 'YUMRAM\VpnStatus\YumTunnel-tools.log'; if(Test-Path -LiteralPath $tl){ foreach($l in @(Get-Content -LiteralPath $tl | Select-Object -Last 25)){ Say ('TOOLS LOG '+$l) } }
Stop-Yum; foreach($n in $svcFull,$svcSrv,'YumTunnel$yum-qa-other'){ try{ Stop-Service -Name $n -Force -ErrorAction SilentlyContinue }catch{} }
foreach($f in 'qa-server.conf','qa-full.conf','qa-other.conf'){ $x=Join-Path $Out $f; if(Test-Path -LiteralPath $x){ Remove-Item -LiteralPath $x -Force; Note "a tunnel file was written in plain text: $f (removed)" } }
if(@($script:Rows | Where-Object { $_.Id -match '^(AGAIN|ORD)-' }).Count -lt 5){ Result 'EVIDENCE' $false 'not every row was judged in this run' }
Say 'NOT TESTED here: real clicks, a second Windows account, a restart, the free VPN''s own Connect without internet.'; Finish
