#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# D-041 (CEO, 5.29.3): "nothing about you or your PC is sent". Tests\promises.txt names this test next to each such sentence.
#  1  the free VPN's registration: exactly which fields go to Cloudflare, and nothing else
#  2  the update check: which addresses are asked for, and with which headers
#  3  the weekly game tips: one public address, nothing added to it
#  4  the speed test: only zeros go up
#  5  the support note: not in the first 10 minutes after the start, not in a game, and nothing is sent
# Nothing goes to the internet here: every request is caught before it leaves.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
. (Join-Path $repo 'UI\Dialogs.ps1')
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path ([IO.Path]::GetFullPath($env:TEMP)) ('yum-net-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp | Out-Null
$oldDir=$script:Yum.ConfigDirectory
# What would point to this person or this PC, in a request.
$guid=''; try{ $guid=[string](Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Cryptography' -Name MachineGuid).MachineGuid }catch{}
$mine=@($env:COMPUTERNAME,$env:USERNAME,$env:USERPROFILE,$guid,[Security.Principal.WindowsIdentity]::GetCurrent().User.Value | Where-Object { $_ -and $_.Length -ge 4 })
$about={ param([string]$Text) @($mine | Where-Object { $Text.IndexOf($_,[StringComparison]::OrdinalIgnoreCase) -ge 0 }).Count }
try{
    $script:Yum.ConfigDirectory=$tmp

    # ---- 1
    $script:Sent=New-Object System.Collections.Generic.List[object]
    function Invoke-RestMethod { param($Method,$Uri,$Headers,$UserAgent,$TimeoutSec,$ContentType,[switch]$UseBasicParsing,$Body) $script:Sent.Add(@{Method=$Method;Uri=[string]$Uri;Headers=$Headers;Agent=[string]$UserAgent;Body=[Text.Encoding]::UTF8.GetString($Body)}); throw 'caught' }
    try{ [void](New-YumWarpConfig) }catch{ Assert-That ($_.Exception.Message -match 'caught') ('The registration reached the request: {0}' -f $_.Exception.Message) }
    Assert-That ($script:Sent.Count -eq 2) ('Two tries, both caught ({0}).' -f $script:Sent.Count)
    foreach($s in $script:Sent.ToArray()){
        $b=$s.Body | ConvertFrom-Json; $f=@($b.PSObject.Properties | ForEach-Object { $_.Name }) -join ','
        Assert-That ($f -eq 'key,install_id,fcm_token,tos,model,type,locale') ('The fields: {0}' -f $f)
        Assert-That ($b.install_id -eq '' -and $b.fcm_token -eq '' -and $b.model -eq 'PC' -and $b.locale -eq 'en_US') 'No ID, no model of this PC, no language of this PC.'
        Assert-That ((@($s.Headers.Keys) -join ',') -eq 'CF-Client-Version' -and $s.Agent -match '^YUMRAM(/[\d.]+)?$' -and $s.Uri -match '^https://api\.cloudflareclient\.com/v0a1922/reg$') ('Address and headers: {0}, {1}' -f $s.Uri,$s.Agent)
        Assert-That ((& $about ($s.Body+$s.Uri+$s.Agent)) -eq 0) 'Nothing that names this person or this PC.'
    }
    Remove-Item Function:\Invoke-RestMethod

    # ---- 2
    $src=(Get-Command Invoke-YumUpdateRequest).Definition; $h=@([regex]::Matches($src,"Headers\['([^']+)'\]='([^']+)'") | ForEach-Object { $_.Groups[1].Value+'='+$_.Groups[2].Value }) -join ';'
    Assert-That ($h -eq 'User-Agent=YUMRAM-Updater;Accept=application/vnd.github+json' -and $src -notmatch 'Upload|QueryString') ('The update request''s headers: {0}' -f $h)
    $script:Asked=New-Object System.Collections.Generic.List[string]
    function Invoke-YumUpdateRequest { param([string]$Url,[string]$OutFile) $script:Asked.Add($Url); throw '(404) caught' }
    [void](Get-YumUpdateInfo)
    Assert-That ($script:Asked.Count -ge 1) 'The update check asked for something.'
    # YUMRAM's own two homes on GitHub are fixed in the code; the older one can be the same word as a Windows user name.
    foreach($u in $script:Asked.ToArray()){ Assert-That ($u -match '^https://api\.github\.com/repos/[\w-]+/[\w-]+/releases' -and $u -notmatch 'version|id=' -and (& $about ($u -replace '/repos/(bmjsoftware|bigmanjer)/YumRam/','/')) -eq 0) ('A public address with nothing about this PC in it: {0}' -f $u) }

    # ---- 3
    $script:Tips=''; [void](Update-YumCommunityKnowledge -Force -Getter { param($u) $script:Tips=[string]$u; '{}' })
    Assert-That ($script:Tips -match '^https://raw\.githubusercontent\.com/bmjsoftware/YumRam/main/Community/cpu-community\.json$') ('The game tips: {0}' -f $script:Tips)
    $src=(Get-Command Update-YumCommunityKnowledge).Definition; Assert-That (@([regex]::Matches($src,'Headers\[')).Count -eq 1 -and $src -match "Headers\['User-Agent'\]='YUMRAM-Community'" -and $src -notmatch 'Upload') 'Only a name for YUMRAM goes along.'

    # ---- 4
    $src=(Get-Command Measure-YumInternetSpeed).Definition; $up=@([regex]::Matches($src,'PostAsync\([^\r\n]*?ByteArrayContent\(,\$(\w+)\)') | ForEach-Object { $_.Groups[1].Value })
    Assert-That ($up.Count -eq 2 -and @([regex]::Matches($src,'PostAsync')).Count -eq 2) 'Both uploads are found.'
    foreach($n in $up){ Assert-That (@([regex]::Matches($src,('\$'+$n+'='))).Count -eq 1 -and $src -match ('\$'+$n+'=New-Object byte\[\] ') -and $src -notmatch ('\$'+$n+'\[')) ('Upload {0}: a new, empty block, never filled with anything.' -f $n) }
    Assert-That ($src -notmatch 'COMPUTERNAME|USERNAME|MachineGuid|Headers\.Add' -and $src -match "ParseAdd\('YUMRAM-PC-care'\)") 'Only a name for YUMRAM goes along.'

    # ---- 5
    $script:Notes=0; function Show-YumToast { param($Text) $script:Notes++ }; function Update-YumConfigValue { param($Name,$Value) }
    function Get-YumGamePidToProtect { param($Snapshot) $script:GameNow }
    $script:GameNow=0; $script:Yum.Config['SupportNotes']=$true; $script:Yum.Config['SupportNoteAt']=''; $script:Yum.Config['DonateUrl']=''; $script:Yum.Window=[pscustomobject]@{IsVisible=$true}
    $script:Yum['StartedAt']=(Get-Date).AddMinutes(-9); Invoke-YumSupportNote -GainGB 2; Assert-That ($script:Notes -eq 0) 'Not soon after the start.'
    $script:Yum['StartedAt']=(Get-Date).AddMinutes(-30); $script:GameNow=5; Invoke-YumSupportNote -GainGB 2; Assert-That ($script:Notes -eq 0) 'Not during a game.'
    $script:GameNow=0; $script:Yum.Config['SupportNoteAt']=(Get-Date).AddDays(-3).ToString('o'); Invoke-YumSupportNote -GainGB 2; Assert-That ($script:Notes -eq 0) 'Not twice in a week.'
    $script:Yum.Config['SupportNoteAt']=''; Invoke-YumSupportNote -GainGB 2; Assert-That ($script:Notes -eq 1) 'Otherwise it is shown, so the lines above mean something.'
    Assert-That ((Get-Command Invoke-YumSupportNote).Definition -notmatch 'Web|Http|Upload') 'It sends nothing.'
    Write-Host 'PASS: PromiseNetworkTest'
}finally{
    $script:Yum.ConfigDirectory=$oldDir; $script:Yum.Window=$null
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
