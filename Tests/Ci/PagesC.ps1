#requires -Version 5.1
# QA, 23 Dec 2026: two more group A lines whose fix nobody had seen on a screen. The published 5.29.0 first (the control), then the new version, each installed fresh.
# GITHUB'S MACHINES ONLY. It stops at once anywhere else.
#   PAUSED   87   the ransomware guard has paused a program: does uninstalling YUMRAM leave it frozen for good?
#                 The "program" only opens YUMRAM's own decoy file and writes one byte into it. YUMRAM is closed before the uninstall.
#   EXTLIST  108  GitHub's API can't be reached, the files can: does the list of harmful browser extensions still get its update, or does YUMRAM say it is old?
# The Security page (line 2) and updates of open programs (line 37) run in their own jobs with SecurityPage5293.ps1 and AutoUpdateOpen5293.ps1.
param([Parameter(Mandatory=$true)][string]$Out,[string]$Setup=$env:SETUP,[string]$Tag='v5.29.0')
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='PagesC'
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
foreach($t in @(Import-From 'IdentifyServices.ps1' @('Get-El','Install-Qa','Get-Text','Get-RowTexts'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'PagesA.ps1' @('New-Cond','Save-Screen','Select-Row','Get-Lists','Get-Scroll','Find-Box','Wait-Box','Get-BoxText','Push-Box','Assert-Fix','Get-In','Invoke-Case'))){ . ([scriptblock]::Create($t)) }
Add-Type -AssemblyName System.Drawing,System.Windows.Forms,UIAutomationClient,UIAutomationTypes
$pics=Join-Path $Out 'pictures'; New-Item -ItemType Directory -Path $pics -Force | Out-Null
$AE=[Windows.Automation.AutomationElement]; $TS=[Windows.Automation.TreeScope]; $CT=[Windows.Automation.ControlType]
$os=Get-CimInstance Win32_OperatingSystem; Say ('Machine: {0} build {1}, {2}; app {3}' -f $os.Caption,$os.BuildNumber,$env:PROCESSOR_ARCHITECTURE,$env:APP_COMMIT)
$v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
$sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
$d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
$old=Join-Path $d $n; if((Get-FileHash -LiteralPath $old -Algorithm SHA256).Hash -ne $sha){ throw 'not the published file' }
$dir=Join-Path $env:LOCALAPPDATA 'QaPagesC\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'
$editor='C:\Qa\QaEditor.exe'; New-Item -ItemType Directory 'C:\Qa' -Force | Out-Null
Add-Type -TypeDefinition @'
using System.IO;using System.Threading;
public class QaEditor{public static void Main(string[] a){using(var f=new FileStream(a[0],FileMode.Open,FileAccess.ReadWrite,FileShare.ReadWrite|FileShare.Delete)){f.Position=500;f.WriteByte(1);f.Flush(true);Thread.Sleep(3600000);}}}
'@ -OutputAssembly $editor -OutputType WindowsApplication
function Test-Frozen($P){ $P.Refresh(); if($P.HasExited){ return $false }; $t=@($P.Threads); return ($t.Count -gt 0 -and @($t | Where-Object { [string]$_.ThreadState -ne 'Wait' -or [string]$_.WaitReason -ne 'Suspended' }).Count -eq 0) }
# Runs the uninstall Windows' Apps list starts and answers its questions. $Paused: what to press when it asks about the paused program ('2' Cancel, '7' No = let it carry on).
function Invoke-UninstallYum([string]$Paused,[string]$Pic){
    $said=New-Object Collections.Generic.List[string]; $p=Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -ArgumentList '--uninstall' -PassThru; $sw=[Diagnostics.Stopwatch]::StartNew(); $idle=0; $script:Pids=@($p.Id)
    while($sw.Elapsed.TotalSeconds -lt 180 -and $idle -lt 25){ $q=Find-Box 'Uninstall YUMRAM'; if(-not $q){ Start-Sleep 1; $idle++; continue }; $idle=0
        $t=Get-BoxText $q; $said.Add($t); Save-Screen "$Pic-$($said.Count)"
        if($t -match 'Remove YUMRAM and its settings'){ Push-Box $q '6' }elseif($t -match 'paused this program because it acted like ransomware'){ Push-Box $q $Paused }else{ try{ Push-Box $q '2' }catch{ Push-Box $q '1' } }; Start-Sleep 2 }
    return ,$said.ToArray()
}
# 25 Dec, line 185's bad case: keys that are already coming when the guard's question comes to the front (many games use Tab, Space and Enter).
function Get-TopWindow($El){ $tw=[Windows.Automation.TreeWalker]::ControlViewWalker; $c=$El; for($k=0;$k -lt 40 -and $c;$k++){ $up=$tw.GetParent($c); if(-not $up -or [Windows.Automation.Automation]::Compare($up,$AE::RootElement)){ return $c }; $c=$up }; return $null }
function Open-Sink{   # a window of the test's own that takes the keys until the question comes
    $code='Add-Type -AssemblyName System.Windows.Forms; $f=New-Object Windows.Forms.Form; $f.Text=''QA keys go here''; $b=New-Object Windows.Forms.TextBox; $b.Multiline=$true; $b.Dock=''Fill''; $f.Controls.Add($b); [void]$f.ShowDialog()'
    $script:Sink=Start-Process powershell.exe -ArgumentList '-NoProfile','-EncodedCommand',([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($code))) -PassThru
    $sinkWin=$null; for($i=0;$i -lt 30 -and -not $sinkWin;$i++){ Start-Sleep 1; $sinkWin=$AE::RootElement.FindFirst($TS::Children,(New-Cond $AE::NameProperty 'QA keys go here')) }
    if(-not $sinkWin){ throw 'the test''s own window for the keys did not open' }; try{ $sinkWin.SetFocus() }catch{}; Start-Sleep 1
}
function Send-KeysUntilAsked($P,[string]$NoteFile,[string]$Ver,[string]$FirstDecoy){
    $sent=0; $inGuard=0; $seen=$null; $shown=$null; $turn=0; $run=[Diagnostics.Stopwatch]::StartNew(); $cycle=@('{TAB}',' ','{ENTER}'); $byGuard=New-Cond $AE::NameProperty 'YUMRAM ransomware guard'
    while($run.Elapsed.TotalSeconds -lt 120){
        $nm=''; try{ $top=Get-TopWindow $AE::FocusedElement; if($top){ $nm=[string]$top.Current.Name } }catch{}
        if($nm -eq 'YUMRAM ransomware guard' -or $nm -eq 'QA keys go here'){ [Windows.Forms.SendKeys]::SendWait($cycle[$sent % 3]); $sent++; if($nm -ne 'QA keys go here'){ $inGuard++; if(-not $seen){ $seen=[Diagnostics.Stopwatch]::StartNew() } } }
        if($seen -and $seen.Elapsed.TotalSeconds -ge 4){ break }
        $turn++; if(-not $seen -and -not $shown -and ($turn % 10) -eq 0 -and $AE::RootElement.FindFirst($TS::Children,$byGuard)){ $shown=[Diagnostics.Stopwatch]::StartNew() }
        if(-not $seen -and $shown -and $shown.Elapsed.TotalSeconds -ge 15){ break }   # on the screen, but it never got the keyboard
        Start-Sleep -Milliseconds 100
    }
    $P.Refresh(); $still=(-not $P.HasExited) -and (Test-Frozen $P); $isOpen=[bool]$AE::RootElement.FindFirst($TS::Children,$byGuard); Save-Screen "guard-$Ver-after-keys"
    Say ('GUARD {0}: keys sent {1}, of them into the guard''s window {2}; paused: {3}; question open: {4}; note written: {5}' -f $Ver,$sent,$inGuard,$still,$isOpen,(Test-Path $NoteFile))
    if($inGuard -ge 4){ Result 'GUARD-185-stray-key' ($still -and $isOpen) ('Tab, Space and Enter kept coming while the question came to the front and for 4 seconds after: {0} keys landed in its window; the program is still paused and not ended: {1}; the question is still open: {2}' -f $inGuard,$still,$isOpen) }
    elseif($inGuard -eq 0 -and $isOpen){
        Result 'GUARD-185-keys-elsewhere' $still ('the question came on the screen while another window had the keyboard: none of {0} keys reached it, and the program is still paused: {1}' -f $sent,$still)
        # Lines 235 and 250: a second program changes another of the guard's files while the question is open.
        $n0=@(Read-LogShared $logf).Count; $w2='C:\Qa\QaWriter.exe'; Copy-Item -LiteralPath $editor -Destination $w2 -Force
        $d2=@(@(foreach($fo in 'MyDocuments','MyPictures','Desktop'){ Get-ChildItem -LiteralPath ([Environment]::GetFolderPath($fo)) -Filter '!YUMRAM guard*.docx' -Force -ErrorAction SilentlyContinue }) | Where-Object { $_.FullName -ne $FirstDecoy } | Select-Object -First 1)[0]
        if(-not $d2){ Note ('GUARD {0}: no second guard file found, so the second alarm shows nothing' -f $Ver) }else{
            $readAlarm={ param($w) $r=''; try{ $ab=$w.FindFirst($TS::Descendants,(New-Cond $AE::AutomationIdProperty 'Alarm')); if($ab){ $r=(([Windows.Automation.TextPattern]$ab.GetCurrentPattern([Windows.Automation.TextPattern]::Pattern)).DocumentRange.GetText(-1) -replace '\s+',' ').Trim() } }catch{}; $r }
            Start-Sleep 50; $gw2=$AE::RootElement.FindFirst($TS::Children,$byGuard); $quiet=[string](& $readAlarm $gw2)
            $ql=@(@(Read-LogShared $logf | Select-Object -Skip $n0) | Where-Object { $_ -match 'Ransomware guard' }); foreach($gl in @($ql | Select-Object -First 8)){ Say ('GUARD log, quiet stretch: '+($gl -replace 'C:\\Users\\[^\\\s]+','<profile>')) }
            $qa=@($ql | Where-Object { $_ -match 'Ransomware guard alarm:' }).Count
            Result 'GUARD-250-quiet' ($qa -eq 0 -and $quiet -notmatch 'another alarm') ('one paused program and nothing else for 50 seconds: new alarm lines {0}; the window says there was another alarm: {1}' -f $qa,($quiet -match 'another alarm'))
            $n1=@(Read-LogShared $logf).Count; $script:Second=Start-Process $w2 -ArgumentList ('"{0}"' -f $d2.FullName) -PassThru
            $at=$quiet; for($i=0;$i -lt 40 -and ($at -eq $quiet);$i++){ Start-Sleep 1; $at=[string](& $readAlarm $gw2) }
            Start-Sleep 5; $l2=@(@(Read-LogShared $logf | Select-Object -Skip $n1) | Where-Object { $_ -match 'Ransomware guard' }); foreach($gl in @($l2 | Select-Object -First 8)){ Say ('GUARD log, second program: '+($gl -replace 'C:\\Users\\[^\\\s]+','<profile>')) }
            $named=@($l2 | Where-Object { $_ -match 'QaWriter' }).Count; $fz=Test-Frozen $script:Second
            Say ('GUARD {0}: second program started: the window now says "{1}"; guard lines since: {2}; second program frozen: {3}' -f $Ver,$at,$l2.Count,$fz); Save-Screen "guard-$Ver-second-alarm"
            Result 'GUARD-250-shown' ($quiet -notmatch 'another alarm' -and $at -match 'another alarm') ('a second program changed another guarded file while the question was open: the window said nothing of it before ({0}) and says so after ({1})' -f ($quiet -notmatch 'another alarm'),($at -match 'another alarm'))
            Result 'GUARD-250-second-paused' ([bool]$fz) ('the second program, started more than 20 seconds after the first alarm, is paused: {0}' -f $fz)
            Result 'GUARD-250-log-names-it' ($named -ge 1) ('a guard line names the second program: {0} of {1}' -f $named,$l2.Count)
            $d3=@(foreach($fo in 'MyDocuments','MyPictures','Desktop'){ Get-ChildItem -LiteralPath ([Environment]::GetFolderPath($fo)) -Filter '!YUMRAM guard*.docx' -Force -ErrorAction SilentlyContinue }) | Where-Object { $_.FullName -ne $FirstDecoy -and $_.FullName -ne $d2.FullName } | Select-Object -First 1
            if(-not $d3){ Note ('GUARD {0}: no third guard file found, so a program inside the 20 seconds is not tried' -f $Ver) }else{
                $w3='C:\Qa\QaThird.exe'; Copy-Item -LiteralPath $editor -Destination $w3 -Force; $n2=@(Read-LogShared $logf).Count; $script:Third=Start-Process $w3 -ArgumentList ('"{0}"' -f $d3.FullName) -PassThru
                $fz3=$false; for($i=0;$i -lt 15 -and -not $fz3;$i++){ Start-Sleep 1; $fz3=[bool](Test-Frozen $script:Third) }
                $at3=[string](& $readAlarm $gw2); $l3=@(@(Read-LogShared $logf | Select-Object -Skip $n2) | Where-Object { $_ -match 'Ransomware guard' }); foreach($gl in @($l3 | Select-Object -First 6)){ Say ('GUARD log, third program: '+($gl -replace 'C:\\Users\\[^\\\s]+','<profile>')) }
                Say ('GUARD {0}: third program started a few seconds after the second: frozen {1}; the window now says "{2}"' -f $Ver,$fz3,$at3)
                Result 'GUARD-250-inside-20s' $fz3 ('a third program that changes a guarded file a few seconds after the second alarm is paused: {0}' -f $fz3)
                try{ $script:Third.Kill() }catch{}
            }
            try{ $script:Second.Kill() }catch{}
            Start-Sleep 3
        }
        # The stray click: the pointer is where an answer appears, and clicks keep coming. The question is on top but not in front, so the first click brings it to the front and presses in one go.
        $gw=$AE::RootElement.FindFirst($TS::Children,$byGuard); $ge=$gw.FindFirst($TS::Descendants,(New-Cond $AE::AutomationIdProperty 'End')); $rc=$ge.Current.BoundingRectangle
        $front0=''; try{ $t0=Get-TopWindow $AE::FocusedElement; if($t0){ $front0=[string]$t0.Current.Name } }catch{}
        if($front0 -eq 'YUMRAM ransomware guard'){   # an alarm put the question in front by itself: a real click puts the test's own window in front again, as a person at work would have it
            try{ $sw=$AE::RootElement.FindFirst($TS::Children,(New-Cond $AE::NameProperty 'QA keys go here')); if($sw){ $sr=$sw.Current.BoundingRectangle; $gr=$gw.Current.BoundingRectangle
                foreach($pt in @(@(($sr.X+$sr.Width/2),($sr.Y+$sr.Height/2)),@(($sr.X+30),($sr.Y+$sr.Height/2)),@(($sr.X+$sr.Width-30),($sr.Y+$sr.Height/2)),@(($sr.X+$sr.Width/2),($sr.Y+$sr.Height-30)))){ $px=[int]$pt[0]; $py=[int]$pt[1]; if(-not ($px -ge $gr.X -and $px -le ($gr.X+$gr.Width) -and $py -ge $gr.Y -and $py -le ($gr.Y+$gr.Height))){ [void][QaIn.U]::SetCursorPos($px,$py); [QaIn.U]::mouse_event(2,0,0,0,[IntPtr]::Zero); Start-Sleep -Milliseconds 60; [QaIn.U]::mouse_event(4,0,0,0,[IntPtr]::Zero); break } }
                Start-Sleep -Milliseconds 1500 } }catch{}
            try{ $t0=Get-TopWindow $AE::FocusedElement; if($t0){ $front0=[string]$t0.Current.Name } }catch{}
        }
        Say ('GUARD {0}: before the clicks the window in front is "{1}"' -f $Ver,$front0)
        [void][QaIn.U]::SetCursorPos([int]($rc.X+$rc.Width/2),[int]($rc.Y+$rc.Height/2)); for($c=0;$c -lt 14;$c++){ [QaIn.U]::mouse_event(2,0,0,0,[IntPtr]::Zero); Start-Sleep -Milliseconds 60; [QaIn.U]::mouse_event(4,0,0,0,[IntPtr]::Zero); Start-Sleep -Milliseconds 160 }
        $nm=''; try{ $top=Get-TopWindow $AE::FocusedElement; if($top){ $nm=[string]$top.Current.Name } }catch{}
        $P.Refresh(); $still2=(-not $P.HasExited) -and (Test-Frozen $P); $open2=[bool]$AE::RootElement.FindFirst($TS::Children,$byGuard); Save-Screen "guard-$Ver-after-clicks"
        Say ('GUARD {0}: after the clicks the window in front is "{1}"; paused: {2}; question open: {3}' -f $Ver,$nm,$still2,$open2)
        if($front0 -eq 'YUMRAM ransomware guard'){ Note ('GUARD {0}: the question was already in front before the clicks and the test could not put its own window in front, so the stray click is not shown here; paused after the clicks: {1}' -f $Ver,$still2) }
        elseif($still2 -and $open2 -and $nm -ne 'YUMRAM ransomware guard'){ Note ('GUARD {0}: after 14 clicks on "End it" the question is not in front, so the clicks may not have reached it; nothing shown' -f $Ver) }
        else{ Result 'GUARD-185-stray-click' ($still2 -and $open2) ('14 clicks, about 4 a second, on the answer "End it", the first one while "{2}" was in front and the question only on top: the program is still paused and not ended: {0}; the question is still open: {1}' -f $still2,$open2,$front0) }
    }
    else{ Note ('GUARD {0}: only {1} keys landed in the guard''s window while it was in front (window on the screen: {2}), so the stray-key case shows nothing here' -f $Ver,$inGuard,$isOpen) }
    try{ $script:Sink.Kill() }catch{}
}
function Test-Paused([string]$Ver){
    $decoy=$null; $pw=$null; $note=Join-Path $dir 'ransom-paused.txt'
    try{
        for($i=0;$i -lt 40 -and -not $decoy;$i++){ Start-Sleep 3; $decoy=@(@(foreach($f in 'MyDocuments','MyPictures','Desktop'){ Get-ChildItem -LiteralPath ([Environment]::GetFolderPath($f)) -Filter '!YUMRAM guard*.docx' -Force -ErrorAction SilentlyContinue }) | Select-Object -First 1)[0] }
        if(-not $decoy){ throw 'the ransomware guard put no decoy file down' }; Start-Sleep 10
        if($Ver -ne '5.29.0'){ Open-Sink }; $pw=Start-Process $editor -ArgumentList ('"{0}"' -f $decoy.FullName) -PassThru; if($Ver -ne '5.29.0'){ Send-KeysUntilAsked $pw $note $Ver $decoy.FullName }; for($i=0;$i -lt 120 -and -not ((Test-Path $note) -and (Test-Frozen $pw));$i++){ Start-Sleep 1 }
        $fr=Test-Frozen $pw; Say ('PAUSED {0}: the guard paused the program: {1}; note written: {2}' -f $Ver,$fr,(Test-Path $note)); if(-not $fr){ throw 'the guard did not pause the program, so nothing can be shown' }; Save-Screen "paused-$Ver"
        if($Ver -ne '5.29.0'){   # lines 185, 235, 250 (25 Dec): the guard's question is a window of its own
            $byName=New-Cond $AE::NameProperty 'YUMRAM ransomware guard'; $gw=$null; for($i=0;$i -lt 30 -and -not $gw;$i++){ $gw=$AE::RootElement.FindFirst($TS::Children,$byName); if(-not $gw){ Start-Sleep 1 } }
            if(-not $gw){ Result 'GUARD-185-window' $false 'the program is paused, but no window "YUMRAM ransomware guard" is on the screen after 30 seconds' }else{
                $gt=''; try{ $gb=$gw.FindFirst($TS::Descendants,(New-Cond $AE::AutomationIdProperty 'Body')); $gt=(([Windows.Automation.TextPattern]$gb.GetCurrentPattern([Windows.Automation.TextPattern]::Pattern)).DocumentRange.GetText(-1) -replace '\s+',' ').Trim() }catch{ $gt='(text not readable: '+$_.Exception.Message+')' }
                $ge=$gw.FindFirst($TS::Descendants,(New-Cond $AE::AutomationIdProperty 'End')); $gr=$gw.FindFirst($TS::Descendants,(New-Cond $AE::AutomationIdProperty 'Resume')); Save-Screen "guard-$Ver-question"
                Say ('GUARD {0}: the window says: "{1}"; answers: "{2}" and "{3}"' -f $Ver,$gt,$(if($ge){ $ge.Current.Name }),$(if($gr){ $gr.Current.Name }))
                Result 'GUARD-185-window' ($gt -match 'QaEditor') ('the question is a window of its own and names the paused program: {0}' -f ($gt -match 'QaEditor'))
                $same=($ge -and $gr -and [math]::Abs($ge.Current.BoundingRectangle.Height-$gr.Current.BoundingRectangle.Height) -lt 2)
                Result 'GUARD-185-two-answers' ([bool]$same) ('both answers are there and of the same height: {0} (that neither is marked beforehand was seen in run 51735727284; here keys came before this look)' -f [bool]$same)
            } }
        Stop-Yum
        if($Ver -ne '5.29.0'){ $a=Invoke-UninstallYum '2' "paused-$Ver-cancel"; Say ('PAUSED {0}, Cancel: {1}' -f $Ver,($a -join ' || ')); $there=Test-Path (Join-Path $dir 'YUMRAM.exe'); $fr=Test-Frozen $pw
            Result 'PAUSED-87-cancel' ([bool]($a -match 'paused this program') -and $there -and (Test-Path $note)) ('it asks before anything is removed: {0}; after Cancel YUMRAM is still installed: {1}, its note is still there: {2}, the program is still paused: {3}' -f [bool]($a -match 'paused this program'),$there,(Test-Path $note),$fr) }
        $a=Invoke-UninstallYum '7' "paused-$Ver-go"; Say ('PAUSED {0}, uninstall: {1}' -f $Ver,($a -join ' || ')); Start-Sleep 5; $gone=-not (Test-Path (Join-Path $dir 'YUMRAM.exe')); $fr=Test-Frozen $pw; $pw.Refresh(); $lives=-not $pw.HasExited
        if(-not $gone){ throw 'YUMRAM was not removed' }
        Assert-Fix $Ver 'PAUSED-87' (-not $fr -and ($Ver -eq '5.29.0' -or $lives)) ('YUMRAM is removed; the program is still there: {0}, still frozen: {1}; the person was asked about it: {2}' -f $lives,$fr,[bool]($a -match 'paused this program'))
    }finally{ if($pw){ try{ $pw.Kill() }catch{} }; try{ if($script:Second){ $script:Second.Kill() } }catch{}; try{ if($script:Third){ $script:Third.Kill() } }catch{} }
}
$hosts=Join-Path $env:windir 'System32\drivers\etc\hosts'; $hosts0=[IO.File]::ReadAllBytes($hosts)
function Update-List([string]$What){   # the page's own button; returns what the page says at the end
    Invoke-El (Get-El 'Security'); Start-Sleep 12; $b=$null; for($i=0;$i -lt 60 -and -not ($b -and $b.Current.IsEnabled);$i++){ $b=Get-El 'ClamUpdate'; Start-Sleep 2 }; Invoke-El $b; Start-Sleep 5
    $s=''; for($i=0;$i -lt 60;$i++){ $b=Get-El 'ClamUpdate'; $s=('{0} / {1}' -f (Get-Text 'Details'),(Get-Text 'ClamStatus')); if($b -and $b.Current.IsEnabled -and $s -match '(?i)rule files|not updated|is current'){ break }; Start-Sleep 2 }; Save-Screen $What; return $s
}
function Get-Ids([string]$F){ if(-not (Test-Path -LiteralPath $F)){ return 0 }; return @([IO.File]::ReadAllLines($F) | Where-Object { $_ -cmatch '^[a-p]{32}$' }).Count }
function Test-ExtList([string]$Ver){
    $list=Join-Path $dir 'threat-db\extensions.txt'; $s=Update-List "ext-$Ver-1"; $full=Get-Ids $list; Say ('EXTLIST {0}, GitHub answers: {1} IDs in the list; the page says "{2}"' -f $Ver,$full,$s); if($full -lt 160){ throw 'no list to make old' }
    Stop-Yum; $keep=@([IO.File]::ReadAllLines($list) | Where-Object { $_ -cmatch '^[a-p]{32}$' } | Select-Object -First 150); [IO.File]::WriteAllLines($list,$keep)
    $st=@(Get-ChildItem -LiteralPath $dir -Recurse -Filter '*.json' | Where-Object { [IO.File]::ReadAllText($_.FullName) -match '"ExtListSha"' })[0]; if(-not $st){ throw 'YUMRAM''s note about the list was not found' }
    [IO.File]::WriteAllText($st.FullName,([IO.File]::ReadAllText($st.FullName) -replace '("ExtListSha"\s*:\s*")[0-9a-f]{64}',('${1}'+('0'*64))),(New-Object Text.UTF8Encoding $false))
    try{
        [IO.File]::AppendAllText($hosts,"`r`n127.0.0.1 api.github.com`r`n"); Clear-DnsClientCache; Start-Yum; $s=Update-List "ext-$Ver-2"; $n=Get-Ids $list
    }finally{ [IO.File]::WriteAllBytes($hosts,$hosts0); Clear-DnsClientCache }
    Assert-Fix $Ver 'EXTLIST-108' ($n -eq $full -or $s -match 'list of harmful browser extensions was not updated') ('GitHub''s API can''t be reached: the old list had 150 IDs, now {0} of {1}; the page says "{2}"' -f $n,$full,$s)
    # D-126, no answer at all: neither GitHub's API nor its files can be reached. The page must not call anything current.
    $s5=''; try{ Stop-Yum; [IO.File]::AppendAllText($hosts,"`r`n127.0.0.1 api.github.com`r`n127.0.0.1 github.com`r`n"); Clear-DnsClientCache; Start-Yum; $s5=Update-List "ext-$Ver-5" }finally{ [IO.File]::WriteAllBytes($hosts,$hosts0); Clear-DnsClientCache }
    Assert-Fix $Ver 'EXTLIST-108-no-way' ($s5 -match '(?i)not updated' -and $s5 -notmatch '(?i)is current') ('neither GitHub''s API nor its files can be reached: the page says "{0}"' -f $s5)
    # D-126, a damaged file of ours: GitHub answers again and the list is whole; then the list file is emptied while YUMRAM is closed.
    Stop-Yum; Start-Yum;   # 25 Dec: a running program can keep the blocked address for about two minutes; a fresh start asks again
    $s3=Update-List "ext-$Ver-3"; $n3=Get-Ids $list; Say ('EXTLIST {0}, GitHub answers again: {1} of {2} IDs; the page says "{3}"' -f $Ver,$n3,$full,$s3)
    if($n3 -ne $full){ Note ('EXTLIST {0}: the list is not whole again ({1} of {2}), so the emptied file shows nothing' -f $Ver,$n3,$full); return }
    Stop-Yum; [IO.File]::WriteAllText($list,''); Start-Yum; $s4=Update-List "ext-$Ver-4"; $n4=Get-Ids $list
    Assert-Fix $Ver 'EXTLIST-108-emptied' ($n4 -eq $full -or $s4 -match '(?i)extension') ('the list file was emptied while YUMRAM was closed, and GitHub answers: after "Update threat database" the list has {0} of {1} IDs; the page says "{2}"' -f $n4,$full,$s4)
}
try{
    foreach($d in @(Get-CimInstance -Namespace root\Microsoft\Windows\Storage -ClassName MSFT_PhysicalDisk -ErrorAction SilentlyContinue)){ Say ('For line 63, what Windows says about this drive''s health (0 healthy, 1 warning, 2 bad, 5 unknown): {0}' -f $d.HealthStatus) }
    foreach($r in @(@('5.29.0',$old),@('new',$Setup))){
        $ver=$r[0]; Stop-Yum; Install-Qa $r[1]; Set-Config @{ClamAutoUpdate=$false}; Start-Yum
        Invoke-Case 'EXTLIST' $ver { Test-ExtList $ver }; Invoke-Case 'PAUSED' $ver { Test-Paused $ver }
    }
}catch{ Result 'WHOLE' $false ('error: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); Save-Screen 'error' }
# 25 Dec: one line GitHub shows on the run's page without a sign-in. Row names only, plus the line number of an error; never a row's text.
function Show-Rows{ $bad=@($script:Rows | Where-Object { -not $_.Pass } | ForEach-Object { $x=[string]$_.Id; if([string]$_.Detail -match '^error: .*\(line (\d+)\)$'){ $x+=' (error at line '+$Matches[1]+')' }; $x }); $good=@($script:Rows | Where-Object { $_.Pass } | ForEach-Object { [string]$_.Id })
    Write-Host ('::notice title=QA rows::part {0} on {1}: failed {2}: {3} | passed {4}: {5} | notes {6}' -f $Part,$os.Caption,$bad.Count,($bad -join ', '),$good.Count,($good -join ', '),$script:Notes) }
Say ('pictures: {0}, not looked at yet' -f @(Get-ChildItem $pics).Count); Stop-Yum; Show-Rows; Finish
