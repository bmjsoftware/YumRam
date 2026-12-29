#requires -Version 5.1
# QA, 29 Dec 2026: what does the published 5.29.2 say when its settings file can't be written while "Apply" is pressed?
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. No app code is built or changed.
#   C1  control: "Check GitHub for a new YUMRAM" taken off, "Apply": the page says it is saved, and it is in the file
#   C2  control: after a restart of YUMRAM the box is still off
#   C3  control: put on again, "Apply": in the file
#   A1  answer: taken off while another program has the file open: what does the page say?
#   A2  answer: what is in the file?
#   A3  answer: the file is free again, YUMRAM stays open for 90 seconds: is it saved by itself?
#       Only for this box: it is the one that turns the update check off. With the check on, 5.29.2 saves all settings after each check (every
#       15 to 20 minutes), and any other save does it too. A3 does not count when an update check ended between A1 and A3.
#   A4  answer: "Apply" once more: is it saved now?
#   B1  answer: put on, saved; taken off while the file is open; YUMRAM closed and started again: how is the box?
#   D1  answer: the box is off and saved; YUMRAM is started while another program reads the file and lets nobody else open it, only until
#       YUMRAM has noticed that it can't read it: are the settings still the person's, in the file and on the page, and what does YUMRAM say?
# Answers are not passes: they say what happens. They count only when C1 to C3 are right.
# LIMITS: a test machine, not a home PC. The other program is this test: it opens the file to read it and lets nobody replace it.
param([Parameter(Mandatory=$true)][string]$Out,[string]$Tag='v5.29.2')
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='SettingsKept'
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0; $script:Notes=0; $script:Pids=@(); $script:Hold=$null
function Import-From([string]$File,[string[]]$Names,[switch]$Types){
    $f=Join-Path $PSScriptRoot $File; $tk=$null; $er=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($f,[ref]$tk,[ref]$er); if($er.Count){ throw "$File does not parse" }
    $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
    foreach($n in $Names){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n in $File" }; $x.Extent.Text }
    if($Types){ foreach($l in [IO.File]::ReadAllLines($f)){ if($l -match '^Add-Type '){ $l } } }
}
foreach($t in @(Import-From 'GuardStatus5290.ps1' @('Say','Result','Invoke-Native','Read-LogShared','Get-WindowAnswer','Find-All','Move-Pointer','Move-PointerToTaskbar','Find-SecurityButton') -Types)){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SecurityPage5293.ps1' @('Note','Finish','Set-Config','Stop-Yum','Start-Yum','Invoke-El'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'IdentifyServices.ps1' @('Get-El','Install-Qa','Get-Text'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'PagesA.ps1' @('New-Cond','Save-Screen','Select-Row'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SettingsSteps5290.ps1' @('Get-YumProcs','Get-LogLines','Open-General'))){ . ([scriptblock]::Create($t)) }
Add-Type -AssemblyName System.Drawing,System.Windows.Forms,UIAutomationClient,UIAutomationTypes
$pics=Join-Path $Out 'pictures'; New-Item -ItemType Directory -Path $pics -Force | Out-Null
$AE=[Windows.Automation.AutomationElement]; $TS=[Windows.Automation.TreeScope]; $CT=[Windows.Automation.ControlType]
$dir=Join-Path $env:LOCALAPPDATA 'Programs\YUMRAM'; $copy='BMJ Software\YUMRAM NoPrompt'; $cfg=Join-Path $dir 'config.json'; $box='UpdateCheckEnabled'
function Get-Saved{
    $fs=New-Object IO.FileStream($cfg,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]'ReadWrite, Delete')); try{ $c=(New-Object IO.StreamReader($fs)).ReadToEnd() | ConvertFrom-Json }finally{ $fs.Dispose() }
    if($null -eq $c.PSObject.Properties[$box]){ return '(not there)' }; return $(if([bool]$c.$box){ 'on' }else{ 'off' })
}
function Get-Toggle{ $b=Get-El $box; if(-not $b){ throw 'no box for the update check' }; return [Windows.Automation.TogglePattern]$b.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern) }
function Get-Box{ return $(if([string](Get-Toggle).Current.ToggleState -eq 'On'){ 'on' }else{ 'off' }) }
function Set-Box([string]$Want){ if((Get-Box) -ne $Want){ (Get-Toggle).Toggle(); Start-Sleep 2 }; if((Get-Box) -ne $Want){ throw "the box is not $Want" } }
# Presses "Apply" and reads what the page says, for 12 seconds.
function Push-Apply{
    $b=Get-El 'Apply'; if(-not $b -or [string]$b.Current.Name -cne 'Apply'){ throw 'no button "Apply"' }
    Invoke-El $b; $seen=@(); for($i=0;$i -lt 6;$i++){ Start-Sleep 2; $t=Get-Text 'Validation'; if($t -and $seen -cnotcontains $t){ $seen+=$t } }; return ($seen -join ' | ')
}
function Block-File{ $script:Hold=New-Object IO.FileStream($cfg,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite); Say 'the settings file is open in another program now' }
function Free-File{ if($null -ne $script:Hold){ $script:Hold.Dispose(); $script:Hold=$null; Say 'the settings file is free again' } }
# Holds the file for itself until YUMRAM writes its note that the settings could not be read (2 minutes at most).
function Start-ShortLock{
    $note=Join-Path $dir 'config-reset-notice.txt'; if([IO.File]::Exists($note)){ [IO.File]::Delete($note) }
    $script:Short=[PowerShell]::Create(); [void]$script:Short.AddScript({ param($f,$n) $h=New-Object IO.FileStream($f,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::None); $w=[Diagnostics.Stopwatch]::StartNew(); $seen=$false; try{ while($w.Elapsed.TotalSeconds -lt 120){ if([IO.File]::Exists($n)){ $seen=$true; break }; [Threading.Thread]::Sleep(5) } }finally{ $h.Dispose() }; $at=$w.Elapsed.TotalSeconds; $text=''; if($seen){ [Threading.Thread]::Sleep(50); try{ $text=[IO.File]::ReadAllText($n) }catch{} }; '{0} after {1:N1} s; its note: "{2}"' -f $(if($seen){ 'freed when YUMRAM had noticed' }else{ 'YUMRAM noticed nothing' }),$at,$text }).AddArgument($cfg).AddArgument($note)
    $script:ShortRun=$script:Short.BeginInvoke(); Start-Sleep 1; try{ [IO.File]::ReadAllText($cfg) | Out-Null; throw 'NO RESULT for D1: the file is not held' }catch [IO.IOException]{ Say 'the settings file is held by another program now' }
}
function Answer([string]$Id,[string]$Text){ Say ('ANSWER {0}: {1}' -f $Id,$Text) }
function Show-SaveLog([int]$From){ $n=@(Get-LogLines | Select-Object -Skip $From | Where-Object { $_ -match 'Config save failed|Settings apply failed' }); Say ('log: {0} line(s) about a failed save{1}' -f $n.Count,$(if($n.Count){ ', the first: '+(([string]$n[0]) -replace '[A-Za-z]:\\[^''"]+','<path>') }else{ '' })) }
try{
    $os=Get-CimInstance Win32_OperatingSystem; Say ('Machine: {0} build {1}; published {2}' -f $os.Caption,$os.BuildNumber,$Tag)
    $v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
    $d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $file=Join-Path $d $n; if((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $sha){ throw 'not the published file' }
    Say ('DOWNLOADS: 1 installer of {0} by this job' -f $v)
    Install-Qa $file; Set-Config @{UpdateCheckEnabled=$true;Logging=$true}; Start-Yum; Open-General; Say ('at first: box {0}, file {1}' -f (Get-Box),(Get-Saved))
    if((Get-Box) -ne 'on'){ throw 'NO RESULT: the box was not on at first' }

    Set-Box 'off'; $said=Push-Apply; Save-Screen '1-saved'; Say ('the page says "{0}"' -f $said)
    Result 'C1' ($said -match 'saved' -and (Get-Saved) -eq 'off') ('nothing in the way: the page says "{0}", in the file: {1}' -f $said,(Get-Saved))
    Stop-Yum; Start-Yum; Open-General; $b=Get-Box; Result 'C2' ($b -eq 'off') ('after a restart of YUMRAM the box is {0}' -f $b)
    Set-Box 'on'; $said=Push-Apply; Result 'C3' ((Get-Saved) -eq 'on') ('put on again: in the file: {0}' -f (Get-Saved))
    if(@($script:Rows | Where-Object { -not $_.Pass }).Count){ throw 'NO RESULT: a control is not right, so the answers would not count' }

    $from=@(Get-LogLines).Count; Set-Box 'off'; Block-File; $said=Push-Apply; Save-Screen '2-file-in-use'
    Answer 'A1' ('taken off while the file is open elsewhere: the page says "{0}"' -f $said); Answer 'A2' ('in the file: {0}; the box: {1}' -f (Get-Saved),(Get-Box)); Show-SaveLog $from
    Free-File; Start-Sleep 90; $checks=@(Get-LogLines | Select-Object -Skip $from | Where-Object { $_ -match 'Update check:' }).Count
    Answer 'A3' ('90 seconds after the file was free again, YUMRAM still open: in the file: {0}; update checks in the log since A1: {1}{2}' -f (Get-Saved),$checks,$(if($checks){ ', SO THIS ANSWER DOES NOT COUNT' }else{ '' }))
    $said=Push-Apply; Answer 'A4' ('"Apply" once more: the page says "{0}", in the file: {1}' -f $said,(Get-Saved))

    Set-Box 'on'; [void](Push-Apply); if((Get-Saved) -ne 'on'){ throw 'NO RESULT for B1: it could not be put on again' }
    Set-Box 'off'; Block-File; $said=Push-Apply; $then=Get-Saved; Stop-Yum; Free-File; Start-Yum; Open-General; Save-Screen '3-after-restart'
    Answer 'B1' ('the page said "{0}", in the file: {1}; after a restart of YUMRAM the box is {2}, in the file: {3}' -f $said,$then,(Get-Box),(Get-Saved))

    Set-Box 'off'; [void](Push-Apply); if((Get-Saved) -ne 'off'){ throw 'NO RESULT for D1: it could not be taken off' }
    Stop-Yum; $size=(New-Object IO.FileInfo $cfg).Length; $from=@(Get-LogLines).Count; Start-ShortLock; Start-Yum; $held=[string]($script:Short.EndInvoke($script:ShortRun) | Select-Object -First 1); $script:Short.Dispose(); Save-Screen '4-read-once'
    $kept=@(Get-ChildItem -LiteralPath $dir -Filter 'config.damaged-*.json' -ErrorAction SilentlyContinue).Count
    Answer 'D1' ('file held, {0}; it was off, now it is {1} in the file; size of the file {2} before, {3} now; copies of the old file: {4}' -f $held,(Get-Saved),$size,(New-Object IO.FileInfo $cfg).Length,$kept)
    Show-SaveLog $from   # a failed save here means: freed too late, so "kept" would not count
    Open-General; Answer 'D1' ('the box on the page: {0}' -f (Get-Box))
}catch{ Result 'WHOLE' $false ('error: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); Save-Screen 'error' }finally{ Free-File }
Say ('pictures: {0}, not looked at yet' -f @(Get-ChildItem $pics).Count); Stop-Yum; Finish
