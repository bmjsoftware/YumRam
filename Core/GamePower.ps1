#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.4 (GitHub #27): Gaming power mode - off by default. While a detected game runs, Windows uses a power plan the
# user picked (an installed one; YUMRAM never creates, deletes or edits plans or their hidden settings), and the exact
# plan that was active before comes back when the last game closes.
#  - Plans are identified by GUID only (names are localized).
#  - YUMRAM only puts the old plan back while it still owns the change: if the user or another program picks a
#    different plan during the game, that newer choice stays.
#  - On battery nothing changes unless the user picked a battery plan too.
#  - Before switching, the old plan is written to game-power.json, so a crash or forced close is undone at the next
#    start. A failed switch is not retried for the rest of that game (never fight Windows or vendor tools).
if(-not (Get-Command Add-YumCompiledType -ErrorAction SilentlyContinue)){ . (Join-Path $PSScriptRoot 'TypeCache.ps1') }
if(-not ('YumRamPowerPlans' -as [type])){
    Add-YumCompiledType -TypeName 'YumRamPowerPlans' -Source @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class YumRamPowerPlans
{
    [DllImport("powrprof.dll")] static extern uint PowerGetActiveScheme(IntPtr root, out IntPtr guid);
    [DllImport("powrprof.dll")] static extern uint PowerSetActiveScheme(IntPtr root, ref Guid guid);
    [DllImport("powrprof.dll")] static extern uint PowerEnumerate(IntPtr root, IntPtr sub, IntPtr setting, uint access, uint index, byte[] buffer, ref uint size);
    [DllImport("powrprof.dll")] static extern uint PowerReadFriendlyName(IntPtr root, ref Guid scheme, IntPtr sub, IntPtr setting, IntPtr buffer, ref uint size);
    [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr p);
    [StructLayout(LayoutKind.Sequential)] struct SYSTEM_POWER_STATUS { public byte ACLineStatus; public byte BatteryFlag; public byte BatteryLifePercent; public byte SystemStatusFlag; public int BatteryLifeTime; public int BatteryFullLifeTime; }
    [DllImport("kernel32.dll")] static extern bool GetSystemPowerStatus(out SYSTEM_POWER_STATUS s);

    public static Guid GetActive()
    {
        IntPtr p;
        uint r = PowerGetActiveScheme(IntPtr.Zero, out p);
        if (r != 0) throw new System.ComponentModel.Win32Exception((int)r);
        try { return (Guid)Marshal.PtrToStructure(p, typeof(Guid)); } finally { LocalFree(p); }
    }
    public static uint SetActive(Guid g) { return PowerSetActiveScheme(IntPtr.Zero, ref g); }
    public static Guid[] List()
    {
        List<Guid> list = new List<Guid>();
        for (uint i = 0; i < 64; i++)
        {
            byte[] b = new byte[16]; uint size = 16;
            uint r = PowerEnumerate(IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, 16, i, b, ref size);   // 16 = ACCESS_SCHEME
            if (r != 0) break;   // 259 = no more items
            list.Add(new Guid(b));
        }
        return list.ToArray();
    }
    public static string Name(Guid g)
    {
        uint size = 0;
        if (PowerReadFriendlyName(IntPtr.Zero, ref g, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, ref size) != 0 || size == 0) return "";
        IntPtr buf = Marshal.AllocHGlobal((int)size);
        try { if (PowerReadFriendlyName(IntPtr.Zero, ref g, IntPtr.Zero, IntPtr.Zero, buf, ref size) != 0) return ""; return Marshal.PtrToStringUni(buf) ?? ""; }
        finally { Marshal.FreeHGlobal(buf); }
    }
    // 0 = on battery, 1 = plugged in, 255 = unknown (treated as plugged in: desktops).
    public static bool OnBattery() { SYSTEM_POWER_STATUS s; return GetSystemPowerStatus(out s) && s.ACLineStatus == 0; }
}
'@
}


# The calls that touch Windows, in one place (tests swap them for a pretend PC).
$script:YumPowerApi=@{
    Get={ ([YumRamPowerPlans]::GetActive()).ToString() }
    Set={ param([string]$Guid) [YumRamPowerPlans]::SetActive([guid]$Guid) }
    List={ @([YumRamPowerPlans]::List() | ForEach-Object { $_.ToString() }) }
    Battery={ [YumRamPowerPlans]::OnBattery() }
}
$script:YumPowerPlanHints=@{
    '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'='High performance'
    'e9a42b02-d5df-448d-aa00-03f14749eb61'='Ultimate Performance'
    '381b4222-f694-41f0-9685-ff5bb260df2e'='Balanced'
    'a1841308-3541-4fab-bc81-f71556f20b4a'='Power saver'
}

function Get-YumPowerPlans {
    # Installed plans: @{Guid; Name; Active}. Names come from Windows (any language).
    $active=Get-YumActivePowerPlan
    $out=@()
    foreach($id in @(& $script:YumPowerApi.List)){
        $n=Get-YumPowerPlanName $id
        if(-not $n){ $n=$(if($script:YumPowerPlanHints.ContainsKey($id)){$script:YumPowerPlanHints[$id]}else{$id}) }
        $out+=[pscustomobject]@{Guid=$id;Name=$n;Active=($id -eq $active)}
    }
    return $out
}

function Get-YumActivePowerPlan { try{ return [string](& $script:YumPowerApi.Get) }catch{ return '' } }

function Get-YumPowerPlanName([string]$Guid){
    if(-not $Guid){ return '' }
    try{ $n=[YumRamPowerPlans]::Name([guid]$Guid); if($n){ return $n } }catch{}
    if($script:YumPowerPlanHints.ContainsKey($Guid)){ return $script:YumPowerPlanHints[$Guid] }
    return $Guid
}

function Get-YumSuggestedGamePowerPlan {
    # The plan to offer when the user turns the mode on: High performance, else Ultimate, else '' (nothing faster).
    param($Plans=$(Get-YumPowerPlans))
    foreach($id in '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c','e9a42b02-d5df-448d-aa00-03f14749eb61'){ if(@($Plans | Where-Object { $_.Guid -eq $id }).Count){ return $id } }
    return ''
}

function Get-YumGamePowerStatePath { Join-Path $script:Yum.ConfigDirectory 'game-power.json' }

function Get-YumGamePowerState {
    # In-memory state (shared by the controller and the window). Loaded from game-power.json after a crash.
    if(-not $script:Yum.Contains('GamePower') -or $null -eq $script:Yum.GamePower){
        $st=[hashtable]::Synchronized(@{Owned=$false;Previous='';Applied='';Since=$null;SessionOff=$false;Failed=$false;Overridden=$false;Note='';NoteKind='';Recovered=$false;Loaded=$false})
        $script:Yum.GamePower=$st
    }
    $st=$script:Yum.GamePower
    if(-not [bool]$st.Loaded){
        $st.Loaded=$true
        try{
            $p=Get-YumGamePowerStatePath
            if(Test-Path -LiteralPath $p){
                $j=$null; try{ $j=Get-Content -LiteralPath $p -Raw | ConvertFrom-Json }catch{}   # damaged: dropped below
                if($null -ne $j -and $j.PSObject.Properties['Previous'] -and $j.PSObject.Properties['Applied'] -and [string]$j.Previous -match '^[0-9a-f-]{36}$' -and [string]$j.Applied -match '^[0-9a-f-]{36}$'){ $st.Owned=$true; $st.Previous=[string]$j.Previous; $st.Applied=[string]$j.Applied; $st.Since=[string]$j.Since; $st.Recovered=$true }
                else{ Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue }
            }
        }catch{}
    }
    return $st
}

function Save-YumGamePowerState {
    param($State)
    $p=Get-YumGamePowerStatePath
    if([bool]$State.Owned){
        $tmp="$p.tmp"
        ([pscustomobject]@{Previous=[string]$State.Previous;Applied=[string]$State.Applied;Since=[string]$State.Since} | ConvertTo-Json) | Set-Content -LiteralPath $tmp -Encoding UTF8
        Move-Item -LiteralPath $tmp -Destination $p -Force
    } else { Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue }
}

function Set-YumGamePowerNote([string]$Text,[string]$Kind='Info'){
    $st=Get-YumGamePowerState; $st.Note=$Text; $st.NoteKind=$Kind
    try{ Write-YumLog ('Gaming power mode: '+$Text) }catch{}
}

function Restore-YumGamePower {
    # Puts the plan from before the game back - only while YUMRAM still owns the change. Returns a short result text.
    # 5.28.8 (audit): when Windows refuses to switch back, YUMRAM keeps the change as its own (also in game-power.json)
    # and tries again a minute later, up to 10 times - it used to forget it at once, leaving the game plan on for good.
    # The warning stays a warning (it was turned back into a plain note). -Now: for tests.
    param([string]$Reason='the game closed',[switch]$ForSession,$Now=$null)
    $st=Get-YumGamePowerState
    if($ForSession){ $st.SessionOff=$true }
    if(-not [bool]$st.Owned){ return 'nothing to put back' }
    $now=$(if($null -ne $Now){ [datetime]$Now }else{ [datetime]::UtcNow })
    if($null -ne $st['RetryAt'] -and $now -lt [datetime]$st['RetryAt']){ return 'waiting to try again' }
    $active=Get-YumActivePowerPlan
    $prev=[string]$st.Previous; $applied=[string]$st.Applied
    $text=''; $keep=$false; $kind='Info'
    if($active -and $active -ne $applied){
        $text=('{0}: your current plan "{1}" stays - it was changed after YUMRAM switched, so YUMRAM leaves it.' -f $Reason,(Get-YumPowerPlanName $active))
    } elseif(-not (@(& $script:YumPowerApi.List) -contains $prev)){
        $text=('{0}: the plan from before ("{1}") is no longer on this PC, so "{2}" stays.' -f $Reason,(Get-YumPowerPlanName $prev),(Get-YumPowerPlanName $active))
    } else {
        $r=& $script:YumPowerApi.Set $prev
        if($r -eq 0 -and (Get-YumActivePowerPlan) -eq $prev){ $text=('{0}: "{1}" is back.' -f $Reason,(Get-YumPowerPlanName $prev)) }
        else{
            $tries=1; if($null -ne $st['RestoreTries']){ $tries=[int]$st['RestoreTries']+1 }; $st.RestoreTries=$tries; $kind='Warn'
            if($tries -lt 10){
                $keep=$true; $st.RetryAt=$now.AddMinutes(1)
                $text=('{0}: Windows did not switch back to "{1}" yet (error {2}) - YUMRAM tries again in a minute.' -f $Reason,(Get-YumPowerPlanName $prev),$r)
            } else {
                $text=('{0}: Windows did not switch back to "{1}" (error {2}). Pick it in Settings > System > Power.' -f $Reason,(Get-YumPowerPlanName $prev),$r)
            }
        }
    }
    if(-not $keep){ $st.Owned=$false; $st.Applied=''; $st.RestoreTries=0; $st.RetryAt=$null }
    try{ Save-YumGamePowerState -State $st }catch{}
    Set-YumGamePowerNote $text $kind
    return $text
}
function Invoke-YumGamePowerTick {
    # Called about once a second by the controller. -GameRunning / -Settings / -OnBattery: for tests.
    param([Nullable[bool]]$GameRunning=$null,$Settings=$null,[Nullable[bool]]$OnBattery=$null)
    $st=Get-YumGamePowerState
    $cfg=if($null -ne $Settings){ $Settings }else{ $script:Yum.Config }
    $on=$false; try{ $on=[bool]$cfg['GamePowerMode'] }catch{}
    $game=if($null -ne $GameRunning){ [bool]$GameRunning }else{ [bool]$script:Yum.GameWasRunning -and -not [bool]$script:Yum['GameIdle'] }   # Q-019: also with Automatic care off (Invoke-YumGameFollowTick resets it when nothing looks for games)
    if([bool]$st.Recovered){
        $st.Recovered=$false
        if(-not ($on -and $game)){ [void](Restore-YumGamePower -Reason 'After YUMRAM was closed during a game'); return }
    }
    if(-not $game){
        if([bool]$st.Owned){ [void](Restore-YumGamePower -Reason $(if($null -eq $GameRunning -and [bool]$script:Yum.GameWasRunning){ 'Nobody has played for 15 minutes' }else{ 'The game closed' })) }
        $st.SessionOff=$false; $st.Failed=$false; $st.Overridden=$false
        return
    }
    if(-not $on){ if([bool]$st.Owned){ [void](Restore-YumGamePower -Reason 'Gaming power mode was turned off') }; return }
    if([bool]$st.SessionOff -or [bool]$st.Failed -or [bool]$st.Overridden){ return }
    $battery=if($null -ne $OnBattery){ [bool]$OnBattery }else{ try{ [bool](& $script:YumPowerApi.Battery) }catch{ $false } }
    $want=[string]$(if($battery){ $cfg['GamePowerPlanBattery'] }else{ $cfg['GamePowerPlan'] })
    $active=Get-YumActivePowerPlan
    if(-not $active){ return }
    if([bool]$st.Owned){
        if($active -ne [string]$st.Applied){
            # Someone else picked a plan during the game: that choice wins, and YUMRAM stops managing this game.
            $st.Owned=$false; $st.Applied=''; $st.Overridden=$true; try{ Save-YumGamePowerState -State $st }catch{}
            Set-YumGamePowerNote ('"{0}" was picked during the game, so YUMRAM leaves it and will not switch back.' -f (Get-YumPowerPlanName $active))
            return
        }
        if($want -eq [string]$st.Applied){ return }
        if(-not $want){ [void](Restore-YumGamePower -Reason 'On battery'); return }   # unplugged: back to the user's plan
    } elseif(-not $want -or $want -eq $active){ return }
    if(-not (@(& $script:YumPowerApi.List) -contains $want)){
        $st.Failed=$true; Set-YumGamePowerNote ('the chosen plan is no longer on this PC - pick another one in Settings > CPU and gaming.') 'Warn'; return
    }
    if(-not [bool]$st.Owned){ $st.Previous=$active; $st.Since=(Get-Date).ToString('o') }
    $st.Applied=$want; $st.Owned=$true
    try{ Save-YumGamePowerState -State $st }catch{ $st.Owned=$false; $st.Applied=''; $st.Failed=$true; Set-YumGamePowerNote ('could not save what to put back, so nothing was changed ({0}).' -f $_.Exception.Message) 'Warn'; return }
    $r=& $script:YumPowerApi.Set $want
    if($r -ne 0 -or (Get-YumActivePowerPlan) -ne $want){
        $st.Owned=$false; $st.Applied=''; $st.Failed=$true; try{ Save-YumGamePowerState -State $st }catch{}
        Set-YumGamePowerNote ('Windows did not switch to "{0}" (error {1}) - your plan "{2}" stays.' -f (Get-YumPowerPlanName $want),$r,(Get-YumPowerPlanName $active)) 'Warn'
        return
    }
    Set-YumGamePowerNote ('"{0}" while you play (was "{1}"); YUMRAM puts it back when the game closes.' -f (Get-YumPowerPlanName $want),(Get-YumPowerPlanName ([string]$st.Previous)))
}
