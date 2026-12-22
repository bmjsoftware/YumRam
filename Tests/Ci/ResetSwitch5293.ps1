#requires -Version 5.1
# QA, 22 Dec 2026 (Q-038): does Settings > Reset switch "Look up unknown programs online" on, on a real screen?
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. It changes nothing in Windows, only YUMRAM's own settings.
#   PRIVACY   Reset on the "Privacy and data" page, the question's box left as it comes ("Only the ... page"), then Apply
#   GENERAL   control: the same on the "General" page; the switch must stay off
#   ALL       Reset on "General" with that box unticked (every page), then Apply
#   LOOKUP    "Identify programs" with the switch off (no online lookup) and after Reset + Apply (YUMRAM's own log shows it)
# In LOOKUP the names of programs on this throwaway machine go to Bing, as they would for a user. Nothing personal is on it.
# Needs GuardStatus5290.ps1 and SecurityPage5293.ps1 next to it (the checked reader and the start/stop helpers).
param(
    [Parameter(Mandatory=$true)][string]$Out,
    [string]$Setup='',[string]$SetupSha='',[string]$Tag='v5.29.0',[string]$Version='',[switch]$SkipLookup
)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='Reset'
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
Say ('Machine: {0} build {1}; Reset; YUMRAM {2}, setup SHA-256 {3}, {4}' -f $os.Caption,$os.BuildNumber,$v,$h.ToLowerInvariant(),$src)
$dir=Join-Path $env:LOCALAPPDATA 'QaResetPage\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'; $cfgFile=Join-Path $dir 'config.json'
$p=Start-Process -FilePath $Setup -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
if($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw ('setup exit {0}' -f $p.ExitCode) }

$A=[Windows.Automation.AutomationElement]; $TS=[Windows.Automation.TreeScope]
function Get-Saved{ for($i=0;$i -lt 5;$i++){ try{ $c=[IO.File]::ReadAllText($cfgFile) | ConvertFrom-Json; return $(if($c.PSObject.Properties['EnableOnlineResearch']){ [string][bool]$c.EnableOnlineResearch }else{ 'not in the file' }) }catch{ Start-Sleep 1 } }; return 'unreadable' }
function Get-Box{ $e=Get-El 'EnableOnlineResearch'; if(-not $e){ return 'not found' }; return [string]([Windows.Automation.TogglePattern]$e.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern)).Current.ToggleState }
function Open-Tab([string]$Name){
    $c=New-Object Windows.Automation.AndCondition((New-Object Windows.Automation.PropertyCondition($A::ControlTypeProperty,[Windows.Automation.ControlType]::TabItem)),(New-Object Windows.Automation.PropertyCondition($A::NameProperty,$Name)))
    $t=$script:Win.FindFirst($TS::Descendants,$c); if(-not $t){ throw "no page '$Name' in Settings" }
    ([Windows.Automation.SelectionItemPattern]$t.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern)).Select(); Start-Sleep 3
}
function Get-Question{
    # the question is a window of its own, owned by YUMRAM's window
    $c=New-Object Windows.Automation.PropertyCondition($A::NameProperty,'Reset settings')
    for($i=0;$i -lt 20;$i++){ $q=$script:Win.FindFirst($TS::Descendants,$c); if(-not $q){ $q=$A::RootElement.FindFirst($TS::Children,$c) }; if($q){ return $q }; Start-Sleep 1 }
    return $null
}
function Get-In($Parent,[string]$Id){ return $Parent.FindFirst($TS::Descendants,(New-Object Windows.Automation.PropertyCondition($A::AutomationIdProperty,$Id))) }
function Invoke-Reset([string]$Case,[string]$Tab,[bool]$EveryPage){
    # Returns @{Before;Box;Saved}: the file before, the box after Reset, the file after Apply
    Stop-Yum; Remove-Item -LiteralPath $cfgFile -Force -ErrorAction SilentlyContinue; Set-Config; Start-Yum
    Invoke-El (Get-El 'Settings'); Start-Sleep 8
    Open-Tab 'Privacy and data'; $b0=Get-Box; Save-Picture "$Case-1-before"; $before=Get-Saved
    if($Tab -ne 'Privacy and data'){ Open-Tab $Tab }
    Invoke-El (Get-El 'Reset'); $q=Get-Question; if(-not $q){ throw 'the Reset question did not open' }
    $o=Get-In $q 'Option'; $tp=[Windows.Automation.TogglePattern]$o.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern); $asComes=[string]$tp.Current.ToggleState
    if($EveryPage){ $tp.Toggle(); Start-Sleep 1 }
    $now=[string]$tp.Current.ToggleState; Save-Picture "$Case-2-question"
    Say ('{0}: page "{1}"; the box in the question comes as {2}, left as {3}' -f $Case,$Tab,$asComes,$now)
    Invoke-El (Get-In $q 'Ok'); Start-Sleep 4
    Open-Tab 'Privacy and data'; $box=Get-Box; $mid=Get-Saved; Save-Picture "$Case-3-after-reset"
    Invoke-El (Get-El 'Apply'); Start-Sleep 6; $saved=Get-Saved; $box2=Get-Box; Save-Picture "$Case-4-after-apply"
    Say ('{0}: box before {1}, after Reset {2}, after Apply {3}; saved setting before {4}, after Reset {5}, after Apply {6}' -f $Case,$b0,$box,$box2,$before,$mid,$saved)
    return [pscustomobject]@{BoxBefore=$b0;Before=$before;Box=$box;Mid=$mid;Saved=$saved;Comes=$asComes}
}

foreach($c in @(@('PRIVACY','Privacy and data',$false),@('GENERAL','General',$false),@('ALL','General',$true))){
    try{
        $r=Invoke-Reset $c[0] $c[1] $c[2]
        if($r.BoxBefore -ne 'Off'){ Note ('{0}: the switch was "{1}" before Reset, not Off; not judged' -f $c[0],$r.BoxBefore); continue }
        Result $c[0] ($r.Box -eq 'Off' -and $r.Saved -eq 'False') ('Reset on "{0}"{1}: the switch was Off and must stay Off; after Reset it is {2}, saved after Apply: {3}' -f $c[1],$(if($c[2]){' for every page'}else{', only that page'}),$r.Box,$r.Saved)
    }catch{ Result $c[0] $false ('error: '+$_.Exception.Message) }
}

if(-not $SkipLookup){
    function Invoke-Identify([string]$Case,[int]$Seconds){
        # presses "Identify programs" and reads YUMRAM's own log: did it look anything up online?
        $t0=Get-Date; Invoke-El (Get-El 'Intelligence'); Start-Sleep 8; $b=Get-El 'Refresh'; if(-not $b){ throw 'no button Identify programs' }; Invoke-El $b
        $online=@(); $started=''; $seen=$null
        while(((Get-Date)-$t0).TotalSeconds -lt $Seconds){
            Start-Sleep 10; $l=@(Get-LogSince $logf $t0); $s=@($l | Where-Object { $_ -match 'RESEARCH WORKER STARTED' }); if($s.Count){ $started=[string]$s[-1]; if(-not $seen){ $seen=Get-Date } }
            $online=@($l | Where-Object { $_ -match 'ONLINE RESEARCH EXECUTION' }); if($online.Count -ge 3){ break }
            if($seen -and $Case -eq 'OFF' -and ((Get-Date)-$seen).TotalSeconds -gt 240){ break }
        }
        Save-Picture "LOOKUP-$Case"; Say ('LOOKUP {0}: {1}' -f $Case,$(if($started){$started}else{'the lookup step did not start'})); foreach($x in ($online | Select-Object -First 3)){ Say ('LOG '+$x) }
        return [pscustomobject]@{Started=[bool]$started;Online=$online.Count}
    }
    try{
        Stop-Yum; Remove-Item -LiteralPath $cfgFile -Force -ErrorAction SilentlyContinue; Set-Config; Start-Yum
        $off=Invoke-Identify 'OFF' 600
        if(-not $off.Started){ Note 'LOOKUP: with the switch off the lookup step did not start; no control' }else{ Result 'LOOKUP-off' ($off.Online -eq 0) ('control: switch off, lookups shown in YUMRAM''s log: {0}' -f $off.Online) }
        Stop-Yum; foreach($f in 'intelligence-db.json','research-cache.json','research-history.json','research-status.json'){ Get-ChildItem -LiteralPath $dir -Recurse -Filter $f -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue }
        [void](Invoke-Reset 'LOOKUP' 'Privacy and data' $false); $on=Invoke-Identify 'AFTER-RESET' 600
        if(-not $on.Started){ Note 'LOOKUP: after Reset the lookup step did not start; not judged' }else{ Result 'LOOKUP-after-reset' ($on.Online -eq 0) ('nobody ticked the switch, only Reset and Apply; lookups shown in YUMRAM''s log: {0} (counting stops at 3)' -f $on.Online) }
    }catch{ Result 'LOOKUP' $false ('error: '+$_.Exception.Message) }
}
Say ('pictures: {0}; QA looks at each one' -f @(Get-ChildItem $pics).Count); Stop-Yum; Finish
