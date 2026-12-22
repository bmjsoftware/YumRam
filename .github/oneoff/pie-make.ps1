#requires -Version 5.1
# One-off: the published extension list minus the one line of Pie Adblock. Everything else stays the same, byte for byte.
param([Parameter(Mandatory=$true)][string]$Live,[Parameter(Mandatory=$true)][string]$Want,[Parameter(Mandatory=$true)][string]$Out)
$ErrorActionPreference='Stop'
$pie='jpkfgepcmmchgfbjblnodjhldacghenp'; $latin=[Text.Encoding]::GetEncoding(28591)   # one character per byte, both ways
$Live=(Resolve-Path -LiteralPath $Live).Path; $Out=[IO.Path]::GetFullPath((Join-Path (Get-Location).Path $Out))
$got=(Get-FileHash -LiteralPath $Live -Algorithm SHA256).Hash.ToLowerInvariant(); if($got -ne $Want){ throw "Not the published list: $got" }
$old=$latin.GetString([IO.File]::ReadAllBytes($Live))
$m=[regex]::Matches($old,'(?m)^'+$pie+'\r?\n'); if($m.Count -ne 1){ throw ('Pie is on {0} lines, not on one.' -f $m.Count) }
$new=$old.Remove($m[0].Index,$m[0].Length)
[void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Out)); [IO.File]::WriteAllBytes($Out,$latin.GetBytes($new))
$back=$latin.GetString([IO.File]::ReadAllBytes($Out))
if($back.Insert($m[0].Index,$m[0].Value) -cne $old){ throw 'Putting the line back does not give the published file.' }
$ids={ param($t) @([regex]::Matches($t,'(?m)^[a-p]{32}(?=\r?$)') | ForEach-Object { $_.Value }) }
$a=& $ids $old; $b=& $ids $new; $d=@(Compare-Object $a $b)
if($a.Count-$b.Count -ne 1 -or $d.Count -ne 1 -or $d[0].InputObject -cne $pie -or $d[0].SideIndicator -ne '<='){ throw 'More than Pie changed.' }
'Published: {0} IDs, {1} bytes, {2}' -f $a.Count,$old.Length,$got
'New:       {0} IDs, {1} bytes, {2}' -f $b.Count,$new.Length,(Get-FileHash -LiteralPath $Out -Algorithm SHA256).Hash.ToLowerInvariant()
'Only change: the line {0} is gone.' -f $pie
