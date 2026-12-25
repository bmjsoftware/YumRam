#requires -Version 5.1
# QA, 23 Dec 2026: an ORDINARY identification in the published 5.29.0, on the page: which Windows services say "Turn off is fine"?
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
function Get-El([string]$Id){   # a slow machine can take longer than Windows waits: ask again, and write down whether the window answered
    for($try=1;$try -le 5;$try++){
        try{ return $script:Win.FindFirst([Windows.Automation.TreeScope]::Descendants,(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::AutomationIdProperty,$Id))) }
        catch{
            $e=$_.Exception; while($e.InnerException){ $e=$e.InnerException }; $script:ReaderErrors++; $w=Get-WindowAnswer $script:Pids; if($w.Silent){ $script:WindowSilent++ }
            Say ('READER ERROR at {0}, try {1}: 0x{2:X8}; YUMRAM window {3}' -f $Id,$try,$e.HResult,$w.Text); if($try -eq 5){ throw }; Start-Sleep 3
        }
    }
}
Add-Type -AssemblyName System.Drawing
$pics=Join-Path $Out 'pictures'; New-Item -ItemType Directory -Path $pics -Force | Out-Null
$os=Get-CimInstance Win32_OperatingSystem; Say ('Machine: {0} build {1}, {2}' -f $os.Caption,$os.BuildNumber,$env:PROCESSOR_ARCHITECTURE)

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
function Get-Details{
    # Q-165: the closed box "Details" on "What's on my PC". Opened by the test; other pages have a "Details" too, so only the visible box counts.
    $c=New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::NameProperty,'Details')
    foreach($e in @($script:Win.FindAll([Windows.Automation.TreeScope]::Descendants,$c))){
        $p=$null; if($e.Current.BoundingRectangle.IsEmpty -and -not $e.Current.IsOffscreen){ continue }; if(-not $e.TryGetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern,[ref]$p)){ continue }
        try{ if($p.Current.ExpandCollapseState -ne 'Expanded'){ $p.Expand(); Start-Sleep 1 } }catch{ continue }
        $x=$e.FindFirst([Windows.Automation.TreeScope]::Descendants,(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::AutomationIdProperty,'Details'))); if($x -and [string]$x.Current.Name -match '(?m)^State: '){ return [string]$x.Current.Name }
    }
    return ''
}
function Read-Startup([string]$What){
    # Q-161 on "Startup apps": two entries start notepad.exe (a part of Windows), two start another program through cmd.exe; one of each has "Printer" in its name.
    Invoke-El (Get-El 'Startup'); Start-Sleep 25; $got=@{}
    $any=New-Object Windows.Automation.OrCondition((New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::DataItem)),(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::ListItem)))
    foreach($at in 0,25,50,75,100){ foreach($l in @($script:Win.FindAll([Windows.Automation.TreeScope]::Descendants,(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::AutomationIdProperty,'Items'))))){
        if($l.Current.BoundingRectangle.IsEmpty){ continue }
        $sp=$null; if($l.TryGetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern,[ref]$sp) -and $sp.Current.VerticallyScrollable){ try{ $sp.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll,[double]$at); Start-Sleep 1 }catch{} }elseif($at){ continue }
        foreach($r in @(Find-All $l ([Windows.Automation.TreeScope]::Children) $any 'the list of start-up apps' $script:Pids)){
            try{ if((@(Get-RowTexts $r) -join ' ') -notmatch 'Notepad|Command Processor'){ continue }; ([Windows.Automation.SelectionItemPattern]$r.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern)).Select(); Start-Sleep 2 }catch{ continue }
            $k=('{0} | {1}' -f (Get-Text 'ExplainPath'),((Get-Text 'ExplainAdvice') -replace '\s+',' ')); if(-not $got.ContainsKey($k)){ $got[$k]=1; Say ('STARTUP {0}: {1}' -f $What,$k) } } } }
    Save-Picture (('startup-{0}' -f $What) -replace '[^A-Za-z0-9.-]+','_'); return $got
}
function Read-Labels([string]$What,[string[]]$Names){
    $got=@{}; $c=New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::DataItem)
    $c2=New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::ListItem); $any=New-Object Windows.Automation.OrCondition($c,$c2)
    foreach($n in $Names){
        $box=Get-El 'Search'; ([Windows.Automation.ValuePattern]$box.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)).SetValue($n); Start-Sleep 3
        $list=Get-El 'IntelligenceResults'; $hit=$null; $texts=@()
        foreach($r in @(Find-All $list ([Windows.Automation.TreeScope]::Children) $any 'the list' $script:Pids)){ $x=@(Get-RowTexts $r); if($x -ccontains $n){ if($hit){ Say ('ALSO {0}: another row with that name: {1}' -f $What,(($x -join ' / ') -replace '\s+',' ')) }else{ $hit=$r; $texts=$x } } }
        if(-not $hit){ Say ('SCREEN {0}: "{1}" is not in the list' -f $What,$n); continue }
        ([Windows.Automation.SelectionItemPattern]$hit.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern)).Select(); Start-Sleep 2
        if($n -match '^Microsoft QA Runtime All' -or $n -eq 'DNS Client'){ $w=[Windows.Automation.TreeWalker]::RawViewWalker; $q=New-Object Collections.Queue; $q.Enqueue($hit); while($q.Count){ $e=$q.Dequeue(); if([string]$e.Current.Name -cin 'Installed program','Part of Windows'){ Say ('KIND {0}: "{1}" has {2:N0} units of room in the list (it needs about {3})' -f $What,$e.Current.Name,$e.Current.BoundingRectangle.Width,$(if($e.Current.Name -ceq 'Part of Windows'){ 94 }else{ 101 })) }; $k=$w.GetFirstChild($e); while($k){ $q.Enqueue($k); $k=$w.GetNextSibling($k) } } }
        $pill=@($texts | Where-Object { $_ -in 'Turn off is fine','Your call','Careful','Keep' })[0]; $sel=Get-Text 'SelectedName'; $adv=Get-Text 'SelectedAdvice'
        $got[$n]=[pscustomobject]@{Pill=$pill;Panel=$(if($sel -ceq $n){ $adv }else{ '' });Why=(Get-Text 'SelectedAdviceWhy');Meta=(Get-Text 'SelectedMeta');For=(Get-Text 'SelectedPurpose');Lookup=((Get-Text 'SelectedResearch') -replace '\s+',' ');Row=$texts;Details=(Get-Details)}
        if($n -match '^(Microsoft QA Runtime|qasaved|qamaker|QA HP WMI Stopped)'){ Say ('PANEL {0}: "{1}": under the name "{2}"; what for "{3}"; look-up card "{4}"' -f $What,$n,$got[$n].Meta,$got[$n].For,$got[$n].Lookup) }
        Say ('SCREEN {0}: "{1}": in the list "{2}", in the panel "{3}" (panel shows "{4}"), why: {5}; the row: {6}' -f $What,$n,$pill,$adv,$sel,(Get-Text 'SelectedAdviceWhy'),(($texts -join ' / ') -replace '\s+',' ')); Save-Picture (('{0}-{1}' -f $What,$n) -replace '[^A-Za-z0-9.-]+','_')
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
$script:TooSmall=@()
function Get-RunMB([string]$Name){ $m=0.0; foreach($p in @(Get-Process $Name -ErrorAction SilentlyContinue)){ $m+=$p.WorkingSet64/1MB }; return $m }
function Read-Running([string]$What,[string[]]$Names){
    # Q-160: the page "What's running": the row of a program, its explanation, its label and whether it can be closed there
    Invoke-El (Get-El 'Processes'); Start-Sleep 20; $got=@{}
    $any=New-Object Windows.Automation.OrCondition((New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::DataItem)),(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::ListItem)))
    foreach($n in $Names){
        $hit=$null; $texts=@(); $seenRows=@{}; $mb0=Get-RunMB $n; $script:TooSmall=@($script:TooSmall | Where-Object { $_ -and $_ -ne $n })
        for($try=1;$try -le 22 -and -not $hit;$try++){   # the list moves every 2 s, and a signature is read in the background
            foreach($l in @($script:Win.FindAll([Windows.Automation.TreeScope]::Descendants,(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::AutomationIdProperty,'Items'))))){
                if($l.Current.BoundingRectangle.IsEmpty){ continue }
                # Windows only hands out the rows near the visible part, so each try looks at another part of the list: top first, then further down.
                $sp=$null; if($l.TryGetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern,[ref]$sp) -and $sp.Current.VerticallyScrollable){ try{ $sp.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll,[double](10*(($try-1)%11))); Start-Sleep 1 }catch{ Say ('RUNNING: the list could not be scrolled: '+$_.Exception.Message) } }
                foreach($r in @(Find-All $l ([Windows.Automation.TreeScope]::Children) $any 'the list of running programs' $script:Pids)){ $x=@(Get-RowTexts $r); foreach($y in $x){ if($y -match '^(\S+\.exe)'){ $seenRows[$Matches[1]]=$try } }; if(@($x | Where-Object { $_ -match ('^'+[regex]::Escape($n)+'\.exe') }).Count){ $hit=$r; $texts=$x; break } }
                if($hit){ break }
            }
            if($hit -and ($texts -join ' ') -match 'being checked' -and $try -lt 12){ $hit=$null }; if(-not $hit){ Start-Sleep 5 }
        }
        if(-not $hit){ $mb1=Get-RunMB $n; if([math]::Max($mb0,$mb1) -lt 15){ $script:TooSmall+=$n }   # the page leaves out what uses less than 15 MB and hardly any CPU
            Say ('RUNNING {0}: "{1}" was not found in the list; it uses {2:N1} MB before and {3:N1} MB after the search (0 = not running); {4} rows seen: {5}' -f $What,$n,$mb0,$mb1,$seenRows.Count,(@($seenRows.Keys | Sort-Object) -join ', ')); Save-Picture (('running-missing-{0}-{1}' -f $What,$n) -replace '[^A-Za-z0-9.-]+','_'); continue }
        ([Windows.Automation.SelectionItemPattern]$hit.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern)).Select(); Start-Sleep 9
        $e=Get-El 'EndTask'; $sub=Get-Text 'ExplainSub'
        if($sub -notmatch [regex]::Escape($n+'.exe')){ Say ('RUNNING {0}: the panel shows "{1}", not "{2}"' -f $What,$sub,$n); continue }
        $got[$n]=[pscustomobject]@{Label=(Get-Text 'ExplainAdviceLabel');What=(Get-Text 'ExplainWhat');Safe=(Get-Text 'ExplainSafe');Close=$(if($e){ [bool]$e.Current.IsEnabled }else{ $null });Sub=$sub}
        Say ('RUNNING {0}: "{1}": label "{2}", can be closed there: {3}; under the name "{4}"; what: {5}; safe to close: {6}' -f $What,$n,$got[$n].Label,$got[$n].Close,$sub,$got[$n].What,$got[$n].Safe); Save-Picture (('running-{0}-{1}' -f $What,$n) -replace '[^A-Za-z0-9.-]+','_')
    }
    return $got
}
function Test-Running([string]$Id,$Page){
    $x=$Page['qafront']; if($n160 -lt 1){ Note "NOT TESTED $Id`: qafront was not in the list 5.29.0 saved" }
    elseif(-not $x -and @($script:TooSmall) -contains 'qafront'){ Note "NO RESULT $Id`: qafront uses less than 15 MB, and the page leaves such programs out" }
    else{ Result ($Id+'-FRONT') ($x -and $x.Label -eq 'Your call' -and $x.Close -and $x.What -notmatch '(?i)part of Windows') ('a signed program that 5.29.0 saved as "Protected" because it was in front: label "{0}", can be closed there {1}, "{2}"' -f $(if($x){$x.Label}),$(if($x){$x.Close}),$(if($x){$x.What})) }
    $y=$Page['qacontrol']; Result ($Id+'-CONTROL') ($y -and $y.Label -eq 'Your call' -and $y.Close) ('the same kind of program, not saved as "Protected": label "{0}", can be closed there {1}' -f $(if($y){$y.Label}),$(if($y){$y.Close}))
    $w=@($Page.Keys | Where-Object { $Page[$_].What -match '\(optional\)|keep it\)|Part of: made by' -or ($_ -eq 'svchost' -and $Page[$_].What -match 'Used for:') }); Result ($Id+'-PURPOSE') ($Page.Count -and -not $w.Count) ('"What''s running": advice in "what is it", or a "Used for" on svchost: {0}; looked at: {1}' -f ($w -join ', '),(@($Page.Keys) -join ', '))
    $z=$Page['svchost']; Result ($Id+'-WINDOWS') ($z -and $z.Label -eq 'Keep' -and $z.Close -eq $false) ('svchost, a part of Windows: label "{0}", can be closed there {1}' -f $(if($z){$z.Label}),$(if($z){$z.Close}))
}
try{
    $logf=Join-Path $dir 'YUMRAM.log'; Install-Qa $old
    $f=Join-Path $Out 'fine-5.29.0.lst'; $svc=@(); if(Test-Path -LiteralPath $f){ $svc=@([IO.File]::ReadAllLines($f) | Where-Object { $_ }) }
    foreach($s in 'mpssvc','WinDefend','wuauserv','Dnscache','Spooler','BFE','Dhcp','DPS'){ $x=Get-Service $s -ErrorAction SilentlyContinue; if($x -and $x.Status -eq 'Running'){ $svc+=[string]$x.DisplayName } else{ Say ('{0} is not running here' -f $s) } }
    # Q-161, the bad case: a part of Windows that ran when 5.29.0 looked and has stopped since (the print service; nothing here prints)
    $winStop=$null; foreach($s in 'wuauserv','Spooler','DPS'){ $x=Get-Service $s -ErrorAction SilentlyContinue; if($x -and $x.Status -eq 'Running' -and $x.CanStop){ $winStop=$x; break } }
    $stopName=$(if($winStop){ [string]$winStop.DisplayName }else{ '' }); Say ('the part of Windows that is stopped before the update: {0}' -f $(if($stopName){ $stopName }else{ 'none found' }))
    $svc=@($svc | Select-Object -Unique); $start='QA Sean','QA Folder','QA Security','QA Plain','QA Runner','QA Windows','QA Git','QA Signed','QA Own Service','QA HP WMI Service','QA HP WMI Service Two','QA Folder Service','qamaker','qasaved'; $rest='QA Stopped Service','QA HP WMI Stopped','qamakerstop','qasavedstop'; $entry='Microsoft QA Runtime All','Microsoft QA Runtime Mine'; $rest+=$entry; Say ('to look at: {0}; start-up entries: {1}' -f ($svc -join '; '),($start -join '; ')); if(-not $svc.Count){ throw 'no service to look at' }; if(-not $Setup){ throw 'no new setup' }
    Set-Config; Start-Yum; Open-List; Invoke-Identify '5.29.0'; $a=Read-Labels '5.29.0' ($svc+$start+$rest); $sa=$(try{ Read-Startup '5.29.0' }catch{ Say ('READER ERROR, "Startup apps": '+$_.Exception.Message); @{} }); Stop-Yum
    if($stopName){ try{ Stop-Service $winStop.Name -Force -ErrorAction Stop }catch{ Say ('could not stop {0}: {1}' -f $winStop.Name,$_.Exception.Message) }; Start-Sleep 3
        $now=[string](Get-Service $winStop.Name).Status; Say ('{0} ({1}) is now {2}' -f $stopName,$winStop.Name,$now)
        if($now -eq 'Stopped'){ Start-Yum; Open-List; Start-Sleep 20; $after=Read-Labels '5.29.0-after-stop' @($stopName); Stop-Yum; $x=$after[$stopName]
            Say ('MEASURED a stopped part of Windows in 5.29.0, "{0}": {1}' -f $stopName,$(if($x){ 'label "'+$x.Pill+'", what for "'+$x.For+'", the row: '+((@($x.Row) -join ' / ') -replace '\s+',' ') }else{ 'not in the list' }))
        }else{ $stopName='' } }
    if(-not $stopName){ Note 'NOT TESTED: a part of Windows that has stopped; no service could be stopped here' }
    $k=@($a.Keys | Where-Object { $a[$_].Details -match '(?m)^Risk: ' }); Say ('YARDSTICK "Details" in 5.29.0: {0} of {1} boxes show a line "Risk: ..."' -f $k.Count,$a.Count); if(-not $k.Count){ Note 'NOT TESTED: the box "Details"; the reader did not see the line "Risk" in 5.29.0' }
    # What 5.29.0 leaves behind for a signed program that was in front once: "Protected", with the reason it writes when the program
    # isn't running. Written into its list by the test, because nothing on this machine is in front by itself.
    $dbf=Join-Path $dir 'intelligence-db.json'; $db=[IO.File]::ReadAllText($dbf) | ConvertFrom-Json; $n290=0
    foreach($i in @($db.Items)){ if($i.Source -eq 'Process' -and $i.Name -in 'qasaved','qasavedstop'){ $i.Risk='Protected'; $i.Reason='Saved earlier; not running or installed right now.'; if($i.PSObject.Properties['Advice']){ $i.Advice='' }; $i|Add-Member -NotePropertyName ResearchSources -NotePropertyValue @('YUMRAM program guide: QA (signed file)','Valid Authenticode signature') -Force; $n290++ } }
    $n160=0; foreach($i in @($db.Items)){ if($i.Source -eq 'Process' -and $i.Name -eq 'qafront'){ Say ('qafront in the list of 5.29.0: "{0}", category "{1}"; now written as in front: "Protected"' -f $i.Risk,$i.Category); $i.Risk='Protected'; $i.Category='Protected'; $n160++ } }
    [IO.File]::WriteAllText($dbf,($db | ConvertTo-Json -Depth 8),(New-Object Text.UTF8Encoding $true)); Say ('saved as "Protected" in the list of 5.29.0, by the test: {0} programs (2 wanted)' -f $n290); if($n290 -lt 2){ Note 'NOT TESTED: a signed program saved as "Keep"; the entries were not in the list' }
    Stop-Service QaStoppedService,QaNameStopService; Get-Process qamakerstop,qasavedstop -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep 2
    Say ('before the update: {0} {1}, {2} {3}, programs still running: {4}' -f 'QA Stopped Service',(Get-Service QaStoppedService).Status,'QA HP WMI Stopped',(Get-Service QaNameStopService).Status,((Get-Process qamaker,qamakerstop,qasaved,qasavedstop -ErrorAction SilentlyContinue | ForEach-Object { $_.ProcessName }) -join ', '))
    Install-Qa $Setup; Start-Yum; Test-Running 'RUNNING-FIRST' $(try{ Read-Running 'right after the update' @('qafront','qacontrol','svchost') }catch{ Say ('READER ERROR, "What is running": '+$_.Exception.Message); @{} }); $t0=Get-Date; Open-List; for($i=0;$i -lt 48;$i++){ if(@(Get-LogSince $logf $t0 | Where-Object { $_ -match 'Research queue prepared' }).Count){ break }; Start-Sleep 5 }; Start-Sleep 6
    foreach($l in @(Get-LogSince $logf $t0 | Where-Object { $_ -match 'Saved advice' })){ Say ('LOG new version, first visit: {0}' -f $l) }; Say ('LINE first visit: "{0}"' -f (Get-Shown 'KeepRepaired')); Save-Picture 'first-visit'
    $b=Read-Labels 'new-first-visit' ($svc+$start+$rest); Invoke-Identify 'new version'; $c=Read-Labels 'new-identified' ($svc+$start+$rest); Invoke-Again 'new version'; $z=Read-Labels 'new-all-again' ($svc+$start+$rest)
    Test-Running 'RUNNING-LAST' $(try{ Read-Running 'after identifying' @('qafront','qacontrol','svchost') }catch{ Say ('READER ERROR, "What is running": '+$_.Exception.Message); @{} })
    foreach($e in @(@('PAGE-SAVED',$b),@('PAGE-IDENTIFY',$c),@('PAGE-AGAIN',$z))){ foreach($q in @($rest | Where-Object { $entry -notcontains $_ })){ $x=$e[1][$q]; $was=$(if($q -eq 'qasavedstop'){ 'Keep (written by the test)' }else{ [string]$a[$q].Pill }); if($was -notmatch '^Keep'){ Say ('SHOWS NOTHING {0}: 5.29.0 said "{1}" for "{2}", so there was no "Keep" to lose' -f $e[0],$was,$q) }; Result ($e[0]+'-STOPPED') (-not $x -or ($x.Pill -ne 'Keep' -and $x.Panel -ne 'Keep')) ('"{0}" doesn''t run any more: 5.29.0 said "{1}", now {2}' -f $q,$was,$(if($x){ 'it says "'+$x.Pill+'"' }else{ 'it is not in the list' })) } }
    # Q-157 (WORDS-KEEP-LINE-QA-v2 part 2): an entry for all users stays "Keep" and says that nobody checked it; one for this user only doesn't say "Keep"
    $by='By its name and maker, Windows, a device or other programs need this. YUMRAM takes that from Windows'' list of installed programs and hasn''t checked it. Keep it installed if you aren''t sure.'
    foreach($e in @(@('PAGE-SAVED',$b),@('PAGE-IDENTIFY',$c),@('PAGE-AGAIN',$z))){ $x=$e[1][$entry[0]]; $y=$e[1][$entry[1]]
        Result ($e[0]+'-ENTRY-ALL') ($x -and $x.Pill -eq 'Keep' -and $x.Panel -eq 'Keep' -and $x.Why -ceq $by -and @($x.Row) -cnotcontains 'Identified') ('for all users: "{0}", {1}; the row: {2}' -f $(if($x){$x.Pill}),$(if($x){$x.Why}),$(if($x){@($x.Row) -join ' / '}))
        Result ($e[0]+'-ENTRY-MINE') ($y -and $y.Pill -ne 'Keep' -and $y.Panel -ne 'Keep') ('for this user only: "{0}"' -f $(if($y){$y.Pill}else{'not in the list'}))
        Result ($e[0]+'-ENTRY-CARD') ($x -and $x.Lookup -and $x.Lookup -notmatch 'Lookup: Identified|How sure') ('the look-up card for an entry nobody checked: "{0}"' -f $(if($x){$x.Lookup})) }
    # Q-161 and Q-162 (WORDS-PURPOSE-KIND-QA-v1): no guessed "Used for" on a part of Windows, no advice inside "What is it for?", and "Part of Windows" only for a part of Windows
    foreach($e in @(@('PAGE-SAVED',$b),@('PAGE-IDENTIFY',$c),@('PAGE-AGAIN',$z))){ $h=$e[1]; $on=@($svc | Where-Object { $h[$_] })
        $u=@($on | Where-Object { $h[$_].For -match 'Used for:' }); Result ($e[0]+'-PURPOSE-WINDOWS') ($on.Count -and -not $u.Count) ('{0} services of Windows looked at; still with a "Used for": {1}' -f $on.Count,(@($u | ForEach-Object { $_+' = '+$h[$_].For }) -join ' | '))
        $w=@($h.Keys | Where-Object { $h[$_].For -match '\(optional\)|keep it\)|Part of: made by' }); Result ($e[0]+'-PURPOSE-ENDINGS') ($h.Count -and -not $w.Count) ('{0} rows looked at; advice or "Part of: made by" inside "What is it for?": {1}' -f $h.Count,(@($w | ForEach-Object { $_+' = '+$h[$_].For }) -join ' | '))
        if($stopName){ $x=$h[$stopName]
            # corrected 24 Dec: no row's own texts hold the words "Part of Windows" (run 51685950068), so the row judges what the page does show:
            # the label, no guessed "Used for", the reason beside the label, and that the kind in the row is not "App" (the fault of Q-161)
            $nowState=[string](Get-Service $winStop.Name).Status; $asApp=@(@($(if($x){ $x.Row })) | Where-Object { $_ -match '^App\b' }).Count
            if($x -and $nowState -ne 'Stopped'){ Note ('{0}-WINDOWS-STOPPED: "{1}" is {2} again, so this shows nothing' -f $e[0],$stopName,$nowState) }
            elseif($x){ Result ($e[0]+'-WINDOWS-STOPPED') ($x.Pill -eq 'Keep' -and $x.For -notmatch 'Used for:' -and $x.Why -match '^Part of Windows' -and -not $asApp) ('a part of Windows that has stopped, "{0}": label "{1}", reason "{2}", what for "{3}", the row: {4}' -f $stopName,$x.Pill,$x.Why,$x.For,((@($x.Row) -join ' / ') -replace '\s+',' ')) }
            else{ Say ('SHOWS NOTHING {0}-WINDOWS-STOPPED: "{1}" is not in the list' -f $e[0],$stopName) } }
        $x=$h[$entry[0]]; Result ($e[0]+'-KIND') ($x -and @($x.Row) -ccontains 'Installed program' -and @($x.Row) -cnotcontains 'Part of Windows') ('an installed program nobody checked, the row: {0}' -f $(if($x){@($x.Row) -join ' / '}))
        Say ('KIND {0}: rows that say "Part of Windows": {1}; "Security": {2}; "Hardware": {3}' -f $e[0],(@($h.Keys | Where-Object { @($h[$_].Row) -ccontains 'Part of Windows' }) -join ', '),(@($h.Keys | Where-Object { @($h[$_].Row) -ccontains 'Security' }) -join ', '),(@($h.Keys | Where-Object { @($h[$_].Row) -ccontains 'Hardware' }) -join ', ')) }
    # Q-165 (WORDS-GUIDE-OPTIONAL-QA-v1, parts 2 and 3): no "Risk" line and no "optional" in the box "Details"
    foreach($e in @(@('PAGE-SAVED',$b),@('PAGE-IDENTIFY',$c),@('PAGE-AGAIN',$z))){ $h=$e[1]; $on=@($h.Keys | Where-Object { $h[$_].Details }); $w=@($on | Where-Object { $h[$_].Details -match '(?m)^Risk: |Safe to Manage|Known optional' })
        Result ($e[0]+'-DETAILS') ($on.Count -and -not $w.Count) ('{0} of {1} boxes "Details" read; with "Risk", "Safe to Manage" or "Known optional": {2}' -f $on.Count,$h.Count,($w -join ', ')) }
    # Q-161 on "Startup apps"
    $sb=$(try{ Read-Startup 'new' }catch{ Say ('READER ERROR, "Startup apps": '+$_.Exception.Message); @{} })
    $oldW=@($sa.Keys | Where-Object { $_ -match 'notepad\.exe \|.*Used for:' }); $newW=@($sb.Keys | Where-Object { $_ -match 'notepad\.exe \|' }); $newC=@($sb.Keys | Where-Object { $_ -match 'cmd\.exe \|.*Used for: printers' })
    if(-not $oldW.Count -or -not $newW.Count){ Note ('NOT TESTED: "Used for" on "Startup apps"; 5.29.0 showed it on notepad.exe {0} times, the new version listed notepad.exe {1} times' -f $oldW.Count,$newW.Count) }
    else{ Result 'STARTUP-WINDOWS' (-not @($newW | Where-Object { $_ -match 'Used for:' }).Count) ('a part of Windows (notepad.exe) on "Startup apps": 5.29.0 guessed a use, now: {0}' -f ($newW -join ' || ')); Result 'STARTUP-RUNNER' ($newC.Count -gt 0) ('cmd.exe that only starts another program is no part of Windows, so its use stays: {0}' -f ($newC -join ' || ')) }
    foreach($n in $svc+$start+$rest){ Say ('MEASURED "{0}": 5.29.0 "{1}"; new version: first visit "{2}", identified "{3}", all looked up again "{4}"' -f $n,$a[$n].Pill,$b[$n].Pill,$c[$n].Pill,$z[$n].Pill) }
    foreach($e in @(@('PAGE-SAVED',$b,'right after the update'),@('PAGE-IDENTIFY',$c,'after identifying'),@('PAGE-AGAIN',$z,'after "Identify all again"'))){ $h=$e[1]; $gone=@($svc | Where-Object { -not $h[$_] }); if($gone.Count){ Say ('NO RESULT {0}: not in the list, so not looked at (the list shows only services that run): {1}; running now: {2}' -f $e[0],($gone -join '; '),(@($gone | Where-Object { (Get-Service -DisplayName $_ -ErrorAction SilentlyContinue).Status -eq 'Running' }) -join '; ')) }; $no=@($svc | Where-Object { $h[$_] -and ( $h[$_].Pill -ne 'Keep' -or $h[$_].Panel -ne 'Keep') }); Result $e[0] (-not $no.Count -and $svc.Count -gt $gone.Count) ('{0}: all {1} services that are in the list say "Keep", in the list and in the panel; not: {2}' -f $e[2],($svc.Count-$gone.Count),($no -join '; '))
        $own=@($start | Where-Object { $_ -ne 'QA Windows' -and (-not $h[$_] -or $h[$_].Pill -eq 'Keep' -or $h[$_].Panel -eq 'Keep') }); Result ($e[0]+'-OWN-WORD') (-not $own.Count -and $h['QA Windows'].Pill -eq 'Keep') ('{0}: nothing says "Keep" by its own word; says it anyway or was not found: {1}; a program of Windows says "{2}"' -f $e[2],($own -join '; '),$h['QA Windows'].Pill)
        $un=@('QA Sean','QA Folder','QA Security','QA Plain','QA Runner' | Where-Object { -not $h[$_] -or $h[$_].Pill -ne 'Careful' -or $h[$_].Panel -ne 'Careful' }); Result ($e[0]+'-UNKNOWN') (-not $un.Count) ('{0}: a start-up entry that is not identified says "Careful"; not: {1}' -f $e[2],($un -join '; ')) }
}catch{ Result 'RUN' $false ('error: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); try{ Save-Picture 'error' }catch{} }
Stop-Yum; Finish
