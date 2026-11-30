/* <windns.h>: DnsQuery (DNSAPI, in WS2.ZDL) for A records through
   ZDOS's resolver, one record a name, dwTtl 0. No IPv6: AAAA
   DNS_INFO_NO_RECORDS; other types ERROR_NOT_SUPPORTED. */
#pragma once
#pragma GCC system_header
#include "windows.h"
#ifdef __cplusplus
extern "C" {
#endif
typedef LONG DNS_STATUS, *PDNS_STATUS;
typedef DWORD IP4_ADDRESS, *PIP4_ADDRESS;
typedef struct _IP4_ARRAY { DWORD AddrCount; IP4_ADDRESS AddrArray[1]; } IP4_ARRAY, *PIP4_ARRAY;
typedef struct { DWORD IP6Dword[4]; } IP6_ADDRESS, *PIP6_ADDRESS;
#define DNS_TYPE_A 0x0001
#define DNS_TYPE_NS 0x0002
#define DNS_TYPE_CNAME 0x0005
#define DNS_TYPE_SOA 0x0006
#define DNS_TYPE_PTR 0x000c
#define DNS_TYPE_MX 0x000f
#define DNS_TYPE_TEXT 0x0010
#define DNS_TYPE_AAAA 0x001c
#define DNS_TYPE_SRV 0x0021
#define DNS_TYPE_ANY 0x00ff
#define DNS_QUERY_STANDARD 0x00000000
#define DNS_QUERY_ACCEPT_TRUNCATED_RESPONSE 0x00000001
#define DNS_QUERY_USE_TCP_ONLY 0x00000002
#define DNS_QUERY_NO_RECURSION 0x00000004
#define DNS_QUERY_BYPASS_CACHE 0x00000008
#define DNS_QUERY_NO_WIRE_QUERY 0x00000010
#define DNS_QUERY_NO_LOCAL_NAME 0x00000020
#define DNS_QUERY_NO_HOSTS_FILE 0x00000040
#define DNS_QUERY_NO_NETBT 0x00000080
#define DNS_QUERY_WIRE_ONLY 0x00000100
#define DNS_QUERY_RETURN_MESSAGE 0x00000200
#define DNS_QUERY_TREAT_AS_FQDN 0x00001000
#define DNS_QUERY_DONT_RESET_TTL_VALUES 0x00100000
#define DNS_ERROR_RCODE_FORMAT_ERROR 9001L
#define DNS_ERROR_RCODE_SERVER_FAILURE 9002L
#define DNS_ERROR_RCODE_NAME_ERROR 9003L
#define DNS_ERROR_RCODE_NOT_IMPLEMENTED 9004L
#define DNS_ERROR_RCODE_REFUSED 9005L
#define DNS_INFO_NO_RECORDS 9501L
#define DNS_ERROR_NO_DNS_SERVERS 9852L
typedef enum { DnsCharSetUnknown, DnsCharSetUnicode, DnsCharSetUtf8, DnsCharSetAnsi } DNS_CHARSET;
typedef enum { DnsFreeFlat = 0, DnsFreeRecordList, DnsFreeParsedMessageFields } DNS_FREE_TYPE;
typedef enum { DnsSectionQuestion, DnsSectionAnswer, DnsSectionAuthority, DnsSectionAddtional } DNS_SECTION;
typedef struct _DnsRecordFlags {
    DWORD Section : 2;
    DWORD Delete : 1;
    DWORD CharSet : 2;
    DWORD Unused : 3;
    DWORD Reserved : 24;
} DNS_RECORD_FLAGS;
typedef struct { IP4_ADDRESS IpAddress; } DNS_A_DATA, *PDNS_A_DATA;
typedef struct { IP6_ADDRESS Ip6Address; } DNS_AAAA_DATA, *PDNS_AAAA_DATA;
typedef struct { PWSTR pNameHost; } DNS_PTR_DATAW, *PDNS_PTR_DATAW;
typedef struct { PSTR pNameHost; } DNS_PTR_DATAA, *PDNS_PTR_DATAA;
typedef struct { PWSTR pNameExchange; WORD wPreference; WORD Pad; } DNS_MX_DATAW, *PDNS_MX_DATAW;
typedef struct { PSTR pNameExchange; WORD wPreference; WORD Pad; } DNS_MX_DATAA, *PDNS_MX_DATAA;
typedef struct { DWORD dwStringCount; PWSTR pStringArray[1]; } DNS_TXT_DATAW, *PDNS_TXT_DATAW;
typedef struct { DWORD dwStringCount; PSTR pStringArray[1]; } DNS_TXT_DATAA, *PDNS_TXT_DATAA;
typedef struct { PWSTR pNameTarget; WORD wPriority, wWeight, wPort, Pad; } DNS_SRV_DATAW, *PDNS_SRV_DATAW;
typedef struct { PSTR pNameTarget; WORD wPriority, wWeight, wPort, Pad; } DNS_SRV_DATAA, *PDNS_SRV_DATAA;
/* ZDOS's records leave room for 48 bytes of Data */
typedef struct _DnsRecordW {
    struct _DnsRecordW *pNext;
    PWSTR pName;
    WORD wType;
    WORD wDataLength;
    union {
        DWORD DW;
        DNS_RECORD_FLAGS S;
    } Flags;
    DWORD dwTtl;
    DWORD dwReserved;
    union {
        DNS_A_DATA A;
        DNS_AAAA_DATA AAAA;
        DNS_PTR_DATAW PTR, Ptr, NS, Ns, CNAME, Cname;
        DNS_MX_DATAW MX, Mx;
        DNS_TXT_DATAW TXT, Txt;
        DNS_SRV_DATAW SRV, Srv;
        BYTE zdos_room[48];
    } Data;
} DNS_RECORDW, *PDNS_RECORDW;
typedef struct _DnsRecordA {
    struct _DnsRecordA *pNext;
    PSTR pName;
    WORD wType;
    WORD wDataLength;
    union {
        DWORD DW;
        DNS_RECORD_FLAGS S;
    } Flags;
    DWORD dwTtl;
    DWORD dwReserved;
    union {
        DNS_A_DATA A;
        DNS_AAAA_DATA AAAA;
        DNS_PTR_DATAA PTR, Ptr, NS, Ns, CNAME, Cname;
        DNS_MX_DATAA MX, Mx;
        DNS_TXT_DATAA TXT, Txt;
        DNS_SRV_DATAA SRV, Srv;
        BYTE zdos_room[48];
    } Data;
} DNS_RECORDA, *PDNS_RECORDA;
#ifdef UNICODE
typedef DNS_RECORDW DNS_RECORD, *PDNS_RECORD;
#else
typedef DNS_RECORDA DNS_RECORD, *PDNS_RECORD;
#endif
DNS_STATUS WINAPI DnsQuery_W(PCWSTR, WORD, DWORD, PVOID, PDNS_RECORD *, PVOID *);
DNS_STATUS WINAPI DnsQuery_A(PCSTR, WORD, DWORD, PVOID, PDNS_RECORD *, PVOID *);
DNS_STATUS WINAPI DnsQuery_UTF8(PCSTR, WORD, DWORD, PVOID, PDNS_RECORD *, PVOID *);
VOID WINAPI DnsRecordListFree(PDNS_RECORD, DNS_FREE_TYPE);
VOID WINAPI DnsFree(PVOID, DNS_FREE_TYPE);
#ifdef UNICODE
#define DnsQuery DnsQuery_W
#else
#define DnsQuery DnsQuery_A
#endif
#ifdef __cplusplus
}
#endif
