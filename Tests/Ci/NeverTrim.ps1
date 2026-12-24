#requires -Version 5.1
# QA, 24 Dec 2026 (CEO D-065, 5e): the box "Never trim this program" on "What's running". Ticked on the page, then the real "Free RAM now":
# the ticked program keeps its memory, another one is still trimmed, also after YUMRAM was closed and opened, and the box can be taken off again.
# Its hint also names automatic care: YUMRAM's own code is asked which programs that would choose with the saved settings (nothing is trimmed by that).
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. Both programs are copies of Node.js that hold memory and do nothing.
param([Parameter(Mandatory=$true)][string]$Out,[string]$Setup=$env:SETUP)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='NeverTrim'
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0; $script:Notes=0; $script:TooSmall=@()
function Import-From([string]$File,[string[]]$Names,[switch]$Types){
    $f=Join-Path $PSScriptRoot $File; $tk=$null; $er=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($f,[ref]$tk,[ref]$er); if($er.Count){ throw "$File does not parse" }
    $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
    foreach($n in $Names){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n in $File" }; $x.Extent.Text }
    if($Types){ foreach($l in [IO.File]::ReadAllLines($f)){ if($l -match '^Add-Type '){ $l } } }
}
foreach($t in @(Import-From 'GuardStatus5290.ps1' @('Say','Result','Invoke-Native','Read-LogShared','Get-LogSince','Get-YumProcs','Get-WindowAnswer','Find-All','Move-Pointer','Move-PointerToTaskbar','Find-SecurityButton') -Types)){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SecurityPage5293.ps1' @('Note','Finish','Set-Config','Stop-Yum','Start-Yum','Invoke-El','Save-Picture'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'IdentifyServices.ps1' @('Get-El','Install-Qa','Get-Text','Get-RowTexts'))){ . ([scriptblock]::Create($t)) }
Add-Type -AssemblyName System.Drawing,System.Windows.Forms,UIAutomationClient,UIAutomationTypes
$pics=Join-Path $Out 'pictures'; New-Item -ItemType Directory -Path $pics -Force | Out-Null
$AE=[Windows.Automation.AutomationElement]; $TS=[Windows.Automation.TreeScope]; $CT=[Windows.Automation.ControlType]
function New-Cond($Property,$Value){ New-Object Windows.Automation.PropertyCondition($Property,$Value) }
$anyRow=New-Object Windows.Automation.OrCondition((New-Cond $AE::ControlTypeProperty $CT::DataItem),(New-Cond $AE::ControlTypeProperty $CT::ListItem))
function Save-Screen([string]$Name){ try{ $r=[Windows.Forms.Screen]::PrimaryScreen.Bounds; $b=New-Object Drawing.Bitmap($r.Width,$r.Height); $g=[Drawing.Graphics]::FromImage($b); try{ $g.CopyFromScreen(0,0,0,0,$b.Size); $b.Save((Join-Path $pics "$Name.png")) }finally{ $g.Dispose(); $b.Dispose() } }catch{ Say ('no picture {0}: {1}' -f $Name,$_.Exception.Message) } }
function Select-Row($Row){ ([Windows.Automation.SelectionItemPattern]$Row.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern)).Select() }
function Get-Lists($Root){ return @(foreach($l in @($Root.FindAll($TS::Descendants,(New-Cond $AE::AutomationIdProperty 'Items')))){ if(-not $l.Current.BoundingRectangle.IsEmpty){ $l } }) }
function Get-Scroll($List){ $sp=$null; if($List.TryGetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern,[ref]$sp) -and $sp.Current.VerticallyScrollable){ return $sp }; return $null }
# A Windows question box (class #32770) of YUMRAM, wherever it hangs: under the desktop or under one of YUMRAM's windows.
function Find-Box([string]$Title){
    $c=New-Object Windows.Automation.AndCondition((New-Cond $AE::NameProperty $Title),(New-Cond $AE::ClassNameProperty '#32770'))
    try{ $q=$AE::RootElement.FindFirst($TS::Children,$c); if($q){ return $q } }catch{}
    foreach($p in $script:Pids){ foreach($w in @($AE::RootElement.FindAll($TS::Children,(New-Cond $AE::ProcessIdProperty ([int]$p))))){ try{ $q=$w.FindFirst($TS::Descendants,$c); if($q){ return $q } }catch{} } }
    return $null
}
function Wait-Box([string]$Title,[int]$Seconds){ $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.Elapsed.TotalSeconds -lt $Seconds){ $q=Find-Box $Title; if($q){ return $q }; Start-Sleep -Milliseconds 300 }; return $null }
function Get-BoxText($Box){ return ((@($Box.FindAll($TS::Descendants,(New-Cond $AE::ControlTypeProperty $CT::Text)) | ForEach-Object { [string]$_.Current.Name }) -join ' ') -replace '\s+',' ').Trim() }
function Push-Box($Box,[string]$Id){ $b=$Box.FindFirst($TS::Descendants,(New-Cond $AE::AutomationIdProperty $Id)); if(-not $b){ throw "no button $Id in the question" }; Invoke-El $b }
function Assert-Fix([string]$Ver,[string]$Id,[bool]$Ok,[string]$Text){   # 5.29.0 is only the control: it is written down, never counted
    if($Ver -eq '5.29.0'){ Say ('CONTROL {0} 5.29.0: {1}; {2}' -f $Id,$(if($Ok){ 'the problem did NOT show here, so a pass of the new version proves less' }else{ 'the problem shows' }),$Text) }else{ Result $Id $Ok $Text }
}

$os=Get-CimInstance Win32_OperatingSystem; Say ('Machine: {0} build {1}, {2}; app {3}' -f $os.Caption,$os.BuildNumber,$env:PROCESSOR_ARCHITECTURE,$env:APP_COMMIT)
$dir=Join-Path $env:LOCALAPPDATA 'QaPages\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'; $cfg=Join-Path $dir 'config.json'

# Two copies of one signed program that nobody needs (Node.js, already on GitHub's machines). Each fills 500 MB once and then does nothing.
$node=[string](Get-Command node.exe -ErrorAction Stop).Source; $made=@{}
foreach($n in 'qakeepme','qaother'){ $d="C:\Qa\$n"; [void][IO.Directory]::CreateDirectory($d); $made[$n]=Join-Path $d "$n.exe"; Copy-Item -LiteralPath $node -Destination $made[$n] -Force }
$js='C:\Qa\hold.js'; [IO.File]::WriteAllText($js,'const b=Buffer.alloc(500*1024*1024,1);setInterval(()=>{globalThis.keep=b},1e9);')
function Start-Two{ foreach($n in @($made.Keys)){ Get-Process $n -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue }; Start-Sleep 2; foreach($n in @($made.Keys)){ Start-Process -FilePath $made[$n] -ArgumentList $js -WindowStyle Hidden }; Start-Sleep 25 }
function Get-MB([string]$Name){ $p=@(Get-Process $Name -ErrorAction SilentlyContinue)[0]; if(-not $p){ return -1 }; return [int]($p.WorkingSet64/1MB) }
function Get-Listed{ try{ return [bool](@((([IO.File]::ReadAllText($cfg)) | ConvertFrom-Json).ProtectedProcesses | Where-Object { ([string]$_ -replace '\.exe$','') -ieq 'qakeepme' }).Count) }catch{ Say ('config not readable: '+$_.Exception.Message); return $false } }
function Get-CarePick{
    # which of the two automatic care would choose, by YUMRAM's own code and the saved settings; nothing is trimmed by this
    $f=Join-Path $Out 'care.ps1'; [IO.File]::WriteAllText($f,('$ErrorActionPreference="Stop"; . "{0}\App\Bootstrap.ps1"; Initialize-YumConfig; $script:Yum.Config.Logging=$false; foreach($m in "Balanced","Aggressive"){{ "PICK "+$m+": "+(@(Get-YumCandidateProcesses -ForegroundPid 0 -GamePid 0 -Mode $m | ForEach-Object {{ $_.Process.ProcessName }} | Where-Object {{ $_ -like "qa*" }} | Sort-Object -Unique) -join ", ") }}' -f $dir))
    return @(Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $f } | Where-Object { $_ -match '^PICK |rror' })
}
function Invoke-Free([string]$Case){
    # presses "Free RAM now" on the Home page and measures both programs before and right after
    # "Free RAM now" takes a quarter of a program's memory, or an eighth when that barely helped before (Core/MemoryReclaim.ps1), so 8 % less counts as trimmed
    Start-Two; $b=@{}; foreach($n in 'qakeepme','qaother'){ $b[$n]=Get-MB $n }; $was=@(Get-LogSince $logf $t00 | Where-Object { $_ -match 'RAM reclaim Quick:' }).Count
    Move-PointerToTaskbar; $e=Get-El 'FreeRam'; if(-not $e){ throw 'no button "Free RAM now"' }; for($i=0;$i -lt 60 -and -not $e.Current.IsEnabled;$i++){ Start-Sleep 2 }; Invoke-El $e
    $line=''; for($i=0;$i -lt 60 -and -not $line;$i++){ Start-Sleep 1; $l=@(Get-LogSince $logf $t00 | Where-Object { $_ -match 'RAM reclaim Quick:' }); if($l.Count -gt $was){ $line=[string]$l[-1] } }
    $a=@{}; foreach($n in 'qakeepme','qaother'){ $a[$n]=Get-MB $n }
    Say ('{0}: "Free RAM now" pressed; qakeepme {1} -> {2} MB, qaother {3} -> {4} MB; log: {5}' -f $Case,$b['qakeepme'],$a['qakeepme'],$b['qaother'],$a['qaother'],$(if($line){ $line }else{ 'no line within 60 s' })); Save-Picture ("free-$Case")
    return [pscustomobject]@{Ran=[bool]$line;Keep=($b['qakeepme'] -gt 400 -and $a['qakeepme'] -ge 0.98*$b['qakeepme']);KeepCut=($b['qakeepme'] -gt 400 -and $a['qakeepme'] -ge 0 -and $a['qakeepme'] -lt 0.92*$b['qakeepme']);OtherCut=($b['qaother'] -gt 400 -and $a['qaother'] -ge 0 -and $a['qaother'] -lt 0.92*$b['qaother'])}
}
function Select-Keepme{
    Invoke-El (Get-El 'Processes'); Start-Sleep 20
    for($try=0;$try -lt 24;$try++){
        foreach($l in @(Get-Lists $script:Win)){
            $sp=Get-Scroll $l; if($sp){ try{ $sp.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll,[double](10*($try%11))); Start-Sleep 1 }catch{} }
            foreach($r in @(Find-All $l ($TS::Children) $anyRow 'the list of running programs' $script:Pids)){
                $x=''; try{ $x=(@(Get-RowTexts $r) -join ' ') }catch{ continue }; if($x -notmatch '(?i)qakeepme'){ continue }
                try{ Select-Row $r; Start-Sleep 5 }catch{ continue }; if((Get-Text 'ExplainPath') -match '(?i)\\qakeepme\.exe'){ return $true }
            }
        }
        Start-Sleep 2
    }
    return $false
}
function Get-Tick{ $e=Get-El 'RuleNeverTrim'; if(-not $e){ throw 'no box "Never trim this program"' }; return [string]([Windows.Automation.TogglePattern]$e.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern)).Current.ToggleState }
function Push-Tick([string]$Want){
    # as with the keyboard: the box gets the focus, then the space bar
    $e=Get-El 'RuleNeverTrim'; for($i=0;$i -lt 3 -and (Get-Tick) -ne $Want;$i++){ try{ $e.SetFocus() }catch{}; Start-Sleep 1; [Windows.Forms.SendKeys]::SendWait(' '); Start-Sleep 3 }
    return (Get-Tick)
}
function Go-Home{ foreach($id in 'NavOverview'){ $e=Get-El $id; if($e){ try{ Invoke-El $e; Start-Sleep 4; return }catch{} } } }

$t00=Get-Date
try{
    Stop-Yum; Install-Qa $Setup; Set-Config @{Logging=$true}; Start-Two; Start-Yum; Go-Home
    foreach($n in 'qakeepme','qaother'){ Say ('{0}: {1} MB, signature {2}' -f $n,(Get-MB $n),(Get-AuthenticodeSignature -LiteralPath $made[$n]).Status) }
    # ---- the control: without the rule both are trimmed
    $c=Invoke-Free 'control'; $pick=@(Get-CarePick); Say ('control: automatic care would choose: '+($pick -join ' / '))
    if(-not ($c.Ran -and $c.KeepCut -and $c.OtherCut)){ Say 'NO RESULT: without the rule the two programs are not both trimmed here, so the box can not be judged'; Result 'TRIM-control' $false 'the control did not show the trimming (no result about the box)'; Save-Screen 'control'; Stop-Yum; Finish }
    # ---- the box on "What's running"
    Start-Two; if(-not (Select-Keepme)){ throw 'qakeepme was not found on "What''s running"' }
    $tip=''; try{ $tip=[string](Get-El 'RuleNeverTrim').Current.HelpText }catch{}; Say ('the box: "{0}", hint "{1}", before {2}, in the settings file {3}' -f (Get-El 'RuleNeverTrim').Current.Name,$tip,(Get-Tick),(Get-Listed))
    $now=Push-Tick 'On'; Start-Sleep 3; $said=Get-Text 'Details'; $in=Get-Listed; Save-Picture 'ticked'
    Result 'TRIM-saved' ($now -eq 'On' -and $in) ('ticked on the page: {0}; in the settings file: {1}; the page says "{2}"' -f $now,$in,$said)
    Go-Home; $r=Invoke-Free 'ticked'; Result 'TRIM-kept' ($r.Ran -and $r.Keep -and $r.OtherCut) ('with the box ticked "Free RAM now" leaves qakeepme alone: {0}; and still trims the other: {1}' -f $r.Keep,$r.OtherCut)
    $pick=@(Get-CarePick); $txt=$pick -join ' / '; Result 'TRIM-care' ($pick.Count -eq 2 -and $txt -notmatch 'qakeepme' -and @($pick | Where-Object { $_ -match 'qaother' }).Count -eq 2) ('automatic care would choose: '+$txt)
    # ---- after closing and opening YUMRAM
    Stop-Yum; Start-Two; Start-Yum; $found=Select-Keepme; $still=$(if($found){ Get-Tick }else{ 'program not found' }); Save-Picture 'ticked-again'
    Go-Home; $r=Invoke-Free 'after-restart'; Result 'TRIM-restart' ($still -eq 'On' -and $r.Ran -and $r.Keep -and $r.OtherCut) ('YUMRAM opened again: the box shows {0}; left alone: {1}; the other trimmed: {2}' -f $still,$r.Keep,$r.OtherCut)
    # ---- and the way back
    Start-Two; if(-not (Select-Keepme)){ throw 'qakeepme was not found for the way back' }
    $now=Push-Tick 'Off'; Start-Sleep 3; $in=Get-Listed; Go-Home; $r=Invoke-Free 'unticked'
    Result 'TRIM-back' ($now -eq 'Off' -and -not $in -and $r.Ran -and $r.KeepCut) ('box off: {0}; still in the settings file: {1}; trimmed again: {2}' -f $now,$in,$r.KeepCut)
    foreach($l in @(Get-LogSince $logf $t00 | Where-Object { $_ -match 'Rule: |ERROR|failed' } | Select-Object -Last 12)){ Say ('LOG '+$l) }
}catch{ Result 'WHOLE' $false ('error: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); Save-Screen 'error' }
Say ('pictures: {0}, not looked at yet' -f @(Get-ChildItem $pics).Count); Stop-Yum; foreach($n in @($made.Keys)){ Get-Process $n -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue }; Finish
