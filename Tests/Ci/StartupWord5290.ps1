#requires -Version 5.1
# QA, 23 Dec 2026 (line 145, Q-145): what does the page "Startup apps" of the published 5.29.0 say about a start-up entry whose maker's name
# only happens to contain a word from YUMRAM's list, and does the Health check count it as "safe to turn off"?
# The entries are made up: small programs that do nothing. No real security product is installed.
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. Needs GuardStatus5290.ps1 and SecurityPage5293.ps1 next to it.
param([Parameter(Mandatory=$true)][string]$Out,[string]$Tag='v5.29.0')
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='StartupWord'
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
# name of the entry, maker written into the file, what the code of 5.29.0 should make of it
$cases=@(@('QA Shield One','QA Operations GmbH','Turn off (recommended)','"opera" inside "Operations"'),@('QA Shield Two','IObit','Turn off (recommended)','the maker''s name is on the list'),@('QA Shield Three','QA Guard Works','Your call','no word from the list'))
try{
    $v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
    $p1=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $p1 --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $file=Join-Path $p1 $n; if((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $sha){ throw 'not the published file' }
    $dir=Join-Path $env:LOCALAPPDATA 'QaStartup\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'
    $p=Start-Process -FilePath $file -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
    if($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw ('setup exit {0}' -f $p.ExitCode) }
    Say ('installed: YUMRAM {0}, the published setup' -f ([IO.File]::ReadAllText((Join-Path $dir 'VERSION'))).Trim())
    $k='HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; if(-not (Test-Path $k)){ New-Item $k -Force | Out-Null }; New-Item -ItemType Directory 'C:\Program Files\QaStart' -Force | Out-Null; $i=0
    foreach($c in $cases){ $i++; $f="C:\Program Files\QaStart\qashield$i.exe"
        Add-Type -TypeDefinition ('using System.Reflection;[assembly:AssemblyCompany("{0}")][assembly:AssemblyTitle("{1}")]public class QaS{2}{{public static void Main(){{}}}}' -f $c[1],$c[0],$i) -OutputAssembly $f -OutputType ConsoleApplication
        New-ItemProperty -Path $k -Name $c[0] -Value ('"'+$f+'"') -PropertyType String -Force | Out-Null; Say ('entry: "{0}", maker in its file "{1}" ({2})' -f $c[0],(Get-Item $f).VersionInfo.CompanyName,$c[3]) }
    Set-Config; Start-Yum
    Invoke-El (Get-El 'Startup'); Start-Sleep 20
    $any=New-Object Windows.Automation.OrCondition((New-Object Windows.Automation.PropertyCondition($W::ControlTypeProperty,[Windows.Automation.ControlType]::DataItem)),(New-Object Windows.Automation.PropertyCondition($W::ControlTypeProperty,[Windows.Automation.ControlType]::ListItem)))
    $list=Get-Shown 'Items'; if(-not $list){ throw 'the list of Startup apps was not found' }
    foreach($c in $cases){
        $hit=$null; $x=@(); foreach($r in @(Find-All $list ([Windows.Automation.TreeScope]::Children) $any 'the list' $script:Pids)){ $x=@(Get-RowTexts $r); if($x -ccontains $c[0]){ $hit=$r; break } }
        if(-not $hit){ Result 'ENTRY' $false ('"{0}" is not in the list' -f $c[0]); continue }
        ([Windows.Automation.SelectionItemPattern]$hit.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern)).Select(); Start-Sleep 2
        $pill=@($x | Where-Object { $_ -match '^(Turn off|Keep on|Your call)' })[0]; $adv=Get-ShownText 'ExplainAdvice'; Save-Picture ($c[0] -replace ' ','_')
        Say ('SCREEN "{0}" by "{1}": in the list "{2}", in the panel (shows "{3}"): {4}' -f $c[0],$c[1],$pill,(Get-ShownText 'ExplainTitle'),($adv -replace '\s+',' '))
        Result 'AS-READ' ($pill -eq $c[2] -and $adv -match $(if($c[2] -like 'Turn off*'){'Safe to turn off'}else{'Probably safe to turn off'})) ('5.29.0 does what the code says for "{0}" ({1}). A pass here means the mistake is there' -f $c[0],$c[3])
    }
    Say ('SCREEN top of the page: "Safe to turn off" counts {0}' -f (Get-ShownText 'SumSuggest'))
    Invoke-El (Get-El 'Health'); Start-Sleep 5; $b=Get-Shown 'Reload'; if(-not $b){ throw 'no button Run health check' }; if($b.Current.IsEnabled){ Invoke-El $b }
    $t=Get-Date; $line=@(); while(((Get-Date)-$t).TotalMinutes -lt 5 -and -not $line.Count){ Start-Sleep 5; $line=@($script:Win.FindAll($D,(New-Object Windows.Automation.PropertyCondition($W::ClassNameProperty,'TextBlock'))) | ForEach-Object { [string]$_.Current.Name } | Where-Object { $_ -match 'startup apps? safe to turn off' } | Select-Object -Unique) }
    Start-Sleep 3; Save-Picture 'Health'; $near=@($script:Win.FindAll($D,(New-Object Windows.Automation.PropertyCondition($W::ClassNameProperty,'TextBlock'))) | ForEach-Object { [string]$_.Current.Name } | Where-Object { $_ -match 'QA Shield|nothing needs them then' } | Select-Object -Unique)
    Say ('SCREEN Health check: {0}; next to it: {1}' -f ($line -join ' / '),($near -join ' / '))
    Result 'HEALTH' ($line.Count -gt 0 -and ($near -join ' ') -match 'QA Shield') 'the Health check of 5.29.0 names a made-up entry as safe to turn off. A pass here means the mistake is there'
}catch{ Result 'RUN' $false ('error: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); try{ Save-Picture 'error' }catch{} }
Stop-Yum; Finish
