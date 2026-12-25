#requires -Version 5.1
# QA, 24 Dec 2026 (line 187): the question before a Store app is removed. Does Enter alone remove it?
# GITHUB'S MACHINES ONLY. It stops at once anywhere else.
# The real question window is opened, and a key is sent to it as a Windows key message (not typed on a keyboard, and no
# mouse). No app is removed: the test only reads the window's answer. New version: the question comes from the page's own
# function. Published 5.29.0: the page has no such function, so its call is copied from UI\UninstallerPage.ps1.
#  S0  control: the question for an ordinary program. Enter must say yes there, in both versions. It proves the key arrives.
#  S1  Store app, Enter right after the window opened: the answer must be no.
#  S2  Store app, Esc: the answer must be no.
#  S3  the question says that what is saved inside the app is deleted.
param([Parameter(Mandatory=$true)][string]$App,[Parameter(Mandatory=$true)][string]$Out)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true' -or (-not (Test-Path 'D:\a') -and -not (Test-Path 'C:\a'))){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
function Say([string]$T){ Write-Output ('[{0:HH:mm:ss}] {1}' -f (Get-Date).ToUniversalTime(),$T) }
$script:Fail=0; $script:Rows=0
function Row([bool]$Ok,[string]$Name,[string]$Text){ $script:Rows++; if(-not $Ok){ $script:Fail++ }; Say ('{0} {1}: {2}' -f $(if($Ok){'PASS'}else{'FAIL'}),$Name,$Text) }

Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
Add-Type -TypeDefinition @'
using System; using System.Text; using System.Runtime.InteropServices;
public static class QaKey {
  delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc f, IntPtr l);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  public static string Class(IntPtr h) { var s = new StringBuilder(200); GetClassName(h, s, 200); return s.ToString(); }
  public static IntPtr Mine(uint pid) {
    IntPtr found = IntPtr.Zero;
    EnumWindows(delegate(IntPtr h, IntPtr l) { uint p; GetWindowThreadProcessId(h, out p); if (p == pid && IsWindowVisible(h)) { string c = Class(h); if (c.StartsWith("HwndWrapper") || c == "#32770") { found = h; return false; } } return true; }, IntPtr.Zero);
    return found;
  }
  public static void Key(IntPtr h, int vk) { PostMessage(h, 0x0100, (IntPtr)vk, (IntPtr)1); PostMessage(h, 0x0101, (IntPtr)vk, unchecked((IntPtr)(long)0xC0000001)); }
  public static void Close(IntPtr h) { PostMessage(h, 0x0010, IntPtr.Zero, IntPtr.Zero); }
}
'@

. (Join-Path $App 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
$os=Get-CimInstance Win32_OperatingSystem
$new=[bool](Get-Command Get-YumUninstallQuestion -ErrorAction SilentlyContinue)
Say ('Machine: {0} build {1}; app {2}; the question comes from {3}' -f $os.Caption,$os.BuildNumber,$env:APP_REF,$(if($new){'the page''s own function'}else{'the page''s call, copied (5.29.0 has no function for it)'}))

function Get-Question([string]$Kind){
    $p=[pscustomobject]@{Kind=$Kind;Name='QA Example';Advice='Your call';Why='x'}
    if($new){ return (Get-YumUninstallQuestion -Program $p) }
    $store=($Kind -eq 'Store')
    return @{Title='YUMRAM - Uninstall';Heading=$(if($store){'Remove the Store app "{0}"?' -f $p.Name}else{'Uninstall "{0}"?' -f $p.Name})
        Message=$(if($store){'You can get it back from the Microsoft Store.'}else{'Its own uninstaller opens now - follow its steps (Windows may ask for permission). YUMRAM waits until Windows no longer lists it. If you cancel the uninstaller, nothing else happens.'})
        Option='Also remove the safe leftovers it leaves behind'
        OptionNote='Only once it is really gone: its program folder, shortcuts, start-with-Windows entries and list entry. Folders go to the Recycle Bin, entries are backed up. Its settings and anything that may be yours (saves, documents) are listed for you to decide.'
        OkText=$(if($store){'Remove'}else{'Uninstall'});Warning=$false}
}
function Ask([string]$Kind,[int]$Vk){
    # Opens the question, sends one key 1.5 s after the window is there, and closes the window after 6 s more if the key did nothing.
    $q=Get-Question $Kind
    $st=@{Hwnd=[IntPtr]::Zero;Class='';Front=$false;KeyDid=$true;Sent=$false;Ticks=0}
    $t=New-Object Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(500); $t.Tag=@{S=$st;Vk=$Vk}
    $t.Add_Tick({ param($s,$e)
        $x=$s.Tag.S; $x.Ticks++
        if($x.Hwnd -eq [IntPtr]::Zero){ $h=[QaKey]::Mine([uint32]$PID); if($h -ne [IntPtr]::Zero){ $x.Hwnd=$h; $x.Class=[QaKey]::Class($h); $x.Found=$x.Ticks }; return }
        if(-not $x.Sent -and $x.Ticks -ge ($x.Found+3)){ [void][QaKey]::SetForegroundWindow($x.Hwnd); $x.Front=([QaKey]::GetForegroundWindow() -eq $x.Hwnd); [QaKey]::Key($x.Hwnd,$s.Tag.Vk); $x.Sent=$true; $x.SentAt=$x.Ticks; return }
        if($x.Sent -and $x.Ticks -ge ($x.SentAt+12)){ if([QaKey]::IsWindow($x.Hwnd)){ $x.KeyDid=$false; [QaKey]::Close($x.Hwnd) }; $s.Stop() }
        if($x.Ticks -gt 60){ $s.Stop() }
    })
    $t.Start(); $ans=$null
    try{ $ans=Show-YumConfirmOption @q }finally{ $t.Stop() }
    return [pscustomobject]@{Ok=[bool]($ans -and $ans.Ok);Class=[string]$st.Class;Front=[bool]$st.Front;Sent=[bool]$st.Sent;KeyDid=[bool]$st.KeyDid;Message=[string]$q.Message;Title=[string]$q.Title}
}
function Tell($r){ return ('answer yes: {0}; window kind {1}; in front {2}; key sent {3}; the key closed the window {4}' -f $r.Ok,$(if($r.Class -eq '#32770'){'Windows'' plain box (YUMRAM''s own window was not built)'}elseif($r.Class){'YUMRAM''s own window'}else{'none found'}),$r.Front,$r.Sent,$r.KeyDid) }

$c=Ask 'Program' 13
if(-not ($c.Sent -and $c.KeyDid -and $c.Ok -and $c.Class -like 'HwndWrapper*')){ Say ('NO RESULT: the control did not work, so nothing below would prove anything. '+(Tell $c)); Say 'SUMMARY: no result'; exit 5 }
Row $true 'S0-control' ('ordinary program, Enter: '+(Tell $c))

$r=Ask 'Store' 13
Row ($r.Sent -and $r.KeyDid -and -not $r.Ok) 'S1-enter' ('Store app, Enter right after opening: '+(Tell $r))
$e=Ask 'Store' 27
Row ($e.Sent -and $e.KeyDid -and -not $e.Ok) 'S2-esc' ('Store app, Esc: '+(Tell $e))
Row ($r.Message -match 'deletes everything that is saved inside this app') 'S3-says-it' ('the question''s text: "{0}"; title: "{1}"' -f $r.Message,$r.Title)
# S4 (25 Dec): the short text "What is it?" for a Store app YUMRAM has no description for. It must not promise that the app can be got back.
$about=[string](Get-YumProgramDescription -Program ([pscustomobject]@{Name='QA Made-up Store App';Publisher='';Kind='Store'}))
Row ($about -match 'Microsoft Store app' -and $about -notmatch '(?i)get it back') 'S4-description' ('the description of a Store app without a known kind: "{0}"' -f $about)

Say ('SUMMARY: part StoreQuestion, {0} rows, {1} failed. Not shown here: a real keyboard, the mouse, a screen reader, the page around the question, and a real Store app being removed.' -f $script:Rows,$script:Fail)
exit $(if($script:Fail){1}else{0})
