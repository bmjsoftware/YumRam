#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3: the uninstaller finds every "Start later" app in YUMRAM's own list, also one with a brace or a quote in its command.
# The list is written by YUMRAM's own code into a temporary folder; Windows' startup list is not touched.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('yum-later-'+[guid]::NewGuid().ToString('N').Substring(0,8)); [void][IO.Directory]::CreateDirectory($tmp)
$savedDir=$script:Yum.ConfigDirectory; $savedFile=$script:Yum.ConfigFile
try{
    $script:Yum.ConfigDirectory=$tmp; $script:Yum.ConfigFile=Join-Path $tmp 'config.json'
    $src=[IO.File]::ReadAllText((Join-Path $repo 'Launcher\YumramLauncher.cs'))
    $i=$src.IndexOf('static string JsonField('); $field=$src.Substring($i,$src.IndexOf("`n    }",$i)-$i+6)
    $asm=@(Add-Type -PassThru -WarningAction SilentlyContinue -TypeDefinition ("using System;`n"+$src.Substring($src.IndexOf('internal static class JsonText'))+"`npublic static class YumLaterProbe { public static string[] Keys(string t) { var l=new System.Collections.Generic.List<string>(); foreach (System.Text.RegularExpressions.Match o in JsonText.Objects(t)) l.Add(JsonField(o.Value,`"Key`")); return l.ToArray(); }`n"+$field+"`n}"))
    $probe=@($asm | Where-Object { $_.Name -eq 'YumLaterProbe' })[0]

    $names='Plain','{1A2B3C4D-0000-1111-2222-333344445555}','Half { open','Close } only','Say "hi" {x}','End\'
    $items=@($names | ForEach-Object { [pscustomobject]@{Key=('HKCU|Run|'+$_);Friendly=$_;Command=('"C:\Apps\{0}\app.exe" --go' -f $_);Seconds=60;HiveName='HKCU';ApprovedKey='Run';Name=$_;PrevApproved=''} })
    Save-YumDelayedStarts -Items $items
    $text=[IO.File]::ReadAllText((Join-Path $tmp 'delayed-start.json'))
    $got=@($probe::Keys($text))
    Assert-That (($got -join '#') -ceq (@($items | ForEach-Object { $_.Key }) -join '#')) ('Every app is found, in order: {0}' -f ($got -join '#'))
    Save-YumDelayedStarts -Items @($items[1]); Assert-That (@($probe::Keys([IO.File]::ReadAllText((Join-Path $tmp 'delayed-start.json')))).Count -eq 1) 'One app alone is found too.'
    Assert-That (@($probe::Keys('[]')).Count -eq 0 -and @($probe::Keys('')).Count -eq 0) 'An empty list has none.'

    # The uninstaller uses it, and the first pattern is gone everywhere.
    Assert-That ($src -match 'var objs = JsonText\.Objects\(text\);' -and -not $src.Contains('@"\{[^{}]*\}"')) 'The uninstaller uses it.'
} finally { $script:Yum.ConfigDirectory=$savedDir; $script:Yum.ConfigFile=$savedFile; Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'UninstallLaterTest passed: every "Start later" app is found, whatever its name or command holds.'
