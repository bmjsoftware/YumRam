#requires -Version 5.1
# 5.28.4 (GitHub #22): YUMRAM has no telemetry. This test keeps it that way until a reviewed opt-in programme exists
# (Docs\PRIVACY-DIAGNOSTICS-DESIGN.md).
#  1. Only the reviewed files use the network. A new file that starts using it fails here until it is added to the
#     inventory in the design document (and the privacy page is updated).
#  2. Every network file is listed in the design document's inventory.
#  3. No sharing or statistics switch is on by default, and no upload endpoint is configured.
#  4. Diagnostics (#10) and the other local-only modules contain no network calls.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$root=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }

$net='Invoke-RestMethod|Invoke-WebRequest|Net\.WebClient|New-Object\s+System\.Net\.WebClient|HttpClient|DownloadString|DownloadFile|UploadString|UploadData|HttpWebRequest|WebRequest\]::Create|Start-BitsTransfer|TcpClient|UdpClient'
$approved=@('Core\Admin\SystemAdmin.ps1','Core\Admin\VpnAdmin.ps1','Core\ClamAv.ps1','Core\Community.ps1','Core\DeviceUpdates.ps1','Core\Research.ps1','Core\Uninstaller.ps1','Core\Updates.ps1','Core\VirusTotal.ps1','Core\Vpn.ps1','Core\WireGuard.ps1','Core\YumVpn.ps1')

# ---- 1. Only reviewed files use the network
# Core\ScanEngine.cs only names these APIs inside malware-detection patterns (it never connects anywhere).
$patternOnly=@('Core\ScanEngine.cs')
$found=@(foreach($d in 'App','Core','UI','Launcher'){
    foreach($f in @(Get-ChildItem -LiteralPath (Join-Path $root $d) -Recurse -File -Include *.ps1,*.cs)){
        $t=[IO.File]::ReadAllText($f.FullName)
        $code=($t -split "`r?`n" | Where-Object { $_ -notmatch '^\s*(#|//)' }) -join "`n"   # comments do not count
        $rel=$f.FullName.Substring($root.Length+1); if($patternOnly -notcontains $rel -and $code -match $net){ $rel }
    }
})
$new=@($found | Where-Object { $approved -notcontains $_ })
Assert-That ($new.Count -eq 0) ("These files now use the network and are not in the reviewed inventory (Docs\PRIVACY-DIAGNOSTICS-DESIGN.md, section 1): {0}" -f ($new -join ', '))
$gone=@($approved | Where-Object { $found -notcontains $_ })
Assert-That ($gone.Count -eq 0) ("These files no longer use the network - take them out of the inventory: {0}" -f ($gone -join ', '))
'Network files: OK'

# ---- 2. The design document lists every one of them
$doc=[IO.File]::ReadAllText((Join-Path $root 'Docs\PRIVACY-DIAGNOSTICS-DESIGN.md'))
foreach($a in $approved){ Assert-That ($doc.Contains('`'+$a+'`')) ("The privacy inventory does not mention {0}." -f $a) }
Assert-That ($doc -match 'design only' -and $doc -match 'Nothing in this document is collected or sent') 'The design document states that nothing is collected.'
'Inventory document: OK'

# ---- 3. Nothing is shared by default; no upload endpoint
$cfg=[IO.File]::ReadAllText((Join-Path $root 'Config\default-config.json')) | ConvertFrom-Json
Assert-That (-not [bool]$cfg.CommunityShareResults) 'Sharing game results (one switch, 5.28.9) is off by default.'
Assert-That (@($cfg.PSObject.Properties.Name) -notcontains 'CommunityShareEnabled' -and @($cfg.PSObject.Properties.Name) -notcontains 'CommunityGamesShareEnabled') 'The two older sharing switches are gone from the defaults.'
# 5.28.7: either none, or exactly YUMRAM's own results server (owner-only storage, Docs/COMMUNITY.md). Sharing itself stays off.
Assert-That (@('','https://yumram-results.bmjsoftware.workers.dev') -contains ([string]$cfg.CommunityEndpoint).Trim()) ('The only results server a release may use is YUMRAM''s own: "{0}"' -f $cfg.CommunityEndpoint)
Assert-That ([string]::IsNullOrWhiteSpace([string]$cfg.VirusTotalKeyProtected)) 'No VirusTotal key ships with YUMRAM (each user adds their own).'
$names=@($cfg.PSObject.Properties | ForEach-Object Name)
$stats=@($names | Where-Object { $_ -match '(?i)telemetry.*(share|upload|send)|analytics|usage.?stat|reliability.?stat|crash.?upload|diagnostics?.?(share|upload|send)' })
foreach($n in $stats){ Assert-That (-not [bool]$cfg.$n) ("{0} must be off by default." -f $n) }
'Defaults: OK'

# ---- 4. Local-only modules stay local
foreach($f in 'Core\Diagnostics.ps1','UI\DiagnosticsPage.ps1','Core\Telemetry.ps1','Core\TelemetryWorker.ps1','Core\LiveReadings.ps1','Core\Report.ps1'){
    $p=Join-Path $root $f; if(-not [IO.File]::Exists($p)){ continue }
    Assert-That (-not ([IO.File]::ReadAllText($p) -match $net)) ("{0} must not use the network." -f $f)
}
'Local-only modules: OK'
'NetworkInventoryTest passed'
