#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# Q-121, D-042 (5.29.3): no part of YUMRAM opens another program with the right to read its memory, except the Quick scan, and
# that one only for programs of the account YUMRAM runs in - never Windows' sign-in program or anything Windows protects.
#  1  the code: every OpenProcess call asks for listed rights only; nothing uses what .NET and PowerShell open with more
#     (MainModule, Path, Company, Description, ... of a running program = memory reading right, Handle = every right)
#  2  the same search finds each of those when they are there (made-up code), so a clean result means something
#  3  the scan's rule, case by case
#  4  the programs running here: only asked with the small right; nobody's memory is read in this part
# -Root: another copy of YUMRAM to look through (then only part 1 runs and the lines are listed).
param([string]$Root='')
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=$(if($Root){ $Root }else{ Split-Path -Parent $PSScriptRoot })
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

# What reads a program's list of modules (0x0410), or opens it with every right (Handle, SafeHandle, Modules, -IncludeUserName).
$bad='^(MainModule|Modules|Path|Company|Description|Product|ProductVersion|FileVersion|Handle|SafeHandle)$'
$source='Get-Process\b|\bgps\b|Diagnostics\.Process\]::Get(Processes|ProcessById|ProcessesByName)\b(?!\S*\.Id\b)'
function Find-WideOpen([string]$Text,[string]$Name){
    $ast=[Management.Automation.Language.Parser]::ParseInput($Text,[ref]$null,[ref]$null); $hits=@{}
    $add={ param($Node,$What) $hits[('{0}:{1}: {2}' -f $Name,$Node.Extent.StartLineNumber,$What)]=$true }
    $scopeOf={ param($Node) $x=$Node.Parent; while($null -ne $x -and $x -isnot [Management.Automation.Language.FunctionDefinitionAst] -and $null -ne $x.Parent){ $x=$x.Parent }; $x }
    # Variables that hold running programs, per function: from an assignment, a foreach or a [Process] parameter.
    $vars=@{}; $remember={ param($Node,[string]$Var) $s=& $scopeOf $Node; $k=[Runtime.CompilerServices.RuntimeHelpers]::GetHashCode($s); if(-not $vars.ContainsKey($k)){ $vars[$k]=@{} }; $vars[$k][$Var.ToLowerInvariant()]=$true }
    $isSource={ param([string]$T) $T -match $source -and $T -notmatch '(?s)^\s*[@$]?\(?.*(Measure-Object|-ExpandProperty\s+(Id|ProcessName)|\.Count\b|\.Id\b\)?|\.ProcessName\b\)?)\s*\)?\s*$' }
    foreach($a in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] },$true)){
        $l=$a.Left; if($l -is [Management.Automation.Language.ConvertExpressionAst]){ $l=$l.Child }
        # Start-Process gives YUMRAM's own child back, which it may open as it likes.
        if($l -is [Management.Automation.Language.VariableExpressionAst] -and $a.Right.Extent.Text.Length -lt 400 -and (& $isSource $a.Right.Extent.Text) -and $a.Right.Extent.Text -notmatch 'Start-Process|GetCurrentProcess'){ & $remember $a $l.VariablePath.UserPath }
    }
    foreach($f in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.ForEachStatementAst] },$true)){
        $c=$f.Condition.Extent.Text; $known=$false; $s=& $scopeOf $f; $k=[Runtime.CompilerServices.RuntimeHelpers]::GetHashCode($s)
        foreach($v in $f.Condition.FindAll({ param($n) $n -is [Management.Automation.Language.VariableExpressionAst] },$true)){ if($vars.ContainsKey($k) -and $vars[$k].ContainsKey($v.VariablePath.UserPath.ToLowerInvariant())){ $known=$true } }
        if($known -or (& $isSource $c)){ & $remember $f $f.Variable.VariablePath.UserPath }
    }
    foreach($p in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.ParameterAst] },$true)){ if($p.StaticType -eq [Diagnostics.Process] -or $p.Name.VariablePath.UserPath -eq 'Process'){ & $remember $p $p.Name.VariablePath.UserPath } }
    foreach($m in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.MemberExpressionAst] },$true)){
        $member=[string]$m.Member.Extent.Text; if($member -notmatch $bad){ continue }
        if($member -in 'MainModule' ){ & $add $m $m.Extent.Text; continue }
        $e=$m.Expression; while($e -is [Management.Automation.Language.ConvertExpressionAst] -or $e -is [Management.Automation.Language.ParenExpressionAst]){ $e=$(if($e -is [Management.Automation.Language.ConvertExpressionAst]){ $e.Child }else{ $q=$e.Pipeline; if($q -is [Management.Automation.Language.PipelineAst] -and $q.PipelineElements.Count -eq 1 -and $q.PipelineElements[0] -is [Management.Automation.Language.CommandExpressionAst]){ $q.PipelineElements[0].Expression }else{ break } }) }
        if($e -is [Management.Automation.Language.VariableExpressionAst]){
            $v=$e.VariablePath.UserPath.ToLowerInvariant()
            if($v -in '_','psitem'){
                # $_ belongs to the nearest pipeline around it; its first part says what flows through.
                $x=$m.Parent; while($null -ne $x -and -not ($x -is [Management.Automation.Language.PipelineAst] -and $x.PipelineElements.Count -gt 1 -and $x.PipelineElements[0].Extent.EndOffset -lt $m.Extent.StartOffset)){ $x=$x.Parent }
                if($null -ne $x -and $x.PipelineElements[0].Extent.Text -match $source){ & $add $m $m.Extent.Text }
            }else{ $k=[Runtime.CompilerServices.RuntimeHelpers]::GetHashCode((& $scopeOf $m)); if($vars.ContainsKey($k) -and $vars[$k].ContainsKey($v)){ & $add $m $m.Extent.Text } }
        }elseif($e.Extent.Text -match ('^\(?\s*('+$source+')') -and $e.Extent.Text -notmatch 'GetCurrentProcess'){ & $add $m $m.Extent.Text }
    }
    foreach($c in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] },$true)){
        $n=[string]$c.GetCommandName(); $t=$c.Extent.Text
        if($n -match '^(Get-Process|gps)$' -and $t -match '(?i)\s-(IncludeUserName|Module|FileVersionInfo)\b'){ & $add $c $t }
        # Get-Process | Select-Object Path, ... reads it as well.
        if($n -match '^(Select-Object|Where-Object|Sort-Object|Group-Object|ForEach-Object|select|where|sort|\?|%)$' -and $c.Parent -is [Management.Automation.Language.PipelineAst] -and $c.Parent.PipelineElements[0].Extent.Text -match $source){
            foreach($w in $c.FindAll({ param($x) $x -is [Management.Automation.Language.StringConstantExpressionAst] },$false)){ if([string]$w.Value -match $bad -or [string]$w.Value -eq '*'){ & $add $c ('{0} {1}' -f $n,$w.Value) } }
        }
    }
    return ,@($hits.Keys | Sort-Object)
}
# Every OpenProcess call, in C# or in C# inside a script: each right has to be on this list.
$small=@('0x0001','0x0100','0x0200','0x0400*','0x0800','0x1000','0x00100000','QUERY_LIMITED','SET_LIMITED','SET_INFO','access'); $scanLine='0x0400|0x0010'
function Find-WideCall([string]$Text,[string]$Name){
    $out=@(); foreach($m in [regex]::Matches($Text,'(?<!extern IntPtr )\bOpenProcess\(\s*([^,]+),')){
        $r=($m.Groups[1].Value -replace '\s',''); $line=@($Text.Substring(0,$m.Index) -split "`n").Count
        if(@($r -split '\|' | Where-Object { $small -notcontains $_ }).Count){ $out+=('{0}:{1}: {2}' -f $Name,$line,$r) }
    }
    return ,$out
}

# ---- 1
$wide=@(); $calls=@(); $files=@('App','Core','UI','Launcher','Tools' | ForEach-Object { $d=Join-Path $repo $_; if([IO.Directory]::Exists($d)){ Get-ChildItem -LiteralPath $d -Recurse -File | Where-Object { $_.Extension -in '.ps1','.psm1','.cs' } } })
foreach($f in $files){
    $t=[IO.File]::ReadAllText($f.FullName); $n=$f.FullName.Substring($repo.Length+1)
    if($t -match 'OpenProcess'){ $calls+=(Find-WideCall $t $n) }
    if($f.Extension -eq '.cs'){ foreach($m in [regex]::Matches($t,'(?m)^(?!\s*//).*?\.(MainModule|SafeHandle|Modules)\b')){ $wide+=('{0}:{1}: {2}' -f $n,@($t.Substring(0,$m.Index) -split "`n").Count,$m.Groups[1].Value) } }
    elseif($t -match $source -or $t -match 'MainModule|Diagnostics\.Process'){ $wide+=(Find-WideOpen $t $n) }
}
if($Root){ $wide; $calls; Write-Host ('{0} places with MainModule, Path, Handle ..., {1} OpenProcess calls with a wide right, in {2} files.' -f $wide.Count,$calls.Count,$files.Count); return }
Assert-That ($files.Count -gt 60) ('Looked through {0} files.' -f $files.Count)
Assert-That ($wide.Count -eq 0) ("Another program is opened with more than the small right:`n"+($wide -join "`n"))
Assert-That ($calls.Count -eq 1 -and $calls[0] -match '^Core\\ScanEngine\.cs:\d+: ' -and $calls[0].EndsWith($scanLine)) ("Only the Quick scan asks for the right to read memory:`n"+($calls -join "`n"))
$engine=[IO.File]::ReadAllText((Join-Path $repo 'Core\ScanEngine.cs'))
Assert-That ($engine -match 'if \(MemoryAllowed\(q\)\) h = MemNative\.OpenProcess\(0x0400 \| 0x0010, false, pid\);') 'And only after its rule said yes.'

# ---- 2: each way of asking for too much is found, and harmless code is not
$must=@(
    'foreach($p in Get-Process){ $a=$p.MainModule.FileName }',
    'foreach($p in @(Get-Process -ErrorAction SilentlyContinue)){ $a=[string]$p.Path }',
    'function A{ foreach($p in [Diagnostics.Process]::GetProcesses()){ try{ $a=$p.Company }catch{} } }',
    '$all=@(Get-Process); foreach($q in $all){ $q.Path }',
    'Get-Process | Where-Object { $_.Path -like "x" }',
    'Get-Process | ForEach-Object { try{ ([string]$_.Path).ToLowerInvariant() }catch{} }',
    '$p=Get-Process -Id 5 -ErrorAction Stop; $h=$p.Handle',
    'function B{ param([System.Diagnostics.Process]$Process) $h=$Process.Handle }',
    'Get-Process | Select-Object Name,Path',
    'Get-Process | Select-Object *',
    'Get-Process -IncludeUserName',
    '(Get-Process -Id 5).Path',
    '$p=[Diagnostics.Process]::GetProcessById(5); $p.FileVersion')
foreach($c in $must){ Assert-That ((Find-WideOpen $c 'made-up').Count -gt 0) ('Must be found: {0}' -f $c) }
$fine=@('foreach($p in Get-Process){ $p.Id; $p.WorkingSet64; $p.MainWindowHandle }','$p=Start-Process x -PassThru; $null=$p.Handle','Get-ChildItem | ForEach-Object { $_.Path }','foreach($r in $rows){ $r.Path }','$j=$s.Tag; $j.Handle.IsCompleted','[Diagnostics.Process]::GetCurrentProcess().Handle')
foreach($c in $fine){ $r=Find-WideOpen $c 'made-up'; Assert-That ($r.Count -eq 0) ('Must not be found: {0} ({1})' -f $c,($r -join '; ')) }
Assert-That ((Find-WideCall 'IntPtr h = OpenProcess(0x0410, false, pid);' 'x').Count -eq 1 -and (Find-WideCall 'x = N.OpenProcess(0x1000 | 0x0010, false, pid);' 'x').Count -eq 1 -and (Find-WideCall 'h = OpenProcess(0x1F0FFF, false, pid);' 'x').Count -eq 1) 'A wide OpenProcess call is found.'
Assert-That ((Find-WideCall 'IntPtr h = OpenProcess(0x0100 | 0x1000, false, pid);' 'x').Count -eq 0) 'A small one is not.'

# ---- 3
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
Initialize-YumScanEngineType
$none=[long]4294967294; $me='S-1-5-21-1-2-3-1001'; $x='C:\Program Files\Contoso\Player.exe'
$ok={ param($File,$Protection,$Owner,$Self) [YumScan.Engine]::MemoryAllowed([string]$File,[long]$Protection,[string]$Owner,[string]$Self) }
Assert-That (& $ok $x $none $me $me) 'An ordinary program of this account may be read.'
foreach($n in 'C:\Windows\System32\lsass.exe','C:\WINDOWS\system32\LSASS.EXE','D:\other\lsass.exe','C:\Windows\System32\LsaIso.exe','lsass'){ Assert-That (-not (& $ok $n $none $me $me)) ('Never the sign-in program, whatever else is said about it: {0}' -f $n) }
foreach($l in 0,1,2,3,4,5,6,8,4294967295,-1){ Assert-That (-not (& $ok $x $l $me $me)) ('Protected, or no answer about it ({0}): left out.' -f $l) }
foreach($o in 'S-1-5-18','S-1-5-19','S-1-5-20','S-1-5-21-1-2-3-1002','S-1-5-90-0-1',''){ Assert-That (-not (& $ok $x $none $o $me)) ('Another account, or no answer ("{0}"): left out.' -f $o) }
Assert-That (-not (& $ok '' $none $me $me) -and -not (& $ok $x $none $me '') -and -not (& $ok 'C:\a|b<.exe' $none '' '')) 'No file, or no own account: left out.'
foreach($s in 'S-1-5-18','S-1-5-19','S-1-5-20'){ Assert-That (-not (& $ok $x $none $s $s)) ('YUMRAM running as Windows itself ({0}) reads nobody.' -f $s) }

# ---- 4
$child=Start-Process powershell.exe -ArgumentList '-NoProfile','-Command','Start-Sleep 60' -WindowStyle Hidden -PassThru
try{
    $t=[Diagnostics.Stopwatch]::StartNew(); while($t.Elapsed.TotalSeconds -lt 10 -and -not [YumScan.Engine]::MemoryAllowed([int]$child.Id)){ Start-Sleep -Milliseconds 200 }
    Assert-That ([YumScan.Engine]::MemoryAllowed([int]$child.Id)) 'A program this account started may be read.'
    Assert-That (([YumRamProcActivity]::ImagePath($child.Id)) -like '*\powershell.exe') 'Its file is found with the small right.'
}finally{ try{ $child.Kill() }catch{} }
$yes=0; $no=0; $wrong=@()
$session0=@('csrss','wininit','services','lsass','lsaiso','smss','winlogon','svchost','msmpeng','system','registry','fontdrvhost','dwm')
foreach($p in [Diagnostics.Process]::GetProcesses()){
    try{ $may=[YumScan.Engine]::MemoryAllowed([int]$p.Id); if($may){ $yes++; if($p.ProcessName.ToLowerInvariant() -in @($session0 | Where-Object { $_ -ne 'svchost' })){ $wrong+=$p.ProcessName } }else{ $no++ } }finally{ $p.Dispose() }
}
Assert-That ($wrong.Count -eq 0) ('Windows'' own programs that would be read: {0}' -f ($wrong -join ', '))
Assert-That (@(Get-Process -Name lsass).Count -ge 1 -and $no -ge 5 -and $yes -ge 1) ('Of the programs running here {0} may be read and {1} are left alone.' -f $yes,$no)
$ls=@([Diagnostics.Process]::GetProcessesByName('lsass')); foreach($p in $ls){ Assert-That (-not [YumScan.Engine]::MemoryAllowed([int]$p.Id)) 'The real sign-in program is left out.' }
$x=[IO.File]::ReadAllText((Join-Path $repo 'UI\Xaml\Security.xaml'))
Assert-That ($x -match 'memory of your own running programs\. Windows'' sign-in program, protected programs and those of other accounts are left out, so harmful code that is only in their memory is not found') 'The button says what is left out.'
Write-Host ('ProcessRightsTest passed: {0} files, the Quick scan alone asks for the right to read memory; here {1} programs may be read, {2} are left alone.' -f $files.Count,$yes,$no)
