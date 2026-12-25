#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# D-041 (CEO, 5.29.3): promises on the screen that no other test proved. Tests\promises.txt names this test next to each.
#  1  "YUMRAM only asks them and never forces them to close": a listed background program that doesn't close stays open; the list is the
#     four programs the switch names
#  2  "It doesn't ask while it sees a game running, or in the mode Safe": whole cleanup passes with the switch on
#  3  "Crash dump files are listed by name only - never included", and "Nothing is sent" from the problem report
#  4  "Only files older than 10 days, so an update in progress is never touched"
#  5  "YUMRAM only picks a plan Windows already has; it never changes the plans themselves"
#  6  "only on mains power, never while you play" for the weekly quick scan
# Stand-ins and a throwaway folder only.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path ([IO.Path]::GetFullPath($env:TEMP)) ('yum-kept-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp | Out-Null
$windir=$env:WINDIR; $p=$null
try{
    # ---- 1
    $p=Start-Process -FilePath (Join-Path $windir 'System32\cmd.exe') -ArgumentList '/c','pause' -WindowStyle Hidden -PassThru
    $null=$p.Handle; Start-Sleep -Milliseconds 700
    function Get-YumOptionalBackgroundProcesses { @('cmd') }
    $script:Yum.Config.ProtectedProcesses=@()
    $r=Invoke-YumStopOptionalBackgroundProcess -Process $p
    Assert-That (-not $r.Success -and $r.Reason -match 'did not exit') ('A program that does not close is reported as still open: {0}' -f $r.Reason)
    Start-Sleep -Milliseconds 300; $p.Refresh(); Assert-That (-not $p.HasExited) 'It was asked, not killed.'
    $script:Yum.Config.ProtectedProcesses=@('cmd'); $r=Invoke-YumStopOptionalBackgroundProcess -Process $p
    Assert-That (-not $r.Success -and $r.Reason -eq 'Protected process') 'A protected program is not even asked.'
    Assert-That ([string]${function:Invoke-YumStopOptionalBackgroundProcess} -match 'CloseMainWindow' -and [string]${function:Invoke-YumStopOptionalBackgroundProcess} -notmatch '(?i)\.Kill\(|Stop-Process|taskkill|TerminateProcess') 'Nothing in it can force a program to close.'
    $def=[IO.File]::ReadAllText((Join-Path $repo 'Config\default-config.json')) | ConvertFrom-Json
    Assert-That ((@($def.OptionalBackgroundProcesses) -join ',') -eq 'Widgets,GameBarFTServer,SteamWebHelper,EpicWebHelper') 'The list is the four programs the switch names.'
    $x=[IO.File]::ReadAllText((Join-Path $repo 'UI\Xaml\Settings.xaml')); Assert-That ($x.Contains('Windows Widgets, the Xbox Game Bar helper, and the web helpers of Steam and Epic Games.') -and $x -notmatch '(?i)you approved|approved optional background') 'The switch names them, and says nothing of approving.'

    # ---- 2
    $script:Yum.Config.Mode='Safe'; $m=Get-YumModeProfile; $g=Get-YumGamingCleanupProfile -BaseProfile $m
    foreach($x in $m,$g){ Assert-That ([int]$x.OptionalApps -eq 0 -and [int]$x.OptionalServices -eq 0) ('{0}: no optional app or service is closed.' -f $x.Name) }
    # Whole passes. The program, its answer and the memory are stand-ins; nothing on this PC is touched.
    $mem=[pscustomobject]@{TotalBytes=[uint64]16GB;AvailableBytes=[uint64]3GB;UsedBytes=[uint64]13GB;TotalGB=16.0;UsedGB=13.0;AvailableGB=3.0;UsedPercent=81.0}
    function Get-YumMemoryTelemetry { $mem }
    function Get-YumCandidateProcesses { param($ForegroundPid,$GamePid,$Mode) @() }
    function Get-YumOptionalBackgroundProcessCandidates { param($ForegroundPid,$GamePid) @([pscustomobject]@{Process=[pscustomobject]@{Id=9001;ProcessName='Widgets'};WorkingSet=[int64]200MB;CPU=0.0;Reason='made up'}) }
    $script:Asked=0; function Invoke-YumStopOptionalBackgroundProcess { param($Process) $script:Asked++; [pscustomobject]@{Success=$false;Reason='made up'} }
    $script:Yum.Config.MinimumAvailableGB=4.0; $script:Yum.Config.EnableOptionalBackgroundCleanup=$true
    $none=[pscustomobject]@{ProcessId=0;ProcessName=$null;Detected=$false;QuietPid=0}
    $game=[pscustomobject]@{ProcessId=9100;ProcessName='made-up-game';Detected=$true;QuietPid=0}
    $quiet=[pscustomobject]@{ProcessId=0;ProcessName=$null;Detected=$false;QuietPid=9100}   # game detection turned off in Settings
    foreach($c in @(
        # the switch, mode, game, Safe button, asked
        @($true,'Balanced',$none,$false,$true),@($true,'Aggressive',$none,$false,$true),
        @($true,'Balanced',$game,$false,$false),@($true,'Aggressive',$game,$false,$false),@($true,'Balanced',$quiet,$false,$false),@($true,'Aggressive',$quiet,$false,$false),
        @($true,'Safe',$none,$false,$false),@($true,'Safe',$game,$false,$false),@($true,'Aggressive',$none,$true,$false),
        @($false,'Balanced',$none,$false,$false),@($false,'Aggressive',$none,$false,$false))){
        $script:Yum.Config.AutoCloseOptionalApps=[bool]$c[0]; $script:Yum.Config.Mode=[string]$c[1]; $script:Asked=0
        Update-YumSnapshot -Changes @{Memory=$mem;CPU=5.0;GPU3D=0.0;ForegroundProcessId=0;Game=$c[2]} -CoreTelemetry
        $r=Invoke-YumCleanupCore -Force -SafeOnly:([bool]$c[3])
        Assert-That ([bool]$r.Success -and ($script:Asked -gt 0) -eq [bool]$c[4]) ('Switch {0}, mode {1}, game {2}, Safe only {3}: asked {4} times ({5})' -f $c[0],$c[1],[Math]::Max([int]$c[2].ProcessId,[int]$c[2].QuietPid),$c[3],$script:Asked,$r.Reason)
    }
    foreach($m in 'Safe','Aggressive'){ Assert-That ((Get-YumModeHelpText -Mode $m) -notmatch '(?i)approved|optional') ('The words about the mode {0}.' -f $m) }

    # ---- 3: a made-up Windows folder with a dump whose content must not come back
    New-Item -ItemType Directory -Path (Join-Path $tmp 'Minidump') | Out-Null
    [IO.File]::WriteAllText((Join-Path $tmp 'Minidump\122226-1.dmp'),'SECRET-IN-THE-DUMP'); [IO.File]::WriteAllText((Join-Path $tmp 'MEMORY.DMP'),'SECRET-IN-THE-DUMP')
    $env:WINDIR=$tmp; try{ $d=Get-YumDiagDumps -StartUtc ([datetime]::UtcNow.AddHours(-1)) -EndUtc ([datetime]::UtcNow.AddHours(1)) }finally{ $env:WINDIR=$windir }
    $names=@($d.Rows | ForEach-Object { [IO.Path]::GetFileName([string]$_.Path) } | Sort-Object)
    Assert-That (($names -join ',') -eq '122226-1.dmp,MEMORY.DMP') ('Both dumps are found: {0}' -f ($names -join ','))
    Assert-That ((ConvertTo-Json -InputObject @($d.Rows) -Depth 4) -notmatch 'SECRET') 'Nothing of what is in a dump is read.'
    foreach($x in @($d.Rows)){ $f=(@($x.PSObject.Properties | ForEach-Object { $_.Name } | Sort-Object) -join ','); Assert-That ($f -eq 'Path,SizeMB,TimeUtc') ('Only name, time and size: {0}' -f $f) }
    $files=@(Get-ChildItem -Path (Join-Path $repo 'Core\Diagnostics.ps1'),(Join-Path $repo 'UI\Diagnost*.ps1')); Assert-That ($files.Count -ge 2) 'The problem report''s files are found.'
    foreach($x in $files){ Assert-That ([IO.File]::ReadAllText($x.FullName) -notmatch '(?i)Invoke-WebRequest|Invoke-RestMethod|WebClient|HttpWebRequest|HttpClient|UploadString|UploadData|TcpClient|Send-MailMessage') ('{0} has nothing that sends.' -f $x.Name) }

    # ---- 4
    $u=@(Get-YumDiskJunkCategories | Where-Object { $_.Key -eq 'Update' }); Assert-That ($u.Count -eq 1 -and [double]$u[0].MinAgeHours -ge 240) 'Windows Update downloads: only files older than 10 days.'

    # ---- 5: the only thing Windows is asked to change is which plan is in use
    $t=[IO.File]::ReadAllText((Join-Path $repo 'Core\GamePower.ps1')); $calls=@([regex]::Matches($t,'extern\s+\w+\s+(Power\w+)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
    Assert-That ($calls -contains 'PowerSetActiveScheme') 'The plan is switched with Windows'' own call.'
    Assert-That (@($calls | Where-Object { $_ -match '^Power(Write|Delete|Duplicate|Import|Restore|Replace|Create)' }).Count -eq 0 -and $t -notmatch '(?i)powercfg') ('No call that changes a plan: {0}' -f ($calls -join ', '))

    # ---- 6
    $s=[IO.File]::ReadAllText((Join-Path $repo 'UI\SecurityPage.ps1')); $i=$s.IndexOf("if(`$script:Yum.Config['ClamWeeklyScan'] -eq `$true){"); Assert-That ($i -gt 0) 'The weekly scan is found.'
    $w=$s.Substring($i,2600); $if=$w.IndexOf('TotalDays -ge 7'); $go=$w.IndexOf("& `$start 'weekly'")
    Assert-That ($if -gt 0 -and $go -gt $if -and $w.Substring($if,$go-$if) -match '-and \$onPower -and -not \$gaming\)\{') 'It starts only after a week, on mains power, with no game running.'
    Assert-That ($w -match 'PowerLineStatus -ne ''Offline''' -and $w -match '\$gaming=\(\(Get-YumGamePidToProtect') 'Mains power and the game are read from Windows and from YUMRAM''s game detection.'
    Write-Host 'PASS: PromisesKeptTest'
}finally{
    $env:WINDIR=$windir; if($null -ne $p -and -not $p.HasExited){ try{ $p.Kill() }catch{} }
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
