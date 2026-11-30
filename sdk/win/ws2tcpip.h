/* <ws2tcpip.h>: getaddrinfo and the address texts (WS2.ZDL): IPv4 */
#pragma once
#pragma GCC system_header
#include "winsock2.h"
#ifdef __cplusplus
extern "C" {
#endif
typedef struct addrinfo { int ai_flags, ai_family, ai_socktype, ai_protocol; size_t ai_addrlen; char *ai_canonname; struct sockaddr *ai_addr; struct addrinfo *ai_next; } ADDRINFOA, *PADDRINFOA;
typedef struct addrinfoW { int ai_flags, ai_family, ai_socktype, ai_protocol; size_t ai_addrlen; PWSTR ai_canonname; struct sockaddr *ai_addr; struct addrinfoW *ai_next; } ADDRINFOW, *PADDRINFOW;
typedef int socklen_t;
#define AI_PASSIVE 0x00000001
#define AI_CANONNAME 0x00000002
#define AI_NUMERICHOST 0x00000004
#define AI_NUMERICSERV 0x00000008
#define AI_ADDRCONFIG 0x00000400
#define NI_NUMERICHOST 0x02
#define NI_NUMERICSERV 0x08
#define NI_MAXHOST 1025
#define NI_MAXSERV 32
#define INET_ADDRSTRLEN 22
#define INET6_ADDRSTRLEN 65
#define EAI_AGAIN WSATRY_AGAIN
#define EAI_BADFLAGS WSAEINVAL
#define EAI_FAIL WSANO_RECOVERY
#define EAI_FAMILY WSAEAFNOSUPPORT
#define EAI_MEMORY WSA_NOT_ENOUGH_MEMORY
#define EAI_NONAME WSAHOST_NOT_FOUND
#define EAI_SERVICE WSATYPE_NOT_FOUND
#define EAI_SOCKTYPE WSAESOCKTNOSUPPORT
#define WSA_NOT_ENOUGH_MEMORY 8
#ifndef RC_INVOKED
int WINAPI getaddrinfo(PCSTR, PCSTR, const ADDRINFOA *, PADDRINFOA *);
int WINAPI GetAddrInfoW(PCWSTR, PCWSTR, const ADDRINFOW *, PADDRINFOW *);
void WINAPI freeaddrinfo(PADDRINFOA);
void WINAPI FreeAddrInfoW(PADDRINFOW);
int WINAPI getnameinfo(const struct sockaddr *, socklen_t, PCHAR, DWORD, PCHAR, DWORD, int);
int WINAPI GetNameInfoW(const struct sockaddr *, socklen_t, PWCHAR, DWORD, PWCHAR, DWORD, int);
int WINAPI inet_pton(INT, PCSTR, PVOID);
PCSTR WINAPI inet_ntop(INT, const VOID *, PSTR, size_t);
INT WINAPI InetPtonW(INT, PCWSTR, PVOID);
PCWSTR WINAPI InetNtopW(INT, const VOID *, PWSTR, size_t);
/* GetAddrInfoEx: getaddrinfo's answer; overlapped, completed from a
   thread of its own after WSA_IO_PENDING */
typedef struct addrinfoexW {
    int ai_flags, ai_family, ai_socktype, ai_protocol;
    size_t ai_addrlen;
    PWSTR ai_canonname;
    struct sockaddr *ai_addr;
    void *ai_blob;
    size_t ai_bloblen;
    LPGUID ai_provider;
    struct addrinfoexW *ai_next;
} ADDRINFOEXW, *PADDRINFOEXW, *LPADDRINFOEXW;
typedef void(CALLBACK *LPLOOKUPSERVICE_COMPLETION_ROUTINE)(DWORD, DWORD, LPWSAOVERLAPPED);
INT WINAPI GetAddrInfoExW(PCWSTR, PCWSTR, DWORD, LPGUID, const ADDRINFOEXW *, PADDRINFOEXW *, struct timeval *, LPOVERLAPPED, LPLOOKUPSERVICE_COMPLETION_ROUTINE, LPHANDLE);
void WINAPI FreeAddrInfoExW(PADDRINFOEXW);
INT WINAPI GetAddrInfoExCancel(LPHANDLE);
INT WINAPI GetAddrInfoExOverlappedResult(LPOVERLAPPED);
#endif
#ifdef UNICODE
#define GetAddrInfo GetAddrInfoW
#define FreeAddrInfo FreeAddrInfoW
#define GetNameInfo GetNameInfoW
#define InetPton InetPtonW
#define InetNtop InetNtopW
#define GetAddrInfoEx GetAddrInfoExW
#define FreeAddrInfoEx FreeAddrInfoExW
#define ADDRINFOEX ADDRINFOEXW
#define PADDRINFOEX PADDRINFOEXW
#else
#define GetAddrInfo getaddrinfo
#define FreeAddrInfo freeaddrinfo
#define GetNameInfo getnameinfo
#endif
#define ADDRINFO ADDRINFOA
#ifdef __cplusplus
}
#endif
