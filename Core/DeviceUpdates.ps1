#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.19.0: Updates page - programs (winget), drivers, firmware (BIOS/UEFI) and waiting Windows updates in one list.
# Drivers and firmware come from the same catalogue Windows Update uses (the hardware makers publish them there and
# Microsoft signs them); YUMRAM reads it directly, shows what is waiting and installs only what you pick. Firmware
# that is not in that catalogue is the PC maker's job: YUMRAM shows your BIOS version and age and opens the
# maker's support page.

function Get-YumAsusModelNames {
    # 5.29.3 (Q-015): the names ASUS may know this PC by, best first: the board's full name ("ROG STRIX B550-F GAMING"), the
    # same without brackets ("... WIFI (D4)" is "... WIFI D4" on ASUS's site), then a laptop's model code (FA706IC). No word
    # is ever left out: that would be another board.
    param([string]$Board='',[string]$Model='')
    $out=New-Object System.Collections.Generic.List[string]
    $put={ param($v) $v=(([string]$v) -replace '\s+',' ').Trim(); if($v -match '^[A-Za-z0-9][A-Za-z0-9 ()+._/-]{2,59}$' -and $v -notmatch '(?i)to be filled|default string|^system product|^not (applicable|available)' -and -not $out.Contains($v)){ $out.Add($v) } }
    & $put $Board
    & $put (([string]$Board) -replace '[()]',' ')
    & $put (([string]$Model) -split '[\s_]' | Where-Object { $_ -match '^[A-Z]{1,3}\d{3,4}[A-Z0-9]{0,4}$' } | Select-Object -Last 1)
    return $out.ToArray()
}

function Get-YumAsusBiosPageUrl {
    # The BIOS page for one of those names. ASUS leaves a slash in a name out of its addresses.
    param([Parameter(Mandatory)][string]$Name)
    return ('https://www.asus.com/supportonly/{0}/helpdesk_bios/' -f [uri]::EscapeDataString($Name.Replace('/','').ToLowerInvariant()))
}

function Test-YumAsusBiosPage {
    # Is there such a page? ASUS answers an unknown name with an error. Only the answer's head is asked for.
    param([Parameter(Mandatory)][string]$Name,[int]$TimeoutSec=8)
    try{
        [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $r=Invoke-WebRequest -Uri (Get-YumAsusBiosPageUrl -Name $Name) -Method Head -UseBasicParsing -TimeoutSec $TimeoutSec -UserAgent 'YUMRAM'
        $end=''; try{ $end=[string]$r.BaseResponse.ResponseUri.AbsoluteUri }catch{}
        return ([int]$r.StatusCode -eq 200 -and $end -match '^https://www\.asus\.com/.*helpdesk_bios')   # sent on to a general page: not this board's
    }catch{ return $false }
}

function Find-YumAsusBios {
    # Asks ASUS about each name until one is known. Name: '' = no page of its own was found, so the button searches the web.
    # Latest: the newest BIOS ASUS lists, or $null. Stops after about 20 seconds.
    param([string[]]$Names=@())
    $sw=[Diagnostics.Stopwatch]::StartNew()
    foreach($n in @($Names | Where-Object { $_ })){
        if($sw.Elapsed.TotalSeconds -gt 12){ break }
        $lt=Get-YumAsusBiosLatest -Code $n -TimeoutSec 8
        $page=Test-YumAsusBiosPage -Name $n
        if($page -or $null -ne $lt){ return [pscustomobject]@{Name=$(if($page){$n}else{''});Latest=$lt} }
    }
    return [pscustomobject]@{Name='';Latest=$null}
}

function Get-YumVendorSupportUrl {
    # 5.24.0 (user: "BIOS update brings you to the download centre, not the page for the PC"): straight to this
    # model's BIOS downloads where the maker has such a page - ASUS by the board's name or model code (FA706IC -> its BIOS
    # page), Acer by model code, Dell and Lenovo by the PC's service tag / serial number (what their own support tools do).
    # 5.29.3 (Q-015): -AsusName is the name Find-YumAsusBios found a page for; '' = none, then a web search with the full
    # name (ASUS's own search ends on its general support page). Not given: the best name, unchecked.
    # MSI, Gigabyte and ASRock don't answer programs, so their pages can't be checked: their own search, with the name on the box.
    param([string]$Manufacturer,[string]$Model,[string]$Board='',[string]$Serial='',[AllowEmptyString()][string]$AsusName='')
    $m=[string]$Manufacturer
    $sn=([string]$Serial).Trim(); if($sn -match '(?i)to be filled|default|^0+$|^none$' -or $sn -notmatch '^[A-Za-z0-9-]{4,30}$'){ $sn='' }
    $esc={ param($s) [uri]::EscapeDataString([string]$s) }
    $asus=$(if($PSBoundParameters.ContainsKey('AsusName')){ $AsusName }else{ [string](@(Get-YumAsusModelNames -Board $Board -Model $Model) | Select-Object -First 1) })
    # MSI: "MAG B550 TOMAHAWK (MS-7C91)" is the name plus an internal number; a desktop's model is often only that number.
    $msi=[string](@($Model,$Board) | ForEach-Object { (([string]$_) -replace '\(MS-\w+\)','').Trim() } | Where-Object { $_ -and $_ -notmatch '^MS-\w+$' } | Select-Object -First 1); if(-not $msi){ $msi=$(if($Model){$Model}else{$Board}) }
    $acer=[regex]::Match([string]$Model,'(?<![A-Za-z0-9-])[A-Z]{1,4}\d{2,3}-\d{2}[A-Z]{0,3}(?![A-Za-z0-9-])').Value
    $name=$(if($Board){$Board}else{$Model})
    $url=switch -Regex ($m){
        'ASUS'      { if($asus){ Get-YumAsusBiosPageUrl -Name $asus }elseif($name){ 'https://duckduckgo.com/?q={0}' -f (& $esc ('ASUS {0} BIOS download' -f $name)) }else{ 'https://www.asus.com/support/' }; break }
        'Dell'      { if($sn){ 'https://www.dell.com/support/home/product-support/servicetag/{0}/drivers' -f $sn }else{ 'https://www.dell.com/support/home/' }; break }
        'Lenovo'    { if($sn){ 'https://pcsupport.lenovo.com/search?query={0}' -f (& $esc $sn) }else{ 'https://pcsupport.lenovo.com/' }; break }
        'HP|Hewlett'{ 'https://support.hp.com/drivers'; break }
        'Acer'      { if($acer){ 'https://www.acer.com/us-en/support/product-support/{0}/downloads' -f $acer }else{ 'https://www.acer.com/support' }; break }
        'Micro-Star|MSI'{ 'https://www.msi.com/search/{0}' -f (& $esc $msi); break }
        'Gigabyte'  { 'https://www.gigabyte.com/Search?kw={0}' -f (& $esc $name); break }
        'ASRock'    { if($name){ 'https://www.asrock.com/support/index.asp?Model={0}' -f (& $esc $name) }else{ 'https://www.asrock.com/support/index.asp?cat=BIOS' }; break }
        'Microsoft' { 'https://support.microsoft.com/surface'; break }
        'Samsung'   { 'https://www.samsung.com/support/'; break }
        'Razer'     { 'https://mysupport.razer.com/'; break }
        default     { '' }
    }
    if(-not $url){ $url='https://duckduckgo.com/?q='+[uri]::EscapeDataString(('{0} {1} BIOS download' -f $m,$Model).Trim()) }
    return $url
}

function Get-YumAsusBiosLatest {
    # 5.27.3 (user: "BIOS update doesn't take you to the direct updating page, just the download centre"): ASUS's own
    # support data for this model (the list its BIOS tab shows) - newest version, date and the direct link to ASUS's
    # Windows BIOS updater (or the BIOS file when there is no updater). Only ASUS's download server is accepted.
    # 5.29.3 (Q-015): full board names too. ASUS only answers to the exact name; an answer about another model is not used.
    param([string]$Code,[int]$TimeoutSec=12)
    if(-not $Code -or $Code -notmatch '^[A-Za-z0-9][A-Za-z0-9 ()+._/-]{2,59}$'){ return $null }
    $u='https://www.asus.com/support/webapi/ProductV2/GetPDBIOS?website=global&model={0}&pdhashedid=&pdid=99999&cpu={1}&siteID=www&sitelang=' -f [uri]::EscapeDataString($Code.ToLowerInvariant()),[uri]::EscapeDataString($Code.ToUpperInvariant())
    try{
        [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $r=Invoke-WebRequest -Uri $u -UseBasicParsing -TimeoutSec $TimeoutSec -UserAgent 'YUMRAM'
        $j=$r.Content | ConvertFrom-Json
        if([string]$j.Status -ne 'SUCCESS' -or $null -eq $j.Result){ return $null }
        $about=''; if($j.Result.PSObject.Properties['Model']){ $about=[string]$j.Result.Model }
        if($about -and $about.Trim() -ne $Code.Trim()){ return $null }
        $groups=@($j.Result.Obj)
        $pick=$null; $kind=''
        foreach($pref in @('BIOS Update (Windows)','BIOS')){
            $g=$groups | Where-Object { [string]$_.Name -eq $pref } | Select-Object -First 1
            if($g -and @($g.Files).Count){ $pick=@($g.Files)[0]; $kind=$(if($pref -eq 'BIOS'){'BIOS file (for the BIOS''s own EZ Flash)'}else{'Windows BIOS updater'}); break }
        }
        if($null -eq $pick){ return $null }
        $path=[string]$pick.DownloadUrl.Global
        $url=if($path -match '^/pub/'){ 'https://dlcdnets.asus.com'+$path }elseif($path -match '^https://dlcdnets\.asus\.com/pub/'){ $path }else{ '' }
        if(-not $url){ return $null }
        $date=$null; try{ $date=[datetime]::ParseExact([string]$pick.ReleaseDate,'yyyy/MM/dd',[Globalization.CultureInfo]::InvariantCulture) }catch{}
        return [pscustomobject]@{Version=[string]$pick.Version;Date=$date;Size=[string]$pick.FileSize;Url=$url;Kind=$kind;Title=[string]$pick.Title}
    }catch{ return $null }
}

function Compare-YumBiosVersion {
    # ASUS: "FA706IC.500.TPMB" vs "302" -> compares 500 with 302. Returns -1 (older), 0 (same), 1 (newer), $null (unknown).
    param([string]$Installed,[string]$Latest)
    $a=$null; $b=$null
    if($Installed -match '(?:^|\.)(\d{3,4})(?:\.|$)'){ $a=[int]$Matches[1] }
    if($Latest -match '^\s*(\d{1,5})\s*$'){ $b=[int]$Matches[1] }
    if($null -eq $a -or $null -eq $b){ return $null }
    return [math]::Sign($a-$b)
}

function Get-YumDeviceMatchIds {
    # 5.28.9 (TODO 66): the IDs a driver in Windows Update can be made for, most specific first - the device's hardware
    # IDs, then its compatible IDs that still name the exact chip (DEV_; "any display adapter" IDs are left out). Without
    # Windows' lists (they could not be read), the same IDs are built from the device's instance path.
    param([string[]]$HardwareIds=@(),[string[]]$CompatibleIds=@(),[string]$InstanceId='')
    $out=New-Object System.Collections.Generic.List[string]
    $put={ param($v) $v=([string]$v).Trim().ToUpperInvariant(); if($v -and -not $out.Contains($v)){ $out.Add($v) } }
    foreach($h in @($HardwareIds)){ & $put $h }
    foreach($c in @($CompatibleIds)){ if([string]$c -match '(?i)DEV_'){ & $put $c } }
    if(-not $out.Count -and $InstanceId){
        $p=@(([string]$InstanceId) -split '\\')
        if($p.Count -ge 2 -and $p[0] -and $p[1]){
            $full=('{0}\{1}' -f $p[0],$p[1]); & $put $full
            $noRev=$full -replace '(?i)&REV_[0-9A-F]+$',''; & $put $noRev
            & $put ($noRev -replace '(?i)&SUBSYS_[0-9A-F]+$','')
        }
    }
    return $out.ToArray()
}

function Get-YumDriverTitleVersion {
    # 5.28.9 (CEO, TODO 66): a Windows Update driver's version. Windows Update has no version field for a driver (only its
    # date, DriverVerDate); the version is the one in the update's name ("NVIDIA - Display - 32.0.15.7000"). '' = none.
    param([string]$Title)
    $m=[regex]::Matches([string]$Title,'(?<![\d.])\d+(?:\.\d+){2,3}(?![\d.])')
    if($m.Count){ return $m[$m.Count-1].Value }
    return ''
}

function Test-YumDriverIsNewer {
    # 5.28.9 (CEO, TODO 66): a Windows Update driver counts as newer only when it really is - the driver date first, then
    # the version. A later date = newer; an earlier date = not newer; the same date = newer only with a higher version
    # (the same or a lower version, or no version to compare, = not newer). Without both dates the versions decide; with
    # nothing at all to compare, Windows Update's own offer stands (it offers a driver only where it ranks above the
    # installed one).
    param($InstalledDate=$null,[string]$InstalledVersion='',$OfferDate=$null,[string]$OfferVersion='')
    $day={ param($v) if($null -eq $v -or [string]$v -eq ''){ return $null }; try{ $d=([datetime]$v).Date; if($d -eq [datetime]::MinValue){ return $null }; return $d }catch{ return $null } }
    $ver={ param([string]$v) $m=[regex]::Match([string]$v,'\d+(?:\.\d+){1,3}'); if(-not $m.Success){ return $null }; $p=@($m.Value -split '\.'); while($p.Count -lt 4){ $p+='0' }; try{ return [version]($p -join '.') }catch{ return $null } }
    $iD=& $day $InstalledDate; $oD=& $day $OfferDate; $iV=& $ver $InstalledVersion; $oV=& $ver $OfferVersion
    if($null -ne $iD -and $null -ne $oD){
        if($oD -gt $iD){ return $true }
        if($oD -lt $iD){ return $false }
        return ($null -ne $iV -and $null -ne $oV -and $oV -gt $iV)
    }
    if($null -ne $iV -and $null -ne $oV){ return ($oV -gt $iV) }
    return $true
}

function Find-YumDriverUpdateMatch {
    # 5.28.9 (TODO 66): which waiting Windows Update driver is made for this device. The driver's hardware ID has to be
    # one of the device's own IDs (Get-YumDeviceMatchIds; the more specific the ID, the better the match, then the newest).
    # CEO: only a driver made for this exact device's hardware IDs - a device without IDs gets none. Hidden updates
    # (hidden in Windows Update on purpose) and drivers that are not really newer (Test-YumDriverIsNewer: date, then
    # version) are never picked. $null = no driver for this device.
    param([object[]]$Updates=@(),[string[]]$HardwareIds=@(),$InstalledDate=$null,[string]$InstalledVersion='')
    $val={ param($o,[string]$n) if($null -ne $o -and $o.PSObject.Properties[$n]){ $o.$n }else{ $null } }
    $ids=@($HardwareIds | Where-Object { [string]$_ } | ForEach-Object { ([string]$_).Trim().ToUpperInvariant() })
    if(-not $ids.Count){ return $null }
    $best=$null; $bestRank=[int]::MaxValue; $bestDate=[datetime]::MinValue
    foreach($u in @($Updates | Where-Object { $null -ne $_ })){
        if([bool](& $val $u 'Hidden')){ continue }
        $rank=-1
        $hw=([string](& $val $u 'HardwareId')).Trim().ToUpperInvariant(); if($hw){ $rank=[array]::IndexOf([string[]]$ids,$hw) }
        if($rank -lt 0){ continue }
        $d=[datetime]::MinValue; $ud=& $val $u 'Date'; if($null -ne $ud){ try{ $d=[datetime]$ud }catch{} }
        if(-not (Test-YumDriverIsNewer -InstalledDate $InstalledDate -InstalledVersion $InstalledVersion -OfferDate $ud -OfferVersion (Get-YumDriverTitleVersion -Title ([string](& $val $u 'Title'))))){ continue }
        if($rank -lt $bestRank -or ($rank -eq $bestRank -and $d -gt $bestDate)){ $best=$u; $bestRank=$rank; $bestDate=$d }
    }
    return $best
}

function Test-YumWuDriversBlocked {
    # 5.28.9 (CEO, TODO 66): is Windows Update set not to offer drivers on this PC (group policy "Do not include drivers
    # with Windows Updates": HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate, ExcludeWUDriversInQualityUpdate = 1)?
    # 5.28.9 (H, CEO): also the same setting made by a work or school account or a device-management tool (MDM):
    # HKLM\SOFTWARE\Microsoft\PolicyManager\current\device\Update, ExcludeWUDriversInQualityUpdate = 1.
    # Read-only. -Read = a stand-in reader for tests (gets the key, returns the value; $null = not set).
    param([scriptblock]$Read=$null)
    if($null -eq $Read){ $Read={ param([string]$Key) try{ (Get-ItemProperty -LiteralPath $Key -Name 'ExcludeWUDriversInQualityUpdate' -ErrorAction Stop).ExcludeWUDriversInQualityUpdate }catch{ $null } } }
    foreach($k in $script:YumWuDriverPolicyKeys){
        $v=$null; try{ $v=& $Read $k }catch{}
        try{ if($null -ne $v -and [int]$v -eq 1){ return $true } }catch{}
    }
    return $false
}
$script:YumWuDriverPolicyKeys=@('HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate','HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Update')
# 5.28.9 (H, CEO): what YUMRAM says when Windows Update is set not to offer drivers. YUMRAM never changes that setting.
$script:YumWuDriversBlockedText='Windows Update is set not to offer drivers on this PC. This is a Windows setting, often made by the PC maker, a settings tool, or a work or school account. YUMRAM leaves it as it is.'

function Resolve-YumDriverSearch {
    # 5.28.9 (TODO 66): Windows Update's answer for one device, in plain words. Found = a driver to install with YUMRAM.
    # -PolicyRead: a stand-in for the policy read (Test-YumWuDriversBlocked) in tests.
    param($Device,$Offers,[scriptblock]$PolicyRead=$null)
    $val={ param($o,[string]$n) if($null -ne $o -and $o.PSObject.Properties[$n]){ $o.$n }else{ $null } }
    if($null -eq $Offers -or -not [bool](& $val $Offers 'Available')){
        $note=[string](& $val $Offers 'Note'); if(-not $note){ $note='Windows Update gave no answer.' }
        return [pscustomobject]@{Found=$false;Answered=$false;Update=$null;Text=$note}
    }
    $ids=@(& $val $Device 'HardwareIds' | Where-Object { [string]$_ })
    if(-not $ids.Count){ return [pscustomobject]@{Found=$false;Answered=$true;Update=$null;Text='YUMRAM could not read this device''s hardware IDs, so it cannot pick a driver made for it.'} }
    $u=Find-YumDriverUpdateMatch -Updates @(& $val $Offers 'Items') -HardwareIds $ids -InstalledDate (& $val $Device 'Date') -InstalledVersion ([string](& $val $Device 'Version'))
    if($null -eq $u){
        $txt=if(Test-YumWuDriversBlocked -Read $PolicyRead){ $script:YumWuDriversBlockedText }else{ 'Windows has no newer driver for this device.' }
        return [pscustomobject]@{Found=$false;Answered=$true;Update=$null;Text=$txt}
    }
    return [pscustomobject]@{Found=$true;Answered=$true;Update=$u;Text=('Windows Update has a newer driver for this device: {0}.' -f $u.Title)}
}

function Get-YumDriverUpdateLabel {
    # 5.28.9 (CEO, TODO 66): a driver update's name and version as Windows Update gives them, for the questions before it
    # is installed. A graphics line found by the search also names the card.
    param($Row)
    $u=$Row.Data; $title=''; try{ $title=[string]$u.Title }catch{}
    $v=Get-YumDriverTitleVersion -Title $title
    $lbl=('{0} (version {1})' -f $title,$(if($v){$v}else{'not given by Windows Update'}))
    if([string]$Row.Name -and [string]$Row.Name -ne $title){ $lbl=('{0}: {1}' -f $Row.Name,$lbl) }
    return $lbl
}

function Get-YumDriverInstallText {
    # 5.28.9 (CEO, TODO 66): the question before one driver update is installed - its name and version exactly as Windows
    # Update gives them, the device it is for, and that nothing else is installed.
    param($Row)
    $u=$Row.Data; $title=''; try{ $title=[string]$u.Title }catch{}
    $v=Get-YumDriverTitleVersion -Title $title
    $date=''; try{ if($u.PSObject.Properties['Date'] -and $u.Date){ $date=([datetime]$u.Date).ToString('d MMM yyyy',[Globalization.CultureInfo]::InvariantCulture) } }catch{}
    $for=''; if([string]$Row.Name -and [string]$Row.Name -ne $title){ $for=("`nFor: {0}" -f ([string]$Row.Name -replace '^Graphics:\s*','')) }
    return ("Install this driver update?`n`nDriver: {0}`nVersion: {1}{2}{3}`n`nOnly this update is installed. Windows asks for administrator permission first. YUMRAM asks Windows for a restore point first (Windows makes at most one a day). A restart may be needed." -f $title,$(if($v){$v}else{'not given by Windows Update'}),$(if($date){"`nDate: $date"}else{''}),$for)
}
function Find-YumDeviceDriverUpdate {
    # 5.28.9 (TODO 66): "Look for a driver in Windows Update" - Windows Update's own search for drivers that are not
    # installed yet, matched to this device. Read-only; on its own thread with a time limit (Get-YumDriverOffers).
    param($Device,[int]$TimeoutSeconds=90)
    return (Resolve-YumDriverSearch -Device $Device -Offers (Get-YumDriverOffers -TimeoutSeconds $TimeoutSeconds))
}

function Set-YumDriverSearchResult {
    # 5.28.9 (TODO 66): the graphics line after the search. Found: it becomes the driver update itself (Install goes
    # through YUMRAM's usual Windows Update install, one permission prompt), and the same update is not listed twice.
    # Not found: "Windows has no newer driver for this device." No answer: says why and keeps the button to try again.
    param([object[]]$Rows=@(),$Row,$Result)
    $Rows=@($Rows | Where-Object { $null -ne $_ })
    if($null -eq $Row -or $null -eq $Result){ return $Rows }
    $dev=$Row.Data; $ver=''; try{ $ver=[string]$dev.Version }catch{}
    if([bool]$Result.Found -and $null -ne $Result.Update -and [string]$Result.Update.UpdateId){
        $u=$Result.Update
        $txt=('{0}  •  {1}{2}  •  {3} MB{4}' -f $u.Title,$(if([string]$u.Maker){[string]$u.Maker+'  •  '}else{''}),$(if($u.Date){'version from {0}' -f ([datetime]$u.Date).ToString('d MMM yyyy',[Globalization.CultureInfo]::InvariantCulture)}else{'new version'}),$u.SizeMB,$(if($ver){'  •  this PC has driver {0}' -f $ver}else{''}))
        $adv='Windows Update has a newer driver made for this graphics card. It comes from the card''s maker through Windows Update and is signed by Microsoft. Windows asks for permission first; the screen may go dark for a moment while it installs, and a restart may be needed.'
        $new=New-YumUpdateRow -Area 'Driver' -Name $Row.Name -State 'Warning' -StateText 'Update ready' -Text $txt -Advice $adv -Action 'wu' -ActionText 'Install driver update…' -Data $u
        $id=[string]$u.UpdateId
        return @($Rows | Where-Object { -not ($_ -ne $Row -and [string]$_.Action -eq 'wu' -and $null -ne $_.Data -and $_.Data.PSObject.Properties['UpdateId'] -and [string]$_.Data.UpdateId -eq $id) } | ForEach-Object { if($_ -eq $Row){ $new }else{ $_ } })
    }
    if([bool]$Result.Answered){
        $Row.State='Good'; $Row.StateText='Checked'; $Row.Advice=[string]$Result.Text; $Row.Action=''; $Row.ActionText=''
    }else{
        $Row.State='Info'; $Row.StateText='Not checked'; $Row.Advice=('{0} Press the button to look again.' -f ([string]$Result.Text).Trim()); $Row.Action='wusearch'; $Row.ActionText='Look for a driver in Windows Update'
    }
    return $Rows
}

function ConvertFrom-YumSmbiosDate {
    # SMBIOS release dates are "MM/DD/YYYY" (old firmware: "MM/DD/YY"). Returns a date, or $null.
    param([string]$Text)
    $t=([string]$Text).Trim()
    foreach($f in 'MM/dd/yyyy','M/d/yyyy','MM/dd/yy','yyyyMMdd'){ $d=[datetime]::MinValue; if([datetime]::TryParseExact($t,$f,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::None,[ref]$d)){ return $d.Date } }
    if($t -match '^(\d{8})\d{6}\.\d+[+-]\d+$'){ return [datetime]::ParseExact($Matches[1],'yyyyMMdd',[Globalization.CultureInfo]::InvariantCulture) }
    return $null
}

function Get-YumBiosDate {
    # The firmware's own date: registry text first, then the raw WMI (DMTF) text - never the time-zone-shifted value.
    param($Cim=$null)
    try{ $r=(Get-ItemProperty -LiteralPath 'HKLM:\HARDWARE\DESCRIPTION\System\BIOS' -ErrorAction Stop).BIOSReleaseDate; $d=ConvertFrom-YumSmbiosDate $r; if($d){ return $d } }catch{}
    try{ $w=Get-WmiObject Win32_BIOS -ErrorAction Stop; $d=ConvertFrom-YumSmbiosDate ([string]$w.ReleaseDate); if($d){ return $d } }catch{}
    try{ if($Cim -and $Cim.ReleaseDate){ return ([datetime]$Cim.ReleaseDate).ToUniversalTime().Date } }catch{}
    return $null
}

function Get-YumFirmwareInfo {
    # BIOS/UEFI version and date, the PC model, and where its maker publishes firmware.
    # 5.27.3: -NoOnline skips asking the maker (ASUS) for its newest BIOS.
    param([switch]$NoOnline)
    $b=$null;$cs=$null;$bb=$null
    try{ $b=Get-CimInstance Win32_BIOS -ErrorAction Stop }catch{}
    try{ $cs=Get-CimInstance Win32_ComputerSystem -ErrorAction Stop }catch{}
    try{ $bb=Get-CimInstance Win32_BaseBoard -ErrorAction Stop }catch{}
    $maker=[string]$cs.Manufacturer; if(-not $maker -or $maker -match 'To be filled|System manufacturer'){ $maker=[string]$bb.Manufacturer }
    $model=[string]$cs.Model; if(-not $model -or $model -match 'To be filled|System Product'){ $model=[string]$bb.Product }
    # 5.24.0 (user: "BIOS date incorrect"): Win32_BIOS gives UTC midnight, which became the day before in local time;
    # and a numeric short date (06/03 vs 03/06) read as months off. The firmware's own text (SMBIOS: always
    # MM/DD/YYYY) is the exact date; it is shown spelled out ("16 Jun 2026").
    $date=Get-YumBiosDate -Cim $b
    # 5.27.3: ASUS - ask ASUS's support data for this model's newest BIOS (version, date, direct updater link).
    $latest=$null; $asus=@{}
    if($maker -match 'ASUS' -and -not $NoOnline){
        $found=Find-YumAsusBios -Names (Get-YumAsusModelNames -Board ([string]$bb.Product) -Model $model)
        $latest=$found.Latest; $asus=@{AsusName=[string]$found.Name}   # 5.29.3 (Q-015): the button only offers a page that is there
    }
    return [pscustomobject]@{Latest=$latest;Maker=$maker;Model=$model;Board=[string]$bb.Product;BiosVersion=[string]$b.SMBIOSBIOSVersion;BiosVendor=[string]$b.Manufacturer;BiosDate=$date;SupportUrl=(Get-YumVendorSupportUrl -Manufacturer $maker -Model $model -Board ([string]$bb.Product) -Serial ([string]$b.SerialNumber) @asus)}
}

function Get-YumGraphicsDrivers {
    @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { $_.Name -and $_.Name -notmatch 'Basic Display|Remote|Virtual|Parsec|Meta' } | ForEach-Object {
        $d=$null; try{ $d=([datetime]$_.DriverDate).ToUniversalTime().Date }catch{}   # 5.24.0: UTC midnight, not the local day before
        # 5.28.9 (TODO 66): the card's hardware IDs, so Windows Update's drivers can be matched to it (no maker's website).
        $pnp=[string]$_.PNPDeviceID; $hw=@(); $cp=@()
        try{ if($pnp){ $e=Get-CimInstance Win32_PnPEntity -Filter ("DeviceID='{0}'" -f ($pnp -replace '\\','\\' -replace "'","\'")) -ErrorAction Stop | Select-Object -First 1; if($e){ $hw=@($e.HardwareID | Where-Object { $_ }); $cp=@($e.CompatibleID | Where-Object { $_ }) } } }catch{}
        [pscustomobject]@{Name=[string]$_.Name;Version=[string]$_.DriverVersion;Date=$d;DeviceId=$pnp;HardwareIds=@(Get-YumDeviceMatchIds -HardwareIds $hw -CompatibleIds $cp -InstanceId $pnp)}
    })
}

function Get-YumDriverOffers {
    # 5.28.9 (TODO 66): every driver Windows Update has for this PC that is not installed yet, with the hardware ID each
    # one is made for. Read-only, no administrator. Like Get-YumWindowsUpdateOffers it runs on its own thread and gives
    # up after -TimeoutSeconds (0 = in this thread), so the page never waits for ever. Returns @{Available;Items;Note}.
    param([int]$TimeoutSeconds=90)
    if($TimeoutSeconds -le 0){ return (Get-YumDriverOffersNow) }
    $ps=[powershell]::Create()
    try{
        [void]$ps.AddScript(${function:Get-YumDriverOffersNow}.ToString())
        $h=$ps.BeginInvoke()
        if($h.AsyncWaitHandle.WaitOne([int]$TimeoutSeconds*1000)){
            $out=@($ps.EndInvoke($h)); $ps.Dispose(); $ps=$null
            if($out.Count -and $null -ne $out[0]){ return $out[0] }
            return [pscustomobject]@{Available=$false;Items=@();Note='Windows Update gave no answer.'}
        }
        try{ [void]$ps.BeginStop({ param($r) try{ $r.AsyncState.Dispose() }catch{} },$ps) }catch{}
        $ps=$null
        return [pscustomobject]@{Available=$false;Items=@();Note=('Windows Update did not answer within {0} seconds. Try again later.' -f $TimeoutSeconds)}
    }catch{
        return [pscustomobject]@{Available=$false;Items=@();Note=[string]$_.Exception.Message}
    }finally{ if($null -ne $ps){ try{ $ps.Dispose() }catch{} } }
}

function Get-YumDriverOffersNow {
    # The driver search itself (self-contained: it also runs on its own thread, see above).
    try{
        $s=New-Object -ComObject Microsoft.Update.Session; $s.ClientApplicationID='YUMRAM'
        $q=$s.CreateUpdateSearcher(); $q.Online=$true
        $r=$q.Search("IsInstalled=0 and Type='Driver'")
        $items=foreach($u in $r.Updates){
            $one={ param($n) try{ $u.$n }catch{ $null } }
            $date=$null; try{ $date=[datetime]$u.DriverVerDate }catch{}
            [pscustomobject]@{Kind='Driver';Title=[string]$u.Title;UpdateId=[string]$u.Identity.UpdateID;HardwareId=[string](& $one 'DriverHardwareID');Model=[string](& $one 'DriverModel');Class=[string](& $one 'DriverClass');Maker=[string](& $one 'DriverManufacturer');Date=$date;SizeMB=[math]::Round([double]$u.MaxDownloadSize/1MB,1);Description=[string]$u.Description;Hidden=[bool](& $one 'IsHidden');RebootLikely=$(try{[int]$u.InstallationBehavior.RebootBehavior -ne 0}catch{$false})}
        }
        return [pscustomobject]@{Available=$true;Items=@($items);Note=''}
    }catch{
        $msg=$_.Exception.Message
        if($msg -match '8024402C|80072EE7|80072EFD'){ $msg='No internet connection to Windows Update.' }
        return [pscustomobject]@{Available=$false;Items=@();Note=$msg}
    }
}

function Get-YumWindowsUpdateOffers {
    # What Windows Update has waiting for this PC: drivers, firmware and Windows' own updates. Read-only; works
    # without administrator. ~5-30 s (it asks Microsoft's servers). Returns @{Available;Items;Note}.
    # 5.28.6 (GitHub #35): Windows Update's search has no time limit of its own and could keep the Updates page and the
    # health check waiting for ever. It runs on its own thread and gives up after -TimeoutSeconds (0 = in this thread).
    param([int]$TimeoutSeconds=90)
    if($TimeoutSeconds -le 0){ return (Get-YumWindowsUpdateOffersNow) }
    $ps=[powershell]::Create()
    try{
        [void]$ps.AddScript(${function:Get-YumWindowsUpdateOffersNow}.ToString())
        $h=$ps.BeginInvoke()
        if($h.AsyncWaitHandle.WaitOne([int]$TimeoutSeconds*1000)){
            $out=@($ps.EndInvoke($h)); $ps.Dispose(); $ps=$null
            if($out.Count -and $null -ne $out[0]){ return $out[0] }
            return [pscustomobject]@{Available=$false;Items=@();Note='Windows Update gave no answer.'}
        }
        # Still searching: stop waiting (the search ends on its own; its thread is closed then).
        try{ [void]$ps.BeginStop({ param($r) try{ $r.AsyncState.Dispose() }catch{} },$ps) }catch{}
        $ps=$null
        return [pscustomobject]@{Available=$false;Items=@();Note=('Windows Update did not answer within {0} seconds. Try again later.' -f $TimeoutSeconds)}
    }catch{
        return [pscustomobject]@{Available=$false;Items=@();Note=[string]$_.Exception.Message}
    }finally{ if($null -ne $ps){ try{ $ps.Dispose() }catch{} } }
}

function Get-YumWindowsUpdateOffersNow {
    # The search itself (self-contained: it also runs on its own thread, see above).
    try{
        $s=New-Object -ComObject Microsoft.Update.Session; $s.ClientApplicationID='YUMRAM'
        $q=$s.CreateUpdateSearcher(); $q.Online=$true
        $r=$q.Search('IsInstalled=0 and IsHidden=0')
        $items=foreach($u in $r.Updates){
            $isDriver=([int]$u.Type -eq 2)
            $cls=''; try{ $cls=[string]$u.DriverClass }catch{}
            $kind=if($isDriver -and ($cls -match 'Firmware' -or [string]$u.Title -match 'Firmware|BIOS|UEFI')){'Firmware'}elseif($isDriver){'Driver'}else{'Windows'}
            $cats=@(); try{ $cats=@($u.Categories | ForEach-Object { [string]$_.Name }) }catch{}
            $date=$null; try{ $date=if($isDriver){[datetime]$u.DriverVerDate}else{[datetime]$u.LastDeploymentChangeTime} }catch{}
            [pscustomobject]@{Kind=$kind;Title=[string]$u.Title;UpdateId=[string]$u.Identity.UpdateID;Class=$cls;Maker=$(try{[string]$u.DriverManufacturer}catch{''});Date=$date;SizeMB=[math]::Round([double]$u.MaxDownloadSize/1MB,1);Severity=[string]$u.MsrcSeverity;Categories=($cats -join ', ');Description=[string]$u.Description;RebootLikely=([int]$u.InstallationBehavior.RebootBehavior -ne 0)}
        }
        # 5.29.3 (Q-034): 2 = the search worked, 3 = only partly, anything else = it failed. Only a full answer means "nothing waiting".
        $code=2; try{ $code=[int]$r.ResultCode }catch{}
        if($code -notin 2,3){ return [pscustomobject]@{Available=$false;Complete=$false;Items=@();Note='Windows Update could not finish the check.'} }
        return [pscustomobject]@{Available=$true;Complete=($code -eq 2);Items=@($items);Note=$(if($code -eq 2){''}else{'Windows Update answered only in part, so there may be more updates.'})}
    }catch{
        $msg=$_.Exception.Message
        if($msg -match '8024402C|80072EE7|80072EFD'){ $msg='No internet connection to Windows Update.' }
        return [pscustomobject]@{Available=$false;Items=@();Note=$msg}
    }
}



function Start-YumWuInstall {
    # Returns @{Proc;ResultFile} - the caller waits for Proc and reads the result file. 5.28.4 (#16): runs the fixed,
    # hash-checked Core\Admin\SystemAdmin.ps1 (WindowsUpdate), which checks every ID again.
    param([Parameter(Mandatory=$true)][string[]]$UpdateIds)
    $ids=($UpdateIds | Where-Object { $_ -match '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' }) -join ','
    if(-not $ids){ throw 'No valid update to install.' }
    return (Start-YumSystemAdmin -Action WindowsUpdate -Parameters @{Ids=$ids})
}

# 5.24.0 (user: "open office wont update", "TranslucentTB ... attempted 3 times ... showed wasn't updated then gone",
# "wait for response before confirming completion"). winget's own result code is read and explained, installers that
# need administrator rights (per-machine MSI: OpenOffice failed with 1603 because it ran without them) are retried
# together behind one Windows permission prompt, and nothing is marked updated until the installed version is re-read.
function Get-YumWingetResult {
    # Turns winget's exit code (+ the installer's own code from its output) into plain words and what to do next.
    # 5.28.8 (#56): -Elevated = YUMRAM already runs as administrator, so "it needs administrator rights" is never the
    # answer; AsUser = winget refused because the program is installed for one Windows account (retried as that user).
    # Codes and meanings: winget-cli doc/windows/package-manager/winget/returnCodes.md.
    param([int]$Code,[int]$InstallerCode=0,[switch]$Elevated)
    $hex='0x{0:X8}' -f $Code
    $r=[ordered]@{Code=$Code;Hex=$hex;InstallerCode=$InstallerCode;Ok=$false;Reboot=$false;TryAdmin=$false;AsUser=$false;Text=''}
    switch($hex){
        '0x00000000' { $r.Ok=$true; $r.Text='The installer finished.' }
        '0x8A150109' { $r.Ok=$true; $r.Reboot=$true; $r.Text='Installed - restart the PC to finish.' }
        '0x8A15010A' { $r.Reboot=$true; $r.Text='Windows needs a restart before this can install. Restart, then update again.' }
        '0x8A15010B' { $r.Ok=$true; $r.Reboot=$true; $r.Text='Installed - the installer is restarting the PC.' }
        { $_ -in '0x8A150101','0x8A150103','0x8A150111' } { $r.Text='The program (or a file of it) is open. Close it - also in the tray - and update again.' }
        '0x8A150102' { $r.Text='Another installation is running. Wait for it to finish and update again.' }
        '0x8A150105' { $r.Text='The disk is full. Free some space (Disk cleanup) and update again.' }
        '0x8A150107' { $r.Text='No internet connection while downloading.' }
        '0x8A15010C' { $r.Text='The installer was cancelled.' }
        '0x8A15010D' { $r.Ok=$true; $r.Text='This version is already installed.' }
        '0x8A15010E' { $r.Text='A newer version is already installed.' }
        '0x8A15010F' { $r.Text='Blocked by a policy on this PC.' }
        '0x8A150114' { $r.Text='The maker does not allow updating over the old version - uninstall it, then install the new version.' }
        '0x8A15002B' { $r.Text='winget has no update that fits this installation (it was probably installed another way). Use the program''s own updater.' }
        '0x8A150011' { $r.Text='The download did not match the expected file (the maker changed it). Try again later.' }
        '0x8A150014' { $r.Text='winget no longer finds this program.' }
        { $_ -in '0x80070005','0x8A150019' } { $r.TryAdmin=$true; $r.Text='Access denied - it needs administrator rights.' }
        { $_ -in '0x8A15007D','0x8A150056' } { $r.AsUser=$true; $r.Text='This program is installed for your Windows account only, and its installer will not run with administrator rights. Update it from the program itself (its own "check for updates").' }
        { $_ -in '0x8A150008','0x8A15002E','0x8A150086','0x8A15006B' } { $r.Text='The download did not finish. Check the internet connection and update again.' }
        '0x8A150010' { $r.Text='None of this program''s installers fits this PC (its Windows version or processor). Get the new version from the program''s own website.' }
        { $_ -in '0x8A15002D','0x8A150060' } { $r.Text='Windows'' security check stopped this installer, so nothing was installed. Get the new version from the program''s own website.' }
        '0x8A15003A' { $r.Text='Blocked by a policy on this PC.' }
        '0x8A15004F' { $r.Text='The version on offer is not newer than the one you have - nothing to do.' }
        '0x8A150068' { $r.Text='This program is pinned in WinGet on this PC, so WinGet holds it back.' }
        '0x8A15006D' { $r.Text='A Windows service winget needs is busy. Wait a minute and update again.' }
        { $_ -in '0x8A150041','0x8A150046' } { $r.Text='This program asks you to accept its licence first. Update it from the Updates page with the Update button.' }
        { $_ -in '0x8A15000A','0x8A15000B','0x8A15003F','0x8A150045','0x8A15004B','0x8A150015' } { $r.Text='winget could not read its list of programs right now. Wait a few minutes and update again; if it keeps happening, restart the PC.' }
        { $_ -in '0x8A150049','0x8A150052','0x8A150034','0x8A150065' } { $r.TryAdmin=$true; $r.Text='The installer did not finish. Close the program (also in the tray) and update again.' }
        '0x8A150006' {
            # The installer itself failed; its own code says why. 1603 / 1925 / 1730 / 5 / 740 = it needed administrator rights.
            $r.TryAdmin=($InstallerCode -in 1603,1925,1730,5,740,1632)
            $r.Text=switch($InstallerCode){ 1603{ if($Elevated){'The installer failed (1603). YUMRAM already has administrator rights, so the program is most likely open: close it (also in the tray) and update again.'}else{'The installer failed (1603) - usually it needs administrator rights or the program is open.'} }; 1618{'Another installation is running. Wait and update again.'}; 1638{'Another version is installed in a way this installer cannot replace.'}; 3010{'Installed - restart the PC to finish.'}; default{ if($InstallerCode){'The installer failed (code {0}).' -f $InstallerCode}else{'The installer failed.'} } }
            if($InstallerCode -eq 3010){ $r.Ok=$true; $r.Reboot=$true }
        }
        default { $r.TryAdmin=$true; $r.Text=('The update did not finish (winget code {0}). Update again later, or use the program''s own "check for updates".' -f $hex) }
    }
    if($Elevated){ $r.TryAdmin=$false }   # already administrator: a second try "as administrator" cannot help
    return [pscustomobject]$r
}

function Test-YumWingetDownloading {
    # Is winget still only downloading? Read from its output so far, in any language: the line with the address is the last
    # one that says something (progress bars and "3 MB / 20 MB" don't count). Later lines mean the installer may have begun.
    param([string]$Text)
    $last=''
    foreach($l in ($Text -split '[\r\n\b]+')){ $l=$l.Trim(); if($l -and $l -match '\p{L}{3,}' -and $l -notmatch '[\u2580-\u259F]'){ $last=$l } }
    return [bool]($last -match 'https?://\S+$')
}
function Get-YumWingetStopResult {
    # 5.28.5: an update that was stopped (by you, or after the time limit) - in plain words, with what to do.
    param([string]$Why,[int]$Minutes=30)
    if($Why -eq 'opened'){ return [pscustomobject]@{Code=-1;Hex='OPENED';InstallerCode=0;Ok=$false;Reboot=$false;TryAdmin=$false;Text='You opened it before its installer started, so nothing was changed.';Stopped=$true} }
    $t=if($Why -eq 'stopped'){ 'Stopped. The program may be half-updated - start it once; if it does not open, update it again.' }else{ ('No answer after {0} minutes, so YUMRAM stopped waiting. Its installer may still be open in the background (look for a window), or it may need you - update it again, or use the program''s own updater.' -f $Minutes) }
    return [pscustomobject]@{Code=-1;Hex=$(if($Why -eq 'stopped'){'STOPPED'}else{'TIMEOUT'});InstallerCode=0;Ok=$false;Reboot=$false;TryAdmin=$false;Text=$t;Stopped=$true}
}

function Get-YumWingetInstallerCode {
    # The installer's own exit code, from winget's output ("Installer failed with exit code: 1603").
    param([string]$Text)
    $m=[regex]::Match([string]$Text,'(?i)exit code:\s*(-?\d+)')
    if($m.Success){ return [int]$m.Groups[1].Value }
    return 0
}

function Test-YumWingetId { param([string]$Id) return ([string]$Id -match '^[A-Za-z0-9][A-Za-z0-9.+_-]{0,127}$') }

function Get-YumWingetUpgradeArguments {
    # 5.28.4 (#19): bound to the exact ID, the source you saw and the version you reviewed. -Install: a program from a
    # list (newest version). -Unattended (automatic updates): no agreement is accepted on your behalf.
    # 5.28.8 (#56): -Architecture - the .NET Desktop Runtime is listed twice under one ID ("10.0.15 (x86)" and
    # "10.0.16 (x64)"); without it winget updated the x64 one and the x86 one was offered again forever.
    param([Parameter(Mandatory=$true)][string]$Id,[string]$Source='',[string]$Version='',[switch]$Unattended,[switch]$Install,[string]$Architecture='')
    $a=@($(if($Install){'install'}else{'upgrade'}),'--id',$Id,'--exact')
    if($Source -and (Test-YumWingetSource $Source)){ $a+=@('--source',$Source) }
    if($Architecture -in 'x86','x64','arm64'){ $a+=@('--architecture',$Architecture) }
    if($Version -and -not $Install -and (Test-YumWingetVersionText $Version)){ $a+=@('--version',$Version) }
    $a+='--silent'
    if(-not $Unattended){ $a+=@('--accept-package-agreements','--accept-source-agreements') }
    $a+='--disable-interactivity'
    return $a
}
function Get-YumWingetArchitecture {
    # 5.28.8 (#56): which build a listed program is, from its name - "... 10.0.15 (x86)" = x86. '' when it does not say.
    param([string]$Name)
    $m=[regex]::Match([string]$Name,'(?i)[\(\[\s](x86|x64|arm64|amd64|32-bit|64-bit)[\)\]]?\s*$')
    if(-not $m.Success){ return '' }
    switch($m.Groups[1].Value.ToLowerInvariant()){ 'x86'{'x86'} '32-bit'{'x86'} 'x64'{'x64'} 'amd64'{'x64'} '64-bit'{'x64'} 'arm64'{'arm64'} }
}

# ---- 5.28.8 (#56, QA probe56c): Microsoft's .NET runtimes keep ONE winget ID for every build (x86, x64, arm64), and
# winget's own "installed architecture" label for them is unreliable (both copies said X64, after the update both X86).
# So "winget upgrade --architecture x86" finds nothing (0x8A15002B), and once the x64 copy is current winget no longer
# lists the ID at all: the 32-bit copy stayed one security patch behind, silently. YUMRAM finds those copies itself from
# the runtime's own uninstall entry (its name says the build) and the installer winget's catalogue has for that build,
# and updates one only with "winget install --architecture <build> --version <V> --force" when every check below holds.
# --force only lets winget install next to the existing ID; winget still checks the installer's hash.
$script:YumRuntimeArchKinds=@(
    @{Kind='DesktopRuntime';Name='(?i)^Microsoft Windows Desktop Runtime\s*-?\s*(\d+)\.(\d+)\.(\d+)\s*\((x86|x64|arm64)\)$';File='windowsdesktop-runtime';Folder='Microsoft.WindowsDesktop.App'}
    @{Kind='Runtime';Name='(?i)^Microsoft \.NET Runtime\s*-?\s*(\d+)\.(\d+)\.(\d+)\s*\((x86|x64|arm64)\)$';File='dotnet-runtime';Folder='Microsoft.NETCore.App'}
    @{Kind='AspNetCore';Name='(?i)^Microsoft ASP\.NET Core (?:Runtime\s*-\s*)?(\d+)\.(\d+)\.(\d+)(?:\s*-\s*Shared Framework)?\s*\((x86|x64|arm64)\)$';File='aspnetcore-runtime';Folder='Microsoft.AspNetCore.App'}
)
function Get-YumRuntimeArchKind {
    # 'DesktopRuntime' / 'Runtime' / 'AspNetCore' and the major version for Microsoft.DotNet.<Kind>.<major>; $null otherwise.
    param([string]$Id)
    $m=[regex]::Match([string]$Id,'^Microsoft\.DotNet\.(DesktopRuntime|Runtime|AspNetCore)\.(\d{1,3})$')
    if(-not $m.Success){ return $null }
    $k=@($script:YumRuntimeArchKinds | Where-Object { $_.Kind -eq $m.Groups[1].Value }) | Select-Object -First 1
    if($null -eq $k){ return $null }
    return [pscustomobject]@{Kind=$k.Kind;Major=[int]$m.Groups[2].Value;Name=$k.Name;File=$k.File;Folder=$k.Folder}
}
function ConvertFrom-YumRuntimeEntryName {
    # "Microsoft Windows Desktop Runtime 10.0.15 (x86)" -> Id Microsoft.DotNet.DesktopRuntime.10, Version 10.0.15, Arch x86.
    param([string]$Name)
    foreach($k in $script:YumRuntimeArchKinds){
        $m=[regex]::Match(([string]$Name).Trim(),$k.Name)
        if($m.Success){ return [pscustomobject]@{Id=('Microsoft.DotNet.{0}.{1}' -f $k.Kind,$m.Groups[1].Value);Version=('{0}.{1}.{2}' -f $m.Groups[1].Value,$m.Groups[2].Value,$m.Groups[3].Value);Arch=$m.Groups[4].Value.ToLowerInvariant()} }
    }
    return $null
}
function Get-YumRuntimeInstalledCopies {
    # The installed copies, one per ID + build, newest version each - from the runtimes' own installer entries
    # (SystemComponent entries are its parts, and a part of an older version can stay behind, so they are not used).
    param([object[]]$Entries=$null)
    if($null -eq $Entries){
        $Entries=@()
        foreach($k in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'){
            try{ $Entries+=@(Get-ItemProperty -Path $k -ErrorAction SilentlyContinue | Where-Object { $_.PSObject.Properties['DisplayName'] -and [string]$_.DisplayName -match '^Microsoft (Windows Desktop Runtime|\.NET Runtime|ASP\.NET Core)' } | ForEach-Object { [pscustomobject]@{DisplayName=[string]$_.DisplayName;SystemComponent=$(if($_.PSObject.Properties['SystemComponent']){[int]$_.SystemComponent}else{0})} }) }catch{}
        }
    }
    $best=@{}
    foreach($e in @($Entries)){
        if($null -eq $e -or [int]$e.SystemComponent -eq 1){ continue }
        $c=ConvertFrom-YumRuntimeEntryName ([string]$e.DisplayName); if($null -eq $c){ continue }
        $key=$c.Id+'|'+$c.Arch
        if(-not $best.ContainsKey($key) -or [version]$c.Version -gt [version]$best[$key].Version){ $best[$key]=$c }
    }
    return @($best.Values | Sort-Object Id,Arch)
}
function Get-YumRuntimeInstallerOffer {
    # From "winget show --id <id> --exact --architecture <arch> [--version V]": the installer for exactly that build
    # (its file name ends in -<V>-win-<arch>.exe; winget's labels are not read, so any display language works).
    # Lines may be wrapped by winget, so they are joined first. $null when there is none for that build.
    param([string[]]$Lines,[Parameter(Mandatory=$true)][string]$Id,[Parameter(Mandatory=$true)][string]$Arch)
    $k=Get-YumRuntimeArchKind -Id $Id; if($null -eq $k -or $Arch -notin 'x86','x64','arm64'){ return $null }
    $text=(@($Lines) | ForEach-Object { ([string]$_).TrimEnd() }) -join ''
    $rx=('https://[A-Za-z0-9./_%-]+/{0}-({1}\.\d+\.\d+)-win-{2}\.exe(?![A-Za-z0-9])' -f [regex]::Escape($k.File),$k.Major,$Arch)
    $m=[regex]::Match($text,$rx,'IgnoreCase')
    if(-not $m.Success){ return $null }
    return [pscustomobject]@{Version=$m.Groups[1].Value;Url=$m.Value}
}
function Test-YumRuntimeForceInstall {
    # 5.28.8 (#56, QA's conditions): "winget install --force" for one build of a runtime ONLY when all hold - the entry's
    # name says that build; its version is lower than the target, in the same major as the ID; and winget's catalogue
    # really has an installer for that build at that version. Anything else: no --force.
    param([string]$Id,[string]$Name,[string]$Installed,[string]$Target,$Offer)
    $k=Get-YumRuntimeArchKind -Id $Id; if($null -eq $k){ return $false }
    $c=ConvertFrom-YumRuntimeEntryName $Name; if($null -eq $c -or $c.Id -ne $Id){ return $false }
    $iv=$null; $tv=$null
    if(-not [version]::TryParse([string]$Installed,[ref]$iv) -or -not [version]::TryParse([string]$Target,[ref]$tv)){ return $false }
    if($iv.Major -ne $k.Major -or $tv.Major -ne $k.Major -or $iv -ge $tv){ return $false }
    if($null -eq $Offer -or [string]$Offer.Version -ne [string]$Target -or [string]$Offer.Url -notmatch ('-win-{0}\.exe$' -f $c.Arch)){ return $false }
    return $true
}
function Get-YumRuntimeArchUpdates {
    # Copies winget's upgrade list leaves out: a build behind the newest version for its major. Listed = the rows winget
    # already offers (a build it lists is not added twice). One "winget show" per installed build, no download.
    param([Parameter(Mandatory=$true)][string]$Winget,[object[]]$Listed=@(),[object[]]$Copies=$null)
    if($null -eq $Copies){ $Copies=@(Get-YumRuntimeInstalledCopies) }
    $out=@()
    foreach($c in @($Copies)){
        if(@($Listed | Where-Object { [string]$_.Id -eq $c.Id -and (Get-YumWingetArchitecture -Name ([string]$_.Name)) -eq $c.Arch }).Count){ continue }
        try{
            $r=Invoke-YumWingetRead -Winget $Winget -Arguments @('show','--id',$c.Id,'--exact','--architecture',$c.Arch,'--source','winget','--accept-source-agreements','--disable-interactivity')
            $o=Get-YumRuntimeInstallerOffer -Lines $r.Lines -Id $c.Id -Arch $c.Arch
            if($null -eq $o -or [version]$o.Version -le [version]$c.Version){ continue }
            $name=('Microsoft Windows Desktop Runtime - {0} ({1})' -f $c.Version,$c.Arch)
            if($c.Id -like 'Microsoft.DotNet.Runtime.*'){ $name=('Microsoft .NET Runtime - {0} ({1})' -f $c.Version,$c.Arch) }
            elseif($c.Id -like 'Microsoft.DotNet.AspNetCore.*'){ $name=('Microsoft ASP.NET Core Runtime - {0} ({1})' -f $c.Version,$c.Arch) }
            $out+=[pscustomobject]@{Name=$name;Id=$c.Id;Version=$c.Version;Available=$o.Version;Source='winget';Truncated=$false;Arch=$c.Arch}
        }catch{}
    }
    return $out
}
function Get-YumUpdateRowKey {
    # One row = one program, except a runtime ID with several builds: x86 and x64 are separate rows ("<id>|x86").
    param($Data)
    if($Data -is [Collections.IDictionary]){ $Data=[pscustomobject]$Data }
    if($null -eq $Data -or -not $Data.PSObject.Properties['Id']){ return '' }
    $id=[string]$Data.Id
    if($null -ne (Get-YumRuntimeArchKind -Id $id) -and $Data.PSObject.Properties['Name']){ $a=Get-YumWingetArchitecture -Name ([string]$Data.Name); if($a){ return ($id+'|'+$a) } }
    return $id
}
function Get-YumRuntimeCopyVersion {
    # The version of one build now (result check after an update): its own installer entry, else '' when none is found.
    param([Parameter(Mandatory=$true)][string]$Id,[Parameter(Mandatory=$true)][string]$Arch,[object[]]$Copies=$null)
    if($null -eq $Copies){ $Copies=@(Get-YumRuntimeInstalledCopies) }
    $c=@($Copies | Where-Object { $_.Id -eq $Id -and $_.Arch -eq $Arch }) | Select-Object -First 1
    if($null -eq $c){ return '' }
    return [string]$c.Version
}
function Invoke-YumRuntimeArchInstall {
    # The guarded install for one build (Test-YumRuntimeForceInstall). Ok only when that build's own entry shows the
    # target version afterwards - winget's code and label alone are not enough.
    param([Parameter(Mandatory=$true)][string]$Winget,[Parameter(Mandatory=$true)][string]$Id,[Parameter(Mandatory=$true)][string]$Name,[Parameter(Mandatory=$true)][string]$Version,$Stop=$null,[int]$TimeoutMinutes=30,[switch]$Unattended)
    $arch=Get-YumWingetArchitecture -Name $Name
    $bits=$(if($arch -eq 'x86'){'32-bit'}else{$arch})
    $no=Get-YumWingetResult -Code 0x8A15002B; $no.TryAdmin=$false
    $no.Text=('winget cannot update the {0} copy of this runtime by itself, and YUMRAM could not confirm a matching {0} installer for {1}, so nothing was changed. Press Check again later.' -f $bits,$Version)
    $have=Get-YumRuntimeCopyVersion -Id $Id -Arch $arch
    $r=Invoke-YumWingetRead -Winget $Winget -Arguments @('show','--id',$Id,'--exact','--version',$Version,'--architecture',$arch,'--source','winget','--accept-source-agreements','--disable-interactivity')
    $offer=Get-YumRuntimeInstallerOffer -Lines $r.Lines -Id $Id -Arch $arch
    if(-not (Test-YumRuntimeForceInstall -Id $Id -Name $Name -Installed $have -Target $Version -Offer $offer)){ try{ Write-YumLog ('winget {0} ({1}): no guarded install (installed {2}, target {3}).' -f $Id,$arch,$have,$Version) }catch{}; return $no }
    try{ Write-YumLog ('winget {0}: installing the {1} build {2} next to the other builds (install --force, hash checked by winget).' -f $Id,$arch,$Version) }catch{}
    $a=@('install','--id',$Id,'--exact','--source','winget','--architecture',$arch,'--version',$Version,'--force','--silent')
    if(-not $Unattended){ $a+=@('--accept-package-agreements','--accept-source-agreements') }
    $a+='--disable-interactivity'
    $out=Join-Path $env:TEMP ('yumram-winget-{0}.txt' -f [guid]::NewGuid().ToString('N'))
    try{
        $p=Start-Process -FilePath $Winget -ArgumentList $a -WindowStyle Hidden -PassThru -RedirectStandardOutput $out; $null=$p.Handle
        $until=(Get-Date).AddMinutes([math]::Max(1,$TimeoutMinutes)); $why=''
        while(-not $p.WaitForExit(1000)){
            if($null -ne $Stop -and [bool]$Stop['Stop']){ $why='stopped' } elseif((Get-Date) -gt $until){ $why='timeout' }
            if($why){ try{ $p.Kill() }catch{}; return (Get-YumWingetStopResult -Why $why -Minutes $TimeoutMinutes) }
        }
        $text=''; try{ $text=[IO.File]::ReadAllText($out) }catch{}
        $res=Get-YumWingetResult -Code $p.ExitCode -InstallerCode (Get-YumWingetInstallerCode $text)
        $res.TryAdmin=$false   # the administrator helper has no build choice - it would update the x64 copy again
        $now=Get-YumRuntimeCopyVersion -Id $Id -Arch $arch
        if($res.Ok -and $now -ne $Version){ $res.Ok=$false; $res.Text=('The installer finished, but the {0} copy still shows {1}, not {2}. Press Check again in a minute; if it stays, restart the PC and update again.' -f $bits,$(if($now){$now}else{'nothing'}),$Version) }
        $res | Add-Member -NotePropertyName RuntimeVersion -NotePropertyValue $now -Force
        return $res
    } finally { Remove-Item -LiteralPath $out -Force -ErrorAction SilentlyContinue }
}

function Get-YumDesktopUserTempFolder {
    # The signed-in user's own temp folder (%LOCALAPPDATA%\Temp), not $env:TEMP: the no-prompt copy sets TEMP to its
    # protected Runtime\Temp under Program Files. The no-prompt copy runs as the signed-in user, so this is theirs.
    $la=[Environment]::GetFolderPath('LocalApplicationData')
    $t=Join-Path $la 'Temp'; if(-not [IO.Directory]::Exists($t)){ [void][IO.Directory]::CreateDirectory($t) }
    return $t
}

function Invoke-YumWingetAsDesktopUser {
    # 5.28.8 (#56): YUMRAM's no-prompt copy runs as administrator, and winget refuses to update a program installed for
    # one Windows account from there (0x8A15007D). This runs the same winget command once more with the signed-in
    # user's normal rights (the desktop's own token, Start-YumAsDesktopUser), hidden, waits at most TimeoutMinutes and
    # reads winget's code from its output. $null when it cannot be started that way.
    param([Parameter(Mandatory=$true)][string]$Winget,[Parameter(Mandatory=$true)][string[]]$Arguments,$Stop=$null,[int]$TimeoutMinutes=30)
    if(-not (Get-Command Start-YumAsDesktopUser -ErrorAction SilentlyContinue)){ return $null }
    foreach($x in $Arguments){ if([string]$x -notmatch '^[A-Za-z0-9][A-Za-z0-9.+_-]{0,127}$' -and [string]$x -notmatch '^--[a-z-]+$'){ return $null } }   # only plain words reach cmd
    if([string]$Winget -match '["%!&|<>^]' -or -not [IO.File]::Exists($Winget)){ return $null }
    # QA 2026-12-12: the no-prompt copy points TEMP into its own protected folder under Program Files, where the user's
    # normal rights cannot write - the output goes to the user's own temp folder (YUMRAM only reads it).
    $out=Join-Path (Get-YumDesktopUserTempFolder) ('yumram-winget-user-{0}.txt' -f [guid]::NewGuid().ToString('N'))
    $cmd=('/v:on /d /s /c ""{0}" {1} > "{2}" 2>&1 & echo YUMRAM-EXIT=!ERRORLEVEL!>>"{2}""' -f $Winget,($Arguments -join ' '),$out)
    try{
        # 5.28.9 (H, CEO): the run lives in a job object of its own (YumStart.JobRun, Core\StartupDelay.ps1): it starts
        # paused, goes in the job, then runs, so cmd, winget and the installer are all in it. Stop or the time limit ends
        # exactly that job - never processes found by a parent process id, which Windows may have given to another
        # program (QA: PID reuse). A normal end leaves what the installer opened running; if YUMRAM closes mid-run,
        # Windows ends the job. Its state is read from its own process handle, so it is always this run.
        $run=$null; try{ $run=Start-YumAsDesktopUser -File (Join-Path $env:WINDIR 'System32\cmd.exe') -Arguments $cmd -Hidden -InJob }catch{ try{ Write-YumLog ('winget as the signed-in user could not start: {0}' -f $_.Exception.Message) }catch{}; return $null }
        if($null -eq $run){ return $null }
        try{
            $until=(Get-Date).AddMinutes([math]::Max(1,$TimeoutMinutes)); $why=''
            while($true){
                $text=''; try{ if([IO.File]::Exists($out)){ $text=[IO.File]::ReadAllText($out) } }catch{}
                $m=[regex]::Match($text,'YUMRAM-EXIT=(-?\d+)')
                if($m.Success){ $res=Get-YumWingetResult -Code ([int]$m.Groups[1].Value) -InstallerCode (Get-YumWingetInstallerCode $text); $res | Add-Member -NotePropertyName RanAsUser -NotePropertyValue $true -Force; return $res }
                # 5.28.9: a run that ended before YUMRAM looked is finished, not lost (it used to be waited for until the limit).
                if($run.HasExited){ Start-Sleep -Milliseconds 300; $text=''; try{ $text=[IO.File]::ReadAllText($out) }catch{}; $m=[regex]::Match($text,'YUMRAM-EXIT=(-?\d+)'); if($m.Success){ continue }; try{ Write-YumLog ('winget as the signed-in user ended without a result (cmd exit {0}).' -f $run.ExitCode) }catch{}; return $null }   # no result = the plain one-account note, never "code 1"
                if($null -ne $Stop -and [bool]$Stop['Stop']){ $why='stopped' } elseif((Get-Date) -gt $until){ $why='timeout' }
                if($why){ try{ $run.Kill() }catch{}; try{ Write-YumLog ('winget as the signed-in user: {0} - its job (winget and what it started) was ended.' -f $(if($why -eq 'stopped'){'stopped by you'}else{'no answer after {0} minutes' -f $TimeoutMinutes})) }catch{}; return (Get-YumWingetStopResult -Why $why -Minutes $TimeoutMinutes) }
                Start-Sleep -Milliseconds 1000
            }
        } finally { try{ $run.Release() }catch{} }
    } finally { Remove-Item -LiteralPath $out -Force -ErrorAction SilentlyContinue }
}

function Read-YumOpenText {
    # The text of a file another program is still writing; '' when it can't be read.
    param([string]$Path)
    try{ $fs=New-Object IO.FileStream($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete)) }catch{ return '' }
    try{ return (New-Object IO.StreamReader($fs,[Text.Encoding]::UTF8)).ReadToEnd() }catch{ return '' }finally{ $fs.Dispose() }
}
function Invoke-YumWingetUpgrade {
    # One "winget upgrade" with its output kept, so the result can be explained. Returns Get-YumWingetResult.
    # 5.28.5: -Stop (a synchronized hashtable; Stop=$true ends it) and -TimeoutMinutes. Start-Process -Wait also waited
    # for every program the installer started - an app it reopened kept YUMRAM "Updating..." forever. Now only winget
    # itself is waited for, at most TimeoutMinutes.
    # 5.28.8 (#56): -Name picks the build (x86/x64) from the program's name; a program installed for one account is
    # retried once with the signed-in user's normal rights when YUMRAM runs as administrator.
    param([Parameter(Mandatory=$true)][string]$Winget,[Parameter(Mandatory=$true)][string]$Id,[string]$Source='',[string]$Version='',[switch]$Unattended,[switch]$Install,$Stop=$null,[int]$TimeoutMinutes=30,[string]$Name='')
    $elev=$false; try{ $elev=[bool](Test-YumIsElevated) }catch{}
    $wingetArgs=@(Get-YumWingetUpgradeArguments -Id $Id -Source $Source -Version $Version -Unattended:$Unattended -Install:$Install -Architecture (Get-YumWingetArchitecture -Name $Name))
    if(-not (Test-YumWingetId $Id)){ return (Get-YumWingetResult -Code 0x8A150014) }
    if(($Source -and -not (Test-YumWingetSource $Source)) -or ($Version -and -not (Test-YumWingetVersionText $Version))){ return (Get-YumWingetResult -Code 0x8A150014) }
    $out=Join-Path $env:TEMP ('yumram-winget-{0}.txt' -f [guid]::NewGuid().ToString('N'))
    try{
        $p=Start-Process -FilePath $Winget -ArgumentList $wingetArgs -WindowStyle Hidden -PassThru -RedirectStandardOutput $out
        $null=$p.Handle   # keeps the exit code readable after it ends
        $until=(Get-Date).AddMinutes([math]::Max(1,$TimeoutMinutes)); $why=''; $look=0
        while(-not $p.WaitForExit(1000)){
            # 5.29.3 (Q-037): an automatic update stops when you open the program while it is still being downloaded.
            if($Unattended -and $Name -and (++$look)%3 -eq 0 -and (Test-YumWingetDownloading (Read-YumOpenText $out)) -and (Get-YumAppOpenState -Name $Name) -eq 'Open' -and (Test-YumWingetDownloading (Read-YumOpenText $out))){
                try{ $p.Kill() }catch{}; try{ Write-YumLog ('winget {0}: the program was opened during the download, stopped before installing.' -f $Id) }catch{}; return (Get-YumWingetStopResult -Why 'opened')
            }
            if($null -ne $Stop -and [bool]$Stop['Stop']){ $why='stopped' } elseif((Get-Date) -gt $until){ $why='timeout' }
            if($why){ try{ $p.Kill() }catch{}; try{ Write-YumLog ('winget {0}: {1}.' -f $Id,$(if($why -eq 'stopped'){'stopped by you'}else{'no answer after {0} minutes, stopped' -f $TimeoutMinutes})) }catch{}; return (Get-YumWingetStopResult -Why $why -Minutes $TimeoutMinutes) }
        }
        $text=''; try{ $text=[IO.File]::ReadAllText($out) }catch{}
        $res=Get-YumWingetResult -Code $p.ExitCode -InstallerCode (Get-YumWingetInstallerCode $text) -Elevated:$elev
        # 5.28.8 (#56): one build of a .NET runtime. winget finds no update for it (0x8A15002B) -> the guarded install;
        # and it counts as done only when that build's own entry shows the new version.
        $rtArch=$(if(-not $Install -and $Version -and $null -ne (Get-YumRuntimeArchKind -Id $Id)){ Get-YumWingetArchitecture -Name $Name }else{''})
        if($rtArch){
            if($res.Hex -eq '0x8A15002B'){ return (Invoke-YumRuntimeArchInstall -Winget $Winget -Id $Id -Name $Name -Version $Version -Stop $Stop -TimeoutMinutes $TimeoutMinutes -Unattended:$Unattended) }
            $res.TryAdmin=$false
            if($res.Ok){ $now=Get-YumRuntimeCopyVersion -Id $Id -Arch $rtArch; if($now -ne $Version){ $res.Ok=$false; $res.Text=('winget finished, but the {0} copy still shows {1}, not {2}. Press Check again in a minute.' -f $rtArch,$(if($now){$now}else{'nothing'}),$Version) } }
            return $res
        }
        if($res.AsUser -and $elev){
            if($Unattended -and $Name -and (Get-YumAppOpenState -Name $Name) -ne 'NotOpen'){ return (Get-YumWingetStopResult -Why 'opened') }
            try{ Write-YumLog ('winget {0}: installed for one account only - trying again with the signed-in user''s normal rights.' -f $Id) }catch{}
            $u=Invoke-YumWingetAsDesktopUser -Winget $Winget -Arguments $wingetArgs -Stop $Stop -TimeoutMinutes $TimeoutMinutes
            if($null -ne $u){ return $u }
        }
        return $res
    } finally { Remove-Item -LiteralPath $out -Force -ErrorAction SilentlyContinue }
}

function Get-YumWingetHomepage {
    # The program's official page from winget's catalogue (Homepage, else Publisher Url) - https only. '' when unknown.
    param([Parameter(Mandatory=$true)][string]$Winget,[Parameter(Mandatory=$true)][string]$Id)
    if(-not (Test-YumWingetId $Id)){ return '' }
    try{
        $prev=[Console]::OutputEncoding; [Console]::OutputEncoding=[Text.Encoding]::UTF8
        $out=@(& $Winget show --id $Id --exact --accept-source-agreements --disable-interactivity 2>$null); [Console]::OutputEncoding=$prev
        foreach($label in 'Homepage','Publisher Url'){
            foreach($l in $out){ $m=[regex]::Match([string]$l,('^\s*{0}:\s*(https://\S+)\s*$' -f [regex]::Escape($label))); if($m.Success){ return $m.Groups[1].Value } }
        }
    }catch{}
    return ''
}

function Start-YumWingetElevated {
    # Returns @{Proc;ResultFile}; throws when Windows' permission prompt is refused. 5.28.4 (#16): runs the fixed,
    # hash-checked Core\Admin\SystemAdmin.ps1 (Winget), which checks every entry again and runs only WinGet from
    # Windows' App Installer folder with Microsoft's signature (-Winget is not passed on).
    param([Parameter(Mandatory=$true)][string[]]$Ids,[string]$Winget='')
    # 5.28.4 (#19): an entry may be "id;source;version;mode" (bound to what you reviewed).
    $ok=@($Ids | Where-Object { $pp=@(([string]$_) -split ';'); $pp.Count -le 4 -and (Test-YumWingetId $pp[0]) -and ($pp.Count -lt 2 -or -not $pp[1] -or (Test-YumWingetSource $pp[1])) -and ($pp.Count -lt 3 -or -not $pp[2] -or (Test-YumWingetVersionText $pp[2])) -and ($pp.Count -lt 4 -or $pp[3] -in '','install') }); if(-not $ok.Count){ throw 'No valid program to update.' }
    return (Start-YumSystemAdmin -Action Winget -Parameters @{Ids=($ok -join ',')})
}

function Get-YumWingetInstalledVersion {
    # The installed version winget sees now ("winget list --id X --exact"): '' when it is no longer installed,
    # $null when winget could not answer. 5.28.4 (#19): read with the language-independent table reader.
    param([Parameter(Mandatory=$true)][string]$Winget,[Parameter(Mandatory=$true)][string]$Id)
    if(-not (Test-YumWingetId $Id)){ return $null }
    try{
        $r=Invoke-YumWingetRead -Winget $Winget -Arguments @('list','--id',$Id,'--exact','--accept-source-agreements','--disable-interactivity')
        $t=@(Read-YumWingetTables -Lines $r.Lines)
        if(-not $t.Count){ if(('0x{0:X8}' -f $r.Code) -eq '0x8A150014'){ return '' }; return $null }
        $row=@(ConvertTo-YumWingetPackageRows -Table $t[0] | Where-Object { [string]$_.Id -eq $Id }) | Select-Object -First 1
        if($null -ne $row -and -not [bool]$row.Truncated){ return [string]$row.Version }
    }catch{}
    return $null
}
function Resolve-YumUpdateOutcome {
    # After the run, the fresh "winget upgrade" list is the proof: a program counts as updated only when the update is
    # gone from the list AND winget sees a different installed version. $Installed: the version now ('' = no longer
    # installed, $null = unknown). Returns 'Updated' | 'NotChanged' | 'Failed' | 'Removed'.
    # 5.28.8 (#56): -Key = the row (Get-YumUpdateRowKey) - one build of a .NET runtime is matched with the same build.
    param($Result,[string]$Id,[string]$OldVersion,[object[]]$Fresh,$Installed=$null,[string]$Key='')
    if(-not $Key){ $Key=$Id }
    $still=@($Fresh | Where-Object { [string]$_.Id -eq $Id -and (Get-YumUpdateRowKey $_) -eq $Key }) | Select-Object -First 1
    if($null -ne $Installed -and [string]$Installed -eq ''){ return 'Removed' }
    if($null -eq $still){
        if($null -ne $Installed -and [string]$Installed -eq $OldVersion){ if($Result -and $Result.Ok){ return 'NotChanged' }; return 'Failed' }
        if($Result -and -not $Result.Ok -and $null -eq $Installed){ return 'Failed' }
        return 'Updated'
    }
    if([string]$still.Version -ne $OldVersion -and $Result -and $Result.Ok){ return 'Updated' }
    if($Result -and $Result.Ok){ return 'NotChanged' }
    return 'Failed'
}

# ---------------------------------------------------------------------------------------------------------------------
# 5.28.4 (GitHub #19): program updates you can trust - exact package and source, your holds, a history that never
# claims a false success, a list to take to a new PC, and (only if you turn it on) updates while you are away.
# Files in YUMRAM's data folder: app-update-holds.json, app-update-known.json, app-update-history.json.
# ---------------------------------------------------------------------------------------------------------------------
function Test-YumWingetSource { param([string]$Source) return ([string]$Source -match '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$') }
function Test-YumWingetVersionText { param([string]$Version) return ([string]$Version -match '^[A-Za-z0-9][A-Za-z0-9.+_-]{0,63}$') }
function Get-YumAppUpdatePath { param([string]$Name) return (Join-Path ([string]$script:Yum.ConfigDirectory) $Name) }
function Read-YumAppUpdateJson {
    param([string]$Name,$Default)
    $p=Get-YumAppUpdatePath $Name
    try{ if([IO.File]::Exists($p)){ $o=[IO.File]::ReadAllText($p) | ConvertFrom-Json; if($null -ne $o){ return $o } } }catch{ try{ Move-Item -LiteralPath $p -Destination ($p+'.damaged') -Force }catch{} }
    return $Default
}
function Write-YumAppUpdateJson {
    param([string]$Name,$Value)
    $p=Get-YumAppUpdatePath $Name; $t=$p+'.tmp'
    [IO.File]::WriteAllText($t,(ConvertTo-Json -InputObject $Value -Depth 6),(New-Object Text.UTF8Encoding($false)))
    if([IO.File]::Exists($p)){ [IO.File]::Replace($t,$p,[NullString]::Value) }else{ [IO.File]::Move($t,$p) }
}

# ---- Holds: "Skip this version" (until a newer one comes) and "Never update this" - for the buttons, Update all,
# the automatic run and the Health check alike.
function Get-YumAppHolds { return @(@(Read-YumAppUpdateJson 'app-update-holds.json' @()) | Where-Object { $null -ne $_ -and $_.PSObject.Properties['Id'] }) }
function Set-YumAppHold {
    param([Parameter(Mandatory=$true)][string]$Id,[string]$Source='',[ValidateSet('Version','Always')][string]$Mode='Version',[string]$Version='',[string]$Name='')
    $list=@(Get-YumAppHolds | Where-Object { -not ([string]$_.Id -eq $Id -and [string]$_.Source -eq $Source) })
    $list+=[pscustomobject]@{Id=$Id;Source=$Source;Mode=$Mode;Version=$Version;Name=$Name;Since=(Get-Date).ToUniversalTime().ToString('o')}
    Write-YumAppUpdateJson 'app-update-holds.json' @($list)
}
function Remove-YumAppHold {
    param([Parameter(Mandatory=$true)][string]$Id,[string]$Source='')
    Write-YumAppUpdateJson 'app-update-holds.json' @(Get-YumAppHolds | Where-Object { -not ([string]$_.Id -eq $Id -and [string]$_.Source -eq $Source) })
}
function Get-YumAppHold {
    # The hold that applies to this update now, or $null. "This version" ends by itself when a newer version comes.
    param($App,[object[]]$Holds=$null)
    if($null -eq $Holds){ $Holds=@(Get-YumAppHolds) }
    foreach($h in @($Holds)){
        if([string]$h.Id -ne [string]$App.Id -or [string]$h.Source -ne [string]$App.Source){ continue }
        if([string]$h.Mode -eq 'Always' -or [string]$h.Version -eq [string]$App.Available){ return $h }
    }
    return $null
}

# ---- Package identity: publisher and official page from WinGet's catalogue for the exact ID and source.
function Get-YumWingetPackageInfo {
    # Read=$false when WinGet's answer could not be read (other display language, no answer): shown as "unknown".
    param([Parameter(Mandatory=$true)][string]$Winget,[Parameter(Mandatory=$true)][string]$Id,[string]$Source='')
    $info=[ordered]@{Read=$false;Publisher='';Homepage='';InstallerType='';Version=''}
    if(-not (Test-YumWingetId $Id) -or ($Source -and -not (Test-YumWingetSource $Source))){ return [pscustomobject]$info }
    try{
        $a=@('show','--id',$Id,'--exact'); if($Source){ $a+=@('--source',$Source) }; $a+=@('--accept-source-agreements','--disable-interactivity')
        $r=Invoke-YumWingetRead -Winget $Winget -Arguments $a
        if($r.Code -ne 0){ return [pscustomobject]$info }
        foreach($l in @($r.Lines)){
            $m=[regex]::Match([string]$l,'^(Publisher|Homepage|Publisher Url|Version|Installer Type|  Installer Type):\s*(.+?)\s*$')
            if(-not $m.Success){ continue }
            switch($m.Groups[1].Value.Trim()){
                'Publisher' { if(-not $info.Publisher){ $info.Publisher=$m.Groups[2].Value } }
                'Version' { if(-not $info.Version){ $info.Version=$m.Groups[2].Value } }
                'Installer Type' { if(-not $info.InstallerType){ $info.InstallerType=$m.Groups[2].Value } }
                default { if(-not $info.Homepage -and $m.Groups[2].Value -match '^https://\S+$'){ $info.Homepage=$m.Groups[2].Value } }
            }
        }
        $info.Read=[bool]($info.Publisher -and $info.Version)
    }catch{}
    return [pscustomobject]$info
}
function Get-YumAppKnown { $o=Read-YumAppUpdateJson 'app-update-known.json' $null; if($null -eq $o){ return [pscustomobject]@{} }; return $o }
function Update-YumAppKnown {
    # Remembers the publisher of a package the first time it is seen; -Trusted once you updated it yourself.
    param([Parameter(Mandatory=$true)][string]$Id,[string]$Source='',[string]$Publisher='',[string]$Homepage='',[switch]$Trusted,[switch]$AcceptPublisher)
    $k=Get-YumAppKnown; $key=('{0}|{1}' -f $Source,$Id)
    $cur=$null; if($k.PSObject.Properties[$key]){ $cur=$k.$key }
    if($null -eq $cur){ $cur=[pscustomobject]@{Publisher=$Publisher;Homepage=$Homepage;Seen=(Get-Date).ToUniversalTime().ToString('o');Trusted=$false}; $k | Add-Member -NotePropertyName $key -NotePropertyValue $cur -Force }
    if($AcceptPublisher -and $Publisher){ $cur.Publisher=$Publisher }
    if(-not [string]$cur.Publisher -and $Publisher){ $cur.Publisher=$Publisher }
    if($Homepage){ $cur.Homepage=$Homepage }
    if($Trusted){ $cur.Trusted=$true }
    Write-YumAppUpdateJson 'app-update-known.json' $k
    return $cur
}
function Get-YumAppPublisherState {
    # 'New' (first time), 'Same', 'Changed' (stop: review first) or 'Unknown' (WinGet's answer could not be read).
    param([Parameter(Mandatory=$true)][string]$Id,[string]$Source='',$Info)
    if($null -eq $Info -or -not [bool]$Info.Read){ return 'Unknown' }
    $k=Get-YumAppKnown; $key=('{0}|{1}' -f $Source,$Id)
    if(-not $k.PSObject.Properties[$key] -or -not [string]$k.$key.Publisher){ return 'New' }
    if(([string]$k.$key.Publisher).Trim() -eq ([string]$Info.Publisher).Trim()){ return 'Same' }
    return 'Changed'
}

# ---- Immediately before installing: is the reviewed version still what the same source offers?
function Test-YumWingetPreflight {
    param([Parameter(Mandatory=$true)][string]$Winget,[Parameter(Mandatory=$true)][string]$Id,[string]$Source='',[string]$Version='',[string]$Name='')
    $res=[ordered]@{Ok=$false;Reason='Unreadable';Available='';Text='WinGet''s answer could not be read, so the update was not started.'}
    if(-not (Test-YumWingetId $Id) -or ($Source -and -not (Test-YumWingetSource $Source))){ $res.Reason='Invalid'; $res.Text='Not a valid package.'; return [pscustomobject]$res }
    # 5.28.8 (#56): one build of a .NET runtime - winget's list may not show it, so the check is the catalogue's newest
    # installer for that build and that build's own installed version.
    $rtArch=$(if($Version -and $null -ne (Get-YumRuntimeArchKind -Id $Id)){ Get-YumWingetArchitecture -Name $Name }else{''})
    if($rtArch){
        try{
            $r=Invoke-YumWingetRead -Winget $Winget -Arguments @('show','--id',$Id,'--exact','--architecture',$rtArch,'--source','winget','--accept-source-agreements','--disable-interactivity')
            $o=Get-YumRuntimeInstallerOffer -Lines $r.Lines -Id $Id -Arch $rtArch
            $have=Get-YumRuntimeCopyVersion -Id $Id -Arch $rtArch
            if($null -eq $o){ return [pscustomobject]$res }
            $res.Available=[string]$o.Version
            if([string]$o.Version -ne $Version){ $res.Reason='Changed'; $res.Text=('WinGet now offers version {0} instead of {1}. Press Check again and look at it before updating.' -f $o.Version,$Version); return [pscustomobject]$res }
            if($have -and [version]$have -ge [version]$Version){ $res.Reason='Gone'; $res.Text='This copy is already up to date. Press Check again.'; return [pscustomobject]$res }
            $res.Ok=$true; $res.Reason=''; $res.Text=''
        }catch{}
        return [pscustomobject]$res
    }
    try{
        $a=@('list','--id',$Id,'--exact'); if($Source){ $a+=@('--source',$Source) }; $a+=@('--upgrade-available','--accept-source-agreements','--disable-interactivity')
        $r=Invoke-YumWingetRead -Winget $Winget -Arguments $a
        $t=@(Read-YumWingetTables -Lines $r.Lines)
        if(-not $t.Count){ if($r.Code -eq 0 -or ('0x{0:X8}' -f $r.Code) -eq '0x8A150014'){ $res.Reason='Gone'; $res.Text='WinGet no longer offers this update from this source. Press Check again.' }; return [pscustomobject]$res }
        $row=@(ConvertTo-YumWingetPackageRows -Table $t[0] -Source $Source | Where-Object { [string]$_.Id -eq $Id }) | Select-Object -First 1
        if($null -eq $row){ $res.Reason='Gone'; $res.Text='WinGet no longer offers this update from this source. Press Check again.'; return [pscustomobject]$res }
        $res.Available=[string]$row.Available
        if($Version -and [string]$row.Available -ne $Version){ $res.Reason='Changed'; $res.Text=('WinGet now offers version {0} instead of {1}. Press Check again and look at it before updating.' -f $row.Available,$Version); return [pscustomobject]$res }
        $res.Ok=$true; $res.Reason=''; $res.Text=''
    }catch{}
    return [pscustomobject]$res
}

# ---- History: one line per attempt, kept on this PC (300 newest). Never "Updated" without the version check.
function Add-YumAppUpdateHistory {
    param([Parameter(Mandatory=$true)][hashtable]$Entry)
    $e=[ordered]@{Time=(Get-Date).ToUniversalTime().ToString('o');Id='';Name='';Source='';Publisher='';From='';To='';Now='';Outcome='';Code='';InstallerCode=0;Reboot=$false;How='You';Note=''}
    foreach($k in @($Entry.Keys)){ if($e.Contains($k)){ $e[$k]=$Entry[$k] } }
    $e.Note=([string]$e.Note -replace '[A-Za-z]:\\Users\\[^\\\s]+','%USERPROFILE%')
    $list=@(@(Read-YumAppUpdateJson 'app-update-history.json' @()) | Where-Object { $null -ne $_ })
    $list=@($list+[pscustomobject]$e | Select-Object -Last 300)
    Write-YumAppUpdateJson 'app-update-history.json' @($list)
}
function Get-YumAppUpdateHistory { return @(@(Read-YumAppUpdateJson 'app-update-history.json' @()) | Where-Object { $null -ne $_ -and $_.PSObject.Properties['Outcome'] } | Sort-Object { [string]$_.Time } -Descending) }

# ---- A list of this PC's programs (WinGet export) and installing from such a list - every package shown first.
function Get-YumWingetSources {
    param([Parameter(Mandatory=$true)][string]$Winget)
    try{ $r=Invoke-YumWingetRead -Winget $Winget -Arguments @('source','list','--disable-interactivity'); $t=@(Read-YumWingetTables -Lines $r.Lines); if($t.Count){ return @($t[0].Rows | ForEach-Object { [string]$_[0] } | Where-Object { Test-YumWingetSource $_ }) } }catch{}
    return @()
}
function Export-YumWingetList {
    param([Parameter(Mandatory=$true)][string]$Winget,[Parameter(Mandatory=$true)][string]$Path)
    $tmp=Join-Path $env:TEMP ('yumram-export-{0}.json' -f [guid]::NewGuid().ToString('N'))
    try{
        $r=Invoke-YumWingetRead -Winget $Winget -Arguments @('export','-o',$tmp,'--include-versions','--accept-source-agreements','--disable-interactivity')
        if(-not [IO.File]::Exists($tmp)){ return [pscustomobject]@{Ok=$false;Count=0;Text=('WinGet could not write the list (0x{0:X8}).' -f $r.Code)} }
        $chk=Read-YumWingetImport -Path $tmp
        if(-not $chk.Ok){ return [pscustomobject]@{Ok=$false;Count=0;Text=$chk.Text} }
        Copy-Item -LiteralPath $tmp -Destination $Path -Force
        return [pscustomobject]@{Ok=$true;Count=@($chk.Packages).Count;Text=('{0} programs saved.' -f @($chk.Packages).Count)}
    } finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
}
function Read-YumWingetImport {
    # Reads a WinGet package list strictly: only package IDs and source names that look right, at most 500 packages,
    # nothing else is used (no scripts, no installer addresses). -Sources: the sources this PC has (others are refused).
    param([Parameter(Mandatory=$true)][string]$Path,[string[]]$Sources=@(),[hashtable]$Installed=@{})
    $bad={ param($t) [pscustomobject]@{Ok=$false;Packages=@();Problems=@();Text=$t} }
    try{ $fi=New-Object IO.FileInfo $Path; if(-not $fi.Exists){ return (& $bad 'The file does not exist.') }; if($fi.Length -gt 1MB){ return (& $bad 'The file is too big for a program list.') } }catch{ return (& $bad 'The file could not be opened.') }
    $j=$null; try{ $j=[IO.File]::ReadAllText($Path) | ConvertFrom-Json }catch{ return (& $bad 'This is not a WinGet program list (not valid JSON).') }
    if($null -eq $j -or -not $j.PSObject.Properties['Sources']){ return (& $bad 'This is not a WinGet program list (no "Sources").') }
    $pk=@(); $problems=@(); $seen=@{}
    foreach($s in @($j.Sources)){
        $sn=''; try{ $sn=[string]$s.SourceDetails.Name }catch{}
        if(-not (Test-YumWingetSource $sn)){ $problems+='A source without a valid name was skipped.'; continue }
        if($Sources.Count -and $Sources -notcontains $sn){ $problems+=('Source "{0}" is not set up on this PC - its programs were skipped.' -f $sn); continue }
        foreach($p in @($(if($s.PSObject.Properties['Packages']){$s.Packages}else{@()}))){
            $id=''; try{ $id=[string]$p.PackageIdentifier }catch{}
            if(-not (Test-YumWingetId $id)){ $problems+=('Skipped an entry with an invalid package ID.'); continue }
            $key=$sn+'|'+$id; if($seen.ContainsKey($key)){ continue }; $seen[$key]=$true
            $ver=''; try{ if($p.PSObject.Properties['Version']){ $ver=[string]$p.Version } }catch{}
            if($ver -and -not (Test-YumWingetVersionText $ver)){ $ver='' }
            $pk+=[pscustomobject]@{Id=$id;Source=$sn;Version=$ver;Installed=$Installed.ContainsKey($id)}
            if($pk.Count -ge 500){ $problems+='Only the first 500 programs are used.'; break }
        }
        if($pk.Count -ge 500){ break }
    }
    if(-not $pk.Count){ return [pscustomobject]@{Ok=$false;Packages=@();Problems=$problems;Text='The list has no programs YUMRAM can use.'} }
    return [pscustomobject]@{Ok=$true;Packages=$pk;Problems=@($problems | Select-Object -Unique);Text=('{0} programs in the list.' -f $pk.Count)}
}
function Get-YumWingetInstalledIds {
    param([Parameter(Mandatory=$true)][string]$Winget)
    $h=@{}
    try{ $r=Invoke-YumWingetRead -Winget $Winget -Arguments @('list','--accept-source-agreements','--disable-interactivity'); foreach($t in @(Read-YumWingetTables -Lines $r.Lines)){ foreach($row in @(ConvertTo-YumWingetPackageRows -Table $t)){ if(Test-YumWingetId $row.Id){ $h[[string]$row.Id]=[string]$row.Version } } } }catch{}
    return $h
}

# ---- Updates while you are away (Settings > Updates, off unless you turn it on).
function Get-YumIdleSeconds {
    try{ return [double][YumAppIdle]::Seconds() }catch{}
    try{
        Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class YumAppIdle {
    [StructLayout(LayoutKind.Sequential)] struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }
    [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref LASTINPUTINFO plii);
    public static double Seconds() { LASTINPUTINFO i = new LASTINPUTINFO(); i.cbSize = (uint)Marshal.SizeOf(i); if (!GetLastInputInfo(ref i)) return -1; return ((uint)Environment.TickCount - i.dwTime) / 1000.0; }
}
'@ -ErrorAction Stop
        return [double][YumAppIdle]::Seconds()
    }catch{ return -1 }
}
function Test-YumAutoAppUpdateConditions {
    # @{Ok;Reason}. Only while you are away, on mains power, not during a game, no restart or other installation waiting.
    param([int]$IdleMinutes=10)
    try{ if(-not [bool]$script:Yum['GameIdle'] -and ([bool]$script:Yum['QuietGameRunning'] -or ($script:Yum.Snapshot -and $script:Yum.Snapshot.Game -and [bool]$script:Yum.Snapshot.Game.Detected))){ return [pscustomobject]@{Ok=$false;Reason='a game is running'} } }catch{}
    $idle=Get-YumIdleSeconds; if($idle -lt 0 -or $idle -lt $IdleMinutes*60){ return [pscustomobject]@{Ok=$false;Reason='you are using the PC'} }
    try{ Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue; if([string][System.Windows.Forms.SystemInformation]::PowerStatus.PowerLineStatus -eq 'Offline'){ return [pscustomobject]@{Ok=$false;Reason='on battery'} } }catch{}
    try{ if(Get-Command Test-YumRestartPending -ErrorAction SilentlyContinue){ if(Test-YumRestartPending){ return [pscustomobject]@{Ok=$false;Reason='Windows waits for a restart'} } } }catch{}
    if(@(Get-Process -Name msiexec -ErrorAction SilentlyContinue).Count -gt 1){ return [pscustomobject]@{Ok=$false;Reason='another installation is running'} }
    return [pscustomobject]@{Ok=$true;Reason=''}
}
function Get-YumUninstallEntries {
    # The programs in Windows' own list, with the three places that can name their folder.
    foreach($k in 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*','HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'){
        foreach($e in @(Get-ItemProperty -Path $k -ErrorAction SilentlyContinue)){
            $v=@{}; foreach($n in 'DisplayName','InstallLocation','DisplayIcon','UninstallString'){ $v[$n]=$(if($e.PSObject.Properties[$n]){[string]$e.$n}else{''}) }
            if($v.DisplayName){ [pscustomobject]$v }
        }
    }
}
function Get-YumAppFolders {
    # The folders a program runs from. Many entries name none (58 of 103 on one PC): then its icon or its uninstaller tells.
    # A folder counts only when a program is in it that is not just its setup or uninstaller.
    param([string]$Name,[object[]]$Entries)
    $out=@()
    foreach($e in @($Entries | Where-Object { [string]$_.DisplayName -eq $Name })){
        $try=@(([string]$e.InstallLocation).Trim().Trim('"'))
        $icon=(([string]$e.DisplayIcon) -replace ',\s*-?\d+\s*$','').Trim().Trim('"'); if($icon -match '\.(exe|ico)$'){ $try+=$icon }
        $un=[string]$e.UninstallString; if($un -match '^\s*"([^"]+\.exe)"' -or $un -match '^\s*(.+?\.exe)(\s|$)'){ $try+=$Matches[1] }
        foreach($p in $try){
            if(-not $p){ continue }
            try{
                $p=[IO.Path]::GetFullPath($p); if($p -match '\.(exe|ico)$'){ if(-not [IO.File]::Exists($p)){ continue }; $p=[IO.Path]::GetDirectoryName($p) }
                while([IO.Path]::GetFileName($p) -match '^(_?uninst.*|installer|setup)$'){ $p=[IO.Path]::GetDirectoryName($p) }
                # Setup files kept by Windows or by an installer are not where the program runs.
                if(-not [IO.Directory]::Exists($p) -or $p -match '\\(Package Cache|InstallShield Installation Information)(\\|$)' -or ($env:windir -and ($p.TrimEnd('\')+'\').StartsWith($env:windir.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase))){ continue }
                $has=$false; foreach($x in [IO.Directory]::EnumerateFiles($p,'*.exe',[IO.SearchOption]::AllDirectories)){ if([IO.Path]::GetFileName($x) -notmatch '^(unins|uninst|setup|install)'){ $has=$true; break } }
                if($has){ $out+=$p.TrimEnd('\')+'\'; break }
            }catch{}
        }
    }
    return @($out | Select-Object -Unique)
}
function ConvertTo-YumPlainAppName {
    # 'Notepad++ (64-bit x64) 8.7' and 'Notepad++' are the same program.
    param([string]$Name)
    return ((($Name -replace '\([^)]*\)',' ' -replace '(?i)\b(x64|x86|64-bit|32-bit|version|v?\d+(\.\d+)*)\b',' ') -replace '[^\p{L}\p{N}+#]','').ToLowerInvariant())
}
function Get-YumAppOpenState {
    # 5.29.3 (Q-037): is this program open? 'Open', 'NotOpen' or 'Unknown'. Without a known folder the answer used to be "not
    # open", so an open program could be updated, although the question promises never to do that. Unknown now waits as well.
    param([string]$Name,[object[]]$Entries,[object[]]$Running)
    if(-not $PSBoundParameters.ContainsKey('Entries')){ $Entries=@(Get-YumUninstallEntries) }
    $dirs=@(Get-YumAppFolders -Name $Name -Entries $Entries); if(-not $dirs.Count){ return 'Unknown' }
    if(-not $PSBoundParameters.ContainsKey('Running')){
        $Running=@(foreach($p in @(Get-Process -ErrorAction SilentlyContinue)){
            $path=''; $title=''; $sid=0; try{ $path=[string][YumRamProcActivity]::ImagePath($p.Id) }catch{}; try{ $sid=[int]$p.SessionId }catch{}
            if($path){ try{ $title=[string][Diagnostics.FileVersionInfo]::GetVersionInfo($path).ProductName }catch{} }
            [pscustomobject]@{Name=[string]$p.ProcessName;Path=$path;Title=$title;Session=$sid} })
    }
    $want=ConvertTo-YumPlainAppName $Name
    foreach($r in @($Running)){
        if($r.Path){
            foreach($d in $dirs){ if(([string]$r.Path).StartsWith($d,[StringComparison]::OrdinalIgnoreCase)){ return 'Open' } }
            if($want -and $r.Title -and (ConvertTo-YumPlainAppName ([string]$r.Title)) -eq $want){ return 'Open' }   # runs from another folder
        }elseif([int]$r.Session -gt 0){
            # Windows does not say where a program with administrator rights runs: its file name in the folder tells.
            foreach($d in $dirs){ try{ if(@([IO.Directory]::EnumerateFiles($d,([string]$r.Name+'.exe'),[IO.SearchOption]::AllDirectories) | Select-Object -First 1).Count){ return 'Open' } }catch{ return 'Unknown' } }
        }
    }
    return 'NotOpen'
}
function Get-YumAutoUpdateNote {
    # What the last automatic run left for you, and why - only programs that still have an update. '' = nothing to say.
    param($Run,[string[]]$Offered)
    if($null -eq $Run -or -not $Run.PSObject.Properties['LastRun']){ return '' }
    $when=''; try{ $when=[datetime]::Parse([string]$Run.LastRun,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime().ToString('g') }catch{}
    $say=@()
    foreach($x in @('Open','{0} {1} open, so {2} left alone.'),@('CantTell','YUMRAM can''t tell whether {0} {1} open. Close {3} and update {3} yourself.'),@('New','{0}: update once yourself first. YUMRAM only repeats what you have done before, from the same publisher.'),@('Failed','{0}: the update didn''t work.')){
        $n=@(); if($Run.PSObject.Properties[$x[0]]){ $n=@(@($Run.($x[0])) | Where-Object { $_ -and $Offered -contains [string]$_ }) }; if(-not $n.Count){ continue }
        $names=($n | Select-Object -First 4) -join ', '; if($n.Count -gt 4){ $names+=' and {0} more' -f ($n.Count-4) }
        $many=$n.Count -gt 1; $be=$(if($x[0] -eq 'Open'){ if($many){'were'}else{'was'} }else{ if($many){'are'}else{'is'} })
        $say+=$x[1] -f $names,$be,$(if($many){'they were'}else{'it was'}),$(if($many){'them'}else{'it'})
    }
    if(-not $say.Count){ return '' }
    return ('Last automatic run{0}: {1}' -f $(if($when){' '+$when}else{''}),($say -join ' '))
}
function Invoke-YumAutoAppUpdates {
    # One unattended pass (background). Only programs you have updated with YUMRAM yourself before, from the same
    # source and the same publisher, not on hold, surely not open right now. No agreement is accepted on your behalf: a
    # program that needs one waits for you. Every attempt goes into the history. Returns @{Updated;Waiting;Open;CantTell;New;Failed;Text}
    # (Waiting = all that were not updated; the lists after it say why, for the Updates page).
    param([Parameter(Mandatory=$true)][string]$Winget,[int]$Max=10)
    $sum=[ordered]@{Updated=@();Waiting=@();Open=@();CantTell=@();New=@();Failed=@();Text=''}
    $o=Get-YumOutdatedApps; if(-not $o.Available -or -not $o.Readable){ $sum.Text=[string]$o.Note; return [pscustomobject]$sum }
    $holds=@(Get-YumAppHolds); $known=Get-YumAppKnown; $n=0
    foreach($a in @($o.Apps)){
        if($n -ge $Max){ break }
        if([bool]$a.Truncated -or -not (Test-YumWingetId $a.Id) -or $null -ne (Get-YumAppHold -App $a -Holds $holds)){ continue }
        $key=('{0}|{1}' -f $a.Source,$a.Id); if(-not $known.PSObject.Properties[$key] -or -not [bool]$known.$key.Trusted){ $sum.Waiting+=$a.Name; $sum.New+=$a.Name; continue }
        $c=Test-YumAutoAppUpdateConditions; if(-not $c.Ok){ $sum.Text=('Stopped: {0}.' -f $c.Reason); break }
        $info=Get-YumWingetPackageInfo -Winget $Winget -Id $a.Id -Source $a.Source
        if((Get-YumAppPublisherState -Id $a.Id -Source $a.Source -Info $info) -ne 'Same'){ $sum.Waiting+=$a.Name; $sum.New+=$a.Name; continue }
        $is=Get-YumAppOpenState -Name $a.Name; if($is -ne 'NotOpen'){ $sum.Waiting+=$a.Name; $sum[$(if($is -eq 'Open'){'Open'}else{'CantTell'})]+=$a.Name; continue }
        $pf=Test-YumWingetPreflight -Winget $Winget -Id $a.Id -Source $a.Source -Version $a.Available -Name ([string]$a.Name)
        if(-not $pf.Ok){ $sum.Waiting+=$a.Name; $sum.Failed+=$a.Name; continue }
        if((Get-YumAppOpenState -Name $a.Name) -ne 'NotOpen'){ $sum.Waiting+=$a.Name; $sum.Open+=$a.Name; continue }   # opened during the checks above
        $n++
        $r=Invoke-YumWingetUpgrade -Winget $Winget -Id $a.Id -Source $a.Source -Version $a.Available -Unattended -Name ([string]$a.Name)
        if([string]$r.Hex -eq 'OPENED'){ $sum.Waiting+=$a.Name; $sum.Open+=$a.Name; continue }
        $rk=Get-YumUpdateRowKey $a
        $now=$(if($rk -ne [string]$a.Id){ Get-YumRuntimeCopyVersion -Id $a.Id -Arch (Get-YumWingetArchitecture -Name ([string]$a.Name)) }else{ Get-YumWingetInstalledVersion -Winget $Winget -Id $a.Id })
        $out=if($r.Ok -and $null -ne $now -and [string]$now -ne '' -and [string]$now -ne [string]$a.Version){'Updated'}elseif($r.Ok -and $null -eq $now){'NotVerified'}elseif($r.Ok){'NotChanged'}elseif($null -ne $now -and [string]$now -eq ''){'Removed'}else{'Failed'}
        try{ Add-YumAppUpdateHistory @{Id=$a.Id;Name=$a.Name;Source=$a.Source;Publisher=[string]$info.Publisher;From=$a.Version;To=$a.Available;Now=[string]$now;Outcome=$out;Code=[string]$r.Hex;InstallerCode=[int]$r.InstallerCode;Reboot=[bool]$r.Reboot;How='Automatic';Note=[string]$r.Text} }catch{}
        if($out -eq 'Updated'){ $sum.Updated+=$a.Name }else{ $sum.Waiting+=$a.Name; $sum.Failed+=$a.Name }
    }
    $sum.Text=$(if(@($sum.Updated).Count){ 'Updated while you were away: {0}.' -f (@($sum.Updated) -join ', ') }else{ [string]$sum.Text })
    return [pscustomobject]$sum
}

function New-YumUpdateRow {
    param([string]$Area,[string]$Name,[string]$State,[string]$Text,[string]$Advice,[string]$Action='',[string]$ActionText='',$Data=$null,[string]$StateText='')
    if(-not $StateText){ $StateText=switch($State){'Good'{'Up to date'};'Warning'{'Update ready'};'Bad'{'Needs update'};default{'Info'}} }
    # 5.19.2: Pickable rows get a tick-box (programs, drivers, firmware); Key identifies the row across list refreshes.
    $key=('{0}|{1}' -f $Area,$(try{ if($Data -and $Data.PSObject.Properties['UpdateId']){[string]$Data.UpdateId}elseif($Data -and $Data.PSObject.Properties['Id']){ if($Data.PSObject.Properties['Name']){ Get-YumUpdateRowKey $Data }else{[string]$Data.Id} }else{$Name} }catch{$Name}))   # 5.28.8 (#56): x86 and x64 runtime rows are two rows
    [pscustomobject]@{Area=$Area;Name=$Name;State=$State;StateText=$StateText;Text=$Text;Advice=$Advice;Action=$Action;ActionText=$ActionText;Data=$Data;Key=$key;Pickable=($Action -in 'update','wu');Selected=$false}
}

function Get-YumBiosAddressNote {
    # 5.29.3 (line 244): Dell's and Lenovo's support pages are opened for exactly this PC - the web address then holds its
    # service tag or serial number. The row says so, without showing the address or the number. '' for every other address.
    # Tested.
    param([string]$SupportUrl)
    if($SupportUrl -match '\Ahttps://www\.dell\.com/support/home/product-support/servicetag/[^/]+/'){ return 'The button opens Dell''s page for exactly this PC. The web address contains this PC''s service tag.' }
    if($SupportUrl -match '\Ahttps://pcsupport\.lenovo\.com/search\?query=.+'){ return 'The button opens Lenovo''s page for exactly this PC. The web address contains this PC''s serial number.' }
    return ''
}

function ConvertTo-YumDeviceUpdateRows {
    # Turns the Windows Update offers, the firmware info and the graphics drivers into rows for the list.
    param($Offers,$Firmware,[object[]]$Gpus)
    $rows=@()
    foreach($o in @($Offers.Items | Where-Object { $_.Kind -in 'Driver','Firmware' })){
        $isFw=($o.Kind -eq 'Firmware')
        $txt=('{0}{1}  •  {2} MB' -f $(if($o.Maker){$o.Maker+'  •  '}else{''}),$(if($o.Date){'version from {0:d}' -f $o.Date}else{'new version'}),$o.SizeMB)
        $adv=if($isFw){'Firmware updates fix bugs and security holes in the hardware itself. Plug in the charger, close your work and do not turn the PC off while it installs - it usually restarts.'}else{'Published by the hardware maker through Windows Update and signed by Microsoft. Windows may need a restart.'}
        $rows+=New-YumUpdateRow -Area $o.Kind -Name $o.Title -State 'Warning' -Text $txt -Advice $adv -Action 'wu' -ActionText $(if($isFw){'Install firmware update…'}else{'Install driver update…'}) -Data $o
    }
    if($Firmware -and $Firmware.BiosVersion){
        $age=if($Firmware.BiosDate){ ((Get-Date)-$Firmware.BiosDate).TotalDays }else{ -1 }
        $st=if($age -gt 730){'Info'}else{'Good'}
        $when=if($Firmware.BiosDate){ 'built {0} ({1})' -f $Firmware.BiosDate.ToString('d MMM yyyy',[Globalization.CultureInfo]::InvariantCulture),$(if($age -lt 60){'recent'}elseif($age -lt 365){'{0:N0} months old' -f ($age/30)}else{'{0:N1} years old' -f ($age/365)}) }else{'date unknown'}
        $search=([string]$Firmware.SupportUrl -like 'https://duckduckgo.com/*')
        $rows+=New-YumUpdateRow -Area 'Firmware' -Name ('BIOS / UEFI {0}' -f $Firmware.BiosVersion) -State $st -StateText $(if($st -eq 'Good'){'Recent'}else{'Check maker'}) -Text ('{0} {1}  •  {2}' -f $Firmware.Maker,$Firmware.Model,$when) -Advice ('If Windows Update has a firmware update for this PC it is listed above. Otherwise {0} publishes BIOS updates on this model''s support page - {3}. The date here is the firmware''s build date; the maker''s site often lists a release date a few weeks or months later for the same version, so compare the version number ({2}). Only update the BIOS if the maker lists a fix you need, with the charger plugged in.{4}' -f $(if($Firmware.Maker){$Firmware.Maker}else{'the maker'}),$Firmware.Model,$Firmware.BiosVersion,$(if($search){'the button searches the web for it'}else{'the button opens the maker''s site for it'}),$(if($note244=Get-YumBiosAddressNote -SupportUrl ([string]$Firmware.SupportUrl)){' '+$note244}else{''})) -Action ('open:'+$Firmware.SupportUrl) -ActionText $(if($search){'Search the web for it ›'}else{('Open {0} support ›' -f $(if($Firmware.Maker -match 'ASUS'){'ASUS'}elseif($Firmware.Maker){($Firmware.Maker -split '\s')[0]}else{'maker'}))}) -Data $Firmware
        # 5.27.3: what ASUS lists as newest for this model - "Latest", or "Update available" with ASUS's own updater.
        $lt=$null; if($Firmware.PSObject.Properties['Latest']){ $lt=$Firmware.Latest }
        if($null -ne $lt -and [string]$lt.Version){
            $r=$rows[-1]; $cmp=Compare-YumBiosVersion -Installed ([string]$Firmware.BiosVersion) -Latest ([string]$lt.Version)
            $ld=if($lt.Date){ $lt.Date.ToString('d MMM yyyy',[Globalization.CultureInfo]::InvariantCulture) }else{ 'date not given' }
            if($cmp -eq -1){
                $r.State='Warning'; $r.StateText='Update available'
                $r.Text=('{0}  •  ASUS has BIOS {1} ({2}, {3})' -f $r.Text,$lt.Version,$ld,$lt.Size)
                if([string]$lt.Kind -like 'BIOS file*'){
                    # 5.29.3 (Q-015): a desktop board. There is only a file for the BIOS's own update tool, nothing to run in Windows:
                    # the button opens the board's page, where ASUS explains the steps, instead of downloading that file.
                    $r.State='Info'
                    $r.Advice=('ASUS lists BIOS {0} ({1}) for this {2}; this PC has {3}. This board is updated from inside its BIOS (ASUS calls it EZ Flash), not from Windows. {4}. If the PC runs fine you can leave it: only update if ASUS lists a fix you need, and never turn the PC off while it updates.' -f $lt.Version,$ld,$Firmware.Model,$Firmware.BiosVersion,$(if($search){'The button searches the web for this board''s page'}else{'The button opens this board''s page, with the file and ASUS''s steps'}))
                } else {
                    $r.Action=('open:'+[string]$lt.Url); $r.ActionText=('Download BIOS {0} from ASUS ›' -f $lt.Version)
                    $r.Advice=('ASUS lists BIOS {0} ({1}) for this {2}; this PC has {3}. The button downloads ASUS''s own {4} straight from ASUS''s server (dlcdnets.asus.com). Before running it: plug in the charger, close your work, and do not turn the PC off while it updates - it restarts by itself. Only update if you want the fixes ASUS lists on the model''s BIOS page ({5}).' -f $lt.Version,$ld,$Firmware.Model,$Firmware.BiosVersion,$lt.Kind,$Firmware.SupportUrl)
                }
            } elseif($null -ne $cmp){
                $r.State='Good'; $r.StateText='Latest'
                $r.Text=('{0}  •  newest on ASUS''s site: {1} ({2})' -f $r.Text,$lt.Version,$ld)
            }
        }
    }
    foreach($g in @($Gpus)){
        $age=if($g.Date){ ((Get-Date)-$g.Date).TotalDays }else{ -1 }
        $st=if($age -gt 365){'Info'}else{'Good'}
        # 5.28.9 (TODO 66): the button asks Windows Update for a newer driver made for this card (Find-YumDeviceDriverUpdate);
        # it used to open the chip maker's download page.
        $rows+=New-YumUpdateRow -Area 'Driver' -Name ('Graphics: {0}' -f $g.Name) -State $st -StateText $(if($st -eq 'Good'){'Recent'}else{'Older driver'}) -Text ('driver {0}{1}' -f $g.Version,$(if($g.Date){'  •  {0}' -f $g.Date.ToString('d MMM yyyy',[Globalization.CultureInfo]::InvariantCulture)}else{''})) -Advice 'YUMRAM can ask Windows Update for a newer driver made for this graphics card - press the button. New games sometimes need a newer driver; if everything runs fine there is no rush.' -Action 'wusearch' -ActionText 'Look for a driver in Windows Update' -Data $g
    }
    $win=@($Offers.Items | Where-Object { $_.Kind -eq 'Windows' })
    if($win.Count){
        $sec=@($win | Where-Object { $_.Severity -or $_.Categories -match 'Security' }).Count
        $rows+=New-YumUpdateRow -Area 'Windows' -Name ('{0} Windows update{1} waiting' -f $win.Count,$(if($win.Count -eq 1){''}else{'s'})) -State $(if($sec){'Warning'}else{'Info'}) -StateText $(if($sec){'Security fix'}else{'Waiting'}) -Text (($win | Select-Object -First 3 | ForEach-Object { $_.Title }) -join '  •  ') -Advice 'Windows'' own fixes - the security ones close holes attackers use. Windows Update installs them; YUMRAM does not change how Windows updates itself.' -Action 'open:ms-settings:windowsupdate' -ActionText 'Open Windows Update ›' -Data $win
    }
    return $rows
}
