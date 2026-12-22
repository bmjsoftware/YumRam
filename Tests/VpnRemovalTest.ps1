#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-048): removing a VPN tunnel says what really happened, and an internet block that stayed is not forgotten.
# Made-up results and markers in a temporary folder; no service, tunnel or firewall is touched.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
. (Join-Path $repo 'UI\SecurityPage.ps1')
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('yum-vpnrem-'+[guid]::NewGuid().ToString('N').Substring(0,8))
$status=Join-Path $tmp 'VpnStatus'; [void][IO.Directory]::CreateDirectory($status); [void][IO.Directory]::CreateDirectory((Join-Path $tmp 'Vpn'))
$savedDir=$script:Yum.ConfigDirectory; $savedFile=$script:Yum.ConfigFile
try{
    $script:Yum.ConfigDirectory=$tmp; $script:Yum.ConfigFile=Join-Path $tmp 'config.json'
    $script:There=$false; $script:UnblockWorks=$true; $script:Unblocks=0; $script:Forgot=0
    function Get-YumVpnStatusFolder { $status }
    function Get-YumWireGuardListPath { Join-Path $tmp 'list.json' }
    function Get-Service { param($Name,$ErrorAction) if($script:There -and $Name -like 'YumTunnel*'){ return [pscustomobject]@{Name=$Name;Status='Running'} }; throw 'no service' }
    function Invoke-YumVpnUnblockStopped { $script:Unblocks++; if($script:UnblockWorks){ Remove-Item -LiteralPath (Join-Path $status 'yum-x.session') -Force }; $true }
    function Test-YumWarpTunnel { param($Tunnel) [string]$Tunnel.Provider -eq 'warp' }
    function Remove-YumWarpRegistration { $script:Forgot++ }
    function Update-YumWireGuardRows { param($State) }
    function Show-YumToast { param($Text,$Kind,$Seconds) }
    function Start-YumSecurityJob { param([hashtable]$State,[scriptblock]$Work,$Argument,[scriptblock]$Done,[switch]$Quiet,[string[]]$More) $r=& $Work $Argument; & $Done $State $r }
    $t=[pscustomobject]@{Name='yum-x';Label='Office';Provider='warp'}
    $go={ param($Result,[bool]$Marker=$false,[bool]$There=$false,[bool]$Works=$true)
        Save-YumWireGuardList -Items @([pscustomobject]@{Name='yum-x';Label='Office'},[pscustomobject]@{Name='yum-y';Label='Other'})
        $m=Join-Path $status 'yum-x.session'; if($Marker){ [IO.File]::WriteAllText($m,'bootid=1') }elseif([IO.File]::Exists($m)){ [IO.File]::Delete($m) }
        $script:There=$There; $script:UnblockWorks=$Works; $script:Unblocks=0; $script:Forgot=0
        $st=@{WgPending=$t;Ui=@{Details=[pscustomobject]@{Text=''}}}
        $first=[string](Complete-YumVpnRemoval -State $st -Tunnel $t -Result $Result)
        [pscustomobject]@{First=$first;Last=[string]$st.Ui.Details.Text;Listed=(@(Get-YumWireGuardList | ForEach-Object { [string]$_.Name }) -contains 'yum-x');Other=(@(Get-YumWireGuardList | ForEach-Object { [string]$_.Name }) -contains 'yum-y')} }
    $ok=[pscustomobject]@{Ok=$true;Errors=@()}; $bad=[pscustomobject]@{Ok=$false;Errors=@('The VPN''s internet block could not be removed: busy')}

    $r=& $go $ok; Assert-That ($r.First -eq 'VPN tunnel removed.' -and -not $r.Listed -and $r.Other -and $script:Forgot -eq 1 -and $script:Unblocks -eq 0) ('All well: {0}' -f $r.First)
    $r=& $go $null; Assert-That ($r.First -match 'permission was not given' -and $r.Listed -and $script:Forgot -eq 0) 'No permission: nothing changes.'
    $r=& $go ([pscustomobject]@{Ok=$false;Errors=@('It did not start.');NotRun=$true}); Assert-That ($r.First -eq 'Not removed: It did not start.' -and $r.Listed) 'The step did not run: nothing changes.'
    $r=& $go $bad $false $true; Assert-That ($r.First -match '^Not removed: the tunnel is still on this PC' -and $r.Listed -and $script:Forgot -eq 0) ('Its service is still there: {0}' -f $r.First)
    $r=& $go $ok $false $true; Assert-That ($r.First -match 'Restart the PC and try again' -and $r.Listed) 'Still there without a reason: it says what to do.'
    $r=& $go $bad $true; Assert-That ($script:Unblocks -eq 1 -and $r.Last -eq 'VPN tunnel and its internet block removed.' -and -not $r.Listed -and $script:Forgot -eq 1) ('The block stayed: YUMRAM removes it: {0}' -f $r.Last)
    $r=& $go $bad $true $false $false; Assert-That ($script:Unblocks -eq 1 -and $r.Last -match 'internet block is still there' -and $r.Last -match 'Restart the PC and open YUMRAM' -and $r.Listed -and $script:Forgot -eq 0) ('It can''t be removed now: said, and the tunnel stays listed: {0}' -f $r.Last)
    $r=& $go ([pscustomobject]@{Ok=$false;Errors=@('A file is in use.')}); Assert-That ($r.First -match 'not everything went well: A file is in use' -and -not $r.Listed) 'A smaller problem is said too.'

    # The promise "it removes the block then": YUMRAM's look after the next Windows start finds the listed tunnel.
    [void](& $go $bad $true $false $false); $script:Unblocks=0; $script:UnblockWorks=$true; $script:Yum['VpnBootCleanupDone']=$false
    function Get-YumWindowsBootId { [long]2 }
    Invoke-YumVpnBootCleanupFallback; Assert-That ($script:Unblocks -eq 1 -and -not (Test-YumTunnelSessionMarker -Name 'yum-x')) 'After a restart the block goes.'

    # The page uses it, for "Remove this tunnel" and for taking a left-over line off the list.
    $sp=[IO.File]::ReadAllText((Join-Path $repo 'UI\SecurityPage.ps1'))
    Assert-That (@([regex]::Matches($sp,'Complete-YumVpnRemoval -State \$')).Count -eq 2 -and $sp -match "'wgforget' \{[^\r\n]*Test-YumTunnelSessionMarker") 'Both ways out use it.'
    Assert-That ((Complete-YumVpnBlockRemoval -Tunnel $t -Still $true) -match 'websites may not load') 'It says what you would notice.'
    Assert-That (-not (Test-YumVpnServiceThere -Name 'yum-x')) 'No service.'; Remove-YumVpnListEntry -Tunnel $t

    # The uninstaller: the real line from its source, run against the temporary folder.
    $cs=[IO.File]::ReadAllText((Join-Path $repo 'Launcher\YumramLauncher.cs'))
    $line=[regex]::Match($cs,'"(\$names=@\(Get-Service[^\r\n]*?)\\n" \+').Groups[1].Value; Assert-That ($line -ne '') 'The uninstaller''s line is found.'
    foreach($f in 'Vpn\yum-a.conf','VpnStatus\yum-b.session','VpnStatus\yum-a.json'){ [IO.File]::WriteAllText((Join-Path $tmp $f),'x') }
    $names=& { $ErrorActionPreference='SilentlyContinue'; $pd=$tmp; function Get-Service { param($Name) }; . ([scriptblock]::Create($line)); $names }
    Assert-That ((@($names | Sort-Object) -join ',') -eq 'yum-a,yum-b') ('The uninstaller unblocks: {0}' -f (@($names) -join ','))
} finally { $script:Yum.ConfigDirectory=$savedDir; $script:Yum.ConfigFile=$savedFile; Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'VpnRemovalTest passed: removed, not removed and "the block is still there" are told apart, and nothing is forgotten.'
