#requires -Version 5.1
# QA, 24 Dec 2026: the steps of point 34 in issue 158, clicked through on the published 5.29.0.
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. No app code is built or changed.
#   Usual    "Start without asking" is set up on the page, YUMRAM is started like a person starts it, then the steps are followed word for word.
#   Button   the same set-up, but YUMRAM runs without administrator, so "Apply" can't finish and the button "Restart as administrator" is needed.
#            To get there the test writes "Never" into the settings file. That is made up: a person gets there when an administrator start didn't work.
param([Parameter(Mandatory=$true)][string]$Out,[Parameter(Mandatory=$true)][ValidateSet('Usual','Button')][string]$Do,[string]$Tag='v5.29.0')
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part="SettingsSteps-$Do"
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0; $script:Notes=0; $script:Pids=@()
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
Add-Type -AssemblyName System.Drawing,System.Windows.Forms,UIAutomationClient,UIAutomationTypes
$pics=Join-Path $Out 'pictures'; New-Item -ItemType Directory -Path $pics -Force | Out-Null
$AE=[Windows.Automation.AutomationElement]; $TS=[Windows.Automation.TreeScope]; $CT=[Windows.Automation.ControlType]
$dir=Join-Path $env:LOCALAPPDATA 'Programs\YUMRAM'      # where setup puts it by itself
$copy='BMJ Software\YUMRAM NoPrompt'                    # the second place YUMRAM can run from
$ask='Ask each time (Windows prompt)'; $noAsk='Start without asking (set up once)'; $restart='Restart as administrator'
# YUMRAM can run from either place, so both count.
function Get-YumProcs([string]$Dir){ return @(Get-CimInstance Win32_Process | Where-Object { ([string]$_.Name -in 'powershell.exe','YUMRAM.exe') -and [int]$_.ProcessId -ne $PID -and ([string]$_.CommandLine -like "*$Dir*" -or [string]$_.ExecutablePath -like "$Dir*" -or [string]$_.CommandLine -like "*$copy*") }) }
function Get-Place{ $a=@(Get-YumProcs $dir | Where-Object { [string]$_.CommandLine -like '*YUMRAM.ps1*' }); if(-not $a.Count){ return 'not running' }; return $(if(@($a | Where-Object { [string]$_.CommandLine -like "*$copy*" }).Count){ 'second place' }else{ 'own folder' }) }
function Test-Task{ return ($null -ne (Get-ScheduledTask -TaskName 'YUMRAM' -TaskPath '\' -ErrorAction SilentlyContinue)) }
function Get-Saved([string]$Name){ $c=[IO.File]::ReadAllText((Join-Path $dir 'config.json')) | ConvertFrom-Json; if($c.PSObject.Properties[$Name]){ return [string]$c.$Name }; return '(not there)' }
function Get-LogLines{ $l=@(); foreach($f in @(Get-ChildItem -LiteralPath $dir -Recurse -Filter 'YUMRAM.log' -ErrorAction SilentlyContinue)){ $l+=@(Read-LogShared $f.FullName) }; return $l }
function Show-NewLog([int]$From,[string]$What){ $l=@(Get-LogLines); $n=@($l | Select-Object -Skip $From | Where-Object { $_ -match '(?i)administrator|no-prompt|elevat' }); Say ('LOG {0}: {1}' -f $What,$(if($n.Count){ $n -join ' || ' }else{ '(nothing about administrator)' })); return ,$n }
function Wait-Window([int]$Seconds){
    $sw=[Diagnostics.Stopwatch]::StartNew(); $sb=$null
    while($sw.Elapsed.TotalSeconds -lt $Seconds -and -not $sb){ Start-Sleep 4; $script:Pids=@(Get-YumProcs $dir | ForEach-Object { [int]$_.ProcessId }); if($script:Pids.Count){ $sb=Find-SecurityButton $script:Pids } }
    if(-not $sb){ return $false }; $script:Win=$sb.Win; Start-Sleep 20; return $true
}
# Like a double-click by a person: without administrator rights.
function Start-Plain{ Move-PointerToTaskbar; $o=Invoke-Native { & runas.exe /trustlevel:0x20000 (Join-Path $dir 'YUMRAM.exe') }; Say ('started without administrator rights, runas answered {0} {1}' -f $LASTEXITCODE,($o -join ' ')) }
function Open-General{
    Invoke-El (Get-El 'Settings'); Start-Sleep 8
    $c=New-Object Windows.Automation.AndCondition((New-Cond $AE::NameProperty 'General'),(New-Cond $AE::ControlTypeProperty $CT::ListItem)); $g=$script:Win.FindFirst($TS::Descendants,$c)
    if(-not $g){ Note 'no "General" in the list on the left; opened as a tab'; $c=New-Object Windows.Automation.AndCondition((New-Cond $AE::NameProperty 'General'),(New-Cond $AE::ControlTypeProperty $CT::TabItem)); $g=$script:Win.FindFirst($TS::Descendants,$c) }; if(-not $g){ throw 'no "General" in Settings' }; Select-Row $g; Start-Sleep 3
    foreach($w in 'Administrator rights','When YUMRAM starts'){ $h=$script:Win.FindFirst($TS::Descendants,(New-Cond $AE::NameProperty $w)); if(-not $h){ throw "the page has no '$w'" }; Say ('on the page: "{0}"' -f $w) }
}
function Get-Choice{ $b=Get-El 'ElevationMode'; if(-not $b){ throw 'no list for the choice' }; $s=@(([Windows.Automation.SelectionPattern]$b.GetCurrentPattern([Windows.Automation.SelectionPattern]::Pattern)).Current.GetSelection()); if($s.Count){ return [string]$s[0].Current.Name }; return '(nothing chosen)' }
function Set-Choice([string]$Text){
    $b=Get-El 'ElevationMode'; $x=[Windows.Automation.ExpandCollapsePattern]$b.GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern); $x.Expand(); Start-Sleep 2
    $items=@($b.FindAll($TS::Descendants,(New-Cond $AE::ControlTypeProperty $CT::ListItem))); Say ('the list offers: {0}' -f (@($items | ForEach-Object { '"'+$_.Current.Name+'"' }) -join ', '))
    $i=@($items | Where-Object { [string]$_.Current.Name -ceq $Text })[0]; if(-not $i){ throw "the list has no '$Text'" }
    Select-Row $i; Start-Sleep 1; try{ $x.Collapse() }catch{}; Start-Sleep 2; $now=Get-Choice; if($now -cne $Text){ throw "chosen is '$now'" }
}
function Push-Apply{ $b=Get-El 'Apply'; if(-not $b -or [string]$b.Current.Name -cne 'Apply'){ throw 'no button "Apply"' }; Invoke-El $b; Start-Sleep 12 }
function Get-RestartButton{ $b=Get-El 'ElevationRestart'; if($b -and -not $b.Current.IsOffscreen){ return $b }; if($b){ try{ ([Windows.Automation.ScrollItemPattern]$b.GetCurrentPattern([Windows.Automation.ScrollItemPattern]::Pattern)).ScrollIntoView(); Start-Sleep 1; $b=Get-El 'ElevationRestart'; if($b){ return $b } }catch{} }; return $null }
# After the steps: does Windows get asked at the next start? The question itself is not answered by the test.
function Test-NextStart{
    Stop-Yum; $from=@(Get-LogLines).Count; Start-Plain; Start-Sleep 25
    $consent=@(Get-Process -Name consent -ErrorAction SilentlyContinue).Count; $n=Show-NewLog $from 'at the next start'; Save-Screen "$Do-6-next-start"
    $asked=@($n | Where-Object { $_ -match 'Requesting elevation for' }).Count; $auto=@($n | Where-Object { $_ -match 'through the YUMRAM scheduled task' }).Count
    Say ('next start: YUMRAM asked Windows {0} time(s), Windows'' question on the screen {1}, started without asking {2} time(s), runs from: {3}' -f $asked,$consent,$auto,(Get-Place))
    Result "$Do-next-start" ($asked -ge 1 -and $auto -eq 0) ('YUMRAM asks Windows at the next start: {0}; it starts without asking: {1}' -f ($asked -ge 1),($auto -gt 0))
    if(-not $consent){ Note 'Windows'' own question was not seen; on this machine Windows may be set not to show it' }
}
try{
    $os=Get-CimInstance Win32_OperatingSystem; Say ('Machine: {0} build {1}, {2}; published {3}; part {4}' -f $os.Caption,$os.BuildNumber,$env:PROCESSOR_ARCHITECTURE,$Tag,$Part)
    $u=Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'; Say ('Windows'' administrator question on this machine: EnableLUA {0}, ConsentPromptBehaviorAdmin {1}' -f $u.EnableLUA,$u.ConsentPromptBehaviorAdmin)
    $v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
    $d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $file=Join-Path $d $n; if((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $sha){ throw 'not the published file' }
    Say 'DOWNLOADS: 1 installer of 5.29.0 by this job'
    # ---- set-up, through YUMRAM's own page
    Install-Qa $file; Set-Config @{ElevationMode='Ask'}; Start-Yum; Open-General; Say ('chosen before: "{0}"' -f (Get-Choice)); Set-Choice $noAsk; Push-Apply
    Say ('set-up: the page says "{0}"; task there: {1}; saved: {2}' -f (Get-Text 'ElevationHint'),(Test-Task),(Get-Saved 'ElevationMode')); Save-Screen "$Do-1-set-up"
    if(-not (Test-Task) -or (Get-Saved 'ElevationMode') -ne 'NoPrompt'){ throw 'NO RESULT: "Start without asking" could not be set up' }
    Stop-Yum
    if($Do -eq 'Button'){ $f=Join-Path $dir 'config.json'; $c=[IO.File]::ReadAllText($f) | ConvertFrom-Json; $c.ElevationMode='Never'; [IO.File]::WriteAllText($f,($c | ConvertTo-Json -Depth 8),(New-Object Text.UTF8Encoding $false)) }
    $from=@(Get-LogLines).Count; Start-Plain; if(-not (Wait-Window 150)){ [void](Show-NewLog $from 'at this start'); throw 'NO RESULT: no window after the start' }
    [void](Show-NewLog $from 'at this start'); $where=Get-Place; Say ('YUMRAM runs from: {0}' -f $where)
    if($Do -eq 'Usual' -and $where -ne 'second place'){ throw 'NO RESULT: YUMRAM did not start without asking' }
    if($Do -eq 'Button' -and $where -ne 'own folder'){ throw 'NO RESULT: YUMRAM does not run from its own folder' }
    # ---- the public steps, word for word
    $from=@(Get-LogLines).Count; Open-General; Say ('chosen now: "{0}"; the page says "{1}"' -f (Get-Choice),(Get-Text 'ElevationHint')); Save-Screen "$Do-2-page"
    Set-Choice $ask; Save-Screen "$Do-3-chosen"; Push-Apply; $said=Get-Text 'ElevationHint'; $b=Get-RestartButton; Save-Screen "$Do-4-after-apply"
    Say ('after "Apply" the page says "{0}"; button "{1}"; task there: {2}; saved: {3}' -f $said,$(if($b){ $b.Current.Name }else{ 'none' }),(Test-Task),(Get-Saved 'ElevationMode'))
    if($Do -eq 'Usual'){
        Result 'Usual-apply' (-not (Test-Task) -and (Get-Saved 'ElevationMode') -eq 'Ask' -and -not $b) 'choosing "Ask each time (Windows prompt)" and "Apply" is enough'
    }else{
        Result 'Button-told' ($said -match 'needs administrator' -and $b -and [string]$b.Current.Name -ceq $restart) 'the page says that this needs administrator and shows "Restart as administrator"'
        if(-not $b){ throw 'no button to press' }
        $old=@(Get-YumProcs $dir | ForEach-Object { [int]$_.ProcessId }); Invoke-El $b
        for($i=0;$i -lt 90 -and (Test-Task);$i++){ Start-Sleep 1 }; $opened=Wait-Window 90; $still=@(Get-YumProcs $dir | Where-Object { $old -contains [int]$_.ProcessId }).Count; Save-Screen "$Do-5-after-restart"
        [void](Show-NewLog $from 'after the button'); Say ('after the button: window {0}, old YUMRAM still running {1}, runs from: {2}, task there: {3}, saved: {4}' -f $opened,$still,(Get-Place),(Test-Task),(Get-Saved 'ElevationMode'))
        Result 'Button-done' ($opened -and -not (Test-Task) -and (Get-Saved 'ElevationMode') -eq 'Ask') 'after the restart the choice is saved and YUMRAM is open'
        if($opened){ Open-General; Say ('the page then shows "{0}" and says "{1}"' -f (Get-Choice),(Get-Text 'ElevationHint')) }
    }
    Test-NextStart
}catch{ Result 'WHOLE' $false ('error: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); Save-Screen "$Do-error" }
Say ('pictures: {0}, not looked at yet' -f @(Get-ChildItem $pics).Count); Stop-Yum; Finish
