#requires -Version 5.1
# QA, 22 Dec 2026 (T-DEL-SEND, Q-019): "Games saved before this can still be shared while sharing is on. To stop that, turn off
# sharing or delete the saved sessions." The real, installed YUMRAM with "Detect games automatically" off, on GitHub's machines only.
# YUMRAM sends waiting games by itself two minutes after it starts (Q-014), so every case is a start with one saved game.
#   CONTROL  sharing on, one saved game: it is sent once, as the text says
#   DELETE   Settings > CPU and gaming > "Delete saved game sessions" > Delete, before the two minutes are up: nothing is sent, also not after a new start
#   OFF      Settings > Privacy and data > "Share my game results" off > Apply: nothing is sent, also not after a new start, nor when sharing is on again
#   ALIVE    a new saved game with fresh settings: sent (the stand-in and YUMRAM's sending still work at the end)
# Nothing can reach the live results server: its name goes to 0.0.0.0 on this machine and YUMRAM's address is a stand-in here.
param([Parameter(Mandatory=$true)][string]$Out,[string]$Setup='',[string]$SetupSha='',[string]$Tag='',[string]$Version='')
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
if(-not $Setup){ throw 'this test needs a built setup' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='DelSend'
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0; $script:Notes=0

function Import-From([string]$File,[string[]]$Names,[switch]$Types){
    $f=Join-Path $PSScriptRoot $File; $tk=$null; $er=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($f,[ref]$tk,[ref]$er); if($er.Count){ throw "$File does not parse" }
    $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
    foreach($n in $Names){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n in $File" }; $x.Extent.Text }
    if($Types){ foreach($l in [IO.File]::ReadAllLines($f)){ if($l -match '^Add-Type '){ $l } } }
}
foreach($t in @(Import-From 'GuardStatus5290.ps1' @('Say','Result','Invoke-Native','Read-LogShared','Get-LogSince','Get-YumProcs','Get-WindowAnswer','Find-All','Move-Pointer','Move-PointerToTaskbar','Find-SecurityButton','Get-AllNames') -Types)){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SecurityPage5293.ps1' @('Note','Finish','Set-Config','Stop-Yum','Start-Yum','Get-El','Invoke-El','Save-Picture'))){ . ([scriptblock]::Create($t)) }
Add-Type -AssemblyName System.Drawing
$pics=Join-Path $Out 'pictures'; New-Item -ItemType Directory -Path $pics -Force | Out-Null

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
Say ('Machine: {0} build {1}; DelSend; YUMRAM {2}, setup SHA-256 {3}, {4}' -f $os.Caption,$os.BuildNumber,$v,$h.ToLowerInvariant(),$src)
$dir=Join-Path $env:LOCALAPPDATA 'QaDelSend\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'; $cfgFile=Join-Path $dir 'config.json'
$p=Start-Process -FilePath $Setup -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
if($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw ('setup exit {0}' -f $p.ExitCode) }

$A=[Windows.Automation.AutomationElement]; $TS=[Windows.Automation.TreeScope]
function Open-Tab([string]$Name){
    $c=New-Object Windows.Automation.AndCondition((New-Object Windows.Automation.PropertyCondition($A::ControlTypeProperty,[Windows.Automation.ControlType]::TabItem)),(New-Object Windows.Automation.PropertyCondition($A::NameProperty,$Name)))
    $t=$script:Win.FindFirst($TS::Descendants,$c); if(-not $t){ throw "no page '$Name' in Settings" }
    ([Windows.Automation.SelectionItemPattern]$t.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern)).Select(); Start-Sleep 3
}
function Get-In($Parent,[string]$Id){ return $Parent.FindFirst($TS::Descendants,(New-Object Windows.Automation.PropertyCondition($A::AutomationIdProperty,$Id))) }
$live='yumram-results.bmjsoftware.workers.dev'; $port=8443; $endpoint="https://localhost:$port"
$hostsPath=Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'; $hostsBefore=[IO.File]::ReadAllBytes($hostsPath); $listener=$null; $cert=$null; $sess=Join-Path $dir 'game-sessions.json'
function Get-Sends{ return @(Get-ChildItem -LiteralPath $got -Filter '*-submit.json' -ErrorAction SilentlyContinue).Count }
function Wait-Send([int]$Before,[int]$Seconds){ $w=[Diagnostics.Stopwatch]::StartNew(); while($w.Elapsed.TotalSeconds -lt $Seconds -and (Get-Sends) -le $Before){ Start-Sleep 3 }; return ((Get-Sends)-$Before) }
function Set-Case([hashtable]$More=@{}){   # one saved game from an hour ago and settings as after a "yes" to sharing; no send so far
    Stop-Yum; if(@(Get-YumProcs $dir).Count){ throw 'YUMRAM is still open' }; Remove-Item -LiteralPath $cfgFile -Force -ErrorAction SilentlyContinue
    $c=@{AutoDetectGames=$false;CommunityEndpoint=$endpoint;CommunityEndpoint5287=$true;CommunityOneSwitch5289=$true;CommunityShareResults=$true;CommunityShareAsked=$true;CommunityGamesListVersion=2;CommunityFirstSendNotice=$true}; foreach($k in $More.Keys){ $c[$k]=$More[$k] }; Set-Config $c
    $s=[ordered]@{Name='REPO';Local=$false;Started=(Get-Date).AddMinutes(-60).ToString('o');Minutes=30;UserGoalGB=6;GameGoalGB=$null;StartAvailableGB=8.2;MinAvailableGB=3.1;TopUps=1;FreedGB=0.4;CpuAvg=30;CpuMax=70;GpuMax=$null;MaxTempC=80;Priority='Kept';Device='Laptop';OnBattery=$false;GpuState='Good';GpuText='';GpuPath='';PowerMode='Balanced';VramPeakPct=$null;CommitPeakPct=50;CareLevel='Balanced';CareOff=$true;Community=$null}
    [IO.File]::WriteAllText($sess,(ConvertTo-Json -InputObject @($s) -Depth 4),(New-Object Text.UTF8Encoding $false))
}
function Get-Cfg([string]$Name){ for($i=0;$i -lt 5;$i++){ try{ $c=[IO.File]::ReadAllText($cfgFile) | ConvertFrom-Json; return $(if($c.PSObject.Properties[$Name]){ [string]$c.$Name }else{ 'not in the file' }) }catch{ Start-Sleep 1 } }; return 'unreadable' }
function Show-Log([datetime]$Since){ foreach($l in @(Get-LogSince $logf $Since | Where-Object { $_ -match 'Community:|Saved game sessions deleted|Game detected' } | Select-Object -First 8)){ Say ('LOG '+$l) } }
try{
    # ---------------------------------------------------------------- guard 1: the live server's name goes nowhere
    $e=[Text.Encoding]::GetEncoding(28591); $t=$e.GetString($hostsBefore); $sep=$(if($t.Length -and -not $t.EndsWith("`n")){"`r`n"}else{''})
    [IO.File]::WriteAllBytes($hostsPath,$e.GetBytes($t+$sep+"0.0.0.0 $live`r`n")); try{ Clear-DnsClientCache }catch{}
    $res=''; try{ $res=@([Net.Dns]::GetHostAddresses($live) | ForEach-Object { $_.IPAddressToString }) -join ',' }catch{ $res='not resolved' }
    Say ('guard: hosts sends {0} to 0.0.0.0 (it resolves to: {1})' -f $live,$res)
    if($res -notmatch '^(0\.0\.0\.0|not resolved)$'){ throw ('the hosts guard does not hold ({0}); stopping before anything starts' -f $res) }
    # ---------------------------------------------------------------- the stand-in results server (localhost only)
    $cert=New-SelfSignedCertificate -DnsName 'localhost' -CertStoreLocation 'Cert:\LocalMachine\My' -NotAfter (Get-Date).AddDays(1) -FriendlyName 'QA stand-in 5293'
    $cer=Join-Path $Out 'standin.cer'; [void](Export-Certificate -Cert $cert -FilePath $cer); [void](Import-Certificate -FilePath $cer -CertStoreLocation 'Cert:\LocalMachine\Root')
    $app='{6f1c2a51-5293-4a5e-9d3c-0a1b2c3d4e5f}'
    foreach($ip in @("0.0.0.0:$port","[::]:$port")){ $o=Invoke-Native { netsh http add sslcert ipport=$ip certhash=$($cert.Thumbprint) appid=$app }; if($LASTEXITCODE){ throw ('netsh sslcert {0}: {1}' -f $ip,($o -join ' ')) } }
    $got=Join-Path $Out 'stand-in'; New-Item -ItemType Directory -Path $got | Out-Null
    # Round one (run 51023244022, 22 Dec): G1's selftest timed out on both images. My fault: every loop below started a NEW
    # BeginGetContext while the old one was still waiting, and a request completes the OLDEST one, whose handle nobody
    # watched anymore, so no request was ever answered. Now one pending wait at a time, and the job says when it listens.
    $listener=Start-Job -ArgumentList $port,$got -ScriptBlock { param($Port,$Got)
        $l=New-Object Net.HttpListener; $l.Prefixes.Add("https://localhost:$Port/"); $l.Start(); $n=0; $end=(Get-Date).AddMinutes(60)
        [IO.File]::WriteAllText((Join-Path $Got 'listening.txt'),(Get-Date -Format 'HH:mm:ss')); $a=$null
        while((Get-Date) -lt $end){
            if($null -eq $a){ $a=$l.BeginGetContext($null,$null) }
            if(-not $a.AsyncWaitHandle.WaitOne(1000)){ continue }
            $c=$l.EndGetContext($a); $a=$null; $n++
            $body=(New-Object IO.StreamReader($c.Request.InputStream,[Text.Encoding]::UTF8)).ReadToEnd()
            $path=$c.Request.Url.AbsolutePath
            [IO.File]::WriteAllText((Join-Path $Got ('{0:D2}-{1}.json' -f $n,($path.Trim('/') -replace '[^a-z]',''))),$body,(New-Object Text.UTF8Encoding $false))
            Add-Content -LiteralPath (Join-Path $Got 'requests.txt') -Value ('{0:HH:mm:ss} {1} {2} {3} bytes UA={4}' -f (Get-Date),$c.Request.HttpMethod,$path,[Text.Encoding]::UTF8.GetByteCount($body),$c.Request.UserAgent)
            $out=[Text.Encoding]::UTF8.GetBytes($(if($path -in '/submit','/selftest'){'{"ok":true}'}else{'{"ok":false}'})); $c.Response.ContentType='application/json'; $c.Response.OutputStream.Write($out,0,$out.Length); $c.Response.Close()
        }
        $l.Stop()
    }
    $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.Elapsed.TotalSeconds -lt 60 -and -not (Test-Path -LiteralPath (Join-Path $got 'listening.txt')) -and $listener.State -eq 'Running'){ Start-Sleep 1 }
    if(-not (Test-Path -LiteralPath (Join-Path $got 'listening.txt'))){ throw ('the stand-in did not start listening in 60 s (job {0}: {1}); stopping, nothing else tried' -f $listener.State,((Receive-Job $listener -ErrorAction SilentlyContinue 2>&1 | ForEach-Object { [string]$_ }) -join ' | ')) }
    # The stand-in must answer over HTTPS with a trusted certificate, as YUMRAM's WebClient needs; otherwise stop here.
    [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $r=$null; $errs=@()
    foreach($try in 1..3){
        try{ $rq=[Net.HttpWebRequest]::Create("$endpoint/selftest"); $rq.Method='POST'; $rq.Timeout=15000; $rq.ContentType='application/json'; $bd=[Text.Encoding]::UTF8.GetBytes('{}'); $rq.ContentLength=$bd.Length; $st=$rq.GetRequestStream(); $st.Write($bd,0,$bd.Length); $st.Close()
            $rs=$rq.GetResponse(); $r=(New-Object IO.StreamReader($rs.GetResponseStream())).ReadToEnd(); $rs.Close(); break }
        catch{ $errs+=('try {0}: {1}' -f $try,$_.Exception.Message); Start-Sleep 2 }
    }
    if($null -eq $r){
        $tcp=@(Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue | ForEach-Object { $_.LocalAddress }) -join ','
        throw ('the HTTPS stand-in does not work here ({0}; listening on {1}; job {2}: {3}); stopping, nothing else tried' -f ($errs -join ' / '),$(if($tcp){$tcp}else{'nothing'}),$listener.State,((Receive-Job $listener -Keep -ErrorAction SilentlyContinue 2>&1 | ForEach-Object { [string]$_ }) -join ' | '))
    }
    Say ('stand-in: {0} answers {1} with a certificate trusted on this machine only' -f $endpoint,$r)

    foreach($case in 'CONTROL','DELETE','OFF','ALIVE'){
        try{
            Set-Case; $n=Get-Sends; $t0=Get-Date; Start-Yum; $early=(Get-Sends)-$n
            if($case -in 'CONTROL','ALIVE'){ $k=Wait-Send $n 300; Start-Sleep 20; $k=(Get-Sends)-$n; Show-Log $t0; Result $case ($k -eq 1 -and (Get-Cfg 'AutoDetectGames') -eq 'False') ('detection off, sharing on, one saved game: sent {0} times (must be 1); detection in the settings file: {1}' -f $k,(Get-Cfg 'AutoDetectGames')); continue }
            Invoke-El (Get-El 'Settings'); Start-Sleep 6
            if($case -eq 'DELETE'){
                Open-Tab 'CPU and gaming'; Invoke-El (Get-El 'GameSessionsDelete')
                $c=New-Object Windows.Automation.PropertyCondition($A::NameProperty,'YUMRAM - Delete saved game sessions'); $q=$null
                for($i=0;$i -lt 20 -and -not $q;$i++){ Start-Sleep 1; $q=$script:Win.FindFirst($TS::Descendants,$c); if(-not $q){ $q=$A::RootElement.FindFirst($TS::Children,$c) } }
                if(-not $q){ throw 'the question before deleting did not open' }; Save-Picture 'DELETE-question'; Invoke-El (Get-In $q 'Ok'); Start-Sleep 2
                $done=(-not (Test-Path -LiteralPath $sess)); $what='saved games file gone {0}' -f $done
            } else {
                Open-Tab 'Privacy and data'; $b=Get-El 'CommunityShareResults'; $tp=[Windows.Automation.TogglePattern]$b.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern); $was=[string]$tp.Current.ToggleState; if($was -eq 'On'){ $tp.Toggle() }; Start-Sleep 1
                Invoke-El (Get-El 'Apply'); Start-Sleep 4; $done=($was -eq 'On' -and (Get-Cfg 'CommunityShareResults') -eq 'False'); $what='switch was {0}, sharing in the settings file now {1}, saved games still there {2}' -f $was,(Get-Cfg 'CommunityShareResults'),(Test-Path -LiteralPath $sess)
            }
            $took=((Get-Date)-$t0).TotalSeconds; Save-Picture "$case-after"; if(((Get-Sends)-$n) -gt 0){ Note ('{0}: the game went out before the button was pressed ({1:N0} s after the start); not judged' -f $case,$took); continue }
            $k1=Wait-Send $n 240; Show-Log $t0; Stop-Yum; $t1=Get-Date; Start-Yum; $k2=Wait-Send $n 240; Show-Log $t1
            Result $case ($done -and $k1 -eq 0 -and $k2 -eq 0) ('{0}; done {1:N0} s after the start; sent in the 4 minutes after it {2}, after a new start {3} (both must be 0)' -f $what,$took,$k1,$k2)
            if($case -eq 'OFF'){   # "games played before this moment are never sent": on again
                Stop-Yum; $o=[IO.File]::ReadAllText($cfgFile) | ConvertFrom-Json; $o.CommunityShareResults=$true; [IO.File]::WriteAllText($cfgFile,($o | ConvertTo-Json -Depth 8),(New-Object Text.UTF8Encoding $false)); $t2=Get-Date; Start-Yum; $k3=Wait-Send $n 240; Show-Log $t2
                Result 'OFF-then-on' ($k3 -eq 0 -and (Get-Cfg 'CommunityShareResults') -eq 'True') ('sharing on again: the game from before was sent {0} times (must be 0)' -f $k3) }
        }catch{ Result $case $false ('error: '+$_.Exception.Message) }
    }
}catch{ Result 'START' $false ('error: '+$_.Exception.Message) }finally{
    try{ Stop-Yum }catch{}
    if($listener){ Stop-Job $listener -ErrorAction SilentlyContinue; Remove-Job $listener -Force -ErrorAction SilentlyContinue }
    foreach($ip in @("0.0.0.0:$port","[::]:$port")){ [void](Invoke-Native { netsh http delete sslcert ipport=$ip }) }
    if($cert){ foreach($st in 'Cert:\LocalMachine\My','Cert:\LocalMachine\Root'){ Get-ChildItem $st | Where-Object { $_.Thumbprint -eq $cert.Thumbprint } | Remove-Item -Force -ErrorAction SilentlyContinue } }
    try{ [IO.File]::WriteAllBytes($hostsPath,$hostsBefore) }catch{ Say 'the hosts file was not put back' }
}
if(@($script:Rows | Where-Object { $_.Id -match '^(CONTROL|DELETE|OFF|OFF-then-on|ALIVE)$' }).Count -lt 5){ Result 'EVIDENCE' $false 'not every row was judged in this run' }
Say 'NOT TESTED here: real clicks, a game that is running while its sessions are deleted.'; Finish
