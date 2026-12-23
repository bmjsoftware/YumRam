#requires -Version 5.1
# QA, 23 Dec 2026 (line 151, asked for by Engineering): the new version sets up a VPN that is on; then YUMRAM goes back to 5.29.0.
# Does the VPN stay on, does 5.29.0 see it, and can 5.29.0 turn it off (internet back), on, off and remove it?
# GITHUB'S MACHINES ONLY: it takes the machine's internet away for some minutes. Both ends of the VPN are on the machine itself.
# Steps and helpers from Engineering's VpnOldPart5293.ps1. No key and no address of the machine is printed.
param([string]$App='',[Parameter(Mandatory=$true)][string]$Out,[ValidateSet('all','add','page','remove')][string]$Step='all',[string]$Installed='',[ValidateSet('look','off','on')][string]$Do='look',[string]$Name='')
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only: this test takes the internet away.' }
$full='yum-goback-full'; $srv='yum-goback-server'; $stat=Join-Path $env:ProgramData 'YUMRAM\VpnStatus'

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
$App=(Resolve-Path -LiteralPath $App).Path; [void][IO.Directory]::CreateDirectory($Out); $Out=(Resolve-Path -LiteralPath $Out).Path; $fails=0; $lines=New-Object Collections.Generic.List[string]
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
$eng=Join-Path $Out 'engine-for-the-helper.exe'; $helper=$null; $web=$null; $mark=Join-Path $Out 'helper.txt'; $rp=Join-Path $Out 'helper.ps1'
try{
    Say ('Machine: {0}' -f (Get-CimInstance Win32_OperatingSystem).Caption)
    # ---- the published 5.29.0, then the new version over it by the step YUMRAM's own update ends with
    $want='0ca3f97e2d3fe31061b8e1c8776f303a471ce96166ae3f4c3df342ad63b25c88'
    $o=Invoke-Native { gh release download v5.29.0 --repo bmjsoftware/YumRam --dir (Join-Path $Out 'pub') --pattern 'YUMRAM-Setup-5.29.0.exe' }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $oldSetup=Join-Path $Out 'pub\YUMRAM-Setup-5.29.0.exe'; if((Get-FileHash -LiteralPath $oldSetup -Algorithm SHA256).Hash -ne $want){ throw 'Not the published 5.29.0.' }
    $dir=Join-Path $env:LOCALAPPDATA 'Programs\YUMRAM'; $newBuild=[regex]::Match([IO.File]::ReadAllText((Join-Path $App 'Core\VpnTunnel.cs')),'EngineBuild = "([^"]+)"').Groups[1].Value
    [IO.File]::Copy((Join-Path $App 'Core\YumTunnel.exe'),$eng,$true)
    $p=Start-Process -FilePath $oldSetup -ArgumentList '/S','/NoLaunch' -PassThru; $null=$p.Handle; if(-not $p.WaitForExit(240000) -or $p.ExitCode){ throw '5.29.0 did not install' }
    $zip=@(Get-ChildItem -LiteralPath (Split-Path -Parent $env:SETUP) -Filter 'YUMRAM-*.zip')[0].FullName; $stage=Join-Path $env:RUNNER_TEMP 'stage'; Add-Type -AssemblyName System.IO.Compression.FileSystem; [IO.Compression.ZipFile]::ExtractToDirectory($zip,$stage)
    $p=Start-Process -FilePath (Join-Path $stage 'YUMRAM.exe') -ArgumentList @('--apply-update',"`"$stage`"",'--target',"`"$dir`"",'--wait-pid','0','--no-restart') -WindowStyle Hidden -PassThru -Wait
    $newVer=Get-Ver $dir; if($p.ExitCode -or $newVer -eq '5.29.0' -or (Get-Ver (Join-Path $dir '.previous')) -ne '5.29.0'){ throw "the update inside YUMRAM did not work (exit $($p.ExitCode), version $newVer)" }; Say "5.29.0 was updated to $newVer; 5.29.0 is kept to go back to"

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

    # ---- the new version sets up a VPN that is on, and then YUMRAM goes back
    # A helper outside this script gives the internet back after 20 minutes, whatever happens, or GitHub loses the machine.
    [IO.File]::WriteAllText($rp,"param([string]`$Eng,[string]`$Full,[string]`$Mark)`r`nStart-Sleep 1200; [IO.File]::WriteAllText(`$Mark,'stepped in')`r`nfor(`$i=0;`$i -lt 3;`$i++){ Stop-Service -Name ('YumTunnel$'+`$Full) -Force -ErrorAction SilentlyContinue; & `$Eng --unblock `$Full | Out-Null; Start-Sleep 20 }`r`n",(New-Object Text.UTF8Encoding $true))
    $helper=Start-Process powershell.exe -WindowStyle Hidden -PassThru -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$rp`"",'-Eng',"`"$eng`"",'-Full',$full,'-Mark',"`"$mark`""
    foreach($l in @(Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -Step add -Installed $dir -Out $Out })){ if($l -match '^ADD |rror'){ Say $l } }
    for($i=0;$i -lt 20 -and -not (Get-Engine).On;$i++){ Start-Sleep 2 }; $e0=Get-Engine; if(-not $e0.On){ throw ('the VPN of the new version did not connect here; nothing is judged ('+$e0.Text+')') }
    if($e0.Build -ne $newBuild){ throw "not the new VPN part ($($e0.Build), wanted $newBuild)" }; Say ("$newVer`: "+$e0.Text); if((Send-Pings 'ON') -ne 0){ throw 'the new VPN part lets pings out here; nothing is judged' }
    $p=Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -ArgumentList '--rollback','--no-restart' -WindowStyle Hidden -PassThru -Wait; Start-Sleep 5; $e=Get-Engine
    Check ($p.ExitCode -eq 0 -and (Get-Ver $dir) -eq '5.29.0') 'BACK: went back to 5.29.0 with the VPN on' ('exit {0}, version {1}' -f $p.ExitCode,(Get-Ver $dir))
    $n=Send-Pings 'BACK'; Check ($e.On -and $n -eq 0) 'BACK: the VPN stays on and nothing goes around it' ("$n of 8; "+$e.Text)

    # ---- 5.29.0's own page: sees it, turns it off, on, off
    $j=Invoke-Page 'look'; Check ($j.Shown -match '^You.re protected \| Connected:' -and -not $j.Problem) 'LOOK: the VPN page of 5.29.0 shows it as on' $j.Shown
    $j=Invoke-Page 'off'; $n=Send-Pings 'OFF'; Check ($n -ge 8 -and -not $j.Problem) 'OFF: Disconnect in 5.29.0 gives the internet back' "$n of 8 pings leave; administrator steps $($j.Asked)"
    $j=Invoke-Page 'on'; $e=Get-Engine; $n=Send-Pings 'ON-AGAIN'; Check ($e.On -and -not $j.Problem) 'ON: Connect in 5.29.0 works again' ('{0}; administrator steps {1}' -f $e.Text,$j.Asked)
    Check ($n -eq 0 -and $e.Build -eq $newBuild) 'ON: 5.29.0 keeps the newer VPN part, and nothing goes around it' "$n of 8 pings leave; VPN part $($e.Build)"
    if($e.On){ $j=Invoke-Page 'off'; $n=Send-Pings 'OFF-AGAIN'; Check ($n -ge 8 -and -not $j.Problem) 'OFF: and Disconnect once more' "$n of 8 pings leave" }else{ Say 'NOT TESTED: Disconnect once more, because the VPN was not on' }
    foreach($l in @(Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -Step remove -Installed $dir -Out $Out -Name $full })){ if($l -match '^REMOVE |rror'){ Say $l; $gone=$l } }
    $left=[bool](Get-Service -Name ('YumTunnel$'+$full) -ErrorAction SilentlyContinue); Check (-not $left -and "$gone" -match '^REMOVE ok=True') 'REMOVE: 5.29.0 can remove the VPN that the new version set up' "service left: $left"
}catch{ Check $false 'the test ran to its end' $_.Exception.Message }
finally{
    Stop-Service -Name ('YumTunnel$'+$full) -Force -ErrorAction SilentlyContinue; if([IO.File]::Exists($eng)){ [void](Invoke-Native { & $eng --unblock $full }) }; Stop-Service -Name ('YumTunnel$'+$srv) -Force -ErrorAction SilentlyContinue
    if($web){ $web.Stop() }; if($helper -and -not $helper.HasExited){ $helper.Kill() }; if([IO.File]::Exists($mark)){ Check $false 'the helper had to give the internet back' }
    try{ Start-Sleep 5; if($cards){ $n=Send-Pings 'AFTER'; Check ($n -ge 8) 'AFTER: with the VPN off every ping is seen again' "$n of 8" } }catch{ Check $false 'AFTER' $_.Exception.Message }
    foreach($f in $rp,$eng){ try{ [IO.File]::Delete($f) }catch{} }
    [IO.File]::WriteAllLines((Join-Path $Out 'result.txt'),$lines)
}
if($fails){ Write-Host "GoBackVpn: $fails check(s) failed."; exit 1 }
'GoBackVpn passed.'
