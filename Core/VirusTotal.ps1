#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
#
# 5.28.5 (user: "any way to integrate VirusTotal into the scanner, it's catching a lot of stuff that aren't viruses").
# A second opinion from VirusTotal (about 70 antivirus engines) on a file YUMRAM flagged.
#  - Off unless you add your own free VirusTotal API key (VirusTotal's free API is for personal, non-commercial use:
#    4 lookups a minute, 500 a day per key - so every user has their own key; YUMRAM ships none).
#  - Only the file's SHA-256 fingerprint is sent - never the file, its name or its path. Nothing is ever uploaded.
#  - The key is kept encrypted for this Windows account (DPAPI) and never written to a log.
#  - Without a key, "Check on VirusTotal" opens the file's page in the browser (also only the fingerprint, in the address).

$script:YumVtApi='https://www.virustotal.com/api/v3/files/'
$script:YumVtKeyPage='https://www.virustotal.com/gui/my-apikey'
$script:YumVtMinGapSeconds=16   # free API: 4 a minute

function Get-YumVirusTotalKey {
    # The saved key in plain text ('' when there is none or it cannot be read on this account).
    try{
        $p=[string]$script:Yum.Config['VirusTotalKeyProtected']; if(-not $p){ return '' }
        Add-Type -AssemblyName System.Security -ErrorAction SilentlyContinue
        $b=[Security.Cryptography.ProtectedData]::Unprotect([Convert]::FromBase64String($p),[Text.Encoding]::UTF8.GetBytes('YUMRAM-VirusTotal'),[Security.Cryptography.DataProtectionScope]::CurrentUser)
        return [Text.Encoding]::UTF8.GetString($b)
    }catch{ return '' }
}
function Test-YumVirusTotalKeyText { param([string]$Key) return ([string]$Key -match '^[0-9a-fA-F]{64}$') }
function Test-YumVirusTotalReady { return [bool](Get-YumVirusTotalKey) }
function Set-YumVirusTotalKey {
    # Saves the key encrypted for this Windows account; '' removes it. Returns @{Ok;Text}.
    param([string]$Key)
    $k=([string]$Key).Trim()
    if(-not $k){ Update-YumConfigValue -Name VirusTotalKeyProtected -Value ''; return [pscustomobject]@{Ok=$true;Text='VirusTotal key removed. YUMRAM no longer asks VirusTotal by itself.'} }
    if(-not (Test-YumVirusTotalKeyText $k)){ return [pscustomobject]@{Ok=$false;Text='That is not a VirusTotal API key - it is 64 letters and numbers. Copy it from your VirusTotal account page (API key).'} }
    try{
        Add-Type -AssemblyName System.Security -ErrorAction SilentlyContinue
        $b=[Security.Cryptography.ProtectedData]::Protect([Text.Encoding]::UTF8.GetBytes($k),[Text.Encoding]::UTF8.GetBytes('YUMRAM-VirusTotal'),[Security.Cryptography.DataProtectionScope]::CurrentUser)
        Update-YumConfigValue -Name VirusTotalKeyProtected -Value ([Convert]::ToBase64String($b))
        return [pscustomobject]@{Ok=$true;Text='VirusTotal key saved (encrypted for your Windows account). After each scan YUMRAM asks VirusTotal about what it found.'}
    }catch{ return [pscustomobject]@{Ok=$false;Text=('The key could not be saved: {0}' -f $_.Exception.Message)} }
}

function Get-YumVirusTotalCachePath { return (Join-Path ([string]$script:Yum.ConfigDirectory) 'virustotal-cache.json') }
function Get-YumVirusTotalCache {
    $h=@{}
    try{ $p=Get-YumVirusTotalCachePath; if([IO.File]::Exists($p)){ foreach($x in @([IO.File]::ReadAllText($p) | ConvertFrom-Json | ForEach-Object { $_ })){ if($x -and [string]$x.Sha256 -match '^[0-9a-f]{64}$'){ $h[[string]$x.Sha256]=$x } } } }catch{}
    return $h
}
function Save-YumVirusTotalCache {
    param([hashtable]$Cache)
    try{ $all=@($Cache.Values | Sort-Object { [string]$_.Checked } | Select-Object -Last 500); [IO.File]::WriteAllText((Get-YumVirusTotalCachePath),(ConvertTo-Json -InputObject @($all) -Depth 4)) }catch{}
}

function ConvertFrom-YumVirusTotalReport {
    # The part of VirusTotal's file report YUMRAM uses: counts, engines that flag it, when VirusTotal first saw it.
    param($Json,[string]$Sha256)
    $a=$Json.data.attributes; $st=$a.last_analysis_stats
    $mal=[int]$st.malicious; $sus=[int]$st.suspicious; $tot=0; foreach($n in 'malicious','suspicious','undetected','harmless'){ try{ $tot+=[int]$st.$n }catch{} }
    $names=@(); try{ foreach($p in $a.last_analysis_results.PSObject.Properties){ if([string]$p.Value.category -in 'malicious','suspicious'){ $names+=('{0}: {1}' -f $p.Name,[string]$p.Value.result) } } }catch{}
    $first=$null; try{ if($a.first_submission_date){ $first=[DateTimeOffset]::FromUnixTimeSeconds([long]$a.first_submission_date).UtcDateTime } }catch{}
    return [pscustomobject]@{Sha256=$Sha256;Found=$true;Malicious=$mal;Suspicious=$sus;Engines=$tot;Flagged=@($names | Select-Object -First 6);FirstSeen=$(if($first){$first.ToString('o')}else{''});Checked=(Get-Date).ToUniversalTime().ToString('o')}
}

function Get-YumVirusTotalVerdict {
    # Plain words for a lookup, and whether YUMRAM may stop counting the find (Clean).
    # Clean = VirusTotal has known the file for a week or more, at least 30 engines checked it, and none flags it.
    param($Report)
    if($null -eq $Report){ return [pscustomobject]@{Clean=$false;Bad=$false;Text='VirusTotal did not answer.'} }
    if(-not [bool]$Report.Found){ return [pscustomobject]@{Clean=$false;Bad=$false;Text='VirusTotal has never seen this exact file, so it cannot say. Brand-new or rare files are like that - if you do not know where it came from, quarantine it.'} }
    $old=$false; try{ $old=([string]$Report.FirstSeen -and ((Get-Date).ToUniversalTime()-[datetime]::Parse([string]$Report.FirstSeen,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind)).TotalDays -ge 7) }catch{}
    $m=[int]$Report.Malicious; $s=[int]$Report.Suspicious; $n=[int]$Report.Engines
    if($m -eq 0 -and $s -eq 0 -and $n -ge 30 -and $old){ return [pscustomobject]@{Clean=$true;Bad=$false;Text=('VirusTotal: none of {0} antivirus engines flag it - a false alarm. YUMRAM no longer counts it.' -f $n)} }
    if($m -eq 0 -and $s -eq 0){ return [pscustomobject]@{Clean=$false;Bad=$false;Text=('VirusTotal: none of {0} engines flag it, but it is new to VirusTotal - keep an eye on it.' -f $n)} }
    if($m -le 2){ return [pscustomobject]@{Clean=$false;Bad=$false;Text=('VirusTotal: {0} of {1} engines flag it ({2}). A few flags are often false alarms; if you do not know the file, quarantine it.' -f ($m+$s),$n,(@($Report.Flagged) -join '; '))} }
    return [pscustomobject]@{Clean=$false;Bad=$true;Text=('VirusTotal: {0} of {1} antivirus engines flag it as malware. Quarantine it.' -f ($m+$s),$n)}
}

function Invoke-YumVirusTotalLookup {
    # One file fingerprint -> VirusTotal's report (cached 7 days). Returns @{Ok;Report;Text}; never sends anything else.
    param([Parameter(Mandatory=$true)][string]$Sha256,[switch]$NoCache)
    $h=$Sha256.ToLowerInvariant()
    if($h -notmatch '^[0-9a-f]{64}$'){ return [pscustomobject]@{Ok=$false;Report=$null;Text='Not a file fingerprint.'} }
    $cache=Get-YumVirusTotalCache
    if(-not $NoCache -and $cache.ContainsKey($h)){ try{ if(((Get-Date).ToUniversalTime()-[datetime]::Parse([string]$cache[$h].Checked,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind)).TotalDays -lt 7){ return [pscustomobject]@{Ok=$true;Report=$cache[$h];Text=''} } }catch{} }
    $key=Get-YumVirusTotalKey; if(-not $key){ return [pscustomobject]@{Ok=$false;Report=$null;Text='No VirusTotal key yet.'} }
    # Free API: at most 4 a minute.
    try{ $last=[datetime]$script:Yum['VirusTotalLast']; $wait=$script:YumVtMinGapSeconds-((Get-Date)-$last).TotalSeconds; if($wait -gt 0){ Start-Sleep -Milliseconds ([int]($wait*1000)) } }catch{}
    $script:Yum['VirusTotalLast']=Get-Date
    [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $rq=[Net.HttpWebRequest][Net.WebRequest]::Create($script:YumVtApi+$h)
    $rq.Method='GET'; $rq.Timeout=20000; $rq.UserAgent='YUMRAM'; $rq.Headers['x-apikey']=$key; $rq.Accept='application/json'
    $rep=$null
    try{
        $resp=$rq.GetResponse(); try{ $sr=New-Object IO.StreamReader($resp.GetResponseStream()); $json=$sr.ReadToEnd() | ConvertFrom-Json }finally{ $resp.Close() }
        $rep=ConvertFrom-YumVirusTotalReport -Json $json -Sha256 $h
    }catch [Net.WebException]{
        $code=0; try{ $code=[int]$_.Exception.Response.StatusCode }catch{}
        switch($code){
            404 { $rep=[pscustomobject]@{Sha256=$h;Found=$false;Malicious=0;Suspicious=0;Engines=0;Flagged=@();FirstSeen='';Checked=(Get-Date).ToUniversalTime().ToString('o')} }
            401 { return [pscustomobject]@{Ok=$false;Report=$null;Text='VirusTotal did not accept the key. Copy it again from your VirusTotal account (API key) and save it.'} }
            403 { return [pscustomobject]@{Ok=$false;Report=$null;Text='VirusTotal did not accept the key. Copy it again from your VirusTotal account (API key) and save it.'} }
            429 { return [pscustomobject]@{Ok=$false;Report=$null;Text='VirusTotal''s free limit is used up for now (4 a minute, 500 a day). Try again later.'} }
            default { return [pscustomobject]@{Ok=$false;Report=$null;Text='VirusTotal could not be reached - check the internet connection.'} }
        }
    }catch{ return [pscustomobject]@{Ok=$false;Report=$null;Text='VirusTotal could not be reached - check the internet connection.'} }
    $cache[$h]=$rep; Save-YumVirusTotalCache -Cache $cache
    return [pscustomobject]@{Ok=$true;Report=$rep;Text=''}
}

function Test-YumVirusTotalClean {
    # True when a cached VirusTotal answer says this fingerprint is a false alarm (see Get-YumVirusTotalVerdict).
    param([string]$Sha256,[hashtable]$Cache=$null)
    if(-not $Sha256){ return $false }
    if($null -eq $Cache){ $Cache=Get-YumVirusTotalCache }
    $r=$Cache[$Sha256.ToLowerInvariant()]; if($null -eq $r){ return $false }
    return [bool](Get-YumVirusTotalVerdict -Report $r).Clean
}

function Invoke-YumVirusTotalForFinds {
    # After a scan (background): asks VirusTotal about up to -Max flagged files (only real files; not files inside archives
    # and not finds in memory). Returns one @{Path;Threat;Sha256;Ok;Verdict;Text} per file asked.
    param([object[]]$Found,[int]$Max=8)
    $out=New-Object System.Collections.Generic.List[object]
    if(-not (Test-YumVirusTotalReady)){ return @() }
    $seen=@{}
    foreach($f in @($Found)){
        if($out.Count -ge $Max){ break }
        $p=[string]$f.Path; if(-not $p -or $p -match '>' -or [string]$f.Layer -eq 'memory' -or $seen.ContainsKey($p) -or -not [IO.File]::Exists($p)){ continue }
        $seen[$p]=$true
        $sha=''; try{ $sha=(Get-FileHash -LiteralPath $p -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant() }catch{ continue }
        $r=Invoke-YumVirusTotalLookup -Sha256 $sha
        $v=$(if($r.Ok){ Get-YumVirusTotalVerdict -Report $r.Report }else{ $null })
        $out.Add([pscustomobject]@{Path=$p;Threat=[string]$f.Threat;Sha256=$sha;Ok=[bool]$r.Ok;Clean=$(if($v){[bool]$v.Clean}else{$false});Bad=$(if($v){[bool]$v.Bad}else{$false});Text=$(if($v){[string]$v.Text}else{[string]$r.Text})})
        if(-not $r.Ok -and [string]$r.Text -match 'key|limit'){ break }
    }
    return $out.ToArray()
}
