#requires -Version 5.1
# QA, 29 Dec 2026: published versions in a folder that carries the mark a cloud folder has (Windows' Cloud Files functions). No OneDrive, no sync, no account.
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. No app code is built or changed.
#   M1  the mark is there: Windows' own tool (fsutil) names a mark of the cloud kind on the folder above YUMRAM and on YUMRAM's folder
#   M2  FACT row: does an ordinary program (PowerShell, and a small .NET program like YUMRAM.exe) see the mark in the folder's attributes?
#   U1  5.29.2's own look before an update, called by this test for that folder: what does it say? (FACT row, passes when it gave an answer)
#   U2  5.28.4 lies there, a newer version is out, automatic updates are on: is it updated, or refused and opened again as the old version?
# U2 passes when one of the two was seen for certain; the line says which.
param([Parameter(Mandatory=$true)][string]$Out,[string]$Tag='v5.28.4')
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='CloudFolder'
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0; $script:Notes=0; $script:Pids=@()
function Import-From([string]$File,[string[]]$Names,[switch]$Types){
    $f=$(if([IO.Path]::IsPathRooted($File)){ $File }else{ Join-Path $PSScriptRoot $File }); $tk=$null; $er=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($f,[ref]$tk,[ref]$er); if($er.Count){ throw "$File does not parse" }
    $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
    foreach($n in $Names){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n in $File" }; $x.Extent.Text }
    if($Types){ foreach($l in [IO.File]::ReadAllLines($f)){ if($l -match '^Add-Type '){ $l } } }
}
foreach($t in @(Import-From 'GuardStatus5290.ps1' @('Say','Result','Invoke-Native','Read-LogShared','Get-WindowAnswer','Find-All','Move-Pointer','Move-PointerToTaskbar','Find-SecurityButton') -Types)){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SecurityPage5293.ps1' @('Note','Finish','Set-Config','Stop-Yum','Start-Yum','Invoke-El'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'IdentifyServices.ps1' @('Get-El','Install-Qa','Get-Text'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'PagesA.ps1' @('New-Cond','Save-Screen'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SettingsSteps5290.ps1' @('Get-YumProcs'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'StartHunt.ps1' @('Clean'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'LinkedFolder5284.ps1' @('Get-Yum','Get-Version','Get-Lines','Watch-Yum'))){ . ([scriptblock]::Create($t)) }
Add-Type -AssemblyName System.Drawing,System.Windows.Forms,UIAutomationClient,UIAutomationTypes
$pics=Join-Path $Out 'pictures'; New-Item -ItemType Directory -Path $pics -Force | Out-Null
$above=Join-Path $env:USERPROFILE 'QaCloud'; $dir=Join-Path $above 'YUMRAM'; $copy='BMJ Software\YUMRAM NoPrompt'; $old=$Tag.TrimStart('v')
$code=@'
using System; using System.Runtime.InteropServices; using Microsoft.Win32.SafeHandles;
public static class QaCloud {
  [StructLayout(LayoutKind.Sequential)] public struct Reg { public uint Size; [MarshalAs(UnmanagedType.LPWStr)] public string Name; [MarshalAs(UnmanagedType.LPWStr)] public string Version; public IntPtr RootId; public uint RootIdLen; public IntPtr FileId; public uint FileIdLen; public Guid Provider; }
  [StructLayout(LayoutKind.Sequential)] public struct Pol { public uint Size; public ushort Hyd; public ushort HydMod; public ushort Pop; public ushort PopMod; public uint InSync; public uint HardLink; public uint Manage; }
  [DllImport("cldapi.dll", CharSet=CharSet.Unicode)] static extern int CfRegisterSyncRoot(string path, ref Reg r, ref Pol p, uint flags);
  [DllImport("cldapi.dll", CharSet=CharSet.Unicode)] static extern int CfUnregisterSyncRoot(string path);
  [DllImport("cldapi.dll")] static extern int CfConvertToPlaceholder(SafeFileHandle h, IntPtr id, uint len, uint flags, out long usn, IntPtr over);
  [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)] static extern SafeFileHandle CreateFileW(string n, uint access, uint share, IntPtr sec, uint how, uint flags, IntPtr t);
  [DllImport("ntdll.dll")] public static extern sbyte RtlQueryProcessPlaceholderCompatibilityMode();
  public static int Register(string path) {
    Reg r = new Reg(); r.Size = (uint)Marshal.SizeOf(typeof(Reg)); r.Name = "QA test"; r.Version = "1"; r.Provider = new Guid("5b1a9d0e-6d0f-4f0b-9a55-1f2a3c4d5e6f");
    Pol p = new Pol(); p.Size = (uint)Marshal.SizeOf(typeof(Pol)); p.Hyd = 3; p.Pop = 3;
    return CfRegisterSyncRoot(path, ref r, ref p, 2 | 4);
  }
  public static int Unregister(string path) { return CfUnregisterSyncRoot(path); }
  public static int Convert(string path) {
    using (SafeFileHandle h = CreateFileW(path, 0xC0000000, 7, IntPtr.Zero, 3, 0x02000000 | 0x00200000, IntPtr.Zero)) {
      if (h.IsInvalid) return Marshal.GetHRForLastWin32Error();
      IntPtr id = Marshal.StringToHGlobalUni("qa"); long usn; try { return CfConvertToPlaceholder(h, id, 6, 1, out usn, IntPtr.Zero); } finally { Marshal.FreeHGlobal(id); }
    }
  }
}
'@
Add-Type -TypeDefinition $code
function Get-Mark([string]$Path){ $o=(Invoke-Native { fsutil reparsepoint query "$Path" }) -join ' '; if($o -match '0x([0-9a-fA-F]{8})'){ return $Matches[1].ToLowerInvariant() }; return ('none ('+$o.Substring(0,[Math]::Min(80,$o.Length))+')') }
function Get-Published([string]$T){
    $n='YUMRAM-Setup-{0}.exe' -f $T.TrimStart('v'); $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$T" }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
    $d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $T --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $file=Join-Path $d $n; if((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $sha){ throw 'not the published file' }; return $file
}
try{
    $os=Get-CimInstance Win32_OperatingSystem; Say ('Machine: {0} build {1}' -f $os.Caption,$os.BuildNumber)
    try{ Set-MpPreference -SubmitSamplesConsent NeverSend -ErrorAction Stop }catch{ Say ('setting "never send samples": {0}' -f $_.Exception.Message) }; Start-Sleep 3
    $sc=[int](Get-MpPreference).SubmitSamplesConsent; Say ('samples: {0} (2 = never sent; not equal to a home PC with Windows'' defaults)' -f $sc); if($sc -ne 2){ throw 'NO RESULT: this machine might send samples' }
    # 5.29.2 in an ordinary folder, only to read its own look from it; 5.28.4 where the mark will be
    $five=Get-Published 'v5.29.2'; $keep=$dir; $dir=Join-Path $Out 'five'; Install-Qa $five; $dir=$keep
    New-Item -ItemType Directory -Path $above -Force | Out-Null; Install-Qa (Get-Published $Tag)
    $a=[QaCloud]::Register($above); $b=[QaCloud]::Convert($dir); Say ('made a cloud folder: 0x{0:X8}; YUMRAM''s folder in it: 0x{1:X8}' -f $a,$b)
    $m1=Get-Mark $above; $m2=Get-Mark $dir; $isCloud={ param($m) $m -match '^9000[0-9a-f]01a$' }
    Result 'M1' ((& $isCloud $m1) -and (& $isCloud $m2)) ('mark on the folder above: {0}; on YUMRAM''s folder: {1}' -f $m1,$m2)
    if(-not (& $isCloud $m1) -and -not (& $isCloud $m2)){ throw 'NO RESULT: the mark was not made' }
    # an ordinary .NET program, built here, as YUMRAM.exe is one
    $src='class P { static int Main(string[] a) { int r = 0; foreach (string p in a) { System.IO.FileAttributes x = System.IO.File.GetAttributes(p); System.Console.WriteLine((x & System.IO.FileAttributes.ReparsePoint) != 0 ? "seen" : "not seen"); } return r; } }'
    $exe=Join-Path $Out 'qa-attributes.exe'; Add-Type -TypeDefinition $src -OutputAssembly $exe -OutputType ConsoleApplication; $n=@(Invoke-Native { & $exe $above $dir })
    $ps=@(foreach($p in $above,$dir){ if([IO.File]::GetAttributes($p) -band [IO.FileAttributes]::ReparsePoint){ 'seen' }else{ 'not seen' } })
    Result 'M2' ($n.Count -eq 2 -and $ps.Count -eq 2) ('PowerShell: above {0}, YUMRAM''s folder {1} (mode {2}); a .NET program: above {3}, YUMRAM''s folder {4}' -f $ps[0],$ps[1],[QaCloud]::RtlQueryProcessPlaceholderCompatibilityMode(),$n[0],$n[1])
    foreach($t in @(Import-From (Join-Path $Out 'five\Core\Updates.ps1') @('Get-YumUpdateInstallBlock'))){ . ([scriptblock]::Create($t)) }
    function Get-YumUpdateRollback{ return $null }; function Get-YumUpdateAttempts{ return $null }; function Get-YumInstallRoot{ return $dir }
    $says=[string](Get-YumUpdateInstallBlock -Version '9.9.9' -Root $dir); $plain=[string](Get-YumUpdateInstallBlock -Version '9.9.9' -Root (Join-Path $Out 'five'))
    Result 'U1' ($plain -eq '') ('5.29.2''s look: in the cloud folder "{0}"; in an ordinary folder "{1}" (nothing = it would install)' -f $says,$plain)
    Set-Config @{UpdateCheckEnabled=$true;Logging=$true;UpdateLastCheck=(Get-Date).AddMinutes(-12).ToString('o')}; Start-Yum
    $w=Watch-Yum 1 35; Start-Sleep 60; $v=Get-Version; $no=@(Get-Lines 'Updater: update not applied'); foreach($l in $no){ Say ('    log: {0}' -f (Clean $l)) }; Save-Screen 'after'
    $upd=($w.Rounds -eq 1 -and $v -ne $old -and -not $no.Count); $ref=($w.Rounds -eq 1 -and $v -eq $old -and $no.Count -ge 1)
    if(-not $upd -and -not $ref){ foreach($l in @(Get-Lines '(?i)updat' | Select-Object -Last 10)){ Say ('    log: {0}' -f (Clean $l)) } }
    Result 'U2' ($upd -or $ref) ('5.28.4 in the cloud folder: {0}. Version now {1}, YUMRAM open: {2}' -f $(if($upd){ 'UPDATED' }elseif($ref){ 'REFUSED, the old version opened again' }else{ 'neither was seen' }),$v,@(Get-Yum).Count)
    Say 'DOWNLOADS: 1 installer of 5.29.2, 1 of 5.28.4, 1 zip of the newest version by YUMRAM itself, if it got that far'
}catch{ Result 'WHOLE' $false ('error: {0} (line {1})' -f (Clean $_.Exception.Message),$_.InvocationInfo.ScriptLineNumber); Save-Screen 'error' }
$ran=@($script:Rows | Where-Object { $_.Id -ne 'WHOLE' }).Count; Result 'END' ($ran -eq 4) ('rows run / rows planned: {0} / 4' -f $ran)
Stop-Yum; try{ [void][QaCloud]::Unregister($above) }catch{}; Finish
