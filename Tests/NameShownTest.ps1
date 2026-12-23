#requires -Version 5.1
# 5.29.3 (Q-113): What's running and Startup apps take a program for what its file name says only when its folder or its signature
# shows it. A made-up svchost.exe elsewhere is not "Windows needs it", not protected and gets its own row. The made-up programs
# exist only as text; nothing is started, closed or changed.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
$win=[Environment]::GetFolderPath('Windows'); $pf=[Environment]::GetFolderPath('ProgramFiles')
function P([string]$Status,[string]$By=''){ [pscustomobject]@{Status=$Status;By=$By;At=[datetime]::UtcNow} }

# 1. The rule: name, what it stands for, folder, signature.
$cases=@(
    @('svchost','Windows Service Host','Windows',"$win\System32\svchost.exe",$null,'Yes'),
    @('svchost','Windows Service Host','Windows',"$win\SysWOW64\svchost.exe",$null,'Yes'),
    @('svchost','Windows Service Host','Windows','',$null,'Yes'),
    @('svchost','Windows Service Host','Windows','C:\Users\a\AppData\Roaming\svchost.exe',$null,'Ask'),
    @('svchost','Windows Service Host','Windows','C:\Users\a\AppData\Roaming\svchost.exe',(P 'NotSigned'),'No'),
    @('svchost','Windows Service Host','Windows',"$pf\x\svchost.exe",(P 'NotSigned'),'No'),
    @('svchost','Windows Service Host','Windows','D:\Windows\System32\svchost.exe',(P 'NotSigned'),'No'),
    @('explorer','Windows Explorer','Windows','D:\x\explorer.exe',(P 'Valid' 'Somebody Ltd'),'No'),
    @('explorer','Windows Explorer','Windows','D:\x\explorer.exe',(P 'Valid' 'Microsoft Windows Hardware Compatibility Publisher'),'No'),
    @('explorer','Windows Explorer','Windows','D:\x\explorer.exe',(P 'Valid' 'Microsoft Windows'),'Yes'),
    @('explorer','Windows Explorer','Windows','D:\x\explorer.exe',(P 'UnknownError' 'Microsoft Windows'),'No'),
    @('explorer','Windows Explorer','Windows','D:\x\explorer.exe',(P 'HashMismatch' 'Microsoft Windows'),'No'),
    @('explorer','Windows Explorer','Windows','D:\x\explorer.exe',(P 'Failed'),'Unsure'),
    @('explorer','Windows Explorer','Windows','D:\x\explorer.exe',(P 'UnknownError'),'Unsure'),
    @('wmiprvse','WMI Provider Host','Windows',"$win\System32\wbem\WmiPrvSE.exe",(P 'Valid' 'Microsoft Windows'),'Yes'),
    @('svchost','Windows Service Host','Windows',"$win\Temp\svchost.exe",(P 'NotSigned'),'No'),
    @('zzz','','Windows',"$win\Temp\zzz.exe",(P 'NotSigned'),'No'),
    @('zzz','','Windows',"$win\Microsoft.NET\zzz.exe",(P 'NotSigned'),'Unsure'),
    @('msmpeng','Microsoft Defender Antivirus','Security','C:\ProgramData\Microsoft\Windows Defender\Platform\4.18\MsMpEng.exe',(P 'Valid' 'Microsoft Windows Publisher'),'Yes'),
    @('msmpeng','Microsoft Defender Antivirus','Security','D:\x\MsMpEng.exe',(P 'Valid' 'Somebody Ltd'),'No'),
    @('spotify','Spotify','App','C:\Users\a\AppData\Roaming\Spotify\Spotify.exe',(P 'Valid' 'Spotify AB'),'Yes'),
    @('spotify','Spotify','App','C:\Users\a\AppData\Roaming\Spotify\Spotify.exe',(P 'Valid' 'Somebody Ltd'),'No'),
    @('spotify','Spotify','App','C:\Users\a\AppData\Roaming\Spotify\Spotify.exe',(P 'NotSigned'),'No'),
    @('steam','Steam','App',"$pf\Steam\steam.exe",$null,'Yes'),
    @('discord','Discord','App','C:\Users\a\AppData\Local\Discord\app-1.0.1\Discord.exe',(P 'Valid' 'Discord Inc.'),'Yes')
)
foreach($c in $cases){ $r=Test-YumNameShown -Name $c[0] -Label $c[1] -Kind $c[2] -Path $c[3] -Proof $c[4]; Assert-That ($r -eq $c[5]) ('{0} at "{1}" ({2} {3}): expected {4}, got {5}' -f $c[0],$c[3],$(if($c[4]){$c[4].Status}),$(if($c[4]){$c[4].By}),$c[5],$r) }

# 2. What the pages say about it.
$script:Yum['NameProofs']=[hashtable]::Synchronized(@{}); $proofs=$script:Yum['NameProofs']
$fake='C:\Users\a\AppData\Roaming\svchost.exe'; $proofs[$fake.ToLowerInvariant()]=P 'NotSigned'
Assert-That ((Get-YumNameMeaning -Name 'svchost' -Path $fake).Kind -eq 'Windows' -and $null -eq (Get-YumNameMeaning -Name 'zzz' -Path 'D:\x\zzz.exe')) 'The guide knows svchost, not zzz.'
Assert-That ((Get-YumNameShown -Name 'svchost' -Path $fake) -eq 'No') 'A svchost.exe in a user folder is not the Windows one.'
Assert-That ((Get-YumNameShown -Name 'zzz' -Path 'D:\x\zzz.exe') -eq 'Yes') 'A name that says nothing needs no proof.'
Assert-That ((Get-YumProcessKind -Name 'svchost' -Path $fake -Company 'Microsoft Corporation' -HasWindow:$false -IsGame:$false -Record ([pscustomobject]@{Category='Windows System'})) -eq 'Unknown') 'Not Windows, whatever its company says.'
Assert-That ((Get-YumProcessKind -Name 'svchost' -Path "$win\System32\svchost.exe" -Company '' -HasWindow:$false -IsGame:$false -Record $null) -eq 'Windows') 'The real one is Windows.'
$proofs['d:\windows\zzz.exe']=P 'NotSigned'
Assert-That ((Get-YumProcessKind -Name 'zzz' -Path 'D:\Windows\zzz.exe' -Company '' -HasWindow:$true -IsGame:$false -Record $null) -eq 'App') 'A folder called Windows on another drive is not Windows.'
$x=Get-YumProcessExplanation -Name 'svchost' -Description 'Host Process for Windows Services' -Company 'Microsoft Corporation' -Path $fake -Kind 'Unknown' -Protected $false -MemoryMB 40 -TotalRamGB 16
Assert-That ($x.Title -eq 'svchost.exe' -and $x.What -match 'named like a part of Windows' -and $x.What -match 'not in the Windows folder' -and $x.What -match 'scan your PC' -and $x.What -notmatch 'Made by|Runs many' -and $x.Safe -notmatch 'needs it') ("Explained as what it is: {0} | {1} | {2}" -f $x.Title,$x.What,$x.Safe)
Assert-That ((Get-YumKindAdvice -Kind 'Unknown' -Name 'svchost' -Path $fake).Label -eq 'Careful') 'Careful, not Keep.'
$sp='C:\Users\a\AppData\Roaming\x\spotify.exe'; $proofs[$sp.ToLowerInvariant()]=P 'Valid' 'Somebody Ltd'
Assert-That ((Get-YumNameShownText -Name 'spotify' -Path $sp -Shown 'No') -match 'named like Spotify, but it is signed by Somebody Ltd') 'It says who signed it.'
Assert-That ((Get-YumNameShownText -Name 'svchost' -Path "$win\Temp\svchost.exe" -Shown 'Ask') -match 'is checking whether this really is a part of Windows') 'While it is being read.'
$proofs["$win\temp\zzz.exe".ToLowerInvariant()]=P 'NotSigned'; $proofs["$win\microsoft.net\zzz.exe".ToLowerInvariant()]=P 'NotSigned'
Assert-That ((Get-YumProcessKind -Name 'zzz' -Path "$win\Temp\zzz.exe" -Company '' -HasWindow:$true -IsGame:$false -Record $null) -eq 'Unknown') 'Q-065: a program started from Windows'' Temp folder is not part of Windows.'
Assert-That ((Get-YumNameShownText -Name 'zzz' -Path "$win\Temp\zzz.exe" -Shown 'No') -match 'lies in the Windows folder, but a valid signature') 'Q-065: said as it is.'
Assert-That ((Get-YumNameShownText -Name 'zzz' -Path "$win\Microsoft.NET\zzz.exe" -Shown 'Unsure') -match 'is in the Windows folder, but a valid signature') 'In the Windows folder without a signature.'

# 3. Reading signatures: now, in the background, and again after a failure.
$ps=[Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
$real=Read-YumNameProof -Path $ps; Assert-That ($real.Status -eq 'Valid' -and $real.By -match '^Microsoft') ('PowerShell is signed by Microsoft: {0} {1}' -f $real.Status,$real.By)
Assert-That ((Read-YumNameProof -Path 'D:\nowhere\x.exe').Status -eq 'Failed') 'A file that isn''t there: the check failed, it isn''t "not signed".'
Assert-That ($null -eq (Get-YumNameProof -Path $ps)) 'Not read yet: nothing is claimed.'
$end=(Get-Date).AddSeconds(30); while(($null -eq $proofs[$ps.ToLowerInvariant()] -or (Test-YumNameProofBusy)) -and (Get-Date) -lt $end){ Start-Sleep -Milliseconds 100 }
Assert-That ((Get-YumNameProof -Path $ps).Status -eq 'Valid') 'Read in the background.'
Assert-That ((Get-YumNameProof -Path 'D:\nowhere\y.exe' -Wait).Status -eq 'Failed') 'Read at once with -Wait.'
$proofs['d:\nowhere\y.exe'].At=[datetime]::UtcNow.AddMinutes(-2); [void](Get-YumNameProof -Path 'D:\nowhere\y.exe'); Assert-That ($script:Yum['NameProofsWanted'].Count -gt 0 -or (Test-YumNameProofBusy) -or ([datetime]::UtcNow-$proofs['d:\nowhere\y.exe'].At).TotalSeconds -lt 60) 'A failed check is tried again.'
Start-YumNameProofWork

# 4. The list itself, with one running svchost and this PowerShell said to lie elsewhere.
$me=[Diagnostics.Process]::GetCurrentProcess()
$other=@(Get-Process -Name svchost | Sort-Object WorkingSet64 -Descending)[0]
$readPath=${function:Get-YumProcessImagePath}
Assert-That ((Get-YumProcessImagePath -Process $me) -eq $ps) 'Where a running program lies.'
function Get-YumProcessImagePath { param([System.Diagnostics.Process]$Process) if($Process.Id -eq $other.Id){ return $fake }; if($Process.Id -eq $me.Id){ return 'D:\x\powershell.exe' }; return [string][YumRamProcActivity]::ImagePath($Process.Id) }
$proofs['d:\x\powershell.exe']=P 'NotSigned'
$ui=@{}; foreach($n in 'SumUsed','SumAvailable','SumPrograms','SumBiggest','SumCpu','SumCpuTop','Details','ExplainTitle','ExplainSub','ExplainWhat'){ $ui[$n]=[pscustomobject]@{Text=''} }
$ui.SumCpuBar=[pscustomobject]@{Value=0;Foreground=$null}; $ui.Items=[pscustomobject]@{SelectedItem=$null}; $ui.ExplainBody=[pscustomobject]@{Visibility=''}; $ui.EndTask=[pscustomobject]@{IsEnabled=$true}
$st=@{Ui=$ui;Rows=(New-Object 'System.Collections.ObjectModel.ObservableCollection[object]');Meta=@{};ProtectedCache=@{};IntelByName=@{'svchost'=[pscustomobject]@{Name='svchost';Path="$win\System32\svchost.exe";Category='Windows System'}};IntelByPath=@{};TotalRamGB=16.0}
Update-YumProcessRows -State $st
$mine=@($st.Rows | Where-Object { $_.Path -eq 'D:\x\powershell.exe' })
Assert-That ($mine.Count -eq 1 -and $mine[0].Kind -eq 'Unknown' -and $mine[0].Title -eq 'powershell.exe' -and $mine[0].YumText -eq 'Worth a look' -and $mine[0].SubTitle -match 'not confirmed') 'A program with a known name in another folder has its own row and isn''t called by that name.'
$fakes=@($st.Rows | Where-Object { $_.Path -eq $fake }); $reals=@($st.Rows | Where-Object { $_.Key -eq 'svchost' })
if($fakes.Count){ Assert-That ($fakes[0].Kind -eq 'Unknown' -and -not $fakes[0].Protected -and $fakes[0].Count -eq 1) ('The made-up svchost isn''t Windows and isn''t protected: {0} {1}' -f $fakes[0].Kind,$fakes[0].Protected) }
Assert-That ($reals.Count -eq 1 -and $reals[0].Kind -eq 'Windows' -and $reals[0].Protected -and $reals[0].Title -eq 'Windows Service Host') 'The real ones stay Windows, protected and together.'
Assert-That ($null -eq (Get-YumProcessRecord -State $st -Name 'svchost' -Path $fake) -and $null -ne (Get-YumProcessRecord -State $st -Name 'svchost' -Path '')) 'Knowledge about one file isn''t used for another of the same name.'
Assert-That ((Get-YumProcessShown -State $st -Name 'svchost' -Path $fake) -eq 'No' -and $st.Shown[$fake.ToLowerInvariant()] -eq 'No') 'The answer is remembered.'
Assert-That ((Get-YumProcessPlace -State $st -Process $me -Started 5).Row -eq 'powershell|d:\x\powershell.exe') 'One row per file.'
$old=Get-YumProcessPlace -State $st -Process $me -Started 5; $st.Meta['d:\x\powershell.exe'].Stamp=1; $st.RowOf['d:\x\powershell.exe'].At=[datetime]::MinValue; [void](Get-YumProcessPlace -State $st -Process $me -Started 6)
Update-YumProcessFile -State $st -File 'd:\nowhere\x.exe'
Assert-That (-not $st.Meta.ContainsKey('d:\x\powershell.exe') -and -not $proofs.ContainsKey('d:\x\powershell.exe')) 'A replaced file is looked at again.'

# 4b. Q-160: what a version before 5.29.3 saved doesn't make something a part of Windows, security or a driver here.
$old={ param([string]$Category,[hashtable]$More=@{}) $o=[ordered]@{Name='qatool';Path='D:\x\qatool.exe';Category=$Category;Risk='Protected'}; foreach($k in $More.Keys){ $o[$k]=$More[$k] }; [pscustomobject]$o }
$say={ param($Record,[string]$Status) $by=$(if($Status -eq 'Valid'){'Somebody Ltd'}else{''}); $k=Get-YumProcessKind -Name 'qatool' -Path 'D:\x\qatool.exe' -Company 'Somebody Ltd' -HasWindow $true -IsGame $false -Record $Record -Shown 'Yes'
    $k+': '+(Get-YumKindAdvice -Kind $k -Name 'qatool' -Path 'D:\x\qatool.exe' -Company 'Somebody Ltd' -Signed ($Status -eq 'Valid') -NotSigned ($Status -eq 'NotSigned') -Signer $by).Label }
foreach($c in @(@('Protected',@{},'Valid','App: Your call'),@('Protected',@{},'NotSigned','App: Careful'),@('Security',@{},'Valid','App: Your call'),@('Security',@{},'NotSigned','App: Careful'),@('Drivers / Hardware',@{},'Valid','App: Your call'),@('Windows System Components',@{},'Valid','App: Your call'),
    @('Protected',@{ScanRisk=''},'Valid','App: Your call'),@('Security',@{ManualOverride=$true},'Valid','Security: Keep'),@('Games / Gaming',@{},'Valid','Game: Your call'),@('Games / Gaming',@{},'NotSigned','Game: Careful'),@('Drivers / Hardware',@{ScanRisk='Protected'},'Valid','Hardware: Keep'),@('Apps',@{ScanRisk='Protected'},'Valid','App: Your call'))){
    $x=& $say (& $old $c[0] $c[1]) $c[2]; Assert-That ($x -ceq $c[3]) ('Saved as "{0}" ({1}), {2}: "{3}", expected "{4}"' -f $c[0],(@($c[1].Keys) -join ', '),$c[2],$x,$c[3])
}
$x=Get-YumProcessKind -Name 'svchost' -Path "$win\System32\svchost.exe" -Company 'Microsoft Corporation' -HasWindow $false -IsGame $false -Record (& $old 'Protected') -Shown 'Yes'; Assert-That ($x -eq 'Windows' -and (Get-YumKindAdvice -Kind $x -Name 'svchost' -Path "$win\System32\svchost.exe").Label -eq 'Keep') 'The real svchost.exe: still "Keep".'
$x=Get-YumProcessKind -Name 'qatool' -Path "$win\System32\qatool.exe" -Company 'Microsoft Corporation' -HasWindow $false -IsGame $false -Record (& $old 'Protected') -Shown 'Yes'; Assert-That ($x -eq 'Windows') 'A part of Windows the guide doesn''t name: known by its folder.'
# Windows' own parts that run without a file: known by name, with or without a saved answer. With a file, the name alone shows nothing.
foreach($n in 'Secure System','vmmemCmZygote'){
    foreach($rec in $null,(& $old 'Protected')){
        $x=Get-YumProcessKind -Name $n -Path '' -Company '' -HasWindow $false -IsGame $false -Record $rec
        Assert-That ($x -eq 'Windows' -and (Get-YumKindAdvice -Kind $x -Name $n).Label -eq 'Keep' -and (Get-YumProcessExplanation -Name $n -Kind $x -Protected $true -MemoryMB 50).What -notmatch 'could not identify') "${n}: a part of Windows ($x)."
    }
    $proofs["d:\x\$n.exe".ToLowerInvariant()]=P 'NotSigned'
    $x=Get-YumProcessKind -Name $n -Path "D:\x\$n.exe" -Company 'Microsoft Corporation' -HasWindow $false -IsGame $false -Record $null; Assert-That ($x -eq 'Unknown') "$n with a file somewhere else isn't Windows: $x"
}
# The row itself: "End task" can be pressed. This PowerShell plays the program; its name is taken out of the guide meanwhile.
$guide=$script:YumProcessGuide['powershell']; $protWas=${function:Test-YumProtectedProcess}
try{
    $script:YumProcessGuide.Remove('powershell'); Set-Item function:script:Test-YumProtectedProcess -Value { $false }
    foreach($c in @(@(@{},$false),@(@{ScanRisk='Protected'},$true))){
        $st3=@{Ui=$ui;Rows=(New-Object 'System.Collections.ObjectModel.ObservableCollection[object]');Meta=@{};ProtectedCache=@{};IntelByName=@{};IntelByPath=@{'d:\x\powershell.exe'=(& $old 'Protected' $c[0])};TotalRamGB=16.0;Shown=@{'d:\x\powershell.exe'='Yes'}}
        Update-YumProcessRows -State $st3; $row=@($st3.Rows | Where-Object { $_.Path -eq 'D:\x\powershell.exe' })
        Assert-That ($row.Count -eq 1 -and [bool]$row[0].Protected -eq $c[1] -and ($row[0].Kind -eq 'Windows') -eq $c[1]) ('"End task", saved with {0}: kind {1}, left alone {2}' -f (@($c[0].Keys) -join ', '),$row[0].Kind,$row[0].Protected)
    }
}finally{ $script:YumProcessGuide['powershell']=$guide; Set-Item function:script:Test-YumProtectedProcess -Value $protWas }

# 5. "End task": the name protects Windows' own file only.
Set-Item -Path function:Get-YumProcessImagePath -Value $readPath
$script:Yum['NotWindowsFiles'].Clear(); $script:Yum.Config.ProtectedProcesses=@('powershell'); $script:Yum.Config.ProtectForegroundProcess=$false
$p=@(Get-Process -Name svchost)[0]; Assert-That (-not (Test-YumNotWindowsProcess -Process $p)) 'Nothing known: the name counts.'
$p2=Get-Process -Id $me.Id; $script:Yum['NotWindowsFiles'][$ps.ToLowerInvariant()]=$true
Assert-That (Test-YumNotWindowsProcess -Process $p2) 'Known not to be Windows'' own.'
$script:Yum['NotWindowsFiles'].Clear()

# 6. Startup apps: nothing is locked on or called "hardware" by its own word.
$ud='C:\Users\a\AppData\Roaming\SecurityHealthSystray.exe'; $proofs[$ud.ToLowerInvariant()]=P 'NotSigned'
$s=Get-YumStartupSuggestion -Name 'Windows Defender' -ExePath $ud -Publisher 'Microsoft Corporation' -Kind 'App'
Assert-That (-not $s.Locked -and $s.Level -eq 'Careful' -and $s.Text -match 'file doesn''t show that') ('Not locked on: {0} {1}' -f $s.Level,$s.Text)
Assert-That (-not (Get-YumStartupSuggestion -Name 'Windows Defender' -ExePath "$win\System32\cmd.exe" -Publisher 'Microsoft' -Kind 'App').Locked) 'An entry that runs a command isn''t security software.'
Assert-That ((Get-YumStartupSuggestion -Name 'SecurityHealth' -ExePath "$win\System32\SecurityHealthSystray.exe" -Publisher 'Microsoft' -Kind 'Security').Locked) 'The real one stays locked on.'
Assert-That ((Get-YumStartupSuggestion -Name 'Microsoft Defender' -ExePath '' -Publisher 'Microsoft' -Kind 'App' -FromStore).Locked) 'A Store app''s name is checked by the Store.'
$hw='C:\Users\a\x\tool.exe'; $proofs[$hw.ToLowerInvariant()]=P 'NotSigned'
Assert-That ((Get-YumStartupSuggestion -Name 'Tool' -ExePath $hw -Publisher 'Intel Corporation' -Kind 'App').Text -match 'says it belongs to your hardware') 'A company name isn''t proof.'
Assert-That ((Get-YumStartupSuggestion -Name 'svc' -ExePath $fake -Publisher '' -Kind 'Unknown' -NameShown 'No').Text -match 'named like a part of Windows') 'The same words as in What''s running.'
Assert-That ((Get-YumStartupFileShown -ExePath $hw) -eq 'No' -and (Get-YumStartupFileShown -ExePath "$pf\x\a.exe") -eq 'Yes' -and (Get-YumStartupFileShown -ExePath '') -eq 'Unsure') 'File shown.'

# 7. On this PC: how the real running programs come out, and how long a refresh takes.
$st2=@{Ui=$ui;Rows=(New-Object 'System.Collections.ObjectModel.ObservableCollection[object]');Meta=@{};ProtectedCache=@{};IntelByName=@{};IntelByPath=@{};TotalRamGB=16.0}
Update-YumProcessRows -State $st2
$end=(Get-Date).AddSeconds(60); do{ Start-Sleep -Milliseconds 300; Start-YumNameProofWork; Update-YumProcessRows -State $st2 }while((Test-YumNameProofBusy) -and (Get-Date) -lt $end)
$t=@(1..5 | ForEach-Object { $w=[Diagnostics.Stopwatch]::StartNew(); Update-YumProcessRows -State $st2; $w.ElapsedMilliseconds } | Sort-Object)
$open=@($st2.Rows | Where-Object { $_.SubTitle -match 'not confirmed|being checked' } | ForEach-Object { '{0} [{1}]' -f $_.Name,$st2.Shown[$_.Path.ToLowerInvariant()] })
'NameShownTest passed: {0} cases; on this PC {1} rows, not confirmed: {2}; a refresh takes {3} ms.' -f $cases.Count,$st2.Rows.Count,$(if($open.Count){$open -join ', '}else{'none'}),$t[2]
