# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
if(-not (Get-Command Add-YumCompiledType -ErrorAction SilentlyContinue)){ . (Join-Path $PSScriptRoot '..\Core\TypeCache.ps1') }   # 5.15.9: compiled-helper cache

function Show-YumMessage {
    param(
        [Parameter(Mandatory = $true)][string]$Message,
        [string]$Title = "YUMRAM",
        [System.Windows.MessageBoxButton]$Buttons = "OK",
        [System.Windows.MessageBoxImage]$Icon = "Information"
    )

    [System.Windows.MessageBox]::Show(
        $script:Yum.Window,
        $Message,
        $Title,
        $Buttons,
        $Icon
    ) | Out-Null
}

function Get-YumSettingsSavedText {
    # 5.29.3 (line 42): what Settings says after Apply. When the administrator choice was refused or failed, everything
    # else is saved - and the message says so, in the colour of a warning, instead of "saved and applied". Tested.
    param([bool]$ThemeWaits,[bool]$Restarted,[bool]$AdminChoiceFailed)
    $more=$(if($ThemeWaits){' The new theme shows after a restart.'}else{''})+$(if($Restarted){' Monitoring restarted with the new sampling intervals.'}else{''})
    if($AdminChoiceFailed){ return [pscustomobject]@{Text=('Saved, except the administrator choice. The reason is next to it.'+$more);Warning=$true} }
    if($ThemeWaits){ return [pscustomobject]@{Text=('Settings saved.'+$more);Warning=$false} }
    return [pscustomobject]@{Text=('Settings saved and applied.'+$more);Warning=$false}
}

function New-YumConfirmOptionWindow {
    # The window of Show-YumConfirmOption, not shown yet.
    param([string]$Title='YUMRAM',[string]$Heading,[string]$Message,[string]$Option,[string]$OptionNote='',[bool]$Checked=$true,[string]$OkText='OK',[string]$CancelText='',[switch]$Warning,[switch]$DefaultCancel,[switch]$PlainOk)   # 5.28.7: no -Option = a plain two-button question; 5.29.3: -DefaultCancel = Enter alone never says yes, -PlainOk = the go-ahead button isn't the coloured one
        [xml]$xaml=Read-YumXamlText -Path (Join-Path $script:Yum.Root 'UI\Xaml\ConfirmOption.xaml')
        $w=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
        $w.Title=$Title
        $w.FindName('Heading').Text=$Heading; $w.FindName('Message').Text=$Message
        $w.FindName('OptionText').Text=$Option; $w.FindName('Option').IsChecked=$Checked
        $note=$w.FindName('OptionNote'); $note.Text=$OptionNote; if(-not $OptionNote){ $note.Visibility='Collapsed' }
        if(-not $Message){ $w.FindName('Message').Visibility='Collapsed' }
        if(-not $Option){ $w.FindName('OptionBox').Visibility='Collapsed' }
        if($CancelText){ $w.FindName('Cancel').Content=$CancelText }
        if($Warning){ $i=$w.FindName('Icon'); $i.Text=[string][char]0xE7BA; try{ $i.Foreground=$w.FindResource('Warning') }catch{} }
        $ok=$w.FindName('Ok'); $ok.Content=$OkText; $ok.Tag=$w
        $ok.Add_Click({param($s,$e) $s.Tag.DialogResult=$true })
        if($PlainOk){ $ok.Style=$w.FindName('Cancel').Style }
        if($DefaultCancel){
            # The keyboard goes to Cancel once the window is there; before that Windows may not take it. A screen reader then says
            # the title, "Cancel" and its short help, so the question itself is heard, too (line 187).
            $ok.IsDefault=$false; $no=$w.FindName('Cancel'); $no.IsDefault=$true
            if($Message){ [System.Windows.Automation.AutomationProperties]::SetHelpText($no,$Message) }
            $w.Add_Loaded({param($s,$e) try{ [void]$s.FindName('Cancel').Focus() }catch{} })
        }
        return $w
}
function Show-YumConfirmOption {
    # 5.28.4 (GitHub #21): a question with one tick box. Returns @{Ok=$true/$false; Checked=$true/$false}.
    # Falls back to Windows' message box (tick box on) if the window cannot be built. Parameters: New-YumConfirmOptionWindow.
    param([string]$Title='YUMRAM',[string]$Heading,[string]$Message,[string]$Option,[string]$OptionNote='',[bool]$Checked=$true,[string]$OkText='OK',[string]$CancelText='',[switch]$Warning,[switch]$DefaultCancel,[switch]$PlainOk)
    try{
        $w=New-YumConfirmOptionWindow -Title $Title -Heading $Heading -Message $Message -Option $Option -OptionNote $OptionNote -Checked $Checked -OkText $OkText -CancelText $CancelText -Warning:$Warning -DefaultCancel:$DefaultCancel -PlainOk:$PlainOk
        try{ $w.Owner=$script:Yum.Window }catch{}
        $res=$w.ShowDialog()
        return [pscustomobject]@{Ok=[bool]$res;Checked=[bool]$w.FindName('Option').IsChecked}
    }catch{
        try{ Write-YumLogException -Context 'Question window failed' -Exception $_.Exception }catch{}
        $a=[System.Windows.MessageBox]::Show($script:Yum.Window,(($Heading,$Message,$Option) -join "`n`n"),$Title,[System.Windows.MessageBoxButton]::OKCancel,$(if($Warning){[System.Windows.MessageBoxImage]::Warning}else{[System.Windows.MessageBoxImage]::Question}),$(if($DefaultCancel){[System.Windows.MessageBoxResult]::Cancel}else{[System.Windows.MessageBoxResult]::OK}))
        return [pscustomobject]@{Ok=($a -eq [System.Windows.MessageBoxResult]::OK);Checked=$Checked}
    }
}

function Enable-YumEscapeClose {
    # 5.28.9 (TODO 194): Esc closes the window, like YUMRAM's other dialogs (closing changes nothing).
    param([Parameter(Mandatory)]$Window)
    $Window.Add_KeyDown({param($s,$e) if($e.Key -eq [System.Windows.Input.Key]::Escape){ $e.Handled=$true; $s.Close() } })
}

function New-YumReportCheckWindow {
    # 5.29.3 (Q-100): the report as it would go to GitHub, to read and change. Go is $true once "Open GitHub" was pressed.
    param($Details)
    [xml]$xaml=Read-YumXamlText -Path (Join-Path $script:Yum.Root 'UI\Xaml\ReportCheck.xaml')
    $w=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
    $ctx=@{Go=$false;Window=$w;Pc=$w.FindName('Pc');Log=$w.FindName('Log')}
    $w.FindName('About').Text=('YUMRAM {0}, administrator setting: {1}' -f [string]$Details.Version,[string]$Details.Admin)
    $ctx.Pc.Text=[string]$Details.Pc -replace "`r?`n","`r`n"; $ctx.Log.Text=[string]$Details.Log -replace "`r?`n","`r`n"
    $w.FindName('Open').Tag=$ctx
    $w.FindName('Open').Add_Click({ param($s,$e) $s.Tag.Go=$true; $s.Tag.Window.Close() })
    return $ctx
}

function Show-YumReportCheck {
    # Returns the report as the person left it, or $null when they closed the window.
    param($Details)
    if($script:Yum['ReportCheckOpen']){ try{ [void]$script:Yum['ReportCheckOpen'].Activate() }catch{}; return $null }
    $ctx=New-YumReportCheckWindow -Details $Details
    try{
        $script:Yum['ReportCheckOpen']=$ctx.Window
        $shown=$false; try{ $shown=[bool]$script:Yum.Window.IsVisible }catch{}
        if($shown){ $ctx.Window.Owner=$script:Yum.Window }else{ $ctx.Window.WindowStartupLocation='CenterScreen'; $ctx.Window.ShowInTaskbar=$true }   # from the tray
        [void]$ctx.Window.ShowDialog()
    } finally { $script:Yum['ReportCheckOpen']=$null }
    if(-not $ctx.Go){ return $null }
    return (Get-YumReportCheckResult -Context $ctx -Details $Details)
}

function Get-YumReportCheckResult {
    param([hashtable]$Context,$Details)
    return [pscustomobject]@{Version=[string]$Details.Version;Admin=[string]$Details.Admin;Pc=([string]$Context.Pc.Text -replace "`r`n","`n").Trim();Log=([string]$Context.Log.Text -replace "`r`n","`n").Trim()}
}

function Show-YumInfoWindow {
    param([string]$Title,[string]$Subtitle,[string[]]$Lines)
    try {
        $path=Join-Path $script:Yum.Root 'UI\Xaml\InfoDialog.xaml'
        [xml]$xaml=Read-YumXamlText -Path $path
        $reader=New-Object System.Xml.XmlNodeReader $xaml
        $window=[Windows.Markup.XamlReader]::Load($reader)
        $window.Title=$Title
        $window.FindName('DialogTitle').Text=$Title
        $window.FindName('DialogSubtitle').Text=$Subtitle
        $box=$window.FindName('InfoItems')
        foreach($line in $Lines){[void]$box.Items.Add([string]$line)}
        $close=$window.FindName('Close')
        $close.Tag=@{Window=$window}
        if($null -ne $close){$close.Add_Click({param($sender,$eventArgs) $sender.Tag.Window.Close()})}
        Enable-YumEscapeClose -Window $window
        $window.Owner=$script:Yum.Window
        [void]$window.ShowDialog()
    } catch { Write-YumLogException -Context 'Info dialog failed' -Exception $_.Exception; [void](Show-YumProblem -Heading 'This window couldn''t open.' -Message 'Nothing was changed.' -ErrorInfo $_ -Context 'Info window' -ActionText 'Try again' -ActionArgument @($Title,$Subtitle,$Lines) -OnAction { param($a) Show-YumInfoWindow -Title $a[0] -Subtitle $a[1] -Lines $a[2] }) }   # 5.28.9 (TODO 174): plain words and Try again, not the raw error
}


function Get-YumProgramWindow {
    # The window a program shows now (0 = none); a program can have another one after its first has closed.
    param([System.Diagnostics.Process]$Process)
    try{ $Process.Refresh(); return [IntPtr]$Process.MainWindowHandle }catch{ return [IntPtr]::Zero }
}

function Get-YumCloseState {
    # 5.29.3 (Q-059): what a program does after it was asked to close. 'Closed'; 'Hung' = Windows gets no answer from it;
    # 'Asking' = its window is locked by a question of its own ("Save changes?"); 'Another' = that window closed and it has one
    # more; 'Hidden' = it only put its window away (many programs stay by the clock); 'NoWindow'; 'Open' = none of these.
    # Newer programs ask inside their window, which can't be seen from here: they are 'Open'.
    param([System.Diagnostics.Process]$Process,[IntPtr]$Window)
    try{ $Process.Refresh(); if($Process.HasExited){ return 'Closed' } }catch{}
    try{
        Add-YumCompiledType -TypeName 'YumCloseLook' -Source 'using System; using System.Runtime.InteropServices;
public static class YumCloseLook {
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr w);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr w);
    [DllImport("user32.dll")] public static extern bool IsWindowEnabled(IntPtr w);
    [DllImport("user32.dll")] public static extern bool IsHungAppWindow(IntPtr w);
}'
        $there=$Window -ne [IntPtr]::Zero -and [YumCloseLook]::IsWindow($Window); $free='Open'
        if(-not $there -or -not [YumCloseLook]::IsWindowVisible($Window)){
            $next=Get-YumProgramWindow -Process $Process
            if($next -eq [IntPtr]::Zero -or $next -eq $Window){ return $(if($there){'Hidden'}else{'NoWindow'}) }
            if($Window -ne [IntPtr]::Zero){ $free='Another' }; $Window=$next
        }
        if([YumCloseLook]::IsHungAppWindow($Window)){ return 'Hung' }
        if(-not [YumCloseLook]::IsWindowEnabled($Window)){ return 'Asking' }
        return $free
    }catch{}
    return 'Open'
}

function Wait-YumProgramClose {
    # Waits until the program has closed, has been asking for a second, or the time is over; returns the last state. YUMRAM's
    # own window keeps working meanwhile.
    param([System.Diagnostics.Process]$Process,[IntPtr]$Window,[double]$Seconds=6)
    $frame=New-Object System.Windows.Threading.DispatcherFrame
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(100)
    $t.Tag=@{Frame=$frame;Process=$Process;Window=$Window;End=[datetime]::UtcNow.AddSeconds($Seconds);Asking=$null;State='Open'}
    $t.Add_Tick({param($s,$e) $j=$s.Tag; $now=[datetime]::UtcNow
        try{ $j.State=Get-YumCloseState -Process $j.Process -Window $j.Window }catch{ $j.State='Open' }
        if($j.State -ne 'Asking'){ $j.Asking=$null }elseif($null -eq $j.Asking){ $j.Asking=$now }
        # A window is also locked for a moment while a program saves: only a question stays.
        if($j.State -eq 'Closed' -or $now -ge $j.End -or ($null -ne $j.Asking -and ($now-$j.Asking).TotalSeconds -ge 1)){ $s.Stop(); $j.Frame.Continue=$false }
    })
    $t.Start(); try{ [System.Windows.Threading.Dispatcher]::PushFrame($frame) }finally{ $t.Stop() }
    return [string]$t.Tag.State
}

function Get-YumEndTaskQuestion {
    # The second question of "Close program", for each state. It says what the program is doing before it offers force.
    param([string]$Name,[string]$State)
    $say=$(switch($State){
        'Asking'   { '{0} is asking you something, for example whether to save your work. Answer it in its own window first; that window may be behind this one.' }
        'Hung'     { '{0} isn''t responding. It may only be busy, for example with saving.' }
        'Another'  { 'One window of {0} has closed, but another one is still open. Look at that one first: it may be waiting for your answer, for example whether to save your work.' }
        'Hidden'   { '{0} put its window away and keeps running in the background. Many programs do that; look for its icon near the clock.' }
        'NoWindow' { '{0} is still running, but it has no window YUMRAM could ask to close.' }
        default    { '{0} is still open. It may be waiting for your answer, for example whether to save your work. Look at its own window first; it may be behind this one.' }
    })
    return (($say -f $Name)+"`n`nForce it to close anyway? Anything not saved in it is lost.")
}

function Show-YumEndTaskQuestion {
    # Yes / No, with No as the default: Enter pressed without reading never throws work away.
    param([string]$Text)
    return ([System.Windows.MessageBox]::Show($script:Yum.Window,$Text,'YUMRAM - Confirm Force End','YesNo','Warning','No') -eq [System.Windows.MessageBoxResult]::Yes)
}

function Complete-YumEndTask {
    # After the person agreed to close the program: ask it, wait, and offer force only with the reason why it is still there.
    param([System.Diagnostics.Process]$Process,[string]$Name)
    $window=[IntPtr]::Zero; try{ $window=$Process.MainWindowHandle }catch{}
    try{ [void]$Process.CloseMainWindow() }catch{}
    $state=Wait-YumProgramClose -Process $Process -Window $window -Seconds $(if($window -eq [IntPtr]::Zero){0.7}else{6})
    if($state -eq 'Closed'){ return [pscustomobject]@{Success=$true;Reason='Application closed normally'} }
    $force=Show-YumEndTaskQuestion -Text (Get-YumEndTaskQuestion -Name $Name -State $state)
    # The person may have answered the program meanwhile.
    try{ $Process.Refresh(); if($Process.HasExited){ return [pscustomobject]@{Success=$true;Reason='Application closed normally'} } }catch{}
    if(-not $force){ return [pscustomobject]@{Success=$false;Reason=$(if($state -in 'Asking','Open','Another'){'{0} is still open. It may be waiting for your answer in its own window.' -f $Name}else{'{0} is still running. YUMRAM left it alone.' -f $Name})} }
    $Process.Kill()
    return [pscustomobject]@{Success=$true;Reason='Process force-ended by user'}
}

function Invoke-YumEndTask {
    param([System.Diagnostics.Process]$Process)
    if($null -eq $Process){return [pscustomobject]@{Success=$false;Reason='No process selected'}}
    if($script:Yum['EndTaskBusy']){return [pscustomobject]@{Success=$false;Reason='YUMRAM is still waiting for the last program to close.'}}
    $script:Yum['EndTaskBusy']=$true
    try {
        $fg=Get-YumForegroundProcessId
        $game=Get-YumSnapshotCopy
        $gamePid=Get-YumGamePidToProtect -Snapshot $game
        if(Test-YumProtectedProcess -Process $Process -ForegroundPid $fg -GamePid $gamePid){return [pscustomobject]@{Success=$false;Reason='Protected by YUMRAM safety policy'}}
        $answer=[System.Windows.MessageBox]::Show($script:Yum.Window,("End {0}?`n`nYUMRAM asks it to close, the same as its own X. If it asks whether to save, answer it there." -f $Process.ProcessName),'YUMRAM - End Task','YesNo','Warning')
        if($answer -ne [System.Windows.MessageBoxResult]::Yes){return [pscustomobject]@{Success=$false;Reason='Cancelled'}}
        return (Complete-YumEndTask -Process $Process -Name $Process.ProcessName)
    } catch {
        Write-YumLogException -Context 'Manual end task failed' -Exception $_.Exception
        return [pscustomobject]@{Success=$false;Reason=$_.Exception.Message}
    } finally { $script:Yum['EndTaskBusy']=$false }
}

function ConvertTo-YumPlainHashtable {
    param($InputObject)
    if($null -eq $InputObject){ return $null }
    if($InputObject -is [System.Collections.IDictionary]){
        $result=@{}
        foreach($key in $InputObject.Keys){
            $value=$InputObject[$key]
            if($value -is [System.Collections.IDictionary]){$result[[string]$key]=ConvertTo-YumPlainHashtable $value}
            elseif($value -is [System.Collections.IEnumerable] -and -not ($value -is [string])){$result[[string]$key]=@($value)}
            else{$result[[string]$key]=$value}
        }
        return $result
    }
    return $InputObject
}

if (-not ('YumProcRow2' -as [type])) {
    Add-YumCompiledType -TypeName 'YumProcRow2' -Source @'
using System.ComponentModel;
public class YumProcRow2 : INotifyPropertyChanged {
    public event PropertyChangedEventHandler PropertyChanged;
    private void Set<T>(ref T field, T value, string name) {
        if (object.Equals(field, value)) return;
        field = value;
        var h = PropertyChanged; if (h != null) h(this, new PropertyChangedEventArgs(name));
    }
    private string _key, _name, _title, _sub, _memText, _kind, _yum, _path, _company, _desc;
    private double _mem, _bar, _cpu, _cpuBar; private int _count, _mainPid; private bool _prot; private string _cpuText, _cpuState;
    public double CpuPercent { get { return _cpu; } set { Set(ref _cpu, value, "CpuPercent"); } }
    public double CpuBar { get { return _cpuBar; } set { Set(ref _cpuBar, value, "CpuBar"); } }
    public string CpuText { get { return _cpuText; } set { Set(ref _cpuText, value, "CpuText"); } }
    public string CpuState { get { return _cpuState; } set { Set(ref _cpuState, value, "CpuState"); } }
    public string Key { get { return _key; } set { Set(ref _key, value, "Key"); } }
    public string Name { get { return _name; } set { Set(ref _name, value, "Name"); } }
    public string Title { get { return _title; } set { Set(ref _title, value, "Title"); } }
    public string SubTitle { get { return _sub; } set { Set(ref _sub, value, "SubTitle"); } }
    public double MemoryMB { get { return _mem; } set { Set(ref _mem, value, "MemoryMB"); } }
    public string MemoryText { get { return _memText; } set { Set(ref _memText, value, "MemoryText"); } }
    public double BarPercent { get { return _bar; } set { Set(ref _bar, value, "BarPercent"); } }
    public string Kind { get { return _kind; } set { Set(ref _kind, value, "Kind"); } }
    public string YumText { get { return _yum; } set { Set(ref _yum, value, "YumText"); } }
    public string Path { get { return _path; } set { Set(ref _path, value, "Path"); } }
    public string Company { get { return _company; } set { Set(ref _company, value, "Company"); } }
    public string Description { get { return _desc; } set { Set(ref _desc, value, "Description"); } }
    public int Count { get { return _count; } set { Set(ref _count, value, "Count"); } }
    public int MainPid { get { return _mainPid; } set { Set(ref _mainPid, value, "MainPid"); } }
    public bool Protected { get { return _prot; } set { Set(ref _prot, value, "Protected"); } }
}
'@
}

# 5.15.9 (lag work): What's running refreshed every 2 s in 0.2-0.6 s on the UI thread. Process.MainWindowHandle
# walks every desktop window for each process it is asked about (226 processes = 226 walks); this walks them once.
# Same rule .NET uses for a main window: visible and not owned by another window.
if (-not ('YumWindowPids' -as [type])) {
    Add-YumCompiledType -TypeName 'YumWindowPids' -Source @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices;
public static class YumWindowPids {
    delegate bool EnumProc(IntPtr h, IntPtr p);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr p);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint cmd);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    public static HashSet<int> WithMainWindow() {
        var set = new HashSet<int>();
        EnumWindows((h, p) => { if (IsWindowVisible(h) && GetWindow(h, 4) == IntPtr.Zero) { uint pid; GetWindowThreadProcessId(h, out pid); set.Add((int)pid); } return true; }, IntPtr.Zero);
        return set;
    }
}
'@
}

function Get-YumProcessPlace {
    # 5.29.3 (Q-113): the file of a running program and the row it belongs to. Programs share a row only when it is the same
    # file; Windows' own (System32 and SysWOW64) stay together. Read once per started program (number + start time).
    param([hashtable]$State,[System.Diagnostics.Process]$Process,[int64]$Started)
    if($null -eq $State['Places']){ $State['Places']=@{} }; if($null -eq $State['RowOf']){ $State['RowOf']=@{} }
    $seen=$State['Places'][$Process.Id]
    if($null -ne $seen -and $Started -ne 0 -and $seen.Started -eq $Started){ return $seen }
    $path=Get-YumProcessImagePath -Process $Process; $name=$Process.ProcessName.ToLowerInvariant(); $row=$name
    if($path){
        $file=$path.ToLowerInvariant(); $known=$State['RowOf'][$file]; $now=[datetime]::UtcNow
        if($null -eq $known){ $known=@{Row=$(if((Get-YumPartPlace -Path $path).Place -ne 'Windows'){$name+'|'+$file}else{$name});At=[datetime]::MinValue}; $State['RowOf'][$file]=$known }
        $row=$known.Row
        if(($now-$known.At).TotalSeconds -gt 1){ $known.At=$now; Update-YumProcessFile -State $State -File $file }
    }
    $seen=[pscustomobject]@{Started=$Started;Path=$path;Row=$row}
    $State['Places'][$Process.Id]=$seen
    return $seen
}

function Update-YumProcessFile {
    # The file may have been replaced since a program of that place was looked at: then what is known about it is forgotten.
    param([hashtable]$State,[string]$File)
    $old=$State.Meta[$File]; if($null -eq $old -and $null -ne $script:Yum['ProcessMetaCache']){ $old=$script:Yum['ProcessMetaCache'][$File] }
    if($null -eq $old){ return }
    $now=[int64]0; try{ $now=[IO.File]::GetLastWriteTimeUtc($File).Ticks }catch{}
    if($now -eq [int64]$old.Stamp){ return }
    $State.Meta.Remove($File); if($null -ne $State['Shown']){ $State['Shown'].Remove($File) }
    foreach($t in 'ProcessMetaCache','NameProofs','NotWindowsFiles'){ if($null -ne $script:Yum[$t]){ $script:Yum[$t].Remove($File) } }
}

function Get-YumProcessRecord {
    # What's on my PC's knowledge about exactly this file. By name alone only when either side has no path.
    param($State,[string]$Name,[string]$Path)
    if($Path -and $State.ContainsKey('IntelByPath') -and $State.IntelByPath.ContainsKey($Path.ToLowerInvariant())){ return $State.IntelByPath[$Path.ToLowerInvariant()] }
    $r=$State.IntelByName[$Name.ToLowerInvariant()]; if($null -eq $r){ return $null }
    $at=''; try{ $at=[string]$r.Path }catch{}
    if($Path -and $at){ return $null }
    return $r
}

function Get-YumProcessShown {
    # Get-YumNameShown, remembered while the page is open; an answer that is still open is asked for again.
    param($State,[string]$Name,[string]$Path)
    if(-not $Path){ return 'Yes' }
    if(-not $State.ContainsKey('Shown')){ $State.Shown=@{} }
    $key=$Path.ToLowerInvariant(); $have=[string]$State.Shown[$key]
    if($have -in 'Yes','No'){ return $have }
    $have=Get-YumNameShown -Name $Name -Path $Path
    $State.Shown[$key]=$have
    return $have
}

function Get-YumProcessMeta {
    # Path / description / company of a program, cached for the life of the window. 5.29.3 (Q-113): per file, not per name,
    # so a second program of the same name never gets the first one's details.
    param($State,[System.Diagnostics.Process]$Process,[string]$Path='')
    if(-not $Path){ $Path=Get-YumProcessImagePath -Process $Process }
    $key=$(if($Path){$Path}else{$Process.ProcessName}).ToLowerInvariant()
    if($State.Meta.ContainsKey($key)){return $State.Meta[$key]}
    # 5.16.1: details live for the whole session (filled in the background after start - Start-YumProcessMetaWarmup),
    # so opening What's running again does not read ~100 program files again.
    $shared=$script:Yum['ProcessMetaCache']
    if($null -ne $shared -and $shared.ContainsKey($key)){ $m=$shared[$key]; $State.Meta[$key]=$m; return $m }
    $desc='';$company='';$stamp=[int64]0
    if(-not [string]::IsNullOrWhiteSpace($Path)){
        try{$stamp=[IO.File]::GetLastWriteTimeUtc($Path).Ticks;$vi=[System.Diagnostics.FileVersionInfo]::GetVersionInfo($Path);$desc=[string]$vi.FileDescription;$company=[string]$vi.CompanyName}catch{}
    }
    $meta=[pscustomobject]@{Path=$Path;Description=$desc.Trim();Company=$company.Trim();Stamp=$stamp}
    $State.Meta[$key]=$meta
    try{ if($null -ne $shared){ $shared[$key]=$meta } }catch{}
    return $meta
}

function Start-YumProcessMetaWarmup {
    # 5.16.1 (first open of What's running measured ~0.8-1.1 s): reads path / description / company of every running
    # program once in a background runspace shortly after start. Plain .NET only; the UI copies finished entries.
    if($null -ne $script:Yum['ProcessMetaCache']){return}
    $cache=[hashtable]::Synchronized(@{})
    $script:Yum['ProcessMetaCache']=$cache
    if($null -eq $script:Yum['NameProofs']){ $script:Yum['NameProofs']=[hashtable]::Synchronized(@{}) }
    try{
        $ps=[powershell]::Create()
        [void]$ps.AddScript({
            param($C,$Proofs,[string[]]$Known,[string]$File)
            $names=@{}
            foreach($p in [System.Diagnostics.Process]::GetProcesses()){
                try{
                    $path='';$desc='';$company='';$stamp=[int64]0
                    try{$path=[string][YumRamProcActivity]::ImagePath($p.Id)}catch{}
                    if(-not $path){continue}
                    $k=$path.ToLowerInvariant(); if($C.ContainsKey($k)){continue}
                    try{$stamp=[IO.File]::GetLastWriteTimeUtc($path).Ticks;$vi=[System.Diagnostics.FileVersionInfo]::GetVersionInfo($path);$desc=[string]$vi.FileDescription;$company=[string]$vi.CompanyName}catch{}
                    $C[$k]=[pscustomobject]@{Path=$path;Description=$desc.Trim();Company=$company.Trim();Stamp=$stamp}
                    $names[$k]=$p.ProcessName.ToLowerInvariant()
                }catch{}
            }
            # 5.29.3 (Q-113): who signed the programs whose name says something and whose folder doesn't show it.
            . $File
            foreach($k in @($names.Keys)){ try{ $at=Get-YumPartPlace -Path $k; if(-not $at.Place -and ($at.InWindows -or $Known -contains $names[$k]) -and -not $Proofs.ContainsKey($k)){ $Proofs[$k]=Read-YumNameProof -Path $k } }catch{} }
        }).AddArgument($cache).AddArgument($script:Yum['NameProofs']).AddArgument([string[]]@($script:YumProcessGuide.Keys)).AddArgument($script:YumPartClaimsFile)
        $script:Yum['ProcessMetaWarmup']=@{Ps=$ps;Handle=$ps.BeginInvoke()}
    }catch{}
}

function Update-YumProcessRows {
    # Groups running processes by program (the same file, Get-YumProcessPlace), then updates the bound rows in place (add / update / remove /
    # reorder) so the list never flickers or loses the selection.
    param($State)
    $fg=Get-YumForegroundProcessId
    $snap=Get-YumSnapshotCopy
    $gamePid=Get-YumGamePidToProtect -Snapshot $snap
    $groups=@{}
    # 5.9: live CPU per program from processor-time deltas between refreshes (same method Task Manager uses).
    if(-not $State.ContainsKey('CpuLast')){$State.CpuLast=@{};$State.CpuLastAt=$null}
    $cpuNow=[datetime]::UtcNow;$cpuElapsed=if($null -eq $State.CpuLastAt){0.0}else{($cpuNow-[datetime]$State.CpuLastAt).TotalMilliseconds};$State.CpuLastAt=$cpuNow
    $cores=[math]::Max(1,[Environment]::ProcessorCount);$cpuNext=@{};$groupCpu=@{};$cpuTotal=0.0
    # 5.15.9: CPU time of every process in one call and main windows in one walk (was one OS call per process).
    $snapCpu=$null;try{$snapCpu=[YumProcTree]::Snapshot()}catch{}
    $winPids=$null;try{$winPids=[YumWindowPids]::WithMainWindow()}catch{}
    if(-not $State.ContainsKey('Places')){ $State.Places=@{} }; if(-not $State.ContainsKey('Shown')){ $State.Shown=@{} }; $places=$State.Places
    foreach($p in @(Get-Process -ErrorAction SilentlyContinue)){
        if($p.Id -eq 0){continue}
        $started=[int64]0; if($null -ne $snapCpu -and $snapCpu.ContainsKey($p.Id)){$started=[int64]$snapCpu[$p.Id].CreateTime}
        $seen=$places[$p.Id]; if($null -eq $seen -or $started -eq 0 -or $seen.Started -ne $started){ $seen=Get-YumProcessPlace -State $State -Process $p -Started $started }   # looked up here: this runs for every program every 2 s
        $k=$seen.Row
        if(-not $groups.ContainsKey($k)){$groups[$k]=New-Object System.Collections.Generic.List[System.Diagnostics.Process]}
        $groups[$k].Add($p)
        try{
            $ms=if($null -ne $snapCpu -and $snapCpu.ContainsKey($p.Id)){[double]$snapCpu[$p.Id].CpuMs}else{$p.TotalProcessorTime.TotalMilliseconds};$cpuNext[$p.Id]=$ms
            if($cpuElapsed -gt 0 -and $State.CpuLast.ContainsKey($p.Id)){$pct=[math]::Max(0.0,($ms-[double]$State.CpuLast[$p.Id])/($cpuElapsed*$cores)*100.0);$groupCpu[$k]=[double]$groupCpu[$k]+$pct;$cpuTotal+=$pct}
        }catch{}
    }
    $State.CpuLast=$cpuNext
    foreach($id in @($State.Places.Keys)){ if(-not $cpuNext.ContainsKey($id)){ $State.Places.Remove($id) } }   # programs that have closed
    $held=@{};try{foreach($r in @((Get-YumCpuBalanceState).Restrained.Values)){$held[([string]$r.Name).ToLowerInvariant()]=$true}}catch{}
    $growing=@{};try{$gw=(Get-YumCpuBalanceState)['Growing'];if($gw){foreach($gk in @($gw.Keys)){$growing[[string]$gk]=$gw[$gk]}}}catch{}
    $State.Growing=$growing
    $now=Get-Date
    $built=New-Object System.Collections.Generic.List[object]
    foreach($k in $groups.Keys){
        $list=$groups[$k]
        $total=[int64]0;$main=$null;$withWindow=$null;$isGame=$false
        foreach($p in $list){
            $total+=[int64]$p.WorkingSet64
            if($null -eq $main -or $p.WorkingSet64 -gt $main.WorkingSet64){$main=$p}
            if($null -eq $withWindow){ if($null -ne $winPids){ if($winPids.Contains($p.Id)){$withWindow=$p} } else { try{if($p.MainWindowHandle -ne [IntPtr]::Zero){$withWindow=$p}}catch{} } }
            if($gamePid -gt 0 -and $p.Id -eq $gamePid){$isGame=$true}
        }
        $mb=$total/1MB
        $cpuPct=[double]$groupCpu[$k]
        if($mb -lt 15 -and $cpuPct -lt 1.0){continue}   # small but busy programs still show up
        $rep=if($null -ne $withWindow){$withWindow}else{$main}
        $nameKey=$rep.ProcessName.ToLowerInvariant()
        $file=[string]$State.Places[$rep.Id].Path
        $meta=Get-YumProcessMeta -State $State -Process $rep -Path $file
        $shown=$(if($file){[string]$State.Shown[$file.ToLowerInvariant()]}else{'Yes'}); if($shown -notin 'Yes','No'){ $shown=Get-YumProcessShown -State $State -Name $rep.ProcessName -Path $file }
        # Protection is re-checked at most every 30 s per program (it can call into the classifier).
        $prot=$false
        $pc=$State.ProtectedCache[$k]
        if($null -ne $pc -and $pc.Shown -eq $shown -and ($now-$pc.At).TotalSeconds -lt 30){$prot=[bool]$pc.Value}
        else{try{$prot=[bool](Test-YumProtectedProcess -Process $rep -ForegroundPid $fg -GamePid $gamePid)}catch{};$State.ProtectedCache[$k]=[pscustomobject]@{At=$now;Value=$prot;Shown=$shown}}
        $record=Get-YumProcessRecord -State $State -Name $rep.ProcessName -Path $file
        $kind=Get-YumProcessKind -Name $rep.ProcessName -Path $meta.Path -Company $meta.Company -HasWindow:($null -ne $withWindow) -IsGame:$isGame -Record $record -Shown $shown
        if($kind -in @('Windows','Security')){$prot=$true}
        $title=if($shown -ne 'Yes'){$rep.ProcessName+'.exe'}elseif($script:YumProcessGuide.ContainsKey($nameKey)){[string]$script:YumProcessGuide[$nameKey][0]}elseif(-not [string]::IsNullOrWhiteSpace($meta.Description)){$meta.Description}else{$rep.ProcessName}
        $sub=$rep.ProcessName+'.exe'
        if($list.Count -gt 1){$sub+=('  •  {0} processes' -f $list.Count)}
        if($shown -ne 'Yes'){$sub+=$(if($shown -eq 'Ask'){'  •  being checked'}else{'  •  not confirmed to be what its name says'})}
        elseif(-not [string]::IsNullOrWhiteSpace($meta.Company)){$sub+=('  •  '+$meta.Company)}
        $built.Add([pscustomobject]@{Key=$k;Name=$rep.ProcessName;Title=$title;SubTitle=$sub;MB=$mb;Cpu=$cpuPct;Held=$held.ContainsKey($nameKey);NameKey=$nameKey;Shown=$shown;Kind=$kind;Protected=$prot;Path=$meta.Path;Company=$meta.Company;Description=$meta.Description;Count=$list.Count;MainPid=$rep.Id})
    }
    $sortCpu=([string]$State['SortBy'] -eq 'CPU')
    $ordered=if($sortCpu){@($built | Sort-Object @{Expression='Cpu';Descending=$true},@{Expression='MB';Descending=$true} | Select-Object -First 80)}else{@($built | Sort-Object MB -Descending | Select-Object -First 80)}
    $top=1.0;foreach($b in $built){if([double]$b.MB -gt $top){$top=[double]$b.MB}}
    $topCpu=5.0;foreach($b in $built){if([double]$b.Cpu -gt $topCpu){$topCpu=[double]$b.Cpu}}
    $existing=@{};foreach($row in @($State.Rows)){$existing[$row.Key]=$row}
    $keep=New-Object 'System.Collections.Generic.HashSet[string]'
    for($i=0;$i -lt $ordered.Count;$i++){
        $b=$ordered[$i];[void]$keep.Add($b.Key)
        $row=$existing[$b.Key]
        if($null -eq $row){$row=New-Object YumProcRow2;$row.Key=$b.Key;$State.Rows.Insert([math]::Min($i,$State.Rows.Count),$row)}
        $row.Name=$b.Name;$row.Title=$b.Title;$row.SubTitle=$b.SubTitle;$row.MemoryMB=[math]::Round($b.MB,1)
        $row.MemoryText=if($b.MB -ge 1024){'{0:N2} GB' -f ($b.MB/1024)}else{'{0:N0} MB' -f $b.MB}
        $row.BarPercent=[math]::Round(100.0*$b.MB/[math]::Max(1.0,$top),1)
        $row.CpuPercent=[math]::Round([double]$b.Cpu,1)
        $row.CpuText=if($cpuElapsed -le 0){'…'}elseif([double]$b.Cpu -lt 0.1){'0%'}elseif([double]$b.Cpu -lt 10){'{0:N1}%' -f [double]$b.Cpu}else{'{0:N0}%' -f [double]$b.Cpu}
        $row.CpuBar=[math]::Round(100.0*[double]$b.Cpu/$topCpu,1)
        $row.CpuState=if($b.Held){'Held back'}else{''}
        $row.Kind=$b.Kind;$row.Protected=$b.Protected;$row.YumText=if($b.Shown -in 'No','Unsure'){'Worth a look'}elseif($growing.ContainsKey($b.NameKey)){'Growing +{0:N1} GB' -f ([double]$growing[$b.NameKey].GrowthMB/1024)}elseif($b.Held){'CPU held back'}elseif($b.Protected){'—'}else{'Can free its RAM'}
        $row.Path=$b.Path;$row.Company=$b.Company;$row.Description=$b.Description;$row.Count=$b.Count;$row.MainPid=$b.MainPid
        $at=$State.Rows.IndexOf($row)
        if($at -ne $i -and $at -ge 0){$State.Rows.Move($at,$i)}
    }
    for($j=$State.Rows.Count-1;$j -ge 0;$j--){if(-not $keep.Contains($State.Rows[$j].Key)){$State.Rows.RemoveAt($j)}}
    # Summary cards.
    try{
        $m=Get-YumMemoryTelemetry
        if($m){
            $State.TotalRamGB=[double]$m.TotalGB
            $State.Ui.SumUsed.Text=('{0:N1} / {1:N0} GB' -f ([double]$m.TotalGB-[double]$m.AvailableGB),[double]$m.TotalGB)
            $State.Ui.SumAvailable.Text=('{0:N1} GB' -f [double]$m.AvailableGB)
        }
    }catch{}
    $State.Ui.SumPrograms.Text=('{0}' -f $built.Count)
    $bigRam=$null;$bigCpu=$null;foreach($b in $built){if($null -eq $bigRam -or $b.MB -gt $bigRam.MB){$bigRam=$b};if($null -eq $bigCpu -or $b.Cpu -gt $bigCpu.Cpu){$bigCpu=$b}}
    if($null -ne $bigRam){$State.Ui.SumBiggest.Text=('biggest: '+[string]$bigRam.Title)}
    try{
        if($cpuElapsed -gt 0){
            $State.Ui.SumCpu.Text=('{0:N0}%' -f [math]::Min(100,$cpuTotal))
            $State.Ui.SumCpuTop.Text=if($null -ne $bigCpu -and $bigCpu.Cpu -ge 0.5){'busiest: {0} ({1:N0}%)' -f $bigCpu.Title,$bigCpu.Cpu}else{'nothing busy'}
            $State.Ui.SumCpuBar.Value=[math]::Min(100,$cpuTotal)
            $State.Ui.SumCpuBar.Foreground=if($cpuTotal -ge 85){Get-YumBrush '#F87171'}elseif($cpuTotal -ge 60){Get-YumBrush '#FBBF24'}else{Get-YumBrush '#FF9ECD'}
        }
    }catch{}
    $State.Ui.Details.Text=('Updated {0:T}. Sorted by {1}. Programs using 15 MB or more, plus anything busy on the CPU.' -f (Get-Date),$(if($sortCpu){'CPU'}else{'RAM'}))
    Update-YumProcessExplanation -State $State
}

function Update-YumProcessVramText {
    # 5.15.2: how much graphics memory (VRAM) the selected program holds, on which chip, and what can be done.
    param([hashtable]$State,$Row)
    $u=$State.Ui; if($null -eq $u['ExplainVram']){return}
    $u.GpuSaver.Visibility='Collapsed'; $u.GpuSaverUndo.Visibility='Collapsed'
    $nm=([string]$Row.Name) -replace '\.exe$',''
    $mine=@(Get-YumVramUsers | Where-Object { $_.Name -ieq $nm -or ($Row.Path -and $_.Path -and $_.Path -ieq [string]$Row.Path) })
    $path=[string]$Row.Path
    $hybrid=Test-YumHybridGraphics
    $changed=($path -and (Test-YumGpuPreferenceChangedByYumram -ExePath $path))
    if($mine.Count -eq 0){
        $u.ExplainVram.Text='None worth mentioning right now (under 20 MB). Graphics memory is managed by Windows itself; no program can free another program''s VRAM.'
    } else {
        $parts=@($mine | Group-Object Adapter | ForEach-Object { '{0:N2} GB on {1}' -f ((($_.Group | Measure-Object MB -Sum).Sum)/1024),$_.Name })
        $onMain=@($mine | Where-Object { $_.OnMainGpu }).Count -gt 0
        $txt='Holding '+($parts -join ' and ')+'.'
        $where=Get-YumVramAdvice -Name $nm
        if($onMain -and $Row.Kind -notin @('Game','Windows','Security')){
            $txt+=' That is memory your games cannot use.'
            if($where){ $txt+=(' To free it: turn off hardware acceleration - {0} (then restart the program).' -f $where) }
            if($hybrid){ $txt+=' Or move it to the power-saving graphics chip below.' }
        } elseif($Row.Kind -eq 'Game'){ $txt+=' A game needs this - it is the point of the gaming chip.' }
        $u.ExplainVram.Text=$txt
        if($hybrid -and $onMain -and $path -and $Row.Kind -notin @('Game','Windows','Security') -and -not $changed){ $u.GpuSaver.Visibility='Visible' }
    }
    if($changed){ $u.GpuSaverUndo.Visibility='Visible'; $u.ExplainVram.Text+=' YUMRAM set this program to the power-saving chip (takes effect when it restarts).' }
}

function Update-YumProcessExplanation {
    param($State)
    $u=$State.Ui
    $row=$u.Items.SelectedItem
    if($null -eq $row){
        $u.ExplainTitle.Text='Click a program';$u.ExplainSub.Text=''
        $u.ExplainWhat.Text='Pick any program in the list and YUMRAM explains what it is, whether you can close it, and what YUMRAM does with it.'
        $u.ExplainBody.Visibility='Collapsed';$u.EndTask.IsEnabled=$false
        return
    }
    $record=Get-YumProcessRecord -State $State -Name ([string]$row.Name) -Path ([string]$row.Path)
    $shown=Get-YumProcessShown -State $State -Name ([string]$row.Name) -Path ([string]$row.Path)
    $x=Get-YumProcessExplanation -Name $row.Name -Description $row.Description -Company $row.Company -Path $row.Path -Kind $row.Kind -Protected $row.Protected -MemoryMB $row.MemoryMB -Count $row.Count -TotalRamGB ([double]$State.TotalRamGB) -Record $record -Shown $shown
    $u.ExplainTitle.Text=$x.Title
    $u.ExplainSub.Text=('{0}  •  {1}' -f $row.Kind,$row.SubTitle)
    $u.ExplainWhat.Text=$x.What
    # 5.15.2: say what it is for (which device / feature), not only what it is.
    if($shown -eq 'Yes'){ try{
        $pp=Get-YumPurpose -Name ([string]$row.Name) -Path ([string]$row.Path) -Publisher ([string]$row.Company) -Description ([string]$row.Description) -PartOfWindows:([string]$row.Kind -eq 'Windows')
        $guided=$script:YumProcessGuide.ContainsKey(([string]$row.Name).ToLowerInvariant())
        if(-not $guided -and $pp.What -and $pp.What -ne $x.Title){ $u.ExplainWhat.Text=('{0} {1}' -f $pp.What,$x.What) }
        if($pp.UsedFor -and $u.ExplainWhat.Text -notmatch 'Used for:'){ $u.ExplainWhat.Text+=(' Used for: {0}.' -f $pp.UsedFor) }
    }catch{} }
    $u.ExplainMemory.Text=$x.Memory
    try{ if($State.ContainsKey('Growing') -and $State.Growing.ContainsKey(([string]$row.Name).ToLowerInvariant())){ $gr=$State.Growing[([string]$row.Name).ToLowerInvariant()]; $u.ExplainMemory.Text+=(' It has grown from {0:N1} GB to {1:N1} GB in the last {2} minutes and keeps growing - that usually means a memory leak. Closing and reopening it gives the memory back.' -f ([double]$gr.FromMB/1024),([double]$gr.ToMB/1024),[int]$gr.Minutes) } }catch{}
    if($null -ne $u['ExplainCpu']){
        $c=[double]$row.CpuPercent
        $u.ExplainCpu.Text=if($row.CpuState -eq 'Held back'){'Busy: {0} of your whole CPU. CPU balance is letting the app you are using go first until it calms down; it still gets plenty of CPU.' -f $row.CpuText}
            elseif($c -ge 25){'Very busy: {0} of your whole CPU right now. If your PC feels slow, this is a likely reason.' -f $row.CpuText}
            elseif($c -ge 5){'Working: {0} of your whole CPU right now.' -f $row.CpuText}
            elseif($c -ge 0.5){'A little: {0} of your whole CPU.' -f $row.CpuText}
            else{'Resting - it is not using the CPU right now.'}
    }
    try{ $proof=Get-YumNameProof -Path ([string]$row.Path); $is=($null -ne $proof -and (Test-YumFileIdentified -Path ([string]$row.Path) -Status ([string]$proof.Status)))   # read in the background; $null = not yet
        $adv=Get-YumKindAdvice -Kind ([string]$row.Kind) -Name ([string]$row.Name) -Path ([string]$row.Path) -Company ([string]$row.Company) -Signed $is -NotSigned ($null -ne $proof -and [string]$proof.Status -ne 'Failed' -and -not $is) -Signer $(if($null -ne $proof){[string]$proof.By}else{''}) -Unread ($null -ne $proof -and [string]$proof.Status -eq 'Failed'); $u.ExplainAdviceLabel.Text=$adv.Label; $u.ExplainAdviceLabel.Foreground=Get-YumBrush $adv.Color; $u.ExplainAdviceBadge.BorderBrush=Get-YumBrush $adv.Color }catch{}   # 5.15.2
    $u.ExplainSafe.Text=$x.Safe
    try{ Update-YumProcessVramText -State $State -Row $row }catch{}   # 5.15.2: graphics memory + power-saving chip
    $u.ExplainYum.Text=$x.Yumram
    $u.ExplainPath.Text=if([string]::IsNullOrWhiteSpace($row.Path)){'Windows doesn''t say where this program is, not even to YUMRAM. That is normal for its own protected parts. YUMRAM goes by its name here.'}else{$row.Path}
    $u.OpenLocation.IsEnabled=-not [string]::IsNullOrWhiteSpace($row.Path)
    try{$nm=[string]$row.Name;$u.RuleNeverTrim.IsChecked=(@(@($script:Yum.Config['ProtectedProcesses']) | Where-Object { ([string]$_ -replace '\.exe$','') -ieq $nm }).Count -gt 0);$u.RuleNeverHold.IsChecked=(@(@($script:Yum.Config['CpuBalanceExclusions']) | Where-Object { ([string]$_ -replace '\.exe$','') -ieq $nm }).Count -gt 0);$isWin=($row.Kind -in @('Windows','Security'));$u.RuleNeverTrim.IsEnabled=-not $isWin;$u.RuleNeverHold.IsEnabled=-not $isWin}catch{}
    $u.ExplainBody.Visibility='Visible'
    $u.EndTask.IsEnabled=-not $row.Protected
}

function Show-YumTopProcesses {
    try {
        $path=Join-Path $script:Yum.Root 'UI\Xaml\TopProcesses.xaml'
        [xml]$xaml=Read-YumXamlText -Path $path
        $reader=New-Object System.Xml.XmlNodeReader $xaml
        $window=[Windows.Markup.XamlReader]::Load($reader)
        $ui=@{}
        foreach($n in 'Items','Details','Refresh','Pause','LiveText','EndTask','Close','SumUsed','SumAvailable','SumPrograms','SumBiggest','ExplainTitle','ExplainSub','ExplainWhat','ExplainBody','ExplainMemory','ExplainSafe','ExplainYum','ExplainPath','OpenLocation','SumCpu','SumCpuTop','SumCpuBar','SortRam','SortCpu','ExplainCpu','RuleNeverTrim','RuleNeverHold','ExplainAdviceBadge','ExplainAdviceLabel','ExplainVram','GpuSaver','GpuSaverUndo'){$ui[$n]=$window.FindName($n);if($null -eq $ui[$n]){throw "Top processes control missing: $n"}}
        $rows=New-Object 'System.Collections.ObjectModel.ObservableCollection[object]'
        $ui.Items.ItemsSource=$rows
        # Intelligence knowledge by program name (used for kinds and explanations).
        $intel=@{};$intelPath=@{}
        try{
            Wait-YumIntelligenceDbPreload; if($null -eq $script:Yum.IntelligenceDb -and (Get-Command Load-YumIntelligenceDb -ErrorAction SilentlyContinue)){$script:Yum.IntelligenceDb=Load-YumIntelligenceDb}
            if($null -ne $script:Yum.IntelligenceDb){foreach($rec in @($script:Yum.IntelligenceDb.Values)){try{$n=([string]$rec.Name).ToLowerInvariant();if($n -and -not $intel.ContainsKey($n)){$intel[$n]=$rec};$f=([string]$rec.Path).ToLowerInvariant();if($f -and -not $intelPath.ContainsKey($f)){$intelPath[$f]=$rec}}catch{}}}
        }catch{}
        $state=@{Window=$window;Ui=$ui;Rows=$rows;Meta=@{};ProtectedCache=@{};IntelByName=$intel;IntelByPath=$intelPath;TotalRamGB=0.0;Paused=$false}
        $window.Tag=$state
        $timer=New-Object System.Windows.Threading.DispatcherTimer
        $timer.Interval=[TimeSpan]::FromSeconds(2)
        $timer.Tag=$state
        $timer.Add_Tick({param($s,$e)try{if(-not $s.Tag.Paused){Update-YumProcessRows -State $s.Tag}}catch{Write-YumLogException -Context 'Top processes live update failed' -Exception $_.Exception}})
        $state.Timer=$timer
        foreach($c in 'Pause','EndTask','Close','OpenLocation','Items','SortRam','SortCpu','RuleNeverTrim','RuleNeverHold','GpuSaver','GpuSaverUndo'){$ui[$c].Tag=$state}
        foreach($b in 'GpuSaver','GpuSaverUndo'){
            $ui[$b].Add_Click({param($s,$e)
                try{ $st=$s.Tag; $row=$st.Ui.Items.SelectedItem; if($null -eq $row){return}
                     $r=Set-YumGpuPreference -ExePath ([string]$row.Path) -Undo:($s.Name -eq 'GpuSaverUndo')
                     try{ Show-YumToast -Kind $(if($r.Success){'Ok'}else{'Warn'}) -Text ([string]$r.Reason) }catch{}
                     Update-YumProcessVramText -State $st -Row $row }catch{ Write-YumLogException -Context 'Graphics preference change failed' -Exception $_.Exception } })
        }
        # 5.12: per-program rules (Never trim -> ProtectedProcesses; Never hold back -> CpuBalanceExclusions).
        $ruleClick={param($s,$e)$st=$s.Tag;$row=$st.Ui.Items.SelectedItem;if($null -eq $row){return};$key=if($s.Name -eq 'RuleNeverTrim'){'ProtectedProcesses'}else{'CpuBalanceExclusions'};$name=[string]$row.Name;$list=New-Object System.Collections.Generic.List[string];foreach($x in @($script:Yum.Config[$key])){if($x -and ([string]$x -replace '\.exe$','') -ine $name){$list.Add([string]$x)}};if([bool]$s.IsChecked){$list.Add($name)};Update-YumConfigValue -Name $key -Value ([string[]]$list.ToArray());$st.ProtectedCache=@{};$st.Ui.Details.Text=if([bool]$s.IsChecked){'Saved: '+$name+$(if($key -eq 'ProtectedProcesses'){' will never be trimmed.'}else{' will never be held back.'})}else{'Saved: rule removed for '+$name+'.'};try{Write-YumLog ('Rule: {0} {1} {2}.' -f $name,$(if([bool]$s.IsChecked){'added to'}else{'removed from'}),$key)}catch{}}
        $ui.RuleNeverTrim.Add_Click($ruleClick);$ui.RuleNeverHold.Add_Click($ruleClick)
        $state.SortBy='RAM'
        $sortClick={param($s,$e)$st=$s.Tag;$st.SortBy=if($s.Name -eq 'SortCpu'){'CPU'}else{'RAM'};$st.Ui.SortRam.Tag=$st;$st.Ui.SortCpu.Tag=$st;$st.Ui.SortRam.FontWeight=if($st.SortBy -eq 'RAM'){'SemiBold'}else{'Normal'};$st.Ui.SortCpu.FontWeight=if($st.SortBy -eq 'CPU'){'SemiBold'}else{'Normal'};$st.Ui.SortRam.Opacity=if($st.SortBy -eq 'RAM'){1.0}else{0.6};$st.Ui.SortCpu.Opacity=if($st.SortBy -eq 'CPU'){1.0}else{0.6};try{Update-YumProcessRows -State $st}catch{}}
        $ui.SortRam.Add_Click($sortClick);$ui.SortCpu.Add_Click($sortClick);$ui.SortCpu.Opacity=0.6
        $ui.Items.Add_SelectionChanged({param($s,$e)try{Update-YumProcessExplanation -State $s.Tag}catch{}})
        $ui.Pause.Add_Click({param($s,$e)
            $st=$s.Tag;$st.Paused=-not $st.Paused
            $s.Content=if($st.Paused){'Resume'}else{'Pause'}
            $st.Ui.LiveText.Text=if($st.Paused){' PAUSED'}else{'● LIVE'}
            if(-not $st.Paused){try{Update-YumProcessRows -State $st}catch{}}
        })
        $ui.OpenLocation.Add_Click({param($s,$e)try{$row=$s.Tag.Ui.Items.SelectedItem;if($null -ne $row -and -not [string]::IsNullOrWhiteSpace($row.Path) -and (Test-Path -LiteralPath $row.Path)){Start-Process -FilePath 'explorer.exe' -ArgumentList ('/select,"{0}"' -f $row.Path)}}catch{Write-YumLogException -Context 'Open file location failed' -Exception $_.Exception}})
        $ui.EndTask.Add_Click({param($s,$e)
            $st=$s.Tag;$row=$st.Ui.Items.SelectedItem
            if($null -eq $row){$st.Ui.Details.Text='Select a program first.';return}
            $proc=$null;try{$proc=Get-Process -Id $row.MainPid -ErrorAction Stop}catch{$st.Ui.Details.Text='That program has already closed.';return}
            $r=Invoke-YumEndTask -Process $proc
            $st.Ui.Details.Text=$r.Reason
            try{Update-YumProcessRows -State $st}catch{}
        })
        $ui.Close.Add_Click({param($s,$e)$s.Tag.Window.Close()})
        $window.Add_Closed({param($s,$e)try{$s.Tag.Timer.Stop()}catch{}})
        Update-YumProcessRows -State $state
        $timer.Start()
        if(-not (Enter-YumPage -Key 'Processes' -Window $window)){
            $window.Owner=$script:Yum.Window
            [void]$window.ShowDialog()
        }
    } catch { Write-YumLogException -Context 'Top processes dialog failed' -Exception $_.Exception; [void](Show-YumProblem -Heading 'The list of running programs couldn''t open.' -Message 'Nothing was changed.' -ErrorInfo $_ -Context 'What''s running window' -ActionText 'Try again' -OnAction { Show-YumTopProcesses }) }   # 5.28.9 (TODO 174)
}

function Get-YumSettingLabel {
    # 5.27.8: the box's own name (tab: label) for messages, instead of the config key.
    param([string]$Key)
    $m=@{MinimumAvailableGB='Memory: Memory goal (GB)';TargetHysteresisGB='Advanced: Extra margin above the goal (GB)';MinimumCleanIntervalSeconds='Advanced: Minimum time between cleanups (s)';ProcessCooldownSeconds='Advanced: Rest time for each program (s)';TelemetryIntervalSeconds='Advanced: RAM and CPU (seconds)';GPUIntervalSeconds='Advanced: GPU (seconds)';GameDetectionIntervalSeconds='Advanced: Game detection (seconds)';SafePressurePercent='Advanced: Safe - starts at % RAM used';BalancedPressurePercent='Advanced: Balanced - starts at % RAM used';AggressivePressurePercent='Advanced: Aggressive - starts at % RAM used';SafeProcessesPerPass='Advanced: Safe - programs per round';BalancedProcessesPerPass='Advanced: Balanced - programs per round';AggressiveProcessesPerPass='Advanced: Aggressive - programs per round';ScannerMaxItems='Advanced: Most items per kind'}
    if($m.Contains($Key)){ return [string]$m[$Key] }; return $Key
}

function Get-YumSettingsSnapshot {
    # 5.27.8: every box, tick and choice as one string, to tell whether something changed since it was opened / applied.
    param([hashtable]$Ui)
    $parts=foreach($k in @($Ui.Keys | Sort-Object)){ $c=$Ui[$k]
        if($c -is [System.Windows.Controls.TextBox]){ '{0}={1}' -f $k,$c.Text }
        elseif($c -is [System.Windows.Controls.CheckBox]){ '{0}={1}' -f $k,$c.IsChecked }
        elseif($c -is [System.Windows.Controls.ComboBox]){ '{0}={1}' -f $k,$c.SelectedIndex }
        elseif($c -is [System.Windows.Controls.ListBox]){ '{0}={1}' -f $k,$(if($null -ne $c.SelectedItem){[string]$c.SelectedItem.Name}else{''}) } }   # 5.28.7: the theme cards
    @($parts) -join '|'
}

function Initialize-YumGamePowerSettings {
    # 5.28.4 (GitHub #27): Settings > CPU and gaming - the installed Windows power plans to pick from, and what is in use now.
    param([hashtable]$Ui)
    if($null -eq $Ui['GamePowerMode']){ return }
    $cfg=$script:Yum.Config
    $plans=@(Get-YumPowerPlans)
    $pick=[string]$cfg['GamePowerPlan']; if(-not $pick -or -not @($plans | Where-Object { $_.Guid -eq $pick }).Count){ $pick=Get-YumSuggestedGamePowerPlan -Plans $plans }
    $bat=[string]$cfg['GamePowerPlanBattery']
    $Ui.GamePowerPlan.Items.Clear(); $Ui.GamePowerPlanBattery.Items.Clear()
    $none=New-Object System.Windows.Controls.ComboBoxItem; $none.Content='Do not change on battery (recommended)'; $none.Tag=''; [void]$Ui.GamePowerPlanBattery.Items.Add($none); $Ui.GamePowerPlanBattery.SelectedIndex=0
    foreach($p in $plans){
        $label=[string]$p.Name+$(if($p.Active){' (in use now)'}else{''})
        $a=New-Object System.Windows.Controls.ComboBoxItem; $a.Content=$label; $a.Tag=[string]$p.Guid; [void]$Ui.GamePowerPlan.Items.Add($a); if($p.Guid -eq $pick){ $Ui.GamePowerPlan.SelectedItem=$a }
        $b=New-Object System.Windows.Controls.ComboBoxItem; $b.Content=$label; $b.Tag=[string]$p.Guid; [void]$Ui.GamePowerPlanBattery.Items.Add($b); if($bat -and $p.Guid -eq $bat){ $Ui.GamePowerPlanBattery.SelectedItem=$b }
    }
    if($null -eq $Ui.GamePowerPlan.SelectedItem -and $Ui.GamePowerPlan.Items.Count){ $Ui.GamePowerPlan.SelectedIndex=0 }
    $Ui.GamePowerMode.IsChecked=[bool]$cfg['GamePowerMode']
    try{ if((Get-YumDeviceKind) -ne 'Laptop' -and -not $bat){ $Ui.GamePowerBatteryRow.Visibility='Collapsed' } }catch{}
    $active=@($plans | Where-Object Active | Select-Object -First 1)
    $now=if($active.Count){ 'In use now: "{0}".' -f $active[0].Name }else{ '' }
    if($plans.Count -lt 2){
        # Many newer PCs only have Balanced: there is nothing to switch to, and YUMRAM does not create plans.
        $now=('This PC has only one Windows power plan ("{0}"), so there is nothing to switch to. Windows'' own Power mode (Settings > System > Power) can be set to Best performance instead.' -f $(if($active.Count){$active[0].Name}else{'Balanced'}))
        if(-not [bool]$cfg['GamePowerMode']){ $Ui.GamePowerMode.IsEnabled=$false }
    }
    try{ $st=Get-YumGamePowerState; if([bool]$st.Owned){ $now+=(' YUMRAM switched to "{0}" for the game; "{1}" comes back when it closes.' -f (Get-YumPowerPlanName ([string]$st.Applied)),(Get-YumPowerPlanName ([string]$st.Previous))) } elseif([string]$st.Note){ $now+=(' Last: {0}' -f [string]$st.Note) } }catch{}
    $Ui.GamePowerNow.Text=$now.Trim()
}

function Get-YumSettingsPageOf {
    # The settings page (TabItem) a control sits on, or $null.
    param($Element)
    $p=$Element
    while($null -ne $p){ if($p -is [System.Windows.Controls.TabItem]){ return $p }; $p=[System.Windows.LogicalTreeHelper]::GetParent($p) }
    return $null
}

function Test-YumSettingsShown {
    # $false when the control or a parent is collapsed (hidden settings never show up in search).
    param($Element)
    $p=$Element
    while($null -ne $p -and -not ($p -is [System.Windows.Controls.TabItem])){ if($p -is [System.Windows.UIElement] -and $p.Visibility -ne 'Visible'){ return $false }; $p=[System.Windows.LogicalTreeHelper]::GetParent($p) }
    return $true
}

function Get-YumSettingsSearchIndex {
    # 5.28.4 (GitHub #23): every setting a person can see, with its page and explanation, for Settings search.
    param($Pages)
    $out=New-Object System.Collections.Generic.List[object]
    $i=0
    foreach($tab in @($Pages.Items)){
        $page=[string]$tab.Header; $stack=New-Object System.Collections.Stack; $stack.Push($tab.Content)
        $group=''
        $all=New-Object System.Collections.Generic.List[object]
        # Depth-first in document order.
        $walk={ param($n) if($null -eq $n){ return }; [void]$all.Add($n); foreach($c in @([System.Windows.LogicalTreeHelper]::GetChildren($n))){ if($c -is [System.Windows.DependencyObject]){ & $walk $c } } }
        & $walk $tab.Content
        foreach($n in $all){
            if(-not (Test-YumSettingsShown $n)){ continue }
            $name=''; $text=''; $target=$n
            if($n -is [System.Windows.Controls.CheckBox] -and $n.Content -is [string]){ $name=[string]$n.Content; $text=$name+' '+[string]$n.ToolTip
                # The explanation line right under a tick box counts too ("bing" finds online research).
                $par=[System.Windows.LogicalTreeHelper]::GetParent($n); if($par -is [System.Windows.Controls.Panel]){ $k=$par.Children.IndexOf($n); if($k -ge 0 -and $k+1 -lt $par.Children.Count -and $par.Children[$k+1] -is [System.Windows.Controls.TextBlock]){ $text+=' '+[string]$par.Children[$k+1].Text } } }
            elseif($n -is [System.Windows.Controls.Button] -and $n.Content -is [string] -and $n.Name -notin 'Apply','Close','Reset'){ $name=([string]$n.Content).TrimEnd([char]0x2026); $text=$name+' '+[string]$n.ToolTip }
            elseif($n -is [System.Windows.Controls.TextBlock] -and $null -ne $n.Style -and $n.Style -eq $tab.TryFindResource('GroupTitle')){ $group=[string]$n.Text; continue }
            elseif($n -is [System.Windows.Controls.TextBlock] -and $null -ne $n.Style -and $n.Style -eq $tab.TryFindResource('RowLabel')){
                $name=[string]$n.Text; $text=$name
                $par=[System.Windows.LogicalTreeHelper]::GetParent($n)
                if($par -is [System.Windows.Controls.Panel]){ foreach($c in $par.Children){ if($c -is [System.Windows.Controls.TextBlock] -and $c -ne $n){ $text+=' '+[string]$c.Text } }; $g=[System.Windows.LogicalTreeHelper]::GetParent($par); if($g -is [System.Windows.Controls.Grid]){ $target=$g } }
            }
            if(-not $name){ continue }
            [void]$out.Add([pscustomobject]@{Name=$name;Page=$(if($group){'{0} > {1}' -f $page,$group}else{$page});Index=$i;Target=$target;Hay=(($name+' '+$text+' '+$group+' '+$page).ToLowerInvariant())})
        }
        $i++
    }
    return $out.ToArray()
}

function Show-YumSettingsTarget {
    # Opens the page of a setting, scrolls it into view and puts the keyboard focus on it.
    param($Shell,$Entry)
    $Shell.Nav.SelectedIndex=[int]$Entry.Index
    $t=$Entry.Target
    [void]$Shell.Pages.Dispatcher.BeginInvoke([Action]{
        try{
            $t.BringIntoView()
            $f=$t; if($f -is [System.Windows.Controls.Grid]){ foreach($c in $f.Children){ if($c -is [System.Windows.Controls.Control] -and $c.Focusable){ $f=$c } } }
            if($f -is [System.Windows.Controls.Control]){ [void]$f.Focus() }
        }catch{}
    }.GetNewClosure(),[System.Windows.Threading.DispatcherPriority]::Background)
}

function Update-YumSettingsUnsaved {
    param($State)
    try{
        $changed=((Get-YumSettingsSnapshot -Ui $State.Ui) -ne [string]$State.Snapshot)
        $State.Shell.Unsaved.Visibility=$(if($changed){'Visible'}else{'Collapsed'})
        if($null -ne $State.Shell.PrivacyUpdates){ $State.Shell.PrivacyUpdates.Text=('Update checks are {0} - set under General > Updates.' -f $(if([bool]$State.Ui.UpdateCheckEnabled.IsChecked){'on'}else{'off'})) }
    }catch{}
}

function Initialize-YumSettingsShell {
    # 5.28.4 (GitHub #23): the category list, search, "unsaved changes" and the privacy-page buttons.
    param($Window,$State)
    $sh=@{}; foreach($n in 'Pages','Nav','SettingsSearch','SettingsSearchHint','SearchResults','SearchNone','UnsavedNote','PrivacyUpdates','GoUpdates','PrivacyDetails','OpenDataFolder'){ $sh[$n]=$Window.FindName($n) }
    $sh.Unsaved=$sh.UnsavedNote
    $State.Shell=$sh
    if($null -eq $sh.Pages -or $null -eq $sh.Nav){ return }
    $sh.Nav.Tag=$sh
    $sh.Nav.Add_SelectionChanged({param($s,$e) try{ $it=$s.SelectedItem; if($null -ne $it){ $s.Tag.Pages.SelectedIndex=[int]$it.Tag; $script:Yum['SettingsPage']=[int]$it.Tag } }catch{} })
    $last=0; try{ if($null -ne $script:Yum['SettingsPage']){ $last=[int]$script:Yum['SettingsPage'] } }catch{}
    if($last -lt 0 -or $last -ge $sh.Nav.Items.Count){ $last=0 }
    $sh.Nav.SelectedIndex=$last; $sh.Pages.SelectedIndex=$last
    $sh.Index=@(Get-YumSettingsSearchIndex -Pages $sh.Pages)
    $sh.SettingsSearch.Tag=$sh
    $sh.SettingsSearch.Add_TextChanged({param($s,$e) try{
        $x=$s.Tag; $q=([string]$s.Text).Trim().ToLowerInvariant()
        $x.SettingsSearchHint.Visibility=$(if($s.Text){'Collapsed'}else{'Visible'})
        if(-not $q){ $x.Nav.Visibility='Visible'; $x.SearchResults.Visibility='Collapsed'; $x.SearchNone.Visibility='Collapsed'; return }
        $words=@($q -split '\s+' | Where-Object { $_ })
        $hits=@($x.Index | Where-Object { $h=$_.Hay; @($words | Where-Object { -not $h.Contains($_) }).Count -eq 0 })
        $hits=@(@($hits | Where-Object { $_.Name.ToLowerInvariant().Contains($q) })+@($hits | Where-Object { -not $_.Name.ToLowerInvariant().Contains($q) }))   # name matches first
        $x.SearchResults.ItemsSource=$hits
        $x.Nav.Visibility='Collapsed'; $x.SearchResults.Visibility=$(if($hits.Count){'Visible'}else{'Collapsed'}); $x.SearchNone.Visibility=$(if($hits.Count){'Collapsed'}else{'Visible'})
    }catch{} })
    $sh.SettingsSearch.Add_KeyDown({param($s,$e) try{ $x=$s.Tag; if($e.Key -eq 'Escape'){ $s.Text=''; $e.Handled=$true } elseif($e.Key -eq 'Down' -and $x.SearchResults.Items.Count){ $x.SearchResults.SelectedIndex=0; [void]$x.SearchResults.Focus(); $e.Handled=$true } elseif($e.Key -eq 'Return' -and $x.SearchResults.Items.Count){ Show-YumSettingsTarget -Shell $x -Entry $x.SearchResults.Items[0]; $e.Handled=$true } }catch{} })
    $sh.SearchResults.Tag=$sh
    $sh.SearchResults.Add_MouseLeftButtonUp({param($s,$e) try{ if($null -ne $s.SelectedItem){ Show-YumSettingsTarget -Shell $s.Tag -Entry $s.SelectedItem } }catch{} })
    $sh.SearchResults.Add_KeyDown({param($s,$e) try{ if($e.Key -eq 'Return' -and $null -ne $s.SelectedItem){ Show-YumSettingsTarget -Shell $s.Tag -Entry $s.SelectedItem; $e.Handled=$true } }catch{} })
    # Unsaved changes: every box, tick and choice updates the marker.
    foreach($c in @($State.Ui.Values)){
        if($c -is [System.Windows.Controls.TextBox]){ $c.Add_TextChanged({param($s,$e) Update-YumSettingsUnsaved -State $script:Yum['SettingsState'] }) }
        elseif($c -is [System.Windows.Controls.CheckBox]){ $c.Add_Click({param($s,$e) Update-YumSettingsUnsaved -State $script:Yum['SettingsState'] }) }
        elseif($c -is [System.Windows.Controls.ComboBox]){ $c.Add_SelectionChanged({param($s,$e) Update-YumSettingsUnsaved -State $script:Yum['SettingsState'] }) }
    }
    $script:Yum['SettingsState']=$State
    if($null -ne $sh.GoUpdates){ $sh.GoUpdates.Tag=$sh; $sh.GoUpdates.Add_Click({param($s,$e) try{ $x=$s.Tag; $hit=@($x.Index | Where-Object { $_.Target.Name -eq 'UpdateCheckEnabled' } | Select-Object -First 1); if($hit.Count){ Show-YumSettingsTarget -Shell $x -Entry $hit[0] } }catch{} }) }
    if($null -ne $sh.PrivacyDetails){ $sh.PrivacyDetails.Add_Click({ try{ Start-Process 'https://bmjsoftware.github.io/privacy.html' }catch{} }) }
    if($null -ne $sh.OpenDataFolder){ $sh.OpenDataFolder.Add_Click({ try{ Start-Process -FilePath 'explorer.exe' -ArgumentList ('"{0}"' -f [string]$script:Yum.ConfigDirectory) }catch{} }) }
    Update-YumSettingsUnsaved -State $State
}

# The boxes with a number in Settings, and the setting each one shows.
$script:YumSettingsBoxes=[ordered]@{MinimumAvailable='MinimumAvailableGB';CleanupTarget='CleanupTargetAvailableGB';Hysteresis='TargetHysteresisGB';CleanInterval='MinimumCleanIntervalSeconds';ProcessCooldown='ProcessCooldownSeconds';TelemetryInterval='TelemetryIntervalSeconds';GpuInterval='GPUIntervalSeconds';GameInterval='GameDetectionIntervalSeconds';SafePressure='SafePressurePercent';BalancedPressure='BalancedPressurePercent';AggressivePressure='AggressivePressurePercent';SafePass='SafeProcessesPerPass';BalancedPass='BalancedProcessesPerPass';AggressivePass='AggressiveProcessesPerPass';ScannerMaxItems='ScannerMaxItems'}
# The switches whose box simply shows a setting.
$script:YumSettingsSwitches=@('AutoDetectGames','ProtectGame','AutoCleanOnGameStart','GameStandbyGuard','StartMonitoringAutomatically','EnableSystemScanner','EnableOnlineResearch','ShowTrayIcon','MinimizeToTray','CloseToBackground','MiniBarOnMinimize','UpdateCheckEnabled','UpdateAutoInstall','UpdatesAutoCheck','GlobalHotkeyEnabled','CpuBalanceEnabled','CpuCareStrongOnBattery','CpuCareAdaptive','CommunityShareResults','GamePowerMode')

function Set-YumSettingsDefaults {
    # Reset: fills the boxes with the values YUMRAM comes with, read from Config\default-config.json. 5.29.3 (Q-038): they were
    # typed in a second time here, and that copy turned "Look up unknown programs online" on although it comes switched off.
    # Not touched: theme, administrator choice, "Start YUMRAM when I sign in". Nothing is saved until Apply.
    param($Ui,$Defaults=(New-YumConfigFromDefaults))
    $u=$Ui; $d=$Defaults
    foreach($k in $script:YumSettingsBoxes.Keys){ $u[$k].Text=[string]$d[$script:YumSettingsBoxes[$k]] }
    foreach($k in $script:YumSettingsSwitches){ if($null -ne $u[$k]){ $u[$k].IsChecked=[bool]$d[$k] } }
    $u.EnableOptionalBackground.IsChecked=([bool]$d['EnableOptionalBackgroundCleanup'] -and [bool]$d['AutoCloseOptionalApps']); $u.EnableOptionalServices.IsChecked=[bool]$d['EnableOptionalServiceCleanup']
    foreach($k in 'Mode','CpuCareLevel'){ if($null -eq $u[$k]){ continue }; $items=@($u[$k].Items); for($i=0;$i -lt $items.Count;$i++){ if([string]$items[$i].Tag -eq [string]$d[$k]){ $u[$k].SelectedIndex=$i; break } } }
    $u.GamePriority.SelectedIndex=[math]::Max(0,[array]::IndexOf(@('KeepExisting','Normal','AboveNormal','High'),[string]$d['GamePriority']))
    if($null -ne $u.GlobalHotkey){ $u.GlobalHotkey.Text=[string]$d['GlobalHotkey'] }
    if($null -ne $u.CpuSystemPercent){ $u.CpuSystemPercent.Text=[string]$d['CpuBalanceSystemPercent']; $u.CpuProcessPercent.Text=[string]$d['CpuBalanceProcessPercent']; $u.CpuExclusions.Text=(@($d['CpuBalanceExclusions']) -join ', ') }
    if($null -ne $u.GamePowerPlanBattery){ try{ $u.GamePowerPlanBattery.SelectedIndex=0 }catch{} }
    try{ $u.Validation.Foreground=$u.Validation.TryFindResource('Warning') }catch{}
    $u.Validation.Text='Defaults loaded. Press Apply to save them.'
}

function Reset-YumSettingsPage {
    # 5.28.4 (GitHub #23): Reset asks first, and can reset only the page you are on. Nothing is saved until Apply.
    param($State)
    $sh=$State.Shell; $u=$State.Ui
    $tab=$null; try{ $tab=$sh.Pages.SelectedItem }catch{}
    $pageName=if($null -ne $tab){ [string]$tab.Header }else{ 'this page' }
    $r=Show-YumConfirmOption -Title 'Reset settings' -Heading 'Put settings back to the defaults?' -Message ('The boxes are filled with the values YUMRAM comes with. Nothing is saved until you press Apply, and Close without Apply keeps your current settings. Your theme, administrator choice and "Start YUMRAM when I sign in" are not changed.') -Option ('Only the {0} page' -f $pageName) -Checked $true -OkText 'Reset'
    if(-not $r.Ok){ return }
    $keep=@{}
    if($r.Checked -and $null -ne $tab){
        foreach($k in @($u.Keys)){ $c=$u[$k]; if($null -eq $c){ continue }; if((Get-YumSettingsPageOf $c) -eq $tab){ continue }
            if($c -is [System.Windows.Controls.TextBox]){ $keep[$k]=@('Text',$c.Text) } elseif($c -is [System.Windows.Controls.CheckBox]){ $keep[$k]=@('IsChecked',$c.IsChecked) } elseif($c -is [System.Windows.Controls.ComboBox]){ $keep[$k]=@('SelectedIndex',$c.SelectedIndex) } }
    }
    $goalWas=[bool]$State['GoalAuto']
    $State.GoalByCode=$true
    try{
        & $State.LoadDefaults $u
        foreach($k in $keep.Keys){ $p=$keep[$k]; $u[$k].($p[0])=$p[1] }
    }finally{ $State.GoalByCode=$false }
    # 5.28.9 (G1, CEO): Reset makes the goal automatic again (unless the Memory page was kept as it was).
    if($keep.ContainsKey('MinimumAvailable')){ $State.GoalAuto=$goalWas }
    else{ $State.GoalAuto=$true; $ag=0.0; try{ $ag=Get-YumAutoMemoryGoalGB -InstalledGB (Get-YumInstalledRamGB) -Mode ([string]$u.Mode.SelectedItem.Tag) }catch{}; if($ag -gt 0){ Set-YumSettingsGoalText -State $State -GB $ag } }
    Update-YumSettingsGoalNote -State $State
    $u.Validation.Text=$(if($r.Checked){ 'Defaults loaded on the {0} page. Press Apply to save them.' -f $pageName }else{ 'Defaults loaded on every page. Press Apply to save them.' })
    Update-YumSettingsUnsaved -State $State
}

function Update-YumElevationRestartButton {
    # 5.28.9 (TODO 170): "Start without asking" (or turning it off) needs administrator once - the button under the hint
    # shows only then (Test-YumElevationRestartOffer).
    param([hashtable]$Ui)
    $b=$Ui['ElevationRestart']; if($null -eq $b){ return }
    $mode=''; try{ if($null -ne $Ui.ElevationMode.SelectedItem){ $mode=[string]$Ui.ElevationMode.SelectedItem.Tag } }catch{}
    $current=$false; $exists=$false; $admin=$false
    try{ $admin=[bool](Test-YumIsElevated) }catch{}
    if(-not $admin){ try{ $current=[bool](Test-YumElevatedTaskCurrent) }catch{}; try{ $exists=($null -ne (Get-YumElevatedTask)) }catch{} }
    $b.Visibility=$(if(Test-YumElevationRestartOffer -Mode $mode -Elevated $admin -TaskCurrent $current -TaskExists $exists){'Visible'}else{'Collapsed'})
}

function Initialize-YumElevationRestart {
    # The choice shown is saved first; the administrator start finishes it (Complete-YumPendingElevationChoice).
    param($Window,[hashtable]$Ui)
    $Ui['ElevationRestart']=$Window.FindName('ElevationRestart')
    if($null -eq $Ui['ElevationRestart'] -or $null -eq $Ui['ElevationMode']){ return }
    $Ui.ElevationRestart.Tag=$Ui; $Ui.ElevationMode.Tag=$Ui
    $Ui.ElevationMode.Add_SelectionChanged({param($s,$e) try{ $u=$s.Tag; if($null -ne $s.SelectedItem){ $u.ElevationHint.Text=Get-YumElevationHint -Mode ([string]$s.SelectedItem.Tag) }; Update-YumElevationRestartButton -Ui $u }catch{} })
    $Ui.ElevationRestart.Add_Click({param($s,$e) try{
        $u=$s.Tag; $m=[string]$u.ElevationMode.SelectedItem.Tag; $sww=$false; try{ $sww=[bool]$u.StartWithWindows.IsChecked }catch{}
        Update-YumConfigValue -Name ElevationChoicePending -Value ('{0}|{1}' -f $m,$sww)
        if(-not (Restart-YumAsAdministrator)){ Update-YumConfigValue -Name ElevationChoicePending -Value '' }
    }catch{ Write-YumLogException -Context 'Settings: Restart as administrator failed' -Exception $_.Exception } })
    Update-YumElevationRestartButton -Ui $Ui
}

function Set-YumSettingsGoalText {
    # 5.28.9 (G1): YUMRAM fills the memory goal box - not a change by the person, so an automatic goal stays automatic.
    param($State,[double]$GB)
    $State.GoalByCode=$true
    try{ $State.Ui.MinimumAvailable.Text=$GB.ToString('0.##',[Globalization.CultureInfo]::InvariantCulture) }finally{ $State.GoalByCode=$false }
}

function Update-YumSettingsGoalNote {
    # 5.28.9 (G1, CEO): "Set for your 16 GB PC. You can change it any time." under the goal while it is automatic.
    param($State)
    $n=$State.Ui['MemoryGoalAutoNote']; if($null -eq $n){ return }
    $t=''; if([bool]$State['GoalAuto']){ try{ $t=Get-YumAutoMemoryGoalNote }catch{} }
    $n.Text=$t; $n.Visibility=$(if($t){'Visible'}else{'Collapsed'})
}

function Show-YumSettings {
    try {
        $path=Join-Path $script:Yum.Root 'UI\Xaml\Settings.xaml';[xml]$xaml=Read-YumXamlText -Path $path;$reader=New-Object System.Xml.XmlNodeReader $xaml;$window=[Windows.Markup.XamlReader]::Load($reader)
        $names=@('MinimumAvailable','CleanupTarget','Hysteresis','CleanInterval','ProcessCooldown','Mode','TelemetryInterval','GpuInterval','GameInterval','SafePressure','BalancedPressure','AggressivePressure','SafePass','BalancedPass','AggressivePass','AutoDetectGames','ProtectGame','AutoCleanOnGameStart','GameStandbyGuard','GamePriority','GamePowerMode','GamePowerHint','GamePowerPlan','GamePowerPlanBattery','GamePowerBatteryRow','GamePowerNow','EnableOptionalBackground','EnableOptionalServices','StartMonitoringAutomatically','ScannerMaxItems','EnableSystemScanner','EnableOnlineResearch','UpdatesAutoCheck','ShowTrayIcon','MinimizeToTray','CloseToBackground','MiniBarOnMinimize','GlobalHotkeyEnabled','GlobalHotkey','HotkeyState','CpuBalanceEnabled','CpuSystemPercent','CpuProcessPercent','CpuExclusions','CpuCareLevel','CpuCareStrongOnBattery','CpuProfileText','CpuCareAdaptive','CpuKnowledgeText','CpuBench','CommunityShareResults','CommunityLastShared','CommunityReAsk','CommunityShareNow','VirusTotalKey','VirusTotalKeyText','ElevationMode','ElevationHint','StartWithWindows','UpdateCheckEnabled','UpdateAutoInstall','Validation','Apply','Reset','Close','MemoryGoalAutoNote','GameCpuProfilesOpen','GameCpuProfilesNow','GamePlayOpen','GamePlayNow','GameSessionsDelete','GameSessionsNow','GameNotGamesRow','GameNotGamesClear','GameNotGamesNow')
        $ui=@{};foreach($n in $names){$ui[$n]=$window.FindName($n)}
        $cfg=$script:Yum.Config
        foreach($k in $script:YumSettingsBoxes.Keys){$ui[$k].Text=[string]$cfg[$script:YumSettingsBoxes[$k]]}
        $ui.AutoDetectGames.IsChecked=[bool]$cfg.AutoDetectGames;$ui.ProtectGame.IsChecked=[bool]$cfg.ProtectGame;$ui.AutoCleanOnGameStart.IsChecked=[bool]$cfg.AutoCleanOnGameStart;try{$ui.GameStandbyGuard.IsChecked=[bool]$script:Yum.Config['GameStandbyGuard']}catch{};$ui.EnableOptionalBackground.IsChecked=([bool]$cfg.EnableOptionalBackgroundCleanup -and [bool]$cfg['AutoCloseOptionalApps']);$ui.EnableOptionalServices.IsChecked=[bool]$cfg.EnableOptionalServiceCleanup;$ui.StartMonitoringAutomatically.IsChecked=[bool]$cfg.StartMonitoringAutomatically;$ui.EnableOnlineResearch.IsChecked=[bool]$cfg.EnableOnlineResearch;$ui.UpdatesAutoCheck.IsChecked=($cfg['UpdatesAutoCheck'] -ne $false);$ui.ShowTrayIcon.IsChecked=[bool]$cfg['ShowTrayIcon'];$ui.MinimizeToTray.IsChecked=[bool]$cfg['MinimizeToTray'];if($null -ne $ui.MiniBarOnMinimize){$ui.MiniBarOnMinimize.IsChecked=[bool]$cfg['MiniBarOnMinimize']};if($null -ne $ui.CloseToBackground){$ui.CloseToBackground.IsChecked=($null -eq $cfg['CloseToBackground']) -or [bool]$cfg['CloseToBackground']};if($null -ne $ui.UpdateCheckEnabled){$ui.UpdateCheckEnabled.IsChecked=[bool]$cfg['UpdateCheckEnabled']};if($null -ne $ui.UpdateAutoInstall){$ui.UpdateAutoInstall.IsChecked=($null -eq $cfg['UpdateAutoInstall']) -or [bool]$cfg['UpdateAutoInstall']};if($null -ne $ui.ElevationMode){$em=Get-YumElevationMode;foreach($it in $ui.ElevationMode.Items){if([string]$it.Tag -eq $em){$ui.ElevationMode.SelectedItem=$it}};$ui.StartWithWindows.IsChecked=[bool]$cfg['StartWithWindows'];$ui.ElevationHint.Text=Get-YumElevationHint -Mode $em};if($null -ne $ui.GlobalHotkeyEnabled){$ui.GlobalHotkeyEnabled.IsChecked=[bool]$cfg['GlobalHotkeyEnabled'];$ui.GlobalHotkey.Text=[string]$cfg['GlobalHotkey'];$ui.HotkeyState.Text=[string]$script:Yum.HotkeyStatus};if($null -ne $ui.CpuBalanceEnabled){$cb=Get-YumCpuBalanceSettings;$ui.CpuBalanceEnabled.IsChecked=[bool]$cb.Enabled;$ui.CpuSystemPercent.Text=[string]$cb.SystemPercent;$ui.CpuProcessPercent.Text=[string]$cb.ProcessPercent;$ui.CpuExclusions.Text=(@($cb.Exclusions) -join ', ');if($null -ne $ui.CpuCareLevel){$lv='Balanced';try{if($cfg['CpuCareLevel']){$lv=[string]$cfg['CpuCareLevel']}}catch{};foreach($it in $ui.CpuCareLevel.Items){if([string]$it.Tag -eq $lv){$ui.CpuCareLevel.SelectedItem=$it}};$sb=$true;try{if($cfg.Contains('CpuCareStrongOnBattery')){$sb=[bool]$cfg['CpuCareStrongOnBattery']}}catch{};$ui.CpuCareStrongOnBattery.IsChecked=$sb;try{$ad=$true;if($cfg.Contains('CpuCareAdaptive')){$ad=[bool]$cfg['CpuCareAdaptive']};$ui.CpuCareAdaptive.IsChecked=$ad;$ui.CpuKnowledgeText.Text=(Get-YumCpuKnowledgeSummary)}catch{};try{$cc=Get-YumCommunityConfig;$ui.CommunityShareResults.IsChecked=$cc.ShareResults;Update-YumShareSettingsRow -Last $ui.CommunityLastShared -Button $ui.CommunityReAsk}catch{};try{$pr=Get-YumCpuProfile;$ui.CpuProfileText.Text=('{0}.{1} Right now: {2}{3}.' -f $pr.Summary,$(if([uint64]$pr.HogMask -ne 0){' When a background program hogs the CPU, '+$pr.RoomHow+'.'}else{' Too few cores to keep some free, so YUMRAM only lowers priority.'}),$(if(Get-YumOnBattery){'on battery'}else{'plugged in'}),$(if($pr.Laptop){', so Strong is used on battery if the option above is on'}else{''}))}catch{}}};$ui.EnableSystemScanner.IsChecked=[bool]$cfg.EnableSystemScanner;$modeItems=@($ui.Mode.Items);for($i=0;$i -lt $modeItems.Count;$i++){if([string]$modeItems[$i].Tag -eq [string]$cfg.Mode){$ui.Mode.SelectedIndex=$i;break}};$display=@('Keep Existing','Normal (Default)','Above Normal (Game Preference)','High (Advanced)');$stored=[string]$cfg.GamePriority;$label=switch($stored){'KeepExisting'{'Keep Existing'};'AboveNormal'{'Above Normal (Game Preference)'};'High'{'High (Advanced)'};default{'Normal (Default)'}};$ui.GamePriority.SelectedIndex=[array]::IndexOf($display,$label)
        try{ Initialize-YumGamePowerSettings -Ui $ui }catch{ Write-YumLogException -Context 'Gaming power settings failed' -Exception $_.Exception }
        try{ Initialize-YumElevationRestart -Window $window -Ui $ui }catch{ Write-YumLogException -Context 'Settings: Restart as administrator button failed' -Exception $_.Exception }
        # 5.28.4 (GitHub #13): per-game CPU profiles open in their own window; saved there, not with Apply.
        try{
            $ui.GameCpuProfilesNow.Text=Get-YumGameCpuSummary; $ui.GameCpuProfilesOpen.Tag=$ui.GameCpuProfilesNow
            $gpText={ $n=@(Get-YumGameLaunches).Count; if($n){ '{0} game(s) ready to play with preparation.' -f $n }else{ 'No games added yet.' } }
            $ui.GamePlayNow.Text=& $gpText; $ui.GamePlayOpen.Tag=@{Text=$ui.GamePlayNow;Get=$gpText}
            $ui.GamePlayOpen.Add_Click({ param($sender,$e) try{ Show-YumGameLaunches; $sender.Tag.Text.Text=& $sender.Tag.Get }catch{ Write-YumLogException -Context 'Play with YUMRAM failed' -Exception $_.Exception } })
            $ui.GameCpuProfilesOpen.Add_Click({ param($sender,$e) try{ Show-YumGameCpuProfiles; $sender.Tag.Text=Get-YumGameCpuSummary }catch{ Write-YumLogException -Context 'Per-game CPU profiles failed' -Exception $_.Exception } })
        }catch{ Write-YumLogException -Context 'Per-game CPU profile settings failed' -Exception $_.Exception }
        # Q-019 (CEO): delete the saved game sessions, next to "Detect games automatically". Works at once, not with Apply.
        try{
            $ui.GameSessionsNow.Text=Get-YumSavedGameSessionsLine; $ui.GameSessionsDelete.Tag=$ui.GameSessionsNow
            $ui.GameSessionsDelete.Add_Click({ param($sender,$e) try{ [void](Invoke-YumDeleteGameSessionsFlow); $sender.Tag.Text=Get-YumSavedGameSessionsLine }catch{ Write-YumLogException -Context 'Delete saved game sessions failed' -Exception $_.Exception } })
            # 5.29.3: programs taken off the games with "This isn't a game" on the Overview.
            $ui.GameNotGamesNow.Text=Get-YumNotGamesText; if($ui.GameNotGamesNow.Text){ $ui.GameNotGamesRow.Visibility='Visible' }; $ui.GameNotGamesClear.Tag=$ui.GameNotGamesRow
            $ui.GameNotGamesClear.Add_Click({ param($sender,$e) try{ Clear-YumNotGames; $sender.Tag.Visibility='Collapsed' }catch{ Write-YumLogException -Context 'Counting programs as games again failed' -Exception $_.Exception } })
        }catch{ Write-YumLogException -Context 'Saved game sessions row failed' -Exception $_.Exception }
        $state=@{Window=$window;Ui=$ui;TimingAtOpen=('{0}|{1}|{2}' -f $cfg.TelemetryIntervalSeconds,$cfg.GPUIntervalSeconds,$cfg.GameDetectionIntervalSeconds)};$ui.Apply.Tag=$state;$ui.Reset.Tag=$state;$ui.Close.Tag=$state
        # 5.27.8: leaving with changes that were not applied asks once (they used to be thrown away without a word).
        $state.Snapshot=Get-YumSettingsSnapshot -Ui $ui; $state.Asked=$false; $window.Tag=$state   # 5.28.6: Asked must exist (strict mode threw, so the question was never asked)
        # 5.28.9 (G1, CEO): the goal stays automatic until the person types in the box (Set-YumSettingsGoalText fills it
        # without counting); the mode list moves an automatic goal along.
        $state.GoalAuto=[bool]$cfg['MemoryGoalAuto']; $state.GoalByCode=$false
        Update-YumSettingsGoalNote -State $state
        $ui.MinimumAvailable.Add_TextChanged({param($s,$e) try{ $st=$script:Yum['SettingsState']; if($null -eq $st -or [bool]$st['GoalByCode']){ return }; if([bool]$st['GoalAuto']){ $st.GoalAuto=$false; Update-YumSettingsGoalNote -State $st } }catch{} })
        $ui.Mode.Add_SelectionChanged({param($s,$e) try{ $st=$script:Yum['SettingsState']; if($null -eq $st -or -not [bool]$st['GoalAuto'] -or $null -eq $s.SelectedItem){ return }; $g=Get-YumAutoMemoryGoalGB -InstalledGB (Get-YumInstalledRamGB) -Mode ([string]$s.SelectedItem.Tag); if($g -gt 0){ Set-YumSettingsGoalText -State $st -GB $g } }catch{} })
        try{ Initialize-YumSettingsShell -Window $window -State $state }catch{ Write-YumLogException -Context 'Settings categories and search failed' -Exception $_.Exception }
        $window.Add_Closing({param($s,$e) try{
            $st=$s.Tag; if(-not ($st -is [hashtable]) -or [bool]$st['Asked']){ return }
            if((Get-YumSettingsSnapshot -Ui $st.Ui) -eq [string]$st.Snapshot){ return }
            $st.Asked=$true
            $a=[System.Windows.MessageBox]::Show($script:Yum.Window,'You changed some settings but did not press Apply. Save them now?','YUMRAM - Settings','YesNo','Question')
            if($a -eq 'Yes'){ $st.Ui.Apply.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))); if((Get-YumSettingsSnapshot -Ui $st.Ui) -ne [string]$st.Snapshot){ try{ Show-YumToast -Kind 'Warn' -Text ('Settings were not saved: {0}' -f $st.Ui.Validation.Text) }catch{} } }
        }catch{ Write-YumLogException -Context 'Settings leave check failed' -Exception $_.Exception } })
        # 5.7: the "optional services" switch maps to the approved-services list, which is empty unless the
        # user approves services; show it only when there is something to stop.
        try{ if(@($cfg.OptionalServices).Count -eq 0 -and $null -ne $ui.EnableOptionalServices){$ui.EnableOptionalServices.Visibility='Collapsed'} }catch{}
        $ui.Close.Add_Click({param($sender,$e)$sender.Tag.Window.Close()})
        # 5.28: Appearance - theme cards. 5.28.7: like every other setting, a pick is saved by Apply (it used to be
        # saved the moment a card was clicked, with a separate Restart now button). Apply then asks once: restart now
        # to show it, or later. Leaving with an unsaved pick asks to save, like the other settings.
        try{
            # 5.28.9 (T1, CEO): "In use" is the theme showing now (the running one), the saved one is picked; a saved theme
            # that does not show yet is said at the top of the box with Restart now (Update-YumThemeNotes).
            $tl=$window.FindName('ThemeList'); $tn=$window.FindName('ThemeNote')
            $running=[string]$script:YumThemeName; if(-not $running){ try{ $running=Resolve-YumThemeName ([string]$script:Yum.Config['Theme']) }catch{} }
            $cards=@(Get-YumThemeCards -Running $running); $tl.ItemsSource=$cards
            $cur=$cards | Where-Object Current | Select-Object -First 1; if($cur){ $tl.SelectedItem=$cur }
            $tl.Tag=@{Note=$tn;Running=$running;Bar=$window.FindName('ThemeSavedBar');BarText=$window.FindName('ThemeSavedText')}
            Update-YumThemeNotes -List $tl
            $ui['ThemeList']=$tl; $state.Snapshot=Get-YumSettingsSnapshot -Ui $ui
            $tl.Add_SelectionChanged({param($s,$e) try{
                if($null -eq $s.SelectedItem){ return }
                Update-YumThemeNotes -List $s
                [void](Show-YumThemeCardInView -List $s)   # 5.28.9 (T1 addendum): the picked card stays in view
                Update-YumSettingsUnsaved -State $script:Yum['SettingsState']
            }catch{ Write-YumLogException -Context 'Theme choice failed' -Exception $_.Exception } })
            # 5.28.9 (T1 addendum, CEO): the arrow keys move between the cards as they sit (two columns), and the picked card
            # is in view when the tab opens.
            $tl.Add_PreviewKeyDown({param($s,$e) try{
                $k=[string]$e.Key; if($k -notin 'Left','Right','Up','Down','Home','End'){ return }
                if(Move-YumThemeCardSelection -List $s -Key $k){ $e.Handled=$true }
            }catch{ Write-YumLogException -Context 'Theme arrow key failed' -Exception $_.Exception } })
            $tl.Add_Loaded({param($s,$e) try{ [void](Show-YumThemeCardInView -List $s) }catch{} })
            $rn=$window.FindName('ThemeRestartNow'); $rn.Tag=$state
            $rn.Add_Click({param($s,$e) try{
                $st=$s.Tag
                if((Get-YumSettingsSnapshot -Ui $st.Ui) -ne [string]$st.Snapshot){ try{ $st.Ui.Validation.Foreground=$st.Ui.Validation.TryFindResource('Warning') }catch{}; $st.Ui.Validation.Text='Some changes are not saved yet. Press Apply first, then Restart now.'; return }
                [void](Restart-YumApp)
            }catch{ Write-YumLogException -Context 'Theme restart failed' -Exception $_.Exception } })
        }catch{ Write-YumLogException -Context 'Appearance tab failed' -Exception $_.Exception }
        $loadDefaults={param($u) Set-YumSettingsDefaults -Ui $u }
        $state.LoadDefaults=$loadDefaults
        $ui.Reset.Add_Click({param($sender,$e) try{ Reset-YumSettingsPage -State $sender.Tag }catch{ Write-YumLogException -Context 'Settings reset failed' -Exception $_.Exception } })
        # 5.28.5: the user's own VirusTotal key - add or remove it (removing stops every lookup).
    $vtShow={ param($t) try{ $t.Text=$(if(Test-YumVirusTotalReady){'On - your VirusTotal key is saved (encrypted).'}else{'Off - no VirusTotal key.'}) }catch{} }
    & $vtShow $ui.VirusTotalKeyText
    $ui.VirusTotalKey.Tag=@{Text=$ui.VirusTotalKeyText;Show=$vtShow}
    $ui.VirusTotalKey.Add_Click({param($s,$e) try{ [void](Show-YumVirusTotalKeyDialog -FromSettings); & $s.Tag.Show $s.Tag.Text }catch{ Write-YumLogException -Context 'VirusTotal key failed' -Exception $_.Exception } })
    $ui.CommunityShareResults.Tag=@{Last=$ui.CommunityLastShared;ReAsk=$ui.CommunityReAsk}
    # 5.29.0 (CEO, friends' sharing): a question waits for the person's answer (paused, or turned off by the 5.28.9
    # update) - one click opens the same question window, with the exact text of what is shared.
    $ui.CommunityReAsk.Tag=@{Last=$ui.CommunityLastShared;Switch=$ui.CommunityShareResults}
    $ui.CommunityReAsk.Add_Click({param($s,$e) try{
        [void](Invoke-YumShareReview)
        Update-YumShareSettingsRow -Last $s.Tag.Last -Button $s -Switch $s.Tag.Switch
    }catch{ Write-YumLogException -Context 'Review what is shared failed' -Exception $_.Exception } })
        # 5.28.8 (owner: "manual submittiiong can beremoved and just be automatic"): no send button here any more - this
        # only shows, read-only, what the switch shares (both kinds). The switch turns sharing on or off.
        $ui.CommunityShareNow.Add_Click({param($s,$e) try{ [void](Show-YumCommunityShareDialog -ViewOnly) }catch{ Write-YumLogException -Context 'See what is shared failed' -Exception $_.Exception } })
        # 5.28.9 (QA, CEO): a game tips "off" saved before 5.28.9 has no switch any more - show it, with "Turn on".
        # The same line in Privacy and data, where people look (CEO), only while update checks are on.
        $tipsRows=@{Updates=$window.FindName('TipsOffRow');Privacy=$window.FindName('PrivacyTipsOffRow')}
        Update-YumTipsOffRow -Row $tipsRows.Updates; Update-YumTipsOffRow -Row $tipsRows.Privacy -OnlyWithUpdates
        foreach($tipsOn in @($window.FindName('TipsTurnOn'),$window.FindName('PrivacyTipsTurnOn'))){
            if($null -ne $tipsOn){ $tipsOn.Tag=$tipsRows; $tipsOn.Add_Click({param($s,$e) try{ if(Enable-YumSharedResults){ [void](Save-YumConfig) }; Update-YumTipsOffRow -Row $s.Tag.Updates; Update-YumTipsOffRow -Row $s.Tag.Privacy -OnlyWithUpdates; Show-YumToast -Text 'The weekly game tips file is on again.' }catch{ Write-YumLogException -Context 'Game tips file could not be turned on' -Exception $_.Exception } }) }
        }
        # 5.28.9 (owner: one switch instead of three): ticking it shows the exact text of both kinds first and asks the one
        # yes or no ("No thanks" turns it back off). Unticking stops sending at once and drops what was not sent yet -
        # it does not wait for Save.
        $ui.CommunityShareResults.Add_Click({param($s,$e) try{
            if([bool]$s.IsChecked){ $s.IsChecked=[bool](Invoke-YumShareResultsSwitchOn) }
            else{ Set-YumShareResultsOff; try{ Show-YumToast -Kind 'Ok' -Text 'Sharing is off. Nothing more is sent; nothing already sent can be linked to you (no ID).' }catch{} }
            Update-YumShareSettingsRow -Last $s.Tag.Last -Button $s.Tag.ReAsk
        }catch{ Write-YumLogException -Context 'Share my game results failed' -Exception $_.Exception } })
        $ui.CpuBench.Add_Click({param($s,$e) try{ $r=Start-YumCpuBenchmark; if($null -ne $r){ try{Show-YumToast -Kind $(if($r.Success){'Ok'}else{'Warn'}) -Text ([string]$r.Reason)}catch{} } }catch{ Write-YumLogException -Context 'CPU benchmark start failed' -Exception $_.Exception } })
        $ui.Apply.Add_Click({param($sender,$e)
            try{ $u=$sender.Tag.Ui
              # 5.28.9 (T1, CEO): what the batch below finds out is kept in this holder - Use-YumConfigBatch runs the work in
              # its own scope, so a plain variable set in there was gone afterwards and the restart question never came
              # (StrictMode stopped it; 5.28.7-5.28.8).
              $th=@{New=$false}
              # 5.28.9: sharing switched off here (Reset, or untick without the click) stops at once and drops what was not sent.
              try{ if(-not [bool]$u.CommunityShareResults.IsChecked -and [bool](Get-YumCommunityConfig).ShareResults){ Set-YumShareResultsOff } }catch{}
              # 5.28.9 (G1): an automatic goal is the one for this PC and the chosen mode, whatever the box shows.
              if([bool]$sender.Tag['GoalAuto'] -and $null -ne $u.Mode.SelectedItem){ $ag=Get-YumAutoMemoryGoalGB -InstalledGB (Get-YumInstalledRamGB) -Mode ([string]$u.Mode.SelectedItem.Tag); if($ag -gt 0){ Set-YumSettingsGoalText -State $sender.Tag -GB $ag } }
              Use-YumConfigBatch {   # 5.28.5: config written once, not ~40 times
                $fields=@{
                    MinimumAvailableGB=@($u.MinimumAvailable.Text,0.1,1000);TargetHysteresisGB=@($u.Hysteresis.Text,0.0,2.0);MinimumCleanIntervalSeconds=@($u.CleanInterval.Text,0.0,3600);ProcessCooldownSeconds=@($u.ProcessCooldown.Text,0.0,86400);TelemetryIntervalSeconds=@($u.TelemetryInterval.Text,0.25,10);GPUIntervalSeconds=@($u.GpuInterval.Text,5,60);GameDetectionIntervalSeconds=@($u.GameInterval.Text,0.5,30);SafePressurePercent=@($u.SafePressure.Text,50,99);BalancedPressurePercent=@($u.BalancedPressure.Text,50,99);AggressivePressurePercent=@($u.AggressivePressure.Text,50,99);SafeProcessesPerPass=@($u.SafePass.Text,1,10);BalancedProcessesPerPass=@($u.BalancedPass.Text,1,16);AggressiveProcessesPerPass=@($u.AggressivePass.Text,1,24);ScannerMaxItems=@($u.ScannerMaxItems.Text,10,500)
                }
                # 5.27.8: check every box first and save nothing if one is wrong (a bad value used to stop Apply
                # half-way with the boxes before it already saved), and name the box in plain words.
                $vals=@{}
                foreach($kv in $fields.GetEnumerator()){$d=0.0;$nm=Get-YumSettingLabel -Key $kv.Key;if(-not [double]::TryParse(([string]$kv.Value[0]).Trim().Replace(',','.'),[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$d)){throw ('"{0}" needs a number.' -f $nm)};if($d -lt $kv.Value[1] -or $d -gt $kv.Value[2]){throw ('"{0}" must be between {1} and {2}.' -f $nm,$kv.Value[1],$kv.Value[2])};$vals[$kv.Key]=if($kv.Key -match 'Pass|Items'){[int][math]::Round($d)}elseif($kv.Key -match 'Seconds|Interval'){[math]::Round($d,2)}else{[math]::Round($d,1)}}
                # 5.28.6 (GitHub #40): no memory goal above the installed RAM - the same check as the Overview box.
                $ramInfo=$null;try{$ramInfo=Get-YumInstalledRamInfo}catch{};if($null -ne $ramInfo -and -not (Test-YumGoalFitsRam -GB ([double]$vals.MinimumAvailableGB) -Memory $ramInfo)){throw ('"{0}" can be at most the installed RAM ({1:N1} GB).' -f (Get-YumSettingLabel -Key 'MinimumAvailableGB'),[double]$ramInfo.TotalGB)}
                if($vals.SafePressurePercent -lt $vals.BalancedPressurePercent){throw 'Advanced: Safe should start at the same or a higher % than Balanced.'};if($vals.BalancedPressurePercent -lt $vals.AggressivePressurePercent){throw 'Advanced: Balanced should start at the same or a higher % than Aggressive.'}
                if($null -ne $u.CpuBalanceEnabled){$t=0.0;if(-not [double]::TryParse(([string]$u.CpuSystemPercent.Text).Trim().Replace(',','.'),[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$t) -or $t -lt 30 -or $t -gt 100){throw 'Advanced: CPU balance "whole PC" must be between 30 and 100 %.'};if(-not [double]::TryParse(([string]$u.CpuProcessPercent.Text).Trim().Replace(',','.'),[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$t) -or $t -lt 2 -or $t -gt 100){throw 'Advanced: CPU balance "one background program" must be between 2 and 100 %.'}}
                if($null -ne $u.GlobalHotkeyEnabled -and [bool]$u.GlobalHotkeyEnabled.IsChecked -and $null -eq (ConvertFrom-YumHotkeyText -Text ([string]$u.GlobalHotkey.Text))){throw 'General: the shortcut is not valid. Use something like Ctrl+Alt+R (at least one of Ctrl, Alt, Shift or Win, plus one key).'}
                if($null -ne $u['ThemeList'] -and $null -ne $u.ThemeList.SelectedItem){ $th.New=([string]$script:Yum.Config['Theme'] -ne [string]$u.ThemeList.SelectedItem.Name); Update-YumConfigValue -Name Theme -Value ([string]$u.ThemeList.SelectedItem.Name) }   # 5.28.7
                $th.Wait=($th.New -and [string]$u.ThemeList.SelectedItem.Name -ne [string]$u.ThemeList.Tag.Running)   # 5.28.9: saved, shows after a restart
                foreach($k in $vals.Keys){Update-YumConfigValue -Name $k -Value $vals[$k]};Update-YumConfigValue -Name CleanupTargetAvailableGB -Value ([double]$script:Yum.Config.MinimumAvailableGB)
                Update-YumConfigValue -Name MemoryGoalAuto -Value ([bool]$sender.Tag['GoalAuto'])   # 5.28.9 (G1)
                foreach($pair in @(@('Mode',[string]$u.Mode.SelectedItem.Tag),@('AutoDetectGames',[bool]$u.AutoDetectGames.IsChecked),@('ProtectGame',[bool]$u.ProtectGame.IsChecked),@('AutoCleanOnGameStart',[bool]$u.AutoCleanOnGameStart.IsChecked),@('GameStandbyGuard',[bool]$u.GameStandbyGuard.IsChecked),@('AutoCloseOptionalApps',[bool]$u.EnableOptionalBackground.IsChecked),@('CpuCareAdaptive',[bool]$u.CpuCareAdaptive.IsChecked),@('CommunityShareResults',[bool]$u.CommunityShareResults.IsChecked),@('EnableOptionalBackgroundCleanup',$true),@('EnableOptionalServiceCleanup',[bool]$u.EnableOptionalServices.IsChecked),@('StartMonitoringAutomatically',[bool]$u.StartMonitoringAutomatically.IsChecked),@('EnableOnlineResearch',[bool]$u.EnableOnlineResearch.IsChecked),@('UpdatesAutoCheck',[bool]$u.UpdatesAutoCheck.IsChecked),@('ShowTrayIcon',[bool]$u.ShowTrayIcon.IsChecked),@('MinimizeToTray',[bool]$u.MinimizeToTray.IsChecked),@('CloseToBackground',[bool]$u.CloseToBackground.IsChecked),@('MiniBarOnMinimize',[bool]$u.MiniBarOnMinimize.IsChecked),@('EnableSystemScanner',[bool]$u.EnableSystemScanner.IsChecked))){Update-YumConfigValue -Name $pair[0] -Value $pair[1]};$choice=[string]$u.GamePriority.SelectedItem.Content;$stored=switch -Regex ($choice){'^Keep Existing'{'KeepExisting'};'^Above Normal'{'AboveNormal'};'^High'{'High'};default{'Normal'}};Update-YumConfigValue -Name GamePriority -Value $stored
                if($null -ne $u.GamePowerMode){ Update-YumConfigValue -Name GamePowerMode -Value ([bool]$u.GamePowerMode.IsChecked); Update-YumConfigValue -Name GamePowerPlan -Value $(if($null -ne $u.GamePowerPlan.SelectedItem){[string]$u.GamePowerPlan.SelectedItem.Tag}else{''}); Update-YumConfigValue -Name GamePowerPlanBattery -Value $(if($null -ne $u.GamePowerPlanBattery.SelectedItem){[string]$u.GamePowerPlanBattery.SelectedItem.Tag}else{''}) }
                if($null -ne $u.UpdateCheckEnabled){Update-YumConfigValue -Name UpdateCheckEnabled -Value ([bool]$u.UpdateCheckEnabled.IsChecked)}
                if($null -ne $u.UpdateAutoInstall){Update-YumConfigValue -Name UpdateAutoInstall -Value ([bool]$u.UpdateAutoInstall.IsChecked)}
                # 5.28.5: the administrator task is set up again only when this choice changed (or the task is missing) -
                # every Apply used to re-register it, a few seconds of frozen window each time.
                $adminChoiceFailed=$false   # 5.29.3 (line 42): then the message below doesn't say "saved and applied"
                if($null -ne $u.ElevationMode -and $null -ne $u.ElevationMode.SelectedItem -and ([string]$u.ElevationMode.SelectedItem.Tag -ne [string]$script:Yum.Config['ElevationMode'] -or [bool]$u.StartWithWindows.IsChecked -ne [bool]$script:Yum.Config['StartWithWindows'] -or ([string]$u.ElevationMode.SelectedItem.Tag -eq 'NoPrompt' -and $null -eq (Get-YumElevatedTask)))){
                    $r=Set-YumElevationChoice -Mode ([string]$u.ElevationMode.SelectedItem.Tag) -StartWithWindows ([bool]$u.StartWithWindows.IsChecked)
                    $u.ElevationHint.Text=[string]$r.Message
                    # 5.15.2: an administrator choice that needs admin rights no longer blocks every other setting
                    # (Apply used to stop here and save nothing else). Say so next to the choice and carry on.
                    if(-not $r.Success){ $adminChoiceFailed=$true; try{ $u.ElevationHint.Foreground=$u.ElevationHint.TryFindResource('Warning'); Show-YumToast -Kind 'Warn' -Text ([string]$r.Message) }catch{} }
                    try{ Update-YumElevationRestartButton -Ui $u }catch{}
                }
                if($null -ne $u.CpuBalanceEnabled){
                    $cs=0.0;$cp=0.0
                    if(-not [double]::TryParse(([string]$u.CpuSystemPercent.Text).Trim().Replace(',','.'),[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$cs) -or $cs -lt 30 -or $cs -gt 100){throw 'CPU balance: "whole PC" must be between 30 and 100 %.'}
                    if(-not [double]::TryParse(([string]$u.CpuProcessPercent.Text).Trim().Replace(',','.'),[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$cp) -or $cp -lt 2 -or $cp -gt 100){throw 'CPU balance: "one program" must be between 2 and 100 %.'}
                    $excl=@(([string]$u.CpuExclusions.Text -split '[,;\r\n]+') | ForEach-Object { ($_.Trim() -replace '\.exe$','') } | Where-Object { $_ })
                    Update-YumConfigValue -Name CpuBalanceEnabled -Value ([bool]$u.CpuBalanceEnabled.IsChecked)
                    Update-YumConfigValue -Name CpuBalanceSystemPercent -Value ([math]::Round($cs,0))
                    Update-YumConfigValue -Name CpuBalanceProcessPercent -Value ([math]::Round($cp,1))
                    Update-YumConfigValue -Name CpuBalanceExclusions -Value ([string[]]$excl)
                    if($null -ne $u.CpuCareLevel -and $null -ne $u.CpuCareLevel.SelectedItem){Update-YumConfigValue -Name CpuCareLevel -Value ([string]$u.CpuCareLevel.SelectedItem.Tag);Update-YumConfigValue -Name CpuCareStrongOnBattery -Value ([bool]$u.CpuCareStrongOnBattery.IsChecked);try{(Get-YumCpuBalanceState)['LevelAt']=$null}catch{}}
                }
                if($null -ne $u.GlobalHotkeyEnabled){
                    $hkOn=[bool]$u.GlobalHotkeyEnabled.IsChecked
                    $hkSpec=ConvertFrom-YumHotkeyText -Text ([string]$u.GlobalHotkey.Text)
                    if($hkOn -and $null -eq $hkSpec){throw 'The global shortcut is not valid. Use something like Ctrl+Alt+R (at least one of Ctrl, Alt, Shift or Win, plus one key).'}
                    Update-YumConfigValue -Name GlobalHotkeyEnabled -Value $hkOn
                    if($null -ne $hkSpec){Update-YumConfigValue -Name GlobalHotkey -Value ([string]$hkSpec.Text);$u.GlobalHotkey.Text=[string]$hkSpec.Text}
                    Register-YumGlobalHotkey
                    $u.HotkeyState.Text=[string]$script:Yum.HotkeyStatus
                }
                # 5.7: everything applies now - tray icon on/off and new sampling intervals included (they
                # used to need a restart of YUMRAM / of monitoring).
                try{
                    $wantTray=[bool]$script:Yum.Config['ShowTrayIcon']
                    if($wantTray -and $null -eq $script:Yum.TrayIcon){Initialize-YumTray}
                    elseif(-not $wantTray -and $null -ne $script:Yum.TrayIcon){Remove-YumTray}
                }catch{Write-YumLogException -Context 'Tray apply failed' -Exception $_.Exception}
                $timingNow=('{0}|{1}|{2}' -f $script:Yum.Config.TelemetryIntervalSeconds,$script:Yum.Config.GPUIntervalSeconds,$script:Yum.Config.GameDetectionIntervalSeconds)
                $restarted=$false
                if($timingNow -ne [string]$sender.Tag.TimingAtOpen -and $null -ne $script:Yum.TelemetryTimer){try{Stop-YumMonitoring;Start-YumMonitoring;$restarted=$true}catch{Write-YumLogException -Context 'Monitoring restart after settings failed' -Exception $_.Exception}}
                $sender.Tag.TimingAtOpen=$timingNow
                $sender.Tag.Snapshot=Get-YumSettingsSnapshot -Ui $u;Update-YumSettingsUnsaved -State $sender.Tag;$saved42=Get-YumSettingsSavedText -ThemeWaits ([bool]$th['Wait']) -Restarted ([bool]$restarted) -AdminChoiceFailed ([bool]$adminChoiceFailed);try{$u.Validation.Foreground=$u.Validation.TryFindResource($(if($saved42.Warning){'Warning'}else{'Success'}))}catch{};$u.Validation.Text=[string]$saved42.Text;Apply-YumUiConfig;try{Show-YumToast -Text ([string]$u.Validation.Text)}catch{}
              }
              # 5.28.7: a new theme shows after a restart - ask once, after everything above is saved. GitHub #52: only when this
              # Apply changed the theme (after "Later", other settings are applied without asking again).
              try{ $tp=$u['ThemeList']; if($null -ne $tp){ Update-YumThemeNotes -List $tp }; if($th.New -and $null -ne $tp -and $null -ne $tp.SelectedItem -and [string]$tp.SelectedItem.Name -ne [string]$tp.Tag.Running){ [void](Request-YumThemeRestart -Label ([string]$tp.SelectedItem.Label)) } }catch{ Write-YumLogException -Context 'Theme restart question failed' -Exception $_.Exception }
            }catch{try{$u.Validation.Foreground=$u.Validation.TryFindResource('Danger')}catch{};$u.Validation.Text=$_.Exception.Message;Write-YumLogException -Context 'Settings apply failed' -Exception $_.Exception}
        })
        if(-not (Enter-YumPage -Key 'Settings' -Window $window)){$window.Owner=$script:Yum.Window;[void]$window.ShowDialog()}
    }catch{Write-YumLogException -Context 'Settings dialog failed' -Exception $_.Exception;[void](Show-YumProblem -Heading 'Settings couldn''t open.' -Message 'Nothing was changed.' -ErrorInfo $_ -Context 'Settings window' -ActionText 'Try again' -OnAction { Show-YumSettings })}   # 5.28.9 (TODO 174)
}

function Update-YumThemeNotes {
    # 5.28.9 (T1, CEO): Settings > Appearance - the line under the theme cards and the note at the top of the box (with
    # Restart now) for a saved theme that does not show yet (Get-YumThemeNoteState). List.Tag: Note, Running, Bar, BarText.
    param($List)
    $tag=$List.Tag; $sel=''; if($null -ne $List.SelectedItem){ $sel=[string]$List.SelectedItem.Name }
    $saved=''; try{ $saved=Resolve-YumThemeName ([string]$script:Yum.Config['Theme']) }catch{}
    $s=Get-YumThemeNoteState -Selected $sel -Saved $saved -Running ([string]$tag['Running']) -Cards @($List.ItemsSource)
    if($null -ne $tag['Note']){ $tag.Note.Text=$s.Note }
    if($null -ne $tag['Bar']){ $tag.Bar.Visibility=$(if($s.Bar){'Visible'}else{'Collapsed'}); if($null -ne $tag['BarText']){ $tag.BarText.Text=$s.Bar } }
    return $s
}

function Get-YumDonateGoalText {
    # 5.27.0: the current donation goal (Config DonateGoalText; the business side words it). 'off' hides it.
    $g=''; try{ $g=([string]$script:Yum.Config['DonateGoalText']).Trim() }catch{}
    if($g -eq 'off'){ return '' }
    if(-not $g){ $g='Help us reach Goal 1: our own domain ($20)' }
    if($g.Length -gt 120){ $g=$g.Substring(0,120) }
    return $g
}

function Invoke-YumSupportNote {
    # 5.27.0: after "Free RAM" frees 1 GB or more while you are looking, at most once a week, never in the first
    # 10 minutes after start, never during a game: one short, honest note. Off in About. Nothing is sent anywhere.
    param([double]$GainGB)
    try{
        if($GainGB -lt 1.0 -or -not (Get-YumDonateUrl)){ return }
        if($script:Yum.Config['SupportNotes'] -eq $false){ return }
        if(-not $script:Yum.Window -or -not $script:Yum.Window.IsVisible){ return }
        if($null -eq $script:Yum['StartedAt'] -or ((Get-Date)-[datetime]$script:Yum['StartedAt']).TotalMinutes -lt 10){ return }
        if((Get-YumGamePidToProtect -Snapshot $script:Yum.Snapshot) -gt 0){ return }
        $last=[datetime]::MinValue; try{ if($script:Yum.Config['SupportNoteAt']){ $last=[datetime]$script:Yum.Config['SupportNoteAt'] } }catch{}
        if(((Get-Date)-$last).TotalDays -lt 7){ return }
        Update-YumConfigValue -Name SupportNoteAt -Value ((Get-Date).ToString('o'))
        $goal=Get-YumDonateGoalText
        Show-YumToast -Text ('Freed {0:N1} GB. YUMRAM is free and ad-free - if it helps you, you can support it in About.{1}' -f $GainGB,$(if($goal){' '+$goal+'.'}else{''}))
    }catch{}
}

function Get-YumDonateUrl {
    # 5.21.1: the "Support YUMRAM" link (Config DonateUrl). Only https links to known donation sites are used, so a
    # wrong or tampered setting can never send people somewhere else. '' = no button.
    $u=([string]$script:Yum.Config['DonateUrl']).Trim()
    # Not set (older settings, or the empty default 5.21.1 shipped with) = YUMRAM's own Donatr page. 'off' hides the button.
    if(-not $u){ $u='https://donatr.ee/bmjsoftware/' }
    # 5.27.2: the Donatr page moved from /bigmanjer to /bmjsoftware (the old one is gone) - settings saved by 5.27 and
    # older still carry the old default, so it is read as the new page.
    if($u -match '^https://(www\.)?donatr\.ee/bigmanjer/?$'){ $u='https://donatr.ee/bmjsoftware/' }
    if($u -eq 'off'){ return '' }
    try{ $uri=[uri]$u }catch{ return '' }
    if($uri.Scheme -ne 'https'){ return '' }
    $ok='^(www\.)?(github\.com|donatr\.ee|ko-fi\.com|buymeacoffee\.com|liberapay\.com|opencollective\.com|paypal\.me|patreon\.com)$'
    if($uri.Host -notmatch $ok){ return '' }
    if($uri.Host -match 'github\.com$' -and $uri.AbsolutePath -notmatch '^/sponsors/'){ return '' }
    return $uri.AbsoluteUri
}

function Get-YumAboutSupportText {
    # 5.28.4 (GitHub #23): "This copy" on the About page - for support. The user folder is shown as %USERPROFILE%, so a
    # copied text carries no user name; the PC name is never included.
    $hide={ param([string]$P) if($P -and $env:USERPROFILE -and $P.StartsWith($env:USERPROFILE,[StringComparison]::OrdinalIgnoreCase)){ '%USERPROFILE%'+$P.Substring($env:USERPROFILE.Length) }else{ $P } }
    $win=''
    try{ $k=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop; $build=[int]$k.CurrentBuildNumber; $name=$(if($build -ge 22000){'Windows 11'}else{'Windows 10'}); $win=('{0} {1} (build {2}.{3})' -f $name,[string]$k.DisplayVersion,$build,[string]$k.UBR) }catch{ $win=[Environment]::OSVersion.VersionString }
    $net=''; try{ $rel=[int](Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' -ErrorAction Stop).Release; $net=$(if($rel -ge 533320){'4.8.1'}elseif($rel -ge 528040){'4.8'}elseif($rel -ge 461808){'4.7.2'}else{'4.x ('+$rel+')'}) }catch{}
    $mode=''; try{ $mode=switch(Get-YumElevationMode){ 'NoPrompt'{'starts without asking'} 'Never'{'never'} default{'asks each time'} } }catch{}
    $admin=$(if(Test-YumIsElevated){'yes'}else{'no'})
    $lines=@(
        ('Version        {0}' -f [string]$script:Yum.Config.Version),
        ('Installed in   {0}' -f (& $hide ([string]$script:Yum.Root))),
        ('Settings/logs  {0}' -f (& $hide ([string]$script:Yum.ConfigDirectory))),
        ('Administrator  running as administrator: {0}; at start: {1}' -f $admin,$mode),
        ('Windows        {0}, {1}-bit' -f $win,$(if([Environment]::Is64BitOperatingSystem){64}else{32})),
        ('Runtime        Windows PowerShell {0}, .NET Framework {1}' -f $PSVersionTable.PSVersion.ToString(),$net)
    )
    return ($lines -join [Environment]::NewLine)
}

function Get-YumAboutPrivacyText {
    # The switches that send something, as they are set on this PC right now.
    $c=$script:Yum.Config
    $on={ param($n,[bool]$d) try{ if($c.Contains($n) -and $null -ne $c[$n]){ return $(if([bool]$c[$n]){'on'}else{'off'}) } }catch{}; return $(if($d){'on'}else{'off'}) }
    # 5.28.9: the weekly game tips file has no switch of its own; it follows the update check (Test-YumUseSharedResults).
    $upd=& $on 'UpdateCheckEnabled' $true
    $tips=''; try{ if($upd -eq 'on'){ $tips=$(if(Test-YumUseSharedResults){' (with the weekly game tips file)'}else{' (game tips file off)'}) } }catch{}
    return ('On this PC now: checks for a new YUMRAM {0}{1}  •  looking for program and driver updates {4}  •  looking up unknown programs online {2}  •  sharing your game results {3}.' -f $upd,$tips,(& $on 'EnableOnlineResearch' $false),(& $on 'CommunityShareResults' $false),(& $on 'UpdatesAutoCheck' $true))
}

function Test-YumTipsTurnedOff {
    # 5.28.9 (QA, CEO): is a game tips "off" saved from before 5.28.9 (or setup's /NoSharedResults) waiting?
    param($Config=$script:Yum.Config)
    try{ return ($null -ne $Config -and $Config.Contains('CommunityUseShared') -and $null -ne $Config['CommunityUseShared'] -and -not [bool]$Config['CommunityUseShared']) }catch{ return $false }
}

function Update-YumTipsOffRow {
    # Settings › General › Updates: "Game tips file: off (you turned it off before). [Turn on]" only while that off exists.
    # Settings › Privacy and data (-OnlyWithUpdates): the same, only while update checks are also on (CEO).
    param($Row,[switch]$OnlyWithUpdates)
    if($null -eq $Row){ return }
    $show=(Test-YumTipsTurnedOff)
    if($show -and $OnlyWithUpdates){ $show=$false; try{ $show=[bool]$script:Yum.Config['UpdateCheckEnabled'] }catch{} }
    $Row.Visibility=$(if($show){'Visible'}else{'Collapsed'})
}

function Set-YumAboutPrivacyState {
    # About's "On this PC now" box: one switch per line, and - only while a game tips "off" saved before 5.28.9 exists -
    # a button to the same "Turn on" in Settings (5.28.9, QA/CEO: that "off" has no switch of its own any more).
    param($Window)
    $ps=$Window.FindName('PrivacyState'); if($null -ne $ps){ $ps.Text=((Get-YumAboutPrivacyText) -replace '^On this PC now:\s*','' -replace '\s+•\s+',"`r`n" -replace '\.\s*$','') }
    $to=$Window.FindName('TipsOn')
    if($null -ne $to){ $to.Visibility=$(if(Test-YumTipsTurnedOff){'Visible'}else{'Collapsed'}) }
}

function Get-YumCredits {
    # 5.28.8 (owner's rule, 2026-12-12): everyone outside BMJ Software whose report or idea led to a change is named in
    # the program, like game credits. Public handle and where they helped only - never a real name or e-mail. The same
    # list is in CREDITS.md (HelpersTest keeps them equal); BMJ Software's ops\CONTRIBUTORS.md is the master list.
    # The handle exactly as the person asked to be credited ("@userxnom"). On GitHub (CREDITS.md, CHANGELOG, release
    # notes) an @handle is written in `code` so GitHub does not notify whoever owns that name there.
    return @(
        [pscustomobject]@{ Handle='@userxnom'; Where='dev.to'; How='Suggested two ideas for the virus scanner: spotting drivers that are signed but known to be harmful, and a lasting test set that guards against false alarms. Thank you for helping make the scanner safer!' }
        [pscustomobject]@{ Handle='Sir Penguin'; Where='Discord'; How='Told us that the files a removed program left behind looked like part of its description, and that the remove button was hard to find. That led to leftovers getting their own clear window right after an uninstall in YUMRAM 5.28.4 - thank you!' }
        [pscustomobject]@{ Handle='fyuziekun'; Where='Discord'; How='Tested YUMRAM''s game CPU settings in a real game, and that test showed us shared game results were not arriving. That helped us find the old address they were going to, and since YUMRAM 5.28.7 they go to our own results server - thank you!' }
    )
}

function Set-YumAboutCredits {
    # About > Thanks (Design review, 2026-12-12): one text block per person, so Narrator reads each as its own item -
    # the handle semibold, " · site" muted, how they helped on its own line in plain text, 8 px between people. With
    # nobody to thank, the card and its title are hidden rather than showing an intro with no names.
    param([Parameter(Mandatory)]$Window)
    $panel=$Window.FindName('CreditsList'); if($null -eq $panel){ return 0 }
    $panel.Children.Clear(); $people=@(Get-YumCredits)
    $show=if($people.Count){'Visible'}else{'Collapsed'}
    foreach($n in 'CreditsTitle','CreditsCard'){ $e=$Window.FindName($n); if($null -ne $e){ $e.Visibility=$show } }
    $muted=$Window.TryFindResource('TextMuted'); $body=$Window.TryFindResource('Body'); $text=$Window.TryFindResource('Text')   # Body is muted; the name stands out in the main text colour (QA 2026-12-12)
    $first=$true
    foreach($p in $people){
        $tb=New-Object System.Windows.Controls.TextBlock
        if($null -ne $body){ $tb.Style=$body }; $tb.TextWrapping='Wrap'; $tb.Margin=$(if($first){'0,10,0,0'}else{'0,8,0,0'}); $first=$false
        $h=New-Object System.Windows.Documents.Run ([string]$p.Handle); $h.FontWeight='SemiBold'; if($null -ne $text){ $h.Foreground=$text }; [void]$tb.Inlines.Add($h)
        $w=New-Object System.Windows.Documents.Run (' · '+[string]$p.Where); if($null -ne $muted){ $w.Foreground=$muted }; [void]$tb.Inlines.Add($w)
        [void]$tb.Inlines.Add((New-Object System.Windows.Documents.LineBreak))
        [void]$tb.Inlines.Add((New-Object System.Windows.Documents.Run ([string]$p.How)))
        [System.Windows.Automation.AutomationProperties]::SetName($tb,('{0}, {1}: {2}' -f $p.Handle,$p.Where,$p.How))
        [void]$panel.Children.Add($tb)
    }
    return $people.Count
}

function Show-YumAbout {
    # 5.5: own window (feature tiles + quick links) instead of a plain text list.
    try{
        [xml]$xaml=Read-YumXamlText -Path (Join-Path $script:Yum.Root 'UI\Xaml\About.xaml')
        $window=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
        $admin=if(Test-YumIsElevated){'running as administrator'}else{'not running as administrator'}
        $window.FindName('Version').Text=('Version {0} beta  •  {1}' -f [string]$script:Yum.Config.Version,$admin)
        try{
            if([bool]$script:Yum.Config['GlobalHotkeyEnabled'] -and $null -ne $script:Yum.Hotkey){$window.FindName('HotkeyKeys').Text=[string]$script:Yum.HotkeyText}
            else{$window.FindName('HotkeyKeys').Text='Off';$window.FindName('HotkeyText').Text=('Global Free RAM shortcut: {0}. Turn it on in Settings › General.' -f [string]$script:Yum.HotkeyStatus)}
        }catch{}
        # The button's own window is the main window when About is hosted as a page, so close via Tag.
        $closeButton=$window.FindName('Close');$closeButton.Tag=$window
        $closeButton.Add_Click({param($s,$e)try{$s.Tag.Close()}catch{}})
        $window.FindName('OpenFolder').Add_Click({try{Start-Process -FilePath 'explorer.exe' -ArgumentList ('"{0}"' -f [string]$script:Yum.ConfigDirectory)}catch{Write-YumLogException -Context 'Open YUMRAM folder failed' -Exception $_.Exception}})
        $window.FindName('OpenLog').Add_Click({try{$log=[string](Get-YumLogPath);if(Test-Path -LiteralPath $log){Start-Process -FilePath 'notepad.exe' -ArgumentList ('"{0}"' -f $log)}else{Start-Process -FilePath 'explorer.exe' -ArgumentList ('"{0}"' -f [string]$script:Yum.ConfigDirectory)}}catch{Write-YumLogException -Context 'Open log failed' -Exception $_.Exception}})
        $window.FindName('OpenProject').Add_Click({try{Start-Process 'https://github.com/bmjsoftware/YumRam'}catch{}})
        # 5.28.4: What's new - the release notes (Chrome, Firefox and PowerToys all offer them on About).
        $wn=$window.FindName('WhatsNew');if($null -ne $wn){$wn.Add_Click({try{Start-Process 'https://github.com/bmjsoftware/YumRam/releases'}catch{}})}
        $rp=$window.FindName('ReportProblem');if($null -ne $rp){$rp.Add_Click({[void](Open-YumReportProblem)})}
        $em=$window.FindName('EmailProblem');if($null -ne $em){$em.Add_Click({[void](Open-YumReportEmail)})}
        # 5.28.4 (GitHub #23): this copy, privacy as set now, and the way to the privacy settings.
        try{
            $si=$window.FindName('SupportInfo'); if($null -ne $si){ $si.Text=Get-YumAboutSupportText }
            $ci=$window.FindName('CopyInfo'); if($null -ne $ci){ $ci.Tag=$si; $ci.Add_Click({param($s,$e) try{ [System.Windows.Clipboard]::SetText([string]$s.Tag.Text); Show-YumToast -Text 'Copied - paste it into your bug report or e-mail.' }catch{} }) }
            Set-YumAboutPrivacyState -Window $window   # one switch per line under the box's own label
            $to=$window.FindName('TipsOn'); if($null -ne $to){ $to.Tag=$window; $to.Add_Click({ try{ $script:Yum['SettingsPage']=0; Open-YumPage -Key 'Settings' }catch{} }) }   # General › Updates: the same "Turn on"
            $pd=$window.FindName('PrivacyDetails'); if($null -ne $pd){ $pd.Add_Click({ try{ Start-Process 'https://bmjsoftware.github.io/privacy.html' }catch{} }) }
            $pg=$window.FindName('PrivacySettings'); if($null -ne $pg){ $pg.Add_Click({ try{ $script:Yum['SettingsPage']=4; Open-YumPage -Key 'Settings' }catch{} }) }
            [void](Set-YumAboutCredits -Window $window)
        }catch{ Write-YumLogException -Context 'About details failed' -Exception $_.Exception }
        # 5.21.1: donation button - only shown when a donation link is set (Config DonateUrl), only known donation sites.
        # 5.27.0 (business side: first donations matter): the current goal, worded in config (DonateGoalText), and the
        # switch for the occasional support note.
        try{ $g=$window.FindName('DonateGoal'); $gt=Get-YumDonateGoalText; if($g -and $gt -and (Get-YumDonateUrl)){ $g.Text=(' '+$gt); $g.Visibility='Visible' } }catch{}
        try{ $sn=$window.FindName('SupportNotes'); if($sn){ if(-not (Get-YumDonateUrl)){ $sn.Visibility='Collapsed' }; $sn.IsChecked=($script:Yum.Config['SupportNotes'] -ne $false); $sn.Add_Click({param($s,$e) try{ Update-YumConfigValue -Name SupportNotes -Value ([bool]$s.IsChecked) }catch{} }) } }catch{}
        try{ $dn=$window.FindName('Donate'); $du=Get-YumDonateUrl; if($null -ne $dn -and $du){ $dn.Visibility='Visible'; $dn.Tag=$du; $dn.ToolTip=('YUMRAM is free. If it helps you, you can support it: {0}' -f $du); $dn.Add_Click({param($s,$e) try{ Start-Process ([string]$s.Tag) }catch{} }) } }catch{}
        try{
            $us=$window.FindName('UpdateStatus');$cu=$window.FindName('CheckUpdates')
            $known=$script:Yum['UpdateInfo']
            $us.Text=if($null -ne $known){[string]$known.Message}elseif([bool]$script:Yum.Config['UpdateCheckEnabled']){'YUMRAM checks GitHub for a new version about every 15 minutes.'}else{'Automatic update checks are off (Settings › General).'}
            $cu.Tag=$us
            $cu.Add_Click({param($s,$e)$s.Tag.Text='Checking GitHub…';try{Start-YumUpdateCheck -Force}catch{Write-YumLogException -Context 'Update check (About)' -Exception $_.Exception;$s.Tag.Text=(ConvertTo-YumPlainError $_)}})
            # 5.28.6 (GitHub #39): going back to the previous version was only a command-line switch. Shown only when
            # there is a previous version to go back to; asks first.
            $rb=$window.FindName('Rollback'); $rv=''; try{ $rv=[string](Get-YumRollbackVersion) }catch{}
            if($null -ne $rb -and $rv){
                $rb.Content=('Go back to version {0}' -f $rv); $rb.Visibility='Visible'; $rb.Tag=@{Status=$us;Version=$rv}
                $rb.Add_Click({param($s,$e) try{
                    $v=[string]$s.Tag.Version
                    $ans=[System.Windows.MessageBox]::Show($script:Yum.Window,(Get-YumRollbackQuestion -Version $v),'Go back to the previous version','OKCancel','Question')
                    if($ans -ne [System.Windows.MessageBoxResult]::OK){ return }
                    $res=Invoke-YumRollback; $s.Tag.Status.Text=[string]$res.Message; if($res.Success){ $s.IsEnabled=$false }
                }catch{ Write-YumLogException -Context 'Go back to the previous version' -Exception $_.Exception; $s.Tag.Status.Text=(ConvertTo-YumPlainError $_) } })
            }
        }catch{}
        if(-not (Enter-YumPage -Key 'About' -Window $window)){
            $window.Owner=$script:Yum.Window
            [void]$window.ShowDialog()
        }
    }catch{
        Write-YumLogException -Context 'About window failed' -Exception $_.Exception
        Show-YumInfoWindow -Title 'About YUMRAM' -Subtitle ([string]$script:Yum.Config.Version) -Lines @('YUMRAM — Yume''s Ultimate Machine Rescue And Maintenance. Named for Yume.')
    }
}


function Test-YumLookupIdentified {
    # Q-154: a look-up that is done isn't an answer yet. What nothing shows to be what it says is "Not identified", in the list,
    # in the panel, in the filter and in the counter.
    param($Record)
    $g={param([string]$p) if($null -ne $Record -and $null -ne $Record.PSObject.Properties[$p]){[string]$Record.$p}else{''} }
    return ((& $g 'ResearchStatus') -eq 'Organized' -and (& $g 'Risk') -ne 'Unknown')
}
function Format-YumResearchSummary {
    # 5.28.9 (TODO 174): the Research box in plain words, with the names the page's counters use. Never "Complete: True"
    # or an error with its stack trace (those stay in the log).
    param($Record)
    $get={ param($n) if($null -ne $Record -and $null -ne $Record.PSObject.Properties[$n]){ $Record.$n }else{ $null } }
    $status=[string](& $get 'ResearchStatus')
    if($status -eq 'Organized' -and -not (Test-YumLookupIdentified -Record $Record)){ $status='Unknown' }
    $byName=Test-YumKeepByName -Record $Record   # Q-157: nobody checked that, so no number either (WORDS-PANEL-ADDITIONS-QA-v1.md)
    $line=switch($status){
        'Organized' {$(if($byName){'By its name, not checked'}else{'Identified'})}
        'Unknown' {'Could not be identified'}
        'Research Error' {'The lookup did not work this time - it is tried again on the next scan'}
        'Researching' {'Checking now'}
        { $_ -in '','Review','Not Researched','Needs Research','Review Queue','Pending' } {'Not looked up yet'}
        { $_ -in 'Researching Local','Researching Online','Researching Item','Queued' } {'Checking now'}
        'Cached' {'Already known'}
        default { Get-YumLookupDetailWords -Text $status -Fallback 'Not identified yet' }
    }
    $out='Lookup: '+$line
    $conf=0; try{ $conf=[int](& $get 'ResearchConfidence') }catch{}
    if($conf -gt 0 -and $status -ne 'Research Error' -and -not $byName){ $out+=("`nHow sure YUMRAM is: {0}%" -f $conf) }
    return $out
}

function Get-YumIdentityText {
    # "Details", the line "Identity". Q-157: an installed program that says "Keep" only by its own entry wasn't checked, so no number.
    param($Record)
    if(Test-YumKeepByName -Record $Record){ return 'Identity: By its name, not checked' }
    $g={param([string]$p) if($null -ne $Record -and $null -ne $Record.PSObject.Properties[$p]){$Record.$p}else{$null} }
    $state=[string](& $g 'IdentityState'); if([string]::IsNullOrWhiteSpace($state)){ $state='Not recorded' }
    $sure=$(if($null -ne $Record.PSObject.Properties['IdentityConfidence']){[int]$Record.IdentityConfidence}else{[int](& $g 'Confidence')})
    return ('Identity: {0} ({1}% confidence)' -f (Get-YumLookupDetailWords -Text $state -Fallback 'Not recorded'),$sure)
}
function Get-YumOrganizeChoices {
    # 5.28.9 (CEO, C6): what the Organize menu offers. Label is what you see - the names the page itself uses (the Kind
    # column, the counters); Category / Placement / Action are the stored keys and stay exactly as they were.
    return @(
        [pscustomobject]@{Label='Game';Category='Games / Gaming';Placement='Games / Gaming';Action='Protect during gaming'}
        [pscustomobject]@{Label='Background app';Category='User Background Apps';Placement='User Background Apps';Action='Candidate only under memory pressure'}
        [pscustomobject]@{Label='App';Category='Identified Applications';Placement='Identified Applications';Action='Candidate under memory pressure when research supports it'}
        [pscustomobject]@{Label='Security program';Category='Security';Placement='Security';Action='Protect; never manage automatically'}
        [pscustomobject]@{Label='Driver or hardware';Category='Drivers / Hardware';Placement='Drivers / Hardware';Action='Protect; never manage automatically'}
        [pscustomobject]@{Label='Starts with Windows';Category='Startup Inventory';Placement='Startup Inventory';Action='Review startup behavior before changes'}
        [pscustomobject]@{Label='Not looked up yet';Category='Review Queue';Placement='Review Queue';Action='Research/review before management'}
        [pscustomobject]@{Label='Not identified';Category='Unknown / Quarantine';Placement='Unknown / Quarantine for Review';Action='Never manage automatically'}
    )
}

function Get-YumOrganizeLabel {
    # The plain name for a stored category (Get-YumOrganizeChoices); any other value in plain words (never a lookup word).
    param([string]$Category)
    $ch=@(Get-YumOrganizeChoices | Where-Object { $_.Category -eq $Category -or $_.Placement -eq $Category })
    if($ch.Count){ return [string]$ch[0].Label }
    return (Get-YumLookupDetailWords -Text $Category -Fallback 'Not identified')
}

function Test-YumMenuKey {
    # 5.28.9 (C5): the keys that open a right-click menu from the keyboard - the Menu (Apps) key and Shift+F10. Pure (tested).
    param([System.Windows.Input.Key]$Key,[System.Windows.Input.Key]$SystemKey=[System.Windows.Input.Key]::None,[System.Windows.Input.ModifierKeys]$Modifiers=[System.Windows.Input.ModifierKeys]::None)
    if($Key -eq [System.Windows.Input.Key]::Apps){ return $true }
    $f10=($Key -eq [System.Windows.Input.Key]::F10 -or ($Key -eq [System.Windows.Input.Key]::System -and $SystemKey -eq [System.Windows.Input.Key]::F10))
    return ($f10 -and (($Modifiers -band [System.Windows.Input.ModifierKeys]::Shift) -ne 0))
}

function Show-YumOrganizationMenuForItem {
    param([Parameter(Mandatory)]$Item,[Parameter(Mandatory)][hashtable]$State,[string]$Mode='Intelligence',[object]$PlacementTarget=$null,[switch]$Below)
    if($null -eq $Item){return}
    $menu=New-Object System.Windows.Controls.ContextMenu
    $header=New-Object System.Windows.Controls.MenuItem
    $header.Header='Mark this item as'
    $header.IsEnabled=$false
    [void]$menu.Items.Add($header)
    foreach($entry in @(Get-YumOrganizeChoices)){
        $mi=New-Object System.Windows.Controls.MenuItem
        $mi.Header=[string]$entry.Label
        $mi.Tag=@{Item=$Item;Category=$entry.Category;Placement=$entry.Placement;Action=$entry.Action;Label=$entry.Label;State=$State;Mode=$Mode}
        $mi.Add_Click({
            param($ms,$me)
            try {
                $t=$ms.Tag
                $org=Set-YumManualOrganization -Item $t.Item -Category $t.Category -Placement $t.Placement -ActionLane $t.Action
                $t.Item.Category=$org.Category
                $t.Item.Placement=$org.Placement
                $t.Item.ActionLane=$org.ActionLane
                $t.Item.Recommendation=$org.ActionLane
                $t.Item|Add-Member -NotePropertyName ManualOverride -NotePropertyValue $true -Force
                $t.Item|Add-Member -NotePropertyName ManualOrganizationUpdated -NotePropertyValue $org.Updated -Force
                if($t.Mode -eq 'Intelligence'){try{Update-YumIntelligenceList -State $t.State}catch{}}else{try{if($null -ne $t.State.ListView){$t.State.ListView.Items.Refresh()}}catch{}}
                if($null -ne $t.State.Details){$t.State.Details.Text=('Saved: {0} is marked as {1}. YUMRAM remembers this on future scans.' -f $t.Item.Name,$t.Label)}
                Set-YumFooter (' {0} is marked as {1}.' -f $t.Item.Name,$t.Label)
            } catch {Write-YumLogException -Context 'Manual organization failed' -Exception $_.Exception}
        })
        [void]$menu.Items.Add($mi)
    }
    $clear=New-Object System.Windows.Controls.MenuItem
    $clear.Header='Remove my choice'
    $clear.Tag=@{Item=$Item;State=$State;Mode=$Mode}
    $clear.Add_Click({
        param($ms,$me)
        try {
            $t=$ms.Tag
            $orgs=Load-YumManualOrganizations
            $identity=Get-YumRecordIdentityFields -Item $t.Item
            $key=Get-YumManualOrganizationKey -Name ([string]$t.Item.Name) -Path ([string]$t.Item.Path) -Publisher ([string]$t.Item.Publisher) -FileHash $identity.FileHash -SignerThumbprint $identity.SignerThumbprint
            $legacyKey=Get-YumManualOrganizationKey -Name ([string]$t.Item.Name) -Path ([string]$t.Item.Path) -Publisher ([string]$t.Item.Publisher)
            if($orgs.ContainsKey($key)){$orgs.Remove($key)}
            if($orgs.ContainsKey($legacyKey)){$orgs.Remove($legacyKey)}
            [void](Save-YumManualOrganizations -Organizations $orgs)
            try {
                $t.Item.Risk='Review'
                $t.Item.Category='Review Queue'
                $t.Item.Placement='Review Queue'
                $t.Item.ActionLane='Review before management'
                $t.Item.Recommendation='Research/review before management'
                $t.Item.ManualOverride=$false
                $t.Item.ManualOrganizationUpdated=''
                $t.Item.ResearchStatus='Review'
                $t.Item.ResearchComplete=$false
                $t.Item.ResearchPerformed=$false
                $t.Item.ResearchExhausted=$false
                $t.Item.ResearchErrorState=''
            } catch {}
            try{
                if($null -ne $script:Yum.IntelligenceDb -and $script:Yum.IntelligenceDb -is [hashtable]){
                    $dbKey=[string]$t.Item.Key
                    if(-not [string]::IsNullOrWhiteSpace($dbKey)){$script:Yum.IntelligenceDb[$dbKey]=$t.Item;[void](Save-YumIntelligenceDb -Database $script:Yum.IntelligenceDb)}
                }
            }catch{}
            if($t.Mode -eq 'Intelligence'){
                try{Update-YumIntelligenceList -State $t.State}catch{}
            }else{try{if($null -ne $t.State.ListView){$t.State.ListView.Items.Refresh()}}catch{}}
            if($null -ne $t.State.Details){$t.State.Details.Text=('Your choice for {0} is removed. Press Identify programs to look it up again.' -f $t.Item.Name)}
            Set-YumFooter (' Your choice for {0} is removed.' -f $t.Item.Name)
        } catch {Write-YumLogException -Context 'Manual organization clear failed' -Exception $_.Exception}
    })
    [void]$menu.Items.Add((New-Object System.Windows.Controls.Separator))
    [void]$menu.Items.Add($clear)
    if($null -ne $PlacementTarget){$menu.PlacementTarget=$PlacementTarget}elseif($null -ne $State.ListView){$menu.PlacementTarget=$State.ListView}
    if($Below){ $menu.Placement=[System.Windows.Controls.Primitives.PlacementMode]::Bottom }   # opened from the keyboard or the Organize button
    $menu.IsOpen=$true
    return $menu
}

function Add-YumOrganizationContextMenu {
    param([Parameter(Mandatory)][System.Windows.Controls.ListView]$ListView,[Parameter(Mandatory)][hashtable]$State,[string]$Mode='Intelligence')
    # WPF callbacks execute after this function's local scope has ended. Capture the
    # required values explicitly so PowerShell 5.1 cannot lose $State/$Mode.
    $stateRef=$State
    $modeRef=$Mode
    $handler = {
        param($sender,$eventArgs)
        try {
            $source=$eventArgs.OriginalSource -as [System.Windows.DependencyObject]
            $itemContainer=$null
            while($null -ne $source){
                if($source -is [System.Windows.Controls.ListViewItem]){$itemContainer=$source;break}
                try{$source=[System.Windows.Media.VisualTreeHelper]::GetParent($source)}catch{$source=$null}
            }
            if($null -ne $itemContainer){$sender.SelectedItem=$itemContainer.DataContext}
            $item=$sender.SelectedItem
            if($null -eq $item){return}
            [void](Show-YumOrganizationMenuForItem -Item $item -State $stateRef -Mode $modeRef -PlacementTarget $sender)
            $eventArgs.Handled=$true
        }catch{Write-YumLogException -Context 'Organization context menu failed' -Exception $_.Exception}
    }.GetNewClosure()
    $ListView.Add_MouseRightButtonUp($handler)
    # 5.28.9 (C5): the keyboard opens the same menu for the selected item - the Menu key or Shift+F10.
    $keys = {
        param($sender,$eventArgs)
        try {
            if(-not (Test-YumMenuKey -Key $eventArgs.Key -SystemKey $eventArgs.SystemKey -Modifiers ([System.Windows.Input.Keyboard]::Modifiers))){return}
            $item=$sender.SelectedItem
            if($null -eq $item){return}
            $target=$null; try{$target=$sender.ItemContainerGenerator.ContainerFromItem($item)}catch{}
            if($null -eq $target){$target=$sender}
            [void](Show-YumOrganizationMenuForItem -Item $item -State $stateRef -Mode $modeRef -PlacementTarget $target -Below)
            $eventArgs.Handled=$true
        }catch{Write-YumLogException -Context 'Organization menu from the keyboard failed' -Exception $_.Exception}
    }.GetNewClosure()
    $ListView.Add_PreviewKeyDown($keys)
}

function Add-YumOrganizeButton {
    # 5.28.9 (C5): a visible "Organize…" button next to the list's own buttons (before -NextTo, in its grid) that opens the
    # same menu for the selected item. Off while nothing is selected. Returns the button.
    param([Parameter(Mandatory)][System.Windows.Controls.ListView]$ListView,[Parameter(Mandatory)][hashtable]$State,[Parameter(Mandatory)]$NextTo,[string]$Mode='Intelligence')
    $grid=$NextTo.Parent -as [System.Windows.Controls.Grid]
    if($null -eq $grid){return $null}
    $col=[System.Windows.Controls.Grid]::GetColumn($NextTo)
    $cd=New-Object System.Windows.Controls.ColumnDefinition; $cd.Width=[System.Windows.GridLength]::Auto
    $grid.ColumnDefinitions.Insert($col,$cd)
    foreach($c in @($grid.Children)){ $cc=[System.Windows.Controls.Grid]::GetColumn($c); if($cc -ge $col){ [System.Windows.Controls.Grid]::SetColumn($c,$cc+1) } }
    $b=New-Object System.Windows.Controls.Button
    $b.Content='Organize'+[char]0x2026
    try{ $b.Style=$NextTo.Style }catch{}
    $b.Margin=New-Object System.Windows.Thickness(0,0,8,0)
    $b.ToolTip='Mark the selected item as a game, an app, a background app and more. You can also right-click an item, or press the Menu key or Shift+F10.'
    [System.Windows.Automation.AutomationProperties]::SetName($b,'Organize the selected item')
    [System.Windows.Controls.Grid]::SetColumn($b,$col)
    [void]$grid.Children.Add($b)
    $b.IsEnabled=($null -ne $ListView.SelectedItem)
    $b.Tag=@{ListView=$ListView;State=$State;Mode=$Mode}
    $b.Add_Click({ param($s,$e) try{ $x=$s.Tag; $item=$x.ListView.SelectedItem; if($null -eq $item){return}; [void](Show-YumOrganizationMenuForItem -Item $item -State $x.State -Mode $x.Mode -PlacementTarget $s -Below) }catch{ Write-YumLogException -Context 'Organize button failed' -Exception $_.Exception } })
    $btn=$b
    $ListView.Add_SelectionChanged({ param($s,$e) try{ $btn.IsEnabled=($null -ne $s.SelectedItem) }catch{} }.GetNewClosure())
    return $b
}



function Get-YumIntelligenceMergedRecords {
    param([hashtable]$State)
    $byIdentity=@{}
    $order=New-Object System.Collections.Generic.List[string]
    try {
        Wait-YumIntelligenceDbPreload; if($null -eq $script:Yum.IntelligenceDb -or -not ($script:Yum.IntelligenceDb -is [hashtable])){ [void](Load-YumIntelligenceDb) }
    } catch { Write-YumLogException -Context 'Intelligence database load during view refresh failed' -Exception $_ }
    if($null -eq $script:Yum.IntelligenceDb -or -not ($script:Yum.IntelligenceDb -is [hashtable])){ $script:Yum.IntelligenceDb=@{} }

    $sources=New-Object System.Collections.Generic.List[object]
    if($null -ne $State.Data -and $null -ne $State.Data.PSObject.Properties['Records']){ foreach($r in @($State.Data.Records)){[void]$sources.Add($r)} }
    foreach($r in $script:Yum.IntelligenceDb.Values){if($null -ne $r){[void]$sources.Add($r)}}

    foreach($record in $sources){
        if($null -eq $record){continue}
        try { [void](Ensure-YumIntelligenceRecordSchema -Record $record) } catch { continue }
        try {
            $stable='';try{$stable=[string](Get-YumStableIntelligenceKey -Record $record)}catch{}
            $identityKey=if(-not [string]::IsNullOrWhiteSpace($stable)){$stable}else{[string]$record.Key}
            if([string]::IsNullOrWhiteSpace($identityKey)){continue}
            if(-not $byIdentity.ContainsKey($identityKey)){
                $byIdentity[$identityKey]=$record
                [void]$order.Add($identityKey)
            } elseif([bool]$record.Live -and -not [bool]$byIdentity[$identityKey].Live){
                $byIdentity[$identityKey]=$record
            }
        } catch { Write-YumLogException -Context 'Intelligence view record merge failed' -Exception $_.Exception }
    }

    $final=New-Object System.Collections.Generic.List[object]
    # 5.16.1: with no saved manual decisions the per-record lookup can only answer "none" - do only what
    # Apply-YumManualOrganizationToRecord does in that case (clear an old 'Review Queue' override).
    $noManual=$false;try{$mo=Load-YumManualOrganizations;$noManual=($null -eq $mo -or $mo.Count -eq 0)}catch{}
    foreach($identityKey in $order){
        $record=$byIdentity[$identityKey]
        if($null -eq $record){continue}
        try{
            if(-not [bool]$record.Live){
                $record.StateText='Saved'
                if([string]::IsNullOrWhiteSpace([string]$record.Reason)){$record.Reason='Saved earlier; not running or installed right now.'}
                $record.Memory='—';$record.CPU='—';$record.PID='—'
            } else { $record.StateText='LIVE' }
            if($noManual){ try{if($null -ne $record.PSObject.Properties['ManualOverride'] -and [bool]$record.ManualOverride -and [string]$record.Category -eq 'Review Queue'){$record.ManualOverride=$false}}catch{} }
            else{ [void](Apply-YumManualOrganizationToRecord -Record $record) }
            [void]$final.Add($record)
        }catch{Write-YumLogException -Context 'Intelligence view record finalize failed' -Exception $_.Exception}
    }
    return @($final.ToArray())
}

function Refresh-YumIntelligenceView {
    param([Parameter(Mandatory)][hashtable]$State)
    try {
        $merged=@(Get-YumIntelligenceMergedRecords -State $State)
        $timestamp=if($null -ne $State.Data -and $null -ne $State.Data.PSObject.Properties['Timestamp']){$State.Data.Timestamp}else{Get-Date}
        $pc=if($null -ne $State.Data -and $null -ne $State.Data.PSObject.Properties['ProcessCount']){[int]$State.Data.ProcessCount}else{0}
        $sc=if($null -ne $State.Data -and $null -ne $State.Data.PSObject.Properties['ServiceCount']){[int]$State.Data.ServiceCount}else{0}
        $ac=if($null -ne $State.Data -and $null -ne $State.Data.PSObject.Properties['AppCount']){[int]$State.Data.AppCount}else{0}
        $errors=if($null -ne $State.Data -and $null -ne $State.Data.PSObject.Properties['Errors']){@($State.Data.Errors)}else{@()}
        $State.Data=[pscustomobject]@{Records=$merged;Timestamp=$timestamp;ProcessCount=$pc;ServiceCount=$sc;AppCount=$ac;Errors=$errors;Status='Completed';DurationMs=0;SavedCount=[int]$script:Yum.IntelligenceDb.Count;DatabaseCount=[int]$script:Yum.IntelligenceDb.Count}
        Update-YumIntelligenceList -State $State
        if($null -ne $State.DatabaseStatus){$State.DatabaseStatus.Text=('Local profile loaded • {0:N0} saved records • {1:N0} visible' -f [int]$script:Yum.IntelligenceDb.Count,$merged.Count)}
        if($null -ne $State.Summary){$State.Summary.Text=('View refreshed • {0} total records available. No scan was started.' -f $merged.Count)}
        Set-YumFooter (' What''s on my PC refreshed • {0} programs listed.' -f $merged.Count)
        return $true
    } catch {
        Write-YumLogException -Context 'Intelligence view refresh failed' -Exception $_.Exception
        if($null -ne $State.Summary){$State.Summary.Text='Your saved program list could not be loaded. Close this window and open it again.'}
        Set-YumFooter ' What''s on my PC could not refresh.'
        return $false
    }
}

function Get-YumComboItemKey {
    # 5.28.8: a list entry's code name - its Tag when it has one ("Not looked up yet" is shown, "Review Queue" is meant),
    # else its text.
    param($Item)
    if($null -eq $Item){ return '' }
    if($null -ne $Item.Tag -and [string]$Item.Tag){ return [string]$Item.Tag }
    return [string]$Item.Content
}

function Set-YumIntelligenceFilter {
    # Selects the Show entry whose text is $Name (summary-card click). The Filter's own
    # SelectionChanged handler then rebuilds the list and moves the card highlight.
    param($State,[string]$Name)
    if($null -eq $State -or [string]::IsNullOrWhiteSpace($Name)){return}
    foreach($item in @($State.Filter.Items)){
        if((Get-YumComboItemKey $item) -eq $Name){
            if($State.Filter.SelectedItem -eq $item){Update-YumIntelligenceList -State $State -Force;Update-YumIntelligenceCardHighlight -State $State}
            else{$State.Filter.SelectedItem=$item}
            return
        }
    }
}

function Update-YumIntelligenceCardHighlight {
    param($State)
    if($null -eq $State -or -not $State.ContainsKey('CounterStrip') -or $null -eq $State.CounterStrip){return}
    $current='';try{$current=Get-YumComboItemKey $State.Filter.SelectedItem}catch{}
    if($current -eq 'Overview'){$current='All Items'}
    $accent=$null;try{$accent=[System.Windows.Application]::Current.Resources['Accent']}catch{}
    if($null -eq $accent){$accent=Get-YumBrush '#A855F7'}
    foreach($card in @($State.CounterStrip.Children)){
        if([string]$card.Tag -eq $current){$card.BorderBrush=$accent;$card.BorderThickness=[System.Windows.Thickness]::new(2)}
        else{$card.ClearValue([System.Windows.Controls.Border]::BorderBrushProperty);$card.ClearValue([System.Windows.Controls.Border]::BorderThicknessProperty)}
    }
}

function Get-YumRecordKindText {
    # "What's on my PC", the line under the name: what kind of thing it is. Q-156 (D-047, addendum 11): something shown from the saved
    # list says so. The words are QA's. Whether it runs is said only once a scan has looked, and only if that one didn't stop at its limit.
    param($Record,$Data=$null)
    $g={param($o,[string]$p) if($null -ne $o -and $null -ne $o.PSObject.Properties[$p]){$o.$p}else{$null} }
    $src=[string](& $g $Record 'Source'); $most=500; try{ $most=[math]::Max(500,[int]$script:Yum.Config['ScannerMaxItems']) }catch{}   # the scan stops there, and doesn't know about the rest
    $seen=[int](& $g $Data $(if($src -eq 'Service'){'ServiceCount'}else{'ProcessCount'}))
    $saved=($null -ne $Record.PSObject.Properties['Live'] -and -not [bool]$Record.Live); $looked=($seen -gt 0 -and $seen -lt $most)
    switch($src){
        'Process'{ if(-not $saved){'Running program'}elseif($looked){'Not running now, saved answer'}else{'Program, saved answer'} }
        'Service'{ if(-not $saved){'Windows service (runs in the background)'}elseif($looked){'Windows service, not running now, saved answer'}else{'Windows service, saved answer'} }
        'App'{'Store app'}
        'Program'{'Installed program'}
        'Startup'{'Starts with Windows'}
        default{$src}
    }
}
function Update-YumIntelligenceSelectionPanel {
    param($State)
    if($null -eq $State){return}
    $r=$State.ListView.SelectedItem
    $has=($null -ne $r)
    foreach($n in 'ResearchCard','DecisionCard'){if($State.ContainsKey($n) -and $null -ne $State[$n]){$State[$n].IsEnabled=$has}}
    $get={param($o,[string]$p) if($null -ne $o -and $null -ne $o.PSObject.Properties[$p] -and $null -ne $o.$p){[string]$o.$p}else{''}}
    if(-not $has){
        if($null -ne $State.SelectedName){$State.SelectedName.Text='Nothing selected'}
        if($null -ne $State.SelectedMeta){$State.SelectedMeta.Text='Select an item in the list to see what it is, how YUMRAM knows, and what it will do with it.'}
        try{ $State.SelectedAdvice.Text='—';$State.SelectedAdviceWhy.Text='';if($null -ne $State['SelectedPurpose']){$State.SelectedPurpose.Text='—'};$State.OpenLocation.IsEnabled=$false;$State.SearchOnline.IsEnabled=$false }catch{}
        return
    }
    if($null -ne $State.SelectedName){$State.SelectedName.Text=(& $get $r 'Name')}
    $srcWord=[string](Get-YumRecordKindText -Record $r -Data $State['Data'])
    $meta=@(@($srcWord,(& $get $r 'Publisher'))|Where-Object{-not [string]::IsNullOrWhiteSpace($_) -and $_ -notmatch '^(Unknown|Unsigned)'})
    # 5.15.2 (user report: a friend did not know what things were for / which device): plain "what is it for".
    try{ if($null -ne $State['SelectedPurpose']){
        $pp=Get-YumPurpose -Name (& $get $r 'Name') -Path (& $get $r 'Path') -Publisher (& $get $r 'Publisher') -DisplayName (& $get $r 'DisplayName') -PartOfWindows:(Test-YumPartOfWindows -Record $r)
        $State.SelectedPurpose.Text=if($pp.Text){$pp.Text}elseif((Get-YumRecordAdvice -Record $r).Label -eq 'Keep'){ if(Test-YumKeepByEntry -Record $r){'By its name, something that Windows, a device or other programs use.'}else{'Part of Windows or your hardware. Windows needs it to work normally.'} }else{'No description found on this PC. "Search the web" looks for it in your browser.'} } }catch{}
    if($null -ne $State.SelectedMeta){$State.SelectedMeta.Text=($meta -join '  •  ')}
    # 5.15.2: one clear piece of advice + open file location / look it up online.
    try{
        $adv=Get-YumRecordAdvice -Record $r
        $State.SelectedAdvice.Text=$adv.Label;$State.SelectedAdvice.Foreground=Get-YumBrush $adv.Color
        $State.SelectedAdviceBadge.BorderBrush=Get-YumBrush $adv.Color;$State.SelectedAdviceBadge.BorderThickness=New-Object System.Windows.Thickness 1
        $known=(& $get $r 'KnownApp');$State.SelectedAdviceWhy.Text=if($known){'{0} — {1}' -f $known,$adv.Why}else{$adv.Why}
        $State.OpenLocation.IsEnabled=(-not [string]::IsNullOrWhiteSpace((& $get $r 'Path')))
        $State.SearchOnline.IsEnabled=$true
    }catch{}
    # Start the decision from the item's current category (instead of always "Games / Gaming").
    $cat=(& $get $r 'Category');$placement=(& $get $r 'Placement');$idx=-1;$i=0
    foreach($item in @($State.ManualCategory.Items)){$c=Get-YumComboItemKey $item;if($c -eq $cat -or $c -eq $placement -or ($c -eq 'Unknown / Quarantine' -and $placement -like 'Unknown*')){$idx=$i;break};$i++}
    $State.ManualCategory.SelectedIndex=$idx
}

function Show-YumIntelligence {
    param([ValidateSet('All','Apps','Games','Protected','Background','Services','Review','Unknown')][string]$InitialFilter='All')
    try {
        if($null -ne $script:Yum.IntelligenceWindow){
            try {
                if(Test-YumPageAlive -Window $script:Yum.IntelligenceWindow){
                    $existing=$script:Yum.IntelligenceWindow.Tag
                    $desired = switch($InitialFilter){'Apps'{'Apps'};'Background'{'Apps'};'Games'{'Games'};'Protected'{'Protected'};'Services'{'Services'};'Review'{'Review Queue'};'Unknown'{'Unknown'};default{'All Items'}}
                    for($i=0;$i -lt $existing.Filter.Items.Count;$i++){if((Get-YumComboItemKey $existing.Filter.Items[$i]) -eq $desired){$existing.Filter.SelectedIndex=$i;break}}
                    $script:Yum.IntelligenceWindow.Title = if($InitialFilter -eq 'All'){'YUMRAM - What''s on my PC'}else{('YUMRAM - What''s on my PC — {0}' -f $InitialFilter)}
                    try{ Show-YumKeepRepair -State $existing; Show-YumPartNotices -State $existing }catch{}
                    if($script:Yum.IntelligenceWindow.IsVisible){$script:Yum.IntelligenceWindow.Activate()}else{Open-YumPage -Key 'Intelligence'}
                    return
                }
            } catch { $script:Yum.IntelligenceWindow=$null }
        }
        $path=Join-Path $script:Yum.Root 'UI\Xaml\Intelligence.xaml'
        if(-not (Test-Path -LiteralPath $path)){throw "Missing intelligence XAML: $path"}
        [xml]$xaml=Read-YumXamlText -Path $path
        $reader=New-Object System.Xml.XmlNodeReader $xaml
        $window=[Windows.Markup.XamlReader]::Load($reader)
        if($null -eq $window){throw 'Intelligence window could not be created.'}

        $state=@{
            Window=$window
            ListView=$window.FindName('IntelligenceResults'); Filter=$window.FindName('Filter'); Search=$window.FindName('Search')
            Refresh=$window.FindName('Refresh'); RefreshView=$window.FindName('RefreshView'); RunResearch=$window.FindName('RunResearch'); ResearchSelected=$window.FindName('ResearchSelected'); Close=$window.FindName('Close'); ApplyOrganization=$window.FindName('ApplyOrganization'); ClearOrganization=$window.FindName('ClearOrganization'); ManualCategory=$window.FindName('ManualCategory'); ManualOrganizationStatus=$window.FindName('ManualOrganizationStatus')
            Details=$window.FindName('Details'); Summary=$window.FindName('Summary'); LastScan=$window.FindName('LastScan')
            KeepRepaired=$window.FindName('KeepRepaired'); KeepRepairSeen=$false; KeepCheck=$false; PartNotices=$window.FindName('PartNotices')
            Busy=$false; ResearchBusy=$false; ResearchRunId=''; ForceFreshResearch=$false; ResearchConcurrency=1; ResearchProgressCount=0; ResearchProgressText='Ready'; ResearchPendingManual=$false; Data=$null; Timer=$null; SearchTimer=$null; LastListSignature='';LastRenderedRevision=-1
            ScannedCount=$window.FindName('ScannedCount'); ReviewCount=$window.FindName('ReviewCount'); ResearchingCount=$window.FindName('ResearchingCount'); ResolvedCount=$window.FindName('ResolvedCount'); UnknownCount=$window.FindName('UnknownCount'); ProtectedCount=$window.FindName('ProtectedCount'); CachedCount=$window.FindName('CachedCount'); ResearchErrorCount=$window.FindName('ResearchErrorCount')
            OverviewMessage=$window.FindName('OverviewMessage'); DatabaseStatus=$window.FindName('DatabaseStatus'); DatabaseCount=$window.FindName('DatabaseCount'); ResearchProgress=$window.FindName('ResearchProgress'); ActivityStatus=$window.FindName('ActivityStatus'); ActivityDetail=$window.FindName('ActivityDetail'); ActivityProgress=$window.FindName('ActivityProgress'); ActivityCard=$window.FindName('ActivityCard'); ActivityPercent=$window.FindName('ActivityPercent'); SelectedResearch=$window.FindName('SelectedResearch'); SelectedAction=$window.FindName('SelectedAction'); SelectedAdvice=$window.FindName('SelectedAdvice'); SelectedAdviceBadge=$window.FindName('SelectedAdviceBadge'); SelectedAdviceWhy=$window.FindName('SelectedAdviceWhy'); SelectedPurpose=$window.FindName('SelectedPurpose'); OpenLocation=$window.FindName('OpenLocation'); SearchOnline=$window.FindName('SearchOnline')
        }
        try {
            # 5.15.9: the in-memory database is authoritative (only Save-/Load-YumIntelligenceDb touch the file); reloading it here cost 0.6 s.
            Wait-YumIntelligenceDbPreload; if($null -eq $script:Yum.IntelligenceDb -or -not ($script:Yum.IntelligenceDb -is [hashtable])){ [void](Load-YumIntelligenceDb) }
            if($null -eq $script:Yum.IntelligenceDb -or -not ($script:Yum.IntelligenceDb -is [hashtable])){$script:Yum.IntelligenceDb=@{}}
            $initial=[pscustomobject]@{Records=@();Timestamp=Get-Date;ProcessCount=0;ServiceCount=0;AppCount=0;Errors=@();SavedCount=[int]$script:Yum.IntelligenceDb.Count;DatabaseCount=[int]$script:Yum.IntelligenceDb.Count;Status='Completed';DurationMs=0}
            $state.Data=$initial
            # Load every persisted record defensively; one corrupt legacy item must never blank the page.
            $tmp=New-Object System.Collections.Generic.List[object]
            # Q-140: answers saved before 5.29.3 can be wrong about parts of Windows. The page checks them by itself before it shows them.
            $state.KeepCheck=(Test-YumSavedAnswersOld -Items @($script:Yum.IntelligenceDb.Values))
            foreach($saved in @($script:Yum.IntelligenceDb.Values)){
                if($null -eq $saved -or $state.KeepCheck){continue}
                try{
                    [void](Ensure-YumIntelligenceRecordSchema -Record $saved)
                    $saved.Live=$false;$saved.StateText='Saved';$saved.Memory='—';$saved.CPU='—';$saved.PID='—'
                    if([string]::IsNullOrWhiteSpace([string]$saved.Reason)){$saved.Reason='Saved earlier; not running or installed right now.'}
                    [void]$tmp.Add($saved)
                }catch{Write-YumLogException -Context ('Saved Intelligence record skipped during initial load: {0}' -f [string]$saved.Name) -Exception $_.Exception}
            }
            $state.Data.Records=@($tmp.ToArray())
        } catch {
            Write-YumLogException -Context 'Initial Intelligence database load failed' -Exception $_.Exception
            $state.Data=[pscustomobject]@{Records=@();Timestamp=Get-Date;ProcessCount=0;ServiceCount=0;AppCount=0;Errors=@('Your saved program list could not be loaded');SavedCount=0;DatabaseCount=0;Status='Completed';DurationMs=0}
        }
        foreach($name in @('ListView','Filter','Search','Refresh','RefreshView','RunResearch','ResearchSelected','Close','ApplyOrganization','ClearOrganization','ManualCategory','ManualOrganizationStatus','Details','Summary','LastScan','ScannedCount','ReviewCount','ResearchingCount','ResolvedCount','UnknownCount','ProtectedCount','CachedCount','ResearchErrorCount','OverviewMessage','DatabaseStatus','DatabaseCount','ResearchProgress','ActivityStatus','ActivityDetail','ActivityProgress','SelectedResearch','SelectedAction')){
            if($null -eq $state[$name]){throw "Intelligence UI control missing: $name"}
        }
        foreach($c in @($state.Filter,$state.Search,$state.Refresh,$state.RefreshView,$state.RunResearch,$state.ResearchSelected,$state.Close,$state.ApplyOrganization,$state.ClearOrganization,$state.ManualCategory)){$c.Tag=$state}
        $state['ListView'].Tag=$state
        if($null -ne $state.PartNotices){
            $state.PartNotices.Tag=$state
            $state.PartNotices.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent,[System.Windows.RoutedEventHandler]{ param($s,$e) try{ Set-YumPartNoticeAnswer -State $s.Tag -Item $e.OriginalSource.DataContext -Keep:([string]$e.OriginalSource.Tag -eq 'Keep') }catch{ Write-YumLogException -Context 'The notice about a part of Windows failed' -Exception $_.Exception } })
        }
        try { Add-YumOrganizationContextMenu -ListView $state.ListView -State $state -Mode 'Intelligence' } catch { Write-YumLogException -Context 'Intelligence organization menu attach failed' -Exception $_.Exception }
        # 5.28.9 (C6): "Your decision" shows the same plain names as the Organize menu; each item keeps its stored key as Tag.
        try { foreach($ci in @($state.ManualCategory.Items)){ $k=Get-YumComboItemKey $ci; $ch=@(Get-YumOrganizeChoices | Where-Object { $_.Category -eq $k }); if($ch.Count){ $ci.Tag=$k; $ci.Content=[string]$ch[0].Label } } } catch { Write-YumLogException -Context 'Your decision names failed' -Exception $_.Exception }
        try { [void](Add-YumOrganizeButton -ListView $state.ListView -State $state -NextTo $state.RefreshView -Mode 'Intelligence') } catch { Write-YumLogException -Context 'Organize button failed to attach' -Exception $_.Exception }
        $window.Tag=$state
        $script:Yum.IntelligenceWindow=$window
        try{ Show-YumPartNotices -State $state }catch{ Write-YumLogException -Context 'The notice about a part of Windows failed' -Exception $_.Exception }

        $state.Refresh.Add_Click({
            param($s,$e)
            try {
                $ctx=$s.Tag
                if($ctx.Busy -or $ctx.ResearchBusy){return}
                $ctx.ForceFreshResearch=$false;$ctx.KeepCheck=$false
                $ctx.Summary.Text='Identifying programs. Ones YUMRAM cannot name yet are checked as part of this.'
                try{$ctx.ActivityStatus.Text='Scanning system';$ctx.ActivityDetail.Text='Reading processes, services, apps and startup entries, and what identifies them…';$ctx.ActivityProgress.IsIndeterminate=$true;$ctx.ActivityProgress.Value=0;$ctx.Refresh.Content=' Scanning…';$ctx.RunResearch.IsEnabled=$false}catch{}
                Start-YumIntelligenceScanAsync -State $ctx
            } catch { Write-YumLogException -Context 'Manual Intelligence Scan failed' -Exception $_.Exception; $s.Tag.Summary.Text='Identifying programs could not start. Press Identify programs to try again.'; $s.Tag.Busy=$false }
        })
        # 5.24.0 (user: "reload button doesn't work and the check is so fast"): Reload only re-read the saved list, so it
        # looked dead; Run scan re-uses earlier research, so it is quick. This button now re-checks everything for real.
        $state.RefreshView.Add_Click({param($s,$e)try{
            $ctx=$s.Tag; if($ctx.Busy -or $ctx.ResearchBusy){ Set-YumFooter 'What''s on my PC is still working - Identify all again is available when it finishes.'; return }
            $ans=[System.Windows.MessageBox]::Show($script:Yum.Window,"Check every program again from scratch?`n`nYUMRAM scans again and looks up each program, service and app anew (signatures, files, installed programs, and the web if ""Look up unknown programs online"" is on), without what it remembered. This takes a few minutes; you can keep using YUMRAM meanwhile.",'YUMRAM - Re-check all',[System.Windows.MessageBoxButton]::OKCancel,[System.Windows.MessageBoxImage]::Question)
            if($ans -ne [System.Windows.MessageBoxResult]::OK){ return }
            $ctx.ForceFreshResearch=$true; $ctx.RecheckAll=$true; $ctx.KeepCheck=$false
            $ctx.Summary.Text='Checking everything again from scratch - scanning, then looking up every program again.'
            try{$ctx.ActivityStatus.Text='Scanning system';$ctx.ActivityDetail.Text='Collecting processes, services, apps and startup entries…';$ctx.ActivityProgress.IsIndeterminate=$true;$ctx.ActivityProgress.Value=0;$ctx.Refresh.Content=' Scanning…';$ctx.RunResearch.IsEnabled=$false}catch{}
            Start-YumIntelligenceScanAsync -State $ctx
        }catch{ Write-YumLogException -Context 'Intelligence re-check all failed' -Exception $_.Exception; $s.Tag.Busy=$false; $s.Tag.RecheckAll=$false }})

        $state.Filter.Add_SelectionChanged({param($s,$e)try{Update-YumIntelligenceList -State $s.Tag -Force}catch{Write-YumLogException -Context 'Intelligence filter failed' -Exception $_.Exception};try{Update-YumIntelligenceCardHighlight -State $s.Tag}catch{}})
        # 5.4: summary cards switch the Show filter; the selected item gets a header; the decision panel
        # starts from the item's current category and is disabled until something is selected.
        foreach($n in @('CounterStrip','ResultCount','SelectedName','SelectedMeta','ResearchCard','DecisionCard')){$state[$n]=$window.FindName($n)}
        if($null -ne $state.CounterStrip){
            foreach($card in @($state.CounterStrip.Children)){
                $card.Add_Click({param($s,$e)try{Set-YumIntelligenceFilter -State $script:Yum.IntelligenceWindow.Tag -Name ([string]$s.Tag)}catch{Write-YumLogException -Context 'Intelligence card filter failed' -Exception $_.Exception}})
            }
        }
        $state['ListView'].Add_SelectionChanged({param($s,$e)try{Update-YumIntelligenceSelectionPanel -State $s.Tag}catch{Write-YumLogException -Context 'Intelligence selection panel failed' -Exception $_.Exception}})
        $state.SearchTimer=New-Object System.Windows.Threading.DispatcherTimer
        $state.SearchTimer.Interval=[TimeSpan]::FromMilliseconds(250)
        $state.SearchTimer.Tag=$state
        $state.SearchTimer.Add_Tick({param($s,$e)$s.Stop();try{Update-YumIntelligenceList -State $s.Tag -Force}catch{Write-YumLogException -Context 'Intelligence debounced search failed' -Exception $_.Exception}})
        $state.Search.Add_TextChanged({param($s,$e)try{$timer=$s.Tag.SearchTimer;if($null -ne $timer){$timer.Stop();$timer.Start()}}catch{Write-YumLogException -Context 'Intelligence search debounce failed' -Exception $_.Exception}})
        $state['ListView'].Add_SelectionChanged({
            param($s,$e)
            try {
                $ctx=$s.Tag
                if($null -ne $s.SelectedItem -and $null -ne $ctx){
                    $r=$s.SelectedItem
                    try{[void](Ensure-YumIntelligenceRecordSchema -Record $r)}catch{Write-YumLogException -Context 'Intelligence selection schema normalization failed' -Exception $_.Exception}
$stateLabel=if($null -ne $r.StateText){[string]$r.StateText}else{if($r.Live){'LIVE'}else{'Saved'}};$manual=if($null -ne $r.PSObject.Properties['ManualOverride'] -and [bool]$r.ManualOverride){'YES'}else{'NO'};$sources=if($null -ne $r.PSObject.Properties['ResearchSources']){(@($r.ResearchSources) -join ', ')}else{''};$links=if($null -ne $r.PSObject.Properties['ResearchLinks']){(@($r.ResearchLinks) -join '
')}else{''};$unknownReason=[string]$r.UnknownReason;if([string]::IsNullOrWhiteSpace($unknownReason)){$unknownReason=[string]$r.ResearchReason};$hash='';try{if($null -ne $r.PSObject.Properties['FileHash']){$hash=[string]$r.FileHash}}catch{};if([string]::IsNullOrWhiteSpace($hash)){$hash='Not calculated yet'};$signature='Unknown';try{if($null -ne $r.PSObject.Properties['Signature']){$signature=[string]$r.Signature};if([string]::IsNullOrWhiteSpace($signature) -and $null -ne $r.PSObject.Properties['SignerThumbprint']){$signature=[string]$r.SignerThumbprint}}catch{};if([string]::IsNullOrWhiteSpace($signature)){$signature='Unknown'};$ctx.Details.Text=("State: {0}`nName: {1}`nCategory: {2}`nPlacement: {3}`nPublisher: {4}`n{5}`nSignature: {6}`nSHA-256: {7}`nManual override: {8}`nWhy: {9}`nWhy not identified: {10}`nSources: {11}" -f $stateLabel,$r.Name,(Get-YumOrganizeLabel ([string]$r.Category)),(Get-YumOrganizeLabel ([string]$r.Placement)),$r.Publisher,(Get-YumIdentityText -Record $r),$signature,$hash,$manual,(Get-YumLookupDetailWords -Text ([string]$r.Reason)),(Get-YumLookupDetailWords -Text $unknownReason),(Get-YumLookupDetailWords -Text $sources -Fallback 'YUMRAM''s own list'));if($null -ne $ctx.SelectedResearch){$liveStage=if($null -ne $r.PSObject.Properties['ResearchProgressStage']){[string]$r.ResearchProgressStage}else{''};$liveMessage=if($null -ne $r.PSObject.Properties['ResearchProgressMessage']){[string]$r.ResearchProgressMessage}else{''};$liveLine=if(-not [string]::IsNullOrWhiteSpace($liveStage)){("`nNow: {0}" -f (Get-YumResearchStageWords -Stage $liveStage))}else{''};$ctx.SelectedResearch.Text=((Format-YumResearchSummary -Record $r)+$liveLine)};if($null -ne $ctx.SelectedAction){$doing=Get-YumRecordActionWords -Record $r;$ctx.SelectedAction.Text=$(if($doing){$doing}else{'—'})}};try{if($null -ne $ctx.ManualOrganizationStatus){$ctx.ManualOrganizationStatus.Text=if([bool]$r.ManualOverride){('Your choice: ' + (Get-YumOrganizeLabel -Category ([string]$r.Category)))}else{'No choice made - YUMRAM decides.'}}}catch{}
            } catch { Write-YumLogException -Context 'Intelligence selection update failed' -Exception $_.Exception }
        })

        $state.ApplyOrganization.Add_Click({param($s,$e)try{
            $ctx=$s.Tag; $item=$ctx.ListView.SelectedItem
            if($null -eq $item){$ctx.ManualOrganizationStatus.Text='Select an item in the list first.';return}
            $cat=Get-YumComboItemKey $ctx.ManualCategory.SelectedItem
            if([string]::IsNullOrWhiteSpace($cat)){$ctx.ManualOrganizationStatus.Text='Choose what this item is first.';return}
            # 5.5: choosing Review Queue is the same as Reset (it used to save a permanent 'review' override that
            # also blocked research, so the item stayed Unknown forever).
            if($cat -eq 'Review Queue'){$ctx.ClearOrganization.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)));return}
            $placement=switch($cat){'Games / Gaming'{'Games / Gaming'};'User Background Apps'{'User Background Apps'};'Identified Applications'{'Identified Applications'};'Security'{'Security'};'Drivers / Hardware'{'Drivers / Hardware'};'Startup Inventory'{'Startup Inventory'};'Review Queue'{'Review Queue'};default{'Unknown / Quarantine for Review'}}
            $action=switch($cat){'Games / Gaming'{'Protect during gaming'};'User Background Apps'{'Candidate only under memory pressure'};'Identified Applications'{'Candidate under memory pressure when research supports it'};'Security'{'Protect; never manage automatically'};'Drivers / Hardware'{'Protect; never manage automatically'};'Startup Inventory'{'Review startup behavior before changes'};'Review Queue'{'Research/review before management'};default{'Never manage automatically'}}
            $loadedOrgs=Load-YumManualOrganizations;$previousOrgs=@{};foreach($k in $loadedOrgs.Keys){$previousOrgs[$k]=$loadedOrgs[$k]}
            $org=Set-YumManualOrganization -Item $item -Category $cat -Placement $placement -ActionLane $action
            $item.Category=$org.Category;$item.Placement=$org.Placement;$item.ActionLane=$org.ActionLane;$item.Recommendation=$org.ActionLane;$item.ManualOverride=$true;$item.ManualOrganizationUpdated=$org.Updated
            # 5.5: a decision resolves the item (risk + status), so it no longer shows as Unknown afterwards.
            [void](Set-YumManualDecisionState -Record $item -Risk ([string]$org.Risk) -Category $cat)
            $stable='';try{$stable=[string](Get-YumStableIntelligenceKey -Record $item)}catch{};$key=if(-not [string]::IsNullOrWhiteSpace($stable)){$stable}else{[string]$item.Key}
            if(-not [string]::IsNullOrWhiteSpace($key)){
                $script:Yum.IntelligenceDb[$key]=$item
                if(-not (Save-YumIntelligenceDb -Database $script:Yum.IntelligenceDb)){
                    [void](Save-YumManualOrganizations -Organizations $previousOrgs)
                    throw 'Intelligence database save failed; manual organization was rolled back.'
                }
            }
            [void](Refresh-YumIntelligenceView -State $ctx)
            $ctx.ManualOrganizationStatus.Text=('Saved: {0} is marked as {1}.' -f [string]$item.Name,(Get-YumOrganizeLabel -Category $cat))
            Set-YumFooter (' {0} is marked as {1}.' -f [string]$item.Name,(Get-YumOrganizeLabel -Category $cat))
        }catch{Write-YumLogException -Context 'Manual Intelligence organization apply failed' -Exception $_.Exception;try{$s.Tag.ManualOrganizationStatus.Text='That didn''t save. Nothing was changed - try again.'}catch{}}})

        $state.ClearOrganization.Add_Click({param($s,$e)try{
            $ctx=$s.Tag;$item=$ctx.ListView.SelectedItem
            if($null -eq $item){$ctx.ManualOrganizationStatus.Text='Select an item in the list first.';return}
            $loadedOrgs=Load-YumManualOrganizations;$previousOrgs=@{};foreach($k in $loadedOrgs.Keys){$previousOrgs[$k]=$loadedOrgs[$k]}
            $orgs=Load-YumManualOrganizations;$identity=Get-YumRecordIdentityFields -Item $item;$key=Get-YumManualOrganizationKey -Name ([string]$item.Name) -Path ([string]$item.Path) -Publisher ([string]$item.Publisher) -FileHash $identity.FileHash -SignerThumbprint $identity.SignerThumbprint;$legacy=Get-YumManualOrganizationKey -Name ([string]$item.Name) -Path ([string]$item.Path) -Publisher ([string]$item.Publisher)
            if($orgs.ContainsKey($key)){$orgs.Remove($key)};if($orgs.ContainsKey($legacy)){$orgs.Remove($legacy)}
            if(-not (Save-YumManualOrganizations -Organizations $orgs)){throw 'Manual organization reset could not be saved.'}
            $item.Category='Review Queue';$item.Placement='Review Queue';$item.ActionLane='Research/review before management';$item.Recommendation='Research/review before management';$item.Risk='Review';$item.ManualOverride=$false;$item.ManualOrganizationUpdated='';$item.ResearchStatus='Review';$item.ResearchComplete=$false;$item.ResearchPerformed=$false;$item.ResearchExhausted=$false;$item.ResearchConfidence=0;$item.ResearchSources=@();$item.ResearchLinks=@();$item.ResearchReason='Not looked up yet - Identify programs looks it up.';$item.ResearchErrorState='';$item.ResearchStarted='';$item.ResearchCompleted='';$item.OnlineResearchPerformed=$false;$item.ResearchRunDisposition='Unchanged';$item.ResearchRunResolved=$false;$item.ResearchRunOnline=$false;$item.AutoResearchEligible=$true
            $stable='';try{$stable=[string](Get-YumStableIntelligenceKey -Record $item)}catch{};$saveKey=if(-not [string]::IsNullOrWhiteSpace($stable)){$stable}else{[string]$item.Key};if(-not [string]::IsNullOrWhiteSpace($saveKey)){$script:Yum.IntelligenceDb[$saveKey]=$item;if(-not (Save-YumIntelligenceDb -Database $script:Yum.IntelligenceDb)){[void](Save-YumManualOrganizations -Organizations $previousOrgs);throw 'Intelligence database save failed; reset was rolled back.'}}
            [void](Refresh-YumIntelligenceView -State $ctx);$ctx.ManualOrganizationStatus.Text=('Your choice for {0} is removed. It is looked up again on the next scan.' -f [string]$item.Name);Set-YumFooter (' Your choice for {0} is removed.' -f [string]$item.Name)
        }catch{Write-YumLogException -Context 'Manual Intelligence organization reset failed' -Exception $_;try{$s.Tag.ManualOrganizationStatus.Text='That didn''t reset. Nothing was changed - try again.'}catch{}}})

        $state.OpenLocation.Tag=$state;$state.SearchOnline.Tag=$state
        $state.OpenLocation.Add_Click({param($s,$e) try{
            $r=$s.Tag.ListView.SelectedItem; if($null -eq $r){return}
            $loc=Resolve-YumRecordLocation -Record $r
            if([string]::IsNullOrWhiteSpace($loc)){ Set-YumFooter ('Could not find the file for {0} on this PC (it may be hidden by Windows or no longer installed).' -f [string]$r.Name); return }
            if(Test-Path -LiteralPath $loc -PathType Leaf){ Start-Process explorer.exe -ArgumentList ('/select,"{0}"' -f $loc) } else { Start-Process explorer.exe -ArgumentList ('"{0}"' -f $loc) }
            Set-YumFooter (' Opened {0}' -f $loc)
        }catch{ Write-YumLogException -Context 'Open file location failed' -Exception $_.Exception } })
        $state.SearchOnline.Add_Click({param($s,$e) try{
            $r=$s.Tag.ListView.SelectedItem; if($null -eq $r){return}
            $n=[string]$r.Name; $pub=''; try{ $pub=[string]$r.Publisher }catch{}; if($pub -eq 'Unknown'){$pub=''}
            # 5.28.8 (CEO): no Google AI Mode - a plain web search you start yourself; the button says what goes where.
            Start-Process (Get-YumProgramSearchUrl -Name ($n -replace '\.exe$','') -Publisher $pub)
        }catch{ Write-YumLogException -Context 'Search the web failed' -Exception $_.Exception } })
        $state.ResearchSelected.Add_Click({param($s,$e)try{
            $ctx=$s.Tag;$item=$ctx.ListView.SelectedItem
            if($null -eq $item){Set-YumFooter 'Select an item first.';return}
            if($ctx.ResearchBusy){Set-YumFooter 'A lookup is already running.';return}
            $ctx.ForceFreshResearch=$true;$ctx.ResearchPendingManual=$false;$ctx.RunResearch.IsEnabled=$false;$ctx.ResearchSelected.IsEnabled=$false;$ctx.Refresh.IsEnabled=$false;$ctx.ActivityStatus.Text='Looking up the selected item';$ctx.ActivityDetail.Text=('Looking up {0} - on this PC first, online only to confirm.' -f [string]$item.Name);$ctx.ActivityProgress.IsIndeterminate=$true
            Start-YumIntelligenceResearchAsync -State $ctx -Records @($item)
        }catch{Write-YumLogException -Context 'Research selected item failed' -Exception $_.Exception}})

        $state.RunResearch.Add_Click({param($s,$e)try{
            $ctx=$s.Tag
            if($null -eq $ctx){throw 'Research button state is unavailable.'}
            if($ctx.ResearchBusy){
                $ctx.ResearchPendingManual=$true
                $ctx.ForceFreshResearch=$true
                $ctx.Summary.Text='A lookup is already running. YUMRAM looks these up again as soon as it finishes.'
                Set-YumFooter ' A lookup is already running - yours starts when it finishes.'
                return
            }
            if($ctx.Busy){Set-YumFooter 'YUMRAM is still identifying programs. You can look them up when that finishes.';return}
            $records=@(); if($null -ne $ctx.Data -and $null -ne $ctx.Data.Records){$records=@($ctx.Data.Records|Where-Object{$null -ne $_})}
            if($records.Count -eq 0){Set-YumFooter 'No programs are listed yet. Press Identify programs first.';return}
            # Primary queue: canonical unresolved predicate. Fallback keeps the manual button usable
            # for legacy records whose category/status fields were not migrated perfectly.
            $queue=@($records|Where-Object{Test-YumResearchUnresolved -Record $_})
            if($queue.Count -eq 0){
                $queue=@($records|Where-Object{
                    $manual=(($null -ne $_.PSObject.Properties['ManualOverride']) -and [bool]$_.ManualOverride)
                    $status=if($null -ne $_.PSObject.Properties['ResearchStatus']){[string]$_.ResearchStatus}else{'Not Researched'}
                    $risk=[string]$_.Risk; $category=[string]$_.Category
                    (-not $manual) -and $status -notin @('Organized','Unknown','Researching') -and $risk -ne 'Protected' -and $category -notin @('Security','Drivers / Hardware')
                })
            }
            if($queue.Count -eq 0){Set-YumFooter 'Every program is already checked. Press Identify programs to check this PC again.';return}
            $ctx.ResearchPendingManual=$false
            # A user pressing RUN RESEARCH is an explicit research request.
            # It must bypass the passive cache/auto-research gate and actually execute the research pipeline.
            $ctx.ForceFreshResearch=$true
            try{ Write-YumLog ('MANUAL RESEARCH ACCEPTED: {0} records queued; ForceFreshResearch=true; OnlineResearch={1}.' -f $queue.Count,[bool]$script:Yum.Config.EnableOnlineResearch) }catch{}
            $ctx.Summary.Text=('Looking up {0} programs - what YUMRAM already knows first, then online if needed.' -f $queue.Count)
            Set-YumFooter (' Looking up {0} programs.' -f $queue.Count)
            if($null -ne $ctx.RunResearch){$ctx.RunResearch.IsEnabled=$false}
            Start-YumIntelligenceResearchAsync -State $ctx -Records $queue
        }catch{Write-YumLogException -Context 'Manual Intelligence Research failed' -Exception $_.Exception;try{if($null -ne $s.Tag -and $null -ne $s.Tag.Summary){$s.Tag.Summary.Text='Looking it up could not start. Press it again to try once more.'};Set-YumFooter ' Looking it up could not start.'}catch{}}})
        $state.Timer=New-Object System.Windows.Threading.DispatcherTimer
        $state.Timer.Interval=[TimeSpan]::FromMilliseconds(500)
        $state.Timer.Tag=$state
        $state.Timer.Add_Tick({param($s,$e)
            $ctx=$s.Tag
            try {
                # Intelligence owns its own UI refresh loop. The main-window timer cannot refresh
                # this dialog because it is a separate WPF window with its own state snapshot.
                if($null -ne $ctx -and (Test-YumPageShowing -Window $ctx.Window)){
                    try { Get-YumResearchStatusForUi -State $ctx | Out-Null } catch {}
                    Update-YumIntelligenceActivityLook -State $ctx
                    if($null -ne $ctx['KeepRepaired'] -and $ctx['KeepRepaired'].IsVisible){ $ctx.KeepRepairSeen=$true }
                    try { if((-not $ctx.Busy -and -not $ctx.ResearchBusy) -and ((@($ctx.Data.Records)).Count -eq 0)){[void](Refresh-YumIntelligenceView -State $ctx)} else { Update-YumIntelligenceList -State $ctx } } catch { Write-YumLogException -Context 'Intelligence live UI refresh failed' -Exception $_.Exception }
                }
            } catch { Write-YumLogException -Context 'Intelligence UI timer failed' -Exception $_.Exception }
        })
        $state.Timer.Start()

        $state.Close.Add_Click({param($s,$e)
            try { if($null -ne $s.Tag.Timer){$s.Tag.Timer.Stop();$s.Tag.Timer.Dispose()} } catch {}
            try { $s.Tag.SearchTimer.Stop() } catch {}
            try { $script:Yum.IntelligenceWindow=$null } catch {}
            $s.Tag.Window.Close()
        })

        $window.Owner=$script:Yum.Window
        $window.Title = if($InitialFilter -eq 'All'){'YUMRAM - What''s on my PC'}else{('YUMRAM - What''s on my PC — {0}' -f $InitialFilter)}
        $desiredFilter = switch($InitialFilter){
            'Apps' {'Apps'}
            'Background' {'Apps'}
            'Games' {'Games'}
            'Protected' {'Protected'}
            'Services' {'Services'}
            'Review' {'Review Queue'}
            'Unknown' {'Unknown'}
            default {'Overview'}
        }
        # Select by visible content rather than hard-coded indexes so UI reordering cannot route to the wrong category.
        for($i=0;$i -lt $state.Filter.Items.Count;$i++){
            $item=$state.Filter.Items[$i]
            if($null -ne $item -and (Get-YumComboItemKey $item) -eq $desiredFilter){$state.Filter.SelectedIndex=$i;break}
        }
        if(-not $state.KeepCheck){ try { [void](Refresh-YumIntelligenceView -State $state) } catch { Write-YumLogException -Context 'Initial Intelligence view refresh failed' -Exception $_.Exception } }
        # Attach this Intelligence window to a Research pass that is already running elsewhere.
        try {
            $statusPath=Get-YumResearchStatusPath
            if(Test-Path -LiteralPath $statusPath){
                $statusRaw=Get-Content -LiteralPath $statusPath -Raw -ErrorAction Stop
                if(-not [string]::IsNullOrWhiteSpace($statusRaw)){
                    $status=$statusRaw|ConvertFrom-Json -ErrorAction Stop
                    $stage=[string]$status.Stage
                    # 5.5: only a status written by THIS YUMRAM process is a live run. A file left by a closed or
                    # crashed run used to mark research busy forever, so Run Scan never researched anything again.
                    if($stage -in @('Started','Queued','Researching Item','Researching Local','Researching Online') -and (Test-YumResearchStatusLive -Status $status)){
                        $state.ResearchBusy=$true
                        [void](Merge-YumLiveResearchResults -State $state)
                        [void](Get-YumResearchStatusForUi -State $state)
                        Update-YumIntelligenceList -State $state -Force
                    }
                }
            }
        } catch { Write-YumLogException -Context 'Intelligence live Research attach failed' -Exception $_.Exception }

        # RUN SCAN is the single normal workflow; unresolved records are automatically researched after inventory is built.
        try{if(-not $state.ResearchBusy){$state.ActivityStatus.Text='Ready';$state.ActivityDetail.Text='What YUMRAM already knows is loaded. Programs it does not know yet are looked up during the next scan.';$state.ActivityProgress.IsIndeterminate=$false;$state.ActivityProgress.Value=0}}catch{}
        if($state.KeepCheck){   # Q-140: the list comes once the scan has said what it protects
            try{$state.ActivityStatus.Text='Scanning system';$state.ActivityDetail.Text='Reading processes, services, apps and startup entries, and what identifies them…';$state.ActivityProgress.IsIndeterminate=$true}catch{}
            try{ Start-YumIntelligenceScanAsync -State $state }catch{ $state.Busy=$false; $state.KeepCheck=$false; Write-YumLogException -Context 'Check of the saved advice could not start' -Exception $_.Exception }
        }
        # 5.6: hosted as a persistent page (keeps scanning/researching while other pages are open).
        if(-not (Enter-YumPage -Key 'Intelligence' -Window $window -Persistent)){
            [void]$window.Show()
            $window.Activate()
        }
    } catch {
        Write-YumLogException -Context 'Intelligence window failed' -Exception $_.Exception
        try { [void](Show-YumProblem -Heading 'What''s on my PC couldn''t open.' -Message 'Nothing was changed.' -ErrorInfo $_ -Context 'What''s on my PC' -ActionText 'Try again' -OnAction { Show-YumIntelligence }) } catch { Write-YumLogException -Context 'Intelligence error dialog failed' -Exception $_.Exception }   # 5.28.9 (TODO 174)
    }
}

function Test-YumResearchStatusLive {
    # Research runs in a runspace inside this process, so a running status must carry this process id.
    param($Status)
    try{ return ($null -ne $Status -and $null -ne $Status.PSObject.Properties['Pid'] -and [int]$Status.Pid -eq $PID) }catch{ return $false }
}

function Get-YumResearchStatusForUi {
    param([hashtable]$State)
    try {
        $statusPath=Get-YumResearchStatusPath
        if(-not (Test-Path -LiteralPath $statusPath)){return $false}
        $raw=Get-Content -LiteralPath $statusPath -Raw -ErrorAction Stop
        if([string]::IsNullOrWhiteSpace($raw)){return $false}
        $status=$raw|ConvertFrom-Json -ErrorAction Stop
        $stage=[string]$status.Stage
        $name=[string]$status.Name
        $index=[int]$status.Index
        $total=[int]$status.Total
        $message=[string]$status.Message
        if($stage -in @('Started','Queued','Researching Item','Researching Local','Researching Online','Organized','Unknown','Research Error','Error','Complete')){
            if($stage -in @('Started','Queued','Researching Item','Researching Local','Researching Online') -and (Test-YumResearchStatusLive -Status $status)){
                $State.ResearchBusy=$true
                try {
                    if($null -ne $State.Data -and $null -ne $State.Data.PSObject.Properties['Records']){
                        foreach($record in $State.Data.Records){
                            if($null -ne $record -and [string]$record.Key -eq [string]$status.Key){
                                $terminal=$false
                                try {
                                    $rs=[string]$record.ResearchStatus
                                    $complete=[bool]$record.ResearchComplete
                                    $terminal=($complete -and $rs -in @('Organized','Unknown','Research Error'))
                                } catch {}
                                # Never let a transient status file regress an already terminal record.
                                if($terminal){ return $true }
                                $record|Add-Member -NotePropertyName ResearchStatus -NotePropertyValue 'Researching' -Force
                                $record|Add-Member -NotePropertyName ResearchProgressStage -NotePropertyValue $stage -Force
                                $record|Add-Member -NotePropertyName ResearchProgressMessage -NotePropertyValue $message -Force
                                $record|Add-Member -NotePropertyName ResearchProgressIndex -NotePropertyValue $index -Force
                                $record|Add-Member -NotePropertyName ResearchProgressTotal -NotePropertyValue $total -Force
                                break
                            }
                        }
                    }
                } catch {}
                try { Update-YumIntelligenceList -State $State -Force } catch {}
            }
            # 5.24.0: a finished research run's status file is read every half second; it must not paint "RESEARCH COMPLETE
            # 100 %" over a scan that is running now. While a scan runs (and research does not), the scan owns the strip.
            $scanOwnsStrip=([bool]$State['Busy'] -and -not [bool]$State['ResearchBusy'])
            if($null -ne $State.ResearchProgress -and $scanOwnsStrip){ if($stage -eq 'Complete'){ $State.ResearchProgress.Text=(Get-YumLookupStatusWords -Stage 'Complete' -Message $message) } }
            elseif($null -ne $State.ResearchProgress){
                if($stage -eq 'Complete'){ $State.ResearchProgress.Text=(Get-YumLookupStatusWords -Stage 'Complete' -Message $message); try{$State.ActivityStatus.Text='Lookup finished';$State.ActivityDetail.Text=(Get-YumLookupStatusWords -Stage 'Complete' -Message $message);$State.ActivityProgress.IsIndeterminate=$false;$State.ActivityProgress.Value=100}catch{} } elseif($stage -eq 'Research Error'){ $State.ResearchProgress.Text=('Will retry {0}/{1} • {2}' -f $index,$total,(Get-YumLookupNameWords $name)); try{$State.ActivityStatus.Text='Lookup did not work - will retry';$State.ActivityDetail.Text=(Get-YumLookupStatusWords -Stage 'Research Error');$State.ActivityProgress.IsIndeterminate=$false;$State.ActivityProgress.Value=([math]::Min(100,[math]::Max(0,($index / [double][math]::Max(1,$total))*100)))}catch{} }
                elseif($total -gt 0){ $State.ResearchProgress.Text=('Looking up {0}/{1} • {2}' -f $index,$total,(Get-YumResearchStageWords -Stage $stage)); try{$State.ActivityStatus.Text=('Looking up {0} of {1}' -f $index,$total);$State.ActivityDetail.Text=('Now looking at: {0}  —  {1}' -f (Get-YumLookupNameWords $name),(Get-YumResearchStageWords -Stage $stage));$State.ActivityProgress.IsIndeterminate=$false;$State.ActivityProgress.Value=[math]::Min(100,[math]::Max(0,($index / [double]$total)*100))}catch{} }
                else { $State.ResearchProgress.Text=('Looking up • {0}' -f (Get-YumResearchStageWords -Stage $stage)) }
            }
            # 5.5: per-item results (Organized/Unknown/...) used to clear ResearchBusy between items while the
            # worker was still running. Only the queue's own Complete, written by this process after the
            # current run started, ends it here; the worker poll ends it in every other case.
            if($stage -eq 'Complete' -and (Test-YumResearchStatusLive -Status $status)){
                $fresh=$true
                try{if($State.ContainsKey('ResearchStartedAt') -and $null -ne $State.ResearchStartedAt){$fresh=([datetime]$status.Updated -ge [datetime]$State.ResearchStartedAt)}}catch{}
                if($fresh){$State.ResearchBusy=$false}
            }
            if($null -ne $State.Summary -and $stage -in @('Queued','Researching Item','Researching Local','Researching Online')){
                $State.Summary.Text=('Scan finished • looking up {0} of {1} • {2} • {3}' -f $index,$total,(Get-YumResearchStageWords -Stage $stage),(Get-YumLookupNameWords $name))
            }
            return $true
        }
    } catch {}
    return $false
}


function Merge-YumLiveResearchResults {
    param([Parameter(Mandatory=$true)][hashtable]$State,[string]$RunId='')
    # One atomic checkpoint is shared by the worker and the Intelligence UI. No per-item files are created.
    try {
        $path=Join-Path $script:Yum.Root 'research-live-results.json'
        if(-not (Test-Path -LiteralPath $path)){return $false}
        $mutex=$null;$lockTaken=$false
        try{
            $mutex=New-Object System.Threading.Mutex($false,'Global\YUMRAM-ResearchLiveCheckpoint')
            $lockTaken=$mutex.WaitOne([TimeSpan]::FromSeconds(2))
            if(-not $lockTaken){return $false}
            $raw=Get-Content -LiteralPath $path -Raw -ErrorAction Stop
        } finally {
            if($lockTaken){try{$mutex.ReleaseMutex()}catch{}}
            if($null -ne $mutex){try{$mutex.Dispose()}catch{}}
        }
        if([string]::IsNullOrWhiteSpace($raw)){return $false}
        $snapshot=$raw | ConvertFrom-Json -ErrorAction Stop
        if($null -eq $snapshot -or $null -eq $snapshot.PSObject.Properties['Records']){return $false}
        $snapshotRunId='';try{$snapshotRunId=[string]$snapshot.RunId}catch{}
        if(-not [string]::IsNullOrWhiteSpace($RunId) -and -not [string]::IsNullOrWhiteSpace($snapshotRunId) -and $snapshotRunId -ne $RunId){return $false}
        if(-not [string]::IsNullOrWhiteSpace($snapshotRunId)){$State.ResearchRunId=$snapshotRunId}
        $completed=0;try{$completed=[int]$snapshot.Completed}catch{}
        $lastCompleted=0;try{$lastCompleted=[int]$State.ResearchLastMergedCompleted}catch{}
        if($completed -lt $lastCompleted){return $false}
        $updates=@($snapshot.Records | Where-Object { $null -ne $_ })
        $oldRecords=@()
        if($null -ne $State.Data -and $null -ne $State.Data.PSObject.Properties['Records']){$oldRecords=@($State.Data.Records | Where-Object { $null -ne $_ })}
        $merged=@($oldRecords)
        foreach($updated in $updates){
            try{[void](Ensure-YumIntelligenceRecordSchema -Record $updated)}catch{continue}
            $key=[string]$updated.Key
            if([string]::IsNullOrWhiteSpace($key)){continue}
            $found=$false
            for($i=0;$i -lt $merged.Count;$i++){
                if($null -ne $merged[$i] -and [string]$merged[$i].Key -eq $key){
                    $existing=$merged[$i]
                    $existingTerminal=$false
                    try{$existingTerminal=([bool]$existing.ResearchComplete -and [string]$existing.ResearchStatus -in @('Organized','Unknown','Research Error'))}catch{}
                    $updatedTransient=$false
                    try{$updatedTransient=([string]$updated.ResearchStatus -eq 'Researching' -or -not [bool]$updated.ResearchComplete)}catch{}
                    if($existingTerminal -and $updatedTransient){continue}
                    $merged[$i]=$updated
                    $found=$true
                    break
                }
            }
            if(-not $found){$merged += $updated}
        }
        $State.Data=[pscustomobject]@{
            Records=$merged
            Timestamp=if($null -ne $State.Data -and $null -ne $State.Data.PSObject.Properties['Timestamp']){$State.Data.Timestamp}else{Get-Date}
            ProcessCount=if($null -ne $State.Data -and $null -ne $State.Data.PSObject.Properties['ProcessCount']){[int]$State.Data.ProcessCount}else{0}
            ServiceCount=if($null -ne $State.Data -and $null -ne $State.Data.PSObject.Properties['ServiceCount']){[int]$State.Data.ServiceCount}else{0}
            AppCount=if($null -ne $State.Data -and $null -ne $State.Data.PSObject.Properties['AppCount']){[int]$State.Data.AppCount}else{0}
            Errors=if($null -ne $State.Data -and $null -ne $State.Data.PSObject.Properties['Errors']){@($State.Data.Errors)}else{@()}
            Status='Researching'
            DurationMs=if($null -ne $State.Data -and $null -ne $State.Data.PSObject.Properties['DurationMs']){[int]$State.Data.DurationMs}else{0}
            SavedCount=if($null -ne $script:Yum.IntelligenceDb){[int]$script:Yum.IntelligenceDb.Count}else{0}
            DatabaseCount=if($null -ne $script:Yum.IntelligenceDb){[int]$script:Yum.IntelligenceDb.Count}else{0}
            ResearchCount=if($null -ne $snapshot.PSObject.Properties['ResearchedCount']){[int]$snapshot.ResearchedCount}else{0}
            CachedCount=if($null -ne $snapshot.PSObject.Properties['CachedCount']){[int]$snapshot.CachedCount}else{0}
            OnlineResearchCount=if($null -ne $snapshot.PSObject.Properties['OnlineResearchCount']){[int]$snapshot.OnlineResearchCount}else{0}
            ReviewResolvedCount=if($null -ne $snapshot.PSObject.Properties['ReviewResolvedCount']){[int]$snapshot.ReviewResolvedCount}else{0}
            UnknownCount=if($null -ne $snapshot.PSObject.Properties['UnknownCount']){[int]$snapshot.UnknownCount}else{0}
            ResearchErrorCount=if($null -ne $snapshot.PSObject.Properties['ResearchErrorCount']){[int]$snapshot.ResearchErrorCount}else{0}
            ResearchLiveRunId=$snapshotRunId
        }
        $State.ResearchLastMergedCompleted=$completed
        $total=0;try{$total=[int]$snapshot.Total}catch{}
        $State.ResearchProgressCount=$completed
        $State.ResearchProgressText=('Looked up {0} of {1} • the list is updated' -f $completed,$total)
        Update-YumIntelligenceList -State $State -Force
        return $true
    } catch {
        Write-YumLogException -Context 'Live Intelligence research checkpoint merge failed' -Exception $_.Exception
        return $false
    }
}

function Remove-YumOwnedResearchLiveCheckpoint {
    param([string]$Path,[string]$RunId='')
    try {
        if([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path)){return}
        if([string]::IsNullOrWhiteSpace($RunId)){return}
        $raw=Get-Content -LiteralPath $Path -Raw -ErrorAction Stop
        if([string]::IsNullOrWhiteSpace($raw)){return}
        $snapshot=$raw|ConvertFrom-Json -ErrorAction Stop
        $owner='';try{$owner=[string]$snapshot.RunId}catch{}
        if(-not [string]::IsNullOrWhiteSpace($owner) -and $owner -eq $RunId){Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue}
    } catch {}
}

function Start-YumIntelligenceResearchAsync {
    param([Parameter(Mandatory)][hashtable]$State,[object[]]$Records=@())
    # Normalize all research-state keys before strict-mode property access.
    # The Intelligence window can be reached through multiple WPF event paths;
    # do not assume every path populated every research key.
    foreach($entry in @{
        ResearchBusy=$false
        ResearchRunId=''
        ForceFreshResearch=$false
        ResearchConcurrency=1
        ResearchProgressCount=0
        ResearchProgressText='Ready'
        ResearchPendingManual=$false
    }.GetEnumerator()){
        if(-not $State.ContainsKey($entry.Key) -or $null -eq $State[$entry.Key]){ $State[$entry.Key]=$entry.Value }
    }
    $Records=@($Records | Where-Object { $null -ne $_ })
    if($Records.Count -eq 0){
        if($null -ne $State.Summary){$State.Summary.Text='Every program is already checked.'}
        if($null -ne $State.OverviewMessage){$State.ResearchProgress.Text='Ready • nothing waits to be looked up.'}
        return
    }
    if($null -ne $State.ResearchBusy -and $State.ResearchBusy){return}
    $State.ResearchBusy=$true
    $root=$script:Yum.Root
    $config=$script:Yum.Config
    $forceFresh=[bool]$State.ForceFreshResearch; $State.ForceFreshResearch=$false   # one run only
    $researchRecords=@($Records | Where-Object { $null -ne $_ })
    $runId=[guid]::NewGuid().ToString('N')
    try{Write-YumLog ('Research queue prepared: {0} non-null records.' -f $researchRecords.Count)}catch{}
    $liveResultsPath=Join-Path $root 'research-live-results.json'
    $queueDirectory=Join-Path $root 'Runtime'
    if(-not (Test-Path -LiteralPath $queueDirectory)){New-Item -ItemType Directory -Path $queueDirectory -Force | Out-Null}
    # Remove only orphaned transport artifacts from previous interrupted runs. Research
    # results/cache and diagnostics are intentionally preserved.
    try{
        foreach($stale in @(Get-ChildItem -LiteralPath $queueDirectory -Filter 'research-queue-*.json' -File -ErrorAction SilentlyContinue)){
            Remove-Item -LiteralPath $stale.FullName -Force -ErrorAction SilentlyContinue
        }
        foreach($stale in @(Get-ChildItem -LiteralPath $queueDirectory -Filter 'research-config-*.json' -File -ErrorAction SilentlyContinue)){
            Remove-Item -LiteralPath $stale.FullName -Force -ErrorAction SilentlyContinue
        }
    }catch{}
    try{
        foreach($stale in @(Get-ChildItem -LiteralPath $root -Filter 'research-live-results*.tmp' -File -ErrorAction SilentlyContinue)){
            Remove-Item -LiteralPath $stale.FullName -Force -ErrorAction SilentlyContinue
        }
    }catch{}
    $queuePath=Join-Path $queueDirectory ("research-queue-{0}.json" -f $runId)
    $configPath=Join-Path $queueDirectory ("research-config-{0}.json" -f $runId)
    try{Remove-YumOwnedResearchLiveCheckpoint -Path $liveResultsPath -RunId $runId}catch{}
    try{if(Test-Path -LiteralPath $queuePath){Remove-Item -LiteralPath $queuePath -Force -ErrorAction SilentlyContinue}}catch{}
    try{if(Test-Path -LiteralPath $configPath){Remove-Item -LiteralPath $configPath -Force -ErrorAction SilentlyContinue}}catch{}
    $worker=[powershell]::Create()
    try {
        # Cross-runspace transport uses atomic JSON files. This avoids PowerShell object-array coercion and pipeline JSON fragmentation.
        $queueJson = ConvertTo-Json -InputObject @($researchRecords) -Depth 20 -Compress
        $configJson = ConvertTo-Json -InputObject $config -Depth 20 -Compress
        $queueJson | Set-Content -LiteralPath $queuePath -Encoding UTF8 -ErrorAction Stop
        $configJson | Set-Content -LiteralPath $configPath -Encoding UTF8 -ErrorAction Stop
        try{Write-YumLog ('Research queue transport: records={0}; jsonBytes={1}; queueFile={2}; runId={3}' -f $researchRecords.Count,([Text.Encoding]::UTF8.GetByteCount([string]$queueJson)),$queuePath,[string]$runId)}catch{}
        [void]$worker.AddScript({param($root,$configPath,$recordsPath,$runId,$forceFresh)
            $ErrorActionPreference='Stop'
            $output=$null
            try {
                if(-not (Test-Path -LiteralPath $configPath)){throw "Research worker config transport file missing: $configPath"}
                if(-not (Test-Path -LiteralPath $recordsPath)){throw "Research worker queue transport file missing: $recordsPath"}
                $configJson=Get-Content -LiteralPath $configPath -Raw -ErrorAction Stop
                $recordsJson=Get-Content -LiteralPath $recordsPath -Raw -ErrorAction Stop
                $configObj=$configJson | ConvertFrom-Json -ErrorAction Stop
                $recordObj=$recordsJson | ConvertFrom-Json -ErrorAction Stop
                $script:Yum=[pscustomobject]@{Root=$root;ConfigDirectory=$(if($env:YUMRAM_DATA -and [IO.File]::Exists((Join-Path $root 'install-root.txt'))){$env:YUMRAM_DATA}else{$root});Config=$configObj}
                $loggingPath=Join-Path $root 'Core\Logging.ps1';if(Test-Path -LiteralPath $loggingPath){. $loggingPath | Out-Null}
                $researchPath=Join-Path $root 'Core\Research.ps1';if(-not (Test-Path -LiteralPath $researchPath)){throw "Research module not found: $researchPath"};. $researchPath | Out-Null
                $workerRecords=@($recordObj | Where-Object { $null -ne $_ })
                try {
                    Write-YumLog ('RESEARCH WORKER STARTED: run={0}; records={1}; ForceFreshResearch={2}; OnlineResearch={3}; timeout={4}s' -f [string]$runId,$workerRecords.Count,[bool]$forceFresh,[bool]$script:Yum.Config.EnableOnlineResearch,[int]$script:Yum.Config.ResearchRequestTimeoutSeconds)
                } catch {}
                try{Write-YumLog ('Research worker transport received: records={0}; runId={1}' -f $workerRecords.Count,[string]$runId)}catch{}
                if($workerRecords.Count -eq 0){
                    $output=[pscustomobject]@{Records=@();ResearchedCount=0;CachedCount=0;OnlineResearchCount=0;ReviewResolvedCount=0;UnknownCount=0;CacheCount=0;ResearchErrorCount=0;OnlineEnabled=[bool]$script:Yum.Config.IntelligenceResearchEnabled;LocalClassificationComplete=$true;Errors=@('Research worker received an empty queue after file transport.');RunId=$runId}
                } else {
                    $output=Invoke-YumResearch -Records $workerRecords -RunId $runId -ForceFreshResearch:$forceFresh
                    try{Write-YumLog ('RESEARCH WORKER FINISHED: run={0}; researched={1}; cached={2}; organized={3}; unknown={4}; errors={5}' -f [string]$runId,[int]$output.ResearchedCount,[int]$output.CachedCount,[int]$output.ReviewResolvedCount,[int]$output.UnknownCount,[int]$output.ResearchErrorCount)}catch{}
                }
            } catch {
                $workerException=$_.Exception
                $workerErrorText=$workerException.ToString()
                try {
                    $diagDir=Join-Path $root 'Runtime'; if(-not(Test-Path -LiteralPath $diagDir)){New-Item -ItemType Directory -Path $diagDir -Force|Out-Null}
                    $diag=Join-Path $diagDir 'Research-Diagnostics.log'
                    $diagLine='[{0}] Run={1} Stage=Worker Failure Message={2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'),$runId,($workerErrorText -replace "`r|`n", ' | ')
                    [System.IO.File]::AppendAllText($diag,$diagLine+[Environment]::NewLine,([System.Text.UTF8Encoding]::new($false)))
                } catch {}
                try { Write-YumLogException -Context 'Research worker failure' -Exception $workerException } catch {}
                $errorRecords=New-Object System.Collections.Generic.List[object]
                foreach($wr in @($workerRecords)){
                    if($null -eq $wr){continue}
                    $wr|Add-Member -NotePropertyName Placement -NotePropertyValue 'Unknown / Quarantine for Review' -Force
                    $wr|Add-Member -NotePropertyName ActionLane -NotePropertyValue 'Never manage automatically' -Force
                    $wr|Add-Member -NotePropertyName Risk -NotePropertyValue 'Unknown' -Force
                    $wr|Add-Member -NotePropertyName Category -NotePropertyValue 'Unknown / Quarantine' -Force
                    $wr|Add-Member -NotePropertyName ResearchStatus -NotePropertyValue 'Research Error' -Force
                    $wr|Add-Member -NotePropertyName ResearchComplete -NotePropertyValue $true -Force
                    $wr|Add-Member -NotePropertyName ResearchPerformed -NotePropertyValue $false -Force
                    $wr|Add-Member -NotePropertyName ResearchExhausted -NotePropertyValue $true -Force
                    # 5.28.9 (TODO 174): the error and its stack trace are kept in the log and Research-Diagnostics.log, not on screen.
                    $wr|Add-Member -NotePropertyName ResearchErrorState -NotePropertyValue 'The lookup stopped before it finished.' -Force
                    $wr|Add-Member -NotePropertyName ResearchReason -NotePropertyValue 'The lookup stopped before it finished. YUMRAM leaves this item alone and looks it up again on the next scan.' -Force
                    $wr|Add-Member -NotePropertyName ResearchRunDisposition -NotePropertyValue 'Error' -Force
                    $wr|Add-Member -NotePropertyName ResearchRunResolved -NotePropertyValue $false -Force
                    $wr|Add-Member -NotePropertyName ResearchRunOnline -NotePropertyValue $false -Force
                    [void]$errorRecords.Add($wr)
                }
                $output=[pscustomobject]@{Records=$errorRecords.ToArray();ResearchedCount=0;OnlineResearchCount=0;ReviewResolvedCount=0;UnknownCount=0;CacheCount=0;ResearchErrorCount=$errorRecords.Count;OnlineEnabled=$false;LocalClassificationComplete=$false;Errors=@(('Research worker: {0}' -f $workerException.Message));RunId=$runId}
            }
            Write-Output ($output | ConvertTo-Json -Depth 20 -Compress)
        }).AddArgument($root).AddArgument($configPath).AddArgument($queuePath).AddArgument($runId).AddArgument($forceFresh)
        $async=$worker.BeginInvoke()
        $poll=New-Object System.Windows.Threading.DispatcherTimer
        $poll.Interval=[TimeSpan]::FromMilliseconds(400)
        $State.ResearchLastMergedCompleted=0
        $State.ResearchConcurrency=1; $State.ResearchProgressCount=0; $State.ResearchProgressText=('Waiting • {0} programs • one at a time' -f $researchRecords.Count)
        $State.ResearchRunId=$runId
        $State.ResearchStartedAt=Get-Date
    $workerTimeout=1800
        try{if($null -ne $config.PSObject.Properties['ResearchWorkerTimeoutSeconds']){$workerTimeout=[math]::Max(300,[int]$config.ResearchWorkerTimeoutSeconds)}}catch{}
        $poll.Tag=@{Worker=$worker;Async=$async;State=$State;Started=(Get-Date);TimeoutSeconds=$workerTimeout;RunId=$runId;QueuePath=$queuePath;ConfigPath=$configPath;LiveResultsPath=$liveResultsPath}
        $poll.Add_Tick({param($s,$e)
            $ctx=$s.Tag
            if(-not $ctx.Async.IsCompleted){
                try { Get-YumResearchStatusForUi -State $ctx.State | Out-Null } catch {}
                try { [void](Merge-YumLiveResearchResults -State $ctx.State -RunId $ctx.RunId) } catch {}
                if(((Get-Date)-$ctx.Started).TotalSeconds -ge [double]$ctx.TimeoutSeconds){
                    $s.Stop();try{$ctx.Worker.Stop()}catch{};try{$ctx.Worker.Dispose()}catch{}
                    $pending=$false;try{$pending=[bool]$ctx.State.ResearchPendingManual}catch{}
                    $ctx.State.ResearchBusy=$false;$ctx.State.ResearchRunId='';$ctx.State.ResearchProgressCount=0;$ctx.State.ResearchProgressText='Ready';$ctx.State.ForceFreshResearch=$false;$ctx.State.ResearchPendingManual=$false
                    try{if(Test-Path -LiteralPath $ctx.QueuePath){Remove-Item -LiteralPath $ctx.QueuePath -Force -ErrorAction SilentlyContinue}}catch{}
                    try{if(Test-Path -LiteralPath $ctx.ConfigPath){Remove-Item -LiteralPath $ctx.ConfigPath -Force -ErrorAction SilentlyContinue}}catch{}
                    try{Remove-YumOwnedResearchLiveCheckpoint -Path $ctx.LiveResultsPath -RunId $ctx.RunId}catch{}
                    $ctx.State.Summary.Text=if($pending){'Looking up took too long. Starting the lookup you asked for.'}else{'Scan finished. Looking up programs took too long - the list is ready to use, and YUMRAM tries again on the next scan.'}
                    $timeoutFooter = if($pending){' Looking up took too long - starting the lookup you asked for.'}else{' Looking up took too long - YUMRAM tries again on the next scan.'}
                    Set-YumFooter $timeoutFooter
try{$ctx.State.RunResearch.IsEnabled=$true;$ctx.State.ResearchSelected.IsEnabled=$true;$ctx.State.Refresh.IsEnabled=$true}catch{}
                    if($pending){
                        try{
                            $retry=@($ctx.State.Data.Records|Where-Object{Test-YumResearchUnresolved -Record $_})
                            if($retry.Count -gt 0){$ctx.State.ForceFreshResearch=$true;$ctx.State.Window.Dispatcher.BeginInvoke([Action]{Start-YumIntelligenceResearchAsync -State $ctx.State -Records $retry})|Out-Null}
                        }catch{Write-YumLogException -Context 'Timeout queued manual retry failed' -Exception $_.Exception}
                    }
                    return
                }
                return
            }
            $s.Stop()
            try {
                $rawResults=@($ctx.Worker.EndInvoke($ctx.Async)) | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) }
                try{
                    if($ctx.Worker.HadErrors){
                        foreach($err in @($ctx.Worker.Streams.Error)){ Write-YumLog ('RESEARCH WORKER ERROR STREAM: {0}' -f [string]$err) }
                    }
                }catch{}
                $rawJson=[string]($rawResults | Select-Object -Last 1)
                if([string]::IsNullOrWhiteSpace($rawJson)){throw 'Research worker returned no JSON result.'}
                $result=$rawJson | ConvertFrom-Json -ErrorAction Stop
                if($null -eq $result -or $null -eq $result.PSObject.Properties['Records']){throw 'Research worker returned invalid JSON result.'}
                $resultErrors=@(); try { if($null -ne $result.PSObject.Properties['Errors']){$resultErrors=@($result.Errors)} } catch {}
                foreach($err in $resultErrors){Write-YumLog ('Intelligence Research detail: ' + [string]$err)}
                $live=@($result.Records)
                # Canonicalize EVERY research result before any UI filtering, persistence, or manual override work.
                foreach($record in $live){
                    if($null -eq $record){continue}
                    try { [void](Ensure-YumIntelligenceRecordSchema -Record $record) }
                    catch { Write-YumLogException -Context ('Research result schema normalization failed for {0}' -f [string]$record.Name) -Exception $_.Exception; throw }
                }
                $live=@(Apply-YumManualOrganizations -Records $live)
                foreach($record in $live){
                    try {
                        $key=[string]$record.Key
                        $storageKey='';try{$storageKey=Get-YumStableIntelligenceKey -Record $record}catch{};if([string]::IsNullOrWhiteSpace($storageKey)){$storageKey=$key};if(-not [string]::IsNullOrWhiteSpace($storageKey)){$record|Add-Member -NotePropertyName StableIdentityKey -NotePropertyValue $storageKey -Force;$script:Yum.IntelligenceDb[$storageKey]=$record}
                    } catch {}
                }
                [void](Save-YumIntelligenceDb -Database $script:Yum.IntelligenceDb)
                $fullRecords=@($ctx.State.Data.Records)
                foreach($updated in $live){
                    if($null -eq $updated){continue}
                    $ukey=[string]$updated.Key
                    $replaced=$false
                    for($ri=0;$ri -lt $fullRecords.Count;$ri++){
                        if($null -ne $fullRecords[$ri] -and [string]$fullRecords[$ri].Key -eq $ukey){$fullRecords[$ri]=$updated;$replaced=$true;break}
                    }
                    if(-not $replaced){$fullRecords += $updated}
                }
                $ctx.State.Data=[pscustomobject]@{
                    Records=@($fullRecords)
                    Timestamp=$ctx.State.Data.Timestamp
                    ProcessCount=$ctx.State.Data.ProcessCount
                    ServiceCount=$ctx.State.Data.ServiceCount
                    AppCount=$ctx.State.Data.AppCount
                    Errors=@($ctx.State.Data.Errors)+$resultErrors
                    Status=$ctx.State.Data.Status
                    DurationMs=$ctx.State.Data.DurationMs
                    SavedCount=[int]$script:Yum.IntelligenceDb.Count
                    DatabaseCount=[int]$script:Yum.IntelligenceDb.Count
                    ResearchCount=[int]$result.ResearchedCount
                    CachedCount=if($null -ne $result.PSObject.Properties['CachedCount']){[int]$result.CachedCount}else{0}
                    OnlineResearchCount=[int]$result.OnlineResearchCount
                    ReviewResolvedCount=[int]$result.ReviewResolvedCount
                    UnknownCount=[int]$result.UnknownCount
                    ResearchErrorCount=if($null -ne $result.PSObject.Properties['ResearchErrorCount']){[int]$result.ResearchErrorCount}else{0}
                    ResearchComplete=[bool]$result.LocalClassificationComplete
                }
                Update-YumIntelligenceList -State $ctx.State
                $researchErrorCount=0
                if($null -ne $result.PSObject.Properties['ResearchErrorCount']){$researchErrorCount=[int]$result.ResearchErrorCount}
                $cachedCount = 0
                if($null -ne $result.PSObject.Properties['CachedCount']){$cachedCount=[int]$result.CachedCount}
                $ctx.State.Summary.Text=('Lookup finished - {0} programs sorted: {1} looked up, {2} already known, {3} checked online, {4} identified, {5} not identified, {6} will retry.' -f @($live).Count,[int]$result.ResearchedCount,$cachedCount,[int]$result.OnlineResearchCount,[int]$result.ReviewResolvedCount,[int]$result.UnknownCount,$researchErrorCount)
                Set-YumFooter (' Lookup finished • {0} looked up • {1} already known • {2} checked online • {3} identified • {4} not identified • {5} will retry.' -f [int]$result.ResearchedCount,$cachedCount,[int]$result.OnlineResearchCount,[int]$result.ReviewResolvedCount,[int]$result.UnknownCount,$researchErrorCount)
                try{Remove-YumOwnedResearchLiveCheckpoint -Path $liveResultsPath -RunId $runId}catch{}
            } catch {
                Write-YumLogException -Context 'Intelligence research result/UI application failed' -Exception $_.Exception
                $ctx.State.Summary.Text='Programs were identified, but the look-up results could not be saved. Press Identify programs to try again.'
                Set-YumFooter ' Scan finished, but the lookup results could not be added to the list.'
            } finally {
                $pendingManual=$false
                try{$pendingManual=[bool]$ctx.State.ResearchPendingManual}catch{}
                $ctx.State.ResearchBusy=$false;$ctx.State.ResearchRunId='';$ctx.State.ResearchProgressCount=0;$ctx.State.ResearchProgressText='Ready';$ctx.State.ResearchPendingManual=$false;try{$ctx.State.RunResearch.Content='  Look up unknown programs online';$ctx.State.Refresh.IsEnabled=$true;$ctx.State.ResearchSelected.IsEnabled=$true;$ctx.State.ActivityStatus.Text='Ready';$ctx.State.ActivityDetail.Text='What YUMRAM already knows is loaded. Programs it does not know yet are looked up during the next scan.';$ctx.State.ActivityProgress.IsIndeterminate=$false;$ctx.State.ActivityProgress.Value=0}catch{}
                try{if(Test-Path -LiteralPath $ctx.QueuePath){Remove-Item -LiteralPath $ctx.QueuePath -Force -ErrorAction SilentlyContinue}}catch{}
                try{if(Test-Path -LiteralPath $ctx.ConfigPath){Remove-Item -LiteralPath $ctx.ConfigPath -Force -ErrorAction SilentlyContinue}}catch{}
                try{$ctx.Worker.Dispose()}catch{}
                if($pendingManual){
                    try{
                        $retry=@($ctx.State.Data.Records|Where-Object{Test-YumResearchUnresolved -Record $_})
                        if($retry.Count -gt 0){
                            $ctx.State.ForceFreshResearch=$true
                            $ctx.State.Summary.Text=('Looking up {0} programs again that are not identified yet.' -f $retry.Count)
                            Set-YumFooter (' Looking up {0} programs again.' -f $retry.Count)
                            $ctx.State.Window.Dispatcher.BeginInvoke([Action]{ Start-YumIntelligenceResearchAsync -State $ctx.State -Records $retry }) | Out-Null
                        }
                    } catch { Write-YumLogException -Context 'Queued manual research retry failed' -Exception $_.Exception }
                }
            }
        })
        $poll.Start()
    } catch {
        try{$worker.Dispose()}catch{}
        $State.ResearchBusy=$false
        try{$State.RunResearch.IsEnabled=$true;$State.ResearchSelected.IsEnabled=$true;$State.Refresh.IsEnabled=$true}catch{}
        Write-YumLogException -Context 'Intelligence research worker could not start' -Exception $_.Exception
    }
}

function Get-YumResearchStageWords {
    # 5.15.2: research stages in plain words for the activity strip.
    param([string]$Stage)
    switch($Stage){
        'Researching Local'  { 'checking the file on this PC: publisher signature, version details, install location' }
        'Researching Online' { 'looking it up online on trusted sites' }
        'Queued'             { 'waiting its turn' }
        'Cached'             { 'already known' }
        'Research Error'     { 'did not work this time - it is tried again on the next scan' }
        'Complete'           { 'done' }
        'Organized'          { 'identified' }
        'Unknown'            { 'not identified' }
        default              { 'starting' }
    }
}

$script:YumPlainLookupWords=@(
    # 5.28.9 (QA MUST 3, group D): what the lookup engine stores (reasons, sources, actions, its progress messages) in the
    # page's own words where What's on my PC shows it. The stored values stay as they are. Whole phrases first, then words.
    # The engine's own sentences and clue names, each as a whole phrase so it reads well (QA: no word-swapped half sentences).
    @('(?i)\bknown optional background application\b','This name is on YUMRAM''s own list of background programs'),   # Q-165: saved by a version before 5.29.3
    # First: a failed lookup in any saved form (5.28.8 wrote 'Research failed in <stage>: <error>'), before any entry below
    # rewrites the stage inside it.
    @('(?i)Research failed in [^:;]+:','The lookup did not finish:'),
    @('(?i)The lookup did not finish \([^)]*\):','The lookup did not finish:'),
    @('(?i)^Not Researched$','Not looked up yet'),
    @('(?i)^Research Errors?$','Did not work this time'),
    @('(?i)^Researching (Item|Local|Online)$','Checking now'),
    @('(?i)Existing protected classification','Already known as protected'),
    @('(?i)Startup inventory source','Found in the startup entries'),
    @('(?i)Publisher corroborated by registry','The publisher matches the installed programs list'),
    @('(?i)Signer matches publisher evidence','Signer matches the publisher'),
    @('(?i)WinGet catalog corroboration','Found in the WinGet catalog'),
    @('(?i)AppX package corroboration','Found as an installed Store app'),
    @('(?i)Strong online corroboration','Clearly confirmed online'),
    @('(?i)Weak online corroboration','Only weakly confirmed online'),
    @('(?i)Verified source page corroboration','Confirmed on a trusted source page'),
    @('(?i)Online corroboration','Confirmed online'),
    @('(?i)Windows service metadata corroborates identity','Windows service details confirm what it is'),
    @('(?i)No corroborating research evidence','No clues found'),
    @('(?i)Unknown / Quarantine( for Review)?','Not identified'),
    @('(?i)Online research disabled','Online lookups are off'),
    @('(?i)Research queue started with (\d+) records\.','Looking up $1 programs.'),
    @('(?i)Researching item (\d+) of (\d+) \(1 at a time\)\.','Looking up program $1 of $2, one at a time.'),
    @('(?i)Valid cached research reused; re-research suppressed\.','Already known - nothing new to look up.'),
    @('(?i)Collecting Registry, signature(,| and) file metadata(, and WinGet)? evidence\.','Checking the file on this PC: signature, version details and the installed programs list.'),
    @('(?i)Local evidence collected; performing web corroboration\.','Checked on this PC; now looking it up online.'),
    @('(?i)Performing web corroboration against configured authority sources\.','Looking it up online on trusted sites.'),
    @('(?i)Research completed without sufficient corroboration\.','Looked up, but not sure enough to identify it.'),
    @('(?i)Research completed without enough evidence to safely identify the item\.','Looked up, but not sure enough to identify it safely.'),
    @('(?i)Research completed but identity remained unresolved\.','Looked up, but not identified.'),
    @('(?i)Research completed but corroboration was insufficient; item was (terminally )?quarantined[^.;]*\.?','Looked up, but not sure enough what it is.'),
    @('(?i)Research completed; corroboration insufficient; quarantined','Looked up; not sure enough'),
    @('(?i)Research completed; identity unresolved','Looked up; not identified'),
    @('(?i)Online research failed; item was quarantined[^.;]*\.?','The online lookup did not work.'),
    @('(?i)Online research failed; quarantined','The online lookup did not work'),
    @('(?i)Online research failed:','The online lookup did not work:'),
    @('(?i)Research item failed','The lookup of this program did not work'),
    @('(?i)Research pipeline','The lookup'),
    @('(?i)Research queue complete: researched=(\d+); cached=(\d+); resolved=(\d+); unknown=(\d+); errors=(\d+)','Lookup finished: $1 looked up, $2 already known, $3 identified, $4 not identified, $5 will be tried again'),
    @('(?i)Research queue complete: (\d+) researched; (\d+) resolved from Review; (\d+) unresolved\s*(?:->|→)\s*Unknown; (\d+) research errors pending retry\.','Lookup finished: $1 looked up, $2 identified, $3 not identified, $4 will be tried again.'),
    @('(?i)Research/review before management','Look it up before YUMRAM manages it'),
    @('(?i)Candidate under memory pressure when research supports it','Can be trimmed when memory runs low, once YUMRAM is sure what it is'),
    @('(?i)Research before automatic cleanup','Looked up before any automatic cleanup'),
    @('(?i)Review Research Queue','programs not identified yet'),
    @('(?i)No researchable records were queued\.','Every program is already checked.'),
    @('(?i)Research failed in [^;]+; item remains queued for retry\.','The lookup did not work this time; it is tried again on the next scan.'),
    @('(?i)Research service failed; item was terminally quarantined for retry/diagnostics:','The lookup did not work; it is tried again on the next scan:'),
    @('(?i)\bReview Queue\b','Not looked up yet'),
    @('(?i)\bStartup Inventory\b','Starts with Windows'),
    @('(?i)\bresearchable\b','to look up'),
    @('(?i)terminally quarantined for (retry/diagnostics|diagnostics/retry)','tried again on the next scan'),
    @('(?i)Using valid cached research; no new research required\.','Already known - nothing new to look up.'),
    @('(?i)no new research (is )?required','nothing new to look up'),
    @('(?i)web research intentionally skipped','not looked up online on purpose'),
    @('(?i)No durable identity anchor exists','There is nothing reliable to identify it by'),
    @('(?i)pending retry','to try again'),
    @('(?i)Evidence score','Match score')
)
# Single words, lower case; a capital first letter is kept (Research -> Lookup).
$script:YumPlainLookupWordSwaps=@(
    @('corroboration','confirmation'),@('corroborating','confirming'),@('corroborated','confirmed'),@('corroborates','confirms'),@('corroborate','confirm')
    @('quarantined','not identified'),@('quarantine','not identified')   # line 170: nothing was moved, locked or stopped
    @('researched','looked up'),@('researching','looking up'),@('research','lookup')
    @('unresolved','not identified'),@('cached','already known'),@('cache','saved answers')
    @('queued','waiting'),@('queue','list'),@('classification','sorting'),@('classified','sorted')
    @('inventory','list'),@('knowledge','what YUMRAM knows'),@('executing','running')
    @('evidence','clues'),@('retries','tries'),@('retry','try again')
)
function ConvertTo-YumPlainLookupText {
    # 5.28.9: see $script:YumPlainLookupWords. Pure; '' for nothing.
    param([string]$Text,[switch]$PhrasesOnly)
    if([string]::IsNullOrEmpty($Text)){ return '' }
    $t=$Text
    foreach($p in $script:YumPlainLookupWords){ $t=[regex]::Replace($t,$p[0],$p[1]) }
    if($PhrasesOnly){ return $t }
    foreach($p in $script:YumPlainLookupWordSwaps){
        $to=[string]$p[1]
        $t=[regex]::Replace($t,('\b{0}\b' -f $p[0]),[Text.RegularExpressions.MatchEvaluator]{ param($m) if([char]::IsUpper($m.Value[0])){ $to.Substring(0,1).ToUpper()+$to.Substring(1) }else{ $to } }.GetNewClosure(),'IgnoreCase')
    }
    return $t
}

# 5.28.9 (CEO, QA MUST 3): the display boundary. Nothing the lookup engine stores or says reaches What's on my PC as it
# is: each kind of text has one function, and each ends with the same check - if any lookup word (research, queue,
# cache, evidence, corroborate, quarantine, ...) is still in it, a plain fallback is shown instead. "Quarantine" is the
# antivirus's word and never appears here. Program names are not engine text and are shown as they are.
$script:YumLookupFamily='(?i)\bresearch\w*|\bclassif\w*|\bcache[ds]?\b|\bqueue[ds]?\b|\bevidence\b|\bcorroborat\w*|\binventor(y|ied|ies)\b|\bknowledge\b|\bunresolved\b|\bexecuting\b|\bretr(y|ies|ied)\b|\bquarantin\w*'
function Test-YumLookupWordsPlain {
    param([string]$Text)
    return ($Text -notmatch $script:YumLookupFamily)
}
function Get-YumLookupStatusWords {
    # The big status line and the progress strip, for an engine stage and its message.
    param([string]$Stage,[string]$Message='')
    if($Stage -eq 'Complete' -or $Stage -eq 'QueueComplete'){
        $m=[regex]::Match($Message,'(?i)(\d+) researched; (\d+) resolved from Review; (\d+) unresolved\s*(?:->|→)\s*Unknown; (\d+) research errors')
        if($m.Success){ return ('Lookup finished: {0} looked up, {1} identified, {2} not identified, {3} will be tried again.' -f $m.Groups[1].Value,$m.Groups[2].Value,$m.Groups[3].Value,$m.Groups[4].Value) }
        if($Message -match '(?i)no researchable records'){ return 'Every program is already checked.' }
        $t=ConvertTo-YumPlainLookupText $Message
        if($t -and (Test-YumLookupWordsPlain $t)){ return $t }
        return 'Lookup finished.'
    }
    if($Stage -eq 'Research Error'){ return 'The lookup did not work this time - it is tried again on the next scan.' }
    return ('Looking up: {0}' -f (Get-YumResearchStageWords -Stage $Stage))
}
# Line 166: no stored text that promises to leave something alone is shown. CPU care and freeing memory don't ask this page, and
# there is nowhere to approve anything. The second line (WORDS-HALF-PROMISES-QA-v1.md): four texts that are not always true either.
$script:YumActionPromise='(?i)\bnever\b|^\s*protect\b|\bdo not manage\b|\bleft alone\b|\bleaves? it alone\b|\buser-approved\b|\bexplicit approval\b' +
    '|^\s*review before management\b|\blook it up before YUMRAM manages it\b|\bonce YUMRAM is sure what it is\b|\bonly acts on it while it runs\b'
function Get-YumLookupActionWords {
    # "What YUMRAM will do" for a stored action (ActionLane / Recommendation). The stored value stays as it is: the
    # engine compares it.
    param([string]$Action)
    if([string]::IsNullOrWhiteSpace($Action)){ return '' }
    $t=ConvertTo-YumPlainLookupText $Action -PhrasesOnly   # whole known phrases only: never a word-swapped half sentence
    if($t -match $script:YumActionPromise){ return '' }
    if(Test-YumLookupWordsPlain $t){ return $t }
    return ''
}
function Get-YumRecordActionWords {
    # Line 166 (QA's words, D-041 notes 3 to 5): what stands under "What YUMRAM will do" for one entry; '' when there is nothing
    # that is true for it.
    param($Record)
    $g={param([string]$p) if($null -ne $Record -and $null -ne $Record.PSObject.Properties[$p]){[string]$Record.$p}else{''} }
    $kind=& $g 'Source'; $rec=& $g 'Recommendation'
    $said=@(@((& $g 'ActionLane'),$rec) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { Get-YumLookupActionWords $_ })
    $first=''
    if($kind -eq 'Service'){
        # Known by the service's own name, not by the list on the VPN page: YUMRAM stops every "YumTunnel$" when it puts in a new VPN part.
        # An entry saved before 5.29.3 has no such name: then what Windows calls it and what it starts.
        $svc=& $g 'ServiceName'; $path=& $g 'Path'
        if($svc -like 'YumTunnel$*' -or $svc -like 'WireGuardTunnel$yum-*' -or (-not $svc -and ((& $g 'Name') -like 'YUMRAM VPN tunnel*' -or $path -match '(?i)/tunnelservice\b.*\\yum-'))){ return 'This belongs to a VPN connection added in YUMRAM.' }
        elseif($svc -like 'YumTunnel*' -or $path -match '(?i)\\YumTunnel[^\\]*\.exe'){ }   # the part that takes away a left-over internet block: nothing is said
        # With "Update automatically while I'm away" on, the setup of an update may stop the service of its program.
        elseif(-not [bool]$script:Yum.Config['AppAutoUpdate']){ $first='YUMRAM doesn''t stop it by itself.' }
    }
    elseif($kind -eq 'Process' -and (& $g 'Live') -eq 'True' -and (& $g 'Name') -and (Test-YumOptionalBackgroundProcess -Name (& $g 'Name'))){
        $first='YUMRAM may ask it to close when RAM is low, but only if you turned that on in Settings.'
        $said=@($said | Where-Object { $_ -eq 'Manage only when needed to reach target' })
    }
    # Protected only because it was in front during the scan: that ends when another program comes to the front.
    elseif($kind -eq 'Process' -and (& $g 'Case') -eq 'Front' -and (& $g 'Risk') -eq 'Protected' -and (& $g 'ManualOverride') -ne 'True' -and $rec -eq 'Never manage automatically'){
        $first='Manage only when needed to reach target'
    }
    return (@(@($first)+$said | Where-Object { $_ } | Select-Object -Unique) -join "`n")
}
function Get-YumLookupDetailWords {
    # The details box: reasons, the clues list and the sources. Each part is made plain; a part that still has a lookup
    # word is left out; nothing left -> the fallback.
    param([string]$Text,[string]$Fallback='YUMRAM could not identify this program.')
    if([string]::IsNullOrWhiteSpace($Text)){ return '' }
    $t=ConvertTo-YumPlainLookupText $Text
    if(Test-YumLookupWordsPlain $t){ return $t }
    $keep=@(($t -split '\s*;\s*|(?<=\.)\s+|\s*,\s+') | Where-Object { $_.Trim() -and (Test-YumLookupWordsPlain $_) } | ForEach-Object { $_.Trim().TrimEnd('.') })
    if($keep.Count){ return (($keep -join '; ')+'.') }
    return $Fallback
}
function Get-YumLookupNameWords {
    # A name on the status line. The engine's own work-list names become words; a program's own name is shown as it is.
    param([string]$Name)
    switch -regex ($Name){
        '(?i)^Review Research Queue$' { return 'programs not identified yet' }
        default { return $Name }
    }
}
function Update-YumIntelligenceActivityLook {
    # 5.15.2 (user report: a running scan was hard to notice): outline the strip in the brand colour and show
    # a big percentage while anything runs; calm look when idle.
    param($State)
    try{
        if($null -eq $State.ActivityCard){return}
        $running=([bool]$State.Busy -or [bool]$State.ResearchBusy)
        if($running){$State.ActivityCard.BorderBrush=Get-YumBrush '#C084FC'}else{$State.ActivityCard.ClearValue([System.Windows.Controls.Border]::BorderBrushProperty)}
        $State.ActivityCard.BorderThickness=New-Object System.Windows.Thickness ($(if($running){2}else{1}))
        $State.ActivityStatus.Foreground=if($running){Get-YumBrush '#C084FC'}else{Get-YumBrush '#86EFAC'}
        $State.ActivityPercent.Text=if(-not $running){''}elseif($State.ActivityProgress.IsIndeterminate){'working…'}else{'{0:N0} %' -f [double]$State.ActivityProgress.Value}
    }catch{}
}
function Show-YumKeepRepair {
    # Q-140: says once that wrong saved advice was put right. The next visit to the page takes the line away (without numbers).
    param([Parameter(Mandatory)][hashtable]$State,[int]$Windows=0,[int]$Others=0)
    $line=$State['KeepRepaired']; if($null -eq $line){ return }
    $text=Get-YumKeepRepairText -Windows $Windows -Others $Others
    if($text){ $line.Text=$text; $line.Visibility='Visible'; $State.KeepRepairSeen=$false }
    elseif([bool]$State['KeepRepairSeen']){ $line.Visibility='Collapsed' }
}
function Show-YumPartNotices {
    # D-047, addendum 4: a notice for each choice by hand after which a part of Windows didn't say "Keep" or "Careful". It stays, on
    # every visit, until one of its two buttons is pressed; leaving the page is not an answer. The words are QA's.
    param([Parameter(Mandatory)][hashtable]$State)
    $box=$State['PartNotices']; if($null -eq $box -or $null -eq $State.Data){ return }
    $items=@(foreach($r in @($State.Data.Records)){
        if(-not (Test-YumPartChoiceOpen -Record $r)){ continue }
        [pscustomobject]@{Record=$r;Name=[string]$r.Name;Title=('{0} is a part of Windows' -f [string]$r.Name);Open='Visible';Done='Collapsed';Result=''
            Said=('You marked it as "{0}". YUMRAM then said "{1}". That advice was wrong: please leave it on.' -f (Get-YumOrganizeLabel -Category ([string]$r.Category)),(Get-YumRecordAdvice -Record $r).Label)
            Did='Your choice didn''t turn anything off. At most, YUMRAM freed some of its memory. If you turned it off yourself, please turn it back on in Windows.'}
    })
    $box.ItemsSource=[object[]]$items; $box.Visibility=$(if($items.Count){'Visible'}else{'Collapsed'})
}
function Set-YumPartNoticeAnswer {
    # One of the two buttons of a notice was pressed. The notice then says what happened; it is gone on the next visit.
    param([Parameter(Mandatory)][hashtable]$State,$Item,[switch]$Keep)
    if($null -eq $Item -or [string]$Item.Open -ne 'Visible'){ return }
    $choice=Get-YumOrganizeLabel -Category ([string]$Item.Record.Category)
    if(Set-YumPartAnswer -Record $Item.Record -Keep:$Keep){
        $Item.Open='Collapsed'; $Item.Result=$(if($Keep){'{0} now says "Keep".' -f $Item.Name}else{'Nothing was changed. {0} is still marked as "{1}".' -f $Item.Name,$choice})
        Write-YumLog ('A part of Windows that was marked by hand: {0}.' -f $(if($Keep){'the choice was taken away, it says "Keep"'}else{'the choice stays'}))
    }else{ $Item.Result='That didn''t save. Nothing was changed. Please try again.' }
    $Item.Done='Visible'
    $all=@($State.PartNotices.ItemsSource); $State.PartNotices.ItemsSource=$null; $State.PartNotices.ItemsSource=[object[]]$all
    if($Keep){ Update-YumIntelligenceList -State $State -Force; try{ Update-YumIntelligenceSelectionPanel -State $State }catch{} }
}

function Start-YumIntelligenceScanAsync {
    param([Parameter(Mandatory)][hashtable]$State)
    if($State.Busy){return}
    $State.Busy=$true
    if($null -ne $State.Refresh){$State.Refresh.IsEnabled=$false}
    $mode=if([bool]$State.ForceFreshResearch){'Identifying all programs again'}else{'Identifying programs'}
    $State.Summary.Text=('{0}… programs YUMRAM cannot name yet stay listed, so you can look them up.' -f $mode)
    $State.LastScan.Text='Scanning…'
    $root=$script:Yum.Root
    $max=[int]$script:Yum.Config.ScannerMaxItems
    $fg=0
    $gamePid=0
    try{$fg=[int](Get-YumForegroundProcessId)}catch{}
    try{$gamePid=Get-YumGamePidToProtect}catch{}
    $knownGames=@()
    $optionalApps=@()
    try{$knownGames=@($script:Yum.Config.KnownGames)}catch{}
    try{$optionalApps=@($script:Yum.Config.OptionalBackgroundProcesses)}catch{}
    $worker=[powershell]::Create()
    try {
        [void]$worker.AddScript({param($root,$max,$fg,$gamePid,$knownGames,$optionalApps,$config)
            $ErrorActionPreference='Stop'
            try {
                $script:Yum=[pscustomobject]@{Root=$root;ConfigDirectory=$(if($env:YUMRAM_DATA -and [IO.File]::Exists((Join-Path $root 'install-root.txt'))){$env:YUMRAM_DATA}else{$root});Config=$config}
                $loggingPath=Join-Path $root 'Core\Logging.ps1';if(Test-Path -LiteralPath $loggingPath){. $loggingPath | Out-Null}
                $scannerPath=Join-Path $root 'Core\Scanner.ps1'
                if(-not (Test-Path -LiteralPath $scannerPath)){throw "Scanner module not found: $scannerPath"}
                . $scannerPath | Out-Null
                $researchPath=Join-Path $root 'Core\Research.ps1'; if(Test-Path -LiteralPath $researchPath){. $researchPath | Out-Null}
                Write-Output (Invoke-YumNewSystemScan -MaxItems $max -ForegroundPid $fg -GamePid $gamePid -KnownGames $knownGames -OptionalApps $optionalApps -SkipResearch)
            } catch {
                Write-Output ([pscustomobject]@{Status='Failed';Timestamp=Get-Date;DurationMs=0;Processes=@();Services=@();Apps=@();Records=@();Errors=@(('Scanner worker: {0}' -f $_.Exception.Message));ProcessCount=0;ServiceCount=0;AppCount=0;RecordCount=0})
            }
        }).AddArgument($root).AddArgument($max).AddArgument($fg).AddArgument($gamePid).AddArgument($knownGames).AddArgument($optionalApps).AddArgument($script:Yum.Config)
        $async=$worker.BeginInvoke()
        $poll=New-Object System.Windows.Threading.DispatcherTimer
        $poll.Interval=[TimeSpan]::FromMilliseconds(100)
        $poll.Tag=@{Worker=$worker;Async=$async;State=$State;Started=(Get-Date);TimeoutSeconds=90}
        $poll.Add_Tick({param($s,$e)
            $ctx=$s.Tag
            if(-not $ctx.Async.IsCompleted){
                if(((Get-Date)-$ctx.Started).TotalSeconds -ge [double]$ctx.TimeoutSeconds){
                    $s.Stop();try{$ctx.Worker.Stop()}catch{};try{$ctx.Worker.Dispose()}catch{};$ctx.State.Busy=$false;if($null -ne $ctx.State.Refresh){$ctx.State.Refresh.IsEnabled=$true};$ctx.State.LastScan.Text='Scan timed out after 90 seconds.';$ctx.State.Summary.Text='Identifying programs took too long and was stopped. Nothing was changed - press Identify programs to try again.';try{$ctx.State.ActivityStatus.Text='Scan timeout';$ctx.State.ActivityDetail.Text='The scan exceeded the 90-second safety limit. No partial results were applied.';$ctx.State.ActivityProgress.IsIndeterminate=$false;$ctx.State.ActivityProgress.Value=0}catch{};Set-YumFooter ' Identifying programs took too long and was stopped.';Write-YumLog 'Intelligence Scan timed out after 90 seconds.'
                }
                return
            }
            $s.Stop()
            try {
                $result=@($ctx.Worker.EndInvoke($ctx.Async)) | Where-Object {$null -ne $_ -and $null -ne $_.PSObject.Properties['Records'] -and $null -ne $_.PSObject.Properties['Status']} | Select-Object -Last 1
                if($null -eq $result){throw 'Scanner returned no structured result.'}
                $baseData=[pscustomobject]@{
                    Records=@($result.Records)
                    Timestamp=$result.Timestamp
                    ProcessCount=[int]$result.ProcessCount
                    ServiceCount=[int]$result.ServiceCount
                    AppCount=[int]$result.AppCount
                    Errors=$(try { if($null -ne $result.PSObject.Properties['Errors']){@($result.Errors)}else{@()} } catch {@()})
                    Status=[string]$result.Status
                    DurationMs=[double]$result.DurationMs
                    SavedCount=0
                    DatabaseCount=0
                }
                $ctx.State.Data=$baseData
                foreach($scanErr in @($baseData.Errors)){ try { Write-YumLog ('Intelligence Scan detail: ' + [string]$scanErr) } catch {} }
                # Merge live records into the persistent intelligence catalog using plain PowerShell 5.1-safe collections.
                $ctx.State.Data=[pscustomobject]@{Records=@($ctx.State.Data.Records);Timestamp=$ctx.State.Data.Timestamp;ProcessCount=$ctx.State.Data.ProcessCount;ServiceCount=$ctx.State.Data.ServiceCount;AppCount=$ctx.State.Data.AppCount;Errors=@($ctx.State.Data.Errors);Status=$ctx.State.Data.Status;DurationMs=$ctx.State.Data.DurationMs;SavedCount=0;DatabaseCount=0}
                try {
                    if($null -eq $script:Yum.IntelligenceDb -or -not ($script:Yum.IntelligenceDb -is [hashtable])){
                        [void](Load-YumIntelligenceDb)
                    }
                    if($null -eq $script:Yum.IntelligenceDb -or -not ($script:Yum.IntelligenceDb -is [hashtable])){
                        $script:Yum.IntelligenceDb=@{}
                    }
                    $live=@($result.Records)
                    try { $live=@(Apply-YumManualOrganizations -Records $live) } catch { Write-YumLogException -Context 'Manual organization apply failed during Intelligence scan' -Exception $_.Exception }
                    # Every intelligence record must expose a complete research-state contract before the UI filters/counts it.
                    foreach($record in $live){
                        if($null -eq $record){continue}
                        try { [void](Ensure-YumIntelligenceRecordSchema -Record $record) } catch {}
                        try {
                            if($null -eq $record.PSObject.Properties['ResearchStatus']){$record|Add-Member -NotePropertyName ResearchStatus -NotePropertyValue 'Not Researched' -Force}
                            if($null -eq $record.PSObject.Properties['ResearchComplete']){$record|Add-Member -NotePropertyName ResearchComplete -NotePropertyValue $false -Force}
                            if($null -eq $record.PSObject.Properties['ResearchPerformed']){$record|Add-Member -NotePropertyName ResearchPerformed -NotePropertyValue $false -Force}
                            if($null -eq $record.PSObject.Properties['ResearchExhausted']){$record|Add-Member -NotePropertyName ResearchExhausted -NotePropertyValue $false -Force}
                            if($null -eq $record.PSObject.Properties['ResearchConfidence']){$record|Add-Member -NotePropertyName ResearchConfidence -NotePropertyValue 0 -Force}
                            if($null -eq $record.PSObject.Properties['ResearchSources']){$record|Add-Member -NotePropertyName ResearchSources -NotePropertyValue @() -Force}
                            if($null -eq $record.PSObject.Properties['ResearchLinks']){$record|Add-Member -NotePropertyName ResearchLinks -NotePropertyValue @() -Force}
                            if($null -eq $record.PSObject.Properties['ResearchReason']){$record|Add-Member -NotePropertyName ResearchReason -NotePropertyValue 'Not looked up yet - Identify programs looks it up.' -Force}
                            if($null -eq $record.PSObject.Properties['Placement']){$record|Add-Member -NotePropertyName Placement -NotePropertyValue '' -Force}
                            if($null -eq $record.PSObject.Properties['ActionLane']){$record|Add-Member -NotePropertyName ActionLane -NotePropertyValue ([string]$record.Recommendation) -Force}
                        } catch { Write-YumLogException -Context ('Intelligence research-state normalization failed for {0}' -f [string]$record.Name) -Exception $_.Exception }
                    }
                    $previousDb=@{}
                    $previousStableDb=@{}
                    # Q-140: 5.29.0 saved "Turn off is fine" for parts of Windows. What the scan protects now wins over that, once.
                    $keepRepair=([string]$ctx.State.Data.Status -ne 'Failed' -and $live.Count -gt 0 -and (Test-YumSavedAnswersOld -Items @($script:Yum.IntelligenceDb.Values)))
                    $keepFixed=0;$keepWindows=0;$keepServices=@{}
                    if($keepRepair -or @($script:Yum.IntelligenceDb.Values | Where-Object { $null -ne $_ -and $null -ne $_.PSObject.Properties['ManualOverride'] -and [bool]$_.ManualOverride -and $null -eq $_.PSObject.Properties['PartWindows'] }).Count){ try{ foreach($ks in @(Get-Service -ErrorAction SilentlyContinue)){ $keepServices[[string]$ks.DisplayName]=[string]$ks.Name } }catch{} }
                    try{foreach($entry in @($script:Yum.IntelligenceDb.GetEnumerator())){if($null -ne $entry -and $null -ne $entry.Value){$previousDb[[string]$entry.Key]=$entry.Value;try{$stableKey=Get-YumStableIntelligenceKey -Record $entry.Value;if(-not [string]::IsNullOrWhiteSpace($stableKey)){$previousStableDb[$stableKey]=$entry.Value}}catch{}}}}catch{}
                    foreach($record in $live){
                        if($null -ne $record){
                            $key=[string]$record.Key
                            $stableKey='';try{$stableKey=Get-YumStableIntelligenceKey -Record $record}catch{}
                            $savedProfile=$null
                            $record|Add-Member -NotePropertyName PartWindows -NotePropertyValue ([bool]($null -ne $record.PSObject.Properties['ScanKeep'] -and [bool]$record.ScanKeep -and (Test-YumPartOfWindows -Record $record))) -Force
                            if(-not [string]::IsNullOrWhiteSpace($stableKey) -and $previousStableDb.ContainsKey($stableKey)){$savedProfile=$previousStableDb[$stableKey]}
                            elseif(-not [string]::IsNullOrWhiteSpace($key) -and $previousDb.ContainsKey($key)){$savedProfile=$previousDb[$key]}
                            if($null -ne $savedProfile){
                                $identityCompatible=$true
                                try{
                                    $currentHash=if($null -ne $record.PSObject.Properties['FileHash']){[string]$record.FileHash}else{''}
                                    $savedHash=if($null -ne $savedProfile.PSObject.Properties['FileHash']){[string]$savedProfile.FileHash}else{''}
                                    $currentSigner=if($null -ne $record.PSObject.Properties['SignerThumbprint']){[string]$record.SignerThumbprint}else{''}
                                    $savedSigner=if($null -ne $savedProfile.PSObject.Properties['SignerThumbprint']){[string]$savedProfile.SignerThumbprint}else{''}
                                    if($currentHash -and $savedHash -and $currentHash -ne $savedHash){$identityCompatible=$false}
                                    if($currentSigner -and $savedSigner -and $currentSigner -ne $savedSigner){$identityCompatible=$false}
                                }catch{}
                                $keepLess=($null -ne $record.PSObject.Properties['ScanKeep'] -and [bool]$record.ScanKeep -and [string]$savedProfile.Risk -ne 'Protected' -and -not [bool]$savedProfile.ManualOverride)
                                if($keepLess -and (Get-YumRecordAdvice -Record $savedProfile).Label -ne 'Keep' -and (Get-YumRecordAdvice -Record $record).Label -eq 'Keep'){ $keepFixed++; if(Test-YumPartOfWindows -Record $record){ $keepWindows++ } }   # Q-140
                                if($identityCompatible -and -not (Test-YumSavedAnswerFits -Record $record -Saved $savedProfile)){$identityCompatible=$false}   # Q-095
                                if($identityCompatible){try{foreach($field in @('Category','Risk','Placement','ActionLane','Recommendation','ResearchStatus','ResearchComplete','ResearchPerformed','ResearchExhausted','ResearchConfidence','ResearchSources','ResearchLinks','ResearchReason','ResearchErrorState','ResearchStarted','ResearchCompleted','FileHash','SignerThumbprint','IdentityState','IdentityConfidence','UnknownReason','AutoResearchEligible','ManualOverride','ManualOrganizationUpdated','PartAnswered')){if($null -ne $savedProfile.PSObject.Properties[$field]){$record|Add-Member -NotePropertyName $field -NotePropertyValue $savedProfile.$field -Force}}}catch{}}
                            }
                            # Clear stale research errors inherited from older queue semantics for protected terminal records.
                            try{
                                $rRisk=[string]$record.Risk;$rPlacement=[string]$record.Placement;$rAction=[string]$record.ActionLane
                                if($rRisk -eq 'Protected' -and $rAction -notmatch '(?i)\bReview\b' -and $rPlacement -notin @('Review Queue','Unknown / Quarantine for Review')){
                                    $record|Add-Member -NotePropertyName ResearchStatus -NotePropertyValue 'Organized' -Force
                                    $record|Add-Member -NotePropertyName ResearchComplete -NotePropertyValue $true -Force
                                    $record|Add-Member -NotePropertyName ResearchExhausted -NotePropertyValue $true -Force
                                    $record|Add-Member -NotePropertyName ResearchErrorState -NotePropertyValue '' -Force
                                    $record|Add-Member -NotePropertyName ResearchReason -NotePropertyValue 'Part of Windows or protected - nothing to look up.' -Force
                                }
                            }catch{}
                            $storageKey='';try{$storageKey=Get-YumStableIntelligenceKey -Record $record}catch{};if([string]::IsNullOrWhiteSpace($storageKey)){$storageKey=$key};if(-not [string]::IsNullOrWhiteSpace($storageKey)){$record|Add-Member -NotePropertyName StableIdentityKey -NotePropertyValue $storageKey -Force;$script:Yum.IntelligenceDb[$storageKey]=$record}
                        }
                    }
                    $savedItems=@()
                    foreach($entry in @($script:Yum.IntelligenceDb.GetEnumerator())){
                        if($null -ne $entry -and $null -ne $entry.Value){$savedItems += $entry.Value}
                    }
                    $liveKeys=@{}
                    $liveStableKeys=@{}
                    $merged=@()
                    foreach($record in $live){
                        if($null -ne $record){
                            $key=[string]$record.Key
                            if(-not [string]::IsNullOrWhiteSpace($key)){$liveKeys[$key]=$true}
                            try{$stable=[string](Get-YumStableIntelligenceKey -Record $record);if(-not [string]::IsNullOrWhiteSpace($stable)){$liveStableKeys[$stable]=$true}}catch{}
                            $merged += $record
                        }
                    }
                    foreach($saved in $savedItems){
                        if($null -eq $saved){continue}
                        $savedKey=[string]$saved.Key
                        $savedStable='';try{$savedStable=Get-YumStableIntelligenceKey -Record $saved}catch{}
                        if(((-not [string]::IsNullOrWhiteSpace($savedStable)) -and $liveStableKeys.ContainsKey($savedStable)) -or ((-not [string]::IsNullOrWhiteSpace($savedKey)) -and $liveKeys.ContainsKey($savedKey))){continue}
                        if($keepRepair){
                            $did='Stays'; try{ $did=Repair-YumSavedPart -Saved $saved -ServiceNames $keepServices }catch{ Write-YumLogException -Context 'Saved advice could not be checked' -Exception $_.Exception }
                            if($did -eq 'Drop'){ foreach($dk in @($script:Yum.IntelligenceDb.Keys | Where-Object { [object]::ReferenceEquals($script:Yum.IntelligenceDb[$_],$saved) })){ [void]$script:Yum.IntelligenceDb.Remove($dk) }; continue }
                            if($did -eq 'Corrected'){ $keepFixed++; $keepWindows++ }
                            if($null -eq $saved.PSObject.Properties['ScanRisk']){ $saved|Add-Member -NotePropertyName ScanRisk -NotePropertyValue '' -Force }
                        }
                        if([bool]$saved.ManualOverride -and $null -eq $saved.PSObject.Properties['PartWindows']){   # chosen by hand and not running now: asked once
                            $partOf=$false; try{ $partOf=[bool](Get-YumSavedPartReason -Saved $saved -ServiceNames $keepServices) }catch{ Write-YumLogException -Context 'A choice by hand could not be checked' -Exception $_.Exception }
                            $saved|Add-Member -NotePropertyName PartWindows -NotePropertyValue $partOf -Force
                        }
                        # 5.24.0: a per-user service instance from an earlier sign-in ("…User Service_18fc80") no longer
                        # exists; the live scan now lists it once under its stable name. Drop the old copy for good.
                        if([string]$saved.Source -eq 'Service' -and [string]$saved.Name -match '_[0-9a-f]{4,8}$'){
                            try{ foreach($dk in @($script:Yum.IntelligenceDb.Keys | Where-Object { [object]::ReferenceEquals($script:Yum.IntelligenceDb[$_],$saved) })){ [void]$script:Yum.IntelligenceDb.Remove($dk) } }catch{}
                            continue
                        }
                        try {
                            [void](Ensure-YumIntelligenceRecordSchema -Record $saved)
                            if($null -eq $saved.PSObject.Properties['Memory']){$saved|Add-Member -NotePropertyName Memory -NotePropertyValue '—' -Force}else{$saved.Memory='—'}
                            if($null -eq $saved.PSObject.Properties['CPU']){$saved|Add-Member -NotePropertyName CPU -NotePropertyValue '—' -Force}else{$saved.CPU='—'}
                            if($null -eq $saved.PSObject.Properties['PID']){$saved|Add-Member -NotePropertyName PID -NotePropertyValue '—' -Force}else{$saved.PID='—'}
                            $saved.Live=$false;$saved.StateText='Saved';Set-YumSavedReason -Saved $saved
                            $merged += $saved
                        } catch { Write-YumLogException -Context ('Saved Intelligence record normalization failed for {0}' -f [string]$saved.Name) -Exception $_.Exception }
                    }
                    # Final UI-boundary normalization: no record reaches filters, counts, or ListView without the full schema.
                    foreach($boundRecord in @($merged)){
                        if($null -eq $boundRecord){continue}
                        [void](Ensure-YumIntelligenceRecordSchema -Record $boundRecord)
                        Limit-YumMicrosoftAdvice -Record $boundRecord   # Q-141: also what an older version saved
                        if($null -eq $boundRecord.PSObject.Properties['ResearchStatus']){throw ('Intelligence record schema validation failed for {0}: ResearchStatus missing.' -f [string]$boundRecord.Name)}
                        if($null -eq $boundRecord.PSObject.Properties['ManualOverride']){throw ('Intelligence record schema validation failed for {0}: ManualOverride missing.' -f [string]$boundRecord.Name)}
                    }
                    $ctx.State.Data.Records=@($merged)
                    foreach($live in @($ctx.State.Data.Records)){try{if($null -eq $live.PSObject.Properties['StateText']){$live|Add-Member -NotePropertyName StateText -NotePropertyValue 'LIVE' -Force};if($null -eq $live.PSObject.Properties['Placement']){$live|Add-Member -NotePropertyName Placement -NotePropertyValue '' -Force};if($null -eq $live.PSObject.Properties['ActionLane']){$live|Add-Member -NotePropertyName ActionLane -NotePropertyValue $live.Recommendation -Force}}catch{}}
                    $ctx.State.Data=[pscustomobject]@{Records=@($ctx.State.Data.Records);Timestamp=$ctx.State.Data.Timestamp;ProcessCount=$ctx.State.Data.ProcessCount;ServiceCount=$ctx.State.Data.ServiceCount;AppCount=$ctx.State.Data.AppCount;Errors=@($ctx.State.Data.Errors);Status=$ctx.State.Data.Status;DurationMs=$ctx.State.Data.DurationMs;SavedCount=[int]$script:Yum.IntelligenceDb.Count;DatabaseCount=[int]$script:Yum.IntelligenceDb.Count;ResearchCount=@($ctx.State.Data.Records|Where-Object{$null -ne $_.PSObject.Properties['ResearchPerformed'] -and [bool]$_.ResearchPerformed}).Count;ReviewResolvedCount=@($ctx.State.Data.Records|Where-Object{$null -ne $_.ResearchStatus -and $_.ResearchStatus -in @('Organized','Unknown')}).Count;UnknownCount=@($ctx.State.Data.Records|Where-Object{$_.Risk -eq 'Unknown'}).Count}
                    [void](Save-YumIntelligenceDb -Database $script:Yum.IntelligenceDb)
                    if($keepFixed -gt 0){ Write-YumLog ('Saved advice put right: {0} say "Keep" again, {1} of them are parts of Windows.' -f $keepFixed,$keepWindows); Show-YumKeepRepair -State $ctx.State -Windows $keepWindows -Others ($keepFixed-$keepWindows) }
                    Show-YumPartNotices -State $ctx.State
                } catch {
                    $savedCount=if($null -ne $script:Yum.IntelligenceDb -and $script:Yum.IntelligenceDb -is [hashtable]){[int]$script:Yum.IntelligenceDb.Count}else{0};$ctx.State.Data=[pscustomobject]@{Records=@($ctx.State.Data.Records);Timestamp=$ctx.State.Data.Timestamp;ProcessCount=$ctx.State.Data.ProcessCount;ServiceCount=$ctx.State.Data.ServiceCount;AppCount=$ctx.State.Data.AppCount;Errors=@($ctx.State.Data.Errors)+@('Database merge failed');Status=$ctx.State.Data.Status;DurationMs=$ctx.State.Data.DurationMs;SavedCount=$savedCount;DatabaseCount=$savedCount}
                    Write-YumLogException -Context 'Intelligence database merge failed' -Exception $_.Exception
                }
                # Build the unresolved queue BEFORE using it in completion UI.
                # StrictMode otherwise throws here and leaves the visual activity state stuck at SCANNING.
                # 5.24.0 (user: "intelligence scan always leaves 5/6 Microsoft items for review"): saved items that are not
                # running now (a stopped service) were never researched and stayed in Review. Research them too when
                # their program file still exists.
                $researchInput=@($ctx.State.Data.Records | Where-Object { $null -ne $_ -and ([bool]$_.Live -or [string]$_.ResearchStatus -eq 'Unknown' -or -not [string]::IsNullOrWhiteSpace((Get-YumResearchExecutablePath -Path ([string]$_.Path)))) -and (Test-YumResearchUnresolved -Record $_) })
                # Re-check all: every live item that the user did not file by hand, not only the unresolved ones.
                if([bool]$ctx.State['RecheckAll']){
                    $ctx.State.RecheckAll=$false
                    $researchInput=@($ctx.State.Data.Records | Where-Object { $null -ne $_ -and [bool]$_.Live -and -not ($null -ne $_.PSObject.Properties['ManualOverride'] -and [bool]$_.ManualOverride) })
                }
                $byItself=[bool]$ctx.State['KeepCheck']; $ctx.State.KeepCheck=$false; if($byItself){ $researchInput=@() }   # Q-140: nobody pressed anything, so nothing is looked up
                Write-YumLog ('Research queue prepared: {0} unresolved records.' -f $researchInput.Count)
                Update-YumIntelligenceList -State $ctx.State
                $ctx.State.LastScan.Text=('Updated {0:HH:mm:ss} — {1} processes, {2} services, {3} apps' -f [datetime]$ctx.State.Data.Timestamp,$ctx.State.Data.ProcessCount,$ctx.State.Data.ServiceCount,$ctx.State.Data.AppCount)
                try{ if(-not [bool]$script:Yum.Config['IntelligenceIntroDone']){ Update-YumConfigValue -Name IntelligenceIntroDone -Value $true }; $script:Yum.Ui.IntelBanner.Visibility='Collapsed' }catch{}   # 5.27.3: the first-run offer is done
                # RUN SCAN owns the complete intelligence workflow. As soon as the inventory exists,
                # automatically research only unresolved live records. This keeps the user to one button.
                if($researchInput.Count -gt 0 -and -not $ctx.State.ResearchBusy){
                    $ctx.State.ForceFreshResearch=$false
                    try {
                        $ctx.State.ActivityStatus.Text='Looking up programs YUMRAM does not know'
                        $ctx.State.ActivityDetail.Text=('Scan finished - now looking up {0} programs YUMRAM does not know yet.' -f $researchInput.Count)
                        $ctx.State.ActivityProgress.IsIndeterminate=$true
                    } catch {}
                    Start-YumIntelligenceResearchAsync -State $ctx.State -Records $researchInput
                } else {
                    try{$ctx.State.ActivityStatus.Text='Scan complete';$ctx.State.ActivityDetail.Text='The list is up to date.';$ctx.State.ActivityProgress.IsIndeterminate=$false;$ctx.State.ActivityProgress.Value=100}catch{}
                }
                $saved=[int]$ctx.State.Data.SavedCount
                if($null -ne $ctx.State.DatabaseStatus){$ctx.State.DatabaseStatus.Text=('Saved on this PC • {0:N0} programs' -f $saved)}
                if($null -ne $ctx.State.DatabaseCount){$ctx.State.DatabaseCount.Text=('{0:N0}' -f $saved)}
                if([string]$ctx.State.Data.Status -eq 'Failed'){
                    $ctx.State.Summary.Text='Identifying programs did not finish. Nothing was changed - press Identify programs to try again.';Set-YumFooter ' Identifying programs did not finish.'
                }
                elseif(@($ctx.State.Data.Errors).Count -gt 0){
                    $ctx.State.Summary.Text=('Scan finished with {0} warnings. The list shows everything that could be read.' -f @($ctx.State.Data.Errors).Count);Set-YumFooter ' Identifying programs finished; some parts could not be read.'
                }
                elseif($researchInput.Count -gt 0){
                    $ctx.State.Summary.Text=('Scan finished - {0} programs found. Now looking up {1} that YUMRAM does not know yet.' -f @($ctx.State.Data.Records).Count,$researchInput.Count);Set-YumFooter (' Scan finished - looking up {0} programs.' -f $researchInput.Count)
                }
                elseif($byItself){
                    $ctx.State.Summary.Text=('Scan finished - {0} programs found.' -f @($ctx.State.Data.Records).Count);Set-YumFooter ' Identifying programs finished.'
                }
                else{
                    $ctx.State.Summary.Text=('Scan finished - {0} programs found. YUMRAM already knows every one.' -f @($ctx.State.Data.Records).Count);Set-YumFooter ' Identifying programs finished • nothing to look up.'
                }
            } catch {
                Write-YumLogException -Context 'Intelligence Scan result/UI application failed' -Exception $_.Exception
                $ctx.State.Summary.Text='Identifying programs did not finish. Press Identify programs to try again.';$ctx.State.LastScan.Text='Scan failed'
            } finally {
                $ctx.State.Busy=$false
                if($null -ne $ctx.State.Refresh){$ctx.State.Refresh.IsEnabled=$true;$ctx.State.Refresh.Content='  Identify programs'}
                # Busy is cleared above. Recompute the research-button state now; the scan
                # completion refresh intentionally ran while Busy=$true and therefore disabled it.
                # A revision-based refresh may otherwise skip this state transition.
                if($null -ne $ctx.State.RunResearch -and -not $ctx.State.ResearchBusy){
                    $ctx.State.RunResearch.Content='  Look up unknown programs online'
                    $hasRecords=$false
                    try{$hasRecords=(@($ctx.State.Data.Records|Where-Object{$null -ne $_}).Count -gt 0)}catch{}
                    $ctx.State.RunResearch.IsEnabled=$hasRecords
                }
                # Never leave the activity panel visually stuck in SCANNING after an exception.
                try{
                    if([string]$ctx.State.ActivityStatus.Text -eq 'Scanning system'){
                        $ctx.State.ActivityStatus.Text='Scan error'
                        $ctx.State.ActivityDetail.Text='Identifying programs did not finish. Press Identify programs to try again.'
                        $ctx.State.ActivityProgress.IsIndeterminate=$false
                    }
                }catch{}
                try{$ctx.Worker.Dispose()}catch{}
            }
        })
        $poll.Start()
    } catch {try{$worker.Dispose()}catch{};$State.Busy=$false;throw}
}
function Update-YumIntelligenceList {
    param([Parameter(Mandatory)][hashtable]$State,[switch]$Force)
    if($null -eq $State.Data){$State.Summary.Text='Building the list…';try{$State.RunResearch.IsEnabled=$false}catch{};return}
    $revision=0;try{$revision=[int]$script:Yum.IntelligenceViewRevision}catch{}
    if(-not $Force -and [int]$State.LastRenderedRevision -eq $revision -and -not $State.Busy -and -not $State.ResearchBusy){return}
    $all=@($State.Data.Records)
    $researchable=@($all|Where-Object{Test-YumResearchUnresolved -Record $_})
    # Keep the manual research control clickable whenever Intelligence has records loaded.
    # The click handler performs the final queue calculation and reports a clear no-op when appropriate.
    try{$State.RunResearch.IsEnabled=(-not $State.Busy -and -not $State.ResearchBusy -and $all.Count -gt 0)}catch{}
    # 5.28.5: "Research this item again" turned itself off on click and nothing turned it back on.
    try{$State.ResearchSelected.IsEnabled=(-not $State.Busy -and -not $State.ResearchBusy -and $all.Count -gt 0)}catch{}
    $query=''; try{$query=$State.Search.Text.Trim().ToLowerInvariant()}catch{}
    $filter='All Items'; try{$filter=Get-YumComboItemKey $State.Filter.SelectedItem}catch{}
    $rows=$all
    switch($filter){
        'Review Queue' {$rows=@($rows|Where-Object {Test-YumResearchUnresolved -Record $_})}
        'Needs Research' {$rows=@($rows|Where-Object {Test-YumResearchUnresolved -Record $_})}
        'Researching' {$rows=@($rows|Where-Object {[string]$_.ResearchStatus -eq 'Researching'})}
        'Research Errors' {$rows=@($rows|Where-Object {$_.ResearchStatus -eq 'Research Error'})}
        'Cached / Knowledge' {$rows=@($rows|Where-Object {$null -ne $_.PSObject.Properties['ResearchRunDisposition'] -and [string]$_.ResearchRunDisposition -eq 'Cached'})}
        'Organized' {$rows=@($rows|Where-Object {Test-YumLookupIdentified -Record $_})}
        'Unknown' {$rows=@($rows|Where-Object {$_.ResearchStatus -eq 'Unknown' -or $_.Risk -eq 'Unknown'})}
        'Protected' {$rows=@($rows|Where-Object {$_.Risk -eq 'Protected'})}
        'Games' {$rows=@($rows|Where-Object {$_.Category -match 'Game' -or $_.Category -match '(?i)gaming'})}
        'Apps' {$rows=@($rows|Where-Object {$_.Category -in @('Apps','Background App','User Application','Identified Applications','User Background Apps')})}
        'Services' {$rows=@($rows|Where-Object {$_.Source -eq 'Service' -or $_.Category -eq 'Services'})}
        'Startup' {$rows=@($rows|Where-Object {$_.Source -eq 'Startup' -or $_.Category -eq 'Startup App' -or $_.Category -eq 'Startup Inventory'})}
        'Drivers / Hardware' {$rows=@($rows|Where-Object {$_.Category -in @('Drivers / Hardware','Drivers','Hardware') -or $_.Risk -eq 'Protected' -and [string]$_.Reason -match '(?i)driver|hardware'})}
        'Processes' {$rows=@($rows|Where-Object {$_.Source -eq 'Process'})}
        default {$rows=$all}
    }
    if($query){$rows=@($rows|Where-Object {([string]$_.Name).ToLowerInvariant().Contains($query) -or ([string]$_.Category).ToLowerInvariant().Contains($query) -or ([string]$_.Publisher).ToLowerInvariant().Contains($query) -or ([string]$_.ResearchReason).ToLowerInvariant().Contains($query) -or ([string]$_.Reason).ToLowerInvariant().Contains($query) -or ($null -ne $_.PSObject.Properties['KnownApp'] -and ([string]$_.KnownApp).ToLowerInvariant().Contains($query)) -or ($null -ne $_.PSObject.Properties['DisplayName'] -and ([string]$_.DisplayName).ToLowerInvariant().Contains($query))})}
    $signature=('{0}|{1}|rev={2}|count={3}' -f $filter,$query,$revision,$rows.Count)
    if($signature -ne [string]$State.LastListSignature){
        $selectedKey=''; try{if($null -ne $State.ListView.SelectedItem){$selectedKey=[string]$State.ListView.SelectedItem.Key}}catch{}
        Set-YumAdviceLabel -Records @($rows)
        $State.ListView.ItemsSource=[object[]]@($rows)
        try{if($State.ContainsKey('ResultCount') -and $null -ne $State.ResultCount){$State.ResultCount.Text=('{0:N0} of {1:N0} items' -f $rows.Count,$all.Count)}}catch{}
        $State.LastListSignature=$signature
        $State.LastRenderedRevision=$revision
        if(-not [string]::IsNullOrWhiteSpace($selectedKey)){
            foreach($item in @($State.ListView.Items)){
                if($null -ne $item -and [string]$item.Key -eq $selectedKey){$State.ListView.SelectedItem=$item;break}
            }
        }
    }
    $live=@($all|Where-Object {$_.Live})
    $needs=@($all|Where-Object {Test-YumResearchUnresolved -Record $_})
    $resolved=@($all|Where-Object {Test-YumLookupIdentified -Record $_})
    $unknown=@($all|Where-Object {$_.ResearchStatus -eq 'Unknown' -or $_.Risk -eq 'Unknown'})
    $protected=@($all|Where-Object {$_.Risk -eq 'Protected'})
    $cached=0;$errors=0;$researching=0
    foreach($r in $all){
        if($null -ne $r.PSObject.Properties['ResearchStatus'] -and [string]$r.ResearchStatus -eq 'Research Error'){$errors++}
        elseif($null -ne $r.PSObject.Properties['ResearchStatus'] -and [string]$r.ResearchStatus -eq 'Researching'){$researching++}
    }
    try{if($null -ne $State.Data.PSObject.Properties['CachedCount']){$cached=[int]$State.Data.CachedCount}}catch{}
    $State.ScannedCount.Text=[string]@($State.Data.Records).Count   # 5.5: "ALL ITEMS" card = everything in the list (live + saved)
    $State.ReviewCount.Text=[string]$needs.Count
    $State.ResearchingCount.Text=if($State.ResearchBusy){if($null -ne $State.ResearchProgressCount){[string]$State.ResearchProgressCount}else{[string]$researching}}else{[string]$researching}
    $State.ResolvedCount.Text=[string]$resolved.Count
    $State.UnknownCount.Text=[string]$unknown.Count
    $State.ProtectedCount.Text=[string]$protected.Count
    $State.CachedCount.Text=[string]$cached
    $State.ResearchErrorCount.Text=[string]$errors
    if($null -ne $State.DatabaseCount){$State.DatabaseCount.Text=('{0:N0} saved records' -f [int]$script:Yum.IntelligenceDb.Count)}
    if($State.ResearchBusy){$State.ResearchProgress.Text=if($null -ne $State.ResearchProgressText){[string]$State.ResearchProgressText}else{'Looking up…'}}elseif(-not $State.Busy){$State.ResearchProgress.Text=($(if($needs.Count -gt 0){'Ready • {0} items not checked yet - Identify programs checks them' -f $needs.Count}else{'Ready • everything is checked'})); try{$State.ActivityStatus.Text='Ready';$State.ActivityDetail.Text=('Press Identify programs to check everything on this PC. Click any item to see what it is and our advice.' -f $needs.Count);$State.ActivityProgress.IsIndeterminate=$false;$State.ActivityProgress.Value=0}catch{}}
    $State.Summary.Text=('Showing {0} of {1} • not checked yet {2} • identified {3} • not identified {4} • will retry {5}' -f $rows.Count,$all.Count,$needs.Count,$resolved.Count,$unknown.Count,$errors)
}


function Get-YumLastReclaimView {
    $last=$script:Yum.LastReclaim
    if($null -eq $last){
        return [pscustomobject]@{HasResult=$false;Rows=@();Summary='No reclaim has been completed yet.';AvailableGB=$null;GainGB=0.0;WorkingSetReducedMB=0.0;Timestamp=$null}
    }
    [pscustomobject]@{
        HasResult=$true
        Rows=@((Get-YumSafePropertyValue -Object $last -Name 'Rows' -Default @()))
        Summary=[string](Get-YumSafePropertyValue -Object $last -Name 'Summary' -Default 'Reclaim completed.')
        AvailableGB=[double](Get-YumSafePropertyValue -Object (Get-YumSafePropertyValue -Object $last -Name 'After' -Default $null) -Name 'AvailableGB' -Default 0.0)
        GainGB=[double](Get-YumSafePropertyValue -Object $last -Name 'AvailableGainGB' -Default 0.0)
        WorkingSetReducedMB=[double](Get-YumSafePropertyValue -Object $last -Name 'WorkingSetReducedMB' -Default 0.0)
        Timestamp=Get-YumSafePropertyValue -Object $last -Name 'Timestamp' -Default $null
        VerificationStatus=[string](Get-YumSafePropertyValue -Object $last -Name 'VerificationStatus' -Default 'Pending')
        RetainedGainGB=Get-YumSafePropertyValue -Object $last -Name 'RetainedGainGB' -Default $null
        Verification5sGB=Get-YumSafePropertyValue -Object $last -Name 'Verification5sGB' -Default $null
        Verification15sGB=Get-YumSafePropertyValue -Object $last -Name 'Verification15sGB' -Default $null
    }
}

function Show-YumMemoryReclaim {
    try {
        $path=Join-Path $script:Yum.Root 'UI\Xaml\MemoryReclaim.xaml'
        if(-not (Test-Path -LiteralPath $path)){throw "Missing RAM Reclaim Center XAML: $path"}
        [xml]$xaml=Read-YumXamlText -Path $path
        $reader=New-Object System.Xml.XmlNodeReader $xaml
        $window=[Windows.Markup.XamlReader]::Load($reader)
        $state=@{Window=$window;Items=$window.FindName('Items');Summary=$window.FindName('Summary');Close=$window.FindName('Close');FreeRam=$window.FindName('FreeRam');DeepReclaim=$window.FindName('DeepReclaim');Available=$window.FindName('Available');Cache=$window.FindName('Cache');Commit=$window.FindName('Commit');Potential=$window.FindName('Potential');LastGain=$window.FindName('LastGain');Activity=$window.FindName('Activity');Progress=$window.FindName('Progress');Measurement=$window.FindName('Measurement');Footer=$window.FindName('Footer')}
        foreach($n in $state.Keys){if($n -ne 'Window' -and $null -eq $state[$n]){throw "RAM Reclaim Center control missing: $n"}}
        $window.Tag=$state
        $reclaimState=$state
        # 5.5: show up front whether the memory-area steps (marked *) can run.
        try{
            $adminText=$window.FindName('AdminText')
            if($null -ne $adminText){
                if(Test-YumIsElevated){$adminText.Text=' Administrator: full reclaim';$adminText.Foreground=Get-YumBrush '#86EFAC'}
                else{
                    # 5.28.9 (TODO 170): the fix is a button next to it, not a sentence (same as Free RAM on the Overview, 5.28.8).
                    $adminText.Text='Steps marked * need administrator';$adminText.Foreground=Get-YumBrush '#FDE68A';$adminText.ToolTip='Press Restart as administrator to include the steps marked *.'
                    $adminRestart=$window.FindName('AdminRestart')
                    if($null -ne $adminRestart){ $adminRestart.Visibility='Visible'; $adminRestart.Add_Click({ try{ [void](Restart-YumAsAdministrator) }catch{ Write-YumLogException -Context 'Restart as administrator (RAM Reclaim Center) failed' -Exception $_.Exception } }) }
                }
            }
        }catch{}
        try{
            $work=[System.Windows.SystemParameters]::WorkArea
            $window.Width=[math]::Min([double]$window.Width,[double]$work.Width-30)
            $window.Height=[math]::Min([double]$window.Height,[double]$work.Height-50)
            $window.Left=$work.Left+(($work.Width-$window.Width)/2)
            $window.Top=$work.Top+(($work.Height-$window.Height)/2)
        }catch{}

        $render={param($State)
            # 5.3.0: sample pending 5s/15s/30s verification here (the old background timer never ran),
            # rebuild the table only when the result changed, and use the fast (no WMI) snapshot so a
            # 1-second UI refresh does not block the dispatcher.
            try{[void](Update-YumReclaimVerification)}catch{}
            $view=Get-YumLastReclaimView
            $version=[int]$script:Yum.ReclaimResultVersion
            $rebuild=(-not $State.ContainsKey('RenderedVersion') -or [int]$State['RenderedVersion'] -ne $version -or -not $view.HasResult)
            if($rebuild){$State.Items.Items.Clear();$State['RenderedVersion']=$version}
            if(-not $view.HasResult){
                [void]$State.Items.Items.Add([pscustomobject]@{Type='Status';Process='Nothing yet';PID='—';BeforeMB='—';AfterMB='—';ReducedMB='—';CPU='—';Result='Ready';Reason='Run Free RAM now or Deep reclaim to see each step here.'})
                $current=Get-YumMemoryReclaimSnapshot -Fast
                $State.Available.Text='{0:N2} GB' -f $current.AvailableGB
                $lists=Get-YumMemoryListsGB;$State.Cache.Text=if($null -eq $lists){'--'}else{'{0:N2} GB' -f [double]$lists.StandbyGB}
                $State.Commit.Text=if($null -eq $lists){'--'}else{'{0:N2} GB' -f [double]$lists.FreeGB}
                $State.Potential.Text='—'
                $State.LastGain.Text='—'
                $State.Summary.Text='No reclaim yet - press Free RAM now to see what YUMRAM takes back.'
                $State.Measurement.Text='The Center intentionally does not scan processes just to open this window.'
                $State.Footer.Text='Free RAM now takes a few seconds. It leaves alone the process whose window is in front.'
                return
            }
            if($rebuild){foreach($row in @($view.Rows)){[void]$State.Items.Items.Add($row)}}
            $current=Get-YumMemoryReclaimSnapshot -Fast
            $State.Available.Text='{0:N2} GB' -f $current.AvailableGB
            $lists=Get-YumMemoryListsGB;$State.Cache.Text=if($null -eq $lists){'--'}else{'{0:N2} GB' -f [double]$lists.StandbyGB}
            $State.Commit.Text=if($null -eq $lists){'--'}else{'{0:N2} GB' -f [double]$lists.FreeGB}
            $State.Potential.Text='{0:N0} MB' -f $view.WorkingSetReducedMB
            $State.LastGain.Text='{0:N2} GB' -f $view.GainGB
            $State.Summary.Text=$view.Summary
            $verify=[string]$view.VerificationStatus
            $retained=if($null -ne $view.RetainedGainGB){'+{0:N2} GB' -f [double]$view.RetainedGainGB}elseif($null -ne $view.Verification15sGB){'+{0:N2} GB at 15s (30s pending)' -f [double]$view.Verification15sGB}elseif($null -ne $view.Verification5sGB){'+{0:N2} GB at 5s (30s pending)' -f [double]$view.Verification5sGB}else{'Pending'}
            $State.Measurement.Text=("Last Free RAM:`nMore RAM for programs: +{0:N2} GB`nTaken from idle programs: {1:N0} MB`nStill there after Windows settled: {2}`nChecked: {3}`nSteps that worked: {4}" -f $view.GainGB,$view.WorkingSetReducedMB,$retained,$verify,@($view.Rows|Where-Object{$_.Result -eq 'Completed'}).Count)
            $State.Footer.Text='Showing actual completed results — no preview scan '
        }

        $run={param($State,$Mode)
            # 5.3.1: queue the reclaim on the controller worker; the 1 s refresh below shows progress
            # and the result, so the window never freezes.
            try{
                if(Request-YumMemoryReclaim -Mode $Mode){
                    $State['Waiting']=$true
                    $State.Progress.IsIndeterminate=$true;$State.Activity.Text=('Running {0} reclaim… (settling memory, a few seconds)' -f $Mode)
                }else{$State.Activity.Text='A reclaim is already running.'}
                $State.FreeRam.IsEnabled=$false;$State.DeepReclaim.IsEnabled=$false
            }catch{Write-YumLogException -Context 'RAM reclaim action failed' -Exception $_.Exception;$State.Progress.IsIndeterminate=$false;$State.Activity.Text='Reclaim failed.';$State.Measurement.Text='Press it again to try once more.'}
        }
        $busyRefresh={param($State)
            $busy=Test-YumReclaimBusy
            $State.FreeRam.IsEnabled=-not $busy;$State.DeepReclaim.IsEnabled=-not $busy
            if(-not $busy -and $State.ContainsKey('Waiting') -and [bool]$State['Waiting']){
                $State['Waiting']=$false
                $State.Progress.IsIndeterminate=$false;$State.Progress.Value=100
                $State.Activity.Text='Reclaim complete.'
            }
        }
        $state.FreeRam.Add_Click({param($s,$e)& $run $reclaimState 'Quick'})
        $state.DeepReclaim.Add_Click({param($s,$e)& $run $reclaimState 'Deep'})
        $state.Close.Add_Click({param($s,$e)$window.Close()})
        $window.Owner=$script:Yum.Window
        $refreshTimer=New-Object System.Windows.Threading.DispatcherTimer
        $refreshTimer.Interval=[TimeSpan]::FromSeconds(1)
        $refreshTimer.Add_Tick({try{& $render $reclaimState}catch{};try{& $busyRefresh $reclaimState}catch{}})
        $refreshTimer.Start()
        $window.Add_Closed({try{$refreshTimer.Stop()}catch{}})
        & $render $state
        if(-not (Enter-YumPage -Key 'ReclaimCenter' -Window $window)){[void]$window.ShowDialog()}
    } catch { Write-YumLogException -Context 'RAM Reclaim Center failed' -Exception $_.Exception; [void](Show-YumProblem -Heading 'The RAM Reclaim Center couldn''t open.' -Message 'Nothing was changed.' -ErrorInfo $_ -Context 'RAM Reclaim Center' -ActionText 'Try again' -OnAction { Show-YumMemoryReclaim }) }   # 5.28.9 (TODO 174)
}
