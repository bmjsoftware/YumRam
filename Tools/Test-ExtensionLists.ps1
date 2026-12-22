#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
  5.29.3 (Q-013, QA's H1): run before the daily threat database is published. The ID list must stay readable for every
  YUMRAM that is out there: 5.29.2 and older refuse the whole list when one line is anything but an ID or a "#" comment.
  -OldClamAv: Core\ClamAv.ps1 of the 5.29.2 tag. Its own check is run on the new list and must count the same IDs.
  Throws when something is wrong, so nothing is published.
#>
param([Parameter(Mandatory=$true)][string]$Ids,[string]$Reasons='',[string]$OldClamAv='')
$ErrorActionPreference='Stop'
$text=[IO.File]::ReadAllText($Ids); $n=0
foreach($l in ($text -split "`r?`n")){ if(-not $l -or $l.StartsWith('#')){ continue }; if($l -cnotmatch '^[a-p]{32}$'){ throw ('The ID list holds a line that is not an ID: {0}' -f $l) }; $n++ }
if($n -lt 100){ throw ('The ID list holds only {0} IDs.' -f $n) }
if($OldClamAv){
    $errs=$null; $tok=$null; $ast=[Management.Automation.Language.Parser]::ParseFile($OldClamAv,[ref]$tok,[ref]$errs)
    $f=$ast.Find({ param($x) $x -is [Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq 'Test-YumBadExtensionListText' },$true)
    if($null -eq $f){ throw 'The older version''s check was not found.' }
    . ([scriptblock]::Create($f.Extent.Text))
    $old=Test-YumBadExtensionListText -Text $text
    if($old -ne $n){ throw ('The older version reads {0} IDs, not {1}.' -f $old,$n) }
    'The older version reads the ID list too: {0} IDs.' -f $old
}
if($Reasons){
    $k=0; foreach($l in ([IO.File]::ReadAllText($Reasons) -split "`r?`n")){ if(-not $l -or $l.StartsWith('#')){ continue }; if($l -cnotmatch '^[a-p]{32} [a-z-]{3,20}$'){ throw ('The reasons file holds a line YUMRAM does not read: {0}' -f $l) }; $k++ }
    if($k -lt 100){ throw ('The reasons file holds only {0} reasons.' -f $k) }
    'Reasons: {0}.' -f $k
}
'ID list: {0} IDs, nothing else.' -f $n
