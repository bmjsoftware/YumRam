# 5.28.8 (Design A4): YUMRAM respects Windows' "Animation effects" switch (Settings > Accessibility > Visual effects).
# The progress sweep stands still and says "Working..." when it is off, and follows the switch while YUMRAM runs; the
# toast appears and goes without fading. A fake switch stands in for the Windows one so both ways are checked here.
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase

$themeX=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Theme.xaml'))
$real='{Binding Path=(SystemParameters.ClientAreaAnimation)}'
Assert-That ($themeX.Contains($real)) 'The sweep follows the Windows animation setting.'
# In a template's triggers a binding's Self is the control; TemplatedParent would be nothing and the sweep never starts.
Assert-That ($themeX -notmatch '<Condition Binding="\{Binding [^}]*RelativeSource=\{RelativeSource TemplatedParent\}\}"') 'Template trigger bindings use Self, not TemplatedParent.'

$fake=$themeX.Replace($real,'{Binding IsEnabled, RelativeSource={RelativeSource Self}}')   # IsEnabled plays the Windows switch
$w=New-Object Windows.Window; $w.Resources.MergedDictionaries.Add([Windows.Markup.XamlReader]::Parse($fake))
$w.Left=-20000; $w.Top=-20000; $w.Width=300; $w.Height=60; $w.ShowInTaskbar=$false; $w.ShowActivated=$false; $w.WindowStyle='None'
$sp=New-Object Windows.Controls.StackPanel; $w.Content=$sp
$pb=New-Object Windows.Controls.ProgressBar; $pb.IsEnabled=$false; [void]$sp.Children.Add($pb)
$own=New-Object Windows.Controls.ProgressBar; $own.IsIndeterminate=$true; $own.ToolTip='Scanning drive C:'; [void]$sp.Children.Add($own)
function Wait-YumTestUi{ $f=New-Object Windows.Threading.DispatcherFrame; $tm=New-Object Windows.Threading.DispatcherTimer; $tm.Interval=[TimeSpan]::FromMilliseconds(250); $tm.Add_Tick({ $this.Stop(); $f.Continue=$false }.GetNewClosure()); $tm.Start(); [Windows.Threading.Dispatcher]::PushFrame($f) }
function Get-YumTestSweep{ $r=$pb.Template.FindName('Indeterminate',$pb); @(1..3 | ForEach-Object { Wait-YumTestUi; [math]::Round($r.Fill.RelativeTransform.X,2) }) }
try{
    $w.Show(); Wait-YumTestUi; $pb.IsIndeterminate=$true
    $x=Get-YumTestSweep
    Assert-That (@($x | Select-Object -Unique).Count -eq 1 -and $x[0] -eq -0.35) ('Animations off: the band stands still at the left ({0}).' -f ($x -join ' '))
    Assert-That ($pb.Template.FindName('Indeterminate',$pb).Visibility -eq 'Visible') 'Animations off: the still band is shown.'
    Assert-That ([string]$pb.ToolTip -eq 'Working...' -and [Windows.Automation.AutomationProperties]::GetHelpText($pb) -eq 'Working...') 'The bar says "Working..." on hover and to screen readers.'
    Assert-That ([string]$own.ToolTip -eq 'Scanning drive C:') 'A page''s own tooltip on a bar is kept.'
    $pb.IsEnabled=$true; $x=Get-YumTestSweep
    Assert-That (@($x | Select-Object -Unique).Count -eq 3) ('Animations on: the band sweeps ({0}).' -f ($x -join ' '))
    $pb.IsEnabled=$false; $x=Get-YumTestSweep
    Assert-That (@($x | Select-Object -Unique).Count -eq 1 -and $x[0] -eq -0.35) ('Switched off while working: the band stops ({0}).' -f ($x -join ' '))
    $pb.IsIndeterminate=$false; Wait-YumTestUi
    Assert-That ($pb.Template.FindName('Indeterminate',$pb).Visibility -eq 'Collapsed' -and -not [string]$pb.ToolTip) 'A normal bar has no band and no "Working..." tooltip.'
}finally{ try{ $w.Close() }catch{} }

# The toast: no fade when Windows animations are off (read on every toast).
$mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1'))
$toast=[regex]::Match($mw,'(?s)function Show-YumToast \{.*?\n\}').Value
Assert-That ($toast -match '\[System\.Windows\.SystemParameters\]::ClientAreaAnimation' -and $toast -match 'DiscreteDoubleKeyFrame' -and $toast -match 'LinearDoubleKeyFrame') 'Show-YumToast fades only when Windows animations are on.'
foreach($kf in 'System.Windows.Media.Animation.DiscreteDoubleKeyFrame','System.Windows.Media.Animation.LinearDoubleKeyFrame'){
    $k=New-Object -TypeName $kf -ArgumentList ([double]1.0),([System.Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::FromSeconds(0.15)))
    Assert-That ($k.Value -eq 1.0 -and $k.KeyTime.TimeSpan.TotalSeconds -eq 0.15) ('{0} builds the way Show-YumToast makes it.' -f $kf)
}
Write-Host 'ReducedMotionTest passed.'
