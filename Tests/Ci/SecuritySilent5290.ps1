#requires -Version 5.1
# QA, 22 Dec 2026: what does the Security page of the published 5.29.0 say when Windows gives no answer about the firewall?
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. It changes the firewall of that throwaway machine.
#   NORMAL   control: the firewall line is there
#   OFF      control: the firewall is off for one network type; the page must say so
#   SILENT   Windows' own firewall commands are taken away before YUMRAM starts, so its question gets no answer. The firewall keeps
#            running. (Two earlier runs stopped the service itself; both machines stopped answering, so no result.)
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
function Set-Commands([bool]$There){   # the one file that makes Get-NetFirewallProfile available; only its name changes
    $m=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\Modules\NetSecurity'; $a=Join-Path $m 'NetSecurity.psd1'; $b=Join-Path $m 'NetSecurity.psd1.qa'
    if($There){ if(Test-Path -LiteralPath $b){ Rename-Item -LiteralPath $b -NewName 'NetSecurity.psd1' } }
    else{
        foreach($x in $m,$a){ $o=(Invoke-Native { takeown.exe /f $x /a }) -join ' '; $q=(Invoke-Native { icacls.exe $x /grant '*S-1-5-32-544:F' }) -join ' '; Say ('rights on {0}: {1} / {2}' -f (Split-Path $x -Leaf),$o.Trim(),$q.Trim()) }
        Rename-Item -LiteralPath $a -NewName 'NetSecurity.psd1.qa'
    }
    Say ('firewall commands there: {0}; firewall service: {1}' -f (Test-Path -LiteralPath $a),(Get-Service MpsSvc).Status)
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
    # ---- SILENT
    Stop-Yum; Set-Commands $false
    $w=(Invoke-Native { powershell.exe -NoProfile -Command 'try{ (Get-NetFirewallProfile -ErrorAction Stop) | Out-Null; Write-Output ANSWER }catch{ Write-Output NO-ANSWER }' }) -join ' '; Say ('SILENT: a new PowerShell asks Windows about the firewall: '+$w)
    Start-Yum; $x=Read-Security 'SILENT'; Stop-Yum; Set-Commands $true
    if($w -notmatch 'NO-ANSWER'){ Note 'Windows still answered; SILENT is not judged' }
    elseif(-not $n.Firewall){ Note 'the control failed; SILENT is not judged' }
    elseif($Setup -and $Version){   # a fixed version: the line must be there and say that it was not checked. These machines always have things to fix, so card and headline are only written down.
        Result 'SILENT-line' ($x.Firewall -match 'Not checked') ('no answer about the firewall, the page says about it: {0}' -f $(if($x.Firewall){$x.Firewall}else{'nothing'}))
        Say ('SILENT, for the record: card "{0}" (with an answer "{1}"); headline "{2}" {3} (with an answer "{4}" {5})' -f $x.Card,$n.Card,$x.Head,$x.Fix,$n.Head,$n.Fix)
    }
    else{
        Result 'SILENT-line' ([bool]$x.Firewall) ('no answer about the firewall, the page says about it: {0}' -f $(if($x.Firewall){$x.Firewall}else{'nothing'}))
        Result 'SILENT-card' ($x.Card -ne $n.Card) ('no answer about the firewall, the Protection card says: {0} (with an answer: {1})' -f $x.Card,$n.Card)
        Result 'SILENT-head' ($x.Head -ne $n.Head -or $x.Fix -ne $n.Fix) ('no answer about the firewall, the headline says: {0} {1} (with an answer: {2} {3})' -f $x.Head,$x.Fix,$n.Head,$n.Fix)
    }
}catch{ Result 'RUN' $false ('error: '+$_.Exception.Message); try{ Set-Commands $true }catch{} }
Say ('pictures: {0}; QA looks at each one' -f @(Get-ChildItem $pics).Count); Stop-Yum; Finish
