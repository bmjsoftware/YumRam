#requires -Version 5.1
# YUMRAM QA (28 Dec 2026, CEO D-239 point 1 b and D-241 point 4): does the protection run when YUMRAM has NO administrator
# rights? Until today every test run of ours was on machines where every program has them.
# The published version -Tag (fetched inside this run and checked against the release's own SHA-256) is installed and
# started BY A SECOND ACCOUNT WITHOUT ADMINISTRATOR RIGHTS, made for this run (random password, kept in memory only,
# never printed) and removed at its end. YUMRAM's setting is "Never" (it asks Windows for nothing).
#   R0  the account's programs really have no administrator rights
#   R1  the ransomware guard's and the real-time file check's own lines are in YUMRAM's log
#   R2  the Security page after "Check again": the small text's last words
#   R3  the guard's hidden files are in THIS account's folders (counts only)
#   R4  a Quick scan runs to its end
#   R5  what the screen and the log say about administrator rights (so that "does less" is read, not guessed)
# LIMITS, said in the result: Windows Server or Windows 11 Enterprise of a test machine, not a home PC; a fresh account.
# GitHub's machines only. The log lines it prints are cut to 300 characters and the profile folder's name is taken out.
param(
    [Parameter(Mandatory=$true)][string]$Out,
    [string]$Tag='v5.29.2',
    [string]$Label=''
)
$ErrorActionPreference='Stop'; Set-StrictMode -Version 2
if([string]$env:GITHUB_ACTIONS -ne 'true'){ throw 'This runs only on a GitHub Actions machine, never on a PC (it makes an account, installs, starts and ends YUMRAM).' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$script:OutFile=Join-Path $Out 'no-admin-row.txt'; $script:Bad=0; $script:NotRun=0
function Say([string]$t){ $l=('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'),$t); Write-Host $l; Add-Content -LiteralPath $script:OutFile -Value $l }
function Note([string]$Title,[string]$Text){ Write-Host ('::notice title=QA no-admin row {0} {1}::{2}' -f $Label,$Title,($Text -replace '[\r\n]+',' ')) }
function Invoke-Native([scriptblock]$Call){ $e=$ErrorActionPreference; $ErrorActionPreference='Continue'; try{ return @(& $Call 2>&1 | ForEach-Object { [string]$_ }) }finally{ $ErrorActionPreference=$e } }
function Clean([string]$t){ $t=($t -replace '(?i)[a-z]:\\Users\\[^\\\s";]+','<profile>') -replace '\S+@\S+','[address]'; if($t.Length -gt 300){ $t=$t.Substring(0,300) }; return $t }
function Wide([string]$t){ $t=((($t -replace '\s+',' ') -replace '(?i)[a-z]:\\Users\\[^\\\s";]+','<profile>') -replace '\S+@\S+','[address]').Trim(); if($t.Length -gt 500){ $t=$t.Substring(0,500)+' (cut)' }; return $t }
function Row([string]$Step,[bool]$Ok,[string]$Text){ if(-not $Ok){ $script:Bad++ }; $l=('{0}: {1}' -f $(if($Ok){'PASS'}else{'FAIL'}),$Text); Say ('ROW {0}: {1}' -f $Step,$l); Note $Step $l }
function Skip([string]$Step,[string]$Text){ $script:NotRun++; Say ('ROW {0}: NOT RUN: {1}' -f $Step,$Text); Note $Step ('NOT RUN: '+$Text) }
function Info([string]$Step,[string]$Text){ Say ('ROW {0}: {1}' -f $Step,$Text); Note $Step $Text }
function Read-Shared([string]$Path){
    try{ $fs=New-Object IO.FileStream($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]'ReadWrite, Delete')); try{ $sr=New-Object IO.StreamReader($fs,[Text.Encoding]::UTF8,$true); return $sr.ReadToEnd() }finally{ $fs.Dispose() } }catch{ return $null }
}
function Get-LogSince([string]$LogFile,[datetime]$Since){
    $t=Read-Shared $LogFile; if($null -eq $t){ return @() }
    return @($t -split "`r?`n" | Where-Object { $_ -match '^\[(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)' -and [datetime]$Matches[1] -ge $Since.AddSeconds(-3) })
}
function Get-YumProcs([string]$Dir){
    return @(Get-CimInstance Win32_Process | Where-Object { ([string]$_.Name -in 'powershell.exe','YUMRAM.exe') -and ([string]$_.CommandLine -like "*$Dir*" -or [string]$_.ExecutablePath -like "$Dir*") })
}
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
function Get-YumWin([int[]]$Pids){
    try{
        foreach($w in [Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Children,[Windows.Automation.Condition]::TrueCondition)){
            try{ if(($Pids -contains [int]$w.Current.ProcessId) -and [string]$w.Current.Name -match 'YUMRAM'){ return $w } }catch{}
        }
    }catch{}
    return $null
}
function Find-Id($Win,[string]$Id){ try{ return $Win.FindFirst([Windows.Automation.TreeScope]::Descendants,(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::AutomationIdProperty,$Id))) }catch{ return $null } }
function Press-Id($Win,[string]$Id){
    if($null -eq $Win){ return 'no window' }
    $b=Find-Id $Win $Id; if($null -eq $b){ return ('no button named '+$Id) }
    try{ ([Windows.Automation.InvokePattern]$b.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern)).Invoke(); return 'pressed' }catch{ return ('press failed: '+(Clean ([string]$_.Exception.Message))) }
}
function Get-Text($Win,[string]$Id){ if($null -eq $Win){ return '' }; $e=Find-Id $Win $Id; if($null -eq $e){ return '' }; try{ return [string]$e.Current.Name }catch{ return '' } }
function Last-Words([string]$t){ $d=[string][char]0x2022; $k=$t.LastIndexOf($d); if($k -lt 0){ return '' }; return $t.Substring($k+1).Trim() }
function Admin-Texts($Win){
    $seen=New-Object Collections.Generic.List[string]
    if($null -eq $Win){ return @() }
    try{ foreach($e in $Win.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)){ try{ $n=Wide ([string]$e.Current.Name); if($n -match '(?i)administrator' -and -not $seen.Contains($n)){ $seen.Add($n) } }catch{} } }catch{}
    return @($seen)
}

function Dump-Texts($Win,[string]$Tag,[int]$Max=90){
    if($null -eq $Win){ Say ($Tag+': no window'); return }
    $seen=New-Object Collections.Generic.List[string]
    try{ foreach($e in $Win.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)){ try{ $n=Wide ([string]$e.Current.Name); if($n.Length -gt 2 -and -not $seen.Contains($n)){ $seen.Add($n) } }catch{} } }catch{}
    $k=0; foreach($x in $seen){ $k++; if($k -gt $Max){ Say ('{0}: ({1} more texts not printed)' -f $Tag,($seen.Count-$Max)); break }; if($x.Length -gt 220){ $x=$x.Substring(0,220)+' (cut)' }; Say ('{0} {1}: "{2}"' -f $Tag,$k,$x) }
}

# ---- the published setup
$v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"
$o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ('release {0}: {1}' -f $Tag,($o -join ' ')) }
$rel=($o -join "`n") | ConvertFrom-Json; $want=''; foreach($a in @($rel.assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $want=$Matches[1] } }
if(-not $want){ throw "$Tag has no published SHA-256 for $n" }
$d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ('download: '+($o -join ' ')) }
$h=(Get-FileHash -LiteralPath (Join-Path $d $n) -Algorithm SHA256).Hash.ToLowerInvariant()
if($h -ne $want){ throw "downloaded $n ($h) is not the published file ($want)" }
$os=(Get-CimInstance Win32_OperatingSystem)
Say ('Machine: {0} build {1}; {2}; setup SHA-256 {3}, published (equals the release digest)' -f $os.Caption,$os.BuildNumber,$v,$h)

# ---- the second account, without administrator rights
$who='qanoadmin'; $work='C:\QaNoAdmin'; $made=$false; $pids=@(); $dir=''
try{
    $b=New-Object byte[] 18; $rng=[Security.Cryptography.RandomNumberGenerator]::Create(); $rng.GetBytes($b); $rng.Dispose()
    $sec=ConvertTo-SecureString -String ([Convert]::ToBase64String($b)+'aZ9!') -AsPlainText -Force; $b=$null
    [void](New-LocalUser -Name $who -Password $sec -PasswordNeverExpires -AccountNeverExpires -Description 'QA test account, removed at the end of the run'); $made=$true
    Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $who
    $cred=New-Object Management.Automation.PSCredential((".\"+$who),$sec)
    $inAdmins=[bool](@(Get-LocalGroupMember -SID 'S-1-5-32-544' -ErrorAction SilentlyContinue | Where-Object { [string]$_.Name -match ('\\'+$who+'$') }).Count)
    New-Item -ItemType Directory -Path (Join-Path $work 'out') -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $d $n) -Destination (Join-Path $work 'setup.exe') -Force
    $o=Invoke-Native { icacls (Join-Path $work 'out') /grant ($who+':(OI)(CI)M') }
    # R0: what a program of this account has
    $p=Start-Process -FilePath "$env:SystemRoot\System32\cmd.exe" -ArgumentList '/c','echo %LOCALAPPDATA%> C:\QaNoAdmin\out\la.txt & echo %USERPROFILE%> C:\QaNoAdmin\out\up.txt & whoami /groups /fo csv /nh > C:\QaNoAdmin\out\groups.txt' -Credential $cred -LoadUserProfile -WorkingDirectory $work -PassThru -Wait
    $la=''; $up=''; $groups=''
    try{ $la=([string](Get-Content -LiteralPath (Join-Path $work 'out\la.txt') -Raw)).Trim() }catch{}
    try{ $up=([string](Get-Content -LiteralPath (Join-Path $work 'out\up.txt') -Raw)).Trim() }catch{}
    try{ $groups=[string](Get-Content -LiteralPath (Join-Path $work 'out\groups.txt') -Raw) }catch{}
    $adminOn=[bool]($groups -split "`r?`n" | Where-Object { $_ -match 'S-1-5-32-544' -and $_ -notmatch '(?i)deny' })
    $level=$(if($groups -match 'S-1-16-12288'){'High'}elseif($groups -match 'S-1-16-8192'){'Medium'}elseif($groups -match 'S-1-16-16384'){'System'}else{'not read'})
    $r0=(-not $inAdmins) -and (-not $adminOn) -and ($level -eq 'Medium') -and ($la -match '^[A-Za-z]:\\') -and ($la -like ("*\"+$who+"\*"))
    Row 'R0' $r0 ('the test account is a member of Administrators: {0}; a program of it has the Administrators group switched on: {1}; its level: {2}; its own folders were read: {3}' -f $inAdmins,$adminOn,$level,($la -match '^[A-Za-z]:\\'))
    if(-not $r0){ throw 'the account is not what the row needs; nothing more is run' }

    # ---- the setup, run by that account into its own default place
    $dir=Join-Path $la 'Programs\YUMRAM'
    $p=Start-Process -FilePath (Join-Path $work 'setup.exe') -ArgumentList '/S','/NoLaunch',"/D=$dir" -Credential $cred -LoadUserProfile -WorkingDirectory $work -PassThru
    $null=$p.Handle
    if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
    $exe=Join-Path $dir 'YUMRAM.exe'
    if(-not (Test-Path -LiteralPath $exe)){ throw ('setup by the account without administrator rights left no YUMRAM.exe (exit {0})' -f $p.ExitCode) }
    Say ('Setup run by the account without administrator rights: exit {0}; YUMRAM.exe is in its own Programs folder: True' -f $p.ExitCode)
    $cfg=[ordered]@{ElevationMode='Never';UpdateCheckEnabled=$false;CommunityShareAsked=$true;CommunityShareResults=$false;StartMonitoringAutomatically=$false;CloseToBackground=$false}
    [IO.File]::WriteAllText((Join-Path $dir 'config.json'),($cfg | ConvertTo-Json),(New-Object Text.UTF8Encoding $false))
    $logf=Join-Path $dir 'YUMRAM.log'

    # ---- the start
    $t0=Get-Date
    [void](Start-Process -FilePath $exe -Credential $cred -LoadUserProfile -WorkingDirectory $dir -PassThru)
    Start-Sleep 180
    $procs=@(Get-YumProcs $dir); $pids=@($procs | ForEach-Object { [int]$_.ProcessId })
    $own=@(foreach($q in $procs){ try{ [string](Invoke-CimMethod -InputObject $q -MethodName GetOwner).User }catch{ '?' } })
    $allHis=($own.Count -gt 0) -and (@($own | Where-Object { $_ -ne $who }).Count -eq 0)
    Say ('180 s after the start: YUMRAM processes {0}; all of them belong to the account without administrator rights: {1}' -f $pids.Count,$allHis)
    $log=@(Get-LogSince $logf $t0)
    Say ('YUMRAM log lines of this start: {0}' -f $log.Count)
    foreach($x in @($log | Where-Object { $_ -match '(?i)administrator|elevat' } | Select-Object -First 8)){ Say ('LOG about rights: '+(Clean $x)) }

    # R1
    $g=@($log | Where-Object { $_ -match 'Ransomware guard on' } | Select-Object -First 1); $rt=@($log | Where-Object { $_ -match 'Real-time file check on' } | Select-Object -First 1)
    foreach($x in @($log | Where-Object { $_ -match '(?i)ransomware guard|real-time' } | Select-Object -First 8)){ Say ('LOG protection: '+(Clean $x)) }
    Row 'R1' (($g.Count -eq 1) -and ($rt.Count -eq 1) -and $allHis) ('YUMRAM runs as the account without administrator rights: {0}; the ransomware guard''s own line is in the log: {1}; the real-time file check''s own line is in the log: {2}' -f $allHis,($g.Count -eq 1),($rt.Count -eq 1))

    # R2
    $win=Get-YumWin $pids
    if($null -eq $win){ Skip 'R2' 'the test did not find the window of the other account''s YUMRAM, so the page was not read'; Skip 'R4' 'no window, so the Quick scan was not started'; Skip 'R5' 'no window' }
    else {
        $p1=Press-Id $win 'Security'; Start-Sleep 6; $before=Last-Words (Get-Text (Get-YumWin $pids) 'ClamStatus')
        $p2=Press-Id (Get-YumWin $pids) 'Reload'; Start-Sleep 5
        $win=Get-YumWin $pids; $txt=Get-Text $win 'ClamStatus'; $last=Last-Words $txt
        Say ('PAGE: Security button {0}; before "Check again" the last words were "{1}"; "Check again" {2}; the small text now: "{3}"' -f $p1,$before,$p2,(Wide $txt))
        Say ('PAGE: headline "{0}"; under it "{1}"; virus scan "{2}"' -f (Wide (Get-Text $win 'SumState')),(Wide (Get-Text $win 'SumFix')),(Wide (Get-Text $win 'SumClamRun')))
        Row 'R2' ($last -match '^ransomware guard on \(.+\)$') ('the Security page after "Check again": the last words are "{0}"' -f $last)
        $adm1=@(Admin-Texts $win)

        # R4: a Quick scan to its end
        $p4=Press-Id $win 'ClamQuick'; $sw=[Diagnostics.Stopwatch]::StartNew(); $firstProg=''; $lastProg=''; $back=$false
        while($sw.Elapsed.TotalMinutes -lt 20){
            Start-Sleep 2; $t=Get-Text (Get-YumWin $pids) 'ClamStatus'
            if($t -and $t -notmatch '^YUMRAM virus scanner'){ if(-not $firstProg){ $firstProg=$t }; $lastProg=$t }
            elseif($t -and $firstProg){ $back=$true; break }
            elseif($t -and $sw.Elapsed.TotalSeconds -gt 60 -and -not $firstProg){ break }
        }
        $secs=[int]$sw.Elapsed.TotalSeconds; $win=Get-YumWin $pids; $txt2=Get-Text $win 'ClamStatus'
        Say ('SCAN: "Quick scan" {0}; first progress text "{1}"; last progress text "{2}"; the usual text was back: {3} after {4} s' -f $p4,(Wide $firstProg),(Wide $lastProg),$back,$secs)
        Say ('SCAN: the small text now: "{0}"; headline "{1}"' -f (Wide $txt2),(Wide (Get-Text $win 'SumState')))
        $slog=@(Get-LogSince $logf $t0 | Where-Object { $_ -match '(?i)scan' } | Select-Object -Last 12)
        foreach($x in $slog){ Say ('LOG scan: '+(Clean $x)) }
        Row 'R4' ([bool]$firstProg -and $back -and ((Last-Words $txt2) -match '^ransomware guard on \(.+\)$')) ('a Quick scan without administrator rights: progress seen: {0}; ended and the usual text back: {1} after {2} s; the virus scan line then reads "{3}"; the last words then "{4}"' -f [bool]$firstProg,$back,$secs,(Wide (Get-Text $win 'SumClamRun')),(Last-Words $txt2))

        # what the page shows about the scan's result (every text of the window, so that a find is named, not guessed)
        Dump-Texts (Get-YumWin $pids) 'AFTER SCAN'
        $found=''; if($txt2 -match 'Last scan[^.]*?:\s*([\d,]+) files, ([\d,]+) found'){ $found=$Matches[2] }
        Info 'R4b' ('the page after the scan says: files {0}; found {1}' -f $(if($txt2 -match 'Last scan[^.]*?:\s*([\d,]+) files'){ $Matches[1] }else{ 'not read' }),$(if($found -ne ''){ $found }else{ 'not read' }))

        # R5: what the screen says about administrator rights
        $adm=New-Object Collections.Generic.List[string]; foreach($x in $adm1){ if(-not $adm.Contains($x)){ $adm.Add($x) } }; foreach($x in @(Admin-Texts $win)){ if(-not $adm.Contains($x)){ $adm.Add($x) } }
        [void](Press-Id $win 'NavOverview'); Start-Sleep 4; foreach($x in @(Admin-Texts (Get-YumWin $pids))){ if(-not $adm.Contains($x)){ $adm.Add($x) } }
        $k=0; foreach($x in $adm){ $k++; Say ('SCREEN text {0} that names administrator rights: "{1}"' -f $k,$x) }
        Info 'R5' ('texts on the Security and Overview pages that name administrator rights: {0}{1}' -f $adm.Count,$(if($adm.Count){': '+((@($adm | Select-Object -First 4) | ForEach-Object { '"'+$_+'"' }) -join ' | ')}else{''}))
    }

    # R3: the guard's hidden files in this account's folders (counts only)
    $cnt=@{}
    foreach($f in 'Documents','Desktop','Pictures'){
        $pth=Join-Path $up $f; $c=-1
        try{ if(Test-Path -LiteralPath $pth){ $c=@(Get-ChildItem -LiteralPath $pth -Force -File -ErrorAction Stop | Where-Object { ($_.Attributes -band [IO.FileAttributes]::Hidden) -and $_.Name -ne "desktop.ini" }).Count } }catch{ $c=-2 }
        $cnt[$f]=$c
    }
    $mine=0; try{ foreach($f in 'Documents','Desktop','Pictures'){ $pth=Join-Path $env:USERPROFILE $f; if(Test-Path -LiteralPath $pth){ $mine+=@(Get-ChildItem -LiteralPath $pth -Force -File -ErrorAction Stop | Where-Object { ($_.Attributes -band [IO.FileAttributes]::Hidden) -and $_.Name -ne "desktop.ini" }).Count } } }catch{}
    Row 'R3' (($cnt['Documents'] -gt 0) -and ($cnt['Desktop'] -gt 0) -and ($cnt['Pictures'] -gt 0)) ('hidden files (desktop.ini left out) in the account''s own folders: Documents {0}, Desktop {1}, Pictures {2} (-1 = no such folder, -2 = not readable); in the test''s own account''s folders: {3}' -f $cnt['Documents'],$cnt['Desktop'],$cnt['Pictures'],$mine)

    # closing it the way the window's X does
    $main=@(); if($pids.Count){ $main=@(Get-Process -Id $pids -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero }) }
    foreach($x in $main){ try{ [void]$x.CloseMainWindow() }catch{} }
    $sw=[Diagnostics.Stopwatch]::StartNew(); $left=$pids.Count
    while($sw.Elapsed.TotalSeconds -lt 30 -and $left -gt 0){ Start-Sleep 1; $left=@(Get-Process -Id $pids -ErrorAction SilentlyContinue).Count }
    Say ('Asked to close: YUMRAM processes left after {0:N0} s: {1}' -f $sw.Elapsed.TotalSeconds,$left)
}
catch{ $script:Bad++; Say ('TEST ERROR: '+(Clean ([string]$_.Exception.Message))); Note 'ERROR' (Clean ([string]$_.Exception.Message)) }
finally{
    if($dir){ foreach($q in @(Get-YumProcs $dir)){ try{ Stop-Process -Id $q.ProcessId -Force -ErrorAction SilentlyContinue }catch{} } }
    Start-Sleep 3
    if($made){ try{ Remove-LocalUser -Name $who -ErrorAction Stop; Say 'The test account was removed.' }catch{ Say ('The test account could not be removed: '+(Clean ([string]$_.Exception.Message))) } }
}
$end=('rows failed: {0}; rows not run: {1}; {2}; {3} build {4}; LIMITS: a test machine, not a home PC; a fresh second account; YUMRAM set to "Never"' -f $script:Bad,$script:NotRun,$v,$os.Caption,$os.BuildNumber)
Say ('END: '+$end); Note 'END' $end
if($script:Bad -gt 0){ exit 1 }; exit 0
