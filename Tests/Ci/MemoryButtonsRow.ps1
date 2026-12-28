#requires -Version 5.1
# YUMRAM QA (28 Dec 2026): how much memory "Free RAM now" and "Deep reclaim" of the published version make available, when
# YUMRAM runs with and without administrator rights. A measurement, no pass or fail.
#   Every round starts anew: six idle stand-in programs (node.exe, 300 MB each, random content) of an ordinary account and
#   a file of 1.5 GB read once, so that Windows keeps it in its cache. Then one button's own function runs once, or nothing.
#   Measured from outside, by Windows' own numbers: before, right after, and 30 seconds later.
# LIMITS, said in the result: test machines, not home PCs; stand-in programs; a second account made for this run (random
# password, kept in memory only, never printed) and removed at its end. GitHub's machines only.
param([Parameter(Mandatory=$true)][string]$Out,[string]$Tag='v5.29.2',[string]$Label='',[int]$Rounds=3)
$ErrorActionPreference='Stop'; Set-StrictMode -Version 2
if([string]$env:GITHUB_ACTIONS -ne 'true'){ throw 'This runs only on a GitHub Actions machine, never on a PC.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$script:OutFile=Join-Path $Out 'memory-buttons.txt'
function Clean([string]$t){ $t=(($t -replace '\s+',' ') -replace '(?i)[a-z]:\\Users\\[^\\\s";]+','<profile>') -replace '\S+@\S+','[address]'; if($t.Length -gt 700){ $t=$t.Substring(0,700) }; return $t }
function Say([string]$t){ $l=('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'),(Clean $t)); Write-Host $l; Add-Content -LiteralPath $script:OutFile -Value $l }
function Note([string]$Title,[string]$Text){ Say ('{0}: {1}' -f $Title,$Text); Write-Host ('::notice title=QA memory buttons {0} {1}::{2}' -f $Label,$Title,(Clean $Text)) }
function Invoke-Native([scriptblock]$Call){ $e=$ErrorActionPreference; $ErrorActionPreference='Continue'; try{ return @(& $Call 2>&1 | ForEach-Object { [string]$_ }) }finally{ $ErrorActionPreference=$e } }
function Get-Mem{
    $o=Get-CimInstance Win32_PerfRawData_PerfOS_Memory
    return [pscustomobject]@{Avail=[math]::Round([double]$o.AvailableBytes/1MB,0);Free=[math]::Round([double]$o.FreeAndZeroPageListBytes/1MB,0)}
}
function Get-Median([double[]]$v){ $s=@($v | Sort-Object); if(-not $s.Count){ return [double]::NaN }; $m=[int][math]::Floor($s.Count/2); if($s.Count % 2){ return $s[$m] }; return ($s[$m-1]+$s[$m])/2 }

Set-MpPreference -SubmitSamplesConsent NeverSend -ErrorAction Stop; Start-Sleep 3
if([string][int](Get-MpPreference -ErrorAction Stop).SubmitSamplesConsent -ne '2'){ throw 'NOT RUN: sample sending is not off.' }

$v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"
$o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw 'NOT RUN: the release was not read.' }
$want=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $want=$Matches[1] } }
if(-not $want){ throw 'NOT RUN: no published checksum.' }
$d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw 'NOT RUN: the setup was not fetched.' }
$setup=Join-Path $d $n; if((Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash -ne $want){ throw 'NOT RUN: not the published file.' }
$node='C:\Program Files\nodejs\node.exe'; if(-not (Test-Path -LiteralPath $node)){ $g=Get-Command node.exe -ErrorAction SilentlyContinue; if(-not $g){ throw 'NOT RUN: no stand-in program on this machine.' }; $node=$g.Source }
$os=Get-CimInstance Win32_OperatingSystem
Say ('Machine: {0} build {1}; memory {2:N1} GB; YUMRAM {3}, published; stand-in signed by: {4}' -f $os.Caption,$os.BuildNumber,($os.TotalVisibleMemorySize/1MB),$v,([string](Get-AuthenticodeSignature -LiteralPath $node).SignerCertificate.Subject -replace ',.*$',''))

$who='qanoadmin'; $work='C:\QaNoAdmin'; $made=$false; $ps="$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$rows=New-Object Collections.Generic.List[object]
try{
    New-Item -ItemType Directory -Path $work,(Join-Path $work 'out'),(Join-Path $work 'marks') -Force | Out-Null
    $b=New-Object byte[] 18; $rng=[Security.Cryptography.RandomNumberGenerator]::Create(); $rng.GetBytes($b); $rng.Dispose()
    $sec=ConvertTo-SecureString -String ([Convert]::ToBase64String($b)+'aZ9!') -AsPlainText -Force; $b=$null
    [void](New-LocalUser -Name $who -Password $sec -PasswordNeverExpires -AccountNeverExpires -Description 'QA test account, removed at the end of the run'); $made=$true
    Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $who
    $cred=New-Object Management.Automation.PSCredential((".\"+$who),$sec)
    foreach($f in 'out','marks'){ $o=Invoke-Native { icacls (Join-Path $work $f) /grant ($who+':(OI)(CI)M') } }
    Copy-Item -LiteralPath $setup -Destination (Join-Path $work 'setup.exe') -Force
    $p=Start-Process -FilePath "$env:SystemRoot\System32\cmd.exe" -ArgumentList '/c','echo %LOCALAPPDATA%> C:\QaNoAdmin\out\la.txt' -Credential $cred -LoadUserProfile -WorkingDirectory $work -PassThru -Wait
    $dir=Join-Path ([string](Get-Content -LiteralPath (Join-Path $work 'out\la.txt') -Raw)).Trim() 'Programs\YUMRAM'
    $p=Start-Process -FilePath (Join-Path $work 'setup.exe') -ArgumentList '/S','/NoLaunch',"/D=$dir" -Credential $cred -LoadUserProfile -WorkingDirectory $work -PassThru; $null=$p.Handle
    if(-not $p.WaitForExit(300000) -or -not (Test-Path -LiteralPath (Join-Path $dir 'App\Bootstrap.ps1'))){ throw 'NOT RUN: the setup left no YUMRAM.' }
    $dirAdmin=Join-Path $work 'with'; Copy-Item -LiteralPath $dir -Destination $dirAdmin -Recurse -Force   # the same files, for the rounds with rights

    $enc=New-Object Text.UTF8Encoding $false
    [IO.File]::WriteAllText((Join-Path $work 'load.js'),"const c=require('crypto'),f=require('fs');const k=[];for(let i=0;i<6;i++){k.push(c.randomBytes(50*1048576));}f.writeFileSync(process.argv[2],'x');setInterval(()=>{if(k.length<0)console.log(k)},600000);",$enc)
    [IO.File]::WriteAllText((Join-Path $work 'press.ps1'),@'
param([string]$Dir,[string]$Mode,[string]$File)
$ErrorActionPreference='Stop'; $r=[ordered]@{Error=''}
try{
    . (Join-Path $Dir 'App\Bootstrap.ps1'); Initialize-YumConfig
    try{ $l=Get-YumReclaimLearningPath; if(Test-Path -LiteralPath $l){ Remove-Item -LiteralPath $l -Force } }catch{}
    $w=[Diagnostics.Stopwatch]::StartNew()
    $x=$(if($Mode -eq 'Deep'){ Invoke-YumDeepRamReclaim }else{ Invoke-YumFreeRamNow })
    $r.Seconds=[math]::Round($w.Elapsed.TotalSeconds,1); $r.Rights=[bool](Test-YumIsElevated); $r.Success=[bool]$x.Success
    $r.SaysMB=[math]::Round([double]$x.AvailableGainGB*1024,0); $r.FromProgramsMB=[math]::Round([double]$x.WorkingSetReducedMB,0)
    $r.Steps=((@($x.Rows) | ForEach-Object { '{0}={1}/{2}' -f $_.Process,$_.Result,$_.ReducedMB }) -join '; ')
}catch{ $r.Error=$_.Exception.Message }
[IO.File]::WriteAllText($File,(ConvertTo-Json -InputObject ([pscustomobject]$r)))
'@,$enc)
    $big=Join-Path $work 'cache.bin'; $fs=[IO.File]::Create($big); $buf=New-Object byte[] (64MB); (New-Object Random 7).NextBytes($buf); for($i=0;$i -lt 24;$i++){ $fs.Write($buf,0,$buf.Length) }; $fs.Dispose()

    function Stop-Load{ Get-Process -Name node -ErrorAction SilentlyContinue | Where-Object { $script:Load -contains $_.Id } | Stop-Process -Force -ErrorAction SilentlyContinue; $script:Load=@() }
    $script:Load=@()
    function Invoke-Round([int]$No,[string]$Mode,[string]$Arm){
        Stop-Load; Start-Sleep 5; Get-ChildItem -LiteralPath (Join-Path $work 'marks') -File | Remove-Item -Force
        foreach($k in 1..6){ $q=Start-Process -FilePath $node -ArgumentList (Join-Path $work 'load.js'),(Join-Path $work "marks\$k") -Credential $cred -LoadUserProfile -WorkingDirectory $work -WindowStyle Hidden -PassThru; $script:Load+=$q.Id }
        $end=(Get-Date).AddSeconds(60); while(@(Get-ChildItem -LiteralPath (Join-Path $work 'marks') -File).Count -lt 6 -and (Get-Date) -lt $end){ Start-Sleep -Milliseconds 500 }
        $ready=@(Get-ChildItem -LiteralPath (Join-Path $work 'marks') -File).Count
        $s=[IO.File]::OpenRead($big); $bb=New-Object byte[] (16MB); while($s.Read($bb,0,$bb.Length) -gt 0){}; $s.Dispose()
        Start-Sleep 12
        $m0=Get-Mem; $r=$null; $f=Join-Path $work ('out\r-{0}-{1}-{2}.json' -f $No,$Mode,$Arm)
        if($Mode -ne 'none'){
            $al=@('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $work 'press.ps1'),'-Dir',('"{0}"' -f $(if($Arm -eq 'with'){$dirAdmin}else{$dir})),'-Mode',$Mode,'-File',$f)
            if($Arm -eq 'with'){ $q=Start-Process -FilePath $ps -ArgumentList $al -WindowStyle Hidden -PassThru }else{ $q=Start-Process -FilePath $ps -ArgumentList $al -Credential $cred -LoadUserProfile -WorkingDirectory $work -WindowStyle Hidden -PassThru }
            $null=$q.Handle; if(-not $q.WaitForExit(180000)){ try{ $q.Kill() }catch{}; Say ('round {0} {1} {2}: NOT RUN, no end in 3 minutes' -f $No,$Mode,$Arm); return }
            try{ $r=[IO.File]::ReadAllText($f) | ConvertFrom-Json }catch{}
            if($null -eq $r -or $r.Error){ Say ('round {0} {1} {2}: NOT RUN: {3}' -f $No,$Mode,$Arm,$(if($r){$r.Error}else{'no result'})); return }
            if([bool]$r.Rights -ne ($Arm -eq 'with')){ Say ('round {0} {1} {2}: NOT RUN: the rights are not what the round needs' -f $No,$Mode,$Arm); return }
        }else{ Start-Sleep 12 }
        Start-Sleep 2; $m1=Get-Mem; Start-Sleep 30; $m2=Get-Mem
        $script:rows.Add([pscustomobject]@{Mode=$Mode;Arm=$Arm;Now=($m1.Avail-$m0.Avail);Later=($m2.Avail-$m0.Avail);FreeNow=($m1.Free-$m0.Free);Programs=$(if($r){[double]$r.FromProgramsMB}else{0});Says=$(if($r){[double]$r.SaysMB}else{0})})
        Say ('round {0} {1} {2}: stand-ins ready {3}; available before {4} MB, change after {5} MB, after 30 s {6} MB; "Free" change {7} MB{8}' -f $No,$Mode,$Arm,$ready,$m0.Avail,($m1.Avail-$m0.Avail),($m2.Avail-$m0.Avail),($m1.Free-$m0.Free),$(if($r){'; YUMRAM says {0} MB, from programs {1} MB, {2} s; steps: {3}' -f $r.SaysMB,$r.FromProgramsMB,$r.Seconds,$r.Steps}else{''}))
    }
    $plan=@(@('Quick','without'),@('Quick','with'),@('Deep','without'),@('Deep','with'))
    foreach($no in 1..$Rounds){
        Invoke-Round $no 'none' '-'
        $seq=$plan.Clone(); if($no % 2 -eq 0){ [array]::Reverse($seq) }
        foreach($x in $seq){ Invoke-Round $no $x[0] $x[1] }
    }
    foreach($g in ($rows | Group-Object Mode,Arm)){
        $x=@($g.Group)
        Note ($g.Name -replace ',','') ('rounds {0}; more memory available: right after, median {1:N0} MB ({2}); after 30 s, median {3:N0} MB ({4}); from programs, median {5:N0} MB; "Free" right after, median {6:N0} MB' -f $x.Count,(Get-Median @($x.Now)),(@($x.Now) -join ', '),(Get-Median @($x.Later)),(@($x.Later) -join ', '),(Get-Median @($x.Programs)),(Get-Median @($x.FreeNow)))
    }
    Note 'limits' ('test machine, not a home PC; stand-in programs; memory {0:N0} GB' -f ($os.TotalVisibleMemorySize/1MB))
}catch{ Note 'stopped' ([string]$_.Exception.Message); $rows.Clear() }
finally{
    try{ Get-Process -Name node -ErrorAction SilentlyContinue | Where-Object { $script:Load -contains $_.Id } | Stop-Process -Force -ErrorAction SilentlyContinue }catch{}
    if($made){ try{ Remove-LocalUser -Name $who }catch{} }
}
if($rows.Count -lt 5*$Rounds){ Say ('rounds with a result: {0} of {1}' -f $rows.Count,(5*$Rounds)); exit 1 }; exit 0
