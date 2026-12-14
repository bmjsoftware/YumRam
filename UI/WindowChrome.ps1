#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
if(-not (Get-Command Add-YumCompiledType -ErrorAction SilentlyContinue)){ . (Join-Path $PSScriptRoot '..\Core\TypeCache.ps1') }
# 5.16.2 (user: "make it not look like a PowerShell program - the top bar and the taskbar"). YUMRAM runs inside
# powershell.exe, so Windows showed PowerShell's icon in the title bar and on the taskbar, grouped it with PowerShell
# and pinned PowerShell. Now: YUMRAM's own icon on every window, its own taskbar identity (AppUserModelID; pinning
# starts YUMRAM.exe), and a dark title bar in YUMRAM's colours (Windows 11; Windows 10 gets the dark title bar).

if(-not ('YumWindowChrome' -as [type])){
    Add-YumCompiledType -TypeName 'YumWindowChrome' -Source @'
using System; using System.Runtime.InteropServices;
public static class YumWindowChrome {
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern int SetCurrentProcessExplicitAppUserModelID(string appId);
    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
    [DllImport("shell32.dll")] static extern int SHGetPropertyStoreForWindow(IntPtr hwnd, ref Guid riid, [MarshalAs(UnmanagedType.Interface)] out IPropertyStore store);
    [DllImport("ole32.dll")] static extern int PropVariantClear(ref PROPVARIANT pv);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern void SHChangeNotify(int eventId, uint flags, string item1, IntPtr item2);

    // 5.27.6: after a shortcut's icon changed - the shell redraws it (taskbar, Start, desktop).
    public static void ShortcutChanged(string path) { try { SHChangeNotify(0x00002000, 0x0005, path, IntPtr.Zero); SHChangeNotify(0x08000000, 0, null, IntPtr.Zero); } catch { } }

    // 5.28.3: a shortcut's taskbar identity (System.AppUserModel.ID), so a pin groups with the running window.
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern int SHGetPropertyStoreFromParsingName(string path, IntPtr bindCtx, int flags, ref Guid riid, [MarshalAs(UnmanagedType.Interface)] out IPropertyStore store);
    public static string GetShortcutAppId(string path) {
        IPropertyStore store = null;
        try {
            Guid iid = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99");
            if (SHGetPropertyStoreFromParsingName(path, IntPtr.Zero, 0, ref iid, out store) != 0 || store == null) return null;
            var key = new PROPERTYKEY(AppModel, 5); PROPVARIANT pv;
            if (store.GetValue(ref key, out pv) != 0) return null;
            try { return pv.vt == 31 ? Marshal.PtrToStringUni(pv.p) : null; } finally { PropVariantClear(ref pv); }
        } catch { return null; }
        finally { if (store != null) Marshal.ReleaseComObject(store); }
    }
    public static bool SetShortcutAppId(string path, string appId) {
        IPropertyStore store = null;
        try {
            Guid iid = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99");
            if (SHGetPropertyStoreFromParsingName(path, IntPtr.Zero, 2, ref iid, out store) != 0 || store == null) return false;
            Set(store, 5, appId); store.Commit(); return true;
        } catch { return false; }
        finally { if (store != null) Marshal.ReleaseComObject(store); }
    }

    [StructLayout(LayoutKind.Sequential, Pack = 4)] struct PROPERTYKEY { public Guid fmtid; public uint pid; public PROPERTYKEY(Guid g, uint p) { fmtid = g; pid = p; } }
    [StructLayout(LayoutKind.Explicit)] struct PROPVARIANT { [FieldOffset(0)] public ushort vt; [FieldOffset(8)] public IntPtr p; [FieldOffset(16)] public IntPtr pad; }
    [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPropertyStore {
        int GetCount(out uint count);
        int GetAt(uint index, out PROPERTYKEY key);
        int GetValue(ref PROPERTYKEY key, out PROPVARIANT pv);
        int SetValue(ref PROPERTYKEY key, ref PROPVARIANT pv);
        int Commit();
    }
    static readonly Guid AppModel = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3");

    // Taskbar identity of the whole process (call before the first window shows).
    public static bool SetProcessAppId(string appId) { try { return SetCurrentProcessExplicitAppUserModelID(appId) == 0; } catch { return false; } }

    // Taskbar identity of one window + what "pin to taskbar" starts and shows.
    public static bool SetWindowIdentity(IntPtr hwnd, string appId, string relaunchCommand, string displayName, string iconResource) {
        IPropertyStore store = null;
        try {
            Guid iid = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99");
            if (SHGetPropertyStoreForWindow(hwnd, ref iid, out store) != 0 || store == null) return false;
            Set(store, 5, appId);
            if (!String.IsNullOrEmpty(relaunchCommand)) {
                Set(store, 2, relaunchCommand);
                Set(store, 4, displayName);
                if (!String.IsNullOrEmpty(iconResource)) Set(store, 3, iconResource);
            }
            store.Commit();
            return true;
        } catch { return false; }
        finally { if (store != null) Marshal.ReleaseComObject(store); }
    }
    static void Set(IPropertyStore store, uint pid, string value) {
        var key = new PROPERTYKEY(AppModel, pid);
        var pv = new PROPVARIANT(); pv.vt = 31; pv.p = Marshal.StringToCoTaskMemUni(value ?? "");
        try { store.SetValue(ref key, ref pv); } finally { PropVariantClear(ref pv); }
    }

    // Dark title bar; on Windows 11 also YUMRAM's caption, text and border colours (COLORREF 0x00BBGGRR).
    public static void SetCaption(IntPtr hwnd, int caption, int text, int border) { SetCaption(hwnd, caption, text, border, true); }
    // 5.27.6: light themes get a light title bar (dark caption buttons) - otherwise Windows 11 draws white min/max/close on white.
    public static void SetCaption(IntPtr hwnd, int caption, int text, int border, bool dark) {
        int on = dark ? 1 : 0;
        try { if (DwmSetWindowAttribute(hwnd, 20, ref on, 4) != 0) DwmSetWindowAttribute(hwnd, 19, ref on, 4); } catch { }
        try { DwmSetWindowAttribute(hwnd, 35, ref caption, 4); } catch { }
        try { DwmSetWindowAttribute(hwnd, 36, ref text, 4); } catch { }
        try { DwmSetWindowAttribute(hwnd, 34, ref border, 4); } catch { }
    }
}
'@
}

$script:YumAppId='YUMRAM.App'
function Get-YumAppId {
    # 5.28.3 (user: "taskbar still shows purple"): Windows' taskbar remembers the icon per app ID and kept showing the
    # first one it saw (Classic purple) whatever the theme. Each accent colour gets its own ID, so a theme's icon shows.
    $acc='A855F7'; try{ $acc=(Convert-YumThemeHex '#A855F7').TrimStart('#'); if($acc.Length -eq 8){ $acc=$acc.Substring(2) } }catch{}
    if($acc -ieq 'A855F7' -or $acc -notmatch '^[0-9A-Fa-f]{6}$'){ return $script:YumAppId }
    return ($script:YumAppId+'.'+$acc.ToUpperInvariant())
}
$script:YumWindowIcon=$null

function Get-YumColorRef([string]$Hex){
    $h=$Hex.TrimStart('#'); if($h.Length -eq 8){ $h=$h.Substring(2) }; $r=[Convert]::ToInt32($h.Substring(0,2),16); $g=[Convert]::ToInt32($h.Substring(2,2),16); $b=[Convert]::ToInt32($h.Substring(4,2),16)
    return [int]($r -bor ($g -shl 8) -bor ($b -shl 16))
}

function ConvertTo-YumThemedIcon {
    # Rotates the icon's colours from the Classic purple to the theme's accent (white and transparent stay). Hue only,
    # so the gradient keeps its look. Returns $null when the accent is the design purple #A855F7 (nothing to change).
    param($Frames,$Frame)
    $acc=Convert-YumThemeHex '#A855F7'
    if($acc -eq '#A855F7' -or $acc -notmatch '^#?([0-9A-Fa-f]{2})?([0-9A-Fa-f]{6})$'){ return $null }
    $h=$Matches[2]; $c=[System.Drawing.Color]::FromArgb([Convert]::ToInt32($h.Substring(0,2),16),[Convert]::ToInt32($h.Substring(2,2),16),[Convert]::ToInt32($h.Substring(4,2),16))
    $src=$Frame; if($null -eq $src){ $src=@($Frames | Where-Object { $_.PixelWidth -le 64 } | Sort-Object PixelWidth -Descending)[0]; if($null -eq $src){ $src=$Frames[0] } }
    $bmp=New-Object System.Windows.Media.Imaging.FormatConvertedBitmap($src,[System.Windows.Media.PixelFormats]::Bgra32,$null,0)
    $w=$bmp.PixelWidth; $hh=$bmp.PixelHeight; $stride=$w*4; $px=New-Object byte[] ($stride*$hh); $bmp.CopyPixels($px,$stride,0)
    # 5.28.3: shift from the icon's own average colour (magenta, about 202,80,201), not from #A855F7 - shifting from
    # #A855F7 left every theme's icon off-colour (Midnight blue came out indigo). Lightness moves toward the accent too.
    $sr=0.0; $sg=0.0; $sb=0.0; $sn=0
    for($i=0;$i -lt $px.Length;$i+=4){ if($px[$i+3] -lt 200){ continue }; $mx=[math]::Max($px[$i+2],[math]::Max($px[$i+1],$px[$i])); $mn=[math]::Min($px[$i+2],[math]::Min($px[$i+1],$px[$i])); if($mx-$mn -lt 30){ continue }; $sr+=$px[$i+2]; $sg+=$px[$i+1]; $sb+=$px[$i]; $sn++ }
    $base=if($sn -gt 0){ [System.Drawing.Color]::FromArgb([int]($sr/$sn),[int]($sg/$sn),[int]($sb/$sn)) }else{ [System.Drawing.Color]::FromArgb(168,85,247) }
    $shift=$c.GetHue()-$base.GetHue(); $satK=[math]::Min(1.6,[math]::Max(0.35,$c.GetSaturation()/[math]::Max(0.2,$base.GetSaturation()))); $lShift=$c.GetBrightness()-$base.GetBrightness()
    for($i=0;$i -lt $px.Length;$i+=4){
        if($px[$i+3] -eq 0){ continue }
        $b=$px[$i]/255.0; $g=$px[$i+1]/255.0; $r=$px[$i+2]/255.0
        $mx=[math]::Max($r,[math]::Max($g,$b)); $mn=[math]::Min($r,[math]::Min($g,$b)); $d=$mx-$mn; if($d -lt 0.08){ continue }   # white / grey: keep
        $l=($mx+$mn)/2; $s=if($l -lt 0.5){$d/($mx+$mn)}else{$d/(2-$mx-$mn)}
        $hu=if($mx -eq $r){60*((($g-$b)/$d)%6)}elseif($mx -eq $g){60*((($b-$r)/$d)+2)}else{60*((($r-$g)/$d)+4)}
        $hu=($hu+$shift+720)%360; $s=[math]::Min(1.0,$s*$satK); $l=[math]::Min(0.95,[math]::Max(0.05,$l+$lShift))
        $q=if($l -lt 0.5){$l*(1+$s)}else{$l+$s-$l*$s}; $p2=2*$l-$q
        $ch=foreach($o in 120,0,-120){ $tt=(($hu+$o)/360.0+1)%1; if($tt -lt 1/6){$p2+($q-$p2)*6*$tt}elseif($tt -lt 0.5){$q}elseif($tt -lt 2/3){$p2+($q-$p2)*(2/3-$tt)*6}else{$p2} }
        $px[$i+2]=[byte][math]::Round(255*$ch[0]); $px[$i+1]=[byte][math]::Round(255*$ch[1]); $px[$i]=[byte][math]::Round(255*$ch[2])
    }
    $out=[System.Windows.Media.Imaging.BitmapSource]::Create($w,$hh,96,96,[System.Windows.Media.PixelFormats]::Bgra32,$null,$px,$stride); $out.Freeze()
    return $out
}
function Get-YumThemedIconFile {
    # The app icon in the theme's accent as an .ico file (PNG frames 16-256), made once per accent colour in the
    # settings folder. $null when the accent is the design purple #A855F7 (the icon inside YUMRAM.exe is already right;
    # 5.28.9: no theme uses it any more - Lavender has its own icon - but a Windows accent can).
    param([string]$Source)
    $acc=(Convert-YumThemeHex '#A855F7').TrimStart('#'); if($acc.Length -eq 8){ $acc=$acc.Substring(2) }
    if($acc -eq 'A855F7' -or -not [IO.File]::Exists($Source)){ return $null }
    $dir=[string]$script:Yum.ConfigDirectory; if(-not $dir -or -not [IO.Directory]::Exists($dir)){ return $null }
    $out=Join-Path $dir ('icon-v2-{0}.ico' -f $acc.ToUpperInvariant())   # 5.28.3: v2 = recoloured from the icon's real colour (the first ones came out indigo)
    if([IO.File]::Exists($out)){ return $out }
    $dec=New-Object System.Windows.Media.Imaging.IconBitmapDecoder((New-Object Uri($Source)),[System.Windows.Media.Imaging.BitmapCreateOptions]::None,[System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad)
    $pngs=New-Object System.Collections.Generic.List[object]
    foreach($fr in @($dec.Frames | Sort-Object PixelWidth)){
        $bs=ConvertTo-YumThemedIcon -Frame $fr; if($null -eq $bs){ return $null }
        $enc=New-Object System.Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bs))
        $ms=New-Object IO.MemoryStream; $enc.Save($ms); $pngs.Add(@([int]$bs.PixelWidth,$ms.ToArray()))
    }
    $ms=New-Object IO.MemoryStream; $bw=New-Object IO.BinaryWriter($ms)
    $bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$pngs.Count)
    $offset=6+16*$pngs.Count
    foreach($pg in $pngs){ $sz=[int]$pg[0]; $bw.Write([byte]$(if($sz -ge 256){0}else{$sz})); $bw.Write([byte]$(if($sz -ge 256){0}else{$sz})); $bw.Write([byte]0); $bw.Write([byte]0); $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$pg[1].Length); $bw.Write([uint32]$offset); $offset+=$pg[1].Length }
    foreach($pg in $pngs){ $bw.Write([byte[]]$pg[1]) }
    $bw.Flush(); $tmp=$out+'.tmp'; [IO.File]::WriteAllBytes($tmp,$ms.ToArray()); Move-Item -LiteralPath $tmp -Destination $out -Force
    return $out
}
function Get-YumWindowIcon {
    if($null -ne $script:YumWindowIcon){ return $script:YumWindowIcon }
    try{
        $ico=Join-Path $script:Yum.Root 'Launcher\YUMRAM.ico'
        if([IO.File]::Exists($ico)){
            $dec=New-Object System.Windows.Media.Imaging.IconBitmapDecoder((New-Object Uri($ico)),[System.Windows.Media.Imaging.BitmapCreateOptions]::None,[System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad)
            # The largest frame; Windows scales it for the title bar and taskbar.
            $script:YumWindowIcon=@($dec.Frames | Sort-Object PixelWidth -Descending)[0]
            # 5.27.4 (user: "the icon ... with themes"; "still purple in the taskbar"): the icon in the theme's accent,
            # saved once per colour as an .ico that the taskbar uses too (Set-YumWindowLook -Main).
            try{ $f=Get-YumThemedIconFile -Source $ico; if($f){ $d2=New-Object System.Windows.Media.Imaging.IconBitmapDecoder((New-Object Uri($f)),[System.Windows.Media.Imaging.BitmapCreateOptions]::None,[System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad); $script:YumWindowIcon=@($d2.Frames | Sort-Object PixelWidth -Descending)[0] } }catch{}
        }
    }catch{}
    return $script:YumWindowIcon
}

function Set-YumProcessIdentity {
    # Before the first window: the taskbar groups YUMRAM's windows as "YUMRAM", not with PowerShell.
    try{ [void][YumWindowChrome]::SetProcessAppId((Get-YumAppId)) }catch{}
}

function Set-YumWindowLook {
    # Icon + dark title bar for any YUMRAM window; -Main also sets the taskbar relaunch details (pin = YUMRAM.exe).
    param([System.Windows.Window]$Window,[switch]$Main)
    if($null -eq $Window){return}
    try{ $i=Get-YumWindowIcon; if($null -ne $i -and $null -eq $Window.Icon){ $Window.Icon=$i } }catch{}
    try{
        $hwnd=(New-Object System.Windows.Interop.WindowInteropHelper($Window)).Handle
        if($hwnd -eq [IntPtr]::Zero){return}
        # 5.27.4 (user: "purple outline of the program"): title bar, its text and the window outline in the theme's colours.
        $cap=@('#1B1224','#F4EEFB','#A855F7') | ForEach-Object { $h=$_; try{ $h=Convert-YumThemeHex $_ }catch{}; Get-YumColorRef $h }
        [YumWindowChrome]::SetCaption($hwnd,$cap[0],$cap[1],$cap[2],(-not [bool]$script:YumThemeIsLight))
        if($Main){
            $exe=Join-Path (Get-YumInstallRoot) 'YUMRAM.exe'
            $cmd=if([IO.File]::Exists($exe)){'"'+$exe+'"'}else{''}
            $iconRes=if($cmd){$exe+',0'}else{''}; try{ $ti=Get-YumThemedIconFile -Source (Join-Path $script:Yum.Root 'Launcher\YUMRAM.ico'); if($ti){ $iconRes=$ti+',0' } }catch{}   # 5.27.4: the taskbar shows the theme's icon
            [void][YumWindowChrome]::SetWindowIdentity($hwnd,(Get-YumAppId),$cmd,'YUMRAM',$iconRes)
            try{ Update-YumShortcutIcons }catch{}
        }
    }catch{}
}

function Test-YumOwnShortcutTarget {
    # True when a shortcut starts this copy of YUMRAM (its YUMRAM.exe), not another copy on the same PC.
    param([string]$Target)
    if(-not $Target){ return $false }
    try{
        $mine=[IO.Path]::GetFullPath((Join-Path (Get-YumInstallRoot) 'YUMRAM.exe')).TrimEnd('\')
        return ([IO.Path]::GetFullPath($Target).TrimEnd('\') -ieq $mine)
    }catch{ return $false }
}

function Update-YumShortcutIcons {
    # 5.27.6 (user: "the taskbar bottom icon should change according to theme"): a taskbar pin, a Start menu entry or a
    # desktop shortcut shows the icon stored in the shortcut, not the window's - so YUMRAM's own shortcuts (target
    # YUMRAM.exe) get the theme's icon file; an accent of #A855F7 puts them back to the icon inside YUMRAM.exe. Only rewrites
    # a shortcut whose icon differs, and only YUMRAM's.
    # 5.28.9 (Classic purple -> Lavender, OLED black -> Dark, Crimson recoloured): the identity and icon come from the
    # theme's accent, so after an upgrade the first start moves every pin and shortcut still on an old accent's ID or icon
    # to the new one. -Roots: the folders to look in (taskbar pins, Start menu, desktop); ThemeTest passes temp folders.
    param([string[]]$Roots)
    $themed=$null; try{ $themed=Get-YumThemedIconFile -Source (Join-Path $script:Yum.Root 'Launcher\YUMRAM.ico') }catch{}
    $roots=$Roots; if(-not $roots){ $roots=@((Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar'),(Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'),[Environment]::GetFolderPath('Desktop')) }
    $sh=$null
    try{
        $sh=New-Object -ComObject WScript.Shell
        foreach($r in $roots){
            if(-not $r -or -not [IO.Directory]::Exists($r)){ continue }
            $depth=if($r -like '*Start Menu*'){ [IO.SearchOption]::AllDirectories }else{ [IO.SearchOption]::TopDirectoryOnly }
            foreach($f in [IO.Directory]::GetFiles($r,'*YUMRAM*.lnk',$depth)){
                try{
                    $l=$sh.CreateShortcut($f); $target=[string]$l.TargetPath
                    if([IO.Path]::GetFileName($target) -ne 'YUMRAM.exe'){ continue }
                    # 5.28.3 (user: "remove old version we only need one"): a YUMRAM shortcut whose copy was removed (its
                    # YUMRAM.exe and folder are gone, on this PC's own AppData) did nothing when clicked - remove it.
                    try{
                        $tdir=[IO.Path]::GetDirectoryName($target)
                        if(-not [IO.File]::Exists($target) -and -not [IO.Directory]::Exists($tdir) -and $env:LOCALAPPDATA -and $target.StartsWith($env:LOCALAPPDATA,[StringComparison]::OrdinalIgnoreCase)){
                            [void][Runtime.InteropServices.Marshal]::ReleaseComObject($l); $l=$null
                            Remove-Item -LiteralPath $f -Force; $parent=[IO.Path]::GetDirectoryName($f)
                            if($parent -like '*Start Menu*' -and [IO.Path]::GetFileName($parent) -eq 'YUMRAM' -and -not @([IO.Directory]::GetFileSystemEntries($parent)).Count){ [IO.Directory]::Delete($parent) }
                            [YumWindowChrome]::ShortcutChanged($f); Write-YumLog ('Removed a YUMRAM shortcut to a copy that no longer exists: {0}' -f $f)
                            continue
                        }
                    }catch{}
                    # 5.27.9 (user: the taskbar icon stayed purple in a blue theme): only this copy's own shortcuts. Every
                    # copy used to rewrite every YUMRAM shortcut, so a second copy (the source folder, a test run) on another
                    # theme put the installed copy's shortcuts - and with them its taskbar icon - back to its own colour.
                    if(-not (Test-YumOwnShortcutTarget -Target $target)){ continue }
                    $want=if($themed){ $themed+',0' }else{ $target+',0' }
                    $changed=$false
                    if([string]$l.IconLocation -ine $want){ $l.IconLocation=$want; $l.Save(); $changed=$true }
                    [void][Runtime.InteropServices.Marshal]::ReleaseComObject($l); $l=$null
                    # 5.28.3: the shortcut carries the theme's taskbar ID too (Get-YumAppId), so a pin shows the same icon
                    # and groups with the running window instead of a second, old-coloured button.
                    $id=Get-YumAppId
                    if([string][YumWindowChrome]::GetShortcutAppId($f) -cne $id){ if([YumWindowChrome]::SetShortcutAppId($f,$id)){ $changed=$true } }
                    if(-not $changed){ continue }
                    [YumWindowChrome]::ShortcutChanged($f)
                    Write-YumLog ('Shortcut icon follows the theme: {0}' -f $f)
                }catch{}
            }
        }
    }finally{ if($sh){ [void][Runtime.InteropServices.Marshal]::ReleaseComObject($sh) } }
}

function Get-YumFitWindowBounds {
    # 5.28.8 (group 7, 2b): where and how big a window may be on a work area (the screen without the taskbar). Every
    # window fits a 1080p screen at 150 % (1280 x 672) and a 1366 x 768 laptop: smallest size at most 900 x 560, the
    # size at most 90 % of the work area, and the whole window on the screen. -Center centres it on the work area;
    # otherwise a window that shrinks keeps its centre. Pure: returns Left/Top/Width/Height/MinWidth/MinHeight.
    param([double]$Left,[double]$Top,[double]$Width,[double]$Height,[double]$MinWidth=0,[double]$MinHeight=0,[Parameter(Mandatory=$true)]$Area,[switch]$Center)
    $ax=[double]$Area.Left; $ay=[double]$Area.Top; $aw=[double]$Area.Width; $ah=[double]$Area.Height
    $maxW=[math]::Floor($aw*0.9); $maxH=[math]::Floor($ah*0.9)
    $minW=[math]::Min([math]::Min($(if([double]::IsNaN($MinWidth)){0}else{$MinWidth}),900),$maxW)
    $minH=[math]::Min([math]::Min($(if([double]::IsNaN($MinHeight)){0}else{$MinHeight}),560),$maxH)
    $w=if([double]::IsNaN($Width) -or $Width -le 0){$maxW}else{[math]::Max($minW,[math]::Min($Width,$maxW))}
    $h=if([double]::IsNaN($Height) -or $Height -le 0){$maxH}else{[math]::Max($minH,[math]::Min($Height,$maxH))}
    if($Center -or [double]::IsNaN($Left) -or [double]::IsNaN($Top)){ $l=$ax+($aw-$w)/2; $tp=$ay+($ah-$h)/2 }
    else{
        $l=$Left; $tp=$Top
        if(-not [double]::IsNaN($Width) -and $Width -gt $w){ $l+=($Width-$w)/2 }
        if(-not [double]::IsNaN($Height) -and $Height -gt $h){ $tp+=($Height-$h)/2 }
        $l=[math]::Min([math]::Max($l,$ax),$ax+$aw-$w); $tp=[math]::Min([math]::Max($tp,$ay),$ay+$ah-$h)
    }
    return [pscustomobject]@{Left=[math]::Round($l);Top=[math]::Round($tp);Width=$w;Height=$h;MinWidth=$minW;MinHeight=$minH}
}

function Get-YumWindowWorkArea {
    # The work area of the screen a window's centre is on (WPF units); the main screen's when it is on none.
    param([double]$X=[double]::NaN,[double]$Y=[double]::NaN)
    $areas=@(); try{ $areas=Get-YumScreenWorkAreas }catch{}   # returns the list as one object
    if(-not [double]::IsNaN($X) -and -not [double]::IsNaN($Y)){
        foreach($a in @($areas)){ if($null -eq $a){ continue }; if($X -ge [double]$a.Left -and $X -lt [double]$a.Right -and $Y -ge [double]$a.Top -and $Y -lt [double]$a.Bottom){ return [pscustomobject]@{Left=[double]$a.Left;Top=[double]$a.Top;Width=([double]$a.Right-[double]$a.Left);Height=([double]$a.Bottom-[double]$a.Top)} } }
    }
    $wa=[System.Windows.SystemParameters]::WorkArea
    return [pscustomobject]@{Left=$wa.Left;Top=$wa.Top;Width=$wa.Width;Height=$wa.Height}
}

function Set-YumWindowFit {
    # 5.28.8 (group 7, 2b): applies Get-YumFitWindowBounds to a window - on Loaded for every YUMRAM window, and before
    # the main window first shows (-Center). Windows that size to their content only get a largest size.
    param([System.Windows.Window]$Window,[switch]$Center)
    if($null -eq $Window){ return }
    try{
        $cw=if($Window.IsLoaded){$Window.ActualWidth}else{$Window.Width}; $ch=if($Window.IsLoaded){$Window.ActualHeight}else{$Window.Height}
        $cx=[double]::NaN; $cy=[double]::NaN; if(-not [double]::IsNaN($Window.Left) -and -not [double]::IsNaN($cw)){ $cx=$Window.Left+$cw/2; $cy=$Window.Top+$ch/2 }
        $area=Get-YumWindowWorkArea -X $cx -Y $cy
        $b=Get-YumFitWindowBounds -Left $Window.Left -Top $Window.Top -Width $cw -Height $ch -MinWidth $Window.MinWidth -MinHeight $Window.MinHeight -Area $area -Center:$Center
        if($Window.MinWidth -gt $b.MinWidth){ $Window.MinWidth=$b.MinWidth }
        if($Window.MinHeight -gt $b.MinHeight){ $Window.MinHeight=$b.MinHeight }
        if($Window.WindowState -ne [System.Windows.WindowState]::Normal){ return }
        if($Window.SizeToContent -ne [System.Windows.SizeToContent]::Manual){
            $Window.MaxWidth=[math]::Floor($area.Width*0.9); $Window.MaxHeight=[math]::Floor($area.Height*0.9)
            if(-not $Window.IsLoaded){ return }
        } else {
            if([double]::IsNaN($cw) -or [math]::Abs($cw-$b.Width) -ge 1){ $Window.Width=$b.Width }
            if([double]::IsNaN($ch) -or [math]::Abs($ch-$b.Height) -ge 1){ $Window.Height=$b.Height }
        }
        if($Center -or ($Window.IsLoaded -and -not [double]::IsNaN($Window.Left))){
            if([double]::IsNaN($Window.Left) -or [math]::Abs($Window.Left-$b.Left) -ge 1 -or [math]::Abs($Window.Top-$b.Top) -ge 1){ $Window.WindowStartupLocation=[System.Windows.WindowStartupLocation]::Manual; $Window.Left=$b.Left; $Window.Top=$b.Top }
        }
    }catch{}
}

function Register-YumWindowLook {
    # Every YUMRAM window (dialogs too) gets the look as soon as it has a handle.
    if([bool]$script:Yum['WindowLookRegistered']){return}
    try{
        [System.Windows.EventManager]::RegisterClassHandler([System.Windows.Window],[System.Windows.FrameworkElement]::LoadedEvent,[System.Windows.RoutedEventHandler]{ param($s,$e) try{ Set-YumWindowFit -Window $s }catch{}; try{ if(-not [object]::ReferenceEquals($s,$script:Yum.Window)){ Set-YumWindowLook -Window $s } }catch{} })   # 5.28.8: every window fits the screen
        $script:Yum['WindowLookRegistered']=$true
    }catch{}
}
