#requires -Version 5.1
# QA, 22 Dec 2026: uninstalling YUMRAM (Q-083, Q-116). Does the harm really happen, and does the step for people keep it away?
# GITHUB'S MACHINES ONLY. No window is opened; YUMRAM's own functions do what its buttons do, the uninstall is the one Windows' Apps list starts (quiet).
#   Q083-harm   a file in YUMRAM's quarantine, then uninstall: is the file gone for good?
#   Q083-step   the same, but the file is put back first ("Put back"): is it whole after the uninstall?
#   Q116-harm   an app with a brace in its path set to "Start later", then uninstall: does it stay switched off in Windows?
#   Q116-plain  control: an app without a brace is switched on again by the uninstall
#   Q116-step   "Start normally" is pressed for the brace app first: is it on after the uninstall?
# PASS always means: nothing was lost or left switched off. NOT tested here: the uninstall's own question, a real button press, apps that start for all users.
# Needs GuardStatus5290.ps1 and SecurityPage5293.ps1 next to it.
param(
    [Parameter(Mandatory=$true)][string]$Out,
    [string]$Setup='',[string]$SetupSha='',[string]$Tag='v5.29.0',[string]$Version=''
)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='UninstallSteps'
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0; $script:Notes=0

function Import-From([string]$File,[string[]]$Names,[switch]$Types){
    $f=Join-Path $PSScriptRoot $File; $tk=$null; $er=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($f,[ref]$tk,[ref]$er); if($er.Count){ throw "$File does not parse" }
    $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
    foreach($n in $Names){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n in $File" }; $x.Extent.Text }
    if($Types){ foreach($l in [IO.File]::ReadAllLines($f)){ if($l -match '^Add-Type '){ $l } } }
}
foreach($t in @(Import-From 'GuardStatus5290.ps1' @('Say','Result','Invoke-Native'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SecurityPage5293.ps1' @('Note','Finish'))){ . ([scriptblock]::Create($t)) }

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
Say ('Machine: {0} build {1}; UninstallSteps; YUMRAM {2}, setup SHA-256 {3}, {4}' -f $os.Caption,$os.BuildNumber,$v,$h.ToLowerInvariant(),$src)
$dir=Join-Path $env:LOCALAPPDATA 'QaUninstall\YUMRAM'; $docs=[Environment]::GetFolderPath('MyDocuments'); $doc=Join-Path $docs 'qa-letter-harm.txt'   # one letter per round: the first one may still be in the quarantine later
$runKey='HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; $okKey='HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'
$apps=@{QaBrace='C:\QaApps\{1A2B3C4D-0000-4000-8000-00000000000A}\QaBrace.exe';QaPlain='C:\QaApps\Plain\QaPlain.exe'}
foreach($n in $apps.Keys){ New-Item -ItemType Directory -Path (Split-Path $apps[$n]) -Force | Out-Null; Copy-Item -LiteralPath (Join-Path $env:windir 'System32\where.exe') -Destination $apps[$n] }

# what the person does inside YUMRAM, with YUMRAM's own functions; its own process, so nothing holds the folder afterwards
$act=Join-Path $Out 'act.ps1'
[IO.File]::WriteAllText($act,'param([string]$Dir,[string]$What,[string]$Doc)
$ErrorActionPreference="Stop"; . (Join-Path $Dir "App\Bootstrap.ps1"); Initialize-YumConfig
function Get-Row([string]$N){ $r=@(Get-YumStartupApps -SkipExtras | Where-Object { $_.Name -eq $N -and $_.HiveName -eq "HKCU" })[0]; if(-not $r){ throw "$N is not in the Startup list" }; return $r }
switch($What){
  "quarantine" { $r=Move-YumToQuarantine -Path $Doc -Threat "QA"; "DID quarantine: ok=$($r.Success) $($r.Message)" }
  "putback"    { $q=@(Get-YumQuarantine | Where-Object { $_.Original -eq $Doc })[0]; if(-not $q){ throw "not in quarantine" }; $r=Restore-YumFromQuarantine -Id $q.Id; "DID putback: ok=$($r.Success)" }
  "later"      { $script:Yum.Config["StartWithWindows"]=$true; foreach($n in "QaBrace","QaPlain"){ $r=Set-YumStartupDelay -App (Get-Row $n) -On $true; "DID later ${n}: ok=$($r.Success) $($r.Reason)" } }
  "normal"     { $r=Set-YumStartupDelay -App (Get-Row "QaBrace") -On $false; "DID normal QaBrace: ok=$($r.Success) $($r.Reason)" }
}',(New-Object Text.UTF8Encoding $false))
function Invoke-Act([string]$What){ $o=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $act -Dir $dir -What $What -Doc $doc }; $k=@($o | Where-Object { $_ -match '^DID ' }); foreach($l in $k){ Say $l }; if(-not $k.Count -or @($k | Where-Object { $_ -notmatch 'ok=True' }).Count){ throw ("${What} did not work: "+(($o | Select-Object -Last 4) -join ' ')) } }
function Get-Switch([string]$N){ $v=$null; try{ $v=(Get-ItemProperty -Path $okKey -Name $N -ErrorAction Stop).$N }catch{}; if($null -eq $v){ return 'on' }; if($v[0] -band 1){ return 'off' }; return 'on' }   # Windows: odd first byte = switched off
function Install-Yum{ $p=Start-Process -FilePath $Setup -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }; if($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw ('setup exit {0}' -f $p.ExitCode) } }
function Invoke-Uninstall{
    $q=[string](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\YUMRAM').QuietUninstallString; if($q -notmatch '^"([^"]+)"\s*(.*)$'){ throw 'no uninstall entry' }
    $x=Start-Process -FilePath $Matches[1] -ArgumentList $Matches[2] -PassThru; if(-not $x.WaitForExit(180000)){ throw 'the uninstall did not finish in 3 min' }; Start-Sleep 8
    $gone=-not (Test-Path (Join-Path $dir 'YUMRAM.exe')); Say ('uninstalled: exit code {0}, program gone {1}' -f $x.ExitCode,$gone); if(-not $gone){ throw 'YUMRAM is still there' }
}
foreach($round in 'harm','step'){
    try{
        $doc=Join-Path $docs "qa-letter-$round.txt"; [IO.File]::WriteAllText($doc,('QA letter, round '+$round+' '+('x'*4000))); $h0=(Get-FileHash -LiteralPath $doc).Hash
        if(-not (Test-Path $runKey)){ New-Item -Path $runKey | Out-Null }
        foreach($n in $apps.Keys){ Set-ItemProperty -Path $runKey -Name $n -Value ('"{0}"' -f $apps[$n]); Remove-ItemProperty -Path $okKey -Name $n -ErrorAction SilentlyContinue }
        Install-Yum; Invoke-Act 'quarantine'; Invoke-Act 'later'
        $s1=Get-Switch 'QaBrace'; $s2=Get-Switch 'QaPlain'; $in=Test-Path -LiteralPath $doc
        Say ("${round}: before: the letter is in its place {0}; in Windows' list QaBrace {1}, QaPlain {2}" -f $in,$s1,$s2)
        if($in -or $s1 -ne 'off' -or $s2 -ne 'off'){ Note "${round}: the start was not as needed; not judged"; continue }
        if($round -eq 'step'){ Invoke-Act 'putback'; Invoke-Act 'normal' }
        Invoke-Uninstall; $s1=Get-Switch 'QaBrace'; $s2=Get-Switch 'QaPlain'   # read before anything is installed again
        $whole=(Test-Path -LiteralPath $doc) -and ((Get-FileHash -LiteralPath $doc).Hash -eq $h0)
        $left=@(Get-ChildItem -LiteralPath (Split-Path $dir) -Recurse -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '*.quarantine' }).Count
        if($round -eq 'step'){ Result 'Q083-step' $whole ('put back before the uninstall: the letter is whole in its place {0}' -f $whole) }
        else{
            # nothing was put back: it must still be there, and a new install must be able to put it back
            Say ('harm: after the uninstall: the letter is in its place {0}; quarantined files left in the old folder {1}' -f $whole,$left)
            if(-not $whole -and $left){ Install-Yum; try{ Invoke-Act 'putback' }catch{ Say ('harm: put back after installing again: '+$_.Exception.Message) }; $whole=(Test-Path -LiteralPath $doc) -and ((Get-FileHash -LiteralPath $doc).Hash -eq $h0) }
            Result 'Q083-harm' $whole ('quarantined, uninstalled, installed again, put back: the letter is whole in its place {0}' -f $whole)
        }
        Result "Q116-$round" ($s1 -eq 'on') ("after the uninstall: the app with a brace in its path is {0} in Windows' startup list" -f $s1)
        Result "Q116-plain-$round" ($s2 -eq 'on') ("control: the app without a brace is {0}" -f $s2)
    }catch{ Result $round $false ('error: '+$_.Exception.Message) }
}
Finish
