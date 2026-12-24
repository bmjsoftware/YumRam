#requires -Version 5.1
# QA, 24 Dec 2026 (lines 63 and 107, CEO D-065): what YUMRAM shows when Windows says it doesn't know a drive's health, and when the PC joins an open Wi-Fi
# while a game is open. GitHub's machines have neither, so WINDOWS' ANSWER IS PRETENDED here, outside YUMRAM: a small module answers for the drives, a small
# netsh.exe answers for the Wi-Fi. No code of YUMRAM is changed. It proves the words on the page for a given answer, not that Windows gives that answer.
# GITHUB'S MACHINES ONLY. It stops at once anywhere else.
#   DRIVE  63   four pretend drives: healthy, unknown, no answer, failing
#   WIFI   107  an open Wi-Fi that YUMRAM warned about before, a VPN set up in YUMRAM (both ends on this machine), a made-up game open, then closed
param([Parameter(Mandatory=$true)][string]$Out,[ValidateSet('Old','New')][string]$Which='New',[ValidateSet('all','add')][string]$Step='all',[string]$Installed='',[string]$Setup=$env:SETUP,[string]$Tag='v5.29.0')
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
$vpn='yum-pretend-vpn'; $srv='yum-pretend-server'

# ---------------------------------------------------------------- inside the installed version: its own code adds the VPN (as in VpnNoExe.ps1). No key is printed.
if($Step -eq 'add'){
    . (Join-Path $Installed 'App\Bootstrap.ps1'); Initialize-YumConfig
    $a=New-YumWgKeyPair; $b=New-YumWgKeyPair   # only 203.0.113.0/24, a range kept for examples, goes into the VPN: the machine keeps its internet
    $ca="[Interface]`nPrivateKey = $($a.Private)`nAddress = 10.78.1.2/32`nListenPort = 51912`n`n[Peer]`nPublicKey = $($b.Public)`nAllowedIPs = 203.0.113.0/24, 10.78.2.1/32`nEndpoint = 127.0.0.1:51911`nPersistentKeepalive = 15`n"
    $cb="[Interface]`nPrivateKey = $($b.Private)`nAddress = 10.78.2.1/32`nListenPort = 51911`n`n[Peer]`nPublicKey = $($a.Public)`nAllowedIPs = 10.78.1.2/32`nEndpoint = 127.0.0.1:51912`nPersistentKeepalive = 15`n"
    $j1=Start-YumWireGuardAdd -Path (Join-Path $Out 'pretend-server.conf') -Text $cb
    for($i=0;$i -lt 360;$i++){ if([string](Get-Service -Name ('YumTunnel$'+$j1.Name) -ErrorAction SilentlyContinue | ForEach-Object { $_.Status }) -eq 'Running' -or $null -ne (Read-YumVpnAdminResult -Job $j1.Job)){ break }; Start-Sleep -Milliseconds 500 }
    $j2=Start-YumWireGuardAdd -Path (Join-Path $Out 'pretend-vpn.conf') -Text $ca; $r1=$null; $r2=$null
    for($i=0;$i -lt 180 -and ($null -eq $r1 -or $null -eq $r2);$i++){
        Start-Sleep 1; if($null -eq $r1){ $r1=Read-YumVpnAdminResult -Job $j1.Job }; if($null -eq $r2){ $r2=Read-YumVpnAdminResult -Job $j2.Job }
        if($null -ne $r1 -and $null -eq $r2){ Start-Service -Name ('YumTunnel$'+$j1.Name) -ErrorAction SilentlyContinue }
    }
    Remove-YumVpnStaging -Job $j1.Job; Remove-YumVpnStaging -Job $j2.Job
    if($r2 -and $r2.Ok){ Add-YumWireGuardListItem -Name $j2.Name -Label 'Test VPN' -Info $j2.Info }
    "ADD names $($j1.Name) $($j2.Name); server ok=$($r1.Ok) $(@($r1.Errors) -join ' '); vpn ok=$($r2.Ok) $(@($r2.Errors) -join ' '); state file $(Get-YumVpnStatePath)"; exit 0
}

New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='Pretend'
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0; $script:Notes=0
function Import-From([string]$File,[string[]]$Names,[switch]$Types){
    $f=Join-Path $PSScriptRoot $File; $tk=$null; $er=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($f,[ref]$tk,[ref]$er); if($er.Count){ throw "$File does not parse" }
    $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
    foreach($n in $Names){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n in $File" }; $x.Extent.Text }
    if($Types){ foreach($l in [IO.File]::ReadAllLines($f)){ if($l -match '^Add-Type '){ $l } } }
}
foreach($t in @(Import-From 'GuardStatus5290.ps1' @('Say','Result','Invoke-Native','Read-LogShared','Get-LogSince','Get-YumProcs','Get-WindowAnswer','Find-All','Move-Pointer','Move-PointerToTaskbar','Find-SecurityButton') -Types)){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SecurityPage5293.ps1' @('Note','Finish','Set-Config','Stop-Yum','Start-Yum','Invoke-El'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'IdentifyServices.ps1' @('Get-El','Install-Qa','Get-Text','Get-RowTexts'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'PagesA.ps1' @('New-Cond','Save-Screen','Get-Lists','Get-Scroll','Assert-Fix','Invoke-Case'))){ . ([scriptblock]::Create($t)) }
Add-Type -AssemblyName System.Drawing,System.Windows.Forms,UIAutomationClient,UIAutomationTypes
$pics=Join-Path $Out 'pictures'; New-Item -ItemType Directory -Path $pics -Force | Out-Null
$AE=[Windows.Automation.AutomationElement]; $TS=[Windows.Automation.TreeScope]; $CT=[Windows.Automation.ControlType]
$anyRow=New-Object Windows.Automation.OrCondition((New-Cond $AE::ControlTypeProperty $CT::DataItem),(New-Cond $AE::ControlTypeProperty $CT::ListItem))
$os=Get-CimInstance Win32_OperatingSystem; Say ('Machine: {0} build {1}, {2}; app {3}; {4}' -f $os.Caption,$os.BuildNumber,$env:PROCESSOR_ARCHITECTURE,$env:APP_COMMIT,$Which)
$dir=Join-Path $env:LOCALAPPDATA 'QaPretend\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'
if($Which -eq 'Old'){
    $ver='5.29.0'; $n='YUMRAM-Setup-5.29.0.exe'; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
    $d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $Setup=Join-Path $d $n; if((Get-FileHash -LiteralPath $Setup -Algorithm SHA256).Hash -ne $sha){ throw 'not the published file' }
}else{ $ver='new' }

# ---- the pretend answers. YUMRAM is started from here and takes both paths over.
$mods=Join-Path $Out 'modules'; $qm=Join-Path $mods 'QaStorage'; New-Item -ItemType Directory -Path $qm -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $qm 'QaStorage.psm1'),@'
function Get-PhysicalDisk {
    [CmdletBinding()] param()
    $i=90
    foreach($d in @(@('QA drive good','Healthy'),@('QA drive unknown','Unknown'),@('QA drive silent',''),@('QA drive failing','Unhealthy'))){
        $i++; [pscustomobject]@{DeviceId=[string]$i;FriendlyName=$d[0];MediaType='SSD';HealthStatus=$d[1];OperationalStatus='OK';Size=[uint64]500GB} }
}
Export-ModuleMember -Function Get-PhysicalDisk
'@)
New-ModuleManifest -Path (Join-Path $qm 'QaStorage.psd1') -RootModule 'QaStorage.psm1' -ModuleVersion '1.0' -FunctionsToExport 'Get-PhysicalDisk' -CmdletsToExport @() -AliasesToExport @()
$bin=Join-Path $Out 'bin'; New-Item -ItemType Directory -Path $bin -Force | Out-Null; $flag=Join-Path $Out 'open-wifi.flag'; $asked=Join-Path $Out 'netsh-asked.txt'; $wifi='QA open network'
$src='using System; using System.IO; using System.Diagnostics; public class QaNetsh{ public static int Main(string[] a){ string j=string.Join(" ",a);'+
    ' if(j=="wlan show interfaces" && File.Exists(@"'+$flag+'")){ File.AppendAllText(@"'+$asked+'","asked\n"); Console.WriteLine("    Name                   : Wi-Fi"); Console.WriteLine("    State                  : connected"); Console.WriteLine("    SSID                   : '+$wifi+'"); Console.WriteLine("    Authentication         : Open"); return 0; }'+
    ' var i=new ProcessStartInfo(Path.Combine(Environment.SystemDirectory,"netsh.exe"),j); i.UseShellExecute=false; i.CreateNoWindow=true; i.RedirectStandardOutput=true; var p=Process.Start(i); Console.Write(p.StandardOutput.ReadToEnd()); p.WaitForExit(); return p.ExitCode; } }'
Add-Type -TypeDefinition $src -OutputAssembly (Join-Path $bin 'netsh.exe') -OutputType ConsoleApplication
$env:PSModulePath=$mods+';'+$env:PSModulePath; $env:PATH=$bin+';'+$env:PATH

function Test-Drive([string]$Ver){
    Invoke-El (Get-El 'Health'); Start-Sleep 10; $sw=[Diagnostics.Stopwatch]::StartNew(); $got=[ordered]@{}
    while($sw.Elapsed.TotalSeconds -lt 420){ $b=Get-El 'Reload'; $s=Get-Text 'Status'; if($s -and $s -notmatch '^Checking' -and $b -and $b.Current.IsEnabled){ break }; Start-Sleep 3 }
    Say ('DRIVE {0}: the page says "{1}" after {2:N0} s' -f $Ver,(Get-Text 'Status'),$sw.Elapsed.TotalSeconds)
    foreach($round in 1,2){ foreach($at in 0,10,20,30,40,50,60,70,80,90,100){ foreach($l in @(Get-Lists $script:Win)){
        $sp=Get-Scroll $l; if($sp){ try{ $sp.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll,[double]$at); Start-Sleep 1 }catch{} }elseif($at){ continue }
        foreach($r in @(Find-All $l ($TS::Children) $anyRow 'the list of the Health check' $script:Pids)){
            $x=''; try{ $x=(@(Get-RowTexts $r | Where-Object { $_ }) -join ' / ') }catch{ continue }
            if($x -match 'QA drive (good|unknown|silent|failing)' -and -not $got.Contains($Matches[1])){ $k=$Matches[1]; $got[$k]=$x; Say ('DRIVE {0}: {1}: the row says "{2}"' -f $Ver,$k,$x); Save-Screen "drive-$Ver-$k" }
        } } }; if($got.Count -eq 4){ break } }
    if(-not $got.Contains('good') -or $got['good'] -notmatch 'Drive healthy'){ throw 'NO RESULT: YUMRAM did not get the pretend drives' }
    Result 'DRIVE-failing' ([string]$got['failing'] -match 'Drive failing') ('control: a drive that Windows calls failing is shown so: "{0}"' -f $got['failing'])
    foreach($k in 'unknown','silent'){ $x=[string]$got[$k]; Assert-Fix $Ver "DRIVE-63-$k" ($x -match 'Drive health not known' -and $x -notmatch 'Drive healthy') ('"{0}"' -f $x) }
}

function Wait-Log([datetime]$Since,[string]$Pattern,[int]$Seconds){ $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.Elapsed.TotalSeconds -lt $Seconds){ $l=@(Get-LogSince $logf $Since | Where-Object { $_ -match $Pattern }); if($l.Count){ Say ('LOG '+$l[0]); return $true }; Start-Sleep -Milliseconds 700 }; return $false }
function Get-Tun([string]$Name){ $s=Get-Service -Name ('YumTunnel$'+$Name) -ErrorAction SilentlyContinue; return $(if($s){ [string]$s.Status }else{ 'missing' }) }
function Test-Wifi([string]$Ver){
    $card=@(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and $_.Name -like 'vEthernet*' })[0]; if(-not $card){ throw 'NO RESULT: no spare network card on this machine' }
    # ---- a game is open first
    $t0=Get-Date; $g=Start-Process -FilePath $game -PassThru
    try{
        if(-not (Wait-Log $t0 'Game detected: DeskBuddy' 200)){ throw 'NO RESULT: YUMRAM did not notice the made-up game' }
        # ---- the PC joins the open Wi-Fi: the pretend answer is on, and an address on a spare card makes the network a new one
        $t1=Get-Date; [IO.File]::WriteAllText($flag,'on'); [void](New-NetIPAddress -InterfaceIndex $card.ifIndex -IPAddress '192.0.2.77' -PrefixLength 32 -SkipAsSource $true)
        $sw=[Diagnostics.Stopwatch]::StartNew(); $toast=''; $said=$false
        while($sw.Elapsed.TotalSeconds -lt 75){ $x=Get-Text 'ToastText'; if($x -match 'Open Wi-Fi' -and $x -ne $toast){ $toast=$x; Say ('WIFI {0}: YUMRAM''s window says "{1}"' -f $Ver,$x); Save-Screen "wifi-$Ver-1-told"; $said=$true }; if($said -and $sw.Elapsed.TotalSeconds -gt 40){ break }; Start-Sleep 1 }
        if(-not (Test-Path -LiteralPath $asked)){ throw 'NO RESULT: YUMRAM did not ask the pretend netsh' }
        foreach($l in @(Get-LogSince $logf $t1 | Where-Object { $_ -match 'Wi-Fi|WireGuard|VPN' })){ Say ('LOG '+$l) }
        $log=@(Get-LogSince $logf $t1 | Where-Object { $_ -match 'joined an open Wi-Fi network.*A game is open, so the VPN waits' }).Count; $state=Get-Tun $vpn
        if(-not $said){ Save-Screen "wifi-$Ver-1-told" }
        Assert-Fix $Ver 'WIFI-107-told' ($said -and $toast -match [regex]::Escape($wifi) -and $toast -match 'waits until the game is closed' -and $log -eq 1) ('a Wi-Fi YUMRAM had warned about before, a game open: the window says "{0}"; log line that the VPN waits: {1}' -f $toast,$log)
        Result 'WIFI-107-waits' ($state -eq 'Stopped') ('while the game is open, the VPN stays off: service {0}' -f $state)
        Result 'WIFI-name' (@(Get-LogSince $logf $t1 | Where-Object { $_ -match [regex]::Escape($wifi) }).Count -eq 0) 'the name of the Wi-Fi is not in YUMRAM''s log'
    }finally{ if(-not $g.HasExited){ $g.Kill() } }
    # ---- the game is closed: YUMRAM should connect the VPN by itself. The other end is started as soon as YUMRAM has started its own.
    $t2=Get-Date; $on=Wait-Log $t2 ('WireGuard: '+$vpn+' connected') 180; if($on){ try{ Start-Service -Name ('YumTunnel$'+$srv) }catch{ Say ('the other end did not start: '+$_.Exception.Message) } }
    $ok=$on -and (Wait-Log $t2 'YUMRAM connected your VPN' 60); Start-Sleep 2; $x=Get-Text 'ToastText'; Save-Screen "wifi-$Ver-2-closed"
    foreach($l in @(Get-LogSince $logf $t2 | Where-Object { $_ -match 'Wi-Fi|WireGuard|VPN|Game closed' })){ Say ('LOG '+$l) }
    if($on -and -not $ok){ Note 'YUMRAM started the VPN after the game, but this test''s other end did not answer in time' }
    $f=('after the game is closed, YUMRAM starts the VPN by itself: {0}; it works: {1}; the window says "{2}"; service {3}' -f $on,$ok,$x,(Get-Tun $vpn)); if($Ver -eq '5.29.0'){ Say ('CONTROL WIFI-107-connects 5.29.0: '+$f) }else{ Result 'WIFI-107-connects' ($on -and $ok) $f }
}

try{
    # ---- the made-up game: a small window in a folder named like a Steam library, as in CompanionGame5293.ps1
    $lib=Join-Path $env:SystemDrive 'QaLibrary\steamapps\common\Desk Buddy'; New-Item -ItemType Directory -Path $lib -Force | Out-Null; $game=Join-Path $lib 'DeskBuddy.exe'
    Add-Type -TypeDefinition 'using System; using System.Drawing; using System.Windows.Forms; public class QaBuddy : Form { public QaBuddy() { Text = "Desk Buddy"; FormBorderStyle = FormBorderStyle.None; TopMost = true; ShowInTaskbar = false; StartPosition = FormStartPosition.Manual; Size = new Size(160, 90); BackColor = Color.SeaGreen; var a = Screen.PrimaryScreen.WorkingArea; Location = new Point(a.Right - 170, a.Bottom - 100); } [STAThread] public static void Main() { Application.Run(new QaBuddy()); } }' -ReferencedAssemblies System.Drawing,System.Windows.Forms -OutputAssembly $game -OutputType WindowsApplication
    Install-Qa $Setup
    $o=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -Step add -Installed $dir -Out $Out }; $add=[string](@($o | Where-Object { $_ -match '^ADD ' }) | Select-Object -Last 1); Say $add
    foreach($c in @(Get-ChildItem -LiteralPath $Out -Filter 'pretend-*.conf' -File)){ [IO.File]::Delete($c.FullName) }
    $vpnOk=$add -match ('^ADD names '+$srv+' '+$vpn+';.*server ok=True.*vpn ok=True'); if(-not $vpnOk){ Say (($o | Select-Object -Last 6) -join ' | ') }
    foreach($n in $vpn,$srv){ Stop-Service -Name ('YumTunnel$'+$n) -Force -ErrorAction SilentlyContinue }; Start-Sleep 5; Say ('the VPN is set up and off: {0}, the other end: {1}' -f (Get-Tun $vpn),(Get-Tun $srv))
    Set-Config @{StartMonitoringAutomatically=$true;ClamAutoUpdate=$false;VpnAutoConnectOpenWifi=$true;OpenWifiWarning=$true}
    [IO.File]::WriteAllText((Join-Path $dir 'vpn-state.json'),(ConvertTo-Json -InputObject ([ordered]@{HomeOrgs=@();HomeDns=@();WarnedWifi=@($wifi)})),(New-Object Text.UTF8Encoding $false))
    if($add -match 'state file (.+)$' -and $Matches[1].Trim() -ne (Join-Path $dir 'vpn-state.json')){ throw 'YUMRAM keeps its VPN memory somewhere else' }
    Start-Yum
    Invoke-Case 'DRIVE' $ver { Test-Drive $ver }
    if($vpnOk){ Invoke-Case 'WIFI' $ver { Test-Wifi $ver } }else{ Result 'WIFI' $false 'NO RESULT: the test''s VPN could not be set up' }
}catch{ Result 'WHOLE' $false ('error: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); Save-Screen 'error' }
Say ('pictures: {0}, not looked at yet' -f @(Get-ChildItem $pics).Count); Stop-Yum; Finish
