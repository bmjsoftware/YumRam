#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.27.8: file shredder - shreds files and folders in a temp folder, refuses Windows / programs / drives / main folders,
# and is wired into the Disk Cleanup page, the right-click menu and the launcher.
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
$tmp=Join-Path $env:TEMP ('yum-shred-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory "$tmp\keep","$tmp\sub\deep" | Out-Null
try{
    # 1. Refusals (pure path logic).
    foreach($p in 'C:\',$env:windir,(Join-Path $env:windir 'notepad.exe'),$env:ProgramFiles,$env:ProgramData,$env:USERPROFILE,[Environment]::GetFolderPath('Desktop'),(Join-Path $env:USERPROFILE 'Downloads'),[string]$script:Yum.Root,(Join-Path ([string]$script:Yum.Root) 'App\YUMRAM.ps1'),'\\server\share\x.txt','',"$tmp\missing.txt"){
        Assert-That ([bool](Get-YumShredRefusal -Path $p)) ("Must refuse: '{0}'" -f $p)
    }
    'a' | Set-Content "$tmp\ok.txt"
    Assert-That (-not (Get-YumShredRefusal -Path "$tmp\ok.txt")) ('A normal file may be shredded: {0}' -f (Get-YumShredRefusal -Path "$tmp\ok.txt"))
    Assert-That (-not (Get-YumShredRefusal -Path "$tmp\sub")) 'A normal folder may be shredded.'

    # 2. One file: gone, read-only is no obstacle, size counted.
    [IO.File]::WriteAllText("$tmp\secret.txt",'PASSWORD=hunter2'); (Get-Item "$tmp\secret.txt").IsReadOnly=$true
    $r=Remove-YumShredFile -Path "$tmp\secret.txt"
    Assert-That ($r.Ok -and $r.Bytes -eq 16 -and -not (Test-Path "$tmp\secret.txt")) ('One file shredded: {0}' -f $r.Message)
    Assert-That (@(Get-ChildItem $tmp -Filter *.tmp -Force).Count -eq 0) 'No renamed leftover remains.'

    # 3. A file open in another program is reported, not lost.
    $lock=[IO.File]::Open("$tmp\ok.txt",'Open','Read','None')
    try{ $r=Remove-YumShredFile -Path "$tmp\ok.txt"; Assert-That (-not $r.Ok -and $r.Message -match 'open in another program' -and (Test-Path "$tmp\ok.txt")) ('Locked file: {0}' -f $r.Message) } finally { $lock.Dispose() }

    # 4. A folder with sub-folders, a big file and a junction: everything inside goes, the junction target stays.
    [IO.File]::WriteAllBytes("$tmp\sub\big.bin",(New-Object byte[] 5000000)); 'x' | Set-Content "$tmp\sub\deep\c.txt"; 'keep me' | Set-Content "$tmp\keep\k.txt"
    cmd /c mklink /J "$tmp\sub\link" "$tmp\keep" | Out-Null
    $res=Invoke-YumShred -Paths @("$tmp\sub","$tmp\ok.txt",'C:\')
    Assert-That ($res.Shredded -ge 3 -and -not (Test-Path "$tmp\sub") -and -not (Test-Path "$tmp\ok.txt")) ('Folder shredded: {0}' -f $res.Message)
    Assert-That ((Test-Path "$tmp\keep\k.txt") -and (Get-Content "$tmp\keep\k.txt") -eq 'keep me') 'A junction is removed, never followed.'
    Assert-That (@($res.Refused).Count -eq 1 -and $res.Message -match 'whole drive') 'The drive was refused and the result says so.'
    Assert-That ($res.Bytes -ge 5000000 -and $res.Message -match 'Recovery programs can') ('Result: {0}' -f $res.Message)
    # 4b. The picked folder itself is a junction (a game moved to another drive): only the link goes.
    cmd /c mklink /J "$tmp\toplink" "$tmp\keep" | Out-Null
    $res2=Invoke-YumShred -Paths @("$tmp\toplink")
    Assert-That (-not (Test-Path "$tmp\toplink")) ('The picked link is removed: {0}' -f $res2.Message)
    Assert-That ((Test-Path "$tmp\keep\k.txt") -and (Get-Content "$tmp\keep\k.txt") -eq 'keep me') 'A picked junction is never followed: its target stays.'
    $k=Get-YumShredDriveKind -Path $tmp; Assert-That ($k -in 'SSD','HDD','') ('Drive kind: {0}' -f $k)
    if($k -eq 'SSD'){ Assert-That ($res.Ssd -and $res.Message -match 'SSD') 'SSD limits are explained.' }

    # 4c. 5.29.3 (Q-052): a file with a second name. One name picked: the file stays whole under the other one, and that is said.
    $body='the person''s contract '*400; [IO.File]::WriteAllText("$tmp\one.txt",$body); [IO.File]::WriteAllText("$tmp\keep\copy.txt",$body)
    New-Item -ItemType HardLink -Path "$tmp\keep\second.txt" -Value "$tmp\one.txt" | Out-Null; (Get-Item "$tmp\one.txt").IsReadOnly=$true
    $n=Get-YumShredNames -Path "$tmp\one.txt"; $long=(Get-Item "$tmp\keep").FullName
    Assert-That ($n.Count -eq 2 -and @($n.Others).Count -eq 1 -and @($n.Others)[0] -like '*\keep\second.txt') ('Both names are found: {0} / {1}' -f $n.Count,(@($n.Others) -join ', '))
    Assert-That ((Get-YumShredNames -Path "$tmp\keep\copy.txt").Count -eq 1 -and @((Get-YumShredNames -Path "$tmp\keep\copy.txt").Others).Count -eq 0 -and (Get-YumShredNames -Path "$tmp\nothing.txt").Count -eq 0) 'An ordinary copy has one name; a missing file has none.'
    $r3=Invoke-YumShred -Paths @("$tmp\one.txt")
    Assert-That (-not (Test-Path "$tmp\one.txt") -and [IO.File]::ReadAllText("$tmp\keep\second.txt") -ceq $body -and [IO.File]::ReadAllText("$tmp\keep\copy.txt") -ceq $body) 'The picked name is gone, the file is whole under the other one.'
    Assert-That ((Get-Item "$tmp\keep\second.txt").IsReadOnly) 'It is still read-only there.'
    Assert-That ($r3.Shredded -eq 0 -and $r3.Kept -eq 1 -and $r3.Failed -eq 0 -and $r3.Message -match '^Not shredded: 1 file that also has another name.*second\.txt' -and $r3.Message -notmatch 'Recovery programs can') ('The result says so: {0}' -f $r3.Message)
    # The last name: now it is an ordinary file and is really overwritten.
    $r4=Invoke-YumShred -Paths @("$tmp\keep\second.txt"); Assert-That ($r4.Shredded -eq 1 -and $r4.Kept -eq 0 -and $r4.Bytes -eq $body.Length -and -not (Test-Path "$tmp\keep\second.txt")) ('Its last name: shredded: {0}' -f $r4.Message)
    # Both names picked at once: the file is shredded, and counted once per name.
    [IO.File]::WriteAllText("$tmp\one.txt",$body); New-Item -ItemType HardLink -Path "$tmp\two.txt" -Value "$tmp\one.txt" | Out-Null
    $r5=Invoke-YumShred -Paths @("$tmp\one.txt","$tmp\two.txt"); Assert-That ($r5.Shredded -eq 2 -and $r5.Kept -eq 0 -and $r5.Bytes -eq $body.Length -and $r5.Message -notmatch 'another name') ('Both names picked: {0}' -f $r5.Message)
    # The same when Windows cannot list the names: the file is known by its number, not by its names.
    $real=${function:Get-YumShredNames}; function Get-YumShredNames { param([string]$Path) $x=& $real -Path $Path; $x.Others=[string[]]@(); return $x }
    [IO.File]::WriteAllText("$tmp\one.txt",$body); New-Item -ItemType HardLink -Path "$tmp\two.txt" -Value "$tmp\one.txt" | Out-Null
    $c=Get-YumShredCount -Paths @("$tmp\one.txt","$tmp\two.txt"); Assert-That ($c.Kept -eq 0 -and $c.Files -eq 2) 'Names unknown, both picked: the question keeps quiet.'
    $c=Get-YumShredCount -Paths @("$tmp\one.txt"); Assert-That ($c.Kept -eq 1 -and $c.KeptAt -eq '') ('Names unknown, one picked: said, without a place. {0} {1} [{2}]' -f $c.Files,$c.Kept,$c.KeptAt)
    $r7=Invoke-YumShred -Paths @("$tmp\one.txt","$tmp\two.txt"); Assert-That ($r7.Shredded -eq 2 -and $r7.Kept -eq 0 -and $r7.Message -notmatch 'another name') ('Names unknown, both picked: shredded, and nothing else is said: {0}' -f $r7.Message)
    # Windows does not say how many names: the file is left alone, and that is said before and after.
    function Get-YumShredNames { param([string]$Path) [pscustomobject]@{Count=0;Others=[string[]]@();Id=''} }
    [IO.File]::WriteAllText("$tmp\one.txt",$body); $c=Get-YumShredCount -Paths @("$tmp\one.txt"); $r8=Invoke-YumShred -Paths @("$tmp\one.txt")
    Assert-That ($c.Unknown -eq 1 -and $r8.Failed -eq 1 -and $r8.Shredded -eq 0 -and $r8.Message -match 'Windows does not say' -and [IO.File]::ReadAllText("$tmp\one.txt") -ceq $body) ('Not known: not touched. {0}' -f $r8.Message)
    ${function:Get-YumShredNames}=$real; Remove-Item "$tmp\one.txt"
    # Kept compressed by Windows: deleted, but said that the old content is not overwritten (proved in ShredProofTest).
    [void][IO.Directory]::CreateDirectory("$tmp\pack"); [void](& "$env:SystemRoot\System32\compact.exe" /c "$tmp\pack"); [IO.File]::WriteAllText("$tmp\pack\p.txt",$body); [IO.File]::WriteAllText("$tmp\one.txt",$body)
    if([int][IO.File]::GetAttributes("$tmp\pack\p.txt") -band 0x800){
        $c=Get-YumShredCount -Paths @("$tmp\pack"); Assert-That ($c.Files -eq 1 -and $c.Packed -eq 1) 'Counting notices it.'
        $q=Get-YumShredQuestion -Paths @("$tmp\pack") -Found $c; Assert-That ($q -match '1 of them is compressed by Windows' -and $q -match 'recovery program may find it' -and $q -notmatch 'only random data') ('The question says it: {0}' -f $q)
        $rp=Invoke-YumShred -Paths @("$tmp\pack"); Assert-That ($rp.Shredded -eq 1 -and $rp.Packed -eq 1 -and $rp.Message -match '^NOT overwritten: 1 file that Windows' -and $rp.Message -notmatch 'Recovery programs can|Nothing was shredded' -and -not (Test-Path "$tmp\pack")) ('The result says it: {0}' -f $rp.Message)
        [void][IO.Directory]::CreateDirectory("$tmp\pack"); [void](& "$env:SystemRoot\System32\compact.exe" /c "$tmp\pack"); [IO.File]::WriteAllText("$tmp\pack\p.txt",$body)
        $rp=Invoke-YumShred -Paths @("$tmp\pack","$tmp\one.txt"); Assert-That ($rp.Shredded -eq 2 -and $rp.Packed -eq 1 -and $rp.Message -match 'NOT overwritten: 1 file.*Shredded 1 file \(.*Recovery programs can''t bring it back') ('Both kinds: {0}' -f $rp.Message)
    }else{ Write-Output 'ShredderTest: this drive keeps nothing compressed; that part was not checked.' }
    foreach($n in 1,3){ foreach($d in $true,$false){ Assert-That ((Get-YumShredPackedText -Count $n -Ssd $false -Done:$d) -match ('\b{0} (file|of them).*Wipe free space' -f $n) -and (Get-YumShredPackedText -Count $n -Ssd $true -Done:$d) -notmatch 'Wipe') 'The way on fits the drive.' } }
    if(Test-Path "$tmp\one.txt"){ Remove-Item "$tmp\one.txt" }
    # The question itself. "Only random data" is said only when it is true for every file (QA, 22 Dec 2026).
    $plain=@{Files=2;Bytes=10L;CloudOnly=0;Kept=0;KeptAt='';Unknown=0;Closed=0;ClosedAt='';Packed=0;Ssd=$false}
    Assert-That ((Get-YumShredQuestion -Paths @('D:\a.txt') -Found ([pscustomobject]$plain)) -match 'only random data') 'Every file is overwritten: said.'
    foreach($k in 'Packed','CloudOnly','Kept','Unknown','Closed'){ $one=$plain.Clone(); $one[$k]=1; Assert-That ((Get-YumShredQuestion -Paths @('D:\a.txt') -Found ([pscustomobject]$one)) -notmatch 'random data') ('One file with {0}: not said for all.' -f $k) }
    $q=Get-YumShredQuestion -Paths @('D:\a.txt') -Found ([pscustomobject]@{Files=3;Bytes=10L;CloudOnly=1;Kept=1;KeptAt='D:\b.txt';Unknown=1}) -Refused @('  -  x')
    foreach($w in '^Shred 3 files','D:\\a\.txt','stored online only','D:\\b\.txt','1 of them stays as it is','never shreds these','There is no way back'){ Assert-That ($q -match $w) ("The question says: $w") }
    $q=Get-YumShredQuestion -Paths @('D:\a.txt') -Found ([pscustomobject]@{Files=1;Bytes=10L;CloudOnly=0;Kept=0;KeptAt='';Unknown=0}); Assert-That ($q -match '^Shred 1 file \(' -and $q -notmatch 'of them|Skipped') 'An ordinary file: nothing extra.'
    # The whole way in the window: counted in the background, asked, then shredded - and nothing at all after Cancel.
    Add-Type -AssemblyName PresentationFramework,WindowsBase
    Assert-That ((Get-Command Confirm-YumShred).Definition -match 'OKCancel' -and (Get-Command Confirm-YumShred).Definition -match 'MessageBoxResult\]::Cancel\) -eq') 'The question has Cancel as its default.'
    $script:Asked=@(); $script:Said=@(); $script:Answer=$false; function Confirm-YumShred { param($Text) $script:Asked+=$Text; $script:Answer }; function Show-YumMessage { param($Message,$Title,$Buttons,$Icon) $script:Said+=$Message }; function Show-YumToast { param($Text) }; function Set-YumFooter { param($Text) }
    $pump={ $end=(Get-Date).AddSeconds(40); while($script:Yum['ShredBusy'] -and (Get-Date) -lt $end){ $fr=New-Object Windows.Threading.DispatcherFrame; $tm=New-Object Windows.Threading.DispatcherTimer; $tm.Interval=[TimeSpan]::FromMilliseconds(100); $tm.Tag=$fr; $tm.Add_Tick({ param($s,$e) $s.Stop(); $s.Tag.Continue=$false }); $tm.Start(); [Windows.Threading.Dispatcher]::PushFrame($fr) }; -not $script:Yum['ShredBusy'] }
    [IO.File]::WriteAllText("$tmp\one.txt",$body); New-Item -ItemType HardLink -Path "$tmp\two.txt" -Value "$tmp\one.txt" | Out-Null
    Start-YumShredRun -Paths @("$tmp\one.txt"); Assert-That ([bool]$script:Yum['ShredBusy'] -and -not $script:Asked.Count) 'The window does not wait for the counting.'
    Assert-That (& $pump) 'Counted.'; Assert-That ($script:Asked.Count -eq 1 -and $script:Asked[0] -match 'two\.txt' -and (Test-Path "$tmp\one.txt") -and -not $script:Said.Count) 'Asked with the other name; Cancel: nothing happens.'
    $script:Answer=$true; Start-YumShredRun -Paths @("$tmp\one.txt","$tmp\two.txt"); Assert-That (& $pump) 'Shredded.'
    Assert-That ($script:Asked[1] -notmatch 'another name' -and -not (Test-Path "$tmp\one.txt") -and -not (Test-Path "$tmp\two.txt") -and $script:Said.Count -eq 1 -and $script:Said[0] -match '^Shredded 2 files') ('OK: shredded and reported: {0}' -f ($script:Said -join ' / '))
    $script:Then=0; $script:Yum['ShredBusy']=$true; Start-YumShredWork -Paths @("$tmp\none") -Command 'Not-There' -With 7 -Then { param($r,$w) $script:Then=$w; $script:Yum['ShredBusy']=$false; if($null -ne $r){ throw 'x' } }; Assert-That ((& $pump) -and $script:Then -eq 7) 'A failed run still reports back.'
    $script:Answer=$false; Invoke-YumShredAsked -Paths @("$tmp\none") -Found ([pscustomobject]@{Files=1;Bytes=1L;CloudOnly=0;Kept=0;KeptAt='';Unknown=0}); Assert-That (-not $script:Yum['ShredBusy']) 'Cancel starts nothing.'
    # 5.29.3 (Q-060): a folder Windows does not let YUMRAM look into: said before and after, never "everything is gone".
    New-Item -ItemType Directory "$tmp\mix\open","$tmp\mix\closed" | Out-Null; [IO.File]::WriteAllText("$tmp\mix\open\a.txt",$body); [IO.File]::WriteAllText("$tmp\mix\closed\secret.txt",$body)
    $user=[Security.Principal.WindowsIdentity]::GetCurrent().User; $deny=New-Object Security.AccessControl.FileSystemAccessRule($user,[Security.AccessControl.FileSystemRights]::ListDirectory,[Security.AccessControl.AccessControlType]::Deny)
    $acl=[IO.Directory]::GetAccessControl("$tmp\mix\closed"); $acl.AddAccessRule($deny); [IO.Directory]::SetAccessControl("$tmp\mix\closed",$acl)
    try{
        $c=Get-YumShredCount -Paths @("$tmp\mix"); Assert-That ($c.Files -eq 1 -and $c.Closed -eq 1 -and $c.ClosedAt -like '*\closed') 'Counting notices the closed folder.'
        $q=Get-YumShredQuestion -Paths @("$tmp\mix") -Found $c; Assert-That ($q -match 'cannot open 1 folder' -and $q -match 'will NOT be shredded') 'The question says it.'
        $r9=Invoke-YumShred -Paths @("$tmp\mix")
        Assert-That ($r9.Shredded -eq 1 -and $r9.Closed -eq 1 -and $r9.Message -match '^NOT everything was shredded: YUMRAM could not open 1 folder.*closed.*still there\. Shredded 1 file') ('The result says it first: {0}' -f $r9.Message)
        $r10=Invoke-YumShred -Paths @("$tmp\mix"); Assert-That ($r10.Shredded -eq 0 -and $r10.Message -match 'Nothing was shredded' -and $r10.Message -notmatch 'Recovery programs can') ('Nothing done: said. {0}' -f $r10.Message)
    }finally{ $acl=[IO.Directory]::GetAccessControl("$tmp\mix\closed"); [void]$acl.RemoveAccessRule($deny); [IO.Directory]::SetAccessControl("$tmp\mix\closed",$acl) }
    Assert-That ([IO.File]::ReadAllText("$tmp\mix\closed\secret.txt") -ceq $body) 'The file in it was really still there.'
    foreach($c in 1,3){ foreach($d in $true,$false){ Assert-That ((Get-YumShredClosedText -Count $c -Where 'D:\x' -Done:$d) -match ('\b{0} folder' -f $c)) 'The sentence names the count.' } }
    $r11=Invoke-YumShred -Paths @("$tmp\mix"); Assert-That ($r11.Closed -eq 0 -and $r11.Shredded -eq 1 -and $r11.Message -notmatch 'NOT everything' -and -not (Test-Path "$tmp\mix")) ('Open again: all of it goes. {0}' -f $r11.Message)
    # Open elsewhere: nothing happens to it, and it stays read-only.
    [IO.File]::WriteAllText("$tmp\one.txt",$body); New-Item -ItemType HardLink -Path "$tmp\two.txt" -Value "$tmp\one.txt" | Out-Null; (Get-Item "$tmp\one.txt").IsReadOnly=$true
    $lock=[IO.File]::Open("$tmp\one.txt",'Open','Read','Read'); try{ $r6=Invoke-YumShred -Paths @("$tmp\one.txt") }finally{ $lock.Dispose() }
    Assert-That ($r6.Failed -eq 1 -and $r6.Kept -eq 0 -and (Test-Path "$tmp\one.txt") -and (Get-Item "$tmp\one.txt").IsReadOnly) ('In use: {0}' -f $r6.Message)
    foreach($c in 1,3){ foreach($d in $true,$false){ $x=Get-YumShredKeptText -Count $c -Where 'D:\a.txt' -Done:$d; Assert-That ($x -match 'another name' -and $x -match 'D:\\a\.txt' -and $x -match "\b$c\b") 'The sentence names the count and the place.' } }
    Assert-That ((Get-YumShredKeptText -Count 1) -notmatch 'for example') 'No place known: none is named.'
    foreach($x in "$tmp\one.txt"){ (Get-Item $x).IsReadOnly=$false }

    # 5. Wiring.
    Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'UI\DiskCleanupPage.ps1')) -match 'if\(\$kept\)\{ \$more\+=.*Get-YumShredKeptText -Count \$kept -Where \$keptAt') 'The question speaks of the other name before anything happens.'
    $page=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\DiskCleanupPage.ps1')); $xaml=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\DiskCleanup.xaml'))
    Assert-That ($xaml -match 'x:Name="Shred"' -and $xaml -match 'x:Name="ShredMenu"' -and $page -match "'Shred'," -and $page -match "'ShredMenu',") 'Shred button and right-click switch are on the Disk Cleanup page.'
    Assert-That ($page -match 'There is no way back' -and $page -match 'MessageBoxResult\]::Cancel\)') 'YUMRAM always asks first, with Cancel as the default.'
    Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1')) -match 'Invoke-YumShredRequests') 'Right-click requests are picked up by the window timer.'
    $cs=[IO.File]::ReadAllText((Join-Path $repoRoot 'Launcher\YumramLauncher.cs'))
    Assert-That ($cs -match '"--shred"\) return ScanRequest\(args, exeDir, "shred-request.txt"\)') 'The launcher hands right-click shreds over.'
    Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'App\Bootstrap.ps1')) -match 'Core\\Shredder\.ps1') 'Shredder module loads.'
    $menu=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Shredder.ps1'))
    Assert-That ($menu -match "Software\\Classes\\\*\\shell\\YUMRAMShred" -and $menu -match '--shred "%1"') 'Right-click entry is per user and passes the path.'
}finally{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
Write-Host ('ShredderTest passed. Drive: {0}.' -f $(if($k){$k}else{'unknown'}))
