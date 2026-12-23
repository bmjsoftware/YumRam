#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-145): Startup apps goes by names, so it never calls a program safe to turn off; the Health check only counts.
# The entries and their signatures are made up; nothing is started, and no real startup entry is changed.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$never='(?i)safe to turn off|recommended|nothing needs|only saves you|optional'

# ---- 1. What it says about each kind of program
$script:Yum['NameProofs']=[hashtable]::Synchronized(@{})
$sign={ param([string]$Path,[string]$Status,[string]$By='') $script:Yum['NameProofs'][$Path.ToLowerInvariant()]=[pscustomobject]@{Status=$Status;By=$By;At=[datetime]::UtcNow} }
$d='D:\QA made up\'
$cases=@(
    # name, maker, file, signature, the label, how the text starts
    @('IObit Malware Fighter','IObit','a1.exe','Valid','Your call','By its name, this is a program you can also open yourself'),
    @('Avira','Avira Operations GmbH','a2.exe','Valid','Your call','By its name, this is a program you can also open yourself'),
    @('Malwarebytes','Malwarebytes Inc.','a3.exe','Valid','Your call','This starts together with Windows. Turn it off only if you know'),
    @('Malwarebytes','Malwarebytes Inc.','a4.exe','NotSigned','Careful','YUMRAM couldn''t check who made this'),
    @('Steam','Valve','a5.exe','NotSigned','Careful','YUMRAM couldn''t check who made this'),
    @('Some helper','Somebody','a6.exe','HashMismatch','Careful','YUMRAM couldn''t check who made this'),
    @('My backup','Somebody','a7.exe','Valid','Your call','Syncing, backup or VPN only works while it runs. Leave it on unless'),
    @('Tool','Realtek','a8.exe','Valid','Careful','Better leave it on. By its name, it belongs to your hardware'),
    @('Tool','Realtek','a9.exe','NotSigned','Careful','It says it belongs to your hardware, but'),
    @('Tool Updater','Somebody','b1.exe','Valid','Your call','Better keep it on. It looks for new versions'),
    @('Tool Updater','Somebody','b2.exe','NotSigned','Careful','It says it updates a program, but'),
    @('QA Antivirus','Somebody','b3.exe','Valid','Keep','Keep on. Security or anti-cheat'),
    @('QA Antivirus','Somebody','b4.exe','NotSigned','Careful','It is named like security or anti-cheat software, but'),
    @('voicemeeter','VB-Audio','b5.exe','Valid','Careful','Better leave it on. VoiceMeeter (VB-Audio): '),
    @('HP JumpStart','HP Inc.','b6.exe','Valid','Your call','HP JumpStart: First-start tips and offers from HP. Keep it if you use it'),
    @('HP JumpStart','HP Inc.','b7.exe','NotSigned','Careful','YUMRAM couldn''t check who made this')
)
foreach($c in $cases){
    & $sign ($d+$c[2]) $c[3]
    $s=Get-YumStartupSuggestion -Name $c[0] -ExePath ($d+$c[2]) -Publisher $c[1] -Kind 'App'
    Assert-That ($s.Level -eq $c[4] -and $s.Text.StartsWith($c[5]) -and $s.Text -notmatch $never) ('{0} ({1}, {2}): {3} / {4}' -f $c[0],$c[1],$c[3],$s.Level,$s.Text)
    Assert-That ($s.Locked -eq ($c[4] -eq 'Keep')) ('Only checked security and anti-cheat software is locked: {0}' -f $c[0])
}
# A signature that is still being read: the calm words, never "Careful" yet. The real reader stays out of it.
function Get-YumNameProof { param([string]$Path,[switch]$Wait) return $null }
$s=Get-YumStartupSuggestion -Name 'Some helper' -ExePath ($d+'c1.exe') -Publisher 'Somebody' -Kind 'App'
Assert-That ($s.Level -eq 'Your call' -and $s.Text -match '^This starts together with Windows') ('Still being read: {0} / {1}' -f $s.Level,$s.Text)
Assert-That ((Get-YumStartupMaker -ExePath ($d+'c1.exe')) -eq 'Ask' -and (Get-YumStartupMaker -ExePath '') -eq 'No' -and (Get-YumStartupMaker -ExePath 'C:\Windows\System32\cmd.exe') -eq 'No' -and (Get-YumStartupMaker -ExePath '' -FromStore) -eq 'Yes') 'Who made it.'
. (Join-Path $repoRoot 'Core\PartClaims.ps1')
$t=Get-YumStartupSuggestion -Name '\Opera helper' -ExePath ($d+'a1.exe') -Publisher 'Opera' -Kind 'App' -Task
Assert-That ($t.Level -eq 'Your call' -and $t.Text -match '^This is a task of the program' -and $t.Text -match 'Leave it on if you aren''t sure') ('A task: {0}' -f $t.Text)
foreach($k in $script:YumKnownApps){ Assert-That ($k.W -notmatch $never) ('{0}: {1}' -f $k.L,$k.W); if($k.A -eq 'YourCall'){ Assert-That ($k.W.EndsWith('Keep it if you use it or aren''t sure.')) ('{0} says when to keep it.' -f $k.L) } }
foreach($p in 'HP Inc.','ASUSTeK COMPUTER INC.'){ $w=(Get-YumKnownApp -Name 'something' -Publisher $p).What; Assert-That ($w -notmatch $never -and $w.EndsWith('Keep it if you use it or aren''t sure.')) $w }
'Advice: OK'

# ---- 2. The page: labels, the number at the top, the switch
$row={ param([string]$Level,[bool]$On=$true) [pscustomobject]@{Name='x';Friendly='x';Publisher='y';ExePath='';Enabled=$On;Running=$false;MemoryMB=0;ProcessCount=0;Scope='You';ApprovedKey='Run';HiveName='HKCU';DisabledAt=$null;Suggestion=$Level} }
foreach($x in @('Keep','Keep on (required)'),@('Careful','Careful'),@('Your call','Your call'),@('','Your call')){ $l=(ConvertTo-YumStartupRow -App (& $row $x[0])).AdviceLabel; Assert-That ($l -eq $x[1]) ('Label for "{0}": {1}' -f $x[0],$l) }
# The button, run with made-up controls (Q-149, D-051): what is off can be turned back on, security software too.
$fake=@{}; foreach($n in 'Items','ExplainTitle','ExplainSub','ExplainAdvice','ExplainBody','ExplainNow','ExplainEffect','ExplainPath','Toggle','StartLater','OpenLocation'){ $fake[$n]=[pscustomobject]@{Text='';Visibility='';IsEnabled=$null;Content='';ToolTip='';SelectedItem=$null} }
$elevatedWas=${function:Test-YumIsElevated}
try{
    foreach($x in @(
        # on, locked, for all users, YUMRAM as administrator, the button, can be pressed
        @($false,$true,$false,$false,'Turn back on',$true),
        @($false,$true,$true,$true,'Turn back on',$true),
        @($false,$true,$true,$false,'Turn back on',$false),
        @($false,$false,$false,$false,'Turn back on',$true),
        @($true,$true,$false,$true,'Turn off at startup',$false),
        @($true,$false,$false,$false,'Turn off at startup',$true)
    )){
        $script:QaElevated=$x[3]; Set-Item function:script:Test-YumIsElevated -Value { $script:QaElevated }
        $fake.Items.SelectedItem=[pscustomobject]@{Name='QA Antivirus';Friendly='QA Antivirus';Publisher='Somebody';Command='';ExePath='';FileExists=$false;Enabled=$x[0];Locked=$x[1];NeedsAdmin=$x[2];Running=$false;MemoryText='';ProcessCount=0;ImpactLevel='';ImpactTip='';Advice='';ApprovedKey='Run';HiveName='HKCU';Kind='App';Scope='You';Suggestion='Keep';Delayed=$false}
        Update-YumStartupExplanation -State @{Ui=$fake}
        Assert-That ($fake.Toggle.Content -eq $x[4] -and $fake.Toggle.IsEnabled -eq $x[5]) ('On {0}, locked {1}, all users {2}, administrator {3}: "{4}", can be pressed {5}' -f $x[0],$x[1],$x[2],$x[3],$fake.Toggle.Content,$fake.Toggle.IsEnabled)
    }
}finally{ Set-Item function:script:Test-YumIsElevated -Value $elevatedWas }
'The button: OK'
# Q-161: "Used for" is a guess from words, so an entry that starts Windows' own file has none. Everything else keeps it.
$sys=[Environment]::GetFolderPath('System')
foreach($kind in 'App','Windows'){ foreach($x in @(
    # the command, its file, of Windows, a "Used for"
    @("$sys\notepad.exe","$sys\notepad.exe",$true,$false),
    @("`"$sys\cmd.exe`" /c D:\QA\printer.exe","$sys\cmd.exe",$false,$true),
    @("$sys\no-such-file-qa.exe","$sys\no-such-file-qa.exe",$false,$true),
    @('D:\QA\printer.exe','D:\QA\printer.exe',$false,$true),
    @('','',$false,$true)
)){
    $a=[pscustomobject]@{Name='QA printer page';Friendly='QA printer page';Publisher='Microsoft Corporation';Command=$x[0];ExePath=$x[1];FileExists=$false;Enabled=$true;Locked=$false;NeedsAdmin=$false;Running=$false;MemoryText='';ProcessCount=0;ImpactLevel='';ImpactTip='';Advice='The advice.';ApprovedKey='Run';HiveName='HKCU';Kind=$kind;Scope='You';Suggestion='Your call';Delayed=$false}
    $fake.Items.SelectedItem=$a; Update-YumStartupExplanation -State @{Ui=$fake}; $t=[string]$fake.ExplainAdvice.Text
    Assert-That ((Test-YumStartupAppOfWindows -App $a) -eq $x[2] -and ($t -match 'Used for: ') -eq $x[3] -and $t.EndsWith('The advice.') -and $t -notmatch '\(optional\)|keep it|Part of: made by') ('"{0}": of Windows {1}, text "{2}"' -f $x[0],(Test-YumStartupAppOfWindows -App $a),$t)
} }
# The page itself gives an entry from a Run key the kind "Windows" for the folder alone, so that word can't decide (QA).
Assert-That ((Get-YumProcessKind -Name 'qa-not-in-the-guide' -Path "$sys\qa-not-in-the-guide.exe" -Company '' -HasWindow $true -IsGame $false -Record $null -Shown 'Yes') -eq 'Windows') 'The kind goes by the folder.'
'What it is for: OK'
$page=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Startup.xaml')); $code=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\StartupPage.ps1')); $core=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Startup.ps1'))
Assert-That ($page -notmatch '(?i)safe to turn off|recommended|nothing breaks' -and $code -notmatch '(?i)safe to turn off|\(recommended\)') 'No words on the page say so either.'
Assert-That ($page -match 'Text="Your call" Style="\{StaticResource StatLabel\}"' -and $code -match 'SumSuggest\.Text=\[string\]@\(\$on\|Where-Object\{\$_\.AdviceLabel -eq ''Your call''\}\)\.Count') 'The number at the top counts what is on and "Your call".'
Assert-That ($code -match 'Toggle\.IsEnabled=-not \[bool\]\$a\.Locked') 'The switch: only locked entries can''t be turned off.'
Assert-That (-not (Set-YumStartupAppEnabled -App ([pscustomobject]@{Name='x';Friendly='x';Locked=$true;NeedsAdmin=$false;HiveName='HKCU';ApprovedKey='Run'}) -Enabled $false).Success) 'Checked security software can''t be switched off here.'
'Page: OK'

# ---- 3. The line in the Health check: information, with none, one and several
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $repoRoot 'Core\HealthCheck.ps1'),[ref]$null,[ref]$null)
$step=@($ast.FindAll({param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.CommandElements.Count -eq 3 -and [string]$n.CommandElements[1].Extent.Text -eq '''Startup apps'''},$true))[0]
$do=[scriptblock]::Create($step.CommandElements[2].ScriptBlock.EndBlock.Extent.Text)
$script:Made=@(); $script:NotRead=''
function Get-YumStartupApps { param([switch]$SkipExtras,[Collections.Generic.List[string]]$Unread,[switch]$NoAdvice) if(-not $NoAdvice){ throw 'The Health check needs no advice.' }; if($script:NotRead){ $Unread.Add($script:NotRead) }; return $script:Made }
$app={ param([string]$Name,[int]$MB,[bool]$On=$true) [pscustomobject]@{Friendly=$Name;MemoryMB=$MB;Enabled=$On;Suggestion=''} }
$h=@(& $do); Assert-That ($h.Count -eq 1 -and $h[0].State -eq 'Good' -and $h[0].Name -eq 'No startup apps are on' -and $h[0].Text -eq 'Nothing on the Startup apps page starts with Windows.') ('None: {0}' -f $h[0].Name)
$script:Made=@((& $app 'Alpha' 120),(& $app 'Off' 5 $false))
$h=@(& $do); Assert-That ($h.Count -eq 1 -and $h[0].State -eq 'Info' -and $h[0].Name -eq '1 app starts with Windows' -and $h[0].Text -match '^Alpha' -and $h[0].Text -match 'using 120 MB now$' -and $h[0].Advice -match 'Turn one off only if you know it') ('One: {0} / {1}' -f $h[0].Name,$h[0].Text)
$script:Made=@('A','B','C','D','E' | ForEach-Object { & $app $_ 0 })
$h=@(& $do); Assert-That ($h[0].Name -eq '5 apps start with Windows' -and $h[0].Text -eq 'A, B, C, D' -and $h[0].State -eq 'Info') ('Several: {0} / {1}' -f $h[0].Name,$h[0].Text)
$script:NotRead='Store apps'; $h=@(& $do); Assert-That ($h.Count -eq 2 -and $h[0].NotMade -and $h[0].Text -eq 'Not checked: Store apps.' -and $h[1].Name -eq '5 apps start with Windows') 'What Windows did not let YUMRAM read is said, with its own line.'
$script:Made=@(); $h=@(& $do); Assert-That ($h.Count -eq 1 -and $h[0].Name -eq 'Startup apps only partly checked' -and $h[0].NotMade) 'Nothing found and not all read: not "none".'
'Health check: OK'
'StartupWordsTest passed: no startup program is called safe to turn off.'
