#requires -Version 5.1
# 5.29.3 (Q-095): a program's own word ("Intel" as its company, a file called svchost.exe, "ESET" inside "Reset") doesn't make
# it "Keep, 98 % sure". Real parts of Windows, security and hardware software stay protected. Reads this PC, changes nothing;
# the made-up programs exist only as text.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'App\Bootstrap.ps1')
Initialize-YumConfig
. (Join-Path $root 'Core\Research.ps1')
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
$win=$env:SystemRoot

# 1. Paths as Windows writes them.
Assert-That ((Get-YumPlainPath -Path '"C:\A b\x.exe" -k') -like 'C:\A b\x.exe*') 'Quotes go.'
Assert-That ((Get-YumPlainPath -Path '\??\C:\x.sys') -eq 'C:\x.sys') 'The \??\ form.'
Assert-That ((Get-YumPlainPath -Path '\SystemRoot\System32\drivers\a.sys') -eq "$win\System32\drivers\a.sys") 'The \SystemRoot form.'
Assert-That ((Get-YumPlainPath -Path 'system32\drivers\a.sys') -eq "$win\system32\drivers\a.sys") 'The short system32 form.'
Assert-That ((Get-YumPlainPath -Path '') -eq '') 'No path.'

foreach($c in @(@("$win\explorer.exe",'Windows'),@("$win\System32\svchost.exe -k netsvcs",'Windows'),@("$win\Temp\a.exe",''),@("$win\System32\drivers\a.sys",'Drivers'),@("$win\System32\drivers\DriverData\a.sys",''),@('C:\Program Files\A\a.exe','Programs'),@('D:\Program Files\A\a.exe',''),@('D:\Windows\System32\svchost.exe',''),@('',''))){
    $r=Get-YumPartPlace -Path $c[0]; Assert-That ([string]$r.Place -eq $c[1]) ('{0}: "{1}", got "{2}"' -f $c[0],$c[1],$r.Place) }
Assert-That ((Test-YumKnownAppShown -Label 'Bloxstrap' -Signature 'Valid' -Signer 'Anyone') -and -not (Test-YumKnownAppShown -Label 'ASUS Touchpad' -Signature 'Valid' -Signer 'Anyone')) 'The guide names the maker: that one has to have signed it.'

# 2. Claims: name, path, company, signature, signer -> kind, proven.
$cases=@(
    # what QA found
    @('tool','C:\Users\a\AppData\Roaming\tool.exe','Intel Corporation','NotSigned','','Hardware',$false),
    @('tool','D:\x\tool.exe','NVIDIA','NotSigned','','Hardware',$false),
    @('tool','D:\x\tool.exe','AMD','HashMismatch','Advanced Micro Devices Inc.','Hardware',$false),
    @('tool','D:\x\tool.exe','Intel','NotTrusted','Intel Corporation','Hardware',$false),
    @('Reset','D:\x\Reset.exe','Somebody','NotSigned','','',$false),
    @('FactoryReset','D:\x\FactoryReset.exe','','Valid','Somebody Ltd','',$false),
    @('Preset','D:\Preset\Preset.exe','Somebody','NotSigned','','',$false),
    @('esetup','D:\x\esetup.exe','Somebody','NotSigned','','',$false),
    # part of another word
    @('tool','D:\x\tool.exe','Intelligent Systems','NotSigned','','',$false),
    @('tool','D:\x\tool.exe','Adamdale','NotSigned','','',$false),
    @('tool','C:\Program Files\Intelligent Tools\tool.exe','','NotSigned','','',$false),
    # signed by somebody else
    @('tool','D:\x\tool.exe','Intel','Valid','Somebody Ltd','Hardware',$false),
    @('tool','D:\x\tool.exe','Intel','Valid','CN=Somebody Ltd, O=Somebody Ltd, L=Intel City, C=US','Hardware',$false),
    # real ones
    @('igfx','D:\x\igfx.exe','Intel Corporation','Valid','Intel Corporation','Hardware',$true),
    @('igfx','D:\x\igfx.exe','Intel Corporation','Valid','CN=Intel(R) Software, O=Intel Corporation, C=US','Hardware',$true),
    @('rtk','D:\x\rtk.exe','Realtek Semiconductor','Valid','Microsoft Windows Hardware Compatibility Publisher','Hardware',$true,$true),
    @('rtk','D:\x\rtk.exe','Realtek Semiconductor','Valid','Microsoft Windows Hardware Compatibility Something','Hardware',$false),
    @('rtk','D:\x\rtk.exe','Realtek Semiconductor','Valid','Microsoft Windows Third Party Application Component','Hardware',$false),
    @('Sentinel','D:\x\Sentinel.exe','','Valid','Microsoft Windows Hardware Compatibility Publisher','Security',$true,$true),
    @('Sentinel','D:\x\Sentinel.exe','','Valid','Microsoft Windows Hardware Compatibility Something','Security',$false),
    @('rtk',"$win\System32\DriverStore\FileRepository\a.inf_amd64_1\rtk.exe",'Realtek Semiconductor','Valid','Microsoft Windows Hardware Compatibility Publisher','Hardware',$true),
    @('AMD Crash Defender Service',"$win\System32\DriverStore\FileRepository\a.inf_amd64_1\amdfendrsr.exe",'Advanced Micro Devices, Inc.','Valid','Microsoft Windows Hardware Compatibility Publisher','Security',$true),
    @('radeon','C:\Program Files\AMD\CNext\CNext\radeon.exe','','Valid','Advanced Micro Devices Inc.','Hardware',$true),
    @('nvc','C:\Program Files\NVIDIA Corporation\NvContainer\nvc.exe','NVIDIA Corporation','Valid','NVIDIA Corporation','Hardware',$true),
    # Q-153: a maker's folder in Program Files alone
    @('radeon','C:\Program Files\AMD\CNext\CNext\radeon.exe','','NotSigned','','Hardware',$false),
    @('nvc','C:\Program Files\NVIDIA Corporation\NvContainer\nvc.exe','NVIDIA Corporation','Unknown','','Hardware',$false),
    @('nvc','C:\Program Files\NVIDIA Corporation\NvContainer\nvc.exe','','Valid','Somebody Ltd','Hardware',$false),
    @('lghub','D:\LGHUB\lghub.exe','','Valid','Logitech Inc','Hardware',$true),
    @('drv',"$win\System32\DriverStore\FileRepository\a.inf_amd64_1\drv.exe",'','Valid','Microsoft Windows','Hardware',$true),
    # security software
    @('MsMpEng','D:\x\MsMpEng.exe','Microsoft Corporation','NotSigned','','Security',$false),
    @('MsMpEng','C:\ProgramData\Microsoft\Windows Defender\Platform\4.18\MsMpEng.exe','Microsoft Corporation','Valid','Microsoft Windows Publisher','Security',$true),
    @('MpDefenderCoreService','C:\ProgramData\Microsoft\Windows Defender\Platform\4.18\MpDefenderCoreService.exe','Microsoft Corporation','Valid','Microsoft Corporation','Security',$true),
    @('AVGUI','C:\Program Files\AVG\Antivirus\AVGUI.exe','Gen Digital Inc.','Valid','Gen Digital Inc.','Security',$true),
    @('ESETOnlineScanner','D:\x\ESETOnlineScanner.exe','ESET','Valid','ESET, spol. s r.o.','Security',$true),
    @('mbam','D:\x\Malwarebytes.exe','Malwarebytes','Valid','Malwarebytes Inc.','',$false),
    # Windows' own names
    @('svchost','C:\Users\a\AppData\Local\svchost.exe','Microsoft Corporation','NotSigned','','Windows',$false),
    @('explorer',"$win\Temp\explorer.exe",'Microsoft Corporation','NotSigned','','Windows',$false),
    @('svchost',"$win\System32\svchost.exe",'Microsoft Corporation','Valid','Microsoft Windows Publisher','Windows',$true),
    @('explorer',"$win\explorer.exe",'','Unknown','','Windows',$true),
    @('conhost','D:\Tools\conhost.exe','Microsoft Corporation','Valid','Microsoft Corporation','Windows',$true),
    @('csrss','','','','','Windows',$true),
    @('explorer',"$win\Microsoft.NET\explorer.exe",'Microsoft Corporation','NotSigned','','Windows',$false),
    @('svchost',"$win\System32\Microsoft\Crypto\RSA\MachineKeys\svchost.exe",'Microsoft Corporation','NotSigned','','Windows',$false),
    @('svchost',"$win\System32\..\Tasks\svchost.exe",'Microsoft Corporation','NotSigned','','Windows',$false),
    @('SearchHost',"$win\SystemApps\MicrosoftWindows.Client.CBS_cw5n1h2txyewy\SearchHost.exe",'Microsoft Corporation','Unknown','','Windows',$true),
    @('WmiPrvSE',"$win\System32\wbem\WmiPrvSE.exe",'Microsoft Corporation','Valid','Microsoft Windows','Windows',$true),
    @('svchost','D:\x\svchost.exe','','Valid','Microsoft Windows Hardware Compatibility Publisher','Windows',$false),
    # QA: Program Files only where Windows has it
    @('tool','D:\Program Files\Intel\tool.exe','','NotSigned','','',$false),
    @('tool','D:\Program Files\Intel\tool.exe','Intel Corporation','NotSigned','','Hardware',$false),
    @('tool','C:\Program Files\..\Users\a\Intel\tool.exe','Intel Corporation','NotSigned','','Hardware',$false),
    # QA: "Microsoft" as its own company, somewhere in the Windows folder
    @('x',"$win\Tasks\x.exe",'Microsoft Corporation','NotSigned','','Microsoft',$false),
    @('x',"$win\tracing\x.exe",'Microsoft Corporation','NotSigned','','Microsoft',$false),
    @('x',"$win\System32\spool\drivers\color\x.exe",'Microsoft Corporation','NotSigned','','Microsoft',$false),
    @('x',"$win\System32\drivers\DriverData\x.exe",'Microsoft Corporation','NotSigned','','Microsoft',$false),
    @('TiWorker',"$win\WinSxS\amd64_x\TiWorker.exe",'Microsoft Corporation','Valid','Microsoft Windows','Microsoft',$true),
    @('taskhostw',"$win\System32\taskhostw.exe",'Microsoft Corporation','Unknown','','Microsoft',$true),
    @('Notepad','C:\Program Files\WindowsApps\Microsoft.WindowsNotepad_11.0_x64__8wekyb3d8bbwe\Notepad\Notepad.exe','Microsoft Corporation','NotSigned','','Microsoft',$true),
    @('x','C:\Program Files\WindowsApps\Somebody.App_1.0_x64__abcdefghjkmnp\x.exe','Microsoft Corporation','NotSigned','','',$false),
    # nothing special
    @('notepad++','C:\Program Files\Notepad++\notepad++.exe','Don HO','Valid','Notepad++','',$false)
)
foreach($c in $cases){
    $r=Get-YumPartClaim -Name $c[0] -Path $c[1] -Company $c[2] -Signature $c[3] -Signer $c[4]
    $what='{0} in {1}, company "{2}", {3} "{4}"' -f $c[0],$c[1],$c[2],$c[3],$c[4]
    Assert-That ([string]$r.Kind -eq $c[5] -and [bool]$r.Proven -eq $c[6]) ('{0}: got "{1}" {2}, want "{3}" {4}' -f $what,$r.Kind,$r.Proven,$c[5],$c[6])
    Assert-That ([bool]$r.Text -eq ([bool]$c[5] -and -not $c[6])) ('{0}: a reason exactly when something is not shown ("{1}")' -f $what,$r.Text)
    $s=Test-YumScannerProtectedProcess -Name $c[0] -Path $c[1] -Company $c[2] -ProcessId 999999 -ForegroundPid 0 -GamePid 0 -Signature $c[3] -Signer $c[4]
    $only=($c.Count -gt 7 -and $c[7]); Assert-That ([bool]$r.DriverOnly -eq $only) ('{0}: shown by Microsoft''s signature for drivers alone? {1}' -f $what,$r.DriverOnly)
    if($only){ Assert-That (-not $s.Protected -and -not $s.Unproven) ('{0}: the scan neither protects nor doubts it (D-047, addendum 16)' -f $what) }
    elseif($c[5] -and $c[6]){ Assert-That ([bool]$s.Protected) ('{0}: stays protected' -f $what) }
    elseif($c[5]){ Assert-That (-not $s.Protected -and $s.Unproven) ('{0}: not "protected" on its own word' -f $what) }
}
Assert-That ((Get-YumPartClaim -Name 'tool' -Path 'D:\x\tool.exe' -Company 'Intel' -Signature 'Valid' -Signer 'Somebody Ltd').Text -match 'says it comes from Intel, but it is signed by Somebody Ltd') 'The reason names who really signed it.'

foreach($c in @(@('Microsoft Windows Hardware Compatibility Publisher',$true),@('CN=Microsoft Windows Hardware Compatibility Publisher, O=Microsoft Corporation, L=Redmond, S=Washington, C=US',$true),@('Microsoft Windows Hardware Compatibility',$false),@('Microsoft Windows Hardware Compatibility Publisher Ltd',$false),@('CN=Somebody, OU=Microsoft Windows Hardware Compatibility Publisher',$false),@('Microsoft Windows',$false),@('',$false))){
    Assert-That ((Test-YumDriverSigner -Signer $c[0]) -eq $c[1]) ('Microsoft''s signature for drivers, the whole name: "{0}" {1}' -f $c[0],$c[1]) }

# 3. The program in front and the running game stay protected whatever they say.
Assert-That ((Test-YumScannerProtectedProcess -Name 'tool' -Path 'D:\x\tool.exe' -Company 'Intel' -ProcessId 5 -ForegroundPid 5 -GamePid 0 -Signature 'NotSigned').Protected) 'In front: protected.'
Assert-That ((Test-YumScannerProtectedProcess -Name 'tool' -Path 'D:\x\tool.exe' -Company 'Intel' -ProcessId 5 -ForegroundPid 0 -GamePid 5 -Signature 'NotSigned').Protected) 'The game: protected.'

# 4. The program guide gives only a hint for a claim that isn't shown.
$row=[pscustomobject]@{Risk='Review';Category='Apps';Reason='It says so';ClaimUnproven=$true}
Set-YumScannerKnownApp -Row $row -Name 'voicemeeter' -Path 'D:\x\voicemeeter.exe' -Publisher 'Intel'
Assert-That ($row.Risk -eq 'Review' -and $row.Reason -match 'Named like VoiceMeeter') 'Only a hint.'

# 4b. QA: a file that is only named like one from the guide.
$new={ [pscustomobject]@{Risk='Candidate';Category='Apps';Reason='Idle';Score=60;ClaimUnproven=$false;UnknownReason='';AutoResearchEligible=$false;IdentityState='Identified';IdentityConfidence=75;Name='x'} }
foreach($c in @(
    @('voicemeeter','D:\x\voicemeeter.exe','Anything','NotSigned','',$false),
    @('voicemeeter','D:\x\voicemeeter.exe','VB-Audio Software','NotSigned','',$false),
    @('voicemeeter','D:\x\voicemeeter.exe','VB-Audio Software','Valid','Somebody Ltd',$false),
    @('ArmouryCrate','C:\Users\a\ArmouryCrate.exe','ASUSTeK COMPUTER INC.','NotSigned','',$false),
    @('OmenCommandCenter','D:\x\OmenCommandCenter.exe','HP Inc.','HashMismatch','HP Inc.',$false),
    @('voicemeeter','D:\Program Files (x86)\VB\Voicemeeter\voicemeeter.exe','VB-Audio Software','NotSigned','',$false),
    @('voicemeeter','C:\Program Files (x86)\VB\Voicemeeter\voicemeeter.exe','VB-Audio Software','NotSigned','',$false),
    @('voicemeeter','C:\Program Files (x86)\VB\Voicemeeter\voicemeeter.exe','VB-Audio Software','Valid','Vincent Burel',$true),
    @('voicemeeter','D:\x\voicemeeter.exe','VB-Audio Software','Valid','Vincent Burel',$true),
    @('ArmouryCrate','D:\x\ArmouryCrate.exe','ASUSTeK COMPUTER INC.','Valid','ASUSTeK COMPUTER INC.',$true),
    @('OmenCommandCenter','D:\x\OmenCommandCenter.exe','HP Inc.','Valid','HP Inc.',$true),
    @('RobloxPlayerBeta','C:\Users\a\AppData\Local\Roblox\Versions\v1\RobloxPlayerBeta.exe','Roblox Corporation','Valid','Roblox Corporation',$true))){
    $row=& $new; $row.Name=$c[0]; Set-YumScannerKnownApp -Row $row -Name $c[0] -Path $c[1] -Publisher $c[2] -Signature $c[3] -Signer $c[4] -MustShow
    $say=(Get-YumRecordAdvice -Record $row).Label
    if($c[0] -like 'Roblox*'){ Assert-That ($row.Risk -eq 'Protected' -and $say -eq 'Your call') ('A game from the guide: left alone, but "{0}"' -f $say); continue }   # D-047, addendum 4
    Assert-That (($say -eq 'Keep') -eq $c[5] -and ($row.Risk -eq 'Protected') -eq $c[5]) ('{0} in {1}, {2} "{3}": {4}, {5}' -f $c[0],$c[1],$c[3],$c[4],$row.Risk,$say)
    if(-not $c[5]){ Assert-That ($say -eq 'Careful' -and $row.ClaimUnproven -and $row.AutoResearchEligible -and $row.Reason -match '^Named like .+ nothing shows that it is') ('Said why, and looked up: {0}' -f $row.Reason) }
}
$row=& $new; $row.Risk='Protected'; $row.Reason='Foreground application'; Set-YumScannerKnownApp -Row $row -Name 'voicemeeter' -Path 'D:\x\voicemeeter.exe' -Publisher 'x' -Signature 'NotSigned' -MustShow
Assert-That ($row.Risk -eq 'Protected') 'The program in front stays protected.'
$row=& $new; Set-YumScannerKnownApp -Row $row -Name 'AsusHotkey' -Path 'ASUS Hotkey' -Publisher 'ASUSTeK'; Assert-That ($row.Risk -eq 'Protected') 'Without -MustShow, as for Store apps, the name is enough.'
$row=& $new; Set-YumScannerKnownApp -Row $row -Name 'AsusHotkey' -Path 'ASUS Hotkey' -Publisher 'ASUSTeK' -MustShow; Assert-That ($row.Risk -eq 'Unknown' -and $row.ClaimUnproven) 'A service: its file decides, not its name (Q-153).'
$row=& $new; Set-YumScannerKnownApp -Row $row -Name 'AsusHotkey' -Path 'ASUS Hotkey' -Publisher 'ASUSTeK' -Signature 'Valid' -Signer 'ASUSTeK COMPUTER INC.' -MustShow; Assert-That ($row.Risk -eq 'Protected') 'The real one, by its signature.'
# 4c. An installed program's entry that any program can write.
$src=[IO.File]::ReadAllText((Join-Path $root 'Core\Scanner.ps1')); Assert-That ($src.Contains('-Signer ([string]$meta.Signer) -MustShow')) 'The scan asks for it.'
function Get-ChildItem { param([string]$LiteralPath) if($LiteralPath -like 'HKCU:*'){ foreach($n in 'Microsoft Windows Runtime X','VoiceMeeter X'){ [pscustomobject]@{PSPath=$n} } }elseif($LiteralPath -notlike '*WOW6432Node*'){ [pscustomobject]@{PSPath='Microsoft Windows Runtime Y'} } }
function Get-ItemProperty { param([string]$LiteralPath) [pscustomobject]@{DisplayName=$LiteralPath;Publisher='Microsoft Corporation'} }
try{ $made=@(Get-YumScannerProgramRows) }finally{ Remove-Item function:Get-ChildItem,function:Get-ItemProperty }
$pick={ param($n) @($made | Where-Object { $_.Name -eq $n })[0] }
Assert-That ((& $pick 'Microsoft Windows Runtime X').Risk -eq 'Review' -and (& $pick 'Microsoft Windows Runtime X').Reason -match 'says it comes from Microsoft') 'Only for this user, "Microsoft": not Keep, it says so.'
Assert-That ((& $pick 'Microsoft Windows Runtime Y').Risk -eq 'Protected') 'For everyone: as before.'
Assert-That ((& $pick 'VoiceMeeter X').Reason -match '^It says it is VoiceMeeter' -and (& $pick 'VoiceMeeter X').Confidence -eq 60) 'A name from the guide: it says so.'
# QA, line 95: and such a name doesn't make it "Keep", neither at once nor after a look-up.
$label={ param($Row) (Get-YumRecordAdvice -Record $Row).Label }
Assert-That ((& $label (& $pick 'VoiceMeeter X')) -eq 'Your call' -and (& $pick 'VoiceMeeter X').ClaimUnproven) ('A name from the guide in such an entry: {0}' -f (& $label (& $pick 'VoiceMeeter X')))
Assert-That ((& $label (& $pick 'Microsoft Windows Runtime Y')) -eq 'Keep' -and -not (& $pick 'Microsoft Windows Runtime Y').ClaimUnproven) 'For everyone: still Keep.'
$rob=(Get-YumKnownApp -Name 'RobloxPlayerBeta').Label; $good=[pscustomobject]@{Status='Valid';By='Roblox Corporation'}
foreach($c in @(@('D:\r\RobloxPlayerBeta.exe',$good,$true),@('D:\r\RobloxPlayerBeta.exe',[pscustomobject]@{Status='Valid';By='Somebody Ltd'},$false),@('D:\r\RobloxPlayerBeta.exe',[pscustomobject]@{Status='NotSigned';By=''},$false),@('C:\Windows\notepad.exe',$good,$false),@('',$good,$false),@('C:\Program Files\Roblox',$good,$false))){
    Assert-That ((Test-YumOwnEntryShown -Label $rob -File $c[0] -Proof $c[1]) -eq $c[2]) ('The entry''s file "{0}", {1} "{2}"' -f $c[0],$c[1].Status,$c[1].By) }
$entry={ param([string]$Advice,[bool]$Unproven=$true) [pscustomobject]@{Source='Program';Name='x';Risk='Review';Category='Apps';Advice=$Advice;ClaimUnproven=$Unproven} }
$found={ param([string]$Place) [pscustomobject]@{Placement=$Place;ActionLane='Protect; never manage automatically';Confidence=99} }
foreach($c in @(@('SaysSo','Games / Gaming',$true),@('SaysSo','Identified Applications',$true),@('','Security',$true),@('','Drivers / Hardware',$true),@('','Windows System Components',$true),@('','Games / Gaming',$true),@('SaysSo','Unknown / Quarantine for Review',$false))){
    $p=Limit-YumOwnWordPlacement -Record (& $entry $c[0]) -Placement (& $found $c[1])
    Assert-That (($p.Placement -eq 'Identified Applications' -and $p.ActionLane -match 'Review' -and $p.Confidence -eq 69) -eq $c[2]) ('A look-up''s "{0}" for an entry ({1}): {2}, {3} %' -f $c[1],$c[0],$p.Placement,$p.Confidence) }
Assert-That ((Limit-YumOwnWordPlacement -Record (& $entry '' $false) -Placement (& $found 'Security')).Placement -eq 'Security') 'An entry for everyone: the look-up decides as before.'

# 5. The lookup doesn't give the "Keep" back.
$no=[pscustomobject]@{Status='NotSigned';Signer='';Thumbprint=''}
$look={ param($Name,$Path,$Company,$Sig) Get-YumResearchPlacement -Name $Name -Path $Path -Publisher $Company -Product '' -Signature '' -Category 'Unknown' -Risk 'Unknown' -Reason '' -SignatureEvidence $Sig -FileEvidence ([pscustomobject]@{Company=$Company;Product=$Name;Hash='00';FileVersion='1'}) }
foreach($x in @(@('tool','D:\x\tool.exe','Intel Corporation'),@('Intel Driver Tool','D:\x\t.exe','Intel Corporation'),@('tool','C:\Users\a\drivers\tool.exe','NVIDIA'),@('MsMpEng','D:\x\MsMpEng.exe','Microsoft Corporation'),@('svchost','C:\Users\a\svchost.exe','Microsoft Corporation'))){
    $p=& $look $x[0] $x[1] $x[2] $no
    Assert-That ($p.Placement -eq 'Unknown / Quarantine for Review' -and [int]$p.Confidence -le 45) ('{0} from "{1}" in {2}: got {3}, {4} %' -f $x[0],$x[2],$x[1],$p.Placement,$p.Confidence)
}
foreach($x in @(@('Reset','D:\x\Reset.exe'),@('tool','D:\Preset\tool.exe'),@('tool','D:\My drivers\drivers\tool.exe'))){
    $p=& $look $x[0] $x[1] 'Somebody' $no
    Assert-That ($p.Placement -notin @('Security','Drivers / Hardware','Windows System Components')) ('{0}: got {1}' -f $x[1],$p.Placement)
}
$other=& $look 'tool' 'D:\x\tool.exe' 'Intel' ([pscustomobject]@{Status='Valid';Signer='CN=Somebody Ltd, O=Somebody Ltd';Thumbprint='AA'})
Assert-That ($other.Placement -notin @('Security','Drivers / Hardware','Windows System Components')) ('Signed by somebody else: got {0}' -f $other.Placement)
$ms=& $look 'MsMpEng' 'C:\ProgramData\Microsoft\Windows Defender\Platform\4.18\MsMpEng.exe' 'Microsoft Corporation' ([pscustomobject]@{Status='Valid';Signer='CN=Microsoft Windows Publisher, O=Microsoft Corporation';Thumbprint='BB'})
Assert-That ($ms.Placement -eq 'Security') ('Defender stays security: got {0}' -f $ms.Placement)
Assert-That ((& $look 'svchost' "$win\System32\svchost.exe" 'Microsoft Corporation' $no).Placement -eq 'Security') 'The real svchost stays protected.'
Assert-That ((Get-YumResearchPlacement -Name 'csrss' -Path '' -Publisher '' -Product '' -Signature '' -Category 'Unknown' -Risk 'Unknown' -Reason '').Placement -eq 'Security') 'A Windows process that hides its path stays protected.'

# 5b. (QA) The other direction: what the scan protects keeps its "Keep" through a look-up, unless it isn't what it says it is.
$ms='CN=Microsoft Windows Publisher, O=Microsoft Corporation'; $svch="$win\System32\svchost.exe -k LocalServiceNoNetworkFirewall -p"
$scanned={ param([string]$Name,[string]$Path,[string]$Reason,[string]$Risk='Protected',[string]$Now='Protected') [pscustomobject]@{Name=$Name;Path=$Path;Reason=$Reason;Risk=$Now;ScanRisk=$Risk;Category='Protected'} }
foreach($c in @(
    @((& $scanned 'Windows Defender Firewall' $svch 'Service reports it cannot be stopped'),'Microsoft Corporation','Valid',$ms,$true),
    @((& $scanned 'Microsoft Defender Antivirus Service' 'C:\ProgramData\Microsoft\Windows Defender\Platform\4.18\MsMpEng.exe' 'Protected Windows/security service'),'Microsoft Corporation','Valid',$ms,$true),
    @((& $scanned 'Microsoft Visual Studio 2010 Tools for Office Runtime (x64)' '' 'Microsoft runtime or component other programs need'),'Microsoft Corporation','Unknown','',$true),
    @((& $scanned 'Windows Defender Firewall' 'D:\x\fw.exe' 'Service reports it cannot be stopped'),'Microsoft Corporation','NotSigned','',$false),
    @((& $scanned 'Some Service' 'D:\x\s.exe' 'Service reports it cannot be stopped'),'Somebody','Valid','CN=Somebody Ltd',$false),
    @((& $scanned 'tool' 'D:\x\tool.exe' 'Driver or hardware component'),'Intel Corporation','NotSigned','',$false),
    @((& $scanned 'tool' 'D:\x\tool.exe' 'Driver or hardware component'),'Intel Corporation','Valid','CN=Somebody Ltd, O=Somebody Ltd',$false),
    @((& $scanned 'svchost' 'C:\Users\a\svchost.exe' 'Windows core process'),'Microsoft Corporation','NotSigned','',$false),
    @((& $scanned 'tool' 'D:\x\tool.exe' 'It says it comes from Intel' 'Review'),'Intel Corporation','NotSigned','',$false),
    @((& $scanned 'notes' 'D:\x\notes.exe' 'Foreground application'),'Somebody','Valid','CN=Somebody Ltd',$false))){
    Assert-That ((Test-YumScannedPartHolds -Record $c[0] -Company $c[1] -Signature $c[2] -Signer $c[3]) -eq $c[4]) ('{0} in "{1}", {2}, {3} "{4}": the "Keep" of the scan should {5}' -f $c[0].Name,$c[0].Path,$c[0].Reason,$c[2],$c[3],$(if($c[4]){'stay'}else{'go'}))
}
$fine=[pscustomobject]@{Placement='Identified Applications';ActionLane='Candidate under memory pressure';Confidence=99;EvidenceSources=@('x');ResearchLinks=@()}
foreach($c in @(@('Protected','Protected Windows/security service','Security'),@('Protected','Driver or hardware component','Drivers / Hardware'),@('Games','Game process detected','Games / Gaming'),@('Protected','Microsoft runtime or component other programs need','Windows System Components'))){
    $p=Get-YumScannedPartPlacement -Record ([pscustomobject]@{Category=$c[0];Reason=$c[1]}) -Placement $fine
    Assert-That ($p.Placement -eq $c[2] -and $p.ActionLane -match '^Protect' -and $p.ResearchReason -eq $c[1]) ('{0}: {1}' -f $c[1],$p.Placement) }

# 6. A saved answer.
$rec=[pscustomobject]@{Name='tool';Risk='Unknown';ClaimUnproven=$true}
Assert-That (-not (Test-YumSavedAnswerFits -Record $rec -Saved ([pscustomobject]@{Risk='Protected';ManualOverride=$false}))) 'An old "Keep" doesn''t come back.'
Assert-That (Test-YumSavedAnswerFits -Record $rec -Saved ([pscustomobject]@{Risk='Protected';ManualOverride=$true})) 'What the user chose stays.'
Assert-That (Test-YumSavedAnswerFits -Record $rec -Saved ([pscustomobject]@{Risk='Unknown'})) 'Other saved answers stay.'
Assert-That (Test-YumSavedAnswerFits -Record ([pscustomobject]@{Risk='Protected'}) -Saved ([pscustomobject]@{Risk='Protected'})) 'Ordinary records: as before.'
Assert-That ([IO.File]::ReadAllText((Join-Path $root 'UI\Dialogs.ps1')).Contains('-not (Test-YumSavedAnswerFits -Record $record -Saved $savedProfile)')) 'The page asks before it takes a saved answer.'

# 7. The real programs on this PC: every claim that is not shown has a reason, and none of them is "Keep" or managed by itself.
$rows=@(Get-YumScannerProcessRows -MaxItems 500 -SkipParentMap)
Assert-That ($rows.Count -ge 10) ('Running programs are listed, found {0}.' -f $rows.Count)
foreach($r in @($rows | Where-Object { $_.ClaimUnproven })){ Assert-That ($r.Risk -in @('Unknown','Review') -and $r.Reason) ('A claim that is not shown: {0}' -f $r.Risk) }
# 8. As the page does it (UI\Dialogs.ps1): a runspace with only these files. A function missing there would empty the list.
$dlg=[IO.File]::ReadAllText((Join-Path $root 'UI\Dialogs.ps1'))
Assert-That ($dlg -match "(?s)Join-Path \`$root 'Core\\Scanner\.ps1'.{0,300}Join-Path \`$root 'Core\\Research\.ps1'.{0,200}Invoke-YumNewSystemScan") 'The page loads the scanner and the lookup, then scans.'
$ps=[powershell]::Create()
try{
    [void]$ps.AddScript({param($root,$config)
        $ErrorActionPreference='Stop'
        $script:Yum=[pscustomobject]@{Root=$root;ConfigDirectory=$root;Config=$config}
        . (Join-Path $root 'Core\Scanner.ps1'); . (Join-Path $root 'Core\Research.ps1')
        $sink=New-Object System.Collections.Generic.List[string]
        $n=@(Get-YumScannerProcessRows -MaxItems 40 -SkipParentMap -ErrorSink $sink).Count
        $look=(Get-YumResearchPlacement -Name 'tool' -Path 'D:\x\tool.exe' -Publisher 'Intel' -Product '' -Signature '' -Category 'Unknown' -Risk 'Unknown' -Reason '').Placement
        [pscustomobject]@{Rows=$n;Errors=($sink -join ' | ');Look=$look}
    }).AddArgument($root).AddArgument($script:Yum.Config)
    $own=@($ps.Invoke())
    Assert-That ($own.Count -eq 1 -and $own[0].Rows -ge 10 -and $own[0].Errors -notmatch 'not recognized' -and $own[0].Look) ('In its own runspace: {0} rows; {1}' -f $(if($own.Count){$own[0].Rows}else{0}),$(if($own.Count){$own[0].Errors}else{[string]$ps.Streams.Error[0]}))
}finally{ $ps.Dispose() }
$info=Get-YumScannerPublisherInfo -Path "$win\System32\svchost.exe"
Assert-That ($info.Signature -ne 'Valid' -or $info.Signer -match 'Microsoft') 'The scanner keeps who signed a file.'
'PartClaimTest passed: {0} cases; on this PC {1} running programs, {2} protected, {3} with a claim that is not shown.' -f $cases.Count,$rows.Count,@($rows | Where-Object { $_.Risk -eq 'Protected' }).Count,@($rows | Where-Object { $_.ClaimUnproven }).Count
