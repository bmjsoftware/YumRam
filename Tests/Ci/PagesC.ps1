#requires -Version 5.1
# QA, 23 Dec 2026: two more group A lines whose fix nobody had seen on a screen. The published 5.29.0 first (the control), then the new version, each installed fresh.
# GITHUB'S MACHINES ONLY. It stops at once anywhere else.
#   PAUSED   87   the ransomware guard has paused a program: does uninstalling YUMRAM leave it frozen for good?
#                 The "program" only opens YUMRAM's own decoy file and writes one byte into it. YUMRAM is closed before the uninstall.
#   EXTLIST  108  GitHub's API can't be reached, the files can: does the list of harmful browser extensions still get its update, or does YUMRAM say it is old?
# The Security page (line 2) and updates of open programs (line 37) run in their own jobs with SecurityPage5293.ps1 and AutoUpdateOpen5293.ps1.
param([Parameter(Mandatory=$true)][string]$Out,[string]$Setup=$env:SETUP,[string]$Tag='v5.29.0')
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='PagesC'
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0; $script:Notes=0
function Import-From([string]$File,[string[]]$Names,[switch]$Types){
    $f=Join-Path $PSScriptRoot $File; $tk=$null; $er=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($f,[ref]$tk,[ref]$er); if($er.Count){ throw "$File does not parse" }
    $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
    foreach($n in $Names){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n in $File" }; $x.Extent.Text }
    if($Types){ foreach($l in [IO.File]::ReadAllLines($f)){ if($l -match '^Add-Type '){ $l } } }
}
foreach($t in @(Import-From 'GuardStatus5290.ps1' @('Say','Result','Invoke-Native','Read-LogShared','Get-LogSince','Get-YumProcs','Get-WindowAnswer','Find-All','Move-Pointer','Move-PointerToTaskbar','Find-SecurityButton') -Types)){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SecurityPage5293.ps1' @('Note','Finish','Set-Config','Stop-Yum','Start-Yum','Invoke-El','Save-Picture'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'IdentifyServices.ps1' @('Get-El','Install-Qa','Get-Text','Get-RowTexts'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'PagesA.ps1' @('New-Cond','Save-Screen','Select-Row','Get-Lists','Get-Scroll','Find-Box','Wait-Box','Get-BoxText','Push-Box','Assert-Fix','Get-In','Invoke-Case'))){ . ([scriptblock]::Create($t)) }
Add-Type -AssemblyName System.Drawing,System.Windows.Forms,UIAutomationClient,UIAutomationTypes
$pics=Join-Path $Out 'pictures'; New-Item -ItemType Directory -Path $pics -Force | Out-Null
$AE=[Windows.Automation.AutomationElement]; $TS=[Windows.Automation.TreeScope]; $CT=[Windows.Automation.ControlType]
$os=Get-CimInstance Win32_OperatingSystem; Say ('Machine: {0} build {1}, {2}; app {3}' -f $os.Caption,$os.BuildNumber,$env:PROCESSOR_ARCHITECTURE,$env:APP_COMMIT)
$v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
$sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
$d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
$old=Join-Path $d $n; if((Get-FileHash -LiteralPath $old -Algorithm SHA256).Hash -ne $sha){ throw 'not the published file' }
$dir=Join-Path $env:LOCALAPPDATA 'QaPagesC\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'
$editor='C:\Qa\QaEditor.exe'; New-Item -ItemType Directory 'C:\Qa' -Force | Out-Null
Add-Type -TypeDefinition @'
using System.IO;using System.Threading;
public class QaEditor{public static void Main(string[] a){using(var f=new FileStream(a[0],FileMode.Open,FileAccess.ReadWrite,FileShare.ReadWrite|FileShare.Delete)){f.Position=500;f.WriteByte(1);f.Flush(true);Thread.Sleep(3600000);}}}
'@ -OutputAssembly $editor -OutputType WindowsApplication
function Test-Frozen($P){ $P.Refresh(); if($P.HasExited){ return $false }; $t=@($P.Threads); return ($t.Count -gt 0 -and @($t | Where-Object { [string]$_.ThreadState -ne 'Wait' -or [string]$_.WaitReason -ne 'Suspended' }).Count -eq 0) }
# Runs the uninstall Windows' Apps list starts and answers its questions. $Paused: what to press when it asks about the paused program ('2' Cancel, '7' No = let it carry on).
function Invoke-UninstallYum([string]$Paused,[string]$Pic){
    $said=New-Object Collections.Generic.List[string]; $p=Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -ArgumentList '--uninstall' -PassThru; $sw=[Diagnostics.Stopwatch]::StartNew(); $idle=0; $script:Pids=@($p.Id)
    while($sw.Elapsed.TotalSeconds -lt 180 -and $idle -lt 25){ $q=Find-Box 'Uninstall YUMRAM'; if(-not $q){ Start-Sleep 1; $idle++; continue }; $idle=0
        $t=Get-BoxText $q; $said.Add($t); Save-Screen "$Pic-$($said.Count)"
        if($t -match 'Remove YUMRAM and its settings'){ Push-Box $q '6' }elseif($t -match 'paused this program because it acted like ransomware'){ Push-Box $q $Paused }else{ try{ Push-Box $q '2' }catch{ Push-Box $q '1' } }; Start-Sleep 2 }
    return ,$said.ToArray()
}
function Test-Paused([string]$Ver){
    $decoy=$null; $pw=$null; $note=Join-Path $dir 'ransom-paused.txt'
    try{
        for($i=0;$i -lt 40 -and -not $decoy;$i++){ Start-Sleep 3; $decoy=@(@(foreach($f in 'MyDocuments','MyPictures','Desktop'){ Get-ChildItem -LiteralPath ([Environment]::GetFolderPath($f)) -Filter '!YUMRAM guard*.docx' -Force -ErrorAction SilentlyContinue }) | Select-Object -First 1)[0] }
        if(-not $decoy){ throw 'the ransomware guard put no decoy file down' }; Start-Sleep 10
        $pw=Start-Process $editor -ArgumentList ('"{0}"' -f $decoy.FullName) -PassThru; for($i=0;$i -lt 120 -and -not ((Test-Path $note) -and (Test-Frozen $pw));$i++){ Start-Sleep 1 }
        $fr=Test-Frozen $pw; Say ('PAUSED {0}: the guard paused the program: {1}; note written: {2}' -f $Ver,$fr,(Test-Path $note)); if(-not $fr){ throw 'the guard did not pause the program, so nothing can be shown' }; Save-Screen "paused-$Ver"
        Stop-Yum
        if($Ver -ne '5.29.0'){ $a=Invoke-UninstallYum '2' "paused-$Ver-cancel"; Say ('PAUSED {0}, Cancel: {1}' -f $Ver,($a -join ' || ')); $there=Test-Path (Join-Path $dir 'YUMRAM.exe'); $fr=Test-Frozen $pw
            Result 'PAUSED-87-cancel' ([bool]($a -match 'paused this program') -and $there -and (Test-Path $note)) ('it asks before anything is removed: {0}; after Cancel YUMRAM is still installed: {1}, its note is still there: {2}, the program is still paused: {3}' -f [bool]($a -match 'paused this program'),$there,(Test-Path $note),$fr) }
        $a=Invoke-UninstallYum '7' "paused-$Ver-go"; Say ('PAUSED {0}, uninstall: {1}' -f $Ver,($a -join ' || ')); Start-Sleep 5; $gone=-not (Test-Path (Join-Path $dir 'YUMRAM.exe')); $fr=Test-Frozen $pw; $pw.Refresh(); $lives=-not $pw.HasExited
        if(-not $gone){ throw 'YUMRAM was not removed' }
        Assert-Fix $Ver 'PAUSED-87' (-not $fr -and ($Ver -eq '5.29.0' -or $lives)) ('YUMRAM is removed; the program is still there: {0}, still frozen: {1}; the person was asked about it: {2}' -f $lives,$fr,[bool]($a -match 'paused this program'))
    }finally{ if($pw){ try{ $pw.Kill() }catch{} } }
}
$hosts=Join-Path $env:windir 'System32\drivers\etc\hosts'; $hosts0=[IO.File]::ReadAllBytes($hosts)
function Update-List([string]$What){   # the page's own button; returns what the page says at the end
    Invoke-El (Get-El 'Security'); Start-Sleep 12; $b=$null; for($i=0;$i -lt 60 -and -not ($b -and $b.Current.IsEnabled);$i++){ $b=Get-El 'ClamUpdate'; Start-Sleep 2 }; Invoke-El $b; Start-Sleep 5
    $s=''; for($i=0;$i -lt 60;$i++){ $b=Get-El 'ClamUpdate'; $s=('{0} / {1}' -f (Get-Text 'Details'),(Get-Text 'ClamStatus')); if($b -and $b.Current.IsEnabled -and $s -match '(?i)rule files|not updated|is current'){ break }; Start-Sleep 2 }; Save-Screen $What; return $s
}
function Get-Ids([string]$F){ if(-not (Test-Path -LiteralPath $F)){ return 0 }; return @([IO.File]::ReadAllLines($F) | Where-Object { $_ -cmatch '^[a-p]{32}$' }).Count }
function Test-ExtList([string]$Ver){
    $list=Join-Path $dir 'threat-db\extensions.txt'; $s=Update-List "ext-$Ver-1"; $full=Get-Ids $list; Say ('EXTLIST {0}, GitHub answers: {1} IDs in the list; the page says "{2}"' -f $Ver,$full,$s); if($full -lt 160){ throw 'no list to make old' }
    Stop-Yum; $keep=@([IO.File]::ReadAllLines($list) | Where-Object { $_ -cmatch '^[a-p]{32}$' } | Select-Object -First 150); [IO.File]::WriteAllLines($list,$keep)
    $st=@(Get-ChildItem -LiteralPath $dir -Recurse -Filter '*.json' | Where-Object { [IO.File]::ReadAllText($_.FullName) -match '"ExtListSha"' })[0]; if(-not $st){ throw 'YUMRAM''s note about the list was not found' }
    [IO.File]::WriteAllText($st.FullName,([IO.File]::ReadAllText($st.FullName) -replace '("ExtListSha"\s*:\s*")[0-9a-f]{64}',('${1}'+('0'*64))),(New-Object Text.UTF8Encoding $false))
    try{
        [IO.File]::AppendAllText($hosts,"`r`n127.0.0.1 api.github.com`r`n"); Clear-DnsClientCache; Start-Yum; $s=Update-List "ext-$Ver-2"; $n=Get-Ids $list
    }finally{ [IO.File]::WriteAllBytes($hosts,$hosts0); Clear-DnsClientCache }
    Assert-Fix $Ver 'EXTLIST-108' ($n -eq $full -or $s -match 'list of harmful browser extensions was not updated') ('GitHub''s API can''t be reached: the old list had 150 IDs, now {0} of {1}; the page says "{2}"' -f $n,$full,$s)
    # D-126, no answer at all: neither GitHub's API nor its files can be reached. The page must not call anything current.
    $s5=''; try{ [IO.File]::AppendAllText($hosts,"`r`n127.0.0.1 api.github.com`r`n127.0.0.1 github.com`r`n"); Clear-DnsClientCache; $s5=Update-List "ext-$Ver-5" }finally{ [IO.File]::WriteAllBytes($hosts,$hosts0); Clear-DnsClientCache }
    Assert-Fix $Ver 'EXTLIST-108-no-way' ($s5 -match '(?i)not updated' -and $s5 -notmatch '(?i)is current') ('neither GitHub''s API nor its files can be reached: the page says "{0}"' -f $s5)
    # D-126, a damaged file of ours: GitHub answers again and the list is whole; then the list file is emptied while YUMRAM is closed.
    $s3=Update-List "ext-$Ver-3"; $n3=Get-Ids $list; Say ('EXTLIST {0}, GitHub answers again: {1} of {2} IDs; the page says "{3}"' -f $Ver,$n3,$full,$s3)
    if($n3 -ne $full){ Note ('EXTLIST {0}: the list is not whole again ({1} of {2}), so the emptied file shows nothing' -f $Ver,$n3,$full); return }
    Stop-Yum; [IO.File]::WriteAllText($list,''); Start-Yum; $s4=Update-List "ext-$Ver-4"; $n4=Get-Ids $list
    Assert-Fix $Ver 'EXTLIST-108-emptied' ($n4 -eq $full -or $s4 -match '(?i)extension') ('the list file was emptied while YUMRAM was closed, and GitHub answers: after "Update threat database" the list has {0} of {1} IDs; the page says "{2}"' -f $n4,$full,$s4)
}
try{
    foreach($d in @(Get-CimInstance -Namespace root\Microsoft\Windows\Storage -ClassName MSFT_PhysicalDisk -ErrorAction SilentlyContinue)){ Say ('For line 63, what Windows says about this drive''s health (0 healthy, 1 warning, 2 bad, 5 unknown): {0}' -f $d.HealthStatus) }
    foreach($r in @(@('5.29.0',$old),@('new',$Setup))){
        $ver=$r[0]; Stop-Yum; Install-Qa $r[1]; Set-Config @{ClamAutoUpdate=$false}; Start-Yum
        Invoke-Case 'EXTLIST' $ver { Test-ExtList $ver }; Invoke-Case 'PAUSED' $ver { Test-Paused $ver }
    }
}catch{ Result 'WHOLE' $false ('error: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); Save-Screen 'error' }
Say ('pictures: {0}, not looked at yet' -f @(Get-ChildItem $pics).Count); Stop-Yum; Finish
