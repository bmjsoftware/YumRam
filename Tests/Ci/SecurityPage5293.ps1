#requires -Version 5.1
# QA, 22 Dec 2026 (D-028), page 1 of the page-by-page look: does the Security page tell the truth?
# GITHUB'S MACHINES ONLY: it switches Windows' protection settings off and on again. It stops at once anywhere else.
#   -Part Truth     every status against Windows itself, then broken on purpose, then put back
#   -Part Browsers  an "old" PC: Chrome with several profiles, a leftover folder, two versions of one extension
#   -Part Window    pictures and list height at 900x560, 1366x768 and 1920x1000, Scanner settings closed and open
#   -Part ExtList   published YUMRAM and a new extension list: is it accepted, is Pie quiet, do the other nine still warn
#   -Part Drive     what Windows answers for a drive with BitLocker on, paused, locked and off (a small virtual disk)
# A status that could not be made is a NOTE, never a pass. Needs GuardStatus5290.ps1 next to it (the checked reader).
param(
    [Parameter(Mandatory=$true)][string]$Out,
    [ValidateSet('Truth','Browsers','Window','Drive','ExtList')][string]$Part='Truth',
    [string]$Setup='',[string]$SetupSha='',[string]$Tag='v5.29.0',[string]$Version='',
    [string]$NewList='',[string]$NewListSha=''   # -Part ExtList: the finished yumram-extensions.txt before it is published
)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only: this test switches protection settings off.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0; $script:Notes=0
# ---- the checked reader, taken from GuardStatus5290.ps1 word for word (functions and its two Add-Type lines)
$gs=Join-Path $PSScriptRoot 'GuardStatus5290.ps1'; $tk=$null; $er=$null
$ast=[Management.Automation.Language.Parser]::ParseFile($gs,[ref]$tk,[ref]$er); if($er.Count){ throw 'GuardStatus5290.ps1 does not parse' }
$want='Say','Result','Invoke-Native','Read-LogShared','Get-LogSince','Get-YumProcs','Get-WindowAnswer','Find-All','Move-Pointer','Move-PointerToTaskbar','Find-SecurityButton','Get-AllNames'
$have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
foreach($n in $want){ $f=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $f){ throw "no function $n in GuardStatus5290.ps1" }; . ([scriptblock]::Create($f.Extent.Text)) }
foreach($l in [IO.File]::ReadAllLines($gs)){ if($l -match '^Add-Type '){ . ([scriptblock]::Create($l)) } }
Add-Type -AssemblyName System.Drawing
Add-Type -Namespace QaWin -Name W -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetWindowPos(System.IntPtr h,System.IntPtr a,int x,int y,int w,int g,uint f); [DllImport("user32.dll")] public static extern bool ShowWindow(System.IntPtr h,int c);'
function Note([string]$t){ $script:Notes++; Say ('NOTE '+$t) }
function Finish{ $f=@($script:Rows | Where-Object { -not $_.Pass }); Say ('SUMMARY: part {0}, {1} rows, {2} failed, {3} notes (a note is not a pass); reader errors {4}, window silent {5}' -f $Part,$script:Rows.Count,$f.Count,$script:Notes,$script:ReaderErrors,$script:WindowSilent); if($f.Count){ exit 1 }; exit 0 }

$os=Get-CimInstance Win32_OperatingSystem
# ---- Drive: Windows' own answers, no YUMRAM. YUMRAM reads 1 = on, 2 = off, 3 = paused or in progress, all else = "Not available".
if($Part -eq 'Drive'){
    Say ('Machine: {0} build {1}; part Drive (no YUMRAM)' -f $os.Caption,$os.BuildNumber)
    if(-not (Get-Command manage-bde.exe -ErrorAction SilentlyContinue)){ Note 'no BitLocker on this machine: nothing can be said'; Finish }
    $vhd=Join-Path $Out 'qa-drive.vhdx'; $dp=Join-Path $Out 'dp.txt'; $L='Q:'
    [IO.File]::WriteAllText($dp,("create vdisk file=`"$vhd`" maximum=300 type=expandable`r`nselect vdisk file=`"$vhd`"`r`nattach vdisk`r`ncreate partition primary`r`nformat fs=ntfs quick label=QA`r`nassign letter=Q`r`n"))
    $o=Invoke-Native { diskpart.exe /s $dp }; if(-not (Test-Path 'Q:\')){ Note ('the virtual disk could not be made: '+(($o | Select-Object -Last 3) -join ' ')); Finish }
    function Show-Drive([string]$What){ Start-Sleep 3; $v=$null; try{ $v=(New-Object -ComObject Shell.Application).NameSpace('Q:\').Self.ExtendedProperty('System.Volume.BitLockerProtection') }catch{}; $b=(Invoke-Native { manage-bde.exe -status Q: } | Where-Object { $_ -match 'Conversion Status|Protection Status|Lock Status' } | ForEach-Object { ($_ -replace '\s+',' ').Trim() }) -join '; '; Say ('DRIVE {0}: number {1}; Windows'' own tool: {2}' -f $What,$(if($null -eq $v){'none'}else{$v}),$b) }
    $pw=ConvertTo-SecureString ([guid]::NewGuid().ToString('N')+'aA1!') -AsPlainText -Force   # made here, kept in memory only
    try{
        Show-Drive 'never encrypted'
        Enable-BitLocker -MountPoint $L -PasswordProtector -Password $pw -EncryptionMethod XtsAes128 -UsedSpaceOnly -WarningAction SilentlyContinue | Out-Null
        for($i=0;$i -lt 40 -and (Get-BitLockerVolume -MountPoint $L).EncryptionPercentage -lt 100;$i++){ Start-Sleep 3 }
        Show-Drive 'encrypted, protection on'
        Suspend-BitLocker -MountPoint $L -RebootCount 0 | Out-Null; Show-Drive 'encrypted, protection PAUSED'
        Resume-BitLocker -MountPoint $L | Out-Null; Lock-BitLocker -MountPoint $L -ForceDismount | Out-Null; Show-Drive 'locked'
        Unlock-BitLocker -MountPoint $L -Password $pw | Out-Null; Disable-BitLocker -MountPoint $L | Out-Null; Show-Drive 'being decrypted'
    }catch{ Note ('BitLocker step failed: '+$_.Exception.Message) }
    finally{ [IO.File]::WriteAllText($dp,"select vdisk file=`"$vhd`"`r`ndetach vdisk`r`n"); [void](Invoke-Native { diskpart.exe /s $dp }) }
    Finish
}

# ---- the setup: a kept file with its checksum, or the published one checked against the release
if($Setup){
    if($SetupSha -notmatch '^[0-9a-fA-F]{64}$'){ throw 'a kept setup needs -SetupSha' }
    $h=(Get-FileHash -LiteralPath $Setup -Algorithm SHA256).Hash; if($h -ne $SetupSha){ throw "not the expected setup ($h)" }; $v=$Version; $src='kept file, checksum right'
} else {
    $v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
    $d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $Setup=Join-Path $d $n; $h=(Get-FileHash -LiteralPath $Setup -Algorithm SHA256).Hash; if($h -ne $sha){ throw 'not the published file' }; $src='published (equals the release digest)'
}
Say ('Machine: {0} build {1}; part {2}; YUMRAM {3}, setup SHA-256 {4}, {5}' -f $os.Caption,$os.BuildNumber,$Part,$v,$h.ToLowerInvariant(),$src)
$dir=Join-Path $env:LOCALAPPDATA 'QaSecurityPage\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'
$p=Start-Process -FilePath $Setup -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
if($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw ('setup exit {0}' -f $p.ExitCode) }

function Set-Config([hashtable]$More=@{}){
    $c=[ordered]@{ElevationMode='Never';UpdateCheckEnabled=$false;CommunityShareAsked=$true;CommunityShareResults=$false;StartMonitoringAutomatically=$false;ViewMode='Detailed'}
    foreach($k in $More.Keys){ if($null -eq $More[$k]){ $c.Remove($k) }else{ $c[$k]=$More[$k] } }
    [IO.File]::WriteAllText((Join-Path $dir 'config.json'),($c | ConvertTo-Json),(New-Object Text.UTF8Encoding $false))
}
function Stop-Yum{ foreach($q in @(Get-YumProcs $dir)){ try{ Stop-Process -Id $q.ProcessId -Force -ErrorAction SilentlyContinue }catch{} }; Start-Sleep 3 }
function Start-Yum{
    # D-052: at each start, Defender's definitions and state; the file's checksum only after the start (reading a file makes Defender look at it).
    $defs={ param($w) try{ $q=Get-MpComputerStatus -ErrorAction Stop; Say ('DEFENDER {0}: definitions {1} ({2}), real-time {3}' -f $w,$q.AntivirusSignatureVersion,$q.AntivirusSignatureLastUpdated,$q.RealTimeProtectionEnabled) }catch{ Say ('DEFENDER {0}: not readable: {1}' -f $w,$_.Exception.Message) } }
    $named={ try{ foreach($d in @(Get-MpThreatDetection -ErrorAction Stop | Where-Object { ($_.Resources -join ';') -match '(?i)YUMRAM' })){ $tn=$(try{ [string](Get-MpThreat -ThreatID $d.ThreatID -ErrorAction Stop).ThreatName }catch{ 'ThreatID '+$d.ThreatID }); foreach($r in @($d.Resources)){ $s='-'; if([string]$r -match '^(?:container)?file:_(.+?)(?:->.*)?$'){ $s=$(try{ (Get-FileHash -LiteralPath $Matches[1] -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant() }catch{ 'not readable' }) }; Say ('DEFENDER NAMES {0} at {1:HH:mm:ss} on {2}, SHA-256 {3}' -f $tn,$d.InitialDetectionTime,$r,$s) } } }catch{ Say ('DEFENDER list: not readable: '+$_.Exception.Message) } }
    $exe=Join-Path $dir 'YUMRAM.exe'; & $defs 'at this start'
    Move-PointerToTaskbar; $t0=Get-Date; try{ Start-Process -FilePath $exe -WorkingDirectory $dir | Out-Null }catch{ Say ('YUMRAM.exe could not start: '+$_.Exception.Message); Start-Sleep 5; & $named; throw }
    $sw=[Diagnostics.Stopwatch]::StartNew(); $sb=$null
    while($sw.Elapsed.TotalSeconds -lt 120 -and -not $sb){ Start-Sleep 5; $script:Pids=@(Get-YumProcs $dir | ForEach-Object { [int]$_.ProcessId }); if($script:Pids.Count){ $sb=Find-SecurityButton $script:Pids } }
    Say ('YUMRAM.exe started here: SHA-256 {0}' -f $(try{ (Get-FileHash -LiteralPath $exe -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant() }catch{ 'not readable: '+$_.Exception.Message })); & $named
    if(-not $sb){ throw 'YUMRAM''s window was not found within 120 s' }
    Start-Sleep 35   # the guards need about half a minute
    $script:Win=$sb.Win; Invoke-El $sb.Btn; Start-Sleep 10
}
function Get-El([string]$Id){ return $script:Win.FindFirst([Windows.Automation.TreeScope]::Descendants,(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::AutomationIdProperty,$Id))) }
function Invoke-El($El){ ([Windows.Automation.InvokePattern]$El.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern)).Invoke() }
$script:Names='Antivirus','YUMRAM Guard','Ransomware guard','Firewall','Administrator prompts (UAC)','Secure Boot','Disk encryption','Memory integrity (core isolation)','Remote Desktop','Old file sharing (SMBv1) on this PC','Windows updates','VPN'
function Read-Page([switch]$Again){
    # every entry's own title and the texts that follow it; "Check again" first when asked
    if($Again){ $b=Get-El 'Reload'; if($b){ Invoke-El $b }; Start-Sleep 12 }
    $all=@(Get-AllNames $script:Win $script:Pids); $r=[ordered]@{}
    foreach($n in $script:Names){ for($k=0;$k -lt $all.Count;$k++){ if($all[$k] -ceq $n){ $x=@(); for($m=$k+1;$m -lt [Math]::Min($all.Count,$k+4);$m++){ if($script:Names -ccontains $all[$m]){ break }; $x+=$all[$m] }; if($x.Count){ $r[$n]=($x -join ' / '); break } } } }
    $script:AllNames=$all; return $r
}
function Get-Shown($Page,[string]$Name){ if($Page.Contains($Name)){ return [string]$Page[$Name] }; return '' }

if($Part -eq 'Truth'){
    $sys='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'; $pol='HKLM:\SOFTWARE\Policies\Microsoft\WindowsFirewall'; $hv='HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity'
    function Get-FwNow{ return (@(Get-NetFirewallProfile -PolicyStore ActiveStore | ForEach-Object { '{0} {1}' -f $_.Name,$_.Enabled }) -join ', ')+'; service '+(Get-Service MpsSvc).Status }
    Set-Config; Start-Yum
    $base=Read-Page; foreach($k in $base.Keys){ Say ('PAGE {0}: {1}' -f $k,$base[$k]) }
    $missing=@($script:Names | Where-Object { -not $base.Contains($_) }); if($missing.Count){ Note ('entries not found on the page: '+($missing -join ', ')) }
    Say ('WINDOWS firewall: '+(Get-FwNow))
    # Id, what is broken, the entry, make, undo, "is it really broken?" (Windows' own answer), must match, must not match
    $cases=@(
        @{Id='FW-profile';What='firewall off for public networks';Row='Firewall';Make={ Set-NetFirewallProfile -Name Public -Enabled False };Undo={ Set-NetFirewallProfile -Name Public -Enabled True };Real={ [string](Get-NetFirewallProfile -Name Public -PolicyStore ActiveStore).Enabled -eq 'False' };Must='(?i)Off for:.*Public';Not='(?i)On for every'}
        @{Id='FW-policy';What='firewall off by a policy (as on a company PC)';Row='Firewall';Make={ New-Item "$pol\StandardProfile" -Force | Out-Null; Set-ItemProperty "$pol\StandardProfile" EnableFirewall 0 -Type DWord; New-Item "$pol\PublicProfile" -Force | Out-Null; Set-ItemProperty "$pol\PublicProfile" EnableFirewall 0 -Type DWord };Undo={ Remove-Item $pol -Recurse -Force -ErrorAction SilentlyContinue };Real={ [string](Get-NetFirewallProfile -Name Public -PolicyStore ActiveStore).Enabled -eq 'False' };Must='(?i)Off|Not running';Not='(?i)On for every'}
        @{Id='FW-service';What='firewall service stopped';Row='Firewall';Make={ [void](Invoke-Native { sc.exe stop MpsSvc }); Start-Sleep 4 };Undo={ [void](Invoke-Native { sc.exe start MpsSvc }); Start-Sleep 2 };Real={ (Get-Service MpsSvc).Status -ne 'Running' };Must='(?i)Not running|stopped';Not='(?i)On for every'}
        @{Id='UAC-silent';What='Windows never asks before changes';Row='Administrator prompts (UAC)';Make={ $script:u1=(Get-ItemProperty $sys).ConsentPromptBehaviorAdmin; Set-ItemProperty $sys ConsentPromptBehaviorAdmin 0 -Type DWord };Undo={ Set-ItemProperty $sys ConsentPromptBehaviorAdmin $script:u1 -Type DWord };Real={ [int](Get-ItemProperty $sys).ConsentPromptBehaviorAdmin -eq 0 };Must='(?i)never notify|Off';Not='(?i)On: programs must ask'}
        @{Id='UAC-off';What='administrator prompts switched off';Row='Administrator prompts (UAC)';Make={ $script:u2=(Get-ItemProperty $sys).EnableLUA; Set-ItemProperty $sys EnableLUA 0 -Type DWord };Undo={ Set-ItemProperty $sys EnableLUA $script:u2 -Type DWord };Real={ [int](Get-ItemProperty $sys).EnableLUA -eq 0 };Must='(?i)^(\W*\w+( \w+)? / )?Off';Not='(?i)On: programs must ask'}
        @{Id='MI-setting';What='memory integrity switched on, PC not restarted';Row='Memory integrity (core isolation)';Make={ $script:m1=(Test-Path $hv); New-Item $hv -Force | Out-Null; Set-ItemProperty $hv Enabled 1 -Type DWord };Undo={ if($script:m1){ Set-ItemProperty $hv Enabled 0 -Type DWord }else{ Remove-Item $hv -Recurse -Force -ErrorAction SilentlyContinue } };Real={ -not (@((Get-CimInstance -Namespace root\Microsoft\Windows\DeviceGuard -ClassName Win32_DeviceGuard).SecurityServicesRunning) -contains 2) };Must='(?i)not running|did not say';Not='(?i)(^|/ )On\.'}
        @{Id='RDP-on';What='Remote Desktop allowed';Row='Remote Desktop';Make={ $k='HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server'; $script:r1=(Get-ItemProperty $k).fDenyTSConnections; Set-ItemProperty $k fDenyTSConnections 0 };Undo={ Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' fDenyTSConnections $script:r1 };Real={ [int](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server').fDenyTSConnections -eq 0 };Must='(?i)On: this PC accepts';Not='(?i)Off: nobody'}
    )
    foreach($c in $cases){
        try{
            & $c.Make; $real=[bool](& $c.Real)
            if(-not $real){ Note ('{0}: could not be made on this machine ({1}); not tested' -f $c.Id,$c.What); continue }
            $t=Get-Shown (Read-Page -Again) $c.Row
            if($c.Id -like 'FW*'){ Say ('WINDOWS firewall: '+(Get-FwNow)) }
            Result $c.Id ($t -match $c.Must -and $t -notmatch $c.Not) ('{0}, true in Windows; the page says: "{1}"' -f $c.What,$(if($t){$t}else{'(entry not found)'}))
        }catch{ Result $c.Id $false ('error: '+$_.Exception.Message) }
        finally{ try{ & $c.Undo }catch{ Note ('{0}: could not be put back: {1}' -f $c.Id,$_.Exception.Message) } }
    }
    $end=Read-Page -Again; foreach($n in 'Firewall','Administrator prompts (UAC)','Remote Desktop'){ Result ('BACK-'+$n.Split(' ')[0]) ((Get-Shown $end $n) -ceq (Get-Shown $base $n)) ('everything put back; before: "{0}"; now: "{1}"' -f (Get-Shown $base $n),(Get-Shown $end $n)) }
    # YUMRAM's own protection switched off in its settings, then the page a new user sees (Simple view, the default)
    Stop-Yum; Set-Config @{GuardEnabled=$false}; Start-Yum; $g=Read-Page
    foreach($n in 'Antivirus','YUMRAM Guard'){ $t=Get-Shown $g $n; Result ('OWN-OFF-'+$n.Replace(' ','')) ($t -match '(?i)\boff\b|not checked' -and $t -notmatch '(?i)(^|/ )On[: ]') ('YUMRAM''s protection switched off; the page says: "{0}"' -f $t) }
    Stop-Yum; Set-Config @{GuardEnabled=$false;ViewMode=$null}; Start-Yum; [void](Read-Page)
    $hit=@($script:AllNames | Where-Object { $_ -match '(?i)protection is off|not checked|Turn on (YUMRAM )?protection' } | Select-Object -Unique); Result 'SIMPLE-OFF' ($hit.Count -gt 0) ('default view, protection switched off; it warns with: "{0}"' -f ($hit -join '" | "'))
    Stop-Yum; Finish
}

if($Part -eq 'Browsers'){
    # The shape of a real Chrome profile folder; the extensions are empty and harmless. The one "known" ID comes from
    # YUMRAM's own list, only as a folder name: nothing of that extension is fetched or run.
    $ud=Join-Path $env:LOCALAPPDATA 'Google\Chrome\User Data'; if(Test-Path $ud){ Note 'Chrome already had a profile folder here; replaced for this test (GitHub machine)'; Remove-Item $ud -Recurse -Force }
    $bad=@([IO.File]::ReadAllLines((Join-Path $dir 'Core\Rules\malicious-extensions.txt')) | Where-Object { $_ -match '^[a-p]{32}$' })[0]
    $idOk='abcdefghijklmnopabcdefghijklmnop'; $idTwo='ponmlkjihgfedcbaponmlkjihgfedcba'; $idGone='aaaabbbbccccddddeeeeffffgggghhhh'; $store='https://clients2.google.com/service/update2/crx'
    function Add-Ext([string]$Prof,[string]$Id,[string]$Ver,[string]$Name,[bool]$FromStore){ $d=Join-Path $ud "$Prof\Extensions\$Id\${Ver}_0"; New-Item -ItemType Directory -Path $d -Force | Out-Null; $m=[ordered]@{manifest_version=3;name=$Name;version=$Ver}; if($FromStore){ $m.update_url=$store }; [IO.File]::WriteAllText((Join-Path $d 'manifest.json'),($m | ConvertTo-Json)) }
    function Set-Prefs([string]$Prof,[string[]]$Ids){ $s=[ordered]@{}; foreach($i in $Ids){ $s[$i]=@{state=1;location=1} }; [IO.File]::WriteAllText((Join-Path $ud "$Prof\Secure Preferences"),(@{extensions=@{settings=$s}} | ConvertTo-Json -Depth 6)); [IO.File]::WriteAllText((Join-Path $ud "$Prof\Preferences"),(@{extensions=@{settings=@{}}} | ConvertTo-Json -Depth 6)) }
    Add-Ext 'Default' $idOk '1.0' 'QA Good Helper' $true
    Add-Ext 'Profile 2' $bad '2.0' 'QA Listed One' $true
    Add-Ext 'Profile 2' $idTwo '9.0' 'QA Two Versions' $false; Add-Ext 'Profile 2' $idTwo '10.0' 'QA Two Versions' $false
    Add-Ext 'Profile 2' $idGone '3.0' 'QA Removed Long Ago' $true
    Set-Prefs 'Default' @($idOk); Set-Prefs 'Profile 2' @($bad,$idTwo)   # the last one is not in Chrome's own list any more
    [IO.File]::WriteAllText((Join-Path $ud 'Local State'),(@{profile=@{info_cache=@{'Default'=@{name='Home'};'Profile 2'=@{name='Work'}}}} | ConvertTo-Json -Depth 6))
    Set-Config; Start-Yum; [void](Read-Page); $a=@($script:AllNames | Where-Object { $_ -match '(?i)QA |extension|profile' } | Select-Object -Unique); foreach($x in $a){ Say ('PAGE '+$x) }
    $j=$a -join ' | '
    Result 'EXT-found' ($j -match 'QA Listed One') 'control: the listed extension is on the page at all'
    Result 'EXT-profile' ($j -match 'QA Listed One' -and $j -match '\bWork\b') 'the entry names the profile as Chrome shows it ("Work"), not the folder "Profile 2" (Q-012)'
    Result 'EXT-leftover' ($j -match 'QA Listed One' -and $j -notmatch 'QA Removed Long Ago') 'a folder Chrome no longer uses is not shown as installed (Q-012)'
    Result 'EXT-version' ($j -match 'version 10\.0') 'of two version folders the newer one counts: 10.0, not 9.0 (Q-012)'
    Result 'EXT-words' ($j -match 'QA Listed One' -and $j -notmatch 'Known malicious') 'an ID that is only on the list is not called "Known malicious" without the list''s own reason (Q-013)'
    Stop-Yum; Finish
}

if($Part -eq 'ExtList'){
    # The ten entries that rest only on one report (ops\releases\ADBLOCK-QA.md). Only empty, harmless folders with these IDs:
    # nothing of the extensions themselves is fetched or run.
    $ten=[ordered]@{'jpkfgepcmmchgfbjblnodjhldacghenp'='QA Pie';'iibpgpkhpfggipbacjfeijkloidhmiei'='QA Nine 1';'mbnbehikldjhnfehhnaidhjhoofhpehk'='QA Nine 2';'adlpodnneegcnbophopdmhedicjbcgco'='QA Nine 3';'camppjleccjaphfdbohjdohecfnoikec'='QA Nine 4';'cmkdbmfndkfgebldhnkbfhlneefdaaip'='QA Nine 5';'eingklpogjmofcedolfbgoomghkaamkn'='QA Nine 6';'gjcgfkhgpaccjpjokgpekpgpphgaanej'='QA Nine 7';'pgpdfnkeeppfohmophlpcfmciioeenig'='QA Nine 8';'jpnhbbmiiebacoblojhdagcffdnablkp'='QA Nine 9'}
    $pie='jpkfgepcmmchgfbjblnodjhldacghenp'
    if($NewListSha -notmatch '^[0-9a-fA-F]{64}$'){ throw '-Part ExtList needs -NewList and -NewListSha' }
    $NewList=(Resolve-Path -LiteralPath $NewList).Path; $ns=(Get-FileHash -LiteralPath $NewList -Algorithm SHA256).Hash; if($ns -ne $NewListSha){ throw "not the expected list ($ns)" }
    $ld=Join-Path $Out 'live'; $o=Invoke-Native { gh release download threat-db --repo bmjsoftware/YumRam --dir $ld --clobber --pattern 'yumram-extensions.txt' }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $live=Join-Path $ld 'yumram-extensions.txt'; $ls=(Get-FileHash -LiteralPath $live -Algorithm SHA256).Hash
    $a=[IO.File]::ReadAllLines($live); $b=[IO.File]::ReadAllLines($NewList); $d=@(Compare-Object $a $b -CaseSensitive)
    Result 'LIST-one-line' ($d.Count -eq 1 -and [string]$d[0].InputObject -ceq $pie -and [string]$d[0].SideIndicator -eq '<=') ('live list {0} lines, new list {1}; differences {2}: {3}' -f $a.Count,$b.Count,$d.Count,(($d | Select-Object -First 5 | ForEach-Object { $_.SideIndicator+' '+$_.InputObject }) -join ', '))
    # YUMRAM's own published code takes the list, in a process of its own; the address is a file on this machine
    $broken=Join-Path $Out 'broken.txt'; [IO.File]::WriteAllText($broken,[IO.File]::ReadAllText($NewList)+"this line is not an ID`n"); $bs=(Get-FileHash -LiteralPath $broken -Algorithm SHA256).Hash
    $hp=Join-Path $Out 'take-list.ps1'
    [IO.File]::WriteAllText($hp,'param([string]$Dir,[string]$List,[string]$Sha)
$ErrorActionPreference="Stop"; . (Join-Path $Dir "App\Bootstrap.ps1"); Initialize-YumConfig
$rel=[pscustomobject]@{assets=@([pscustomobject]@{name="yumram-extensions.txt";size=(Get-Item -LiteralPath $List).Length;digest=("sha256:"+$Sha.ToLowerInvariant());browser_download_url=([uri]$List).AbsoluteUri})}
try{ "TAKEN "+[string](Update-YumBadExtensionList -Release $rel) }catch{ "REFUSED "+$_.Exception.Message }
"FOLDER "+(Get-YumThreatDbFolder)')
    function Set-List([string]$File,[string]$Sha){ return (Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $hp -Dir $dir -List $File -Sha $Sha }) }
    $ud=Join-Path $env:LOCALAPPDATA 'Google\Chrome\User Data'; if(Test-Path $ud){ Remove-Item $ud -Recurse -Force }
    foreach($id in $ten.Keys){ $e=Join-Path $ud "Default\Extensions\$id\1.0_0"; New-Item -ItemType Directory -Path $e -Force | Out-Null; [IO.File]::WriteAllText((Join-Path $e 'manifest.json'),([ordered]@{manifest_version=3;name=$ten[$id];version='1.0';update_url='https://clients2.google.com/service/update2/crx'} | ConvertTo-Json)) }
    $set=[ordered]@{}; foreach($id in $ten.Keys){ $set[$id]=@{state=1;location=1} }; [IO.File]::WriteAllText((Join-Path $ud 'Default\Secure Preferences'),(@{extensions=@{settings=$set}} | ConvertTo-Json -Depth 6))
    function Read-Warned{
        # a large window and only the Browsers card, so that every row is really drawn
        [void][QaWin.W]::SetWindowPos([IntPtr]$script:Win.Current.NativeWindowHandle,[IntPtr]::Zero,0,0,1600,1000,0x40); Start-Sleep 2
        $c=Get-El 'AreaBrowsers'; if($c){ Invoke-El $c; Start-Sleep 3 }; [void](Read-Page)
        foreach($x in @($script:AllNames | Where-Object { $_ -match '(?i)QA (Pie|Nine)|malicious|public list|watch list' } | Select-Object -Unique)){ Say ('PAGE '+$x) }
        return @($ten.Values | Where-Object { $script:AllNames -ccontains ('Chrome: '+$_) })
    }
    foreach($step in @(@('LIVE',$live,$ls),@('NEW',$NewList,$ns))){
        Stop-Yum; Set-Config @{ClamAutoUpdate=$false}   # so that YUMRAM itself doesn't fetch the live list in between
        $t=Set-List $step[1] $step[2]; $file=(@($t | Where-Object { $_ -like 'FOLDER *' })[0] -replace '^FOLDER ','')+'\extensions.txt'
        $same=((Test-Path -LiteralPath $file) -and (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -eq $step[2])
        Result ('TAKE-'+$step[0]) ([bool]($t -match '^TAKEN True') -and $same) ('YUMRAM {0} takes the {1} list: {2}; the file it reads now is that list: {3}' -f $v,$step[0].ToLowerInvariant(),(($t | Where-Object { $_ -match '^(TAKEN|REFUSED)' }) -join ' '),$same)
        if($step[0] -eq 'NEW'){
            $w=Set-List $broken $ns; $f=Set-List $broken $bs; $still=((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -eq $ns)
            Result 'REFUSE-bad' ([bool]($f -match '^REFUSED') -and $still) ('control: a list with a line that is not an ID is refused: "{0}"; the good list stays: {1} (same checksum again: "{2}")' -f (($f | Where-Object { $_ -match '^(TAKEN|REFUSED)' }) -join ' '),$still,(($w | Where-Object { $_ -match '^(TAKEN|REFUSED)' }) -join ' '))
            Remove-Item -LiteralPath $file -Force; $x=Set-List $NewList ('0'*64); Result 'REFUSE-checksum' ([bool]($x -match '^REFUSED') -and -not (Test-Path -LiteralPath $file)) ('control: the right list with a wrong checksum is refused: "{0}"' -f (($x | Where-Object { $_ -match '^(TAKEN|REFUSED)' }) -join ' '))
            [void](Set-List $NewList $ns)
        }
        Start-Yum; $warn=@(Read-Warned); $end=((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -eq $step[2])
        $nine=@($warn | Where-Object { $_ -like 'QA Nine*' }).Count; $isPie=($warn -ccontains 'QA Pie')
        if($step[0] -eq 'LIVE'){ Result 'WARN-LIVE' ($isPie -and $nine -eq 9 -and $end) ('control, today''s list: Pie warned about {0}, the other nine {1} of 9; still that list at the end: {2}' -f $isPie,$nine,$end) }
        else{ Result 'WARN-NEW' (-not $isPie -and $nine -eq 9 -and $end) ('new list: Pie warned about {0} (must be False), the other nine {1} of 9; still that list at the end: {2}' -f $isPie,$nine,$end) }
    }
    Stop-Yum; Finish
}

if($Part -eq 'Window'){
    $pics=Join-Path $Out 'pictures'; New-Item -ItemType Directory -Path $pics -Force | Out-Null
    function Save-Picture([string]$Name){ $r=$script:Win.Current.BoundingRectangle; $w=[int]$r.Width; $g=[int]$r.Height; if($w -lt 50 -or $g -lt 50){ Note "no picture $Name"; return }; $b=New-Object Drawing.Bitmap($w,$g); $x=[Drawing.Graphics]::FromImage($b); try{ $x.CopyFromScreen([int]$r.X,[int]$r.Y,0,0,$b.Size); $b.Save((Join-Path $pics "$Name.png")) }finally{ $x.Dispose(); $b.Dispose() } }
    foreach($view in 'Detailed','Simple'){
        Stop-Yum; Set-Config $(if($view -eq 'Simple'){@{ViewMode=$null}}else{@{}}); Start-Yum
        $h=[IntPtr]$script:Win.Current.NativeWindowHandle
        foreach($size in @(900,560),@(1366,768),@(1920,1000)){
            [void][QaWin.W]::ShowWindow($h,1); [void][QaWin.W]::SetWindowPos($h,[IntPtr]::Zero,0,0,$size[0],$size[1],0x40); Start-Sleep 2; Move-PointerToTaskbar
            foreach($open in $false,$true){
                if($open){ $ss=Get-El 'ScanSettings'; if(-not $ss){ Note "$view $($size[0]): no Scanner settings button in this view"; continue }; Invoke-El $ss; Start-Sleep 2 }
                $r=$script:Win.Current.BoundingRectangle; $nm='{0}-{1}x{2}-{3}' -f $view,[int]$r.Width,[int]$r.Height,$(if($open){'settings-open'}else{'plain'}); Save-Picture $nm
                $it=Get-El 'Items'; $hgt=0; if($it){ $q=$it.Current.BoundingRectangle; if(-not $q.IsEmpty){ $hgt=[int]$q.Height } }
                if($view -eq 'Detailed'){ Result "LIST-$nm" ($hgt -ge 90) ('the list of protections is {0} px high (at least 90, about two entries; Q-024)' -f $hgt) }else{ Say ('SIZE {0}: list {1} px (information)' -f $nm,$hgt) }
                if($open){ Invoke-El (Get-El 'ScanSettings'); Start-Sleep 1 }
            }
        }
    }
    Say ('pictures: {0}; QA looks at each one' -f @(Get-ChildItem $pics).Count); Stop-Yum; Finish
}
