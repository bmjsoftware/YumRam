#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-048): Undo for DNS works for every network adapter YUMRAM changed, and the uninstall says what stays.
# Made-up adapters in a temporary folder; no network setting is changed.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
. (Join-Path $repo 'UI\SecurityPage.ps1')
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('yum-dnsundo-'+[guid]::NewGuid().ToString('N').Substring(0,8)); [void][IO.Directory]::CreateDirectory($tmp)
$savedDir=$script:Yum.ConfigDirectory; $savedFile=$script:Yum.ConfigFile
try{
    $script:Yum.ConfigDirectory=$tmp; $script:Yum.ConfigFile=Join-Path $tmp 'config.json'
    $wifi=[pscustomobject]@{Index=7;Alias='Wi-Fi';Guid='{AAAA}';Static=$false;Servers=@('192.168.1.1')}
    $cable=[pscustomobject]@{Index=9;Alias='Ethernet';Guid='{BBBB}';Static=$true;Servers=@('192.168.1.53','192.168.1.54')}

    # 1. One record per adapter, each the first one.
    Assert-That ($null -eq (Get-YumDnsUndo) -and @(Get-YumDnsUndoList).Count -eq 0) 'Nothing changed yet.'
    Assert-That ((Save-YumDnsUndo -Adapter $wifi) -and (Save-YumDnsUndo -Adapter $cable)) 'Both are noted.'
    $again=[pscustomobject]@{Index=7;Alias='Wi-Fi';Guid='{AAAA}';Static=$true;Servers=@('1.1.1.1')}
    Assert-That (-not (Save-YumDnsUndo -Adapter $again) -and @(Get-YumDnsUndoList).Count -eq 2) 'A second change on the same adapter keeps what you had at first.'
    Assert-That ([string](Get-YumDnsUndo -Adapter $wifi).Alias -eq 'Wi-Fi' -and -not [bool](Get-YumDnsUndo -Adapter $wifi).Static) 'Wi-Fi gets its own.'
    Assert-That ((@((Get-YumDnsUndo -Adapter $cable).Servers) -join ',') -eq '192.168.1.53,192.168.1.54') 'The cable gets its own.'
    $renamed=[pscustomobject]@{Index=21;Alias='Office cable';Guid='{BBBB}'}
    Assert-That ([string](Get-YumDnsUndo -Adapter $renamed -Exact).Alias -eq 'Ethernet') 'Found by Windows'' id, also after a new name or number.'

    # 2. The line on the page offers the network in use first, then what is left.
    Assert-That ([string](New-YumDnsRow -Adapter $wifi).Data.Undo.Alias -eq 'Wi-Fi' -and [string](New-YumDnsRow -Adapter $cable).Data.Undo.Alias -eq 'Ethernet') 'The line offers the network in use.'
    Clear-YumDnsUndo -Record (Get-YumDnsUndo -Adapter $wifi)
    Assert-That ($null -eq (Get-YumDnsUndo -Adapter $wifi -Exact) -and [string](New-YumDnsRow -Adapter $wifi).Data.Undo.Alias -eq 'Ethernet') 'After Wi-Fi the cable can still be undone.'
    Clear-YumDnsUndo -Record $cable
    Assert-That (-not [IO.File]::Exists((Get-YumDnsUndoPath)) -and $null -eq (New-YumDnsRow -Adapter $wifi).Data.Undo) 'After the last one nothing is left.'

    # 3. The record of an earlier YUMRAM (one, not a list, no id) still works and is kept when another is added.
    [IO.File]::WriteAllText((Get-YumDnsUndoPath),'{"Index":7,"Alias":"Wi-Fi","Static":true,"Servers":["10.0.0.2"],"Saved":"2026-12-01T10:00:00"}')
    Assert-That (-not (Save-YumDnsUndo -Adapter $again) -and (Save-YumDnsUndo -Adapter $cable)) 'The old record counts.'
    Assert-That ((@((Get-YumDnsUndo -Adapter $wifi -Exact).Servers) -join ',') -eq '10.0.0.2' -and @(Get-YumDnsUndoList).Count -eq 2) 'The old record is kept.'
    Assert-That ((Test-YumDnsUndoFor -Record $wifi -Adapter $wifi) -and -not (Test-YumDnsUndoFor -Record $wifi -Adapter $cable) -and -not (Test-YumDnsUndoFor -Record $null -Adapter $wifi)) 'Records and adapters are matched.'

    # 3b. After "Go back to version ..." YUMRAM 5.29.0 reads these files (D-051): this is its own code, word for word.
    function Get-Undo5290 { try{ $p=Get-YumDnsUndoPath; if([IO.File]::Exists($p)){ return (Get-Content -LiteralPath $p -Raw | ConvertFrom-Json) } }catch{}; return $null }
    $o=Get-Undo5290
    Assert-That ([int]$o.Index -eq 7 -and [bool]$o.Static -and (@($o.Servers) -join ',') -eq '10.0.0.2') 'With two adapters noted, 5.29.0 still finds one record it can undo.'
    Remove-Item -LiteralPath (Get-YumDnsUndoPath) -Force   # what 5.29.0 does after its Undo
    Assert-That (@(Get-YumDnsUndoList).Count -eq 1 -and [string](Get-YumDnsUndo).Alias -eq 'Ethernet') 'The other one is still there after the next update.'
    # There it notes the cable again, with YUMRAM's own servers. What was there at first still counts.
    [IO.File]::WriteAllText((Get-YumDnsUndoPath),('{"Index":9,"Alias":"Ethernet","Static":true,"Servers":["1.1.1.1","1.0.0.1"],"Saved":"'+(Get-Date).AddMinutes(5).ToString('o')+'"}'))
    Assert-That ((@((Get-YumDnsUndo -Adapter $cable -Exact).Servers) -join ',') -eq '192.168.1.53,192.168.1.54') 'The first note wins.'
    Clear-YumDnsUndo -Record $cable; Assert-That (@(Get-YumDnsUndoList).Count -eq 0 -and -not [IO.File]::Exists((Get-YumDnsUndoMorePath))) 'Both notes for the cable are gone after Undo.'
    # The list a test build of 5.29.3 wrote is read too, and put back into the form 5.29.0 knows.
    [IO.File]::WriteAllText((Get-YumDnsUndoPath),(ConvertTo-Json -InputObject @($wifi,$cable) -Depth 3)); Save-YumDnsUndoList -Records @(Get-YumDnsUndoList)
    Assert-That (@(Get-YumDnsUndoList).Count -eq 2 -and @(Get-Undo5290).Count -eq 1) 'A list becomes one record and the rest.'
    Save-YumDnsUndoList -Records @(); Assert-That (-not [IO.File]::Exists((Get-YumDnsUndoPath))) 'Nothing left.'
    [void](Save-YumDnsUndo -Adapter $wifi); [void](Save-YumDnsUndo -Adapter $cable)

    # 4. The adapter's number is looked up now; one that isn't there gives 0. (Reads this PC's adapters, changes nothing.)
    Assert-That ((Get-YumDnsUndoIndex -Record ([pscustomobject]@{Alias='No such adapter';Guid='{CCCC}'})) -eq 0) 'Not on this PC.'
    $real=$null; foreach($n in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()){ try{ $i=[int]$n.GetIPProperties().GetIPv4Properties().Index; if($i -gt 1){ $real=[pscustomobject]@{Alias='renamed since';Guid=[string]$n.Id}; break } }catch{} }
    if($real){ Assert-That ((Get-YumDnsUndoIndex -Record $real) -eq $i) 'The number Windows uses now.' }

    if($real){
        # A record of an earlier YUMRAM after the adapter got another name: found by its number, but only while YUMRAM's own servers
        # are set there and nothing else was noted for that adapter.
        $before=[pscustomobject]@{Index=$i;Alias='name it had before';Static=$false;Servers=@()}; $oursWas=${function:Test-YumDnsLeftByYumram}
        foreach($c in @(@('1.1.1.1,1.0.0.1',$true),@('9.9.9.9 149.112.112.112',$true),@('1.1.1.1',$false),@('1.0.0.1,1.1.1.1',$false),@('1.1.1.1,8.8.8.8',$false),@('1.1.1.1,1.0.0.1,10.0.0.1',$false),@('192.168.1.53',$false),@('',$false))){
            Assert-That ((Test-YumDnsLeftByYumram -Guid 'x' -Servers $c[0]) -eq $c[1]) ('Left there by YUMRAM? "{0}"' -f $c[0])
        }
        Assert-That (-not (Test-YumDnsLeftByYumram -Guid '{no such adapter}')) 'No adapter, nothing of YUMRAM''s.'
        try{
            Clear-YumDnsUndo -Record $wifi; Clear-YumDnsUndo -Record $cable
            Set-Item function:script:Test-YumDnsLeftByYumram -Value { param([string]$Guid) $true }
            Assert-That ((Get-YumDnsUndoIndex -Record $before) -eq $i) 'An older record still leads to the renamed adapter.'
            [void](Save-YumDnsUndo -Adapter ([pscustomobject]@{Index=$i;Alias='x';Guid=$real.Guid;Static=$true;Servers=@('10.0.0.9')}))
            Assert-That ((Get-YumDnsUndoIndex -Record $before) -eq 0) 'That adapter has its own record: the older one isn''t used on it.'
            Clear-YumDnsUndo -Record $real; Set-Item function:script:Test-YumDnsLeftByYumram -Value { param([string]$Guid) $false }
            Assert-That ((Get-YumDnsUndoIndex -Record $before) -eq 0) 'Somebody''s own server or the router''s there: left alone.'
        }finally{ Set-Item function:script:Test-YumDnsLeftByYumram -Value $oursWas; [void](Save-YumDnsUndo -Adapter $wifi); [void](Save-YumDnsUndo -Adapter $cable) }
    }

    # 5. The page: the real branch, with a stand-in for the administrator step.
    $script:Asked=@()
    function Start-YumDnsChange { param([int]$Index,[string[]]$Servers) $script:Asked+=('{0}={1}' -f $Index,($Servers -join ',')); throw 'stop here' }
    function Get-YumDnsUndoIndex { param($Record) if([string]$Record.Alias -eq 'Ethernet'){ 31 }else{ 0 } }
    $sp=[IO.File]::ReadAllText((Join-Path $repo 'UI\SecurityPage.ps1'))
    $i=$sp.IndexOf("{ `$_ -in 'dnsset','dnsundo' } {"); $j=$sp.IndexOf("{ `$_ -in 'adblockon','adblockupdate','adblockoff' } {",$i); Assert-That ($i -gt 0 -and $j -gt $i) 'The branch is found.'
    $branch=[scriptblock]::Create("param(`$a,`$r,`$ui,`$State)`nswitch(`$a){`n"+$sp.Substring($i,$j-$i)+"`n}")
    $press={ param($Undo) $ui=@{Details=[pscustomobject]@{Text=''}}; $row=[pscustomobject]@{Data=[pscustomobject]@{Undo=$Undo}}; try{ & $branch 'dnsundo' $row $ui @{Ui=$ui} }catch{ if([string]$_ -ne 'stop here'){ throw } }; [string]$ui.Details.Text }
    [void](& $press (Get-YumDnsUndo -Adapter $cable -Exact)); Assert-That (($script:Asked -join '|') -eq '31=192.168.1.53,192.168.1.54') ('Undo goes to the adapter it names, by its number now: {0}' -f ($script:Asked -join '|'))
    $said=& $press (Get-YumDnsUndo -Adapter $wifi -Exact); Assert-That ($said -match 'Wi-Fi is not on this PC right now' -and $script:Asked.Count -eq 1) ('Not there: said, nothing asked: {0}' -f $said)
    $said=& $press ([pscustomobject]@{Alias='Gone';Guid='{DDDD}'}); Assert-That ($said -match 'already undone' -and $script:Asked.Count -eq 1) 'Undone already: said.'
    Assert-That ($sp -match "'Undo the DNS change \(\{0\}\)' -f") 'The button names the network.'
    Assert-That ($sp.Substring($i,$j-$i) -match 'if\(\$null -eq \$u\)\{ \$ui\.Details\.Text=''DNS not changed: YUMRAM could not note down') 'Without a record nothing is changed.'
    $script:Yum.ConfigDirectory=Join-Path $tmp 'missing'; Assert-That (-not (Save-YumDnsUndo -Adapter $cable) -and $null -eq (Get-YumDnsUndo -Adapter $cable -Exact)) 'A record that can''t be written is noticed.'; $script:Yum.ConfigDirectory=$tmp

    # 6. The uninstaller's own class reads the same file.
    $src=[IO.File]::ReadAllText((Join-Path $repo 'Launcher\YumramLauncher.cs'))
    $asm=@(Add-Type -PassThru -WarningAction SilentlyContinue -TypeDefinition ("using System;`nusing System.IO;`n"+$src.Substring($src.IndexOf('internal static class UninstallKeepsake'))))
    $m=@($asm | Where-Object { $_.Name -eq 'UninstallKeepsake' })[0].GetMethod('DnsNote',[Reflection.BindingFlags]'NonPublic,Public,Static')
    $note={ param([bool]$Quiet) [string]$m.Invoke($null,[object[]]@([string]$tmp,$Quiet)) }
    Clear-YumDnsUndo -Record $wifi; [void](Save-YumDnsUndo -Adapter ([pscustomobject]@{Index=7;Alias="Tom's Wi-Fi";Guid='{AAAA}';Static=$false;Servers=@('192.168.1.1')}))
    $n=& $note $false
    Assert-That ($n.Contains('Ethernet (before: 192.168.1.53, 192.168.1.54)') -and $n.Contains("Tom's Wi-Fi (before: automatic, from your router)") -and $n -match 'choose No, open YUMRAM > Security') ('The question: {0}' -f $n)
    $n=& $note $true; Assert-That ($n -match 'stay in use: Ethernet' -and $n -notmatch 'choose No') ('Quiet: {0}' -f $n)
    [IO.File]::Delete((Get-YumDnsUndoMorePath))   # from here on only the file an older YUMRAM writes
    [IO.File]::WriteAllText((Get-YumDnsUndoPath),'{"Index":7,"Alias":"Wi-Fi","Static":true,"Servers":["10.0.0.2"]}'); Assert-That ((& $note $false).Contains('Wi-Fi (before: 10.0.0.2)')) 'The old file is read too.'
    [IO.File]::WriteAllText((Get-YumDnsUndoPath),'not json'); Assert-That ((& $note $false) -eq '') 'An unreadable file says nothing.'
    [IO.File]::Delete((Get-YumDnsUndoPath)); Assert-That ((& $note $false) -eq '' -and (& $note $true) -eq '') 'No change, no text.'
} finally { $script:Yum.ConfigDirectory=$savedDir; $script:Yum.ConfigFile=$savedFile; Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'DnsUndoTest passed: every adapter has its own Undo, and the uninstall says which DNS stays.'
