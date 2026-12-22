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
    @('rtk','D:\x\rtk.exe','Realtek Semiconductor','Valid','Microsoft Windows Hardware Compatibility Publisher','Hardware',$true),
    @('radeon','C:\Program Files\AMD\CNext\CNext\radeon.exe','','NotSigned','','Hardware',$true),
    @('nvc','C:\Program Files\NVIDIA Corporation\NvContainer\nvc.exe','NVIDIA Corporation','NotSigned','','Hardware',$true),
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
    # nothing special
    @('notepad++','C:\Program Files\Notepad++\notepad++.exe','Don HO','Valid','Notepad++','',$false)
)
foreach($c in $cases){
    $r=Get-YumPartClaim -Name $c[0] -Path $c[1] -Company $c[2] -Signature $c[3] -Signer $c[4]
    $what='{0} in {1}, company "{2}", {3} "{4}"' -f $c[0],$c[1],$c[2],$c[3],$c[4]
    Assert-That ([string]$r.Kind -eq $c[5] -and [bool]$r.Proven -eq $c[6]) ('{0}: got "{1}" {2}, want "{3}" {4}' -f $what,$r.Kind,$r.Proven,$c[5],$c[6])
    Assert-That ([bool]$r.Text -eq ([bool]$c[5] -and -not $c[6])) ('{0}: a reason exactly when something is not shown ("{1}")' -f $what,$r.Text)
    $s=Test-YumScannerProtectedProcess -Name $c[0] -Path $c[1] -Company $c[2] -ProcessId 999999 -ForegroundPid 0 -GamePid 0 -Signature $c[3] -Signer $c[4]
    if($c[5] -and $c[6]){ Assert-That ([bool]$s.Protected) ('{0}: stays protected' -f $what) }
    elseif($c[5]){ Assert-That (-not $s.Protected -and $s.Unproven) ('{0}: not "protected" on its own word' -f $what) }
}
Assert-That ((Get-YumPartClaim -Name 'tool' -Path 'D:\x\tool.exe' -Company 'Intel' -Signature 'Valid' -Signer 'Somebody Ltd').Text -match 'says it comes from Intel, but it is signed by Somebody Ltd') 'The reason names who really signed it.'

# 3. The program in front and the running game stay protected whatever they say.
Assert-That ((Test-YumScannerProtectedProcess -Name 'tool' -Path 'D:\x\tool.exe' -Company 'Intel' -ProcessId 5 -ForegroundPid 5 -GamePid 0 -Signature 'NotSigned').Protected) 'In front: protected.'
Assert-That ((Test-YumScannerProtectedProcess -Name 'tool' -Path 'D:\x\tool.exe' -Company 'Intel' -ProcessId 5 -ForegroundPid 0 -GamePid 5 -Signature 'NotSigned').Protected) 'The game: protected.'

# 4. The program guide gives only a hint for a claim that isn't shown.
$row=[pscustomobject]@{Risk='Review';Category='Apps';Reason='It says so';ClaimUnproven=$true}
Set-YumScannerKnownApp -Row $row -Name 'voicemeeter' -Path 'D:\x\voicemeeter.exe' -Publisher 'Intel'
Assert-That ($row.Risk -eq 'Review' -and $row.Reason -match 'Named like VoiceMeeter') 'Only a hint.'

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
