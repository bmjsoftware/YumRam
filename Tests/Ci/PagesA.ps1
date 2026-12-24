#requires -Version 5.1
# QA, 23 Dec 2026: group A lines whose fix nobody had seen on a page. The published 5.29.0 first (the control: does the test see the problem?),
# then the new version over it, on one machine. GITHUB'S MACHINES ONLY. It stops at once anywhere else. Every file and program here is made up.
#   RUN    65, 113  What's running: a made-up svchost.exe in another folder and a program in C:\Windows\Temp are not "part of Windows"
#   SHRED  60       a folder that couldn't be opened is named in the question and in the result
#   START  72       an updater (start-up entry and scheduled task) is not called safe to turn off, and the task's text says what stops
#   BIN    51       duplicates bigger than the Recycle Bin: nothing is lost for good, and the question says so
#   OTHER  53       a search of the whole drive doesn't tick files in other people's folders
param([Parameter(Mandatory=$true)][string]$Out,[string]$Setup=$env:SETUP,[string]$Tag='v5.29.0',[string]$Only='')
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='PagesA'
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
$v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
$sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
$d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
$old=Join-Path $d $n; if((Get-FileHash -LiteralPath $old -Algorithm SHA256).Hash -ne $sha){ throw 'not the published file' }
$dir=Join-Path $env:LOCALAPPDATA 'QaPages\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'

# ---- RUN: two programs that only hold 220 MB of memory
$oddDir='C:\Qa\odd'; New-Item -ItemType Directory -Path $oddDir,'C:\Qa\upd' -Force | Out-Null
$src='public class QaHoldMemory{public static void Main(){byte[] b=new byte[230000000];while(true){for(int i=0;i<b.Length;i+=4096)b[i]=1;System.Threading.Thread.Sleep(3000);}}}'
$odd=Join-Path $oddDir 'svchost.exe'; $tmpExe=Join-Path $env:SystemRoot 'Temp\qawintemp.exe'
Add-Type -TypeDefinition $src -OutputAssembly $odd -OutputType WindowsApplication; Copy-Item -LiteralPath $odd -Destination $tmpExe -Force
function Start-Made{ foreach($f in $odd,$tmpExe){ if(-not @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $f }).Count){ Start-Process -FilePath $f -WindowStyle Hidden } } }
function Test-Run([string]$Ver){
    Start-Made; Start-Sleep 5; Invoke-El (Get-El 'Processes'); Start-Sleep 25; $got=@{}
    for($try=0;$try -lt 24;$try++){
        foreach($l in @(Get-Lists $script:Win)){
            $sp=Get-Scroll $l; if($sp){ try{ $sp.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll,[double](10*($try%11))); Start-Sleep 1 }catch{} }
            foreach($r in @(Find-All $l ($TS::Children) $anyRow 'the list of running programs' $script:Pids)){
                $x=''; try{ $x=(@(Get-RowTexts $r) -join ' ') }catch{ continue }; if($x -notmatch '(?i)\b(svchost|qawintemp)\.exe'){ continue }
                try{ Select-Row $r; Start-Sleep 7 }catch{ continue }
                $path=Get-Text 'ExplainPath'; $sub=Get-Text 'ExplainSub'; if($sub -notmatch '(?i)(svchost|qawintemp)\.exe'){ continue }
                $e=Get-El 'EndTask'; $one=[pscustomobject]@{Label=(Get-Text 'ExplainAdviceLabel');Safe=(Get-Text 'ExplainSafe');What=(Get-Text 'ExplainWhat');Close=$(if($e){ [bool]$e.Current.IsEnabled }else{ $false });Sub=$sub;Path=$path}
                $k=$(if($path -match '(?i)\\Qa\\odd\\'){ 'odd' }elseif($path -match '(?i)qawintemp'){ 'temp' }elseif($path -match '(?i)\\System32\\svchost'){ 'real' }else{ 'other '+$path })
                if(($one.What+$one.Safe) -match 'being checked|is checking' -and $try -lt 18){ continue }
                if(-not $got.ContainsKey($k)){ $got[$k]=$one; Say ('RUN {0}: {1}: label "{2}", can be closed there: {3}; "{4}"; what: {5}; safe to close: {6}' -f $Ver,$k,$one.Label,$one.Close,$sub,$one.What,$one.Safe); Save-Picture (('run-{0}-{1}' -f $Ver,$k) -replace '[^A-Za-z0-9.-]+','_') }
            }
        }
        if($got.ContainsKey('odd') -and $got.ContainsKey('temp') -and $got.ContainsKey('real')){ break }; Start-Sleep 3
    }
    foreach($c in @(@('odd','RUN-113','a made-up svchost.exe in C:\Qa\odd'),@('temp','RUN-65','a program in C:\Windows\Temp'))){
        $y=$got[$c[0]]
        if(-not $y){ if($Ver -eq '5.29.0'){ Say ('CONTROL {0} 5.29.0: {1} has no row of its own in the list' -f $c[1],$c[2]) }else{ Result $c[1] $false ('{0} was not found in the list as a row of its own; rows: {1}' -f $c[2],(@($got.Keys) -join ', ')) }; continue }
        Assert-Fix $Ver $c[1] ($y.Label -ne 'Keep' -and $y.Close -and ($y.What+' '+$y.Safe) -notmatch 'Windows needs it|(?<!named like a )[Pp]art of Windows|Runs many small Windows services') ('{0}: label "{1}", can be closed there: {2}; "{3}"; "{4}"' -f $c[2],$y.Label,$y.Close,$y.What,$y.Safe)
    }
    $y=$got['real']; if($Ver -ne '5.29.0'){ Result 'RUN-real' ($y -and $y.Label -eq 'Keep' -and -not $y.Close) ('control: the real svchost.exe: {0}' -f $(if($y){ 'label "'+$y.Label+'", can be closed there: '+$y.Close }else{ 'not found' })) }
}

# ---- SHRED: a folder with one ordinary file and one folder that this account may not open
function Test-Shred([string]$Ver){
    $top=Join-Path ([Environment]::GetFolderPath('MyDocuments')) ('QaShred-'+$Ver); $shut=Join-Path $top 'private'; New-Item -ItemType Directory -Path $shut -Force | Out-Null
    $body=(1..200 | ForEach-Object { "line $_ of a made-up letter" }) -join "`r`n"; [IO.File]::WriteAllText((Join-Path $top 'letter.txt'),$body); $in=Join-Path $shut 'inside.txt'; [IO.File]::WriteAllText($in,$body)
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value; [void](Invoke-Native { icacls.exe $shut /deny ('*'+$sid+':(RX)') })
    $can=$true; try{ [void][IO.Directory]::GetFiles($shut) }catch{ $can=$false }; if($can){ Note ('SHRED {0}: the folder can still be opened, so this shows nothing' -f $Ver); return }
    $t0=Get-Date; Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -ArgumentList '--shred',('"{0}"' -f $top) | Out-Null
    $q=Wait-Box 'YUMRAM - Shredder' 90; if(-not $q){ throw 'the shredder''s question did not open' }
    $ask=Get-BoxText $q; Say ('SHRED {0}: YUMRAM asks: "{1}"' -f $Ver,$ask); Save-Screen "shred-$Ver-1-question"; Push-Box $q '1'; $said=''
    # Q-117 (D-126: the words had no row of their own): the question no longer promises that nothing can ever be recovered, and says that copies in other places stay
    Assert-Fix $Ver 'SHRED-117' ($ask -match 'Copies in other places stay' -and $ask -notmatch '(?i)never be recovered|not with recovery tools') ('the question says that copies in other places stay: {0}; it still says "never be recovered" or "not with recovery tools": {1}' -f ($ask -match 'Copies in other places stay'),($ask -match '(?i)never be recovered|not with recovery tools'))
    for($i=0;$i -lt 45 -and -not $said;$i++){ Start-Sleep 2; $m=Find-Box 'YUMRAM - Shredder'; if($m){ $s=Get-BoxText $m; if($s -and $s -ne $ask){ $said=$s; Save-Screen "shred-$Ver-2-result"; try{ $b=$m.FindFirst($TS::Descendants,(New-Cond $AE::ControlTypeProperty $CT::Button)); Invoke-El $b }catch{} } } }
    foreach($l in @(Get-LogSince $logf $t0 | Where-Object { $_ -match 'Shredder: \d' })){ Say ('LOG '+$l); if(-not $said){ $said=$l } }
    [void](Invoke-Native { icacls.exe $shut /remove:d ('*'+$sid) }); $there=(Test-Path -LiteralPath $in) -and [IO.File]::ReadAllText($in) -ceq $body; $gone=-not (Test-Path -LiteralPath (Join-Path $top 'letter.txt'))
    Say ('SHRED {0}: YUMRAM says: "{1}"; the open file is gone: {2}; the file in the closed folder is still there: {3}' -f $Ver,$said,$gone,$there)
    if(-not $gone -or -not $there){ Note ('SHRED {0}: not the case this test is about' -f $Ver); return }
    Assert-Fix $Ver 'SHRED-60' ($ask -match '(?i)cannot open|could not open' -and $said -match '(?i)not everything was shredded|could not open') ('named before: {0}; named afterwards: {1}' -f ($ask -match '(?i)cannot open|could not open'),($said -match '(?i)not everything was shredded|could not open'))
}

# ---- START: an updater as a start-up entry, and one as a task that also runs every day (a signed program under another name)
$node=@('C:\Program Files\nodejs\node.exe',(Get-Command node.exe -ErrorAction SilentlyContinue).Source | Where-Object { $_ -and (Test-Path $_) })[0]
$upd='C:\Qa\upd\qaupdater.exe'; Copy-Item -LiteralPath $node -Destination $upd -Force
if(-not (Test-Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run')){ New-Item 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Force | Out-Null }   # a fresh Server 2025 has no such key
New-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'QA Tool Updater' -Value ('"{0}" --version' -f $upd) -PropertyType String -Force | Out-Null
Register-ScheduledTask -TaskName 'QA Task Updater' -Action (New-ScheduledTaskAction -Execute $upd -Argument '--version') -Trigger @((New-ScheduledTaskTrigger -AtLogOn),(New-ScheduledTaskTrigger -Daily -At '3am')) -Force | Out-Null
function Test-Start([string]$Ver){
    Invoke-El (Get-El 'Startup'); Start-Sleep 30; $got=@{}
    foreach($round in 1,2){ foreach($at in 0,20,40,60,80,100){ foreach($l in @(Get-Lists $script:Win)){
        $sp=Get-Scroll $l; if($sp){ try{ $sp.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll,[double]$at); Start-Sleep 1 }catch{} }elseif($at){ continue }
        foreach($r in @(Find-All $l ($TS::Children) $anyRow 'the list of start-up apps' $script:Pids)){
            $x=''; try{ $x=(@(Get-RowTexts $r) -join ' ') }catch{ continue }; $k=$(if($x -match 'QA (Tool|Task) Updater'){ $Matches[1] }elseif($x -match 'Node\.js JavaScript Runtime' -and $x -notmatch '\(task\)'){ 'Tool' }else{ '' }); if(-not $k){ continue }; if($got.ContainsKey($k)){ continue }
            try{ Select-Row $r; Start-Sleep 8 }catch{ continue }
            $got[$k]=[pscustomobject]@{Advice=((Get-Text 'ExplainAdvice') -replace '\s+',' ');Effect=((Get-Text 'ExplainEffect') -replace '\s+',' ')}; Say ('START {0}: {1}: advice "{2}"; what turning it off does "{3}"; the row: {4}' -f $Ver,$k,$got[$k].Advice,$got[$k].Effect,$x); Save-Picture "start-$Ver-$k"
        } } } }
    foreach($k in 'Tool','Task'){
        $y=$got[$k]; if(-not $y -or -not $y.Advice){ if($Ver -eq '5.29.0'){ Say "CONTROL START-72-$k 5.29.0: not found" }else{ Result "START-72-$k" $false 'the entry was not found on the page' }; continue }
        $bad=($y.Advice+' '+$y.Effect) -match '(?i)safe to turn off|only saves|turn off \(recommended\)|turn off is fine'; $ok=-not $bad -and $y.Advice -match '(?i)keep it on|leave it on'
        if($k -eq 'Task'){ $ok=$ok -and $y.Effect -match '(?i)whole task off' -and $y.Effect -match '(?i)every day' }
        Assert-Fix $Ver "START-72-$k" $ok ('calls it safe to turn off: {0}; advice "{1}"; effect "{2}"' -f $bad,$y.Advice,$y.Effect)
    }
}

# ---- the window "Find duplicates"
function Open-Dup{
    Invoke-El (Get-El 'DiskCleanup'); Start-Sleep 12; $b=Get-El 'Duplicates'; if(-not $b){ throw 'no button "Find duplicates"' }; Invoke-El $b; Start-Sleep 6
    foreach($p in $script:Pids){ foreach($w in @($AE::RootElement.FindAll($TS::Children,(New-Cond $AE::ProcessIdProperty ([int]$p))))){
        foreach($c in @($w.FindAll($TS::Descendants,(New-Cond $AE::AutomationIdProperty 'Where')))){ $x=$c; $walk=[Windows.Automation.TreeWalker]::ControlViewWalker; while($x -and $x.Current.ControlType -ne $CT::Window){ $x=$walk.GetParent($x) }; if($x){ return $x } } } }
    throw 'the window "Find duplicates" was not found'
}
function Get-In($Root,[string]$Id){ return $Root.FindFirst($TS::Descendants,(New-Cond $AE::AutomationIdProperty $Id)) }
function Search-Dup($W,[string]$Place,[int]$Minutes){
    $c=Get-In $W 'Where'; $p=[Windows.Automation.ExpandCollapsePattern]$c.GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern); $p.Expand(); Start-Sleep 2
    $hit=$null; foreach($i in @($c.FindAll($TS::Descendants,(New-Cond $AE::ControlTypeProperty $CT::ListItem)))){ $nm=[string]$i.Current.Name; if(-not $nm){ $nm=(@(Get-RowTexts $i) -join ' ') }; if($nm -like "$Place*"){ $hit=$i } }
    if(-not $hit){ throw "no choice `"$Place`" in the list" }; Select-Row $hit; Start-Sleep 1; try{ $p.Collapse() }catch{}; Start-Sleep 1
    Invoke-El (Get-In $W 'Scan'); $sw=[Diagnostics.Stopwatch]::StartNew(); Start-Sleep 5; $stopped=$false
    while(-not (Get-In $W 'Scan').Current.IsEnabled){ if($sw.Elapsed.TotalMinutes -ge $Minutes -and -not $stopped){ $stopped=$true; Say ('the search of {0} is stopped after {1} min' -f $Place,$Minutes); Invoke-El (Get-In $W 'Stop') }; if($sw.Elapsed.TotalMinutes -ge $Minutes+4){ throw 'the search did not end' }; Start-Sleep 3 }
    $s=[string](Get-In $W 'Summary').Current.Name; Say ('search of {0}: {1:N0} s, stopped by the test: {2}; "{3}"' -f $Place,$sw.Elapsed.TotalSeconds,$stopped,$s); return (-not $stopped)
}
function Read-Dup($W,[string]$Like){   # name -> ticked, for the rows whose file name fits
    $got=@{}; $tg=[Windows.Automation.TogglePattern]::Pattern
    foreach($at in 0,10,20,35,50,65,80,100){ foreach($l in @(Get-Lists $W)){ $sp=Get-Scroll $l; if($sp){ try{ $sp.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll,[double]$at); Start-Sleep 1 }catch{} }elseif($at){ continue }
        foreach($b in @($l.FindAll($TS::Descendants,(New-Cond $AE::ControlTypeProperty $CT::CheckBox)))){ try{ $nm=[string]$b.Current.Name; if($nm -like $Like){ $got[$nm]=([string]([Windows.Automation.TogglePattern]$b.GetCurrentPattern($tg)).Current.ToggleState -eq 'On') } }catch{} } } }
    return $got
}
function New-Big([string]$Path,[int]$MB,[int]$Seed){ New-Item -ItemType Directory -Path (Split-Path $Path) -Force | Out-Null; $b=New-Object byte[] (1MB); (New-Object Random($Seed)).NextBytes($b); $f=[IO.File]::Create($Path); try{ for($i=0;$i -lt $MB;$i++){ $b[0]=[byte]($i%256); $f.Write($b,0,$b.Length) } }finally{ $f.Dispose() } }

# BIN: a drive of its own (2 GB) whose Recycle Bin holds 100 MB, and one file of 40 MB six times
function New-Drive{
    $vhd=Join-Path $Out 'qa-dup.vhdx'; $dp=Join-Path $Out 'dp.txt'
    [IO.File]::WriteAllText($dp,("create vdisk file=`"$vhd`" maximum=2048 type=expandable`r`nselect vdisk file=`"$vhd`"`r`nattach vdisk`r`ncreate partition primary`r`nformat fs=ntfs quick label=QA`r`nassign letter=Q`r`n"))
    $o=Invoke-Native { diskpart.exe /s $dp }; if(-not (Test-Path 'Q:\')){ throw ('the virtual disk could not be made: '+(($o | Select-Object -Last 3) -join ' ')) }
    $guid=[regex]::Match([string](Get-CimInstance Win32_Volume -Filter "DriveLetter='Q:'").DeviceID,'\{[0-9A-Fa-f-]+\}').Value; $k='HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\BitBucket\Volume\'+$guid; New-Item -Path $k -Force | Out-Null
    New-ItemProperty -Path $k -Name MaxCapacity -Value 100 -PropertyType DWord -Force | Out-Null; New-ItemProperty -Path $k -Name NukeOnDelete -Value 0 -PropertyType DWord -Force | Out-Null
    Say ('drive Q: {0:N0} MB, type {1}, its Recycle Bin is set to 100 MB' -f ((New-Object IO.DriveInfo('Q')).TotalSize/1MB),(New-Object IO.DriveInfo('Q')).DriveType)
}
function Test-Bin([string]$Ver){
    Get-ChildItem 'Q:\' -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch 'System Volume' } | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    for($i=1;$i -le 6;$i++){ New-Big "Q:\Films\copy $i\qabin-$i.bin" 40 7; Start-Sleep -Milliseconds 200 }
    # D-126, an old answer: the Recycle Bin of Q: already holds two things the person deleted earlier (30 MB each, through Windows itself)
    Add-Type -AssemblyName Microsoft.VisualBasic; $early=0
    foreach($i in 1,2){ $f="Q:\Old\earlier-$i.bin"; New-Big $f 30 (10+$i); try{ [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($f,'OnlyErrorDialogs','SendToRecycleBin') }catch{ Say ('BIN {0}: an earlier file could not be put into the Recycle Bin: {1}' -f $Ver,$_.Exception.Message) } }
    $early=@(Get-ChildItem 'Q:\$Recycle.Bin' -Recurse -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Length -eq 30MB }).Count; Say ('BIN {0}: deleted earlier and in the Recycle Bin of Q: before YUMRAM does anything: {1} of 2' -f $Ver,$early)
    $w=Open-Dup; [void](Search-Dup $w 'Whole drive Q:' 6); $t=Read-Dup $w 'qabin-*'; $ticked=@($t.Keys | Where-Object { $t[$_] }).Count; Say ('BIN {0}: {1} copies in the list, {2} ticked' -f $Ver,$t.Count,$ticked)
    $b=Get-In $w 'Remove'; if(-not $b.Current.IsEnabled){ throw 'the button to move them is grey' }; Invoke-El $b
    $q=Wait-Box 'YUMRAM - Find duplicates' 30; if(-not $q){ throw 'the question did not open' }; $ask=Get-BoxText $q; Say ('BIN {0}: YUMRAM asks: "{1}"' -f $Ver,$ask); Save-Screen "bin-$Ver-1-question"; Push-Box $q '1'
    Start-Sleep 5; for($i=0;$i -lt 60 -and -not (Get-In $w 'Scan').Current.IsEnabled;$i++){ Start-Sleep 2 }; Start-Sleep 5; Save-Screen "bin-$Ver-2-result"
    $left=@(Get-ChildItem 'Q:\Films' -Recurse -File -Filter 'qabin-*' -ErrorAction SilentlyContinue).Count; $bin=@(Get-ChildItem 'Q:\$Recycle.Bin' -Recurse -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Length -eq 40MB }).Count
    Say ('BIN {0}: afterwards {1} of 6 stand where they were, {2} are in the Recycle Bin; YUMRAM says "{3}" "{4}"' -f $Ver,$left,$bin,(Get-In $w 'Summary').Current.Name,(Get-In $w 'Details').Current.Name)
    $earlyLeft=@(Get-ChildItem 'Q:\$Recycle.Bin' -Recurse -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Length -eq 30MB }).Count
    if($early -lt 2){ Note ('BIN {0}: the earlier files were not in the Recycle Bin, so the case "it already holds something" shows nothing' -f $Ver) }else{
        Assert-Fix $Ver 'BIN-51-earlier' ($ask -match 'already has' -and $ask -match '(?i)oldest') ('the Recycle Bin already held 2 things: the question says so and that the oldest go for good: {0}; of the 2, still in the Recycle Bin after OK: {1}' -f ($ask -match 'already has' -and $ask -match '(?i)oldest'),$earlyLeft) }
    if($ticked -lt 3 -or $left -eq 6){ Note ('BIN {0}: nothing was moved or too few were ticked, so this shows nothing' -f $Ver) }else{
        Assert-Fix $Ver 'BIN-51-kept' ($left+$bin -eq 6) ('files gone for good: {0}' -f (6-$left-$bin)); Assert-Fix $Ver 'BIN-51-told' ($ask -match 'Recycle Bin of Q:') ('the question speaks of the size of this Recycle Bin: {0}' -f ($ask -match 'Recycle Bin of Q:')) }
    try{ Invoke-El (Get-In $w 'Close') }catch{}; Start-Sleep 3
}
# OTHER: the whole drive C:, with two big copies in somebody else's folder and two in the own one; the biggest stand at the top of the list
function Test-Other([string]$Ver,[int]$Minutes){
    $o='C:\Users\QaOther\Documents'; $m=Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'QaMine'
    if(-not (Test-Path "$o\qadup-other-1.bin")){ New-Big "$o\qadup-other-1.bin" 420 11; Start-Sleep 1; New-Big "$o\more\qadup-other-2.bin" 420 11; New-Big "$m\qadup-mine-1.bin" 400 12; Start-Sleep 1; New-Big "$m\more\qadup-mine-2.bin" 400 12 }
    $w=Open-Dup; $whole=Search-Dup $w 'Whole drive C:' $Minutes; $t=Read-Dup $w 'qadup-*'; Save-Screen "other-$Ver"; Say ('OTHER {0}: {1}' -f $Ver,(@($t.Keys | Sort-Object | ForEach-Object { '{0} ticked: {1}' -f $_,$t[$_] }) -join '; '))
    $mine=@($t.Keys | Where-Object { $_ -like 'qadup-mine*' }).Count; $bad=@($t.Keys | Where-Object { $_ -like 'qadup-other*' -and $t[$_] })
    if($mine -lt 2){ Note ('OTHER {0}: the own two copies are not in the list (whole search: {1}), so it shows nothing about other people''s' -f $Ver,$whole) }else{ Assert-Fix $Ver 'OTHER-53' (-not $bad.Count) ('files of somebody else that are ticked: {0}; the own newer copy is ticked: {1}' -f $bad.Count,(@($t.Keys | Where-Object { $_ -like 'qadup-mine*' -and $t[$_] }).Count -eq 1)) }
    try{ Invoke-El (Get-In $w 'Close') }catch{}; Start-Sleep 3
}
function Invoke-Case([string]$Name,[string]$Ver,[scriptblock]$Do){ try{ & $Do }catch{ $m=('error: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); Save-Screen "$Name-$Ver-error"; if($Ver -eq '5.29.0'){ Note "$Name $Ver $m" }else{ Result $Name $false $m }; try{ Stop-Yum; Start-Yum }catch{ Say ('YUMRAM did not start again: '+$_.Exception.Message) } } }

try{
    if(-not $Only){ New-Drive }
    foreach($r in @(@('5.29.0',$old,12),@('new',$Setup,20))){
        $ver=$r[0]; $mins=[int]$r[2]; Stop-Yum; Install-Qa $r[1]; if($ver -eq '5.29.0'){ Set-Config @{ClamAutoUpdate=$false} }; Start-Yum
        if($Only -eq "StartRun"){ Invoke-Case "START" $ver { Test-Start $ver }; Invoke-Case "RUN" $ver { Test-Run $ver }; continue }
        Invoke-Case 'START' $ver { Test-Start $ver }; Invoke-Case 'SHRED' $ver { Test-Shred $ver }; Invoke-Case 'BIN' $ver { Test-Bin $ver }; Invoke-Case 'RUN' $ver { Test-Run $ver }; Invoke-Case 'OTHER' $ver { Test-Other $ver $mins }
    }
}catch{ Result 'WHOLE' $false ('error: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); Save-Screen 'error' }
Say ('pictures: {0}, not looked at yet' -f @(Get-ChildItem $pics).Count); Stop-Yum; Finish
