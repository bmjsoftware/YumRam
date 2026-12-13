#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
Prints a SHA-256 "code fingerprint" of a .NET exe (YUMRAM.exe, YUMRAM-Setup-<version>.exe): every type, field and
method, each method's IL with its tokens resolved to names, and every embedded resource. The .NET Framework compiler
does not build the same bytes twice (a code-signing signature changes them too), but two builds of the same source give
the same fingerprint - so Tools\Test-ReleaseMatchesTag.ps1 can compare a published exe with one built here.
Runs in its own process (one exe per process: two exes with the same assembly name cannot both be loaded).
  -SaveResource <name> -To <file>   writes that resource to a file and leaves it out of the fingerprint
                                    (the installer's embedded YUMRAM.zip, which is checked against the zip itself)
#>
param([Parameter(Mandatory=$true)][string]$Path,[string]$SaveResource,[string]$To)
$ErrorActionPreference='Stop'
$ops=@{}; foreach($f in [Reflection.Emit.OpCodes].GetFields('Public,Static')){ $o=[Reflection.Emit.OpCode]$f.GetValue($null); $ops[([int]$o.Value) -band 0xFFFF]=$o }
[AppDomain]::CurrentDomain.add_ReflectionOnlyAssemblyResolve([ResolveEventHandler]{ param($s,$e) [Reflection.Assembly]::ReflectionOnlyLoad([AppDomain]::CurrentDomain.ApplyPolicy($e.Name)) })
$asm=[Reflection.Assembly]::ReflectionOnlyLoad([IO.File]::ReadAllBytes($Path))
$mod=$asm.ManifestModule
$sha=[Security.Cryptography.SHA256]::Create()
$sb=New-Object Text.StringBuilder
$bf=[Reflection.BindingFlags]'Public,NonPublic,Instance,Static,DeclaredOnly'
foreach($t in @($asm.GetTypes() | Sort-Object FullName)){
    [void]$sb.AppendLine(('T {0} : {1} {2}' -f $t.FullName,$(if($t.BaseType){$t.BaseType.FullName}),$t.Attributes))
    foreach($fd in @($t.GetFields($bf) | Sort-Object Name)){ [void]$sb.AppendLine((' F {0} {1} {2}' -f $fd.FieldType.FullName,$fd.Name,$fd.Attributes)) }
    foreach($m in @(@($t.GetConstructors($bf))+@($t.GetMethods($bf)) | Sort-Object { $_.ToString() })){
        [void]$sb.AppendLine((' M {0} {1}' -f $m.ToString(),$m.Attributes))
        $body=$m.GetMethodBody(); if(-not $body){ continue }
        $il=$body.GetILAsByteArray(); $i=0
        $margs=$null; if($m.IsGenericMethod){ $margs=$m.GetGenericArguments() }
        while($i -lt $il.Length){
            $v=[int]$il[$i]; $i++; if($v -eq 0xFE){ $v=0xFE00 -bor [int]$il[$i]; $i++ }
            $op=$ops[$v]; if($null -eq $op){ throw ('Unknown IL opcode {0:X} in {1}' -f $v,$m) }
            [void]$sb.Append($op.Name)
            switch($op.OperandType.ToString()){
                'InlineNone' {}
                {$_ -in 'ShortInlineBrTarget','ShortInlineI','ShortInlineVar'} { [void]$sb.Append(' '+$il[$i]); $i+=1 }
                'InlineVar' { [void]$sb.Append(' '+[BitConverter]::ToUInt16($il,$i)); $i+=2 }
                {$_ -in 'InlineBrTarget','InlineI','ShortInlineR'} { [void]$sb.Append(' '+[BitConverter]::ToInt32($il,$i)); $i+=4 }
                {$_ -in 'InlineI8','InlineR'} { [void]$sb.Append(' '+[BitConverter]::ToInt64($il,$i)); $i+=8 }
                'InlineString' { [void]$sb.Append(' "'+$mod.ResolveString([BitConverter]::ToInt32($il,$i))+'"'); $i+=4 }
                'InlineSig' { [void]$sb.Append(' sig'); $i+=4 }
                'InlineSwitch' { $n=[BitConverter]::ToInt32($il,$i); $i+=4; for($k=0;$k -lt $n;$k++){ [void]$sb.Append(' '+[BitConverter]::ToInt32($il,$i)); $i+=4 } }
                default {
                    $tok=[BitConverter]::ToInt32($il,$i); $i+=4; $r=$null
                    try{ $r=$mod.ResolveMember($tok,$t.GetGenericArguments(),$margs) }catch{ $r=('?{0:X}' -f $tok) }
                    if($r -is [Reflection.MemberInfo]){ [void]$sb.Append((' {0}::{1}' -f $(if($r.DeclaringType){$r.DeclaringType.FullName}),$r.ToString())) }else{ [void]$sb.Append(' '+[string]$r) }
                }
            }
            [void]$sb.Append(';')
        }
        [void]$sb.AppendLine()
    }
}
foreach($n in @($asm.GetManifestResourceNames() | Sort-Object)){
    $st=$asm.GetManifestResourceStream($n); $ms=New-Object IO.MemoryStream; $st.CopyTo($ms); $st.Dispose()
    if($SaveResource -and $n -eq $SaveResource){ [IO.File]::WriteAllBytes($To,$ms.ToArray()); continue }
    [void]$sb.AppendLine(('R {0} {1}' -f $n,[BitConverter]::ToString($sha.ComputeHash($ms.ToArray()))))
}
foreach($a in @($asm.GetReferencedAssemblies() | Sort-Object FullName)){ [void]$sb.AppendLine('A '+$a.FullName) }
# The compiler names one helper class with a new random GUID on every build; that name is not code.
$txt=[regex]::Replace($sb.ToString(),'<PrivateImplementationDetails>\{[0-9A-Fa-f-]+\}','<PrivateImplementationDetails>')
[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($txt))).Replace('-','')
