#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (known problem 33): a file in quarantine keeps its name and place.
#  1. Two threads move files at the same moment while the list is looked at: every file keeps its entry.
#  2. While somebody else is moving a file nothing is settled, saved or deleted, and it is said.
#  3. A row from an older version without a place: found again in the copy of the list or in the log, only when it is certain.
#  4. "Save to a folder": a copy, never over a file, and the one in quarantine stays.
#  5. The three questions, in the reviewed words, with Cancel as the marked button.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path ([IO.Path]::GetFullPath($env:TEMP)) ('yum-place-'+[guid]::NewGuid().ToString('N')); $files=Join-Path $tmp 'files'; [void][IO.Directory]::CreateDirectory($files)
$oldDir=$script:Yum.ConfigDirectory; $script:Yum.ConfigDirectory=$tmp
try{
    $p=Get-YumClamAvPaths; Assert-That ($p.Quarantine.StartsWith($tmp)) 'The test has its own quarantine.'
    Initialize-YumFileVault
    $new={ param([string]$Name,[string]$Text) $f=Join-Path $files $Name; [IO.File]::WriteAllText($f,$Text); $f }
    $sha={ param([string]$File) (Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash }
    $thread={ param([string]$Code,[object[]]$With) $ps=[powershell]::Create()
        [void]$ps.AddScript({ param($Root,$Y,$Code,$With) foreach($m in 'Core\TypeCache.ps1','Core\Logging.ps1','Core\Config.ps1','Core\ClamAv.ps1','Core\YumScan.ps1'){ . (Join-Path $Root $m) }; $script:Yum=$Y; & ([scriptblock]::Create($Code)) @With }.ToString()).AddArgument($repoRoot).AddArgument($script:Yum).AddArgument($Code).AddArgument($With)
        [pscustomobject]@{Ps=$ps;Handle=$ps.BeginInvoke()} }

    # ---- 1. two at once, and somebody looking
    $sets=@(foreach($t in 1,2){ ,[string[]]@(foreach($i in 1..12){ & $new "t$t-$i.txt" "thread $t file $i" }) })
    $jobs=@(foreach($set in $sets){ & $thread 'param($List) foreach($f in $List){ $r=Move-YumToQuarantine -Path $f -Threat "Test"; if(-not $r.Success){ "$f : $($r.Message)" } }' @(,$set) })
    $looks=0; while(@($jobs | Where-Object { -not $_.Handle.IsCompleted }).Count){ [void]@(Get-YumQuarantine); $looks++ }
    $bad=@(foreach($j in $jobs){ $j.Ps.EndInvoke($j.Handle); @($j.Ps.Streams.Error | ForEach-Object { [string]$_ }); $j.Ps.Dispose() }); Assert-That (-not $bad.Count) ('Every file was moved: {0}' -f ($bad -join ' | '))
    $q=@(Get-YumQuarantine); $want=@($sets[0]+$sets[1] | Sort-Object); $have=@($q | ForEach-Object { [string]$_.Original } | Sort-Object)
    Assert-That ($q.Count -eq 24 -and ($want -join '|') -eq ($have -join '|')) ('Two at once, {0} looks meanwhile: {1} of 24 files with their place ({2} entries).' -f $looks,@($have | Where-Object { $_ }).Count,$q.Count)
    Assert-That (-not $script:YumQuarantineBusy) 'Nobody is moving a file now.'

    # ---- 2. somebody else is at it
    $go=New-Object Threading.ManualResetEvent $false; $has=New-Object Threading.ManualResetEvent $false
    $j=& $thread 'param($Has,$Go) $l=Enter-YumQuarantineLock -Seconds 5; if($l){ [void]$Has.Set(); [void]$Go.WaitOne(60000); Exit-YumQuarantineLock $l }' @($has,$go)
    try{
        Assert-That ($has.WaitOne(20000)) 'The other thread has the lock.'
        $id=[guid]::NewGuid().ToString('N'); $half=Join-Path $p.Quarantine ($id+'.quarantine.partial'); [IO.File]::WriteAllText($half,'half')
        Save-YumQuarantineIndex -Items (@(Get-YumQuarantineIndex)+@([pscustomobject]@{Id=$id;Original='C:\x\big.iso';Threat='T';Size=0;Sha256='';FileId='';Date=(Get-Date).ToString('o');State='Prepared'}))
        $was=[IO.File]::ReadAllText($p.QuarantineIndex); $see=@(Get-YumQuarantine)
        Assert-That ($script:YumQuarantineBusy -and $see.Count -eq 24 -and [IO.File]::Exists($half) -and [IO.File]::ReadAllText($p.QuarantineIndex) -eq $was) 'Looking at the list settles nothing and says that it may not be complete.'
        $f=& $new 'wait.txt' 'waits'; $sw=[Diagnostics.Stopwatch]::StartNew(); $r=Move-YumToQuarantine -Path $f -Threat 'T' -WaitSeconds 0.5
        Assert-That (-not $r.Success -and $r.Message -ceq 'YUMRAM is still moving another file. Nothing was changed. Please try again in a moment.' -and [IO.File]::Exists($f) -and $sw.Elapsed.TotalSeconds -lt 20) ('A second move waits, then says so: {0}' -f $r.Message)
        $n=[string]$q[0].Id; foreach($r in (Restore-YumFromQuarantine -Id $n),(Remove-YumQuarantineItem -Id $n)){ Assert-That (-not $r.Success -and $r.Message -ceq $script:YumQuarantineBusyText) 'Putting back and deleting say the same.' }
        Assert-That ([IO.File]::Exists((Join-Path $p.Quarantine ($n+'.quarantine'))) -and [IO.File]::ReadAllText($p.QuarantineIndex) -eq $was) 'And nothing was changed.'
    }finally{ [void]$go.Set(); [void]$j.Ps.EndInvoke($j.Handle); $j.Ps.Dispose() }
    Assert-That (@(Get-YumQuarantine).Count -eq 24 -and -not [IO.File]::Exists($half) -and -not $script:YumQuarantineBusy) 'Afterwards a move that really broke off is settled.'
    $j=& $thread '$l=Enter-YumQuarantineLock -Seconds 5; [bool]$l' @(); $got=@($j.Ps.EndInvoke($j.Handle)); $j.Ps.Runspace.Dispose(); $j.Ps.Dispose()   # ends without giving it back, as when YUMRAM is closed in the middle
    Assert-That ($got[-1] -and (Move-YumToQuarantine -Path (& $new 'after.txt' 'after') -Threat 'T' -WaitSeconds 20).Success) 'A lock left behind stops nobody.'

    # ---- 3. rows without a place, as 5.29.0 leaves them
    $log=Get-YumLogPath; Assert-That ($log.StartsWith($tmp)) 'The test has its own log.'
    $old={ param([string]$Text) $i=[guid]::NewGuid().ToString('N'); $f=Join-Path $p.Quarantine ($i+'.quarantine'); [IO.File]::WriteAllText($f,$Text)
        [pscustomobject]@{Id=$i;Original='';Threat='Recovered after an interrupted quarantine';Size=[long]$Text.Length;Sha256=(& $sha $f);Date='2026-12-20T10:00:00.0000000-05:00';State='Done';Recovered=$true} }
    $rows=@{}; foreach($k in 'plain','brackets','twice','two places','unsure','nothing'){ $rows[$k]=& $old "old row: $k" }
    $say={ param([string]$K,[string]$Path,[string]$Why) '[2026-12-19 08:07:06.123] Quarantine: moved {0} ({1}, SHA-256 {2}) to quarantine.' -f $Path,$Why,$rows[$K].Sha256 }
    [IO.File]::WriteAllLines([IO.Path]::ChangeExtension($log,'.old.log'),[string[]]@((& $say 'plain' 'C:\Games\tool.exe' 'YUMRAM real-time check: Bad.Thing'),(& $say 'twice' 'D:\a\b.exe' 'One')))
    [IO.File]::WriteAllLines($log,[string[]]@((& $say 'brackets' 'C:\My files (old)\setup (1).exe' 'Bad.Thing'),(& $say 'twice' 'D:\A\b.exe' 'One'),(& $say 'two places' 'C:\1\x.exe' 'One'),(& $say 'two places' 'C:\2\x.exe' 'One'),(& $say 'unsure' 'C:\a.b (c.d' 'e.f (One)'),'[2026-12-19 08:07:06.123] something else'))
    Save-YumQuarantineIndex -Items (@(Get-YumQuarantineIndex)+@($rows.Values)); $q=@(Get-YumQuarantine)
    $row={ param([string]$K) @($q | Where-Object { $_.Id -eq $rows[$K].Id })[0] }
    $r=& $row 'plain'; Assert-That ($r.Original -ceq 'C:\Games\tool.exe' -and $r.Threat -ceq 'YUMRAM real-time check: Bad.Thing' -and $r.PlaceFrom -eq 'log' -and ([datetime]$r.Date).ToString('yyyy-MM-dd HH:mm') -eq '2026-12-19 08:07') ('Found again in the older log: {0}' -f $r.Original)
    $r=& $row 'brackets'; Assert-That ($r.Original -ceq 'C:\My files (old)\setup (1).exe' -and $r.Threat -ceq 'Bad.Thing') ('A path with brackets: {0}' -f $r.Original)
    $r=& $row 'twice'; Assert-That ($r.Original -eq 'D:\a\b.exe') 'The same place twice is one place.'
    foreach($k in 'two places','unsure','nothing'){ $r=& $row $k; Assert-That ([string]$r.Original -eq '' -and $r.Searched) ('Not certain, so no place is named ({0}): {1}' -f $k,$r.Original) }
    [IO.File]::AppendAllText($log,(& $say 'nothing' 'C:\late.exe' 'One')+"`r`n"); $q=@(Get-YumQuarantine); Assert-That ([string](& $row 'nothing').Original -eq '') 'A row is looked for once, not at every look.'
    # The entry is gone, but the copy of the list still has it.
    $keep=@(Get-YumQuarantineIndex); $lost=@($keep | Where-Object { $_.Original -like '*t1-3.txt' })[0]; Save-YumQuarantineIndex -Items @($keep | Where-Object { $_.Id -ne $lost.Id }); $q=@(Get-YumQuarantine)
    $r=@($q | Where-Object { $_.Id -eq $lost.Id }); Assert-That ($r.Count -eq 1 -and $r[0].Original -eq $lost.Original -and $r[0].Threat -eq 'Test' -and $r[0].PlaceFrom -eq 'list') 'Found again in the copy of the list.'
    Assert-That ((Restore-YumFromQuarantine -Id $lost.Id).Success -and [IO.File]::ReadAllText($lost.Original) -eq 'thread 1 file 3') 'And it can be put back.'
    Assert-That ($null -eq (Find-YumQuarantinePlace -Id ([guid]::NewGuid().ToString('N')) -Sha256 '')) 'Without a fingerprint nothing is guessed.'
    $code=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\ClamAv.ps1')); foreach($c in 'Restore-YumFromQuarantineLocked','Remove-YumQuarantineItemLocked','Repair-YumQuarantine'){ $uses=@([regex]::Matches($code,'(?m)^(?!\s*(#|function )).*'+$c)); Assert-That ($uses.Count -gt 0 -and @($uses | Where-Object { $_.Value -notmatch '^    (try\{ return \(|    if\(\$null -ne \$lock\)|    \$items=@\(|    Initialize-YumFileVault|\$p=Get-YumClamAvPaths; \$items=)' }).Count -eq 0) ('Only used by whoever has the lock: {0}' -f $c) }
    # An empty list file is a damaged one.
    $count=@(Get-YumQuarantine).Count; Save-YumQuarantineIndex -Items @(Get-YumQuarantineIndex); [IO.File]::WriteAllText($p.QuarantineIndex,''); $q=@(Get-YumQuarantine)
    Assert-That ($q.Count -eq $count -and @($q | Where-Object { $_.Original -like '*t2-*' }).Count -eq 12) 'An empty list file is read from its copy.'

    # ---- 4. save to a folder
    $n=& $row 'nothing'; $out=Join-Path $tmp 'out'; [void][IO.Directory]::CreateDirectory($out); $name=Get-YumQuarantineCopyName -Item $n
    Assert-That ($name -notmatch '[\\/:*?"<>|.]') ('A name without an ending: {0}' -f $name)
    [IO.File]::WriteAllText((Join-Path $out $name),'mine')
    $r=Save-YumQuarantineCopy -Id $n.Id -Folder $out
    Assert-That ($r.Success -and $r.Message -ceq ('Saved as {0}. It''s still in quarantine too.' -f $r.Path) -and [IO.File]::ReadAllText($r.Path) -eq 'old row: nothing') ('Saved: {0}' -f $r.Message)
    Assert-That ([IO.File]::ReadAllText((Join-Path $out $name)) -eq 'mine' -and @(Get-YumQuarantine | Where-Object { $_.Id -eq $n.Id }).Count -eq 1) 'Never over a file, and the one in quarantine stays.'
    $r=Save-YumQuarantineCopy -Id $n.Id -Folder (Join-Path $tmp 'not there'); Assert-That (-not $r.Success -and $r.Message -match '^Not saved: .+[^.]\. The file is still in quarantine\.$') ('No such folder: {0}' -f $r.Message)
    $x=& $row 'two places'; [IO.File]::WriteAllText((Join-Path $p.Quarantine ($x.Id+'.quarantine')),'changed'); $before=@([IO.Directory]::GetFiles($out)).Count
    $r=Save-YumQuarantineCopy -Id $x.Id -Folder $out; Assert-That (-not $r.Success -and @([IO.Directory]::GetFiles($out)).Count -eq $before) ('A file that is not the recorded one is not saved: {0}' -f $r.Message)

    # ---- 5. the questions and the rows
    $found=& $row 'plain'
    $s=Get-YumQuarantineQuestion -Kind 'save' -Item $n
    Assert-That ($s.Heading -ceq 'Save this file to a folder?' -and $s.Button -ceq 'Save to a folder' -and $s.Message -match '^YUMRAM no longer knows its name, where it was or why it was moved here\. Size: 16 bytes\. YUMRAM noticed it here on \S.*\.' -and $s.Message.Contains("Only do this if you're sure it isn't harmful.") -and $s.Message.Contains('It gets the name "'+$name+'", without an ending, so a double-click doesn''t start it. It also stays in quarantine.')) $s.Message
    $b=Get-YumQuarantineQuestion -Kind 'restore' -Item $found; Assert-That ($b.Button -ceq 'Put it back' -and $b.Message.StartsWith("C:\Games\tool.exe`n`nYUMRAM found this place in its log. Please check that it's right.")) $b.Message
    $t2=@($q | Where-Object { $_.Original -like '*t2-1.txt' })[0]; Assert-That ((Get-YumQuarantineQuestion -Kind 'restore' -Item $t2).Message -notmatch 'in its log') 'Only then.'
    $d=Get-YumQuarantineQuestion -Kind 'delete' -Item $found; Assert-That ($d.Heading -ceq 'Delete this file for good?' -and $d.Button -ceq 'Delete for good' -and $d.Message -ceq "tool.exe`n`nIt was in C:\Games. Why it was moved here: YUMRAM real-time check: Bad.Thing.`n`nYUMRAM can't bring it back.") $d.Message
    $d=Get-YumQuarantineQuestion -Kind 'delete' -Item $n; Assert-That ($d.Message -ceq "YUMRAM no longer knows its name or where it was. It may be one of your own files. Size: 16 bytes.`n`nYUMRAM can't bring it back. To keep it, choose Cancel, then `"Save to a folder`".") $d.Message
    $script:asked=New-Object Collections.ArrayList
    function Show-YumConfirmOption { param($Title,$Heading,$Message,$OkText,$CancelText,[switch]$Warning,[switch]$DefaultCancel) [void]$script:asked.Add([pscustomobject]@{Heading=$Heading;Cancel=($CancelText -eq 'Cancel' -and $DefaultCancel)}); [pscustomobject]@{Ok=$false;Checked=$false} }
    foreach($k in 'save','restore','delete'){ Assert-That (-not (Confirm-YumQuarantineStep -Kind $k -Item $found)) 'Cancel does nothing.' }
    Assert-That ($script:asked.Count -eq 3 -and @($script:asked | Where-Object { -not $_.Cancel }).Count -eq 0) 'Cancel is the marked button on all three.'
    $page=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
    foreach($k in @('quarsave','save'),@('restore','restore'),@('delete','delete')){ Assert-That ($page -match ("(?s)            '"+$k[0]+"' \{\s+if\(-not \(Confirm-YumQuarantineStep -Kind '"+$k[1]+"' -Item \`$r\.Data\)\)\{ return \}")) ('The page asks first: {0}' -f $k[0]) }
    Assert-That ($page.Contains('YUMRAM is still moving a file. This list may not be complete yet.')) 'The page says that the list may not be complete.'
    $rowsNow=@(ConvertTo-YumQuarantineRows); $u=@($rowsNow | Where-Object { $_.Data.Id -eq $n.Id })[0]
    Assert-That ($u.Name -ceq 'In quarantine: file without a name' -and $u.Action -eq 'quarsave' -and $u.ActionText -ceq 'Save to a folder' -and $u.Advice -ceq "YUMRAM no longer knows this file's name or where it was. It may be harmful, or it may be one of your own files. If you aren't sure, leave it here.") ('The row: {0}' -f $u.Name)
    Write-Host ('QuarantinePlaceTest passed ({0} looks while two threads moved 24 files).' -f $looks)
}finally{
    $script:Yum.ConfigDirectory=$oldDir
    try{ [IO.Directory]::Delete($tmp,$true) }catch{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
}
