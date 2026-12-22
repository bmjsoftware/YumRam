#requires -Version 5.1
# QA, 22 Dec 2026 (CEO order): the browser extension list without Pie Adblock, right after it was published.
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. Only empty folders with extension IDs are made; no extension is fetched or run.
#   LIVE    the published file: checksum, only Pie's line missing (proved by putting the line back), the other four files unchanged
#   AUTO    an installed YUMRAM without any list gets it by itself from the internet
#   BUTTON  an installed YUMRAM that still has the old list gets the new one with "Update threat database"
#   Controls: with the shipped list and with the old list Pie is warned about; another listed extension is warned about every time.
# Needs GuardStatus5290.ps1 and SecurityPage5293.ps1 next to it.
param(
    [Parameter(Mandatory=$true)][string]$Out,
    [string]$Setup='',[string]$SetupSha='',[string]$Tag='v5.29.0',[string]$Version=''
)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='LiveList'
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0; $script:Notes=0

function Import-From([string]$File,[string[]]$Names,[switch]$Types){
    $f=Join-Path $PSScriptRoot $File; $tk=$null; $er=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($f,[ref]$tk,[ref]$er); if($er.Count){ throw "$File does not parse" }
    $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
    foreach($n in $Names){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n in $File" }; $x.Extent.Text }
    if($Types){ foreach($l in [IO.File]::ReadAllLines($f)){ if($l -match '^Add-Type '){ $l } } }
}
foreach($t in @(Import-From 'GuardStatus5290.ps1' @('Say','Result','Invoke-Native','Read-LogShared','Get-LogSince','Get-YumProcs','Get-WindowAnswer','Find-All','Move-Pointer','Move-PointerToTaskbar','Find-SecurityButton','Get-AllNames') -Types)){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SecurityPage5293.ps1' @('Note','Finish','Set-Config','Stop-Yum','Start-Yum','Get-El','Invoke-El','Read-Page','Save-Picture'))){ . ([scriptblock]::Create($t)) }
$script:Names=@()   # QA 22 Dec 17:30: Read-Page was missing in the first run (51181686718); that error also left the control's YUMRAM open, so AUTO-fetch looked at one with updates off
Add-Type -AssemblyName System.Drawing
$pics=Join-Path $Out 'pictures'; New-Item -ItemType Directory -Path $pics -Force | Out-Null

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
$os=Get-CimInstance Win32_OperatingSystem
Say ('Machine: {0} build {1}; LiveList; YUMRAM {2}, setup SHA-256 {3}, {4}' -f $os.Caption,$os.BuildNumber,$v,$h.ToLowerInvariant(),$src)
$dir=Join-Path $env:LOCALAPPDATA 'QaLiveList\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'; $cfgFile=Join-Path $dir 'config.json'
$p=Start-Process -FilePath $Setup -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
if($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw ('setup exit {0}' -f $p.ExitCode) }

$pie='jpkfgepcmmchgfbjblnodjhldacghenp'; $new='e83bd1e6b479c1afc2193dd8c7b9f7daa0228d8836534556f8e821c1c5617677'; $old='88d59df2d6b6d2a4734c3cb95f73e152f25d427e9845c5cb86cb8ff05c9883a7'
$same=[ordered]@{'build-log.txt'='1953404f2aa9abfb2c083296226a3f14bc5bd76676d214c560c055b788ff9cf9';'yumram-threat-db.sha256'='cdfd19c9b0cdb98cc57436bc773f8d7cdda6cdbaf5a579166d239da88e218b06';'yumram-threat-db.sig'='13ae6dba91afdc683db4c338dd566981191790ac37ada611af696d7a33ddf9d3';'yumram-threat-db.zip'='79f46c3ee2871a06e959f92158cca253d89753934b3e3b6e51b4b79c865b1278'}
function Get-Sum([string]$File){ if(-not (Test-Path -LiteralPath $File)){ return '' }; return (Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash.ToLowerInvariant() }

# ---- LIVE: what everyone gets, without an account
$o=Invoke-Native { gh api repos/bmjsoftware/YumRam/releases/tags/threat-db }; if($LASTEXITCODE){ throw ($o -join ' ') }; $rel=($o -join "`n") | ConvertFrom-Json
foreach($a in $rel.assets){ Say ('PUBLISHED {0} {1} {2} {3}' -f $a.name,$a.size,$a.digest,$a.updated_at) }
$bad=@(foreach($n in $same.Keys){ $x=@($rel.assets | Where-Object { $_.name -eq $n })[0]; if($null -eq $x -or [string]$x.digest -ne ('sha256:'+$same[$n])){ $n } })
Result 'LIVE-others' ($bad.Count -eq 0) ('the other four files are the ones from before; changed or missing: {0}' -f $(if($bad.Count){$bad -join ', '}else{'none'}))
[Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$live=Join-Path $Out 'live-extensions.txt'; Invoke-WebRequest -Uri 'https://github.com/bmjsoftware/YumRam/releases/download/threat-db/yumram-extensions.txt' -OutFile $live -UseBasicParsing -TimeoutSec 60; $ls=Get-Sum $live
$latin=[Text.Encoding]::GetEncoding(28591); $t=$latin.GetString([IO.File]::ReadAllBytes($live)); $ids=@([regex]::Matches($t,'(?m)^[a-p]{32}(?=\r?$)') | ForEach-Object { $_.Value })
Result 'LIVE-sum' ($ls -eq $new) ('the public file: {0}, {1} IDs, {2} bytes; Pie in it: {3}' -f $ls,$ids.Count,$t.Length,($ids -ccontains $pie))
# Pie's line put back where it was must give exactly the old file.
$before=Join-Path $Out 'old-extensions.txt'; $m=@([regex]::Matches($t,'(?m)^[a-p]{32}(?=\r?$)') | Where-Object { [string]::CompareOrdinal($_.Value,$pie) -gt 0 })[0]; $nl=$(if($t.Contains("`r`n")){"`r`n"}else{"`n"})
if($m -and $ids -cnotcontains $pie){ [IO.File]::WriteAllBytes($before,$latin.GetBytes($t.Insert($m.Index,$pie+$nl))) }
$oldOk=((Get-Sum $before) -eq $old); Result 'LIVE-only-Pie' $oldOk ('with Pie''s line put back it is exactly the old list: {0}' -f $oldOk)
if($ls -ne $new){ Say 'The published file is not the tested one; the parts with YUMRAM are not run.'; Finish }

# ---- a made-up Chrome folder: Pie and one other listed extension, both empty
$ud=Join-Path $env:LOCALAPPDATA 'Google\Chrome\User Data'; if(Test-Path $ud){ Remove-Item $ud -Recurse -Force }; $shipped=@([IO.File]::ReadAllLines((Join-Path $dir 'Core\Rules\malicious-extensions.txt')) | Where-Object { $_ -match '^[a-p]{32}$' }); $other=@($shipped | Where-Object { $_ -cne $pie -and $ids -ccontains $_ })[0]; $two=[ordered]@{$pie='QA Pie';$other='QA Listed'}; $set=[ordered]@{}
foreach($id in $two.Keys){ $e=Join-Path $ud "Default\Extensions\$id\1.0_0"; New-Item -ItemType Directory -Path $e -Force | Out-Null; [IO.File]::WriteAllText((Join-Path $e 'manifest.json'),([ordered]@{manifest_version=3;name=$two[$id];version='1.0';update_url='https://clients2.google.com/service/update2/crx'} | ConvertTo-Json)); $set[$id]=@{state=1;location=1} }
[IO.File]::WriteAllText((Join-Path $ud 'Default\Secure Preferences'),(@{extensions=@{settings=$set}} | ConvertTo-Json -Depth 6))
function Read-Warned([string]$Step){
    try{ ([Windows.Automation.WindowPattern]$script:Win.GetCurrentPattern([Windows.Automation.WindowPattern]::Pattern)).SetWindowVisualState([Windows.Automation.WindowVisualState]::Maximized); Start-Sleep 3 }catch{ Say 'the window was not maximized' }   # so that every row is really drawn
    $c=Get-El 'AreaBrowsers'; if($c){ Invoke-El $c; Start-Sleep 5 }; [void](Read-Page); Save-Picture $Step
    foreach($x in @($script:AllNames | Where-Object { $_ -match '(?i)QA (Pie|Listed)|malicious|1 installed|2 installed' } | Select-Object -Unique)){ Say ('PAGE '+$Step+': '+$x) }
    return @($two.Values | Where-Object { $script:AllNames -ccontains ('Chrome: '+$_) })
}
function Find-List{ $f=@(Get-ChildItem -LiteralPath $dir -Recurse -Filter 'extensions.txt' -File -ErrorAction SilentlyContinue | Where-Object { $_.Directory.Name -eq 'threat-db' })[0]; if($f){ return $f.FullName }; return '' }
function Wait-List([string]$Sum,[int]$Seconds){ $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.Elapsed.TotalSeconds -lt $Seconds){ $f=Find-List; if($f){ $s=''; try{ $s=Get-Sum $f }catch{}; if($s -eq $Sum){ return $sw.Elapsed.TotalSeconds } }; Start-Sleep 5 }; return -1 }
function Get-Allowance{ try{ $q=Invoke-RestMethod -Uri 'https://api.github.com/rate_limit' -Headers @{'User-Agent'='YUMRAM-QA'} -TimeoutSec 30; return [int]$q.resources.core.remaining }catch{ return -1 } }   # GitHub gives each address 60 anonymous questions an hour
function Show-Log([datetime]$Since){ foreach($l in @(Get-LogSince $logf $Since | Where-Object { $_ -match '(?i)threat database|extension' } | Select-Object -First 8)){ Say ('LOG '+$l) } }

try{   # control: the list that came with this version
    Remove-Item -LiteralPath $cfgFile -Force -ErrorAction SilentlyContinue; Set-Config @{ClamAutoUpdate=$false}; Start-Yum; $w=@(Read-Warned 'SHIPPED-control')
    Result 'SHIPPED-control' ($w -ccontains 'QA Pie' -and $w -ccontains 'QA Listed' -and -not (Find-List)) ('control: nothing downloaded yet; Pie warned about {0}, the other one {1}' -f ($w -ccontains 'QA Pie'),($w -ccontains 'QA Listed'))
    Stop-Yum
}catch{ Result 'SHIPPED-control' $false ('error: '+$_.Exception.Message) }

try{   # YUMRAM gets it by itself
    Stop-Yum; if(@(Get-YumProcs $dir).Count){ throw 'a YUMRAM from the part before is still open' }
    $left=Get-Allowance; Say ('AUTO: anonymous questions left at GitHub for this address: {0}' -f $left); $t0=Get-Date; Set-Config @{ClamAutoUpdate=$true}; Start-Yum; $s=Wait-List $new 900; Show-Log $t0
    if($s -lt 0 -and ($left -lt 3 -or (Get-Allowance) -lt 1)){ Note 'AUTO: the list did not come, but this address had no questions left at GitHub; not judged' }else{
        Result 'AUTO-fetch' ($s -ge 0) ('YUMRAM {0} fetched the new list by itself; seconds after its page opened: {1:N0} (-1 = not in 15 min); file now {2}' -f $v,$s,$(if(Find-List){Get-Sum (Find-List)}else{'none'}))
        if($s -ge 0){ Start-Sleep 30; Stop-Yum; Set-Config @{ClamAutoUpdate=$false}; Start-Yum; $w=@(Read-Warned 'AUTO-shown')
            Result 'AUTO-shown' ($w -cnotcontains 'QA Pie' -and $w -ccontains 'QA Listed') ('after the next start: Pie warned about {0} (must be False), the other one {1} (must be True)' -f ($w -ccontains 'QA Pie'),($w -ccontains 'QA Listed')) }
    }
    Stop-Yum
}catch{ Result 'AUTO-fetch' $false ('error: '+$_.Exception.Message) }

try{   # a PC that still has the old list, taken with YUMRAM's own code
    if(-not $oldOk){ throw 'the old list could not be rebuilt' }
    $hp=Join-Path $Out 'take-list.ps1'
    [IO.File]::WriteAllText($hp,'param([string]$Dir,[string]$List,[string]$Sha)
$ErrorActionPreference="Stop"; . (Join-Path $Dir "App\Bootstrap.ps1"); Initialize-YumConfig
$rel=[pscustomobject]@{assets=@([pscustomobject]@{name="yumram-extensions.txt";size=(Get-Item -LiteralPath $List).Length;digest=("sha256:"+$Sha);browser_download_url=([uri]$List).AbsoluteUri})}
try{ "TAKEN "+[string](Update-YumBadExtensionList -Release $rel) }catch{ "REFUSED "+$_.Exception.Message }')
    Stop-Yum; Set-Config @{ClamAutoUpdate=$false}; $h2=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $hp -Dir $dir -List $before -Sha $old }; $f=Find-List; $has=($f -and (Get-Sum $f) -eq $old); Say ('OLD: {0}' -f (($h2 | Select-Object -Last 2) -join ' / '))
    if(-not $has){ throw 'the old list was not taken' }
    Start-Yum; $w=@(Read-Warned 'OLD-control'); Result 'OLD-control' ($w -ccontains 'QA Pie' -and $w -ccontains 'QA Listed') ('control: with the old list Pie is warned about {0}, the other one {1}' -f ($w -ccontains 'QA Pie'),($w -ccontains 'QA Listed'))
    $left=Get-Allowance; Say ('BUTTON: anonymous questions left at GitHub for this address: {0}' -f $left)
    $t0=Get-Date; $b=Get-El 'ClamUpdate'; if(-not $b -or -not $b.Current.IsEnabled){ throw '"Update threat database" is not there or grey' }; Say ('BUTTON: pressed "{0}"' -f $b.Current.Name); Invoke-El $b
    $s=Wait-List $new 300; Show-Log $t0; Save-Picture 'BUTTON-after'
    if($s -lt 0 -and ($left -lt 3 -or (Get-Allowance) -lt 1)){ Note 'BUTTON: the list did not come, but this address had no questions left at GitHub; not judged' }else{
        Result 'BUTTON-fetch' ($s -ge 0) ('the button brought the new list over the old one after {0:N0} s (-1 = not in 5 min)' -f $s)
        if($s -ge 0){ Start-Sleep 15; Stop-Yum; Start-Yum; $w=@(Read-Warned 'BUTTON-shown')
            Result 'BUTTON-shown' ($w -cnotcontains 'QA Pie' -and $w -ccontains 'QA Listed') ('after the next start: Pie warned about {0} (must be False), the other one {1} (must be True)' -f ($w -ccontains 'QA Pie'),($w -ccontains 'QA Listed')) }
    }
}catch{ Result 'BUTTON-fetch' $false ('error: '+$_.Exception.Message) }
Say ('pictures: {0}; QA looks at each one' -f @(Get-ChildItem $pics).Count); Stop-Yum; Finish
