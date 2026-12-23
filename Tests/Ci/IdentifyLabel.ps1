#requires -Version 5.1
# QA, 23 Dec 2026 (D-046 addendum 2): 1 the direction of every changed answer (IdentifyDirection.ps1), 2 the changed label ON THE PAGE:
#   the published 5.29.0, "Identify programs", the label of up to six programs; then the setup of 5.29.3 over it, the same programs again.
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
foreach($t in @(Import-From 'GuardStatus5290.ps1' @('Say','Result','Invoke-Native','Get-YumProcs','Get-WindowAnswer','Find-All','Move-Pointer','Move-PointerToTaskbar','Find-SecurityButton') -Types)){ . ([scriptblock]::Create($t)) }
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
function Invoke-Direction([string]$Mode){ powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'IdentifyDirection.ps1') -Out $Out -Root $dir -Mode $Mode | Out-Host; Result "DIRECTION-$Mode" ($LASTEXITCODE -eq 0) ('exit {0}' -f $LASTEXITCODE) }
function Get-Text([string]$Id){ try{ $e=Get-El $Id; if($e){ return ([string]$e.Current.Name).Trim() } }catch{}; return '' }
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
        foreach($r in @(Find-All $list ([Windows.Automation.TreeScope]::Children) $any 'the list' $script:Pids)){ $x=@(Get-RowTexts $r); if($x -ccontains $n -and ($x -join ' ') -match 'Program'){ $hit=$r; $texts=$x; break } }
        if(-not $hit){ Say ('SCREEN {0}: "{1}" is not in the list' -f $What,$n); continue }
        ([Windows.Automation.SelectionItemPattern]$hit.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern)).Select(); Start-Sleep 2
        $pill=@($texts | Where-Object { $_ -in 'Turn off is fine','Your call','Careful','Keep' })[0]; $sel=Get-Text 'SelectedName'; $adv=Get-Text 'SelectedAdvice'
        $got[$n]=[pscustomobject]@{Pill=$pill;Panel=$(if($sel -ceq $n){ $adv }else{ '' })}
        Say ('SCREEN {0}: "{1}": in the list "{2}", in the panel "{3}" (panel shows "{4}"), why: {5}' -f $What,$n,$pill,$adv,$sel,(Get-Text 'SelectedAdviceWhy')); Save-Picture (('{0}-{1}' -f $What,$n) -replace '[^A-Za-z0-9.-]+','_')
    }
    $box=Get-El 'Search'; ([Windows.Automation.ValuePattern]$box.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)).SetValue(''); return $got
}
function Open-List{ Invoke-El (Get-El 'Intelligence'); Start-Sleep 8; if(-not (Get-El 'Refresh')){ throw 'no button Identify programs' } }

try{
    Install-Qa $old; Invoke-Direction 'Both'
    $pf=Join-Path $Out 'pick.lst'; $names=@(); if(Test-Path $pf){ $names=@([IO.File]::ReadAllLines($pf) | Where-Object { $_ }) }; if(-not $names.Count){ throw 'no program to look at' }
    # ---- the page of 5.29.0
    Set-Config; Start-Yum; Open-List; Invoke-El (Get-El 'Refresh'); if(-not (Wait-Identify '5.29.0')){ throw 'identifying did not finish in 5.29.0' }
    $a=Read-Labels '5.29.0' $names; Stop-Yum
    # ---- 5.29.3 over it, settings and saved answers kept, as in an update
    Install-Qa $Setup; Invoke-Direction 'New'
    Start-Yum; Open-List; $s0=Read-Labels '5.29.3-before' $names; Invoke-El (Get-El 'Refresh'); if(-not (Wait-Identify '5.29.3')){ throw 'identifying did not finish in 5.29.3' }
    $b=Read-Labels '5.29.3-identify' $names
    Invoke-El (Get-El 'RefreshView'); Start-Sleep 3; $ok=$null
    foreach($q in @(Get-YumProcs $dir)){ foreach($w in [Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Descendants,(New-Object Windows.Automation.AndCondition((New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ProcessIdProperty,[int]$q.ProcessId)),(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::NameProperty,'OK')))))){ $ok=$w } }
    if($ok){ Invoke-El $ok; if(-not (Wait-Identify '5.29.3 all again')){ throw 'identifying all again did not finish' }; $z=Read-Labels '5.29.3-all-again' $names }else{ Note 'the question of "Identify all again" was not found'; $z=@{} }
    $seen=0; foreach($n in $names){ if($a[$n] -and $z[$n] -and $a[$n].Pill -eq 'Turn off is fine' -and $z[$n].Pill -eq 'Your call' -and $a[$n].Panel -eq 'Turn off is fine' -and $z[$n].Panel -eq 'Your call'){ $seen++ } }
    Result 'LABEL' ($seen -gt 0) ('{0} of {1} programs: "Turn off is fine" on the page of 5.29.0, "Your call" on the page of 5.29.3, in the list and in the panel' -f $seen,$names.Count)
}catch{ Result 'RUN' $false ('error: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); try{ Save-Picture 'error' }catch{} }
Stop-Yum; Finish
