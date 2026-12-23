#requires -Version 5.1
# QA, 23 Dec 2026 (line 151, D-051): 5.29.0 is updated by YUMRAM itself, used, and then "Go back to version 5.29.0" is pressed on the About page.
# Does the question warn, does Cancel change nothing, does OK bring 5.29.0 back, and can it read what the new version saved?
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. Needs GuardStatus5290.ps1 and SecurityPage5293.ps1 next to it.
param([Parameter(Mandatory=$true)][string]$Out,[string]$Setup=$env:SETUP,[string]$Tag='v5.29.0')
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='GoBack'
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0; $script:Notes=0
function Import-From([string]$File,[string[]]$Names,[switch]$Types){
    $f=Join-Path $PSScriptRoot $File; $tk=$null; $er=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($f,[ref]$tk,[ref]$er); if($er.Count){ throw "$File does not parse" }
    $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
    foreach($n in $Names){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n in $File" }; $x.Extent.Text }
    if($Types){ foreach($l in [IO.File]::ReadAllLines($f)){ if($l -match '^Add-Type '){ $l } } }
}
foreach($t in @(Import-From 'GuardStatus5290.ps1' @('Say','Result','Invoke-Native','Read-LogShared','Get-LogSince','Get-YumProcs','Get-WindowAnswer','Find-All','Move-Pointer','Move-PointerToTaskbar','Find-SecurityButton') -Types)){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SecurityPage5293.ps1' @('Note','Finish','Set-Config','Stop-Yum','Start-Yum','Get-El','Invoke-El','Save-Picture'))){ . ([scriptblock]::Create($t)) }
Add-Type -AssemblyName System.Drawing
$pics=Join-Path $Out 'pictures'; New-Item -ItemType Directory -Path $pics -Force | Out-Null
$os=Get-CimInstance Win32_OperatingSystem; Say ('Machine: {0} build {1}, {2}' -f $os.Caption,$os.BuildNumber,$env:PROCESSOR_ARCHITECTURE)
$W=[Windows.Automation.AutomationElement]; $D=[Windows.Automation.TreeScope]::Descendants
function Get-Shown([string]$Id){ foreach($e in $script:Win.FindAll($D,(New-Object Windows.Automation.PropertyCondition($W::AutomationIdProperty,$Id)))){ if(-not $e.Current.BoundingRectangle.IsEmpty){ return $e } }; return $null }
function Get-ShownText([string]$Id){ $e=Get-Shown $Id; if($e){ return ([string]$e.Current.Name).Trim() }; return '' }
function Get-RowTexts($Row){ $w=[Windows.Automation.TreeWalker]::RawViewWalker; $st=New-Object Collections.Stack; $st.Push($Row); $r=New-Object Collections.Generic.List[string]
    while($st.Count){ $e=$st.Pop(); if($e.Current.ClassName -eq 'TextBlock'){ $r.Add(([string]$e.Current.Name).Trim()) }; $k=@(); $c=$w.GetFirstChild($e); while($c){ $k+=$c; $c=$w.GetNextSibling($c) }; for($i=$k.Count-1;$i -ge 0;$i--){ $st.Push($k[$i]) } }
    return @($r) }
Add-Type -AssemblyName System.Windows.Forms
$pages='NavOverview','Health','Processes','ReclaimCenter','Startup','DiskCleanup','Uninstaller','Security','Vpn','Updates','WindowsBloat','Intelligence','Diagnostics','Settings','About'
function Get-Ver([string]$D){ $v=Join-Path $D 'VERSION'; if(Test-Path -LiteralPath $v){ ([IO.File]::ReadAllText($v)).Trim() }else{ '(none)' } }
function Get-Setting([string]$N){ $c=[IO.File]::ReadAllText((Join-Path $dir 'config.json')) | ConvertFrom-Json; if($c.PSObject.Properties[$N]){ $c.$N }else{ '(none)' } }
function Install-Qa([string]$File){
    $p=Start-Process -FilePath $File -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
    if($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw ('setup exit {0}' -f $p.ExitCode) }; Say ('installed: YUMRAM {0}' -f (Get-Ver $dir))
}
function Get-Complaints([int]$From){
    # lines of YUMRAM's own log that sound like something went wrong, without times and numbers
    return @(@(Read-LogShared (Join-Path $dir 'YUMRAM.log')) | Select-Object -Skip $From | Where-Object { $_ -match '(?i)fail|exception|error|cannot|could not' } | ForEach-Object { ($_ -replace '^\S+ \S+\s*','' -replace '\d+','#').Trim() } | Sort-Object -Unique)
}
function Open-Pages([string]$What){
    $from=@(Read-LogShared (Join-Path $dir 'YUMRAM.log')).Count; $bad=@()
    foreach($p in $pages){ try{ Invoke-El (Get-El $p); Start-Sleep 9; if($null -eq (Get-El $p)){ $bad+=$p } }catch{ $bad+=('{0} ({1})' -f $p,$_.Exception.Message) } }
    $c=@(Get-Complaints $from); Say ('{0}: {1} pages opened; not opened: {2}; complaints in the log: {3}' -f $What,($pages.Count-$bad.Count),($bad -join ', '),($c -join ' | ')); return [pscustomobject]@{Bad=$bad;Log=$c}
}
function Find-Dialog([string]$Title){
    $c=New-Object Windows.Automation.PropertyCondition($W::NameProperty,$Title)
    for($i=0;$i -lt 20;$i++){
        foreach($r in $W::RootElement,$script:Win){ try{ foreach($e in $r.FindAll([Windows.Automation.TreeScope]::Children,$c)){ if($e.Current.ClassName -eq '#32770'){ return $e } } }catch{} }
        Start-Sleep 1
    }
    return $null
}
function Get-DialogText($Dlg){ return ((@($Dlg.FindAll($D,(New-Object Windows.Automation.PropertyCondition($W::ControlTypeProperty,[Windows.Automation.ControlType]::Text))) | ForEach-Object { [string]$_.Current.Name }) -join ' ') -replace '\s+',' ').Trim() }
Add-Type -Namespace QaPress -Name U -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetForegroundWindow(System.IntPtr h); [DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y); [DllImport("user32.dll")] public static extern void mouse_event(uint f,int dx,int dy,uint d,System.IntPtr e); [StructLayout(LayoutKind.Sequential)] public struct PT{ public int X; public int Y; } [DllImport("user32.dll")] public static extern bool GetCursorPos(out PT p); [DllImport("user32.dll")] public static extern System.IntPtr WindowFromPoint(PT p); [DllImport("user32.dll")] public static extern System.IntPtr GetForegroundWindow(); [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(System.IntPtr h,out uint id);'
function Get-Owner([IntPtr]$H){ $id=[uint32]0; [void][QaPress.U]::GetWindowThreadProcessId($H,[ref]$id); $p=Get-Process -Id $id -ErrorAction SilentlyContinue; return $(if($p){ '{0} ({1})' -f $p.ProcessName,$id }else{ "nobody ($id)" }) }
function Get-Where{ $pt=New-Object QaPress.U+PT; $ok=[QaPress.U]::GetCursorPos([ref]$pt); return ('in front: {0}; under the mouse at {1},{2} (readable: {3}): {4}; YUMRAM is {5}' -f (Get-Owner ([QaPress.U]::GetForegroundWindow())),$pt.X,$pt.Y,$ok,(Get-Owner ([QaPress.U]::WindowFromPoint($pt))),($script:Pids -join ',')) }
function Switch-Off($Box,[string]$Setting){
    # Presses a switch as a person does: first the space bar, then the mouse. Windows 11 doesn't always hand a robot the keyboard.
    try{ $Box.GetCurrentPattern([Windows.Automation.ScrollItemPattern]::Pattern).ScrollIntoView(); Start-Sleep 1 }catch{}
    foreach($how in 'space bar','mouse','mouse'){
        if((Get-Setting $Setting) -eq $false){ return }
        [void][QaPress.U]::SetForegroundWindow([IntPtr]$script:Win.Current.NativeWindowHandle); Start-Sleep 1; $o=$Box.Current.IsOffscreen
        if($how -eq 'space bar'){ $Box.SetFocus(); Start-Sleep 1; [Windows.Forms.SendKeys]::SendWait(' ') }
        else{ $r=$Box.Current.BoundingRectangle; [void][QaPress.U]::SetCursorPos([int]($r.X+[Math]::Min(12,$r.Width/2)),[int]($r.Y+$r.Height/2)); Start-Sleep 1; [QaPress.U]::mouse_event(2,0,0,0,[IntPtr]::Zero); Start-Sleep -Milliseconds 80; [QaPress.U]::mouse_event(4,0,0,0,[IntPtr]::Zero) }
        Start-Sleep 3; Say ('switch pressed with the {0}: the setting is now {1}; keyboard on it: {2}; off the screen: {3}' -f $how,(Get-Setting $Setting),$Box.Current.HasKeyboardFocus,$o); Say ('the switch on the page: {0}; can be used: {1}; place {2}; {3}' -f ([Windows.Automation.TogglePattern]$Box.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern)).Current.ToggleState,$Box.Current.IsEnabled,$Box.Current.BoundingRectangle,(Get-Where))
    }
}
function Get-Label($El){
    # What is written on a button. Its name for screen readers can be another one.
    $w=[Windows.Automation.TreeWalker]::RawViewWalker; $x=$w.GetFirstChild($El); $l=@(); while($x){ if([string]$x.Current.Name){ $l+=[string]$x.Current.Name }else{ $y=$w.GetFirstChild($x); if($y){ $l+=[string]$y.Current.Name } }; $x=$w.GetNextSibling($x) }; return (($l | Where-Object { $_ }) -join ' ')
}
function Press-Dialog($Dlg,[string]$Id){ Invoke-El ($Dlg.FindFirst($D,(New-Object Windows.Automation.PropertyCondition($W::AutomationIdProperty,$Id)))); Start-Sleep 3 }
function Find-DnsUndo([string]$What){
    # opens the VPN page and picks the line about DNS; true when its second button offers the way back
    Invoke-El (Get-El 'Vpn'); Start-Sleep 20
    $any=New-Object Windows.Automation.OrCondition((New-Object Windows.Automation.PropertyCondition($W::ControlTypeProperty,[Windows.Automation.ControlType]::DataItem)),(New-Object Windows.Automation.PropertyCondition($W::ControlTypeProperty,[Windows.Automation.ControlType]::ListItem)))
    foreach($list in @($script:Win.FindAll($D,(New-Object Windows.Automation.PropertyCondition($W::IsSelectionPatternAvailableProperty,$true))))){
        if($list.Current.BoundingRectangle.IsEmpty){ continue }
        $sp=$null; try{ $sp=[Windows.Automation.ScrollPattern]$list.GetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern) }catch{}; $end=$false
        for($step=0;$step -le 40 -and -not $end;$step++){
            $can=($sp -and $sp.Current.VerticallyScrollable); if($can){ $sp.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll,[Math]::Min(100,$step*5)); Start-Sleep -Milliseconds 500 }; $end=(-not $can -or $step*5 -ge 100)
            foreach($r in @($list.FindAll([Windows.Automation.TreeScope]::Children,$any))){
                $x=@(); try{ $x=@(Get-RowTexts $r) }catch{}
                if(($x -join ' ') -match 'DNS speed|DNS is fast|DNS: '){ ([Windows.Automation.SelectionItemPattern]$r.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern)).Select(); Start-Sleep 3; $t=Get-ShownText 'Act2'
                    Say ('SCREEN {0}: row "{1}"; second button "{2}"' -f $What,($x -join ' / '),$t); return ($t -match '^Undo the DNS change') }
            }
        }
    }
    throw 'the line about DNS was not found'
}
function Get-Dns{ return (([string](Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$guid").NameServer) -replace '[\s,]+',',').Trim(',') }   # '' = automatic from the router
function Invoke-Undo290([string]$Root,[string]$Settings){
    # 5.29.0's own two steps behind its button "Undo the DNS change" (read the note, put it back), with 5.29.0's own functions.
    # Needed here because 5.29.0's button first looks for an adapter and leaves out "Hyper-V" ones; GitHub's machines have only those.
    $f=Join-Path $env:RUNNER_TEMP ('und'+[guid]::NewGuid().ToString('N')+'.ps1'); $o="$f.txt"
    [IO.File]::WriteAllText($f,@'
param($Root,$Settings)
$ErrorActionPreference='Stop'
try{
    . (Join-Path $Root 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.ConfigDirectory=$Settings
    foreach($m in 'Core\Security.ps1','Core\Dns.ps1'){ . (Join-Path $Root $m) }
    $u=Get-YumDnsUndo; if($null -eq $u){ throw 'no note' }; "adapters in the note: $(@($u.Index).Count)"
    $j=Start-YumDnsChange -Index ([int]$u.Index) -Servers $(if([bool]$u.Static -and @($u.Servers).Count){ @($u.Servers) }else{ @('reset') }); if(-not $j.Proc.WaitForExit(60000)){ throw 'no answer in 60 s' }
    $r=Get-Content -LiteralPath $j.ResultFile -Raw | ConvertFrom-Json; "change ok: $($r.Ok) $($r.Message)"; if($r.Ok){ Clear-YumDnsUndo }
}catch{ 'error: '+$_.Exception.Message }
'@)
    $p=Start-Process powershell.exe -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$f`"",'-Root',"`"$Root`"",'-Settings',"`"$Settings`"" -PassThru -WindowStyle Hidden -RedirectStandardOutput $o
    if(-not $p.WaitForExit(180000)){ throw '5.29.0 did not finish the undo' }; Start-Sleep 2
    Say ('5.29.0''s own undo steps, without its button: {0}; DNS now "{1}" (empty = automatic)' -f (@(Get-Content -LiteralPath $o) -join '; '),(Get-Dns))
}
function Invoke-Dns293{
    # two notes as the new version writes them (this adapter, and one that is not here now), made by its own functions
    $f=Join-Path $env:RUNNER_TEMP ('two'+[guid]::NewGuid().ToString('N')+'.ps1'); $o="$f.txt"
    [IO.File]::WriteAllText($f,@'
param($Root,[int]$Ix)
$ErrorActionPreference='Stop'
try{
    . (Join-Path $Root 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.ConfigDirectory=$Root
    foreach($m in 'Core\Security.ps1','Core\Dns.ps1'){ . (Join-Path $Root $m) }
    $a=Get-NetAdapter -InterfaceIndex $Ix
    "this adapter: $(Save-YumDnsUndo -Adapter ([pscustomobject]@{Index=$Ix;Alias=[string]$a.Name;Guid=[string]$a.InterfaceGuid;Static=$false;Servers=@()}))"
    Start-Sleep 2
    "another one: $(Save-YumDnsUndo -Adapter ([pscustomobject]@{Index=9999;Alias='QA dock';Guid=[guid]::NewGuid().ToString('B');Static=$false;Servers=@()}))"
    "notes: $(@(Get-YumDnsUndoList).Count)"
}catch{ 'error: '+$_.Exception.Message }
'@)
    $p=Start-Process powershell.exe -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$f`"",'-Root',"`"$dir`"",'-Ix',$ix -PassThru -WindowStyle Hidden -RedirectStandardOutput $o
    if(-not $p.WaitForExit(120000)){ throw 'the notes were not written' }; $t=(@(Get-Content -LiteralPath $o) -join '; '); Say "the new version notes two DNS changes: $t"; if($t -notmatch 'notes: 2'){ throw 'not two notes' }
    Set-DnsClientServerAddress -InterfaceIndex $ix -ServerAddresses '9.9.9.9','149.112.112.112'; Start-Sleep 2
}
try{
    $v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
    $p1=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $p1 --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $file=Join-Path $p1 $n; if((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $sha){ throw 'not the published file' }
    $zip=@(Get-ChildItem -LiteralPath (Split-Path -Parent $Setup) -Filter 'YUMRAM-*.zip')[0]; if(-not $zip){ throw 'no zip after the build' }
    $dir=Join-Path $env:LOCALAPPDATA 'QaBack\YUMRAM'
    $rt=@(Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Sort-Object { [int]$_.RouteMetric+[int]$_.InterfaceMetric })[0]; $ix=[int]$rt.InterfaceIndex; $guid=[string](Get-NetAdapter -InterfaceIndex $ix).InterfaceGuid

    # 1. a used 5.29.0 with the weekly clean on (noted as done just now, so none runs here)
    Install-Qa $file; Set-Config @{DiskAutoClean=$true;DiskCleanupLast=(Get-Date).ToString('o')}; Start-Yum; $before=Open-Pages '5.29.0 before'; Stop-Yum

    # 2. the new version over it, by the step that YUMRAM's own update ends with
    $stage=Join-Path $env:RUNNER_TEMP 'stage'; Add-Type -AssemblyName System.IO.Compression.FileSystem; [IO.Compression.ZipFile]::ExtractToDirectory($zip.FullName,$stage)
    $p=Start-Process -FilePath (Join-Path $stage 'YUMRAM.exe') -ArgumentList @('--apply-update',"`"$stage`"",'--target',"`"$dir`"",'--wait-pid','0','--no-restart') -WindowStyle Hidden -PassThru -Wait
    Say ('updated: exit {0}, version {1}, kept to go back to: {2}' -f $p.ExitCode,(Get-Ver $dir),(Get-Ver (Join-Path $dir '.previous'))); if((Get-Ver (Join-Path $dir '.previous')) -ne $v){ throw 'nothing to go back to' }
    $newVer=Get-Ver $dir; Start-Yum; $mid=Open-Pages 'the new version, used'

    # 3. the advice of the question: switch "Automatic weekly clean" off, by the keyboard (a robot's toggle would skip the page's own click)
    Invoke-El (Get-El 'DiskCleanup'); Start-Sleep 12; $box=Get-Shown 'AutoClean'; if(-not $box){ throw 'the switch is not on the page' }; $was=Get-Setting 'DiskAutoClean'
    Switch-Off $box 'DiskAutoClean'; $now=Get-Setting 'DiskAutoClean'; Save-Picture 'weekly_clean_off'
    Say "weekly clean in the settings: before $was, after the press $now"; if($now -ne $false){ Note 'NOT TESTED: pressing the switch. No press changed it here, so the setting is written into the settings file and the rest goes on'; Stop-Yum; $cf=Join-Path $dir 'config.json'; $ct=[IO.File]::ReadAllText($cf); [IO.File]::WriteAllText($cf,($ct -replace '("DiskAutoClean"\s*:\s*)true','${1}false'),(New-Object Text.UTF8Encoding $false)); Say ('only that one value was changed; the setting is now {0}' -f (Get-Setting 'DiskAutoClean')); if((Get-Setting 'DiskAutoClean') -ne $false){ throw 'the setting could not be written' }; Start-Yum }

    # 4. the question: Cancel changes nothing
    $want=('YUMRAM {0} can delete some of your own files when it cleans up. Switch off "Automatic weekly clean" before you go back, and don''t press "Clean selected" there. It also has other problems that are fixed in the version you have now.' -f $v)
    Invoke-El (Get-El 'About'); Start-Sleep 8; $b=Get-Shown 'Rollback'; if(-not $b){ throw 'no button to go back' }; $label=Get-Label $b; Say ('SCREEN About: button says "{0}"; for screen readers "{1}"' -f $label,$b.Current.Name); Result 'BUTTON' ($label -eq "Go back to version $v" -and $b.Current.Name -match '^Go back to ') 'the About page still offers the way back'
    Invoke-El $b; $dlg=Find-Dialog 'Go back to the previous version'; if(-not $dlg){ throw 'the question did not open' }; $t=Get-DialogText $dlg; Save-Picture 'question'; Say "SCREEN question: $t"
    Result 'QUESTION' ($t.Contains($want)) 'the question warns with the approved words (WORDS-GO-BACK-QA-v2)'
    Press-Dialog $dlg '2'; Start-Sleep 5; Result 'CANCEL' ((Get-Ver $dir) -eq $newVer -and @(Get-YumProcs $dir).Count -gt 0) 'Cancel changes nothing'
    Stop-Yum; Invoke-Dns293; Start-Yum

    # 5. OK goes back
    Invoke-El (Get-El 'About'); Start-Sleep 8; Invoke-El (Get-Shown 'Rollback'); $dlg=Find-Dialog 'Go back to the previous version'; if(-not $dlg){ throw 'the question did not open again' }; Press-Dialog $dlg '1'
    $sb=$null; for($i=0;$i -lt 36 -and -not $sb;$i++){ Start-Sleep 5; if((Get-Ver $dir) -ne $v){ continue }; $script:Pids=@(Get-YumProcs $dir | ForEach-Object { [int]$_.ProcessId }); if($script:Pids.Count){ $sb=Find-SecurityButton $script:Pids } }
    Result 'BACK' ([bool]$sb) ('YUMRAM {0} is back and opened by itself (version now {1})' -f $v,(Get-Ver $dir)); if(-not $sb){ throw 'not back' }; Start-Sleep 30; $script:Win=$sb.Win
    Result 'STAYS-OFF' ((Get-Setting 'DiskAutoClean') -eq $false) 'the weekly clean is still off in the settings'
    $after=Open-Pages '5.29.0 after going back'; $new=@($after.Log | Where-Object { $before.Log -notcontains $_ }); Result 'PAGES' (-not $after.Bad.Count) 'every page of 5.29.0 opens with what the new version saved'
    if($new.Count){ Note ('complaints in the log that 5.29.0 did not have before: '+($new -join ' | ')) }
    Invoke-El (Get-El 'DiskCleanup'); Start-Sleep 12; $box=Get-Shown 'AutoClean'; $st=([Windows.Automation.TogglePattern]$box.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern)).Current.ToggleState; Save-Picture 'weekly_clean_after'; Result 'STAYS-OFF-PAGE' ("$st" -eq 'Off') "the page shows the weekly clean as $st"
    $u=Find-DnsUndo '5.29.0 after going back'; if($u){ Invoke-El (Get-Shown 'Act2'); for($i=0;$i -lt 15 -and (Get-Dns) -ne '';$i++){ Start-Sleep 2 }; Start-Sleep 2; if((Get-ShownText 'Details') -match 'No network adapter'){ Invoke-Undo290 $dir $dir } }
    Result 'DNS-BACK' ($u -and (Get-Dns) -eq '') ('5.29.0 can undo the DNS change; page says "{0}"; DNS now "{1}" (empty = automatic)' -f (Get-ShownText 'Details'),(Get-Dns))
}catch{ Result 'RUN' $false ('error: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); try{ Save-Picture 'error' }catch{} }
finally{ try{ Set-DnsClientServerAddress -InterfaceIndex $ix -ResetServerAddresses }catch{} }
Stop-Yum; Finish
