#requires -Version 5.1
# QA 2026-12-22 (CEO decision: no cloud check = not checked = nothing published). Proves on a GitHub machine that
# Tools\Test-DefenderScan.ps1 refuses when Microsoft's cloud check cannot be reached. It blocks ONLY the cloud-check
# hosts (definition updates stay reachable) in this throwaway machine's hosts file, runs the gate, and expects a refusal
# that names the cloud. Never runs on a PC: it edits the hosts file.
# Use: powershell -File Tests\Ci\DefenderGateNoCloud.ps1 -Repo <checkout> -Known <folder with any small file>
param([Parameter(Mandatory=$true)][string]$Repo,[Parameter(Mandatory=$true)][string]$Known)
$ErrorActionPreference='Stop'
if([string]$env:GITHUB_ACTIONS -ne 'true'){ throw 'This runs only on a GitHub Actions machine, never on a PC.' }
$gate=Join-Path $Repo 'Tools\Test-DefenderScan.ps1'
$hosts=Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'; $saved=[IO.File]::ReadAllText($hosts)
# Defender's cloud-check (MAPS) hosts. The regional ones cover every region Microsoft documents.
$cloud=@('wdcp.microsoft.com','wdcpalt.microsoft.com')+@('unitedstates','europe','uk','australia','canada','asia','japan','india','swiss','germany','france','korea','brazil','southafrica','uae','norway','ussus1eastprod','ussus2westprod','ussus3eastprod','ussus4westprod' | ForEach-Object { "$_.cp.wd.microsoft.com" })
function Invoke-Native([scriptblock]$Call){ $e=$ErrorActionPreference; $ErrorActionPreference='Continue'; try{ return @(& $Call 2>&1 | ForEach-Object { [string]$_ }) }finally{ $ErrorActionPreference=$e } }   # 5.1: redirected stderr under Stop is an error
function Invoke-Gate{ $o=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $gate -Known $Known }; return [pscustomobject]@{Code=$LASTEXITCODE;Text=($o -join "`n")} }
$fail=0
try{
    # 1. Control: with the cloud reachable the gate runs (finds the test file, reports the known files).
    $a=Invoke-Gate
    $okA=($a.Code -eq 0 -and $a.Text -match 'Cloud check: reachable')
    Write-Host ('{0} N1 cloud reachable: exit {1}; "reachable" in the log {2}' -f $(if($okA){'PASS'}else{'FAIL'}),$a.Code,($a.Text -match 'Cloud check: reachable')); if(-not $okA){ $fail++; Write-Host $a.Text }
    # 2. Block the cloud hosts only, flush DNS, run the gate again.
    # Run #6: a hosts list alone did not hold (MAPS still connected). So first learn which names and addresses the cloud
    # check really uses on this machine (DNS cache after a fresh check), then block those names AND their addresses
    # (outbound firewall rule). Names that look like definition updates are never blocked (N3 checks that).
    & ipconfig.exe /flushdns | Out-Null
    [void](Invoke-Native { & (Join-Path $env:ProgramFiles 'Windows Defender\MpCmdRun.exe') -ValidateMapsConnection })
    $seen=@(Get-DnsClientCache -ErrorAction SilentlyContinue | Where-Object { [string]$_.Entry -match '(?i)(wd\.microsoft\.com|wdcp|wdcpalt|smartscreen|cp\.wd|mpsapi|wd-prod)' -and [string]$_.Entry -notmatch '(?i)update|download|definition' })
    $names=@($cloud+@($seen | ForEach-Object { [string]$_.Entry }) | Sort-Object -Unique)
    $ips=@($seen | Where-Object { $_.Type -in 1,28 -and $_.Data } | ForEach-Object { [string]$_.Data } | Sort-Object -Unique)
    Write-Host ('Cloud names seen: {0}; addresses: {1}' -f ((@($seen | ForEach-Object { [string]$_.Entry }) | Sort-Object -Unique) -join ', '),($ips -join ', '))
    Add-Content -LiteralPath $hosts -Value ("`r`n# QA no-cloud test`r`n"+(($names | ForEach-Object { "0.0.0.0 $_" }) -join "`r`n")) -Encoding ASCII
    if($ips.Count){ New-NetFirewallRule -DisplayName 'QA no-cloud test' -Direction Outbound -Action Block -RemoteAddress $ips | Out-Null }
    & ipconfig.exe /flushdns | Out-Null
    $v=Invoke-Native { & (Join-Path $env:ProgramFiles 'Windows Defender\MpCmdRun.exe') -ValidateMapsConnection }; Write-Host ('MAPS check with the block (exit {0}): {1}' -f $LASTEXITCODE,(($v | Select-Object -Last 2) -join ' '))
    $b=Invoke-Gate
    $blocked=($v -join ' ') -notmatch '(?i)successfully established'
    $okB=($b.Code -ne 0 -and $b.Text -match '(?i)cloud check could not be reached')
    if(-not $blocked){ Write-Host '::warning title=Defender gate without the cloud::N2 gave no result: the block did not hold on this machine, so the rule was not tried here.'; Write-Host 'INCONCLUSIVE N2: the block did not hold (MAPS still connected), so the gate''s cloud rule was not exercised.'; $fail++ }
    else{ Write-Host ('{0} N2 cloud blocked: exit {1}; refusal names the cloud {2}' -f $(if($okB){'PASS'}else{'FAIL'}),$b.Code,($b.Text -match '(?i)cloud check could not be reached')); if(-not $okB){ $fail++; Write-Host $b.Text } }
    # 3. The refusal must come from the cloud rule, not from a failed definition update (which would hide the test).
    $okC=($b.Text -notmatch "definitions could not be updated")
    Write-Host ('{0} N3 the definitions still updated with the block (the refusal is the cloud rule)' -f $(if($okC){'PASS'}else{'FAIL'})); if(-not $okC){ $fail++ }
}finally{
    [IO.File]::WriteAllText($hosts,$saved,[Text.Encoding]::ASCII); & ipconfig.exe /flushdns | Out-Null
    Get-NetFirewallRule -DisplayName 'QA no-cloud test' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
}
exit $fail
