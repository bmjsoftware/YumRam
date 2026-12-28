#requires -Version 5.1
# YUMRAM QA (28 Dec 2026): a look at Windows itself. Does Windows' own command that sets DNS back to automatic also remove IPv6 DNS
# servers that a person entered? GitHub's machines only. Nothing of YUMRAM runs. Documentation addresses only (RFC 3849).
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted'){ Write-Host 'This runs only on a GitHub Actions machine.'; exit 2 }
$idx=(Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Sort-Object { [int]$_.RouteMetric+[int]$_.InterfaceMetric } | Select-Object -First 1).InterfaceIndex
$guid=[string](Get-NetAdapter -InterfaceIndex $idx).InterfaceGuid
function Entered([string]$Part){ $k=Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$Part\Parameters\Interfaces\$guid" -ErrorAction SilentlyContinue; if($k -and $k.PSObject.Properties['NameServer']){ return ([string]$k.NameServer).Trim() }; return '' }
function Both{ return ('IPv4 {0}, IPv6 {1}' -f $(if(Entered 'Tcpip'){'entered'}else{'automatic'}),$(if(Entered 'Tcpip6'){'entered'}else{'automatic'})) }
$l=@()
try{
    $l+='start: '+(Both)
    Set-DnsClientServerAddress -InterfaceIndex $idx -ServerAddresses '2001:db8::53'; Start-Sleep 1; $l+='a person enters one IPv6 server: '+(Both)
    if(-not (Entered 'Tcpip6')){ throw 'NOT RUN: the IPv6 server was not entered' }
    Set-DnsClientServerAddress -InterfaceIndex $idx -ServerAddresses '1.1.1.1','1.0.0.1'; Start-Sleep 1; $l+='two IPv4 servers set: '+(Both); $kept=[bool](Entered 'Tcpip6')
    Set-DnsClientServerAddress -InterfaceIndex $idx -ResetServerAddresses; Start-Sleep 1; $l+='reset: '+(Both); $left=[bool](Entered 'Tcpip6')
    $l+=('RESULT: setting IPv4 leaves the IPv6 server: {0}; the reset leaves it: {1}' -f $kept,$left)
    # The narrower way: only IPv4.
    Set-DnsClientServerAddress -InterfaceIndex $idx -ServerAddresses '2001:db8::53'; Set-DnsClientServerAddress -InterfaceIndex $idx -ServerAddresses '1.1.1.1','1.0.0.1'; Start-Sleep 1
    $l+='set again: '+(Both)
    try{ Get-DnsClientServerAddress -InterfaceIndex $idx -AddressFamily IPv4 | Set-DnsClientServerAddress -ResetServerAddresses; Start-Sleep 1; $l+='reset given only the IPv4 entry: '+(Both) }catch{ $l+='reset given only the IPv4 entry: not possible' }
}catch{ $l+=[string]$_.Exception.Message }
finally{ Set-DnsClientServerAddress -InterfaceIndex $idx -ResetServerAddresses -ErrorAction SilentlyContinue }
$n=0; foreach($s in $l){ $n++; Write-Host "::notice title=R$n::$s" }
