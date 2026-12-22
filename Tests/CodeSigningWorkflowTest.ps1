#requires -Version 5.1
# 5.28.4 (GitHub #9): the release workflow signs with SignPath only when the repository has the SignPath secret and
# variable; without them it builds unsigned exactly as before. Signing is two rounds (YUMRAM.exe, then the installer)
# and every signature is checked before anything is published. Build-Release.ps1's -SumsOnly is run for real.
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
$y=[IO.File]::ReadAllText((Join-Path $repoRoot '.github\workflows\release.yml')).Replace("`r`n","`n")
Assert-That ($y -match "SIGNPATH_ON: \$\{\{ secrets\.SIGNPATH_API_TOKEN != '' && vars\.SIGNPATH_ORGANIZATION_ID != '' \}\}") 'Signing is switched on only by the SignPath secret and variable.'
$steps=@([regex]::Split($y,"`n      - ") | Select-Object -Skip 1)
$unsigned=@($steps | Where-Object { $_ -match '^name: Build YUMRAM\.exe, the zip, the installer' })
Assert-That ($unsigned.Count -eq 1 -and $unsigned[0] -match "if: env\.SIGNPATH_ON != 'true'") 'Without SignPath the old unsigned build runs.'
$sign=@($steps | Where-Object { $_ -match 'signpath|SignPath|for signing|signature' -and $_ -notmatch '^name: Build YUMRAM\.exe, the zip' })
Assert-That ($sign.Count -ge 7) ('All signing steps found ({0}).' -f $sign.Count)
foreach($s in $sign){ Assert-That ($s -match "if: env\.SIGNPATH_ON == 'true'") ('Signing step runs only with SignPath: {0}' -f ($s -split "`n")[0]) }
foreach($m in [regex]::Matches($y,'uses: (\S+)')){ Assert-That ($m.Groups[1].Value -match '@[0-9a-f]{40}$') ('Action pinned to a commit: {0}' -f $m.Groups[1].Value) }
Assert-That (([regex]::Matches($y,"Get-AuthenticodeSignature")).Count -ge 3 -and $y -match "Status -ne 'Valid'") 'Each signature (exe, installer, the exe in the zip) is checked.'
$iExe=$y.IndexOf('Sign YUMRAM.exe with SignPath'); $iZip=$y.IndexOf('-SignedExe signed\exe\YUMRAM.exe'); $iSetup=$y.IndexOf('Sign the installer with SignPath'); $iSums=$y.IndexOf('-SumsOnly'); $iUp=$y.IndexOf('Attach the files to a draft of the GitHub release')
Assert-That ($iExe -gt 0 -and $iExe -lt $iZip -and $iZip -lt $iSetup -and $iSetup -lt $iSums -and $iSums -lt $iUp) 'Order: sign the exe, build the zip and installer around it, sign the installer, write the sums, then save the draft.'
Assert-That ($y -match 'actions: read') 'SignPath may read the run''s artifacts.'
Assert-That ($y -notmatch 'secrets\.SIGNPATH_API_TOKEN \}\}[^\n]*\n[^\n]*echo') 'The token is never printed.'
$pol=[IO.File]::ReadAllText((Join-Path $repoRoot 'Docs\CODE-SIGNING-POLICY.md'))
Assert-That ($pol -match 'not code-signed yet' -and $pol -match 'release\.yml') 'The policy says the program is not signed yet and names the workflow.'

# -SumsOnly writes the sums for the files as they are now (after the installer is signed).
$tmp=Join-Path $env:TEMP ('yum-sums-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
try{
    [IO.File]::WriteAllText((Join-Path $tmp 'YUMRAM-9.9.9.zip'),'zip'); [IO.File]::WriteAllText((Join-Path $tmp 'YUMRAM-Setup-9.9.9.exe'),'setup, signed')
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot 'Tools\Build-Release.ps1') -Version 9.9.9 -SumsOnly -OutDir $tmp | Out-Null
    Assert-That ($LASTEXITCODE -eq 0) 'SumsOnly ran.'
    $sums=[IO.File]::ReadAllText((Join-Path $tmp 'SHA256SUMS.txt'))
    $want=(Get-FileHash (Join-Path $tmp 'YUMRAM-Setup-9.9.9.exe') -Algorithm SHA256).Hash.ToLowerInvariant()
    Assert-That ($sums -match ([regex]::Escape($want)+'  YUMRAM-Setup-9\.9\.9\.exe') -and $sums -match '  YUMRAM-9\.9\.9\.zip') 'SHA256SUMS.txt lists the signed installer and the zip.'
    Remove-Item (Join-Path $tmp 'YUMRAM-9.9.9.zip')
    $pr=Start-Process -FilePath powershell.exe -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"{0}"' -f (Join-Path $repoRoot 'Tools\Build-Release.ps1')),'-Version','9.9.9','-SumsOnly','-OutDir',('"{0}"' -f $tmp)) -Wait -PassThru -WindowStyle Hidden -RedirectStandardError (Join-Path $env:TEMP ('yum-sums-err-'+[guid]::NewGuid().ToString('N')+'.txt'))
    $code=$pr.ExitCode
    Assert-That ($code -ne 0) 'SumsOnly refuses when a file is missing.'
}finally{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
Write-Host 'CodeSigningWorkflowTest passed (gated on SignPath, two rounds, every signature checked).'
