#requires -Version 5.1
# YUMRAM CI - the REAL setup window and YUMRAM's real first start (Tests\Ci\SetupWindowFirstStart.ps1, run by .github\workflows\setup-window-first-start.yml).
# ONLY for a throwaway GitHub Actions Windows runner, where no YUMRAM runs: it presses Finish with "Start YUMRAM when
# setup finishes" ticked (the box's default), so a real YUMRAM starts. It refuses to run on a PC where a YUMRAM runs
# (single-instance lock or a YUMRAM process), and outside GitHub Actions unless -AllowOutsideCi is given.
#   A  fresh window install (defaults)       -> Finish -> the main window "YUMRAM" opens; the log has
#                                               "Startup phase: loading main UI." and no STARTUP/BOOTSTRAP ERROR.
#   B  control: the 5.28.8 setup window      -> Finish -> 5.28.8 does NOT open (GitHub issue: 5.28.8 does not open
#                                               after installing with the setup window). Proves this check sees it.
#   C  the new setup window over B's install -> Finish -> opens, VERSION is the new one, no error (the repair path).
# Drives the WinForms window with plain Win32 messages (WM_SETTEXT / BM_CLICK). It never READS a checkbox
# (BM_GETCHECK says 0 even when ticked - QA 2026-12-14); the Start box is simply left at its default.
param([Parameter(Mandatory)][string]$Setup,[Parameter(Mandatory)][string]$Setup288,[Parameter(Mandatory)][string]$Out,
      [int]$OpenSec=150,[switch]$AllowOutsideCi,[switch]$NoFinish)
$ErrorActionPreference='Stop'
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$fails=0; $lines=New-Object System.Collections.Generic.List[string]
function Say([string]$t){ $s=('{0:HH:mm:ss} {1}' -f (Get-Date),$t); $lines.Add($s); Write-Host $s }
function Check([bool]$ok,[string]$what,[string]$detail=''){ if(-not $ok){ $script:fails++ }; Say ('{0} {1}{2}' -f $(if($ok){'PASS'}else{'FAIL'}),$what,$(if($detail){' - '+$detail}else{''})) }

# ---- refuse anywhere a YUMRAM might run (never start a second one next to a real one)
if(-not $env:GITHUB_ACTIONS -and -not $AllowOutsideCi){ throw 'Runs only on a GitHub Actions runner (it starts a real YUMRAM).' }
$m=$null; if([Threading.Mutex]::TryOpenExisting('Local\YUMRAM-V5-SingleInstance',[ref]$m)){ $m.Dispose(); throw 'A YUMRAM is running here - not starting another.' }
if(@(Get-CimInstance Win32_Process -Filter "Name='YUMRAM.exe'").Count){ throw 'A YUMRAM.exe is running here - not starting another.' }

Add-Type -AssemblyName System.Drawing, System.Windows.Forms
Add-Type -TypeDefinition @'
using System; using System.Text; using System.Collections.Generic; using System.Runtime.InteropServices;
public static class CiW {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc f, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr p, EnumProc f, IntPtr l);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, StringBuilder l);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, string l);
  [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  public static string Text(IntPtr h){ int n=(int)SendMessage(h,0x000E,IntPtr.Zero,IntPtr.Zero); var sb=new StringBuilder(n+2); SendMessage(h,0x000D,(IntPtr)(n+1),sb); return sb.ToString(); }
  public static string Cls(IntPtr h){ var sb=new StringBuilder(256); GetClassName(h,sb,256); return sb.ToString(); }
  public static IntPtr TopOf(uint pid, string title){ IntPtr f=IntPtr.Zero; EnumWindows((h,l)=>{ uint p; GetWindowThreadProcessId(h,out p); if(p==pid && IsWindowVisible(h) && Text(h)==title){ f=h; return false; } return true; },IntPtr.Zero); return f; }
  public static List<string> VisibleTops(){ var l=new List<string>(); EnumWindows((h,x)=>{ if(IsWindowVisible(h)){ uint p; GetWindowThreadProcessId(h,out p); string t=Text(h); if(t.Length>0) l.Add(p+"|"+t); } return true; },IntPtr.Zero); return l; }
  public static List<IntPtr> Kids(IntPtr top){ var l=new List<IntPtr>(); EnumChildWindows(top,(h,x)=>{ l.Add(h); return true; },IntPtr.Zero); return l; }
}
'@
function Save-Screen([string]$name){ try{ $b=[Windows.Forms.SystemInformation]::VirtualScreen; $bmp=New-Object Drawing.Bitmap $b.Width,$b.Height; $g=[Drawing.Graphics]::FromImage($bmp); $g.CopyFromScreen($b.Left,$b.Top,0,0,$bmp.Size); $bmp.Save((Join-Path $Out $name)); $g.Dispose(); $bmp.Dispose() }catch{ Say "screenshot $name failed: $($_.Exception.Message)" } }
function Find-Kid($top,[string]$cls,[string]$text){ [CiW]::Kids($top) | Where-Object { [CiW]::Cls($_) -like "*$cls*" -and ($text -eq '' -or [CiW]::Text($_) -eq $text) } | Select-Object -First 1 }

function Invoke-SetupWindow([string]$exe,[string]$dir,[string]$tag){
    # Folder -> Install -> "Installed." -> Finish (Start box untouched = ticked). Returns the setup's exit code.
    $p=Start-Process -FilePath $exe -PassThru; $top=[IntPtr]::Zero; $sw=[Diagnostics.Stopwatch]::StartNew()
    while($top -eq [IntPtr]::Zero -and $sw.Elapsed.TotalSeconds -lt 60){ Start-Sleep -Milliseconds 300; $top=[CiW]::TopOf([uint32]$p.Id,'YUMRAM Setup') }
    if($top -eq [IntPtr]::Zero){ throw "${tag}: the setup window did not appear" }
    Start-Sleep -Milliseconds 800
    Say ("{0}: setup window controls: {1}" -f $tag,(@([CiW]::Kids($top) | ForEach-Object { [CiW]::Text($_) } | Where-Object { $_ }) -join ' | '))
    $edit=Find-Kid $top 'EDIT' ''; if(-not $edit){ throw "${tag}: no folder box" }
    [void][CiW]::SendMessage($edit,0x000C,[IntPtr]::Zero,$dir)
    Save-Screen "$tag-1-setup.png"
    $go=Find-Kid $top 'BUTTON' 'Install'; if(-not $go){ throw "${tag}: no Install button" }
    [void][CiW]::SendMessage($go,0x00F5,[IntPtr]::Zero,[IntPtr]::Zero)
    $sw.Restart(); $done=$false
    while(-not $done -and $sw.Elapsed.TotalSeconds -lt 180 -and -not $p.HasExited){ Start-Sleep -Milliseconds 500
        $txt=@([CiW]::Kids($top) | ForEach-Object { [CiW]::Text($_) })
        if($txt -match 'Could not install'){ throw ("${tag}: setup says: "+(@($txt -match 'Could not install')[0])) }
        if(($txt -match '^Installed\.') -and ($txt -contains 'Finish')){ $done=$true } }
    if(-not $done){ throw "${tag}: setup did not say Installed. in 180 s" }
    Save-Screen "$tag-2-installed.png"
    if($NoFinish){ [void][CiW]::SendMessage($top,0x0010,[IntPtr]::Zero,[IntPtr]::Zero); Say "${tag}: -NoFinish: window closed, YUMRAM not started" }
    else{ $fin=Find-Kid $top 'BUTTON' 'Finish'; [void][CiW]::SendMessage($fin,0x00F5,[IntPtr]::Zero,[IntPtr]::Zero); Say "${tag}: Finish pressed (Start YUMRAM left ticked)" }
    if(-not $p.WaitForExit(60000)){ throw "${tag}: setup did not close" }
    return $p.ExitCode
}
# Read while YUMRAM is writing to it (run 51207591043: ReadAllText lets nobody write, and failed when YUMRAM just did).
function Read-Log([string]$log){
    # While YUMRAM writes a line, Windows refuses every reader, so this tries again for a while. Never a text that wasn't read.
    for($i=0;$i -lt 20;$i++){
        try{ $s=New-Object IO.StreamReader((New-Object IO.FileStream($log,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]'ReadWrite,Delete'))); try{ return $s.ReadToEnd() }finally{ $s.Dispose() } }
        catch{ $why=$_.Exception.GetBaseException().Message; Start-Sleep -Milliseconds 250 }
    }
    throw ('YUMRAM.log not read, 20 tries: '+$why)
}
function Get-LogTail([string]$log,[long]$from){ if(-not (Test-Path -LiteralPath $log)){ return '' }; $all=Read-Log $log; if($from -gt $all.Length){ $from=0 }; return $all.Substring([int]$from) }
function Wait-YumOpen([string]$dir,[long]$logFrom,[string]$tag,[int]$sec){
    # Opened = the log (written by this start) says "loading main UI" AND a visible top-level window titled "YUMRAM"
    # belongs to the YUMRAM process tree. Failed = STARTUP/BOOTSTRAP ERROR in this start's log, or time out.
    $log=Join-Path $dir 'YUMRAM.log'; $sw=[Diagnostics.Stopwatch]::StartNew(); $r=[ordered]@{Opened=$false;Error='';Ui=$false;Window=$false;Tops=''}; $unread=''
    while($sw.Elapsed.TotalSeconds -lt $sec){ Start-Sleep -Seconds 2
        try{ $t=Get-LogTail $log $logFrom; $unread='' }catch{ $unread=$_.Exception.Message; Say ("$tag "+$unread); continue }
        if($t -match '(STARTUP|BOOTSTRAP) ERROR[^\r\n]*'){ $r.Error=$Matches[0]; break }
        $r.Ui=($t -match 'Startup phase: loading main UI\.')
        $pids=@(Get-YumProcs $dir | ForEach-Object { [string]$_.ProcessId })
        $tops=@([CiW]::VisibleTops()); $r.Tops=($tops -join ' ; ')
        $r.Window=@($tops | Where-Object { $_ -match '^(\d+)\|YUMRAM$' -and $pids -contains $Matches[1] }).Count -gt 0
        if($r.Ui -and $r.Window){ Start-Sleep -Seconds 5; try{ $t=Get-LogTail $log $logFrom }catch{ $unread=$_.Exception.Message; Say ("$tag "+$unread); continue }; if($t -match '(STARTUP|BOOTSTRAP) ERROR[^\r\n]*'){ $r.Error=$Matches[0] }else{ $r.Opened=$true }; break } }
    if($unread -and -not $r.Opened -and -not $r.Error){ $r.Error=$unread }
    Save-Screen "$tag-3-after-finish.png"
    try{ Copy-Item -LiteralPath $log -Destination (Join-Path $Out "$tag-YUMRAM.log") -Force }catch{}
    return [pscustomobject]$r
}
function Get-YumProcs([string]$dir){
    # The launcher starts Windows PowerShell (System32) with -File "<install>\App\YUMRAM.ps1", so match the command line
    # too, not only programs inside the folder (CI run 49400140045 missed the main window's process this way).
    $d=$dir.TrimEnd('\')
    return @(Get-CimInstance Win32_Process | Where-Object { [string]$_.ExecutablePath -like ($d+'\*') -or ([string]$_.CommandLine).IndexOf($d+'\',[StringComparison]::OrdinalIgnoreCase) -ge 0 -or ([string]$_.Name -eq 'powershell.exe' -and [string]$_.CommandLine -match '-EncodedCommand') })
}
function Stop-Yum([string]$dir){
    # Throwaway runner: end this YUMRAM (its window's process and the launcher) so the next part starts clean.
    foreach($x in @(Get-YumProcs $dir)){ try{ Stop-Process -Id $x.ProcessId -Force }catch{} }
    $sw=[Diagnostics.Stopwatch]::StartNew(); do{ Start-Sleep -Milliseconds 500; $m=$null; $held=[Threading.Mutex]::TryOpenExisting('Local\YUMRAM-V5-SingleInstance',[ref]$m); if($m){ $m.Dispose() } }while($held -and $sw.Elapsed.TotalSeconds -lt 30)
    # A YUMRAM left running makes the next part's start only show THAT window (single instance): never go on.
    if($held){ throw "a YUMRAM is still running after ending the one in $dir - the next part could not be trusted" }
}
function Get-Ver([string]$dir){ $v=Join-Path $dir 'VERSION'; if(Test-Path -LiteralPath $v){ ([IO.File]::ReadAllText($v)).Trim() }else{ '(none)' } }

if([IO.Path]::GetFileName($Setup) -notmatch '^YUMRAM-Setup-(\d+\.\d+\.\d+)\.exe$'){ throw 'The candidate setup must be named YUMRAM-Setup-<version>.exe' }; $newVer=$Matches[1]; Say "candidate setup $Setup ($newVer); control $Setup288"
$base=Join-Path $env:LOCALAPPDATA 'YumCiSetupWindow'
try{
    # ---- A fresh install with the window, defaults, Finish
    $dirA=Join-Path $base 'fresh'; $rc=Invoke-SetupWindow $Setup $dirA 'A'
    Check ($rc -eq 0) 'A the setup window finished (exit 0 = Finish)' "exit $rc"
    if(-not $NoFinish){ $o=Wait-YumOpen $dirA 0 'A' $OpenSec
        Check $o.Opened 'A after Finish, YUMRAM opens: main window shown, "loading main UI" logged, no start-up error' ("ui {0} window {1} error '{2}' | windows: {3}" -f $o.Ui,$o.Window,$o.Error,$o.Tops)
        Check (-not (Test-Path -LiteralPath (Join-Path $dirA 'install-choices.json'))) 'A the setup choices were applied (install-choices.json used up)'
        Stop-Yum $dirA }

    # ---- B control: the broken 5.28.8 window install must NOT open (else this test could not see that bug)
    $dirR=Join-Path $base 'repair'; $rc=Invoke-SetupWindow $Setup288 $dirR 'B'
    Check ($rc -eq 0 -and (Get-Ver $dirR) -eq '5.28.8') 'B the 5.28.8 setup window installed 5.28.8' ("exit $rc, VERSION $(Get-Ver $dirR)")
    if(-not $NoFinish){ $o=Wait-YumOpen $dirR 0 'B' 60
        Check (-not $o.Opened) 'B control: 5.28.8 does NOT open after its own setup window (the known bug - this test can see it)' ("ui {0} window {1} error '{2}'" -f $o.Ui,$o.Window,$o.Error)
        Stop-Yum $dirR }

    # ---- C the new setup window over the broken 5.28.8 install repairs it
    $logR=Join-Path $dirR 'YUMRAM.log'; $from=$(if(Test-Path -LiteralPath $logR){ (Read-Log $logR).Length }else{ 0 })
    $rc=Invoke-SetupWindow $Setup $dirR 'C'
    Check ($rc -eq 0 -and (Get-Ver $dirR) -eq $newVer) 'C the new setup window installed over 5.28.8' ("exit $rc, VERSION $(Get-Ver $dirR)")
    if(-not $NoFinish){ $o=Wait-YumOpen $dirR $from 'C' $OpenSec
        Check $o.Opened 'C after Finish, the repaired YUMRAM opens: main window, "loading main UI", no start-up error' ("ui {0} window {1} error '{2}' | windows: {3}" -f $o.Ui,$o.Window,$o.Error,$o.Tops)
        Check (-not (Test-Path -LiteralPath (Join-Path $dirR 'install-choices.json'))) 'C the leftover setup choices were applied (install-choices.json used up)'
        Stop-Yum $dirR }
}catch{ $fails++; Say ('FAIL stopped: '+$_.Exception.Message); Save-Screen 'stopped.png' }
finally{ try{ Stop-Yum $base }catch{} }
Say ("RESULT: {0} FAIL" -f $fails)
[IO.File]::WriteAllLines((Join-Path $Out 'result.txt'),$lines)
if($fails){ exit 1 }; exit 0
