#requires -Version 5.1
# One-off, GitHub's machines only: which states can be made there for a look at YUMRAM's pages?
#  A  preinstalled Windows apps on YUMRAM's list, and what the list says once one has something saved
#  B  drives: what Windows says about their health, also without its storage service and with a lost drive in a pool
#  C  Wi-Fi: what Windows answers without a card
$ErrorActionPreference='Continue'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'Only on GitHub.' }
$repo=(Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
$os=Get-CimInstance Win32_OperatingSystem
'SYSTEM {0} | {1} | elevated {2}' -f $os.Caption,$os.Version,(Test-YumIsElevated)

'--- A apps'
$l=Get-YumWindowsBloatList
'list read: {0}, on YUMRAM''s list: {1}' -f $l.Read,@($l.Apps).Count
foreach($a in $l.Apps){ $d=Get-YumBloatAppData -PackageFamilyName $a.PackageFamilyName; 'APP {0} | {1} | saved files {2}, unread {3}' -f $a.Name,$a.Suggest,$d.Files,$d.Unread }
$pick=@($l.Apps | Where-Object { $_.Suggest -eq 'Remove' }) | Select-Object -First 1
if($pick){
    $dir=Join-Path $env:LOCALAPPDATA ('Packages\'+$pick.PackageFamilyName+'\LocalState'); [void](New-Item -ItemType Directory -Force -Path $dir)
    Set-Content -LiteralPath (Join-Path $dir 'made-up.txt') -Value 'made-up'
    $n=@((Get-YumWindowsBloatList).Apps | Where-Object { $_.PackageName -eq $pick.PackageName })[0]
    'WITH A SAVED FILE {0}: was {1}, is {2}' -f $pick.Name,$pick.Suggest,$n.Suggest
}else{ 'no app with "Remove" here' }

'--- B drives'
$show={ param($t)
    $d=@(Get-YumDriveHealth); '{0}: {1} drive(s)' -f $t,$d.Count
    foreach($x in $d){ $i=Get-YumDriveHealthItem -Drive $x; '  WINDOWS {0} | {1} | {2} || YUMRAM {3} | {4}' -f $x.Name,$x.Health,$x.Status,$i.State,$i.Name }
}
& $show 'as it is'
$tmp=Join-Path $env:RUNNER_TEMP 'states'; [void](New-Item -ItemType Directory -Force -Path $tmp)
$dp={ param([string[]]$lines) $f=Join-Path $tmp 'dp.txt'; Set-Content -LiteralPath $f -Value $lines -Encoding ASCII; $null=& diskpart.exe /s $f; 'diskpart exit {0}' -f $LASTEXITCODE }
foreach($i in 1..3){ & $dp @(('create vdisk file="{0}\d{1}.vhdx" maximum=6000 type=expandable' -f $tmp,$i),'attach vdisk') }
Start-Sleep -Seconds 5
& $show 'three made-up drives'
try{
    $can=@(Get-PhysicalDisk -CanPool $true -ErrorAction Stop); 'can be pooled: {0}' -f $can.Count
    [void](New-StoragePool -FriendlyName 'TestPool' -StorageSubSystemFriendlyName (Get-StorageSubSystem | Select-Object -First 1).FriendlyName -PhysicalDisks $can -ErrorAction Stop)
    [void](New-VirtualDisk -StoragePoolFriendlyName 'TestPool' -FriendlyName 'TestSpace' -Size 2GB -ResiliencySettingName Mirror -ErrorAction Stop)
    & $show 'in a pool'
    & $dp @(('select vdisk file="{0}\d2.vhdx"' -f $tmp),'detach vdisk')
    Start-Sleep -Seconds 15
    & $show 'one drive taken away'
}catch{ 'POOL: {0}' -f $_.Exception.Message }
foreach($s in 'smphost'){ try{ Stop-Service $s -Force -ErrorAction Stop; Set-Service $s -StartupType Disabled -ErrorAction Stop; '{0} is off' -f $s }catch{ '{0}: {1}' -f $s,$_.Exception.Message } }
Start-Sleep -Seconds 3
& $show 'without the storage service'

'--- C Wi-Fi'
$w=@(& netsh.exe wlan show interfaces 2>&1); 'netsh exit {0}: {1}' -f $LASTEXITCODE,(($w -join ' ').Trim())
$svc=Get-Service WlanSvc -ErrorAction SilentlyContinue; 'WlanSvc: {0}' -f $(if($svc){$svc.Status}else{'not there'})
$p=Get-YumNetworkPlace; 'place: Wifi {0}, Open {1}, Online {2}' -f $p.Wifi,$p.Open,$p.Online
'DONE'
