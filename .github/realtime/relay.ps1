# One-off (never merged). The job's log goes silent about a minute into the test. This sends every line of the test's own
# result file to the commit's status list as well, so the result can still be read there. It changes nothing in the test.
param([string]$File, [string]$Context)
$ErrorActionPreference = 'Continue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$url = "https://api.github.com/repos/$env:GITHUB_REPOSITORY/statuses/$env:GITHUB_SHA"
$head = @{ Authorization = "Bearer $env:RELAY_TOKEN"; Accept = 'application/vnd.github+json'; 'User-Agent' = 'realtime-relay' }
$sent = 0
$end = (Get-Date).AddMinutes(27)
while ((Get-Date) -lt $end) {
  Start-Sleep 5
  if (-not (Test-Path -LiteralPath $File)) { continue }
  $lines = @(Get-Content -LiteralPath $File -ErrorAction SilentlyContinue)
  while ($sent -lt $lines.Count) {
    $text = [string]$lines[$sent]
    if ($text.Length -gt 140) { $text = $text.Substring(0, 140) }
    $body = @{ state = 'pending'; context = $Context; description = $text } | ConvertTo-Json
    try { Invoke-RestMethod -Method Post -Uri $url -Headers $head -Body ([Text.Encoding]::UTF8.GetBytes($body)) -ContentType 'application/json' | Out-Null; $sent++ }
    catch { break }   # try this line again in 5 seconds
  }
}
