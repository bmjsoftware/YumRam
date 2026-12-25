#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# D-041 (CEO, 5.29.3): what the texts say about being asked and about looking things up.
#  1  Settings, "Never - start without administrator" and "Start without asking": what Windows is asked at the start
#  2  README: an unknown program is sent to Bing, and at most 4 result pages are opened
# Nothing is started and nothing goes online here: Start-Process, the scheduled task and the web are stand-ins.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); . (Join-Path $repo 'Core\Research.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

# ---- 1
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $repo 'UI\MainWindow.ps1'),[ref]$null,[ref]$null)
$fn=@($ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Start-YumElevated' },$true))
Assert-That ($fn.Count -eq 1) 'The start is found.'
. ([scriptblock]::Create($fn[0].Extent.Text))
function Write-YumLog { param($Text) }
function Write-YumLogException { param($Context,$Exception) }
function Test-YumAdministrator { $false }
function Get-YumElevationMode { $script:Mode }
function Get-YumElevatedTask { $script:Task }
function Start-YumViaElevatedTask { $script:Did+='task'; $script:TaskWorks }
function Start-Process { $script:Did+='asked'; [pscustomobject]@{Id=1} }
$go={ param($Mode,$Task,$Works) $script:Mode=$Mode; $script:Task=$Task; $script:TaskWorks=$Works; $script:Did=@(); $here=Start-YumElevated; '{0}|{1}' -f $here,($script:Did -join ',') }
Assert-That ((& $go 'Never' $null $false) -eq 'True|') 'Never: YUMRAM opens right here and Windows is not asked.'
Assert-That ((& $go 'Never' 'a task' $true) -eq 'True|') 'Never: also when an old task is still there.'
Assert-That ((& $go 'NoPrompt' 'a task' $true) -eq 'False|task') 'Start without asking: through the task, and Windows is not asked.'
Assert-That ((& $go 'NoPrompt' $null $false) -eq 'False|task,asked') 'Start without asking, but the task does not work: Windows is asked, as the README says.'
Assert-That ((& $go 'Ask' $null $false) -eq 'False|asked') 'Ask each time: Windows is asked.'
$hint=Get-YumElevationHint -Mode 'Never'
Assert-That ($hint -match 'at the start' -and $hint -match 'still asks when you press it' -and $hint -notmatch 'never asks') ('The hint names what still asks: {0}' -f $hint)

# ---- 2: three searches with five good answers each, all different
$script:Opened=New-Object System.Collections.Generic.List[string]; $script:Asked=0
Add-Type -TypeDefinition @'
public class YumPretendWeb {
    public System.Collections.Hashtable Headers = new System.Collections.Hashtable(); public System.Text.Encoding Encoding;
    public static System.Collections.Generic.List<string> Asked = new System.Collections.Generic.List<string>();
    public System.Threading.Tasks.Task<string> DownloadStringTaskAsync(string url) {
        Asked.Add(url); string a = "<html><title>Test page</title></html>";
        if (url.StartsWith("https://www.bing.com/")) {
            a = "<rss><channel>";
            for (int i = 0; i < 9; i++) a += "<item><title>Contoso Player</title><description>Contoso</description><link>https://learn.microsoft.com/" + Asked.Count + "/" + i + "</link></item>";
            a += "</channel></rss>";
        }
        return System.Threading.Tasks.Task.FromResult(a);
    }
    public void Dispose() { }
}
'@
function New-Object {
    param([Parameter(Position=0)][string]$TypeName,[Parameter(Position=1)][object[]]$ArgumentList,[string]$ComObject,[Collections.IDictionary]$Property)
    if($TypeName -match '(^|\.)Net\.WebClient$'){ return [YumPretendWeb]::new() }
    Write-Output -NoEnumerate (Microsoft.PowerShell.Utility\New-Object @PSBoundParameters)
}
function Get-YumResearchOnlineProvider { $null }
$script:Yum.Config.EnableOnlineResearch=$true
$r=Get-YumOnlineResearch -Name 'Contoso Player' -Publisher 'Contoso' -Product 'Player'
$bing=@([YumPretendWeb]::Asked | Where-Object { $_ -like 'https://www.bing.com/search?*' }); $pages=@([YumPretendWeb]::Asked | Where-Object { $_ -notlike 'https://www.bing.com/*' })
Assert-That ([bool]$r.Success -and @($r.Results).Count -gt 4) ('More than 4 answers to choose from: {0} {1}' -f @($r.Results).Count,$r.Error)
Assert-That ($bing.Count -eq 3 -and $pages.Count -eq 4) ('Bing is asked {0} times and {1} pages are opened: at most 4.' -f $bing.Count,$pages.Count)
[YumPretendWeb]::Asked.Clear(); $script:Yum.Config.EnableOnlineResearch=$false
Assert-That ([bool](Get-YumOnlineResearch -Name 'Contoso Player' -Publisher 'Contoso' -Product 'Player').Disabled -and [YumPretendWeb]::Asked.Count -eq 0) 'Switched off: nobody is asked.'
Assert-That ([IO.File]::ReadAllText((Join-Path $repo 'README.md')) -match 'is sent to Bing search; up to 4 trustworthy result pages') 'The README says the same number.'
Write-Host 'PASS: PromiseAskTest'
