#requires -Version 5.1
# 5.27.8 (audit): leftover cleanup never offers a drive root, a folder that holds a protected one, or a game library.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}

foreach($bad in 'D:\','D:','E:\','C:\','C:\Users',$env:USERPROFILE,(Join-Path $env:LOCALAPPDATA 'Programs'),(Join-Path $env:ProgramFiles 'Common Files'),'D:\SteamLibrary','D:\SteamLibrary\steamapps','D:\SteamLibrary\steamapps\common','E:\Games',('\'+'\server\share')){
    Assert-That (-not (Test-YumLeftoverFolderAllowed -Full $bad)) ('Must never be offered as a leftover: {0}' -f $bad)
}
foreach($ok in 'D:\Tools\OldApp',(Join-Path $env:ProgramFiles 'Some Vendor\Old App'),'D:\SteamLibrary\steamapps\common\Some Game','D:\OldApp'){
    Assert-That (Test-YumLeftoverFolderAllowed -Full $ok) ('A normal install folder should still be allowed: {0}' -f $ok)
}
Assert-That ((Get-YumFolderDepth -Full 'D:\') -eq 0 -and (Get-YumFolderDepth -Full 'D:\A') -eq 1 -and (Get-YumFolderDepth -Full 'D:\A\B') -eq 2) 'Folder depth'

# An uninstall entry whose install folder is a drive root lists no folder at all.
$fake=[pscustomobject]@{Name='Zzq Fake Program';Publisher='';InstallLocation=($env:SystemDrive+'\');Kind='Desktop';RegistryPath='HKCU:\Fake';KeyName='Fake';DisplayIcon='';UninstallString=''}
$rows=@(Find-YumProgramLeftovers -Program $fake -OtherPrograms @())
Assert-That (@($rows | Where-Object { $_.Type -eq 'Folder' -and $_.Path.TrimEnd('\') -eq $env:SystemDrive }).Count -eq 0) 'A drive root must never be listed'

# A folder at the top of a drive is listed but never ticked.
$box=Join-Path $env:TEMP ('yum-lo-'+[guid]::NewGuid().ToString('N'))
try{
    New-Item -ItemType Directory -Path (Join-Path $box 'Zzq Fake Program') -Force | Out-Null
    $fake2=[pscustomobject]@{Name='Zzq Fake Program';Publisher='';InstallLocation=(Join-Path $box 'Zzq Fake Program');Kind='Desktop';RegistryPath='HKCU:\Fake2';KeyName='Fake2';DisplayIcon='';UninstallString=''}
    $r2=@(Find-YumProgramLeftovers -Program $fake2 -OtherPrograms @() | Where-Object Type -eq 'Folder')
    Assert-That ($r2.Count -ge 1 -and [bool]$r2[0].Ticked) 'A normal install folder is still found and ticked'
}finally{ Remove-Item -LiteralPath $box -Recurse -Force -ErrorAction SilentlyContinue }
'LeftoverSafetyTest passed'
