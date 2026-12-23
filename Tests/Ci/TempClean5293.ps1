#requires -Version 5.1
# QA, 22 Dec 2026 (Q-050): does Disk cleanup delete a person's own files from the Temp folder for good, although it says it won't?
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. YUMRAM is started with a Temp folder of the test's own; the other
# categories ticked by default clean this throwaway machine, as they would for a user.
#   BUTTON   Disk cleanup page, ticks left as they come, "Clean selected", "Yes"
#   WEEKLY   the weekly clean, switched on in the settings (it is off by default); nothing is pressed
#   UNTICK   the advice for people: both temporary-files lines unticked, the rest cleaned; every file in Temp must still be there
# Version 2 (CEO, 22 Dec): files opened today, files in a folder, and many more types that nobody has listed yet.
# Controls: .docx/.jpg/.txt (on YUMRAM's keep list) and a file changed today must stay; an old .tmp must go, else nothing was cleaned.
# Needs GuardStatus5290.ps1 and SecurityPage5293.ps1 next to it (the checked reader and the start/stop helpers).
param(
    [Parameter(Mandatory=$true)][string]$Out,
    [string]$Setup='',[string]$SetupSha='',[string]$Tag='v5.29.0',[string]$Version=''
)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='TempClean'
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0; $script:Notes=0

function Import-From([string]$File,[string[]]$Names,[switch]$Types){
    $f=Join-Path $PSScriptRoot $File; $tk=$null; $er=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($f,[ref]$tk,[ref]$er); if($er.Count){ throw "$File does not parse" }
    $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
    foreach($n in $Names){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n in $File" }; $x.Extent.Text }
    if($Types){ foreach($l in [IO.File]::ReadAllLines($f)){ if($l -match '^Add-Type '){ $l } } }
}
foreach($t in @(Import-From 'GuardStatus5290.ps1' @('Say','Result','Invoke-Native','Read-LogShared','Get-LogSince','Get-YumProcs','Get-WindowAnswer','Find-All','Move-Pointer','Move-PointerToTaskbar','Find-SecurityButton','Get-AllNames') -Types)){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SecurityPage5293.ps1' @('Note','Finish','Set-Config','Stop-Yum','Start-Yum','Get-El','Invoke-El','Save-Picture'))){ . ([scriptblock]::Create($t)) }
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
Say ('Machine: {0} build {1}; TempClean; YUMRAM {2}, setup SHA-256 {3}, {4}' -f $os.Caption,$os.BuildNumber,$v,$h.ToLowerInvariant(),$src)
$dir=Join-Path $env:LOCALAPPDATA 'QaTempClean\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'; $cfgFile=Join-Path $dir 'config.json'
$p=Start-Process -FilePath $Setup -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
if($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw ('setup exit {0}' -f $p.ExitCode) }

# ---- the person's files, in a Temp folder only YUMRAM (started from here) gets
$own=@('picture.webp','drawing.svg','clip.webm','video.wmv','song.ogg','page.html','book.epub','disk.iso','backup.tar','backup.gz','sheet.xlsb','text.pages','README','LICENSE','my notes','Makefile','f_00001a')   # 22 Dec, third version: names without an ending are a person's own files too
$more=@('heif','avif','jxl','dng','arw','orf','tga','eps','xcf','kra','sketch','fig','cdr','tgz','bz2','xz','zst','mobi','azw3','djvu','xps','cbz','numbers','ppsx','dotx','xltx','one','pub','vsdx','mpp','accdb','odg','tex','bib','json','xml','yaml','sql','db','sqlite','py','ipynb','pst','mbox','ost','opus','aac','wma','aiff','mid','m4v','mpg','3gp','flv','srt','stl','obj','step','3mf','skp','dxf','gpx','kml','ttf','otf','p12','cer','ovpn','sav','torrent','log','bak') | ForEach-Object { 'other.'+$_ }
$more=@($more)+'noextension'; $opened=@('opened-today.webp','opened-today.epub'); $inFolder=@('Holiday\picture.webp','Holiday\backup.tar','Holiday\LICENSE'); $dump=Join-Path $env:LOCALAPPDATA 'CrashDumps\qa-old.dmp'
$kept=@('letter.docx','photo.jpg','notes.txt'); $junk='leftover.tmp'; $today='changed-today.webp'
$qaTemp=Join-Path $env:LOCALAPPDATA 'QaTempClean\Temp'
function New-Files{
    if(Test-Path -LiteralPath $qaTemp){ Remove-Item -LiteralPath $qaTemp -Recurse -Force }
    New-Item -ItemType Directory -Path $qaTemp -Force | Out-Null; $b=New-Object byte[] 40960; (New-Object Random 5).NextBytes($b)
    # made (copied in) a moment ago, but last changed 3 days ago: that is how an opened attachment or a copied file looks
    # 22 Dec, second version: the fixed YUMRAM also spares what was added or opened today, so made, changed and opened are all 3 days ago here
    $old={ param($f) $o=(Get-Date).AddDays(-3); [IO.File]::SetCreationTime($f,$o); [IO.File]::SetLastWriteTime($f,$o); [IO.File]::SetLastAccessTime($f,$o) }
    foreach($n in ($own+$kept+$junk)){ $f=Join-Path $qaTemp $n; [IO.File]::WriteAllBytes($f,$b); & $old $f }
    New-Item -ItemType Directory -Path (Join-Path $qaTemp 'Holiday') -Force | Out-Null
    foreach($n in ($more+$inFolder)){ $f=Join-Path $qaTemp $n; [IO.File]::WriteAllBytes($f,$b); & $old $f }
    # there for 5 days, unchanged for 3, opened a moment ago
    foreach($n in $opened){ $f=Join-Path $qaTemp $n; [IO.File]::WriteAllBytes($f,$b); [IO.File]::SetCreationTime($f,(Get-Date).AddDays(-5)); [IO.File]::SetLastWriteTime($f,(Get-Date).AddDays(-3)); [IO.File]::SetLastAccessTime($f,(Get-Date)) }
    [IO.File]::WriteAllBytes((Join-Path $qaTemp $today),$b)
    New-Item -ItemType Directory -Path (Split-Path -Parent $dump) -Force | Out-Null; [IO.File]::WriteAllBytes($dump,$b); [IO.File]::SetLastWriteTime($dump,(Get-Date).AddDays(-3))
}
function Get-BinNames{ $r=@(); try{ $sh=New-Object -ComObject Shell.Application; $r=@($sh.Namespace(10).Items() | ForEach-Object { [string]$_.Name; [IO.Path]::GetFileName([string]$_.Path) }) }catch{ Note ('the Recycle Bin could not be read: '+$_.Exception.Message) }; return $r }
function Test-Files([string]$Case){
    $there={ param($n) Test-Path -LiteralPath (Join-Path $qaTemp $n) }
    if(& $there $junk){ Note "${Case}: the old .tmp is still there, so the Temp folder was not cleaned; not judged"; return }
    $k=@($kept+$today | Where-Object { -not (& $there $_) }); Result "$Case-control" ($k.Count -eq 0) ('control: .docx, .jpg, .txt and a file changed today must stay; gone: {0}' -f $(if($k.Count){$k -join ', '}else{'none'}))
    foreach($g in @(@('types nobody had listed',$more),@('opened today',$opened),@('in a folder',$inFolder))){ $x=@($g[1] | Where-Object { -not (& $there $_) }); Say ('{0}, {1}: {2} of {3} gone: {4}' -f $Case,$g[0],$x.Count,@($g[1]).Count,($x -join ', ')) }
    $all=@($own+$opened+$inFolder); $gone=@($all | Where-Object { -not (& $there $_) }); $bin=@(Get-BinNames); Say ('{0}: the Recycle Bin holds {1} names' -f $Case,$bin.Count)
    $back=@($gone | Where-Object { $n=[IO.Path]::GetFileName($_); $bin -contains $n -or $bin -contains [IO.Path]::GetFileNameWithoutExtension($n) })
    Result $Case ($gone.Count -eq 0) ('own files that must stay: {0}; gone: {1} ({2}); of those in the Recycle Bin: {3}' -f $all.Count,$gone.Count,($gone -join ', '),$back.Count)
    foreach($f in @(Get-ChildItem -LiteralPath $dir -Recurse -Filter 'disk-cleanup-last.txt' -ErrorAction SilentlyContinue)){ foreach($l in @([IO.File]::ReadAllLines($f.FullName) | Where-Object { $_ -match 'QaTempClean' } | Select-Object -First 16)){ Say ('YUMRAM''S OWN LIST '+($l -replace "`t",' | ')) } }
}
function Wait-Clean([datetime]$Since,[int]$Seconds){
    for($i=0;$i -lt $Seconds;$i+=5){ Start-Sleep 5; $l=@(Get-LogSince $logf $Since | Where-Object { $_ -match 'Disk cleanup.*: freed' }); if($l.Count){ Say ('LOG '+$l[-1]); return $true } }
    return $false
}
$A=[Windows.Automation.AutomationElement]; $TS=[Windows.Automation.TreeScope]; $oldTemp=$env:TEMP; $oldTmp=$env:TMP

try{
    New-Files; Remove-Item -LiteralPath $cfgFile -Force -ErrorAction SilentlyContinue; Set-Config
    $env:TEMP=$qaTemp; $env:TMP=$qaTemp; try{ Start-Yum }finally{ $env:TEMP=$oldTemp; $env:TMP=$oldTmp }
    Invoke-El (Get-El 'DiskCleanup')
    # the page measures first; the list is there when the first row's tick box can be found
    $box=$null; $c=New-Object Windows.Automation.AndCondition((New-Object Windows.Automation.PropertyCondition($A::ControlTypeProperty,[Windows.Automation.ControlType]::CheckBox)),(New-Object Windows.Automation.PropertyCondition($A::NameProperty,'Temporary files (your account)')))
    for($i=0;$i -lt 60 -and -not $box;$i++){ Start-Sleep 5; $box=$script:Win.FindFirst($TS::Descendants,$c) }
    if(-not $box){ throw 'the row "Temporary files (your account)" did not appear in 5 min' }
    $tick=[string]([Windows.Automation.TogglePattern]$box.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern)).Current.ToggleState
    Say ('BUTTON: "Temporary files (your account)" comes ticked: {0}' -f $tick); Save-Picture 'BUTTON-1-page'
    if($tick -ne 'On'){ Note 'BUTTON: the row is not ticked by default; not judged' }else{
        $t0=Get-Date; Invoke-El (Get-El 'CleanSelected')
        $q=$null; $qc=New-Object Windows.Automation.PropertyCondition($A::NameProperty,'YUMRAM - Disk cleanup')
        for($i=0;$i -lt 20 -and -not $q;$i++){ Start-Sleep 1; $q=$script:Win.FindFirst($TS::Descendants,$qc); if(-not $q){ $q=$A::RootElement.FindFirst($TS::Children,$qc) } }
        if(-not $q){ throw 'the question did not open' }
        foreach($e in @($q.FindAll($TS::Descendants,(New-Object Windows.Automation.PropertyCondition($A::ControlTypeProperty,[Windows.Automation.ControlType]::Text))))){ Say ('QUESTION '+(([string]$e.Current.Name) -replace '\s+',' ')) }
        Save-Picture 'BUTTON-2-question'
        $yes=$q.FindFirst($TS::Descendants,(New-Object Windows.Automation.PropertyCondition($A::AutomationIdProperty,'6'))); if(-not $yes){ throw 'no Yes button' }; Invoke-El $yes
        if(Wait-Clean $t0 900){ Start-Sleep 20; Save-Picture 'BUTTON-3-after'; Test-Files 'BUTTON' }else{ Note 'BUTTON: no "Disk cleanup: freed" line in 15 min; not judged' }
    }
}catch{ Result 'BUTTON' $false ('error: '+$_.Exception.Message) }

try{
    Stop-Yum; New-Files; Remove-Item -LiteralPath $cfgFile -Force -ErrorAction SilentlyContinue; Set-Config @{DiskAutoClean=$true}
    $t0=Get-Date; $env:TEMP=$qaTemp; $env:TMP=$qaTemp; try{ Start-Yum }finally{ $env:TEMP=$oldTemp; $env:TMP=$oldTmp }
    if(Wait-Clean $t0 900){ Start-Sleep 5; Save-Picture 'WEEKLY'; Test-Files 'WEEKLY' }else{ Note 'WEEKLY: no clean ran in 15 min; not judged' }
}catch{ Result 'WEEKLY' $false ('error: '+$_.Exception.Message) }

# ---- does the advice help? Both lines unticked with the keyboard, as a person can; something else stays ticked
try{
    Stop-Yum; New-Files; Remove-Item -LiteralPath $cfgFile -Force -ErrorAction SilentlyContinue; Set-Config
    $env:TEMP=$qaTemp; $env:TMP=$qaTemp; try{ Start-Yum }finally{ $env:TEMP=$oldTemp; $env:TMP=$oldTmp }
    Invoke-El (Get-El 'DiskCleanup'); Add-Type -AssemblyName System.Windows.Forms; $state=@{}
    foreach($name in 'Temporary files (your account)','Windows temporary files'){
        $c=New-Object Windows.Automation.AndCondition((New-Object Windows.Automation.PropertyCondition($A::ControlTypeProperty,[Windows.Automation.ControlType]::CheckBox)),(New-Object Windows.Automation.PropertyCondition($A::NameProperty,$name)))
        $box=$null; for($i=0;$i -lt 60 -and -not $box;$i++){ Start-Sleep 5; $box=$script:Win.FindFirst($TS::Descendants,$c) }; if(-not $box){ throw "the row '$name' did not appear in 5 min" }
        $tp=[Windows.Automation.TogglePattern]$box.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern)
        if([string]$tp.Current.ToggleState -eq 'On'){ $box.SetFocus(); Start-Sleep 1; [Windows.Forms.SendKeys]::SendWait(' '); Start-Sleep 2 }
        $state[$name]=[string]$tp.Current.ToggleState; Say ('UNTICK: {0}: {1}' -f $name,$state[$name])
    }
    Save-Picture 'UNTICK-1-page'
    if(@($state.Values | Where-Object { $_ -ne 'Off' }).Count){ Note 'UNTICK: a line could not be unticked by the keyboard; not judged' }else{
        $t0=Get-Date; Invoke-El (Get-El 'CleanSelected'); $q=$null; $qc=New-Object Windows.Automation.PropertyCondition($A::NameProperty,'YUMRAM - Disk cleanup')
        for($i=0;$i -lt 20 -and -not $q;$i++){ Start-Sleep 1; $q=$script:Win.FindFirst($TS::Descendants,$qc); if(-not $q){ $q=$A::RootElement.FindFirst($TS::Children,$qc) } }
        if(-not $q){ Note 'UNTICK: the question did not open; not judged' }else{
            Save-Picture 'UNTICK-2-question'; $yes=$q.FindFirst($TS::Descendants,(New-Object Windows.Automation.PropertyCondition($A::AutomationIdProperty,'6'))); if(-not $yes){ throw 'no Yes button' }; Invoke-El $yes
            if(-not (Wait-Clean $t0 900)){ Note 'UNTICK: no clean ran in 15 min; not judged' }
            elseif(Test-Path -LiteralPath $dump){ Note 'UNTICK: the old crash dump is still there, so nothing shows that a clean ran; not judged' }
            else{ $x=@(@($own+$more+$opened+$inFolder+$kept)+$junk+$today | Where-Object { -not (Test-Path -LiteralPath (Join-Path $qaTemp $_)) }); Result 'UNTICK-advice' ($x.Count -eq 0) ('with both lines unticked every file in Temp must stay; gone: {0} {1}' -f $x.Count,($x -join ', ')) }
        }
    }
}catch{ Result 'UNTICK-advice' $false ('error: '+$_.Exception.Message) }
Say ('pictures: {0}; QA looks at each one' -f @(Get-ChildItem $pics).Count); Stop-Yum; Finish
