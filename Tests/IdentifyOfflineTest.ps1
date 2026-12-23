#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# D-041, D-046 (CEO, 5.29.3): identifying programs goes online only with "Look up unknown programs online" on, and it never uses
# winget: that contacted Microsoft's servers whatever the switch said (measured on GitHub's machines, run 51325135906).
# Read from the code here; the real measurement on a machine is Tests\Ci\IdentifyOffline5293.ps1.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
Assert-That (-not [bool](New-YumConfigFromDefaults)['EnableOnlineResearch']) 'The switch comes off.'

function Get-Starts([string]$Code){
    # Every way a script can start a program: a name ending in .exe, Start-Process, Process.Start, and & with a variable.
    $t=$null; $e=$null; $ast=[Management.Automation.Language.Parser]::ParseInput($Code,[ref]$t,[ref]$e); Assert-That (-not $e.Count) 'The code can be read.'
    $r=New-Object Collections.Generic.List[string]
    foreach($c in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] },$true)){
        $n=[string]$c.GetCommandName()
        if($n -match '\.exe$|^(Start-Process|saps|start|winget)$'){ $r.Add($n) }
        elseif($n -eq 'Get-Command' -and $c.Extent.Text -match '\.exe|winget'){ $r.Add($c.Extent.Text) }
        elseif([string]$c.InvocationOperator -eq 'Ampersand' -and -not $n -and $c.CommandElements[0] -isnot [Management.Automation.Language.VariableExpressionAst] -and $c.CommandElements[0] -isnot [Management.Automation.Language.ScriptBlockExpressionAst]){ $r.Add($c.Extent.Text) }
        elseif($n -match '(?i)winget'){ $r.Add($n) }
    }
    foreach($m in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.InvokeMemberExpressionAst] -and [string]$n.Member -eq 'Start' -and $n.Expression.Extent.Text -match 'Process' },$true)){ $r.Add($m.Extent.Text) }
    return ,@($r | Sort-Object -Unique)
}
# The way it was up to 5.29.2 is found (or the check below would prove nothing).
Assert-That ((Get-Starts '$cmd=Get-Command winget.exe -ErrorAction SilentlyContinue; $l=@(& $cmd.Source list)').Count -eq 2) 'The old way to winget is noticed.'
foreach($f in 'Core\Research.ps1','Core\Intelligence.ps1','Core\PartClaims.ps1'){
    $s=Get-Starts ([IO.File]::ReadAllText((Join-Path $repo $f)))
    Assert-That (-not $s.Count) ('Identifying programs never starts winget or any other program, with the online switch on or off. {0}: {1}' -f $f,($s -join ' | '))
}
Write-Host 'PASS: IdentifyOfflineTest'
