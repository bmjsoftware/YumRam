#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.7 (user: "vpn not working ... have to run more test to confirm if defender or if bug silent fails"): not
# Defender. In 5.28.6 the VPN helper read the tunnel service's registry rights with "Get-Acl -LiteralPath", which in
# Windows PowerShell 5.1 says every registry key "does not exist". Every tunnel install failed - after the new config
# was written - and the free VPN's malware-blocking upgrade then had Cloudflare forget the NEW key the tunnel was left
# with, so it never got an answer again. Checks: the rights are read through .NET, a failed install puts the old
# config back, and a free VPN that gets no answer is repaired (new key) by the next Connect.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$helper=Join-Path $repoRoot 'Core\Admin\VpnAdmin.ps1'
$ht=[IO.File]::ReadAllText($helper)

# 1. The rights check works without administrator rights on a real Windows service (it threw before).
$ast=[Management.Automation.Language.Parser]::ParseFile($helper,[ref]$null,[ref]$null)
foreach($fn in 'Invoke-VpnTool','Invoke-VpnSc','Get-VpnSddlProblem','Get-VpnServiceProblem'){
    $f=$ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fn },$true)
    Assert-That ($null -ne $f) ('{0} is in the helper.' -f $fn)
    . ([scriptblock]::Create($f.Extent.Text))
}
$script:VpnSys=[Environment]::SystemDirectory
$script:VpnAdminSids=@('S-1-5-18','S-1-5-32-544','S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
$pr=$null; $err=''
try{ $pr=Get-VpnServiceProblem -Service 'Schedule' -Image '' }catch{ $err=$_.Exception.Message }
Assert-That (-not $err) ('Reading a service''s registry rights does not throw: {0}' -f $err)
Assert-That ([string]$pr -notmatch 'missing|Cannot find path') ('An existing service is found: {0}' -f $pr)
Assert-That ((Get-VpnServiceProblem -Service ('YumNoSuchService'+[guid]::NewGuid().ToString('N').Substring(0,6)) -Image '') -eq 'The tunnel service is missing.') 'A missing service is said plainly.'
$noAcl=@($ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Get-Acl' -and $n.Extent.Text -match '-LiteralPath' -and $n.Extent.Text -match '\$key\b' },$true))
Assert-That ($noAcl.Count -eq 0) 'No "Get-Acl -LiteralPath" on a registry key is left in the helper.'

# 2. A failed install puts the old config back (and stops the service) before reporting the error.
Assert-That ($ht -match '\$old=\$null; \$oldOpt=\$null\s+try\{ if\(\[IO\.File\]::Exists\(\$confPath\) -and -not \(Test-VpnReparse \$confPath\)\)\{ \$old=\[IO\.File\]::ReadAllBytes\(\$confPath\)') 'The old config is kept in memory before an install.'
Assert-That ($ht -match '(?s)catch\{\s*\$o\.Errors\+=\$_\.Exception\.Message\s*if\(\$null -ne \$old\)\{\s*try\{\s*Stop-Service[^\r\n]*\s*Write-VpnFile -Path \$confPath -Bytes \$old' -and $ht -match '\}finally\{ if\(\$null -ne \$old\)\{ \[Array\]::Clear\(\$old') 'On any failure the old config is written back, then the error is reported; the copy is wiped (5.28.8: fault injection in VpnKeyRepairTest).'

# 3. The VPN page: the free VPN that got no answer is repaired by the next Connect, once; then the network is named.
$sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
Assert-That ($sp -match "elseif\(\[bool\]\`$rr\.Off -and \`$\(try\{ \[bool\]\(Test-YumWarpTunnel \`$tt\) \}catch\{ \`$false \}\)\)") 'A free VPN that got no answer gets its own message (never "use the free VPN instead").'
Assert-That ($sp -match "\`$script:Yum\['WarpHealth'\]='NoAnswer'; Set-YumWarpNeedsRepair \`$true; 'The free VPN did not answer, so YUMRAM switched it off to give your internet back\. Press Connect again and YUMRAM repairs it") 'First time: the next Connect repairs it.'
Assert-That ($sp -match "if\(\`$script:Yum\['WarpFixTried'\]\)\{ 'The free VPN still got no answer[^']*may block VPNs") 'After a repair: it says the network may block VPNs (no endless repairs).'
Assert-That ($sp -match "if\(\`$c -and -not \`$State\['WgConnectingNow'\] -and \(Test-YumWarpTunnel \`$t\) -and \(\[string\]\`$script:Yum\['WarpHealth'\] -eq 'NoAnswer' -or \(Test-YumWarpKeyMismatch\) -or \(Test-YumVpnEngineOutdated -Name \(\[string\]\`$t\.Name\)\)\)\)\{ Invoke-YumSecurityAction -State \`$State -Action 'warpfix'; return \}") 'Connect (big button or list) runs the repair instead of the same failing connect.'
Assert-That ($sp -match "\{ \`$_ -in 'warpdns','warpfix' \} \{" -and $sp -match "\`$State\['WarpSwapFix'\]=\(\`$a -eq 'warpfix'\)") 'The repair is the safe swap: new key installed first, Cloudflare forgets the old one only after that.'
Assert-That ($sp -match "if\(\`$ok3\)\{ \`$script:Yum\['WarpHealth'\]=\`$null; \`$script:Yum\['WarpFixTried'\]=\`$true; Set-YumWarpNeedsRepair \`$false \}") 'A repair that worked clears the warning (also the one kept in the settings).'
Assert-That ($sp -match "elseif\(\[string\]\`$script:Yum\['WarpHealth'\] -eq 'NoAnswer'\)\{'The free VPN got no answer last time\. Press Connect and YUMRAM repairs it") 'The big VPN button says what Connect will do.'
# GitHub #52: once the free VPN answers again, a later no-answer can be repaired again.
Assert-That ($sp.Contains("elseif(`$rr -and [bool]`$rr.Connect){ `$script:Yum['VpnAutoFail']=`$null; if(Test-YumWarpTunnel `$tt){ `$script:Yum['WarpFixTried']=`$null; Set-YumWarpNeedsRepair `$false } }")) 'A free VPN that connects and answers clears the one-repair mark.'
'VpnNoAnswerRepairTest passed.'
