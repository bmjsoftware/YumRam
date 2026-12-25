#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3: after "Reconnect" or "Repair VPN", does YUMRAM notice that the VPN server has answered, however near the server is?
# GITHUB'S MACHINES ONLY. No outside VPN service: two tunnels of YUMRAM on one machine, one is the other one's server.
# How: between the two sits a relay of this test that holds every packet for a set time, so the server seems nearer or farther.
# The tunnel is asked to reconnect again and again (the same signal the page uses). A handshake that has happened while YUMRAM
# still says "Connecting" after 4 seconds is the fault.
# No key and no address is ever printed.
param([Parameter(Mandatory=$true)][string]$Out)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only: this test sets up a VPN.' }
$root=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
[void][IO.Directory]::CreateDirectory($Out); $Out=(Resolve-Path -LiteralPath $Out).Path; $script:Fail=0; $lines=New-Object Collections.Generic.List[string]
function Say([string]$T){ $x=('{0:HH:mm:ss} {1}' -f (Get-Date),$T); $lines.Add($x); Write-Host $x }
function Check([bool]$Ok,[string]$What,[string]$Detail=''){ if(-not $Ok){ $script:Fail++ }; Say ('{0} {1}   {2}' -f $(if($Ok){'PASS'}else{'FAIL'}),$What,$Detail) }
$cli='yum-enc-client'; $srv='yum-enc-server'; $stat=Join-Path $env:ProgramData 'YUMRAM\VpnStatus'
function Get-State([string]$N){ try{ return ([IO.File]::ReadAllText((Join-Path $stat ($N+'.json'))) | ConvertFrom-Json) }catch{ return $null } }

Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Net; using System.Net.Sockets; using System.Threading;
public static class YumRelay {
    // One address in the middle: what comes from the server goes to the client, everything else to the server. Copies are kept.
    static UdpClient u; static IPEndPoint server, client; public static readonly List<byte[]> Seen = new List<byte[]>();
    public static int Port; public static volatile int DelayUs; public static volatile bool Nothing; static volatile bool stop;   // Nothing = nothing gets through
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
                if (to == null || Nothing) continue; if (DelayUs == 0) { u.Send(b, b.Length, to); continue; }
                long due = System.Diagnostics.Stopwatch.GetTimestamp() + DelayUs * System.Diagnostics.Stopwatch.Frequency / 1000000;
                var w = new Thread(delegate() { while (System.Diagnostics.Stopwatch.GetTimestamp() < due) Thread.SpinWait(50); try { u.Send(b, b.Length, to); } catch (Exception) { } }); w.IsBackground = true; w.Start();
            } catch (SocketException) { } catch (ObjectDisposedException) { return; }
        }
    }
    public static void Stop() { stop = true; u.Close(); }
    [System.Runtime.InteropServices.DllImport("ntdll.dll")] static extern int NtQueryTimerResolution(out uint min, out uint max, out uint now);
    public static double Tick() { uint a, b, c; NtQueryTimerResolution(out a, out b, out c); return c / 10000.0; }
    public static byte[][] Take() { lock (Seen) { var r = Seen.ToArray(); Seen.Clear(); return r; } }
    public static int With(byte[][] all, byte[] what) {
        int n = 0; foreach (var b in all) for (int i = 0; i + what.Length <= b.Length; i++) { int k = 0; while (k < what.Length && b[i + k] == what[k]) k++; if (k == what.Length) { n++; break; } } return n;
    }
}
'@

# Two ports that are free on this machine right now (Windows keeps some blocks of ports for itself; see Tests\Ci\VpnAround5293.ps1).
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
try{
    Say ('Machine: {0}' -f (Get-CimInstance Win32_OperatingSystem).Caption)
    [YumRelay]::Start($free[0]); $relay=[YumRelay]::Port
    $e=$ErrorActionPreference; $ErrorActionPreference='Continue'
    foreach($l in @(powershell.exe -NoProfile -ExecutionPolicy Bypass -File $add -Root $root -Work $Out -Client 'enc-client' -Server 'enc-server' -ServerPort $free[0] -RelayPort $relay 2>&1 | ForEach-Object { [string]$_ })){ if($l -match '^ADD |rror'){ Say $l } }
    $ErrorActionPreference=$e
    for($i=0;$i -lt 30;$i++){ $c=Get-State $cli; $s=Get-State $srv; if($c -and $s -and [string]$c.State -eq 'Connected' -and [string]$s.State -eq 'Connected'){ break }; Start-Sleep 2 }
    if(-not ($c -and $s -and [string]$c.State -eq 'Connected' -and [string]$s.State -eq 'Connected')){ throw ('the VPN did not connect on this machine; nothing is judged. Client: {0}; server: {1}' -f $(if($c){$c.State}else{'nothing'}),$(if($s){$s.State}else{'nothing'})) }
    Say ('connected; Windows'' clock tick here: {0:N2} ms' -f [YumRelay]::Tick()); $cs='YumTunnel$'+$cli; $bad=0; $all=0
    foreach($ms in 0,2,5,10,20,40){
        [YumRelay]::DelayUs=$ms*500; $hit=0; $n=0; $gaps=@()   # half of it each way
        for($r=0;$r -lt 10;$r++){
            $was=[string](Get-State $cli).Started; $null=sc.exe control $cs 128
            for($i=0;$i -lt 40;$i++){ Start-Sleep -Milliseconds 100; $j=Get-State $cli; if($j -and [string]$j.Started -ne $was){ break } }
            if(-not $j -or [string]$j.Started -eq $was){ Say 'a reconnect was not taken; not counted'; continue }
            for($i=0;$i -lt 40 -and -not ($j -and [string]$j.State -eq 'Connected');$i++){ Start-Sleep -Milliseconds 100; $j=Get-State $cli }
            if(-not $j -or -not [string]$j.LastHandshake){ Say 'no handshake within 4 s; not counted'; continue }
            $n++; $gaps+=([datetime]::Parse([string]$j.LastHandshake).ToUniversalTime()-[datetime]::Parse([string]$j.Started).ToUniversalTime()).TotalMilliseconds
            if([string]$j.State -ne 'Connected'){ $hit++
                if($hit -eq 1){   # QA: how long does it go on? Something is sent through the VPN every second, as on a PC in use.
                    $u=New-Object Net.Sockets.UdpClient; $from=[Diagnostics.Stopwatch]::StartNew()
                    try{ while($from.Elapsed.TotalSeconds -lt 180){ [void]$u.Send([byte[]](1..24),24,'203.0.113.50',9); Start-Sleep -Seconds 1; $j=Get-State $cli; if($j -and [string]$j.State -eq 'Connected'){ break } } }finally{ $u.Close() }
                    Say ('server {0} ms away: missed; YUMRAM {1} {2:N0} s after it was first looked at' -f $ms,$(if($j -and [string]$j.State -eq 'Connected'){'says "Connected"'}else{'STILL says "Connecting"'}),$from.Elapsed.TotalSeconds)
                }
            }
        }
        $all+=$n; $bad+=$hit
        Say ('server {0} ms away: {1} reconnects with an answer, YUMRAM still says "Connecting" in {2}; answer minus start in ms: {3}' -f $ms,$n,$hit,(($gaps | ForEach-Object { '{0:N1}' -f $_ }) -join ' '))
    }
    # QA: the count above would also be fine if YUMRAM always said "Connected". Nothing gets through now, so it must not say so.
    [YumRelay]::DelayUs=0; [YumRelay]::Nothing=$true; Start-Sleep -Milliseconds 500; $was=[string](Get-State $cli).Started; $null=sc.exe control $cs 128
    for($i=0;$i -lt 40;$i++){ Start-Sleep -Milliseconds 100; $j=Get-State $cli; if($j -and [string]$j.Started -ne $was){ break } }
    $taken=($j -and [string]$j.Started -ne $was); $looks=0; $said=0
    for($i=0;$taken -and $i -lt 100;$i++){ Start-Sleep -Milliseconds 100; $j=Get-State $cli; if($j){ $looks++; if([string]$j.State -eq 'Connected'){ $said++ } } }
    Check ($taken -and $looks -ge 50 -and $said -eq 0) 'control: with no answer from the server YUMRAM does not say "Connected"' ('reconnect taken: {0}; "Connected" at {1} of {2} looks in 10 s' -f [bool]$taken,$said,$looks)
    [YumRelay]::Nothing=$false; for($i=0;$i -lt 300 -and -not ($j -and [string]$j.State -eq 'Connected');$i++){ Start-Sleep -Milliseconds 100; $j=Get-State $cli }
    Check ($j -and [string]$j.State -eq 'Connected') 'and when the server can be reached again it says "Connected"' ''
    Check ($all -ge 50) 'control: enough reconnects got an answer' ('{0} of 60' -f $all)
    Check ($bad -eq 0) 'After a reconnect YUMRAM notices every answer of the VPN server' ('missed {0} of {1}' -f $bad,$all)
}catch{ Check $false 'the test ran to its end' $_.Exception.Message }
finally{
    foreach($x in $cli,$srv){ Stop-Service -Name ('YumTunnel$'+$x) -Force -ErrorAction SilentlyContinue }
    try{ [YumRelay]::Stop() }catch{}
    foreach($f in @($add)+@([IO.Directory]::GetFiles($Out,'*.conf'))){ try{ [IO.File]::Delete($f) }catch{} }
    Say ('VpnReconnect5293: {0} check(s) failed.' -f $script:Fail); [IO.File]::WriteAllLines((Join-Path $Out 'result.txt'),$lines)
}
if($script:Fail){ exit 1 }; exit 0
