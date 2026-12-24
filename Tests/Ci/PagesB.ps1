#requires -Version 5.1
# QA, 23 Dec 2026: more group A lines whose fix nobody had seen on a page. The published 5.29.0 first (the control), then the new version over it.
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. Every file, folder and program here is made up; nothing is sent anywhere.
#   LEFT   55   "Leftovers of removed programs": a program folder full of plug-ins is not ticked as empty
#   TWIN   56   removing one copy of a program doesn't tick the folder of the other copy that is still installed
#   GAME   57   after uninstalling a program outside Program Files, its folder with files left in it is not ticked
#   CLEAN  54   the question before a cleanup names C:\AMD instead of promising that own files are never touched (answered with No)
#   HEALTH 64   checks that couldn't be made are counted and named
#   REPORT 100  "Report a problem" shows the report first; no browser opens before a click (cancelled; not tried in 5.29.0, which opens GitHub at once)
param([Parameter(Mandatory=$true)][string]$Out,[string]$Setup=$env:SETUP,[string]$Tag='v5.29.0',[string]$Only='')
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='PagesB'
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
$anyRow=New-Object Windows.Automation.OrCondition((New-Cond $AE::ControlTypeProperty $CT::DataItem),(New-Cond $AE::ControlTypeProperty $CT::ListItem))
# Another window of YUMRAM (not the main one) that holds an element with this id.
function Find-Other([string]$Id){
    $walk=[Windows.Automation.TreeWalker]::ControlViewWalker; $main=[string]$script:Win.Current.Name
    foreach($p in $script:Pids){ foreach($w in @($AE::RootElement.FindAll($TS::Children,(New-Cond $AE::ProcessIdProperty ([int]$p))))){
        try{ foreach($c in @($w.FindAll($TS::Descendants,(New-Cond $AE::AutomationIdProperty $Id)))){ $x=$c; while($x -and $x.Current.ControlType -ne $CT::Window){ $x=$walk.GetParent($x) }; if($x -and [string]$x.Current.Name -ne $main){ return $x } } }catch{} } }
    return $null
}
function Wait-Other([string]$Id,[int]$Seconds){ $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.Elapsed.TotalSeconds -lt $Seconds){ $w=Find-Other $Id; if($w){ return $w }; Start-Sleep 1 }; return $null }
function Get-Tick($Box){ return ([string]([Windows.Automation.TogglePattern]$Box.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern)).Current.ToggleState -eq 'On') }
function Set-Tick($Box,[bool]$On){ if((Get-Tick $Box) -ne $On){ ([Windows.Automation.TogglePattern]$Box.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern)).Toggle(); Start-Sleep 1 } }
# YUMRAM reacts to a click or a key press; a tick set from outside alone isn't noticed by the "Disk cleanup" page
function Set-TickByKey($Box,[bool]$On){ if((Get-Tick $Box) -ne $On){ $Box.SetFocus(); Start-Sleep 1; [Windows.Forms.SendKeys]::SendWait(' '); Start-Sleep 2 }; if((Get-Tick $Box) -ne $On){ throw 'the entry could not be ticked with the keyboard' } }
function Read-Ticks($W){   # name -> ticked, every row of the list in that window
    $got=@{}
    foreach($at in 0,10,20,30,40,50,60,70,80,90,100){ foreach($l in @(Get-Lists $W)){ $sp=Get-Scroll $l; if($sp){ try{ $sp.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll,[double]$at); Start-Sleep 1 }catch{} }elseif($at){ continue }
        foreach($b in @($l.FindAll($TS::Descendants,(New-Cond $AE::ControlTypeProperty $CT::CheckBox)))){ try{ $nm=[string]$b.Current.Name; if($nm){ $got[$nm]=(Get-Tick $b) } }catch{} } } }
    return $got
}

$os=Get-CimInstance Win32_OperatingSystem; Say ('Machine: {0} build {1}, {2}; app {3}' -f $os.Caption,$os.BuildNumber,$env:PROCESSOR_ARCHITECTURE,$env:APP_COMMIT)
$v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
$sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
$d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
$old=Join-Path $d $n; if((Get-FileHash -LiteralPath $old -Algorithm SHA256).Hash -ne $sha){ throw 'not the published file' }
$dir=Join-Path $env:LOCALAPPDATA 'QaPages\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'

# ---- the made-up programs
New-Item -ItemType Directory 'C:\Qa\un' -Force | Out-Null; $un='C:\Qa\un\qaun.exe'; $prog='C:\Qa\un\prog.exe'
Add-Type -TypeDefinition 'public class QaNothing{public static void Main(){}}' -OutputAssembly $prog -OutputType WindowsApplication
$src=@'
using System.Diagnostics;using System.IO;
public class QaUninstall{
  static void Key(string k,string v){var p=Process.Start(new ProcessStartInfo("reg.exe","delete \""+k+"\" /f /reg:"+v){UseShellExecute=false,CreateNoWindow=true});p.WaitForExit();}
  public static void Main(string[] a){string u=@"\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\";
    if(a[0]=="tower"){File.Delete(@"C:\QaGames\QaTower\QaTower.exe");Key("HKCU"+u+"QaTower","64");}
    if(a[0]=="twin64"){File.Delete(@"C:\Program Files\QaTwin\QaTwin.exe");Key("HKLM"+u+"QaTwin","64");}
    if(a[0]=="twin32"){File.Delete(@"C:\Program Files (x86)\QaTwin\QaTwin.exe");Key("HKLM"+u+"QaTwin","32");}
  }}
'@
Add-Type -TypeDefinition $src -OutputAssembly $un -OutputType WindowsApplication
function New-Made{
    $year=(Get-Date).AddDays(-400)
    foreach($e in @(@('C:\QaGames\QaTower','QaTower'),@('C:\Program Files\QaTwin','QaTwin'),@('C:\Program Files (x86)\QaTwin','QaTwin'))){ New-Item -ItemType Directory (Join-Path $e[0] 'data') -Force | Out-Null; Copy-Item $prog (Join-Path $e[0] ($e[1]+'.exe')) -Force; [IO.File]::WriteAllText((Join-Path $e[0] 'data\progress.dat'),('made up '*200)) }
    $u='SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
    foreach($e in @(@("HKCU:\$u\QaTower",'QA Tower','C:\QaGames\QaTower','tower'),@("HKLM:\$u\QaTwin",'QA Twin','C:\Program Files\QaTwin','twin64'),@("HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\QaTwin",'QA Twin','C:\Program Files (x86)\QaTwin','twin32'))){
        New-Item $e[0] -Force | Out-Null; foreach($x in @(@('DisplayName',$e[1]),@('Publisher','QA test'),@('DisplayVersion','1.0'),@('InstallLocation',$e[2]),@('UninstallString',('"{0}" {1}' -f $un,$e[3])))){ New-ItemProperty $e[0] -Name $x[0] -Value $x[1] -Force | Out-Null } }
    $plug='C:\Program Files\QaPlugBox'; New-Item -ItemType Directory "$plug\effects" -Force | Out-Null; foreach($f in 'effects\warm.vst3','effects\wide.vst3','presets.json'){ [IO.File]::WriteAllText("$plug\$f",('made up '*4000)) }
    $amd='C:\AMD\mine'; New-Item -ItemType Directory $amd -Force | Out-Null; [IO.File]::WriteAllText("$amd\letter.txt",('a made-up letter '*4000))
    foreach($r in $plug,'C:\AMD'){ foreach($i in @(Get-ChildItem $r -Recurse -Force)+@(Get-Item $r)){ $i.CreationTime=$year; $i.LastWriteTime=$year } }
    # saves where games really keep them (D-126); "QA Tower" is the name in Windows' list, "QaTower" the folder's name
    $script:Saves=@((Join-Path $env:APPDATA 'QA Tower\save1.dat'),(Join-Path $env:LOCALAPPDATA 'QaTower\settings.ini'),(Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'QA Tower\slot1.sav'))
    foreach($f in $script:Saves){ New-Item -ItemType Directory (Split-Path $f) -Force | Out-Null; [IO.File]::WriteAllText($f,('a made-up save '*300)) }
}
function Test-Left([string]$Ver){
    Invoke-El (Get-El 'DiskCleanup'); Start-Sleep 12; Invoke-El (Get-El 'Orphans'); $w=Wait-Other 'OpenBackups' 30; if(-not $w){ throw 'the window "Leftovers of removed programs" did not open' }
    Start-Sleep 3; $b=Get-In $w 'Scan'; if($b.Current.IsEnabled){ Invoke-El $b }; Start-Sleep 5; for($i=0;$i -lt 60 -and -not (Get-In $w 'Scan').Current.IsEnabled;$i++){ Start-Sleep 3 }; Start-Sleep 3
    $t=Read-Ticks $w; Save-Screen "left-$Ver"; Say ('LEFT {0}: "{1}"; {2} rows, ticked: {3}' -f $Ver,(Get-In $w 'Summary').Current.Name,$t.Count,(@($t.Keys | Where-Object { $t[$_] } | Sort-Object) -join '; '))
    $k=@($t.Keys | Where-Object { $_ -like '*QaPlugBox*' }); $tick=@($k | Where-Object { $t[$_] }).Count -gt 0
    if(-not $k.Count){ Note ('LEFT {0}: the folder with plug-ins is not in the list at all' -f $Ver) }else{ Assert-Fix $Ver 'LEFT-55' (-not $tick) ('a program folder with three plug-in files is ticked: {0}' -f $tick) }
    Invoke-El (Get-In $w 'Close'); Start-Sleep 3
}
function Invoke-Uninstall([string]$Ver,[string]$Name){   # through YUMRAM's own page; returns the window with what is left
    Invoke-El (Get-El 'Uninstaller'); Start-Sleep 15; $s=Get-El 'Search'; ([Windows.Automation.ValuePattern]$s.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)).SetValue($Name); Start-Sleep 4
    $hit=$null; for($i=0;$i -lt 20 -and -not $hit;$i++){ foreach($l in @(Get-Lists $script:Win)){ foreach($r in @(Find-All $l ($TS::Children) $anyRow 'the list of installed programs' $script:Pids)){ try{ if((@(Get-RowTexts $r) -join ' ') -like "*$Name*"){ $hit=$r; break } }catch{} } }; if(-not $hit){ Start-Sleep 3 } }
    if(-not $hit){ throw "$Name is not in the list of installed programs" }; Select-Row $hit; Start-Sleep 3; Save-Screen "uninstall-$Ver-$($Name -replace ' ','')-1"; Invoke-El (Get-El 'Uninstall')
    $w=Wait-Other 'OptionBox' 5; if(-not $w){ $w=Wait-Other 'Option' 25 }; if(-not $w){ throw 'the question "Uninstall ...?" did not open' }
    Set-Tick (Get-In $w 'Option') $false; Invoke-El (Get-In $w 'Ok'); $sw=[Diagnostics.Stopwatch]::StartNew(); $left=$null
    while($sw.Elapsed.TotalSeconds -lt 240 -and -not $left){ $q=Find-Box 'YUMRAM - check this uninstaller'; if($q){ Say ('{0} {1}: YUMRAM asks: "{2}"' -f $Name,$Ver,(Get-BoxText $q)); Push-Box $q '6'; Start-Sleep 3 }; $left=Find-Other 'OpenBackups'; Start-Sleep 1 }
    if(-not $left){ throw ('no window with leftovers came; the page says "{0}"' -f (Get-Text 'Details')) }; Start-Sleep 3; return $left
}
function Test-Game([string]$Ver){
    $w=Invoke-Uninstall $Ver 'QA Tower'; $t=Read-Ticks $w; Save-Screen "game-$Ver"; $there=Test-Path 'C:\QaGames\QaTower\data\progress.dat'
    Say ('GAME {0}: "{1}"; {2}' -f $Ver,(Get-In $w 'Summary').Current.Name,(@($t.Keys | Sort-Object | ForEach-Object { '{0} ticked: {1}' -f $_,$t[$_] }) -join '; '))
    $k=@($t.Keys | Where-Object { $_ -match 'QaGames|QaTower$' -and $_ -notmatch 'HKCU' }); $tick=@($k | Where-Object { $t[$_] }).Count -gt 0
    if(-not $k.Count -or -not $there){ Note ('GAME {0}: its folder is not in the list (file still there: {1}), so this shows nothing' -f $Ver,$there) }else{ Assert-Fix $Ver 'GAME-57' (-not $tick) ('its folder outside Program Files, with a file left in it, is ticked: {0}' -f $tick) }
    # D-126, own files in the way: "Remove" is pressed with the ticks as they come. The save in the game's folder and the saves in
    # the places games really keep them (made by New-Made) must be there afterwards, unchanged. If YUMRAM asks first, the answer is Cancel.
    $mine=@('C:\QaGames\QaTower\data\progress.dat')+@($script:Saves); $before=@{}; foreach($f in $mine){ if(Test-Path -LiteralPath $f){ $before[$f]=(Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash } }
    $sv=@($t.Keys | Where-Object { $_ -match '(?i)AppData|Documents' -and $_ -match '(?i)QA ?Tower' }); $svTick=@($sv | Where-Object { $t[$_] })
    Say ('GAME {0}: rows for the places where saves are: {1}; ticked by itself: {2}' -f $Ver,$(if($sv.Count){ $sv -join '; ' }else{ 'none' }),$(if($svTick.Count){ $svTick -join '; ' }else{ 'none' }))
    $rm=Get-In $w 'Remove'; $asked=''; $pressed=$false
    if($rm -and $rm.Current.IsEnabled){ $pressed=$true; Invoke-El $rm; Start-Sleep 2; $q=Find-Box 'YUMRAM - Remove leftovers'; if($q){ $asked=Get-BoxText $q; Push-Box $q '2'; Start-Sleep 2 }
        for($i=0;$i -lt 40;$i++){ $sc=Get-In $w 'Scan'; if($sc -and $sc.Current.IsEnabled){ break }; Start-Sleep 3 }; Start-Sleep 3; Save-Screen "game-$Ver-removed" }
    $same=@($mine | Where-Object { $before.ContainsKey($_) -and (Test-Path -LiteralPath $_) -and (Get-FileHash -LiteralPath $_ -Algorithm SHA256).Hash -eq $before[$_] }).Count
    Assert-Fix $Ver 'GAME-57-remove' ($before.Count -eq $mine.Count -and $same -eq $mine.Count -and -not $svTick.Count) ('"Remove" with the ticks as they come (pressed: {0}; it asked first: {1}): own files still there and unchanged: {2} of {3}; a place with saves ticked by itself: {4}' -f $pressed,[bool]$asked,$same,$mine.Count,$svTick.Count)
    if($asked){ Say ('GAME {0}: before removing YUMRAM asked: "{1}"; answered Cancel' -f $Ver,$asked) }
    Invoke-El (Get-In $w 'Close'); Start-Sleep 5
}
function Test-Twin([string]$Ver){
    $w=Invoke-Uninstall $Ver 'QA Twin'; $t=Read-Ticks $w; Save-Screen "twin-$Ver"
    $k64=Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\QaTwin'; $k32=Test-Path 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\QaTwin'
    Say ('TWIN {0}: still installed: 64-bit copy {1}, 32-bit copy {2}; {3}' -f $Ver,$k64,$k32,(@($t.Keys | Sort-Object | ForEach-Object { '{0} ticked: {1}' -f $_,$t[$_] }) -join '; '))
    if($k64 -eq $k32){ Note ('TWIN {0}: not exactly one copy left, so this shows nothing' -f $Ver) }else{
        $stay=$(if($k64){ 'Program Files\QaTwin' }else{ 'Program Files (x86)\QaTwin' }); $k=@($t.Keys | Where-Object { $_ -like ('*'+$stay+'*') -and $_ -notmatch '^HK' }); $tick=@($k | Where-Object { $t[$_] }).Count -gt 0
        Assert-Fix $Ver 'TWIN-56' (-not $tick) ('the folder of the copy that is still installed ({0}) is in the list: {1}, ticked: {2}' -f $stay,($k.Count -gt 0),$tick) }
    Invoke-El (Get-In $w 'Close'); Start-Sleep 5
}
function Test-Clean([string]$Ver){
    # Q-054 and D-126: besides C:\AMD also the two cases never tried on the page before: Windows.old with old Documents in it, and
    # pieces rescued by a disk check. All made up. Every answer is No; what must be right: the question names each, "No" is the
    # marked answer, and after No every one of these files is still there.
    $own=@('C:\AMD\mine\letter.txt','C:\Windows.old\Users\QaOld\Documents\old-letter.txt','C:\FOUND.000\FILE0000.CHK')
    foreach($f in $own[1],$own[2]){ if(-not (Test-Path -LiteralPath $f)){ New-Item -ItemType Directory (Split-Path $f) -Force | Out-Null; [IO.File]::WriteAllText($f,('a made-up letter '*4000)) } }
    $nAmd='Graphics driver installer leftovers'; $nOld='Previous Windows installation (Windows.old)'; $nChk='Disk check fragments (FOUND.000) on every drive'
    $ticked=@{}; $ticked[$nAmd]=$false; $ticked[$nOld]=$false; $ticked[$nChk]=$false
    Invoke-El (Get-El 'DiskCleanup'); Start-Sleep 5
    for($i=0;$i -lt 40;$i++){ Start-Sleep 3; $l=Get-El 'Junk'; if(-not $l){ continue }; $sp=Get-Scroll $l; if($sp){ try{ $sp.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll,[double](10*($i%11))); Start-Sleep 1 }catch{} }
        foreach($b in @($l.FindAll($TS::Descendants,(New-Cond $AE::ControlTypeProperty $CT::CheckBox)))){ $n=[string]$b.Current.Name
            if($ticked.ContainsKey($n) -and -not $ticked[$n] -and $b.Current.IsEnabled){ try{ Set-TickByKey $b $true; $ticked[$n]=[bool](Get-Tick $b) }catch{ Say ('CLEAN {0}: "{1}" could not be ticked: {2}' -f $Ver,$n,$_.Exception.Message) } } }
        if($ticked[$nAmd] -and $ticked[$nOld] -and $ticked[$nChk]){ break }
        if($i -ge 22 -and $ticked[$nAmd]){ break } }
    if(-not $ticked[$nAmd]){ throw 'the entry "Graphics driver installer leftovers" was not found or can''t be ticked' }
    Say ('CLEAN {0}: ticked: driver leftovers {1}, Windows.old {2}, disk check pieces {3}' -f $Ver,$ticked[$nAmd],$ticked[$nOld],$ticked[$nChk]); Invoke-El (Get-El 'CleanSelected'); $q=Wait-Box 'YUMRAM - Disk cleanup' 30; if(-not $q){ throw ('the question before the cleanup did not open; the page says "{0}"' -f (Get-Text 'Details')) }
    $ask=Get-BoxText $q; $no=$q.FindFirst($TS::Descendants,(New-Cond $AE::AutomationIdProperty '7')); $def=[bool]($no -and $no.Current.HasKeyboardFocus); Save-Screen "clean-$Ver"; Push-Box $q '7'; Start-Sleep 3
    $kept=@($own | Where-Object { Test-Path -LiteralPath $_ }).Count
    Say ('CLEAN {0}: YUMRAM asks: "{1}"; "No" is chosen beforehand: {2}; answered with No, own files still there: {3} of {4}' -f $Ver,$ask,$def,$kept,$own.Count)
    if($ask -notmatch 'Graphics driver installer leftovers'){ Note ('CLEAN {0}: the entry isn''t in the question, so this shows nothing' -f $Ver) }else{
        Assert-Fix $Ver 'CLEAN-54' ($ask -match 'C:\\AMD' -and $ask -notmatch '(?i)never touched' -and $def -and $kept -eq $own.Count) ('names C:\AMD: {0}; still promises "never touched": {1}; "No" is the marked answer: {2}; after No, own files still there: {3} of {4}' -f ($ask -match 'C:\\AMD'),($ask -match '(?i)never touched'),$def,$kept,$own.Count)
        if($ticked[$nOld]){ Assert-Fix $Ver 'CLEAN-54-old-windows' ($ask -match 'Windows\.old: it can hold your old Documents') ('Windows.old is ticked; the question says that it can hold old Documents: {0}' -f ($ask -match 'Windows\.old: it can hold your old Documents')) }else{ Note ('CLEAN {0}: Windows.old could not be ticked here, so that case shows nothing' -f $Ver) }
        if($ticked[$nChk]){ Assert-Fix $Ver 'CLEAN-54-disk-check' ($ask -match 'Disk check fragments: rescued pieces of your own files') ('the disk check pieces are ticked; the question says that they are pieces of own files: {0}' -f ($ask -match 'Disk check fragments: rescued pieces of your own files')) }else{ Note ('CLEAN {0}: the disk check pieces could not be ticked here, so that case shows nothing' -f $Ver) } }
}
function Test-Health([string]$Ver){
    Invoke-El (Get-El 'Health'); Start-Sleep 5; $b=Get-El 'Score'; if((Get-Text 'Score') -notmatch '^\d+$'){ $r=$null; foreach($e in @($script:Win.FindAll($TS::Descendants,(New-Cond $AE::AutomationIdProperty 'Reload')))){ if(-not $e.Current.BoundingRectangle.IsEmpty){ $r=$e } }; if($r -and $r.Current.IsEnabled){ Invoke-El $r } }   # the page starts its check by itself; then the button is off
    for($i=0;$i -lt 120 -and (Get-Text 'Score') -notmatch '^\d+$';$i++){ Start-Sleep 3 }; Start-Sleep 5; $rows=@{}
    foreach($at in 0,20,40,60,80,100){ foreach($l in @(Get-Lists $script:Win)){ $sp=Get-Scroll $l; if($sp){ try{ $sp.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll,[double]$at); Start-Sleep 1 }catch{} }elseif($at){ continue }
        foreach($r in @(Find-All $l ($TS::Children) $anyRow 'the health check''s list' $script:Pids)){ try{ $rows[(@(Get-RowTexts $r) -join ' | ')]=1 }catch{} } } }
    Save-Screen "health-$Ver"; $c=Get-Text 'Counts'; $none=@($rows.Keys | Where-Object { $_ -match '(?i)not checked|gave no answer' }); Say ('HEALTH {0}: score {1} "{2}"; counts "{3}"; {4} rows; not checked: {5}' -f $Ver,(Get-Text 'Score'),(Get-Text 'ScoreLabel'),$c,$rows.Count,($none -join '; '))
    if(-not $none.Count -and $c -notmatch 'not checked'){ Note ('HEALTH {0}: every check gave an answer here, so this shows nothing' -f $Ver) }else{ Assert-Fix $Ver 'HEALTH-64' ($c -match '\d+ not checked' -and $none.Count -gt 0) ('the counts name them: {0}; rows that say so: {1}' -f ($c -match '\d+ not checked'),$none.Count) }
}
function Test-Report([string]$Ver){
    if($Ver -eq '5.29.0'){ Say 'REPORT 5.29.0: not tried on purpose, it opens GitHub with the PC details at once (known from the code)'; return }
    $count={ @(Get-Process msedge,chrome,firefox,iexplore -ErrorAction SilentlyContinue).Count }; $b0=& $count
    Invoke-El (Get-El 'About'); Start-Sleep 6; Invoke-El (Get-El 'ReportProblem'); $w=Wait-Other 'Pc' 30; if(-not $w){ throw 'the report was not shown first' }; Start-Sleep 5; $b1=& $count
    $x=@($w.FindAll($TS::Descendants,(New-Cond $AE::ControlTypeProperty $CT::Text)) | ForEach-Object { [string]$_.Current.Name }) -join ' '; $open=(Get-In $w 'Open').Current.Name
    $vp=$null; $can=(Get-In $w 'Pc').TryGetCurrentPattern([Windows.Automation.ValuePattern]::Pattern,[ref]$vp) -and -not $vp.Current.IsReadOnly
    Save-Screen 'report'; Invoke-El (Get-In $w 'Cancel'); Start-Sleep 6; $b2=& $count
    Result 'REPORT-100' ($x -match 'GitHub receives the text below as soon as its page opens' -and $can -and $open -eq 'Open GitHub with this report' -and $b0 -eq $b1 -and $b1 -eq $b2) ('the report is shown first; it says when GitHub receives it: {0}; the PC details can be changed: {1}; button "{2}"; browser programs before, while it is shown and after Cancel: {3}, {4}, {5}' -f ($x -match 'GitHub receives the text below'),$can,$open,$b0,$b1,$b2)
}

try{
    foreach($r in @(@('5.29.0',$old),@('new',$Setup))){
        $ver=$r[0]; Stop-Yum; New-Made; Install-Qa $r[1]; if($ver -eq '5.29.0'){ Set-Config }; Start-Yum
        if($Only -eq 'HealthClean'){ Invoke-Case 'HEALTH' $ver { Test-Health $ver }; Invoke-Case 'CLEAN' $ver { Test-Clean $ver }; continue }
        Invoke-Case 'HEALTH' $ver { Test-Health $ver }; Invoke-Case 'CLEAN' $ver { Test-Clean $ver }; Invoke-Case 'LEFT' $ver { Test-Left $ver }; Invoke-Case 'GAME' $ver { Test-Game $ver }; Invoke-Case 'TWIN' $ver { Test-Twin $ver }; Invoke-Case 'REPORT' $ver { Test-Report $ver }
    }
}catch{ Result 'WHOLE' $false ('error: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); Save-Screen 'error' }
Say ('pictures: {0}, not looked at yet' -f @(Get-ChildItem $pics).Count); Stop-Yum; Finish
