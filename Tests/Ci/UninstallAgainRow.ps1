#requires -Version 5.1
# YUMRAM QA (28 Dec 2026, issue 158, a point about uninstalling): does installing YUMRAM again and uninstalling it once more
# remove the parts that need administrator rights, when an earlier uninstall left them behind?
#   A1  set up with the published version's own functions: ad and tracker blocking, "Start without asking"; plus a stand-in
#       for a VPN tunnel (a service that never runs and the VPN folders with a text file)
#   A2  the state an uninstall leaves when these parts stay: YUMRAM's folder and its entry in the Apps list are gone (made by this test)
#   A3  installed again into the same folder: are the parts still there?
#   A4  the uninstall from the Apps list (quiet): are all of them gone, and does a website still load?
# LIMITS, said in the result: this machine never asks, so neither the question nor a "No" is seen; no real VPN tunnel;
# only the folder that Setup suggests. GitHub's machines only.
param([Parameter(Mandatory=$true)][string]$Out,[string]$Tag='v5.29.2',[string]$SecondTag='v5.29.0',[string]$Label='')
$ErrorActionPreference='Stop'; Set-StrictMode -Version 2
if([string]$env:GITHUB_ACTIONS -ne 'true'){ throw 'This runs only on a GitHub Actions machine, never on a PC.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$script:OutFile=Join-Path $Out 'uninstall-again.txt'; $script:Bad=0
function Clean([string]$t){ $t=(($t -replace '\s+',' ') -replace '(?i)[a-z]:\\Users\\[^\\\s";]+','<profile>') -replace '\S+@\S+','[address]' -replace 'S-1-5-21[-\d]+','<account>'; if($t.Length -gt 400){ $t=$t.Substring(0,400) }; return $t }
function Say([string]$t){ $l=('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'),(Clean $t)); Write-Host $l; Add-Content -LiteralPath $script:OutFile -Value $l }
function Row([string]$Step,[bool]$Ok,[string]$Text){ if(-not $Ok){ $script:Bad++ }; $l=('{0}: {1}' -f $(if($Ok){'PASS'}else{'FAIL'}),(Clean $Text)); Say ('ROW {0}: {1}' -f $Step,$l); Write-Host ('::notice title=QA uninstall again {0} {1}::{2}' -f $Label,$Step,$l) }
function Invoke-Native([scriptblock]$Call){ $e=$ErrorActionPreference; $ErrorActionPreference='Continue'; try{ return @(& $Call 2>&1 | ForEach-Object { [string]$_ }) }finally{ $ErrorActionPreference=$e } }
function Test-Web{ foreach($u in 'https://www.example.com/','https://www.wikipedia.org/'){ try{ if([int](Invoke-WebRequest -Uri $u -UseBasicParsing -TimeoutSec 30).StatusCode -eq 200){ return $true } }catch{} }; return $false }

Set-MpPreference -SubmitSamplesConsent NeverSend -ErrorAction Stop; Start-Sleep 3
if([string][int](Get-MpPreference -ErrorAction Stop).SubmitSamplesConsent -ne '2'){ throw 'NOT RUN: sample sending is not off.' }
Say 'Defender: samples not sent; not equal to a home PC with Windows'' defaults'
$t0=Get-Date

# ---- the published setups, equal to the release's own checksums: the first one leaves the parts, the second one is installed again
function Get-Setup([string]$T){
    $n='YUMRAM-Setup-{0}.exe' -f $T.TrimStart('v')
    $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$T" }; if($LASTEXITCODE){ throw 'NOT RUN: the release was not read.' }
    $want=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $want=$Matches[1] } }
    if(-not $want){ throw 'NOT RUN: no published checksum.' }
    $d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $T --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw 'NOT RUN: the setup was not fetched.' }
    $f=Join-Path $d $n; if((Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash -ne $want){ throw 'NOT RUN: not the published file.' }
    return $f
}
$v=$Tag.TrimStart('v'); $setup=Get-Setup $Tag; $setup2=Get-Setup $SecondTag
$os=Get-CimInstance Win32_OperatingSystem; $lua=''; try{ $lua=[string](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System').EnableLUA }catch{}
Say ('Machine: {0} build {1}; YUMRAM {2}, published; Windows'' question switched on here: {3} (1 = yes)' -f $os.Caption,$os.BuildNumber,$v,$lua)

$dir=Join-Path $env:LOCALAPPDATA 'Programs\YUMRAM'; $entry='HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\YUMRAM'
$hosts=Join-Path ([Environment]::SystemDirectory) 'drivers\etc\hosts'; $pd=Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'YUMRAM'
$copyBase=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'BMJ Software\YUMRAM NoPrompt'; $svc='YumTunnel$QaStandIn'
$hosts0=[IO.File]::ReadAllBytes($hosts)
function Install-Yum([string]$File){
    $p=Start-Process -FilePath $File -ArgumentList '/S','/NoLaunch' -PassThru; if(-not $p.WaitForExit(300000)){ throw 'NOT RUN: the setup did not finish.' }
    if(-not (Test-Path -LiteralPath (Join-Path $dir 'YUMRAM.exe')) -or -not (Test-Path $entry)){ throw ('NOT RUN: not installed in the suggested folder (exit {0}).' -f $p.ExitCode) }
}
function Get-Parts{
    $r=[ordered]@{}
    $r['ad blocking']=[IO.File]::ReadAllText($hosts).Contains('# >>> YUMRAM ad and tracker blocking - start')
    [void](Invoke-Native { schtasks.exe /Query /TN YUMRAM }); $r['start task']=($LASTEXITCODE -eq 0)
    $r['admin-only copy']=(@(Get-ChildItem -LiteralPath $copyBase -Directory -Force -ErrorAction SilentlyContinue).Count -gt 0)
    $r['VPN service']=($null -ne (Get-Service -Name $svc -ErrorAction SilentlyContinue))
    $r['VPN folders']=((Test-Path -LiteralPath (Join-Path $pd 'Vpn')) -or (Test-Path -LiteralPath (Join-Path $pd 'VpnStatus')))
    $r['results folder']=(Test-Path -LiteralPath (Join-Path $pd 'Results'))
    return $r
}
function Show-Parts($P){ return ((@($P.Keys) | ForEach-Object { '{0} {1}' -f $_,$(if($P[$_]){'there'}else{'gone'}) }) -join ', ') }

try{
    Install-Yum $setup
    $act=Join-Path $Out 'act.ps1'
    [IO.File]::WriteAllText($act,@'
param([string]$Dir)
$ErrorActionPreference="Stop"; . (Join-Path $Dir "App\Bootstrap.ps1"); Initialize-YumConfig
$h=Start-YumHostsBlockChange -On $true; if(-not $h.Proc.WaitForExit(180000)){ throw "ad blocking did not finish" }
"DID ad blocking: on=$((Get-YumHostsBlockState).On) sites=$((Get-YumHostsBlockState).Count)"
$r=Set-YumElevationChoice -Mode NoPrompt -StartWithWindows $false; "DID start without asking: ok=$($r.Success) $($r.Message)"
'@,(New-Object Text.UTF8Encoding $false))
    foreach($l in (Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $act -Dir $dir })){ if($l.Trim()){ Say $l } }
    foreach($f in 'Vpn','VpnStatus'){ $x=Join-Path $pd $f; New-Item -ItemType Directory -Path $x -Force | Out-Null; [IO.File]::WriteAllText((Join-Path $x 'qa.txt'),'stand-in') }
    [void](New-Service -Name $svc -BinaryPathName ('"{0}"' -f (Join-Path ([Environment]::SystemDirectory) 'where.exe')) -StartupType Manual -DisplayName 'QA stand-in')
    $p1=Get-Parts; $all=(@($p1.Values | Where-Object { -not $_ }).Count -eq 0); Row 'A1' $all ('set up: '+(Show-Parts $p1)); if(-not $all){ throw 'NOT RUN: the start was not as needed.' }

    # what an uninstall removes without administrator rights; the other parts are not touched
    Get-CimInstance Win32_Process | Where-Object { [string]$_.ExecutablePath -like "$dir*" -or ([string]$_.Name -eq 'powershell.exe' -and [string]$_.CommandLine -like "*$dir*") } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Start-Sleep 2; Remove-Item -LiteralPath $dir -Recurse -Force; Remove-Item -Path $entry -Recurse -Force
    $p2=Get-Parts; $all=(@($p2.Values | Where-Object { -not $_ }).Count -eq 0); Row 'A2' ($all -and -not (Test-Path -LiteralPath $dir) -and -not (Test-Path $entry)) ('YUMRAM is gone, these parts stayed: '+(Show-Parts $p2))

    Install-Yum $setup2; Say ('installed again: version {0}' -f ([IO.File]::ReadAllText((Join-Path $dir 'VERSION')).Trim()))
    $p3=Get-Parts; Row 'A3' (@($p3.Values | Where-Object { -not $_ }).Count -eq 0) (('installed again ({0}, the first was {1}), before the second uninstall: ' -f $SecondTag,$Tag)+(Show-Parts $p3))

    $q=[string](Get-ItemProperty $entry).QuietUninstallString; if($q -notmatch '^"([^"]+)"\s*(.*)$'){ throw 'NOT RUN: no uninstall entry.' }
    $x=Start-Process -FilePath $Matches[1] -ArgumentList $Matches[2] -PassThru; if(-not $x.WaitForExit(280000)){ throw 'the uninstall did not finish' }; Start-Sleep 10
    $p4=Get-Parts; $gone=(@($p4.Values | Where-Object { $_ }).Count -eq 0)
    Row 'A4' ($gone -and -not (Test-Path -LiteralPath (Join-Path $dir 'YUMRAM.exe'))) ('after the second uninstall (exit {0}): {1}; program gone {2}' -f $x.ExitCode,(Show-Parts $p4),(-not (Test-Path -LiteralPath (Join-Path $dir 'YUMRAM.exe'))))
    $same=[BitConverter]::ToString([IO.File]::ReadAllBytes($hosts)) -eq [BitConverter]::ToString($hosts0)
    Row 'A5' (Test-Web) ('a website loads afterwards; Windows'' list of blocked sites is byte for byte as before YUMRAM: {0}' -f $same)
    $log=Join-Path ([IO.Path]::GetTempPath()) 'YUMRAM-uninstall.log'; if(Test-Path -LiteralPath $log){ foreach($l in (Get-Content -LiteralPath $log | Select-Object -Last 14)){ Say ('uninstall log: '+$l) } }
}catch{ $script:Bad++; $m=Clean ([string]$_.Exception.Message); Say ('STOPPED: '+$m); Write-Host ('::notice title=QA uninstall again {0} stopped::{1}' -f $Label,$m) }
$def=@(); try{ $def=@(Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-Windows Defender/Operational';Id=1116;StartTime=$t0} -ErrorAction Stop) }catch{}
Write-Host ('::notice title=QA uninstall again {0} Defender::reports since the start: {1}; samples not sent, not equal to a home PC' -f $Label,$def.Count); Say ('Defender reports since the start: {0}' -f $def.Count)
if($script:Bad){ exit 1 }; exit 0
