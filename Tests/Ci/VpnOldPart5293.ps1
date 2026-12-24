#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-127, D-044; asked for by QA): a VPN that the published 5.29.0 set up, then the update, then the VPN page's own button.
# GITHUB'S MACHINES ONLY: it takes the machine's internet away for a few minutes.
#   A  updated, still connected on the old VPN part: an IPv6 ping gets out, and the page says so
#   C  Disconnect, Connect, Windows' question refused: still the old part, a ping still gets out, the page still says it
#   B  Disconnect, Connect, allowed: the new part, no ping gets out, and the page has stopped saying it
# A and C are also the control: only because the packet monitor sees the ping there does a zero in B mean something.
# The page is the real one of the installed new version (its own window), its real big button is pressed, and a picture is kept.
# Stand-in, said here: GitHub's machines never show Windows' question. For C the start of the administrator step fails with the
# words Windows uses when somebody presses No. Everything else is the real thing.
# Two tunnels of YUMRAM on one machine, as in VpnAround5293.ps1; the pinged address is for documentation (RFC 3849).
# No key and no address of the machine is ever printed.
param([string]$Repo='',[Parameter(Mandatory=$true)][string]$Out,[ValidateSet('all','add','page')][string]$Step='all',[string]$Installed='',[ValidateSet('look','refuse','allow')][string]$Do='look',[string]$Name='',[int]$PortFull,[int]$PortServer)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only: this test takes the internet away.' }
$full='yum-oldpart-full'; $srv='yum-oldpart-server'; $stat=Join-Path $env:ProgramData 'YUMRAM\VpnStatus'

# ---------------------------------------------------------------- inside the installed 5.29.0: its own code adds the tunnels
if($Step -eq 'add'){
    . (Join-Path $Installed 'App\Bootstrap.ps1'); Initialize-YumConfig
    $a=New-YumWgKeyPair; $b=New-YumWgKeyPair
    $ca="[Interface]`nPrivateKey = $($a.Private)`nAddress = 10.77.1.2/32`nDNS = 10.77.2.1`nListenPort = $PortFull`n`n[Peer]`nPublicKey = $($b.Public)`nAllowedIPs = 0.0.0.0/0`nEndpoint = 127.0.0.1:$PortServer`nPersistentKeepalive = 15`n"
    $cb="[Interface]`nPrivateKey = $($b.Private)`nAddress = 10.77.2.1/32`nListenPort = $PortServer`n`n[Peer]`nPublicKey = $($a.Public)`nAllowedIPs = 10.77.1.2/32`nEndpoint = 127.0.0.1:$PortFull`nPersistentKeepalive = 15`n"
    # both at the same time: a tunnel without an answer gives up after 22 s, and only the other one can answer it
    $j1=Start-YumWireGuardAdd -Path (Join-Path $Out 'oldpart-server.conf') -Text $cb
    for($i=0;$i -lt 360;$i++){ if([string](Get-Service -Name ('YumTunnel$'+$j1.Name) -ErrorAction SilentlyContinue | ForEach-Object { $_.Status }) -eq 'Running' -or $null -ne (Read-YumVpnAdminResult -Job $j1.Job)){ break }; Start-Sleep -Milliseconds 500 }
    $j2=Start-YumWireGuardAdd -Path (Join-Path $Out 'oldpart-full.conf') -Text $ca
    $r1=$null; $r2=$null
    for($i=0;$i -lt 180 -and ($null -eq $r1 -or $null -eq $r2);$i++){
        Start-Sleep 1; if($null -eq $r1){ $r1=Read-YumVpnAdminResult -Job $j1.Job }; if($null -eq $r2){ $r2=Read-YumVpnAdminResult -Job $j2.Job }
        if($null -ne $r1 -and $null -eq $r2){ Start-Service -Name ('YumTunnel$'+$j1.Name) -ErrorAction SilentlyContinue }
    }
    Remove-YumVpnStaging -Job $j1.Job; Remove-YumVpnStaging -Job $j2.Job
    # Only the VPN itself goes into YUMRAM's list, as its page does it; the other tunnel is this test's server.
    if($r2 -and $r2.Ok){ Add-YumWireGuardListItem -Name $j2.Name -Label 'Test VPN' -Info $j2.Info }
    "ADD names $($j1.Name) $($j2.Name); server ok=$($r1.Ok) $(@($r1.Errors) -join ' '); full ok=$($r2.Ok) $(@($r2.Errors) -join ' '); kill switch=$($j2.Info.KillSwitch)"; exit 0
}

# ---------------------------------------------------------------- inside the new version: its VPN page, its button
if($Step -eq 'page'){
    . (Join-Path $Installed 'App\Bootstrap.ps1'); Initialize-YumConfig; Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
    $script:Do=$Do; $script:Tunnel=$Name; $script:Asked=0; $script:Pressed=New-Object Collections.Generic.List[string]; $script:Phase='load'; $script:Since=Get-Date; $script:Begin=Get-Date; $script:Said=New-Object Collections.Generic.List[string]; $script:Problem=''
    $script:RealStart=${function:Start-YumVerifiedAdminScript}
    function Start-YumVerifiedAdminScript { param([string]$Name,[hashtable]$Parameters=@{},[switch]$NoElevate,[string]$Root)
        $script:Asked++; if($script:Do -eq 'refuse'){ throw 'This command cannot be run due to the error: The operation was canceled by the user.' }   # Windows' words for No
        & $script:RealStart -Name $Name -Parameters $Parameters }
    function Set-Phase([string]$P){ $script:Phase=$P; $script:Since=Get-Date }
    function Push-Big($St){ $script:Pressed.Add([string]$St.Ui.BigPowerText.Text); $St.Ui.BigPower.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
    function Get-Row($St){ @($St['Wg'] | Where-Object { $null -ne $_ -and $_.PSObject.Properties['Data'] -and $null -ne $_.Data -and $_.Data.PSObject.Properties['Name'] -and [string]$_.Data.Name -eq $script:Tunnel }) | Select-Object -First 1 }
    function Save-Page($St){
        $w=$St.Window; $w.UpdateLayout(); $r=New-Object Windows.Media.Imaging.RenderTargetBitmap ([int]$w.ActualWidth),([int]$w.ActualHeight),96,96,([Windows.Media.PixelFormats]::Pbgra32); $r.Render($w)
        $e=New-Object Windows.Media.Imaging.PngBitmapEncoder; $e.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($r)); $f=[IO.File]::Create((Join-Path $Out "page-$($script:Do).png")); try{ $e.Save($f) }finally{ $f.Dispose() } }
    $tm=New-Object Windows.Threading.DispatcherTimer; $tm.Interval=[TimeSpan]::FromMilliseconds(500)
    $tm.Add_Tick({ param($s,$e)
        try{
            $st=$script:YumVpnPageState; if($null -eq $st){ return }; $age=((Get-Date)-$script:Since).TotalSeconds; $row=Get-Row $st
            $d=[string]$st.Ui.Details.Text; if($d -and -not $script:Said.Contains($d)){ $script:Said.Add($d) }
            $idle=([int]$st['Jobs'] -eq 0 -and -not $st['WgConnectingNow'] -and $null -ne $row)
            if(((Get-Date)-$script:Begin).TotalSeconds -gt 200){ $script:Problem="no end after 200 s, in step $($script:Phase)"; $s.Stop(); $st.Window.Close(); return }
            switch($script:Phase){
                'load' { if($age -gt 6 -and ($idle -or $age -gt 60) -and $row){ if($script:Do -eq 'look'){ Set-Phase 'end' }else{ Push-Big $st; Set-Phase 'off' } } }
                'off'  { if($age -gt 3 -and $idle -and [string]$row.Action -eq 'wgconnect'){ Push-Big $st; Set-Phase 'on' } }
                'on'   { if($age -gt 5 -and $idle -and [string]$row.Action -eq 'wgdisconnect' -and [string]$row.State -eq 'Good'){ Set-Phase 'end' } }
                'end'  { if($age -gt 7){ $s.Stop(); Save-Page $st; $script:Shown=('{0} | {1}' -f $st.Ui.BigState.Text,$st.Ui.BigSub.Text); $script:Detail=[string]$st.Ui.SumFix.Text; $st.Window.Close() } }
            }
        }catch{ $script:Problem=$_.Exception.Message; $s.Stop(); try{ $script:YumVpnPageState.Window.Close() }catch{} }
    }); $script:Shown=''; $script:Detail=''; $tm.Start(); Show-YumVpn
    [IO.File]::WriteAllText((Join-Path $Out "page-$Do.json"),(ConvertTo-Json -InputObject ([ordered]@{Shown=$script:Shown;Detail=$script:Detail;Pressed=($script:Pressed -join ' / ');Asked=$script:Asked;Said=($script:Said -join ' / ');Problem=$script:Problem}))); exit 0
}

# ---------------------------------------------------------------- main
$Repo=(Resolve-Path -LiteralPath $Repo).Path; [void][IO.Directory]::CreateDirectory($Out); $Out=(Resolve-Path -LiteralPath $Out).Path; $fails=0; $lines=New-Object Collections.Generic.List[string]
function Say([string]$T){ $x=('{0:HH:mm:ss} {1}' -f (Get-Date),$T); $lines.Add($x); Write-Host $x }
function Check([bool]$Ok,[string]$What,[string]$Detail=''){ if(-not $Ok){ $script:fails++ }; Say ('{0} {1}{2}' -f $(if($Ok){'PASS'}else{'FAIL'}),$What,$(if($Detail){' | '+$Detail}else{''})) }
# Fixed ports failed once on Server 2022 (run 51448083264): Windows can keep a port for itself, and the VPN then says
# "could not be switched on (5)" (line 134). So free ones, chosen as in VpnAround5293.ps1.
function Get-FreePorts{
    # Below 49152: Windows hands out the ports above that to other programs, also while a tunnel is off for a moment (run
    # 51529967410: the server's port was taken in the 70 s it was off, so it could not come back).
    $got=@(); $held=@()
    try{
        for($i=0;$i -lt 40 -and $got.Count -lt 2;$i++){
            $x=$null; $y=$null; $p=Get-Random -Minimum 20000 -Maximum 40000; if($got -contains $p){ continue }
            try{ $x=New-Object Net.Sockets.UdpClient (New-Object Net.IPEndPoint ([Net.IPAddress]::Any),$p); $held+=$x; $y=New-Object Net.Sockets.UdpClient (New-Object Net.IPEndPoint ([Net.IPAddress]::IPv6Any),$p); $held+=$y; $got+=$p }catch{}
        }
    }finally{ foreach($h in $held){ $h.Close() } }
    return $got
}
function Invoke-Native([scriptblock]$Do){ $e=$ErrorActionPreference; $ErrorActionPreference='Continue'; try{ & $Do 2>&1 | ForEach-Object { [string]$_ } }finally{ $ErrorActionPreference=$e } }
function Invoke-Build([string]$Src,[string]$Dir){ $o=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Src 'Tools\Build-Release.ps1') -OutDir $Dir }; if($LASTEXITCODE){ throw ('Build failed: {0}' -f (($o | Select-Object -Last 5) -join ' | ')) } }
function Get-Engine{ $j=$null; try{ $j=[IO.File]::ReadAllText((Join-Path $stat ($full+'.json'))) | ConvertFrom-Json }catch{}; $s=Get-Service -Name ('YumTunnel$'+$full) -ErrorAction SilentlyContinue
    return [pscustomobject]@{Build=$(if($j -and $j.PSObject.Properties['Engine']){[string]$j.Engine}else{'?'});On=($j -and [string]$j.State -eq 'Connected' -and $s -and [string]$s.Status -eq 'Running');Text=('service {0}, VPN part {1}, says {2}' -f $(if($s){$s.Status}else{'missing'}),$(if($j){$j.Engine}else{'?'}),$(if($j){$j.State}else{'nothing'}))} }
function Send-Pings([string]$Case){
    # How many IPv6 pings to the test address left the machine's network card, by Windows' own packet monitor.
    $f=Join-Path $Out "$Case.etl"; $t=Join-Path $Out "$Case.tmp"; [void](Invoke-Native { pktmon.exe stop }); $a=@('start','--capture','--comp')+$cards+@('--pkt-size','128','--file-name',$f); $o=Invoke-Native { pktmon.exe @a }; if($LASTEXITCODE){ throw ('pktmon did not start: '+($o -join ' ')) }
    [void](Invoke-Native { ping.exe -6 -n 4 -w 700 '2001:db8:2::41' }); [void](Invoke-Native { ping.exe -6 -n 4 -w 700 -S $my6 '2001:db8:2::42' }); Start-Sleep 2
    [void](Invoke-Native { pktmon.exe stop }); [void](Invoke-Native { pktmon.exe etl2txt $f --out $t }); $tx=$false; $n=0; $all=0
    foreach($l in [IO.File]::ReadLines($t)){ if($l -match 'Direction (Tx|Rx)'){ $tx=($Matches[1] -eq 'Tx') }; if($tx -and $l -match 'ethertype IPv[46]'){ $all++; if($l -match '2001:db8:2::4[12]\b.*echo request'){ $n++ } } }
    [IO.File]::Delete($t); [IO.File]::Delete($f); Say ('{0}: 8 pings sent, {1} left the card ({2} packets of any kind did)' -f $Case,$n,$all); return $n
}
function Show-Tunnels([string]$When){
    # What both VPN parts say themselves, without any address. The other one is this test's own server.
    foreach($n in $srv,$full){
        $s=Get-Service -Name ('YumTunnel$'+$n) -ErrorAction SilentlyContinue; Say ('  {0}, {1}: service {2}' -f $When,$n,$(if($s){$s.Status}else{'missing'})); $l=@()
        try{ $r=New-Object IO.StreamReader((New-Object IO.FileStream((Join-Path $stat ($n+'.log')),[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]'ReadWrite,Delete'))); $l=@($r.ReadToEnd() -split "`r?`n" | Where-Object { $_ }); $r.Dispose() }catch{ $l=@('its log could not be read: '+$_.Exception.Message) }
        foreach($x in @($l | Select-Object -Last 22)){ $y=[regex]::Replace($x,'\d{1,3}(\.\d{1,3}){3}|(?i)\b[0-9a-f]{0,4}(:[0-9a-f]{0,4}){3,}','(address)'); Say ('    '+$y.Substring(0,[Math]::Min(230,$y.Length))) }
    }
}
function Invoke-Page([string]$What){
    $o=Invoke-Native { powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File $PSCommandPath -Step page -Installed $dir -Out $Out -Do $What -Name $full }; $p=Join-Path $Out "page-$What.json"
    if(-not [IO.File]::Exists($p)){ throw ('the page gave no answer: '+(($o | Select-Object -Last 5) -join ' | ')) }
    $j=[IO.File]::ReadAllText($p) | ConvertFrom-Json; Say ("page ({0}): shows '{1}'; detailed view '{2}'; pressed '{3}'; administrator steps {4}; said '{5}'{6}" -f $What,$j.Shown,$j.Detail,$j.Pressed,$j.Asked,$j.Said,$(if($j.Problem){'; PROBLEM '+$j.Problem}else{''})); if($What -ne 'look'){ Show-Tunnels $What }; return $j
}
$old="YUMRAM's VPN part needs an update. Until then, an IPv6 ping can go past the VPN"; $eng=Join-Path $Out 'engine-for-the-helper.exe'; $helper=$null; $web=$null; $mark=Join-Path $Out 'helper.txt'; $rp=Join-Path $Out 'helper.ps1'
try{
    Say ('Machine: {0}' -f (Get-CimInstance Win32_OperatingSystem).Caption)
    # ---- the published 5.29.0 (built from its tag, compared with the published checksum, else downloaded) and the new version
    $want='0ca3f97e2d3fe31061b8e1c8776f303a471ce96166ae3f4c3df342ad63b25c88'; $src=Join-Path $Out 'src-old'
    $o=Invoke-Native { git -C $Repo worktree add --detach $src v5.29.0 }; if($LASTEXITCODE){ throw ($o -join ' ') }
    Invoke-Build $src (Join-Path $Out 'old'); $oldSetup=Join-Path $Out 'old\YUMRAM-Setup-5.29.0.exe'
    if((Get-FileHash -LiteralPath $oldSetup -Algorithm SHA256).Hash -ne $want){
        $o=Invoke-Native { gh release download v5.29.0 --repo bmjsoftware/YumRam --dir (Join-Path $Out 'pub') --pattern 'YUMRAM-Setup-5.29.0.exe' }; if($LASTEXITCODE){ throw ($o -join ' ') }
        $oldSetup=Join-Path $Out 'pub\YUMRAM-Setup-5.29.0.exe'; if((Get-FileHash -LiteralPath $oldSetup -Algorithm SHA256).Hash -ne $want){ throw 'Not the published 5.29.0.' }
    }
    Invoke-Build $Repo (Join-Path $Out 'new'); $ver=([IO.File]::ReadAllText((Join-Path $Repo 'VERSION'))).Trim(); $newSetup=Join-Path $Out "new\YUMRAM-Setup-$ver.exe"
    $dir=Join-Path $env:LOCALAPPDATA 'Programs\YUMRAM'; $newBuild=[regex]::Match([IO.File]::ReadAllText((Join-Path $Repo 'Core\VpnTunnel.cs')),'EngineBuild = "([^"]+)"').Groups[1].Value
    [IO.File]::Copy((Join-Path $Repo 'Core\YumTunnel.exe'),$eng,$true)

    # ---- an IPv6 way out that ends nowhere (GitHub's machines have no IPv6 internet), and the watched cards
    $if=[int]@(Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Sort-Object { $_.RouteMetric+$_.InterfaceMetric })[0].InterfaceIndex; $my6='2001:db8:1::2'
    [void](New-NetIPAddress -InterfaceIndex $if -IPAddress $my6 -PrefixLength 64 -SkipAsSource $false); [void](New-NetNeighbor -InterfaceIndex $if -IPAddress '2001:db8:1::1' -LinkLayerAddress '02-00-00-00-00-01' -State Permanent); [void](New-NetRoute -InterfaceIndex $if -DestinationPrefix '::/0' -NextHop '2001:db8:1::1'); Start-Sleep 4
    $cards=@(); foreach($l in @(Invoke-Native { pktmon.exe list })){ if($l -match '^\s*(\d+)\s+([0-9A-Fa-f]{2}(?:-[0-9A-Fa-f]{2}){5})\s+(.+?)\s*$'){ $cards+=$Matches[1] } }; if(-not $cards.Count){ throw 'the packet monitor shows no network card' }
    # YUMRAM counts a Connect as working only when the internet answers through the VPN, and turns the VPN off otherwise. This
    # test's server leads nowhere, so the first address YUMRAM tries (1.1.1.1, port 443) is answered on this machine itself.
    [void](New-NetIPAddress -InterfaceAlias 'Loopback Pseudo-Interface 1' -IPAddress '1.1.1.1' -PrefixLength 32 -SkipAsSource $true -PolicyStore ActiveStore); Start-Sleep 4
    $web=New-Object Net.Sockets.TcpListener ([Net.IPAddress]::Parse('1.1.1.1')),443; $web.Start(200)
    $c=New-Object Net.Sockets.TcpClient; try{ $c.Connect('1.1.1.1',443) }catch{ throw 'the stand-in for the internet does not answer; nothing is judged' }finally{ $c.Close() }
    if((Send-Pings 'BEFORE') -lt 8){ throw 'without a VPN the pings are not all seen; nothing is judged' }

    # ---- 5.29.0 sets up the VPN, then the new setup runs over it
    $p=Start-Process -FilePath $oldSetup -ArgumentList '/S','/NoLaunch' -PassThru; $null=$p.Handle; if(-not $p.WaitForExit(240000) -or $p.ExitCode){ throw '5.29.0 did not install' }
    # A helper outside this script gives the internet back after 14 minutes, whatever happens, or GitHub loses the machine.
    [IO.File]::WriteAllText($rp,"param([string]`$Eng,[string]`$Full,[string]`$Mark)`r`nStart-Sleep 840; [IO.File]::WriteAllText(`$Mark,'stepped in')`r`nfor(`$i=0;`$i -lt 3;`$i++){ Stop-Service -Name ('YumTunnel$'+`$Full) -Force -ErrorAction SilentlyContinue; & `$Eng --unblock `$Full | Out-Null; Start-Sleep 20 }`r`n",(New-Object Text.UTF8Encoding $true))
    $helper=Start-Process powershell.exe -WindowStyle Hidden -PassThru -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$rp`"",'-Eng',"`"$eng`"",'-Full',$full,'-Mark',"`"$mark`""
    $kept=@(Invoke-Native { netsh.exe int ipv4 show excludedportrange protocol=udp } | Where-Object { $_ -match '^\s*\d+\s+\d+' } | ForEach-Object { ($_.Trim() -replace '\s+','-') }); Say ('UDP ports Windows keeps for itself: {0}' -f $(if($kept){$kept -join ', '}else{'none'}))
    $ports=@(Get-FreePorts); if($ports.Count -ne 2){ throw 'NO RESULT: no two free ports on this machine, so there is no VPN to test' }; Say ('ports: VPN {0}, server {1}' -f $ports[0],$ports[1])
    foreach($l in @(Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -Step add -Installed $dir -Out $Out -PortFull $ports[0] -PortServer $ports[1] })){ if($l -match '^ADD |rror'){ Say $l } }
    for($i=0;$i -lt 20 -and -not (Get-Engine).On;$i++){ Start-Sleep 2 }; $e0=Get-Engine; if(-not $e0.On){ throw ('the VPN of 5.29.0 did not connect here; nothing is judged ('+$e0.Text+')') }
    Say ('5.29.0: '+$e0.Text)
    $p=Start-Process -FilePath $newSetup -ArgumentList '/S','/NoLaunch' -PassThru; $null=$p.Handle; $c=$(if($p.WaitForExit(240000)){ [string]$p.ExitCode }else{ 'no end' })
    $v=''; try{ $v=[IO.File]::ReadAllText((Join-Path $dir 'VERSION')).Trim() }catch{}; if($c -ne '0' -or $v -ne $ver){ throw ("the new setup ended with $c, installed version '$v'") }

    # ---- A
    $e=Get-Engine; Check ($e.On -and $e.Build -eq $e0.Build) 'A: after the update the VPN is still connected, on the old part' $e.Text
    $j=Invoke-Page 'look'; $n=Send-Pings 'A'; Check ($n -gt 0) 'A: with the old part an IPv6 ping still gets out (the control)' "$n of 8"
    Check ($j.Shown.Contains($old) -and $j.Detail.Contains($old) -and -not $j.Problem) 'A: the page says so, in both views'
    # ---- C
    $j=Invoke-Page 'refuse'; $e=Get-Engine; $n=Send-Pings 'C'
    Check ($j.Asked -eq 1 -and $e.On -and $e.Build -eq $e0.Build -and -not $j.Problem) 'C: Disconnect, Connect: asked once, refused, connected again on the old part' ('pressed {0}; {1}' -f $j.Pressed,$e.Text)
    Check ($n -gt 0 -and $j.Shown.Contains($old) -and $j.Detail.Contains($old)) 'C: a ping still gets out, and the page still says so' "$n of 8"
    # ---- B
    $j=Invoke-Page 'allow'; $e=Get-Engine; $n=Send-Pings 'B'
    Check ($j.Asked -eq 1 -and $e.On -and $e.Build -eq $newBuild -and -not $j.Problem) 'B: Disconnect, Connect: asked once, allowed, connected on the new part' ('pressed {0}; {1}' -f $j.Pressed,$e.Text)
    Check ($n -eq 0) 'B: no IPv6 ping gets out any more' "$n of 8"
    Check ($j.Shown -and -not $j.Shown.Contains('needs an update') -and -not $j.Detail.Contains('needs an update')) 'B: the page has stopped saying it'
}catch{ Check $false 'the test ran to its end' $_.Exception.Message }
finally{
    Stop-Service -Name ('YumTunnel$'+$full) -Force -ErrorAction SilentlyContinue; if([IO.File]::Exists($eng)){ [void](Invoke-Native { & $eng --unblock $full }) }; Stop-Service -Name ('YumTunnel$'+$srv) -Force -ErrorAction SilentlyContinue
    if($web){ $web.Stop() }; if($helper -and -not $helper.HasExited){ $helper.Kill() }; if([IO.File]::Exists($mark)){ Check $false 'the helper had to give the internet back' }
    try{ Start-Sleep 5; if($cards){ $n=Send-Pings 'AFTER'; Check ($n -ge 8) 'AFTER: with the VPN off every ping is seen again' "$n of 8" } }catch{ Check $false 'AFTER' $_.Exception.Message }
    foreach($f in $rp,$eng){ try{ [IO.File]::Delete($f) }catch{} }
    [IO.File]::WriteAllLines((Join-Path $Out 'result.txt'),$lines)
}
if($fails){ Write-Host "VpnOldPart5293: $fails check(s) failed."; exit 1 }
'VpnOldPart5293 passed.'
