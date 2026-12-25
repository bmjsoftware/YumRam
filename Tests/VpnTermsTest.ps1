#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# D-041 (CEO, 5.29.3): "connects through Cloudflare WARP after you accept Cloudflare's terms." Tests\promises.txt names this test.
# It reads the program's code (nothing is contacted): the free VPN is registered in three places only. The first one asks, with
# both of Cloudflare's links, and stops at anything but Yes. The other two repair or change a
# free VPN that was turned on before (UI\SecurityPage.ps1; that part is read by people, not checked here).
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
function Get-Where($Node){
    # the part of a switch ('warpon' { ... }) this piece of code stands in
    for($n=$Node;$null -ne $n.Parent;$n=$n.Parent){
        if($n.Parent -is [Management.Automation.Language.SwitchStatementAst]){ foreach($c in $n.Parent.Clauses){ if($c.Item2 -eq $n -and [string]$c.Item1.Extent.Text -match 'warp'){ return [pscustomobject]@{Name=[regex]::Match($c.Item1.Extent.Text,'warp\w+').Value;Body=$n} } } }
    }
    return $null
}
$calls=@()
foreach($f in @('App','Core','UI' | ForEach-Object { [IO.Directory]::GetFiles((Join-Path $repo $_),'*.ps1','AllDirectories') })){
    $text=[IO.File]::ReadAllText($f); if($text -notmatch 'New-YumWarpConfig|/reg''') { continue }
    $t=$null; $e=$null; $ast=[Management.Automation.Language.Parser]::ParseFile($f,[ref]$t,[ref]$e)
    foreach($c in $ast.FindAll({ param($x) $x -is [Management.Automation.Language.CommandAst] -and $x.GetCommandName() -eq 'New-YumWarpConfig' },$true)){ $w=Get-Where $c; $calls+=[pscustomobject]@{File=[IO.Path]::GetFileName($f);Where=$(if($w){$w.Name}else{'somewhere else'});Body=$(if($w){$w.Body}else{$null});Call=$c} }
    foreach($c in $ast.FindAll({ param($x) $x -is [Management.Automation.Language.CommandAst] -and $x.GetCommandName() -match '^Invoke-Yum\w*Api$' -and $x.Extent.Text -match "'/reg'" },$true)){
        $p=$c; while($null -ne $p -and $p -isnot [Management.Automation.Language.FunctionDefinitionAst]){ $p=$p.Parent }
        Assert-That ($null -ne $p -and $p.Name -eq 'New-YumWarpConfig') ('Only one function registers a PC: {0}' -f [IO.Path]::GetFileName($f))
    }
}
$where=@($calls | ForEach-Object { $_.Where } | Sort-Object); Assert-That (($where -join ',') -eq 'warpdns,warpon,warprepair') ('The free VPN is registered in three places: {0}' -f ($where -join ', '))

# The first time: the question comes before the registration, and anything but Yes ends it.
$first=@($calls | Where-Object { $_.Where -eq 'warpon' })[0]; $s=@($first.Body.Statements); $ask=-1; $stop=-1; $go=-1
for($i=0;$i -lt $s.Count;$i++){
    $x=$s[$i].Extent.Text
    if($ask -lt 0 -and $x -match '^\$ans=\[System\.Windows\.MessageBox\]::Show\(' -and $x -match 'By pressing Yes you accept Cloudflare''s terms and privacy policy' -and $x -match '\$script:YumWarpTermsUrl,\$script:YumWarpPrivacyUrl' -and $x -match 'MessageBoxButton\]::YesNo'){ $ask=$i }
    if($stop -lt 0 -and $x -match '^if\(\$ans -ne \[System\.Windows\.MessageBoxResult\]::Yes\)\{ return \}$'){ $stop=$i }
    if($go -lt 0 -and $s[$i].Extent.StartOffset -le $first.Call.Extent.StartOffset -and $s[$i].Extent.EndOffset -ge $first.Call.Extent.EndOffset){ $go=$i }
}
Assert-That ($ask -ge 0 -and $stop -gt $ask -and $go -gt $stop) ('YUMRAM registers this PC only after Yes to Cloudflare''s terms: question {0}, stop {1}, registration {2}' -f $ask,$stop,$go)
$urls=[IO.File]::ReadAllText((Join-Path $repo 'Core\YumVpn.ps1'))+[IO.File]::ReadAllText((Join-Path $repo 'UI\SecurityPage.ps1'))+[IO.File]::ReadAllText((Join-Path $repo 'Core\WireGuard.ps1'))
Assert-That ($urls -match '\$script:YumWarpTermsUrl=''https://www\.cloudflare\.com/' -and $urls -match '\$script:YumWarpPrivacyUrl=''https://www\.cloudflare\.com/') 'Both links lead to Cloudflare''s own pages.'
'VpnTermsTest passed: the free VPN is set up only after Yes to Cloudflare''s terms.'
