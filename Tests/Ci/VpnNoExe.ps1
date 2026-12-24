#requires -Version 5.1
# QA, 24 Dec 2026 (line 182, CEO D-065): a VPN that YUMRAM set up is on, then YUMRAM.exe is gone. Does the VPN go on, is there still a button to turn it
# off, and does running the setup again help? The FACT lines are findings, not pass or fail. Published 5.29.0 and the new version.
# GITHUB'S MACHINES ONLY: it takes the machine's internet away for some minutes. Both ends of the VPN are on the machine itself.
# Steps and helpers from Engineering's VpnOldPart5293.ps1. No key and no address of the machine is printed.
param([string]$App='',[Parameter(Mandatory=$true)][string]$Out,[ValidateSet('all','add','page','remove')][string]$Step='all',[string]$Installed='',[ValidateSet('look','off','on')][string]$Do='look',[string]$Name='',[ValidateSet('Old','New')][string]$Which='New')
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only: this test takes the internet away.' }
$full='yum-noexe-full'; $srv='yum-noexe-server'; $stat=Join-Path $env:ProgramData 'YUMRAM\VpnStatus'

# ---------------------------------------------------------------- inside the installed version: its own code adds the tunnels
if($Step -eq 'add'){
    . (Join-Path $Installed 'App\Bootstrap.ps1'); Initialize-YumConfig
    $a=New-YumWgKeyPair; $b=New-YumWgKeyPair
    $ca="[Interface]`nPrivateKey = $($a.Private)`nAddress = 10.77.1.2/32`nDNS = 10.77.2.1`nListenPort = 51902`n`n[Peer]`nPublicKey = $($b.Public)`nAllowedIPs = 0.0.0.0/0`nEndpoint = 127.0.0.1:51901`nPersistentKeepalive = 15`n"
    $cb="[Interface]`nPrivateKey = $($b.Private)`nAddress = 10.77.2.1/32`nListenPort = 51901`n`n[Peer]`nPublicKey = $($a.Public)`nAllowedIPs = 10.77.1.2/32`nEndpoint = 127.0.0.1:51902`nPersistentKeepalive = 15`n"
    # both at the same time: a tunnel without an answer gives up after 22 s, and only the other one can answer it
    $j1=Start-YumWireGuardAdd -Path (Join-Path $Out 'goback-server.conf') -Text $cb
    for($i=0;$i -lt 360;$i++){ if([string](Get-Service -Name ('YumTunnel$'+$j1.Name) -ErrorAction SilentlyContinue | ForEach-Object { $_.Status }) -eq 'Running' -or $null -ne (Read-YumVpnAdminResult -Job $j1.Job)){ break }; Start-Sleep -Milliseconds 500 }
    $j2=Start-YumWireGuardAdd -Path (Join-Path $Out 'goback-full.conf') -Text $ca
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
        $script:Asked++
        & $script:RealStart -Name $Name -Parameters $Parameters }
    function Set-Phase([string]$P){ $script:Phase=$P; $script:Since=Get-Date }
    function Push-Big($St){
        # The location as a person picks it. Without that and with nothing connected, the button acts on the first one in the list, the
        # free VPN, and asks about its terms. This test never answers that question, so it stops when the button is for anything else.
        $pl=$St.Ui.Place; foreach($x in @($pl.ItemsSource)){ if([string]$x -match 'Test VPN'){ $pl.SelectedItem=$x } }
        if([string]$pl.SelectedItem -notmatch 'Test VPN'){ throw ('the location is not the test VPN; to choose: '+(@($pl.ItemsSource) -join ', ')) }
        $want=$(if($script:Do -eq 'off'){'Disconnect'}else{'Connect'}); if([string]$St.Ui.BigPowerText.Text -cne $want){ throw ('the button says "{0}", not "{1}"' -f $St.Ui.BigPowerText.Text,$want) }
        $script:Pressed.Add(('{0} ({1})' -f $St.Ui.BigPowerText.Text,$pl.SelectedItem)); $St.Ui.BigPower.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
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
                'load' { if($age -gt 6 -and ($idle -or $age -gt 60) -and $row){ if($script:Do -eq 'look'){ Set-Phase 'end' }else{ Push-Big $st; Set-Phase $script:Do } } }
                'off'  { if($age -gt 3 -and $idle -and [string]$row.Action -eq 'wgconnect'){ Set-Phase 'end' } }
                'on'   { if($age -gt 5 -and $idle -and [string]$row.Action -eq 'wgdisconnect' -and [string]$row.State -eq 'Good'){ Set-Phase 'end' } }
                'end'  { if($age -gt 7){ $s.Stop(); Save-Page $st; $script:Shown=('{0} | {1}' -f $st.Ui.BigState.Text,$st.Ui.BigSub.Text); $script:Detail=[string]$st.Ui.SumFix.Text; $st.Window.Close() } }
            }
        }catch{ $script:Problem=$_.Exception.Message; $s.Stop(); try{ $script:YumVpnPageState.Window.Close() }catch{} }
    }); $script:Shown=''; $script:Detail=''; $tm.Start(); Show-YumVpn
    [IO.File]::WriteAllText((Join-Path $Out "page-$Do.json"),(ConvertTo-Json -InputObject ([ordered]@{Shown=$script:Shown;Detail=$script:Detail;Pressed=($script:Pressed -join ' / ');Asked=$script:Asked;Said=($script:Said -join ' / ');Problem=$script:Problem}))); exit 0
}

# ---------------------------------------------------------------- inside the installed 5.29.0: its own Remove
if($Step -eq 'remove'){
    . (Join-Path $Installed 'App\Bootstrap.ps1'); Initialize-YumConfig
    $j=Start-YumVpnAdmin -Action Remove -Parameters @{Name=$Name;Exe=[string](Find-YumWireGuard)}; $r=$null
    for($i=0;$i -lt 120 -and $null -eq $r;$i++){ Start-Sleep 1; $r=Read-YumVpnAdminResult -Job $j }
    "REMOVE ok=$($r.Ok) $(@($r.Errors) -join ' ')"; exit 0
}

# ---------------------------------------------------------------- main
[void][IO.Directory]::CreateDirectory($Out); $Out=(Resolve-Path -LiteralPath $Out).Path; $fails=0; $lines=New-Object Collections.Generic.List[string]
function Say([string]$T){ $x=('{0:HH:mm:ss} {1}' -f (Get-Date),$T); $lines.Add($x); Write-Host $x }
function Check([bool]$Ok,[string]$What,[string]$Detail=''){ if(-not $Ok){ $script:fails++ }; Say ('{0} {1}{2}' -f $(if($Ok){'PASS'}else{'FAIL'}),$What,$(if($Detail){' | '+$Detail}else{''})) }
function Invoke-Native([scriptblock]$Do){ $e=$ErrorActionPreference; $ErrorActionPreference='Continue'; try{ & $Do 2>&1 | ForEach-Object { [string]$_ } }finally{ $ErrorActionPreference=$e } }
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
    $was=Join-Path $Out "page-$What.json"; if([IO.File]::Exists($was)){ [IO.File]::Delete($was) }
    $o=Invoke-Native { powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File $PSCommandPath -Step page -Installed $dir -Out $Out -Do $What -Name $full }; $p=Join-Path $Out "page-$What.json"
    if(-not [IO.File]::Exists($p)){ throw ('the page gave no answer: '+(($o | Select-Object -Last 5) -join ' | ')) }
    $j=[IO.File]::ReadAllText($p) | ConvertFrom-Json; Say ("page ({0}): shows '{1}'; detailed view '{2}'; pressed '{3}'; administrator steps {4}; said '{5}'{6}" -f $What,$j.Shown,$j.Detail,$j.Pressed,$j.Asked,(([string]$j.Said) -replace '\s+',' '),$(if($j.Problem){'; PROBLEM '+$j.Problem}else{''})); if($What -ne 'look'){ Show-Tunnels $What }; return $j
}
function Get-Ver([string]$D){ $v=Join-Path $D 'VERSION'; if(Test-Path -LiteralPath $v){ ([IO.File]::ReadAllText($v)).Trim() }else{ '(none)' } }
function Get-Way{ $n=Send-Pings ('look-'+(Get-Date -Format 'HHmmss')); if($n -ge 8){ return 'open' }; if($n -eq 0){ return 'closed' }; return "partly open ($n of 8)" }   # can anything leave this PC around the VPN?
$eng=Join-Path $Out 'engine-for-the-helper.exe'; $helper=$null; $web=$null; $mark=Join-Path $Out 'helper.txt'; $rp=Join-Path $Out 'helper.ps1'; $dir=Join-Path $env:LOCALAPPDATA 'Programs\YUMRAM'; $exe=Join-Path $dir 'YUMRAM.exe'
try{
    Say ('Machine: {0}; version under test: {1}' -f (Get-CimInstance Win32_OperatingSystem).Caption,$Which)
    if($Which -eq 'Old'){
        $want='0ca3f97e2d3fe31061b8e1c8776f303a471ce96166ae3f4c3df342ad63b25c88'
        $o=Invoke-Native { gh release download v5.29.0 --repo bmjsoftware/YumRam --dir (Join-Path $Out 'pub') --pattern 'YUMRAM-Setup-5.29.0.exe' }; if($LASTEXITCODE){ throw ($o -join ' ') }
        $setupFile=Join-Path $Out 'pub\YUMRAM-Setup-5.29.0.exe'; if((Get-FileHash -LiteralPath $setupFile -Algorithm SHA256).Hash -ne $want){ throw 'Not the published 5.29.0.' }
    } else { $setupFile=$env:SETUP }
    $p=Start-Process -FilePath $setupFile -ArgumentList '/S','/NoLaunch' -PassThru; $null=$p.Handle; if(-not $p.WaitForExit(240000) -or $p.ExitCode){ throw 'the setup did not install' }
    $ver=Get-Ver $dir; Say "installed: $ver"; [IO.File]::Copy((Join-Path $dir 'Core\YumTunnel.exe'),$eng,$true)
    # ---- an IPv6 way out that ends nowhere, the watched cards, and a stand-in for the internet (as in GoBackVpn)
    $if=[int]@(Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Sort-Object { $_.RouteMetric+$_.InterfaceMetric })[0].InterfaceIndex; $my6='2001:db8:1::2'
    [void](New-NetIPAddress -InterfaceIndex $if -IPAddress $my6 -PrefixLength 64 -SkipAsSource $false); [void](New-NetNeighbor -InterfaceIndex $if -IPAddress '2001:db8:1::1' -LinkLayerAddress '02-00-00-00-00-01' -State Permanent); [void](New-NetRoute -InterfaceIndex $if -DestinationPrefix '::/0' -NextHop '2001:db8:1::1'); Start-Sleep 4
    $cards=@(); foreach($l in @(Invoke-Native { pktmon.exe list })){ if($l -match '^\s*(\d+)\s+([0-9A-Fa-f]{2}(?:-[0-9A-Fa-f]{2}){5})\s+(.+?)\s*$'){ $cards+=$Matches[1] } }; if(-not $cards.Count){ throw 'the packet monitor shows no network card' }
    [void](New-NetIPAddress -InterfaceAlias 'Loopback Pseudo-Interface 1' -IPAddress '1.1.1.1' -PrefixLength 32 -SkipAsSource $true -PolicyStore ActiveStore); Start-Sleep 4
    $web=New-Object Net.Sockets.TcpListener ([Net.IPAddress]::Parse('1.1.1.1')),443; $web.Start(200)
    $c=New-Object Net.Sockets.TcpClient; try{ $c.Connect('1.1.1.1',443) }catch{ throw 'the stand-in for the internet does not answer; nothing is judged' }finally{ $c.Close() }
    if((Get-Way) -ne 'open'){ throw 'without a VPN the way to the internet is not open here; nothing is judged' }
    # A helper outside this script gives the internet back after 20 minutes, whatever happens, or GitHub loses the machine.
    [IO.File]::WriteAllText($rp,"param([string]`$Eng,[string]`$Full,[string]`$Mark)`r`nStart-Sleep 1200; [IO.File]::WriteAllText(`$Mark,'stepped in')`r`nfor(`$i=0;`$i -lt 3;`$i++){ Stop-Service -Name ('YumTunnel$'+`$Full) -Force -ErrorAction SilentlyContinue; & `$Eng --unblock `$Full | Out-Null; Start-Sleep 20 }`r`n",(New-Object Text.UTF8Encoding $true))
    $helper=Start-Process powershell.exe -WindowStyle Hidden -PassThru -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$rp`"",'-Eng',"`"$eng`"",'-Full',$full,'-Mark',"`"$mark`""
    foreach($l in @(Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -Step add -Installed $dir -Out $Out })){ if($l -match '^ADD |rror'){ Say $l } }
    for($i=0;$i -lt 20 -and -not (Get-Engine).On;$i++){ Start-Sleep 2 }; $e0=Get-Engine; if(-not $e0.On){ throw ('the VPN did not connect here; nothing is judged ('+$e0.Text+')') }
    Say ('VPN on: '+$e0.Text); if((Get-Way) -ne 'closed'){ throw 'with the VPN on, connections still go around it here; nothing is judged' }

    # ---- YUMRAM.exe is taken away by this test itself. No test makes Windows Security act (D-052).
    [IO.File]::Delete($exe); Say ('YUMRAM.exe taken away by the test; there now: {0}' -f [IO.File]::Exists($exe)); Start-Sleep 60
    $e=Get-Engine; $svc=Get-CimInstance Win32_Service -Filter ("Name='YumTunnel`$"+$full+"'")
    Say ('FACT 1, the VPN 60 s later: on {0} ({1}); starts with Windows: {2}; way around it {3}' -f $e.On,$e.Text,$(if($svc){$svc.StartMode}else{'no service'}),(Get-Way))
    $lnk=Join-Path ([Environment]::GetFolderPath('Programs')) 'YUMRAM.lnk'; $target=''; if([IO.File]::Exists($lnk)){ $target=[string](New-Object -ComObject WScript.Shell).CreateShortcut($lnk).TargetPath }
    $reg=Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\YUMRAM' -ErrorAction SilentlyContinue; $un=$(if($reg){[string]$reg.UninstallString}else{''}); $unFile=[regex]::Match($un,'^"?([^"]+?\.exe)').Groups[1].Value
    Say ('FACT 2, the Start menu entry: there {0}, opens YUMRAM.exe {1}, that file is there {2}' -f [IO.File]::Exists($lnk),($target -eq $exe),($target -and [IO.File]::Exists($target)))
    Say ('FACT 3, "Uninstall" in Windows'' settings: entry there {0}, uses YUMRAM.exe {1}, that file is there {2}' -f [bool]$reg,($unFile -eq $exe),($unFile -and [IO.File]::Exists($unFile)))
    # ---- the VPN's other end stops answering, as when a server goes down
    Stop-Service -Name ('YumTunnel$'+$srv) -Force; Start-Sleep 60; $e=Get-Engine
    Say ('FACT 4, the VPN server no longer answers, 60 s later: {0}; way to the internet without the VPN {1} (closed = the person has no internet)' -f $e.Text,(Get-Way))
    Start-Service -Name ('YumTunnel$'+$srv); for($i=0;$i -lt 45 -and -not (Get-Engine).On;$i++){ Start-Sleep 2 }; Say ('the server answers again: '+(Get-Engine).Text)

    # ---- what a person can do: the setup again, then the VPN page and its button
    $p=Start-Process -FilePath $setupFile -ArgumentList '/S','/NoLaunch' -PassThru; $null=$p.Handle; $done=$p.WaitForExit(240000)
    Check ($done -and $p.ExitCode -eq 0 -and [IO.File]::Exists($exe)) 'AGAIN: the setup run again brings YUMRAM.exe back' ('finished {0}, exit {1}' -f $done,$(if($done){$p.ExitCode}else{'none'}))
    $j=Invoke-Page 'look'; Check ($j.Shown -match 'Connected' -and -not $j.Problem) 'AGAIN: the VPN page shows the VPN that is still on' $j.Shown
    $j=Invoke-Page 'off'; $way=Get-Way; Check ($way -eq 'open' -and -not $j.Problem) 'AGAIN: "Disconnect" gives the internet back' ("way $way; administrator steps $($j.Asked)")
}catch{ Check $false 'the test ran to its end' $_.Exception.Message }
finally{
    Stop-Service -Name ('YumTunnel$'+$full) -Force -ErrorAction SilentlyContinue; if([IO.File]::Exists($eng)){ [void](Invoke-Native { & $eng --unblock $full }) }; Stop-Service -Name ('YumTunnel$'+$srv) -Force -ErrorAction SilentlyContinue
    if($web){ $web.Stop() }; if($helper -and -not $helper.HasExited){ $helper.Kill() }; if([IO.File]::Exists($mark)){ Check $false 'the helper had to give the internet back' }
    try{ Start-Sleep 5; if($cards){ Check ((Get-Way) -eq 'open') 'AFTER: with the VPN off the way is open again' } }catch{ Check $false 'AFTER' $_.Exception.Message }
    foreach($f in $rp,$eng){ try{ [IO.File]::Delete($f) }catch{} }
    [IO.File]::WriteAllLines((Join-Path $Out 'result.txt'),$lines)
}
if($fails){ Write-Host "VpnNoExe: $fails check(s) failed."; exit 1 }
'VpnNoExe passed.'
