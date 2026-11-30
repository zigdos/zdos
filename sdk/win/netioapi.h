/* <netioapi.h>: IP Helper's tables of the second kind (WS2.ZDL):
   interfaces, addresses, routes, neighbours; IPv4. Tables are
   FreeMibTable's to free; change notices never come but the first
   (InitialNotification) */
#pragma once
#pragma GCC system_header
#include "winsock2.h"
#include "ifdef.h"
#include "ipifcons.h"
#ifdef __cplusplus
extern "C" {
#endif
#ifndef ZDOS_SOCKADDR_INET_DEFINED
#define ZDOS_SOCKADDR_INET_DEFINED
typedef union _SOCKADDR_INET { struct sockaddr_in Ipv4; struct sockaddr_in6 Ipv6; ADDRESS_FAMILY si_family; } SOCKADDR_INET, *PSOCKADDR_INET;
#endif
#ifndef ZDOS_NL_ENUMS_DEFINED
#define ZDOS_NL_ENUMS_DEFINED
typedef enum { NlpoOther = 0, NlpoManual, NlpoWellKnown, NlpoDhcp, NlpoRouterAdvertisement, NlpoUnchanged = 16 } ZDOS_NL_PREFIX_ORIGIN;
typedef enum { NlsoOther = 0, NlsoManual, NlsoWellKnown, NlsoDhcp, NlsoLinkLayerAddress, NlsoRandom, NlsoUnchanged = 16 } ZDOS_NL_SUFFIX_ORIGIN;
typedef enum { NldsInvalid, NldsTentative, NldsDuplicate, NldsDeprecated, NldsPreferred } ZDOS_NL_DAD_STATE;
#endif
typedef enum { RouterDiscoveryDisabled = 0, RouterDiscoveryEnabled, RouterDiscoveryDhcp, RouterDiscoveryUnchanged = -1 } NL_ROUTER_DISCOVERY_BEHAVIOR;
typedef enum { LinkLocalAlwaysOff = 0, LinkLocalDelayed, LinkLocalAlwaysOn, LinkLocalUnchanged = -1 } NL_LINK_LOCAL_ADDRESS_BEHAVIOR;
typedef enum { NlnsUnreachable, NlnsIncomplete, NlnsProbe, NlnsDelay, NlnsStale, NlnsReachable, NlnsPermanent, NlnsMaximum } NL_NEIGHBOR_STATE;
typedef enum { NlroManual, NlroWellKnown, NlroDHCP, NlroRouterAdvertisement, Nlro6to4 } NL_ROUTE_ORIGIN;
typedef enum { MIB_IPPROTO_OTHER = 1, MIB_IPPROTO_LOCAL = 2, MIB_IPPROTO_NETMGMT = 3 } ZDOS_NL_ROUTE_PROTOCOL;
typedef struct { UINT8 ChecksumSupported : 1, OptionsSupported : 1, DatagramChecksumSupported : 1, StreamChecksumSupported : 1, StreamOptionsSupported : 1, FastPathCompatible : 1, LargeSendOffloadSupported : 1, GiantSendOffloadSupported : 1; } NL_INTERFACE_OFFLOAD_ROD;
typedef struct _IP_ADDRESS_PREFIX { SOCKADDR_INET Prefix; UINT8 PrefixLength; } IP_ADDRESS_PREFIX, *PIP_ADDRESS_PREFIX;
typedef enum _MIB_NOTIFICATION_TYPE { MibParameterNotification, MibAddInstance, MibDeleteInstance, MibInitialNotification } MIB_NOTIFICATION_TYPE, *PMIB_NOTIFICATION_TYPE;

typedef struct _MIB_IF_ROW2 {
    NET_LUID InterfaceLuid;
    NET_IFINDEX InterfaceIndex;
    GUID InterfaceGuid;
    WCHAR Alias[IF_MAX_STRING_SIZE + 1];
    WCHAR Description[IF_MAX_STRING_SIZE + 1];
    ULONG PhysicalAddressLength;
    UCHAR PhysicalAddress[IF_MAX_PHYS_ADDRESS_LENGTH];
    UCHAR PermanentPhysicalAddress[IF_MAX_PHYS_ADDRESS_LENGTH];
    ULONG Mtu;
    IFTYPE Type;
    TUNNEL_TYPE TunnelType;
    NDIS_MEDIUM MediaType;
    NDIS_PHYSICAL_MEDIUM PhysicalMediumType;
    NET_IF_ACCESS_TYPE AccessType;
    NET_IF_DIRECTION_TYPE DirectionType;
    struct { BOOLEAN HardwareInterface : 1, FilterInterface : 1, ConnectorPresent : 1, NotAuthenticated : 1, NotMediaConnected : 1, Paused : 1, LowPower : 1, EndPointInterface : 1; } InterfaceAndOperStatusFlags;
    IF_OPER_STATUS OperStatus;
    NET_IF_ADMIN_STATUS AdminStatus;
    NET_IF_MEDIA_CONNECT_STATE MediaConnectState;
    NET_IF_NETWORK_GUID NetworkGuid;
    NET_IF_CONNECTION_TYPE ConnectionType;
    ZDOS_ULONG64_A8 TransmitLinkSpeed, ReceiveLinkSpeed;
    ZDOS_ULONG64_A8 InOctets, InUcastPkts, InNUcastPkts, InDiscards, InErrors, InUnknownProtos, InUcastOctets, InMulticastOctets, InBroadcastOctets;
    ZDOS_ULONG64_A8 OutOctets, OutUcastPkts, OutNUcastPkts, OutDiscards, OutErrors, OutUcastOctets, OutMulticastOctets, OutBroadcastOctets, OutQLen;
} MIB_IF_ROW2, *PMIB_IF_ROW2;
typedef struct _MIB_IF_TABLE2 { ULONG NumEntries; MIB_IF_ROW2 Table[1]; } MIB_IF_TABLE2, *PMIB_IF_TABLE2;
typedef enum _MIB_IF_TABLE_LEVEL { MibIfTableNormal, MibIfTableRaw, MibIfTableNormalWithoutStatistics } MIB_IF_TABLE_LEVEL;

typedef struct _MIB_IPINTERFACE_ROW {
    ADDRESS_FAMILY Family;
    NET_LUID InterfaceLuid;
    NET_IFINDEX InterfaceIndex;
    ULONG MaxReassemblySize;
    ZDOS_ULONG64_A8 InterfaceIdentifier;
    ULONG MinRouterAdvertisementInterval, MaxRouterAdvertisementInterval;
    BOOLEAN AdvertisingEnabled, ForwardingEnabled, WeakHostSend, WeakHostReceive, UseAutomaticMetric, UseNeighborUnreachabilityDetection, ManagedAddressConfigurationSupported, OtherStatefulConfigurationSupported, AdvertiseDefaultRoute;
    NL_ROUTER_DISCOVERY_BEHAVIOR RouterDiscoveryBehavior;
    ULONG DadTransmits, BaseReachableTime, RetransmitTime, PathMtuDiscoveryTimeout;
    NL_LINK_LOCAL_ADDRESS_BEHAVIOR LinkLocalAddressBehavior;
    ULONG LinkLocalAddressTimeout;
    ULONG ZoneIndices[16];
    ULONG SitePrefixLength, Metric, NlMtu;
    BOOLEAN Connected, SupportsWakeUpPatterns, SupportsNeighborDiscovery, SupportsRouterDiscovery;
    ULONG ReachableTime;
    NL_INTERFACE_OFFLOAD_ROD TransmitOffload, ReceiveOffload;
    BOOLEAN DisableDefaultRoutes;
} MIB_IPINTERFACE_ROW, *PMIB_IPINTERFACE_ROW;
typedef struct _MIB_IPINTERFACE_TABLE { ULONG NumEntries; MIB_IPINTERFACE_ROW Table[1]; } MIB_IPINTERFACE_TABLE, *PMIB_IPINTERFACE_TABLE;

typedef struct _MIB_UNICASTIPADDRESS_ROW {
    SOCKADDR_INET Address;
    NET_LUID InterfaceLuid;
    NET_IFINDEX InterfaceIndex;
    ZDOS_NL_PREFIX_ORIGIN PrefixOrigin;
    ZDOS_NL_SUFFIX_ORIGIN SuffixOrigin;
    ULONG ValidLifetime, PreferredLifetime;
    UINT8 OnLinkPrefixLength;
    BOOLEAN SkipAsSource;
    ZDOS_NL_DAD_STATE DadState;
    ULONG ScopeId;
    LARGE_INTEGER __attribute__((aligned(8))) CreationTimeStamp;
} MIB_UNICASTIPADDRESS_ROW, *PMIB_UNICASTIPADDRESS_ROW;
typedef struct _MIB_UNICASTIPADDRESS_TABLE { ULONG NumEntries; MIB_UNICASTIPADDRESS_ROW Table[1]; } MIB_UNICASTIPADDRESS_TABLE, *PMIB_UNICASTIPADDRESS_TABLE;

typedef struct _MIB_IPNET_ROW2 {
    SOCKADDR_INET Address;
    NET_IFINDEX InterfaceIndex;
    NET_LUID InterfaceLuid;
    UCHAR PhysicalAddress[IF_MAX_PHYS_ADDRESS_LENGTH];
    ULONG PhysicalAddressLength;
    NL_NEIGHBOR_STATE State;
    union { struct { BOOLEAN IsRouter : 1, IsUnreachable : 1; }; UCHAR Flags; };
    union { ULONG LastReachable, LastUnreachable; } ReachabilityTime;
} MIB_IPNET_ROW2, *PMIB_IPNET_ROW2;
typedef struct _MIB_IPNET_TABLE2 { ULONG NumEntries; MIB_IPNET_ROW2 Table[1]; } MIB_IPNET_TABLE2, *PMIB_IPNET_TABLE2;

typedef struct _MIB_IPFORWARD_ROW2 {
    NET_LUID InterfaceLuid;
    NET_IFINDEX InterfaceIndex;
    IP_ADDRESS_PREFIX DestinationPrefix;
    SOCKADDR_INET NextHop;
    UCHAR SitePrefixLength;
    ULONG ValidLifetime, PreferredLifetime, Metric;
    int Protocol;
    BOOLEAN Loopback, AutoconfigureAddress, Publish, Immortal;
    ULONG Age;
    NL_ROUTE_ORIGIN Origin;
} MIB_IPFORWARD_ROW2, *PMIB_IPFORWARD_ROW2;
typedef struct _MIB_IPFORWARD_TABLE2 { ULONG NumEntries; MIB_IPFORWARD_ROW2 Table[1]; } MIB_IPFORWARD_TABLE2, *PMIB_IPFORWARD_TABLE2;

typedef VOID(NTAPI *PIPFORWARD_CHANGE_CALLBACK)(PVOID, PMIB_IPFORWARD_ROW2, MIB_NOTIFICATION_TYPE);
typedef VOID(NTAPI *PIPINTERFACE_CHANGE_CALLBACK)(PVOID, PMIB_IPINTERFACE_ROW, MIB_NOTIFICATION_TYPE);
typedef VOID(NTAPI *PUNICAST_IPADDRESS_CHANGE_CALLBACK)(PVOID, PMIB_UNICASTIPADDRESS_ROW, MIB_NOTIFICATION_TYPE);

DWORD WINAPI GetIfTable2(PMIB_IF_TABLE2 *);
DWORD WINAPI GetIfTable2Ex(MIB_IF_TABLE_LEVEL, PMIB_IF_TABLE2 *);
DWORD WINAPI GetIfEntry2(PMIB_IF_ROW2);
DWORD WINAPI GetIpInterfaceTable(ADDRESS_FAMILY, PMIB_IPINTERFACE_TABLE *);
DWORD WINAPI GetUnicastIpAddressTable(ADDRESS_FAMILY, PMIB_UNICASTIPADDRESS_TABLE *);
DWORD WINAPI GetIpNetTable2(ADDRESS_FAMILY, PMIB_IPNET_TABLE2 *);
DWORD WINAPI GetIpForwardTable2(ADDRESS_FAMILY, PMIB_IPFORWARD_TABLE2 *);
DWORD WINAPI GetBestRoute2(NET_LUID *, NET_IFINDEX, const SOCKADDR_INET *, const SOCKADDR_INET *, ULONG, PMIB_IPFORWARD_ROW2, SOCKADDR_INET *);
VOID WINAPI FreeMibTable(PVOID);
DWORD WINAPI NotifyRouteChange2(ADDRESS_FAMILY, PIPFORWARD_CHANGE_CALLBACK, PVOID, BOOLEAN, HANDLE *);
DWORD WINAPI NotifyIpInterfaceChange(ADDRESS_FAMILY, PIPINTERFACE_CHANGE_CALLBACK, PVOID, BOOLEAN, HANDLE *);
DWORD WINAPI NotifyUnicastIpAddressChange(ADDRESS_FAMILY, PUNICAST_IPADDRESS_CHANGE_CALLBACK, PVOID, BOOLEAN, HANDLE *);
DWORD WINAPI CancelMibChangeNotify2(HANDLE);
DWORD WINAPI ConvertInterfaceLuidToIndex(const NET_LUID *, PNET_IFINDEX);
DWORD WINAPI ConvertInterfaceIndexToLuid(NET_IFINDEX, PNET_LUID);
DWORD WINAPI ConvertInterfaceLuidToNameA(const NET_LUID *, PSTR, SIZE_T);
DWORD WINAPI ConvertInterfaceLuidToNameW(const NET_LUID *, PWSTR, SIZE_T);
DWORD WINAPI ConvertInterfaceNameToLuidA(const CHAR *, NET_LUID *);
DWORD WINAPI ConvertInterfaceNameToLuidW(const WCHAR *, NET_LUID *);
NET_IFINDEX WINAPI if_nametoindex(PCSTR);
PCHAR WINAPI if_indextoname(NET_IFINDEX, PCHAR);
#ifdef __cplusplus
}
#endif
