#requires -Version 5.1
# One-off, read only (22 Dec 2026): why does YUMRAM.exe built again on this machine differ from the kept one? Neither file
# is started: they are read as bytes, and their code is listed method by method (reflection only) and compared.
param([string]$Kept,[string]$Again,[string]$List)
$ErrorActionPreference='Stop'
function Get-Sha([byte[]]$Bytes){ $s=[Security.Cryptography.SHA256]::Create(); try{ return ([BitConverter]::ToString($s.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant() }finally{ $s.Dispose() } }
if($List){
    # its own process: one line per method, resource and reference of the given program
    [AppDomain]::CurrentDomain.add_ReflectionOnlyAssemblyResolve({ param($s,$e) [Reflection.Assembly]::ReflectionOnlyLoad($e.Name) })
    $a=[Reflection.Assembly]::ReflectionOnlyLoad([IO.File]::ReadAllBytes($List))
    $all=[Reflection.BindingFlags]'Public,NonPublic,Static,Instance,DeclaredOnly'
    foreach($r in $a.GetReferencedAssemblies()){ 'REFERENCE '+$r.FullName }
    foreach($n in $a.GetManifestResourceNames()){ $m=New-Object IO.MemoryStream; $s=$a.GetManifestResourceStream($n); $s.CopyTo($m); 'RESOURCE {0} {1}' -f $n,(Get-Sha $m.ToArray()) }
    foreach($t in $a.GetTypes()){
        $tn=$t.FullName -replace '\{[0-9A-Fa-f-]{36}\}','{ID}'
        foreach($f in $t.GetFields($all)){ 'FIELD {0}.{1}' -f $tn,$f.Name }
        foreach($m in @($t.GetMethods($all))+@($t.GetConstructors($all))){ $b=$m.GetMethodBody(); 'METHOD {0} {1} {2}' -f $tn,$m,$(if($null -eq $b){'none'}else{ $il=$b.GetILAsByteArray(); '{0} bytes {1}' -f $il.Length,(Get-Sha $il) }) }
    }
    return
}
$csc=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
'Machine image {0} {1}' -f $env:ImageOS,$env:ImageVersion
'Compiler csc.exe {0}' -f (Get-Item $csc).VersionInfo.FileVersion
'.NET Framework release {0}' -f (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full').Release
$a=[IO.File]::ReadAllBytes($Kept); $b=[IO.File]::ReadAllBytes($Again)
'kept  {0} bytes {1}' -f $a.Length,(Get-Sha $a)
'again {0} bytes {1}' -f $b.Length,(Get-Sha $b)
$n=[Math]::Min($a.Length,$b.Length); $count=0; $runs=New-Object System.Collections.Generic.List[string]; $from=-1
for($i=0;$i -le $n;$i++){
    if($i -lt $n -and $a[$i] -ne $b[$i]){ $count++; if($from -lt 0){ $from=$i } }
    elseif($from -ge 0){ if($runs.Count -lt 40){ $runs.Add(('{0:x}-{1:x}' -f $from,($i-1))) }; $from=-1 }
}
'bytes that differ at the same place: {0}; first places (hex): {1}' -f $count,($runs -join ' ')
$la=@(powershell -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -List $Kept); if($LASTEXITCODE){ throw 'listing the kept file failed' }
$lb=@(powershell -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -List $Again); if($LASTEXITCODE){ throw 'listing the new file failed' }
'lines: kept {0}, again {1}; methods in the kept file {2}' -f $la.Count,$lb.Count,@($la | Where-Object { $_ -like 'METHOD *' }).Count
$d=@(Compare-Object $la $lb)
'LINES THAT DIFFER: {0}' -f $d.Count
$d | Select-Object -First 40 | ForEach-Object { '{0} {1}' -f $_.SideIndicator,$_.InputObject }
'same order: {0}' -f (($la -join "`n") -ceq ($lb -join "`n"))
'END'
