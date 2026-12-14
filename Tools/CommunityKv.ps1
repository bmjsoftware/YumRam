#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.9: the owner reads the results server's store through Cloudflare's own KV API with a READ-ONLY API token (only
# the permission "Workers KV Storage: Read") - the server itself has no export any more. Used by Show-CommunityGames.ps1.

function Read-YumResultsKv {
    # The stored results (keys starting with -Prefix) as objects. -Invoke: a stand-in for Invoke-RestMethod (tests).
    param([Parameter(Mandatory)][string]$Account,[Parameter(Mandatory)][string]$Namespace,[string]$Token='',[string]$Prefix='sub:',[scriptblock]$Invoke=$null)
    if(-not $Token){ $Token=[string]$env:YUMRAM_KV_READ_TOKEN }
    if(-not $Token){ throw 'Give -Token or set YUMRAM_KV_READ_TOKEN (a Cloudflare API token with only "Workers KV Storage: Read").' }
    if($null -eq $Invoke){
        [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $Invoke={ param($Uri,$Headers) Invoke-RestMethod -Uri $Uri -Headers $Headers }
    }
    $base='https://api.cloudflare.com/client/v4/accounts/{0}/storage/kv/namespaces/{1}' -f [uri]::EscapeDataString($Account),[uri]::EscapeDataString($Namespace)
    $h=@{'Authorization'=('Bearer '+$Token);'User-Agent'='YUMRAM-Game-Stats'}
    $out=New-Object System.Collections.Generic.List[object]; $cursor=''
    do{
        $u='{0}/keys?limit=1000&prefix={1}' -f $base,[uri]::EscapeDataString($Prefix)
        if($cursor){ $u+='&cursor='+[uri]::EscapeDataString($cursor) }
        $page=& $Invoke $u $h
        foreach($k in @($page.result)){
            $v=& $Invoke ('{0}/values/{1}' -f $base,[uri]::EscapeDataString([string]$k.name)) $h
            if($v -is [string]){ try{ $v=$v | ConvertFrom-Json }catch{ continue } }
            if($null -ne $v){ $out.Add($v) }
        }
        $cursor=''; try{ if($null -ne $page.result_info -and $page.result_info.PSObject.Properties['cursor']){ $cursor=[string]$page.result_info.cursor } }catch{}
    }while($cursor)
    return $out.ToArray()
}
