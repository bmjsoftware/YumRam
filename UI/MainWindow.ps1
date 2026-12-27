#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
if(-not (Get-Command Add-YumCompiledType -ErrorAction SilentlyContinue)){ . (Join-Path $PSScriptRoot '..\Core\TypeCache.ps1') }   # 5.15.9: compiled-helper cache


function Initialize-YumTheme {
    # 5.4: load UI\Xaml\Theme.xaml once into Application.Resources so every window shares one design
    # system (tokens + control styles). Windows are loaded with XamlReader and never call Application.Run,
    # but WPF still resolves StaticResource/implicit styles through Application.Current.Resources.
    if([bool]$script:YumThemeLoaded){return}
    $themePath=Join-Path $script:Yum.Root 'UI\Xaml\Theme.xaml'
    if(-not(Test-Path -LiteralPath $themePath)){return}
    $app=[System.Windows.Application]::Current
    if($null -eq $app){$app=New-Object System.Windows.Application;$app.ShutdownMode=[System.Windows.ShutdownMode]::OnExplicitShutdown}
    $themeText=[IO.File]::ReadAllText($themePath,[System.Text.UTF8Encoding]::new($false,$true)); try{ $themeText=Convert-YumThemeText $themeText }catch{}   # 5.28: themes
    $theme=[Windows.Markup.XamlReader]::Parse($themeText)
    $app.Resources.MergedDictionaries.Add($theme)
    $script:YumThemeLoaded=$true
}
$script:YumThemeLoaded=$false

function Read-YumXamlText {
    param([Parameter(Mandatory=$true)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        throw "XAML file not found: $Path"
    }
    try { Initialize-YumTheme } catch { try { Write-YumLogException -Context 'Theme load failed; using window styles' -Exception $_.Exception } catch {} }
    $utf8 = [System.Text.UTF8Encoding]::new($false,$true)
    $text=[System.IO.File]::ReadAllText($Path, $utf8)
    try{ $text=Convert-YumThemeText $text }catch{}   # 5.28: the chosen theme's colours
    return $text
}
function Test-YumAdministrator {
    try{$id=[Security.Principal.WindowsIdentity]::GetCurrent();$p=New-Object Security.Principal.WindowsPrincipal($id);return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)}catch{return $false}
}
function Test-YumAskedForRights {
    # 5.29.3 (line 255): this YUMRAM was started by a YUMRAM that asked Windows for administrator rights. The word is on this
    # start's command line only (App\YUMRAM.ps1): no file and no setting, so nothing stays behind when a start breaks off.
    try{ return [bool]$script:Yum['AskedForRights'] }catch{ return $false }
}
function Start-YumElevated {
    if(Test-YumAdministrator){
        # 5.28.4 (GitHub #16): the admin-only copy hands over to the user's YUMRAM when it no longer matches it; an
        # administrator start of the user's YUMRAM sets up, repairs or refreshes the no-prompt copy (Core\Elevation.ps1).
        try{ if((Test-YumRunningProtected) -and (Start-YumInstalledCopyForRepair)){ return $false } }catch{}
        try{ [void](Complete-YumPendingElevationChoice) }catch{}   # 5.28.9: a Settings choice saved before "Restart as administrator"
        try{ Invoke-YumElevationUpkeep }catch{}
        return $true
    }
    # 5.12: no UAC prompt every time. NoPrompt: start through the highest-privilege scheduled task (set up once
    # in Settings). Never: keep running without administrator (admin-only reclaim steps are skipped).
    $mode='Ask';try{$mode=Get-YumElevationMode}catch{}
    if($mode -eq 'Never'){Write-YumLog 'Starting without administrator (Settings: never ask).';return $true}
    # 5.29.3 (line 255): Windows was already asked for this start, or the YUMRAM task started this copy, and there are still no
    # rights. Asking again went round without an end and no window ever opened. Now YUMRAM opens without them and says so.
    $why=''
    if(Test-YumAskedForRights){ $why='Windows was asked once and started YUMRAM without administrator rights' }
    else{ $inCopy=$false; try{ $inCopy=[bool](Test-YumRunningProtected) }catch{}; if($inCopy){ $why='the YUMRAM task started YUMRAM without administrator rights' } }
    if($why){
        Write-YumLog ('Starting without administrator: {0}. YUMRAM does not ask again in this start.' -f $why)
        $script:Yum['ElevationNotice']='Windows did not start YUMRAM as administrator, so it runs without it and a few deep-cleaning steps are skipped.'
        return $true
    }
    if($mode -eq 'NoPrompt' -or $null -ne (Get-YumElevatedTask)){
        if(Start-YumViaElevatedTask){Write-YumLog 'Started the administrator instance through the YUMRAM scheduled task (no prompt).';return $false}
        Write-YumLog 'No-prompt start not available right now; asking Windows once instead (that start repairs it).'
    }
    try{
        $scriptPath=Join-Path $script:Yum.Root 'App\YUMRAM.ps1'
        $powershell=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        if(-not (Test-Path -LiteralPath $scriptPath)){throw "YUMRAM startup script not found: $scriptPath"}
        $quotedScript='"{0}"' -f ($scriptPath -replace '"','\"')
        $arguments='-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File {0} -AskedForRights' -f $quotedScript   # 5.29.3 (line 255)
        Write-YumLog ('Requesting elevation for: {0}' -f $scriptPath)
        $proc=Start-Process -FilePath $powershell -Verb RunAs -WindowStyle Hidden -ArgumentList $arguments -WorkingDirectory $script:Yum.Root -PassThru -ErrorAction Stop
        if($null -eq $proc){throw 'Windows did not return an elevated process handle.'}
        Write-YumLog ('Elevated process launched successfully. PID={0}' -f $proc.Id)
        return $false
    }catch{
        # 5.28.5: saying No to Windows' question (or any failure here) used to show "Startup Error" with technical text
        # and quit, so YUMRAM never opened. Now it opens without administrator and says so in plain words.
        Write-YumLogException -Context 'Elevation launch failed; continuing without administrator' -Exception $_.Exception
        $declined=$false; try{ $declined=([int]$_.Exception.NativeErrorCode -eq 1223) }catch{}
        if(-not $declined){ try{ $declined=($_.Exception.InnerException -and [int]$_.Exception.InnerException.NativeErrorCode -eq 1223) }catch{} }
        $script:Yum['ElevationNotice']=$(if($declined){'YUMRAM is running without administrator rights, so a few deep-cleaning steps are skipped.'}else{'Windows did not start YUMRAM as administrator, so it runs without it and a few deep-cleaning steps are skipped.'})
        return $true
    }
}
function Get-YumBrush {param([string]$Hex) try{ $Hex=Convert-YumThemeHex $Hex }catch{}; if($script:Yum.BrushCache.Contains($Hex)){return $script:Yum.BrushCache[$Hex]} $b=New-Object System.Windows.Media.SolidColorBrush([System.Windows.Media.ColorConverter]::ConvertFromString($Hex));try{$b.Freeze()}catch{};$script:Yum.BrushCache[$Hex]=$b;return $b}
function Set-YumFooter {
    # 5.28.8 (QA): -Routine = the monitor's every-tick line. A message from something you did ("Free RAM failed",
    # "Update not installed") stays at least 8 s - before, the next tick replaced it after 0.25 s, unread.
    param([string]$Text,[switch]$Routine)
    $now=[datetime]::UtcNow
    if($Routine){ $until=$script:Yum['FooterHoldUntil']; if($null -ne $until -and $now -lt [datetime]$until){ return } }
    else{ $script:Yum['FooterHoldUntil']=$now.AddSeconds(8) }
    try{$script:Yum.Ui.Footer.Text=$Text}catch{}
}
function Show-YumToast {
    # 5.14: a clear confirmation that a change was applied (the footer line alone was easy to miss).
    param([string]$Text,[ValidateSet('Ok','Warn')][string]$Kind='Ok',[double]$Seconds=3.0)
    try{
        $w=$script:Yum.Window;if($null -eq $w){return}
        $t=$w.FindName('Toast');if($null -eq $t){return}
        $hex=if($Kind -eq 'Warn'){'#FBBF24'}else{'#86EFAC'}
        $t.BorderBrush=Get-YumBrush $hex;$icon=$w.FindName('ToastIcon');$icon.Foreground=Get-YumBrush $hex;$icon.Text=$(if($Kind -eq 'Warn'){'!'}else{''})
        $w.FindName('ToastText').Text=$Text
        $t.Visibility='Visible'
        # 5.28.8 (Design A4): with Windows' "Animation effects" off the toast appears and goes without fading (read on
        # every toast, so a change in Windows counts from the next one).
        $still=$false; try{ $still=-not [System.Windows.SystemParameters]::ClientAreaAnimation }catch{}
        $kf=if($still){'System.Windows.Media.Animation.DiscreteDoubleKeyFrame'}else{'System.Windows.Media.Animation.LinearDoubleKeyFrame'}
        $fade=New-Object System.Windows.Media.Animation.DoubleAnimationUsingKeyFrames
        foreach($step in @(@(1.0,$(if($still){0.0}else{0.15})),@(1.0,$Seconds),@(0.0,($Seconds+0.4)))){
            [void]$fade.KeyFrames.Add((New-Object -TypeName $kf -ArgumentList ([double]$step[0]),([System.Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::FromSeconds([double]$step[1])))))
        }
        $t.BeginAnimation([System.Windows.UIElement]::OpacityProperty,$fade)
        $script:Yum['LastToast']=$Text
    }catch{}
}
function New-YumGraphText {
    # 5.28.8 (group 7, 2a): 12 px is the smallest text anywhere in YUMRAM; the graph's labels too.
    param([string]$Text,[double]$X,[double]$Y,[string]$Hex='#B8A9C9',[double]$Size=12)
    $t=New-Object System.Windows.Controls.TextBlock;$t.Text=$Text;$t.FontSize=$Size;$t.Foreground=Get-YumBrush $Hex
    [System.Windows.Controls.Canvas]::SetLeft($t,$X);[System.Windows.Controls.Canvas]::SetTop($t,$Y);return $t
}
# 5.15.9 (CPU use measured: the Overview graph took ~38 ms per redraw, twice a second): the line geometry is
# built in compiled code from two number arrays instead of a PowerShell object per point.
if(-not ('YumGraphGeo' -as [type])){
    Add-YumCompiledType -TypeName 'YumGraphGeo' -ReferencedAssemblies PresentationCore,WindowsBase -Source @'
using System; using System.Windows; using System.Windows.Media;
public static class YumGraphGeo {
    public static StreamGeometry Build(double[] xs, double[] vs, double top, double height, double maxGap) {
        var g = new StreamGeometry();
        using (var c = g.Open()) {
            bool started = false; double prevX = 0;
            for (int i = 0; i < xs.Length && i < vs.Length; i++) {
                double v = Math.Max(0, Math.Min(100, vs[i]));
                var pt = new Point(xs[i], top + height - (v / 100.0) * height);
                if (!started || xs[i] - prevX > maxGap) { c.BeginFigure(pt, false, false); started = true; } else { c.LineTo(pt, true, true); }
                prevX = xs[i];
            }
        }
        g.Freeze();
        return g;
    }
    // 5.16.1: the live 30-second view - newest value at the right edge, one point per sample.
    public static StreamGeometry BuildSeries(System.Collections.IList vals, double x0, double plotW, int limit, double top, double height) {
        var g = new StreamGeometry();
        int n = vals == null ? 0 : vals.Count;
        if (limit < 2) limit = 2;
        double step = plotW / (limit - 1), offset = (limit - n) * step;
        using (var c = g.Open()) {
            bool started = false;
            for (int i = 0; i < n; i++) {
                double v; try { v = Convert.ToDouble(vals[i]); } catch { continue; }
                if (double.IsNaN(v)) continue;
                v = Math.Max(0, Math.Min(100, v));
                var pt = new Point(x0 + offset + i * step, top + height - (v / 100.0) * height);
                if (!started) { c.BeginFigure(pt, false, false); started = true; } else { c.LineTo(pt, true, true); }
            }
        }
        g.Freeze();
        return g;
    }
}
'@
}
function Set-YumGraphPath {
    # Draws one series as a line in a lane; a gap in the data (missing buckets) breaks the line instead of
    # being bridged by a long straight segment. -X/-V (number arrays) use the compiled builder.
    param($Path,[object[]]$Points,[double]$Top,[double]$Height,[double]$MaxGapX,[double[]]$X,[double[]]$V)
    if($null -ne $X -and $null -ne $V){ $Path.Data=[YumGraphGeo]::Build($X,$V,$Top,$Height,$MaxGapX); return }
    $geo=New-Object System.Windows.Media.StreamGeometry
    $ctx=$geo.Open()
    try{
        $prevX=$null
        foreach($p in $Points){
            $y=$Top+$Height-(([math]::Max(0,[math]::Min(100,[double]$p.V))/100.0)*$Height)
            $pt=New-Object System.Windows.Point([double]$p.X,$y)
            if($null -eq $prevX -or ([double]$p.X-$prevX) -gt $MaxGapX){ $ctx.BeginFigure($pt,$false,$false) } else { $ctx.LineTo($pt,$true,$true) }
            $prevX=[double]$p.X
        }
    }finally{$ctx.Close()}
    $geo.Freeze();$Path.Data=$geo
}
function Update-YumGraph {
    # 5.14: two lanes on one time axis instead of four crossing lines on one scale.
    #   Top lane    - Available RAM (0-100 % of total) with a dashed line at your memory goal: below the
    #                 dashed line = below goal. (RAM in use is its mirror image; it has its own bar below.)
    #   Bottom lane - CPU and GPU 3D (0-100 %).
    # Before, Available and In use always crossed near 50 %, and CPU/GPU sat on top of each other at the
    # bottom of the same scale - hard to read in every time range.
    try{
        $canvas=$script:Yum.Ui.Graph
        $w=[double]$canvas.ActualWidth
        $h=[double]$canvas.ActualHeight
        if($w -le 10 -or $h -le 10){return}
        $L=$script:Yum['GraphLayout']
        if($null -eq $L -or [math]::Abs([double]$L.W-$w) -gt 1 -or [math]::Abs([double]$L.H-$h) -gt 1){
            $canvas.Children.Clear()
            $labelW=38.0;$gapH=18.0
            $memTop=14.0;$memH=[math]::Max(20,($h-$gapH-28)*0.58);$cpuTop=$memTop+$memH+$gapH+14;$cpuH=[math]::Max(16,$h-$cpuTop-8)
            $L=@{W=$w;H=$h;X0=$labelW;PlotW=($w-$labelW-4);MemTop=$memTop;MemH=$memH;CpuTop=$cpuTop;CpuH=$cpuH}
            foreach($lane in @(@($memTop,$memH,'Available RAM'),@($cpuTop,$cpuH,'CPU  ·  GPU 3D'))){
                foreach($pc in @(0,50,100)){
                    $y=$lane[0]+$lane[1]-($pc/100.0)*$lane[1]
                    $ln=New-Object System.Windows.Shapes.Line;$ln.X1=$labelW;$ln.X2=$w-4;$ln.Y1=$y;$ln.Y2=$y;$ln.Stroke=Get-YumBrush '#321B42';$ln.StrokeThickness=1;[void]$canvas.Children.Add($ln)
                    # 5.28.8 (group 7, 2a): 12 px labels on every second line only (0 % and 100 %; the 50 % line stays).
                    if($pc -ne 50){ [void]$canvas.Children.Add((New-YumGraphText -Text ('{0}%' -f $pc) -X 0 -Y ($y-8) -Hex '#9888AB' -Size 12)) }
                }
                [void]$canvas.Children.Add((New-YumGraphText -Text $lane[2] -X ($labelW+2) -Y ($lane[0]-16) -Hex '#B8A9C9' -Size 12))
            }
            $goal=New-Object System.Windows.Shapes.Line;$goal.Stroke=Get-YumBrush '#FBBF24';$goal.StrokeThickness=1.2;$goal.StrokeDashArray=New-Object System.Windows.Media.DoubleCollection;[void]$goal.StrokeDashArray.Add(5);[void]$goal.StrokeDashArray.Add(4);$goal.X1=$labelW;$goal.X2=$w-4;$goal.Visibility='Collapsed'
            [void]$canvas.Children.Add($goal);$L.Goal=$goal
            $goalText=New-YumGraphText -Text '' -X 0 -Y 0 -Hex '#FBBF24' -Size 12;$goalText.Visibility='Collapsed';[void]$canvas.Children.Add($goalText);$L.GoalText=$goalText
            foreach($spec in @(@('Avail','#86EFAC'),@('Cpu','#FF9ECD'),@('Gpu',[string]$script:Yum.Config.GPUColor))){
                $path=New-Object System.Windows.Shapes.Path;$path.Stroke=Get-YumBrush $spec[1];$path.StrokeThickness=2;$path.StrokeLineJoin='Round';$path.SnapsToDevicePixels=$true
                [void]$canvas.Children.Add($path);$L[$spec[0]]=$path
            }
            $script:Yum['GraphLayout']=$L
        }
        # Goal line (Available must stay above it).
        try{
            $total=0.0;$snap=Get-YumSnapshotCopy;if($snap -and $snap.Memory){$total=[double]$snap.Memory.TotalGB}
            $goalGB=[double]$script:Yum.Config.CleanupTargetAvailableGB
            if($total -gt 0 -and $goalGB -gt 0){
                $gp=[math]::Min(100.0,($goalGB/$total)*100);$gy=$L.MemTop+$L.MemH-($gp/100.0)*$L.MemH
                $L.Goal.Y1=$gy;$L.Goal.Y2=$gy;$L.Goal.Visibility='Visible'
                $L.GoalText.Text=('goal {0:0.#} GB' -f $goalGB);[System.Windows.Controls.Canvas]::SetLeft($L.GoalText,[math]::Max($L.X0,$w-84));[System.Windows.Controls.Canvas]::SetTop($L.GoalText,$gy-16);$L.GoalText.Visibility='Visible'
            }else{$L.Goal.Visibility='Collapsed';$L.GoalText.Visibility='Collapsed'}
        }catch{}
        $range=[string]$script:Yum['GraphRange']
        $xs=@{Avail=(New-Object System.Collections.Generic.List[double]);Cpu=(New-Object System.Collections.Generic.List[double]);Gpu=(New-Object System.Collections.Generic.List[double])}
        # 5.16.1 fix: 5.16.0 lost this line, so the graph threw (strict mode) and stayed empty.
        $vs=@{Avail=(New-Object System.Collections.Generic.List[double]);Cpu=(New-Object System.Collections.Generic.List[double]);Gpu=(New-Object System.Collections.Generic.List[double])}
        if($range -and $range -ne '30s'){
            $win=switch($range){'5m'{300.0};'1h'{3600.0};default{43200.0}}
            $nb=$(if($range -eq '5m'){60}else{180})
            foreach($b in (Get-YumHistorySeries -WindowSeconds $win -Buckets $nb)){
                $x=$L.X0+[double]$b.X*$L.PlotW
                foreach($k in 'Avail','Cpu','Gpu'){ $v=[double]$b.$k; if(-not [double]::IsNaN($v)){ $xs[$k].Add($x); $vs[$k].Add($v) } }
            }
            $maxGap=($L.PlotW/$nb)*2.5
        } else {
            # 5.16.1: the live 30-second view is built in one compiled call per line (new data enters from the right).
            $limit=[math]::Max(2,[int]$script:Yum.GraphPointsLimit)
            $L.Avail.Data=[YumGraphGeo]::BuildSeries($script:Yum.GraphMemoryAvailable,$L.X0,$L.PlotW,$limit,$L.MemTop,$L.MemH)
            $L.Cpu.Data=[YumGraphGeo]::BuildSeries($script:Yum.GraphCPU,$L.X0,$L.PlotW,$limit,$L.CpuTop,$L.CpuH)
            $L.Gpu.Data=[YumGraphGeo]::BuildSeries($script:Yum.GraphGPU,$L.X0,$L.PlotW,$limit,$L.CpuTop,$L.CpuH)
            return
        }
        Set-YumGraphPath -Path $L.Avail -X $xs.Avail.ToArray() -V $vs.Avail.ToArray() -Top $L.MemTop -Height $L.MemH -MaxGapX $maxGap
        Set-YumGraphPath -Path $L.Cpu -X $xs.Cpu.ToArray() -V $vs.Cpu.ToArray() -Top $L.CpuTop -Height $L.CpuH -MaxGapX $maxGap
        Set-YumGraphPath -Path $L.Gpu -X $xs.Gpu.ToArray() -V $vs.Gpu.ToArray() -Top $L.CpuTop -Height $L.CpuH -MaxGapX $maxGap
    }catch{Write-YumLogException -Context 'Graph update failed' -Exception $_.Exception}
}
function Get-YumUiSnapshot {return Get-YumSnapshotCopy}

# ---------------------------------------------------------------- 5.12 history (5 min / 1 h / 12 h)
# One point every 5 s (also while hidden in the tray), kept for 12 h; saved as 1-minute averages on exit so
# a restart keeps it. Drawn on the same true 0-100 % scale, by time, from oldest (left) to now (right).
function Get-YumHistoryPath { return (Join-Path ([string]$script:Yum.ConfigDirectory) 'history.json') }
function Add-YumHistoryPoint {
    param([double]$Mem,[double]$Avail,[double]$Cpu,[double]$Gpu)
    try{
        if($null -eq $script:Yum['History']){$script:Yum['History']=New-Object System.Collections.Generic.List[object]}
        $now=Get-Date
        if($null -ne $script:Yum['HistoryLast'] -and ($now-[datetime]$script:Yum['HistoryLast']).TotalSeconds -lt 5){return}
        $script:Yum['HistoryLast']=$now
        $h=$script:Yum['History'];$h.Add([pscustomobject]@{T=$now;Mem=$Mem;Avail=$Avail;Cpu=$Cpu;Gpu=$Gpu})
        $cut=$now.AddHours(-12);while($h.Count -gt 0 -and [datetime]$h[0].T -lt $cut){$h.RemoveAt(0)}
    }catch{}
}
function Save-YumHistory {
    try{
        $h=$script:Yum['History'];if($null -eq $h -or $h.Count -eq 0){return}
        $rows=@($h | Group-Object { ([datetime]$_.T).ToString('yyyy-MM-ddTHH:mm') } | ForEach-Object {
            $g=$_.Group;$cpu=@($g|Where-Object{-not [double]::IsNaN([double]$_.Cpu)})
            [pscustomobject]@{T=$_.Name;M=[math]::Round((($g|Measure-Object Mem -Average).Average),1);A=[math]::Round((($g|Measure-Object Avail -Average).Average),1);C=$(if($cpu.Count){[math]::Round((($cpu|Measure-Object Cpu -Average).Average),1)}else{-1});G=[math]::Round((($g|Measure-Object Gpu -Average).Average),1)} })
        ConvertTo-Json -InputObject @($rows) -Compress | Set-Content -LiteralPath (Get-YumHistoryPath) -Encoding UTF8
    }catch{}
}
function Import-YumHistory {
    try{
        $script:Yum['History']=New-Object System.Collections.Generic.List[object]
        $p=Get-YumHistoryPath;if(-not (Test-Path -LiteralPath $p)){return}
        $parsed=Get-Content -LiteralPath $p -Raw | ConvertFrom-Json   # PS 5.1: assign first, then enumerate
        $cut=(Get-Date).AddHours(-12)
        foreach($r in @($parsed)){ try{ $t=[datetime]::ParseExact([string]$r.T,'yyyy-MM-ddTHH:mm',[Globalization.CultureInfo]::InvariantCulture); if($t -ge $cut){ $script:Yum['History'].Add([pscustomobject]@{T=$t;Mem=[double]$r.M;Avail=[double]$r.A;Cpu=$(if([double]$r.C -lt 0){[double]::NaN}else{[double]$r.C});Gpu=[double]$r.G}) } }catch{} }
    }catch{}
}
function Set-YumGraphRange {
    param([string]$Range)
    $script:Yum['GraphRange']=$Range
    $ui=$script:Yum.Ui
    foreach($k in @(@('Range30s','30s'),@('Range5m','5m'),@('Range1h','1h'),@('Range12h','12h'))){ try{ $b=$ui[$k[0]]; if($b){ $b.FontWeight=if($k[1] -eq $Range){'SemiBold'}else{'Normal'}; $b.Opacity=if($k[1] -eq $Range){1.0}else{0.55} } }catch{} }
    try{ $ui.GraphCaption.Text=switch($Range){'5m'{'last 5 minutes'};'1h'{'last hour'};'12h'{'last 12 hours'};default{'last 30 seconds'}} }catch{}
    Update-YumGraph
}
function Get-YumHistorySeries {
    # Averages history into buckets across the window; returns @{X=fraction 0..1; Mem; Avail; Cpu; Gpu} per bucket.
    param([double]$WindowSeconds,[int]$Buckets=180)
    $h=$script:Yum['History'];$out=New-Object System.Collections.Generic.List[object]
    if($null -eq $h){return $out}
    $now=Get-Date;$start=$now.AddSeconds(-$WindowSeconds);$size=$WindowSeconds/$Buckets
    $acc=@{}
    foreach($p in $h){
        $t=[datetime]$p.T;if($t -lt $start){continue}
        $i=[math]::Min($Buckets-1,[int][math]::Floor(($t-$start).TotalSeconds/$size))
        if(-not $acc.ContainsKey($i)){$acc[$i]=@{N=0;M=0.0;A=0.0;C=0.0;CN=0;G=0.0}}
        $a=$acc[$i];$a.N++;$a.M+=[double]$p.Mem;$a.A+=[double]$p.Avail;$a.G+=[double]$p.Gpu
        if(-not [double]::IsNaN([double]$p.Cpu)){$a.C+=[double]$p.Cpu;$a.CN++}
    }
    foreach($i in @($acc.Keys | Sort-Object)){ $a=$acc[$i]; $out.Add([pscustomobject]@{X=($i+0.5)/$Buckets;Mem=$a.M/$a.N;Avail=$a.A/$a.N;Cpu=$(if($a.CN){$a.C/$a.CN}else{[double]::NaN});Gpu=$a.G/$a.N}) }
    return $out
}
function Update-YumRing {
    # 5.11: circular meter (RAM and CPU). Arc from 12 o'clock clockwise; the fill carries severity
    # (series colour -> amber -> red) with the state also written as a word; the track is a light step
    # of the same colour (set in XAML).
    param($Ring,$Label,$StateLabel,$Track,[double]$Percent,[string]$NormalHex,[double]$Warn,[double]$Danger,[string[]]$Words=@('calm','busy','high'))
    try{
        if($null -eq $Ring){return}
        $p=[math]::Min(99.99,[math]::Max(0.0,$Percent))
        if($null -ne $Label){$Label.Text=('{0:N0}%' -f $Percent)}
        # 5.15.9: same value (0.1 %) and colour as last time = nothing to redraw (rings were rebuilt ~7 times a second).
        $hex=if($Percent -ge $Danger){'#F87171'}elseif($Percent -ge $Warn){'#FBBF24'}else{$NormalHex}
        $sig=('{0:F1}|{1}' -f $p,$hex)
        if([string]$Ring.Tag -eq $sig -and $null -ne $Ring.Data){ if($null -ne $StateLabel){$StateLabel.Text=if($Percent -ge $Danger){$Words[2]}elseif($Percent -ge $Warn){$Words[1]}else{$Words[0]}}; return }
        $Ring.Tag=$sig
        $size=[double]$Ring.Parent.Width;if($size -le 0 -or [double]::IsNaN($size)){$size=92.0};$thick=[double]$Ring.StrokeThickness;$r=($size-$thick)/2.0;$c=$size/2.0
        $angle=($p/100.0)*2*[math]::PI
        $fig=New-Object System.Windows.Media.PathFigure;$fig.StartPoint=(New-Object System.Windows.Point($c,($c-$r)));$fig.IsClosed=$false
        $end=New-Object System.Windows.Point(($c+$r*[math]::Sin($angle)),($c-$r*[math]::Cos($angle)))
        [void]$fig.Segments.Add((New-Object System.Windows.Media.ArcSegment($end,(New-Object System.Windows.Size($r,$r)),0.0,($p -gt 50),[System.Windows.Media.SweepDirection]::Clockwise,$true)))
        $geo=New-Object System.Windows.Media.PathGeometry;[void]$geo.Figures.Add($fig);$geo.Freeze();$Ring.Data=$geo
        $hex=if($Percent -ge $Danger){'#F87171'}elseif($Percent -ge $Warn){'#FBBF24'}else{$NormalHex}
        $Ring.Stroke=Get-YumBrush $hex;if($null -ne $Track){$Track.Stroke=Get-YumBrush $hex}
        if($null -ne $StateLabel){$StateLabel.Text=if($Percent -ge $Danger){$Words[2]}elseif($Percent -ge $Warn){$Words[1]}else{$Words[0]}}
    }catch{}
}
function Update-YumGpuRing {
    # 5.15.2: GPU tile ring (user: "give them all circle graphs at the top"). Text is set by the caller.
    param([double]$Percent)
    try{ $u=$script:Yum.Ui; if($null -ne $u['GpuRing']){ Update-YumRing -Ring $u.GpuRing -Label $null -StateLabel $u.GpuRingState -Track $u.GpuRingTrack -Percent $Percent -NormalHex '#B7E3FF' -Warn 70 -Danger 95 -Words @('calm','busy','maxed') } }catch{}
}
function Update-YumMemoryRing {
    # 5.4: RAM-in-use gauge. Draws an arc from 12 o'clock clockwise, sized to the ring's Grid.
    param([double]$Percent)
    try{ if($null -ne $script:Yum.Ui['MemoryRingTrack']){ Update-YumRing -Ring $script:Yum.Ui.MemoryRing -Label $script:Yum.Ui.MemoryRingText -StateLabel $script:Yum.Ui.MemoryRingState -Track $script:Yum.Ui.MemoryRingTrack -Percent $Percent -NormalHex '#CFA8FF' -Warn 70 -Danger 85 -Words @('comfy','filling','full'); return } }catch{}
    try{
        $ring=$script:Yum.Ui.MemoryRing;$label=$script:Yum.Ui.MemoryRingText
        if($null -eq $ring){return}
        $p=[math]::Min(99.99,[math]::Max(0.0,$Percent))
        if($null -ne $label){$label.Text=('{0:N0}%' -f $Percent)}
        $size=104.0;$thick=10.0;$r=($size-$thick)/2.0;$c=$size/2.0
        $angle=($p/100.0)*2*[math]::PI
        $start=New-Object System.Windows.Point($c,($c-$r))
        $end=New-Object System.Windows.Point(($c+$r*[math]::Sin($angle)),($c-$r*[math]::Cos($angle)))
        $fig=New-Object System.Windows.Media.PathFigure;$fig.StartPoint=$start;$fig.IsClosed=$false
        $arc=New-Object System.Windows.Media.ArcSegment($end,(New-Object System.Windows.Size($r,$r)),0.0,($p -gt 50),[System.Windows.Media.SweepDirection]::Clockwise,$true)
        [void]$fig.Segments.Add($arc)
        $geo=New-Object System.Windows.Media.PathGeometry;[void]$geo.Figures.Add($fig);$geo.Freeze()
        $ring.Data=$geo
        # Colour by pressure: calm below 70%, amber to 85%, red above.
        $ring.Stroke=if($Percent -ge 85){Get-YumBrush '#F87171'}elseif($Percent -ge 70){Get-YumBrush '#FBBF24'}else{Get-YumBrush '#CFA8FF'}
    }catch{}
}
function Update-YumTargetGoalHint {
    # 5.28.9 (G1, CEO): under the Overview's memory goal - "Set for your 16 GB PC. You can change it any time." while the
    # goal is automatic, else "GB to keep free".
    try{
        $h=$script:Yum.Ui['TargetGoalHint']; if($null -eq $h){ return }
        $t='GB to keep free'
        if([bool]$script:Yum.Config['MemoryGoalAuto']){ $n=''; try{ $n=Get-YumAutoMemoryGoalNote }catch{}; if($n){ $t=$n } }
        if([string]$h.Text -ne $t){ $h.Text=$t }
    }catch{}
}
function Update-YumTargetUi {
    try {
        Update-YumTargetGoalHint
        $s=Get-YumSnapshotCopy
        if($null -eq $s -or $null -eq $s.Memory -or $null -eq $script:Yum.Ui.TargetBox){return}
        $m=$s.Memory
        $target=[double]$script:Yum.Config.MinimumAvailableGB
        if($target -le 0){$target=0.1}
        $ratio=[math]::Min(100.0,([double]$m.AvailableGB/$target)*100)
        $text=if([double]$m.AvailableGB -ge $target){'Your goal: {0:N1} GB free - met' -f $target}else{'Your goal: {0:N1} GB free - {1:N1} GB short' -f $target,($target-[double]$m.AvailableGB)}
        # 5.3.2: show what this PC can realistically reach right now (current Available + what the
        # current mode may trim x the retention learned on this machine).
        $est=$script:Yum.ReachableEstimate
        $outOfReach=$false
        if($null -ne $est){
            $reachable=[double]$m.AvailableGB+[double]$est.ReclaimableGB
            $outOfReach=($m.AvailableGB -lt $target -and $reachable -lt ($target-0.1))
            if($m.AvailableGB -lt $target){ $text+=(' • YUMRAM can reach about {0:N1} GB' -f $reachable) }
            $learned=if([int]$est.RetentionSamples -ge 2){'learned on this PC from {0} reclaims' -f [int]$est.RetentionSamples}else{'default until YUMRAM has measured this PC'}
            $script:Yum.Ui.Target.ToolTip=("Reachable now ≈ {0:N1} GB = Available {1:N1} GB + {2:N1} GB that {3} mode may reclaim.`n{4} trimmable processes ({5:N0} MB) × {6:P0} retention ({7}).`nOnly part of trimmed memory becomes Available; Windows needs it for active apps." -f $reachable,$m.AvailableGB,[double]$est.ReclaimableGB,$est.Mode,[int]$est.CandidateCount,[double]$est.CandidateMB,[double]$est.Retention,$learned)
        }
        $script:Yum.Ui.Target.Text=$text
        $script:Yum.Ui.TargetBar.Value=$ratio
        $script:Yum.Ui.TargetStatus.Text=if($m.AvailableGB -ge $target){'On target'}elseif($outOfReach){'Out of reach'}else{'Below goal'}
        if($m.AvailableGB -ge $target){$brush='#86EFAC'}elseif($outOfReach -or $m.AvailableGB -ge ($target*.75)){$brush='#FDE68A'}else{$brush='#FCA5A5'}
        $script:Yum.Ui.TargetStatus.Foreground=Get-YumBrush $brush
        $script:Yum.Ui.TargetBar.Foreground=Get-YumBrush $brush
    } catch { Write-YumLogException -Context 'Target UI update failed' -Exception $_.Exception }
}
function Update-YumUiFromSnapshot {
    try{
        $s=Get-YumUiSnapshot
        if($null -eq $s -or $null -eq $s.Memory){return}
        $newSnapshot=($script:Yum.SnapshotVersion -ne $script:Yum.LastUiSnapshotVersion)
        $m=$s.Memory
        $target=[double]$script:Yum.Config.MinimumAvailableGB; try{ $target=[double](Get-YumEffectiveGoalGB) }catch{}   # 5.27.5: the game goal while playing
        if($target -le 0){$target=0.1}
        # 5.8.1 (measured: ~24% of one core at idle): draw only what is on screen. Hidden in the tray =
        # tray icon only; another page = sidebar only. History keeps recording, so the graph is whole
        # when you come back. Telemetry reads this flag to skip GPU sampling (display-only, ~0.25 s CPU).
        $windowShown=$false;try{$windowShown=[bool]$script:Yum.Window.IsVisible -and $script:Yum.Window.WindowState -ne [System.Windows.WindowState]::Minimized}catch{}
        $overviewShown=($windowShown -and [string]$script:Yum.CurrentPage -eq 'Overview')
        # 5.28.6 (GitHub #40): during a game YUMRAM is usually hidden, so the last-game report's "graphics up to N%" was
        # a stale reading. While a game runs: one graphics reading about every 15 s (the reading is the average since the
        # one before), even when hidden. Core\Games.ps1 only counts readings taken during the game.
        $wantGpu=$overviewShown
        try{ if(-not $wantGpu -and $null -ne $script:Yum.GameSession -and $null -ne $script:Yum.TelemetryCache){ $lg=$script:Yum.TelemetryCache['LastGpu']; $wantGpu=($null -eq $lg -or ((Get-Date)-[datetime]$lg).TotalSeconds -ge 15) } }catch{}
        try{ if($null -ne $script:Yum.TelemetryCache){ $script:Yum.TelemetryCache['UiWantsGpu']=$wantGpu } }catch{}
        if($newSnapshot -and -not $overviewShown){
            $script:Yum.LastUiSnapshotVersion=$script:Yum.SnapshotVersion
            $availablePctH=if([double]$m.TotalGB -gt 0){([double]$m.AvailableGB/[double]$m.TotalGB)*100}else{0}
            foreach($pair in @(@($script:Yum.GraphMemory,[double]$m.UsedPercent),@($script:Yum.GraphMemoryAvailable,[double]$availablePctH),@($script:Yum.GraphCPU,[double]$s.CPU),@($script:Yum.GraphGPU,[double]$s.GPU3D))){[void]$pair[0].Add($pair[1]);while($pair[0].Count -gt $script:Yum.GraphPointsLimit){$pair[0].RemoveAt(0)}}
            Add-YumHistoryPoint -Mem ([double]$m.UsedPercent) -Avail ([double]$availablePctH) -Cpu ([double]$s.CPU) -Gpu ([double]$s.GPU3D)
            Update-YumTray -Percent ([double]$m.UsedPercent) -AvailableGB ([double]$m.AvailableGB)
            if($windowShown){Update-YumSidebarStatus -UsedPercent ([double]$m.UsedPercent) -AvailableGB ([double]$m.AvailableGB) -TotalGB ([double]$m.TotalGB)}
            $script:Yum.UiNeedsFullRefresh=$true
            $newSnapshot=$false
        }
        $forcedRefresh=$false
        if($overviewShown -and [bool]$script:Yum['UiNeedsFullRefresh']){$script:Yum.UiNeedsFullRefresh=$false;$forcedRefresh=(-not $newSnapshot);$newSnapshot=$true}
        if($newSnapshot){
            $script:Yum.LastUiSnapshotVersion=$script:Yum.SnapshotVersion
            $script:Yum.Ui.Available.Text='{0:N2} GB' -f $m.AvailableGB
            $script:Yum.Ui.Memory.Text='{0:N1}%' -f $m.UsedPercent
            $cpuNow=[double]$s.CPU;$gpuNow=[double]$s.GPU3D;$lc=$script:Yum['LiveCpu'];if($null -eq $script:Yum.TelemetryTimer -and $null -ne $lc){$cpuNow=[double]$lc.Percent;$gpuNow=[double]$script:Yum['LiveGpuBusy']}   # 5.15.2: live readings while paused
            $script:Yum.Ui.CPU.Text='{0:N1}%' -f $cpuNow
            $script:Yum.Ui.GPU.Text='{0:N0}%' -f $gpuNow
            Update-YumGpuRing -Percent $gpuNow
            $script:Yum.Ui.Game.Text=if($s.Game.Detected){$s.Game.ProcessName}elseif(-not (Test-YumGameDetectionOn)){'Detection is off'}else{'None'}
            try{ Update-YumGameCard -Snapshot $s }catch{}
            $availablePct=if([double]$m.TotalGB -gt 0){([double]$m.AvailableGB/[double]$m.TotalGB)*100}else{0}
            $script:Yum.Ui.Usage.Text='{0:N2} / {1:N2} GB  •  Available {2:N2} GB ({3:N1}%)' -f $m.UsedGB,$m.TotalGB,$m.AvailableGB,$availablePct
            $script:Yum.Ui.MemoryBar.Value=[math]::Min(100,[math]::Max(0,$m.UsedPercent))
            Update-YumMemoryRing -Percent ([double]$m.UsedPercent)
            Update-YumRing -Ring $script:Yum.Ui.CpuRing -Label $script:Yum.Ui.CpuRingText -StateLabel $script:Yum.Ui.CpuRingState -Track $script:Yum.Ui.CpuRingTrack -Percent $cpuNow -NormalHex '#FF9ECD' -Warn 70 -Danger 90 -Words @('calm','busy','maxed')
            Update-YumTray -Percent ([double]$m.UsedPercent) -AvailableGB ([double]$m.AvailableGB)
            Update-YumSidebarStatus -UsedPercent ([double]$m.UsedPercent) -AvailableGB ([double]$m.AvailableGB) -TotalGB ([double]$m.TotalGB)
            if(-not $forcedRefresh){[void]$script:Yum.GraphMemory.Add([double]$m.UsedPercent)};while($script:Yum.GraphMemory.Count -gt $script:Yum.GraphPointsLimit){$script:Yum.GraphMemory.RemoveAt(0)}
            if(-not $forcedRefresh){[void]$script:Yum.GraphMemoryAvailable.Add([double]$availablePct)};while($script:Yum.GraphMemoryAvailable.Count -gt $script:Yum.GraphPointsLimit){$script:Yum.GraphMemoryAvailable.RemoveAt(0)}
            if(-not $forcedRefresh){[void]$script:Yum.GraphCPU.Add([double]$s.CPU)};while($script:Yum.GraphCPU.Count -gt $script:Yum.GraphPointsLimit){$script:Yum.GraphCPU.RemoveAt(0)}
            if(-not $forcedRefresh){[void]$script:Yum.GraphGPU.Add([double]$s.GPU3D)};while($script:Yum.GraphGPU.Count -gt $script:Yum.GraphPointsLimit){$script:Yum.GraphGPU.RemoveAt(0)}
            Add-YumHistoryPoint -Mem ([double]$m.UsedPercent) -Avail ([double]$availablePct) -Cpu ([double]$s.CPU) -Gpu ([double]$s.GPU3D)
            Update-YumTargetUi
            $script:Yum.Ui.Mode.Text=[string]$script:Yum.Config.Mode
            Update-YumGraph
        }
        $coreTimestamp=$script:Yum.LastCoreTelemetryUpdate
        if($coreTimestamp -eq [datetime]::MinValue){$coreTimestamp=$s.Timestamp}
        $age=((Get-Date)-$coreTimestamp).TotalSeconds
        $gpuAge=if($script:Yum.LastGpuSample -eq [datetime]::MinValue){999}else{((Get-Date)-$script:Yum.LastGpuSample).TotalSeconds}
        $gameAge=if($script:Yum.LastGameSample -eq [datetime]::MinValue){999}else{((Get-Date)-$script:Yum.LastGameSample).TotalSeconds}
        if($null -ne $script:Yum.Ui.TelemetryStatus){$script:Yum.Ui.TelemetryStatus.Text=$(if($age -le 3){'Live readings'}else{'Readings {0:N0} s old' -f $age});$script:Yum.Ui.TelemetryStatus.ToolTip=('Seconds since the last reading - memory/CPU: {0:N1}, graphics: {1:N1}, game check: {2:N1}' -f $age,$gpuAge,$gameAge)};if($null -ne $script:Yum.Ui.QuickMonitorTelemetry){$script:Yum.Ui.QuickMonitorTelemetry.Text=('Last reading {0:N1} s ago' -f $age)}
        # 5.15.2: VRAM always, and CPU % / speed / GPU busy also while monitoring is off (Core\LiveReadings.ps1).
        if($overviewShown){ Update-YumLiveReadingsUi -Paused:($null -eq $script:Yum.TelemetryTimer) }
        # 5.7: monitoring paused is not a fault. It used to show "Telemetry delayed" and a frozen "--%" in the
        # sidebar/tray; now it says Paused and keeps RAM readings live with one cheap read every 2 s.
        if($null -eq $script:Yum.TelemetryTimer){
            $script:Yum.Ui.Status.Text='● Paused';$script:Yum.Ui.Status.Foreground=Get-YumBrush '#FDE68A'
            if(((Get-Date)-[datetime]$script:Yum.LastPausedMemoryRead).TotalSeconds -ge 2){
                $script:Yum.LastPausedMemoryRead=Get-Date
                try{$pm=Get-YumMemoryTelemetry;if($null -ne $pm){Update-YumSidebarStatus -UsedPercent ([double]$pm.UsedPercent) -AvailableGB ([double]$pm.AvailableGB) -TotalGB ([double]$pm.TotalGB);Update-YumTray -Percent ([double]$pm.UsedPercent) -AvailableGB ([double]$pm.AvailableGB);Update-YumMemoryRing -Percent ([double]$pm.UsedPercent);$script:Yum.Ui.Available.Text='{0:N2} GB' -f $pm.AvailableGB;try{Update-YumSnapshotMemory -Memory $pm}catch{};try{Add-YumHistoryPoint -Mem ([double]$pm.UsedPercent) -Avail ([double]$pm.AvailableGB/[math]::Max(0.1,[double]$pm.TotalGB)*100) -Cpu $(if($null -ne $script:Yum['LiveCpu']){[double]$script:Yum['LiveCpu'].Percent}else{[double]::NaN}) -Gpu 0}catch{};$script:Yum.UiNeedsFullRefresh=$true}}catch{}
            }
            if($null -eq $script:Yum['LiveCpu']){ try{$script:Yum.Ui.CpuRingText.Text='--';$script:Yum.Ui.CpuRingState.Text='paused';$script:Yum.Ui.CpuRing.Data=$null;$script:Yum.Ui.CpuRing.ToolTip='CPU is measured while the Overview is open'}catch{} }
            if($null -ne $script:Yum.Ui.TelemetryStatus){$script:Yum.Ui.TelemetryStatus.Text='Monitoring paused'};if($null -ne $script:Yum.Ui.QuickMonitorTelemetry){$script:Yum.Ui.QuickMonitorTelemetry.Text='Automatic care is off.'}
            return
        }
        # 5.8: just started (or resumed) and no new sample yet - say so instead of 'Paused' / 'delayed'.
        $startedAt=[datetime]::MinValue;try{$startedAt=[datetime]$script:Yum['MonitoringStartedAt']}catch{}
        if($script:Yum.LastCoreTelemetryUpdate -lt $startedAt -and ((Get-Date)-$startedAt).TotalSeconds -lt 5){$script:Yum.Ui.Status.Text='● Starting…';$script:Yum.Ui.Status.Foreground=Get-YumBrush '#FDE68A';return}
        if($age -gt 3){$script:Yum.Ui.Status.Text=' Readings late';$script:Yum.Ui.Status.Foreground=Get-YumBrush '#FDE68A';Set-YumFooter -Routine (' Readings are late (last one {0:N1} s ago) - the PC is very busy.' -f $age)}elseif($null -ne $script:Yum.TelemetryTimer -and $script:Yum.LastCoreTelemetryUpdate -ne [datetime]::MinValue){$script:Yum.Ui.Status.Text='● Monitoring';$script:Yum.Ui.Status.Foreground=Get-YumBrush $script:Yum.Config.GPUColor;$pressure=Get-YumPressureDecision -Memory $m -Mode $script:Yum.Config.Mode;if($pressure.Emergency){$rb=$false;try{$rb=[bool](Test-YumReclaimBusy)}catch{};Set-YumFooter -Routine $(if($rb){' RAM is almost full - Free RAM is working on it now.'}else{' RAM is almost full - programs may slow down. Press Free RAM now.'})}elseif($null -ne $script:Yum.GameSession -and [bool]$script:Yum.GameSession['GoalMeasured'] -and $target -lt [double]$script:Yum.Config.MinimumAvailableGB){Set-YumFooter -Routine (' Game running - keeping {0:N1} GB free while you play (normally {1:N1} GB); now {2:N1} GB.' -f $target,[double]$script:Yum.Config.MinimumAvailableGB,$m.AvailableGB)}elseif($m.AvailableGB -lt $target){Set-YumFooter -Routine (' Less free RAM than your goal ({0:N1} GB) - YUMRAM is freeing some.' -f $target)}elseif($pressure.ShouldClean){Set-YumFooter -Routine ' RAM is getting full - YUMRAM is keeping an eye on it.'}else{Set-YumFooter -Routine ('Everything looks comfy   •  {0:N1} GB free for programs  •  your goal {1:N1} GB' -f $m.AvailableGB,$target)}}else{$script:Yum.Ui.Status.Text='● Paused';$script:Yum.Ui.Status.Foreground=Get-YumBrush '#FDE68A'}
    }catch{Write-YumLogException -Context 'UI refresh failed' -Exception $_.Exception}
}
function Update-YumGameCard {
    # 5.27.5: the Overview's game rows - while playing: the game goal and why; afterwards: the last game's short
    # report. Advice (anti-cheat, charger, graphics chip, heat) follows the device (laptop or desktop).
    param($Snapshot)
    $ui=$script:Yum.Ui; if($null -eq $ui['GameInfo']){ return }
    $live=$script:Yum.GameSession
    $info=''; $advice=@(); $gpuPath=''; $gpuName=''; $gpuLine=''
    if($null -ne $live -and $null -ne $Snapshot -and [bool]$Snapshot.Game.Detected){
        $user=[double]$script:Yum.Config.MinimumAvailableGB; $openNote=Get-YumGameOpenNote -Session $live
        if($openNote){ $info=$openNote }
        elseif($null -ne $live['GoalGB'] -and [double]$live['GoalGB'] -lt $user){ $info=('Game goal {0:N1} GB free while you play (normally {1:N1} GB) - what this PC reaches with the game running. YUMRAM tops up at most every few minutes and leaves the game alone.' -f [double]$live['GoalGB'],$user) }
        elseif($null -ne $live['GoalGB']){ $info=('Your goal ({0:N1} GB) still fits with the game running. Memory care leaves the game alone.' -f $user) }
        elseif($null -eq $script:Yum.TelemetryTimer){ $info='YUMRAM noticed your game. Automatic care is off, so it frees no memory by itself.' }   # Q-019
        else { $info='Game just started - measuring what free RAM this PC reaches with it running…' }
        $advice=@(Get-YumGameSessionAdvice -Session $live)
        try{ $g=$live['Gpu']; if($null -ne $g -and [string]$g.State -in 'Bad','Auto' -and [string]$g.Path){ $gpuPath=[string]$g.Path; $gpuName=[string]$g.Gpu; $gpuLine=[string]$g.Text } }catch{}
    } else {
        $last=Get-YumLastGameSession
        if($null -ne $last){
            $info='Last game: '+(Format-YumGameSessionLine -Session $last)
            $tip=@(('Played {0:N0} min, started {1}.' -f [double]$last.Minutes,([datetime]$last.Started).ToString('g')))
            if($null -ne $last.GameGoalGB){ $tip+=('Game goal {0:N1} GB free (normal goal {1:N1} GB); lowest free {2:N1} GB.' -f [double]$last.GameGoalGB,[double]$last.UserGoalGB,[double]$last.MinAvailableGB) }
            # 5.28.6 (GitHub #40): graphics only when it was measured during the game.
            $gm=$null; try{ if($null -ne $last.PSObject.Properties['GpuMax']){ $gm=$last.GpuMax } }catch{}
            if($null -ne $last.CpuAvg){ $tip+=('Processor {0}% on average, {1}% at most{2}.' -f $last.CpuAvg,$last.CpuMax,$(if($null -ne $gm){'; graphics up to {0}%' -f $gm}else{''})) }
            $tip+=('Device: {0}. Stored on this PC only (game-sessions.json). To delete it: Settings > CPU and gaming.' -f $(if($last.Device){$last.Device}else{'unknown'}))
            $ui.GameInfo.ToolTip=($tip -join [Environment]::NewLine)
            $advice=@(Get-YumGameSessionAdvice -Session $last)
            if([string]$last.GpuState -in 'Bad','Auto' -and [string]$last.GpuPath){ $gpuPath=[string]$last.GpuPath; $gpuLine=[string]$last.GpuText; $gpuName=([string]$last.GpuText -replace '^.*?(NVIDIA[^.]*?|AMD[^.]*?|Radeon[^.]*?|Intel Arc[^.]*?)( \(| makes|\.).*$','$1') }
        }else{ $ui.GameInfo.ToolTip=$null }   # Q-019: deleted - its details go too
    }
    # 5.28.4 (GitHub #27): Gaming power mode - what plan is in use for the game, a button to put the user's plan back,
    # and a short note (in the window) each time it switches or restores.
    try{
        $gp=$script:Yum['GamePower']
        if($null -ne $gp){
            # 5.28.8 (group 7, 1b): the plan in use and the button to put the user's own plan back are one warning bar.
            if([bool]$gp.Owned){ Set-YumInfoBar -Bar $ui.GamePowerBar -Kind Info -Text ('Power plan "{0}" while you play; "{1}" comes back when the game closes.' -f (Get-YumPowerPlanName ([string]$gp.Applied)),(Get-YumPowerPlanName ([string]$gp.Previous))) -ButtonText 'Put my power plan back' } else { Hide-YumInfoBar -Bar $ui.GamePowerBar }
            $note=[string]$gp.Note
            if($note -and $note -ne [string]$script:Yum['GamePowerNoteShown']){ $script:Yum['GamePowerNoteShown']=$note; Show-YumToast -Kind $(if([string]$gp.NoteKind -eq 'Warn'){'Warn'}else{'Ok'}) -Text ('Gaming power mode: '+$note) -Seconds 5 }
        }
    }catch{}
    if($gpuPath -and [string]$script:Yum['GameGpuFixed'] -eq $gpuPath){ $gpuPath='' }
    # 5.29.3: a program taken for a game by mistake, or a companion that shouldn't count.
    if($null -ne $ui['GameNotOne']){
        $k=''; try{ if($null -ne $Snapshot -and [bool]$Snapshot.Game.Detected -and $null -ne $Snapshot.Game.PSObject.Properties['Key']){ $k=[string]$Snapshot.Game.Key } }catch{}
        $can=($k -and $null -ne $live -and -not (Test-YumNotGame -Key $k) -and [int]$live.ProcessId -eq [int]$Snapshot.Game.ProcessId)
        $ui.GameNotOne.Tag=$(if($can){ @{Name=[string]$live.Name;Key=$k} }else{ $null }); $ui.GameNotOne.Visibility=$(if($can){'Visible'}else{'Collapsed'})
    }
    $ui.GameInfo.Text=$info; $ui.GameInfo.Visibility=$(if($info){'Visible'}else{'Collapsed'})
    # 5.28.8 (group 7, 1b): the graphics-chip advice moves out of the advice lines into its warning bar, with its fix button.
    if($gpuPath -and $gpuLine){ $advice=@($advice | Where-Object { [string]$_ -ne $gpuLine }) }
    $ui.GameAdvice.Text=($advice -join [Environment]::NewLine); $ui.GameAdvice.Visibility=$(if($advice.Count){'Visible'}else{'Collapsed'})
    if($gpuPath){ $short=($gpuName -replace '(?i)^NVIDIA GeForce |^AMD |Laptop GPU$','').Trim(); if(-not $short){ $short='fast graphics chip' }; $ui.GameGpuFix.Tag=$gpuPath; Set-YumInfoBar -Bar $ui.GameGpuBar -Kind Info -Text $(if($gpuLine){$gpuLine}else{'This game ran on the slower graphics chip.'}) -ButtonText ('Use the {0} for this game' -f $short) } else { Hide-YumInfoBar -Bar $ui.GameGpuBar }
}
function Get-YumGamePriorityIndex {
    # The Overview game-priority box's row for a saved choice. 5.28.6 (GitHub #40): saying No to "High" puts the box
    # back on this saved choice; it used to reset to "Keep Existing" and save that over the user's choice.
    param([string]$Stored)
    $priorityDisplay=@('Keep Existing','Normal (Default)','Above Normal (Game Preference)','High (Advanced)')
    $priorityLabel=switch($Stored){ 'KeepExisting'{'Keep Existing'}; 'AboveNormal'{'Above Normal (Game Preference)'}; 'High'{'High (Advanced)'}; default{'Normal (Default)'} }
    return [array]::IndexOf($priorityDisplay,$priorityLabel)
}
function Apply-YumUiConfig {
    $script:Yum.SuppressUiEvents=$true
    try{
        $modeTags=@('Safe','Balanced','Aggressive');$modeItems=@($script:Yum.Ui.ModeBox.Items);for($i=0;$i -lt $modeItems.Count;$i++){if([string]$modeItems[$i].Tag -eq [string]$script:Yum.Config.Mode){$script:Yum.Ui.ModeBox.SelectedIndex=$i;break}}
        $script:Yum.Ui.PriorityBox.SelectedIndex=Get-YumGamePriorityIndex -Stored ([string]$script:Yum.Config.GamePriority)
        if($null -ne $script:Yum.Ui.ModeHelp){$script:Yum.Ui.ModeHelp.Text=Get-YumModeHelpText -Mode ([string]$script:Yum.Config.Mode)}
        $script:Yum.Ui.TargetBox.Text=$script:Yum.Config.MinimumAvailableGB.ToString('0.##',[Globalization.CultureInfo]::InvariantCulture)
        # 5.7: the sidebar Mode badge followed only telemetry ticks, so a mode change in Settings looked ignored.
        if($null -ne $script:Yum.Ui.Mode){$script:Yum.Ui.Mode.Text=([string]$script:Yum.Config.Mode)}
        $script:Yum.Ui.AutoGame.IsChecked=[bool]$script:Yum.Config.AutoDetectGames
        $script:Yum.Ui.ProtectGame.IsChecked=[bool]$script:Yum.Config.ProtectGame
        $script:Yum.Ui.AutoClean.IsChecked=[bool]$script:Yum.Config.AutoCleanOnGameStart
        if($null -ne $script:Yum.Ui.CpuBalanceToggle){$script:Yum.Ui.CpuBalanceToggle.IsChecked=[bool](Get-YumCpuBalanceSettings).Enabled}
    }finally{$script:Yum.SuppressUiEvents=$false}
}
function Update-YumUpdateUi {
    # 5.10: picks up a finished background update check and shows the banner once something is available.
    try{
        $r=Receive-YumUpdateCheck
        if($null -eq $r){return}
        $ui=$script:Yum.Ui
        if([string]$r.Status -eq 'Available'){
            $ui.UpdateTitle.Text=('YUMRAM {0} is available' -f $r.Latest)
            $ui.UpdateText.Text=('You have {0}. The download is checked against its published SHA-256 before anything is installed; your settings and statistics are kept, and the current version is kept so you can go back.' -f $r.Current)
            if(Test-YumAutoUpdateEnabled){ $ui.UpdateText.Text=('You have {0}. YUMRAM downloads it in the background, checks its SHA-256 and installs it right away - it waits while you play and while YUMRAM is busy, for example with a virus scan or an update. Your settings are kept. Or press Install and restart now.' -f $r.Current) }
            $ui.UpdateBanner.Visibility='Visible'
            if(-not $script:Yum.Window.IsVisible -and -not (Test-YumAutoUpdateEnabled)){Show-YumTrayNotice -Title ('YUMRAM {0} is available' -f $r.Latest) -Text 'Open YUMRAM to install it.'}
        } else { $ui.UpdateBanner.Visibility='Collapsed' }
        # About shows the latest status if it is open.
        try{ $a=$script:Yum.Pages['About']; if($null -ne $a){ $a.Window.FindName('UpdateStatus').Text=[string]$r.Message } }catch{}
    }catch{ Write-YumLogException -Context 'Update UI failed' -Exception $_.Exception }
}
function Get-YumWorkInProgress {
    # 5.29.3 (Q-086): what YUMRAM is doing that a restart would cut off, in plain words, or ''. -Hard: only work that changes the
    # PC (installing, uninstalling, cleaning, shredding, wiping): that also makes "Install and restart" wait.
    # Every page says itself when it works (Busy, Jobs). A page that says so for a whole day is stuck and doesn't count.
    param([switch]$Hard,[datetime]$Now=(Get-Date))
    if($script:Yum['WipeJob']){ return 'YUMRAM is wiping free space' }
    if([bool]$script:Yum['ShredBusy']){ return 'YUMRAM is shredding files' }
    if([bool]$script:Yum['DiskAutoRunning']){ return 'a disk clean is running' }
    $names=@{Updates='the Updates page is working';Uninstaller='the Uninstall page is working';WindowsBloat='the Windows bloat page is working';DiskCleanup='Disk cleanup is working';Security='a virus scan or security check is running';Vpn='the VPN page is working';Health='a health check is running'}
    $since=$script:Yum['WorkSince']; if($null -eq $since){ $since=@{}; $script:Yum['WorkSince']=$since }
    $why=''
    foreach($k in @($script:Yum.Pages.Keys)){
        $on=$false; try{ $t=$script:Yum.Pages[$k].Window.Tag; if($t -is [hashtable]){ $on=([bool]$t['Busy'] -or [int]$t['Jobs'] -gt 0 -or [bool]$t['SpeedBusy'] -or [bool]$t['FileBusy'] -or $null -ne $t['DupPs'] -or $null -ne $t['TidyPs'] -or ($null -ne $t['UpdateProc'] -and -not $t['UpdateProc'].Proc.HasExited)) } }catch{}
        if(-not $on){ $since.Remove($k); continue }
        if(-not $since.ContainsKey($k)){ $since[$k]=$Now }
        if(($Now-[datetime]$since[$k]).TotalHours -ge 24){ continue }
        if($Hard -and $k -notin 'Updates','Uninstaller','WindowsBloat','DiskCleanup'){ continue }
        if(-not $why){ $why=$(if($names.ContainsKey([string]$k)){$names[[string]$k]}else{'an open page is working'}) }
    }
    if($why -or $Hard){ return $why }
    try{ $bg=$script:Yum['ClamBg']; if($null -ne $bg -and $null -ne $bg.Ps -and -not $bg.Handle.IsCompleted){ return $(if([string]$bg.Op -eq 'update'){'the threat database is being updated'}else{'a virus scan is running'}) } }catch{}
    return ''
}

function Get-YumUpdateBlocker {
    # 5.15.3: an automatic update only restarts YUMRAM when nothing important is going on. Returns why not, or ''.
    # -Pressed: the user pressed Install and restart; then only work that changes the PC is waited for.
    param([switch]$Pressed)
    $work=''; try{ $work=Get-YumWorkInProgress -Hard:$Pressed }catch{ try{ Write-YumLogException -Context 'Update wait check' -Exception $_.Exception }catch{} }
    if($Pressed){ return $work }
    try{ $s=$script:Yum.Snapshot; if([bool]$script:Yum['GameIdle']){ $s=$null }; if($null -ne $s -and $null -ne $s.Game -and [bool]$s.Game.Detected){ return ('a game is running ({0})' -f [string]$s.Game.ProcessName) }; if((Get-YumGamePidToProtect -Snapshot $s) -gt 0){ return 'a game is running' } }catch{}
    try{ if(Test-YumReclaimBusy){ return 'Free RAM is working' } }catch{}
    try{ $iw=$script:Yum.IntelligenceWindow; if((Test-YumPageAlive -Window $iw) -and $null -ne $iw.Tag -and ([bool]$iw.Tag.Busy -or [bool]$iw.Tag.ResearchBusy)){ return 'YUMRAM is identifying your programs' } }catch{}
    try{ $b=[int]$script:Yum['CpuBenchPid']; if($b -gt 0 -and (Get-Process -Id $b -ErrorAction SilentlyContinue)){ return 'Measure games is running' } }catch{}
    return $work
}

function Update-YumAutoUpdate {
    # 5.15.3 (user: "whenever an update becomes available it gets updated"). Called by the UI timer:
    #  - asks GitHub every 30 min whether a check is due (every 6 h),
    #  - downloads and verifies a new version in the background,
    #  - installs it at the first moment nothing important is going on, then YUMRAM restarts (hidden again if it was).
    try{
        if(((Get-Date)-[datetime]$script:Yum['LastAutoUpdateTick']).TotalSeconds -lt 5){return}
        $script:Yum['LastAutoUpdateTick']=Get-Date
        if(((Get-Date)-[datetime]$script:Yum['LastUpdateCheckAsk']).TotalMinutes -ge 5){ $script:Yum['LastUpdateCheckAsk']=Get-Date; try{ Start-YumUpdateCheck }catch{} }
        # 5.28.5: $manual = the user pressed Install and restart (downloads in the background too, then installs at once).
        $manual=[bool]$script:Yum['UpdateInstallNow']
        if(-not $script:Yum['UpdateTempCleaned']){ $script:Yum['UpdateTempCleaned']=$true; try{ [void](Remove-YumOldUpdateFolders) }catch{} }   # 5.28.5: once per start
        if(-not $manual -and -not (Test-YumAutoUpdateEnabled)){return}
        $info=$script:Yum['UpdateInfo']; if($null -eq $info -or [string]$info.Status -ne 'Available'){ $script:Yum['UpdateInstallNow']=$false; return }
        # 5.28.5: when it cannot install here (OneDrive / linked folder, or it failed twice), say so once and stop -
        # it used to download, try, fail and restart YUMRAM every ~15 minutes.
        $block=Get-YumUpdateInstallBlock -Version ([string]$info.Latest)
        if($block -and -not $manual){
            if([string]$script:Yum['UpdateBlockShown'] -ne [string]$info.Latest){
                $script:Yum['UpdateBlockShown']=[string]$info.Latest
                Write-YumLog ('Automatic update to {0} not tried: {1}.' -f $info.Latest,$block)
                # 5.28.6 (GitHub #39): after going back to an older version the newer one waits for a press, not a download.
                $tail=$(if($block -match 'went back from'){'Press "Install and restart" when you want it again.'}else{'Press "What''s new" to download it from the release page.'})
                try{ $script:Yum.Ui.UpdateText.Text=('YUMRAM {0} is out, but {1}. {2}' -f $info.Latest,$(if($block -match 'went back from'){$block}else{'it cannot update itself: '+$block}),$tail) }catch{}
            }
            return
        }
        $done=Receive-YumUpdateDownload
        if($null -ne $done){
            if([bool]$done.Success){ $script:Yum['UpdateStaged']=[string]$done.Staging; try{ $script:Yum['UpdateStagedFiles']=@([string]$done.FileList,[string]$done.FileListSha256,[string]$done.ExeSha256) }catch{ $script:Yum['UpdateStagedFiles']=$null }; $script:Yum['UpdateStagedVersion']=[string]$info.Latest; Write-YumLog ('Automatic update: {0} downloaded and verified; installing now unless a game is running.' -f $info.Latest) }
            else { $script:Yum['UpdateFailures']=[int]$script:Yum['UpdateFailures']+1; Write-YumLog ('Automatic update download failed: {0}' -f [string]$done.Message); try{ $script:Yum.Ui.UpdateText.Text=('Automatic update could not be downloaded: {0}. It is tried again later; Install and restart works too.' -f $done.Message) }catch{}
                if($manual){ $script:Yum['UpdateInstallNow']=$false; try{ $script:Yum.Ui.UpdateInstall.IsEnabled=$true; $script:Yum.Ui.UpdateText.Text=('Not installed: {0}' -f $done.Message); Set-YumFooter (' Update not installed: '+[string]$done.Message) }catch{} } }
        }
        $staged=[string]$script:Yum['UpdateStaged']
        if(-not $staged -or [string]$script:Yum['UpdateStagedVersion'] -ne [string]$info.Latest -or -not (Test-Path -LiteralPath $staged)){
            if($null -eq $script:Yum['UpdateDownloadPs'] -and [int]$script:Yum['UpdateFailures'] -lt 3){ Start-YumUpdateDownload -Info $info }
            return
        }
        $why=Get-YumUpdateBlocker -Pressed:$manual
        if($why -and $manual){ try{ $script:Yum.Ui.UpdateText.Text=('YUMRAM {0} is downloaded and checked. It waits because {1}, and installs right after that.' -f $info.Latest,$why) }catch{}; return }   # 5.29.3 (Q-086)
        if($why){ $script:Yum['UpdateHeadsUpAt']=[datetime]::MinValue; try{ $script:Yum.Ui.UpdateText.Text=('YUMRAM {0} is downloaded and checked. It waits because {1}, and installs by itself after that. Or press Install and restart.' -f $info.Latest,$why) }catch{}; return }
        # 5.15.6: no waiting for "a quiet moment" any more - only gaming (and YUMRAM's own work) delays it. If the window
        # is open, a 10-second heads-up first so nobody is surprised mid-click.
        if($script:Yum.Window.IsVisible -and -not $manual){
            $hu=[datetime]$script:Yum['UpdateHeadsUpAt']
            if($hu -eq [datetime]::MinValue){ $script:Yum['UpdateHeadsUpAt']=Get-Date; try{ Show-YumToast -Text ('Updating YUMRAM to {0} in a few seconds - back right after with your settings.' -f $info.Latest) -Seconds 8 }catch{}; return }
            if(((Get-Date)-$hu).TotalSeconds -lt 10){ return }
        }
        $hidden=-not $script:Yum.Window.IsVisible
        Update-YumConfigValue -Name StartHiddenOnce -Value $hidden
        Write-YumLog ('Automatic update: installing {0} now (YUMRAM restarts{1}).' -f $info.Latest,$(if($hidden){' hidden in the tray'}else{''}))
        try{ Show-YumTrayNotice -Title ('Updating YUMRAM to {0}' -f $info.Latest) -Text 'Back in a few seconds with your settings kept. What''s new: About > Check for updates, or the GitHub release page.' }catch{}
        Add-YumUpdateAttempt -Version ([string]$info.Latest)   # 5.28.5: remembered across the restart
        $sf=@($script:Yum['UpdateStagedFiles']); if($sf.Count -eq 3){ Invoke-YumApplyStagedUpdate -Staging $staged -FileList $sf[0] -FileListSha256 $sf[1] -ExeSha256 $sf[2] } else { Invoke-YumApplyStagedUpdate -Staging $staged }
        Exit-YumApp
    }catch{ Write-YumLogException -Context 'Automatic update failed' -Exception $_.Exception }
}

function Invoke-YumInstallUpdate {
    $info=$script:Yum['UpdateInfo']
    if($null -eq $info -or [string]$info.Status -ne 'Available'){return}
    # 5.28.5: where YUMRAM cannot replace its own files (OneDrive / linked folder), the button opens the release page.
    $block=Get-YumUpdateInstallBlock -Version ([string]$info.Latest)
    if($block -match 'OneDrive'){ try{ if([string]$info.PageUrl -match '^https://github\.com/'){ Start-Process ([string]$info.PageUrl) }; $script:Yum.Ui.UpdateText.Text=('YUMRAM {0} cannot update itself here ({1}). Download it from the release page that just opened.' -f $info.Latest,$block) }catch{}; return }
    # 5.28.5: the download and check ran on the window's thread and froze YUMRAM for up to a minute ("Not responding").
    # Now it downloads in the background; the window timer (Update-YumAutoUpdate) installs it the moment it is checked.
    $script:Yum.Ui.UpdateInstall.IsEnabled=$false
    $script:Yum.Ui.UpdateText.Text=('Downloading and checking YUMRAM {0}. YUMRAM restarts by itself when it is ready - keep using it meanwhile.' -f $info.Latest)
    Set-YumFooter 'Downloading the update...'
    $script:Yum['UpdateInstallNow']=$true; $script:Yum['LastAutoUpdateTick']=[datetime]::MinValue
    $st=[string]$script:Yum['UpdateStaged']
    if($null -eq $script:Yum['UpdateDownloadPs'] -and -not ($st -and [string]$script:Yum['UpdateStagedVersion'] -eq [string]$info.Latest -and (Test-Path -LiteralPath $st))){ Start-YumUpdateDownload -Info $info }
    Update-YumAutoUpdate
}
function Update-YumNoticesUi {
    # 5.12: leak alerts (queued by the CPU care worker) and a low-RAM warning, shown as tray notices.
    # 5.15: after "Measure games" finishes, share (opted in) or ask once.
    try{ if([bool]$script:Yum['CommunityPromptPending']){ $script:Yum['CommunityPromptPending']=$false; Invoke-YumCommunityAfterBenchmark } }catch{}
    # 5.29.3 (Q-038): the one-time question about online lookups, before anything else is asked.
    try{ if(Request-YumOnlineLookupsAnswer){ return } }catch{}
    # 5.29.0 (CEO, friends' sharing): once per start, a waiting "Keep sharing?" question is queued for the open window.
    try{ [void](Request-YumShareReAskAtStart) }catch{}
    # 5.28.7: after a game session was saved - share it (opted in) or ask once; a hidden window tries again in a minute.
    try{ if([bool]$script:Yum['CommunityGamesPending'] -and [datetime]::UtcNow -ge [datetime]$script:Yum['CommunityGamesNextTry']){ if(Invoke-YumCommunityAfterGame){ $script:Yum['CommunityGamesPending']=$false }else{ $script:Yum['CommunityGamesNextTry']=[datetime]::UtcNow.AddMinutes(1) } } }catch{}
    try{
        $st=Get-YumCpuBalanceState
        $q=$st['LeakNotices']
        if($null -ne $q -and $q.Count -gt 0){
            $n=$q[0];$q.RemoveAt(0)
            $msg=('{0} has grown by {1:N1} GB in {2} minutes and is still growing (now {3:N1} GB). That usually means a memory leak - closing and reopening it gives the memory back.' -f $n.Name,([double]$n.GrowthMB/1024),[int]$n.Minutes,([double]$n.ToMB/1024))
            Show-YumTrayNotice -Title ('{0} keeps using more RAM' -f $n.Name) -Text $msg
            Set-YumFooter (' '+$msg)
        }
        # Low RAM: Available under the goal by 1 GB+ for 2 minutes and automatic care is off or cannot fix it.
        $s=Get-YumSnapshotCopy;if($null -eq $s -or $null -eq $s.Memory){return}
        $goal=[double]$script:Yum.Config.MinimumAvailableGB
        $low=([double]$s.Memory.AvailableGB -lt ($goal-1.0))
        $alertOn=$true;try{if($script:Yum.Config.Contains('LowRamAlertEnabled')){$alertOn=[bool]$script:Yum.Config['LowRamAlertEnabled']}}catch{}
        # Q-019 (CEO): with Automatic care off, at most once per start of YUMRAM, not during a game, and only from a fresh
        # reading. The game watch reads memory; when it doesn't run (it stopped, or was not started yet) there is no fresh
        # reading, so no notice. Before, the reading from YUMRAM's start was judged for hours.
        $careOff=($null -eq $script:Yum.TelemetryTimer)
        $quiet=$false
        if($careOff){
            $limit=15.0; try{ $limit=[math]::Max(15.0,3*[double]$script:Yum.Config.GameDetectionIntervalSeconds) }catch{}
            $fresh=($null -ne $script:Yum['GameWatchPowerShell'] -and ((Get-Date)-[datetime]$s.Timestamp).TotalSeconds -le $limit)
            $quiet=([bool]$script:Yum['LowRamCareOffShown'] -or -not $fresh -or (Get-YumGamePidToProtect -Snapshot $s) -gt 0)
        }
        if(-not $low -or -not $alertOn -or $quiet){$script:Yum['LowRamSince']=$null;return}
        if($null -eq $script:Yum['LowRamSince']){$script:Yum['LowRamSince']=Get-Date;return}
        $helpless=($null -eq $script:Yum.TelemetryTimer) -or ([double]$script:Yum.ControllerBackoffSeconds -gt 0)
        $last=[datetime]::MinValue;try{if($script:Yum['LowRamNoticeAt']){$last=[datetime]$script:Yum['LowRamNoticeAt']}}catch{}
        if($helpless -and ((Get-Date)-[datetime]$script:Yum['LowRamSince']).TotalMinutes -ge 2 -and ((Get-Date)-$last).TotalMinutes -ge 60){
            $script:Yum['LowRamNoticeAt']=Get-Date; if($careOff){ $script:Yum['LowRamCareOffShown']=$true }
            $why=if($null -eq $script:Yum.TelemetryTimer){'Automatic care is off.'}else{'Nothing more can be trimmed right now.'}
            Show-YumTrayNotice -Title ('RAM is low: {0:N1} GB available' -f [double]$s.Memory.AvailableGB) -Text ('Your goal is {0:N1} GB. {1} Open "What''s running" to see what is using it.' -f $goal,$why)
        }
    }catch{}
}
function Update-YumLiveReadingsUi {
    # 5.15.2 (user report: "-- GHz" and a frozen GPU while monitoring was off; "GPU 3D" unexplained, no VRAM).
    # Every 2 s while the Overview is on screen: VRAM always; CPU %, speed and GPU busy too when monitoring is off.
    # Cheap: opened counters + one GPU-engine read (~10-25 ms measured), nothing while hidden or on another page.
    param([switch]$Paused)
    try{
        # Every 2 s; while a background reading is still missing (first seconds) every tick.
        $haveAll=($null -ne $script:Yum['LiveSampler'] -and $null -ne $script:Yum['LiveSampler'].Shared.Gpu -and $null -ne $script:Yum['LiveSampler'].Shared.Disk)
        if($haveAll -and ((Get-Date)-[datetime]$script:Yum['LastLiveReadingsRead']).TotalSeconds -lt 2){return}
        $script:Yum['LastLiveReadingsRead']=Get-Date
        $ui=$script:Yum.Ui
        # 5.15.9: latest background reading (no waiting); $null for a moment right after start.
        $g=Get-YumLiveReading -Kind Gpu
        if($null -ne $ui['GpuVram'] -and $null -ne $g){
            $ui.GpuVram.Text=Format-YumVram $g
            $ui.GpuVram.ToolTip=((@($g.Adapters) | ForEach-Object { if($null -ne $_.VramUsedGB){'{0}: {1:N0} % busy, VRAM {2:N2} / {3:N1} GB' -f $_.Name,$_.ThreeD,$_.VramUsedGB,$_.VramTotalGB}else{'{0}: {1:N0} % busy, {2:N1} GB VRAM' -f $_.Name,$_.ThreeD,$_.VramTotalGB} }) -join [Environment]::NewLine)
            if($null -ne $ui['GpuName'] -and $null -ne $g.Main){ $ui.GpuName.Text=Get-YumGpuShortName ([string]$g.Main.Name); $ui.GpuName.ToolTip=[string]$g.Main.Name }
            # 5.15.2: who holds graphics memory (read in the background; see Core\Vram.ps1).
            try{ $vu=@(Get-YumVramUsers | Select-Object -First 6); if($vu.Count){ $ui.GpuVram.ToolTip=[string]$ui.GpuVram.ToolTip+[Environment]::NewLine+[Environment]::NewLine+'Biggest users of graphics memory:'+[Environment]::NewLine+(($vu | ForEach-Object { '  {0}  {1:N0} MB on {2}' -f $_.Name,$_.MB,$_.Adapter }) -join [Environment]::NewLine)+[Environment]::NewLine+'Click a program in What''s running to see how to free it.' } }catch{}
        }
        # 5.16.2: temperatures next to the card titles (Core\LiveReadings.ps1 Get-YumLiveTemps).
        try{
            $tp=Get-YumLiveReading -Kind Temps
            if($null -ne $tp){
                foreach($pair in @(@('CpuTemp',$tp.CpuC,80,90,('CPU area, from Windows'' thermal zone ({0}). Laptops often run 80-95°C under load; above 95°C the CPU slows itself down.' -f $tp.CpuSource)),@('GpuTemp',$tp.GpuC,80,87,'Graphics chip, from the NVIDIA driver.'),@('DiskTemp',$tp.DiskC,50,60,'Hottest drive, from Windows'' drive health data (administrator only). SSDs slow down above about 70°C.'))){
                    $el=$ui[$pair[0]]; if($null -eq $el){continue}
                    $f=Format-YumTemp $pair[1] $pair[2] $pair[3]
                    if($null -ne $f){ $el.Text=$f.Text; $el.Foreground=Get-YumBrush $f.Hex; $el.ToolTip=$pair[4] }
                    elseif($pair[0] -eq 'GpuTemp' -and [bool]$tp.GpuAsleep){ $el.Text='asleep'; $el.Foreground=Get-YumBrush '#9888AB'; $el.ToolTip='The NVIDIA chip is asleep (saving battery). YUMRAM does not wake it just to read its temperature.' }
                    else{ $el.Text='' }
                }
            }
        }catch{}
        $d=Get-YumLiveReading -Kind Disk
        if($null -ne $ui['DiskBusy'] -and $null -ne $d){
            $ui.DiskBusy.Text=if($null -ne $d.Busiest){'{0:N0}%' -f $d.Busiest}else{'--%'}
            if($null -ne $d.Busiest -and $null -ne $ui['DiskRing']){ Update-YumRing -Ring $ui.DiskRing -Label $null -StateLabel $ui.DiskRingState -Track $ui.DiskRingTrack -Percent ([double]$d.Busiest) -NormalHex '#7DD3FC' -Warn 60 -Danger 90 -Words @('calm','busy','maxed') }
            $ui.DiskSpeed.Text=('Read {0} · Write {1}' -f (Format-YumDiskSpeed $d.ReadMBs),(Format-YumDiskSpeed $d.WriteMBs))
            $ui.DiskDetail.Text=Format-YumDiskLines $d -SkipDrive $env:SystemDrive
            if($null -ne $ui['DiskCard']){ $ui.DiskCard.ToolTip=("Busy = how much of the time your disk is working (Task Manager calls it 'Active time'). Near 100 % for a long time means programs wait for the disk. ms = how long the disk takes to answer (lower is better).`n`n{0}" -f (Format-YumDiskLines $d)) }
            $c0=@($d.Drives | Where-Object { $_.Letter -eq ($env:SystemDrive) } | Select-Object -First 1)
            if($c0.Count -and [double]$c0[0].TotalGB -gt 0){ $usedPct=100*(1-[double]$c0[0].FreeGB/[double]$c0[0].TotalGB); $ui.DiskSpaceBar.Value=$usedPct; $dfu=Get-YumDiskFullness -Free ([double]$c0[0].FreeGB) -Total ([double]$c0[0].TotalGB)   # 5.28.8: same 10/15% rule as Health
                $ui.DiskSpaceBar.Foreground=Get-YumBrush $(if($dfu.State -eq 'Bad'){'#F87171'}elseif($dfu.State -eq 'Warning'){'#FBBF24'}else{'#7DD3FC'})
                if($null -ne $ui['DiskFree']){ $ui.DiskFree.Text=('{0:N0} GB free' -f [double]$c0[0].FreeGB) }
                $ui.DiskSpaceText.Text=('of {0:N0} GB on {1}{2}' -f [double]$c0[0].TotalGB,$c0[0].Letter,$dfu.Word)
                $ui.DiskSpaceText.Foreground=Get-YumBrush $(if($dfu.State -eq 'Bad'){'#F87171'}elseif($dfu.State -eq 'Warning'){'#FBBF24'}else{'#B8A9C9'})
                $ui.DiskSpaceText.ToolTip=$(if($dfu.State -ne 'Good'){'Less than {0} % of the Windows drive is free. Windows needs room for updates and its page file: clean junk on the Disk cleanup page, then use What''s using space there to find big folders to move or delete.' -f $(if($dfu.State -eq 'Bad'){10}else{15})}else{$null}) }
        }
        if(-not $Paused){ $script:Yum['LiveCpu']=$null; return }
        $c=Get-YumLiveReading -Kind Cpu
        $script:Yum['LiveCpu']=$c
        if($null -ne $g){
            $script:Yum['LiveGpuBusy']=[double]$g.Busiest
            $ui.GPU.Text='{0:N0}%' -f [double]$g.Busiest
            Update-YumGpuRing -Percent ([double]$g.Busiest)
        }
        if($null -ne $c){
            $ui.CPU.Text='{0:N1}%' -f [double]$c.Percent
            Update-YumRing -Ring $ui.CpuRing -Label $ui.CpuRingText -StateLabel $ui.CpuRingState -Track $ui.CpuRingTrack -Percent ([double]$c.Percent) -NormalHex '#FF9ECD' -Warn 70 -Danger 90 -Words @('calm','busy','maxed')
            $ui.CpuRing.ToolTip='Live CPU use (monitoring is off, so CPU care and automatic RAM care are not acting).'
        }
        Update-YumCpuCardUi
    }catch{ Write-YumLogException -Context 'Live readings failed' -Exception $_.Exception }
}
function Update-YumCpuCardUi {
    # 5.11: the Overview CPU card (same layout as RAM): speed, processes/threads, busiest, CPU care state.
    try{
        $ui=$script:Yum.Ui;if($null -eq $ui -or $null -eq $ui['CpuSpeed']){return}
        $c=$script:Yum.TelemetryCache
        $paused=($null -eq $script:Yum.TelemetryTimer)
        $mhz=0.0;try{$mhz=[double]$c['CpuMHz']}catch{}
        $base=0.0;try{$base=[double]$c['CpuBaseMHz']}catch{}
        $live=$script:Yum['LiveCpu']
        if($paused -and $null -ne $live){ $mhz=[double]$live.MHz; if([double]$live.BaseMHz -gt 0){$base=[double]$live.BaseMHz} }
        if($mhz -le 0){$ui.CpuSpeed.Text='-- GHz'}else{$ui.CpuSpeed.Text=('{0:N2} GHz' -f ($mhz/1000.0))}
        $ui.CpuSpeed.ToolTip=if($base -gt 0){'Current effective speed across all cores. Base speed {0:N2} GHz; above it = boost, below it = saving power or held back by heat.' -f ($base/1000.0)}else{'Current effective speed across all cores.'}
        # 5.15.9: never wait for WMI here; for the first second show what .NET knows.
        $pr=if(Test-YumCpuProfileReady){Get-YumCpuProfile}else{[pscustomobject]@{Cores='…';Logical=[Environment]::ProcessorCount;Summary='Reading CPU details…'}}
        $procs=0;$threads=0;try{$procs=[int]$c['Processes'];$threads=[int]$c['Threads']}catch{}
        $ui.CpuDetails.Text=if($paused -or $procs -le 0){'{0} cores • {1} threads' -f $pr.Cores,$pr.Logical}else{'{0:N0} processes • {1:N0} threads • {2} cores / {3} logical' -f $procs,$threads,$pr.Cores,$pr.Logical}
        $ui.CpuDetails.ToolTip=$pr.Summary
        $st=Get-YumCpuBalanceState
        $top=@();try{$top=@($st['Top'])}catch{}
        $ui.CpuBusiest.Text=if($top.Count -gt 0){'Busiest: '+($top -join ', ')}else{''}
        $cfg=Get-YumCpuBalanceSettings
        $held=@(Get-YumCpuBalanceHeld -State $st).Count   # 5.28.8: a locked copy (the CPU care worker changes it every second)
        $status=if(-not $cfg.Enabled){'Care off'}elseif([bool]$st['Gaming']){'Gaming'}elseif($held -gt 0){'Holding back {0}' -f $held}else{'Watching'}
        $ui.CpuCareStatus.Text=$status
        $ui.CpuCareStatus.Foreground=if(-not $cfg.Enabled){Get-YumBrush '#FDE68A'}elseif($held -gt 0){Get-YumBrush '#FBBF24'}else{Get-YumBrush '#86EFAC'}
    }catch{}
}
function Update-YumCpuBalanceUi {
    param([switch]$Force)
    # 5.15.9 (CPU use measured: the window thread used ~21% of a core on the Overview): the CPU cards only change
    # when the CPU care worker ticks (1/s), so they are drawn at most once a second and not while hidden.
    # -Force (the on/off switch) draws right away.
    try{
        if(-not $Force){
            $shown=[bool]$script:Yum.Window.IsVisible -and $script:Yum.Window.WindowState -ne [System.Windows.WindowState]::Minimized
            if(-not $shown){return}
            if(((Get-Date)-[datetime]$script:Yum['LastCpuBalanceUi']).TotalMilliseconds -lt 950){return}
        }
        $script:Yum['LastCpuBalanceUi']=Get-Date
    }catch{}
    try{ Update-YumCpuCardUi }catch{}
    try{
        $ui=$script:Yum.Ui;if($null -eq $ui -or $null -eq $ui['CpuBalanceText']){return}
        $s=Get-YumCpuBalanceSummary
        $ui.CpuBalanceText.Text=[string]$s.Text
        $ui.CpuBalanceCount.Text=if(-not $s.Count){''}elseif([string]$s.Count -match '^0 '){'Has not needed to step in today.'}else{'Stepped in '+[string]$s.Count+'.'}
        $ui.CpuBalancePill.Visibility=if($s.Active){'Visible'}else{'Collapsed'}
        try{$cst=Get-YumCpuBalanceState;$lv=[string]$cst['Level'];if(-not $lv){$lv=Get-YumCpuCareLevel};$ui.CpuCareTitle.Text=('CPU care · {0}{1}' -f $lv,$(if([bool]$cst['Gaming']){' · gaming'}else{''}));if(Test-YumCpuProfileReady){$ui.CpuCareTitle.ToolTip=(Get-YumCpuProfile).Summary}}catch{}
    }catch{}
}
function Start-YumMonitoring {
    if($null -ne $script:Yum.TelemetryTimer){return}
    $script:Yum.StopRequested=$false
    Start-YumTelemetry
    $script:Yum.MonitoringActive=$true
    $script:Yum['MonitoringStartedAt']=Get-Date
    Start-YumControllerTimer;$script:Yum.Ui.Monitor.Content=' Turn off';$script:Yum.Ui.Status.Text='● Monitoring';if($null -ne $script:Yum.Ui.QuickMonitorStatus){$script:Yum.Ui.QuickMonitorStatus.Text='On: keeping free RAM above your goal';$script:Yum.Ui.QuickMonitorStatus.Foreground=Get-YumBrush $script:Yum.Config.GPUColor};$script:Yum.Ui.Status.Foreground=Get-YumBrush $script:Yum.Config.GPUColor;Write-YumLog 'Monitoring started.'
}
function Stop-YumMonitoring {
    $script:Yum.MonitoringActive=$false
    Stop-YumTelemetry;$script:Yum.Ui.Monitor.Content=' Turn on';$script:Yum.Ui.Status.Text='● Paused';if($null -ne $script:Yum.Ui.QuickMonitorStatus){$script:Yum.Ui.QuickMonitorStatus.Text='Off: YUMRAM frees no memory by itself';$script:Yum.Ui.QuickMonitorStatus.Foreground=Get-YumBrush '#FDE68A'};$script:Yum.Ui.Status.Foreground=Get-YumBrush '#FDE68A';Write-YumLog 'Monitoring stopped.'
}
# 5.28.6 (GitHub #40): the Overview box refused a memory goal above the installed RAM but Settings took up to 1000 GB.
# One check for both (UI\Dialogs.ps1 Settings > Apply uses it too).
function Get-YumInstalledRamInfo {
    # The memory reading the goal is checked against (TotalGB = installed RAM), or $null when it cannot be read.
    $s=$null; try{ $s=Get-YumSnapshotCopy }catch{}
    if($null -ne $s -and $null -ne $s.Memory){ return $s.Memory }
    try{ return (Get-YumMemoryTelemetry) }catch{ return $null }
}
function Test-YumGoalFitsRam {
    param([double]$GB,$Memory=(Get-YumInstalledRamInfo))
    return ($null -ne $Memory -and $GB -gt 0 -and $GB -le [double]$Memory.TotalGB)
}
function Invoke-YumApplyTarget {
    try{$v=0.0;$ok=[double]::TryParse($script:Yum.Ui.TargetBox.Text.Trim().Replace(',','.'),[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$v);if(-not $ok -or $v -le 0){Show-YumMessage -Message 'Enter a valid Available RAM target greater than 0 GB.' -Title 'YUMRAM - Invalid Target' -Buttons 'OK' -Icon 'Warning';return};$m=Get-YumInstalledRamInfo;if(-not (Test-YumGoalFitsRam -GB $v -Memory $m)){Show-YumMessage -Message 'The target must be greater than 0 and no more than installed RAM.' -Title 'YUMRAM - Invalid Target' -Buttons 'OK' -Icon 'Warning';return};$v=[math]::Round($v,1);Update-YumConfigValue -Name MemoryGoalAuto -Value $false;Update-YumConfigValue -Name MinimumAvailableGB -Value $v;Update-YumConfigValue -Name CleanupTargetAvailableGB -Value $v;$script:Yum.Ui.TargetBox.Text=$v.ToString('0.##');$script:Yum.ControllerBackoffSeconds=0.0;Update-YumTargetUi;$est=$script:Yum.ReachableEstimate;if($null -ne $est -and $v -gt ([double]$m.AvailableGB+[double]$est.ReclaimableGB+0.1)){Set-YumFooter ("Target set to {0} GB  — note: about {1:N1} GB is reachable right now on this PC; YUMRAM will keep working toward it and back off between attempts." -f $v,([double]$m.AvailableGB+[double]$est.ReclaimableGB));Show-YumToast -Kind Warn -Text ("Memory goal set to {0} GB. About {1:N1} GB is reachable right now - YUMRAM keeps working toward it." -f $v,([double]$m.AvailableGB+[double]$est.ReclaimableGB))}else{Set-YumFooter "Target updated to $v GB ";Show-YumToast -Text ("Memory goal set to {0} GB." -f $v)};Write-YumLog "Minimum Available RAM target changed to $v GB."}catch{Write-YumLogException -Context 'Target apply failed' -Exception $_.Exception}
}
function New-YumShowSignal {
    # 5.28.5: the "show your window" signal. The YUMRAM that runs as administrator made it with default permissions,
    # which a normal start (and YUMRAM.exe) cannot open - so double-clicking YUMRAM while it sat in the tray did nothing,
    # or asked for administrator again. Your own account may now signal it (nothing more: show the window).
    $name='Local\YUMRAM-V5-ShowWindow'
    try{
        $rights=[System.Security.AccessControl.EventWaitHandleRights]
        $sec=New-Object System.Security.AccessControl.EventWaitHandleSecurity
        $me=[System.Security.Principal.WindowsIdentity]::GetCurrent().User
        $sec.AddAccessRule((New-Object System.Security.AccessControl.EventWaitHandleAccessRule($me,($rights::Modify -bor $rights::Synchronize -bor $rights::ReadPermissions),[System.Security.AccessControl.AccessControlType]::Allow)))
        foreach($sid in 'S-1-5-18','S-1-5-32-544'){ $sec.AddAccessRule((New-Object System.Security.AccessControl.EventWaitHandleAccessRule((New-Object System.Security.Principal.SecurityIdentifier($sid)),$rights::FullControl,[System.Security.AccessControl.AccessControlType]::Allow))) }
        $created=$false
        return [System.Threading.EventWaitHandle]::new($false,[System.Threading.EventResetMode]::AutoReset,$name,[ref]$created,$sec)
    }catch{
        Write-YumLogException -Context 'Show signal with permissions failed; plain one used' -Exception $_.Exception
        return New-Object System.Threading.EventWaitHandle($false,[System.Threading.EventResetMode]::AutoReset,$name)
    }
}

function Send-YumShowToRunning {
    # 5.28.5: $true when a YUMRAM is already running - it is asked to show its window, and this start stops here,
    # BEFORE asking Windows for administrator (that used to come first: a prompt on every click, or nothing at all).
    $exists=$false
    try{ $m=[System.Threading.Mutex]::OpenExisting('Local\YUMRAM-V5-SingleInstance',[System.Security.AccessControl.MutexRights]::Synchronize); $m.Dispose(); $exists=$true }
    catch [System.Threading.WaitHandleCannotBeOpenedException]{ return $false }
    catch [System.UnauthorizedAccessException]{ $exists=$true }   # made by the administrator YUMRAM: it is running
    catch{ return $false }
    if(-not $exists){ return $false }
    try{
        $ev=[System.Threading.EventWaitHandle]::OpenExisting('Local\YUMRAM-V5-ShowWindow',[System.Security.AccessControl.EventWaitHandleRights]::Modify)
        try{ [void]$ev.Set() } finally { $ev.Dispose() }
        Write-YumLog 'YUMRAM is already running; asked it to show its window.'
    }catch{
        # An older YUMRAM (before 5.28.5) made the signal with permissions this start cannot use.
        Write-YumLog 'YUMRAM is already running, but its window signal could not be reached.'
        try{[System.Windows.MessageBox]::Show('YUMRAM is already running. Click its icon near the clock to open it.','YUMRAM','OK','Information')|Out-Null}catch{}
    }
    return $true
}

function Test-YumSingleInstance {try{$mutex=New-Object System.Threading.Mutex($false,'Local\YUMRAM-V5-SingleInstance');$owned=$false;try{$owned=$mutex.WaitOne(0)}catch [System.Threading.AbandonedMutexException]{$owned=$true};if(-not $owned){$mutex.Dispose();$shown=$false;try{$ev=[System.Threading.EventWaitHandle]::OpenExisting('Local\YUMRAM-V5-ShowWindow');[void]$ev.Set();$ev.Dispose();$shown=$true}catch{};if(-not $shown){[System.Windows.MessageBox]::Show('YUMRAM is already running. Look for its icon near the clock.','YUMRAM','OK','Information')|Out-Null};return $false};try{$script:Yum['ShowSignal']=New-YumShowSignal}catch{};$script:Yum.SingleInstanceMutex=$mutex;$script:Yum.SingleInstanceOwned=$true;return $true}catch{Write-YumLogException -Context 'Single instance check failed' -Exception $_.Exception;return $true}}
function Stop-YumSingleInstance {try{if($script:Yum.SingleInstanceOwned -and $script:Yum.SingleInstanceMutex){try{$script:Yum.SingleInstanceMutex.ReleaseMutex()}catch{};$script:Yum.SingleInstanceMutex.Dispose()}}catch{}finally{$script:Yum.SingleInstanceMutex=$null;$script:Yum.SingleInstanceOwned=$false}}
function Resume-YumSingleInstance {
    # 5.29.3: a restart let go of the "already running" lock, but the new copy did not start: this one takes it back.
    param([string]$Name='Local\YUMRAM-V5-SingleInstance')
    $m=New-Object System.Threading.Mutex($false,$Name)
    if($m.WaitOne(0)){ $script:Yum.SingleInstanceMutex=$m; $script:Yum.SingleInstanceOwned=$true }else{ $m.Dispose() }
}
function Write-YumWindowStepError {
    # 5.29.3 (Q-021): a step of the window's timer that failed goes to the log, the same error once an hour at most.
    param($ErrorRecord)
    try{
        $line=''; try{ $line=[string]$ErrorRecord.InvocationInfo.ScriptLineNumber }catch{}
        $key=('{0}|{1}' -f $line,[string]$ErrorRecord.Exception.Message)
        if($null -eq $script:Yum['WindowStepErrors']){ $script:Yum['WindowStepErrors']=@{} }
        $seen=$script:Yum['WindowStepErrors']
        if($seen.ContainsKey($key) -and ((Get-Date)-[datetime]$seen[$key]).TotalMinutes -lt 60){ return }
        if($seen.Count -ge 50){ $seen.Clear() }
        $seen[$key]=Get-Date
        Write-YumLogException -Context 'Window timer: a step failed, the others go on' -Exception $ErrorRecord.Exception
    }catch{}
}
function Invoke-YumWindowTick {
    # One turn of the window's regular timer: everything the window does by itself. 5.29.3 (Q-021): Windows starts the
    # timer again only after this returned normally - one error that got out stopped it for good, without a word. So no
    # error leaves this function: each step has its own catch, and what failed is logged.
    # WindowTickUtc / WindowTickBusy tell the rest of YUMRAM that the timer is alive (Test-YumWindowTimerStopped).
    param($Timer)
    $script:Yum['WindowTickUtc']=[datetime]::UtcNow; $script:Yum['WindowTickBusy']=$true; $script:Yum['WindowTicks']=[long]$script:Yum['WindowTicks']+1
    Write-YumStartStep -Who window -Step ('timer turn {0}' -f $script:Yum['WindowTicks']) -Quiet:([long]$script:Yum['WindowTicks'] -gt 1)
    $y=$script:Yum; $y['WindowStep']='start'   # for the log, when the window stands still (Write-YumWindowStandstill)
    try{
        try{$want=if($script:Yum.Window.IsVisible){[TimeSpan]::FromSeconds([double]$script:Yum.Config.UIRefreshIntervalSeconds)}else{[TimeSpan]::FromSeconds(1)};if($Timer.Interval -ne $want){$Timer.Interval=$want}}catch{ Write-YumWindowStepError $_ }
        try{ $sig=$script:Yum['ShowSignal']; if($null -ne $sig -and $sig.WaitOne(0)){ Show-YumMainWindow } }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumUiFromSnapshot'; Write-YumStartStep -Who window -Step 'YumUiFromSnapshot' -Quiet; try{ Update-YumUiFromSnapshot }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumCpuBalanceUi'; Write-YumStartStep -Who window -Step 'YumCpuBalanceUi' -Quiet; try{ Update-YumCpuBalanceUi }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumUpdateUi'; Write-YumStartStep -Who window -Step 'YumUpdateUi' -Quiet; try{ Update-YumUpdateUi }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumNoticesUi'; Write-YumStartStep -Who window -Step 'YumNoticesUi' -Quiet; try{ Update-YumNoticesUi }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumSideScanUi'; Write-YumStartStep -Who window -Step 'YumSideScanUi' -Quiet; try{ Update-YumSideScanUi }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumDiskAutoCleanIfDue'; Write-YumStartStep -Who window -Step 'YumDiskAutoCleanIfDue' -Quiet; try{ Invoke-YumDiskAutoCleanIfDue }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumOpenWifiWatch'; Write-YumStartStep -Who window -Step 'YumOpenWifiWatch' -Quiet; try{ Invoke-YumOpenWifiWatch }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumVpnConfigWatch'; Write-YumStartStep -Who window -Step 'YumVpnConfigWatch' -Quiet; try{ Invoke-YumVpnConfigWatch }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumGuardNotify'; Write-YumStartStep -Who window -Step 'YumGuardNotify' -Quiet; try{ Invoke-YumGuardNotify }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumHealthLink'; Write-YumStartStep -Who window -Step 'YumHealthLink' -Quiet; try{ Update-YumHealthLink }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumHealthReminder'; Write-YumStartStep -Who window -Step 'YumHealthReminder' -Quiet; try{ Invoke-YumHealthReminder }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumUpdatesBackground'; Write-YumStartStep -Who window -Step 'YumUpdatesBackground' -Quiet; try{ Invoke-YumUpdatesBackground }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumStartupWatch'; Write-YumStartStep -Who window -Step 'YumStartupWatch' -Quiet; try{ Invoke-YumStartupWatch }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumScanRequests'; Write-YumStartStep -Who window -Step 'YumScanRequests' -Quiet; try{ Invoke-YumScanRequests }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumCliRequests'; Write-YumStartStep -Who window -Step 'YumCliRequests' -Quiet; try{ Invoke-YumCliRequests }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumShredRequests'; Write-YumStartStep -Who window -Step 'YumShredRequests' -Quiet; try{ Invoke-YumShredRequests }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumPlayRequests'; Write-YumStartStep -Who window -Step 'YumPlayRequests' -Quiet; try{ Invoke-YumPlayRequests }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumPendingPlay'; Write-YumStartStep -Who window -Step 'YumPendingPlay' -Quiet; try{ Update-YumPendingPlay }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumDiagBanner'; Write-YumStartStep -Who window -Step 'YumDiagBanner' -Quiet; try{ Update-YumDiagBanner }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumWarpHealthWatch'; Write-YumStartStep -Who window -Step 'YumWarpHealthWatch' -Quiet; try{ Invoke-YumWarpHealthWatch }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumVpnLivenessWatch'; Write-YumStartStep -Who window -Step 'YumVpnLivenessWatch' -Quiet; try{ Invoke-YumVpnLivenessWatch }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumOldClamAvCleanup'; Write-YumStartStep -Who window -Step 'YumOldClamAvCleanup' -Quiet; try{ Invoke-YumOldClamAvCleanup }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumRansomGuardWatch'; Write-YumStartStep -Who window -Step 'YumRansomGuardWatch' -Quiet; try{ Invoke-YumRansomGuardWatch }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumSecurityLiveTick'; Write-YumStartStep -Who window -Step 'YumSecurityLiveTick' -Quiet; try{ Invoke-YumSecurityLiveTick }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumClamBackground'; Write-YumStartStep -Who window -Step 'YumClamBackground' -Quiet; try{ Invoke-YumClamBackground }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumGameWatch'; Write-YumStartStep -Who window -Step 'YumGameWatch' -Quiet; try{ Update-YumGameWatch }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumVramWatch'; Write-YumStartStep -Who window -Step 'YumVramWatch' -Quiet; try{ if([bool]$script:Yum.MonitoringActive){ Invoke-YumVramWatch } }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumAutoUpdate'; Write-YumStartStep -Who window -Step 'YumAutoUpdate' -Quiet; try{ Update-YumAutoUpdate }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumOwnExeWatch'; Write-YumStartStep -Who window -Step 'YumOwnExeWatch' -Quiet; try{ Invoke-YumOwnExeWatch }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumUnfinishedUpdateWatch'; Write-YumStartStep -Who window -Step 'YumUnfinishedUpdateWatch' -Quiet; try{ Invoke-YumUnfinishedUpdateWatch }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumIntelligenceDbPreload'; Write-YumStartStep -Who window -Step 'YumIntelligenceDbPreload' -Quiet; try{ Start-YumIntelligenceDbPreload }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumGameStandbyGuard'; Write-YumStartStep -Who window -Step 'YumGameStandbyGuard' -Quiet; try{ if([bool]$script:Yum.MonitoringActive){ Invoke-YumGameStandbyGuard } }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumProcessMetaWarmup'; Write-YumStartStep -Who window -Step 'YumProcessMetaWarmup' -Quiet; try{ Start-YumProcessMetaWarmup }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumCleanupResultUI'; Write-YumStartStep -Who window -Step 'YumCleanupResultUI' -Quiet; try{ Update-YumCleanupResultUI }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumReclaimVerification'; Write-YumStartStep -Who window -Step 'YumReclaimVerification' -Quiet; try{ [void](Update-YumReclaimVerification) }catch{ Write-YumWindowStepError $_ }
        $y['WindowStep']='YumReclaimResultUI'; Write-YumStartStep -Who window -Step 'YumReclaimResultUI' -Quiet; try{ Update-YumReclaimResultUI }catch{ Write-YumWindowStepError $_ }
    }finally{ $script:Yum['WindowTickUtc']=[datetime]::UtcNow; $script:Yum['WindowTickBusy']=$false; Write-YumStartStep -Who window -Step 'timer turn' -When after -Quiet }
}
function Set-YumToolTipLimit {
    # 5.29.3 (Q-021): why the window's timers could stand still. Current .NET versions show a tooltip for up to
    # 2,147,483,647 ms (24.8 days) and run a timer that long in the window while it is open. WPF adds that to the
    # computer's clock, the number overflows, and when any other timer is already due at that moment WPF takes the
    # 24.8 days for the next one: then no timer in the window runs until the tooltip closes - no notices, and no
    # ransomware guard when it happens in the first 20 seconds. One hour is far from the overflow, and nobody sees the
    # difference. For every window of YUMRAM, so it runs before the first one is made. Returns $true when it is set.
    param([int]$Milliseconds=3600000)
    $p=[System.Windows.Controls.ToolTipService]::ShowDurationProperty
    foreach($t in [System.Windows.FrameworkElement],[System.Windows.FrameworkContentElement]){
        if([int]$p.GetMetadata($t).DefaultValue -le $Milliseconds){ continue }   # older .NET (5 s), or set already
        $p.OverrideMetadata($t,(New-Object System.Windows.FrameworkPropertyMetadata($Milliseconds)))
    }
    return ([int]$p.GetMetadata([System.Windows.Controls.Button]).DefaultValue -le $Milliseconds)
}
function Start-YumApplicationUi {
    # 5.29.3 (Q-021): before the first window - see Set-YumToolTipLimit.
    try{ if(-not (Set-YumToolTipLimit)){ Write-YumLog 'Tooltip limit was not set.' } }catch{ Write-YumLogException -Context 'Tooltip limit was not set' -Exception $_.Exception }
    $path=Join-Path $script:Yum.Root 'UI\Xaml\MainWindow.xaml';if(-not(Test-Path -LiteralPath $path)){throw "Missing main window XAML: $path"};[xml]$xaml=Read-YumXamlText -Path $path;$reader=New-Object System.Xml.XmlNodeReader $xaml;$script:Yum.Window=[Windows.Markup.XamlReader]::Load($reader);$script:Yum.Ui=[ordered]@{};foreach($n in @('Intelligence','Diagnostics','GameInfo','GameAdvice','GameGpuFix','GameGpuBar','GameGpuText','GamePowerRestore','GamePowerBar','GamePowerText','ReclaimAdminBar','ReclaimAdminText','ReclaimAdminRestart','GamePlayOpen','GameNotOne','TelemetryStatus','QuickMonitorStatus','QuickMonitorTelemetry','ModeHelp','Mode','Status','Available','Memory','CPU','GPU','GpuVram','MiniBarButton','GpuName','CpuTemp','GpuTemp','DiskTemp','GpuRing','GpuRingTrack','GpuRingState','DiskCard','DiskRing','DiskRingTrack','DiskRingState','DiskFree','DiskBusy','DiskSpeed','DiskDetail','DiskSpaceBar','DiskSpaceText','SideScanPanel','SideScanText','SideScanBar','Game','Usage','MemoryBar','Target','TargetStatus','TargetBar','Graph','FreeRam','DeepReclaim','ReclaimCenter','ReclaimStatus','Monitor','ModeBox','TargetBox','TargetGoalHint','Apply','AutoGame','ProtectGame','AutoClean','PriorityBox','Processes','Settings','About','Footer','VersionStatus','MemoryRing','MemoryRingText','MemoryRingTrack','MemoryRingState','CpuRing','CpuRingText','CpuRingTrack','CpuRingState','CpuSpeed','CpuDetails','CpuBusiest','CpuCareStatus','Range30s','Range5m','Range1h','Range12h','GraphCaption','NavOverview','Health','HealthLink','NavHeadHome','NavHeadPerf','NavHeadStorage','NavHeadProtect','NavHeadKnow','BadgeHealth','BadgeHealthText','BadgeSecurity','BadgeSecurityText','BadgeUpdates','BadgeUpdatesText','Startup','WindowsBloat','DiskCleanup','Uninstaller','Security','Vpn','Updates','PageHost','OverviewPage','Sidebar','SidebarToggle','SideBrand','SideVersion','SideStatusPanel','SideRamText','SideRamBar','SideRamCompact','HotkeyHint','FreedToday','FreedTodayRuns','FreedTotal','FreedTotalRuns','CpuBalanceToggle','CpuBalanceText','CpuBalanceCount','CpuBalancePill','CpuCareTitle','UpdateBanner','UpdateNotes','UpdateInstall','UpdateTitle','UpdateText','IntelBanner','IntelRun','IntelLater','DiagBanner','DiagAnswer','DiagLater','ExeBanner','UnfinishedBanner','UnfinishedTitle','UnfinishedText','UnfinishedOk')){$script:Yum.Ui[$n]=$script:Yum.Window.FindName($n)};Apply-YumUiConfig;if($null -ne $script:Yum.Ui.VersionStatus){$script:Yum.Ui.VersionStatus.Text=('YUMRAM V{0}' -f [string]$script:Yum.Config.Version)};if($null -ne $script:Yum.Ui.SideVersion){$script:Yum.Ui.SideVersion.Text=('version {0} beta' -f [string]$script:Yum.Config.Version)}
    # 5.16.2: YUMRAM's own taskbar identity and window look (not PowerShell's).
    try{ Set-YumProcessIdentity; Register-YumWindowLook }catch{}
    # 5.15.9: start the background live readings now so the Overview has numbers when it first draws.
    try{ Start-YumLiveSampler }catch{}
    # 5.6: one window - the sidebar opens every tool as a page (UI\Shell.ps1).
    Initialize-YumShell
    try{ $script:Yum.Ui.SideScanPanel.Add_MouseLeftButtonUp({ try{ $k=[string]$script:Yum['SideTaskKey']; if(-not $k){$k='Intelligence'}; Open-YumPage -Key $k }catch{} }) }catch{}
    try{ Set-YumKeyboardClick -Root $script:Yum.Ui.SideScanPanel }catch{}   # 5.28.9: Tab to it, Enter or Space opens the page
    # 5.12: history graph ranges; history survives restarts as 1-minute averages.
    try{ Import-YumHistory }catch{}
    foreach($rk in @(@('Range30s','30s'),@('Range5m','5m'),@('Range1h','1h'),@('Range12h','12h'))){ try{ $btn=$script:Yum.Ui[$rk[0]]; $btn.Tag=$rk[1]; $btn.Add_Click({param($s,$e) Set-YumGraphRange -Range ([string]$s.Tag)}) }catch{} }
    try{ Set-YumGraphRange -Range '30s' }catch{}
    # 5.3.1: reclaim runs on the controller worker; the UI timer shows the result (Update-YumReclaimResultUI).
    # 5.27.5: one click - the game uses the fast graphics chip from its next start.
    $script:Yum.Ui.GameGpuFix.Add_Click({param($sender,$e) try{ $path=[string]$sender.Tag; if($path -and (Set-YumGameGpuPreference -ExePath $path)){ $script:Yum['GameGpuFixed']=$path; Hide-YumInfoBar -Bar $script:Yum.Ui.GameGpuBar; Show-YumToast -Text 'Done - the game uses the fast graphics chip from its next start.' } else { Show-YumToast -Text 'Could not change the graphics setting - use Settings › Display › Graphics.' -Kind Warn } }catch{ Write-YumLogException -Context 'Graphics preference click failed' -Exception $_.Exception } })
    $script:Yum.Ui.GameNotOne.Add_Click({param($sender,$e) try{ $t=$sender.Tag; if($null -ne $t -and (Add-YumNotGame -Name $t.Name -Key $t.Key)){ $sender.Visibility='Collapsed'; Show-YumToast -Text ('{0} no longer counts as a game. To bring it back: Settings > CPU and gaming.' -f $t.Name) } }catch{ Write-YumLogException -Context 'This is not a game failed' -Exception $_.Exception } })
    $script:Yum.Ui.GamePlayOpen.Add_Click({ try{ Show-YumGameLaunches }catch{ Write-YumLogException -Context 'Play with YUMRAM failed' -Exception $_.Exception } })
    $script:Yum.Ui.ReclaimAdminRestart.Add_Click({ try{ [void](Restart-YumAsAdministrator) }catch{ Write-YumLogException -Context 'Restart as administrator (Free RAM) failed' -Exception $_.Exception } })
    $script:Yum.Ui.GamePowerRestore.Add_Click({param($sender,$e) try{ $t=Restore-YumGamePower -Reason 'You asked' -ForSession; Hide-YumInfoBar -Bar $script:Yum.Ui.GamePowerBar; Show-YumToast -Text $t }catch{ Write-YumLogException -Context 'Power plan restore failed' -Exception $_.Exception } })
    $script:Yum.Ui.FreeRam.Add_Click({try{if(Request-YumMemoryReclaim -Mode Quick){Set-YumFooter ' Freeing RAM now… (window stays responsive)';$script:Yum.Ui.ReclaimStatus.Text='Freeing RAM… results appear in a few seconds.'}else{Set-YumFooter ' A reclaim is already running.'};Update-YumReclaimButtons}catch{Write-YumLogException -Context 'Free RAM action failed' -Exception $_.Exception;Set-YumFooter ' Free RAM didn''t start.';[void](Show-YumProblem -Heading 'Free RAM didn''t start.' -Message 'Nothing was changed.' -ErrorInfo $_ -Context 'Free RAM now' -ActionText 'Try again' -OnAction { try{ $script:Yum.Ui.FreeRam.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }catch{} })}})
    $script:Yum.Ui.DeepReclaim.Add_Click({try{if(Request-YumMemoryReclaim -Mode Deep){Set-YumFooter ' Deep reclaim running… (window stays responsive)';$script:Yum.Ui.ReclaimStatus.Text='Deep reclaim running… results appear in a few seconds.'}else{Set-YumFooter ' A reclaim is already running.'};Update-YumReclaimButtons}catch{Write-YumLogException -Context 'Deep RAM reclaim failed' -Exception $_.Exception;Set-YumFooter ' Deep reclaim didn''t start.';[void](Show-YumProblem -Heading 'Deep reclaim didn''t start.' -Message 'Nothing was changed.' -ErrorInfo $_ -Context 'Deep reclaim' -ActionText 'Try again' -OnAction { try{ $script:Yum.Ui.DeepReclaim.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }catch{} })}})
    $script:Yum.Ui.Monitor.Add_Click({if($null -eq $script:Yum.TelemetryTimer){Start-YumMonitoring}else{Stop-YumMonitoring}})
    $script:Yum.Ui.Apply.Add_Click({Invoke-YumApplyTarget})
    $script:Yum.Ui.TargetBox.Add_KeyDown({param($s,$e)if($e.Key -eq [System.Windows.Input.Key]::Enter){Invoke-YumApplyTarget;$e.Handled=$true}})
    $script:Yum.Ui.ModeBox.Add_PreviewMouseWheel({param($s,$e)if(-not $s.IsDropDownOpen){$e.Handled=$true}})
    $script:Yum.Ui.PriorityBox.Add_PreviewMouseWheel({param($s,$e)if(-not $s.IsDropDownOpen){$e.Handled=$true}})
    $script:Yum.Ui.ModeBox.Add_SelectionChanged({
        if(-not $script:Yum.SuppressUiEvents -and $script:Yum.Ui.ModeBox.SelectedItem){
            $mode = [string]$script:Yum.Ui.ModeBox.SelectedItem.Tag
            if($mode -in @('Safe','Balanced','Aggressive')){
                Update-YumConfigValue -Name Mode -Value $mode
                # 5.28.9 (G1): an automatic goal follows the mode.
                try{ if(Update-YumAutoMemoryGoal -Mode $mode){ [void](Save-YumConfig); $script:Yum.Ui.TargetBox.Text=([double]$script:Yum.Config.MinimumAvailableGB).ToString('0.##',[Globalization.CultureInfo]::InvariantCulture); Update-YumTargetUi } }catch{ Write-YumLogException -Context 'Automatic memory goal failed' -Exception $_.Exception }
                $profile = Get-YumModeProfile
                Show-YumToast -Text ('Mode set to {0}: up to {1} programs per pass.' -f $mode,[int]$profile.PassLimit)

                if($null -ne $script:Yum.Ui.ModeHelp){ $script:Yum.Ui.ModeHelp.Text=Get-YumModeHelpText -Mode $mode }

                Set-YumFooter ('Mode: {0} - checks up to {1} programs at a time.' -f $mode,$profile.PassLimit)
            }
        }
    })
    $script:Yum.Ui.PriorityBox.Add_SelectionChanged({if(-not $script:Yum.SuppressUiEvents -and $script:Yum.Ui.PriorityBox.SelectedItem){$choice=[string]$script:Yum.Ui.PriorityBox.SelectedItem.Content;if($choice -like 'High*'){$answer=[System.Windows.MessageBox]::Show($script:Yum.Window,"High priority gives the game more CPU scheduling preference. It does not increase RAM or GPU capacity, and Microsoft recommends using High with care because a CPU-bound high-priority process can consume most available CPU time.`n`nApply High priority to detected games?",'YUMRAM - Game Priority','YesNo','Warning');if($answer -ne [System.Windows.MessageBoxResult]::Yes){$script:Yum.SuppressUiEvents=$true;try{$script:Yum.Ui.PriorityBox.SelectedIndex=(Get-YumGamePriorityIndex -Stored ([string]$script:Yum.Config.GamePriority))}catch{}finally{$script:Yum.SuppressUiEvents=$false};return}}$stored=switch -Regex ($choice){'^Keep Existing'{'KeepExisting'};'^Above Normal'{'AboveNormal'};'^High'{'High'};default{'Normal'}};Update-YumConfigValue -Name GamePriority -Value $stored}})
    $script:Yum.Ui.AutoGame.Add_Click({if(-not $script:Yum.SuppressUiEvents){Update-YumConfigValue -Name AutoDetectGames -Value ([bool]$script:Yum.Ui.AutoGame.IsChecked)}})
    $script:Yum.Ui.ProtectGame.Add_Click({if(-not $script:Yum.SuppressUiEvents){Update-YumConfigValue -Name ProtectGame -Value ([bool]$script:Yum.Ui.ProtectGame.IsChecked)}})
    # 5.27.3: first-run offer to run Intelligence (one click; never started without asking - it researches online).
    try{
        $script:Yum.Ui.IntelRun.Add_Click({ try{ Start-YumFirstIntelligenceScan }catch{ Write-YumLogException -Context 'First Intelligence scan failed' -Exception $_.Exception } })
        $script:Yum.Ui.IntelLater.Add_Click({ try{ Update-YumConfigValue -Name IntelligenceIntroDone -Value $true }catch{}; $script:Yum.Ui.IntelBanner.Visibility='Collapsed' })
        $script:Yum.Ui.IntelBanner.Visibility=$(if(Test-YumIntelligenceIntroDue){'Visible'}else{'Collapsed'})
    }catch{ Write-YumLogException -Context 'Intelligence banner failed' -Exception $_.Exception }
    # 5.28.4 (#10): after a session that ended unclearly, one small question (never a pop-up); answered on the Diagnostics page.
    try{
        $script:Yum.Ui.DiagAnswer.Add_Click({ try{ $script:Yum['DiagOpenIncident']=[string]$script:Yum['DiagAsk']; $script:Yum['DiagAsk']=''; $script:Yum.Ui.DiagBanner.Visibility='Collapsed'; Open-YumPage -Key 'Diagnostics' }catch{ Write-YumLogException -Context 'Diagnostics banner' -Exception $_.Exception } })
        $script:Yum.Ui.DiagLater.Add_Click({ $script:Yum['DiagAsk']=''; $script:Yum.Ui.DiagBanner.Visibility='Collapsed' })
    }catch{ Write-YumLogException -Context 'Diagnostics banner failed' -Exception $_.Exception }
    try{ $script:Yum.Ui.UnfinishedOk.Add_Click({ Show-YumOverviewBox -Name 'UnfinishedBanner' -On $false }) }catch{ Write-YumLogException -Context 'Unfinished update box failed' -Exception $_.Exception }   # 5.29.3 (D-065)
    # 5.28.5: a damaged config.json is kept aside and the user is told once (Initialize-YumConfig).
    if([string]$script:Yum['ConfigResetNotice']){ $script:Yum.Window.Add_ContentRendered({ try{ if([string]$script:Yum['ConfigResetNotice']){ Show-YumToast -Kind Warn -Seconds 12 -Text ([string]$script:Yum['ConfigResetNotice']); $script:Yum['ConfigResetNotice']='' } }catch{} }) }
    # 5.28.5: started without administrator because Windows' question was declined (Start-YumElevated).
    elseif([string]$script:Yum['ElevationNotice']){ $script:Yum.Window.Add_ContentRendered({ try{ if([string]$script:Yum['ElevationNotice']){ Show-YumToast -Kind Warn -Seconds 10 -Text ([string]$script:Yum['ElevationNotice']); $script:Yum['ElevationNotice']='' } }catch{} }) }
    $script:Yum.Ui.UpdateInstall.Add_Click({Invoke-YumInstallUpdate})
    if($null -ne $script:Yum.Ui['MiniBarButton']){ $script:Yum.Ui.MiniBarButton.Add_Click({ Show-YumMiniBar }) }
    if($null -ne $script:Yum.Ui['HealthLink']){ $script:Yum.Ui.HealthLink.Add_Click({ try{ Open-YumPage -Key 'Health' }catch{} }); try{ Update-YumHealthLink }catch{} }
    $script:Yum.Ui.UpdateNotes.Add_Click({try{$i=$script:Yum['UpdateInfo'];if($i -and $i.PageUrl -match '^https://github\.com/'){Start-Process ([string]$i.PageUrl)}}catch{}})
    $script:Yum.Ui.CpuBalanceToggle.Add_Click({if(-not $script:Yum.SuppressUiEvents){Update-YumConfigValue -Name CpuBalanceEnabled -Value ([bool]$script:Yum.Ui.CpuBalanceToggle.IsChecked);Update-YumCpuBalanceUi -Force;Set-YumFooter $(if([bool]$script:Yum.Ui.CpuBalanceToggle.IsChecked){'CPU balance on '}else{'CPU balance off - anything YUMRAM held back is put back now.'})}})
    $script:Yum.Ui.AutoClean.Add_Click({if(-not $script:Yum.SuppressUiEvents){Update-YumConfigValue -Name AutoCleanOnGameStart -Value ([bool]$script:Yum.Ui.AutoClean.IsChecked)}})
    $script:Yum.Window.Add_SizeChanged({Update-YumGraph})
    # 5.4: the main window runs with Show() + a DispatcherFrame instead of ShowDialog(), because hiding a
    # ShowDialog window (minimize to tray) ends the dialog and would quit YUMRAM.
    $script:Yum.MainFrame=New-Object System.Windows.Threading.DispatcherFrame
    $script:Yum.Window.Add_Closed({try{Save-YumHistory}catch{};try{Stop-YumFreeSpaceWipeOnExit}catch{};try{if($null -ne $script:Yum.PageFrame){$script:Yum.PageFrame.Continue=$false}}catch{};try{if($null -ne $script:Yum.Hotkey){$script:Yum.Hotkey.Dispose();$script:Yum.Hotkey=$null}}catch{};try{Remove-YumTray}catch{};try{Close-YumMiniBar}catch{};try{Stop-YumVramSampler}catch{};try{Stop-YumLiveSampler}catch{};try{Stop-YumDiagRecorder -Reason 'exit'}catch{};$script:Yum.StopRequested=$true;try{Stop-YumGameWatch -ForGood}catch{};Stop-YumMonitoring;try{Stop-YumRansomGuard}catch{};try{Stop-YumControllerWorker}catch{};try{[void](Restore-YumGamePower -Reason 'YUMRAM closed')}catch{};try{[void](Restore-YumGameCpuProfiles -Reason 'YUMRAM closed')}catch{};try{Close-YumGameSessionState}catch{};try{[YumForegroundHook]::Stop()}catch{};try{Stop-YumCpuBalanceWorker}catch{};try{if($null -ne $script:Yum.UiTimer){$script:Yum.UiTimer.Stop()}}catch{};Restart-YumOptionalServices;Write-YumLog 'YUMRAM closed.';Stop-YumSingleInstance;try{$script:Yum.MainFrame.Continue=$false}catch{}})
    # 5.15.2: X keeps YUMRAM running in the background; Windows signing out / shutting down still quits cleanly.
    # 5.28.8: a real close (close-to-background off) asks first while a program is still paused; the tray's Exit asked already.
    $script:Yum.Window.Add_Closing({ param($s,$e) try{ if(Test-YumCloseToBackground){ $e.Cancel=$true; Invoke-YumCloseToBackground } elseif(-not [bool]$script:Yum['ExitRequested'] -and -not ((Confirm-YumExitWithPausedPrograms) -and (Confirm-YumExitWhileWiping) -and (Confirm-YumExitWithoutExe))){ $e.Cancel=$true } }catch{} })
    try{
        $script:Yum.Window.Add_SourceInitialized({
            try{ Set-YumWindowLook -Window $script:Yum.Window -Main }catch{}   # 5.16.2: icon, taskbar identity, dark title bar
            try{ $src=[System.Windows.Interop.HwndSource]::FromHwnd((New-Object System.Windows.Interop.WindowInteropHelper($script:Yum.Window)).Handle)
                 $src.AddHook([System.Windows.Interop.HwndSourceHook]{ param($h,$msg,$wp,$lp,[ref]$handled) if($msg -eq 0x11 -or $msg -eq 0x16){ $script:Yum['ExitRequested']=$true }; if($msg -eq 0x16 -and $wp -ne [IntPtr]::Zero){ try{ if(-not [bool]$script:Yum['SessionEndLogged']){ $script:Yum['SessionEndLogged']=$true; Write-YumLog 'Exit requested: Windows is signing out or shutting down.' } }catch{}; try{ Stop-YumDiagSession -Reason 'Windows signing out or shutting down' }catch{} }; [IntPtr]::Zero }) }catch{}
        })
    }catch{}
    $script:Yum.Window.Add_StateChanged({
        try{
            if($script:Yum.Window.WindowState -eq [System.Windows.WindowState]::Minimized){
                if(Test-YumMiniBarPreferred){ Show-YumMiniBar }   # 5.15.2: floating mini bar instead of disappearing
                elseif($null -ne $script:Yum.TrayIcon -and [bool]$script:Yum.Config['MinimizeToTray']){ Hide-YumToTray }
            }
        }catch{}
    })
    if([bool]$script:Yum.Config['ShowTrayIcon']){ try{ Initialize-YumTray }catch{ Write-YumLogException -Context 'Tray icon failed; continuing without it' -Exception $_.Exception } }
    $timer=New-Object System.Windows.Threading.DispatcherTimer;$timer.Interval=[TimeSpan]::FromSeconds([double]$script:Yum.Config.UIRefreshIntervalSeconds);$timer.Add_Tick({param($tm,$te) try{ Invoke-YumWindowTick -Timer $tm }catch{ Write-YumWindowStepError $_ } });$script:Yum['WindowTickUtc']=[datetime]::UtcNow;$script:Yum.UiTimer=$timer;$timer.Start()
    try{$initialMemory=Get-YumMemoryTelemetry;if($null -ne $initialMemory){Update-YumSnapshot -Changes @{Memory=$initialMemory;CPU=0.0;GPU3D=0.0;ForegroundProcessId=0;Game=[pscustomobject]@{ProcessId=0;ProcessName=$null;Detected=$false}} -CoreTelemetry}}catch{Write-YumLogException -Context 'Initial memory telemetry failed' -Exception $_.Exception}
    # 5.10: the first snapshot does not bump the version counter; ask for one full draw (paused start showed '--').
    $script:Yum.UiNeedsFullRefresh=$true
    Update-YumUiFromSnapshot
    # The controller worker lives for the whole session so queued requests (safe optimization,
    # auto-clean on game start) are processed; automatic maintenance still waits for monitoring.
    # 5.28.8: how responsive the window is, logged every 5 minutes when it lagged (Core\Diagnostics.ps1).
    try{ $script:Yum['UiLagTimer']=Start-YumUiLagProbe }catch{}
    try{[void](Restore-YumRunningGame)}catch{}; try{[void](Request-YumWaitingGamesAtStart)}catch{}   # 5.29.3 (Q-014): a game that was running when YUMRAM or the PC closed
    try{Start-YumControllerWorker}catch{Write-YumLogException -Context 'Controller worker start failed' -Exception $_.Exception}
    # 5.8: CPU balance runs on its own worker (independent of memory monitoring, like ProBalance).
    try{Start-YumCpuBalanceWorker}catch{Write-YumLogException -Context 'CPU balance worker start failed' -Exception $_.Exception}
    # 5.28.4 (#10): Diagnostics recorder - its own background reader, local only; examines an unclean previous session.
    try{Start-YumDiagRecorder}catch{Write-YumLogException -Context 'Diagnostics recorder start failed' -Exception $_.Exception}
    try{ if(-not [YumForegroundHook]::Start()){Write-YumLog 'Foreground hook unavailable; CPU care checks app switches every second.'} }catch{}
    if([bool]$script:Yum.Config.StartMonitoringAutomatically){Start-YumMonitoring}
    $script:Yum.Window.Show()
    # 5.15.3: after an automatic update YUMRAM comes back the way it was - hidden in the tray (or the mini bar) if it was hidden.
    try{ if([bool]$script:Yum.Config['StartHiddenOnce']){ Update-YumConfigValue -Name StartHiddenOnce -Value $false; if(Test-YumMiniBarPreferred){ Show-YumMiniBar } elseif($null -ne $script:Yum.TrayIcon){ $script:Yum.TrayHintShown=$true; Hide-YumToTray } } }catch{}
    try{ $script:Yum.Window.Add_PreviewMouseDown({ $script:Yum['LastUserInput']=Get-Date }); $script:Yum.Window.Add_PreviewKeyDown({ $script:Yum['LastUserInput']=Get-Date }) }catch{}
    Write-YumStartStep -Who window -Step 'hotkey'   # 5.29.3 (D-190): logging only
    try{ Register-YumGlobalHotkey }catch{}
    Write-YumStartStep -Who window -Step 'freed figures'   # 5.29.3 (D-190): logging only
    try{ Update-YumFreedStatsUi }catch{}
    # 5.10: once-a-day GitHub release check in the background (Settings > General to turn off).
    Write-YumStartStep -Who window -Step 'update check start'   # 5.29.3 (D-190): logging only
    try{ Start-YumUpdateCheck }catch{ Write-YumLogException -Context 'Update check start failed' -Exception $_.Exception }
    Write-YumStartStep -Who window -Step 'wipe check'   # 5.29.3 (D-190): logging only
    try{ $wl=Clear-YumFreeSpaceWipeAtStart; if($wl){ $wt=('A free-space wipe on {0}: was cut off. YUMRAM freed the space it had filled; run it again if you still want it.' -f $wl); Write-YumLog $wt; Show-YumToast -Text $wt -Kind 'Warn' -Seconds 8 } }catch{ Write-YumLogException -Context 'Wipe leftover' -Exception $_.Exception }   # 5.29.3 (Q-080)
    Write-YumStartStep -Who window -Step 'shared results start'   # 5.29.3 (D-190): logging only
    try{ Start-YumCommunityFetch }catch{}   # 5.15: shared game results (weekly, public file, sends nothing about you)
    try{ [void]$script:Yum.Window.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Background,[Action]{ Write-YumStartStep -Who window -Step 'message loop first turn' -When after }) }catch{}
    Write-YumStartStep -Who window -Step 'message loop'
    [System.Windows.Threading.Dispatcher]::PushFrame($script:Yum.MainFrame)   # returns when the window closes
}
function Update-YumReclaimButtons {
    try{
        $busy=Test-YumReclaimBusy
        $script:Yum.Ui.FreeRam.IsEnabled=-not $busy
        $script:Yum.Ui.DeepReclaim.IsEnabled=-not $busy
    }catch{}
}
function Update-YumReclaimResultUI {
    # Shows the result of a reclaim the controller worker finished (and later verification updates).
    try{
        Update-YumReclaimButtons
        $v=[int]$script:Yum.ReclaimResultVersion
        if($v -eq [int]$script:Yum.LastUiReclaimResultVersion){return}
        $script:Yum.LastUiReclaimResultVersion=$v
        $r=$script:Yum.LastReclaim
        if($null -eq $r -or $null -eq $r.PSObject.Properties['Summary']){return}
        $text=[string]$r.Summary
        # 5.6: count the measured Available gain once per reclaim (verification updates reuse the version counter).
        try{$key=if($r.PSObject.Properties['Timestamp']){([datetime]$r.Timestamp).Ticks.ToString()}else{$text};if($key -ne [string]$script:Yum.LastStatReclaimKey -and $r.PSObject.Properties['AvailableGainGB']){$script:Yum.LastStatReclaimKey=$key;Add-YumFreedStat -GainGB ([double]$r.AvailableGainGB) -Source 'Reclaim'; try{ Invoke-YumSupportNote -GainGB ([double]$r.AvailableGainGB) }catch{}}}catch{}
        # 5.11: Available often keeps rising for a few seconds after the result; show the highest gain and
        # count the extra in the "RAM freed" card once.
        try{
            if($r.PSObject.Properties['PeakGainGB'] -and [double]$r.PeakGainGB -gt ([double]$r.AvailableGainGB+0.15)){
                $text+=(' It kept rising to +{0:N2} GB after {1} s as Windows finished.' -f [double]$r.PeakGainGB,[int]$r.PeakGainAtSeconds)
                $peakKey=([string]$script:Yum.LastStatReclaimKey)+'|peak'
                if([string]$script:Yum['LastStatPeakKey'] -ne $peakKey -or [double]$script:Yum['LastStatPeakGB'] -lt [double]$r.PeakGainGB){
                    $already=if([string]$script:Yum['LastStatPeakKey'] -eq $peakKey){[double]$script:Yum['LastStatPeakGB']}else{[double]$r.AvailableGainGB}
                    $extra=[double]$r.PeakGainGB-$already
                    if($extra -gt 0.01){Add-YumFreedStat -GainGB $extra -Source 'Reclaim (kept rising)' -SameReclaim}
                    $script:Yum['LastStatPeakKey']=$peakKey;$script:Yum['LastStatPeakGB']=[double]$r.PeakGainGB
                }
            }
        }catch{}
        if($r.PSObject.Properties['RetainedGainGB'] -and $null -ne $r.RetainedGainGB){$text+=(' Retained after 30s: +{0:N2} GB.' -f [double]$r.RetainedGainGB)}
        # 5.28.8: steps skipped for lack of administrator rights are said on their own line, with the fix.
        try{ if($r.PSObject.Properties['AdminSkipped'] -and [bool]$r.AdminSkipped){ Set-YumInfoBar -Bar $script:Yum.Ui.ReclaimAdminBar -Kind Look -Bold 'Windows'' cache and memory lists were skipped' -Text '- YUMRAM needs to run as administrator for those.' -ButtonText 'Restart as administrator' } else { Hide-YumInfoBar -Bar $script:Yum.Ui.ReclaimAdminBar } }catch{}
        $script:Yum.Ui.ReclaimStatus.Text=$text
        $script:Yum.Ui.ReclaimStatus.ToolTip=$text
        Set-YumFooter (' '+$text)
        # A reclaim started from the tray reports back there while the window is hidden.
        if([bool]$script:Yum.TrayReclaimPending -and -not (Test-YumReclaimBusy)){
            $script:Yum.TrayReclaimPending=$false
            if(-not $script:Yum.Window.IsVisible){
                $gain=if($r.PSObject.Properties['AvailableGainGB']){[double]$r.AvailableGainGB}else{0.0}
                Show-YumTrayNotice -Title 'YUMRAM freed RAM' -Text ('Available RAM +{0:N2} GB. {1}' -f $gain,[string]$r.Summary)
            }
        }
    }catch{Write-YumLogException -Context 'Reclaim result UI failed' -Exception $_.Exception}
}
function Format-YumMemoryAmount {
    # 5.28.8 (group 7, part 4): a memory size as people know it - "300 MB" under 1 GB, "1.8 GB" from 1 GB.
    param([double]$GB)
    if([double]::IsNaN($GB) -or $GB -lt 0){ $GB=0 }
    if($GB -lt 1){ return ('{0:N0} MB' -f ($GB*1024)) }
    return ('{0:N1} GB' -f $GB)
}
function Format-YumCleanupSummary {
    # 5.28.8 (group 7, part 4): the automatic-care result in plain words ("Freed 1.8 GB · 300 MB still to free"). The
    # engine's own words (working set, shortfall, stall reasons) are only logged.
    param($Result)
    $r=$Result; if($null -eq $r){ return '' }
    $gain=0.0; try{ $gain=[double]$r.AvailableImprovementGB }catch{}
    $left=0.0; try{ $left=[double]$r.TargetShortfallGB }catch{}
    try{ if($r.PSObject.Properties['StopReason'] -and [string]$r.StopReason){ Write-YumLog ('Automatic care: {0}' -f [string]$r.StopReason) } }catch{}
    if([bool]$r.Skipped){ return 'Automatic care: nothing to do right now.' }
    if(-not [bool]$r.Success){ return 'Automatic care couldn''t free memory this time. It tries again by itself.' }
    if([bool]$r.TargetReached){ return ('Automatic care: goal reached - {0} free{1}.' -f (Format-YumMemoryAmount ([double]$r.AfterAvailableGB)),$(if($gain -gt 0.005){' (freed {0})' -f (Format-YumMemoryAmount $gain)}else{''})) }
    $parts=@(); if($gain -gt 0.005){ $parts+=('Freed {0}' -f (Format-YumMemoryAmount $gain)) } else { $parts+='Nothing more could be freed right now' }
    if($left -gt 0.005){ $parts+=('{0} still to free' -f (Format-YumMemoryAmount $left)) }
    return ('Automatic care: ' + ($parts -join ' · ') + '.')
}
function Get-YumModeHelpText {
    # 5.28.8 (group 7, part 4): what each Free RAM mode does, in plain words (was "candidates" and "passes").
    param([string]$Mode)
    switch($Mode){
        'Safe'       { 'Safe: only programs rated low-risk, a few at a time. No program is asked to close.' }
        'Aggressive' { 'Aggressive: more programs at once, until your goal is reached.' }
        default      { 'Balanced (recommended): programs in small steps until your goal is reached.' }
    }
}
function Update-YumCleanupResultUI {
    $v=0;$r=$null;[System.Threading.Monitor]::Enter($script:Yum.CacheLock);try{$v=$script:Yum.CleanupResultVersion;$r=$script:Yum.CleanupResult}finally{[System.Threading.Monitor]::Exit($script:Yum.CacheLock)}
    if($v -le $script:Yum.LastUiCleanupResultVersion -or $null -eq $r){return};$script:Yum.LastUiCleanupResultVersion=$v
    try{if($r.Success -and $r.PSObject.Properties['AvailableImprovementGB']){Add-YumFreedStat -GainGB ([double]$r.AvailableImprovementGB) -Source 'Automatic'}}catch{}
    Set-YumFooter (' '+(Format-YumCleanupSummary -Result $r))   # 5.28.8 (group 7, part 4): plain words; TargetShortfallGB / StopReason are logged
}
function Start-YumRamApplication {
    Write-YumLog 'Startup phase: initializing configuration.'
    Initialize-YumConfig
    Write-YumLog 'Startup phase: configuration initialized.'

    try {
        $researchPath = Join-Path $script:Yum.Root 'Core\Research.ps1'
        if(Test-Path -LiteralPath $researchPath){
            . $researchPath
            Write-YumLog 'Startup phase: intelligence research module loaded.'
        }
        else {
            Write-YumLog 'Startup phase: research module not present; continuing without online research.'
        }
    }
    catch {
        Write-YumLogException -Context 'Startup research module load failed' -Exception $_.Exception
    }

    Write-YumLog 'Startup phase: already running?'
    if(Send-YumShowToRunning){ return }

    # 5.28.9: Settings > Apps shows this version - written here by both the first instance and the administrator one.
    try{ [void](Sync-YumAppsEntryVersion) }catch{}

    Write-YumLog 'Startup phase: elevation check.'

    if(-not (Start-YumElevated)){
        Write-YumLog 'Startup phase: elevation relaunch requested; exiting unelevated instance.'
        return
    }

    Write-YumLog 'Startup phase: single-instance check.'
    if(-not (Test-YumSingleInstance)){
        return
    }
    # 5.28.9: right-click entries made by older versions get the current name ("Scan with YUMRAM", not "... (ClamAV)").
    try{ [void](Repair-YumRightClickNames) }catch{}

    # 5.28.4 (GitHub #24): services stopped by a YUMRAM that did not close normally are started again here - in the
    # instance that keeps running, after the administrator relaunch - so the record is never used up by the short-lived
    # first (not elevated) instance. What cannot be started yet stays in the journal for the next start.
    Write-YumLog 'Startup phase: restoring interrupted state.'
    Restore-YumInterruptedServiceStops
    Write-YumLog 'Startup phase: interrupted state restored.'

    Write-YumLog ("YUMRAM {0} starting." -f $script:Yum.Config.Version)
    Write-YumLog 'Startup phase: loading main UI.'
    Start-YumApplicationUi
}

function Test-YumIntelligenceIntroDue {
    # True until the first Intelligence scan or "Not now". Someone who already has Intelligence data never sees it.
    if([bool]$script:Yum.Config['IntelligenceIntroDone']){ return $false }
    try{ $db=[string]$script:Yum.IntelligenceDbFile; if($db -and [IO.File]::Exists($db) -and (New-Object IO.FileInfo $db).Length -gt 512){ return $false } }catch{}
    return $true
}

function Start-YumFirstIntelligenceScan {
    # Opens Intelligence and presses its Run scan button once the page is ready.
    try{ Update-YumConfigValue -Name IntelligenceIntroDone -Value $true }catch{}
    $script:Yum.Ui.IntelBanner.Visibility='Collapsed'
    Open-YumPage -Key 'Intelligence'
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(300); $t.Tag=@{Tries=0}
    $t.Add_Tick({ param($s,$e)
        $s.Tag.Tries++; if($s.Tag.Tries -gt 40){ $s.Stop(); return }
        try{
            $p=$script:Yum.Pages['Intelligence']; if($null -eq $p -or $null -eq $p.Window){ return }
            $b=$p.Window.FindName('Refresh'); if($null -eq $b -or $null -eq $b.Tag -or -not $b.IsEnabled){ return }
            $s.Stop()
            if(-not ([bool]$b.Tag.Busy -or [bool]$b.Tag.ResearchBusy)){ $b.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
        }catch{ $s.Stop() }
    })
    $t.Start()
}
