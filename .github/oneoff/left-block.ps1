#requires -Version 5.1
# One-off, only for GitHub's throwaway machines (never merged, never on a real PC): it switches the internet off for a moment.
# Q-048: the internet block of YUMRAM's VPN is really on, and everything that names it is gone, as after an uninstall of
# 5.29.0 with the VPN on. Is it found (as a normal account and as administrator), and does "Remove the block" remove it?
param([switch]$Look,[string]$Out)
$ErrorActionPreference='Stop'
$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)

if($Look){
    # Runs as the normal account: only YUMRAM's own question to Windows.
    try{
        . (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
        $adm=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        $rows=@(New-YumWireGuardRows | Where-Object { [string]$_.Action -eq 'wgunblock' }).Count
        [IO.File]::WriteAllText($Out,('{0}|admin={1}|lines={2}' -f (Get-YumVpnLeftBlockState),$adm,$rows))
    }catch{ [IO.File]::WriteAllText($Out,('failed: '+$_.Exception.Message)) }
    exit 0
}
if(-not $env:GITHUB_ACTIONS){ throw 'Only on GitHub''s machines.' }

$script:Bad=0
function Check([bool]$Ok,[string]$What){ if($Ok){ "PASS  $What" }else{ "FAIL  $What"; $script:Bad++ } }
function Test-Web { $c=New-Object Net.Sockets.TcpClient; try{ return ($c.ConnectAsync('1.1.1.1',443).Wait(4000) -and $c.Connected) }catch{ return $false }finally{ $c.Dispose() } }

$pub=Join-Path $env:PUBLIC 'left-block'; [void][IO.Directory]::CreateDirectory($pub)
& icacls.exe $pub /grant '*S-1-5-32-545:(OI)(CI)M' | Out-Null
# A normal account with a password made here for this one machine; it is never shown.
$chars=[guid]::NewGuid().ToString('N')+'aB3!'; $pw=ConvertTo-SecureString $chars -AsPlainText -Force; $chars=$null
New-LocalUser -Name 'yumlook' -Password $pw | Out-Null; Add-LocalGroupMember -SID 'S-1-5-32-545' -Member 'yumlook' -ErrorAction SilentlyContinue
$cred=New-Object Management.Automation.PSCredential ('yumlook',$pw)
function Get-Look([switch]$Normal){
    $f=Join-Path $pub ('look-'+[guid]::NewGuid().ToString('N')+'.txt')
    $a='-NoProfile -ExecutionPolicy Bypass -File "{0}" -Look -Out "{1}"' -f $PSCommandPath,$f
    $p=@{FilePath='powershell.exe';ArgumentList=$a;PassThru=$true;Wait=$true;WorkingDirectory=$pub}
    $t=$env:TEMP; $m=$env:TMP
    try{ if($Normal){ $p.Credential=$cred; $p.LoadUserProfile=$true; $env:TEMP=$pub; $env:TMP=$pub }; [void](Start-Process @p) }finally{ $env:TEMP=$t; $env:TMP=$m }
    if([IO.File]::Exists($f)){ return [IO.File]::ReadAllText($f) }; return 'no answer'
}

$os=(Get-CimInstance Win32_OperatingSystem).Caption; "Windows: $os"
# The engine exactly as it is in the repository and in the release.
$engine=Join-Path $repo 'Core\YumTunnel.exe'; $hash=(Get-FileHash -LiteralPath $engine -Algorithm SHA256).Hash
$r=Get-Look -Normal; Check ($r -match '^None\|admin=False\|lines=0') "Before: nothing there, seen by a normal account: $r"
Check (Test-Web) 'Before: the internet works'

$base=Join-Path $env:ProgramData 'YUMRAM'; $root=Join-Path $base 'Vpn'; $n='yum-left'
foreach($d in $root,(Join-Path $base 'VpnStatus')){ [void][IO.Directory]::CreateDirectory($d) }
Copy-Item -LiteralPath $engine -Destination (Join-Path $root 'YumTunnel.exe')
# Made-up keys (random bytes) and a documentation address: this tunnel never connects anywhere.
$key={ $b=New-Object byte[] 32; $g=[Security.Cryptography.RandomNumberGenerator]::Create(); $g.GetBytes($b); $g.Dispose(); [Convert]::ToBase64String($b) }
[IO.File]::WriteAllText((Join-Path $root "$n.conf"),("[Interface]`r`nPrivateKey = {0}`r`nAddress = 10.9.0.2/32`r`nDNS = 1.1.1.1`r`n`r`n[Peer]`r`nPublicKey = {1}`r`nAllowedIPs = 0.0.0.0/0, ::/0`r`nEndpoint = 192.0.2.1:51820`r`n" -f (& $key),(& $key)))
New-Service -Name ('YumTunnel$'+$n) -BinaryPathName ('"{0}" {1}' -f (Join-Path $root 'YumTunnel.exe'),$n) -StartupType Manual | Out-Null
try{
    & (Join-Path $root 'YumTunnel.exe') --block $n | Out-Null; Check ($LASTEXITCODE -eq 0) "The engine puts the block on (code $LASTEXITCODE)"
    Check (-not (Test-Web)) 'The internet is really blocked'
    $r=Get-Look; Check ($r -match '^None\|') "While the tunnel is on this PC it is not called a leftover: $r"

    # What an uninstall of 5.29.0 leaves: no service, no folder, but the block.
    & sc.exe delete ('YumTunnel$'+$n) | Out-Null; Start-Sleep -Seconds 1
    [IO.Directory]::Delete($base,$true)
    Check (-not (Get-Service -Name 'YumTunnel*' -ErrorAction SilentlyContinue) -and -not [IO.Directory]::Exists($base) -and -not (Test-Web)) 'No service and no folder any more, and still no internet'
    $r=Get-Look -Normal; Check ($r -match '^There\|admin=False\|lines=1') "Found by a normal account: $r"
    $r=Get-Look; Check ($r -match '^There\|admin=True\|lines=1') "Found as administrator: $r"

    $id=[guid]::NewGuid().ToString('N'); $sid=(Get-LocalUser -Name 'yumlook').SID.Value
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'Core\Admin\VpnAdmin.ps1') -Action RemoveLeftBlock -Name left-block -EngineFile $engine -EngineHash $hash -UserSid $sid -ResultId $id
    $code=$LASTEXITCODE; $rf=Join-Path $base "VpnStatus\result-$id.json"; $res=$(if([IO.File]::Exists($rf)){ [IO.File]::ReadAllText($rf) -replace '\s+',' ' }else{ 'none' })
    Check ($code -eq 0 -and $res -match '"Ok": ?true') "Remove the block: code $code, $res"
    Check (Test-Web) 'The internet works again'
    $r=Get-Look -Normal; Check ($r -match '^None\|admin=False\|lines=0') "Gone, seen by a normal account: $r"
    $r=Get-Look; Check ($r -match '^None\|admin=True\|lines=0') "Gone, seen as administrator: $r"
    Check (-not (Get-Service -Name 'YumTunnel*' -ErrorAction SilentlyContinue) -and @([IO.Directory]::GetFiles($root,'*.exe')).Count -eq 0) 'The helper service and its program are gone again'
}finally{
    & $engine --unblock $n | Out-Null
    Remove-LocalUser -Name 'yumlook' -ErrorAction SilentlyContinue
}
"Result: $(if($script:Bad){"$script:Bad FAILED"}else{'all passed'})"
exit $script:Bad
