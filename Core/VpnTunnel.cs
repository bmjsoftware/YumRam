// Copyright (C) 2026 BMJ Software
// YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
//
// 5.27.6: YUMRAM's own VPN tunnel (user: "create our own antivirus and vpn and remove whatever we are temporarily
// using", "better than Microsoft's"). No WireGuard app: this file is a small Windows service (YumTunnel.exe, built
// from this source on the PC) that drives WireGuard's own signed kernel driver, wireguard.dll (WireGuardNT, from
// download.wireguard.com, Authenticode-checked) - the same driver the WireGuard app uses - through its documented API
// (api/wireguard.h). What it adds around the driver, all Windows' own APIs:
//   - the tunnel's addresses, routes, interface metric/MTU (IP Helper) and DNS servers (SetInterfaceDnsSettings);
//   - a kill switch in the Windows Filtering Platform: while the tunnel is up nothing leaves the PC except through
//     the tunnel (plus loopback, DHCP, IPv6 neighbour discovery and, if allowed, your own local network); DNS
//     (port 53) only to the tunnel's DNS servers, so lookups cannot leak. Modelled on wireguard-windows' tunnel/firewall
//     rules. 5.28.9 (GitHub #61): the filters are persistent, under keys made from the tunnel's name, so a crashed or
//     killed engine leaves them in place (no leak) and Windows restarts it; a clean stop (Disconnect) removes them.
//   - a status file (handshake, bytes) for YUMRAM's page.
// Windows' built-in VPN client has no WireGuard, no kill switch and no DNS leak blocking.
// C# 5 (the compiler in Windows PowerShell 5.1). Compiles as a library (tests) and as YumTunnel.exe (service).
using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.ServiceProcess;
using System.Text;
using System.Threading;

// 5.28.9 (QA): the build in File Properties too - the same text as Tunnel.EngineBuild (VpnEngineTest checks).
[assembly: System.Reflection.AssemblyFileVersion("5.29.3.2")]
[assembly: System.Reflection.AssemblyInformationalVersion("5.29.3.2")]
[assembly: System.Reflection.AssemblyProduct("YUMRAM VPN engine")]

namespace YumVpn
{
    // ------------------------------------------------------------------ config (wg-quick text)
    public class WgPeer
    {
        public byte[] PublicKey, PresharedKey; public string Endpoint = ""; public int Keepalive;
        public List<KeyValuePair<IPAddress, int>> AllowedIPs = new List<KeyValuePair<IPAddress, int>>();
    }
    public class WgConfig
    {
        public byte[] PrivateKey; public int ListenPort, Mtu;
        public List<KeyValuePair<IPAddress, int>> Addresses = new List<KeyValuePair<IPAddress, int>>();
        public List<IPAddress> Dns = new List<IPAddress>(); public List<string> DnsSearch = new List<string>();
        public List<WgPeer> Peers = new List<WgPeer>();
        public bool FullTunnel4 { get { return HasAllowed(AddressFamily.InterNetwork); } }
        public bool FullTunnel6 { get { return HasAllowed(AddressFamily.InterNetworkV6); } }
        // 5.28.8 (audit): "full" means the peers' AllowedIPs together cover every address of the family - not only an exact
        // /0. A config that splits it (0.0.0.0/1 + 128.0.0.0/1, a common way to win over the normal default route) sends
        // everything through the tunnel too, and got no kill switch.
        bool HasAllowed(AddressFamily f)
        {
            var list = new List<KeyValuePair<byte[], int>>();
            foreach (WgPeer p in Peers) foreach (var a in p.AllowedIPs) if (a.Key.AddressFamily == f) list.Add(new KeyValuePair<byte[], int>(a.Key.GetAddressBytes(), a.Value));
            return list.Count > 0 && Covers(list, new byte[f == AddressFamily.InterNetwork ? 4 : 16], 0);
        }
        static bool Bit(byte[] b, int i) { return (b[i >> 3] & (0x80 >> (i & 7))) != 0; }
        // Whether the prefixes cover the whole range "range/len" (the bits after len are 0): one prefix holds it, or both
        // halves are covered. Stops at the first gap, so it stays quick for any config.
        internal static bool Covers(List<KeyValuePair<byte[], int>> list, byte[] range, int len)
        {
            bool overlaps = false;
            foreach (var p in list)
            {
                int n = Math.Min(p.Value, len); bool same = true;
                for (int i = 0; i < n && same; i++) if (Bit(p.Key, i) != Bit(range, i)) same = false;
                if (!same) continue;
                if (p.Value <= len) return true;
                overlaps = true;
            }
            if (!overlaps || len >= range.Length * 8) return false;
            byte[] right = (byte[])range.Clone(); right[len >> 3] |= (byte)(0x80 >> (len & 7));
            return Covers(list, range, len + 1) && Covers(list, right, len + 1);
        }

        public static KeyValuePair<IPAddress, int> Prefix(string s)
        {
            s = s.Trim(); int slash = s.IndexOf('/'); IPAddress ip = IPAddress.Parse(slash < 0 ? s : s.Substring(0, slash));
            int bits = slash < 0 ? (ip.AddressFamily == AddressFamily.InterNetwork ? 32 : 128) : int.Parse(s.Substring(slash + 1));
            if (bits < 0 || bits > (ip.AddressFamily == AddressFamily.InterNetwork ? 32 : 128)) throw new FormatException("bad prefix " + s);
            return new KeyValuePair<IPAddress, int>(ip, bits);
        }
        static byte[] Key(string s) { byte[] k = Convert.FromBase64String(s.Trim()); if (k.Length != 32) throw new FormatException("a key is not 32 bytes"); return k; }

        public static WgConfig Parse(string text)
        {
            var c = new WgConfig(); WgPeer peer = null; string sec = "";
            foreach (string raw in text.Replace("\r", "").Split('\n'))
            {
                string l = raw; int h = l.IndexOf('#'); if (h >= 0) l = l.Substring(0, h); l = l.Trim(); if (l.Length == 0) continue;
                if (l.StartsWith("[")) { sec = l.Trim('[', ']').Trim().ToLowerInvariant(); if (sec == "peer") { peer = new WgPeer(); c.Peers.Add(peer); } continue; }
                int eq = l.IndexOf('='); if (eq < 0) throw new FormatException("line not understood");
                string k = l.Substring(0, eq).Trim().ToLowerInvariant(), v = l.Substring(eq + 1).Trim();
                if (k == "preup" || k == "postup" || k == "predown" || k == "postdown") throw new FormatException("configs that run commands are not accepted");
                if (sec == "interface")
                {
                    if (k == "privatekey") c.PrivateKey = Key(v);
                    else if (k == "listenport") c.ListenPort = int.Parse(v);
                    else if (k == "mtu") c.Mtu = int.Parse(v);
                    else if (k == "address") foreach (string a in v.Split(',')) { if (a.Trim().Length > 0) c.Addresses.Add(Prefix(a)); }
                    else if (k == "dns") foreach (string a in v.Split(',')) { string t = a.Trim(); if (t.Length == 0) continue; IPAddress ip; if (IPAddress.TryParse(t, out ip)) c.Dns.Add(ip); else c.DnsSearch.Add(t); }
                }
                else if (sec == "peer" && peer != null)
                {
                    if (k == "publickey") peer.PublicKey = Key(v);
                    else if (k == "presharedkey") peer.PresharedKey = Key(v);
                    else if (k == "endpoint") peer.Endpoint = v;
                    else if (k == "persistentkeepalive") peer.Keepalive = v.ToLowerInvariant() == "off" ? 0 : int.Parse(v);
                    else if (k == "allowedips") foreach (string a in v.Split(',')) { if (a.Trim().Length > 0) peer.AllowedIPs.Add(Prefix(a)); }
                }
            }
            if (c.PrivateKey == null) throw new FormatException("no private key");
            if (c.Addresses.Count == 0) throw new FormatException("no Address");
            if (c.Peers.Count == 0) throw new FormatException("no [Peer]");
            foreach (WgPeer p in c.Peers) if (p.PublicKey == null) throw new FormatException("a peer has no public key");
            return c;
        }
    }

    // ------------------------------------------------------------------ native layouts (api/wireguard.h, netioapi.h)
    [StructLayout(LayoutKind.Explicit, Size = 28)]
    public struct SOCKADDR_INET
    {
        [FieldOffset(0)] public ushort Family; [FieldOffset(2)] public ushort PortBE; [FieldOffset(4)] public uint A4;   // sin_addr / sin6_flowinfo
        [FieldOffset(8)] public uint B0; [FieldOffset(12)] public uint B1; [FieldOffset(16)] public uint B2; [FieldOffset(20)] public uint B3; [FieldOffset(24)] public uint ScopeId;
        public static SOCKADDR_INET From(IPAddress ip, int port)
        {
            var s = new SOCKADDR_INET(); byte[] b = ip.GetAddressBytes();
            s.PortBE = (ushort)(((port & 0xFF) << 8) | ((port >> 8) & 0xFF));
            if (ip.AddressFamily == AddressFamily.InterNetwork) { s.Family = 2; s.A4 = BitConverter.ToUInt32(b, 0); }
            else { s.Family = 23; s.B0 = BitConverter.ToUInt32(b, 0); s.B1 = BitConverter.ToUInt32(b, 4); s.B2 = BitConverter.ToUInt32(b, 8); s.B3 = BitConverter.ToUInt32(b, 12); s.ScopeId = (uint)ip.ScopeId; }
            return s;
        }
    }
    [StructLayout(LayoutKind.Sequential, Size = 80)]
    public struct WG_INTERFACE { public uint Flags; public ushort ListenPort; [MarshalAs(UnmanagedType.ByValArray, SizeConst = 32)] public byte[] PrivateKey; [MarshalAs(UnmanagedType.ByValArray, SizeConst = 32)] public byte[] PublicKey; public uint PeersCount; }
    [StructLayout(LayoutKind.Sequential, Size = 136)]
    public struct WG_PEER { public uint Flags; public uint Reserved; [MarshalAs(UnmanagedType.ByValArray, SizeConst = 32)] public byte[] PublicKey; [MarshalAs(UnmanagedType.ByValArray, SizeConst = 32)] public byte[] PresharedKey; public ushort PersistentKeepalive; public SOCKADDR_INET Endpoint; public ulong TxBytes, RxBytes, LastHandshake; public uint AllowedIPsCount; }
    [StructLayout(LayoutKind.Sequential, Size = 24)]
    public struct WG_ALLOWED_IP { public uint A0, A1, A2, A3; public ushort AddressFamily; public byte Cidr; public uint Flags; }

    [StructLayout(LayoutKind.Sequential)]
    public struct MIB_UNICASTIPADDRESS_ROW { public SOCKADDR_INET Address; public ulong InterfaceLuid; public uint InterfaceIndex; public int PrefixOrigin, SuffixOrigin; public uint ValidLifetime, PreferredLifetime; public byte OnLinkPrefixLength, SkipAsSource; public int DadState; public uint ScopeId; public long CreationTimeStamp; }
    [StructLayout(LayoutKind.Sequential)]
    public struct IP_ADDRESS_PREFIX { public SOCKADDR_INET Prefix; public byte PrefixLength; }
    [StructLayout(LayoutKind.Sequential)]
    public struct MIB_IPFORWARD_ROW2 { public ulong InterfaceLuid; public uint InterfaceIndex; public IP_ADDRESS_PREFIX DestinationPrefix; public SOCKADDR_INET NextHop; public byte SitePrefixLength; public uint ValidLifetime, PreferredLifetime, Metric; public int Protocol; public byte Loopback, AutoconfigureAddress, Publish, Immortal; public uint Age; public int Origin; }
    [StructLayout(LayoutKind.Sequential)]
    public struct MIB_IPINTERFACE_ROW
    {
        public ushort Family; public ulong InterfaceLuid; public uint InterfaceIndex, MaxReassemblySize; public ulong InterfaceIdentifier; public uint MinRouterAdvertisementInterval, MaxRouterAdvertisementInterval;
        public byte AdvertisingEnabled, ForwardingEnabled, WeakHostSend, WeakHostReceive, UseAutomaticMetric, UseNeighborUnreachabilityDetection, ManagedAddressConfigurationSupported, OtherStatefulConfigurationSupported, AdvertiseDefaultRoute;
        public int RouterDiscoveryBehavior; public uint DadTransmits, BaseReachableTime, RetransmitTime, PathMtuDiscoveryTimeout; public int LinkLocalAddressBehavior; public uint LinkLocalAddressTimeout;
        [MarshalAs(UnmanagedType.ByValArray, SizeConst = 16)] public uint[] ZoneIndices; public uint SitePrefixLength, Metric, NlMtu;
        public byte Connected, SupportsWakeUpPatterns, SupportsNeighborDiscovery, SupportsRouterDiscovery; public uint ReachableTime; public byte TransmitOffload, ReceiveOffload, DisableDefaultRoutes;
    }

    // ------------------------------------------------------------------ the configuration blob for WireGuardSetConfiguration
    public static class Blob
    {
        public const uint IF_HAS_PRIVATE_KEY = 2, IF_HAS_LISTEN_PORT = 4, IF_REPLACE_PEERS = 8;
        public const uint PEER_HAS_PUBLIC_KEY = 1, PEER_HAS_PRESHARED_KEY = 2, PEER_HAS_KEEPALIVE = 4, PEER_HAS_ENDPOINT = 8, PEER_REPLACE_ALLOWED_IPS = 32;
        public static int SizeOf(WgConfig c) { int n = Marshal.SizeOf(typeof(WG_INTERFACE)); foreach (WgPeer p in c.Peers) n += Marshal.SizeOf(typeof(WG_PEER)) + p.AllowedIPs.Count * Marshal.SizeOf(typeof(WG_ALLOWED_IP)); return n; }
        // endpoints[i] = the resolved endpoint of peer i (or null).
        public static byte[] Build(WgConfig c, IPEndPoint[] endpoints)
        {
            int size = SizeOf(c); IntPtr mem = Marshal.AllocHGlobal(size);
            try
            {
                for (int i = 0; i < size; i++) Marshal.WriteByte(mem, i, 0);
                var itf = new WG_INTERFACE(); itf.Flags = IF_HAS_PRIVATE_KEY | IF_REPLACE_PEERS | (c.ListenPort > 0 ? IF_HAS_LISTEN_PORT : 0); itf.ListenPort = (ushort)c.ListenPort;
                itf.PrivateKey = (byte[])c.PrivateKey.Clone(); itf.PublicKey = new byte[32]; itf.PeersCount = (uint)c.Peers.Count;
                Marshal.StructureToPtr(itf, mem, false); int off = Marshal.SizeOf(typeof(WG_INTERFACE));
                for (int i = 0; i < c.Peers.Count; i++)
                {
                    WgPeer p = c.Peers[i]; var wp = new WG_PEER();
                    wp.Flags = PEER_HAS_PUBLIC_KEY | PEER_REPLACE_ALLOWED_IPS; wp.PublicKey = (byte[])p.PublicKey.Clone(); wp.PresharedKey = new byte[32];
                    if (p.PresharedKey != null) { wp.Flags |= PEER_HAS_PRESHARED_KEY; wp.PresharedKey = (byte[])p.PresharedKey.Clone(); }
                    if (p.Keepalive > 0) { wp.Flags |= PEER_HAS_KEEPALIVE; wp.PersistentKeepalive = (ushort)p.Keepalive; }
                    IPEndPoint ep = endpoints != null && i < endpoints.Length ? endpoints[i] : null;
                    if (ep != null) { wp.Flags |= PEER_HAS_ENDPOINT; wp.Endpoint = SOCKADDR_INET.From(ep.Address, ep.Port); }
                    wp.AllowedIPsCount = (uint)p.AllowedIPs.Count;
                    Marshal.StructureToPtr(wp, mem + off, false); off += Marshal.SizeOf(typeof(WG_PEER));
                    foreach (var a in p.AllowedIPs)
                    {
                        var ai = new WG_ALLOWED_IP(); byte[] b = a.Key.GetAddressBytes(); byte[] b16 = new byte[16]; Array.Copy(b, b16, b.Length);
                        ai.A0 = BitConverter.ToUInt32(b16, 0); ai.A1 = BitConverter.ToUInt32(b16, 4); ai.A2 = BitConverter.ToUInt32(b16, 8); ai.A3 = BitConverter.ToUInt32(b16, 12);
                        ai.AddressFamily = (ushort)(a.Key.AddressFamily == AddressFamily.InterNetwork ? 2 : 23); ai.Cidr = (byte)a.Value;
                        Marshal.StructureToPtr(ai, mem + off, false); off += Marshal.SizeOf(typeof(WG_ALLOWED_IP));
                    }
                }
                var outb = new byte[size]; Marshal.Copy(mem, outb, 0, size);
                return outb;
            }
            finally { for (int i = 0; i < size; i++) Marshal.WriteByte(mem, i, 0); Marshal.FreeHGlobal(mem); }   // keys do not linger
        }
        // 5.28.8: only peer "publicKey"'s endpoint changes (no private key, no peer list or allowed IPs replaced).
        public static byte[] EndpointOnly(byte[] publicKey, IPEndPoint ep)
        {
            int size = Marshal.SizeOf(typeof(WG_INTERFACE)) + Marshal.SizeOf(typeof(WG_PEER)); IntPtr mem = Marshal.AllocHGlobal(size);
            try
            {
                for (int i = 0; i < size; i++) Marshal.WriteByte(mem, i, 0);
                var itf = new WG_INTERFACE(); itf.PrivateKey = new byte[32]; itf.PublicKey = new byte[32]; itf.PeersCount = 1;
                Marshal.StructureToPtr(itf, mem, false);
                var wp = new WG_PEER(); wp.Flags = PEER_HAS_PUBLIC_KEY | PEER_HAS_ENDPOINT; wp.PublicKey = (byte[])publicKey.Clone(); wp.PresharedKey = new byte[32]; wp.Endpoint = SOCKADDR_INET.From(ep.Address, ep.Port);
                Marshal.StructureToPtr(wp, mem + Marshal.SizeOf(typeof(WG_INTERFACE)), false);
                var outb = new byte[size]; Marshal.Copy(mem, outb, 0, size); return outb;
            }
            finally { Marshal.FreeHGlobal(mem); }
        }
        // Self-check of the layouts against wireguard.h / netioapi.h (64-bit).
        public static string Layout()
        {
            return string.Format("if={0} peer={1} aip={2} peer.Endpoint={3} peer.Tx={4} peer.AllowedIPsCount={5} if.PeersCount={6} aip.Cidr={7} aip.Flags={8} uni={9} fwd={10} ipif={11}",
                Marshal.SizeOf(typeof(WG_INTERFACE)), Marshal.SizeOf(typeof(WG_PEER)), Marshal.SizeOf(typeof(WG_ALLOWED_IP)), Marshal.OffsetOf(typeof(WG_PEER), "Endpoint"), Marshal.OffsetOf(typeof(WG_PEER), "TxBytes"),
                Marshal.OffsetOf(typeof(WG_PEER), "AllowedIPsCount"), Marshal.OffsetOf(typeof(WG_INTERFACE), "PeersCount"), Marshal.OffsetOf(typeof(WG_ALLOWED_IP), "Cidr"), Marshal.OffsetOf(typeof(WG_ALLOWED_IP), "Flags"),
                Marshal.SizeOf(typeof(MIB_UNICASTIPADDRESS_ROW)), Marshal.SizeOf(typeof(MIB_IPFORWARD_ROW2)), Marshal.SizeOf(typeof(MIB_IPINTERFACE_ROW))) + " " + Firewall.Sizes();
        }
    }

    // ------------------------------------------------------------------ wireguard.dll
    internal class WgDll
    {
        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern IntPtr LoadLibraryExW(string path, IntPtr file, uint flags);
        [DllImport("kernel32.dll", CharSet = CharSet.Ansi)] static extern IntPtr GetProcAddress(IntPtr mod, string name);
        [UnmanagedFunctionPointer(CallingConvention.Winapi, CharSet = CharSet.Unicode, SetLastError = true)] public delegate IntPtr CreateAdapterFn(string name, string type, ref Guid guid);
        [UnmanagedFunctionPointer(CallingConvention.Winapi, CharSet = CharSet.Unicode, SetLastError = true)] public delegate IntPtr OpenAdapterFn(string name);
        [UnmanagedFunctionPointer(CallingConvention.Winapi)] public delegate void CloseAdapterFn(IntPtr a);
        [UnmanagedFunctionPointer(CallingConvention.Winapi)] public delegate void GetLuidFn(IntPtr a, out ulong luid);
        [UnmanagedFunctionPointer(CallingConvention.Winapi, SetLastError = true)] public delegate bool SetConfigFn(IntPtr a, byte[] cfg, uint bytes);
        [UnmanagedFunctionPointer(CallingConvention.Winapi, SetLastError = true)] public delegate bool GetConfigFn(IntPtr a, IntPtr cfg, ref uint bytes);
        [UnmanagedFunctionPointer(CallingConvention.Winapi, SetLastError = true)] public delegate bool SetStateFn(IntPtr a, int state);
        [UnmanagedFunctionPointer(CallingConvention.Winapi)] public delegate uint VersionFn();
        // 5.28.8: the driver's own messages (handshake sent / retried / send errors) for the tunnel's log.
        [UnmanagedFunctionPointer(CallingConvention.Winapi, CharSet = CharSet.Unicode)] public delegate void LoggerFn(int level, ulong timestamp, [MarshalAs(UnmanagedType.LPWStr)] string message);
        [UnmanagedFunctionPointer(CallingConvention.Winapi)] public delegate void SetLoggerFn(LoggerFn logger);
        [UnmanagedFunctionPointer(CallingConvention.Winapi, SetLastError = true)] public delegate bool SetAdapterLoggingFn(IntPtr a, int state);
        public CreateAdapterFn Create; public OpenAdapterFn Open; public CloseAdapterFn Close; public GetLuidFn Luid; public SetConfigFn SetConfig; public GetConfigFn GetConfig; public SetStateFn SetState; public VersionFn Version;
        public SetLoggerFn SetLogger; public SetAdapterLoggingFn SetAdapterLogging;   // null on a driver without them
        T F<T>(IntPtr m, string n) where T : class { IntPtr p = GetProcAddress(m, n); if (p == IntPtr.Zero) throw new Exception("wireguard.dll has no " + n); return Marshal.GetDelegateForFunctionPointer(p, typeof(T)) as T; }
        T Opt<T>(IntPtr m, string n) where T : class { IntPtr p = GetProcAddress(m, n); return p == IntPtr.Zero ? null : Marshal.GetDelegateForFunctionPointer(p, typeof(T)) as T; }
        public WgDll(string path)
        {
            IntPtr m = LoadLibraryExW(path, IntPtr.Zero, 0x00000100 | 0x00000800);   // LOAD_WITH_ALTERED_SEARCH... : DLL dir + System32 only
            if (m == IntPtr.Zero) throw new Exception("wireguard.dll could not be loaded (" + Marshal.GetLastWin32Error() + ")");
            Create = F<CreateAdapterFn>(m, "WireGuardCreateAdapter"); Open = F<OpenAdapterFn>(m, "WireGuardOpenAdapter"); Close = F<CloseAdapterFn>(m, "WireGuardCloseAdapter");
            Luid = F<GetLuidFn>(m, "WireGuardGetAdapterLUID"); SetConfig = F<SetConfigFn>(m, "WireGuardSetConfiguration"); GetConfig = F<GetConfigFn>(m, "WireGuardGetConfiguration");
            SetState = F<SetStateFn>(m, "WireGuardSetAdapterState"); Version = F<VersionFn>(m, "WireGuardGetRunningDriverVersion");
            SetLogger = Opt<SetLoggerFn>(m, "WireGuardSetLogger"); SetAdapterLogging = Opt<SetAdapterLoggingFn>(m, "WireGuardSetAdapterLogging");
        }
    }

    // ------------------------------------------------------------------ IP Helper: addresses, routes, metric, DNS
    internal static class Net
    {
        [DllImport("iphlpapi.dll")] static extern void InitializeUnicastIpAddressEntry(ref MIB_UNICASTIPADDRESS_ROW row);
        [DllImport("iphlpapi.dll")] static extern int CreateUnicastIpAddressEntry(ref MIB_UNICASTIPADDRESS_ROW row);
        [DllImport("iphlpapi.dll")] static extern void InitializeIpForwardEntry(ref MIB_IPFORWARD_ROW2 row);
        [DllImport("iphlpapi.dll")] static extern int CreateIpForwardEntry2(ref MIB_IPFORWARD_ROW2 row);
        [DllImport("iphlpapi.dll")] static extern void InitializeIpInterfaceEntry(ref MIB_IPINTERFACE_ROW row);
        [DllImport("iphlpapi.dll")] static extern int GetIpInterfaceEntry(ref MIB_IPINTERFACE_ROW row);
        [DllImport("iphlpapi.dll")] static extern int SetIpInterfaceEntry(ref MIB_IPINTERFACE_ROW row);
        [DllImport("iphlpapi.dll")] static extern int ConvertInterfaceLuidToGuid(ref ulong luid, out Guid guid);
        [DllImport("iphlpapi.dll")] static extern int ConvertInterfaceLuidToIndex(ref ulong luid, out uint index);
        [DllImport("iphlpapi.dll", CharSet = CharSet.Unicode)] static extern int ConvertInterfaceAliasToLuid(string alias, out ulong luid);
        // 5.28.9: the LUID of the adapter called "alias" (the tunnel adapter of an engine that runs), or 0.
        public static ulong LuidOfAlias(string alias) { ulong l; try { return ConvertInterfaceAliasToLuid(alias, out l) == 0 ? l : 0; } catch (Exception) { return 0; } }
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct DNS_INTERFACE_SETTINGS { public uint Version; public ulong Flags; public string Domain, NameServer, SearchList; public uint RegistrationEnabled, RegisterAdapterName, EnableLLMNR, QueryAdapterName; public string ProfileNameServer; }
        [DllImport("iphlpapi.dll", CharSet = CharSet.Unicode, EntryPoint = "SetInterfaceDnsSettings")] static extern int SetInterfaceDnsSettings(Guid itf, ref DNS_INTERFACE_SETTINGS s);

        public static void AddAddress(ulong luid, IPAddress ip, int bits)
        {
            var r = new MIB_UNICASTIPADDRESS_ROW(); InitializeUnicastIpAddressEntry(ref r);
            r.InterfaceLuid = luid; r.Address = SOCKADDR_INET.From(ip, 0); r.OnLinkPrefixLength = (byte)bits; r.DadState = 4;   // IpDadStatePreferred
            int e = CreateUnicastIpAddressEntry(ref r); if (e != 0 && e != 5010) throw new Exception("address " + ip + " not set (" + e + ")");   // 5010 = already there
        }
        public static void AddRoute(ulong luid, IPAddress prefix, int bits)
        {
            var r = new MIB_IPFORWARD_ROW2(); InitializeIpForwardEntry(ref r);
            r.InterfaceLuid = luid; r.DestinationPrefix.Prefix = SOCKADDR_INET.From(Masked(prefix, bits), 0); r.DestinationPrefix.PrefixLength = (byte)bits;
            r.NextHop = SOCKADDR_INET.From(prefix.AddressFamily == AddressFamily.InterNetwork ? IPAddress.Any : IPAddress.IPv6Any, 0); r.Metric = 0;
            int e = CreateIpForwardEntry2(ref r); if (e != 0 && e != 5010) throw new Exception("route " + prefix + "/" + bits + " not set (" + e + ")");
        }
        public static IPAddress Masked(IPAddress ip, int bits)
        {
            byte[] b = ip.GetAddressBytes(); for (int i = 0; i < b.Length; i++) { int keep = Math.Max(0, Math.Min(8, bits - i * 8)); b[i] = (byte)(b[i] & (0xFF << (8 - keep))); }
            return new IPAddress(b);
        }
        public static void SetMetricMtu(ulong luid, ushort family, int mtu)
        {
            var r = new MIB_IPINTERFACE_ROW(); InitializeIpInterfaceEntry(ref r); r.Family = family; r.InterfaceLuid = luid;
            if (GetIpInterfaceEntry(ref r) != 0) return;   // family not on this adapter (IPv6 off)
            r.UseAutomaticMetric = 0; r.Metric = 0; r.NlMtu = (uint)(mtu > 0 ? mtu : 1420); r.SitePrefixLength = 0;
            if (family == 23) { r.DadTransmits = 0; r.RouterDiscoveryBehavior = 0; }   // RouterDiscoveryDisabled
            SetIpInterfaceEntry(ref r);
        }
        public static uint Index(ulong luid) { uint i; ConvertInterfaceLuidToIndex(ref luid, out i); return i; }
        // 5.28.9 (A1): an adapter's IPv4 interface metric (uint.MaxValue when unknown) - the repair picks the PC's own adapter.
        public static uint MetricOfIndex(uint index)
        {
            var r = new MIB_IPINTERFACE_ROW(); InitializeIpInterfaceEntry(ref r); r.Family = 2; r.InterfaceIndex = index;
            return GetIpInterfaceEntry(ref r) == 0 ? r.Metric : uint.MaxValue;
        }
        [DllImport("iphlpapi.dll")] static extern int DeleteUnicastIpAddressEntry(ref MIB_UNICASTIPADDRESS_ROW row);
        // 5.28.9 (A1): an address the repaired config no longer has (the new key comes with its own addresses).
        public static void DeleteAddress(ulong luid, IPAddress ip)
        {
            var r = new MIB_UNICASTIPADDRESS_ROW(); InitializeUnicastIpAddressEntry(ref r); r.InterfaceLuid = luid; r.Address = SOCKADDR_INET.From(ip, 0);
            int e = DeleteUnicastIpAddressEntry(ref r); if (e != 0 && e != 1168) throw new Exception("address " + ip + " not removed (" + e + ")");   // 1168 = not there
        }
        public static void SetDns(ulong luid, List<IPAddress> dns, List<string> search)
        {
            if (dns.Count == 0) return; Guid g; if (ConvertInterfaceLuidToGuid(ref luid, out g) != 0) return;
            foreach (bool v6 in new[] { false, true })
            {
                var list = new List<string>(); foreach (IPAddress d in dns) if ((d.AddressFamily == AddressFamily.InterNetworkV6) == v6) list.Add(d.ToString());
                if (list.Count == 0) continue;
                var s = new DNS_INTERFACE_SETTINGS(); s.Version = 1; s.Flags = 0x2 | (v6 ? 0x1UL : 0UL) | (search.Count > 0 ? 0x8UL : 0UL);   // NAMESERVER | IPV6 | SEARCH_LIST
                s.NameServer = string.Join(",", list.ToArray()); s.SearchList = search.Count > 0 ? string.Join(",", search.ToArray()) : null;
                try { int e = SetInterfaceDnsSettings(g, ref s); if (e != 0) Fallback(luid, list, v6); }
                catch (EntryPointNotFoundException) { Fallback(luid, list, v6); }   // Windows 10 before 2004
            }
        }
        static void Fallback(ulong luid, List<string> list, bool v6)
        {
            uint idx = Index(luid);
            for (int i = 0; i < list.Count; i++)
            {
                string a = string.Format("interface {0} {1} dnsservers name={2} address={3}{4} validate=no", v6 ? "ipv6" : "ipv4", i == 0 ? "set" : "add", idx, list[i], i == 0 ? " source=static register=none" : " index=" + (i + 1));
                var p = System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "netsh.exe"), a) { CreateNoWindow = true, UseShellExecute = false });
                if (p != null) p.WaitForExit(10000);
            }
        }
    }

    // ------------------------------------------------------------------ the kill switch (Windows Filtering Platform)
    internal class Firewall : IDisposable
    {
        [StructLayout(LayoutKind.Sequential)] struct DISPLAY { public IntPtr Name, Description; }
        [StructLayout(LayoutKind.Sequential)] struct BLOB { public uint Size; public IntPtr Data; }
        [StructLayout(LayoutKind.Sequential)] struct VALUE { public uint Type; public IntPtr Value; }
        [StructLayout(LayoutKind.Sequential)] struct SESSION { public Guid Key; public DISPLAY Display; public uint Flags, TxnWaitTimeout, ProcessId; public IntPtr Sid, Username; public int KernelMode; }
        [StructLayout(LayoutKind.Sequential)] struct PROVIDER { public Guid Key; public DISPLAY Display; public uint Flags; public BLOB Data; public IntPtr ServiceName; }
        [StructLayout(LayoutKind.Sequential)] struct SUBLAYER { public Guid Key; public DISPLAY Display; public uint Flags; public IntPtr ProviderKey; public BLOB Data; public ushort Weight; }
        [StructLayout(LayoutKind.Sequential)] struct CONDITION { public Guid Field; public uint Match; public VALUE Value; }
        [StructLayout(LayoutKind.Sequential)] struct ACTION { public uint Type; public Guid FilterType; }
        [StructLayout(LayoutKind.Sequential)]
        struct FILTER { public Guid Key; public DISPLAY Display; public uint Flags; public IntPtr ProviderKey; public BLOB Data; public Guid Layer, SubLayer; public VALUE Weight; public uint NumConditions; public IntPtr Conditions; public ACTION Action; public ulong Ctx0, Ctx1; public IntPtr Reserved; public ulong FilterId; public VALUE EffectiveWeight; }

        [DllImport("fwpuclnt.dll")] static extern uint FwpmEngineOpen0(IntPtr server, uint authn, IntPtr auth, ref SESSION s, out IntPtr engine);
        [DllImport("fwpuclnt.dll")] static extern uint FwpmEngineClose0(IntPtr engine);
        [DllImport("fwpuclnt.dll")] static extern uint FwpmTransactionBegin0(IntPtr engine, uint flags);
        [DllImport("fwpuclnt.dll")] static extern uint FwpmTransactionCommit0(IntPtr engine);
        [DllImport("fwpuclnt.dll")] static extern uint FwpmTransactionAbort0(IntPtr engine);
        [DllImport("fwpuclnt.dll")] static extern uint FwpmProviderAdd0(IntPtr engine, ref PROVIDER p, IntPtr sd);
        [DllImport("fwpuclnt.dll")] static extern uint FwpmSubLayerAdd0(IntPtr engine, ref SUBLAYER s, IntPtr sd);
        [DllImport("fwpuclnt.dll")] static extern uint FwpmFilterAdd0(IntPtr engine, ref FILTER f, IntPtr sd, out ulong id);
        [DllImport("fwpuclnt.dll", CharSet = CharSet.Unicode)] static extern uint FwpmGetAppIdFromFileName0(string file, out IntPtr blob);
        [DllImport("fwpuclnt.dll")] static extern void FwpmFreeMemory0(ref IntPtr p);
        // 5.28.9 (GitHub #61): finding and removing this tunnel's persistent filters, sublayer and provider.
        [DllImport("fwpuclnt.dll")] static extern uint FwpmFilterCreateEnumHandle0(IntPtr engine, IntPtr template, out IntPtr handle);
        [DllImport("fwpuclnt.dll")] static extern uint FwpmFilterEnum0(IntPtr engine, IntPtr handle, uint wanted, out IntPtr entries, out uint got);
        [DllImport("fwpuclnt.dll")] static extern uint FwpmFilterDestroyEnumHandle0(IntPtr engine, IntPtr handle);
        [DllImport("fwpuclnt.dll")] static extern uint FwpmFilterDeleteByKey0(IntPtr engine, ref Guid key);
        [DllImport("fwpuclnt.dll")] static extern uint FwpmSubLayerDeleteByKey0(IntPtr engine, ref Guid key);
        [DllImport("fwpuclnt.dll")] static extern uint FwpmProviderDeleteByKey0(IntPtr engine, ref Guid key);
        [DllImport("fwpuclnt.dll")] static extern uint FwpmSubLayerCreateEnumHandle0(IntPtr engine, IntPtr template, out IntPtr handle);
        [DllImport("fwpuclnt.dll")] static extern uint FwpmSubLayerEnum0(IntPtr engine, IntPtr handle, uint wanted, out IntPtr entries, out uint got);
        [DllImport("fwpuclnt.dll")] static extern uint FwpmSubLayerDestroyEnumHandle0(IntPtr engine, IntPtr handle);
        const uint FILTER_NOT_FOUND = 0x80320003, PROVIDER_NOT_FOUND = 0x80320005, SUBLAYER_NOT_FOUND = 0x80320007, ALREADY_EXISTS = 0x80320009;

        static readonly Guid L_CONNECT4 = new Guid("c38d57d1-05a7-4c33-904f-7fbceee60e82"), L_ACCEPT4 = new Guid("e1cd9fe7-f4b5-4273-96c0-592e487b8650");
        static readonly Guid L_CONNECT6 = new Guid("4a72393b-319f-44bc-84c3-ba54dcb3b6b4"), L_ACCEPT6 = new Guid("a3b42c97-9f04-4672-b87e-cee9c483257f");
        static readonly Guid C_LOCAL_IF = new Guid("4cd62a49-59c3-4969-b7f3-bda5d32890a4"), C_REMOTE_ADDR = new Guid("b235ae9a-1d64-49b8-a44c-5ff3d9095045");
        static readonly Guid C_PROTOCOL = new Guid("3971ef2b-623e-4f9a-8cb1-6e79b806b9a7"), C_LOCAL_PORT = new Guid("0c1ba1af-5765-453f-af22-a8f791ac775b");
        static readonly Guid C_REMOTE_PORT = new Guid("c35a604d-d22b-4e1a-91b4-68f674ee674b"), C_APP_ID = new Guid("d78e1e87-8644-4ea5-9437-d809ecefc971");
        static readonly Guid C_FLAGS = new Guid("632ce23b-5167-435c-86d7-e903684aa80c"), C_USER_ID = new Guid("af043a0a-b34d-4f86-979c-c90371af6e66");
        const uint T_UINT8 = 1, T_UINT16 = 2, T_UINT32 = 3, T_UINT64 = 4, T_ARRAY16 = 11, T_BLOB = 12, T_SD = 14, T_V4MASK = 0x100, T_V6MASK = 0x101;
        const uint M_EQUAL = 0, M_FLAGS_ALL = 6, PERMIT = 0x1002, BLOCK = 0x1001;

        internal static string Sizes() { return string.Format("filter={0} cond={1} session={2} sublayer={3} provider={4} filter.SubLayer={5} filter.Flags={6} sublayer.Flags={7} provider.Flags={8} failure={9} scaction={10}", Marshal.SizeOf(typeof(FILTER)), Marshal.SizeOf(typeof(CONDITION)), Marshal.SizeOf(typeof(SESSION)), Marshal.SizeOf(typeof(SUBLAYER)), Marshal.SizeOf(typeof(PROVIDER)),
            Marshal.OffsetOf(typeof(FILTER), "SubLayer"), Marshal.OffsetOf(typeof(FILTER), "Flags"), Marshal.OffsetOf(typeof(SUBLAYER), "Flags"), Marshal.OffsetOf(typeof(PROVIDER), "Flags"), Marshal.SizeOf(typeof(ServiceControl.SERVICE_FAILURE_ACTIONS)), Marshal.SizeOf(typeof(ServiceControl.SC_ACTION))); }
        // 5.28.9 (GitHub #61): one fixed YUMRAM provider; each tunnel's sublayer key comes from its name (KillSwitch), so a
        // restarted engine finds its own leftovers.
        IntPtr engine; readonly Guid provider = KillSwitch.Provider, sublayer; List<IntPtr> mem = new List<IntPtr>(); public int Count, Replaced;
        IntPtr Str(string s) { IntPtr p = Marshal.StringToHGlobalUni(s); mem.Add(p); return p; }
        IntPtr Alloc(int n) { IntPtr p = Marshal.AllocHGlobal(n); mem.Add(p); return p; }
        DISPLAY Disp(string n) { var d = new DISPLAY(); d.Name = Str(n); d.Description = Str("YUMRAM VPN kill switch"); return d; }
        static void Ok(uint e, string what) { if (e != 0) throw new Exception("kill switch: " + what + " failed (0x" + e.ToString("X8") + ")"); }

        CONDITION Cond(Guid field, uint match, uint type, IntPtr value) { var c = new CONDITION(); c.Field = field; c.Match = match; c.Value.Type = type; c.Value.Value = value; return c; }
        IntPtr U64(ulong v) { IntPtr p = Alloc(8); Marshal.WriteInt64(p, (long)v); return p; }
        IntPtr V4Mask(uint addrHost, uint maskHost) { IntPtr p = Alloc(8); Marshal.WriteInt32(p, 0, (int)addrHost); Marshal.WriteInt32(p, 4, (int)maskHost); return p; }

        IntPtr V6(string addr) { IntPtr p = Alloc(17); Marshal.Copy(IPAddress.Parse(addr).GetAddressBytes(), 0, p, 16); Marshal.WriteByte(p, 16, 0); return p; }
        IntPtr V6Mask(string addr, byte prefix) { IntPtr p = V6(addr); Marshal.WriteByte(p, 16, prefix); return p; }

        ulong Add(string name, Guid layer, byte weight, uint action, params CONDITION[] conds) { return AddTo(engine, KillSwitch.FilterFlags(action == PERMIT), name, layer, weight, action, conds); }   // PERSISTENT; CLEAR_ACTION_RIGHT on permits
        // 5.28.9 (CEO + QA): the server rule only - on the dynamic session, never persistent (KillSwitch.ServerPermitFlags).
        ulong AddDynamic(string name, Guid layer, byte weight, uint action, params CONDITION[] conds) { return AddTo(DynamicEngine(), KillSwitch.ServerPermitFlags, name, layer, weight, action, conds); }
        ulong AddTo(IntPtr eng, uint flags, string name, Guid layer, byte weight, uint action, CONDITION[] conds)
        {
            var f = new FILTER(); f.Key = Guid.NewGuid(); f.Display = Disp(name); f.Flags = flags;
            f.ProviderKey = Alloc(16); Marshal.StructureToPtr(provider, f.ProviderKey, false);
            f.Layer = layer; f.SubLayer = sublayer; f.Weight.Type = T_UINT8; f.Weight.Value = (IntPtr)weight; f.Action.Type = action;
            f.NumConditions = (uint)conds.Length;
            if (conds.Length > 0) { int sz = Marshal.SizeOf(typeof(CONDITION)); f.Conditions = Alloc(sz * conds.Length); for (int i = 0; i < conds.Length; i++) Marshal.StructureToPtr(conds[i], f.Conditions + i * sz, false); }
            ulong id; Ok(FwpmFilterAdd0(eng, ref f, IntPtr.Zero, out id), name); Count++;
            return id;
        }
        void Both4(string name, byte w, uint act, params CONDITION[] c) { Add(name + " (out, IPv4)", L_CONNECT4, w, act, c); Add(name + " (in, IPv4)", L_ACCEPT4, w, act, c); }
        void Both6(string name, byte w, uint act, params CONDITION[] c) { Add(name + " (out, IPv6)", L_CONNECT6, w, act, c); Add(name + " (in, IPv6)", L_ACCEPT6, w, act, c); }

        // One kind of ICMPv6 message, code 0. For ICMP Windows puts the type where the local port is and the code where the
        // remote port is (WireGuard's own app reads them there too).
        void Icmp6(string what, Guid layer, int type, params CONDITION[] more)
        {
            var c = new List<CONDITION> { Cond(C_PROTOCOL, M_EQUAL, T_UINT8, (IntPtr)58), Cond(C_LOCAL_PORT, M_EQUAL, T_UINT16, (IntPtr)type), Cond(C_REMOTE_PORT, M_EQUAL, T_UINT16, (IntPtr)0) };
            c.AddRange(more); Add("Permit IPv6 neighbour discovery: " + what, layer, 12, PERMIT, c.ToArray());
        }

        static uint HostOrder(IPAddress ip) { byte[] b = ip.GetAddressBytes(); return (uint)(b[0] << 24 | b[1] << 16 | b[2] << 8 | b[3]); }

        // 5.28.8 (CEO: "needs to be secure"): only when the driver's packets are NOT counted as the tunnel service's (the
        // rule at weight 15 then never matches them and nothing reaches the server - seen as 0 bytes sent), the engine lets
        // UDP through to the server's address AND the one port in use, nothing else: no other port, no other address, no
        // TCP. A port switch moves it; it goes with the service like every filter here.
        // 5.28.9 (TODO 319): and only FROM the tunnel's own UDP port (the one WireGuard listens on). Before, any program
        // bound to the PC's own adapter could send to the server's address and port outside the tunnel. Windows does not let
        // another account bind a port the driver holds, so a normal program never matches.
        // 5.28.9 (CEO + QA, MUST): this rule lives on a second, DYNAMIC session (FWPM_SESSION_FLAG_DYNAMIC) and is never
        // persistent: Windows removes it the moment that handle closes - a clean stop, a crash, a kill or a restart. Only the
        // blocks stay behind, so a PC whose engine died is blocked, never left with a hole to the server. A rule a run of
        // an older engine left (it was persistent) sits in the same sublayer, so RemoveAll and the next start remove it.
        readonly List<ulong> serverPermit = new List<ulong>(); IntPtr dynEngine;
        [DllImport("fwpuclnt.dll")] static extern uint FwpmFilterDeleteById0(IntPtr engine, ulong id);
        IntPtr DynamicEngine() { if (dynEngine == IntPtr.Zero) dynEngine = OpenEngine(true); return dynEngine; }
        public string ServerPermitIds { get { return string.Join(",", serverPermit); } }   // logged, so a capture can be matched to the rule
        public void PermitServerOnly(IPEndPoint ep, int localPort)
        {
            if (localPort <= 0 || localPort > 65535) throw new ArgumentException("the tunnel's own port is not known yet");
            IntPtr dyn = DynamicEngine();
            Ok(FwpmTransactionBegin0(dyn, 0), "transaction");
            try
            {
                foreach (ulong id in serverPermit) Ok(FwpmFilterDeleteById0(dyn, id), "removing the old server rule");
                var fresh = new List<ulong>();   // swapped in only after the commit: an aborted move keeps the old rule and its ids
                var udp = Cond(C_PROTOCOL, M_EQUAL, T_UINT8, (IntPtr)17); var port = Cond(C_REMOTE_PORT, M_EQUAL, T_UINT16, (IntPtr)ep.Port); var own = Cond(C_LOCAL_PORT, M_EQUAL, T_UINT16, (IntPtr)localPort);
                CONDITION addr;
                if (ep.AddressFamily == AddressFamily.InterNetwork) addr = Cond(C_REMOTE_ADDR, M_EQUAL, T_UINT32, (IntPtr)(long)HostOrder(ep.Address));
                else { IntPtr a16 = Alloc(16); Marshal.Copy(ep.Address.GetAddressBytes(), 0, a16, 16); addr = Cond(C_REMOTE_ADDR, M_EQUAL, T_ARRAY16, a16); }
                bool v4 = ep.AddressFamily == AddressFamily.InterNetwork;
                fresh.Add(AddDynamic("Permit the VPN server's address and port (out)", v4 ? L_CONNECT4 : L_CONNECT6, 15, PERMIT, udp, addr, port, own));
                fresh.Add(AddDynamic("Permit the VPN server's address and port (in)", v4 ? L_ACCEPT4 : L_ACCEPT6, 15, PERMIT, udp, addr, port, own));
                Ok(FwpmTransactionCommit0(dyn), "commit");
                serverPermit.Clear(); serverPermit.AddRange(fresh);
            }
            catch { FwpmTransactionAbort0(dyn); throw; }
        }
        public bool ServerOnlyOn { get { return serverPermit.Count > 0; } }

        // 5.28.9 (GitHub #61): a normal (not dynamic) session, so the blocks stay when the engine crashes or is killed.
        // dynamic: the server rule's own session (above) - what it adds goes when it closes.
        static IntPtr OpenEngine() { return OpenEngine(false); }
        static IntPtr OpenEngine(bool dynamic)
        {
            var s = new SESSION(); IntPtr name = Marshal.StringToHGlobalUni(dynamic ? "YUMRAM VPN (server rule)" : "YUMRAM VPN"), desc = Marshal.StringToHGlobalUni("YUMRAM VPN kill switch");
            try
            {
                s.Display.Name = name; s.Display.Description = desc; s.Flags = dynamic ? KillSwitch.SessionDynamic : 0; s.TxnWaitTimeout = 0xFFFFFFFF;
                IntPtr e; Ok(FwpmEngineOpen0(IntPtr.Zero, 10, IntPtr.Zero, ref s, out e), "opening the filtering engine");
                return e;
            }
            finally { Marshal.FreeHGlobal(name); Marshal.FreeHGlobal(desc); }
        }
        // The keys of every filter in one sublayer (all layers). Read before a transaction starts.
        static List<Guid> Ours(IntPtr engine, Guid sublayer)
        {
            var keys = new List<Guid>(); IntPtr h; Ok(FwpmFilterCreateEnumHandle0(engine, IntPtr.Zero, out h), "listing filters");
            try
            {
                int subOff = (int)Marshal.OffsetOf(typeof(FILTER), "SubLayer");
                while (true)
                {
                    IntPtr entries; uint got; Ok(FwpmFilterEnum0(engine, h, 256, out entries, out got), "listing filters");
                    try
                    {
                        for (int i = 0; i < got; i++)
                        {
                            IntPtr f = Marshal.ReadIntPtr(entries, i * IntPtr.Size); if (f == IntPtr.Zero) continue;
                            if ((Guid)Marshal.PtrToStructure(f + subOff, typeof(Guid)) == sublayer) keys.Add((Guid)Marshal.PtrToStructure(f, typeof(Guid)));
                        }
                    }
                    finally { if (entries != IntPtr.Zero) FwpmFreeMemory0(ref entries); }
                    if (got < 256) break;
                }
            }
            finally { FwpmFilterDestroyEnumHandle0(engine, h); }
            return keys;
        }
        // Every sublayer under YUMRAM's provider: its key and the tunnel name kept in its data ("" when the name is not
        // readable or does not give that key - such a sublayer is never attributed to a tunnel).
        static List<KeyValuePair<Guid, string>> OurSublayers(IntPtr engine)
        {
            var list = new List<KeyValuePair<Guid, string>>(); IntPtr h; Ok(FwpmSubLayerCreateEnumHandle0(engine, IntPtr.Zero, out h), "listing sublayers");
            try
            {
                int pkOff = (int)Marshal.OffsetOf(typeof(SUBLAYER), "ProviderKey"), dataOff = (int)Marshal.OffsetOf(typeof(SUBLAYER), "Data");
                while (true)
                {
                    IntPtr entries; uint got; Ok(FwpmSubLayerEnum0(engine, h, 256, out entries, out got), "listing sublayers");
                    try
                    {
                        for (int i = 0; i < got; i++)
                        {
                            IntPtr s = Marshal.ReadIntPtr(entries, i * IntPtr.Size); if (s == IntPtr.Zero) continue;
                            IntPtr pk = Marshal.ReadIntPtr(s, pkOff); if (pk == IntPtr.Zero || (Guid)Marshal.PtrToStructure(pk, typeof(Guid)) != KillSwitch.Provider) continue;
                            Guid key = (Guid)Marshal.PtrToStructure(s, typeof(Guid)); string nm = "";
                            var b = (BLOB)Marshal.PtrToStructure(s + dataOff, typeof(BLOB));
                            if (b.Data != IntPtr.Zero && b.Size >= 2 && b.Size <= 64 && b.Size % 2 == 0) nm = Marshal.PtrToStringUni(b.Data, (int)b.Size / 2);
                            if (!KillSwitch.ValidName(nm) || KillSwitch.SublayerKey(nm) != key) nm = "";
                            list.Add(new KeyValuePair<Guid, string>(key, nm));
                        }
                    }
                    finally { if (entries != IntPtr.Zero) FwpmFreeMemory0(ref entries); }
                    if (got < 256) break;
                }
            }
            finally { FwpmSubLayerDestroyEnumHandle0(engine, h); }
            return list;
        }
        // Inside a transaction: one sublayer's filters, then the sublayer. "Not found" is fine. A sublayer that cannot go
        // is left (empty, it blocks nothing) - the filters going is what gives the internet back.
        static int DeleteOurs(IntPtr engine, List<Guid> keys, Guid sublayer)
        {
            int n = 0;
            foreach (Guid k in keys) { Guid key = k; uint e = FwpmFilterDeleteByKey0(engine, ref key); if (e == 0) n++; else if (e != FILTER_NOT_FOUND) Ok(e, "removing a filter"); }
            Guid s = sublayer; FwpmSubLayerDeleteByKey0(engine, ref s);
            return n;
        }
        static void DropProvider(IntPtr engine) { Guid p = KillSwitch.Provider; FwpmProviderDeleteByKey0(engine, ref p); }   // only when no YUMRAM sublayer is left
        static int Remove(IntPtr engine, Guid sublayer)
        {
            List<Guid> keys = Ours(engine, sublayer); int others = 1;
            try { others = 0; foreach (var s in OurSublayers(engine)) if (s.Key != sublayer) others++; } catch (Exception) { others = 1; }
            Ok(FwpmTransactionBegin0(engine, 0), "transaction");
            int done;
            try { done = DeleteOurs(engine, keys, sublayer); if (others == 0) DropProvider(engine); Ok(FwpmTransactionCommit0(engine), "commit"); }
            catch { FwpmTransactionAbort0(engine); throw; }
            // Filters added between the listing and the transaction (a run still starting) would survive it: counted again.
            int left = Ours(engine, sublayer).Count; if (left != 0) throw new Exception(left + " filters were added meanwhile and are still there");
            return done;
        }
        // 5.28.9 (GitHub #61): removes tunnel "name"'s kill switch (its filters and sublayer; YUMRAM's provider only when no
        // other tunnel's sublayer is left) and nothing else. Used by a clean stop and by "--unblock <name>". Returns how
        // many filters went.
        public static int RemoveAll(string name)
        {
            IntPtr e = OpenEngine();
            try { return Remove(e, KillSwitch.SublayerKey(name)); }
            finally { FwpmEngineClose0(e); }
        }
        // How many filters tunnel "name" has now; -1 when that cannot be read.
        public static int CountOurs(string name)
        {
            try { IntPtr e = OpenEngine(); try { return Ours(e, KillSwitch.SublayerKey(name)).Count; } finally { FwpmEngineClose0(e); } }
            catch (Exception) { return -1; }
        }
        // 5.28.9 (GitHub #61): the YumTunnelUnblock service's only job. Every YUMRAM sublayer whose tunnel service is
        // STOPPED (or gone) loses its filters and itself, one tunnel at a time under that tunnel's lock (state read, then
        // one transaction); any other state counts as running and is never touched, nor anything outside YUMRAM's
        // provider. removed(name) runs after a tunnel's filters are gone (its marker then goes). The provider goes when no
        // YUMRAM sublayer is left. busy = a tunnel's lock was held too long (that tunnel was left as it is).
        public static int RemoveStopped(Func<string, bool> serviceStopped, Action<string> log, Action<string> removed, out bool busy)
        {
            busy = false; IntPtr e = OpenEngine(); int n = 0;
            try
            {
                var subs = OurSublayers(e); int left = 0;
                log(subs.Count + " YUMRAM sublayer(s) found");
                foreach (var s in subs)
                {
                    if (s.Value.Length == 0) { log("a YUMRAM sublayer without a readable tunnel name was left alone"); left++; continue; }
                    using (var lk = WfpLock.Take(s.Value, WfpLock.WaitMs))
                    {
                        if (lk.State == WfpLock.Busy) { log(s.Value + ": " + lk.Note + " - left alone"); busy = true; left++; continue; }
                        if (lk.State == WfpLock.Untrusted) log(s.Value + ": " + lk.Note + " - going on without it");
                        if (!serviceStopped(s.Value)) { log(s.Value + ": its service is not stopped - left alone"); left++; continue; }
                        try
                        {
                            List<Guid> keys = Ours(e, s.Key);
                            Ok(FwpmTransactionBegin0(e, 0), "transaction");
                            int d;
                            try { d = DeleteOurs(e, keys, s.Key); Ok(FwpmTransactionCommit0(e), "commit"); }
                            catch { FwpmTransactionAbort0(e); throw; }
                            int still = Ours(e, s.Key).Count; if (still != 0) throw new Exception(still + " filters were added meanwhile");
                            n += d; log(s.Value + ": its service is stopped - removed " + d + " filters and the sublayer");
                            removed(s.Value);
                        }
                        catch (Exception ex) { log(s.Value + ": could not be removed - " + ex.Message); left++; }
                    }
                }
                if (left == 0) { DropProvider(e); log("no YUMRAM sublayer left - the YUMRAM provider was removed"); }
            }
            finally { FwpmEngineClose0(e); }
            return n;
        }
        // serviceSid: the tunnel service's own SID, when its token holds it - the service permits then need program AND
        // service (a copy of YumTunnel.exe started by someone else matches neither). null = by program only.
        public readonly bool BySid;
        public Firewall(string tunnel, ulong luid, string exePath, string serviceSid, List<IPAddress> dns, bool allowLan)
        {
            sublayer = KillSwitch.SublayerKey(tunnel);
            engine = OpenEngine();
            List<Guid> old;
            try { old = Ours(engine, sublayer); Ok(FwpmTransactionBegin0(engine, 0), "transaction"); } catch { Close(); throw; }
            try
            {
                // What a crashed run (or --block) left is replaced in the same transaction: the PC is never without the kill switch.
                Replaced = DeleteOurs(engine, old, sublayer);
                var p = new PROVIDER(); p.Key = provider; p.Display = Disp("YUMRAM"); p.Flags = KillSwitch.ProviderFlags;
                uint ep = FwpmProviderAdd0(engine, ref p, IntPtr.Zero); if (ep != ALREADY_EXISTS) Ok(ep, "provider");
                // The sublayer's data is the tunnel's name, so YumTunnelUnblock can tell whose it is (checked against the key).
                var sl = new SUBLAYER(); sl.Key = sublayer; sl.Display = Disp("YUMRAM VPN filters (" + tunnel + ")"); sl.Flags = KillSwitch.SublayerFlags; sl.ProviderKey = Alloc(16); Marshal.StructureToPtr(provider, sl.ProviderKey, false); sl.Weight = 0xFFFF;
                byte[] nb = Encoding.Unicode.GetBytes(tunnel); sl.Data.Size = (uint)nb.Length; sl.Data.Data = Alloc(nb.Length); Marshal.Copy(nb, 0, sl.Data.Data, nb.Length);
                uint es = FwpmSubLayerAdd0(engine, ref sl, IntPtr.Zero); if (es != ALREADY_EXISTS) Ok(es, "sublayer");

                // 15: the tunnel service itself (the driver's encrypted UDP to the server goes out under this process).
                IntPtr app; Ok(FwpmGetAppIdFromFileName0(exePath, out app), "app id");
                try
                {
                    var b = (BLOB)Marshal.PtrToStructure(app, typeof(BLOB)); IntPtr copy = Alloc(16 + (int)b.Size); byte[] data = new byte[b.Size]; Marshal.Copy(b.Data, data, 0, data.Length);
                    Marshal.Copy(data, 0, copy + 16, data.Length); Marshal.WriteInt32(copy, 0, (int)b.Size); Marshal.WriteIntPtr(copy, 8, copy + 16);
                    var c = Cond(C_APP_ID, M_EQUAL, T_BLOB, copy);
                    if (serviceSid != null)
                    {
                        var rsd = new System.Security.AccessControl.RawSecurityDescriptor(KillSwitch.ServiceSddl(serviceSid)); byte[] sd = new byte[rsd.BinaryLength]; rsd.GetBinaryForm(sd, 0); BySid = true;
                        IntPtr sdb = Alloc(16 + sd.Length); Marshal.Copy(sd, 0, sdb + 16, sd.Length); Marshal.WriteInt32(sdb, 0, sd.Length); Marshal.WriteIntPtr(sdb, (int)Marshal.OffsetOf(typeof(BLOB), "Data"), sdb + 16);
                        var u = Cond(C_USER_ID, M_EQUAL, T_SD, sdb);
                        Both4("Permit the YUMRAM tunnel service", 15, PERMIT, c, u); Both6("Permit the YUMRAM tunnel service", 15, PERMIT, c, u);
                    }
                    else { Both4("Permit the YUMRAM tunnel service", 15, PERMIT, c); Both6("Permit the YUMRAM tunnel service", 15, PERMIT, c); }
                }
                finally { FwpmFreeMemory0(ref app); }
                // 15/14: DNS only to the tunnel's DNS servers (no leaks through Windows asking every adapter). The weight-14
                // block of every other port-53 connection outranks "Permit the tunnel" (12), so DNS inside the tunnel needs
                // this permit. 5.28.9: it is DNS (port 53) inside the tunnel only - it was the address alone, so a program
                // bound to the PC's own adapter could reach these addresses on any port outside the tunnel. No adapter yet
                // (--block): no DNS permit at all.
                if (luid != 0)
                    foreach (IPAddress d in dns)
                    {
                        var dnsPort = Cond(C_REMOTE_PORT, M_EQUAL, T_UINT16, (IntPtr)53); var inTunnel = Cond(C_LOCAL_IF, M_EQUAL, T_UINT64, U64(luid));
                        if (d.AddressFamily == AddressFamily.InterNetwork) Both4("Permit DNS to the tunnel's server", 15, PERMIT, Cond(C_REMOTE_ADDR, M_EQUAL, T_UINT32, (IntPtr)(long)HostOrder(d)), dnsPort, inTunnel);
                        else { IntPtr a16 = Alloc(16); Marshal.Copy(d.GetAddressBytes(), 0, a16, 16); Both6("Permit DNS to the tunnel's server", 15, PERMIT, Cond(C_REMOTE_ADDR, M_EQUAL, T_ARRAY16, a16), dnsPort, inTunnel); }
                    }
                foreach (byte proto in new byte[] { 17, 6 })
                {
                    var cp = Cond(C_PROTOCOL, M_EQUAL, T_UINT8, (IntPtr)proto); var c53 = Cond(C_REMOTE_PORT, M_EQUAL, T_UINT16, (IntPtr)53);
                    Add("Block other DNS (out, IPv4)", L_CONNECT4, 14, BLOCK, cp, c53); Add("Block other DNS (out, IPv6)", L_CONNECT6, 14, BLOCK, cp, c53);
                }
                // 13: loopback.  12: the tunnel, DHCP, IPv6 neighbour discovery, optionally the local network.
                var lo = Cond(C_FLAGS, M_FLAGS_ALL, T_UINT32, (IntPtr)1); Both4("Permit loopback", 13, PERMIT, lo); Both6("Permit loopback", 13, PERMIT, lo);
                if (luid != 0) { var tun = Cond(C_LOCAL_IF, M_EQUAL, T_UINT64, U64(luid)); Both4("Permit the tunnel", 12, PERMIT, tun); Both6("Permit the tunnel", 12, PERMIT, tun); }   // --block: only when the adapter is there
                var udp = Cond(C_PROTOCOL, M_EQUAL, T_UINT8, (IntPtr)17);
                Add("Permit DHCP (out, IPv4)", L_CONNECT4, 12, PERMIT, udp, Cond(C_LOCAL_PORT, M_EQUAL, T_UINT16, (IntPtr)68), Cond(C_REMOTE_PORT, M_EQUAL, T_UINT16, (IntPtr)67));
                Add("Permit DHCP (in, IPv4)", L_ACCEPT4, 12, PERMIT, udp, Cond(C_LOCAL_PORT, M_EQUAL, T_UINT16, (IntPtr)68), Cond(C_REMOTE_PORT, M_EQUAL, T_UINT16, (IntPtr)67));
                Add("Permit DHCPv6 (out)", L_CONNECT6, 12, PERMIT, udp, Cond(C_LOCAL_PORT, M_EQUAL, T_UINT16, (IntPtr)546), Cond(C_REMOTE_PORT, M_EQUAL, T_UINT16, (IntPtr)547));
                Add("Permit DHCPv6 (in)", L_ACCEPT6, 12, PERMIT, udp, Cond(C_LOCAL_PORT, M_EQUAL, T_UINT16, (IntPtr)546), Cond(C_REMOTE_PORT, M_EQUAL, T_UINT16, (IntPtr)547));
                // 5.29.3 (D-044): only the five kinds of messages IPv6 needs to find its router and neighbours, as in WireGuard's
                // own app. It was every ICMPv6 message, so an IPv6 ping went past the VPN and showed the PC's own IPv6 address.
                var nearby = Cond(C_REMOTE_ADDR, M_EQUAL, T_V6MASK, V6Mask("fe80::", 10));
                Icmp6("ask for a router (out)", L_CONNECT6, 133, Cond(C_REMOTE_ADDR, M_EQUAL, T_ARRAY16, V6("ff02::2")));
                Icmp6("a router answers (in)", L_ACCEPT6, 134, nearby);
                Icmp6("ask for a neighbour (out)", L_CONNECT6, 135); Icmp6("ask for a neighbour (in)", L_ACCEPT6, 135);
                Icmp6("a neighbour answers (out)", L_CONNECT6, 136); Icmp6("a neighbour answers (in)", L_ACCEPT6, 136);
                Icmp6("a router names a better way (in)", L_ACCEPT6, 137, nearby);
                if (allowLan)
                    foreach (var m in new[] { new uint[] { 0x0A000000, 0xFF000000 }, new uint[] { 0xAC100000, 0xFFF00000 }, new uint[] { 0xC0A80000, 0xFFFF0000 }, new uint[] { 0xA9FE0000, 0xFFFF0000 }, new uint[] { 0xE0000000, 0xF0000000 } })
                        Both4("Permit your local network", 12, PERMIT, Cond(C_REMOTE_ADDR, M_EQUAL, T_V4MASK, V4Mask(m[0], m[1])));
                // 0: everything else is blocked.
                Both4("Block everything else", 0, BLOCK); Both6("Block everything else", 0, BLOCK);
                Ok(FwpmTransactionCommit0(engine), "commit");
            }
            catch { FwpmTransactionAbort0(engine); Close(); throw; }
        }
        // --block: the filters stay (persistent) when the engine handle closes.
        public void Keep() { Close(); }
        void Close()
        {
            CloseDynamic();
            if (engine != IntPtr.Zero) { FwpmEngineClose0(engine); engine = IntPtr.Zero; }
            foreach (IntPtr p in mem) Marshal.FreeHGlobal(p); mem.Clear();
        }
        // The server rule goes with its session (it is never persistent).
        void CloseDynamic() { if (dynEngine != IntPtr.Zero) { FwpmEngineClose0(dynEngine); dynEngine = IntPtr.Zero; } serverPermit.Clear(); }
        // Clean stop: the server rule goes first (its session closes), then every filter of this tunnel (persistent filters
        // do not go with the session), then the engine closes.
        public void Dispose()
        {
            try { CloseDynamic(); if (engine != IntPtr.Zero) Remove(engine, sublayer); }
            finally { Close(); }
        }
    }

    // ------------------------------------------------------------------ 5.28.9 (GitHub #61): kill switch keys and flags
    public static class KillSwitch
    {
        public const uint FilterPersistent = 1, ClearActionRight = 8, ProviderFlags = 1, SublayerFlags = 1;   // FWPM_*_FLAG_PERSISTENT
        public static uint FilterFlags(bool permit) { return FilterPersistent | (permit ? ClearActionRight : 0u); }
        // 5.28.9 (CEO + QA): the fallback server rule is NOT persistent and sits on a dynamic session (FWPM_SESSION_FLAG_DYNAMIC).
        public const uint SessionDynamic = 1;
        public static uint ServerPermitFlags { get { return ClearActionRight; } }
        public static readonly Guid Provider = new Guid("e5d5446e-3811-49a0-a680-3d2a6d9918f5");   // one fixed YUMRAM provider for every tunnel
        public static Guid SublayerKey(string name) { return NameGuid("YUMRAM VPN sublayer|" + name); }
        static Guid NameGuid(string s)
        {
            using (var sha = System.Security.Cryptography.SHA256.Create())
            {
                byte[] h = sha.ComputeHash(Encoding.UTF8.GetBytes(s)); byte[] g = new byte[16]; Array.Copy(h, g, 16);
                g[7] = (byte)((g[7] & 0x0F) | 0x50); g[8] = (byte)((g[8] & 0x3F) | 0x80);   // a name-based GUID
                return new Guid(g);
            }
        }
        // The same names VpnAdmin.ps1 allows (Test-VpnTunnelName).
        public static bool ValidName(string name) { return name != null && System.Text.RegularExpressions.Regex.IsMatch(name, @"\A[A-Za-z0-9_=+.-]{1,32}\z"); }
        // A service's own SID (NT SERVICE\<name>): S-1-5-80 and the SHA-1 of the upper-case name, as Windows makes it.
        public static string ServiceSid(string service)
        {
            using (var sha = System.Security.Cryptography.SHA1.Create())
            {
                byte[] h = sha.ComputeHash(Encoding.Unicode.GetBytes(service.ToUpperInvariant())); var sb = new StringBuilder("S-1-5-80");
                for (int i = 0; i < 5; i++) sb.Append("-").Append(BitConverter.ToUInt32(h, i * 4));
                return sb.ToString();
            }
        }
        // Who the service permits match (FWPM_CONDITION_ALE_USER_ID): only a process whose token holds that service SID.
        public static string ServiceSddl(string sid) { return "O:SYG:SYD:(A;;CC;;;" + sid + ")"; }   // CC = FWP_ACTRL_MATCH_FILTER
    }

    // 5.28.9 (GitHub #61): one lock per tunnel (Global\YUMRAM-VPN-WFP-<name>) around every change to its kill switch - the
    // engine's setup and clean stop, --block, --unblock, --boot-cleanup and YumTunnelUnblock - so a check and the change
    // after it never interleave. Only SYSTEM and administrators may use it. A lock someone else made first (other owner or
    // other rights) is never trusted or waited on: the caller goes on without it and logs that. Never waits for ever.
    public static class WfpLock
    {
        public const int WaitMs = 10000, Held = 0, Busy = 1, Untrusted = 2;
        public const string Sddl = "O:BAD:P(A;;GA;;;SY)(A;;GA;;;BA)";
        public static string NameOf(string tunnel) { return @"Global\YUMRAM-VPN-WFP-" + tunnel; }
        public sealed class Lock : IDisposable
        {
            Mutex m; public readonly int State; public readonly string Note;
            internal Lock(Mutex m, int state, string note) { this.m = m; State = state; Note = note; }
            public void Dispose() { if (m != null) { if (State == Held) { try { m.ReleaseMutex(); } catch (Exception) { } } m.Dispose(); m = null; } }
        }
        // Owner SYSTEM or Administrators, and no one else in the rights.
        public static bool Trusted(string sddl)
        {
            try
            {
                var sd = new System.Security.AccessControl.RawSecurityDescriptor(sddl);
                string sy = "S-1-5-18", ba = "S-1-5-32-544";
                if (sd.Owner == null || (sd.Owner.Value != sy && sd.Owner.Value != ba) || sd.DiscretionaryAcl == null) return false;
                foreach (var ace in sd.DiscretionaryAcl)
                {
                    var k = ace as System.Security.AccessControl.KnownAce; if (k == null) return false;
                    if (k.SecurityIdentifier.Value != sy && k.SecurityIdentifier.Value != ba) return false;
                }
                return true;
            }
            catch (Exception) { return false; }
        }
        public static Lock Take(string tunnel, int timeoutMs)
        {
            Mutex m;
            try
            {
                var sec = new System.Security.AccessControl.MutexSecurity(); sec.SetSecurityDescriptorSddlForm(Sddl);
                bool created; m = new Mutex(false, NameOf(tunnel), out created, sec);
                if (!created)
                {
                    string have = m.GetAccessControl().GetSecurityDescriptorSddlForm(System.Security.AccessControl.AccessControlSections.Owner | System.Security.AccessControl.AccessControlSections.Access);
                    if (!Trusted(have)) { m.Dispose(); return new Lock(null, Untrusted, "the lock " + NameOf(tunnel) + " was made by someone else (" + have + ") - not used"); }
                }
            }
            catch (Exception e) { return new Lock(null, Untrusted, "the lock " + NameOf(tunnel) + " could not be opened safely (" + e.Message + ") - not used"); }
            bool got;
            try { got = m.WaitOne(timeoutMs); } catch (AbandonedMutexException) { got = true; }   // its holder ended: the lock is ours now
            if (!got) { m.Dispose(); return new Lock(null, Busy, "busy: another YUMRAM step held the lock for " + (timeoutMs / 1000) + " s"); }
            return new Lock(m, Held, "held");
        }
    }
    // ------------------------------------------------------------------ 5.28.9 (GitHub #61): the service's own settings
    // The engine (LocalSystem) sets its own service: while the kill switch is on it restarts after a crash (2 s, 5 s, 15 s)
    // and is set to start with Windows; a clean stop sets it back to start on demand. Only crashes are restarted
    // (no FailureActionsOnNonCrashFailures), so the engine's own stop after "no answer" stays a stop.
    public static class ServiceControl
    {
        [StructLayout(LayoutKind.Sequential)] public struct SC_ACTION { public int Type; public uint Delay; }
        [StructLayout(LayoutKind.Sequential)] public struct SERVICE_FAILURE_ACTIONS { public uint ResetPeriod; public IntPtr RebootMsg, Command; public uint Count; public IntPtr Actions; }
        [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern IntPtr OpenSCManagerW(string machine, string database, uint access);
        [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern IntPtr OpenServiceW(IntPtr scm, string name, uint access);
        [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool ChangeServiceConfigW(IntPtr svc, uint type, uint start, uint error, string path, string group, IntPtr tag, string deps, string user, string password, string display);
        [DllImport("advapi32.dll", SetLastError = true)] static extern bool ChangeServiceConfig2W(IntPtr svc, uint level, ref SERVICE_FAILURE_ACTIONS info);
        [DllImport("advapi32.dll", SetLastError = true)] static extern bool QueryServiceConfigW(IntPtr svc, IntPtr buffer, uint size, out uint needed);
        [DllImport("advapi32.dll")] static extern bool CloseServiceHandle(IntPtr h);
        const uint NO_CHANGE = 0xFFFFFFFF, SC_MANAGER_CONNECT = 1, QUERY_CONFIG = 1, CHANGE_CONFIG = 2, START = 0x10, CONFIG_FAILURE_ACTIONS = 2;
        public const uint Auto = 2, Demand = 3, ResetSeconds = 86400;
        public static readonly uint[] RestartDelaysMs = { 2000, 5000, 15000 };

        static IntPtr Open(string service, uint access, out IntPtr scm)
        {
            scm = OpenSCManagerW(null, null, SC_MANAGER_CONNECT);
            if (scm == IntPtr.Zero) throw new Exception("the service manager could not be opened (" + Marshal.GetLastWin32Error() + ")");
            IntPtr h = OpenServiceW(scm, service, access);
            if (h == IntPtr.Zero) { int e = Marshal.GetLastWin32Error(); CloseServiceHandle(scm); scm = IntPtr.Zero; throw new Exception("the service could not be opened (" + e + ")"); }
            return h;
        }
        public static void SetStart(string service, uint start)
        {
            IntPtr scm; IntPtr h = Open(service, CHANGE_CONFIG | QUERY_CONFIG, out scm);
            try { if (!ChangeServiceConfigW(h, NO_CHANGE, start, NO_CHANGE, null, null, IntPtr.Zero, null, null, null, null)) throw new Exception("the start type was not changed (" + Marshal.GetLastWin32Error() + ")"); }
            finally { CloseServiceHandle(h); CloseServiceHandle(scm); }
        }
        public static void SetRestarts(string service)
        {
            IntPtr scm; IntPtr h = Open(service, CHANGE_CONFIG | QUERY_CONFIG | START, out scm);   // SERVICE_START: needed for restart actions
            int sz = Marshal.SizeOf(typeof(SC_ACTION)); IntPtr acts = Marshal.AllocHGlobal(sz * RestartDelaysMs.Length);
            try
            {
                for (int i = 0; i < RestartDelaysMs.Length; i++) { var a = new SC_ACTION(); a.Type = 1; a.Delay = RestartDelaysMs[i]; Marshal.StructureToPtr(a, acts + i * sz, false); }   // SC_ACTION_RESTART
                var fa = new SERVICE_FAILURE_ACTIONS(); fa.ResetPeriod = ResetSeconds; fa.Count = (uint)RestartDelaysMs.Length; fa.Actions = acts;
                if (!ChangeServiceConfig2W(h, CONFIG_FAILURE_ACTIONS, ref fa)) throw new Exception("the restart actions were not set (" + Marshal.GetLastWin32Error() + ")");
            }
            finally { Marshal.FreeHGlobal(acts); CloseServiceHandle(h); CloseServiceHandle(scm); }
        }
        [StructLayout(LayoutKind.Sequential)] public struct QUERY_SERVICE_CONFIG { public uint Type, Start, ErrorControl; public IntPtr BinaryPath, LoadOrderGroup; public uint TagId; public IntPtr Dependencies, StartName, DisplayName; }
        static bool Query(string service, out QUERY_SERVICE_CONFIG cfg, out string path)
        {
            cfg = new QUERY_SERVICE_CONFIG(); path = ""; IntPtr scm; IntPtr h;
            try { h = Open(service, QUERY_CONFIG, out scm); } catch (Exception) { return false; }
            IntPtr buf = Marshal.AllocHGlobal(8192);
            try
            {
                uint need; if (!QueryServiceConfigW(h, buf, 8192, out need)) return false;
                cfg = (QUERY_SERVICE_CONFIG)Marshal.PtrToStructure(buf, typeof(QUERY_SERVICE_CONFIG));
                if (cfg.BinaryPath != IntPtr.Zero) path = Marshal.PtrToStringUni(cfg.BinaryPath) ?? "";
                return true;
            }
            finally { Marshal.FreeHGlobal(buf); CloseServiceHandle(h); CloseServiceHandle(scm); }
        }
        // The service's start type (2 = with Windows, 3 = on demand); 0 when it cannot be read.
        public static uint StartType(string service) { QUERY_SERVICE_CONFIG c; string p; return Query(service, out c, out p) ? c.Start : 0u; }
        // The service's command line ("" when it cannot be read).
        public static string ImagePath(string service) { QUERY_SERVICE_CONFIG c; string p; return Query(service, out c, out p) ? p : ""; }
        // The program part of a service command line: "C:\...\YumTunnel.exe" name -> C:\...\YumTunnel.exe
        public static string ProgramOf(string imagePath)
        {
            string s = (imagePath ?? "").Trim(); if (s.Length == 0) return "";
            if (s.StartsWith("\"")) { int q = s.IndexOf('"', 1); return q > 1 ? s.Substring(1, q - 1) : ""; }
            int x = s.IndexOf(".exe", StringComparison.OrdinalIgnoreCase); return x > 0 ? s.Substring(0, x + 4) : s;
        }
        // Stopped means SERVICE_STOPPED only (starting, stopping, paused and running all count as running); a service
        // that does not exist (a removed tunnel) counts as stopped.
        public static bool IsStopped(string service)
        {
            try { using (var sc = new ServiceController(service)) { return sc.Status == ServiceControllerStatus.Stopped; } }
            catch (InvalidOperationException e) { var w = e.InnerException as System.ComponentModel.Win32Exception; return w != null && w.NativeErrorCode == 1060; }   // ERROR_SERVICE_DOES_NOT_EXIST
        }
    }

    // ------------------------------------------------------------------ one tunnel
    public class Tunnel
    {
        public static string Root { get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "YUMRAM", "Vpn"); } }
        public static string StatusRoot { get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "YUMRAM", "VpnStatus"); } }
        readonly string name; readonly ManualResetEvent stop = new ManualResetEvent(false); Thread worker;
        WgDll dll; IntPtr adapter; Firewall fw; ulong luid; string endpointText = ""; DateTime started; ulong lastRx, lastTx;
        public Tunnel(string name) { this.name = name; }

        // 5.28.8 (QA probe58: no handshake, internet gone for minutes when the service was started without YUMRAM's page):
        // the engine itself gives the internet back - a server that never answers within NoAnswerSeconds ends the tunnel
        // (and its kill switch) however it was started. Cloudflare WARP's servers also listen on 500, 1701 and 4500 - the
        // ports its own app falls back to on networks that block 2408 - so for a WARP endpoint those are tried in turn,
        // and the one that answered is tried first next time.
        // QA: the outage a user sees is about 9 s longer than this (the tunnel starting, then Windows finding the normal
        // route again), so 22 s here is about 30 s for them. WireGuard sends a handshake every 5 s, so each port gets one.
        public const int NoAnswerSeconds = 22, FirstTrySeconds = 6, NextTrySeconds = 5;
        public const string NoAnswerText = "The VPN server did not answer, so the tunnel switched itself off to give your internet back.";
        static readonly int[] WarpPorts = { 2408, 500, 1701, 4500 };
        public static int[] PortOrder(int configured, int remembered)
        {
            if (configured != 2408) return new[] { configured };   // not a WARP endpoint: only the port in the config
            var l = new List<int>(); if (Array.IndexOf(WarpPorts, remembered) >= 0) l.Add(remembered);
            foreach (int p in WarpPorts) if (!l.Contains(p)) l.Add(p);
            return l.ToArray();
        }

        // The tunnel's log (ProgramData\YUMRAM\VpnStatus\<name>.log, the run before as .log.1): what the engine did and
        // the WireGuard driver's own messages. No keys - endpoints, steps and byte counts only. At most 512 KB a run.
        static Tunnel current; static WgDll.LoggerFn loggerKeep;   // the delegate must outlive every call from the driver
        readonly object logGate = new object(); string logPath; long logBytes;
        void Log(string s)
        {
            try { lock (logGate) { if (logPath == null || logBytes > 512 * 1024) return; string line = DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss.fff") + "  " + s + "\r\n"; File.AppendAllText(logPath, line, new UTF8Encoding(false)); logBytes += line.Length; } }
            catch (Exception) { }
        }
        static void DriverLog(int level, ulong timestamp, string message) { var t = current; if (t != null) t.Log((level == 2 ? "driver ERROR: " : level == 1 ? "driver warning: " : "driver: ") + message); }
        void OpenLog()
        {
            try
            {
                Directory.CreateDirectory(StatusRoot); logPath = Path.Combine(StatusRoot, name + ".log"); logBytes = 0;
                if (File.Exists(logPath)) { File.Copy(logPath, logPath + ".1", true); File.Delete(logPath); }
            }
            catch (Exception) { }
            current = this;
        }
        string PortFile { get { return Path.Combine(StatusRoot, name + ".port"); } }
        int RememberedPort() { try { int p; return File.Exists(PortFile) && int.TryParse(File.ReadAllText(PortFile).Trim(), out p) ? p : 0; } catch (Exception) { return 0; } }
        void SwitchPort(WgPeer p, IPEndPoint ep, int port)
        {
            var to = new IPEndPoint(ep.Address, port); byte[] b = Blob.EndpointOnly(p.PublicKey, to);
            if (dll.SetConfig(adapter, b, (uint)b.Length)) { endpointText = to.ToString(); Log("trying the server on port " + port + " (" + to + ")"); }
            else Log("could not switch to port " + port + " (" + Marshal.GetLastWin32Error() + ")");
        }

        public static Guid AdapterGuid(string name)
        {
            using (var md5 = System.Security.Cryptography.MD5.Create()) { byte[] h = md5.ComputeHash(Encoding.UTF8.GetBytes("YUMRAM-tunnel:" + name)); h[7] = (byte)((h[7] & 0x0F) | 0x30); h[8] = (byte)((h[8] & 0x3F) | 0x80); return new Guid(h); }
        }
        static string HostPart(string endpoint, out int port)
        {
            string host = endpoint; port = 51820;
            if (host.StartsWith("[")) { int rb = host.IndexOf(']'); port = int.Parse(host.Substring(rb + 2)); host = host.Substring(1, rb - 1); }
            else { int c = host.LastIndexOf(':'); if (c > 0) { port = int.Parse(host.Substring(c + 1)); host = host.Substring(0, c); } }
            return host;
        }
        public static IPEndPoint Resolve(string endpoint)
        {
            if (string.IsNullOrEmpty(endpoint)) return null;
            int port; string host = HostPart(endpoint, out port);
            IPAddress ip; if (IPAddress.TryParse(host, out ip)) return new IPEndPoint(ip, port);
            IPAddress[] all = Dns.GetHostAddresses(host); foreach (IPAddress a in all) if (a.AddressFamily == AddressFamily.InterNetwork) return new IPEndPoint(a, port);
            return all.Length > 0 ? new IPEndPoint(all[0], port) : null;
        }

        // "Up" = the adapter is on: Connected once the server has answered (a handshake), Connecting until then.
        void Status(string state, string error)
        {
            try
            {
                ulong rx = 0, tx = 0; long hs = 0;
                if (adapter != IntPtr.Zero && dll != null)
                {
                    uint bytes = 0; dll.GetConfig(adapter, IntPtr.Zero, ref bytes);
                    if (bytes > 0) { IntPtr m = Marshal.AllocHGlobal((int)bytes); try { if (dll.GetConfig(adapter, m, ref bytes)) { var itf = (WG_INTERFACE)Marshal.PtrToStructure(m, typeof(WG_INTERFACE)); if (itf.PrivateKey != null) Array.Clear(itf.PrivateKey, 0, itf.PrivateKey.Length); if (keyId.Length == 0) keyId = KeyId(itf.PublicKey); listenPort = itf.ListenPort; int off = Marshal.SizeOf(typeof(WG_INTERFACE)); for (int i = 0; i < itf.PeersCount; i++) { var p = (WG_PEER)Marshal.PtrToStructure(m + off, typeof(WG_PEER)); rx += p.RxBytes; tx += p.TxBytes; if ((long)p.LastHandshake > hs) hs = (long)p.LastHandshake; off += Marshal.SizeOf(typeof(WG_PEER)) + (int)p.AllowedIPsCount * Marshal.SizeOf(typeof(WG_ALLOWED_IP)); } } } finally { for (int i = 0; i < bytes; i++) Marshal.WriteByte(m, i, 0); Marshal.FreeHGlobal(m); } }
                }
                lastRx = rx; lastTx = tx;
                if (state == "Up") state = hs > 0 && hs >= attemptSince ? "Connected" : "Connecting";   // after Reconnect: a new answer only. Same moment counts: Windows' clock moves in steps of up to 16 ms (Q-138)
                lastState = state;
                string hsText = hs > 0 ? DateTime.FromFileTimeUtc(hs).ToString("o") : "";
                string json = string.Format("{{\"Name\":\"{0}\",\"State\":\"{1}\",\"Error\":\"{2}\",\"Endpoint\":\"{3}\",\"Started\":\"{4}\",\"LastHandshake\":\"{5}\",\"RxBytes\":{6},\"TxBytes\":{7},\"KillSwitch\":{8},\"Updated\":\"{9}\",\"Pid\":{10},\"KeyId\":\"{11}\",\"Engine\":\"{12}\",\"ListenPort\":{13}}}",
                    Esc(name), state, Esc(error ?? ""), Esc(endpointText), started.ToUniversalTime().ToString("o"), hsText, rx, tx, fw != null ? "true" : "false", DateTime.UtcNow.ToString("o"), System.Diagnostics.Process.GetCurrentProcess().Id, keyId, EngineBuild, listenPort);
                Directory.CreateDirectory(StatusRoot); string f = Path.Combine(StatusRoot, name + ".json"), t = f + ".tmp";
                File.WriteAllText(t, json, new UTF8Encoding(false));
                if (File.Exists(f)) File.Replace(t, f, null); else File.Move(t, f);   // readers never see a missing file
            }
            catch (Exception) { }
        }
        // 5.28.8 (CEO, the owner's dead free VPN): which key this tunnel runs with, as a short ID (first 12 hex characters
        // of SHA-256 over the public key's base64 text - never the key). YUMRAM compares it with the key it registered at
        // Cloudflare (Test-YumWarpKeyMismatch) and repairs a config Cloudflare does not know.
        string keyId = "";
        // 5.28.8 (QA): the UDP port WireGuard listens on (picked by Windows when the config has none), so tests can check it.
        int listenPort;
        // 5.28.8: which engine build runs (status "Engine"). An installed tunnel keeps the YumTunnel.exe it was added
        // with; YUMRAM compares this with the build it ships (Core\VpnTunnel.cs) and updates the engine on Connect.
        // Raise it with every change to this file.
        public const string EngineBuild = "5.29.3.2";
        static string KeyId(byte[] publicKey)
        {
            if (publicKey == null || publicKey.Length != 32) return "";
            bool any = false; foreach (byte b in publicKey) if (b != 0) { any = true; break; }
            if (!any) return "";
            using (var sha = System.Security.Cryptography.SHA256.Create())
                return BitConverter.ToString(sha.ComputeHash(Encoding.ASCII.GetBytes(Convert.ToBase64String(publicKey)))).Replace("-", "").Substring(0, 12);
        }
        static string Esc(string s) { return s.Replace("\\", "\\\\").Replace("\"", "\\\"").Replace("\r", " ").Replace("\n", " "); }

        // Called once when the tunnel could not start or broke, or (5.28.9) a boot start that must stay off: the service
        // stops itself, so a failed tunnel is never left "running" (Connect then starts it fresh) and the status keeps the reason.
        public Action SelfStop; string failure; volatile string lastState = "";
        readonly object gate = new object(); bool closed;
        public void Start() { started = DateTime.Now; failure = null; worker = new Thread(Run); worker.IsBackground = true; worker.Start(); }
        public void Stop() { stop.Set(); if (worker != null && worker != Thread.CurrentThread) worker.Join(15000); Cleanup(); if (!keepOnStop) Status(failure != null ? "Failed" : "Stopped", failure ?? ""); }

        // 5.28.9 (GitHub #61): sessions. Before the kill switch's filters go on, a marker (<name>.session, in the status
        // folder: SYSTEM and administrators write, users read) records which Windows start it belongs to. On start: a
        // marker from THIS Windows start with the kill switch still there = the engine crashed or was killed and is back (a
        // protected session: the kill switch stays and it never gives up by itself); a marker from an EARLIER Windows start
        // and the service set to start with Windows = a boot after a power loss or a crash: the kill switch is removed and
        // the tunnel stays off (YUMRAM has no "connect when Windows starts" setting). The marker goes only after the filters
        // are gone. A fresh Connect (no marker) that never gets an answer still gives up after NoAnswerSeconds, as before.
        // Windows start = the BootId counter (Fast Startup counts as a new start; its uptime does not restart).
        // Marker text: "bootid=<BootId> time=<UTC, for logs> boot=<UTC start, DateTime ticks> up=<uptime ms>" - the last two
        // only decide when BootId cannot be read. "bootid=<n>" alone is enough (the update step's <name>.protect).
        public const int ReconnectCommand = 128;   // service control code: reconnect in place (Reconnect below)
        public static bool IsReconnect(int command) { return command == ReconnectCommand; }
        // 5.28.9 (GitHub #61): service control code 129 = stop for an engine update, the block stays (filters, marker, start
        // with Windows) for the new engine to take over. Honoured only while the update step's <name>.protect of this
        // Windows start is there (written as administrator) - otherwise ignored.
        public const int StopKeepBlockCommand = 129;
        public bool StopForUpdate()
        {
            if (MarkerBoot(ProtectFile) != 1) { Log("control 129 ignored: no VPN update is running"); return false; }
            keepOnStop = true; Log("control: stop for the VPN update - the block stays for the new engine"); return true;
        }
        // 5.28.9 (GitHub #61): <name>.off - written by YumTunnelUnblock when it removed this tunnel's block (you turned the
        // VPN off) - so a crash restart Windows still had pending stays off. A start by you (YUMRAM passes "connect")
        // removes it; any other start honours it and stops.
        public static string OffFileOf(string tunnel) { return Path.Combine(StatusRoot, tunnel + ".off"); }
        public bool UserStart;
        public static readonly long SameBootSlackTicks = TimeSpan.FromMinutes(2).Ticks;   // clock corrections after the marker
        public static long BootTicks(DateTime utcNow, long uptimeMs) { return utcNow.Ticks - uptimeMs * TimeSpan.TicksPerMillisecond; }
        public static bool SameBoot(long markBoot, long markUptimeMs, long nowBoot, long nowUptimeMs)
        {
            return nowUptimeMs >= markUptimeMs && Math.Abs(nowBoot - markBoot) <= SameBootSlackTicks;   // uptime never goes back within one Windows start
        }
        [DllImport("kernel32.dll")] static extern ulong GetTickCount64();
        // Windows' boot counter (HKLM\...\Memory Management\PrefetchParameters BootId); -1 when it cannot be read.
        public static long CurrentBootId()
        {
            try
            {
                using (var k = Microsoft.Win32.Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management\PrefetchParameters"))
                { object v = k == null ? null : k.GetValue("BootId"); return v is int ? (long)(uint)(int)v : -1; }
            }
            catch (Exception) { return -1; }
        }
        public static string MarkerText(long bootId, DateTime utcNow, long uptimeMs)
        {
            return "bootid=" + bootId + " time=" + utcNow.ToString("yyyy-MM-ddTHH:mm:ssZ", System.Globalization.CultureInfo.InvariantCulture) + " boot=" + BootTicks(utcNow, uptimeMs) + " up=" + uptimeMs;
        }
        // 1 = written in this Windows start, 2 = an earlier one (or unreadable).
        public static int MarkerAge(string text, long bootIdNow, DateTime utcNow, long uptimeMs)
        {
            try
            {
                var f = new Dictionary<string, long>();
                foreach (string part in text.Trim().Split(' '))
                {
                    int eq = part.IndexOf('='); long v;
                    if (eq > 0 && part.Substring(0, eq) != "time" && long.TryParse(part.Substring(eq + 1), out v)) f[part.Substring(0, eq)] = v;
                }
                if (f.ContainsKey("bootid") && f["bootid"] >= 0 && bootIdNow >= 0) return f["bootid"] == bootIdNow ? 1 : 2;
                if (f.ContainsKey("boot") && f.ContainsKey("up")) return SameBoot(f["boot"], f["up"], BootTicks(utcNow, uptimeMs), uptimeMs) ? 1 : 2;
                return 2;
            }
            catch (Exception) { return 2; }
        }
        static string MarkerFileOf(string tunnel) { return Path.Combine(StatusRoot, tunnel + ".session"); }
        // 0 = no file, 1 = this Windows start, 2 = an earlier one.
        public static int MarkerBoot(string path)
        {
            // A file another program holds for a moment (a virus scanner) is read again, up to 5 s.
            for (int i = 0; ; i++)
            {
                try { return File.Exists(path) ? MarkerAge(File.ReadAllText(path), CurrentBootId(), DateTime.UtcNow, (long)GetTickCount64()) : 0; }
                catch (Exception) { if (i >= 9) return 2; Thread.Sleep(500); }
            }
        }
        public static void WriteMarkerFor(string tunnel)
        {
            // Written whole or not at all: a new file moved over the old one (a run killed meanwhile never leaves half a marker).
            Directory.CreateDirectory(StatusRoot); string f = MarkerFileOf(tunnel), tmp = f + ".tmp";
            File.WriteAllText(tmp, MarkerText(CurrentBootId(), DateTime.UtcNow, (long)GetTickCount64()), new UTF8Encoding(false));
            if (File.Exists(f)) File.Replace(tmp, f, null); else File.Move(tmp, f);
        }
        string ServiceName { get { return "YumTunnel$" + name; } }
        string MarkerFile { get { return MarkerFileOf(name); } }
        // Written (as administrator) by the update step before it starts a new engine: that start is protected too.
        string ProtectFile { get { return Path.Combine(StatusRoot, name + ".protect"); } }
        static string ServerFileOf(string tunnel) { return Path.Combine(StatusRoot, tunnel + ".server"); }
        string ServerFile { get { return ServerFileOf(name); } }
        bool protectedSession, restartsSet; volatile bool holdOnFailure, keepOnStop; volatile bool reconnectAsked; long attemptSince; volatile IPAddress resolved; int resolving; long startBootId = -1;

        void WriteMarker() { WriteMarkerFor(name); }
        // The kill switch goes on: marker first, then the service restarts after a crash and (only with the marker) starts
        // with Windows - a boot start without a marker would connect.
        // No marker = no kill switch: filters nothing could find after a power loss would lock you out.
        void Arm()
        {
            // A crash restart or an update start keeps the marker of this Windows start as it is (never rewritten under a block).
            if (protectedSession && MarkerBoot(MarkerFile) == 1) Log("session marker of this Windows start kept");
            else
            {
                try { WriteMarker(); Log("session marker written: a restart in this Windows session keeps the kill switch"); }
                catch (Exception e) { throw new Exception("the session marker could not be written, so the kill switch was not turned on - " + e.Message); }
            }
            restartsSet = false;
            try { ServiceControl.SetRestarts(ServiceName); restartsSet = true; Log("service: restarts after a crash (2 s, 5 s, 15 s; count resets after a day)"); }
            catch (Exception e) { Log("service: the crash restarts could not be set - " + e.Message); }
            try { ServiceControl.SetStart(ServiceName, ServiceControl.Auto); Log("service: starts with Windows until you disconnect (then it removes the kill switch and stays off)"); }
            catch (Exception e) { Log("service: could not be set to start with Windows - " + e.Message); }
        }
        // Clean stop, once the filters are gone: back to start on demand, then the marker goes. Filters that could not be
        // removed keep both, so the next Windows start removes them (the marker is from an earlier start by then).
        void Disarm(bool removed)
        {
            if (!removed) { Log("the kill switch's filters are still there: the session marker and the start with Windows stay, so the next Windows start removes them"); return; }
            try { if (ServiceControl.StartType(ServiceName) == ServiceControl.Auto) { ServiceControl.SetStart(ServiceName, ServiceControl.Demand); Log("service: back to start on demand"); } }
            catch (Exception e) { Log("service: could not be set back to start on demand - " + e.Message); }
            // Still starting with Windows: the marker stays, so that start (a marker from an earlier start) stops at once.
            if (ServiceControl.StartType(ServiceName) != ServiceControl.Demand) { Log("service: not confirmed back to start on demand - the session marker stays"); return; }
            try { if (File.Exists(MarkerFile)) { File.Delete(MarkerFile); Log("session marker removed"); } }
            catch (Exception e) { Log("the session marker could not be removed - " + e.Message); }
        }
        // The server's address from the last lookup: a restarted engine cannot look names up while the kill switch blocks.
        internal static void SaveServer(string tunnel, string endpoint, IPEndPoint ep) { try { Directory.CreateDirectory(StatusRoot); File.WriteAllText(ServerFileOf(tunnel), endpoint + "\t" + ep.Address, new UTF8Encoding(false)); } catch (Exception) { } }
        void RememberServer(string endpoint, IPEndPoint ep) { SaveServer(name, endpoint, ep); }
        // From <name>.server, else the address the run before wrote in its status ("Endpoint", always an IP and port).
        IPEndPoint CachedServer(string endpoint, string lastEndpoint)
        {
            try
            {
                if (string.IsNullOrEmpty(endpoint)) return null;
                IPAddress ip; int port; HostPart(endpoint, out port);
                if (File.Exists(ServerFile))
                {
                    string[] p = File.ReadAllText(ServerFile).Trim().Split('\t');
                    if (p.Length == 2 && p[0] == endpoint && IPAddress.TryParse(p[1], out ip)) return new IPEndPoint(ip, port);
                }
                int lp; if (!string.IsNullOrEmpty(lastEndpoint) && IPAddress.TryParse(HostPart(lastEndpoint, out lp), out ip)) return new IPEndPoint(ip, port);
            }
            catch (Exception) { }
            return null;
        }
        string LastStatusEndpoint()
        {
            try { var m = System.Text.RegularExpressions.Regex.Match(File.ReadAllText(Path.Combine(StatusRoot, name + ".json")), "\"Endpoint\":\"([^\"]*)\""); return m.Success ? m.Groups[1].Value : ""; }
            catch (Exception) { return ""; }
        }
        public static void ReadOptions(string tunnel, out bool allowLan, out bool killSwitch)
        {
            allowLan = true; killSwitch = true; string opts = Path.Combine(Root, tunnel + ".options");
            if (File.Exists(opts)) foreach (string l in File.ReadAllLines(opts)) { if (l.Trim() == "AllowLan=false") allowLan = false; if (l.Trim() == "KillSwitch=false") killSwitch = false; }
        }
        // A lookup in the background (it may hang while the kill switch blocks name lookups); the loop picks up the answer.
        void StartResolve(string endpoint)
        {
            if (string.IsNullOrEmpty(endpoint) || Interlocked.CompareExchange(ref resolving, 1, 0) != 0) return;
            ThreadPool.QueueUserWorkItem(delegate (object o)
            {
                try { IPEndPoint e = Resolve(endpoint); if (e != null) resolved = e.Address; } catch (Exception) { }
                finally { Interlocked.Exchange(ref resolving, 0); }
            });
        }
        // 5.28.9: service control code 128 (no prompt: the user's account may send it). The adapter and every filter stay;
        // the server is looked up again and set on the peer, the port cycle starts over, the status says Connecting until
        // the server answers again, and from then on the session is protected (never gives up while the kill switch is on).
        // 5.28.9 (CEO): sleep, Modern Standby, hibernate and Fast Startup. With Fast Startup Windows does not stop services
        // at shutdown - this process just goes on after power-on, so neither a stop nor a boot start happens. After every
        // resume: a new Windows start (BootId changed, or a Kernel-Boot event 27 of type 0x0 cold / 0x1 Fast Startup since
        // the sleep; 0x2 = back from hibernate) is cleaned up like a clean stop and the tunnel stays off. Otherwise the same
        // session goes on (a lost network meanwhile is normal). Checked off the service's control thread.
        public void Note(string s) { Log(s); }
        DateTime suspendUtc = DateTime.MinValue;
        public void Suspending() { suspendUtc = DateTime.UtcNow; Log("control: power - suspend (sleep, standby or shutdown with Fast Startup)"); }
        public void Resumed(string how)
        {
            Log("control: power - " + how);
            DateTime since = suspendUtc != DateTime.MinValue ? suspendUtc : started.ToUniversalTime();
            new Thread(delegate () { try { CheckNewBoot(since); } catch (Exception e) { Log("after the resume: the check failed - " + e.Message); } }) { IsBackground = true }.Start();
        }
        public static bool NewBootAfterResume(long bootIdAtStart, long bootIdNow, bool bootEvent, int bootType)
        {
            if (bootIdAtStart >= 0 && bootIdNow >= 0 && bootIdAtStart != bootIdNow) return true;
            return bootEvent && (bootType == 0 || bootType == 1);
        }
        void CheckNewBoot(DateTime sinceUtc)
        {
            // Only events after this process started: the one of the Windows start it began in is older (a cold start
            // right before a connect or a suspend is not a new one).
            DateTime from = sinceUtc.AddSeconds(-60), proc = DateTime.MinValue;
            try { proc = System.Diagnostics.Process.GetCurrentProcess().StartTime.ToUniversalTime(); } catch (Exception) { }
            if (proc > from) from = proc;
            long now = CurrentBootId(); int type; bool ev = KernelBootSince(from, out type);
            bool fresh = NewBootAfterResume(startBootId, now, ev, type);
            Log(string.Format("after the resume: Windows start {0} (this run began in {1}); boot event 27 since the suspend: {2} - {3}", now, startBootId, ev ? "type 0x" + type.ToString("x") : "none",
                fresh ? "a NEW Windows start: removing the kill switch and staying off" : "the same Windows start: the tunnel goes on"));
            if (fresh && SelfStop != null && !stop.WaitOne(0)) { try { SelfStop(); } catch (Exception) { } }
        }
        // The newest Kernel-Boot event 27 since sinceUtc (at most 3 read, 5 s at most): its boot type, or false.
        static bool KernelBootSince(DateTime sinceUtc, out int bootType)
        {
            int type = -1; bool found = false;
            var th = new Thread(delegate ()
            {
                try
                {
                    string q = "*[System[Provider[@Name='Microsoft-Windows-Kernel-Boot'] and (EventID=27) and TimeCreated[@SystemTime>='" + sinceUtc.ToString("yyyy-MM-ddTHH:mm:ss.fffZ", System.Globalization.CultureInfo.InvariantCulture) + "']]]";
                    var query = new System.Diagnostics.Eventing.Reader.EventLogQuery("System", System.Diagnostics.Eventing.Reader.PathType.LogName, q); query.ReverseDirection = true;
                    using (var r = new System.Diagnostics.Eventing.Reader.EventLogReader(query))
                        for (int i = 0; i < 3 && !found; i++)
                            using (var e = r.ReadEvent(TimeSpan.FromSeconds(4)))
                            {
                                if (e == null) break;
                                int bt = BootTypeOf(e); if (bt >= 0) { type = bt; found = true; }
                            }
                }
                catch (Exception) { }
            });
            th.IsBackground = true; th.Start();
            bool done = th.Join(5000);
            bootType = done ? type : -1; return done && found;
        }
        static int BootTypeOf(System.Diagnostics.Eventing.Reader.EventRecord e)
        {
            try { if (e.Properties.Count > 0 && e.Properties[0].Value != null) return Convert.ToInt32(e.Properties[0].Value); } catch (Exception) { }
            try { var m = System.Text.RegularExpressions.Regex.Match(e.FormatDescription() ?? "", @"0x([0-9A-Fa-f]+)"); if (m.Success) return Convert.ToInt32(m.Groups[1].Value, 16); } catch (Exception) { }
            return -1;
        }

        public void Reconnect()
        {
            lock (gate) { if (closed || worker == null) return; }
            reconnectAsked = true; Log("reconnect asked (control code " + ReconnectCommand + ")");
        }

        // 5.28.9 (CEO, A1): control code 130 = the free VPN's repair while blocked (see Repair). The service's control
        // handler only queues it; one runs at a time, at least 30 s apart. The request is taken (and so deleted) first,
        // whatever happens next; a request that arrived while one ran is deleted unused afterwards.
        readonly RepairGate repairGate = new RepairGate(); readonly HashSet<string> usedNonces = new HashSet<string>();
        string RequestFile { get { return Path.Combine(Root, name + ".repair"); } }
        public void QueueRepair()
        {
            if (!repairGate.TryEnter()) { Log("repair asked (control code " + Repair.Command + ") while one is running: ignored"); return; }
            var th = new Thread(delegate ()
            {
                try { RunRepair(); }
                catch (Exception e) { Log("repair: stopped - " + e.GetType().Name); }
                finally
                {
                    string w; byte[] late = null;
                    try { late = Repair.Take(RequestFile, Repair.Owners, out w); if (late != null) { Array.Clear(late, 0, late.Length); Log("repair: a request that came while one ran was deleted unused"); } } catch (Exception) { }
                    repairGate.Leave();
                }
            });
            th.IsBackground = true; th.Start();
        }
        void RunRepair()
        {
            DateTime now = DateTime.UtcNow; string why;
            Log("repair asked (control code " + Repair.Command + ")");
            Repair.RemoveOldResults(Root, name);
            string fp = Repair.FolderProblem(Root, true);
            byte[] raw = Repair.Take(RequestFile, Repair.Owners, out why);   // deleted here, before anything is done
            if (raw == null) { Log("repair: nothing done - " + why); return; }
            try
            {
                if (fp.Length > 0) { Log("repair: nothing done - " + fp); return; }
                Repair.Request r = Repair.Parse(raw, now, usedNonces, out why);
                if (r == null) { Log("repair: nothing done - the request was refused (" + why + ")"); return; }
                if (repairGate.TooSoon(now))
                {
                    Log("repair: nothing done - the last repair was less than " + Repair.MinGapSeconds + " s ago");
                    try { Repair.WriteResult(Repair.ResultPath(Root, name, r.Nonce), r.Nonce, "soon", 0, "", null); } catch (Exception) { }
                    return;
                }
                repairGate.Started(now);
                Log("repair: request accepted - registering a new key with Cloudflare (the block stays on)");
                string outcome, type; int status;
                byte[] body = Repair.Register(r, luid, Log, out outcome, out status, out type);
                try { Repair.WriteResult(Repair.ResultPath(Root, name, r.Nonce), r.Nonce, outcome, status, type, body); Log("repair: result written (" + outcome + ")"); }
                catch (Exception e) { Log("repair: the result could not be written - " + e.GetType().Name); }
                finally { if (body != null) Array.Clear(body, 0, body.Length); }
            }
            finally { Array.Clear(raw, 0, raw.Length); }
        }

        // 5.28.9 (A1): a reconnect after the repair wrote a new config for this tunnel: the new key, peer and addresses go
        // onto the same adapter, under the same kill switch (its filters are not touched). Only when everything the filters
        // and routes are made from is the same (DNS servers, allowed IPs, endpoint, port, MTU, one peer); otherwise the old
        // config stays and the log says so. null = nothing to change.
        string confHash = "";
        static string ConfText(byte[] b) { string s = Encoding.UTF8.GetString(b); return s.Length > 0 && s[0] == '\uFEFF' ? s.Substring(1) : s; }   // as File.ReadAllText (a BOM is dropped)
        static string HashOf(byte[] b) { using (var s = System.Security.Cryptography.SHA256.Create()) return BitConverter.ToString(s.ComputeHash(b)); }
        static string Join<T>(IEnumerable<T> l) { var sb = new StringBuilder(); foreach (T x in l) sb.Append(x).Append(';'); return sb.ToString(); }
        static string AllowedOf(WgConfig c) { var sb = new StringBuilder(); foreach (WgPeer p in c.Peers) { sb.Append(p.Endpoint).Append('|'); foreach (var a in p.AllowedIPs) sb.Append(a.Key).Append('/').Append(a.Value).Append(';'); } return sb.ToString(); }
        WgConfig ReloadedConfig(WgConfig c)
        {
            byte[] b = null;
            try
            {
                b = File.ReadAllBytes(Path.Combine(Root, name + ".conf"));
                string h = HashOf(b); if (h == confHash) return null;
                WgConfig n = WgConfig.Parse(ConfText(b));
                if (n.Peers.Count != 1 || c.Peers.Count != 1 || Join(n.Dns) != Join(c.Dns) || AllowedOf(n) != AllowedOf(c) || n.Mtu != c.Mtu || n.ListenPort != c.ListenPort)
                { Log("reconnect: the tunnel's config changed in a way that needs a new connect - the running one stays"); confHash = h; return null; }
                var keep = new List<string>(); foreach (var a in n.Addresses) keep.Add(a.Key + "/" + a.Value);
                foreach (var a in c.Addresses) if (!keep.Contains(a.Key + "/" + a.Value)) { try { Net.DeleteAddress(luid, a.Key); } catch (Exception e) { Log("reconnect: " + e.Message); } }
                foreach (var a in n.Addresses) Net.AddAddress(luid, a.Key, a.Value);
                confHash = h; Log("reconnect: the tunnel's new config (a new key) is used on the same adapter - the kill switch stays as it is");
                return n;
            }
            catch (Exception e) { Log("reconnect: the tunnel's config could not be read again - the running one stays (" + e.GetType().Name + ")"); return null; }
            finally { if (b != null) Array.Clear(b, 0, b.Length); }
        }

        void Run()
        {
            try
            {
                OpenLog(); startBootId = CurrentBootId(); Log("starting " + name + " (engine " + EngineBuild + ", Windows start " + startBootId + ")" + (UserStart ? " - started by you" : ""));
                string off = OffFileOf(name);
                if (File.Exists(off))
                {
                    try { File.Delete(off); } catch (Exception) { }
                    if (!UserStart)
                    {
                        Log("the VPN was turned off (Turn VPN off) while Windows still had a restart of the engine pending: staying off");
                        if (SelfStop != null && !stop.WaitOne(0)) { try { SelfStop(); } catch (Exception) { } }
                        return;
                    }
                }
                int mark = MarkerBoot(MarkerFile), protect = MarkerBoot(ProtectFile);
                // 5.28.9 (QA): a start by you is never the update's start - an update mark a failed update left is ignored, so a
                // fresh Connect still gives up when the server does not answer (a block that is still there protects the run
                // through the session marker instead).
                if (protect == 1 && UserStart) { protect = 2; Log("an update mark left by an earlier, unfinished VPN update was ignored: you started the tunnel"); }
                if (protect != 0)
                {
                    try { File.Delete(ProtectFile); } catch (Exception) { }
                    Log(protect == 1 ? "started by the VPN update in this Windows session: protected (the kill switch stays on and this run does not give up by itself)" : "an update marker from an earlier Windows start was removed");
                }
                if (mark == 2 && protect != 1)
                {
                    if (ServiceControl.StartType(ServiceName) == ServiceControl.Auto)
                    {
                        // Stop() does the rest: filters removed, start on demand, marker deleted, status Stopped.
                        Log("Windows started this tunnel at boot after an earlier Windows start ended with it on (power loss, or a crash then a restart): removing the kill switch and staying off");
                        if (SelfStop != null && !stop.WaitOne(0)) { try { SelfStop(); } catch (Exception) { } }
                        return;
                    }
                    Log("a session marker from an earlier Windows start is there, but you started the tunnel: a new connect (the marker is replaced, or removed with the filters)");
                    mark = 0;
                }
                // A marker from this Windows start counts only while its kill switch is still there (turned off by you = a new connect).
                bool crashed = mark == 1 && Firewall.CountOurs(name) != 0;   // -1 (cannot tell) counts as there
                if (mark == 1 && !crashed) Log("session marker from this Windows start, but its kill switch was already removed: a new connect");
                protectedSession = crashed || protect == 1;
                holdOnFailure = protectedSession;   // until the options say whether the kill switch is on (they may fail to read)
                if (crashed) Log("back after the engine stopped unexpectedly in this Windows session: the kill switch stays on and this run does not give up by itself");
                string lastEndpoint = LastStatusEndpoint();
                Status("Connecting", "");
                string conf = Path.Combine(Root, name + ".conf");
                byte[] confBytes = File.ReadAllBytes(conf); WgConfig c;
                try { confHash = HashOf(confBytes); c = WgConfig.Parse(ConfText(confBytes)); } finally { Array.Clear(confBytes, 0, confBytes.Length); }
                Repair.RemoveOldResults(Root, name);
                bool allowLan, killSwitch; ReadOptions(name, out allowLan, out killSwitch);
                bool keepTrying = protectedSession && killSwitch;
                holdOnFailure = keepTrying;
                var eps = new IPEndPoint[c.Peers.Count];
                for (int i = 0; i < c.Peers.Count; i++)
                {
                    string want = c.Peers[i].Endpoint; if (string.IsNullOrEmpty(want)) continue;
                    if (i == 0 && keepTrying) { eps[0] = CachedServer(want, lastEndpoint); if (eps[0] != null) Log("using the server address from the last lookup (" + eps[0] + "): the kill switch blocks name lookups until the tunnel is up"); }
                    // A protected run keeps trying (the kill switch from the run before still blocks); a fresh one tries 10 times.
                    for (int tries = 0; eps[i] == null && !stop.WaitOne(0) && (keepTrying || tries < 10); tries++)
                    {
                        try { eps[i] = Resolve(want); } catch (Exception) { }
                        if (eps[i] == null) stop.WaitOne(2000);
                    }
                    if (i == 0 && eps[i] != null) { endpointText = eps[i].ToString(); RememberServer(want, eps[i]); }
                }
                if (c.Peers.Count > 0 && eps[0] == null && !string.IsNullOrEmpty(c.Peers[0].Endpoint)) throw new Exception("the server name could not be looked up - is the internet on?");
                Log("server: " + (c.Peers.Count > 0 ? c.Peers[0].Endpoint : "") + " -> " + endpointText + "; peers " + c.Peers.Count + "; kill switch " + (killSwitch ? "on" : "off") + "; local network " + (allowLan ? "allowed" : "blocked"));
                dll = new WgDll(Path.Combine(Root, "wireguard.dll"));
                // A leftover adapter from a crash: start clean. Looked for before the driver's messages are switched on - on a
                // clean start the driver reports "Failed to find matching adapter name", which is the normal answer (QA).
                adapter = dll.Open("YUMRAM " + name);
                if (adapter != IntPtr.Zero) { dll.Close(adapter); adapter = IntPtr.Zero; Log("a leftover tunnel adapter from an earlier crash was removed"); }
                if (dll.SetLogger != null) { loggerKeep = DriverLog; dll.SetLogger(loggerKeep); }
                Guid g = AdapterGuid(name);
                adapter = dll.Create("YUMRAM " + name, "YUMRAM", ref g);
                if (adapter == IntPtr.Zero) throw new Exception("the tunnel adapter could not be made (" + Marshal.GetLastWin32Error() + ")");
                dll.Luid(adapter, out luid);
                if (dll.SetAdapterLogging != null && !dll.SetAdapterLogging(adapter, 1)) Log("the driver's messages could not be switched on (" + Marshal.GetLastWin32Error() + ")");
                try { uint v = dll.Version(); Log("WireGuard driver " + (v >> 16) + "." + (v & 0xFFFF)); } catch (Exception) { }
                byte[] blob = Blob.Build(c, eps);
                try { if (!dll.SetConfig(adapter, blob, (uint)blob.Length)) throw new Exception("WireGuard did not accept the config (" + Marshal.GetLastWin32Error() + ")"); }
                finally { Array.Clear(blob, 0, blob.Length); }
                Net.SetMetricMtu(luid, 2, c.Mtu); Net.SetMetricMtu(luid, 23, c.Mtu);
                foreach (var a in c.Addresses) Net.AddAddress(luid, a.Key, a.Value);
                foreach (WgPeer p in c.Peers) foreach (var a in p.AllowedIPs) Net.AddRoute(luid, a.Key, a.Value);
                Net.SetDns(luid, c.Dns, c.DnsSearch);
                bool full = c.FullTunnel4 || c.FullTunnel6;
                // The kill switch permits the service's own traffic by program, so it covers every peer's server. Made under the
                // lock: a Stop() that already cleaned up is never followed by new filters.
                if (killSwitch && full)
                {
                    // The service permits also need this service's own SID - when Windows gives it to this process (service SID
                    // type "unrestricted"). Without it they go by program only, as before.
                    string sid = KillSwitch.ServiceSid(ServiceName), useSid = null;
                    try { foreach (var gr in System.Security.Principal.WindowsIdentity.GetCurrent().Groups) if (gr.Value == sid) useSid = sid; } catch (Exception) { }
                    lock (gate)
                    {
                        if (!closed)
                        {
                            // Taking over what a crashed run or --block left: without the lock too (the old filters stay meanwhile - safe).
                            using (var lk = WfpLock.Take(name, WfpLock.WaitMs))
                            {
                                if (lk.State != WfpLock.Held) Log("kill switch lock: " + lk.Note + " - going on without it");
                                Arm(); fw = new Firewall(name, luid, System.Reflection.Assembly.GetEntryAssembly().Location, useSid, c.Dns, allowLan);
                            }
                        }
                    }
                    if (fw != null) Log("kill switch on: " + fw.Count + " filters, kept if the engine stops unexpectedly, removed when you disconnect" + (fw.Replaced > 0 ? " (replaced " + fw.Replaced + " left from the run before)" : "") + (fw.BySid ? "; the tunnel service is allowed by program and by its service SID" : "; the tunnel service is allowed by program only (this process has no service SID - set the service's SID type to unrestricted)"));
                }
                // A WARP endpoint starts on the port that answered last time; the others follow if it stays silent.
                IPEndPoint srv = c.Peers.Count > 0 ? eps[0] : null;   // the first peer's server, with its configured port
                int[] ports = srv != null ? PortOrder(srv.Port, RememberedPort()) : new int[0]; int pi = 0;
                if (ports.Length > 1 && ports[0] != srv.Port) SwitchPort(c.Peers[0], srv, ports[0]);
                if (!dll.SetState(adapter, 1)) throw new Exception("the tunnel could not be switched on (" + Marshal.GetLastWin32Error() + ")");
                Status("Up", ""); Log("tunnel on - waiting for the server's answer at " + endpointText);
                DateTime upAt = DateTime.UtcNow, nextTry = upAt.AddSeconds(FirstTrySeconds), nextNote = upAt.AddSeconds(5); bool waiting = true, answered = false;
                while (!stop.WaitOne(waiting ? 500 : 3000))   // quick until the server answers
                {
                    Firewall f = fw;
                    if (reconnectAsked)
                    {
                        reconnectAsked = false; protectedSession = true; if (killSwitch) holdOnFailure = true;
                        WgConfig nc = ReloadedConfig(c);
                        if (nc != null) { if (c.PrivateKey != null) Array.Clear(c.PrivateKey, 0, c.PrivateKey.Length); c = nc; keyId = ""; }
                        if (c.Peers.Count > 0) StartResolve(c.Peers[0].Endpoint);
                        if (srv != null)
                        {
                            // The peer is set again (its old session goes), so "Connected" means the server answered again.
                            pi = 0; var e2 = (IPEndPoint[])eps.Clone(); e2[0] = new IPEndPoint(srv.Address, ports.Length > 0 ? ports[0] : srv.Port);
                            attemptSince = DateTime.UtcNow.ToFileTimeUtc(); started = DateTime.Now;
                            byte[] rb = Blob.Build(c, e2);
                            try { if (dll.SetConfig(adapter, rb, (uint)rb.Length)) endpointText = e2[0].ToString(); else Log("reconnect: the peer could not be set again (" + Marshal.GetLastWin32Error() + ")"); }
                            finally { Array.Clear(rb, 0, rb.Length); }
                            if (f != null && f.ServerOnlyOn) { try { f.PermitServerOnly(e2[0], listenPort); } catch (Exception ex) { Log("kill switch: the server rule could not move - " + ex.Message); } }
                        }
                        DateTime t0 = DateTime.UtcNow; upAt = t0; nextTry = t0.AddSeconds(FirstTrySeconds); nextNote = t0.AddSeconds(5); waiting = true;
                        Log("reconnecting in place: the tunnel and its kill switch stay; trying the server again at " + endpointText);
                    }
                    IPAddress got = resolved;
                    if (got != null && srv != null)
                    {
                        resolved = null;
                        if (!got.Equals(srv.Address))
                        {
                            srv = new IPEndPoint(got, srv.Port); eps[0] = srv; RememberServer(c.Peers[0].Endpoint, srv);
                            SwitchPort(c.Peers[0], srv, ports.Length > 0 ? ports[pi] : srv.Port);
                            if (f != null && f.ServerOnlyOn) { try { f.PermitServerOnly(new IPEndPoint(srv.Address, ports.Length > 0 ? ports[pi] : srv.Port), listenPort); } catch (Exception ex) { Log("kill switch: the server rule could not move - " + ex.Message); } }
                            Log("the server's address changed: now " + srv.Address);
                        }
                    }
                    Status("Up", "");
                    if (lastState == "Connected")
                    {
                        if (waiting) { waiting = false; answered = true; if (killSwitch) holdOnFailure = true; Log(string.Format("the server answered after {0:0.0} s at {1}", (DateTime.UtcNow - upAt).TotalSeconds, endpointText)); if (ports.Length > 1) { try { File.WriteAllText(PortFile, ports[pi].ToString()); } catch (Exception) { } } }
                        continue;
                    }
                    if (!waiting) continue;   // a server that stops answering later: YUMRAM's page says so and offers Turn off
                    DateTime now = DateTime.UtcNow; double waited = (now - upAt).TotalSeconds;
                    // Protected (a crash restart or a Reconnect) with the kill switch on: never gives up - only you turn it off.
                    bool keep = protectedSession && f != null;
                    if (now >= nextNote) { Log(string.Format("no answer yet after {0:0} s: {1} bytes sent, {2} received", waited, lastTx, lastRx)); nextNote = now.AddSeconds(waited < 30 ? 5 : 60); }
                    // Nothing has left after 3 s with the kill switch on: Windows does not count the driver's packets as this
                    // service's. Only then: the server's address and the port in use, UDP only (Firewall.PermitServerOnly).
                    if (f != null && !f.ServerOnlyOn && lastTx == 0 && srv != null && waited >= 3 && listenPort > 0)
                    {
                        var cur = new IPEndPoint(srv.Address, ports.Length > 0 ? ports[pi] : srv.Port);
                        try { f.PermitServerOnly(cur, listenPort); Log("kill switch: nothing could leave - the driver's packets are not counted as the tunnel service's on this PC. Letting UDP through to " + cur + " only, from the tunnel's own port " + listenPort + " (a rule that goes with the engine; filter ids " + f.ServerPermitIds + ")."); }
                        catch (Exception ex) { Log("kill switch: the server rule could not be added - " + ex.Message); }
                    }
                    if (ports.Length > 1 && now >= nextTry && (pi + 1 < ports.Length || keep))
                    {
                        pi = (pi + 1) % ports.Length; if (pi == 0) StartResolve(c.Peers[0].Endpoint);   // a protected run goes round again
                        SwitchPort(c.Peers[0], srv, ports[pi]); nextTry = now.AddSeconds(NextTrySeconds);
                        if (f != null && f.ServerOnlyOn) { try { f.PermitServerOnly(new IPEndPoint(srv.Address, ports[pi]), listenPort); Log("kill switch: the server rule moved to port " + ports[pi] + " (filter ids " + f.ServerPermitIds + ")"); } catch (Exception ex) { Log("kill switch: the server rule could not move - " + ex.Message); } }
                    }
                    else if (keep && ports.Length == 1 && now >= nextTry) { StartResolve(c.Peers[0].Endpoint); nextTry = now.AddSeconds(60); }
                    if (!keep && !answered && waited >= NoAnswerSeconds) { Log(string.Format("giving up: {0} bytes sent, {1} received", lastTx, lastRx)); throw new Exception(NoAnswerText); }
                }
                Log("stopping");
            }
            catch (Exception e)
            {
                if (stop.WaitOne(0)) { Log("stopped while starting (" + e.Message + ")"); return; }   // Stop() cleans up
                Log("failed: " + e.Message);
                // 5.28.9 (CEO, GitHub #61): a session that is protected (it answered, a crash restart, a Reconnect) with the
                // kill switch on never opens the internet by itself - not even when the engine itself fails. It ends like a
                // crash: the filters stay and Windows starts it again (2 / 5 / 15 s); after that the VPN page shows
                // "Blocked" with Reconnect and Turn VPN off.
                if (holdOnFailure && Firewall.CountOurs(name) != 0 && !stop.WaitOne(0))
                {
                    if (!restartsSet && fw != null) Log("protected session: Windows was not set to start the engine again - the block stays, the VPN page offers Reconnect and Turn VPN off");
                    Log("protected session with the kill switch on: the block stays; ending so Windows starts the engine again");
                    Environment.Exit(3);
                }
                failure = e.Message; Status("Failed", e.Message); Cleanup(); Status("Failed", e.Message);
                if (SelfStop != null && !stop.WaitOne(0)) { try { SelfStop(); } catch (Exception) { } }
            }
        }
        // Clean stop (Disconnect, Windows shutting down, a failed start): the kill switch's filters go - also the ones a
        // crashed run left - then the adapter, then the service goes back to start on demand and the marker is deleted.
        void Cleanup()
        {
            lock (gate)   // Stop() and a failing worker may both clean up
            {
                if (keepOnStop)
                {
                    // Control 129 (the VPN update): only this run's handles close; the filters, the marker and the start with
                    // Windows stay, so the internet stays blocked until the new engine takes over.
                    closed = true;
                    try { if (fw != null) fw.Keep(); } catch (Exception) { }
                    fw = null;
                    try { if (adapter != IntPtr.Zero && dll != null) { dll.SetState(adapter, 0); dll.Close(adapter); } } catch (Exception) { }
                    adapter = IntPtr.Zero;
                    Log("stopped for the VPN update: the block, the session marker and the start with Windows stay");
                    return;
                }
                closed = true; bool removed = false;
                using (var lk = WfpLock.Take(name, WfpLock.WaitMs))
                {
                    if (lk.State != WfpLock.Held) Log("kill switch lock: " + lk.Note + " - removing without it");
                    try { if (fw != null) { fw.Dispose(); Log("kill switch off: its filters were removed"); } } catch (Exception e) { Log("kill switch: " + e.Message); }
                    fw = null;
                    try { int n = Firewall.RemoveAll(name); removed = true; if (n > 0) Log("kill switch: removed " + n + " filters an earlier run left"); } catch (Exception e) { Log("kill switch: the filters could not be removed - " + e.Message); }
                }
                try { if (adapter != IntPtr.Zero && dll != null) { dll.SetState(adapter, 0); dll.Close(adapter); } } catch (Exception) { }   // closing removes the adapter, its addresses and routes
                adapter = IntPtr.Zero;
                Disarm(removed);
            }
        }
    }

    // ------------------------------------------------------------------ 5.28.9 (CEO, A1): the free VPN's repair while blocked
    // A free VPN whose key Cloudflare no longer knows never connects, and with the kill switch on nothing on the PC can
    // reach Cloudflare to register a new key - except this engine, which its own service-SID filter lets through. So the
    // administrator helper (Core\Admin\VpnAdmin.ps1, one Windows prompt) leaves a one-shot request in the admin-only Vpn
    // folder and sends control code 130; the engine sends exactly one registration (Cloudflare's /reg, the same fields
    // YUMRAM sends today) and writes Cloudflare's answer, raw and capped, for the helper. No filter is added or changed.
    //   - The request: taken (opened without following links, checked, read and deleted) on one handle; owned by
    //     Administrators or SYSTEM, one link, at most 4 KB, in a folder with no links and admin-only rights; strict fields
    //     only (unknown = refused); at most 60 s old by this PC's clock; its nonce never accepted twice in this run.
    //   - The lookup: 1.1.1.2 port 53 over UDP, a random ID and a random source port; the answer must be ours (ID,
    //     question) and only A records for exactly api.cloudflareclient.com count, public IPv4 addresses only. A CNAME
    //     is not followed (1.1.1.2 answers this name with A records - checked 2026-12-13) - the repair fails instead.
    //   - TLS 1.2 (and 1.3 where Windows has it on) to that address for api.cloudflareclient.com: the certificate must
    //     be valid with no error at all; no proxy, no fallback, nothing global changed in this process.
    //   - Only these sockets are bound to the PC's own network adapter (IP_UNICAST_IF): the tunnel's routes would
    //     otherwise send them into the tunnel that does not work. No route changes.
    //   - The answer: status line, headers, Content-Length or chunked, all checked; 64 KB at most, 20 s at most.
    //   - The log says what was done and how it ended - never the key, the token, the device id or the answer.
    public static class Repair
    {
        public const string Host = "api.cloudflareclient.com", ApiPath = "/v0a1922/reg", ClientVersion = "a-6.3-1922";
        public const int Command = 130, MaxRequestBytes = 4096, MaxAgeSeconds = 60, MaxAheadSeconds = 5, MinGapSeconds = 30;
        public const int MaxDnsAnswer = 512, MaxResponseBytes = 65536, DeadlineSeconds = 20, TotalSeconds = 45, ResultMinutes = 5;
        public static readonly IPAddress DnsServer = IPAddress.Parse("1.1.1.2");
        public static readonly string[] Owners = { "S-1-5-32-544", "S-1-5-18" };
        static readonly string[] Fields = { "v", "nonce", "time", "key", "tos", "ver" };
        static readonly System.Text.RegularExpressions.Regex NonceRx = new System.Text.RegularExpressions.Regex(@"\A[0-9a-f]{32}\z"),
            KeyRx = new System.Text.RegularExpressions.Regex(@"\A[A-Za-z0-9+/]{42}[AEIMQUYcgkosw480]=\z"),
            TosRx = new System.Text.RegularExpressions.Regex(@"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3}Z\z"),
            VerRx = new System.Text.RegularExpressions.Regex(@"\A[0-9]{1,4}(\.[0-9]{1,4}){1,3}\z"),
            TimeRx = new System.Text.RegularExpressions.Regex(@"\A[0-9]{1,12}\z");

        public class Request { public string Nonce, Key, Tos, Version; public long Time; }
        public static long UnixSeconds(DateTime utc) { return (long)(utc - new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc)).TotalSeconds; }

        // The request's text: "name=value" lines (CRLF or LF), each of the six fields exactly once, nothing else, every
        // value strictly checked. A used nonce is refused; an accepted one is remembered (used). why = the reason, else "".
        public static Request Parse(byte[] b, DateTime utcNow, ICollection<string> used, out string why)
        {
            why = "";
            if (b == null || b.Length == 0 || b.Length > MaxRequestBytes) { why = "size"; return null; }
            foreach (byte x in b) if (!(x == 10 || x == 13 || (x >= 0x21 && x <= 0x7E))) { why = "characters"; return null; }
            var f = new Dictionary<string, string>();
            foreach (string raw in Encoding.ASCII.GetString(b).Split('\n'))
            {
                string l = raw.EndsWith("\r") ? raw.Substring(0, raw.Length - 1) : raw;
                if (l.Length == 0) continue;
                if (l.IndexOf('\r') >= 0) { why = "characters"; return null; }
                int eq = l.IndexOf('='); if (eq <= 0) { why = "line"; return null; }
                string k = l.Substring(0, eq), v = l.Substring(eq + 1);
                if (Array.IndexOf(Fields, k) < 0 || f.ContainsKey(k)) { why = "field"; return null; }
                f[k] = v;
            }
            foreach (string k in Fields) if (!f.ContainsKey(k)) { why = "field"; return null; }
            if (f["v"] != "1" || !NonceRx.IsMatch(f["nonce"]) || !TimeRx.IsMatch(f["time"]) || !KeyRx.IsMatch(f["key"]) || !TosRx.IsMatch(f["tos"]) || !VerRx.IsMatch(f["ver"])) { why = "value"; return null; }
            long t = long.Parse(f["time"], System.Globalization.CultureInfo.InvariantCulture), now = UnixSeconds(utcNow);
            if (now - t > MaxAgeSeconds || t - now > MaxAheadSeconds) { why = "expired"; return null; }
            if (used.Contains(f["nonce"])) { why = "used"; return null; }
            used.Add(f["nonce"]);
            var r = new Request(); r.Nonce = f["nonce"]; r.Time = t; r.Key = f["key"]; r.Tos = f["tos"]; r.Version = f["ver"];
            return r;
        }

        // ---- the request file: checked, read and deleted on one handle (never a link followed)
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern Microsoft.Win32.SafeHandles.SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr sa, uint disposition, uint flags, IntPtr template);
        [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetFileInformationByHandle(Microsoft.Win32.SafeHandles.SafeFileHandle h, out BY_HANDLE_FILE_INFORMATION info);
        [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetFileInformationByHandle(Microsoft.Win32.SafeHandles.SafeFileHandle h, int infoClass, ref byte deleteFile, uint size);
        [DllImport("kernel32.dll", SetLastError = true)] static extern bool ReadFile(Microsoft.Win32.SafeHandles.SafeFileHandle h, byte[] buf, uint toRead, out uint read, IntPtr overlapped);
        [DllImport("advapi32.dll")] static extern uint GetSecurityInfo(Microsoft.Win32.SafeHandles.SafeFileHandle h, int objectType, uint info, out IntPtr owner, IntPtr group, IntPtr dacl, IntPtr sacl, out IntPtr sd);
        [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr p);
        [StructLayout(LayoutKind.Sequential, Pack = 4)]
        struct BY_HANDLE_FILE_INFORMATION { public uint Attributes; public uint C1, C2, A1, A2, W1, W2; public uint Volume, SizeHigh, SizeLow, Links, IndexHigh, IndexLow; }
        const uint GENERIC_READ = 0x80000000, DELETE = 0x10000, OPEN_EXISTING = 3, OPEN_REPARSE_POINT = 0x00200000, BACKUP_SEMANTICS = 0x02000000, ATTR_DIRECTORY = 0x10, ATTR_REPARSE = 0x400;

        // The folder: no link anywhere on its path, owned by Administrators or SYSTEM, and nobody else may change it (the
        // rights Protect-VpnFolder gives the Vpn folder). '' when fine. -adminOnly false: tests (a temp folder).
        public static string FolderProblem(string folder, bool adminOnly)
        {
            try
            {
                for (var d = new DirectoryInfo(folder); d != null; d = d.Parent)
                    if ((d.Attributes & FileAttributes.ReparsePoint) != 0) return "a link in the folder's path";
                if (!adminOnly) return "";
                var acl = Directory.GetAccessControl(folder);
                string owner = acl.GetOwner(typeof(System.Security.Principal.SecurityIdentifier)).Value;
                if (Array.IndexOf(Owners, owner) < 0) return "the folder is not the administrators'";
                foreach (System.Security.AccessControl.FileSystemAccessRule r in acl.GetAccessRules(true, true, typeof(System.Security.Principal.SecurityIdentifier)))
                {
                    string sid = r.IdentityReference.Value;
                    if (r.AccessControlType != System.Security.AccessControl.AccessControlType.Allow || Array.IndexOf(Owners, sid) >= 0 || sid == "S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464") continue;
                    if (((int)r.FileSystemRights & 0x500D0156) != 0) return "others may change the folder";   // write, append, attributes, delete, rights, owner, generic write/all
                }
                return "";
            }
            catch (Exception) { return "the folder could not be checked"; }
        }

        // Takes the request at path: opened without following a link, checked, read and deleted on that one handle -
        // deleted whatever the checks say (a link: the link itself, never what it points to). Returns the bytes, or null
        // with why. owners = who may own it (Owners; tests pass their own account).
        public static byte[] Take(string path, string[] owners, out string why)
        {
            why = "";
            var h = CreateFileW(path, GENERIC_READ | DELETE, 0, IntPtr.Zero, OPEN_EXISTING, OPEN_REPARSE_POINT | BACKUP_SEMANTICS, IntPtr.Zero);   // a folder or junction opens too (then refused and deleted)
            if (h.IsInvalid) { int e = Marshal.GetLastWin32Error(); h.Dispose(); why = e == 2 || e == 3 ? "no request" : "the request could not be opened (" + e + ")"; return null; }
            byte[] data = null;
            try
            {
                BY_HANDLE_FILE_INFORMATION fi;
                if (!GetFileInformationByHandle(h, out fi)) why = "the request could not be checked";
                else if ((fi.Attributes & (ATTR_REPARSE | ATTR_DIRECTORY)) != 0) why = "the request is a link";
                else if (fi.Links != 1) why = "the request has more than one name";
                else if (fi.SizeHigh != 0 || fi.SizeLow == 0 || fi.SizeLow > MaxRequestBytes) why = "the request's size";
                else
                {
                    IntPtr owner, sd; string sid = "";
                    if (GetSecurityInfo(h, 1, 1, out owner, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, out sd) == 0)
                    {
                        try { sid = new System.Security.Principal.SecurityIdentifier(owner).Value; } catch (Exception) { }
                        LocalFree(sd);
                    }
                    if (Array.IndexOf(owners, sid) < 0) why = "the request's owner";
                    else
                    {
                        var buf = new byte[fi.SizeLow]; uint got;   // at most 4 KB: one read
                        if (ReadFile(h, buf, (uint)buf.Length, out got, IntPtr.Zero) && got == buf.Length) data = buf; else why = "the request could not be read";
                    }
                }
            }
            finally
            {
                byte del = 1;
                if (!SetFileInformationByHandle(h, 4, ref del, 1)) { if (why.Length == 0) why = "the request could not be deleted"; data = null; }   // FileDispositionInfo
                h.Dispose();   // deleted now, before anything is done
            }
            return why.Length == 0 ? data : null;
        }

        // ---- the lookup
        public static bool IsPublicV4(IPAddress ip)
        {
            if (ip == null || ip.AddressFamily != AddressFamily.InterNetwork) return false;
            byte[] b = ip.GetAddressBytes();
            if (b[0] == 0 || b[0] == 10 || b[0] == 127 || b[0] >= 224) return false;
            if (b[0] == 169 && b[1] == 254) return false;
            if (b[0] == 172 && (b[1] & 0xF0) == 16) return false;
            if (b[0] == 192 && b[1] == 168) return false;
            if (b[0] == 100 && (b[1] & 0xC0) == 64) return false;
            if (b[0] == 192 && b[1] == 0 && (b[2] == 0 || b[2] == 2)) return false;
            if (b[0] == 198 && (b[1] & 0xFE) == 18) return false;
            if ((b[0] == 198 && b[1] == 51 && b[2] == 100) || (b[0] == 203 && b[1] == 0 && b[2] == 113)) return false;
            return true;
        }
        public static byte[] DnsQuery(ushort id, string name)
        {
            var q = new List<byte> { (byte)(id >> 8), (byte)id, 0x01, 0x00, 0, 1, 0, 0, 0, 0, 0, 0 };   // RD; one question
            foreach (string label in name.Split('.')) { q.Add((byte)label.Length); q.AddRange(Encoding.ASCII.GetBytes(label)); }
            q.AddRange(new byte[] { 0, 0, 1, 0, 1 });   // end, type A, class IN
            return q.ToArray();
        }
        // A name at p (labels, or a pointer back - at most 8 jumps), lower case. next = where the record goes on.
        static string DnsName(byte[] r, int len, int p, out int next)
        {
            var sb = new StringBuilder(); next = -1; int jumps = 0;
            while (true)
            {
                if (p >= len) return null;
                int n = r[p];
                if ((n & 0xC0) == 0xC0) { if (p + 1 >= len || ++jumps > 8) return null; if (next < 0) next = p + 2; p = ((n & 0x3F) << 8) | r[p + 1]; continue; }
                if ((n & 0xC0) != 0) return null;
                if (n == 0) { if (next < 0) next = p + 1; return sb.ToString(); }
                if (p + 1 + n > len || sb.Length + n > 253) return null;
                if (sb.Length > 0) sb.Append('.');
                sb.Append(Encoding.ASCII.GetString(r, p + 1, n).ToLowerInvariant()); p += 1 + n;
            }
        }
        // The answer to query (ours: ID, flags, the same question): the public IPv4 addresses of A records for exactly
        // name. A CNAME for it = refused (not followed). null with why when the answer is not usable.
        public static List<IPAddress> ParseDnsAnswer(byte[] r, int len, byte[] query, string name, out string why)
        {
            why = "";
            if (r == null || len < 12 || len > MaxDnsAnswer || len > r.Length) { why = "size"; return null; }
            if (r[0] != query[0] || r[1] != query[1]) { why = "id"; return null; }
            if ((r[2] & 0x80) == 0 || (r[2] & 0x7A) != 0 || (r[3] & 0x0F) != 0) { why = "flags"; return null; }   // answer, standard, not cut, no error
            if (r[4] != 0 || r[5] != 1) { why = "question"; return null; }
            int qlen = query.Length - 12;
            if (len < 12 + qlen) { why = "question"; return null; }
            for (int i = 0; i < qlen; i++) if (r[12 + i] != query[12 + i]) { why = "question"; return null; }
            int an = (r[6] << 8) | r[7], p = 12 + qlen; var ips = new List<IPAddress>(); string want = name.ToLowerInvariant();
            for (int i = 0; i < an; i++)
            {
                int next; string n = DnsName(r, len, p, out next); if (n == null || next + 10 > len) { why = "record"; return null; }
                int type = (r[next] << 8) | r[next + 1], cls = (r[next + 2] << 8) | r[next + 3], rdlen = (r[next + 8] << 8) | r[next + 9];
                int rd = next + 10; if (rd + rdlen > len) { why = "record"; return null; }
                if (n == want && type == 5) { why = "cname"; return null; }
                if (n == want && type == 1 && cls == 1 && rdlen == 4)
                {
                    var ip = new IPAddress(new[] { r[rd], r[rd + 1], r[rd + 2], r[rd + 3] });
                    if (IsPublicV4(ip) && !ips.Contains(ip)) ips.Add(ip);
                }
                p = rd + rdlen;
            }
            if (ips.Count == 0) { why = "no public address"; return null; }
            return ips;
        }
        const int IP_UNICAST_IF = 31;
        // The only sockets bound to an adapter (VpnEngineTest checks that this is the only place).
        static void BindToAdapter(Socket s, int ifIndex) { if (ifIndex > 0) s.SetSocketOption(SocketOptionLevel.IP, (SocketOptionName)IP_UNICAST_IF, IPAddress.HostToNetworkOrder(ifIndex)); }
        static int RandomInt(int from, int to) { var b = new byte[4]; using (var g = System.Security.Cryptography.RandomNumberGenerator.Create()) g.GetBytes(b); return from + (int)(BitConverter.ToUInt32(b, 0) % (uint)(to - from)); }
        public static List<IPAddress> Lookup(int ifIndex, IPEndPoint server, string name, int timeoutMs, out string why)
        {
            why = "no answer";
            ushort id = (ushort)RandomInt(0, 65536); byte[] q = DnsQuery(id, name);
            using (var s = new Socket(AddressFamily.InterNetwork, SocketType.Dgram, ProtocolType.Udp))
            {
                BindToAdapter(s, ifIndex);
                bool bound = false;
                for (int i = 0; i < 8 && !bound; i++) { try { s.Bind(new IPEndPoint(IPAddress.Any, RandomInt(49152, 65536))); bound = true; } catch (SocketException) { } }
                if (!bound) s.Bind(new IPEndPoint(IPAddress.Any, 0));
                var buf = new byte[MaxDnsAnswer + 1]; DateTime end = DateTime.UtcNow.AddMilliseconds(timeoutMs);
                for (int send = 0; send < 2; send++)
                {
                    s.SendTo(q, server); DateTime resend = DateTime.UtcNow.AddMilliseconds(timeoutMs / 2);
                    while (true)
                    {
                        int left = (int)(((resend < end ? resend : end) - DateTime.UtcNow).TotalMilliseconds); if (left <= 0) break;
                        if (!s.Poll(left * 1000, SelectMode.SelectRead)) break;
                        EndPoint from = new IPEndPoint(IPAddress.Any, 0); int n;
                        try { n = s.ReceiveFrom(buf, ref from); } catch (SocketException) { continue; }   // too big, or an ICMP error
                        if (!from.Equals(server)) continue;
                        string w; var ips = ParseDnsAnswer(buf, n, q, name, out w);
                        if (ips != null) { why = ""; return ips; }
                        why = w; if (w == "cname") return null;   // ours, but not usable: wait for a real one (a spoof does not end it)
                    }
                }
            }
            return null;
        }

        // ---- the request to Cloudflare and its answer
        // Byte for byte the fields YUMRAM sends today (ConvertTo-Json -Compress of the same ordered fields).
        public static byte[] Body(Request r, string type)
        {
            return Encoding.ASCII.GetBytes("{\"key\":\"" + r.Key + "\",\"install_id\":\"\",\"fcm_token\":\"\",\"tos\":\"" + r.Tos + "\",\"model\":\"PC\",\"type\":\"" + type + "\",\"locale\":\"en_US\"}");
        }
        public static byte[] HttpRequest(Request r, string type)
        {
            if (type != "Windows" && type != "Android") throw new ArgumentException("type");
            byte[] body = Body(r, type);
            string head = "POST " + ApiPath + " HTTP/1.1\r\nHost: " + Host + "\r\nCF-Client-Version: " + ClientVersion + "\r\nUser-Agent: YUMRAM/" + r.Version +
                "\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: " + body.Length + "\r\nConnection: close\r\n\r\n";
            var all = new byte[head.Length + body.Length]; Encoding.ASCII.GetBytes(head, 0, head.Length, all, 0); Array.Copy(body, 0, all, head.Length, body.Length);
            return all;
        }
        public static bool CertificateOk(object sender, System.Security.Cryptography.X509Certificates.X509Certificate c, System.Security.Cryptography.X509Certificates.X509Chain chain, System.Net.Security.SslPolicyErrors e) { return e == System.Net.Security.SslPolicyErrors.None; }
        static int WindowsBuild() { try { using (var k = Microsoft.Win32.Registry.LocalMachine.OpenSubKey(@"SOFTWARE\Microsoft\Windows NT\CurrentVersion")) { int b; return k != null && int.TryParse(k.GetValue("CurrentBuildNumber") as string, out b) ? b : 0; } } catch (Exception) { return 0; } }
        // TLS 1.2, plus 1.3 on Windows 11 (on Windows 10 asking for 1.3 makes the handshake fail). Not a fallback: one try.
        public static System.Security.Authentication.SslProtocols Protocols() { return System.Security.Authentication.SslProtocols.Tls12 | (WindowsBuild() >= 22000 ? (System.Security.Authentication.SslProtocols)12288 : 0); }

        // Reads an HTTP answer from s: at most MaxResponseBytes in all and until deadline. Returns the body (null with why).
        public static byte[] ReadResponse(Stream s, DateTime deadlineUtc, out int status, out string why)
        {
            status = 0; why = "";
            var rd = new Capped(s, deadlineUtc, MaxResponseBytes);
            try
            {
                string line = rd.Line();
                var m = System.Text.RegularExpressions.Regex.Match(line, @"\AHTTP/1\.[01] ([1-5][0-9]{2})( [\x20-\x7E]*)?\z");
                if (!m.Success) { why = "status line"; return null; }
                status = int.Parse(m.Groups[1].Value, System.Globalization.CultureInfo.InvariantCulture);
                long length = -1; bool chunked = false;
                while (true)
                {
                    string h = rd.Line(); if (h.Length == 0) break;
                    var hm = System.Text.RegularExpressions.Regex.Match(h, @"\A([!#$%&'*+.^_`|~0-9A-Za-z-]+):[ \t]*([\x20-\x7E\t]*?)[ \t]*\z");
                    if (!hm.Success) { why = "header"; return null; }
                    string k = hm.Groups[1].Value.ToLowerInvariant(), v = hm.Groups[2].Value;
                    if (k == "content-length")
                    {
                        long l; if (!System.Text.RegularExpressions.Regex.IsMatch(v, @"\A[0-9]{1,6}\z") || !long.TryParse(v, out l) || l > MaxResponseBytes || (length >= 0 && l != length)) { why = "length"; return null; }
                        length = l;
                    }
                    else if (k == "transfer-encoding") { if (v.ToLowerInvariant() != "chunked" || chunked) { why = "encoding"; return null; } chunked = true; }
                }
                if (chunked && length >= 0) { why = "length"; return null; }
                var body = new MemoryStream();
                if (chunked)
                {
                    while (true)
                    {
                        string sz = rd.Line(); if (!System.Text.RegularExpressions.Regex.IsMatch(sz, @"\A[0-9A-Fa-f]{1,5}\z")) { why = "chunk"; return null; }
                        int n = Convert.ToInt32(sz, 16); if (n > MaxResponseBytes || body.Length + n > MaxResponseBytes) { why = "too big"; return null; }
                        if (n == 0) { while (rd.Line().Length > 0) { } break; }   // trailers, then the end
                        body.Write(rd.Bytes(n), 0, n); if (rd.Line().Length != 0) { why = "chunk"; return null; }
                    }
                }
                else if (length >= 0) body.Write(rd.Bytes((int)length), 0, (int)length);
                else rd.Rest(body);   // Connection: close - until the server closes
                return body.ToArray();
            }
            catch (System.TimeoutException) { why = "timeout"; return null; }
            catch (Exception e) { why = e is InvalidDataException ? e.Message : "connection"; return null; }
        }
        // A reader with a byte cap and a deadline for the whole answer (a server sending one byte a second still ends).
        sealed class Capped
        {
            readonly Stream s; readonly DateTime end; readonly int cap; readonly byte[] buf = new byte[4096]; int pos, len, total;
            public Capped(Stream s, DateTime end, int cap) { this.s = s; this.end = end; this.cap = cap; }
            bool Fill()
            {
                int left = (int)(end - DateTime.UtcNow).TotalMilliseconds; if (left <= 0) throw new System.TimeoutException();
                try { if (s.CanTimeout) s.ReadTimeout = left; } catch (Exception) { }
                int n;
                try { n = s.Read(buf, 0, Math.Min(buf.Length, cap - total + 1)); }
                catch (IOException) { if (DateTime.UtcNow >= end) throw new System.TimeoutException(); throw; }
                if (DateTime.UtcNow >= end) throw new System.TimeoutException();
                if (n <= 0) return false;
                total += n; if (total > cap) throw new InvalidDataException("too big");
                pos = 0; len = n; return true;
            }
            int Next() { if (pos >= len && !Fill()) return -1; return buf[pos++]; }
            public string Line()
            {
                var sb = new StringBuilder();
                while (true)
                {
                    int c = Next(); if (c < 0) throw new InvalidDataException("cut off");
                    if (c == '\r') { if (Next() != '\n') throw new InvalidDataException("line"); return sb.ToString(); }
                    if (c == '\n' || c == 0 || c > 0x7E || sb.Length > 8192) throw new InvalidDataException("line");
                    sb.Append((char)c);
                }
            }
            public byte[] Bytes(int n) { var b = new byte[n]; for (int i = 0; i < n; i++) { int c = Next(); if (c < 0) throw new InvalidDataException("cut off"); b[i] = (byte)c; } return b; }
            public void Rest(Stream to) { int c; while ((c = Next()) >= 0) to.WriteByte((byte)c); }
        }

        // One POST over TLS to ep, the socket bound to adapter ifIndex. Returns the body (status set), or null with why:
        // "connect", "tls", "timeout" or what ReadResponse found. Nothing is tried again here.
        public static byte[] Post(IPEndPoint ep, int ifIndex, string host, byte[] request, int deadlineSeconds, out int status, out string why)
        {
            status = 0; why = "connect"; DateTime end = DateTime.UtcNow.AddSeconds(deadlineSeconds);
            var sock = new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp);
            using (var watchdog = new Timer(delegate (object o) { try { sock.Close(); } catch (Exception) { } }, null, deadlineSeconds * 1000, Timeout.Infinite))
            {
                try
                {
                    BindToAdapter(sock, ifIndex); sock.NoDelay = true;
                    IAsyncResult ar = sock.BeginConnect(ep, null, null);
                    if (!ar.AsyncWaitHandle.WaitOne(Math.Max(1, (int)(end - DateTime.UtcNow).TotalMilliseconds))) { why = "timeout"; return null; }
                    sock.EndConnect(ar);
                    using (var ns = new NetworkStream(sock, true))
                    using (var ssl = new System.Net.Security.SslStream(ns, false, CertificateOk))
                    {
                        ns.ReadTimeout = ns.WriteTimeout = Math.Max(1, (int)(end - DateTime.UtcNow).TotalMilliseconds);
                        why = "tls";
                        // No revocation check (the last argument, accepted by the CEO for 5.28.9): checking would mean more
                        // connections to the certificate makers' lists, and the kill switch blocks every one of them while it
                        // repairs - the check could only fail. What IS checked: the chain to a root Windows trusts, the name
                        // (api.cloudflareclient.com) and the dates (CertificateOk accepts no error at all). Abusing a revoked
                        // certificate would also need someone on the path at that moment. Nothing of the user's is sent here,
                        // and the server address stays the old one (New-VpnRepairedConfigText), so a wrong key only fails to connect.
                        // (Read it all again if the repair ever takes the server's address from this answer.)
                        ssl.AuthenticateAsClient(host, null, Protocols(), false);
                        if (!ssl.IsAuthenticated || !ssl.IsEncrypted) return null;
                        why = "connection"; ssl.Write(request, 0, request.Length); ssl.Flush();
                        return ReadResponse(ssl, end, out status, out why);
                    }
                }
                catch (Exception) { if (DateTime.UtcNow >= end.AddMilliseconds(-300)) why = "timeout"; return null; }   // the read timeout ends just before the deadline
                finally { try { sock.Close(); } catch (Exception) { } }
            }
        }

        // ---- the PC's own adapter: up, with an IPv4 default gateway, not this tunnel or another VPN's (WireGuard,
        // Wintun), lowest interface metric first. 0 when there is none.
        public static int PhysicalAdapter(ulong tunnelLuid)
        {
            int best = 0; uint bestMetric = uint.MaxValue; uint tun = tunnelLuid != 0 ? Net.Index(tunnelLuid) : 0;
            foreach (var n in System.Net.NetworkInformation.NetworkInterface.GetAllNetworkInterfaces())
            {
                try
                {
                    if (n.OperationalStatus != System.Net.NetworkInformation.OperationalStatus.Up) continue;
                    var t = n.NetworkInterfaceType;
                    if (t == System.Net.NetworkInformation.NetworkInterfaceType.Loopback || t == System.Net.NetworkInformation.NetworkInterfaceType.Tunnel) continue;
                    string d = (n.Description ?? "") + " " + (n.Name ?? "");
                    if (d.IndexOf("WireGuard", StringComparison.OrdinalIgnoreCase) >= 0 || d.IndexOf("Wintun", StringComparison.OrdinalIgnoreCase) >= 0 || (n.Name ?? "").StartsWith("YUMRAM ", StringComparison.Ordinal)) continue;
                    var p = n.GetIPProperties(); var v4 = p.GetIPv4Properties(); if (v4 == null || (uint)v4.Index == tun) continue;
                    bool gw = false; foreach (var g in p.GatewayAddresses) if (g.Address.AddressFamily == AddressFamily.InterNetwork && !g.Address.Equals(IPAddress.Any)) gw = true;
                    if (!gw) continue;
                    uint metric = Net.MetricOfIndex((uint)v4.Index);
                    if (metric < bestMetric) { bestMetric = metric; best = v4.Index; }
                }
                catch (Exception) { }
            }
            return best;
        }

        // The whole registration: adapter, lookup, then one POST per address and type ("Windows" first, "Android" when
        // Cloudflare refused it - as YUMRAM does today). outcome: "ok", "adapter", "dns", "tls", "connect", "timeout",
        // "http" (status set) or "answer". log gets the steps (no data).
        public static byte[] Register(Request r, ulong tunnelLuid, Action<string> log, out string outcome, out int status, out string type)
        {
            status = 0; type = ""; DateTime end = DateTime.UtcNow.AddSeconds(TotalSeconds);   // the helper waits 60 s
            int idx = PhysicalAdapter(tunnelLuid);
            if (idx == 0) { outcome = "adapter"; log("repair: no network adapter with internet besides the tunnel"); return null; }
            string why; var ips = Lookup(idx, new IPEndPoint(DnsServer, 53), Host, 4000, out why);
            if (ips == null) { outcome = "dns"; log("repair: the registration server's address could not be looked up (" + why + ")"); return null; }
            log("repair: looked up the registration server (" + ips.Count + " address" + (ips.Count == 1 ? "" : "es") + ")");
            outcome = "connect";
            foreach (string t in new[] { "Windows", "Android" })
            {
                byte[] req = HttpRequest(r, t);
                for (int i = 0; i < ips.Count && i < 2; i++)
                {
                    int left = (int)(end - DateTime.UtcNow).TotalSeconds; if (left < 3) { outcome = "timeout"; log("repair: out of time"); return null; }
                    int st; byte[] body = Post(new IPEndPoint(ips[i], 443), idx, Host, req, Math.Min(DeadlineSeconds, left), out st, out why);
                    if (body == null)
                    {
                        outcome = why == "tls" ? "tls" : why == "timeout" ? "timeout" : why == "connect" ? "connect" : "answer";
                        log("repair: registration (" + t + ") ended: " + outcome);
                        if (outcome == "tls" || outcome == "answer") return null;   // no fallback after a bad certificate or answer
                        continue;   // could not connect: the other address
                    }
                    status = st; type = t;
                    if (st == 200 || st == 201) { outcome = "ok"; log("repair: registered (HTTP " + st + ")"); return body; }
                    outcome = "http"; log("repair: registration (" + t + ") refused (HTTP " + st + ")");
                    break;   // refused: the next type
                }
                if (outcome != "http") return null;
            }
            return null;
        }

        // The result for the helper: <tunnel>.repair-<nonce>.result in the Vpn folder, a new file (never over another).
        public static string ResultPath(string folder, string tunnel, string nonce) { return Path.Combine(folder, tunnel + ".repair-" + nonce + ".result"); }
        public static void WriteResult(string path, string nonce, string outcome, int status, string type, byte[] body)
        {
            string head = "YUMRAM repair result 1\r\nnonce=" + nonce + "\r\noutcome=" + outcome + "\r\nstatus=" + status + "\r\ntype=" + type + "\r\n\r\n";
            using (var fs = new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            {
                byte[] h = Encoding.ASCII.GetBytes(head); fs.Write(h, 0, h.Length);
                if (body != null && outcome == "ok") fs.Write(body, 0, body.Length);
                fs.Flush(true);
            }
        }
        // Results older than ResultMinutes (the helper did not pick one up) are deleted - plain files only.
        public static void RemoveOldResults(string folder, string tunnel)
        {
            try
            {
                foreach (string f in Directory.GetFiles(folder, tunnel + ".repair-*.result"))
                    try { if ((File.GetAttributes(f) & FileAttributes.ReparsePoint) == 0 && (DateTime.UtcNow - File.GetLastWriteTimeUtc(f)).TotalMinutes > ResultMinutes) File.Delete(f); } catch (Exception) { }
            }
            catch (Exception) { }
        }
    }
    // One repair at a time, at least MinGapSeconds between two.
    public sealed class RepairGate
    {
        int busy; DateTime last = DateTime.MinValue;
        public bool TryEnter() { return Interlocked.CompareExchange(ref busy, 1, 0) == 0; }
        public void Leave() { Interlocked.Exchange(ref busy, 0); }
        public bool TooSoon(DateTime utcNow) { return (utcNow - last).TotalSeconds < Repair.MinGapSeconds; }
        public void Started(DateTime utcNow) { last = utcNow; }
    }

    // ------------------------------------------------------------------ the Windows service ("YumTunnel$<name>")
    public class TunnelService : ServiceBase
    {
        public const int PreshutdownControl = 15;   // SERVICE_CONTROL_PRESHUTDOWN
        readonly Tunnel t;
        public TunnelService(string name)
        {
            ServiceName = "YumTunnel$" + name; CanStop = true; CanShutdown = true; CanHandlePowerEvent = true; t = new Tunnel(name);
            t.SelfStop = delegate { new Thread(delegate () { try { Stop(); } catch (Exception) { } }) { IsBackground = true }.Start(); };
            // 5.28.9 (CEO): also accept PRESHUTDOWN (.NET Framework's ServiceBase has no switch for it); it arrives as a custom
            // control and is handled like a shutdown.
            try
            {
                var fi = typeof(ServiceBase).GetField("acceptedCommands", System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic);
                if (fi != null) fi.SetValue(this, (int)fi.GetValue(this) | 0x100);   // SERVICE_ACCEPT_PRESHUTDOWN
            }
            catch (Exception) { }
        }
        protected override void OnStart(string[] args) { t.UserStart = args != null && Array.IndexOf(args, "connect") >= 0; t.Start(); }
        protected override void OnStop() { t.Note("control: stop"); t.Stop(); }
        protected override void OnShutdown() { t.Note("control: shutdown"); t.Stop(); }
        // 5.28.9: 128 = reconnect in place; 15 = preshutdown; any other code is ignored.
        protected override void OnCustomCommand(int command)
        {
            if (command == PreshutdownControl) { t.Note("control: preshutdown - stopping as on shutdown"); try { Stop(); } catch (Exception) { t.Stop(); } return; }
            if (Tunnel.IsReconnect(command)) t.Reconnect();
            else if (command == Tunnel.StopKeepBlockCommand && t.StopForUpdate()) { try { Stop(); } catch (Exception) { t.Stop(); } }
            else if (command == Repair.Command) t.QueueRepair();   // 5.28.9 (A1): only queued here - the work runs on its own thread
        }
        protected override bool OnPowerEvent(PowerBroadcastStatus s)
        {
            if (s == PowerBroadcastStatus.Suspend) t.Suspending();
            else if (s == PowerBroadcastStatus.ResumeAutomatic || s == PowerBroadcastStatus.ResumeSuspend || s == PowerBroadcastStatus.ResumeCritical) t.Resumed(s.ToString());
            return true;
        }
    }

    // ------------------------------------------------------------------ 5.28.9 (GitHub #61): administrator tools
    // "--block", "--unblock" and "--boot-cleanup" take exactly one more argument, a tunnel name VpnAdmin.ps1 also allows,
    // and nothing else. Their log: ProgramData\YUMRAM\VpnStatus\YumTunnel-tools.log (no keys).
    public static class Tools
    {
        public const int Done = 0, Failed = 1, NothingToDo = 2;
        public const string UnblockServiceName = "YumTunnelUnblock";
        // 5.28.9.2 (probe65): a top-level name. "\YUMRAM\..." needs a task folder YUMRAM, but YUMRAM's no-prompt start is a
        // task named "\YUMRAM" - Windows cannot make the folder ("The system cannot find the path specified").
        public static string TaskName(string tunnel) { return @"\YUMRAM VPN boot cleanup " + tunnel; }
        // The 5.28.9.1 name: only ever deleted (on a PC without the no-prompt start it could have been made), never created.
        public static string OldTaskName(string tunnel) { return @"\YUMRAM\VPN boot cleanup " + tunnel; }
        public static string ArgsProblem(string[] args)
        {
            if (args == null || args.Length != 2 || (args[0] != "--block" && args[0] != "--unblock" && args[0] != "--boot-cleanup")) return "use: --block, --unblock or --boot-cleanup with one tunnel name";
            if (!KillSwitch.ValidName(args[1])) return "the tunnel name is not allowed";
            return null;
        }
        static readonly object logGate = new object();
        public static void Log(string s)
        {
            Console.WriteLine(s);
            try
            {
                lock (logGate)
                {
                    Directory.CreateDirectory(Tunnel.StatusRoot); string f = Path.Combine(Tunnel.StatusRoot, "YumTunnel-tools.log");
                    if (File.Exists(f) && new FileInfo(f).Length > 256 * 1024) { File.Copy(f, f + ".1", true); File.Delete(f); }
                    File.AppendAllText(f, DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss.fff") + "  " + s + "\r\n", new UTF8Encoding(false));
                }
            }
            catch (Exception) { }
        }
        static string MarkerOf(string tunnel) { return Path.Combine(Tunnel.StatusRoot, tunnel + ".session"); }
        static void DeleteMarker(string tunnel) { try { if (File.Exists(MarkerOf(tunnel))) { File.Delete(MarkerOf(tunnel)); Log(tunnel + ": session marker removed"); } } catch (Exception e) { Log(tunnel + ": the session marker could not be removed - " + e.Message); } }

        // --unblock <name>: that tunnel's kill switch goes (any state), then its marker.
        public static int Unblock(string name)
        {
            using (var lk = WfpLock.Take(name, WfpLock.WaitMs))
            {
                if (lk.State == WfpLock.Busy) { Log("BAD unblock " + name + ": " + lk.Note); return Failed; }
                if (lk.State == WfpLock.Untrusted) Log("unblock " + name + ": " + lk.Note + " - going on without it");
                try { int n = Firewall.RemoveAll(name); Log("OK unblock " + name + ": removed " + n + " filters"); }
                catch (Exception e) { Log("BAD unblock " + name + ": " + e.Message); return Failed; }
                DeleteMarker(name);
                return Done;
            }
        }

        // --block <name>: the tunnel's kill switch as its engine makes it, before an engine update stops the old engine, so
        // nothing leaks meanwhile. The service is permitted by the program its service runs (an older engine that still
        // runs from there stays allowed) - by program only: an older engine's process has no service SID. The session marker
        // (this Windows start) is written first; the service is NOT set to start with Windows (the update step does that).
        public static int Block(string name)
        {
            using (var lk = WfpLock.Take(name, WfpLock.WaitMs))
            {
                if (lk.State == WfpLock.Busy) { Log("BAD block " + name + ": " + lk.Note); return Failed; }
                if (lk.State == WfpLock.Untrusted) Log("block " + name + ": " + lk.Note + " - going on without it");
                try
                {
                    WgConfig c = WgConfig.Parse(File.ReadAllText(Path.Combine(Tunnel.Root, name + ".conf")));
                    bool allowLan, killSwitch; Tunnel.ReadOptions(name, out allowLan, out killSwitch);
                    if (!killSwitch || !(c.FullTunnel4 || c.FullTunnel6)) { Log("OK block " + name + ": this tunnel has no kill switch - nothing added"); return Done; }
                    string exe = ServiceControl.ProgramOf(ServiceControl.ImagePath("YumTunnel$" + name));
                    if (exe.Length == 0 || !File.Exists(exe)) throw new Exception("the tunnel's service program was not found");
                    ulong luid = Net.LuidOfAlias("YUMRAM " + name);
                    if (c.Peers.Count > 0 && !string.IsNullOrEmpty(c.Peers[0].Endpoint)) { try { IPEndPoint ep = Tunnel.Resolve(c.Peers[0].Endpoint); if (ep != null) Tunnel.SaveServer(name, c.Peers[0].Endpoint, ep); } catch (Exception) { } }
                    Tunnel.WriteMarkerFor(name);
                    var fw = new Firewall(name, luid, exe, null, c.Dns, allowLan); int n = fw.Count, old = fw.Replaced; fw.Keep();
                    Log("OK block " + name + ": " + n + " filters (allowed: " + exe + (luid != 0 ? ", and the tunnel adapter" : "; no tunnel adapter found") + ")" + (old > 0 ? "; replaced " + old : ""));
                    return Done;
                }
                catch (Exception e) { Log("BAD block " + name + ": " + e.Message); return Failed; }
            }
        }

        // --boot-cleanup <name> (a one-time SYSTEM task at Windows start, set up by the update step): when the tunnel's
        // marker is from an EARLIER Windows start and its service is stopped, its kill switch goes, then the marker, and the
        // service goes back to start on demand. Otherwise nothing. The task is deleted in every case.
        public static int BootCleanup(string name)
        {
            int code = NothingToDo;
            try
            {
                using (var lk = WfpLock.Take(name, WfpLock.WaitMs))
                {
                    if (lk.State == WfpLock.Busy) { Log("boot cleanup " + name + ": " + lk.Note); code = Failed; }
                    else
                    {
                        if (lk.State == WfpLock.Untrusted) Log("boot cleanup " + name + ": " + lk.Note + " - going on without it");
                        int age = Tunnel.MarkerBoot(MarkerOf(name)); bool stopped = ServiceControl.IsStopped("YumTunnel$" + name);
                        if (age == 2 && stopped)
                        {
                            int n = Firewall.RemoveAll(name);
                            DeleteMarker(name);
                            try { if (ServiceControl.StartType("YumTunnel$" + name) == ServiceControl.Auto) ServiceControl.SetStart("YumTunnel$" + name, ServiceControl.Demand); } catch (Exception e) { Log("boot cleanup " + name + ": start type not changed - " + e.Message); }
                            Log("boot cleanup " + name + ": removed " + n + " filters (marker from an earlier Windows start, service stopped)");
                            code = Done;
                        }
                        else Log("boot cleanup " + name + ": nothing to do (marker: " + (age == 0 ? "none" : age == 1 ? "this Windows start" : "earlier start") + ", service " + (stopped ? "stopped" : "not stopped") + ")");
                    }
                }
            }
            catch (Exception e) { Log("boot cleanup " + name + " failed: " + e.Message); code = Failed; }
            finally
            {
                // 5.28.9.2: this task, and a task with the 5.28.9.1 name if one was ever made (it would run at every start).
                foreach (string task in new[] { TaskName(name), OldTaskName(name) })
                {
                    try
                    {
                        var psi = new System.Diagnostics.ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "schtasks.exe"), "/Delete /TN \"" + task + "\" /F") { CreateNoWindow = true, UseShellExecute = false };
                        var p = System.Diagnostics.Process.Start(psi);
                        if (p != null) { if (!p.WaitForExit(30000)) { try { p.Kill(); } catch (Exception) { } Log("boot cleanup " + name + ": deleting the task " + task + " timed out"); } else Log("boot cleanup " + name + ": task " + task + " deleted (schtasks exit " + p.ExitCode + ")"); }
                    }
                    catch (Exception e) { Log("boot cleanup " + name + ": the task " + task + " could not be deleted - " + e.Message); }
                }
            }
            return code;
        }
    }

    // ------------------------------------------------------------------ 5.28.9 (GitHub #61): "YumTunnelUnblock"
    // A separate LocalSystem service (start on demand) the user may start: "Turn VPN off" with no prompt when filters are
    // there but no engine runs (a failed update, a crash after the restarts ran out, an older engine). It takes no
    // arguments and ignores start arguments; its only job is Firewall.RemoveStopped, then it stops. Only an explicit
    // user action starts it - nothing in the engine does.
    public class UnblockService : ServiceBase
    {
        public UnblockService() { ServiceName = Tools.UnblockServiceName; CanStop = false; AutoLog = false; }
        protected override void OnStart(string[] args)   // args ignored
        {
            new Thread(delegate ()
            {
                try
                {
                    Tools.Log("unblock service: started");
                    bool busy; int n = Firewall.RemoveStopped(delegate (string tunnel) { return ServiceControl.IsStopped("YumTunnel$" + tunnel); }, delegate (string s) { Tools.Log("unblock service: " + s); },
                        delegate (string tunnel) { Program.UnblockedOne(tunnel); }, out busy);
                    Tools.Log("unblock service: done, " + n + " filters removed" + (busy ? " (a tunnel was busy and left as it is)" : ""));
                    if (busy) ExitCode = 1;
                }
                catch (Exception e) { Tools.Log("unblock service: failed - " + e.Message); ExitCode = 1; }
                try { Stop(); } catch (Exception) { }
            }) { IsBackground = true }.Start();
        }
    }

    public static class Program
    {
        // YumTunnelUnblock removed this tunnel's block: a crash restart Windows may still have pending stays off (<name>.off,
        // the service back to start on demand), then the marker goes.
        internal static void UnblockedOne(string tunnel)
        {
            try { File.WriteAllText(Tunnel.OffFileOf(tunnel), "off", new UTF8Encoding(false)); } catch (Exception e) { Tools.Log("unblock service: " + tunnel + ": the off note could not be written - " + e.Message); }
            try { if (ServiceControl.StartType("YumTunnel$" + tunnel) == ServiceControl.Auto) ServiceControl.SetStart("YumTunnel$" + tunnel, ServiceControl.Demand); } catch (Exception e) { Tools.Log("unblock service: " + tunnel + ": start on demand could not be set - " + e.Message); }
            // 5.28.9 (QA): an update mark a failed update left goes too - the next Connect is a fresh one.
            try { string pf = Path.Combine(Tunnel.StatusRoot, tunnel + ".protect"); if (File.Exists(pf)) { File.Delete(pf); Tools.Log("unblock service: " + tunnel + ": update mark removed"); } } catch (Exception e) { Tools.Log("unblock service: " + tunnel + ": the update mark could not be removed - " + e.Message); }
            try { string m = Path.Combine(Tunnel.StatusRoot, tunnel + ".session"); if (File.Exists(m)) { File.Delete(m); Tools.Log("unblock service: " + tunnel + ": session marker removed"); } } catch (Exception e) { Tools.Log("unblock service: " + tunnel + ": the marker could not be removed - " + e.Message); }
        }
        public static int Main(string[] args)
        {
            if (args.Length >= 2 && args[0] == "--check")   // parse a config and build the blob (no driver, no admin)
            {
                try { var c = WgConfig.Parse(File.ReadAllText(args[1])); Console.WriteLine("OK peers={0} bytes={1} full={2}", c.Peers.Count, Blob.SizeOf(c), c.FullTunnel4 || c.FullTunnel6); return 0; }
                catch (Exception e) { Console.WriteLine("BAD " + e.Message); return 1; }
            }
            if (args.Length >= 1 && args[0] == "--layout") { Console.WriteLine(Blob.Layout()); return 0; }
            // 5.28.9 (GitHub #61): administrator tools (0 = done, 1 = failed or busy, 2 = nothing to do) and the unblock service.
            if (args.Length >= 1 && (args[0] == "--block" || args[0] == "--unblock" || args[0] == "--boot-cleanup"))
            {
                string bad = Tools.ArgsProblem(args); if (bad != null) { Console.WriteLine("BAD " + bad); return Tools.Failed; }
                if (args[0] == "--block") return Tools.Block(args[1]);
                if (args[0] == "--unblock") return Tools.Unblock(args[1]);
                return Tools.BootCleanup(args[1]);
            }
            if (args.Length >= 1 && args[0] == "--unblock-service")
            {
                if (args.Length != 1) return 2;
                ServiceBase.Run(new UnblockService());
                return 0;
            }
            if (args.Length != 1 || !KillSwitch.ValidName(args[0])) return 2;
            ServiceBase.Run(new TunnelService(args[0]));
            return 0;
        }
    }
}
