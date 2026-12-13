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
//     (port 53) only to the tunnel's DNS servers, so lookups cannot leak. The filters live in a dynamic WFP session:
//     they vanish when the service stops. Modelled on wireguard-windows' tunnel/firewall rules.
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

        static readonly Guid L_CONNECT4 = new Guid("c38d57d1-05a7-4c33-904f-7fbceee60e82"), L_ACCEPT4 = new Guid("e1cd9fe7-f4b5-4273-96c0-592e487b8650");
        static readonly Guid L_CONNECT6 = new Guid("4a72393b-319f-44bc-84c3-ba54dcb3b6b4"), L_ACCEPT6 = new Guid("a3b42c97-9f04-4672-b87e-cee9c483257f");
        static readonly Guid C_LOCAL_IF = new Guid("4cd62a49-59c3-4969-b7f3-bda5d32890a4"), C_REMOTE_ADDR = new Guid("b235ae9a-1d64-49b8-a44c-5ff3d9095045");
        static readonly Guid C_PROTOCOL = new Guid("3971ef2b-623e-4f9a-8cb1-6e79b806b9a7"), C_LOCAL_PORT = new Guid("0c1ba1af-5765-453f-af22-a8f791ac775b");
        static readonly Guid C_REMOTE_PORT = new Guid("c35a604d-d22b-4e1a-91b4-68f674ee674b"), C_APP_ID = new Guid("d78e1e87-8644-4ea5-9437-d809ecefc971");
        static readonly Guid C_FLAGS = new Guid("632ce23b-5167-435c-86d7-e903684aa80c");
        const uint T_UINT8 = 1, T_UINT16 = 2, T_UINT32 = 3, T_UINT64 = 4, T_ARRAY16 = 11, T_BLOB = 12, T_V4MASK = 0x100;
        const uint M_EQUAL = 0, M_FLAGS_ALL = 6, PERMIT = 0x1002, BLOCK = 0x1001;

        internal static string Sizes() { return string.Format("filter={0} cond={1} session={2} sublayer={3} provider={4}", Marshal.SizeOf(typeof(FILTER)), Marshal.SizeOf(typeof(CONDITION)), Marshal.SizeOf(typeof(SESSION)), Marshal.SizeOf(typeof(SUBLAYER)), Marshal.SizeOf(typeof(PROVIDER))); }
        IntPtr engine; Guid provider = Guid.NewGuid(), sublayer = Guid.NewGuid(); List<IntPtr> mem = new List<IntPtr>(); public int Count;
        IntPtr Str(string s) { IntPtr p = Marshal.StringToHGlobalUni(s); mem.Add(p); return p; }
        IntPtr Alloc(int n) { IntPtr p = Marshal.AllocHGlobal(n); mem.Add(p); return p; }
        DISPLAY Disp(string n) { var d = new DISPLAY(); d.Name = Str(n); d.Description = Str("YUMRAM VPN kill switch"); return d; }
        static void Ok(uint e, string what) { if (e != 0) throw new Exception("kill switch: " + what + " failed (0x" + e.ToString("X8") + ")"); }

        CONDITION Cond(Guid field, uint match, uint type, IntPtr value) { var c = new CONDITION(); c.Field = field; c.Match = match; c.Value.Type = type; c.Value.Value = value; return c; }
        IntPtr U64(ulong v) { IntPtr p = Alloc(8); Marshal.WriteInt64(p, (long)v); return p; }
        IntPtr V4Mask(uint addrHost, uint maskHost) { IntPtr p = Alloc(8); Marshal.WriteInt32(p, 0, (int)addrHost); Marshal.WriteInt32(p, 4, (int)maskHost); return p; }

        ulong Add(string name, Guid layer, byte weight, uint action, params CONDITION[] conds)
        {
            var f = new FILTER(); f.Key = Guid.NewGuid(); f.Display = Disp(name); f.Flags = action == PERMIT ? 8u : 0u;   // CLEAR_ACTION_RIGHT on permits
            f.ProviderKey = Alloc(16); Marshal.StructureToPtr(provider, f.ProviderKey, false);
            f.Layer = layer; f.SubLayer = sublayer; f.Weight.Type = T_UINT8; f.Weight.Value = (IntPtr)weight; f.Action.Type = action;
            f.NumConditions = (uint)conds.Length;
            if (conds.Length > 0) { int sz = Marshal.SizeOf(typeof(CONDITION)); f.Conditions = Alloc(sz * conds.Length); for (int i = 0; i < conds.Length; i++) Marshal.StructureToPtr(conds[i], f.Conditions + i * sz, false); }
            ulong id; Ok(FwpmFilterAdd0(engine, ref f, IntPtr.Zero, out id), name); Count++;
            return id;
        }
        void Both4(string name, byte w, uint act, params CONDITION[] c) { Add(name + " (out, IPv4)", L_CONNECT4, w, act, c); Add(name + " (in, IPv4)", L_ACCEPT4, w, act, c); }
        void Both6(string name, byte w, uint act, params CONDITION[] c) { Add(name + " (out, IPv6)", L_CONNECT6, w, act, c); Add(name + " (in, IPv6)", L_ACCEPT6, w, act, c); }

        static uint HostOrder(IPAddress ip) { byte[] b = ip.GetAddressBytes(); return (uint)(b[0] << 24 | b[1] << 16 | b[2] << 8 | b[3]); }

        // 5.28.8 (CEO: "needs to be secure"): only when the driver's packets are NOT counted as the tunnel service's (the
        // rule at weight 15 then never matches them and nothing reaches the server - seen as 0 bytes sent), the engine lets
        // UDP through to the server's address AND the one port in use, nothing else: no other port, no other address, no
        // TCP. A port switch moves it; it goes with the service like every filter here.
        readonly List<ulong> serverPermit = new List<ulong>();
        [DllImport("fwpuclnt.dll")] static extern uint FwpmFilterDeleteById0(IntPtr engine, ulong id);
        public void PermitServerOnly(IPEndPoint ep)
        {
            Ok(FwpmTransactionBegin0(engine, 0), "transaction");
            try
            {
                foreach (ulong id in serverPermit) Ok(FwpmFilterDeleteById0(engine, id), "removing the old server rule");
                serverPermit.Clear();
                var udp = Cond(C_PROTOCOL, M_EQUAL, T_UINT8, (IntPtr)17); var port = Cond(C_REMOTE_PORT, M_EQUAL, T_UINT16, (IntPtr)ep.Port);
                CONDITION addr;
                if (ep.AddressFamily == AddressFamily.InterNetwork) addr = Cond(C_REMOTE_ADDR, M_EQUAL, T_UINT32, (IntPtr)(long)HostOrder(ep.Address));
                else { IntPtr a16 = Alloc(16); Marshal.Copy(ep.Address.GetAddressBytes(), 0, a16, 16); addr = Cond(C_REMOTE_ADDR, M_EQUAL, T_ARRAY16, a16); }
                bool v4 = ep.AddressFamily == AddressFamily.InterNetwork;
                serverPermit.Add(Add("Permit the VPN server's address and port (out)", v4 ? L_CONNECT4 : L_CONNECT6, 15, PERMIT, udp, addr, port));
                serverPermit.Add(Add("Permit the VPN server's address and port (in)", v4 ? L_ACCEPT4 : L_ACCEPT6, 15, PERMIT, udp, addr, port));
                Ok(FwpmTransactionCommit0(engine), "commit");
            }
            catch { FwpmTransactionAbort0(engine); throw; }
        }
        public bool ServerOnlyOn { get { return serverPermit.Count > 0; } }

        public Firewall(ulong luid, string exePath, List<IPAddress> dns, bool allowLan)
        {
            var s = new SESSION(); s.Display = Disp("YUMRAM VPN"); s.Flags = 1; s.TxnWaitTimeout = 0xFFFFFFFF;   // FWPM_SESSION_FLAG_DYNAMIC: filters go when the service stops
            Ok(FwpmEngineOpen0(IntPtr.Zero, 10, IntPtr.Zero, ref s, out engine), "opening the filtering engine");
            Ok(FwpmTransactionBegin0(engine, 0), "transaction");
            try
            {
                var p = new PROVIDER(); p.Key = provider; p.Display = Disp("YUMRAM"); Ok(FwpmProviderAdd0(engine, ref p, IntPtr.Zero), "provider");
                var sl = new SUBLAYER(); sl.Key = sublayer; sl.Display = Disp("YUMRAM VPN filters"); sl.ProviderKey = Alloc(16); Marshal.StructureToPtr(provider, sl.ProviderKey, false); sl.Weight = 0xFFFF;
                Ok(FwpmSubLayerAdd0(engine, ref sl, IntPtr.Zero), "sublayer");

                // 15: the tunnel service itself (the driver's encrypted UDP to the server goes out under this process).
                IntPtr app; Ok(FwpmGetAppIdFromFileName0(exePath, out app), "app id");
                try
                {
                    var b = (BLOB)Marshal.PtrToStructure(app, typeof(BLOB)); IntPtr copy = Alloc(16 + (int)b.Size); byte[] data = new byte[b.Size]; Marshal.Copy(b.Data, data, 0, data.Length);
                    Marshal.Copy(data, 0, copy + 16, data.Length); Marshal.WriteInt32(copy, 0, (int)b.Size); Marshal.WriteIntPtr(copy, 8, copy + 16);
                    var c = Cond(C_APP_ID, M_EQUAL, T_BLOB, copy); Both4("Permit the YUMRAM tunnel service", 15, PERMIT, c); Both6("Permit the YUMRAM tunnel service", 15, PERMIT, c);
                }
                finally { FwpmFreeMemory0(ref app); }
                // 15/14: DNS only to the tunnel's DNS servers (no leaks through Windows asking every adapter).
                foreach (IPAddress d in dns)
                {
                    if (d.AddressFamily == AddressFamily.InterNetwork) Both4("Permit DNS to the tunnel's server", 15, PERMIT, Cond(C_REMOTE_ADDR, M_EQUAL, T_UINT32, (IntPtr)(long)HostOrder(d)));
                    else { IntPtr a16 = Alloc(16); Marshal.Copy(d.GetAddressBytes(), 0, a16, 16); Both6("Permit DNS to the tunnel's server", 15, PERMIT, Cond(C_REMOTE_ADDR, M_EQUAL, T_ARRAY16, a16)); }
                }
                foreach (byte proto in new byte[] { 17, 6 })
                {
                    var cp = Cond(C_PROTOCOL, M_EQUAL, T_UINT8, (IntPtr)proto); var c53 = Cond(C_REMOTE_PORT, M_EQUAL, T_UINT16, (IntPtr)53);
                    Add("Block other DNS (out, IPv4)", L_CONNECT4, 14, BLOCK, cp, c53); Add("Block other DNS (out, IPv6)", L_CONNECT6, 14, BLOCK, cp, c53);
                }
                // 13: loopback.  12: the tunnel, DHCP, IPv6 neighbour discovery, optionally the local network.
                var lo = Cond(C_FLAGS, M_FLAGS_ALL, T_UINT32, (IntPtr)1); Both4("Permit loopback", 13, PERMIT, lo); Both6("Permit loopback", 13, PERMIT, lo);
                var tun = Cond(C_LOCAL_IF, M_EQUAL, T_UINT64, U64(luid)); Both4("Permit the tunnel", 12, PERMIT, tun); Both6("Permit the tunnel", 12, PERMIT, tun);
                var udp = Cond(C_PROTOCOL, M_EQUAL, T_UINT8, (IntPtr)17);
                Add("Permit DHCP (out, IPv4)", L_CONNECT4, 12, PERMIT, udp, Cond(C_LOCAL_PORT, M_EQUAL, T_UINT16, (IntPtr)68), Cond(C_REMOTE_PORT, M_EQUAL, T_UINT16, (IntPtr)67));
                Add("Permit DHCP (in, IPv4)", L_ACCEPT4, 12, PERMIT, udp, Cond(C_LOCAL_PORT, M_EQUAL, T_UINT16, (IntPtr)68), Cond(C_REMOTE_PORT, M_EQUAL, T_UINT16, (IntPtr)67));
                Add("Permit DHCPv6 (out)", L_CONNECT6, 12, PERMIT, udp, Cond(C_LOCAL_PORT, M_EQUAL, T_UINT16, (IntPtr)546), Cond(C_REMOTE_PORT, M_EQUAL, T_UINT16, (IntPtr)547));
                Add("Permit DHCPv6 (in)", L_ACCEPT6, 12, PERMIT, udp, Cond(C_LOCAL_PORT, M_EQUAL, T_UINT16, (IntPtr)546), Cond(C_REMOTE_PORT, M_EQUAL, T_UINT16, (IntPtr)547));
                Both6("Permit IPv6 neighbour discovery", 12, PERMIT, Cond(C_PROTOCOL, M_EQUAL, T_UINT8, (IntPtr)58));
                if (allowLan)
                    foreach (var m in new[] { new uint[] { 0x0A000000, 0xFF000000 }, new uint[] { 0xAC100000, 0xFFF00000 }, new uint[] { 0xC0A80000, 0xFFFF0000 }, new uint[] { 0xA9FE0000, 0xFFFF0000 }, new uint[] { 0xE0000000, 0xF0000000 } })
                        Both4("Permit your local network", 12, PERMIT, Cond(C_REMOTE_ADDR, M_EQUAL, T_V4MASK, V4Mask(m[0], m[1])));
                // 0: everything else is blocked.
                Both4("Block everything else", 0, BLOCK); Both6("Block everything else", 0, BLOCK);
                Ok(FwpmTransactionCommit0(engine), "commit");
            }
            catch { FwpmTransactionAbort0(engine); Dispose(); throw; }
        }
        public void Dispose()
        {
            if (engine != IntPtr.Zero) { FwpmEngineClose0(engine); engine = IntPtr.Zero; }   // dynamic session: every filter goes with it
            foreach (IntPtr p in mem) Marshal.FreeHGlobal(p); mem.Clear();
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
        public static IPEndPoint Resolve(string endpoint)
        {
            if (string.IsNullOrEmpty(endpoint)) return null;
            string host = endpoint; int port = 51820;
            if (host.StartsWith("[")) { int rb = host.IndexOf(']'); port = int.Parse(host.Substring(rb + 2)); host = host.Substring(1, rb - 1); }
            else { int c = host.LastIndexOf(':'); if (c > 0) { port = int.Parse(host.Substring(c + 1)); host = host.Substring(0, c); } }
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
                if (state == "Up") state = hs > 0 ? "Connected" : "Connecting";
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
        public const string EngineBuild = "5.28.8.2";
        static string KeyId(byte[] publicKey)
        {
            if (publicKey == null || publicKey.Length != 32) return "";
            bool any = false; foreach (byte b in publicKey) if (b != 0) { any = true; break; }
            if (!any) return "";
            using (var sha = System.Security.Cryptography.SHA256.Create())
                return BitConverter.ToString(sha.ComputeHash(Encoding.ASCII.GetBytes(Convert.ToBase64String(publicKey)))).Replace("-", "").Substring(0, 12);
        }
        static string Esc(string s) { return s.Replace("\\", "\\\\").Replace("\"", "\\\"").Replace("\r", " ").Replace("\n", " "); }

        // Called once when the tunnel could not start or broke: the service stops itself, so a failed tunnel is never
        // left "running" (Connect then starts it fresh) and the status keeps the reason.
        public Action Failed; string failure; volatile string lastState = "";
        readonly object gate = new object();
        public void Start() { started = DateTime.Now; failure = null; worker = new Thread(Run); worker.IsBackground = true; worker.Start(); }
        public void Stop() { stop.Set(); if (worker != null && worker != Thread.CurrentThread) worker.Join(15000); Cleanup(); Status(failure != null ? "Failed" : "Stopped", failure ?? ""); }

        void Run()
        {
            try
            {
                OpenLog(); Log("starting " + name);
                Status("Connecting", "");
                string conf = Path.Combine(Root, name + ".conf"), opts = Path.Combine(Root, name + ".options");
                WgConfig c = WgConfig.Parse(File.ReadAllText(conf));
                bool allowLan = true, killSwitch = true;
                if (File.Exists(opts)) foreach (string l in File.ReadAllLines(opts)) { if (l.Trim() == "AllowLan=false") allowLan = false; if (l.Trim() == "KillSwitch=false") killSwitch = false; }
                var eps = new IPEndPoint[c.Peers.Count];
                for (int i = 0; i < c.Peers.Count; i++)
                {
                    for (int tries = 0; tries < 10 && eps[i] == null && !stop.WaitOne(0); tries++) { try { eps[i] = Resolve(c.Peers[i].Endpoint); } catch (Exception) { stop.WaitOne(2000); } }
                    if (i == 0 && eps[i] != null) endpointText = eps[i].ToString();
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
                // The kill switch permits the service's own traffic by program, so it covers every peer's server.
                if (killSwitch && full) { fw = new Firewall(luid, System.Reflection.Assembly.GetEntryAssembly().Location, c.Dns, allowLan); Log("kill switch on: " + fw.Count + " filters"); }
                // A WARP endpoint starts on the port that answered last time; the others follow if it stays silent.
                int[] ports = c.Peers.Count > 0 && eps[0] != null ? PortOrder(eps[0].Port, RememberedPort()) : new int[0]; int pi = 0;
                if (ports.Length > 1 && ports[0] != eps[0].Port) SwitchPort(c.Peers[0], eps[0], ports[0]);
                if (!dll.SetState(adapter, 1)) throw new Exception("the tunnel could not be switched on (" + Marshal.GetLastWin32Error() + ")");
                Status("Up", ""); Log("tunnel on - waiting for the server's answer at " + endpointText);
                DateTime upAt = DateTime.UtcNow, nextTry = upAt.AddSeconds(FirstTrySeconds), nextNote = upAt.AddSeconds(5); bool answered = false;
                while (!stop.WaitOne(lastState == "Connected" ? 3000 : 500))   // quick until the server answers
                {
                    Status("Up", "");
                    if (lastState == "Connected")
                    {
                        if (!answered) { answered = true; Log(string.Format("the server answered after {0:0.0} s at {1}", (DateTime.UtcNow - upAt).TotalSeconds, endpointText)); if (ports.Length > 1) { try { File.WriteAllText(PortFile, ports[pi].ToString()); } catch (Exception) { } } }
                        continue;
                    }
                    if (answered) continue;   // a server that stops answering later: YUMRAM's page says so and offers Turn off
                    DateTime now = DateTime.UtcNow;
                    if (now >= nextNote) { Log(string.Format("no answer yet after {0:0} s: {1} bytes sent, {2} received", (now - upAt).TotalSeconds, lastTx, lastRx)); nextNote = now.AddSeconds(5); }
                    // Nothing has left after 3 s with the kill switch on: Windows does not count the driver's packets as this
                    // service's. Only then: the server's address and the port in use, UDP only (Firewall.PermitServerOnly).
                    if (fw != null && !fw.ServerOnlyOn && lastTx == 0 && eps.Length > 0 && eps[0] != null && (now - upAt).TotalSeconds >= 3)
                    {
                        var cur = new IPEndPoint(eps[0].Address, ports.Length > 0 ? ports[pi] : eps[0].Port);
                        try { fw.PermitServerOnly(cur); Log("kill switch: nothing could leave - the driver's packets are not counted as the tunnel service's on this PC. Letting UDP through to " + cur + " only."); }
                        catch (Exception ex) { Log("kill switch: the server rule could not be added - " + ex.Message); }
                    }
                    if (pi + 1 < ports.Length && now >= nextTry)
                    {
                        pi++; SwitchPort(c.Peers[0], eps[0], ports[pi]); nextTry = now.AddSeconds(NextTrySeconds);
                        if (fw != null && fw.ServerOnlyOn) { try { fw.PermitServerOnly(new IPEndPoint(eps[0].Address, ports[pi])); Log("kill switch: the server rule moved to port " + ports[pi]); } catch (Exception ex) { Log("kill switch: the server rule could not move - " + ex.Message); } }
                    }
                    if ((now - upAt).TotalSeconds >= NoAnswerSeconds) { Log(string.Format("giving up: {0} bytes sent, {1} received", lastTx, lastRx)); throw new Exception(NoAnswerText); }
                }
                Log("stopping");
            }
            catch (Exception e)
            {
                Log("failed: " + e.Message);
                failure = e.Message; Status("Failed", e.Message); Cleanup(); Status("Failed", e.Message);
                if (Failed != null && !stop.WaitOne(0)) { try { Failed(); } catch (Exception) { } }
            }
        }
        void Cleanup()
        {
            lock (gate)   // Stop() and a failing worker may both clean up
            {
                try { if (fw != null) { fw.Dispose(); fw = null; } } catch (Exception) { }
                try { if (adapter != IntPtr.Zero && dll != null) { dll.SetState(adapter, 0); dll.Close(adapter); } } catch (Exception) { }   // closing removes the adapter, its addresses and routes
                adapter = IntPtr.Zero;
            }
        }
    }

    // ------------------------------------------------------------------ the Windows service ("YumTunnel$<name>")
    public class TunnelService : ServiceBase
    {
        readonly Tunnel t;
        public TunnelService(string name)
        {
            ServiceName = "YumTunnel$" + name; CanStop = true; CanShutdown = true; t = new Tunnel(name);
            t.Failed = delegate { new Thread(delegate () { try { Stop(); } catch (Exception) { } }) { IsBackground = true }.Start(); };
        }
        protected override void OnStart(string[] args) { t.Start(); }
        protected override void OnStop() { t.Stop(); }
        protected override void OnShutdown() { t.Stop(); }
    }
    public static class Program
    {
        public static int Main(string[] args)
        {
            if (args.Length >= 2 && args[0] == "--check")   // parse a config and build the blob (no driver, no admin)
            {
                try { var c = WgConfig.Parse(File.ReadAllText(args[1])); Console.WriteLine("OK peers={0} bytes={1} full={2}", c.Peers.Count, Blob.SizeOf(c), c.FullTunnel4 || c.FullTunnel6); return 0; }
                catch (Exception e) { Console.WriteLine("BAD " + e.Message); return 1; }
            }
            if (args.Length >= 1 && args[0] == "--layout") { Console.WriteLine(Blob.Layout()); return 0; }
            if (args.Length != 1 || args[0].IndexOfAny(Path.GetInvalidFileNameChars()) >= 0) return 2;
            ServiceBase.Run(new TunnelService(args[0]));
            return 0;
        }
    }
}
