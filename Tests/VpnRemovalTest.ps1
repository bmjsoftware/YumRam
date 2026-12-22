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
        $st=@{WgPending=[pscustomobject]@{Name='yum-y';Label='Other';Provider=''};Ui=@{Details=[pscustomobject]@{Text=''}}}
        $first=[string](Complete-YumVpnRemoval -State $st -Tunnel $t -Result $Result)
        [pscustomobject]@{First=$first;Last=[string]$st.Ui.Details.Text;Listed=(@(Get-YumWireGuardList | ForEach-Object { [string]$_.Name }) -contains 'yum-x');Other=(@(Get-YumWireGuardList | ForEach-Object { [string]$_.Name }) -contains 'yum-y')} }
    $ok=[pscustomobject]@{Ok=$true;Errors=@()}; $bad=[pscustomobject]@{Ok=$false;Errors=@('The VPN''s internet block could not be removed: busy')}

    $r=& $go $ok; Assert-That ($r.First -eq 'VPN tunnel removed.' -and -not $r.Listed -and $r.Other -and $script:Forgot -eq 1 -and $script:Unblocks -eq 0) ('All well: {0}' -f $r.First)
    $r=& $go $null; Assert-That ($r.First -match 'permission was not given' -and $r.Listed -and $script:Forgot -eq 0) 'No permission: nothing changes.'
    $r=& $go ([pscustomobject]@{Ok=$false;Errors=@('It did not start.');NotRun=$true}); Assert-That ($r.First -eq 'Not removed: It did not start.' -and $r.Listed) 'The step did not run: nothing changes.'
    $r=& $go $bad $false $true; Assert-That ($r.First -match '^Not removed: the tunnel is still on this PC' -and $r.Listed -and $script:Forgot -eq 0) ('Its service is still there: {0}' -f $r.First)
    $r=& $go $ok $false $true; Assert-That ($r.First -match 'Restart the PC and try again' -and $r.Listed) 'Still there without a reason: it says what to do.'
    $r=& $go $bad $true; Assert-That ($script:Unblocks -eq 1 -and $r.Last -eq 'VPN tunnel and its internet block removed.' -and -not $r.Listed -and $script:Forgot -eq 1) ('The block stayed: YUMRAM removes it: {0}' -f $r.Last)
    $r=& $go $bad $true $false $false; Assert-That ($script:Unblocks -eq 1 -and $r.Last -match 'internet block is still there' -and $r.Last -match 'Press Remove the block' -and $r.Listed -and $script:Forgot -eq 0) ('It can''t be removed now: said, and the tunnel stays listed: {0}' -f $r.Last)
    $r=& $go ([pscustomobject]@{Ok=$false;Errors=@('A file is in use.')}); Assert-That ($r.First -match 'not everything went well: A file is in use' -and -not $r.Listed) 'A smaller problem is said too.'

    # The promise "it removes the block then": YUMRAM's look after the next Windows start finds the listed tunnel.
    [void](& $go $bad $true $false $false); $script:Unblocks=0; $script:UnblockWorks=$true; $script:Yum['VpnBootCleanupDone']=$false
    function Get-YumWindowsBootId { [long]2 }
    Invoke-YumVpnBootCleanupFallback; Assert-That ($script:Unblocks -eq 1 -and -not (Test-YumTunnelSessionMarker -Name 'yum-x')) 'After a restart the block goes.'

    # QA (1): someone who removed the tunnel with 5.29.0 has only the marker left; it is not in the list. It is found, whatever
    # Windows start it is from (nothing can start that tunnel again), and when it can't be removed the page shows it.
    $m=Join-Path $status 'yum-x.session'; $script:There=$false
    foreach($boot in 'bootid=1','bootid=2','x'){
        Save-YumWireGuardList -Items @([pscustomobject]@{Name='yum-y';Label='Other'}); [IO.File]::WriteAllText($m,$boot); $script:Unblocks=0; $script:UnblockWorks=$true; $script:Yum['VpnBootCleanupDone']=$false
        Invoke-YumVpnBootCleanupFallback; Assert-That ($script:Unblocks -eq 1 -and -not [IO.File]::Exists($m) -and @(Get-YumWireGuardList).Count -eq 1) ('A left-over block outside the list goes ({0}).' -f $boot)
    }
    [IO.File]::WriteAllText($m,'bootid=2'); $script:UnblockWorks=$false; $script:Yum['VpnBootCleanupDone']=$false; Invoke-YumVpnBootCleanupFallback
    Assert-That (@(Get-YumWireGuardList | Where-Object { [string]$_.Name -eq 'yum-x' -and [string]$_.Engine -eq 'YUMRAM' }).Count -eq 1) 'It can''t be removed: the page gets a line for it.'
    Remove-YumWireGuardListItem -Name 'yum-y'   # a short made-up line; real ones have every field
    $rows=@(New-YumWireGuardRows | Where-Object { [string]$_.Action -eq 'wgforget' -and [string]$_.ActionText -eq 'Remove the block' }); Assert-That ($rows.Count -eq 1 -and [string]$rows[0].Text -match 'websites do not load') 'With the button Remove the block.'
    $script:There=$true; function Get-Service { param($Name,$ErrorAction) [pscustomobject]@{Name=$Name;Status='Running'} }
    Assert-That (@(Get-YumVpnLeftoverBlocks -Now 9).Count -eq 0) 'A running tunnel is never touched.'
    function Get-Service { param($Name,$ErrorAction) [pscustomobject]@{Name=$Name;Status='Stopped'} }
    Save-YumWireGuardList -Items @(); Assert-That (@(Get-YumVpnLeftoverBlocks -Now 2).Count -eq 0 -and @(Get-YumVpnLeftoverBlocks -Now 3).Count -eq 1) 'A tunnel with a service: only a block from an earlier Windows start.'
    function Get-Service { param($Name,$ErrorAction) throw 'no service' }
    $script:Yum['VpnBootCleanupDone']=$true; $script:Yum['VpnBootCleanupJob']=$null; Start-YumVpnBootCleanup; Assert-That ($null -eq $script:Yum['VpnBootCleanupJob']) 'Once per start.'
    [IO.File]::Delete($m)

    # QA: a block without a marker (5.29.0 uninstalled with the VPN on, then 5.29.3). Windows' answer decides, and only a real one.
    Assert-That ((ConvertTo-YumVpnFilterOwnerState -Code 0) -eq 'There' -and (ConvertTo-YumVpnFilterOwnerState -Code 5) -eq 'There' -and (ConvertTo-YumVpnFilterOwnerState -Code 2150760453) -eq 'None' -and (ConvertTo-YumVpnFilterOwnerState -Code ([uint32]::MaxValue)) -eq 'Unknown' -and (ConvertTo-YumVpnFilterOwnerState -Code 1722) -eq 'Unknown') 'Windows'' answers.'
    $guid=[regex]::Match([IO.File]::ReadAllText((Join-Path $repo 'Core\VpnTunnel.cs')),'Provider\s*=\s*new Guid\("([0-9a-fA-F-]{36})"\)').Groups[1].Value
    Assert-That ($guid -and (Get-Command Get-YumVpnFilterOwnerState).Definition.Contains("[guid]'"+$guid+"'")) ('It asks for the engine''s own name: {0}' -f $guid)
    Assert-That ((Get-YumVpnFilterOwnerState) -in 'There','None') 'Windows really answers, also without administrator rights.'
    Assert-That ((ConvertTo-YumVpnFilterOwnerState -Code ([YumWfpLook]::Provider([guid]'decc16ca-3f33-4346-be1e-8fb4ae0f3d62'))) -eq 'There' -and (ConvertTo-YumVpnFilterOwnerState -Code ([YumWfpLook]::Provider([guid]::NewGuid()))) -eq 'None') 'Something Windows has is found, something made up is not.'
    $script:Owner='There'; function Get-YumVpnFilterOwnerState { $script:Owner }
    $script:Svc=@(); function Get-Service { param($Name,$ErrorAction) if($Name -eq 'YumTunnel$*'){ if($script:Svc -contains 'broken'){ throw 'x' }; return @($script:Svc | Where-Object { $_ -like 'YumTunnel$*' } | ForEach-Object { [pscustomobject]@{Name=($_ -replace '!off$','');Status=$(if($_ -like '*!off'){'Stopped'}else{'Running'})} }) }; if($script:Svc -contains $Name){ return [pscustomobject]@{Name=$Name;Status='Stopped'} }; if([string]$ErrorAction -ne 'SilentlyContinue'){ throw 'no service' } }
    Assert-That ((Get-YumVpnLeftBlockState) -eq 'There') 'No tunnel, no marker, but Windows still has it: found.'
    $script:Svc=@('YumTunnel$yum-q'); Assert-That ((Get-YumVpnLeftBlockState) -eq 'None') 'With a running tunnel it is that tunnel''s own block: never touched.'
    $script:Svc=@('YumTunnel$yum-q!off'); Assert-That ((Get-YumVpnLeftBlockState) -eq 'There') 'Installed again and another VPN file added, not running: the old block is still found.'
    $script:Svc=@('YumTunnel$yum-q!off','YumTunnel$yum-r'); Assert-That ((Get-YumVpnLeftBlockState) -eq 'None') 'One of two is running: not touched.'
    $script:Svc=@('broken'); Assert-That ((Get-YumVpnLeftBlockState) -eq 'Unknown') 'Services can''t be read: not an answer.'
    $script:Svc=@(); [IO.File]::WriteAllText($m,'bootid=1'); Assert-That ((Get-YumVpnLeftBlockState) -eq 'None') 'With a marker the other look has it.'; [IO.File]::Delete($m)
    Save-YumWireGuardList -Items @(); $script:Unblocks=0
    foreach($c in @(@('There',@(),0,$true),@('There',@('YumTunnelUnblock'),1,$true),@('None',@('YumTunnelUnblock'),0,$false),@('Unknown',@('YumTunnelUnblock'),0,$false))){
        $script:Owner=$c[0]; $script:Svc=@($c[1]); $script:Unblocks=0; $script:Yum['VpnLeftBlock']=$false; $script:Yum['VpnBootCleanupDone']=$false
        function Invoke-YumVpnUnblockStopped { $script:Unblocks++; $true }
        Invoke-YumVpnBootCleanupFallback; Assert-That ($script:Unblocks -eq $c[2] -and [bool]$script:Yum['VpnLeftBlock'] -eq $c[3]) ('YUMRAM''s start: {0}, service {1}: {2} tries, shown {3}' -f $c[0],(@($c[1]).Count),$script:Unblocks,$script:Yum['VpnLeftBlock'])
    }
    $script:Owner='There'; $script:Svc=@('YumTunnelUnblock'); $script:Yum['VpnBootCleanupDone']=$false; function Invoke-YumVpnUnblockStopped { $script:Owner='None'; $true }
    Invoke-YumVpnBootCleanupFallback; Assert-That (-not $script:Yum['VpnLeftBlock']) 'The unblock service removed it: nothing to show.'
    $script:Owner='There'; $script:Svc=@(); $rows=@(New-YumWireGuardRows | Where-Object { [string]$_.Action -eq 'wgunblock' }); Assert-That ($rows.Count -eq 1 -and [string]$rows[0].ActionText -eq 'Remove the block' -and [string]$rows[0].Text -match 'Websites may not load') 'The page has a line with the button.'
    foreach($o in 'None','Unknown'){ $script:Owner=$o; Assert-That (@(New-YumWireGuardRows | Where-Object { [string]$_.Action -eq 'wgunblock' }).Count -eq 0) ('No line for: {0}' -f $o) }
    $script:Notes=@(); function Show-YumTrayNotice { param($Title,$Text,[switch]$Warning,$OnClick) $script:Notes+=$OnClick }
    $script:Yum['VpnLeftBlock']=$false; Show-YumVpnLeftBlockNotice; Assert-That ($script:Notes.Count -eq 0) 'Nothing left: no message.'
    $script:Yum['VpnLeftBlock']=$true; Show-YumVpnLeftBlockNotice; Assert-That (($script:Notes -join ',') -eq 'vpn') 'A block left: a message that opens the VPN page.'
    $good=[pscustomobject]@{Ok=$true;Errors=@()}; $fail=[pscustomobject]@{Ok=$false;Errors=@('It took too long.')}
    $script:Owner='None'; Assert-That ((Complete-YumVpnLeftBlockRemoval -Result $good) -match '^The internet block is removed' -and -not $script:Yum['VpnLeftBlock']) 'Gone.'
    $script:Owner='There'; Assert-That ((Complete-YumVpnLeftBlockRemoval -Result $good) -match '^The internet block is still there' -and (Complete-YumVpnLeftBlockRemoval -Result $fail) -match 'still there\. It took too long\.' -and $script:Yum['VpnLeftBlock']) 'The step said "done", but Windows still has it: not removed.'
    $script:Owner='Unknown'; Assert-That ((Complete-YumVpnLeftBlockRemoval -Result $good) -match 'could not check') 'No answer is not "removed".'
    Assert-That ((Complete-YumVpnLeftBlockRemoval -Result $null) -match 'permission was not given' -and (Complete-YumVpnLeftBlockRemoval -Result ([pscustomobject]@{Errors=@('Stopped.');NotRun=$true})) -eq 'Not removed: Stopped.') 'Refused, and not run.'
    function Start-YumVpnAdmin { param($Action,$Parameters,$Staging) $script:Act=$Action; $script:Par=$Parameters; 'job' }
    Assert-That ((Start-YumVpnLeftBlockRemoval) -eq 'job' -and $script:Act -eq 'RemoveLeftBlock' -and [string]$script:Par.EngineHash -match '^[0-9A-F]{64}$' -and [string]$script:Par.UserSid -like 'S-1-*') 'The button starts the administrator step with YUMRAM''s own engine.'
    # The administrator step itself, with stand-ins for Windows' services.
    $adm=[IO.File]::ReadAllText((Join-Path $repo 'Core\Admin\VpnAdmin.ps1')); $ast=[Management.Automation.Language.Parser]::ParseInput($adm,[ref]$null,[ref]$null)
    . ([scriptblock]::Create($ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Remove-VpnLeftBlock' },$true).Extent.Text))
    Assert-That ($adm -match "'RemoveLeftBlock' \{ Remove-VpnLeftBlock;") 'The administrator helper knows the request.'
    $script:VpnRoot=Join-Path $tmp 'Vpn'; $EngineFile='shipped'; $EngineHash='h'; $u=Join-Path $script:VpnRoot 'YumUnblock.exe'
    function Protect-VpnFolder { param($Path) }
    function Install-VpnUnblockService { param($Source,$Hash) $script:Did+='install'; $script:Svc+='YumTunnelUnblock'; [IO.File]::WriteAllText($u,'x') }
    function Invoke-VpnSc { param([string]$Arguments) $script:Did+=($Arguments -split ' ')[0]; [pscustomobject]@{Code=$(if($Arguments -like 'start*'){$script:StartCode}else{0});Output='refused'} }
    $script:Did=@(); $script:Svc=@(); $script:StartCode=0; Remove-VpnLeftBlock; Assert-That (($script:Did -join ',') -eq 'install,start,delete' -and -not [IO.File]::Exists($u)) ('Installed, run once, taken away: {0}' -f ($script:Did -join ','))
    $script:Did=@(); $script:Svc=@('YumTunnelUnblock'); Remove-VpnLeftBlock; Assert-That (($script:Did -join ',') -eq 'install,start' -and [IO.File]::Exists($u)) 'It was there before: it stays.'
    $script:Did=@(); $script:Svc=@(); $script:StartCode=5; $e=''; try{ Remove-VpnLeftBlock }catch{ $e=$_.Exception.Message }; Assert-That ($e -match 'did not start the VPN unblock service: refused' -and ($script:Did -join ',') -eq 'install,start,delete') 'It does not start: said, and nothing is left behind.'
    $script:Did=@(); $script:Svc=@('YumTunnel$yum-q'); $e=''; try{ Remove-VpnLeftBlock }catch{ $e=$_.Exception.Message }; Assert-That ($e -match 'VPN is running' -and $script:Did.Count -eq 0) 'A tunnel is running: nothing is touched.'
    $script:Did=@(); $script:Svc=@('YumTunnel$yum-q!off','YumTunnelUnblock'); $script:StartCode=0; Remove-VpnLeftBlock; Assert-That (($script:Did -join ',') -eq 'install,start') 'Only a stopped tunnel: the block goes, the service stays.'; [IO.File]::Delete($u)
    $script:Owner='None'; $script:Svc=@(); $script:StartCode=0; $script:Yum['VpnLeftBlock']=$false

    # QA (4): two administrator jobs at the same time: each gets its own result and its own tunnel (the real watcher).
    function Read-YumVpnAdminResult { param($Job) $Job.Result }
    function Remove-YumVpnStaging { param($Job) }
    function Start-YumVpnAdmin { param($Action,$Parameters,$Staging) $script:Par=$Parameters; $script:NextJob }
    function Find-YumWireGuard { '' }
    Save-YumWireGuardList -Items @([pscustomobject]@{Name='yum-x';Label='Office'},[pscustomobject]@{Name='yum-y';Label='Other'},[pscustomobject]@{Name='yum-z';Label='Third'})
    $st=@{Jobs=0;Ui=@{Details=[pscustomobject]@{Text=''}}}
    $j1=[pscustomobject]@{Proc=[pscustomobject]@{HasExited=$false};Result=$ok}; $j2=[pscustomobject]@{Proc=[pscustomobject]@{HasExited=$false};Result=$null}
    $script:NextJob=$j1; Start-YumVpnRemoval -State $st -Tunnel ([pscustomobject]@{Name='yum-x';Label='Office';Provider=''})
    $script:NextJob=$j2; Start-YumVpnRemoval -State $st -Tunnel ([pscustomobject]@{Name='yum-y';Label='Other';Provider=''})
    Assert-That ($st.Jobs -eq 2 -and [string]$script:Par.EngineHash -match '^[0-9A-F]{64}$') 'Both count as work, and YUMRAM''s own engine goes along.'
    $pump={ param([int]$Ms) $f=New-Object System.Windows.Threading.DispatcherFrame; $q=New-Object System.Windows.Threading.DispatcherTimer; $q.Interval=[TimeSpan]::FromMilliseconds($Ms); $q.Tag=$f; $q.Add_Tick({ param($s,$e) $s.Stop(); $s.Tag.Continue=$false }); $q.Start(); [System.Windows.Threading.Dispatcher]::PushFrame($f) }
    $j1.Proc.HasExited=$true; & $pump 1500
    $left=@(Get-YumWireGuardList | ForEach-Object { [string]$_.Name }) -join ','; Assert-That ($left -eq 'yum-y,yum-z' -and $st.Jobs -eq 1) ('The first one is done: only it leaves the list: {0}' -f $left)
    $j2.Proc.HasExited=$true; & $pump 1500
    $left=@(Get-YumWireGuardList | ForEach-Object { [string]$_.Name }) -join ','; Assert-That ($left -eq 'yum-y,yum-z' -and $st.Jobs -eq 0 -and $st.Ui.Details.Text -match 'permission was not given') 'The second one was refused: nothing leaves the list.'

    # QA (2): the administrator step without the engine. The real function, with a made-up engine and a temporary folder.
    $adm=[IO.File]::ReadAllText((Join-Path $repo 'Core\Admin\VpnAdmin.ps1')); $ast=[Management.Automation.Language.Parser]::ParseInput($adm,[ref]$null,[ref]$null)
    . ([scriptblock]::Create($ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-VpnUnblock' },$true).Extent.Text))
    $script:VpnRoot=Join-Path $tmp 'Vpn'; $script:VpnStatus=$status; $EngineFile='shipped'; $EngineHash='h'; $script:Codes=@{}; $script:Ran=@()
    function Test-VpnTunnelName { param($N) $true }
    function Get-VpnFolderProblem { param($Path) '' }
    function Get-VpnItemProblem { param($Path,$IsDir) '' }
    function Test-VpnReparse { param($Path) $false }
    function Protect-VpnFolder { param($Path) }
    function Copy-VpnEngineChecked { param($Source,$Hash,$To) if($script:NoShipped){ throw 'Reinstall YUMRAM.' }; [IO.File]::WriteAllText($To,'x') }
    function Invoke-VpnTool { param($File,$Arguments,$TimeoutSeconds) $k=[IO.Path]::GetFileName($File) -replace '-[0-9a-f]{8}',''; $script:Ran+=$k; [pscustomobject]@{Code=[int]$script:Codes[$k];Output='busy'} }
    $e1=Join-Path $script:VpnRoot 'YumTunnel.exe'; $e2=Join-Path $script:VpnRoot 'YumUnblock.exe'; $script:NoShipped=$false
    Assert-That ((Invoke-VpnUnblock -N 'yum-x') -eq '' -and $script:Ran.Count -eq 0) 'No engine and no marker: nothing to do.'
    [IO.File]::WriteAllText($m,'bootid=1')
    Assert-That ((Invoke-VpnUnblock -N 'yum-x') -eq '' -and ($script:Ran -join ',') -eq 'YumTunnel.exe' -and @([IO.Directory]::GetFiles($script:VpnRoot,'*.exe')).Count -eq 0) 'No engine but a block: a checked copy of YUMRAM''s own does it, and goes again.'
    $script:NoShipped=$true; Assert-That ((Invoke-VpnUnblock -N 'yum-x') -match 'could not be removed: Reinstall YUMRAM') 'No engine at all: said, never "done".'
    [IO.File]::WriteAllText($e2,'x'); $script:Ran=@(); Assert-That ((Invoke-VpnUnblock -N 'yum-x') -eq '' -and ($script:Ran -join ',') -eq 'YumUnblock.exe') 'The second copy of the engine does it.'
    [IO.File]::WriteAllText($e1,'x'); $script:Codes=@{'YumTunnel.exe'=2;'YumUnblock.exe'=1}; Assert-That ((Invoke-VpnUnblock -N 'yum-x') -match 'could not be removed: busy') 'Too old, then busy: not done.'
    [IO.File]::Delete($m); $script:Codes=@{'YumTunnel.exe'=2}; Assert-That ((Invoke-VpnUnblock -N 'yum-x') -eq '') 'An old engine without a marker: nothing to do.'
    [IO.File]::Delete($e1); [IO.File]::Delete($e2)

    # The page uses it, for "Remove this tunnel" and for a left-over block.
    $sp=[IO.File]::ReadAllText((Join-Path $repo 'UI\SecurityPage.ps1'))
    Assert-That ($sp -match "'wgunblock' \{\s*try\{ \`$job=Start-YumVpnLeftBlockRemoval \}" -and $sp -match 'EndInvoke\(\$bj\.Handle\) \}finally\{ \$p\.Dispose\(\) \}; Show-YumVpnLeftBlockNotice') 'The button and the message are connected.'
    Assert-That (@([regex]::Matches($sp,'Start-YumVpnRemoval -State \$')).Count -eq 2 -and $sp -match "'wgforget' \{[^\r\n]*Test-YumTunnelSessionMarker" -and $sp -notmatch 'WgPending') 'Both ways out use it, and nothing is kept for the whole page.'
    Assert-That ((Complete-YumVpnBlockRemoval -Tunnel $t -Still $true) -match 'websites may not load') 'It says what you would notice.'
    Assert-That (-not (Test-YumVpnServiceThere -Name 'yum-x')) 'No service.'; Remove-YumVpnListEntry -Tunnel $t

    # The uninstaller: the real line from its source, run against the temporary folder.
    $cs=[IO.File]::ReadAllText((Join-Path $repo 'Launcher\YumramLauncher.cs'))
    $line=[regex]::Match($cs,'"(\$names=@\(Get-Service[^\r\n]*?)\\n" \+').Groups[1].Value; Assert-That ($line -ne '') 'The uninstaller''s line is found.'
    foreach($f in 'Vpn\yum-a.conf','VpnStatus\yum-b.session','VpnStatus\yum-a.json'){ [IO.File]::WriteAllText((Join-Path $tmp $f),'x') }
    $names=& { $ErrorActionPreference='SilentlyContinue'; $pd=$tmp; function Get-Service { param($Name) }; . ([scriptblock]::Create($line)); $names }
    Assert-That ((@($names | Sort-Object) -join ',') -eq 'yum-a,yum-b') ('The uninstaller unblocks: {0}' -f (@($names) -join ','))
    # QA (3): its whole VPN step, in the temporary folder. Services, schtasks and the engine are stand-ins (small .cmd files).
    $part=[regex]::Match($cs,'(?s)internal const string VpnRemovalPart =(.*?);\r?\n\r?\n').Groups[1].Value
    $text=(@([regex]::Matches($part,'(?m)^\s*"((?:[^"\\]|\\.)*)"') | ForEach-Object { $_.Groups[1].Value }) -join '') -replace '\\n',"`n" -replace '\\"','"' -replace '\\\\','\'
    $perr=$null; [void][Management.Automation.Language.Parser]::ParseInput($text,[ref]$null,[ref]$perr); Assert-That ($text.Length -gt 2000 -and -not $perr) 'The step is found and has no mistake.'
    $sys=Join-Path $tmp 'sys'; [void][IO.Directory]::CreateDirectory($sys); $tasks=Join-Path $tmp 'tasks.txt'
    $text=$text.Replace("'schtasks.exe'","'schtasks.cmd'").Replace('$sys=[Environment]::SystemDirectory','$sys=$fakeSys').Replace("[Environment]::GetFolderPath('CommonApplicationData')",'$fakeData').Replace('YumTunnel.exe','YumTunnel.cmd').Replace('YumUnblock.exe','YumUnblock.cmd').Replace('Start-Sleep -Seconds 3','').Replace('(Join-Path $sys ''cmd.exe'')','(Join-Path ([Environment]::SystemDirectory) ''cmd.exe'')')
    [IO.File]::WriteAllText((Join-Path $sys 'schtasks.cmd'),('@echo %* >> "{0}"' -f $tasks)); $data=Join-Path $tmp 'data'
    $run={ param([int]$Code,[bool]$Engine=$true,[bool]$Marker=$true)
        if([IO.Directory]::Exists($data)){ [IO.Directory]::Delete($data,$true) }; if([IO.File]::Exists($tasks)){ [IO.File]::Delete($tasks) }
        foreach($d in 'Vpn','VpnStatus','Work'){ [void][IO.Directory]::CreateDirectory((Join-Path $data "YUMRAM\$d")) }
        [IO.File]::WriteAllText((Join-Path $data 'YUMRAM\Vpn\yum-a.conf'),'key'); [IO.File]::WriteAllText((Join-Path $data 'YUMRAM\VpnStatus\yum-a.json'),'x')
        if($Engine){ foreach($e in 'YumTunnel.cmd','YumUnblock.cmd'){ [IO.File]::WriteAllText((Join-Path $data "YUMRAM\Vpn\$e"),"@exit /b $Code") } }
        if($Marker){ [IO.File]::WriteAllText((Join-Path $data 'YUMRAM\VpnStatus\yum-a.session'),'bootid=1') }
        $err=''; try{ & { $fakeSys=$sys; $fakeData=$data; function Get-Service { param($Name) }; . ([scriptblock]::Create($text)) } | Out-Null }catch{ $err=$_.Exception.Message }
        [pscustomobject]@{Err=$err;Files=(@($(if([IO.Directory]::Exists($data)){ [IO.Directory]::GetFiles($data,'*','AllDirectories') }) | Where-Object { $_ } | ForEach-Object { [IO.Path]::GetFileName($_) } | Sort-Object) -join ',');Tasks=$(if([IO.File]::Exists($tasks)){[IO.File]::ReadAllText($tasks)}else{''})} }
    $r=& $run 0; Assert-That ($r.Err -eq '' -and $r.Files -eq '' -and $r.Tasks -notmatch '/Create') ('The block is gone: everything goes: {0} {1}' -f $r.Err,$r.Files)
    $r=& $run 1; Assert-That ($r.Err -match 'internet block is still there: yum-a' -and $r.Files -eq 'yum-a.session,YumTunnel.cmd,YumUnblock.cmd' -and $r.Tasks -match '/Create /F /TN "\\YUMRAM VPN boot cleanup yum-a" /SC ONSTART /RU SYSTEM' -and $r.Tasks -match '--boot-cleanup yum-a') ('The block stays: engine, marker and a task for the next start stay, the key goes: {0} | {1} | {2}' -f $r.Err,$r.Files,$r.Tasks)
    $r=& $run 2; Assert-That ($r.Err -match 'still there') 'An engine too old for it: not "done".'
    $r=& $run 2 $true $false; Assert-That ($r.Err -eq '' -and $r.Files -eq '') 'An old engine without a marker left no block.'
    $r=& $run 1 $true $false; Assert-That ($r.Files -match 'yum-a\.session') 'A failure without a marker writes one: the task at the next start needs it.'
    $r=& $run 0 $false; Assert-That ($r.Err -match 'still there: yum-a' -and $r.Files -eq 'yum-a.session') 'No engine: the marker stays, so a new YUMRAM finds the block.'
    $r=& $run 0 $false $false; Assert-That ($r.Err -eq '' -and $r.Files -eq '') 'No engine and no marker: everything goes.'
    Assert-That ($cs -match 'if \(VpnBlockLeft\(\)\) note \+= VpnBlockNote; else if \(left\) note \+= VpnLeftNote;' -and $cs -match 'websites may not load\. Restart the PC\. If websites still don''t load' -and $cs -notmatch 'Windows removes the block then') 'And the last message says what to do, without a promise.'
} finally { $script:Yum.ConfigDirectory=$savedDir; $script:Yum.ConfigFile=$savedFile; Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'VpnRemovalTest passed: removed, not removed and "the block is still there" are told apart, and nothing is forgotten.'
