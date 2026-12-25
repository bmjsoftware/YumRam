#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# D-041 (CEO, 5.29.3): "Windows, security software, drivers, your game and the app you are using are never touched", and
# "The process whose window is in front and a game while YUMRAM sees that it's running are left alone". Tests\promises.txt names this test next to each such sentence.
#  1  Free RAM now: which programs it picks. One harmless program, described each time as something else.
#  2  automatic care: the same, in every mode
#  3  Free RAM now never uses the step that empties every program's memory; Deep reclaim does, and the texts say so
#     A game that opens while Deep reclaim works: the steps on the whole PC's memory that are still to come are left out
#  4  What's running: a protected program is never closed
# Nothing is trimmed here: only the choice is looked at, and Windows' memory commands are stand-ins.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path ([IO.Path]::GetFullPath($env:TEMP)) ('yum-trim-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp | Out-Null
$oldDir=$script:Yum.ConfigDirectory; $p=$null
try{
    $script:Yum.ConfigDirectory=$tmp
    $p=Start-Process -FilePath (Join-Path $env:WINDIR 'System32\cmd.exe') -ArgumentList '/c','pause' -WindowStyle Hidden -PassThru
    $null=$p.Handle; Start-Sleep -Milliseconds 500; $p.Refresh()
    $script:Only=Microsoft.PowerShell.Management\Get-Process -Id $p.Id
    Add-Member -InputObject $script:Only -NotePropertyName WorkingSet64 -NotePropertyValue ([int64]600MB) -Force
    function Get-Process { [CmdletBinding()]param([Parameter(ValueFromRemainingArguments)]$Rest) $script:Only }
    function Get-YumProcessCpuMap { @{} }
    function Get-YumCachedExecutableIdentity { param([string]$Path,[switch]$VerifySignature) $script:Is }
    $file=Join-Path $env:WINDIR 'System32\cmd.exe'
    $say={ param([string]$Company,[string]$Publisher,[string]$Signature) [pscustomobject]@{Path=$file;Company=$Company;Publisher=$Publisher;Signature=$Signature;Product='Test';FileHash='';SignerThumbprint=''} }
    $normal=& $say 'Test Vendor' 'Test Vendor' 'Valid'
    $names=@($script:Yum.Config.ProtectedProcesses | Where-Object { ([string]$_ -replace '\.exe$','') -ine 'cmd' })
    $reset={ $script:Is=$normal; $script:Yum.Config.ProtectedProcesses=$names; $script:Yum.Config.ProtectForegroundProcess=$true; $script:Yum.Config.ProtectGame=$true; $script:Yum.Snapshot=$null }
    $cases=@(
        @('the window in use',$p.Id,0,{}),
        @('the game',0,$p.Id,{}),
        @('a second running game',0,0,{ $script:Yum.Snapshot=[pscustomobject]@{Game=[pscustomobject]@{Detected=$true;ProcessId=1;ProcessName='other';Pids=@(1,$p.Id)}} }),
        @('a program on the "never trim" list',0,0,{ $script:Yum.Config.ProtectedProcesses=@($names)+@('cmd.exe') }),
        @('a part of Windows',0,0,{ $script:Is=& $say 'Microsoft Corporation' 'Microsoft Windows' 'Valid' }),
        @('security software',0,0,{ $script:Is=& $say 'Bitdefender' 'Bitdefender SRL' 'Valid' }),
        @('a driver program',0,0,{ $script:Is=& $say 'Realtek Semiconductor' 'Realtek Semiconductor Corp.' 'Valid' }),
        @('an unsigned program nobody knows',0,0,{ $script:Is=& $say '' '' 'NotSigned' }),
        @('a program with a broken signature',0,0,{ $script:Is=& $say '' '' 'HashMismatch' })
    )

    # ---- 1
    & $reset
    Assert-That (@(Get-YumFastReclaimCandidates -TopN 24).Count -eq 1) 'An idle, identified program is picked, so the cases below mean something.'
    foreach($c in $cases){ & $reset; & $c[3]; Assert-That (@(Get-YumFastReclaimCandidates -TopN 24 -ForegroundPid $c[1] -GamePid $c[2]).Count -eq 0) ('Free RAM now leaves {0} alone.' -f $c[0]) }
    # A look that fails is no reason to trim (Q-120).
    & $reset; $look=${function:Get-YumIntelligenceClassification}; function Get-YumIntelligenceClassification { throw 'broken on purpose' }
    try{ Assert-That (@(Get-YumFastReclaimCandidates -TopN 24).Count -eq 0) 'Free RAM and Deep leave a program alone when YUMRAM could not look at it.' }finally{ Set-Item function:script:Get-YumIntelligenceClassification -Value $look; Set-Item function:Get-YumIntelligenceClassification -Value $look }

    # ---- 2
    foreach($mode in 'Safe','Balanced','Aggressive'){
        & $reset; $n=@(Get-YumCandidateProcesses -Mode $mode).Count
        Assert-That ($n -eq 1) ('{0}: a large, idle, identified program is picked.' -f $mode)
        # README > Modes: a smaller program counts as "not known to be low-risk". Safe leaves it, Balanced asks for a valid signature.
        $script:Only.WorkingSet64=[int64]200MB
        $n=@(Get-YumCandidateProcesses -Mode $mode).Count; Assert-That ($n -eq [int]($mode -ne 'Safe')) ('{0}: smaller, signed: picked {1}.' -f $mode,$n)
        & $reset; $script:Is=& $say 'Test Vendor' 'Test Vendor' 'NotSigned'; $n=@(Get-YumCandidateProcesses -Mode $mode).Count
        Assert-That ($n -eq [int]($mode -eq 'Aggressive')) ('{0}: smaller, not signed: picked {1}.' -f $mode,$n)
        $script:Only.WorkingSet64=[int64]600MB
        foreach($c in $cases){ & $reset; & $c[3]; Assert-That (@(Get-YumCandidateProcesses -ForegroundPid $c[1] -GamePid $c[2] -Mode $mode).Count -eq 0) ('Automatic care ({0}) leaves {1} alone.' -f $mode,$c[0]) }
    }

    # ---- 3
    & $reset
    $script:Areas=New-Object System.Collections.Generic.List[string]
    function Invoke-YumNativeMemoryCommand { param($Command) $script:Areas.Add([string]$Command); [pscustomobject]@{Success=$true;Reason=''} }
    function Invoke-YumCombineMemory { [pscustomobject]@{Success=$true;SavedMB=0;Reason=''} }
    function Invoke-YumReclaimProcessPass { param($Mode,$MinimumWorkingSetMB) [pscustomobject]@{Rows=@();WorkingSetReducedMB=0.0} }
    function Test-YumIsElevated { $true }
    function Get-YumSnapshotCopy { $null }
    foreach($k in 'ReclaimLowPriorityStandby','ReclaimStandbyList','ReclaimSystemWorkingSet','ReclaimModifiedPageList'){ $script:Yum.Config[$k]=$true }
    [void](Invoke-YumMemoryReclaim -Mode Quick -Force)
    Assert-That ($script:Areas.Count -gt 0 -and -not $script:Areas.Contains('EmptyWorkingSets') -and -not $script:Areas.Contains('PurgeStandby')) ('Free RAM now: {0}' -f ($script:Areas -join ','))
    $script:Areas.Clear(); [void](Invoke-YumMemoryReclaim -Mode Deep -Force)
    Assert-That ($script:Areas.Contains('EmptyWorkingSets')) 'Deep reclaim empties every program''s memory. If that ever changes, the texts can promise more again.'
    # A game opens in the middle: right after the step named here, the next look finds it.
    $game=[pscustomobject]@{Game=[pscustomobject]@{Detected=$true;ProcessId=$p.Id;ProcessName='made-up'}}
    function Get-YumSnapshotCopy { if($script:Opened){ $game }else{ $null } }
    function Invoke-YumReclaimProcessPass { param($Mode,$MinimumWorkingSetMB) if($script:OpensAt -eq 'Programs'){ $script:Opened=$true }; [pscustomobject]@{Rows=@();WorkingSetReducedMB=0.0} }
    function Invoke-YumNativeMemoryCommand { param($Command) $script:Areas.Add([string]$Command); if($script:OpensAt -eq $Command){ $script:Opened=$true }; [pscustomobject]@{Success=$true;Reason=''} }
    foreach($c in @('never','EmptyWorkingSets,PurgeStandby',''),@('Programs','','EmptyWorkingSets,PurgeStandby,TrimSystemFileCache,FlushModifiedList'),@('FlushModifiedList','FlushModifiedList','EmptyWorkingSets,PurgeStandby'),@('PurgeStandby','PurgeStandby','EmptyWorkingSets')){
        $script:OpensAt=$c[0]; $script:Opened=$false; $script:Areas.Clear(); [void](Invoke-YumMemoryReclaim -Mode Deep -Force)
        foreach($a in @($c[1] -split ',' | Where-Object { $_ })){ Assert-That ($script:Areas.Contains($a)) ('Deep reclaim, a game opens at "{0}": {1} is done.' -f $c[0],$a) }
        foreach($a in @($c[2] -split ',' | Where-Object { $_ })){ Assert-That (-not $script:Areas.Contains($a)) ('Deep reclaim, a game opens at "{0}": {1} is left out.' -f $c[0],$a) }
    }
    $read={ param($f) [IO.File]::ReadAllText((Join-Path $repo $f)) }
    Assert-That ((& $read 'UI\Xaml\TopProcesses.xaml') -match 'x:Name="RuleNeverTrim"[^>]*Deep reclaim still empties') 'The "never trim" rule says what Deep reclaim does.'
    Assert-That ((& $read 'UI\Xaml\MemoryReclaim.xaml') -match 'Empties every program''s memory at once' -and (& $read 'UI\Xaml\MemoryReclaim.xaml') -notmatch 'Trims active programs too') 'The Deep reclaim card says what it does.'
    $r=& $read 'README.md'
    Assert-That ($r -match '\*\*Normally not trimmed\*\*[^\r\n]*Deep reclaim is different' -and $r -match 'doesn''t trim the process[^\r\n]*Deep reclaim is different') 'The README names the exception.'

    # ---- 4: "never closes protected programs" (the first question comes only after this check)
    & $reset; $script:Yum.Config.ProtectedProcesses=@('cmd'); $x=Invoke-YumEndTask -Process $p
    Assert-That (-not $x.Success -and $x.Reason -match 'Protected' -and -not $p.HasExited) 'A protected program is not closed, and no question is asked.'
    Write-Host 'PASS: PromiseTrimTest'
}finally{
    $script:Yum.ConfigDirectory=$oldDir
    if($null -ne $p -and -not $p.HasExited){ try{ $p.Kill() }catch{} }
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
