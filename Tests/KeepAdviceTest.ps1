#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-140). In 5.29.0 "Look this item up again" turned "Keep" into "Turn off is fine" for parts of Windows, also for the
# Windows firewall (mpssvc) and Microsoft Defender (WinDefend), and saved it. This test stays in the test set:
#  1. no look-up, normal or from scratch, takes "Keep" from what the scan protects;
#  2. the page itself, with a list as 5.29.0 saved it: it checks by itself, puts the wrong answers right, says so once, keeps
#     what the person chose, and the button changes nothing about the firewall and Defender;
#  3. (Q-141, D-047) no service of Windows says "Turn off is fine", after an ordinary look-up or one from scratch: the firewall,
#     Defender, Windows Update, DNS and printing by name, and every other one that runs here. There are no exceptions;
#  4. (Q-143, D-047) a start-up entry says "Keep" only when the file it starts is Windows' own, whatever words are in it, and a
#     Store app from Microsoft that Windows lets people remove says "Your call". The entries and apps are made up.
# No window is shown. It reads this PC and changes nothing; every file it writes is in TEMP or in this copy of YUMRAM.
# Together that takes too long for one test, so there are three: this one looks up in the ordinary way and does the pieces and the made-up
# entries, KeepAdviceScratchTest.ps1 looks up from scratch, and KeepAdvicePageTest.ps1 does the page. The other two call this file.
param([switch]$Page,[switch]$Scratch)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'App\Bootstrap.ps1'); Initialize-YumConfig
. (Join-Path $root 'Core\Research.ps1')
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
$script:Yum.Config.Logging=$false; $script:Yum.Config['EnableOnlineResearch']=$false
Set-Item function:script:Save-YumConfig -Value { }     # no setting is saved
Set-Item function:script:Enter-YumPage -Value { $true } # the page is built, but not shown
$script:Logged=New-Object System.Collections.Generic.List[string]
Set-Item function:script:Write-YumLog -Value { param([string]$Message) $script:Logged.Add($Message) }
Set-Item function:script:Write-YumLogException -Value { param($Context,$Exception) $script:Logged.Add('ERROR '+$Context+': '+$Exception) }
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
$label={ param($Record) [string](Get-YumRecordAdvice -Record $Record).Label }
$copy={ param($Record) $Record | ConvertTo-Json -Depth 6 | ConvertFrom-Json }
# A look-up rests 1/8 s after every item, so that the PC stays quick. Here that would be most of the test's time, so it is left out;
# the rest of the look-up is the real one. The page further down has its own pace again.
$clock=[Diagnostics.Stopwatch]::StartNew(); $took=New-Object System.Collections.Generic.List[string]
Set-Item function:script:Start-Sleep -Value { param([int]$Milliseconds,[int]$Seconds) if($Seconds -gt 0 -or $Milliseconds -gt 125){ Microsoft.PowerShell.Utility\Start-Sleep -Milliseconds ($Seconds*1000+$Milliseconds) } }

# What the scan itself says, on this PC.
$scan=Invoke-YumNewSystemScan -MaxItems 500 -SkipParentMap
$keeps=@($scan.Records | Where-Object { [bool]$_.ScanKeep })
Assert-That (@($scan.Records | Where-Object { $null -eq $_.PSObject.Properties['ScanKeep'] }).Count -eq 0) 'Every record says whether the scan protects it.'
Assert-That ($keeps.Count -ge 20) ('The scan protects parts of Windows: {0}' -f $keeps.Count)
$parts=[ordered]@{}
foreach($n in 'mpssvc','WinDefend','wuauserv','Dnscache','Spooler','RpcSs','DcomLaunch','Dhcp','EventLog','CryptSvc','Schedule','BFE','SENS','Themes','ProfSvc'){
    $svc=Get-Service -Name $n -ErrorAction SilentlyContinue; $r=$null
    if($null -ne $svc){ $r=$scan.Records | Where-Object { $_.Source -eq 'Service' -and $_.Name -eq $svc.DisplayName } | Select-Object -First 1 }
    if($null -eq $r){   # not running here: as the scan writes it where it runs
        $names=@{mpssvc='Windows Defender Firewall';WinDefend='Microsoft Defender Antivirus Service';wuauserv='Windows Update';Dnscache='DNS Client';Spooler='Print Spooler'}; if(-not $names.ContainsKey($n)){ continue }
        $r=[pscustomobject]@{Key=('service|'+$n);Source='Service';Name=$names[$n];DisplayName=$names[$n];Publisher='Microsoft Corporation';Path=("$env:SystemRoot\System32\svchost.exe -k $n -p");Category='Services';Risk='Protected';ScanRisk='Protected';Confidence=98;Reason=$(if($n -eq 'mpssvc'){'Service reports it cannot be stopped'}else{'Protected Windows/security service'});Live=$true}
        Set-YumScanKeep -Records @($r); Write-Host ('  {0} is not running here: tested with a made-up entry' -f $n)
    }
    Assert-That ([bool]$r.ScanKeep -and (& $label $r) -eq 'Keep') ('{0}: the scan says "{1}", protected for good: {2}' -f $n,(& $label $r),$r.ScanKeep)
    $parts[$n]=$r
}
Assert-That (@('mpssvc','WinDefend','wuauserv','Dnscache','Spooler' | Where-Object { -not $parts.Contains($_) }).Count -eq 0) 'The firewall, Defender, Windows Update, DNS and printing are tested.'

if(-not $Page){
# 1. Every look-up, normal and from scratch, also of an answer that is already wrong.
foreach($again in [bool]$Scratch){
    $res=Invoke-YumResearch -Records @($parts.Values | ForEach-Object { & $copy $_ }) -RunId ([guid]::NewGuid().ToString('N')) -ForceFreshResearch:$again
    $bad=@($res.Records | Where-Object { (& $label $_) -ne 'Keep' } | ForEach-Object { '{0}: {1}' -f $_.Name,(& $label $_) })
    Assert-That (@($res.Records).Count -eq $parts.Count -and $bad.Count -eq 0) ('Looked up{0}: {1}' -f $(if($again){' from scratch'}else{''}),($bad -join ', '))
}
if($Scratch){
$rest=@($keeps | Where-Object { $_.Source -in 'App','Program' } | Select-Object -First 25)   # the services all follow below
$res=Invoke-YumResearch -Records @($rest | ForEach-Object { & $copy $_ }) -RunId ([guid]::NewGuid().ToString('N')) -ForceFreshResearch
$bad=@($res.Records | Where-Object { (& $label $_) -ne 'Keep' } | ForEach-Object { '{0}: {1}' -f $_.Name,(& $label $_) })
Assert-That ($bad.Count -eq 0) ('{0} of {1} lost "Keep" in a look-up from scratch: {2}' -f $bad.Count,$rest.Count,($bad -join ', '))
}

# Every service that runs here (Q-141).
$svcs=@($scan.Records | Where-Object { $_.Source -eq 'Service' }); $ofWindows=@($svcs | Where-Object { $_.Reason -match '^(Part of|Protected) Windows' })
Assert-That ($ofWindows.Count -ge 30) ('Windows'' own services are recognised: {0} of {1}' -f $ofWindows.Count,$svcs.Count)
foreach($again in [bool]$Scratch){
    $res=@((Invoke-YumResearch -Records @($svcs | ForEach-Object { & $copy $_ }) -RunId ([guid]::NewGuid().ToString('N')) -ForceFreshResearch:$again).Records)
    $green=@($res | Where-Object { $_.Publisher -match '^(Microsoft|Unknown|$)' -and (& $label $_) -eq 'Turn off is fine' } | ForEach-Object { [string]$_.Name })
    Assert-That ($res.Count -eq $svcs.Count -and $green.Count -eq 0) ('Services of Microsoft that say "Turn off is fine": {0}' -f ($green -join ', '))
    $not=@($res | Where-Object { $_.Name -in @($ofWindows | ForEach-Object { $_.Name }) -and (& $label $_) -ne 'Keep' } | ForEach-Object { '{0}: {1}' -f $_.Name,(& $label $_) })
    Assert-That ($not.Count -eq 0) ('Parts of Windows that do not say "Keep": {0}' -f ($not -join ', '))
}
$green=@($scan.Records | Where-Object { $_.Publisher -match '^Microsoft' -and (& $label $_) -eq 'Turn off is fine' } | ForEach-Object { [string]$_.Name })
Assert-That ($green.Count -eq 0) ('From Microsoft, "Turn off is fine" right after the scan: {0}' -f ($green -join ', '))

}
$took.Add('look-ups {0:N0} s' -f $clock.Elapsed.TotalSeconds)
if($Scratch){ Write-Host ('KeepAdviceScratchTest passed. The scan protects {0} things here. {1}.' -f $keeps.Count,($took -join ', ')); return }

# 2. The pieces.
$dirW=[Environment]::GetFolderPath('Windows'); $dirP=[Environment]::GetFolderPath('ProgramFiles'); $dirD=[Environment]::GetFolderPath('CommonApplicationData')+'\Microsoft\Windows Defender\Platform\4.18'
foreach($c in @(
    @("$dirW\System32\a.exe",'','',$false), @("$dirW\System32\a.exe",'NotSigned','',$false), @("$dirW\System32\a.exe",'NotSigned','Microsoft Windows',$false), @("$dirW\System32\a.exe",'Valid','Microsoft Corporation',$true),
    @("$dirW\System32\sub\a.exe",'Valid','Microsoft Windows',$true), @("$dirW\Temp\a.exe",'Valid','Microsoft Windows',$false), @("$dirW\System32\a.exe",'Valid','Microsoft Windows Hardware Compatibility Publisher',$false),
    @("$dirD\MsMpEng.exe",'Valid','Microsoft Windows',$true), @("$dirD\MsMpEng.exe",'NotSigned','',$false), @("$dirP\Microsoft Office\a.exe",'Valid','Microsoft Corporation',$false),
    @("$dirP\Windows Defender\a.exe",'Valid','CN=Microsoft Windows Publisher, O=Microsoft Corporation',$true), @('D:\x\svchost.exe','Valid','Microsoft Windows',$false), @('','','',$false))){
    Assert-That ((Test-YumWindowsFile -Path $c[0] -Signature $c[1] -Signer $c[2]) -eq $c[3]) ('A file of Windows? {0}, {1} {2}' -f $c[0],$c[1],$c[2])
}
Assert-That ((Get-YumServiceDllPath -ServiceName 'Themes') -match '(?i)\\system32\\themeservice\.dll$' -and (Get-YumServiceDllPath -ServiceName 'YUMRAM test, no service') -eq '') 'The file behind a service in svchost.exe is found.'
$sv="$dirW\System32\svchost.exe -k x"
Assert-That ((Test-YumServiceOfWindows -ServiceName 'Themes' -Path $sv) -and (Test-YumServiceOfWindows -ServiceName 'LSM' -Path '') -and -not (Test-YumServiceOfWindows -ServiceName 'x' -Path "$dirP\Somebody\a.exe" -Signature 'Valid' -Signer 'Somebody')) 'Services of Windows and of somebody else are told apart.'
$p=Test-YumScannerProtectedProcess -Name 'notepad' -Path "$dirW\System32\notepad.exe" -Company 'Microsoft Corporation' -ProcessId 77 -ForegroundPid 77 -GamePid 0
Assert-That ($p.Protected -and $p.Reason -ne 'Foreground application') ('A program of Windows that is in front: {0}' -f $p.Reason)
$k=Get-YumProcessKind -Name 'DefenderSessionHelper' -Path "$dirD\DefenderSessionHelper.exe" -Company 'Microsoft Corporation' -HasWindow $true -Shown 'Yes'
Assert-That ((Get-YumKindAdvice -Kind $k -Name 'DefenderSessionHelper' -Path "$dirD\DefenderSessionHelper.exe" -Company 'Microsoft Corporation').Label -eq 'Keep') ('Defender''s helper on "What''s running": {0}' -f $k)
$dllWas=${function:Get-YumServiceDllPath}
try{
    foreach($dll in 'C:\Users\Public\x.dll','?',"$dirW\System32\YUMRAM test, no file.dll"){   # '?' = who made the service hides it
        $script:madeDll=$dll; Set-Item function:script:Get-YumServiceDllPath -Value { param([string]$ServiceName) $script:madeDll }
        Assert-That (-not (Test-YumServiceOfWindows -ServiceName 'x' -Path $sv)) ('Somebody else''s file inside svchost.exe is not a part of Windows: {0}' -f $dll)
    }
}finally{ Set-Item function:script:Get-YumServiceDllPath -Value $dllWas }
# Microsoft's name inside a file is written by whoever makes the file (D-047, addendum 2 b): a service and a program in System32 whose
# file isn't validly signed. A service that hides its command isn't one of Windows for that.
$proofWas=${function:Get-YumFileProof}
try{
    Set-Item function:script:Get-YumFileProof -Value { param([string]$Path) [pscustomobject]@{Status='NotSigned';By=''} }
    Assert-That (-not (Test-YumServiceOfWindows -ServiceName 'x' -Path "$dirW\System32\a.exe") -and -not (Test-YumServiceOfWindows -ServiceName 'Themes' -Path $sv)) 'A service whose file isn''t signed is not a part of Windows.'
    $x=[pscustomobject]@{Name='a';Source='Process';Publisher='Microsoft Corporation';Risk='Candidate';Path="$dirW\System32\a.exe"}
    Assert-That ((Repair-YumSavedPart -Saved $x) -eq 'Drop') 'A saved answer about an unsigned program in System32 isn''t put right to "Keep".'
}finally{ Set-Item function:script:Get-YumFileProof -Value $proofWas }
Assert-That (-not (Test-YumServiceOfWindows -ServiceName 'YUMRAM test, no service' -Path '') -and (Get-YumServiceCommand -ServiceName 'LSM') -match '(?i)svchost\.exe' -and (Get-YumServiceCommand -ServiceName 'YUMRAM test, no service') -eq '') 'A service that hides what it starts is looked up in its registration.'
$x=Get-YumPartClaim -Name 'a' -Path "$dirW\System32\a.exe" -Company 'Microsoft Corporation' -Signature 'NotSigned'
$y=Get-YumPartClaim -Name 'a' -Path "$dirW\System32\a.exe" -Company 'Microsoft Corporation' -Signature 'Valid' -Signer 'Microsoft Windows'
Assert-That (-not $x.Proven -and $x.Text -match 'valid signature' -and $y.Proven) ('An unsigned program in System32 that says it''s Microsoft''s: {0}' -f $x.Text)
# A program of Windows that runs something else is no proof (QA on Q-141).
foreach($c in @(@("$dirW\System32\cmd.exe /c C:\x\a.exe",$true),@("`"$dirW\System32\WindowsPowerShell\v1.0\powershell.exe`" -File C:\x\a.ps1",$true),@("$dirW\System32\rundll32.exe shell32.dll,Control_RunDLL",$true),@('%SystemRoot%\System32\wscript.exe //B a.vbs',$true),
    @('cmd.exe /c a',$true),@("$dirW\System32\notepad.exe D:\x\a.txt",$true),@("$dirW\System32\spoolsv.exe",$false),@($sv,$false),@("$dirW\system32\msiexec.exe /V",$false),@("$dirW\system32\msiexec.exe /i \\pc\a.msi",$true),
    @("$dirW\system32\dllhost.exe /Processid:{02D4B3F1-FD88-11D1-960D-00805FC79235}",$false),@("$dirW\system32\dllhost.exe /Processid:{11111111-FD88-11D1-960D-00805FC79235}",$true),@("$dirP\Somebody\a.exe --tray",$false),@('',$false))){
    Assert-That ((Test-YumRunsSomethingElse -Command $c[0]) -eq $c[1]) ('Does it run something else? {0}' -f $c[0])
}
$own='"C:\Users\a\AppData\Local\Discord\Update.exe" --processStart Discord.exe'
Assert-That ((Test-YumRunsSomethingElse -Command $own) -and -not (Test-YumRunsSomethingElse -Command $own -ByWindows) -and (Test-YumRunsSomethingElse -Command 'cmd.exe /c a' -ByWindows)) 'A program that starts its own is not a program of Windows that runs something else.'
foreach($c in "$dirW\System32\cmd.exe /c C:\x\a.exe","$dirW\System32\rundll32.exe C:\x\a.dll,Start","$dirW\System32\WindowsPowerShell\v1.0\powershell.exe -File a.ps1"){
    Assert-That (-not (Test-YumServiceOfWindows -ServiceName 'x' -Path $c -Signature 'Valid' -Signer 'Microsoft Windows')) ('A service started through a program of Windows is not a part of Windows: {0}' -f $c)
}
# Every service of Windows that is set up here, running or not, looks like one of its own.
$odd=@(foreach($n in 'msiserver','COMSysApp','EventLog','Spooler','WinDefend','mpssvc','TrustedInstaller','WSearch'){ $ip=''; try{ $ip=[string][Microsoft.Win32.Registry]::GetValue("HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\$n",'ImagePath','') }catch{}; if($ip -and (Test-YumRunsSomethingElse -Command $ip)){ "${n}: $ip" } })
Assert-That ($odd.Count -eq 0) ('Windows'' own services that look as if they ran something else: {0}' -f ($odd -join ', '))

# Start-up entries (Q-143): the words in them, their name and a "\Windows\" somewhere decide nothing.
foreach($c in @(@("$dirW\System32\SecurityHealthSystray.exe",'Valid','Microsoft Windows',$true),@("`"$dirW\System32\SecurityHealthSystray.exe`" -x",'Valid','Microsoft Windows Publisher',$true),@("$dirW\System32\a.exe",'NotSigned','',$false),@("$dirW\System32\a.exe",'Valid','Somebody',$false),
    @("$dirW\Temp\a.exe",'Valid','Microsoft Windows',$false),@('D:\Windows\System32\a.exe','Valid','Microsoft Windows',$false),@("$dirW\System32\..\..\x\a.exe",'Valid','Microsoft Windows',$false),@("$dirW\System32\cmd.exe /c a",'Valid','Microsoft Windows',$false),@('a.exe','Valid','Microsoft Windows',$false),@('','Valid','Microsoft Windows',$false))){
    Assert-That ((Test-YumStartupEntryOfWindows -Command $c[0] -Proof ([pscustomobject]@{Status=$c[1];By=$c[2]})) -eq $c[3]) ('Does this entry start a part of Windows? {0}, {1} {2}' -f $c[0],$c[1],$c[2])
}
$madeEntries=[ordered]@{
    'Windows Defender Security'='C:\Users\Public\Windows\System32\a.exe'; 'Steam game helper'='C:\Users\Public\steam\games\a.exe'; 'Antivirus'=("$dirW\System32\cmd.exe /c C:\Users\Public\a.exe"); 'Creative'='D:\Creative\ea\a.exe'
    'YUMRAM test, real'=("$dirW\System32\notepad.exe"); 'YUMRAM test, plain'='C:\Users\Public\plain.exe'
}
$madeApps=@(
    @{N='Microsoft.WindowsCalculator';Id='8wekyb3d8bbwe';P='CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US';K='Store';No=$false;Say='Your call'}, @{N='Microsoft.GamingApp';Id='8wekyb3d8bbwe';P='CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US';K='Store';No=$false;Say='Your call'},
    @{N='Microsoft.SecHealthUI';Id='8wekyb3d8bbwe';P='CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US';K='Store';No=$true;Say='Keep'}, @{N='Best.Game.Xbox';Id='abcdefghjkmnp';P='CN=Somebody Ltd';K='Developer';No=$false;Say='Your call'})
try{
    Set-Item function:script:Get-ItemProperty -Value { param([string]$LiteralPath,$ErrorAction) $o=New-Object psobject; if($LiteralPath -match 'LOCAL_MACHINE.*\\Run$'){ foreach($e in $madeEntries.GetEnumerator()){ $o|Add-Member -NotePropertyName $e.Key -NotePropertyValue $e.Value } }; $o }
    Set-Item function:script:Get-AppxPackage -Value { param($ErrorAction) foreach($a in $madeApps){ [pscustomobject]@{Name=$a.N;PackageFullName=('{0}_1.0.0.0_x64__{1}' -f $a.N,$a.Id);PublisherId=$a.Id;Publisher=$a.P;SignatureKind=$a.K;IsFramework=$false;NonRemovable=$a.No;InstallLocation='C:\Program Files\WindowsApps\x'} } }
    $made=Invoke-YumNewSystemScan -MaxItems 500 -SkipParentMap
}finally{ Remove-Item function:Get-ItemProperty,function:Get-AppxPackage -ErrorAction SilentlyContinue }
$want=@{}; foreach($e in $madeEntries.Keys){ $want[$e]=$(if($e -eq 'YUMRAM test, real'){'Keep'}else{'Careful'}) }; foreach($a in $madeApps){ $want[$a.N]=$a.Say }
$mine=@($made.Records | Where-Object { $_.Source -in 'Startup','App' -and $want.ContainsKey([string]$_.Name) })
Assert-That ($mine.Count -eq $madeEntries.Count+$madeApps.Count) ('The made-up entries and apps are in the list: {0}' -f $mine.Count)
$check={ param($Rows,[string]$When) $no=@($Rows | Where-Object { (& $label $_) -ne $want[[string]$_.Name] } | ForEach-Object { '{0} "{1}"' -f $_.Name,(& $label $_) }); Assert-That (@($Rows).Count -eq $mine.Count -and $no.Count -eq 0) ('{0}: {1}' -f $When,($no -join ', ')) }
& $check $mine 'Right after the scan'
foreach($again in $false,$true){ & $check @((Invoke-YumResearch -Records @($mine | ForEach-Object { & $copy $_ }) -RunId ([guid]::NewGuid().ToString('N')) -ForceFreshResearch:$again).Records) ('Looked up{0}' -f $(if($again){' from scratch'}else{''})) }
# D-047, addendum 3: not identified = "Careful", as in 5.29.0; identified, but not a part of Windows = "Your call" with QA's sentence.
$signed="$dirW\System32\notepad.exe"
Assert-That ((Get-YumStartupEntryProof -Command "`"$signed`" -x").Status -eq 'Valid' -and (Get-YumStartupEntryProof -Command "$dirW\System32\cmd.exe /c $signed").Status -eq '' -and (Get-YumStartupEntryProof -Command 'C:\Users\Public\a.lnk').Status -eq '' -and
    (Get-YumFileProof -Path 'C:\Users\Public\YUMRAM test, no file.exe').Status -eq '' -and (Get-YumFileProof -Path $signed).By -match '^Microsoft') 'Who signed the program behind a start-up entry.'
foreach($c in @(@('Startup App','Review',$true,'Your call'),@('Startup App','Review',$false,'Careful'),@('Startup App','Unknown',$true,'Careful'),@('Identified Applications','Candidate',$false,'Your call'),@('User Background Apps','Review',$false,'Your call'),
    @('Startup Inventory','Review',$false,'Your call'),@('Unknown / Quarantine','Unknown',$true,'Careful'),@('Games / Gaming','Protected',$true,'Your call'),@('Games / Gaming','Protected',$false,'Careful'),@('Security','Protected',$false,'Careful'),@('Drivers / Hardware','Protected',$true,'Your call'))){
    $x=[pscustomobject]@{Name='thing';Source='Startup';Publisher='Unknown';Risk=$c[1];Category=$c[0];Reason='';Path='D:\x\thing.exe';StartSigned=$c[2]}
    foreach($again in 1,2){
        Limit-YumMicrosoftAdvice -Record $x; $says=Get-YumRecordAdvice -Record $x
        Assert-That ((& $label $x) -eq $c[3] -and $says.Label -eq $c[3]) ('A start-up entry, {0}, {1}, signed {2}: "{3}"' -f $c[0],$c[1],$c[2],(& $label $x))
        Assert-That ($says.Why -match $(if($c[3] -eq 'Careful'){'^Not identified yet\. Leave it alone'}else{'^This starts together with Windows\. Turn it off only if you know what it does and don''t need it\.$'})) ('Its text: {0}' -f $says.Why)
    }
}
foreach($c in 'Game / Launcher','Security / System','Games / Gaming','Unknown / Quarantine'){   # as 5.29.0 saved it
    $x=[pscustomobject]@{Name='Creative';Source='Startup';Publisher='Unknown';Risk='Protected';Category=$c;Reason='Gaming startup indicator; protect from automatic management';Path='D:\Creative\a.exe'}; Limit-YumMicrosoftAdvice -Record $x
    Assert-That ((& $label $x) -eq 'Careful' -and $x.Category -eq 'Unknown / Quarantine') ('A start-up entry saved as {0}: "{1}"' -f $c,(& $label $x))
}
$x=[pscustomobject]@{Name='tool';Source='Process';Publisher='';Risk='Candidate';Category='Identified Applications';Path="$dirW\tool.exe"}; Limit-YumMicrosoftAdvice -Record $x
Assert-That ((& $label $x) -eq 'Your call') ('A program in the Windows folder that doesn''t say who made it: "{0}"' -f (& $label $x))
# The Azure Guest Agent: another name is shown, but the file is signed by Microsoft (QA, 23 Dec).
$proofWas=${function:Get-YumFileProof}
try{
    foreach($c in @(@('Valid','Microsoft Corporation','Your call'),@('NotSigned','Microsoft Corporation','Careful'),@('Valid','Microsofter Ltd','Your call'),@('','','Careful'))){
        $script:madeProof=[pscustomobject]@{Status=$c[0];By=$c[1]}; Set-Item function:script:Get-YumFileProof -Value { param([string]$Path) if($Path -ne 'D:\agent\agent.exe'){ throw "asked about $Path" }; $script:madeProof }
        foreach($src in 'Service','Process'){
            $x=[pscustomobject]@{Name='agent';Source=$src;Publisher='Agent';Risk='Candidate';Category='Identified Applications';Path='"D:\agent\agent.exe" -run'}; $new=& $copy $x
            Limit-YumMicrosoftAdvice -Record $new; Assert-That ((& $label $new) -eq 'Your call') ('{0}, nobody has asked who signed it: "{1}"' -f $src,(& $label $new))
            $new=& $copy $x; Set-YumMicrosoftSigned -Record $new -Info ([pscustomobject]@{Signature='Valid';Signer='Microsoft Corporation'}); Assert-That ([bool]$new.MicrosoftSigned) 'What the scan has read counts.'
            Set-YumMicrosoftSigned -Record $x -Info ([pscustomobject]@{Signature='Unknown';Signer=''}); Limit-YumMicrosoftAdvice -Record $x
            Assert-That ((& $label $x) -eq $c[2]) ('{0} that shows another maker, signature "{1}" by "{2}": "{3}"' -f $src,$c[0],$c[1],(& $label $x))
        }
    }
}finally{ Set-Item function:script:Get-YumFileProof -Value $proofWas }
foreach($c in @(@('Service','Microsoft Corporation','Candidate',$false,'Your call'),@('Process','Microsoft Corporation','Safe to Manage',$false,'Your call'),@('Service','Unknown','Candidate',$false,'Your call'),@('Process','Unknown','Candidate',$false,'Your call'),
    @('Service','Somebody','Candidate',$false,'Your call'),@('Service','Microsoft Corporation','Candidate',$true,'Turn off is fine'),@('Process','Microsofter Ltd','Candidate',$false,'Your call'),@('Service','Microsoft Corporation','Protected',$false,'Keep'))){
    $x=[pscustomobject]@{Name='thing';Source=$c[0];Publisher=$c[1];Risk=$c[2];Category='Identified Applications';ManualOverride=$c[3];MicrosoftSigned=$false}; Limit-YumMicrosoftAdvice -Record $x
    Assert-That ((& $label $x) -eq $c[4]) ('{0} from {1}, {2}, chosen by hand {3}: "{4}"' -f $c[0],$c[1],$c[2],$c[3],(& $label $x))
}
$old=& $copy $parts['mpssvc']; foreach($x in 'ScanRisk','ScanKeep'){ $old.PSObject.Properties.Remove($x) }
foreach($x in @(@('Risk','Candidate'),@('Category','Identified Applications'),@('Placement','Identified Applications'),@('ActionLane','Candidate under memory pressure'),@('ResearchStatus','Organized'),@('ManualOverride',$false))){ $old|Add-Member -NotePropertyName $x[0] -NotePropertyValue $x[1] -Force }
Assert-That ([string]$old.Risk -eq 'Candidate' -and (& $label $old) -eq 'Your call') 'That is what 5.29.0 saved; it said "Turn off is fine" then, and never does by itself now.'
Assert-That (Test-YumSavedAnswersOld -Items @($parts['WinDefend'],$old)) 'A list from 5.29.0 is recognised.'
Assert-That (-not (Test-YumSavedAnswersOld -Items @($parts['WinDefend'])) -and -not (Test-YumSavedAnswersOld)) 'A list from this version, or none, is not checked again.'
Assert-That (-not (Test-YumSavedAnswerFits -Record $parts['mpssvc'] -Saved $old)) 'The wrong answer does not replace the "Keep" of the scan.'
$hand=& $copy $old; $hand.ManualOverride=$true
Assert-That (Test-YumSavedAnswerFits -Record $parts['mpssvc'] -Saved $hand) 'What the person chose stays.'
$fake=[pscustomobject]@{Name='tool';Source='Process';Path='D:\x\tool.exe';Publisher='Intel Corporation';Risk='Protected';ScanRisk='Protected';Reason='Driver or hardware component'}
Set-YumScanKeep -Records @($fake); Assert-That (Test-YumSavedAnswerFits -Record ([pscustomobject]@{Name='tool';Risk='Unknown';ScanKeep=$false;ClaimUnproven=$true}) -Saved $old) 'For a file that only calls itself Intel, the scan has no "Keep" to defend.'
$front=[pscustomobject]@{Name='notes';Source='Process';Path='D:\x\notes.exe';Publisher='Somebody';Risk='Protected';ScanRisk='Protected';Reason='Foreground application'}
Set-YumScanKeep -Records @($front); Assert-That (-not $front.ScanKeep) 'A program that was only in front is not protected for good.'
foreach($c in @(@('Protected Windows/security service','Microsoft Corporation',$true),@('Service reports it cannot be stopped','Microsoft Corporation',$true),@('Service reports it cannot be stopped','Somebody',$false),@('Built-in Windows component (x; signature kind System)','Microsoft',$true),@('Security software','Microsoft Corporation',$true),@('Security software','Bitdefender',$false),@('Game process detected','Valve',$false),@('Microsoft runtime or component other programs need','Microsoft Corporation',$false))){
    Assert-That ((Test-YumPartOfWindows -Record ([pscustomobject]@{Reason=$c[0];Publisher=$c[1]})) -eq $c[2]) ('Part of Windows? {0}, {1}' -f $c[0],$c[1])
}
# Q-162: the column "Kind" calls only that "Part of Windows".
foreach($c in @(@('Process','Part of Windows','Microsoft Corporation','Part of Windows'),@('Process','Windows core process','','Part of Windows'),@('App','Windows framework package','Microsoft','Part of Windows'),@('App','Built-in Windows component (x; signature kind System)','Microsoft','Part of Windows'),
    @('Program','Microsoft runtime or component other programs need','Microsoft Corporation','Installed program'),@('Process','Security software','ESET','Security'),@('Process','Security software','Microsoft Corporation','Security'),@('Process','Driver or hardware component','Intel','Hardware'),
    @('Process','Foreground application','Somebody','App'),@('Process','','','App'))){
    $rec=[pscustomobject]@{Source=$c[0];Name='x';Category='Protected';Risk='Protected';Reason=$c[1];Publisher=$c[2]}; Set-YumAdviceLabel -Records @($rec)
    Assert-That ($rec.KindName -ceq $c[3] -and (Get-YumRecordKindName -Record $rec) -ceq $c[3]) ('Kind of {0}, "{1}": "{2}", expected "{3}"' -f $c[0],$c[1],$rec.KindName,$c[3])
}
Assert-That ([IO.File]::ReadAllText((Join-Path $root 'UI\Xaml\Intelligence.xaml')) -match 'Value="Protected"><Setter TargetName="CatText" Property="Text" Value="\{Binding KindName\}"/>') 'The list shows that kind.'
$win=[Environment]::GetFolderPath('Windows'); $host1="$win\System32\svchost.exe -k netsvcs -p"
$gone={ param([string]$Source,[string]$Name,[string]$Path,[string]$Risk='Candidate',[bool]$Hand=$false) [pscustomobject]@{Source=$Source;Name=$Name;DisplayName=$Name;Path=$Path;Publisher='Microsoft Corporation';Risk=$Risk;Category='Identified Applications';ManualOverride=$Hand;Reason='Saved earlier; not running or installed right now.'} }
foreach($c in @(@((& $gone 'Service' 'Windows Update' $host1),'Corrected'),@((& $gone 'Service' 'Themes' $host1),'Corrected'),@((& $gone 'Process' 'RuntimeBroker' "$win\System32\RuntimeBroker.exe"),'Corrected'),@((& $gone 'Service' 'Some Windows Service' $host1),'Drop'),@((& $gone 'Service' 'Some Windows Service' $host1 'Review'),'Stays'),@((& $gone 'Service' 'Windows Update' $host1 'Candidate' $true),'Stays'),@((& $gone 'Process' 'RuntimeBroker' 'D:\x\RuntimeBroker.exe'),'Stays'),@((& $gone 'Program' 'Notes' 'D:\x'),'Stays'))){
    $did=Repair-YumSavedPart -Saved $c[0] -ServiceNames @{'Windows Update'='wuauserv';'Themes'='Themes'}
    Assert-That ($did -eq $c[1] -and ($did -ne 'Corrected' -or (& $label $c[0]) -eq 'Keep')) ('{0} at {1}, not running: {2}, "{3}"' -f $c[0].Name,$c[0].Path,$did,(& $label $c[0]))
}
# Q-161: a part of Windows stays one while it isn't running. Windows Update stops by itself after a while; the page then said that it is
# used for "keeping a program up to date", and "App" in the column "Kind".
$used={ param($Record) (Get-YumPurpose -Name $Record.Name -Path $Record.Path -Publisher $Record.Publisher -DisplayName ([string]$(if($Record.PSObject.Properties['DisplayName']){ $Record.DisplayName })) -PartOfWindows:(Test-YumPartOfWindows -Record $Record)).UsedFor }
$wu=& $copy $parts['wuauserv']; Assert-That ((& $used $wu) -eq '') 'Windows Update, running: no guess about its use.'
foreach($again in 1,2){   # stopped, saved and read again, twice
    Set-YumSavedReason -Saved $wu; $wu=& $copy $wu; Set-YumAdviceLabel -Records @($wu)
    Assert-That ($wu.Reason -match '^Saved earlier' -and (& $used $wu) -eq '' -and $wu.KindName -ceq 'Part of Windows' -and (& $label $wu) -eq 'Keep') ('Windows Update, stopped, {0}: "{1}", used for "{2}", {3}' -f $again,$wu.KindName,(& $used $wu),(& $label $wu))
}
foreach($c in @(@('Security software','ESET','Security'),@('Driver or hardware component','Intel','Hardware'),@('Foreground application','Somebody','App'))){
    $rec=[pscustomobject]@{Source='Process';Name='x';Category='Protected';Risk='Protected';Reason=$c[0];Publisher=$c[1]}; Set-YumSavedReason -Saved $rec
    Assert-That ((Get-YumRecordKindName -Record $rec) -ceq $c[2] -and -not (Test-YumPartOfWindows -Record $rec)) ('Kind while it isn''t running, {0}: {1}' -f $c[0],(Get-YumRecordKindName -Record $rec))
}
$wu=& $gone 'Service' 'Windows Update' $host1 'Protected'   # as an older version saved it: nothing says what it is
Assert-That (-not (Test-YumPartOfWindows -Record $wu) -and (Repair-YumSavedPart -Saved $wu -ServiceNames @{'Windows Update'='wuauserv'}) -eq 'Stays' -and (Get-YumScanReason -Record $wu) -eq 'Protected Windows/security service') 'The check after the update finds out what it is.'
Set-YumSavedReason -Saved $wu; Assert-That ((Test-YumPartOfWindows -Record $wu) -and (& $used $wu) -eq '') 'It stays that.'
$rec=& $gone 'Process' 'RuntimeBroker' 'D:\x\RuntimeBroker.exe' 'Protected'; [void](Repair-YumSavedPart -Saved $rec); Assert-That (-not (Test-YumPartOfWindows -Record $rec)) 'A program that only has the name of one is none.'
foreach($c in @(@(0,0,''),@(1,0,'We corrected wrong advice for 1 part of Windows. It now says "Keep", so please leave it on.'),@(7,0,'We corrected wrong advice for 7 parts of Windows. They now say "Keep", so please leave them on.'),
    @(0,1,'We corrected wrong advice for 1 item. It now says "Keep", so please keep it.'),@(0,4,'We corrected wrong advice for 4 items, such as drivers or programs that others need. They now say "Keep", so please keep them.'),
    @(2,1,'We corrected wrong advice for 3 items, such as parts of Windows and drivers. They now say "Keep", so please leave them on and keep them.'))){
    Assert-That ((Get-YumKeepRepairText -Windows $c[0] -Others $c[1]) -eq $c[2]) ('The words on the page for {0} and {1}.' -f $c[0],$c[1])
}

if(-not $Page){ Write-Host ('KeepAdviceTest passed. The scan protects {0} things here. {1}, all {2:N0} s.' -f $keeps.Count,($took -join ', '),$clock.Elapsed.TotalSeconds); return }

# 3. The page, with a list as 5.29.0 saved it.
$box=Join-Path $env:TEMP ('keepadvice-'+[guid]::NewGuid().ToString('N')); [void](New-Item -ItemType Directory -Path $box)
$configWas=$script:Yum.ConfigDirectory; $script:Yum.ConfigDirectory=$box; $script:Yum['ManualOrganizationsCache']=$null   # its own list of choices by hand
$script:Yum['IntelligenceDbFile']=Join-Path $box 'list.json'; $script:Yum.IntelligenceDb=$null; $script:Yum['IntelligencePreload']=$null
Remove-Item function:Start-Sleep; $took.Add('pieces and made-up entries until {0:N0} s' -f $clock.Elapsed.TotalSeconds)
$pump={ param([scriptblock]$Until,[int]$Seconds) $end=(Get-Date).AddSeconds($Seconds)
    while(-not (& $Until) -and (Get-Date) -lt $end){ $f=New-Object System.Windows.Threading.DispatcherFrame; $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(100); $t.Tag=$f; $t.Add_Tick({param($s,$e) $s.Stop(); $s.Tag.Continue=$false}); $t.Start(); [System.Windows.Threading.Dispatcher]::PushFrame($f) }
    return [bool](& $Until) }
try{
    $here=@($parts.Keys | Where-Object { $null -ne $parts[$_].PSObject.Properties['StableIdentityKey'] })   # running on this machine
    $byHand=$here | Where-Object { $_ -notin 'mpssvc','WinDefend' } | Select-Object -Last 1
    Assert-That ($here.Count -ge 5) ('Enough of these services run here: {0}' -f ($here -join ', '))
    $items=@()
    foreach($n in $here){ $w=& $copy $parts[$n]; foreach($x in 'ScanRisk','ScanKeep'){ $w.PSObject.Properties.Remove($x) }
        foreach($x in @(@('Risk','Candidate'),@('Category','Identified Applications'),@('Placement','Identified Applications'),@('ActionLane','Candidate under memory pressure'),@('Recommendation','Candidate under memory pressure'),@('ResearchStatus','Organized'),@('ResearchComplete',$true),@('ManualOverride',($n -eq $byHand)))){ $w|Add-Member -NotePropertyName $x[0] -NotePropertyValue $x[1] -Force }; $items+=$w }
    $stopped=Get-Service -Name $script:YumProtectedServices -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Stopped' } | Select-Object -First 1; $more=0
    if($null -ne $stopped){ $w=& $gone 'Service' ([string]$stopped.DisplayName) $host1; $w|Add-Member -NotePropertyName Key -NotePropertyValue 'service|stopped'; $items+=$w; $more=1 }
    $w=& $gone 'Service' 'YUMRAM test, not a real service' $host1; $w|Add-Member -NotePropertyName Key -NotePropertyValue 'service|none'; $items+=$w
    [IO.File]::WriteAllText($script:Yum['IntelligenceDbFile'],([ordered]@{Version='1';Updated=(Get-Date).ToString('o');Items=$items}|ConvertTo-Json -Depth 8))
    $expect=$here.Count-1+$more
    # The choice by hand, as 5.29.0 kept it: in its own file too (that code hasn't changed since).
    $chosen=$items | Where-Object { [bool]$_.ManualOverride } | Select-Object -First 1
    $org=Set-YumManualOrganization -Item $chosen -Category 'Identified Applications' -Placement 'Identified Applications' -ActionLane 'Candidate under memory pressure when research supports it'

    Show-YumIntelligence
    $st=$script:Yum.IntelligenceWindow.Tag
    Assert-That ($st.Busy -and $st.KeepCheck -and @($st.Data.Records).Count -eq 0) 'The page checks by itself and shows nothing of the old list before that.'
    Assert-That (& $pump { -not $st.Busy } 150) 'The check finishes.'
    $errs=@($script:Logged | Where-Object { $_ -like 'ERROR*' }); Assert-That ($errs.Count -eq 0) ($errs -join ' / ')
    Assert-That (-not $st.ResearchBusy -and @($script:Logged | Where-Object { $_ -match 'Research queue prepared: 0 ' }).Count -eq 1) 'Nobody pressed anything, so nothing is looked up.'
    $find={ param([string]$Name) @($st.Data.Records | Where-Object { $_.Source -eq 'Service' -and $_.Name -eq $Name }) }
    foreach($n in $here){ $r=@(& $find $parts[$n].Name); $want=$(if($n -eq $byHand){'Turn off is fine'}else{'Keep'}); Assert-That ($r.Count -eq 1 -and (& $label $r[0]) -eq $want) ('{0} after the update: {1} time(s), "{2}" instead of "{3}"' -f $n,$r.Count,(& $label $r[0]),$want) }
    if($more){ $r=@(& $find ([string]$stopped.DisplayName)); Assert-That ($r.Count -eq 1 -and (& $label $r[0]) -eq 'Keep') ('{0}, which is stopped: "{1}"' -f $stopped.Name,(& $label $r[0]))
        Assert-That ([string]$r[0].Reason -match '^Saved earlier' -and (Test-YumPartOfWindows -Record $r[0]) -and $r[0].KindName -ceq 'Part of Windows') ('{0}, which is stopped, in the column "Kind": "{1}"' -f $stopped.Name,$r[0].KindName) }   # Q-161
    Assert-That (@(& $find 'YUMRAM test, not a real service').Count -eq 0) 'An answer nothing can check is not kept.'
    Assert-That ($st.KeepRepaired.Text -eq (Get-YumKeepRepairText -Windows $expect) -and [string]$st.KeepRepaired.Visibility -eq 'Visible') ('The line for {0}: "{1}"' -f $expect,$st.KeepRepaired.Text)
    # D-047, addendum 4: the notice for the one chosen by hand. Leaving the page is not an answer; "Leave my choice" is.
    $cards={ param($State) ,@($State.PartNotices.ItemsSource | Where-Object { $null -ne $_ }) }
    $c1=& $cards $st; Assert-That ($c1.Count -eq 1 -and $c1[0].Title -ceq ('{0} is a part of Windows' -f $parts[$byHand].Name) -and [string]$st.PartNotices.Visibility -eq 'Visible') ('One notice, for {0}: {1}' -f $byHand,(@($c1 | ForEach-Object { $_.Title }) -join ', '))
    Assert-That ($c1[0].Said -ceq 'You marked it as "App". YUMRAM then said "Turn off is fine". That advice was wrong: please leave it on.') ('What it says: {0}' -f $c1[0].Said)
    Assert-That ((Load-YumManualOrganizations -Force).Count -eq 1) 'Before a button is pressed the choice is as it was.'
    Show-YumPartNotices -State $st; Assert-That ((& $cards $st).Count -eq 1) 'The next visit shows it again.'
    $file=[IO.File]::ReadAllText($script:Yum['IntelligenceDbFile'])|ConvertFrom-Json
    Assert-That (-not (Test-YumSavedAnswersOld -Items @($file.Items)) -and @($file.Items | Where-Object { $_.Name -eq $parts[$here[0]].Name -and $_.Risk -eq 'Protected' }).Count -eq 1) 'The right answers are saved.'

    # The button "Look this item up again", for the firewall and Defender (or what runs of them here).
    foreach($n in @($here | Where-Object { $_ -in 'mpssvc','WinDefend','RpcSs' })){
        $r=@(& $find $parts[$n].Name)[0]
        if(-not $st.ListView.Items.Contains($r)){ Set-YumIntelligenceFilter -State $st -Name 'All Items'; Update-YumIntelligenceList -State $st -Force }
        $st.ListView.SelectedItem=$r; Assert-That ($null -ne $st.ListView.SelectedItem -and $st.ListView.SelectedItem.Name -eq $parts[$n].Name) ('{0} can be picked in the list.' -f $n)
        $st.ResearchSelected.IsEnabled=$true
        $st.ResearchSelected.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
        Assert-That $st.ResearchBusy ('The button starts a look-up of {0}.' -f $n)
        Assert-That (& $pump { -not $st.ResearchBusy } 120) ('The look-up of {0} finishes.' -f $n)
        $r=@(& $find $parts[$n].Name)[0]
        Assert-That ([string]$r.ResearchRunDisposition -eq 'Researched' -and (& $label $r) -eq 'Keep') ('{0} after "Look this item up again": {1}, "{2}"' -f $n,$r.ResearchRunDisposition,(& $label $r))
        Write-Host ('  {0}: the button was pressed, it says "{1}"' -f $n,(& $label $r))
    }
    # The next visit takes the line away once it has been seen; the next start checks nothing.
    $st.KeepRepairSeen=$false; Show-YumKeepRepair -State $st; Assert-That ([string]$st.KeepRepaired.Visibility -eq 'Visible') 'Not seen yet: the line stays.'
    Show-YumKeepRepair -State $st -Windows 2 -Others 1; Assert-That ($st.KeepRepaired.Text -match '^We corrected wrong advice for 3 items') 'Parts of Windows and others together.'
    $st.KeepRepairSeen=$true; Show-YumKeepRepair -State $st; Assert-That ([string]$st.KeepRepaired.Visibility -eq 'Collapsed') 'Seen: gone.'
    $st.Timer.Stop(); $script:Yum.IntelligenceWindow=$null; $script:Yum.IntelligenceDb=$null
    Show-YumIntelligence; $st2=$script:Yum.IntelligenceWindow.Tag; $st2.Timer.Stop()
    Assert-That (-not $st2.Busy -and -not $st2.KeepCheck -and @($st2.Data.Records).Count -gt 0 -and [string]$st2.KeepRepaired.Visibility -eq 'Collapsed') 'The next start shows the list at once and says nothing.'
    $c2=& $cards $st2; Assert-That ($c2.Count -eq 1 -and [string]$c2[0].Open -eq 'Visible') 'After a restart the notice that nobody answered is still there.'
}finally{ $script:Yum.ConfigDirectory=$configWas; $script:Yum['ManualOrganizationsCache']=$null; Remove-Item -LiteralPath $box -Recurse -Force -ErrorAction SilentlyContinue }
Write-Host ('KeepAdvicePageTest passed. The scan protects {0} things here; {1} answers were put right, one chosen by hand stayed. {2}, all {3:N0} s.' -f $keeps.Count,$expect,($took -join ', '),$clock.Elapsed.TotalSeconds)
