#requires -Version 5.1
# QA, 24 Dec 2026 (lines 203 and 205): does a small or stopped scan keep what an earlier scan found?
# GITHUB'S MACHINES ONLY. It stops at once anywhere else.
# The real scanner runs, on files made here. A harmless stand-in rule (one made-up line of text) makes the finds; no real
# threat file is used. Scans are started and saved the way the Security page does it (its two lines are copied below), so
# this shows the scanner, the saved result, the list after a new start and the Health check's own step. It does NOT show
# the page, its buttons or its short messages. No memory scan is run.
param([Parameter(Mandatory=$true)][string]$App,[Parameter(Mandatory=$true)][string]$Out)
$ErrorActionPreference='Stop'
trap { Write-Host ('TEST ERROR at line {0}: {1}' -f $_.InvocationInfo.ScriptLineNumber,$_.Exception.Message); exit 6 }
if($env:GITHUB_ACTIONS -ne 'true' -or (-not (Test-Path 'D:\a') -and -not (Test-Path 'C:\a'))){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
# Write-Host, not Write-Output: a line written inside a function must reach the log, not become part of the function's answer.
function Say([string]$T){ Write-Host ('[{0:HH:mm:ss}] {1}' -f (Get-Date).ToUniversalTime(),$T) }
$script:Fail=0; $script:Rows=0
function Row([bool]$Ok,[string]$Name,[string]$Text){ $script:Rows++; if(-not $Ok){ $script:Fail++ }; Say ('{0} {1}: {2}' -f $(if($Ok){'PASS'}else{'FAIL'}),$Name,$Text) }

. (Join-Path $App 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
$os=Get-CimInstance Win32_OperatingSystem
$new=(Get-Command Invoke-YumOwnScan).Parameters.ContainsKey('Whole')
Say ('Machine: {0} build {1}; app {2}; this version {3} between a whole scan and a small one' -f $os.Caption,$os.BuildNumber,$env:APP_REF,$(if($new){'tells'}else{'does not tell'}))

# ---- a settings folder of the test's own, and the stand-in rule in the place the threat list is read from
$box=Join-Path $Out 'settings'; New-Item -ItemType Directory -Path $box -Force | Out-Null; New-Item -ItemType Directory -Path (Join-Path $box 'clamav') -Force | Out-Null
$script:Yum.ConfigDirectory=$box; $script:Yum.ConfigFile=Join-Path $box 'config.json'
foreach($k in 'OwnScanLast','OwnScanWhole','OwnScanFiles','OwnScanFound'){ try{ $script:Yum.Config.Remove($k) }catch{} }
# Stand-in: "the threat list is there and fresh", so the Health check's step gets as far as its line about finds.
function Get-YumThreatDbInfo { [pscustomobject]@{Built=(Get-Date);Version='qa';Hashes=1} }
$db=Get-YumThreatDbFolder; if(-not $db){ throw 'no folder for the threat list' }
New-Item -ItemType Directory -Path $db -Force | Out-Null
$mark='QA-KEPT-'+'STAND-IN-'+'5d2e9a71'
[IO.File]::WriteAllText((Join-Path $db 'yumram_qakept.yar'),('rule QaKept { strings: $a = "'+$mark+'" condition: $a }'))
Say ('Stand-in rule written to the threat list folder (inside the test''s own settings folder: {0})' -f $db.StartsWith($box,[StringComparison]::OrdinalIgnoreCase))

$dirA=Join-Path $Out 'files'; $dirClean=Join-Path $Out 'clean'; $dirMore=Join-Path $Out 'more'
foreach($d in $dirA,$dirClean,$dirMore){ New-Item -ItemType Directory -Path $d -Force | Out-Null }
$a=Join-Path $dirA 'a.bat'; $b=Join-Path $dirA 'b.bat'; $d3=Join-Path $dirMore 'd.bat'
foreach($file in $a,$b,$d3){ [IO.File]::WriteAllText($file,("@echo off`r`nrem "+$mark+"`r`n")) }
[IO.File]::WriteAllText((Join-Path $dirA 'c.bat'),"@echo off`r`nrem nothing here`r`n")
[IO.File]::WriteAllText((Join-Path $dirClean 'e.bat'),"@echo off`r`nrem nothing here either`r`n")

function Scan-AsPage([string[]]$Targets,[string]$Kind,[switch]$StopAtOnce){
    # UI\SecurityPage.ps1: the scan's own line and the line that saves, copied. New version: lines 2076 and 2102; 5.29.0: 1717 and 1743.
    $sh=[hashtable]::Synchronized(@{Files=0;Current='';Phase='Starting';Cancel=[bool]$StopAtOnce;Kind=$Kind;Found=[Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList))})
    if($new){ $back=@(Invoke-YumOwnScan -Targets $Targets -Shared $sh -Whole:($Kind -in 'Quick','Full')) }else{ $back=@(Invoke-YumOwnScan -Targets $Targets -Shared $sh) }
    # The scan's answer is the object with "Found"; anything else the function let out is only counted and named by its kind.
    $r=@($back | Where-Object { $null -ne $_ -and $_.PSObject.Properties['Found'] -and $_.PSObject.Properties['Files'] }) | Select-Object -Last 1
    if($back.Count -ne 1){ Say ('   the scan gave back {0} things, kinds: {1}' -f $back.Count,((@($back | ForEach-Object { if($null -eq $_){'nothing'}else{$_.GetType().Name} }) | Select-Object -First 8) -join ', ')) }
    if($null -eq $r){ Say 'NO RESULT: the scan gave back no answer with finds in it'; Say 'SUMMARY: no result'; exit 5 }
    $n=@($r.Found).Count
    if($new){ if($r.PSObject.Properties['Whole'] -and $r.Whole){ Save-YumOwnScanState -Files ([int]$r.Files) -Found $n -Rules ([int]$r.Rules) -Hashes ([int]$r.Hashes) } }
    else{ Save-YumOwnScanState -Files ([int]$r.Files) -Found $n -Rules ([int]$r.Rules) -Hashes ([int]$r.Hashes) }
    Say ('   scan ({0}{1}): {2} files, {3} found, message "{4}"' -f $Kind,$(if($StopAtOnce){', stopped at once'}else{''}),$r.Files,$n,$r.Message)
    return $r
}
$step=$null
try{
    $ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $App 'Core\HealthCheck.ps1'),[ref]$null,[ref]$null)
    $c=$ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.CommandElements.Count -ge 3 -and $n.CommandElements[1].Extent.Text -eq "'Virus scan'" },$true) | Select-Object -First 1
    if($c){ $step=[scriptblock]::Create($c.CommandElements[2].ScriptBlock.EndBlock.Extent.Text) }
}catch{ Say ('NOTE the Health check''s step could not be taken out: {0}' -f $_.Exception.Message) }
function Look([string]$Label){
    $s=Get-YumOwnScanState; $list=@(Get-YumLastScanFinds).Count; $green=$false; $names=@()
    if($step){ try{ foreach($r in @(& $step)){ if($null -eq $r){ continue }; $names+=('{0} | {1} | {2}' -f $r.State,$r.Name,$r.Text); if([string]$r.State -eq 'Good'){ $green=$true } } }catch{ $names+=('step error: '+$_.Exception.Message) } }
    Say ('   {0}: saved number of finds {1}; listed after a new start {2}; last scan {3}' -f $Label,$s.Found,$list,$(if($s.LastScan){([datetime]$s.LastScan).ToString('HH:mm:ss.fff')}else{'none'}))
    foreach($n in $names){ Say ('   Health check: '+$n) }
    return [pscustomobject]@{Found=[int]$s.Found;List=$list;Last=$s.LastScan;Green=$green;HasStep=[bool]$step}
}

# ---- K0 control: a whole scan finds the two files
[void](Scan-AsPage -Targets @($dirA) -Kind Full); $k0=Look 'after the whole scan'
if($k0.Found -ne 2 -or $k0.List -ne 2){ Say ('NO RESULT: the stand-in rule made {0} finds ({1} listed), not 2, so nothing below would prove anything' -f $k0.Found,$k0.List); Say 'SUMMARY: no result'; exit 5 }
Row $true 'K0-control' 'a whole scan found the 2 files, and they are listed'
$when=$k0.Last; Start-Sleep -Seconds 2

# ---- K1 a scan of one clean folder
[void](Scan-AsPage -Targets @($dirClean) -Kind Folder); $k=Look 'after a scan of one clean folder'
Row ($k.Found -eq 2 -and $k.List -eq 2 -and $k.Last -eq $when -and -not $k.Green) 'K1-one-folder' ('finds kept {0} of 2, listed {1}; the last whole scan''s time {2}; Health check green: {3}' -f $k.Found,$k.List,$(if($k.Last -eq $when){'unchanged'}else{'replaced'}),$(if($k.HasStep){$k.Green}else{'not read'}))

# ---- K2 a Quick scan stopped at once (no memory scan here)
[void](Scan-AsPage -Targets @($dirA) -Kind Quick -StopAtOnce); $k=Look 'after a stopped scan'
Row ($k.Found -eq 2 -and $k.List -eq 2 -and $k.Last -eq $when -and -not $k.Green) 'K2-stopped' ('finds kept {0} of 2, listed {1}; the last whole scan''s time {2}; Health check green: {3}' -f $k.Found,$k.List,$(if($k.Last -eq $when){'unchanged'}else{'replaced'}),$(if($k.HasStep){$k.Green}else{'not read'}))

# ---- K3 a scan of another folder that finds a third
[void](Scan-AsPage -Targets @($dirMore) -Kind Folder); $k=Look 'after a folder scan with one find'
Row ($k.Found -eq 3 -and $k.List -eq 3) 'K3-added' ('finds now {0}, listed {1}; 3 are on this machine' -f $k.Found,$k.List)

# ---- K4 (line 205) one of the found files is deleted. First a whole scan over both folders, so that both versions start from 3.
[void](Scan-AsPage -Targets @($dirA,$dirMore) -Kind Full); $k=Look 'after a whole scan over both folders'
if($k.Found -ne 3 -or $k.List -ne 3){ Say ('NOTE K4 shows nothing: the whole scan before it gave {0} finds ({1} listed), not 3' -f $k.Found,$k.List) }
else{ Remove-Item -LiteralPath $a -Force; $k=Look 'after one found file was deleted'
    Row ($k.Found -eq 2 -and $k.List -eq 2) 'K4-dealt-with' ('saved number {0}, listed {1}; 2 are still on this machine' -f $k.Found,$k.List) }
$when=$k.Last; Start-Sleep -Seconds 2

# ---- K5 all gone, then a whole scan: now "nothing found" is true
foreach($file in $a,$b,$d3){ if(Test-Path -LiteralPath $file){ Remove-Item -LiteralPath $file -Force } }; Start-Sleep -Seconds 2
[void](Scan-AsPage -Targets @($dirA,$dirMore) -Kind Full); $k=Look 'after a whole scan with nothing left'
Row ($k.Found -eq 0 -and $k.List -eq 0 -and $k.Last -ne $when) 'K5-clean-again' ('finds {0}, listed {1}; the last whole scan''s time {2}' -f $k.Found,$k.List,$(if($k.Last -ne $when){'new'}else{'old'}))

Say ('SUMMARY: part ScanKept, {0} rows, {1} failed. Not shown here: the page, its buttons, the short message after "Stop", a scan of a USB drive or a download by the page''s own code, the memory scan.' -f $script:Rows,$script:Fail)
exit $(if($script:Fail){1}else{0})
