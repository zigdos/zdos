/* <iphlpapi.h>: IP Helper (IPHLPAPI, in WS2.ZDL): ZDOS's cards
   (Ethernet, index n + 1) and the loopback after them, IPv4. TCP and
   UDP tables: ZDOS's connections, owners unknown (PID 0); the
   statistics: what the connection list shows, other counters 0 */
#pragma once
#pragma GCC system_header
#include "windows.h"
#include "iptypes.h"
#include "netioapi.h"
#include "ipexport.h"
#include "iprtrmib.h"
#ifdef __cplusplus
extern "C" {
#endif
#ifndef ERROR_BUFFER_OVERFLOW
#define ERROR_BUFFER_OVERFLOW 111L
#endif
#ifndef ERROR_NO_DATA
#define ERROR_NO_DATA 232L
#endif
#define MAX_INTERFACE_NAME_LEN 256
#define MAXLEN_PHYSADDR 8
#define MAXLEN_IFDESCR 256
#define ANY_SIZE 1
typedef struct _MIB_IFROW {
    WCHAR wszName[MAX_INTERFACE_NAME_LEN];
    DWORD dwIndex, dwType, dwMtu, dwSpeed, dwPhysAddrLen;
    BYTE bPhysAddr[MAXLEN_PHYSADDR];
    DWORD dwAdminStatus, dwOperStatus, dwLastChange;
    DWORD dwInOctets, dwInUcastPkts, dwInNUcastPkts, dwInDiscards, dwInErrors, dwInUnknownProtos;
    DWORD dwOutOctets, dwOutUcastPkts, dwOutNUcastPkts, dwOutDiscards, dwOutErrors, dwOutQLen;
    DWORD dwDescrLen;
    BYTE bDescr[MAXLEN_IFDESCR];
} MIB_IFROW, *PMIB_IFROW;
typedef struct _MIB_IFTABLE { DWORD dwNumEntries; MIB_IFROW table[ANY_SIZE]; } MIB_IFTABLE, *PMIB_IFTABLE;
#define MIB_IPADDR_PRIMARY 0x0001
#define MIB_IPADDR_DYNAMIC 0x0004
typedef struct _MIB_IPADDRROW { DWORD dwAddr; IF_INDEX dwIndex; DWORD dwMask, dwBCastAddr, dwReasmSize; unsigned short unused1, wType; } MIB_IPADDRROW, *PMIB_IPADDRROW;
typedef struct _MIB_IPADDRTABLE { DWORD dwNumEntries; MIB_IPADDRROW table[ANY_SIZE]; } MIB_IPADDRTABLE, *PMIB_IPADDRTABLE;
#define MIB_IPROUTE_TYPE_OTHER 1
#define MIB_IPROUTE_TYPE_INVALID 2
#define MIB_IPROUTE_TYPE_DIRECT 3
#define MIB_IPROUTE_TYPE_INDIRECT 4
typedef struct _MIB_IPFORWARDROW {
    DWORD dwForwardDest, dwForwardMask, dwForwardPolicy, dwForwardNextHop;
    IF_INDEX dwForwardIfIndex;
    DWORD dwForwardType, dwForwardProto, dwForwardAge, dwForwardNextHopAS;
    DWORD dwForwardMetric1, dwForwardMetric2, dwForwardMetric3, dwForwardMetric4, dwForwardMetric5;
} MIB_IPFORWARDROW, *PMIB_IPFORWARDROW;
typedef struct _MIB_IPFORWARDTABLE { DWORD dwNumEntries; MIB_IPFORWARDROW table[ANY_SIZE]; } MIB_IPFORWARDTABLE, *PMIB_IPFORWARDTABLE;
DWORD WINAPI GetAdaptersInfo(PIP_ADAPTER_INFO, PULONG);
ULONG WINAPI GetAdaptersAddresses(ULONG, ULONG, PVOID, PIP_ADAPTER_ADDRESSES, PULONG);
DWORD WINAPI GetNetworkParams(PFIXED_INFO, PULONG);
DWORD WINAPI GetNumberOfInterfaces(PDWORD);
DWORD WINAPI GetFriendlyIfIndex(DWORD);
DWORD WINAPI GetIfTable(PMIB_IFTABLE, PULONG, BOOL);
DWORD WINAPI GetIfEntry(PMIB_IFROW);
DWORD WINAPI GetIpAddrTable(PMIB_IPADDRTABLE, PULONG, BOOL);
DWORD WINAPI GetIpForwardTable(PMIB_IPFORWARDTABLE, PULONG, BOOL);
DWORD WINAPI GetBestRoute(DWORD, DWORD, PMIB_IPFORWARDROW);
DWORD WINAPI GetBestInterface(IPAddr, PDWORD);
DWORD WINAPI GetBestInterfaceEx(struct sockaddr *, PDWORD);
/* Adapters by name ("\DEVICE\TCPIP_NETn"); DHCP leases are ZDOS's
   (renewing: ERROR_NOT_SUPPORTED); no address changes are told */
#define MAX_ADAPTER_NAME 128
typedef struct _IP_ADAPTER_INDEX_MAP { ULONG Index; WCHAR Name[MAX_ADAPTER_NAME]; } IP_ADAPTER_INDEX_MAP, *PIP_ADAPTER_INDEX_MAP;
typedef struct _IP_INTERFACE_INFO { LONG NumAdapters; IP_ADAPTER_INDEX_MAP Adapter[1]; } IP_INTERFACE_INFO, *PIP_INTERFACE_INFO;
DWORD WINAPI GetInterfaceInfo(PIP_INTERFACE_INFO, PULONG);
DWORD WINAPI GetAdapterIndex(LPWSTR, PULONG);
DWORD WINAPI IpReleaseAddress(PIP_ADAPTER_INDEX_MAP);
DWORD WINAPI IpRenewAddress(PIP_ADAPTER_INDEX_MAP);
DWORD WINAPI NotifyAddrChange(PHANDLE, LPOVERLAPPED);
DWORD WINAPI NotifyRouteChange(PHANDLE, LPOVERLAPPED);
BOOL WINAPI CancelIPChangeNotify(LPOVERLAPPED);
ULONG WINAPI GetTcpTable(PMIB_TCPTABLE, PULONG, BOOL);
ULONG WINAPI GetTcpTable2(PMIB_TCPTABLE2, PULONG, BOOL);
DWORD WINAPI GetExtendedTcpTable(PVOID, PDWORD, BOOL, ULONG, TCP_TABLE_CLASS, ULONG);
ULONG WINAPI GetUdpTable(PMIB_UDPTABLE, PULONG, BOOL);
DWORD WINAPI GetExtendedUdpTable(PVOID, PDWORD, BOOL, ULONG, UDP_TABLE_CLASS, ULONG);
ULONG WINAPI GetTcpStatistics(PMIB_TCPSTATS);
ULONG WINAPI GetTcpStatisticsEx(PMIB_TCPSTATS, ULONG);
ULONG WINAPI GetUdpStatistics(PMIB_UDPSTATS);
ULONG WINAPI GetUdpStatisticsEx(PMIB_UDPSTATS, ULONG);
#ifdef __cplusplus
}
#endif
