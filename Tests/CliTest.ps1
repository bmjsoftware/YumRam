#requires -Version 5.1
# 5.28.4 (GitHub #20): the public command line (App\yumram.cmd -> App\Cli.ps1, contract in Docs\CLI.md).
#  1. Arguments: --help, version, no command, unknown command or option -> fixed exit codes; nothing hangs.
#  2. --json: standard output is exactly one JSON document (schema 1, UTC time); messages go to standard error.
#  3. diagnostics export: dry run writes nothing; the real export is atomic, refuses to overwrite without --overwrite,
#     checks the folder, and replaces the user and PC names.
#  4. reclaim --dry-run uses the real engine with only its two acting calls swapped, and changes nothing.
#  5. With YUMRAM running, "reclaim" is handed to the app: only Quick/Deep from a fresh, well-formed request; busy,
#     result and stale cases.
#  6. Read-only commands never write settings.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
$cmd=Join-Path $repoRoot 'App\yumram.cmd'
$tmp=Join-Path $env:TEMP ('yum-cli-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
function Invoke-Cli {
    # Runs yumram.cmd like a script would: separate standard output and standard error, the exit code, a time limit.
    param([string[]]$CliArgs,[int]$TimeoutSeconds=120)
    $psi=New-Object Diagnostics.ProcessStartInfo
    $psi.FileName=$env:ComSpec
    $psi.Arguments=('/d /c ""{0}" {1}"' -f $cmd,(($CliArgs | ForEach-Object { if($_ -match '\s'){ '"'+$_+'"' }else{ $_ } }) -join ' '))
    $psi.UseShellExecute=$false; $psi.RedirectStandardOutput=$true; $psi.RedirectStandardError=$true; $psi.RedirectStandardInput=$true; $psi.CreateNoWindow=$true
    $psi.StandardOutputEncoding=[Text.Encoding]::UTF8; $psi.StandardErrorEncoding=[Text.Encoding]::UTF8
    $p=[Diagnostics.Process]::Start($psi); $p.StandardInput.Close()   # no input: a command that waited for any would hang here
    $o=$p.StandardOutput.ReadToEndAsync(); $e=$p.StandardError.ReadToEndAsync()
    if(-not $p.WaitForExit($TimeoutSeconds*1000)){ try{ $p.Kill() }catch{}; throw ('yumram {0} did not finish in {1} s.' -f ($CliArgs -join ' '),$TimeoutSeconds) }
    $p.WaitForExit()
    [pscustomobject]@{Code=$p.ExitCode;Out=$o.Result;Err=$e.Result}
}
function Read-CliJson { param($R) try{ return ($R.Out | ConvertFrom-Json) }catch{ throw ('Standard output is not one JSON document: '+$R.Out) } }

try{
    # ---- 1. Arguments and exit codes
    $r=Invoke-Cli @('--help'); Assert-That ($r.Code -eq 0 -and $r.Out -match 'Exit codes' -and $r.Out -match 'reclaim quick\|deep') '--help prints the usage and the exit codes.'
    $r=Invoke-Cli @('version'); Assert-That ($r.Code -eq 0 -and $r.Out -match '^YUMRAM \d+\.\d+\.\d+') ('version: '+$r.Out)
    $r=Invoke-Cli @(); Assert-That ($r.Code -eq 2 -and $r.Err -match 'No command') 'No command: exit 2 with a hint.'
    $r=Invoke-Cli @('frobnicate'); Assert-That ($r.Code -eq 2 -and $r.Err -match 'Unknown command') 'Unknown command: exit 2.'
    $r=Invoke-Cli @('status','--frob'); Assert-That ($r.Code -eq 2 -and $r.Err -match 'Unknown option') 'Unknown option: exit 2.'
    $r=Invoke-Cli @('reclaim','sideways'); Assert-That ($r.Code -eq 2) 'Unknown reclaim mode: exit 2.'
    $r=Invoke-Cli @('reclaim','deep','--timeout','3'); Assert-That ($r.Code -eq 2) 'A timeout outside 5-600 s: exit 2.'
    $r=Invoke-Cli @('diagnostics','export'); Assert-That ($r.Code -eq 2 -and $r.Err -match '--out') 'export without --out: exit 2.'
    'Arguments and exit codes: OK'

    # ---- 2. JSON contract
    $r=Invoke-Cli @('--json','version'); $j=Read-CliJson $r
    Assert-That ($r.Code -eq 0 -and [int]$j.schema -eq 1 -and $j.command -eq 'version' -and [bool]$j.ok -and [int]$j.exitCode -eq 0) 'version --json: schema 1 envelope.'
    Assert-That ([string]$j.generatedUtc -match '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$') ('UTC time in invariant form: '+$j.generatedUtc)
    $r=Invoke-Cli @('frobnicate','--json'); $j=Read-CliJson $r
    Assert-That ($r.Code -eq 2 -and -not [bool]$j.ok -and [int]$j.exitCode -eq 2 -and @($j.messages).Count -eq 1) 'Errors are JSON too with --json.'
    $before=$null; $cfg=Join-Path $repoRoot 'config.json'; if([IO.File]::Exists($cfg)){ $before=[IO.File]::ReadAllText($cfg) }
    $r=Invoke-Cli @('status','--json'); $j=Read-CliJson $r
    Assert-That ($r.Code -in 0,3 -and $null -ne $j.data.memory -and [double]$j.data.memory.totalMB -gt 0 -and $j.data.PSObject.Properties['yumramRunning']) 'status --json: memory and app state.'
    Assert-That ($r.Code -eq 0 -or @($j.unavailable).Count -gt 0) 'A partial status names what was not available.'
    if($null -ne $before){ Assert-That ([IO.File]::ReadAllText($cfg) -eq $before) 'Read-only commands never write settings.' }
    $r=Invoke-Cli @('diagnostics','list','--json'); $j=Read-CliJson $r
    Assert-That ($r.Code -eq 0 -and $j.data.PSObject.Properties['incidents']) 'diagnostics list --json.'
    'JSON contract: OK'

    # ---- 3. Diagnostics export
    $out=Join-Path $tmp 'report.txt'
    $r=Invoke-Cli @('diagnostics','export','--out',$out,'--dry-run','--no-hardware','--json'); $j=Read-CliJson $r
    Assert-That ($r.Code -eq 0 -and -not [bool]$j.data.written -and -not (Test-Path $out) -and [string]$j.data.preview -match 'YUMRAM') 'Dry run: a preview, nothing written.'
    $r=Invoke-Cli @('diagnostics','export','--out',$out,'--no-hardware'); Assert-That ($r.Code -eq 0 -and (Test-Path $out)) 'Export writes the file.'
    $first=[IO.File]::ReadAllText($out)
    $r=Invoke-Cli @('diagnostics','export','--out',$out,'--no-hardware'); Assert-That ($r.Code -eq 2 -and $r.Err -match 'overwrite') 'An existing file is not replaced without --overwrite.'
    $r=Invoke-Cli @('diagnostics','export','--out',$out,'--no-hardware','--overwrite'); Assert-That ($r.Code -eq 0) '--overwrite replaces it.'
    $r=Invoke-Cli @('diagnostics','export','--out',(Join-Path $tmp 'missing\r.txt')); Assert-That ($r.Code -eq 2 -and $r.Err -match 'does not exist') 'A missing folder: exit 2.'
    $r=Invoke-Cli @('diagnostics','export','--out',$tmp); Assert-That ($r.Code -eq 2) 'A folder as --out: exit 2.'
    $r=Invoke-Cli @('diagnostics','export','--out',$out,'--overwrite')   # with the hardware list
    $txt=[IO.File]::ReadAllText($out)
    Assert-That ($r.Code -eq 0 -and $txt -notmatch [regex]::Escape($env:USERNAME) -and $txt -notmatch [regex]::Escape($env:COMPUTERNAME)) 'The report has no user or PC name.'
    Assert-That (@(Get-ChildItem -LiteralPath $tmp -Force -Filter '.yumram-export-*').Count -eq 0) 'No temporary file is left behind.'
    'Diagnostics export: OK'

    # ---- 4. reclaim --dry-run
    $src=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\MemoryReclaim.ps1'))
    $i=$src.IndexOf('function Invoke-YumReclaimProcessPass'); $k=$src.IndexOf("`nfunction ",$i+10); $pass=$src.Substring($i,$k-$i)
    Assert-That ($pass -match '& \$api\.Trim' -and $pass -match '& \$api\.Empty' -and $pass -notmatch 'Invoke-YumReduceWorkingSet|Invoke-YumEmptyWorkingSet|EmptyWorkingSet\(|SetProcessWorkingSetSize') 'The process pass acts only through $api.Trim and $api.Empty (what the dry run swaps).'
    $cli=[IO.File]::ReadAllText((Join-Path $repoRoot 'App\Cli.ps1'))
    Assert-That ($cli -match '\$api\.Trim=' -and $cli -match '\$api\.Empty=' -and $cli -match 'finally\{ \$script:YumReclaimApi=\$real \}') 'The dry run swaps both acting calls and always puts the real ones back.'
    $r=Invoke-Cli @('reclaim','quick','--dry-run','--json'); $j=Read-CliJson $r
    Assert-That ($r.Code -eq 0 -and [bool]$j.data.dryRun -and $j.data.mode -eq 'Quick') 'reclaim quick --dry-run --json.'
    foreach($w in @($j.data.wouldTrim)){ Assert-That ([double]$w.wouldTrimMB -gt 0 -and [int]$w.pid -gt 0) 'Each program the dry run lists has an amount.' }
    'reclaim --dry-run: OK'

    # ---- 5. Hand-over to a running YUMRAM (in this process, with the controller stubbed)
    . (Join-Path $repoRoot 'App\Bootstrap.ps1')
    Initialize-YumConfig; $script:Yum.Config.Logging=$false
    $oldDir=$script:Yum.ConfigDirectory; $script:Yum.ConfigDirectory=$tmp
    $script:Asked=@(); $script:BusyNow=$false
    function Request-YumMemoryReclaim { param([string]$Mode) if($script:BusyNow){ return $false }; $script:Asked+=$Mode; return $true }
    function Test-YumReclaimBusy { return $false }
    $req=Join-Path $tmp 'cli-request.json'; $res=Join-Path $tmp 'cli-result.json'
    function Write-Req { param([string]$Verb='reclaim',[string]$Mode='Quick',[string]$Id=([guid]::NewGuid().ToString('N')),[datetime]$When=[datetime]::UtcNow) [IO.File]::WriteAllText($req,(ConvertTo-Json @{schema=1;id=$Id;verb=$Verb;mode=$Mode;requestedUtc=$When.ToString('yyyy-MM-ddTHH:mm:ssZ',[Globalization.CultureInfo]::InvariantCulture)})); return $Id }
    $script:Yum['CliPending']=$null; $script:Yum.ReclaimResultVersion=5
    [void](Write-Req -Verb 'shred'); Invoke-YumCliRequests
    Assert-That (-not (Test-Path $req) -and $script:Asked.Count -eq 0 -and $null -eq $script:Yum['CliPending']) 'Other actions are never accepted (the request is removed).'
    [void](Write-Req -Mode 'GamePrep'); Invoke-YumCliRequests; Assert-That ($script:Asked.Count -eq 0) 'Only Quick and Deep.'
    [void](Write-Req -When ([datetime]::UtcNow.AddMinutes(-5))); Invoke-YumCliRequests; Assert-That ($script:Asked.Count -eq 0) 'A stale request is ignored.'
    [void](Write-Req -Id 'not-an-id'); Invoke-YumCliRequests; Assert-That ($script:Asked.Count -eq 0) 'A malformed id is ignored.'
    [IO.File]::WriteAllText($req,'{ broken'); Invoke-YumCliRequests; Assert-That (-not (Test-Path $req) -and $script:Asked.Count -eq 0) 'A damaged request is removed, nothing runs.'
    $script:BusyNow=$true; $id=Write-Req; Invoke-YumCliRequests; $o=[IO.File]::ReadAllText($res) | ConvertFrom-Json
    Assert-That ($o.id -eq $id -and $o.status -eq 'busy') 'Busy: answered at once.'
    $script:BusyNow=$false; [IO.File]::Delete($res)
    $id=Write-Req -Mode 'Deep'; Invoke-YumCliRequests
    Assert-That ($script:Asked -join ',' -eq 'Deep' -and $null -ne $script:Yum['CliPending'] -and -not (Test-Path $res)) 'Deep is queued on the app''s own worker.'
    Invoke-YumCliRequests; Assert-That (-not (Test-Path $res)) 'No answer before the worker finished.'
    $script:Yum.LastReclaim=[pscustomobject]@{Success=$true;Summary='Free RAM 1.00 -> 2.00 GB';Before=[pscustomobject]@{AvailableGB=1};After=[pscustomobject]@{AvailableGB=2};Rows=@([pscustomobject]@{Type='Process';Result='Completed'},[pscustomobject]@{Type='Process';Result='Skipped'})}
    $script:Yum.ReclaimResultVersion=6; Invoke-YumCliRequests
    $o=[IO.File]::ReadAllText($res) | ConvertFrom-Json
    Assert-That ($o.id -eq $id -and $o.status -eq 'done' -and [int]$o.programsTrimmed -eq 1 -and [double]$o.availableAfterGB -eq 2 -and $null -eq $script:Yum['CliPending']) 'The result goes back to the command line with its id.'
    $script:Yum.ConfigDirectory=$oldDir
    'Hand-over to the running app: OK'
}
finally{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'CliTest passed'
