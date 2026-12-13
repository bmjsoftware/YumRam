#requires -Version 5.1
# 5.28.4 (GitHub #27): Gaming power mode. The plan switching runs against a pretend PC (the real power plan is only
# read, never changed): off by default, exact restore, user's own change wins, battery, two games, crash recovery,
# missing plan, failed switch, YUMRAM closing, "put it back now".
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig; $script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
$tmp=Join-Path $env:TEMP ('yum-gp-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
$oldDir=$script:Yum.ConfigDirectory; $script:Yum.ConfigDirectory=$tmp
$realApi=$script:YumPowerApi
$BAL='381b4222-f694-41f0-9685-ff5bb260df2e'; $HIGH='8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'; $SAVER='a1841308-3541-4fab-bc81-f71556f20b4a'; $ULT='e9a42b02-d5df-448d-aa00-03f14749eb61'
try{
    # Read-only check of the real Windows calls.
    $real=@(Get-YumPowerPlans); $act=Get-YumActivePowerPlan
    Assert-That ($real.Count -ge 1 -and $act -match '^[0-9a-f-]{36}$' -and @($real | Where-Object Active).Count -eq 1 -and @($real | Where-Object { -not $_.Name }).Count -eq 0) ('Windows'' plans are read with names: '+(($real | ForEach-Object { $_.Name }) -join ', '))
    Write-Host ('  This PC: {0} plan(s), in use "{1}"' -f $real.Count,(Get-YumPowerPlanName $act))

    $pc=@{Active=$BAL;Plans=@($BAL,$HIGH,$SAVER);Battery=$false;Fail=$false;Sets=0}
    $script:YumPowerApi=@{
        Get={ $pc.Active }
        Set={ param([string]$Guid) $pc.Sets++; if($pc.Fail){ return 5 }; $pc.Active=$Guid; return 0 }
        List={ $pc.Plans }
        Battery={ $pc.Battery }
    }
    $reset={ $script:Yum.GamePower=$null; Remove-Item -LiteralPath (Join-Path $tmp 'game-power.json') -Force -ErrorAction SilentlyContinue }
    $file=Join-Path $tmp 'game-power.json'
    $on=@{GamePowerMode=$true;GamePowerPlan=$HIGH;GamePowerPlanBattery=''}

    # Off by default: nothing changes, even with a game running.
    $dflt=Get-Content -LiteralPath (Join-Path $repoRoot 'Config\default-config.json') -Raw | ConvertFrom-Json
    Assert-That (-not [bool]$dflt.GamePowerMode -and [string]$dflt.GamePowerPlan -eq '' -and [string]$dflt.GamePowerPlanBattery -eq '') 'Off by default; no plan, nothing on battery.'
    & $reset; Invoke-YumGamePowerTick -GameRunning $true -Settings @{GamePowerMode=$false;GamePowerPlan=$HIGH;GamePowerPlanBattery=''}
    Assert-That ($pc.Active -eq $BAL -and $pc.Sets -eq 0 -and -not (Test-Path $file)) 'Off: the plan is never touched.'

    # Normal game: switch, remember, put back exactly.
    & $reset; Invoke-YumGamePowerTick -GameRunning $true -Settings $on
    Assert-That ($pc.Active -eq $HIGH -and $script:Yum.GamePower.Owned -and (Get-Content $file -Raw | ConvertFrom-Json).Previous -eq $BAL) 'Game starts: the picked plan, and the old one written down first.'
    Invoke-YumGamePowerTick -GameRunning $true -Settings $on; Assert-That ($pc.Sets -eq 1) 'No repeated switching while the game runs.'
    Invoke-YumGamePowerTick -GameRunning $false -Settings $on
    Assert-That ($pc.Active -eq $BAL -and -not $script:Yum.GamePower.Owned -and -not (Test-Path $file) -and $script:Yum.GamePower.Note -match 'is back') 'Game closes: the exact old plan is back and the note says so.'

    # Already on the picked plan: nothing to do, nothing to put back.
    & $reset; $pc.Active=$HIGH; $pc.Sets=0; Invoke-YumGamePowerTick -GameRunning $true -Settings $on; Invoke-YumGamePowerTick -GameRunning $false -Settings $on
    Assert-That ($pc.Sets -eq 0 -and $pc.Active -eq $HIGH) 'Plan already in use: no switch and no restore.'

    # The user picks another plan during the game: that choice stays, and YUMRAM does not switch again this game.
    & $reset; $pc.Active=$BAL; Invoke-YumGamePowerTick -GameRunning $true -Settings $on; $pc.Active=$SAVER
    Invoke-YumGamePowerTick -GameRunning $true -Settings $on; Invoke-YumGamePowerTick -GameRunning $true -Settings $on
    Assert-That ($pc.Active -eq $SAVER -and -not $script:Yum.GamePower.Owned -and $script:Yum.GamePower.Overridden) 'A plan picked during the game wins; no fighting back.'
    Invoke-YumGamePowerTick -GameRunning $false -Settings $on; Assert-That ($pc.Active -eq $SAVER) 'And it stays after the game.'
    Invoke-YumGamePowerTick -GameRunning $true -Settings $on; Assert-That ($pc.Active -eq $HIGH) 'The next game is managed again.'
    $pc.Active=$SAVER; Invoke-YumGamePowerTick -GameRunning $false -Settings $on; Assert-That ($pc.Active -eq $SAVER) 'Changed just before the game closed: not overridden either.'

    # Battery: nothing changes unless a battery plan was picked; unplugging puts the user's plan back, plugging in reapplies.
    & $reset; $pc.Active=$BAL; $pc.Battery=$true; Invoke-YumGamePowerTick -GameRunning $true -Settings $on
    Assert-That ($pc.Active -eq $BAL) 'On battery without a battery plan: unchanged.'
    $pc.Battery=$false; Invoke-YumGamePowerTick -GameRunning $true -Settings $on; Assert-That ($pc.Active -eq $HIGH) 'Plugged in: switched.'
    $pc.Battery=$true; Invoke-YumGamePowerTick -GameRunning $true -Settings $on; Assert-That ($pc.Active -eq $BAL -and -not $script:Yum.GamePower.Owned) 'Unplugged mid-game: the user''s plan is back.'
    $pc.Battery=$false; Invoke-YumGamePowerTick -GameRunning $true -Settings $on; Assert-That ($pc.Active -eq $HIGH) 'Plugged in again: switched again.'
    $both=@{GamePowerMode=$true;GamePowerPlan=$ULT;GamePowerPlanBattery=$SAVER}; $pc.Plans=@($BAL,$HIGH,$SAVER,$ULT)
    $pc.Battery=$true; Invoke-YumGamePowerTick -GameRunning $true -Settings $both; Assert-That ($pc.Active -eq $SAVER -and $script:Yum.GamePower.Previous -eq $BAL) 'A picked battery plan is used on battery; the original plan is still the one to put back.'
    $pc.Battery=$false; Invoke-YumGamePowerTick -GameRunning $true -Settings $both; Assert-That ($pc.Active -eq $ULT) 'Back on the charger: the plugged-in plan.'
    Invoke-YumGamePowerTick -GameRunning $false -Settings $both; Assert-That ($pc.Active -eq $BAL) 'Game over: the very first plan is back.'
    $pc.Plans=@($BAL,$HIGH,$SAVER)

    # Two games: the plan comes back only after the last one (the controller reports "a game is running" until then).
    & $reset; Invoke-YumGamePowerTick -GameRunning $true -Settings $on; Invoke-YumGamePowerTick -GameRunning $true -Settings $on
    Assert-That ($pc.Active -eq $HIGH) 'Second game while the first runs: still the game plan.'
    $gs=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\GamePower.ps1'))
    Assert-That ($gs -match '\[bool\]\$script:Yum\.GameWasRunning') 'Game running = any detected game, not one session.'
    Invoke-YumGamePowerTick -GameRunning $false -Settings $on; Assert-That ($pc.Active -eq $BAL) 'Last game closed: back.'

    # YUMRAM crashed or was killed during a game: the next start puts the plan back (or keeps managing if the game still runs).
    & $reset; Invoke-YumGamePowerTick -GameRunning $true -Settings $on; $script:Yum.GamePower=$null
    Invoke-YumGamePowerTick -GameRunning $false -Settings $on
    Assert-That ($pc.Active -eq $BAL -and -not (Test-Path $file) -and $script:Yum.GamePower.Note -match 'closed during a game') 'After a crash: the old plan is back at the next start.'
    & $reset; Invoke-YumGamePowerTick -GameRunning $true -Settings $on; $script:Yum.GamePower=$null; $pc.Active=$SAVER
    Invoke-YumGamePowerTick -GameRunning $false -Settings $on; Assert-That ($pc.Active -eq $SAVER -and -not (Test-Path $file)) 'After a crash, a plan the user picked meanwhile stays.'
    & $reset; $pc.Active=$BAL; Invoke-YumGamePowerTick -GameRunning $true -Settings $on; $script:Yum.GamePower=$null
    Invoke-YumGamePowerTick -GameRunning $true -Settings $on; Assert-That ($pc.Active -eq $HIGH -and $script:Yum.GamePower.Owned -and $script:Yum.GamePower.Previous -eq $BAL) 'Restarted while the game still runs: keeps managing, still knows the old plan.'
    Invoke-YumGamePowerTick -GameRunning $false -Settings $on; Assert-That ($pc.Active -eq $BAL) '...and puts it back after.'
    & $reset; '{broken' | Set-Content -LiteralPath $file; Invoke-YumGamePowerTick -GameRunning $false -Settings $on; Assert-That ($pc.Active -eq $BAL -and -not (Test-Path $file)) 'A damaged state file is dropped, nothing switched.'

    # Turned off mid-game, closing YUMRAM, "Put my power plan back now".
    & $reset; Invoke-YumGamePowerTick -GameRunning $true -Settings $on; Invoke-YumGamePowerTick -GameRunning $true -Settings @{GamePowerMode=$false;GamePowerPlan=$HIGH;GamePowerPlanBattery=''}
    Assert-That ($pc.Active -eq $BAL) 'Turned off during a game: back at once.'
    & $reset; Invoke-YumGamePowerTick -GameRunning $true -Settings $on; [void](Restore-YumGamePower -Reason 'YUMRAM closed'); Assert-That ($pc.Active -eq $BAL -and -not (Test-Path $file)) 'Closing YUMRAM puts it back.'
    & $reset; Invoke-YumGamePowerTick -GameRunning $true -Settings $on; $t=Restore-YumGamePower -Reason 'You asked' -ForSession
    Invoke-YumGamePowerTick -GameRunning $true -Settings $on; Assert-That ($pc.Active -eq $BAL -and $t -match 'is back') 'Put back now: stays back for the rest of this game.'
    Invoke-YumGamePowerTick -GameRunning $false -Settings $on; Invoke-YumGamePowerTick -GameRunning $true -Settings $on; Assert-That ($pc.Active -eq $HIGH) 'The next game uses the mode again.'
    Invoke-YumGamePowerTick -GameRunning $false -Settings $on

    # The picked plan is gone; Windows refuses the switch; the old plan was deleted during the game.
    & $reset; $pc.Sets=0; Invoke-YumGamePowerTick -GameRunning $true -Settings @{GamePowerMode=$true;GamePowerPlan=$ULT;GamePowerPlanBattery=''}
    Assert-That ($pc.Active -eq $BAL -and $pc.Sets -eq 0 -and $script:Yum.GamePower.NoteKind -eq 'Warn') 'A plan that is not installed is never applied; the user is told.'
    & $reset; $pc.Fail=$true; $pc.Sets=0; Invoke-YumGamePowerTick -GameRunning $true -Settings $on; Invoke-YumGamePowerTick -GameRunning $true -Settings $on
    Assert-That ($pc.Active -eq $BAL -and $pc.Sets -eq 1 -and -not (Test-Path $file) -and $script:Yum.GamePower.Note -match 'did not switch') 'Windows refuses: tried once, reported, not retried, nothing left to undo.'
    $pc.Fail=$false; Invoke-YumGamePowerTick -GameRunning $false -Settings $on
    # 5.28.8 (audit): Windows refuses to switch BACK - YUMRAM keeps the change (also on disk) and tries again a minute later.
    & $reset; Invoke-YumGamePowerTick -GameRunning $true -Settings $on; $pc.Fail=$true; $pc.Sets=0; $t0=[datetime]::UtcNow
    $r1=Restore-YumGamePower -Reason 'The game closed' -Now $t0
    Assert-That ($pc.Active -eq $HIGH -and [bool]$script:Yum.GamePower.Owned -and (Test-Path $file) -and $r1 -match 'tries again in a minute' -and $script:Yum.GamePower.NoteKind -eq 'Warn') ('Switch back refused: still YUMRAM''s change, saved, a warning: '+$r1)
    $r2=Restore-YumGamePower -Reason 'The game closed' -Now $t0.AddSeconds(30)
    Assert-That ($r2 -eq 'waiting to try again' -and $pc.Sets -eq 1) 'Not retried every second.'
    $pc.Fail=$false; $r3=Restore-YumGamePower -Reason 'The game closed' -Now $t0.AddMinutes(2)
    Assert-That ($pc.Active -eq $BAL -and -not [bool]$script:Yum.GamePower.Owned -and -not (Test-Path $file) -and $r3 -match 'is back') 'A minute later it works: the plan is back and nothing is left to undo.'
    & $reset; Invoke-YumGamePowerTick -GameRunning $true -Settings $on; $pc.Fail=$true; $rN=''
    for($i=0;$i -lt 10;$i++){ $rN=Restore-YumGamePower -Reason 'The game closed' -Now $t0.AddMinutes(2*$i) }
    Assert-That (-not [bool]$script:Yum.GamePower.Owned -and -not (Test-Path $file) -and $rN -match 'Pick it in Settings' -and $script:Yum.GamePower.NoteKind -eq 'Warn') ('After 10 refusals it stops and says what to do: '+$rN)
    $pc.Fail=$false; $pc.Active=$BAL
    & $reset; Invoke-YumGamePowerTick -GameRunning $true -Settings $on; $pc.Plans=@($HIGH,$SAVER); Invoke-YumGamePowerTick -GameRunning $false -Settings $on
    Assert-That ($pc.Active -eq $HIGH -and $script:Yum.GamePower.Note -match 'no longer on this PC') 'The old plan was removed: the current one stays and the note says why.'
    $pc.Plans=@($BAL,$HIGH,$SAVER); $pc.Active=$BAL

    # Suggested plan, names, the code never edits plans.
    Assert-That ((Get-YumSuggestedGamePowerPlan -Plans @([pscustomobject]@{Guid=$BAL},[pscustomobject]@{Guid=$HIGH})) -eq $HIGH -and (Get-YumSuggestedGamePowerPlan -Plans @([pscustomobject]@{Guid=$BAL})) -eq '') 'Suggests High performance when installed, nothing when only Balanced exists.'
    foreach($w in 'PowerWriteACValueIndex','PowerWriteDCValueIndex','PowerDuplicateScheme','PowerDeleteScheme','PowerCreateSetting','powercfg','PowerSetActiveOverlayScheme'){ Assert-That ($gs -notmatch $w) "Gaming power mode must not edit plans or hidden settings: $w" }

    # Wiring.
    $ctl=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Controller.ps1')); $mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1')); $dl=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Dialogs.ps1'))
    Assert-That ($ctl -match "'Core\\GamePower\.ps1'" -and $ctl -match 'Invoke-YumGamePowerTick') 'The controller runs the tick and loads the module.'
    Assert-That ($mw -match "Stop-YumControllerWorker\}catch\{\};try\{\[void\]\(Restore-YumGamePower" -and $mw -match 'GamePowerRestore\.Add_Click' -and $mw -match "'GamePowerRestore'") 'Closing YUMRAM restores; the Overview has the put-back button.'
    Assert-That ($dl -match 'Initialize-YumGamePowerSettings -Ui \$ui' -and $dl -match 'Update-YumConfigValue -Name GamePowerPlanBattery') 'Settings loads and saves the choices.'
    foreach($x in 'Settings','MainWindow'){
        [xml]$xx=Read-YumXamlText -Path (Join-Path $repoRoot "UI\Xaml\$x.xaml"); $w=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xx))
        $need=if($x -eq 'Settings'){ 'GamePowerMode','GamePowerHint','GamePowerPlan','GamePowerPlanBattery','GamePowerBatteryRow','GamePowerNow' }else{ @('GamePowerRestore') }
        foreach($n in $need){ Assert-That ($null -ne $w.FindName($n)) "$x.xaml: $n" }
        if($x -eq 'Settings'){
            $u=@{}; foreach($n in $need){ $u[$n]=$w.FindName($n) }
            $script:YumPowerApi=$realApi; Initialize-YumGamePowerSettings -Ui $u
            Assert-That ($u.GamePowerPlan.Items.Count -eq $real.Count -and [string]$u.GamePowerPlanBattery.Items[0].Tag -eq '' -and $u.GamePowerNow.Text -match 'In use now|only one Windows power plan') ('Settings lists this PC''s plans: '+$u.GamePowerNow.Text)
        }
        $w.Close()
    }
    'GamePowerModeTest passed'
}finally{
    $script:YumPowerApi=$realApi; $script:Yum.GamePower=$null; $script:Yum.ConfigDirectory=$oldDir
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
