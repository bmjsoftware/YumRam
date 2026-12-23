#requires -Version 5.1
# QA, 23 Dec 2026 (Q-161): which "Used for" does the published 5.29.0 show for parts of Windows, on the page?
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. It only looks; nothing is turned off.
param([Parameter(Mandatory=$true)][string]$Out,[string]$Tag='v5.29.0')
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='Purpose'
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
# a wrong "Used for" for each: found by QA by running the text function alone
$wrong=@{Dnscache='fingerprint|face sign-in';Dhcp='fingerprint|face sign-in';RpcSs='web browsing';Winmgmt='web browsing';PlugPlay='web browsing';LanmanWorkstation='web browsing';DPS='\(optional\)'}
try{
    $logf=Join-Path $dir 'YUMRAM.log'; Install-Qa $old
    $names=@{}; foreach($k in $wrong.Keys){ $s=Get-Service $k -ErrorAction SilentlyContinue; if($s -and $s.Status -eq 'Running'){ $names[[string]$s.DisplayName]=$k }else{ Say ('{0} is not running here' -f $k) } }; if(-not $names.Count){ throw 'none of the services runs here' }
    Set-Config; Start-Yum; Open-List; Invoke-Identify $v; $a=Read-Labels $v @($names.Keys); $bad=0; $seen=0
    foreach($m in @($names.Keys | Sort-Object)){ $x=$a[$m]; if(-not $x -or -not $x.For){ Say ('NO RESULT "{0}": no text read' -f $m); continue }; $seen++; $w=($x.For -match $wrong[$names[$m]]); if($w){ $bad++ }; Say ('PURPOSE {0}, {1}: "{2}": label "{3}"; what is it for: {4}' -f $v,$(if($w){'WRONG'}else{'not wrong'}),$m,$x.Panel,$x.For) }
    Result 'PURPOSE-PAGE' ($seen -gt 0 -and $bad -eq 0) ('"What''s on my PC", {0}: {1} of {2} parts of Windows with a "Used for" that isn''t true' -f $v,$bad,$seen)
    $r=Read-Running $v @('svchost','dwm','explorer'); $rb=@($r.Keys | Where-Object { $r[$_].What -match 'web browsing' }); Result 'PURPOSE-RUNNING' ($r.Count -gt 0 -and -not $rb.Count) ('"What''s running", {0}: said to be for web browsing: {1}; looked at: {2}' -f $v,($rb -join ', '),(@($r.Keys) -join ', '))
}catch{ Result 'RUN' $false ('error: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); try{ Save-Picture 'error' }catch{} }
Stop-Yum; Finish
