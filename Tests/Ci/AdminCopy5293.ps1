#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# D-041 (CEO, 5.29.3), "Start without asking": "It runs an admin-only copy of its program files (Program Files\BMJ Software)
# that programs running as you cannot change; settings stay in your YUMRAM folder."
# GITHUB'S MACHINES ONLY. YUMRAM's own code makes the copy, from a YUMRAM folder with settings in it. Then a program of a
# normal account tries to change it in every way below. The control: the same tries on a folder that account may change.
# Tests\NoPromptSafetyTest.ps1 -Elevated does more, but needs a real sign-in with Windows' question, so no GitHub run has it.
param([string]$Repo='',[Parameter(Mandatory=$true)][string]$Out)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only: this test makes an account and writes to Program Files.' }
[void][IO.Directory]::CreateDirectory($Out); $lines=New-Object Collections.Generic.List[string]; $fails=0
function Say([string]$T){ $x=('{0:HH:mm:ss} {1}' -f (Get-Date),$T); $lines.Add($x); Write-Host $x }
function Check([bool]$Ok,[string]$What,[string]$Detail=''){ if(-not $Ok){ $script:fails++ }; Say ('{0} {1}{2}' -f $(if($Ok){'PASS'}else{'FAIL'}),$What,$(if($Detail){' | '+$Detail}else{''})) }
function Get-Sums([string]$Dir){ $s=[Security.Cryptography.SHA256]::Create(); try{ @([IO.Directory]::GetFiles($Dir,'*','AllDirectories') | Sort-Object | ForEach-Object { $_+' '+[BitConverter]::ToString($s.ComputeHash([IO.File]::ReadAllBytes($_))) }) -join "`n" }finally{ $s.Dispose() } }
$name='yumcopy'+(Get-Random -Minimum 1000 -Maximum 9999); $share=Join-Path $env:SystemDrive ('yumcopy-'+[guid]::NewGuid().ToString('N').Substring(0,8)); $made=$false
try{
    Say ('Machine: {0}' -f (Get-CimInstance Win32_OperatingSystem).Caption)
    $Repo=(Resolve-Path -LiteralPath $Repo).Path; . (Join-Path $Repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
    # ---- the user's YUMRAM folder: this version's program files, and settings, a log and a key that must not go along
    $user=Join-Path $share 'YUMRAM'; [void][IO.Directory]::CreateDirectory($user); Copy-YumProgramTree -From $Repo -To $user
    foreach($f in 'config.json','YUMRAM.log','warp-device.dat'){ [IO.File]::WriteAllText((Join-Path $user $f),'only for the user''s folder') }
    $prot=Install-YumProtectedCopy -Source $user -InstallRoot $user
    $pf=[Environment]::GetFolderPath('ProgramFiles'); Check ($prot.StartsWith((Join-Path $pf 'BMJ Software')+'\',[StringComparison]::OrdinalIgnoreCase) -and [IO.File]::Exists((Join-Path $prot 'App\YUMRAM.ps1'))) 'the copy is in Program Files\BMJ Software'
    $left=@('config.json','YUMRAM.log','warp-device.dat' | Where-Object { [IO.Directory]::GetFiles($prot,$_,'AllDirectories').Count }); Check ($left.Count -eq 0) 'settings stay in your YUMRAM folder' ($left -join ', ')
    Check (-not (Test-YumAdminOnlyFolder -Path $prot)) 'YUMRAM''s own look at its rights agrees'

    # ---- a made-up normal account; its password is made here, used once and never written down
    $rng=New-Object Security.Cryptography.RNGCryptoServiceProvider; $b=New-Object byte[] 24; $rng.GetBytes($b); $rng.Dispose(); $sec=New-Object Security.SecureString
    foreach($x in $b){ $sec.AppendChar([char](35+($x % 90))) }; foreach($c in [char[]]'Aa1!'){ $sec.AppendChar($c) }; $sec.MakeReadOnly(); $b=$null
    New-LocalUser -Name $name -Password $sec -PasswordNeverExpires -AccountNeverExpires -UserMayNotChangePassword | Out-Null; $made=$true
    try{ Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $name -ErrorAction Stop }catch{}   # Users (normally automatic)
    $free=Join-Path $share 'control'; Copy-Item -LiteralPath $prot -Destination $free -Recurse
    $null=icacls.exe $share /grant ('{0}:(OI)(CI)F' -f $name) /T; if($LASTEXITCODE){ throw 'the folder for the normal account could not be made' }
    $try=Join-Path $share 'try.ps1'
    [IO.File]::WriteAllText($try,@'
param([string]$Dir,[string]$To)
$r=New-Object Collections.Generic.List[string]
function Try-It([string]$What,[scriptblock]$Do){ $e=''; try{ & $Do }catch{ $x=$_.Exception; while($x.InnerException){ $x=$x.InnerException }; $e=$x.GetType().Name }; $r.Add($What+'='+$(if($e){'refused ('+$e+')'}else{'CHANGED'})) }
$main=Join-Path $Dir 'App\YUMRAM.ps1'
Try-It 'read a program file' { if([IO.File]::ReadAllText($main).Length -lt 100){ throw 'empty' } }
Try-It 'write into a program file' { [IO.File]::AppendAllText($main,'#x') }
Try-It 'write into the start file' { [IO.File]::AppendAllText((Join-Path $Dir 'start.cmd'),'rem x') }
Try-It 'add a file' { [IO.File]::WriteAllText((Join-Path $Dir 'Core\Added.ps1'),'x') }
Try-It 'add a file to its temporary folder' { [IO.File]::WriteAllText((Join-Path $Dir 'Runtime\Temp\added.ps1'),'x') }
Try-It 'delete a file' { [IO.File]::Delete((Join-Path $Dir 'Core\Logging.ps1')) }
Try-It 'rename a file' { [IO.File]::Move((Join-Path $Dir 'Core\Config.ps1'),(Join-Path $Dir 'Core\Config2.ps1')) }
Try-It 'change the rights of a file' { $a=[IO.File]::GetAccessControl($main); $a.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule([Security.Principal.WindowsIdentity]::GetCurrent().User,'FullControl','Allow'))); [IO.File]::SetAccessControl($main,$a) }
Try-It 'take a file over' { $a=New-Object Security.AccessControl.FileSecurity; $a.SetOwner([Security.Principal.WindowsIdentity]::GetCurrent().User); [IO.File]::SetAccessControl($main,$a) }
Try-It 'move the folder' { [IO.Directory]::Move($Dir,$Dir+'-moved') }
$r.Add('administrator='+(New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))
[IO.File]::WriteAllLines($To,$r)
'@,(New-Object Text.UTF8Encoding $true))
    $run={ param([string]$Dir,[string]$Leaf)
        $to=Join-Path $share $Leaf; $p=Start-Process powershell.exe -Credential (New-Object Management.Automation.PSCredential(".\$name",$sec)) -LoadUserProfile -WorkingDirectory $share -PassThru -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$try`"",'-Dir',"`"$Dir`"",'-To',"`"$to`""
        $null=$p.Handle; if(-not $p.WaitForExit(180000)){ try{ $p.Kill() }catch{}; throw 'the normal account''s program did not end' }; if(-not [IO.File]::Exists($to)){ throw 'the normal account''s program gave no answer' }
        $l=@([IO.File]::ReadAllLines($to)); foreach($x in $l){ Say ('  {0}: {1}' -f $Leaf,$x) }; return ,$l }
    $before=Get-Sums $prot
    $l=& $run $prot 'admin-only-copy.txt'
    Check ($l -contains 'administrator=False') 'the program that tries has normal rights'
    Check ($l -contains 'read a program file=CHANGED') 'it can read the copy (so the refusals below are about changing)'
    $got=@($l | Where-Object { $_ -match '=CHANGED$' -and $_ -notmatch '^read ' }); $no=@($l | Where-Object { $_ -match '=refused \(UnauthorizedAccessException\)$|^(take a file over|move the folder|delete a file|rename a file)=refused' })
    Check ($got.Count -eq 0 -and $no.Count -eq 9) 'A program running as you cannot change the admin-only copy.' ('{0} of 9 tries refused {1}' -f $no.Count,($got -join '; '))
    Check ((Get-Sums $prot) -ceq $before) 'every file of the copy is as it was'
    $l=& $run $free 'control.txt'; $got=@($l | Where-Object { $_ -match '=CHANGED$' -and $_ -notmatch '^read ' }); Check ($got.Count -eq 9) 'control: in a folder of its own the same nine tries all work' ('{0} of 9' -f $got.Count)
}catch{ Check $false 'the test ran to its end' $_.Exception.Message }
finally{
    if($made){ Remove-LocalUser -Name $name -ErrorAction SilentlyContinue }; [IO.File]::WriteAllLines((Join-Path $Out 'result.txt'),$lines)
}
if($fails){ Write-Host "AdminCopy5293: $fails check(s) failed."; exit 1 }
'AdminCopy5293 passed.'
