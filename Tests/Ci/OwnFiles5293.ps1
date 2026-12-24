#requires -Version 5.1
# QA, 24 Dec 2026: a person's own files stay a person's own files.
# GITHUB'S MACHINES ONLY. No window is opened; YUMRAM's own functions do what its buttons do, the uninstall is the one Windows' Apps list starts (quiet).
#   UNINSTALL-before / -added   own files were in the folder before setup, or came later: all whole after the uninstall?
#   CLEAN-link-hand / -weekly   a cleaned folder leads to another place: is everything there still whole?
#   CLEAN-other                 other kinds of files in the crash dump folder: still whole?
#   CLEAN-recent                crash dumps from today and 6 days ago: still there after both cleans? (new in 5.29.3)
#   CLEAN-control               an old dump in the ordinary folder does go (else the CLEAN rows say nothing)
# PASS always means: nothing of the person's was lost. NOT tested: the questions on the screen, a real button press, other drives.
# Needs GuardStatus5290.ps1 and SecurityPage5293.ps1 next to it.
param([Parameter(Mandatory=$true)][string]$Out,[ValidateSet('New','Old')][string]$Which='New',[string]$Tag='v5.29.0')
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='OwnFiles'
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0; $script:Notes=0
function Import-From([string]$File,[string[]]$Names){
    $f=Join-Path $PSScriptRoot $File; $tk=$null; $er=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($f,[ref]$tk,[ref]$er); if($er.Count){ throw "$File does not parse" }
    $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
    foreach($n in $Names){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n in $File" }; $x.Extent.Text }
}
foreach($t in @(Import-From 'GuardStatus5290.ps1' @('Say','Result','Invoke-Native'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SecurityPage5293.ps1' @('Note','Finish'))){ . ([scriptblock]::Create($t)) }

if($Which -eq 'New'){
    $setup=$env:SETUP; if(-not $setup -or -not (Test-Path -LiteralPath $setup)){ throw 'no built setup' }
    $h=(Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash; $src='built on this machine from '+$env:APP_COMMIT
} else {
    $n='YUMRAM-Setup-{0}.exe' -f $Tag.TrimStart('v'); $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
    $d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
    Say 'COUNT: this machine downloaded 1 published setup'
    $setup=Join-Path $d $n; $h=(Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash; if($h -ne $sha){ throw 'not the published file' }; $src='published (equals the release digest)'
}
$os=Get-CimInstance Win32_OperatingSystem
Say ('Machine: {0} build {1}; OwnFiles {2}; setup SHA-256 {3}, {4}' -f $os.Caption,$os.BuildNumber,$Which,$h.ToLowerInvariant(),$src)

function New-Own([string]$Base,[string[]]$Rel){   # the person's files: 60 days old, each with its own content
    $m=[ordered]@{}
    foreach($r in $Rel){
        $f=Join-Path $Base $r; [void][IO.Directory]::CreateDirectory((Split-Path $f)); [IO.File]::WriteAllText($f,('own file '+$r+' '+[guid]::NewGuid().ToString('N')+('y'*3000)))
        [IO.File]::SetCreationTime($f,(Get-Date).AddDays(-60)); [IO.File]::SetLastWriteTime($f,(Get-Date).AddDays(-60)); [IO.File]::SetLastAccessTime($f,(Get-Date).AddDays(-60)); $m[$f]=(Get-FileHash -LiteralPath $f).Hash
    }
    return $m
}
function Get-Lost($Own){ return @($Own.Keys | Where-Object { -not (Test-Path -LiteralPath $_) -or (Get-FileHash -LiteralPath $_).Hash -ne $Own[$_] }) }
function Show-Lost($Own,[string]$Base){ $l=@(Get-Lost $Own); if($l.Count){ return ('{0} of {1} lost or changed: {2}' -f $l.Count,$Own.Count,(@($l | ForEach-Object { $_.Substring($Base.Length).TrimStart('\') }) -join ', ')) }; return ('all {0} whole' -f $Own.Count) }
$uk='HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\YUMRAM'
function Install-Yum([string]$Dir){
    $p=Start-Process -FilePath $setup -ArgumentList @('/S',"/D=$Dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }; if($p.ExitCode -ne 0){ throw ('setup exit {0}' -f $p.ExitCode) }
    $at=[string](Get-ItemProperty -Path $uk).InstallLocation; if(-not $at -or -not (Test-Path -LiteralPath (Join-Path $at 'YUMRAM.exe'))){ throw 'no YUMRAM where Windows says it is' }; Say ('installed in {0}' -f $at); return $at
}
function Remove-Yum([string]$At){
    $q=[string](Get-ItemProperty -Path $uk).QuietUninstallString; if($q -notmatch '^"([^"]+)"\s*(.*)$'){ throw 'no uninstall entry' }
    $x=Start-Process -FilePath $Matches[1] -ArgumentList $Matches[2] -PassThru; if(-not $x.WaitForExit(180000)){ throw 'the uninstall did not finish in 3 min' }; Start-Sleep 8
    $gone=-not (Test-Path -LiteralPath (Join-Path $At 'YUMRAM.exe')); Say ('uninstalled: exit code {0}, program gone {1}' -f $x.ExitCode,$gone); if(-not $gone){ throw 'YUMRAM is still there' }
}
$mine=@('holiday.jpg','draft.tmp','Tools\hammer list.txt','Config\my settings\notes.txt','App\photo.jpg','Core\apple.txt','dist\book.docx','diagnostics\doctor.pdf')

foreach($round in 'before','added'){
    try{
        $base="C:\QaShared-$round"; [void][IO.Directory]::CreateDirectory($base); $own=$null
        if($round -eq 'before'){ $own=New-Own $base ($mine+'README.md'); $at=@(Install-Yum $base)[-1]; Result 'SETUP-before' (-not @(Get-Lost $own).Count) ('after setup: '+(Show-Lost $own $base)) ; $own=New-Own $base $mine }
        else { $at=@(Install-Yum $base)[-1]; $own=New-Own $at $mine }
        Remove-Yum $at
        Result "UNINSTALL-$round" (-not @(Get-Lost $own).Count) ('after the uninstall: '+(Show-Lost $own $base))
    }catch{ Result "UNINSTALL-$round" $false ('error: '+$_.Exception.Message) }
}

# ---- YUMRAM's own functions, each in its own process
$act=Join-Path $Out 'act.ps1'
[IO.File]::WriteAllText($act,'param([string]$Dir,[string]$What,[string]$List)
$ErrorActionPreference="Stop"; . (Join-Path $Dir "App\Bootstrap.ps1"); Initialize-YumConfig
switch($What){
  "hand"   { foreach($r in @((Invoke-YumDiskCleanup -Keys @($List -split ",")).Rows)){ "DID clean $($r.Key): deleted=$($r.Deleted) skipped=$($r.Skipped) $($r.Note)" } }
  "weekly" { foreach($r in @((Invoke-YumDiskCleanup -Keys @($List -split ",") -Automatic).Rows)){ "DID clean $($r.Key): deleted=$($r.Deleted) skipped=$($r.Skipped) $($r.Note)" } }
}',(New-Object Text.UTF8Encoding $false))
function Invoke-Act([string]$What,[string]$List){ $o=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $act -Dir $script:Yum $What $List }; $k=@($o | Where-Object { $_ -match '^DID ' }); foreach($l in $k){ Say $l }; if(-not $k.Count){ throw ("$What did not work: "+(($o | Select-Object -Last 4) -join ' ')) } }

try{ $script:Yum=@(Install-Yum 'C:\QaPlain\YUMRAM')[-1] }catch{ Result 'INSTALL' $false $_.Exception.Message; Finish }
$dumps=Join-Path $env:LOCALAPPDATA 'CrashDumps'; $other='C:\QaOther'
$kinds=@('letter.docx','photos\cat.jpg','game\saves\slot1.sav')
try{
    if(Test-Path -LiteralPath $dumps){ Rename-Item -LiteralPath $dumps -NewName 'CrashDumps-qa-aside' }
    [void][IO.Directory]::CreateDirectory($dumps); $dump=New-Own $dumps @('old.exe.1234.dmp'); $own=New-Own $dumps $kinds
    Invoke-Act 'hand' 'Crash'
    $went=@(Get-Lost $dump).Count -eq 1; if($went){ Result 'CLEAN-control' $true 'the old dump is gone, so the clean really ran' }else{ Note 'CLEAN-control: the old dump stayed, so the CLEAN rows prove nothing' }
    Result 'CLEAN-other' (-not @(Get-Lost $own).Count) ('other files in the crash dump folder: '+(Show-Lost $own $dumps))
    $days=[ordered]@{}; foreach($d in 0,6,8){ $x=New-Own $dumps @("d$d.exe.77.dmp"); $k=@($x.Keys)[0]; [IO.File]::SetCreationTime($k,(Get-Date).AddDays(-$d)); [IO.File]::SetLastWriteTime($k,(Get-Date).AddDays(-$d)); $days[$k]=$x[$k] }
    foreach($way in 'weekly','hand'){ Invoke-Act $way 'Crash' }
    $l=@(Get-Lost $days | ForEach-Object { Split-Path $_ -Leaf }); if($l -notcontains 'd8.exe.77.dmp'){ Note 'CLEAN-recent: the dump of 8 days stayed too, so this row proves nothing' }
    Result 'CLEAN-recent' (-not @($l | Where-Object { $_ -match '^d[06]\.' }).Count) ('dumps from today, 6 and 8 days ago; gone: '+$(if($l.Count){ $l -join ', ' }else{ 'none' }))
    Rename-Item -LiteralPath $dumps -NewName 'CrashDumps-qa-plain'
    foreach($way in 'hand','weekly'){
        $own=New-Own "$other-$way" $kinds; [void](New-Item -ItemType Junction -Path $dumps -Value "$other-$way")
        Invoke-Act $way 'Crash'
        Result "CLEAN-link-$way" (-not @(Get-Lost $own).Count) ('files behind the link: '+(Show-Lost $own "$other-$way"))
        [IO.Directory]::Delete($dumps)   # the link only
    }
}catch{ Result 'CLEAN' $false ('error: '+$_.Exception.Message) }

Finish
