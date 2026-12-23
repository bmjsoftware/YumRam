#requires -Version 5.1
# QA, 22 Dec 2026: what does the Security page of the published 5.29.0 say when Windows gives no answer about the firewall?
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. It changes the firewall of that throwaway machine.
#   NORMAL   control: the firewall line is there
#   OFF      control: the firewall is off for one network type; the page must say so
#   SERVICE  the firewall service is switched off and stopped, as some "debloat" scripts leave a PC: what does Windows answer,
#            is the firewall line still there, and what do the headline and the Protection card say?
# Needs GuardStatus5290.ps1 and SecurityPage5293.ps1 next to it (the checked reader and the start/stop helpers).
param(
    [Parameter(Mandatory=$true)][string]$Out,
    [string]$Setup='',[string]$SetupSha='',[string]$Tag='v5.29.0',[string]$Version=''
)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='SecuritySilent'
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0; $script:Notes=0

function Import-From([string]$File,[string[]]$Names,[switch]$Types){
    $f=Join-Path $PSScriptRoot $File; $tk=$null; $er=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($f,[ref]$tk,[ref]$er); if($er.Count){ throw "$File does not parse" }
    $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
    foreach($n in $Names){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n in $File" }; $x.Extent.Text }
    if($Types){ foreach($l in [IO.File]::ReadAllLines($f)){ if($l -match '^Add-Type '){ $l } } }
}
foreach($t in @(Import-From 'GuardStatus5290.ps1' @('Say','Result','Invoke-Native','Read-LogShared','Get-LogSince','Get-YumProcs','Get-WindowAnswer','Find-All','Move-Pointer','Move-PointerToTaskbar','Find-SecurityButton','Get-AllNames') -Types)){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SecurityPage5293.ps1' @('Note','Finish','Set-Config','Stop-Yum','Start-Yum','Get-El','Invoke-El','Save-Picture','Read-Page','Get-Shown'))){ . ([scriptblock]::Create($t)) }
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
Say ('Machine: {0} build {1}; SecuritySilent; YUMRAM {2}, setup SHA-256 {3}, {4}' -f $os.Caption,$os.BuildNumber,$v,$h.ToLowerInvariant(),$src)
$dir=Join-Path $env:LOCALAPPDATA 'QaSilent\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'; $cfgFile=Join-Path $dir 'config.json'
$p=Start-Process -FilePath $Setup -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
if($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw ('setup exit {0}' -f $p.ExitCode) }

$script:Names='Antivirus','YUMRAM Guard','Ransomware guard','Firewall','Administrator prompts (UAC)','Secure Boot','Disk encryption','Memory integrity (core isolation)','Remote Desktop','Old file sharing (SMBv1) on this PC','Windows updates','VPN'
function Get-Text([string]$Id){ $e=Get-El $Id; if($e){ return [string]$e.Current.Name }; return '(not found)' }
function Show-Windows([string]$Case){   # Windows' own answer, without YUMRAM
    $s=Get-Service MpsSvc -ErrorAction SilentlyContinue; $a=''
    try{ $a=(@(Get-NetFirewallProfile -ErrorAction Stop) | ForEach-Object { '{0}={1}' -f $_.Name,$_.Enabled }) -join ', ' }catch{ $a='NO ANSWER: '+$_.Exception.Message }
    Say ('{0}: firewall service {1}, start {2}; Get-NetFirewallProfile: {3}' -f $Case,$s.Status,$s.StartType,$a); return $a
}
function Read-Security([string]$Case){
    $pg=Read-Page -Again; $fw=Get-Shown $pg 'Firewall'
    $r=[pscustomobject]@{Firewall=$fw;Head=(Get-Text 'SumState');Fix=(Get-Text 'SumFix');Card=(Get-Text 'AreaProtectionValue');Shown=@($pg.Keys)}
    Say ('{0}: headline "{1}" / "{2}"' -f $Case,$r.Head,$r.Fix); Say ('{0}: Protection card "{1}"' -f $Case,$r.Card)
    Say ('{0}: firewall line: {1}' -f $Case,$(if($fw){'"'+$fw+'"'}else{'NOT THERE'})); Say ('{0}: lines found: {1}' -f $Case,($r.Shown -join ', ')); Save-Picture $Case; return $r
}
function Restore-Firewall {   # the machine needs its firewall services back, or GitHub loses it
    Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\MpsSvc' -Name Start -Value 2
    foreach($s in 'BFE','MpsSvc'){ [void](Invoke-Native { sc.exe start $s }) }
    Start-Sleep 5; Say ('restored: ' + ((Get-Service BFE,MpsSvc | ForEach-Object { '{0} {1}' -f $_.Name,$_.Status }) -join ', '))
}

try{
    Set-Config @{ClamAutoUpdate=$false}; Start-Yum
    # ---- NORMAL
    [void](Invoke-Native { netsh.exe advfirewall set allprofiles state on }); $w=Show-Windows 'NORMAL'; $n=Read-Security 'NORMAL'
    Result 'NORMAL-control' ([bool]$n.Firewall -and $w -notmatch 'NO ANSWER') ('control: the firewall line is there: {0}' -f [bool]$n.Firewall)
    # ---- OFF
    [void](Invoke-Native { netsh.exe advfirewall set privateprofile state off }); [void](Show-Windows 'OFF'); $o=Read-Security 'OFF'
    Result 'OFF-control' ($o.Firewall -match 'Off for') ('control: one network type off, the page says: {0}' -f $o.Firewall)
    [void](Invoke-Native { netsh.exe advfirewall set allprofiles state on })
    # ---- SERVICE
    # A second safeguard: if this script hangs, another process starts the services again after 4 minutes.
    $undo="Start-Sleep 240; Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\MpsSvc' Start 2; sc.exe start BFE; sc.exe start MpsSvc"
    $uf=Join-Path $Out "restore.ps1"; [IO.File]::WriteAllText($uf,$undo); Start-Process powershell.exe -ArgumentList "-NoProfile","-File",$uf
    $restored=$false
    $svc=Get-CimInstance Win32_Service -Filter "Name='MpsSvc'"; $id=[int]$svc.ProcessId
    Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\MpsSvc' -Name Start -Value 4
    [void](Invoke-Native { sc.exe stop MpsSvc }); Start-Sleep 8
    if((Get-Service MpsSvc).Status -ne 'Stopped' -and $id -gt 4){ Say 'Windows does not stop the service on request; its host process is ended instead'; Stop-Process -Id $id -Force -ErrorAction SilentlyContinue; Start-Sleep 8 }
    $w=Show-Windows 'SERVICE'; $st=[string](Get-Service MpsSvc).Status; $x=Read-Security 'SERVICE'
    Restore-Firewall; $restored=$true
    if($st -ne 'Stopped'){ Note ('the firewall service could not be stopped ('+$st+'); SERVICE is not judged') }
    elseif(-not $n.Firewall){ Note 'the control failed; SERVICE is not judged' }
    else{
        Result 'SERVICE-line' ([bool]$x.Firewall -and $x.Firewall -notmatch 'On for every network') ('firewall service stopped, the page says about the firewall: {0}' -f $(if($x.Firewall){$x.Firewall}else{'nothing'}))
        Result 'SERVICE-card' ($x.Card -ne 'All on') ('firewall service stopped, the Protection card says: {0}' -f $x.Card)
        Result 'SERVICE-head' ($x.Head -notmatch '(?i)protected') ('firewall service stopped, the headline says: {0}' -f $x.Head)
    }
}catch{ Result 'RUN' $false ('error: '+$_.Exception.Message); if($restored -eq $false){ Restore-Firewall } }
Say ('pictures: {0}; QA looks at each one' -f @(Get-ChildItem $pics).Count); Stop-Yum; Finish
