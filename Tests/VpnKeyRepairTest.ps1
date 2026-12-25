#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.8 (CEO, the owner's dead free VPN): a failed free-VPN swap in 5.28.6 left a config whose key Cloudflare had been
# told to forget - every handshake was dropped. Checked here without administrator, driver or network:
#   1. fault injection: a step fails after the new config was written -> the old config (and options) are back and
#      the result says so (ConfNew false); a failed put-back is reported (ConfNew true), never swallowed;
#   2. the swap keeps the Cloudflare device whose key is in the config on disk (old one when restored, new one when not);
#   3. the key ID: the engine and YUMRAM compute the same ID; a config running with another key is "KeyMismatch"
#      (daily check) / repaired on Connect; unknown never counts; a device file learns its ID with its date kept.
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$checks=0; function Pass { $script:checks++ }
$tmp=Join-Path $env:TEMP ('yumram-vpnkey-test-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
try{
    # ---------------------------------------------------------------- 1. admin helper: fault injection
    . (Join-Path $repoRoot 'Core\Admin\VpnAdmin.ps1')
    $ErrorActionPreference='Stop'
    $script:VpnRoot=Join-Path $tmp 'Vpn'; New-Item -ItemType Directory -Path $script:VpnRoot -Force | Out-Null
    $Name='yum-Test-VPN'
    $conf=Join-Path $script:VpnRoot ($Name+'.conf'); $opt=Join-Path $script:VpnRoot ($Name+'.options')
    $oldText="[Interface]`r`nPrivateKey = OLD`r`n"; $newText="[Interface]`r`nPrivateKey = NEW`r`n"
    function Reset-TestFiles { [IO.File]::WriteAllText($conf,$oldText); [IO.File]::WriteAllText($opt,"AllowLan=false`r`nKillSwitch=true`r`n") }
    $script:FailRestore=$false
    function Add-VpnOwnTunnel { param([string]$Text) [IO.File]::WriteAllText($conf,$Text); [IO.File]::WriteAllText($opt,"AllowLan=true`r`nKillSwitch=true`r`n"); throw 'Windows did not add the tunnel service: test fault' }
    $realWrite=${function:Write-VpnFile}
    function Write-VpnFile { param([string]$Path,[byte[]]$Bytes) if($script:FailRestore){ throw 'disk says no' }; & $realWrite -Path $Path -Bytes $Bytes }

    Reset-TestFiles
    $r=Invoke-VpnAddKeepingOld -Text $newText -Own
    Assert-That ([IO.File]::ReadAllText($conf) -eq $oldText -and [IO.File]::ReadAllText($opt) -match 'AllowLan=false') 'A step fails after the new config was written: the old config and options are back.'; Pass
    Assert-That (-not $r.ConfNew -and @($r.Errors).Count -eq 1 -and @($r.Errors)[0] -match 'test fault') ('The result says the old config is on disk and names the failure: {0}' -f (@($r.Errors) -join ' | ')); Pass

    Reset-TestFiles; $script:FailRestore=$true
    $r=Invoke-VpnAddKeepingOld -Text $newText -Own
    Assert-That ($r.ConfNew -and (@($r.Errors) -join ' ') -match 'could not be put back') 'The put-back fails: reported, and the result says the NEW config stayed.'; Pass
    $script:FailRestore=$false

    function Add-VpnOwnTunnel { param([string]$Text) [IO.File]::WriteAllText($conf,$Text); 'NoAnswer' }
    Reset-TestFiles
    $r=Invoke-VpnAddKeepingOld -Text $newText -Own
    Assert-That ($r.ConfNew -and $r.State -eq 'NoAnswer' -and -not @($r.Errors).Count) 'Added (even without an answer yet): the new config is on disk.'; Pass
    $adm=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Admin\VpnAdmin.ps1'))
    Assert-That ($adm -match 'Write-VpnResult -Ok \(\$err\.Count -eq 0\) -Errors \$err -State \(\[string\]\$state\) -ConfNew \$confNew' -and $adm -notmatch 'Write-VpnFile -Path \$confPath -Bytes \$old \}catch\{\}') 'The helper reports ConfNew to YUMRAM and no longer swallows a failed put-back.'; Pass

    # ---------------------------------------------------------------- 2. the swap keeps the device that matches the disk
    $ErrorActionPreference='Stop'
    $script:Yum=@{ConfigDirectory=$tmp;Config=@{Version='5.28.8-test'}}
    . (Join-Path $repoRoot 'Core\YumVpn.ps1')
    $script:ApiCalls=New-Object System.Collections.ArrayList
    $script:RegAnswer=$null
    function Invoke-YumWarpApi { param([string]$Method,[string]$Path,$Body,[string]$Token) [void]$script:ApiCalls.Add(('{0} {1}' -f $Method,$Path)); return $script:RegAnswer }
    $oldAcc=[pscustomobject]@{Id='old-device';Token='t-old';KeyId='AAAAAAAAAAAA'}; $newAcc=[pscustomobject]@{Id='new-device';Token='t-new';KeyId='BBBBBBBBBBBB'}
    $t0=[datetime]::SpecifyKind([datetime]'2026-12-06T08:47:29',[DateTimeKind]::Utc)

    Save-YumWarpAccount -Account $newAcc
    $script:ApiCalls.Clear(); Complete-YumWarpSwap -Conf ([pscustomobject]@{Old=$oldAcc;OldTime=$t0;New=$newAcc}) -Installed $false
    $a=Get-YumWarpAccount
    Assert-That (@($script:ApiCalls) -join ';' -eq 'Delete /reg/new-device' -and $a.Id -eq 'old-device' -and [string]$a.KeyId -eq 'AAAAAAAAAAAA' -and [IO.File]::GetLastWriteTimeUtc((Get-YumWarpAccountPath)) -eq $t0) 'Old config put back: the new device is removed, the old one (with its key ID and date) is kept.'; Pass

    Save-YumWarpAccount -Account $newAcc
    $script:ApiCalls.Clear(); Complete-YumWarpSwap -Conf ([pscustomobject]@{Old=$oldAcc;OldTime=$t0;New=$newAcc}) -Installed $true
    $a=Get-YumWarpAccount
    Assert-That (@($script:ApiCalls) -join ';' -eq 'Delete /reg/old-device' -and $a.Id -eq 'new-device') 'New config on disk: the old device is removed, the new one is kept - never a config whose device was deleted.'; Pass
    $sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
    Assert-That ($sp -match '\$onDisk=\(\$ok -or \(\$addRes -and \$addRes\.PSObject\.Properties\[''ConfNew''\] -and \[bool\]\$addRes\.ConfNew\)\)' -and $sp -match 'Complete-YumWarpSwap -Conf \$a\.Conf -Installed \(\[bool\]\$a\.OnDisk\)' -and $sp -match '& \$cb \$st \(\[bool\]\(\$res -and \$res\.Ok\)\) \$res') 'The page tells the swap which config is on disk (the helper''s ConfNew).'; Pass

    # ---------------------------------------------------------------- 3. key ID: engine = YUMRAM; mismatch found and repaired
    $src=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\VpnTunnel.cs'))
    if(-not ('YumVpn.Blob' -as [type])){ Add-Type -TypeDefinition $src -ReferencedAssemblies System.ServiceProcess }
    $pub=New-Object byte[] 32; for($i=0;$i -lt 32;$i++){ $pub[$i]=[byte](7*$i+3) }
    $b64=[Convert]::ToBase64String($pub)
    function Get-EngineKeyId([byte[]]$Key){ $argv=New-Object object[] 1; $argv[0]=$Key; [string][YumVpn.Tunnel].GetMethod('KeyId',[Reflection.BindingFlags]'NonPublic,Static').Invoke($null,$argv) }
    $engineId=Get-EngineKeyId $pub
    Assert-That ($engineId -match '^[0-9A-F]{12}$' -and $engineId -eq (Get-YumWarpKeyId -PublicKey $b64) -and $engineId -ne $b64.Substring(0,12)) 'The engine and YUMRAM compute the same 12-character key ID (a hash, not the key).'; Pass
    Assert-That ((Get-EngineKeyId (New-Object byte[] 32)) -eq '' -and $src -match '\\"KeyId\\":\\"\{11\}\\"' -and $src -match 'Array\.Clear\(itf\.PrivateKey') 'No key yet = no ID; the engine writes KeyId to its status and wipes the private key it read back.'; Pass

    $status=Join-Path $tmp 'VpnStatus'; New-Item -ItemType Directory -Path $status -Force | Out-Null
    function Get-YumVpnStatusFolder { $status }
    function Get-YumWireGuardTunnelName { param([string]$FileName) 'yum-Test-VPN' }
    function Set-EngineKeyId([string]$Id){ [IO.File]::WriteAllText((Join-Path $status 'yum-Test-VPN.json'),('{{"Name":"yum-Test-VPN","State":"Connecting","KeyId":"{0}"}}' -f $Id)) }
    Save-YumWarpAccount -Account ([pscustomobject]@{Id='dev';Token='tok';KeyId=$engineId})
    Set-EngineKeyId $engineId
    Assert-That ((Get-YumWarpEngineKeyId) -eq $engineId -and -not (Test-YumWarpKeyMismatch)) 'The engine''s status is read; the config runs with the registered key: no repair.'; Pass
    Set-EngineKeyId '0123456789AB'
    Assert-That (Test-YumWarpKeyMismatch) 'The config runs with another key: found without any network.'; Pass
    Set-EngineKeyId ''
    Assert-That (-not (Test-YumWarpKeyMismatch)) 'The engine has not reported its key yet: never repaired on a guess.'; Pass

    # A device file from before 5.28.8 (no key ID), as on the owner's PC: the daily check learns the registered key's ID,
    # keeps the file's date, and reports the mismatch.
    Save-YumWarpAccount -Account ([pscustomobject]@{Id='dev';Token='tok'}) -Time $t0
    Set-EngineKeyId '0123456789AB'
    $script:RegAnswer=[pscustomobject]@{id='dev';key=$b64;warp_enabled=$true}
    $res=Test-YumWarpRegistration
    $a=Get-YumWarpAccount
    Assert-That ($res -eq 'KeyMismatch' -and [string]$a.KeyId -eq $engineId -and [IO.File]::GetLastWriteTimeUtc((Get-YumWarpAccountPath)) -eq $t0) ('Daily check on an old device file: KeyMismatch, the key ID is learned, the date kept (got {0}).' -f $res); Pass
    Set-EngineKeyId $engineId
    Assert-That ((Test-YumWarpRegistration) -eq 'Ok') 'Same key on both sides: Ok.'; Pass
    Set-EngineKeyId ''
    Assert-That ((Test-YumWarpRegistration) -eq 'Unknown') 'CEO: the engine has not said which key it runs with - never reported healthy (Unknown).'; Pass
    Set-EngineKeyId $engineId

    # The engine a tunnel runs: added with an older YumTunnel.exe = updated on Connect (the free VPN through its repair).
    $script:Yum.Root=$repoRoot
    Assert-That ((Get-YumShippedEngineBuild) -eq [YumVpn.Tunnel]::EngineBuild -and [YumVpn.Tunnel]::EngineBuild) 'YUMRAM reads the engine build it ships from the engine''s own source.'; Pass
    [IO.File]::WriteAllText((Join-Path $status 'yum-Test-VPN.json'),'{"Name":"yum-Test-VPN","State":"Connecting"}')
    Assert-That (Test-YumVpnEngineOutdated -Name 'yum-Test-VPN') 'A status without "Engine" (an older YumTunnel.exe): outdated.'; Pass
    [IO.File]::WriteAllText((Join-Path $status 'yum-Test-VPN.json'),('{{"Name":"yum-Test-VPN","State":"Connected","Engine":"{0}"}}' -f [YumVpn.Tunnel]::EngineBuild))
    Assert-That (-not (Test-YumVpnEngineOutdated -Name 'yum-Test-VPN') -and -not (Test-YumVpnEngineOutdated -Name 'never-ran')) 'The shipped engine, or no status at all (never run, WireGuard app): not outdated.'; Pass
    [IO.File]::WriteAllText((Join-Path $status 'yum-Test-VPN.json'),'{"Name":"yum-Test-VPN","State":"Connected","Engine":"99.0.0.1"}')
    Assert-That (-not (Test-YumVpnEngineOutdated -Name 'yum-Test-VPN')) 'QA: a NEWER engine (YUMRAM rolled back) is not outdated - never put back by a prompt.'; Pass
    [IO.File]::WriteAllText((Join-Path $status 'yum-Test-VPN.json'),'{"Name":"yum-Test-VPN","State":"Connected","Engine":"5.28.8.2"}')
    Assert-That (Test-YumVpnEngineOutdated -Name 'yum-Test-VPN') 'An older engine (5.28.8.2) is outdated.'; Pass
    # 5.29.3 (Q-127): an old engine in use is said on the VPN page and after an automatic connect. The text names the IPv6 ping, so it is
    # looked at again when the engine changes (the build below). 5.29.3.2: still true for every older engine that was published.
    $kt=[pscustomobject]@{Name='yum-Test-VPN';KillSwitch=$true}
    Assert-That ((Get-YumVpnOldEngineText -Tunnel $kt) -match '^YUMRAM''s VPN part needs an update\. Until then, an IPv6 ping can go past the VPN .* Press Disconnect, then Connect' -and [YumVpn.Tunnel]::EngineBuild -eq '5.29.3.2') 'An old engine in use: what it means and what to press.'; Pass
    Assert-That ((Get-YumVpnOldEngineText -Tunnel ([pscustomobject]@{Name='yum-Test-VPN';KillSwitch=$false})) -eq '' -and (Get-YumVpnOldEngineText -Tunnel $null) -eq '' -and (Get-YumVpnOldEngineText -Tunnel ([pscustomobject]@{Name='never-ran';KillSwitch=$true})) -eq '') 'Without the kill switch, without a tunnel or without a status: nothing is said.'; Pass
    [IO.File]::WriteAllText((Join-Path $status 'yum-Test-VPN.json'),('{{"Name":"yum-Test-VPN","State":"Connected","Engine":"{0}"}}' -f [YumVpn.Tunnel]::EngineBuild))
    Assert-That ((Get-YumVpnOldEngineText -Tunnel $kt) -eq '') 'The shipped engine in use: nothing is said.'; Pass
    $sq=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
    Assert-That ([regex]::Matches($sq,'Get-YumVpnOldEngineText -Tunnel').Count -eq 3 -and $sq.Contains('if(-not $c){ $State[''EngineUpdateAsked'']=$false }') -and $sq.Contains('VPN part needs an update. Click here to see what to do.''}else{''''})) -Warning:([bool]$oldPart)')) 'Both VPN views and the open-Wi-Fi notice say it, and after Disconnect the next Connect asks again.'; Pass
    $adm=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Admin\VpnAdmin.ps1')); $wg=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\WireGuard.ps1'))
    # 5.28.9 (GitHub #61): plus, for a tunnel added before 5.28.9, this account's service rights again (now with CR, the reconnect control).
    Assert-That ($adm -match "(?s)'UpdateEngine' \{\s*Install-VpnEngine -Source \`$EngineFile -Hash \`$EngineHash; \`$state='Updated'.*?Set-VpnServiceAccess -Service \`$svc -UserSid \`$UserSid.*?Set-VpnServiceSid -Service \`$svc\s*Install-VpnUnblockService -Source \(Join-Path \`$script:VpnRoot 'YumTunnel\.exe'\) -Hash \`$EngineHash" -and $adm -match "'UpdateEngineKeep' \{ Update-VpnEngineKeepingBlock; \`$state='Updated' \}" -and $wg -match "ValidateSet\('Add','AddWireGuard','Remove','UpdateEngine','UpdateEngineKeep','RepairFreeVpn','RemoveLeftBlock'\)" -and $wg -match "Start-YumVpnAdmin -Action \`$\(if\(\`$KeepBlock\)\{'UpdateEngineKeep'\}else\{'UpdateEngine'\}\) -Parameters @\{Name=\`$Name;EngineFile=\`$ef;EngineHash=") 'The engine update is the hash-checked install of the shipped YumTunnel.exe (the account''s service rights again, its own SID, the unblock service); "Update VPN and reconnect" is UpdateEngineKeep.'; Pass
    # 5.28.9 (CEO, GitHub #61): the order that keeps the block through the swap.
    $fk=[regex]::Match($adm,'(?s)function Update-VpnEngineKeepingBlock \{.*?\n\}').Value
    $order=@('Copy-VpnEngineChecked','Install-VpnUnblockService','Set-VpnServiceSid','Register-VpnBootCleanup','--block {0}','.protect','Stop-VpnTunnelForUpdate','[IO.File]::Move($new,$exe)','start= auto','Start-Service') | ForEach-Object { $fk.IndexOf($_) }; $order+=$fk.LastIndexOf('Unregister-VpnBootCleanup')
    Assert-That ($fk -and @($order | Where-Object { $_ -lt 0 }).Count -eq 0 -and (($order -join ',') -eq ((@($order | Sort-Object)) -join ','))) ('The update keeps the block: check, unblock service, own SID, start-up task, lasting block, mark, stop, swap, start with Windows, start, task gone (positions {0}).' -f ($order -join ',')); Pass
    Assert-That ($adm -match "control `"\{0\}`" 129" -and $adm -match "\[version\]\(Get-VpnTunnelEngine -N \`$N\) -ge \[version\]'5\.28\.9\.1'" -and $adm -match 'Stop-VpnTunnelForUpdate -N \$r\.Name\.Substring\(10\)') 'An engine 5.28.9.1+ is stopped for an update with control 129 (it keeps its block); older ones plainly.'; Pass

    . (Join-Path $repoRoot 'Core\WireGuard.ps1'); function Get-YumVpnStatusFolder { $status }
    # "Update VPN and reconnect" only for YUMRAM's engine from before 5.28.9.1, not while it is Blocked.
    [IO.File]::WriteAllText((Join-Path $status 'yum-Test-VPN.json'),'{"Name":"yum-Test-VPN","State":"Connected","Engine":"5.28.8.1"}')
    $tu=[pscustomobject]@{Name='yum-Test-VPN';Engine='YUMRAM';Blocked=$false}
    Assert-That (Test-YumVpnUpdateToReconnect -Tunnel $tu) 'An engine from before 5.28.9.1: "Update VPN and reconnect".'; Pass
    Assert-That (-not (Test-YumVpnUpdateToReconnect -Tunnel ([pscustomobject]@{Name='yum-Test-VPN';Engine='YUMRAM';Blocked=$true})) -and -not (Test-YumVpnUpdateToReconnect -Tunnel ([pscustomobject]@{Name='yum-Test-VPN';Engine='WireGuard'})) -and -not (Test-YumVpnUpdateToReconnect -Tunnel $null)) 'Not for a Blocked tunnel, the WireGuard app, or nothing.'; Pass
    [IO.File]::WriteAllText((Join-Path $status 'yum-Test-VPN.json'),('{{"Name":"yum-Test-VPN","State":"Connected","Engine":"{0}"}}' -f [YumVpn.Tunnel]::EngineBuild))
    Assert-That (-not (Test-YumVpnUpdateToReconnect -Tunnel $tu)) 'The shipped engine reconnects in place: plain Reconnect.'; Pass

    # Session markers and the cleanup at YUMRAM's start (only a marker from an EARLIER Windows start, engine stopped).
    Assert-That ((Get-YumWindowsBootId) -is [long]) 'Windows'' start counter is read (or -1).'; Pass
    Assert-That (-not (Test-YumTunnelSessionMarker -Name 'yum-Test-VPN') -and (Get-YumTunnelSessionBootId -Name 'yum-Test-VPN') -eq -1) 'No marker: nothing.'; Pass
    [IO.File]::WriteAllText((Join-Path $status 'yum-Test-VPN.session'),'bootid=249 time=2026-12-13T10:00:00Z boot=1 up=2')
    Assert-That ((Test-YumTunnelSessionMarker -Name 'yum-Test-VPN') -and (Get-YumTunnelSessionBootId -Name 'yum-Test-VPN') -eq 249) 'The marker and its Windows start are read.'; Pass
    function Get-YumWireGuardList { @([pscustomobject]@{Name='yum-Test-VPN';Engine='YUMRAM'},[pscustomobject]@{Name='never-ran';Engine='YUMRAM'}) }
    $realUnblock=${function:Invoke-YumVpnUnblockStopped}; $script:UnblockRuns=0; function Invoke-YumVpnUnblockStopped { $script:UnblockRuns++; $true }
    function Get-YumWindowsBootId { [long]249 }
    $script:Yum['VpnBootCleanupDone']=$null; Invoke-YumVpnBootCleanupFallback
    Assert-That ($script:UnblockRuns -eq 0) 'A marker from THIS Windows start: no automatic action (a crash restart may be on its way).'; Pass
    function Get-YumWindowsBootId { [long]250 }
    $script:Yum['VpnBootCleanupDone']=$null; Invoke-YumVpnBootCleanupFallback; Invoke-YumVpnBootCleanupFallback
    Assert-That ($script:UnblockRuns -eq 1) 'A marker from an earlier Windows start with the engine stopped: the unblock service once per YUMRAM start.'; Pass
    [IO.File]::Delete((Join-Path $status 'yum-Test-VPN.session'))
    $script:Yum['VpnBootCleanupDone']=$null; Invoke-YumVpnBootCleanupFallback
    Assert-That ($script:UnblockRuns -eq 1) 'No marker: no automatic action.'; Pass
    Set-Item -Path Function:\Invoke-YumVpnUnblockStopped -Value $realUnblock
    if(-not (Get-Service -Name 'YumTunnelUnblock' -ErrorAction SilentlyContinue)){ Assert-That (-not (Invoke-YumVpnUnblockStopped -WaitSeconds 1)) 'Without the unblock service: reported, nothing thrown.'; Pass }
    Assert-That ($sp -match "-not \`$State\['EngineUpdateAsked'\] -and \(Test-YumVpnEngineOutdated" -and $sp -match 'Start-YumVpnEngineUpdate -Name' -and $sp -notmatch 'Test-YumWarpKeyMismatch\) -or \(Test-YumVpnEngineOutdated' -and $sp -match "Details\.Text='YUMRAM needs Windows'' permission once to update its VPN part\.'; try\{ \`$ui\.Details\.Dispatcher\.Invoke" -and $sp -match "Invoke-YumSecurityAction -State \`$st -Action 'wgconnect'") 'CEO: an older engine gets the plain engine update (no new Cloudflare device), said in plain words before Windows'' prompt, then Connect goes ahead.'; Pass
    Assert-That ($sp -match "if\(\`$\(try\{ \[bool\]\(Test-YumWarpKeyMismatch\) \}catch\{ \`$false \}\)\)\{ \`$st\['WarpKeyFixNow'\]=\`$true" -and $sp -match "if\(\`$st\['WarpKeyFixNow'\]\)\{ \`$st\['WarpKeyFixNow'\]=\`$null; \`$st\['WarpKeyStale'\]=\`$true; try\{ Invoke-YumSecurityAction -State \`$st -Action 'warpfix'") 'A connect that fails with a key Cloudflare does not know is repaired right away (new device only then).'; Pass
    Assert-That ($sp -match "\`$st\['WarpKeyStale'\]=\`$true; try\{ Invoke-YumSecurityAction" -and $sp -match "if\(\`$stale\)\{'Your free VPN''s key was out of date; YUMRAM repairs it now - Windows asks for permission once\.'\}") 'CEO: that second prompt says why, so it does not look like a repeat.'; Pass
    $src2=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\VpnTunnel.cs'))
    Assert-That ($src2 -match '\\"Engine\\":\\"\{12\}\\"' -and $src2 -match 'keyId, EngineBuild(, listenPort)?\);') 'The engine writes its build to its status.'; Pass
    Assert-That ($sp -match "-and \(\[string\]\`$script:Yum\['WarpHealth'\] -eq 'NoAnswer' -or \(Test-YumWarpKeyMismatch\)\)\)\{ Invoke-YumSecurityAction -State \`$State -Action 'warpfix'") 'Connect repairs a config with a key Cloudflare does not know (one Windows prompt), before trying it again.'; Pass
    Assert-That ($sp -match "if\(\`$res -eq 'KeyMismatch'\)\{ \`$script:Yum\['WarpHealth'\]='NoAnswer'; Set-YumWarpNeedsRepair \`$true" -and $sp -match "Config\['WarpNeedsRepair'\] -and -not \`$script:Yum\['WarpHealth'\]\)\{ \`$script:Yum\['WarpHealth'\]='NoAnswer'" -and ([regex]::Matches($sp,'Set-YumWarpNeedsRepair \$false')).Count -ge 2) 'The daily check''s KeyMismatch and a no-answer are kept in the settings (survive a restart) and cleared once it works.'; Pass
}finally{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
Write-Host ('VpnKeyRepairTest passed ({0} checks).' -f $checks)
