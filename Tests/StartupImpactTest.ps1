#requires -Version 5.1
# 5.28.4: startup impact per program - Task Manager's thresholds, the history of the last 5 sign-ins, the background
# reading of what programs started since sign-in used, and the Startup page column. Throw-away settings folder.
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
$tmp=Join-Path $env:TEMP ('yum-impact-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
$script:Yum.ConfigDirectory=$tmp; $script:Yum.ConfigFile=(Join-Path $tmp 'config.json')
$child=$null
try{
    # 1. Task Manager's thresholds.
    Assert-That ((Get-YumStartupImpactLevel -CpuMs 1500 -IoMB 0) -eq 'High' -and (Get-YumStartupImpactLevel -CpuMs 0 -IoMB 4) -eq 'High') 'Over 1 s of CPU or 3 MB is High.'
    Assert-That ((Get-YumStartupImpactLevel -CpuMs 500 -IoMB 0) -eq 'Medium' -and (Get-YumStartupImpactLevel -CpuMs 0 -IoMB 1) -eq 'Medium') '300 ms-1 s or 300 KB-3 MB is Medium.'
    Assert-That ((Get-YumStartupImpactLevel -CpuMs 100 -IoMB 0.1) -eq 'Low') 'Less is Low.'

    # 2. History: averaged over the sign-ins where the program ran, only the last 5 kept.
    Assert-That ($null -eq (Get-YumStartupImpactMap)) 'Nothing measured yet: no map.'
    $a='C:\Apps\Chat\chat.exe'; $b='C:\Program Files\WindowsApps\Vendor.App_1.0_x64__abc\app.exe'
    for($i=1;$i -le 7;$i++){
        $progs=@([pscustomobject]@{Path=$a;CpuMs=$(if($i -le 2){9000}else{2000});IoMB=1})
        if($i -eq 7){ $progs+=[pscustomobject]@{Path=$b;CpuMs=200;IoMB=0.5} }
        Add-YumStartupImpactHistory -SignIn ((Get-Date).AddDays(-10+$i).ToString('o')) -Programs $progs
    }
    Assert-That (@(Get-YumStartupImpactHistory).Count -eq 5) 'Only the last 5 sign-ins are kept.'
    $map=Get-YumStartupImpactMap
    $ia=Get-YumStartupImpactFor -Map $map -ExePath $a.ToUpperInvariant()
    Assert-That ($ia.Level -eq 'High' -and $ia.CpuMs -eq 2000 -and $ia.Seen -eq 5 -and $ia.Of -eq 5) ('Averaged over the kept sign-ins, any letter case: {0} ms, {1} of {2}.' -f $ia.CpuMs,$ia.Seen,$ia.Of)
    $ib=Get-YumStartupImpactFor -Map $map -ExePath 'C:\Program Files\WindowsApps\Vendor.App_1.0_x64__abc'
    Assert-That ($ib.Level -eq 'Medium' -and $ib.Seen -eq 1) 'A Store app (a folder) counts the programs inside it.'
    Assert-That ($null -eq (Get-YumStartupImpactFor -Map $map -ExePath 'C:\Other\x.exe')) 'A program that did not run has no impact.'

    # 3. The Startup page row.
    $row=ConvertTo-YumStartupRow -App ([pscustomobject]@{Name='Chat';Friendly='Chat';Publisher='Vendor';ExePath=$a;Enabled=$true;Running=$false;MemoryMB=0;ProcessCount=0;Scope='You';ApprovedKey='Run';DisabledAt=$null;Suggestion='';Command=$a}) -Impact $map
    Assert-That ($row.ImpactText -eq 'High' -and $row.ImpactLevel -eq 'High' -and $row.ImpactTip -match '2\.0 s of processor time' -and $row.ImpactTip -match '5 of the last 5') ('Row shows the level and the numbers: {0}' -f $row.ImpactTip)
    $row2=ConvertTo-YumStartupRow -App ([pscustomobject]@{Name='X';Friendly='X';Publisher='V';ExePath='C:\Other\x.exe';Enabled=$true;Running=$false;MemoryMB=0;ProcessCount=0;Scope='You';ApprovedKey='Run';DisabledAt=$null;Suggestion='';Command='x'}) -Impact $map
    Assert-That ($row2.ImpactText -eq '—' -and $row2.ImpactLevel -eq '') 'Did not run: a dash.'
    $row3=ConvertTo-YumStartupRow -App ([pscustomobject]@{Name='X';Friendly='X';Publisher='V';ExePath='C:\Other\x.exe';Enabled=$true;Running=$false;MemoryMB=0;ProcessCount=0;Scope='You';ApprovedKey='Run';DisabledAt=$null;Suggestion='';Command='x'}) -Impact $null
    Assert-That ($row3.ImpactText -eq 'Not measured' -and $row3.ImpactTip -match 'Restart') 'Never measured: says so and how.'
    $x=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Startup.xaml'))
    Assert-That ($x -match 'Header="Startup impact"' -and $x -match '\{Binding ImpactText\}' -and $x -match '\{Binding ImpactTip\}') 'The page has the Startup impact column.'

    # 4. The real reading: a program started after the "sign-in" shows up with its processor time.
    Remove-Item (Get-YumStartupImpactPath) -Force
    $since=(Get-Date).AddSeconds(-2)
    $child=Start-Process -FilePath powershell.exe -ArgumentList '-NoProfile','-Command','$e=(Get-Date).AddMilliseconds(700); while((Get-Date) -lt $e){}; Start-Sleep 30' -WindowStyle Hidden -PassThru
    Start-Sleep -Milliseconds 1500
    $w=@{SignIn=$since.AddSeconds(30);ImpactDone=$false;ImpactJob=$null}   # the reading looks from sign-in minus 30 s
    Assert-That (-not (Invoke-YumStartupImpactStep -Watch $w -Since 30)) 'Nothing is read before 90 seconds.'
    Assert-That (-not (Invoke-YumStartupImpactStep -Watch $w -Since 95)) 'At 90 seconds the reading starts in the background.'
    $end=(Get-Date).AddSeconds(60); $done=$false
    while(-not $done -and (Get-Date) -lt $end){ Start-Sleep -Milliseconds 300; $done=Invoke-YumStartupImpactStep -Watch $w -Since 100 }
    Assert-That $done 'The reading finished within a minute.'
    $h=@(Get-YumStartupImpactHistory)
    $me=@($h[0].Programs | Where-Object { [string]$_.Path -like '*\powershell.exe' })
    Assert-That ($h.Count -eq 1 -and $me.Count -ge 1 -and [double]$me[0].CpuMs -ge 300) ('The new program''s processor time was read ({0} programs; powershell {1} ms).' -f @($h[0].Programs).Count,$(if($me.Count){$me[0].CpuMs}else{'-'}))
    $late=@{SignIn=(Get-Date).AddMinutes(-5);ImpactDone=$false;ImpactJob=$null}
    Assert-That ((Invoke-YumStartupImpactStep -Watch $late -Since 300) -and $late.ImpactDone -and $null -eq $late.ImpactJob) 'Started later than 4 minutes after sign-in: not measured (it would count normal use).'
    $sd=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\StartupDelay.ps1'))
    Assert-That ($sd -match 'Invoke-YumStartupImpactStep -Watch \$w -Since \$since' -and $sd -match '-and \$impactDone\)\{ \$w\.Done=\$true \}') 'The startup watch runs the reading and waits for it.'
    Write-Host 'StartupImpactTest passed.'
}finally{
    try{ if($child -and -not $child.HasExited){ $child.Kill() } }catch{}
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
