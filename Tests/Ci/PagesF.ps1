#requires -Version 5.1
# QA, 23 Dec 2026: four windows of group A lines that nobody had seen: until now setup, uninstall and wipe were tested without their questions.
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. The published 5.29.0 is the control.
#   Setup   84 85  YUMRAM 5.29.0 is installed in another folder and open. The setup WINDOW: does it offer that folder, ask before a second copy, and update the open YUMRAM?
#           83     the question of the uninstall, with a made-up file in the quarantine folder: does it say that the file goes for good?
#   Wipe    80     closing YUMRAM while it wipes free space. Only on its own virtual drive Q:, never on C: or D:.
param([Parameter(Mandatory=$true)][string]$Out,[Parameter(Mandatory=$true)][ValidateSet('Setup','Uninst','Wipe')][string]$Do,[string]$Setup=$env:SETUP,[string]$Tag='v5.29.0')
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part="PagesF-$Do"
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0; $script:Notes=0
function Import-From([string]$File,[string[]]$Names,[switch]$Types){
    $f=Join-Path $PSScriptRoot $File; $tk=$null; $er=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($f,[ref]$tk,[ref]$er); if($er.Count){ throw "$File does not parse" }
    $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
    foreach($n in $Names){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n in $File" }; $x.Extent.Text }
    if($Types){ foreach($l in [IO.File]::ReadAllLines($f)){ if($l -match '^Add-Type '){ $l } } }
}
foreach($t in @(Import-From 'GuardStatus5290.ps1' @('Say','Result','Invoke-Native','Read-LogShared','Get-LogSince','Get-YumProcs','Get-WindowAnswer','Find-All','Move-Pointer','Move-PointerToTaskbar','Find-SecurityButton') -Types)){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SecurityPage5293.ps1' @('Note','Finish','Set-Config','Stop-Yum','Start-Yum','Invoke-El'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'IdentifyServices.ps1' @('Get-El','Install-Qa','Get-Text'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'PagesA.ps1' @('New-Cond','Save-Screen','Select-Row','Get-Scroll','Find-Box','Wait-Box','Get-BoxText','Push-Box','Assert-Fix','Invoke-Case'))){ . ([scriptblock]::Create($t)) }
Add-Type -AssemblyName System.Drawing,System.Windows.Forms,UIAutomationClient,UIAutomationTypes
Add-Type -Namespace Qa -Name Msg -MemberDefinition '[DllImport("user32.dll",EntryPoint="PostMessageW")] public static extern bool Post(IntPtr h,int m,IntPtr w,IntPtr l); [DllImport("user32.dll",EntryPoint="SendMessageW",CharSet=CharSet.Unicode)] public static extern IntPtr Text(IntPtr h,int m,IntPtr w,string l);'
$pics=Join-Path $Out 'pictures'; New-Item -ItemType Directory -Path $pics -Force | Out-Null
$AE=[Windows.Automation.AutomationElement]; $TS=[Windows.Automation.TreeScope]; $CT=[Windows.Automation.ControlType]
$os=Get-CimInstance Win32_OperatingSystem; Say ('Machine: {0} build {1}, {2}; app {3}; part {4}' -f $os.Caption,$os.BuildNumber,$env:PROCESSOR_ARCHITECTURE,$env:APP_COMMIT,$Part)
$v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
$sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
$d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
$old=Join-Path $d $n; if((Get-FileHash -LiteralPath $old -Algorithm SHA256).Hash -ne $sha){ throw 'not the published file' }
$new=([IO.File]::ReadAllText((Join-Path $env:GITHUB_WORKSPACE 'app293\VERSION'))).Trim()
$dir='C:\QaTools\YUMRAM'; $second=Join-Path $env:LOCALAPPDATA 'Programs\YUMRAM'
# A question that has just opened may not take a press yet: try again for a few seconds.
function Push-Late($Box,[string]$Id){ for($k=1;;$k++){ try{ Push-Box $Box $Id; return }catch{ if($k -ge 3){ $h=[IntPtr]$Box.Current.NativeWindowHandle; if($h -eq [IntPtr]::Zero){ throw }; [void][Qa.Msg]::Post($h,0x111,[IntPtr][int]$Id,[IntPtr]::Zero); Say ('button {0} pressed through Windows' -f $Id); return }; Start-Sleep 1 } } }
function Get-Ver([string]$In){ $f=Join-Path $In 'VERSION'; if(Test-Path -LiteralPath $f){ return ([IO.File]::ReadAllText($f)).Trim() }; return 'none' }

# ---------------------------------------------------------------- the setup window (WinForms), driven as in Engineering's SetupWindowFirstStart.ps1
function Open-SetupWin([string]$File){
    $script:SetupP=Start-Process -FilePath $File -PassThru; $script:Pids=@($script:SetupP.Id)+@($script:Pids); $sw=[Diagnostics.Stopwatch]::StartNew()
    while($sw.Elapsed.TotalSeconds -lt 60){ foreach($w in @($AE::RootElement.FindAll($TS::Children,(New-Cond $AE::ProcessIdProperty ([int]$script:SetupP.Id))))){ if($w.FindFirst($TS::Descendants,(New-Cond $AE::NameProperty 'Install'))){ return $w } }; Start-Sleep 1 }
    throw 'the setup window did not open'
}
function Get-PathBox($W){ foreach($e in @($W.FindAll($TS::Descendants,(New-Cond $AE::ControlTypeProperty $CT::Edit)))){ $x=([Windows.Automation.ValuePattern]$e.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)).Current.Value; if($x -match '^[A-Za-z]:\\'){ return $e } }; throw 'no folder box in the setup window' }
function Get-PathText($W){ return ([Windows.Automation.ValuePattern](Get-PathBox $W).GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)).Current.Value }
function Set-PathText($W,[string]$To){ [void][Qa.Msg]::Text([IntPtr](Get-PathBox $W).Current.NativeWindowHandle,0xC,[IntPtr]::Zero,$To); Start-Sleep 1; if((Get-PathText $W) -ne $To){ throw 'the folder could not be written into the setup window' } }
function Push-Win($W,[string]$Name){ $b=$W.FindFirst($TS::Descendants,(New-Object Windows.Automation.AndCondition((New-Cond $AE::NameProperty $Name),(New-Cond $AE::ControlTypeProperty $CT::Button)))); if(-not $b){ throw "no button $Name in the setup window" }; [void][Qa.Msg]::Post([IntPtr]$b.Current.NativeWindowHandle,0xF5,[IntPtr]::Zero,[IntPtr]::Zero) }
function Get-WinTexts($W){ return (@($W.FindAll($TS::Descendants,(New-Cond $AE::ControlTypeProperty $CT::Text)) | ForEach-Object { [string]$_.Current.Name } | Where-Object { $_ }) -join ' | ') }
function Wait-Setup($W){ $t='';$seen=New-Object Collections.Generic.List[string]; for($i=0;$i -lt 240;$i++){ $t=Get-WinTexts $W; if($t -match '(Installing\.\.\.[^|]*|Installed\.[^|]*|Could not install[^|]*)'){ if(-not $seen.Contains($Matches[1])){ $seen.Add($Matches[1]) }; if($Matches[1] -notmatch '^Installing'){ break } }; Start-Sleep -Milliseconds 500 }; return ($seen -join ' => ') }
function Close-SetupWin{ if($script:SetupP -and -not $script:SetupP.HasExited){ try{ $script:SetupP.Kill() }catch{} }; Start-Sleep 2 }

function Test-SetupWin([string]$Ver,[string]$File){
    # Before each round: the published 5.29.0 in a folder of its own, open. No second copy anywhere.
    Stop-Yum; if(Test-Path -LiteralPath $second){ throw 'there is a second copy already' }
    Install-Qa $old; Set-Config @{CloseToBackground=$false}; Start-Yum; $before=@(Get-YumProcs $dir).Count; if(-not $before){ throw 'YUMRAM is not open' }
    $w=Open-SetupWin $File
    try{
        $offered=Get-PathText $w; $texts=Get-WinTexts $w; Save-Screen "setup-$Ver-1"; Say ('SETUP {0}: the window offers "{1}"; its texts: {2}' -f $Ver,$offered,$texts)
        if($Ver -ne '5.29.0'){
            Result 'SETUP-84-folder' ($offered -eq $dir -and $texts -match 'YUMRAM is already here and will be updated') ('the window offers the folder where YUMRAM is: {0}, and says that it will be updated: {1}' -f ($offered -eq $dir),($texts -match 'already here and will be updated'))
            Set-PathText $w $second; Push-Win $w 'Install'; $q=$null; for($i=0;$i -lt 60 -and -not $q;$i++){ Start-Sleep -Milliseconds 500; $q=Find-Box 'YUMRAM Setup' }
            if(-not $q){ Save-Screen "setup-$Ver-noquestion"; throw 'no question before a second copy' }; $t=Get-BoxText $q; Save-Screen "setup-$Ver-2"; Push-Late $q '7'; Start-Sleep 4
            Result 'SETUP-84-second' ($t -match 'already installed in' -and $t -match 'second copy' -and -not (Test-Path -LiteralPath $second)) ('another folder: it asks "{0}"; after No there is a second copy: {1}' -f $t,(Test-Path -LiteralPath $second))
            Set-PathText $w $dir
        }
        $t0=Get-Date; Push-Win $w 'Install'; $said=Wait-Setup $w; Save-Screen "setup-$Ver-3"; Say ('SETUP {0}: after "Install" the window says: {1}' -f $Ver,$said); if($said -notmatch 'Installed\.'){ throw 'the setup did not finish' }
        Push-Win $w 'Finish'; Start-Sleep 25
        $want=$(if($Ver -eq '5.29.0'){ '5.29.0' }else{ $new }); $first=Get-Ver $dir; $sec=Get-Ver $second; $run1=@(Get-YumProcs $dir | Where-Object { $_.CreationDate -gt $t0 }).Count; $runOld=@(Get-YumProcs $dir | Where-Object { $_.CreationDate -le $t0 }).Count; $run2=@(Get-YumProcs $second).Count
        $mark=[bool](Select-String -LiteralPath (Join-Path $dir 'config.json') -Pattern '"CloseToBackground"\s*:\s*false' -Quiet -ErrorAction SilentlyContinue)
        $f=('the first folder has {0}, a second copy: {1}; the YUMRAM that was open is still running: {2}; started afterwards: {3} from the first folder, {4} from the second; own settings still there: {5}' -f $first,$sec,($runOld -gt 0),$run1,$run2,$mark)
        Assert-Fix $Ver 'SETUP-84-one' ($sec -eq 'none' -and $first -eq $want) $f
        Assert-Fix $Ver 'SETUP-85' ($runOld -eq 0 -and $run1 -gt 0 -and $first -eq $want) $f
        Save-Screen "setup-$Ver-4"
    }finally{ Close-SetupWin; Stop-Yum; foreach($p in @(Get-YumProcs $second)){ try{ Stop-Process -Id $p.ProcessId -Force }catch{} }; Start-Sleep 3; if(Test-Path -LiteralPath $second){ Remove-Item -LiteralPath $second -Recurse -Force } }
}
function Test-Uninst([string]$Ver,[string]$File){
    Stop-Yum; Install-Qa $File; $qd=Join-Path $dir 'clamav\quarantine'; New-Item -ItemType Directory -Path $qd -Force | Out-Null; $qf=Join-Path $qd 'qa-made-up.quarantine'; [IO.File]::WriteAllText($qf,'made up by QA')
    foreach($press in '7','6'){
        $p=Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -ArgumentList '--uninstall' -PassThru; $script:Pids=@($p.Id); $q=Wait-Box 'Uninstall YUMRAM' 60; if(-not $q){ throw 'the uninstall asked nothing' }
        $t=''; for($k=0;$k -lt 10 -and -not $t;$k++){ $t=Get-BoxText $q; if(-not $t){ Start-Sleep 1 } }; if(-not $t){ throw 'NO RESULT: the question could not be read' }; Save-Screen "uninstall-$Ver-$press"; Push-Late $q $press; Start-Sleep 3
        for($i=0;$i -lt 40 -and -not $p.HasExited;$i++){ $m=Find-Box 'Uninstall YUMRAM'; if($m){ Say ('UNINST {0}: afterwards it says "{1}"' -f $Ver,(Get-BoxText $m)); try{ Push-Box $m '2' }catch{ Push-Box $m '1' } }; Start-Sleep 2 }; Start-Sleep 5
        $there=Test-Path -LiteralPath (Join-Path $dir 'App\YUMRAM.ps1'); $qThere=Test-Path -LiteralPath $qf; $rest=$(if(Test-Path -LiteralPath $dir){ (@(Get-ChildItem -LiteralPath $dir -Force | ForEach-Object { $_.Name }) -join ', ') }else{ 'the folder is gone' })   # not $file: that is the parameter $File, a text
        if($press -eq '7'){ Say ('UNINST {0}: it asks "{1}"; after No: YUMRAM there {2}, the quarantined file there {3}' -f $Ver,$t,$there,$qThere); $no=$there -and $qThere; $told=($t -match '1 file in YUMRAM''s quarantine is deleted for good' -and $t -match 'choose No and put it back'); if(-not $no){ throw 'No did not leave everything as it was' } }
        else{ if($there){ throw 'YUMRAM was not removed after Yes' }; Assert-Fix $Ver 'UNINST-83' ($told -and $no -and -not $qThere) ('the question says that the quarantined file goes for good and how to keep it: {0}; No leaves everything: {1}; after Yes the file is gone: {2}; left in YUMRAM''s folder: {3}' -f $told,$no,(-not $qThere),$rest) }
    }
}

# ---------------------------------------------------------------- closing during a wipe
$fill='Q:\EFSTMPWP'
function Get-Free{ [int]((New-Object IO.DriveInfo 'Q').AvailableFreeSpace/1MB) }
function Get-Wipers{   # one process alone has no Count in Windows PowerShell: always count @(Get-Wipers)
    return @(Get-CimInstance Win32_Process -Filter "Name='cipher.exe'") }
function Close-Main{ [void][Qa.Msg]::Post([IntPtr]$script:Win.Current.NativeWindowHandle,0x10,[IntPtr]::Zero,[IntPtr]::Zero) }   # what the X does
function Test-Wipe([string]$Ver,[string]$File){
    Stop-Yum; Get-Wipers | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }; Start-Sleep 5; if(Test-Path -LiteralPath $fill){ Remove-Item -LiteralPath $fill -Recurse -Force }
    Install-Qa $File; Set-Config @{CloseToBackground=$false}; Start-Yum; $free0=Get-Free
    Invoke-El (Get-El 'DiskCleanup'); Start-Sleep 12; Invoke-El (Get-El 'Wipe'); Start-Sleep 3; $title='YUMRAM - Wipe free space'; $q=Find-Box $title
    if(-not $q){   # several drives: a menu, only the entry of Q: is pressed
        $mi=$null; foreach($r in @($AE::RootElement.FindAll($TS::Children,[Windows.Automation.Condition]::TrueCondition))){ if($script:Pids -notcontains $r.Current.ProcessId){ continue }; foreach($m in @($r.FindAll($TS::Descendants,(New-Cond $AE::ControlTypeProperty $CT::MenuItem)))){ $nm=[string]$m.Current.Name; Say ('WIPE {0}: in the menu "{1}"' -f $Ver,$nm); if($nm -cmatch '^Q:' ){ $mi=$m } } }
        if(-not $mi){ throw 'the drive Q: is not in the menu' }; Invoke-El $mi; $q=Wait-Box $title 20 }
    if(-not $q){ throw 'no question before the wipe' }; $t=Get-BoxText $q; if($t -cnotmatch 'free space on Q:'){ try{ Push-Late $q '2' }catch{}; throw "not the test drive: $t" }
    Push-Late $q '1'; $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.Elapsed.TotalSeconds -lt 120 -and $free0-(Get-Free) -lt 1500){ Start-Sleep -Milliseconds 200 }
    if(-not @(Get-Wipers).Count){ throw 'the wipe is not running' }; Say ('WIPE {0}: runs since {1:N0} s; free {2} MB of {3}' -f $Ver,$sw.Elapsed.TotalSeconds,(Get-Free),$free0)
    Close-Main; $q=Wait-Box $title 12
    if($q){
        $t=Get-BoxText $q; Save-Screen "wipe-$Ver-question"; Push-Late $q '7'; Start-Sleep 4; $open=@(Get-YumProcs $dir).Count -gt 0; $goes=@(Get-Wipers).Count -gt 0; Say ('WIPE {0}: closing asks "{1}"; after No: YUMRAM open {2}, wipe goes on {3}' -f $Ver,$t,$open,$goes)
        if(-not $goes){ throw 'the wipe had ended by itself before the second try' }
        Close-Main; $q=Wait-Box $title 12; if(-not $q){ throw 'the second try asked nothing' }; Push-Late $q '6' }
    for($i=0;$i -lt 40 -and @(Get-YumProcs $dir).Count;$i++){ Start-Sleep 1 }; Start-Sleep 5; $shut=@(Get-YumProcs $dir).Count -eq 0; $left=@(Get-Wipers).Count; $free1=Get-Free; $there=Test-Path -LiteralPath $fill; Save-Screen "wipe-$Ver-end"
    if(-not $shut){ throw 'YUMRAM did not close' }
    $txt=('YUMRAM is closed; the wipe''s program still runs: {0}; its folder is there: {1}; free {2} MB, before {3} MB' -f ($left -gt 0),$there,$free1,$free0)
    Assert-Fix $Ver 'WIPE-80-ask' ([bool]$t -and $t -match 'still wiping the free space on Q:' -and $open -and $goes) ('it asks before closing: {0}; No keeps both going: {1}' -f ($t -match 'still wiping'),($open -and $goes))
    Assert-Fix $Ver 'WIPE-80-clean' ($left -eq 0 -and -not $there -and $free1 -gt $free0-150) $txt
}
try{
    if($Do -eq 'Setup'){
        foreach($r in @(@('5.29.0',$old),@('new',$Setup))){ $ver=$r[0];$file=$r[1]; Invoke-Case 'SETUP' $ver { Test-SetupWin $ver $file } }
    }elseif($Do -eq 'Uninst'){
        Install-Qa $old; Set-Config; Start-Yum   # YUMRAM's own window first: without it the reader saw no text in the questions (runs 51472258157 to 51474412858)
        foreach($r in @(@('5.29.0',$old),@('new',$Setup))){ $ver=$r[0];$file=$r[1]; Invoke-Case 'UNINST' $ver { Test-Uninst $ver $file } }
    }else{
        $vhd=Join-Path $env:RUNNER_TEMP 'qa-wipe.vhdx'; $dp=Join-Path $Out 'dp.txt'
        # YUMRAM refuses to wipe SSDs, and Windows calls an ordinary virtual drive here an SSD. A drive made of a storage pool has no kind of its own.
        [IO.File]::WriteAllLines($dp,[string[]]@("create vdisk file=`"$vhd`" maximum=14336 type=expandable","select vdisk file=`"$vhd`"",'attach vdisk'))
        [void](Invoke-Native { diskpart.exe /s $dp }); Start-Sleep 8
        $pd=@(Get-PhysicalDisk | Where-Object { $_.CanPool -and $_.Size -gt 12GB -and $_.Size -le 14336MB }); Say ('drives that can go into a pool: {0}' -f (@($pd | ForEach-Object { '{0} {1:N1} GB {2}' -f $_.FriendlyName,($_.Size/1GB),$_.MediaType }) -join '; ')); if($pd.Count -ne 1){ throw 'NO RESULT: the test drive can not be put into a pool' }
        [void](New-StoragePool -FriendlyName 'QaPool' -StorageSubSystemUniqueId (Get-StorageSubSystem | Select-Object -First 1).UniqueId -PhysicalDisks $pd)
        $vd=New-VirtualDisk -StoragePoolFriendlyName 'QaPool' -FriendlyName 'QaSpace' -ResiliencySettingName Simple -ProvisioningType Fixed -UseMaximumSize
        $dk=$vd | Get-Disk; $dk | Initialize-Disk -PartitionStyle GPT -ErrorAction SilentlyContinue; [void]($dk | New-Partition -UseMaximumSize -DriveLetter Q | Format-Volume -FileSystem NTFS -NewFileSystemLabel 'QAWIPE' -Confirm:$false); Start-Sleep 5
        $di=New-Object IO.DriveInfo 'Q'; if(-not $di.IsReady -or $di.VolumeLabel -ne 'QAWIPE'){ throw 'the test drive is not there' }
        Say ('the test drive Q: has {0:N1} GB free; kinds Windows knows for it: {1}' -f ($di.AvailableFreeSpace/1GB),(@(Get-PhysicalDisk | Where-Object { [string]$_.DeviceId -eq [string]$dk.Number } | ForEach-Object { [string]$_.MediaType }) -join ', '))
        $own='Q:\my own file.txt'; [IO.File]::WriteAllText($own,('my own words '*2000)); $h=(Get-FileHash -LiteralPath $own).Hash
        foreach($r in @(@('5.29.0',$old),@('new',$Setup))){ $ver=$r[0];$file=$r[1]; Invoke-Case 'WIPE' $ver { Test-Wipe $ver $file } }
        Result 'WIPE-own' ((Test-Path -LiteralPath $own) -and (Get-FileHash -LiteralPath $own).Hash -eq $h) 'the file that was on the drive is unchanged'
    }
}catch{ Result 'WHOLE' $false ('error: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); Save-Screen 'error' }
Say ('pictures: {0}, not looked at yet' -f @(Get-ChildItem $pics).Count); Stop-Yum; Finish
