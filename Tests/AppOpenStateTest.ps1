#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-037): automatic program updates never touch a program that is open. When Windows' list named no folder for a
# program, YUMRAM took it as "not open" and updated it.
# Made-up entries, folders and running programs in a temp folder; nothing is installed, updated or started.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
function Entry($n,$l='',$i='',$u=''){ [pscustomobject]@{DisplayName=$n;InstallLocation=$l;DisplayIcon=$i;UninstallString=$u} }
function Run($n,$p='',$t='',$s=1){ [pscustomobject]@{Name=$n;Path=$p;Title=$t;Session=$s} }
$tmp=Join-Path $env:TEMP ('yum-open-'+[guid]::NewGuid().ToString('N'))
try{
    foreach($x in 'A\a.exe','B\bin\b.exe','B\unins000.exe','C\c.exe','C\Uninstall\uninst.exe','OnlySetup\setup.exe','OnlySetup\unins000.exe','Package Cache\{1}\p.exe','InstallShield Installation Information\{2}\i.exe','Data\readme.txt'){ $q=Join-Path $tmp $x; [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($q)); [IO.File]::WriteAllText($q,'') }
    $e=@((Entry 'App A' "$tmp\A"),(Entry 'App B' '' '' "`"$tmp\B\unins000.exe`" /S"),(Entry 'App C' '' '' "$tmp\C\Uninstall\uninst.exe /x"),(Entry 'App Icon' '' "$tmp\A\a.exe,0"),(Entry 'App None'),(Entry 'App Msi' '' "$env:windir\Installer\x.ico" 'MsiExec.exe /X{1}'),
        (Entry 'App Setup' "$tmp\OnlySetup"),(Entry 'App Cache' '' "$tmp\Package Cache\{1}\p.exe" "`"$tmp\Package Cache\{1}\p.exe`" /uninstall"),(Entry 'App Shield' '' '' "`"$tmp\InstallShield Installation Information\{2}\i.exe`""),(Entry 'App Data' "$tmp\Data"),(Entry 'App Gone' "$tmp\NotThere"),(Entry 'App Win' "$env:windir\System32"))
    $dir=@{}; foreach($x in $e){ $dir[$x.DisplayName]=@(Get-YumAppFolders -Name $x.DisplayName -Entries $e) }
    foreach($x in @('App A','A'),@('App B','B'),@('App C','C'),@('App Icon','A')){ Assert-That ($dir[$x[0]].Count -eq 1 -and $dir[$x[0]][0] -like ('*\{0}\' -f $x[1])) ('{0}: {1}' -f $x[0],($dir[$x[0]] -join ', ')) }
    foreach($x in 'App None','App Msi','App Setup','App Cache','App Shield','App Data','App Gone','App Win'){
        Assert-That (-not $dir[$x].Count) ('{0}: no folder the program runs from: {1}' -f $x,($dir[$x] -join ', '))
        Assert-That ((Get-YumAppOpenState -Name $x -Entries $e -Running @()) -eq 'Unknown') ('{0}: YUMRAM can''t tell' -f $x)
    }
    Assert-That ((Get-YumAppOpenState -Name 'Not in the list' -Entries $e -Running @()) -eq 'Unknown') 'Not in the list: can''t tell.'
    $other=Run 'x' 'C:\Other\x.exe' 'Something else'
    Assert-That ((Get-YumAppOpenState -Name 'App A' -Entries $e -Running @($other)) -eq 'NotOpen') 'Folder known, nothing runs from it: not open.'
    $long=$dir['App A'][0]; Assert-That ((Get-YumAppOpenState -Name 'App A' -Entries $e -Running @($other,(Run 'a' ($long.ToUpperInvariant()+'a.exe')))) -eq 'Open') 'Runs from its folder: open.'
    Assert-That ((Get-YumAppOpenState -Name 'App B' -Entries $e -Running @((Run 'b'))) -eq 'Open') 'With administrator rights (no path), its file is in the folder: open.'
    Assert-That ((Get-YumAppOpenState -Name 'App B' -Entries $e -Running @((Run 'b' '' '' 0),(Run 'zzz'))) -eq 'NotOpen') 'A Windows service without a path, or another program, is not it.'
    Assert-That ((Get-YumAppOpenState -Name 'App A 2.1 (64-bit)' -Entries @((Entry 'App A 2.1 (64-bit)' "$tmp\A")) -Running @((Run 'q' 'D:\Portable\q.exe' 'App A'))) -eq 'Open') 'The same program from another folder: open.'
    Assert-That ((ConvertTo-YumPlainAppName 'Notepad++ (64-bit x64) 8.7.1') -eq 'notepad++' -and (ConvertTo-YumPlainAppName '7-Zip 24.09 (x64)') -eq (ConvertTo-YumPlainAppName '7-Zip') -and (ConvertTo-YumPlainAppName 'Paint') -ne (ConvertTo-YumPlainAppName 'Paint.NET')) 'Names without versions.'
    # The real PC: read only, and always one of the three answers.
    $real=@(Get-YumUninstallEntries); $s=@($real | Select-Object -First 3 | ForEach-Object { Get-YumAppOpenState -Name $_.DisplayName -Entries $real }); Assert-That (-not @($s | Where-Object { $_ -notin 'Open','NotOpen','Unknown' }).Count) 'The real list can be read.'
    $src=[IO.File]::ReadAllText((Join-Path $repo 'Core\DeviceUpdates.ps1')); $auto=$src.Substring($src.IndexOf('function Invoke-YumAutoAppUpdates'))
    Assert-That (([regex]::Matches($auto,"Get-YumAppOpenState -Name \`$a\.Name")).Count -eq 2 -and $auto.LastIndexOf('Get-YumAppOpenState') -lt $auto.IndexOf('Invoke-YumWingetUpgrade -Winget') -and $src -notmatch 'Test-YumAppRunningByName') 'Asked twice, the last time right before the update.'
    # Only downloading, or already installing? winget's own output, English and German.
    $bar=[string][char]0x2588*9; $en="Found App [A.A] Version 2`r`nThis application is licensed to you by its owner.`r`nDownloading https://example.com/app.exe`r`n  $bar  3.00 MB / 20.0 MB"
    Assert-That (Test-YumWingetDownloading $en) 'The bar is moving: still downloading.'
    Assert-That (Test-YumWingetDownloading "Wird heruntergeladen https://example.com/app.exe`r`n") 'German: downloading.'
    foreach($x in '',"Found App [A.A] Version 2`r`n","$en`r`nSuccessfully verified installer hash`r`n","$en`r`nPaketinstallation wird gestartet...`r`n"){ Assert-That (-not (Test-YumWingetDownloading $x)) ('Not (only) downloading: {0}' -f $x) }
    Assert-That ((Read-YumOpenText "$tmp\nothing.txt") -eq '') 'No file: no text.'
    # A stand-in for winget that "downloads" for 20 seconds: opened meanwhile = stopped, only for automatic updates.
    $fake=Join-Path $tmp 'winget.cmd'; [IO.File]::WriteAllText($fake,"@echo Downloading https://example.com/app.exe`r`n@ping -n 20 127.0.0.1 >nul`r`n@echo done`r`n")
    $real=${function:Get-YumAppOpenState}; $script:Is='Open'; function Get-YumAppOpenState { param($Name) $script:Is }
    $w=[Diagnostics.Stopwatch]::StartNew(); $r=Invoke-YumWingetUpgrade -Winget $fake -Id 'T.T' -Name 'App A' -Unattended
    Assert-That ($r.Hex -eq 'OPENED' -and -not $r.Ok -and $w.Elapsed.TotalSeconds -lt 12 -and $r.Text -match 'nothing was changed') ('Opened during the download: stopped after {0:N0} s.' -f $w.Elapsed.TotalSeconds)
    [IO.File]::WriteAllText($fake,"@echo Downloading https://example.com/app.exe`r`n@echo Starting package install...`r`n@ping -n 6 127.0.0.1 >nul`r`n")
    $r=Invoke-YumWingetUpgrade -Winget $fake -Id 'T.T' -Name 'App A' -Unattended; Assert-That ($r.Hex -ne 'OPENED') 'The installer has begun: never cut off.'
    ${function:Get-YumAppOpenState}=$real
    # What the page says.
    $run=[pscustomobject]@{LastRun='2026-12-22T10:00:00.0000000Z';Open=@('A');CantTell=@('B','C');New=@('D');Failed=@('Gone')}
    $n=Get-YumAutoUpdateNote -Run $run -Offered 'A','B','C','D'; Assert-That ($n -match 'A was open, so it was left alone\.' -and $n -match 'whether B, C are open\. Close them' -and $n -match 'D: update once yourself' -and $n -notmatch 'Gone') $n
    Assert-That ((Get-YumAutoUpdateNote -Run $run -Offered @()) -eq '' -and (Get-YumAutoUpdateNote -Run $null -Offered 'A') -eq '' -and (Get-YumAutoUpdateNote -Run ([pscustomobject]@{LastRun='x'}) -Offered 'A') -eq '') 'Nothing waiting, never run, or an older file: silent.'
    . (Join-Path $repo 'UI\UpdatesPage.ps1'); function Read-YumAppUpdateJson { param($Name,$Default) $run }; $st=@{Apps=@([pscustomobject]@{Name='A';Action='update'});Ui=@{AutoNote=[pscustomobject]@{Text='';Visibility=''}}}
    $script:Yum.Config['AppAutoUpdate']=$true; Update-YumAutoUpdateNote -State $st; Assert-That ($st.Ui.AutoNote.Visibility -eq 'Visible' -and $st.Ui.AutoNote.Text -match 'A was open') 'Shown on the page.'
    $script:Yum.Config['AppAutoUpdate']=$false; Update-YumAutoUpdateNote -State $st; Assert-That ($st.Ui.AutoNote.Visibility -eq 'Collapsed') 'Automatic updates off: hidden.'
}finally{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'AppOpenStateTest passed: only a program that is surely closed is updated by itself.'
