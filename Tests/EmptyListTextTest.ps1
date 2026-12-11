# 5.28.4 (page audit): every page's empty list says what fills it and what empty means there, in its own words
# (UI\Shell.ps1 $script:YumEmptyListText), instead of one shared note.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
$files=@{Health='Health';Security='Security';DiskCleanup='DiskCleanup';ReclaimCenter='MemoryReclaim';Startup='Startup';Processes='TopProcesses';Uninstaller='Uninstaller';Updates='Updates';Vpn='Vpn';WindowsBloat='WindowsBloat';Intelligence='Intelligence'}
function Get-EmptyTitle($lv){ $bg=$lv.Background; if($bg -isnot [System.Windows.Media.VisualBrush]){ return '' }; return [string]$bg.Visual.Children[0].Text }
$checked=0
foreach($key in @($script:YumEmptyListText.Keys)){
    Assert-That $files.ContainsKey($key) "Page key $key has a XAML file in the test."
    [xml]$x=Read-YumXamlText -Path (Join-Path $repoRoot ('UI\Xaml\{0}.xaml' -f $files[$key]))
    $w=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $x))
    $before=@{}
    foreach($name in @($script:YumEmptyListText[$key].Keys)){ $lv=$w.FindName($name); Assert-That ($lv -is [System.Windows.Controls.ListView]) "$key has a list named $name."; $before[$name]=Get-EmptyTitle $lv }
    Set-YumPageEmptyListTexts -Key $key -Window $w
    foreach($name in @($script:YumEmptyListText[$key].Keys)){
        $lv=$w.FindName($name); $want=$script:YumEmptyListText[$key][$name]
        Assert-That ($before[$name] -eq 'Nothing to show right now') "$key/$name shows the shared note before (it uses Style CardList): '$($before[$name])'."
        Assert-That ((Get-EmptyTitle $lv) -eq $want[0]) "$key/$name shows its own title when empty: '$(Get-EmptyTitle $lv)'."
        Assert-That ($want[1].Length -ge 60 -and $want[1].Length -le 220 -and $want[0].Length -le 30) "$key/$name wording is a short title and one or two sentences."
        [void]$lv.Items.Add('row'); Assert-That (-not ($lv.Background -is [System.Windows.Media.VisualBrush])) "$key/$name drops the note once it has rows."
        $checked++
    }
    # Buttons named in the wording exist on that page.
    $xt=[IO.File]::ReadAllText((Join-Path $repoRoot ('UI\Xaml\{0}.xaml' -f $files[$key])))
    foreach($want in @($script:YumEmptyListText[$key].Values)){
        foreach($m in [regex]::Matches($want[1],'Press ([A-Z][A-Za-z]+(?: [A-Za-z]+){0,3})')){ $w4=@($m.Groups[1].Value -split ' '); $hit=@(1..$w4.Count | Where-Object { $xt -match ('(Content|Text)="[^"]*'+[regex]::Escape(($w4[0..($_-1)] -join ' '))+'"') }); Assert-That ($hit.Count -gt 0) "$key names a button '$($m.Groups[1].Value)' that is on the page." }
        if($want[1] -match 'search box'){ Assert-That ($xt -match 'x:Name="Search"') "$key mentions a search box it has." }
    }
    $w.Close()
}
Assert-That ($checked -ge 12) "All lists covered ($checked)."   # 5.28.4: 12 - the Uninstaller's leftovers list became its own window
"EmptyListTextTest passed ($checked lists)."
