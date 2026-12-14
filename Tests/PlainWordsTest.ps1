#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.8 (group 7 spec, part 4): say what happened in words people use, and give the button that helps. No Windows
# codes, API names, hashes, "PID", "WS", "Shortfall" or "candidates" on screen; every failure has Try again (or a fix)
# and Copy details; no "check YUMRAM.log" without a button. Nothing here is shown on screen or put on the clipboard.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase

# --- sizes and the automatic-care line
Assert-That ((Format-YumMemoryAmount 0.293) -eq ('{0:N0} MB' -f 300.032) -and (Format-YumMemoryAmount 1.8) -eq ('{0:N1} GB' -f 1.8)) 'Sizes: MB under 1 GB, GB from 1 GB.'
$s=Format-YumCleanupSummary -Result ([pscustomobject]@{Success=$true;Skipped=$false;TargetReached=$false;AvailableImprovementGB=1.8;TargetShortfallGB=0.293;AfterAvailableGB=3;StopReason='Adaptive cleanup stalled; entering configured fallback.'})
Assert-That ($s -eq ('Automatic care: Freed {0} · {1} still to free.' -f (Format-YumMemoryAmount 1.8),(Format-YumMemoryAmount 0.293))) ("Freed / still to free (got '{0}')." -f $s)
$s=Format-YumCleanupSummary -Result ([pscustomobject]@{Success=$true;Skipped=$false;TargetReached=$true;AvailableImprovementGB=0.5;TargetShortfallGB=0;AfterAvailableGB=6.2})
Assert-That ($s -match '^Automatic care: goal reached' -and $s -match 'freed') ("Goal reached (got '{0}')." -f $s)
Assert-That ((Format-YumCleanupSummary -Result ([pscustomobject]@{Success=$false;Skipped=$false;Reason='NtSetSystemInformation 0xC0000061'})) -notmatch '0x|Nt') 'A failure shows no code.'
Assert-That ((Format-YumCleanupSummary -Result ([pscustomobject]@{Success=$true;Skipped=$true;Reason='x'})) -eq 'Automatic care: nothing to do right now.') 'Nothing to do.'
foreach($m in 'Safe','Balanced','Aggressive'){ $h=Get-YumModeHelpText -Mode $m; Assert-That ($h -and $h -notmatch '(?i)candidate|pass') ("Mode help for {0} in plain words: {1}" -f $m,$h) }

# --- errors in one plain sentence
$denied=New-Object UnauthorizedAccessException('Access to the path ''C:\Windows\x'' is denied.')
Assert-That ((ConvertTo-YumPlainError $denied) -match '^Windows didn''t allow this without administrator rights') 'Access denied: administrator rights, in plain words.'
$com=New-Object System.Runtime.InteropServices.COMException('The operation failed. (Exception from HRESULT: 0x80004005)',-2147467259)
$plain=ConvertTo-YumPlainError $com
Assert-That ($plain -notmatch '0x' -and $plain -match 'The operation failed') ("Codes are taken out (got '{0}')." -f $plain)
Assert-That ((ConvertTo-YumPlainError 'Couldn''t save the file.') -eq 'Couldn''t save the file.') 'YUMRAM''s own sentences pass through.'
$d=Get-YumErrorDetails -ErrorInfo $com -Context 'Testing'
Assert-That ($d -match 'COMException \(0x80004005\)' -and $d -match 'Testing' -and $d -match '^YUMRAM ') 'Copy details carries the code, the type and what YUMRAM was doing.'
Assert-That (-not (Copy-YumDetails -Text '')) 'Nothing to copy: nothing copied.'

# --- the problem window: [Copy details] ... [Try again] [Close]
$w=New-YumProblemWindow -Heading 'Free RAM didn''t start.' -Message 'Nothing was changed.' -ActionText 'Try again' -Details 'details'
$ok=$w.FindName('Ok'); $cancel=$w.FindName('Cancel'); $copy=$w.FindName('CopyDetails')
Assert-That ([string]$ok.Content -eq 'Try again' -and $ok.Visibility -eq 'Visible' -and -not $ok.IsDefault) 'Try again is the main button.'
Assert-That ([string]$cancel.Content -eq 'Close' -and $cancel.IsDefault -and $cancel.IsCancel) 'Enter and Esc close it (closing does nothing).'
Assert-That ($null -ne $copy -and [string]$copy.Content -eq 'Copy details' -and [string]$copy.Tag -eq 'details') 'Copy details is there, with the details.'
$w.Close()
$w=New-YumProblemWindow -Heading 'x'
Assert-That ($w.FindName('Ok').Visibility -eq 'Collapsed' -and $null -eq $w.FindName('CopyDetails')) 'Without an action or details: just Close.'
$w.Close()
# Show-YumProblem: runs the action with its argument only after the button; a broken window falls back to a toast.
$script:Ran=$null
function New-YumProblemWindow { param($Title,$Heading,$Message,$ActionText,$Details) $o=[pscustomobject]@{Owner=$null}; $o | Add-Member -MemberType ScriptMethod -Name ShowDialog -Value { $true }; return $o }
Assert-That (Show-YumProblem -Heading 'Test' -ErrorInfo $com -ActionText 'Try again' -OnAction { param($a) $script:Ran=$a } -ActionArgument 'arg') 'The button answer comes back.'
Assert-That ($script:Ran -eq 'arg') 'Try again ran, with its argument.'
function New-YumProblemWindow { throw 'no window in this test' }
function Show-YumToast { param($Text,$Kind) $script:Toast=$Text }
$script:Ran=$null; $script:Toast=''
Assert-That (-not (Show-YumProblem -Heading 'Test 2' -ActionText 'Try again' -OnAction { $script:Ran='yes' })) 'No window: no action.'
Assert-That ($null -eq $script:Ran -and $script:Toast -eq 'Test 2') 'No window: the sentence still shows (toast).'

# --- the places in the spec (files of this change)
$mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1'))
Assert-That ($mw -notmatch 'check YUMRAM\.log' -and $mw -match "Show-YumProblem -Heading 'Free RAM didn''t start\.'[^\r\n]*-ActionText 'Try again'") 'Free RAM failure: a sentence and Try again, not "check YUMRAM.log".'
Assert-That ($mw -notmatch "'[^'\r\n]*(WS reduced|Shortfall|trim candidates|candidates only|follow-up pass)[^'\r\n]*'") 'Overview: no WS / Shortfall / candidates / passes.'
$hp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\HealthPage.ps1'))
Assert-That ($hp -notmatch 'see the log' -and @([regex]::Matches($hp,"Show-YumProblem -Heading 'The (health check|speed test|stability test) stopped before it finished\.'")).Count -eq 3) 'Health page: three failures with Try again.'
foreach($f in 'UI\GameLaunchDialog.ps1','UI\GameCpuProfilesDialog.ps1'){ $x=[IO.File]::ReadAllText((Join-Path $repoRoot $f)); Assert-That ($x -notmatch 'Details are in the log' -and $x -match "Show-YumProblem -Heading '[^']+couldn''t open\.'") "${f}: Try again instead of ""details are in the log""." }
$mr=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\MemoryReclaim.ps1')); $na=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Native.ps1'))
Assert-That ($mr -notmatch "Reason=\(?'[^']*(NTSTATUS|NtSet|Win32 \{)" -and $mr -notmatch 'Reason=\$_\.Exception\.Message' -and $na -notmatch "Reason='SetProcessWorkingSetSizeEx") 'Reclaim rows: no NTSTATUS or API names.'
$up=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Updates.ps1'))
Assert-That ($up -notmatch "throw \('The download does not match its (published|signed) SHA-256 \((expected|signed) \{0\}" -and $up -match "throw 'The update download was damaged, so YUMRAM didn''t install it\.") 'A damaged update download: no hashes on screen.'
# --- 5.28.9 (TODO 174): the rest of the list. Each check runs even when one before it fails (one run lists them all).
$fails=New-Object System.Collections.Generic.List[string]
function Test-Plain([string]$Name,[scriptblock]$Body){ try{ & $Body }catch{ $fails.Add(('{0}: {1}' -f $Name,$_.Exception.Message)) } }
function Get-FunctionText([string]$Text,[string]$Name){ $i=$Text.IndexOf("function $Name {"); if($i -lt 0){ throw "missing function $Name" }; $j=$Text.IndexOf("`nfunction ",$i+10); if($j -lt 0){ $j=$Text.Length }; return $Text.Substring($i,$j-$i) }
Test-Plain 'Update failures' {
    foreach($raw in 'The update manifest has an invalid SHA-256 line.','The signed manifest does not list YUMRAM-9.9.9.zip. Nothing was installed.','Core\Extra.ps1 changed after it was unpacked. Nothing was installed.','Exception calling "ExtractToDirectory" with "2" argument(s): "End of Central Directory record could not be found."','The update package does not contain App\YUMRAM.ps1.'){
        $p=ConvertTo-YumUpdateFailText -Message $raw
        Assert-That ($p -eq 'The update didn''t install. Nothing was changed - YUMRAM is still the old version and keeps working.') ("A failed update in plain words, not '{0}' (got '{1}')." -f $raw,$p)
    }
    Assert-That ((ConvertTo-YumUpdateFailText -Message 'The remote name could not be resolved: ''github.com''') -match '^YUMRAM couldn''t download the update\. .*internet connection') 'A network failure says to check the connection.'
    foreach($own in 'Version 9.9.9 is not signed yet - YUMRAM will try again later.','The update download was damaged, so YUMRAM didn''t install it. Nothing was changed - try again.'){ Assert-That ((ConvertTo-YumUpdateFailText -Message $own) -eq $own) "YUMRAM's own sentence passes: $own" }
    Assert-That ((Get-YumUpdaterStartProblem -HasExited $true -ExitCode 1603) -notmatch '(?i)code|1603') 'The updater''s exit code is logged, not shown.'
    $u=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Updates.ps1'))
    Assert-That ($u -notmatch "Could not reach GitHub: \{0\}" -and $u -notmatch 'no SHA-256 to verify' -and $u -notmatch "Could not go back: \{0\}" -and $u -notmatch "Message=\('The latest release tag") 'The update check and Go back say what happened in plain words (the error goes to the log).'
    Assert-That ((Get-FunctionText $u 'Install-YumUpdate') -match 'Message=\(ConvertTo-YumUpdateFailText -Message \$_\.Exception\.Message\)') 'A failed install shows the plain sentence.'
}
Test-Plain 'Reclaim and game rows' {
    $m=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\MemoryReclaim.ps1'))
    Assert-That ($m -notmatch "Action=[^;\r\n]*'(Emptied working set|Empty working sets|Trimmed part)") 'Reclaim rows: no "working set".'
    Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'Core\GameCpuProfiles.ps1')) -notmatch "'applied to \{0\} \(PID") 'Per-game CPU profile status: no PID.'
    $d=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Dialogs.ps1'))
    Assert-That ($d -notmatch '\(PID \{1\}\)\?|Force ending PID') 'End task asks without a PID.'
}
Test-Plain 'What''s on my PC research box' {
    $d=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Dialogs.ps1')); $r=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Research.ps1'))
    Assert-That ($d -notmatch 'Complete: \{2\}|Exhausted: \{4\}' -and $d -match 'SelectedResearch\.Text=\(\(Format-YumResearchSummary -Record \$r\)') 'The Research box has no "Complete: True".'
    Assert-That ($d -notmatch 'ResearchErrorState -NotePropertyValue \$workerErrorText' -and $d -notmatch "'Worker failure: \{0\}" -and $r -notmatch "'Research failed in \{0\} \[\{1\}\]" -and $r -notmatch "ResearchErrorState -NotePropertyValue \(\('\{0\}: \{1\}'") 'No error text or stack trace is stored for the screen.'
    $stack="System.Net.WebException: The operation has timed out`r`n   at System.Net.HttpWebRequest.GetResponse()`r`n   at <ScriptBlock>, C:\x\Research.ps1: line 9"
    $err=Format-YumResearchSummary -Record ([pscustomobject]@{ResearchStatus='Research Error';ResearchConfidence=40;ResearchComplete=$true;ResearchErrorState=$stack})
    Assert-That ($err -notmatch '(?i)exception|\bat |true|false|line \d' -and $err -match 'tried again on the next scan') ("A failed lookup in plain words: {0}" -f $err)
    $ok=Format-YumResearchSummary -Record ([pscustomobject]@{ResearchStatus='Organized';ResearchConfidence=92})
    Assert-That ($ok -eq "Lookup: Identified`nHow sure YUMRAM is: 92%") ("Identified, with how sure: {0}" -f $ok)
    Assert-That ((Format-YumResearchSummary -Record ([pscustomobject]@{ResearchStatus='Review'})) -eq 'Lookup: Not looked up yet') 'Not looked up yet, with the page''s own words.'
    # 5.28.9 (QA): a program never looked up is stored as 'Not Researched' - the box, the list's columns and the page's
    # status lines all say it in the page's own words, never the stored key or "research", "unresolved", "inventoried".
    Assert-That ((Format-YumResearchSummary -Record ([pscustomobject]@{ResearchStatus='Not Researched'})) -eq 'Lookup: Not looked up yet') 'Not Researched reads "Not looked up yet".'
    $ix=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Intelligence.xaml'))
    Assert-That ($ix -match 'Binding="\{Binding ResearchStatus\}" Value="Not Researched"><Setter TargetName="StText" Property="Text" Value="Not looked up yet"/>') 'The Checked? column says "Not looked up yet" for Not Researched.'
    Assert-That ($ix -match 'Binding="\{Binding Category\}" Value="Review Queue"><Setter TargetName="CatText" Property="Text" Value="Not looked up yet"/>') 'The Kind column says "Not looked up yet" for the Review Queue.'
    foreach($old in 'RUN RESEARCH is executing','Research complete — classified','starting queued manual retry','Starting queued manual retry','unresolved items','items inventoried','No research is required','Saved knowledge loaded','automatic research timed out','automatic research can retry','Results were organized from the successful portions'){
        Assert-That (-not $d.Contains($old)) ("What's on my PC no longer says: {0}" -f $old)
    }
}
Test-Plain 'Shipped words (no lookup jargon)' {
    # 5.28.9 (CEO, QA MUST 3): no text YUMRAM shows uses the lookup machinery's words - research, classified, cached,
    # queued, evidence, corroborate, inventory, knowledge, unresolved, executing, retry. Read: every XAML text, tooltip,
    # header, title and screen-reader name; every string with a space in UI\*.ps1 (not comments, log lines, -Context
    # names, throw texts); the reasons Core stores for the details box. Allowed: the stored keys the code compares
    # (never shown as they are), and real plain uses - a memory, disk or CPU cache, the "startup inventory" window,
    # "Will retry" (the page's own card), the crash check's evidence (Diagnostics).
    $family='(?i)\bresearch\w*|\bclassif\w*|\bcache[ds]?\b|\bqueue[ds]?\b|\bevidence\b|\bcorroborat\w*|\binventor(y|ied|ies)\b|\bknowledge\b|\bunresolved\b|\bexecuting\b|\bretr(y|ies|ied)\b'
    $keys=@('Research Error','Research Errors','Not Researched','Needs Research','Review Queue','Startup Inventory','Cached / Knowledge','Researching Item','Researching Local','Researching Online','{Binding ResearchStatus}')
    $plain=@(
        '(?i)(file|standby|memory|cpu|ram|windows''*|whole|spare ram as|standby) cache\b','(?i)\bcaches and leftovers','(?i)^cached files and pages','(?i)^cache \(ready to reuse\)$','(?i)\bcache (group|latency|moving|and memory lists)','(?i)large-cache','(?i)^cache \{0\}\{1\}$'
        '(?i)startup inventory','(?i)^advanced inventory$','(?i)\bwill retry\b','(?i)^Research worker\b.*'
    )
    $diag=$false; $hits=New-Object System.Collections.Generic.List[string]
    # Stored actions (ActionLane / Recommendation) are shown - through Get-YumLookupActionWords, so that is what is checked.
    $dxa=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Dialogs.ps1')); $ia=$dxa.IndexOf('$script:YumPlainLookupWords=@('); $ib=$dxa.IndexOf('function Update-YumIntelligenceActivityLook')
    . ([scriptblock]::Create($dxa.Substring($ia,$ib-$ia)))
    $actions=@(foreach($rf in (Get-ChildItem (Join-Path $repoRoot 'Core') -Filter *.ps1)+(Get-ChildItem (Join-Path $repoRoot 'UI') -Filter *.ps1)){ foreach($m in [regex]::Matches([IO.File]::ReadAllText($rf.FullName),"\b(ActionLane|Recommendation|Action)\s*=\s*'([^']+)'")){ $m.Groups[2].Value } }) | Select-Object -Unique
    $check={ param([string]$Where,[string]$Text)
        $t=$Text.Trim(); if(-not $t -or $t -notmatch $family -or $t -in $keys){ return }
        if($t -in $actions){ $t=Get-YumLookupActionWords $t; if($t -notmatch $family){ return } }   # a stored action is shown through its function
        $ps=@($plain); if($diag){ $ps+='(?i)\bevidence\b' }
        $rest=$t; foreach($p in $ps){ $rest=[regex]::Replace($rest,$p,'') }; if($rest -notmatch $family){ return }
        [void]$hits.Add(('{0}: {1}' -f $Where,$t.Substring(0,[Math]::Min(120,$t.Length))))
    }
    foreach($f in Get-ChildItem (Join-Path $repoRoot 'UI\Xaml') -Filter *.xaml){
        $diag=($f.Name -eq 'Diagnostics.xaml')
        $ln=[IO.File]::ReadAllLines($f.FullName)
        for($i=0;$i -lt $ln.Count;$i++){ foreach($m in [regex]::Matches($ln[$i],'\b(Text|Content|ToolTip|Header|Title|AutomationProperties\.Name|AutomationProperties\.HelpText)="([^"]*)"')){ & $check ('{0}:{1}' -f $f.Name,($i+1)) $m.Groups[2].Value } }
    }
    foreach($f in Get-ChildItem (Join-Path $repoRoot 'UI') -Filter *.ps1){
        $diag=($f.Name -eq 'DiagnosticsPage.ps1')
        $ln=[IO.File]::ReadAllLines($f.FullName)
        $mapA=[Array]::FindIndex($ln,[Predicate[string]]{ param($x) $x.StartsWith('$script:YumPlainLookupWords=@(') }); $mapB=[Array]::FindIndex($ln,[Predicate[string]]{ param($x) $x.StartsWith('function Update-YumIntelligenceActivityLook') })
        for($i=0;$i -lt $ln.Count;$i++){
            $l=$ln[$i]; if($l.Trim().StartsWith('#')){ continue }
            if($mapA -ge 0 -and $i -ge $mapA -and $i -le $mapB){ continue }   # the display functions' own from -> to lists
            $l=[regex]::Replace($l,'Write-YumLog\w*\s*(\([^;]*|[^;]*)|-Context\s+(''[^'']*''|"[^"]*")|throw\s*\(?\s*(''[^'']*''|"[^"]*")|\$[\w:]+(\.\w+)*|\[''\w+''\]','')
            foreach($m in [regex]::Matches($l,"'((?:[^']|'')*)'|""([^""]*)""")){ $s=$m.Groups[1].Value+$m.Groups[2].Value; if($s -match '\s'){ & $check ('{0}:{1}' -f $f.Name,($i+1)) $s } }
        }
    }
    $diag=$false
    foreach($f in Get-ChildItem (Join-Path $repoRoot 'Core') -Filter *.ps1){
        foreach($m in [regex]::Matches([IO.File]::ReadAllText($f.FullName),"\b(Reason|ResearchReason|UnknownReason)\s*(=|-NotePropertyValue)\s*\(?'([^']*)'")){ & $check ('{0} ({1})' -f $f.Name,$m.Groups[1].Value) $m.Groups[3].Value }
    }
    Assert-That ($hits.Count -eq 0) ("Shown words that should be plain:`n" + ($hits -join "`n"))
    # The words QA found, one by one (What's on my PC).
    $ix=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Intelligence.xaml')); $dx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Dialogs.ps1'))
    foreach($w in 'Checking now','Will retry','Already known','Identified','Not identified','Never touched','All items'){ Assert-That ($ix -match ('<ComboBoxItem Content="{0}" Tag="' -f $w)) ("The Show list says ""{0}"" like its card." -f $w) }
    Assert-That ($ix -notmatch 'researched automatically|online search only corroborates|Saved knowledge refreshes' -and $ix -match 'Expander Header="Details"' -and $ix -match 'Content="Look this item up again"') 'The page intro, the help text and the details box speak plainly.'
    Assert-That ($dx -notmatch 'classified records|manual retry queued|identity evidence|optional corroboration|Use Run Scan|Press Run Scan|Run Scan checks|research application failed|Starting queued manual|Manual research started|Researching unknown items') 'The status lines speak plainly and name the Identify programs button.'
    Assert-That ($dx -match "\('Saved on this PC $([char]0x2022) \{0:N0\} programs' -f" -and $dx -match 'Lookup finished') 'Saved programs and finished lookups in the page''s words.'
}
Test-Plain 'Engine words reach the screen plain' {
    # 5.28.9 (CEO, QA MUST 3, groups B-D): the display boundary. The lookup engine's own texts - its progress messages
    # (Set-YumResearchStatus), the reasons, clues, sources and actions it stores, the list's category and status keys -
    # reach the screen only through one function per kind (status line, action, details, name, category). Those
    # functions are tested here directly: every text the engine has, plus made-up ones, must come out without the word
    # family - "quarantine" included, the antivirus's word. And no display site shows an engine value raw.
    $family='(?i)\bresearch\w*|\bclassif\w*|\bcache[ds]?\b|\bqueue[ds]?\b|\bevidence\b|\bcorroborat\w*|\binventor(y|ied|ies)\b|\bknowledge\b|\bunresolved\b|\bexecuting\b|\bretr(y|ies|ied)\b|\bquarantin\w*'
    $dx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Dialogs.ps1'))
    $a=$dx.IndexOf('$script:YumPlainLookupWords=@('); $b=$dx.IndexOf('function Update-YumIntelligenceActivityLook')
    Assert-That ($a -gt 0 -and $b -gt $a) 'The display functions are in Dialogs.ps1.'
    . ([scriptblock]::Create($dx.Substring($a,$b-$a)))
    $tok=$null;$err=$null; $dast=[Management.Automation.Language.Parser]::ParseInput($dx,[ref]$tok,[ref]$err)
    foreach($fn in 'Get-YumResearchStageWords','Get-YumOrganizeChoices','Get-YumOrganizeLabel','Format-YumResearchSummary'){
        $def=$dast.Find({ param($x) $x -is [Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $fn },$true)
        Assert-That ($null -ne $def) ("{0} is in Dialogs.ps1." -f $fn); . ([scriptblock]::Create($def.Extent.Text))
    }
    $hits=New-Object System.Collections.Generic.List[string]
    $try={ param([string]$Kind,[string]$In,[string]$Out) if($Out -match $family){ [void]$hits.Add(('{0}: {1}  ->  {2}' -f $Kind,$In.Substring(0,[Math]::Min(80,$In.Length)),$Out)) } }
    # Every text in the engine (not log lines, throws, comparisons or file names), through every kind.
    $engine=New-Object System.Collections.Generic.List[string]
    foreach($rel in 'Core\Research.ps1','Core\Intelligence.ps1','Core\Scanner.ps1','UI\Dialogs.ps1'){
        $t2=$null;$e2=$null; $ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $repoRoot $rel),[ref]$t2,[ref]$e2)
        foreach($s in $ast.FindAll({ param($x) $x -is [Management.Automation.Language.StringConstantExpressionAst] -or $x -is [Management.Automation.Language.ExpandableStringExpressionAst] },$true)){
            $v=[string]$s.Value; if($v -notmatch $family -or $v -match '\\|\.json|\.log|^\(\?i\)'){ continue }
            $p=$s.Parent; $skip=$false
            while($null -ne $p){
                if($p -is [Management.Automation.Language.CommandAst] -and $p.GetCommandName() -match '^(Write-YumLog\w*|Write-Verbose|Write-Debug|Add-Content|Out-File|Set-Content)$'){ $skip=$true; break }
                if($p -is [Management.Automation.Language.ThrowStatementAst]){ $skip=$true; break }
                if($p -is [Management.Automation.Language.StatementBlockAst] -or $p -is [Management.Automation.Language.FunctionDefinitionAst]){ break }
                $p=$p.Parent
            }
            if(-not $skip){ [void]$engine.Add($v) }
        }
    }
    $made=@('Research quarantined; cache queue evidence','Corroboration unresolved','Unknown research thing happened','Queued for retry','Knowledge base executing','Startup Inventory','Unknown / Quarantine for Review','Review Queue','Classified by evidence score 12','something plain')
    $all=@($engine)+$made | Select-Object -Unique
    Assert-That ($engine.Count -gt 60) ("The engine's texts were read ({0})." -f $engine.Count)
    foreach($v in $all){
        & $try 'action' $v (Get-YumLookupActionWords $v)
        & $try 'details' $v (Get-YumLookupDetailWords -Text $v)
        & $try 'finished' $v (Get-YumLookupStatusWords -Stage 'Complete' -Message $v)
        & $try 'category' $v (Get-YumOrganizeLabel -Category $v)
        & $try 'lookup summary' $v (Format-YumResearchSummary -Record ([pscustomobject]@{ResearchStatus=$v;ResearchConfidence=0}))
    }
    foreach($st in 'Started','QueueStarted','Queued','Researching Item','Researching Local','Researching Online','Cached','Organized','Unknown','Research Error','Complete','QueueComplete','Idle','Made-up stage'){
        & $try 'stage' $st (Get-YumLookupStatusWords -Stage $st -Message 'Research queue complete; corroboration quarantined')
        & $try 'stage words' $st (Get-YumResearchStageWords -Stage $st)
    }
    & $try 'name' 'Review Research Queue' (Get-YumLookupNameWords 'Review Research Queue')
    Assert-That ((Get-YumLookupNameWords 'Cache Cleaner Pro') -ceq 'Cache Cleaner Pro') 'A program''s own name is shown as it is.'
    Assert-That ($hits.Count -eq 0) ("Engine texts that would reach the screen in lookup words:`n" + ($hits -join "`n"))
    # QA's own examples, word for word, and the fallbacks.
    Assert-That ((Get-YumLookupStatusWords -Stage 'Complete' -Message 'Research queue complete: 12 researched; 3 resolved from Review; 2 unresolved -> Unknown; 1 research errors pending retry.') -ceq 'Lookup finished: 12 looked up, 3 identified, 2 not identified, 1 will be tried again.') 'The finished line is built from the counts.'
    Assert-That ((Get-YumLookupStatusWords -Stage 'Complete' -Message ("Research queue complete: 1 researched; 0 resolved from Review; 1 unresolved {0} Unknown; 0 research errors pending retry." -f [char]0x2192)) -match '^Lookup finished: 1 looked up') 'The arrow the engine writes is read too.'
    Assert-That ((Get-YumLookupStatusWords -Stage 'Research Error' -Message 'Research service failed; item was terminally quarantined for retry/diagnostics: timeout') -ceq 'The lookup did not work this time - it is tried again on the next scan.') 'A lookup error never shows the engine message.'
    Assert-That ((Get-YumLookupActionWords 'Research/review before management') -ceq 'Look it up before YUMRAM manages it') 'Actions in plain words.'
    Assert-That ((Get-YumLookupActionWords 'Research quarantine queue') -ceq 'YUMRAM leaves it alone until it is sure what it is.') 'An action that cannot be said plainly gets the plain fallback.'
    Assert-That ((Get-YumLookupDetailWords -Text '') -ceq '' -and (Test-YumLookupWordsPlain 'Lookup finished') -and -not (Test-YumLookupWordsPlain 'Item quarantined') -and -not (Test-YumLookupWordsPlain 'cached research')) 'The family check.'
    Assert-That ((Get-YumLookupDetailWords -Text 'Publisher corroborated by registry; Evidence score: 40 (Weak)') -ceq 'The publisher matches the installed programs list; Match score: 40 (Weak)') 'Clues in plain words.'
    Assert-That ((Get-YumOrganizeLabel -Category 'Unknown / Quarantine for Review') -ceq 'Not identified') 'Never "quarantine" on this page.'
    # Every place that shows an engine value goes through its function.
    $raw=[regex]::Matches($dx,'ConvertTo-YumPlainLookupText').Count
    Assert-That ($raw -eq 4) ("The word mapper is only used inside the display functions ({0})." -f $raw)
    foreach($site in '$State.ActivityDetail.Text=(Get-YumLookupStatusWords -Stage ''Complete'' -Message $message)','$State.ActivityDetail.Text=(Get-YumLookupStatusWords -Stage ''Research Error'')','ForEach-Object { Get-YumLookupActionWords $_ }','(Get-YumLookupDetailWords -Text ([string]$r.Reason)),(Get-YumLookupDetailWords -Text $unknownReason),(Get-YumLookupDetailWords -Text $sources','("`nNow: {0}" -f (Get-YumResearchStageWords -Stage $liveStage))','(Get-YumLookupNameWords $name)','(Get-YumOrganizeLabel ([string]$r.Category))','(Get-YumOrganizeLabel ([string]$r.Placement))'){
        Assert-That ($dx.Contains($site)) ("Shown through its function: {0}" -f $site)
    }
    Assert-That ($dx -notmatch 'Live progress: \{0\}') 'No raw engine stage on the selected item.'
    Assert-That ([regex]::Matches($dx,'Text=\(?\$(message|liveMessage)\b|-f \$index,\$total,\$name,\$message|SelectedAction\.Text=\[string\]\$r\.ActionLane|Text=\$r\.(ActionLane|Recommendation|ResearchReason|UnknownReason)\b').Count -eq 0) 'No raw engine message, action or reason on screen.'
    # The list shows Category and status through triggers: every stored key with a lookup word has its plain trigger.
    $ix=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Intelligence.xaml'))
    # Every Category value assigned anywhere in Core or UI: plain as it is, or the Kind column has a trigger for it (QA).
    $cats=@(foreach($rf in (Get-ChildItem (Join-Path $repoRoot 'Core') -Filter *.ps1)+(Get-ChildItem (Join-Path $repoRoot 'UI') -Filter *.ps1)){ foreach($m in [regex]::Matches([IO.File]::ReadAllText($rf.FullName),"\w*Category\s*(=|-NotePropertyValue)\s*'([^']+)'")){ $m.Groups[2].Value } }) | Select-Object -Unique
    Assert-That (@($cats).Count -gt 10 -and $cats -contains 'Startup Inventory') ("The stored categories were read ({0})." -f @($cats).Count)
    foreach($k in $cats){ if($k -match $family){ Assert-That ($ix -match ('Binding Category\}" Value="'+[regex]::Escape($k)+'"><Setter TargetName="CatText"')) ("The Kind column says {0} plainly." -f $k) } }
    # QA's clumsy lines read as whole sentences.
    $read=@{ 'Existing protected classification'='Already known as protected'; 'Startup inventory source'='Found in the startup entries'; 'Research completed; identity unresolved'='Looked up; not identified'; 'Not Researched'='Not looked up yet'; 'Signer matches publisher evidence'='Signer matches the publisher'; 'Research failed in Researching Online; item remains queued for retry.'='The lookup did not work this time; it is tried again on the next scan.'; 'The lookup did not finish (Researching Online): timeout'='The lookup did not finish: timeout'; 'Research failed in Research pipeline: timeout'='The lookup did not finish: timeout'; 'Research failed in Researching Online: timeout'='The lookup did not finish: timeout'; 'The lookup did not finish (Research pipeline): timeout'='The lookup did not finish: timeout'; 'Research completed; corroboration insufficient; quarantined'='Looked up; not sure enough, so YUMRAM leaves it alone'; 'Research completed without sufficient corroboration.'='Looked up, but not sure enough to identify it.' }
    foreach($k in $read.Keys){ Assert-That ((Get-YumLookupDetailWords -Text $k) -ceq $read[$k]) ("Reads well: {0}" -f $k) }
    foreach($k in 'Not Researched','Needs Research','Research Error','Researching','Researching Local','Researching Online','Cached'){ Assert-That ($ix -match ('Binding ResearchStatus\}" Value="'+[regex]::Escape($k)+'"><Setter TargetName="StText"')) ("The list says {0} plainly." -f $k) }
    Assert-That ($ix -notmatch '(?i)(Text|Content|ToolTip|Header|Title|Property="Text" Value)="[^"]*quarantin') 'Never "quarantine" on this page.'
}
Test-Plain 'Window failures' {
    $d=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Dialogs.ps1'))
    Assert-That ($d -notmatch 'Show-YumMessage -Message \(?("[^"]*\{0\}" -f )?\$_\.Exception\.Message' -and @([regex]::Matches($d,"Show-YumProblem -Heading '(?:[^']|'')+couldn''t open\.'")).Count -ge 5) 'Windows that could not open say so with Try again, not the raw error.'
    Assert-That ($d -notmatch '\$s\.Tag\.(Status\.)?Text=\$_\.Exception\.Message') 'About: Check for updates and Go back show plain words.'
}
if($fails.Count){ throw ("FAIL ({0}):`n - {1}" -f $fails.Count,($fails -join "`n - ")) }
# Still to change in files another change owns (5.28.8): take a file off once no sentence in it sends you to the log.
$pending=@()
foreach($f in Get-ChildItem -LiteralPath (Join-Path $repoRoot 'UI'),(Join-Path $repoRoot 'Core') -Filter *.ps1 -File){
    $rel=$f.FullName.Substring($repoRoot.Length+1); $x=((([IO.File]::ReadAllText($f.FullName)) -split "?
") | Where-Object { $_.Trim() -notmatch '^#' }) -join "
"   # whole-line comments are not on screen
    $has=($x -match "['""][^'""\r\n]*\s[^'""\r\n]*(?i:YUMRAM\.log|see the log|in the log)")   # a sentence that sends you to the log
    if($rel -in $pending){ Assert-That $has ("{0} has no ""check YUMRAM.log"" left - take it off the pending list in this test." -f $rel); continue }
    Assert-That (-not $has) ("{0} still says ""check YUMRAM.log"" without a button." -f $rel)
}
'PlainWordsTest passed.'
