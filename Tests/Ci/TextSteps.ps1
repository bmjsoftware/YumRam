#requires -Version 5.1
# YUMRAM QA (28 Dec 2026, CEO D-229 and D-306): steps of public texts followed word for word in the real window of the
# PUBLISHED versions, before the texts go out.
#   -Part list   : the threat list could not be downloaded yet: the Security page's headline, the small text, the button
#                  "Try now"; then the list can be downloaded and the button is pressed. After that the questions before a
#                  program update are opened on the Updates page and closed with Cancel.
#   -Part questions : only the questions before a program update.
#   -Part update : the download of a new version fails three times: the message, no fourth try by itself, the button
#                  "Install and restart" starts a new one; then downloads work again and the button is pressed once more.
# "Can't be downloaded" is made with this machine's own hosts file (GitHub's file server is not reachable). It is not a PC
# without any internet. Read through Windows' accessibility interface (what a screen reader is given).
# GitHub's machines only. It installs, starts and ends YUMRAM in a folder of its own. A step that couldn't be followed is
# "NOT FOLLOWED", never a pass.
param(
    [Parameter(Mandatory=$true)][string]$Out,
    [Parameter(Mandatory=$true)][ValidateSet('list','update','questions')][string]$Part,
    [Parameter(Mandatory=$true)][string]$Tag,
    [string]$Label=''
)
$ErrorActionPreference='Stop'; Set-StrictMode -Version 2
if([string]$env:GITHUB_ACTIONS -ne 'true'){ throw 'This runs only on a GitHub Actions machine, never on a PC (it installs, starts and ends YUMRAM and changes the hosts file).' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$script:OutFile=Join-Path $Out 'text-steps.txt'; $script:Bad=0; $script:Open=0
function Wide([string]$t){ $t=((($t -replace '\s+',' ') -replace '(?i)[a-z]:\\Users\\[^\\\s"]+','<profile>') -replace '\S+@\S+','[address]').Trim(); if($t.Length -gt 700){ $t=$t.Substring(0,700)+' (cut)' }; return $t }
function Say([string]$t){ $l=('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'),(Wide $t)); Write-Host $l; Add-Content -LiteralPath $script:OutFile -Value $l }
function Note([string]$Title,[string]$Text){ Write-Host ('::notice title=QA text steps {0} {1}::{2}' -f $Label,$Title,(Wide $Text)) }
function Row([string]$Step,[bool]$Ok,[string]$Text){ if(-not $Ok){ $script:Bad++ }; $t=('{0}: {1}' -f $(if($Ok){'PASS'}else{'FAIL'}),$Text); Say ($Step+': '+$t); Note $Step $t }
function Not-Followed([string]$Step,[string]$Text){ $script:Open++; Say ($Step+': NOT FOLLOWED: '+$Text); Note $Step ('NOT FOLLOWED: '+$Text) }
function Invoke-Native([scriptblock]$Call){ $e=$ErrorActionPreference; $ErrorActionPreference='Continue'; try{ return @(& $Call 2>&1 | ForEach-Object { [string]$_ }) }finally{ $ErrorActionPreference=$e } }

Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
$AE=[Windows.Automation.AutomationElement]; $Kids=[Windows.Automation.TreeScope]::Children; $Deep=[Windows.Automation.TreeScope]::Descendants; $Any=[Windows.Automation.Condition]::TrueCondition
$dir=Join-Path $env:LOCALAPPDATA 'QaTextSteps\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'
function Get-Procs{ return @(Get-CimInstance Win32_Process | Where-Object { ([string]$_.Name -in 'powershell.exe','YUMRAM.exe') -and ([string]$_.CommandLine -like "*$dir*" -or [string]$_.ExecutablePath -like "$dir*") }) }
function Get-Pids{ return @(Get-Procs | ForEach-Object { [int]$_.ProcessId }) }
function Get-Win{
    $p=@(Get-Pids)
    try{ foreach($w in $AE::RootElement.FindAll($Kids,$Any)){ try{ if(($p -contains [int]$w.Current.ProcessId) -and [string]$w.Current.ClassName -ne '#32770' -and [string]$w.Current.Name -match 'YUMRAM'){ return $w } }catch{} } }catch{}
    return $null
}
function Find-Id($Win,[string]$Id){ if($null -eq $Win){ return $null }; try{ return $Win.FindFirst($Deep,(New-Object Windows.Automation.PropertyCondition($AE::AutomationIdProperty,$Id))) }catch{ return $null } }
function Get-Place($El){ try{ $r=$El.Current.BoundingRectangle; if($r.IsEmpty){ return 'no place on the screen' }; return ('x {0:N0} y {1:N0} wide {2:N0} high {3:N0}, off screen: {4}' -f $r.X,$r.Y,$r.Width,$r.Height,$El.Current.IsOffscreen) }catch{ return 'place not read' } }
function Get-Text([string]$Id){ $e=Find-Id (Get-Win) $Id; if($null -eq $e){ return '' }; try{ return ([string]$e.Current.Name).Trim() }catch{ return '' } }
function Test-Seen([string]$Id){ $e=Find-Id (Get-Win) $Id; if($null -eq $e){ return $false }; try{ return (-not [bool]$e.Current.IsOffscreen -and -not $e.Current.BoundingRectangle.IsEmpty) }catch{ return $false } }
function Press-El($El){ if($null -eq $El){ return 'not found' }; try{ ([Windows.Automation.InvokePattern]$El.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern)).Invoke(); return 'pressed' }catch{ return ('press failed: '+[string]$_.Exception.Message) } }
function Press-Id([string]$Id){ return (Press-El (Find-Id (Get-Win) $Id)) }
function Show-Id([string]$Id){ $e=Find-Id (Get-Win) $Id; if($null -eq $e){ return ($Id+': not found') }; return ('{0}: "{1}"; {2}' -f $Id,([string]$e.Current.Name).Trim(),(Get-Place $e)) }
function Wait-For([int]$Seconds,[scriptblock]$Test){ $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.Elapsed.TotalSeconds -lt $Seconds){ if(& $Test){ return $true }; Start-Sleep 2 }; return [bool](& $Test) }
function Read-Log{ try{ $fs=New-Object IO.FileStream($logf,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]'ReadWrite, Delete')); try{ return (New-Object IO.StreamReader($fs,[Text.Encoding]::UTF8,$true)).ReadToEnd() }finally{ $fs.Dispose() } }catch{ return '' } }
function Get-Fails{ return ([regex]::Matches((Read-Log),'Automatic update download failed')).Count }
function Stop-Yum{ foreach($q in @(Get-Procs)){ try{ Stop-Process -Id $q.ProcessId -Force -ErrorAction SilentlyContinue }catch{} }; Start-Sleep 3 }

# ---- the published setup, checked against the release's own SHA-256
$v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"
$o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ('release {0}: {1}' -f $Tag,($o -join ' ')) }
$rel=($o -join "`n") | ConvertFrom-Json; $want=''; foreach($a in @($rel.assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $want=$Matches[1] } }
if(-not $want){ throw "$Tag has no published SHA-256 for $n" }
$d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ('download: '+($o -join ' ')) }
$setup=Join-Path $d $n; $h=(Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash.ToLowerInvariant(); if($h -ne $want){ throw "downloaded $n ($h) is not the published file ($want)" }
$os=Get-CimInstance Win32_OperatingSystem
Say ('Machine: {0} build {1}; YUMRAM {2}, published, SHA-256 {3}; part {4}' -f $os.Caption,$os.BuildNumber,$v,$h,$Part)

$hosts=Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'; $hostsWas=[IO.File]::ReadAllText($hosts)
function Set-Reachable([bool]$On){
    $t=$hostsWas; if(-not $On){ $t+="`r`n"; foreach($x in 'release-assets.githubusercontent.com','objects.githubusercontent.com','github-releases.githubusercontent.com'){ $t+=("127.0.0.1 {0}`r`n::1 {0}`r`n" -f $x) } }
    [IO.File]::WriteAllText($hosts,$t); [void](Invoke-Native { ipconfig /flushdns })
    Say ('GitHub''s file server can be reached: {0}' -f $On); if($On){ Start-Sleep 130 }   # programs remember a name's address for two minutes
}
$cfg=[ordered]@{ElevationMode='Never';UpdateCheckEnabled=($Part -eq 'update');CommunityShareAsked=$true;CommunityShareResults=$false;StartMonitoringAutomatically=$false;CloseToBackground=$false}
function Install-Fresh{
    $p=Start-Process -FilePath $setup -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
    if($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw ('setup exit {0}' -f $p.ExitCode) }
    [IO.File]::WriteAllText((Join-Path $dir 'config.json'),($cfg | ConvertTo-Json),(New-Object Text.UTF8Encoding $false))
}
function Start-Yum{ Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir | Out-Null; if(-not (Wait-For 90 { $null -ne (Get-Win) })){ throw 'no YUMRAM window 90 seconds after the start' } }

# A question of YUMRAM: its title, text and buttons; closed with Cancel only.
function Get-Question{
    $p=@(Get-Pids); $w=Get-Win
    foreach($top in @($AE::RootElement,$w)){ if($null -eq $top){ continue }; foreach($x in $top.FindAll($Kids,$Any)){ try{ if(($p -contains [int]$x.Current.ProcessId) -and [string]$x.Current.ClassName -eq '#32770'){ return $x } }catch{} } }
    return $null
}
Add-Type -Namespace Qa -Name Dlg -MemberDefinition @'
[DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern System.IntPtr FindWindowEx(System.IntPtr parent,System.IntPtr after,string cls,string title);
[DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern int GetWindowText(System.IntPtr w,System.Text.StringBuilder s,int max);
[DllImport("user32.dll")] public static extern System.IntPtr PostMessage(System.IntPtr w,uint m,System.IntPtr a,System.IntPtr b);
'@
# What a question says and which buttons it has: first as a screen reader reads it, else from its own windows.
function Read-Question($q){
    $said=@(); $buttons=@{}
    foreach($x in $q.FindAll($Deep,$Any)){ try{ $c=$x.Current.ControlType; if($c -eq [Windows.Automation.ControlType]::Text){ $said+=[string]$x.Current.Name }elseif($c -eq [Windows.Automation.ControlType]::Button){ $buttons[[string]$x.Current.Name]=$x } }catch{} }
    if(-not $buttons.Count){
        $top=[IntPtr][int]$q.Current.NativeWindowHandle
        foreach($cls in 'Static','Button'){ $h=[IntPtr]::Zero; while(($h=[Qa.Dlg]::FindWindowEx($top,$h,$cls,[NullString]::Value)) -ne [IntPtr]::Zero){ $s=New-Object Text.StringBuilder 8000; [void][Qa.Dlg]::GetWindowText($h,$s,8000); $one=([string]$s).Replace('&',''); if($one){ if($cls -eq 'Static'){ $said+=$one }else{ $buttons[$one]=$h } } } }
    }
    return @{Text=($said -join ' ');Buttons=$buttons}
}
function Follow-Question([string]$Step,[string]$How){
    $script:Read=$null
    $ready=Wait-For 20 { $x=Get-Question; if($null -eq $x){ return $false }; $script:Read=Read-Question $x; return ($script:Read.Buttons.Count -gt 0 -and $script:Read.Text.Length -gt 0) }
    $q=Get-Question; if($null -eq $q){ Not-Followed $Step ('no question opened after: '+$How); return }
    if(-not $ready){ Not-Followed $Step ('the question "{0}" opened, but its text could not be read by the test' -f [string]$q.Current.Name); return }
    $text=$script:Read.Text; $buttons=$script:Read.Buttons
    Say ('{0}: the question "{1}" reads: "{2}"; buttons: {3}' -f $Step,[string]$q.Current.Name,$text,(@($buttons.Keys | Sort-Object) -join ', '))
    Row $Step ($text.Length -gt 20 -and $buttons.ContainsKey('OK') -and $buttons.ContainsKey('Cancel') -and $text -notmatch '(?i)licen[cs]e|terms') ('"{0}" has OK and Cancel and says nothing about licence terms: "{1}"' -f [string]$q.Current.Name,$text)
    if($buttons.ContainsKey('Cancel')){ $b=$buttons['Cancel']; $r=$(if($b -is [IntPtr]){ [void][Qa.Dlg]::PostMessage($b,0xF5,[IntPtr]::Zero,[IntPtr]::Zero); 'pressed' }else{ Press-El $b }); Row ($Step+' cancel') (Wait-For 15 { $null -eq (Get-Question) }) ('Cancel {0}; the question is closed and nothing was started; the page says: "{1}"' -f $r,(Get-Text 'Details')) }
}

try{
    if($Part -ne 'update'){
        if($Part -eq 'questions'){ Install-Fresh; Start-Yum; Start-Sleep 60 } else {
        Set-Reachable $false; Install-Fresh; Start-Yum; Start-Sleep 60
        Say ('Security button {0}' -f (Press-Id 'Security')); [void](Wait-For 60 { (Get-Text 'ClamStatus').Length -gt 0 -and (Get-Text 'SumState') -notmatch 'Checking' }); Start-Sleep 10
        foreach($id in 'SumState','SumFix','ClamStatus','ClamUpdate'){ Say (Show-Id $id) }
        $small=Get-Text 'ClamStatus'; $head=Get-Text 'SumState'
        Note 'L1 headline' ('the headline without a threat list: "{0}"; under it: "{1}"' -f $head,(Get-Text 'SumFix'))
        Row 'L2 small text' ($small -match 'not fully protected yet' -and (Test-Seen 'ClamStatus')) ('the small text can be seen and reads "{0}"' -f $small)
        $a=Find-Id (Get-Win) 'SumState'; $b=Find-Id (Get-Win) 'ClamStatus'; $c=Find-Id (Get-Win) 'ClamUpdate'
        $below=$false; $next=$false; try{ $ra=$a.Current.BoundingRectangle; $rb=$b.Current.BoundingRectangle; $rc=$c.Current.BoundingRectangle; $below=($rb.Y -ge ($ra.Y+$ra.Height-2)); $next=([Math]::Abs(($rc.Y+$rc.Height/2)-($rb.Y+$rb.Height/2)) -lt 60) }catch{}
        Row 'L3 button' ((Get-Text 'ClamUpdate') -ceq 'Try now' -and (Test-Seen 'ClamUpdate')) ('the button reads "{0}"; the small text is below the headline: {1}; the button is within 60 points of the small text''s height: {2}; {3}' -f (Get-Text 'ClamUpdate'),$below,$next,(Show-Id 'ClamUpdate'))
        Set-Reachable $true
        if((Get-Text 'ClamStatus') -notmatch 'not fully protected yet'){ Not-Followed 'L4 press' 'the list arrived by itself before the button was pressed' } else {
            $r=Press-Id 'ClamUpdate'; $sw=[Diagnostics.Stopwatch]::StartNew()
            $ok=Wait-For 600 { $t=Get-Text 'ClamStatus'; $t.StartsWith('YUMRAM virus scanner') -and $t -notmatch 'not fully protected yet' }
            Row 'L4 press' $ok ('"Try now" {0}; after {1:N0} s the small text reads "{2}"; the button now reads "{3}"' -f $r,$sw.Elapsed.TotalSeconds,(Get-Text 'ClamStatus'),(Get-Text 'ClamUpdate'))
        }
        }
        # ---- the questions before a program update
        Say ('Updates button {0}' -f (Press-Id 'Updates'))
        $done=Wait-For 480 { $t=Get-Text 'SumApps'; $t.Length -gt 0 -and $t -ne '--' -and $t -notmatch 'checking' }
        Say ('the program check has ended: {0}; {1}' -f $done,(Show-Id 'SumApps')); Start-Sleep 5
        $count=0; if(-not [int]::TryParse((Get-Text 'SumApps'),[ref]$count) -or $count -lt 1){ Not-Followed 'T1 one program' ('no program update was offered on this machine: "{0}"' -f (Get-Text 'SumApps')) } else {
            $list=Find-Id (Get-Win) 'Items'; $got=$false; $seen=0
            for($page=0; $page -lt 25 -and -not $got; $page++){
                foreach($x in @($list.FindAll($Deep,$Any) | Where-Object { try{ $k=$_.Current.ControlType; $k -eq [Windows.Automation.ControlType]::ListItem -or $k -eq [Windows.Automation.ControlType]::DataItem }catch{ $false } })){   # a list with columns has data items
                    try{ ([Windows.Automation.SelectionItemPattern]$x.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern)).Select(); $seen++ }catch{ continue }
                    Start-Sleep 1; if((Get-Text 'Act') -match '^Update to '){ $got=$true; break }
                }
                if(-not $got){ try{ $sp=[Windows.Automation.ScrollPattern]$list.GetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern); if($sp.Current.VerticalScrollPercent -ge 100 -or -not $sp.Current.VerticallyScrollable){ break }; $sp.ScrollVertical([Windows.Automation.ScrollAmount]::LargeIncrement); Start-Sleep 1 }catch{ break } }
            }
            if(-not $got){ Not-Followed 'T1 one program' ('no line with a button "Update to ..." among {0} lines looked at; the button of the last one: "{1}"' -f $seen,(Get-Text 'Act')) } else { Say (Show-Id 'Act'); $r=Press-Id 'Act'; Follow-Question 'T1 one program' ('the button on the right was '+$r) }
            $r=Press-Id 'UpdateAll'; Follow-Question 'T2 all programs' ('"Update all programs" was '+$r)
        }
    } else {
        Set-Reachable $false; Install-Fresh; Start-Yum
        $three=Wait-For 900 { (Get-Fails) -ge 3 }
        foreach($id in 'UpdateTitle','UpdateText','UpdateInstall'){ Say (Show-Id $id) }
        if(-not $three){
            Not-Followed 'U1 message' ('three failed downloads were not seen within 15 minutes, only {0}' -f (Get-Fails))
            foreach($x in @((Read-Log) -split "`r?`n" | Where-Object { $_ -match '(?i)update' } | Select-Object -Last 15)){ Say ('LOG '+$x) }
        } else {
            Row 'U1 message' ((Get-Text 'UpdateText') -match 'It is tried again later' -and (Test-Seen 'UpdateText')) ('after three failed downloads the message can be seen: "{0}"' -f (Get-Text 'UpdateText'))
            Row 'U2 button' ((Get-Text 'UpdateInstall') -ceq 'Install and restart' -and (Test-Seen 'UpdateInstall')) (Show-Id 'UpdateInstall')
            $was=Get-Fails; Start-Sleep 600; Row 'U3 no more tries' ((Get-Fails) -eq $was) ('ten minutes later: {0} tries before, {1} now' -f $was,(Get-Fails))
            # The message goes back to its first text at a later look for updates (about every 15 minutes), still without a try.
            $sw=[Diagnostics.Stopwatch]::StartNew(); $back=Wait-For 1500 { (Get-Text 'UpdateText') -match 'downloads it in the background' }; $min=$sw.Elapsed.TotalMinutes+10; Start-Sleep 150
            Row 'U3b the message later' ($back -and (Get-Fails) -eq $was) ('about {0:N0} minutes after the third failure the message reads: "{1}"; tries before {2}, two and a half minutes after that {3}' -f $min,(Get-Text 'UpdateText'),$was,(Get-Fails))
            # YUMRAM ended completely and started again: it tries by itself again. It looks 15 minutes after its last look at the
            # earliest and asks itself every 5 minutes, so up to 20 minutes can pass. Run 52443154674 waited 15 and was too short.
            Stop-Yum; Start-Yum; $sw=[Diagnostics.Stopwatch]::StartNew(); $again=Wait-For 1500 { (Get-Fails) -gt $was }; Row 'U3c after a new start' $again ('YUMRAM ended and started again: tries before {0}, now {1}, {2:N0} minutes after the new start' -f $was,(Get-Fails),$sw.Elapsed.TotalMinutes)
            if(-not (Wait-For 900 { (Get-Fails) -ge ($was+3) })){ Say ('three more tries were not seen, only {0}' -f ((Get-Fails)-$was)) }
            $was=Get-Fails; $r=Press-Id 'UpdateInstall'; $new=Wait-For 180 { (Get-Fails) -gt $was }
            Row 'U4 the button tries again' $new ('"Install and restart" {0}; a new download was tried: {1}; the message now: "{2}"' -f $r,$new,(Get-Text 'UpdateText'))
            Set-Reachable $true; $r=Press-Id 'UpdateInstall'
            $file=Join-Path $dir 'VERSION'; $now={ try{ return ([IO.File]::ReadAllText($file)).Trim() }catch{ return '' } }
            $ok=Wait-For 600 { $x=& $now; $x -and $x -ne $v -and $null -ne (Get-Win) }
            Row 'U5 the update comes' $ok ('downloads work again, "Install and restart" {0}; the installed version is now "{1}", before "{2}"' -f $r,(& $now),$v)
        }
    }
}catch{ $script:Bad++; Say ('ERROR: '+[string]$_.Exception.Message+' '+[string]$_.InvocationInfo.PositionMessage); Note 'error' ([string]$_.Exception.Message) }
finally{ Stop-Yum; try{ [IO.File]::WriteAllText($hosts,$hostsWas) }catch{} }
$end=('failed: {0}; not followed: {1}; YUMRAM {2}, part {3}; {4} build {5}' -f $script:Bad,$script:Open,$v,$Part,$os.Caption,$os.BuildNumber); Say ('END: '+$end); Note 'end' $end
if($script:Bad -gt 0){ exit 1 }; exit 0
