#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# The Defender checks on GitHub's machines never send samples. Each script sets that first, reads it back, and goes on
# only when Windows took it; its notice "samples not sent" comes after that, and before any file of ours is handled.
# Nothing of Defender is read or changed here: the scripts are read as text, and their small yes/no question is tried.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

# script; what must come after the notice (the first place a file of ours is fetched, built or scanned)
$scripts=@(
    @{Path='Tools\Test-DefenderScan.ps1';After='Set-MpPreference -DisableArchiveScanning';Stop='throw '},
    @{Path='Tests\Ci\ThreatListCheck.ps1';After='releases/latest';Stop='Stop-Check 2 '},
    @{Path='Tests\Ci\RealtimeRun5293.ps1';After='$builds[';Stop='exit 1'}
)
$notice="Write-Host '::notice title=Defender on this machine::samples not sent; not equal to a home PC with Windows'' defaults'"
$seen=0
foreach($x in $scripts){
    $p=Join-Path $repoRoot $x.Path
    if(-not (Test-Path -LiteralPath $p)){ continue }   # the real-time run exists only on the test branch
    $seen++; $n=$x.Path; $s=[IO.File]::ReadAllText($p)
    foreach($bad in 'SendSafeSamples','SendAllSamples','AlwaysPrompt'){ Assert-That (-not $s.Contains($bad)) ('{0}: no setting that sends samples or asks ({1}).' -f $n,$bad) }
    $set=$s.IndexOf('try{ Set-MpPreference -SubmitSamplesConsent NeverSend -ErrorAction Stop }catch{')
    $read=$s.IndexOf('$consentNow=$null; try{ $consentNow=(Get-MpPreference -ErrorAction Stop).SubmitSamplesConsent }catch{}')
    $say=$s.IndexOf('Say (''Defender on this machine: sample sending reads "{0}" (2 = never send)'' -f $consentNow)')
    $gate=$s.IndexOf('if(-not (Test-NeverSend $consentNow)){ ')
    $note=$s.IndexOf($notice)
    $after=$s.IndexOf([string]$x.After,[Math]::Max(0,$note))
    Assert-That ($set -ge 0 -and $read -gt $set -and $say -gt $read -and $gate -gt $say -and $note -gt $gate) ('{0}: set, read back, said, decided, and only then the notice.' -f $n)
    Assert-That ($s.IndexOf($notice,$note+1) -lt 0) ('{0}: the notice is there once.' -f $n)
    Assert-That ($after -gt $note -and $s.IndexOf([string]$x.After) -eq $after) ('{0}: nothing of ours is handled before the notice ("{1}" comes after it).' -f $n,$x.After)
    $line=$s.Substring($gate,$s.IndexOf("`n",$gate)-$gate)
    Assert-That ($line.Contains([string]$x.Stop) -and $line.Contains('never send samples')) ('{0}: without "never send" the check stops there and says why.' -f $n)
    # Another setting later in the script must not undo it.
    foreach($m in [regex]::Matches($s,'-SubmitSamplesConsent\s+(\S+)')){ Assert-That ($m.Groups[1].Value -ceq 'NeverSend') ('{0}: every place sets "never send" ({1}).' -f $n,$m.Groups[1].Value) }

    # The yes/no question itself, taken out of the script and tried.
    $t=$null; $e=$null; $ast=[Management.Automation.Language.Parser]::ParseFile($p,[ref]$t,[ref]$e)
    $fn=@($ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq 'Test-NeverSend' },$true))
    Assert-That ($fn.Count -eq 1) ('{0}: one question "is it never send?".' -f $n)
    . ([scriptblock]::Create($fn[0].Extent.Text))
    Assert-That ((Test-NeverSend ([byte]2)) -and (Test-NeverSend 2) -and (Test-NeverSend '2')) ('{0}: 2 is "never send".' -f $n)
    foreach($v in @($null,'',0,1,3,[byte]1,'NeverSend','SendSafeSamples','22',-1)){ Assert-That (-not (Test-NeverSend $v)) ('{0}: "{1}" is not "never send"; no answer is not a yes.' -f $n,$v) }
    Remove-Item function:Test-NeverSend
}
Assert-That ($seen -ge 2) 'The two daily scripts are there.'

Write-Host ('DefenderNoSamplesTest: PASS ({0} scripts)' -f $seen)
