#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (line 251): a VPN added before 5.29.3 has no saved word on what it carries. YUMRAM reads the stored file itself,
# once per start and only as administrator, and saves the one word. No real file is read here: the reader is a stand-in,
# and the key in the made-up files is made up.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

$key='AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA='
function New-Config([string]$Allowed){ @('[Interface]',"PrivateKey = $key",'Address = 10.9.0.2/32','[Peer]',"PublicKey = $key",'Endpoint = vpn.example.org:51820',"AllowedIPs = $Allowed") -join "`r`n" }

# 1. the one word, from a file's text and the block saved with the entry
Assert-That ((Get-YumVpnStoredCarries -Text (New-Config '0.0.0.0/0, ::/0') -KillSwitch $false) -eq 'All') 'All of IPv4 and IPv6: all.'
Assert-That ((Get-YumVpnStoredCarries -Text (New-Config '0.0.0.0/0') -KillSwitch $true) -eq 'All') 'All of IPv4 with the block on: all.'
Assert-That ((Get-YumVpnStoredCarries -Text (New-Config '0.0.0.0/0') -KillSwitch $false) -eq 'Part') 'All of IPv4 without IPv6 and without the block: part.'
Assert-That ((Get-YumVpnStoredCarries -Text (New-Config '10.0.0.0/8') -KillSwitch $true) -eq 'Part') 'One network only: part.'
Assert-That ((Get-YumVpnStoredCarries -Text 'this is not a VPN file' -KillSwitch $true) -eq '') 'A damaged file gives no word.'
Assert-That ((Get-YumVpnStoredCarries -Text '' -KillSwitch $true) -eq '') 'An empty file gives no word.'

# 2. where the file is, and names that never become a path
$pd=[Environment]::GetFolderPath('CommonApplicationData')
Assert-That ((Get-YumVpnStoredFilePath -Entry ([pscustomobject]@{Name='yum-home';Engine='YUMRAM'})) -eq (Join-Path $pd 'YUMRAM\Vpn\yum-home.conf')) 'A VPN on YUMRAM''s own engine.'
Assert-That ((Get-YumVpnStoredFilePath -Entry ([pscustomobject]@{Name='yum-home';Engine='WireGuard'})) -eq (Join-Path $pd 'YUMRAM\WireGuard\yum-home.conf')) 'A VPN on the WireGuard app.'
Assert-That ((Get-YumVpnStoredFilePath -Entry ([pscustomobject]@{Name='yum-old'})) -eq (Join-Path $pd 'YUMRAM\WireGuard\yum-old.conf')) 'An entry from before engines were saved.'
foreach($bad in '..\..\Users\x','yum-..x','a\b','a/b','C:x','', ('y'*33),"yum-a`nb",'yum a'){
    Assert-That ((Get-YumVpnStoredFilePath -Entry ([pscustomobject]@{Name=$bad;Engine='YUMRAM'})) -eq '') ('A name like "{0}" is not turned into a path.' -f $bad)
}

# 3. the filling in, with stand-ins for the list, the rights and the reader
$script:scList=@(); $script:scSaved=$null; $script:scElevated=$true; $script:scRead=New-Object Collections.Generic.List[string]; $script:scLog=New-Object Collections.Generic.List[string]
function Test-YumIsElevated { return $script:scElevated }
function Get-YumWireGuardList { return @($script:scList | ForEach-Object { $_.PSObject.Copy() }) }
function Save-YumWireGuardList { param([object[]]$Items) $script:scSaved=@($Items) }
function Write-YumLog { param([string]$Message,[string]$Level='INFO') $script:scLog.Add($Message) }
function Write-YumLogException { param([string]$Context,$Exception) $script:scLog.Add($Context) }
$files=@{}
$read={ param($p) $script:scRead.Add([string]$p); if($files[[IO.Path]::GetFileName($p)] -eq '!refused'){ throw 'Access is denied.' }; return [string]$files[[IO.Path]::GetFileName($p)] }
$exists={ param($p) $files.ContainsKey([IO.Path]::GetFileName($p)) }
function New-Entry([string]$Name,[string]$Provider='Own server',[bool]$Block=$false,[string]$Engine='YUMRAM',$Carries=$null){
    $o=[pscustomobject]@{Name=$Name;Label=$Name;Server='vpn.example.org';Provider=$Provider;KillSwitch=$Block;Engine=$Engine;Added='2026-11-01T10:00:00'}
    if($null -ne $Carries){ Add-Member -InputObject $o -NotePropertyName Carries -NotePropertyValue $Carries }
    return $o
}
function Reset-Run { $script:scSaved=$null; $script:scRead.Clear(); $script:scLog.Clear() }

$script:scList=@(
    (New-Entry 'yum-all' -Block $true),            # from before 5.29.3, file carries everything
    (New-Entry 'yum-part'),                        # from before 5.29.3, file carries one network
    (New-Entry 'yum-known' -Carries 'Part'),       # has its word already
    (New-Entry 'yum-free' -Provider 'YUMRAM free VPN (Cloudflare WARP)'),   # the free VPN needs no look
    (New-Entry 'yum-gone'),                        # its stored file is missing
    (New-Entry 'yum-broken'),                      # its stored file is damaged
    (New-Entry 'yum-refused'),                     # Windows refuses the read
    (New-Entry '..\evil'),                         # a name that is no name
    (New-Entry 'yum-app' -Engine 'WireGuard' -Carries '')   # on the WireGuard app, word empty
)
$files['yum-all.conf']=New-Config '0.0.0.0/0'; $files['yum-part.conf']=New-Config '192.168.50.0/24'; $files['yum-known.conf']=New-Config '0.0.0.0/0, ::/0'
$files['yum-free.conf']=New-Config '0.0.0.0/0'; $files['yum-broken.conf']='garbage'; $files['yum-refused.conf']='!refused'; $files['yum-app.conf']=New-Config '0.0.0.0/0, ::/0'

# without administrator rights: nothing is read, nothing saved
Reset-Run; $script:scElevated=$false
$n=Complete-YumVpnCarries -Read $read -Exists $exists -Again
Assert-That ($n -eq 0 -and $script:scRead.Count -eq 0 -and $null -eq $script:scSaved) 'Without administrator rights YUMRAM reads no stored file and saves nothing.'

# with them: each entry without a word is read once; the others are left alone
Reset-Run; $script:scElevated=$true
$n=Complete-YumVpnCarries -Read $read -Exists $exists -Again
$by=@{}; foreach($e in @($script:scSaved)){ $by[[string]$e.Name]=$e }
Assert-That ($n -eq 3) ('Three entries got their word. Got: {0}' -f $n)
Assert-That ([string]$by['yum-all'].Carries -eq 'All' -and [string]$by['yum-part'].Carries -eq 'Part' -and [string]$by['yum-app'].Carries -eq 'All') 'The words are the ones the files give.'
Assert-That ([string]$by['yum-known'].Carries -eq 'Part') 'A word that was saved when the file was added stays as it is.'
foreach($name in 'yum-free','yum-gone','yum-broken','yum-refused','..\evil'){ Assert-That (-not ($by[$name].PSObject.Properties['Carries'] -and [string]$by[$name].Carries)) ('{0} gets no word.' -f $name) }
$readNames=@($script:scRead | ForEach-Object { [IO.Path]::GetFileName($_) })
Assert-That (@($readNames | Where-Object { $_ -in 'yum-known.conf','yum-free.conf' }).Count -eq 0) 'A file whose entry needs no word is not read.'
Assert-That (@($script:scRead | Where-Object { $_ -match 'evil' }).Count -eq 0) 'A name that is no name is not read.'
Assert-That ($script:scSaved.Count -eq $script:scList.Count -and [string]$by['yum-all'].Server -eq 'vpn.example.org' -and [bool]$by['yum-all'].KillSwitch -and [string]$by['yum-all'].Added -eq '2026-11-01T10:00:00') 'Every entry is still there with what it had.'
Assert-That ($script:scLog.Count -eq 1 -and $script:scLog[0] -eq 'VPN: read once what 3 VPN file(s) from before this version carry, and saved only that.') ('The log says how many, and nothing from the files. Got: {0}' -f ($script:scLog -join ' / '))
Assert-That (-not (($script:scLog -join ' ') + ' ' + (ConvertTo-Json @($script:scSaved) -Depth 3)).Contains($key)) 'No key is in the log or in the saved list.'
Assert-That ((Get-YumVpnAutoChoice -Tunnels @([pscustomobject]@{Name='yum-all';Label='yum-all';AutoCarries=(Get-YumVpnEntryCarries -Entry $by['yum-all'])})).Tunnel.Name -eq 'yum-all') 'With its word the VPN can be chosen to connect by itself.'

# once per start: a second look in the same start reads nothing
Reset-Run
$n=Complete-YumVpnCarries -Read $read -Exists $exists
Assert-That ($n -eq 0 -and $script:scRead.Count -eq 0) 'In the same start YUMRAM does not read the files again.'

# nothing to fill in: nothing saved
Reset-Run; $script:scList=@((New-Entry 'yum-known' -Carries 'All'))
$n=Complete-YumVpnCarries -Read $read -Exists $exists -Again
Assert-That ($n -eq 0 -and $null -eq $script:scSaved -and $script:scLog.Count -eq 0) 'When every entry has its word, nothing is read, saved or logged.'

# 4. the list of VPNs asks for it by itself
$wg=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\WireGuard.ps1'))
Assert-That ($wg -match '(?s)function Get-YumWireGuardTunnels \{.{0,260}Complete-YumVpnCarries') 'Listing the VPNs fills in the missing words first.'

Write-Host 'VpnStoredCarriesTest: PASS'
