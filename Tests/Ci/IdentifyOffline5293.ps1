#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# D-041, D-046 (CEO, 5.29.3): identifying programs with "Look up unknown programs online" off, as it comes, goes nowhere online.
# GITHUB'S MACHINES ONLY. Fails when, while YUMRAM identifies programs, an internet name is looked up by YUMRAM or a program it
# starts, or when winget is started. Source of the names: Windows' own DNS client log. Only names of public hosts are printed.
# Controls: a look-up of example.com must be seen, and so must winget when it is started on purpose.
param([Parameter(Mandatory=$true)][string]$Repo,[Parameter(Mandatory=$true)][string]$Out)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only: this test switches a Windows log on.' }
[void][IO.Directory]::CreateDirectory($Out); $lines=New-Object Collections.Generic.List[string]; $script:Fail=0
function Say([string]$T){ $x=('{0:HH:mm:ss} {1}' -f (Get-Date),$T); $lines.Add($x); Write-Host $x }
function Check([bool]$Ok,[string]$What,[string]$Detail){ if(-not $Ok){ $script:Fail++ }; Say ('{0} {1}   {2}' -f $(if($Ok){'PASS'}else{'FAIL'}),$What,$Detail) }
$log='Microsoft-Windows-DNS-Client/Operational'; $script:Names=@{}; $winget='^(winget|WindowsPackageManagerServer|AppInstaller\w*)$'
function Get-Asked([datetime]$From){
    # host name + program, from the log's "query called" lines (3006). A program that has ended is known from $script:Names.
    $r=New-Object Collections.Generic.List[string]
    foreach($e in @(Get-WinEvent -FilterHashtable @{LogName=$log;Id=3006;StartTime=$From} -ErrorAction SilentlyContinue)){
        $x=[xml]$e.ToXml(); $q=[string]($x.Event.EventData.Data | Where-Object { $_.Name -eq 'QueryName' } | ForEach-Object { $_.'#text' } | Select-Object -First 1)
        $id=[int]$e.ProcessId; $n=if($script:Names.ContainsKey($id)){ $script:Names[$id] }else{ 'process no longer running' }
        if($q){ $r.Add(('{0} <- {1}' -f $q,$n)) }
    }
    return ,@($r | Sort-Object -Unique)
}
function Watch-While([scriptblock]$Do,[string]$What){
    # The program names are collected by a second PowerShell in this process while the work runs.
    ipconfig.exe /flushdns | Out-Null; Start-Sleep -Milliseconds 500
    $was=@([Diagnostics.Process]::GetProcesses() | ForEach-Object { $_.Id })
    $box=[hashtable]::Synchronized(@{Stop=$false;Names=@{}})
    $ps=[powershell]::Create(); [void]$ps.AddScript({ param($b) while(-not $b.Stop){ foreach($p in [Diagnostics.Process]::GetProcesses()){ $b.Names[$p.Id]=$p.ProcessName; $p.Dispose() }; Start-Sleep -Milliseconds 40 } }).AddArgument($box); $h=$ps.BeginInvoke()
    $from=Get-Date; $value=$null
    try{ $value=& $Do }finally{ Start-Sleep -Seconds 2; $box.Stop=$true; try{ [void]$ps.EndInvoke($h) }catch{}; $ps.Dispose() }
    foreach($k in @($box.Names.Keys)){ $script:Names[[int]$k]=[string]$box.Names[$k] }
    $started=@($box.Names.Keys | Where-Object { $was -notcontains [int]$_ } | ForEach-Object { [string]$box.Names[$_] } | Sort-Object -Unique)
    $asked=Get-Asked $from; Say ('{0}: {1:N1} s; names looked up {2}; programs started on the machine meanwhile: {3}' -f $What,((Get-Date)-$from).TotalSeconds,$asked.Count,($started -join ', ')); foreach($n in $asked){ Say ('    {0}' -f $n) }
    return [pscustomobject]@{Value=$value;Asked=$asked;Winget=@($started | Where-Object { $_ -match $winget })}
}
try{
    Say ('Machine: {0}' -f (Get-CimInstance Win32_OperatingSystem).Caption)
    $null=wevtutil.exe sl $log /e:true /q:true; if($LASTEXITCODE){ throw 'the DNS log could not be switched on' }
    $c=Watch-While { Resolve-DnsName -Name 'example.com' -Type A -DnsOnly -ErrorAction SilentlyContinue | Out-Null } 'control: one look-up of example.com'
    Check (@($c.Asked | Where-Object { $_ -match '^example\.com <- powershell$' }).Count -eq 1) 'control: a look-up of this process is seen' ''
    $w=Get-Command winget.exe -ErrorAction SilentlyContinue
    if($w){ $c=Watch-While { & $w.Source list --accept-source-agreements --disable-interactivity 2>$null | Out-Null } 'control: winget started on purpose'; Check ($c.Winget.Count -gt 0) 'control: a start of winget is seen' '' }else{ Say 'winget is not on this machine: that a start of it would be seen is NOT TESTED here' }

    $Repo=(Resolve-Path -LiteralPath $Repo).Path; . (Join-Path $Repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false; . (Join-Path $Repo 'Core\Research.ps1')   # the look-up, as the page's worker loads it
    $data=Join-Path $Out 'data'; [void][IO.Directory]::CreateDirectory($data); $script:Yum.ConfigDirectory=$data
    if([bool]$script:Yum.Config.EnableOnlineResearch){ throw 'the switch must be off here' }
    $scan=Watch-While { Invoke-YumNewSystemScan -MaxItems 80 } 'the list of programs'
    $rec=@($scan.Value.Records); Check ($rec.Count -ge 20) 'programs found' ([string]$rec.Count)
    $look=Watch-While { Invoke-YumResearch -Records @($rec | Select-Object -First 60) -RunId ([guid]::NewGuid().ToString('N')) -ForceFreshResearch } 'the look-up itself, up to 60 programs'
    $done=@($look.Value.Records); Check ($done.Count -ge 20) 'the look-up answered' ('{0} programs, {1} not identified' -f $done.Count,$look.Value.UnknownCount)
    # Q-137: a part of nearly every Windows PC must not say "Careful". This test compares no other answers.
    $all=@((Invoke-YumNewSystemScan -MaxItems 500).Records | Where-Object { [string]$_.Name -eq 'Microsoft Edge WebView2 Runtime' } | Select-Object -First 1)
    if($all.Count){ $was=('maker in Windows'' list: {0}; folder there: {1}' -f [string]$all[0].Publisher,[bool][string]$all[0].Path); $wv=@((Invoke-YumResearch -Records $all -RunId ([guid]::NewGuid().ToString('N')) -ForceFreshResearch).Records)[0]; $tag=(Get-YumRecordAdvice -Record $wv).Label
        Check ($tag -eq 'Keep') 'WebView2 is known and not "Careful"' ('label {0}; {1}; {2}' -f $tag,$was,[string]$wv.ResearchReason) }
    else{ Say 'NOT TESTED: WebView2 is not among the programs found on this machine' }
    $own=@(@($scan.Asked)+@($look.Asked) | Where-Object { $_ -match '<- (winget|WindowsPackageManagerServer|powershell|process no longer running|AppInstaller\w*)$' } | Sort-Object -Unique)
    Check ($own.Count -eq 0) 'switch off: identifying programs looks up no internet name' ($own -join '; ')
    Check (@($scan.Winget).Count+@($look.Winget).Count -eq 0) 'identifying programs starts no winget' ''
}catch{ Check $false 'the test ran to its end' $_.Exception.Message }
Say ('IdentifyOffline5293: {0} check(s) failed.' -f $script:Fail); [IO.File]::WriteAllLines((Join-Path $Out 'result.txt'),$lines)
if($script:Fail){ exit 1 }; exit 0
