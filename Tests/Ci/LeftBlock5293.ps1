#requires -Version 5.1
# QA, 22 Dec 2026 (Q-048): 5.29.0 leaves its VPN's internet block on and is uninstalled with its own uninstaller. Then the fixed
# 5.29.3 is installed. Does it say so, is "Remove the block" where the person looks, and does it bring the internet back?
# GITHUB'S MACHINES ONLY: it takes the machine's internet away for a few minutes at a time. It stops at once anywhere else.
#   LEFT-found    YUMRAM's own log says that a block is left
#   LEFT-simple   the button is on the VPN page as it opens by default (simple view)
#   LEFT-removed  pressing it (simple view, else detailed view) brings the internet back
#   LEFT-after    after a new start nothing is said any more and the helper service is gone
#   MARK-*        the same for a block that 5.29.3 itself could not remove (its tunnel stays in the list)
#   OTHER         5.29.0 was installed again and another VPN file added before the update to 5.29.3: internet back, or a button?
# A helper outside this script gives the internet back after 10 minutes whatever happens, or GitHub would lose the machine.
param([Parameter(Mandatory=$true)][string]$Out,[string]$Setup='',[string]$SetupSha='',[string]$Tag='v5.29.0',[string]$Version='')
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only: this test takes the internet away.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='LeftBlock'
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

# ---- two setups: the fixed one, built here, and the published 5.29.0, checked against the release
if(-not $Setup -or $SetupSha -notmatch '^[0-9a-fA-F]{64}$'){ throw 'this test needs a built setup and its checksum' }
$hn=(Get-FileHash -LiteralPath $Setup -Algorithm SHA256).Hash; if($hn -ne $SetupSha){ throw "not the expected setup ($hn)" }
$v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
$sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
$d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
$Old=Join-Path $d $n; $h=(Get-FileHash -LiteralPath $Old -Algorithm SHA256).Hash; if($h -ne $sha){ throw 'not the published file' }; $src='published (equals the release digest)'
$os=Get-CimInstance Win32_OperatingSystem
Say ('Machine: {0} build {1}; LeftBlock; first YUMRAM {2} {3}, {4}; then the built {5} {6}' -f $os.Caption,$os.BuildNumber,$v,$h.ToLowerInvariant(),$src,$Version,$hn.ToLowerInvariant())
$dir=Join-Path $env:LOCALAPPDATA 'QaLeftBlock\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'
function Install-File([string]$File){ $x=Start-Process -FilePath $File -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $x.WaitForExit(300000) -or $x.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw 'setup did not finish' }; Say ('installed: version {0}' -f ([IO.File]::ReadAllText((Join-Path $dir 'VERSION'))).Trim()) }
Install-File $Old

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
Start-Sleep 600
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
function Get-Words{ $r=@(); foreach($i in 'BigState','BigSub','BigPowerText'){ $e=Get-El $i; if($e){ $r+=('"'+([string]$e.Current.Name -replace '\s+',' ').Trim()+'"') } }; return ($r -join ' / ') }
function Test-Shown($El){ if(-not $El){ return $false }; try{ return (-not $El.Current.IsOffscreen -and $El.Current.IsEnabled) }catch{ return $false } }

$rm=Join-Path $Out 'remove.ps1'
[IO.File]::WriteAllText($rm,'param([string]$Dir,[string]$Name,[switch]$Keep)
$ErrorActionPreference="Stop"; . (Join-Path $Dir "App\Bootstrap.ps1"); Initialize-YumConfig
$j=Start-YumVpnAdmin -Action Remove -Parameters @{Name=$Name;Exe=[string](Find-YumWireGuard)}
$r=$null; for($i=0;$i -lt 60 -and $null -eq $r;$i++){ Start-Sleep 2; $r=Read-YumVpnAdminResult -Job $j }
if(-not $Keep -and $r -and -not $r.PSObject.Properties["NotRun"]){ Remove-YumWireGuardListItem -Name $Name }
"REMOVE: answer=$($null -ne $r) ok=$($r.Ok) errors: $(@($r.Errors) -join " ")"; "REMOVE: tunnels in the list now: $(@(Get-YumWireGuardList).Count)"',(New-Object Text.UTF8Encoding $false))
function Invoke-Uninstall{
    $q=[string](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\YUMRAM').QuietUninstallString; if($q -notmatch '^"([^"]+)"\s*(.*)$'){ throw 'no uninstall entry' }
    $x=Start-Process -FilePath $Matches[1] -ArgumentList $Matches[2] -PassThru; [void]$x.WaitForExit(180000); Start-Sleep 5; Say ('uninstalled, exit code {0}; program still there {1}; VPN services left: {2}' -f $x.ExitCode,(Test-Path (Join-Path $dir 'YUMRAM.exe')),(@(Get-Service -Name 'YumTunnel*' -ErrorAction SilentlyContinue | ForEach-Object Name) -join ', '))
}
$ad=Join-Path $Out 'addfile.ps1'
[IO.File]::WriteAllText($ad,'param([string]$Dir,[string]$Work,[string]$File,[string]$Server)
$ErrorActionPreference="Stop"; . (Join-Path $Dir "App\Bootstrap.ps1"); Initialize-YumConfig
$a=New-YumWgKeyPair; $b=New-YumWgKeyPair
$c="[Interface]`nPrivateKey = $($a.Private)`nAddress = 10.77.9.2/32`nDNS = 1.1.1.1`n`n[Peer]`nPublicKey = $($b.Public)`nAllowedIPs = 0.0.0.0/0`nEndpoint = $Server`n"
$j=Start-YumWireGuardAdd -Path (Join-Path $Work $File) -Text $c
$r=$null; for($i=0;$i -lt 60 -and $null -eq $r;$i++){ Start-Sleep 2; $r=Read-YumVpnAdminResult -Job $j.Job }; Remove-YumVpnStaging -Job $j.Job
"ADDFILE $($j.Name): answer=$($null -ne $r) ok=$($r.Ok) state=$($r.State) errors: $(@($r.Errors) -join " ")"',(New-Object Text.UTF8Encoding $false))
$ready=$false
try{
    if(-not (Test-Net)){ throw 'this machine has no internet before the test' }
    Set-Config @{ViewMode=$null}; Start-Helper 'add'
    $o=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $hp -Dir $dir -Work $Out }; $o | Where-Object { [string]$_ -match '^(ADD|INFO)|rror' } | Select-Object -First 12 | ForEach-Object { Say ([string]$_) }
    if(@($o | Where-Object { [string]$_ -match '^ADD .*ok=True' }).Count -ne 2){ Note 'the two tunnels could not be added on this machine; nothing is judged' }
    else{ $ready=$true; Say ('after adding: '+(Get-Engine)) }
}catch{ Result 'ADD' $false ('error: '+$_.Exception.Message) }finally{ Restore-Net 'ADD' }

function New-Fresh([string]$File){   # nothing of YUMRAM on the machine, then this version with both tunnels
    Stop-Yum; if(Test-Path (Join-Path $dir 'YUMRAM.exe')){ Invoke-Uninstall }; Install-File $File; Set-Config @{ViewMode=$null}
    $o=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $hp -Dir $dir -Work $Out }; $o | Where-Object { [string]$_ -match '^(ADD|INFO)|rror' } | Select-Object -First 12 | ForEach-Object { Say ([string]$_) }
    if(@($o | Where-Object { [string]$_ -match '^ADD .*ok=True' }).Count -ne 2){ throw 'the two tunnels could not be added again' }
}
function Remove-Stuck([string]$Case,[switch]$Keep){   # removes the tunnel while another program holds the engine's lock, so the block stays
    $sec=New-Object Security.AccessControl.MutexSecurity; $sec.SetSecurityDescriptorSddlForm('O:BAD:P(A;;GA;;;SY)(A;;GA;;;BA)'); $made=$false
    $m=[Threading.Mutex]::new($false,('Global\YUMRAM-VPN-WFP-'+$full),[ref]$made,$sec); if(-not $m.WaitOne(15000)){ $m.Dispose(); throw 'the lock could not be taken' }
    $a=@('-NoProfile','-ExecutionPolicy','Bypass','-File',$rm,'-Dir',$dir,'-Name',$full); if($Keep){ $a+='-Keep' }
    try{ $o=Invoke-Native { powershell.exe @a }; $o | Where-Object { [string]$_ -match '^REMOVE|rror' } | Select-Object -First 8 | ForEach-Object { Say ("${Case} "+[string]$_) } }finally{ $m.ReleaseMutex(); $m.Dispose() }
    $svc=[bool](Get-Service -Name $svcFull -ErrorAction SilentlyContinue); $ses=Test-Path (Join-Path $env:ProgramData "YUMRAM\VpnStatus\$full.session"); Say ("${Case}: after removing: service there $svc, marker there $ses"); return (-not $svc)
}
function New-Block([string]$Case,[string]$File,[switch]$Keep){   # $true = tunnel gone, block on
    Start-Helper $Case; New-Fresh $File; Stop-Helper; Start-Helper $Case; Set-Block; $dead=Break-Engine
    if(-not $dead){ Note "${Case}: the engine came back; not judged"; return $false }
    if(-not (Remove-Stuck $Case -Keep:$Keep)){ Note "${Case}: the tunnel was not removed; not judged"; return $false }
    if(-not $Keep){ Invoke-Uninstall }
    return (Test-Gone $Case)
}
$A=[Windows.Automation.AutomationElement]; $TS=[Windows.Automation.TreeScope]; $CT=[Windows.Automation.ControlType]
function Find-Button{   # a real button with this text, on the screen and usable (the simple view's big button has a name of its own for screen readers)
    $c=New-Object Windows.Automation.AndCondition((New-Object Windows.Automation.PropertyCondition($A::ControlTypeProperty,$CT::Button)),(New-Object Windows.Automation.PropertyCondition($A::NameProperty,'Remove the block')))
    $big=Get-El 'BigPower'; $bt=Get-El 'BigPowerText'; if((Test-Shown $big) -and (($bt -and [string]$bt.Current.Name -eq 'Remove the block') -or [string]$big.Current.Name -eq 'Remove the internet block')){ return $big }
    foreach($e in @($script:Win.FindAll($TS::Descendants,$c))){ if(Test-Shown $e){ return $e } }; return $null
}
function Select-Line([string]$Text){   # picks the list line that holds this text
    $t=$script:Win.FindFirst($TS::Descendants,(New-Object Windows.Automation.PropertyCondition($A::NameProperty,$Text))); $w=[Windows.Automation.TreeWalker]::ControlViewWalker
    while($t -and $t.Current.ControlType -ne $CT::ListItem){ $t=$w.GetParent($t) }; if(-not $t){ return $false }
    ([Windows.Automation.SelectionItemPattern]$t.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern)).Select(); Start-Sleep 2; return $true
}
function Show-Sight([string]$Case){ foreach($x in @(Get-AllNames $script:Win $script:Pids | Where-Object { $_ -match 'internet block|Remove the block|may not load|do not load' } | Select-Object -Unique -First 8)){ Say ("${Case} SEEN "+$x) } }
function Show-Log([string]$Case,[datetime]$Since){ $l=@(Get-LogSince $logf $Since | Where-Object { $_ -match 'VPN' }); foreach($x in @($l | Select-Object -First 8)){ Say ("${Case} LOG "+$x) }; return $l }
function Test-Page([string]$Case,[string]$Line){   # simple view, then the detailed one; presses the button; the internet must come back
    Invoke-El (Get-El 'Vpn'); Start-Sleep 15; $say=Get-Words; Say ("${Case}: simple view says $say"); Show-Sight $Case; Save-Picture "$Case-1-simple"
    $b=Find-Button; Result "$Case-simple" ($null -ne $b) ('"Remove the block" is on the VPN page as it opens: {0}; the page says {1}' -f ($null -ne $b),$say)
    if(-not $b){
        Invoke-El (Get-El 'ViewMode'); Start-Sleep 8; $s=Select-Line $Line; $b=Find-Button; Show-Sight "$Case detailed"; Save-Picture "$Case-2-detailed"
        Say ("${Case}: detailed view: line there $s, button there $($null -ne $b)")
    }
    if(-not $b){ Result "$Case-removed" $false 'no "Remove the block" button in either view'; return }
    if(Test-Net){ Note "${Case}: the internet was back before the button was pressed; not judged"; return }
    Invoke-El $b; $t=Wait-Net 120; Start-Sleep 5; Show-Sight "$Case pressed"; Save-Picture "$Case-3-pressed";
    # 22 Dec, second version: the panel next to the list kept the text and the button of the block that was gone
    Start-Sleep 20; $n=New-Object Windows.Automation.PropertyCondition($A::NameProperty,'Remove the block'); $l=@($script:Win.FindAll($TS::Descendants,$n) | Where-Object { try{ -not $_.Current.IsOffscreen }catch{ $false } }); Show-Sight "$Case 25 s later"; Save-Picture "$Case-4-later"
    if($t -ge 0){ Result "$Case-panel" ($l.Count -eq 0) ('25 s after the internet is back, "Remove the block" is still shown in {0} place(s)' -f $l.Count) }
    Close-Case "$Case-removed" $t '"Remove the block" pressed'
}
if($ready){
    try{
        if(New-Block 'LEFT' $Old){
            Install-File $Setup; Set-Config @{ViewMode=$null}; Say ('LEFT: internet there after installing: {0}' -f (Test-Net)); $t0=Get-Date; Start-Yum
            $l=Show-Log 'LEFT' $t0; Result 'LEFT-found' (@($l | Where-Object { $_ -match '(no longer on this PC|isn.t running) is still there' }).Count -gt 0) 'YUMRAM''s log says at its start that a block is left'
            Test-Page 'LEFT' 'Internet block left by a VPN'
            Stop-Yum; $t1=Get-Date; Start-Yum; Invoke-El (Get-El 'Vpn'); Start-Sleep 15; $l=Show-Log 'LEFT-after' $t1; $b=Find-Button; $sv=[bool](Get-Service -Name 'YumTunnelUnblock' -ErrorAction SilentlyContinue)
            Result 'LEFT-after' ((Test-Net) -and -not $b -and -not $sv -and @($l | Where-Object { $_ -match 'is still there' }).Count -eq 0) ('after a new start: button there {0}, helper service left {1}, internet there {2}' -f ($null -ne $b),$sv,(Test-Net)); Save-Picture 'LEFT-4-after'
        }
    }catch{ Result 'LEFT' $false ('error: '+$_.Exception.Message) }finally{ Restore-Net 'LEFT'; Stop-Yum }
    try{ if(New-Block 'MARK' $Setup -Keep){ $t0=Get-Date; Start-Yum; [void](Show-Log 'MARK' $t0); Test-Page 'MARK' 'VPN tunnel: QA full' } }catch{ Result 'MARK' $false ('error: '+$_.Exception.Message) }finally{ Restore-Net 'MARK'; Stop-Yum }
    try{
        if(New-Block 'OTHER' $Old){
            Install-File $Old; Set-Config @{ViewMode=$null}
            $o=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $ad -Dir $dir -Work $Out -File 'qa-other.conf' -Server 'vpn-qa.invalid:51820' }; $o | Where-Object { [string]$_ -match '^ADDFILE|rror' } | Select-Object -First 8 | ForEach-Object { Say ('OTHER '+[string]$_) }
            if(Test-Net){ Note 'OTHER: the internet was back after the file was added; not judged' }
            else{
                Install-File $Setup; Set-Config @{ViewMode=$null}; $t0=Get-Date; Start-Yum; [void](Show-Log 'OTHER' $t0); Invoke-El (Get-El 'Vpn'); Start-Sleep 15; $w=Test-Net; $b=Find-Button; $say=Get-Words; Show-Sight 'OTHER'; Save-Picture 'OTHER-1-simple'
                if(-not $w -and -not $b){ Invoke-El (Get-El 'ViewMode'); Start-Sleep 8; [void](Select-Line 'Internet block left by a VPN'); $b=Find-Button; Save-Picture 'OTHER-2-detailed' }
                Result 'OTHER' ($w -or $b) ('updated to 5.29.3 with another VPN file added: internet there {0}, "Remove the block" in one of the views {1}; the page says {2}' -f $w,($null -ne $b),$say)
            }
        }
    }catch{ Result 'OTHER' $false ('error: '+$_.Exception.Message) }finally{ Restore-Net 'OTHER'; Stop-Yum }
}
$tl=Join-Path $env:ProgramData 'YUMRAM\VpnStatus\YumTunnel-tools.log'; if(Test-Path -LiteralPath $tl){ foreach($l in @(Get-Content -LiteralPath $tl | Select-Object -Last 25)){ Say ('TOOLS LOG '+$l) } }
foreach($n in $svcFull,$svcSrv,'YumTunnel$yum-qa-other'){ try{ Stop-Service -Name $n -Force -ErrorAction SilentlyContinue }catch{} }
foreach($f in 'qa-server.conf','qa-full.conf','qa-other.conf'){ $x=Join-Path $Out $f; if(Test-Path -LiteralPath $x){ Remove-Item -LiteralPath $x -Force; Note "a tunnel file was written in plain text: $f (removed)" } }
if(@($script:Rows | Where-Object { $_.Id -match '^(LEFT-(found|simple|removed|after)|MARK-(simple|removed)|OTHER)$' }).Count -lt 7){ Result 'EVIDENCE' $false 'not every row was judged in this run' }
Say 'NOT TESTED here: real clicks, the message by the clock (only that YUMRAM noticed), an account that is not an administrator, a restart.'; Finish
