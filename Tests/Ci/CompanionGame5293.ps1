#requires -Version 5.1
# QA, 22 Dec 2026 (Q-082): does YUMRAM's real-time protection wait for as long as a small desktop companion from Steam is open?
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. The "companion" is a tiny window made here, in a folder named like a
# Steam library. The "known malware" is random bytes whose fingerprint this test adds to YUMRAM's list; nothing harmful is used.
#   ALONE     control: no companion; a new file and a program started from Downloads are looked at
#   OPEN      companion open: the same again; both must still be looked at, and the Security page says what it says
#             -Case Quiet: the companion never takes the front. -Case Used: it is in front for a minute first, as when somebody
#             clicks it, then another window is. In both, a plain window (QaNotes) is in front afterwards.
# 22 Dec, second version: the first one's companion took the front itself and the test didn't look (YUMRAM logged it as a game
# that is really played). Now the companion can't take the front in Quiet, and the test notes what is in front all the time.
#   CLOSED    control: the companion is closed; the file that waited is looked at now
#   RESTART   companion open, new file, then YUMRAM ends (as when the PC is switched off) and starts again without the
#             companion: is that file ever looked at?
# In 5.29.0 games are only noticed while Automatic care is on, so it is switched on here.
# Needs GuardStatus5290.ps1 and SecurityPage5293.ps1 next to it (the checked reader and the start/stop helpers).
param(
    [Parameter(Mandatory=$true)][string]$Out,
    [string]$Setup='',[string]$SetupSha='',[string]$Tag='v5.29.0',[string]$Version='',[ValidateSet('Quiet','Used')][string]$Case='Quiet'
)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='CompanionGame'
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
Say ('Machine: {0} build {1}; CompanionGame, case {5}; YUMRAM {2}, setup SHA-256 {3}, {4}' -f $os.Caption,$os.BuildNumber,$v,$h.ToLowerInvariant(),$src,$Case)
$dir=Join-Path $env:LOCALAPPDATA 'QaCompanion\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'; $cfgFile=Join-Path $dir 'config.json'
$p=Start-Process -FilePath $Setup -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
if($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw ('setup exit {0}' -f $p.ExitCode) }

# ---- the companion: a 160 x 90 window in the corner, always on top, that never takes the keyboard
$csc=Join-Path $env:windir 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'; $made=Join-Path $Out 'made'; New-Item -ItemType Directory -Path $made -Force | Out-Null
$lib=Join-Path $env:SystemDrive 'QaLibrary\steamapps\common\Desk Buddy'; New-Item -ItemType Directory -Path $lib -Force | Out-Null; $buddy=Join-Path $lib 'DeskBuddy.exe'
[IO.File]::WriteAllText((Join-Path $made 'buddy.cs'),'using System; using System.Drawing; using System.Windows.Forms; class Buddy : Form { static bool Quiet; protected override bool ShowWithoutActivation { get { return Quiet; } } protected override CreateParams CreateParams { get { var c = base.CreateParams; if (Quiet) c.ExStyle |= 0x08000000; return c; } } Buddy() { Text = "Desk Buddy"; FormBorderStyle = FormBorderStyle.None; TopMost = true; ShowInTaskbar = false; StartPosition = FormStartPosition.Manual; Size = new Size(160, 90); BackColor = Color.SeaGreen; var a = Screen.PrimaryScreen.WorkingArea; Location = new Point(a.Right - 170, a.Bottom - 100); Controls.Add(new Label { Text = "Desk Buddy", ForeColor = Color.White, Dock = DockStyle.Fill, TextAlign = ContentAlignment.MiddleCenter }); } [STAThread] static void Main(string[] a) { Quiet = a.Length > 0 && a[0] == "quiet"; Application.Run(new Buddy()); } }')
[IO.File]::WriteAllText((Join-Path $made 'tool.cs'),'class Tool { static void Main() { System.Threading.Thread.Sleep(60000); } }')
$plain=Join-Path $made 'QaNotes.exe'
[IO.File]::WriteAllText((Join-Path $made 'notes.cs'),'using System; using System.Drawing; using System.Windows.Forms; class Notes : Form { Notes() { Text = "QA notes"; StartPosition = FormStartPosition.Manual; Location = new Point(40, 40); Size = new Size(420, 260); Shown += delegate { Activate(); }; } [STAThread] static void Main() { Application.Run(new Notes()); } }')
$o=Invoke-Native { & $csc /nologo /target:winexe "/out:$plain" (Join-Path $made 'notes.cs') }; if(-not (Test-Path -LiteralPath $plain)){ throw ('the plain window could not be made: '+($o -join ' ')) }
$o=Invoke-Native { & $csc /nologo /target:winexe "/out:$buddy" (Join-Path $made 'buddy.cs') }; if(-not (Test-Path -LiteralPath $buddy)){ throw ('the companion could not be made: '+($o -join ' ')) }
$tool=Join-Path $made 'tool.exe'; $o=Invoke-Native { & $csc /nologo /target:winexe "/out:$tool" (Join-Path $made 'tool.cs') }; if(-not (Test-Path -LiteralPath $tool)){ throw ('the program could not be made: '+($o -join ' ')) }

# ---- harmless files whose fingerprints are put on YUMRAM's list before it starts
$down=Join-Path $env:USERPROFILE 'Downloads'; New-Item -ItemType Directory -Path $down -Force | Out-Null
$db=Join-Path $dir 'threat-db'; New-Item -ItemType Directory -Path $db -Force | Out-Null; $lines=@(); $script:Bytes=@{}
foreach($n in 'alone','open','restart'){
    $b=New-Object byte[] 8192; (New-Object Random ([Math]::Abs($n.GetHashCode()))).NextBytes($b); $script:Bytes[$n]=$b
    $lines+=('{0}:*:YUMRAM.QA.Signature:73' -f [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($b)).Replace('-','').ToLowerInvariant())
}
[IO.File]::WriteAllText((Join-Path $db 'yumram_qa.hsb'),($lines -join "`n"))

function Add-NewFile([string]$n){ $f=Join-Path $down "qa-$n.exe"; [IO.File]::WriteAllBytes($f,$script:Bytes[$n]); Say ('new file in Downloads: qa-{0}.exe' -f $n); return $f }
function Start-Tool([string]$n){ $f=Join-Path $down "qa-tool-$n.exe"; Copy-Item -LiteralPath $tool -Destination $f -Force; Add-Content -LiteralPath $f -Value $n -Encoding ASCII; Start-Process -FilePath $f | Out-Null; Say ('program started from Downloads (runs 60 s): qa-tool-{0}.exe' -f $n) }
function Wait-Log([datetime]$Since,[string]$Pattern,[int]$Seconds){
    for($i=0;$i -lt $Seconds;$i+=5){ $l=@(Get-LogSince $logf $Since | Where-Object { $_ -match $Pattern }); if($l.Count){ Say ('LOG '+$l[0]); return $true }; Read-Front; Start-Sleep 5 }
    return $false
}
function Read-GuardLine([string]$Case){
    $b=Get-El 'Reload'; if($b){ Invoke-El $b }; Start-Sleep 15
    $x=@(Get-AllNames $script:Win $script:Pids | Where-Object { [string]$_ -match 'checked since YUMRAM started' }); Say ('{0}: the Security page says: {1}' -f $Case,$(if($x.Count){'"'+$x[0]+'"'}else{'(line not found)'})); Save-Picture "$Case-security"
}
Add-Type @"
using System; using System.Runtime.InteropServices;
public static class QaFront {
  [StructLayout(LayoutKind.Sequential)] public struct R { public int L, T, Rt, B; }
  [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
  [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out R r);
  public static int Pid() { uint p = 0; IntPtr h = GetForegroundWindow(); if (h != IntPtr.Zero) GetWindowThreadProcessId(h, out p); return (int)p; }
  public static string Size() { R r; IntPtr h = GetForegroundWindow(); if (h == IntPtr.Zero || !GetWindowRect(h, out r)) return "none"; return r.L + "," + r.T + " to " + r.Rt + "," + r.B; }
}
"@
Add-Type -AssemblyName System.Windows.Forms
$scr=[Windows.Forms.Screen]::PrimaryScreen.Bounds; Say ('screen {0} x {1}' -f $scr.Width,$scr.Height)
$script:FrontSeen=@{}; $script:FrontLast=''
function Read-Front{   # notes the program in front (its name only); one line for each change
    $n='(nothing)'; $p=[QaFront]::Pid(); if($p -gt 0){ try{ $n=(Get-Process -Id $p -ErrorAction Stop).ProcessName }catch{ $n='(gone)' } }
    $script:FrontSeen[$n]=1+[int]$script:FrontSeen[$n]; if($n -ne $script:FrontLast){ $script:FrontLast=$n; Say ('IN FRONT: {0}, window {1}' -f $n,[QaFront]::Size()) }
}
function Start-Notes{ $script:NotesProc=Start-Process -FilePath $plain -PassThru; Start-Sleep 5; Read-Front }
function Start-Buddy([string]$How='quiet'){ $script:BuddyProc=Start-Process -FilePath $buddy -ArgumentList $How -PassThru; Say ('companion opened ({0})' -f $How); Start-Sleep 3; Read-Front }
function Stop-Buddy{ if($script:BuddyProc -and -not $script:BuddyProc.HasExited){ $script:BuddyProc.Kill(); [void]$script:BuddyProc.WaitForExit(10000) }; Say 'companion closed' }
$file='qa-{0}\.exe is known malware'; $prog='Guard: .*qa-tool-{0}\.exe'

try{
    Set-Config @{StartMonitoringAutomatically=$true;ClamAutoUpdate=$false}; Start-Yum
    # ---- ALONE
    $t0=Get-Date; [void](Add-NewFile 'alone'); Start-Tool 'alone'
    $af=Wait-Log $t0 ($file -f 'alone') 180; $ap=Wait-Log $t0 ($prog -f 'alone') 30; Read-GuardLine 'ALONE'
    Result 'ALONE-control' ($af -and $ap) ('control: without the companion the new file was looked at: {0}; the started program: {1}' -f $af,$ap)
    # ---- OPEN
    $t0=Get-Date; $seen=$true
    if($Case -eq 'Used'){
        Start-Buddy 'used'; $seen=Wait-Log $t0 'Game detected: DeskBuddy' 180; Save-Picture 'OPEN-companion'
        if(-not $seen){ Note 'YUMRAM did not take the companion for a played game within 3 min; OPEN, CLOSED and RESTART are not judged' }
        else{ Start-Notes }
    }else{ Start-Notes; Start-Buddy 'quiet'; Start-Sleep 45; Save-Picture 'OPEN-companion' }
    if(-not $seen){}
    elseif(-not ($af -and $ap)){ Note 'the control failed, so OPEN, CLOSED and RESTART are not judged' }
    else{
        $script:FrontSeen=@{}; $script:FrontLast=''
        $t1=Get-Date; [void](Add-NewFile 'open'); Start-Tool 'open'
        $early=Wait-Log $t1 ($file -f 'open') 120; Say ('in the first 2 minutes the new file was looked at: {0} (False = YUMRAM noticed the companion and waits)' -f $early)
        $of=($early -or (Wait-Log $t1 ($file -f 'open') 1080)); $op=Wait-Log $t1 ($prog -f 'open') 60; $mins=((Get-Date)-$t1).TotalMinutes
        $idle=@(Get-LogSince $logf $t0 | Where-Object { $_ -match 'nobody has played it for 15 minutes' }).Count; Say ('log lines "nobody has played it for 15 minutes": {0}' -f $idle)
        $front=(@($script:FrontSeen.Keys | Sort-Object | ForEach-Object { '{0} {1}x' -f $_,$script:FrontSeen[$_] }) -join ', '); Say ('in front during the wait: '+$front)
        Read-GuardLine 'OPEN'
        if($script:FrontSeen.ContainsKey('DeskBuddy')){ Note ('the companion was in front during the wait ('+$front+'), so OPEN is not judged; the new file was looked at: '+$of) }
        else{
            Result 'OPEN-file' $of ('companion open, another window in front, waited {1:N1} min (at most 20); the new file was looked at: {0}' -f $of,$mins)
            Result 'OPEN-program' $op ('companion open; the program started from Downloads was looked at, then or later: {0}' -f $op)
            Result 'OPEN-log' ($early -or $idle -eq 1) ('YUMRAM says in its log once that nobody plays: {0} line(s)' -f $idle)
        }
        # ---- CLOSED
        $t2=Get-Date; Stop-Buddy; $cf=($of -or (Wait-Log $t2 ($file -f 'open') 180)); $cp=($op -or (Wait-Log $t2 ($prog -f 'open') 5))
        Result 'CLOSED-control' $cf ('after the companion was closed the file that waited was looked at: {0}' -f $cf)
        Result 'CLOSED-program' $cp ('the program that ran and ended meanwhile was looked at, then or later: {0}' -f $cp)
        # ---- RESTART
        $t3=Get-Date; Start-Buddy 'used'; if(-not (Wait-Log $t3 'Game detected: DeskBuddy' 180)){ Note 'RESTART: the companion was not noticed the second time; not judged' }
        else{
            $f=Add-NewFile 'restart'; Start-Sleep 60; $early=Wait-Log $t3 ($file -f 'restart') 5
            Stop-Yum; Stop-Buddy; Say 'YUMRAM ended with the companion open, as when the PC is switched off'; $t4=Get-Date; Start-Yum
            $rf=($early -or (Wait-Log $t4 ($file -f 'restart') 300)); Read-GuardLine 'RESTART'
            Result 'RESTART-file' $rf ('YUMRAM started again without the companion, 5 min: the file from before was looked at: {0}; it is still in Downloads: {1}' -f $rf,(Test-Path -LiteralPath $f))
        }
    }
}catch{ Result 'RUN' $false ('error: '+$_.Exception.Message) }
foreach($l in @(Get-LogSince $logf (Get-Date).AddHours(-2) | Where-Object { $_ -match 'Game detected|Game closed|A game is open|being played again|Another game|Guard:|Real-time' } | Select-Object -Last 40)){ Say ('YUMRAM''S LOG '+$l) }
Stop-Buddy; Say ('pictures: {0}; QA looks at each one' -f @(Get-ChildItem $pics).Count); Stop-Yum; Finish
