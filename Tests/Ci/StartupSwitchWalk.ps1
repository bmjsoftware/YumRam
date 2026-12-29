#requires -Version 5.1
# YUMRAM QA (29 Dec 2026): an app that starts for everyone on the PC was set to "Start 1 minute after sign-in". Which step
# makes it start with Windows again? Followed on the screen, with the published version, with and without administrator rights.
#   C0  control: the test account's programs have no administrator rights
#   Y0  control: with the rights, "Start 1 minute after sign-in" switches the app off in Windows and writes YUMRAM's list
#   Y1  control: with the rights, "Start normally" switches it on again
#   Y2  answer: the same button without the rights: is the app on, and what does the page say?
#   Y3  answer: after the account without the rights has uninstalled YUMRAM (quiet): is the app on?
#   W0  control: Task Manager without the rights switches on an app that starts only for this account
#   W1  answer: Task Manager without the rights, the app for everyone
#   W2  answer: Windows' Settings > Apps > Startup without the rights (NOT RUN when Windows doesn't open it for that account)
#   S1  the same as W2, but the account has really signed in (a remote desktop session on the machine itself, Server only)
#   W3  answer: Windows' Settings with the rights
#   W4  answer: Task Manager with the rights
#   S2  the same as S1 for an app that starts only for this account
#   W5  answer: Windows' Settings, an app that starts only for the account in use and has a curly bracket in its name
# -Short: only S2, S1, W3 and W5 (the other answers are from the second go, 38d416f).
# Answers are not passes. W1 counts only with W0. "On" is what Windows keeps for its own switch; nobody signs in again here.
# LIMITS: test machines, not home PCs; a fresh second account that is started from the first one's desktop, not signed in
# by itself; the two apps are made by this test and do nothing.
# GitHub's machines only. Account names and profile folders are never printed.
param([Parameter(Mandatory=$true)][string]$Out,[string]$Tag='v5.29.2',[string]$Label='',[switch]$SignedIn,[switch]$Short)
$ErrorActionPreference='Stop'; Set-StrictMode -Version 2
$mark='C:\QaPerson\github-machine.txt'   # made below, only after this guard: the signed-in account has no GitHub variables
if(-not ($SignedIn -and [IO.File]::Exists($mark)) -and ([string]$env:GITHUB_ACTIONS -ne 'true' -or [string]$env:RUNNER_ENVIRONMENT -ne 'github-hosted')){ throw 'This runs only on a GitHub Actions machine, never on a PC (it makes an account, installs, starts and ends YUMRAM).' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$script:OutFile=Join-Path $Out $(if($SignedIn){'signed-in.txt'}else{'startup-switch-walk.txt'}); $script:RowFile=Join-Path $Out $(if($SignedIn){'signed-in-rows.txt'}else{'rows.txt'}); $script:Bad=0; $script:Dir=''
$who='qaperson'; $work='C:\QaPerson'; $made=$false; $everyone='QA Harbour Everyone'; $ownApp='QA Harbour Own'
$approved='SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'; $run='SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
function Clean([string]$t){ $t=((($t -replace '\s+',' ') -replace '(?i)[a-z]:\\Users\\(?!Public)[^\\\s";]+','<profile>') -replace '\S+@\S+','[address]' -replace [regex]::Escape($who),'<the person>' -replace [regex]::Escape($env:USERNAME),'<the other account>' -replace [regex]::Escape($env:COMPUTERNAME),'<the PC>').Trim(); if($t.Length -gt 500){ $t=$t.Substring(0,500)+' (cut)' }; return $t }
function Say([string]$t){ $l=('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'),(Clean $t)); Write-Host $l; Add-Content -LiteralPath $script:OutFile -Value $l -Encoding UTF8 }
function Keep([string]$Step,[string]$Text){ $t=((($Text -replace '\s+',' ') -replace '(?i)[a-z]:\\Users\\(?!Public)[^\\\s";]+','<profile>') -replace '\S+@\S+','[address]' -replace [regex]::Escape($who),'<the person>' -replace [regex]::Escape($env:COMPUTERNAME),'<the PC>'); if($t.Length -gt 3500){ $t=$t.Substring(0,3500)+' (cut)' }; Add-Content -LiteralPath $script:RowFile -Value ('{0}|{1}' -f $Step,$t) -Encoding UTF8 }   # the workflow shows these lines, nine a step
function Note([string]$Step,[string]$Text){ Say ('ROW {0}: {1}' -f $Step,$Text); Keep $Step (Clean $Text) }
function Row([string]$Step,[bool]$Ok,[string]$Text){ if(-not $Ok){ $script:Bad++ }; Note $Step ('{0}: {1}' -f $(if($Ok){'PASS'}else{'FAIL'}),$Text) }
function Invoke-Native([scriptblock]$Call){ $e=$ErrorActionPreference; $ErrorActionPreference='Continue'; try{ return @(& $Call 2>&1 | ForEach-Object { [string]$_ }) }finally{ $ErrorActionPreference=$e } }

# ---- the two switches, as Windows keeps them
function Get-Everyone{
    $k=[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($approved); if($null -eq $k){ return 'on (no entry)' }
    try{ $v=$k.GetValue($everyone) }finally{ $k.Close() }
    if($v -isnot [byte[]]){ return 'on (no entry)' }; if($v[0] -band 1){ return 'off' }; return 'on'
}
function Set-EveryoneOff{ $k=[Microsoft.Win32.Registry]::LocalMachine.CreateSubKey($approved); try{ $b=New-Object byte[] 12; $b[0]=3; $k.SetValue($everyone,$b,[Microsoft.Win32.RegistryValueKind]::Binary) }finally{ $k.Close() } }
function Get-Here([string]$Name){ $k=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($approved); if($null -eq $k){ return "no entry" }; try{ $v=$k.GetValue($Name) }finally{ $k.Close() }; if($v -isnot [byte[]]){ return "no entry" }; if($v[0] -band 1){ return "off" }; return "on" }
function Set-HereOff([string]$Name){ $k=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($approved); try{ $b=New-Object byte[] 12; $b[0]=3; $k.SetValue($Name,$b,[Microsoft.Win32.RegistryValueKind]::Binary) }finally{ $k.Close() } }
function Invoke-Person([string]$File,[string[]]$With,[switch]$Wait){
    $p=Start-Process -FilePath $File -ArgumentList $With -Credential $script:Cred -LoadUserProfile -WorkingDirectory $work -PassThru; $null=$p.Handle
    if($Wait -and -not $p.WaitForExit(300000)){ throw ('a program of the person did not end in 5 min: '+[IO.Path]::GetFileName($File)) }
    return $p
}
$cmd=Join-Path $env:SystemRoot 'System32\cmd.exe'
function Get-Own{
    [void](Invoke-Person $cmd @('/c',('reg query "HKCU\{0}" /v "{1}" > C:\QaPerson\out\own.txt 2>&1' -f $approved,$ownApp)) -Wait)
    $t=[string](Get-Content -LiteralPath (Join-Path $work 'out\own.txt') -Raw)
    if($t -match 'REG_BINARY\s+([0-9A-Fa-f]{2})'){ if([Convert]::ToInt32($Matches[1],16) -band 1){ return 'off' }; return 'on' }; return 'no entry'
}
function Set-OwnOff{ [void](Invoke-Person $cmd @('/c',('reg add "HKCU\{0}" /v "{1}" /t REG_BINARY /d 030000000000000000000000 /f' -f $approved,$ownApp)) -Wait) }

# ---- the screen
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
$tree=[Windows.Automation.TreeScope]; $any=[Windows.Automation.Condition]::TrueCondition
function Get-Windows{ try{ return @([Windows.Automation.AutomationElement]::RootElement.FindAll($tree::Children,$any) | ForEach-Object { $_ }) }catch{ return @() } }
function Get-Items($Win){
    $r=New-Object Collections.Generic.List[object]; if($null -eq $Win){ return ,$r }
    try{ foreach($e in $Win.FindAll($tree::Descendants,$any)){ try{ $c=$e.Current; $r.Add([pscustomobject]@{El=$e;Kind=($c.ControlType.ProgrammaticName -replace '^ControlType\.','');Name=[string]$c.Name;Id=[string]$c.AutomationId;On=[bool]$c.IsEnabled}) }catch{} } }catch{}
    return ,$r
}
function Show-Items($Win,[string]$Title,[int]$Max=70){
    $all=New-Object Collections.Generic.List[string]; $n=0; Say ('--- '+$Title); $seen=New-Object Collections.Generic.HashSet[string]
    foreach($i in (Get-Items $Win)){ if($i.Name.Length -lt 2 -or -not $seen.Add($i.Kind+$i.Name)){ continue }; $n++; if($n -gt $Max){ Say '  (more not printed)'; break }; $all.Add(('{0} "{1}"{2}' -f $i.Kind,$i.Name,$(if($i.On){''}else{' (grey)'}))); Say ('  {0} | {1} | enabled {2}' -f $i.Kind,$i.Name,$i.On) }
    Keep ('screen, '+$Title) ($all -join '; ')
}
function Get-Pattern($El,$Type){ $p=$null; if($El.TryGetCurrentPattern($Type::Pattern,[ref]$p)){ return $p }; return $null }
function Find-Id($Win,[string]$Id){ if($null -eq $Win){ return $null }; try{ return $Win.FindFirst($tree::Descendants,(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::AutomationIdProperty,$Id))) }catch{ return $null } }
function Get-IdText($Win,[string]$Id){ $e=Find-Id $Win $Id; if($null -eq $e){ return '' }; try{ return [string]$e.Current.Name }catch{ return '' } }
function Press($El){ if($null -eq $El){ return 'not there' }; try{ if(-not $El.Current.IsEnabled){ return 'greyed out' }; $p=Get-Pattern $El ([Windows.Automation.InvokePattern]); if($p){ $p.Invoke(); return 'pressed' }; return 'no way to press it' }catch{ return ('press failed: '+$_.Exception.Message) } }
function Get-Up($El,[int]$Levels){ $w=[Windows.Automation.TreeWalker]::RawViewWalker; for($i=0;$i -lt $Levels -and $null -ne $El;$i++){ $El=$w.GetParent($El) }; return $El }
function Test-Question{ return (@(Get-Process -Name consent -ErrorAction SilentlyContinue).Count -gt 0) }

# ---- YUMRAM
function Get-YumProcs{ $d=$script:Dir; if(-not $d){ return @() }; return @(Get-CimInstance Win32_Process | Where-Object { ([string]$_.Name -in 'powershell.exe','YUMRAM.exe') -and ([string]$_.CommandLine -like "*$d*" -or [string]$_.ExecutablePath -like "$d*") }) }
function Stop-Yum{ foreach($q in @(Get-YumProcs)){ try{ Stop-Process -Id $q.ProcessId -Force -ErrorAction SilentlyContinue }catch{} }; for($i=0;$i -lt 20 -and @(Get-YumProcs).Count;$i++){ Start-Sleep 1 } }
function Get-YumWin{ $ids=@(Get-YumProcs | ForEach-Object { [int]$_.ProcessId }); foreach($w in @(Get-Windows)){ try{ if(($ids -contains [int]$w.Current.ProcessId) -and [string]$w.Current.Name -match 'YUMRAM' -and $null -ne (Find-Id $w 'Startup')){ return $w } }catch{} }; return $null }
function Save-Config{ $c=[ordered]@{ElevationMode='Never';UpdateCheckEnabled=$false;CommunityShareAsked=$true;CommunityShareResults=$false;StartWithWindows=$true;StartMonitoringAutomatically=$false;CloseToBackground=$false}; [IO.File]::WriteAllText((Join-Path $script:Dir 'config.json'),($c | ConvertTo-Json),(New-Object Text.UTF8Encoding $false)) }
function Open-StartupPage{
    $sw=[Diagnostics.Stopwatch]::StartNew(); $w=$null
    while($sw.Elapsed.TotalSeconds -lt 240 -and $null -eq $w){ Start-Sleep 5; $w=Get-YumWin }
    if($null -eq $w){ throw 'YUMRAM''s window was not found' }
    Start-Sleep 25; Say ('YUMRAM''s window is there; "Startup apps": {0}' -f (Press (Find-Id (Get-YumWin) 'Startup'))); Start-Sleep 30   # the page also reads Store apps and tasks
}
function Select-App([string]$Name){
    $list=Find-Id (Get-YumWin) 'Items'; if($null -eq $list){ throw 'the list of the Startup apps page was not found' }
    $scroll=Get-Pattern $list ([Windows.Automation.ScrollPattern])
    foreach($pos in 0,25,50,75,100){
        if($scroll -and $scroll.Current.VerticallyScrollable){ try{ $scroll.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll,$pos) }catch{}; Start-Sleep 1 }
        foreach($row in $list.FindAll($tree::Children,$any)){
            $p=Get-Pattern $row ([Windows.Automation.SelectionItemPattern]); if($null -eq $p){ continue }
            if(@((Get-Items $row) | Where-Object { $_.Name -eq $Name }).Count){ $p.Select(); Start-Sleep 2; return (@((Get-Items $row) | Where-Object { $_.Kind -eq 'Text' -and $_.Name } | ForEach-Object { $_.Name }) -join ' | ') }
        }
    }
    throw ('the app is not in the list: '+$Name)
}
function Press-Later([string]$What){
    $w=Get-YumWin; $b=Find-Id $w 'StartLater'; $label=$(if($b){[string]$b.Current.Name}else{'none'}); $r=Press $b; Start-Sleep 3
    $t=Get-IdText (Get-YumWin) 'Details'; Say ('{0}: the button reads "{1}": {2}; the line at the bottom: "{3}"' -f $What,$label,$r,$t)
    return [pscustomobject]@{Label=$label;Pressed=$r;Said=$t}
}

# ---- Windows' own two places
function Use-TaskManager([bool]$Person,[string]$Name){
    Get-Process -Name Taskmgr -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue; Start-Sleep 2
    $exe=Join-Path $env:SystemRoot 'System32\Taskmgr.exe'
    if($Person){ [void](Invoke-Person $exe @('/0','/startup')) }else{ [void](Start-Process -FilePath $exe -ArgumentList '/0','/startup') }
    $w=$null; $hit=$null; $gone=$false; $sw=[Diagnostics.Stopwatch]::StartNew()
    while($sw.Elapsed.TotalSeconds -lt 45 -and $null -eq $hit){
        Start-Sleep 3; $ids=@(Get-Process -Name Taskmgr -ErrorAction SilentlyContinue | ForEach-Object { $_.Id }); $w=@(Get-Windows | Where-Object { try{ $ids -contains [int]$_.Current.ProcessId }catch{ $false } } | Select-Object -First 1); $w=$(if($w.Count){$w[0]}else{$null})
        $hit=(Get-Items $w) | Where-Object { $_.Name -like "*$Name*" } | Select-Object -First 1
        if($null -eq $hit -and $null -ne $w -and -not $gone -and $sw.Elapsed.TotalSeconds -gt 12){   # not on the page by itself: its own page button
            $gone=$true; $nav=(Get-Items $w) | Where-Object { $_.Name -match '^Startup( apps)?$' -and $_.Kind -in 'ListItem','TabItem','Button' } | Select-Object -First 1
            if($nav){ $np=Get-Pattern $nav.El ([Windows.Automation.SelectionItemPattern]); if($np){ $np.Select() }else{ [void](Press $nav.El) } }
        }
    }
    if($null -eq $w){ return 'NOT RUN: no window of Task Manager' }
    if($null -eq $hit){ Show-Items $w 'Task Manager, the app was not found'; return 'NOT RUN: the app was not found in Task Manager' }
    $el=$hit.El; $p=$null; for($i=0;$i -lt 4 -and $null -ne $el -and $null -eq $p;$i++){ $p=Get-Pattern $el ([Windows.Automation.SelectionItemPattern]); if($null -eq $p){ $el=Get-Up $el 1 } }
    if($null -eq $p){ Show-Items $w 'Task Manager, the app could not be chosen'; return 'NOT RUN: the app could not be chosen' }
    $p.Select(); Start-Sleep 2
    $b=(Get-Items $w) | Where-Object { $_.Kind -in 'Button','MenuItem' -and $_.Name -eq 'Enable' } | Select-Object -First 1
    $r=$(if($b){Press $b.El}else{'not there'}); Start-Sleep 5
    $ask=Test-Question; Show-Items $w 'Task Manager after "Enable"' 45
    foreach($x in @(Get-Windows)){ try{ if($x.Current.ClassName -eq '#32770'){ Show-Items $x ('a message window: '+$x.Current.Name) 12 } }catch{} }
    Get-Process -Name Taskmgr -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    if($r -in 'not there','no way to press it'){ return ('NOT RUN: "Enable" '+$r) }
    return ('"Enable" {0}; Windows'' question for rights was open: {1}' -f $r,$ask)
}
function Use-Settings([bool]$Person,[string]$Name){
    Get-Process -Name SystemSettings -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue; Start-Sleep 2
    if($Person){ [void](Invoke-Person (Join-Path $env:SystemRoot 'explorer.exe') @('ms-settings:startupapps')) }else{ Start-Process 'ms-settings:startupapps' }
    $sw=[Diagnostics.Stopwatch]::StartNew(); $w=$null; $hit=$null
    while($sw.Elapsed.TotalSeconds -lt 45 -and $null -eq $hit){
        Start-Sleep 3; $w=@(Get-Windows | Where-Object { try{ $_.Current.Name -eq 'Settings' }catch{ $false } } | Select-Object -First 1); $w=$(if($w.Count){$w[0]}else{$null})
        $hit=(Get-Items $w) | Where-Object { $_.Name -like "*$Name*" } | Select-Object -First 1
    }
    if($null -eq $w){ return 'NOT RUN: Settings did not open' }
    $own=@(Get-CimInstance Win32_Process -Filter "Name='SystemSettings.exe'" | ForEach-Object { try{ [string](Invoke-CimMethod -InputObject $_ -MethodName GetOwner).User }catch{ '?' } })
    if($Person -and @($own | Where-Object { $_ -eq $who }).Count -eq 0){ return 'NOT RUN: Settings opened, but not as the person''s program' }
    if($null -eq $hit){ Show-Items $w 'Settings, the app was not found'; return 'NOT RUN: the app was not found in Settings' }
    $t=$null; $why=''
    foreach($i in @((Get-Items $w) | Where-Object { $_.Name -like "*$Name*" })){
        $el=$i.El; for($k=0;$k -lt 3 -and $null -ne $el -and $null -eq $t;$k++){
            $found=@(foreach($c in @($i.El)+@((Get-Items $el) | ForEach-Object { $_.El })){ $p=Get-Pattern $c ([Windows.Automation.TogglePattern]); if($p){ [pscustomobject]@{P=$p;El=$c} } })
            if($found.Count -eq 1 -or ($k -eq 0 -and $found.Count)){ $t=$found[0] }elseif($found.Count -gt 1){ $why='more than one switch'; break }
            $el=Get-Up $el 1
        }
        if($t){ break }
    }
    if($null -eq $t){ Show-Items $w ('Settings, no switch beside the app '+$why) 90; return 'NOT RUN: no switch was found beside the app' }
    $before=[string]$t.P.Current.ToggleState; $can=[bool]$t.El.Current.IsEnabled; $r='greyed out'
    if($can){ try{ $t.P.Toggle(); $r='pressed' }catch{ $r='press failed: '+$_.Exception.Message } }
    Start-Sleep 5; $ask=Test-Question; $after='not read'; try{ $after=[string]$t.P.Current.ToggleState }catch{}
    Show-Items $w 'Settings after the press' 60
    Get-Process -Name SystemSettings -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    return ('the switch read "{0}", {1}, then "{2}"; Windows'' question for rights was open: {3}' -f $before,$r,$after,$ask)
}
function Start-SignIn([string]$Plain){
    # The account signs in on this machine itself, over remote desktop; its own start entry then runs the part above.
    $ts='SYSTEM\CurrentControlSet\Control\Terminal Server'; $k=[Microsoft.Win32.Registry]::LocalMachine.CreateSubKey($ts); try{ $k.SetValue('fDenyTSConnections',0,'DWord') }finally{ $k.Close() }
    $k=[Microsoft.Win32.Registry]::LocalMachine.CreateSubKey('SOFTWARE\Policies\Microsoft\Windows\OOBE'); try{ $k.SetValue('DisablePrivacyExperience',1,'DWord') }finally{ $k.Close() }
    $k=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Software\Microsoft\Terminal Server Client'); try{ $k.SetValue('AuthenticationLevelOverride',0,'DWord') }finally{ $k.Close() }
    Start-Service TermService -ErrorAction SilentlyContinue; Add-LocalGroupMember -SID 'S-1-5-32-555' -Member $who -ErrorAction SilentlyContinue
    [IO.File]::WriteAllText($mark,'GitHub test machine'); Copy-Item -LiteralPath $PSCommandPath -Destination (Join-Path $work 'walk.ps1') -Force
    [void](Invoke-Person $cmd @('/c',('reg add "HKCU\{0}" /v "QA Walk" /t REG_SZ /d "powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\QaPerson\walk.ps1 -Out C:\QaPerson\out -SignedIn" /f' -f $run)) -Wait)
    [void](Invoke-Native { cmdkey /generic:TERMSRV/127.0.0.2 ("/user:"+$env:COMPUTERNAME+"\"+$who) ('/pass:'+$Plain) })
    [void](Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\mstsc.exe') -ArgumentList '/v:127.0.0.2','/w:1280','/h:900')
    $done=Join-Path $work 'out\signed-in-done.txt'; $sw=[Diagnostics.Stopwatch]::StartNew(); $shown=$false
    while($sw.Elapsed.TotalSeconds -lt 300 -and -not [IO.File]::Exists($done)){
        Start-Sleep 5
        $ids=@(Get-Process -Name mstsc,CredentialUIBroker -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })
        foreach($w in @(Get-Windows)){ try{ if($ids -contains [int]$w.Current.ProcessId){ $yes=(Get-Items $w) | Where-Object { $_.Kind -eq 'Button' -and $_.Name -in 'Yes','Connect' -and $_.On } | Select-Object -First 1; if($yes){ if(-not $shown){ $shown=$true; Show-Items $w 'the remote desktop''s question' 25 }; [void](Press $yes.El) }elseif($sw.Elapsed.TotalSeconds -gt 90 -and -not $shown){ $shown=$true; Show-Items $w 'the remote desktop''s window' 25 } } }catch{} }
    }
    [void](Invoke-Native { cmdkey /delete:TERMSRV/127.0.0.2 }); Get-Process -Name mstsc -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    $rf=Join-Path $work 'out\signed-in-rows.txt'; $sess=@(Invoke-Native { query session } | Where-Object { $_ -match [regex]::Escape($who) }).Count
    if([IO.File]::Exists($rf)){ foreach($l in [IO.File]::ReadAllLines($rf)){ $p=$l -split '\|',2; if($p.Count -eq 2){ Keep $p[0] $p[1] } } }else{ Note 'S1' ('NOT RUN: the signed-in part wrote nothing; the account had a session: {0}' -f ($sess -gt 0)) }
}
function Step([string]$Id,[scriptblock]$Do){ try{ Note $Id (& $Do) }catch{ Note $Id ('NOT RUN: '+$_.Exception.Message) } }

if($SignedIn){   # run by the person's own sign-in; the first part reads the lines
    Start-Sleep 20
    try{ Set-HereOff $ownApp; $t=Use-Settings $false $ownApp; Note 'S2' ('ANSWER: signed in without the rights, Settings, the account''s own app: {0}; it is {1}' -f $t,(Get-Here $ownApp)) }catch{ Note 'S2' ('NOT RUN: '+$_.Exception.Message) }
    try{ $b=Get-Everyone; $t=Use-Settings $false $everyone; Note 'S1' ('ANSWER: signed in without the rights, Settings, the app for everyone was {0}: {1}; it is {2}' -f $b,$t,(Get-Everyone)) }catch{ Note 'S1' ('NOT RUN: '+$_.Exception.Message) }
    [IO.File]::WriteAllText((Join-Path $Out 'signed-in-done.txt'),'done'); exit 0
}

# ---- no sample goes to Microsoft (stop unless Windows says so)
$s=-1; try{ Set-MpPreference -SubmitSamplesConsent NeverSend -ErrorAction Stop; Start-Sleep 3; $s=[int](Get-MpPreference -ErrorAction Stop).SubmitSamplesConsent }catch{}
if($s -ne 2){ Note 'END' ('NOT RUN: sending samples is not off (read back: {0})' -f $s); exit 1 }

# ---- the published setup
$v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"
$o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ('release {0}: {1}' -f $Tag,($o -join ' ')) }
$rel=($o -join "`n") | ConvertFrom-Json; $want=''; foreach($a in @($rel.assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $want=$Matches[1] } }
if(-not $want){ throw "$Tag has no published SHA-256 for $n" }
$d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ('download: '+($o -join ' ')) }
$setup=Join-Path $d $n; $h=(Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash.ToLowerInvariant(); if($h -ne $want){ throw "downloaded $n is not the published file" }
$os=Get-CimInstance Win32_OperatingSystem; $lua=-1; try{ $lua=[int](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System').EnableLUA }catch{}
Say ('Machine: {0} build {1}; {2}, equal to the published SHA-256; samples not sent; Windows asks before giving rights (EnableLUA): {3}' -f $os.Caption,$os.BuildNumber,$v,$lua)

try{
    # ---- the account without administrator rights
    $b=New-Object byte[] 18; $rng=[Security.Cryptography.RandomNumberGenerator]::Create(); $rng.GetBytes($b); $rng.Dispose()
    $plain=([Convert]::ToBase64String($b) -replace '[^A-Za-z0-9]','x')+'aZ9!'; $sec=ConvertTo-SecureString -String $plain -AsPlainText -Force; $b=$null
    [void](New-LocalUser -Name $who -Password $sec -PasswordNeverExpires -AccountNeverExpires -Description 'QA test account, removed at the end of the run'); $made=$true
    Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $who
    $script:Cred=New-Object Management.Automation.PSCredential((".\"+$who),$sec)
    New-Item -ItemType Directory -Path (Join-Path $work 'out') -Force | Out-Null
    [void](Invoke-Native { icacls (Join-Path $work 'out') /grant ($who+':(OI)(CI)M') }); Copy-Item -LiteralPath $setup -Destination (Join-Path $work 'setup.exe') -Force
    [void](Invoke-Person $cmd @('/c','echo %LOCALAPPDATA%> C:\QaPerson\out\la.txt & whoami /groups /fo csv /nh > C:\QaPerson\out\groups.txt') -Wait)
    $la=([string](Get-Content -LiteralPath (Join-Path $work 'out\la.txt') -Raw)).Trim(); $groups=[string](Get-Content -LiteralPath (Join-Path $work 'out\groups.txt') -Raw)
    $ok=($groups -match 'S-1-16-8192') -and ($groups -notmatch 'S-1-5-32-544') -and ($la -like "*\$who\*")
    Row 'C0' $ok 'the test account''s programs have ordinary rights and no Administrators group'; if(-not $ok){ throw 'the account is not what the walk needs' }

    # ---- the two apps that do nothing
    $place=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'QA Harbour'; New-Item -ItemType Directory -Path $place -Force | Out-Null
    foreach($x in @(@{N=$everyone;F='everyone.exe'},@{N=$ownApp;F='own.exe'})){
        $cls='H'+[Guid]::NewGuid().ToString('N')
        Add-Type -OutputType ConsoleApplication -OutputAssembly (Join-Path $place $x.F) -TypeDefinition ('using System.Reflection;[assembly: AssemblyTitle("{0}")][assembly: AssemblyCompany("QA")][assembly: AssemblyVersion("1.0.0.0")]public static class {1}{{public static int Main(){{return 0;}}}}' -f $x.N,$cls)
    }
    $k=[Microsoft.Win32.Registry]::LocalMachine.CreateSubKey($run); try{ $k.SetValue($everyone,('"{0}"' -f (Join-Path $place 'everyone.exe'))) }finally{ $k.Close() }
    [void](Invoke-Person $cmd @('/c',('reg add "HKCU\{0}" /v "{1}" /t REG_SZ /d "{2}" /f' -f $run,$ownApp,(Join-Path $place 'own.exe'))) -Wait); Set-OwnOff
    $acl=Get-Acl -LiteralPath ('Registry::HKEY_LOCAL_MACHINE\'+$approved) -ErrorAction SilentlyContinue
    if($acl){ Note 'facts' ('EnableLUA {0}; who may change Windows'' switch for everyone: {1}' -f $lua, (@($acl.Access | Where-Object { ([int]$_.RegistryRights -band 2) -and [string]$_.AccessControlType -eq 'Allow' } | ForEach-Object { [string]$_.IdentityReference } | Select-Object -Unique) -join ', ')) }
    Say ('before: the app for everyone is {0}; the person''s own app is {1}' -f (Get-Everyone),(Get-Own))

    if(-not $Short){
    # ---- YUMRAM with administrator rights
    $list=''
    try{
        $script:Dir=Join-Path $env:LOCALAPPDATA 'Programs\YUMRAM'
        $p=Start-Process -FilePath $setup -ArgumentList '/S','/NoLaunch',"/D=$($script:Dir)" -PassThru; $null=$p.Handle; if(-not $p.WaitForExit(300000)){ throw 'the setup did not end' }
        Save-Config; [void](Start-Process -FilePath (Join-Path $script:Dir 'YUMRAM.exe') -WorkingDirectory $script:Dir -PassThru)
        Open-StartupPage; Say ('the app in the list: '+(Select-App $everyone)); $r=Press-Later 'with the rights, first press'; $now=Get-Everyone; $lf=Join-Path $script:Dir 'delayed-start.json'
        if([IO.File]::Exists($lf)){ $list=[IO.File]::ReadAllText($lf) }
        Row 'Y0' ($now -eq 'off' -and $list.Contains($everyone)) ('with the rights, "{0}": the app for everyone is {1}; YUMRAM''s list has it: {2}' -f $r.Label,$now,$list.Contains($everyone))
        if($now -ne 'off'){ throw 'the first press did not switch it off' }
        [void](Select-App $everyone); $r=Press-Later 'with the rights, second press'; $now=Get-Everyone
        Row 'Y1' ($now -like 'on*') ('with the rights, "{0}": the app for everyone is {1}; the page says "{2}"' -f $r.Label,$now,$r.Said)
    }catch{ $script:Bad++; Note 'Y1' ('NOT RUN: '+$_.Exception.Message); $w=Get-YumWin; if($w){ Show-Items $w 'YUMRAM at the stop' 60 } }
    Stop-Yum

    # ---- YUMRAM without administrator rights, with the list just written
    try{
        if(-not $list.Contains($everyone)){ throw 'no list from the part before' }
        Set-EveryoneOff; $script:Dir=Join-Path $la 'Programs\YUMRAM'
        $p=Invoke-Person (Join-Path $work 'setup.exe') @('/S','/NoLaunch',"/D=$($script:Dir)") -Wait
        if(-not (Test-Path -LiteralPath (Join-Path $script:Dir 'YUMRAM.exe'))){ throw ('the setup left no YUMRAM.exe (exit {0})' -f $p.ExitCode) }
        Save-Config; [IO.File]::WriteAllText((Join-Path $script:Dir 'delayed-start.json'),$list,(New-Object Text.UTF8Encoding $false))
        [void](Start-Process -FilePath (Join-Path $script:Dir 'YUMRAM.exe') -Credential $script:Cred -LoadUserProfile -WorkingDirectory $script:Dir -PassThru)
        Open-StartupPage; Say ('the page''s note at the top: '+(Get-IdText (Get-YumWin) 'AdminText')); Say ('the app in the list: '+(Select-App $everyone)); $r=Press-Later 'without the rights'
        Note 'Y2' ('ANSWER: without the rights, "{0}" {1}: the app for everyone is {2}; the page says "{3}"' -f $r.Label,$r.Pressed,(Get-Everyone),$r.Said)
    }catch{ Note 'Y2' ('NOT RUN: '+$_.Exception.Message); $w=Get-YumWin; if($w){ Show-Items $w 'YUMRAM at the stop' 60 } }
    Stop-Yum
    Step 'Y3' {
        $y=Join-Path $script:Dir 'YUMRAM.exe'; if($script:Dir -notlike "$la*" -or -not (Test-Path -LiteralPath $y)){ throw 'the person has no YUMRAM' }
        if((Get-Everyone) -ne 'off'){ throw 'the app was not off before the uninstall' }
        $p=Invoke-Person $y @('--uninstall','/S') -Wait; Start-Sleep 12
        'ANSWER: uninstalled by the person (exit {0}, YUMRAM.exe gone: {1}): the app for everyone is {2}' -f $p.ExitCode,(-not (Test-Path -LiteralPath $y)),(Get-Everyone)
    }

    }

    # ---- Windows' own places
    Set-OwnOff; Set-EveryoneOff
    if(-not $Short){
    try{ $t=Use-TaskManager $true $ownApp; $o=Get-Own; if($t -like 'NOT RUN*'){ $script:Bad++; Note 'W0' $t }else{ Row 'W0' ($o -eq 'on') ('Task Manager without the rights, the person''s own app: {0}; it is {1}' -f $t,$o) } }catch{ $script:Bad++; Note 'W0' ('NOT RUN: '+$_.Exception.Message) }
    Step 'W1' { Set-EveryoneOff; $t=Use-TaskManager $true $everyone; 'ANSWER: Task Manager without the rights, the app for everyone: {0}; it is {1}' -f $t,(Get-Everyone) }
    Step 'W2' { Set-EveryoneOff; $t=Use-Settings $true $everyone; 'ANSWER: Settings without the rights, the app for everyone: {0}; it is {1}' -f $t,(Get-Everyone) }
    }
    if([int]$os.ProductType -ne 1){ try{ Set-EveryoneOff; Start-SignIn $plain }catch{ Note 'S1' ('NOT RUN: '+$_.Exception.Message) } }
    Step 'W3' { Set-EveryoneOff; $t=Use-Settings $false $everyone; 'ANSWER: Settings with the rights, the app for everyone: {0}; it is {1}' -f $t,(Get-Everyone) }
    if(-not $Short){ Step 'W4' { Set-EveryoneOff; $t=Use-TaskManager $false $everyone; 'ANSWER: Task Manager with the rights, the app for everyone: {0}; it is {1}' -f $t,(Get-Everyone) } }
    Step 'W5' {
        $odd='QA Harbour {1A2B} Mine'; $k=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($run); try{ $k.SetValue($odd,('"{0}"' -f (Join-Path $place 'odd.exe'))) }finally{ $k.Close() }
        Add-Type -OutputType ConsoleApplication -OutputAssembly (Join-Path $place 'odd.exe') -TypeDefinition ('using System.Reflection;[assembly: AssemblyTitle("'+$odd+'")][assembly: AssemblyCompany("QA")][assembly: AssemblyVersion("1.0.0.0")]public static class HOdd{public static int Main(){return 0;}}')
        Set-HereOff $odd; $t=Use-Settings $false $odd; 'ANSWER: Settings, an own app with a curly bracket in its name: {0}; it is {1}' -f $t,(Get-Here $odd)
    }
}
catch{ $script:Bad++; Note 'ERROR' $_.Exception.Message }
finally{
    Stop-Yum
    if($made){ try{ Get-CimInstance Win32_Process | ForEach-Object { try{ if([string](Invoke-CimMethod -InputObject $_ -MethodName GetOwner).User -eq $who){ Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue } }catch{} }; Remove-LocalUser -Name $who -ErrorAction Stop; Say 'The test account was removed.' }catch{ Say ('The test account could not be removed: '+$_.Exception.Message) } }
}
Note 'END' ('controls that failed or did not run: {0}; {1}; {2} build {3}; samples not sent; not equal to a home PC with Windows'' defaults' -f $script:Bad,$v,$os.Caption,$os.BuildNumber)
if($script:Bad -gt 0){ exit 1 }; exit 0
