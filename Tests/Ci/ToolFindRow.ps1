#requires -Version 5.1
# YUMRAM QA (28 Dec 2026, CEO D-251 and D-253): what a virus scan does with an ordinary tool, on the published version.
# The published setup and a threat database (-ListArm: 'public' = the one people have; 'new' = the unpublished one of
# another run, -ListRun) are used by a second account without administrator rights, made for this run (random password,
# kept in memory only, never printed) and removed at its end.
# -ListArm live = the list people have now, after the one with the tool's rule was replaced: the tool must be no find any more.
# -OldSha = the replaced one; if that is still the public one, nothing is run.
#   T0  the account has no administrator rights
#   T1  the published program takes the database with its own update function and checks
#   T2  a Quick scan: is a copy of this machine's own nssm.exe a find? is a harmless file that one rule of both databases looks for a find?
#   T3  "Move to quarantine" for the copy; T4 where the way back is shown; T5 "Put it back": the same file is there again
# The harmless files are made here only. Defender stays on, no exclusion, samples are never sent (read back first).
# LIMITS, said in the result: a test machine, not a home PC; a fresh account. GitHub's machines only.
param(
    [Parameter(Mandatory=$true)][string]$Out,
    [string]$Tag='v5.29.2',
    [ValidateSet('public','new','live')][string]$ListArm='public',
    [string]$ListRun='',
    [string]$OldSha='',
    [string]$Label=''
)
$ErrorActionPreference='Stop'; Set-StrictMode -Version 2
if([string]$env:GITHUB_ACTIONS -ne 'true'){ throw 'This runs only on a GitHub Actions machine, never on a PC (it makes an account, installs, starts and ends YUMRAM).' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$script:OutFile=Join-Path $Out 'tool-find-row.txt'; $script:Bad=0; $script:NotRun=0
function Say([string]$t){ $l=('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'),$t); Write-Host $l; Add-Content -LiteralPath $script:OutFile -Value $l }
function Note([string]$Title,[string]$Text){ Write-Host ('::notice title=QA tool find row {0} {1}::{2}' -f $Label,$Title,($Text -replace '[\r\n]+',' ')) }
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
function All-Elements($Win){ if($null -eq $Win){ return @() }; try{ return @($Win.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)) }catch{ return @() } }
function Get-Cards($Win){
    # The cards of the page in their order: name, text, buttons. A card starts at one of these names.
    $cards=New-Object Collections.Generic.List[object]; $cur=$null
    foreach($e in (All-Elements $Win)){
        try{
            $n=[string]$e.Current.Name; $isButton=($e.Current.ControlType -eq [Windows.Automation.ControlType]::Button)
            if(-not $isButton -and $n -match '^(YUMRAM found: |Suspicious file: |In quarantine: |Guard: |Malware code running inside |\d+ other checks are fine)'){
                $cur=[pscustomobject]@{Name=$n;Text='';Buttons=@{}}; $cards.Add($cur); continue
            }
            if($null -eq $cur){ continue }
            if($isButton){ if($n -and -not $cur.Buttons.ContainsKey($n)){ $cur.Buttons[$n]=$e } } elseif($n.Length -gt 2){ $cur.Text=($cur.Text+' '+$n).Trim() }
        }catch{}
    }
    return @($cards.ToArray())
}
function Say-Cards([string]$Tag2,$Cards){ $k=0; foreach($c in @($Cards)){ $k++; if($k -gt 12){ break }; Say ('{0} card {1}: "{2}" | {3} | buttons: {4}' -f $Tag2,$k,(Wide $c.Name),(Wide $c.Text),((@($c.Buttons.Keys) | Sort-Object) -join ', ')) } }
function Press-El($El){ try{ ([Windows.Automation.InvokePattern]$El.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern)).Invoke(); return 'pressed' }catch{ return ('press failed: '+(Clean ([string]$_.Exception.Message))) } }
function Get-MainWin([int[]]$Pids){
    # the program's main window: the one that has the Security button (a question window doesn't)
    try{ foreach($w in [Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Children,[Windows.Automation.Condition]::TrueCondition)){ try{ if(($Pids -contains [int]$w.Current.ProcessId) -and [string]$w.Current.Name -match 'YUMRAM' -and $null -ne (Find-Id $w 'Security')){ return $w } }catch{} } }catch{}
    return $null
}
function Find-Question([int[]]$Pids,[string]$Title){
    try{ foreach($w in [Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Children,[Windows.Automation.Condition]::TrueCondition)){
        try{ if($Pids -notcontains [int]$w.Current.ProcessId){ continue }; if([string]$w.Current.Name -eq $Title){ return $w }
            $i=$w.FindFirst([Windows.Automation.TreeScope]::Children,(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::NameProperty,$Title))); if($null -ne $i){ return $i } }catch{}
    } }catch{}
    return $null
}
function Get-Sha([string]$f){ try{ return (Get-FileHash -LiteralPath $f -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant() }catch{ return '' } }
function Defender-Names{ try{ return @(Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-Windows Defender/Operational';Id=1116;StartTime=$script:T0} -ErrorAction Stop | ForEach-Object { $x=[xml]$_.ToXml(); $th='';$pa=''; foreach($q in $x.Event.EventData.Data){ if($q.Name -eq 'Threat Name'){ $th=[string]$q.InnerText }; if($q.Name -eq 'Path'){ $pa=[string]$q.InnerText } }; ('{0} on {1}' -f $th,(($pa -split '[\\/]')[-1])) } | Select-Object -Unique) }catch{ return @() } }

$script:T0=Get-Date
# ---- Defender: samples are never sent (D-148); without that nothing runs
Set-MpPreference -SubmitSamplesConsent NeverSend -ErrorAction Stop; Start-Sleep 3
$consent=[string][int](Get-MpPreference -ErrorAction Stop).SubmitSamplesConsent
Say ('Defender on this machine: sample sending reads "{0}" (2 = never send)' -f $consent)
if($consent -ne '2'){ throw 'sample sending is not off; nothing is run' }
Note 'Defender' 'samples not sent; not equal to a home PC with Windows'' defaults'
try{ $m=Get-MpComputerStatus; Say ('Defender: definitions {0}; real-time {1}; exclusions {2}' -f $m.AntivirusSignatureVersion,$m.RealTimeProtectionEnabled,@((Get-MpPreference).ExclusionPath | Where-Object { $_ }).Count) }catch{ Say 'Defender: status not readable' }

# ---- the published setup
$v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"
$o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ('release {0}: {1}' -f $Tag,($o -join ' ')) }
$rel=($o -join "`n") | ConvertFrom-Json; $want=''; foreach($a in @($rel.assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $want=$Matches[1] } }
if(-not $want){ throw "$Tag has no published SHA-256 for $n" }
$d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ('download: '+($o -join ' ')) }
$h=Get-Sha (Join-Path $d $n); if($h -ne $want){ throw "downloaded $n ($h) is not the published file ($want)" }
$os=(Get-CimInstance Win32_OperatingSystem)
Say ('Machine: {0} build {1}; {2}; setup SHA-256 {3}, published (equals the release digest)' -f $os.Caption,$os.BuildNumber,$v,$h)

$who='qanoadmin'; $work='C:\QaNoAdmin'; $made=$false; $pids=@(); $dir=''; $server=$null
try{
    # ---- the threat database of this arm
    $list=Join-Path $work 'list'; New-Item -ItemType Directory -Path $list,(Join-Path $work 'out') -Force | Out-Null
    if($ListArm -in 'public','live'){ $o=Invoke-Native { gh release download threat-db --repo bmjsoftware/YumRam --dir $list --clobber } }
    else { $o=Invoke-Native { gh run download $ListRun --repo bmjsoftware/YumRam --name new-list --dir $list } }
    if($LASTEXITCODE){ throw ('the threat database was not fetched: '+(Clean ($o -join ' '))) }
    $zipSha=Get-Sha (Join-Path $list 'yumram-threat-db.zip')
    Say ('Threat database of this arm: {0}{1}; files {2}; zip SHA-256 {3}; its signature file is there: {4}' -f $ListArm,$(if($ListArm -eq 'new'){' (run '+$ListRun+')'}else{''}),@(Get-ChildItem -LiteralPath $list -File).Count,$zipSha,(Test-Path -LiteralPath (Join-Path $list 'yumram-threat-db.sig')))
    if(-not $zipSha){ throw 'there is no database file' }
    if($ListArm -eq 'live' -and $OldSha -and $zipSha -eq $OldSha){ throw 'the public list is still the old one; nothing is run' }

    # ---- the second account, without administrator rights
    $b=New-Object byte[] 18; $rng=[Security.Cryptography.RandomNumberGenerator]::Create(); $rng.GetBytes($b); $rng.Dispose()
    $sec=ConvertTo-SecureString -String ([Convert]::ToBase64String($b)+'aZ9!') -AsPlainText -Force; $b=$null
    [void](New-LocalUser -Name $who -Password $sec -PasswordNeverExpires -AccountNeverExpires -Description 'QA test account, removed at the end of the run'); $made=$true
    Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $who
    $cred=New-Object Management.Automation.PSCredential((".\"+$who),$sec)
    Copy-Item -LiteralPath (Join-Path $d $n) -Destination (Join-Path $work 'setup.exe') -Force
    $o=Invoke-Native { icacls (Join-Path $work 'out') /grant ($who+':(OI)(CI)M') }
    $p=Start-Process -FilePath "$env:SystemRoot\System32\cmd.exe" -ArgumentList '/c','echo %LOCALAPPDATA%> C:\QaNoAdmin\out\la.txt & echo %USERPROFILE%> C:\QaNoAdmin\out\up.txt & whoami /groups /fo csv /nh > C:\QaNoAdmin\out\groups.txt' -Credential $cred -LoadUserProfile -WorkingDirectory $work -PassThru -Wait
    $la=([string](Get-Content -LiteralPath (Join-Path $work 'out\la.txt') -Raw)).Trim(); $up=([string](Get-Content -LiteralPath (Join-Path $work 'out\up.txt') -Raw)).Trim(); $groups=[string](Get-Content -LiteralPath (Join-Path $work 'out\groups.txt') -Raw)
    $adminOn=[bool]($groups -split "`r?`n" | Where-Object { $_ -match 'S-1-5-32-544' -and $_ -notmatch '(?i)deny' })
    $t0ok=(-not $adminOn) -and ($groups -match 'S-1-16-8192') -and ($la -like ("*\"+$who+"\*"))
    Row 'T0' $t0ok ('a program of the test account has administrator rights: {0}' -f $adminOn)
    if(-not $t0ok){ throw 'the account is not what the row needs; nothing more is run' }

    # ---- the setup, run by that account
    $dir=Join-Path $la 'Programs\YUMRAM'
    $p=Start-Process -FilePath (Join-Path $work 'setup.exe') -ArgumentList '/S','/NoLaunch',"/D=$dir" -Credential $cred -LoadUserProfile -WorkingDirectory $work -PassThru; $null=$p.Handle
    if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
    $exe=Join-Path $dir 'YUMRAM.exe'; if(-not (Test-Path -LiteralPath $exe)){ throw ('setup left no YUMRAM.exe (exit {0})' -f $p.ExitCode) }
    $cfg=[ordered]@{ElevationMode='Never';UpdateCheckEnabled=$false;CommunityShareAsked=$true;CommunityShareResults=$false;StartMonitoringAutomatically=$false;CloseToBackground=$false}
    [IO.File]::WriteAllText((Join-Path $dir 'config.json'),($cfg | ConvertTo-Json),(New-Object Text.UTF8Encoding $false))

    # ---- T1: the program's own update function takes the database; it comes from this machine itself
    $serve=@'
param([string]$List,[int]$Port)
$l=New-Object Net.HttpListener; $l.Prefixes.Add("http://localhost:$Port/"); $l.Start()
while($true){
    $c=$l.GetContext(); $name=[IO.Path]::GetFileName($c.Request.Url.AbsolutePath); $f=Join-Path $List $name
    try{
        if($name -eq 'list.json'){
            $assets=@(Get-ChildItem -LiteralPath $List -File | ForEach-Object { [ordered]@{name=$_.Name;size=$_.Length;digest=('sha256:'+(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant());browser_download_url="http://localhost:$Port/$($_.Name)"} })
            $b=[Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject @{assets=$assets} -Depth 4)); $c.Response.ContentType='application/json'
        }elseif([IO.File]::Exists($f)){ $b=[IO.File]::ReadAllBytes($f) }else{ $c.Response.StatusCode=404; $b=[byte[]]@() }
        $c.Response.ContentLength64=$b.Length; $c.Response.OutputStream.Write($b,0,$b.Length)
    }catch{}finally{ try{ $c.Response.Close() }catch{} }
}
'@
    $load=@'
param([string]$Dir,[string]$Api,[string]$File)
$ErrorActionPreference='Stop'
$r=[ordered]@{Success=$false;Message='';Version='';Sha='';Error=''}
try{
    . (Join-Path $Dir 'App\Bootstrap.ps1'); Initialize-YumConfig
    $script:YumThreatDbApi=$Api
    $u=Update-YumThreatDb; $i=Get-YumThreatDbInfo; $s=Get-YumClamAvState
    $r.Success=[bool]$u.Success; $r.Message=[string]$u.Message; if($i){ $r.Version=[string]$i.Version }
    if($s -and $s.PSObject.Properties['ThreatDbSha']){ $r.Sha=[string]$s.ThreatDbSha }
}catch{ $r.Error=$_.Exception.Message }
[IO.File]::WriteAllText($File,($r | ConvertTo-Json))
'@
    $enc=New-Object Text.UTF8Encoding $false
    [IO.File]::WriteAllText((Join-Path $work 'serve.ps1'),$serve,$enc); [IO.File]::WriteAllText((Join-Path $work 'load.ps1'),$load,$enc)
    $ps="$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    $server=Start-Process -FilePath $ps -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $work 'serve.ps1'),'-List',$list,'-Port','8765' -PassThru -WindowStyle Hidden
    Start-Sleep 5
    $lf=Join-Path $work 'out\load.json'
    $p=Start-Process -FilePath $ps -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $work 'load.ps1'),'-Dir',('"'+$dir+'"'),'-Api','http://localhost:8765/list.json','-File',$lf -Credential $cred -LoadUserProfile -WorkingDirectory $work -PassThru; $null=$p.Handle
    [void]$p.WaitForExit(600000)
    $r=$null; try{ $r=[IO.File]::ReadAllText($lf) | ConvertFrom-Json }catch{}
    if($null -eq $r){ throw 'the update function gave no result' }
    $loaded=[bool]$r.Success -and ([string]$r.Sha -eq $zipSha)
    Row 'T1' $loaded ('the published {0} takes the {1} database: {2}; YUMRAM says "{3}"{4}; the installed one is this one: {5}; Defender names since the start: {6}' -f $v,$ListArm,[bool]$r.Success,(Wide ([string]$r.Message)),$(if($r.Error){'; error: '+(Clean ([string]$r.Error))}else{''}),([string]$r.Sha -eq $zipSha),$(if(@(Defender-Names).Count){ (@(Defender-Names) -join '; ') }else{ 'none' }))
    if(-not $loaded){ throw 'without the database the scan says nothing; nothing more is run' }

    # ---- the start
    $script:Start=Get-Date
    [void](Start-Process -FilePath $exe -Credential $cred -LoadUserProfile -WorkingDirectory $dir -PassThru)
    Start-Sleep 150
    $pids=@(Get-YumProcs $dir | ForEach-Object { [int]$_.ProcessId }); $logf=Join-Path $dir 'YUMRAM.log'
    $win=Get-MainWin $pids; if($null -eq $win){ throw 'the window was not found' }

    # ---- the files: a copy of this machine's own tool and a harmless text file, in the account's Downloads
    $dl=Join-Path $up 'Downloads'; if(-not (Test-Path -LiteralPath $dl)){ New-Item -ItemType Directory -Path $dl -Force | Out-Null }
    $src=@(Get-ChildItem -Path 'C:\ProgramData\chocolatey\lib' -Recurse -Filter 'nssm.exe' -File -ErrorAction SilentlyContinue | Select-Object -First 1)
    $copy=Join-Path $dl 'qa-tool-copy.exe'; $note1=Join-Path $dl 'qa-note.exe'; $sha0=''
    if($src.Count){ Copy-Item -LiteralPath $src[0].FullName -Destination $copy; $sha0=Get-Sha $copy }
    # Not a program: two letters and four harmless phrases that one rule of both databases looks for. (A text file would not do: the scan leaves out rule finds in text and data files.)
    $ms=New-Object IO.MemoryStream; foreach($part in [Text.Encoding]::ASCII.GetBytes("MZ QA note, not a program. "),[Text.Encoding]::Unicode.GetBytes(" nirsoft.net  Another logged-in user  Choose config file to save  AdvancedRun  "),(New-Object byte[] 8192)){ $ms.Write($part,0,$part.Length) }; [IO.File]::WriteAllBytes($note1,$ms.ToArray()); $ms.Dispose()
    Say ('Files in the account''s Downloads: the tool''s copy: {0} (signature here: {1}); the harmless file: {2}' -f [bool]$sha0,$(if($sha0){[string](Get-AuthenticodeSignature -LiteralPath $copy).Status}else{'no file'}),(Test-Path -LiteralPath $note1))
    if(-not $sha0){ throw 'this machine has no nssm.exe to copy' }
    Start-Sleep 45
    $p1=Press-Id $win 'Security'; Start-Sleep 6; [void](Press-Id (Get-MainWin $pids) 'Reload'); Start-Sleep 8
    Say ('Security page: '+$p1)
    $guard=@(Get-Cards (Get-MainWin $pids) | Where-Object { $_.Name -match '^Guard: ' })
    Say-Cards 'REAL-TIME CHECK' $guard
    Info 'T1b' ('the real-time check shows a card for the tool''s copy: {0}; for a harmless file: {1}{2}' -f [bool]@($guard | Where-Object { $_.Name -match 'qa-tool-copy' }).Count,[bool]@($guard | Where-Object { $_.Name -match 'qa-note' }).Count,$(if($guard.Count){'; the first says: "'+(Wide $guard[0].Text)+'"'}else{''}))
    foreach($x in @(Get-LogSince $logf $script:Start | Where-Object { $_ -match 'qa-tool-copy|qa-note' } | Select-Object -First 6)){ Say ('LOG files: '+(Clean $x)) }

    # ---- T2: the Quick scan
    $p4=Press-Id (Get-MainWin $pids) 'ClamQuick'; $sw=[Diagnostics.Stopwatch]::StartNew(); $seen=$false; $back=$false
    while($sw.Elapsed.TotalMinutes -lt 20){
        Start-Sleep 2; $t=Get-Text (Get-MainWin $pids) 'ClamStatus'
        if($t -and $t -notmatch '^YUMRAM virus scanner'){ $seen=$true } elseif($t -and $seen){ $back=$true; break } elseif($t -and $sw.Elapsed.TotalSeconds -gt 60){ break }
    }
    Start-Sleep 5; $win=Get-MainWin $pids
    Say ('SCAN: "Quick scan" {0}; progress seen {1}; ended {2} after {3:N0} s; the small text: "{4}"' -f $p4,$seen,$back,$sw.Elapsed.TotalSeconds,(Wide (Get-Text $win 'ClamStatus')))
    $cards=@(Get-Cards $win); Say-Cards 'AFTER SCAN' $cards
    $finds=@($cards | Where-Object { $_.Name -match '^(YUMRAM found: |Suspicious file: )' })
    $toolCopy=@($finds | Where-Object { $_.Name -match 'qa-tool-copy' }); $toolAny=@($finds | Where-Object { ($_.Name+' '+$_.Text) -match '(?i)nssm' }); $notes=@($finds | Where-Object { $_.Name -match 'qa-note' })
    Say ('Defender names since the start: {0}; the harmless file is still there: {1}' -f $(if(@(Defender-Names).Count){ (@(Defender-Names) -join '; ') }else{ 'none' }),(Test-Path -LiteralPath $note1))
    $facts=('finds {0}; the tool''s copy is one: {1}; any find that names the tool: {2}; the harmless file: {3} ({4})' -f $finds.Count,[bool]$toolCopy.Count,$toolAny.Count,$notes.Count,((@($notes | ForEach-Object { $_.Name }) -join ', ')))
    if(-not $back){ Row 'T2' $false ('the scan did not end as expected; '+$facts) }
    elseif($notes.Count -eq 0){ Skip 'T2' ('the harmless file was not a find, so this row can''t tell a missing rule from a scan that reads nothing; '+$facts) }
    elseif($ListArm -eq 'public'){ Row 'T2' ($toolCopy.Count -gt 0) ('with the database people have: '+$facts) }
    else { Row 'T2' (($toolCopy.Count -eq 0) -and ($toolAny.Count -eq 0)) ('with the '+$(if($ListArm -eq 'live'){'list published now'}else{'unpublished database'})+': '+$facts) }

    # ---- T3 to T5: the button, and the way back (for the copy; in the 'new' arm for the harmless file)
    $target=$copy; $sha=$sha0; $card=@($toolCopy | Select-Object -First 1)
    if(-not $card.Count){ $card=@($notes | Select-Object -First 1); if($card.Count){ $target=$note1; $sha=Get-Sha $target } }
    if(-not $card.Count){ Skip 'T3' 'no find of ours to press the button for'; Skip 'T4' 'as T3'; Skip 'T5' 'as T3' }
    else{
        $leaf=[IO.Path]::GetFileName($target)
        $bn=@($card[0].Buttons.Keys); $pr=$(if($card[0].Buttons.ContainsKey('Move to quarantine')){ Press-El $card[0].Buttons['Move to quarantine'] }else{ 'no such button' })
        $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.Elapsed.TotalSeconds -lt 60 -and (Test-Path -LiteralPath $target)){ Start-Sleep 1 }; Start-Sleep 5
        $win=Get-MainWin $pids; $det=Wide (Get-Text $win 'Details'); $gone=-not (Test-Path -LiteralPath $target); $still=@(Get-Cards $win | Where-Object { $_.Name -match ('^YUMRAM found: '+[regex]::Escape($leaf)) }).Count
        foreach($x in @(Get-LogSince $logf $script:Start | Where-Object { $_ -match 'Quarantine:' } | Select-Object -Last 3)){ Say ('LOG quarantine: '+(Clean $x)) }
        Row 'T3' ($gone -and $still -eq 0) ('{0}: buttons on its card: {1}; "Move to quarantine" {2}; the file is gone from its folder: {3}; its card is gone: {4}; the page says "{5}"' -f $leaf,(($bn | Sort-Object) -join ', '),$pr,$gone,($still -eq 0),$det)
        if(-not $gone){ Skip 'T4' 'the file was not moved'; Skip 'T5' 'the file was not moved' }
        else{
            $cards=@(Get-Cards $win); Say-Cards 'AFTER QUARANTINE' $cards
            $q=@($cards | Where-Object { $_.Name -match '^In quarantine: ' }); $simpleBack=[bool]@($cards | Where-Object { $_.Buttons.ContainsKey('Put it back') }).Count
            $vm=Find-Id $win 'ViewMode'; $vmName=$(if($vm){[string]$vm.Current.Name}else{''}); $how='the page as it opens'
            if(-not $simpleBack -and $vmName -eq 'Detailed view'){ [void](Press-El $vm); Start-Sleep 6; $how='"Detailed view", then the line, then the button on the right' }
            $win=Get-MainWin $pids; $act=$null
            if($simpleBack){ $act=@($cards | Where-Object { $_.Buttons.ContainsKey('Put it back') })[0].Buttons['Put it back'] }
            else{
                $items=Find-Id $win 'Items'; $li=$null; $scr=$null
                if($items){ try{ $scr=[Windows.Automation.ScrollPattern]$items.GetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern); $scr.SetScrollPercent(-1,0) }catch{ $scr=$null } }
                for($k=0;$k -lt 40 -and $items -and -not $li;$k++){
                    foreach($it in $items.FindAll([Windows.Automation.TreeScope]::Children,(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::DataItem)))){
                        $tx=''; try{ foreach($e in $it.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)){ $tx+=' '+[string]$e.Current.Name } }catch{}
                        if($tx -match ('In quarantine: '+[regex]::Escape($leaf))){ $li=$it; break }
                    }
                    if(-not $li){ if(-not $scr -or $scr.Current.VerticalScrollPercent -ge 100 -or -not $scr.Current.VerticallyScrollable){ break }; $scr.ScrollVertical([Windows.Automation.ScrollAmount]::LargeIncrement); Start-Sleep -Milliseconds 500 }
                }
                if($li){ try{ ([Windows.Automation.SelectionItemPattern]$li.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern)).Select() }catch{}; Start-Sleep 2; $win=Get-MainWin $pids; $act=Find-Id $win 'Act'; if($act -and [string]$act.Current.Name -ne 'Put it back'){ Say ('the button on the right says "{0}"' -f (Wide ([string]$act.Current.Name))); $act=$null } }
                Say ('Detailed view: the line "In quarantine: {0}" found: {1}; button "Put it back": {2}' -f $leaf,[bool]$li,[bool]$act)
            }
            Info 'T4' ('the way back right after the move: on the page as it opens a "Put it back" button is shown: {0} (quarantine cards there: {1}); the view button says "{2}"; found at all: {3}, by {4}' -f $simpleBack,$q.Count,$vmName,[bool]$act,$how)
            if(-not $act){ Row 'T5' $false 'no "Put it back" button was found' }
            else{
                $pb=Press-El $act; Start-Sleep 4; $qw=Find-Question $pids 'YUMRAM - Quarantine'; $qt=''; $ok='no question window'
                if($qw){ $qt=Wide ((@(All-Elements $qw | ForEach-Object { try{ [string]$_.Current.Name }catch{} } | Where-Object { $_.Length -gt 3 })) -join ' '); $okb=@(All-Elements $qw | Where-Object { $_.Current.ControlType -eq [Windows.Automation.ControlType]::Button -and [string]$_.Current.Name -eq 'OK' } | Select-Object -First 1); if($okb.Count){ $ok='OK '+(Press-El $okb[0]) } }
                $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.Elapsed.TotalSeconds -lt 30 -and -not (Test-Path -LiteralPath $target)){ Start-Sleep 1 }; Start-Sleep 2
                $same=((Get-Sha $target) -eq $sha)
                Row 'T5' $same ('"Put it back" {0}; the question: "{1}"; {2}; the file is in its old folder, the same byte for byte: {3}; the page says "{4}"' -f $pb,$qt,$ok,$same,(Wide (Get-Text (Get-MainWin $pids) 'Details')))
            }
        }
    }
}
catch{ $script:Bad++; Say ('TEST ERROR: '+(Clean ([string]$_.Exception.Message))+' at line '+$_.InvocationInfo.ScriptLineNumber); Note 'ERROR' (Clean ([string]$_.Exception.Message)) }
finally{
    if($dir){ foreach($q in @(Get-YumProcs $dir)){ try{ Stop-Process -Id $q.ProcessId -Force -ErrorAction SilentlyContinue }catch{} } }
    if($server){ try{ $server.Kill() }catch{} }
    Start-Sleep 3
    if($made){ try{ Remove-LocalUser -Name $who -ErrorAction Stop; Say 'The test account was removed.' }catch{ Say ('The test account could not be removed: '+(Clean ([string]$_.Exception.Message))) } }
}
$end=('rows failed: {0}; rows not run: {1}; {2}; database: {3}; {4} build {5}; LIMITS: a test machine, not a home PC; a fresh account without administrator rights' -f $script:Bad,$script:NotRun,$v,$ListArm,$os.Caption,$os.BuildNumber)
Say ('END: '+$end); Note 'END' $end
if($script:Bad -gt 0){ exit 1 }; exit 0
