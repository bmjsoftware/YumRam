#requires -Version 5.1
# QA, 23 Dec 2026: line 145 of group A: does "Startup apps" or the Health check still call virus protection safe to turn off? Seen on the page. The published 5.29.0 is the control.
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. Every entry and every program is made up; nothing is switched off.
param([Parameter(Mandatory=$true)][string]$Out,[string]$Setup=$env:SETUP,[string]$Tag='v5.29.0')
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part="PagesE"
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0; $script:Notes=0
function Import-From([string]$File,[string[]]$Names,[switch]$Types){
    $f=Join-Path $PSScriptRoot $File; $tk=$null; $er=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($f,[ref]$tk,[ref]$er); if($er.Count){ throw "$File does not parse" }
    $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
    foreach($n in $Names){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n in $File" }; $x.Extent.Text }
    if($Types){ foreach($l in [IO.File]::ReadAllLines($f)){ if($l -match '^Add-Type '){ $l } } }
}
foreach($t in @(Import-From 'GuardStatus5290.ps1' @('Say','Result','Invoke-Native','Read-LogShared','Get-LogSince','Get-YumProcs','Get-WindowAnswer','Find-All','Move-Pointer','Move-PointerToTaskbar','Find-SecurityButton') -Types)){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SecurityPage5293.ps1' @('Note','Finish','Set-Config','Stop-Yum','Start-Yum','Invoke-El'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'IdentifyServices.ps1' @('Get-El','Install-Qa','Get-RowTexts'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'PagesA.ps1' @('New-Cond','Save-Screen','Select-Row','Get-Scroll','Find-Box','Wait-Box','Get-BoxText','Push-Box','Assert-Fix'))){ . ([scriptblock]::Create($t)) }
Add-Type -AssemblyName System.Drawing,System.Windows.Forms,UIAutomationClient,UIAutomationTypes
$pics=Join-Path $Out "pictures"; New-Item -ItemType Directory -Path $pics -Force | Out-Null
$AE=[Windows.Automation.AutomationElement]; $TS=[Windows.Automation.TreeScope]; $CT=[Windows.Automation.ControlType]
$os=Get-CimInstance Win32_OperatingSystem; Say ('Machine: {0} build {1}, {2}; app {3}; part {4}' -f $os.Caption,$os.BuildNumber,$env:PROCESSOR_ARCHITECTURE,$env:APP_COMMIT,$Part)
$old=''
if($true){
    $v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
    $d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $old=Join-Path $d $n; if((Get-FileHash -LiteralPath $old -Algorithm SHA256).Hash -ne $sha){ throw 'not the published file' }
}
$dir=Join-Path $env:LOCALAPPDATA 'QaPagesE\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'
# Several pages use the same names; only the one that is on the screen counts.
function Get-Vis([string]$Id){ foreach($e in @($script:Win.FindAll($TS::Descendants,(New-Cond $AE::AutomationIdProperty $Id)))){ try{ if(-not $e.Current.BoundingRectangle.IsEmpty){ return $e } }catch{} }; return $null }
function Get-VisText([string]$Id){ try{ $e=Get-Vis $Id; if($e){ return ([string]$e.Current.Name -replace '\s+',' ').Trim() } }catch{}; return '' }
function Wait-Enabled([string]$Id,[int]$Seconds){ $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.Elapsed.TotalSeconds -lt $Seconds){ $b=Get-Vis $Id; if($b -and $b.Current.IsEnabled){ return $b }; Start-Sleep 1 }; throw "the button $Id was not ready within $Seconds s" }
# ---- 145: four made-up start-up entries with the names of virus protection. Two are copies of signed programs, two are unsigned and only hold a maker's name.
$pd='C:\Qa\prot'; New-Item -ItemType Directory -Path $pd -Force | Out-Null; $run='HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
if(-not (Test-Path $run)){ New-Item $run -Force | Out-Null }   # a fresh Server 2025 has no such key
$signed=@(foreach($f in 'C:\Program Files\nodejs\node.exe','C:\Program Files\Git\cmd\git.exe','C:\Program Files\GitHub CLI\gh.exe','C:\Program Files\Docker\docker.exe'){ if((Test-Path -LiteralPath $f) -and (Get-AuthenticodeSignature -LiteralPath $f).Status -eq 'Valid'){ $f } })
if($signed.Count -lt 2){ throw ('fewer than two signed programs to copy: {0}' -f ($signed -join ', ')) }
$made=@(
    [pscustomobject]@{Entry='IObit Malware Fighter';File='qaprot1.exe';From=$signed[0];Maker='';Label='Your call';Text='By its name, this is a program you can also open yourself. Turn it off only if you know it'},
    [pscustomobject]@{Entry='Avira Operations';File='qaprot2.exe';From=$signed[1];Maker='';Label='Your call';Text='By its name, this is a program you can also open yourself. Turn it off only if you know it'},
    [pscustomobject]@{Entry='Avira';File='qaprot3.exe';From='';Maker='Avira Operations GmbH';Label='Careful';Text="YUMRAM couldn't check who made this"},
    [pscustomobject]@{Entry='Malwarebytes';File='qaprot4.exe';From='';Maker='Malwarebytes Inc.';Label='Careful';Text="YUMRAM couldn't check who made this"})
$i=0; foreach($m in $made){ $i++; $f=Join-Path $pd $m.File
    if($m.From){ Copy-Item -LiteralPath $m.From -Destination $f -Force }else{ Add-Type -TypeDefinition ('[assembly:System.Reflection.AssemblyCompany("{0}")][assembly:System.Reflection.AssemblyTitle("{1} (made up by QA)")]public class QaProt{2}{{public static void Main(){{}}}}' -f $m.Maker,$m.Entry,$i) -OutputAssembly $f -OutputType WindowsApplication }
    New-ItemProperty -Path $run -Name $m.Entry -Value ('"{0}" --version' -f $f) -PropertyType String -Force | Out-Null
    $vi=[Diagnostics.FileVersionInfo]::GetVersionInfo($f); Say ('made: entry "{0}", {1}: maker "{2}", signature {3}' -f $m.Entry,$m.File,$vi.CompanyName,(Get-AuthenticodeSignature -LiteralPath $f).Status) }
$bad='(?i)safe to turn off|turn off \(recommended\)|nothing needs them|only saves you a click'
function Get-Rows([scriptblock]$Do){ foreach($at in 0,25,50,75,100){ $l=Get-Vis 'Items'; if(-not $l){ throw 'no list on the page' }; $sp=Get-Scroll $l; if($sp){ $sp.SetScrollPercent(-1,$at); Start-Sleep 1 }elseif($at){ break }; foreach($r in @($l.FindAll($TS::Children,[Windows.Automation.Condition]::TrueCondition))){ & $Do $r } } }
function Get-PageTexts{ return @(foreach($e in @($script:Win.FindAll($TS::Descendants,(New-Cond $AE::ControlTypeProperty $CT::Text)))){ try{ if(-not $e.Current.BoundingRectangle.IsEmpty){ ([string]$e.Current.Name -replace '\s+',' ').Trim() } }catch{} }) }
function Test-Startup([string]$Ver){
    Invoke-El (Get-El 'Startup'); Start-Sleep 30; $got=@{}; $script:PageBad=@{}
    foreach($round in 1,2){ Get-Rows { param($r)
        $x=''; try{ $x=(@(Get-RowTexts $r) -join ' / '); Select-Row $r }catch{ return }; Start-Sleep 5; $p=Get-VisText 'ExplainPath'; $file=$(if($p -match '(qaprot\d\.exe)'){ $Matches[1] }else{ '' })
        foreach($t in @(Get-PageTexts)){ if($t -match $bad){ $script:PageBad[$t]=1 } }
        if(-not $file -or $got.ContainsKey($file)){ return }; $tg=Get-Vis 'Toggle'
        $got[$file]=[pscustomobject]@{Row=$x;Advice=(Get-VisText 'ExplainAdvice');Effect=(Get-VisText 'ExplainEffect');Switch=$(if($tg){ '{0} ({1})' -f $tg.Current.Name,$(if($tg.Current.IsEnabled){'on'}else{'off'}) }else{ 'none' })}; Save-Screen "startup-$Ver-$file"
    }; if($got.Count -eq $made.Count){ break } }
    foreach($m in $made){ $y=$got[$m.File]; $id='PROT-145-'+($m.Entry -replace '\W','')
        if(-not $y){ if($Ver -eq '5.29.0'){ Note "$id 5.29.0: the entry was not found on the page" }else{ Result $id $false 'the entry was not found on the page' }; continue }
        $wrong=(($y.Row+' '+$y.Advice+' '+$y.Effect) -match $bad)
        Assert-Fix $Ver $id $(if($Ver -eq '5.29.0'){ -not $wrong }else{ -not $wrong -and $y.Row -match [regex]::Escape($m.Label) -and $y.Advice -match [regex]::Escape($m.Text) }) ('"{0}": the row "{1}"; advice "{2}"; what turning it off does "{3}"; its switch: {4}' -f $m.Entry,$y.Row,$y.Advice,$y.Effect,$y.Switch) }
    Assert-Fix $Ver 'PROT-145-page' (-not $script:PageBad.Count) ('texts on the page that call something safe to turn off or recommended: {0}' -f (@($script:PageBad.Keys) -join ' || '))
    Invoke-El (Get-El 'Health'); for($i=0;$i -lt 120 -and (Get-VisText 'Score') -notmatch '^\d+$';$i++){ Start-Sleep 3 }; Start-Sleep 5; $h=@{}; Get-Rows { param($r) try{ $h[(@(Get-RowTexts $r) -join ' | ')]=1 }catch{} }; Save-Screen "health-$Ver"
    $s=@($h.Keys | Where-Object { $_ -match '(?i)startup app|apps? starts? with Windows|Startup is lean' }); if(-not $s.Count){ throw 'the Health check has no line about startup apps' }
    Assert-Fix $Ver 'PROT-145-health' (($s -join ' ') -notmatch $bad -and ($Ver -eq '5.29.0' -or ($s -join ' ') -match '\d+ apps start with Windows')) ('the Health check says: {0}' -f ($s -join ' || '))
}
foreach($r in @(@('5.29.0',$old),@('new',$Setup))){
    $ver=$r[0]
    try{ Stop-Yum; Install-Qa $r[1]; Set-Config @{ClamAutoUpdate=$false}; Start-Yum; Test-Startup $ver }catch{ $m=('error: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); Save-Screen "startup-$ver-error"; if($ver -eq '5.29.0'){ Note "STARTUP $ver $m" }else{ Result 'STARTUP' $false $m } }
}
Say ('pictures: {0}, not looked at yet' -f @(Get-ChildItem $pics).Count); Stop-Yum; Finish
