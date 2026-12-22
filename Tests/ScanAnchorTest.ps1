#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.4 (GitHub #11): the scanner's regex anchors. A regex built from alternatives gets one anchor per alternative and
# only runs near one (it used to run over every whole file: 60% of scan time). This checks the anchors are right and
# that every such regex still finds its text far inside a big file. Harmless made-up words only.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
[void](Initialize-YumScanEngine)
$pk=[YumScan.Engine].Assembly.GetType('YumScan.Parser'); $sf=[Reflection.BindingFlags]'NonPublic,Static'
function Get-ReqLit([string]$Pattern){ $r=$pk.GetMethod('RequiredLiterals',$sf).Invoke($null,@($Pattern)); if($null -eq $r){ return $null }; return ,@($r) }
$rl=Get-ReqLit '(kiwi|mango)\.qzp'; Assert-That ($rl -and $rl.Count -eq 2 -and $rl -contains 'kiwi.qzp' -and $rl -contains 'mango.qzp') ('Alternatives join the text after them: ' + ($rl -join ','))
$rl=Get-ReqLit '(abcq|xyz):\/\/x'; Assert-That ($rl -and $rl -contains 'abcq://x' -and $rl -contains 'xyz://x') 'Short alternatives become anchors once joined to the text around them.'
$rl=Get-ReqLit 'a[bc]defg'; Assert-That ($rl -and $rl.Count -eq 1 -and $rl[0] -eq 'defg') 'A character class splits the text.'
$rl=Get-ReqLit 'abcdx?efghi'; Assert-That ($rl -and $rl.Count -eq 1 -and $rl[0] -eq 'efghi') ('An optional letter is never part of an anchor: ' + ($rl -join ','))
Assert-That ($null -eq (Get-ReqLit 'BADD|Bad Error Happened|')) 'A regex with an empty alternative (matches anywhere) gets no anchor.'
Assert-That ($null -eq (Get-ReqLit 'x(?i)abcdef')) 'Inline options: no anchor (not sure).'
Assert-That ($null -eq (Get-ReqLit '(abcd)?xy|efgh')) 'A branch that needs no 4-letter text: no anchor.'
Assert-That ($null -eq (Get-ReqLit 'Abcdefg' ) -or ((Get-ReqLit 'Abcdefg') -contains 'Abcdefg')) '\u escapes are read, or the regex gets no anchor.'
Assert-That ($null -eq (Get-ReqLit '\p{L}abcd\k<n>efgh')) '\p and \k: no anchor (not sure).'
Assert-That ($null -eq (Get-ReqLit '[a-z-[aeiou]]wxyz]')) 'Class subtraction: no anchor (not sure).'
Assert-That ($pk.GetMethod('RareWindow',$sf,$null,[type[]]@([string],[Collections.Generic.List[string]]),$null).Invoke($null,@('dge.zip',[Collections.Generic.List[string]]@('dge.zip','mango.zip','kiwi.zip'))) -eq '.zip' -and $pk.GetMethod('RareWindow',$sf,$null,[type[]]@([string]),$null).Invoke($null,@('dge.zip')) -eq 'dge.') 'Equally rare: the piece the alternatives share is the anchor.'
Assert-That ($pk.GetMethod('RareWindow',$sf,$null,[type[]]@([string]),$null).Invoke($null,@('mango.qzp')) -eq '.qzp') 'The anchor is the rarest 4 characters (".qzp", not "mang").'
$ra=New-Object YumScan.Engine
$ra.LoadRulesText(@'
rule AltZip { strings: $r = /(kiwi|mango|papaya)\.qzp/ condition: $r }
rule TwoGroups { strings: $r = /(qwbuk|qwbyk)\s(rnsmw|lockr)/ condition: $r }
rule JoinGroup { strings: $r = /(abcq|xyz):\/\/zqx/ condition: $r }
rule UpTo { strings: $r = /QQZW-{,3}MARK/ condition: $r }
rule WideAlt { strings: $r = /(alpha|bravo)tango7/ wide condition: $r }
rule NoCaseAlt { strings: $r = /(Foxtrot|Golfball)Xy9/ nocase condition: $r }
'@,'alt.yar')
Assert-That ($ra.RegexAlwaysCount -eq 0) ('Every test regex got anchors (so the test checks the anchored path): ' + $ra.RegexAlwaysCount)
function New-Padded([byte[]]$Mid){ $b=New-Object byte[] 300000; for($i=0;$i -lt $b.Length;$i++){ $b[$i]=[byte](48+($i*7)%10) }; if($Mid){ $Mid.CopyTo($b,150000) }; return ,$b }
function Get-AltThreat([byte[]]$Mid){ return @($ra.ScanBytes('alt.bin',(New-Padded $Mid)) | ForEach-Object { $_.Threat }) }
$asc=[Text.Encoding]::ASCII
Assert-That (@(Get-AltThreat $null).Count -eq 0) 'Plain filler matches none of the alternative regexes.'
Assert-That ((Get-AltThreat $asc.GetBytes(' papaya.qzp ')) -contains 'AltZip') 'An alternative found far inside a big file (papaya.qzp).'
Assert-That ((Get-AltThreat $asc.GetBytes(' qwbyk lockr ')) -contains 'TwoGroups') 'Two groups of alternatives: found.'
Assert-That ((Get-AltThreat $asc.GetBytes(' xyz://zqx ')) -contains 'JoinGroup') 'A short alternative joined to the text after it: found.'
Assert-That ((Get-AltThreat $asc.GetBytes(' QQZW--MARK ')) -contains 'UpTo') 'YARA {,3} means 0 to 3 times.'
Assert-That ((Get-AltThreat $asc.GetBytes(' QQZWMARK ')) -contains 'UpTo') '{,3} allows zero.'
Assert-That (-not ((Get-AltThreat $asc.GetBytes(' QQZW-----MARK ')) -contains 'UpTo')) '{,3} stops at 3.'
Assert-That ((Get-AltThreat ([Text.Encoding]::Unicode.GetBytes(' bravotango7 '))) -contains 'WideAlt') 'A wide alternative: found.'
Assert-That ((Get-AltThreat $asc.GetBytes(' gOLFBALLxY9 ')) -contains 'NoCaseAlt') 'A nocase alternative in other letter case: found.'
# Rules that hash every PE section against a list: each hash is worked out once per file, the answer is the same.
$hr=New-Object YumScan.Engine
$hb=New-Padded $asc.GetBytes('HASHME'); $md5=-join ([Security.Cryptography.MD5]::Create().ComputeHash($hb,10,5000) | ForEach-Object { $_.ToString('x2') })
$hr.LoadRulesText(('rule H1 { condition: hash.md5(10, 5000) == "00000000000000000000000000000000" or hash.md5(10, 5000) == "MD5" } rule H2 { condition: hash.md5(10, 5000) == "MD5" } rule H3 { condition: hash.md5(10, 5001) == "MD5" }').Replace('MD5',$md5),'h.yar')
$hh=@($hr.ScanBytes('h.bin',$hb) | ForEach-Object { $_.Threat })
Assert-That (($hh -contains 'H1') -and ($hh -contains 'H2') -and -not ($hh -contains 'H3')) ('Repeated hash checks give the same answers: ' + ($hh -join ','))
# Rules found flagging clean files on real PCs (Core\Rules\yumram-false-alarms.txt) are switched off at every start.
$fa=Join-Path $repoRoot 'Core\Rules\yumram-false-alarms.txt'
$listed=@([IO.File]::ReadAllLines($fa) | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') })
Assert-That ($listed -contains 'Cerberus' -and $listed -contains 'WarpStrings' -and $listed -contains 'Warp') 'The false-alarm list names the rules that flagged clean files.'
$ye=Initialize-YumScanEngine -Force
$dis=$ye.GetType().GetField('disabled',[Reflection.BindingFlags]'NonPublic,Instance').GetValue($ye)
Assert-That (@($listed | Where-Object { -not $dis.Contains($_) }).Count -eq 0) 'YUMRAM loads the false-alarm list when the scanner starts.'
# 5.29.3 (Q-018): only rule and fingerprint files are read as rules. The extension lists next to them are not.
Assert-That (@($ye.Report.Problems | Where-Object { $_ -like 'malicious-extensions*' -or $_ -like 'extension-reasons*' }).Count -eq 0) ('A text file in the rules folder was read as rules: ' + (@($ye.Report.Problems) -join ' | '))
$fe=New-Object YumScan.Engine; $fe.LoadDisabledFile($fa)
$fe.LoadRulesText('rule Cerberus { strings: $g = "cerberus" nocase condition: $g } rule StillOn { strings: $g = "cerberus" nocase condition: $g }','fa.yar')
$fh=@($fe.ScanBytes('audio.dll',$asc.GetBytes('DTS APO Cerberus pipeline')) | ForEach-Object { $_.Threat })
Assert-That (-not ($fh -contains 'Cerberus') -and ($fh -contains 'StillOn')) ('A listed rule stays quiet; other rules still work: ' + ($fh -join ','))
# Regexes with no anchor that belong only to switched-off rules are not run (they cost the most of all, for nothing);
# a switched-off rule that another rule names keeps its strings.
$dl=Join-Path $env:TEMP ('yum-off-'+[guid]::NewGuid().ToString('N')+'.txt'); [IO.File]::WriteAllText($dl,"OffRx`r`n")
try{
    $de=New-Object YumScan.Engine; $de.LoadRulesText('rule OffRx { strings: $r = /zq|qz/ condition: $r } rule OnRx { strings: $r = /xw|wx/ condition: $r }','d.yar'); $de.LoadDisabledFile($dl)
    Assert-That ($de.RegexAlwaysCount -eq 2 -and $de.RegexAlwaysLiveCount -eq 1) ('A switched-off rule''s regex is not run: {0} of {1}' -f $de.RegexAlwaysLiveCount,$de.RegexAlwaysCount)
    Assert-That ((@($de.ScanBytes('x',$asc.GetBytes(' wx zq ')) | ForEach-Object { $_.Threat })) -join ',' -eq 'OnRx') 'The other rule still finds its text.'
    $dr=New-Object YumScan.Engine; $dr.LoadRulesText('rule OffRx { strings: $r = /zq|qz/ condition: $r } rule Uses { condition: OffRx }','r.yar'); $dr.LoadDisabledFile($dl)
    Assert-That ($dr.RegexAlwaysLiveCount -eq 1 -and ((@($dr.ScanBytes('x',$asc.GetBytes(' zq ')) | ForEach-Object { $_.Threat })) -contains 'Uses')) 'A switched-off rule another rule names keeps its regex.'
} finally { Remove-Item -LiteralPath $dl -Force -ErrorAction SilentlyContinue }
# 5.28.9 (GitHub #59): the faster anchor pass and regex checks find the same as before.
# Literal sets: "zqmodule\s?zqversion" needs BOTH words; a window or a reading with only one of them is not searched.
$le=New-Object YumScan.Engine; $le.CheckLiteralSkips=$true
$le.LoadRulesText(@'
rule TwoWords { strings: $r = /zqmodule\s?zqversion/ nocase wide ascii condition: $r }
rule ManyAlts { strings: $r = /#Qzhunt_(Logs|BG|Icon)\.(txt|jpg)/ condition: $r }
rule ZeroHex { strings: $h = { 00 00 00 00 41 42 43 44 } condition: $h }
rule AtEnd { strings: $t = "QWERT" condition: $t }
rule MixedCase { strings: $t = "MiXeDcAsEwOrD" nocase condition: $t }
rule GapHex { strings: $h = { 00 00 00 00 [1-8] C7 45 } condition: $h }
'@,'lit.yar')
function Get-LitThreat([byte[]]$Buf){ return @($le.ScanBytes('lit.bin',$Buf) | ForEach-Object { $_.Threat }) }
foreach($c in @(
    @{T=' zqmodule zqversion ';Want=$true;Why='both words (plain)'},
    @{T=' ZQMODULEzqVersion ';Want=$true;Why='both words, other case'},
    @{T=' zqmodule only ';Want=$false;Why='one word only'},
    @{T=' #Qzhunt_Icon.jpg ';Want=$true;Why='one of many alternatives'})){
    $got=Get-LitThreat (New-Padded $asc.GetBytes($c.T))
    Assert-That ((($got -contains 'TwoWords') -or ($got -contains 'ManyAlts')) -eq $c.Want) ("Literal sets in a big file: {0} -> {1}" -f $c.Why,($got -join ','))
}
Assert-That ((Get-LitThreat (New-Padded ([Text.Encoding]::Unicode.GetBytes(' zqModule zqversion ')))) -contains 'TwoWords') 'Both words as UTF-16 text: found.'
Assert-That ((Get-LitThreat $asc.GetBytes('zqversion here, zqmodule zqversion there')) -contains 'TwoWords') 'A small file (searched whole): found.'
Assert-That (-not ((Get-LitThreat $asc.GetBytes('zqversion here, zqmodule there')) -contains 'TwoWords')) 'A small file with the words apart: not found.'
# Four zero bytes are the most common anchor: a match after a long zero run, at the file's start and near its end.
$z=New-Object byte[] 5000; $asc.GetBytes('ABCD').CopyTo($z,3000); Assert-That ((Get-LitThreat $z) -contains 'ZeroHex') 'After a long run of zeros: found.'
$z=New-Object byte[] 5000; for($i=4;$i -lt $z.Length;$i++){ $z[$i]=0x61 }; $asc.GetBytes('ABCD').CopyTo($z,4); Assert-That ((Get-LitThreat $z) -contains 'ZeroHex') 'At the start of the file: found.'
$z=New-Object byte[] 64; for($i=0;$i -lt $z.Length;$i++){ $z[$i]=0x61 }; $asc.GetBytes('QWERT').CopyTo($z,59); Assert-That ((Get-LitThreat $z) -contains 'AtEnd') 'A string ending at the last byte (its quick test would read past the end): found.'
$z=New-Object byte[] 64; for($i=0;$i -lt $z.Length;$i++){ $z[$i]=0x61 }; $asc.GetBytes('mIxEdCaSeWoRd').CopyTo($z,20); Assert-That ((Get-LitThreat $z) -contains 'MixedCase') 'A nocase string in other letter case: found.'
$z=New-Object byte[] 4000; $z[2000]=0xC7; $z[2001]=0x45; Assert-That ((Get-LitThreat $z) -contains 'GapHex') 'Zeros, a jump, then more bytes: found.'
$z=New-Object byte[] 4000; for($i=0;$i -lt $z.Length;$i++){ $z[$i]=0x61 }; for($i=1000;$i -lt 1004;$i++){ $z[$i]=0 }; $z[1006]=0xC7; $z[1007]=0x46; Assert-That (-not ((Get-LitThreat $z) -contains 'GapHex')) 'One byte different: not found.'
# Random buffers: every piece the literal check left out is searched anyway (CheckLiteralSkips) and must hold no match.
$rnd=New-Object Random 59
for($k=0;$k -lt 40;$k++){
    $b=New-Object byte[] ($rnd.Next(1000,60000)); $rnd.NextBytes($b)
    foreach($p in ' zqmodule ',' zqversion ',' #Qzhunt_BG.txt ',' #Qzhunt_x '){ if($rnd.Next(2) -eq 0){ $asc.GetBytes($p).CopyTo($b,$rnd.Next($b.Length-20)) } }
    [void]$le.ScanBytes('r.bin',$b)
}
Assert-That ($le.LiteralSkipMisses -eq 0) ('No skipped piece held a match: ' + $le.LiteralSkipMisses)
$rq=$pk.GetMethod('RequiredLiteralSets',$sf)
Assert-That (@($rq.Invoke($null,@('module\s?version'))).Count -eq 2) 'Two words apart are two sets, both needed.'
Assert-That ($null -eq $rq.Invoke($null,@('abcd|efgh\s?ijkl'))) 'With "|" on the top level no set is needed by every match.'
Write-Host 'ScanAnchorTest passed: alternatives, joined groups, {,n}, wide, nocase, rare anchors, hash reuse, false-alarm list, switched-off regexes, literal sets, zero-run anchors, quick tests at the file''s end.'
