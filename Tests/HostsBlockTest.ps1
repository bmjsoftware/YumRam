#requires -Version 5.1
# 5.28.4: ad and tracker blocking in the hosts file. The administrator helper's parts (Core\Admin\SystemAdmin.ps1:
# list parsing, adding and removing YUMRAM's block), the VPN page row, the uninstaller's removal, and - when online -
# the two real lists. The real hosts file is never touched: everything runs on text and on a copy in TEMP.
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
. (Join-Path $repoRoot 'Core\Admin\SystemAdmin.ps1')   # no -Action: only defines its functions
$ErrorActionPreference='Stop'
$tmp=Join-Path $env:TEMP ('yum-hosts-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
try{
    # 1. Parsing: only valid names sent nowhere; never a redirect; never what Windows, updates or the VPN need.
    $list=@"
# a list
0.0.0.0 ads.example.com
127.0.0.1 track.example.net # tracker
0.0.0.0 ADS.EXAMPLE.COM
  0.0.0.0`tspaced.example.org
0.0.0.0 localhost
1.2.3.4 bank.example.com
0.0.0.0 bad_name!.com
0.0.0.0 nodot
0.0.0.0 settings-win.data.microsoft.com
0.0.0.0 github.com
0.0.0.0 edge.cloudflare.com
0.0.0.0 xn--bcher-kva.example
"@
    $d=@(Get-SysHostsDomains -Texts @($list))
    Assert-That (($d -join ',') -eq 'ads.example.com,spaced.example.org,track.example.net,xn--bcher-kva.example') ('Parsed: {0}' -f ($d -join ','))

    # 2. Adding and removing keeps everything else byte for byte (Latin-1 round trip, your own lines, comments).
    $enc=[Text.Encoding]::GetEncoding(28591)
    $orig=$enc.GetString([byte[]](@(0xEF,0xBB,0xBF)+[Text.Encoding]::ASCII.GetBytes("# Copyright (c) Microsoft Corp.`r`n#`r`n127.0.0.1 myserver # mine`r`n")+@(0xE9)+[Text.Encoding]::ASCII.GetBytes(" note`r`n")))
    $on=Add-SysHostsBlock -Text $orig -Domains @('a.example.com','b.example.com') -Sources @('Test list') -When ([datetime]'2026-12-10')
    Assert-That ($on.StartsWith($orig) -and $on -match [regex]::Escape($script:SysHostsStart) -and $on -match '(?m)^0\.0\.0\.0 a\.example\.com\r$' -and $on -match '# Added by YUMRAM on 2026-12-10 \(2 sites\)' -and $on -match '# List: Test list' -and $on.TrimEnd().EndsWith($script:SysHostsEnd)) 'The block is added after your own lines.'
    $again=Add-SysHostsBlock -Text $on -Domains @('c.example.com') -Sources @('Test list')
    Assert-That (([regex]::Matches($again,[regex]::Escape($script:SysHostsStart))).Count -eq 1 -and $again -notmatch 'a\.example\.com' -and $again -match 'c\.example\.com') 'Updating replaces the block (never two).'
    $off=Remove-SysHostsBlock -Text $on
    Assert-That ($off -ceq $orig) 'Turning it off gives back the file byte for byte.'
    # Real hosts files end with blank lines, use LF only, lack a last line break, or have lines added after the block.
    foreach($case in @("127.0.0.1 a`r`n`r`n","127.0.0.1 a`n0.0.0.0 mine.example`n","",("127.0.0.1 a`r`n"+[char]9+"`r`n`r`n`r`n"))){
        $x=Add-SysHostsBlock -Text $case -Domains @('q.example.com') -Sources @('Test')
        Assert-That ((Remove-SysHostsBlock -Text $x) -ceq $case) ('On then off gives back exactly: '+($case -replace "`r",'\r' -replace "`n",'\n'))
        Assert-That ((Remove-SysHostsBlock -Text ($x+"10.0.0.2 later`r`n`r`n")) -ceq ($case+"10.0.0.2 later`r`n`r`n")) 'Lines added after the block are kept exactly.'
    }
    Assert-That ((Remove-SysHostsBlock -Text (Add-SysHostsBlock -Text '127.0.0.1 a' -Domains @('q.example.com') -Sources @('Test'))) -ceq "127.0.0.1 a`r`n") 'Only a missing last line break is added.'    Assert-That ((Remove-SysHostsBlock -Text $orig) -ceq $orig) 'A file without YUMRAM''s block is not changed at all.'
    $broken=$orig+$script:SysHostsStart+"`r`n# Added by YUMRAM`r`n0.0.0.0 a.example.com`r`n`r`n192.168.1.5 nas`r`n"
    $fixed=Remove-SysHostsBlock -Text $broken
    Assert-That ($fixed -match '192\.168\.1\.5 nas' -and $fixed -notmatch 'a\.example\.com' -and $fixed -notmatch 'YUMRAM ad') 'A block without its end line: your lines after it are kept.'

    # 3. The page reads the state without administrator rights.
    $f=Join-Path $tmp 'hosts'
    [IO.File]::WriteAllBytes($f,$enc.GetBytes($orig))
    $s=Get-YumHostsBlockState -Path $f; Assert-That (-not $s.On -and $s.Count -eq 0) 'No block: off.'
    $r=New-YumHostsBlockRow -Status $s; Assert-That ($r.Action -eq 'adblockon' -and $r.ActionText -eq 'Turn on' -and $r.Area -eq 'Network') 'Off: the row offers Turn on.'
    [IO.File]::WriteAllBytes($f,$enc.GetBytes((Add-SysHostsBlock -Text $orig -Domains @('a.example.com','b.example.com','c.example.com') -Sources @('Test') -When (Get-Date))))
    $s=Get-YumHostsBlockState -Path $f; Assert-That ($s.On -and $s.Count -eq 3 -and $s.Added -eq (Get-Date).Date) ('On: {0} sites, added {1}.' -f $s.Count,$s.Added)
    $r=New-YumHostsBlockRow -Status $s; Assert-That ($r.Action -eq 'adblockoff' -and $r.State -eq 'Good' -and $r.Name -match '3 sites') 'On: the row offers Turn off.'
    $r=New-YumHostsBlockRow -Status ([pscustomobject]@{On=$true;Count=9000;Added=(Get-Date).AddDays(-60)}); Assert-That ($r.Action -eq 'adblockupdate' -and $r.State -eq 'Warning' -and $r.ActionText -eq 'Update the list') 'An old list: the row offers Update the list.'
    Assert-That ($script:SysHostsStart -ceq $script:YumHostsBlockStart) 'The page and the helper use the same marker.'

    # 4. The uninstaller removes the block the same way (its script, run on a copy).
    $cs=[IO.File]::ReadAllText((Join-Path $repoRoot 'Launcher\YumramLauncher.cs'))
    Assert-That ($cs -match 'vpnNote \+= RemoveHostsBlock\(\);' -and $cs -match ('const string HostsBlockStart = "{0}";' -f [regex]::Escape($script:SysHostsStart))) 'The uninstaller removes YUMRAM''s block.'
    $body=[regex]::Match($cs,'static string RemoveHostsBlock\(\)[\s\S]*?string script =([\s\S]*?);\r?\n').Groups[1].Value
    $ps=(@([regex]::Matches($body,'"((?:[^"\\]|\\.)*)"') | ForEach-Object { [regex]::Unescape($_.Groups[1].Value) }) -join '')
    Assert-That ($ps -match "drivers\\etc\\hosts'") 'Read the uninstaller''s script.'
    $ps=$ps.Replace("`$h=Join-Path ([Environment]::SystemDirectory) 'drivers\etc\hosts'",("`$h='{0}'" -f $f))
    $copy=Add-SysHostsBlock -Text $broken -Domains @('z.example.com') -Sources @('Test')
    [IO.File]::WriteAllBytes($f,$enc.GetBytes($copy))
    $p=Start-Process powershell.exe -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-EncodedCommand',([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($ps))) -WindowStyle Hidden -PassThru
    Assert-That ($p.WaitForExit(60000)) 'The uninstaller''s script finished.'
    Assert-That ($enc.GetString([IO.File]::ReadAllBytes($f)) -ceq (Remove-SysHostsBlock -Text $copy)) 'The uninstaller leaves exactly what Turn off leaves.'

    # 5. Wiring.
    $sec=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
    Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Vpn.xaml')) -match 'x:Name="TileAdsBtn"' -and $sec -match 'TileAdsBtn\.Add_Click') 'The Simple view has the Ads and trackers tile.'
    Assert-That ($sec -match "\+@\(\`$State\['AdBlock'\]\)" -and $sec -match "\{ \`$_ -in 'adblockon','adblockupdate','adblockoff' \}" -and $sec -match 'Start-YumHostsBlockChange -On \$on') 'The VPN page shows and runs it.'
    $adm=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Admin\SystemAdmin.ps1'))
    Assert-That ($adm -match "'Hosts'\s+\{ Invoke-SysHosts \}" -and @((Get-Command Start-YumSystemAdmin).Parameters['Action'].Attributes | Where-Object { $_ -is [System.Management.Automation.ValidateSetAttribute] } | ForEach-Object { $_.ValidValues }) -contains 'Hosts') 'The administrator helper has the Hosts action.'
    Assert-That (@($script:SysHostsSources | Where-Object { $_.Url -notmatch '^https://(pgl\.yoyo\.org|adaway\.org)/' }).Count -eq 0) 'The lists come only from their fixed HTTPS addresses.'

    # 6. The real lists (needs the internet; skipped when offline).
    [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
    $texts=@(); foreach($src in $script:SysHostsSources){ try{ $texts+=[string](Invoke-WebRequest -Uri $src.Url -UseBasicParsing -TimeoutSec 60 -UserAgent 'YUMRAM').Content }catch{} }
    if($texts.Count -eq @($script:SysHostsSources).Count){
        $each=@($texts | ForEach-Object { @(Get-SysHostsDomains -Texts @($_)).Count })
        $all=@(Get-SysHostsDomains -Texts $texts)
        Assert-That ((@($each | Where-Object { $_ -lt 500 }).Count -eq 0) -and $all.Count -ge 1000 -and $all.Count -le 50000) ('Real lists: {0} -> {1} sites.' -f ($each -join ' + '),$all.Count)
        Assert-That (-not @($all | Where-Object { $_ -match $script:SysHostsNever }).Count) 'Nothing Windows, updates or the VPN need.'
        $note=('{0:N0} sites from the real lists, {1:N0} KB' -f $all.Count,((Add-SysHostsBlock -Text '' -Domains $all -Sources @('x')).Length/1KB))
    } else { $note='real lists skipped (offline)' }
    Write-Host ('HostsBlockTest passed ({0}).' -f $note)
}finally{
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
