#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (line 182, D-068): a silent installation that nobody opens (winget) looks for a minute whether YUMRAM.exe is still there.
# On a GitHub Windows machine ONLY: it installs YUMRAM. The test takes the file away itself; it never tries to make Windows
# Security act or to keep it from acting (D-052).
#   L1 left alone: exit code 0, after the minute          L2 taken away after half a minute: exit code 20 at once, with the reason
#   L3 through winget, left alone: installed              L4 through winget, taken away: winget shows the address of our help
param([Parameter(Mandatory=$true)][string]$Repo,[Parameter(Mandatory=$true)][string]$Out)
$ErrorActionPreference='Stop'
if(-not $env:GITHUB_ACTIONS){ throw 'This test runs only on GitHub''s machines.' }
$Repo=(Resolve-Path -LiteralPath $Repo).Path; New-Item -ItemType Directory -Path $Out -Force | Out-Null
$script:LogFile=Join-Path $Out 'setup-look-5293.txt'; $script:Bad=0; $script:None=0
function Say([string]$t){ $l=('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'),$t); Write-Host $l; Add-Content -LiteralPath $script:LogFile -Value $l }
function Result([string]$Id,[bool]$Pass,[string]$Detail){ if(-not $Pass){ $script:Bad++ }; Say ('{0} {1}: {2}' -f $(if($Pass){'PASS'}else{'FAIL'}),$Id,$Detail) }
$rt='not known'; try{ $rt=[string](Get-MpComputerStatus).RealTimeProtectionEnabled }catch{}
Say ('Machine: {0}; Windows Security''s real-time protection on: {1}' -f [Environment]::OSVersion.VersionString,$rt)
$old=$ErrorActionPreference; $ErrorActionPreference='Continue'
$bo=@(powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Repo 'Tools\Build-Release.ps1') -OutDir (Join-Path $Out 'build') 2>&1 | ForEach-Object { [string]$_ }); $code=$LASTEXITCODE; $ErrorActionPreference=$old
if($code){ throw ('Build failed ({0}): {1}' -f $code,(($bo | Select-Object -Last 5) -join ' | ')) }
$ver=([IO.File]::ReadAllText((Join-Path $Repo 'VERSION'))).Trim(); $setup=Join-Path $Out "build\YUMRAM-Setup-$ver.exe"
$exeSha=''
# Runs a program with its output kept. -TakeAway: the file that is removed this many seconds after VERSION (the last one copied) is there.
function Invoke-Kept([string]$File,[string]$With,[string]$Dir,[int]$TakeAwayAfter=0){
    $si=New-Object Diagnostics.ProcessStartInfo $File,$With; $si.UseShellExecute=$false; $si.RedirectStandardOutput=$true; $si.RedirectStandardError=$true; $si.StandardOutputEncoding=[Text.Encoding]::UTF8
    $p=[Diagnostics.Process]::Start($si); $o=$p.StandardOutput.ReadToEndAsync(); $e=$p.StandardError.ReadToEndAsync()
    $all=[Diagnostics.Stopwatch]::StartNew(); $copied=$null; $gone=$null; $own=$false; $exe=Join-Path $Dir 'YUMRAM.exe'; $last=Join-Path $Dir 'VERSION'
    while(-not $p.WaitForExit(200) -and $all.Elapsed.TotalSeconds -lt 420){
        if($null -eq $copied -and (Test-Path -LiteralPath $last)){ $copied=[Diagnostics.Stopwatch]::StartNew(); if($script:exeSha -eq ''){ try{ $script:exeSha=(Get-FileHash -LiteralPath $exe).Hash; Say "SHA-256 of YUMRAM.exe: $script:exeSha" }catch{} } }
        if($null -ne $copied -and $null -eq $gone -and -not (Test-Path -LiteralPath $exe)){ $gone=[Diagnostics.Stopwatch]::StartNew(); Say ('YUMRAM.exe is gone {0:N0} s after it was copied, and the test didn''t do it.' -f $copied.Elapsed.TotalSeconds) }
        if($TakeAwayAfter -gt 0 -and $null -eq $gone -and $null -ne $copied -and $copied.Elapsed.TotalSeconds -ge $TakeAwayAfter){ Remove-Item -LiteralPath $exe -Force; $gone=[Diagnostics.Stopwatch]::StartNew(); $own=$true }
    }
    if(-not $p.HasExited){ Say ('Not finished after 7 minutes. Windows open now: {0}' -f ((@(Get-Process | Where-Object { $_.MainWindowTitle } | ForEach-Object { '{0}: "{1}"' -f $_.ProcessName,$_.MainWindowTitle })) -join '; ')); $p.Kill(); $c='timeout' }else{ $c=[string]$p.ExitCode }
    return [pscustomobject]@{Code=$c;Text=(($o.Result+"`n"+$e.Result) -replace "`r",'');AfterCopy=$(if($copied){[Math]::Round($copied.Elapsed.TotalSeconds)}else{-1});AfterGone=$(if($gone){[Math]::Round($gone.Elapsed.TotalSeconds)}else{-1});TakenByTest=$own;Gone=($null -ne $gone)}
}
$server=$null
try{
    # ---- the setup itself
    $d=Join-Path $Out 'L1'; $r=Invoke-Kept $setup ('/S /NoLaunch /NoRegister /NoShortcuts "/D={0}"' -f $d) $d
    Result 'L1 left alone' ($r.Code -eq '0' -and $r.AfterCopy -ge 58 -and (Test-Path -LiteralPath "$d\YUMRAM.exe")) ('exit code {0}, {1} s after the last file was copied' -f $r.Code,$r.AfterCopy)
    $d=Join-Path $Out 'L2'; $r=Invoke-Kept $setup ('/S /NoLaunch /NoRegister /NoShortcuts "/D={0}"' -f $d) $d 30
    Result 'L2 taken away' ($r.TakenByTest -and $r.Code -eq '20' -and $r.AfterGone -le 5 -and $r.Text -match 'YUMRAM\.exe is no longer' -and $r.Text -match 'Protection history') ('exit code {0}, {1} s after the test took the file away; error output: {2}' -f $r.Code,$r.AfterGone,$r.Text.Trim())

    # ---- through winget, with an entry of our own on this machine (nothing is sent anywhere)
    $wg=@(Get-Command winget.exe -ErrorAction SilentlyContinue)
    if(-not $wg.Count){ $script:None++; Say 'NO RESULT L3 and L4: this machine has no winget.' }
    else{
        Say ('winget {0}' -f (& winget.exe --version)); & winget.exe settings --enable LocalManifestFiles | Out-Null
        $port=8791; $server=[powershell]::Create(); [void]$server.AddScript({ param($File,$Port)
            $l=New-Object Net.HttpListener; $l.Prefixes.Add("http://127.0.0.1:$Port/"); $l.Start(); $b=[IO.File]::ReadAllBytes($File)
            while($true){ $c=$l.GetContext(); try{ $c.Response.ContentType='application/octet-stream'; $c.Response.ContentLength64=$b.Length; if($c.Request.HttpMethod -ne 'HEAD'){ $c.Response.OutputStream.Write($b,0,$b.Length) }; $c.Response.Close() }catch{} } }).AddArgument($setup).AddArgument($port); [void]$server.BeginInvoke()
        $help='https://github.com/bmjsoftware/YumRam#if-yumram-doesnt-open'; $m=Join-Path $Out 'entry'; New-Item -ItemType Directory $m | Out-Null
        $head="PackageIdentifier: BMJSoftware.YUMRAM`nPackageVersion: $ver`n"; $u=New-Object Text.UTF8Encoding $false
        [IO.File]::WriteAllText("$m\BMJSoftware.YUMRAM.yaml",$head+"DefaultLocale: en-US`nManifestType: version`nManifestVersion: 1.10.0`n",$u)
        [IO.File]::WriteAllText("$m\BMJSoftware.YUMRAM.locale.en-US.yaml",$head+"PackageLocale: en-US`nPublisher: BMJ Software`nPackageName: YUMRAM`nLicense: GPL-3.0-or-later`nShortDescription: Test entry`nManifestType: defaultLocale`nManifestVersion: 1.10.0`n",$u)
        [IO.File]::WriteAllText("$m\BMJSoftware.YUMRAM.installer.yaml",$head+@"
InstallerType: exe
Scope: user
InstallerSwitches:
  Silent: /S /NoLaunch
  SilentWithProgress: /S /NoLaunch
  InstallLocation: /D=<INSTALLPATH>
UpgradeBehavior: install
ExpectedReturnCodes:
- InstallerReturnCode: 20
  ReturnResponse: custom
  ReturnResponseUrl: $help
AppsAndFeaturesEntries:
- DisplayName: YUMRAM
  Publisher: YUMRAM contributors
  ProductCode: YUMRAM
Installers:
- Architecture: x64
  InstallerUrl: http://127.0.0.1:$port/YUMRAM-Setup-$ver.exe
  InstallerSha256: $((Get-FileHash -LiteralPath $setup).Hash)
ManifestType: installer
ManifestVersion: 1.10.0
"@,$u)
        # An entry on this machine isn't from winget's own list, so winget marks the file as one from the internet and Windows asks
        # "Do you want to run this file?" in a window nobody sees here. With winget's own list that question doesn't come. This
        # setting for this test alone leaves the question out; Windows Security looks at the file as always.
        $env:SEE_MASK_NOZONECHECKS='1'
        $check=(& winget.exe validate --manifest $m) -join ' / '; Say "winget about the entry: $check"
        foreach($case in 'L3 winget, left alone','L4 winget, taken away'){
            $d=Join-Path $Out $case.Substring(0,2); $take=$(if($case -match '^L4'){30}else{0})
            $r=Invoke-Kept $wg[0].Source ('install --manifest "{0}" --location "{1}" --silent --force --accept-package-agreements --accept-source-agreements --disable-interactivity' -f $m,$d) $d $take
            Say ('What winget prints, word for word:'); foreach($l in @($r.Text -split "`n" | ForEach-Object { ($_ -split "`b")[-1].Trim() } | Where-Object { $_ -match '[A-Za-z]' -and $_ -notmatch '^\s*[\u2580-\u259F]' })){ Say "    $l" }
            if($r.AfterCopy -lt 0){ $script:None++; Say "NO RESULT ${case}: winget didn't get as far as running the setup (code $($r.Code))."; continue }
            if($take){ Result $case ($r.TakenByTest -and $r.Code -ne '0' -and $r.Text.Contains($help)) ('winget''s code {0}; {1} s after the file went; the address is shown: {2}' -f $r.Code,$r.AfterGone,$r.Text.Contains($help)) }
            else{ Result $case ($r.Code -eq '0' -and $r.AfterCopy -ge 58 -and -not $r.Text.Contains($help)) ('winget''s code {0}, {1} s after the last file was copied' -f $r.Code,$r.AfterCopy) }
        }
    }
}finally{ if($server){ try{ [void]$server.BeginStop($null,$null) }catch{} } }
Say ('{0} failed, {1} without a result.' -f $script:Bad,$script:None)
[Environment]::Exit($(if($script:Bad -or $script:None){1}else{0}))   # not "exit": it would wait for the little web server, which waits for the next request
