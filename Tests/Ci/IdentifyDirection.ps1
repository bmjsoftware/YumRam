#requires -Version 5.1
# QA, 23 Dec 2026 (D-046 addendum 2, condition 1): the direction of EVERY answer that changes when winget is left out.
#   -Mode Both     the code of 5.29.0, winget's list given ("with"), left out ("without") and left out again (control)
#   -Mode New      the code of 5.29.3 as it is (it has no winget part), then compared with "with" of 5.29.0
# GITHUB'S MACHINES ONLY. "Look up unknown programs online" is off.
param([Parameter(Mandatory=$true)][string]$Out,[Parameter(Mandatory=$true)][string]$Root,[Parameter(Mandatory=$true)][ValidateSet('Both','New')][string]$Mode)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
[void][IO.Directory]::CreateDirectory($Out); $script:QaBad=$false
function Write-Qa([string]$T){ $x=('[{0:HH:mm:ss}] {1}' -f (Get-Date),$T); Write-Host $x; Add-Content -LiteralPath (Join-Path $Out 'direction.txt') -Value $x -Encoding UTF8 }
function Get-Pill($R){
    # the label in the list, by the rules of UI\Xaml\Intelligence.xaml (the last rule that fits wins)
    $p='Your call'
    if($R.Risk -in 'Candidate','Safe','Safe to Manage'){ $p='Turn off is fine' }; if($R.Advice -eq 'YourCall'){ $p='Your call' }; if($R.Risk -eq 'Protected'){ $p='Keep' }
    if($R.Advice -in 'Keep','Game' -or $R.Category -eq 'Games / Gaming'){ $p='Keep' }; if($R.Category -eq 'Unknown / Quarantine' -or $R.Risk -eq 'Unknown'){ $p='Careful' }
    return $p
}
function Get-Care($R){
    # how careful an answer is, three times: the label, the risk, what automatic care may do. 0 = least careful
    $l=$(switch($R.Label){'Turn off is fine'{0};'Your call'{1};default{2}}); $k=$(switch -Regex ($R.Risk){'^(Candidate|Safe)'{0};'^Review'{1};default{2}})
    $a=$(switch -Regex ($R.ActionLane){'^Candidate'{0};'(?i)never|^Protect'{2};default{1}}); return @($l,$k,$a)
}
function Convert-Qa($Records){
    $n=@{}; foreach($r in $Records){
        $g={ param($p) if($null -ne $r.PSObject.Properties[$p]){ [string]$r.$p }else{ '' } }
        $key='{0}|{1}|{2}' -f (& $g 'Source'),(& $g 'Name'),(& $g 'Path'); $n[$key]=1+[int]$n[$key]
        $o=[pscustomobject]@{Key=('{0}#{1}' -f $key,$n[$key]);Name=(& $g 'Name');Source=(& $g 'Source');Risk=(& $g 'Risk');Category=(& $g 'Category');Placement=(& $g 'Placement');ActionLane=(& $g 'ActionLane');Advice=(& $g 'Advice');Label='';Panel=''}
        $o.Label=Get-Pill $o; $o.Panel=[string](Get-YumRecordAdvice -Record $r).Label; $o
    }
}
function Compare-Direction([object[]]$A,[object[]]$B,[string]$What,[switch]$Names){
    $h=@{}; foreach($y in $B){ $h[$y.Key]=$y }; $c=@{MORE=0;LESS=0;MIXED=0;OTHER=0;SAME=0}; $alone=0; $labels=@{}; $list=New-Object Collections.Generic.List[object]
    foreach($x in $A){
        $y=$h[$x.Key]; if($null -eq $y){ $alone++; continue }
        $p=Get-Care $x; $q=Get-Care $y; $up=0; $dn=0; for($i=0;$i -lt 3;$i++){ if($q[$i] -gt $p[$i]){ $up++ }elseif($q[$i] -lt $p[$i]){ $dn++ } }
        $d=$(if($up -and $dn){'MIXED'}elseif($dn){'LESS'}elseif($up){'MORE'}elseif($x.Label -ne $y.Label -or $x.Risk -ne $y.Risk -or $x.ActionLane -ne $y.ActionLane -or $x.Placement -ne $y.Placement){'OTHER'}else{'SAME'}); $c[$d]++
        if($x.Label -ne $y.Label){ $l='{0} -> {1}' -f $x.Label,$y.Label; $labels[$l]=1+[int]$labels[$l] }
        if($d -ne 'SAME'){ $list.Add([pscustomobject]@{D=$d;X=$x;Y=$y}) }
    }
    Write-Qa ('DIRECTION {0}: {1} compared, same {2}, more careful {3}, LESS careful {4}, mixed {5}, other but equally careful {6}; only in one list {7}' -f $What,($A.Count-$alone),$c.SAME,$c.MORE,$c.LESS,$c.MIXED,$c.OTHER,($alone+$B.Count-($A.Count-$alone)))
    Write-Qa ('LABELS {0}: {1}' -f $What,$(if($labels.Count){ (@($labels.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object { '{0} x{1}' -f $_.Key,$_.Value }) -join ', ') }else{ 'none changes' }))
    if($Names){ foreach($e in @($list | Sort-Object @{E={ if($_.D -eq 'MORE'){1}else{0} }},{ $_.X.Name })){ Write-Qa ('    {0} {1} ({2}): label "{3}" -> "{4}"; risk {5} -> {6}; {7} -> {8}; group {9} -> {10}' -f $e.D,$e.X.Name,$e.X.Source,$e.X.Label,$e.Y.Label,$e.X.Risk,$e.Y.Risk,$e.X.ActionLane,$e.Y.ActionLane,$e.X.Placement,$e.Y.Placement) } }
    return ,$list
}
try{
    . (Join-Path $Root 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false; . (Join-Path $Root 'Core\Research.ps1')
    if([bool]$script:Yum.Config.EnableOnlineResearch){ throw 'the online switch must be off here' }
    $d=Join-Path $Out "data-$Mode-scan"; [void][IO.Directory]::CreateDirectory($d); $script:Yum.ConfigDirectory=$d
    $rec=@((Invoke-YumNewSystemScan -MaxItems 120).Records); Write-Qa ('{0}: YUMRAM {1}, programs found: {2}' -f $Mode,([IO.File]::ReadAllText((Join-Path $Root 'VERSION'))).Trim(),$rec.Count)
    function Get-Answers([string]$Way){
        $d=Join-Path $Out "data-$Mode-$Way"; [void][IO.Directory]::CreateDirectory($d); $script:Yum.ConfigDirectory=$d; $t=Get-Date
        $x=Invoke-YumResearch -Records @($rec | ForEach-Object { $_.PSObject.Copy() }) -RunId ([guid]::NewGuid().ToString('N')) -ForceFreshResearch
        $a=@(Convert-Qa @($x.Records)); Write-Qa ('{0}: {1} answers in {2:N0} s; label in the list and in the panel differ: {3}' -f $Way,$a.Count,((Get-Date)-$t).TotalSeconds,@($a | Where-Object { $_.Label -ne $_.Panel }).Count); return ,$a
    }
    if($Mode -eq 'Both'){
        $script:QaList=Get-YumWinGetInventory; Write-Qa ('winget named {0} programs' -f $script:QaList.Count); if(-not $script:QaList.Count){ throw 'winget gave no list on this machine' }
        $script:QaEmpty=New-Object Collections.Generic.List[object]
        Set-Item function:script:Get-YumWinGetInventory -Value { return ,$script:QaGive }
        $script:QaGive=$script:QaList; $with=Get-Answers 'with'; $script:QaGive=$script:QaEmpty; $without=Get-Answers 'without'; $again=Get-Answers 'without-again'
        $null=Compare-Direction $without $again 'CONTROL left out twice (must be 0)'
        $null=Compare-Direction $without $with 'CONTROL the other way round (must show LESS)'
        $l=Compare-Direction $with $without '5.29.0 with winget -> without' -Names
        $with | Export-Clixml -LiteralPath (Join-Path $Out 'with.xml')
        $pick=@($l | Where-Object { $_.X.Label -eq 'Turn off is fine' -and $_.Y.Label -eq 'Your call' -and $_.X.Source -eq 'Program' } | ForEach-Object { $_.X.Name } | Select-Object -Unique -First 6)
        [IO.File]::WriteAllLines((Join-Path $Out 'pick.lst'),[string[]]$pick,(New-Object Text.UTF8Encoding $false)); Write-Qa ('to look at on the screen: {0}' -f ($pick -join '; '))
    }else{
        if(Get-Command Get-YumWinGetInventory -ErrorAction SilentlyContinue){ throw 'this version still has the winget part' }
        $new=Get-Answers 'as-it-is'; $with=@(Import-Clixml -LiteralPath (Join-Path $Out 'with.xml'))
        $null=Compare-Direction $with $new '5.29.0 with winget -> 5.29.3 (everything that changed between them)' -Names
    }
}catch{ $script:QaBad=$true; Write-Qa ('NO RESULT, {0} stopped: {1} (line {2})' -f $Mode,$_.Exception.Message,$_.InvocationInfo.ScriptLineNumber) }
if($script:QaBad){ exit 1 }; exit 0
