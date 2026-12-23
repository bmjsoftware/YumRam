#requires -Version 5.1
# QA, 23 Dec 2026: "Look this item up again" pressed on Windows' own protection (firewall, Defender) in the published 5.29.0 and in 5.29.3 over it.
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. Needs GuardStatus5290.ps1 and SecurityPage5293.ps1 next to it.
param([Parameter(Mandatory=$true)][string]$Out,[string]$Setup=$env:SETUP,[string]$Tag='v5.29.0',[switch]$AddWinget)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='Label'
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
if(-not $Setup -or -not (Test-Path -LiteralPath $Setup)){ throw 'no 5.29.3 setup' }

$wg=Get-Command winget.exe -ErrorAction SilentlyContinue
if(-not $wg -and $AddWinget){
    try{
        [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12; $ProgressPreference='SilentlyContinue'
        Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force | Out-Null
        Install-Module Microsoft.WinGet.Client -Repository PSGallery -Force -Scope AllUsers; Import-Module Microsoft.WinGet.Client
        try{ Repair-WinGetPackageManager -AllUsers -Latest | Out-Null }catch{ Repair-WinGetPackageManager -Latest | Out-Null }
        Start-Sleep 10; $wg=Get-Command winget.exe -ErrorAction SilentlyContinue
    }catch{ Say ('winget could not be added: '+$_.Exception.Message) }
}
Say ('winget: {0}' -f $(if($wg){ (Invoke-Native { winget.exe --version }) -join ' ' }else{ 'not on this machine' }))

# ---- the published setup, checked against the release
$v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
$sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
$d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
$old=Join-Path $d $n; if((Get-FileHash -LiteralPath $old -Algorithm SHA256).Hash -ne $sha){ throw 'not the published file' }
$dir=Join-Path $env:LOCALAPPDATA 'QaIdentify\YUMRAM'
function Install-Qa([string]$File){
    $p=Start-Process -FilePath $File -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
    if($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw ('setup exit {0}' -f $p.ExitCode) }
    Say ('installed: YUMRAM {0}' -f ([IO.File]::ReadAllText((Join-Path $dir 'VERSION'))).Trim())
}
function Get-Text([string]$Id){ try{ $e=Get-El $Id; if($e){ return ([string]$e.Current.Name).Trim() } }catch{}; return '' }
function Get-Shown([string]$Id){ try{ $e=Get-El $Id; if($e -and -not $e.Current.BoundingRectangle.IsEmpty){ return ([string]$e.Current.Name).Trim() } }catch{}; return "" }   # a hidden line is still in the tree, without a place on the screen
function Wait-Identify([string]$What,[int]$Minutes=20){
    # finished = the page says so and the button can be pressed again, twice in a row
    $t=Get-Date; $ok=0; $last=''; Start-Sleep 8
    while(((Get-Date)-$t).TotalMinutes -lt $Minutes){
        $s=Get-Text 'ActivityStatus'; $b=Get-El 'Refresh'; if($s -ne $last -and $s -notmatch '^Looking up \d'){ Say ('{0}: page says "{1}" after {2:N0} s' -f $What,$s,((Get-Date)-$t).TotalSeconds); $last=$s }
        if($s -match '^(Lookup finished|Scan complete)$' -and $b -and $b.Current.IsEnabled){ $ok++; if($ok -ge 2){ return $true } }else{ $ok=0 }
        if($s -eq 'Scan error'){ break }; Start-Sleep 5
    }
    return $false
}
function Get-RowTexts($Row){ $w=[Windows.Automation.TreeWalker]::RawViewWalker; $st=New-Object Collections.Stack; $st.Push($Row); $r=New-Object Collections.Generic.List[string]
    while($st.Count){ $e=$st.Pop(); if($e.Current.ClassName -eq 'TextBlock'){ $r.Add(([string]$e.Current.Name).Trim()) }; $k=@(); $c=$w.GetFirstChild($e); while($c){ $k+=$c; $c=$w.GetNextSibling($c) }; for($i=$k.Count-1;$i -ge 0;$i--){ $st.Push($k[$i]) } }
    return @($r) }
function Read-Labels([string]$What,[string[]]$Names){
    $got=@{}; $c=New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::DataItem)
    $c2=New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::ListItem); $any=New-Object Windows.Automation.OrCondition($c,$c2)
    foreach($n in $Names){
        $box=Get-El 'Search'; ([Windows.Automation.ValuePattern]$box.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)).SetValue($n); Start-Sleep 3
        $list=Get-El 'IntelligenceResults'; $hit=$null; $texts=@()
        foreach($r in @(Find-All $list ([Windows.Automation.TreeScope]::Children) $any 'the list' $script:Pids)){ $x=@(Get-RowTexts $r); if($x -ccontains $n){ $hit=$r; $texts=$x; break } }
        if(-not $hit){ Say ('SCREEN {0}: "{1}" is not in the list' -f $What,$n); continue }
        ([Windows.Automation.SelectionItemPattern]$hit.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern)).Select(); Start-Sleep 2
        $pill=@($texts | Where-Object { $_ -in 'Turn off is fine','Your call','Careful','Keep' })[0]; $sel=Get-Text 'SelectedName'; $adv=Get-Text 'SelectedAdvice'
        $got[$n]=[pscustomobject]@{Pill=$pill;Panel=$(if($sel -ceq $n){ $adv }else{ '' })}
        Say ('SCREEN {0}: "{1}": in the list "{2}", in the panel "{3}" (panel shows "{4}"), why: {5}' -f $What,$n,$pill,$adv,$sel,(Get-Text 'SelectedAdviceWhy')); Save-Picture (('{0}-{1}' -f $What,$n) -replace '[^A-Za-z0-9.-]+','_')
    }
    $box=Get-El 'Search'; ([Windows.Automation.ValuePattern]$box.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)).SetValue(''); return $got
}
function Open-List{ Invoke-El (Get-El 'Intelligence'); Start-Sleep 8; if(-not (Get-El 'Refresh')){ throw 'no button Identify programs' } }

function Show-Look([string]$What,[datetime]$Since){ foreach($l in @(Get-LogSince $logf $Since | Where-Object { $_ -match 'RESEARCH WORKER STARTED|Research queue prepared' })){ Say ('LOG {0}: {1}' -f $What,($l -replace 'run=[0-9a-f]+; ','')) } }
function Invoke-Again([string]$What){
    Invoke-El (Get-El 'RefreshView'); Start-Sleep 3; $ok=$null
    foreach($q in @(Get-YumProcs $dir)){ foreach($w in [Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Descendants,(New-Object Windows.Automation.AndCondition((New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ProcessIdProperty,[int]$q.ProcessId)),(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::NameProperty,'OK')))))){ $ok=$w } }
    if(-not $ok){ throw 'the question of "Identify all again" was not found' }
    $t=Get-Date; Invoke-El $ok; if(-not (Wait-Identify $What)){ throw 'identifying all again did not finish' }; Say ('AGAIN {0}: finished after {1:N0} s' -f $What,((Get-Date)-$t).TotalSeconds); Show-Look $What $t
}
function Invoke-Identify([string]$What){ $t=Get-Date; Invoke-El (Get-El 'Refresh'); if(-not (Wait-Identify $What)){ throw "identifying did not finish: $What" }; Say ('IDENTIFY {0}: finished after {1:N0} s' -f $What,((Get-Date)-$t).TotalSeconds); Show-Look $What $t }
function Read-Data([string]$What){
    $o=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'IdentifyKeepData.ps1') -Out $Out -Root $dir }; $c=$LASTEXITCODE
    Result "DATA-$What" ($c -eq 0) "exit $c"; foreach($x in @($o)){ if([string]$x -notmatch '^\[\d\d:\d\d:\d\d\] '){ Say ('DATA {0}: {1}' -f $What,$x) }else{ Write-Host $x } }
}
function Press-Again([string]$What,[string]$Name){
    # select the item and press "Look this item up again"
    $any=New-Object Windows.Automation.OrCondition((New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::DataItem)),(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::ListItem)))
    $box=Get-El 'Search'; ([Windows.Automation.ValuePattern]$box.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)).SetValue($Name); Start-Sleep 3; $hit=$null
    foreach($r in @(Find-All (Get-El 'IntelligenceResults') ([Windows.Automation.TreeScope]::Children) $any 'the list' $script:Pids)){ if(@(Get-RowTexts $r) -ccontains $Name){ $hit=$r; break } }
    if(-not $hit){ Say ('PRESS {0}: "{1}" is not in the list' -f $What,$Name); return }
    ([Windows.Automation.SelectionItemPattern]$hit.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern)).Select(); Start-Sleep 2
    if((Get-Text 'SelectedName') -cne $Name){ throw ('the panel shows another item: '+(Get-Text 'SelectedName')) }
    $t=Get-Date; Invoke-El (Get-El 'ResearchSelected'); $done=Wait-Identify "$What $Name" 5; Say ('PRESS {0}: "{1}" looked up again, finished {2}' -f $What,$Name,$done); Show-Look $What $t
}
try{
    $logf=Join-Path $dir 'YUMRAM.log'; Install-Qa $old; Read-Data '5.29.0'
    $names=@(foreach($s in 'mpssvc','WinDefend'){ $x=Get-Service $s -ErrorAction SilentlyContinue; if($x){ [string]$x.DisplayName } }); $f=Join-Path $Out 'keep-5.29.0.lst'
    if(Test-Path -LiteralPath $f){ $names+=@([IO.File]::ReadAllLines($f)) }; $names=@($names | Where-Object { $_ } | Select-Object -Unique); Say ('to look at: {0}' -f ($names -join '; ')); if(-not $names.Count){ throw 'nothing to look at' }
    Set-Config; Start-Yum; Open-List; Invoke-Identify '5.29.0'; $a=Read-Labels '5.29.0' $names; foreach($n in $names){ Press-Again '5.29.0' $n }; $b=Read-Labels '5.29.0-looked-up-again' $names; Stop-Yum
    Install-Qa $Setup; Read-Data '5.29.3'; $t0=Get-Date; Start-Yum; Open-List
    # the first visit after the update: nobody presses anything
    $m=@(); for($i=0;$i -lt 36;$i++){ $m=@(Get-LogSince $logf $t0 | Where-Object { $_ -match 'Saved advice put right|Research queue prepared|Saved advice could not be checked' }); if(@($m | Where-Object { $_ -match 'Research queue prepared' }).Count){ break }; Start-Sleep 5 }
    Start-Sleep 6; foreach($l in $m){ Say ('LOG 5.29.3 first visit: {0}' -f $l) }; if(-not $m.Count){ Say 'first visit: nothing about saved advice or a scan in the log' }
    $line=Get-Shown 'KeepRepaired'; Say ('LINE first visit: "{0}"' -f $line); Save-Picture 'first-visit'
    $c0=Read-Labels '5.29.3-first-visit' $names; Say ('LINE after looking at the list: "{0}"' -f (Get-Shown 'KeepRepaired'))
    Invoke-El (Get-El 'Security'); Start-Sleep 8; Open-List; $line2=Get-Shown 'KeepRepaired'; Save-Picture 'second-visit'; Say ('LINE second visit: "{0}"' -f $line2)
    Result 'KEEP-LINE' ($line -match '^We corrected wrong advice for (\d+ parts|1 part) of Windows\. (They say|It says) "Keep" again, so please leave (them|it) on\.$') 'the page says once, on the first visit after the update, that wrong advice was corrected'
    Result 'KEEP-LINE-ONCE' ($line -and -not $line2) 'the line is gone on the second visit'
    Invoke-Identify '5.29.3 over it'

    $c=Read-Labels '5.29.3-over-it' $names; foreach($n in $names){ Press-Again '5.29.3' $n }; $z=Read-Labels '5.29.3-looked-up-again' $names
    foreach($n in $names){ Say ('MEASURED "{0}": 5.29.0 "{1}", looked up again "{2}"; 5.29.3 over it "{3}", looked up again "{4}"' -f $n,$a[$n].Pill,$b[$n].Pill,$c[$n].Pill,$z[$n].Pill) }
    $lost=@($names | Where-Object { $a[$_] -and $b[$_] -and $a[$_].Pill -eq 'Keep' -and $b[$_].Pill -ne 'Keep' }); Say ('5.29.0: "Keep" lost by the button for {0} of {1}' -f $lost.Count,$names.Count)
    Result 'KEEP-5293' (@($names | Where-Object { -not $z[$_] -or $z[$_].Pill -ne 'Keep' }).Count -eq 0) 'in 5.29.3 all of them say "Keep" after "Look this item up again"'
    Result 'KEEP-SAVED' (@($names | Where-Object { -not $c0[$_] -or $c0[$_].Pill -ne 'Keep' -or $c0[$_].Panel -ne 'Keep' -or -not $c[$_] -or $c[$_].Pill -ne 'Keep' -or $c[$_].Panel -ne 'Keep' }).Count -eq 0) 'the wrong answers 5.29.0 had saved are put right by the update, without a press on the button (line 140)'
}catch{ Result 'RUN' $false ('error: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); try{ Save-Picture 'error' }catch{} }
Stop-Yum; Finish
