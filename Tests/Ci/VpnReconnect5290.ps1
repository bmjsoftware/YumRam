#requires -Version 5.1
# QA, 23 Dec 2026 (Q-138): the PUBLISHED 5.29.0 can miss the VPN server's answer after "Reconnect" or "Repair VPN".
#   -Part Count        how often, with the server 0 to 40 ms away, and how long YUMRAM then goes on saying "Connecting"
#   -Part Disconnect   the block is on: does "Disconnect" (YUMRAM's own function behind the button) bring the internet back every time,
#                      after a missed answer and after a server that doesn't answer (the state a failed repair leaves behind)?
# GITHUB'S MACHINES ONLY. No outside VPN service: two tunnels of YUMRAM on one machine, one is the other one's server.
# The relay and the tunnels are taken from Engineering's VpnReconnect5293.ps1 (79c69a3) and QA's VpnAround5290.ps1. No key and no address is printed.
param([Parameter(Mandatory=$true)][string]$Out,[Parameter(Mandatory=$true)][ValidateSet('Count','Disconnect')][string]$Part)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only: this test takes the internet away.' }
[void][IO.Directory]::CreateDirectory($Out); $Out=(Resolve-Path -LiteralPath $Out).Path; $fails=0; $lines=New-Object Collections.Generic.List[string]
function Say([string]$T){ $x=('[{0:HH:mm:ss}] {1}' -f (Get-Date),$T); $lines.Add($x); Write-Host $x }
function Check([bool]$Ok,[string]$Name,[string]$Detail=''){ if(-not $Ok){ $script:fails++ }; Say ('{0} {1}{2}' -f $(if($Ok){'PASS'}else{'FAIL'}),$Name,$(if($Detail){' | '+$Detail}else{''})) }
function Invoke-Native([scriptblock]$Do){ $e=$ErrorActionPreference; $ErrorActionPreference='Continue'; try{ & $Do 2>&1 | ForEach-Object { [string]$_ } }finally{ $ErrorActionPreference=$e } }

# ---- the published 5.29.0, compared with its published checksum and installed silently; its window is never opened
$v='5.29.0'; $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/v$v" }; if($LASTEXITCODE){ throw ($o -join ' ') }
$sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
$d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download "v$v" --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
$setup=Join-Path $d $n; $h=(Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash; if($h -ne $sha){ throw 'not the published file' }; $env:GH_TOKEN=''
$repoRoot='C:\qa-yumram'; $p=Start-Process -FilePath $setup -ArgumentList '/S','/NoLaunch',"/D=$repoRoot" -PassThru; if(-not $p.WaitForExit(240000)){ throw 'the installer did not finish' }
if(-not [IO.File]::Exists((Join-Path $repoRoot 'Core\YumTunnel.exe'))){ throw 'YUMRAM is not there after the installer' }
Say ('Published YUMRAM {0}, setup SHA-256 {1}, installer exit {2}' -f $v,$h.ToLowerInvariant(),$p.ExitCode)
$stat=Join-Path $env:ProgramData 'YUMRAM\VpnStatus'
function Get-State([string]$N){ try{ return ([IO.File]::ReadAllText((Join-Path $stat ($N+'.json'))) | ConvertFrom-Json) }catch{ return $null } }
function Test-Both([string]$A,[string]$B){ $x=Get-State $A; $y=Get-State $B; return ($x -and $y -and [string]$x.State -eq 'Connected' -and [string]$y.State -eq 'Connected') }
Say ('Machine: {0}' -f (Get-CimInstance Win32_OperatingSystem).Caption); $done=$false
if($Part -eq 'Count'){
    $cli='yum-enc-client'; $srv='yum-enc-server'
Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Net; using System.Net.Sockets; using System.Threading;
public static class YumRelay {
    // One address in the middle: what comes from the server goes to the client, everything else to the server. Copies are kept.
    static UdpClient u; static IPEndPoint server, client; public static readonly List<byte[]> Seen = new List<byte[]>();
    public static int Port; public static volatile int DelayUs; static volatile bool stop;
    public static void Start(int serverPort) {
        u = new UdpClient(new IPEndPoint(IPAddress.Loopback, 0)); Port = ((IPEndPoint)u.Client.LocalEndPoint).Port; server = new IPEndPoint(IPAddress.Loopback, serverPort);
        u.Client.IOControl(unchecked((int)0x9800000C), new byte[] { 0, 0, 0, 0 }, null);   // a closed port on the other side doesn't end the relay
        var t = new Thread(Run); t.IsBackground = true; t.Start();
    }
    static void Run() {
        while (!stop) {
            try {
                var from = new IPEndPoint(IPAddress.Any, 0); byte[] b = u.Receive(ref from); lock (Seen) Seen.Add(b);
                IPEndPoint to = server; if (from.Port == server.Port) to = client; else client = from;
                if (to == null) continue; if (DelayUs == 0) { u.Send(b, b.Length, to); continue; }
                long due = System.Diagnostics.Stopwatch.GetTimestamp() + DelayUs * System.Diagnostics.Stopwatch.Frequency / 1000000;
                var w = new Thread(delegate() { while (System.Diagnostics.Stopwatch.GetTimestamp() < due) Thread.SpinWait(50); try { u.Send(b, b.Length, to); } catch (Exception) { } }); w.IsBackground = true; w.Start();
            } catch (SocketException) { } catch (ObjectDisposedException) { return; }
        }
    }
    public static void Stop() { stop = true; u.Close(); }
    [System.Runtime.InteropServices.DllImport("ntdll.dll")] static extern int NtQueryTimerResolution(out uint min, out uint max, out uint now);
    [System.Runtime.InteropServices.DllImport("winmm.dll")] public static extern uint timeBeginPeriod(uint ms);
    [System.Runtime.InteropServices.DllImport("winmm.dll")] public static extern uint timeEndPeriod(uint ms);
    public static double Tick() { uint a, b, c; NtQueryTimerResolution(out a, out b, out c); return c / 10000.0; }
    public static byte[][] Take() { lock (Seen) { var r = Seen.ToArray(); Seen.Clear(); return r; } }
    public static int With(byte[][] all, byte[] what) {
        int n = 0; foreach (var b in all) for (int i = 0; i + what.Length <= b.Length; i++) { int k = 0; while (k < what.Length && b[i + k] == what[k]) k++; if (k == what.Length) { n++; break; } } return n;
    }
}
'@
    $free=@(1..2 | ForEach-Object { $x=New-Object Net.Sockets.UdpClient (New-Object Net.IPEndPoint ([Net.IPAddress]::Loopback),0); $p=([Net.IPEndPoint]$x.Client.LocalEndPoint).Port; $x.Close(); $p })
    $add=Join-Path $Out 'tunnels.ps1'
[IO.File]::WriteAllText($add,@'
param([string]$Root,[string]$Work,[string]$Client,[string]$Server,[int]$ServerPort,[int]$RelayPort)
$ErrorActionPreference="Stop"; . (Join-Path $Root "App\Bootstrap.ps1"); Initialize-YumConfig
$a=New-YumWgKeyPair; $b=New-YumWgKeyPair
# The client takes only the test's own address (kept for documentation, RFC 5737) into the VPN: the machine keeps its internet.
$ca="[Interface]`nPrivateKey = $($a.Private)`nAddress = 10.78.1.2/32`n`n[Peer]`nPublicKey = $($b.Public)`nAllowedIPs = 203.0.113.0/24`nEndpoint = 127.0.0.1:$RelayPort`nPersistentKeepalive = 15`n"
$cb="[Interface]`nPrivateKey = $($b.Private)`nAddress = 10.78.2.1/32`nListenPort = $ServerPort`n`n[Peer]`nPublicKey = $($a.Public)`nAllowedIPs = 10.78.1.2/32`nEndpoint = 127.0.0.1:$RelayPort`nPersistentKeepalive = 15`n"
$j1=Start-YumWireGuardAdd -Path (Join-Path $Work ($Server+".conf")) -Text $cb
for($i=0;$i -lt 360;$i++){ if([string](Get-Service -Name ("YumTunnel`$"+$j1.Name) -ErrorAction SilentlyContinue | ForEach-Object { $_.Status }) -eq "Running" -or $null -ne (Read-YumVpnAdminResult -Job $j1.Job)){ break }; Start-Sleep -Milliseconds 500 }
$j2=Start-YumWireGuardAdd -Path (Join-Path $Work ($Client+".conf")) -Text $ca
$r1=$null; $r2=$null
for($i=0;$i -lt 180 -and ($null -eq $r1 -or $null -eq $r2);$i++){
    Start-Sleep 1; if($null -eq $r1){ $r1=Read-YumVpnAdminResult -Job $j1.Job }; if($null -eq $r2){ $r2=Read-YumVpnAdminResult -Job $j2.Job }
    if($null -ne $r1 -and $null -eq $r2){ Start-Service -Name ("YumTunnel`$"+$j1.Name) -ErrorAction SilentlyContinue }
}
Remove-YumVpnStaging -Job $j1.Job; Remove-YumVpnStaging -Job $j2.Job
"ADD names $($j1.Name) $($j2.Name); server ok=$($r1.Ok) $(@($r1.Errors) -join ' '); client ok=$($r2.Ok) $(@($r2.Errors) -join ' ')"
'@,(New-Object Text.UTF8Encoding $true))
    function Test-Reconnect{
        # one reconnect; the answer: missed, seen, or not counted
        $was=[string](Get-State $cli).Started; $null=sc.exe control ('YumTunnel$'+$cli) 128; $j=$null
        for($i=0;$i -lt 60;$i++){ Start-Sleep -Milliseconds 100; $j=Get-State $cli; if($j -and [string]$j.Started -ne $was){ break } }
        if(-not $j -or [string]$j.Started -eq $was){ return [pscustomobject]@{Counted=$false;Missed=$false;Gap=0;Why='not taken'} }
        for($i=0;$i -lt 40 -and -not ($j -and [string]$j.State -eq 'Connected');$i++){ Start-Sleep -Milliseconds 100; $j=Get-State $cli }
        if(-not $j -or -not [string]$j.LastHandshake){ return [pscustomobject]@{Counted=$false;Missed=$false;Gap=0;Why='no answer within 4 s'} }
        $g=([datetime]::Parse([string]$j.LastHandshake).ToUniversalTime()-[datetime]::Parse([string]$j.Started).ToUniversalTime()).TotalMilliseconds
        if($g -lt -1){ return [pscustomobject]@{Counted=$false;Missed=$false;Gap=$g;Why='only an old answer'} }
        return [pscustomobject]@{Counted=$true;Missed=([string]$j.State -ne 'Connected');Gap=$g;Why=''}
    }
    function Measure-Distance([int[]]$List,[int]$Times,[string]$Clock){
        foreach($ms in $List){
            [YumRelay]::DelayUs=$ms*500; $n=0; $hit=0; $gaps=@(); $no=@()   # half of it each way
            for($r=0;$r -lt $Times;$r++){ $x=Test-Reconnect; if($x.Counted){ $n++; $gaps+=$x.Gap; if($x.Missed){ $hit++ } }else{ $no+=$x.Why } }
            Say ('COUNT {0}: server {1} ms away: missed {2} of {3} answers; not counted {4} {5}; answer minus start in ms: {6}' -f $Clock,$ms,$hit,$n,$no.Count,(@($no | Select-Object -Unique) -join ', '),(($gaps | ForEach-Object { '{0:N1}' -f $_ }) -join ' '))
            $script:n+=$n; $script:hit+=$hit
        }
    }
    try{
        [YumRelay]::Start($free[0]); $relay=[YumRelay]::Port
        foreach($l in @(Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $add -Root $repoRoot -Work $Out -Client 'enc-client' -Server 'enc-server' -ServerPort $free[0] -RelayPort $relay })){ if($l -match '^ADD |rror'){ Say $l } }
        for($i=0;$i -lt 30 -and -not (Test-Both $cli $srv);$i++){ Start-Sleep 2 }; if(-not (Test-Both $cli $srv)){ throw 'the VPN did not connect on this machine; nothing is judged' }
        Say ('engine: {0}; Windows'' clock tick: {1:N2} ms' -f [string](Get-State $cli).Engine,[YumRelay]::Tick()); $script:n=0; $script:hit=0
        Measure-Distance @(0,5,10,20,40) 20 'as it is'
        [void][YumRelay]::timeBeginPeriod(1); Start-Sleep 1; Say ('with a program that asks Windows for a finer clock: tick {0:N2} ms' -f [YumRelay]::Tick()); Measure-Distance @(0,5,10) 20 'finer'; [void][YumRelay]::timeEndPeriod(1)
        # how long does it last? something is sent all the time, so the VPN makes a new key after about 2 minutes
        [YumRelay]::DelayUs=0; $long=0
        for($r=0;$r -lt 60 -and $long -lt 3;$r++){
            $x=Test-Reconnect; if(-not $x.Missed){ continue }; $long++; $t=Get-Date; $rx=[long](Get-State $cli).RxBytes; $ok=$false; $p=New-Object Net.NetworkInformation.Ping
            while(((Get-Date)-$t).TotalSeconds -lt 260){ try{ [void]$p.Send('203.0.113.99',300) }catch{}; Start-Sleep -Milliseconds 700; $j=Get-State $cli; if($j -and [string]$j.State -eq 'Connected'){ $ok=$true; break } }
            $p.Dispose(); $j=Get-State $cli; Say ('LASTS {0}: "Connecting" for {1:N0} s after the missed answer, then {2}; bytes from the server meanwhile: {3}' -f $long,(((Get-Date)-$t).TotalSeconds+4),$(if($ok){'"Connected"'}else{'still "Connecting"'}),([long]$j.RxBytes-$rx))
        }
        Say ('MEASURED Count: missed {0} of {1} answers in all; long looks {2}' -f $script:hit,$script:n,$long); $done=($script:n -ge 100)
    }catch{ Check $false 'the test ran to its end' $_.Exception.Message }
    finally{ foreach($x in $cli,$srv){ Stop-Service -Name ('YumTunnel$'+$x) -Force -ErrorAction SilentlyContinue }; try{ [YumRelay]::Stop() }catch{} }
}else{
    $full='yum-around-full'; $srv='yum-around-server'; $Kind='without6'
    $add=Join-Path $Out 'tunnels.ps1'
[IO.File]::WriteAllText($add,@'
param([string]$Root,[string]$Work,[string]$Full,[string]$Server,[string]$Kind)
$six=($Kind -eq "with6"); $a6=$(if($six){", fd77::2/128"}else{""}); $all6=$(if($six){", ::/0"}else{""}); $s6=$(if($six){", fd77::1/128"}else{""})
$ErrorActionPreference="Stop"; . (Join-Path $Root "App\Bootstrap.ps1"); Initialize-YumConfig
$a=New-YumWgKeyPair; $b=New-YumWgKeyPair
$ca="[Interface]`nPrivateKey = $($a.Private)`nAddress = 10.77.1.2/32$a6`nDNS = 10.77.2.1`nListenPort = 51902`n`n[Peer]`nPublicKey = $($b.Public)`nAllowedIPs = 0.0.0.0/0$all6`nEndpoint = 127.0.0.1:51901`nPersistentKeepalive = 15`n"
$cb="[Interface]`nPrivateKey = $($b.Private)`nAddress = 10.77.2.1/32$s6`nListenPort = 51901`n`n[Peer]`nPublicKey = $($a.Public)`nAllowedIPs = 10.77.1.2/32$a6`nEndpoint = 127.0.0.1:51902`nPersistentKeepalive = 15`n"
# both at the same time: a tunnel without an answer gives up after 22 s, and only the other one can answer it
$j1=Start-YumWireGuardAdd -Path (Join-Path $Work ($Server+".conf")) -Text $cb
for($i=0;$i -lt 360;$i++){ if([string](Get-Service -Name ("YumTunnel`$"+$j1.Name) -ErrorAction SilentlyContinue | ForEach-Object { $_.Status }) -eq "Running" -or $null -ne (Read-YumVpnAdminResult -Job $j1.Job)){ break }; Start-Sleep -Milliseconds 500 }
$j2=Start-YumWireGuardAdd -Path (Join-Path $Work ($Full+".conf")) -Text $ca
$r1=$null; $r2=$null
for($i=0;$i -lt 180 -and ($null -eq $r1 -or $null -eq $r2);$i++){
    Start-Sleep 1; if($null -eq $r1){ $r1=Read-YumVpnAdminResult -Job $j1.Job }; if($null -eq $r2){ $r2=Read-YumVpnAdminResult -Job $j2.Job }
    if($null -ne $r1 -and $null -eq $r2){ Start-Service -Name ("YumTunnel`$"+$j1.Name) -ErrorAction SilentlyContinue }
}
Remove-YumVpnStaging -Job $j1.Job; Remove-YumVpnStaging -Job $j2.Job
"ADD names $($j1.Name) $($j2.Name); server ok=$($r1.Ok) $(@($r1.Errors) -join ' '); full ok=$($r2.Ok) $(@($r2.Errors) -join ' '); all traffic=$($j2.Info.FullTunnel) kill switch=$($j2.Info.KillSwitch)"
'@,(New-Object Text.UTF8Encoding $true))
    # ---- the rounds, in a process that has YUMRAM's own functions loaded, as the page has
    $rounds=Join-Path $Out 'rounds.ps1'
    [IO.File]::WriteAllText($rounds,@'
param([string]$Root,[string]$Full,[string]$Server)
. (Join-Path $Root "App\Bootstrap.ps1"); Initialize-YumConfig; $ErrorActionPreference="Stop"; Set-StrictMode -Off
$stat=Join-Path $env:ProgramData "YUMRAM\VpnStatus"
function Get-State([string]$N){ try{ return ([IO.File]::ReadAllText((Join-Path $stat ($N+".json"))) | ConvertFrom-Json) }catch{ return $null } }
function Out-Line([string]$T){ [Console]::Out.WriteLine(("ROUND [{0:HH:mm:ss}] {1}" -f (Get-Date),$T)); [Console]::Out.Flush() }
function Test-Web{ try{ $q=[Net.HttpWebRequest]::Create("https://bmjsoftware.github.io/"); $q.Method="HEAD"; $q.Timeout=5000; $q.KeepAlive=$false; $q.Proxy=$null; $a=$q.GetResponse(); $a.Close(); return $true }catch{ return $false } }
function Wait-State([string]$N,[string]$Want,[int]$Seconds){ $t=Get-Date; while(((Get-Date)-$t).TotalSeconds -lt $Seconds){ $j=Get-State $N; if($j -and [string]$j.State -eq $Want){ return $true }; Start-Sleep -Milliseconds 250 }; return $false }
[Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
function Invoke-Off([string]$Case,[int]$Nr){
    # what the page's Disconnect does, then: does a website answer again, and is the block really gone?
    $before=Test-Web; $t=Get-Date; $ok=Set-YumWireGuardTunnelState -Name $Full -Connect $false; $took=((Get-Date)-$t).TotalSeconds; $back=-1.0
    while(((Get-Date)-$t).TotalSeconds -lt 40){ if(Test-Web){ $back=((Get-Date)-$t).TotalSeconds; break }; Start-Sleep -Milliseconds 500 }
    Out-Line ("OFF {0} {1}: a website before Disconnect: {2}; Disconnect said {3} after {4:N1} s; a website again: {5}; block note left: {6}" -f $Case,$Nr,$before,$ok,$took,$(if($back -ge 0){"yes, after {0:N1} s" -f $back}else{"NO, not within 40 s"}),(Test-YumTunnelSessionMarker -Name $Full))
}
function Connect-Again{
    if(-not (Get-Service -Name ("YumTunnel`$"+$Server)).Status.ToString().Equals("Running")){ $s=New-Object System.ServiceProcess.ServiceController ("YumTunnel`$"+$Server); $s.Start([string[]]@("connect")) }
    [void](Set-YumWireGuardTunnelState -Name $Full -Connect $true); if(-not (Wait-State $Full "Connected" 40)){ throw "the VPN did not connect again" }; Start-Sleep 2
}
try{
    # the page keeps the tunnel in YUMRAM's own list; its Reconnect and Disconnect look there
    Add-YumWireGuardListItem -Name $Full -Label $Full -Info ([pscustomobject]@{Server="";Provider="";KillSwitch=$true;Engine="YUMRAM"})
    if(-not (Get-YumTunnelServiceName (@(Get-YumWireGuardList | Where-Object { [string]$_.Name -eq $Full })[0])).StartsWith("YumTunnel")){ throw "YUMRAM doesn't know the tunnel as its own" }
    Out-Line ("block on: {0}; a website while connected (the server passes nothing on, so False is right): {1}" -f [bool](Get-State $Full).KillSwitch,(Test-Web))
    $missed=0; $asked=0
    for($r=1;$r -le 60 -and $missed -lt 8;$r++){
        $was=[string](Get-State $Full).Started; $asked++; [void](Request-YumTunnelReconnect -Name $Full); $j=$null
        for($i=0;$i -lt 60;$i++){ Start-Sleep -Milliseconds 100; $j=Get-State $Full; if($j -and [string]$j.Started -ne $was){ break } }
        if((Wait-State $Full "Connected" 5)){ continue }
        $j=Get-State $Full; if(-not [string]$j.LastHandshake){ Out-Line "no answer at all this time; not counted"; Start-Sleep 5; continue }
        $missed++; Invoke-Off "after a missed answer" $missed; Connect-Again
    }
    Out-Line ("missed {0} of {1} reconnects" -f $missed,$asked)
    for($r=1;$r -le 5;$r++){
        Stop-Service -Name ("YumTunnel`$"+$Server) -Force; Start-Sleep 1; [void](Request-YumTunnelReconnect -Name $Full); Start-Sleep 12
        $j=Get-State $Full; Out-Line ("server silent {0}: YUMRAM says {1}" -f $r,[string]$j.State); Invoke-Off "server doesn't answer" $r; Connect-Again
    }
    Out-Line "all rounds ran"
}catch{ Out-Line ("STOPPED: {0} (line {1})" -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber) }
'@,(New-Object Text.UTF8Encoding $true))
    # a helper outside this script gives the internet back after 20 minutes, whatever happens, or GitHub loses the machine
    $eng=Join-Path $Out 'engine-for-the-helper.exe'; [IO.File]::Copy((Join-Path $repoRoot 'Core\YumTunnel.exe'),$eng,$true); $mark=Join-Path $Out 'helper.txt'; $rp=Join-Path $Out 'helper.ps1'; $helper=$null
    [IO.File]::WriteAllText($rp,"param([string]`$Eng,[string]`$Full,[string]`$Mark)`r`nStart-Sleep 1200; [IO.File]::WriteAllText(`$Mark,'stepped in')`r`nfor(`$i=0;`$i -lt 3;`$i++){ Stop-Service -Name ('YumTunnel$'+`$Full) -Force -ErrorAction SilentlyContinue; & `$Eng --unblock `$Full | Out-Null; Start-Sleep 20 }`r`n",(New-Object Text.UTF8Encoding $true))
    try{
        $helper=Start-Process powershell.exe -WindowStyle Hidden -PassThru -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$rp`"",'-Eng',"`"$eng`"",'-Full',$full,'-Mark',"`"$mark`""
        foreach($l in @(Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $add -Root $repoRoot -Work $Out -Full 'around-full' -Server 'around-server' -Kind $Kind })){ if($l -match '^ADD |rror'){ Say $l } }
        for($i=0;$i -lt 30 -and -not (Test-Both $full $srv);$i++){ Start-Sleep 2 }; if(-not (Test-Both $full $srv)){ throw 'the VPN did not connect on this machine; nothing is judged' }
        $o=@(Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $rounds -Root $repoRoot -Full $full -Server $srv }); foreach($l in $o){ if($l -match '^ROUND (.*)$'){ Say $Matches[1] }elseif($l -match 'rror|xception'){ Say ('OTHER '+$l) } }
        $off=@($o | Where-Object { $_ -match '\] OFF ' }); $good=@($off | Where-Object { $_ -match 'before Disconnect: False; Disconnect said True .*a website again: yes.*block note left: False' })
        Say ('MEASURED Disconnect: the internet came back {0} of {1} times' -f $good.Count,$off.Count); $done=(@($o | Where-Object { $_ -match 'all rounds ran' }).Count -eq 1 -and $off.Count -ge 6)
    }catch{ Check $false 'the test ran to its end' $_.Exception.Message }
    finally{
        Stop-Service -Name ('YumTunnel$'+$full) -Force -ErrorAction SilentlyContinue; [void](Invoke-Native { & $eng --unblock $full }); Stop-Service -Name ('YumTunnel$'+$srv) -Force -ErrorAction SilentlyContinue
        if($helper -and -not $helper.HasExited){ $helper.Kill() }; if([IO.File]::Exists($mark)){ Check $false 'the helper had to give the internet back' }; try{ [IO.File]::Delete($eng) }catch{}
    }
}
foreach($f in @([IO.Directory]::GetFiles($Out,'*.conf'))+@([IO.Directory]::GetFiles($Out,'tunnels.ps1'))){ try{ [IO.File]::Delete($f) }catch{} }
if(-not $done){ Say 'NO RESULT: not all parts ran'; exit 1 }; Say 'all parts ran; the MEASURED line says what 5.29.0 does'; exit 0
