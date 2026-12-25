#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# D-041 (CEO, 5.29.3): "Identify my programs": "Nothing is changed or removed." Tests\promises.txt names this test.
#  1  everywhere: every command the scan and the look-up use is on a list of commands that only read; the few that write are
#     in the functions that save YUMRAM's own notes. A new command fails here until a person has looked at it.
#  2  the check itself: the same code with one harmful line added must fail.
#  3  GitHub's machines only (a minute of real scanning): services, start-up entries, tasks and installed programs before
#     and after a real scan with the look-up; and the only new files are YUMRAM's own.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

$reads=@('Add-Member','ConvertFrom-Json','ConvertTo-Json','ForEach-Object','Get-AppxPackage','Get-AuthenticodeSignature','Get-ChildItem','Get-CimInstance','Get-Command','Get-Content','Get-Date','Get-FileHash','Get-Item','Get-ItemProperty','Get-Process','Get-Service','Get-Variable','Group-Object','Join-Path','Measure-Object','New-Object','Out-Null','Select-Object','Set-StrictMode','Sort-Object','Split-Path','Start-Sleep','Test-Path','Where-Object',
    'Get-YumKnownApp','Get-YumPartClaim','Get-YumPartPlace','Get-YumStartupRows','Test-YumKnownAppShown')
$logs='^Write-YumLog'
$writes=@('Move-Item','New-Item','Remove-Item','Set-Content')   # only inside the functions below: YUMRAM's own notes about programs
$savers='^(Write|Set|Save|Clear|Add)-YumResearch\w+$'   # a pattern, not the names: this test doesn't test what they save
# What runs through "& something": the parts file (also by its own background worker, $File), small blocks in the same file, and
# winget, which is only asked for a list.
$calls=@('$g','$gv','$cut','$Provider','$cmd.Source',"(Join-Path `$PSScriptRoot 'PartClaims.ps1')")
$callsOnlyIn=@{'$under'='Get-YumPartPlace';'$File'='Start-YumNameProofWork'}   # each allowed in this function and nowhere else (QA)
$badMethod='^(Kill|Stop|Start|Delete|DeleteValue|DeleteSubKey|DeleteSubKeyTree|SetValue|CreateSubKey|MoveTo|Uninstall|InvokeMethod|Change|SetAccessControl)$'
function Get-Harm([string]$Text,[string[]]$Own){
    $a=[Management.Automation.Language.Parser]::ParseInput($Text,[ref]$null,[ref]$null)
    foreach($n in $a.FindAll({ param($x) $x -is [Management.Automation.Language.CommandAst] -or $x -is [Management.Automation.Language.InvokeMemberExpressionAst] },$true)){
        $in=''; $p=$n.Parent; while($p){ if($p -is [Management.Automation.Language.FunctionDefinitionAst]){ $in=$p.Name; break }; $p=$p.Parent }
        if($n -is [Management.Automation.Language.CommandAst]){
            $c=[string]$n.GetCommandName(); $first=$n.CommandElements[0].Extent.Text
            if(-not $c){ if($first -notin $calls -and -not ($callsOnlyIn.ContainsKey($first) -and $callsOnlyIn[$first] -eq $in)){ "& $first in $in" }; if($first -eq '$cmd.Source' -and $n.Extent.Text -notmatch '^& \$cmd\.Source list '){ "winget is asked for more than a list in $in" } }
            elseif($c -in $writes){ if($in -notmatch $savers){ "$c in $in" } }
            elseif($c -notin $reads -and $c -notin $Own -and $c -notmatch $logs){ "$c in $in" }
        }else{
            $m=$n.Member.Extent.Text; if($m -match $badMethod){ ".$m in $in" }
            if($m -match '^(WriteAll|AppendAll)' -and $in -notmatch $savers){ ".$m in $in" }
        }
    }
}
# ---- 1
$src=@{}; foreach($f in 'Scanner','Research','PartClaims'){ $src[$f]=[IO.File]::ReadAllText((Join-Path $repo "Core\$f.ps1")) }
$own=@(foreach($t in $src.Values){ [regex]::Matches($t,'(?m)^\s*function\s+([\w-]+)') | ForEach-Object { $_.Groups[1].Value } })
Assert-That ($own.Count -gt 50 -and 'Invoke-YumNewSystemScan' -in $own -and 'Invoke-YumResearch' -in $own) 'The scan and the look-up are where they were.'
foreach($f in 'Scanner','Research','PartClaims'){ $h=@(Get-Harm $src[$f] $own); Assert-That ($h.Count -eq 0) ('Identifying programs only reads: nothing is changed or removed. Look at: {0}: {1}' -f $f,($h -join '; ')) }

# ---- 2
$at='function Get-YumScannerServiceRows {'; Assert-That ($src['Scanner'].Contains($at)) 'The place for the added line is there.'
foreach($line in 'Stop-Service -Name x','Remove-Item C:\x','sc.exe delete x','(Get-Process x).Kill()','[IO.File]::WriteAllText("x","y")','& $env:ComSpec /c x','& $File','& $under x','Set-ItemProperty HKCU:\x y z'){
    $t=$src['Scanner'].Replace($at,"function Get-Extra { $line }`r`n$at"); Assert-That (@(Get-Harm $t $own).Count -eq 1) ('This check sees "{0}".' -f $line)
}

# ---- 3
if($env:GITHUB_ACTIONS -ne 'true'){ Write-Host 'PASS: ScanChangesNothingTest (the real scan runs on GitHub only)'; return }
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false; . (Join-Path $repo 'Core\Research.ps1')   # the look-up, as the page's worker loads it
$dir=Join-Path ([IO.Path]::GetTempPath()) ('yum-scan-'+[guid]::NewGuid().ToString('N')); [void][IO.Directory]::CreateDirectory($dir); $was=$script:Yum.ConfigDirectory
function Get-Now {
    $l=New-Object Collections.Generic.List[string]
    foreach($s in Get-CimInstance Win32_Service){ if($s.Name -notmatch '_[0-9a-f]{4,}$'){ $l.Add(('service|{0}|{1}|{2}' -f $s.Name,$s.StartMode,$s.PathName)) } }
    foreach($h in 'HKCU:','HKLM:'){ foreach($k in 'Run','RunOnce'){ $i=Get-Item "$h\Software\Microsoft\Windows\CurrentVersion\$k" -ErrorAction SilentlyContinue; if($i){ foreach($n in $i.GetValueNames()){ $l.Add(('start|{0}|{1}|{2}' -f $h,$n,$i.GetValue($n))) } } } }
    foreach($d in [Environment]::GetFolderPath('Startup'),[Environment]::GetFolderPath('CommonStartup')){ if($d -and [IO.Directory]::Exists($d)){ foreach($f in [IO.Directory]::GetFiles($d)){ $l.Add("startfile|$f") } } }
    foreach($k in 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall','HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall'){ foreach($i in @(Get-ChildItem $k -ErrorAction SilentlyContinue)){ $l.Add(('program|{0}|{1}' -f $i.PSChildName,$i.GetValue('DisplayVersion'))) } }
    foreach($t in @(Get-ScheduledTask | Where-Object { $_.TaskPath -notlike '\Microsoft\*' })){ $l.Add(('task|{0}{1}|{2}' -f $t.TaskPath,$t.TaskName,$t.Settings.Enabled)) }
    return ,@($l | Sort-Object -Unique)
}
try{
    $script:Yum.ConfigDirectory=$dir; $script:Yum.Config['EnableOnlineResearch']=$false
    $before=Get-Now; Assert-That ($before.Count -gt 100) 'There is something to compare.'
    $r=Invoke-YumNewSystemScan -MaxItems 80; $rec=@($r.Records); Assert-That ($rec.Count -gt 50) ('The scan found programs ({0}).' -f $rec.Count)
    [void](Invoke-YumResearch -Records @($rec | Select-Object -First 20) -RunId ([guid]::NewGuid().ToString('N')))
    $d=@(Compare-Object $before (Get-Now) | ForEach-Object { $_.SideIndicator+' '+$_.InputObject }); Assert-That ($d.Count -eq 0) ('After a real scan every service, start-up entry, task and program is as it was: {0}' -f ($d -join '; '))
    Write-Host ('PASS: ScanChangesNothingTest ({0} programs, {1} things compared)' -f $rec.Count,$before.Count)
}finally{ $script:Yum.ConfigDirectory=$was; Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
