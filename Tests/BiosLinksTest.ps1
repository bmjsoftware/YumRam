#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-015): the BIOS button on the Updates page opens the page of exactly this board. A stand-in answers for ASUS's
# site the way it answered on 22 Dec 2026 (an error for a name it doesn't know): this test never goes online.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
. (Join-Path $repoRoot 'Core\DeviceUpdates.ps1')
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

$script:Pages=@('rog strix b550-f gaming','rog strix b550-f gaming (wi-fi)','tuf gaming b650-plus','prime z790-p wifi d4','prime h310m-e r2.0csm','fa706ic')
$script:Models=@{'rog strix b550-f gaming'='BIOS|3646';'rog strix b550-f gaming (wi-fi)'='BIOS|3636';'tuf gaming b650-plus'='BIOS|4016';'prime z790-p wifi d4'='BIOS|1846';'prime h310m-e r2.0/csm'='BIOS|3207';'fa706ic'='BIOS Update (Windows)|302';'only listed board'='BIOS|100'}
$script:Asked=New-Object System.Collections.Generic.List[string]; $script:Offline=$false; $script:SentOn=''; $script:OtherModel=''; $script:Slow=0
function Invoke-WebRequest { param([string]$Uri,[string]$Method='Get',[switch]$UseBasicParsing,[int]$TimeoutSec,[string]$UserAgent)
    $script:Asked.Add($Uri); if($script:Slow){ Start-Sleep -Seconds $script:Slow }
    if($script:Offline){ throw 'The remote name could not be resolved' }
    if($Uri -match '/supportonly/([^/]+)/helpdesk_bios/$'){
        if($Method -ne 'Head'){ throw 'The whole page is not needed.' }
        $n=[uri]::UnescapeDataString($Matches[1]); if($script:Pages -notcontains $n){ throw 'The remote server returned an error: (500) Internal Server Error.' }
        return [pscustomobject]@{StatusCode=200;BaseResponse=[pscustomobject]@{ResponseUri=[uri]$(if($script:SentOn){$script:SentOn}else{$Uri})}}
    }
    if($Uri -match '[?&]model=([^&]+)&'){
        $n=[uri]::UnescapeDataString($Matches[1]); if(-not $script:Models.ContainsKey($n)){ return [pscustomobject]@{Content='{"Status":"FAIL","Message":"Input string was not in a correct format.","Result":null}'} }
        $p=$script:Models[$n] -split '\|'; $about=$(if($script:OtherModel){$script:OtherModel}else{$n.ToUpperInvariant()})
        return [pscustomobject]@{Content=('{{"Status":"SUCCESS","Result":{{"Count":1,"Model":"{0}","Obj":[{{"Name":"{1}","Files":[{{"Version":"{2}","ReleaseDate":"2026/10/19","FileSize":"16 MB","Title":"","DownloadUrl":{{"Global":"/pub/ASUS/x/{2}.zip"}}}}]}}]}}}}' -f $about,$p[0],$p[1])}
    }
    throw "Not expected: $Uri"
}
$link={ param([string]$Board,[string]$Model='System Product Name')
    $f=Find-YumAsusBios -Names (Get-YumAsusModelNames -Board $Board -Model $Model)
    [pscustomobject]@{Url=(Get-YumVendorSupportUrl -Manufacturer 'ASUSTeK COMPUTER INC.' -Model $Model -Board $Board -AsusName $f.Name);Latest=$f.Latest;Name=$f.Name} }
try{
    # --- 1 and 2: boards with spaces and brackets
    foreach($c in @(@('ROG STRIX B550-F GAMING','rog%20strix%20b550-f%20gaming','3646'),@('TUF GAMING B650-PLUS','tuf%20gaming%20b650-plus','4016'),@('ROG STRIX B550-F GAMING (WI-FI)','(wi-fi)','3636'),@('PRIME Z790-P WIFI (D4)','prime%20z790-p%20wifi%20d4','1846'),@('PRIME H310M-E R2.0/CSM','prime%20h310m-e%20r2.0csm','3207'))){
        $r=& $link $c[0]; $u=[string]$r.Url
        Assert-That ($u -like 'https://www.asus.com/supportonly/*/helpdesk_bios/' -and ($u -like ('*'+$c[1]+'/*') -or [uri]::UnescapeDataString($u) -like ('*'+$c[1]+'/*'))) ('{0} opens its own BIOS page ({1}).' -f $c[0],$u)
        Assert-That ($u -notmatch '\s' -and [uri]::IsWellFormedUriString($u,[UriKind]::Absolute)) ('{0}: a correct address ({1}).' -f $c[0],$u)
        Assert-That ($null -ne $r.Latest -and $r.Latest.Version -eq $c[2] -and $r.Latest.Url -like 'https://dlcdnets.asus.com/pub/*') ('{0}: the newest BIOS is found by the full name.' -f $c[0])
    }
    # --- 3: a laptop, as before
    $r=& $link 'FA706IC' 'ASUS TUF Gaming F17 FA706IC_FA706IC'; Assert-That ($r.Url -eq 'https://www.asus.com/supportonly/fa706ic/helpdesk_bios/' -and $r.Latest.Kind -eq 'Windows BIOS updater') 'A laptop''s code opens its page.'
    $r=& $link 'Some Board Text' 'ASUS TUF Gaming F17 FA706IC_FA706IC'; Assert-That ($r.Name -eq 'FA706IC') 'A board name ASUS does not know: the laptop''s code from the model is tried.'
    # --- 4: not known, not reachable, or sent on to a general page: a web search with the full name, never another board
    $search='https://duckduckgo.com/?q=ASUS%20ROG%20STRIX%20B999-Z%20NOTREAL%20BIOS%20download'
    $r=& $link 'ROG STRIX B999-Z NOTREAL'; Assert-That ($r.Url -eq $search -and $null -eq $r.Latest) ('Unknown board: a web search with the full name ({0}).' -f $r.Url)
    $script:Asked.Clear(); $r=& $link 'ROG STRIX B550-F GAMING NEW'; Assert-That ($r.Name -eq '' -and @($script:Asked | Where-Object { $_ -notmatch '(?i)new' }).Count -eq 0) 'No word is left out to find some page.'
    $script:Offline=$true; $r=& $link 'ROG STRIX B550-F GAMING'; $script:Offline=$false; Assert-That ($r.Name -eq '' -and $r.Url -like 'https://duckduckgo.com/*' -and $null -eq $r.Latest) 'No answer: the page is not promised.'
    $script:SentOn='https://www.asus.com/support/'; $r=& $link 'TUF GAMING B650-PLUS'; $script:SentOn=''; Assert-That ($r.Name -eq '' -and $r.Url -like 'https://duckduckgo.com/*') 'Sent on to the general support page: that is not this board''s page.'
    $script:OtherModel='ROG STRIX B550-E GAMING'; Assert-That ($null -eq (Get-YumAsusBiosLatest -Code 'ROG STRIX B550-F GAMING')) 'An answer about another board is not used.'; $script:OtherModel=''
    $r=& $link 'ONLY LISTED BOARD'; Assert-That ($r.Name -eq '' -and $r.Latest.Version -eq '100') 'Listed, but without a page: the version is shown, the button searches.'
    Assert-That (-not (Test-YumAsusBiosPage -Name 'nothing here') -and (Test-YumAsusBiosPage -Name 'FA706IC')) 'The page check.'
    Assert-That ((Get-YumAsusBiosPageUrl -Name 'PRIME H310M-E R2.0/CSM') -eq 'https://www.asus.com/supportonly/prime%20h310m-e%20r2.0csm/helpdesk_bios/') 'The address of a page: small letters, no slash from the name.'
    # --- names that are never sent
    $script:Asked.Clear()
    foreach($b in '','To be filled by O.E.M.','Default string','a"b & c','x'){ Assert-That (@(Get-YumAsusModelNames -Board $b -Model 'System Product Name').Count -eq 0) ('Not a board name: "{0}"' -f $b) }
    Assert-That ($null -eq (Find-YumAsusBios -Names @()).Latest -and $script:Asked.Count -eq 0) 'No name: nothing is asked.'
    Assert-That (((Get-YumAsusModelNames -Board 'PRIME  Z790-P WIFI (D4)' -Model '') -join '|') -eq 'PRIME Z790-P WIFI (D4)|PRIME Z790-P WIFI D4') 'Full name first, then without brackets.'
    # --- a slow site does not hold the page up for every name
    $script:Slow=7; $script:Offline=$true; $sw=[Diagnostics.Stopwatch]::StartNew(); [void](Find-YumAsusBios -Names 'AAA 1','AAA 2','AAA 3','AAA 4'); $script:Slow=0; $script:Offline=$false
    Assert-That ($sw.Elapsed.TotalSeconds -lt 22) ('A slow site: no more names after a while ({0:N0} s).' -f $sw.Elapsed.TotalSeconds)

    # --- 5: the other makers
    $v={ param($Maker,$Model,$Board='',$Serial='') Get-YumVendorSupportUrl -Manufacturer $Maker -Model $Model -Board $Board -Serial $Serial }
    foreach($c in @(
        @('Micro-Star International Co., Ltd.','MS-7C91','MAG B550 TOMAHAWK (MS-7C91)','','https://www.msi.com/search/MAG%20B550%20TOMAHAWK'),
        @('Micro-Star International Co., Ltd.','Katana GF66 12UE','MS-1584','','https://www.msi.com/search/Katana%20GF66%2012UE'),
        @('Micro-Star International Co., Ltd.','MS-7C91','','','https://www.msi.com/search/MS-7C91'),
        @('ASRock','B550M Pro4','B550M Pro4','','https://www.asrock.com/support/index.asp?Model=B550M%20Pro4'),
        @('ASRock','Z790 Pro RS/D4','Z790 Pro RS/D4','','https://www.asrock.com/support/index.asp?Model=Z790%20Pro%20RS%2FD4'),
        @('ASRock','','','','https://www.asrock.com/support/index.asp?cat=BIOS'),
        @('Acer','Nitro AN515-57','Scala_TLS','','https://www.acer.com/us-en/support/product-support/AN515-57/downloads'),
        @('Acer','Aspire A515-56G','','','https://www.acer.com/us-en/support/product-support/A515-56G/downloads'),
        @('Acer','Aspire TC-895','','','https://www.acer.com/support'),
        @('Gigabyte Technology Co., Ltd.','B550 AORUS ELITE V2','B550 AORUS ELITE V2','','https://www.gigabyte.com/Search?kw=B550%20AORUS%20ELITE%20V2'),
        @('Dell Inc.','XPS 13','','ABC1234','https://www.dell.com/support/home/product-support/servicetag/ABC1234/drivers'),
        @('Dell Inc.','XPS 13','','Default string','https://www.dell.com/support/home/'),
        @('LENOVO','21AH','','PF1ABCDE','https://pcsupport.lenovo.com/search?query=PF1ABCDE'),
        @('LENOVO','21AH','','','https://pcsupport.lenovo.com/'),
        @('HP','HP Pavilion','','','https://support.hp.com/drivers'),
        @('Microsoft Corporation','Surface Pro 9','','','https://support.microsoft.com/surface'),
        @('SAMSUNG ELECTRONICS CO., LTD.','950XDB','','','https://www.samsung.com/support/'),
        @('Razer','Blade 15','','','https://mysupport.razer.com/'),
        @('Some Maker','Box 1','','','https://duckduckgo.com/?q=Some%20Maker%20Box%201%20BIOS%20download'),
        @('ASUS','','','','https://www.asus.com/support/'))){
        $u=[string](& $v $c[0] $c[1] $c[2] $c[3]); Assert-That ($u -eq $c[4]) ('{0} / {1} / {2}: {3} (expected {4})' -f $c[0],$c[1],$c[2],$u,$c[4])
    }

    # --- the line on the page says what the button does
    $row={ param($Url,$Latest,$Installed='3202') @(ConvertTo-YumDeviceUpdateRows -Offers ([pscustomobject]@{Items=@()}) -Gpus @() -Firmware ([pscustomobject]@{Maker='ASUSTeK COMPUTER INC.';Model='ROG STRIX B550-F GAMING';Board='ROG STRIX B550-F GAMING';BiosVersion=$Installed;BiosVendor='AMI';BiosDate=(Get-Date).AddYears(-1);SupportUrl=$Url;Latest=$Latest}))[0] }
    $r=& $link 'ROG STRIX B550-F GAMING'; $x=& $row $r.Url $r.Latest
    Assert-That ($x.StateText -eq 'Update available' -and $x.State -eq 'Info' -and $x.Action -eq ('open:'+$r.Url) -and $x.ActionText -eq 'Open ASUS support ›' -and $x.Text -match 'ASUS has BIOS 3646') ('A desktop board: its page, not a file to run ({0}).' -f $x.Action)
    Assert-That ($x.Advice -match 'from inside its BIOS' -and $x.Advice -match 'opens this board''s page' -and $x.Advice -notmatch 'Before running it') 'The advice fits a desktop board.'
    Assert-That ((& $row $r.Url $r.Latest '3646').StateText -eq 'Latest') 'The newest BIOS says Latest.'
    $x=& $row $search $null; Assert-That ($x.ActionText -eq 'Search the web for it ›' -and $x.Advice -match 'the button searches the web' -and $x.Action -eq ('open:'+$search)) 'A web search is called a web search.'
    $x=& $row $r.Url $null; Assert-That ($x.ActionText -eq 'Open ASUS support ›' -and $x.Advice -match 'the button opens the maker''s site') 'The maker''s page is called that.'
}finally{ Remove-Item -LiteralPath Function:\Invoke-WebRequest -ErrorAction SilentlyContinue }
'BiosLinksTest passed: the BIOS button opens exactly this board''s page, or a web search with its full name.'
