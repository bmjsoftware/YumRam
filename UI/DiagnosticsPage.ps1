#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.4 (GitHub #10): the Diagnostics page (Insight group). It only shows what Core\Diagnostics.ps1 recorded and
# found; slow reads (hardware inventory, history for the graphs) run in a background runspace and the UI thread only
# draws the finished result. The recorder belongs to the app, not to this page: it keeps going on every other page.

$script:YumDiagMetrics=@(
    @{Key='CpuPct';Title='CPU load';Unit='%';Max=100;Source='Windows "Processor Utility" counter (the same as Task Manager)'}
    @{Key='MemPct';Title='Memory in use';Unit='%';Max=100;Source='Windows memory status'}
    @{Key='CommitPct';Title='Committed memory (RAM + page file)';Unit='%';Max=100;Source='Windows memory status - near 100 % programs can no longer get memory'}
    @{Key='GpuPct';Cov='Graphics load and memory';Title='Graphics load (busiest graphics adapter)';Unit='%';Max=100;Source='Windows "GPU Engine" counters, 3D engine'}
    @{Key='VramMB';Cov='Graphics load and memory';Title='Graphics memory in use (main graphics adapter)';Unit='MB';Max=0;Source='Windows "GPU Adapter Memory" counter'}
    @{Key='DiskPct';Cov='Drive activity';Title='Drive activity (busiest drive)';Unit='%';Max=100;Source='Windows "PhysicalDisk" counters'}
    @{Key='DiskMs';Cov='Drive activity';Title='Drive response time (slowest drive)';Unit='ms';Max=0;Source='Windows "PhysicalDisk" counters - long waits can make the whole PC hang'}
    @{Key='CpuTempC';Cov='CPU-area temperature';Title='CPU-area temperature';Unit=([string][char]0x00B0+'C');Max=110;Source='Windows thermal zone (on many desktops this is a motherboard sensor, not the processor itself)'}
    @{Key='GpuTempC';Cov='Graphics temperature';Title='Graphics temperature (NVIDIA)';Unit=([string][char]0x00B0+'C');Max=110;Source='NVIDIA driver (NVML), only while the card is awake'}
)
$script:YumDiagPanels=@('PanelOverview','PanelMonitoring','PanelIncidents','PanelDetail','PanelHardware','PanelTests','PanelExport')

function Show-YumDiagnostics {
    try {
        [xml]$xaml=Read-YumXamlText -Path (Join-Path $script:Yum.Root 'UI\Xaml\Diagnostics.xaml')
        $window=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
        $ui=@{}
        foreach($n in @('RecPill','Export','TabOverview','TabMonitoring','TabIncidents','TabHardware','TabTests','AskCard','AskLater','AskDetail','AskChoices','ManageRec','RecTitle','RecDetail','ManagePanel','RecOn','RetentionBox','DeleteData',
                        'IncCount','LastInc','LastIncWhen','CoverageCount','AllIncidents','RecentList','RecentEmpty','SnapText','CoverageList','Range15','Range60','Range1440','MonInfo','ChartHost','IncList','IncEmpty',
                        'DetailBack','DetailExport','DConfidence','DTitle','DWhen','DSummary','DSymptom','DAsk','DAskChoices','DFacts','DGaps','DPossible','DSteps','DTimeline','DTech',
                        'HwReload','OpenUpdates','HwStatus','HwHost','TestSpeed','TestStability','TestMemDiag','ExportText','ExportCancel','ExportSave','Close','Details')+$script:YumDiagPanels){ $ui[$n]=$window.FindName($n) }
        $state=@{Window=$window;Ui=$ui;Tab='Overview';Range=60;Jobs=0;Busy=$false;JobList=(New-Object System.Collections.ArrayList);Incidents=@();Hardware=$null;Current=$null;ExportFrom='PanelOverview';ExportText='';IncVersion=-1;AskHidden=$false
                 LastStatus=[datetime]::MinValue;Samples=$null;SamplesRange=0;SamplesAt=[datetime]::MinValue;SamplesLoading=$false;HwLoading=$false;Loading=$true;CoverageSig='';Timer=$null}
        $window.Tag=$state; $script:Yum['DiagPage']=$state

        $ui.TabOverview.Add_Click({ Set-YumDiagTab 'Overview' }); $ui.TabMonitoring.Add_Click({ Set-YumDiagTab 'Monitoring' }); $ui.TabIncidents.Add_Click({ Set-YumDiagTab 'Incidents' })
        $ui.TabHardware.Add_Click({ Set-YumDiagTab 'Hardware' }); $ui.TabTests.Add_Click({ Set-YumDiagTab 'Tests' }); $ui.AllIncidents.Add_Click({ Set-YumDiagTab 'Incidents' })
        $ui.Range15.Add_Click({ Set-YumDiagRange 15 }); $ui.Range60.Add_Click({ Set-YumDiagRange 60 }); $ui.Range1440.Add_Click({ Set-YumDiagRange 1440 })
        $ui.ManageRec.Add_Click({ $p=$script:Yum['DiagPage'].Ui.ManagePanel; $p.Visibility=$(if($p.Visibility -eq 'Visible'){'Collapsed'}else{'Visible'}) })
        $ui.RecOn.Add_Click({ try{ $st=$script:Yum['DiagPage']; Set-YumDiagRecording -On ([bool]$st.Ui.RecOn.IsChecked); $st.Ui.Details.Text=$(if([bool]$st.Ui.RecOn.IsChecked){'Recording is on.'}else{'Recording is paused. Incidents are still examined at the next start, but without the readings before them.'}); Update-YumDiagStatusView }catch{ Write-YumLogException -Context 'Diagnostics recording switch' -Exception $_.Exception } })
        $ui.RetentionBox.Add_SelectionChanged({ try{ $st=$script:Yum['DiagPage']; if($null -eq $st -or [bool]$st.Loading){ return }; $it=$st.Ui.RetentionBox.SelectedItem; if($null -eq $it){ return }
            Set-YumDiagRecording -On ([bool](Get-YumDiagSettings).Enabled) -RetentionDays ([int]$it.Tag); $st.Ui.Details.Text=('Readings are now kept for {0}.' -f $it.Content) }catch{} })
        $ui.DeleteData.Add_Click({ try{
            $ans=[System.Windows.MessageBox]::Show("Delete every recorded reading and incident report?`n`nThis cannot be undone. Recording carries on from now (if it is on).",'YUMRAM - Diagnostics','YesNo','Warning')
            if($ans -ne 'Yes'){ return }
            Clear-YumDiagData; $st=$script:Yum['DiagPage']; $st.IncVersion=-1; $st.Samples=$null; $st.SamplesAt=[datetime]::MinValue; $st.Ui.Details.Text='Recorded readings and incidents were deleted.'; Update-YumDiagIncidentsView; Update-YumDiagStatusView
        }catch{ Write-YumLogException -Context 'Diagnostics: delete recorded data' -Exception $_.Exception; $script:Yum['DiagPage'].Ui.Details.Text=(ConvertTo-YumPlainError $_) } })
        $ui.AskLater.Add_Click({ $st=$script:Yum['DiagPage']; $st.AskHidden=$true; $st.Ui.AskCard.Visibility='Collapsed'; $st.Ui.Details.Text='You can still answer from the incident (Incidents tab).' })
        $open={ param($s,$e) try{ $it=$s.SelectedItem; if($null -eq $it){ return }; $id=[string]$it.Id; $s.SelectedIndex=-1; Show-YumDiagIncident -Id $id }catch{ Write-YumLogException -Context 'Diagnostics open incident' -Exception $_.Exception } }
        $ui.RecentList.Add_SelectionChanged($open); $ui.IncList.Add_SelectionChanged($open)
        $ui.DetailBack.Add_Click({ Set-YumDiagTab 'Incidents' })
        $ui.Export.Add_Click({ try{ Show-YumDiagExport -Incidents @(Get-YumDiagIncidents | Sort-Object { [datetime]$_.FromUtc } -Descending) }catch{ Write-YumLogException -Context 'Diagnostics: export' -Exception $_.Exception; $script:Yum['DiagPage'].Ui.Details.Text=(ConvertTo-YumPlainError $_) } })
        $ui.DetailExport.Add_Click({ try{ $c=$script:Yum['DiagPage'].Current; if($null -ne $c){ Show-YumDiagExport -Incidents @($c) } }catch{ Write-YumLogException -Context 'Diagnostics: export one incident' -Exception $_.Exception; $script:Yum['DiagPage'].Ui.Details.Text=(ConvertTo-YumPlainError $_) } })
        $ui.ExportCancel.Add_Click({ $st=$script:Yum['DiagPage']; Show-YumDiagPanel $st.ExportFrom })
        $ui.ExportSave.Add_Click({ try{ Save-YumDiagExport }catch{ Write-YumLogException -Context 'Diagnostics: save the report' -Exception $_.Exception; $script:Yum['DiagPage'].Ui.Details.Text=('The report couldn''t be saved. {0}' -f (ConvertTo-YumPlainError $_)) } })
        $ui.HwReload.Add_Click({ Start-YumDiagHardwareJob })
        $ui.OpenUpdates.Add_Click({ try{ Open-YumPage -Key 'Updates' }catch{} })
        $ui.TestSpeed.Add_Click({ Invoke-YumDiagHealthTest -Which 'speed' }); $ui.TestStability.Add_Click({ Invoke-YumDiagHealthTest -Which 'stability' })
        $ui.TestMemDiag.Add_Click({ try{
            $ans=[System.Windows.MessageBox]::Show("Open Windows Memory Diagnostic?`n`nWindows asks whether to restart now or at the next start. The test then runs before Windows starts (15-30 minutes or more) and shows its result after you sign in. Save your work first.",'YUMRAM - Diagnostics','OKCancel','Information')
            if($ans -eq 'OK'){ Start-Process -FilePath (Join-Path $env:WINDIR 'System32\mdsched.exe'); $script:Yum['DiagPage'].Ui.Details.Text='Windows Memory Diagnostic was opened.' }
        }catch{ $script:Yum['DiagPage'].Ui.Details.Text='Windows Memory Diagnostic couldn''t open. Nothing was changed.'; [void](Show-YumOpenProblem -What 'Windows Memory Diagnostic' -ErrorInfo $_ -Context 'Diagnostics: start Windows Memory Diagnostic' -OnRetry { Start-Process -FilePath (Join-Path $env:WINDIR 'System32\mdsched.exe') }) } })
        $ui.Close.Add_Click({ $script:Yum['DiagPage'].Window.Close() })

        $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromSeconds(1)
        $t.Add_Tick({ try{ Update-YumDiagPageTick }catch{ try{ Write-YumLogException -Context 'Diagnostics page tick' -Exception $_.Exception }catch{} } })
        $state.Timer=$t; $t.Start()
        $window.Add_Closed({ try{ $st=$script:Yum['DiagPage']; if($null -ne $st){ $st.Timer.Stop(); foreach($j in @($st.JobList)){ try{ $j.Ps.Stop(); $j.Ps.Dispose() }catch{} }; $script:Yum['DiagPage']=$null } }catch{} })

        Update-YumDiagStatusView; Update-YumDiagIncidentsView; $state.IncVersion=[int]$script:Yum['DiagIncidentsVersion']
        Set-YumDiagTab 'Overview'; Start-YumDiagHardwareJob
        $state.Loading=$false
        if(-not (Enter-YumPage -Key 'Diagnostics' -Window $window -Persistent)){
            $window.Owner=$script:Yum.Window
            [void]$window.ShowDialog()
        }
    } catch { [void](Show-YumOpenProblem -What 'Diagnostics' -ErrorInfo $_ -Context 'Diagnostics page failed' -OnRetry { Show-YumDiagnostics }) }   # 5.28.9 (TODO 174)
}

#---------------------------------------------------------------- navigation inside the page
function Show-YumDiagPanel {
    param([string]$Name)
    $st=$script:Yum['DiagPage']; if($null -eq $st){ return }
    foreach($p in $script:YumDiagPanels){ $c=$st.Ui[$p]; if($null -ne $c){ $c.Visibility=$(if($p -eq $Name){'Visible'}else{'Collapsed'}) } }
}
function Set-YumDiagButtonOn {
    param($Button,[bool]$On)
    if($null -eq $Button){ return }
    $Button.FontWeight=$(if($On){[System.Windows.FontWeights]::Bold}else{[System.Windows.FontWeights]::Normal})
    try{ $Button.Foreground=$Button.TryFindResource($(if($On){'Brand'}else{'Text'})) }catch{}
}
function Set-YumDiagTab {
    param([ValidateSet('Overview','Monitoring','Incidents','Hardware','Tests')][string]$Tab)
    $st=$script:Yum['DiagPage']; if($null -eq $st){ return }
    $st.Tab=$Tab
    foreach($k in 'Overview','Monitoring','Incidents','Hardware','Tests'){ Set-YumDiagButtonOn -Button $st.Ui['Tab'+$k] -On ($k -eq $Tab) }
    Show-YumDiagPanel ('Panel'+$Tab)
    if($Tab -eq 'Monitoring'){ Set-YumDiagRange $st.Range }
}
function Set-YumDiagRange {
    param([int]$Minutes)
    $st=$script:Yum['DiagPage']; if($null -eq $st){ return }
    $st.Range=$Minutes
    foreach($m in 15,60,1440){ Set-YumDiagButtonOn -Button $st.Ui['Range'+$m] -On ($m -eq $Minutes) }
    if($st.SamplesRange -ne $Minutes -or ((Get-Date)-[datetime]$st.SamplesAt).TotalSeconds -ge 30){ Start-YumDiagSamplesJob } else { Update-YumDiagCharts }
}

#---------------------------------------------------------------- background reads
function Start-YumDiagPageJob {
    param([string]$Name,[string]$Body,[object[]]$Arguments=@())
    $st=$script:Yum['DiagPage']; if($null -eq $st){ return }
    $ps=[powershell]::Create()
    [void]$ps.AddScript({ param([string]$Root,$Y,[string]$Body,[object[]]$A)
        foreach($m in 'Core\TypeCache.ps1','Core\Logging.ps1','Core\LiveReadings.ps1','Core\Diagnostics.ps1'){ . (Join-Path $Root $m) }
        $script:Yum=$Y
        & ([scriptblock]::Create($Body)) @A
    }).AddArgument([string]$script:Yum.Root).AddArgument($script:Yum).AddArgument($Body).AddArgument($Arguments)
    $h=$ps.BeginInvoke()
    [void]$st.JobList.Add(@{Name=$Name;Ps=$ps;Handle=$h;Started=(Get-Date)})
    $st.Jobs=$st.JobList.Count; $st.Busy=$true
}
function Complete-YumDiagPageJobs {
    $st=$script:Yum['DiagPage']; if($null -eq $st){ return }
    foreach($j in @($st.JobList)){
        if(-not $j.Handle.IsCompleted){ continue }
        $res=$null; $err=''
        try{ $out=$j.Ps.EndInvoke($j.Handle); if($out.Count){ $res=$out[$out.Count-1] }; if($j.Ps.Streams.Error.Count){ $err=[string]$j.Ps.Streams.Error[0] } }catch{ $err=$_.Exception.Message }
        try{ $j.Ps.Dispose() }catch{}
        $st.JobList.Remove($j)
        switch($j.Name){
            'Hardware'{ $st.HwLoading=$false; if($null -ne $res){ $st.Hardware=$res; Update-YumDiagHardwareView }else{ $st.Ui.HwStatus.Text=('The hardware list could not be read: {0}' -f $err) } }
            'Samples' { $st.SamplesLoading=$false; if($null -ne $res){ $st.Samples=$res; $st.SamplesRange=[int]$res.Minutes; $st.SamplesAt=Get-Date; Update-YumDiagCharts }else{ $st.Ui.MonInfo.Text=('The recorded readings could not be read: {0}' -f $err) } }
        }
    }
    $st.Jobs=$st.JobList.Count; $st.Busy=($st.Jobs -gt 0)
}
function Start-YumDiagHardwareJob {
    $st=$script:Yum['DiagPage']; if($null -eq $st -or [bool]$st.HwLoading){ return }
    $st.HwLoading=$true; $st.Ui.HwStatus.Text='Reading the hardware, drivers and recent changes…'
    Start-YumDiagPageJob -Name 'Hardware' -Body 'Get-YumDiagHardware'
}
function Start-YumDiagSamplesJob {
    $st=$script:Yum['DiagPage']; if($null -eq $st -or [bool]$st.SamplesLoading){ return }
    $st.SamplesLoading=$true; $st.Ui.MonInfo.Text='Reading the recorded history…'
    Start-YumDiagPageJob -Name 'Samples' -Arguments @([int]$st.Range) -Body ({
        param([int]$Minutes)
        $to=[datetime]::UtcNow; $from=$to.AddMinutes(-$Minutes)
        $rows=@(Get-YumDiagSamples -FromUtc $from -ToUtc $to)
        $step=10
        if($rows.Count -gt 360){
            # Bucket to about 360 points; each bucket keeps its highest value (a spike must not disappear).
            $span=[math]::Max(10.0,($to-$from).TotalSeconds/360.0); $step=[int][math]::Round($span)
            $keys=@($script:YumDiagColumns | Where-Object { $_ -ne 'Time' })
            $b=[ordered]@{}
            foreach($r in $rows){ $i=[int][math]::Floor(($r.Time-$from).TotalSeconds/$span)
                if(-not $b.Contains($i)){ $o=[ordered]@{Time=$r.Time}; foreach($k in $keys){ $o[$k]=$r.$k }; $b[$i]=$o; continue }
                $o=$b[$i]; foreach($k in $keys){ $v=$r.$k; if($null -ne $v -and ($null -eq $o[$k] -or [double]$v -gt [double]$o[$k])){ $o[$k]=$v } } }
            $rows=@($b.Values | ForEach-Object { [pscustomobject]$_ })
        }
        return @{Minutes=$Minutes;FromUtc=$from;ToUtc=$to;Rows=$rows;Step=$step}
    }.ToString())
}

#---------------------------------------------------------------- the timer
function Update-YumDiagPageTick {
    $st=$script:Yum['DiagPage']; if($null -eq $st){ return }
    if($st.JobList.Count){ Complete-YumDiagPageJobs }
    $shell=$false; try{ $shell=Test-YumShellAvailable }catch{}
    $visible=(-not $shell) -or ([string]$script:Yum.CurrentPage -eq 'Diagnostics')
    if(-not $visible){ return }
    $req=[string]$script:Yum['DiagOpenIncident']; if($req){ $script:Yum['DiagOpenIncident']=''; Show-YumDiagIncident -Id $req }
    if(((Get-Date)-[datetime]$st.LastStatus).TotalSeconds -ge 2){ Update-YumDiagStatusView }
    $v=[int]$script:Yum['DiagIncidentsVersion']; if($v -ne [int]$st.IncVersion){ $st.IncVersion=$v; Update-YumDiagIncidentsView }
    if($st.Tab -eq 'Monitoring' -and ((Get-Date)-[datetime]$st.SamplesAt).TotalSeconds -ge 30){ Start-YumDiagSamplesJob }
}

#---------------------------------------------------------------- overview
function Update-YumDiagStatusView {
    $st=$script:Yum['DiagPage']; if($null -eq $st){ return }
    $ui=$st.Ui; $st.LastStatus=Get-Date
    $s=Get-YumDiagStatus; $cfg=Get-YumDiagSettings
    $brush=switch -Wildcard ([string]$s.State){ 'Recording*'{'Success'} 'Paused'{'Warning'} 'Needs attention'{'Danger'} default{'TextMuted'} }
    $ui.RecTitle.Text=[string]$s.State; try{ $ui.RecTitle.Foreground=$ui.RecTitle.TryFindResource($brush) }catch{}
    $ui.RecPill.Text=$(switch -Wildcard ([string]$s.State){ 'Recording*'{([string][char]0x25CF)+' Recording locally'} 'Paused'{'Recording paused'} 'Needs attention'{'Recording needs attention'} default{'Recording not running'} })
    $parts=@()
    if($null -ne $s.LastWrite){ $parts+=('Last saved {0:T}' -f $s.LastWrite) } elseif($s.State -like 'Recording*' -or $s.State -eq 'Starting'){ $parts+='The first readings are saved within 30 seconds' }
    if($null -ne $s.Started){ $parts+=('this session started {0:g}' -f $s.Started) }
    $parts+=('{0:N1} MB used of {1} MB, kept {2} day(s)' -f [double]$s.StorageMB,$cfg.MaxMB,$cfg.RetentionDays)
    if([double]$s.TickMs -gt 0){ $parts+=('each reading takes {0:N0} ms' -f [double]$s.TickMs) }
    $txt=($parts -join ' · ')
    if($s.State -eq 'Not running'){ $txt='The recorder starts with YUMRAM. '+$txt }
    if($s.Error){ $txt+=("`nProblem: {0}" -f $s.Error) }
    $ui.RecDetail.Text=$txt
    $st.Loading=$true
    try{
        $ui.RecOn.IsChecked=[bool]$cfg.Enabled
        foreach($it in $ui.RetentionBox.Items){ if([int]$it.Tag -eq [int]$cfg.RetentionDays){ $ui.RetentionBox.SelectedItem=$it } }
    }finally{ $st.Loading=$false }
    # Evidence coverage: which sources this PC offers right now (text, not only colour).
    $cov=Get-YumDiagCoverage -Latest $s.Latest
    $sig=(($cov.Keys | ForEach-Object { '{0}={1}' -f $_,[bool]$cov[$_].Available }) -join '|')
    if($sig -ne [string]$st.CoverageSig){
        $st.CoverageSig=$sig; $ui.CoverageList.Children.Clear(); $n=0
        foreach($k in $cov.Keys){
            $ok=[bool]$cov[$k].Available; if($ok){ $n++ }
            $tb=New-Object System.Windows.Controls.TextBlock; $tb.TextWrapping='Wrap'; $tb.FontSize=13; $tb.Margin='0,2,0,2'
            $tb.Text=$(if($ok){ ([string][char]0x2713)+'  '+$k }else{ ([string][char]0x2013)+'  '+$k+' - not available: '+[string]$cov[$k].Reason })
            try{ $tb.Foreground=$tb.TryFindResource($(if($ok){'Text'}else{'TextMuted'})) }catch{}
            [void]$ui.CoverageList.Children.Add($tb)
        }
        $ui.CoverageCount.Text=('{0} of {1}' -f $n,$cov.Count)
    }
}
function ConvertTo-YumDiagRow {
    param($Incident)
    $from=([datetime]$Incident.FromUtc).ToLocalTime()
    $state=[string]$Incident.Confidence
    if([bool]$Incident.NeedsSymptom){ $state+=' · tell YUMRAM what happened' } elseif([string]$Incident.UserSymptom){ $state+=' · you answered' }
    $line=[string]$Incident.Summary; if($line.Length -gt 160){ $line=$line.Substring(0,157)+'…' }
    return [pscustomobject]@{Id=[string]$Incident.Id;Title=[string]$Incident.Title;Line=$line;When=$from.ToString('g');State=$state}
}
function Update-YumDiagIncidentsView {
    $st=$script:Yum['DiagPage']; if($null -eq $st){ return }
    $ui=$st.Ui
    $all=@(Get-YumDiagIncidents | Sort-Object { [datetime]$_.FromUtc } -Descending)
    $st.Incidents=$all
    $rows=@($all | ForEach-Object { ConvertTo-YumDiagRow $_ })
    $ui.RecentList.ItemsSource=@($rows | Select-Object -First 6); $ui.IncList.ItemsSource=$rows
    $ui.RecentEmpty.Visibility=$(if($rows.Count){'Collapsed'}else{'Visible'}); $ui.RecentList.Visibility=$(if($rows.Count){'Visible'}else{'Collapsed'})
    $ui.IncEmpty.Visibility=$(if($rows.Count){'Collapsed'}else{'Visible'})
    $cut=[datetime]::UtcNow.AddDays(-30)
    $ui.IncCount.Text=[string]@($all | Where-Object { ([datetime]$_.FromUtc).ToUniversalTime() -ge $cut }).Count
    if($all.Count){ $ui.LastInc.Text=[string]$all[0].Title; $ui.LastIncWhen.Text=([datetime]$all[0].FromUtc).ToLocalTime().ToString('g') }else{ $ui.LastInc.Text='None recorded'; $ui.LastIncWhen.Text='' }
    $ui.Export.IsEnabled=($all.Count -gt 0)
    # The question after an unclear end: small, on the page, never a pop-up.
    $need=@($all | Where-Object { [bool]$_.NeedsSymptom } | Select-Object -First 1)
    if($need.Count -and -not [bool]$st.AskHidden){
        $ui.AskDetail.Text=('{0} - {1}. Your answer is kept apart from what Windows recorded.' -f ([datetime]$need[0].FromUtc).ToLocalTime().ToString('g'),[string]$need[0].Title)
        Set-YumDiagChoiceButtons -Panel $ui.AskChoices -Id ([string]$need[0].Id)
        $ui.AskCard.Visibility='Visible'
    } else { $ui.AskCard.Visibility='Collapsed' }
    if($null -ne $st.Current){ $cur=@($all | Where-Object { $_.Id -eq $st.Current.Id }); if($cur.Count -and $ui.PanelDetail.Visibility -eq 'Visible'){ Show-YumDiagIncident -Id ([string]$cur[0].Id) } }
}
function Set-YumDiagChoiceButtons {
    param($Panel,[string]$Id,[string]$Current='')
    $Panel.Children.Clear()
    foreach($k in $script:YumDiagSymptoms.Keys){
        $b=New-Object System.Windows.Controls.Button; $b.Content=[string]$script:YumDiagSymptoms[$k]; $b.Margin='0,0,8,8'; $b.Padding='12,4'
        if($k -eq $Current){ try{ $b.Style=$Panel.TryFindResource('PrimaryButton') }catch{} }   # the others keep the normal (outlined) button look: clearly clickable
        $b.Tag=@{Id=$Id;Key=$k}
        $b.Add_Click({ param($s,$e) try{
            $t=$s.Tag; Set-YumDiagSymptom -Id ([string]$t.Id) -Symptom ([string]$t.Key)
            $st=$script:Yum['DiagPage']; $st.Ui.Details.Text=('Thanks - saved as "{0}". It is kept as your report, next to what Windows recorded.' -f $script:YumDiagSymptoms[[string]$t.Key])
            $script:Yum['DiagAsk']=''
            Update-YumDiagIncidentsView
            if($st.Ui.PanelDetail.Visibility -eq 'Visible'){ Show-YumDiagIncident -Id ([string]$t.Id) }
        }catch{ Write-YumLogException -Context 'Diagnostics answer' -Exception $_.Exception } })
        [void]$Panel.Children.Add($b)
    }
}

#---------------------------------------------------------------- incident detail
function New-YumDiagText {
    param([string]$Text,[switch]$Caption,[switch]$Bold,[string]$Margin='0,2,0,2')
    $tb=New-Object System.Windows.Controls.TextBlock; $tb.Text=$Text; $tb.TextWrapping='Wrap'; $tb.Margin=$Margin
    if($Caption){ try{ $tb.Style=$script:Yum['DiagPage'].Ui.DFacts.TryFindResource('Caption') }catch{} }
    if($Bold){ $tb.FontWeight=[System.Windows.FontWeights]::SemiBold }
    return $tb
}
function Show-YumDiagIncident {
    param([string]$Id)
    $st=$script:Yum['DiagPage']; if($null -eq $st){ return }
    $ui=$st.Ui
    $inc=@(Get-YumDiagIncidents | Where-Object { $_.Id -eq $Id }); if(-not $inc.Count){ $ui.Details.Text='That incident is no longer stored.'; return }
    $i=$inc[0]; $st.Current=$i
    foreach($k in 'Overview','Monitoring','Incidents','Hardware','Tests'){ Set-YumDiagButtonOn -Button $ui['Tab'+$k] -On ($k -eq 'Incidents') }
    $st.Tab='Incidents'
    $from=([datetime]$i.FromUtc).ToLocalTime(); $to=([datetime]$i.ToUtc).ToLocalTime()
    $ui.DTitle.Text=[string]$i.Title
    $ui.DWhen.Text=$(if(($to-$from).TotalMinutes -lt 1){ $from.ToString('g') }else{ '{0:g} - {1:g}' -f $from,$to })
    $ui.DConfidence.Text=('Evidence: {0}' -f [string]$i.Confidence)
    $ui.DSummary.Text=[string]$i.Summary
    $sym=[string]$i.UserSymptom
    $ui.DSymptom.Text=$(if($sym){ 'You reported: '+[string]$script:YumDiagSymptoms[$sym] }else{ '' })
    $ui.DSymptom.Visibility=$(if($sym){'Visible'}else{'Collapsed'})
    if([bool]$i.NeedsSymptom -or $sym){ Set-YumDiagChoiceButtons -Panel $ui.DAskChoices -Id ([string]$i.Id) -Current $sym; $ui.DAsk.Visibility='Visible' } else { $ui.DAsk.Visibility='Collapsed' }
    $ui.DFacts.Children.Clear()
    foreach($f in @($i.Facts | Sort-Object { [datetime]$_.Time })){ [void]$ui.DFacts.Children.Add((New-YumDiagText -Text ('{0:g}  {1}' -f ([datetime]$f.Time).ToLocalTime(),[string]$f.Text) -Margin '0,4,0,0')); [void]$ui.DFacts.Children.Add((New-YumDiagText -Text ('Source: '+[string]$f.Source) -Caption -Margin '0,0,0,2')) }
    $ui.DGaps.Children.Clear()
    $gaps=@($i.Gaps); if(-not $gaps.Count){ $gaps=@('Nothing missing that YUMRAM knows of.') }
    foreach($g in $gaps){ [void]$ui.DGaps.Children.Add((New-YumDiagText -Text (([string][char]0x2022)+' '+[string]$g))) }
    $ui.DPossible.Children.Clear()
    if(@($i.Possible).Count){
        foreach($p in @($i.Possible)){
            [void]$ui.DPossible.Children.Add((New-YumDiagText -Text ('{0}  ({1})' -f [string]$p.Text,[string]$p.Confidence) -Bold -Margin '0,6,0,0'))
            [void]$ui.DPossible.Children.Add((New-YumDiagText -Text ('Points to it: '+[string]$p.For) -Caption))
            if([string]$p.Against){ [void]$ui.DPossible.Children.Add((New-YumDiagText -Text ('But: '+[string]$p.Against) -Caption)) }
        }
    } else { [void]$ui.DPossible.Children.Add((New-YumDiagText -Text $(if([string]$i.Kind -eq 'BlueScreen'){'See the stop code above: what usually causes it is in "What to try".'}else{'The evidence does not point to a cause yet.'}) -Caption)) }
    $ui.DSteps.Children.Clear(); $n=1
    foreach($s in @($i.NextSteps)){
        [void]$ui.DSteps.Children.Add((New-YumDiagText -Text ('{0}. {1}' -f $n,[string]$s.Text) -Bold -Margin '0,6,0,0'))
        [void]$ui.DSteps.Children.Add((New-YumDiagText -Text ('Why: '+[string]$s.Why) -Caption))
        if([string]$s.Page){
            $b=New-Object System.Windows.Controls.Button; try{ $b.Style=$ui.DSteps.TryFindResource('GhostButton') }catch{}
            $b.Content=('Open {0} ›' -f (Get-YumPageTitle -Key ([string]$s.Page))); $b.Tag=[string]$s.Page; $b.HorizontalAlignment='Left'; $b.Margin='0,4,0,0'; $b.Padding='10,3'
            $b.Add_Click({ param($x,$e) try{ Open-YumPage -Key ([string]$x.Tag) }catch{} })
            [void]$ui.DSteps.Children.Add($b)
        }
        $n++
    }
    $ui.DTimeline.Children.Clear()
    $tl=@($i.Timeline)
    if($tl.Count){ foreach($t in $tl){ [void]$ui.DTimeline.Children.Add((New-YumDiagText -Text ('{0:T}  {1}' -f ([datetime]$t.Time).ToLocalTime(),[string]$t.Text) -Margin '0,3,0,0')); [void]$ui.DTimeline.Children.Add((New-YumDiagText -Text ([string]$t.Source) -Caption -Margin '0,0,0,0')) } }
    else { [void]$ui.DTimeline.Children.Add((New-YumDiagText -Text 'Windows recorded nothing else in this time.' -Caption)) }
    $tech=@($i.Technical); $ui.DTech.Text=$(if($tech.Count){ ($tech -join "`r`n") }else{ 'No raw Windows records for this incident.' })
    Show-YumDiagPanel 'PanelDetail'
    try{ $ui.PanelDetail.ScrollToTop() }catch{}
}

#---------------------------------------------------------------- monitoring graphs
function New-YumDiagChart {
    param($Metric,$Data,$Latest,$Coverage)
    $st=$script:Yum['DiagPage']; $host_=$st.Ui.ChartHost
    $card=New-Object System.Windows.Controls.Border; try{ $card.Style=$host_.TryFindResource('Card') }catch{}; $card.Padding='20,14'; $card.Margin='0,0,0,12'
    $sp=New-Object System.Windows.Controls.StackPanel; $card.Child=$sp
    $key=[string]$Metric.Key; $unit=[string]$Metric.Unit
    $rows=@($Data.Rows | Where-Object { $null -ne $_.$key })
    $now=$null; if($null -ne $Latest){ $now=$Latest.$key }
    $fmt={ param($v) if($null -eq $v){ return 'not available' }; if($unit -eq 'MB' -and [double]$v -ge 1024){ return ('{0:N1} GB' -f ([double]$v/1024)) }; return ('{0:N0} {1}' -f [double]$v,$unit) }
    # 5.28.4: the value now, big and in the graph's colour next to the name (as HWiNFO, HWMonitor and Task Manager show it).
    $series=$null; try{ $series=$host_.TryFindResource($(switch($key){ 'CpuPct'{'SeriesCpu'} 'GpuPct'{'SeriesGpu'} 'VramMB'{'SeriesGpu'} 'MemPct'{'SeriesMemory'} 'CommitPct'{'SeriesMemory'} default{'Brand'} })) }catch{}
    $hd=New-Object System.Windows.Controls.DockPanel
    $nowSp=New-Object System.Windows.Controls.StackPanel; $nowSp.Margin='16,0,0,0'; [System.Windows.Controls.DockPanel]::SetDock($nowSp,'Right')
    $big=New-Object System.Windows.Controls.TextBlock; $big.Text=$(if($null -eq $now){ '--' }else{ & $fmt $now }); $big.FontSize=22; $big.FontWeight=[System.Windows.FontWeights]::SemiBold; $big.HorizontalAlignment='Right'; if($null -ne $now -and $null -ne $series){ $big.Foreground=$series }
    [void]$nowSp.Children.Add($big)
    $hi=$(if($rows.Count){ 'highest {0}' -f (& $fmt (($rows | Measure-Object $key -Maximum).Maximum)) }else{ 'no readings yet' }); $hiTb=New-YumDiagText -Text $hi -Caption -Margin '0'; $hiTb.HorizontalAlignment='Right'; [void]$nowSp.Children.Add($hiTb)
    [void]$hd.Children.Add($nowSp)
    $ttl=New-YumDiagText -Text ([string]$Metric.Title) -Bold -Margin '0'; $ttl.FontSize=15; $ttl.VerticalAlignment='Center'; [void]$hd.Children.Add($ttl)
    [void]$sp.Children.Add($hd)
    $last=$(if($rows.Count){ ([datetime]$rows[-1].Time).ToLocalTime().ToString('T') }else{ 'none' })
    [void]$sp.Children.Add((New-YumDiagText -Text ('Source: {0} · unit {1} · every {2} s{3} · last reading {4}' -f $Metric.Source,$unit,[int]$Data.Step,$(if([int]$Data.Step -gt 10){' (highest value per point)'}else{''}),$last) -Caption -Margin '0,2,0,6'))
    if(-not $rows.Count){
        $why='No readings in this time window.'
        if($Metric.ContainsKey('Cov') -and $Coverage.Contains([string]$Metric.Cov) -and -not [bool]$Coverage[[string]$Metric.Cov].Available){ $why=('Not available on this PC: {0}' -f [string]$Coverage[[string]$Metric.Cov].Reason) }
        [void]$sp.Children.Add((New-YumDiagText -Text $why -Caption))
        return $card
    }
    $max=[double]$Metric.Max; if($max -le 0){ $max=[math]::Max(1.0,1.15*[double](($rows | Measure-Object $key -Maximum).Maximum)) }
    $from=[datetime]$Data.FromUtc; $span=[math]::Max(1.0,([datetime]$Data.ToUtc-$from).TotalSeconds); $gap=[math]::Max(35.0,3.0*[double]$Data.Step)
    $canvas=New-Object System.Windows.Controls.Canvas; $canvas.Width=1000; $canvas.Height=100
    $brush=$null; try{ $brush=$host_.TryFindResource($(switch($key){ 'CpuPct'{'SeriesCpu'} 'GpuPct'{'SeriesGpu'} 'VramMB'{'SeriesGpu'} 'MemPct'{'SeriesMemory'} 'CommitPct'{'SeriesMemory'} default{'Accent'} })) }catch{}
    $lineBrush=$null; try{ $lineBrush=$host_.TryFindResource('Line') }catch{}
    foreach($y in 0,50,100){ $gl=New-Object System.Windows.Shapes.Line; $gl.X1=0; $gl.X2=1000; $gl.Y1=$y; $gl.Y2=$y; $gl.Stroke=$lineBrush; $gl.StrokeThickness=1; [void]$canvas.Children.Add($gl) }
    $pl=$null; $prev=$null
    foreach($r in $rows){
        $t=[datetime]$r.Time
        if($null -eq $pl -or ($null -ne $prev -and ($t-$prev).TotalSeconds -gt $gap)){
            $pl=New-Object System.Windows.Shapes.Polyline; $pl.Stroke=$brush; $pl.StrokeThickness=2; $pl.StrokeLineJoin='Round'; [void]$canvas.Children.Add($pl)
        }
        $x=1000.0*($t-$from).TotalSeconds/$span; $y=100.0-100.0*[math]::Min(1.0,[double]$r.$key/$max)
        [void]$pl.Points.Add((New-Object System.Windows.Point($x,$y)))
        if($pl.Points.Count -eq 1){ [void]$pl.Points.Add((New-Object System.Windows.Point(($x+1.5),$y))) }   # a lone reading still shows
        $prev=$t
    }
    $vb=New-Object System.Windows.Controls.Viewbox; $vb.Stretch='Fill'; $vb.Height=80; $vb.Child=$canvas
    [void]$sp.Children.Add($vb)
    $scale=New-Object System.Windows.Controls.DockPanel
    $l=New-YumDiagText -Text ($from.ToLocalTime().ToString('t')) -Caption -Margin '0'; $r_=New-YumDiagText -Text ('now · top of the graph = {0}' -f (& $fmt $max)) -Caption -Margin '0'
    [System.Windows.Controls.DockPanel]::SetDock($r_,'Right'); [void]$scale.Children.Add($r_); [void]$scale.Children.Add($l)
    [void]$sp.Children.Add($scale)
    return $card
}
function Update-YumDiagCharts {
    $st=$script:Yum['DiagPage']; if($null -eq $st -or $null -eq $st.Samples){ return }
    $ui=$st.Ui; $d=$st.Samples
    $s=Get-YumDiagStatus; $cov=Get-YumDiagCoverage -Latest $s.Latest
    $ui.ChartHost.Children.Clear()
    foreach($m in $script:YumDiagMetrics){ try{ [void]$ui.ChartHost.Children.Add((New-YumDiagChart -Metric $m -Data $d -Latest $s.Latest -Coverage $cov)) }catch{ try{ Write-YumLogException -Context ('Diagnostics chart '+$m.Key) -Exception $_.Exception }catch{} } }
    $n=@($d.Rows).Count
    $ui.MonInfo.Text=$(if($n){ ('{0} reading(s) in the last {1}. Gaps in a line are times YUMRAM was not running or recording was off - nothing is drawn where nothing was measured.' -f $n,$(switch([int]$d.Minutes){15{'15 minutes'}60{'hour'}1440{'24 hours'}default{'{0} minutes' -f $d.Minutes}})) }
                       else{ 'No readings in this time window yet. Readings are saved every 30 seconds while recording is on.' })
}

#---------------------------------------------------------------- hardware
function Update-YumDiagHardwareView {
    $st=$script:Yum['DiagPage']; if($null -eq $st -or $null -eq $st.Hardware){ return }
    $ui=$st.Ui; $hw=$st.Hardware
    $ui.HwHost.Children.Clear()
    foreach($k in @($hw.Keys)){
        $ex=New-Object System.Windows.Controls.Expander; $ex.Header=[string]$k; $ex.IsExpanded=$true; $ex.Margin='0,0,0,10'
        $sp=New-Object System.Windows.Controls.StackPanel; $sp.Margin='22,4,0,0'
        foreach($l in @($hw[$k])){ [void]$sp.Children.Add((New-YumDiagText -Text ([string]$l) -Margin '0,2,0,2')) }
        $ex.Content=$sp; [void]$ui.HwHost.Children.Add($ex)
    }
    $ui.HwStatus.Text=('Read {0:T}. Driver and BIOS versions are shown as they are; an older one is not a fault by itself - Updates shows what your PC maker and Windows Update offer for this exact model.' -f (Get-Date))
    $snap=@()
    foreach($k in 'Processor','Graphics','Memory','Motherboard and BIOS','Windows'){ if($hw.Contains($k)){ $snap+=@(@($hw[$k]) | Select-Object -First $(if($k -eq 'Graphics'){2}else{1})) } }
    $ui.SnapText.Text=($snap -join "`n")
}

#---------------------------------------------------------------- tests (existing YUMRAM tests on Health check)
function Invoke-YumDiagHealthTest {
    param([ValidateSet('speed','stability')][string]$Which)
    try{
        Open-YumPage -Key 'Health'
        $pg=$script:Yum.Pages['Health']; if($null -eq $pg){ return }
        $hs=$pg.Window.Tag
        # 5.28.6 (GitHub #40): opening Health check starts a full check, so the test used to be dropped. It is queued and
        # starts by itself when the check (or the test already running) is done (Start-YumHealthPendingTest).
        if([bool]$hs['Busy'] -or [bool]$hs['SpeedBusy']){
            $hs['PendingTest']=$Which
            $hs.Ui.Details.Text=$(if($Which -eq 'stability'){'The stability test starts as soon as the check running now is done.'}else{'The speed & latency test starts as soon as the check running now is done (for a full stress test, use the stability test).'})
            return
        }
        if($Which -eq 'stability'){ Start-YumStabilityRun -State $hs } else { Start-YumSpeedTest -State $hs }
    }catch{ try{ Write-YumLogException -Context 'Diagnostics test' -Exception $_.Exception }catch{} }
}

#---------------------------------------------------------------- export (preview, then the user saves it)
function Show-YumDiagExport {
    param([object[]]$Incidents)
    $st=$script:Yum['DiagPage']; if($null -eq $st){ return }
    $vis=@($script:YumDiagPanels | Where-Object { $st.Ui[$_].Visibility -eq 'Visible' -and $_ -ne 'PanelExport' } | Select-Object -First 1)
    $st.ExportFrom=$(if($vis.Count){$vis[0]}else{'PanelOverview'})
    $st.ExportText=Get-YumDiagReportText -Incidents $Incidents -Hardware $st.Hardware
    $st.Ui.ExportText.Text=$st.ExportText
    Show-YumDiagPanel 'PanelExport'
}
function Save-YumDiagExport {
    $st=$script:Yum['DiagPage']; if($null -eq $st -or -not $st.ExportText){ return }
    $dlg=New-Object Microsoft.Win32.SaveFileDialog
    $dlg.Filter='Text file (*.txt)|*.txt'; $dlg.FileName=('YUMRAM diagnostics {0:yyyy-MM-dd HHmm}.txt' -f (Get-Date)); $dlg.InitialDirectory=[Environment]::GetFolderPath('Desktop')
    if(-not [bool]$dlg.ShowDialog()){ return }
    [IO.File]::WriteAllText($dlg.FileName,$st.ExportText,(New-Object Text.UTF8Encoding($true)))
    $st.Ui.Details.Text=('Report saved to {0}. It was not sent anywhere.' -f $dlg.FileName)
    try{ Write-YumLog 'Diagnostics report saved by the user.' }catch{}
    Show-YumDiagPanel $st.ExportFrom
}

#---------------------------------------------------------------- main window: the small question after an unclear end
function Update-YumDiagBanner {
    $b=$script:Yum.Ui['DiagBanner']; if($null -eq $b){ return }
    $id=[string]$script:Yum['DiagAsk']
    $want=$(if($id){'Visible'}else{'Collapsed'})
    if([string]$b.Visibility -ne $want){ $b.Visibility=$want }
}
