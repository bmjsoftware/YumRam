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

    # 4. The uninstaller removes the block the same way: its real script (YumramLauncher.HostsBlockScript, from the
    #    launcher's source compiled as a library that is only loaded here - no built program is started) run on a copy.
    $cs=[IO.File]::ReadAllText((Join-Path $repoRoot 'Launcher\YumramLauncher.cs'))
    Assert-That ($cs -match 'vpnNote \+= RemoveHostsBlock\(silent\);' -and $cs -match ('const string HostsBlockStart = "{0}";' -f [regex]::Escape($script:SysHostsStart)) -and $cs -match 'string script = HostsBlockScript\(null, resultFile\);') 'The uninstaller removes YUMRAM''s block with the script tested here.'
    # 5.28.9 (QA uninstall test): the exit code, the result file and the hosts file are checked; one more try on failure
    # (with /S without asking, otherwise only on Yes); what is left is said plainly in both modes and logged.
    $rb=[regex]::Match($cs,'static string RemoveHostsBlock\(bool silent\)[\s\S]*?\r?\n    \}\r?\n').Value
    Assert-That ($rb -match 'for \(int run = 1; run <= 2; run\+\+\)' -and $rb -match 'code = p\.ExitCode' -and $rb -match 'still = HostsHasBlock\(hosts\)' -and $rb -match 'LastLine\(resultFile\)' -and $rb -match 'MessageBox\.Show\(HostsRetryQuestion' -and $rb -match 'if \(silent\) ShowTimedNotice\(note\.Trim\(\), "Uninstall YUMRAM", HostsNoticeSeconds\);' -and $cs -match 'internal const int HostsNoticeSeconds = 120;' -and $rb -match 'UninstallLog\("hosts file: try "') 'The uninstaller reads the exit code and the result file, offers one more try and tells the user.'
    $csc=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    if(-not (Test-Path -LiteralPath $csc)){ $csc=Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
    $lib=Join-Path $tmp 'launcher.dll'
    $o=& $csc /nologo /target:library ('/out:'+$lib) /reference:System.Windows.Forms.dll /reference:System.Management.dll /reference:System.IO.Compression.dll (Join-Path $repoRoot 'Launcher\YumramLauncher.cs') (Join-Path $repoRoot 'Launcher\SafeZip.cs') 2>&1
    Assert-That ($LASTEXITCODE -eq 0) ('The launcher compiles: '+(($o | Out-String).Trim()))
    $L=[Reflection.Assembly]::Load([IO.File]::ReadAllBytes($lib)).GetType('YumramLauncher'); $nps=[Reflection.BindingFlags]'NonPublic,Public,Static'
    $gen=$L.GetMethod('HostsBlockScript',$nps); $noteFn=$L.GetMethod('HostsResultNote',$nps); $lastFn=$L.GetMethod('LastLine',$nps)
    Assert-That ($null -ne $gen -and $null -ne $noteFn -and $null -ne $lastFn) 'The uninstaller''s script can be run on a copy and its result is checked.'
    Assert-That (([string]$gen.Invoke($null,[object[]]@($null,$null))) -match "Join-Path \(\[Environment\]::SystemDirectory\) 'drivers\\etc\\hosts'") 'Without a path the script works on the real hosts file.'
    $rf=Join-Path $tmp 'YUMRAM-uninstall-hosts.txt'
    # HoldMs: another program has the file open for reading that long (-1: until the script ends).
    $runHosts={ param([int]$HoldMs)
        if(Test-Path -LiteralPath $rf){ Remove-Item -LiteralPath $rf -Force }
        $ps=[string]$gen.Invoke($null,[object[]]@([string]$f,[string]$rf)); $hold=$null
        if($HoldMs){ $hold=New-Object IO.FileStream($f,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read) }
        try{
            $p=Start-Process powershell.exe -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-EncodedCommand',([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($ps))) -WindowStyle Hidden -PassThru
            [void]$p.Handle
            if($HoldMs -gt 0){ Start-Sleep -Milliseconds $HoldMs } elseif($HoldMs -lt 0){ [void]$p.WaitForExit(60000) }
        }finally{ if($hold){ $hold.Dispose() } }
        Assert-That ($p.WaitForExit(60000)) 'The uninstaller''s script finished.'
        return [pscustomobject]@{ Code=$p.ExitCode; Line=[string]$lastFn.Invoke($null,[object[]]@([string]$rf)) }
    }
    $copy=Add-SysHostsBlock -Text $broken -Domains @('z.example.com') -Sources @('Test')
    $removed=Remove-SysHostsBlock -Text $copy
    [IO.File]::WriteAllBytes($f,$enc.GetBytes($copy))
    $x=& $runHosts 0
    Assert-That ($x.Code -eq 0 -and $x.Line -match '^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d \| removed \| exit 0 \| read tries 1 \| write tries 1 \|$' -and $enc.GetString([IO.File]::ReadAllBytes($f)) -ceq $removed) ('The uninstaller leaves exactly what Turn off leaves: {0}' -f $x.Line)
    # 5.28.9 (QA uninstall test): while another program had the hosts file open, the write failed at once, the script
    # ended with an error nobody read, and the block stayed. Now it tries again for up to 10 s and says how it went.
    [IO.File]::WriteAllBytes($f,$enc.GetBytes($copy))
    $x=& $runHosts 3000
    $tries=[int][regex]::Match($x.Line,'write tries (\d+)').Groups[1].Value
    Assert-That ($x.Code -eq 0 -and $x.Line -match '\| removed \| exit 0 \|' -and $tries -gt 1 -and $enc.GetString([IO.File]::ReadAllBytes($f)) -ceq $removed) ('In use for 3 s: removed on a later try: {0}' -f $x.Line)
    [IO.File]::WriteAllBytes($f,$enc.GetBytes($copy))
    $x=& $runHosts -1
    Assert-That ($x.Code -eq 1 -and $x.Line -match '\| failed \| exit 1 \| read tries 1 \| write tries 20 \| \S' -and $enc.GetString([IO.File]::ReadAllBytes($f)) -ceq $copy) ('In use the whole time: a clean failure with the error text, the file unchanged: {0}' -f $x.Line)
    [IO.File]::WriteAllBytes($f,$enc.GetBytes($orig))
    $x=& $runHosts 0
    Assert-That ($x.Code -eq 0 -and $x.Line -match '\| no block \| exit 0 \|' -and $enc.GetString([IO.File]::ReadAllBytes($f)) -ceq $orig) ('A file without the block is left exactly as it was: {0}' -f $x.Line)
    Assert-That ([string]$lastFn.Invoke($null,[object[]]@([string](Join-Path $tmp 'none.txt'))) -eq 'no result line') 'No result file: said so in the log.'
    # With /S the final notice must not wait for ever (winget, scripts): it closes itself. Shown here for 1 s.
    $timed=$L.GetMethod('ShowTimedNotice',$nps)
    $rs=[runspacefactory]::CreateRunspace(); $rs.ApartmentState='STA'; $rs.Open()
    $pw=[powershell]::Create(); $pw.Runspace=$rs
    [void]$pw.AddScript({ param($m) $sw=[Diagnostics.Stopwatch]::StartNew(); $m.Invoke($null,[object[]]@('HostsBlockTest: this closes by itself.','HostsBlockTest',1)); $sw.Elapsed.TotalSeconds }).AddArgument($timed)
    $ar=$pw.BeginInvoke()
    $done=$ar.AsyncWaitHandle.WaitOne(20000)
    $secs=$(if($done){ @($pw.EndInvoke($ar))[0] }else{ -1 }); $pw.Dispose(); if($done){ $rs.Dispose() }
    Assert-That ($done -and $secs -lt 15) ('The /S notice closes by itself ({0:N1} s).' -f $secs)
    Assert-That ([string]$noteFn.Invoke($null,[object[]]@(0,$false)) -eq '') 'Removed: nothing to tell.'
    $n1=[string]$noteFn.Invoke($null,[object[]]@(1,$true)); $n2=[string]$noteFn.Invoke($null,[object[]]@(2,$true))
    Assert-That ($n1 -match 'still in the hosts file' -and $n1 -match [regex]::Escape('drivers\etc\hosts') -and $n1 -match '"end" line' -and $n2 -match 'link') 'Still there: the user is told and gets the manual steps.'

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
