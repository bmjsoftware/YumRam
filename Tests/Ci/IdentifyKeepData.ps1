#requires -Version 5.1
# QA, 23 Dec 2026: does a program or service keep its "Keep" when it is looked up again? First answer against the answer after a new look-up.
# GITHUB'S MACHINES ONLY. "Look up unknown programs online" is off.
param([Parameter(Mandatory=$true)][string]$Out,[Parameter(Mandatory=$true)][string]$Root)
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
    $v=([IO.File]::ReadAllText((Join-Path $Root 'VERSION'))).Trim(); $d=Join-Path $Out "data-$v"; [void][IO.Directory]::CreateDirectory($d); $script:Yum.ConfigDirectory=$d
    $rec=@((Invoke-YumNewSystemScan -MaxItems 120).Records); $first=@(Convert-Qa @($rec | ForEach-Object { $_.PSObject.Copy() }))
    $t=Get-Date; $x=Invoke-YumResearch -Records @($rec | ForEach-Object { $_.PSObject.Copy() }) -RunId ([guid]::NewGuid().ToString('N')) -ForceFreshResearch
    $after=@(Convert-Qa @($x.Records)); Write-Qa ('YUMRAM {0}: programs found {1}, looked up again {2} in {3:N0} s; "Keep" at first: {4}' -f $v,$first.Count,$after.Count,((Get-Date)-$t).TotalSeconds,@($first | Where-Object { $_.Label -eq 'Keep' }).Count)
    $l=Compare-Direction $first $after "$v first answer -> looked up again"
    $lost=@($l | Where-Object { $_.X.Label -eq 'Keep' -and $_.Y.Label -ne 'Keep' })
    Write-Qa ('KEEP LOST {0}: {1} of {2}' -f $v,$lost.Count,@($first | Where-Object { $_.Label -eq 'Keep' }).Count)
    foreach($e in @($lost | Sort-Object { $_.Y.Label },{ $_.X.Name })){ Write-Qa ('    KEEP -> "{0}": {1} ({2}); risk {3} -> {4}; group {5} -> {6}' -f $e.Y.Label,$e.X.Name,$e.X.Source,$e.X.Risk,$e.Y.Risk,$e.X.Category,$e.Y.Placement) }
    $pick=@($lost | Where-Object { $_.Y.Label -eq 'Turn off is fine' -and $_.X.Source -eq 'Service' } | ForEach-Object { $_.X.Name } | Select-Object -Unique -First 3)
    [IO.File]::WriteAllLines((Join-Path $Out "keep-$v.lst"),[string[]]$pick,(New-Object Text.UTF8Encoding $false))
}catch{ $script:QaBad=$true; Write-Qa ('NO RESULT, stopped: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber) }
if($script:QaBad){ exit 1 }; exit 0
