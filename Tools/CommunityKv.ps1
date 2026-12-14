#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.9: the owner reads the results server's store through Cloudflare's own KV API with a READ-ONLY API token (only
# the permission "Workers KV Storage: Read") - the server itself serves nothing but POST /submit. The token is read only
# from the YUMRAM_KV_READ_TOKEN environment variable (never a parameter: it would land in PowerShell's history) and is
# sent only to api.cloudflare.com. Used by Show-CommunityGames.ps1 and Build-CommunityKnowledge.ps1.

function Get-YumResultsKvBase {
    param([Parameter(Mandatory)][string]$Account,[Parameter(Mandatory)][string]$Namespace)
    return ('https://api.cloudflare.com/client/v4/accounts/{0}/storage/kv/namespaces/{1}' -f [uri]::EscapeDataString($Account),[uri]::EscapeDataString($Namespace))
}

function Get-YumResultsKvHeaders {
    $t=[string]$env:YUMRAM_KV_READ_TOKEN
    if(-not $t){ throw 'Set YUMRAM_KV_READ_TOKEN to a Cloudflare API token with only "Workers KV Storage: Read" (see Docs/COMMUNITY.md).' }
    return @{'Authorization'=('Bearer '+$t);'User-Agent'='YUMRAM-Game-Stats'}
}

function Get-YumResultsKvInvoke {
    param([scriptblock]$Invoke)
    if($null -ne $Invoke){ return $Invoke }
    [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    return { param($Uri,$Headers) Invoke-RestMethod -Uri $Uri -Headers $Headers }
}

function Read-YumResultsKvValue {
    # One stored value (JSON) as an object, $null when it is not there. -Invoke: a stand-in for Invoke-RestMethod (tests).
    param([Parameter(Mandatory)][string]$Account,[Parameter(Mandatory)][string]$Namespace,[Parameter(Mandatory)][string]$Key,[scriptblock]$Invoke=$null)
    $h=Get-YumResultsKvHeaders; $inv=Get-YumResultsKvInvoke -Invoke $Invoke
    $v=& $inv ('{0}/values/{1}' -f (Get-YumResultsKvBase -Account $Account -Namespace $Namespace),[uri]::EscapeDataString($Key)) $h
    if($v -is [string]){ try{ $v=$v | ConvertFrom-Json }catch{ return $null } }
    return $v
}

function Read-YumResultsKv {
    # The stored results (keys starting with -Prefix) as objects. -Invoke: a stand-in for Invoke-RestMethod (tests).
    param([Parameter(Mandatory)][string]$Account,[Parameter(Mandatory)][string]$Namespace,[string]$Prefix='sub:',[scriptblock]$Invoke=$null)
    $h=Get-YumResultsKvHeaders; $inv=Get-YumResultsKvInvoke -Invoke $Invoke
    $base=Get-YumResultsKvBase -Account $Account -Namespace $Namespace
    $out=New-Object System.Collections.Generic.List[object]; $cursor=''
    do{
        $u='{0}/keys?limit=1000&prefix={1}' -f $base,[uri]::EscapeDataString($Prefix)
        if($cursor){ $u+='&cursor='+[uri]::EscapeDataString($cursor) }
        $page=& $inv $u $h
        foreach($k in @($page.result)){
            $v=Read-YumResultsKvValue -Account $Account -Namespace $Namespace -Key ([string]$k.name) -Invoke $inv
            if($null -ne $v){ $out.Add($v) }
        }
        $cursor=''; try{ if($null -ne $page.result_info -and $page.result_info.PSObject.Properties['cursor']){ $cursor=[string]$page.result_info.cursor } }catch{}
    }while($cursor)
    return $out.ToArray()
}
