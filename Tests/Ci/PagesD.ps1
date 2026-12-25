#requires -Version 5.1
# QA, 23 Dec 2026: three more group A lines whose fix nobody had seen on a screen. The published 5.29.0 is the control.
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. Where to look: Engineering's WHERE-TO-LOOK-FIVE-LINES.md (23 Dec).
#   Bloat   58  a preinstalled app has something saved in it (a made-up file): is it still in "Remove several at once"? Every question is answered No.
#   Vpn     46  a VPN is on, but websites don't go through it: does "Check my connection" say "VPN working"?
#               Two tunnels of YUMRAM on this machine, one is the other one's server; no outside VPN service. No key, address or network name is printed, no pictures.
#   Update  86  an update of YUMRAM is ready while a full virus scan runs: does it cut the scan off? Only the number in the file VERSION is changed.
#               The machine ends with the published 5.29.0, so each version gets a machine of its own.
param([Parameter(Mandatory=$true)][string]$Out,[Parameter(Mandatory=$true)][ValidateSet('Bloat','Vpn','Update')][string]$Do,[ValidateSet('both','old','new')][string]$Which='both',[string]$Setup=$env:SETUP,[string]$Tag='v5.29.0')
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part="PagesD-$Do-$Which"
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
foreach($t in @(Import-From 'IdentifyServices.ps1' @('Get-El','Install-Qa','Get-RowTexts'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'PagesA.ps1' @('New-Cond','Save-Screen','Select-Row','Get-Scroll','Find-Box','Wait-Box','Get-BoxText','Push-Box','Assert-Fix'))){ . ([scriptblock]::Create($t)) }
Add-Type -AssemblyName System.Drawing,System.Windows.Forms,UIAutomationClient,UIAutomationTypes
$pics=$(if($Do -eq 'Vpn'){ Join-Path $env:RUNNER_TEMP 'not-kept' }else{ Join-Path $Out 'pictures' }); New-Item -ItemType Directory -Path $pics -Force | Out-Null
$AE=[Windows.Automation.AutomationElement]; $TS=[Windows.Automation.TreeScope]; $CT=[Windows.Automation.ControlType]
$os=Get-CimInstance Win32_OperatingSystem; Say ('Machine: {0} build {1}, {2}; app {3}; part {4}' -f $os.Caption,$os.BuildNumber,$env:PROCESSOR_ARCHITECTURE,$env:APP_COMMIT,$Part)
$anyRow=New-Object Windows.Automation.OrCondition((New-Cond $AE::ControlTypeProperty $CT::DataItem),(New-Cond $AE::ControlTypeProperty $CT::ListItem))   # a list shown as a table has data items
$old=''
if($Which -ne 'new'){
    $v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
    $d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $old=Join-Path $d $n; if((Get-FileHash -LiteralPath $old -Algorithm SHA256).Hash -ne $sha){ throw 'not the published file' }
}
$dir=Join-Path $env:LOCALAPPDATA 'QaPagesD\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'
# Several pages use the same names; only the one that is on the screen counts.
function Get-Vis([string]$Id){ foreach($e in @($script:Win.FindAll($TS::Descendants,(New-Cond $AE::AutomationIdProperty $Id)))){ try{ if(-not $e.Current.BoundingRectangle.IsEmpty){ return $e } }catch{} }; return $null }
function Get-VisText([string]$Id){ try{ $e=Get-Vis $Id; if($e){ return ([string]$e.Current.Name -replace '\s+',' ').Trim() } }catch{}; return '' }
function Wait-Enabled([string]$Id,[int]$Seconds){ $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.Elapsed.TotalSeconds -lt $Seconds){ $b=Get-Vis $Id; if($b -and $b.Current.IsEnabled){ return $b }; Start-Sleep 1 }; throw "the button $Id was not ready within $Seconds s" }

# ---- 58
$bt='YUMRAM - Windows bloat'
function Read-Bulk([string]$Pic){   # the number at the top, then the question of "Remove several at once", answered No
    [void](Wait-Enabled 'Reload' 120); Start-Sleep 3; $num=Get-VisText 'SumSuggest'; Invoke-El (Wait-Enabled 'RemoveSuggested' 60); $q=Wait-Box $bt 12; $t=''
    if($q){ $t=Get-BoxText $q; Save-Screen $Pic; Push-Box $q '7'; Start-Sleep 2 }else{ $t='(no question) '+(Get-VisText 'Details'); Save-Screen $Pic }
    return [pscustomobject]@{Number=$num;Text=$t;Asked=[bool]$q}
}
function Find-AppRow([string]$Name){
    $l=Get-Vis 'Apps'; if(-not $l){ throw 'no list of apps on the page' }; $sp=Get-Scroll $l
    foreach($p in $(if($sp){ 0,10,20,30,40,50,60,70,80,90,100 }else{ ,0 })){
        if($sp){ $sp.SetScrollPercent(-1,$p); Start-Sleep -Milliseconds 500 }
        foreach($r in @($l.FindAll($TS::Descendants,$anyRow))){ if(@(Get-RowTexts $r) -contains $Name){ return $r } }
    }
    return $null
}
function Test-Bloat([string]$Ver){
    $app=$null; foreach($x in @(@('Clipchamp.Clipchamp','Clipchamp'),@('Microsoft.WindowsFeedbackHub','Feedback Hub'))){ $k=@(Get-AppxPackage -Name $x[0])[0]; if($k){ $app=[pscustomobject]@{Id=$x[0];Name=$x[1];Folder=(Join-Path $env:LOCALAPPDATA ('Packages\{0}\LocalState' -f $k.PackageFamilyName))}; break } }
    if(-not $app){ throw 'neither Clipchamp nor Feedback Hub is on this machine' }
    $file=Join-Path $app.Folder 'qa-made-up-project.txt'; $shut=Join-Path $app.Folder 'qa-closed'; $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    try{
        Invoke-El (Get-El 'WindowsBloat'); Start-Sleep 8
        $a=Read-Bulk "bloat-$Ver-before"; Say ('BLOAT {0} before: "Can be removed together" says {1}; {2}' -f $Ver,$a.Number,$a.Text)
        if($a.Text -notmatch [regex]::Escape($app.Name)){ throw ('{0} is not in the group before the test, so nothing can be shown' -f $app.Name) }
        New-Item -ItemType Directory -Path $app.Folder -Force | Out-Null; [IO.File]::WriteAllText($file,'made up by QA')
        Invoke-El (Wait-Enabled 'Reload' 60); Start-Sleep 6
        $b=Read-Bulk "bloat-$Ver-after"; Say ('BLOAT {0} with a saved file in {1}: the number says {2}; {3}' -f $Ver,$app.Name,$b.Number,$b.Text)
        $in=($b.Asked -and $b.Text -match [regex]::Escape($app.Name))
        $row=Find-AppRow $app.Name; $why=''; $q1=''
        if($row){ Select-Row $row; Start-Sleep 2; $why=Get-VisText 'ExplainWhy'; Invoke-El (Wait-Enabled 'Act' 30); $q=Wait-Box $bt 12; if($q){ $q1=Get-BoxText $q; Save-Screen "bloat-$Ver-one"; Push-Box $q '7'; Start-Sleep 2 } }
        Say ('BLOAT {0}, its own row: found {1}; text "{2}"; its question "{3}"' -f $Ver,[bool]$row,$why,$q1)
        $less=($a.Number -match '^\d+$' -and $b.Number -match '^\d+$' -and [int]$b.Number -eq [int]$a.Number-1); $told=($why -match 'has saved something on this PC'); $here=(@(Get-AppxPackage -Name $app.Id).Count -gt 0)
        Assert-Fix $Ver 'BLOAT-58' (-not $in -and ($Ver -eq '5.29.0' -or ($less -and $told -and $here))) ('{0} still in "Remove several at once": {1}; number {2} -> {3}; its text says something is saved in it: {4}; still installed: {5}' -f $app.Name,$in,$a.Number,$b.Number,$told,$here)
        if($Ver -ne '5.29.0' -and $app.Id -eq 'Clipchamp.Clipchamp'){ Result 'BLOAT-58-one' ($q1 -match 'NOT coming back') ('the question for this one app names what is lost: {0}' -f [bool]($q1 -match 'NOT coming back')) }
        # D-126, Windows refuses: a folder of the app that can't be opened. YUMRAM can't know what is in it, so the app must not be in the group.
        Remove-Item -LiteralPath $file -Force; New-Item -ItemType Directory -Path $shut -Force | Out-Null; [IO.File]::WriteAllText((Join-Path $shut 'inside.txt'),'made up by QA')
        [void](Invoke-Native { icacls.exe $shut /deny ('*'+$sid+':(RX)') }); $can=$true; try{ [void][IO.Directory]::GetFiles($shut) }catch{ $can=$false }
        if($can){ Note ('BLOAT {0}: the closed folder can still be opened, so this shows nothing' -f $Ver) }else{
            Invoke-El (Wait-Enabled 'Reload' 60); Start-Sleep 6; $shutAsk=Read-Bulk "bloat-$Ver-closed"; $shutIn=($shutAsk.Asked -and $shutAsk.Text -match [regex]::Escape($app.Name))
            $shutRow=Find-AppRow $app.Name; $shutWhy=''; if($shutRow){ Select-Row $shutRow; Start-Sleep 2; $shutWhy=Get-VisText 'ExplainWhy' }
            Say ('BLOAT {0} with a folder in {1} that cannot be opened: the number says {2}; {3}; its own text "{4}"' -f $Ver,$app.Name,$shutAsk.Number,$shutAsk.Text,$shutWhy)
            Assert-Fix $Ver 'BLOAT-58-closed' (-not $shutIn -and $shutWhy -match 'check whether it has saved something') ('a folder of {0} cannot be opened: still in "Remove several at once": {1}; its text says YUMRAM could not check: {2}' -f $app.Name,$shutIn,($shutWhy -match 'check whether it has saved something'))
        }
        [void](Invoke-Native { icacls.exe $shut /remove:d ('*'+$sid) }); Remove-Item -LiteralPath $shut -Recurse -Force
        # D-126, an old answer: the page was loaded while nothing was saved; then a file is saved and nobody presses Reload. The question is answered No.
        Invoke-El (Wait-Enabled 'Reload' 60); Start-Sleep 6; $fresh=Read-Bulk "bloat-$Ver-fresh"
        if(-not ($fresh.Asked -and $fresh.Text -match [regex]::Escape($app.Name))){ Note ('BLOAT {0}: with nothing saved, {1} is not back in the group ({2}), so the case "saved after the page was loaded" shows nothing' -f $Ver,$app.Name,$fresh.Text) }else{
            [IO.File]::WriteAllText($file,'made up by QA'); Start-Sleep 20; $late=Read-Bulk "bloat-$Ver-saved-later"; $lateIn=($late.Asked -and $late.Text -match [regex]::Escape($app.Name))
            Say ('BLOAT {0}, a file saved after the page was loaded and no Reload: the number says {1}; {2}' -f $Ver,$late.Number,$late.Text)
            Assert-Fix $Ver 'BLOAT-58-saved-later' (-not $lateIn) ('a file saved in {0} after the page was loaded, no Reload pressed: the app is still offered in "Remove several at once": {1} (answered No, nothing was removed)' -f $app.Name,$lateIn)
        }
    }finally{ if(Test-Path -LiteralPath $file){ Remove-Item -LiteralPath $file -Force }; if(Test-Path -LiteralPath $shut){ [void](Invoke-Native { icacls.exe $shut /remove:d ('*'+$sid) }); Remove-Item -LiteralPath $shut -Recurse -Force -ErrorAction SilentlyContinue } }
}

# ---- 46
$stat=Join-Path $env:ProgramData 'YUMRAM\VpnStatus'
function Get-State([string]$N){ try{ return ([IO.File]::ReadAllText((Join-Path $stat ($N+'.json'))) | ConvertFrom-Json) }catch{ return $null } }
function Test-Both([string]$A,[string]$B){ $x=Get-State $A; $y=Get-State $B; return ($x -and $y -and [string]$x.State -eq 'Connected' -and [string]$y.State -eq 'Connected') }
$known='Not for websites','Protected','Leaking','Part of traffic','Not sure yet','No answer','Not hidden','Not checked','IPv6 leak','DNS leak','Check IPv6'
function Test-Vpn([string]$Ver,[string]$Pre){
    $free=@(1..2 | ForEach-Object { $x=New-Object Net.Sockets.UdpClient (New-Object Net.IPEndPoint ([Net.IPAddress]::Loopback),0); $p=([Net.IPEndPoint]$x.Client.LocalEndPoint).Port; $x.Close(); $p })
    $add=Join-Path $env:RUNNER_TEMP 'tunnels.ps1'
[IO.File]::WriteAllText($add,@'
param([string]$Root,[string]$Work,[string]$Client,[string]$Server,[int]$P1,[int]$P2)
$ErrorActionPreference="Stop"; . (Join-Path $Root "App\Bootstrap.ps1"); Initialize-YumConfig
$a=New-YumWgKeyPair; $b=New-YumWgKeyPair
# Only the test's own address range (kept for documentation, RFC 5737) goes into the VPN: websites don't.
$ca="[Interface]`nPrivateKey = $($a.Private)`nAddress = 10.78.1.2/32`nListenPort = $P2`n`n[Peer]`nPublicKey = $($b.Public)`nAllowedIPs = 203.0.113.0/24`nEndpoint = 127.0.0.1:$P1`nPersistentKeepalive = 15`n"
$cb="[Interface]`nPrivateKey = $($b.Private)`nAddress = 10.78.2.1/32`nListenPort = $P1`n`n[Peer]`nPublicKey = $($a.Public)`nAllowedIPs = 10.78.1.2/32`nEndpoint = 127.0.0.1:$P2`nPersistentKeepalive = 15`n"
$j1=Start-YumWireGuardAdd -Path (Join-Path $Work ($Server+".conf")) -Text $cb
for($i=0;$i -lt 360;$i++){ if([string](Get-Service -Name ("YumTunnel`$"+$j1.Name) -ErrorAction SilentlyContinue | ForEach-Object { $_.Status }) -eq "Running" -or $null -ne (Read-YumVpnAdminResult -Job $j1.Job)){ break }; Start-Sleep -Milliseconds 500 }
$j2=Start-YumWireGuardAdd -Path (Join-Path $Work ($Client+".conf")) -Text $ca
$r1=$null; $r2=$null
for($i=0;$i -lt 180 -and ($null -eq $r1 -or $null -eq $r2);$i++){
    Start-Sleep 1; if($null -eq $r1){ $r1=Read-YumVpnAdminResult -Job $j1.Job }; if($null -eq $r2){ $r2=Read-YumVpnAdminResult -Job $j2.Job }
    if($null -ne $r1 -and $null -eq $r2){ Start-Service -Name ("YumTunnel`$"+$j1.Name) -ErrorAction SilentlyContinue }
}
Remove-YumVpnStaging -Job $j1.Job; Remove-YumVpnStaging -Job $j2.Job
"ADD names $($j1.Name) $($j2.Name); server ok=$($r1.Ok); client ok=$($r2.Ok)"
'@,(New-Object Text.UTF8Encoding $true))
    $cli="yum-$Pre-client"; $srv="yum-$Pre-server"
    try{
        foreach($l in @(Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $add -Root $dir -Work $env:RUNNER_TEMP -Client "$Pre-client" -Server "$Pre-server" -P1 $free[0] -P2 $free[1] })){ if($l -match '^ADD |rror'){ Say $l } }
        for($i=0;$i -lt 40 -and -not (Test-Both $cli $srv);$i++){ Start-Sleep 2 }; if(-not (Test-Both $cli $srv)){ throw 'the VPN did not connect on this machine; nothing is judged' }
        Set-Config @{ClamAutoUpdate=$false}; Start-Yum; Invoke-El (Get-El 'Vpn'); Start-Sleep 15; $st=''; $txt=''
        for($try=1;$try -le 3;$try++){
            Invoke-El (Wait-Enabled 'HeroCheck' 60)
            for($i=0;$i -lt 45;$i++){ Start-Sleep 2; $txt=Get-VisText 'Details'; if($txt -and $txt -notmatch '^(Checking|Updated)' -and $txt -match '(?i)VPN|website|answer|connection'){ break } }
            $st=''; $l=Get-Vis 'Items'; if($l){ foreach($r in @($l.FindAll($TS::Descendants,$anyRow))){ $x=@(Get-RowTexts $r); if($x -contains 'What websites see'){ $st=[string]@($x | Where-Object { $known -contains $_ })[0] } } }
            if($st -and $st -notin 'No answer','Not checked'){ break }; Say ('VPN {0}: try {1} gave "{2}"; rows in the list: {3}; the text says "VPN working": {4}' -f $Ver,$try,$st,$(if($l){ @($l.FindAll($TS::Descendants,$anyRow)).Count }else{ 'no list' }),($txt -match 'VPN working')); Start-Sleep 20
        }
        if(-not $st -or $st -in 'No answer','Not checked'){ throw 'NO RESULT: the check got no answer from outside' }
        if(-not (Test-Both $cli $srv)){ throw 'NO RESULT: the VPN was not connected any more' }
        $says=($txt -match 'VPN working'); $starts=$txt.StartsWith('Your VPN is connected, but websites do not go through it.')
        Assert-Fix $Ver 'VPN-46' $(if($Ver -eq '5.29.0'){ -not $says -and $st -ne 'Protected' }else{ $st -eq 'Not for websites' -and $starts -and -not $says }) ('the VPN is on and websites don''t go through it; the row says "{0}"; the text says "VPN working": {1}; it starts with "Your VPN is connected, but websites do not go through it.": {2}' -f $st,$says,$starts)
    }finally{ Stop-Yum; foreach($x in $cli,$srv){ Stop-Service -Name ('YumTunnel$'+$x) -Force -ErrorAction SilentlyContinue; $null=Invoke-Native { sc.exe delete ('YumTunnel$'+$x) } } }
}

# ---- 86
function Read-Log{ try{ $s=New-Object IO.FileStream($logf,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]'ReadWrite,Delete'); try{ return @((New-Object IO.StreamReader($s)).ReadToEnd() -split "`r?`n") }finally{ $s.Dispose() } }catch{ return @() } }
function Get-Ver{ return ([IO.File]::ReadAllText((Join-Path $dir 'VERSION'))).Trim() }
function Test-Update([string]$Ver){
    Stop-Yum; [IO.File]::WriteAllText((Join-Path $dir 'VERSION'),'5.28.9'); $from=@(Read-Log).Count
    # the last check was 12 minutes ago: at the start none is due, at YUMRAM's next look 5 minutes later one is. So the scan runs first.
    Set-Config @{UpdateCheckEnabled=$true;UpdateAutoInstall=$true;UpdateLastCheck=(Get-Date).AddMinutes(-12).ToString('o');ClamAutoUpdate=$false}
    Start-Yum; $yp=@(Get-YumProcs $dir | ForEach-Object { [int]$_.ProcessId }); $gone={ @($yp | Where-Object { Get-Process -Id $_ -ErrorAction SilentlyContinue }).Count -eq 0 }
    Invoke-El (Wait-Enabled 'ClamFull' 120); $q=Wait-Box 'YUMRAM - Full scan' 20; if(-not $q){ throw 'no question before the full scan' }; Push-Box $q '1'; Start-Sleep 5
    if(-not (Get-Vis 'ClamStop')){ throw 'the full scan did not start' }; Say ('UPDATE {0}: full scan runs; "{1}"' -f $Ver,(Get-VisText 'ClamStatus')); Save-Screen "update-$Ver-scan"
    $sw=[Diagnostics.Stopwatch]::StartNew(); $ready=$false; $scan=$true; $status=''
    while($sw.Elapsed.TotalMinutes -lt 20 -and -not $ready -and -not (& $gone)){ Start-Sleep 2; $ready=[bool](@(Read-Log | Select-Object -Skip $from) -match 'downloaded and verified'); if(-not $ready){ $scan=[bool](Get-Vis 'ClamStop'); $status=Get-VisText 'ClamStatus'; if(-not $scan){ break } } }
    foreach($l in @(Read-Log | Select-Object -Skip $from | Where-Object { $_ -match '(?i)update' })){ Say ('LOG '+($l -replace [regex]::Escape($env:USERPROFILE),'<profile>')) }
    if(-not $scan){ throw ('NO RESULT: the scan ended before an update was ready ("{0}")' -f $status) }; if(-not $ready){ throw 'NO RESULT: no update was ready within 20 minutes' }
    Say ('UPDATE {0}: the update is ready after {1:N0} s; the last the scan said: "{2}"' -f $Ver,$sw.Elapsed.TotalSeconds,$status)
    if($Ver -eq '5.29.0'){
        for($i=0;$i -lt 60 -and -not (& $gone);$i++){ Start-Sleep 2 }; $cut=(& $gone); Save-Screen "update-$Ver-after"
        Assert-Fix $Ver 'UPDATE-86' (-not $cut) ('YUMRAM closed itself while the full scan was running: {0}; version file now {1}' -f $cut,(Get-Ver)); return
    }
    Invoke-El (Get-El 'NavOverview'); $say=''; for($i=0;$i -lt 30 -and -not (& $gone);$i++){ Start-Sleep 2; $say=Get-VisText 'UpdateText'; if($say -match 'It waits because'){ break } }; Save-Screen "update-$Ver-banner"
    Say ('UPDATE {0}: the banner says "{1}" / "{2}"' -f $Ver,(Get-VisText 'UpdateTitle'),$say); Start-Sleep 60; $alive=-not (& $gone); $still=$false
    if($alive){ Invoke-El (Get-El 'Security'); Start-Sleep 5; $still=[bool](Get-Vis 'ClamStop'); Say ('UPDATE {0}: a minute later YUMRAM is open, the scan runs: {1}; "{2}"' -f $Ver,$still,(Get-VisText 'ClamStatus')) }
    if($alive -and -not $still){ throw 'NO RESULT: the scan ended by itself before the minute was over' }
    Result 'UPDATE-86' ($alive -and $still -and $say -match 'It waits because a virus scan or security check is running') ('an update is ready and the full scan goes on: {0}; the banner says why it waits: {1}' -f ($alive -and $still),[bool]($say -match 'It waits because a virus scan'))
    if($still){
        Invoke-El (Get-Vis 'ClamStop'); $sw.Restart(); while($sw.Elapsed.TotalSeconds -lt 240 -and -not ((& $gone) -and (Get-Ver) -eq '5.29.0')){ Start-Sleep 2 }; $t=[int]$sw.Elapsed.TotalSeconds; Start-Sleep 25; Save-Screen "update-$Ver-installed"
        Result 'UPDATE-86-then' ((& $gone) -and (Get-Ver) -eq '5.29.0' -and @(Get-YumProcs $dir).Count -gt 0) ('after "Stop" the update goes in by itself: old YUMRAM closed {0}, version file {1}, after {2} s; YUMRAM is open again: {3}' -f (& $gone),(Get-Ver),$t,(@(Get-YumProcs $dir).Count -gt 0))
    }
}
foreach($r in @(@('5.29.0',$old,'old'),@('new',$Setup,'new'))){
    if($Which -ne 'both' -and $Which -ne $r[2]){ continue }; $ver=$r[0]
    try{
        Stop-Yum; Install-Qa $r[1]
        switch($Do){ 'Bloat'{ Set-Config @{ClamAutoUpdate=$false}; Start-Yum; Test-Bloat $ver } 'Vpn'{ Test-Vpn $ver $r[2] } 'Update'{ Test-Update $ver } }
    }catch{ $m=('error: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); Save-Screen "$Do-$ver-error"; if($ver -eq '5.29.0'){ Note "$Do $ver $m" }else{ Result "$Do" $false $m } }
}
# 25 Dec: one line GitHub shows on the run's page without a sign-in. Row names only, plus the line number of an error; never a row's text.
function Show-Rows{ $bad=@($script:Rows | Where-Object { -not $_.Pass } | ForEach-Object { $x=[string]$_.Id; if([string]$_.Detail -match '^error: .*\(line (\d+)\)$'){ $x+=' (error at line '+$Matches[1]+')' }; $x }); $good=@($script:Rows | Where-Object { $_.Pass } | ForEach-Object { [string]$_.Id })
    Write-Host ('::notice title=QA rows::part {0} on {1}: failed {2}: {3} | passed {4}: {5} | notes {6}' -f $Part,$os.Caption,$bad.Count,($bad -join ', '),$good.Count,($good -join ', '),$script:Notes) }
if($Do -ne 'Vpn'){ Say ('pictures: {0}, not looked at yet' -f @(Get-ChildItem $pics).Count) }; Stop-Yum; Show-Rows; Finish
