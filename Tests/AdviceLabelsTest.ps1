#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (D-047, addendum 4): "Keep" only for what was checked by something a program can't fake. What said it only by its own word
# (a game's name or folder, being in front, a service that reports it can't be stopped) says "Your call" when its file is validly
# signed, else "Careful", each with QA's words (WORDS-YOUR-CALL-QA-v1.md). Only the label: automatic care leaves the same things
# alone. Made-up records; nothing on this PC is changed.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'App\Bootstrap.ps1'); Initialize-YumConfig
. (Join-Path $root 'Core\Research.ps1')
$script:Yum.Config.Logging=$false; $script:Yum.Config['EnableOnlineResearch']=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
$t=@{
    NoStop='This service tells Windows that it can''t be stopped. Security programs and drivers often do that. Leave it on if you don''t know what it belongs to.'
    Startup='This starts together with Windows. Turn it off only if you know what it does and don''t need it.'
    Front='You were using this program when YUMRAM looked. Closing it can lose work you haven''t saved.'
    Game='By its name or folder, this is a game or belongs to one. Closing it can lose progress you haven''t saved. YUMRAM''s automatic memory care leaves it alone.'
    GameApp='By its name, this is a game or belongs to one. YUMRAM can''t check that. Keep it if you play it or aren''t sure.'
    OwnApp='Windows lets you remove this app, but other apps may need it. Keep it if you use it or aren''t sure.'
    Else='YUMRAM can''t tell whether you need this. Keep it if you use it or aren''t sure what it does.'
    GameUnsure='By its name or folder, this may be a game. YUMRAM couldn''t check who made it. Leave it alone if you aren''t sure.'
    NoStopUnsure='This service tells Windows that it can''t be stopped, and YUMRAM couldn''t check who made it. Leave it alone if you don''t know what it belongs to.'
    Unsigned='YUMRAM couldn''t check who made this. Leave it alone if you don''t know what it belongs to.'
    Unsure='Not identified yet. Leave it alone until YUMRAM has looked it up, or search the web for it / open its file location to see what it is.'
}
$rec={ param([hashtable]$With) $o=[ordered]@{Name='thing';Source='Process';Publisher='Somebody';Path='D:\x\thing.exe';Risk='Review';Category='Apps';Advice='';Reason='';Case='';FileSigned=$null;MicrosoftSigned=$false;ManualOverride=$false}; foreach($k in $With.Keys){ $o[$k]=$With[$k] }; [pscustomobject]$o }

# 1. Each case, its label and its words, also after the page and a look-up have limited it, and after saving.
$cases=@(
    @('A service that can''t be stopped, signed',@{Source='Service';Case='NoStop';FileSigned=$true},'Your call','NoStop'),
    @('The same, not signed',@{Source='Service';Case='NoStop';FileSigned=$false},'Careful','NoStopUnsure'),
    @('The same, never asked',@{Source='Service';Case='NoStop'},'Careful','NoStopUnsure'),
    @('An ordinary service',@{Source='Service';FileSigned=$true},'Your call','Else'),
    @('A start-up entry, signed, with "security" in it',@{Source='Startup';Category='Security';Risk='Protected';StartSigned=$true},'Your call','Startup'),
    @('The same, not signed',@{Source='Startup';Category='Security';Risk='Protected';StartSigned=$false},'Careful','Unsure'),
    @('The program in front, signed',@{Risk='Protected';Case='Front';FileSigned=$true},'Your call','Front'),
    @('The same, not signed',@{Risk='Protected';Case='Front';FileSigned=$false},'Careful','Unsigned'),
    @('The same, never asked',@{Risk='Protected';Case='Front'},'Careful','Unsure'),
    @('Not identified and not signed',@{Risk='Unknown';Category='Unknown';FileSigned=$false},'Careful','Unsure'),
    @('A running game, signed',@{Risk='Protected';Category='Games';Case='Game';FileSigned=$true},'Your call','Game'),
    @('The same, not signed',@{Risk='Protected';Category='Games';Case='Game';FileSigned=$false},'Careful','GameUnsure'),
    @('A running game a look-up found, signed',@{Risk='Protected';Category='Games / Gaming';FileSigned=$true},'Your call','Game'),
    @('A running game as 5.29.0 saved it',@{Risk='Protected';Category='Games / Gaming'},'Careful','GameUnsure'),
    @('An installed game',@{Source='Program';Risk='Protected';Category='Games';Advice='Game'},'Your call','GameApp'),
    @('A game from the Store',@{Source='App';Path='Valve.Game_1.0_x64__abcdefghjkmnp';Risk='Protected';ScanRisk='Protected';Category='Games'},'Your call','GameApp'),
    @('An app a look-up calls a game',@{Source='App';Path='Best.Game_1.0_x64__abcdefghjkmnp';Risk='Protected';Category='Games / Gaming'},'Your call','GameApp'),
    @('Calculator',@{Source='App';Path='Microsoft.WindowsCalculator_1.0_x64__8wekyb3d8bbwe';Publisher='Microsoft Corporation'},'Your call','OwnApp'),
    @('An ordinary program',@{},'Your call','Else'),
    @('An ordinary program, its file not signed',@{FileSigned=$false},'Careful','Unsigned'),
    @('An ordinary service, its file not signed',@{Source='Service';FileSigned=$false},'Careful','Unsigned'),
    @('What said "Turn off is fine", its file not signed',@{Risk='Candidate';FileSigned=$false},'Careful','Unsigned'),
    @('An installed program: nothing was read',@{Source='Program';FileSigned=$false},'Your call','Else'),
    @('What said "Turn off is fine"',@{Risk='Candidate'},'Your call','Else'),
    @('The same, from the list of optional programs',@{Risk='Safe to Manage'},'Your call','Else'),
    @('An optional extra from the guide',@{Name='AsusSwitch';Advice='YourCall'},'Your call','Else'),
    @('Not identified',@{Risk='Unknown';Category='Unknown'},'Careful','Unsure')
)
$never='(?i)turn(ing)? (it )?off is fine|safe to|works the same without|with your approval|fine to (turn|close|remove)'
foreach($c in $cases){
    $x=& $rec $c[1]
    foreach($when in 'made','limited','limited again','saved'){
        if($when -like 'limited*'){ Limit-YumMicrosoftAdvice -Record $x }elseif($when -eq 'saved'){ $x=$x | ConvertTo-Json -Depth 4 | ConvertFrom-Json }
        if($when -eq 'made' -and [string]$x.Source -in 'Startup','App'){ continue }   # these two are settled by Limit-YumMicrosoftAdvice
        $a=Get-YumRecordAdvice -Record $x
        Assert-That ($a.Label -eq $c[2] -and $a.Why -ceq $t[$c[3]]) ('{0} ({1}): "{2}", {3}' -f $c[0],$when,$a.Label,$a.Why)
        Assert-That ($a.Why -notmatch $never) ('{0}: hints that turning it off is fine' -f $c[0])
        Set-YumAdviceLabel -Records @($x); Assert-That ($x.AdviceLabel -eq $a.Label) ('{0}: the list says "{1}"' -f $c[0],$x.AdviceLabel)
    }
}
$x=& $rec @{Risk='Protected';Case='Game';Category='Games';FileSigned=$false}; Set-YumAdviceLabel -Records @($x); $x.FileSigned=$true; Set-YumAdviceLabel -Records @($x)
Assert-That ($x.AdviceLabel -eq 'Your call') 'The list follows when the signature has been read.'

# 2. "Keep" stays for what is shown, and for what the person chose; "Turn off is fine" only for a choice.
foreach($c in @(@(@{Risk='Protected';Category='Protected';Reason='Part of Windows'},'Keep'),@(@{Source='Service';Risk='Protected';Reason='Protected Windows/security service'},'Keep'),@(@{Risk='Protected';Category='Drivers / Hardware';Advice='Keep'},'Keep'),
    @(@{Risk='Protected';Category='Games / Gaming';ManualOverride=$true},'Keep'),@(@{Risk='Candidate';ManualOverride=$true},'Turn off is fine'),@(@{Risk='Review';ManualOverride=$true},'Your call'),@(@{Risk='Candidate';ManualOverride=$true;FileSigned=$false},'Turn off is fine'))){
    $x=& $rec $c[0]; Limit-YumMicrosoftAdvice -Record $x; $say=(Get-YumRecordAdvice -Record $x).Label; Assert-That ($say -eq $c[1]) ('{0}: "{1}"' -f (($c[0].GetEnumerator() | ForEach-Object { '{0}={1}' -f $_.Key,$_.Value }) -join ', '),$say)
}
$xaml=[IO.File]::ReadAllText((Join-Path $root 'UI\Xaml\Intelligence.xaml'))
Assert-That ([regex]::Matches($xaml,'TargetName="PillText" Property="Text"').Count -eq 3 -and [regex]::Matches($xaml,'Binding AdviceLabel\}').Count -eq 3) 'The list has no rule of its own; it shows the panel''s answer.'

# 3. What the scan writes down: in front, a game, both, and what is shown to be hardware software.
foreach($c in @(@('NotSigned','','Foreground application'),@('Valid','Intel Corporation','Driver or hardware component'))){
    $s=Test-YumScannerProtectedProcess -Name 'tool' -Path 'D:\x\tool.exe' -Company 'Intel Corporation' -ProcessId 5 -ForegroundPid 5 -GamePid 0 -Signature $c[0] -Signer $c[1]
    Assert-That ($s.Protected -and $s.Reason -eq $c[2]) ('In front, {0}: {1}' -f $c[0],$s.Reason)
}
$row={ [pscustomobject]@{Name='voicemeeter';Risk='Protected';Category='Apps';Reason='Foreground application';ClaimUnproven=$false;Case='Front'} }
$r=& $row; Set-YumScannerKnownApp -Row $r -Name 'voicemeeter' -Path 'D:\x\voicemeeter.exe' -Publisher 'x' -Signature 'NotSigned' -MustShow
Assert-That ($null -eq $r.PSObject.Properties['Advice'] -and $r.Risk -eq 'Protected') 'In front and only named like VoiceMeeter: no "Keep" from the guide.'
$r=& $row; Set-YumScannerKnownApp -Row $r -Name 'voicemeeter' -Path 'D:\x\voicemeeter.exe' -Publisher 'x' -Signature 'Valid' -Signer 'Vincent Burel' -MustShow
Assert-That ($r.Advice -eq 'Keep') 'The real one keeps it.'
$scan=Invoke-YumNewSystemScan -MaxItems 500 -SkipParentMap -ForegroundPid $PID -KnownGames @()
$me=@($scan.Records | Where-Object { [string]$_.PID -eq [string]$PID })[0]
Assert-That ($null -ne $me -and $null -ne $me.PSObject.Properties['Case']) 'Every running program says which case it is.'
Assert-That ([string]$me.Case -eq '' -and (Get-YumRecordAdvice -Record $me).Label -eq 'Keep') ('A part of Windows in front stays "Keep": {0}' -f (Get-YumRecordAdvice -Record $me).Label)
$green=@($scan.Records | Where-Object { (Get-YumRecordAdvice -Record $_).Label -eq 'Turn off is fine' }); Assert-That ($green.Count -eq 0) ('Nothing here says "Turn off is fine" by itself: {0}' -f $green.Count)
$loose=@($scan.Records | Where-Object { [string]$_.Source -eq 'Service' -and [string]$_.Case -eq 'NoStop' -and (Get-YumRecordAdvice -Record $_).Label -notin 'Your call','Careful' }); Assert-That ($loose.Count -eq 0) 'A service that only says it can''t be stopped isn''t "Keep".'
Assert-That (Test-YumServiceFileSigned -ServiceName 'EventLog' -Path "$env:SystemRoot\System32\svchost.exe -k LocalServiceNetworkRestricted -p") 'A service inside svchost.exe: its own file is looked at.'
Assert-That (-not (Test-YumServiceFileSigned -ServiceName 'yumram-test-none' -Path "$env:SystemRoot\System32\cmd.exe /c D:\x\a.exe") -and -not (Test-YumServiceFileSigned -ServiceName 'yumram-test-none' -Path '')) 'A service started through cmd.exe, or without a command, shows nothing.'

# The program's own log, settings or folder in the command is no other program; a script, a program or a host such as Java is.
foreach($c in @(@('"C:\Program Files\NVIDIA Corporation\NvContainer\nvcontainer.exe" -s NvContainerLocalSystem -a -f "C:\ProgramData\NVIDIA Corporation\x.log" -l 3 -d "C:\Program Files\NVIDIA Corporation\NvContainer\plugins" -r',$false),
    @('"C:\Program Files (x86)\Google\Chrome Remote Desktop\1.0\remoting_host.exe" --type=daemon --host-config="C:\ProgramData\Google\host.json"',$false),@('D:\x\a.exe',$false),
    @('D:\x\a.exe D:\y\b.exe',$true),@('D:\x\a.exe -m D:\y\b.dll',$true),@('D:\x\a.exe D:\y\b.js',$true),@('D:\x\a.exe \\pc\share\b',$true),@('D:\x\a.exe https://example.com/b',$true),
    @('"D:\x\node.exe" D:\app\server',$true),@('D:\x\java.exe -cp D:\app Main',$true),@('D:\x\python3.12.exe -m thing',$true),@('D:\x\java.exe',$false),@('D:\x\nssm.exe',$true),@('"D:\x y\srvany.exe"',$true),@('D:\x\WinSW-x64.exe',$true),@("$env:SystemRoot\System32\cmd.exe /c D:\x\a.log",$true))){
    Assert-That ((Test-YumRunsSomethingElse -Command $c[0] -DataIsFine) -eq $c[1]) ('Does its signature still say who made it? {0}' -f $c[0])
}

# 4. A saved "Protected" from a moment in front doesn't come back as a "Keep".
$now=[pscustomobject]@{Name='notes';Risk='Review';ScanRisk='Review';ScanKeep=$false;ClaimUnproven=$false}
foreach($c in @(@('Foreground application','',$false),@('Active game','',$false),@('x','Front',$false),@('Driver or hardware component','',$true))){   # this last one has no source, so it isn't a service or program
    $was=[pscustomobject]@{Risk='Protected';Reason=$c[0];Case=$c[1];ManualOverride=$false}; Assert-That ((Test-YumSavedAnswerFits -Record $now -Saved $was) -eq $c[2]) ('Saved "{0}" {1}' -f $c[0],$c[1])
    $was.ManualOverride=$true; Assert-That (Test-YumSavedAnswerFits -Record $now -Saved $was) 'What the person chose stays.'
}

# The new version's own answer about a program in front or a game being played: saved, closed, started again. It never says "Keep".
foreach($c in @(@('Front','Foreground application','Protected'),@('Game','Active game','Games'))){ foreach($signed in $true,$false){
    $r=& $rec @{Name='notes';Case=$c[0];Reason=$c[1];Category=$c[2];Risk='Protected';ScanRisk='Protected';ScanKeep=$false;FileSigned=$signed;MakerShown=$false;Live=$true}
    foreach($looked in $false,$true){
        $x=($r | ConvertTo-Json -Depth 8 | ConvertFrom-Json); if($looked){ $x.Category='Security'; $x|Add-Member -NotePropertyName ResearchSources -NotePropertyValue @('Existing protected classification') -Force }   # "Identify all again" while it was in front
        $x.Live=$false; $x.Reason='Saved earlier; not running or installed right now.'
        Assert-That ((Repair-YumSavedPart -Saved $x) -eq 'Stays') 'An answer of the new version isn''t repaired.'
        Limit-YumMicrosoftAdvice -Record $x; $say=(Get-YumRecordAdvice -Record $x).Label; Assert-That ($say -eq $(if($signed){'Your call'}else{'Careful'})) ('Saved as "{0}", closed, signed {1}, looked up {2}: "{3}"' -f $c[1],$signed,$looked,$say)
        $again=& $rec @{Name='notes';ScanRisk='Review';ScanKeep=$false;FileSigned=$signed;MakerShown=$false}
        $fits=Test-YumSavedAnswerFits -Record $again -Saved $x; if($fits){ foreach($f in 'Category','Risk'){ $again.$f=$x.$f } }   # as the page does it
        Assert-That (-not $fits -or $c[0] -eq 'Game') 'An answer from a moment in front doesn''t replace the scan.'   # that it's a game stays known
        Limit-YumMicrosoftAdvice -Record $again; $say=(Get-YumRecordAdvice -Record $again).Label; Assert-That ($say -eq $(if($signed){'Your call'}else{'Careful'})) ('Saved as "{0}", started again, signed {1}, looked up {2}: "{3}"' -f $c[1],$signed,$looked,$say)
    }
} }

# 4b. Q-153: a service whose file only says it's Microsoft's. 5.29.0 saved "Protected" for it; today's scan can't confirm that.
$svcNow={ param([hashtable]$With=@{}) $h=@{Source='Service';Publisher='Microsoft Corporation';Path="$env:SystemRoot\System32\made-up.exe";Category='Services';ScanRisk='Review';ScanKeep=$false;FileSigned=$false}; foreach($k in $With.Keys){ $h[$k]=$With[$k] }; & $rec $h }
$svcWas={ param([hashtable]$With=@{}) $h=@{Source='Service';Publisher='Microsoft Corporation';Risk='Protected';Category='Services';Reason='Service reports it cannot be stopped'}; foreach($k in $With.Keys){ $h[$k]=$With[$k] }; & $rec $h }
foreach($c in @(@(@{},@{},$false,'not signed'),@(@{},@{Category='Security'},$false,'not signed, a look-up of 5.29.0'),@(@{Source='Process';Category='Apps'},@{Category='Drivers / Hardware'},$false,'a running program, not signed'),
    @(@{},@{ManualOverride=$true},$true,'chosen by hand'),@(@{FileSigned=$true},@{},$false,'validly signed by somebody'),@(@{Source='Process';FileSigned=$true},@{Category='Drivers / Hardware'},$false,'a running program, validly signed by somebody'),@(@{FileSigned=$true;MakerShown=$true},@{},$true,'signed by a maker of hardware or security software'),@(@{Risk='Protected';ScanRisk='Protected';ScanKeep=$true;FileSigned=$null},@{},$true,'a part of Windows'),
    @(@{FileSigned=$null},@{},$false,'its file wasn''t looked at'),@(@{},@{Risk='Review'},$true,'saved with "Your call"'),@(@{Source='Process'},@{Category='Games / Gaming'},$true,'a game'),@(@{Source='Process';Path=''},@{Category='Security'},$true,'a program that hides its path'))){
    $r=& $svcNow $c[0]; $s=& $svcWas $c[1]; Assert-That ((Test-YumSavedAnswerFits -Record $r -Saved $s) -eq $c[2]) ('May the saved "Keep" stay? {0}: expected {1}' -f $c[3],$c[2])
    # and if it got onto the record another way, the page's own limit takes it off
    $r.Risk=$s.Risk; $r.Category=$s.Category; $r.ManualOverride=$s.ManualOverride; Limit-YumMicrosoftAdvice -Record $r; $say=(Get-YumRecordAdvice -Record $r).Label
    if(-not $c[2]){ $want=$(if($null -ne $r.FileSigned -and -not $r.FileSigned){'Careful'}else{'Your call'}); Assert-That ($say -eq $want -and $r.Category -notmatch 'Security|Driver') ('{0}: "{1}", {2}' -f $c[3],$say,$r.Category) }
    elseif([string]$s.Risk -eq 'Protected' -and [string]$s.Category -notmatch 'Game'){ Assert-That ($say -eq 'Keep') ('{0}: "{1}"' -f $c[3],$say) }
}
# Without the saved "Keep" it is looked up again, and what a look-up makes of names alone isn't "Keep" either.
$r=& $svcNow @{Placement='';ActionLane='';ResearchStatus='Not Researched';ResearchComplete=$false}; Assert-That (Test-YumResearchUnresolved -Record $r) 'It is looked up again.'
$r=& $svcNow; Assert-That ((Test-YumKeepNotShown -Record $r -Risk 'Protected' -Category 'Services') -and -not (Test-YumKeepNotShown -Record $r -Risk 'Review' -Category 'Services')) 'Only a "Keep" is asked about.'
$r=& $svcNow @{Placement='';ActionLane='';ResearchStatus='Not Researched';ResearchComplete=$false}
$r.Risk='Protected'; Assert-That (-not (Test-YumResearchUnresolved -Record $r)) 'As "Protected" it was left out, also by "Identify all again".'
$none=[pscustomobject]@{Status='NotSigned';Signer='';Thumbprint=''}
# A look-up can't bring it back for something that is merely signed (addendum 9); for a hardware maker's own service it can.
foreach($c in @(@($false,'Your call'),@($true,'Keep'))){ $r=& $svcNow @{Name='Made-up Audio Driver';FileSigned=$true;MakerShown=$c[0];Risk='Protected';Category='Drivers / Hardware'}; Limit-YumMicrosoftAdvice -Record $r; $say=(Get-YumRecordAdvice -Record $r).Label; Assert-That ($say -eq $c[1]) ('A look-up says "driver", the maker shown {0}: "{1}"' -f $c[0],$say) }
foreach($c in @(@('Made-up Audio Driver','D:\x\a.exe','Dell','Drivers / Hardware'),@('Made-up thing','D:\x\a.exe','Microsoft Windows','Windows System Components'))){
    $p=Get-YumResearchPlacement -Name $c[0] -Path $c[1] -Publisher $c[2] -Category 'Services' -Risk 'Review' -Reason 'x' -SignatureEvidence $none -FileEvidence ([pscustomobject]@{Company=$c[2];Product=''}) -ServiceEvidence @([pscustomobject]@{Score=90;StartMode='Auto';PathName=$c[1]})
    Assert-That ([string]$p.Placement -eq $c[3]) ('The look-up goes by the names: {0} -> {1}' -f $c[0],$p.Placement)
    $r=& $svcNow @{Name=$c[0];Path=$c[1];Publisher=$c[2];Risk='Protected';Category=[string]$p.Placement}; Limit-YumMicrosoftAdvice -Record $r
    $a=Get-YumRecordAdvice -Record $r; Assert-That ($a.Label -eq 'Careful' -and $a.Why -ceq $t.Unsigned) ('{0} after a look-up: "{1}"' -f $c[0],$a.Label)
}

# The service itself, as the scan sees it: made up, so nothing on this PC is asked or changed.
$sys="$env:SystemRoot\System32"; $pf=[Environment]::GetFolderPath('ProgramFiles')
$was=@{}; foreach($f in 'Get-YumFileProof','Get-YumServiceDllPath','Get-YumScannerPublisherInfo'){ $was[$f]=(Get-Item "function:$f").ScriptBlock }
$script:By=@{}; $script:Dll=''
try{
    Set-Item function:script:Get-YumFileProof -Value { param([string]$Path) $x=[string]$script:By[$Path.ToLowerInvariant()]; [pscustomobject]@{Status=$(if($x){'Valid'}else{'NotSigned'});By=$x} }
    Set-Item function:script:Get-YumServiceDllPath -Value { param([string]$ServiceName) $script:Dll }
    Set-Item function:script:Get-YumScannerPublisherInfo -Value { param($Path) $s=($Path -match '\\svchost\.exe$'); [pscustomobject]@{Company=$(if($s){'Microsoft Corporation'}else{$script:Co});Publisher='x';Signature=$(if($s){'Valid'}else{'NotSigned'});Signer=$(if($s){'Microsoft Windows Publisher'}else{''})} }
    $script:Svc='madeup'
    function Get-CimInstance { param($ClassName,$Filter,$ErrorAction) [pscustomobject]@{Name=$script:Svc;DisplayName=$script:Shown;State='Running';StartMode='Auto';PathName=$script:Cmd;AcceptStop=$script:Stops} }
    function Get-Service { param($Name,$ErrorAction) [pscustomobject]@{Name=$script:Svc;DisplayName=$script:Shown;Status='Running';CanStop=$script:Stops;DependentServices=@()} }
    $guide=@('ASUS Hotkey Service','HP Hotkey Service','ASUS Optimization','HP WMI Service') | Where-Object { $k=Get-YumKnownApp -Name 'madeup' -Path $_ -Publisher 'HP Inc.'; $null -ne $k -and $k.Advice -eq 'Keep' } | Select-Object -First 1
    Assert-That ([bool]$guide) 'The guide knows a service by its shown name only.'
    foreach($c in @(
        @($guide,'D:\x\a.exe','',$true,'','Careful','named like the guide''s, not signed'),
        @($guide,'D:\x\a.exe','',$true,'ASUSTeK COMPUTER INC.','Keep','the same, signed by the maker'),
        @($guide,'D:\x\a.exe','',$true,'Somebody Else Ltd','Careful','the same, signed by somebody else'),
        @($guide,"$pf\Maker\a.exe",'',$true,'','Careful','the same, in Program Files: a setup program picks its folder itself'),
        @($guide,"$pf\Maker\a.exe",'',$true,'ASUSTeK COMPUTER INC.','Keep','the same, in Program Files and signed by the maker'),
        @($guide,"$sys\svchost.exe -k x",'D:\x\a.dll',$true,'','Careful','the same inside svchost.exe: Microsoft''s signature there isn''t its own'),
        @($guide,"$sys\svchost.exe -k x",'?',$true,'','Careful','the same, and it hides its file'),
        @($guide,"$sys\cmd.exe /c D:\x\a.exe",'',$true,'','Careful','the same, started through cmd.exe'),
        @('Made-up Defender Guard',"$sys\svchost.exe -k x",'D:\x\a.dll',$false,'','Careful','named like security software, inside svchost.exe, can''t be stopped'),
        @('Made-up Defender Guard',"$sys\svchost.exe -k x",'D:\x\a.dll',$false,'Bitdefender SRL','Keep','the same, signed by a maker of security software'),
        @('Made-up Defender Guard','D:\x\a.exe','',$false,'','Careful','named like security software, can''t be stopped'),
        @('Made-up Audio Service','D:\x\a.exe','',$false,'Dolby Laboratories, Inc.','Keep','that can''t be stopped, signed by a maker of hardware YUMRAM knows','Dolby Laboratories'),
        @('Made-up Audio Service','D:\x\a.exe','',$false,'Microsoft Windows Hardware Compatibility Publisher','Your call','that can''t be stopped, with nothing but Microsoft''s signature for drivers','Dolby Laboratories'),
        @('Realtek Made-up Service','D:\x\a.exe','',$false,'Microsoft Windows Hardware Compatibility Publisher','Your call','the same, and it names Realtek','Realtek Semiconductor'),
        @('Made-up Audio Service',"$sys\DriverStore\FileRepository\a.inf_amd64_1\a.exe",'',$false,'Microsoft Windows Hardware Compatibility Publisher','Keep','the same signature, in Windows'' own driver folder','Realtek Semiconductor'),
        @('AMD Crash Defender Service',"$sys\DriverStore\FileRepository\a.inf_amd64_1\a.exe",'',$false,'Microsoft Windows Hardware Compatibility Publisher','Keep','the same, with a name like security software','Advanced Micro Devices, Inc.'),
        @('X Audio Driver','D:\x\a.exe','',$false,'X Audio GmbH','Your call','that calls itself a driver, signed by a maker YUMRAM doesn''t know','X Audio GmbH'),
        @('Made-up thing',"$sys\svchost.exe -k x",'',$true,'','Careful','inside svchost.exe without a file of its own'))){
        $script:Co=$(if($c.Count -gt 7){$c[7]}else{'HP Inc.'}); $script:Shown=$c[0]; $script:Cmd=$c[1]; $script:Dll=$c[2]; $script:Stops=$c[3]; $script:By=@{}; $script:By["$sys\svchost.exe".ToLowerInvariant()]='Microsoft Windows Publisher'
        if($c[4]){ $script:By[$(if($c[2]){$c[2]}else{$c[1]}).ToLowerInvariant()]=$c[4] }
        $rows=@(Get-YumScannerServiceRows); Assert-That ($rows.Count -eq 1) ('One service: {0}' -f $rows.Count); $x=$rows[0]
        $x|Add-Member -NotePropertyName ScanRisk -NotePropertyValue ([string]$x.Risk) -Force; Limit-YumMicrosoftAdvice -Record $x
        $say=(Get-YumRecordAdvice -Record $x).Label; Assert-That ($say -eq $c[5]) ('A service {0}: "{1}", expected "{2}" ({3})' -f $c[6],$say,$c[5],$x.Reason)
        # Saved as "Keep" by 5.29.0 and not running when this version looks for the first time.
        $old=[pscustomobject]@{Source='Service';Name=$c[0];Path=$c[1];Publisher=$script:Co;Risk='Protected';Category='Services';ManualOverride=$false;Reason='Saved earlier; not running or installed right now.'}
        $did=Repair-YumSavedPart -Saved $old -ServiceNames @{$c[0]='madeup'}; Assert-That ($did -eq $(if($c[5] -eq 'Keep'){'Stays'}else{'Drop'})) ('Saved and not running, {0}: {1}' -f $c[6],$did)
        $old.ManualOverride=$true; Assert-That ((Repair-YumSavedPart -Saved $old -ServiceNames @{$c[0]='madeup'}) -eq 'Stays') 'What the person chose stays.'
    }
    # Q-159: Windows hides from an ordinary user which file these two are made of ('?'). For any other service, hiding it is no proof.
    $script:By=@{}; $script:By["$sys\svchost.exe".ToLowerInvariant()]='Microsoft Windows Publisher'; $script:Dll='?'; $script:Stops=$true; $script:Shown='Made-up name'
    foreach($c in @(@('nsi',"$sys\svchost.exe -k LocalService -p",'Keep'),@('lmhosts',"$sys\svchost.exe -k LocalServiceNetworkRestricted -p",'Keep'),@('madeup',"$sys\svchost.exe -k LocalService -p",'Careful'),@('nsi',"$sys\cmd.exe /c D:\x\a.exe",'Careful'))){
        $script:Svc=$c[0]; $script:Cmd=$c[1]; $x=@(Get-YumScannerServiceRows)[0]; $x|Add-Member -NotePropertyName ScanRisk -NotePropertyValue ([string]$x.Risk) -Force; Limit-YumMicrosoftAdvice -Record $x
        $say=(Get-YumRecordAdvice -Record $x).Label; Assert-That ($say -eq $c[2]) ('Its file can''t be read, {0}, {1}: "{2}"' -f $c[0],$c[1],$say)
    }
    # A program that isn't running; a game never says "Keep" by itself, so it stays.
    # D-047, addenda 8 and 9: a valid signature of somebody isn't enough, it has to be the maker's.
    foreach($c in @(@('D:\x\tool.exe','','Apps','Drop'),@('D:\x\tool.exe','Somebody','Apps','Drop'),@('D:\x\tool.exe','Intel Corporation','Apps','Stays'),@('D:\x\tool.exe','','Games / Gaming','Stays'),
        @("$pf\NVIDIA QaTest\tool.exe",'Somebody','Apps','Drop','Somebody'),@("$pf\NVIDIA QaTest\tool.exe",'NVIDIA Corporation','Apps','Stays','Somebody'),@('D:\x\tool.exe','Somebody','Apps','Drop','Somebody'),@('D:\x\tool.exe','Synaptics Incorporated','Drivers / Hardware','Stays','Synaptics Incorporated'),@('D:\x\tool.exe','X Audio GmbH','Drivers / Hardware','Drop','X Audio GmbH'),@('D:\x\tool.exe','Dell Inc','Drivers / Hardware','Drop'))){   # the last one says it's Intel's
        $script:By=@{}; if($c[1]){ $script:By[$c[0]]=$c[1] }
        $did=Repair-YumSavedPart -Saved ([pscustomobject]@{Source='Process';Name='tool';Path=$c[0];Publisher=$(if($c.Count -gt 4){$c[4]}else{'Intel Corporation'});Risk='Protected';Category=$c[2];ManualOverride=$false;Reason='x'}); Assert-That ($did -eq $c[3]) ('A saved program, {0} {1}: {2}' -f $c[1],$c[2],$did)
    }
    $old=[pscustomobject]@{Source='App';Name='x';Path='';Publisher='x';Risk='Protected';Category='Apps';ManualOverride=$false}; Assert-That ((Repair-YumSavedPart -Saved $old) -eq 'Stays') 'Store apps have a rule of their own.'
}finally{ foreach($f in $was.Keys){ Set-Item "function:script:$f" -Value $was[$f] }; Remove-Item function:Get-CimInstance,function:Get-Service -ErrorAction SilentlyContinue }
Assert-That ((Get-YumServiceOwnFile -ServiceName 'EventLog' -Path "$sys\svchost.exe -k LocalServiceNetworkRestricted -p") -match '(?i)\\wevtsvc\.dll$') 'The real thing: the file of a service inside svchost.exe.'
Assert-That (-not (Test-YumSavedKeepShown -Saved ([pscustomobject]@{Source='Service';Name='YUMRAM test, no service';Path='D:\x\none.exe';Publisher='Microsoft Corporation'}))) 'A service that is gone, with a file that is gone: nothing shows it.'

# D-047, addendum 8: in a folder named after a hardware maker, signed by somebody else. The label changes, automatic care doesn't.
$at="$pf\NVIDIA QaTest\tool.exe"
$s=Test-YumScannerProtectedProcess -Name 'tool' -Path $at -Company 'Somebody' -ProcessId 999999 -ForegroundPid 0 -GamePid 0 -Signature 'Valid' -Signer 'Somebody'
Assert-That (-not $s.Protected -and $s.Unproven -and $s.SignedBy -eq 'Somebody') 'The scan: not shown to be NVIDIA''s.'
$x=& $rec @{Name='tool';Path=$at;Publisher='Somebody';ScanRisk='Review';ClaimUnproven=$true;FileSigned=$true}; Assert-That ((Get-YumRecordAdvice -Record $x).Label -eq 'Your call') 'It says "Your call".'
Assert-That (-not (Test-YumSavedAnswerFits -Record $x -Saved (& $rec @{Name='tool';Path=$at;Risk='Protected';Category='Drivers / Hardware'}))) 'While it runs, a saved "Keep" doesn''t replace that.'
$was=(Get-Item function:Test-YumProtectedProcess).ScriptBlock
try{
    Set-Item function:script:Test-YumProtectedProcess -Value { $false }
    foreach($dir in 'NVIDIA QaTest','NVIDIA Corporation','AMD','Intel','Realtek','Logitech'){ foreach($c in 'Valid','NotSigned','Unknown'){
        $r=Get-YumIntelligenceClassification -Process ([pscustomobject]@{ProcessName='tool';Id=999999}) -Identity ([pscustomobject]@{Path="$pf\$dir\tool.exe";Company='Somebody';Publisher='Somebody';Product='';Signature=$c})
        Assert-That ($r.Risk -eq 'Protected' -and $r.Recommendation -eq 'Never manage automatically') ('Automatic care and Free RAM now leave it alone, {0}, signature {1}: {2}' -f $dir,$c,$r.Risk)
    } }
    $r=Get-YumIntelligenceClassification -Process ([pscustomobject]@{ProcessName='tool';Id=999999}) -Identity ([pscustomobject]@{Path="$pf\Somebody\tool.exe";Company='Somebody';Publisher='Somebody';Product='';Signature='Valid'}); Assert-That ($r.Risk -ne 'Protected') 'The test can tell: in an ordinary folder it isn''t protected.'
}finally{ Set-Item function:script:Test-YumProtectedProcess -Value $was }

# 4c. Q-154: "Not identified" and "Identified" side by side. The cell of the list is built from the page's own XAML.
Add-Type -AssemblyName PresentationFramework
$cell=[regex]::Match($xaml,'(?s)<DataTemplate>(?:(?!<DataTemplate>).)*?x:Name="StText".*?</DataTemplate>').Value; Assert-That ($cell.Length -gt 200) 'The "Checked?" column is there.'
$cell=[Windows.Markup.XamlReader]::Parse($cell.Replace('<DataTemplate>','<DataTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">'))
foreach($c in @(@('Organized','Review','Identified'),@('Organized','Protected','Identified'),@('Organized','Unknown','Not identified'),@('Unknown','Unknown','Not identified'),@('Review','Unknown','Not looked up yet'),@('Researching','Unknown','Checking now'),@('Research Error','Unknown','Will retry'))){
    $x=& $rec @{Source='Startup';ResearchStatus=$c[0];Risk=$c[1]}
    $show=New-Object Windows.Controls.ContentPresenter; $show.ContentTemplate=$cell; $show.Content=$x; $show.Measure((New-Object Windows.Size 400,40)); $show.Arrange((New-Object Windows.Rect 0,0,400,40)); $show.UpdateLayout()
    $say=[string]$cell.FindName('StText',$show).Text; Assert-That ($say -ceq $c[2]) ('{0}, {1}: the list says "{2}"' -f $c[0],$c[1],$say)
    Assert-That ((Test-YumLookupIdentified -Record $x) -eq ($c[2] -ceq 'Identified')) ('{0}, {1}: the counter and the filter agree with the list' -f $c[0],$c[1])
}
Assert-That ((Format-YumResearchSummary -Record (& $rec @{ResearchStatus='Organized';Risk='Unknown'})) -match '^Lookup: Could not be identified' -and (Format-YumResearchSummary -Record (& $rec @{ResearchStatus='Organized'})) -match '^Lookup: Identified') 'The panel says the same.'

# 5. "What's running".
foreach($c in @(@('Game',$true,'Your call'),@('Game',$false,'Careful'),@('App',$true,'Your call'),@('App',$false,'Your call'),@('Background',$true,'Your call'),@('Windows',$false,'Keep'),@('Security',$false,'Keep'),@('Hardware',$false,'Keep'),@('Unknown',$true,'Careful'))){
    $say=(Get-YumKindAdvice -Kind $c[0] -Name 'thing' -Path 'D:\x\thing.exe' -Company 'Somebody' -Signed $c[1]).Label; Assert-That ($say -eq $c[2]) ('What''s running, {0}, signed {1}: "{2}"' -f $c[0],$c[1],$say)
}
foreach($c in @(@('App','thing','Careful'),@('Background','AsusSoftwareManager','Careful'),@('Windows','thing','Keep'))){ $say=(Get-YumKindAdvice -Kind $c[0] -Name $c[1] -Path 'D:\x\thing.exe' -Company 'Somebody' -NotSigned $true).Label; Assert-That ($say -eq $c[2]) ('What''s running, {0}, its file not signed: "{1}"' -f $c[1],$say) }
# Q-153: "Keep" needs the maker's signature here too; Program Files alone shows nothing.
foreach($c in @(@('Hardware','voicemeeter',@{NotSigned=$true},'Careful'),@('Hardware','voicemeeter',@{Unread=$true},'Careful'),@('Hardware','voicemeeter',@{Signed=$true;Signer='Somebody Ltd'},'Careful'),@('Hardware','voicemeeter',@{Signed=$true;Signer='Vincent Burel'},'Keep'),
    @('Hardware','lghub',@{Signed=$true;Signer='Somebody Ltd'},'Careful'),@('Hardware','lghub',@{Signed=$true;Signer='Logitech Inc'},'Keep'),@('Hardware','lghub',@{NotSigned=$true},'Careful'),@('Security','thing',@{NotSigned=$true},'Careful'),@('Windows','thing',@{Unread=$true},'Keep'))){
    $a=$c[2]; $say=(Get-YumKindAdvice -Kind $c[0] -Name $c[1] -Path "$pf\Maker\$($c[1]).exe" -Company 'Somebody' @a).Label; Assert-That ($say -eq $c[3]) ('What''s running, {0} in Program Files, {1}: "{2}"' -f $c[1],(@($a.Keys) -join ' '),$say)
}
Assert-That ((Get-YumKindAdvice -Kind 'Security' -Name 'MsMpEng' -Path "$([Environment]::GetFolderPath('CommonApplicationData'))\Microsoft\Windows Defender\Platform\4\MsMpEng.exe" -Unread $true).Label -eq 'Keep') 'Defender''s own folder: Windows closes it to everybody.'
# A Store package: Windows checked the whole package, its files often have no signature of their own.
$store=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'WindowsApps\Some.App_1.0_x64__abcdefghjkmnp\app.exe'
Assert-That ((Test-YumFileIdentified -Path 'D:\x\a.exe' -Status 'Valid') -and (Test-YumFileIdentified -Path $store -Status 'NotSigned')) 'Signed, or in a Store package: identified.'
Assert-That (-not (Test-YumFileIdentified -Path $store -Status 'HashMismatch') -and -not (Test-YumFileIdentified -Path 'D:\WindowsApps\Some.App\app.exe' -Status 'NotSigned') -and -not (Test-YumFileIdentified -Path 'D:\x\a.exe' -Status 'NotSigned')) 'A changed file, a folder with that name elsewhere, no signature: not identified.'
$say={ param($Kind) (Get-YumProcessExplanation -Name 'thing' -Description 'Thing' -Company 'Somebody' -Path 'D:\x\thing.exe' -Kind $Kind -Protected $false -MemoryMB 10 -Shown 'Yes').Safe }
Assert-That ((& $say 'App') -ceq 'Only if you know it and don''t need it right now. Save your work first, then close it the normal way.' -and (& $say 'Background') -ceq 'Only if you know what it is. The app it belongs to may stop working properly until it''s started again.') 'Can I close it?'

# 6. The label only: automatic care and Free RAM leave the same programs alone as before (condition a). They look at the running
#    program itself, never at the list's label.
$id={ param($Path,$By) [pscustomobject]@{Path=$Path;Company=$By;Publisher=$By;Product='';Signature='Valid'} }
$proc={ param($Name,[int]$Id=4242) [pscustomobject]@{ProcessName=$Name;Id=$Id} }
$real=Get-Process -Id $PID
Assert-That (Test-YumProtectedProcess -Process $real -ForegroundPid $PID -GamePid 0) 'The program in front is left alone.'
Assert-That (Test-YumProtectedProcess -Process $real -ForegroundPid 0 -GamePid $PID) 'The game being played is left alone.'
$protWas=${function:Test-YumProtectedProcess}
try{
    Set-Item function:script:Test-YumProtectedProcess -Value { $false }   # so that only the game rules answer below
    foreach($c in @(@('thing','D:\Games\thing.exe'),@('thing','D:\SteamLibrary\steamapps\common\Thing\thing.exe'),@('EADesktop','D:\x\EADesktop.exe'),@(([string](@($script:Yum.Config.KnownGames)[0]) -replace '\.exe$',''),'D:\x\a.exe'))){
        $cls=Get-YumIntelligenceClassification -Process (& $proc $c[0]) -Identity (& $id $c[1] 'Somebody') -Cpu 0 -MemoryMB 900
        Assert-That ($cls.Risk -eq 'Protected') ('{0} at {1}: {2}, {3}' -f $c[0],$c[1],$cls.Risk,$cls.Category)
    }
}finally{ Set-Item function:script:Test-YumProtectedProcess -Value $protWas }
foreach($f in 'Core\Safety.ps1','Core\MemoryReclaim.ps1','Core\Intelligence.ps1'){
    $src=[IO.File]::ReadAllText((Join-Path $root $f)); Assert-That ($src -notmatch 'Get-YumRecordAdvice|Get-YumAdviceCase|Get-YumKindAdvice|AdviceLabel') ('{0} doesn''t read the label.' -f $f)
}
# 6b. D-047, addenda 13 and 15: which maker's signature confirms a "Keep" that a look-up found. Read from the signature, never from a name.
foreach($c in @(@('Synaptics Incorporated',$true),@('CN="Dell Technologies Inc.", O="Dell Technologies Inc.", L=Round Rock, S=Texas, C=US',$true),@('HP Inc.',$true),@('Hewlett-Packard Company',$true),@('ELAN Microelectronics Corp.',$true),@('Micro-Star International CO., LTD.',$true),
    @('Microsoft Windows Hardware Compatibility Publisher',$true),@('CN=Microsoft Windows Hardware Compatibility Publisher, O=Microsoft Corporation, L=Redmond, S=Washington, C=US',$true),@('Microsoft Windows Hardware Compatibility Something',$false),@('X Microsoft Windows Hardware Compatibility Publisher',$false),@('CN=Somebody, O=Microsoft Windows Hardware Compatibility Publisher',$false),@('X Audio GmbH',$false),@('Elan Travel Ltd',$false),@('Cirrus Tours',$false),@('Dellwood Software',$false),@('CN=Somebody, O=Somebody, L=Intel Street',$false),@('Microsoft Corporation',$false),@('',$false))){
    Assert-That ((Test-YumMakerSigned -Signature 'Valid' -Signer $c[0]) -eq $c[1]) ('Signed by "{0}": a maker YUMRAM knows {1}' -f $c[0],$c[1]); Assert-That (-not (Test-YumMakerSigned -Signature 'NotSigned' -Signer $c[0])) 'Without a valid signature it shows nothing.'
}
foreach($c in @(@('Dolby Laboratories, Inc.',$false,'Keep'),@('X Audio GmbH',$false,'Your call'),@('Dell Inc',$true,'Your call'))){   # the last one says it's another maker's
    $x=& $rec @{Name='X Audio Driver';ScanRisk='Review';ClaimUnproven=$c[1]}; $x.PSObject.Properties.Remove('MicrosoftSigned'); Set-YumMicrosoftSigned -Record $x -Info ([pscustomobject]@{Signature='Valid';Signer=$c[0]})
    Assert-That ((Get-YumRecordAdvice -Record $x).Label -eq 'Your call') ('{0}: the signature alone doesn''t make a "Keep".' -f $c[0])
    $x.Risk='Protected'; $x.Category='Drivers / Hardware'; Limit-YumMicrosoftAdvice -Record $x; $say=(Get-YumRecordAdvice -Record $x).Label; Assert-That ($say -eq $c[2]) ('After a look-up that says "driver", signed by {0}: "{1}"' -f $c[0],$say)
}

# 6d. D-047, addendum 16: Microsoft's signature for drivers of other makers confirms a "Keep" that the guide or a look-up found. It
# never makes one, neither in a scan nor for what an older version saved by the thing's own word.
$whcp='Microsoft Windows Hardware Compatibility Publisher'; $found=@('Hardware maker''s driver package'); $was=(Get-Item function:Get-YumFileProof).ScriptBlock
try{
    Set-Item function:script:Get-YumFileProof -Value { param([string]$Path) [pscustomobject]@{Status='Valid';By=$whcp} }
    foreach($c in @(@($found,'','Keep'),@(@(),'Realtek audio','Keep'),@(@(),'','Your call'),@(@('Existing protected classification','Valid Authenticode signature'),'','Your call'))){
        foreach($src in 'Process','Service'){
            $what='{0}, sources "{1}", guide "{2}"' -f $src,($c[0] -join ', '),$c[1]
            $new={ $o=& $rec @{Source=$src;Name='Made-up thing';Publisher='Realtek Semiconductor';ScanRisk='Review';FileSigned=$true;ClaimUnproven=$false}; if($src -eq 'Service'){ $o|Add-Member -NotePropertyName MakerShown -NotePropertyValue $true; $o|Add-Member -NotePropertyName DriverOnly -NotePropertyValue $true }
                $o.PSObject.Properties.Remove('MicrosoftSigned'); Set-YumMicrosoftSigned -Record $o -Info ([pscustomobject]@{Signature='Valid';Signer=$whcp}); $o }
            $x=& $new; Assert-That ((Get-YumRecordAdvice -Record $x).Label -eq 'Your call' -and $x.DriverOnly -and $x.MakerShown) ('The scan alone, {0}' -f $what)
            $old=& $rec @{Source=$src;Name='Made-up thing';Publisher='Realtek Semiconductor';Risk='Protected';Category='Drivers / Hardware';ResearchSources=$c[0];KnownApp=$c[1]}
            Assert-That ((Test-YumSavedAnswerFits -Record $x -Saved $old) -eq ($c[2] -eq 'Keep')) ('It runs and was saved as "Keep", {0}' -f $what)
            Assert-That ((Repair-YumSavedPart -Saved $old -ServiceNames @{'Made-up thing'='madeup'}) -eq $(if($c[2] -eq 'Keep'){'Stays'}else{'Drop'})) ('It doesn''t run and was saved as "Keep", {0}' -f $what)
            $x.Risk='Protected'; $x.Category='Drivers / Hardware'; $x|Add-Member -NotePropertyName ResearchSources -NotePropertyValue $c[0] -Force; $x|Add-Member -NotePropertyName KnownApp -NotePropertyValue $c[1] -Force
            Limit-YumMicrosoftAdvice -Record $x; $say=(Get-YumRecordAdvice -Record $x).Label; Assert-That ($say -eq $c[2]) ('Looked up, {0}: "{1}"' -f $what,$say)
            Assert-That ((Test-YumKeepFound -Record $old) -eq ($c[2] -eq 'Keep')) ('Found by the guide or a look-up? {0}' -f $what)
        }
    }
}finally{ Set-Item function:script:Get-YumFileProof -Value $was }
foreach($c in @(@("$sys\DriverStore\FileRepository\a.inf_amd64_1\a.exe",$false),@('D:\x\a.exe',$true))){ $x=& $rec @{Path=$c[0]}; $x.PSObject.Properties.Remove('MicrosoftSigned'); Set-YumMicrosoftSigned -Record $x -Info ([pscustomobject]@{Signature='Valid';Signer=$whcp}); Assert-That ([bool]$x.DriverOnly -eq $c[1]) ('Only the signature shows it, {0}: {1}' -f $c[0],$x.DriverOnly) }
$protWas=${function:Test-YumProtectedProcess}
try{ Set-Item function:script:Test-YumProtectedProcess -Value { $false }
    $r=Get-YumIntelligenceClassification -Process ([pscustomobject]@{ProcessName='rtk';Id=999999}) -Identity ([pscustomobject]@{Path='D:\x\rtk.exe';Company='Realtek Semiconductor';Publisher='Realtek Semiconductor';Product='';Signature='Valid'}); Assert-That ($r.Risk -eq 'Protected') 'Automatic care and Free RAM now still leave Realtek''s program alone.'
}finally{ Set-Item function:script:Test-YumProtectedProcess -Value $protWas }

# 6c. Q-157 and Q-158 (D-047, addendum 14): what "Keep" rests on, in the panel and in the column "Checked?".
$byEntry='By its name and maker, Windows, a device or other programs need this. YUMRAM takes that from Windows'' list of installed programs and hasn''t checked it. Keep it installed if you aren''t sure.'
$byWindows='Part of Windows, your security or your hardware. Automatic care and Free RAM now leave it alone.'; $needed='Needed for your devices or the PC to work normally.'; $hidden=' YUMRAM couldn''t see this program''s file, so it goes by the name only. That''s normal for many parts of Windows.'
foreach($c in @(@(@{Source='Program'},$byEntry,'By its name'),@(@{Source='Program';Advice='Keep'},$byEntry,'By its name'),@(@{Source='Program';Advice='Keep';EntryShown=$true},$needed,'Identified'),@(@{Source='Program';ManualOverride=$true},$byWindows,'Identified'),
    @(@{Source='Service'},$byWindows,'Identified'),@(@{Source='Process'},$byWindows,'Identified'),@(@{Source='App'},$byWindows,'Identified'),@(@{Source='Process';Path=''},($byWindows+$hidden),'Identified'),
    @(@{Source='Process';Path='';ResearchSources=@('Protected Windows process: C:\WINDOWS\System32\WUDFHost.exe, signed by Microsoft (Windows folder)')},$byWindows,'Identified'),@(@{Source='Process';Path='';ResearchSources=@('Known Windows system identity')},($byWindows+$hidden),'Identified'),
    @(@{Source='Process';Path='';ManualOverride=$true},$byWindows,'Identified'))){
    $h=@{Risk='Protected';Category='Protected';Publisher='x';ResearchStatus='Organized'}; foreach($k in $c[0].Keys){ $h[$k]=$c[0][$k] }; $x=& $rec $h; $what=($c[0].Keys | Sort-Object | ForEach-Object { '{0}={1}' -f $_,$c[0][$_] }) -join ', '
    $a=Get-YumRecordAdvice -Record $x; Assert-That ($a.Label -eq 'Keep' -and $a.Why -ceq $c[1]) ('{0}: "{1}", {2}' -f $what,$a.Label,$a.Why)
    Assert-That ((Get-YumKeepText -Record $x -Text $byWindows).Length -gt 0 -and (Test-YumKeepByEntry -Record $x) -eq ($c[1] -ceq $byEntry)) ('By its own entry? {0}' -f $what)
    foreach($n in 'ResearchConfidence','IdentityConfidence'){ $x|Add-Member -NotePropertyName $n -NotePropertyValue 95 -Force }; $x|Add-Member -NotePropertyName IdentityState -NotePropertyValue 'Identified' -Force; $mine=($c[1] -ceq $byEntry)
    $say=Format-YumResearchSummary -Record $x; Assert-That ($say -ceq $(if($mine){'Lookup: By its name, not checked'}else{"Lookup: Identified`nHow sure YUMRAM is: 95%"})) ('The card "Lookup", {0}: "{1}"' -f $what,$say)
    $say=Get-YumIdentityText -Record $x; Assert-That ($say -ceq $(if($mine){'Identity: By its name, not checked'}else{'Identity: Identified (95% confidence)'})) ('"Details", {0}: "{1}"' -f $what,$say)
    $x.ResearchStatus='Review'; $say=Format-YumResearchSummary -Record $x; Assert-That ($say -ceq $(if($mine){'Lookup: Not looked up yet'}else{"Lookup: Not looked up yet`nHow sure YUMRAM is: 95%"})) ('Not looked up yet, {0}: "{1}"' -f $what,$say); $x.ResearchStatus='Organized'
    Set-YumAdviceLabel -Records @($x); Assert-That ([bool]$x.KeepByName -eq (Test-YumKeepByName -Record $x)) 'The column and the panel ask the same.'; $show=New-Object Windows.Controls.ContentPresenter; $show.ContentTemplate=$cell; $show.Content=$x; $show.Measure((New-Object Windows.Size 400,40)); $show.Arrange((New-Object Windows.Rect 0,0,400,40)); $show.UpdateLayout()
    $say=[string]$cell.FindName('StText',$show).Text; Assert-That ($say -ceq $c[2]) ('The column "Checked?", {0}: "{1}"' -f $what,$say)
}
$x=& $rec @{Source='Program';Risk='Review'}; Set-YumAdviceLabel -Records @($x); Assert-That (-not $x.KeepByName) 'Only "Keep" says so.'
$x=& $rec @{Source='Program';ResearchStatus='Organized';ResearchConfidence=95}; Assert-That ((Format-YumResearchSummary -Record $x) -ceq "Lookup: Identified`nHow sure YUMRAM is: 95%") 'An installed program that says "Your call": as before.'
Assert-That ([IO.File]::ReadAllText((Join-Path $root 'UI\Dialogs.ps1')).Contains('(Get-YumIdentityText -Record $r),$signature')) '"Details" shows this line.'
Assert-That ([IO.File]::ReadAllText((Join-Path $root 'UI\Dialogs.ps1')).Contains('if(Test-YumKeepByEntry -Record $r){''By its name, something that Windows, a device or other programs use.''}')) '"What is it for?" doesn''t sound as if it was checked.'
foreach($x in @(Get-YumScannerProgramRows | Where-Object { $_.EntryShown })){ Assert-That ($x.Scope -eq 'User') ('{0}: only the file of an entry for one user is looked at.' -f $x.Name) }

# 7. Q-156 (D-047, addendum 11): the line under the name says when something is only shown from the saved list, and changes back.
$tree=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'UI\Dialogs.ps1'),[ref]$null,[ref]$null)
. ([scriptblock]::Create($tree.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-YumRecordKindText' },$true).Extent.Text))
$before=[pscustomobject]@{ProcessCount=0;ServiceCount=0}; $after=[pscustomobject]@{ProcessCount=250;ServiceCount=120}; $full=[pscustomobject]@{ProcessCount=[math]::Max(500,[int]$script:Yum.Config.ScannerMaxItems);ServiceCount=120}
foreach($c in @(@('Process',$false,$after,'Not running now, saved answer'),@('Service',$false,$after,'Windows service, not running now, saved answer'),@('Process',$true,$after,'Running program'),@('Service',$true,$after,'Windows service (runs in the background)'),
    @('Process',$false,$before,'Program, saved answer'),@('Service',$false,$before,'Windows service, saved answer'),@('Process',$false,$full,'Program, saved answer'),@('Service',$false,[pscustomobject]@{ProcessCount=250;ServiceCount=$full.ProcessCount},'Windows service, saved answer'),@('Process',$false,$null,'Program, saved answer'),@('Process',$true,$full,'Running program'),
    @('App',$false,$after,'Store app'),@('Program',$false,$after,'Installed program'),@('Startup',$false,$after,'Starts with Windows'))){
    $x=Get-YumRecordKindText -Record (& $rec @{Source=$c[0];Live=$c[1]}) -Data $c[2]; Assert-That ($x -ceq $c[3]) ('{0}, running {1}: "{2}", expected "{3}"' -f $c[0],$c[1],$x,$c[3])
}
$x=& $rec @{Live=$false}; Assert-That ((Get-YumRecordKindText -Record $x -Data $after) -ceq 'Not running now, saved answer') 'Not running.'
$x.Live=$true; Assert-That ((Get-YumRecordKindText -Record $x -Data $after) -ceq 'Running program') 'It runs and the page has scanned again: as before.'
Assert-That ([IO.File]::ReadAllText((Join-Path $root 'UI\Dialogs.ps1')).Contains('$srcWord=[string](Get-YumRecordKindText -Record $r -Data $State[''Data''])')) 'The panel shows this line.'
Write-Host ('AdviceLabelsTest passed: {0} cases; {1} things on this PC, none "Turn off is fine" by itself.' -f $cases.Count,$scan.Records.Count)
