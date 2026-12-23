#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# D-041 (CEO, 5.29.3): "Identify my programs ... identifies every program on this PC, offline."
# GITHUB'S MACHINES ONLY. Measures which internet names are looked up while YUMRAM identifies programs with
# "Look up unknown programs online" off (as it comes). Source: Windows' own DNS client log, which names the process.
# Only names of public hosts are printed. Control: the same time with nothing running.
param([string]$Repo='',[Parameter(Mandatory=$true)][string]$Out)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only: this test switches a Windows log on.' }
[void][IO.Directory]::CreateDirectory($Out); $lines=New-Object Collections.Generic.List[string]
function Say([string]$T){ $x=('{0:HH:mm:ss} {1}' -f (Get-Date),$T); $lines.Add($x); Write-Host $x }
$log='Microsoft-Windows-DNS-Client/Operational'
$script:Names=@{}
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
    $box=[hashtable]::Synchronized(@{Stop=$false;Names=@{}})
    $ps=[powershell]::Create(); [void]$ps.AddScript({ param($b) while(-not $b.Stop){ foreach($p in [Diagnostics.Process]::GetProcesses()){ $b.Names[$p.Id]=$p.ProcessName; $p.Dispose() }; Start-Sleep -Milliseconds 60 } }).AddArgument($box); $h=$ps.BeginInvoke()
    $from=Get-Date; $value=$null
    try{ $value=& $Do }finally{ Start-Sleep -Seconds 2; $box.Stop=$true; try{ [void]$ps.EndInvoke($h) }catch{}; $ps.Dispose() }
    foreach($k in @($box.Names.Keys)){ $script:Names[[int]$k]=[string]$box.Names[$k] }
    $a=Get-Asked $from; Say ('{0}: {1:N1} s, {2} name(s) looked up' -f $What,((Get-Date)-$from).TotalSeconds,$a.Count); foreach($n in $a){ Say ('    {0}' -f $n) }
    return [pscustomobject]@{Value=$value;Asked=$a}
}
try{
    Say ('Machine: {0}' -f (Get-CimInstance Win32_OperatingSystem).Caption)
    $null=wevtutil.exe sl $log /e:true /q:true; if($LASTEXITCODE){ throw 'the DNS log could not be switched on' }
    $w=Get-Command winget.exe -ErrorAction SilentlyContinue; Say ('winget: {0}' -f $(if($w){ (& $w.Source --version) }else{ 'not on this machine' }))
    $null=Watch-While { Resolve-DnsName -Name 'example.com' -Type A -DnsOnly -ErrorAction SilentlyContinue | Out-Null } 'control: one look-up of example.com (the log sees it)'
    $null=Watch-While { Start-Sleep -Seconds 12 } 'control: nothing running'
    $Repo=(Resolve-Path -LiteralPath $Repo).Path; . (Join-Path $Repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false; . (Join-Path $Repo 'Core\Research.ps1')   # the look-up, as the page's worker loads it
    $data=Join-Path $Out 'data'; [void][IO.Directory]::CreateDirectory($data); $script:Yum.ConfigDirectory=$data
    Say ('Look up unknown programs online: {0}' -f [bool]$script:Yum.Config.EnableOnlineResearch)
    if([bool]$script:Yum.Config.EnableOnlineResearch){ throw 'the switch must be off here' }
    $scan=Watch-While { Invoke-YumNewSystemScan -MaxItems 80 } 'part 1, the list of programs'
    $rec=@($scan.Value.Records); Say ('programs found: {0}' -f $rec.Count)
    $r2=Watch-While { Get-YumWinGetInventory } 'part 2, the installed programs winget knows (as the look-up asks for them)'
    Say ('winget named {0} programs' -f @($r2.Value | ForEach-Object { $_ }).Count)
    $r3=Watch-While { Invoke-YumResearch -Records @($rec | Select-Object -First 25) -RunId ([guid]::NewGuid().ToString('N')) } 'the look-up itself, 25 programs'
    if($w){
        $null=Watch-While { & $w.Source list --accept-source-agreements --disable-interactivity 2>$null | Out-Null } 'winget list, a second time'
        $null=Watch-While { & $w.Source list --source winget --accept-source-agreements --disable-interactivity 2>$null | Out-Null } 'winget list, only its own catalogue'
    }
    # The same programs, identified with and without winget's list (one list, asked once): does anything get another answer?
    $list=$null; if($w){ $script:Yum.Config.EnableOnlineResearch=$true; $list=Get-YumWinGetInventory; $script:Yum.Config.EnableOnlineResearch=$false }
    if($null -ne $list -and $list.Count){
        $set=@($rec | Select-Object -First 120); $ans=@{}; $script:Listed=$list; $empty=New-Object Collections.Generic.List[object]
        foreach($way in 'without','with'){
            $d=Join-Path $Out ('data-'+$way); [void][IO.Directory]::CreateDirectory($d); $script:Yum.ConfigDirectory=$d; $script:Give=$(if($way -eq 'with'){ $script:Listed }else{ $empty })
            Set-Item function:script:Get-YumWinGetInventory -Value { return ,$script:Give }
            $t=Get-Date; $x=Invoke-YumResearch -Records @($set | ForEach-Object { $_.PSObject.Copy() }) -RunId ([guid]::NewGuid().ToString('N')) -ForceFreshResearch
            $ans[$way]=@($x.Records); Say ('{0} winget: {1} programs looked at in {2:N0} s, {3} not identified' -f $way,$ans[$way].Count,((Get-Date)-$t).TotalSeconds,$x.UnknownCount)
        }
        $col=@('ResearchPlacement','Placement','ResearchStatus') | Where-Object { $ans['with'].Count -and $null -ne $ans['with'][0].PSObject.Properties[$_] } | Select-Object -First 1
        if($col -and $ans['with'].Count -eq $ans['without'].Count){ $n=0; for($i=0;$i -lt $ans['with'].Count;$i++){ $a=[string]$ans['without'][$i].$col; $b=[string]$ans['with'][$i].$col; if($a -cne $b){ $n++; if($n -le 25){ Say ('    {0}: without "{1}", with "{2}"' -f $ans['with'][$i].Name,$a,$b) } } }; Say ('{0} of {1} programs get another answer ({2})' -f $n,$ans['with'].Count,$col) }
        else{ Say 'the two answers could not be compared' }
    }
    $own=@(@($scan.Asked)+@($r2.Asked)+@($r3.Asked) | Where-Object { $_ -match '<- (winget|WindowsPackageManagerServer|powershell|process no longer running|AppInstaller\w*)$' } | Sort-Object -Unique)
    Say ('RESULT: {0}' -f $(if($own.Count){ $bad=$true; 'NOT offline. YUMRAM or a program it starts looked up: '+(@($own | ForEach-Object { ($_ -split ' <- ')[0] } | Sort-Object -Unique) -join ', ') }else{ 'nothing looked up by YUMRAM or a program it starts' }))
}catch{ Say ('The measurement did not finish: {0}' -f $_.Exception.Message); $bad=$true }
finally{ [IO.File]::WriteAllLines((Join-Path $Out 'result.txt'),$lines) }
if(Get-Variable -Name bad -ErrorAction SilentlyContinue){ exit 1 }
