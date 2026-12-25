#requires -Version 5.1
# 5.28.4 (GitHub #11): the real-time file check - new files in the watched folders are scanned once they stop changing;
# an exact known-malware fingerprint goes to quarantine by itself, anything else becomes a Guard alert. A harmless test
# fingerprint (SHA-256 of random bytes) stands in for malware; everything happens in throw-away folders.
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
$base=[IO.Path]::Combine($env:LOCALAPPDATA,'Temp')   # long form (GitHub's TEMP is the 8.3 short form)
$tmp=$null; $watch=$null
function Wait-Until([scriptblock]$Done,[int]$Seconds=90){
    $end=(Get-Date).AddSeconds($Seconds)
    while((Get-Date) -lt $end){ $script:Yum.LastGuardTick=[datetime]::MinValue; Invoke-YumFileGuardTick; if(& $Done){ return $true }; Start-Sleep -Milliseconds 400 }
    return $false
}
try{
    $tmp=Join-Path $base ('yum-fg-cfg-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
    $watch=Join-Path $base ('yum-fg-watch-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $watch | Out-Null
    $script:Yum.ConfigDirectory=$tmp; $script:Yum.ConfigFile=(Join-Path $tmp 'config.json')
    # 1. Which files are worth a look.
    $exe=Join-Path $watch 'setup.exe'; [IO.File]::WriteAllBytes($exe,[byte[]](1..64))
    $txt=Join-Path $watch 'notes.txt'; [IO.File]::WriteAllText($txt,'hi')
    $empty=Join-Path $watch 'empty.ps1'; [IO.File]::WriteAllBytes($empty,[byte[]]@())
    Assert-That ((Test-YumFileGuardCandidate -Path $exe) -eq '') 'A new program is checked.'
    Assert-That ((Test-YumFileGuardCandidate -Path $txt) -ne '') 'A text file is not.'
    Assert-That ((Test-YumFileGuardCandidate -Path $empty) -eq 'empty') 'An empty file is not.'
    Assert-That ((Test-YumFileGuardCandidate -Path (Join-Path $watch 'gone.exe')) -eq 'gone') 'A file that is gone is not.'
    Assert-That ((Test-YumFileGuardCandidate -Path $exe -Exclude @($watch)) -ne '') 'YUMRAM''s own folders are not.'
    foreach($e in '.exe','.msi','.ps1','.js','.lnk','.iso','.zip','.docm','.hta'){ Assert-That ($script:YumFileGuardExtensions -contains $e) ('{0} is a watched kind.' -f $e) }
    Remove-Item -LiteralPath $exe,$txt,$empty -Force
    $f=@(Get-YumFileGuardFolders)
    Assert-That (@($f | Where-Object { $_.Path -eq [Environment]::GetFolderPath('Startup') -and -not $_.Sub }).Count -eq 1) 'The Startup folder is watched.'
    Assert-That (@($f | Where-Object { $_.Path -eq [IO.Path]::GetTempPath().TrimEnd('\') -and $_.Sub }).Count -eq 1) 'The temporary folder is watched, with its subfolders.'
    Assert-That (@($f | Where-Object { $_.Path -eq [Environment]::GetFolderPath('Desktop') -and -not $_.Sub }).Count -eq 1 -and @($f | Where-Object { $_.Path -like '*Downloads*' }).Count -ge 1) 'Desktop and Downloads are watched.'

    # 2. A real run: watcher, scanner thread, quarantine. Only the test folder is watched; no game.
    function Get-YumFileGuardFolders { @([pscustomobject]@{Path=$watch;Sub=$true}) }
    function Test-YumGameQuiet { $false }
    $script:Yum.Config['GuardEnabled']=$true; $script:Yum.Config['GuardFiles']=$true; $script:Yum.Config['GuardAutoQuarantine']=$true
    $script:Yum.GuardAlerts.Clear(); $script:Yum.GuardNotices.Clear(); $script:Yum['FileGuard']=$null
    Invoke-YumFileGuardTick
    $fg=$script:Yum['FileGuard']
    Assert-That ($null -ne $fg.Watch -and @($fg.Watch.Folders).Count -eq 1) 'The watcher started on the folder.'
    $bytes=New-Object byte[] 8192; (New-Object Random 11).NextBytes($bytes)
    $sha=[BitConverter]::ToString((New-Object Security.Cryptography.SHA256Managed).ComputeHash($bytes)).Replace('-','').ToLowerInvariant()
    [IO.File]::WriteAllText((Join-Path (Get-YumThreatDbFolder) 'yumram_test.hsb'),('{0}:*:YUMRAM.Test.Signature:73' -f $sha))
    New-Item -ItemType Directory (Join-Path $watch 'sub') | Out-Null
    $bad=Join-Path $watch 'sub\free-game.exe'; [IO.File]::WriteAllBytes($bad,$bytes)
    $ok=Join-Path $watch 'tool.exe'; $clean=New-Object byte[] 4096; (New-Object Random 12).NextBytes($clean); [IO.File]::WriteAllBytes($ok,$clean)
    [IO.File]::WriteAllText((Join-Path $watch 'readme.txt'),'not checked')
    $sw=[Diagnostics.Stopwatch]::StartNew()
    Assert-That (Wait-Until { -not [IO.File]::Exists($bad) -and $script:Yum.GuardNotices.Count -ge 1 -and [int]$script:Yum['FileGuard'].Checked -ge 2 -and $null -eq $script:Yum['FileGuard'].Job }) ('Known malware was moved to quarantine by itself (checked {0}, notices {1}, file there: {2}).' -f [int]$script:Yum['FileGuard'].Checked,$script:Yum.GuardNotices.Count,[IO.File]::Exists($bad))
    $first=$sw.ElapsedMilliseconds
    Assert-That ([IO.File]::Exists($ok) -and [int]$script:Yum['FileGuard'].Checked -eq 2) ('The clean program stays; the text file was not checked ({0} checked).' -f [int]$script:Yum['FileGuard'].Checked)
    $n=$script:Yum.GuardNotices[0]
    Assert-That ($n.Name -eq 'free-game.exe' -and $n.Threat -match 'YUMRAM\.Test\.Signature' -and -not $n.Shown) 'The notice names the file and the threat.'
    $q=@(Get-YumQuarantine)
    Assert-That (@($q | Where-Object { [string]$_.Original -eq $bad }).Count -eq 1) ('It is in quarantine, restorable ({0} items).' -f $q.Count)
    Assert-That ($script:Yum.GuardAlerts.Count -eq 0) 'No alert for a file already moved.'

    # 3. With automatic quarantine off, known malware is an alert with a Quarantine button; the file stays put.
    $script:Yum.Config['GuardAutoQuarantine']=$false
    $bad2=Join-Path $watch 'invoice.exe'; [IO.File]::WriteAllBytes($bad2,$bytes)
    $sw.Restart()
    Assert-That (Wait-Until { $script:Yum.GuardAlerts.Count -ge 1 -and $null -eq $script:Yum['FileGuard'].Job } 30) 'A Guard alert was raised.'
    $second=$sw.ElapsedMilliseconds
    $a=$script:Yum.GuardAlerts[0]
    Assert-That ($a.Path -eq $bad2 -and $a.ProcessId -eq 0 -and $a.Severity -eq 'High' -and $a.Sha256 -eq $sha -and [IO.File]::Exists($bad2)) 'The alert is for the file, not a program, and nothing was moved.'
    $rows=@(ConvertTo-YumGuardRows)
    $r=@($rows | Where-Object { $_.Name -eq 'Guard: invoice.exe' })
    Assert-That ($r.Count -eq 1) ('The Security page lists it ({0}).' -f (($rows | ForEach-Object { $_.Name }) -join '; '))
    $rt=([string]$r[0].Text+' | '+[string]$r[0].ActionText)   # fields, not Out-String (it wraps at the console width)
    Assert-That ($rt -match 'New file' -and $rt -match 'before it was opened' -and $rt -match 'Quarantine the file') ('The line says it is a new file, not a running program: {0}' -f $rt)
    # 5.29.3 (Q-022): the line goes by what really runs. This test calls only the file check, so the Guard's own turn (LastGuardTick) is set here.
    $guardLine={ [string](@(ConvertTo-YumGuardRows | Where-Object { $_.Name -eq 'YUMRAM Guard' })[0].Text) }
    $script:Yum.LastGuardTick=[datetime]::MinValue
    Assert-That ((& $guardLine) -notmatch 'new files are checked as they arrive') 'No Guard turn yet: the line does not claim that new files are checked.'
    $script:Yum.LastGuardTick=Get-Date
    Assert-That ((& $guardLine) -match 'new files are checked as they arrive') ('The Guard line says new files are checked: {0}' -f (& $guardLine))
    # The same file deleted: its alert goes by itself on the next Guard tick.
    Remove-Item -LiteralPath $bad2 -Force
    $script:Yum.GuardKnown=@{1=$true}; $script:Yum.LastGuardTick=[datetime]::MinValue; Invoke-YumGuardTick
    Assert-That ($script:Yum.GuardAlerts.Count -eq 0) 'A file alert whose file is gone clears itself.'

    # 4. Off means off: watchers and the scanner thread are released.
    $script:Yum.Config['GuardFiles']=$false; Invoke-YumFileGuardTick
    $fg=$script:Yum['FileGuard']
    Assert-That ($null -eq $fg.Watch -and $null -eq $fg.Runspace) 'Turning it off stops the watchers and frees the scanner.'

    # 5. Wiring.
    $ctl=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Controller.ps1')); $gd=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Guard.ps1')); $sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
    Assert-That ((Get-YumControllerWorkerModules) -contains 'Core\Guard.ps1' -and $gd -match 'try\{ Invoke-YumFileGuardTick \}') 'The Guard tick in the background worker runs the file check.'
    Assert-That ($sp -match "\`$script:Yum.Config\['GuardFiles'\]=\`$on" -and $sp -match 'GuardNotices') 'The Security page switch and notices are wired.'
    Assert-That ($sp -match "if\(\`$script:Yum.Config\['GuardEnabled'\] -ne \`$false -and \`$script:Yum.Config\['GuardFiles'\] -ne \`$false\)\{ return \}") 'The old 10-second Downloads look stands down while the real-time check runs.'
    Write-Host ('PASS FileGuardTest (quarantined in {0} ms incl. loading the scanner; next alert in {1} ms)' -f $first,$second)
}finally{
    try{ Stop-YumFileGuard }catch{}
    # Quarantined files keep their locked permissions (read + delete only). Remove-Item -Force first resets file
    # attributes, which those permissions refuse, so it silently left yum-fg-cfg-* behind; Directory.Delete needs only delete.
    foreach($d in @($tmp,$watch)){ if($d){ Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue; if(Test-Path -LiteralPath $d){ try{ [IO.Directory]::Delete($d,$true) }catch{} } } }
}
