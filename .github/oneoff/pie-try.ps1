#requires -Version 5.1
# One-off: a published version's own code (-Root) takes today's list, then the new one, from local files that stand in for
# the download. The extensions are made up; no browser folder is read.
param([Parameter(Mandatory=$true)][string]$Root,[Parameter(Mandatory=$true)][string]$Old,[Parameter(Mandatory=$true)][string]$New,[Parameter(Mandatory=$true)][string]$Work)
$ErrorActionPreference='Stop'
$Old=(Resolve-Path -LiteralPath $Old).Path; $New=(Resolve-Path -LiteralPath $New).Path
. (Join-Path $Root 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false; $script:Yum.ConfigDirectory=$Work; [void][IO.Directory]::CreateDirectory((Join-Path $Work 'threat-db'))
. (Join-Path $Root 'Core\Security.ps1'); . (Join-Path $Root 'Core\ClamAv.ps1')
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$pie='jpkfgepcmmchgfbjblnodjhldacghenp'
$other=[string]([IO.File]::ReadAllLines($New) | Where-Object { $_ -and -not $_.StartsWith('#') } | Select-Object -First 1)
$ext=@($pie,$other | ForEach-Object { [pscustomobject]@{Browser='Chrome';Name=$(if($_ -eq $pie){'Pie'}else{'Other'});Id=$_;Profile='Default';FromStore=$true;Version='1.0';Path=$Work} })
function Get-Release([string]$File){ [pscustomobject]@{assets=@([pscustomobject]@{name='yumram-extensions.txt';size=(Get-Item -LiteralPath $File).Length;digest=('sha256:'+(Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash.ToLowerInvariant());browser_download_url=([Uri]$File).AbsoluteUri})} }
function Get-Red { @(ConvertTo-YumExtensionRows -Extensions $ext | Where-Object { $_.State -eq 'Bad' } | ForEach-Object { [string]$_.Name }) }

$n0=(Get-YumBadExtensionIds).Count; $r0=@(Get-Red)
Assert-That ($r0 -contains 'Chrome: Pie') 'Control: with the shipped list Pie is red.'
Assert-That ([bool](Update-YumBadExtensionList -Release (Get-Release $Old))) 'Today''s list installs.'
$n1=(Get-YumBadExtensionIds).Count; Assert-That (@(Get-Red) -contains 'Chrome: Pie') 'Control: with today''s list Pie is red.'
Start-Sleep -Milliseconds 1200
Assert-That ([bool](Update-YumBadExtensionList -Release (Get-Release $New))) 'The new list installs over it.'
$n2=(Get-YumBadExtensionIds).Count; $r2=@(Get-Red)
Assert-That ($r2 -notcontains 'Chrome: Pie') 'Pie is not red any more.'
Assert-That ($r2 -contains 'Chrome: Other') 'Another listed extension still is.'
Assert-That ($n1-$n2 -eq 1) ('One entry fewer ({0} -> {1}).' -f $n1,$n2)
Assert-That (-not (Update-YumBadExtensionList -Release (Get-Release $New))) 'Not downloaded again while it stays the same.'
$summary=@(ConvertTo-YumExtensionRows -Extensions @($ext[0]) | ForEach-Object { '{0} | {1} | {2}' -f $_.Name,$_.State,$_.Text }) -join ' // '
'PASS {0}: shipped {1}, today {2}, new {3} IDs. Pie alone now shows: {4}' -f (Split-Path -Leaf $Root),$n0,$n1,$n2,$summary
