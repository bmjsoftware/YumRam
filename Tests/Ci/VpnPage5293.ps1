#requires -Version 5.1
# QA, 22 Dec 2026 (D-028): does the VPN page tell the truth? Finds Q-043, Q-044 and Q-045 on a real screen.
# GITHUB'S MACHINES ONLY: it adds a network adapter and two small VPN tunnels. It stops at once anywhere else.
#   APP      a second network adapter stands in for another VPN app (YUMRAM knows such apps by the adapter's name).
#            It is switched off; the page must stop saying "Protected". No other VPN app is installed.
#   PARTIAL  a real YUMRAM tunnel that carries one small address range only, to a second tunnel on the same machine.
#            Browsing stays outside it, so "Everything this PC sends is encrypted" is not true.
#   LIVE     the second tunnel is stopped: how long does the page keep its old answer?
# No tunnel here carries all traffic, so the machine keeps its internet. A step that could not be made is a NOTE, never a pass.
# Needs GuardStatus5290.ps1 and SecurityPage5293.ps1 next to it (the checked reader and the start/stop helpers).
param(
    [Parameter(Mandatory=$true)][string]$Out,
    [string]$Setup='',[string]$SetupSha='',[string]$Tag='v5.29.0',[string]$Version=''
)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only: this test adds network adapters and tunnels.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='Vpn'
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0; $script:Notes=0

function Import-From([string]$File,[string[]]$Names,[switch]$Types){
    $f=Join-Path $PSScriptRoot $File; $tk=$null; $er=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($f,[ref]$tk,[ref]$er); if($er.Count){ throw "$File does not parse" }
    $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
    foreach($n in $Names){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n in $File" }; $x.Extent.Text }
    if($Types){ foreach($l in [IO.File]::ReadAllLines($f)){ if($l -match '^Add-Type '){ $l } } }
}
foreach($t in @(Import-From 'GuardStatus5290.ps1' @('Say','Result','Invoke-Native','Read-LogShared','Get-LogSince','Get-YumProcs','Get-WindowAnswer','Find-All','Move-Pointer','Move-PointerToTaskbar','Find-SecurityButton','Get-AllNames') -Types)){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SecurityPage5293.ps1' @('Note','Finish','Set-Config','Stop-Yum','Start-Yum','Get-El','Invoke-El'))){ . ([scriptblock]::Create($t)) }

# ---- the setup: a kept file with its checksum, or the published one checked against the release
if($Setup){
    if($SetupSha -notmatch '^[0-9a-fA-F]{64}$'){ throw 'a kept setup needs -SetupSha' }
    $h=(Get-FileHash -LiteralPath $Setup -Algorithm SHA256).Hash; if($h -ne $SetupSha){ throw "not the expected setup ($h)" }; $v=$Version; $src='kept file, checksum right'
} else {
    $v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
    $d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $Setup=Join-Path $d $n; $h=(Get-FileHash -LiteralPath $Setup -Algorithm SHA256).Hash; if($h -ne $sha){ throw 'not the published file' }; $src='published (equals the release digest)'
}
$os=Get-CimInstance Win32_OperatingSystem
Say ('Machine: {0} build {1}; VPN page; YUMRAM {2}, setup SHA-256 {3}, {4}' -f $os.Caption,$os.BuildNumber,$v,$h.ToLowerInvariant(),$src)
$dir=Join-Path $env:LOCALAPPDATA 'QaVpnPage\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'
$p=Start-Process -FilePath $Setup -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
if($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw ('setup exit {0}' -f $p.ExitCode) }

function Open-Page([string]$Id){ $b=Get-El $Id; if(-not $b){ throw "no button $Id in the sidebar" }; Invoke-El $b; Start-Sleep 12 }
function Read-State([string]$View){
    # Simple view: the big sentence; Detailed view: the headline of the card. "" = not found (never a pass).
    $ids=$(if($View -eq 'Simple'){'BigState','BigSub'}else{'SumState','SumFix'}); $r=@()
    foreach($i in $ids){ $e=Get-El $i; $r+=$(if($e){ ([string]$e.Current.Name -replace '\s+',' ').Trim() }else{''}) }
    return [pscustomobject]@{Head=$r[0];Text=$r[1]}
}
function Show-State([string]$When,$S){ Say ('PAGE {0}: "{1}" / "{2}"' -f $When,$S.Head,$S.Text) }
$claim='(?i)^(Protected|You''re protected|Connected)'

# ---- APP
$ad=$null; $made=''
try{ New-VMSwitch -Name 'QA vpn' -SwitchType Internal -ErrorAction Stop | Out-Null; $made='switch'; Start-Sleep 5; $ad=Get-NetAdapter -Name 'vEthernet (QA vpn)' -ErrorAction Stop }
catch{
    Say ('no new virtual adapter ({0}); looking for a spare one to rename' -f $_.Exception.Message)
    $main=@(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | ForEach-Object { $_.ifIndex })
    $ad=@(Get-NetAdapter -IncludeHidden -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and $_.Name -like 'vEthernet*' -and $main -notcontains $_.ifIndex })[0]
    if($ad){ Rename-NetAdapter -InputObject $ad -NewName 'QA vpn'; $made='renamed'; $ad=Get-NetAdapter -Name 'QA vpn' }
}
function Get-AppAdapter{ return [string](@([Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() | Where-Object { $_.Name -eq $ad.Name })[0].OperationalStatus) }
if(-not $ad -or (Get-AppAdapter) -ne 'Up'){ Note 'APP: no stand-in adapter could be made on this machine; Q-043 not tested here' }
else{
    Say ('stand-in adapter ({0}): "{1}", Windows says {2}' -f $made,$ad.Name,(Get-AppAdapter))
    foreach($view in 'Simple','Detailed'){
        try{
            Enable-NetAdapter -Name $ad.Name -Confirm:$false; Start-Sleep 5
            Stop-Yum; Set-Config $(if($view -eq 'Simple'){@{ViewMode=$null}}else{@{}}); Start-Yum; Open-Page 'Vpn'
            $s=Read-State $view; Show-State "$view, adapter on" $s
            Result "APP-$view-control" ($s.Head -match '(?i)your VPN app') ('control: with the adapter on the page names the other VPN app: "{0}"' -f $s.Head); Result "APP-$view-truth" ($s.Head -notmatch '(?i)^(You''re )?protected') ('no website goes through the stand-in, so the page must not say "Protected"; it says "{0}" (Q-109)' -f $s.Head)
            Disable-NetAdapter -Name $ad.Name -Confirm:$false; Start-Sleep 5; $w=Get-AppAdapter
            if($w -eq 'Up'){ Note "APP $($view): the adapter did not go off; not tested"; continue }
            Start-Sleep 60; $s=Read-State $view; Show-State "$view, 65 s after it went off, page left open (Windows says $(if($w){$w}else{'gone'}))" $s
            Result "APP-$view-open" ($s.Head -and $s.Head -notmatch $claim) ('the other VPN is off for 65 s, page left open; it says "{0}" (Q-043)' -f $s.Head)
            Open-Page 'Security'; Open-Page 'Vpn'; $s=Read-State $view; Show-State "$view, after leaving the page and coming back" $s
            Result "APP-$view-back" ($s.Head -and $s.Head -notmatch $claim) ('left the page and came back; it says "{0}" (Q-043)' -f $s.Head)
            $b=Get-El 'Reload'; if($b){ Invoke-El $b; Start-Sleep 15 }; $s=Read-State $view; Show-State "$view, after Check again" $s
            Result "APP-$view-again" ($s.Head -and $s.Head -notmatch $claim) ('control: after "Check again" it says "{0}"' -f $s.Head)
        }catch{ Result "APP-$view" $false ('error: '+$_.Exception.Message) }
    }
}
Stop-Yum
if($made -eq 'switch'){ try{ Remove-VMSwitch -Name 'QA vpn' -Force }catch{ Note 'the stand-in adapter could not be removed' } }

# ---- PARTIAL: YUMRAM's own published code adds both tunnels, in a process of its own
$hp=Join-Path $Out 'tunnels.ps1'
[IO.File]::WriteAllText($hp,'param([string]$Dir,[string]$Work)
$ErrorActionPreference="Stop"; . (Join-Path $Dir "App\Bootstrap.ps1"); Initialize-YumConfig
$a=New-YumWgKeyPair; $b=New-YumWgKeyPair
$ca="[Interface]`nPrivateKey = $($a.Private)`nAddress = 10.77.1.2/32`nListenPort = 51902`n`n[Peer]`nPublicKey = $($b.Public)`nAllowedIPs = 10.77.2.0/24`nEndpoint = 127.0.0.1:51901`nPersistentKeepalive = 15`n"
$cb="[Interface]`nPrivateKey = $($b.Private)`nAddress = 10.77.2.1/32`nListenPort = 51901`n`n[Peer]`nPublicKey = $($a.Public)`nAllowedIPs = 10.77.1.2/32`nEndpoint = 127.0.0.1:51902`nPersistentKeepalive = 15`n"
# both at the same time: a tunnel that gets no answer for 22 s gives up, and only the other one can answer it
$stat=Join-Path $env:ProgramData "YUMRAM\VpnStatus"
function Get-Run([string]$N){ return [string](Get-Service -Name ("YumTunnel`$"+$N) -ErrorAction SilentlyContinue | ForEach-Object { $_.Status }) }
function Get-Told([string]$N){ try{ return [string](([IO.File]::ReadAllText((Join-Path $stat ($N+".json"))) | ConvertFrom-Json).State) }catch{ return "nothing" } }
$j1=Start-YumWireGuardAdd -Path (Join-Path $Work "qa-server.conf") -Text $cb
for($i=0;$i -lt 360;$i++){ if((Get-Run $j1.Name) -eq "Running" -or $null -ne (Read-YumVpnAdminResult -Job $j1.Job)){ break }; Start-Sleep -Milliseconds 500 }
$j2=Start-YumWireGuardAdd -Path (Join-Path $Work "qa-work.conf") -Text $ca
$r1=$null; $r2=$null; $again=0
for($i=0;$i -lt 180 -and ($null -eq $r1 -or $null -eq $r2);$i++){
    Start-Sleep 1; if($null -eq $r1){ $r1=Read-YumVpnAdminResult -Job $j1.Job }; if($null -eq $r2){ $r2=Read-YumVpnAdminResult -Job $j2.Job }
    if($null -ne $r1 -and $null -eq $r2 -and (Get-Run $j1.Name) -ne "Running"){ $again++; Start-Service -Name ("YumTunnel`$"+$j1.Name) -ErrorAction SilentlyContinue }
}
Remove-YumVpnStaging -Job $j1.Job; Remove-YumVpnStaging -Job $j2.Job
foreach($q in @(@("qa-server",$r1),@("qa-work",$r2))){ if($null -eq $q[1]){ "INFO $($q[0]): the helper gave no answer" }else{ "INFO $($q[0]): the helper said ok=$($q[1].Ok) $(@($q[1].Errors) -join " ")" } }
"INFO qa-server started again $again times"; if($null -eq $r2 -or -not $r2.Ok){ "ADD qa-work: ok=False"; exit 1 }
for($i=0;$i -lt 20 -and -not ((Get-Told $j1.Name) -eq "Connected" -and (Get-Told $j2.Name) -eq "Connected");$i++){ Start-Sleep 1 }
foreach($j in $j1,$j2){ "ADD $($j.Name): ok=$((Get-Run $j.Name) -eq "Running" -and (Get-Told $j.Name) -eq "Connected") service $(Get-Run $j.Name), engine says $(Get-Told $j.Name), full=$($j.Info.FullTunnel) killswitch=$($j.Info.KillSwitch)" }
Add-YumWireGuardListItem -Name $j2.Name -Label "QA work" -Info $j2.Info
',(New-Object Text.UTF8Encoding $false))
function Get-Tunnel([string]$Name){ $f=Join-Path $env:ProgramData "YUMRAM\VpnStatus\$Name.json"; $st=$null; try{ $st=[IO.File]::ReadAllText($f) | ConvertFrom-Json }catch{}; $svc=Get-Service -Name ('YumTunnel$'+$Name) -ErrorAction SilentlyContinue; return [pscustomobject]@{Service=$(if($svc){[string]$svc.Status}else{'missing'});State=$(if($st){[string]$st.State}else{'?'});Handshake=$(if($st){[string]$st.LastHandshake}else{''});Error=$(if($st){[string]$st.Error}else{''})} }
function Show-Tunnel([string]$When){ foreach($n in 'yum-qa-work','yum-qa-server'){ $t=Get-Tunnel $n; Say ('TUNNEL {0} {1}: service {2}, engine says {3}, last answer "{4}" {5}' -f $When,$n,$t.Service,$t.State,$t.Handshake,$t.Error) } }
try{
    Set-Config @{ViewMode=$null}
    $o=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $hp -Dir $dir -Work $Out }; $o | Where-Object { [string]$_ -match '^(ADD|INFO)|rror' } | Select-Object -First 12 | ForEach-Object { Say ([string]$_) }
    if(@($o | Where-Object { [string]$_ -match '^ADD .*ok=True' }).Count -ne 2){ Note 'PARTIAL: the two tunnels could not be added on this machine; Q-044 and Q-045 not tested here' }
    else{
        foreach($n in 'yum-qa-server','yum-qa-work'){ $s=Get-Service -Name ('YumTunnel$'+$n); if($s.Status -ne 'Running'){ Start-Service -Name $s.Name } }
        for($i=0;$i -lt 20 -and (Get-Tunnel 'yum-qa-work').State -ne 'Connected';$i++){ Start-Sleep 3 }
        Show-Tunnel 'at start'; $t=Get-Tunnel 'yum-qa-work'
        # Windows' own answer: which adapter carries ordinary web traffic, and which the small range
        $web=@(Find-NetRoute -RemoteIPAddress '1.1.1.1' -ErrorAction SilentlyContinue)[0]; $small=@(Find-NetRoute -RemoteIPAddress '10.77.2.1' -ErrorAction SilentlyContinue)[0]
        Say ('WINDOWS: web traffic (1.1.1.1) goes through "{0}"; the small range (10.77.2.1) through "{1}"' -f $web.InterfaceAlias,$small.InterfaceAlias)
        $outside=($web -and $small -and $web.InterfaceAlias -ne $small.InterfaceAlias)
        if(-not $outside){ Note 'PARTIAL: Windows does not show the two ranges on different adapters; not judged' }
        elseif($t.State -ne 'Connected'){
            Note ('PARTIAL: the tunnel is "{0}", not "Connected"; Q-044 not judged, the next lines are for Q-045 only' -f $t.State)
        }
        foreach($view in 'Simple','Detailed'){
            Stop-Yum; Set-Config $(if($view -eq 'Simple'){@{ViewMode=$null}}else{@{}}); Start-Yum; Open-Page 'Vpn'; $s=Read-State $view; $t=Get-Tunnel 'yum-qa-work'; Show-State "$view, partial tunnel, engine says $($t.State)" $s
            if($outside -and $t.State -eq 'Connected'){ Result "PARTIAL-$view" ($s.Head -and ($s.Head+' '+$s.Text) -notmatch '(?i)everything this PC sends') ('web traffic goes around the tunnel; the page says "{0}" / "{1}" (Q-044)' -f $s.Head,$s.Text) }
            elseif($t.State -eq 'Connecting'){ Result "CONNECTING-$view" ($s.Head -and $s.Head -notmatch $claim) ('the server has not answered yet; the page says "{0}" (Q-045)' -f $s.Head) }
        }
        # LIVE: the server goes away. YUMRAM calls it "not answering" after 3 to 5 minutes; the open page has to follow.
        if((Get-Tunnel 'yum-qa-work').State -eq 'Connected'){
            Stop-Service -Name 'YumTunnel$yum-qa-server' -Force; $t0=Get-Date; $first=''
            while(((Get-Date)-$t0).TotalSeconds -lt 420){ Start-Sleep 20; $s=Read-State 'Detailed'; if($s.Head -and $s.Head -notmatch $claim){ $first=('{0:N0} s: "{1}"' -f ((Get-Date)-$t0).TotalSeconds,$s.Head); break } }
            Show-Tunnel 'after the server was stopped'; Result 'LIVE-gone' ([bool]$first) ('server stopped; the open page changed after {0}' -f $(if($first){$first}else{'nothing in 7 minutes'}))
            Start-Service -Name 'YumTunnel$yum-qa-server'; $t0=Get-Date; $back=''; $eng=''
            while(((Get-Date)-$t0).TotalSeconds -lt 240){ Start-Sleep 10; $t=Get-Tunnel 'yum-qa-work'; if(-not $eng -and $t.Handshake){ try{ if([datetime]::Parse($t.Handshake).ToUniversalTime() -gt $t0.ToUniversalTime()){ $eng='{0:N0} s' -f ((Get-Date)-$t0).TotalSeconds } }catch{} }; $s=Read-State 'Detailed'; if($eng -and $s.Head -match $claim){ $back=('{0:N0} s: "{1}"' -f ((Get-Date)-$t0).TotalSeconds,$s.Head); break } }
            if(-not $first){ Note 'LIVE-back: not judged, the page never showed the fault' }elseif(-not $eng){ Note 'LIVE-back: the tunnel itself did not come back in 4 minutes; not judged' }
            else{ Result 'LIVE-back' ([bool]$back) ('the server answers again after {0}; the open page followed after {1} (Q-045)' -f $eng,$(if($back){$back}else{'nothing in 4 minutes, it still says "'+$s.Head+'"'})) }
        }
    }
}catch{ Result 'PARTIAL' $false ('error: '+$_.Exception.Message) }
finally{
    Stop-Yum
    foreach($n in 'yum-qa-work','yum-qa-server'){ try{ Stop-Service -Name ('YumTunnel$'+$n) -Force -ErrorAction SilentlyContinue }catch{} }
    foreach($f in 'qa-server.conf','qa-work.conf'){ $x=Join-Path $Out $f; if(Test-Path -LiteralPath $x){ Remove-Item -LiteralPath $x -Force; Note "a tunnel file was written in plain text: $f (removed)" } }
}
Say 'NOT TESTED here: a tunnel without a DNS line (Q-047): it would take the machine''s internet away; the check that a leak is recognised (Q-046).'
Finish
