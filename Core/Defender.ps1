#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.27.5: Defender boost - switches on the Microsoft Defender protections Windows ships turned off, and puts back
# exactly what you had with one Undo.
#
# Research (Microsoft Learn, "Attack surface reduction rules reference", December 2026):
#   - ASR rules work on every Windows edition that has Defender Antivirus, Windows 11 Home included, set locally with
#     PowerShell (Add-MpPreference). They only work while Defender is the active antivirus (a third-party antivirus
#     puts Defender in passive mode), so the boost is offered only then.
#   - Microsoft's three "standard protection" rules (vulnerable signed drivers, LSASS credential theft, WMI
#     persistence) plus two with almost no false alarms on a home PC (programs from email, scripts launching
#     downloads). Rules that often block games, mods and old tools (Office macros, unknown-prevalence programs,
#     obfuscated scripts) are left out on purpose.
#   - PUA protection blocks adware/bundleware; network protection blocks known malicious sites for every app (needs
#     cloud protection, which is on by default).
#   - Tamper Protection or a policy can keep a setting as it is; YUMRAM reads the settings back and says so.
#   - Controlled folder access stays your call on its own line (it can block games saving to Documents).

$script:YumDefenderBoostRules=@(
    @{Key='asr-drivers';Guid='56a863a9-875e-4185-98a7-b882c64b5ce5';Name='Block vulnerable signed drivers';Plain='stops malware loading old, vulnerable drivers to switch your antivirus off'}
    @{Key='asr-lsass';Guid='9e6c4e1f-7d60-472f-ba1a-a39ef669e4b2';Name='Block password theft from Windows (LSASS)';Plain='stops programs reading your Windows sign-in secrets from memory'}
    @{Key='asr-wmi';Guid='e6db77e5-3df2-4cf1-b95a-636979351e5b';Name='Block hidden WMI triggers';Plain='stops the hidden triggers malware uses to come back after a restart'}
    @{Key='asr-email';Guid='be9ba2d9-53ea-4cdc-84e5-9b1eeee46550';Name='Block programs straight from email';Plain='programs and scripts in emails cannot run straight from the mail'}
    @{Key='asr-script';Guid='d3e037e1-3eb8-44c8-a917-57927947596d';Name='Block scripts that start downloads';Plain='stops JavaScript/VBScript files downloading and starting programs'}
)
$script:YumMpActionNames=@{0='Disabled';1='Enabled';2='AuditMode';6='Warn'}

function Get-YumDefenderPreference { try{ return (Get-MpPreference -ErrorAction Stop) }catch{ return $null } }

function Get-YumAsrAction {
    # The rule's action on this PC (0 off, 1 block, 2 audit, 6 warn) or -1 when it was never set.
    param($Pref,[string]$Guid)
    if($null -eq $Pref){ return -1 }
    $ids=@(); $acts=@()
    try{ $ids=@($Pref.AttackSurfaceReductionRules_Ids | Where-Object { $null -ne $_ }) }catch{}
    try{ $acts=@($Pref.AttackSurfaceReductionRules_Actions | Where-Object { $null -ne $_ }) }catch{}
    for($i=0;$i -lt $ids.Count;$i++){ if([string]$ids[$i] -eq $Guid -and $i -lt $acts.Count){ return [int]$acts[$i] } }
    return -1
}

function Get-YumDefenderBoostStatus {
    # Which boost protections are on. Reads only (works without administrator).
    param($Pref=$(Get-YumDefenderPreference),$LsaProtected=$null)
    if($null -eq $Pref){ return $null }
    $items=New-Object System.Collections.Generic.List[object]
    $pua=0; try{ $pua=[int]$Pref.PUAProtection }catch{}
    [void]$items.Add([pscustomobject]@{Key='pua';Name='Block adware and bundleware (PUA)';Plain='blocks the junk installers sneak in';Current=$pua;On=($pua -eq 1)})
    $np=0; try{ $np=[int]$Pref.EnableNetworkProtection }catch{}
    [void]$items.Add([pscustomobject]@{Key='netprot';Name='Block dangerous websites in every app';Plain='known scam and malware sites are blocked in every program, not just Edge';Current=$np;On=($np -eq 1)})
    # LSA protection (RunAsPPL, on by default on new Windows 11 installs) already keeps other programs out of LSASS;
    # Microsoft calls the LSASS rule redundant then, and it is the noisiest rule - so it is counted as covered.
    $lsa=$LsaProtected; if($null -eq $lsa){ $lsa=$false; try{ $lsa=([int](Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -ErrorAction Stop).RunAsPPL -in 1,2) }catch{} }
    foreach($r in $script:YumDefenderBoostRules){
        $a=Get-YumAsrAction -Pref $Pref -Guid $r.Guid
        if($r.Key -eq 'asr-lsass' -and $a -ne 1 -and $lsa){ [void]$items.Add([pscustomobject]@{Key=$r.Key;Name=$r.Name;Plain=($r.Plain+' (already covered: Windows LSA protection is on)');Current=$a;On=$true;Guid=$r.Guid;Covered=$true}); continue }
        [void]$items.Add([pscustomobject]@{Key=$r.Key;Name=$r.Name;Plain=$r.Plain;Current=$a;On=($a -eq 1);Guid=$r.Guid;Covered=$false})
    }
    $on=@($items | Where-Object On).Count
    return [pscustomobject]@{Items=$items.ToArray();On=$on;Total=$items.Count;All=($on -eq $items.Count)}
}

function Get-YumDefenderUndoPath { Join-Path $script:Yum.ConfigDirectory 'defender-boost-undo.json' }
function Get-YumDefenderUndo { try{ $p=Get-YumDefenderUndoPath; if([IO.File]::Exists($p)){ return (Get-Content -LiteralPath $p -Raw | ConvertFrom-Json) } }catch{}; return $null }
function Clear-YumDefenderUndo { try{ Remove-Item -LiteralPath (Get-YumDefenderUndoPath) -Force -ErrorAction SilentlyContinue }catch{} }
function Save-YumDefenderUndo {
    # Keeps what you had BEFORE YUMRAM's first change: a second boost adds only settings not recorded yet.
    param([object[]]$Entries)
    $old=@(); $u=Get-YumDefenderUndo; if($null -ne $u){ $old=@($u.Entries | Where-Object { $null -ne $_ }) }
    $keys=@($old | ForEach-Object { [string]$_.Key })
    $all=@($old)+@($Entries | Where-Object { $keys -notcontains [string]$_.Key })
    try{ ([pscustomobject]@{Saved=(Get-Date).ToString('o');Entries=@($all)} | ConvertTo-Json -Depth 4) | Set-Content -LiteralPath (Get-YumDefenderUndoPath) -Encoding UTF8 }catch{}
}

function Get-YumDefenderUndoLeft {
    # 5.28.8 (QA): which Undo entries did NOT go back - read back from Defender, never taken from the helper's word.
    # Tamper Protection or a policy can refuse the write; those entries stay recorded so Undo can be tried again.
    # Status $null (settings unreadable) = nothing confirmed, so every entry stays.
    param([object[]]$Entries,$Status)
    $all=@($Entries | Where-Object { $null -ne $_ })
    if($null -eq $Status -or $null -eq $Status.PSObject.Properties['Items']){ return $all }
    return @($all | Where-Object {
        $k=[string]$_.Key; $want=[int]$_.Value
        $it=@($Status.Items | Where-Object { [string]$_.Key -eq $k }) | Select-Object -First 1
        # A setting this YUMRAM no longer lists cannot be checked - keep it rather than claim it went back.
        ($null -eq $it) -or ([int]$it.Current -ne $want)
    })
}

function Get-YumDefenderUndoMessage {
    # 5.28.8 (CEO): the Undo result in plain words. A refusal says Windows blocked it, why, and what to do - never
    # "turn Tamper Protection off" (nothing may suggest switching Defender protection off).
    # -Status: the read-back; an entry this YUMRAM does not list was never sent (QA), so it is "could not check", not
    # "Windows blocked".
    param([int]$Back,[object[]]$Left=@(),[bool]$Readable=$true,$Tamper=$null,$Status=$null)
    $left=@($Left | Where-Object { $null -ne $_ })
    if(-not $left.Count){ return 'Defender is back to the settings you had before the boost.' }
    if(-not $Readable){ return 'Undo could not be confirmed: Microsoft Defender''s settings could not be read back. Nothing was forgotten - press Undo the boost again later.' }
    $known=@(); if($null -ne $Status -and $null -ne $Status.PSObject.Properties['Items']){ $known=@($Status.Items | ForEach-Object { [string]$_.Key }) }
    $odd=@($left | Where-Object { $null -ne $Status -and $known -notcontains [string]$_.Key })
    $blocked=@($left | Where-Object { $odd -notcontains $_ })
    $tail=if($odd.Count){' YUMRAM could not check {0}: this version no longer handles {1}, so {2} left as {3}.' -f (@($odd | ForEach-Object { [string]$_.Name }) -join ', '),$(if($odd.Count -eq 1){'it'}else{'them'}),$(if($odd.Count -eq 1){'it was'}else{'they were'}),$(if($odd.Count -eq 1){'it is'}else{'they are'})}else{''}
    if(-not $blocked.Count){ return ('{0}{1}' -f $(if($Back -gt 0){'Undo: {0} put back.' -f $Back}else{'Undo: nothing was changed.'}),$tail) }
    $names=(@($blocked | ForEach-Object { [string]$_.Name }) -join ', ')
    $one=($blocked.Count -eq 1); $them=$(if($one){'it as it is'}else{'them as they are'})
    $who=if($Tamper -eq $true){'Tamper Protection is on and keeps '+$them}elseif($Tamper -eq $false){'a policy on this PC (set by an administrator, school or work) keeps '+$them}else{'Tamper Protection or a policy on this PC keeps '+$them}
    $start=if($Back -gt 0){'Undo: {0} put back, but Windows blocked the change for {1} ({2})' -f $Back,$blocked.Count,$names}else{'Windows blocked the change ({0})' -f $names}
    # QA (Microsoft's Protection history page, ASR and network-protection references): only a PUA block has an Allow
    # in Windows Security; ASR rules and network protection in block mode have none - say only what is true.
    $how=''
    if(@($blocked | Where-Object { [string]$_.Key -eq 'pua' }).Count){ $how+=' If it blocks an app or file you need, open Windows Security > Protection history, select that block and choose Allow (or Restore, if it was quarantined).' }
    $asr=@($blocked | Where-Object { [string]$_.Key -like 'asr-*' })
    if($asr.Count){ $how+=(' Windows Security has no Allow button for blocks by {0}.' -f $(if($asr.Count -eq 1){'this rule'}else{'these rules'})) }
    if(@($blocked | Where-Object { [string]$_.Key -eq 'netprot' }).Count){ $how+=' Windows Security has no Allow button for a blocked website.' }
    return ('{0}: {1}. {4} on, which is safe.{2}{3}' -f $start,$who,$how,$tail,$(if($one){'It stays'}else{'They stay'}))
}

function ConvertTo-YumDefenderEntries {
    # 5.28.4 (#16): the changes as "key;value;guid" text for Core\Admin\SystemAdmin.ps1 (which checks them again). Only
    # known settings, known values and real GUIDs are passed on. Value -1 for a rule = remove it.
    param([object[]]$Entries)
    $out=New-Object System.Collections.Generic.List[string]
    foreach($e in @($Entries)){
        $k=[string]$e.Key; $v=[int]$e.Value; $g=$(if($e.PSObject.Properties['Guid']){[string]$e.Guid}else{''})
        if($v -ne -1 -and -not $script:YumMpActionNames.ContainsKey($v)){ continue }
        if($k -in 'pua','netprot'){ if($v -lt 0){ continue }; [void]$out.Add(('{0};{1};' -f $k,$v)); continue }
        if($k -notmatch '^asr-[a-z0-9]{1,24}$' -or $g -notmatch '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'){ continue }   # only real GUIDs reach the helper
        [void]$out.Add(('{0};{1};{2}' -f $k,$v,$g))
    }
    return $out.ToArray()
}

function New-YumDefenderBoostPlan {
    # What the boost changes on this PC (only what is not on yet) and how to undo each change.
    param($Status)
    $set=@(); $undo=@()
    foreach($i in @($Status.Items | Where-Object { -not $_.On })){
        $g=''; if($i.PSObject.Properties['Guid']){ $g=[string]$i.Guid }
        $set+=[pscustomobject]@{Key=$i.Key;Value=1;Guid=$g}
        $undo+=[pscustomobject]@{Key=$i.Key;Value=[int]$i.Current;Guid=$g;Name=$i.Name}
    }
    return [pscustomobject]@{Set=@($set);Undo=@($undo);Names=@($Status.Items | Where-Object { -not $_.On } | ForEach-Object Name)}
}



function Start-YumDefenderChange {
    # Runs the change as administrator (Windows asks). Returns @{Proc;ResultFile}. 5.28.4 (#16): through the fixed,
    # hash-checked Core\Admin\SystemAdmin.ps1 (Defender) - no script is written anywhere.
    param([object[]]$Entries=@())
    $list=@(ConvertTo-YumDefenderEntries -Entries $Entries)
    if(-not $list.Count){ throw 'Nothing to change.' }
    return (Start-YumSystemAdmin -Action Defender -Parameters @{Entries=($list -join ',')})
}

function New-YumDefenderBoostRow {
    # The Security > Protection line. Only called when Defender is the active antivirus.
    param($Status)
    if($null -eq $Status){ return $null }
    $undo=Get-YumDefenderUndo
    $list=(@($Status.Items | ForEach-Object { '{0} {1} - {2}' -f $(if($_.On){'✓'}else{'•'}),$_.Name,$_.Plain }) -join "`n")
    $adv=("Extra Microsoft Defender protections Windows ships switched off. YUMRAM turns on only the ones that almost never block normal programs or games, and Undo puts back exactly what you had.`n`n{0}" -f $list)
    if($Status.All){
        return (New-YumSecurityRow 'Protection' 'Defender boost' 'Good' ('On: all {0} extra protections are on.' -f $Status.Total) $adv $(if($undo){'defundo'}else{''}) $(if($undo){'Undo Defender boost'}else{''}) $Status)
    }
    return (New-YumSecurityRow 'Protection' 'Defender boost' $(if($Status.On -eq 0){'Warning'}else{'Info'}) ('{0} of {1} extra protections are on.' -f $Status.On,$Status.Total) $adv 'defboost' 'Boost Defender (administrator)' $Status)
}
