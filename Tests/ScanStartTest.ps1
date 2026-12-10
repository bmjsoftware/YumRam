# 5.28.4: starting a scan from the Security page, under strict mode like the app. A single target (Quick, one folder,
# a PC with one drive) used to become plain text and stop at .Count - every Quick scan failed from 5.27.8 to 5.28.3.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
$tmp=Join-Path ([IO.Path]::Combine($env:LOCALAPPDATA,'Temp')) ('yum-start-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
try{
    # The scan itself runs in the background; here only what reaches it matters.
    $global:YumStarted=$null
    function Start-YumClamOperation { param($State,$Op,$Shared,$Argument,$Work,$Tick,$Done) $global:YumStarted=@{Op=$Op;Argument=@($Argument)} }
    function New-TestState { @{Ui=@{Details=(New-Object psobject -Property @{Text=''})};ClamFound=@();ClamLabel='';ScanEngineName=''} }

    foreach($case in @(@{Kind='Quick';Folder=''},@{Kind='Folder';Folder=$tmp},@{Kind='Full';Folder=''})){
        $st=New-TestState; $global:YumStarted=$null
        Start-YumClamScanRun -State $st -Kind $case.Kind -Folder $case.Folder
        Assert-That ($null -ne $global:YumStarted -and $global:YumStarted.Op -eq 'scan') ("{0} scan started (message: '{1}')" -f $case.Kind,$st.Ui.Details.Text)
        $a=@($global:YumStarted.Argument)
        Assert-That ($a.Count -ge 1 -and @($a | Where-Object { $_ -isnot [string] }).Count -eq 0) ("{0} scan gets separate paths ({1})" -f $case.Kind,$a.Count)
    }
    Assert-That ((@($global:YumStarted.Argument)).Count -ge 1) 'Full scan has its drives.'
    $st=New-TestState; $global:YumStarted=$null; Start-YumClamScanRun -State $st -Kind Folder -Folder $tmp
    Assert-That (@($global:YumStarted.Argument).Count -eq 1 -and @($global:YumStarted.Argument)[0] -eq $tmp) 'A one-folder scan scans exactly that folder.'
    # One scan at a time: a second start while one runs changes nothing about the running scan.
    $st=New-TestState; $st.Busy=$true; $st.ClamLabel='Quick scan'; $st.ClamFound=@('keep'); $global:YumStarted=$null
    Start-YumClamScanRun -State $st -Kind Folder -Folder $tmp
    Assert-That ($null -eq $global:YumStarted -and $st.ClamLabel -eq 'Quick scan' -and @($st.ClamFound).Count -eq 1 -and $st.Ui.Details.Text -match 'still running') 'A second scan does not relabel or clear the running one.'
    'ScanStartTest passed: Quick, one-folder and Full scans start under strict mode'
}
finally{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
