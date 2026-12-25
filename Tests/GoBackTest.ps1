#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-151, D-051): "Go back to version ..." says what the older version does, and what it advises works there too.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('yum-goback-'+[guid]::NewGuid().ToString('N').Substring(0,8)); [void][IO.Directory]::CreateDirectory($tmp)
$savedDir=$script:Yum.ConfigDirectory; $savedFile=$script:Yum.ConfigFile
try{
    # 1. The question, word for word (WORDS-GO-BACK-QA-v2).
    $says='YUMRAM {0} can delete some of your own files when it cleans up. Switch off "Automatic weekly clean" before you go back, and don''t press "Clean selected" there. It also has other problems that are fixed in the version you have now.'
    $rest='YUMRAM closes and opens again as version {0} in a few seconds. Your settings and data stay as they are. The newer version is then only installed when you press Install and restart.'
    foreach($v in '5.29.0','5.29.2','5.28.9','5.28.9-r11','5.9.1'){ Assert-That ((Get-YumRollbackQuestion -Version $v) -ceq ((@('Go back to YUMRAM {0}?',$says,$rest) -join "`n`n") -f $v)) ('{0}: {1}' -f $v,(Get-YumRollbackQuestion -Version $v)) }
    foreach($v in '5.29.3','5.29.3-r1','5.29.4','5.30.0'){ Assert-That ((Get-YumRollbackQuestion -Version $v) -ceq ((@('Go back to YUMRAM {0}?',$rest) -join "`n`n") -f $v)) ('{0} is fixed: {1}' -f $v,(Get-YumRollbackQuestion -Version $v)) }
    $page=[IO.File]::ReadAllText((Join-Path $repo 'UI\Dialogs.ps1'))
    Assert-That ($page.Contains('MessageBox]::Show($script:Yum.Window,(Get-YumRollbackQuestion -Version $v),')) 'The page asks with these words.'

    # 2. The switch and the button have these names, and the switch is kept where every version reads it.
    $x=[IO.File]::ReadAllText((Join-Path $repo 'UI\Xaml\DiskCleanup.xaml'))
    Assert-That ($x -match 'Text="Automatic weekly clean"[^>]*/><CheckBox x:Name="AutoClean"' -and $x -match 'x:Name="CleanSelected"[^>]*Content="Clean selected"') 'The names on the Disk cleanup page.'
    $script:Yum.ConfigDirectory=$tmp; $script:Yum.ConfigFile=Join-Path $tmp 'config.json'
    foreach($on in $true,$false){
        Update-YumConfigValue -Name DiskAutoClean -Value $on
        $saved=[IO.File]::ReadAllText($script:Yum.ConfigFile) | ConvertFrom-Json
        Assert-That ($saved.DiskAutoClean -is [bool] -and $saved.DiskAutoClean -eq $on) ('Saved at once: {0}' -f $on)
    }
    Assert-That (-not (Test-YumDiskAutoCleanDue)) 'Off: no weekly clean.'
}finally{ $script:Yum.ConfigDirectory=$savedDir; $script:Yum.ConfigFile=$savedFile; Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'GoBackTest passed: the question says what the older version does, and the weekly clean stays off.'
