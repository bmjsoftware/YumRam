#requires -Version 5.1
# 5.15 community results: opt-in by default, nothing personal in the payload, validation, both send routes
# (server / GitHub issue) with stand-ins - no network - weekly download, matching for this PC, the builder.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config['CommunityEndpoint']=''   # never the real results server in tests
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
$tmp=Join-Path $env:TEMP ('yum-comm-'+[guid]::NewGuid().ToString('N'));New-Item -ItemType Directory $tmp|Out-Null
$script:Yum.ConfigDirectory=$tmp;$script:Yum.ConfigFile=(Join-Path $tmp 'config.json')
try{
    # 1. Defaults: sharing is opt-in; using shared results is on.
    $def=Get-Content (Join-Path $root 'Config\default-config.json') -Raw | ConvertFrom-Json
    Assert-That (-not [bool]$def.CommunityShareResults) 'Sharing must be OFF by default.'
    Assert-That (@($def.PSObject.Properties.Name) -notcontains 'CommunityUseShared' -and (Test-YumUseSharedResults -Config @{})) 'Using shared results needs no switch: on with the update check (5.28.9).'
    Assert-That (-not [bool]$def.CommunityShareAsked) 'Not asked yet.'

    # 2. Payload: only benchmark numbers and machine facts; nothing personal.
    $kn=[pscustomobject]@{Knowledge=@(
        [pscustomobject]@{GameClass='Medium';GameKey='Medium';Hog='Saturating';GameShareNoHog=24;Low1ByLevel=[pscustomobject]@{Off=3;Gentle=8;Balanced=18;Strong=102};AvgByLevel=[pscustomobject]@{Off=4;Gentle=23;Balanced=150;Strong=176}}
        [pscustomobject]@{GameClass='Heavy';GameKey='Heavy';Hog='Bursty';GameShareNoHog=43;Low1ByLevel=[pscustomobject]@{Off=7;Gentle=9;Balanced=14;Strong=12}})}
    $p=New-YumCommunityPayload -Knowledge $kn
    Assert-That ($null -ne $p -and @($p.Results).Count -eq 2) 'Payload built from this PC''s knowledge.'
    Assert-That ((Test-YumCommunityPayload -Payload $p) -eq '') 'Own payload passes validation.'
    $text=ConvertTo-YumCommunityText -Payload $p
    foreach($s in @($env:USERNAME,$env:COMPUTERNAME,$env:USERPROFILE,$env:USERDOMAIN)){ if($s -and $s.Length -ge 3){ Assert-That ($text.IndexOf($s,[StringComparison]::OrdinalIgnoreCase) -lt 0) ("Payload must not contain '{0}'." -f $s) } }
    foreach($k in 'Path','Process','User','Computer','Email','Guid','Id"'){ Assert-That ($text -notmatch ('"{0}' -f $k)) ("Payload must not have a {0} field." -f $k) }
    Assert-That ($text -match '"Cpu"' -and $text -match '"Low1"') 'Payload has CPU and frame rates.'

    # 3. Validation rejects junk and fakes.
    $bad=ConvertTo-Json -InputObject $p -Depth 6 | ConvertFrom-Json; $bad.Results[0].Low1.Strong=99999
    Assert-That ((Test-YumCommunityPayload -Payload $bad) -match 'impossible') 'Impossible frame rates are rejected.'
    $bad2=ConvertTo-Json -InputObject $p -Depth 6 | ConvertFrom-Json; $bad2.Machine.Cores=64; $bad2.Machine.Threads=8
    Assert-That ((Test-YumCommunityPayload -Payload $bad2) -match 'core') 'Impossible core counts are rejected.'
    Assert-That ((Test-YumCommunityPayload -Payload $null) -ne '') 'Nothing is rejected.'
    # 5.28.8 (QA claim check): the test game is one of YUMRAM's own four - here and on the results server.
    $bad3=ConvertTo-Json -InputObject $p -Depth 6 | ConvertFrom-Json; $bad3.Results[0].Game='anything else'
    Assert-That ((Test-YumCommunityPayload -Payload $bad3) -match 'test game') 'Any other test game name is rejected.'
    $ok3=ConvertTo-Json -InputObject $p -Depth 6 | ConvertFrom-Json; $ok3.Results[0].Game='AllCores'; $ok4=ConvertTo-Json -InputObject $p -Depth 6 | ConvertFrom-Json; $ok4.Results[0].PSObject.Properties.Remove('Game')
    Assert-That ((Test-YumCommunityPayload -Payload $ok3) -eq '' -and (Test-YumCommunityPayload -Payload $ok4) -eq '') 'AllCores and an older copy without a game name still pass.'
    $wk=[IO.File]::ReadAllText((Join-Path $root 'Server\community-worker.js'))
    Assert-That ($wk.Contains('!["Light", "Medium", "Heavy", "AllCores"].includes(r.Game)) return "game";') -and $wk -notmatch 'Game: String\(r\.Game') 'The results server checks the test game the same way and keeps only that.'

    # 4. Sending: only to the results server (5.28.7: shared results are private, never on GitHub). Stand-ins, no network.
    function Start-Process { $script:opened='opened' }
    $script:opened='';$r=Send-YumCommunityResults -Payload $p -Poster { param($u,$b) $script:opened='posted' }
    Assert-That (-not $r.Success -and $r.NoServer -and $r.Reason -match 'results server is live' -and $script:opened -eq '') 'Without a server: nothing is sent and no browser opens.'
    $script:Yum.Config['CommunityEndpoint']='https://results.example.test'
    $script:posted=$null;$r2=Send-YumCommunityResults -Payload $p -Poster { param($u,$b) $script:posted=@($u,$b); '{"ok":true}' }
    # 5.29.0: sent without the layout spaces (20 games went over the results server's 16 KB) - the same content as shown.
    $same=((ConvertTo-Json -InputObject ($script:posted[1] | ConvertFrom-Json) -Depth 6) -eq (ConvertTo-Json -InputObject ($text | ConvertFrom-Json) -Depth 6))
    Assert-That ($r2.Success -and $script:posted[0] -eq 'https://results.example.test/submit' -and $script:posted[1] -eq (ConvertTo-YumCommunitySendText -Payload $p) -and $same -and $script:posted[1].Length -lt $text.Length) 'With a server: the shown content, without layout spaces, is POSTed to /submit.'
    $r5=Send-YumCommunityResults -Payload $p -Poster { param($u,$b) 'Hello World!' }
    Assert-That (-not $r5.Success) 'Only the results server''s own answer counts as shared (not a placeholder page).'
    $r3=Send-YumCommunityResults -Payload $p -Poster { param($u,$b) throw 'offline' }
    Assert-That (-not $r3.Success -and $r3.Reason -match 'offline') 'A failed send is reported.'
    $script:Yum.Config['CommunityEndpoint']=''
    $script:posted=$null;$r4=Send-YumCommunityResults -Payload $bad -Poster { param($u,$b) $script:posted=1 }
    Assert-That (-not $r4.Success -and $null -eq $script:posted) 'Invalid data is never sent.'

    # 5. Weekly download (stand-in), only when allowed.
    $feed=[ordered]@{Schema=1;Updated='2026-11-21';Cpus=@(
        [ordered]@{Key=(Get-YumCpuKey 'Test CPU 9000');Name='Test CPU 9000';Cores=8;Threads=16;Hybrid=$false;CacheGroups=2;Laptop=$true;Contributors=4;Knowledge=@([ordered]@{GameClass='Medium';Load='Saturating';Samples=4;Low1=[ordered]@{Off=3;Gentle=9;Balanced=20;Strong=95}})}
        [ordered]@{Key='rare cpu';Name='Rare CPU';Cores=8;Threads=16;Hybrid=$false;CacheGroups=2;Laptop=$true;Contributors=2;Knowledge=@()})}
    $json=ConvertTo-Json -InputObject $feed -Depth 8
    $script:Yum.Config['CommunityUseShared']=$false
    Assert-That (-not (Update-YumCommunityKnowledge -Force -Getter { param($u) $json })) 'Kept off from before 5.28.9: nothing is downloaded.'
    [void]$script:Yum.Config.Remove('CommunityUseShared'); $script:Yum.Config['UpdateCheckEnabled']=$false
    Assert-That (-not (Update-YumCommunityKnowledge -Force -Getter { param($u) $json })) 'Update check off: nothing is downloaded.'
    $script:Yum.Config['UpdateCheckEnabled']=$true
    Assert-That (Update-YumCommunityKnowledge -Force -Getter { param($u) $json }) 'Download saves the file.'
    Assert-That (-not (Update-YumCommunityKnowledge -Getter { param($u) throw 'should not be called' })) 'Not again within a week.'
    Assert-That (-not (Update-YumCommunityKnowledge -Force -Getter { param($u) '{"Schema":99}' })) 'A file in the wrong format is not saved.'

    # 6. Matching for this PC: exact CPU, then same layout; >= 3 contributors.
    $mine=[pscustomobject]@{Cpu='Test CPU 9000';CpuKey=(Get-YumCpuKey 'Test CPU 9000');Cores=8;Threads=16;Hybrid=$false;CacheGroups=2;Laptop=$true}
    $ck=Get-YumCommunityKnowledgeForThisPc -Machine $mine
    Assert-That ($null -ne $ck -and $ck.Contributors -eq 4 -and $ck.How -eq 'your CPU') 'Same CPU found.'
    $other=[pscustomobject]@{Cpu='Other CPU';CpuKey='other cpu';Cores=8;Threads=16;Hybrid=$false;CacheGroups=2;Laptop=$true}
    $ck2=Get-YumCommunityKnowledgeForThisPc -Machine $other
    Assert-That ($null -ne $ck2 -and $ck2.How -match 'laid out') 'Same layout used when the exact CPU is missing.'
    $lonely=[pscustomobject]@{Cpu='Lonely';CpuKey='lonely';Cores=4;Threads=4;Hybrid=$false;CacheGroups=1;Laptop=$false}
    Assert-That ($null -eq (Get-YumCommunityKnowledgeForThisPc -Machine $lonely)) 'No match -> nothing.'
    $adv=Get-YumGamingAdvice -Knowledge $ck -CurrentLevel 'Balanced' -GameAloneShare 40 -OtherShare 70
    Assert-That ($null -ne $adv -and $adv.Level -eq 'Strong' -and $adv.Reason -match 'shared by 4 people') 'Advice from shared results says where it came from.'

    # 7. Builder: medians, rejects junk, counts contributors, dedupes.
    $subs=@(); foreach($v in 90,100,400){ $s=ConvertTo-Json -InputObject $p -Depth 6 | ConvertFrom-Json; $s.Results[0].Low1.Strong=$v; $s.Machine.Cpu='Test CPU 9000'; $s.Machine.Windows=('Windows 11 build {0}' -f (22000+$v)); $subs+=$s }   # 3 different PCs
    foreach($v in 70,71,72){ $s=ConvertTo-Json -InputObject $p -Depth 6 | ConvertFrom-Json; $s.Results[0].Low1.Strong=$v; $s.Machine.Cpu='One PC CPU 5'; $subs+=$s }   # one PC, 3 results: stays private
    # 5.28.8: laptop, hybrid and cache groups are the majority's, not the first PC's (it says laptop, hybrid, 7 groups).
    for($i=0;$i -lt 3;$i++){ $subs[$i].Machine.Laptop=($i -eq 0); $subs[$i].Machine.Hybrid=($i -eq 0); $subs[$i].Machine.CacheGroups=$(if($i -eq 0){7}else{1}) }
    $subs+=($subs[0]); $junk=ConvertTo-Json -InputObject $bad -Depth 6 | ConvertFrom-Json; $subs+=$junk
    foreach($v in 50,60){ $s=ConvertTo-Json -InputObject $p -Depth 6 | ConvertFrom-Json; $s.Results[0].Low1.Strong=$v; $s.Machine.Cpu='Rare CPU 7'; $subs+=$s }   # only 2 PCs: stays private
    $ex=Join-Path $tmp 'export.json'; ConvertTo-Json -InputObject $subs -Depth 8 | Set-Content -LiteralPath $ex -Encoding UTF8
    $out=Join-Path $tmp 'community.json'
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'Tools\Build-CommunityKnowledge.ps1') -ExportFile $ex -Out $out | Out-Null
    $built=Get-Content -LiteralPath $out -Raw | ConvertFrom-Json
    # 2026-12-19 (CEO, QA): publishing is on hold - without -Out the tool stops and never writes the repository's public file.
    $pub=Join-Path $root 'Community\cpu-community.json'; $pubBefore=[IO.File]::ReadAllText($pub)
    $held=& { $ErrorActionPreference='Continue'; & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'Tools\Build-CommunityKnowledge.ps1') -ExportFile $ex 2>&1 | Out-String }
    Assert-That ($LASTEXITCODE -ne 0 -and $held -match 'on hold' -and [IO.File]::ReadAllText($pub) -eq $pubBefore) ('Without -Out the builder refuses and leaves the public file alone: {0}' -f $held)
    # QA: naming the public file, or any file inside the repository, must not get round the hold.
    $inside=Join-Path $root ('Community\hold-test-' + [guid]::NewGuid().ToString('N') + '.json')
    foreach($target in $pub,$inside,'Community\cpu-community.json',('\\?\'+$pub),('\\.\'+$pub)){
        Push-Location $root
        try{ $held=& { $ErrorActionPreference='Continue'; & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'Tools\Build-CommunityKnowledge.ps1') -ExportFile $ex -Out $target 2>&1 | Out-String } }finally{ Pop-Location }
        Assert-That ($LASTEXITCODE -ne 0 -and $held -match 'on hold' -and [IO.File]::ReadAllText($pub) -eq $pubBefore -and -not (Test-Path -LiteralPath $inside)) ('-Out inside the repository ({0}) is refused and nothing is written: {1}' -f $target,$held)
    }
    # QA: guard the result, not only the path. While the hold is on, the public file must stay the one published on 2026-11-21,
    # however anything tried to write it (line endings aside). Lifting the hold means changing this on purpose.
    $pubSha=[Security.Cryptography.SHA256]::Create()
    try{ $pubHash=([BitConverter]::ToString($pubSha.ComputeHash([Text.Encoding]::UTF8.GetBytes(([IO.File]::ReadAllText($pub) -replace "`r",''))))).Replace('-','') }finally{ $pubSha.Dispose() }
    Assert-That ($pubHash -eq 'CAAC582B7E6A109F44AE28839D679D278A3D8D79D08253148573708875B8A6D1') ('While publishing is on hold the public tips file is unchanged: {0}' -f $pubHash)
    $c=@($built.Cpus)[0]
    Assert-That (@($built.Cpus).Count -eq 1 -and -not (Get-Content -LiteralPath $out -Raw).Contains('Rare CPU') -and -not (Get-Content -LiteralPath $out -Raw).Contains('One PC CPU')) 'A CPU with fewer than 3 different PCs is not published (one PC sharing 3 times counts once).'
    Assert-That ($c.Contributors -eq 3) ('Duplicate and junk not counted: {0} contributors.' -f $c.Contributors)
    Assert-That (-not [bool]$c.Laptop -and -not [bool]$c.Hybrid -and [int]$c.CacheGroups -eq 1) ('Published machine facts are the majority''s (got laptop {0}, hybrid {1}, cache groups {2}).' -f $c.Laptop,$c.Hybrid,$c.CacheGroups)
    $mv=Get-YumMajorityMachine -Machines @([pscustomobject]@{Cores=8;Threads=16;Laptop=$true;Hybrid=$false;CacheGroups=2},[pscustomobject]@{Cores=6;Threads=12;Laptop=$false;Hybrid=$false;CacheGroups=1})
    Assert-That ($mv.Cores -eq 6 -and $mv.Threads -eq 12 -and -not $mv.Laptop -and $mv.CacheGroups -eq 1 -and $null -eq (Get-YumMajorityMachine -Machines @())) 'A tie goes to the plainer answer; cores and threads stay a pair; no PCs gives nothing.'
    $med=[double](@($c.Knowledge | Where-Object { $_.Load -eq 'Saturating' })[0].Low1.Strong)
    Assert-That ($med -eq 100) ('Median keeps one odd result (400) from moving the advice: {0}.' -f $med)
    # 7b. Shared results are never read from or put on GitHub (5.28.7).
    $tools=[IO.File]::ReadAllText((Join-Path $root 'Tools\Build-CommunityKnowledge.ps1'))+[IO.File]::ReadAllText((Join-Path $root 'Tools\Show-CommunityGames.ps1'))+[IO.File]::ReadAllText((Join-Path $root 'Core\Community.ps1'))
    Assert-That (-not $tools.Contains('api.github.com') -and -not $tools.Contains('IssuesFile') -and -not $tools.Contains('issues/new')) 'No GitHub route for shared results.'

    # 8. Wiring.
    $xaml=[IO.File]::ReadAllText((Join-Path $root 'UI\Xaml\Settings.xaml'))
    foreach($n in 'CommunityShareResults','CommunityShareNow','CpuBench','CpuCareAdaptive'){ Assert-That ($xaml -match ('x:Name="{0}"' -f $n)) ("Settings has {0}." -f $n) }
    Assert-That (-not (Test-Path (Join-Path $root '.github\ISSUE_TEMPLATE\benchmark.yml'))) 'No GitHub form for shared results.'
    $gi=[IO.File]::ReadAllText((Join-Path $root '.gitignore'))
    foreach($g in 'yumram-results*.json','results-export*.json','game-results*.csv'){ Assert-That ($gi.Contains($g)) ("Raw exports are never committed: {0}." -f $g) }
    Assert-That ((Get-Content (Join-Path $root 'Community\cpu-community.json') -Raw | ConvertFrom-Json).Schema -eq 1) 'Shared file exists in the repository.'
}finally{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
Write-Host 'CommunityTest passed.'
