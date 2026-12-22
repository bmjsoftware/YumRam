# A small message loop without YUMRAM: how often does one timer with the longest possible wait stop all the others, when it
# starts while another timer is already overdue? GitHub's machines only. A try: a 50 ms timer runs, the loop is kept busy,
# the long timer starts, and 1 second later the turns of the 50 ms timer are counted. 0 turns = everything stood still.
if([string]$env:GITHUB_ACTIONS -ne 'true'){ throw 'This runs only on a GitHub Actions machine, never on a PC.' }
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
'.NET Framework release {0}, WPF {1}, Windows {2}' -f (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full').Release,[Diagnostics.FileVersionInfo]::GetVersionInfo([System.Windows.Controls.ToolTip].Assembly.Location).FileVersion,[Environment]::OSVersion.Version
'Default display time of a tooltip: {0} ms' -f [System.Windows.Controls.ToolTipService]::ShowDurationProperty.DefaultMetadata.DefaultValue
$disp=[System.Windows.Threading.Dispatcher]::CurrentDispatcher
$any=[Reflection.BindingFlags]'Instance,NonPublic'
$due=[System.Windows.Threading.DispatcherTimer].GetField('_dueTimeInTicks',$any)
function Get-Turns([double]$LongMs,[int]$BusyMs){
    $script:N=0; $script:Late=0
    $script:T=New-Object System.Windows.Threading.DispatcherTimer; $script:T.Interval=[TimeSpan]::FromMilliseconds(50); $script:T.Add_Tick({ $script:N++ }); $script:T.Start()
    $script:Long=New-Object System.Windows.Threading.DispatcherTimer ([System.Windows.Threading.DispatcherPriority]::Normal); $script:Long.Interval=[TimeSpan]::FromMilliseconds($LongMs)
    $script:Busy=$BusyMs
    # The long timer starts only once the 50 ms timer is overdue by the asked time.
    [void]$disp.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Send,[Action]{ [Threading.Thread]::Sleep($script:Busy); $script:Late=[Environment]::TickCount-[int]$due.GetValue($script:T); $script:Long.Start() })
    $f=New-Object System.Windows.Threading.DispatcherFrame
    $ps=[powershell]::Create(); [void]$ps.AddScript({ param($F) [Threading.Thread]::Sleep(1000); $F.Continue=$false }).AddArgument($f); $h=$ps.BeginInvoke()
    try{ [System.Windows.Threading.Dispatcher]::PushFrame($f); [void]$ps.EndInvoke($h) }finally{ $script:Long.Stop(); $script:T.Stop(); $ps.Dispose() }
    return $script:N
}
foreach($case in @(@('longest wait',[double][int]::MaxValue),@('one hour',3600000.0))){
    foreach($busy in 40,70,100,200){
        $still=0; $lates=@(); $turns=@()
        foreach($i in 1..20){ $n=Get-Turns $case[1] $busy; if($n -eq 0){ $still++ }; $lates+=$script:Late; $turns+=$n }
        '{0,-13} busy {1,3} ms: stood still {2,2} of 20 | overdue by (ms): {3} | turns: {4}' -f $case[0],$busy,$still,($lates -join ' '),($turns -join ' ')
    }
}
