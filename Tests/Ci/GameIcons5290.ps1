#requires -Version 5.1
# QA, 24 Dec 2026: "Play with YUMRAM" and desktop icons.
# GITHUB'S MACHINES ONLY. YUMRAM's own functions do what the buttons do; the uninstall is the one Windows' Apps list starts, quiet, without administrator rights.
#   REMOVE-shared-plain   icon on the shared desktop, game removed without administrator rights: is the original still somewhere?
#   REMOVE-shared-admin   the same with administrator rights: is the original back?
#   REMOVE-shared-held    the same as -plain, but Windows refuses to delete YUMRAM's icon (stand-in: the icon is marked read-only): is the original still somewhere?
#   SAME-NAME             another icon with the same name: is it still somewhere?
#   UNINSTALL-own         icon on the person's own desktop: back after the uninstall?
#   UNINSTALL-shared      icon on the shared desktop: is the original still somewhere after the uninstall?
#   UNINSTALL-dead        no icon that starts a missing YUMRAM.exe is left
#   COPY-before           a copy of the folder "Game shortcuts" made before the uninstall holds the originals
#   OTHERS                can another ordinary account read the program that the icon on the shared desktop starts?
# PASS always means: nothing of the person's was lost. NOT tested: a click in the window, a real game, a second real account.
# Needs GuardStatus5290.ps1 and SecurityPage5293.ps1 next to it.
param([Parameter(Mandatory=$true)][string]$Out,[ValidateSet('New','Old')][string]$Which='Old',[string]$Tag='v5.29.0')
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='GameIcons'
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
Say ('Machine: {0} build {1}; GameIcons {2}; setup SHA-256 {3}, {4}' -f $os.Caption,$os.BuildNumber,$Which,$h.ToLowerInvariant(),$src)

# ---- install in the folder that Setup suggests
$uk='HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\YUMRAM'
$p=Start-Process -FilePath $setup -ArgumentList '/S','/NoLaunch' -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }; if($p.ExitCode -ne 0){ throw ('setup exit {0}' -f $p.ExitCode) }
$at=[string](Get-ItemProperty -Path $uk).InstallLocation; $exe=Join-Path $at 'YUMRAM.exe'; if(-not (Test-Path -LiteralPath $exe)){ throw 'no YUMRAM where Windows says it is' }; Say 'installed in the folder that Setup suggests'
$keep=Join-Path $at 'Game shortcuts'

# ---- what the buttons do, with YUMRAM's own functions, each time in its own process
$work=Join-Path $env:LOCALAPPDATA 'QaIcons'; [void][IO.Directory]::CreateDirectory($work); $act=Join-Path $work 'act.ps1'; $job=Join-Path $work 'job.json'; $done=Join-Path $work 'done.txt'
[IO.File]::WriteAllText($act,'param([string]$Job,[string]$Done)
$ErrorActionPreference="Stop"; $r=New-Object Collections.Generic.List[string]
try{
  $j=[IO.File]::ReadAllText($Job) | ConvertFrom-Json
  $adm=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  $can=$false; $probe=Join-Path ([Environment]::GetFolderPath("CommonDesktopDirectory")) ("qa-probe-"+[guid]::NewGuid().ToString("N")+".txt"); try{ [IO.File]::WriteAllText($probe,"x"); [IO.File]::Delete($probe); $can=$true }catch{}
  $r.Add("RIGHTS administrator=$adm, can write to the shared desktop=$can")
  if($j.What -eq "uninstall"){ $x=Start-Process -FilePath $j.File -ArgumentList $j.Args -PassThru; [void]$x.Handle; if($x.WaitForExit(180000)){ $r.Add("DID uninstall, exit code "+$x.ExitCode) }else{ $r.Add("ERROR the uninstall did not end in 3 min") } }
  else{
    . (Join-Path $j.Dir "App\Bootstrap.ps1"); Initialize-YumConfig
    $g=ConvertTo-YumGameLaunch ([pscustomobject]@{Name=$j.Name;Target=$j.Target;Prepare=$true})
    if($j.What -eq "swap"){ $s=New-YumGameShortcut -Game $g; $r.Add("DID swap $($j.Name): replaced=$($s.Replaced), icon now "+[IO.Path]::GetFileName([string]$s.Path)) }
    if($j.What -eq "remove"){ $b=Restore-YumGameDesktopShortcut -Name $j.Name -Game $g; $r.Add("DID remove $($j.Name): YUMRAM says that $b came back") }
  }
}catch{ $r.Add("ERROR "+$_.Exception.Message) }
[IO.File]::WriteAllLines($Done+".tmp",$r); [IO.File]::Move($Done+".tmp",$Done)',(New-Object Text.UTF8Encoding $false))
function Invoke-Step($Step,[switch]$Plain){
    if([IO.File]::Exists($done)){ [IO.File]::Delete($done) }; [IO.File]::WriteAllText($job,($Step | ConvertTo-Json -Compress),(New-Object Text.UTF8Encoding $false))
    if($Plain){ $o=Invoke-Native { & runas.exe /trustlevel:0x20000 ('powershell.exe -NoProfile -ExecutionPolicy Bypass -File {0} -Job {1} -Done {2}' -f $act,$job,$done) }; if($LASTEXITCODE){ throw ('runas: '+($o -join ' ')) } }
    else{ $o=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $act -Job $job -Done $done } }
    for($i=0;$i -lt 440 -and -not [IO.File]::Exists($done);$i++){ Start-Sleep -Milliseconds 500 }; if(-not [IO.File]::Exists($done)){ throw 'the step did not end' }
    Start-Sleep 1; $l=@([IO.File]::ReadAllLines($done)); foreach($x in $l){ Say ('{0}: {1}' -f $(if($Plain){'without rights'}else{'as administrator'}),$x) }
    if(@($l | Where-Object { $_ -like 'ERROR*' }).Count -or -not @($l | Where-Object { $_ -like 'DID*' }).Count){ throw ('the step did not work: '+($l -join ' ')) }
    if($Plain -and -not @($l | Where-Object { $_ -match 'administrator=False, can write to the shared desktop=False' }).Count){ throw 'this step still had administrator rights, so it proves nothing' }
}

# ---- the person's icons
$own=[Environment]::GetFolderPath('Desktop'); $all=[Environment]::GetFolderPath('CommonDesktopDirectory'); [void][IO.Directory]::CreateDirectory($own)
$sh=New-Object -ComObject WScript.Shell
function New-Prog([string]$Name){ $d="C:\QaIcons\$Name"; [void][IO.Directory]::CreateDirectory($d); $f=Join-Path $d "$Name.exe"; Copy-Item (Join-Path $env:WINDIR 'System32\where.exe') $f; return $f }
function New-Icon([string]$Folder,[string]$Name,[string]$Target){ $f=Join-Path $Folder "$Name.lnk"; $s=$sh.CreateShortcut($f); $s.TargetPath=$Target; $s.Description="the person's own icon for $Name"; $s.Save(); return @{Path=$f;Hash=(Get-FileHash -LiteralPath $f).Hash} }
function Find-Icon([string]$Hash,[string[]]$In){ foreach($d in $In){ if(Test-Path -LiteralPath $d){ foreach($f in @(Get-ChildItem -LiteralPath $d -Recurse -File -Force)){ if((Get-FileHash -LiteralPath $f.FullName).Hash -eq $Hash){ return $f.FullName } } } }; return '' }
function Show-Place([string]$P){ if(-not $P){ return 'nowhere' }; if($P.StartsWith($all)){ return 'on the shared desktop' }; if($P.StartsWith($own)){ return 'on the own desktop' }; if($P.StartsWith($at)){ return "kept in YUMRAM's folder" }; return 'in the copy' }
function Get-Starts([string]$F){ if(-not (Test-Path -LiteralPath $F)){ return 'no icon' }; $s=$sh.CreateShortcut($F); return ('{0} {1}, that file is there {2}' -f [IO.Path]::GetFileName($s.TargetPath),$s.Arguments,(Test-Path -LiteralPath $s.TargetPath)) }
$places=@($own,$all,$keep)

try{   # a game removed from the list, first without rights, then with them
    foreach($c in @(@('shared-plain','QaIconTwo',$true),@('shared-admin','QaIconThree',$false),@('shared-held','QaIconFive',$true))){
        try{
            $t=New-Prog $c[1]; $i=New-Icon $all $c[1] $t
            Invoke-Step @{What='swap';Dir=$at;Name=$c[1];Target=$t}
            $k=Find-Icon $i.Hash @($keep); if(-not $k){ throw 'the original was not kept after the button, so the next step proves nothing' }; Say ('after the button the icon starts: '+(Get-Starts $i.Path)+'; the original is '+(Show-Place $k))
            if($c[1] -eq 'QaIconTwo'){
                $acl=@((Get-Acl -LiteralPath $exe).Access | Where-Object { $_.AccessControlType -eq 'Allow' -and [string]$_.IdentityReference -match 'Users$|Everyone|Authenticated' -and [string]$_.FileSystemRights -match 'Read|Full|Modify' })
                Result 'OTHERS' ($acl.Count -gt 0) ('the icon on the shared desktop starts a program in one person''s own folder; ordinary accounts may read it: {0}' -f ($acl.Count -gt 0))
            }
            try{ Say ('{0}: YUMRAM''s icon on the shared desktop belongs to {1}' -f $c[0],[string](Get-Acl -LiteralPath $i.Path).Owner) }catch{}
            if($c[0] -eq 'shared-held'){ (Get-Item -LiteralPath $i.Path -Force).IsReadOnly=$true; Say 'shared-held: YUMRAM''s icon is marked read-only now, so Windows refuses to delete it (stand-in for a delete that is refused)' }
            Invoke-Step @{What='remove';Dir=$at;Name=$c[1];Target=$t} -Plain:($c[2])
            $w=Find-Icon $i.Hash $places
            Result ('REMOVE-'+$c[0]) ([bool]$w) ('the original is {0}; the icon on the desktop starts: {1}' -f (Show-Place $w),(Get-Starts $i.Path))
            if($c[0] -eq 'shared-held' -and (Test-Path -LiteralPath $i.Path)){ (Get-Item -LiteralPath $i.Path -Force).IsReadOnly=$false; [IO.File]::Delete($i.Path); Say 'shared-held: the test took its leftover icon away, so the rows after this one are not changed by it' }
        }catch{ Result ('REMOVE-'+$c[0]) $false ('error: '+$_.Exception.Message) }
    }
    try{   # a web link icon and another icon with the same name next to it
        $t=New-Prog 'QaIconOther'; $i=New-Icon $own 'QaIconFour' $t; $u=Join-Path $own 'QaIconFour.url'; [IO.File]::WriteAllText($u,"[InternetShortcut]`r`nURL=steam://rungameid/999999901`r`n"); $uh=(Get-FileHash -LiteralPath $u).Hash
        Invoke-Step @{What='swap';Dir=$at;Name='QaIconFour';Target='steam://rungameid/999999901'}
        $w=Find-Icon $i.Hash $places; Result 'SAME-NAME' ([bool]$w) ('the other icon with the same name is {0}; the web link icon is {1}' -f (Show-Place $w),(Show-Place (Find-Icon $uh $places)))
    }catch{ Result 'SAME-NAME' $false ('error: '+$_.Exception.Message) }

    # ---- uninstalling
    $a=New-Prog 'QaIconOwn'; $io=New-Icon $own 'QaIconOwn' $a; $b=New-Prog 'QaIconShared'; $is=New-Icon $all 'QaIconShared' $b; $c5=New-Prog 'QaIconNew'
    Invoke-Step @{What='swap';Dir=$at;Name='QaIconOwn';Target=$a}; Invoke-Step @{What='swap';Dir=$at;Name='QaIconShared';Target=$b}; Invoke-Step @{What='swap';Dir=$at;Name='QaIconNew';Target=$c5}
    $copy='C:\QaIconsCopy'; Copy-Item -LiteralPath $keep -Destination $copy -Recurse
    $q=[string](Get-ItemProperty -Path $uk).QuietUninstallString; if($q -notmatch '^"([^"]+)"\s*(.*)$'){ throw 'no uninstall entry' }
    Invoke-Step @{What='uninstall';File=$Matches[1];Args=$Matches[2]} -Plain; Start-Sleep 8
    if(Test-Path -LiteralPath $exe){ throw 'YUMRAM is still there after the uninstall' }
    Result 'UNINSTALL-own' ((Find-Icon $io.Hash @($own)) -ne '') ('the original is {0}' -f (Show-Place (Find-Icon $io.Hash $places)))
    Result 'UNINSTALL-shared' ((Find-Icon $is.Hash $places) -ne '') ('the original is {0}; the icon on the desktop starts: {1}' -f (Show-Place (Find-Icon $is.Hash $places)),(Get-Starts $is.Path))
    $dead=@(foreach($d in $own,$all){ foreach($f in [IO.Directory]::GetFiles($d,'*.lnk')){ $s=$sh.CreateShortcut($f); if([IO.Path]::GetFileName($s.TargetPath) -eq 'YUMRAM.exe' -and -not (Test-Path -LiteralPath $s.TargetPath)){ [IO.Path]::GetFileName($f) } } })
    Result 'UNINSTALL-dead' (-not $dead.Count) ('icons left that start a missing YUMRAM.exe: '+$(if($dead.Count){ $dead -join ', ' }else{ 'none' }))
    Result 'COPY-before' ((Find-Icon $io.Hash @($copy)) -ne '' -and (Find-Icon $is.Hash @($copy)) -ne '') 'the copy of "Game shortcuts" made before the uninstall holds both originals'
}catch{ Result 'UNINSTALL' $false ('error: '+$_.Exception.Message) }
Finish
