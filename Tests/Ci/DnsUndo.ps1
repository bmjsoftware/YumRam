#requires -Version 5.1
# QA, 23 Dec 2026 (line 48): a DNS change made by the published 5.29.0, then the network adapter gets another name. Is "Undo the DNS change" still there
# after the update, does it put back what was there, and does it leave a DNS server alone that the person set on their own?
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. Needs GuardStatus5290.ps1 and SecurityPage5293.ps1 next to it.
param([Parameter(Mandatory=$true)][string]$Out,[string]$Setup=$env:SETUP,[string]$Tag='v5.29.0')
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='DnsUndo'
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
function Find-DnsRow([string]$What){
    # opens the VPN page and picks the line about DNS speed; true when its second button offers "Undo the DNS change"
    Invoke-El (Get-El 'Vpn'); Start-Sleep 20; $seen=@{}
    $any=New-Object Windows.Automation.OrCondition((New-Object Windows.Automation.PropertyCondition($W::ControlTypeProperty,[Windows.Automation.ControlType]::DataItem)),(New-Object Windows.Automation.PropertyCondition($W::ControlTypeProperty,[Windows.Automation.ControlType]::ListItem)))
    foreach($list in @($script:Win.FindAll($D,(New-Object Windows.Automation.PropertyCondition($W::IsSelectionPatternAvailableProperty,$true))))){
        if($list.Current.BoundingRectangle.IsEmpty){ continue }
        $sp=$null; try{ $sp=[Windows.Automation.ScrollPattern]$list.GetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern) }catch{}; $end=$false
        for($step=0;$step -le 40 -and -not $end;$step++){
            $can=($sp -and $sp.Current.VerticallyScrollable); if($can){ $sp.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll,[Math]::Min(100,$step*5)); Start-Sleep -Milliseconds 500 }; $end=(-not $can -or $step*5 -ge 100)
            foreach($r in @($list.FindAll([Windows.Automation.TreeScope]::Children,$any))){
                $x=@(); try{ $x=@(Get-RowTexts $r) }catch{}; if(-not $x.Count){ continue }; $seen[($x -join ' / ')]=$true
                if(($x -join ' ') -match 'DNS speed|DNS is fast|DNS: '){
                    ([Windows.Automation.SelectionItemPattern]$r.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern)).Select(); Start-Sleep 3; $b=Get-Shown 'Act2'; $t=$(if($b){ [string]$b.Current.Name }else{ '' })
                    Say ('SCREEN {0}: row "{1}"; first button "{2}", second button "{3}"' -f $What,($x -join ' / '),(Get-ShownText 'Act'),$t); Save-Picture ($What -replace '[^A-Za-z0-9.]+','_'); return ($t -match '^Undo the DNS change')
                }
            }
        }
    }
    Say ('SCREEN {0}: no line about DNS; {1} rows read: {2}' -f $What,$seen.Count,(($seen.Keys | Sort-Object) -join '; ')); Save-Picture ($What -replace '[^A-Za-z0-9.]+','_'); throw 'the line about DNS was not found'
}
function Install-Qa([string]$File){
    $p=Start-Process -FilePath $File -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
    if($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw ('setup exit {0}' -f $p.ExitCode) }; Say ('installed: YUMRAM {0}' -f ([IO.File]::ReadAllText((Join-Path $dir 'VERSION'))).Trim())
}
function Get-Dns{ return (([string](Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$guid").NameServer) -replace '[\s,]+',',').Trim(',') }   # '' = automatic from the router
function Set-Dns([string]$S){ if($S){ Set-DnsClientServerAddress -InterfaceIndex $ix -ServerAddresses ($S -split ',') }else{ Set-DnsClientServerAddress -InterfaceIndex $ix -ResetServerAddresses }; Start-Sleep 2; if((Get-Dns) -ne $S){ throw "the test could not set DNS to '$S'" } }
function Set-Name([string]$N){ $a=Get-NetAdapter -InterfaceIndex $ix; if($a.Name -ne $N){ Rename-NetAdapter -Name $a.Name -NewName $N; Start-Sleep 2 }; $a=Get-NetAdapter -InterfaceIndex $ix; if($a.Name -ne $N){ throw 'the rename failed' } }
function Invoke-Change290{
    # the DNS change as 5.29.0's page makes it, with 5.29.0's own functions from the installed folder: note what was there, then set Quad9.
    # By its functions, not by the button: 5.29.0 leaves out adapters with "Hyper-V" in their description, and GitHub's machines have only those.
    $f=Join-Path $env:RUNNER_TEMP ('chg'+[guid]::NewGuid().ToString('N')+'.ps1'); $o="$f.txt"
    [IO.File]::WriteAllText($f,@'
param($Root,[int]$Ix)
$ErrorActionPreference='Stop'
try{
    . (Join-Path $Root 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.ConfigDirectory=$Root
    foreach($m in 'Core\Security.ps1','Core\Dns.ps1'){ . (Join-Path $Root $m) }
    $own=Get-YumDnsAdapter; "page finds an adapter by itself: $($null -ne $own)"
    $a=Get-NetAdapter -InterfaceIndex $Ix; $s=@((Get-DnsClientServerAddress -InterfaceIndex $Ix -AddressFamily IPv4).ServerAddresses)
    $ns=[string](Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$($a.InterfaceGuid)").NameServer
    $ad=[pscustomobject]@{Index=$Ix;Alias=[string]$a.Name;Description=[string]$a.InterfaceDescription;Servers=$s;Static=(-not [string]::IsNullOrWhiteSpace($ns))}
    "record made: $(Save-YumDnsUndo -Adapter $ad)"
    $j=Start-YumDnsChange -Index $Ix -Servers @('9.9.9.9','149.112.112.112'); if(-not $j.Proc.WaitForExit(60000)){ throw 'no answer in 60 s' }
    "change: $((Get-Content -LiteralPath $j.ResultFile -Raw) -replace '\s+',' ')"
}catch{ 'error: '+$_.Exception.Message }
'@)
    $p=Start-Process powershell.exe -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$f`"",'-Root',"`"$dir`"",'-Ix',$ix -PassThru -WindowStyle Hidden -RedirectStandardOutput $o
    if(-not $p.WaitForExit(180000)){ throw 'the change did not finish' }; $t=(@(Get-Content -LiteralPath $o) -join '; ')
    Say ('5.29.0 changes DNS: {0}; now {1}; record: {2}' -f $t,(Get-Dns),([IO.File]::Exists($undo))); if((Get-Dns) -ne $quad -or -not [IO.File]::Exists($undo)){ throw '5.29.0 made no change or no record' }
}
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
function Press-Undo([string]$What){
    $b=Get-Shown 'Act2'; if(-not $b.Current.IsEnabled){ throw 'the button cannot be pressed' }; Invoke-El $b; Start-Sleep 3; $say=Get-ShownText 'Details'
    for($i=0;$i -lt 12 -and $say -match 'Waiting for';$i++){ Start-Sleep 2; $say=Get-ShownText 'Details' }; Start-Sleep 3
    Say ('{0}: page says "{1}"; DNS now "{2}" (empty = automatic); a record is left: {3}' -f $What,$say,(Get-Dns),([IO.File]::Exists($undo))); Save-Picture (($What -replace '[^A-Za-z0-9.]+','_')+'_pressed'); return $say
}
$quad='9.9.9.9,149.112.112.112'; $own='208.67.222.222'; $new='QA renamed network'
try{
    $v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
    $p1=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $p1 --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $file=Join-Path $p1 $n; if((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $sha){ throw 'not the published file' }
    $dir=Join-Path $env:LOCALAPPDATA 'QaDns\YUMRAM'; $undo=Join-Path $dir 'dns-undo.json'; $keep=Join-Path $env:RUNNER_TEMP 'record-5290.json'
    $rt=@(Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Sort-Object { [int]$_.RouteMetric+[int]$_.InterfaceMetric })[0]; $ix=[int]$rt.InterfaceIndex; $na=Get-NetAdapter -InterfaceIndex $ix; $guid=[string]$na.InterfaceGuid; $name=[string]$na.Name; $first=Get-Dns
    Say ('network adapter {0} "{1}" ({2}); DNS set by hand before the test: "{3}"' -f $ix,$name,$na.InterfaceDescription,$first)

    # 1. 5.29.0 alone: the way back it offers after the adapter got another name
    Install-Qa $file; Set-Config; Set-Dns ''; Invoke-Change290; Copy-Item -LiteralPath $undo -Destination $keep -Force; Set-Name $new
    Start-Yum; $u=Find-DnsRow '5.29.0 renamed'; if($u){ $s=Press-Undo '5.29.0 renamed'; if($s -match 'No network adapter'){ Invoke-Undo290 $dir $dir } }
    Result 'BEFORE-5290' ($u -and (Get-Dns) -eq '') '5.29.0: after the rename, "Undo the DNS change" is there and DNS is automatic again'; Stop-Yum
    if([IO.File]::Exists($undo)){ Remove-Item -LiteralPath $undo -Force }
    $app290=Join-Path $env:RUNNER_TEMP 'app5290'; Copy-Item -LiteralPath $dir -Destination $app290 -Recurse -Force   # its program files, for part 5

    # 2. the person had their own DNS server, 5.29.0 changed it, the adapter got another name, then 5.29.3 is installed
    Set-Name $name; Set-Dns $own; Invoke-Change290; Set-Name $new; Install-Qa $Setup
    Start-Yum; $u=Find-DnsRow 'new version, own server before'; Result 'OFFER-OWN' $u 'the new version offers "Undo the DNS change" for a change made by 5.29.0, after the rename'
    if($u){ $s=Press-Undo 'new version, own server before'; Result 'UNDO-OWN' ((Get-Dns) -eq $own -and -not [IO.File]::Exists($undo)) 'Undo puts back the person''s own DNS server, and nothing is left to undo' }; Stop-Yum

    # 3. the same with automatic DNS before; the record is the one 5.29.0 wrote in step 1
    Copy-Item -LiteralPath $keep -Destination $undo -Force; Set-Dns $quad
    Start-Yum; $u=Find-DnsRow 'new version, automatic before'; Result 'OFFER-AUTO' $u 'the new version offers "Undo the DNS change"'
    if($u){ $s=Press-Undo 'new version, automatic before'; Result 'UNDO-AUTO' ((Get-Dns) -eq '' -and -not [IO.File]::Exists($undo)) 'Undo sets DNS back to automatic, and nothing is left to undo' }; Stop-Yum

    # 4. the record's number now belongs to an adapter where the person set a DNS server themselves (not one of YUMRAM's): it must stay
    Copy-Item -LiteralPath $keep -Destination $undo -Force; Set-Dns $own
    Start-Yum; $u=Find-DnsRow 'new version, somebody else''s server'; if($u){ $s=Press-Undo 'new version, somebody else''s server'; Result 'NOT-MINE' ((Get-Dns) -eq $own) 'Undo leaves a DNS server alone that YUMRAM did not set' }else{ Result 'NOT-MINE' ((Get-Dns) -eq $own) 'no Undo is offered, and the DNS server stays' }
    Stop-Yum

    # 5. DNS changed on two adapters with the new version, then back to 5.29.0: it must still undo the first one, and the new version the second later
    $more=Join-Path $dir 'dns-undo-more.json'; foreach($x in $undo,$more){ if([IO.File]::Exists($x)){ Remove-Item -LiteralPath $x -Force } }; Set-Dns ''; Invoke-Dns293
    Invoke-Undo290 $app290 $dir; Result 'BACK-5290' ((Get-Dns) -eq '' -and -not [IO.File]::Exists($undo)) 'after going back, 5.29.0 can undo the first of two DNS changes'
    Result 'SECOND-KEPT' ([IO.File]::Exists($more) -and [IO.File]::ReadAllText($more) -match 'QA dock') 'the note about the second adapter is still there for the new version'
}catch{ Result 'RUN' $false ('error: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); try{ Save-Picture 'error' }catch{} }
finally{ try{ Set-Dns $first; Set-Name $name }catch{ Say 'the adapter could not be set back (this machine is thrown away)' } }
Stop-Yum; Finish
