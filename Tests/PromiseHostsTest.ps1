#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# D-041 (CEO, 5.29.3): the addresses in the code and the privacy page. Tests\promises.txt names this test; see Tests\OnlinePlacesTest.ps1 too.
#  1  Every internet address in the code is on one of the two lists below. A new one fails here: put it on the privacy page
#     (bmjsoftware.github.io/privacy.html) FIRST, then on the list. The lists were compared with the page on 22 Dec 2026.
#  2  An address that is only ever opened in the browser is not contacted by YUMRAM itself.
#  3  Play with YUMRAM writes its own list and its own shortcuts, nothing of the launcher.
#  4  The advanced inventory on Startup apps has no command that changes anything.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

# Contacted by YUMRAM itself. Each is named on the privacy page.
$contacted='api.github.com','github.com','raw.githubusercontent.com','www.virustotal.com','www.cloudflare.com','speed.cloudflare.com','api.cloudflareclient.com','download.wireguard.com','rdap.arin.net',
    'www.asus.com','dlcdnets.asus.com','www.bing.com','en.wikipedia.org','text.pollinations.ai','adaway.org','pgl.yoyo.org','yumram-results.bmjsoftware.workers.dev'
# Opened in your browser when you click, never contacted by YUMRAM. schemas.microsoft.com is a name inside window files, not an address.
$browser='bmjsoftware.github.io','duckduckgo.com','donatr.ee','apps.microsoft.com','support.microsoft.com','www.dell.com','pcsupport.lenovo.com','support.hp.com','www.acer.com','www.msi.com','www.gigabyte.com','www.asrock.com','www.samsung.com','mysupport.razer.com','schemas.microsoft.com'

$files=@(foreach($d in 'App','Core','UI','Launcher','Config'){ [IO.Directory]::GetFiles((Join-Path $repo $d),'*.*','AllDirectories') | Where-Object { $_ -match '\.(ps1|cs|xaml|json)$' } })
Assert-That ($files.Count -gt 100) ('{0} files read.' -f $files.Count)
$call='Invoke-WebRequest|Invoke-RestMethod|WebClient|HttpClient|WebRequest|Download(String|File|Data)|Upload(String|Data)'
$seen=@{}; $new=New-Object System.Collections.Generic.List[string]; $wrong=New-Object System.Collections.Generic.List[string]
foreach($f in $files){
    $rel=$f.Substring($repo.Length+1); $n=0
    foreach($line in [IO.File]::ReadAllLines($f)){
        $n++
        foreach($m in [regex]::Matches($line,'(?i)https?://([a-z0-9-]+(?:\.[a-z0-9-]+)*\.[a-z]{2,})(?=[/"''?:\s<)}]|$)')){
            $h=$m.Groups[1].Value.ToLowerInvariant(); $seen[$h]=$true
            if($contacted -notcontains $h -and $browser -notcontains $h){ $new.Add(('{0}:{1} {2}' -f $rel,$n,$h)) }
            elseif($browser -contains $h -and $line -match $call){ $wrong.Add(('{0}:{1} {2}' -f $rel,$n,$h)) }
        }
    }
}
Assert-That ($new.Count -eq 0) ('An address that is on no list. Put it on the privacy page first: {0}' -f ($new -join '; '))
Assert-That ($wrong.Count -eq 0) ('Said to be opened in the browser only, but YUMRAM contacts it: {0}' -f ($wrong -join '; '))
$gone=@($contacted | Where-Object { -not $seen.ContainsKey($_) })
Assert-That ($gone.Count -eq 0) ('No longer in the code; take it off the list, and see whether the privacy page still needs it: {0}' -f ($gone -join ', '))

$t=[IO.File]::ReadAllText((Join-Path $repo 'Core\GameLaunch.ps1'))
Assert-That ($t -notmatch '(?i)localconfig\.vdf|shortcuts\.vdf|LaunchOptions|Set-ItemProperty|New-ItemProperty|SetValue\(') 'Play with YUMRAM knows no file or registry setting of a launcher that it could change.'
$w=@([regex]::Matches($t,'(?m)^.*(Set-Content|Out-File|WriteAll\w+\().*$') | ForEach-Object { $_.Value } | Where-Object { $_ -notmatch 'Get-YumGameLaunchPath' })
Assert-That ($w.Count -eq 0) ('It writes only its own list: {0}' -f ($w -join '; '))
Assert-That ($t -match "CreateShortcut\(" -and $t -match '\.lnk') 'And shortcuts.'

$t=[IO.File]::ReadAllText((Join-Path $repo 'Core\StartupInventory.ps1'))
$c=@([regex]::Matches($t,'(?im)^[^#\r\n]*\b(Set-ItemProperty|New-ItemProperty|Remove-\w+|Set-Content|Out-File|Stop-(Service|Process)|Start-Service|Set-Service|(Disable|Enable|Unregister|Register)-\w+|SetValue\(|DeleteValue\(|DeleteSubKey\w*\(|WriteAll\w+\()') | ForEach-Object { $_.Value.Trim() })
Assert-That ($c.Count -eq 0) ('The advanced inventory only looks: {0}' -f ($c -join '; '))
Write-Host ('PASS: PromiseHostsTest ({0} addresses in the code)' -f $seen.Count)
