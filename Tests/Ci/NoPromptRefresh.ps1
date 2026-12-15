#requires -Version 5.1
# YUMRAM CI - "Start without asking" (NoPrompt): an install over it refreshes the admin-only copy (Tests\Ci\NoPromptRefresh.ps1).
# ONLY for a throwaway GitHub Actions Windows runner: it creates the real \YUMRAM scheduled task and the real admin-only
# copy in Program Files, and starts real YUMRAMs as administrator. Refuses outside GitHub Actions (unless
# -AllowOutsideCi), when a YUMRAM runs, or when this PowerShell is not administrator. QA 2026-12-14, CEO-approved.
#   A  the owner's 5.28.9 case: 5.28.9 installed, one program file changed (like a test build with the same number),
#      NoPrompt set up by 5.28.9's own code; then the NEW setup /S over it. The user's YUMRAM must refuse the task
#      (copy out of date) and the next administrator start must rebuild the copy.
#   B  same version, new code: NoPrompt on the new build, then ONE program file of the install changed (VERSION kept).
#      The next administrator start must rebuild the copy - proves the file-list check, not just VERSION.
#   C  mutation: B again with the file-list compare removed from the install's Core\Elevation.ps1 - the copy must then
#      NOT be rebuilt (B's checks fail). Proves this test can see a VERSION-only check.
# Pass (A and B) = the admin-only copy equals the install file by file (the program-file set), program-files.sha256
# is there and matches both, task \YUMRAM starts the copy's start.cmd as administrator, and this start's log has
# "No-prompt start repaired (<reason>): Set up: ...". Everything here is checked by this script itself (own hashes,
# own task read); YUMRAM's own check is only asked for its decision (would the user's YUMRAM use the task?).
# Not like a real PC (written to the job summary too): the runner's token is already administrator, so there is no
# UAC question; the administrator start is started directly with the command line YUMRAM uses after "Yes"
# (MainWindow.ps1 Start-YumElevated); the unelevated hop is checked by its decision, not run.
param([Parameter(Mandatory)][string]$Setup,[Parameter(Mandatory)][string]$SetupBase,[Parameter(Mandatory)][string]$Out,
      [int]$StartSec=150,[switch]$AllowOutsideCi)
$ErrorActionPreference='Stop'
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$fails=0; $lines=New-Object System.Collections.Generic.List[string]
function Say([string]$t){ $s=('{0:HH:mm:ss} {1}' -f (Get-Date),$t); $lines.Add($s); Write-Host $s }
function Check([bool]$ok,[string]$what,[string]$detail=''){ if(-not $ok){ $script:fails++ }; Say ('{0} {1}{2}' -f $(if($ok){'PASS'}else{'FAIL'}),$what,$(if($detail){' - '+$detail}else{''})) }

# ---- refuse anywhere but a throwaway runner, and never next to a running YUMRAM
if(-not $env:GITHUB_ACTIONS -and -not $AllowOutsideCi){ throw 'Runs only on a GitHub Actions runner (it creates the real no-prompt task and starts YUMRAM as administrator).' }
$m=$null; if([Threading.Mutex]::TryOpenExisting('Local\YUMRAM-V5-SingleInstance',[ref]$m)){ $m.Dispose(); throw 'A YUMRAM is running here - not starting another.' }
if(@(Get-CimInstance Win32_Process -Filter "Name='YUMRAM.exe'").Count){ throw 'A YUMRAM.exe is running here - not starting another.' }
$admin=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if(-not $admin){ throw 'This PowerShell is not administrator: the no-prompt setup cannot be made here.' }
$existing=$null; try{ $existing=Get-ScheduledTask -TaskName 'YUMRAM' -TaskPath '\' -ErrorAction Stop }catch{}
if($existing){ throw 'A \YUMRAM task already exists here - this is not a clean runner.' }

$ps=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$prot=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) ("BMJ Software\YUMRAM NoPrompt\$sid")
$dir=Join-Path $env:LOCALAPPDATA 'YumCiNoPrompt\YUMRAM'

function Get-YumProcs([string]$d){
    $d=$d.TrimEnd('\')
    return @(Get-CimInstance Win32_Process | Where-Object { [string]$_.ExecutablePath -like ($d+'\*') -or ([string]$_.CommandLine).IndexOf($d+'\',[StringComparison]::OrdinalIgnoreCase) -ge 0 })
}
function Stop-Yum{
    foreach($x in @(Get-YumProcs $dir)+@(Get-YumProcs $prot)){ try{ Stop-Process -Id $x.ProcessId -Force }catch{} }
    $sw=[Diagnostics.Stopwatch]::StartNew(); do{ Start-Sleep -Milliseconds 500; $mm=$null; $held=[Threading.Mutex]::TryOpenExisting('Local\YUMRAM-V5-SingleInstance',[ref]$mm); if($mm){ $mm.Dispose() } }while($held -and $sw.Elapsed.TotalSeconds -lt 20)
    if($held){ throw 'a YUMRAM is still running after ending it - the next part could not be trusted' }
}
function Get-Ver([string]$d){ $v=Join-Path $d 'VERSION'; if(Test-Path -LiteralPath $v){ ([IO.File]::ReadAllText($v)).Trim() }else{ '(none)' } }
function Install-Silent([string]$exe,[string]$tag){
    $p=Start-Process -FilePath $exe -ArgumentList @('/S',('/D='+$dir),'/NoLaunch','/NoShortcuts') -PassThru -Wait
    Check ($p.ExitCode -eq 0) "$tag $([IO.Path]::GetFileName($exe)) /S installed" ("exit {0}, VERSION {1}" -f $p.ExitCode,(Get-Ver $dir))
}
# A small hidden helper that loads the INSTALLED YUMRAM's own code (Bootstrap, its real settings) to set NoPrompt
# exactly as Settings does in an administrator YUMRAM, or to ask its decisions. It opens no window.
$helper=Join-Path $Out 'np-helper.ps1'
[IO.File]::WriteAllText($helper,@'
param([string]$App,[string]$Action,[string]$Json)
$ErrorActionPreference='Stop'
$r=[ordered]@{Error=''}
try{
    . (Join-Path $App 'App\Bootstrap.ps1'); Initialize-YumConfig
    if($Action -eq 'setnoprompt'){ $x=Set-YumElevationChoice -Mode NoPrompt -StartWithWindows $false; $r.Success=[bool]$x.Success; $r.Message=[string]$x.Message }
    $r.Mode=Get-YumElevationMode
    $r.NoPromptProblem=[string](Get-YumNoPromptProblem)
    $r.TaskProblem=[string](Get-YumElevatedTaskProblem)
    $r.CopyProblem=[string](Get-YumProtectedCopyProblem)
}catch{ $r.Error=$_.Exception.Message }
[IO.File]::WriteAllText($Json,(ConvertTo-Json -InputObject ([pscustomobject]$r)),(New-Object Text.UTF8Encoding $false))
'@,(New-Object Text.UTF8Encoding $true))
function Invoke-Helper([string]$action,[string]$tag){
    $j=Join-Path $Out ("helper-$tag.json"); if(Test-Path -LiteralPath $j){ Remove-Item -LiteralPath $j }
    $p=Start-Process -FilePath $ps -ArgumentList @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-WindowStyle','Hidden','-File',('"{0}"' -f $helper),'-App',('"{0}"' -f $dir),'-Action',$action,'-Json',('"{0}"' -f $j)) -PassThru -Wait -WindowStyle Hidden
    if(-not (Test-Path -LiteralPath $j)){ throw "$tag helper wrote nothing (exit $($p.ExitCode))" }
    $o=[IO.File]::ReadAllText($j) | ConvertFrom-Json
    Say ("{0} YUMRAM's own view: mode {1}; no-prompt problem '{2}'; task '{3}'; copy '{4}'{5}" -f $tag,$o.Mode,$o.NoPromptProblem,$o.TaskProblem,$o.CopyProblem,$(if($o.Error){"; ERROR $($o.Error)"}else{''}))
    return $o
}
function Get-LogText{ $l=Join-Path $dir 'YUMRAM.log'; if(Test-Path -LiteralPath $l){ [IO.File]::ReadAllText($l) }else{ '' } }
function Start-AdminYum([string]$tag){
    # The administrator start of the user's YUMRAM, with the command line Start-YumElevated uses after Windows' "Yes".
    # Upkeep runs in "elevation check", before "single-instance check" - so this start is done with it at that line.
    $from=(Get-LogText).Length
    $script=Join-Path $dir 'App\YUMRAM.ps1'
    [void](Start-Process -FilePath $ps -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f $script) -WorkingDirectory $dir -WindowStyle Hidden -PassThru)
    $sw=[Diagnostics.Stopwatch]::StartNew(); $t=''; $r=[ordered]@{Done=$false;Error='';Repaired='';Relaunch=$false}
    while($sw.Elapsed.TotalSeconds -lt $StartSec){ Start-Sleep -Seconds 2; $all=Get-LogText; $t=$(if($all.Length -ge $from){ $all.Substring($from) }else{ $all })
        if($t -match '(STARTUP|BOOTSTRAP) ERROR[^\r\n]*'){ $r.Error=$Matches[0]; break }
        if($t -match 'elevation relaunch requested'){ $r.Relaunch=$true; break }
        if($t -match 'Startup phase: single-instance check\.'){ $r.Done=$true; break } }
    if($t -match 'No-prompt start repaired \([^\r\n]*'){ $r.Repaired=$Matches[0] }
    Start-Sleep -Seconds 3; Stop-Yum
    [IO.File]::WriteAllText((Join-Path $Out "$tag-start.log"),$t)
    Say ("{0} administrator start: reached the single-instance check {1}; relaunch asked {2}; error '{3}'; log: '{4}'" -f $tag,$r.Done,$r.Relaunch,$r.Error,$r.Repaired)
    return [pscustomobject]$r
}
function Get-ProgramSet([string]$root){
    # The program-file set the admin-only copy holds (Core\Elevation.ps1 $script:YumProgramDirs / YumProgramFiles),
    # read from the INSTALLED code and hashed here (not by YUMRAM).
    $el=[IO.File]::ReadAllText((Join-Path $dir 'Core\Elevation.ps1'))
    $dirs=@([regex]::Matches([regex]::Match($el,'\$script:YumProgramDirs=@\(([^)]*)\)').Groups[1].Value,"'([^']+)'") | ForEach-Object { $_.Groups[1].Value })
    $files=@([regex]::Matches([regex]::Match($el,'\$script:YumProgramFiles=@\(([^)]*)\)').Groups[1].Value,"'([^']+)'") | ForEach-Object { $_.Groups[1].Value })
    if($dirs.Count -lt 4 -or $files.Count -lt 1){ throw 'could not read the program-file set from Core\Elevation.ps1' }
    $h=@{}; $sha=[Security.Cryptography.SHA256]::Create()
    try{
        foreach($d in $dirs){ $p=Join-Path $root $d; if(Test-Path -LiteralPath $p){ foreach($f in [IO.Directory]::GetFiles($p,'*',[IO.SearchOption]::AllDirectories)){ $h[$f.Substring($root.Length+1).ToLowerInvariant()]=[BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($f))).Replace('-','').ToLowerInvariant() } } }
        foreach($f in $files){ $p=Join-Path $root $f; if(Test-Path -LiteralPath $p){ $h[$f.ToLowerInvariant()]=[BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($p))).Replace('-','').ToLowerInvariant() } }
    }finally{ $sha.Dispose() }
    return $h
}
function Test-Refreshed([string]$tag,$start,[string]$whyLike,[string]$marker){
    # Returns the list of checks as [ok,name,detail]; the caller counts them (C expects some to fail).
    $res=New-Object System.Collections.Generic.List[object]
    function Add([bool]$ok,[string]$n,[string]$d=''){ $res.Add(@($ok,$n,$d)) }
    Add ($start.Done -and -not $start.Error -and -not $start.Relaunch) "$tag the administrator start ran its upkeep (no error, no relaunch)" ("error '{0}'" -f $start.Error)
    Add ($start.Repaired -match 'No-prompt start repaired \((.*)\): Set up:' -and $start.Repaired -match [regex]::Escape($whyLike)) "$tag this start's log: `"No-prompt start repaired (<reason with '$whyLike'>): Set up: ...`"" $start.Repaired
    $a=Get-ProgramSet $dir; $b=@{}; if(Test-Path -LiteralPath $prot){ $b=Get-ProgramSet $prot }
    $diff=@(@($a.Keys)+@($b.Keys) | Sort-Object -Unique | Where-Object { $a[$_] -ne $b[$_] })
    Add ($a.Count -gt 50 -and $diff.Count -eq 0) "$tag the admin-only copy equals the install file by file ($($a.Count) program files)" ("differ/missing: {0}" -f (($diff | Select-Object -First 6) -join ', '))
    if($marker){ $tf=Join-Path $prot 'UI\Themes.ps1'; Add ((Test-Path -LiteralPath $tf) -and ([IO.File]::ReadAllText($tf)).Contains($marker)) "$tag the copy has the install's changed UI\Themes.ps1" }
    $lp=Join-Path $prot 'program-files.sha256'; $ok=$false; $d='missing'
    if(Test-Path -LiteralPath $lp){
        $rows=@([IO.File]::ReadAllText($lp).Split([char[]]"`r`n",[StringSplitOptions]::RemoveEmptyEntries)); $bad=@()
        foreach($row in $rows){ if($row -notmatch '^([0-9a-f]{64}) (.+)$'){ $bad+="row '$row'"; continue }; $k=$Matches[2]; if($a[$k] -ne $Matches[1]){ $bad+="install $k" }; if($b[$k] -ne $Matches[1]){ $bad+="copy $k" } }
        $listed=@{}; foreach($row in $rows){ if($row -match '^[0-9a-f]{64} (.+)$'){ $listed[$Matches[1]]=$true } }
        $missing=@($b.Keys | Where-Object { -not $listed.ContainsKey($_) })
        $ok=($rows.Count -eq $b.Count -and $bad.Count -eq 0 -and $missing.Count -eq 0); $d=("{0} rows, copy {1} files; mismatches: {2}; unlisted: {3}" -f $rows.Count,$b.Count,(($bad | Select-Object -First 4) -join ', '),(($missing | Select-Object -First 4) -join ', '))
    }
    Add $ok "$tag program-files.sha256 is there and matches the copy and the install" $d
    $t=$null; try{ $t=Get-ScheduledTask -TaskName 'YUMRAM' -TaskPath '\' -ErrorAction Stop }catch{}
    $tok=$false; $td='no task'
    if($t){ $ac=@($t.Actions); $exp=('/d /c ""{0}""' -f (Join-Path $prot 'start.cmd'))
        $tok=($ac.Count -eq 1 -and [string]$ac[0].Execute -ieq (Join-Path ([Environment]::SystemDirectory) 'cmd.exe') -and [string]$ac[0].Arguments -ceq $exp -and ([string]$ac[0].WorkingDirectory).TrimEnd('\') -ieq $prot -and [string]$t.Principal.RunLevel -eq 'Highest')
        $td=("{0} {1} in {2}, run level {3}" -f $ac[0].Execute,$ac[0].Arguments,$ac[0].WorkingDirectory,$t.Principal.RunLevel) }
    Add $tok "$tag task \YUMRAM starts the copy's start.cmd as administrator" $td
    $v=Invoke-Helper 'state' "$tag-after"
    Add (-not $v.NoPromptProblem -and -not $v.Error) "$tag afterwards YUMRAM's own check finds nothing: the next start uses the task, no prompt" ("'{0}'" -f $v.NoPromptProblem)
    return $res
}

$summary=New-Object System.Collections.Generic.List[string]
try{
    $newVer=$(if([IO.Path]::GetFileName($Setup) -match '^YUMRAM-Setup-(.+)\.exe$'){ $Matches[1] }else{ '?' })
    Say "candidate $Setup ($newVer); base $SetupBase; install folder $dir; admin-only copy $prot"

    # ---- A: 5.28.9 NoPrompt with one changed program file, then the new setup over it
    Install-Silent $SetupBase 'A'
    $mA='# CI NoPromptRefresh: a test build with the same version number'
    Add-Content -LiteralPath (Join-Path $dir 'UI\Themes.ps1') -Value $mA -Encoding UTF8
    $s=Invoke-Helper 'setnoprompt' 'A-setup'
    Check ([bool]$s.Success -and $s.Mode -eq 'NoPrompt' -and -not $s.NoPromptProblem) "A $(Get-Ver $dir)'s own Settings code set up Start without asking" ("{0}" -f $s.Message)
    Check ((Test-Path -LiteralPath (Join-Path $prot 'start.cmd')) -and ([IO.File]::ReadAllText((Join-Path $prot 'UI\Themes.ps1'))).Contains($mA)) 'A the admin-only copy holds the changed file (the owner''s r11 state)'
    Install-Silent $Setup 'A'
    $v=Invoke-Helper 'state' 'A-before'
    Check ($v.NoPromptProblem -match 'version') "A after the new setup the user's YUMRAM refuses the task and hands over (reason has 'version')" ("'{0}'" -f $v.NoPromptProblem)
    $st=Start-AdminYum 'A'
    foreach($c in (Test-Refreshed 'A' $st 'admin-only copy' '')){ Check $c[0] $c[1] $c[2] }

    # ---- B: same version, new code, one changed program file
    $mB='# CI NoPromptRefresh: same VERSION, one other program file'
    Add-Content -LiteralPath (Join-Path $dir 'UI\Themes.ps1') -Value $mB -Encoding UTF8
    $v=Invoke-Helper 'state' 'B-before'
    Check ($v.NoPromptProblem -match 'version' -and $v.NoPromptProblem -match 'ui\\themes\.ps1') "B same VERSION ($(Get-Ver $dir)), one changed file: the user's YUMRAM refuses the task and names the file" ("'{0}'" -f $v.NoPromptProblem)
    $st=Start-AdminYum 'B'
    foreach($c in (Test-Refreshed 'B' $st 'ui\themes.ps1 differs' $mB)){ Check $c[0] $c[1] $c[2] }

    # ---- C: mutation - the file-list compare removed from the install's code; B's checks must now fail
    $ef=Join-Path $dir 'Core\Elevation.ps1'; $et=[IO.File]::ReadAllText($ef)
    $mut=[regex]::Replace($et,'(?s)\r?\n[ \t]*\$lp=Join-Path \$ProtectedRoot \$script:YumProgramListName.*?if\(\$diff\)\{[^\r\n]*','')
    Check ($mut.Length -lt $et.Length -and $mut -notmatch 'other program files than your YUMRAM') 'C mutation applied: the file-list compare is gone from the install''s Core\Elevation.ps1'
    [IO.File]::WriteAllText($ef,$mut,(New-Object Text.UTF8Encoding $true))
    $mC='# CI NoPromptRefresh: mutation run'
    Add-Content -LiteralPath (Join-Path $dir 'UI\Themes.ps1') -Value $mC -Encoding UTF8
    $st=Start-AdminYum 'C'
    $cr=@(Test-Refreshed 'C' $st 'ui\themes.ps1 differs' $mC)
    foreach($c in $cr){ Say ('  C (expected to fail) {0} {1}{2}' -f $(if($c[0]){'ok  '}else{'FAIL'}),$c[1],$(if($c[2]){' - '+$c[2]}else{''})) }
    Check (@($cr | Where-Object { -not $_[0] }).Count -gt 0 -and -not $st.Repaired) 'C with a VERSION-only check the copy is NOT rebuilt - this test sees the difference'

    # ---- information only: does this runner start the Interactive-logon task at all? (C left the copy stale: fix it first)
    [IO.File]::WriteAllText($ef,$et,(New-Object Text.UTF8Encoding $true)); $st=Start-AdminYum 'D'
    $from=(Get-LogText).Length
    try{ Start-ScheduledTask -TaskName 'YUMRAM' -TaskPath '\' -ErrorAction Stop; $started='asked' }catch{ $started=('refused: '+$_.Exception.Message) }
    $sw=[Diagnostics.Stopwatch]::StartNew(); $ran=$false; while($sw.Elapsed.TotalSeconds -lt 60 -and -not $ran){ Start-Sleep -Seconds 2; $ran=@(Get-YumProcs $prot).Count -gt 0 -or ((Get-LogText).Length -gt $from -and (Get-LogText).Substring($from) -match 'Startup phase: single-instance check') }
    $info=$(if($ran){ 'the runner started the task: the admin-only copy ran (real no-prompt start)' }else{ "the runner did not run the Interactive-logon task ($started; no signed-in desktop session for it) - the administrator start above stands in for it" })
    Say "INFO D $info"; Stop-Yum
    $summary.Add("- Task start on this runner: $info")
}catch{ $fails++; Say ('FAIL stopped: '+$_.Exception.Message) }
finally{ try{ Stop-Yum }catch{} }
Say ("RESULT: {0} FAIL" -f $fails)
[IO.File]::WriteAllLines((Join-Path $Out 'result.txt'),$lines)
if($env:GITHUB_STEP_SUMMARY){
    $sm=@('### NoPrompt refresh (admin-only copy)','',('Result: **{0} FAIL**' -f $fails),'',
        'Not like a real PC:',
        '- The runner''s PowerShell is already administrator: no UAC question. The administrator start is started directly, with the command line YUMRAM uses after Windows'' "Yes" (MainWindow.ps1 Start-YumElevated).',
        '- The unelevated hop (the user''s YUMRAM refusing the task) is checked by its decision (Get-YumNoPromptProblem), not run.')+@($summary)+@('','```')+@($lines | Where-Object { $_ -match ' (PASS|FAIL|INFO) ' })+@('```')
    Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Value $sm -Encoding UTF8
}
if($fails){ exit 1 }; exit 0
