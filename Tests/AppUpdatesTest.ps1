#requires -Version 5.1
# 5.28.4 (GitHub #19): program updates through WinGet - exact package and source, holds, history, lists, automatic.
#  1. Reading WinGet's tables: any display language, wide (CJK) letters, shortened IDs, sentences after the table,
#     WinGet's pinned table, the same ID from two sources, unknown versions; unreadable output is "cannot verify".
#  2. Holds: "skip this version" ends with a newer version, "never" stays; rows on hold are never picked.
#  3. Publisher: remembered the first time; a change stops the update until you checked it.
#  4. Immediately before installing: same source, same version - or stop and ask to look again.
#  5. The WinGet command is bound to ID, source and version; unattended runs accept no agreement for you.
#  6. History: kept, newest first, capped, no profile paths.
#  7. A program list from another PC: only valid IDs from sources this PC has; nothing else is read from it.
#  8. Automatic updates: only programs you updated yourself before, same publisher, not on hold, not open, only while
#     you are away; anything else waits; every attempt is in the history.
#  9. This PC, read-only (when WinGet is installed).
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig; $script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
$tmp=Join-Path $env:TEMP ('yum-appupd-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
$oldDir=$script:Yum.ConfigDirectory; $script:Yum.ConfigDirectory=$tmp
$ell=[string][char]0x2026; $wide=[string][char]0x5FAE+[char]0x4FE1
$realRead=${function:Invoke-YumWingetRead}
try{
    # ---- 1. Tables
    $en=@('Name                    Id                     Version  Available Source','-------------------------------------------------------------------------',
          'Mozilla Firefox (x64)   Mozilla.Firefox        129.0    130.0     winget',
          'Notepad++               Notepad++.Notepad++    8.6      8.7       winget',
          'Notepad++               Notepad++.Notepad++    8.6      8.7.1     msstore',
          'Some Tool               Vendor.Tool            Unknown  2.0       winget',
          '4 upgrades available.')
    $r=@(ConvertFrom-YumWingetUpgradeTable -Lines $en)
    Assert-That ($r.Count -eq 4 -and $r[0].Name -eq 'Mozilla Firefox (x64)' -and $r[0].Source -eq 'winget' -and $r[2].Source -eq 'msstore' -and $r[3].Version -eq 'Unknown') 'English table: names with spaces, two sources for one ID, unknown version.'
    $fr=@('Nom                 ID                   Version   Disponible Source','----------------------------------------------------------------------',
          ($wide+' Chat           Tencent.WeChat       3.9.1     3.9.2      winget'),
          ('Very long name ab'+$ell+'  Some.Long.Id'+$ell+'        1.0       2.0        winget'),
          '2 mises a jour disponibles pour les applications installees.')
    $r=@(ConvertTo-YumWingetPackageRows -Table (@(Read-YumWingetTables -Lines $fr)[0]))
    Assert-That ($r.Count -eq 2) ('French table with a long sentence after it: 2 rows, got {0}.' -f $r.Count)
    Assert-That ($r[0].Id -eq 'Tencent.WeChat' -and $r[0].Available -eq '3.9.2' -and $r[0].Source -eq 'winget') 'Wide letters take two columns.'
    Assert-That ([bool]$r[1].Truncated -and -not [bool]$r[0].Truncated) 'A shortened ID is marked.'
    $pin=@($en[0..4]+@('','The following packages have an upgrade available, but require explicit targeting for upgrade:','Name   Id        Version Available Source','---------------------------------------------','Pinned Pin.Me    1.0     1.1       winget'))
    ${function:Invoke-YumWingetRead}={ param($Winget,$Arguments) [pscustomobject]@{Code=0;Lines=$script:FakeLines} }
    function Get-YumWingetPath { return 'C:\fake\winget.exe' }
    $script:FakeLines=$pin; $o=Get-YumOutdatedApps
    Assert-That ([bool]$o.Readable -and @($o.Apps).Count -eq 3 -and @($o.Pinned).Count -eq 1 -and $o.Pinned[0].Id -eq 'Pin.Me') 'WinGet''s pinned table is kept apart.'
    $script:FakeLines=@('Name Id','-----------------------------------','Something odd'); $o=Get-YumOutdatedApps
    Assert-That (-not [bool]$o.Readable -and @($o.Apps).Count -eq 0) 'A table YUMRAM cannot read: nothing guessed.'
    $script:FakeLines=@('No installed package has an available upgrade.'); $o=Get-YumOutdatedApps
    Assert-That ([bool]$o.Readable -and @($o.Apps).Count -eq 0) 'No table and success: up to date.'
    'Tables: OK'

    # ---- 2. Holds
    $ff=[pscustomobject]@{Name='Firefox';Id='Mozilla.Firefox';Version='129.0';Available='130.0';Source='winget';Truncated=$false}
    Set-YumAppHold -Id 'Mozilla.Firefox' -Source 'winget' -Mode Version -Version '130.0' -Name 'Firefox'
    Assert-That ($null -ne (Get-YumAppHold -App $ff)) 'Skipped version is held.'
    $ff2=[pscustomobject]@{Name='Firefox';Id='Mozilla.Firefox';Version='129.0';Available='131.0';Source='winget';Truncated=$false}
    Assert-That ($null -eq (Get-YumAppHold -App $ff2)) 'A newer version is offered again.'
    $ffStore=[pscustomobject]@{Name='Firefox';Id='Mozilla.Firefox';Version='129.0';Available='130.0';Source='msstore';Truncated=$false}
    Assert-That ($null -eq (Get-YumAppHold -App $ffStore)) 'A hold belongs to one source.'
    Set-YumAppHold -Id 'Vendor.Tool' -Source 'winget' -Mode Always
    $tool=[pscustomobject]@{Name='Tool';Id='Vendor.Tool';Version='1';Available='9';Source='winget';Truncated=$false}
    Assert-That ($null -ne (Get-YumAppHold -App $tool) -and @(Get-YumAppHolds).Count -eq 2) '"Never" holds every version, and holds are saved.'
    $rows=@(New-YumProgramRows -Apps @($ff,$tool,$ffStore))
    Assert-That (@($rows | Where-Object { [bool]$_.Pickable }).Count -eq 1 -and @($rows | Where-Object { $_.Action -eq 'resume' }).Count -eq 2) 'Held rows stay visible and are never picked.'
    Assert-That ($rows[2].Text -match 'Mozilla\.Firefox from msstore') 'A row names the exact package and its source.'
    Remove-YumAppHold -Id 'Vendor.Tool' -Source 'winget'; Assert-That ($null -eq (Get-YumAppHold -App $tool)) 'Update it again removes the hold.'
    $tr=[pscustomobject]@{Name='Long';Id=('Some.Long.Id'+$ell);Version='1';Available='2';Source='winget';Truncated=$true}
    $rows=@(New-YumProgramRows -Apps @($tr)); Assert-That (-not [bool]$rows[0].Pickable -and $rows[0].StateText -eq 'Check in WinGet') 'A shortened ID is shown but never updated.'
    'Holds: OK'

    # ---- 3. Publisher
    $i1=[pscustomobject]@{Read=$true;Publisher='Mozilla';Homepage='https://mozilla.org';InstallerType='exe';Version='130.0'}
    Assert-That ((Get-YumAppPublisherState -Id 'Mozilla.Firefox' -Source 'winget' -Info $i1) -eq 'New') 'First time: new.'
    [void](Update-YumAppKnown -Id 'Mozilla.Firefox' -Source 'winget' -Publisher 'Mozilla')
    Assert-That ((Get-YumAppPublisherState -Id 'Mozilla.Firefox' -Source 'winget' -Info $i1) -eq 'Same') 'Same publisher.'
    $i2=[pscustomobject]@{Read=$true;Publisher='Totally Not Mozilla';Homepage='';InstallerType='exe';Version='130.0'}
    Assert-That ((Get-YumAppPublisherState -Id 'Mozilla.Firefox' -Source 'winget' -Info $i2) -eq 'Changed') 'A different publisher is a change.'
    Assert-That ((Get-YumAppPublisherState -Id 'Mozilla.Firefox' -Source 'winget' -Info ([pscustomobject]@{Read=$false;Publisher='';Homepage='';InstallerType='';Version=''})) -eq 'Unknown') 'Unreadable: unknown.'
    $rows=@(New-YumProgramRows -Apps @($ff2) -Info @{'Mozilla.Firefox'=[pscustomobject]@{Publisher='Totally Not Mozilla';State='Changed';Previous='Mozilla'}})
    Assert-That ($rows[0].State -eq 'Bad' -and $rows[0].Action -eq 'trust' -and -not [bool]$rows[0].Pickable) 'A changed publisher stops the update until you checked it.'
    'Publisher: OK'

    # ---- 4. Preflight
    $script:FakeLines=@('Name    Id              Version Available','----------------------------------------------','Firefox Mozilla.Firefox 129.0   130.0')
    Assert-That ((Test-YumWingetPreflight -Winget 'x' -Id 'Mozilla.Firefox' -Source 'winget' -Version '130.0').Ok) 'Same source, same version: go.'
    $pf=Test-YumWingetPreflight -Winget 'x' -Id 'Mozilla.Firefox' -Source 'winget' -Version '129.5'
    Assert-That (-not $pf.Ok -and $pf.Reason -eq 'Changed' -and $pf.Text -match '130\.0') 'Another version than reviewed: stop.'
    ${function:Invoke-YumWingetRead}={ param($Winget,$Arguments) [pscustomobject]@{Code=[int]0x8A150014;Lines=@('No installed package found matching input criteria.')} }
    Assert-That ((Test-YumWingetPreflight -Winget 'x' -Id 'Mozilla.Firefox' -Source 'winget' -Version '130.0').Reason -eq 'Gone') 'No longer offered: stop.'
    ${function:Invoke-YumWingetRead}={ param($Winget,$Arguments) [pscustomobject]@{Code=[int]0x80004005;Lines=@('Something failed')} }
    Assert-That (-not (Test-YumWingetPreflight -Winget 'x' -Id 'Mozilla.Firefox' -Source 'winget' -Version '130.0').Ok) 'An error: stop.'
    ${function:Invoke-YumWingetRead}={ param($Winget,$Arguments) [pscustomobject]@{Code=0;Lines=$script:FakeLines} }
    'Preflight: OK'

    # ---- 5. Bound command
    $a=@(Get-YumWingetUpgradeArguments -Id 'Mozilla.Firefox' -Source 'winget' -Version '130.0')
    Assert-That (($a -join ' ') -eq 'upgrade --id Mozilla.Firefox --exact --source winget --version 130.0 --silent --accept-package-agreements --accept-source-agreements --disable-interactivity') ('Bound upgrade: '+($a -join ' '))
    $a=@(Get-YumWingetUpgradeArguments -Id 'Mozilla.Firefox' -Source 'winget' -Version '130.0' -Unattended)
    Assert-That ($a -notcontains '--accept-package-agreements' -and $a -notcontains '--accept-source-agreements') 'Unattended: no agreement is accepted for you.'
    $a=@(Get-YumWingetUpgradeArguments -Id 'Mozilla.Firefox' -Source 'winget' -Version '130.0' -Install)
    Assert-That ($a[0] -eq 'install' -and $a -notcontains '--version') 'From a list: install the newest version.'
    Assert-That (-not (Invoke-YumWingetUpgrade -Winget 'C:\nope\winget.exe' -Id 'Mozilla.Firefox' -Source 'win get;x').Ok) 'An invalid source never reaches WinGet.'
    Assert-That (-not (Invoke-YumWingetUpgrade -Winget 'C:\nope\winget.exe' -Id 'Mozilla.Firefox' -Version '1 & calc').Ok) 'An invalid version never reaches WinGet.'
    $el=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Admin\SystemAdmin.ps1'))
    Assert-That ($el.Contains('Test-SysWingetText $src') -and $el.Contains('Test-SysWingetText $ver') -and $el.Contains('$mode -notin')) 'The administrator helper checks ID, source, version and mode itself.'
    'Bound command: OK'

    # ---- 6. History
    Add-YumAppUpdateHistory @{Id='A.A';Name='A';Outcome='Failed';Note='Log at C:\Users\someone\AppData\Local\Temp\x.log'}
    Start-Sleep -Milliseconds 20
    Add-YumAppUpdateHistory @{Id='B.B';Name='B';Outcome='Updated';From='1';To='2';Now='2'}
    $h=@(Get-YumAppUpdateHistory)
    Assert-That ($h.Count -eq 2 -and $h[0].Id -eq 'B.B' -and $h[1].Note -notmatch 'someone') 'History: newest first, no profile path.'
    $hr=@(New-YumAppHistoryRows); Assert-That ($hr[0].StateText -eq 'Updated' -and $hr[1].StateText -eq 'Not updated') 'History rows say what happened.'
    'History: OK'

    # ---- 7. Program lists
    $good=Join-Path $tmp 'list.json'
    [IO.File]::WriteAllText($good,(ConvertTo-Json -Depth 6 @{'$schema'='https://aka.ms/winget-packages.schema.2.0.json';Sources=@(
        @{SourceDetails=@{Name='winget';Argument='https://cdn.winget.microsoft.com/cache'};Packages=@(@{PackageIdentifier='Mozilla.Firefox';Version='130.0'},@{PackageIdentifier='Mozilla.Firefox'},@{PackageIdentifier='bad id; calc'},@{PackageIdentifier='Git.Git';InstallerUrl='http://evil.example/x.exe'})},
        @{SourceDetails=@{Name='evilsource';Argument='https://evil.example'};Packages=@(@{PackageIdentifier='Evil.Pkg'})})}))
    $im=Read-YumWingetImport -Path $good -Sources @('winget','msstore') -Installed @{'Git.Git'='2.0'}
    Assert-That ($im.Ok -and @($im.Packages).Count -eq 2) ('A list: valid, unique packages only ({0}).' -f @($im.Packages).Count)
    Assert-That (@($im.Packages | Where-Object { $_.Source -eq 'evilsource' }).Count -eq 0 -and @($im.Problems | Where-Object { $_ -match 'evilsource' }).Count -eq 1) 'A source this PC does not have is refused and named.'
    Assert-That ([bool](@($im.Packages | Where-Object { $_.Id -eq 'Git.Git' })[0].Installed) -and -not [bool](@($im.Packages | Where-Object { $_.Id -eq 'Mozilla.Firefox' })[0].Installed)) 'Installed programs are marked.'
    Assert-That (-not ($im.Packages[0].PSObject.Properties.Name -contains 'InstallerUrl')) 'Nothing but ID, source and version is used.'
    $badJson=Join-Path $tmp 'bad.json'; [IO.File]::WriteAllText($badJson,'{ not json'); Assert-That (-not (Read-YumWingetImport -Path $badJson).Ok) 'Damaged JSON: refused.'
    $big=Join-Path $tmp 'big.json'; [IO.File]::WriteAllText($big,('{"Sources":[]}'+(' '*(1MB+10)))); Assert-That (-not (Read-YumWingetImport -Path $big).Ok) 'Over 1 MB: refused.'
    $none=Join-Path $tmp 'none.json'; [IO.File]::WriteAllText($none,'{"Something":1}'); Assert-That (-not (Read-YumWingetImport -Path $none).Ok) 'Not a program list: refused.'
    'Program lists: OK'

    # ---- 8. Automatic updates
    $apps=@(
        [pscustomobject]@{Name='Trusted';Id='T.T';Version='1';Available='2';Source='winget';Truncated=$false},
        [pscustomobject]@{Name='NewOne';Id='N.N';Version='1';Available='2';Source='winget';Truncated=$false},
        [pscustomobject]@{Name='Held';Id='H.H';Version='1';Available='2';Source='winget';Truncated=$false},
        [pscustomobject]@{Name='Renamed';Id='R.R';Version='1';Available='2';Source='winget';Truncated=$false},
        [pscustomobject]@{Name='Open';Id='O.O';Version='1';Available='2';Source='winget';Truncated=$false},
        [pscustomobject]@{Name='NoFolder';Id='F.F';Version='1';Available='2';Source='winget';Truncated=$false})
    function Get-YumOutdatedApps { [pscustomobject]@{Available=$true;Readable=$true;Apps=$script:AutoApps;Pinned=@();Note=''} }
    $script:AutoApps=$apps
    foreach($id in 'T.T','H.H','R.R','O.O','F.F'){ [void](Update-YumAppKnown -Id $id -Source 'winget' -Publisher 'Pub' -Trusted) }
    Set-YumAppHold -Id 'H.H' -Source 'winget' -Mode Always
    function Get-YumWingetPackageInfo { param($Winget,$Id,$Source) [pscustomobject]@{Read=$true;Publisher=$(if($Id -eq 'R.R'){'Someone Else'}else{'Pub'});Homepage='';InstallerType='exe';Version='2'} }
    # 5.29.3 (Q-037): "can't tell" waits like "open".
    function Get-YumAppOpenState { param($Name) if($Name -eq 'Open'){'Open'}elseif($Name -eq 'NoFolder'){'Unknown'}else{'NotOpen'} }
    function Test-YumWingetPreflight { param($Winget,$Id,$Source,$Version) [pscustomobject]@{Ok=$true;Reason='';Available=$Version;Text=''} }
    $script:Ran=@()
    function Invoke-YumWingetUpgrade { param($Winget,$Id,$Source,$Version,[switch]$Unattended,[switch]$Install,$Name) $script:Ran+=[pscustomobject]@{Id=$Id;Unattended=[bool]$Unattended}; [pscustomobject]@{Ok=$true;Hex='0x00000000';InstallerCode=0;Reboot=$false;Text='The installer finished.'} }
    function Get-YumWingetInstalledVersion { param($Winget,$Id) return '2' }
    $script:Away=$true
    function Test-YumAutoAppUpdateConditions { param([int]$IdleMinutes=10) [pscustomobject]@{Ok=$script:Away;Reason=$(if($script:Away){''}else{'you are using the PC'})} }
    $s=Invoke-YumAutoAppUpdates -Winget 'x'
    Assert-That (($script:Ran | ForEach-Object Id) -join ',' -eq 'T.T' -and [bool]$script:Ran[0].Unattended) ('Only the trusted, same-publisher, closed, not-held program is updated, unattended: '+(($script:Ran | ForEach-Object Id) -join ','))
    Assert-That (@($s.Open) -join ',' -eq 'Open' -and @($s.CantTell) -join ',' -eq 'NoFolder' -and (@($s.New) -join ',') -eq 'NewOne,Renamed' -and -not @($s.Failed).Count) 'Each one that waits has its reason.'
    Assert-That (@($s.Updated) -join ',' -eq 'Trusted' -and @($s.Waiting) -contains 'NewOne' -and @($s.Waiting) -contains 'Renamed' -and @($s.Waiting) -contains 'Open' -and @($s.Waiting) -contains 'NoFolder') 'The others wait for you.'
    $last=@(Get-YumAppUpdateHistory)[0]; Assert-That ($last.Id -eq 'T.T' -and $last.How -eq 'Automatic' -and $last.Outcome -eq 'Updated' -and $last.Now -eq '2') 'The automatic update is in the history, confirmed.'
    function Get-YumWingetInstalledVersion { param($Winget,$Id) return '1' }
    $script:Ran=@(); [void](Invoke-YumAutoAppUpdates -Winget 'x')
    Assert-That (@(Get-YumAppUpdateHistory)[0].Outcome -eq 'NotChanged') 'No version change is never "updated".'
    $script:Away=$false; $script:Ran=@(); $s=Invoke-YumAutoAppUpdates -Winget 'x'
    Assert-That ($script:Ran.Count -eq 0 -and $s.Text -match 'using the PC') 'Back at the PC: nothing starts.'
    'Automatic updates: OK'

    # ---- 9. This PC (read-only)
    Remove-Item function:Get-YumOutdatedApps,function:Get-YumWingetPath,function:Get-YumWingetPackageInfo,function:Test-YumWingetPreflight,function:Invoke-YumWingetUpgrade,function:Get-YumWingetInstalledVersion -ErrorAction SilentlyContinue
    . (Join-Path $repoRoot 'Core\Security.ps1'); . (Join-Path $repoRoot 'Core\DeviceUpdates.ps1')
    ${function:Invoke-YumWingetRead}=$realRead
    $w=Get-YumWingetPath
    if($w){
        $o=Get-YumOutdatedApps
        Assert-That ([bool]$o.Available -and [bool]$o.Readable) ('WinGet on this PC: '+$o.Note)
        "  {0} update(s), {1} pinned; sources: {2}" -f @($o.Apps).Count,@($o.Pinned).Count,((@($o.Apps) | ForEach-Object Source | Select-Object -Unique) -join ',')
        $first=@($o.Apps | Where-Object { -not [bool]$_.Truncated }) | Select-Object -First 1
        if($first){
            $pf=Test-YumWingetPreflight -Winget $w -Id $first.Id -Source $first.Source -Version $first.Available
            Assert-That ([bool]$pf.Ok) ('Preflight on this PC for {0}: {1}' -f $first.Id,$pf.Text)
            $info=Get-YumWingetPackageInfo -Winget $w -Id $first.Id -Source $first.Source
            "  {0}: publisher '{1}', installer {2}, read={3}" -f $first.Id,$info.Publisher,$info.InstallerType,$info.Read
            $iv=Get-YumWingetInstalledVersion -Winget $w -Id $first.Id
            Assert-That ([string]$iv -eq [string]$first.Version) ('Installed version read back: {0} vs {1}' -f $iv,$first.Version)
        }
        Assert-That (@(Get-YumWingetSources -Winget $w) -contains 'winget') 'The "winget" source is listed.'
        'This PC: OK'
    } else { 'This PC: WinGet not installed - skipped' }
}
finally{ $script:Yum.ConfigDirectory=$oldDir; Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'AppUpdatesTest passed'
