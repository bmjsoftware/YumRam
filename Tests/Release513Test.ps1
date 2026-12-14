#requires -Version 5.1
# 5.13: Report a problem (details, privacy scrubbing, URL size), safer uninstall, standard zip paths,
# valid issue forms.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}

# 1. Personal details are removed.
$raw="C:\Users\$env:USERNAME\AppData\Local\x.exe started by $env:USERNAME on $env:COMPUTERNAME; mail jane.doe@example.com; $env:LOCALAPPDATA\y"
$clean=Protect-YumReportText $raw
foreach($s in @($env:USERNAME,$env:COMPUTERNAME,'jane.doe@example.com',$env:LOCALAPPDATA)){ Assert-That ($clean.IndexOf($s,[StringComparison]::OrdinalIgnoreCase) -lt 0) ("Report text still contains '{0}'." -f $s) }
Assert-That ($clean -match '%USERPROFILE%' -and $clean -match '<user>' -and $clean -match '<pc>' -and $clean -match '<email>') 'Replacements are readable.'

# 1b. 5.28.9 (QA on the owner's real log, CEO MUST): account IDs, other people's folders, named folders on other
# drives, network shares, OneDrive organisations and the user name inside a word are all gone.
$savedUser=$env:USERNAME
try{
    $env:USERNAME='JaneSmith'
    $crafted=@(
        @('Real-time check: C:\Program Files\BMJ Software\YUMRAM NoPrompt\S-1-5-21-3623811015-3361044348-30300820-1001\check.xml updated','C:\Program Files\BMJ Software\YUMRAM NoPrompt\<account>\check.xml',@('S-1-5-21','3623811015')),
        @('Work account S-1-12-1-1985843206-1155092823-2401235898-3051285810 signed in','<account>',@('1985843206')),
        @('Opened C:\Users\Jane.Smith\Desktop\cv.docx - access denied','C:\Users\<user>\Desktop\*.docx - access denied',@('Jane.Smith','cv.docx')),
        @('C:/Users/Jane.Smith/Documents/notes.txt','C:/Users/<user>/Documents/*.txt',@('Jane.Smith','notes')),
        @('Scanned D:\Jane Smith private\medical\scan.pdf (clean)','D:\…\*.pdf (clean)',@('Jane','medical','scan.pdf')),
        @('Freed D:\Jane Smith private - 3 GB','D:\<path> - 3 GB',@('Jane','private')),
        @('Copy to \\JANES-NAS\photos\2026\beach.jpg failed','\\<server>\…\*.jpg failed',@('JANES-NAS','photos','beach')),
        @(('Sync folder {0}\OneDrive - Smith Family Trust\Budget\taxes.xlsx' -f $env:USERPROFILE),'%USERPROFILE%\OneDrive - <org>\…\*.xlsx',@('Smith Family','Budget','taxes')),
        @('Backup janesmiths-laptop backup done','<user>s-laptop backup',@('janesmith')),
        @('C:\Windows\System32\cmd.exe ok','C:\Windows\System32\cmd.exe ok',@()),
        @(('{0}\YUMRAM\YUMRAM.log rotated' -f $env:LOCALAPPDATA),'\AppData\Local\YUMRAM\YUMRAM.log rotated',@())
    )
    foreach($c in $crafted){
        $o=Protect-YumReportText $c[0]
        Assert-That ($o.Contains($c[1])) ("Report cleaner: [{0}] -> [{1}], expected to contain [{2}]." -f $c[0],$o,$c[1])
        foreach($bad in $c[2]){ Assert-That ($o.IndexOf($bad,[StringComparison]::OrdinalIgnoreCase) -lt 0) ("Report cleaner left [{0}] in [{1}]." -f $bad,$o) }
    }
    $env:USERNAME='Al'
    Assert-That ((Protect-YumReportText 'Also Al and Alpha') -eq 'Also Al and Alpha') 'A short user name (under 3 letters) is not hunted inside words.'
} finally { $env:USERNAME=$savedUser }
# 1c. 5.28.9 (QA/CEO, MUST): no Wi-Fi name in the report - the old log lines (5.28.8 and older) are cleaned, and
#     YUMRAM no longer writes the name to the log at all.
$oldLines=@(
    @('[2026-12-01 10:00:00] Open Wi-Fi warning: Joe''s Cafe Guest - 5G','[2026-12-01 10:00:00] Open Wi-Fi warning: <network>',@('Joe','Cafe','Guest','5G')),
    @('Open Wi-Fi "Airport Free WiFi" - YUMRAM connected your VPN (Free VPN).','Open Wi-Fi <network> - YUMRAM connected your VPN (Free VPN).',@('Airport')),
    @('Open Wi-Fi "Hotel Lobby": your VPN server (Home) did not answer, so YUMRAM turned it off again.','Open Wi-Fi <network>: your VPN server',@('Hotel','Lobby')),
    @('Kept for when YUMRAM is opened (no tray icon): YUMRAM - open Wi-Fi: "Library-Public" is an open Wi-Fi (no password) and no VPN is on.','<network> is an open Wi-Fi (no password)',@('Library')),
    # A name with quotes inside, the "WiFi" spelling and curly quotes (QA wifi-clean.ps1).
    @('Open Wi-Fi "Jane "JJ" Smith iPhone" - YUMRAM connected your VPN (Home).','Open Wi-Fi <network> - YUMRAM connected your VPN (Home).',@('Jane','JJ','Smith','iPhone')),
    @('Open Wi-Fi "Jane "JJ" Smith": your VPN server (Home) did not answer, so YUMRAM stopped trying on this Wi-Fi.','Open Wi-Fi <network>: your VPN server (Home)',@('Jane','JJ','Smith')),
    @('Kept for when YUMRAM is opened (no tray icon): x: "Jane "JJ" Smith" is an open Wi-Fi network.','x: <network> is an open Wi-Fi network.',@('Jane','JJ','Smith')),
    @('Open WiFi "Jane Smith iPhone" - YUMRAM connected your VPN (Home).','Open WiFi <network> - YUMRAM',@('Jane','Smith','iPhone')),
    @(('Open Wi-Fi {0}Jane Smith iPhone{1} - YUMRAM connected your VPN (Home).' -f [char]0x201C,[char]0x201D),'Open Wi-Fi <network> - YUMRAM',@('Jane','Smith','iPhone')),
    @('Open WiFi warning: Jane Smith iPhone','Open WiFi warning: <network>',@('Jane','Smith','iPhone'))
)
foreach($c in $oldLines){
    $o=Protect-YumReportText $c[0]
    Assert-That ($o.Contains($c[1])) ("Wi-Fi cleaner: [{0}] -> [{1}], expected to contain [{2}]." -f $c[0],$o,$c[1])
    foreach($bad in $c[2]){ Assert-That ($o.IndexOf($bad,[StringComparison]::OrdinalIgnoreCase) -lt 0) ("Wi-Fi cleaner left [{0}] in [{1}]." -f $bad,$o) }
}
Assert-That ((Protect-YumReportText 'Wi-Fi adapter reset (Intel Wi-Fi 6 AX201)') -ceq 'Wi-Fi adapter reset (Intel Wi-Fi 6 AX201)') 'A line about Wi-Fi without a name stays as it was.'
# What YUMRAM writes now: the open Wi-Fi watch, every way it ends, and a message kept while there is no tray icon.
$script:logged=New-Object System.Collections.Generic.List[string]; $script:shown=New-Object System.Collections.Generic.List[string]; $script:giveUp=$false
function Write-YumLog { param([string]$Message) $script:logged.Add($Message) }
function Show-YumTrayNotice { param([string]$Title,[string]$Text,[switch]$Warning,[string]$OnClick) $script:shown.Add($Text) }
function Show-YumToast { param([string]$Text,[string]$Kind,[double]$Seconds) $script:shown.Add($Text) }
function Get-YumVpnState { [pscustomobject]@{HomeOrgs=@();HomeDns=@();WarnedWifi=@()} }
function Save-YumVpnState { param($State) }
function Register-YumVpnAutoFailure { param([string]$Sig) [pscustomobject]@{GiveUp=$script:giveUp} }
function Set-YumVpnAutoHold { param([string]$Why,[string]$Sig) }
function Get-YumOpenVpnPageState { $null }
$ssid='Cafe "Bean" Guest'
$place=[pscustomobject]@{Name=$ssid;Open=$true}
$tun=[pscustomobject]@{Name='t1';Label='Free VPN'}
$cases=@(
    @{R=[pscustomobject]@{Place=$place;VpnUp=$false;Tried=$true;Tunnel=$tun;Ok=$true;Off=$false};G=$false;Want='^An open Wi-Fi network - YUMRAM connected your VPN \(Free VPN\)\.$'},
    @{R=[pscustomobject]@{Place=$place;VpnUp=$false;Tried=$true;Tunnel=$tun;Ok=$false;Off=$true};G=$false;Want='^An open Wi-Fi network: your VPN server \(Free VPN\) did not answer, so YUMRAM turned it off again\.'},
    @{R=[pscustomobject]@{Place=$place;VpnUp=$false;Tried=$true;Tunnel=$tun;Ok=$false;Off=$true};G=$true;Want='^An open Wi-Fi network: your VPN server \(Free VPN\) did not answer, so YUMRAM stopped trying'},
    @{R=[pscustomobject]@{Place=$place;VpnUp=$false;Tried=$true;Tunnel=$tun;Ok=$false;Off=$false};G=$false;Want='^An open Wi-Fi network: your VPN server \(Free VPN\) did not answer and YUMRAM could not turn it off\.'},
    @{R=[pscustomobject]@{Place=$place;VpnUp=$false;Tried=$false;Tunnel=$null;Ok=$false;Off=$false};G=$false;Want='^Warned: this PC joined an open Wi-Fi network \(no password\) with no VPN on\.$'}
)
foreach($k in $cases){
    $script:logged.Clear(); $script:giveUp=$k.G
    Complete-YumOpenWifiWatch -Sig 'sig' -Result $k.R
    Assert-That ($script:logged.Count -eq 1 -and $script:logged[0] -match $k.Want) ('Open Wi-Fi log line: [{0}]' -f ($script:logged -join ' // '))
    Assert-That (@($script:logged | Where-Object { $_.Contains('Bean') -or $_.Contains('Cafe') }).Count -eq 0) ('The Wi-Fi name is not in the log: [{0}]' -f ($script:logged -join ' // '))
}
Assert-That (@($script:shown | Where-Object { $_.Contains($ssid) }).Count -ge 3) 'You still see the Wi-Fi''s name in the notices.'
$script:logged.Clear(); $savedWin=$script:Yum.Window; $savedHeld=$script:Yum['HeldNotices']
try{
    $script:Yum.Window=$null; $script:Yum['HeldNotices']=$null
    [void](Send-YumNoticeWithoutTray -Title 'YUMRAM - open Wi-Fi' -Text ('"{0}" is an open Wi-Fi (no password) and no VPN is on.' -f $ssid))
    Assert-That ($script:logged.Count -eq 1 -and $script:logged[0] -ceq 'Kept for when YUMRAM is opened (no tray icon): YUMRAM - open Wi-Fi') ('A kept message logs its title only: [{0}]' -f ($script:logged -join ' // '))
    Assert-That ([string]$script:Yum['HeldNotices'][0].Line -match 'Bean') 'The kept message itself still names the Wi-Fi for you.'
} finally { $script:Yum.Window=$savedWin; $script:Yum['HeldNotices']=$savedHeld }
# No other place writes a network's name to the log.
foreach($f in @(Get-ChildItem -LiteralPath (Join-Path $root 'Core'),(Join-Path $root 'UI'),(Join-Path $root 'App') -Filter '*.ps1' -File)){
    $n=0; foreach($l in [IO.File]::ReadAllLines($f.FullName)){ $n++
        if($l -match 'Write-YumLog' -and $l -match '(?i)\$wifi\b|\.Ssid\b|Place\.Name|\$pl\.Name|WarnedWifi'){ throw ('{0}:{1} may write a Wi-Fi name to the log.' -f $f.Name,$n) } }
}

# 2. Real details from this PC, scrubbed.
$d=Get-YumReportDetails
Assert-That ($d.Version -eq [string]$script:Yum.Config.Version) 'Version is the running version.'
Assert-That ($d.Pc -match 'Windows') 'PC details include Windows.'
Assert-That ($d.Admin -in @('Ask each time','Start without asking','Never','Not sure')) 'Admin mode matches a form option.'
Assert-That ($d.Pc.IndexOf($env:COMPUTERNAME,[StringComparison]::OrdinalIgnoreCase) -lt 0) 'No PC name in the details.'

# 3. URL: pre-filled fields, under GitHub's size limit even with a huge log, newest lines kept.
$u=Get-YumReportUrl -Details $d -What 'test'
Assert-That ($u -like 'https://github.com/*/issues/new?template=bug_report.yml&title=*') 'Opens the bug-report form.'
foreach($k in 'version','admin','pc','what'){ Assert-That ($u -match ('[?&]{0}=' -f $k)) ("URL fills in '{0}'." -f $k) }
$big=[pscustomobject]@{Version='1';Admin='Never';Pc='x';Log=((1..2000 | ForEach-Object { "line $_ " + ('x' * 80) }) -join "`n")}
$u2=Get-YumReportUrl -Details $big
Assert-That ($u2.Length -le 7500) ('URL too long: {0}' -f $u2.Length)
Assert-That ($u2 -match 'line%202000') 'Newest log line kept.'
Assert-That ((Get-YumReportUrl -Details $big -NoLog) -notmatch '[?&]log=') '-NoLog leaves the log out.'

# 4. Form fields used by the URL exist in the bug form (ids), and the forms use block YAML (no flow maps
#    with unquoted commas - that broke both forms on GitHub in 5.12.0).
$form=[IO.File]::ReadAllText((Join-Path $root '.github\ISSUE_TEMPLATE\bug_report.yml'))
foreach($k in 'version','admin','pc','what','log'){ Assert-That ($form -match ('id:\s*{0}\b' -f $k)) ("bug_report.yml has field '{0}'." -f $k) }
foreach($f in Get-ChildItem (Join-Path $root '.github\ISSUE_TEMPLATE') -Filter *.yml){ Assert-That (-not ([IO.File]::ReadAllText($f.FullName) -match 'attributes:\s*\{')) ("{0}: use block style for attributes." -f $f.Name) }

# 5. Wiring: About button, tray item, module loaded.
$about=[IO.File]::ReadAllText((Join-Path $root 'UI\Xaml\About.xaml'))
Assert-That ($about -match 'x:Name="ReportProblem"') 'About has Report a problem.'
Assert-That ([IO.File]::ReadAllText((Join-Path $root 'UI\Dialogs.ps1')) -match "FindName\('ReportProblem'\)") 'About button is wired.'
Assert-That ([IO.File]::ReadAllText((Join-Path $root 'UI\Tray.ps1')) -match 'Open-YumReportProblem') 'Tray menu has Report a problem.'
Assert-That ($null -ne (Get-Command Open-YumReportProblem -ErrorAction SilentlyContinue)) 'Report module loaded by Bootstrap.'

# 6. Uninstall safety (source): only this copy's entries, own files only, refuses a git folder.
$cs=[IO.File]::ReadAllText((Join-Path $root 'Launcher\YumramLauncher.cs'))
Assert-That ($cs -notmatch 'rmdir /s /q') 'Uninstall must never delete the whole folder recursively.'
Assert-That ($cs -match 'OwnDirs' -and $cs -match 'OwnFiles') 'Uninstall deletes only known YUMRAM files.'
Assert-That ($cs -match '"\.git"') 'Uninstall refuses a development folder.'
Assert-That ($cs -match 'InstallLocation' -and $cs -match 'PointsInto') 'Uninstall checks entries point at this copy.'

# 7. Release zip writes "/" paths.
Assert-That ([IO.File]::ReadAllText((Join-Path $root 'Tools\Build-Release.ps1')) -match "Replace\('\\','/'\)") 'Build-Release writes standard zip paths.'

Write-Host 'Release513Test passed.'
