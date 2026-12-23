#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (CEO, D-041): every sentence on the screen or in the README that promises something ("never", "safe", "can be
# undone", "protected", "reversible" ...) has a line in Tests\promises.txt with the test that proves it.
#   - a new or reworded promise without a line fails here;
#   - a line whose sentence is gone fails too, so the list always shows what people really read. A reworded sentence stays on
#     the list in its new words, also when none of the search words below is left in it (a person adds that line);
#   - the test's name can be followed by the check itself, in [ ]: a piece of that check's own message. It must be in the test;
#   - "?" means: nobody has named a test for it yet. How many may be left is written in the list and only goes down.
# What this can't see: whether the named test really proves the sentence. That is read by a person (QA keeps the list).
# powershell -File Tests\PromisesTest.ps1 -Missing    prints the lines that are missing, ready for the list.
param([switch]$Missing)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

$words=New-Object regex '\b(never|safe|safely|undo|undone|protected|reversible|put (it|them|everything) back|for good|no way back|random data|(recovered|brought back|bring (it|them) back)|(is|are|be|gets?) sent|uploaded|sends? nothing|nothing (else )?(is|goes|leaves)|(stays?|stay only|kept|keeps?( \w+){0,4}) (on|in) (this|your|the|its own) (PC|YUMRAM folder|folder)|no (tracking|telemetry|analytics|account)|around the VPN|fixes|lost|goes online|opens? the page|keeps? blocking|(is|are|stays?) hidden|hides your|encrypted|no longer finds?|(can''t|cannot|can not) be (found|recovered))\b','IgnoreCase'
function Get-PromiseSentences{
    # Sentences of at least five words with one of the promise words.
    param([string]$Text,[switch]$All)   # -All: every sentence, for lines a person added
    foreach($q in [regex]::Split($Text,'(?<=[.!?:])\s+|[\r\n]+')){
        $s=[regex]::Replace($q,'\s+',' ').Trim(' ','-','*','"',"'",[char]0x2022)
        if(@($s -split ' ').Count -ge 5 -and ($All -or $words.IsMatch($s))){ $s }
    }
}
function Get-ShownTexts([string]$Path,[switch]$All){
    # The texts of one file that can be shown. Log lines and search patterns are not shown.
    $src=[IO.File]::ReadAllText($Path)
    switch([IO.Path]::GetExtension($Path)){
        '.ps1' {
            $t=$null; $e=$null; $ast=[Management.Automation.Language.Parser]::ParseInput($src,[ref]$t,[ref]$e)
            foreach($s in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.StringConstantExpressionAst] -or $n -is [Management.Automation.Language.ExpandableStringExpressionAst] },$true)){
                if($All -or $words.IsMatch($s.Value)){
                    $skip=$false; $p=$s.Parent
                    while($null -ne $p -and -not $skip){
                        if($p -is [Management.Automation.Language.CommandAst]){ if([string]$p.GetCommandName() -match '^Write-Yum\w*Log|^Write-(Verbose|Debug)$'){ $skip=$true }; break }
                        if($p -is [Management.Automation.Language.BinaryExpressionAst] -and [string]$p.Operator -match 'match|replace|split'){ $skip=$true }
                        if($p -is [Management.Automation.Language.StatementBlockAst]){ break }
                        $p=$p.Parent
                    }
                    if(-not $skip){ $s.Value }
                }
            }
        }
        '.xaml' {
            $x=New-Object Xml.XmlDocument; $x.LoadXml($src)
            foreach($n in $x.SelectNodes('//@*|//text()')){ if($All -or $words.IsMatch([string]$n.Value)){ [string]$n.Value } }
        }
        '.cs' {
            foreach($l in ($src -split "`r?`n")){
                if($l -match '^\s*(//|\*)' -or $l -match '\bLog\w*\('){ continue }
                foreach($m in [regex]::Matches($l,'"((?:[^"\\]|\\.)*)"')){ $v=$m.Groups[1].Value.Replace('\"','"').Replace('\r',"`r").Replace('\n',"`n"); if($All -or $words.IsMatch($v)){ $v } }
            }
        }
        '.md' {
            foreach($l in ($src -split "`r?`n")){ if($All -or $words.IsMatch($l)){ [regex]::Replace([regex]::Replace($l,'<[^>]+>',' '),'\]\([^)]*\)',']').Replace('**','').Replace('`','') } }
        }
    }
}

# The reader itself: what it must see, and what it must leave out.
$own=Join-Path ([IO.Path]::GetTempPath()) ('yumprom-'+[guid]::NewGuid().ToString('N')); [void][IO.Directory]::CreateDirectory($own)
try{
    $u=New-Object Text.UTF8Encoding $true
    [IO.File]::WriteAllText("$own\a.ps1","# never shown in a comment at all`n`$a='Your files are never deleted here. Short never one.'; Write-YumLog 'this log line is never shown to people'; if(`$a -match 'this pattern is never shown either'){ }`n`$b=('It can be undone at any time, {0}.' -f 1)",$u)
    [IO.File]::WriteAllText("$own\b.xaml",'<a t="Every change here can be undone&#10;Second line is not one"><b>This one is really safe to use</b></a>',$u)
    [IO.File]::WriteAllText("$own\c.cs","// a comment that is never shown to people`nMsg(`"We never touch \`"your\`" own files.\nAnd this is safe for all of you.`");",$u)
    $see={ param($f) (@(Get-ShownTexts "$own\$f" | ForEach-Object { Get-PromiseSentences $_ }) -join ' | ') }
    Assert-That ((& $see 'a.ps1') -eq 'Your files are never deleted here. | It can be undone at any time, {0}.') ('Read from PowerShell: {0}' -f (& $see 'a.ps1'))
    Assert-That ((& $see 'b.xaml') -eq 'Every change here can be undone | This one is really safe to use') ('Read from a page: {0}' -f (& $see 'b.xaml'))
    Assert-That (@(Get-ShownTexts "$own\a.ps1" -All | ForEach-Object { Get-PromiseSentences $_ -All }) -contains 'It can be undone at any time, {0}.' -and @(Get-ShownTexts "$own\b.xaml" -All | ForEach-Object { Get-PromiseSentences $_ -All }) -contains 'Second line is not one') 'A line added by a person is found without a search word.'
    foreach($p in 'With the switch on, nothing goes around the VPN.','The kill switch keeps blocking until then.','While connected your IP is hidden from them.','Everything stays on this PC, always.','This list stays in the YUMRAM folder.','The button itself sends nothing to anyone.','The saved file is encrypted for you.','Recovery tools no longer find deleted files there.','There is no tracking in this program.','Each line opens the page for it.','Nothing is ever lost by this.','YUMRAM goes online only for this.','One click fixes all of it.'){ Assert-That (@(Get-PromiseSentences $p).Count -eq 1) ('Seen as a promise: '+$p) }
    Assert-That ((& $see 'c.cs') -eq 'We never touch "your" own files. | And this is safe for all of you.') ('Read from C#: {0}' -f (& $see 'c.cs'))
}finally{ [IO.Directory]::Delete($own,$true) }

# What people read now
$now=New-Object 'System.Collections.Generic.SortedDictionary[string,bool]' ([StringComparer]::Ordinal)
$files=@(Get-ChildItem (Join-Path $repoRoot 'App'),(Join-Path $repoRoot 'Core'),(Join-Path $repoRoot 'UI'),(Join-Path $repoRoot 'Launcher') -Recurse -File | Where-Object { $_.Extension -in '.ps1','.xaml','.cs' })+@(Get-Item (Join-Path $repoRoot 'README.md'))
foreach($f in $files){ $rel=$f.FullName.Substring($repoRoot.Length+1).Replace('\','/'); foreach($t in @(Get-ShownTexts $f.FullName)){ foreach($s in @(Get-PromiseSentences $t)){ $now[($rel+' | '+$s)]=$true } } }
Assert-That ($now.Count -gt 100) ('Promises found: {0}.' -f $now.Count)

# The list:  test | file | sentence
$listPath=Join-Path $PSScriptRoot 'promises.txt'; $have=New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::Ordinal); $left=-1; $bad=@()
if([IO.File]::Exists($listPath)){
    foreach($l in [IO.File]::ReadAllLines($listPath)){
        if($l -match '^# Without a test, at most: (\d+)'){ $left=[int]$matches[1] }
        if(-not $l.Trim() -or $l.StartsWith('#')){ continue }
        $p=$l.Split([string[]]@(' | '),2,[StringSplitOptions]::None); if($p.Count -ne 2 -or $have.ContainsKey($p[1])){ $bad+=$l }else{ $have[$p[1]]=$p[0].Trim() }
    }
}
$new=@($now.Keys | Where-Object { -not $have.ContainsKey($_) }); $gone=@($have.Keys | Where-Object { -not $now.ContainsKey($_) })
# Lines without a search word: a person put them there. They count as long as people can read that sentence.
$byHand=@()
foreach($g in @($gone | Group-Object { $_.Split([string[]]@(' | '),2,[StringSplitOptions]::None)[0] })){
    $full=Join-Path $repoRoot $g.Name; if(-not [IO.File]::Exists($full)){ continue }
    $all=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    foreach($t in @(Get-ShownTexts $full -All)){ foreach($s in @(Get-PromiseSentences $t -All)){ [void]$all.Add($g.Name+' | '+$s) } }
    $byHand+=@($g.Group | Where-Object { $all.Contains($_) })
}
$gone=@($gone | Where-Object { $byHand -cnotcontains $_ })
if($Missing){ foreach($k in $new){ '? | '+$k }; foreach($k in $gone){ 'GONE | '+$k }; return }
Assert-That ($bad.Count -eq 0) ('Lines that are twice in the list or can''t be read: '+($bad -join ' // '))
Assert-That ($new.Count -eq 0) ('A promise without a line in Tests\promises.txt. Name the test that proves it, or say it without the promise: '+($new -join ' // '))
Assert-That ($gone.Count -eq 0) ('Nobody reads these any more. Reworded: put the new words in the list instead. Removed: take the line off Tests\promises.txt: '+($gone -join ' // '))
$open=0; $proved=0; $exact=0; $testText=@{}
foreach($k in $have.Keys){
    if($have[$k] -eq '?'){ $open++; continue }
    if($have[$k] -eq 'no promise'){ continue }   # one of the words, but nothing is promised ("Undo the DNS change" on a button)
    Assert-That ($have[$k] -match '^\w[\w-]*( \[[^\]]+\])?(, ?\w[\w-]*( \[[^\]]+\])?)*$') ('Not readable: {0} | {1}' -f $have[$k],$k)
    $named=$true
    foreach($m in [regex]::Matches($have[$k],'(?<t>\w[\w-]*)(?: \[(?<c>[^\]]+)\])?(?:, ?|$)')){ $n=$m.Groups['t'].Value; Assert-That ($n -and ([IO.File]::Exists((Join-Path $PSScriptRoot "$n.ps1")) -or [IO.File]::Exists((Join-Path $PSScriptRoot "Ci\$n.ps1")))) ('There is no test "{0}", named for: {1}' -f $n,$k)
        if(-not $m.Groups['c'].Success){ $named=$false; continue }
        if(-not $testText.ContainsKey($n)){ $tf=Join-Path $PSScriptRoot "$n.ps1"; if(-not [IO.File]::Exists($tf)){ $tf=Join-Path $PSScriptRoot "Ci\$n.ps1" }; $testText[$n]=[IO.File]::ReadAllText($tf).Replace("''","'") }
        Assert-That ($testText[$n].Contains($m.Groups['c'].Value)) ('{0} has no check that says "{1}", named for: {2}' -f $n,$m.Groups['c'].Value,$k)
    }
    $proved++; if($named){ $exact++ }
}
Assert-That ($left -ge 0) 'The list says how many may still be without a test.'
Assert-That ($open -le $left) ('{0} promises have no test, {1} are allowed. This number only goes down.' -f $open,$left)
Assert-That ($open -eq $left) ('Good: only {0} promises are without a test now. Write that number in the list ("Without a test, at most").' -f $open)
"PromisesTest passed: $($have.Count) sentences, $proved with a test ($exact name the exact check), $($have.Count-$proved-$open) that promise nothing, $open still without one, $($byHand.Count) added by a person."
