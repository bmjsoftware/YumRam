# 5.28.4: wipe free space (Disk cleanup page). Hard drives only, Windows' own cipher /w, the fill folder of a stopped
# wipe is removed without following links. No real wipe runs here (it would fill the drive).
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false

# Which drives can be wiped.
Assert-That ((Get-YumFreeSpaceWipeRefusal -Kind 'HDD' -Format 'NTFS') -eq '') 'An NTFS hard drive can be wiped.'
Assert-That ((Get-YumFreeSpaceWipeRefusal -Kind '' -Format 'NTFS' -Type 'Removable') -match 'USB stick') '5.28.5: a USB stick or memory card (Removable, kind unknown) is refused - flash wears out.'
Assert-That ((Get-YumFreeSpaceWipeRefusal -Kind '' -Format 'NTFS' -Type 'Fixed') -eq '') 'An external USB hard drive (Fixed, kind unknown) can still be wiped.'
Assert-That ((Get-YumFreeSpaceWipeRefusal -Kind 'SSD' -Format 'NTFS') -match 'SSD.*TRIM') 'An SSD is refused, with the reason.'
Assert-That ((Get-YumFreeSpaceWipeRefusal -Kind 'HDD' -Format 'FAT32') -match 'FAT32') 'A FAT32 drive is refused.'
Assert-That ((Get-YumFreeSpaceWipeRefusal -Kind 'HDD' -Format 'NTFS' -Type 'Network') -ne '') 'A network drive is refused.'
$rows=@(Get-YumFreeSpaceWipeDrives)
Assert-That ($rows.Count -ge 1) 'This PC''s drives are listed.'
foreach($r in $rows){ Assert-That ($r.Letter -match '^[A-Z]$' -and $r.Free -ge 0 -and $null -ne $r.Refusal) ("Drive row is complete: {0}" -f $r.Letter) }
$sys=@($rows | Where-Object { $_.Letter -eq $env:SystemDrive.Substring(0,1) })
if($sys.Count -and $sys[0].Kind -eq 'SSD'){ Assert-That ($sys[0].Refusal -match 'SSD') 'The SSD system drive is refused.' }

# How long it says it takes.
Assert-That ((Format-YumDuration (Get-YumFreeSpaceWipeEstimate 100GB)) -eq '51 min') ('100 GB free: '+(Format-YumDuration (Get-YumFreeSpaceWipeEstimate 100GB)))
Assert-That ((Format-YumDuration (Get-YumFreeSpaceWipeEstimate 500GB)) -eq '4 h 16 min') ('500 GB free: '+(Format-YumDuration (Get-YumFreeSpaceWipeEstimate 500GB)))
Assert-That ((Get-YumFreeSpaceWipeEstimate 1MB).TotalSeconds -eq 60) 'At least a minute.'
Assert-That ((Format-YumDuration ([TimeSpan]::FromHours(2))) -eq '2 h') 'Whole hours.'
$bad=''; try{ Start-YumFreeSpaceWipe -Letter 'C:\x' | Out-Null }catch{ $bad=$_.Exception.Message }; Assert-That ($bad -match 'drive letter') 'Only a drive letter is accepted.'
Assert-That (-not (Remove-YumFreeSpaceWipeLeftover -Letter '..')) 'Leftover removal takes only a drive letter.'
Assert-That ((& (Join-Path ([Environment]::SystemDirectory) 'cipher.exe') '/?' | Out-String) -match '/W') 'Windows'' cipher has /W.'

# A stopped wipe's fill folder is removed; a link in its place is removed as a link, never followed.
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('yum-wipe-'+[guid]::NewGuid().ToString('N')); $keep=Join-Path ([IO.Path]::GetTempPath()) ('yum-wipe-keep-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $tmp,$keep | Out-Null
$used=@([IO.DriveInfo]::GetDrives() | ForEach-Object { $_.Name.Substring(0,1) }); $L=@([char[]]'QRSTUVWXYZ' | ForEach-Object { [string]$_ } | Where-Object { $_ -notin $used } | Select-Object -First 1)
Assert-That ($L.Count -eq 1) 'A free drive letter for the test.'
$L=$L[0]
& subst.exe "${L}:" $tmp | Out-Null
try{
    Assert-That ([IO.Directory]::Exists("${L}:\")) 'Test drive is there.'
    New-Item -ItemType Directory "${L}:\EFSTMPWP" | Out-Null; [IO.File]::WriteAllBytes("${L}:\EFSTMPWP\EFS0.TMP",[byte[]](1..64)); [IO.File]::WriteAllText("${L}:\EFSTMPWP\EFS1.TMP",'x')
    [IO.File]::WriteAllText("${L}:\mine.txt",'user file')
    Assert-That (Remove-YumFreeSpaceWipeLeftover -Letter $L) 'Fill folder found.'
    Assert-That (-not [IO.Directory]::Exists("${L}:\EFSTMPWP")) 'Fill folder removed.'
    Assert-That ([IO.File]::Exists("${L}:\mine.txt")) 'Other files on the drive are untouched.'
    [IO.File]::WriteAllText((Join-Path $keep 'important.txt'),'keep me')
    & cmd.exe /c mklink /J "${L}:\EFSTMPWP" $keep | Out-Null
    Assert-That ([IO.Directory]::Exists("${L}:\EFSTMPWP")) 'Junction planted.'
    Assert-That (Remove-YumFreeSpaceWipeLeftover -Letter $L) 'Junction found.'
    Assert-That (-not [IO.Directory]::Exists("${L}:\EFSTMPWP")) 'Junction removed.'
    Assert-That ([IO.File]::Exists((Join-Path $keep 'important.txt'))) 'The junction''s target was not followed.'
    Assert-That (-not (Remove-YumFreeSpaceWipeLeftover -Letter $L)) 'Nothing left the second time.'
} finally {
    & subst.exe "${L}:" /D | Out-Null
    Remove-Item -LiteralPath $tmp,$keep -Recurse -Force -ErrorAction SilentlyContinue
}

# The page: a button, asks first, can be stopped, cleans up.
$pg=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\DiskCleanupPage.ps1')); $xa=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\DiskCleanup.xaml'))
Assert-That ($xa -match 'x:Name="Wipe"' -and $pg -match "'Wipe'" -and $pg -match 'Start-YumFreeSpaceWipeRun -Button') 'Disk cleanup has the Wipe free space button.'
Assert-That ($pg -match 'OKCancel' -and $pg -match 'Stop-YumFreeSpaceWipe -Process' -and $pg -match 'Remove-YumFreeSpaceWipeLeftover -Letter \$j\.Letter') 'It asks first, can be stopped and cleans up after itself.'
'FreeSpaceWipeTest passed'
