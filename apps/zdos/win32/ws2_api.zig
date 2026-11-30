// WS2.ZDL's export table (WS2_32, WSOCK32: Windows' sockets on ZDOS's
// IPv4 TCP and UDP) in libs/ws2/exports.def's order;
// the library checks it.
const std = @import("std");
const w = @import("win32.zig");
const cc = w.cc;
const BOOL = w.BOOL;
const UINT = w.UINT;
const HANDLE = w.HANDLE;
const HWND = w.HWND;
const SOCKET = usize;

pub const SOCKADDR_IN = extern struct { sin_family: u16, sin_port: u16, sin_addr: [4]u8, sin_zero: [8]u8 = @splat(0) };
pub const FD_SET = extern struct { fd_count: u32, fd_array: [64]SOCKET };
pub const TIMEVAL = extern struct { tv_sec: i32, tv_usec: i32 };
pub const WSAPOLLFD = extern struct { fd: SOCKET, events: i16, revents: i16 };
pub const WSABUF = extern struct { len: u32, buf: ?[*]u8 };
pub const ADDRINFOA = extern struct {
    ai_flags: i32,
    ai_family: i32,
    ai_socktype: i32,
    ai_protocol: i32,
    ai_addrlen: usize,
    ai_canonname: ?[*:0]u8,
    ai_addr: ?*SOCKADDR_IN,
    ai_next: ?*ADDRINFOA,
};
pub const ADDRINFOW = extern struct {
    ai_flags: i32,
    ai_family: i32,
    ai_socktype: i32,
    ai_protocol: i32,
    ai_addrlen: usize,
    ai_canonname: ?[*:0]u16,
    ai_addr: ?*SOCKADDR_IN,
    ai_next: ?*ADDRINFOW,
};
pub const ADDRINFOEXW = extern struct {
    ai_flags: i32,
    ai_family: i32,
    ai_socktype: i32,
    ai_protocol: i32,
    ai_addrlen: usize,
    ai_canonname: ?[*:0]u16,
    ai_addr: ?*SOCKADDR_IN,
    ai_blob: ?*anyopaque = null,
    ai_bloblen: usize = 0,
    ai_provider: ?*anyopaque = null,
    ai_next: ?*ADDRINFOEXW,
};
pub const HOSTENT = extern struct { h_name: ?[*:0]u8, h_aliases: ?[*]?[*:0]u8, h_addrtype: i16, h_length: i16, h_addr_list: ?[*]?[*]u8 };

pub const IP_ADDR_STRING = extern struct { Next: ?*IP_ADDR_STRING, IpAddress: [16]u8, IpMask: [16]u8, Context: u32 };
pub const IP_ADAPTER_INFO = extern struct {
    Next: ?*IP_ADAPTER_INFO,
    ComboIndex: u32,
    AdapterName: [260]u8,
    Description: [132]u8,
    AddressLength: u32,
    Address: [8]u8,
    Index: u32,
    Type: u32,
    DhcpEnabled: u32,
    CurrentIpAddress: ?*IP_ADDR_STRING,
    IpAddressList: IP_ADDR_STRING,
    GatewayList: IP_ADDR_STRING,
    DhcpServer: IP_ADDR_STRING,
    HaveWins: BOOL,
    PrimaryWinsServer: IP_ADDR_STRING,
    SecondaryWinsServer: IP_ADDR_STRING,
    LeaseObtained: i64,
    LeaseExpires: i64,
};

// IPHLPAPI's ICMP (ICMP_ECHO_REPLY native: ICMP_ECHO_REPLY32 is
// 32-bit callers'), statistics; DNSAPI's DNS_RECORDW / DNS_RECORDA
// with Data room for the largest of its union
pub const IP_OPTION_INFORMATION = extern struct { Ttl: u8, Tos: u8, Flags: u8, OptionsSize: u8, OptionsData: ?[*]u8 };
pub const ICMP_ECHO_REPLY = extern struct {
    Address: u32,
    Status: u32,
    RoundTripTime: u32,
    DataSize: u16,
    Reserved: u16,
    Data: ?*anyopaque,
    Options: IP_OPTION_INFORMATION,
};
pub const MIB_TCPSTATS = extern struct {
    dwRtoAlgorithm: u32,
    dwRtoMin: u32,
    dwRtoMax: u32,
    dwMaxConn: u32,
    dwActiveOpens: u32,
    dwPassiveOpens: u32,
    dwAttemptFails: u32,
    dwEstabResets: u32,
    dwCurrEstab: u32,
    dwInSegs: u32,
    dwOutSegs: u32,
    dwRetransSegs: u32,
    dwInErrs: u32,
    dwOutRsts: u32,
    dwNumConns: u32,
};
pub const MIB_UDPSTATS = extern struct { dwInDatagrams: u32, dwNoPorts: u32, dwInErrors: u32, dwOutDatagrams: u32, dwNumAddrs: u32 };
pub const DNS_RECORD = extern struct {
    pNext: ?*DNS_RECORD,
    pName: ?*anyopaque,
    wType: u16,
    wDataLength: u16,
    Flags: u32,
    dwTtl: u32,
    dwReserved: u32,
    Data: [48]u8 align(@alignOf(usize)),
};

pub const Api = extern struct {
    slots: usize,

    // WS2_32
    accept: *const fn (SOCKET, ?*anyopaque, ?*i32) callconv(cc) SOCKET,
    bind: *const fn (SOCKET, ?*const anyopaque, i32) callconv(cc) i32,
    closesocket: *const fn (SOCKET) callconv(cc) i32,
    connect: *const fn (SOCKET, ?*const anyopaque, i32) callconv(cc) i32,
    getpeername: *const fn (SOCKET, ?*anyopaque, ?*i32) callconv(cc) i32,
    getsockname: *const fn (SOCKET, ?*anyopaque, ?*i32) callconv(cc) i32,
    getsockopt: *const fn (SOCKET, i32, i32, ?[*]u8, ?*i32) callconv(cc) i32,
    htonl: *const fn (u32) callconv(cc) u32,
    htons: *const fn (u16) callconv(cc) u16,
    ioctlsocket: *const fn (SOCKET, i32, ?*u32) callconv(cc) i32,
    inet_addr: *const fn (?[*:0]const u8) callconv(cc) u32,
    inet_ntoa: *const fn (u32) callconv(cc) [*:0]const u8,
    listen: *const fn (SOCKET, i32) callconv(cc) i32,
    ntohl: *const fn (u32) callconv(cc) u32,
    ntohs: *const fn (u16) callconv(cc) u16,
    recv: *const fn (SOCKET, ?[*]u8, i32, i32) callconv(cc) i32,
    recvfrom: *const fn (SOCKET, ?[*]u8, i32, i32, ?*anyopaque, ?*i32) callconv(cc) i32,
    select: *const fn (i32, ?*FD_SET, ?*FD_SET, ?*FD_SET, ?*const TIMEVAL) callconv(cc) i32,
    send: *const fn (SOCKET, ?[*]const u8, i32, i32) callconv(cc) i32,
    sendto: *const fn (SOCKET, ?[*]const u8, i32, i32, ?*const anyopaque, i32) callconv(cc) i32,
    setsockopt: *const fn (SOCKET, i32, i32, ?[*]const u8, i32) callconv(cc) i32,
    shutdown: *const fn (SOCKET, i32) callconv(cc) i32,
    socket: *const fn (i32, i32, i32) callconv(cc) SOCKET,
    FreeAddrInfoExW: *const fn (?*ADDRINFOEXW) callconv(cc) void,
    FreeAddrInfoW: *const fn (?*ADDRINFOW) callconv(cc) void,
    GetAddrInfoExCancel: *const fn (?*usize) callconv(cc) i32,
    GetAddrInfoExOverlappedResult: *const fn (?*anyopaque) callconv(cc) i32,
    GetAddrInfoExW: *const fn (?[*:0]const u16, ?[*:0]const u16, u32, ?*const anyopaque, ?*const ADDRINFOEXW, ?*?*ADDRINFOEXW, ?*const anyopaque, ?*anyopaque, ?*const anyopaque, ?*usize) callconv(cc) i32,
    GetAddrInfoW: *const fn (?[*:0]const u16, ?[*:0]const u16, ?*const ADDRINFOW, ?*?*ADDRINFOW) callconv(cc) i32,
    GetHostNameW: *const fn (?[*]u16, i32) callconv(cc) i32,
    GetNameInfoW: *const fn (?*const anyopaque, i32, ?[*]u16, u32, ?[*]u16, u32, i32) callconv(cc) i32,
    InetNtopW: *const fn (i32, ?*const anyopaque, ?[*]u16, usize) callconv(cc) ?[*:0]const u16,
    InetPtonW: *const fn (i32, ?[*:0]const u16, ?*anyopaque) callconv(cc) i32,
    SetAddrInfoExA: *const fn (?[*:0]const u8, ?[*:0]const u8, ?*anyopaque, u32, ?*anyopaque, u32, u32, ?*anyopaque, ?*anyopaque, ?*anyopaque, ?*anyopaque, ?*usize) callconv(cc) i32,
    SetAddrInfoExW: *const fn (?[*:0]const u16, ?[*:0]const u16, ?*anyopaque, u32, ?*anyopaque, u32, u32, ?*anyopaque, ?*anyopaque, ?*anyopaque, ?*anyopaque, ?*usize) callconv(cc) i32,
    WSAAccept: *const fn (SOCKET, ?*anyopaque, ?*i32, ?*const anyopaque, usize) callconv(cc) SOCKET,
    WSAAddressToStringA: *const fn (?*const anyopaque, u32, ?*anyopaque, ?[*]u8, ?*u32) callconv(cc) i32,
    WSAAddressToStringW: *const fn (?*const anyopaque, u32, ?*anyopaque, ?[*]u16, ?*u32) callconv(cc) i32,
    WSACloseEvent: *const fn (HANDLE) callconv(cc) w.BOOL,
    WSAConnect: *const fn (SOCKET, ?*const anyopaque, i32, ?*anyopaque, ?*anyopaque, ?*anyopaque, ?*anyopaque) callconv(cc) i32,
    WSAConnectByList: *const fn (SOCKET, ?*const anyopaque, ?*u32, ?*anyopaque, ?*u32, ?*anyopaque, ?*const anyopaque, ?*anyopaque) callconv(cc) BOOL,
    WSAConnectByNameA: *const fn (SOCKET, ?[*:0]const u8, ?[*:0]const u8, ?*u32, ?*anyopaque, ?*u32, ?*anyopaque, ?*const anyopaque, ?*anyopaque) callconv(cc) BOOL,
    WSAConnectByNameW: *const fn (SOCKET, ?[*:0]const u16, ?[*:0]const u16, ?*u32, ?*anyopaque, ?*u32, ?*anyopaque, ?*const anyopaque, ?*anyopaque) callconv(cc) BOOL,
    WSACreateEvent: *const fn () callconv(cc) HANDLE,
    gethostbyaddr: *const fn (?*const anyopaque, i32, i32) callconv(cc) ?*HOSTENT,
    gethostbyname: *const fn (?[*:0]const u8) callconv(cc) ?*HOSTENT,
    getprotobyname: *const fn (?[*:0]const u8) callconv(cc) ?*anyopaque,
    getprotobynumber: *const fn (i32) callconv(cc) ?*anyopaque,
    getservbyname: *const fn (?[*:0]const u8, ?[*:0]const u8) callconv(cc) ?*anyopaque,
    getservbyport: *const fn (i32, ?[*:0]const u8) callconv(cc) ?*anyopaque,
    gethostname: *const fn (?[*]u8, i32) callconv(cc) i32,
    WSADuplicateSocketA: *const fn (SOCKET, u32, ?*anyopaque) callconv(cc) i32,
    WSADuplicateSocketW: *const fn (SOCKET, u32, ?*anyopaque) callconv(cc) i32,
    WSAEnumNameSpaceProvidersA: *const fn (?*u32, ?[*]u8) callconv(cc) i32,
    WSAEnumNameSpaceProvidersW: *const fn (?*u32, ?[*]u8) callconv(cc) i32,
    WSAEnumNetworkEvents: *const fn (SOCKET, HANDLE, ?*WSANETWORKEVENTS) callconv(cc) i32,
    WSAEnumProtocolsA: *const fn (?[*]const i32, ?[*]u8, ?*u32) callconv(cc) i32,
    WSAEnumProtocolsW: *const fn (?[*]const i32, ?[*]u8, ?*u32) callconv(cc) i32,
    WSAEventSelect: *const fn (SOCKET, HANDLE, i32) callconv(cc) i32,
    WSAGetOverlappedResult: *const fn (SOCKET, ?*anyopaque, ?*u32, i32, ?*u32) callconv(cc) i32,
    WSAGetQOSByName: *const fn (SOCKET, ?*anyopaque, ?*anyopaque) callconv(cc) BOOL,
    WSAHtonl: *const fn (SOCKET, u32, ?*u32) callconv(cc) i32,
    WSAHtons: *const fn (SOCKET, u16, ?*u16) callconv(cc) i32,
    WSAIoctl: *const fn (SOCKET, u32, ?*anyopaque, u32, ?*anyopaque, u32, ?*u32, ?*anyopaque, ?*anyopaque) callconv(cc) i32,
    WSAJoinLeaf: *const fn (SOCKET, ?*const anyopaque, i32, ?*anyopaque, ?*anyopaque, ?*anyopaque, ?*anyopaque, u32) callconv(cc) SOCKET,
    WSALookupServiceBeginW: *const fn (?*const anyopaque, u32, ?*usize) callconv(cc) i32,
    WSALookupServiceEnd: *const fn (usize) callconv(cc) i32,
    WSALookupServiceNextW: *const fn (usize, u32, ?*u32, ?*anyopaque) callconv(cc) i32,
    WSANtohl: *const fn (SOCKET, u32, ?*u32) callconv(cc) i32,
    WSANtohs: *const fn (SOCKET, u16, ?*u16) callconv(cc) i32,
    WSAPoll: *const fn (?[*]WSAPOLLFD, u32, i32) callconv(cc) i32,
    WSARecv: *const fn (SOCKET, ?[*]WSABUF, u32, ?*u32, ?*u32, ?*anyopaque, ?*anyopaque) callconv(cc) i32,
    WSARecvDisconnect: *const fn (SOCKET, ?*anyopaque) callconv(cc) i32,
    WSARecvFrom: *const fn (SOCKET, ?[*]WSABUF, u32, ?*u32, ?*u32, ?*anyopaque, ?*i32, ?*anyopaque, ?*anyopaque) callconv(cc) i32,
    WSAResetEvent: *const fn (HANDLE) callconv(cc) w.BOOL,
    WSASend: *const fn (SOCKET, ?[*]const WSABUF, u32, ?*u32, u32, ?*anyopaque, ?*anyopaque) callconv(cc) i32,
    WSASendDisconnect: *const fn (SOCKET, ?*anyopaque) callconv(cc) i32,
    WSASendMsg: *const fn (SOCKET, ?*const anyopaque, u32, ?*u32, ?*anyopaque, ?*anyopaque) callconv(cc) i32,
    WSASendTo: *const fn (SOCKET, ?[*]const WSABUF, u32, ?*u32, u32, ?*const anyopaque, i32, ?*anyopaque, ?*anyopaque) callconv(cc) i32,
    WSASetEvent: *const fn (HANDLE) callconv(cc) w.BOOL,
    WSAAsyncSelect: *const fn (SOCKET, w.HWND, u32, i32) callconv(cc) i32,
    WSAAsyncGetHostByAddr: *const fn (HWND, UINT, ?[*]const u8, i32, i32, ?[*]u8, i32) callconv(cc) HANDLE,
    WSAAsyncGetHostByName: *const fn (HWND, UINT, ?[*:0]const u8, ?[*]u8, i32) callconv(cc) HANDLE,
    WSAAsyncGetProtoByNumber: *const fn (HWND, UINT, i32, ?[*]u8, i32) callconv(cc) HANDLE,
    WSAAsyncGetProtoByName: *const fn (HWND, UINT, ?[*:0]const u8, ?[*]u8, i32) callconv(cc) HANDLE,
    WSAAsyncGetServByPort: *const fn (HWND, UINT, i32, ?[*:0]const u8, ?[*]u8, i32) callconv(cc) HANDLE,
    WSAAsyncGetServByName: *const fn (HWND, UINT, ?[*:0]const u8, ?[*:0]const u8, ?[*]u8, i32) callconv(cc) HANDLE,
    WSACancelAsyncRequest: *const fn (HANDLE) callconv(cc) i32,
    WSASetBlockingHook: *const fn (?*const anyopaque) callconv(cc) ?*const anyopaque,
    WSAUnhookBlockingHook: *const fn () callconv(cc) i32,
    WSAGetLastError: *const fn () callconv(cc) i32,
    WSASetLastError: *const fn (i32) callconv(cc) void,
    WSACancelBlockingCall: *const fn () callconv(cc) i32,
    WSAIsBlocking: *const fn () callconv(cc) i32,
    WSAStartup: *const fn (u16, ?*anyopaque) callconv(cc) i32,
    WSACleanup: *const fn () callconv(cc) i32,
    WSASetServiceA: *const fn (?*anyopaque, i32, u32) callconv(cc) i32,
    WSASetServiceW: *const fn (?*anyopaque, i32, u32) callconv(cc) i32,
    WSASocketA: *const fn (i32, i32, i32, ?*anyopaque, u32, u32) callconv(cc) SOCKET,
    WSASocketW: *const fn (i32, i32, i32, ?*anyopaque, u32, u32) callconv(cc) SOCKET,
    WSAStringToAddressA: *const fn (?[*:0]const u8, i32, ?*anyopaque, ?*anyopaque, ?*i32) callconv(cc) i32,
    WSAStringToAddressW: *const fn (?[*:0]const u16, i32, ?*anyopaque, ?*anyopaque, ?*i32) callconv(cc) i32,
    WSAWaitForMultipleEvents: *const fn (u32, ?[*]const HANDLE, w.BOOL, u32, w.BOOL) callconv(cc) u32,
    WSCEnumProtocols: *const fn (?[*]const i32, ?[*]u8, ?*u32, ?*i32) callconv(cc) i32,
    WSCGetProviderPath: *const fn (?*const [16]u8, ?[*]u16, ?*i32, ?*i32) callconv(cc) i32,
    __WSAFDIsSet: *const fn (SOCKET, ?*FD_SET) callconv(cc) i32,
    freeaddrinfo: *const fn (?*ADDRINFOA) callconv(cc) void,
    getaddrinfo: *const fn (?[*:0]const u8, ?[*:0]const u8, ?*const ADDRINFOA, ?*?*ADDRINFOA) callconv(cc) i32,
    getnameinfo: *const fn (?*const anyopaque, i32, ?[*]u8, u32, ?[*]u8, u32, i32) callconv(cc) i32,
    inet_ntop: *const fn (i32, ?*const anyopaque, ?[*]u8, usize) callconv(cc) ?[*:0]const u8,
    inet_pton: *const fn (i32, ?[*:0]const u8, ?*anyopaque) callconv(cc) i32,

    // WSOCK32
    inet_network: *const fn (?[*:0]const u8) callconv(cc) u32,
    getnetbyname: *const fn (?[*:0]const u8) callconv(cc) ?*anyopaque,
    sethostname: *const fn (?[*]const u8, i32) callconv(cc) i32,
    WSARecvEx: *const fn (SOCKET, ?[*]u8, i32, ?*i32) callconv(cc) i32,
    GetAddressByNameA: *const fn (u32, ?*const anyopaque, ?[*:0]const u8, ?*const i32, u32, ?*anyopaque, ?*anyopaque, ?*u32, ?[*]u8, ?*u32) callconv(cc) i32,
    GetAddressByNameW: *const fn (u32, ?*const anyopaque, ?[*:0]const u16, ?*const i32, u32, ?*anyopaque, ?*anyopaque, ?*u32, ?[*]u16, ?*u32) callconv(cc) i32,
    EnumProtocolsA: *const fn (?*const i32, ?*anyopaque, ?*u32) callconv(cc) i32,
    EnumProtocolsW: *const fn (?*const i32, ?*anyopaque, ?*u32) callconv(cc) i32,
    TransmitFile: *const fn (SOCKET, HANDLE, u32, u32, ?*anyopaque, ?*const anyopaque, u32) callconv(cc) BOOL,
    AcceptEx: *const fn (SOCKET, SOCKET, ?[*]u8, u32, u32, u32, ?*u32, ?*anyopaque) callconv(cc) BOOL,
    GetAcceptExSockaddrs: *const fn (?[*]u8, u32, u32, u32, ?*?*anyopaque, ?*i32, ?*?*anyopaque, ?*i32) callconv(cc) void,

    // IPHLPAPI
    CancelIPChangeNotify: *const fn (?*anyopaque) callconv(cc) w.BOOL,
    CancelMibChangeNotify2: *const fn (usize) callconv(cc) u32,
    ConvertInterfaceIndexToLuid: *const fn (u32, ?*u64) callconv(cc) u32,
    ConvertInterfaceLuidToIndex: *const fn (?*const u64, ?*u32) callconv(cc) u32,
    ConvertInterfaceLuidToNameA: *const fn (?*const u64, ?[*]u8, usize) callconv(cc) u32,
    ConvertInterfaceLuidToNameW: *const fn (?*const u64, ?[*]u16, usize) callconv(cc) u32,
    ConvertInterfaceNameToLuidA: *const fn (?[*:0]const u8, ?*u64) callconv(cc) u32,
    ConvertInterfaceNameToLuidW: *const fn (?[*:0]const u16, ?*u64) callconv(cc) u32,
    FreeMibTable: *const fn (?*anyopaque) callconv(cc) void,
    GetAdapterIndex: *const fn (?[*:0]const u16, ?*u32) callconv(cc) u32,
    GetAdaptersAddresses: *const fn (u32, u32, ?*anyopaque, ?*IP_ADAPTER_ADDRESSES, ?*u32) callconv(cc) u32,
    // IPHLPAPI's
    GetAdaptersInfo: *const fn (?[*]IP_ADAPTER_INFO, ?*u32) callconv(cc) u32,
    GetBestInterface: *const fn (u32, ?*u32) callconv(cc) u32,
    GetBestInterfaceEx: *const fn (?*const anyopaque, ?*u32) callconv(cc) u32,
    GetBestRoute: *const fn (u32, u32, ?*MIB_IPFORWARDROW) callconv(cc) u32,
    GetBestRoute2: *const fn (?*const u64, u32, ?*const anyopaque, ?*const anyopaque, u32, ?*anyopaque, ?*anyopaque) callconv(cc) u32,
    GetExtendedTcpTable: *const fn (?*anyopaque, ?*u32, w.BOOL, u32, u32, u32) callconv(cc) u32,
    GetExtendedUdpTable: *const fn (?*anyopaque, ?*u32, w.BOOL, u32, u32, u32) callconv(cc) u32,
    GetFriendlyIfIndex: *const fn (u32) callconv(cc) u32,
    GetIfEntry: *const fn (?*MIB_IFROW) callconv(cc) u32,
    GetIfEntry2: *const fn (?*MIB_IF_ROW2) callconv(cc) u32,
    GetIfTable: *const fn (?*anyopaque, ?*u32, w.BOOL) callconv(cc) u32,
    GetIfTable2: *const fn (?*?*anyopaque) callconv(cc) u32,
    GetIfTable2Ex: *const fn (u32, ?*?*anyopaque) callconv(cc) u32,
    GetInterfaceInfo: *const fn (?[*]u8, ?*u32) callconv(cc) u32,
    GetIpAddrTable: *const fn (?*anyopaque, ?*u32, w.BOOL) callconv(cc) u32,
    GetIpForwardTable: *const fn (?*anyopaque, ?*u32, w.BOOL) callconv(cc) u32,
    GetIpForwardTable2: *const fn (u16, ?*?*anyopaque) callconv(cc) u32,
    GetIpInterfaceTable: *const fn (u16, ?*?*anyopaque) callconv(cc) u32,
    GetIpNetTable2: *const fn (u16, ?*?*anyopaque) callconv(cc) u32,
    GetNetworkParams: *const fn (?*FIXED_INFO, ?*u32) callconv(cc) u32,
    GetNumberOfInterfaces: *const fn (?*u32) callconv(cc) u32,
    GetTcpStatistics: *const fn (?*MIB_TCPSTATS) callconv(cc) u32,
    GetTcpStatisticsEx: *const fn (?*MIB_TCPSTATS, u32) callconv(cc) u32,
    GetTcpTable: *const fn (?*anyopaque, ?*u32, w.BOOL) callconv(cc) u32,
    GetTcpTable2: *const fn (?*anyopaque, ?*u32, w.BOOL) callconv(cc) u32,
    GetUdpStatistics: *const fn (?*MIB_UDPSTATS) callconv(cc) u32,
    GetUdpStatisticsEx: *const fn (?*MIB_UDPSTATS, u32) callconv(cc) u32,
    GetUdpTable: *const fn (?*anyopaque, ?*u32, w.BOOL) callconv(cc) u32,
    GetUnicastIpAddressTable: *const fn (u16, ?*?*anyopaque) callconv(cc) u32,
    Icmp6CreateFile: *const fn () callconv(cc) usize,
    IcmpCloseHandle: *const fn (usize) callconv(cc) w.BOOL,
    IcmpCreateFile: *const fn () callconv(cc) usize,
    IcmpSendEcho: *const fn (usize, u32, ?*const anyopaque, u16, ?*const IP_OPTION_INFORMATION, ?*anyopaque, u32, u32) callconv(cc) u32,
    IcmpSendEcho2: *const fn (usize, usize, ?*const anyopaque, ?*anyopaque, u32, ?*const anyopaque, u16, ?*const IP_OPTION_INFORMATION, ?*anyopaque, u32, u32) callconv(cc) u32,
    IpReleaseAddress: *const fn (?*anyopaque) callconv(cc) u32,
    IpRenewAddress: *const fn (?*anyopaque) callconv(cc) u32,
    NotifyAddrChange: *const fn (?*usize, ?*anyopaque) callconv(cc) u32,
    NotifyIpInterfaceChange: *const fn (u16, ?*const anyopaque, ?*anyopaque, u8, ?*usize) callconv(cc) u32,
    NotifyRouteChange: *const fn (?*usize, ?*anyopaque) callconv(cc) u32,
    NotifyRouteChange2: *const fn (u16, ?*const anyopaque, ?*anyopaque, u8, ?*usize) callconv(cc) u32,
    NotifyUnicastIpAddressChange: *const fn (u16, ?*const anyopaque, ?*anyopaque, u8, ?*usize) callconv(cc) u32,
    if_indextoname: *const fn (u32, ?[*]u8) callconv(cc) ?[*]u8,
    if_nametoindex: *const fn (?[*:0]const u8) callconv(cc) u32,

    // DNSAPI
    DnsFree: *const fn (?*anyopaque, u32) callconv(cc) void,
    DnsQuery_A: *const fn (?[*:0]const u8, u16, u32, ?*anyopaque, ?*?*DNS_RECORD, ?*?*anyopaque) callconv(cc) i32,
    DnsQuery_UTF8: *const fn (?[*:0]const u8, u16, u32, ?*anyopaque, ?*?*DNS_RECORD, ?*?*anyopaque) callconv(cc) i32,
    DnsQuery_W: *const fn (?[*:0]const u16, u16, u32, ?*anyopaque, ?*?*DNS_RECORD, ?*?*anyopaque) callconv(cc) i32,
    DnsRecordListFree: *const fn (?*DNS_RECORD, u32) callconv(cc) void,
};

// WSAEnumNetworkEvents': the FD_ events since the last call, the
// error of each (by its bit: FD_READ's at 0 ...)
pub const WSANETWORKEVENTS = extern struct {
    lNetworkEvents: i32 = 0,
    iErrorCode: [10]i32 = @splat(0),
};

comptime {
    const p = @sizeOf(usize);
    std.debug.assert(@sizeOf(IP_ADAPTER_INFO) == if (p == 8) 704 else 648);
}

// IP HELPER'S TABLES, as Windows' SDK lays them out (64-bit
// numbers 8-byte aligned on x86 too, as MSVC's)

pub const SOCKET_ADDRESS = extern struct { lpSockaddr: ?*anyopaque, iSockaddrLength: i32 };

// IP_ADAPTER_UNICAST_ADDRESS_LH
pub const IP_ADAPTER_UNICAST_ADDRESS = extern struct {
    Length: u32 align(8),
    Flags: u32,
    Next: ?*IP_ADAPTER_UNICAST_ADDRESS,
    Address: SOCKET_ADDRESS,
    PrefixOrigin: i32,
    SuffixOrigin: i32,
    DadState: i32,
    ValidLifetime: u32,
    PreferredLifetime: u32,
    LeaseLifetime: u32,
    OnLinkPrefixLength: u8,
};

// The DNS server, gateway, WINS, anycast and multicast entries
pub const IP_ADAPTER_ADDRESS_ENTRY = extern struct {
    Length: u32 align(8),
    Reserved: u32,
    Next: ?*IP_ADAPTER_ADDRESS_ENTRY,
    Address: SOCKET_ADDRESS,
};

pub const IP_ADAPTER_PREFIX = extern struct {
    Length: u32 align(8),
    Flags: u32,
    Next: ?*IP_ADAPTER_PREFIX,
    Address: SOCKET_ADDRESS,
    PrefixLength: u32,
};

// IP_ADAPTER_ADDRESSES_LH
pub const IP_ADAPTER_ADDRESSES = extern struct {
    Length: u32 align(8),
    IfIndex: u32,
    Next: ?*IP_ADAPTER_ADDRESSES,
    AdapterName: ?[*:0]u8,
    FirstUnicastAddress: ?*IP_ADAPTER_UNICAST_ADDRESS,
    FirstAnycastAddress: ?*IP_ADAPTER_ADDRESS_ENTRY,
    FirstMulticastAddress: ?*IP_ADAPTER_ADDRESS_ENTRY,
    FirstDnsServerAddress: ?*IP_ADAPTER_ADDRESS_ENTRY,
    DnsSuffix: ?[*:0]u16,
    Description: ?[*:0]u16,
    FriendlyName: ?[*:0]u16,
    PhysicalAddress: [8]u8,
    PhysicalAddressLength: u32,
    Flags: u32,
    Mtu: u32,
    IfType: u32,
    OperStatus: u32,
    Ipv6IfIndex: u32,
    ZoneIndices: [16]u32,
    FirstPrefix: ?*IP_ADAPTER_PREFIX,
    TransmitLinkSpeed: u64 align(8),
    ReceiveLinkSpeed: u64 align(8),
    FirstWinsServerAddress: ?*IP_ADAPTER_ADDRESS_ENTRY,
    FirstGatewayAddress: ?*IP_ADAPTER_ADDRESS_ENTRY,
    Ipv4Metric: u32,
    Ipv6Metric: u32,
    Luid: u64 align(8),
    Dhcpv4Server: SOCKET_ADDRESS,
    CompartmentId: u32,
    NetworkGuid: [16]u8,
    ConnectionType: u32,
    TunnelType: u32,
    Dhcpv6Server: SOCKET_ADDRESS,
    Dhcpv6ClientDuid: [130]u8,
    Dhcpv6ClientDuidLength: u32,
    Dhcpv6Iaid: u32,
    FirstDnsSuffix: ?*anyopaque,
};

// MIB_IF_ROW2
pub const MIB_IF_ROW2 = extern struct {
    InterfaceLuid: u64 align(8),
    InterfaceIndex: u32,
    InterfaceGuid: [16]u8,
    Alias: [257]u16,
    Description: [257]u16,
    PhysicalAddressLength: u32,
    PhysicalAddress: [32]u8,
    PermanentPhysicalAddress: [32]u8,
    Mtu: u32,
    Type: u32,
    TunnelType: u32,
    MediaType: u32,
    PhysicalMediumType: u32,
    AccessType: u32,
    DirectionType: u32,
    InterfaceAndOperStatusFlags: u8,
    OperStatus: u32,
    AdminStatus: u32,
    MediaConnectState: u32,
    NetworkGuid: [16]u8,
    ConnectionType: u32,
    TransmitLinkSpeed: u64 align(8),
    ReceiveLinkSpeed: u64 align(8),
    // InOctets ... OutQLen
    counters: [18]u64 align(8),
};

// MIB_IFROW (the first IP Helper's)
pub const MIB_IFROW = extern struct {
    wszName: [256]u16,
    dwIndex: u32,
    dwType: u32,
    dwMtu: u32,
    dwSpeed: u32,
    dwPhysAddrLen: u32,
    bPhysAddr: [8]u8,
    dwAdminStatus: u32,
    dwOperStatus: u32,
    dwLastChange: u32,
    // dwInOctets ... dwOutQLen
    counters: [12]u32,
    dwDescrLen: u32,
    bDescr: [256]u8,
};

pub const MIB_IPADDRROW = extern struct {
    dwAddr: u32,
    dwIndex: u32,
    dwMask: u32,
    dwBCastAddr: u32,
    dwReasmSize: u32,
    unused1: u16 = 0,
    wType: u16,
};

pub const MIB_IPFORWARDROW = extern struct {
    dwForwardDest: u32,
    dwForwardMask: u32,
    dwForwardPolicy: u32 = 0,
    dwForwardNextHop: u32,
    dwForwardIfIndex: u32,
    dwForwardType: u32,
    dwForwardProto: u32,
    dwForwardAge: u32 = 0,
    dwForwardNextHopAS: u32 = 0,
    dwForwardMetric1: u32,
    dwForwardMetric2: u32 = 0xFFFFFFFF,
    dwForwardMetric3: u32 = 0xFFFFFFFF,
    dwForwardMetric4: u32 = 0xFFFFFFFF,
    dwForwardMetric5: u32 = 0xFFFFFFFF,
};

pub const FIXED_INFO = extern struct {
    HostName: [132]u8,
    DomainName: [132]u8,
    CurrentDnsServer: ?*IP_ADDR_STRING,
    DnsServerList: IP_ADDR_STRING,
    NodeType: u32,
    ScopeId: [260]u8,
    EnableRouting: u32,
    EnableProxy: u32,
    EnableDns: u32,
};

pub const MIB_IPINTERFACE_ROW = extern struct {
    Family: u16,
    InterfaceLuid: u64 align(8),
    InterfaceIndex: u32,
    MaxReassemblySize: u32,
    InterfaceIdentifier: u64 align(8),
    MinRouterAdvertisementInterval: u32,
    MaxRouterAdvertisementInterval: u32,
    // AdvertisingEnabled ... AdvertiseDefaultRoute
    flags: [9]u8,
    RouterDiscoveryBehavior: i32,
    DadTransmits: u32,
    BaseReachableTime: u32,
    RetransmitTime: u32,
    PathMtuDiscoveryTimeout: u32,
    LinkLocalAddressBehavior: i32,
    LinkLocalAddressTimeout: u32,
    ZoneIndices: [16]u32,
    SitePrefixLength: u32,
    Metric: u32,
    NlMtu: u32,
    Connected: u8,
    SupportsWakeUpPatterns: u8,
    SupportsNeighborDiscovery: u8,
    SupportsRouterDiscovery: u8,
    ReachableTime: u32,
    TransmitOffload: u8,
    ReceiveOffload: u8,
    DisableDefaultRoutes: u8,
};

pub const MIB_UNICASTIPADDRESS_ROW = extern struct {
    Address: [28]u8 align(4), // SOCKADDR_INET
    InterfaceLuid: u64 align(8),
    InterfaceIndex: u32,
    PrefixOrigin: i32,
    SuffixOrigin: i32,
    ValidLifetime: u32,
    PreferredLifetime: u32,
    OnLinkPrefixLength: u8,
    SkipAsSource: u8,
    DadState: i32,
    ScopeId: u32,
    CreationTimeStamp: i64 align(8),
};

pub const MIB_IPNET_ROW2 = extern struct {
    Address: [28]u8 align(4),
    InterfaceIndex: u32,
    InterfaceLuid: u64 align(8),
    PhysicalAddress: [32]u8,
    PhysicalAddressLength: u32,
    State: i32,
    Flags: u8,
    ReachabilityTime: u32,
};

comptime {
    const p = @sizeOf(usize);
    std.debug.assert(@sizeOf(IP_ADAPTER_ADDRESSES) == if (p == 8) 448 else 376);
    std.debug.assert(@sizeOf(IP_ADAPTER_UNICAST_ADDRESS) == if (p == 8) 64 else 48);
    std.debug.assert(@sizeOf(IP_ADAPTER_ADDRESS_ENTRY) == if (p == 8) 32 else 24);
    std.debug.assert(@sizeOf(MIB_IF_ROW2) == 1352);
    std.debug.assert(@sizeOf(MIB_IFROW) == 860);
    std.debug.assert(@sizeOf(MIB_IPADDRROW) == 24);
    std.debug.assert(@sizeOf(MIB_IPFORWARDROW) == 56);
    std.debug.assert(@sizeOf(FIXED_INFO) == if (p == 8) 600 else 584);
    std.debug.assert(@sizeOf(MIB_IPINTERFACE_ROW) == 168);
    std.debug.assert(@sizeOf(MIB_UNICASTIPADDRESS_ROW) == 80);
    std.debug.assert(@sizeOf(MIB_IPNET_ROW2) == 88);
}
