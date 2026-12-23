#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# D-041 (CEO, 5.29.3), Settings > Privacy and data, "Look up unknown programs online": "Nothing else is sent: no files, no ID, no
# account." Tests\promises.txt names this test. What really leaves is read here, for each of the look-ups:
#  1  What's on my PC: the searches at Bing. The real function talks to a small server inside this test instead of Bing.
#  2  "Look it up" in Uninstall programs: the question to Pollinations.ai
#  3  the same, Wikipedia
# Nothing goes to the internet here.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
. (Join-Path $repo 'Core\Research.ps1')
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path ([IO.Path]::GetFullPath($env:TEMP)) ('yum-look-'+[guid]::NewGuid().ToString('N')); [void][IO.Directory]::CreateDirectory($tmp); $oldDir=$script:Yum.ConfigDirectory
# What would point to this person or this PC.
$guid=''; try{ $guid=[string](Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Cryptography' -Name MachineGuid).MachineGuid }catch{}
$mine=@($env:COMPUTERNAME,$env:USERNAME,$env:USERPROFILE,$guid,[Security.Principal.WindowsIdentity]::GetCurrent().User.Value | Where-Object { $_ -and $_.Length -ge 4 })
function Test-AboutMe([string]$Text){ return (@($mine | Where-Object { $Text.IndexOf($_,[StringComparison]::OrdinalIgnoreCase) -ge 0 }).Count -gt 0) }
Assert-That (Test-AboutMe ('x '+$env:USERNAME.ToUpperInvariant()+' '+$guid)) 'The name of this account would be noticed.'
$name='Zorblax Studio'; $maker='Quenby Works'; $product='Zorblax Suite'   # made-up; nothing else of a program may leave
$ps=$null; $lis=$null
try{
    $script:Yum.ConfigDirectory=$tmp
    # ---- 1
    $lis=New-Object Net.Sockets.TcpListener ([Net.IPAddress]::Loopback),0; $lis.Start(); $port=([Net.IPEndPoint]$lis.LocalEndpoint).Port
    $got=[Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList)); $ps=[powershell]::Create()
    [void]$ps.AddScript({ param($L,$Got)
        try{ while($true){
            $c=$L.AcceptTcpClient(); $s=$c.GetStream(); $s.ReadTimeout=5000; $b=New-Object byte[] 8192; $t=''
            while($t.IndexOf("`r`n`r`n") -lt 0){ $n=$s.Read($b,0,$b.Length); if($n -le 0){ break }; $t+=[Text.Encoding]::UTF8.GetString($b,0,$n) }
            [void]$Got.Add($t); $x='<rss version="2.0"><channel><title>none</title></channel></rss>'
            $r=[Text.Encoding]::ASCII.GetBytes("HTTP/1.1 200 OK`r`nContent-Type: text/xml`r`nContent-Length: $($x.Length)`r`nConnection: close`r`n`r`n$x"); $s.Write($r,0,$r.Length); $c.Close()
        } }catch{}
    }).AddArgument($lis).AddArgument($got); $h=$ps.BeginInvoke()
    $code=(Get-Command Get-YumOnlineResearch).Definition; $n=[regex]::Matches($code,'https?://').Count
    Assert-That ($code.Contains('https://www.bing.com/search?q=') -and [regex]::Matches($code,'https://www\.bing\.com/').Count -eq 1) 'The search address is found in the code.'
    Set-Item Function:\Get-YumOnlineResearch ([scriptblock]::Create($code.Replace('https://www.bing.com/',"http://127.0.0.1:$port/")))
    $script:Yum.Config['EnableOnlineResearch']=$false; $r=Get-YumOnlineResearch -Name $name -Publisher $maker -Product $product
    Assert-That ([bool]$r.Disabled -and $got.Count -eq 0) 'With the switch off nothing is asked.'
    $script:Yum.Config['EnableOnlineResearch']=$true; $r=Get-YumOnlineResearch -Name $name -Publisher $maker -Product $product
    for($i=0;$i -lt 50 -and $got.Count -lt 3;$i++){ Start-Sleep -Milliseconds 100 }
    Assert-That ($got.Count -eq 3) ('Three searches ({0}).' -f $got.Count)
    foreach($q in $got.ToArray()){
        $l=@($q -split "`r`n" | Where-Object { $_ }); $m=[regex]::Match($l[0],'^GET /search\?q=([^& ]+)&format=rss HTTP/1\.1$'); Assert-That ($m.Success) ('A plain search: {0}' -f $l[0])
        $words=[Uri]::UnescapeDataString($m.Groups[1].Value)
        Assert-That ($words -cin "$maker $product $name official software","site:github.com $maker $product $name repository","site:reddit.com $maker $product $name Windows") ('Only the maker, the product and the name of the program are searched for: {0}' -f $words)
        $hd=@($l | Select-Object -Skip 1 | ForEach-Object { ($_ -split ':',2)[0] } | Sort-Object); Assert-That (@($hd | Where-Object { $_ -notin 'Host','User-Agent','Connection' }).Count -eq 0) ('No cookie and nothing else goes along: {0}' -f ($hd -join ','))
        Assert-That ($q -match '(?m)^User-Agent: YUMRAM/[\d.]*\r?$' -and -not (Test-AboutMe $q)) 'Only a name for YUMRAM and its version, nothing about this person or this PC.'
    }
    Set-Item Function:\Get-YumOnlineResearch ([scriptblock]::Create($code))

    # ---- 2 and 3
    $script:Out=New-Object Collections.Generic.List[object]
    function Invoke-RestMethod { param($Uri,$Method='Get',$ContentType,$Body,$Headers,$TimeoutSec,[switch]$UseBasicParsing) $script:Out.Add(@{Uri=[string]$Uri;Method=[string]$Method;Headers=$Headers;Body=$(if($null -ne $Body){[Text.Encoding]::UTF8.GetString($Body)}else{''})}); if([string]$Uri -match 'wikipedia'){ return [pscustomobject]@{query=[pscustomobject]@{search=@()}} }; throw 'caught' }
    [void](Get-YumProgramOnlineSummary -Name "$name 4.2.1" -Publisher $maker)
    $ai=@($script:Out | Where-Object { $_.Uri -match 'pollinations' }); $wiki=@($script:Out | Where-Object { $_.Uri -match 'wikipedia' })
    Assert-That ($ai.Count -eq 1 -and $wiki.Count -ge 1 -and $ai.Count+$wiki.Count -eq $script:Out.Count) ('One question to Pollinations, then Wikipedia, nobody else ({0}).' -f $script:Out.Count)
    $b=$ai[0].Body | ConvertFrom-Json; $f=(@($b.PSObject.Properties | ForEach-Object { $_.Name } | Sort-Object) -join ',')
    Assert-That ($f -eq 'messages,model,private' -and @($b.messages).Count -eq 2 -and [string]$b.messages[1].content -ceq ('Windows program: "{0}" (publisher: {1})' -f $name,$maker)) ('Only the name and the publisher are asked about: {0}' -f [string]$b.messages[1].content)
    foreach($w in $wiki){ $m=[regex]::Match($w.Uri,'^https://en\.wikipedia\.org/w/api\.php\?action=query&list=search&srlimit=5&format=json&srsearch=([^&]+)$'); Assert-That ($m.Success -and [Uri]::UnescapeDataString($m.Groups[1].Value) -cin "$name $maker software","$name software",$name) ('Only the name and the publisher are searched for: {0}' -f $w.Uri) }
    foreach($x in $script:Out.ToArray()){ Assert-That ((@($x.Headers.Keys) -join ',') -eq 'User-Agent' -and -not (Test-AboutMe ($x.Uri+$x.Body+[string]$x.Headers['User-Agent']))) 'Nothing else is sent: no files, no ID, no account.' }
    Write-Host 'PASS: LookupSendsTest'
}finally{
    if($lis){ $lis.Stop() }; if($ps){ try{ [void]$ps.EndInvoke($h) }catch{}; $ps.Dispose() }
    $script:Yum.ConfigDirectory=$oldDir; Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
