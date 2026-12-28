#requires -Version 5.1
# YUMRAM QA (28 Dec 2026, CEO D-274): the way back to automatic DNS through Windows' own Settings, followed on the screen of a
# Windows 11 test machine, and where Windows keeps DNS servers that somebody enters there. GitHub's machines only. Nothing of
# YUMRAM runs. No address of the machine goes into the log.
param([string]$Out="$env:RUNNER_TEMP\qa")
$ErrorActionPreference='Continue'
if($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted'){ Write-Host 'This runs only on a GitHub Actions machine.'; exit 2 }
[void](New-Item -ItemType Directory -Force -Path $Out)
$log=Join-Path $Out 'dns-settings.txt'
function Clean([string]$s){ $s=$s -replace '\b\d{1,3}(\.\d{1,3}){3}\b','[address]' -replace '(?i)\b([0-9a-f]{2}[-:]){5}[0-9a-f]{2}\b','[address]' -replace '(?i)\b[0-9a-f]{0,4}(:[0-9a-f]{0,4}){3,}(%\d+)?','[address]' -replace '(?i)C:\\Users\\[^\\\s]+','<profile>' -replace '\S+@\S+','[address]'; return ($s -replace '\s+',' ').Trim() }
function Say([string]$s){ $t=('{0:HH:mm:ss} {1}' -f (Get-Date),(Clean $s)); Write-Host $t; Add-Content -LiteralPath $log -Value $t -Encoding UTF8 }
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
$A=[Windows.Automation.AutomationElement]; $all=[Windows.Automation.Condition]::TrueCondition
$os=Get-CimInstance Win32_OperatingSystem; Say ('machine: {0}, build {1}' -f $os.Caption,$os.BuildNumber)

$route=Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Sort-Object { [int]$_.RouteMetric+[int]$_.InterfaceMetric } | Select-Object -First 1
$idx=$route.InterfaceIndex; $adapter=Get-NetAdapter -InterfaceIndex $idx; $guid=[string]$adapter.InterfaceGuid
Say ('network adapter: {0}' -f $adapter.InterfaceDescription)
# Where Windows holds servers for this adapter: names of the values only, and whether they are filled.
function Show-Places([string]$When){
    foreach($fam in 'Tcpip','Tcpip6'){
        $base="HKLM:\SYSTEM\CurrentControlSet\Services\$fam\Parameters\Interfaces\$guid"
        $keys=@(); if(Test-Path -LiteralPath $base){ $keys=@(Get-Item -LiteralPath $base)+@(Get-ChildItem -LiteralPath $base -Recurse -ErrorAction SilentlyContinue) }
        foreach($k in $keys){ foreach($n in $k.GetValueNames()){ if($n -match 'NameServer'){ $v=[string]$k.GetValue($n); Say ('  {0}: {1} place, value {2}: {3}' -f $When,$fam,$n,$(if([string]::IsNullOrWhiteSpace($v)){'empty'}else{'filled ({0} server(s))' -f @($v -split '[ ,]+' | Where-Object { $_ }).Count})) } } }
    }
}
function Get-State{ $k=Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$guid" -ErrorAction SilentlyContinue; $s=@(); foreach($n in 'NameServer','ProfileNameServer'){ if($k -and $k.PSObject.Properties[$n] -and -not [string]::IsNullOrWhiteSpace([string]$k.$n)){ $s+=$n } }; if($s.Count){ return 'own servers ('+($s -join ', ')+')' }; return 'automatic' }
function Test-Site{ try{ [void](Resolve-DnsName -Name 'www.wikipedia.org' -Type A -DnsOnly -QuickTimeout -ErrorAction Stop); return 'yes' }catch{ return 'no' } }

function Get-SettingsWindow([int]$Seconds=40){ $end=(Get-Date).AddSeconds($Seconds); while((Get-Date) -lt $end){ foreach($w in $A::RootElement.FindAll([Windows.Automation.TreeScope]::Children,$all)){ try{ if($w.Current.Name -eq 'Settings'){ return $w } }catch{} }; Start-Sleep -Milliseconds 700 }; return $null }
function Get-Items($Win){ $r=New-Object System.Collections.Generic.List[object]; foreach($e in $Win.FindAll([Windows.Automation.TreeScope]::Descendants,$all)){ try{ $c=$e.Current; if($c.Name){ $r.Add([pscustomobject]@{El=$e;Kind=($c.ControlType.ProgrammaticName -replace '^ControlType\.','');Name=[string]$c.Name;Id=[string]$c.AutomationId;On=$c.IsEnabled}) } }catch{} }; return ,$r }
function Show-Items($Win,[string]$Title){ Say "--- $Title"; $n=0; foreach($i in (Get-Items $Win)){ if($n -ge 90){ break }; if($i.Kind -in 'Text','Button','ComboBox','ListItem','Edit','CheckBox','Hyperlink','Group'){ $n++; Say ('  {0} | {1} | {2}' -f $i.Kind,$i.Name,$i.Id) } } }
function Press($El){ foreach($p in 'Invoke','ExpandCollapse','SelectionItem','Toggle'){ try{ switch($p){ 'Invoke' { ([Windows.Automation.InvokePattern]$El.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern)).Invoke() } 'ExpandCollapse' { ([Windows.Automation.ExpandCollapsePattern]$El.GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern)).Expand() } 'SelectionItem' { ([Windows.Automation.SelectionItemPattern]$El.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern)).Select() } 'Toggle' { ([Windows.Automation.TogglePattern]$El.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern)).Toggle() } }; return $p }catch{} }; return 'no' }
function Find-Edit($Win){ $items=Get-Items $Win; $seen=$false; foreach($i in $items){ if($i.Name -match 'DNS server assignment'){ $seen=$true; if($i.Kind -eq 'Button'){ return $i } }; if($seen -and $i.Kind -eq 'Button' -and $i.Name -match 'Edit'){ return $i } }; return $null }
function Open-Dialog{
    $w=Get-SettingsWindow; if(-not $w){ return $null }
    $b=Find-Edit $w; $end=(Get-Date).AddSeconds(20)
    while(-not $b -and (Get-Date) -lt $end){ Start-Sleep 2; $w=Get-SettingsWindow 5; if($w){ $b=Find-Edit $w } }
    if(-not $b){ return $null }
    Say ('pressing "{0}": {1}' -f $b.Name,(Press $b.El)); Start-Sleep 3; return (Get-SettingsWindow 5)
}
function Choose($Win,[string]$What){
    $box=(Get-Items $Win) | Where-Object { $_.Kind -eq 'ComboBox' } | Select-Object -First 1
    if(-not $box){ Say 'no list to choose from'; return $false }
    Say ('the list "{0}": {1}' -f $box.Name,(Press $box.El)); Start-Sleep 2
    $it=(Get-Items (Get-SettingsWindow 5)) | Where-Object { $_.Kind -eq 'ListItem' -and $_.Name -like $What } | Select-Object -First 1
    if(-not $it){ foreach($w in $A::RootElement.FindAll([Windows.Automation.TreeScope]::Children,$all)){ $it=(Get-Items $w) | Where-Object { $_.Kind -eq 'ListItem' -and $_.Name -like $What } | Select-Object -First 1; if($it){ break } } }
    if(-not $it){ Say "no entry like $What"; return $false }
    try{ ([Windows.Automation.SelectionItemPattern]$it.El.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern)).Select() }catch{ Say (Clean $_.Exception.Message) }
    Say ('chosen: "{0}"' -f $it.Name); Start-Sleep 1; return $true
}
function Save-It{ $s=(Get-Items (Get-SettingsWindow 5)) | Where-Object { $_.Kind -eq 'Button' -and $_.Name -eq 'Save' } | Select-Object -First 1; if(-not $s){ Say 'no Save button'; return $false }; Say ('pressing "Save": {0}' -f (Press $s.El)); Start-Sleep 6; return $true }

$verdict='NOT RUN'
try{
    Say ('before: {0}; a website is found: {1}' -f (Get-State),(Test-Site)); Show-Places 'before'
    Set-DnsClientServerAddress -InterfaceIndex $idx -ServerAddresses '1.1.1.2','1.0.0.2'; Start-Sleep 2
    $set=Get-State; Say ('two servers set, as a DNS program does: {0}; a website is found: {1}' -f $set,(Test-Site)); Show-Places 'set'
    if($set -eq 'automatic'){ throw 'the starting state was not reached' }
    Start-Process 'ms-settings:network-ethernet'; Start-Sleep 8
    $w=Get-SettingsWindow; if(-not $w){ throw 'the Settings window did not open' }
    if(-not (Find-Edit $w)){
        Show-Items $w 'the page as it opened'
        $card=(Get-Items $w) | Where-Object { $_.Kind -in 'Button','ListItem','Group' -and ($_.Name -match '(?i)^(ethernet|network)' ) -and $_.Name -notmatch '(?i)internet$' } | Select-Object -Last 1
        if($card){ Say ('opening "{0}": {1}' -f $card.Name,(Press $card.El)); Start-Sleep 4 }
    }
    Show-Items (Get-SettingsWindow 5) 'the page with the network'
    $d=Open-Dialog; if(-not $d){ throw 'no Edit button next to "DNS server assignment"' }
    Show-Items $d 'after Edit'
    if(-not (Choose $d 'Automatic*')){ throw 'Automatic could not be chosen' }
    if(-not (Save-It)){ throw 'Save could not be pressed' }
    $now=Get-State; $site=Test-Site; Say ('after Save: {0}; a website is found: {1}' -f $now,$site); Show-Places 'after Save'
    $verdict=if($now -eq 'automatic' -and $site -eq 'yes'){'PASS'}else{'FAIL'}
}catch{ Say ('stopped: {0}' -f $_.Exception.Message); try{ $w=Get-SettingsWindow 3; if($w){ Show-Items $w 'the page at the stop' } }catch{} }
Say ('ROW D1 (Windows'' own Settings bring back automatic DNS): {0}' -f $verdict); Write-Host ("::notice title=D1::{0}" -f $verdict)

# D2, a look: where Windows keeps servers entered in Settings (nothing is graded).
$where='NOT RUN'
try{
    if($verdict -ne 'PASS'){ throw 'D1 did not pass' }
    $d=Open-Dialog; if(-not $d){ throw 'no Edit button' }
    if(-not (Choose $d 'Manual*')){ throw 'Manual could not be chosen' }
    Start-Sleep 2; $w=Get-SettingsWindow 5
    $t=(Get-Items $w) | Where-Object { $_.Name -match 'IPv4' } | Select-Object -First 1
    if($t){ $tog=(Get-Items $w) | Where-Object { $_.Name -match 'IPv4' -and $_.Kind -in 'Button','CheckBox' } | Select-Object -First 1; if($tog){ try{ ([Windows.Automation.TogglePattern]$tog.El.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern)).Toggle(); Say 'IPv4 switched on' }catch{ Say 'IPv4 switch not pressed' } } }
    Start-Sleep 2; $w=Get-SettingsWindow 5; Show-Items $w 'after Manual and IPv4'
    $e=@((Get-Items $w) | Where-Object { $_.Kind -eq 'Edit' }) | Select-Object -First 1; if(-not $e){ throw 'no field' }
    ([Windows.Automation.ValuePattern]$e.El.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)).SetValue('9.9.9.9'); Start-Sleep 1
    [void](Save-It); Show-Places 'entered in Settings'; $where=Get-State
}catch{ Say ('D2 stopped: {0}' -f $_.Exception.Message) }
Say ('LOOK D2 (servers entered in Settings are kept as): {0}' -f $where); Write-Host ("::notice title=D2::{0}" -f $where)
Set-DnsClientServerAddress -InterfaceIndex $idx -ResetServerAddresses -ErrorAction SilentlyContinue
if($verdict -eq 'PASS'){ exit 0 }; exit 1
