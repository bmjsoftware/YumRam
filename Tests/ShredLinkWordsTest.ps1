#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (line 241): when a link is among the items to shred, the question says that only the link is removed, and the
# result counts it as a removed link - not as a shredded file. What the link leads to is still there afterwards, byte for
# byte. Everything is made in TEMP.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
if(-not (Get-Command Get-YumShredQuestion -ErrorAction SilentlyContinue)){ . (Join-Path $repoRoot 'UI\DiskCleanupPage.ps1') }
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
function Get-Sha([string]$Path){ return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }

# 1. the words
Assert-That ((Get-YumShredLinksText -Count 2) -ceq '2 of them are links. YUMRAM removes only the link; the file or folder it leads to stays.') 'Before: the question''s sentence.'
Assert-That ((Get-YumShredLinksText -Count 2 -Done) -ceq 'Links removed: 2. The files or folders they lead to are still there.') 'After: the result''s sentence.'
Assert-That ((Get-YumShredLinksText -Count 1) -ceq '1 of them is a link. YUMRAM removes only the link; the file or folder it leads to stays.') 'Before, one link.'
Assert-That ((Get-YumShredLinksText -Count 1 -Done) -ceq 'Links removed: 1. The file or folder it leads to is still there.') 'After, one link.'

$tmp=Join-Path $env:TEMP ('yum-shredlink-'+[guid]::NewGuid().ToString('N').Substring(0,8))
[void][IO.Directory]::CreateDirectory("$tmp\mine\photos"); [void][IO.Directory]::CreateDirectory("$tmp\pick")
try{
    # the person's own files, which the links lead to
    [IO.File]::WriteAllText("$tmp\mine\photos\a.txt",'my own photo list'); [IO.File]::WriteAllText("$tmp\mine\letter.txt",'my own letter')
    $before=@{A=(Get-Sha "$tmp\mine\photos\a.txt");L=(Get-Sha "$tmp\mine\letter.txt")}
    cmd /c mklink /J "$tmp\pick\to-photos" "$tmp\mine\photos" | Out-Null
    Assert-That ([IO.Directory]::Exists("$tmp\pick\to-photos")) 'The link to a folder was made.'
    $fileLink=$false
    try{ cmd /c mklink "$tmp\pick\to-letter.txt" "$tmp\mine\letter.txt" 2>&1 | Out-Null; $fileLink=[IO.File]::Exists("$tmp\pick\to-letter.txt") }catch{}   # needs a right not every account has
    [IO.File]::WriteAllText("$tmp\pick\plain.txt",'something to shred')
    $paths=@("$tmp\pick\to-photos","$tmp\pick\plain.txt")+$(if($fileLink){@("$tmp\pick\to-letter.txt")}else{@()})
    $want=$(if($fileLink){2}else{1})

    # 2. before: counted, and the question says so
    $found=Get-YumShredCount -Paths $paths
    Assert-That ([int]$found.Links -eq $want) ('Links among the picked items are counted. Got {0}, expected {1}.' -f $found.Links,$want)
    $q=Get-YumShredQuestion -Paths $paths -Found $found
    Assert-That ($q.Contains((Get-YumShredLinksText -Count $want))) ('The question names the links. Got: {0}' -f $q)
    Assert-That ($q -notmatch 'Recovery programs find only random data') 'With a link among them, the question doesn''t say that only random data is left.'
    $plainFound=Get-YumShredCount -Paths @("$tmp\pick\plain.txt")
    $pq=Get-YumShredQuestion -Paths @("$tmp\pick\plain.txt") -Found $plainFound
    Assert-That ([int]$plainFound.Links -eq 0 -and $pq -notmatch 'are links' -and $pq -match 'Recovery programs find only random data') 'Without a link the question is as before.'
    $oldFound=[pscustomobject]@{Files=1;Bytes=10;CloudOnly=0;Kept=0;KeptAt='';Unknown=0}
    Assert-That ((Get-YumShredQuestion -Paths @("$tmp\pick\plain.txt") -Found $oldFound) -notmatch 'are links') 'A count without the new number gives no sentence and no error.'

    # 3. shredding: the links go, what they lead to stays, and the result says so
    $r=Invoke-YumShred -Paths $paths
    Assert-That (-not [IO.Directory]::Exists("$tmp\pick\to-photos") -and -not [IO.File]::Exists("$tmp\pick\to-letter.txt") -and -not [IO.File]::Exists("$tmp\pick\plain.txt")) ('The picked items are gone. {0}' -f $r.Message)
    Assert-That ([IO.File]::Exists("$tmp\mine\photos\a.txt") -and (Get-Sha "$tmp\mine\photos\a.txt") -eq $before.A) 'The folder a link led to still holds its file, unchanged.'
    Assert-That ([IO.File]::Exists("$tmp\mine\letter.txt") -and (Get-Sha "$tmp\mine\letter.txt") -eq $before.L) 'The file a link led to is still there, unchanged.'
    Assert-That ([int]$r.Links -eq $want -and [int]$r.Shredded -eq 1) ('Links are counted apart: {0} links, {1} shredded. {2}' -f $r.Links,$r.Shredded,$r.Message)
    Assert-That ($r.Message -match '^Shredded 1 file \(' -and $r.Message.Contains((Get-YumShredLinksText -Count $want -Done))) ('The result: {0}' -f $r.Message)

    # 4. only a link picked: nothing is called shredded
    cmd /c mklink /J "$tmp\pick\again" "$tmp\mine\photos" | Out-Null
    $r2=Invoke-YumShred -Paths @("$tmp\pick\again")
    Assert-That ([int]$r2.Shredded -eq 0 -and [int]$r2.Links -eq 1 -and $r2.Message -notmatch 'Shredded \d|Recovery programs' -and $r2.Message.Contains('Links removed: 1. The file or folder it leads to is still there.')) ('Only a link: {0}' -f $r2.Message)
    Assert-That ([IO.File]::Exists("$tmp\mine\photos\a.txt") -and (Get-Sha "$tmp\mine\photos\a.txt") -eq $before.A) 'And its folder is still whole.'
    if(-not $fileLink){ Write-Host 'Note: this account may not make a link to a file, so only links to folders were tried.' }
}finally{
    foreach($l in "$tmp\pick\to-photos","$tmp\pick\again"){ try{ if([IO.Directory]::Exists($l)){ [IO.Directory]::Delete($l,$false) } }catch{} }
    try{ [IO.Directory]::Delete($tmp,$true) }catch{}
}
Write-Host 'ShredLinkWordsTest: PASS'
