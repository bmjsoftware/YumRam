# One-off (GitHub only): builds YUMRAM.exe of three test builds and says which bytes differ. Builds and compares only.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$csc=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
'image {0} {1}; csc {2}' -f $env:ImageOS,$env:ImageVersion,(Get-Item -LiteralPath $csc).VersionInfo.FileVersion
$built=@()
foreach($c in '2fe982e','bba0952','d581b2e'){
    $wt=Join-Path $env:RUNNER_TEMP ('src-'+$c); & git -C $root worktree add -q --detach $wt $c; if($LASTEXITCODE){ throw "worktree $c" }
    $dir=Join-Path $env:RUNNER_TEMP ('out-'+$c); [void](New-Item -ItemType Directory -Path $dir); $out=Join-Path $dir 'YUMRAM.exe'   # the compiler writes this name into the file
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $wt 'Tools\Build-Launcher.ps1') -Out $out | Out-Null
    if($LASTEXITCODE){ throw "build $c" }
    $bytes=[IO.File]::ReadAllBytes($out)
    '{0}: YUMRAM.exe {1} bytes, SHA-256 {2}' -f $c,$bytes.Length,(Get-FileHash -LiteralPath $out -Algorithm SHA256).Hash.ToLowerInvariant()
    $built+=,@($c,$bytes)
}
$a=$built[0][1]; $stamp=[BitConverter]::ToInt32($a,60)+8
'time stamp field: bytes {0} to {1}' -f $stamp,($stamp+3)
foreach($i in 1,2){
    $b=$built[$i][1]; $at=@(); for($k=0;$k -lt [math]::Min($a.Length,$b.Length);$k++){ if($a[$k] -ne $b[$k]){ $at+=$k } }
    '{0} against {1}: same length {2}; {3} byte(s) differ, at: {4}' -f $built[0][0],$built[$i][0],($a.Length -eq $b.Length),$at.Count,(($at | Select-Object -First 40) -join ' ')
}
