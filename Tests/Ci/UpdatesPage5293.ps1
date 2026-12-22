#requires -Version 5.1
# QA, 22 Dec 2026 (Q-034): does the Updates page say "Up to date" when Windows Update could not be asked?
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. It switches this throwaway machine's Windows Update service off
# for the second half and puts it back at the end.
#   WORKS    control: the service as it is; what the page shows, next to what Windows itself answers
#   BROKEN   the service switched off, so the check can't be made; "Up to date" and "0" are then untrue
# Needs GuardStatus5290.ps1 and SecurityPage5293.ps1 next to it (the checked reader and the start/stop helpers).
param(
    [Parameter(Mandatory=$true)][string]$Out,
    [string]$Setup='',[string]$SetupSha='',[string]$Tag='v5.29.0',[string]$Version=''
)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='UpdatesPage'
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
Say ('Machine: {0} build {1}; UpdatesPage; YUMRAM {2}, setup SHA-256 {3}, {4}' -f $os.Caption,$os.BuildNumber,$v,$h.ToLowerInvariant(),$src)
$dir=Join-Path $env:LOCALAPPDATA 'QaUpdatesPage\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'; $cfgFile=Join-Path $dir 'config.json'
$p=Start-Process -FilePath $Setup -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
if($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw ('setup exit {0}' -f $p.ExitCode) }

function Ask-Windows{
    # the same question YUMRAM asks, asked by the test itself: the count, or the reason why there is no answer
    try{ $s=New-Object -ComObject Microsoft.Update.Session; $q=$s.CreateUpdateSearcher(); $q.Online=$true; $r=$q.Search('IsInstalled=0 and IsHidden=0'); return [pscustomobject]@{Ok=$true;Text=('{0} updates waiting' -f [int]$r.Updates.Count)} }
    catch{ return [pscustomobject]@{Ok=$false;Text=[string]$_.Exception.Message} }
}
function Get-Name([string]$Id){ $e=Get-El $Id; if(-not $e){ return '(not found)' }; return [string]$e.Current.Name }
function Read-Page([string]$Case){
    Stop-Yum; Remove-Item -LiteralPath $cfgFile -Force -ErrorAction SilentlyContinue; Set-Config; Start-Yum
    Invoke-El (Get-El 'Updates'); Start-Sleep 5; $w=''
    # "checking" is over when the Windows card shows something else (YUMRAM gives up after 90 s by itself)
    for($i=0;$i -lt 48;$i++){ $w=Get-Name 'SumWindows'; if($w -and $w -notmatch '^(checking|\(not found\)|--?)'){ break }; Start-Sleep 5 }
    Start-Sleep 15; $r=[pscustomobject]@{Windows=(Get-Name 'SumWindows');Drivers=(Get-Name 'SumDrivers');Programs=(Get-Name 'SumApps');Line=(Get-Name 'Details')}
    Save-Picture "$Case-page"
    Say ('{0}: card "Windows": "{1}"; card "Drivers": "{2}"; card "Programs": "{3}"; line at the bottom: "{4}"' -f $Case,$r.Windows,$r.Drivers,$r.Programs,$r.Line)
    return $r
}

try{
    $a=Ask-Windows; Say ('WORKS: Windows itself answers: '+$a.Text)
    if(-not $a.Ok){ Note 'WORKS: Windows Update gives no answer on this machine even untouched; no control' }
    else{
        # none waiting: the page must say so; some waiting: it must show at least one (Windows or driver)
        $r=Read-Page 'WORKS'; $none=($a.Text -like '0 *'); $shows=($r.Windows -match 'waiting' -or $r.Drivers -match '^[1-9]')
        if($r.Windows -match '^checking'){ Note 'WORKS: the page was still checking after 4 min; no control' }
        else{ Result 'WORKS-control' $(if($none){ $r.Windows -eq 'Up to date' -and -not $shows }else{ $shows }) ('control: the check can be made; Windows says {0}, the page says "{1}" and {2} drivers' -f $a.Text,$r.Windows,$r.Drivers) }
    }
}catch{ Result 'WORKS-control' $false ('error: '+$_.Exception.Message) }

$svc=Get-CimInstance Win32_Service -Filter "Name='wuauserv'"; $mode=[string]$svc.StartMode
try{
    Stop-Yum; Set-Service -Name wuauserv -StartupType Disabled; Stop-Service -Name wuauserv -Force -ErrorAction SilentlyContinue; Start-Sleep 5
    $a=Ask-Windows; Say ('BROKEN: service {0}, {1}; Windows itself answers: {2}' -f (Get-Service wuauserv).Status,(Get-Service wuauserv).StartType,$a.Text)
    if($a.Ok){ Note 'BROKEN: Windows Update still answers although its service is off; not judged' }
    else{
        $r=Read-Page 'BROKEN'
        if($r.Windows -match '^checking'){ Note 'BROKEN: the page was still checking after 4 min; not judged' }
        elseif($r.Windows -eq '(not found)'){ Note 'BROKEN: the card was not found; not judged' }
        else{
            Result 'BROKEN-windows' ($r.Windows -notmatch 'Up to date') ('Windows Update could not be asked ({0}); the Windows card must not say "Up to date"; it says "{1}"' -f $a.Text,$r.Windows)
            Result 'BROKEN-drivers' ($r.Drivers -ne '0') ('the driver card must not say 0 either; it says "{0}"' -f $r.Drivers)
        }
    }
}catch{ Result 'BROKEN' $false ('error: '+$_.Exception.Message) }
finally{ try{ Set-Service -Name wuauserv -StartupType $(if($mode -eq 'Auto'){'Automatic'}else{'Manual'}); Say ('the service is back to '+(Get-Service wuauserv).StartType) }catch{ Note ('the service could not be put back: '+$_.Exception.Message) } }
Say ('pictures: {0}; QA looks at each one' -f @(Get-ChildItem $pics).Count); Stop-Yum; Finish
