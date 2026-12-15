#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.8 (user 2026-12-12: "a test for everything"): small helpers that had no test at all - CSV history lines,
# crash codes, privacy redaction, WinGet table reading, versions, names, temperatures, memory bands, text shortening.
# Each one is checked with ordinary input, odd input and the input that broke something before.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$n=0; function Pass { $script:n++ }

# Diagnostics history: a sample survives the trip to a CSV line and back; "not available" stays empty, never 0.
$s=[pscustomobject]@{Time=[datetime]'2026-12-12T07:15:32Z';CpuPct=12.5;MemPct=64;AvailMB=8123;CommitPct=$null;GpuPct=3;VramMB=1024;DiskPct=0;DiskMs=0.4;CpuTempC=61;GpuTempC=$null}
$line=ConvertTo-YumDiagCsvLine -Sample $s
Assert-That ($line -eq '2026-12-12T07:15:32Z,12.5,64,8123,,3,1024,0,0.4,61,') ("CSV line: $line"); Pass
$back=ConvertFrom-YumDiagCsvLine -Line $line
Assert-That ($back.CpuPct -eq 12.5 -and $null -eq $back.CommitPct -and $back.DiskPct -eq 0 -and $back.Time.ToUniversalTime().Hour -eq 7) 'CSV line reads back the same.'; Pass
Assert-That ($null -eq (ConvertFrom-YumDiagCsvLine -Line '1,2,3') -and $null -eq (ConvertFrom-YumDiagCsvLine -Line ('yesterday'+(',1'*10)))) 'A damaged line is skipped, not misread.'; Pass
$de=[Threading.Thread]::CurrentThread.CurrentCulture; try{ [Threading.Thread]::CurrentThread.CurrentCulture='de-DE'; Assert-That ((ConvertTo-YumDiagCsvLine -Sample $s) -eq $line) 'A German PC (comma decimals) writes the same line.' }finally{ [Threading.Thread]::CurrentThread.CurrentCulture=$de }; Pass

# Crash codes: any spelling of a code finds its plain explanation.
$b=Format-YumBugcheck -Code '0x1A'
Assert-That ($b.Code -eq '0x0000001a' -and $b.Name -eq 'MEMORY_MANAGEMENT' -and $b.Hint) ('0x1A is MEMORY_MANAGEMENT: {0}' -f $b.Name); Pass
$u=Format-YumBugcheck -Code '0xDEADBEEF'
Assert-That ($u.Code -eq '0xdeadbeef' -and -not $u.Name) 'An unknown code keeps its number and claims no name.'; Pass

# Privacy: an exported report never carries the user name, profile folder or PC name.
$raw="C:\Users\$env:USERNAME\AppData\x.log on $env:COMPUTERNAME by $env:USERNAME"
$p=Protect-YumDiagText -Text ($raw.Replace($env:USERPROFILE,$env:USERPROFILE.ToUpperInvariant()))
Assert-That ($p -notmatch [regex]::Escape($env:USERNAME) -and $p -notmatch [regex]::Escape($env:COMPUTERNAME) -and $p -match '%USERPROFILE%' -and $p -match '<pc>') ("Redacted: $p"); Pass

# WinGet tables: columns are cut by screen width (a wide CJK name takes two cells); a sentence is not a row.
$cells=Split-YumWingetLine -Line 'Notepad++   Notepad++.Notepad++ 8.6   8.7' -Starts @(0,12,32,38)
Assert-That ($cells.Count -eq 4 -and $cells[0] -eq 'Notepad++' -and $cells[1] -eq 'Notepad++.Notepad++' -and $cells[2] -eq '8.6' -and $cells[3] -eq '8.7') ('Row cut into: {0}' -f ($cells -join ' | ')); Pass
$wide=([string][char]0x5FAE)+([string][char]0x4FE1)   # two wide characters = 4 cells
$cells=Split-YumWingetLine -Line ($wide+'        Tencent.WeChat') -Starts @(0,12)
Assert-That ($cells[0] -eq $wide -and $cells[1] -eq 'Tencent.WeChat') ('Wide name cut right: {0}' -f ($cells -join ' | ')); Pass
Assert-That ((Test-YumWingetRowShape -Line 'Notepad++   Notepad++.Notepad++ 8.6   8.7' -Starts @(0,12,32,38)) -and -not (Test-YumWingetRowShape -Line 'No installed package found matching input criteria.' -Starts @(0,12,32,38))) 'A table row is a row; a WinGet sentence is not.'; Pass

# Commands: the program part of a command line, quoted or not, with environment variables.
Assert-That ((Get-YumExeFromCommand -Command '"C:\Program Files\App\app.exe" --min') -eq 'C:\Program Files\App\app.exe') 'Quoted program.'; Pass
Assert-That ((Get-YumExeFromCommand -Command 'C:\Program Files\App\app.exe --min') -eq 'C:\Program Files\App\app.exe') 'Unquoted program with spaces.'; Pass
Assert-That ((Get-YumExeFromCommand -Command '%windir%\system32\cmd.exe /c x') -eq (Join-Path $env:windir 'system32\cmd.exe')) 'Environment variables are expanded.'; Pass
Assert-That ((Expand-YumAutostartText -Text '\SystemRoot\System32\drivers\x.sys') -ieq (Join-Path $env:windir 'System32\drivers\x.sys') -and (Expand-YumAutostartText -Text '\??\C:\x.sys') -eq 'C:\x.sys' -and (Expand-YumAutostartText -Text 'System32\svchost.exe') -ieq (Join-Path $env:windir 'System32\svchost.exe')) 'Windows'' own service and driver path forms are read.'; Pass
Assert-That ($null -eq (ConvertFrom-YumFileTimeSafe -Value 0) -and $null -eq (ConvertFrom-YumFileTimeSafe -Value 'x') -and (ConvertFrom-YumFileTimeSafe -Value ([datetime]'2026-01-02').ToFileTime()).Year -eq 2026) 'File times: 0 and junk are "unknown", a real one is read.'; Pass

# Versions and names.
Assert-That ((ConvertTo-YumVersion -Text 'v5.28.7') -eq [version]'5.28.7' -and (ConvertTo-YumVersion -Text '10.0.16 (x64)') -eq [version]'10.0.16' -and $null -eq (ConvertTo-YumVersion -Text 'Unknown') -and $null -eq (ConvertTo-YumVersion -Text '7')) 'Version text is read; non-versions are not guessed.'; Pass
Assert-That ((ConvertTo-YumVersion -Text '5.28.10') -gt (ConvertTo-YumVersion -Text '5.28.9')) '5.28.10 is newer than 5.28.9 (numbers, not text).'; Pass
Assert-That ((ConvertTo-YumNameKey -Text 'R.E.P.O. (Steam)') -eq 'reposteam') 'Name keys ignore case and punctuation.'; Pass
Assert-That ((Test-YumNameInList -Name 'Game.exe' -List @('game')) -and (Test-YumNameInList -Name 'game' -List @('GAME.exe')) -and -not (Test-YumNameInList -Name 'games' -List @('game')) -and -not (Test-YumNameInList -Name '' -List @(''))) 'A name in a list: with or without .exe on either side, never a partial name, never an empty one.'; Pass
Assert-That ((Test-YumNameMatchesAny -Name 'cs2.exe' -Names @('CS2')) -and -not (Test-YumNameMatchesAny -Name 'cs' -Names @('cs2'))) 'Name matching for Intelligence works the same way.'; Pass
Assert-That ((Test-YumVirusTotalKeyText -Key ('a'*64)) -and -not (Test-YumVirusTotalKeyText -Key ('a'*63)) -and -not (Test-YumVirusTotalKeyText -Key ('g'*64))) 'Only a 64-character key is taken as a VirusTotal key.'; Pass

# What people read: temperatures with a colour, memory bands, short descriptions that fit.
$tc=Format-YumTemp -Celsius 84.4 -Warm 75 -Hot 85
Assert-That ($tc.Text -eq '84°C' -and $tc.Hex -eq '#FBBF24' -and (Format-YumTemp -Celsius 90 -Warm 75 -Hot 85).Hex -eq '#F87171' -and (Format-YumTemp -Celsius 40 -Warm 75 -Hot 85).Hex -eq '#86EFAC' -and $null -eq (Format-YumTemp -Celsius $null -Warm 75 -Hot 85)) ('Temperatures: {0} {1}' -f $tc.Text,$tc.Hex); Pass
Assert-That ((Get-YumRamBand -TotalGB 7.8) -eq '8' -and (Get-YumRamBand -TotalGB 15.9) -eq '16' -and (Get-YumRamBand -TotalGB 31.7) -eq '32' -and (Get-YumRamBand -TotalGB 128) -eq '64+' -and (Get-YumRamBand -TotalGB 0) -eq '') 'Memory bands for shared results (what Windows reports, a bit under the size on the box).'; Pass
$long=('This service keeps the clock right. '+('x'*300))
Assert-That ((Get-YumFirstSentence -Text $long) -eq 'This service keeps the clock right.') 'The first sentence is used.'; Pass
$one=Get-YumFirstSentence -Text ('y'*400) -Max 100
Assert-That ($one.Length -le 100 -and $one.EndsWith('...')) ('A long description fits its space ({0} characters).' -f $one.Length); Pass
Assert-That ((Get-YumFirstSentence -Text "  `r`n ") -eq '') 'Nothing to say: nothing shown.'; Pass

# Steam libraries: every library Steam lists that is there now (tests use a stand-in list).
$script:Yum['TestSteamLibraries']=@('C:\StandIn'); try{ Assert-That ((@(Get-YumSteamLibraries) -join '|') -eq 'C:\StandIn') 'Steam libraries can be pointed at test folders.' }finally{ $script:Yum.Remove('TestSteamLibraries') }; Pass

# About > Thanks: every person is in CREDITS.md too, by public handle only, and the About page has the list.
$cr=@(Get-YumCredits); $md=[IO.File]::ReadAllText((Join-Path $repoRoot 'CREDITS.md'))
Assert-That ($cr.Count -ge 1) 'The Thanks list is not empty.'; Pass
# A handle may be "@name" (as the person asked, 5.28.8); an e-mail address never. On GitHub an @handle is in `code`, so
# GitHub does not notify whoever owns that name there - no bare "@name" in CREDITS.md (bmjsoftware@gmail.com is ours).
foreach($c in $cr){ Assert-That ($c.Handle -and $c.Where -and $c.How -and $c.Handle -match '^@?[\w.-]+( [\w.-]+)*$' -and ($c.Where+$c.How) -notmatch '@') ('Public handle, place and help only: {0}' -f $c.Handle); $cell=$(if($c.Handle.StartsWith('@')){ '`'+$c.Handle+'`' }else{ $c.Handle }); Assert-That ($md -match ('\|\s*'+[regex]::Escape($cell)+'\s*\|\s*'+[regex]::Escape($c.Where)+'\s*\|')) ('CREDITS.md names {0} ({1}).' -f $cell,$c.Where) }; Pass
Assert-That ($md -notmatch '(?<![\w`])@\w') 'No bare @handle in CREDITS.md - GitHub would notify that account.'; Pass
$rows=@([regex]::Matches($md,'(?m)^\|\s*([^|\s][^|]*?)\s*\|') | ForEach-Object { $_.Groups[1].Value } | Where-Object { $_ -notmatch '^(Name|-+)' })
Assert-That ($rows.Count -eq $cr.Count) ('CREDITS.md and the About page list the same people ({0} / {1}).' -f $rows.Count,$cr.Count); Pass
foreach($c in $cr){ Assert-That ($md.Contains('| '+$c.How+' |') -and $c.How -cmatch '^[A-Z]') ('CREDITS.md has the same words, starting with a capital: {0}' -f $c.How) }; Pass
# The About window: one block per person (handle semibold, site muted, help on its own line); no names = no card.
Add-Type -AssemblyName PresentationFramework
[xml]$ax=Read-YumXamlText -Path (Join-Path $repoRoot 'UI\Xaml\About.xaml'); $aw=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $ax))
Assert-That ((Set-YumAboutCredits -Window $aw) -eq $cr.Count) 'Thanks shows everyone.'; Pass
$blk=@($aw.FindName('CreditsList').Children); $in=@($blk[0].Inlines)
Assert-That ($blk.Count -eq $cr.Count -and $in[0].Text -eq $cr[0].Handle -and $in[0].FontWeight.ToString() -eq 'SemiBold' -and $in[1].Text -eq (' · '+$cr[0].Where) -and $in[1].FontWeight.ToString() -ne 'SemiBold' -and $in[2] -is [System.Windows.Documents.LineBreak] -and $in[3].Text -eq $cr[0].How) 'One block per person: handle bold, site and help plain.'; Pass
Assert-That ($in[0].Foreground -eq $aw.TryFindResource('Text') -and $in[1].Foreground -eq $aw.TryFindResource('TextMuted')) 'The name is in the main text colour, the site muted.'; Pass
Assert-That ([System.Windows.Automation.AutomationProperties]::GetName($blk[0]) -match [regex]::Escape($cr[0].Handle)) 'Narrator reads each person by name.'; Pass
function Get-YumCredits { @() }
Assert-That ((Set-YumAboutCredits -Window $aw) -eq 0 -and $aw.FindName('CreditsCard').Visibility -eq 'Collapsed' -and $aw.FindName('CreditsTitle').Visibility -eq 'Collapsed' -and @($aw.FindName('CreditsList').Children).Count -eq 0) 'Nobody to thank: the card is hidden, not empty.'; Pass
"HelpersTest passed ($n checks)."