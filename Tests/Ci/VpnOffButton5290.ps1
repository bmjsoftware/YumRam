#requires -Version 5.1
# QA, 23 Dec 2026 (Q-138, CEO's ask): the PUBLISHED 5.29.0 on a real screen: the block is on, the VPN server gives no answer.
# What does the VPN page say, and do its own buttons ("Disconnect", "Turn VPN off (internet without VPN)") bring the internet back?
# GITHUB'S MACHINES ONLY. No outside VPN service: two tunnels of YUMRAM on one machine, one is the other one's server and passes nothing on.
# The buttons are pressed through Windows' own way for screen readers (Invoke), not with the mouse. No key and no address is printed.
param([Parameter(Mandatory=$true)][string]$Out)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only: this test takes the internet away.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='VpnOff'
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0; $script:Notes=0
function Import-From([string]$File,[string[]]$Names,[switch]$Types){
    $f=Join-Path $PSScriptRoot $File; $tk=$null; $er=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($f,[ref]$tk,[ref]$er); if($er.Count){ throw "$File does not parse" }
    $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
    foreach($n in $Names){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n in $File" }; $x.Extent.Text }
    if($Types){ foreach($l in [IO.File]::ReadAllLines($f)){ if($l -match '^Add-Type '){ $l } } }
}
foreach($t in @(Import-From 'GuardStatus5290.ps1' @('Say','Result','Invoke-Native','Read-LogShared','Get-LogSince','Get-YumProcs','Get-WindowAnswer','Find-All','Move-Pointer','Move-PointerToTaskbar','Find-SecurityButton','Get-AllNames') -Types)){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SecurityPage5293.ps1' @('Note','Finish','Set-Config','Stop-Yum','Start-Yum','Get-El','Invoke-El'))){ . ([scriptblock]::Create($t)) }
[Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$v='5.29.0'; $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/v$v" }; if($LASTEXITCODE){ throw ($o -join ' ') }
$sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
$d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download "v$v" --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
$setup=Join-Path $d $n; if((Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash -ne $sha){ throw 'not the published file' }; $env:GH_TOKEN=''
$dir=Join-Path $env:LOCALAPPDATA 'QaVpnOff\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'
$p=Start-Process -FilePath $setup -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
if($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw ('setup exit {0}' -f $p.ExitCode) }
Say ('Machine: {0}; published YUMRAM {1}, checksum compared' -f (Get-CimInstance Win32_OperatingSystem).Caption,$v)

$full='yum-off-full'; $srv='yum-off-server'; $stat=Join-Path $env:ProgramData 'YUMRAM\VpnStatus'
function Get-State([string]$N){ try{ return ([IO.File]::ReadAllText((Join-Path $stat ($N+'.json'))) | ConvertFrom-Json) }catch{ return $null } }
function Get-Svc([string]$N){ $s=Get-Service -Name ('YumTunnel$'+$N) -ErrorAction SilentlyContinue; if($s){ return [string]$s.Status }; return 'missing' }
function Test-Web{ try{ $q=[Net.HttpWebRequest]::Create('https://bmjsoftware.github.io/'); $q.Method='HEAD'; $q.Timeout=5000; $q.KeepAlive=$false; $q.Proxy=$null; $a=$q.GetResponse(); $a.Close(); return $true }catch{ return $false } }
function Start-Server{ if((Get-Svc $srv) -ne 'Running'){ $s=New-Object System.ServiceProcess.ServiceController ('YumTunnel$'+$srv); $s.Start([string[]]@('connect')); Start-Sleep 2 } }
$hp=Join-Path $Out 'tunnels.ps1'
[IO.File]::WriteAllText($hp,@'
param([string]$Root,[string]$Work)
$ErrorActionPreference="Stop"; . (Join-Path $Root "App\Bootstrap.ps1"); Initialize-YumConfig
$a=New-YumWgKeyPair; $b=New-YumWgKeyPair
$ca="[Interface]`nPrivateKey = $($a.Private)`nAddress = 10.77.1.2/32`nDNS = 10.77.2.1`nListenPort = 51902`n`n[Peer]`nPublicKey = $($b.Public)`nAllowedIPs = 0.0.0.0/0`nEndpoint = 127.0.0.1:51901`nPersistentKeepalive = 15`n"
$cb="[Interface]`nPrivateKey = $($b.Private)`nAddress = 10.77.2.1/32`nListenPort = 51901`n`n[Peer]`nPublicKey = $($a.Public)`nAllowedIPs = 10.77.1.2/32`nEndpoint = 127.0.0.1:51902`nPersistentKeepalive = 15`n"
$j1=Start-YumWireGuardAdd -Path (Join-Path $Work "off-server.conf") -Text $cb
for($i=0;$i -lt 360;$i++){ if([string](Get-Service -Name ("YumTunnel`$"+$j1.Name) -ErrorAction SilentlyContinue | ForEach-Object { $_.Status }) -eq "Running" -or $null -ne (Read-YumVpnAdminResult -Job $j1.Job)){ break }; Start-Sleep -Milliseconds 500 }
$j2=Start-YumWireGuardAdd -Path (Join-Path $Work "off-full.conf") -Text $ca
$r1=$null; $r2=$null
for($i=0;$i -lt 180 -and ($null -eq $r1 -or $null -eq $r2);$i++){
    Start-Sleep 1; if($null -eq $r1){ $r1=Read-YumVpnAdminResult -Job $j1.Job }; if($null -eq $r2){ $r2=Read-YumVpnAdminResult -Job $j2.Job }
    if($null -ne $r1 -and $null -eq $r2){ Start-Service -Name ("YumTunnel`$"+$j1.Name) -ErrorAction SilentlyContinue }
}
Remove-YumVpnStaging -Job $j1.Job; Remove-YumVpnStaging -Job $j2.Job
"ADD names $($j1.Name) $($j2.Name); server ok=$($r1.Ok) $(@($r1.Errors) -join ' '); full ok=$($r2.Ok) $(@($r2.Errors) -join ' '); all traffic=$($j2.Info.FullTunnel) kill switch=$($j2.Info.KillSwitch)"
Add-YumWireGuardListItem -Name $j2.Name -Label "QA VPN" -Info $j2.Info
"OFF before the window opens: $(Set-YumWireGuardTunnelState -Name $j2.Name -Connect $false)"
'@,(New-Object Text.UTF8Encoding $true))

function Get-Name([string]$Id){ $e=$null; try{ $e=Get-El $Id }catch{}; if($e -and -not $e.Current.BoundingRectangle.IsEmpty){ return ([string]$e.Current.Name -replace '\s+',' ').Trim() }; return '' }
function Read-Page{   # what a person sees now; '' = not on the page
    $x=[ordered]@{}; foreach($i in 'BigState','BigSub','BigPowerText','BigPower','BigOff','SumState','SumFix','HeroAct','HeroOff'){ $x[$i]=Get-Name $i }; return [pscustomobject]$x
}
function Show-Page([string]$When,$P){ Say ('PAGE {0}: {1}; engine says {2}' -f $When,((@($P.PSObject.Properties | Where-Object { $_.Value } | ForEach-Object { '{0} "{1}"' -f $_.Name,$_.Value })) -join '; '),[string](Get-State $full).State) }
function Connect-Page([string]$View){
    # The page's own "Connect" switches a VPN off again after 30 s when no website answers, and this test's server passes nothing on.
    # So the VPN is connected by its engine (as after a start of Windows), then YUMRAM is opened. Only the OFF buttons are judged.
    Stop-Yum; if((Get-Svc $full) -ne 'Stopped'){ throw ('the VPN is not off before the next case: {0}' -f (Get-Svc $full)) }
    Set-Config @{ViewMode=$(if($View -eq 'Simple'){$null}else{'Detailed'});VpnPlace="QA VPN"}
    Start-Server; $s=New-Object System.ServiceProcess.ServiceController ('YumTunnel$'+$full); $s.Start([string[]]@('connect'))
    for($i=0;$i -lt 200;$i++){ if([string](Get-State $full).State -eq 'Connected' -and (Get-Svc $full) -eq 'Running'){ break }; Start-Sleep -Milliseconds 500 }
    if([string](Get-State $full).State -ne 'Connected'){ throw 'the VPN did not connect' }
    Start-Yum; Invoke-El (Get-El 'Vpn'); $id=$(if($View -eq 'Simple'){'BigPower'}else{'HeroAct'})
    for($i=0;$i -lt 30;$i++){ Start-Sleep 3; if((Get-Name $id) -match '^Disconnect'){ return } }
    Show-Page "$View, the page doesn't see the VPN" (Read-Page); throw ('the page shows no Disconnect; {0} says "{1}"' -f $id,(Get-Name $id))
}
function Press-Off([string]$Row,[string]$Id,[string]$Want){
    $b=Get-El $Id; $name=$(if($b){ [string]$b.Current.Name }else{ '' })
    if(-not $b -or $name -notmatch $Want){ Result $Row $false ('no button {0} that says {1}; it says "{2}"' -f $Id,$Want,$name); return }
    $before=Test-Web; $t=Get-Date; Invoke-El $b; $back=-1.0
    while(((Get-Date)-$t).TotalSeconds -lt 60){ if(Test-Web){ $back=((Get-Date)-$t).TotalSeconds; break }; Start-Sleep -Milliseconds 500 }
    Start-Sleep 5; Show-Page "after pressing `"$name`"" (Read-Page)
    Result $Row (-not $before -and $back -ge 0) ('pressed "{0}"; a website before: {1}; a website again: {2}; service {3}' -f $name,$before,$(if($back -ge 0){'yes, after {0:N1} s' -f $back}else{'NO, not within 60 s'}),(Get-Svc $full))
}
# a helper outside this script gives the internet back after 40 minutes, whatever happens, or GitHub loses the machine
$eng=Join-Path $Out 'engine-for-the-helper.exe'; [IO.File]::Copy((Join-Path $dir 'Core\YumTunnel.exe'),$eng,$true); $mark=Join-Path $Out 'helper.txt'; $rp=Join-Path $Out 'helper.ps1'; $helper=$null
[IO.File]::WriteAllText($rp,"param([string]`$Eng,[string]`$Full,[string]`$Mark)`r`nStart-Sleep 2400; [IO.File]::WriteAllText(`$Mark,'stepped in')`r`nfor(`$i=0;`$i -lt 3;`$i++){ Stop-Service -Name ('YumTunnel$'+`$Full) -Force -ErrorAction SilentlyContinue; & `$Eng --unblock `$Full | Out-Null; Start-Sleep 20 }`r`n",(New-Object Text.UTF8Encoding $true))
try{
    $helper=Start-Process powershell.exe -WindowStyle Hidden -PassThru -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$rp`"",'-Eng',"`"$eng`"",'-Full',$full,'-Mark',"`"$mark`""
    Set-Config @{ViewMode=$null;VpnPlace="QA VPN"}   # the location a person picked; without it the big button offers the free VPN
    foreach($l in @(Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $hp -Root $dir -Work $Out })){ if($l -match '^(ADD|OFF) |rror'){ Say $l } }
    if((Get-Svc $full) -eq 'missing'){ throw 'the VPN could not be added on this machine; nothing is judged' }
    Say ('a website with the VPN off: {0}' -f (Test-Web))
    foreach($view in 'Simple','Detailed'){
        # 1. in the first minute without an answer
        Connect-Page $view; Show-Page "$view, connected" (Read-Page)
        Stop-Service -Name ('YumTunnel$'+$srv) -Force; $null=sc.exe control ('YumTunnel$'+$full) 128; Start-Sleep 20; $pg=Read-Page; Show-Page "$view, 20 s after a reconnect without an answer" $pg
        Press-Off "OFF-EARLY-$view" $(if($view -eq 'Simple'){'BigPower'}else{'HeroAct'}) '^Disconnect'
        # 2. later, when the page offers "Turn VPN off (internet without VPN)"
        Connect-Page $view; Stop-Service -Name ('YumTunnel$'+$srv) -Force; $null=sc.exe control ('YumTunnel$'+$full) 128; $t=Get-Date; $id=$(if($view -eq 'Simple'){'BigOff'}else{'HeroOff'}); $seen=-1.0
        while(((Get-Date)-$t).TotalSeconds -lt 270){ if(Get-Name $id){ $seen=((Get-Date)-$t).TotalSeconds; break }; Start-Sleep 3 }
        Say ('{0}: "Turn VPN off" on the page: {1}' -f $view,$(if($seen -ge 0){'after {0:N0} s' -f $seen}else{'NOT within 270 s'})); Show-Page "$view, later" (Read-Page)
        Press-Off "OFF-LATE-$view" $id '^Turn VPN off'
    }
    # 3. the missed answer itself (Server 2022): the server answers, what does the page say meanwhile?
    Connect-Page 'Simple'; $missed=$false
    for($r=1;$r -le 20 -and -not $missed;$r++){ $null=sc.exe control ('YumTunnel$'+$full) 128; Start-Sleep 4; $j=Get-State $full; $missed=([string]$j.State -eq 'Connecting' -and [bool][string]$j.LastHandshake) }
    if(-not $missed){ Note ('no answer was missed in {0} reconnects on this machine' -f ($r-1)) }
    else{
        $t=Get-Date; $last=''; while(((Get-Date)-$t).TotalSeconds -lt 170){ $pg=Read-Page; $now=$pg.BigState+' / '+$pg.BigPower+' / '+$pg.BigOff; if($now -ne $last){ Show-Page ('missed answer, {0:N0} s later' -f ((Get-Date)-$t).TotalSeconds) $pg; $last=$now }; Start-Sleep 5 }
        $j=Get-State $full; Say ('after 170 s the engine says {0}' -f [string]$j.State)
    }
    $id=$(if(Get-Name 'BigOff'){'BigOff'}else{'BigPower'}); Press-Off 'OFF-END' $id '^(Disconnect|Turn VPN off)'
}catch{ Result 'RUN' $false ('error: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber) }
finally{
    try{ Stop-Yum }catch{}; Stop-Service -Name ('YumTunnel$'+$full) -Force -ErrorAction SilentlyContinue; [void](Invoke-Native { & $eng --unblock $full }); Stop-Service -Name ('YumTunnel$'+$srv) -Force -ErrorAction SilentlyContinue
    if($helper -and -not $helper.HasExited){ $helper.Kill() }; if([IO.File]::Exists($mark)){ Result 'HELPER' $false 'the helper had to give the internet back' }
    foreach($f in @([IO.Directory]::GetFiles($Out,'*.conf'))+@($hp,$rp,$eng)){ try{ [IO.File]::Delete($f) }catch{} }
}
Finish
