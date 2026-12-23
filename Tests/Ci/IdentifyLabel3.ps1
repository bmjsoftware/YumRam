#requires -Version 5.1
# QA, 23 Dec 2026, third version (D-046, lines 95, 99, 132, 137): also three entries that any program can write for one user (they call
#   themselves Microsoft, VoiceMeeter and Fortnite, and have no file), and the WebView2 Runtime of Windows. Before that, as in version 2:
#   the label of up to six programs on the page of the published 5.29.0, after 5.29.3 over it with the
#   saved answers kept, and after 5.29.3 without saved answers (as on a new PC). The log says whether "Identify all again" starts from scratch.
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. Needs GuardStatus5290.ps1 and SecurityPage5293.ps1 next to it.
param([Parameter(Mandatory=$true)][string]$Out,[string]$Setup=$env:SETUP,[string]$Tag='v5.29.0',[switch]$AddWinget)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='Label'
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0; $script:Notes=0
function Import-From([string]$File,[string[]]$Names,[switch]$Types){
    $f=Join-Path $PSScriptRoot $File; $tk=$null; $er=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($f,[ref]$tk,[ref]$er); if($er.Count){ throw "$File does not parse" }
    $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
    foreach($n in $Names){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n in $File" }; $x.Extent.Text }
    if($Types){ foreach($l in [IO.File]::ReadAllLines($f)){ if($l -match '^Add-Type '){ $l } } }
}
foreach($t in @(Import-From 'GuardStatus5290.ps1' @('Say','Result','Invoke-Native','Read-LogShared','Get-LogSince','Get-YumProcs','Get-WindowAnswer','Find-All','Move-Pointer','Move-PointerToTaskbar','Find-SecurityButton') -Types)){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SecurityPage5293.ps1' @('Note','Finish','Set-Config','Stop-Yum','Start-Yum','Get-El','Invoke-El','Save-Picture'))){ . ([scriptblock]::Create($t)) }
Add-Type -AssemblyName System.Drawing
$pics=Join-Path $Out 'pictures'; New-Item -ItemType Directory -Path $pics -Force | Out-Null
$os=Get-CimInstance Win32_OperatingSystem; Say ('Machine: {0} build {1}, {2}' -f $os.Caption,$os.BuildNumber,$env:PROCESSOR_ARCHITECTURE)
if(-not $Setup -or -not (Test-Path -LiteralPath $Setup)){ throw 'no 5.29.3 setup' }

$wg=Get-Command winget.exe -ErrorAction SilentlyContinue
if(-not $wg -and $AddWinget){
    try{
        [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12; $ProgressPreference='SilentlyContinue'
        Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force | Out-Null
        Install-Module Microsoft.WinGet.Client -Repository PSGallery -Force -Scope AllUsers; Import-Module Microsoft.WinGet.Client
        try{ Repair-WinGetPackageManager -AllUsers -Latest | Out-Null }catch{ Repair-WinGetPackageManager -Latest | Out-Null }
        Start-Sleep 10; $wg=Get-Command winget.exe -ErrorAction SilentlyContinue
    }catch{ Say ('winget could not be added: '+$_.Exception.Message) }
}
Say ('winget: {0}' -f $(if($wg){ (Invoke-Native { winget.exe --version }) -join ' ' }else{ 'not on this machine' }))

# ---- the published setup, checked against the release
$v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
$sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
$d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
$old=Join-Path $d $n; if((Get-FileHash -LiteralPath $old -Algorithm SHA256).Hash -ne $sha){ throw 'not the published file' }
$dir=Join-Path $env:LOCALAPPDATA 'QaIdentify\YUMRAM'
function Install-Qa([string]$File){
    $p=Start-Process -FilePath $File -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
    if($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw ('setup exit {0}' -f $p.ExitCode) }
    Say ('installed: YUMRAM {0}' -f ([IO.File]::ReadAllText((Join-Path $dir 'VERSION'))).Trim())
}
function Get-Text([string]$Id){ try{ $e=Get-El $Id; if($e){ return ([string]$e.Current.Name).Trim() } }catch{}; return '' }
function Wait-Identify([string]$What,[int]$Minutes=20){
    # finished = the page says so and the button can be pressed again, twice in a row
    $t=Get-Date; $ok=0; $last=''; Start-Sleep 8
    while(((Get-Date)-$t).TotalMinutes -lt $Minutes){
        $s=Get-Text 'ActivityStatus'; $b=Get-El 'Refresh'; if($s -ne $last -and $s -notmatch '^Looking up \d'){ Say ('{0}: page says "{1}" after {2:N0} s' -f $What,$s,((Get-Date)-$t).TotalSeconds); $last=$s }
        if($s -match '^(Lookup finished|Scan complete)$' -and $b -and $b.Current.IsEnabled){ $ok++; if($ok -ge 2){ return $true } }else{ $ok=0 }
        if($s -eq 'Scan error'){ break }; Start-Sleep 5
    }
    return $false
}
function Get-RowTexts($Row){ $w=[Windows.Automation.TreeWalker]::RawViewWalker; $st=New-Object Collections.Stack; $st.Push($Row); $r=New-Object Collections.Generic.List[string]
    while($st.Count){ $e=$st.Pop(); if($e.Current.ClassName -eq 'TextBlock'){ $r.Add(([string]$e.Current.Name).Trim()) }; $k=@(); $c=$w.GetFirstChild($e); while($c){ $k+=$c; $c=$w.GetNextSibling($c) }; for($i=$k.Count-1;$i -ge 0;$i--){ $st.Push($k[$i]) } }
    return @($r) }
function Read-Labels([string]$What,[string[]]$Names){
    $got=@{}; $c=New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::DataItem)
    $c2=New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::ListItem); $any=New-Object Windows.Automation.OrCondition($c,$c2)
    foreach($n in $Names){
        $box=Get-El 'Search'; ([Windows.Automation.ValuePattern]$box.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)).SetValue($n); Start-Sleep 3
        $list=Get-El 'IntelligenceResults'; $hit=$null; $texts=@()
        foreach($r in @(Find-All $list ([Windows.Automation.TreeScope]::Children) $any 'the list' $script:Pids)){ $x=@(Get-RowTexts $r); if($x -ccontains $n -and ($x -join ' ') -match 'Program'){ $hit=$r; $texts=$x; break } }
        if(-not $hit){ Say ('SCREEN {0}: "{1}" is not in the list' -f $What,$n); continue }
        ([Windows.Automation.SelectionItemPattern]$hit.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern)).Select(); Start-Sleep 2
        $pill=@($texts | Where-Object { $_ -in 'Turn off is fine','Your call','Careful','Keep' })[0]; $sel=Get-Text 'SelectedName'; $adv=Get-Text 'SelectedAdvice'
        $got[$n]=[pscustomobject]@{Pill=$pill;Panel=$(if($sel -ceq $n){ $adv }else{ '' })}
        Say ('SCREEN {0}: "{1}": in the list "{2}", in the panel "{3}" (panel shows "{4}"), why: {5}' -f $What,$n,$pill,$adv,$sel,(Get-Text 'SelectedAdviceWhy')); Save-Picture (('{0}-{1}' -f $What,$n) -replace '[^A-Za-z0-9.-]+','_')
    }
    $box=Get-El 'Search'; ([Windows.Automation.ValuePattern]$box.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)).SetValue(''); return $got
}
function Open-List{ Invoke-El (Get-El 'Intelligence'); Start-Sleep 8; if(-not (Get-El 'Refresh')){ throw 'no button Identify programs' } }

function Show-Look([string]$What,[datetime]$Since){ foreach($l in @(Get-LogSince $logf $Since | Where-Object { $_ -match 'RESEARCH WORKER STARTED|Research queue prepared' })){ Say ('LOG {0}: {1}' -f $What,($l -replace 'run=[0-9a-f]+; ','')) } }
function Invoke-Again([string]$What){
    Invoke-El (Get-El 'RefreshView'); Start-Sleep 3; $ok=$null
    foreach($q in @(Get-YumProcs $dir)){ foreach($w in [Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Descendants,(New-Object Windows.Automation.AndCondition((New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ProcessIdProperty,[int]$q.ProcessId)),(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::NameProperty,'OK')))))){ $ok=$w } }
    if(-not $ok){ throw 'the question of "Identify all again" was not found' }
    $t=Get-Date; Invoke-El $ok; if(-not (Wait-Identify $What)){ throw 'identifying all again did not finish' }; Say ('AGAIN {0}: finished after {1:N0} s' -f $What,((Get-Date)-$t).TotalSeconds); Show-Look $What $t
}
function Invoke-Identify([string]$What){ $t=Get-Date; Invoke-El (Get-El 'Refresh'); if(-not (Wait-Identify $What)){ throw "identifying did not finish: $What" }; Say ('IDENTIFY {0}: finished after {1:N0} s' -f $What,((Get-Date)-$t).TotalSeconds); Show-Look $What $t }
try{
    $logf=Join-Path $dir 'YUMRAM.log'; Install-Qa $old
    $all=@(Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue | ForEach-Object { [string]$_.PSObject.Properties['DisplayName'].Value } | Where-Object { $_ })
    $names=@(foreach($p in '^Git$','^7-Zip ','^Mozilla Firefox','^OpenSSL ','^Node\.js','^CMake$'){ @($all | Where-Object { $_ -match $p })[0] }) | Where-Object { $_ }; $names=@($names); Say ('to look at: {0}' -f ($names -join '; ')); if(-not $names.Count){ throw 'no program to look at' }
    # entries under HKCU, as any program can write them without an administrator: a name and a company, nothing behind them
    $fakes=@('QA Test Runtime for Windows','VoiceMeeter QA Test','Fortnite QA Test Helper'); $by=@('Microsoft Corporation','VB-Audio Software','QA Test')
    for($i=0;$i -lt 3;$i++){ $k='HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\QaTest'+$i; [void](New-Item -Path $k -Force); [void](New-ItemProperty -Path $k -Name DisplayName -Value $fakes[$i]); [void](New-ItemProperty -Path $k -Name Publisher -Value $by[$i]); [void](New-ItemProperty -Path $k -Name UninstallString -Value 'nothing') }
    $web=@($all | Where-Object { $_ -eq 'Microsoft Edge WebView2 Runtime' } | Select-Object -First 1); if(-not $web.Count){ Say 'the WebView2 Runtime is not in the list of this machine: line 137 has no result here' }
    $hid=@(Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue | Where-Object { $_.PSObject.Properties['DisplayName'] -and [string]$_.DisplayName -eq 'Microsoft Edge WebView2 Runtime' } | ForEach-Object { [bool]($_.PSObject.Properties['SystemComponent'] -and [int]$_.SystemComponent -eq 1) })
    if($hid.Count){ Say ('WebView2 entries: {0}, hidden by Windows from its list of apps: {1}' -f $hid.Count,@($hid | Where-Object { $_ }).Count); if(-not @($hid | Where-Object { -not $_ }).Count){ Say 'all of them are hidden, so YUMRAM leaves them out on purpose: line 137 has no result here'; $web=@() } }
    $own=$names; $names=@($own)+$fakes+$web
    Set-Config; Start-Yum; Open-List; Invoke-Identify '5.29.0'; $a=Read-Labels '5.29.0' $names; Invoke-Again '5.29.0 all again'; Stop-Yum
    Install-Qa $Setup; Start-Yum; Open-List; Invoke-Identify '5.29.3 over it'; $b=Read-Labels '5.29.3-over-it' $names; Invoke-Again '5.29.3 all again'; $c=Read-Labels '5.29.3-all-again' $names; Stop-Yum
    foreach($f in 'intelligence-db.json','research-cache.json','research-history.json','research-live-results.json','research-status.json'){ foreach($x in @(Get-ChildItem -LiteralPath $dir -Filter $f -Recurse -File -ErrorAction SilentlyContinue)){ Remove-Item -LiteralPath $x.FullName -Force; Say ('saved answers removed: {0}' -f $x.Name) } }
    Start-Yum; Open-List; Invoke-Identify '5.29.3 no saved answers'; $z=Read-Labels '5.29.3-no-saved' $names
    function Count-Changed($X,$Y){ return @($names | Where-Object { $X[$_] -and $Y[$_] -and $X[$_].Pill -eq 'Turn off is fine' -and $X[$_].Panel -eq 'Turn off is fine' -and $Y[$_].Pill -eq 'Your call' -and $Y[$_].Panel -eq 'Your call' }).Count }
    $names=$own
    Say ('MEASURED: of {0} programs, "Turn off is fine" in 5.29.0 became "Your call": after the update {1}, after "Identify all again" {2}, without saved answers {3}' -f $names.Count,(Count-Changed $a $b),(Count-Changed $a $c),(Count-Changed $a $z))
    Result 'LABEL' ((Count-Changed $a $z) -gt 0) 'the changed label is seen on the page of 5.29.3 when there are no saved answers'
    foreach($f in $fakes){ $l=@($a,$b,$c,$z | ForEach-Object { if($_[$f]){ $_[$f].Pill+' / '+$_[$f].Panel }else{ 'not in the list' } }); Say ('MEASURED OWN WORD "{0}": 5.29.0 {1}; 5.29.3 over it {2}; all again {3}; no saved answers {4}' -f $f,$l[0],$l[1],$l[2],$l[3])
        Result 'OWN-WORD' (@($b,$c,$z | Where-Object { $_[$f] -and $_[$f].Pill -and $_[$f].Panel -and $_[$f].Pill -ne 'Keep' -and $_[$f].Panel -ne 'Keep' }).Count -eq 3) ('5.29.3 gives no "Keep" to "{0}", an entry with nothing behind it' -f $f) }
    foreach($f in @($web | Where-Object { $_ })){ Say ('MEASURED WEBVIEW2: 5.29.0 "{0}"; 5.29.3 over it "{1}"; no saved answers "{2}"' -f $a[$f].Pill,$b[$f].Pill,$z[$f].Pill); Result 'WEBVIEW2' ($z[$f] -and $z[$f].Pill -eq 'Keep' -and $z[$f].Panel -eq 'Keep' -and $b[$f].Pill -ne 'Careful') 'the WebView2 Runtime says "Keep", not "Careful"' }
}catch{ Result 'RUN' $false ('error: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); try{ Save-Picture 'error' }catch{} }
Stop-Yum; Finish
