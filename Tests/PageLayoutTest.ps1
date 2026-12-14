#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.8 (group 8): one layout check for every page and window. Each page is loaded the way YUMRAM loads it (its XAML from
# UI\Xaml with the real theme; Settings and About through their own Show- functions; the Disk cleanup header reflow, the
# sidebar going compact, the mini bar's own stats), filled with small stand-in rows where a list waits for live data, and
# laid out offscreen (nothing is shown) at the smallest window, on a 1366x768 laptop and on a 1920x1080 screen at 150%
# (1280x720). It fails with a list of what a user would see cut off: buttons whose text does not fit, text clipped without
# an ellipsis set on purpose, header rows that overflow instead of wrapping, controls pushed outside their parent or the
# window, controls drawn over each other, pages that scroll sideways, text under 12 px, and windows bigger than the screen.
# -Report lists every problem and does not fail.
param([switch]$Report,[switch]$Keys)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$clock=[Diagnostics.Stopwatch]::StartNew()
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Xaml

if(-not ('YumLayoutProbe' -as [type])){
Add-Type -ReferencedAssemblies PresentationFramework,PresentationCore,WindowsBase,System.Xaml -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Automation;

public sealed class YumLayoutIssue { public string Area; public string Kind; public string Element; public string Detail; }

// Walks a laid-out tree. "hard" is what can be seen without scrolling (cut by too-small parents, the window edge);
// "soft" also takes scrolling areas off, so it is only used to leave scrolled-away rows out of the overlap check.
public sealed class YumLayoutProbe {
    const double Tol = 1.5;
    readonly FrameworkElement _root; readonly Visual _page;
    readonly List<YumLayoutIssue> _issues = new List<YumLayoutIssue>();
    readonly List<FrameworkElement> _leaf = new List<FrameworkElement>();
    readonly List<Rect> _leafRect = new List<Rect>();
    YumLayoutProbe(FrameworkElement root, Visual page) { _root = root; _page = page; }

    public static List<YumLayoutIssue> Check(FrameworkElement root, Visual page) {
        var p = new YumLayoutProbe(root, page);
        var r = new Rect(0, 0, root.ActualWidth, root.ActualHeight);
        p.Walk(root, r, "the window edge", r, null, false);
        p.Overlaps();
        return p._issues;
    }

    public static List<TabControl> Tabs(DependencyObject root) {
        var list = new List<TabControl>(); FindTabs(root, list); return list;
    }
    static void FindTabs(DependencyObject d, List<TabControl> list) {
        var u = d as UIElement; if (u != null && u.Visibility != Visibility.Visible) return;
        var t = d as TabControl; if (t != null) list.Add(t);
        int n = VisualTreeHelper.GetChildrenCount(d);
        for (int i = 0; i < n; i++) FindTabs(VisualTreeHelper.GetChild(d, i), list);
    }

    public static int ExpandAll(object o) {
        var d = o as DependencyObject; if (d == null) return 0;
        int n = 0; var e = d as Expander; if (e != null && !e.IsExpanded) { e.IsExpanded = true; n++; }
        foreach (object c in LogicalTreeHelper.GetChildren(d)) n += ExpandAll(c);
        return n;
    }

    void Add(FrameworkElement el, string kind, string element, string detail) {
        bool inPage = _page == null || ReferenceEquals(_page, el) || _page.IsAncestorOf(el);
        _issues.Add(new YumLayoutIssue { Area = inPage ? "page" : "shell", Kind = kind, Element = element, Detail = detail });
    }

    static bool Inside(Rect inner, Rect outer) {
        if (outer.IsEmpty) return false;
        return inner.Left >= outer.Left - Tol && inner.Top >= outer.Top - Tol && inner.Right <= outer.Right + Tol && inner.Bottom <= outer.Bottom + Tol;
    }
    static Rect Cut(Rect a, Rect b) { return Rect.Intersect(a, b); }

    static bool IsIcon(TextBlock tb) {
        string f = tb.FontFamily == null ? "" : tb.FontFamily.Source;
        if (f.StartsWith("Segoe Fluent Icons") || f.StartsWith("Segoe MDL2")) return true;
        foreach (char c in tb.Text) { if (!char.IsWhiteSpace(c) && (c < '\uE000' || c > '\uF8FF')) return false; }
        return true;
    }
    static string Short(string s) {
        if (s == null) return "";
        s = s.Replace("\r", " ").Replace("\n", " ").Trim();
        return s.Length > 60 ? s.Substring(0, 57) + "..." : s;
    }
    static string TextOf(FrameworkElement fe) {
        var tb = fe as TextBlock; if (tb != null) return IsIcon(tb) ? "" : Short(tb.Text);
        var cc = fe as ContentControl;
        if (cc != null && cc.Content is string) return Short((string)cc.Content);
        if (fe is ButtonBase) { string t = FirstText(fe); if (t != "") return t; }
        return Short(AutomationProperties.GetName(fe));
    }
    static string FirstText(DependencyObject d) {
        int n = VisualTreeHelper.GetChildrenCount(d);
        for (int i = 0; i < n; i++) {
            var c = VisualTreeHelper.GetChild(d, i);
            var tb = c as TextBlock; if (tb != null && !string.IsNullOrWhiteSpace(tb.Text) && !IsIcon(tb)) return Short(tb.Text);
            string s = FirstText(c); if (s != "") return s;
        }
        return "";
    }
    static string KindOf(FrameworkElement fe) {
        if (fe is CheckBox) return "check box"; if (fe is RadioButton) return "option";
        if (fe is ButtonBase) return "button"; if (fe is TextBlock) return IsIcon((TextBlock)fe) ? "icon" : "text";
        if (fe is TextBox || fe is PasswordBox) return "text box"; if (fe is ComboBox) return "drop-down";
        if (fe is ListView || fe is ListBox) return "list"; if (fe is ScrollViewer) return "scroll area";
        return fe.GetType().Name;
    }
    string Describe(FrameworkElement fe) {
        var sv = fe as ScrollViewer;
        if (sv != null && sv.TemplatedParent is FrameworkElement && !(sv.TemplatedParent is ScrollViewer)) fe = (FrameworkElement)sv.TemplatedParent;
        string s = KindOf(fe); string t = TextOf(fe);
        if (t != "") s += " \"" + t + "\"";
        if (!string.IsNullOrEmpty(fe.Name) && fe.TemplatedParent == null) s += " [" + fe.Name + "]";
        DependencyObject p = VisualTreeHelper.GetParent(fe); string near = null;
        while (p != null && !ReferenceEquals(p, _root)) {
            var item = p as ListBoxItem;
            if (item != null) {
                var ic = ItemsControl.ItemsControlFromItemContainer(item);
                return s + " (in a row of list " + (ic != null && !string.IsNullOrEmpty(ic.Name) ? "[" + ic.Name + "]" : "without a name") + ")";
            }
            var pf = p as FrameworkElement;
            if (near == null && pf != null && !string.IsNullOrEmpty(pf.Name) && pf.TemplatedParent == null && (string.IsNullOrEmpty(fe.Name) || fe.TemplatedParent != null)) near = pf.Name;
            p = VisualTreeHelper.GetParent(p);
        }
        return near != null ? s + " (in [" + near + "])" : s;
    }

    void Walk(DependencyObject d, Rect hard, string why, Rect soft, ButtonBase btn, bool quiet) {
        var u = d as UIElement;
        if (u != null && (u.Visibility != Visibility.Visible || u.Opacity <= 0.01)) return;
        if (d is ScrollBar) return;
        var fe = d as FrameworkElement;
        if (fe != null) {
            Rect b;
            try { b = fe.TransformToAncestor(_root).TransformBounds(new Rect(fe.RenderSize)); } catch { return; }
            string own = null;
            if (!ReferenceEquals(fe, _root) && !(VisualTreeHelper.GetParent(fe) is Canvas)) {
                Rect slot = LayoutInformation.GetLayoutSlot(fe); Thickness m = fe.Margin;
                double needW = fe.RenderSize.Width + m.Left + m.Right, needH = fe.RenderSize.Height + m.Top + m.Bottom;
                if (needW > slot.Width + Tol || needH > slot.Height + Tol) {
                    own = string.Format("needs {0:0} x {1:0} px, gets {2:0} x {3:0}", needW, needH, slot.Width, slot.Height);
                    Geometry g = null; try { g = LayoutInformation.GetLayoutClip(fe); } catch { }
                    Rect cr = (g != null && !g.Bounds.IsEmpty) ? g.Bounds : new Rect(0, 0, Math.Max(0, slot.Width - m.Left - m.Right), Math.Max(0, slot.Height - m.Top - m.Bottom));
                    Rect crr; try { crr = fe.TransformToAncestor(_root).TransformBounds(cr); } catch { crr = b; }
                    hard = Cut(hard, crr); soft = Cut(soft, crr);
                    why = Describe(fe) + " (" + own + ")";
                }
            }
            var scp = fe as ScrollContentPresenter;
            if (scp != null) {
                // What is scrolled away can be scrolled back into view: only the directions the user can scroll are freed.
                soft = Cut(soft, b);
                var so = scp.ScrollOwner;
                if (so != null && !hard.IsEmpty) {
                    if (so.VerticalScrollBarVisibility == ScrollBarVisibility.Auto || so.VerticalScrollBarVisibility == ScrollBarVisibility.Visible) hard = new Rect(hard.X, -1e7, hard.Width, 2e7);
                    if (so.HorizontalScrollBarVisibility == ScrollBarVisibility.Auto || so.HorizontalScrollBarVisibility == ScrollBarVisibility.Visible) hard = new Rect(-1e7, hard.Y, 2e7, hard.Height);
                }
            }
            else if (fe.ClipToBounds && !(fe is TextBlock)) { hard = Cut(hard, b); soft = Cut(soft, b); why = Describe(fe) + " (clips at its own edge)"; }
            // Columns that do not fit are reported once for the list (below), not once per cell.
            if (fe is GridViewRowPresenter || fe is GridViewHeaderRowPresenter) { why = null; if (own != null) quiet = true; }

            var tb = fe as TextBlock;
            if (tb != null) {
                if (!string.IsNullOrWhiteSpace(tb.Text) && b.Width > 0 && b.Height > 0) {
                    bool icon = IsIcon(tb);
                    if (!icon && tb.FontSize < 11.95) Add(tb, "text under 12 px", Describe(tb), string.Format("{0:0.##} px", tb.FontSize));
                    FrameworkElement target = btn != null ? (FrameworkElement)btn : tb;
                    if (quiet) { }
                    else if (own != null) Add(target, "cut off", Describe(target), (btn != null ? "its text " : "") + own);
                    else if (why != null && !Inside(b, hard)) Add(target, Cut(b, hard).IsEmpty ? "not visible" : "cut off", Describe(target), "by " + why);
                    if (btn == null && tb.IsHitTestVisible) { _leaf.Add(tb); _leafRect.Add(Cut(b, soft)); }
                }
                return;
            }
            bool control = fe is ButtonBase || fe is TextBox || fe is PasswordBox || fe is ComboBox;
            if (control && b.Width > 0 && b.Height > 0) {
                if (quiet) { }
                else if (own != null) Add(fe, "cut off", Describe(fe), own);
                else if (why != null && !Inside(b, hard)) Add(fe, Cut(b, hard).IsEmpty ? "not visible" : "cut off", Describe(fe), "by " + why);
                if (btn == null && fe.IsHitTestVisible) { _leaf.Add(fe); _leafRect.Add(Cut(b, soft)); }
                if (!(fe is ButtonBase)) return;
            }
            var sv = fe as ScrollViewer;
            if (sv != null && b.Width > 0 && b.Height > 0) {
                ListView gl = null; DependencyObject up = sv;
                while (up != null && !ReferenceEquals(up, _root)) { var lv = up as ListView; if (lv != null) { if (lv.View is GridView) gl = lv; break; } up = VisualTreeHelper.GetParent(up); }
                bool header = gl != null && !ReferenceEquals(sv.TemplatedParent, gl);
                // A scrolling area that is itself cut off: what scrolls to its far end never comes into view.
                if (!header && !quiet && (own != null || (why != null && !Inside(b, hard))))
                    Add(sv, "cut off", Describe(sv), (own ?? "by " + why) + " - the end of it cannot be scrolled into view");
                if (sv.ExtentWidth > sv.ViewportWidth + Tol && sv.ViewportWidth > 0) {
                    var hv = gl == null ? ScrollBarVisibility.Disabled : ScrollViewer.GetHorizontalScrollBarVisibility(gl);
                    bool listScrolls = hv == ScrollBarVisibility.Auto || hv == ScrollBarVisibility.Visible;
                    // The header row scrolls with the list; a list that scrolls sideways is reported by its own scroll area.
                    // Up to 6 px over is the last cell's own padding, not content.
                    if (header) {
                        if (!listScrolls && sv.ExtentWidth - sv.ViewportWidth > 6)
                        Add(gl, "columns cut off", Describe(gl), string.Format("its columns need {0:0} px, the list is {1:0} px wide and cannot scroll sideways, so the right-hand columns are cut off", sv.ExtentWidth, sv.ViewportWidth));
                    }
                    else if (sv.ComputedHorizontalScrollBarVisibility == Visibility.Visible)
                        Add(sv, "scrolls sideways", Describe(sv), string.Format("content needs {0:0} px, has {1:0}", sv.ExtentWidth, sv.ViewportWidth));
                    else if (sv.HorizontalScrollBarVisibility == ScrollBarVisibility.Hidden)
                        Add(sv, "cut off", Describe(sv), string.Format("content needs {0:0} px, has {1:0} and cannot scroll", sv.ExtentWidth, sv.ViewportWidth));
                }
            }
            if (btn == null && fe is ButtonBase) btn = (ButtonBase)fe;
        }
        int n = VisualTreeHelper.GetChildrenCount(d);
        for (int i = 0; i < n; i++) Walk(VisualTreeHelper.GetChild(d, i), hard, why, soft, btn, quiet);
    }

    void Overlaps() {
        var idx = new List<int>();
        for (int i = 0; i < _leaf.Count; i++) if (!_leafRect[i].IsEmpty && _leafRect[i].Width > 1 && _leafRect[i].Height > 1) idx.Add(i);
        idx.Sort((a, b) => _leafRect[a].Left.CompareTo(_leafRect[b].Left));
        for (int x = 0; x < idx.Count; x++) {
            Rect ra = _leafRect[idx[x]]; var ea = _leaf[idx[x]];
            for (int y = x + 1; y < idx.Count && _leafRect[idx[y]].Left < ra.Right - 3; y++) {
                Rect rb = _leafRect[idx[y]]; var eb = _leaf[idx[y]];
                Rect o = Rect.Intersect(ra, rb);
                if (o.IsEmpty || o.Width <= 3 || o.Height <= 3) continue;
                if (ea.IsAncestorOf(eb) || eb.IsAncestorOf(ea)) continue;
                Add(ea, "overlap", Describe(ea), "drawn over " + Describe(eb) + string.Format(" by {0:0} x {1:0} px", o.Width, o.Height));
            }
        }
    }
}
'@
}

# --- what each page needs: stand-in rows for lists that wait for live data, text for labels filled in by code
function Get-LayoutBindPath([string]$Value){
    if($Value -notmatch '^\{Binding\b'){ return $null }
    if($Value -match 'Path=([A-Za-z_][\w.]*)'){ return $Matches[1] }
    if($Value -match '^\{Binding\s+([A-Za-z_][\w.]*)\s*(,|\})'){ return $Matches[1] }
    return $null
}
$script:ListTags='ListView','ListBox','ItemsControl','ComboBox','DataGrid','TreeView'
function Add-LayoutBindings($Node,$Spec){
    $isList=($Node.LocalName -in $script:ListTags)
    foreach($a in @($Node.Attributes)){
        $p=Get-LayoutBindPath $a.Value; if(-not $p){ continue }
        if($isList -and $a.LocalName -eq 'ItemsSource'){ $Spec[$p]=@{Attr='ItemsSource';Nested=(Get-LayoutBindSpec $Node)} }
        elseif(-not $Spec.Contains($p)){ $Spec[$p]=@{Attr=$a.LocalName;Nested=$null} }
    }
    if($isList -and $Node.GetAttribute('DisplayMemberPath')){ $Spec[$Node.GetAttribute('DisplayMemberPath')]=@{Attr='Text';Nested=$null} }
    if($isList -and $Node.GetAttribute('ItemsSource')){ return }
    foreach($c in $Node.ChildNodes){ if($c -is [Xml.XmlElement]){ Add-LayoutBindings $c $Spec } }
}
function Get-LayoutBindSpec($ListNode){
    $spec=[ordered]@{}
    foreach($c in $ListNode.ChildNodes){ if($c -is [Xml.XmlElement]){ Add-LayoutBindings $c $spec } }
    $dm=$ListNode.GetAttribute('DisplayMemberPath'); if($dm){ $spec[$dm]=@{Attr='Text';Nested=$null} }
    return $spec
}
function Get-LayoutStandInValue([string]$Attr,[string]$Name){
    switch -regex ($Attr){
        '^Visibility$'{ return 'Visible' }
        '^(Foreground|Background|Fill|Stroke|BorderBrush)$'{ return '#FF8A8A8A' }
        '^(IsChecked|IsEnabled|IsIndeterminate|IsExpanded|IsSelected)$'{ return $true }
        '^(Value)$'{ return 40 }
        '^(Maximum)$'{ return 100 }
        '^(Minimum)$'{ return 0 }
        '^(Width|MinWidth|MaxWidth)$'{ return 120 }
        '^(Height|MinHeight|MaxHeight)$'{ return 20 }
        '^Opacity$'{ return 1 }
        '^FontWeight$'{ return 'SemiBold' }
        '^FontSize$'{ return 14 }
        '^(Margin|Padding)$'{ return '0' }
        '^(Source|Command|CommandParameter|Tag|DataContext)$'{ return $null }
    }
    # Typical values, not worst cases: a list column sized for "High" / "Low" is not faulted for a sentence it never shows.
    # "ImpactText", "SizeLabel" etc. are the display form of Impact / Size.
    $n=$Name -replace '(Text|Label|Display|String|Str)$',''; if(-not $n){ $n=$Name }
    switch -regex ($n){
        '(Icon|Glyph|Symbol)$'{ return [string][char]0xE7BA }
        '(Path|File|Folder|Location|Command|Exe)$'{ return 'C:\Program Files\Mozilla Firefox\firefox.exe' }
        '(Publisher|Company|Vendor|Maker)'{ return 'Microsoft Corporation' }
        '(Status|State|Result|Verdict|Level|Rating|Risk|Severity|Impact|Badge|Advice|Suggestion|Health)$'{ return 'Medium' }
        '^(Text|Detail|Details|Description|Why|Note|Reason|Explain|Explanation|Summary|Info|Message|Tip|Help|What|Meaning|Body|Sub|SubTitle|Hint)$|(Detail|Description|Why|Reason|Explain|Summary|Message|Meaning)'{ return 'Starts with Windows and runs in the background.' }
        '(Name|Title|Program|App|Friendly|Display|Header|Caption|Item)'{ return 'Microsoft Edge WebView2' }
        '(Size|Memory|Ram|Mb|Gb|Bytes|Space|Freed|Used)'{ return '1.2 GB' }
        '(Version|Ver)$'{ return '121.0.2277.83' }
        '(Date|Time|When|Last|Updated|Installed|Seen|Age)'{ return '12/13/2026' }
        '(Action|Button|Act|Fix)'{ return 'Fix this' }
        '(Percent|Pct|Cpu|Score|Load)'{ return '42%' }
        '(Count|Number|Id|Pid|Total)'{ return '3' }
        '(Group|Category|Kind|Type|Section|Source|Area)'{ return 'Programs' }
        '^(Enabled|On|Active|Running)$'{ return 'Yes' }
        '(Signature|Signed)'{ return 'Signed' }
    }
    return 'Sample'
}
function New-LayoutStandIn($Spec){
    $h=@{}
    foreach($path in @($Spec.Keys)){
        $e=$Spec[$path]; $parts=@($path -split '\.'); $leafName=$parts[$parts.Count-1]
        if($null -ne $e.Nested){ $v=if($e.Nested.Count){ @((New-LayoutStandIn $e.Nested),(New-LayoutStandIn $e.Nested)) }else{ @('First item','Second item') } }
        else{ $v=Get-LayoutStandInValue $e.Attr $leafName }
        $t=$h
        for($i=0;$i -lt $parts.Count-1;$i++){ $k=$parts[$i]; if(-not ($t.ContainsKey($k) -and $t[$k] -is [hashtable])){ $t[$k]=@{} }; $t=$t[$k] }
        if(-not ($t.ContainsKey($leafName) -and $t[$leafName] -is [hashtable])){ $t[$leafName]=$v }
    }
    return (ConvertTo-LayoutObject $h)
}
function ConvertTo-LayoutObject($H){
    $o=[ordered]@{}
    foreach($k in @($H.Keys)){ $v=$H[$k]; if($v -is [hashtable]){ $o[$k]=ConvertTo-LayoutObject $v }else{ $o[$k]=$v } }
    return [pscustomobject]$o
}
function Set-LayoutStandIns($Window,[xml]$Xml,[switch]$Dialog){
    # Lists that wait for live data get four stand-in rows built from their own bindings. In dialogs, a heading or body
    # that the code fills in (empty and wrapping in the XAML) gets one plain sentence. Pages keep their XAML text: their
    # labels are numbers and states whose length a stand-in would only guess.
    $xNs='http://schemas.microsoft.com/winfx/2006/xaml'; $filled=0; $named=New-Object System.Collections.ArrayList
    foreach($el in @($Xml.SelectNodes('//*'))){
        $name=$el.GetAttribute('Name',$xNs); if(-not $name){ continue }
        $c=$null; try{ $c=$Window.FindName($name) }catch{}; if($null -eq $c){ continue }
        [void]$named.Add(@{Name=$name;Control=$c})
        if($c -is [System.Windows.Controls.TextBlock]){
            if($Dialog -and [string]::IsNullOrEmpty($c.Text) -and $c.Inlines.Count -eq 0 -and $c.TextWrapping -ne 'NoWrap'){ $c.Text='YUMRAM checked this program and found nothing that needs your attention right now.' }
            continue
        }
        if($c -is [System.Windows.Controls.Button] -and $null -eq $c.Content){ $c.Content='Fix this'; continue }
        if($el.LocalName -notin $script:ListTags -or $c -isnot [System.Windows.Controls.ItemsControl]){ continue }
        if($el.GetAttribute('ItemsSource') -or $null -ne $c.ItemsSource -or $c.Items.Count -gt 0){ continue }
        if(@($el.ChildNodes | Where-Object { $_ -is [Xml.XmlElement] -and $_.LocalName -notmatch '\.' }).Count){ continue }
        $spec=Get-LayoutBindSpec $el; if($spec.Count -eq 0){ continue }
        $c.ItemsSource=@(1..4 | ForEach-Object { New-LayoutStandIn $spec }); $filled++
    }
    # With rows in its lists, the page's code hides the "nothing here yet" note that sits over the list.
    if($filled){ foreach($n in $named){ if($n.Name -match 'Empty$' -and $n.Control -is [System.Windows.UIElement]){ $n.Control.Visibility='Collapsed' } } }
    [void][YumLayoutProbe]::ExpandAll($Window)
    return $filled
}

# --- sizes: the main window as UI\Shell.ps1 fits the first window on each screen; dialogs at their smallest and
# opening size. Work areas: 1366x768 with a 40 px taskbar; 1920x1080 at 150% = 1280x720 with a 48 px (32 DIP) taskbar.
# A standard window frame takes 16 px of the width and 39 px of the height.
$frameW=16; $frameH=39
$screens=@(@{Name='1366x768 laptop';W=1366;H=728},@{Name='1920x1080 at 150%';W=1280;H=688})
$mwText=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\MainWindow.xaml'))
$mwTag=[regex]::Match($mwText,'(?s)<Window\s[^>]*>').Value
function Get-LayoutAttr([string]$Tag,[string]$Name){ $m=[regex]::Match($Tag,'\s'+$Name+'="([^"]*)"'); if($m.Success){ return $m.Groups[1].Value }; return '' }
$mwW=[double](Get-LayoutAttr $mwTag 'Width'); $mwH=[double](Get-LayoutAttr $mwTag 'Height'); $mwMinW=[double](Get-LayoutAttr $mwTag 'MinWidth'); $mwMinH=[double](Get-LayoutAttr $mwTag 'MinHeight')
$shellText=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Shell.ps1'))
$compactBelow=[double]([regex]::Match($shellText,'(?s)function Test-YumSidebarShouldFold \{.*?-lt (\d+)\)').Groups[1].Value)   # group 7 moved the width into Test-YumSidebarShouldFold
Assert-That ($mwMinW -gt 0 -and $mwMinH -gt 0 -and $compactBelow -gt 0) 'Read the main window sizes and the compact-sidebar width.'
$mainSizes=New-Object System.Collections.ArrayList
[void]$mainSizes.Add(@{Label=('smallest window {0}x{1}' -f $mwMinW,$mwMinH);W=$mwMinW;H=$mwMinH})
$problems=New-Object System.Collections.ArrayList
function Add-LayoutProblem([string]$Page,[string]$Size,[string]$Kind,[string]$Element,[string]$Detail){ [void]$problems.Add([pscustomobject]@{Page=$Page;Size=$Size;Kind=$Kind;Element=$Element;Detail=$Detail}) }
foreach($s in $screens){
    # 5.28.9 (QA): the size YUMRAM really opens at - Set-YumWindowFit (UI\WindowChrome.ps1 Get-YumFitWindowBounds, at most
    # 90 % of the work area), not the screen less 40 px: 1229 x 655 on the laptop, 1152 x 619 at 150 %.
    $fit=Get-YumFitWindowBounds -Width $mwW -Height $mwH -MinWidth $mwMinW -MinHeight $mwMinH -Area ([pscustomobject]@{Left=0;Top=0;Width=$s.W;Height=$s.H}) -Center
    $ww=[double]$fit.Width; $wh=[double]$fit.Height
    [void]$mainSizes.Add(@{Label=('{0} (window {1}x{2})' -f $s.Name,$ww,$wh);W=$ww;H=$wh})
    if($wh -gt $s.H -or $ww -gt $s.W){ Add-LayoutProblem 'Main window' $s.Name 'bigger than the screen' ('window {0}x{1}' -f $ww,$wh) ('the smallest main window is {0}x{1}; the screen has {2}x{3} above the taskbar, so the bottom {4} px are under the taskbar or off the screen' -f $mwMinW,$mwMinH,$s.W,$s.H,($wh-$s.H)) }
}

function Invoke-LayoutPass($Root,[double]$W,[double]$H){
    for($k=0;$k -lt 3;$k++){ $Root.Measure((New-Object Windows.Size $W,$H)); $Root.Arrange((New-Object Windows.Rect 0,0,$W,$H)); $Root.UpdateLayout() }
}
$script:LayoutNamesDone=@{}
function Test-LayoutNames([string]$Page,$PageRoot){
    # 5.28.9 (QA): every button, box, list and clickable card a person can reach has a name a screen reader says - the
    # name Windows' UI Automation gives it (its text, AutomationProperties.Name or what labels it). Once per page and tab.
    if($script:LayoutNamesDone.ContainsKey($Page)){ return }; $script:LayoutNamesDone[$Page]=$true
    $st=New-Object System.Collections.Generic.Stack[object]; $st.Push($PageRoot)
    while($st.Count){
        $el=$st.Pop()
        if($el -is [System.Windows.UIElement] -and $el.Visibility -ne 'Visible'){ continue }
        $inner=$false
        if($el -is [System.Windows.FrameworkElement]){
            $hand=($null -ne $el.Cursor -and [string]$el.Cursor -eq 'Hand')
            $ctl=($el -is [System.Windows.Controls.Primitives.ButtonBase] -or $el -is [System.Windows.Controls.ComboBox] -or $el -is [System.Windows.Controls.Primitives.TextBoxBase] -or $el -is [System.Windows.Controls.Slider] -or $el -is [System.Windows.Controls.PasswordBox])
            # Parts inside another control's own look (a list's arrow, a scroll bar's buttons) are read as that control.
            $p=[System.Windows.Media.VisualTreeHelper]::GetParent($el)
            while($p){ if($p -is [System.Windows.Controls.Primitives.ButtonBase] -or $p -is [System.Windows.Controls.ComboBox] -or $p -is [System.Windows.Controls.Primitives.ScrollBar] -or $p -is [System.Windows.Controls.Primitives.TextBoxBase]){ $inner=$true; break }; $p=[System.Windows.Media.VisualTreeHelper]::GetParent($p) }
            if($el -is [System.Windows.Controls.GridViewColumnHeader] -and -not [string]$el.Content){ $inner=$true }
            if(($ctl -or $hand) -and -not $inner){
                $name=''; try{ $peer=[System.Windows.Automation.Peers.UIElementAutomationPeer]::CreatePeerForElement($el); if($peer){ $name=[string]$peer.GetName() } }catch{}
                $id=if($el.Name){$el.Name}else{$el.GetType().Name}
                if(-not $name.Trim()){ Add-LayoutProblem $Page 'all sizes' 'no screen-reader name' $id ('{0}; ToolTip ''{1}''' -f $el.GetType().Name,[string]$el.ToolTip) }
                elseif($name.Trim() -notmatch '[A-Za-z0-9]'){ Add-LayoutProblem $Page 'all sizes' 'screen-reader name is only a symbol' $id ('name "{0}"' -f $name.Trim()) }
            }
        }
        if($el -is [System.Windows.Media.Visual] -or $el -is [System.Windows.Media.Media3D.Visual3D]){
            $n=[System.Windows.Media.VisualTreeHelper]::GetChildrenCount($el)
            for($i=$n-1;$i -ge 0;$i--){ $st.Push([System.Windows.Media.VisualTreeHelper]::GetChild($el,$i)) }
        }
    }
}

function Test-LayoutAt([string]$Page,[string]$Size,$Root,$PageRoot,[double]$W,[double]$H){
    Invoke-LayoutPass $Root $W $H
    $tabs=@([YumLayoutProbe]::Tabs($PageRoot) | Where-Object { $_.Items.Count -gt 1 })
    $runs=New-Object System.Collections.ArrayList
    if($tabs.Count -eq 0){ [void]$runs.Add(@{Tab=$null;Index=-1;Name=''}) }
    foreach($t in $tabs){ for($i=0;$i -lt $t.Items.Count;$i++){ $hd=$t.Items[$i]; $hn=if($hd -is [System.Windows.Controls.HeaderedContentControl]){[string]$hd.Header}else{[string]$i}; [void]$runs.Add(@{Tab=$t;Index=$i;Name=$hn}) } }
    foreach($r in $runs){
        $label=$Page
        if($null -ne $r.Tab){ $r.Tab.SelectedIndex=$r.Index; Invoke-LayoutPass $Root $W $H; $label=('{0} > {1}' -f $Page,$r.Name) }
        Test-LayoutNames $label $PageRoot
        foreach($i in [YumLayoutProbe]::Check($Root,$PageRoot)){
            $pg=if($i.Area -eq 'shell'){'Main window (sidebar and footer)'}else{$label}
            Add-LayoutProblem $pg $Size $i.Kind $i.Element $i.Detail
        }
    }
    foreach($t in $tabs){ $t.SelectedIndex=0 }
}
function Move-LayoutContent($Window,[switch]$Hosted){
    $c=$Window.Content; $Window.Content=$null
    if($null -ne $Window.Resources -and $Window.Resources.Count -gt 0 -and $c -is [System.Windows.FrameworkElement]){
        foreach($rk in @($Window.Resources.Keys)){ if(-not $c.Resources.Contains($rk)){ $c.Resources[$rk]=$Window.Resources[$rk] } }
    }
    if($Hosted){ try{ $cb=$Window.FindName('Close'); if($null -ne $cb){ $cb.Visibility='Collapsed' } }catch{} }
    return $c
}
function New-LayoutHost($Window,$Content){
    $b=New-Object System.Windows.Controls.Border; $b.Child=$Content
    [System.Windows.Documents.TextElement]::SetFontFamily($b,$Window.FontFamily); [System.Windows.Documents.TextElement]::SetFontSize($b,$Window.FontSize)
    [System.Windows.Documents.TextElement]::SetForeground($b,$Window.Foreground); $b.UseLayoutRounding=$true
    [System.Windows.Media.TextOptions]::SetTextFormattingMode($b,[System.Windows.Media.TextOptions]::GetTextFormattingMode($Window))
    return $b
}
function Read-LayoutWindow([string]$Path){
    [xml]$x=Read-YumXamlText -Path $Path
    $w=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $x))
    return @{Window=$w;Xml=$x}
}

$tmp=Join-Path $env:TEMP ('yum-layout-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
$oldDir=$script:Yum.ConfigDirectory; $script:Yum.ConfigDirectory=$tmp; $oldUi=$script:Yum['Ui']
$global:YumLayoutWindow=$null
function Enter-YumPage { param($Key,$Window,[switch]$Persistent) $global:YumLayoutWindow=$Window; return $true }
function Show-YumConfirmOption { param($Title,$Heading,$Message,$Option,$OptionNote,$Checked,$OkText,[switch]$Warning) return @{Ok=$false;Checked=$false} }
$loaded=New-Object System.Collections.ArrayList; $failedLoads=New-Object System.Collections.ArrayList
try{
    # --- the pages hosted in the main window: the list in UI\Shell.ps1 (Invoke-YumPageFunction), each page's XAML file
    # from its own Show- function; Settings and About are built by their Show- function (as SettingsAboutLayoutTest does).
    $pageFns=[ordered]@{}
    foreach($m in [regex]::Matches([regex]::Match($shellText,'(?s)function Invoke-YumPageFunction \{.*?\n\}').Value,"'(\w+)'\{(Show-Yum\w+)\}")){ $pageFns[$m.Groups[1].Value]=$m.Groups[2].Value }
    Assert-That ($pageFns.Count -ge 14) ('Found the pages in UI\Shell.ps1 ({0}).' -f $pageFns.Count)
    $runSetup=@('Settings','About')
    $usedXaml=@{'MainWindow.xaml'=$true;'Theme.xaml'=$true}

    $mainXaml=Read-LayoutWindow (Join-Path $repoRoot 'UI\Xaml\MainWindow.xaml'); $mw=$mainXaml.Window
    $mroot=Move-LayoutContent $mw; $mhost=New-LayoutHost $mw $mroot
    $ui=@{}; foreach($m in [regex]::Matches($mwText,'x:Name="(\w+)"')){ $o=$mw.FindName($m.Groups[1].Value); if($null -ne $o){ $ui[$m.Groups[1].Value]=$o } }
    $script:Yum.Ui=$ui
    $pageHost=$mw.FindName('PageHost'); $overview=$mw.FindName('OverviewPage')
    Assert-That ($null -ne $pageHost -and $null -ne $overview) 'The main window has PageHost and OverviewPage.'

    $pages=New-Object System.Collections.ArrayList
    [void]$pages.Add(@{Key='Overview';Content=$null;Root=$overview})
    foreach($key in @($pageFns.Keys)){
        $fn=$pageFns[$key]
        try{
            $body=(Get-Command $fn -CommandType Function).ScriptBlock.ToString()
            $xf=[regex]::Match($body,'UI\\Xaml\\(\w+\.xaml)').Groups[1].Value
            if($xf){ $usedXaml[$xf]=$true }
            if($key -in $runSetup){
                $global:YumLayoutWindow=$null; & $fn
                $win=$global:YumLayoutWindow; Assert-That ($null -ne $win) "$fn handed its window to the shell."
                [xml]$xml=Read-YumXamlText -Path (Join-Path $repoRoot ('UI\Xaml\'+$xf))
            }else{
                Assert-That ([bool]$xf) "$fn loads a XAML file from UI\Xaml."
                $lw=Read-LayoutWindow (Join-Path $repoRoot ('UI\Xaml\'+$xf)); $win=$lw.Window; $xml=$lw.Xml
            }
            [void](Set-LayoutStandIns $win $xml)
            try{ Set-YumPageEmptyListTexts -Key $key -Window $win }catch{}
            Set-YumListFill -Root $win   # as Enter-YumPage does: the widest column takes the room a wider window adds
            $rf=[regex]::Match($body,"Set-YumHeaderReflow -Grid \`$window\.FindName\('(\w+)'\) -Buttons \`$window\.FindName\('(\w+)'\)")
            if($rf.Success){ Set-YumHeaderReflow -Grid $win.FindName($rf.Groups[1].Value) -Buttons $win.FindName($rf.Groups[2].Value) }
            $content=Move-LayoutContent $win -Hosted
            [void]$pages.Add(@{Key=$key;Content=$content;Root=$content;Window=$win})
        }catch{ [void]$failedLoads.Add(('{0} ({1}): {2}' -f $key,$fn,$_.Exception.Message)) }
    }
    $null=Set-LayoutStandIns $mw $mainXaml.Xml
    # 5.28.9 (QA): the Overview's big numbers at the widths real PCs show - the XAML's "-- GB" is far narrower than "12.34 GB".
    $script:OverviewRealValues=[ordered]@{Available='12.34 GB';CpuSpeed='4.56 GHz';DiskFree='1,234 GB free';GpuName='GeForce RTX 3060 Laptop'}
    foreach($k in $script:OverviewRealValues.Keys){ $c=$mw.FindName($k); Assert-That ($c -is [System.Windows.Controls.TextBlock]) ('The Overview has its {0} value.' -f $k); $c.Text=$script:OverviewRealValues[$k] }
    foreach($sz in $mainSizes){
        Set-YumSidebarCompact -Compact ($sz.W -lt $compactBelow)
        foreach($p in $pages){
            if($p.Key -eq 'Overview'){
                $pageHost.Content=$null; $pageHost.Visibility='Collapsed'; $overview.Visibility='Visible'
                # 5.28.9: as the main window's SizeChanged does - the cards go 2 x 2 below 1000 px (Update-YumOverviewFit).
                Update-YumOverviewFit -Window $mw -WindowWidth $sz.W; Invoke-LayoutPass $mhost ($sz.W-$frameW) ($sz.H-$frameH); Update-YumOverviewFit -Window $mw -WindowWidth $sz.W
            }
            else{ $overview.Visibility='Collapsed'; $pageHost.Content=$p.Content; $pageHost.Visibility='Visible' }
            Test-LayoutAt $p.Key $sz.Label $mhost $p.Root ($sz.W-$frameW) ($sz.H-$frameH)
            $pageHost.Content=$null
        }
    }
    foreach($p in $pages){ [void]$loaded.Add($p.Key) }

    # --- every other window: the remaining UI\Xaml files, the windows built in code from a XAML string, and the mini bar
    $dialogs=New-Object System.Collections.ArrayList
    foreach($f in Get-ChildItem -LiteralPath (Join-Path $repoRoot 'UI\Xaml') -Filter *.xaml -File | Sort-Object Name){
        if($usedXaml.ContainsKey($f.Name)){ continue }
        try{ $lw=Read-LayoutWindow $f.FullName; [void]$dialogs.Add(@{Name=$f.BaseName;Window=$lw.Window;Xml=$lw.Xml}) }catch{ [void]$failedLoads.Add(('{0}: {1}' -f $f.Name,$_.Exception.Message)) }
    }
    foreach($src in @(Get-ChildItem -LiteralPath (Join-Path $repoRoot 'UI'),(Join-Path $repoRoot 'Core'),(Join-Path $repoRoot 'App') -Filter *.ps1 -File)){
        if($src.Name -eq 'MiniBar.ps1'){ continue }
        foreach($m in [regex]::Matches([IO.File]::ReadAllText($src.FullName),'(?s)@([''"])\r?\n(<Window\b.*?</Window>)\r?\n\1@')){
            $title=Get-LayoutAttr ([regex]::Match($m.Groups[2].Value,'(?s)<Window\s[^>]*>').Value) 'Title'
            $nm=('{0} ({1})' -f $title,$src.Name)
            if($m.Groups[1].Value -eq '"' -and $m.Groups[2].Value -match '\$'){ [void]$failedLoads.Add("$nm`: its XAML is filled in with variables"); continue }
            try{ $t=Convert-YumThemeText $m.Groups[2].Value; $w=[Windows.Markup.XamlReader]::Parse($t); [void]$dialogs.Add(@{Name=$nm;Window=$w;Xml=[xml]$t}) }catch{ [void]$failedLoads.Add(('{0}: {1}' -f $nm,$_.Exception.Message)) }
        }
    }
    try{
        $mt=Convert-YumThemeText $script:YumMiniXaml; $mb=[Windows.Markup.XamlReader]::Parse($mt); $stats=$mb.FindName('Stats')
        foreach($k in 'RAM','CPU','GPU','Disk','Net'){ $st=New-YumMiniStat $k '#CFA8FF'; $st.Value.Text='42%'; [void]$stats.Children.Add($st.Panel) }
        [void]$dialogs.Add(@{Name='Mini bar';Window=$mb;Xml=[xml]$mt})
    }catch{ [void]$failedLoads.Add('Mini bar: '+$_.Exception.Message) }

    foreach($d in $dialogs){
        $w=$d.Window
        try{
            [void](Set-LayoutStandIns $w $d.Xml -Dialog)
            $c=Move-LayoutContent $w; $h=New-LayoutHost $w $c
            $chromeW=if($w.WindowStyle -eq 'None'){0}else{$frameW}; $chromeH=if($w.WindowStyle -eq 'None'){0}else{$frameH}
            $stc=[string]$w.SizeToContent
            $sizes=New-Object System.Collections.ArrayList
            $W0=if([double]::IsNaN($w.Width)){[double]::PositiveInfinity}else{$w.Width}; $H0=if([double]::IsNaN($w.Height)){[double]::PositiveInfinity}else{$w.Height}
            if($stc -eq 'WidthAndHeight'){ $W0=[double]::PositiveInfinity; $H0=[double]::PositiveInfinity }
            if($stc -eq 'Height'){ $H0=[double]::PositiveInfinity }
            [void]$sizes.Add(@{Label='opening size';W=$W0;H=$H0})
            if($w.ResizeMode -in 'CanResize','CanResizeWithGrip' -and $w.MinWidth -gt 0 -and $w.MinHeight -gt 0 -and $stc -eq 'Manual'){ [void]$sizes.Add(@{Label=('smallest window {0}x{1}' -f $w.MinWidth,$w.MinHeight);W=$w.MinWidth;H=$w.MinHeight}) }
            foreach($sz in $sizes){
                $cw=$sz.W-$chromeW; $ch=$sz.H-$chromeH
                if([double]::IsInfinity($cw) -or [double]::IsInfinity($ch)){
                    $h.Measure((New-Object Windows.Size $cw,$ch))
                    if([double]::IsInfinity($cw)){ $cw=$h.DesiredSize.Width }; if([double]::IsInfinity($ch)){ $ch=$h.DesiredSize.Height }
                }
                if($sz.Label -eq 'opening size'){
                    $ow=$cw+$chromeW; $oh=$ch+$chromeH
                    foreach($s in $screens){ if($ow -gt $s.W+1 -or $oh -gt $s.H+1){ Add-LayoutProblem $d.Name $s.Name 'bigger than the screen' ('window {0:0}x{1:0}' -f $ow,$oh) ('opens at {0:0}x{1:0}; the screen has {2}x{3} above the taskbar' -f $ow,$oh,$s.W,$s.H) } }
                }
                Test-LayoutAt $d.Name ('{0} ({1:0}x{2:0})' -f $sz.Label,($cw+$chromeW),($ch+$chromeH)) $h $c $cw $ch
            }
            [void]$loaded.Add($d.Name)
        }catch{ [void]$failedLoads.Add(('{0}: {1}' -f $d.Name,$_.Exception.Message)) }
    }
}finally{
    $script:Yum.ConfigDirectory=$oldDir; $script:Yum.Ui=$oldUi
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

# --- one line per problem: the same element and problem at several sizes is listed once, with every size it happens at
# (A problem outside a page's tabs - Settings' own list - is the same on every tab: it is listed once under the page.)
foreach($p in $problems){ $p | Add-Member -NotePropertyName Base -NotePropertyValue (($p.Page -split ' > ')[0]) }
$groups=@($problems | Group-Object Base,Kind,Element)
foreach($g in $groups){ $pl=@($g.Group | ForEach-Object { $_.Page } | Select-Object -Unique); $g | Add-Member -NotePropertyName Shown -NotePropertyValue $(if($pl.Count -eq 1){$pl[0]}else{$g.Group[0].Base}) }
$lines=New-Object System.Collections.ArrayList
foreach($pg in @($groups | Group-Object { $_.Shown } | Sort-Object Name)){
    [void]$lines.Add(('[{0}]' -f $pg.Name))
    foreach($g in @($pg.Group | Sort-Object { $_.Group[0].Kind },{ $_.Group[0].Element })){
        $first=$g.Group | Select-Object -First 1
        $at=@($g.Group | ForEach-Object { '{0}: {1}' -f $_.Size,$_.Detail } | Select-Object -Unique)
        [void]$lines.Add(('  {0}: {1}' -f $first.Kind,$first.Element))
        foreach($a in $at){ [void]$lines.Add(('      at {0}' -f $a)) }
    }
}
foreach($f in $failedLoads){ [void]$lines.Add(('[could not load] {0}' -f $f)) }
$summary=('{0} pages and windows laid out ({1}), {2} problems, {3} could not be loaded, {4:0.0} s' -f $loaded.Count,($loaded -join ', '),$groups.Count,$failedLoads.Count,$clock.Elapsed.TotalSeconds)
if($Keys){ $groups | ForEach-Object { '    ''' + (('{0}|{1}|{2}' -f $_.Group[0].Base,$_.Group[0].Kind,$_.Group[0].Element) -replace '''','''''') + '''' } | Sort-Object -Unique | ForEach-Object { Write-Host $_ }; return }
if($Report){ $lines | ForEach-Object { Write-Host $_ }; Write-Host $summary; return }
# 5.28.8 (CEO, release cut 2026-12-13): findings left for 5.28.9 were listed here; 5.28.9 fixed all 32, so the list is
# empty. The test fails on any finding, and on a listed one that no longer happens (take it off - the list only shrinks).
# -Keys prints the keys.
$known5289=@()
$keyOf={ param($g) '{0}|{1}|{2}' -f $g.Group[0].Base,$g.Group[0].Kind,$g.Group[0].Element }
$new=@($groups | Where-Object { (& $keyOf $_) -notin $known5289 })
$gone=@($known5289 | Where-Object { $k=$_; -not @($groups | Where-Object { (& $keyOf $_) -eq $k }).Count })
Assert-That ($gone.Count -eq 0) ("Fixed - take these off the 5.28.9 list in this test:`n" + ($gone -join "`n"))
Assert-That ($new.Count -eq 0 -and $failedLoads.Count -eq 0) ("New layout problems a user would see:`n" + (($new | ForEach-Object { & $keyOf $_ }) -join "`n") + "`n" + ($failedLoads -join "`n") + "`n" + $summary)
Write-Host ('PageLayoutTest passed. ' + $summary)
