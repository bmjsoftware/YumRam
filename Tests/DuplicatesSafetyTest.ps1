#requires -Version 5.1
# 5.29.3 (Q-051, Q-053): Find duplicates never loses a copy it said you can get back, and leaves other people's files alone.
#  1. Several files together must fit in the Recycle Bin: what doesn't fit stays where it is, and the first ones stay in the bin.
#  2. Before you press OK you are told when the Recycle Bin is too small or nearly full.
#  3. Other people's profile folders (and Public, Default, old profiles) are not searched; your own is.
#  4. A file on a shared place that belongs to someone else is listed, never ticked, and never the one that "stays" instead of yours.
# Uses its own temp folder; the few small files it moves to the Recycle Bin are taken out again.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig; $script:Yum.Config.Logging=$false
. (Join-Path $repoRoot 'Core\DiskCleanup.ps1'); . (Join-Path $repoRoot 'Core\Duplicates.ps1')
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
$tmp=Join-Path ([IO.Path]::GetFullPath($env:TEMP)) ('yum-dupsafe-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory "$tmp\a","$tmp\b" | Out-Null
$letter=[IO.Path]::GetPathRoot($tmp).Substring(0,2).ToUpperInvariant()
$rnd=New-Object Random 51
try{
    # ---- 1. Together they must fit: a bin of 4 MB, four copies of 1.2 MB each
    $rows=@(foreach($i in 1..4){
        $b=New-Object byte[] (1258291); $rnd.NextBytes($b)
        [IO.File]::WriteAllBytes("$tmp\a\pic$i.jpg",$b); [IO.File]::WriteAllBytes("$tmp\b\pic$i.jpg",$b)
        foreach($d in 'a','b'){ [pscustomobject]@{Group=$i;Name="pic$i.jpg";Path="$tmp\$d\pic$i.jpg";Size=[long]$b.Length;Selected=($d -eq 'b')} }
    })
    $script:YumRecycleBinCache=@{ $letter=[pscustomobject]@{Nuke=$false;CapBytes=4MB} }
    $r=Remove-YumDuplicateCopies -Rows $rows
    $gone=@(1..4 | Where-Object { -not [IO.File]::Exists("$tmp\b\pic$_.jpg") })
    Assert-That ($r.Removed -eq 3 -and $gone.Count -eq 3 -and [IO.File]::Exists("$tmp\b\pic4.jpg")) ('Three of four fit: {0} removed.' -f $r.Removed)
    Assert-That (@($r.Failed).Count -eq 1 -and [string]@($r.Failed)[0] -match 'pic4\.jpg.*Recycle Bin is full with what was just moved.*could not be undone') ('And the fourth says why it stayed: {0}' -f (@($r.Failed) -join '; '))
    foreach($i in 1..3){ Assert-That ([YumRecycle]::InBin("$tmp\b\pic$i.jpg",[datetime]::UtcNow.AddMinutes(-5))) ('pic{0}.jpg can be got back.' -f $i) }
    # A new removal starts counting again.
    Start-YumRecycleBatch; Assert-That ((Get-YumRecycleBinRoom -Path "$tmp\b\pic4.jpg").Fits) 'The next removal starts at zero.'
    Assert-That (-not (Get-YumRecycleBinRoom -Path "$tmp\b\pic4.jpg" -Bytes 5MB).Fits) 'One file bigger than the whole bin still never fits.'
    'Together: OK'

    # ---- 2. What you are told before
    Assert-That ((Get-YumRecycleBinUsed -Path $tmp) -ge 3*1258291) 'The records of the Recycle Bin say how much is in it.'
    function Get-YumRecycleBinUsed { param($Path) return [double]$script:FakeUsed }
    $script:YumRecycleBinCache=@{ $letter=[pscustomobject]@{Nuke=$false;CapBytes=100MB} }
    $one=@([pscustomobject]@{Path="$tmp\a\pic1.jpg";Size=[long]10MB},[pscustomobject]@{Path="$tmp\a\pic2.jpg";Size=[long]10MB})
    $script:FakeUsed=0; Assert-That ((Get-YumRecycleBinNote -Items $one) -eq '') 'Room enough: nothing extra to read.'
    $script:FakeUsed=90MB; $n=Get-YumRecycleBinNote -Items $one
    Assert-That ($n -match 'already has 90' -and $n -match 'deletes the oldest things in it for good' -and $n -match 'Cancel') ('Nearly full: said before. {0}' -f $n)
    $script:FakeUsed=0; $n=Get-YumRecycleBinNote -Items @([pscustomobject]@{Path="$tmp\a\pic1.jpg";Size=[long]150MB})
    Assert-That ($n -match 'holds 100' -and $n -match 'leaves the rest where it is') ('Too much for the bin: said before. {0}' -f $n)
    $src=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\DiskCleanupPage.ps1')); $cut=$src.Substring($src.IndexOf('function Start-YumDupRemoval'),2600)
    Assert-That ($cut.IndexOf('Get-YumRecycleBinNote') -gt 0 -and $cut.IndexOf('Get-YumRecycleBinNote') -lt $cut.IndexOf('MessageBox]::Show')) 'The window adds it to the question, before the question is asked.'
    'Question: OK'

    # ---- 3. Other people's folders. A made-up C:\Users in the temp folder.
    $u="$tmp\Users"; $me='S-1-5-21-1-2-3-1001'; $sis='S-1-5-21-1-2-3-1002'
    New-Item -ItemType Directory "$u\me\Pictures","$u\sis\Pictures","$u\Public\Pictures","$u\Default","$tmp\Homes\bro\Pictures" -Force | Out-Null
    $acc=Get-YumOtherAccounts -Root $u -MySid $me -MyPath "$u\me" -List @([pscustomobject]@{Sid=$me;Path="$u\me"},[pscustomobject]@{Sid=$sis;Path="$u\sis"},[pscustomobject]@{Sid='S-1-12-1-9-9-9-9';Path="$tmp\Homes\bro\"},[pscustomobject]@{Sid='S-1-5-18';Path="$tmp\system"})
    Assert-That ($acc.Sids.Count -eq 2 -and -not $acc.Sids.Contains('S-1-5-18') -and -not $acc.Sids.Contains($me)) 'Windows'' own accounts and yours are not "other people".'
    foreach($p in "$u\sis","$u\Public","$u\Default","$tmp\Homes\bro"){ Assert-That (Test-YumOtherAccountFolder -Path $p -Accounts $acc) ('Left out: {0}' -f $p) }
    foreach($p in "$u\me","$u\me\Pictures","$u","$tmp\Homes","$u\me\sis"){ Assert-That (-not (Test-YumOtherAccountFolder -Path $p -Accounts $acc)) ('Searched: {0}' -f $p) }
    $real=Get-YumOtherAccounts
    Assert-That ($real.Root -match '^[A-Za-z]:\\' -and $real.Mine.Contains($env:USERPROFILE.TrimEnd('\')) -and -not (Test-YumOtherAccountFolder -Path $env:USERPROFILE)) 'On this PC: your own folder is searched.'
    Assert-That (Test-YumDuplicateSkipFolder -Dir ([IO.DirectoryInfo]::new((Join-Path $real.Root 'Public')))) 'On this PC: Public is not.'
    $script:YumOtherAccounts=$acc
    $b=New-Object byte[] (1MB+9); $rnd.NextBytes($b)
    foreach($p in "$u\me\Pictures\trip.jpg","$u\me\trip.jpg","$u\sis\Pictures\trip.jpg","$u\Public\Pictures\trip.jpg","$tmp\Homes\bro\Pictures\trip.jpg"){ [IO.File]::WriteAllBytes($p,$b) }
    $g=@(Find-YumDuplicateFiles -Path $tmp | Where-Object { @($_.Files)[0].Name -eq 'trip.jpg' })
    Assert-That ($g.Count -eq 1 -and @($g[0].Files).Count -eq 2 -and @($g[0].Files | Where-Object { $_.Path -notlike "$u\me\*" }).Count -eq 0) 'A whole-drive search finds only your own two copies.'
    New-Item -ItemType Directory "$u\sis\Old","$u\me\Old" | Out-Null
    $e=@(Find-YumEmptyFolders -Path $u | ForEach-Object Path); Assert-That ($e -contains "$u\me\Old" -and @($e | Where-Object { $_ -like "$u\sis*" }).Count -eq 0) 'The empty-folder search leaves them out, too.'
    'Folders: OK'

    # ---- 4. Someone else's file in a shared place
    New-Item -ItemType Directory "$tmp\Shared" | Out-Null
    $b=New-Object byte[] (1MB+77); $rnd.NextBytes($b)
    foreach($n in 'theirs.mp4','mine 1.mp4','mine 2.mp4'){ [IO.File]::WriteAllBytes("$tmp\Shared\$n",$b) }
    [IO.File]::SetCreationTimeUtc("$tmp\Shared\theirs.mp4",[datetime]::UtcNow.AddYears(-2)); [IO.File]::SetCreationTimeUtc("$tmp\Shared\mine 1.mp4",[datetime]::UtcNow.AddYears(-1))
    Assert-That (-not (Test-YumOtherAccountFile -Path "$tmp\Shared\theirs.mp4")) 'A file of yours is yours (read from Windows).'
    $own=[string][IO.File]::GetAccessControl("$tmp\Shared\theirs.mp4").GetOwner([Security.Principal.SecurityIdentifier]).Value
    $them=Get-YumOtherAccounts -Root $u -MySid $me -MyPath "$u\me" -List @(); [void]$them.Sids.Add($own)
    Assert-That (Test-YumOtherAccountFile -Path "$tmp\Shared\theirs.mp4" -Accounts $them) 'The owner Windows names decides.'
    function Test-YumOtherAccountFile { param([string]$Path,$Accounts) return ($Path -like '*theirs*') }
    $g=@(Find-YumDuplicateFiles -Path "$tmp\Shared"); $rw=@(ConvertTo-YumDuplicateRows -Groups $g)
    Assert-That ($rw.Count -eq 3 -and $rw[0].Name -eq 'mine 1.mp4' -and [bool]$rw[0].Keep -and -not $rw[0].Selected) 'The one that stays is your oldest, not theirs.'
    Assert-That ($rw[1].Name -eq 'mine 2.mp4' -and [bool]$rw[1].Selected -and $rw[2].Name -eq 'theirs.mp4' -and -not $rw[2].Selected -and $rw[2].Note -match 'someone else') 'Theirs is listed, never ticked.'
    Assert-That ([long]$g[0].Wasted -eq $b.Length) 'And does not count as space you can free.'
    'Shared place: OK'
}finally{
    try{ [void][YumRecycle]::PurgeFrom($tmp) }catch{}
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
'DuplicatesSafetyTest passed: what you can get back stays in the Recycle Bin, and other people''s files stay theirs.'
