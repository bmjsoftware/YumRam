#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.4 (GitHub #15): a scan find carries the SHA-256 of the exact bytes checked and the file's identity; quarantine moves
# only that exact file (a replaced or changed file is left alone), across drives it copies, checks and only then deletes;
# the index is journaled and an interrupted quarantine / restore / delete is settled on the next look - nothing is lost
# or silently hidden; put back never overwrites a file.
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
$tmp=$null
try{
    $tmp=Join-Path ([IO.Path]::Combine($env:LOCALAPPDATA,'Temp')) ('yum-q-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
    $script:Yum.ConfigDirectory=$tmp; $script:Yum.ConfigFile=(Join-Path $tmp 'config.json')
    $p=Get-YumClamAvPaths
    Initialize-YumFileVault
    $files=Join-Path $tmp 'files'; New-Item -ItemType Directory $files | Out-Null
    function New-TestFile([string]$Name,[string]$Text){ $f=Join-Path $files $Name; [IO.File]::WriteAllText($f,$Text); return $f }
    function Get-Sha([string]$f){ return (Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash }

    # 1. Scan results carry the hash of what was read and the file's identity; a file growing while read is marked changed.
    $e=Initialize-YumScanEngine
    $rule=Join-Path $tmp 'test.yar'; [IO.File]::WriteAllText($rule,'rule YumQTest { strings: $a = "YUMQ-TEST-MARKER-7731" condition: $a }')
    $e.LoadRulesFile($rule)
    $bad=New-TestFile 'bad.txt' ('xx YUMQ-TEST-MARKER-7731 xx'+('.'*5000))
    $h=@($e.ScanFile($bad))
    Assert-That ($h.Count -ge 1) 'The test marker is found.'
    Assert-That ([string]$h[0].Sha256 -eq (Get-Sha $bad) -and $h[0].Size -eq (Get-Item $bad).Length -and -not $h[0].Changed) 'The find carries the SHA-256 and size of the bytes that were checked.'
    Assert-That ([string]$h[0].FileId -eq [YumScan.FileVault]::IdentityOf($bad) -and [string]$h[0].FileId -match '^[0-9A-F]{8}-[0-9A-F]{16}$') 'The find carries the file identity (volume + file ID).'
    # A writer appends while the engine reads a large file -> changed, never cached as clean.
    $grow=Join-Path $files 'grow.bin'; $fsW=[IO.File]::Open($grow,'Create','ReadWrite','ReadWrite'); $chunk=New-Object byte[] (1MB)
    for($i=0;$i -lt 40;$i++){ $fsW.Write($chunk,0,$chunk.Length) }; $fsW.Flush()
    $job=[powershell]::Create().AddScript({ param($fs,$c) for($i=0;$i -lt 400;$i++){ $fs.Write($c,0,$c.Length); $fs.Flush(); Start-Sleep -Milliseconds 2 } }).AddArgument($fsW).AddArgument($chunk)
    $async=$job.BeginInvoke(); Start-Sleep -Milliseconds 50
    $c0=$e.ChangedDuringScan; [void]$e.ScanFile($grow); $c1=$e.ChangedDuringScan
    [void]$job.EndInvoke($async); $job.Dispose(); $fsW.Dispose()
    Assert-That ($c1 -gt $c0) 'A file that grew while it was read is marked "changed during scan".'

    # 2. Quarantine moves only the file the scan found.
    $m=Move-YumToQuarantine -Path $bad -Threat 'T' -Sha256 'AA' -FileId ''
    Assert-That (-not $m.Success -and [IO.File]::Exists($bad) -and @(Get-YumQuarantine).Count -eq 0) ('A changed file is not moved for an old find: {0}' -f $m.Message)
    $fid=[string]$h[0].FileId; $sha=[string]$h[0].Sha256
    Remove-Item $bad; $bad=New-TestFile 'bad.txt' ('xx YUMQ-TEST-MARKER-7731 xx'+('.'*5000))   # same path, same content, new file
    $m=Move-YumToQuarantine -Path $bad -Threat 'T' -Sha256 $sha -FileId $fid
    Assert-That (-not $m.Success -and [IO.File]::Exists($bad)) ('A different file at the same place is not moved: {0}' -f $m.Message)
    $h=@($e.ScanFile($bad)); $m=Move-YumToQuarantine -Path $bad -Threat 'T' -Sha256 ([string]$h[0].Sha256) -FileId ([string]$h[0].FileId)
    $items=@(Get-YumQuarantine)
    Assert-That ($m.Success -and -not [IO.File]::Exists($bad) -and $items.Count -eq 1 -and $items[0].State -eq 'Done' -and $items[0].Sha256 -eq $h[0].Sha256) 'The exact file is moved, verified and recorded.'
    Assert-That ([IO.File]::Exists($p.QuarantineIndex) -and -not [IO.File]::Exists($p.QuarantineIndex+'.tmp')) 'The index is written whole (no temp file left).'
    # A locked file: nothing moves and nothing is recorded.
    $lk=New-TestFile 'locked.txt' 'locked'; $hold=[IO.File]::Open($lk,'Open','ReadWrite','None')
    try{ $m=Move-YumToQuarantine -Path $lk -Threat 'T' }finally{ $hold.Dispose() }
    Assert-That (-not $m.Success -and [IO.File]::Exists($lk) -and @(Get-YumQuarantine).Count -eq 1) ('A file in use is left alone with a clear message: {0}' -f $m.Message)

    # 3. Other drive: copy from the open file, check, then delete the original.
    [YumScan.FileVault]::TestForceCopy=$true
    try{ $cp=New-TestFile 'cross.txt' 'cross drive payload'; $s=Get-Sha $cp; $m=Move-YumToQuarantine -Path $cp -Threat 'X' -Sha256 $s }finally{ [YumScan.FileVault]::TestForceCopy=$false }
    $x=@(Get-YumQuarantine | Where-Object { $_.Threat -eq 'X' })
    Assert-That ($m.Success -and -not [IO.File]::Exists($cp) -and $x.Count -eq 1 -and (Get-Sha (Join-Path $p.Quarantine ($x[0].Id+'.quarantine'))) -eq $s) 'Across drives the copy is checked before the original is deleted.'
    Assert-That (@(Get-ChildItem -LiteralPath $p.Quarantine -Filter '*.partial').Count -eq 0) 'No partial copy is left.'

    # 4. Put back never overwrites, and only puts back the file that was stored.
    $orig=[string]$items[0].Original; [IO.File]::WriteAllText($orig,'user made a new file here')
    $r=Restore-YumFromQuarantine -Id $items[0].Id
    Assert-That ($r.Success -and [IO.File]::ReadAllText($orig) -eq 'user made a new file here' -and [IO.File]::Exists((Join-Path $files 'bad (restored).txt'))) 'Put back next to a new file, never over it.'
    $m=Move-YumToQuarantine -Path $orig -Threat 'T2'; $it=@(Get-YumQuarantine | Where-Object { $_.Threat -eq 'T2' })[0]
    $pf=Join-Path $p.Quarantine ($it.Id+'.quarantine')
    if(([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){
        # GitHub's test machine runs as administrator, who keeps full control by design: check the permissions themselves.
        $qa=[IO.File]::GetAccessControl($pf); $me=[Security.Principal.WindowsIdentity]::GetCurrent().User; $rt=0
        foreach($r in @($qa.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]) | Where-Object { $_.IdentityReference -eq $me -and $_.AccessControlType -eq 'Allow' })){ $rt=$rt -bor [int]$r.FileSystemRights }
        Assert-That ($qa.AreAccessRulesProtected -and ($rt -band 0x2) -eq 0 -and ($rt -band 0x4) -eq 0) ('A stored file cannot simply be overwritten by your programs (rights 0x{0:X}, #15).' -f $rt)
    } else {
        $ex=$null; try{ [IO.File]::WriteAllText($pf,'tampered') }catch{ $ex=$_ }
        Assert-That ($null -ne $ex) 'A stored file cannot simply be overwritten (its own permissions, #15).'
    }
    # A program that first takes the permissions back and then swaps the content is still caught by the hash check:
    $acl=New-Object Security.AccessControl.FileSecurity; $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule([Security.Principal.WindowsIdentity]::GetCurrent().User,'FullControl','Allow'))); [IO.File]::SetAccessControl($pf,$acl)
    [IO.File]::WriteAllText($pf,'tampered')
    $r=Restore-YumFromQuarantine -Id $it.Id
    Assert-That (-not $r.Success -and -not [IO.File]::Exists($orig) -and @(Get-YumQuarantine | Where-Object { $_.Id -eq $it.Id }).Count -eq 1) 'A stored file that changed is not put back.'
    $r=Remove-YumQuarantineItem -Id $it.Id
    Assert-That (-not $r.Success -and [IO.File]::Exists((Join-Path $p.Quarantine ($it.Id+'.quarantine')))) 'A stored file that changed is not deleted under the old record either.'
    Remove-Item (Join-Path $p.Quarantine ($it.Id+'.quarantine'))   # (the test cleans up its own tampering)

    # 5. Interrupted steps are settled on the next look.
    $idx=@(Get-YumQuarantineIndex)
    $a=[guid]::NewGuid().ToString('N'); $b=[guid]::NewGuid().ToString('N'); $c=[guid]::NewGuid().ToString('N'); $d=[guid]::NewGuid().ToString('N'); $o=[guid]::NewGuid().ToString('N')
    [IO.File]::WriteAllText((Join-Path $p.Quarantine ($a+'.quarantine')),'arrived')                     # Prepared + payload: it arrived
    [IO.File]::WriteAllText((Join-Path $p.Quarantine ($b+'.quarantine.partial')),'half')               # Prepared, half copied: never arrived
    [IO.File]::WriteAllText((Join-Path $p.Quarantine ($c+'.quarantine')),'still here')                  # Deleting, but still there
    [IO.File]::WriteAllText((Join-Path $p.Quarantine ($o+'.quarantine')),'orphan')                      # payload without any record
    $idx+=[pscustomobject]@{Id=$a;Original='C:\x\a.exe';Threat='A';Size=7;Sha256='';Date=(Get-Date).ToString('o');State='Prepared'}
    $idx+=[pscustomobject]@{Id=$b;Original='C:\x\b.exe';Threat='B';Size=4;Sha256='';Date=(Get-Date).ToString('o');State='Prepared'}
    $idx+=[pscustomobject]@{Id=$c;Original='C:\x\c.exe';Threat='C';Size=10;Sha256='';Date=(Get-Date).ToString('o');State='Deleting'}
    $idx+=[pscustomobject]@{Id=$d;Original='C:\x\d.exe';Threat='D';Size=1;Sha256='';Date=(Get-Date).ToString('o');State='Restoring'}   # restored already
    Save-YumQuarantineIndex -Items $idx
    $q=@(Get-YumQuarantine); $ids=@($q | ForEach-Object { [string]$_.Id })
    Assert-That ($ids -contains $a -and ($q | Where-Object { $_.Id -eq $a }).State -eq 'Done') 'A quarantine stopped after the move is completed.'
    Assert-That ($ids -notcontains $b -and -not [IO.File]::Exists((Join-Path $p.Quarantine ($b+'.quarantine.partial')))) 'A quarantine stopped before the move is dropped (the file never left) and its half copy removed.'
    Assert-That ($ids -contains $c -and ($q | Where-Object { $_.Id -eq $c }).State -eq 'Done') 'A delete stopped before it happened keeps the item.'
    Assert-That ($ids -notcontains $d) 'A restore that finished is no longer listed.'
    $orph=@($q | Where-Object { $_.Id -eq $o })
    Assert-That ($orph.Count -eq 1 -and [string]$orph[0].Original -eq '' -and $orph[0].Recovered -and [string]$orph[0].Sha256 -match '^[0-9A-F]{64}$') 'A payload without a record is shown as recovered, not hidden.'
    $r=Restore-YumFromQuarantine -Id $o; Assert-That (-not $r.Success) 'A recovered file with no known origin is not put back somewhere made up.'
    $r=Remove-YumQuarantineItem -Id $o; Assert-That ($r.Success -and -not [IO.File]::Exists((Join-Path $p.Quarantine ($o+'.quarantine')))) 'It can be deleted for good.'

    # 6. A damaged index falls back to the backup copy.
    $before=@(Get-YumQuarantine).Count
    Save-YumQuarantineIndex -Items @(Get-YumQuarantineIndex)   # makes sure .bak is the current list
    [IO.File]::WriteAllText($p.QuarantineIndex,'{ this is not json')
    Assert-That (@(Get-YumQuarantine).Count -eq $before) 'A damaged index is read from its backup; nothing disappears.'

    # 7. Wiring.
    $ui=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
    # 5.28.6 (GitHub #38): the move runs in the background (Start-YumFileWork); the fingerprint goes with it.
    Assert-That ($ui -match 'Sha256=\$qs;FileId=\$qi' -and $ui -match 'Sha256=\$gs' -and $ui -match '-Sha256 \$x\.Sha256 -FileId \$x\.FileId') 'The Security page passes the scan / Guard fingerprint to quarantine.'
    Write-Host 'QuarantineSafetyTest passed.'
} finally {
    # Quarantined files keep their locked permissions (read + delete only). Remove-Item -Force first resets file
    # attributes, which those permissions refuse, so it silently left the folder behind; Directory.Delete needs only delete.
    if($tmp){ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue; if(Test-Path -LiteralPath $tmp){ try{ [IO.Directory]::Delete($tmp,$true) }catch{} } }
}
