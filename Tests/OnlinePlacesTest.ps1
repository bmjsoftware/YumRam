#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# D-041 addendum (CEO and QA, 5.29.3): Tests\online-places.txt names every place in the code that goes online or starts something
# that does, each with its row on the privacy page (bmjsoftware.github.io/privacy.html). A new place without a line fails here:
# put it on the privacy page FIRST, then on the list. A line whose place is gone fails too.
#   .\Tests\OnlinePlacesTest.ps1 -Missing     prints the places that have no line yet
# What this can show: that a place is missing from the list. Not: that nothing is missing. QA's walk through the finished build
# (Windows' own logs of names looked up and connections made) is the second half.
param([switch]$Missing)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

# Everything that can make a contact, by kind. A kind that is found nowhere fails (the pattern would be wrong or no longer needed).
$kinds=[ordered]@{
    'web request'  ='(?i)\bInvoke-WebRequest\b|\bInvoke-RestMethod\b|\bWebClient\b|\bHttpClient\b|\bHttpWebRequest\b|\bWebRequest\b|\bStart-BitsTransfer\b|\bbitsadmin\b|\bcurl(\.exe)?\s|\bXMLHTTP\b'
    'connection'   ='(?i)\bTcpClient\b|\bUdpClient\b|\bnew Socket\(|Sockets\.Socket\]|\bClientWebSocket\b|\bTest-NetConnection\b|\bTest-Connection\b|\bNetworkInformation\.Ping\b|\bping(\.exe)\b|\btracert'
    'name look-up' ='(?i)\bResolve-DnsName\b|\bGetHost(Addresses|Entry|ByName)(Async)?\b|\bnslookup\b|\bDnsQuery\w*\b'
    'winget'       ='(?i)\bwinget(\.exe)?\b.{0,40}\b(list|upgrade|install|show|search|source|pin)\b|\bGet-YumWingetPath\b|\bInvoke-YumWinget\w*|\bGet-SysWinget\b|&\s*\$Winget\b|-FilePath\s+\$Winget\b'
    'Windows Update'='(?i)Microsoft\.Update\.(Session|Searcher|AutoUpdate)|\bUsoClient\b|\bwuauclt\b'
    'opens a page' ='(?i)(Start-Process|\bOpen-Yum\w*Url\w*|\[Diagnostics\.Process\]::Start)\b.{0,160}(https?://|\$url|\$uri|\$link|\$page|\.Url\b)|ms-settings:|ms-windows-store:'
    'Defender'     ='(?i)\bUpdate-MpSignature\b|\bMpCmdRun(\.exe)?\b.{0,60}SignatureUpdate|\bStart-MpScan\b'
}

function Get-Places([string]$repo) {
    # file > function > kind. Comments don't count. In C#, XAML and command files there is no function: '-'.
    $r=@{}
    $files=@(foreach($d in 'App','Core','UI','Launcher','Config','Installer','Tools\Runtime'){ $p=Join-Path $repo $d; if([IO.Directory]::Exists($p)){ [IO.Directory]::GetFiles($p,'*.*','AllDirectories') | Where-Object { $_ -match '\.(ps1|psm1|cs|xaml|cmd|bat|nsi|nsh|iss|vbs)$' } } })
    $files+=@([IO.Directory]::GetFiles($repo,'*.ps1'))+@([IO.Directory]::GetFiles($repo,'*.cmd'))
    foreach($f in ($files | Sort-Object -Unique)){
        $rel=$f.Substring($repo.Length+1).Replace('\','/'); $text=[IO.File]::ReadAllText($f); $spans=@()
        if($f -match '\.psm?1$'){
            $t=$null; $e=$null; $ast=[Management.Automation.Language.Parser]::ParseInput($text,[ref]$t,[ref]$e)
            $b=New-Object Text.StringBuilder $text
            foreach($k in $t){ if([string]$k.Kind -eq 'Comment'){ for($i=$k.Extent.StartOffset;$i -lt $k.Extent.EndOffset;$i++){ if($b[$i] -ne "`n" -and $b[$i] -ne "`r"){ $b[$i]=[char]' ' } } } }
            $text=$b.ToString()
            $spans=@($ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] },$true) | ForEach-Object { [pscustomobject]@{From=$_.Extent.StartOffset;To=$_.Extent.EndOffset;Name=[string]$_.Name} })
        }elseif($f -match '\.cs$'){ $text=[regex]::Replace($text,'(?m)(?<![:"])//.*$','') }
        elseif($f -match '\.xaml$'){ $text=[regex]::Replace($text,'(?s)<!--.*?-->',{ param($m) $m.Value -replace '[^\r\n]',' ' }) }
        else{ $text=[regex]::Replace($text,'(?im)^\s*(;|#|::|rem\b).*$','') }
        foreach($kind in $kinds.Keys){
            foreach($m in [regex]::Matches($text,$kinds[$kind])){
                $in=@($spans | Where-Object { $m.Index -ge $_.From -and $m.Index -lt $_.To } | Sort-Object { $_.To-$_.From } | Select-Object -First 1)
                $key='{0} > {1} > {2}' -f $rel,$(if($in.Count){ $in[0].Name }else{ '-' }),$kind
                if(-not $r.ContainsKey($key)){ $s=$text.LastIndexOf("`n",$m.Index)+1; $z=$text.IndexOf("`n",$m.Index); if($z -lt 0){ $z=$text.Length }; $r[$key]=$text.Substring($s,[math]::Min(170,$z-$s)).Trim() }
            }
        }
    }
    return $r
}
$places=Get-Places $repo
$file=Join-Path $PSScriptRoot 'online-places.txt'; $rows=@{}; $lines=@{}; $bad=New-Object Collections.Generic.List[string]
if([IO.File]::Exists($file)){
    foreach($l in [IO.File]::ReadAllLines($file)){
        if(-not $l.Trim() -or $l.StartsWith('#')){ continue }
        if($l -match '^row (\w[\w-]*): (.{10,})$'){ $rows[$Matches[1]]=$Matches[2]; continue }
        if($l -match '^(.+? > .+? > .+?) \| ([\w-]+(?:, [\w-]+)*)(?: \| (.+))?$'){ if($lines.ContainsKey($Matches[1])){ $bad.Add('twice: '+$l) }; $lines[$Matches[1]]=$Matches[2] }else{ $bad.Add('not readable: '+$l) }
    }
}
$new=@($places.Keys | Where-Object { -not $lines.ContainsKey($_) } | Sort-Object)
if($Missing){ foreach($k in $new){ '{0}   ## {1}' -f $k,$places[$k] }; return }

# QA: a made-up new place, in a folder of its own, has to be found as "on no list"; the same words in a comment are not a place.
$try=Join-Path ([IO.Path]::GetFullPath($env:TEMP)) ('yum-place-'+[guid]::NewGuid().ToString('N')); [void][IO.Directory]::CreateDirectory((Join-Path $try 'Core'))
try{
    [IO.File]::WriteAllText((Join-Path $try 'Core\MadeUp.ps1'),"function Get-MadeUp { Invoke-WebRequest -Uri 'https://made-up.example/list' }`r`nfunction Get-Nothing { 1 }   # Invoke-WebRequest, only in a comment`r`n")
    $found=@((Get-Places $try).Keys); Assert-That (($found -join ',') -eq 'Core/MadeUp.ps1 > Get-MadeUp > web request' -and -not $lines.ContainsKey($found[0])) ('A made-up address in the code is found and is on no list, so it stops the build: {0}' -f ($found -join ', '))
}finally{ [IO.Directory]::Delete($try,$true) }
Assert-That ($bad.Count -eq 0) ('Tests\online-places.txt: {0}' -f ($bad -join '; '))
Assert-That ($new.Count -eq 0) ('These places go online, or start something that does, and are on no list. Put them on the privacy page first, then in Tests\online-places.txt: {0}' -f ($new -join '; '))
$gone=@($lines.Keys | Where-Object { -not $places.ContainsKey($_) } | Sort-Object); Assert-That ($gone.Count -eq 0) ('No longer in the code: take the line off, and see whether the privacy page still needs its row: {0}' -f ($gone -join '; '))
$words='nothing','browser','here','settings'   # contacts nothing by itself / opens your browser / this PC only / opens Windows' own settings
$used=@{}; $norow=New-Object Collections.Generic.List[string]
foreach($k in $lines.Keys){ foreach($w in ($lines[$k] -split ', ')){ $used[$w]=$true; if($words -notcontains $w -and -not $rows.ContainsKey($w)){ $norow.Add("$k ($w)") } } }
Assert-That ($norow.Count -eq 0) ('A place with a row that is not named at the top of the list: {0}' -f ($norow -join '; '))
$idle=@($rows.Keys | Where-Object { -not $used.ContainsKey($_) } | Sort-Object); Assert-That ($idle.Count -eq 0) ('A row no place in the code needs any more: {0}' -f ($idle -join ', '))
$found=@($places.Keys | ForEach-Object { ($_ -split ' > ')[2] } | Sort-Object -Unique); $not=@($kinds.Keys | Where-Object { $found -notcontains $_ -and $_ -ne 'Defender' }); Assert-That ($not.Count -eq 0) ('Kinds that are found nowhere: {0}' -f ($not -join ', '))
Write-Host ('OnlinePlacesTest passed: {0} places in the code, {1} rows of the privacy page.' -f $lines.Count,$rows.Count)
