#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.8 (CEO group 4, QA's known-bug list): results that were wrong or misleading - a failed read shown as "nothing
# found", Disk cleanup's "nothing to undo" on Windows.old / FOUND.000 / C:\AMD / C:\NVIDIA, Game Launch dropping
# unsaved changes and removing without asking, Microsoft Defender rows on the Security page, the "4,5" memory goal,
# and footer messages replaced after 0.25 s.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$n=0; function Pass { $script:n++ }
function Import-YumTestFunction([string]$File,[string]$Name){
    # One function from a UI file, without running the rest of it.
    $ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $repoRoot $File),[ref]$null,[ref]$null)
    $fn=$ast.Find({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq $Name },$true)
    if($null -eq $fn){ throw "FAIL: $Name not found in $File" }
    . ([scriptblock]::Create($fn.Extent.Text)); Set-Item -Path ("Function:\script:$Name") -Value (Get-Item "Function:\$Name").ScriptBlock
}
function Read-YumSource([string]$File){ return [IO.File]::ReadAllText((Join-Path $repoRoot $File)) }

# --- Disk cleanup: "Can I undo it?" is true for every category
$safe='Your own files are never in these folders'
foreach($k in 'PreviousWindows','DiskCheck','DriverSetup'){ $u=Get-YumCleanupUndoText -Key $k; Assert-That ($u -notmatch $safe -and $u -match '^No\.|^No,') ("{0}: says it cannot be undone and does not promise your files are never there: {1}" -f $k,$u) }; Pass
Assert-That ((Get-YumCleanupUndoText -Key 'PreviousWindows') -match 'go back' -and (Get-YumCleanupUndoText -Key 'DiskCheck') -match 'your own files' -and (Get-YumCleanupUndoText -Key 'DriverSetup') -match 'C:\\AMD') 'Each says why in plain words.'; Pass
Assert-That ((Get-YumCleanupUndoText -Key 'OldInstallers') -match 'Recycle Bin' -and (Get-YumCleanupUndoText -Key 'Recycle') -match 'permanent' -and (Get-YumCleanupUndoText -Key 'Browser') -match $safe -and (Get-YumCleanupUndoText -Key 'UserTemp') -notmatch $safe) 'Installers can be put back; the Recycle Bin is permanent; a cache keeps the promise, a Temp folder cannot.'; Pass
$cats=@(Get-YumDiskJunkCategories)
foreach($c in $cats){ $u=Get-YumCleanupUndoText -Key ([string]$c.Key); if([string]$c.Effect -match '(?i)open the folder first|Open folder first|go back to the previous Windows'){ Assert-That ($u -notmatch $safe) ('{0} may hold your files - no "never in these folders": {1}' -f $c.Key,$u) } }; Pass
Assert-That ((Read-YumSource 'UI\DiskCleanupPage.ps1') -match 'ExplainUndo\.Text=Get-YumCleanupUndoText') 'The page uses the per-category text.'; Pass

# --- A failed read is never "nothing found"
$cm=Read-YumSource 'UI\ContextMenuDialog.ps1'
Assert-That ($cm -match '\$failed=\$true' -and $cm -match 'could not read the right-click menu this time' -and $cm -match 'if\(\$failed\)\{') 'Right-click menu: a read that failed or timed out says so.'; Pass
$dc=Read-YumSource 'UI\DiskCleanupPage.ps1'
Assert-That ($dc -match 'YumScanFailed' -and $dc -match 'could not finish this time' -and $dc -match 'if\(\$failed -and \$rows\.Count -eq 0\)') 'Leftovers: a scan that failed says so instead of "Nothing found".'; Pass

# --- Game Launch: Remove asks; closing with a broken entry warns before dropping changes
$gl=Read-YumSource 'UI\GameLaunchDialog.ps1'
$rm=$gl.Substring($gl.IndexOf('$ui.RemoveGame.Add_Click'),900)
Assert-That ($rm.IndexOf('MessageBoxButton]::YesNo') -gt 0 -and $rm.IndexOf('MessageBoxButton]::YesNo') -lt $rm.IndexOf('$st.Games.RemoveAt')) 'Remove asks before anything is removed.'; Pass
$cl=$gl.Substring($gl.IndexOf('$w.Add_Closing'),1400)
Assert-That ($cl -match 'if\(\$bad\)\{' -and $cl -match 'lose the unsaved changes' -and $cl -match '\$e\.Cancel=\$true' -and $cl -notmatch 'Save-YumGameLaunchEditor -State \$st -Quiet') 'Closing with a problem entry asks first (and shows the problem).'; Pass

# --- Security page: no Microsoft Defender rows; an earlier boost can still be undone
$sc=(Get-Command Get-YumSecurityChecks).ScriptBlock.ToString()
Assert-That ($sc -notmatch 'Get-MpPreference|Get-MpComputerStatus|IsTamperProtected|PUAProtection|EnableControlledFolderAccess|ExclusionPath|Get-YumDefenderBoostStatus') 'Security checks read no Defender settings.'; Pass
$sp=Read-YumSource 'UI\SecurityPage.ps1'
Assert-That ($sp -match 'Only do this if one of these blocks a program you need' -and $sp -match 'Question,\[System\.Windows\.MessageBoxResult\]::Cancel\)') 'Undo asks with Cancel as the default and says keeping the protections is safer.'; Pass
Assert-That ((Get-Content -Raw (Join-Path $repoRoot 'Core\Admin\SystemAdmin.ps1')) -notmatch '(?i)DisableRealtimeMonitoring|ExclusionPath|ExclusionProcess|ExclusionExtension') 'The administrator helper cannot switch Defender''s real-time protection off or add exclusions.'; Pass
Assert-That ($sp -notmatch "'(quickscan|pua|defboost)' \{" -and $sp -match "'defundo' \{" -and $sp -notmatch "'Core\\Defender\.ps1'") 'No Defender scan/PUA/boost actions; Undo stays; background jobs skip Defender.ps1.'; Pass
Import-YumTestFunction 'UI\SecurityPage.ps1' 'Get-YumDefenderUndoRow'
function Get-YumDefenderUndo { $null }
Assert-That (@(Get-YumDefenderUndoRow).Count -eq 0) 'No boost record: no Defender line at all.'; Pass
function Get-YumDefenderUndo { [pscustomobject]@{Entries=@([pscustomobject]@{Key='pua';Value=0;Name='PUA'},[pscustomobject]@{Key='netprot';Value=0;Name='Web'})} }
$ur=@(Get-YumDefenderUndoRow)
Assert-That ($ur.Count -eq 1 -and $ur[0].Action -eq 'defundo' -and $ur[0].State -eq 'Good' -and $ur[0].Text -match '2 extra' -and $ur[0].Text -match 'Keep them' -and ([string]$ur[0].Text+' '+$ur[0].Advice) -notmatch '(?i)turn (Defender|it) off|put Defender back') ('An earlier boost: shown on its own, advice is to keep it, Undo only if something is blocked: '+$(if($ur.Count){$ur[0].Text}else{'none'})); Pass
Assert-That ([bool]$ur[0].Known) 'The line stays in Simple view (Known), not folded into "other checks are fine".'; Pass
Remove-Item Function:\Get-YumDefenderUndo -ErrorAction SilentlyContinue
# QA (f235100): Undo was judged by the helper finishing - a write Tamper Protection refused still said "back" and
# deleted the record. Now judged by what Defender reads back.
$ue=@([pscustomobject]@{Key='pua';Value=0;Guid='';Name='PUA'},[pscustomobject]@{Key='netprot';Value=0;Guid='';Name='Web'},[pscustomobject]@{Key='asr-wmi';Value=-1;Guid='e6db77e5-3df2-4cf1-b95a-636979351e5b';Name='WMI'})
$stBack=[pscustomobject]@{Items=@([pscustomobject]@{Key='pua';Current=0},[pscustomobject]@{Key='netprot';Current=0},[pscustomobject]@{Key='asr-wmi';Current=-1})}
$stKept=[pscustomobject]@{Items=@([pscustomobject]@{Key='pua';Current=1},[pscustomobject]@{Key='netprot';Current=0},[pscustomobject]@{Key='asr-wmi';Current=1})}
Assert-That (@(Get-YumDefenderUndoLeft -Entries $ue -Status $stBack).Count -eq 0) 'Undo: everything read back as before -> nothing left.'; Pass
$lf=@(Get-YumDefenderUndoLeft -Entries $ue -Status $stKept)
Assert-That ($lf.Count -eq 2 -and (@($lf | ForEach-Object Key) -join ',') -eq 'pua,asr-wmi') 'Undo: entries Windows kept stay recorded.'; Pass
Assert-That (@(Get-YumDefenderUndoLeft -Entries $ue -Status $null).Count -eq 3 -and @(Get-YumDefenderUndoLeft -Entries $ue -Status ([pscustomobject]@{Items=@()})).Count -eq 3) 'Undo: settings unreadable or unknown -> nothing is forgotten.'; Pass
$sp2=Read-YumSource 'UI\SecurityPage.ps1'; $ub=$sp2.Substring($sp2.IndexOf('elseif($j.IsUndo){'),1400)
Assert-That ($ub -match 'Get-YumDefenderUndoLeft' -and $ub -match 'if\(\$left\.Count\)\{ Save-YumDefenderUndo -Entries \$left \}' -and $ub -match 'Get-YumDefenderUndoMessage -Back \$back -Left \$left' -and $ub -notmatch "^\s*elseif\(\`$j\.IsUndo\)\{\s*Clear-YumDefenderUndo; \`$msg='Defender is back") 'The undo result says which protections Windows kept and keeps them for another try.'; Pass
$m0=Get-YumDefenderUndoMessage -Back 3 -Left @()
$m1=Get-YumDefenderUndoMessage -Back 0 -Left @($lf) -Tamper $true
$m2=Get-YumDefenderUndoMessage -Back 1 -Left @($lf[0]) -Tamper $false
$m3=Get-YumDefenderUndoMessage -Back 0 -Left @($ue) -Readable $false
Assert-That ($m0 -match 'back to the settings') 'Undo worked: says so.'; Pass
Assert-That ($m1 -match '^Windows blocked the change \(PUA, WMI\): Tamper Protection is on' -and $m1 -match 'stay on, which is safe' -and $m1 -match 'Protection history, select that block and choose Allow \(or Restore' -and $m1 -match 'no Allow button for blocks by this rule\.' -and $m1 -notmatch 'blocked website') ('Tamper Protection refused: says Windows blocked it, why, and what to do: '+$m1); Pass
Assert-That ($m2 -match '^Undo: 1 put back, but Windows blocked the change for 1 \(PUA\): a policy .* keeps it as it is\. It stays on, which is safe\.' -and $m1 -match 'keeps them as they are\. They stay on') ('Partly refused by a policy: '+$m2); Pass
Assert-That ($m3 -match 'could not be confirmed' -and $m3 -match 'Nothing was forgotten') 'Unreadable: not confirmed, nothing forgotten.'; Pass
$m4=Get-YumDefenderUndoMessage -Back 1 -Left @([pscustomobject]@{Key='asr-old';Value=0;Name='Old rule'}) -Tamper $true -Status $stBack
$m5=Get-YumDefenderUndoMessage -Back 0 -Left @($lf[0],[pscustomobject]@{Key='asr-old';Value=0;Name='Old rule'}) -Tamper $true -Status $stKept
Assert-That ($m4 -match '^Undo: 1 put back\. YUMRAM could not check Old rule' -and $m4 -notmatch 'blocked') ('A key this YUMRAM does not handle is "could not check", not "Windows blocked": '+$m4); Pass
Assert-That ($m5 -match '^Windows blocked the change \(PUA\)' -and $m5 -match 'could not check Old rule') ('Blocked and unchecked are named apart: '+$m5); Pass
$m6=Get-YumDefenderUndoMessage -Back 0 -Left @([pscustomobject]@{Key='netprot';Value=0;Name='Web'},[pscustomobject]@{Key='asr-wmi';Value=-1;Name='WMI'},[pscustomobject]@{Key='asr-email';Value=-1;Name='Email'}) -Tamper $true
Assert-That ($m6 -notmatch 'Protection history' -and $m6 -match 'no Allow button for blocks by these rules\.' -and $m6 -match 'no Allow button for a blocked website\.') ('Only rules and web blocking left: no Allow promise that is not true: '+$m6); Pass
foreach($m in @($m1,$m2,$m3,$m4,$m5,$m6)){ Assert-That ($m -notmatch '(?i)turn (off|it off)|switch (off|it off)|disable') ('Never suggests switching protection off: '+$m) }; Pass

# --- Memory goal and CPU balance accept "4,5"
$mw=Read-YumSource 'UI\MainWindow.ps1'
Assert-That ($mw -match [regex]::Escape("TargetBox.Text.Trim().Replace(',','.'),[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture")) 'The memory goal reads "4,5" as 4.5.'; Pass
$dl=Read-YumSource 'UI\Dialogs.ps1'
Assert-That (([regex]::Matches($dl,[regex]::Escape(".Text).Trim().Replace(',','.'),[Globalization.NumberStyles]::Float"))).Count -ge 2) 'CPU balance percentages read "4,5" too.'; Pass
$v=0.0; Assert-That ([double]::TryParse('4,5'.Replace(',','.'),[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$v) -and $v -eq 4.5) '"4,5" -> 4.5'; Pass

# --- Footer: a message from something you did stays; the monitor's routine line waits
Import-YumTestFunction 'UI\MainWindow.ps1' 'Set-YumFooter'
$saveUi=$script:Yum['Ui']; $saveHold=$script:Yum['FooterHoldUntil']
try{
    $script:Yum['Ui']=@{Footer=[pscustomobject]@{Text=''}}; $script:Yum['FooterHoldUntil']=$null
    Set-YumFooter -Routine 'Everything looks comfy'
    Assert-That ($script:Yum.Ui.Footer.Text -eq 'Everything looks comfy') 'With nothing to keep, the routine line shows.'; Pass
    Set-YumFooter ' Free RAM failed - check YUMRAM.log.'
    Set-YumFooter -Routine 'Everything looks comfy'
    Assert-That ($script:Yum.Ui.Footer.Text -match 'Free RAM failed') 'The next monitor tick does not replace the message.'; Pass
    $script:Yum['FooterHoldUntil']=[datetime]::UtcNow.AddSeconds(-1)
    Set-YumFooter -Routine 'Everything looks comfy'
    Assert-That ($script:Yum.Ui.Footer.Text -eq 'Everything looks comfy') 'After 8 s the routine line comes back.'; Pass
}finally{ $script:Yum['Ui']=$saveUi; $script:Yum['FooterHoldUntil']=$saveHold }
# QA (a3960ee): the almost-full warning replaced "Freeing RAM now" / "Free RAM failed" every tick - it waits too, and says so while Free RAM runs.
Assert-That (([regex]::Matches($mw,'Set-YumFooter -Routine')).Count -eq 6 -and $mw -match 'Emergency\)\{\$rb=' -and $mw -match 'Free RAM is working on it now') 'All six monitor lines wait for an action message; almost-full says when Free RAM is already running.'; Pass

"MisleadingResultsTest passed ($n checks)."
