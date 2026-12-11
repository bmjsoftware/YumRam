#requires -Version 5.1
# 5.28.4 (GitHub #26): advanced startup inventory (Core\StartupInventory.ps1, UI\StartupPage.ps1).
#  1. Command lines -> files: quotes, environment variables, NT paths, rundll32 hosts, bare names, switches only.
#  2. Sign-in entries from fixture keys: on/off flag, policy scope, missing files, unreadable key -> Partial.
#  3. Services and drivers from a fixture Services key: start types, delayed, trigger start, turned off, svchost DLLs.
#  4. Scheduled task XML: triggers, actions (Exec / COM), account; malformed XML reported, not hidden.
#  5. Signatures: Microsoft, unsigned, missing, tampered (invalid). 64-bit registry view from a 32-bit process.
#  6. Read-only: a full scan of every category changes nothing; the code has no write calls.
#  7. The page: button, window, filters, cancel, statuses.
# 5.28.6 (GitHub #35): no step waits without a limit (catalog signatures, Program Files search, 32-bit PowerShell, WMI),
# and the full scan uses stand-in signatures, so the test takes seconds instead of running past GitHub's 120 s limit.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'Core\StartupInventory.ps1')
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
function Note([string]$Text){ Write-Host ('  '+$Text) }
$win=[Environment]::GetFolderPath('Windows')

# 1. Command lines.
$cases=@(
    @('"C:\Program Files\Some App\app.exe" --tray','C:\Program Files\Some App\app.exe'),
    @('C:\Program Files\Some App\app.exe -minimized','C:\Program Files\Some App\app.exe'),
    @('%SystemRoot%\system32\svchost.exe -k netsvcs',(Join-Path $win 'system32\svchost.exe')),
    @('rundll32.exe "C:\Tools\helper.dll",Start','C:\Tools\helper.dll'),
    @('C:\Windows\System32\rundll32.exe C:\Tools\other.dll,#1','C:\Tools\other.dll'),
    @('regsvr32 /s C:\Tools\reg.dll','C:\Tools\reg.dll'),
    @('\SystemRoot\System32\drivers\fake.sys',(Join-Path $win 'System32\drivers\fake.sys')),
    @('\??\C:\Drivers\fake.sys','C:\Drivers\fake.sys'),
    @('System32\drivers\fake2.sys',(Join-Path $win 'System32\drivers\fake2.sys')),
    @('/UserInstall',''),
    @('explorer.exe',(Join-Path $win 'explorer.exe'))
)
foreach($c in $cases){ $got=Resolve-YumAutostartFile -Command $c[0]; Assert-That ($got -ieq $c[1]) ("Resolve '{0}' -> '{1}' (expected '{2}')" -f $c[0],$got,$c[1]) }
Note 'Command lines: OK'

$base='Software\YumInvTest-'+[guid]::NewGuid().ToString('N').Substring(0,8)
$hk=[Microsoft.Win32.Registry]::CurrentUser
$box=Join-Path $env:TEMP ('yum-inv-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $box -Force | Out-Null
try{
    # 2. Sign-in entries.
    $unsigned=Join-Path $box 'unsigned tool.ps1'; [IO.File]::WriteAllText($unsigned,'Write-Output 1')
    $run=$hk.CreateSubKey("$base\Run")
    $run.SetValue('Yum Notepad',('"{0}" /x' -f (Join-Path $win 'System32\notepad.exe')))
    $run.SetValue('Yum Missing','"C:\No Such Folder\gone.exe" --start')
    $run.SetValue('Yum EnvVar','%SystemRoot%\System32\cmd.exe /c exit',[Microsoft.Win32.RegistryValueKind]::ExpandString)
    $run.SetValue('Yum Unsigned',('powershell.exe -File "{0}"' -f $unsigned)); $run.SetValue('Yum Script',('"{0}"' -f $unsigned)); $run.Close()
    $ap=$hk.CreateSubKey("$base\Approved"); $ap.SetValue('Yum Notepad',[byte[]](3,0,0,0,0,0,0,0,0,0,0,0),[Microsoft.Win32.RegistryValueKind]::Binary); $ap.SetValue('Yum Missing',[byte[]](2,0,0,0,0,0,0,0,0,0,0,0),[Microsoft.Win32.RegistryValueKind]::Binary); $ap.Close()
    $pol=$hk.CreateSubKey("$base\PolicyRun"); $pol.SetValue('Yum Policy',(Join-Path $win 'System32\notepad.exe')); $pol.Close()
    $lock=$hk.CreateSubKey("$base\Locked"); $lock.SetValue('x','y'); $lock.Close()
    $me=[Security.Principal.WindowsIdentity]::GetCurrent().User
    $lk=$hk.OpenSubKey("$base\Locked",[Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,[Security.AccessControl.RegistryRights]::ChangePermissions -bor [Security.AccessControl.RegistryRights]::ReadPermissions)
    $acl=$lk.GetAccessControl(); $acl.AddAccessRule((New-Object Security.AccessControl.RegistryAccessRule($me,[Security.AccessControl.RegistryRights]::ReadKey,'Deny'))); $lk.SetAccessControl($acl); $lk.Close()
    $sf=Join-Path $box 'Startup'; New-Item -ItemType Directory -Path $sf -Force | Out-Null
    $sh=New-Object -ComObject WScript.Shell; $l=$sh.CreateShortcut((Join-Path $sf 'Yum Shortcut.lnk')); $l.TargetPath=(Join-Path $win 'System32\notepad.exe'); $l.Arguments='/a'; $l.Save()
    [IO.File]::WriteAllText((Join-Path $sf 'desktop.ini'),'[x]')
    $keys=@(@{Hive='HKCU';Path="$base\Run";Scope='This account';Approved="$base\Approved";Why='starts when you sign in'},@{Hive='HKCU';Path="$base\PolicyRun";Scope='This account (policy)';Approved='';Why='started by a policy at sign-in'},@{Hive='HKCU';Path="$base\Locked";Scope='This account';Approved='';Why='x'})
    $r=Get-YumInventoryLogon -RunKeys $keys -StartupFolders @(@{Path=$sf;Scope='This account';Hive='HKCU'}) -ActiveSetupPath ''
    Assert-That ($r.Status -eq 'Partial' -and $r.Message -match 'could not be read') ('An unreadable key makes the category Partial: '+$r.Status+' '+$r.Message)
    Add-YumInventoryFileInfo -Rows $r.Rows
    $by=@{}; foreach($x in $r.Rows){ $by[[string]$x.Name]=$x }
    Assert-That (-not $by['Yum Notepad'].Enabled -and $by['Yum Missing'].Enabled) 'Task Manager''s on/off flag is read (odd first byte = off).'
    # 5.28.6 (GitHub #35): notepad.exe is signed through Windows' catalog, which a freshly started PC (a GitHub runner)
    # may not answer for a while. Windows' own answer is waited for (at most 15 s); only if Windows itself never says
    # Valid is this live check skipped - the mapping is checked with stand-in signatures below either way.
    $np=$by['Yum Notepad']; $npFile=Join-Path $win 'System32\notepad.exe'; $raw=[string](Get-AuthenticodeSignature -LiteralPath $npFile).Status
    $wait=[Diagnostics.Stopwatch]::StartNew()
    while($np.Signature -ne 'Valid' -and $raw -ne 'Valid' -and $wait.Elapsed.TotalSeconds -lt 15){ Start-Sleep -Milliseconds 1500; $raw=[string](Get-AuthenticodeSignature -LiteralPath $npFile).Status }
    if($np.Signature -ne 'Valid' -and $raw -eq 'Valid'){ Add-YumInventoryFileInfo -Rows @($np) }
    if($np.Signature -eq 'Valid' -or $raw -eq 'Valid'){ Assert-That ($np.Signature -eq 'Valid' -and $np.Microsoft) ('A Microsoft file is Valid and Microsoft: '+$np.Signature) }
    else{ Note ('Live Microsoft signature skipped: Windows'' signature catalog did not answer for notepad.exe in 15 s ({0}).' -f $raw) }
    Assert-That ($by['Yum Missing'].Signature -eq 'File missing' -and $by['Yum Missing'].File -eq 'C:\No Such Folder\gone.exe') 'A missing file is reported as missing.'
    Assert-That ($by['Yum EnvVar'].Command -match '%SystemRoot%' -and $by['Yum EnvVar'].File -ieq (Join-Path $win 'System32\cmd.exe')) 'The command keeps its variables as written; the file is resolved.'
    Assert-That ($by['Yum Script'].Signature -eq 'Unsigned' -and -not $by['Yum Script'].Microsoft) ('An unsigned script is Unsigned: '+$by['Yum Script'].Signature)
    Assert-That ($by['Yum Policy'].Scope -eq 'This account (policy)') 'Policy entries say so.'
    Assert-That ($by.ContainsKey('Yum Shortcut.lnk') -and $by['Yum Shortcut.lnk'].File -ieq (Join-Path $win 'System32\notepad.exe') -and $by['Yum Shortcut.lnk'].Command -match '/a' -and -not $by.ContainsKey('desktop.ini')) 'Startup-folder shortcuts are followed (target and arguments); desktop.ini is skipped.'
    # 5.28.6 (GitHub #35): Windows' answers mapped to the list's words, from stand-in signatures (same result on every PC).
    $fake=@{}; foreach($n in 'ms','maker','tampered','plain'){ $fake[$n]=Join-Path $box "$n.exe"; [IO.File]::WriteAllText($fake[$n],'x') }
    function Get-AuthenticodeSignature { [CmdletBinding()] param([Parameter(Mandatory=$true)][string]$LiteralPath)
        switch([IO.Path]::GetFileNameWithoutExtension($LiteralPath)){
            'ms'{ [pscustomobject]@{Status='Valid';SignerCertificate=[pscustomobject]@{Subject='CN=Microsoft Windows, O=Microsoft Corporation, L=Redmond, S=Washington, C=US'}} }
            'maker'{ [pscustomobject]@{Status='Valid';SignerCertificate=[pscustomobject]@{Subject='CN=Some Maker Ltd, O=Some Maker Ltd, C=GB'}} }
            'tampered'{ [pscustomobject]@{Status='HashMismatch';SignerCertificate=[pscustomobject]@{Subject='CN=Some Maker Ltd, O=Some Maker Ltd, C=GB'}} }
            default{ [pscustomobject]@{Status='NotSigned';SignerCertificate=$null} } } }
    try{
        $fr=@(foreach($n in 'ms','maker','tampered','plain'){ New-YumAutostartRow -Category 'Logon' -Name $n -Command ('"{0}"' -f $fake[$n]) -Source 'x' -Scope 'x' -Trigger 'x' })
        Add-YumInventoryFileInfo -Rows $fr
    }finally{ Remove-Item -LiteralPath Function:\Get-AuthenticodeSignature -ErrorAction SilentlyContinue }
    Assert-That ($fr[0].Signature -eq 'Valid' -and $fr[0].Microsoft -and $fr[0].Publisher -eq 'Microsoft Windows') ('Signed by Microsoft: Valid, Microsoft, publisher named: '+$fr[0].Signature+' '+$fr[0].Publisher)
    Assert-That ($fr[1].Signature -eq 'Valid' -and -not $fr[1].Microsoft -and $fr[1].Publisher -eq 'Some Maker Ltd') ('Signed by another maker: Valid, not Microsoft: '+$fr[1].Publisher)
    Assert-That ($fr[2].Signature -eq 'Invalid (HashMismatch)' -and -not $fr[2].Microsoft) ('A changed file is Invalid with the reason: '+$fr[2].Signature)
    Assert-That ($fr[3].Signature -eq 'Unsigned' -and -not $fr[3].Microsoft) ('No signature: Unsigned: '+$fr[3].Signature)
    # Other accounts: only those signed in now (loaded under HKEY_USERS); YUMRAM never loads another account's registry.
    $oth=@(Get-YumInventoryOtherAccountKeys); $o=Open-YumInventoryKey -Hive 'HKU' -Path '.DEFAULT'
    Assert-That ($null -ne $o.Key -and @($oth | Where-Object { $_.Hive -ne 'HKU' -or $_.Path -notmatch '^S-1-5-21-' }).Count -eq 0) 'Other signed-in accounts are read from HKEY_USERS only.'
    $o.Key.Close()
    Note ('Sign-in entries: OK ({0} other signed-in account key(s))' -f $oth.Count)

    # 3. Services and drivers.
    $sv="$base\Services"
    $mk={ param([string]$N,[int]$Type,[int]$Start,[string]$Img,[hashtable]$More=@{}) $k=$hk.CreateSubKey("$sv\$N"); $k.SetValue('Type',$Type,'DWord'); $k.SetValue('Start',$Start,'DWord'); if($Img){ $k.SetValue('ImagePath',$Img,'ExpandString') }; foreach($m in $More.Keys){ $k.SetValue($m,$More[$m]) }; $k.Close() }
    & $mk 'SvcAuto' 0x10 2 ('"{0}" -service' -f (Join-Path $win 'System32\notepad.exe')) @{ObjectName='LocalSystem';DisplayName='Yum Auto'}
    & $mk 'SvcDelayed' 0x10 2 (Join-Path $win 'System32\notepad.exe') @{DelayedAutostart=1}
    & $mk 'SvcTrig' 0x10 3 (Join-Path $win 'System32\notepad.exe'); $t=$hk.CreateSubKey("$sv\SvcTrig\TriggerInfo\0"); $t.SetValue('Type',1,'DWord'); $t.Close()
    & $mk 'SvcManual' 0x10 3 (Join-Path $win 'System32\notepad.exe')
    & $mk 'SvcOff' 0x10 4 (Join-Path $win 'System32\notepad.exe')
    & $mk 'SvcShared' 0x20 2 '%SystemRoot%\System32\svchost.exe -k netsvcs' @{ObjectName='NT AUTHORITY\LocalService'}; $p=$hk.CreateSubKey("$sv\SvcShared\Parameters"); $p.SetValue('ServiceDll','%SystemRoot%\System32\shell32.dll','ExpandString'); $p.Close()
    & $mk 'DrvBoot' 1 0 '\SystemRoot\System32\drivers\null.sys'
    & $mk 'DrvOff' 1 4 'System32\drivers\x.sys'
    & $mk 'DrvNoPath' 1 1 ''
    $s=Get-YumInventoryServices -Kind Services -Hive HKCU -ServicesPath $sv -Running @{SvcAuto=$true}
    $sb=@{}; foreach($x in $s.Rows){ $sb[([string]$x.Source -split '\\')[-1]]=$x }
    Assert-That ($s.Status -eq 'Complete' -and @($s.Rows).Count -eq 5) ('Services: auto, delayed, trigger, off and shared are listed; manual without a trigger is not ('+@($s.Rows).Count+')')
    Assert-That ($sb['SvcAuto'].Name -eq 'Yum Auto (SvcAuto)' -and $sb['SvcAuto'].Extra -match 'running now' -and $sb['SvcAuto'].Account -eq 'LocalSystem' -and $sb['SvcAuto'].File -ieq (Join-Path $win 'System32\notepad.exe')) 'An automatic service: name, account, file, running.'
    Assert-That ($sb['SvcDelayed'].Trigger -match 'shortly after' -and $sb['SvcTrig'].Trigger -match 'trigger' -and -not $sb['SvcOff'].Enabled -and $sb['SvcOff'].Trigger -match 'turned off') 'Delayed, trigger-start and turned-off services say so.'
    Assert-That ($sb['SvcShared'].File -ieq (Join-Path $win 'System32\shell32.dll') -and $sb['SvcShared'].Extra -match 'svchost') 'A shared service shows its DLL, not svchost.'
    $d=Get-YumInventoryServices -Kind Drivers -Hive HKCU -ServicesPath $sv -Running @{}
    $db=@{}; foreach($x in $d.Rows){ $db[([string]$x.Source -split '\\')[-1]]=$x }
    Assert-That (@($d.Rows).Count -eq 2 -and $db['DrvBoot'].File -ieq (Join-Path $win 'System32\drivers\null.sys') -and $db['DrvBoot'].Trigger -match 'boots' -and $db['DrvNoPath'].File -ieq (Join-Path $win 'System32\drivers\DrvNoPath.sys')) 'Drivers: boot and system drivers with their files; turned-off drivers are left out.'
    Note 'Services and drivers: OK'
}finally{
    try{ $lk=$hk.OpenSubKey("$base\Locked",[Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,[Security.AccessControl.RegistryRights]::ChangePermissions -bor [Security.AccessControl.RegistryRights]::ReadPermissions); if($lk){ $acl=$lk.GetAccessControl(); foreach($rule in @($acl.GetAccessRules($true,$false,[Security.Principal.SecurityIdentifier]))){ if($rule.AccessControlType -eq 'Deny'){ [void]$acl.RemoveAccessRule($rule) } }; $lk.SetAccessControl($acl); $lk.Close() } }catch{}
    try{ $hk.DeleteSubKeyTree($base,$false) }catch{ Write-Host "  (cleanup: $($_.Exception.Message))" }
    Remove-Item -LiteralPath $box -Recurse -Force -ErrorAction SilentlyContinue
}

# 4. Scheduled task XML.
$ns='http://schemas.microsoft.com/windows/2004/02/mit/task'
$xml=@"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="$ns">
  <Triggers><LogonTrigger><Enabled>true</Enabled><UserId>PC\Sam</UserId></LogonTrigger><BootTrigger><Repetition><Interval>PT1H</Interval></Repetition></BootTrigger><IdleTrigger><Enabled>false</Enabled></IdleTrigger></Triggers>
  <Principals><Principal id="Author"><UserId>S-1-5-18</UserId><RunLevel>HighestAvailable</RunLevel></Principal></Principals>
  <Actions Context="Author"><Exec><Command>C:\Program Files\Tool Dir\tool.exe</Command><Arguments>--quiet "%TEMP%\x y"</Arguments></Exec><ComHandler><ClassId>{00000000-0000-0000-0000-000000000000}</ClassId></ComHandler></Actions>
</Task>
"@
$tx=ConvertFrom-YumTaskXml -Xml $xml
Assert-That (@($tx.Triggers).Count -eq 2 -and $tx.Triggers[0] -match 'PC\\Sam' -and $tx.Triggers[1] -match 'Windows starts.*every PT1H') ('Triggers: '+(@($tx.Triggers) -join ' | '))
Assert-That (@($tx.Actions).Count -eq 2 -and $tx.Actions[0].File -eq 'C:\Program Files\Tool Dir\tool.exe' -and $tx.Actions[0].Command -match '^"C:\\Program Files\\Tool Dir\\tool.exe" --quiet' -and $tx.Actions[1].Command -match 'COM handler') 'Actions: a program path with spaces and its arguments; a COM handler.'
Assert-That ($tx.Account -eq 'SYSTEM' -and $tx.Highest) 'Account and highest rights.'
$bad=$false; try{ [void](ConvertFrom-YumTaskXml -Xml '<Task><Actions>') }catch{ $bad=$true }; Assert-That $bad 'Malformed task XML is refused.'
$tr=Get-YumInventoryTasks -Tasks @([pscustomobject]@{Path='\Yum\Good';Enabled=$false;Xml=$xml},[pscustomobject]@{Path='\Yum\Broken';Enabled=$true;Xml='<Task><oops'})
Assert-That ($tr.Status -eq 'Partial' -and @($tr.Rows | Where-Object { $_.Name -eq '\Yum\Broken' -and $_.Trigger -match 'could not be read' }).Count -eq 1) 'A broken task is listed as unreadable and the category is Partial - not hidden.'
Assert-That (@($tr.Rows | Where-Object { $_.Name -eq '\Yum\Good' -and -not $_.Enabled -and $_.Scope -eq 'Machine' }).Count -eq 2) 'A turned-off task: one row per action, off, machine scope.'
Note 'Scheduled tasks: OK'

# 5. Signatures: tampered file is Invalid; 64-bit view from a 32-bit PowerShell.
# 5.28.6 (GitHub #35): programs that carry their own signature on most PCs (and on GitHub's) are tried first; the
# Program Files search after them stops after 15 s, so a slow disk or signature check cannot run past the time limit.
$signed=$null; $look=[Diagnostics.Stopwatch]::StartNew()
$known=@((Join-Path ([string]$env:ProgramFiles) 'PowerShell\7\pwsh.exe'),(Join-Path ([string]${env:ProgramFiles(x86)}) 'Microsoft\EdgeUpdate\MicrosoftEdgeUpdate.exe'),(Join-Path ([string]${env:ProgramFiles(x86)}) 'Microsoft\Edge\Application\msedge.exe'),(Join-Path ([string]$env:ProgramFiles) 'Git\cmd\git.exe'))
foreach($f in @($known | Where-Object { [IO.File]::Exists($_) })){
    if($look.Elapsed.TotalSeconds -gt 15){ break }
    try{ $sg=Get-AuthenticodeSignature -LiteralPath $f; if($sg.Status -eq 'Valid' -and [string]$sg.SignatureType -eq 'Authenticode'){ $signed=$f; break } }catch{}
}
foreach($dir in @($env:ProgramFiles,${env:ProgramFiles(x86)} | Where-Object { $_ })){
    if($signed -or $look.Elapsed.TotalSeconds -gt 15){ break }
    foreach($f in @(Get-ChildItem -LiteralPath $dir -Filter '*.exe' -Recurse -Depth 2 -ErrorAction SilentlyContinue | Where-Object { $_.Length -lt 4MB -and $_.Length -gt 64KB } | Select-Object -First 40)){
        if($look.Elapsed.TotalSeconds -gt 15){ break }
        try{ $sg=Get-AuthenticodeSignature -LiteralPath $f.FullName; if($sg.Status -eq 'Valid' -and [string]$sg.SignatureType -eq 'Authenticode'){ $signed=$f.FullName; break } }catch{}
    }
}
if($signed){
    $tmp=Join-Path $env:TEMP ('yum-inv-sig-'+[guid]::NewGuid().ToString('N')+'.exe')
    try{
        $b=[IO.File]::ReadAllBytes($signed); $b[[int]($b.Length/3)]=$b[[int]($b.Length/3)] -bxor 0xFF; [IO.File]::WriteAllBytes($tmp,$b)
        $row=New-YumAutostartRow -Category 'Logon' -Name 't' -Command ('"{0}"' -f $tmp) -Source 'x' -Scope 'x' -Trigger 'x'
        Add-YumInventoryFileInfo -Rows @($row)
        Assert-That ($row.Signature -like 'Invalid*' -and -not $row.Microsoft) ('A tampered signed file is Invalid: '+$row.Signature)
        Note ('Signatures: OK (tampered copy of {0})' -f [IO.Path]::GetFileName($signed))
    }finally{ Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
} else { Note ('Signatures: no embedded-signed program found to tamper with in {0:N0} s; Valid/Unsigned/missing were checked above' -f $look.Elapsed.TotalSeconds) }
$ps32=Join-Path $win 'SysWOW64\WindowsPowerShell\v1.0\powershell.exe'
if([Environment]::Is64BitOperatingSystem -and [IO.File]::Exists($ps32)){
    # 5.28.6 (GitHub #35): the 32-bit PowerShell gets 60 s, then is stopped (it was waited for without a limit).
    $cmd32=". '$(Join-Path $repoRoot 'Core\StartupInventory.ps1')'; `$o=Open-YumInventoryKey -Hive HKLM -Path 'SOFTWARE\Microsoft\Windows\CurrentVersion'; `$o.Key.GetValue('ProgramFilesDir'); [Environment]::Is64BitProcess"
    $out32=Join-Path $env:TEMP ('yum-inv-32-'+[guid]::NewGuid().ToString('N')+'.txt')
    try{
        $p32=Start-Process -FilePath $ps32 -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-EncodedCommand',[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmd32))) -RedirectStandardOutput $out32 -WindowStyle Hidden -PassThru
        if($p32.WaitForExit(60000)){
            $out=@([IO.File]::ReadAllLines($out32) | Where-Object { $_ })
            Assert-That ($out.Count -ge 2 -and [string]$out[0] -eq [Environment]::GetEnvironmentVariable('ProgramW6432') -and [string]$out[1] -eq 'False') ('The 64-bit registry is read even from 32-bit PowerShell: '+($out -join ' | '))
            Note '64-bit registry view: OK'
        } else { try{ $p32.Kill() }catch{}; Note '64-bit registry view skipped: 32-bit PowerShell did not finish in 60 s' }
    }finally{ Remove-Item -LiteralPath $out32 -Force -ErrorAction SilentlyContinue }
}

# 6. Read-only: a full scan changes nothing.
function Get-YumTestSnapshot {
    $sb=New-Object Text.StringBuilder
    foreach($p in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run','HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run','HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run','HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder'){
        try{ $k=Get-Item -LiteralPath $p -ErrorAction Stop; foreach($n in @($k.GetValueNames() | Sort-Object)){ $v=$k.GetValue($n); [void]$sb.AppendLine(('{0}|{1}|{2}' -f $p,$n,$(if($v -is [byte[]]){[BitConverter]::ToString($v)}else{[string]$v}))) } }catch{}
    }
    $svc=[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Services')
    foreach($n in @($svc.GetSubKeyNames() | Sort-Object)){ try{ $k=$svc.OpenSubKey($n); if($k){ [void]$sb.AppendLine(('svc|{0}|{1}|{2}' -f $n,$k.GetValue('Start'),$k.GetValue('ImagePath',$null,'DoNotExpandEnvironmentNames'))); $k.Close() } }catch{} }
    $svc.Close()
    try{ $s=New-Object -ComObject Schedule.Service; $s.Connect(); $st=New-Object Collections.Stack; $st.Push($s.GetFolder('\')); while($st.Count){ $f=$st.Pop(); try{ foreach($t in @($f.GetTasks(1))){ [void]$sb.AppendLine(('task|{0}|{1}|{2}' -f $t.Path,$t.Enabled,$t.Definition.RegistrationInfo.Date)) } }catch{}; try{ foreach($g in @($f.GetFolders(0))){ $st.Push($g) } }catch{} } }catch{}
    return $sb.ToString()
}
# 5.28.6 (GitHub #35): the full scan reads every real category, but file signatures come from a stand-in: checking
# ~600 Windows files through the signature catalog took most of this test's time and ran past GitHub's 120 s limit
# (real signatures are checked above). WMI gets a 20 s limit (the code treats a timeout as a Partial category).
function Get-AuthenticodeSignature { [CmdletBinding()] param([Parameter(Mandatory=$true)][string]$LiteralPath) [pscustomobject]@{Status='Valid';SignerCertificate=[pscustomobject]@{Subject='CN=Stand-in, O=Stand-in'}} }
function Get-CimInstance { [CmdletBinding()] param([string]$Namespace,[string]$ClassName) CimCmdlets\Get-CimInstance -Namespace $Namespace -ClassName $ClassName -OperationTimeoutSec 20 }
# Windows or another program can change a task or a service while the scan runs (a fresh GitHub PC often does): the
# changed lines are shown and the scan is repeated once; a scan that writes something fails both times.
$scanSw=[Diagnostics.Stopwatch]::StartNew(); $scans=0; $diff=@()
try{
    do{
        $scans++
        $before=Get-YumTestSnapshot
        $all=@(Get-YumAutostartInventory)
        $after=Get-YumTestSnapshot
        $diff=@(Compare-Object @($before -split "`r?`n") @($after -split "`r?`n") | ForEach-Object { '{0} {1}' -f $_.SideIndicator,$_.InputObject })
        if($diff.Count -and $scans -lt 2){ Note ('Something changed during scan {0}; scanning again: {1}' -f $scans,(($diff | Select-Object -First 6) -join ' | ')) }
    }while($diff.Count -and $scans -lt 2)
}finally{ Remove-Item -LiteralPath Function:\Get-AuthenticodeSignature,Function:\Get-CimInstance -ErrorAction SilentlyContinue }
Assert-That ($diff.Count -eq 0) ('A full inventory scan changed the registry, a service or a task: '+(($diff | Select-Object -First 10) -join ' | '))
Note ('Full scan: {0} pass(es) in {1:N1} s' -f $scans,$scanSw.Elapsed.TotalSeconds)
Assert-That (@($all).Count -eq $script:YumInventoryCategories.Count) 'Every category reports back.'
foreach($r in $all){ Assert-That ([string]$r.Status -in 'Complete','Partial','AccessDenied','Unsupported') ('Status of {0}: {1}' -f $r.Category,$r.Status); Note ('{0,-9} {1,-9} {2,4} entries {3}' -f $r.Category,$r.Status,@($r.Rows).Count,$r.Message) }
Assert-That (@($all | Where-Object { $_.Category -eq 'Services' }).Rows.Count -gt 20 -and @($all | Where-Object { $_.Category -eq 'Drivers' }).Rows.Count -gt 20) 'Real services and drivers are found.'
$code=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\StartupInventory.ps1'))
foreach($w in 'SetValue','DeleteSubKey','DeleteValue','CreateSubKey','OpenSubKey\([^)]*\$true','Set-Item','Remove-Item','New-Item','Set-Service','Stop-Service','Start-Service','sc\.exe','schtasks','RegisterTaskDefinition','DeleteTask','Disable-ScheduledTask','Unregister-ScheduledTask','\.Stop\(\)'){
    Assert-That ($code -notmatch $w) "Core\StartupInventory.ps1 must not write: $w"
}
Note 'Read-only: OK'

# 7. The page.
$pg=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\StartupPage.ps1'))
$sx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Startup.xaml'))
$ix=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\StartupInventory.xaml'))
$boot=[IO.File]::ReadAllText((Join-Path $repoRoot 'App\Bootstrap.ps1'))
Assert-That ($sx -match 'x:Name="Inventory"' -and $pg -match 'Show-YumStartupInventory' -and $boot -match 'Core\\StartupInventory\.ps1') 'The Startup page opens the inventory; the module is loaded.'
$inv=$pg.Substring($pg.IndexOf('function Update-YumInventoryCategoryBox'))
foreach($w in 'Set-YumStartupAppEnabled','Set-YumStartupDelay','Set-Service','Stop-Service','Remove-Item','Set-ItemProperty','Remove-ItemProperty','Unregister-ScheduledTask','Disable-ScheduledTask'){ Assert-That ($inv -notmatch $w) "The inventory window must not change anything: $w" }
Assert-That ($inv -match 'BeginStop' -and $inv -match 'Add_Closed' -and $inv -match "'Partial'" -and $inv -match 'not read yet' -and $inv -match 'not because nothing is there') 'Cancel, stop on close, and plain statuses (partial, not read yet, access denied).'
Assert-That ($ix -match 'x:Name="HideMicrosoft"[^>]*IsChecked="True"' -and $ix -match 'x:Name="OnlyUnsigned"' -and $ix -match 'x:Name="Scope"' -and $ix -match 'x:Name="Search"') 'Filters: Hide Microsoft (on), not signed, scope, search.'
Assert-That ($pg -match 'Get-YumAutostartThreatNote' -and ([IO.File]::ReadAllText((Join-Path $repoRoot 'Core\StartupInventory.ps1')) -match 'Test-YumThreatCommand')) 'Suspicious commands use the Security page''s own check.'
'StartupInventoryTest passed'
