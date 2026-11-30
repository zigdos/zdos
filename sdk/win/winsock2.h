/* <winsock2.h>: Windows' sockets (WS2.ZDL, link WS2's stubs): IPv4
   TCP and UDP on ZDOS's; select, WSAPoll, names by ZDOS's resolver.
   Not with <sys/socket.h> in one file. The C library's fd_set,
   timeval, pollfd, u_long, select and gethostname differ from
   Windows': here these names are Windows', as zdos_wsa_*. */
#pragma once
#pragma GCC system_header
#ifndef _ZDOS_WINSOCK2_H_
#define _ZDOS_WINSOCK2_H_
#define _WINSOCKAPI_
#define _WINSOCK2API_
#include "windows.h"
#ifdef __cplusplus
extern "C" {
#endif
typedef UINT_PTR SOCKET;
typedef unsigned char u_char;
typedef unsigned short u_short;
typedef unsigned int u_int;
#define u_long zdos_wsa_u_long
typedef ULONG zdos_wsa_u_long;
typedef unsigned short ADDRESS_FAMILY;
#define INVALID_SOCKET (SOCKET)(~0)
#define SOCKET_ERROR (-1)

#define AF_UNSPEC 0
#define AF_UNIX 1
#define AF_INET 2
#define AF_INET6 23
#define PF_UNSPEC AF_UNSPEC
#define PF_INET AF_INET
#define PF_INET6 AF_INET6
#define SOCK_STREAM 1
#define SOCK_DGRAM 2
#define SOCK_RAW 3
#define IPPROTO_IP 0
#define IPPROTO_ICMP 1
#define IPPROTO_TCP 6
#define IPPROTO_UDP 17
#define IPPROTO_IPV6 41

struct in_addr {
    union {
        struct { u_char s_b1, s_b2, s_b3, s_b4; } S_un_b;
        struct { u_short s_w1, s_w2; } S_un_w;
        u_long S_addr;
    } S_un;
};
#define s_addr S_un.S_addr
typedef struct in_addr IN_ADDR, *PIN_ADDR, *LPIN_ADDR;
struct sockaddr { ADDRESS_FAMILY sa_family; char sa_data[14]; };
typedef struct sockaddr SOCKADDR, *PSOCKADDR, *LPSOCKADDR;
struct sockaddr_in { ADDRESS_FAMILY sin_family; u_short sin_port; struct in_addr sin_addr; char sin_zero[8]; };
typedef struct sockaddr_in SOCKADDR_IN, *PSOCKADDR_IN, *LPSOCKADDR_IN;
struct sockaddr_storage { ADDRESS_FAMILY ss_family; char __ss_pad1[6]; long long __ss_align; char __ss_pad2[112]; };
typedef struct sockaddr_storage SOCKADDR_STORAGE, *PSOCKADDR_STORAGE;
struct in6_addr { union { u_char Byte[16]; u_short Word[8]; } u; };
#define s6_addr u.Byte
struct sockaddr_in6 { ADDRESS_FAMILY sin6_family; u_short sin6_port; u_long sin6_flowinfo; struct in6_addr sin6_addr; u_long sin6_scope_id; };
typedef struct sockaddr_in6 SOCKADDR_IN6, *PSOCKADDR_IN6;
#define INADDR_ANY (u_long)0x00000000
#define INADDR_LOOPBACK 0x7f000001
#define INADDR_BROADCAST (u_long)0xffffffff
#define INADDR_NONE 0xffffffff

/* SELECT */
#undef FD_SETSIZE
#undef FD_CLR
#undef FD_SET
#undef FD_ZERO
#undef FD_ISSET
#define FD_SETSIZE 64
#define fd_set zdos_wsa_fd_set
#define timeval zdos_wsa_timeval
#define pollfd zdos_wsa_pollfd
#define select zdos_wsa_select
typedef struct fd_set { u_int fd_count; SOCKET fd_array[FD_SETSIZE]; } fd_set, FD_SET, *PFD_SET, *LPFD_SET;
struct timeval { LONG tv_sec, tv_usec; };
typedef struct timeval TIMEVAL, *PTIMEVAL, *LPTIMEVAL;
int WINAPI __WSAFDIsSet(SOCKET, fd_set *);
#define FD_CLR(fd, set) do { u_int __i; for (__i = 0; __i < ((fd_set *)(set))->fd_count; __i++) { if (((fd_set *)(set))->fd_array[__i] == (fd)) { while (__i < ((fd_set *)(set))->fd_count - 1) { ((fd_set *)(set))->fd_array[__i] = ((fd_set *)(set))->fd_array[__i + 1]; __i++; } ((fd_set *)(set))->fd_count--; break; } } } while (0)
#define FD_SET(fd, set) do { u_int __i; for (__i = 0; __i < ((fd_set *)(set))->fd_count; __i++) if (((fd_set *)(set))->fd_array[__i] == (fd)) break; if (__i == ((fd_set *)(set))->fd_count && ((fd_set *)(set))->fd_count < FD_SETSIZE) { ((fd_set *)(set))->fd_array[__i] = (fd); ((fd_set *)(set))->fd_count++; } } while (0)
#define FD_ZERO(set) (((fd_set *)(set))->fd_count = 0)
#define FD_ISSET(fd, set) __WSAFDIsSet((SOCKET)(fd), (fd_set *)(set))

typedef struct pollfd { SOCKET fd; SHORT events, revents; } WSAPOLLFD, *PWSAPOLLFD, *LPWSAPOLLFD;
#undef POLLRDNORM
#define POLLRDNORM 0x0100
#undef POLLRDBAND
#define POLLRDBAND 0x0200
#undef POLLIN
#define POLLIN (POLLRDNORM | POLLRDBAND)
#undef POLLPRI
#define POLLPRI 0x0400
#undef POLLWRNORM
#define POLLWRNORM 0x0010
#undef POLLOUT
#define POLLOUT POLLWRNORM
#undef POLLWRBAND
#define POLLWRBAND 0x0020
#undef POLLERR
#define POLLERR 0x0001
#undef POLLHUP
#define POLLHUP 0x0002
#undef POLLNVAL
#define POLLNVAL 0x0004

/* START, ERRORS */
#define WSADESCRIPTION_LEN 256
#define WSASYS_STATUS_LEN 128
typedef struct WSAData {
    WORD wVersion, wHighVersion;
#if __SIZEOF_POINTER__ == 8
    unsigned short iMaxSockets, iMaxUdpDg;
    char *lpVendorInfo;
    char szDescription[WSADESCRIPTION_LEN + 1], szSystemStatus[WSASYS_STATUS_LEN + 1];
#else
    char szDescription[WSADESCRIPTION_LEN + 1], szSystemStatus[WSASYS_STATUS_LEN + 1];
    unsigned short iMaxSockets, iMaxUdpDg;
    char *lpVendorInfo;
#endif
} WSADATA, *LPWSADATA;
#define WSAEINTR 10004L
#define WSAEBADF 10009L
#define WSAEACCES 10013L
#define WSAEFAULT 10014L
#define WSAEINVAL 10022L
#define WSAEMFILE 10024L
#define WSAEWOULDBLOCK 10035L
#define WSAEINPROGRESS 10036L
#define WSAEALREADY 10037L
#define WSAENOTSOCK 10038L
#define WSAEDESTADDRREQ 10039L
#define WSAEMSGSIZE 10040L
#define WSAEPROTOTYPE 10041L
#define WSAENOPROTOOPT 10042L
#define WSAEPROTONOSUPPORT 10043L
#define WSAESOCKTNOSUPPORT 10044L
#define WSAEOPNOTSUPP 10045L
#define WSAEPFNOSUPPORT 10046L
#define WSAEAFNOSUPPORT 10047L
#define WSAEADDRINUSE 10048L
#define WSAEADDRNOTAVAIL 10049L
#define WSAENETDOWN 10050L
#define WSAENETUNREACH 10051L
#define WSAENETRESET 10052L
#define WSAECONNABORTED 10053L
#define WSAECONNRESET 10054L
#define WSAENOBUFS 10055L
#define WSAEISCONN 10056L
#define WSAENOTCONN 10057L
#define WSAESHUTDOWN 10058L
#define WSAETIMEDOUT 10060L
#define WSAECONNREFUSED 10061L
#define WSAEHOSTDOWN 10064L
#define WSAEHOSTUNREACH 10065L
#define WSASYSNOTREADY 10091L
#define WSAVERNOTSUPPORTED 10092L
#define WSANOTINITIALISED 10093L
#define WSATYPE_NOT_FOUND 10109L
#define WSAHOST_NOT_FOUND 11001L
#define WSATRY_AGAIN 11002L
#define WSANO_RECOVERY 11003L
#define WSANO_DATA 11004L

/* OPTIONS */
#define SOL_SOCKET 0xffff
#define SO_DEBUG 0x0001
#define SO_ACCEPTCONN 0x0002
#define SO_REUSEADDR 0x0004
#define SO_KEEPALIVE 0x0008
#define SO_DONTROUTE 0x0010
#define SO_BROADCAST 0x0020
#define SO_LINGER 0x0080
#define SO_OOBINLINE 0x0100
#define SO_DONTLINGER (int)(~SO_LINGER)
#define SO_EXCLUSIVEADDRUSE ((int)(~SO_REUSEADDR))
#define SO_SNDBUF 0x1001
#define SO_RCVBUF 0x1002
#define SO_SNDLOWAT 0x1003
#define SO_RCVLOWAT 0x1004
#define SO_SNDTIMEO 0x1005
#define SO_RCVTIMEO 0x1006
#define SO_ERROR 0x1007
#define SO_TYPE 0x1008
#define TCP_NODELAY 0x0001
#define IP_TTL 4
struct linger { u_short l_onoff, l_linger; };
typedef struct linger LINGER, *PLINGER;
#define IOCPARM_MASK 0x7f
#define IOC_VOID 0x20000000
#define IOC_OUT 0x40000000
#define IOC_IN 0x80000000
#define _IOR(x, y, t) (IOC_OUT | (((long)sizeof(t) & IOCPARM_MASK) << 16) | ((x) << 8) | (y))
#define _IOW(x, y, t) (IOC_IN | (((long)sizeof(t) & IOCPARM_MASK) << 16) | ((x) << 8) | (y))
#define FIONREAD 0x4004667F
#define FIONBIO 0x8004667E
#define MSG_OOB 0x1
#define MSG_PEEK 0x2
#define MSG_DONTROUTE 0x4
#define MSG_WAITALL 0x8
#define SD_RECEIVE 0x00
#define SD_SEND 0x01
#define SD_BOTH 0x02
#define SOMAXCONN 0x7fffffff

/* NAMES */
struct hostent { char *h_name; char **h_aliases; short h_addrtype, h_length; char **h_addr_list; };
#define h_addr h_addr_list[0]
typedef struct hostent HOSTENT, *PHOSTENT, *LPHOSTENT;
#if __SIZEOF_POINTER__ == 8
struct servent { char *s_name; char **s_aliases; char *s_proto; short s_port; };
#else
struct servent { char *s_name; char **s_aliases; short s_port; char *s_proto; };
#endif
struct protoent { char *p_name; char **p_aliases; short p_proto; };
typedef struct servent SERVENT, *PSERVENT;
typedef struct protoent PROTOENT, *PPROTOENT;

typedef struct _WSABUF { ULONG len; CHAR *buf; } WSABUF, *LPWSABUF;
typedef struct _OVERLAPPED WSAOVERLAPPED, *LPWSAOVERLAPPED;
typedef void(CALLBACK *LPWSAOVERLAPPED_COMPLETION_ROUTINE)(DWORD, DWORD, LPWSAOVERLAPPED, DWORD);
typedef struct _WSAPROTOCOL_INFOW *LPWSAPROTOCOL_INFOW;
typedef struct _WSAPROTOCOL_INFOA *LPWSAPROTOCOL_INFOA;
typedef unsigned int GROUP;
#define WSA_FLAG_OVERLAPPED 0x01
#define FD_READ 0x01
#define FD_WRITE 0x02
#define FD_OOB 0x04
#define FD_ACCEPT 0x08
#define FD_CONNECT 0x10
#define FD_CLOSE 0x20
#define FD_READ_BIT 0
#define FD_WRITE_BIT 1
#define FD_OOB_BIT 2
#define FD_ACCEPT_BIT 3
#define FD_CONNECT_BIT 4
#define FD_CLOSE_BIT 5
#define FD_MAX_EVENTS 10
#define FD_ALL_EVENTS 0x3F

/* WSAEventSelect's: an event (KERNEL's), the news since the last look */
typedef HANDLE WSAEVENT, *LPWSAEVENT;
typedef struct _WSANETWORKEVENTS {
    long lNetworkEvents;
    int iErrorCode[FD_MAX_EVENTS];
} WSANETWORKEVENTS, *LPWSANETWORKEVENTS;
#define WSA_INVALID_EVENT ((WSAEVENT)NULL)
#define WSA_MAXIMUM_WAIT_EVENTS 64
#define WSA_WAIT_EVENT_0 0
#define WSA_WAIT_IO_COMPLETION 0xC0
#define WSA_WAIT_TIMEOUT 258
#define WSA_WAIT_FAILED ((DWORD)0xFFFFFFFF)
#define WSA_INFINITE 0xFFFFFFFF
/* WSAAsyncSelect's message: wParam the socket, lParam these */
#define WSAMAKESELECTREPLY(event, error) ((LONG)(((WORD)(event)) | ((DWORD)(WORD)(error) << 16)))
#define WSAGETSELECTEVENT(lParam) LOWORD(lParam)
#define WSAGETSELECTERROR(lParam) HIWORD(lParam)
#define WSAMAKEASYNCREPLY(buflen, error) ((LONG)(((WORD)(buflen)) | ((DWORD)(WORD)(error) << 16)))
#define WSAGETASYNCBUFLEN(lParam) LOWORD(lParam)
#define WSAGETASYNCERROR(lParam) HIWORD(lParam)

/* WINSOCK 2'S EXTENSIONS: overlapped calls done before they return
   (the OVERLAPPED filled, its event set, a completion routine queued
   to the thread); the catalog's MSAFD Tcpip TCP and UDP; the DNS
   name space's host lookups */
#define WSA_IO_PENDING 997L
#define WSA_IO_INCOMPLETE 996L
#define WSA_E_NO_MORE 10110L
#define WSASERVICE_NOT_FOUND 10108L
#define CF_ACCEPT 0x0000
#define CF_REJECT 0x0001
#define CF_DEFER 0x0002
#define MAX_PROTOCOL_CHAIN 7
#define BASE_PROTOCOL 1
#define LAYERED_PROTOCOL 0
#define WSAPROTOCOL_LEN 255
#define XP1_CONNECTIONLESS 0x00000001
#define XP1_GUARANTEED_DELIVERY 0x00000002
#define XP1_GUARANTEED_ORDER 0x00000004
#define XP1_MESSAGE_ORIENTED 0x00000008
#define XP1_GRACEFUL_CLOSE 0x00000020
#define XP1_EXPEDITED_DATA 0x00000040
#define XP1_SUPPORT_BROADCAST 0x00000200
#define XP1_SUPPORT_MULTIPOINT 0x00000400
#define XP1_IFS_HANDLES 0x00020000
#define PFL_MATCHES_PROTOCOL_ZERO 0x00000008
#define BIGENDIAN 0x0000
#define LITTLEENDIAN 0x0001
#define NS_ALL 0
#define NS_DNS 12
#define LUP_DEEP 0x0001
#define LUP_RETURN_NAME 0x0010
#define LUP_RETURN_TYPE 0x0020
#define LUP_RETURN_VERSION 0x0040
#define LUP_RETURN_COMMENT 0x0080
#define LUP_RETURN_ADDR 0x0100
#define LUP_RETURN_BLOB 0x0200
#define LUP_RETURN_ALL 0x0FF0
#define LUP_FLUSHCACHE 0x1000
typedef struct _WSAPROTOCOLCHAIN { int ChainLen; DWORD ChainEntries[MAX_PROTOCOL_CHAIN]; } WSAPROTOCOLCHAIN, *LPWSAPROTOCOLCHAIN;
typedef struct _WSAPROTOCOL_INFOW {
    DWORD dwServiceFlags1, dwServiceFlags2, dwServiceFlags3, dwServiceFlags4, dwProviderFlags;
    GUID ProviderId;
    DWORD dwCatalogEntryId;
    WSAPROTOCOLCHAIN ProtocolChain;
    int iVersion, iAddressFamily, iMaxSockAddr, iMinSockAddr, iSocketType, iProtocol;
    int iProtocolMaxOffset, iNetworkByteOrder, iSecurityScheme;
    DWORD dwMessageSize, dwProviderReserved;
    WCHAR szProtocol[WSAPROTOCOL_LEN + 1];
} WSAPROTOCOL_INFOW;
typedef struct _WSAPROTOCOL_INFOA {
    DWORD dwServiceFlags1, dwServiceFlags2, dwServiceFlags3, dwServiceFlags4, dwProviderFlags;
    GUID ProviderId;
    DWORD dwCatalogEntryId;
    WSAPROTOCOLCHAIN ProtocolChain;
    int iVersion, iAddressFamily, iMaxSockAddr, iMinSockAddr, iSocketType, iProtocol;
    int iProtocolMaxOffset, iNetworkByteOrder, iSecurityScheme;
    DWORD dwMessageSize, dwProviderReserved;
    CHAR szProtocol[WSAPROTOCOL_LEN + 1];
} WSAPROTOCOL_INFOA;
#ifndef ZDOS_SOCKET_ADDRESS_DEFINED
#define ZDOS_SOCKET_ADDRESS_DEFINED
typedef struct _SOCKET_ADDRESS { LPSOCKADDR lpSockaddr; INT iSockaddrLength; } SOCKET_ADDRESS, *PSOCKET_ADDRESS, *LPSOCKET_ADDRESS;
#endif
typedef struct _CSADDR_INFO { SOCKET_ADDRESS LocalAddr, RemoteAddr; INT iSocketType, iProtocol; } CSADDR_INFO, *PCSADDR_INFO, *LPCSADDR_INFO;
typedef struct _AFPROTOCOLS { INT iAddressFamily, iProtocol; } AFPROTOCOLS, *PAFPROTOCOLS, *LPAFPROTOCOLS;
typedef enum _WSAEcomparator { COMP_EQUAL, COMP_NOTLESS } WSAECOMPARATOR;
typedef struct _WSAVersion { DWORD dwVersion; WSAECOMPARATOR ecHow; } WSAVERSION, *LPWSAVERSION;
typedef struct _WSAQuerySetW {
    DWORD dwSize;
    LPWSTR lpszServiceInstanceName;
    LPGUID lpServiceClassId;
    LPWSAVERSION lpVersion;
    LPWSTR lpszComment;
    DWORD dwNameSpace;
    LPGUID lpNSProviderId;
    LPWSTR lpszContext;
    DWORD dwNumberOfProtocols;
    LPAFPROTOCOLS lpafpProtocols;
    LPWSTR lpszQueryString;
    DWORD dwNumberOfCsAddrs;
    LPCSADDR_INFO lpcsaBuffer;
    DWORD dwOutputFlags;
    LPBLOB lpBlob;
} WSAQUERYSETW, *PWSAQUERYSETW, *LPWSAQUERYSETW;
typedef struct _WSAQuerySetA {
    DWORD dwSize;
    LPSTR lpszServiceInstanceName;
    LPGUID lpServiceClassId;
    LPWSAVERSION lpVersion;
    LPSTR lpszComment;
    DWORD dwNameSpace;
    LPGUID lpNSProviderId;
    LPSTR lpszContext;
    DWORD dwNumberOfProtocols;
    LPAFPROTOCOLS lpafpProtocols;
    LPSTR lpszQueryString;
    DWORD dwNumberOfCsAddrs;
    LPCSADDR_INFO lpcsaBuffer;
    DWORD dwOutputFlags;
    LPBLOB lpBlob;
} WSAQUERYSETA, *PWSAQUERYSETA, *LPWSAQUERYSETA;
typedef enum _WSAESETSERVICEOP { RNRSERVICE_REGISTER, RNRSERVICE_DEREGISTER, RNRSERVICE_DELETE } WSAESETSERVICEOP;
typedef struct _WSANAMESPACE_INFOW { GUID NSProviderId; DWORD dwNameSpace; BOOL fActive; DWORD dwVersion; LPWSTR lpszIdentifier; } WSANAMESPACE_INFOW, *LPWSANAMESPACE_INFOW;
typedef struct _WSANAMESPACE_INFOA { GUID NSProviderId; DWORD dwNameSpace; BOOL fActive; DWORD dwVersion; LPSTR lpszIdentifier; } WSANAMESPACE_INFOA, *LPWSANAMESPACE_INFOA;
typedef struct _QualityOfService *LPQOS;
typedef int(CALLBACK *LPCONDITIONPROC)(LPWSABUF, LPWSABUF, LPQOS, LPQOS, LPWSABUF, LPWSABUF, GROUP *, DWORD_PTR);

#ifndef RC_INVOKED
int WINAPI WSAStartup(WORD, LPWSADATA);
int WINAPI WSACleanup(void);
int WINAPI WSAGetLastError(void);
void WINAPI WSASetLastError(int);
SOCKET WINAPI socket(int, int, int);
SOCKET WINAPI WSASocketW(int, int, int, LPWSAPROTOCOL_INFOW, GROUP, DWORD);
SOCKET WINAPI WSASocketA(int, int, int, LPWSAPROTOCOL_INFOA, GROUP, DWORD);
int WINAPI closesocket(SOCKET);
int WINAPI bind(SOCKET, const struct sockaddr *, int);
int WINAPI listen(SOCKET, int);
SOCKET WINAPI accept(SOCKET, struct sockaddr *, int *);
int WINAPI connect(SOCKET, const struct sockaddr *, int);
int WINAPI shutdown(SOCKET, int);
int WINAPI send(SOCKET, const char *, int, int);
int WINAPI recv(SOCKET, char *, int, int);
int WINAPI sendto(SOCKET, const char *, int, int, const struct sockaddr *, int);
int WINAPI recvfrom(SOCKET, char *, int, int, struct sockaddr *, int *);
int WINAPI getsockname(SOCKET, struct sockaddr *, int *);
int WINAPI getpeername(SOCKET, struct sockaddr *, int *);
int WINAPI setsockopt(SOCKET, int, int, const char *, int);
int WINAPI getsockopt(SOCKET, int, int, char *, int *);
int WINAPI ioctlsocket(SOCKET, long, u_long *);
int WINAPI select(int, fd_set *, fd_set *, fd_set *, const struct timeval *) __asm__("select");
int WINAPI WSAPoll(LPWSAPOLLFD, ULONG, INT);
int WINAPI WSASend(SOCKET, LPWSABUF, DWORD, LPDWORD, DWORD, LPWSAOVERLAPPED, LPWSAOVERLAPPED_COMPLETION_ROUTINE);
int WINAPI WSARecv(SOCKET, LPWSABUF, DWORD, LPDWORD, LPDWORD, LPWSAOVERLAPPED, LPWSAOVERLAPPED_COMPLETION_ROUTINE);
int WINAPI WSAIoctl(SOCKET, DWORD, LPVOID, DWORD, LPVOID, DWORD, LPDWORD, LPWSAOVERLAPPED, LPWSAOVERLAPPED_COMPLETION_ROUTINE);
int WINAPI WSAEventSelect(SOCKET, HANDLE, long);
int WINAPI WSAAsyncSelect(SOCKET, HWND, u_int, long);
WSAEVENT WINAPI WSACreateEvent(void);
BOOL WINAPI WSACloseEvent(WSAEVENT);
BOOL WINAPI WSASetEvent(WSAEVENT);
BOOL WINAPI WSAResetEvent(WSAEVENT);
int WINAPI WSAEnumNetworkEvents(SOCKET, WSAEVENT, LPWSANETWORKEVENTS);
DWORD WINAPI WSAWaitForMultipleEvents(DWORD, const WSAEVENT *, BOOL, DWORD, BOOL);
INT WINAPI WSAStringToAddressA(LPSTR, INT, LPVOID, LPSOCKADDR, LPINT);
INT WINAPI WSAStringToAddressW(LPWSTR, INT, LPVOID, LPSOCKADDR, LPINT);
INT WINAPI WSAAddressToStringA(LPSOCKADDR, DWORD, LPVOID, LPSTR, LPDWORD);
INT WINAPI WSAAddressToStringW(LPSOCKADDR, DWORD, LPVOID, LPWSTR, LPDWORD);
u_short WINAPI htons(u_short);
u_short WINAPI ntohs(u_short);
u_long WINAPI htonl(u_long);
u_long WINAPI ntohl(u_long);
ULONG WINAPI inet_addr(const char *);
char *WINAPI inet_ntoa(struct in_addr);
#define gethostname zdos_wsa_gethostname
int WINAPI gethostname(char *, int) __asm__("gethostname");
int WINAPI GetHostNameW(PWSTR, int);
struct hostent *WINAPI gethostbyname(const char *);
struct hostent *WINAPI gethostbyaddr(const char *, int, int);
struct servent *WINAPI getservbyname(const char *, const char *);
struct servent *WINAPI getservbyport(int, const char *);
struct protoent *WINAPI getprotobyname(const char *);
int WINAPI WSASendTo(SOCKET, LPWSABUF, DWORD, LPDWORD, DWORD, const struct sockaddr *, int, LPWSAOVERLAPPED, LPWSAOVERLAPPED_COMPLETION_ROUTINE);
int WINAPI WSARecvFrom(SOCKET, LPWSABUF, DWORD, LPDWORD, LPDWORD, struct sockaddr *, LPINT, LPWSAOVERLAPPED, LPWSAOVERLAPPED_COMPLETION_ROUTINE);
BOOL WINAPI WSAGetOverlappedResult(SOCKET, LPWSAOVERLAPPED, LPDWORD, BOOL, LPDWORD);
SOCKET WINAPI WSAAccept(SOCKET, struct sockaddr *, LPINT, LPCONDITIONPROC, DWORD_PTR);
int WINAPI WSAConnect(SOCKET, const struct sockaddr *, int, LPWSABUF, LPWSABUF, LPQOS, LPQOS);
int WINAPI WSADuplicateSocketW(SOCKET, DWORD, LPWSAPROTOCOL_INFOW);
int WINAPI WSADuplicateSocketA(SOCKET, DWORD, LPWSAPROTOCOL_INFOA);
int WINAPI WSAHtonl(SOCKET, u_long, u_long *);
int WINAPI WSAHtons(SOCKET, u_short, u_short *);
int WINAPI WSANtohl(SOCKET, u_long, u_long *);
int WINAPI WSANtohs(SOCKET, u_short, u_short *);
int WINAPI WSACancelBlockingCall(void);
BOOL WINAPI WSAIsBlocking(void);
int WINAPI WSAEnumProtocolsW(LPINT, LPWSAPROTOCOL_INFOW, LPDWORD);
int WINAPI WSAEnumProtocolsA(LPINT, LPWSAPROTOCOL_INFOA, LPDWORD);
INT WINAPI WSAEnumNameSpaceProvidersW(LPDWORD, LPWSANAMESPACE_INFOW);
INT WINAPI WSAEnumNameSpaceProvidersA(LPDWORD, LPWSANAMESPACE_INFOA);
INT WINAPI WSASetServiceW(LPWSAQUERYSETW, WSAESETSERVICEOP, DWORD);
INT WINAPI WSASetServiceA(LPWSAQUERYSETA, WSAESETSERVICEOP, DWORD);
struct netent *WINAPI getnetbyname(const char *);
int WINAPI sethostname(const char *, int);
INT WINAPI WSALookupServiceBeginW(LPWSAQUERYSETW, DWORD, LPHANDLE);
INT WINAPI WSALookupServiceNextW(HANDLE, DWORD, LPDWORD, LPWSAQUERYSETW);
INT WINAPI WSALookupServiceEnd(HANDLE);
#endif
#ifndef WSAAPI
#define WSAAPI WINAPI
#endif
/* Winsock 1.1's lookups by message: the answer in the buffer, then
   the message (wParam the handle, lParam WSAMAKEASYNCREPLY) */
#define MAXGETHOSTSTRUCT 1024
HANDLE WSAAPI WSAAsyncGetHostByName(HWND, u_int, const char *, char *, int);
HANDLE WSAAPI WSAAsyncGetHostByAddr(HWND, u_int, const char *, int, int, char *, int);
HANDLE WSAAPI WSAAsyncGetServByName(HWND, u_int, const char *, const char *, char *, int);
HANDLE WSAAPI WSAAsyncGetServByPort(HWND, u_int, int, const char *, char *, int);
HANDLE WSAAPI WSAAsyncGetProtoByName(HWND, u_int, const char *, char *, int);
HANDLE WSAAPI WSAAsyncGetProtoByNumber(HWND, u_int, int, char *, int);
int WSAAPI WSACancelAsyncRequest(HANDLE);
/* blocking hooks: Winsock 1.1's, none in Winsock 2 */
FARPROC WSAAPI WSASetBlockingHook(FARPROC);
int WSAAPI WSAUnhookBlockingHook(void);
struct protoent *WSAAPI getprotobynumber(int);

typedef struct _WSAMSG {
    LPSOCKADDR name;
    INT namelen;
    LPWSABUF lpBuffers;
    ULONG dwBufferCount;
    WSABUF Control;
    ULONG dwFlags;
} WSAMSG, *PWSAMSG, *LPWSAMSG;
typedef struct _SOCKET_ADDRESS_LIST { INT iAddressCount; SOCKET_ADDRESS Address[1]; } SOCKET_ADDRESS_LIST, *PSOCKET_ADDRESS_LIST, *LPSOCKET_ADDRESS_LIST;
int WSAAPI WSARecvDisconnect(SOCKET, LPWSABUF);
int WSAAPI WSASendDisconnect(SOCKET, LPWSABUF);
int WSAAPI WSASendMsg(SOCKET, LPWSAMSG, DWORD, LPDWORD, LPWSAOVERLAPPED, LPWSAOVERLAPPED_COMPLETION_ROUTINE);
BOOL WSAAPI WSAConnectByNameA(SOCKET, LPCSTR, LPCSTR, LPDWORD, LPSOCKADDR, LPDWORD, LPSOCKADDR, const struct timeval *, LPWSAOVERLAPPED);
BOOL WSAAPI WSAConnectByNameW(SOCKET, LPWSTR, LPWSTR, LPDWORD, LPSOCKADDR, LPDWORD, LPSOCKADDR, const struct timeval *, LPWSAOVERLAPPED);
BOOL WSAAPI WSAConnectByList(SOCKET, PSOCKET_ADDRESS_LIST, LPDWORD, LPSOCKADDR, LPDWORD, LPSOCKADDR, const struct timeval *, LPWSAOVERLAPPED);
SOCKET WSAAPI WSAJoinLeaf(SOCKET, const struct sockaddr *, int, LPWSABUF, LPWSABUF, LPQOS, LPQOS, DWORD);
BOOL WSAAPI WSAGetQOSByName(SOCKET, LPWSABUF, LPQOS);
#define SIO_GET_EXTENSION_FUNCTION_POINTER 0xC8000006
#define SIO_KEEPALIVE_VALS 0x98000004
#define SIO_UDP_CONNRESET 0x9800000C
#define SIO_LOOPBACK_FAST_PATH 0x98000010
#ifdef UNICODE
#define WSASocket WSASocketW
#define WSAPROTOCOL_INFO WSAPROTOCOL_INFOW
#define LPWSAPROTOCOL_INFO LPWSAPROTOCOL_INFOW
#define WSANAMESPACE_INFO WSANAMESPACE_INFOW
#define LPWSANAMESPACE_INFO LPWSANAMESPACE_INFOW
#define WSAQUERYSET WSAQUERYSETW
#define LPWSAQUERYSET LPWSAQUERYSETW
#define WSADuplicateSocket WSADuplicateSocketW
#define WSAEnumProtocols WSAEnumProtocolsW
#define WSAConnectByName WSAConnectByNameW
#define WSAEnumNameSpaceProviders WSAEnumNameSpaceProvidersW
#define WSASetService WSASetServiceW
#define WSALookupServiceBegin WSALookupServiceBeginW
#define WSALookupServiceNext WSALookupServiceNextW
#else
#define WSASocket WSASocketA
#define WSAPROTOCOL_INFO WSAPROTOCOL_INFOA
#define LPWSAPROTOCOL_INFO LPWSAPROTOCOL_INFOA
#define WSANAMESPACE_INFO WSANAMESPACE_INFOA
#define LPWSANAMESPACE_INFO LPWSANAMESPACE_INFOA
#define WSADuplicateSocket WSADuplicateSocketA
#define WSAEnumProtocols WSAEnumProtocolsA
#define WSAEnumNameSpaceProviders WSAEnumNameSpaceProvidersA
#define WSAConnectByName WSAConnectByNameA
#endif
#ifdef __cplusplus
}
#endif
#endif
