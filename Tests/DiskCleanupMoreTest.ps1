#requires -Version 5.1
# 5.27.7 (user: "research multiple disk cleaners ... one being BleachBit"): the new cleanup options.
# Old installers are tried ONLY on a throwaway folder made here, and go to the Recycle Bin.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
Initialize-YumDiskWalkType

$cats=@(Get-YumDiskJunkCategories)
$by=@{}; foreach($c in $cats){ $by[$c.Key]=$c }
Assert-That ($by.ContainsKey('DefenderBackup')) 'DefenderBackup category missing'
Assert-That ($by.ContainsKey('OldInstallers')) 'OldInstallers category missing'
$d=$by['DefenderBackup']
Assert-That ([bool]$d.Admin -and -not [bool]$d.Auto) 'Defender backup must need admin and not be automatic'
Assert-That (@($d.Roots).Count -eq 1 -and ([string]$d.Roots[0]) -like '*\Definition Updates\Backup') 'Defender backup must only touch Definition Updates\Backup'
foreach($c in $cats){ foreach($r in @($c.Roots)){ if($r -and (([string]$r -like '*Windows Defender\Quarantine*') -or ([string]$r -like '*Windows Defender\Scans*'))){ throw ('{0} touches Defender quarantine/history: {1}' -f $c.Key,$r) } } }
$o=$by['OldInstallers']
Assert-That ([bool]$o.TopOnly -and [bool]$o.Recycle -and $o.Advice -eq 'YourCall' -and -not [bool]$o.Auto) 'Old installers must be top-level, recycled, your call, never automatic'
Assert-That ([double]$o.MinAgeHours -ge 720) 'Old installers must be at least 30 days old'
$app=(@($by['AppCache'].Roots) -join '|')
Assert-That ($app -like '*Battle.net\BrowserCaches*' -and $app -like '*GOG.com\Galaxy\webcache*') 'Launcher caches missing from App caches'
Assert-That (-not ($app -like '*Galaxy\support*')) 'GOG support folder must never be cleaned'
Assert-That (-not ((@($by['DevCaches'].Roots) -join '|') -like '*.gradle*')) 'Gradle is a package store projects build from offline (5.15.8 rule): never cleaned'
Assert-That ((@($by['Logs'].Roots) -join '|') -like '*Windows Defender\Support*') 'Defender support logs missing'

# Top-level only, exact extension, age, and the Recycle Bin.
$box=Join-Path $env:TEMP ('yum-oldinst-'+[guid]::NewGuid().ToString('N'))
try{
    New-Item -ItemType Directory -Path (Join-Path $box 'PortableApp') -Force | Out-Null
    $old=(Get-Date).AddDays(-40)
    foreach($n in 'setup.exe','tool.msi','PortableApp\app.exe','photo.jpg','weird.exe_'){ $p=Join-Path $box $n; Set-Content -LiteralPath $p -Value ('x'*500); (Get-Item -LiteralPath $p).LastWriteTime=$old; (Get-Item -LiteralPath $p).CreationTime=$old }
    Set-Content -LiteralPath (Join-Path $box 'fresh.exe') -Value 'new'
    $cat=[pscustomobject]@{Key='T';Name='Test installers';MinAgeHours=720;Patterns=$o.Patterns;Roots=@($box);TopOnly=$true;Recycle=$true;Admin=$false}
    $found=@(Get-YumTopLevelFiles -Category $cat | ForEach-Object { $_.Name } | Sort-Object)
    Assert-That (($found -join ',') -eq 'setup.exe,tool.msi') ('Expected setup.exe,tool.msi, got {0}' -f ($found -join ','))
    Add-Type -AssemblyName Microsoft.VisualBasic
    foreach($fi in @(Get-YumTopLevelFiles -Category $cat)){ [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($fi.FullName,[Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs,[Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin) }
    Assert-That (-not (Test-Path (Join-Path $box 'setup.exe'))) 'setup.exe should be gone'
    foreach($k in 'PortableApp\app.exe','photo.jpg','fresh.exe','weird.exe_'){ Assert-That (Test-Path (Join-Path $box $k)) ('{0} must be kept' -f $k) }
    # Take the test files back out of the Recycle Bin so the test leaves nothing behind.
    $sh=New-Object -ComObject Shell.Application; $bin=$sh.NameSpace(10)
    foreach($it in @($bin.Items())){ try{ $orig=[string]$bin.GetDetailsOf($it,1); if($orig -eq $box){ Remove-Item -LiteralPath $it.Path -Force -Recurse -ErrorAction SilentlyContinue } }catch{} }
}finally{ Remove-Item -LiteralPath $box -Recurse -Force -ErrorAction SilentlyContinue }

# Measure counts the new categories without touching anything.
$m=@(Measure-YumDiskJunk)
Assert-That (@($m | Where-Object Key -eq 'OldInstallers').Count -eq 1) 'Measure should list Old installers'
Assert-That (-not (@($m | Where-Object Key -eq 'OldInstallers')[0].Selected)) 'Old installers must never be ticked by default'
'DiskCleanupMoreTest passed'
