# 5.28.4: a free VPN set up before 5.27.9 gets Cloudflare's malware-blocking DNS with one button. The old device stays
# registered until the new config is installed; a declined Windows prompt leaves the VPN exactly as it was.
# Cloudflare's API is faked here; nothing is sent.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('yum-warpdns-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
$savedDir=$script:Yum.ConfigDirectory
try{
    $script:Yum.ConfigDirectory=$tmp
    $acct=Get-YumWarpAccountPath
    Assert-That ($acct.StartsWith($tmp)) 'The account file is in the test folder.'

    # Which setups are outdated: by the date the device was registered.
    Assert-That (-not (Test-YumWarpDnsOutdated)) 'No free VPN: nothing to update.'
    Save-YumWarpAccount -Account ([pscustomobject]@{Id='old-id';Token='old-token'}) -Time ([datetime]::SpecifyKind([datetime]'2026-12-05T12:00:00',[DateTimeKind]::Utc))
    Assert-That (Test-YumWarpDnsOutdated) 'Set up on 2026-12-05 (before 5.27.9): outdated.'
    [IO.File]::SetLastWriteTimeUtc($acct,[datetime]::SpecifyKind([datetime]'2026-12-08T00:00:00',[DateTimeKind]::Utc))
    Assert-That (-not (Test-YumWarpDnsOutdated)) 'Set up after 5.27.9: has malware blocking.'
    $oldTime=[datetime]::SpecifyKind([datetime]'2026-12-05T12:00:00',[DateTimeKind]::Utc); [IO.File]::SetLastWriteTimeUtc($acct,$oldTime)

    # Fake Cloudflare.
    $script:calls=New-Object System.Collections.ArrayList
    function Invoke-YumWarpApi { param([string]$Method,[string]$Path,$Body,[string]$Token)
        [void]$script:calls.Add(('{0} {1} {2}' -f $Method,$Path,$Token))
        if($Method -eq 'Post'){ return [pscustomobject]@{id='new-id';token='new-token';config=[pscustomobject]@{interface=[pscustomobject]@{addresses=[pscustomobject]@{v4='172.16.0.2';v6=''}};peers=@([pscustomobject]@{public_key=('A'*43+'=');endpoint=[pscustomobject]@{host='engage.cloudflareclient.com:2408'}})}} }
        return [pscustomobject]@{id='x'}
    }

    # Upgrade, then Windows' prompt declined: the new device goes, the old one is back (still outdated, so still offered).
    $conf=New-YumWarpConfig -Replace
    Assert-That (-not @($script:calls | Where-Object { $_ -like 'Delete*' }).Count) 'Nothing is removed at Cloudflare before the new config is installed.'
    Assert-That ($conf.Text -match 'DNS = 1\.1\.1\.2, 1\.0\.0\.2') 'The new config uses the malware-blocking DNS.'
    Assert-That ([string]$conf.Old.Id -eq 'old-id' -and [string]$conf.New.Id -eq 'new-id') 'Both devices are known.'
    Assert-That ([string](Get-YumWarpAccount).Id -eq 'new-id') 'The new device is stored while Windows is asked.'
    Complete-YumWarpSwap -Conf $conf -Installed $false
    Assert-That (@($script:calls | Where-Object { $_ -eq 'Delete /reg/new-id new-token' }).Count -eq 1) 'Declined: the new device is removed at Cloudflare.'
    Assert-That (-not @($script:calls | Where-Object { $_ -like 'Delete /reg/old-id*' }).Count) 'Declined: the old device is kept.'
    Assert-That ([string](Get-YumWarpAccount).Id -eq 'old-id') 'Declined: the old device is stored again.'
    Assert-That (Test-YumWarpDnsOutdated) 'Declined: still offered (the file keeps its old date).'

    # Upgrade, installed: the old device goes, the new one stays, nothing outdated any more.
    $script:calls.Clear()
    $conf=New-YumWarpConfig -Replace
    Complete-YumWarpSwap -Conf $conf -Installed $true
    Assert-That (@($script:calls | Where-Object { $_ -eq 'Delete /reg/old-id old-token' }).Count -eq 1) 'Installed: the old device is removed at Cloudflare.'
    Assert-That (-not @($script:calls | Where-Object { $_ -like 'Delete /reg/new-id*' }).Count) 'Installed: the new device stays.'
    Assert-That ([string](Get-YumWarpAccount).Id -eq 'new-id' -and -not (Test-YumWarpDnsOutdated)) 'Installed: the new device is stored and no longer outdated.'

    # A first-time setup still clears an unfinished earlier device first, as before.
    $script:calls.Clear(); [void](New-YumWarpConfig)
    Assert-That ([string]$script:calls[0] -like 'Delete /reg/new-id*') 'A normal setup removes the earlier device first.'

    # The page: the row, the button, and the result reported in every case.
    $wg=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\WireGuard.ps1')); $sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
    Assert-That ($wg -match "Test-YumWarpDnsOutdated" -and $wg -match "-Action 'warpdns'") 'The VPN page offers the update for an outdated free VPN.'
    Assert-That ($sp -match '\{ \$_ -in ''warpdns'',''warpfix'' \} \{' -and $sp -match 'New-YumWarpConfig -Replace' -and $sp -match 'Complete-YumWarpSwap -Conf') 'The button upgrades with -Replace and completes the swap.'
    $add=$sp.Substring($sp.IndexOf('function Add-YumVpnConfigFile')); $add=$add.Substring(0,$add.IndexOf("`nfunction "))
    Assert-That (([regex]::Matches($add,'& \$tell \$State \$false')).Count -eq 3 -and $add -match 'OnResult=\$OnResult\} -Done' -and $add -match '\$cb=\$d\.OnResult; if\(\$cb\)') 'Every way the add can end reports back (invalid, cancelled, prompt declined, finished).'
    'WarpDnsUpgradeTest passed'
} finally {
    $script:Yum.ConfigDirectory=$savedDir
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
