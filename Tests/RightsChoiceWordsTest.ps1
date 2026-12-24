#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (D-095): under "Start without asking" the first sentence says what the choice costs, set up or not. "Ask each
# time" is the start value, and no text in the program recommends the other choice. Nothing is set up or changed here.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

$price='This saves you one question at each start, and it protects your PC less than "Ask each time": Windows no longer asks before YUMRAM gets administrator rights.'
$realE=${function:Test-YumIsElevated}; $realC=${function:Test-YumElevatedTaskCurrent}
try{
    # 1. with the choice selected: set up; not set up with the rights; not set up without them
    foreach($case in @(@{Set=$true;Admin=$true;Has='Set up: YUMRAM starts as administrator without asking.'},@{Set=$true;Admin=$false;Has='Set up: YUMRAM starts as administrator without asking.'},@{Set=$false;Admin=$true;Has='Press Apply to set it up'},@{Set=$false;Admin=$false;Has='Press Restart as administrator'})){
        $script:rcSet=[bool]$case.Set; $script:rcAdmin=[bool]$case.Admin
        Set-Item function:script:Test-YumElevatedTaskCurrent -Value { $script:rcSet }; Set-Item function:script:Test-YumIsElevated -Value { $script:rcAdmin }
        $h=Get-YumElevationHint -Mode 'NoPrompt'
        Assert-That ($h.StartsWith($price+' ')) ('Under "Start without asking" the first sentence says what it costs (set up: {0}, rights: {1}). Got: {2}' -f $case.Set,$case.Admin,$h)
        Assert-That ($h.Contains($case.Has)) ('The rest of the line is still there (set up: {0}, rights: {1}).' -f $case.Set,$case.Admin)
        Assert-That (([regex]::Matches($h,[regex]::Escape($price))).Count -eq 1) 'The sentence is there once.'
        # 2. the two other choices don't carry it
        foreach($m in 'Ask','Never'){ $o=Get-YumElevationHint -Mode $m; Assert-That (-not $o.Contains('protects your PC less') -and -not $o.Contains('saves you one question')) ('"{0}" does not carry the sentence. Got: {1}' -f $m,$o) }
    }
}finally{ Set-Item function:script:Test-YumIsElevated -Value $realE; Set-Item function:script:Test-YumElevatedTaskCurrent -Value $realC }

# 3. "Ask each time" is the start value: nothing saved, or something unreadable saved
$saved=$null; $had=$script:Yum.Config.Contains('ElevationMode'); if($had){ $saved=$script:Yum.Config['ElevationMode'] }
try{
    if($had){ $script:Yum.Config.Remove('ElevationMode') }
    Assert-That ((Get-YumElevationMode) -eq 'Ask') 'With nothing saved the choice is "Ask each time".'
    $script:Yum.Config['ElevationMode']='something else'
    Assert-That ((Get-YumElevationMode) -eq 'Ask') 'With something unreadable saved the choice is "Ask each time".'
}finally{ if($had){ $script:Yum.Config['ElevationMode']=$saved }else{ try{ $script:Yum.Config.Remove('ElevationMode') }catch{} } }
$settings=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Settings.xaml'))
Assert-That ($settings -match '(?s)x:Name="ElevationMode".{0,400}?Tag="Ask".{0,400}?Tag="NoPrompt"') 'In Settings "Ask each time" stands first.'

# 4. no text in the program recommends the choice
$main=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1'))
Assert-That ($main.Contains("if(`$declined){'YUMRAM is running without administrator rights, so a few deep-cleaning steps are skipped.'}else{")) 'After a No the message says only that YUMRAM runs without the rights.'
$recommends='can stop Windows asking|stop Windows from asking|to stop the question|so Windows stops asking|tired of the question|recommend(ed|s)? "?Start without asking'
foreach($f in @(Get-ChildItem -LiteralPath (Join-Path $repoRoot 'Core'),(Join-Path $repoRoot 'UI'),(Join-Path $repoRoot 'App') -Recurse -File | Where-Object { $_.Extension -in '.ps1','.xaml','.cs' })){
    $t=[IO.File]::ReadAllText($f.FullName)
    Assert-That ($t -notmatch $recommends) ('No text recommends "Start without asking": {0}' -f $f.Name)
}

Write-Host 'RightsChoiceWordsTest: PASS'
