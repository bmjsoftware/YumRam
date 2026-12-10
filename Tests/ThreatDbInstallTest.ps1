#requires -Version 5.1
# 5.28.4 (GitHub #11): the threat database is installed all or nothing. A bad, incomplete or unloadable database, or
# one that stops halfway, leaves the database in use exactly as it was; the old one is kept as last known good, and an
# update interrupted between the two folder renames is undone at the next start. Offline, in a throw-away folder.
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
$tmp=Join-Path ([IO.Path]::Combine($env:LOCALAPPDATA,'Temp')) ('yum-tdb-test-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
$script:Yum.ConfigDirectory=$tmp; $script:Yum.ConfigFile=(Join-Path $tmp 'config.json')
Add-Type -AssemblyName System.IO.Compression.FileSystem
$u8=New-Object Text.UTF8Encoding $false
function New-TestDb {
    # A small database zip. $Files: name -> text. $Listed: the names the manifest lists ($null = no Files entry).
    param([string]$Name,[hashtable]$Files,[string[]]$Listed,[string]$Version='20261210')
    $d=Join-Path $tmp ('src-'+$Name); New-Item -ItemType Directory $d -Force | Out-Null
    foreach($k in $Files.Keys){ [IO.File]::WriteAllText((Join-Path $d $k),[string]$Files[$k],$u8) }
    $m=[ordered]@{Version=$Version;Built='2026-12-10T00:00:00Z';RuleFiles=1;Sources=@([ordered]@{Name='test';Licence='test only'})}
    if($null -ne $Listed){ $m.Files=$Listed }
    [IO.File]::WriteAllText((Join-Path $d 'yumram-threat-db.json'),($m | ConvertTo-Json -Depth 4),$u8)
    $z=Join-Path $tmp ($Name+'.zip'); [IO.Compression.ZipFile]::CreateFromDirectory($d,$z); return $z
}
$rule='rule YUMRAM_Test_Rule { strings: $a = "yumram-test-marker-0f3c" condition: $a }'
$hash=('{0}:*:YUMRAM.Test.Hash:73' -f ('ab'*32))
try{
    $live=Get-YumThreatDbFolder
    [IO.File]::WriteAllText((Join-Path $live 'extensions.txt'),'# kept',$u8)   # not part of the zip; must survive

    # 1. A good database goes in; the old files are gone, other files stay, the manifest keeps its sources (provenance).
    $good=New-TestDb -Name good -Files @{'yumram_test.yar'=$rule;'yumram_test.hsb'=$hash} -Listed @('yumram_test.yar','yumram_test.hsb')
    $m=Install-YumThreatDbZip -Zip $good
    Assert-That ([string]$m.Version -eq '20261210') 'The good database installs.'
    Assert-That ([IO.File]::Exists((Join-Path $live 'yumram_test.yar')) -and [IO.File]::Exists((Join-Path $live 'extensions.txt'))) 'Its files are in place and extensions.txt is kept.'
    $info=Get-YumThreatDbInfo; Assert-That ([string]$info.Sources[0].Licence -eq 'test only') 'Source and licence of the database are kept.'
    Assert-That (-not [IO.Directory]::Exists($live+'.new')) 'No half-built folder is left.'

    # 2. A second good one: the first becomes last known good.
    $good2=New-TestDb -Name good2 -Files @{'yumram_two.yar'=$rule} -Listed @('yumram_two.yar') -Version '20261211'
    [void](Install-YumThreatDbZip -Zip $good2)
    Assert-That ([IO.File]::Exists((Join-Path $live 'yumram_two.yar')) -and -not [IO.File]::Exists((Join-Path $live 'yumram_test.yar'))) 'The new database replaces the old one completely.'
    Assert-That ([IO.File]::Exists((Join-Path ($live+'.previous') 'yumram_test.yar'))) 'The old database is kept as threat-db.previous.'

    function Get-LiveState { (@(Get-ChildItem -LiteralPath $live -File | Sort-Object Name | ForEach-Object { $_.Name+'='+(Get-FileHash -LiteralPath $_.FullName).Hash }) -join ';') }
    $before=Get-LiveState
    # 3. Refused, and the database in use is unchanged: wrong file name, a listed file missing, a file not listed,
    #    a rule file that does not load, no manifest version, no rules at all.
    $cases=[ordered]@{
        'foreign file'   = (New-TestDb -Name foreign -Files @{'yumram_x.yar'=$rule;'evil.exe'='MZ'} -Listed @('yumram_x.yar','evil.exe'))
        'missing file'   = (New-TestDb -Name missing -Files @{'yumram_x.yar'=$rule} -Listed @('yumram_x.yar','yumram_y.hsb'))
        'unlisted file'  = (New-TestDb -Name unlisted -Files @{'yumram_x.yar'=$rule;'yumram_y.yar'=$rule} -Listed @('yumram_x.yar'))
        'broken rule'    = (New-TestDb -Name broken -Files @{'yumram_x.yar'='rule Broken { strings: $a = "x" condition: '} -Listed @('yumram_x.yar'))
        'no version'     = (New-TestDb -Name nover -Files @{'yumram_x.yar'=$rule} -Listed @('yumram_x.yar') -Version '')
        'no rules'       = (New-TestDb -Name norules -Files @{'yumram_disabled.txt'='# none'} -Listed @('yumram_disabled.txt'))
    }
    foreach($k in $cases.Keys){
        $threw=$false; try{ [void](Install-YumThreatDbZip -Zip $cases[$k]) }catch{ $threw=$true; $msg=$_.Exception.Message }
        Assert-That $threw ('A database with a {0} must be refused.' -f $k)
        Assert-That ($msg -match 'not installed') ('The refusal says nothing was installed ({0}): {1}' -f $k,$msg)
        Assert-That ((Get-LiveState) -eq $before) ('The database in use is unchanged after a {0}.' -f $k)
    }

    # 4. Failure injected in the middle of the swap: the old database is put back at once.
    $script:Yum['TestThreatDbFailAt']='swap'
    $threw=$false; try{ [void](Install-YumThreatDbZip -Zip $good) }catch{ $threw=$true; $msg=$_.Exception.Message }
    $script:Yum['TestThreatDbFailAt']=$null
    Assert-That ($threw -and $msg -match 'previous one is still in use') "A swap that fails says so: $msg"
    Assert-That ((Get-LiveState) -eq $before) 'After a failed swap the previous database is in use, unchanged.'

    # 5. Stopped between the two renames (power cut): the next start puts the last good database back.
    Assert-That (-not [IO.Directory]::Exists($live+'.previous')) 'The rollback moved the previous database back into use.'
    [IO.Directory]::Move($live,$live+'.previous')
    Assert-That (-not [IO.Directory]::Exists($live)) 'Simulated: the live folder is missing.'
    $again=Get-YumThreatDbFolder
    Assert-That ($again -eq $live -and (Get-LiveState) -eq $before) 'The last good database is back after an interrupted update.'

    # 6. Update-YumThreatDb itself installs through the checked swap (no file-by-file copy into the live folder).
    $src=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\ClamAv.ps1'))
    $fn=$src.Substring($src.IndexOf('function Update-YumThreatDb {')); $fn=$fn.Substring(0,$fn.IndexOf("`nfunction "))
    Assert-That ($fn.Contains('Install-YumThreatDbZip -Zip $zip') -and -not $fn.Contains('Copy-Item')) 'Update-YumThreatDb uses the all-or-nothing install.'
    'ThreatDbInstallTest PASSED.'
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
