#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.9 (CEO, 2026-12-13): no text a person sees calls YUMRAM's own program lookup "AI". It names the service
# instead: Pollinations, "a free automated text service", and an answer from it "can be wrong".
# Allowed on purpose: the internal cache tag Source='AI' (users never see it; renaming it would drop the "can be wrong"
# line from answers saved earlier), code comments, and the names of Windows / Edge / Chrome / Brave features in
# Core\WindowsBloat.ps1, kept as their makers call them so people can find them.
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$checks=0; function Pass { $script:checks++ }

# 1. Every text the XAML shows (comments removed): Text, Content, ToolTip, Header, Title, the screen-reader name.
$bad=@()
foreach($f in Get-ChildItem -LiteralPath (Join-Path $repoRoot 'UI\Xaml') -Filter *.xaml -File){
    $x=[regex]::Replace([IO.File]::ReadAllText($f.FullName),'(?s)<!--.*?-->','')
    $bad+=@([regex]::Matches($x,'\b(Text|Content|ToolTip|Header|Title|AutomationProperties\.Name)="([^"]*)"') | Where-Object { $_.Groups[2].Value -cmatch '\bAI\b' } | ForEach-Object { '{0}: {1}' -f $f.Name,$_.Value })
}
Assert-That ($bad.Count -eq 0) ('The window texts say "AI": {0}' -f ($bad -join '; ')); Pass

# 2. Every string in the program's code (comments are not strings), except the cache tag and the feature names.
$bad=@()
foreach($f in @(Get-ChildItem -LiteralPath (Join-Path $repoRoot 'App'),(Join-Path $repoRoot 'Core'),(Join-Path $repoRoot 'UI') -Filter *.ps1 -Recurse)){
    if($f.Name -eq 'WindowsBloat.ps1'){ continue }
    $tokens=$null;$errors=$null
    $ast=[System.Management.Automation.Language.Parser]::ParseFile($f.FullName,[ref]$tokens,[ref]$errors)
    foreach($n in $ast.FindAll({param($a) $a -is [System.Management.Automation.Language.StringConstantExpressionAst] -or $a -is [System.Management.Automation.Language.ExpandableStringExpressionAst]},$true)){
        $v=[string]$n.Value
        if($v -cmatch '\bAI\b' -and $v -cne 'AI'){ $bad+=('{0}:{1}: {2}' -f $f.FullName.Substring($repoRoot.Length+1),$n.Extent.StartLineNumber,$v) }
    }
}
Assert-That ($bad.Count -eq 0) ('Program texts say "AI": {0}' -f ($bad -join '; ')); Pass

# 3. The words that replace it, where a person reads them.
$un=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\UninstallerPage.ps1'))
Assert-That ($un.Contains("This answer was written automatically by Pollinations, a free online text service, and can be wrong.")) 'Under an online answer: who wrote it, and that it can be wrong.'; Pass
foreach($rel in 'UI\Xaml\Uninstaller.xaml','UI\Xaml\Settings.xaml'){
    Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot $rel)).Contains('Pollinations.ai (a free automated text service)')) ('{0} names Pollinations as a free automated text service.' -f $rel); Pass
}
$core=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Uninstaller.ps1'))
Assert-That ($core.Contains("'Pollinations answers one question every 45 seconds - try again in {0} s.'") -and $core.Contains("'Pollinations lookup unavailable: {0}'")) 'The busy message and the log line name Pollinations.'; Pass

# 4. One name for the switch everywhere: "Look up unknown programs online".
foreach($f in Get-ChildItem -LiteralPath (Join-Path $repoRoot 'UI\Xaml') -Filter *.xaml -File){
    Assert-That (-not ([IO.File]::ReadAllText($f.FullName)).Contains('unknown ones online')) ('{0} still says "Look up unknown ones online".' -f $f.Name); Pass
}
Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Intelligence.xaml')).Contains('Content="Look up unknown programs online"')) 'What''s on my PC: the button has the switch''s name.'; Pass

# 5. The README says the same as the app and the privacy page.
$rd=[IO.File]::ReadAllText((Join-Path $repoRoot 'README.md'))
Assert-That ($rd -cnotmatch '\bAI\b') 'The README does not call the lookup "AI".'; Pass
Assert-That ($rd.Contains('An answer from Pollinations can be wrong.') -and $rd.Contains('"Search the web" opens a Bing search in your browser.')) 'The README names Pollinations, says it can be wrong, and says what Search the web does.'; Pass

Write-Output ('LookupWordingTest passed ({0} checks).' -f $checks)
