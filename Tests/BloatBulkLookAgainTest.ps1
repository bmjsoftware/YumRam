#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-058): "Remove several at once" looks at each app again at the click. An app that saved something after the
# page was loaded, or that can't be looked at any more, leaves the offer and its row says why. Nothing is removed here:
# the app folders are made in TEMP and the files in them are still there afterwards.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

$root=Join-Path $env:TEMP ('yum-bloatbulk-'+[guid]::NewGuid().ToString('N').Substring(0,8))
$fams=@{Money='Microsoft.BingFinance_8wekyb3d8bbwe';Skype='Microsoft.SkypeApp_kzf8qxf38zg5c';People='Microsoft.People_8wekyb3d8bbwe'}
foreach($f in $fams.Values){ [void][IO.Directory]::CreateDirectory((Join-Path $root "$f\LocalState")) }
try{
    $reader={ param($pfn) Get-YumBloatAppData -PackageFamilyName $pfn -Root $root }
    $pk=@(foreach($k in 'Money','Skype','People'){ $n=($fams[$k] -replace '_.*$',''); [pscustomobject]@{Name=$n;PackageFullName=($n+'_1.0.0.0_x64__x');PackageFamilyName=$fams[$k];Version='1.0.0.0';Publisher='CN=Microsoft';IsFramework=$false;NonRemovable=$false} })

    # 1. the page is loaded: nothing saved anywhere, all three are offered together
    $rows=@(ConvertTo-YumBloatAppRows -Packages $pk -DataReader $reader)
    Assert-That (@($rows | Where-Object { $_.Suggest -eq 'Remove' }).Count -eq 3) ('At load all three are offered. Got: {0}' -f (($rows | ForEach-Object { $_.Name+'='+$_.Suggest }) -join ', '))

    # 2. after that, one app saves something - the person's own file
    $mine=Join-Path $root ($fams.Skype+'\LocalState\chat-history.db'); [IO.File]::WriteAllText($mine,'my own chats')
    $before=(Get-FileHash -LiteralPath $mine -Algorithm SHA256).Hash

    # 3. the click, without Reload: that app leaves the offer, the others stay
    $pick=Select-YumBloatBulkApps -Apps $rows -DataReader $reader
    Assert-That (@($pick.Apps).Count -eq 2 -and @($pick.Apps | Where-Object { $_.PackageFamilyName -eq $fams.Skype }).Count -eq 0) ('The app that saved something is no longer offered. Offered: {0}' -f ((@($pick.Apps) | ForEach-Object { $_.Name }) -join ', '))
    Assert-That (@($pick.Left).Count -eq 1 -and $pick.Left[0].App.PackageFamilyName -eq $fams.Skype) 'It is named as left out.'
    $row=@($rows | Where-Object { $_.PackageFamilyName -eq $fams.Skype })[0]
    Assert-That ($row.Suggest -ceq 'Your call' -and ([string]$row.Why).EndsWith('It has saved something on this PC, so look inside it before you remove it.')) ('Its row says why: {0} / {1}' -f $row.Suggest,$row.Why)
    Assert-That ((Get-YumBloatLeftText -Left $pick.Left) -ceq 'Skype: It has saved something on this PC, so look inside it before you remove it.') ('The line shown: {0}' -f (Get-YumBloatLeftText -Left $pick.Left))
    Assert-That ((Get-YumBloatLeftText -Left @()) -ceq '') 'Nothing left out: no line.'

    # 4. a second click offers the same two, and says the sentence only once in the row
    $pick2=Select-YumBloatBulkApps -Apps $rows -DataReader $reader
    Assert-That (@($pick2.Apps).Count -eq 2 -and @($pick2.Left).Count -eq 0) 'A second click: the same two, nothing new left out.'
    Assert-That (([regex]::Matches([string]$row.Why,'It has saved something')).Count -eq 1) 'The row says it once.'

    # 5. no answer: an app whose folder can't be looked at leaves the offer too, with the other sentence
    $noAnswer={ param($pfn) if($pfn -eq $fams.Money){ throw 'no answer' }; Get-YumBloatAppData -PackageFamilyName $pfn -Root $root }
    $pick3=Select-YumBloatBulkApps -Apps $rows -DataReader $noAnswer
    $money=@($rows | Where-Object { $_.PackageFamilyName -eq $fams.Money })[0]
    Assert-That (@($pick3.Apps).Count -eq 1 -and $money.Suggest -ceq 'Your call' -and ([string]$money.Why).EndsWith('YUMRAM couldn''t check whether it has saved something, so look inside it before you remove it.')) ('Not readable at the click: left out, and the row says so. {0}' -f $money.Why)
    $unread={ param($pfn) [pscustomobject]@{Files=0;Bytes=[long]0;Unread=$true} }
    $pick4=Select-YumBloatBulkApps -Apps $rows -DataReader $unread
    Assert-That (@($pick4.Apps).Count -eq 0 -and @($pick4.Left).Count -eq 1) 'Only partly readable: nothing is offered together.'
    Assert-That (@((Select-YumBloatBulkApps -Apps @() -DataReader $reader).Apps).Count -eq 0) 'An empty list gives an empty offer.'

    # 6. the person's file is untouched, and the page uses this at the click
    Assert-That ([IO.File]::Exists($mine) -and (Get-FileHash -LiteralPath $mine -Algorithm SHA256).Hash -eq $before) 'The saved file is still there, unchanged.'
    $page=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\WindowsBloatPage.ps1'))
    Assert-That ($page.Contains('$pick=Select-YumBloatBulkApps -Apps @($st.Apps); $sel=@($pick.Apps); $leftText=Get-YumBloatLeftText -Left @($pick.Left)')) 'The button looks again before it asks.'
    Assert-That ($page -notmatch '\$sel=@\(\$st\.Apps \| Where-Object \{ \$_\.Suggest -eq ''Remove'' \}\)') 'It no longer works on the list as loaded.'
    Assert-That ($page.Contains('if($leftText){ $st.Ui.Details.Text=$leftText; try{ $st.Ui.Apps.Items.Refresh() }catch{}')) 'What was left out is shown.'
}finally{ try{ [IO.Directory]::Delete($root,$true) }catch{} }
Write-Host 'BloatBulkLookAgainTest: PASS'
