#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (line 244): on a Dell or Lenovo PC the BIOS row says that the button's web address holds this PC's service tag
# or serial number - only when it really does - and never shows the address or the number. Made-up PCs only.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$script:baLog=New-Object Collections.Generic.List[string]
function Write-YumLog { param([string]$Message,[string]$Level='INFO') $script:baLog.Add($Message) }
$dellSays='The button opens Dell''s page for exactly this PC. The web address contains this PC''s service tag.'
$lenovoSays='The button opens Lenovo''s page for exactly this PC. The web address contains this PC''s serial number.'
function New-Row([string]$Maker,[string]$Model,[string]$Url){
    return @(ConvertTo-YumDeviceUpdateRows -Offers ([pscustomobject]@{Items=@()}) -Gpus @() -Firmware ([pscustomobject]@{Maker=$Maker;Model=$Model;Board=$Model;BiosVersion='1.2.3';BiosVendor=$Maker;BiosDate=(Get-Date).AddYears(-1);SupportUrl=$Url;Latest=$null}))[0]
}
function Get-Shown($Row){ return (@('Name','Text','Advice','StateText','ActionText') | ForEach-Object { if($Row.PSObject.Properties[$_]){ [string]$Row.$_ } }) -join ' | ' }

# 1. a Dell and a Lenovo with a number: the address holds it, and the row says so without showing it
$dell=Get-YumVendorSupportUrl -Manufacturer 'Dell Inc.' -Model 'Made Up 15' -Serial 'ZQ7TAG1'
Assert-That ($dell -like '*ZQ7TAG1*') ('The Dell address holds the service tag (what this test is about). Got an address without it.')
$lenovo=Get-YumVendorSupportUrl -Manufacturer 'LENOVO' -Model 'Made Up T1' -Serial 'ZQ9SERIAL2'
Assert-That ($lenovo -like '*ZQ9SERIAL2*') 'The Lenovo address holds the serial number (what this test is about).'
Assert-That ((Get-YumBiosAddressNote -SupportUrl $dell) -ceq $dellSays) 'Dell with a number: the sentence.'
Assert-That ((Get-YumBiosAddressNote -SupportUrl $lenovo) -ceq $lenovoSays) 'Lenovo with a number: the sentence.'
$rd=New-Row 'Dell Inc.' 'Made Up 15' $dell; $rl=New-Row 'LENOVO' 'Made Up T1' $lenovo
Assert-That (([string]$rd.Advice).EndsWith(' '+$dellSays)) ('The Dell row ends with the sentence. Got: {0}' -f $rd.Advice)
Assert-That (([string]$rl.Advice).EndsWith(' '+$lenovoSays)) ('The Lenovo row ends with the sentence. Got: {0}' -f $rl.Advice)
foreach($p in @(@($rd,'ZQ7TAG1'),@($rl,'ZQ9SERIAL2'))){ $shown=Get-Shown $p[0]
    Assert-That ($shown -notmatch [regex]::Escape($p[1]) -and $shown -notmatch '(?i)https?://|servicetag/|query=') ('The row shows neither the number nor the address. Got: {0}' -f $shown) }
Assert-That (@($script:baLog | Where-Object { $_ -match 'ZQ7TAG1|ZQ9SERIAL2' }).Count -eq 0) 'Making the rows writes no number into the log.'

# 2. no usable number: the address holds none, and the sentence is missing
foreach($sn in '','To be filled by O.E.M.','Default string','0000000','none','a b','x'){
    foreach($mk in 'Dell Inc.','LENOVO'){
        $u=Get-YumVendorSupportUrl -Manufacturer $mk -Model 'Made Up' -Serial $sn
        Assert-That ((Get-YumBiosAddressNote -SupportUrl $u) -eq '') ('{0} with the number "{1}": no sentence. Address: {2}' -f $mk,$sn,$u)
        $r=New-Row $mk 'Made Up' $u
        Assert-That (([string]$r.Advice) -notmatch 'exactly this PC' -and ([string]$r.Advice).EndsWith('with the charger plugged in.')) ('{0} without a number: the row ends as before.' -f $mk)
    }
}

# 3. other makers and odd addresses never get the sentence
$other=Get-YumVendorSupportUrl -Manufacturer 'HP' -Model 'Made Up 14' -Serial 'ZQ5OTHER3'
Assert-That ((Get-YumBiosAddressNote -SupportUrl $other) -eq '') 'Another maker: no sentence.'
foreach($u in $null,'','not an address','http://www.dell.com/support/home/product-support/servicetag/ZQ7TAG1/drivers','https://www.dell.com.example/support/home/product-support/servicetag/ZQ7TAG1/drivers','https://www.dell.com/support/home/','https://pcsupport.lenovo.com/','https://pcsupport.lenovo.com/search?query=','https://duckduckgo.com/?q=dell+servicetag'){
    Assert-That ((Get-YumBiosAddressNote -SupportUrl $u) -eq '') ('No sentence for: {0}' -f $u)
}

Write-Host 'BiosAddressNoteTest: PASS'
