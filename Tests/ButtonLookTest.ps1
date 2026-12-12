# 5.28.7: the Overview's "Mini bar" and "Health 80 · 4 to look at ›" (and ~110 other secondary buttons on every page)
# used GhostButton: see-through, no border, grey text - they looked like loose words, not buttons. GhostButton is now
# a filled box with a border and semi-bold text (Fluent 2's default "secondary" button; Nielsen Norman Group found
# buttons without a visible box take longer to find). QuietButton keeps the see-through look, only for the small
# pickers where the chosen one is shown bold (graph range, sort by RAM / CPU).
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
function Get-StyleBlock([string]$Text,[string]$Key){
    $m=[regex]::Match($Text,'<Style x:Key="'+$Key+'"[\s\S]*?</Style>')
    Assert-That $m.Success "Theme.xaml has a $Key style"
    return $m.Value
}
$theme=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Theme.xaml'))
$ghost=Get-StyleBlock $theme 'GhostButton'
Assert-That ($ghost -notmatch 'Value="Transparent"') 'GhostButton has a visible fill and border (not see-through)'
Assert-That ($ghost -notmatch 'TextMuted') 'GhostButton text is full colour, not grey'
Assert-That ($ghost -match 'FontWeight" Value="SemiBold"') 'GhostButton text is semi-bold'
$quiet=Get-StyleBlock $theme 'QuietButton'
Assert-That ($quiet -match 'Value="Transparent"') 'QuietButton stays see-through for pickers'

# QuietButton only on the pickers.
$allowed=@('Range30s','Range5m','Range1h','Range12h','SortRam','SortCpu')
foreach($f in Get-ChildItem -LiteralPath (Join-Path $repoRoot 'UI\Xaml') -Filter *.xaml){
    if($f.Name -eq 'Theme.xaml'){ continue }
    $t=[IO.File]::ReadAllText($f.FullName)
    foreach($m in [regex]::Matches($t,'<Button x:Name="(\w+)"[^>]*Style="\{StaticResource QuietButton\}"')){
        Assert-That ($allowed -contains $m.Groups[1].Value) ('{0}: {1} uses QuietButton - only the graph range and sort pickers may' -f $f.Name,$m.Groups[1].Value)
    }
}

# The Overview header buttons are boxed and centred with the title, not text hanging at the bottom.
$main=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\MainWindow.xaml'))
foreach($n in 'HealthLink','MiniBarButton'){
    $m=[regex]::Match($main,'<Button x:Name="'+$n+'"[^>]*')
    Assert-That $m.Success "MainWindow has $n"
    Assert-That ($m.Value -match 'StaticResource GhostButton') "$n is a boxed button"
    Assert-That ($m.Value -match 'VerticalAlignment="Center"') "$n is centred in the header"
}
$hp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\HealthPage.ps1'))
Assert-That ($hp -notmatch "'Warning'\}else\{'TextMuted'\}") 'the Health button is not greyed out when all is well'

# Every GhostButton still parses with every theme is covered by ThemeTest; here: the style loads and has a border.
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
$rd=[Windows.Markup.XamlReader]::Parse($theme)
$s=$rd['GhostButton']
Assert-That ($null -ne $s) 'GhostButton loads'
$b=New-Object Windows.Controls.Button; $b.Resources.MergedDictionaries.Add($rd); $b.Style=$s
Assert-That ($b.BorderThickness.Left -ge 1) 'GhostButton has a border'
$bg=$b.Background
Assert-That ($bg -is [Windows.Media.SolidColorBrush] -and $bg.Color.A -gt 0 -and $bg.Color -ne [Windows.Media.Colors]::Transparent) 'GhostButton has a fill'
'ButtonLookTest passed.'
