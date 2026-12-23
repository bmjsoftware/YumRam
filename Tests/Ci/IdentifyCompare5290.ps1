#requires -Version 5.1
# QA, 23 Dec 2026 (D-046, point 1): do programs get another answer when YUMRAM doesn't ask winget? Every program of this
# machine, three times: without winget's list, with it, and without it again (the control: what changes by itself).
# GITHUB'S MACHINES ONLY. Uses the code of the installed, published YUMRAM. "Look up unknown programs online" is off.
param([Parameter(Mandatory=$true)][string]$Out,[string]$Root=(Join-Path $env:LOCALAPPDATA 'QaIdentify\YUMRAM'))
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
[void][IO.Directory]::CreateDirectory($Out); $script:QaBad=$false
function Write-Qa([string]$T){ $x=('[{0:HH:mm:ss}] {1}' -f (Get-Date),$T); Write-Host $x; Add-Content -LiteralPath (Join-Path $Out 'compare.txt') -Value $x }
try{
    Write-Qa ('Machine: {0}' -f (Get-CimInstance Win32_OperatingSystem).Caption)
    . (Join-Path $Root 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false; . (Join-Path $Root 'Core\Research.ps1')
    if([bool]$script:Yum.Config.EnableOnlineResearch){ throw 'the online switch must be off here' }
    $d=Join-Path $Out 'data-scan'; [void][IO.Directory]::CreateDirectory($d); $script:Yum.ConfigDirectory=$d
    $rec=@((Invoke-YumNewSystemScan -MaxItems 120).Records); Write-Qa ('programs found: {0}' -f $rec.Count)
    $script:QaList=Get-YumWinGetInventory; Write-Qa ('winget named {0} programs' -f $script:QaList.Count)
    if(-not $script:QaList.Count){ Write-Qa 'NO RESULT: winget gave no list on this machine'; return }
    $hit=0; $strong=0; foreach($r in $rec){ $w=Get-YumWinGetResearch -Name ([string]$r.Name) -Publisher ([string]$r.Publisher); if($null -ne $w){ $hit++; if([bool]$w.ExactName -and [int]$w.MatchScore -ge 75){ $strong++ } } }
    Write-Qa ('programs winget knows something about: {0}, a strong match: {1}' -f $hit,$strong)
    $script:QaEmpty=New-Object Collections.Generic.List[object]; $script:QaAsked=0; $ans=@{}
    Set-Item function:script:Get-YumWinGetInventory -Value { $script:QaAsked++; return ,$script:QaGive }
    foreach($way in 'without','with','without-again'){
        $d=Join-Path $Out ('data-'+$way); [void][IO.Directory]::CreateDirectory($d); $script:Yum.ConfigDirectory=$d
        $script:QaGive=$(if($way -eq 'with'){ ,$script:QaList }else{ ,$script:QaEmpty }); $script:QaAsked=0; $t=Get-Date
        $x=Invoke-YumResearch -Records @($rec | ForEach-Object { $_.PSObject.Copy() }) -RunId ([guid]::NewGuid().ToString('N')) -ForceFreshResearch
        $ans[$way]=@($x.Records); Write-Qa ('{0}: {1} programs in {2:N0} s, winget''s list used {3} times, not identified: {4}' -f $way,$ans[$way].Count,((Get-Date)-$t).TotalSeconds,$script:QaAsked,@($ans[$way] | Where-Object { [string]$_.Placement -like 'Unknown*' }).Count)
    }
    function Compare-Qa([string]$A,[string]$B){
        $l=$ans[$A]; $m=$ans[$B]; if($l.Count -ne $m.Count){ throw "$A and $B are not equally long" }
        $n=@{}; $any=0; $shown=0
        for($i=0;$i -lt $l.Count;$i++){
            if([string]$l[$i].Name -cne [string]$m[$i].Name){ throw "$A and $B are in another order" }
            $dif=@(foreach($p in $l[$i].PSObject.Properties){
                if($p.Name -match 'Time|Date|Utc|RunId|Seen|Duration|Memory|Cpu|Pid|Fingerprint|Evidence|Sources|Links|Scores'){ continue }
                $q=$m[$i].PSObject.Properties[$p.Name]; if($null -eq $q){ $p.Name; continue }
                if(($null -ne $p.Value -and $p.Value -isnot [ValueType] -and $p.Value -isnot [string])){ continue }
                if([string]$p.Value -cne [string]$q.Value){ $p.Name }
            })
            foreach($k in $dif){ $n[$k]=1+[int]$n[$k] }
            $main=@($dif | Where-Object { $_ -in 'Placement','ActionLane','Category','Risk','ResearchStatus','Recommendation' }); if($main.Count){ $any++ }
            if($main.Count -and $shown -lt 25){ $shown++; Write-Qa ('    {0}: {1}' -f $l[$i].Name,((@($main | ForEach-Object { '{0} "{1}" -> "{2}"' -f $_,$l[$i].$_,$m[$i].$_ })) -join '; ')) }
        }
        Write-Qa ('COMPARE {0} / {1}: {2} of {3} programs get another answer; fields that differ: {4}' -f $A,$B,$any,$l.Count,$(if($n.Count){ (@($n.GetEnumerator() | Sort-Object Name | ForEach-Object { '{0} {1}' -f $_.Key,$_.Value }) -join ', ') }else{ 'none' }))
    }
    Compare-Qa 'without' 'without-again'; Compare-Qa 'with' 'without'
    Write-Qa ('fields of one answer: {0}' -f (($ans['with'][0].PSObject.Properties | ForEach-Object Name) -join ', '))
}catch{ $script:QaBad=$true; Write-Qa ('NO RESULT, the comparison stopped: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber) }
if($script:QaBad){ exit 1 }
