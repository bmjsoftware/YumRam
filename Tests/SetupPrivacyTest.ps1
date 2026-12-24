#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.27.7 (issue #9): YUMRAM-Setup.exe shows the privacy policy and lets each feature that contacts a service on its own
# be switched off before YUMRAM first runs (/NoUpdateCheck /NoOnlineResearch /NoSharedResults when silent). The
# choices travel in install-choices.json and Core\Config.ps1 applies them once - only the three known true/false keys.
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
$failures=0
function Assert-That { param([bool]$Condition,[string]$Message) if($Condition){ Write-Host "PASS $Message" } else { Write-Host "FAIL $Message"; $script:failures++ } }

$work=Join-Path $env:TEMP ('yum-setup-privacy-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work -Force | Out-Null
try{
    # --- source checks
    $src=[IO.File]::ReadAllText((Join-Path $repoRoot 'Launcher\YumramSetup.cs'))
    Assert-That ($src -match 'PrivacyUrl = "https://bmjsoftware\.github\.io/privacy\.html"') 'Setup links the published privacy policy'
    Assert-That ($src -match 'new LinkLabel' -and $src -match 'Process\.Start\(new ProcessStartInfo\(PrivacyUrl\)') 'The policy link opens from the setup window'
    foreach($sw in '/NoUpdateCheck','/NoOnlineResearch','/NoSharedResults'){ Assert-That ($src.Contains('"'+$sw+'"')) "Silent switch $sw exists" }

    # --- build a setup with a tiny payload (VERSION + a stand-in YUMRAM.exe)
    $payload=Join-Path $work 'payload'; New-Item -ItemType Directory -Path $payload | Out-Null
    [IO.File]::WriteAllText((Join-Path $payload 'VERSION'),"9.9.9`r`n"); [IO.File]::WriteAllText((Join-Path $payload 'YUMRAM.exe'),'stand-in'); New-Item -ItemType Directory (Join-Path $payload 'App') | Out-Null; [IO.File]::WriteAllText((Join-Path $payload 'App\YUMRAM.ps1'),'# stand-in')
    $zip=Join-Path $work 'payload.zip'
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::CreateFromDirectory($payload,$zip)
    $exe=Join-Path $work 'setup.exe'
    $csc=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    $refs=@('System.Windows.Forms.dll','System.Drawing.dll','System.IO.Compression.dll','System.IO.Compression.FileSystem.dll','Microsoft.CSharp.dll','System.Core.dll') | ForEach-Object { '/reference:'+$_ }
    $out=& $csc /nologo /target:winexe ('/out:'+$exe) ('/resource:'+$zip+',YUMRAM.zip') @refs (Join-Path $repoRoot 'Launcher\YumramSetup.cs') (Join-Path $repoRoot 'Launcher\SafeZip.cs') 2>&1
    Assert-That ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $exe)) ('Setup compiles ' + (($out | Out-String).Trim()))

    function Invoke-TestSetup { param([string]$Dir,[string[]]$Switches)
        $a=@('/S','/NoLaunch','/Look=0','/NoRegister','/NoShortcuts',('"/D={0}"' -f $Dir))+$Switches
        $p=Start-Process -FilePath $exe -ArgumentList $a -Wait -PassThru -WindowStyle Hidden; return $p.ExitCode }

    $d1=Join-Path $work 'inst1'
    $code=Invoke-TestSetup -Dir $d1 -Switches @('/NoUpdateCheck','/NoSharedResults')
    $cf=Join-Path $d1 'install-choices.json'
    Assert-That ($code -eq 0 -and (Test-Path -LiteralPath (Join-Path $d1 'VERSION'))) 'Silent install works'
    $c=$null; try{ $c=Get-Content -LiteralPath $cf -Raw | ConvertFrom-Json }catch{}
    Assert-That ($null -ne $c -and $c.UpdateCheckEnabled -eq $false -and $c.CommunityUseShared -eq $false -and $null -eq $c.PSObject.Properties['EnableOnlineResearch']) 'Each switch turns only its feature off'

    $d2=Join-Path $work 'inst2'
    [void](Invoke-TestSetup -Dir $d2 -Switches @())
    Assert-That (-not (Test-Path -LiteralPath (Join-Path $d2 'install-choices.json'))) 'A silent install without switches keeps the current choices (no file)'

    # --- YUMRAM applies the file once, only known true/false keys
    . (Join-Path $repoRoot 'Core\Config.ps1')
    function Write-YumLog { param($m) }
    $script:Yum=@{ConfigDirectory=$d1;Config=@{UpdateCheckEnabled=$true;EnableOnlineResearch=$true;CommunityUseShared=$true;UpdateRepository='bmjsoftware/YumRam'}}
    Import-YumInstallChoices
    Assert-That ($script:Yum.Config.UpdateCheckEnabled -eq $false -and $script:Yum.Config.CommunityUseShared -eq $false -and $script:Yum.Config.EnableOnlineResearch -eq $true) 'Choices are applied to the settings'
    Assert-That (-not (Test-Path -LiteralPath $cf)) 'The choices file is removed after it is applied'

    # 5.28.8 (QA): a first run from the command line (which never saves settings) must not use up the choices.
    [IO.File]::WriteAllText($cf,'{"UpdateCheckEnabled":false,"EnableOnlineResearch":false}')
    $script:Yum.Config.UpdateCheckEnabled=$true; $script:Yum.Config.EnableOnlineResearch=$true
    $script:YumConfigNotSaved=$true
    Import-YumInstallChoices
    Assert-That ($script:Yum.Config.UpdateCheckEnabled -eq $false -and $script:Yum.Config.EnableOnlineResearch -eq $false -and (Test-Path -LiteralPath $cf)) 'A run that does not save (the command line) follows the choices and keeps the file'
    $script:YumConfigNotSaved=$false
    $script:Yum.Config.UpdateCheckEnabled=$true; $script:Yum.Config.EnableOnlineResearch=$true
    Import-YumInstallChoices
    Assert-That ($script:Yum.Config.UpdateCheckEnabled -eq $false -and $script:Yum.Config.EnableOnlineResearch -eq $false -and -not (Test-Path -LiteralPath $cf)) 'The next real start still applies them, then removes the file'
    $script:Yum.Config.EnableOnlineResearch=$true
    $cli=[IO.File]::ReadAllText((Join-Path $repoRoot 'App\Cli.ps1'))
    Assert-That ($cli.IndexOf('$script:YumConfigNotSaved=$true') -gt 0 -and $cli.IndexOf('$script:YumConfigNotSaved=$true') -lt $cli.IndexOf('[void](Initialize-YumConfig)')) 'The command line says it does not save before it loads the settings'
    [IO.File]::WriteAllText($cf,'{"UpdateRepository":"evil/repo","EnableOnlineResearch":"false","UpdateCheckEnabled":true}')
    $script:Yum.Config.UpdateCheckEnabled=$false
    Import-YumInstallChoices
    Assert-That ($script:Yum.Config.UpdateRepository -eq 'bmjsoftware/YumRam') 'Unknown keys in the file are ignored'
    Assert-That ($script:Yum.Config.EnableOnlineResearch -eq $true -and $script:Yum.Config.UpdateCheckEnabled -eq $true) 'Only real true/false values are taken'

    [IO.File]::WriteAllText($cf,'not json')
    Import-YumInstallChoices
    Assert-That (-not (Test-Path -LiteralPath $cf)) 'A broken file is removed without stopping YUMRAM'

    # 5.28.9 (QA, release blocker): the real window start order - strict mode, Bootstrap, Initialize-YumConfig - with
    # Setup's install-choices.json present. 5.28.8 threw here (a variable only the command line sets), so YUMRAM never
    # opened after an install from the setup window. In its own process, like App\YUMRAM.ps1.
    $sd=Join-Path $work 'first-start'; New-Item -ItemType Directory -Path $sd -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $sd 'install-choices.json'),"{`r`n  `"UpdateCheckEnabled`": false,`r`n  `"EnableOnlineResearch`": true,`r`n  `"CommunityUseShared`": false`r`n}`r`n")
    $child=Join-Path $work 'first-start.ps1'
    $childLines=@(
        'param([string]$Repo,[string]$Data)'
        'Set-StrictMode -Version Latest'
        '$ErrorActionPreference=''Stop'''
        'try{'
        '    . (Join-Path $Repo ''App\Bootstrap.ps1'')'
        '    $global:TestRt=${function:New-YumRamRuntime}; $global:TestData=$Data'
        '    function New-YumRamRuntime { $r=& $global:TestRt; $r.ConfigDirectory=$global:TestData; return $r }'
        '    function Test-YumTestWritingRealConfig { return $false }'
        '    Initialize-YumConfig'
        '    $c=$script:Yum.Config'
        '    ''OK|{0}|{1}|{2}|{3}'' -f $c[''UpdateCheckEnabled''],$c[''EnableOnlineResearch''],$c[''CommunityUseShared''],[IO.File]::Exists((Join-Path $Data ''install-choices.json''))'
        '}catch{ ''ERROR|''+$_.Exception.Message }')
    [IO.File]::WriteAllText($child,(($childLines -join "`r`n")+"`r`n"),(New-Object Text.UTF8Encoding $true))
    $out=@(& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $child -Repo $repoRoot -Data $sd 2>&1 | ForEach-Object { [string]$_ })
    $res=[string]($out | Where-Object { $_ -match '^(OK|ERROR)\|' } | Select-Object -Last 1)
    Assert-That ($res -like 'OK|*') ('A window start with Setup''s choices waiting loads (strict mode): {0}' -f ($out -join ' / '))
    Assert-That ($res -eq 'OK|False|True|False|False') ('The first start applies the three choices and removes the file: {0}' -f $res)
    Assert-That ([IO.File]::Exists((Join-Path $sd 'config.json'))) 'The first start saves the settings with the choices in them'

    # --- the interactive window shows what an upgrade chose before
    $asm=[Reflection.Assembly]::Load([IO.File]::ReadAllBytes($exe))
    $cc=$asm.GetType('YumramSetup').GetMethod('CurrentChoice',[Reflection.BindingFlags]'Public,Static')
    [IO.File]::WriteAllText((Join-Path $d2 'config.json'),"{`r`n  `"EnableOnlineResearch`": false,`r`n  `"UpdateCheckEnabled`":true`r`n}")
    Assert-That (-not $cc.Invoke($null,[object[]]@([string]$d2,'EnableOnlineResearch',$true)) -and $cc.Invoke($null,[object[]]@([string]$d2,'UpdateCheckEnabled',$false))) 'An upgrade starts from the choices saved before'
    Assert-That ($cc.Invoke($null,[object[]]@([string]$d2,'CommunityUseShared',$true)) -and $cc.Invoke($null,[object[]]@([string](Join-Path $work 'none'),'UpdateCheckEnabled',$true))) 'A missing setting or a fresh install uses the default'
}finally{
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
if($failures){ Write-Host "SetupPrivacyTest FAILED ($failures)."; exit 1 }
Write-Host 'SetupPrivacyTest PASSED.'
