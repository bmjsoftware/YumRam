#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (line 255): at its start YUMRAM asks Windows for administrator rights once. A YUMRAM that was started that way and
# still has none opens without them and says so, instead of asking again without an end. Nothing is started here: the
# start, Windows' answer and the task are stand-ins.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

$script:soStarts=New-Object Collections.Generic.List[string]; $script:soLog=New-Object Collections.Generic.List[string]
$script:soAnswer='started'; $script:soTask=$null; $script:soTaskStarts=0; $script:soTaskWorks=$true; $script:soCopy=$false
function Test-YumAdministrator { return $false }
function Write-YumLog { param([string]$Message,[string]$Level='INFO') $script:soLog.Add($Message) }
function Write-YumLogException { param([string]$Context,$Exception) $script:soLog.Add($Context) }
function Get-YumElevatedTask { return $script:soTask }
function Start-YumViaElevatedTask { $script:soTaskStarts++; return $script:soTaskWorks }
function Test-YumRunningProtected { return $script:soCopy }
function Start-Process { param($FilePath,$Verb,$WindowStyle,$ArgumentList,$WorkingDirectory,[switch]$PassThru,$ErrorAction)
    $script:soStarts.Add(('{0}|{1}|{2}' -f $FilePath,$Verb,$ArgumentList))
    if($script:soAnswer -eq 'no'){ throw (New-Object System.ComponentModel.Win32Exception 1223) }
    return [pscustomobject]@{Id=4242}
}
function Reset-Case([string]$Mode,[bool]$Asked){ $script:soStarts.Clear(); $script:soLog.Clear(); $script:soTaskStarts=0; $script:Yum.Config['ElevationMode']=$Mode; $script:Yum['AskedForRights']=$Asked; $script:Yum['ElevationNotice']='' }
$notice='Windows did not start YUMRAM as administrator, so it runs without it and a few deep-cleaning steps are skipped.'
$savedMode=$null; $hadMode=$script:Yum.Config.Contains('ElevationMode'); if($hadMode){ $savedMode=$script:Yum.Config['ElevationMode'] }
try{
    # 1. the first YUMRAM: it asks Windows once, hands the word to the new start, and closes
    Reset-Case 'Ask' $false; $script:soAnswer='started'
    $go=Start-YumElevated
    Assert-That (-not $go) 'The YUMRAM that asked closes after Windows started the new one.'
    Assert-That ($script:soStarts.Count -eq 1 -and $script:soStarts[0] -match '\|RunAs\|') 'It asked Windows once.'
    Assert-That ($script:soStarts[0] -match '-File ".*App\\YUMRAM\.ps1" -AskedForRights$') ('The new start gets the word after the start file. Got: {0}' -f $script:soStarts[0])

    # 2. the second YUMRAM, started that way and still without the rights: it opens and says so, and asks nothing
    Reset-Case 'Ask' $true
    Assert-That (Test-YumAskedForRights) 'The word from the command line is known for this start.'
    $go=Start-YumElevated
    Assert-That ($go) 'A YUMRAM that was asked for and has no rights goes on and opens.'
    Assert-That ($script:soStarts.Count -eq 0 -and $script:soTaskStarts -eq 0) 'It does not ask Windows again and starts nothing.'
    Assert-That ([string]$script:Yum['ElevationNotice'] -eq $notice) ('It says that Windows gave no rights. Got: {0}' -f $script:Yum['ElevationNotice'])
    Assert-That (@($script:soLog | Where-Object { $_ -match 'Starting without administrator: Windows was asked once' }).Count -eq 1) 'The log says why it did not ask again.'

    # 3. the start after that carries no word: it asks as usual (nothing was saved)
    Reset-Case 'Ask' $false
    Assert-That (-not (Test-YumAskedForRights)) 'A start without the word does not count as asked for.'
    $go=Start-YumElevated
    Assert-That (-not $go -and $script:soStarts.Count -eq 1) 'The next start asks Windows as usual.'
    Assert-That (-not $script:Yum.Config.Contains('AskedForRights')) 'Nothing about it is in the settings.'

    # 4. a No to Windows: as before, YUMRAM opens without the rights, and the next start asks again
    Reset-Case 'Ask' $false; $script:soAnswer='no'
    $go=Start-YumElevated
    Assert-That ($go -and $script:soStarts.Count -eq 1) 'After a No this YUMRAM opens itself.'
    Assert-That ([string]$script:Yum['ElevationNotice'] -eq 'YUMRAM is running without administrator rights, so a few deep-cleaning steps are skipped.') 'After a No the message is the one for a No.'
    Reset-Case 'Ask' $false; $script:soAnswer='started'
    $go=Start-YumElevated
    Assert-That (-not $go -and $script:soStarts.Count -eq 1) 'After a No, the next start asks again.'

    # 5. "Start without asking": from the person's folder the task is started, as before
    Reset-Case 'NoPrompt' $false; $script:soTask=[pscustomobject]@{TaskName='YUMRAM'}; $script:soCopy=$false; $script:soTaskWorks=$true
    $go=Start-YumElevated
    Assert-That (-not $go -and $script:soTaskStarts -eq 1 -and $script:soStarts.Count -eq 0) 'From the person''s folder the task is started and this YUMRAM closes.'
    # ... but the copy the task started, still without the rights, does not start the task again: it opens and says so
    Reset-Case 'NoPrompt' $false; $script:soCopy=$true
    $go=Start-YumElevated
    Assert-That ($go -and $script:soTaskStarts -eq 0 -and $script:soStarts.Count -eq 0) 'The copy the task started without rights opens; it starts neither the task nor Windows'' question again.'
    Assert-That ([string]$script:Yum['ElevationNotice'] -eq $notice) 'It says the same sentence.'
    Assert-That (@($script:soLog | Where-Object { $_ -match 'Starting without administrator: the YUMRAM task started YUMRAM without administrator rights' }).Count -eq 1) 'The log says that the task gave no rights.'

    # 6. "Never": no question, no message, as before
    Reset-Case 'Never' $true; $script:soTask=$null; $script:soCopy=$false
    $go=Start-YumElevated
    Assert-That ($go -and $script:soStarts.Count -eq 0 -and -not [string]$script:Yum['ElevationNotice']) 'With "Never" YUMRAM opens without a question and without the message.'
}finally{ if($hadMode){ $script:Yum.Config['ElevationMode']=$savedMode }else{ try{ $script:Yum.Config.Remove('ElevationMode') }catch{} }; $script:Yum['AskedForRights']=$false; $script:Yum['ElevationNotice']='' }

# 7. where the word comes from and who hands it on
$start=[IO.File]::ReadAllText((Join-Path $repoRoot 'App\YUMRAM.ps1')); $tray=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Tray.ps1')); $main=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1'))
Assert-That ($start.Contains("`$script:Yum['AskedForRights']=[bool](@(`$args) -contains '-AskedForRights')")) 'The start file reads the word from its own command line, for this start only.'
Assert-That ($tray -match 'Restart-YumAsAdministrator' -and $tray.Contains('-WindowStyle Hidden -File "{0}" -AskedForRights'' -f $scriptPath)')) '"Restart as administrator" hands the word on too, so the new YUMRAM opens and says so if Windows gave no rights.'
Assert-That ($main -match 'function Test-YumAskedForRights' -and $main -notmatch 'Update-YumConfigValue -Name AskedForRights' -and $start -notmatch '(?i)Set-Content[^\r\n]*Asked|\$env:[A-Za-z_]*ASKED') 'The word is kept in no file, no setting and no variable that another program inherits.'

Write-Host 'StartAsksOnceTest: PASS'
