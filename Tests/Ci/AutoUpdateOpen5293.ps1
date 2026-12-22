#requires -Version 5.1
# QA, 22 Dec 2026 (Q-037): do YUMRAM's automatic program updates update a program that is OPEN, although the question says "Never"?
# GITHUB'S MACHINES ONLY (one with WinGet: windows-2025). It stops at once anywhere else. It installs older versions of
# well-known programs with WinGet, opens them, and leaves YUMRAM alone with automatic updates switched on.
#   NOFOLDER  a program whose entry in Windows' list names no install folder (the installer leaves it that way; nothing is altered)
#   FOLDER    control: a program whose entry does name it; YUMRAM must see it is open and leave it alone
# That the person updated both with YUMRAM before (a condition of the feature) is written into YUMRAM's own record file.
# YUMRAM waits until nobody touched the PC for 10 minutes; this takes about 20 minutes.
param(
    [Parameter(Mandatory=$true)][string]$Out,
    [string]$Setup='',[string]$SetupSha='',[string]$Tag='v5.29.0',[string]$Version=''
)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='AutoUpdateOpen'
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

# ---- the setup: a kept file with its checksum, or the published one checked against the release
if($Setup){
    if($SetupSha -notmatch '^[0-9a-fA-F]{64}$'){ throw 'a kept setup needs -SetupSha' }
    $h=(Get-FileHash -LiteralPath $Setup -Algorithm SHA256).Hash; if($h -ne $SetupSha){ throw "not the expected setup ($h)" }; $v=$Version; $src='kept file, checksum right'
} else {
    $v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
    $d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $Setup=Join-Path $d $n; $h=(Get-FileHash -LiteralPath $Setup -Algorithm SHA256).Hash; if($h -ne $sha){ throw 'not the published file' }; $src='published (equals the release digest)'
}
$os=Get-CimInstance Win32_OperatingSystem
Say ('Machine: {0} build {1}; AutoUpdateOpen; YUMRAM {2}, setup SHA-256 {3}, {4}' -f $os.Caption,$os.BuildNumber,$v,$h.ToLowerInvariant(),$src)
if(-not (Get-Command winget.exe -ErrorAction SilentlyContinue)){ Note 'no WinGet on this machine; nothing tested'; Finish }
$dir=Join-Path $env:LOCALAPPDATA 'QaAutoUpdate\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'; $cfgFile=Join-Path $dir 'config.json'
$p=Start-Process -FilePath $Setup -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
if($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw ('setup exit {0}' -f $p.ExitCode) }

function Get-Entries{ foreach($k in 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*','HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'){ Get-ItemProperty -Path $k -ErrorAction SilentlyContinue } }
function Get-Prop($O,[string]$N){ if($O -and $O.PSObject.Properties[$N]){ return [string]$O.$N }; return '' }
function Get-ExeVersion([string]$Path){ try{ return [string][Diagnostics.FileVersionInfo]::GetVersionInfo($Path).FileVersion }catch{ return '' } }
function Install-Older([string]$Id,[string]$ExeName){
    # an older version from WinGet, as the maker's own installer sets it up; returns what Windows' list then says about it
    $l=@(Invoke-Native { winget show --id $Id --exact --source winget --versions --accept-source-agreements --disable-interactivity } | ForEach-Object { ([string]$_ -split "`r")[-1].Trim() } | Where-Object { $_ -match '^\d[\w.\-]*$' })
    if($l.Count -lt 4){ Say "$Id : no list of versions"; return $null }
    $pub=''; foreach($x in @(Invoke-Native { winget show --id $Id --exact --source winget --accept-source-agreements --disable-interactivity })){ if([string]$x -match '^Publisher:\s*(.+?)\s*$'){ $pub=$Matches[1] } }
    $before=@(Get-Entries | ForEach-Object { Get-Prop $_ 'PSPath' })
    foreach($old in $l[2..3]){
        [void](Invoke-Native { winget install --id $Id --exact --source winget --version $old --silent --accept-package-agreements --accept-source-agreements --disable-interactivity }); if($LASTEXITCODE -ne 0){ Say ("$Id $old : WinGet ended with {0}" -f $LASTEXITCODE); continue }
        Start-Sleep 5; $e=@(Get-Entries | Where-Object { $before -notcontains (Get-Prop $_ 'PSPath') -and (Get-Prop $_ 'DisplayName') })[0]; if(-not $e){ Say "$Id : no new entry in Windows' list"; return $null }
        $exe=@($env:ProgramFiles,${env:ProgramFiles(x86)},(Join-Path $env:LOCALAPPDATA 'Programs') | ForEach-Object { Get-ChildItem -LiteralPath $_ -Recurse -Depth 3 -Filter $ExeName -ErrorAction SilentlyContinue } | Select-Object -First 1); if(-not $exe.Count){ Say "$Id : $ExeName not found"; return $null }
        $loc=(Get-Prop $e 'InstallLocation').Trim('"'); $row=[pscustomobject]@{Id=$Id;Name=(Get-Prop $e 'DisplayName');Old=$old;New=$l[0];Publisher=$pub;Exe=$exe[0].FullName;Folder=[bool]($loc -and (Test-Path -LiteralPath $loc));FileBefore=(Get-ExeVersion $exe[0].FullName);ProcId=0}
        Say ('{0} {1} installed as "{2}"; install folder in Windows'' list: {3}; newest {4}; publisher "{5}"' -f $Id,$old,$row.Name,$(if($row.Folder){'yes'}else{'none'}),$row.New,$pub); return $row
    }
    return $null
}

$pick=@{}
foreach($c in @(@('Notepad++.Notepad++','notepad++.exe'),@('WinMerge.WinMerge','WinMergeU.exe'),@('PuTTY.PuTTY','putty.exe'),@('voidtools.Everything','Everything.exe'),@('VideoLAN.VLC','vlc.exe'),@('7zip.7zip','7zFM.exe'),@('IrfanSkiljan.IrfanView','i_view64.exe'),@('SumatraPDF.SumatraPDF','SumatraPDF.exe'))){
    if($pick['NOFOLDER'] -and $pick['FOLDER']){ break }
    try{ $r=Install-Older $c[0] $c[1]; if($r){ $k=$(if($r.Folder){'FOLDER'}else{'NOFOLDER'}); if(-not $pick[$k]){ $pick[$k]=$r } } }catch{ Say ('{0}: {1}' -f $c[0],$_.Exception.Message) }
}
$cases=@('NOFOLDER','FOLDER' | Where-Object { $pick[$_] }); if(-not $pick['NOFOLDER']){ Note 'no program without an install folder in Windows'' list among those tried; the main case is not tested' }
if($cases.Count){
    try{
        foreach($k in $cases){ $q=Start-Process -FilePath $pick[$k].Exe -PassThru; Start-Sleep 6; $q.Refresh(); $pick[$k].ProcId=$q.Id; Say ('{0}: {1} is open: {2} (process {3})' -f $k,$pick[$k].Name,(-not $q.HasExited),$q.Id) }
        Set-Config @{AppAutoUpdate=$true}; $known=[ordered]@{}
        foreach($k in $cases){ foreach($s in 'winget',''){ $known["$s|$($pick[$k].Id)"]=[ordered]@{Publisher=$pick[$k].Publisher;Homepage='';Seen=(Get-Date).AddDays(-20).ToUniversalTime().ToString('o');Trusted=$true} } }
        [IO.File]::WriteAllText((Join-Path $dir 'app-update-known.json'),($known | ConvertTo-Json -Depth 5),(New-Object Text.UTF8Encoding $false))
        $pend=Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'; Say ('Windows waits for a restart: {0}' -f $pend)
        $t0=Get-Date; Start-Yum; Save-Picture '1-started'; $began=$false; $hist=Join-Path $dir 'app-update-history.json'; $auto=Join-Path $dir 'app-update-auto.json'
        while(((Get-Date)-$t0).TotalMinutes -lt 45){   # nothing is touched here: YUMRAM waits for 10 quiet minutes
            Start-Sleep 20; $l=@(Get-LogSince $logf $t0 | Where-Object { $_ -match 'Automatic program updates' }); if($l.Count -and -not $began){ $began=$true; foreach($x in $l){ Say ('LOG '+$x) } }
            if($began -and (Test-Path -LiteralPath $auto)){ break }
        }
        foreach($x in @(Get-LogSince $logf $t0 | Where-Object { $_ -match 'Automatic program updates' })){ Say ('LOG '+$x) }
        $done=@(); if(Test-Path -LiteralPath $hist){ $done=@([IO.File]::ReadAllText($hist) | ConvertFrom-Json | ForEach-Object { $_ }); foreach($x in $done){ Say ('YUMRAM''S HISTORY {0}: {1} -> {2}, now {3}, {4}, {5}' -f $x.Id,$x.From,$x.To,$x.Now,$x.Outcome,$x.How) } }
        if(-not $began){ Note 'YUMRAM did not start its automatic updates within 45 min; not judged' }
        else{
            foreach($k in $cases){
                $c=$pick[$k]; $alive=[bool](Get-Process -Id $c.ProcId -ErrorAction SilentlyContinue); $now=Get-ExeVersion $c.Exe; $tried=@($done | Where-Object { [string]$_.Id -eq $c.Id }).Count
                Result $(if($k -eq 'FOLDER'){'FOLDER-control'}else{$k}) ($tried -eq 0 -and $now -eq $c.FileBefore -and $alive) ('{0} was open; YUMRAM tried to update it: {1}; program file before "{2}", now "{3}"; the open window is still there: {4}' -f $c.Name,[bool]$tried,$c.FileBefore,$now,$alive)
            }
            Save-Picture '2-after'
        }
    }catch{ Result 'RUN' $false ('error: '+$_.Exception.Message) }
}
Say ('pictures: {0}; QA looks at each one' -f @(Get-ChildItem $pics).Count); Stop-Yum; Finish
