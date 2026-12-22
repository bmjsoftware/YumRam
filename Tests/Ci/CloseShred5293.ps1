#requires -Version 5.1
# QA, 22 Dec 2026 (Q-059 and Q-052): two places where a person can lose own work or files without having been told.
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. The program and the files are made here; nothing of a person's is touched.
#   CLOSE  "Close program..." on What's running, for a program that asks "Save changes?": does YUMRAM wait for the answer, or say that
#          the program is asking? Control: the same program without unsaved work closes and YUMRAM says so.
#   SHRED  a file with a second name on the drive (hard link) is shredded the way the right-click entry does it: is the file under
#          the second name still whole, or was the person told? Control: the shredded file is gone, an ordinary copy is whole.
# Needs GuardStatus5290.ps1 and SecurityPage5293.ps1 next to it (the checked reader and the start/stop helpers).
param(
    [Parameter(Mandatory=$true)][string]$Out,
    [string]$Setup='',[string]$SetupSha='',[string]$Tag='v5.29.0',[string]$Version=''
)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='CloseShred'
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0; $script:Notes=0

function Import-From([string]$File,[string[]]$Names,[switch]$Types){
    $f=Join-Path $PSScriptRoot $File; $tk=$null; $er=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($f,[ref]$tk,[ref]$er); if($er.Count){ throw "$File does not parse" }
    $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
    foreach($n in $Names){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n in $File" }; $x.Extent.Text }
    if($Types){ foreach($l in [IO.File]::ReadAllLines($f)){ if($l -match '^Add-Type '){ $l } } }
}
foreach($t in @(Import-From 'GuardStatus5290.ps1' @('Say','Result','Invoke-Native','Read-LogShared','Get-LogSince','Get-YumProcs','Get-WindowAnswer','Find-All','Move-Pointer','Move-PointerToTaskbar','Find-SecurityButton','Get-AllNames') -Types)){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SecurityPage5293.ps1' @('Note','Finish','Set-Config','Stop-Yum','Start-Yum','Get-El','Invoke-El','Save-Picture'))){ . ([scriptblock]::Create($t)) }
Add-Type -AssemblyName System.Drawing
$pics=Join-Path $Out 'pictures'; New-Item -ItemType Directory -Path $pics -Force | Out-Null

# ---- the setup: a kept file with its checksum, or the published one checked against the release
if($Setup){
    if($SetupSha -notmatch '^[0-9a-fA-F]{64}$'){ throw 'a kept setup needs -SetupSha' }
    $h=(Get-FileHash -LiteralPath $Setup -Algorithm SHA256).Hash; if($h -ne $SetupSha){ throw "not the expected setup ($h)" }; $v=$Version; $src='kept file, checksum right'
} else {
    $v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
    $d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $Setup=Join-Path $d $n; $h=(Get-FileHash -LiteralPath $Setup -Algorithm SHA256).Hash; if($h -ne $sha){ throw 'not the published file' }; $src='published (equals the release digest)'
}
$os=Get-CimInstance Win32_OperatingSystem
Say ('Machine: {0} build {1}; CloseShred; YUMRAM {2}, setup SHA-256 {3}, {4}' -f $os.Caption,$os.BuildNumber,$v,$h.ToLowerInvariant(),$src)
$dir=Join-Path $env:LOCALAPPDATA 'QaCloseShred\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'; $cfgFile=Join-Path $dir 'config.json'
$p=Start-Process -FilePath $Setup -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
if($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw ('setup exit {0}' -f $p.ExitCode) }

Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
$A=[Windows.Automation.AutomationElement]; $TS=[Windows.Automation.TreeScope]; $CT=[Windows.Automation.ControlType]
function New-Cond($Property,$Value){ New-Object Windows.Automation.PropertyCondition($Property,$Value) }
# 22 Dec, second run: a question that belongs to the made program hangs under that program's window, not under the desktop.
function Find-Dialog([string]$Title){ $c=New-Cond $A::NameProperty $Title; $q=$null; if($Title -like 'QaNote *'){ try{ $n=$A::RootElement.FindFirst($TS::Children,(New-Cond $A::NameProperty 'QaNote')); if($n){ $q=$n.FindFirst($TS::Descendants,$c) } }catch{} }; if($q){ return $q }; try{ $q=$A::RootElement.FindFirst($TS::Children,$c) }catch{}; if(-not $q){ try{ $q=$script:Win.FindFirst($TS::Descendants,$c) }catch{} }; return $q }
function Wait-Dialog([string]$Title,[int]$Seconds){ $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.Elapsed.TotalSeconds -lt $Seconds){ $q=Find-Dialog $Title; if($q){ return $q }; Start-Sleep -Milliseconds 200 }; return $null }
function Get-DialogText($Dialog){ return ((@($Dialog.FindAll($TS::Descendants,(New-Cond $A::ControlTypeProperty $CT::Text)) | ForEach-Object { [string]$_.Current.Name }) -join ' ') -replace '\s+',' ').Trim() }
function Push-Button($Dialog,[string]$Id){ $b=$Dialog.FindFirst($TS::Descendants,(New-Cond $A::AutomationIdProperty $Id)); if(-not $b){ throw "no button $Id" }; Invoke-El $b }
function Save-Screen([string]$Name){ Add-Type -AssemblyName System.Windows.Forms; $r=[Windows.Forms.Screen]::PrimaryScreen.Bounds; $b=New-Object Drawing.Bitmap($r.Width,$r.Height); $g=[Drawing.Graphics]::FromImage($b); try{ $g.CopyFromScreen(0,0,0,0,$b.Size); $b.Save((Join-Path $pics "$Name.png")) }finally{ $g.Dispose(); $b.Dispose() } }

# ---- the program: a window with unsaved text that asks before it closes; 700 MB, so that it stands at the top of the list
$csc=Join-Path $env:windir 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'; $made=Join-Path $env:SystemDrive 'QaProgram'; New-Item -ItemType Directory -Path $made -Force | Out-Null
$note=Join-Path $made 'QaNote.exe'; $saved=Join-Path $made 'saved.txt'
[IO.File]::WriteAllText((Join-Path $made 'note.cs'),'using System; using System.Drawing; using System.IO; using System.Windows.Forms; class Note : Form { static byte[][] held = new byte[7][]; bool ask; string file; protected override bool ShowWithoutActivation { get { return true; } } Note(bool a, string f) { ask = a; file = f; Text = "QaNote"; Size = new Size(420, 200); StartPosition = FormStartPosition.Manual; Location = new Point(20, 20); Controls.Add(new TextBox { Multiline = true, Dock = DockStyle.Fill, Text = "Three hours of work, not saved yet." }); FormClosing += (s, e) => { if (!ask) return; var r = MessageBox.Show(this, "Save changes?", "QaNote asks", MessageBoxButtons.YesNoCancel); if (r == DialogResult.Cancel) e.Cancel = true; if (r == DialogResult.Yes) File.WriteAllText(file, "saved"); }; } [STAThread] static void Main(string[] a) { for (int i = 0; i < held.Length; i++) { held[i] = new byte[100 * 1024 * 1024]; for (int k = 0; k < held[i].Length; k += 4096) held[i][k] = 1; } Application.Run(new Note(a[0] == "ask", a[1])); GC.KeepAlive(held); } }')
$o=Invoke-Native { & $csc /nologo /platform:x64 /target:winexe "/out:$note" (Join-Path $made 'note.cs') }; if(-not (Test-Path -LiteralPath $note)){ throw ('the program could not be made: '+($o -join ' ')) }

function Close-WithYumram([string]$Case,[string]$Mode){
    # What a person does: What's running, pick the program, "Close program...", "Yes". Returns what appeared, and when.
    $p=Start-Process -FilePath $note -ArgumentList $Mode,('"{0}"' -f $saved) -PassThru; Start-Sleep 10; Invoke-El (Get-El 'Processes'); $row=$null
    for($i=0;$i -lt 24 -and -not $row;$i++){
        Start-Sleep 5; $list=Get-El 'Items'; if(-not $list){ continue }
        $x=$list.FindFirst($TS::Descendants,(New-Cond $A::NameProperty 'QaNote')); $w=[Windows.Automation.TreeWalker]::ControlViewWalker
        while($x -and $x.Current.ControlType -ne $CT::DataItem -and $x.Current.ControlType -ne $CT::ListItem){ $x=$w.GetParent($x) }; $row=$x
    }
    if(-not $row){ throw 'the program did not appear in the list within 2 min' }
    ([Windows.Automation.SelectionItemPattern]$row.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern)).Select(); Start-Sleep 3; Save-Picture "$Case-1-list"
    $b=Get-El 'EndTask'; if(-not $b -or -not $b.Current.IsEnabled){ throw '"Close program" is not there or grey' }; Invoke-El $b
    $q=Wait-Dialog 'YUMRAM - End Task' 20; if(-not $q){ throw 'the first question did not open' }; Say ('{0}: YUMRAM asks: "{1}"' -f $Case,(Get-DialogText $q)); Save-Screen "$Case-2-question"; Push-Button $q '6'
    $sw=[Diagnostics.Stopwatch]::StartNew(); $asks=-1.0; $force=-1.0; $text=''
    while($sw.Elapsed.TotalSeconds -lt 15 -and $force -lt 0 -and -not $p.HasExited){
        if($asks -lt 0 -and (Find-Dialog 'QaNote asks')){ $asks=$sw.Elapsed.TotalSeconds }
        $f=Find-Dialog 'YUMRAM - Confirm Force End'; if($f){ $force=$sw.Elapsed.TotalSeconds; $text=Get-DialogText $f }
        Start-Sleep -Milliseconds 100
    }
    if($asks -lt 0 -and -not $p.HasExited -and (Find-Dialog 'QaNote asks')){ $asks=$sw.Elapsed.TotalSeconds }
    Save-Screen "$Case-3-after-yes"; return [pscustomobject]@{Process=$p;Asks=$asks;Force=$force;Text=$text}
}

try{
    Remove-Item -LiteralPath $cfgFile -Force -ErrorAction SilentlyContinue; Set-Config @{ClamAutoUpdate=$false}; Start-Yum
    $r=Close-WithYumram 'CLOSE-control' 'plain'; $ended=$r.Process.WaitForExit(10000)
    Result 'CLOSE-control' ($ended -and $r.Force -lt 0) ('control: a program without unsaved work closes and YUMRAM offers no force; closed: {0}, force offered: {1}' -f $ended,($r.Force -ge 0))
    if(-not $ended){ $r.Process.Kill() }; Start-Sleep 5
    $r=Close-WithYumram 'CLOSE' 'ask'
    if($r.Asks -lt 0){ Note ('CLOSE: the program was not seen asking "Save changes?"; not judged; program still open: {0}; YUMRAM offered force after {1:N1} s (-1 = never): "{2}"' -f (-not $r.Process.HasExited),$r.Force,$r.Text) }else{
        Say ('CLOSE: the program asks "Save changes?" (seen after {0:N1} s); YUMRAM offers to force it closed after {1:N1} s (-1 = never in 15 s): "{2}"' -f $r.Asks,$r.Force,$r.Text)
        Result 'CLOSE' ($r.Force -lt 0 -or $r.Text -match '(?i)asking|waiting|has a question|answer') 'while a program asks "Save changes?" YUMRAM must wait, or say that the program is waiting for an answer'
        if($r.Force -ge 0){ Push-Button (Find-Dialog 'YUMRAM - Confirm Force End') '6'; $gone=$r.Process.WaitForExit(10000); Say ('CLOSE: "Yes" pressed there: program gone: {0}; its work was saved: {1}' -f $gone,(Test-Path -LiteralPath $saved)); Save-Screen 'CLOSE-4-forced' }
    }
    if(-not $r.Process.HasExited){ $r.Process.Kill() }
}catch{ Result 'CLOSE' $false ('error: '+$_.Exception.Message); try{ Save-Screen 'CLOSE-error' }catch{} }

try{
    Get-Process -Name QaNote -ErrorAction SilentlyContinue | Stop-Process -Force; Stop-Yum
    $one=Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'QaShred'; $two=Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'QaKeep'; New-Item -ItemType Directory -Path $one,$two -Force | Out-Null
    $a1=Join-Path $one 'contract.txt'; $second=Join-Path $two 'contract-second-name.txt'; $copy=Join-Path $two 'ordinary-copy.txt'; $body=(1..400 | ForEach-Object { "line $_ of the person's contract" }) -join "`r`n"
    [IO.File]::WriteAllText($a1,$body); [IO.File]::WriteAllText($copy,$body); New-Item -ItemType HardLink -Path $second -Value $a1 | Out-Null
    if([IO.File]::ReadAllText($second) -cne $body){ throw 'the second name was not made' }
    Start-Yum; $t0=Get-Date; Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -ArgumentList '--shred',('"{0}"' -f $a1) | Out-Null
    $q=Wait-Dialog 'YUMRAM - Shredder' 60; if(-not $q){ throw 'the question did not open' }
    $text=Get-DialogText $q; Say ('SHRED: YUMRAM asks: "{0}"' -f $text); Save-Screen 'SHRED-1-question'; $told=($text -match '(?i)other name|second name|another name|more than one name|hard link'); Push-Button $q '1'
    $done=$false; for($i=0;$i -lt 60 -and -not $done;$i+=2){ Start-Sleep 2; $l=@(Get-LogSince $logf $t0 | Where-Object { $_ -match 'Shredder: \d' }); if($l.Count){ $done=$true; Say ('LOG '+$l[0]) } }
    Start-Sleep 3; $m=Find-Dialog 'YUMRAM - Shredder'; if($m){ Say ('SHRED: YUMRAM says: "{0}"' -f (Get-DialogText $m)) }; Save-Screen 'SHRED-2-result'
    if(-not $done){ Note 'SHRED: the shredder wrote no line in 60 s; not judged' }else{
        $copyOk=((Test-Path -LiteralPath $copy) -and [IO.File]::ReadAllText($copy) -ceq $body); $goneOne=-not (Test-Path -LiteralPath $a1)
        Result 'SHRED-control' ($goneOne -and $copyOk) ('control: the shredded file is gone: {0}; an ordinary copy is whole: {1}' -f $goneOne,$copyOk)
        $there=Test-Path -LiteralPath $second; $whole=($there -and [IO.File]::ReadAllText($second) -ceq $body)
        Result 'SHRED-link' ($whole -or $told) ('the file under its second name: there {0}, {1} bytes (was {2}), whole: {3}; the question spoke of a second name: {4}' -f $there,$(if($there){(Get-Item -LiteralPath $second).Length}else{0}),$body.Length,$whole,$told)
    }
}catch{ Result 'SHRED-link' $false ('error: '+$_.Exception.Message); try{ Save-Screen 'SHRED-error' }catch{} }
Say ('pictures: {0}; QA looks at each one' -f @(Get-ChildItem $pics).Count); Stop-Yum; Finish
