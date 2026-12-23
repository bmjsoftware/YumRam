#requires -Version 5.1
# QA, 23 Dec 2026 (line 147, D-047 addendum 7): YUMRAM's page "Windows bloat" sets some Windows services to "start only when needed" (Manual).
# Does Windows really start each one when something needs it? For each: set to Manual, stop it, use it the way a program would, look again.
# No YUMRAM in this test, only Windows. GITHUB'S MACHINES ONLY. It stops at once anywhere else.
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
function Say([string]$t){ Write-Host ('[{0:HH:mm:ss}] {1}' -f (Get-Date),$t) }
$os=Get-CimInstance Win32_OperatingSystem; Say ('Machine: {0} build {1}, {2}' -f $os.Caption,$os.BuildNumber,$env:PROCESSOR_ARCHITECTURE)
$names='Spooler','Fax','bthserv','SCardSvr','ScDeviceEnum','WbioSrvc','SensrSvc','lfsvc','WMPNetworkSvc','RemoteRegistry','MapsBroker'
foreach($n in $names){
    $s=Get-Service -Name $n -ErrorAction SilentlyContinue; if(-not $s){ Say "AS-DELIVERED $n : not on this machine"; continue }
    $tr=@(& sc.exe qtriggerinfo $n | Where-Object { $_ -match '^\s+(DEVICE INTERFACE|NETWORK EVENT|CUSTOM|DOMAIN|FIREWALL|GROUP|IP ADDRESS|AGGREGATE)' } | ForEach-Object { ($_ -split ':')[0].Trim() })
    Say ('AS-DELIVERED {0} : {1}, {2}; start triggers of Windows: {3}' -f $n,$s.StartType,$s.Status,$(if($tr.Count){ $tr -join ', ' }else{ 'none' }))
}
# each use runs in its own process with a time limit, so that one that hangs can't stop the rest
$use=@{
    'Spooler|list the printers'='Add-Type -AssemblyName System.Drawing; $p=@([Drawing.Printing.PrinterSettings]::InstalledPrinters); "printers seen: "+$p.Count'
    'Spooler|print a page to PDF'='Add-Type -AssemblyName System.Drawing; $f=Join-Path $env:RUNNER_TEMP ("qa"+[guid]::NewGuid().ToString("N")+".pdf"); $d=New-Object Drawing.Printing.PrintDocument; $d.PrinterSettings.PrinterName="Microsoft Print to PDF"; $d.PrinterSettings.PrintToFile=$true; $d.PrinterSettings.PrintFileName=$f; $d.PrintController=New-Object Drawing.Printing.StandardPrintController; $d.add_PrintPage({ param($s,$e) $e.Graphics.DrawString("QA",(New-Object Drawing.Font("Arial",20)),[Drawing.Brushes]::Black,50,50) }); $ok=$d.PrinterSettings.IsValid; try{ $d.Print() }catch{ "print failed: "+$_.Exception.GetBaseException().Message }; Start-Sleep 5; "printer valid: $ok; file bytes: "+$(if(Test-Path $f){ (Get-Item $f).Length }else{ 0 })'
    'Spooler|Windows printer list (Get-Printer)'='$p=@(Get-Printer -ErrorAction Stop); "printers seen: "+$p.Count'
    'SCardSvr|ask for smart card readers'='$t=Add-Type -PassThru -Name S -Namespace Q -MemberDefinition "[DllImport(""winscard.dll"")]public static extern int SCardEstablishContext(uint s,System.IntPtr a,System.IntPtr b,out System.IntPtr c);"; $c=[IntPtr]::Zero; "answer: 0x{0:X8}" -f $t::SCardEstablishContext(2,[IntPtr]::Zero,[IntPtr]::Zero,[ref]$c)'
    'ScDeviceEnum|ask for readers as a Store app does'='$null=[Windows.Devices.SmartCards.SmartCardReader,Windows.Devices.SmartCards,ContentType=WindowsRuntime]; $null=[Windows.Devices.Enumeration.DeviceInformation,Windows.Devices.Enumeration,ContentType=WindowsRuntime]; $null=[Windows.Devices.Enumeration.DeviceInformation]::FindAllAsync([Windows.Devices.SmartCards.SmartCardReader]::GetDeviceSelector()); Start-Sleep 6; "asked"'
    'bthserv|ask for Bluetooth devices'='$t=Add-Type -PassThru -Name B -Namespace Q -MemberDefinition "[DllImport(""bthprops.cpl"",SetLastError=true)]public static extern System.IntPtr BluetoothFindFirstRadio(byte[] p,out System.IntPtr r); [DllImport(""bthprops.cpl"",SetLastError=true)]public static extern int BluetoothEnumerateInstalledServices(System.IntPtr r,byte[] i,ref uint n,System.IntPtr g);"; $p=New-Object byte[] 4; $p[0]=4; $r=[IntPtr]::Zero; $h=$t::BluetoothFindFirstRadio($p,[ref]$r); "radio handle: $h"; $null=[Windows.Devices.Bluetooth.BluetoothAdapter,Windows.Devices.Bluetooth,ContentType=WindowsRuntime]; $null=[Windows.Devices.Bluetooth.BluetoothAdapter]::GetDefaultAsync(); Start-Sleep 5; "asked"'
    'WbioSrvc|ask for fingerprint readers'='$t=Add-Type -PassThru -Name W -Namespace Q -MemberDefinition "[DllImport(""winbio.dll"")]public static extern int WinBioEnumBiometricUnits(uint f,out System.IntPtr a,out System.UIntPtr n);"; $a=[IntPtr]::Zero; $n=[UIntPtr]::Zero; "answer: 0x{0:X8}" -f $t::WinBioEnumBiometricUnits(8,[ref]$a,[ref]$n)'
    'lfsvc|ask for the location'='$null=[Windows.Devices.Geolocation.Geolocator,Windows.Devices.Geolocation,ContentType=WindowsRuntime]; $g=New-Object Windows.Devices.Geolocation.Geolocator; $null=$g.GetGeopositionAsync(); Start-Sleep 6; "asked, status "+$g.LocationStatus'
    'RemoteRegistry|open this machine''s registry over the network name'='$k=[Microsoft.Win32.RegistryKey]::OpenRemoteBaseKey("LocalMachine","127.0.0.1"); "opened: "+[bool]$k.OpenSubKey("SOFTWARE")'
}
function Set-Start([string]$Name,[int]$Value){ Set-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\$Name" -Name Start -Value $Value; $w=@{2='auto';3='demand';4='disabled'}[$Value]; $null=& sc.exe config $Name start= $w }
function Invoke-Use([string]$Code){
    $f=Join-Path $env:RUNNER_TEMP ('use'+[guid]::NewGuid().ToString('N')+'.ps1'); [IO.File]::WriteAllText($f,('$ErrorActionPreference="Stop"; try{ '+$Code+' }catch{ "error: "+$_.Exception.GetBaseException().Message }')); $o="$f.txt"
    $p=Start-Process powershell.exe -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$f`"" -PassThru -WindowStyle Hidden -RedirectStandardOutput $o
    if(-not $p.WaitForExit(90000)){ try{ $p.Kill() }catch{}; return 'no answer within 90 s' }; return ((@(Get-Content -LiteralPath $o) -join '; ') -replace '\s+',' ')
}
$count=0
foreach($key in ($use.Keys | Sort-Object)){
    $n,$what=$key -split '\|',2; $s=Get-Service -Name $n -ErrorAction SilentlyContinue; if(-not $s){ continue }
    try{
        $line=@()
        foreach($mode in 3,4){   # Manual is the case; Disabled is the control: there it must NOT start
            Set-Start $n $mode; try{ Stop-Service -Name $n -Force -ErrorAction Stop }catch{}; Start-Sleep 3; $b=(Get-Service $n).Status
            if($b -ne 'Stopped'){ $line+=('{0}: could not be stopped first ({1}), no result' -f $(if($mode -eq 3){'Manual'}else{'Disabled'}),$b); continue }
            $a=Invoke-Use $use[$key]; $line+=('{0}: before {1}, after {2}, the program got "{3}"' -f $(if($mode -eq 3){'Manual'}else{'Disabled'}),$b,(Get-Service $n).Status,$a)
        }
        $count++; Say ('MEASURED {0}, {1} -> {2}' -f $n,$what,($line -join ' | '))
    }catch{ Say ('NO RESULT {0}, {1}: {2}' -f $n,$what,$_.Exception.Message) }
}
if($s=Get-Service Spooler -ErrorAction SilentlyContinue){ Set-Start 'Spooler' 2; Start-Service Spooler; Start-Sleep 3; Say ('CONTROL Spooler Automatic and running, print a page to PDF: "{0}"' -f (Invoke-Use $use['Spooler|print a page to PDF'])) }
Say "SUMMARY: $count uses measured. This test only measures; QA reads each line."
