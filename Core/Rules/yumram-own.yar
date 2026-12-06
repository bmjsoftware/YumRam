// YUMRAM's own detection rules - part of YUMRAM (GNU GPL v3 or later), (C) 2026 BMJ Software.
// Each rule must be specific enough to never match a normal program: the daily build drops any rule that flags a clean
// Windows file. Add rules for threats YUMRAM users actually meet (cracked-game droppers, hidden miners, fake installers).

rule YUMRAM_CoinMiner_XMRig_Config
{
    meta:
        description = "Hidden XMRig crypto-miner (common in cracked games): miner pool settings built into the file"
        author = "BMJ Software"
    strings:
        $a = "stratum+tcp://" ascii wide
        $b = "donate-level" ascii wide
        $c = "xmrig" ascii wide nocase
        $d = "randomx" ascii wide nocase
    condition:
        filesize < 30MB and $a and $b and $c and $d
}
