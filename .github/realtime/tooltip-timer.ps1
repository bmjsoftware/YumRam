# A small message loop without YUMRAM: what does one timer with the longest possible wait do to all the others?
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
'.NET Framework release {0}, WPF {1}' -f (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full').Release,[Diagnostics.FileVersionInfo]::GetVersionInfo([System.Windows.Controls.ToolTip].Assembly.Location).FileVersion
'Default display time of a tooltip: {0} ms' -f [System.Windows.Controls.ToolTipService]::ShowDurationProperty.DefaultMetadata.DefaultValue
$disp=[System.Windows.Threading.Dispatcher]::CurrentDispatcher
function Test-Case([string]$Name,[double]$LongMs,[int]$BusyMs){
    $script:N=0
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(50); $t.Add_Tick({ $script:N++ }); $t.Start()
    $long=New-Object System.Windows.Threading.DispatcherTimer ([System.Windows.Threading.DispatcherPriority]::Normal); $long.Interval=[TimeSpan]::FromMilliseconds($LongMs)
    $f=New-Object System.Windows.Threading.DispatcherFrame
    # The end comes from another thread: a timer of this loop could be the one that never comes.
    $end=New-Object System.Threading.Timer ([System.Threading.TimerCallback]{ param($s) }),$null,-1,-1
    $script:Long=$long; $script:Busy=$BusyMs
    [void]$disp.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Send,[Action]{ [Threading.Thread]::Sleep($script:Busy); $script:Long.Start() })
    $ps=[powershell]::Create(); [void]$ps.AddScript({ param($F) [Threading.Thread]::Sleep(1500); $F.Continue=$false }).AddArgument($f); $h=$ps.BeginInvoke()
    [System.Windows.Threading.Dispatcher]::PushFrame($f)
    $during=$script:N
    # The tooltip closes: its timer is taken away.
    $long.Stop()
    $f2=New-Object System.Windows.Threading.DispatcherFrame
    $ps2=[powershell]::Create(); [void]$ps2.AddScript({ param($F) [Threading.Thread]::Sleep(1000); $F.Continue=$false }).AddArgument($f2); $h2=$ps2.BeginInvoke()
    [System.Windows.Threading.Dispatcher]::PushFrame($f2)
    '{0,-58} turns in 1.5 s: {1,3}   after it closed, 1 s: {2,3}' -f $Name,$during,($script:N-$during)
    $t.Stop(); $ps.Dispose(); $ps2.Dispose(); $end.Dispose()
}
Test-Case 'longest wait, window busy 200 ms just before' ([int]::MaxValue) 200
Test-Case 'longest wait, window not busy' ([int]::MaxValue) 0
Test-Case 'one hour, window busy 200 ms just before' 3600000 200
