#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# D-041 (CEO, 5.29.3): "What goes through this VPN is encrypted." Is that so on a real connection of YUMRAM's own engine?
# GITHUB'S MACHINES ONLY. No outside VPN service: two tunnels of YUMRAM on one machine, one is the other one's server.
# How: between the two sits a small relay of this test. It passes every packet on and keeps a copy, so it sees what somebody on
# the same Wi-Fi would see. Then a text nobody else uses is sent through the VPN.
#   control 1  the relay sees that text when it is sent past the VPN (so it would be noticed)
#   control 2  the server really got it: its count of received bytes grows by at least as much as was sent
#   checked    the text is in none of the packets on the way, and every packet is one of WireGuard's four kinds
#   address    whose address is on what comes out of the VPN, the VPN's or this PC's own? The server takes only packets that carry
#              the VPN address it was told and counts only those. Counter-test: a second server that was told another address gets
#              the same packets over its relay, and its count must not grow with them.
#              (What a website sees after that is the server's own address; this test has no website on the internet.)
# What this does not show: that the encryption can't be broken. That rests on WireGuard's driver, whose signature YUMRAM checks.
# No key and no address is ever printed.
param([Parameter(Mandatory=$true)][string]$Out)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only: this test sets up a VPN.' }
$root=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
[void][IO.Directory]::CreateDirectory($Out); $Out=(Resolve-Path -LiteralPath $Out).Path; $script:Fail=0; $lines=New-Object Collections.Generic.List[string]
function Say([string]$T){ $x=('{0:HH:mm:ss} {1}' -f (Get-Date),$T); $lines.Add($x); Write-Host $x }
function Check([bool]$Ok,[string]$What,[string]$Detail=''){ if(-not $Ok){ $script:Fail++ }; Say ('{0} {1}   {2}' -f $(if($Ok){'PASS'}else{'FAIL'}),$What,$Detail) }
$cli='yum-enc-client'; $srv='yum-enc-server'; $cli2='yum-enc-client2'; $srv2='yum-enc-server2'; $stat=Join-Path $env:ProgramData 'YUMRAM\VpnStatus'
function Get-State([string]$N){ try{ return ([IO.File]::ReadAllText((Join-Path $stat ($N+'.json'))) | ConvertFrom-Json) }catch{ return $null } }

$cs=@'
using System; using System.Collections.Generic; using System.Net; using System.Net.Sockets; using System.Threading;
public static class YumRelay {
    // One address in the middle: what comes from the server goes to the client, everything else to the server. Copies are kept.
    static UdpClient u; static IPEndPoint server, client; public static readonly List<byte[]> Seen = new List<byte[]>();
    public static int Port; static volatile bool stop;
    public static void Start(int serverPort) {
        u = new UdpClient(new IPEndPoint(IPAddress.Loopback, 0)); Port = ((IPEndPoint)u.Client.LocalEndPoint).Port; server = new IPEndPoint(IPAddress.Loopback, serverPort);
        u.Client.IOControl(unchecked((int)0x9800000C), new byte[] { 0, 0, 0, 0 }, null);   // a closed port on the other side doesn't end the relay
        var t = new Thread(Run); t.IsBackground = true; t.Start();
    }
    static void Run() {
        while (!stop) {
            try {
                var from = new IPEndPoint(IPAddress.Any, 0); byte[] b = u.Receive(ref from); lock (Seen) Seen.Add(b);
                if (from.Port == server.Port) { if (client != null) u.Send(b, b.Length, client); } else { client = from; u.Send(b, b.Length, server); }
            } catch (SocketException) { } catch (ObjectDisposedException) { return; }
        }
    }
    public static void Stop() { stop = true; u.Close(); }
    public static byte[][] Take() { lock (Seen) { var r = Seen.ToArray(); Seen.Clear(); return r; } }
    public static int With(byte[][] all, byte[] what) {
        int n = 0; foreach (var b in all) for (int i = 0; i + what.Length <= b.Length; i++) { int k = 0; while (k < what.Length && b[i + k] == what[k]) k++; if (k == what.Length) { n++; break; } } return n;
    }
}
'@
Add-Type -TypeDefinition $cs; Add-Type -TypeDefinition $cs.Replace('YumRelay','YumRelayTwo')   # one relay for each pair

# Two ports that are free on this machine right now (Windows keeps some blocks of ports for itself; see Tests\Ci\VpnAround5293.ps1).
$free=@(1..3 | ForEach-Object { $x=New-Object Net.Sockets.UdpClient (New-Object Net.IPEndPoint ([Net.IPAddress]::Loopback),0); $p=([Net.IPEndPoint]$x.Client.LocalEndPoint).Port; $x.Close(); $p })
$add=Join-Path $Out 'tunnels.ps1'
[IO.File]::WriteAllText($add,@'
param([string]$Root,[string]$Work,[string]$Client,[string]$Server,[int]$ServerPort,[int]$RelayPort,[string]$ClientIp,[string]$ServerIp,[string]$Takes,[string]$Reach)
$ErrorActionPreference="Stop"; . (Join-Path $Root "App\Bootstrap.ps1"); Initialize-YumConfig
$a=New-YumWgKeyPair; $b=New-YumWgKeyPair
# The client takes only the test's own address (kept for documentation, RFC 5737) into the VPN: the machine keeps its internet.
$ca="[Interface]`nPrivateKey = $($a.Private)`nAddress = $ClientIp/32`n`n[Peer]`nPublicKey = $($b.Public)`nAllowedIPs = $Reach`nEndpoint = 127.0.0.1:$RelayPort`nPersistentKeepalive = 15`n"
$cb="[Interface]`nPrivateKey = $($b.Private)`nAddress = $ServerIp/32`nListenPort = $ServerPort`n`n[Peer]`nPublicKey = $($a.Public)`nAllowedIPs = $Takes/32`nEndpoint = 127.0.0.1:$RelayPort`nPersistentKeepalive = 15`n"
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
$text='YUMRAM-TEST-'+[guid]::NewGuid().ToString('N')+'-can-somebody-read-this'; $say=[Text.Encoding]::ASCII.GetBytes(($text+' ')*8); $mark=[Text.Encoding]::ASCII.GetBytes($text); $plain=[Text.Encoding]::ASCII.GetBytes('can-somebody-read-this')
$u=$null
try{
    Say ('Machine: {0}' -f (Get-CimInstance Win32_OperatingSystem).Caption)
    [YumRelay]::Start($free[0]); $relay=[YumRelay]::Port
    $e=$ErrorActionPreference; $ErrorActionPreference='Continue'
    foreach($l in @(powershell.exe -NoProfile -ExecutionPolicy Bypass -File $add -Root $root -Work $Out -Client 'enc-client' -Server 'enc-server' -ServerPort $free[0] -RelayPort $relay -ClientIp 10.78.1.2 -ServerIp 10.78.2.1 -Takes 10.78.1.2 -Reach 203.0.113.0/24 2>&1 | ForEach-Object { [string]$_ })){ if($l -match '^ADD |rror'){ Say $l } }
    $ErrorActionPreference=$e
    for($i=0;$i -lt 30;$i++){ $c=Get-State $cli; $s=Get-State $srv; if($c -and $s -and [string]$c.State -eq 'Connected' -and [string]$s.State -eq 'Connected'){ break }; Start-Sleep 2 }
    if(-not ($c -and $s -and [string]$c.State -eq 'Connected' -and [string]$s.State -eq 'Connected')){ throw ('the VPN did not connect on this machine; nothing is judged. Client: {0}; server: {1}' -f $(if($c){$c.State}else{'nothing'}),$(if($s){$s.State}else{'nothing'})) }
    $before=[YumRelay]::Take(); Say ('connected; {0} packets on the way until now' -f $before.Count)

    # control 1: past the VPN
    $u=New-Object Net.Sockets.UdpClient; [void]$u.Send($say,$say.Length,(New-Object Net.IPEndPoint ([Net.IPAddress]::Loopback),$relay)); Start-Sleep 1
    $got=[YumRelay]::Take(); Check ([YumRelay]::With($got,$mark) -ge 1) 'control: sent without the VPN, the text can be read on the way' ('{0} of {1} packets' -f [YumRelay]::With($got,$mark),$got.Count)
    Start-Sleep 18   # the relay took that packet for the client; the next keep-alive puts this right
    $null=[YumRelay]::Take(); $rx0=[long](Get-State $srv).RxBytes

    # through the VPN: 300 packets with the text in them
    $to=New-Object Net.IPEndPoint ([Net.IPAddress]::Parse('203.0.113.99')),4500; $sum=0; for($i=0;$i -lt 300;$i++){ $sum+=$u.Send($say,$say.Length,$to); if($i % 20 -eq 0){ Start-Sleep -Milliseconds 100 } }
    $rx1=$rx0; for($i=0;$i -lt 15 -and $rx1-$rx0 -lt $sum;$i++){ Start-Sleep 2; $rx1=[long](Get-State $srv).RxBytes }
    $way=[YumRelay]::Take(); $big=@($way | Where-Object { $_.Length -ge $say.Length }).Count
    $got1=$rx1-$rx0; Check ($got1 -ge $sum) 'control: the VPN server got what was sent' ('{0} bytes sent, its count grew by {1}' -f $sum,$got1)
    Check ($big -ge 270) 'control: the packets went over the relay' ('{0} packets, {1} of them as big as the text' -f $way.Count,$big)
    Check ([YumRelay]::With($way,$mark) -eq 0 -and [YumRelay]::With($way,$plain) -eq 0) 'What goes through the VPN cannot be read on the way' ('text found in {0} of {1} packets' -f ([YumRelay]::With($way,$plain)),$way.Count)
    $kinds=@($way | Group-Object { if($_.Length -ge 4 -and $_[0] -ge 1 -and $_[0] -le 4 -and $_[1] -eq 0 -and $_[2] -eq 0 -and $_[3] -eq 0){ 'kind '+$_[0] }else{ 'something else' } })
    Check (@($kinds | Where-Object { $_.Name -eq 'something else' }).Count -eq 0) 'Every packet on the way is one of WireGuard''s' (($kinds | ForEach-Object { '{0}: {1}' -f $_.Name,$_.Count }) -join ', ')
    # Encrypted data looks like noise: 1.5 % or less of any one byte value over some 90 000 bytes (even is 0.39 %). The text itself has far more.
    $n=New-Object int[] 256; $t=0; foreach($b in $way){ if($b.Length -ge $say.Length){ for($i=16;$i -lt $b.Length;$i++){ $n[$b[$i]]++; $t++ } } }; $top=100.0*($n | Measure-Object -Maximum).Maximum/[math]::Max(1,$t)
    $m=New-Object int[] 256; foreach($x in $say){ $m[$x]++ }; $topText=100.0*($m | Measure-Object -Maximum).Maximum/$say.Length
    Check ($t -gt 50000 -and $top -lt 1.5 -and $topText -gt 3) 'The content looks like noise, not like text' ('most common byte {0:N2} % of {1} bytes; in the text itself {2:N1} %' -f $top,$t,$topText)

    # whose address: the same once more, with a server that was told to expect another address than the client has
    [YumRelayTwo]::Start($free[2]); $e=$ErrorActionPreference; $ErrorActionPreference='Continue'
    foreach($l in @(powershell.exe -NoProfile -ExecutionPolicy Bypass -File $add -Root $root -Work $Out -Client 'enc-client2' -Server 'enc-server2' -ServerPort $free[2] -RelayPort ([YumRelayTwo]::Port) -ClientIp 10.78.3.2 -ServerIp 10.78.4.1 -Takes 10.78.3.9 -Reach 198.51.100.0/24 2>&1 | ForEach-Object { [string]$_ })){ if($l -match '^ADD |rror'){ Say $l } }
    $ErrorActionPreference=$e
    for($i=0;$i -lt 30;$i++){ $c=Get-State $cli2; $s=Get-State $srv2; if($c -and $s -and [string]$c.State -eq 'Connected' -and [string]$s.State -eq 'Connected'){ break }; Start-Sleep 2 }
    if(-not ($c -and $s -and [string]$c.State -eq 'Connected' -and [string]$s.State -eq 'Connected')){ throw 'the second VPN did not connect on this machine; the address is not judged.' }
    Start-Sleep 4; $null=[YumRelayTwo]::Take(); $rx0=[long](Get-State $srv2).RxBytes
    $to=New-Object Net.IPEndPoint ([Net.IPAddress]::Parse('198.51.100.99')),4500; for($i=0;$i -lt 300;$i++){ [void]$u.Send($say,$say.Length,$to); if($i % 20 -eq 0){ Start-Sleep -Milliseconds 100 } }
    Start-Sleep 12; $got2=[long](Get-State $srv2).RxBytes-$rx0; $big2=@([YumRelayTwo]::Take() | Where-Object { $_.Length -ge $say.Length }).Count
    $only=($big2 -ge 270 -and $got2 -ge 0 -and $got2 -lt $sum/10)
    Check $only 'control: a server that expects another address does not take these packets' ('{0} of them reached it, its count grew by {1}' -f $big2,$got2)
    Check ($only -and $got1 -ge $sum) 'What comes out of the VPN carries the VPN address, not the address of this PC' ('the server that takes only the VPN address counted {0} for {1} bytes sent' -f $got1,$sum)
}catch{ Check $false 'the test ran to its end' $_.Exception.Message }
finally{
    if($u){ $u.Close() }; foreach($x in $cli,$srv,$cli2,$srv2){ Stop-Service -Name ('YumTunnel$'+$x) -Force -ErrorAction SilentlyContinue }
    try{ [YumRelay]::Stop() }catch{}; try{ [YumRelayTwo]::Stop() }catch{}
    foreach($f in @($add)+@([IO.Directory]::GetFiles($Out,'*.conf'))){ try{ [IO.File]::Delete($f) }catch{} }
    Say ('VpnEncrypted5293: {0} check(s) failed.' -f $script:Fail); [IO.File]::WriteAllLines((Join-Path $Out 'result.txt'),$lines)
}
if($script:Fail){ exit 1 }; exit 0
