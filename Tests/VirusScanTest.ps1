#requires -Version 5.1
# 5.19.0 virus scans (5.27.8: YUMRAM's own engine only): scan targets, a real scan with a harmless test fingerprint,
# the Downloads watcher, quarantine move / put back / delete - all inside a throw-away settings folder.
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
# 5.28.9: the source checks below look at code and its strings only, never at comments (an earlier build failed on a
# comment). PowerShell comments - whole-line #, end-of-line # and <# #> blocks - are dropped by the PowerShell tokenizer,
# so a # inside a string stays; C# // comments (a // at a line start or after a space, so the // of https:// stays) and
# XAML <!-- --> comments are dropped too.
function Get-CodeText([string]$Text,[switch]$Xaml){
    if($Xaml){ return [regex]::Replace($Text,'<!--[\s\S]*?-->','') }
    $tokens=$null; $errs=$null
    [void][Management.Automation.Language.Parser]::ParseInput($Text,[ref]$tokens,[ref]$errs)
    $sb=New-Object Text.StringBuilder; $at=0
    foreach($t in $tokens){ if($t.Kind -eq [Management.Automation.Language.TokenKind]::Comment){ [void]$sb.Append($Text,$at,$t.Extent.StartOffset-$at); $at=$t.Extent.EndOffset } }
    [void]$sb.Append($Text,$at,$Text.Length-$at)
    return [regex]::Replace($sb.ToString(),'(?m)(?:^|(?<=[ \t]))//[^\r\n]*','')
}
function Get-CodeFile([string]$Rel){ $x=[IO.File]::ReadAllText((Join-Path $repoRoot $Rel)); if($Rel -like '*.xaml'){ return Get-CodeText $x -Xaml }; return Get-CodeText $x }
$probe=Get-CodeText ("# freshclam.exe`r`n<# clamscan.exe`r`n #>`r`n`$u='https://database.clamav.net/x' # Cisco-Talos/clamav`r`n`$h='a#b'; `$s=`"scan it with ClamAV`"`r`n    // run clamscan.exe`r`n`$c=@'`r`n    int x = 1; // freshclam.exe`r`n'@`r`n")
Assert-That ($probe -notmatch 'freshclam|clamscan|Cisco-Talos' -and $probe -match 'https://database\.clamav\.net/x' -and $probe -match "'a#b'" -and $probe -match 'scan it with ClamAV') ('The source checks drop comments and keep strings: '+$probe)
Assert-That ((Get-CodeText "<Grid><!-- x:Name=`"ClamInstall`" --><Button x:Name=`"ClamQuick`"/></Grid>" -Xaml) -eq '<Grid><Button x:Name="ClamQuick"/></Grid>') 'XAML comments are dropped too.'
# 5.28.1: the long form of the temp folder - on GitHub TEMP is the 8.3 short form (RUNNER~1) and the watcher reports long paths.
$tmp=Join-Path ([IO.Path]::Combine($env:LOCALAPPDATA,'Temp')) ('yum-clam-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
$script:Yum.ConfigDirectory=$tmp; $script:Yum.ConfigFile=(Join-Path $tmp 'config.json')
$note=''
try{
    $p=Get-YumClamAvPaths
    Assert-That ([IO.Directory]::Exists($p.Quarantine) -and -not [IO.File]::Exists((Join-Path $p.Base 'freshclam.conf'))) 'Quarantine folder ready; no ClamAV settings written (5.27.8).'

    # 2. Scan targets.
    $q=@(Get-YumClamScanTargets -Kind Quick)
    Assert-That (@($q | Where-Object { $_ -like '*Downloads' }).Count -ge 1 -or -not [IO.Directory]::Exists((Join-Path $env:USERPROFILE 'Downloads'))) 'Quick scan covers Downloads.'
    $f=@(Get-YumClamScanTargets -Kind Folder -Folder $tmp); Assert-That ($f.Count -eq 1 -and $f[0] -eq $tmp) 'Folder scan scans the folder.'
    Assert-That (@(Get-YumClamScanTargets -Kind Full).Count -ge 1) 'Full scan covers the fixed drives.'
    # 5.27.8 fix: the list reaches the scanner as separate paths (it was one nested array, joined into one bogus path).
    Assert-That (@($q | Where-Object { $_ -isnot [string] }).Count -eq 0 -and @($q | Where-Object { -not ([IO.Directory]::Exists($_) -or [IO.File]::Exists($_)) }).Count -eq 0) ('Quick targets are separate, existing paths ({0}).' -f $q.Count)
    function Test-Bind { param([string[]]$Targets) return $Targets.Count }
    Assert-That ((Test-Bind -Targets $q) -eq $q.Count -and $q.Count -ge 2) 'Quick targets bind to the scanner one path each.'
    # Persistence places in a Quick scan: the file a command line runs.
    $cmd=@{'"C:\Program Files\A B\app.exe" --min'='C:\Program Files\A B\app.exe';'C:\Program Files\A B\app.exe --min'='C:\Program Files\A B\app.exe';'wscript.exe "C:\Users\u\x.vbs"'='C:\Users\u\x.vbs';'rundll32.exe C:\Users\u\a.dll,Start'='C:\Users\u\a.dll';'powershell.exe -w hidden -File C:\Users\u\s.ps1'='C:\Users\u\s.ps1';'\??\C:\x\svc.exe'='C:\x\svc.exe'}
    foreach($k in $cmd.Keys){ Assert-That ([string](Get-YumCommandFile $k) -eq $cmd[$k]) ("Command file of {0}: {1}" -f $k,(Get-YumCommandFile $k)) }
    $ar=@(Get-YumAutorunFiles); Assert-That (@($ar | Where-Object { $_ -like ($env:windir+'\*') }).Count -eq 0) ('Autorun files skip Windows'' own folder ({0} files).' -f $ar.Count)

    # 2b. 5.27.8: the malicious-extension list from the threat-db release - installed only when its SHA-256 matches and it
    # holds only extension IDs (a local file stands in for the download).
    $src=Join-Path $tmp 'ext-src.txt'; [IO.File]::WriteAllText($src,("# list`n"+((1..150 | ForEach-Object { ('{0}' -f ([string][char](97+($_ % 16)))*32) }) -join "`n")+"`n"))
    $srcSha=(Get-FileHash $src -Algorithm SHA256).Hash.ToLowerInvariant()
    $rel=[pscustomobject]@{assets=@([pscustomobject]@{name='yumram-extensions.txt';size=(Get-Item $src).Length;digest=('sha256:'+$srcSha);browser_download_url=([Uri]$src).AbsoluteUri})}
    Assert-That (Update-YumBadExtensionList -Release $rel) 'Extension list installed.'
    Assert-That ((Get-YumBadExtensionListPath) -like (Join-Path $tmp '*') -and -not (Update-YumBadExtensionList -Release $rel)) 'Installed in the threat-db folder; not downloaded again while unchanged.'
    $rel.assets[0].digest=('sha256:'+('0'*64)); Set-YumClamAvState -Values @{ExtListSha=''}
    $threw=$false; try{ [void](Update-YumBadExtensionList -Release $rel) }catch{ $threw=$true }; Assert-That $threw 'A list that does not match its SHA-256 is refused.'

    # 3. Real scan with a harmless test fingerprint (SHA-256 of a random file) - no real malware involved.
    $box=Join-Path $tmp 'scanme'; New-Item -ItemType Directory $box | Out-Null
    $bad=Join-Path $box 'test-detect.bin'; $bytes=New-Object byte[] 4096; (New-Object Random 42).NextBytes($bytes); [IO.File]::WriteAllBytes($bad,$bytes)
    [IO.File]::WriteAllText((Join-Path $box 'fine.txt'),'nothing here')
    $sha=(Get-FileHash -LiteralPath $bad -Algorithm SHA256).Hash.ToLowerInvariant(); [IO.File]::WriteAllText((Join-Path (Get-YumThreatDbFolder) 'yumram_test.hsb'),('{0}:*:YUMRAM.Test.Signature:73' -f $sha))
    $sh=[hashtable]::Synchronized(@{Files=0;Current='';Phase='';Cancel=$false;Kind='Folder';Found=[System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))})
    $sw=[Diagnostics.Stopwatch]::StartNew(); $r=Invoke-YumOwnScan -Targets @($box) -Shared $sh
    Assert-That ($r.Success -and $r.Files -ge 2) ("Scan ran: {0} files, {1}" -f $r.Files,$r.Message)
    Assert-That (@($r.Found).Count -eq 1 -and $r.Found[0].Threat -match 'YUMRAM\.Test\.Signature' -and $r.Found[0].Path -eq $bad) ("Test fingerprint found: {0}" -f (($r.Found | ForEach-Object { $_.Path+' '+$_.Threat }) -join '; '))
    $note=('own scan: {0} files, 1 found in {1} ms' -f $r.Files,$sw.ElapsedMilliseconds)
    # 3b. 5.19.2 / 5.27.8: background jobs - a new file in the watched folder is scanned by YUMRAM's own engine once it stops changing (a test fingerprint in the throw-away threat-db folder).
    $watch=Join-Path $tmp 'watched'; New-Item -ItemType Directory $watch | Out-Null
    $script:Yum['ClamWatchFolder']=$watch; $script:Yum.Config['ClamWatchDownloads']=$true; $script:Yum.Config['GuardFiles']=$false; $script:Yum.Config['ClamAutoUpdate']=$false; $script:Yum['ClamBg']=$null; $script:Yum['ClamWatchFound']=@()
    $script:Yum.Pages=@{}
    $old=Join-Path $watch 'already-here.bin'; [IO.File]::WriteAllBytes($old,$bytes)   # was there before: not scanned
    $script:Yum['LastClamBg']=[datetime]::MinValue; Invoke-YumClamBackground
    $firstOp=$(if($null -eq $script:Yum.ClamBg.Ps){'none'}else{[string]$script:Yum.ClamBg.Op})   # what the first look started, if anything
    # One thing per look: a look that started a job of its own (after the scan above: the once-per-version check of the last scan's
    # finds) is followed by looks that only wait for it, and the one that collects it does nothing else. The app's timer goes on
    # looking every 10 seconds; the same here, so that the new file below meets a look that is free.
    $looks=0; while($null -ne $script:Yum.ClamBg.Ps -and $looks -lt 300){ Start-Sleep -Milliseconds 200; $script:Yum['LastClamBg']=[datetime]::MinValue; Invoke-YumClamBackground; $looks++ }
    Assert-That ($null -eq $script:Yum.ClamBg.Ps) ('The job the first look started ({0}) is collected within a minute.' -f $firstOp)
    if($firstOp -eq 'recheck'){ Assert-That ([string]$script:Yum.Config['OwnScanRecheckedVersion'] -eq [string]$script:Yum.Config['Version']) 'The last scan''s finds are checked again once per version, and that is noted.' }
    $script:Yum.ClamBg.Since=(Get-Date).AddSeconds(-1); (Get-Item $old).LastWriteTime=(Get-Date).AddMinutes(-5)
    Start-Sleep -Milliseconds 1200
    $newbad=Join-Path $watch 'new-download.bin'; [IO.File]::WriteAllBytes($newbad,$bytes)
    $script:Yum['LastClamBg']=[datetime]::MinValue; Invoke-YumClamBackground
    Assert-That ($script:Yum.ClamBg.Pending.Count -eq 1 -and $null -eq $script:Yum.ClamBg.Ps) ('A new file waits until it stops changing. Waiting: {0}; job running: {1}. quiet={2} first={3} watch={4} rt={5} dir={6} newer={7} seen={8}' -f $script:Yum.ClamBg.Pending.Count,$(if($null -eq $script:Yum.ClamBg.Ps){'none'}else{[string]$script:Yum.ClamBg.Op}),$(try{[bool](Test-YumGameQuiet)}catch{'error: '+$_.Exception.Message}),$firstOp,($script:Yum.Config['ClamWatchDownloads'] -eq $true),($script:Yum.Config['GuardEnabled'] -ne $false -and $script:Yum.Config['GuardFiles'] -ne $false),[IO.Directory]::Exists($watch),@(Get-ChildItem -LiteralPath $watch -File | Where-Object { $_.LastWriteTime -ge $script:Yum.ClamBg.Since }).Count,$script:Yum.ClamBg.Seen.Count)
    foreach($k in @($script:Yum.ClamBg.Pending.Keys)){ $script:Yum.ClamBg.Pending[$k].At=(Get-Date).AddSeconds(-10) }
    $script:Yum['LastClamBg']=[datetime]::MinValue; Invoke-YumClamBackground
    # 5.27.9: another antivirus (GitHub's runner has Defender) can touch a brand-new file, which changes its time stamp -
    # YUMRAM then rightly waits for it to settle again. Allow one more settled round before judging.
    if($null -eq $script:Yum.ClamBg.Ps){ foreach($k in @($script:Yum.ClamBg.Pending.Keys)){ $script:Yum.ClamBg.Pending[$k].At=(Get-Date).AddSeconds(-10) }; $script:Yum['LastClamBg']=[datetime]::MinValue; Invoke-YumClamBackground }
    if($null -eq $script:Yum.ClamBg.Ps){ foreach($k in @($script:Yum.ClamBg.Pending.Keys)){ $script:Yum.ClamBg.Pending[$k].At=(Get-Date).AddSeconds(-10) }; $script:Yum['LastClamBg']=[datetime]::MinValue; Invoke-YumClamBackground }
    $diag=('job={0}; files={1}; pending={2}; seen={3}; in folder={4}; game quiet={5}' -f ($null -ne $script:Yum.ClamBg.Ps),(@($script:Yum.ClamBg.Files) -join ','),(@($script:Yum.ClamBg.Pending.Keys) -join ','),(@($script:Yum.ClamBg.Seen.Keys) -join ','),(@(Get-ChildItem -LiteralPath $watch -Name) -join ','),(Test-YumGameQuiet))
    # 5.28.0: compare names - on GitHub TEMP is the short 8.3 form (RUNNER~1) while the watcher reports the long folder name.
    Assert-That ($null -ne $script:Yum.ClamBg.Ps -and @($script:Yum.ClamBg.Files).Count -eq 1 -and [IO.Path]::GetFileName([string]$script:Yum.ClamBg.Files[0]) -eq 'new-download.bin') ('Finished download handed to the scanner (only the new one). ' + $diag)
    $dl=(Get-Date).AddSeconds(60); while(-not $script:Yum.ClamBg.Handle.IsCompleted -and (Get-Date) -lt $dl){ Start-Sleep -Milliseconds 200 }
    $script:Yum['LastClamBg']=[datetime]::MinValue; Invoke-YumClamBackground
    Assert-That (@($script:Yum.ClamWatchFound).Count -eq 1 -and $script:Yum.ClamWatchFound[0].Path -eq $newbad) ('New download with a virus is reported: {0}' -f (@($script:Yum.ClamWatchFound) | ForEach-Object { $_.Path }))
    $script:Yum['LastClamBg']=[datetime]::MinValue; Invoke-YumClamBackground
    Assert-That ($null -eq $script:Yum.ClamBg.Ps) 'A checked file is not scanned again.'
    Remove-Item -LiteralPath $old,$newbad -Force

    # 4. Quarantine: move, list, put back, move again, delete.
    $m=Move-YumToQuarantine -Path $bad -Threat 'YUMRAM.Test.Signature'
    Assert-That ($m.Success -and -not [IO.File]::Exists($bad)) ('Moved to quarantine: {0}' -f $m.Message)
    $items=@(Get-YumQuarantine); Assert-That ($items.Count -eq 1 -and $items[0].Original -eq $bad -and $items[0].Threat -eq 'YUMRAM.Test.Signature') 'Quarantine lists it.'
    Assert-That (-not [IO.File]::Exists((Join-Path $p.Quarantine ($items[0].Id+'.bin')))) 'Kept under a name that cannot run.'
    $b=Restore-YumFromQuarantine -Id $items[0].Id
    Assert-That ($b.Success -and [IO.File]::Exists($bad) -and @(Get-YumQuarantine).Count -eq 0) 'Put back where it was.'
    Assert-That ((Get-FileHash $bad -Algorithm MD5).Hash -eq ((Get-FileHash -InputStream ([IO.MemoryStream]::new($bytes)) -Algorithm MD5).Hash)) 'Put back unchanged.'
    $m2=Move-YumToQuarantine -Path $bad -Threat 'x'; $id=@(Get-YumQuarantine)[0].Id
    $d=Remove-YumQuarantineItem -Id $id
    Assert-That ($d.Success -and @(Get-YumQuarantine).Count -eq 0 -and -not [IO.File]::Exists((Join-Path $p.Quarantine ($id+'.quarantine')))) 'Deleted for good.'

    # 5. Wiring (code and strings only, comments left out - see Get-CodeText).
    $boot=Get-CodeFile 'App\Bootstrap.ps1'
    Assert-That ($boot -match 'Core\\ClamAv\.ps1') 'Scan support module loads.'
    $cv=Get-CodeFile 'Core\ClamAv.ps1'; Assert-That ($cv -notmatch 'Cisco-Talos/clamav|database\.clamav\.net|freshclam\.exe|clamscan\.exe') 'YUMRAM no longer downloads or runs ClamAV.'
    $sx=Get-CodeFile 'UI\Xaml\Security.xaml'
    foreach($n in 'ClamQuick','ClamFull','ClamFolder','ClamUpdate','ClamStop','ClamBar','SumClam','Act2'){ Assert-That ($sx -match ('x:Name="{0}"' -f $n)) "Security page has $n" }
    Assert-That ($sx -notmatch 'ClamInstall|ClamYumDb|ClamOwnEngine') 'No ClamAV install or engine switch on the Security page (5.27.8).'
    # 5.27.9 (user: "remove clam av from program completely"): nothing tells you ClamAV checks or scans anything, and the old
    # copy an earlier YUMRAM installed is removed by itself a minute after start (the quarantine is kept).
    $said=@(foreach($f in 'UI\SecurityPage.ps1','Core\HealthCheck.ps1','Core\Security.ps1'){ [regex]::Matches((Get-CodeFile $f),"(?i)(checked by|scan (it |the file )?with|run a|will run a)[^']{0,30}ClamAV|ClamAV will") | ForEach-Object { $f+': '+$_.Value } })
    Assert-That ($said.Count -eq 0) ('No message says ClamAV scans: ' + ($said -join '; '))
    New-Item -ItemType Directory (Join-Path $p.Base 'engine') -Force | Out-Null; [IO.File]::WriteAllText((Join-Path $p.Base 'engine\clamscan.exe'),'old')
    [IO.File]::WriteAllText((Join-Path $p.Quarantine 'kept.bin'),'q')
    $script:Yum['OldClamAvDone']=$false; $script:Yum['OldClamAvStart']=$null
    Invoke-YumOldClamAvCleanup; Assert-That ([IO.Directory]::Exists((Join-Path $p.Base 'engine'))) 'Not removed in the first minute.'
    $script:Yum['OldClamAvStart']=(Get-Date).AddMinutes(-2); Invoke-YumOldClamAvCleanup
    Assert-That (-not [IO.Directory]::Exists((Join-Path $p.Base 'engine')) -and [IO.File]::Exists((Join-Path $p.Quarantine 'kept.bin'))) 'The old ClamAV is removed by itself; the quarantine is kept.'
}finally{
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host ("VirusScanTest passed ({0})." -f $note)
