#requires -Version 5.1
# QA, 23 Dec 2026 (line 148): "Windows bloat" sets the print service to "Start only when needed" and says "it still starts by itself when you print".
# With the published 5.29.0: press the button on the page, stop the service (as after a restart), print a page to PDF, look for Undo and press it.
# Then the same button again, 5.29.3 over it with the service stopped: is the line with Undo still there?
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. Needs GuardStatus5290.ps1 and SecurityPage5293.ps1 next to it.
param([Parameter(Mandatory=$true)][string]$Out,[string]$Setup=$env:SETUP,[string]$Tag='v5.29.0',[switch]$Rights)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part=$(if($Rights){'UndoRights'}else{'PrintUndo'})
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
$printCode='Add-Type -AssemblyName System.Drawing; $f=Join-Path $env:RUNNER_TEMP ("qa"+[guid]::NewGuid().ToString("N")+".pdf"); $d=New-Object Drawing.Printing.PrintDocument; $d.PrinterSettings.PrinterName="Microsoft Print to PDF"; $d.PrinterSettings.PrintToFile=$true; $d.PrinterSettings.PrintFileName=$f; $d.PrintController=New-Object Drawing.Printing.StandardPrintController; $d.add_PrintPage({ param($s,$e) $e.Graphics.DrawString("QA",(New-Object Drawing.Font("Arial",20)),[Drawing.Brushes]::Black,50,50) }); $ok=$d.PrinterSettings.IsValid; try{ $d.Print() }catch{ "print failed: "+$_.Exception.GetBaseException().Message }; Start-Sleep 5; "printer valid: $ok; file bytes: "+$(if(Test-Path $f){ (Get-Item $f).Length }else{ 0 })'
function Invoke-Print{
    $f=Join-Path $env:RUNNER_TEMP ('use'+[guid]::NewGuid().ToString('N')+'.ps1'); [IO.File]::WriteAllText($f,('$ErrorActionPreference="Stop"; try{ '+$printCode+' }catch{ "error: "+$_.Exception.GetBaseException().Message }')); $o="$f.txt"
    $p=Start-Process powershell.exe -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$f`"" -PassThru -WindowStyle Hidden -RedirectStandardOutput $o
    if(-not $p.WaitForExit(90000)){ try{ $p.Kill() }catch{}; return 'no answer within 90 s' }; return ((@(Get-Content -LiteralPath $o) -join '; ') -replace '\s+',' ')
}
function Get-Spool{ $s=Get-Service Spooler; '{0}, {1}' -f $s.StartType,$s.Status }
function Stop-Spool{ & sc.exe config Spooler start= demand | Out-Null; Stop-Service Spooler -Force; Start-Sleep 3 }   # the page wrote "Manual" into the registry; Windows reads it at a restart, which can't be done here
function Find-SpoolRow([string]$What){
    # opens the page anew, brings every row on the screen and reads it
    Invoke-El (Get-El 'WindowsBloat'); Start-Sleep 25; $list=$null
    foreach($e in $script:Win.FindAll($D,(New-Object Windows.Automation.PropertyCondition($W::AutomationIdProperty,'Settings')))){ if($e.Current.ClassName -eq 'ListView' -and -not $e.Current.BoundingRectangle.IsEmpty){ $list=$e } }
    if(-not $list){ throw 'the list of settings was not found' }
    # WPF gives only the rows that are on the screen, so the list is scrolled from top to bottom (first version of this test missed that)
    $any=New-Object Windows.Automation.OrCondition((New-Object Windows.Automation.PropertyCondition($W::ControlTypeProperty,[Windows.Automation.ControlType]::DataItem)),(New-Object Windows.Automation.PropertyCondition($W::ControlTypeProperty,[Windows.Automation.ControlType]::ListItem)))
    $sp=$null; try{ $sp=[Windows.Automation.ScrollPattern]$list.GetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern) }catch{}; $seen=@{}; $end=$false
    for($step=0;$step -le 60 -and -not $end;$step++){
        $can=($sp -and $sp.Current.VerticallyScrollable); if($can){ $sp.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll,[Math]::Min(100,$step*2.5)); Start-Sleep -Milliseconds 500 }; $end=(-not $can -or $step*2.5 -ge 100)
        foreach($r in @($list.FindAll([Windows.Automation.TreeScope]::Children,$any))){ $x=@(); try{ $x=@(Get-RowTexts $r) }catch{}; if(-not $x.Count){ continue }; $seen[($x -join ' / ')]=$true
            if(($x -join ' ') -match 'Print Spooler'){ ([Windows.Automation.SelectionItemPattern]$r.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern)).Select(); Start-Sleep 2
                Say ('SCREEN {0}: row "{1}"; {2}; effect: {3}; way back: {4}; button "{5}", Undo shown: {6}' -f $What,($x -join ' / '),(Get-ShownText 'ExplainSub'),(Get-ShownText 'ExplainEffect'),(Get-ShownText 'ExplainUndo'),(Get-ShownText 'Act'),[bool](Get-Shown 'Undo')); Say ('SCREEN {0}: why: {1}' -f $What,(Get-ShownText 'ExplainWhy')); Save-Picture ($What -replace '[^A-Za-z0-9.]+','_'); return $true } }
    }
    Say ('SCREEN {0}: no row with "Print Spooler" the list has {1} rows: {2}' -f $What,$seen.Count,(($seen.Keys | Sort-Object) -join '; ')); Save-Picture ($What -replace '[^A-Za-z0-9.]+','_'); if($seen.Count -lt 8){ throw 'fewer rows than this page has, so the list was not read to the end' }; return $false
}
function Install-Qa([string]$File){
    $p=Start-Process -FilePath $File -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
    if($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw ('setup exit {0}' -f $p.ExitCode) }; Say ('installed: YUMRAM {0}' -f ([IO.File]::ReadAllText((Join-Path $dir 'VERSION'))).Trim())
}
function Start-YumOrdinary{
    # the same as Start-Yum, but with the rights of an ordinary user (no new account, no password)
    Move-PointerToTaskbar; & runas.exe /trustlevel:0x20000 (Join-Path $dir 'YUMRAM.exe') | Out-Null
    $sw=[Diagnostics.Stopwatch]::StartNew(); $sb=$null
    while($sw.Elapsed.TotalSeconds -lt 150 -and -not $sb){ Start-Sleep 5; $script:Pids=@(Get-YumProcs $dir | ForEach-Object { [int]$_.ProcessId }); if($script:Pids.Count){ $sb=Find-SecurityButton $script:Pids } }
    if(-not $sb){ throw 'YUMRAM''s window was not found within 150 s (ordinary rights)' }
    Start-Sleep 35; $script:Win=$sb.Win; Invoke-El $sb.Btn; Start-Sleep 10
}
function Get-UndoState([string]$What){
    $u=Get-Shown 'Undo'; $e=[bool]($u -and $u.Current.IsEnabled); $tip=''; if($u){ $tip=[string]$u.Current.HelpText }; $pill=Get-ShownText 'AdminText'
    Say ('SCREEN {0}: Undo shown {1}, can be pressed {2}, its hint "{3}"; the page says about rights: "{4}"' -f $What,[bool]$u,$e,$tip,$pill); return [pscustomobject]@{Shown=[bool]$u;Can=$e;Pill=$pill}
}
try{
    $v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
    $p1=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $p1 --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $file=Join-Path $p1 $n; if((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $sha){ throw 'not the published file' }
    $dir=Join-Path $env:LOCALAPPDATA 'QaPrint\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'
    Say ('before: print service {0}; a page to PDF: {1}' -f (Get-Spool),(Invoke-Print)); $tr=@(& sc.exe qtriggerinfo Spooler | Where-Object { $_ -match 'NETWORK EVENT|DEVICE INTERFACE' }).Count; Say "start triggers of the print service on this Windows: $tr"
    Install-Qa $file; Set-Config; Start-Yum
    if($Rights){
        if(-not (Find-SpoolRow 'as administrator, at first')){ throw 'the page offers no print service here' }
        Invoke-El (Get-Shown 'Act'); Start-Sleep 4; Say ('after the button: Start={0}' -f (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\Spooler').Start); Stop-Yum; Stop-Spool
        Start-YumOrdinary; if(-not (Find-SpoolRow 'ordinary rights')){ throw 'no row with ordinary rights' }
        $a=Get-UndoState 'ordinary rights'; if(-not $a.Pill){ throw 'the page does not say that it runs without administrator rights, so this start proves nothing' }
        Result 'UNDO-ORDINARY' ($a.Shown -and -not $a.Can) 'without administrator rights the line shows Undo, but it can''t be pressed, as point 15 expects'
        Stop-Yum; Start-Yum; if(-not (Find-SpoolRow 'started as administrator')){ throw 'no row as administrator' }
        $b=Get-UndoState 'started as administrator'; Result 'UNDO-ADMIN' ($b.Can -and -not $b.Pill) 'started as administrator, Undo can be pressed'
        if($b.Can){ Invoke-El (Get-Shown 'Undo'); Start-Sleep 4; $st=(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\Spooler').Start; Say ('after Undo: page says "{0}"' -f (Get-ShownText 'Details')); Result 'WAY-BACK' ($st -eq 2) "Undo sets the service back to Automatic (Start=$st)" }
        Stop-Yum; Finish
    }
    if(-not (Find-SpoolRow '5.29.0 at first')){ throw 'the page offers no print service here' }
    Invoke-El (Get-Shown 'Act'); Start-Sleep 4; Say ('after the button: page says "{0}"; print service in the registry: Start={1}' -f (Get-ShownText 'Details'),(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\Spooler').Start); Stop-Yum
    Stop-Spool; $a=Invoke-Print; Say ('MEASURED after the button and a stopped service: {0}; a page to PDF: {1}' -f (Get-Spool),$a); Result 'PRINTS' ($a -match 'file bytes: [1-9]') 'printing still works after "Start only when needed", as the page promises'
    Stop-Spool; Start-Yum; $r=Find-SpoolRow '5.29.0 service stopped'; $u=$r -and [bool](Get-Shown 'Undo'); Result 'UNDO-5290' $u '5.29.0 still shows the line with Undo while the print service is stopped'
    if($u){ Invoke-El (Get-Shown 'Undo'); Start-Sleep 4; $st=(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\Spooler').Start; Say ('after Undo: page says "{0}"; Start={1}' -f (Get-ShownText 'Details'),$st)
        & sc.exe config Spooler start= auto | Out-Null; Start-Service Spooler; Start-Sleep 3; $a=Invoke-Print; Say ("after Undo and the service running, as after a restart: $a"); Result 'WAY-BACK' ($st -eq 2 -and $a -match 'file bytes: [1-9]') 'Undo sets the service back to Automatic, and with it running printing works again'
        if(Find-SpoolRow '5.29.0 again'){ Invoke-El (Get-Shown 'Act'); Start-Sleep 4; Say ('button pressed again: Start={0}' -f (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\Spooler').Start) } }
    Stop-Yum; Stop-Spool; Install-Qa $Setup; Start-Yum; $r=Find-SpoolRow '5.29.3 service stopped'; $u=$r -and [bool](Get-Shown 'Undo'); Result 'UNDO-5293' $u '5.29.3 still shows the line with Undo while the print service is stopped'
    Say ('print service at the end: {0}' -f (Get-Spool))
}catch{ Result 'RUN' $false ('error: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); try{ Save-Picture 'error' }catch{} }
Stop-Yum; Finish
