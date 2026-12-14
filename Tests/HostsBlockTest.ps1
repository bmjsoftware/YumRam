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
    Assert-That ($cs -match 'string vpnNote = RemoveAdminParts\(rootFull, script, taskPart, prot, silent\);' -and $cs -match ('const string HostsBlockStart = "{0}";' -f [regex]::Escape($script:SysHostsStart)) -and $cs -match 'string script = UninstallAdminScript\(taskPart, vpnPart, hostsPart, null, hostsResult, resultFile\);' -and $cs -match 's\.Append\(HostsBlockFunction\(hostsPath, hostsResultFile\)\);') 'The uninstaller removes YUMRAM''s block with the script tested here.'
    # 5.28.9 (F4, CEO ruling): the no-prompt task, the VPN tunnels and the hosts block go in ONE administrator step - the
    # uninstall asks Windows for administrator rights once. No second prompt, no "Try again?" question in between.
    $un=[regex]::Match($cs,'static int Uninstall\(string root, bool silent\)[\s\S]*?(?=\r?\n    // The uninstaller''s own short record)').Value
    $ra=[regex]::Match($cs,'static string RemoveAdminParts\([\s\S]*?\r?\n    \}\r?\n').Value
    $ha=[regex]::Match($cs,'static string HostsAfterStep\([\s\S]*?\r?\n    \}\r?\n').Value
    Assert-That ($un.Length -gt 5000 -and $ra.Length -gt 500 -and $ha.Length -gt 200) 'The uninstall code was found.'
    Assert-That ([regex]::Matches($un,'Verb = "runas"').Count -eq 1 -and [regex]::Matches($ra,'Verb = "runas"').Count -eq 1 -and [regex]::Matches($un,'RemoveAdminParts\(').Count -eq 2 -and $ra -notmatch '\b(for|while|foreach) \(' -and $un -notmatch 'HostsRetryQuestion' -and $ra -notmatch 'MessageBox') 'The uninstall asks for administrator rights exactly once (one runas, called once, never in a loop, no retry question).'
    # Each part's result is read and logged; what is left is said plainly - also with /S (a notice that closes itself).
    Assert-That ($ra -match 'code = p\.ExitCode' -and $ra -match 'PartLine\(resultFile, "task"\)' -and $ra -match 'PartLine\(resultFile, "vpn"\)' -and $ra -match 'UninstallLog\("no-prompt task: "' -and $ra -match 'UninstallLog\("VPN tunnels: "' -and $ra -match 'note \+= HostsAfterStep\(hosts, hostsResult, code, silent\);' -and $ra -match 'if \(left\) note \+= TaskLeftNote;' -and $ra -match 'if \(left\) note \+= VpnLeftNote;' -and $ra -match 'HasOwnTunnels\(\)') 'Each part of the step is checked and logged.'
    Assert-That ($ha -match 'still = HostsHasBlock\(hosts\)' -and $ha -match 'foreach \(string l in HostsLogLines\(lines, code, still\)\) UninstallLog\(l\);' -and $ha -match 'UninstallLog\("hosts file: still there - the user was told how to remove it: "' -and $ha -match 'if \(silent\) ShowTimedNotice\(note\.Trim\(\), "Uninstall YUMRAM", HostsNoticeSeconds\);' -and $cs -match 'internal const int HostsNoticeSeconds = 120;') 'The hosts part: every try logged, the user told, /S closes by itself.'
    # Declined (Windows error 1223): nothing ran; the declined notes for the VPN and the hosts file, logged as before.
    Assert-That ($ra -match 'e\.NativeErrorCode == 1223' -and $ra -match 'return DeclinedNote\(taskPart != null, vpnPart != null, tunnels, hostsPart\);' -and $ra -match 'UninstallLog\("hosts file: try 1 of " \+ HostsTries \+ " - the administrator prompt was declined - still there"\);') 'A declined prompt: nothing removed, the user told what stays.'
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
        [IO.File]::WriteAllText($rf,'')   # 5.28.9 (F): the launcher makes the result file first (NewResultFile)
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

    # 5.28.9 (QA/CEO, F): the administrator step never writes to a result file someone could have prepared in TEMP.
    # The launcher makes each one new (random name, CreateNew, not in a linked folder); the step writes only into an
    # existing, empty, plain file with one name, in a plain folder - else nothing. Run here NOT elevated, on copies.
    $newFn=$L.GetMethod('NewResultFile',$nps)
    $n1=[string]$newFn.Invoke($null,[object[]]@([string]$tmp,'YUMRAM-uninstall-admin')); $n2=[string]$newFn.Invoke($null,[object[]]@([string]$tmp,'YUMRAM-uninstall-admin'))
    Assert-That ($n1 -ne $n2 -and [IO.Path]::GetFileName($n1) -match '^YUMRAM-uninstall-admin-[0-9a-f]{32}\.txt$' -and (Test-Path -LiteralPath $n1) -and (Get-Item -LiteralPath $n1).Length -eq 0) ('Each run gets a new, empty result file with a random name: {0}' -f [IO.Path]::GetFileName($n1))
    $jdir=Join-Path $tmp 'linked-temp'; $jto=Join-Path $tmp 'elsewhere'; New-Item -ItemType Directory -Path $jto | Out-Null
    [void](& cmd.exe /d /c mklink /J "$jdir" "$jto" 2>&1)
    Assert-That ((Test-Path -LiteralPath $jdir) -and ([string]$newFn.Invoke($null,[object[]]@([string]$jdir,'YUMRAM-uninstall-admin'))) -eq '' -and @(Get-ChildItem -LiteralPath $jto).Count -eq 0) 'A TEMP folder that is a link gets no result file.'
    Assert-That ($ra -match 'NewResultFile\(Path\.GetTempPath\(\), AdminResultName\)' -and $ra -match 'NewResultFile\(Path\.GetTempPath\(\), HostsResultName\)' -and $ra -notmatch 'File\.Delete\(' -and $cs -match 'FileMode\.CreateNew') 'The uninstaller uses new result files only (never deletes and reuses a fixed name).'
    $victim=Join-Path $tmp 'victim.txt'
    $tryWrite={ param([string]$Target)
        $ps=[string]$gen.Invoke($null,[object[]]@([string]$f,$Target))
        $p=Start-Process powershell.exe -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-EncodedCommand',([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($ps))) -WindowStyle Hidden -PassThru
        [void]$p.Handle; Assert-That ($p.WaitForExit(60000)) 'The script finished.' }
    [IO.File]::WriteAllBytes($f,$enc.GetBytes($orig))
    # a) a hard link to another file (the victim keeps its exact bytes)
    [IO.File]::WriteAllText($victim,''); $hl=Join-Path $tmp 'hl-result.txt'; New-Item -ItemType HardLink -Path $hl -Value $victim | Out-Null
    & $tryWrite $hl
    Assert-That ((Get-Item -LiteralPath $victim).Length -eq 0) 'A result file that is a hard link to another file is never written.'
    # b) a file that is not empty (not the launcher's new one)
    [IO.File]::WriteAllText($victim,'keep me'); & $tryWrite $victim
    Assert-That ([IO.File]::ReadAllText($victim) -ceq 'keep me') 'A result file that is not empty is never written.'
    # c) a file inside a linked folder
    $inJ=Join-Path $jdir 'r.txt'; [IO.File]::WriteAllText((Join-Path $jto 'r.txt'),''); & $tryWrite $inJ
    Assert-That ((Get-Item -LiteralPath (Join-Path $jto 'r.txt')).Length -eq 0) 'A result file inside a linked folder is never written.'
    # d) missing: nothing is made
    $miss=Join-Path $tmp 'missing.txt'; & $tryWrite $miss
    Assert-That (-not (Test-Path -LiteralPath $miss)) 'A missing result file is never created by the step.'
    # e) the launcher's own new file is written
    $own=[string]$newFn.Invoke($null,[object[]]@([string]$tmp,'YUMRAM-uninstall-hosts')); & $tryWrite $own
    Assert-That ([string]$lastFn.Invoke($null,[object[]]@($own)) -match '\| no block \| exit 0 \|') 'The launcher''s new result file is written.'
    [void](& cmd.exe /d /c rmdir "$jdir" 2>&1)

    # 5.28.9 (F4): the ONE administrator script (YumramLauncher.UninstallAdminScript), run here NOT elevated on copies:
    # the task and VPN parts are stubs, the hosts part is the real one on the copy. Nothing comes from its command line.
    $adminFn=$L.GetMethod('UninstallAdminScript',$nps); $partFn=$L.GetMethod('PartLine',$nps); $logFn=$L.GetMethod('HostsLogLines',$nps); $finalFn=$L.GetMethod('HostsFinalCode',$nps); $declFn=$L.GetMethod('DeclinedNote',$nps)
    Assert-That ($null -ne $adminFn -and $null -ne $partFn -and $null -ne $logFn -and $null -ne $finalFn -and $null -ne $declFn) 'The one administrator step and its result readers exist.'
    $real=[string]$adminFn.Invoke($null,[object[]]@('Write-Output task',[string]$L.GetField('VpnRemovalPart',$nps).GetValue($null),$true,$null,'C:\T\h.txt','C:\T\a.txt'))
    Assert-That ($real -notmatch '\$args|\$input\b|GetCommandLineArgs|PSBoundParameters|\bparam\s*\(' -and $real -match "Join-Path \(\[Environment\]::SystemDirectory\) 'drivers\\etc\\hosts'" -and $real -match 'while\(\$ht -lt 2\)' -and $real -match 'Start-Sleep -Milliseconds 3000' -and $real -match 'exit \$hc') 'The real step: fixed paths only, the hosts part tries twice inside it.'
    Assert-That (('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -EncodedCommand '+[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes(($real+('x'*600))))).Length -lt 30000) 'The step''s command line stays well under the Windows limit.'
    $ar=Join-Path $tmp 'YUMRAM-uninstall-admin.txt'; $vpnMark=Join-Path $tmp 'vpn-ran.txt'
    $vpnStub="[IO.File]::WriteAllText('$vpnMark','ran')"
    # HoldMode: 'none' | 'first' (another program has the hosts copy open until the first try has written its line) | 'all'.
    $runAdmin={ param([string]$Task,[string]$Vpn,[string]$HoldMode)
        foreach($x in $rf,$ar,$vpnMark){ if(Test-Path -LiteralPath $x){ Remove-Item -LiteralPath $x -Force } }
        foreach($x in $rf,$ar){ [IO.File]::WriteAllText($x,'') }   # 5.28.9 (F): made first by the launcher (NewResultFile)
        $ps=[string]$adminFn.Invoke($null,[object[]]@($Task,$Vpn,$true,[string]$f,[string]$rf,[string]$ar)); $hold=$null
        if($HoldMode -ne 'none'){ $hold=New-Object IO.FileStream($f,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read) }
        $sw=[Diagnostics.Stopwatch]::StartNew()
        try{
            $p=Start-Process powershell.exe -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-EncodedCommand',([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($ps))) -WindowStyle Hidden -PassThru
            [void]$p.Handle
            # The result file is read with full sharing, so the script's own writes are never in the way.
            $wrote={ try{ $fs=[IO.File]::Open($rf,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]'ReadWrite,Delete'); try{ (New-Object IO.StreamReader($fs)).ReadToEnd() -match 'exit' }finally{ $fs.Dispose() } }catch{ $false } }
            if($HoldMode -eq 'first'){ while(-not $p.HasExited -and -not (& $wrote)){ Start-Sleep -Milliseconds 100 } }
            elseif($HoldMode -eq 'all'){ [void]$p.WaitForExit(120000) }
        }finally{ if($hold){ $hold.Dispose() } }
        Assert-That ($p.WaitForExit(120000)) 'The administrator script finished.'
        $lines=@(if(Test-Path -LiteralPath $rf){ [IO.File]::ReadAllLines($rf) })
        $still=$enc.GetString([IO.File]::ReadAllBytes($f)).Contains($script:SysHostsStart)
        return [pscustomobject]@{ Code=$p.ExitCode; Secs=$sw.Elapsed.TotalSeconds; Lines=$lines; Still=$still; Vpn=(Test-Path -LiteralPath $vpnMark)
            Task=[string]$partFn.Invoke($null,[object[]]@([string]$ar,'task')); VpnLine=[string]$partFn.Invoke($null,[object[]]@([string]$ar,'vpn')); Hosts=[string]$partFn.Invoke($null,[object[]]@([string]$ar,'hosts'))
            Log=@($logFn.Invoke($null,[object[]]@([string[]]$lines,[int]$finalFn.Invoke($null,[object[]]@([string[]]$lines,$p.ExitCode)),$still))) }
    }
    # a) A failed part does not stop the others: the task part fails, the hosts block and the VPN part still go.
    [IO.File]::WriteAllBytes($f,$enc.GetBytes($copy))
    $x=& $runAdmin "throw 'stub: the task could not be removed'" $vpnStub 'none'
    Assert-That ($x.Code -eq 0 -and -not $x.Still -and $enc.GetString([IO.File]::ReadAllBytes($f)) -ceq $removed -and $x.Vpn) ('Task part failed, the others ran: exit {0}, vpn ran {1}' -f $x.Code,$x.Vpn)
    Assert-That ($x.Task -match '^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d \| task \| exit 1 \| failed \| stub: the task could not be removed$' -and $x.VpnLine -match '\| vpn \| exit 0 \| removed \|$' -and $x.Hosts -match '\| hosts \| exit 0 \| tries 1 \|$') ('Each part reports on its own: {0} / {1} / {2}' -f $x.Task,$x.VpnLine,$x.Hosts)
    Assert-That ($x.Lines.Count -eq 1 -and $x.Log.Count -eq 1 -and $x.Log[0] -match '^hosts file: try 1 of 2 - exit 0 - removed - \d{4}-.* \| removed \| exit 0 \| read tries 1 \| write tries 1 \|$') ('Logged: {0}' -f ($x.Log -join ' // '))
    # b) The hosts file is in use during the first try: the second try, inside the same step, removes the block.
    [IO.File]::WriteAllBytes($f,$enc.GetBytes($copy))
    $x=& $runAdmin 'Write-Output stub' $vpnStub 'first'
    Assert-That ($x.Code -eq 0 -and -not $x.Still -and $enc.GetString([IO.File]::ReadAllBytes($f)) -ceq $removed -and $x.Lines.Count -eq 2 -and $x.Lines[0] -match '\| failed \| exit 1 \| read tries 1 \| write tries 20 \| \S' -and $x.Lines[1] -match '\| removed \| exit 0 \|' -and $x.Hosts -match '\| hosts \| exit 0 \| tries 2 \|' -and $x.Task -match '\| task \| exit 0 \| removed \|' -and $x.Vpn) ('In use during try 1: removed by try 2 in the same step: {0}' -f ($x.Lines -join ' // '))
    Assert-That ($x.Log.Count -eq 2 -and $x.Log[0] -match '^hosts file: try 1 of 2 - exit 1 - still there - .*\| failed \| exit 1 \|' -and $x.Log[1] -match '^hosts file: try 2 of 2 - exit 0 - removed - .*\| removed \| exit 0 \|') ('Both tries logged: {0}' -f ($x.Log -join ' // '))
    # c) In use the whole time: both tries fail (3 s apart), the copy is unchanged, the VPN part still runs, exit 1.
    [IO.File]::WriteAllBytes($f,$enc.GetBytes($copy))
    $x=& $runAdmin 'Write-Output stub' $vpnStub 'all'
    Assert-That ($x.Code -eq 1 -and $x.Still -and $enc.GetString([IO.File]::ReadAllBytes($f)) -ceq $copy -and $x.Lines.Count -eq 2 -and @($x.Lines | Where-Object { $_ -match '\| failed \| exit 1 \| read tries 1 \| write tries 20 \|' }).Count -eq 2 -and $x.Hosts -match '\| hosts \| exit 1 \| tries 2 \|' -and $x.Vpn -and $x.VpnLine -match '\| vpn \| exit 0 \|' -and $x.Secs -ge 3) ('In use the whole time: two tries, then the others still ran: exit {0}, {1:N1} s, {2}' -f $x.Code,$x.Secs,($x.Lines -join ' // '))
    Assert-That ($x.Log.Count -eq 2 -and $x.Log[1] -match '^hosts file: try 2 of 2 - exit 1 - still there - ' -and [string]$noteFn.Invoke($null,[object[]]@([int]$finalFn.Invoke($null,[object[]]@([string[]]$x.Lines,-1)),$true)) -match 'another program was probably using it') 'Still there after both tries: the final message says so (timed-out step: the last line''s exit code).'
    # d) A part that is not needed is not in the script; no hosts part = exit 0.
    $only=[string]$adminFn.Invoke($null,[object[]]@($null,$null,$false,$null,$null,$null))
    Assert-That ($only -notmatch "Note 'task'" -and $only -notmatch "Note 'vpn'" -and $only -notmatch 'Invoke-YumHostsRemoval' -and $only -match 'exit \$hc') 'Only the parts that are needed run.'
    # e) Declined: nothing ran - the VPN and hosts notes of before (and the task's).
    $dn=[string]$declFn.Invoke($null,[object[]]@($true,$true,$true,$true)); $dl=[string]$declFn.Invoke($null,[object[]]@($false,$true,$false,$false))
    Assert-That ($dn -match 'VPN tunnels were not removed because the administrator prompt was declined' -and $dn -match 'ad and tracker blocking stays in the hosts file because the administrator prompt was declined\. To remove it, open' -and $dn -match '"Start without asking" task stays because the administrator prompt was declined' -and $dl -match 'A few YUMRAM files stay in C:\\ProgramData\\YUMRAM because the administrator prompt was declined' -and $dl -notmatch 'hosts' -and [string]$declFn.Invoke($null,[object[]]@($false,$false,$false,$false)) -eq '') 'A declined prompt: each part that was needed is named.'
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
