#requires -Version 5.1
# QA, 24 Dec 2026 (line 64, the part not tried yet): Windows gives no list of installed apps. Does the Health check
# then say "not checked", or does it say there is nothing left?
# GITHUB'S MACHINES ONLY. It stops at once anywhere else.
# The Health check's own step "Windows bloat" is taken out of the app's file and run as it is. Only Windows' answer is
# replaced: a stand-in for Windows' own command gives an error, or gives nothing. No app code is changed.
# It does NOT show the page, its counts line or the Windows bloat page.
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
$box=Join-Path $Out 'settings'; New-Item -ItemType Directory -Path $box -Force | Out-Null
$script:Yum.ConfigDirectory=$box; $script:Yum.ConfigFile=Join-Path $box 'config.json'
$knows=[bool](Get-Command Get-YumHealthNotMade -ErrorAction SilentlyContinue)
Say ('Machine: {0} build {1}; app {2}; this version {3} lines of checks that gave no answer' -f $os.Caption,$os.BuildNumber,$env:APP_REF,$(if($knows){'knows'}else{'does not know'}))

$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $App 'Core\HealthCheck.ps1'),[ref]$null,[ref]$null)
$cmd=$ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.CommandElements.Count -ge 3 -and $n.CommandElements[1].Extent.Text -eq "'Windows bloat'" },$true) | Select-Object -First 1
if(-not $cmd){ throw 'the step "Windows bloat" was not found in the Health check' }
$step=[scriptblock]::Create($cmd.CommandElements[2].ScriptBlock.EndBlock.Extent.Text)

function Look([string]$Label){
    $lines=@(); foreach($r in @(& $step)){ if($null -ne $r){ $lines+=$r } }
    $none=@($lines | Where-Object { $null -ne $_.PSObject.Properties['NotMade'] -and [bool]$_.NotMade })
    $fine=@($lines | Where-Object { [string]$_.State -eq 'Good' }); $zero=@($lines | Where-Object { [string]$_.Name -match '^0 preinstalled app' })
    foreach($r in $lines){ Say ('   {0}: {1} | {2} | {3}{4}' -f $Label,$r.State,$r.Name,$r.Text,$(if($none -contains $r){ ' | counted as not checked' }else{ '' })) }
    if(-not $lines.Count){ Say ('   {0}: the step gave no line at all' -f $Label) }
    return [pscustomobject]@{Lines=$lines.Count;None=$none.Count;Fine=$fine.Count;Zero=$zero.Count;Names=(@($lines | ForEach-Object { [string]$_.Name }) -join '; ')}
}

# H0: Windows answers as it does. Without this the other rows would prove nothing.
$real=@(Get-AppxPackage).Count; $h=Look 'Windows answers'
Row ($real -gt 0 -and $h.Lines -gt 0 -and $h.None -eq 0) 'H0-control' ('Windows lists {0} apps here; the step gives {1} line(s), not checked: {2}' -f $real,$h.Lines,$h.None)

# H1: Windows' command ends with an error (stand-in). A function of the same name is found before Windows' own command.
function Get-AppxPackage { throw 'stand-in: Windows gives no list' }
$h=Look 'Windows gives an error'
Row ($h.None -ge 1 -and $h.Fine -eq 0 -and $h.Zero -eq 0) 'H1-error' ('lines: {0}; counted as not checked: {1}; says "fine": {2}; says "0 preinstalled apps": {3}' -f $h.Names,$h.None,$h.Fine,$h.Zero)
Remove-Item function:Get-AppxPackage

# H2: Windows' command gives nothing back, without an error (stand-in).
function Get-AppxPackage { }
$h=Look 'Windows gives nothing'
Row ($h.None -ge 1 -and $h.Fine -eq 0 -and $h.Zero -eq 0) 'H2-nothing' ('lines: {0}; counted as not checked: {1}; says "fine": {2}; says "0 preinstalled apps": {3}' -f $h.Names,$h.None,$h.Fine,$h.Zero)
Remove-Item function:Get-AppxPackage

# H3: afterwards Windows answers again, and the step is as in H0 (the stand-in leaves nothing behind).
$h=Look 'Windows answers again'
Row ($h.Lines -gt 0 -and $h.None -eq 0) 'H3-back' ('the step gives {0} line(s), not checked: {1}' -f $h.Lines,$h.None)

Say ('SUMMARY: part HealthNoAnswer, {0} rows, {1} failed. Not shown here: the Health check page and its counts line, the Windows bloat page when Windows gives no list, any other check without an answer.' -f $script:Rows,$script:Fail)
if($script:Fail){ exit 1 }
