#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-012, Q-013): the browser extension check. Which extensions the browser really has, what profile they are in,
# and why a listed one is listed. Made-up profiles only: every browser folder is passed in, this PC's browsers are not read.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
Add-Type -AssemblyName PresentationFramework; . (Join-Path $repoRoot 'UI\SecurityPage.ps1')
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$utf8=New-Object Text.UTF8Encoding $false
$tmp=Join-Path $env:TEMP ('yum-extcheck-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp | Out-Null
$keepAppData=$env:APPDATA; $env:APPDATA=Join-Path $tmp 'no-firefox'   # this PC's Firefox is not read either
$keepConfig=$script:Yum.ConfigDirectory
function New-Ext([string]$ProfileDir,[string]$Id,[string]$Ver,[string]$Name,[switch]$Side){
    $d=Join-Path $ProfileDir ('Extensions\{0}\{1}' -f $Id,$Ver); New-Item -ItemType Directory -Path $d -Force | Out-Null
    $u=$(if($Side){''}else{',"update_url":"https://clients2.google.com/service/update2/crx"'})
    [IO.File]::WriteAllText((Join-Path $d 'manifest.json'),('{"manifest_version":3,"name":"'+$Name+'","version":"'+($Ver -replace '_0$','')+'"'+$u+'}'),$utf8)
}
function Set-Prefs([string]$ProfileDir,[string]$File,[string]$Settings){ New-Item -ItemType Directory -Path $ProfileDir -Force | Out-Null; [IO.File]::WriteAllText((Join-Path $ProfileDir $File),('{"Name":1,"name":2,"extensions":{"settings":{'+$Settings+'}}}'),$utf8) }
function Find-Row($Rows,[string]$Like){ return @($Rows | Where-Object { $_.Name -like $Like }) }
$on='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'; $side='bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'; $gone='cccccccccccccccccccccccccccccccc'; $upd='dddddddddddddddddddddddddddddddd'
$off='eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee'; $off2='ffffffffffffffffffffffffffffffff'; $removed='gggggggggggggggggggggggggggggggg'; $note='hhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhh'
$none=New-Object 'System.Collections.Generic.HashSet[string]'
$secret='Zyxqv Privatename'
try{
    foreach($b in 'Chrome','Edge','Brave','Vivaldi'){
        # --- what the browser really has
        $ud=Join-Path $tmp ($b+'\User Data'); $def=Join-Path $ud 'Default'; $p1=Join-Path $ud 'Profile 1'
        New-Ext $def $on '1.0_0' 'Store helper'; New-Ext $def $gone '3.0_0' 'Removed long ago'; New-Ext $def $off '1.0_0' 'Sleeping one'; New-Ext $def $off2 '1.0_0' 'Sleeping two'
        New-Ext $def $removed '1.0_0' 'Taken out'; New-Ext $def $note '1.0_0' 'Only a note'
        New-Ext $p1 $side '2.0_0' 'Side tool' -Side; New-Ext $p1 $upd '9.0_0' 'Updating'; New-Ext $p1 $upd '10.0_0' 'Updating'
        [IO.File]::WriteAllText((Join-Path $ud 'Local State'),('{"profile":{"info_cache":{"Default":{"name":""},"Profile 1":{"name":"'+$secret+'"}}}}'),$utf8)
        # The same name in upper and lower case ("Name", "name") is normal in these files.
        Set-Prefs $def 'Secure Preferences' ('"{0}":{{"state":1,"path":"x"}},"{1}":{{"state":0}},"{2}":{{"path":"x","location":1,"disable_reasons":[1]}},"{3}":{{"state":2}},"{4}":{{"ack_prompt_count":1}}' -f $on,$off,$off2,$removed,$note)
        Set-Prefs $def 'Preferences' ''
        Set-Prefs $p1 'Preferences' ('"{0}":{{"state":1}},"{1}":{{"state":1,"disable_reasons":[]}}' -f $side,$upd)
        $x=@(Get-YumBrowserExtensions -Roots @{$b=$ud}); $by=@{}; foreach($e in $x){ $by[$e.Id]=$e }
        Assert-That ($x.Count -eq 8) ('{0}: every folder is looked at once ({1}).' -f $b,$x.Count)
        Assert-That ($by[$on].State -eq 'On' -and $by[$side].State -eq 'On' -and $by[$upd].State -eq 'On') ('{0}: installed ones.' -f $b)
        Assert-That ($by[$off].State -eq 'Off' -and $by[$off2].State -eq 'Off') ('{0}: turned off, in the older and the newer way browsers write it.' -f $b)
        Assert-That ($by[$gone].State -eq 'Left' -and $by[$removed].State -eq 'Left' -and $by[$note].State -eq 'Left') ('{0}: folders of extensions the browser does not have.' -f $b)
        Assert-That ($by[$upd].Version -eq '10.0' -and (Split-Path $by[$upd].Path -Leaf) -eq '10.0_0') ('{0}: 10.0 is newer than 9.0 ({1}).' -f $b,$by[$upd].Version)
        $rows=@(ConvertTo-YumExtensionRows -Extensions $x -BadIds $none)
        $sum=(Find-Row $rows "$b extensions")[0]
        Assert-That ($sum.Text -like '5 installed:*' -and $sum.Text -match 'Sleeping one \(turned off\)' -and $sum.Text -notmatch 'Removed long ago|Taken out|Only a note') ('{0}: left-over folders are not counted ({1}).' -f $b,$sum.Text)
        $r=(Find-Row $rows "${b}: Side tool")[0]
        Assert-That ($r.State -eq 'Warning' -and $r.Text -like ('*profile {0} (folder Profile 1)' -f $secret) -and $r.Advice -match $side) ('{0}: the profile as the browser shows it, plus its folder ({1}).' -f $b,$r.Text)
        $r=(Find-Row $rows "${b}: Removed long ago")[0]
        Assert-That ($r.State -eq 'Info' -and $r.Text -eq ('Left-over folder, not installed in {0}  •  folder Default' -f $b) -and $r.Action -eq 'openloc' -and $r.ActionText -eq 'Show folder' -and $r.Data.Folder -eq (Join-Path $def "Extensions\$gone")) ('{0}: a left-over folder is only information; without a name only the folder is shown ({1}).' -f $b,$r.Text)
        # The folder button still works after the browser updated the extension.
        $r=(Find-Row $rows "${b}: Side tool")[0]; Rename-Item -LiteralPath (Join-Path $p1 "Extensions\$side\2.0_0") -NewName '2.1_0'
        Assert-That ([IO.Directory]::Exists($r.Data.Folder) -and $r.Data.Gone -match ('^{0} removed or updated it' -f $b) -and $null -eq $r.Data.PSObject.Properties['Path']) ('{0}: the folder in the button survives an update.' -f $b)
    }

    # --- Opera keeps its extensions in its main folder: no profile name.
    $op=Join-Path $tmp 'Opera Stable'; New-Ext $op $on '1.0_0' 'Opera one'; Set-Prefs $op 'Preferences' ('"{0}":{{"state":1}}' -f $on)
    $x=@(Get-YumBrowserExtensions -Roots @{Opera=$op}); Assert-That ($x.Count -eq 1 -and $x[0].State -eq 'On' -and (Get-YumExtensionPlace $x[0]) -eq 'folder Opera Stable') 'Opera: installed, and only the folder is named.'

    # --- the small readers on their own
    $u=Join-Path $tmp 'direct'; New-Item -ItemType Directory -Path $u | Out-Null; $f=Join-Path $u 'x.json'
    [IO.File]::WriteAllText($f,'{"Key":"upper","key":"lower","list":[1],"nothing":null}',$utf8); $d=Read-YumBrowserFile $f
    Assert-That ((Get-YumDictValue $d 'Key') -ceq 'upper' -and (Get-YumDictValue $d 'key') -ceq 'lower') 'Names in upper and lower case are kept apart.'
    Assert-That (@(Get-YumDictValue $d 'list').Count -eq 1 -and $null -eq (Get-YumDictValue $d 'nothing') -and $null -eq (Get-YumDictValue $d 'missing') -and $null -eq (Get-YumDictValue $null 'Key') -and $null -eq (Get-YumDictValue 'text' 'Key')) 'A list with one entry is read; what is not there is empty, no error.'
    $w=New-Object IO.FileStream($f,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::ReadWrite)
    try{ Assert-That ($null -ne (Read-YumBrowserFile $f)) 'A file the browser has open for writing is read.' }finally{ $w.Dispose() }
    [IO.File]::WriteAllText($f,'[1,2]',$utf8); Assert-That ($null -eq (Read-YumBrowserFile $f) -and $null -eq (Read-YumBrowserFile (Join-Path $u 'no.json'))) 'Another kind of file or no file: empty, no error.'
    Assert-That ((Get-YumProfileNames -Root $u).Count -eq 0) 'No Local State: no profile names.'
    [IO.File]::WriteAllText((Join-Path $u 'Local State'),'{"profile":{"info_cache":{"Default":{"name":"One"},"Profile 2":{}}}}',$utf8); $n=Get-YumProfileNames -Root $u
    Assert-That ($n.Count -eq 1 -and $n['Default'] -eq 'One') 'Profile names; one without a name is left out.'
    $s=Get-YumExtensionStates -ProfileDir $u; Assert-That (-not $s.Known -and $s.Map.Count -eq 0) 'No list: not known, instead of "nothing installed".'
    Set-Prefs $u 'Preferences' ('"{0}":{{"state":1}}' -f $on); $s=Get-YumExtensionStates -ProfileDir $u; Assert-That ($s.Known -and $s.Map[$on] -eq 'On') 'One readable list is enough.'
    [IO.File]::WriteAllText((Join-Path $u 'Secure Preferences'),'{"protection":{}}',$utf8); $s=Get-YumExtensionStates -ProfileDir $u; Assert-That (-not $s.Known -and $s.Map[$on] -eq 'On') 'QA: "Secure Preferences" without a list: not known, whatever the other file says.'
    Set-Prefs $u 'Preferences' ('"{0}":{{"ack_prompt_count":1}}' -f $on); $s=Get-YumExtensionStates -ProfileDir $u; Assert-That (-not $s.Known -and $s.Map.Count -eq 0) 'QA: and a note about an extension in the other file: not known.'
    Set-Prefs $u 'Secure Preferences' ''; $s=Get-YumExtensionStates -ProfileDir $u; Assert-That (-not $s.Known) 'QA: an empty list is no proof.'
    Set-Prefs $u 'Secure Preferences' ('"{0}":{{"state":2}}' -f $gone); $s=Get-YumExtensionStates -ProfileDir $u; Assert-That (-not $s.Known) 'Only removed ones: no proof either.'
    Set-Prefs $u 'Secure Preferences' ('"{0}":{{"state":1}}' -f $side); $s=Get-YumExtensionStates -ProfileDir $u; Assert-That ($s.Known -and $s.Map[$side] -eq 'On' -and -not $s.Map.ContainsKey($on)) 'Read, with an installed one: known.'
    Set-Prefs $u 'Preferences' ('"{0}":{{"state":1}}' -f $on)
    [IO.File]::WriteAllText((Join-Path $u 'Secure Preferences'),'{',$utf8); $s=Get-YumExtensionStates -ProfileDir $u; Assert-That (-not $s.Known -and $s.Map[$on] -eq 'On') 'One of the two is damaged: not known, but what was read counts.'
    $v=@('9.0_0','10.0_0','10.0.1_0','2.5_1' | Sort-Object { Get-YumVersionFolderKey $_ }); Assert-That (($v -join ' ') -eq '2.5_1 9.0_0 10.0_0 10.0.1_0') ('Version folders in the right order ({0}).' -f ($v -join ' '))
    $x=Get-YumExtensionFolderData ([pscustomobject]@{Browser='Edge';Path='C:\x\a\1'}); Assert-That ($x.Folder -eq 'C:\x\a\1' -and $x.Gone -like 'Edge removed or updated it*') 'Without its own folder the version folder is used.'

    # --- the browser's own list can't be read: say so, and never play a listed one down.
    $bad=New-Object 'System.Collections.Generic.HashSet[string]'; [void]$bad.Add($gone); $why=@{$gone='malware'}
    $ud=Join-Path $tmp 'Blind\User Data'; $def=Join-Path $ud 'Default'; New-Ext $def $on '1.0_0' 'Store helper'; New-Ext $def $gone '1.0_0' 'Listed one'
    $blind={ param([string]$What)
        $x=@(Get-YumBrowserExtensions -Roots @{Chrome=$ud}); $rows=@(ConvertTo-YumExtensionRows -Extensions $x -BadIds $bad -Reasons $why)
        Assert-That (@(Find-Row $rows 'Chrome: could not check which extensions are installed').Count -eq 1) ('{0}: YUMRAM says that it could not check.' -f $What)
        $r=(Find-Row $rows 'Chrome: Listed one')[0]; Assert-That ($r.State -eq 'Bad' -and $r.Text -notmatch 'Left-over|still on disk' -and $r.Text -match 'could not check') ('{0}: a listed one stays red ({1}).' -f $What,$r.Text)
        Assert-That ((Get-YumBrowsersSay -Rows $rows -ToLookAt 1) -eq '1 to look at' -and (Get-YumBrowsersSay -Rows @($rows | Where-Object { $_.State -ne 'Bad' }) -ToLookAt 0) -eq 'Could not check') ('{0}: the card never says "fine".' -f $What)
        $s=(Find-Row $rows 'Chrome extensions')[0]; Assert-That ($s.State -eq 'Info' -and $s.Text -like '2 found:*') ('{0}: "found", not "installed" ({1}).' -f $What,$s.Text)
    }
    & $blind 'Missing files'
    [IO.File]::WriteAllText((Join-Path $def 'Preferences'),'{"extensions":{"settings":{"',$utf8); & $blind 'A damaged file'
    [IO.File]::WriteAllText((Join-Path $def 'Preferences'),'{"browser":{}}',$utf8); & $blind 'A file without the list'
    Set-Prefs $def 'Preferences' ''; & $blind 'An empty list'
    [IO.File]::WriteAllText((Join-Path $def 'Secure Preferences'),'{"protection":{}}',$utf8); Set-Prefs $def 'Preferences' ('"{0}":{{"ack_prompt_count":1}}' -f $on); & $blind 'QA: no list in the one, only a note in the other'
    Remove-Item -LiteralPath (Join-Path $def 'Secure Preferences'); Set-Prefs $def 'Preferences' ('"{0}":{{"state":1}}' -f $on)
    $lock=New-Object IO.FileStream((Join-Path $def 'Preferences'),[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
    try{ & $blind 'A locked file' }finally{ $lock.Dispose() }

    # --- a listed one that is only left over: still a warning, never "installed".
    $x=@(Get-YumBrowserExtensions -Roots @{Chrome=$ud}); $rows=@(ConvertTo-YumExtensionRows -Extensions $x -BadIds $bad -Reasons $why); $r=(Find-Row $rows 'Chrome: Listed one')[0]
    Assert-That ((Get-YumBrowsersSay -Rows @() -ToLookAt 0) -eq 'No extensions found' -and (Get-YumBrowsersSay -Rows @($rows | Where-Object { $_.State -eq 'Good' -or $_.State -eq 'Info' }) -ToLookAt 0) -eq 'Extensions look fine') 'The card, with every list read.'
    Assert-That ($r.State -eq 'Warning' -and $r.Text -like 'Files of a known harmful extension are still on disk; it is not installed in Chrome*' -and $r.ActionText -eq 'Show folder' -and $r.Advice -match $gone) ('Left-over files of a harmful one: {0}' -f $r.Text)

    # --- why it is listed: the right words, nothing more than the list says.
    $codes=@{}; foreach($m in [regex]::Matches([IO.File]::ReadAllText((Join-Path $repoRoot 'Tools\Build-ExtensionReasons.ps1')),"'([^']+)'='([a-z-]+)'")){ $codes[$m.Groups[2].Value]=$m.Groups[1].Value }
    Assert-That ($codes.Count -eq 11 -and @($codes.Keys | Where-Object { -not $script:YumExtReasons.ContainsKey($_) }).Count -eq 0 -and $script:YumExtReasons.Count -eq 12) 'Every reason the daily file can hold has words in YUMRAM, and the other way round.'
    foreach($k in $script:YumExtReasons.Keys){
        foreach($st in 'On','Off','Unknown','Left'){
            $e=[pscustomobject]@{Browser='Chrome';Profile='Default';ProfileName='';Id=$gone;Name='Some name';Version='1';FromStore=$true;Path='C:\x\a\1';Folder='C:\x\a';State=$st}
            $r=New-YumListedExtensionRow -Extension $e -Reason $k; $all=$r.Text+' '+$r.Advice; $what=('{0}/{1}' -f $(if($k){$k}else{'no reason'}),$st)
            Assert-That ($r.State -in 'Bad','Warning') ('{0}: never Good or Info.' -f $what)
            $harm=($k -in 'malware','spyware')
            Assert-That (($all -match 'password') -eq $harm) ('{0}: passwords only where the reason is about them ({1}).' -f $what,$all)
            if($st -ne 'Left'){ Assert-That (($r.State -eq 'Bad') -eq $harm -and ($r.Text -match 'malicious') -eq $harm -and $r.Action -eq 'openext' -and $r.Text -notmatch '\b[a-p]{32}\b') ('{0}: only malware and spyware are red ({1}).' -f $what,$r.Text) }
            if(-not $harm){ Assert-That ($all -notmatch '(?i)malicious|steal|virus|known harmful') ('{0}: no claim the list does not make ({1}).' -f $what,$all) }
            Assert-That ($all -notmatch '(?i)harmful\.? *$|make it harmful|say it is harmful|trust it') ('{0}: YUMRAM doesn''t calm anyone on its own account ({1}).' -f $what,$all)
            if($st -ne 'Left'){ Assert-That (($r.Advice -match 'can contain mistakes\. If you use it, whether to keep it is your decision\.') -eq (-not $harm -and $k -ne 'vulnerable')) ('{0}: the fair sentence, never for malware, spyware or an open security hole ({1}).' -f $what,$r.Advice) }
            Assert-That (($r.Text -match 'turned off') -eq ($st -eq 'Off')) ('{0}: turned off is said, and only then.' -f $what)
        }
    }
    $r=New-YumListedExtensionRow -Extension $e -Reason 'something-new'; Assert-That ($r.State -eq 'Warning') 'A reason YUMRAM does not know yet is a warning, not an error.'
    $e.State='On'; $rows=@(ConvertTo-YumExtensionRows -Extensions @($e) -BadIds $bad -Reasons @{$gone='adware'}); $s=(Find-Row $rows 'Chrome extensions')[0]
    Assert-That ($s.State -eq 'Info' -and $s.Advice -notmatch 'All come from the official store') 'With a listed one the summary is not "Good".'

    # --- the file with the reasons: the daily one first, then the shipped one; other lines are refused.
    $new=Join-Path $tmp 'new.txt'; $old=Join-Path $tmp 'old.txt'; [IO.File]::WriteAllText($new,"# x`n$gone adware`n$off made-up`n",$utf8); [IO.File]::WriteAllText($old,"# x`r`n$gone malware`r`n$on policy`r`n$off unknown`r`n",$utf8)
    Assert-That ((Get-YumExtensionReason -Id $gone -Paths $new,$old) -eq 'adware' -and (Get-YumExtensionReason -Id $on -Paths $new,$old) -eq 'policy' -and (Get-YumExtensionReason -Id $off -Paths $new,$old) -eq 'unknown') 'The daily reason wins; the shipped one fills in.'
    Assert-That ((Get-YumExtensionReason -Id $side -Paths $new,$old) -eq '' -and (Get-YumExtensionReason -Id '.*' -Paths $new) -eq '' -and (Get-YumExtensionReason -Id $on -Paths (Join-Path $tmp 'nothing.txt')) -eq '') 'No reason: empty, no error.'
    Assert-That ((Test-YumExtensionReasonText -Text "# c`n$gone adware`n") -eq 1 -and (Test-YumExtensionReasonText -Text "$gone adware`n<script>") -eq 0 -and (Test-YumExtensionReasonText -Text $gone) -eq 0) 'A file with other lines is refused.'
    $ship=Join-Path $repoRoot 'Core\Rules\extension-reasons.txt'
    Assert-That ((Test-YumExtensionReasonText -Text ([IO.File]::ReadAllText($ship))) -ge 5000 -and [IO.File]::ReadAllText($ship) -match 'CC BY 4\.0') 'The shipped reasons load, with their credit.'
    $left=@([IO.File]::ReadAllLines((Join-Path $repoRoot 'Tools\extension-exceptions.txt')) | Where-Object { $_ -cmatch '^[a-p]{32}$' }); $listed=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Rules\malicious-extensions.txt'))
    Assert-That ($left.Count -eq 1 -and @($left | Where-Object { (Get-YumExtensionReason -Id $_ -Paths $ship) -ne '' -or $listed.Contains($_) }).Count -eq 0) 'What YUMRAM leaves out (extension-exceptions.txt) is in neither shipped file.'
    $k=@{}; foreach($l in [IO.File]::ReadLines($ship)){ if($l -match '^[a-p]{32} (.+)$'){ $k[$Matches[1]]=1 } }; Assert-That (@($k.Keys | Where-Object { -not $script:YumExtReasons.ContainsKey($_) }).Count -eq 0) 'Every shipped reason has words.'

    # --- the download: its own file, only with a matching checksum; the ID list stays pure IDs for older versions.
    $script:Yum.ConfigDirectory=Join-Path $tmp 'config'; New-Item -ItemType Directory -Path (Join-Path $tmp 'config\threat-db') -Force | Out-Null
    $abc='abcdefghijklmnop'; $src=Join-Path $tmp 'src.txt'; [IO.File]::WriteAllText($src,(((0..149 | ForEach-Object { ($abc[$_ % 16]).ToString()+($abc[[int][math]::Floor($_/16)]).ToString()+('a'*30)+' adware' }) -join "`n")+"`n"),$utf8)
    $sha=(Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash.ToLowerInvariant()
    $rel=[pscustomobject]@{assets=@([pscustomobject]@{name='yumram-extension-reasons.txt';size=(Get-Item -LiteralPath $src).Length;digest=('sha256:'+$sha);browser_download_url=([Uri]$src).AbsoluteUri})}
    Assert-That (-not (Update-YumBadExtensionList -Release $rel)) 'The reasons are never taken for the ID list.'
    Assert-That ((Update-YumExtensionReasons -Release $rel) -and -not (Update-YumExtensionReasons -Release $rel)) 'Downloaded once, not again while it is the same.'
    Assert-That ((Get-YumExtensionReason -Id ('ba'+('a'*30))) -eq 'adware') 'The downloaded reasons are used.'
    $rel.assets[0].digest='sha256:'+('0'*64); $threw=$false; try{ [void](Update-YumExtensionReasons -Release $rel) }catch{ $threw=$true }; Assert-That $threw 'A file that does not match its checksum is refused.'

    # --- the check before publishing (QA's H1), and the script that writes the reasons.
    $check=Join-Path $repoRoot 'Tools\Test-ExtensionLists.ps1'; $ids=Join-Path $repoRoot 'Core\Rules\malicious-extensions.txt'
    $o=@(& $check -Ids $ids -Reasons $ship -OldReader (Join-Path $repoRoot 'Core\ClamAv.ps1')); Assert-That (@($o | Where-Object { $_ -like 'The older version reads*' }).Count -eq 1) 'The check passes on the shipped lists.'
    $mixed=Join-Path $tmp 'mixed.txt'; [IO.File]::WriteAllText($mixed,([IO.File]::ReadAllText($ids)+"$gone adware`n"),$utf8)
    $threw=$false; try{ [void]@(& $check -Ids $mixed) }catch{ $threw=$true }; Assert-That $threw 'An ID list with a reason in it is never published.'
    $csv=Join-Path $tmp 'd.csv'; $body=New-Object Text.StringBuilder; [void]$body.Append("extension_id,name,reason,source`n")
    0..599 | ForEach-Object { [void]$body.Append(($abc[$_ % 16]).ToString()+($abc[[int][math]::Floor($_/16) % 16]).ToString()+($abc[[int][math]::Floor($_/256)]).ToString()+('a'*29)+',"A ""quoted"", name",'+$(if($_ -eq 5){'Brand New Reason'}else{'Policy Violation'})+",x`n") }; [void]$body.Append($left[0]+",Left out,Adware,x`n")
    [IO.File]::WriteAllText($csv,$body.ToString(),$utf8); $made=Join-Path $tmp 'made.txt'
    $o=@(& (Join-Path $repoRoot 'Tools\Build-ExtensionReasons.ps1') -Csv $csv -Out $made -Stamp '20261222')
    Assert-That ((Test-YumExtensionReasonText -Text ([IO.File]::ReadAllText($made))) -eq 599 -and -not [IO.File]::ReadAllText($made).Contains($left[0]) -and @($o | Where-Object { $_ -like 'unknown-reason: "Brand New Reason"*' }).Count -eq 1) 'The reasons file is written from the list; a new reason is reported, not guessed.'

    # --- profile names stay on the page: not in YUMRAM's log, and nothing here writes them down.
    $log=Join-Path $keepConfig 'YUMRAM.log'
    if([IO.File]::Exists($log)){ $fs=New-Object IO.FileStream($log,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete)); try{ $t=(New-Object IO.StreamReader($fs)).ReadToEnd() }finally{ $fs.Dispose() }; Assert-That (-not $t.Contains($secret)) 'A profile name got into the log.' }
    $sec=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Security.ps1')); $part=$sec.Substring($sec.IndexOf('function Get-YumDictValue'),$sec.IndexOf('# ClamAV lives in')-$sec.IndexOf('function Get-YumDictValue'))
    Assert-That ($part -notmatch 'Write-YumLog') 'The extension check writes nothing to the log.'
    $users=@(Get-ChildItem -LiteralPath (Join-Path $repoRoot 'Core'),(Join-Path $repoRoot 'UI'),(Join-Path $repoRoot 'App') -Recurse -File | Where-Object { $_.Extension -eq '.ps1' -and [IO.File]::ReadAllText($_.FullName).Contains('ProfileName') } | ForEach-Object { $_.Name })
    Assert-That (($users -join ',') -eq 'Security.ps1') ('Only the extension check knows profile names ({0}).' -f ($users -join ','))
}finally{ $env:APPDATA=$keepAppData; $script:Yum.ConfigDirectory=$keepConfig; Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'ExtensionCheckTest passed: installed, turned off and left over are told apart, and a listed extension says what the list says.'
