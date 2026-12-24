#requires -Version 5.1
# QA, 24 Dec 2026: a person's own files stay a person's own files.
# GITHUB'S MACHINES ONLY. YUMRAM's own functions do what its buttons do; the uninstall is the one Windows' Apps list starts, quiet and with its window.
#   UNINSTALL-before / -added   own files were in the folder before setup, or came later: all whole after the uninstall?
#   CLEAN-link-hand / -weekly   a cleaned folder leads to another place: is everything there still whole?
#   CLEAN-other                 other kinds of files in the crash dump folder: still whole?
#   CLEAN-recent                crash dumps from today and 6 days ago: still there after both cleans? (new in 5.29.3)
#   CLEAN-control               an old dump in the ordinary folder does go (else the CLEAN rows say nothing)
#   WINDOW-*                    the uninstall's own window: "No" is marked, Enter alone removes nothing, and what it says at the end
#   KEEP-two / -control         two programs move files to quarantine at the same time, or one alone: can every file be put back, whole?
# PASS always means: nothing of the person's was lost (WINDOW rows: and the window says the right thing). NOT tested: a real mouse click, other drives.
# Needs GuardStatus5290.ps1 and SecurityPage5293.ps1 next to it.
param([Parameter(Mandatory=$true)][string]$Out,[ValidateSet('New','Old')][string]$Which='New',[string]$Tag='v5.29.0')
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='OwnFiles'
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0; $script:Notes=0
function Import-From([string]$File,[string[]]$Names){
    $f=Join-Path $PSScriptRoot $File; $tk=$null; $er=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($f,[ref]$tk,[ref]$er); if($er.Count){ throw "$File does not parse" }
    $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
    foreach($n in $Names){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n in $File" }; $x.Extent.Text }
}
foreach($t in @(Import-From 'GuardStatus5290.ps1' @('Say','Result','Invoke-Native'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SecurityPage5293.ps1' @('Note','Finish'))){ . ([scriptblock]::Create($t)) }

if($Which -eq 'New'){
    $setup=$env:SETUP; if(-not $setup -or -not (Test-Path -LiteralPath $setup)){ throw 'no built setup' }
    $h=(Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash; $src='built on this machine from '+$env:APP_COMMIT
} else {
    $n='YUMRAM-Setup-{0}.exe' -f $Tag.TrimStart('v'); $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
    $d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
    Say 'COUNT: this machine downloaded 1 published setup'
    $setup=Join-Path $d $n; $h=(Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash; if($h -ne $sha){ throw 'not the published file' }; $src='published (equals the release digest)'
}
$os=Get-CimInstance Win32_OperatingSystem
Say ('Machine: {0} build {1}; OwnFiles {2}; setup SHA-256 {3}, {4}' -f $os.Caption,$os.BuildNumber,$Which,$h.ToLowerInvariant(),$src)

function New-Own([string]$Base,[string[]]$Rel){   # the person's files: 60 days old, each with its own content
    $m=[ordered]@{}
    foreach($r in $Rel){
        $f=Join-Path $Base $r; [void][IO.Directory]::CreateDirectory((Split-Path $f)); [IO.File]::WriteAllText($f,('own file '+$r+' '+[guid]::NewGuid().ToString('N')+('y'*3000)))
        [IO.File]::SetCreationTime($f,(Get-Date).AddDays(-60)); [IO.File]::SetLastWriteTime($f,(Get-Date).AddDays(-60)); [IO.File]::SetLastAccessTime($f,(Get-Date).AddDays(-60)); $m[$f]=(Get-FileHash -LiteralPath $f).Hash
    }
    return $m
}
function Get-Lost($Own){ return @($Own.Keys | Where-Object { -not (Test-Path -LiteralPath $_) -or (Get-FileHash -LiteralPath $_).Hash -ne $Own[$_] }) }
function Show-Lost($Own,[string]$Base){ $l=@(Get-Lost $Own); if($l.Count){ return ('{0} of {1} lost or changed: {2}' -f $l.Count,$Own.Count,(@($l | ForEach-Object { $_.Substring($Base.Length).TrimStart('\') }) -join ', ')) }; return ('all {0} whole' -f $Own.Count) }
$uk='HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\YUMRAM'
function Install-Yum([string]$Dir){
    $p=Start-Process -FilePath $setup -ArgumentList @('/S',"/D=$Dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }; if($p.ExitCode -ne 0){ throw ('setup exit {0}' -f $p.ExitCode) }
    $at=[string](Get-ItemProperty -Path $uk).InstallLocation; if(-not $at -or -not (Test-Path -LiteralPath (Join-Path $at 'YUMRAM.exe'))){ throw 'no YUMRAM where Windows says it is' }; Say ('installed in {0}' -f $at); return $at
}
function Remove-Yum([string]$At){
    $q=[string](Get-ItemProperty -Path $uk).QuietUninstallString; if($q -notmatch '^"([^"]+)"\s*(.*)$'){ throw 'no uninstall entry' }
    $x=Start-Process -FilePath $Matches[1] -ArgumentList $Matches[2] -PassThru; if(-not $x.WaitForExit(180000)){ throw 'the uninstall did not finish in 3 min' }; Start-Sleep 8
    $gone=-not (Test-Path -LiteralPath (Join-Path $At 'YUMRAM.exe')); Say ('uninstalled: exit code {0}, program gone {1}' -f $x.ExitCode,$gone); if(-not $gone){ throw 'YUMRAM is still there' }
}
$mine=@('holiday.jpg','draft.tmp','Tools\hammer list.txt','Config\my settings\notes.txt','App\photo.jpg','Core\apple.txt','dist\book.docx','diagnostics\doctor.pdf')

foreach($round in 'before','added'){
    try{
        $base="C:\QaShared-$round"; [void][IO.Directory]::CreateDirectory($base); $own=$null
        if($round -eq 'before'){ $own=New-Own $base ($mine+'README.md'); $at=@(Install-Yum $base)[-1]; Result 'SETUP-before' (-not @(Get-Lost $own).Count) ('after setup: '+(Show-Lost $own $base)) ; $own=New-Own $base $mine }
        else { $at=@(Install-Yum $base)[-1]; $own=New-Own $at $mine }
        Remove-Yum $at
        Result "UNINSTALL-$round" (-not @(Get-Lost $own).Count) ('after the uninstall: '+(Show-Lost $own $base))
    }catch{ Result "UNINSTALL-$round" $false ('error: '+$_.Exception.Message) }
}

# ---- the uninstall with its window, as from Windows' Apps list
Add-Type -TypeDefinition @'
using System; using System.Text; using System.Runtime.InteropServices;
public static class QaBox {
  delegate bool Each(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(Each e, IntPtr l);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] static extern IntPtr GetDlgItem(IntPtr h, int id);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, StringBuilder l);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
  [StructLayout(LayoutKind.Sequential)] struct Gui { public int Size, Flags; public IntPtr Active, Focus, Capture, Menu, Move, Caret; public int L, T, R, B; }
  [DllImport("user32.dll")] static extern bool GetGUIThreadInfo(uint t, ref Gui g);
  [DllImport("user32.dll")] static extern int GetDlgCtrlID(IntPtr h);
  static IntPtr FocusOf(IntPtr h) { uint p; var g = new Gui(); g.Size = Marshal.SizeOf(typeof(Gui)); return GetGUIThreadInfo(GetWindowThreadProcessId(h, out p), ref g) ? g.Focus : IntPtr.Zero; }
  public static IntPtr Find(string title) { IntPtr f = IntPtr.Zero; EnumWindows((h, l) => { var c = new StringBuilder(64); GetClassName(h, c, 64); var t = new StringBuilder(256); GetWindowText(h, t, 256); if (c.ToString() == "#32770" && t.ToString() == title && IsWindowVisible(h)) { f = h; return false; } return true; }, IntPtr.Zero); return f; }
  public static string Text(IntPtr h) { var s = new StringBuilder(8192); SendMessage(GetDlgItem(h, 0xFFFF), 0x000D, (IntPtr)8192, s); return s.ToString(); }
  public static int Marked(IntPtr h) { return (int)(SendMessage(h, 0x0400, IntPtr.Zero, IntPtr.Zero).ToInt64() & 0xFFFF); }
  public static int Focused(IntPtr h) { IntPtr f = FocusOf(h); return f == IntPtr.Zero ? 0 : GetDlgCtrlID(f); }
  public static bool Enter(IntPtr h) { IntPtr f = FocusOf(h); if (f == IntPtr.Zero) f = h; return PostMessage(f, 0x0100, (IntPtr)13, (IntPtr)1); }
  public static bool Yes(IntPtr h) { IntPtr b = GetDlgItem(h, 6); return b != IntPtr.Zero && PostMessage(b, 0x00F5, IntPtr.Zero, IntPtr.Zero); }
}
'@
function Wait-Box($Not=[IntPtr]::Zero,[int]$Seconds=120){ for($i=0;$i -lt $Seconds*2;$i++){ $h=[QaBox]::Find('Uninstall YUMRAM'); if($h -ne [IntPtr]::Zero -and $h -ne $Not){ Start-Sleep -Milliseconds 700; return $h }; Start-Sleep -Milliseconds 500 }; throw 'no uninstall window' }
function Start-Un{ $q=[string](Get-ItemProperty -Path $uk).UninstallString; if($q -notmatch '^"([^"]+)"\s*(.*)$'){ throw 'no uninstall entry' }; $x=Start-Process -FilePath $Matches[1] -ArgumentList $Matches[2] -PassThru; [void]$x.Handle; return $x }
function Show-Box([string]$T){ return ($T -replace '\r?\n',' / ') }
function Invoke-Yes($X){ $h=Wait-Box; if(-not [QaBox]::Yes($h)){ throw 'no Yes button' }; $e=Wait-Box $h; $t=[QaBox]::Text($e); Say ('WINDOW end: '+(Show-Box $t)); [void][QaBox]::Enter($e); if(-not $X.WaitForExit(60000)){ throw 'the uninstall did not end after its last window' }; Start-Sleep 8; return $t }
if($Which -eq 'New'){
    try{   # own files in the folder: the question, Enter, then Yes
        $base='C:\QaShared-window'; [void][IO.Directory]::CreateDirectory($base); $at=@(Install-Yum $base)[-1]; $own=New-Own $at $mine; $exe=Join-Path $at 'YUMRAM.exe'
        $x=Start-Un; $h=Wait-Box; $t=[QaBox]::Text($h); Say ('WINDOW question: '+(Show-Box $t))
        $d=[QaBox]::Marked($h); $f=[QaBox]::Focused($h); Result 'WINDOW-marked' ($d -eq 7 -and $f -eq 7) ('marked button {0}, keyboard on {1} (6 = Yes, 7 = No)' -f $d,$f)
        Result 'WINDOW-names-folder' ($t.Contains('Other files in this folder stay: '+$at)) 'the question says that other files stay'
        [void][QaBox]::Enter($h); $ended=$x.WaitForExit(30000); Start-Sleep 5
        Result 'WINDOW-enter' ($ended -and (Test-Path -LiteralPath $exe) -and (Test-Path -Path $uk) -and -not @(Get-Lost $own).Count) ('Enter alone: ended {0}, exit code {1}, YUMRAM still there {2}, still in the Apps list {3}; {4}' -f $ended,$(if($ended){$x.ExitCode}),(Test-Path -LiteralPath $exe),(Test-Path -Path $uk),(Show-Lost $own $at))
        $e=Invoke-Yes (Start-Un)
        Result 'WINDOW-end-others' (-not (Test-Path -LiteralPath $exe) -and -not @(Get-Lost $own).Count -and ($e -replace '\r','') -eq ("YUMRAM has been removed. Other files were in its folder, and YUMRAM left them there:`n"+$at)) ('program gone {0}; {1}' -f (-not (Test-Path -LiteralPath $exe)),(Show-Lost $own $at))
    }catch{ Result 'WINDOW-own' $false ('error: '+$_.Exception.Message) }
    try{   # one of YUMRAM's files is in use; afterwards a folder with nothing else in it
        $at=@(Install-Yum 'C:\QaWindow\YUMRAM')[-1]; $held=[IO.File]::Open((Join-Path $at 'Core\Safety.ps1'),'Open','Read','Read')
        try{ $e=Invoke-Yes (Start-Un) }finally{ $held.Dispose() }
        Result 'WINDOW-end-inuse' ($e.StartsWith("YUMRAM isn't fully removed.") -and $e.Contains('Core\Safety.ps1') -and $e.Contains($at)) 'a file in use: the ending says so and names it'
        $at=@(Install-Yum 'C:\QaWindow2\YUMRAM')[-1]; $x=Start-Un; $h=Wait-Box; $t=[QaBox]::Text($h); $d=[QaBox]::Marked($h)
        Result 'WINDOW-alone' ($d -eq 7 -and -not $t.Contains('Other files')) ('nothing else in the folder: marked button {0}' -f $d)
        $e=Invoke-Yes $x; $left=@(Get-ChildItem -LiteralPath $at -Recurse -Force -File -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName.Substring($at.Length+1) })
        Result 'WINDOW-end-plain' ($e.Trim() -eq 'YUMRAM has been removed.' -and -not $left.Count) ('files left: {0}' -f $(if($left.Count){ ($left | Select-Object -First 8) -join ', ' }else{ 'none' }))
    }catch{ Result 'WINDOW-rest' $false ('error: '+$_.Exception.Message) }
}

# ---- YUMRAM's own functions, each in its own process
$act=Join-Path $Out 'act.ps1'
[IO.File]::WriteAllText($act,'param([string]$Dir,[string]$What,[string]$List,[string]$Go)
$ErrorActionPreference="Stop"; . (Join-Path $Dir "App\Bootstrap.ps1"); Initialize-YumConfig
switch($What){
  "hand"   { $x=Invoke-YumDiskCleanup -Keys @($List -split ","); foreach($r in @(if($x -isnot [array] -and $x.PSObject.Properties["Rows"]){ $x.Rows }else{ $x })){ "DID clean $($r.Key): deleted=$($r.Deleted) skipped=$($r.Skipped) $($r.Note)" } }
  "weekly" { $x=Invoke-YumDiskCleanup -Keys @($List -split ",") -Automatic; foreach($r in @(if($x -isnot [array] -and $x.PSObject.Properties["Rows"]){ $x.Rows }else{ $x })){ "DID clean $($r.Key): deleted=$($r.Deleted) skipped=$($r.Skipped) $($r.Note)" } }
  "move"   { $f=@([IO.File]::ReadAllLines($List)); [IO.File]::WriteAllText("$List.ready","x"); $n=0; while(-not [IO.File]::Exists($Go)){ Start-Sleep -Milliseconds 20 }; foreach($p in $f){ if((Move-YumToQuarantine -Path $p -Threat "QA").Success){ $n++ } }; "DID move $n of $($f.Count)" }
  "back"   { $all=@(Get-YumQuarantine); $n=0; foreach($p in @([IO.File]::ReadAllLines($List))){ $q=$all | Where-Object { $_.Original -eq $p } | Select-Object -First 1; if($q){ if((Restore-YumFromQuarantine -Id $q.Id).Success){ $n++ } } }; "DID back: $n put back; on the list before: $($all.Count); entries without a place left: $(@(Get-YumQuarantine | Where-Object { -not $_.Original }).Count)" }
}',(New-Object Text.UTF8Encoding $false))
function Invoke-Act([string]$What,[string]$List){ $o=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $act -Dir $script:Yum $What $List }; $k=@($o | Where-Object { $_ -match '^DID ' }); foreach($l in $k){ Say $l }; if(-not $k.Count){ throw ("$What did not work: "+(($o | Select-Object -Last 4) -join ' ')) } }

try{ $script:Yum=@(Install-Yum 'C:\QaPlain\YUMRAM')[-1] }catch{ Result 'INSTALL' $false $_.Exception.Message; Finish }
$dumps=Join-Path $env:LOCALAPPDATA 'CrashDumps'; $other='C:\QaOther'
$kinds=@('letter.docx','photos\cat.jpg','game\saves\slot1.sav')
try{
    if(Test-Path -LiteralPath $dumps){ Rename-Item -LiteralPath $dumps -NewName 'CrashDumps-qa-aside' }
    [void][IO.Directory]::CreateDirectory($dumps); $dump=New-Own $dumps @('old.exe.1234.dmp'); $own=New-Own $dumps $kinds
    Invoke-Act 'hand' 'Crash'
    $went=@(Get-Lost $dump).Count -eq 1; if($went){ Result 'CLEAN-control' $true 'the old dump is gone, so the clean really ran' }else{ Note 'CLEAN-control: the old dump stayed, so the CLEAN rows prove nothing' }
    Result 'CLEAN-other' (-not @(Get-Lost $own).Count) ('other files in the crash dump folder: '+(Show-Lost $own $dumps))
    $days=[ordered]@{}; foreach($d in 0,6,8){ $x=New-Own $dumps @("d$d.exe.77.dmp"); $k=@($x.Keys)[0]; [IO.File]::SetCreationTime($k,(Get-Date).AddDays(-$d)); [IO.File]::SetLastWriteTime($k,(Get-Date).AddDays(-$d)); $days[$k]=$x[$k] }
    foreach($way in 'weekly','hand'){ Invoke-Act $way 'Crash' }
    $l=@(Get-Lost $days | ForEach-Object { Split-Path $_ -Leaf }); if($l -notcontains 'd8.exe.77.dmp'){ Note 'CLEAN-recent: the dump of 8 days stayed too, so this row proves nothing' }
    Result 'CLEAN-recent' (-not @($l | Where-Object { $_ -match '^d[06]\.' }).Count) ('dumps from today, 6 and 8 days ago; gone: '+$(if($l.Count){ $l -join ', ' }else{ 'none' }))
    Rename-Item -LiteralPath $dumps -NewName 'CrashDumps-qa-plain'
    foreach($way in 'hand','weekly'){
        $own=New-Own "$other-$way" $kinds; [void](New-Item -ItemType Junction -Path $dumps -Value "$other-$way")
        Invoke-Act $way 'Crash'
        Result "CLEAN-link-$way" (-not @(Get-Lost $own).Count) ('files behind the link: '+(Show-Lost $own "$other-$way"))
        [IO.Directory]::Delete($dumps)   # the link only
    }
}catch{ Result 'CLEAN' $false ('error: '+$_.Exception.Message) }

foreach($way in 'control','two'){   # quarantine: one program alone, then two at the same time
    try{
        $base="C:\QaKeep-$way"; $own=New-Own $base @(1..40 | ForEach-Object { 'file{0:00}.txt' -f $_ }); $all=@($own.Keys); $go=Join-Path $Out "go-$way"; $lists=@()
        $sets=New-Object Collections.Generic.List[string[]]; if($way -eq 'two'){ $sets.Add([string[]]$all[0..19]); $sets.Add([string[]]$all[20..39]) }else{ $sets.Add([string[]]$all) }
        $i=0; $ps=@(); foreach($s in $sets){ $i++; $l=Join-Path $Out "$way-$i.txt"; [IO.File]::WriteAllLines($l,$s); $lists+=$l
            $ps+=Start-Process powershell.exe -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "{0}" -Dir "{1}" -What move -List "{2}" -Go "{3}"' -f $act,$script:Yum,$l,$go) -PassThru -WindowStyle Hidden -RedirectStandardOutput "$l.out" }
        $t=(Get-Date).AddMinutes(3); while(@($lists | Where-Object { -not (Test-Path "$_.ready") }).Count){ if((Get-Date) -gt $t){ throw 'the programs were not ready' }; Start-Sleep -Milliseconds 100 }
        [IO.File]::WriteAllText($go,'x'); foreach($p in $ps){ if(-not $p.WaitForExit(600000)){ throw 'moving did not finish' } }; foreach($l in $lists){ Say ((Get-Content -LiteralPath "$l.out") -join ' ') }
        $away=@($all | Where-Object { -not (Test-Path -LiteralPath $_) }).Count; if($away -lt 30){ Note "KEEP-${way}: only $away of 40 were moved, not judged"; continue }
        $l=Join-Path $Out "$way-all.txt"; [IO.File]::WriteAllLines($l,[string[]]$all); Invoke-Act 'back' $l
        Result "KEEP-$way" (-not @(Get-Lost $own).Count) ("$away were moved; after putting back: "+(Show-Lost $own $base))
    }catch{ Result "KEEP-$way" $false ('error: '+$_.Exception.Message) }
}
Finish
