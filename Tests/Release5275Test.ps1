#requires -Version 5.1
# 5.27.5 (in-game test with Helldivers 2): YUMRAM's activity log was off. Tests had saved Logging=false into the real
# config.json, and Bootstrap wrote 50 lines per start (also per test) past the 5 MB rotation.
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$log=Join-Path $repoRoot 'YUMRAM.log'
$before= if(Test-Path -LiteralPath $log){ (Get-Item -LiteralPath $log).Length } else { -1 }
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
$after= if(Test-Path -LiteralPath $log){ (Get-Item -LiteralPath $log).Length } else { -1 }
Assert-That ($before -eq $after) ("Loading YUMRAM from a test writes nothing to the real log ({0} -> {1} bytes)." -f $before,$after)
$boot=[IO.File]::ReadAllText((Join-Path $repoRoot 'App\Bootstrap.ps1'))
Assert-That ($boot -notmatch "Bootstrap module: \{1\}") 'Bootstrap no longer logs one line per module.'
Assert-That ($boot -match 'Length -gt 5MB') 'Bootstrap log lines follow the 5 MB rotation.'

$tmp=Join-Path $env:TEMP ('yum-5275-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path (Join-Path $tmp 'Config') -Force | Out-Null
try{
    Copy-Item (Join-Path $repoRoot 'Config\default-config.json') (Join-Path $tmp 'Config\default-config.json')
    Copy-Item (Join-Path $repoRoot 'VERSION') (Join-Path $tmp 'VERSION')
    # 1. One-time repair: Logging=false without the marker comes back on.
    $u=Get-Content (Join-Path $repoRoot 'Config\default-config.json') -Raw | ConvertFrom-Json; $u.Logging=$false
    $u | ConvertTo-Json -Depth 8 | Set-Content (Join-Path $tmp 'config.json') -Encoding UTF8
    $script:Root=$tmp; Initialize-YumConfig
    Assert-That ([bool]$script:Yum.Config.Logging -and [bool]$script:Yum.Config.LoggingRepaired5275) 'Logging switched off by old tests is turned back on once.'
    # 2. After the repair, a deliberate false is kept.
    $script:Yum.Config.Logging=$false; [void](Save-YumConfig)
    Initialize-YumConfig
    Assert-That (-not [bool]$script:Yum.Config.Logging) 'Logging=false set after the repair is respected.'
    # 3. A test never saves into the real YUMRAM folder; a temp folder still saves.
    Assert-That (-not (Test-YumTestWritingRealConfig)) 'Saving into a temp folder is allowed.'
    $script:Yum.ConfigDirectory=$repoRoot; $script:Yum.ConfigFile=Join-Path $repoRoot 'config.json'
    Assert-That (Test-YumTestWritingRealConfig) 'Saving into the real YUMRAM folder from a test is detected.'
    $real=$script:Yum.ConfigFile; $h0= if(Test-Path -LiteralPath $real){ (Get-FileHash -LiteralPath $real).Hash } else { '' }
    $script:Yum.Config.Logging=$false; [void](Save-YumConfig)
    $h1= if(Test-Path -LiteralPath $real){ (Get-FileHash -LiteralPath $real).Hash } else { '' }
    Assert-That ($h0 -eq $h1) 'The real config.json is untouched by a test save.'
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'Release5275Test passed.'
