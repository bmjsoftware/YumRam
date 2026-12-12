# 5.28.4 (README screenshots): the Overview showed "Play a game with YUMRAM" + "a-circumflex, euro, broken bar"
# instead of an ellipsis - UTF-8 text that was read as Windows-1252 once and saved again. Nothing caught it.
# This test looks for those double-encoded sequences in every file YUMRAM ships, plus the README and release notes.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
# The marks a double-encoded UTF-8 character starts with: a-circumflex + euro sign (curly quotes, dashes, ellipsis),
# A-circumflex + a Latin-1 sign (middle dot, no-break space), A-tilde + a Latin-1 letter (accented letters).
$bad=@(
    ([string][char]0x00E2+[char]0x20AC),
    ([string][char]0x00C2+[char]0x00B7), ([string][char]0x00C2+[char]0x00A0), ([string][char]0x00C2+[char]0x00A9),
    ([string][char]0x00C3+[char]0x00A9), ([string][char]0x00C3+[char]0x00A8), ([string][char]0x00C3+[char]0x00BC)
)
$files=@()
foreach($d in 'App','Config','Core','UI','Launcher'){ $files+=@(Get-ChildItem -LiteralPath (Join-Path $repoRoot $d) -Recurse -File -Include *.ps1,*.psm1,*.xaml,*.json,*.cs,*.txt,*.md,*.cmd) }
$files+=@(Get-Item -LiteralPath (Join-Path $repoRoot 'README.md'))
$files+=@(Get-Item -LiteralPath (Join-Path $repoRoot 'CHANGELOG.md'))   # shown on the GitHub page (5.28.7's heading was garbled)
$files+=@(Get-ChildItem -LiteralPath (Join-Path $repoRoot 'Docs\History') -Filter 'RELEASE_NOTES_*.md' | Where-Object { $_.Name -match '_5\.(2[89]|[3-9]\d)\.' })
$found=New-Object System.Collections.Generic.List[string]
foreach($f in $files){
    $n=0
    foreach($line in [IO.File]::ReadAllLines($f.FullName,[Text.Encoding]::UTF8)){
        $n++
        foreach($b in $bad){ if($line.Contains($b)){ $found.Add(('{0}:{1}' -f $f.FullName.Substring($repoRoot.Length+1),$n)); break } }
    }
}
Assert-That ($files.Count -gt 50) "Shipped files found ($($files.Count))."
Assert-That ($found.Count -eq 0) ("Garbled (double-encoded) text in: " + (($found | Select-Object -First 10) -join ', '))
"MojibakeTest passed ($($files.Count) files)."
