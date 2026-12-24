#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (lines 203, 204, 205, 207, 208): only a Quick or Full scan that ran to its end replaces the last result; a find
# counts for as long as it is still there; "Mark as known" is about the problems that were there, a new one counts again.
# The scanner is a stand-in (Tests\VirusScanTest.ps1 runs the real one); every file is made here.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $repoRoot 'Core\HealthCheck.ps1'),[ref]$null,[ref]$null)
function Get-Step([string]$Name){ $c=$ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.CommandElements.Count -ge 3 -and $n.CommandElements[1].Extent.Text -eq "'$Name'" },$true) | Select-Object -First 1; [scriptblock]::Create($c.CommandElements[2].ScriptBlock.EndBlock.Extent.Text) }
$scanStep=Get-Step 'Virus scan'; $protectionStep=Get-Step 'Protection'
$box=Join-Path $env:TEMP ('yumkept-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $box | Out-Null
$saved=@($script:Yum.ConfigDirectory,$script:Yum.ConfigFile)
try{
    $script:Yum.ConfigDirectory=$box; $script:Yum.ConfigFile=Join-Path $box 'config.json'; New-Item -ItemType Directory (Join-Path $box 'clamav') | Out-Null
    foreach($k in 'OwnScanLast','OwnScanWhole','OwnScanFiles','OwnScanFound'){ $script:Yum.Config.Remove($k) }
    function Get-YumThreatDbInfo { [pscustomobject]@{Built=(Get-Date);Version='test';Hashes=1} }
    function Save-YumConfig { return $true }
    $script:Finds=@(); $script:Shared=$null
    function Initialize-YumScanEngine {
        $e=[pscustomobject]@{RegexBudgetHits=0;Skipped=0;LinksSkipped=0;OnlineOnlySkipped=0;BigSkippedTotal=0;PartlyRead=0;Errors=0;Excluded=0;Report=[pscustomobject]@{Skipped=0};RuleCount=1;HashCount=1;CleanSkipped=0;ChangedDuringScan=0;StreamsScanned=0}
        $e | Add-Member ScriptMethod LoadCleanCache { }; $e | Add-Member ScriptMethod SaveCleanCache { }; $e | Add-Member ScriptMethod ForgetCleanCache { }
        $e | Add-Member ScriptMethod ScanTree { param($t,$s,$x) $s.Files=5; foreach($f in $script:Finds){ [void]$s.Found.Add($f) } }
        return $e
    }
    function Get-YumScanBigSkipped { param($Engine) }
    function Select-YumCountedScanFinds { param($Found) [pscustomobject]@{Kept=@($Found);Dropped=@()} }
    function New-Find([string]$Path,[string]$Threat='Test_Rule',[string]$Layer='rule'){ [pscustomobject]@{Path=$Path;Threat=$Threat;Layer=$Layer;Detail=''} }
    function Invoke-TestScan([object[]]$Finds,[switch]$Whole,[switch]$Stop){
        # As the Security page does it: the scan, then what it saves.
        $script:Finds=@($Finds | Where-Object { $_ }); $sh=[hashtable]::Synchronized(@{Cancel=[bool]$Stop;Found=[Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList))})
        $r=Invoke-YumOwnScan -Targets @($box) -Shared $sh -Whole:$Whole
        if($r.Whole){ Save-YumOwnScanState -Files $r.Files -Found @($r.Found).Count -Rules 1 -Hashes 1 }
        return $r
    }
    function Get-Rows { return @(& $scanStep) }

    # ---- 203. No scan yet, then only a stopped one: no scan has run to its end.
    $r=Invoke-TestScan -Whole -Stop
    $v=@(Get-Rows); Assert-That ($v.Count -eq 1 -and $v[0].State -eq 'Warning' -and $v[0].Text -ceq 'No scan has run to its end yet.') ('After a stopped first scan: {0}' -f $v[0].Text)
    $a=Join-Path $box 'a.bin'; $b=Join-Path $box 'b.bin'; foreach($f in $a,$b){ [IO.File]::WriteAllText($f,'x') }
    $r=Invoke-TestScan -Finds (New-Find $a),(New-Find $b) -Whole
    Assert-That ($r.Whole -and (Get-YumOwnScanState).Found -eq 2) 'A Full scan with two finds counts.'
    $when=(Get-YumOwnScanState).LastScan
    # One clean file, a clean USB drive or download, a Quick scan stopped at once: nothing is forgotten.
    foreach($how in @{},@{Whole=$true;Stop=$true}){
        $r=Invoke-TestScan @how
        $v=@(Get-Rows); $s=Get-YumOwnScanState
        Assert-That (-not $r.Whole -and $s.Found -eq 2 -and $s.LastScan -eq $when -and $v.Count -eq 1 -and $v[0].State -eq 'Warning' -and $v[0].Name -ceq 'The last virus scan found 2 things') ('The finds stay after another scan ({0}).' -f $v[0].Name)
        Assert-That (@(Get-YumLastScanFinds).Count -eq 2) 'The page lists them, also after a new start.'
    }
    # Another scan that finds something adds to them.
    $c=Join-Path $box 'c.bin'; [IO.File]::WriteAllText($c,'x'); [void](Invoke-TestScan -Finds (New-Find $c))
    Assert-That ((Get-YumOwnScanState).Found -eq 3) 'A find of a folder scan is added.'
    # The page's rows.
    $rows=@(New-YumScanFindRow -Find (New-Find $c)); $old=@((New-YumScanFindRow -Find (New-Find $a)),(New-YumScanFindRow -Find (New-Find $c)),(New-YumScanFindRow -Find (New-Find (Join-Path $box 'gone.bin'))))
    $keep=@(Get-YumEarlierFindRows -Result ([pscustomobject]@{Whole=$false}) -Rows $rows -Earlier $old)
    Assert-That ($keep.Count -eq 1 -and $keep[0].Data.Path -eq $a) 'The list keeps what is still there and not found again.'
    Assert-That (-not @(Get-YumEarlierFindRows -Result ([pscustomobject]@{Whole=$true}) -Rows $rows -Earlier $old).Count) 'A scan that ran to its end replaces the list.'
    Assert-That (@(Get-YumEarlierFindRows -Result ([pscustomobject]@{Success=$false}) -Rows @() -Earlier $old).Count -eq 2) 'A scan that broke off keeps the list.'

    # ---- An old scan or a missing threat list doesn't hide them.
    $script:Yum.Config['OwnScanLast']=(Get-Date).AddDays(-30).ToString('o'); $script:Yum.Config['OwnScanWhole']=$script:Yum.Config['OwnScanLast']
    $v=@(Get-Rows); Assert-That ($v.Count -eq 2 -and $v[0].Name -match 'found 3 things' -and $v[1].Name -ceq 'No virus scan for a while') 'Finds of an old scan are still named.'

    # ---- 205. Dealt with: the line goes at the next check.
    [void](Invoke-TestScan -Finds (New-Find $a),(New-Find $b),(New-Find 'C:\Example\app.exe>memory (PID 77)' 'Test_Memory' 'memory') -Whole)
    Assert-That ((Get-YumOwnScanState).Found -eq 3) 'A find in a running program counts.'
    Remove-YumLastScanFind -Path 'C:\Example\app.exe>memory (PID 77)' -Why 'the program was ended'
    Remove-Item -LiteralPath $a; Assert-That ((Get-YumOwnScanState).Found -eq 1 -and @(Get-YumScanFindsLeft).Count -eq 1) 'One left.'
    Remove-YumLastScanFind -Path $b -Why 'every scanner at VirusTotal calls it clean'
    $v=@(Get-Rows); Assert-That ($v.Count -eq 1 -and $v[0].State -eq 'Good') ('None left: no yellow line ({0}).' -f $v[0].Name)
    Assert-That ([IO.File]::ReadAllText((Join-Path $box 'last-yumram-scan.txt')).Contains(('  {0} [Test_Rule]: every scanner at VirusTotal calls it clean' -f $b))) 'The report keeps it, with why.'
    # In a program's memory, and Windows has started again since: that program is gone.
    [void](Invoke-TestScan -Finds (New-Find 'C:\Example\app.exe>memory (PID 77)' 'Test_Memory' 'memory') -Whole); $script:YumBootTimeCache=(Get-Date).AddMinutes(1)
    Assert-That ((Get-YumOwnScanState).Found -eq 0) 'A memory find from before the last start of Windows is over.'
    $script:YumBootTimeCache=$null
    # A Quick scan that ran to its end without a find: green.
    [void](Invoke-TestScan -Finds (New-Find $b) -Whole); [void](Invoke-TestScan -Whole); $v=@(Get-Rows); Assert-That ($v.Count -eq 1 -and $v[0].State -eq 'Good') 'A clean scan that ran to its end is green.'

    # ---- An older version also saved the date of a stopped scan.
    $script:Yum.Config.Remove('OwnScanWhole'); $script:Yum.Config['OwnScanLast']=(Get-Date).ToString('o')
    Assert-That ($null -eq (Get-YumOwnScanState).LastScan) 'A saved scan nobody knows to have ended is no scan.'
    Set-YumClamAvState -Values @{LastRealScan=(Get-Date).AddDays(-3).ToString('o')}
    $d=(Get-YumOwnScanState).LastScan; Assert-That ([math]::Abs(((Get-Date)-$d).TotalDays-3) -lt 0.1) 'The last one that ran to its end counts.'
    Set-YumClamAvState -Values @{LastRealScan=(Get-Date).AddSeconds(1).ToString('o')}; Assert-That (((Get-Date)-(Get-YumOwnScanState).LastScan).TotalMinutes -lt 2) 'An older version''s finished scan stays.'

    # ---- 204. Mark as known: a new problem counts again.
    $script:Gaps=@('Firewall'); function Get-YumSecurityChecks { foreach($g in $script:Gaps){ [pscustomobject]@{Name=$g;State='Bad';NotMade=$false} } }
    function Get-Gap { return @(Set-YumHealthKnownStates -Items @(& $protectionStep))[0] }
    Set-YumHealthKnown -Item (Get-Gap); Assert-That ([bool](Get-Gap).Known) 'Marked: known.'
    $script:Gaps=@('Firewall','Example protection'); $g=Get-Gap
    Assert-That (-not $g.Known -and $g.State -eq 'Bad' -and $g.Advice.EndsWith(' You marked an earlier problem of this kind as known. This one is new: Example protection.')) ('Another gap counts again: {0}' -f $g.Advice)
    Set-YumHealthKnown -Item $g; Assert-That ([bool](Get-Gap).Known) 'Marked again: both are known.'
    $script:Gaps=@('Example protection'); Assert-That ([bool](Get-Gap).Known) 'One of them fixed: the other stays known.'
    $script:Gaps=@('12 updates missing'); Set-YumHealthKnown -Item (Get-Gap); $script:Gaps=@('14 updates missing'); Assert-That ([bool](Get-Gap).Known) 'The same gap with another number stays known.'
    # A mark from an older version names nothing: what is there now is taken as marked, the next one is new.
    $script:Gaps=@('Firewall'); $it=Get-Gap; [IO.File]::WriteAllText((Get-YumHealthKnownPath),(ConvertTo-Json -InputObject @([pscustomobject]@{Key=(Get-YumHealthItemKey $it);Name=$it.Name;Since=(Get-Date).ToString('o')}) -Depth 3))
    Assert-That ([bool](Get-Gap).Known) 'An older mark still holds.'; $script:Gaps=@('Firewall','Example protection'); Assert-That (-not (Get-Gap).Known) 'After that a new gap counts.'
    # Finds the same way, and no path goes into the saved marks.
    function Get-Find1 { return @(Set-YumHealthKnownStates -Items @(Get-Rows))[0] }
    [void](Invoke-TestScan -Finds (New-Find $b) -Whole); Set-YumHealthKnown -Item (Get-Find1); Assert-That ([bool](Get-Find1).Known) 'A find is marked.'
    [void](Invoke-TestScan -Finds (New-Find $c)); $f=Get-Find1; Assert-That (-not $f.Known -and $f.Advice -match 'This one is new: c\.bin\.$') ('A new find counts: {0}' -f $f.Advice)
    Assert-That (-not [IO.File]::ReadAllText((Get-YumHealthKnownPath)).Contains('b.bin')) 'The saved marks hold no file name.'
    Assert-That (@(Get-YumHealthPartIds (New-YumHealthItem 'Security' 'x' 'Bad' 'y' -Parts @(New-YumHealthPart -Id 'A' -Name 'A')))[0] -match '^[0-9a-f]{16}$') 'Only a short checksum is saved.'
}finally{ $script:Yum.ConfigDirectory=$saved[0]; $script:Yum.ConfigFile=$saved[1]; Remove-Item -LiteralPath $box -Recurse -Force -ErrorAction SilentlyContinue }

# ---- Wiring: which scans may replace the result, and the short messages.
$sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
Assert-That ([regex]::Matches($sp,'Invoke-YumOwnScan [^\r\n]*-Whole').Count -eq 2 -and $sp.Contains('-Whole:($S.Kind -in ''Quick'',''Full'')') -and $sp -match 'weekly[^\r\n]*-Memory -Whole') 'Only Quick, Full and the weekly scan.'
Assert-That ($sp.Contains('if($r.PSObject.Properties[''Whole''] -and $r.Whole){ Save-YumOwnScanState')) 'Only a scan that ran to its end is saved.'
foreach($t in 'Scan stopped. Not everything was checked.','Scan stopped. {0} found so far. Not everything was checked.'){ Assert-That ($sp.Contains("'$t'")) $t }

# ---- 207, 208. Settings.
foreach($x in 'UI\Xaml\Settings.xaml','UI\Xaml\MainWindow.xaml'){
    $t=[IO.File]::ReadAllText((Join-Path $repoRoot $x))
    Assert-That ($t.Contains('"Keep existing (default)"/><ComboBoxItem Content="Normal"/>') -or $t -match '"Keep existing \(default\)"/>\s*<ComboBoxItem Content="Normal"/>') ('{0}: "Keep existing" is the default.' -f $x)
    foreach($bad in 'keeps protecting your RAM','go online only when you use them','Normal (default)'){ Assert-That (-not $t.Contains($bad)) ('{0} still says "{1}".' -f $x,$bad) }
}
Write-Host 'ScanResultKeptTest passed.'
