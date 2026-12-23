#requires -Version 5.1
# QA, 23 Dec 2026: does "What's running" show every program that uses 15 MB or more? svchost wasn't found in d581b2e on three systems.
# Published 5.29.0 first, then the new version over it, on one machine: the page's whole list against what Windows says is running.
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. It only looks; nothing is turned off.
param([Parameter(Mandatory=$true)][string]$Out,[string]$Setup=$env:SETUP,[string]$Tag='v5.29.0')
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='Running'
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0; $script:Notes=0
function Import-From([string]$File,[string[]]$Names,[switch]$Types){
    $f=Join-Path $PSScriptRoot $File; $tk=$null; $er=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($f,[ref]$tk,[ref]$er); if($er.Count){ throw "$File does not parse" }
    $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
    foreach($n in $Names){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n in $File" }; $x.Extent.Text }
    if($Types){ foreach($l in [IO.File]::ReadAllLines($f)){ if($l -match '^Add-Type '){ $l } } }
}
foreach($t in @(Import-From 'GuardStatus5290.ps1' @('Say','Result','Invoke-Native','Read-LogShared','Get-LogSince','Get-YumProcs','Get-WindowAnswer','Find-All','Move-Pointer','Move-PointerToTaskbar','Find-SecurityButton') -Types)){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SecurityPage5293.ps1' @('Note','Finish','Set-Config','Stop-Yum','Start-Yum','Invoke-El','Save-Picture'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'IdentifyServices.ps1' @('Get-El','Install-Qa','Get-Text','Wait-Identify','Get-RowTexts','Read-Labels','Open-List','Show-Look','Invoke-Identify','Read-Running'))){ . ([scriptblock]::Create($t)) }
Add-Type -AssemblyName System.Drawing
$pics=Join-Path $Out 'pictures'; New-Item -ItemType Directory -Path $pics -Force | Out-Null
$os=Get-CimInstance Win32_OperatingSystem; Say ('Machine: {0} build {1}, {2}' -f $os.Caption,$os.BuildNumber,$env:PROCESSOR_ARCHITECTURE)
$v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
$sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
$d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
$old=Join-Path $d $n; if((Get-FileHash -LiteralPath $old -Algorithm SHA256).Hash -ne $sha){ throw 'not the published file' }
$dir=Join-Path $env:LOCALAPPDATA 'QaIdentify\YUMRAM'
function Get-Truth{   # what Windows itself says: memory per program name, biggest first
    return @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Id -ne 0 } | Group-Object ProcessName | ForEach-Object { [pscustomobject]@{Name=($_.Name+'.exe').ToLowerInvariant();MB=(($_.Group | Measure-Object WorkingSet64 -Sum).Sum/1MB);Count=$_.Count} } | Sort-Object MB -Descending)
}
function Get-Rows{   # the rows Windows hands out right now, top to bottom, as the page stands
    $any=New-Object Windows.Automation.OrCondition((New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::DataItem)),(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::ListItem)))
    foreach($l in @($script:Win.FindAll([Windows.Automation.TreeScope]::Descendants,(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::AutomationIdProperty,'Items'))))){
        if($l.Current.BoundingRectangle.IsEmpty){ continue }; $script:List=$l
        foreach($r in @(Find-All $l ([Windows.Automation.TreeScope]::Children) $any 'the list of running programs' $script:Pids)){ foreach($y in @(Get-RowTexts $r)){ if($y -match '^(.+?\.exe)(\s|$)'){ $Matches[1].ToLowerInvariant(); break } } }
    }
}
function Get-Place{ $sp=$null; if($script:List -and $script:List.TryGetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern,[ref]$sp)){ return $sp } }
function Test-List([string]$Ver){
    Invoke-El (Get-El 'Processes'); Start-Sleep 20
    $a=@(Get-Rows); $sp=Get-Place; Say ('LIST {0}: as it opens, scrolled to {1:N0}%, {2} rows: {3}' -f $Ver,$(if($sp){ $sp.Current.VerticalScrollPercent }else{ -1 }),$a.Count,($a -join ', ')); Save-Picture "list-$Ver-open"
    # the reader of the earlier test: pick another program first, then look for svchost without scrolling
    [void](Read-Running "$Ver, picked first" @('explorer')); Start-Sleep 6; $b=@(Get-Rows); $sp=Get-Place
    Say ('LIST {0}: after picking another program, scrolled to {1:N0}%, svchost among the rows handed out: {2}; {3} rows: {4}' -f $Ver,$(if($sp){ $sp.Current.VerticalScrollPercent }else{ -1 }),($b -contains 'svchost.exe'),$b.Count,($b -join ', ')); Save-Picture "list-$Ver-picked"
    # the whole list, standing still (Pause), from top to bottom
    $t=@(Get-Truth); $p=Get-El 'Pause'; if($p){ Invoke-El $p; Start-Sleep 3 }; $seen=@{}
    for($k=0;$k -le 100;$k+=5){ $sp=Get-Place; if($sp -and $sp.Current.VerticallyScrollable){ try{ $sp.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll,[double]$k) }catch{ Say ('could not scroll to {0}%: {1}' -f $k,$_.Exception.Message) } }; Start-Sleep -Milliseconds 700; foreach($n in @(Get-Rows)){ if(-not $seen.ContainsKey($n)){ $seen[$n]=$k } } }
    if($p){ Invoke-El $p; Start-Sleep 3 }
    $big=@($t | Where-Object { $_.MB -ge 20 } | Select-Object -First 70); $miss=@($big | Where-Object { -not $seen.ContainsKey($_.Name) })
    Say ('WINDOWS {0}: {1} program names with 20 MB or more; the biggest: {2}' -f $Ver,$big.Count,((@($big | Select-Object -First 12) | ForEach-Object { '{0} {1:N0} MB ({2})' -f $_.Name,$_.MB,$_.Count }) -join ', '))
    Say ('LIST {0}: whole list, {1} names; first seen at: {2}' -f $Ver,$seen.Count,((@($seen.Keys | Sort-Object { $seen[$_] },{ $_ }) | ForEach-Object { '{0} {1}%' -f $_,$seen[$_] }) -join ', '))
    $rank=0; for($i=0;$i -lt $t.Count;$i++){ if($t[$i].Name -eq 'svchost.exe'){ $rank=$i+1; Say ('WINDOWS {0}: svchost uses {1:N0} MB in {2} processes, place {3}' -f $Ver,$t[$i].MB,$t[$i].Count,$rank) } }
    Result "ALL-$Ver" ($seen.Count -gt 0 -and -not $miss.Count) ('programs with 20 MB or more that are not in the list: {0}' -f $(if($miss.Count){ (@($miss | ForEach-Object { '{0} {1:N0} MB' -f $_.Name,$_.MB }) -join ', ') }else{ 'none' }))
    $x=(Read-Running "$Ver, last" @('svchost'))['svchost']; Result "SVCHOST-$Ver" ($seen.ContainsKey('svchost.exe') -and $x -and $x.Label -eq 'Keep' -and $x.Close -eq $false) ('svchost in the list {0}; label "{1}", can be closed there {2}' -f $seen.ContainsKey('svchost.exe'),$(if($x){ $x.Label }),$(if($x){ $x.Close }))
}
try{
    $logf=Join-Path $dir 'YUMRAM.log'; Install-Qa $old; Set-Config; Start-Yum; Test-List '5.29.0'; Stop-Yum
    Install-Qa $Setup; Start-Yum; Test-List 'new'
}catch{ Result 'RUN' $false ('error: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); try{ Save-Picture 'error' }catch{} }
Stop-Yum; Finish
