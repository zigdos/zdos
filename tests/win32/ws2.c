/* WS2: WS2.ZDL as network programs use it, over the loopback (no card
   needed). A TCP echo, select, a non-blocking connect, names to
   addresses and back, event selects, time limits, shutdown; UDP and
   overlapped I/O; MSWSOCK's extensions; IP Helper's adapters and
   tables, a ping of the loopback, the connection tables; DNSAPI's
   names. Built with -lws2 */
#include <winsock2.h>
#include <ws2tcpip.h>
#include <mswsock.h>
#include <windows.h>
#include <iphlpapi.h>
#include <icmpapi.h>
#include <windns.h>
#include <stdlib.h>
#include "wt.h"
#include "zdos.h"

ZDOS_PROGRAM_FLAGS(0); /* a text program */

/* not in Windows' headers either: */
unsigned long WINAPI inet_network(const char *);

/* s bound to 127.0.0.1, any port; its address in at */
static int loopback(SOCKET s, struct sockaddr_in *at) {
    struct sockaddr_in sa;
    memset(&sa, 0, sizeof sa);
    sa.sin_family = AF_INET;
    sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (bind(s, (struct sockaddr *)&sa, sizeof sa) != 0)
        return 0;
    int n = sizeof *at;
    return getsockname(s, (struct sockaddr *)at, &n) == 0;
}

static int recv_all(SOCKET s, char *buf, int n) {
    int at = 0;
    while (at < n) {
        int r = recv(s, buf + at, n - at, 0);
        if (r <= 0)
            return at;
        at += r;
    }
    return at;
}

static const char *wsa(const char *what) { return why("%s: WSA error %d", what, WSAGetLastError()); }

/* A TCP ECHO: a server thread, a client sending 100 KB in pieces */
static DWORD WINAPI echo(LPVOID arg) {
    SOCKET ls = (SOCKET)(UINT_PTR)arg;
    SOCKET c = accept(ls, NULL, NULL);
    char buf[4096];
    int n;
    while ((n = recv(c, buf, sizeof buf, 0)) > 0)
        send(c, buf, n, 0);
    closesocket(c);
    return 0;
}

static const char *tcp_echo(void) {
    SOCKET ls = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    struct sockaddr_in at;
    CHECK(ls != INVALID_SOCKET && loopback(ls, &at) && listen(ls, SOMAXCONN) == 0, "a listening socket");
    HANDLE t = CreateThread(NULL, 0, echo, (LPVOID)(UINT_PTR)ls, 0, NULL);
    SOCKET c = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    BOOL on = TRUE;
    CHECK(setsockopt(c, IPPROTO_TCP, TCP_NODELAY, (char *)&on, sizeof on) == 0, "TCP_NODELAY");
    if (connect(c, (struct sockaddr *)&at, sizeof at) != 0)
        return wsa("connect");
    struct sockaddr_in peer;
    int plen = sizeof peer;
    CHECK(getpeername(c, (struct sockaddr *)&peer, &plen) == 0 && peer.sin_port == at.sin_port, "getpeername");
    static char out[100000], back[100000];
    for (int i = 0; i < (int)sizeof out; i++)
        out[i] = (char)(i * 13);
    int sent = 0, got = 0;
    while (got < (int)sizeof out) {
        if (sent < (int)sizeof out) {
            int n = send(c, out + sent, sizeof out - sent > 8192 ? 8192 : (int)sizeof out - sent, 0);
            if (n <= 0)
                return wsa("send");
            sent += n;
        }
        int n = recv(c, back + got, sizeof back - got, 0);
        if (n <= 0)
            return wsa("recv");
        got += n;
    }
    CHECK(memcmp(out, back, sizeof out) == 0, "the echo's bytes");
    CHECK(shutdown(c, SD_SEND) == 0, "shutdown");
    char x;
    CHECK(recv(c, &x, 1, 0) == 0, "the server's close seen");
    closesocket(c);
    WaitForSingleObject(t, 5000);
    CloseHandle(t);
    closesocket(ls);
    return NULL;
}

/* SELECT, NON-BLOCKING: connecting without waiting, a time limit */
static const char *nonblocking(void) {
    SOCKET ls = socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in at;
    CHECK(loopback(ls, &at) && listen(ls, 4) == 0, "a listening socket");
    SOCKET c = socket(AF_INET, SOCK_STREAM, 0);
    u_long on = 1;
    CHECK(ioctlsocket(c, FIONBIO, &on) == 0, "FIONBIO");
    int r = connect(c, (struct sockaddr *)&at, sizeof at);
    CHECK(r == 0 || WSAGetLastError() == WSAEWOULDBLOCK, "a non-blocking connect: %d", WSAGetLastError());
    fd_set w;
    FD_ZERO(&w);
    FD_SET(c, &w);
    struct timeval tv = {2, 0};
    CHECK(select(0, NULL, &w, NULL, &tv) == 1 && FD_ISSET(c, &w), "select for the connection");
    SOCKET in = accept(ls, NULL, NULL);
    CHECK(in != INVALID_SOCKET, "accept");
    char buf[8];
    CHECK(recv(c, buf, sizeof buf, 0) == SOCKET_ERROR && WSAGetLastError() == WSAEWOULDBLOCK, "nothing to read yet");
    fd_set rd;
    FD_ZERO(&rd);
    FD_SET(c, &rd);
    tv.tv_sec = 0;
    tv.tv_usec = 100000;
    DWORD t0 = GetTickCount();
    CHECK(select(0, &rd, NULL, NULL, &tv) == 0 && GetTickCount() - t0 >= 80, "select's time limit");
    send(in, "abc", 3, 0);
    FD_ZERO(&rd);
    FD_SET(c, &rd);
    tv.tv_sec = 2;
    CHECK(select(0, &rd, NULL, NULL, &tv) == 1, "select for data");
    u_long avail = 0;
    CHECK(ioctlsocket(c, FIONREAD, &avail) == 0 && avail == 3, "FIONREAD %lu", avail);
    closesocket(in);
    closesocket(c);
    /* a blocking socket's receive time limit */
    SOCKET b = socket(AF_INET, SOCK_STREAM, 0);
    connect(b, (struct sockaddr *)&at, sizeof at);
    in = accept(ls, NULL, NULL);
    DWORD ms = 100;
    CHECK(setsockopt(b, SOL_SOCKET, SO_RCVTIMEO, (char *)&ms, sizeof ms) == 0, "SO_RCVTIMEO");
    CHECK(recv(b, buf, sizeof buf, 0) == SOCKET_ERROR && WSAGetLastError() == WSAETIMEDOUT, "a receive timed out: %d",
          WSAGetLastError());
    closesocket(in);
    closesocket(b);
    closesocket(ls);
    /* a refused connection */
    SOCKET r2 = socket(AF_INET, SOCK_STREAM, 0);
    CHECK(connect(r2, (struct sockaddr *)&at, sizeof at) == SOCKET_ERROR && WSAGetLastError() == WSAECONNREFUSED,
          "refused: %d", WSAGetLastError());
    closesocket(r2);
    return NULL;
}

/* NAMES: getaddrinfo and back, the host's own name */
static const char *names(void) {
    struct addrinfo hints, *res = NULL;
    memset(&hints, 0, sizeof hints);
    hints.ai_family = AF_INET;
    hints.ai_socktype = SOCK_STREAM;
    CHECK(getaddrinfo("localhost", "80", &hints, &res) == 0 && res, "getaddrinfo localhost");
    struct sockaddr_in *sin = (struct sockaddr_in *)res->ai_addr;
    CHECK(sin->sin_addr.s_addr == htonl(INADDR_LOOPBACK) && sin->sin_port == htons(80), "its address");
    char host[64], serv[16];
    CHECK(getnameinfo(res->ai_addr, (socklen_t)res->ai_addrlen, host, sizeof host, serv, sizeof serv, NI_NUMERICHOST | NI_NUMERICSERV) == 0 &&
              strcmp(host, "127.0.0.1") == 0 && strcmp(serv, "80") == 0,
          "getnameinfo: %s %s", host, serv);
    freeaddrinfo(res);
    hints.ai_flags = AI_NUMERICHOST;
    CHECK(getaddrinfo("10.1.2.3", NULL, &hints, &res) == 0, "a numeric host");
    freeaddrinfo(res);
    CHECK(getaddrinfo("no.such.host.invalid", NULL, &hints, &res) != 0, "a name not there");
    char me[256];
    CHECK(gethostname(me, sizeof me) == 0 && me[0], "gethostname");
    struct protoent *pe = getprotobynumber(IPPROTO_TCP);
    CHECK(pe && strcmp(pe->p_name, "tcp") == 0, "getprotobynumber");
    struct in_addr lo;
    lo.s_addr = htonl(INADDR_LOOPBACK);
    struct hostent *he = gethostbyaddr((const char *)&lo, 4, AF_INET);
    CHECK(he && strcmp(he->h_name, "localhost") == 0, "gethostbyaddr");
    CHECK(inet_network("10.1") == 0x0A01 && inet_network("1.2.3.4") == 0x01020304, "inet_network");
    CHECK(WSASetBlockingHook(NULL) == NULL && WSAGetLastError() == WSAEOPNOTSUPP, "WSASetBlockingHook");
    return NULL;
}

/* EVENT SELECT: a server's accept, read and close as events */
static const char *event_select(void) {
    SOCKET ls = socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in at;
    CHECK(loopback(ls, &at) && listen(ls, 4) == 0, "a listening socket");
    WSAEVENT ev = WSACreateEvent();
    CHECK(WSAEventSelect(ls, ev, FD_ACCEPT) == 0, "WSAEventSelect");
    SOCKET c = socket(AF_INET, SOCK_STREAM, 0);
    connect(c, (struct sockaddr *)&at, sizeof at);
    CHECK(WSAWaitForMultipleEvents(1, &ev, FALSE, 2000, FALSE) == WSA_WAIT_EVENT_0, "FD_ACCEPT signalled");
    WSANETWORKEVENTS ne;
    CHECK(WSAEnumNetworkEvents(ls, ev, &ne) == 0 && (ne.lNetworkEvents & FD_ACCEPT) && ne.iErrorCode[FD_ACCEPT_BIT] == 0,
          "WSAEnumNetworkEvents accept");
    SOCKET in = accept(ls, NULL, NULL);
    WSAEVENT ev2 = WSACreateEvent();
    WSAEventSelect(in, ev2, FD_READ | FD_CLOSE);
    send(c, "x", 1, 0);
    CHECK(WSAWaitForMultipleEvents(1, &ev2, FALSE, 2000, FALSE) == WSA_WAIT_EVENT_0, "FD_READ signalled");
    WSAEnumNetworkEvents(in, ev2, &ne);
    CHECK(ne.lNetworkEvents & FD_READ, "FD_READ");
    char b;
    recv(in, &b, 1, 0);
    closesocket(c);
    CHECK(WSAWaitForMultipleEvents(1, &ev2, FALSE, 2000, FALSE) == WSA_WAIT_EVENT_0, "FD_CLOSE signalled");
    WSAEnumNetworkEvents(in, ev2, &ne);
    CHECK(ne.lNetworkEvents & FD_CLOSE, "FD_CLOSE");
    closesocket(in);
    closesocket(ls);
    WSACloseEvent(ev);
    WSACloseEvent(ev2);
    return NULL;
}

/* UDP: a datagram to itself in two pieces, received overlapped; the
   protocols' catalog, localhost by the name service */
static const char *udp_overlapped(void) {
    SOCKET s = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    struct sockaddr_in at;
    CHECK(s != INVALID_SOCKET && loopback(s, &at), "a UDP socket");
    WSABUF parts[2] = {{3, "hel"}, {2, "lo"}};
    DWORD sent = 0;
    CHECK(WSASendTo(s, parts, 2, &sent, 0, (struct sockaddr *)&at, sizeof at, NULL, NULL) == 0 && sent == 5, "WSASendTo");
    char buf[16] = {0};
    WSABUF into = {sizeof buf, buf};
    WSAOVERLAPPED ov;
    memset(&ov, 0, sizeof ov);
    ov.hEvent = WSACreateEvent();
    DWORD got = 0, flags = 0;
    struct sockaddr_in from;
    int flen = sizeof from;
    CHECK(WSARecvFrom(s, &into, 1, &got, &flags, (struct sockaddr *)&from, &flen, &ov, NULL) == 0 && got == 5, "WSARecvFrom");
    CHECK(WaitForSingleObject(ov.hEvent, 0) == WAIT_OBJECT_0, "WSARecvFrom's event");
    got = 0;
    CHECK(WSAGetOverlappedResult(s, &ov, &got, FALSE, &flags) && got == 5 && memcmp(buf, "hello", 5) == 0,
          "WSAGetOverlappedResult");
    CHECK(from.sin_port == at.sin_port, "WSARecvFrom's address");
    WSACloseEvent(ov.hEvent);
    closesocket(s);
    DWORD size = 0;
    CHECK(WSAEnumProtocolsW(NULL, NULL, &size) == SOCKET_ERROR && WSAGetLastError() == WSAENOBUFS && size, "WSAEnumProtocolsW's size");
    static BYTE protos[4096];
    size = sizeof protos;
    int n = WSAEnumProtocolsW(NULL, (LPWSAPROTOCOL_INFOW)protos, &size);
    WSAPROTOCOL_INFOW *p = (WSAPROTOCOL_INFOW *)protos;
    CHECK(n >= 2 && p[0].iProtocol == IPPROTO_TCP && p[1].iSocketType == SOCK_DGRAM, "WSAEnumProtocolsW");
    WSAQUERYSETW q;
    memset(&q, 0, sizeof q);
    q.dwSize = sizeof q;
    q.lpszServiceInstanceName = L"localhost";
    q.dwNameSpace = NS_DNS;
    HANDLE look;
    CHECK(WSALookupServiceBeginW(&q, LUP_RETURN_ADDR | LUP_RETURN_NAME, &look) == 0, "WSALookupServiceBeginW");
    static BYTE res[1024];
    size = sizeof res;
    WSAQUERYSETW *r = (WSAQUERYSETW *)res;
    CHECK(WSALookupServiceNextW(look, LUP_RETURN_ADDR | LUP_RETURN_NAME, &size, r) == 0 && r->dwNumberOfCsAddrs == 1 &&
              ((struct sockaddr_in *)r->lpcsaBuffer[0].RemoteAddr.lpSockaddr)->sin_addr.s_addr == htonl(INADDR_LOOPBACK) &&
              r->lpszServiceInstanceName && wcscmp(r->lpszServiceInstanceName, L"localhost") == 0,
          "WSALookupServiceNextW");
    size = sizeof res;
    CHECK(WSALookupServiceNextW(look, 0, &size, r) == SOCKET_ERROR && WSAGetLastError() == WSA_E_NO_MORE, "its end");
    WSALookupServiceEnd(look);
    return NULL;
}

/* MSWSOCK: AcceptEx, ConnectEx with first data, TransmitFile,
   DisconnectEx, WSASendMsg, WSARecvMsg */
static void *extension(SOCKET s, GUID id) {
    void *f = NULL;
    DWORD got = 0;
    if (WSAIoctl(s, SIO_GET_EXTENSION_FUNCTION_POINTER, &id, sizeof id, &f, sizeof f, &got, NULL, NULL) != 0)
        return NULL;
    return f;
}

static const char *extensions(void) {
    SOCKET ls = socket(AF_INET, SOCK_STREAM, 0), as = socket(AF_INET, SOCK_STREAM, 0), cs = socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in lat, cat;
    CHECK(ls != INVALID_SOCKET && as != INVALID_SOCKET && cs != INVALID_SOCKET && loopback(ls, &lat) && listen(ls, 4) == 0 &&
              loopback(cs, &cat),
          "sockets for AcceptEx");
    LPFN_ACCEPTEX accept_ex = (LPFN_ACCEPTEX)extension(ls, (GUID)WSAID_ACCEPTEX);
    LPFN_CONNECTEX connect_ex = (LPFN_CONNECTEX)extension(cs, (GUID)WSAID_CONNECTEX);
    LPFN_GETACCEPTEXSOCKADDRS addrs = (LPFN_GETACCEPTEXSOCKADDRS)extension(ls, (GUID)WSAID_GETACCEPTEXSOCKADDRS);
    LPFN_DISCONNECTEX disconnect_ex = (LPFN_DISCONNECTEX)extension(cs, (GUID)WSAID_DISCONNECTEX);
    LPFN_WSARECVMSG recv_msg = (LPFN_WSARECVMSG)extension(cs, (GUID)WSAID_WSARECVMSG);
    CHECK(accept_ex && connect_ex && addrs && disconnect_ex && recv_msg, "WSAIoctl's extensions");
    const DWORD slot = sizeof(struct sockaddr_in) + 16;
    char abuf[5 + 2 * (sizeof(struct sockaddr_in) + 16)];
    OVERLAPPED ov;
    memset(&ov, 0, sizeof ov);
    ov.hEvent = CreateEventW(NULL, TRUE, FALSE, NULL);
    DWORD got = 0;
    CHECK(!accept_ex(ls, as, abuf, 5, slot, slot, &got, &ov) && WSAGetLastError() == WSA_IO_PENDING, "AcceptEx pending");
    DWORD sent = 0;
    CHECK(connect_ex(cs, (struct sockaddr *)&lat, sizeof lat, "hello", 5, &sent, NULL) && sent == 5, "ConnectEx");
    CHECK(WaitForSingleObject(ov.hEvent, 10000) == WAIT_OBJECT_0 && ov.InternalHigh == 5 && memcmp(abuf, "hello", 5) == 0,
          "AcceptEx's first data");
    CHECK(setsockopt(as, SOL_SOCKET, SO_UPDATE_ACCEPT_CONTEXT, (char *)&ls, sizeof ls) == 0, "SO_UPDATE_ACCEPT_CONTEXT");
    struct sockaddr *local = NULL, *remote = NULL;
    int llen = 0, rlen = 0;
    addrs(abuf, 5, slot, slot, &local, &llen, &remote, &rlen);
    CHECK(remote && ((struct sockaddr_in *)remote)->sin_port == cat.sin_port && ((struct sockaddr_in *)local)->sin_port == lat.sin_port,
          "GetAcceptExSockaddrs");
    char rb[16];
    CHECK(send(as, "world", 5, 0) == 5 && recv_all(cs, rb, 5) == 5 && memcmp(rb, "world", 5) == 0, "the accepted socket");
    char path[MAX_PATH], name[MAX_PATH];
    GetTempPathA(sizeof path, path);
    GetTempFileNameA(path, "NET", 0, name);
    HANDLE f = CreateFileA(name, GENERIC_READ | GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, 0, NULL);
    DWORD w = 0;
    CHECK(f != INVALID_HANDLE_VALUE && WriteFile(f, "file-data", 9, &w, NULL) && w == 9, "TransmitFile's file");
    SetFilePointer(f, 0, NULL, FILE_BEGIN);
    CHECK(TransmitFile(as, f, 0, 0, NULL, NULL, 0) && recv_all(cs, rb, 9) == 9 && memcmp(rb, "file-data", 9) == 0, "TransmitFile");
    CloseHandle(f);
    DeleteFileA(name);
    CHECK(disconnect_ex(cs, NULL, 0, 0) && recv(as, rb, sizeof rb, 0) == 0, "DisconnectEx");
    closesocket(as);
    closesocket(cs);
    CloseHandle(ov.hEvent);
    SOCKET ns = socket(AF_INET, SOCK_STREAM, 0);
    char port[8];
    snprintf(port, sizeof port, "%u", ntohs(lat.sin_port));
    CHECK(WSAConnectByNameA(ns, "localhost", port, NULL, NULL, NULL, NULL, NULL, NULL), "WSAConnectByNameA");
    SOCKET in = accept(ls, NULL, NULL);
    CHECK(in != INVALID_SOCKET, "WSAConnectByNameA's accept");
    closesocket(in);
    closesocket(ns);
    closesocket(ls);
    SOCKET u1 = socket(AF_INET, SOCK_DGRAM, 0), u2 = socket(AF_INET, SOCK_DGRAM, 0);
    struct sockaddr_in a1, a2;
    CHECK(loopback(u1, &a1) && loopback(u2, &a2), "UDP sockets");
    BOOL off = FALSE;
    CHECK(WSAIoctl(u2, SIO_UDP_CONNRESET, &off, sizeof off, NULL, 0, &got, NULL, NULL) == 0, "SIO_UDP_CONNRESET");
    WSABUF wb = {5, "ping!"};
    WSAMSG m;
    memset(&m, 0, sizeof m);
    m.name = (LPSOCKADDR)&a2;
    m.namelen = sizeof a2;
    m.lpBuffers = &wb;
    m.dwBufferCount = 1;
    CHECK(WSASendMsg(u1, &m, 0, &sent, NULL, NULL) == 0 && sent == 5, "WSASendMsg");
    struct sockaddr_in from;
    WSABUF rbuf = {sizeof rb, rb};
    WSAMSG rm;
    memset(&rm, 0, sizeof rm);
    rm.name = (LPSOCKADDR)&from;
    rm.namelen = sizeof from;
    rm.lpBuffers = &rbuf;
    rm.dwBufferCount = 1;
    got = 0;
    CHECK(recv_msg(u2, &rm, &got, NULL, NULL) == 0 && got == 5 && memcmp(rb, "ping!", 5) == 0 && from.sin_port == a1.sin_port &&
              rm.Control.len == 0,
          "WSARecvMsg");
    closesocket(u1);
    closesocket(u2);
    return NULL;
}

/* IP HELPER: adapters, names and numbers, tables, the first notice */
static HANDLE told;
static volatile LONG initial;

static VOID NTAPI on_change(PVOID ctx, PMIB_IPINTERFACE_ROW row, MIB_NOTIFICATION_TYPE type) {
    (void)ctx;
    if (row == NULL && type == MibInitialNotification)
        initial = 1;
    SetEvent(told);
}

static const char *ip_helper(void) {
    ULONG size = 0;
    CHECK(GetAdaptersAddresses(AF_UNSPEC, GAA_FLAG_INCLUDE_GATEWAYS, NULL, NULL, &size) == ERROR_BUFFER_OVERFLOW && size,
          "GetAdaptersAddresses's size");
    ULONG small = size - 1;
    IP_ADAPTER_ADDRESSES *list = malloc(size);
    CHECK(GetAdaptersAddresses(AF_UNSPEC, GAA_FLAG_INCLUDE_GATEWAYS, NULL, list, &small) == ERROR_BUFFER_OVERFLOW && small == size,
          "GetAdaptersAddresses too small");
    CHECK(GetAdaptersAddresses(AF_UNSPEC, GAA_FLAG_INCLUDE_GATEWAYS, NULL, list, &size) == NO_ERROR, "GetAdaptersAddresses");
    IP_ADAPTER_ADDRESSES *loop = NULL;
    int adapters = 0;
    for (IP_ADAPTER_ADDRESSES *p = list; p; p = p->Next) {
        adapters++;
        CHECK(p->Length == sizeof *p && p->FriendlyName && p->Description && p->AdapterName, "an adapter's record");
        if (p->IfType == IF_TYPE_SOFTWARE_LOOPBACK)
            loop = p;
        else
            CHECK(p->IfType == IF_TYPE_ETHERNET_CSMACD && p->PhysicalAddressLength == 6, "a card's record");
    }
    CHECK(loop && loop->FirstUnicastAddress && loop->OperStatus == IfOperStatusUp, "the loopback");
    struct sockaddr_in *lo = (struct sockaddr_in *)loop->FirstUnicastAddress->Address.lpSockaddr;
    CHECK(lo->sin_family == AF_INET && lo->sin_addr.s_addr == htonl(INADDR_LOOPBACK) && loop->FirstUnicastAddress->OnLinkPrefixLength == 8,
          "the loopback's address");
    DWORD n = 0;
    CHECK(GetNumberOfInterfaces(&n) == NO_ERROR && (int)n == adapters, "GetNumberOfInterfaces");
    char name[IF_NAMESIZE];
    CHECK(if_indextoname(loop->IfIndex, name) && if_nametoindex(name) == loop->IfIndex, "if_indextoname");
    NET_LUID luid;
    NET_IFINDEX index = 0;
    CHECK(ConvertInterfaceIndexToLuid(loop->IfIndex, &luid) == NO_ERROR && luid.Value == loop->Luid.Value &&
              ConvertInterfaceLuidToIndex(&luid, &index) == NO_ERROR && index == loop->IfIndex,
          "LUID and index");
    DWORD best = 0;
    CHECK(GetBestInterface(htonl(INADDR_LOOPBACK), &best) == NO_ERROR && best == loop->IfIndex, "GetBestInterface");
    FIXED_INFO *fi = NULL;
    ULONG fsize = 0;
    CHECK(GetNetworkParams(NULL, &fsize) == ERROR_BUFFER_OVERFLOW && fsize >= sizeof(FIXED_INFO), "GetNetworkParams's size");
    fi = malloc(fsize);
    CHECK(GetNetworkParams(fi, &fsize) == NO_ERROR && fi->HostName[0], "GetNetworkParams");
    MIB_IF_TABLE2 *t2 = NULL;
    CHECK(GetIfTable2(&t2) == NO_ERROR && t2->NumEntries == n, "GetIfTable2");
    FreeMibTable(t2);
    MIB_IF_ROW2 row;
    memset(&row, 0, sizeof row);
    row.InterfaceLuid = luid;
    CHECK(GetIfEntry2(&row) == NO_ERROR && row.Type == IF_TYPE_SOFTWARE_LOOPBACK && row.OperStatus == IfOperStatusUp, "GetIfEntry2");
    ULONG isize = 0;
    CHECK(GetIfTable(NULL, &isize, FALSE) == ERROR_INSUFFICIENT_BUFFER, "GetIfTable's size");
    MIB_IFTABLE *t1 = malloc(isize);
    CHECK(GetIfTable(t1, &isize, FALSE) == NO_ERROR && t1->dwNumEntries == n, "GetIfTable");
    MIB_UNICASTIPADDRESS_TABLE *ut = NULL;
    CHECK(GetUnicastIpAddressTable(AF_INET, &ut) == NO_ERROR && ut->NumEntries >= 1, "GetUnicastIpAddressTable");
    FreeMibTable(ut);
    told = CreateEventW(NULL, FALSE, FALSE, NULL);
    HANDLE note = NULL;
    CHECK(NotifyIpInterfaceChange(AF_UNSPEC, on_change, NULL, TRUE, &note) == NO_ERROR && WaitForSingleObject(told, 2000) == WAIT_OBJECT_0 &&
              initial,
          "NotifyIpInterfaceChange");
    CHECK(CancelMibChangeNotify2(note) == NO_ERROR, "CancelMibChangeNotify2");
    free(list);
    free(fi);
    free(t1);
    return NULL;
}

/* PING: an echo of the loopback, as a monitoring tool sends it */
static const char *icmp_echo(void) {
    HANDLE h = IcmpCreateFile();
    CHECK(h != INVALID_HANDLE_VALUE, "IcmpCreateFile");
    char data[32];
    memset(data, 'x', sizeof data);
    DWORD size = sizeof(ICMP_ECHO_REPLY) + sizeof data + 8;
    char *buf = malloc(size);
    DWORD n = IcmpSendEcho(h, htonl(INADDR_LOOPBACK), data, sizeof data, NULL, buf, size, 2000);
    ICMP_ECHO_REPLY *r = (ICMP_ECHO_REPLY *)buf;
    CHECK(n == 1 && r->Status == IP_SUCCESS && r->Address == htonl(INADDR_LOOPBACK), "IcmpSendEcho: %lu, status %lu", n,
          (unsigned long)r->Status);
    CHECK(r->DataSize == sizeof data && r->Data == buf + sizeof(ICMP_ECHO_REPLY) && r->Options.Ttl > 0, "the reply's data");
    n = IcmpSendEcho2(h, NULL, NULL, NULL, htonl(INADDR_LOOPBACK), data, sizeof data, NULL, buf, size, 2000);
    CHECK(n == 1 && r->Status == IP_SUCCESS, "IcmpSendEcho2");
    HANDLE ev = CreateEventW(NULL, FALSE, FALSE, NULL);
    SetLastError(0);
    CHECK(IcmpSendEcho2(h, ev, NULL, NULL, htonl(INADDR_LOOPBACK), data, sizeof data, NULL, buf, size, 2000) == 0 &&
              GetLastError() == ERROR_NOT_SUPPORTED,
          "IcmpSendEcho2 with an event");
    CHECK(IcmpSendEcho(h, htonl(INADDR_LOOPBACK), data, sizeof data, NULL, buf, sizeof(ICMP_ECHO_REPLY), 2000) == 0 &&
              GetLastError() == IP_BUF_TOO_SMALL,
          "a reply buffer too small");
    CloseHandle(ev);
    CHECK(IcmpCloseHandle(h), "IcmpCloseHandle");
    CHECK(Icmp6CreateFile() == INVALID_HANDLE_VALUE && GetLastError() == ERROR_NOT_SUPPORTED, "Icmp6CreateFile");
    free(buf);
    return NULL;
}

/* CONNECTION TABLES: the suite's own listener and UDP socket among
   them, as netstat shows them */
static const char *tcp_tables(void) {
    SOCKET ls = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    struct sockaddr_in at;
    CHECK(ls != INVALID_SOCKET && loopback(ls, &at) && listen(ls, 4) == 0, "a listening socket");
    SOCKET us = socket(AF_INET, SOCK_DGRAM, 0);
    struct sockaddr_in uat;
    CHECK(us != INVALID_SOCKET && loopback(us, &uat), "a UDP socket");
    DWORD size = 0;
    CHECK(GetExtendedTcpTable(NULL, &size, TRUE, AF_INET, TCP_TABLE_OWNER_PID_LISTENER, 0) == ERROR_INSUFFICIENT_BUFFER && size,
          "GetExtendedTcpTable's size");
    MIB_TCPTABLE_OWNER_PID *t = malloc(size);
    CHECK(GetExtendedTcpTable(t, &size, TRUE, AF_INET, TCP_TABLE_OWNER_PID_LISTENER, 0) == NO_ERROR, "GetExtendedTcpTable");
    int found = 0;
    for (DWORD i = 0; i < t->dwNumEntries; i++) {
        CHECK(t->table[i].dwState == MIB_TCP_STATE_LISTEN, "a listener's state");
        if ((u_short)t->table[i].dwLocalPort == at.sin_port && t->table[i].dwLocalAddr == htonl(INADDR_LOOPBACK))
            found = 1;
    }
    CHECK(found, "the listener in the table (%lu rows)", (unsigned long)t->dwNumEntries);
    free(t);
    size = 0;
    CHECK(GetTcpTable(NULL, &size, FALSE) == ERROR_INSUFFICIENT_BUFFER, "GetTcpTable's size");
    MIB_TCPTABLE *bt = malloc(size);
    CHECK(GetTcpTable(bt, &size, FALSE) == NO_ERROR && bt->dwNumEntries >= 1, "GetTcpTable");
    free(bt);
    size = 0;
    CHECK(GetExtendedUdpTable(NULL, &size, FALSE, AF_INET, UDP_TABLE_OWNER_PID, 0) == ERROR_INSUFFICIENT_BUFFER, "UDP's size");
    MIB_UDPTABLE_OWNER_PID *u = malloc(size);
    CHECK(GetExtendedUdpTable(u, &size, FALSE, AF_INET, UDP_TABLE_OWNER_PID, 0) == NO_ERROR, "GetExtendedUdpTable");
    found = 0;
    for (DWORD i = 0; i < u->dwNumEntries; i++)
        if ((u_short)u->table[i].dwLocalPort == uat.sin_port)
            found = 1;
    CHECK(found, "the UDP socket in the table");
    free(u);
    MIB_TCPSTATS ts;
    MIB_UDPSTATS us_;
    CHECK(GetTcpStatistics(&ts) == NO_ERROR && ts.dwNumConns >= 1, "GetTcpStatistics");
    CHECK(GetUdpStatistics(&us_) == NO_ERROR && us_.dwNumAddrs >= 1, "GetUdpStatistics");
    closesocket(ls);
    closesocket(us);
    return NULL;
}

/* DNSAPI: localhost's A record, no AAAA */
static const char *dns_query(void) {
    DNS_RECORDW *r = NULL;
    DNS_STATUS st = DnsQuery_W(L"localhost", DNS_TYPE_A, DNS_QUERY_STANDARD, NULL, (PDNS_RECORD *)&r, NULL);
    CHECK(st == 0 && r, "DnsQuery_W: %ld", (long)st);
    CHECK(r->wType == DNS_TYPE_A && r->Data.A.IpAddress == htonl(INADDR_LOOPBACK) && wcscmp(r->pName, L"localhost") == 0 &&
              r->Flags.S.Section == DnsSectionAnswer && r->pNext == NULL,
          "the record");
    DnsRecordListFree((PDNS_RECORD)r, DnsFreeRecordList);
    DNS_RECORDA *ra = NULL;
    CHECK(DnsQuery_A("127.0.0.1", DNS_TYPE_A, 0, NULL, (PDNS_RECORD *)&ra, NULL) == 0 && ra->Data.A.IpAddress == htonl(INADDR_LOOPBACK),
          "DnsQuery_A of an address");
    DnsFree(ra, DnsFreeRecordList);
    ra = NULL;
    CHECK(DnsQuery_A("localhost", DNS_TYPE_AAAA, 0, NULL, (PDNS_RECORD *)&ra, NULL) == DNS_INFO_NO_RECORDS && ra == NULL, "AAAA");
    return NULL;
}

static const struct wt_case cases[] = {
    CASE(tcp_echo), CASE(nonblocking), CASE(names), CASE(event_select), CASE(udp_overlapped), CASE(extensions), CASE(ip_helper),
    CASE(icmp_echo), CASE(tcp_tables), CASE(dns_query),
};

int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR c, int d) {
    (void)a, (void)b, (void)c, (void)d;
    WSADATA wd;
    if (WSAStartup(MAKEWORD(2, 2), &wd) != 0) {
        printf("WS2 FAIL 1 of 1: WSAStartup\n");
        return 1;
    }
    int r = wt_main("WS2", cases, COUNT(cases));
    WSACleanup();
    return r;
}
