#requires -Version 5.1
# 5.28.4: right-click menu cleaner (Core\ContextMenu.ps1, UI\ContextMenuDialog.ps1). Uses its own test entries in this
# account's registry (removed at the end) and checks with Windows' own menu (Shell.Application Verbs) that an entry
# turned off is really gone and comes back exactly. Windows' own entries are not listed.
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
$cu=[Microsoft.Win32.Registry]::CurrentUser
$tag=[guid]::NewGuid().ToString('N').Substring(0,8)
$verb="YumTestVerb$tag"; $label="Yum test entry $tag"; $verbKey="Software\Classes\Directory\shell\$verb"
$clsid='{'+[guid]::NewGuid().ToString().ToUpperInvariant()+'}'; $handler="YumTestHandler$tag"
$handlerKey="Software\Classes\Directory\shellex\ContextMenuHandlers\$handler"; $classKey="Software\Classes\CLSID\$clsid"
$dir=Join-Path $env:TEMP ("yum-menu-$tag"); New-Item -ItemType Directory (Join-Path $dir 'folder') -Force | Out-Null
$stub=$null
function Get-YumTestVerbs([string]$Path){
    # Windows' own right-click menu for a folder, read in a fresh process (Explorer's code, not YUMRAM's).
    $f=Join-Path $dir 'verbs.txt'; $s=Join-Path $dir 'verbs.ps1'
    [IO.File]::WriteAllText($s,('$sh=New-Object -ComObject Shell.Application; $it=$sh.Namespace(''{0}'').ParseName(''{1}''); [IO.File]::WriteAllText(''{2}'',((@($it.Verbs()) | ForEach-Object {{ $_.Name.Replace(''&'','''') }}) -join ''|''))' -f (Split-Path $Path),(Split-Path $Path -Leaf),$f))
    if([IO.File]::Exists($f)){ [IO.File]::Delete($f) }
    $p=Start-Process powershell.exe -ArgumentList '-NoProfile','-STA','-ExecutionPolicy','Bypass','-File',('"{0}"' -f $s) -WindowStyle Hidden -PassThru
    if(-not $p.WaitForExit(60000)){ try{ $p.Kill() }catch{}; throw 'Reading the menu took over a minute.' }
    return [IO.File]::ReadAllText($f)
}
try{
    # 1. Reading the parts.
    Assert-That ((Get-YumMenuText '&Open here') -eq 'Open here' -and (Get-YumMenuText 'Save && go') -eq 'Save & go') 'Menu text: & marks are removed, && stays one &.'
    Assert-That ([bool](Get-YumMenuText '@shell32.dll,-8506')) 'Menu text from a Windows resource is read.'
    $sys=[Environment]::SystemDirectory
    Assert-That ((Get-YumMenuCommandFile 'cmd.exe /s /k pushd "%V"') -eq (Join-Path $sys 'cmd.exe')) 'A bare program name is found in Windows'' folder.'
    Assert-That (Test-YumMenuWindowsFile (Join-Path $sys 'cmd.exe')) 'cmd.exe is Windows'' own (not listed).'
    Assert-That ((Get-YumMenuCommandFile ('"{0}" -NoProfile -File "C:\Tools\menu task.ps1" "%1"' -f (Join-Path $sys 'WindowsPowerShell\v1.0\powershell.exe'))) -eq 'C:\Tools\menu task.ps1') 'A script run by Windows PowerShell counts as the script.'
    Assert-That ((Get-YumMenuCommandFile '"C:\Program Files\App\app.exe" "%1"') -eq 'C:\Program Files\App\app.exe') 'A quoted program path is read whole.'

    # 2. Test entries: a command and an add-on (handler) from a program that is not installed (paths with spaces).
    $k=$cu.CreateSubKey($verbKey); $k.SetValue('',$label); $k.Close()
    $k=$cu.CreateSubKey("$verbKey\command"); $k.SetValue('','"C:\Program Files\YumTestApp\yum test.exe" "%1"'); $k.Close()
    $k=$cu.CreateSubKey("$classKey\InprocServer32"); $k.SetValue('','C:\Program Files\YumTestApp\menu ext.dll'); $k.Close()
    $k=$cu.CreateSubKey($handlerKey); $k.SetValue('',$clsid); $k.Close()
    $all=@(Get-YumContextMenuEntries)
    $v=@($all | Where-Object { $_.Kind -eq 'Command' -and $_.Key -eq $verb })
    $h=@($all | Where-Object { $_.Kind -eq 'Handler' -and $_.Clsid -eq $clsid })
    Assert-That ($v.Count -eq 1 -and $v[0].Label -eq $label -and $v[0].Where -eq 'Folders' -and $v[0].Missing -and $v[0].Publisher -eq 'program not found' -and -not $v[0].Off) ('The test command is listed: {0}' -f ($v | Out-String))
    Assert-That ($h.Count -eq 1 -and $h[0].File -eq 'C:\Program Files\YumTestApp\menu ext.dll' -and $h[0].Label -eq $handler -and -not $h[0].Off) ('The test add-on is listed with its whole path: {0}' -f ($h | Out-String))
    Assert-That (-not @($all | Where-Object { Test-YumMenuWindowsFile ([string]$_.File) }).Count) 'No Windows entry is listed.'
    Assert-That (-not @($all | Where-Object { [string]$_.Key -like 'YUMRAM*' }).Count) 'YUMRAM''s own entries are not listed (they are in Settings).'

    # 3. Turn the command off: hidden in Windows' menu, then back exactly.
    $folder=Join-Path $dir 'folder'
    Assert-That ((Get-YumTestVerbs $folder) -match [regex]::Escape($label)) 'Before: the test command is in the folder menu.'
    Assert-That ((Set-YumContextMenuEntry -Entry $v[0] -On $false) -eq '') 'Turning the command off works.'
    $k=$cu.OpenSubKey($verbKey); Assert-That ($null -ne $k.GetValue('LegacyDisable') -and [string]$k.GetValue('YumramHidden') -eq 'added') 'Hidden with Windows'' LegacyDisable, marked as YUMRAM''s.'; $k.Close()
    Assert-That ((Get-YumTestVerbs $folder) -notmatch [regex]::Escape($label)) 'After: Windows no longer shows it.'
    $v2=@(Get-YumContextMenuEntries | Where-Object { $_.Kind -eq 'Command' -and $_.Key -eq $verb })
    Assert-That ($v2[0].Off -and $v2[0].OffBy -eq 'You') 'Listed as turned off by YUMRAM.'
    Assert-That ((Set-YumContextMenuEntry -Entry $v2[0] -On $true) -eq '') 'Turning it back on works.'
    $k=$cu.OpenSubKey($verbKey); Assert-That ($null -eq $k.GetValue('LegacyDisable') -and $null -eq $k.GetValue('YumramHidden') -and [string]$k.GetValue('') -eq $label) 'Back exactly: only YUMRAM''s values were removed.'; $k.Close()
    Assert-That ((Get-YumTestVerbs $folder) -match [regex]::Escape($label)) 'Windows shows it again.'

    # 4. The add-on: this account's Blocked list.
    Assert-That ((Set-YumContextMenuEntry -Entry $h[0] -On $false) -eq '') 'Turning the add-on off works.'
    $b=Get-YumMenuBlocked; Assert-That ($b[$clsid.ToLowerInvariant()] -eq 'You') 'The add-on is on this account''s Blocked list.'
    $h2=@(Get-YumContextMenuEntries | Where-Object { $_.Clsid -eq $clsid }); Assert-That ($h2[0].Off -and $h2[0].OffBy -eq 'You') 'Listed as turned off by YUMRAM.'
    Assert-That ((Set-YumContextMenuEntry -Entry $h2[0] -On $true) -eq '') 'Turning it back on works.'
    Assert-That (-not (Get-YumMenuBlocked).ContainsKey($clsid.ToLowerInvariant())) 'Removed from the Blocked list again.'

    # 5. A command another program registered for all users: YUMRAM hides it with a copy in this account only.
    $machine=@($all | Where-Object { $_.Kind -eq 'Command' -and -not $_.Off -and $null -eq $cu.OpenSubKey(('Software\Classes\{0}\shell\{1}' -f @($_.Places)[0],$_.Key)) } | Select-Object -First 1)
    if($machine.Count){
        $m=$machine[0]; $stub=('Software\Classes\{0}\shell\{1}' -f @($m.Places)[0],$m.Key)
        Assert-That ((Set-YumContextMenuEntry -Entry $m -On $false) -eq '') ('Turning off {0} works.' -f $m.Label)
        $k=$cu.OpenSubKey($stub); Assert-That ($null -ne $k -and [string]$k.GetValue('YumramHidden') -eq 'created') 'A copy marked "created" in this account hides it.'; $k.Close()
        Assert-That (@(Get-YumContextMenuEntries | Where-Object { $_.Id -eq $m.Id })[0].Label -eq $m.Label) 'Its name stays readable while hidden.'
        Assert-That ((Set-YumContextMenuEntry -Entry $m -On $true) -eq '') 'Turning it on works.'
        Assert-That ($null -eq $cu.OpenSubKey($stub)) 'The copy is deleted again - nothing left behind.'
        $stub=$null
        $machineNote=$m.Label
    } else { $machineNote='none on this PC' }

    # 6. Wiring and the window.
    $boot=[IO.File]::ReadAllText((Join-Path $repoRoot 'App\Bootstrap.ps1'))
    Assert-That ($boot -match "'Core\\ContextMenu\.ps1'" -and $boot -match "'UI\\ContextMenuDialog\.ps1'") 'Both files are loaded.'
    $sx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Startup.xaml')); $sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\StartupPage.ps1'))
    Assert-That ($sx -match 'x:Name="RightClick"' -and $sp -match 'RightClick\.Add_Click\(\{ try\{ Show-YumContextMenuCleaner') 'The Startup page opens it.'
    [xml]$x=Read-YumXamlText -Path (Join-Path $repoRoot 'UI\Xaml\ContextMenu.xaml')
    $w=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $x))
    foreach($n in 'Reload','Items','Empty','ExplainTitle','ExplainSub','ExplainAdvice','ExplainBody','ExplainEffect','ExplainPath','Toggle','OpenLocation','Close','RestartExplorer','Details'){ Assert-That ($null -ne $w.FindName($n)) "The window has $n." }
    $st=@{Ui=@{}}; foreach($n in 'ExplainTitle','ExplainSub','ExplainAdvice','ExplainBody','ExplainEffect','ExplainPath','Toggle','OpenLocation','Items'){ $st.Ui[$n]=$w.FindName($n) }
    $row=ConvertTo-YumMenuRow $h[0]; $st.Ui.Items.ItemsSource=@($row); $st.Ui.Items.SelectedItem=$row; Update-YumMenuDetails -State $st
    Assert-That ([string]$st.Ui.Toggle.Content -eq 'Turn off' -and [string]$st.Ui.ExplainEffect.Text -clike 'YUMRAM didn''t find the program behind it. It may be a leftover, or on a drive that isn''t connected. You can turn the entry on again here. *' -and [string]$st.Ui.ExplainAdvice.Text -ceq 'Your call: YUMRAM didn''t find the program behind it, so it may be a leftover.') 'A leftover add-on is explained and the button says Turn off.'
    Write-Host ('ContextMenuTest passed ({0} entries on this PC; all-users command tested: {1}).' -f @($all).Count,$machineNote)
}finally{
    foreach($p in @($verbKey,$handlerKey,$classKey)){ try{ $cu.DeleteSubKeyTree($p,$false) }catch{} }
    if($stub){ try{ $k=$cu.OpenSubKey($stub); $mine=($k -and [string]$k.GetValue('YumramHidden') -eq 'created'); if($k){ $k.Close() }; if($mine){ $cu.DeleteSubKeyTree($stub,$false) } }catch{} }
    try{ $k=$cu.OpenSubKey($script:YumMenuBlockedKey,$true); if($k){ $k.DeleteValue($clsid,$false); $k.Close() } }catch{}
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
}
