#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# D-041 (CEO, 5.29.3): "No account and no ads." Tests\promises.txt names this test.
#  1  No window asks for a name, an e-mail address or a password. The one secret field is your own VirusTotal key, which is optional.
#  2  No window shows a web page or a picture from the internet, which is what an ad would need.
#  3  The free VPN and the antivirus start without anything like that (see Tests\PromiseNetworkTest.ps1 for what the VPN sends).
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$ask='(?i)\b(e-?mail|user ?name|password|passcode|pass ?phrase|sign[ -]?(in|up)|log ?in|register|licen[cs]e key|account)\b'
$web='(?i)<(WebBrowser|Frame|MediaElement|wv2:WebView2|WebView2)\b|(Source|ImageSource|UriSource)="https?://'
Assert-That ('Your e-mail' -match $ask -and '<Image Source="https://example.com/a.png"/>' -match $web) 'The patterns find what they look for.'
$fields=0; $secret=@(); $wrong=@(); $shown=@(); $all=@([IO.Directory]::GetFiles((Join-Path $repo 'UI'),'*.*','AllDirectories') | Where-Object { $_ -match '\.(xaml|ps1)$' })
Assert-That ($all.Count -gt 40) ('{0} files read.' -f $all.Count)
foreach($f in $all){
    $t=[IO.File]::ReadAllText($f); $n=[IO.Path]::GetFileName($f)
    foreach($m in [regex]::Matches($t,'(?s)<(TextBox|PasswordBox)\s[^>]*>')){
        $fields++; if($m.Groups[1].Value -eq 'PasswordBox'){ $secret+=$n }
        # what the field is called: its own name, the name a screen reader says, and its help text
        $says=@([regex]::Matches($m.Value,'(?:x:Name|AutomationProperties\.Name|ToolTip)="([^"]*)"') | ForEach-Object { $_.Groups[1].Value }) -join ' / '
        if($says -match $ask){ $wrong+=('{0}: {1}' -f $n,$says) }
    }
    if($t -match $web -or ($n -match '\.ps1$' -and $t -match '(?i)New-Object\s+(System\.)?Windows\.(Controls\.(WebBrowser|PasswordBox|Frame)|Forms\.WebBrowser)|BitmapImage[^\r\n]{0,80}https?://')){ $shown+=$n }
}
Assert-That ($fields -gt 20) ('{0} fields read.' -f $fields)
Assert-That ($wrong.Count -eq 0) ('No window asks for a name, an e-mail address or a password: {0}' -f ($wrong -join '; '))
Assert-That (($secret -join ',') -eq 'VirusTotalKey.xaml') ('The only secret field is your own VirusTotal key: {0}' -f ($secret -join ','))
Assert-That ($shown.Count -eq 0) ('No window shows a web page or a picture from the internet, so there is no place for an ad: {0}' -f ($shown -join ', '))
# ---- 3: the antivirus and the free VPN never look for an account of ours; there is none
foreach($f in 'Core\ScanEngine.cs','Core\ClamAv.ps1','Core\YumVpn.ps1','Core\WireGuard.ps1'){
    $t=[regex]::Replace([IO.File]::ReadAllText((Join-Path $repo $f)),'(?m)^\s*(#|//).*$','')
    Assert-That ($t -notmatch '(?i)Get-Credential|LicenseKey|SubscriptionId|/login\b|/signin\b|/oauth') ('No account is needed for it: {0}' -f $f)
}
Write-Host ('PASS: NoAccountTest ({0} fields in the windows)' -f $fields)
