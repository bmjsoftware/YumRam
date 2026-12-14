#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.4 (GitHub #14): adding and removing VPN tunnels as administrator runs only the fixed, hash-checked helper
# Core\Admin\VpnAdmin.ps1. No script is generated or written to TEMP, nothing is compiled as administrator, and the
# private key never lies in a plain-text file. The helper re-checks the config strictly, secures every folder it
# writes (taking over folders someone else made, removing links without following them), sets the service's account
# and rights explicitly and reads them back.
# Part 1 runs as a normal user (GitHub and local). Part 2 (-Elevated, as administrator) uses a TEST folder in
# ProgramData and a TEST service (never started) and removes both; the real VPN folders and tunnels are not touched.
param([switch]$Elevated,[string]$ResultFile)
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
$out=New-Object System.Collections.Generic.List[string]
function Note([string]$t){ $out.Add($t); Write-Host $t }
$helper=Join-Path $repoRoot 'Core\Admin\VpnAdmin.ps1'
$helperText=[IO.File]::ReadAllText($helper)
# The helper's functions, loaded without running it (it only acts when given -Action).
. $helper
$me=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$k1='yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk='; $k2='xTIBA5rboUvnH4htodjb6e697QjLERt1NAB4mZqp8Dg='
$good="[Interface]`r`nPrivateKey = $k1`r`nAddress = 10.2.0.2/32, fd00::2/128`r`nDNS = 10.2.0.1`r`nMTU = 1280`r`n`r`n[Peer]`r`nPublicKey = $k2`r`nAllowedIPs = 0.0.0.0/0, ::/0`r`nEndpoint = 1.2.3.4:51820`r`nPersistentKeepalive = 25`r`n"
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('yum-vpnadmin-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
try{
if(-not $Elevated){
    # 1. The helper: fixed file, nothing compiled, Windows' folders and tools only, never deletes the user's files.
    $e=$null; [void][Management.Automation.Language.Parser]::ParseInput($helperText,[ref]$null,[ref]$e)
    Assert-That (@($e).Count -eq 0) ('The helper parses: {0}' -f (@($e) -join '; '))
    Assert-That ($helperText -notmatch 'Add-Type -TypeDefinition' -and $helperText -notmatch 'OutputAssembly' -and $helperText -notmatch 'csc\.exe') 'Nothing is compiled as administrator.'
    Assert-That ($helperText -notmatch '\$env:(TEMP|TMP|ProgramData|ProgramFiles|SystemRoot|windir|PROCESSOR_ARCHITECTURE|PATH)\b') 'No folder or tool is taken from environment variables (they can be set by any program).'
    Assert-That ($helperText -notmatch 'Remove-Item' -and $helperText -notmatch 'Delete\(\$Staging' -and $helperText -notmatch 'Delete\(\$Source') 'The helper never deletes files in folders the user controls (no Remove-Item; the sealed settings are deleted by YUMRAM).'
    Assert-That ($helperText -notmatch '(?m)^[^#]*&\s*sc\.exe' -and $helperText -notmatch '(?m)^[^#]*&\s*icacls' -and $helperText -match "Join-Path \`$script:VpnSys 'sc\.exe'") 'Windows tools are run by full path.'
    Assert-That ($helperText -match 'obj= LocalSystem' -and $helperText -match 'Get-VpnServiceProblem') 'The service account is set explicitly and read back.'
    Assert-That ($helperText -match 'https://download\.wireguard\.com/wireguard-nt/' -and $helperText -notmatch 'param\([^)]*\$Index') 'The driver download address is fixed in the helper (not a parameter).'
    Note 'Helper contents: OK'

    # 2. The strict config check is the same text in YUMRAM and in the helper, and refuses what it should.
    $fa=[Management.Automation.Language.Parser]::ParseFile($helper,[ref]$null,[ref]$null).Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Test-YumWgConfigText' },$true)
    $fw=[Management.Automation.Language.Parser]::ParseFile((Join-Path $repoRoot 'Core\WireGuard.ps1'),[ref]$null,[ref]$null).Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Test-YumWgConfigText' },$true)
    Assert-That ($null -ne $fa -and $null -ne $fw -and ($fa.Extent.Text -replace "`r","") -ceq ($fw.Extent.Text -replace "`r","")) 'The config check in Core\WireGuard.ps1 and in the helper is the same text.'
    Assert-That (@(Test-YumWgConfigText -Text $good).Count -eq 0) ('A normal config passes: {0}' -f ((Test-YumWgConfigText -Text $good) -join ' '))
    $cases=[ordered]@{
        'PostUp command'=($good -replace 'MTU = 1280',"MTU = 1280`r`nPostUp = powershell -c evil")
        'PreDown command'=($good -replace 'MTU = 1280',"MTU = 1280`r`npredown = calc")
        'unknown setting (Table)'=($good -replace 'MTU = 1280',"Table = off")
        'unknown setting (SaveConfig)'=($good -replace 'MTU = 1280',"SaveConfig = true")
        'unknown section'=($good+"[Evil]`r`nX = 1`r`n")
        'setting outside a section'=("Foo = 1`r`n"+$good)
        'second [Interface]'=($good+"[Interface]`r`nPrivateKey = $k1`r`n")
        'duplicate key'=($good -replace 'MTU = 1280',"MTU = 1280`r`nMTU = 1400")
        'damaged private key'=($good -replace [regex]::Escape($k1),'short')
        'damaged public key'=($good -replace [regex]::Escape($k2),'AAAA')
        'bad port'=($good -replace '1.2.3.4:51820','1.2.3.4:70000')
        'endpoint with spaces'=($good -replace '1.2.3.4:51820','1.2.3.4 ; calc:51820')
        'bad prefix'=($good -replace '10.2.0.2/32','10.2.0.2/40')
        'bad DNS'=($good -replace 'DNS = 10.2.0.1','DNS = 10.2.0.1, $(calc)')
        'bad MTU'=($good -replace 'MTU = 1280','MTU = 99')
        'no AllowedIPs'=($good -replace 'AllowedIPs = 0.0.0.0/0, ::/0','')
        'too big'=($good+('#'*70000))
        'binary'=($good+[char]0)
        'junk'='hello world'
    }
    foreach($c in $cases.Keys){
        $p=@(Test-YumWgConfigText -Text $cases[$c])
        Assert-That ($p.Count -gt 0) ('Refused: {0}' -f $c)
        Assert-That (-not (ConvertFrom-YumWireGuardConfig -Text $cases[$c]).Valid) ('YUMRAM refuses it before Windows asks: {0}' -f $c)
    }
    Assert-That (@(Test-YumWgConfigText -Text ($good -replace '1.2.3.4:51820','engage.cloudflareclient.com:2408')).Count -eq 0 -and @(Test-YumWgConfigText -Text ($good -replace '1.2.3.4:51820','[2606:4700:d0::a29f:c001]:2408')).Count -eq 0) 'Host-name and IPv6 servers pass.'
    $warp=New-YumWarpConfigText -PrivateKey $k1 -Warp ([pscustomobject]@{V4='172.16.0.2';V6='2606:4700:110::1';PeerKey=$k2;Endpoint='engage.cloudflareclient.com:2408'})
    Assert-That (@(Test-YumWgConfigText -Text $warp).Count -eq 0) ('The free VPN''s own config passes: {0}' -f ((Test-YumWgConfigText -Text $warp) -join ' '))
    foreach($n in 'yum-NL-FREE-1-udp','yum-YUMRAM-Free-VPN'){ Assert-That (Test-VpnTunnelName $n) ('Tunnel name allowed: {0}' -f $n) }
    foreach($n in '','..\..\x','a b','x"y',('a'*33),'yum-x;calc'){ Assert-That (-not (Test-VpnTunnelName $n)) ('Tunnel name refused: {0}' -f $n) }
    Note ('Config check: OK ({0} bad configs refused)' -f $cases.Count)

    # 3. The config travels sealed for this account (DPAPI + one-time key) with its hash - never as plain text.
    $old=Join-Path (Get-YumVpnStagingFolder) 'leftover-from-5283.conf'; [IO.File]::WriteAllText($old,"PrivateKey = $k1")
    $st=New-YumVpnStaging -Text $good
    Assert-That (-not [IO.File]::Exists($old)) 'Plain-text configs left by older versions are removed.'
    $raw=[IO.File]::ReadAllText($st.Path)
    Assert-That ($raw -notmatch [regex]::Escape($k1) -and $raw -notmatch 'PrivateKey' -and $raw -notmatch 'Interface') 'The staged settings are sealed (no key, no text).'
    $acl=[IO.Directory]::GetAccessControl((Split-Path $st.Path))
    $sids=@($acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]) | ForEach-Object { [string]$_.IdentityReference.Value } | Select-Object -Unique)
    Assert-That ($acl.AreAccessRulesProtected -and @($sids | Where-Object { $_ -notin @($me,'S-1-5-18','S-1-5-32-544') }).Count -eq 0) ('The staging folder is for this account, SYSTEM and administrators only: {0}' -f ($sids -join ', '))
    Assert-That ((Read-VpnStaging -Path $st.Path -Hash $st.Hash -Entropy $st.Entropy) -ceq $good) 'The helper unseals exactly the checked text.'
    $threw=''; try{ [void](Read-VpnStaging -Path $st.Path -Hash ('0'*64) -Entropy $st.Entropy) }catch{ $threw=$_.Exception.Message }
    Assert-That ($threw -match 'changed after YUMRAM checked') 'Settings that do not match the hash are refused.'
    $threw=''; try{ [void](Read-VpnStaging -Path $st.Path -Hash $st.Hash -Entropy ([Convert]::ToBase64String((New-Object byte[] 32)))) }catch{ $threw=$_.Exception.Message }
    Assert-That ($threw -match 'could not be read') 'Without the one-time key the settings cannot be unsealed.'
    $st2=New-YumVpnStaging -Text ($good -replace '10.2.0.1','10.9.9.9')   # a swap: other valid sealed settings under the expected name
    Copy-Item -LiteralPath $st2.Path -Destination $st.Path -Force
    $threw=''; try{ [void](Read-VpnStaging -Path $st.Path -Hash $st.Hash -Entropy $st.Entropy) }catch{ $threw=$_.Exception.Message }
    Assert-That ([bool]$threw) 'Settings swapped after the check are refused.'
    Remove-YumVpnStaging -Job ([pscustomobject]@{Staging=$st.Path}); Remove-YumVpnStaging -Job ([pscustomobject]@{Staging=$st2.Path})
    Assert-That (-not [IO.File]::Exists($st.Path) -and -not [IO.File]::Exists($st2.Path)) 'YUMRAM deletes the sealed settings itself.'
    Note 'Sealed transfer: OK'

    # 4. The administrator command runs only the exact helper bytes it checked, with the parameters as sent.
    $fake=Join-Path $tmp 'root'; New-Item -ItemType Directory (Join-Path $fake 'Core\Admin') -Force | Out-Null
    $probe=Join-Path $fake 'Core\Admin\Probe.ps1'; $pout=Join-Path $tmp 'probe.json'
    [IO.File]::WriteAllText($probe,("param([string]`$A,[string]`$B,[string]`$Out)`r`n[IO.File]::WriteAllText(`$Out,(ConvertTo-Json -InputObject ([pscustomobject]@{A=`$A;B=`$B;M=`$env:PSModulePath}) -Compress))`r`nexit 0`r`n"),(New-Object Text.UTF8Encoding $true))
    $weird='it''s "quoted" & spaced; $(calc) `n é'
    $p=Start-YumVerifiedAdminScript -Name 'Probe.ps1' -Root $fake -Parameters @{A=$weird;B='plain';Out=$pout} -NoElevate
    $p.WaitForExit(30000) | Out-Null
    Assert-That ($p.ExitCode -eq 0 -and [IO.File]::Exists($pout)) ('The checked helper ran (exit {0}).' -f $p.ExitCode)
    $pj=[IO.File]::ReadAllText($pout) | ConvertFrom-Json
    Assert-That ($pj.A -ceq $weird -and $pj.B -ceq 'plain') ('Parameters arrive exactly as sent: {0}' -f $pj.A)
    Assert-That ($pj.M -eq (Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\Modules')) 'Only Windows'' own PowerShell modules can load.'
    Remove-Item -LiteralPath $pout -Force
    $bytes=[IO.File]::ReadAllBytes($probe); $sha=[Security.Cryptography.SHA256]::Create(); $h=[BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','')
    $cmd=Get-YumAdminScriptCommand -File $probe -Hash $h -Parameters @{A='x';B='y';Out=$pout}
    [IO.File]::AppendAllText($probe,"`r`n[IO.File]::WriteAllText(`$Out,'SWAPPED')`r`n")   # changed while Windows' prompt would be open
    $ps=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
    $p2=Start-Process -FilePath $ps -ArgumentList @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-WindowStyle','Hidden','-Command',('"{0}"' -f $cmd)) -WindowStyle Hidden -PassThru
    $p2.WaitForExit(30000) | Out-Null
    Assert-That ($p2.ExitCode -eq 87 -and -not [IO.File]::Exists($pout)) ('A helper changed after the check is not run (exit {0}).' -f $p2.ExitCode)
    $res=Read-YumVpnAdminResult -Job ([pscustomobject]@{ResultFile=(Join-Path $tmp 'none.json');Proc=$p2})
    Assert-That ($res.NotRun -and (@($res.Errors) -join ' ') -match 'changed after YUMRAM checked it') 'The page says why nothing was done.'
    $threw=$false; try{ [void](Start-YumVerifiedAdminScript -Name '..\..\x.ps1' -NoElevate) }catch{ $threw=$true }
    Assert-That $threw 'Only helpers in Core\Admin can be started.'
    Note 'Checked start: OK'

    # 5. Service rights: this account may query, start and stop - never change, delete or re-permission.
    $sddl=Get-VpnServiceSddl -Current 'D:(A;;CCLCSWRPWPDTLOCRRC;;;SY)(A;;CCDCLCSWRPWPDTLOCRSDRCWDWO;;;BA)(A;;CCDCLCSWRPWPDTLOCRSDRCWDWO;;;S-1-5-21-1-2-3-1001)S:(AU;FA;CCDCLCSWRPWPDTLOCRSDRCWDWO;;;WD)' -UserSid 'S-1-5-21-1-2-3-1001'
    Assert-That ($sddl -match '\(A;;CCLCRPWPLOCRRC;;;S-1-5-21-1-2-3-1001\)S:\(AU;FA;' -and $sddl -notmatch 'CCDCLCSWRPWPDTLOCRSDRCWDWO;;;S-1-5-21') 'The rights are set fresh (a wider entry for the account is dropped; 5.28.9: plus CR, the reconnect control) and the audit part is kept.'
    Assert-That (-not (Get-VpnSddlProblem -Sddl $sddl)) 'The new rights pass the check.'
    # 5.28.9 (QA review of TODO 318): only this account may send the tunnel its control codes (CR) - not every signed-in
    # user (IU) or service logon (SU). The check catches CR (or full rights) for anyone else.
    Assert-That ($sddl -match '\(A;;CCLCSWLORC;;;IU\)\(A;;CCLCSWLORC;;;SU\)' -and -not (Get-VpnControlProblem -Sddl $sddl -UserSid 'S-1-5-21-1-2-3-1001')) 'Signed-in users and service logons may look at the tunnel service, not send it control codes.'
    $rawSd=New-Object Security.AccessControl.RawSecurityDescriptor ($sddl.Substring(0,$sddl.IndexOf('S:')))
    $crFor={ param($sid) $m=0; foreach($a in @($rawSd.DiscretionaryAcl)){ if([string]$a.SecurityIdentifier.Value -eq $sid){ $m=$m -bor $a.AccessMask } }; ($m -band 0x100) -ne 0 }
    Assert-That ((& $crFor 'S-1-5-21-1-2-3-1001') -and -not (& $crFor 'S-1-5-4') -and -not (& $crFor 'S-1-5-6') -and -not (& $crFor 'S-1-5-21-1-2-3-1002')) 'CR (0x100): this account yes; IU, SU and another account no.'
    Assert-That ([bool](Get-VpnControlProblem -Sddl 'D:(A;;CCLCSWLOCRRC;;;IU)(A;;CCLCRPWPLOCRRC;;;S-1-5-21-1-2-3-1001)' -UserSid 'S-1-5-21-1-2-3-1001')) 'The rights of earlier versions (CR for IU) are caught.'
    Assert-That ([bool](Get-VpnControlProblem -Sddl 'D:(A;;CCLCRPWPLOCRRC;;;S-1-5-21-1-2-3-1002)' -UserSid 'S-1-5-21-1-2-3-1001') -and [bool](Get-VpnControlProblem -Sddl 'D:(A;;GA;;;BU)' -UserSid 'S-1-5-21-1-2-3-1001')) 'CR for another account, or full rights for Users, are caught.'
Assert-That ([bool](Get-VpnControlProblem -Sddl 'D:(A;;GX;;;IU)' -UserSid 'S-1-5-21-1-2-3-1001') -and [bool](Get-VpnControlProblem -Sddl 'D:(A;;GX;;;WD)' -UserSid 'S-1-5-21-1-2-3-1001') -and -not (Get-VpnControlProblem -Sddl 'D:(A;;GX;;;SY)(A;;GX;;;S-1-5-21-1-2-3-1001)' -UserSid 'S-1-5-21-1-2-3-1001')) 'GX (generic execute, which includes the service''s control codes) for anyone else is caught too.'
    $va=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Admin\VpnAdmin.ps1'))
    Assert-That (@(@([regex]::Matches($va,'Get-VpnServiceProblem -Service \$svc[^\r\n]*')) | Where-Object { $_.Value -notmatch '-UserSid \$UserSid' }).Count -eq 0 -and @([regex]::Matches($va,'Set-VpnServiceAccess -Service \$svc -UserSid \$UserSid')).Count -ge 4) 'Every place that sets the rights checks them with this account (existing tunnels get the fix on the next administrator step).'
    # 5.28.9 (CEO, GitHub #61): YumTunnelUnblock - this account may only look at, start and stop it.
    $usd=Get-VpnUnblockSddl -UserSid 'S-1-5-21-1-2-3-1001'
    Assert-That ($usd -match '\(A;;LCRPWPRC;;;S-1-5-21-1-2-3-1001\)$' -and -not (Get-VpnSddlProblem -Sddl $usd) -and $usd -notmatch ';;;(WD|BU|AU)\)') 'The unblock service: this account gets LC RP WP RC only; nobody else may start it.'
    $admT=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Admin\VpnAdmin.ps1'))
    Assert-That ($admT -match "Join-Path \`$script:VpnRoot 'YumUnblock\.exe'" -and $admT -match 'Copy-VpnEngineChecked -Source \$Source -Hash \$Hash -To \$tmp' -and $admT -match '--unblock-service' -and $admT -match 'obj= LocalSystem DisplayName= "YUMRAM VPN unblock"' -and $admT -match 'Get-VpnServiceProblem -Service \$svc -Image \$image -UserSid \$UserSid; if\(\$pr\)\{ throw \$pr \}\s*\}\s*function Set-VpnServiceSid') 'The unblock service runs its own hash-checked copy (an older engine never gets --unblock-service), as LocalSystem, checked after it was set.'
    Assert-That ($admT -match "'sidtype `"\{0\}`" unrestricted'" -and $admT -match '/SC ONSTART /RU SYSTEM /RL HIGHEST' -and $admT -match '--boot-cleanup \{0\}') 'Tunnel services get their own SID; the start-up safety task runs the admin-only copy as SYSTEM.'
    # 5.28.9.2 (probe65): YUMRAM's no-prompt start is the task \YUMRAM (Core\Elevation.ps1), so no YUMRAM task may sit in a
    # \YUMRAM\ folder - Windows cannot make it. The helper, the engine and the uninstaller use the same top-level name.
    $launT=[IO.File]::ReadAllText((Join-Path $repoRoot 'Launcher\YumramLauncher.cs'))
    Assert-That ($admT -match '/Create /F /TN "\\YUMRAM VPN boot cleanup \{0\}"' -and $admT -notmatch '/Create /F /TN "\\YUMRAM\\' -and $admT.Contains('foreach($tn in (''\YUMRAM VPN boot cleanup {0}'' -f $N),(''\YUMRAM\VPN boot cleanup {0}'' -f $N))') -and $admT.Contains('''/Delete /F /TN "{0}"'' -f $tn')) 'The start-up safety task has a top-level name, not a \YUMRAM\ folder; removing it also removes the 5.28.9.1 name.'
    $tunT=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\VpnTunnel.cs'))
    Assert-That ($launT.Contains('(''\\YUMRAM VPN boot cleanup ''+$n)') -and $tunT.Contains('return @"\YUMRAM VPN boot cleanup " + tunnel;')) 'The uninstaller and the engine use the same name.'
    Assert-That ([bool](Get-VpnSddlProblem -Sddl 'D:(A;;CCLCSWRPWPDTLOCRRC;;;SY)(A;;CCDCLCRPWP;;;S-1-5-21-1-2-3-1001)')) 'A user who may change the service is caught.'
    Assert-That ([bool](Get-VpnSddlProblem -Sddl 'D:(A;;WD;;;BU)') -and [bool](Get-VpnSddlProblem -Sddl 'D:(A;;GA;;;WD)') -and [bool](Get-VpnSddlProblem -Sddl 'D:(A;;SD;;;IU)')) 'Re-permission, full and delete rights for others are caught.'
    Assert-That (-not (Get-VpnSddlProblem -Sddl 'D:(A;;CCLCSWLOCRRC;;;IU)(A;;CCLCSWLOCRRC;;;SU)')) 'Looking at the service is fine.'
    Note 'Service rights: OK'

    # 5.28.9 (GitHub #61): Remove takes the tunnel's kill switch along (the engine's --unblock), its session marker only after.
    $adm=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Admin\VpnAdmin.ps1')); $cs=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\VpnTunnel.cs'))
    Assert-That ($adm -match "Invoke-VpnTool -File \`$exe -Arguments \('--unblock \{0\}' -f \`$N\)" -and $adm -match 'if\(\$unblocked\)\{ \$gone\+=\(Join-Path \$script:VpnStatus \(\$Name\+''\.session''\)\) \}') 'Remove unblocks with the admin-only engine and keeps the marker when that failed.'
    Assert-That ($adm -match [regex]::Escape("-cmatch '^[A-Za-z0-9_=+.-]{1,32}$'") -and $cs -match [regex]::Escape('@"\A[A-Za-z0-9_=+.-]{1,32}\z"')) 'The engine''s tools allow the same tunnel names as VpnAdmin.'
    Note 'Unblock on Remove: OK'

    # 6. Folders: only admin-owned, protected folders pass; the WireGuard app must be the signed one in Program Files.
    Assert-That ([bool](Get-VpnFolderProblem -Path $tmp)) 'A folder the user owns is not admin-only.'
    $fakeWg=Join-Path $tmp 'wireguard.exe'; [IO.File]::WriteAllText($fakeWg,'MZ')
    Assert-That (-not (Test-VpnWireGuardApp -Path $fakeWg) -and -not (Test-VpnWireGuardApp -Path 'wireguard.exe') -and -not (Test-VpnWireGuardApp -Path '')) 'A "wireguard.exe" outside Program Files, or unsigned, is never run as administrator.'
    Note 'Folder and app checks: OK'

    # 7. The engine ships prebuilt and matches its source; nothing on the page writes plain-text configs.
    $eng=Join-Path $repoRoot 'Core\YumTunnel.exe'
    Assert-That ([IO.File]::Exists($eng)) 'Core\YumTunnel.exe ships with YUMRAM.'
    [void][Reflection.AssemblyName]::GetAssemblyName($eng)
    $srcText=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\VpnTunnel.cs')) -replace "`r`n","`n"
    $srcHash=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($srcText))).Replace('-','')
    Assert-That (([IO.File]::ReadAllText((Join-Path $repoRoot 'Core\YumTunnel.source-sha256.txt'))).Trim() -eq $srcHash) 'Core\YumTunnel.exe was built from the current Core\VpnTunnel.cs (run Tools\Build-VpnEngine.ps1 after changing it).'
    $wg=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\WireGuard.ps1')); $yv=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\YumVpn.ps1')); $sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
    Assert-That ($wg -notmatch '-Verb RunAs' -and $yv -notmatch '-Verb RunAs' -and $sp -notmatch 'Start-YumWireGuardElevated') 'VPN administrator work goes only through the checked helper.'
    Assert-That ($yv -notmatch 'function New-YumVpnAddScript' -and $wg -notmatch 'function New-YumWireGuardAddScript' -and $wg -notmatch 'function Start-YumWireGuardElevated') 'The generated administrator scripts are gone.'
    $fwarp=[Management.Automation.Language.Parser]::ParseInput($yv,[ref]$null,[ref]$null).Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'New-YumWarpConfig' },$true)
    Assert-That ($null -ne $fwarp -and $fwarp.Extent.Text -notmatch 'WriteAllText\(\$f' -and $fwarp.Extent.Text -match 'Text=\(New-YumWarpConfigText') 'The free VPN''s config stays in memory (no plain-text temp file).'
    Assert-That ($sp -match 'Read-YumVpnAdminResult -Job \$j\.Job; Remove-YumVpnStaging -Job \$j\.Job' -and $sp -match "-Text \(\[string\]\`$r2\.Conf\.Text\)") 'The page reads the helper''s report and deletes the sealed settings itself.'
    $ln=[IO.File]::ReadAllText((Join-Path $repoRoot 'Launcher\YumramLauncher.cs'))
    Assert-That ($ln -match 'rd /s /q' -and $ln -notmatch 'Remove-Item -LiteralPath \$p -Recurse') 'Uninstall deletes the VPN folders without following links.'
    Assert-That (([IO.File]::ReadAllText((Join-Path $repoRoot 'Tools\Build-Release.ps1'))) -match "\`$include=@\('App','Config','Core','UI'\)") 'The release ships Core\Admin and Core\YumTunnel.exe.'
    Note 'Engine and wiring: OK'
    Write-Host 'VPN administrator safety test (normal user part) passed.'
}
else{
    # ---- Part 2: as administrator, with TEST folders in ProgramData and a TEST service.
    if(-not (Test-YumIsElevated)){ throw 'Run this part as administrator.' }
    $base=Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) ('YUMRAM-vpntest-'+[guid]::NewGuid().ToString('N').Substring(0,8))
    $svcName='YumTunnel$yum-selftest-'+[guid]::NewGuid().ToString('N').Substring(0,6)
    $ps=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
    $userTmp=Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) ('Temp\yum-vpn-user-'+[guid]::NewGuid().ToString('N'))
    function Invoke-AsUser([string]$Body,[string]$Arg){
        $scr=Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) ('Temp\yum-vpn-user-'+[guid]::NewGuid().ToString('N')+'.ps1')
        $res=$scr+'.txt'
        [IO.File]::WriteAllText($scr,("param(`$A,`$Out)`r`n`$r=@()`r`n"+$Body+"`r`n[IO.File]::WriteAllText(`$Out,(`$r -join ' '))`r`n"))
        [void](Start-YumAsDesktopUser -File $ps -Arguments ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}" -A "{1}" -Out "{2}"' -f $scr,$Arg,$res) -WorkingDirectory $env:SystemRoot)
        $deadline=(Get-Date).AddSeconds(60); while(-not (Test-Path $res) -and (Get-Date) -lt $deadline){ Start-Sleep -Milliseconds 300 }
        $t=if(Test-Path $res){ [IO.File]::ReadAllText($res) }else{ '(no result)' }
        Remove-Item -LiteralPath $scr,$res -Force -ErrorAction SilentlyContinue
        return $t
    }
    try{
        # A normal program prepares a trap: it makes the folder first (ProgramData allows that), puts a link in it to a
        # folder of its own, a file of its own, and makes the status folder a link.
        $prep=Invoke-AsUser -Arg ($base+'|'+$userTmp) -Body @'
$b,$t=$A -split '\|'
New-Item -ItemType Directory -Path $b,$t -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $t 'canary.txt'),'keep me')
New-Item -ItemType Directory -Path (Join-Path $b 'Vpn') -Force | Out-Null
& cmd.exe /d /c mklink /J (Join-Path $b 'Vpn\link') $t | Out-Null
[IO.File]::WriteAllText((Join-Path $b 'Vpn\planted.options'),'KillSwitch=false')
& cmd.exe /d /c mklink /J (Join-Path $b 'VpnStatus') $t | Out-Null
$r+=('vpn:'+[IO.Directory]::Exists((Join-Path $b 'Vpn\link'))); $r+=('status:'+[IO.Directory]::Exists((Join-Path $b 'VpnStatus')))
$r+=('elevated:'+(New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))
'@
        Note ('Prepared by a normal-rights program: {0}' -f $prep)
        Assert-That ($prep -match 'vpn:True' -and $prep -match 'status:True' -and $prep -match 'elevated:False') 'The trap was set up without administrator rights.'
        Assert-That ((Get-VpnOwnerSid -Path $base) -eq $me) 'The test folder is owned by the user (as an attacker''s would be).'

        Protect-VpnFolder -Path $base -UsersRead
        Protect-VpnFolder -Path (Join-Path $base 'Vpn')
        Protect-VpnFolder -Path (Join-Path $base 'VpnStatus') -UsersRead
        Assert-That ([IO.File]::Exists((Join-Path $userTmp 'canary.txt'))) 'The link was removed, not followed: the linked folder''s file is still there.'
        Assert-That (-not [IO.Directory]::Exists((Join-Path $base 'Vpn\link'))) 'The link inside the folder is gone.'
        Assert-That (-not (Test-VpnReparse (Join-Path $base 'VpnStatus'))) 'The status folder is a real folder now, not a link.'
        Assert-That ((Get-VpnOwnerSid -Path $userTmp) -eq $me -and [bool](Get-VpnFolderProblem -Path $userTmp)) 'The folder the link pointed to kept its owner and rights.'
        foreach($d in @(@($base,$true),@((Join-Path $base 'Vpn'),$false),@((Join-Path $base 'VpnStatus'),$true))){ $pr=Get-VpnFolderProblem -Path $d[0] -UsersRead:$d[1]; Assert-That (-not $pr) ('Secured: {0} {1}' -f $d[0],$pr) }
        Assert-That ((Get-VpnOwnerSid -Path (Join-Path $base 'Vpn\planted.options') -File) -eq 'S-1-5-32-544' -and -not (Get-VpnItemProblem -Path (Join-Path $base 'Vpn\planted.options') -IsDir $false)) 'A file the user put there first is taken over (owned by Administrators, only the folder''s rights).'
        Write-VpnFile -Path (Join-Path $base 'Vpn\yum-x.conf') -Bytes ([Text.Encoding]::UTF8.GetBytes($good))
        Write-VpnFile -Path (Join-Path $base 'VpnStatus\yum-x.json') -Bytes ([Text.Encoding]::UTF8.GetBytes('{"State":"Connected"}'))
        Assert-That ((Get-VpnOwnerSid -Path (Join-Path $base 'Vpn\yum-x.conf') -File) -eq 'S-1-5-32-544') 'Files YUMRAM writes are owned by Administrators.'
        Note 'Folders taken over and secured: OK'

        # Service: created exactly as the helper does (never started), rights set and read back.
        $exe=Join-Path $base 'Vpn\YumTunnel.exe'; $tn=$svcName.Substring(10)
        $r=Invoke-VpnSc ('create "{0}" type= own start= demand binPath= {1} obj= LocalSystem DisplayName= "YUMRAM VPN selftest"' -f $svcName,('"\"{0}\" {1}"' -f $exe,$tn))
        Assert-That ($r.Code -eq 0) ('Test service created: {0}' -f $r.Output)
        Set-VpnServiceAccess -Service $svcName -UserSid $me
        $pr=Get-VpnServiceProblem -Service $svcName -Image ('"{0}" {1}' -f $exe,$tn)
        Assert-That (-not $pr) ('The service reads back as set (quoted program path, LocalSystem, safe rights): {0}' -f $pr)
        Note ('Service read-back: OK ({0})' -f [string](Get-ItemProperty -LiteralPath ('HKLM:\SYSTEM\CurrentControlSet\Services\'+$svcName)).ImagePath)

        # What a normal-rights program can do now.
        $try=Invoke-AsUser -Arg ($base+'|'+$svcName) -Body @'
$b,$s=$A -split '\|'
try{ [IO.File]::WriteAllText((Join-Path $b 'Vpn\evil.dll'),'x'); $r+='newfile:CHANGED' }catch{ $r+='newfile:denied' }
try{ [IO.File]::AppendAllText((Join-Path $b 'Vpn\planted.options'),'x'); $r+='planted:CHANGED' }catch{ $r+='planted:denied' }
try{ [void][IO.File]::ReadAllText((Join-Path $b 'Vpn\yum-x.conf')); $r+='key:READ' }catch{ $r+='key:denied' }
try{ [IO.Directory]::Move((Join-Path $b 'Vpn'),(Join-Path $b 'Vpn2')); $r+='move:CHANGED' }catch{ $r+='move:denied' }
try{ New-Item -ItemType Directory -Path (Join-Path $b 'Other') -ErrorAction Stop | Out-Null; $r+='mkdir:CHANGED' }catch{ $r+='mkdir:denied' }
try{ [void][IO.File]::ReadAllText((Join-Path $b 'VpnStatus\yum-x.json')); $r+='status:read' }catch{ $r+='status:NOREAD' }
try{ [IO.File]::WriteAllText((Join-Path $b 'VpnStatus\yum-x.json'),'x'); $r+='statuswrite:CHANGED' }catch{ $r+='statuswrite:denied' }
$sc=Join-Path ([Environment]::SystemDirectory) 'sc.exe'
& $sc config $s binPath= 'C:\Windows\System32\calc.exe' | Out-Null; $r+=('config:'+$(if($LASTEXITCODE -eq 0){'CHANGED'}else{'denied'}))
& $sc sdset $s 'D:(A;;GA;;;WD)' | Out-Null; $r+=('sdset:'+$(if($LASTEXITCODE -eq 0){'CHANGED'}else{'denied'}))
& $sc delete $s | Out-Null; $r+=('svcdelete:'+$(if($LASTEXITCODE -eq 0){'CHANGED'}else{'denied'}))
& $sc qc $s | Out-Null; $r+=('query:'+$(if($LASTEXITCODE -eq 0){'ok'}else{'NOQUERY'}))
'@
        Note ('Normal-rights program: {0}' -f $try)
        Assert-That ($try -notmatch 'CHANGED' -and $try -notmatch 'READ\b' -and $try -match 'key:denied' -and $try -match 'config:denied' -and $try -match 'status:read' -and $try -match 'query:ok') 'A normal-rights program cannot add, change, move or read the VPN files, cannot change, re-permission or delete the service, and can still read the status and query the service.'
        Assert-That (-not (Get-VpnServiceProblem -Service $svcName -Image ('"{0}" {1}' -f $exe,$tn))) 'The service is unchanged after those attempts.'

        # Tamper checks: a wider right for the account, and another program path, are both caught.
        [void](Invoke-VpnSc ('sdset "{0}" "D:(A;;CCLCSWRPWPDTLOCRRC;;;SY)(A;;CCDCLCSWRPWPDTLOCRSDRCWDWO;;;BA)(A;;CCDCLCRPWPLORC;;;{1})"' -f $svcName,$me))
        Assert-That ([bool](Get-VpnServiceProblem -Service $svcName -Image ('"{0}" {1}' -f $exe,$tn))) 'A service the account may change is caught.'
        Set-VpnServiceAccess -Service $svcName -UserSid $me
        [void](Invoke-VpnSc ('config "{0}" binPath= "C:\Windows\System32\calc.exe"' -f $svcName))
        Assert-That ([bool](Get-VpnServiceProblem -Service $svcName -Image ('"{0}" {1}' -f $exe,$tn))) 'A service pointing at another program is caught.'
        Note 'Service tamper checks: OK'
        Note 'VPN administrator safety test (administrator part) passed.'
    }finally{
        try{ [void](Invoke-VpnSc ('delete "{0}"' -f $svcName)) }catch{}
        try{ if([IO.Directory]::Exists($base)){ & (Join-Path ([Environment]::SystemDirectory) 'cmd.exe') /d /c rd /s /q "$base" } }catch{}
        try{ if([IO.Directory]::Exists($userTmp)){ & (Join-Path ([Environment]::SystemDirectory) 'cmd.exe') /d /c rd /s /q "$userTmp" } }catch{}
    }
}
}catch{ Note ('FAILED: {0}' -f $_.Exception.Message); if($ResultFile){ [IO.File]::WriteAllText($ResultFile,($out -join "`r`n")) }; throw }
finally{ try{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }catch{} }
if($ResultFile){ [IO.File]::WriteAllText($ResultFile,($out -join "`r`n")) }
