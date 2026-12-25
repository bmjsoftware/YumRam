#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-038): "Look up unknown programs online" may have been turned on by Reset. After the update it goes off once and
# YUMRAM asks: nothing is looked up before the answer, and the question says what is sent and to whom.
# Settings live in a temp folder; the question window is a stand-in.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path $env:TEMP ('yumram-ask-'+[guid]::NewGuid().ToString('N')); [void][IO.Directory]::CreateDirectory((Join-Path $tmp 'Config'))
try{
    [IO.File]::Copy((Join-Path $repo 'Config\default-config.json'),(Join-Path $tmp 'Config\default-config.json')); [IO.File]::Copy((Join-Path $repo 'VERSION'),(Join-Path $tmp 'VERSION'))
    . (Join-Path $repo 'App\Bootstrap.ps1'); . (Join-Path $repo 'Core\Research.ps1'); . (Join-Path $repo 'UI\CommunityDialog.ps1'); $script:Root=$tmp; $file=Join-Path $tmp 'config.json'
    # A PC as 5.29.2 left it: the switch on or off, asked or not.
    function Start-With([hashtable]$Set){
        $c=[IO.File]::ReadAllText((Join-Path $repo 'Config\default-config.json')) | ConvertFrom-Json
        $c | Add-Member -NotePropertyName OnlineLookupsOptIn5288 -NotePropertyValue $true -Force; foreach($k in $Set.Keys){ $c | Add-Member -NotePropertyName $k -NotePropertyValue $Set[$k] -Force }
        [IO.File]::WriteAllText($file,($c | ConvertTo-Json -Depth 8)); Initialize-YumConfig; $script:Yum.Config.Logging=$false; $script:Yum.ConfigDirectory=$tmp; $script:Yum.ConfigFile=$file
    }
    $script:Calm=$true; $script:Say=$false; $script:Seen=@()
    function Test-YumShareNoticeMoment { $script:Calm }
    function Show-YumConfirmOption { param($Title,$Heading,$Message,$OkText,$CancelText,[switch]$DefaultCancel,[switch]$Warning) $script:Seen+=[pscustomobject]@{Text=$Heading+$Message;Ok=$OkText;No=$CancelText;SafeDefault=[bool]$DefaultCancel;During=[bool]$script:Yum.Config['EnableOnlineResearch']}; [pscustomobject]@{Ok=$script:Say;Checked=$false} }

    foreach($answer in $true,$false){
        Start-With @{EnableOnlineResearch=$true}; $script:Seen=@(); $script:Say=$answer
        Assert-That (-not [bool]$script:Yum.Config['EnableOnlineResearch'] -and $script:Yum.Config.Contains('OnlineLookupsAsk')) 'It was on: off until there is an answer.'
        Assert-That ([bool](Get-YumOnlineResearch -Name 'x' -Publisher 'y' -Product 'z').Disabled) 'Nothing is looked up before the answer.'
        $script:Calm=$false; Assert-That (-not (Request-YumOnlineLookupsAnswer) -and -not $script:Seen.Count) 'Window hidden or a game running: not asked now.'
        Initialize-YumConfig; Assert-That (-not [bool]$script:Yum.Config['EnableOnlineResearch'] -and $script:Yum.Config.Contains('OnlineLookupsAsk')) 'Still waiting after a restart.'
        $script:Calm=$true; Assert-That ((Request-YumOnlineLookupsAnswer) -and $script:Seen.Count -eq 1 -and -not $script:Seen[0].During -and $script:Seen[0].SafeDefault) 'Asked once; off while the question is open; Enter alone says no.'
        Assert-That ([bool]$script:Yum.Config['EnableOnlineResearch'] -eq $answer) ('Answer {0} is kept.' -f $answer)
        Initialize-YumConfig; Assert-That ([bool]$script:Yum.Config['EnableOnlineResearch'] -eq $answer -and -not (Request-YumOnlineLookupsAnswer) -and $script:Seen.Count -eq 1) 'After a restart: the same answer, never asked again.'
    }
    $q=$script:Seen[0].Text
    foreach($w in 'Reset in Settings','program, publisher and product name to Bing \(Microsoft\)','up to 4 of the most trustworthy result pages','see a visit from YUMRAM','name and publisher to Pollinations\.ai','Wikipedia','No files, no ID and no account','nothing is looked up until you answer','Settings > Privacy and data'){ Assert-That ($q -match $w) ('The question says: {0}' -f $w) }
    # The same facts as next to the switch in Settings.
    $x=[IO.File]::ReadAllText((Join-Path $repo 'UI\Xaml\Settings.xaml')); foreach($w in 'Bing (Microsoft)','up to 4 of the most trustworthy result pages','Pollinations.ai (a free automated text service)','Wikipedia'){ Assert-That ($x.Contains($w) -and (Get-YumOnlineLookupsQuestion).Contains($w)) ('Settings and the question say the same: {0}' -f $w) }

    Start-With @{EnableOnlineResearch=$false}; $script:Seen=@(); Assert-That (-not (Request-YumOnlineLookupsAnswer) -and -not $script:Seen.Count) 'It was off: nobody is asked.'
    Start-With @{EnableOnlineResearch=$true}; Update-YumConfigValue -Name EnableOnlineResearch -Value $true
    Assert-That (-not (Request-YumOnlineLookupsAnswer) -and -not $script:Seen.Count -and [bool]$script:Yum.Config['EnableOnlineResearch'] -and -not $script:Yum.Config.Contains('OnlineLookupsAsk')) 'Turned on in Settings meanwhile: that is the answer.'
    # A new install: the tick in setup is a choice.
    [IO.File]::Delete($file); [IO.File]::WriteAllText((Join-Path $tmp 'install-choices.json'),'{"EnableOnlineResearch":true,"UpdateCheckEnabled":true}'); Initialize-YumConfig
    Assert-That ([bool]$script:Yum.Config['EnableOnlineResearch'] -and -not $script:Yum.Config.Contains('OnlineLookupsAsk')) 'New install, ticked in setup: on, not asked.'
    $c=@{EnableOnlineResearch=$true}; Set-YumOnlineLookupsCheck -Config $c -Existing $true; $c['EnableOnlineResearch']=$true; Set-YumOnlineLookupsCheck -Config $c -Existing $true; Assert-That ([bool]$c['EnableOnlineResearch']) 'Only once.'
    $mw=[IO.File]::ReadAllText((Join-Path $repo 'UI\MainWindow.ps1')); Assert-That ($mw.IndexOf('if(Request-YumOnlineLookupsAnswer){ return }') -gt $mw.IndexOf('function Update-YumNoticesUi')) 'The window asks it.'
    $d=[IO.File]::ReadAllText((Join-Path $repo 'UI\Dialogs.ps1')); Assert-That ($d -match 'if\(\$DefaultCancel\)\{(\s*#[^\n]*\n)*\s*\$ok\.IsDefault=\$false; \$no=\$w\.FindName\(''Cancel''\); \$no\.IsDefault=\$true') 'Enter presses "Leave it off".'
}finally{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'OnlineLookupsAskTest passed: online lookups that were on stay off until the person answers.'
