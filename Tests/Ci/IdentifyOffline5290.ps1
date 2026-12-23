#requires -Version 5.1
# QA, 23 Dec 2026 (Q-132, Q-133, D-046): which other program that goes online does the PUBLISHED YUMRAM start,
#   IDLE      by itself in the first minutes after it starts, nobody pressing anything on the pages Updates or Health check
#   IDENTIFY  after a press on "Identify programs", with "Look up unknown programs online" off (as it comes)
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. Prints winget's arguments and the public names it looks up, nothing else.
# Needs GuardStatus5290.ps1 and SecurityPage5293.ps1 next to it.
param([Parameter(Mandatory=$true)][string]$Out,[string]$Tag='v5.29.0',[switch]$AddWinget,[switch]$HomePrograms)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='Identify'
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0; $script:Notes=0
function Import-From([string]$File,[string[]]$Names,[switch]$Types){
    $f=Join-Path $PSScriptRoot $File; $tk=$null; $er=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($f,[ref]$tk,[ref]$er); if($er.Count){ throw "$File does not parse" }
    $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
    foreach($n in $Names){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n in $File" }; $x.Extent.Text }
    if($Types){ foreach($l in [IO.File]::ReadAllLines($f)){ if($l -match '^Add-Type '){ $l } } }
}
foreach($t in @(Import-From 'GuardStatus5290.ps1' @('Say','Result','Invoke-Native','Read-LogShared','Get-LogSince','Get-YumProcs','Get-WindowAnswer','Find-All','Move-Pointer','Move-PointerToTaskbar','Find-SecurityButton','Get-AllNames') -Types)){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SecurityPage5293.ps1' @('Note','Finish','Set-Config','Stop-Yum','Start-Yum','Get-El','Invoke-El','Save-Picture'))){ . ([scriptblock]::Create($t)) }
Add-Type -AssemblyName System.Drawing
$pics=Join-Path $Out 'pictures'; New-Item -ItemType Directory -Path $pics -Force | Out-Null
$os=Get-CimInstance Win32_OperatingSystem; Say ('Machine: {0} build {1}, {2}' -f $os.Caption,$os.BuildNumber,$env:PROCESSOR_ARCHITECTURE)

# ---- winget: there, or added with Microsoft's own module
$wg=Get-Command winget.exe -ErrorAction SilentlyContinue
if(-not $wg -and $AddWinget){
    try{
        [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12; $ProgressPreference='SilentlyContinue'
        Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force | Out-Null
        Install-Module Microsoft.WinGet.Client -Repository PSGallery -Force -Scope AllUsers; Import-Module Microsoft.WinGet.Client
        try{ Repair-WinGetPackageManager -AllUsers -Latest | Out-Null }catch{ Say ('adding winget for all users: '+$_.Exception.Message); Repair-WinGetPackageManager -Latest | Out-Null }
        Start-Sleep 10; $wg=Get-Command winget.exe -ErrorAction SilentlyContinue
    }catch{ Say ('winget could not be added: '+$_.Exception.Message) }
}
Say ('winget: {0}' -f $(if($wg){ (Invoke-Native { winget.exe --version }) -join ' ' }else{ 'not on this machine' }))
if($HomePrograms -and $wg){
    # ordinary programs; no licence is accepted for anybody: a package that asks for one is left out
    foreach($id in '7zip.7zip','VideoLAN.VLC','Notepad++.Notepad++','Audacity.Audacity','GIMP.GIMP.3','OBSProject.OBSStudio','KeePassXCTeam.KeePassXC','Inkscape.Inkscape','HandBrake.HandBrake','PuTTY.PuTTY','WinMerge.WinMerge','Mozilla.Thunderbird','ShareX.ShareX','qBittorrent.qBittorrent','Greenshot.Greenshot','SumatraPDF.SumatraPDF'){
        $null=Invoke-Native { winget.exe install --id $id --exact --source winget --silent --disable-interactivity }; Say ('program {0}: {1}' -f $id,$(if($LASTEXITCODE){ 'not installed, code '+$LASTEXITCODE }else{ 'installed' }))
    }
}

# ---- the published setup, checked against the release
$v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
$sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
$d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
$Setup=Join-Path $d $n; $h=(Get-FileHash -LiteralPath $Setup -Algorithm SHA256).Hash; if($h -ne $sha){ throw 'not the published file' }
Say ('YUMRAM {0}, setup SHA-256 {1} (equals the release digest)' -f $v,$h.ToLowerInvariant())
$dir=Join-Path $env:LOCALAPPDATA 'QaIdentify\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'
$p=Start-Process -FilePath $Setup -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
if($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){
    foreach($x in @(Get-MpThreatDetection -ErrorAction SilentlyContinue)){ $tn=''; try{ $tn=[string](Get-MpThreat -ThreatID $x.ThreatID).ThreatName }catch{}; Say ('Defender reported: {0}' -f $tn) }
    throw ('setup exit {0}' -f $p.ExitCode)
}

$dns='Microsoft-Windows-DNS-Client/Operational'; $null=wevtutil.exe sl $dns /e:true /q:true /ms:33554432; if($LASTEXITCODE){ throw 'the DNS log could not be switched on' }
function Get-WuEvents([datetime]$From){ return @(Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-WindowsUpdateClient/Operational';StartTime=$From} -ErrorAction SilentlyContinue) }
function Watch-Winget([string]$What,[datetime]$From,[int]$Seconds,[switch]$UntilList){
    # winget's processes (twice a second), who started them, and the names they asked for (Windows' own DNS log)
    $seen=@{}; $end=(Get-Date).AddSeconds($Seconds); $extra=$null
    while((Get-Date) -lt $end){
        foreach($q in @(Get-CimInstance Win32_Process -Filter "Name='winget.exe' OR Name='WindowsPackageManagerServer.exe'" -ErrorAction SilentlyContinue)){
            $id=[int]$q.ProcessId; if($seen.ContainsKey($id)){ continue }
            $par=[int]$q.ParentProcessId; $mine=@(Get-YumProcs $dir | ForEach-Object { [int]$_.ProcessId }) -contains $par
            $args1=([string]$q.CommandLine -replace '^("[^"]*"|\S+)\s*',''); $seen[$id]=[pscustomobject]@{Name=[string]$q.Name;Args=$args1;Mine=$mine}
            Say ('{0}: {1} started, arguments "{2}", started by YUMRAM: {3}, {4:N0} s after the start of this step' -f $What,$q.Name,$args1,$mine,((Get-Date)-$From).TotalSeconds)
        }
        if($UntilList -and -not $extra -and @($seen.Values | Where-Object { $_.Mine -and $_.Args -match '^list' }).Count){ $extra=(Get-Date).AddSeconds(30) }
        if($extra -and (Get-Date) -gt $extra){ break }
        Start-Sleep -Milliseconds 500
    }
    $names=@(foreach($e in @(Get-WinEvent -FilterHashtable @{LogName=$dns;Id=3006;StartTime=$From} -ErrorAction SilentlyContinue)){ if($seen.ContainsKey([int]$e.ProcessId)){ [string]$e.Properties[0].Value } }) | Sort-Object -Unique
    $wu=@(Get-WuEvents $From); Say ('{0}: names winget asked for: {1}; entries in Windows Update''s own log: {2}' -f $What,$(if(@($names).Count){ @($names) -join ', ' }else{ 'none seen' }),$(if($wu.Count){ (@($wu | Group-Object Id | ForEach-Object { '{0} x{1}' -f $_.Name,$_.Count }) -join ', ') }else{ 'none' }))
    return [pscustomobject]@{Mine=@($seen.Values | Where-Object { $_.Mine });All=@($seen.Values);Names=@($names);Wu=$wu.Count}
}

try{
    $t=Get-Date; $c=Watch-Winget 'CONTROL (no YUMRAM)' $t 300
    # update check off, online look-up as it comes (off), nobody opens Updates or Health check
    Set-Config; $t=Get-Date; Start-Yum
    $i=Watch-Winget 'IDLE' $t 420; Save-Picture 'idle'
    Say ('MEASURED IDLE: YUMRAM started winget by itself: {0} time(s) ({1}); control: {2}' -f $i.Mine.Count,((@($i.Mine | ForEach-Object { ($_.Args -split ' ')[0] })) -join ', '),$c.All.Count)
    $cfg=[IO.File]::ReadAllText((Join-Path $dir 'config.json')) | ConvertFrom-Json; $sw=$(if($cfg.PSObject.Properties['EnableOnlineResearch']){ [string][bool]$cfg.EnableOnlineResearch }else{ 'not in the file (as it comes)' })
    Invoke-El (Get-El 'Intelligence'); Start-Sleep 8; $b=Get-El 'Refresh'; if(-not $b){ throw 'no button Identify programs' }
    $t=Get-Date; Invoke-El $b; $r=Watch-Winget 'IDENTIFY' $t 600 -UntilList; Save-Picture 'identify'
    $l=@(Get-LogSince $logf $t); Say ('IDENTIFY: look-up step started: {0}; online look-ups in YUMRAM''s log: {1}' -f @($l | Where-Object { $_ -match 'RESEARCH WORKER STARTED' }).Count,@($l | Where-Object { $_ -match 'ONLINE RESEARCH EXECUTION' }).Count)
    Say ('MEASURED IDENTIFY: switch "Look up unknown programs online" = {0}; YUMRAM started winget: {1} time(s) ({2}); names it asked for: {3}' -f $sw,$r.Mine.Count,((@($r.Mine | ForEach-Object { ($_.Args -split ' ')[0] })) -join ', '),$r.Names.Count)
}catch{ Result 'RUN' $false ('error: '+$_.Exception.Message) }
Stop-Yum; Finish
