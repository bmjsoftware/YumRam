#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.27.9 (user: "upgrade our antivirus to professional grade that one would buy but there getting it for free"): the
# ransomware guard (Core\RansomGuard.cs) - hidden decoy files in Documents, Desktop and Pictures. A program that locks
# them is paused straight away and you choose: end it and quarantine it, or let it carry on. On by default; one switch on
# the Security page turns it off (the decoys are removed then, and when YUMRAM is uninstalled).

$script:YumRansomGuard=$null

function Get-YumRansomGuardFolders {
    $out=New-Object System.Collections.Generic.List[string]
    foreach($sf in 'MyDocuments','Desktop','MyPictures'){
        try{ $p=[Environment]::GetFolderPath($sf); if($p -and [IO.Directory]::Exists($p) -and -not $out.Contains($p)){ $out.Add($p) } }catch{}
    }
    return $out.ToArray()
}

function Initialize-YumRansomGuardType {
    if(-not ('YumScan.RansomGuard' -as [type])){
        Add-YumCompiledType -TypeName 'YumScan.RansomGuard' -Source ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'RansomGuard.cs')))
    }
}

function Test-YumRansomGuardOn { return ($script:Yum.Config['RansomGuard'] -ne $false) }

function Start-YumRansomGuard {
    # Returns $true when this copy of YUMRAM is guarding (another copy may already be - then it is that one's job).
    param([string[]]$Folders=@(Get-YumRansomGuardFolders),[string]$MutexName='Local\YUMRAM-RansomGuard')
    if($script:YumRansomGuard -and $script:YumRansomGuard.Running){ return $true }
    Initialize-YumRansomGuardType
    $g=New-Object YumScan.RansomGuard
    if(-not $g.Start([string[]]$Folders,$MutexName)){ $g.Dispose(); return $false }
    $script:YumRansomGuard=$g
    try{ Write-YumLog ('Ransomware guard on: {0} decoy files in {1}.' -f $g.Decoys.Count,($Folders -join '; ')) }catch{}
    return $true
}

function Stop-YumRansomGuard {
    param([switch]$RemoveDecoys)
    if($script:YumRansomGuard){ try{ $script:YumRansomGuard.Dispose() }catch{}; $script:YumRansomGuard=$null }
    if($RemoveDecoys){ try{ Initialize-YumRansomGuardType; [void][YumScan.RansomGuard]::RemoveDecoys([string[]]@(Get-YumRansomGuardFolders)) }catch{} }
}

function Get-YumRansomGuardStatus {
    $g=$script:YumRansomGuard
    return [pscustomobject]@{On=(Test-YumRansomGuardOn);Running=[bool]($g -and $g.Running);Decoys=$(if($g){$g.Decoys.Count}else{0});Alarms=$(if($g){$g.IncidentCount}else{0})}
}

function Invoke-YumRansomGuardWatch {
    # Window timer: keeps the guard running (it starts 20 s after YUMRAM, out of the way of startup) and answers alarms.
    if(-not (Test-YumRansomGuardOn)){ if($script:YumRansomGuard){ Stop-YumRansomGuard }; return }
    if(-not $script:YumRansomGuard){
        if($null -eq $script:Yum['RansomGuardStart']){ $script:Yum['RansomGuardStart']=Get-Date; return }
        if(((Get-Date)-[datetime]$script:Yum['RansomGuardStart']).TotalSeconds -lt 20){ return }
        if(((Get-Date)-[datetime]$script:Yum['RansomGuardStart']).TotalSeconds -lt 600 -and [bool]$script:Yum['RansomGuardTried']){ return }
        $script:Yum['RansomGuardTried']=$true; $script:Yum['RansomGuardStart']=Get-Date   # another copy guards: try again in 10 min
        try{ [void](Start-YumRansomGuard) }catch{ try{ Write-YumLogException -Context 'Ransomware guard did not start' -Exception $_.Exception }catch{} }
        return
    }
    if([bool]$script:Yum['RansomDialogOpen']){ return }   # the timer keeps ticking while the question is open
    $inc=$null
    if(-not $script:YumRansomGuard.Incidents.TryDequeue([ref]$inc)){ return }
    $script:Yum['RansomDialogOpen']=$true
    try{ Show-YumRansomIncident -Incident $inc }finally{ $script:Yum['RansomDialogOpen']=$false }
}

function Get-YumRansomIncidentText {
    param($Incident)
    $folder=Split-Path -Parent ([string]$Incident.File)
    if($Incident.Pid -and $Incident.Paused){
        return ("YUMRAM paused a program that is acting like ransomware.`n`n{0}`n{1}`n`nIt {2} in {3} - ransomware does this while it locks your files. It {4}.`n`nYes: end it and move it to quarantine (you can put it back later).`nNo: it is yours - let it carry on." -f $Incident.Name,$Incident.ExePath,$Incident.Reason,$folder,$Incident.How)
    }
    if($Incident.Pid){
        return ("A program is acting like ransomware and YUMRAM could not pause it.`n`n{0}`n{1}`n`nIt {2} in {3}.`n`nYes: end it and move it to quarantine.`nNo: leave it." -f $Incident.Name,$Incident.ExePath,$Incident.Reason,$folder)
    }
    return ("Something {0} in {1}, and no program was busy writing files when YUMRAM looked.`n`nIf you did not do this yourself, run a Full scan on the Security page and keep a backup of your files." -f $Incident.Reason,$folder)
}

function Invoke-YumRansomIncidentAction {
    # End = stop the program and quarantine its file (never a Windows file - those are only stopped). Otherwise resume it.
    param($Incident,[ValidateSet('End','Resume')][string]$Action)
    if(-not $Incident.Pid){ return [pscustomobject]@{Success=$true;Message=''} }
    if($Action -eq 'Resume'){
        $ok=$true; if($Incident.Paused){ $ok=[YumScan.RansomGuard]::Resume([int]$Incident.Pid) }
        try{ Write-YumLog ('Ransomware guard: you let {0} carry on.' -f $Incident.ExePath) }catch{}
        return [pscustomobject]@{Success=$ok;Message=$(if($ok){'{0} carries on.' -f $Incident.Name}else{'{0} could not be resumed - it may have closed.' -f $Incident.Name})}
    }
    try{ Stop-Process -Id ([int]$Incident.Pid) -Force -ErrorAction Stop }catch{}
    $path=[string]$Incident.ExePath; $win=([string]$env:windir).TrimEnd('\')+'\'
    $msg='{0} was ended.' -f $Incident.Name
    if($path -and -not $path.StartsWith($win,[StringComparison]::OrdinalIgnoreCase) -and [IO.File]::Exists($path)){
        Start-Sleep -Milliseconds 500
        $q=Move-YumToQuarantine -Path $path -Threat 'Ransomware behaviour (decoy files)'
        $msg=$(if($q.Success){'{0} was ended and moved to quarantine.' -f $Incident.Name}else{'{0} was ended. Quarantine: {1}' -f $Incident.Name,$q.Message})
    }
    try{ Write-YumLog ('Ransomware guard: {0}' -f $msg) }catch{}
    return [pscustomobject]@{Success=$true;Message=$msg}
}

function Show-YumRansomIncident {
    param($Incident)
    try{ Write-YumLog ('Ransomware guard alarm: {0} ({1}) {2} - {3}; paused: {4}.' -f $Incident.Name,$Incident.ExePath,$Incident.Reason,$Incident.File,$Incident.Paused) }catch{}
    try{ Show-YumTrayNotice -Title 'YUMRAM stopped possible ransomware' -Text ('{0} {1}.' -f $(if($Incident.Name){$Incident.Name}else{'Something'}),$Incident.Reason) }catch{}
    try{ Show-YumMainWindow }catch{}
    $text=Get-YumRansomIncidentText -Incident $Incident
    if(-not $Incident.Pid){ [void][System.Windows.MessageBox]::Show($text,'YUMRAM ransomware guard','OK','Warning'); return }
    $a=[System.Windows.MessageBox]::Show($text,'YUMRAM ransomware guard','YesNo','Warning')
    $r=Invoke-YumRansomIncidentAction -Incident $Incident -Action $(if([string]$a -eq 'Yes'){'End'}else{'Resume'})
    try{ Show-YumToast -Text ([string]$r.Message) -Kind $(if([string]$a -eq 'Yes'){'Ok'}else{'Warn'}) }catch{}
}
