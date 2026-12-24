#requires -Version 5.1
# One-off check, GitHub's test machines only, never merged (lines 3 and 31): one of 620 starts of the test build stood still
# after the line about the shortcut. Starts YUMRAM many times; a start whose window clock doesn't run is written down with what
# each thread was waiting for. Nothing in YUMRAM is changed.
param([string]$Setup,[string]$Out,[int]$Minutes=50,[int]$Busy=0)
$ErrorActionPreference='Stop'
if(-not $env:GITHUB_ACTIONS){ throw 'GitHub''s machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$logFile=Join-Path $Out 'starts.txt'
function Say([string]$t){ $l=('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'),$t); Write-Host $l; Add-Content -LiteralPath $logFile -Value $l -Encoding UTF8 }

# ---- the reader (Microsoft's own library from nuget.org, one fixed version)
$lib=Join-Path $Out 'lib'; New-Item -ItemType Directory $lib -Force | Out-Null
[Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
$z=Join-Path $lib 'reader.zip'; (New-Object Net.WebClient).DownloadFile('https://www.nuget.org/api/v2/package/Microsoft.Diagnostics.Runtime/1.1.142101',$z)
Say ('reader library SHA-256 {0}' -f (Get-FileHash -LiteralPath $z).Hash); Expand-Archive -LiteralPath $z -DestinationPath (Join-Path $lib 'x') -Force
$dll=@(Get-ChildItem (Join-Path $lib 'x\lib') -Recurse -Filter 'Microsoft.Diagnostics.Runtime.dll' | Where-Object { $_.Directory.Name -match '^net4' })[0]
if(-not $dll){ $dll=@(Get-ChildItem (Join-Path $lib 'x\lib') -Recurse -Filter 'Microsoft.Diagnostics.Runtime.dll')[0] }
$bin=Join-Path $lib 'bin'; New-Item -ItemType Directory $bin -Force | Out-Null; Copy-Item $dll.FullName $bin; $tool=Join-Path $bin 'StartThreads.exe'
$csc=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
& $csc /nologo /platform:x64 "/out:$tool" "/reference:$bin\Microsoft.Diagnostics.Runtime.dll" /reference:System.Core.dll (Join-Path $PSScriptRoot 'StartThreads.cs'); if($LASTEXITCODE){ throw 'the reader was not built' }

# ---- YUMRAM as people have it
$dir=Join-Path $Out 'YUMRAM'
$p=Start-Process -FilePath $Setup -ArgumentList '/S',"/D=$dir",'/NoLaunch' -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish' }; Say "setup ended with $($p.ExitCode)"
$log=Join-Path $dir 'YUMRAM.log'
$mine={ @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='YUMRAM.exe'" | Where-Object { $_.ProcessId -ne $PID -and ([string]$_.CommandLine).Contains($dir) }) }
$text={ try{ $fs=New-Object IO.FileStream($log,'Open','Read','ReadWrite,Delete'); try{ (New-Object IO.StreamReader($fs)).ReadToEnd() }finally{ $fs.Dispose() } }catch{ '' } }
$hogs=@(); for($i=0;$i -lt $Busy;$i++){ $hogs+=Start-Process powershell.exe -ArgumentList '-NoProfile','-Command','while($true){}' -WindowStyle Hidden -PassThru }
Say ('processors {0}; busy helpers {1}' -f [Environment]::ProcessorCount,$Busy)

# The YUMRAM from the start before lets its lock go as its last step. A start made before that only asks the old one to show its
# window and ends, so each start waits for the lock; such a start is counted by itself, not as one that stood still.
$lockGone={ $m=$null; try{ if([Threading.Mutex]::TryOpenExisting('Local\YUMRAM-V5-SingleInstance',[ref]$m)){ $m.Dispose(); return $false } }catch{ return $false }; return $true }
$all=[Diagnostics.Stopwatch]::StartNew(); $n=0; $stuck=0; $early=0; $slow=New-Object System.Collections.Generic.List[int]
while($all.Elapsed.TotalMinutes -lt $Minutes -and $stuck -lt 3){
    $lw=[Diagnostics.Stopwatch]::StartNew(); while(-not (& $lockGone) -and $lw.Elapsed.TotalSeconds -lt 60){ Start-Sleep -Milliseconds 300 }
    if($lw.Elapsed.TotalSeconds -ge 2){ Say ('before start {0}: the lock of the YUMRAM before was there for {1:N1} s more{2}' -f ($n+1),$lw.Elapsed.TotalSeconds,$(if(& $lockGone){''}else{' and is still there'})) }
    $n++; try{ if([IO.File]::Exists($log)){ [IO.File]::Delete($log) } }catch{}
    $sw=[Diagnostics.Stopwatch]::StartNew(); Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir | Out-Null
    # The first two lines are written from turns of the window's clock, so one of them means that the start got through. The
    # "Start check" line comes from another thread and counts only when it says that the clock had turns.
    $alive=$false; while($sw.Elapsed.TotalSeconds -lt 75){ Start-Sleep -Milliseconds 500; if((& $text) -match 'Real-time file check on|Ransomware guard on|timer had [1-9][0-9.,]* turns'){ $alive=$true; break } }
    $ids=@(& $mine | ForEach-Object { [int]$_.ProcessId })
    $slow.Add([int]$sw.Elapsed.TotalSeconds)
    if($n -eq 1){ foreach($pr in @(& $mine | Where-Object { $_.Name -eq 'powershell.exe' })){ $old=$ErrorActionPreference; $ErrorActionPreference='Continue'; $h=@(& $tool $pr.ProcessId 2>&1 | ForEach-Object { [string]$_ }); $ErrorActionPreference=$old; Say ('the reader on a healthy start: {0} lines' -f $h.Count); foreach($l in ($h | Select-Object -First 60)){ Write-Host "  H $l" } } }
    if($n -eq 1){ Say 'the first start, its whole log:'; foreach($l in @((& $text) -split "`r?`n")){ if($l){ Say "    $l" } } }
    if(-not $alive -and (& $text) -match 'YUMRAM is already running'){
        $early++; Say ("start ${n}: the YUMRAM before still had the lock (counted by itself, not as stuck). Its log:"); foreach($l in @((& $text) -split "`r?`n")){ if($l){ Say "    $l" } }
    }elseif(-not $alive){
        $stuck++; Say ("STUCK start ${n}: no turn of the window's clock in 75 s. Its log:"); foreach($l in @((& $text) -split "`r?`n")){ if($l){ Say "    $l" } }
        foreach($pr in @(& $mine)){
            Say ('process {0} {1}' -f $pr.ProcessId,$pr.Name)
            if($pr.Name -eq 'powershell.exe'){ foreach($round in 1,2){ $f=Join-Path $Out "threads-$n-$round.txt"; $old=$ErrorActionPreference; $ErrorActionPreference='Continue'; & $tool $pr.ProcessId *> $f; $ErrorActionPreference=$old
                    if($round -eq 1){ foreach($l in @(Get-Content -LiteralPath $f)){ Write-Host "  T $l" } }; Start-Sleep 5 } }
        }
    }
    foreach($pr in @(& $mine)){ try{ [void](Get-Process -Id $pr.ProcessId -ErrorAction Stop).CloseMainWindow() }catch{} }
    $w=[Diagnostics.Stopwatch]::StartNew(); while(@(& $mine).Count -and $w.Elapsed.TotalSeconds -lt 12){ Start-Sleep -Milliseconds 400 }
    foreach($pr in @(& $mine)){ try{ Stop-Process -Id $pr.ProcessId -Force -ErrorAction Stop }catch{} }
    $w=[Diagnostics.Stopwatch]::StartNew(); while(@($ids | Where-Object { Get-Process -Id $_ -ErrorAction SilentlyContinue }).Count -and $w.Elapsed.TotalSeconds -lt 20){ Start-Sleep -Milliseconds 300 }
    if($n % 20 -eq 0){ Say ('{0} starts, {1} stuck, {2} with the lock still there; seconds until alive: median {3}, longest {4}' -f $n,$stuck,$early,@($slow | Sort-Object)[[int]($slow.Count/2)],($slow | Measure-Object -Maximum).Maximum) }
}
foreach($h in $hogs){ try{ $h.Kill() }catch{} }
Say ('SUMMARY: {0} starts, {1} stuck, {2} with the lock of the YUMRAM before still there.' -f $n,$stuck,$early)
[Environment]::Exit($(if($stuck){1}else{0}))
