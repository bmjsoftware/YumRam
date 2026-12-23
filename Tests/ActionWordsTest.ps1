#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# Line 166 (Q-166, D-041 notes 3 to 5): "What YUMRAM will do" on "What's on my PC" says only what is true.
#  1  no stored text that promises to leave something alone is shown, whatever saved it
#  2  the four programs of the switch in Settings, while they run
#  3  a program that was only in front during the scan
#  4  services, and the services of VPN connections
#  5  whole cleanups: no service is stopped, also with the old hidden setting on, and no other program is asked to close
#  6  YUMRAM turns off only VPN connections that were added in YUMRAM
# Stand-ins only; nothing on this PC is touched.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
function Read-Code([string]$File){ [IO.File]::ReadAllText((Join-Path $repo $File)) }
$row={ param([string]$Source,[string]$Name,[string]$Rec,[hashtable]$More=@{})
    $h=@{Source=$Source;Name=$Name;Recommendation=$Rec;ActionLane='';Risk='Review';Live=$true;ManualOverride=$false;Case='';Path='C:\Made up\a.exe'}; foreach($k in $More.Keys){ $h[$k]=$More[$k] }; [pscustomobject]$h }
$stop='YUMRAM doesn''t stop it by itself.'; $vpn='This belongs to a VPN connection added in YUMRAM.'
$ask='YUMRAM may ask it to close when RAM is low, but only if you turned that on in Settings.'; $free='Manage only when needed to reach target'
$script:Yum.Config['AppAutoUpdate']=$false

# ---- 1: QA's list (WORDS-NEVER-MANAGE-QA-v1), and every action text the code can store
$gone='Never manage automatically','Protect; never manage automatically','Protect; do not manage automatically','Do not manage automatically','Protect during gaming','Review until identity is corroborated','Left alone until YUMRAM is sure what it is','YUMRAM leaves it alone until it is sure what it is.','Leave running unless user-approved','Require explicit approval; check dependencies','Require explicit approval','Research quarantine queue'
foreach($t in $gone){
    Assert-That ((Get-YumLookupActionWords $t) -ceq '') ('Not shown any more: {0}' -f $t)
    foreach($s in 'Process','App','Program','Startup'){ foreach($live in $true,$false){
        $r=Get-YumRecordActionWords -Record (& $row $s 'made-up' $t @{ActionLane=$t;Live=$live;Risk='Protected'})
        Assert-That ($r -ceq '') ('{0}, live {1}, "{2}": nothing is said, not "{3}"' -f $s,$live,$t,$r) } }
}
$stored=@(foreach($f in @(Get-ChildItem (Join-Path $repo 'Core') -Filter *.ps1)+@(Get-ChildItem (Join-Path $repo 'UI') -Filter *.ps1)){ foreach($m in [regex]::Matches([IO.File]::ReadAllText($f.FullName),'(?i)(?:ActionLane|Recommendation|\$action)''?\s*(?:=|-NotePropertyValue|,)\s*\(?(?:if|\$\(if|switch)?[^''\r\n]{0,60}''([^''\r\n]{6,90})''')){ $m.Groups[1].Value } }) | Sort-Object -Unique
Assert-That ($stored.Count -ge 12) ('The stored action texts are found: {0}' -f $stored.Count)
foreach($t in $stored){ $w=Get-YumLookupActionWords $t; Assert-That ($w -notmatch '(?i)\bnever\b|^\s*protect\b|do not manage|leaves? it alone|left alone|approv') ('"{0}" is shown as "{1}"' -f $t,$w) }
foreach($t in 'Manage only when needed to reach target','Review before management','Leave available; framework or game package','Leave installed; needed by the PC or a device'){ Assert-That ((Get-YumLookupActionWords $t) -ceq $t) ('The other texts stay: {0}' -f $t) }
Assert-That ((Read-Code 'UI\Dialogs.ps1').Contains('$doing=Get-YumRecordActionWords -Record $r;$ctx.SelectedAction.Text=$(if($doing){$doing}else{')) 'The page shows exactly these words.'

# ---- 2
foreach($n in 'Widgets','GameBarFTServer','steamwebhelper','EpicWebHelper'){
    Assert-That ((Get-YumRecordActionWords -Record (& $row 'Process' $n 'Never manage automatically' @{Risk='Protected'})) -ceq $ask) ('{0}: the line about the switch.' -f $n)
    Assert-That ((Get-YumRecordActionWords -Record (& $row 'Process' $n $free @{ActionLane='Protect during gaming'})) -ceq ($ask+"`n"+$free)) ('{0}: the line, and the text that is true stays.' -f $n)
    Assert-That ((Get-YumRecordActionWords -Record (& $row 'Process' $n 'Review before management' @{ActionLane='Protect during gaming'})) -ceq $ask) ('{0}: no other second text.' -f $n)
    Assert-That ((Get-YumRecordActionWords -Record (& $row 'Process' $n 'Never manage automatically' @{Live=$false})) -ceq '') ('{0} isn''t running: nothing.' -f $n)
}

# ---- 3
Assert-That ((Get-YumRecordActionWords -Record (& $row 'Process' 'made-up' 'Never manage automatically' @{Risk='Protected';Case='Front'})) -ceq $free) 'In front during the scan: the text other programs have.'
Assert-That ((Get-YumRecordActionWords -Record (& $row 'Process' 'made-up' 'Protect; never manage automatically' @{Risk='Protected';Case='Front';ManualOverride=$true})) -ceq '') 'Your own choice for it isn''t turned into that text.'

# ---- 4
$svc={ param([string]$Service,[string]$Rec='Require explicit approval; check dependencies',[string]$Path='"C:\Made up\a.exe" -service') Get-YumRecordActionWords -Record (& $row 'Service' 'Made-up service' $Rec @{ServiceName=$Service;Path=$Path}) }
foreach($t in 'Require explicit approval; check dependencies','Never manage automatically'){ Assert-That ((& $svc 'MadeUp' $t) -ceq $stop) ('A service, stored as "{0}".' -f $t) }
foreach($s in 'YumTunnel$yum-home','YumTunnel$gone','WireGuardTunnel$yum-work'){ foreach($t in 'Require explicit approval; check dependencies','Never manage automatically','Review before management'){ Assert-That ((& $svc $s $t) -ceq $vpn) ('{0} was added in YUMRAM: only that is said.' -f $s) } }
Assert-That ((Get-YumWireGuardTunnelName -FileName 'C:\Made up\Work.conf') -like 'yum-*') 'YUMRAM gives every connection a name that starts with "yum-".'
Assert-That ((& $svc 'WireGuardTunnel$other') -ceq $stop) 'A WireGuard connection that wasn''t added in YUMRAM is a service like any other.'
Assert-That ((& $svc 'YumTunnelUnblock') -ceq '') 'YUMRAM''s own part that takes away an internet block: nothing is said.'
$old={ param([string]$Name,[string]$Path) Get-YumRecordActionWords -Record (& $row 'Service' $Name 'Never manage automatically' @{Path=$Path}) }
Assert-That ((& $old 'YUMRAM VPN tunnel (yum-x)' '') -ceq $vpn -and (& $old 'WireGuard Tunnel: yum-x' '"C:\Program Files\WireGuard\wireguard.exe" /tunnelservice "C:\Made up\yum-x.conf"') -ceq $vpn) 'Saved by a version before 5.29.3, without the service''s own name.'
Assert-That ((& $old 'WireGuard Tunnel: other' '"C:\Program Files\WireGuard\wireguard.exe" /tunnelservice "C:\Made up\other.conf"') -ceq $stop) 'Saved before 5.29.3: a WireGuard connection of somebody else.'
Assert-That ((& $svc '' 'Never manage automatically') -ceq $stop) 'Any other service saved without its name.'
$script:Yum.Config['AppAutoUpdate']=$true; Assert-That ((& $svc 'MadeUp') -ceq '') 'YUMRAM updates programs by itself: their setup may stop a service, so nothing is said.'; $script:Yum.Config['AppAutoUpdate']=$false
Assert-That ((Read-Code 'Core\Scanner.ps1').Contains("Source='Service';ServiceName=[string]`$s.ServiceName;")) 'The scan hands the service''s own name to the page.'

# ---- 5
$mem=[pscustomobject]@{TotalBytes=[uint64]16GB;AvailableBytes=[uint64]1GB;UsedBytes=[uint64]15GB;TotalGB=16.0;UsedGB=15.0;AvailableGB=1.0;UsedPercent=94.0}
$script:Stopped=@(); $script:Asked=@()
function Test-YumIsElevated { $false }
function Invoke-YumNativeMemoryCommand { param($Command) throw 'not in a test' }
function Save-YumReclaimLearning { $true }
$script:Yum.Config['CleanupSettleMilliseconds']=0; $script:Yum.Config['EnableTargetFallbackCleanup']=$true; $script:Yum['ReclaimRequest']=$null; $script:Yum['CleanupSafeOnlyRequested']=$false
function Get-YumMemoryTelemetry { $mem }
function Get-YumCandidateProcesses { param($ForegroundPid,$GamePid,$Mode) @() }
function Get-Process { [CmdletBinding()]param([Parameter(ValueFromRemainingArguments=$true)]$Rest) foreach($n in 'Widgets','made-up-editor','steamwebhelper'){ [pscustomobject]@{Id=9000+$n.Length;ProcessName=$n;WorkingSet64=[int64]900MB;PriorityClass='Normal';SessionId=1;StartTime=(Get-Date).AddHours(-1);TotalProcessorTime=[timespan]::Zero;Path='C:\Made up\a.exe'} } }
function Get-Service { [CmdletBinding()]param([Parameter(ValueFromRemainingArguments=$true)]$Rest) [pscustomobject]@{Name='MadeUp';DisplayName='Made up';Status='Running';CanStop=$true;DependentServices=@()} }
# A service the old path would have picked: started by hand, nothing depends on it, another maker's file (it is only looked at).
$svcFile=Join-Path $repo 'Core\YumTunnel.exe'
function Get-CimInstance { [CmdletBinding()]param([Parameter(Position=0)]$ClassName,$Filter,$Namespace) if([string]$ClassName -eq 'Win32_Service'){ [pscustomobject]@{Name='MadeUp';StartMode='Manual';PathName=('"{0}"' -f $svcFile);State='Running'} } }
function Test-YumProtectedProcess { param($Process,$ForegroundPid,$GamePid) $false }   # the real one wants a real program
function Stop-Service { $script:Stopped+='Stop-Service' }
function Invoke-YumIntelligentStopService { param($Service) $script:Stopped+='intelligent'; [pscustomobject]@{Success=$true;Reason='made up'} }
function Invoke-YumStopOptionalService { param($Service) $script:Stopped+='optional'; [pscustomobject]@{Success=$true;Reason='made up'} }
function Invoke-YumStopOptionalBackgroundProcess { param($Process) $script:Asked+=[string]$Process.ProcessName; [pscustomobject]@{Success=$false;Reason='made up'} }
$script:Yum.Config.MinimumAvailableGB=4.0; $script:Yum.Config.EnableOptionalBackgroundCleanup=$true; $script:Yum.Config.AutoCloseOptionalApps=$true
$script:Yum.Config['EnableServiceTermination']=$true; $script:Yum.Config['IntelligentServiceStopThresholdGB']=0.1; $script:Yum.Config['IntelligentServiceMaxStopsPerSession']=2
# The older list of services a person approved: no version fills it any more, and the cleanup doesn't use it, also when it has a name.
$script:Yum.Config['EnableOptionalServiceCleanup']=$true; $script:Yum.Config['OptionalServices']=@('MadeUp')
function Get-YumOptionalServiceCandidates { [pscustomobject]@{Service=$null;Name='MadeUp';DisplayName='MadeUp';Reason='made up'} }
foreach($hidden in $false,$true){ foreach($mode in 'Safe','Balanced','Aggressive'){
    $script:Yum.Config['IntelligentServiceCleanupEnabled']=$hidden; $script:Yum.Config.Mode=$mode
    Update-YumSnapshot -Changes @{Memory=$mem;CPU=5.0;GPU3D=0.0;ForegroundProcessId=0;Game=[pscustomobject]@{ProcessId=0;ProcessName=$null;Detected=$false;QuietPid=0}} -CoreTelemetry
    $r=Invoke-YumCleanupToTarget -Force   # the whole cleanup, with its fallback
    Assert-That ([bool]$r.Success -and $script:Stopped.Count -eq 0) ('Hidden setting {0}, mode {1}: no service is stopped ({2}; {3})' -f $hidden,$mode,($script:Stopped -join ','),$r.Reason)
} }
Assert-That ($script:Asked -contains 'Widgets' -and @($script:Asked | Where-Object { $_ -notin 'Widgets','steamwebhelper' }).Count -eq 0) ('With the switch on, only programs on the list are asked: {0}' -f (@($script:Asked | Select-Object -Unique) -join ','))
Assert-That ((Invoke-YumIntelligentServiceStops -AvailableGB 1 -TargetGB 8) -eq 0 -and @(Get-YumIntelligentServiceCandidates -AvailableGB 1 -TargetGB 8).Count -eq 0 -and $script:Stopped.Count -eq 0) 'Asked directly, that path finds and stops nothing either.'
$code=@(foreach($d in 'App','Core','UI'){ Get-ChildItem (Join-Path $repo $d) -Recurse -File | Where-Object { $_.Extension -in '.ps1','.xaml' } })
$reads=@($code | Where-Object { [IO.File]::ReadAllText($_.FullName) -match '(?m)^[^#\r\n]*IntelligentServiceCleanupEnabled' } | ForEach-Object { $_.Name }) -join ','
Assert-That ($reads -eq 'Config.ps1' -and [regex]::Matches((Read-Code 'Core\Config.ps1'),'IntelligentServiceCleanupEnabled').Count -eq 2 -and (Read-Code 'Core\Config.ps1').Contains('IntelligentServiceCleanupEnabled=$false')) ('Only its default "off" is left in the code: {0}' -f $reads)
$who=@($code | Where-Object { [IO.File]::ReadAllText($_.FullName) -match '(?i)\bStop-Service\b|\bsc(\.exe)?\s+stop\b|\bnet(\.exe)?\s+stop\b|\bStopService\b' } | ForEach-Object { $_.Name } | Sort-Object) -join ','
Assert-That ($who -eq 'Bloatware.ps1,VpnAdmin.ps1') ('Nothing else in YUMRAM stops a service: {0}' -f $who)
# The other way, through .NET: a file that makes a ServiceController, or takes one from Get-Service, and calls Stop() on it (QA).
$net=@($code | Where-Object { $x=[IO.File]::ReadAllText($_.FullName); $x -match '(?i)ServiceController[^\r\n]*\(' -and $x -match '(?i)\$(sc|svc|service|s)\.Stop\(\)' -or $x -match '(?i)Get-Service[^\r\n]*\.Stop\(\)|-MethodName\s+[''"]?StopService' } | ForEach-Object { $_.Name } | Sort-Object) -join ','
Assert-That ($net -eq 'WireGuard.ps1') ('Through .NET only the VPN connections added in YUMRAM are stopped: {0}' -f $net)

# ---- 6
$wg=Read-Code 'Core\WireGuard.ps1'; $va=Read-Code 'Core\Admin\VpnAdmin.ps1'; $sp=Read-Code 'UI\SecurityPage.ps1'
function Get-YumWireGuardList { @() }
Assert-That (@(Get-YumWireGuardTunnels).Count -eq 0) 'A connection that wasn''t added in YUMRAM isn''t one of its connections, also when its service runs.'
Assert-That ($wg -match 'foreach\(\$t in @\(Get-YumWireGuardList\)\)') 'YUMRAM''s connections come from its own list only.'
Assert-That ([regex]::Matches($va+$wg+$sp,'WireGuardTunnel\$\*').Count -eq 0) 'Nothing asks Windows for all WireGuard connections.'
'PASS: ActionWordsTest'
