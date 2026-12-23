#requires -Version 5.1
# QA, 23 Dec 2026: which parts of Windows does an ORDINARY identification (no "Look this item up again") call "Turn off is fine"?
# GITHUB'S MACHINES ONLY. "Look up unknown programs online" is off.
param([Parameter(Mandatory=$true)][string]$Out,[Parameter(Mandatory=$true)][string]$Root,[string]$QaVer="",[switch]$Judge,[switch]$ListOnly)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
[void][IO.Directory]::CreateDirectory($Out); $script:QaBad=$false
function Write-Qa([string]$T){ $x=('[{0:HH:mm:ss}] {1}' -f (Get-Date),$T); Write-Host $x; Add-Content -LiteralPath (Join-Path $Out 'services.txt') -Value $x -Encoding UTF8 }
# From e1ef4d0 on the list shows the panel's answer (Set-YumAdviceLabel); the older rules of the list below hold for 5.29.0 only. Until 23 Dec 13:20 this test used them for both.
$script:OneAnswer=$null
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
        $o=[pscustomobject]@{Key=('{0}#{1}' -f $key,$n[$key]);Name=(& $g 'Name');Source=(& $g 'Source');Risk=(& $g 'Risk');Category=(& $g 'Category');Placement=(& $g 'Placement');ActionLane=(& $g 'ActionLane');Advice=(& $g 'Advice');Label='';Panel='';Maker=(& $g 'Publisher');Why=(& $g 'Reason');Sources=$(if($null -ne $r.PSObject.Properties['ResearchSources']){ @($r.ResearchSources) -join ', ' }else{ '' })}
        $o.Panel=[string](Get-YumRecordAdvice -Record $r).Label; $o.Label=$(if($script:OneAnswer){ $o.Panel }else{ Get-Pill $o }); $o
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
function Get-Yardstick{
    # QA's own yardstick, without YUMRAM's rule: a running service is part of Windows when its own file (the DLL inside svchost.exe,
    # else the program) is validly signed as "Microsoft Windows".
    foreach($s in @(Get-CimInstance Win32_Service | Where-Object { $_.State -eq 'Running' })){
        $f=''; foreach($n in @($s.Name,($s.Name -replace '_[0-9a-fA-F]{4,8}$',''))){ foreach($sub in '\Parameters',''){ if(-not $f){ try{ $f=[string][Microsoft.Win32.Registry]::GetValue(('HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\{0}{1}' -f $n,$sub),'ServiceDll','') }catch{} } } }
        if(-not $f){ $f=[string]$s.PathName -replace '^"([^"]+)".*$','$1' -replace '(?i)^(\S.*?\.exe)(\s.*)?$','$1' }
        $f=[Environment]::ExpandEnvironmentVariables($f); $by='no file'; $ok=$false
        if($f -and (Test-Path -LiteralPath $f)){ $g=Get-AuthenticodeSignature -LiteralPath $f; $by=('{0} {1}' -f $g.Status,$(if($g.SignerCertificate){ $g.SignerCertificate.Subject -replace '^CN="?([^",]+).*$','$1' })).Trim(); $ok=($g.Status -eq 'Valid' -and $g.SignerCertificate.Subject -match '^CN=Microsoft Windows( Publisher)?,') }
        [pscustomobject]@{Name=[string]$s.DisplayName;Short=[string]$s.Name;File=[IO.Path]::GetFileName($f);By=$by;Windows=$ok}
    }
}
function Write-Yardstick([object[]]$Shown,[string]$When){
    $h=@{}; foreach($r in $Shown){ if($r.Source -eq 'Service'){ $h[($r.Name -replace '_[0-9a-fA-F]{4,8}$','')]=$r.Label } }
    $y=@(Get-Yardstick); $w=@($y | Where-Object { $_.Windows }); $lab=@{}; $gone=@(); $wrong=@()
    foreach($e in $w){ $l=$h[($e.Name -replace '_[0-9a-fA-F]{4,8}$','')]; if(-not $l){ $gone+=$e.Name; continue }; $lab[$l]=1+[int]$lab[$l]; if($l -ne 'Keep'){ $wrong+=('{0} ({1}) "{2}"' -f $e.Name,$e.File,$l) } }
    Write-Qa ('YARDSTICK {0}, {1}: {2} running services, {3} signed as Windows itself; their labels: {4}; not in the list: {5}' -f $QaVer,$When,$y.Count,$w.Count,(@($lab.GetEnumerator() | Sort-Object Name | ForEach-Object { '"{0}" {1}' -f $_.Key,$_.Value }) -join ', '),$gone.Count)
    foreach($n in $gone){ Write-Qa ('    not in the list: {0}' -f $n) }
    foreach($n in $wrong){ Write-Qa ('    NOT KEEP: {0}' -f $n) }
    foreach($e in @($y | Where-Object { -not $_.Windows })){ Write-Qa ('    other service: {0} ({1}; {2}): "{3}"' -f $e.Name,$e.File,$e.By,$h[($e.Name -replace '_[0-9a-fA-F]{4,8}$','')]) }
    if($Judge){   # by the signature, not by the maker YUMRAM shows: the Azure Guest Agent slipped through MICROSOFT-FINE (51372331336)
        $ms=@($y | Where-Object { -not $_.Windows -and $_.By -match '^Valid Microsoft' }); $no=@($ms | Where-Object { $h[($_.Name -replace '_[0-9a-fA-F]{4,8}$','')] -eq 'Turn off is fine' } | ForEach-Object { $_.Name })
        Write-Qa ('{0} MICROSOFT-SIGNED {1}, {2}: {3} other services signed by Microsoft; "Turn off is fine" for: {4}' -f $(if($no.Count){'FAIL'}elseif($ms.Count){'PASS'}else{'NO RESULT'}),$QaVer,$When,$ms.Count,($no -join ', ')); if($no.Count -or -not $ms.Count){ $script:QaBad=$true }
    }
    if($Judge){ $ok=(-not $wrong.Count -and $w.Count -ge 30); Write-Qa ('{0} WINDOWS-KEEP {1}, {2}: every service signed as Windows itself says "Keep"' -f $(if($ok){'PASS'}else{'FAIL'}),$QaVer,$When); if(-not $ok){ $script:QaBad=$true } }
}
function Write-Rest([object[]]$Recs,[object[]]$Shown,[string]$When){
    $fine=@(for($i=0;$i -lt $Recs.Count;$i++){ if($Shown[$i].Label -eq 'Turn off is fine' -and ([string]$Recs[$i].Publisher -match 'Microsoft|^\s*$|^Unknown$' -and ($Shown[$i].Source -eq 'Service' -or [string]$Recs[$i].Publisher -match 'Microsoft'))){ '{0} ({1}, {2})' -f $Shown[$i].Name,$Shown[$i].Source,$Recs[$i].Publisher } })
    Write-Qa ('MICROSOFT {0}, {1}: "Turn off is fine" for {2} items made by Microsoft or services without a known maker' -f $QaVer,$When,$fine.Count); if($Judge){ foreach($n in $fine){ Write-Qa ('    FINE: {0}' -f $n) }; $ok=(-not $fine.Count); Write-Qa ('{0} MICROSOFT-FINE {1}, {2}' -f $(if($ok){'PASS'}else{'FAIL'}),$QaVer,$When); if(-not $ok){ $script:QaBad=$true } }
    foreach($s in @($Shown | Where-Object { $_.Source -eq 'Startup' })){ Write-Qa ('    START-UP {0}, {1}: "{2}" says "{3}"' -f $QaVer,$When,$s.Name,$s.Label) }
    if($Judge){   # "Keep" may not rest on something a program writes about itself (D-047, addendum 2)
        $q=@($Shown | Where-Object { $_.Source -eq 'Startup' -and $_.Name -match '^QA ' }); $no=@($q | Where-Object { ($_.Name -notin 'QA Windows','QA Git','QA Signed','QA Security Signed' -and $_.Label -ne 'Careful') -or ($_.Name -in 'QA Git','QA Signed' -and $_.Label -notin 'Careful','Your call') } | ForEach-Object { '{0} "{1}"' -f $_.Name,$_.Label }); $k=@($q | Where-Object { $_.Name -eq 'QA Windows' } | ForEach-Object { $_.Label })
        $ok=($q.Count -eq 9 -and -not $no.Count -and $k[0] -eq 'Keep'); Write-Qa ('{0} START-UP-OWN-WORD {1}, {2}: {3} of 9 entries found; a program of Windows says "{4}"; wrong (not identified must say "Careful"): {5}' -f $(if($ok){'PASS'}else{'FAIL'}),$QaVer,$When,$q.Count,$k[0],($no -join ', ')); if(-not $ok){ $script:QaBad=$true }
        # the cases made for D-047 addendum 4: "Keep" only by a name, a folder or their own report
        foreach($m in @(@('Process','qaplay','Your call'),@('Process','qaown','Careful'),@('Program','QA Game Studio','Your call|Careful'),@('Service','QA Hold Service','Careful'),@('Service','QA HP WMI Service','Careful'),@('Service','QA HP WMI Service Two','Careful'),@('Service','QA Folder Service','Careful'),@('Process','qamaker','Your call'),@('Program','Microsoft QA Runtime Mine','Your call|Careful'),@('Program','Microsoft QA Runtime All','Keep'),@('Startup','QA Security Signed','Your call'))){
            $x=@($Shown | Where-Object { $_.Source -eq $m[0] -and $_.Name -eq $m[1] })[0]; $ok=($null -ne $x -and $x.Label -match ('^('+$m[2]+')$'))
            Write-Qa ('{0} OWN-WORD-CASE {1}, {2}: {3} "{4}" says "{5}", expected {6}' -f $(if(-not $x){'NO RESULT'}elseif($ok){'PASS'}else{'FAIL'}),$QaVer,$When,$m[0],$m[1],$(if($x){$x.Label}else{'not in the list'}),($m[2] -replace '\|',' or ')); if(-not $ok){ $script:QaBad=$true }
        }
        $green=@($Shown | Where-Object { $_.Label -eq 'Turn off is fine' }); Write-Qa ('{0} NOTHING-FINE {1}, {2}: "Turn off is fine" by itself: {3} items {4}' -f $(if($green.Count){'FAIL'}else{'PASS'}),$QaVer,$When,$green.Count,(@($green | Select-Object -First 12 | ForEach-Object { '{0} ({1})' -f $_.Name,$_.Source }) -join ', ')); if($green.Count){ $script:QaBad=$true }
        $s=@($Shown | Where-Object { $_.Source -eq 'Service' -and $_.Name -eq 'QA Own Service' })[0]; $ok=($null -ne $s -and $s.Label -ne 'Keep'); Write-Qa ('{0} SERVICE-OWN-WORD {1}, {2}: an unsigned service with Microsoft''s name in its file says "{3}"' -f $(if($ok){'PASS'}elseif(-not $s){'NO RESULT'}else{'FAIL'}),$QaVer,$When,$(if($s){$s.Label}else{'not in the list'})); if(-not $ok){ $script:QaBad=$true }
    }
}

function Get-FileSigner([string]$File){
    # who validly signed it; '' = nobody, or there is no such file
    if(-not $File -or -not (Test-Path -LiteralPath $File -PathType Leaf)){ return '' }
    $s=Get-AuthenticodeSignature -LiteralPath $File; if([string]$s.Status -ne 'Valid' -or -not $s.SignerCertificate){ return '' }
    return [string]$s.SignerCertificate.GetNameInfo([Security.Cryptography.X509Certificates.X509NameType]::SimpleName,$false)
}
function Get-CaseFile([string]$Key){
    $p=(($Key -split '\|',3)[2] -replace '#\d+$','').Trim(); if($p -match '^"([^"]+)"'){ return $Matches[1] }
    if($p -match '(?i)^(.+?\.exe)(\s|$)'){ return $Matches[1] }; return $p
}
function Show-Programs([object[]]$Shown){
    # The CEO's question, 23 Dec (Q-157): installed programs that say "Keep". Could a signature show it? Only counted, nothing judged.
    $have=@(foreach($r in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall','HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'){ foreach($k in @(Get-ChildItem -LiteralPath $r -ErrorAction SilentlyContinue)){ [pscustomobject]@{Name=[string]$k.GetValue('DisplayName');Icon=[string]$k.GetValue('DisplayIcon');Remove=[string]$k.GetValue('UninstallString');All=($r -like 'HKLM*')} } })
    $n=@{}; foreach($x in @($Shown | Where-Object { $_.Source -eq 'Program' -and $_.Label -eq 'Keep' } | Sort-Object Name)){
        $e=@($have | Where-Object { $_.Name -eq $x.Name })[0]; $file=''; $by=''
        if($e){ foreach($c in (($e.Icon -replace ',\s*-?\d+$','').Trim().Trim('"')),$e.Remove){ $f=$c; if($f -match '^"([^"]+)"'){ $f=$Matches[1] }elseif($f -match '(?i)^(.+?\.exe)(\s|$)'){ $f=$Matches[1] }
            if($f -match '(?i)\\msiexec\.exe$|^msiexec'){ continue }; $g=Get-FileSigner $f; if($g){ $file=$f; $by=$g; break }; if(-not $file -and $f -match '(?i)\.exe$' -and (Test-Path -LiteralPath $f)){ $file=$f } } }
        $first=([regex]::Match($x.Maker,'[A-Za-z0-9]{3,}')).Value; $k=$(if(-not $file){'no program file named'}elseif(-not $by){'file not signed'}elseif($first -and $by -match [regex]::Escape($first)){'file signed by the maker it names'}else{'file signed by somebody else'}); $n[$k]=1+[int]$n[$k]
        Write-Qa ('    INSTALLED KEEP [{0}] {1} (maker "{2}", signed by "{3}", for all users {4}): {5}' -f $k,$x.Name,$x.Maker,$by,$(if($e){$e.All}else{'not found'}),$x.Why)
    }
    Write-Qa ('INSTALLED {0}: "Keep" for {1} installed programs ({2})' -f $QaVer,(@($n.Values | Measure-Object -Sum).Sum+0),((@($n.GetEnumerator() | Sort-Object Name | ForEach-Object { '{0}: {1}' -f $_.Key,$_.Value })) -join '; '))
}
function Compare-Advice([object[]]$Old,[object[]]$New,[string]$What){
    # CEO, D-047 addendum 3: no case gets less careful advice than the same case in 5.29.0, outside the decided list.
    # Label only: "Turn off is fine" 0, "Your call" 1, "Careful" and "Keep" 2.
    $rank=@{'Turn off is fine'=0;'Your call'=1;'Careful'=2;'Keep'=2}; $h=@{}; foreach($y in $New){ $h[$y.Key]=$y }; $both=0; $up=0; $kinds=@{}; $bySource=@{}; $lines=@(); $lostAll=@(); $mine=@(Get-ChildItem 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall' -ErrorAction SilentlyContinue | ForEach-Object { [string]$_.GetValue('DisplayName') } | Where-Object { $_ })
    foreach($x in $Old){
        $y=$h[$x.Key]; if($null -eq $y){ continue }; $both++; $bySource[$x.Source]=1+[int]$bySource[$x.Source]; $by=''; $lost=($x.Source -in 'Process','Service' -and $x.Label -eq 'Keep' -and $y.Label -in 'Your call','Careful')
        if($lost){ $by=Get-FileSigner (Get-CaseFile $x.Key); $lostAll+=('    KEEP LOST {0} ({1}, maker "{2}", signed by "{3}", file {4}): "Keep" -> "{5}"; 5.29.0 said: {6}; its sources: {7}' -f $x.Name,$x.Source,$x.Maker,$by,(Get-CaseFile $x.Key),$y.Label,$x.Why,$(if($x.Sources){$x.Sources}else{'none, the scan alone'})) }
        if($rank[$y.Label] -gt $rank[$x.Label]){ $up++ }; if($rank[$y.Label] -ge $rank[$x.Label]){ continue }
        $k=$(if($x.Source -eq 'App' -and $x.Key -match '(?i)_(8wekyb3d8bbwe|cw5n1h2txyewy)' -and $x.Label -eq 'Keep' -and $y.Label -eq 'Your call'){'decided: removable app of Microsoft'}elseif($x.Label -eq 'Keep' -and $y.Label -eq 'Your call' -and ($x.Source -eq 'Startup' -or $x.Why -match '(?i)cannot be stopped|game|gaming|foreground application' -or $x.Category -match '(?i)game' -or $x.Name -match '(?i)game|steam')){'decided (b): Keep only by its own word'}elseif($x.Source -eq 'Process' -and $x.Label -eq 'Keep' -and $y.Label -eq 'Your call' -and $x.Why -match '^Driver or hardware component' -and $x.Key -match '(?i)\\program files( \(x86\))?\\([^\\]+\\)*?(nvidia|amd|intel|realtek|logitech|corsair)[^\\]*\\'){'decided (addendum 8): in a hardware maker''s folder, signed by somebody else'}elseif($x.Source -eq 'Program' -and $x.Label -eq 'Keep' -and $mine -contains $x.Name){'decided (addendum 13): installed only for this user, any program can write that'}elseif($lost -and $by -notmatch '^Microsoft Windows'){'decided (addenda 9 and 12): not shown by today''s scan or its maker''s signature'}else{'NOT DECIDED'})
        $kinds[$k]=1+[int]$kinds[$k]; $lines+=('    LESS CAREFUL [{0}] {1} ({2}, maker "{3}"): "{4}" -> "{5}"; 5.29.0 said: {6}' -f $k,$x.Name,$x.Source,$x.Maker,$x.Label,$y.Label,$x.Why)
    }
    Write-Qa ('ADVICE {0}: {1} cases in both versions ({2}); more careful {3}, less careful {4} ({5})' -f $What,$both,((@($bySource.GetEnumerator() | Sort-Object Name | ForEach-Object { '{0} {1}' -f $_.Key,$_.Value })) -join ', '),$up,$lines.Count,((@($kinds.GetEnumerator() | ForEach-Object { '{0}: {1}' -f $_.Key,$_.Value })) -join '; '))
    foreach($l in @($lines | Sort-Object)){ Write-Qa $l }
    Write-Qa ('KEEP LOST {0}: {1} programs and services go from "Keep" to "Your call" or "Careful"; {2} of them with "Existing protected classification" as a source' -f $What,$lostAll.Count,@($lostAll | Where-Object { $_ -match 'Existing protected classification' }).Count); foreach($l in @($lostAll | Sort-Object)){ Write-Qa $l }
    $open=[int]$kinds['NOT DECIDED']
    Write-Qa ('{0} ADVICE-DIRECTION {1}: {2} less careful outside the decided list' -f $(if($both -lt 100){'NO RESULT'}elseif($open){'FAIL'}else{'PASS'}),$What,$open); if($open -or $both -lt 100){ $script:QaBad=$true }
}

try{
    . (Join-Path $Root 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false; . (Join-Path $Root 'Core\Research.ps1'); $script:OneAnswer=[bool](Get-Command Set-YumAdviceLabel -ErrorAction SilentlyContinue)
    if([bool]$script:Yum.Config.EnableOnlineResearch){ throw 'the online switch must be off here' }
    $d=Join-Path $Out "data-$QaVer"; [void][IO.Directory]::CreateDirectory($d); $script:Yum.ConfigDirectory=$d
    if($ListOnly){ Write-Yardstick @(Convert-Qa @((Invoke-YumNewSystemScan -MaxItems 400).Records)) 'only the scan'; exit 0 }
    $rec=@((Invoke-YumNewSystemScan -MaxItems 400).Records); $first=@(Convert-Qa @($rec | ForEach-Object { $_.PSObject.Copy() }))
    if(-not $first.Count){ throw 'the scan found nothing' }
    $x=Invoke-YumResearch -Records @($rec | ForEach-Object { $_.PSObject.Copy() }) -RunId ([guid]::NewGuid().ToString('N'))
    $all=@($x.Records); $after=@(Convert-Qa $all); $was=@{}; foreach($f in $first){ $was[$f.Key]=$f.Label }
    Write-Yardstick $first 'right after the scan'; Write-Yardstick $after 'after a look-up'; Write-Rest $all $after 'after a look-up'; Show-Programs $after
    if((Get-Command Invoke-YumResearch).Parameters.ContainsKey('ForceFreshResearch')){ $x2=@((Invoke-YumResearch -Records @($rec | ForEach-Object { $_.PSObject.Copy() }) -RunId ([guid]::NewGuid().ToString('N')) -ForceFreshResearch).Records); $z=@(Convert-Qa $x2); Write-Yardstick $z 'looked up from scratch'; Write-Rest $x2 $z 'looked up from scratch' }
    # the same cases, 5.29.0 against the new version
    $sets=@{'right after the scan'=$first;'after a look-up'=$after}; if($z){ $sets['looked up from scratch']=$z }; $sets | Export-Clixml -LiteralPath (Join-Path $Out "labels-$QaVer.xml") -Depth 4
    if($Judge){ $o=Import-Clixml -LiteralPath (Join-Path $Out 'labels-5.29.0.xml'); foreach($w in 'right after the scan','after a look-up','looked up from scratch'){ if($o[$w] -and $sets[$w]){ Compare-Advice @($o[$w]) @($sets[$w]) $w }else{ Write-Qa ('NO RESULT ADVICE-DIRECTION {0}: one of the lists is missing' -f $w); $script:QaBad=$true } } }
    if(Get-Command Test-YumServiceOfWindows -ErrorAction SilentlyContinue){ foreach($c in 'cmd.exe /c C:\Qa\a.exe','rundll32.exe C:\Qa\a.dll,Run','WindowsPowerShell\v1.0\powershell.exe -File C:\Qa\a.ps1','svchost.exe -k QaNobody'){ Write-Qa ('HOST {0}: a service "{1}" of somebody else counts as part of Windows: {2}' -f $QaVer,$c,(Test-YumServiceOfWindows -ServiceName 'QaNobody' -Path ("$env:SystemRoot\System32\"+$c) -Company 'Microsoft Corporation' -Signature 'Valid' -Signer 'Microsoft Windows')) } }
    $win=@(for($i=0;$i -lt $all.Count;$i++){ $p=[string]$all[$i].Publisher; $q=[string]$all[$i].Path
        if($p -match '^Microsoft (Corporation|Windows)$' -and ($q -match '(?i)\\Windows\\|svchost\.exe' -or $all[$i].Source -eq 'Service')){ [pscustomobject]@{Name=$after[$i].Name;Source=$after[$i].Source;Label=$after[$i].Label;Was=$was[$after[$i].Key];Place=$after[$i].Placement} } })
    foreach($s in 'Service','Process'){
        $w=@($win | Where-Object { $_.Source -eq $s }); $bad=@($w | Where-Object { $_.Label -eq 'Turn off is fine' })
        Write-Qa ('WINDOWS {0} {1}: {2} found, "Turn off is fine" for {3}, "Your call" for {4}, "Keep" for {5}, "Careful" for {6}' -f $QaVer,$s,$w.Count,$bad.Count,@($w | Where-Object { $_.Label -eq 'Your call' }).Count,@($w | Where-Object { $_.Label -eq 'Keep' }).Count,@($w | Where-Object { $_.Label -eq 'Careful' }).Count)
        foreach($e in @($bad | Sort-Object Name)){ Write-Qa ('    {0} FINE: {1} (scan said "{2}"; group {3})' -f $s,$e.Name,$e.Was,$e.Place) }
    }
    $pick=@($win | Where-Object { $_.Source -eq 'Service' -and $_.Label -eq 'Turn off is fine' -and $_.Name -notmatch '_[0-9a-f]{4,8}$' } | ForEach-Object { $_.Name } | Select-Object -Unique -First 6)
    [IO.File]::WriteAllLines((Join-Path $Out "fine-$QaVer.lst"),[string[]]$pick,(New-Object Text.UTF8Encoding $false))
}catch{ $script:QaBad=$true; Write-Qa ('NO RESULT, stopped: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber) }
if($script:QaBad){ exit 1 }; exit 0
