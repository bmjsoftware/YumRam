#requires -Version 5.1
# QA, 29 Dec 2026: an old published YUMRAM whose folder was moved with a link, automatic updates on (named as fixed in the changelog of 5.28.5).
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. No app code is built or changed; only published files are used, and each try downloads the
# published zip once more. The time of the last update check is set to 12 minutes before the first start, so that the test can read the window first.
# -Case Linked:
#   W0  the folder is a link, YUMRAM opens, the switch for automatic updates is on
#   L1  three times: YUMRAM closes by itself and the same old version opens again
#   L2  each time the log says that the update was not applied because of the link
#   S1  Settings > Updates: "Install new versions as soon as they come out" off, "Apply": the page says it is saved, the file says off
#   S2  no other choice in the settings file was changed by that
#   S3  50 minutes: the same YUMRAM stays open, at least two more update checks were made, nothing was installed
#   S4  the window offers the new version, so a new version was really there to install
#   S5  "Exit YUMRAM", opened again, 25 minutes with at least one more check: it stays open
#   S6  the Security page shows the same lines as before the switch (without numbers)
# -Case Plain: the control. The same version in an ordinary folder.
#   C1  it closes once, and the new version opens
param([Parameter(Mandatory=$true)][string]$Out,[string]$Tag='v5.28.4',[ValidateSet('Linked','Plain')][string]$Case='Linked')
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='LinkedFolder '+$Tag+' '+$Case
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0; $script:Notes=0; $script:Pids=@(); $script:Hold=$null
function Import-From([string]$File,[string[]]$Names,[switch]$Types){
    $f=Join-Path $PSScriptRoot $File; $tk=$null; $er=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($f,[ref]$tk,[ref]$er); if($er.Count){ throw "$File does not parse" }
    $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
    foreach($n in $Names){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n in $File" }; $x.Extent.Text }
    if($Types){ foreach($l in [IO.File]::ReadAllLines($f)){ if($l -match '^Add-Type '){ $l } } }
}
foreach($t in @(Import-From 'GuardStatus5290.ps1' @('Say','Result','Invoke-Native','Read-LogShared','Get-WindowAnswer','Find-All','Move-Pointer','Move-PointerToTaskbar','Find-SecurityButton') -Types)){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SecurityPage5293.ps1' @('Note','Finish','Set-Config','Stop-Yum','Start-Yum','Invoke-El'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'IdentifyServices.ps1' @('Get-El','Install-Qa','Get-Text'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'PagesA.ps1' @('New-Cond','Save-Screen','Select-Row'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SettingsSteps5290.ps1' @('Get-YumProcs'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SettingsKept5292.ps1' @('Push-Apply'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'StartHunt.ps1' @('Clean','Wide','Exit-ByTray'))){ . ([scriptblock]::Create($t)) }
Add-Type -AssemblyName System.Drawing,System.Windows.Forms,UIAutomationClient,UIAutomationTypes
$pics=Join-Path $Out 'pictures'; New-Item -ItemType Directory -Path $pics -Force | Out-Null
$AE=[Windows.Automation.AutomationElement]; $TS=[Windows.Automation.TreeScope]; $CT=[Windows.Automation.ControlType]
$dir=Join-Path $env:LOCALAPPDATA 'Programs\YUMRAM'; $copy='BMJ Software\YUMRAM NoPrompt'; $cfg=Join-Path $dir 'config.json'; $old=$Tag.TrimStart('v')
$label='Install new versions as soon as they come out'
function Get-Yum{ return @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { [string]$_.CommandLine -like '*\App\YUMRAM.ps1*' } | ForEach-Object { [int]$_.ProcessId }) }
function Get-Version{ try{ return ([IO.File]::ReadAllText((Join-Path $dir 'VERSION'))).Trim() }catch{ return 'not readable' } }
function Get-Cfg{ for($i=0;$i -lt 10;$i++){ try{ $fs=New-Object IO.FileStream($cfg,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]'ReadWrite, Delete')); try{ $c=(New-Object IO.StreamReader($fs)).ReadToEnd() | ConvertFrom-Json }finally{ $fs.Dispose() }; if($c){ return $c } }catch{}; Start-Sleep -Milliseconds 300 }; throw 'the settings file could not be read' }
function Get-LastCheck{ $c=Get-Cfg; if($c.PSObject.Properties['UpdateLastCheck']){ return [string]$c.UpdateLastCheck }; return '' }
function Get-Lines([string]$Like){ return @(@(Read-LogShared (Join-Path $dir 'YUMRAM.old.log'))+@(Read-LogShared (Join-Path $dir 'YUMRAM.log')) | Where-Object { $_ -match $Like }) }
function Connect-Yum{
    $sw=[Diagnostics.Stopwatch]::StartNew(); $sb=$null
    while($sw.Elapsed.TotalSeconds -lt 180 -and -not $sb){ Start-Sleep 3; $script:Pids=@(Get-Yum); if($script:Pids.Count){ $sb=Find-SecurityButton $script:Pids } }
    if(-not $sb){ throw 'YUMRAM''s window was not found within 180 s' }; $script:Win=$sb.Win; Start-Sleep 30
}
function Open-Updates{
    Invoke-El (Get-El 'Settings'); Start-Sleep 8; $g=$null
    foreach($type in $CT::ListItem,$CT::TabItem){ if(-not $g){ $g=$script:Win.FindFirst($TS::Descendants,(New-Object Windows.Automation.AndCondition((New-Cond $AE::NameProperty 'General'),(New-Cond $AE::ControlTypeProperty $type)))) } }
    if($g){ Select-Row $g; Start-Sleep 3; Say 'Settings, "General"' }else{ Say 'Settings has no page "General" in this version' }
    $b=Get-El 'UpdateAutoInstall'; if(-not $b -or [string]$b.Current.Name -notlike ($label+'*')){ throw 'the switch for automatic updates was not found' }
    Say ('the switch reads "{0}", on the screen without scrolling: {1}' -f $b.Current.Name,(-not $b.Current.IsOffscreen))
}
function Get-Switch{ return [string]([Windows.Automation.TogglePattern](Get-El 'UpdateAutoInstall').GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern)).Current.ToggleState }
function Read-Protection([string]$When){
    Invoke-El (Get-El 'Security'); Start-Sleep 25
    $l=@(foreach($e in @($script:Win.FindAll($TS::Descendants,(New-Cond $AE::ControlTypeProperty $CT::Text)))){ try{ $n=([string]$e.Current.Name -replace '\s+',' ').Trim(); if($n -match '(?i)guard|protect|real-time' -and $n.Length -lt 160){ $n } }catch{} })
    Say ('FACT Security page {0}: {1}' -f $When,(Clean (($l | Select-Object -First 8) -join ' / '))); return @($l | ForEach-Object { $_ -replace '\d+','#' } | Select-Object -Unique)
}
# Watches YUMRAM's own process. A round = it went away and another one came. Says how long there was none.
function Watch-Yum([int]$Rounds,[int]$Minutes){
    $sw=[Diagnostics.Stopwatch]::StartNew(); $now=@(Get-Yum); if($now.Count -ne 1){ throw ('{0} YUMRAM open at the start of the watch' -f $now.Count) }
    $id=$now[0]; $n=0; $gone=$null; $shown=@(Get-Lines 'downloaded and verified').Count; $began=Get-Date; $list=@()
    while($sw.Elapsed.TotalMinutes -lt $Minutes -and $n -lt $Rounds){
        Start-Sleep -Milliseconds 700
        if($null -eq $gone){
            if(-not (Get-Process -Id $id -ErrorAction SilentlyContinue)){ $gone=Get-Date; Say ('YUMRAM closed by itself, {0:N1} minutes after the watch or the last round began' -f ($gone-$began).TotalMinutes) }
            else{ $d=@(Get-Lines 'downloaded and verified').Count; if($d -gt $shown){ $shown=$d; Start-Sleep 4; Save-Screen ('round-{0}-before-closing' -f ($n+1)) } }
        }else{
            $x=@(Get-Yum | Where-Object { $_ -ne $id })
            if($x.Count){ $n++; $s=((Get-Date)-$gone).TotalSeconds; Say ('round {0}: another YUMRAM started after {1:N0} s; VERSION now {2}' -f $n,$s,(Get-Version)); $list+=$s; $id=$x[0]; $gone=$null; $began=Get-Date }
            elseif(((Get-Date)-$gone).TotalSeconds -gt 180){ Say 'no YUMRAM came back within 3 minutes'; break }
        }
    }
    return [pscustomobject]@{Rounds=$n;Open=($null -eq $gone);Id=$id;Minutes=$sw.Elapsed.TotalMinutes}
}
# Watches that nothing happens, and counts the update checks made meanwhile.
function Watch-Quiet([int]$Minutes){
    $before=@(Get-Yum) -join ','; $last=Get-LastCheck; $checks=0; $inst=@(Get-Lines 'Automatic update: installing').Count; $sw=[Diagnostics.Stopwatch]::StartNew(); $stay=$true
    while($sw.Elapsed.TotalMinutes -lt $Minutes){ Start-Sleep 10; if((@(Get-Yum) -join ',') -ne $before){ $stay=$false; Say ('after {0:N1} minutes it was no longer the same YUMRAM' -f $sw.Elapsed.TotalMinutes); break }; $c=Get-LastCheck; if($c -ne $last){ $last=$c; $checks++; Say ('update check {0} after {1:N1} minutes' -f $checks,$sw.Elapsed.TotalMinutes) } }
    return [pscustomobject]@{Same=$stay;Checks=$checks;Installs=(@(Get-Lines 'Automatic update: installing').Count-$inst);Minutes=$sw.Elapsed.TotalMinutes}
}
try{
    $os=Get-CimInstance Win32_OperatingSystem; Say ('Machine: {0} build {1}; published {2}, case {3}' -f $os.Caption,$os.BuildNumber,$Tag,$Case)
    # D-148: this machine never sends samples to Microsoft.
    try{ Set-MpPreference -SubmitSamplesConsent NeverSend -ErrorAction Stop }catch{ Say ('setting "never send samples": {0}' -f $_.Exception.Message) }; Start-Sleep 3
    $sc=[int](Get-MpPreference).SubmitSamplesConsent; Say ('samples: {0} (2 = never sent; not equal to a home PC with Windows'' defaults)' -f $sc); if($sc -ne 2){ throw 'NO RESULT: this machine might send samples' }
    $n="YUMRAM-Setup-$old.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
    $d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $file=Join-Path $d $n; if((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $sha){ throw 'not the published file' }
    Install-Qa $file
    if($Case -eq 'Linked'){
        $drive=@(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | Where-Object { $_.DeviceID -ne 'C:' -and $_.FreeSpace -gt 2GB })[0]; $place=$(if($drive){ $drive.DeviceID+'\QaMoved' }else{ 'C:\QaMoved' })
        New-Item -ItemType Directory -Path $place -Force | Out-Null; Copy-Item -LiteralPath $dir -Destination (Join-Path $place 'YUMRAM') -Recurse -Force; Remove-Item -LiteralPath $dir -Recurse -Force
        $o=Invoke-Native { cmd /c mklink /J "$dir" "$place\YUMRAM" }; Say ('moved to {0}, link in the old place: exit {1}' -f $place,$LASTEXITCODE)
    }
    $link=[bool]((New-Object IO.DirectoryInfo $dir).Attributes -band [IO.FileAttributes]::ReparsePoint)
    Set-Config @{UpdateCheckEnabled=$true;Logging=$true;UpdateLastCheck=(Get-Date).AddMinutes(-12).ToString('o')}
    Start-Yum
    if($Case -eq 'Plain'){
        $w=Watch-Yum 1 40; Start-Sleep 60; $v=Get-Version; Result 'C1' (-not $link -and $w.Rounds -eq 1 -and $v -ne $old -and @(Get-Yum).Count -eq 1) ('ordinary folder: rounds {0}, version before {1}, now {2}, YUMRAM open: {3}' -f $w.Rounds,$old,$v,@(Get-Yum).Count)
        Save-Screen 'control-after'; $planned=1
    }else{
        $planned=9
        $p0=Read-Protection 'before'; Open-Updates; $s0=Get-Switch; Save-Screen '0-switch-on'
        Result 'W0' ($link -and $s0 -eq 'On' -and (Get-Version) -eq $old) ('the folder is a link: {0}; version {1}; the switch: {2}' -f $link,(Get-Version),$s0)
        $w=Watch-Yum 3 100; $no=@(Get-Lines 'Updater: update not applied'); $why=@($no | Where-Object { $_ -match '(?i)link' })
        Result 'L1' ($w.Rounds -eq 3 -and $w.Open -and (Get-Version) -eq $old) ('rounds {0} in {1:N0} minutes; version still {2}' -f $w.Rounds,$w.Minutes,(Get-Version))
        foreach($l in $no){ Say ('    log: {0}' -f (Clean $l)) }; Result 'L2' ($no.Count -ge 3 -and $why.Count -eq $no.Count) ('refused {0} times, because of the link {1} times' -f $no.Count,$why.Count)
        Say ('DOWNLOADS: 1 installer of {0}, and {1} zip(s) of the newest version by YUMRAM itself' -f $old,@(Get-Lines 'downloaded and verified').Count)
        if($w.Rounds -lt 1){ foreach($l in @(Get-Lines '(?i)update' | Select-Object -Last 8)){ Say ('    log: {0}' -f (Clean $l)) }; throw 'NO RESULT: no round was seen, so switching off proves nothing' }

        Connect-Yum; Save-Screen '1-opened-again'; Open-Updates; $c0=Get-Cfg
        $t=[Windows.Automation.TogglePattern](Get-El 'UpdateAutoInstall').GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern); if([string]$t.Current.ToggleState -eq 'On'){ $t.Toggle(); Start-Sleep 2 }
        $said=Push-Apply; Save-Screen '2-switch-off'; $c1=Get-Cfg
        Result 'S1' ($said -match 'saved' -and (Get-Switch) -eq 'Off' -and $c1.UpdateAutoInstall -eq $false) ('the page says "{0}"; the switch: {1}; in the file: {2}' -f $said,(Get-Switch),$c1.UpdateAutoInstall)
        $names=@(@($c0.PSObject.Properties.Name)+@($c1.PSObject.Properties.Name) | Select-Object -Unique); $diff=@($names | Where-Object { (ConvertTo-Json -InputObject $c0.$_ -Depth 8 -Compress) -cne (ConvertTo-Json -InputObject $c1.$_ -Depth 8 -Compress) })
        $new=@($diff | Where-Object { $_ -notin @($c0.PSObject.Properties.Name) }); Say ('FACT changed in the settings file: {0}; of these new names: {1}' -f ($diff -join ', '),($new -join ', '))
        Result 'S2' (-not @($diff | Where-Object { $_ -ne 'UpdateAutoInstall' -and $_ -ne 'UpdateLastCheck' -and $_ -notin $new }).Count) ('changed besides the switch: {0}' -f (@($diff | Where-Object { $_ -ne 'UpdateAutoInstall' }) -join ', '))
        $q=Watch-Quiet 50; Result 'S3' ($q.Same -and $q.Checks -ge 2 -and $q.Installs -eq 0 -and (Get-Version) -eq $old) ('{0:N0} minutes: same YUMRAM open {1}, update checks {2}, installs begun {3}' -f $q.Minutes,$q.Same,$q.Checks,$q.Installs)
        Connect-Yum; $title=Get-Text 'UpdateTitle'; $text=Wide (Get-Text 'UpdateText'); Save-Screen '3-after-50-minutes'; Result 'S4' ($title -match '^YUMRAM [0-9.]+ is available') ('the window says "{0}": "{1}"' -f $title,$text)
        $p1=Read-Protection 'after'; Save-Screen '4-security'
        $e=Exit-ByTray ([int[]]$script:Pids); Say ('Exit YUMRAM: {0}' -f $e); if($e -notlike 'PASS*'){ throw 'YUMRAM was not closed by its icon' }
        Start-Yum; $q=Watch-Quiet 25; $c=Get-Cfg; Result 'S5' ($q.Same -and $q.Checks -ge 1 -and $q.Installs -eq 0 -and $c.UpdateAutoInstall -eq $false) ('opened again, {0:N0} minutes: same YUMRAM open {1}, update checks {2}, installs begun {3}, the switch in the file: {4}' -f $q.Minutes,$q.Same,$q.Checks,$q.Installs,$c.UpdateAutoInstall)
        $gone=@($p0 | Where-Object { $_ -notin $p1 }); $more=@($p1 | Where-Object { $_ -notin $p0 }); foreach($x in $gone){ Say ('    only before: {0}' -f (Clean $x)) }; foreach($x in $more){ Say ('    only after: {0}' -f (Clean $x)) }
        Result 'S6' ($p0.Count -gt 0 -and -not $gone.Count -and -not $more.Count) ('lines about protection before {0}, after {1}; only before {2}, only after {3}' -f $p0.Count,$p1.Count,$gone.Count,$more.Count)
    }
}catch{ if(-not $planned){ $planned=$(if($Case -eq 'Plain'){ 1 }else{ 9 }) }; Result 'WHOLE' $false ('error: {0} (line {1})' -f (Clean $_.Exception.Message),$_.InvocationInfo.ScriptLineNumber); Save-Screen 'error' }
$ran=@($script:Rows | Where-Object { $_.Id -ne 'WHOLE' }).Count; Result 'END' ($ran -eq $planned) ('rows run / rows planned: {0} / {1}' -f $ran,$planned)
Say ('pictures: {0}, not looked at yet' -f @(Get-ChildItem $pics).Count); Stop-Yum; Finish
