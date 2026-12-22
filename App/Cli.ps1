#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.4 (GitHub #20): YUMRAM's public command line. Run it through App\yumram.cmd (a console program, so the exit code
# and the output reach the caller). Contract: Docs\CLI.md.
#  - --json: one JSON document on standard output (schema 1, UTC times, invariant numbers); everything else - progress
#    and messages - goes to standard error, so scripts can parse standard output as it is.
#  - Exit codes are fixed (see $YumCliExit). "Not available" is never reported as "zero" or "healthy".
#  - Same code as the app: the health check, update check, Diagnostics report and RAM reclaim engine are the app's own
#    functions; nothing is re-implemented here. Actions keep every safety rule of the app and have --dry-run.
#  - Never waits for input, never opens a window, never asks Windows for administrator rights.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$YumCliSchema=1
$YumCliExit=[ordered]@{Ok=0;Failed=1;Usage=2;Partial=3;Unavailable=4;NeedsAdmin=5;Cancelled=6;Timeout=7;Busy=8}
try{ [Console]::OutputEncoding=New-Object Text.UTF8Encoding($false) }catch{}
$cliArgs=@($args | ForEach-Object { [string]$_ })

function Write-YumCliError { param([string]$Text) try{ [Console]::Error.WriteLine($Text) }catch{} }
function ConvertTo-YumCliTime { param($Value) if($null -eq $Value){ return $null }; try{ return ([datetime]$Value).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ',[Globalization.CultureInfo]::InvariantCulture) }catch{ return $null } }
function Write-YumCliResult {
    # One envelope for every command. Text mode prints $Text (already human-readable) instead.
    param([string]$Command,[int]$Code,$Data=$null,[string[]]$Unavailable=@(),[string[]]$Messages=@(),[string]$Text='')
    if($script:CliJson){
        $o=[ordered]@{schema=$YumCliSchema;command=$Command;ok=($Code -eq 0 -or $Code -eq 3);exitCode=$Code;generatedUtc=(ConvertTo-YumCliTime ([datetime]::UtcNow));data=$Data;unavailable=@($Unavailable);messages=@($Messages)}
        [Console]::Out.WriteLine((ConvertTo-Json -InputObject $o -Depth 10))
    } else {
        if($Text){ [Console]::Out.WriteLine($Text) }
        foreach($u in $Unavailable){ Write-YumCliError ('Not available: '+$u) }
        foreach($m in $Messages){ Write-YumCliError $m }
    }
    $script:CliCode=$Code
}
function Get-YumCliOption {
    param([string]$Name)
    $i=[array]::IndexOf([string[]]$cliArgs,$Name); if($i -lt 0){ return $null }
    if($i+1 -ge $cliArgs.Count -or ([string]$cliArgs[$i+1]).StartsWith('--')){ throw ('{0} needs a value.' -f $Name) }
    return [string]$cliArgs[$i+1]
}

$help=@'
YUMRAM command line (schema 1)

  yumram <command> [options]

Read-only:
  version                         YUMRAM version
  status                          Memory, CPU, whether YUMRAM is running, recording and last health check
  health [--last] [--offline]     Run the health check (about 20 s), or show the last one the app saved (--last)
  updates check [--apps]          Is there a newer YUMRAM? --apps: programs with updates (WinGet)
  diagnostics list                Incidents recorded by Diagnostics
  diagnostics export --out <file> [--overwrite] [--dry-run] [--no-hardware]
                                  The Diagnostics report (user name, profile folder and PC name replaced)
Action:
  reclaim quick|deep [--dry-run] [--timeout <s>]
                                  Free RAM from idle programs - the app's own engine and rules. --dry-run lists
                                  what would be trimmed and changes nothing. When YUMRAM is running it does the work.
Options:
  --json        One JSON document on standard output; messages go to standard error
  --help        This text

Exit codes: 0 done, 1 failed, 2 wrong arguments, 3 partly done (see "unavailable"), 4 not available on this PC,
            5 needs administrator rights, 6 cancelled, 7 timed out, 8 busy (YUMRAM is already doing it)
'@

$script:CliJson=($cliArgs -contains '--json')
$script:CliCode=0
$known=@('--json','--help','-h','/?','--last','--offline','--apps','--overwrite','--dry-run','--no-hardware','--out','--timeout')
$valueFlags=@('--out','--timeout')
$positional=New-Object System.Collections.Generic.List[string]
for($i=0;$i -lt $cliArgs.Count;$i++){
    $a=$cliArgs[$i]
    if($a.StartsWith('--') -or $a -in '-h','/?'){
        if($known -notcontains $a){ Write-YumCliResult -Command 'error' -Code $YumCliExit.Usage -Messages @(('Unknown option {0}. Try: yumram --help' -f $a)); exit $script:CliCode }
        if($valueFlags -contains $a){ $i++ }
        continue
    }
    $positional.Add($a.ToLowerInvariant())
}
$verb=$(if($positional.Count){$positional[0]}else{''}); $sub=$(if($positional.Count -gt 1){$positional[1]}else{''})
if($cliArgs -contains '--help' -or $cliArgs -contains '-h' -or $cliArgs -contains '/?' -or $verb -eq 'help'){
    if($script:CliJson){ Write-YumCliResult -Command 'help' -Code 0 -Data ([ordered]@{usage=$help;exitCodes=$YumCliExit}) } else { [Console]::Out.WriteLine($help) }
    exit 0
}
if(-not $verb){ Write-YumCliResult -Command 'error' -Code $YumCliExit.Usage -Messages @('No command given. Try: yumram --help'); exit $script:CliCode }
$verbs=@{version=@('');status=@('');health=@('');updates=@('check');diagnostics=@('list','export');reclaim=@('quick','deep')}
if(-not $verbs.ContainsKey($verb) -or ($verbs[$verb] -notcontains $sub) -or $positional.Count -gt 2){
    Write-YumCliResult -Command 'error' -Code $YumCliExit.Usage -Messages @(('Unknown command "{0}". Try: yumram --help' -f (($positional) -join ' ')))
    exit $script:CliCode
}

# ---- load YUMRAM (the same modules the app uses; no window is created)
$root=Split-Path -Parent $PSScriptRoot
$dataRoot=$root
try{ $marker=Join-Path $root 'install-root.txt'; if([IO.File]::Exists($marker)){ $d=([IO.File]::ReadAllText($marker)).Trim(); if($d -and [IO.Path]::IsPathRooted($d) -and [IO.Directory]::Exists($d)){ $dataRoot=[IO.Path]::GetFullPath($d).TrimEnd('\') } } }catch{}
$env:YUMRAM_DATA=$dataRoot
try{
    . (Join-Path $root 'App\Bootstrap.ps1')
    # The command line never writes settings (the running app owns config.json). 5.28.8 (QA): so it also leaves Setup's
    # privacy choices (install-choices.json) for the first run that saves them.
    $script:YumConfigNotSaved=$true
    function Save-YumConfig { return $true }
    [void](Initialize-YumConfig)
}catch{ Write-YumCliResult -Command $verb -Code $YumCliExit.Failed -Messages @('YUMRAM could not load: '+$_.Exception.Message); exit $script:CliCode }
$version=[string]$script:Yum.Config.Version
$isAdmin=$false; try{ $isAdmin=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) }catch{}
function Test-YumCliAppRunning { $m=$null; try{ if([System.Threading.Mutex]::TryOpenExisting('Local\YUMRAM-V5-SingleInstance',[ref]$m)){ $m.Dispose(); return $true } }catch{ return $true }; return $false }

try{
switch($verb){
    'version' {
        Write-YumCliResult -Command 'version' -Code 0 -Data ([ordered]@{version=$version;cliSchema=$YumCliSchema;powershell=[string]$PSVersionTable.PSVersion;windows=[string][Environment]::OSVersion.Version}) -Text ('YUMRAM {0} (command line schema {1})' -f $version,$YumCliSchema)
    }
    'status' {
        $un=@()
        $mem=$null; try{ $m=[YumDiagNative]::Memory(); if($null -ne $m){ $mem=[ordered]@{totalMB=[math]::Round($m[1],0);availableMB=[math]::Round($m[2],0);loadPercent=[int]$m[0];commitPercent=$(if($m[3] -gt 0){[math]::Round(100*($m[3]-$m[4])/$m[3],1)}else{$null})} } }catch{}
        if($null -eq $mem){ $un+='memory' }
        $cpu=$null; try{ [void](Get-YumLiveCpu); Start-Sleep -Milliseconds 500; $c=Get-YumLiveCpu; if($null -ne $c){ $cpu=[double]$c.Percent } }catch{}
        if($null -eq $cpu){ $un+='cpu' }
        $sess=$null; try{ $sess=Read-YumDiagJson 'diag-session.json' }catch{}
        $inc=@(); try{ $inc=@(Get-YumDiagIncidents) }catch{}
        $last30=@($inc | Where-Object { ([datetime]$_.FromUtc).ToUniversalTime() -ge [datetime]::UtcNow.AddDays(-30) }).Count
        $health=$null; try{ $h=Get-YumHealthLast; if($null -ne $h){ $health=[ordered]@{score=$h.Score;label=[string]$h.Label;checkedUtc=(ConvertTo-YumCliTime $h.Checked)} } }catch{}
        # 5.28.4 (GitHub #11): what protects this PC, read only (nothing is created or repaired from the command line).
        $prot=$null
        try{
            $tdDir=Join-Path ([string]$script:Yum.ConfigDirectory) 'threat-db'; $mf=Join-Path $tdDir 'yumram-threat-db.json'
            $td=[ordered]@{state='missing';version=$null;builtUtc=$null;ageDays=$null;lastKnownGood=[IO.Directory]::Exists($tdDir+'.previous')}
            if([IO.File]::Exists($mf)){ $ti=[IO.File]::ReadAllText($mf) | ConvertFrom-Json; $td.version=[string]$ti.Version; if($ti.PSObject.Properties['Built'] -and $ti.Built){ $b=[datetime]$ti.Built; $td.builtUtc=(ConvertTo-YumCliTime $b); $td.ageDays=[math]::Round(((Get-Date)-$b).TotalDays,1) }; $td.state=$(if($null -ne $td.ageDays -and $td.ageDays -gt 7){'old'}else{'current'}) }
            $cfg=$script:Yum.Config; $ls=$null
            if($cfg['OwnScanLast']){ $ls=[ordered]@{timeUtc=(ConvertTo-YumCliTime ([datetime]$cfg['OwnScanLast']));files=[int]$cfg['OwnScanFiles'];found=[int]$cfg['OwnScanFound']} }
            $prot=[ordered]@{threatDatabase=$td;lastScan=$ls;ransomwareGuardEnabled=($cfg['RansomGuard'] -ne $false)}
        }catch{ $un+='protection' }
        $running=Test-YumCliAppRunning
        $data=[ordered]@{version=$version;yumramRunning=$running;administrator=$isAdmin;memory=$mem;cpuPercent=$cpu
            diagnostics=[ordered]@{recordingEnabled=[bool](Get-YumDiagSettings).Enabled;lastHeartbeatUtc=$(if($sess){ConvertTo-YumCliTime $sess.Heartbeat}else{$null});incidentsLast30Days=$last30}
            lastHealthCheck=$health;protection=$prot}
        $txt=@(('YUMRAM {0} - {1}' -f $version,$(if($running){'running'}else{'not running'})))
        if($mem){ $txt+=('Memory: {0:N1} of {1:N1} GB free ({2} % in use, committed {3} %)' -f ($mem.availableMB/1024),($mem.totalMB/1024),$mem.loadPercent,$mem.commitPercent) }
        if($null -ne $cpu){ $txt+=('CPU: {0:N0} %' -f $cpu) }
        $txt+=('Diagnostics: recording {0}, {1} incident(s) in 30 days' -f $(if($data.diagnostics.recordingEnabled){'on'}else{'off'}),$last30)
        $txt+=$(if($health){ 'Last health check: {0} ({1}), {2}' -f $health.score,$health.label,$health.checkedUtc }else{ 'Last health check: none saved' })
        if($prot){ $td=$prot.threatDatabase; $txt+=$(if($td.state -eq 'missing'){'Threat database: not installed yet (open YUMRAM > Security > Update threat database)'}else{'Threat database: {0} ({1}, {2} days old{3})' -f $td.version,$td.state,$td.ageDays,$(if($td.lastKnownGood){', previous copy kept'}else{''})}); $txt+=$(if($prot.lastScan){'Last virus scan: {0}, {1:N0} files, {2} found' -f $prot.lastScan.timeUtc,$prot.lastScan.files,$prot.lastScan.found}else{'Last virus scan: none'}) }
        Write-YumCliResult -Command 'status' -Code $(if($un.Count){3}else{0}) -Data $data -Unavailable $un -Text ($txt -join "`r`n")
    }
    'health' {
        if($cliArgs -contains '--last'){
            $h=$null; try{ $h=Get-YumHealthLast }catch{}
            if($null -eq $h){ Write-YumCliResult -Command 'health' -Code $YumCliExit.Unavailable -Unavailable @('No health check saved yet. Run: yumram health'); break }
            # The app keeps only the summary of its last check (the items are re-checked each time).
            $g={ param($n) if($h.PSObject.Properties[$n]){ $h.$n }else{ $null } }
            $data=[ordered]@{score=(& $g 'Score');label=[string](& $g 'Label');checkedUtc=(ConvertTo-YumCliTime (& $g 'Checked'));problems=(& $g 'Bad');worthALook=(& $g 'Warning');updates=(& $g 'UpdatesCount');security=(& $g 'SecurityCount');items=$null}
            Write-YumCliResult -Command 'health' -Code 0 -Data $data -Text ('Last health check {0} ({1}) at {2}: {3} problem(s), {4} worth a look. Details: yumram health' -f $data.score,$data.label,$data.checkedUtc,[int]$data.problems,[int]$data.worthALook)
            break
        } else {
            Write-YumCliError 'Running the health check (about 20 seconds)...'
            $r=Get-YumHealthReport -Offline:($cliArgs -contains '--offline')
            $items=@($r.Items); $score=$r.Score; $label=[string]$r.Label; $checked=$r.Checked   # problems marked as known are already counted as the app counts them
        }
        $rows=@($items | ForEach-Object { [ordered]@{area=[string]$_.Area;name=[string]$_.Name;state=[string]$_.State;detail=(Protect-YumDiagText ([string]$_.Text));advice=[string]$_.Advice;knownProblem=$(if($_.PSObject.Properties['Known']){[bool]$_.Known}else{$false})} })
        $txt=@(('Health {0} ({1}) - {2} checks' -f $score,$label,$rows.Count))+@($rows | Where-Object { $_.state -in 'Bad','Warning' } | ForEach-Object { '  [{0}] {1}: {2}' -f $_.state,$_.area,$_.name })
        Write-YumCliResult -Command 'health' -Code 0 -Data ([ordered]@{score=$score;label=$label;checkedUtc=(ConvertTo-YumCliTime $checked);items=$rows}) -Text ($txt -join "`r`n")
    }
    'updates' {
        $un=@(); $msgs=@()
        $u=Get-YumUpdateInfo
        $self=[ordered]@{status=[string]$u.Status;current=[string]$u.Current;latest=[string]$u.Latest;pageUrl=[string]$u.PageUrl}
        if([string]$u.Status -eq 'Error'){ $un+=('YUMRAM update check: '+[string]$u.Message) }
        $apps=$null
        if($cliArgs -contains '--apps'){
            Write-YumCliError 'Asking WinGet for program updates...'
            try{
                $o=Get-YumOutdatedApps; $hl=@(Get-YumAppHolds)
                if(-not $o.Available -or ($o.PSObject.Properties['Readable'] -and -not [bool]$o.Readable)){ $un+=('Program updates (WinGet): '+[string]$o.Note) }
                else{
                    if($o.PSObject.Properties['Complete'] -and -not [bool]$o.Complete){ $un+=('Program updates (WinGet): '+[string]$o.Note) }   # 5.29.3 (Q-034): part of a list is never given out as the whole one
                    $apps=@(@($o.Apps) | ForEach-Object { $h=Get-YumAppHold -App $_ -Holds $hl; [ordered]@{name=[string]$_.Name;id=[string]$_.Id;source=[string]$_.Source;installed=[string]$_.Version;available=[string]$_.Available;held=$(if($h){[string]$h.Mode}else{$null});exactId=(-not [bool]$_.Truncated)} }) }
            }
            catch{ $un+=('Program updates (WinGet): '+$_.Exception.Message) }
        }
        $txt=@($(switch([string]$u.Status){ 'Available'{'A newer YUMRAM is available: {0} (you have {1})' -f $u.Latest,$u.Current } 'UpToDate'{'YUMRAM {0} is up to date' -f $u.Current } default{'YUMRAM update check: '+[string]$u.Message} }))
        if($null -ne $apps){ $txt+=('{0} program update(s)' -f $apps.Count); $txt+=@($apps | ForEach-Object { '  {0}  {1} -> {2}  ({3}{4}){5}' -f $_.name,$_.installed,$_.available,$_.id,$(if($_.source){', '+$_.source}else{''}),$(if($_.held){'  [on hold]'}else{''}) }) }
        $code=$(if($un.Count -and [string]$u.Status -eq 'Error' -and ($null -eq $apps -or -not ($cliArgs -contains '--apps'))){4}elseif($un.Count){3}else{0})
        Write-YumCliResult -Command 'updates check' -Code $code -Data ([ordered]@{yumram=$self;apps=$apps}) -Unavailable $un -Text ($txt -join "`r`n")
    }
    'diagnostics' {
        $inc=@(Get-YumDiagIncidents | Sort-Object { [datetime]$_.FromUtc } -Descending)
        if($sub -eq 'list'){
            $rows=@($inc | ForEach-Object { [ordered]@{id=[string]$_.Id;kind=[string]$_.Kind;title=[string]$_.Title;confidence=[string]$_.Confidence;fromUtc=(ConvertTo-YumCliTime $_.FromUtc);toUtc=(ConvertTo-YumCliTime $_.ToUtc);userReported=[string]$_.UserSymptom;summary=(Protect-YumDiagText ([string]$_.Summary))} })
            $txt=$(if($rows.Count){ ($rows | ForEach-Object { '{0}  {1} ({2})' -f $_.fromUtc,$_.title,$_.confidence }) -join "`r`n" }else{ 'No incidents recorded.' })
            Write-YumCliResult -Command 'diagnostics list' -Code 0 -Data ([ordered]@{incidents=$rows}) -Text $txt; break
        }
        $out=Get-YumCliOption '--out'
        if(-not $out){ Write-YumCliResult -Command 'diagnostics export' -Code $YumCliExit.Usage -Messages @('diagnostics export needs --out <file>.'); break }
        $full=$null; try{ $full=[IO.Path]::GetFullPath($out) }catch{ Write-YumCliResult -Command 'diagnostics export' -Code $YumCliExit.Usage -Messages @('That is not a valid file path.'); break }
        $dir=[IO.Path]::GetDirectoryName($full)
        if([IO.Directory]::Exists($full)){ Write-YumCliResult -Command 'diagnostics export' -Code $YumCliExit.Usage -Messages @('--out names a folder; give a file name.'); break }
        if(-not [IO.Directory]::Exists($dir)){ Write-YumCliResult -Command 'diagnostics export' -Code $YumCliExit.Usage -Messages @(('The folder {0} does not exist.' -f $dir)); break }
        if([IO.File]::Exists($full) -and -not ($cliArgs -contains '--overwrite')){ Write-YumCliResult -Command 'diagnostics export' -Code $YumCliExit.Usage -Messages @('The file already exists. Add --overwrite to replace it.'); break }
        $hw=$null; if(-not ($cliArgs -contains '--no-hardware')){ Write-YumCliError 'Reading the hardware list...'; try{ $hw=Get-YumDiagHardware }catch{} }
        $text=Get-YumDiagReportText -Incidents $inc -Hardware $hw
        $bytes=(New-Object Text.UTF8Encoding($true)).GetPreamble()+[Text.Encoding]::UTF8.GetBytes($text)
        $data=[ordered]@{path=$full;bytes=$bytes.Length;incidents=$inc.Count;hardware=($null -ne $hw);written=$false;redacted=$true}
        if($cliArgs -contains '--dry-run'){
            $data['preview']=$text
            Write-YumCliResult -Command 'diagnostics export' -Code 0 -Data $data -Text ("Dry run - nothing written. {0} would get {1:N0} bytes ({2} incident(s)):`r`n`r`n{3}" -f $full,$bytes.Length,$inc.Count,$text); break
        }
        # Atomic: a temporary file next to the target, then one rename (a half-written report never replaces a good one).
        $tmp=Join-Path $dir ('.yumram-export-{0}.tmp' -f [guid]::NewGuid().ToString('N'))
        try{
            [IO.File]::WriteAllBytes($tmp,$bytes)
            if([IO.File]::Exists($full)){ [IO.File]::Replace($tmp,$full,[NullString]::Value) }else{ [IO.File]::Move($tmp,$full) }
        }catch{ try{ if([IO.File]::Exists($tmp)){ [IO.File]::Delete($tmp) } }catch{}; Write-YumCliResult -Command 'diagnostics export' -Code $YumCliExit.Failed -Messages @('The report could not be written: '+$_.Exception.Message); break }
        $data.written=$true
        try{ Write-YumLog 'Command line: Diagnostics report exported.' }catch{}
        Write-YumCliResult -Command 'diagnostics export' -Code 0 -Data $data -Text ('Saved {0} ({1} incident(s)). User name, profile folder and PC name are replaced.' -f $full,$inc.Count)
    }
    'reclaim' {
        $mode=$(if($sub -eq 'deep'){'Deep'}else{'Quick'})
        $timeout=60; $tv=Get-YumCliOption '--timeout'; if($tv){ $n=0; if(-not [int]::TryParse($tv,[ref]$n) -or $n -lt 5 -or $n -gt 600){ Write-YumCliResult -Command ('reclaim '+$sub) -Code $YumCliExit.Usage -Messages @('--timeout is a number of seconds from 5 to 600.'); break }; $timeout=$n }
        if($cliArgs -contains '--dry-run'){
            # The real engine with its two acting calls swapped for recorders: the same candidates, the same checks,
            # nothing trimmed, nothing learned.
            $real=$script:YumReclaimApi; $api=$real.Clone()
            $api.Trim={ param($Process,[int64]$ReduceBytes) [pscustomobject]@{Success=$false;Reduced=0;Reason=('DRYRUN|{0}' -f [math]::Round($ReduceBytes/1MB,0))} }
            $api.Empty={ param($Process) [pscustomobject]@{Success=$false;Reduced=0;Reason=('DRYRUN|{0}' -f [math]::Round([int64]$Process.WorkingSet64/1MB,0))} }
            $script:YumReclaimApi=$api
            try{ Write-YumCliError 'Checking which programs are idle right now (about a second)...'; $pp=Invoke-YumReclaimProcessPass -Mode $mode -MinimumWorkingSetMB ([int]$script:Yum.Config.ReclaimMinimumWorkingSetMB) }
            finally{ $script:YumReclaimApi=$real }
            $would=@(); $left=@()
            foreach($r in @($pp.Rows)){
                if([string]$r.Reason -like 'DRYRUN|*'){ $would+=[ordered]@{pid=[int]$r.PID;process=[string]$r.Process;workingSetMB=$r.BeforeMB;wouldTrimMB=[double]([string]$r.Reason).Split('|')[1];action=[string]$r.Action} }
                else{ $left+=[ordered]@{pid=$r.PID;process=[string]$r.Process;reason=[string]$r.Reason} }
            }
            $areas=@()
            if([bool]$script:Yum.Config.ReclaimLowPriorityStandby){ $areas+='Old cache (low priority standby)' }
            if($(if($script:Yum.Config.Contains('ReclaimSystemFileCache')){[bool]$script:Yum.Config['ReclaimSystemFileCache']}else{$true})){ $areas+='File cache (when memory is low)' }
            if([bool]$script:Yum.Config.ReclaimModifiedPageList){ $areas+='Changes waiting to be saved (when memory is low)' }
            if($mode -eq 'Deep' -and [bool]$script:Yum.Config.ReclaimStandbyList){ $areas+='Standby cache (not while a game runs)' }
            if($mode -eq 'Deep' -and [bool]$script:Yum.Config.ReclaimSystemWorkingSet){ $areas+='Every program''s memory once (not while a game runs)' }
            $txt=@(('Dry run, {0}: {1} program(s) would be trimmed, about {2:N0} MB; {3} left alone. Nothing was changed.' -f $mode,$would.Count,(($would | ForEach-Object { $_.wouldTrimMB } | Measure-Object -Sum).Sum+0),$left.Count))
            $txt+=@($would | ForEach-Object { '  trim  {0,-28} {1,6:N0} MB of {2:N0}' -f $_.process,$_.wouldTrimMB,$_.workingSetMB })
            $txt+=@($left | ForEach-Object { '  keep  {0,-28} {1}' -f $_.process,$_.reason })
            if($areas.Count){ $txt+=('Memory areas that may also be cleared{0}: {1}' -f $(if($isAdmin){''}else{' (needs administrator)'}),($areas -join '; ')) }
            Write-YumCliResult -Command ('reclaim '+$sub) -Code 0 -Data ([ordered]@{mode=$mode;dryRun=$true;wouldTrim=$would;leftAlone=$left;memoryAreas=$areas;administrator=$isAdmin}) -Text ($txt -join "`r`n")
            break
        }
        if(Test-YumCliAppRunning){
            # YUMRAM is running: it does the work on its own worker (no second engine competing with it).
            $id=[guid]::NewGuid().ToString('N')
            $req=Join-Path $script:Yum.ConfigDirectory 'cli-request.json'; $res=Join-Path $script:Yum.ConfigDirectory 'cli-result.json'
            try{ if([IO.File]::Exists($res)){ [IO.File]::Delete($res) } }catch{}
            [IO.File]::WriteAllText($req,(ConvertTo-Json -InputObject ([ordered]@{schema=1;id=$id;verb='reclaim';mode=$mode;requestedUtc=(ConvertTo-YumCliTime ([datetime]::UtcNow))})),(New-Object Text.UTF8Encoding($false)))
            Write-YumCliError ('YUMRAM is running - asked it to run {0} RAM reclaim...' -f $mode)
            $sw=[Diagnostics.Stopwatch]::StartNew(); $got=$null
            while($sw.Elapsed.TotalSeconds -lt $timeout){
                Start-Sleep -Milliseconds 250
                try{ if([IO.File]::Exists($res)){ $j=[IO.File]::ReadAllText($res) | ConvertFrom-Json; if([string]$j.id -eq $id){ $got=$j; break } } }catch{}
            }
            if($null -eq $got){ try{ if([IO.File]::Exists($req)){ [IO.File]::Delete($req) } }catch{}; Write-YumCliResult -Command ('reclaim '+$sub) -Code $YumCliExit.Timeout -Messages @(('YUMRAM did not finish within {0} s.' -f $timeout)); break }
            try{ [IO.File]::Delete($res) }catch{}
            $code=switch([string]$got.status){ 'done'{0} 'busy'{8} default{1} }
            Write-YumCliResult -Command ('reclaim '+$sub) -Code $code -Data ([ordered]@{mode=$mode;dryRun=$false;handledBy='running YUMRAM';summary=[string]$got.summary;availableBeforeGB=$got.availableBeforeGB;availableAfterGB=$got.availableAfterGB;programsTrimmed=$got.programsTrimmed}) -Text ([string]$got.summary) -Messages $(if($code -eq 8){@('YUMRAM is already freeing RAM.')}else{@()})
            break
        }
        Write-YumCliError ('Running {0} RAM reclaim...' -f $mode)
        $r=Invoke-YumMemoryReclaim -Mode $mode -Force   # the same call as the Free RAM buttons
        if($r.PSObject.Properties['Skipped'] -and [bool]$r.Skipped){ Write-YumCliResult -Command ('reclaim '+$sub) -Code $YumCliExit.Busy -Messages @([string]$r.Reason); break }
        $rows=@($r.Rows); $trimmed=@($rows | Where-Object { $_.Type -eq 'Process' -and $_.Result -eq 'Completed' }).Count
        $areaFail=@($rows | Where-Object { $_.Type -eq 'Memory Area' -and $_.Result -ne 'Completed' -and $_.Result -ne 'Skipped' })
        $un=@(); if($areaFail.Count -and -not $isAdmin){ $un+='Memory areas (standby, file cache, modified list) need administrator rights.' }
        $data=[ordered]@{mode=$mode;dryRun=$false;handledBy='command line';summary=[string]$r.Summary;availableBeforeGB=[math]::Round([double]$r.Before.AvailableGB,2);availableAfterGB=[math]::Round([double]$r.After.AvailableGB,2);programsTrimmed=$trimmed
            rows=@($rows | ForEach-Object { [ordered]@{type=[string]$_.Type;process=[string]$_.Process;result=[string]$_.Result;reducedMB=$_.ReducedMB;reason=[string]$_.Reason} })}
        try{ Write-YumLog ('Command line: {0} RAM reclaim - {1}' -f $mode,[string]$r.Summary) }catch{}
        Write-YumCliResult -Command ('reclaim '+$sub) -Code $(if($un.Count){3}elseif([bool]$r.Success){0}else{1}) -Data $data -Unavailable $un -Text ([string]$r.Summary)
    }
}
}catch{
    Write-YumCliResult -Command ($verb+$(if($sub){' '+$sub}else{''})) -Code $YumCliExit.Failed -Messages @($_.Exception.Message)
}
exit $script:CliCode
