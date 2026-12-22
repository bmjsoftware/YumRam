# Which Microsoft Defender definitions does this machine have, and are they the newest Microsoft publishes right now?
# GitHub's machine only. Updates the definitions (at most three tries, a minute apart) and changes nothing else. It never
# fails the job: "not the newest" or "could not be compared" is a result to write down, not a reason to skip the test.
param([Parameter(Mandatory=$true)][string]$Context)
$ErrorActionPreference='Stop'
if([string]$env:GITHUB_ACTIONS -ne 'true'){ throw 'This runs only on a GitHub Actions machine, never on a PC.' }
[Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
$mp=Join-Path $env:ProgramFiles 'Windows Defender\MpCmdRun.exe'
function Get-Newest {
    # Microsoft's own small answer (XML) with the current engine, platform and definitions versions.
    try{
        $r=Invoke-WebRequest -Uri 'https://www.microsoft.com/security/encyclopedia/adlpackages.aspx?action=info' -UseBasicParsing -TimeoutSec 30
        $m=[regex]::Match([string]$r.Content,'<signatures[^>]*>\s*([\d\.]+)\s*</signatures>')
        if($m.Success){ return $m.Groups[1].Value }
        Write-Host ('Microsoft''s answer was not understood: {0}' -f ([string]$r.Content).Substring(0,[math]::Min(200,([string]$r.Content).Length)))
    }catch{ Write-Host ('Microsoft''s newest version could not be read: {0}' -f $_.Exception.Message) }
    return ''
}
$have=''; $newest=''; $text=''
for($try=1;$try -le 3;$try++){
    $e=$ErrorActionPreference; $ErrorActionPreference='Continue'
    $o=@(& $mp -SignatureUpdate 2>&1 | ForEach-Object { [string]$_ }); $code=$LASTEXITCODE
    if($code){ $o+=@(& $mp -SignatureUpdate -MMPC 2>&1 | ForEach-Object { [string]$_ }); $code=$LASTEXITCODE }
    $ErrorActionPreference=$e
    Write-Host ('Update try {0}: exit {1}; {2}' -f $try,$code,(($o | Where-Object { $_.Trim() } | Select-Object -Last 2) -join ' | '))
    Start-Sleep -Seconds 5
    try{ $have=[string](Get-MpComputerStatus).AntivirusSignatureVersion }catch{ Write-Host $_.Exception.Message }
    $newest=Get-Newest
    if($newest -and $have -and [version]$have -ge [version]$newest){ break }
    if($try -lt 3){ Start-Sleep -Seconds 60 }
}
$state=$(if(-not $have){'the machine''s version could not be read'}elseif(-not $newest){'Microsoft''s newest could not be read'}elseif([version]$have -ge [version]$newest){'the newest'}else{'NOT the newest'})
$text=('{0:HH:mm:ss} UTC: machine {1}, Microsoft publishes {2}: {3}' -f [datetime]::UtcNow,$have,$newest,$state)
Write-Host $text
gh api "repos/$env:GITHUB_REPOSITORY/statuses/$env:GITHUB_SHA" -f state=success -f "context=$Context" -f "description=$text" | Out-Null
if($env:GITHUB_STEP_SUMMARY){ Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Encoding UTF8 -Value $text }
exit 0
