#requires -Version 5.1
# QA, 25 Dec 2026: the published checksum file of the daily lists gets two more lines. Do the published versions still update from it?
# GITHUB'S MACHINES ONLY. It stops at once anywhere else.
# The machine's own small web server stands in for the two GitHub addresses for the time of the test (its own certificate, the hosts file),
# so that the file as it WILL be published can be given to installed versions before it is published. Everything is put back at the end.
#   - the question "what is new" is turned down, as GitHub does after 60 questions an hour;
#   - the file address gives the checksum file and the lists, first as published today (the control), then with the two new lines.
param([Parameter(Mandatory=$true)][string]$Out,[Parameter(Mandatory=$true)][string]$Pr,[string]$App='',[string]$Setup=$env:SETUP)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='PagesC'
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0; $script:Notes=0
function Import-From([string]$File,[string[]]$Names,[switch]$Types){
    $f=Join-Path $PSScriptRoot $File; $tk=$null; $er=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($f,[ref]$tk,[ref]$er); if($er.Count){ throw "$File does not parse" }
    $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
    foreach($n in $Names){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n in $File" }; $x.Extent.Text }
    if($Types){ foreach($l in [IO.File]::ReadAllLines($f)){ if($l -match '^Add-Type '){ $l } } }
}
foreach($t in @(Import-From 'GuardStatus5290.ps1' @('Say','Result','Invoke-Native','Read-LogShared','Get-LogSince','Get-YumProcs','Get-WindowAnswer','Find-All','Move-Pointer','Move-PointerToTaskbar','Find-SecurityButton') -Types)){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SecurityPage5293.ps1' @('Note','Finish','Set-Config','Stop-Yum','Start-Yum','Invoke-El','Save-Picture'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'IdentifyServices.ps1' @('Get-El','Install-Qa','Get-Text','Get-RowTexts'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'PagesA.ps1' @('New-Cond','Save-Screen','Select-Row','Get-Lists','Get-Scroll','Find-Box','Wait-Box','Get-BoxText','Push-Box','Assert-Fix','Get-In','Invoke-Case'))){ . ([scriptblock]::Create($t)) }
Add-Type -AssemblyName System.Drawing,System.Windows.Forms,UIAutomationClient,UIAutomationTypes
$pics=Join-Path $Out 'pictures'; New-Item -ItemType Directory -Path $pics -Force | Out-Null
$AE=[Windows.Automation.AutomationElement]; $TS=[Windows.Automation.TreeScope]; $CT=[Windows.Automation.ControlType]
$os=Get-CimInstance Win32_OperatingSystem; Say ('Machine: {0} build {1}, {2}; app {3}' -f $os.Caption,$os.BuildNumber,$env:PROCESSOR_ARCHITECTURE,$env:APP_COMMIT)
foreach($t in @(Import-From 'PagesC.ps1' @('Update-List','Get-Ids','Show-Rows'))){ . ([scriptblock]::Create($t)) }
$Part='ChecksumFile'; $dir=Join-Path $env:LOCALAPPDATA 'QaSum\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'
function Get-Pub([string]$Tag){
    $v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw "no published checksum for $Tag" }
    $d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $f=Join-Path $d $n; if((Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash -ne $sha){ throw "not the published file for $Tag" }; return $f
}
$tags='v5.29.0','v5.29.1','v5.29.2'; $pub=@{}; foreach($t in $tags){ $pub[$t]=Get-Pub $t }
$srv=Join-Path $Out 'srv'; New-Item -ItemType Directory -Path $srv -Force | Out-Null
$o=Invoke-Native { gh release download threat-db --repo bmjsoftware/YumRam --dir $srv --clobber --pattern 'yumram-threat-db.*' --pattern 'yumram-extension*' }; if($LASTEXITCODE){ throw ($o -join ' ') }
$enc=[Text.Encoding]::ASCII; $orig=[IO.File]::ReadAllBytes((Join-Path $srv 'yumram-threat-db.sha256')); $origT=$enc.GetString($orig)
Say ('published today: checksum file {0} bytes, {1} line(s); files: {2}' -f $orig.Length,@($origT -split "`n" | Where-Object { $_ }).Count,(@(Get-ChildItem -LiteralPath $srv | ForEach-Object { $_.Name }) -join ', '))
$new=Join-Path $Out 'new'; Copy-Item -LiteralPath $srv -Destination $new -Recurse
$tool=Join-Path $Pr 'Tools\Add-ExtensionChecksums.ps1'; if(-not (Test-Path -LiteralPath $tool)){ throw 'the request has no such script' }
$o=Invoke-Native { powershell -NoProfile -ExecutionPolicy Bypass -File $tool -Dir $new }; if($LASTEXITCODE){ throw ('the script of the request failed: '+($o -join ' ')) }
$chg=[IO.File]::ReadAllBytes((Join-Path $new 'yumram-threat-db.sha256')); $chgT=$enc.GetString($chg); $cl=@($chgT.TrimEnd("`n") -split "`n")
$first=@($origT -split "`n")[0]; $fb=$enc.GetBytes($first+"`n"); $same=($chg.Length -ge $fb.Length); if($same){ for($i=0;$i -lt $fb.Length;$i++){ if($chg[$i] -ne $fb[$i]){ $same=$false; break } } }
Result 'FILE-first-line' ($same -and $first -match '^[0-9a-f]{64}  yumram-threat-db\.zip$') ('the first line is the published one, byte for byte, with a line feed after it: {0}' -f $same)
$want=@($first); foreach($n in 'yumram-extensions.txt','yumram-extension-reasons.txt'){ $f=Join-Path $srv $n; if(Test-Path -LiteralPath $f){ $want+=('{0}  {1}' -f (Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash.ToLowerInvariant(),$n) } }
Result 'FILE-shape' (($cl -join '|') -eq ($want -join '|') -and $chgT -notmatch "`r" -and $chgT.EndsWith("`n") -and -not $chgT.EndsWith("`n`n")) ('today: the zip''s line and one line for each list that is published today ({2} of 2), with the checksums of the published lists, line feeds only, no empty line: {0} line(s), {1} bytes' -f $cl.Count,$chg.Length,($want.Count-1))
$o=Invoke-Native { powershell -NoProfile -ExecutionPolicy Bypass -File $tool -Dir $new }; $again=[IO.File]::ReadAllBytes((Join-Path $new 'yumram-threat-db.sha256'))
Result 'FILE-twice' ($LASTEXITCODE -eq 0 -and [Convert]::ToBase64String($again) -eq [Convert]::ToBase64String($chg)) 'run a second time the script leaves the file exactly as it was'
$mm=[regex]::Matches($chgT,'(?m)^([0-9a-fA-F]{64})\s+\*?yumram-threat-db\.zip\s*$'); Result 'FILE-old-expression' ($mm.Count -eq 1 -and $first.StartsWith($mm[0].Groups[1].Value)) ('the expression 5.29.0 to 5.29.2 use finds the zip''s line once: {0}' -f $mm.Count)

# the state after the new version's build: the reasons file is published too (today it isn't), so the file has three lines
$three=''; $rf=Join-Path $App 'Core\Rules\extension-reasons.txt'
if($want.Count -lt 3 -and $App -and (Test-Path -LiteralPath $rf)){
    $three=Join-Path $Out 'three'; Copy-Item -LiteralPath $srv -Destination $three -Recurse; Copy-Item -LiteralPath $rf -Destination (Join-Path $three 'yumram-extension-reasons.txt')
    $o=Invoke-Native { powershell -NoProfile -ExecutionPolicy Bypass -File $tool -Dir $three }; $t3=$enc.GetString([IO.File]::ReadAllBytes((Join-Path $three 'yumram-threat-db.sha256'))); $l3=@($t3.TrimEnd("`n") -split "`n")
    $w3=@($want)+('{0}  yumram-extension-reasons.txt' -f (Get-FileHash -LiteralPath $rf -Algorithm SHA256).Hash.ToLowerInvariant())
    Result 'FILE-shape-three' ($LASTEXITCODE -eq 0 -and ($l3 -join '|') -eq ($w3 -join '|') -and $w3.Count -eq 3 -and $t3 -notmatch "`r" -and $t3.EndsWith("`n") -and -not $t3.EndsWith("`n`n")) ('with a reasons file beside the list (the one the new version carries, as a stand-in): three lines, the zip''s first and unchanged: {0} line(s)' -f $l3.Count)
    $m3=[regex]::Matches($t3,'(?m)^([0-9a-fA-F]{64})\s+\*?yumram-threat-db\.zip\s*$'); Result 'FILE-old-expression-three' ($m3.Count -eq 1 -and $first.StartsWith($m3[0].Groups[1].Value)) ('the expression 5.29.0 to 5.29.2 use finds the zip''s line once in the three-line file: {0}' -f $m3.Count)
}elseif($want.Count -eq 3){ Say 'the reasons file is published today, so "changed" already is the three-line file' }else{ Note 'no reasons file to stand in: the three-line file was not tried' }

# the stand-in for the two addresses
$ctl=Join-Path $Out 'ctl'; New-Item -ItemType Directory -Path $ctl -Force | Out-Null; $which=Join-Path $ctl 'which'; [IO.File]::WriteAllText($which,$srv); $slog=Join-Path $Out 'server-requests.txt'; [IO.File]::WriteAllText($slog,'')
$code=@'
$l=New-Object Net.HttpListener; $l.Prefixes.Add('https://+:443/'); $l.Start()
while($true){ $c=$l.GetContext(); $h=[string]$c.Request.UserHostName; $p=$c.Request.Url.AbsolutePath; $st=404; $b=New-Object byte[] 0
  try{
    if($h -like 'api.github.com*'){ $st=403; $b=[Text.Encoding]::UTF8.GetBytes('{"message":"API rate limit exceeded"}') }
    elseif($p -match '^/bmjsoftware/YumRam/releases/download/threat-db/([A-Za-z0-9.\-]+)$'){ $f=Join-Path ([IO.File]::ReadAllText('WHICH').Trim()) $Matches[1]; if([IO.File]::Exists($f)){ $st=200; $b=[IO.File]::ReadAllBytes($f) } }
    Add-Content -LiteralPath 'SLOG' -Value ('{0} {1} {2} {3}' -f $c.Request.HttpMethod,$h,$p,$st)
    $c.Response.StatusCode=$st; $c.Response.ContentLength64=$b.Length; if($b.Length){ $c.Response.OutputStream.Write($b,0,$b.Length) }
  }catch{}
  try{ $c.Response.Close() }catch{} }
'@
$code=$code.Replace('WHICH',$which).Replace('SLOG',$slog)
$hosts=Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'; $hosts0=[IO.File]::ReadAllBytes($hosts); $server=$null; $cert=$null
function Test-Version([string]$Name,[string]$File,[bool]$IsNew){
    Stop-Yum; Install-Qa $File; Set-Config @{ClamAutoUpdate=$false}
    foreach($w in 'published','changed','three'){
        if(($IsNew -and $w -eq 'published') -or ($w -eq 'three' -and -not $three)){ continue }
        Stop-Yum; $db=Join-Path $dir 'threat-db'; foreach($x in $db,($db+'.previous'),($db+'.new')){ if(Test-Path -LiteralPath $x){ Remove-Item -LiteralPath $x -Recurse -Force } }   # 25 Dec: all three, or YUMRAM puts the last good database back at its start
        $l0=$(if(Test-Path -LiteralPath $logf){ @(Read-LogShared $logf).Count }else{ 0 })
        [IO.File]::WriteAllText($which,$(switch($w){ 'changed' { $new } 'three' { $three } default { $srv } })); $m0=@([IO.File]::ReadAllLines($slog)).Count
        Start-Yum; $s=Update-List "u-$Name-$w"; Stop-Yum
        $req=@([IO.File]::ReadAllLines($slog) | Select-Object -Skip $m0); $api=@($req | Where-Object { $_ -match ' api\.github\.com\S* \S+ 403$' }).Count
        $gs=@($req | Where-Object { $_ -match 'yumram-threat-db\.sha256 200$' }).Count; $gz=@($req | Where-Object { $_ -match 'yumram-threat-db\.zip 200$' }).Count; $ge=@($req | Where-Object { $_ -match 'yumram-extensions\.txt 200$' }).Count; $gr=@($req | Where-Object { $_ -match 'yumram-extension-reasons\.txt 200$' }).Count
        $back=@(@(Read-LogShared $logf) | Select-Object -Skip $l0 | Where-Object { $_ -match 'last good database is back' }).Count; $rules=@(Get-ChildItem -LiteralPath $db -Recurse -File -ErrorAction SilentlyContinue).Count; $ids=Get-Ids (Join-Path $db 'extensions.txt')
        $ok=($s -match '\d+ rule files' -and $back -eq 0 -and $s -notmatch '(?i)not updated' -and $api -ge 1 -and $gs -ge 1 -and $gz -ge 1 -and $rules -ge 50)
        $t=('YUMRAM {0}, the question turned down ({1} times), the checksum file {2}: read {3}, zip fetched {4}, list fetched {5}, reasons fetched {9}; last good database put back {10} times; files in its database folder {6}, extension IDs {7}; the page says "{8}"' -f $Name,$api,$w,$gs,$gz,$ge,$rules,$ids,$s,$gr,$back)
        if($w -eq 'published'){ Say ('CONTROL '+$t); if(-not $ok){ throw 'the control with the file as published today did not update, so this machine shows nothing' } }
        elseif($IsNew){ Result $(if($w -eq 'three'){ 'FILE-new-extension-list-three' }else{ 'FILE-new-extension-list' }) ($ok -and $ids -ge 1000 -and $s -notmatch '(?i)extensions was not updated') $t }
        else{ Result $(if($w -eq 'three'){ "FILE-$Name-updates-three" }else{ "FILE-$Name-updates" }) $ok $t }
    }
}
try{
    if(@(Get-NetTCPConnection -LocalPort 443 -State Listen -ErrorAction SilentlyContinue).Count){ throw 'port 443 is taken on this machine' }
    $cert=New-SelfSignedCertificate -DnsName 'github.com','api.github.com' -CertStoreLocation 'Cert:\LocalMachine\My' -NotAfter (Get-Date).AddDays(1)
    $rs=New-Object Security.Cryptography.X509Certificates.X509Store('Root','LocalMachine'); $rs.Open('ReadWrite'); $rs.Add((New-Object Security.Cryptography.X509Certificates.X509Certificate2 (,$cert.RawData))); $rs.Close()
    $o=Invoke-Native { netsh http add sslcert ipport=0.0.0.0:443 "certhash=$($cert.Thumbprint)" 'appid={5f0c1a7e-0186-4000-8000-000000000186}' }; if($LASTEXITCODE){ throw ('the certificate could not be bound: '+($o -join ' ')) }
    $server=Start-Process powershell.exe -ArgumentList '-NoProfile','-EncodedCommand',([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($code))) -PassThru -WindowStyle Hidden
    [IO.File]::AppendAllText($hosts,"`r`n127.0.0.1 api.github.com`r`n127.0.0.1 github.com`r`n"); Clear-DnsClientCache; Start-Sleep 6
    [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
    $wc=New-Object Net.WebClient; $got=''; try{ $got=$wc.DownloadString('https://github.com/bmjsoftware/YumRam/releases/download/threat-db/yumram-threat-db.sha256') }catch{ throw ('the stand-in does not answer: '+$_.Exception.Message) }
    $apiNo=$false; try{ [void]$wc.DownloadString('https://api.github.com/repos/bmjsoftware/YumRam/releases/tags/threat-db') }catch{ $apiNo=($_.Exception.Message -match '403') }; $wc.Dispose()
    if($got -ne $origT -or -not $apiNo){ throw ('the stand-in gives something else: file as published {0}, question turned down {1}' -f ($got -eq $origT),$apiNo) }
    Say 'stand-in: the file address gives the published checksum file, the question is turned down with 403'
    foreach($t in $tags){ $n=$t.TrimStart('v'); try{ Test-Version $n $pub[$t] $false }catch{ Result "FILE-$n-updates" $false ('error: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); Save-Screen "error-$n" } }
    if($Setup -and (Test-Path -LiteralPath $Setup)){ try{ Test-Version 'new' $Setup $true }catch{ Result 'FILE-new-extension-list' $false ('error: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); Save-Screen 'error-new' } }
}catch{ Result 'FILE-machine' $false ('error: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber) }
finally{
    try{ Stop-Yum }catch{}; [IO.File]::WriteAllBytes($hosts,$hosts0); Clear-DnsClientCache
    if($server){ try{ $server.Kill() }catch{} }
    [void](Invoke-Native { netsh http delete sslcert ipport=0.0.0.0:443 })
    if($cert){ foreach($sn in 'Root','My'){ try{ $x=New-Object Security.Cryptography.X509Certificates.X509Store($sn,'LocalMachine'); $x.Open('ReadWrite'); foreach($c in @($x.Certificates | Where-Object { $_.Thumbprint -eq $cert.Thumbprint })){ $x.Remove($c) }; $x.Close() }catch{} } }
    Say ('put back: hosts file, certificate, binding; requests the stand-in saw: {0}' -f @([IO.File]::ReadAllLines($slog)).Count)
}
Show-Rows; Finish
