#requires -Version 5.1
# One-off (22 Dec 2026): why did Defender's definitions stay at 13 Dec on GitHub's Windows 11 ARM machine? It only asks
# Defender to update itself, the same way as the real-time test, and shows every answer. YUMRAM is not on this machine.
$ErrorActionPreference='Continue'
function Show([string]$What){ $s=Get-MpComputerStatus; '{0}: definitions {1} ({2:u}), engine {3}, platform {4}, real-time {5}, running mode {6}' -f $What,$s.AntivirusSignatureVersion,$s.AntivirusSignatureLastUpdated.ToUniversalTime(),$s.AMEngineVersion,$s.AMProductVersion,$s.RealTimeProtectionEnabled,$s.AMRunningMode }
'Machine {0} {1}, {2}' -f $env:ImageOS,$env:ImageVersion,[Environment]::OSVersion.VersionString
Get-Service WinDefend,wuauserv,BITS,UsoSvc -ErrorAction SilentlyContinue | ForEach-Object { 'service {0}: {1}, start {2}' -f $_.Name,$_.Status,$_.StartType }
$p=Get-MpPreference; 'update order {0}; share {1}; metered off {2}' -f $p.SignatureFallbackOrder,$p.SignatureDefinitionUpdateFileSharesSources,$p.MeteredConnectionUpdates
foreach($k in 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate','HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU','HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Signature Updates'){ if(Test-Path $k){ $i=Get-ItemProperty $k; $i.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' } | ForEach-Object { 'policy {0} {1}={2}' -f $k.Substring(26),$_.Name,$_.Value } } }
Set-MpPreference -DisableRealtimeMonitoring $false -MAPSReporting Advanced
Show 'before'
$tools=@((Join-Path $env:ProgramFiles 'Windows Defender\MpCmdRun.exe'))+@(Get-ChildItem "$env:ProgramData\Microsoft\Windows Defender\Platform\*\MpCmdRun.exe" -ErrorAction SilentlyContinue | Sort-Object FullName | Select-Object -Last 1 | ForEach-Object { $_.FullName })
foreach($mp in $tools){
    'TOOL {0} {1}' -f $mp,(Get-Item $mp).VersionInfo.FileVersion
    foreach($x in @(,@('-SignatureUpdate')),@(,@('-SignatureUpdate','-MMPC'))){
        $sw=[Diagnostics.Stopwatch]::StartNew(); $arg=$x[0]; $o=@(& $mp @arg 2>&1 | ForEach-Object { [string]$_ }); $code=$LASTEXITCODE
        'RUN {0}: exit {1} after {2:N0} s: {3}' -f ($arg -join ' '),$code,$sw.Elapsed.TotalSeconds,(($o | Where-Object { $_.Trim() }) -join ' / ')
        Start-Sleep -Seconds 10; Show 'after'
    }
}
foreach($src in 'MicrosoftUpdateServer','MMPC'){ try{ Update-MpSignature -UpdateSource $src -ErrorAction Stop; 'Update-MpSignature {0}: ok' -f $src }catch{ 'Update-MpSignature {0}: {1}' -f $src,$_.Exception.Message }; Show 'after' }
'waiting up to 5 minutes, in case the update finishes later'
for($n=1;$n -le 10;$n++){ Start-Sleep -Seconds 30; $s=Get-MpComputerStatus; if(((Get-Date)-$s.AntivirusSignatureLastUpdated).TotalHours -le 48){ break } }
Show ('after {0} more looks' -f $n)
Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-Windows Defender/Operational';Id=2000,2001,2002,2003,2004} -MaxEvents 12 -ErrorAction SilentlyContinue | ForEach-Object { 'event {0} {1:u} {2}' -f $_.Id,$_.TimeCreated.ToUniversalTime(),(($_.Message -replace '\s+',' ')) }
'END'
