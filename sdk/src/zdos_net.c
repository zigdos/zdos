/* sys/socket.h: IPv4 TCP and UDP sockets on ZDOS's group "net", AF_UNIX
 * streams on the kernel's local sockets (group "files"). A socket is a
 * descriptor like a file's (zdos_fs.c): read, write, close, poll, select
 * and fcntl O_NONBLOCK work on it. */
#include "zdos.h"
#include "zdos_errno.h"
#include "zdos_internal.h"
#include <errno.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <stdlib.h>
#include <string.h>
#include <stddef.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

static int fail(int e) {
    errno = e;
    return -1;
}

// -1 with errno from the ZDOS call that just failed
static int fail_last(void) {
    errno = zdos_errno_from_last_error();
    return -1;
}

static int to_net(const struct sockaddr *a, socklen_t len, zdos_net_address *out) {
    if (a == NULL || len < sizeof(struct sockaddr_in)) {
        return fail(EINVAL);
    }
    if (a->sa_family != AF_INET) {
        return fail(EAFNOSUPPORT);
    }
    const struct sockaddr_in *sin = (const struct sockaddr_in *)a;
    memcpy(out->addr, &sin->sin_addr.s_addr, 4);
    out->port = ntohs(sin->sin_port);
    out->pad = 0;
    return 0;
}

// Into a, cut to *len; *len gets the whole size
static void from_net(const zdos_net_address *n, struct sockaddr *a, socklen_t *len) {
    if (a == NULL || len == NULL) {
        return;
    }
    struct sockaddr_in sin;
    memset(&sin, 0, sizeof(sin));
    sin.sin_family = AF_INET;
    sin.sin_port = htons(n->port);
    memcpy(&sin.sin_addr.s_addr, n->addr, 4);
    memcpy(a, &sin, *len < sizeof(sin) ? *len : sizeof(sin));
    *len = sizeof(sin);
}

// LOCAL SOCKETS (AF_UNIX streams)

// Its name in a sockaddr_un: from sun_path to its NUL, or all of it
// for an abstract name (a NUL first, as Linux has); -1 for a bad one
static int local_name(const struct sockaddr *a, socklen_t len, const char **name) {
    size_t at = offsetof(struct sockaddr_un, sun_path);
    if (a == NULL || len <= at || a->sa_family != AF_UNIX) {
        return fail(EINVAL);
    }
    const char *path = ((const struct sockaddr_un *)a)->sun_path;
    size_t n = len - at;
    if (n > sizeof(((struct sockaddr_un *)0)->sun_path)) {
        n = sizeof(((struct sockaddr_un *)0)->sun_path);
    }
    if (path[0] != 0) {
        n = strnlen(path, n);
    }
    *name = path;
    return n == 0 ? fail(EINVAL) : (int)n;
}

// Into a, cut to *len; *len gets the whole size
static void put_local(int32_t h, bool peer, struct sockaddr *a, socklen_t *len) {
    if (a == NULL || len == NULL) {
        return;
    }
    struct sockaddr_un un;
    memset(&un, 0, sizeof(un));
    un.sun_family = AF_UNIX;
    size_t n = zdos->files->local_name(h, peer, un.sun_path, sizeof(un.sun_path));
    if (n > sizeof(un.sun_path)) n = sizeof(un.sun_path);
    socklen_t whole = (socklen_t)(offsetof(struct sockaddr_un, sun_path) + n + (n < sizeof(un.sun_path) && un.sun_path[0] != 0 ? 1 : 0));
    memcpy(a, &un, *len < whole ? *len : whole);
    *len = whole;
}

static int local_socket(int type) {
    if ((type & ~(SOCK_NONBLOCK | SOCK_CLOEXEC)) != SOCK_STREAM) {
        return fail(EPROTONOSUPPORT); /* streams only */
    }
    int32_t h = zdos->files->local_socket();
    if (h < 0) {
        return fail_last();
    }
    int fd = zdos_fd_for_local(h);
    if (fd >= 0 && (type & SOCK_NONBLOCK)) {
        fcntl(fd, F_SETFL, O_NONBLOCK);
    }
    return fd;
}

static int local_bind(int32_t h, const struct sockaddr *addr, socklen_t len) {
    const char *name;
    int n = local_name(addr, len, &name);
    if (n < 0) {
        return -1;
    }
    if (!zdos->files->local_bind(h, name, (size_t)n)) {
        return fail_last();
    }
    // A file there too, as Unix has, for chmod, stat and unlink:
    char path[sizeof(((struct sockaddr_un *)0)->sun_path) + 1];
    if (name[0] != 0) {
        memcpy(path, name, (size_t)n);
        path[n] = 0;
        int f = open(path, O_WRONLY | O_CREAT, 0666);
        if (f >= 0) close(f);
    }
    return 0;
}

static int local_connect(int32_t h, const struct sockaddr *addr, socklen_t len) {
    const char *name;
    int n = local_name(addr, len, &name);
    if (n < 0) {
        return -1;
    }
    if (zdos->files->local_connect(h, name, (size_t)n)) {
        return 0;
    }
    fail_last();
    if (errno == ECONNREFUSED) {
        errno = ENOENT; /* no listener: no socket file, as Linux has it */
    }
    return -1;
}

static int local_accept(int fd, int32_t h, struct sockaddr *addr, socklen_t *len, int flags) {
    int nonblock = fcntl(fd, F_GETFL) & O_NONBLOCK;
    int32_t c = zdos->files->local_accept(h, nonblock == 0);
    if (c < 0) {
        return fail_last();
    }
    int n = zdos_fd_for_local(c);
    if (n < 0) {
        return -1;
    }
    put_local(c, true, addr, len);
    if (flags & SOCK_NONBLOCK) {
        fcntl(n, F_SETFL, O_NONBLOCK);
    }
    return n;
}

/* Weak: a Win32 program linking WS2.ZDL's stubs gets Windows' (same names) */
#ifndef ZDOS_WS2_NAME
#define ZDOS_WS2_NAME __attribute__((weak))
#endif

ZDOS_WS2_NAME int socket(int domain, int type, int protocol) {
    (void)protocol;
    if (domain == AF_UNIX) {
        return local_socket(type);
    }
    if (domain != AF_INET) {
        return fail(EAFNOSUPPORT);
    }
    int kind = type & ~(SOCK_NONBLOCK | SOCK_CLOEXEC);
    if (kind != SOCK_STREAM && kind != SOCK_DGRAM) {
        return fail(EINVAL);
    }
    int32_t h = zdos->net->socket(kind == SOCK_STREAM ? ZDOS_SOCKET_STREAM : ZDOS_SOCKET_DATAGRAM);
    if (h < 0) {
        return fail_last();
    }
    int fd = zdos_fd_for_socket(h);
    if (fd >= 0 && (type & SOCK_NONBLOCK)) {
        fcntl(fd, F_SETFL, O_NONBLOCK);
    }
    return fd;
}

int socketpair(int domain, int type, int protocol, int fds[2]) {
    (void)protocol;
    if (domain != AF_UNIX) {
        return fail(EAFNOSUPPORT);
    }
    if ((type & ~(SOCK_NONBLOCK | SOCK_CLOEXEC)) != SOCK_STREAM) {
        return fail(EPROTONOSUPPORT);
    }
    int32_t h[2];
    if (!zdos->files->local_pair(h)) {
        return fail_last();
    }
    fds[0] = zdos_fd_for_local(h[0]);
    if (fds[0] < 0) {
        zdos->files->close(h[1]);
        return -1;
    }
    fds[1] = zdos_fd_for_local(h[1]);
    if (fds[1] < 0) {
        close(fds[0]);
        return -1;
    }
    if (type & SOCK_NONBLOCK) {
        fcntl(fds[0], F_SETFL, O_NONBLOCK);
        fcntl(fds[1], F_SETFL, O_NONBLOCK);
    }
    return 0;
}

ZDOS_WS2_NAME int bind(int fd, const struct sockaddr *addr, socklen_t len) {
    int32_t l = zdos_fd_local(fd);
    if (l >= 0) {
        return local_bind(l, addr, len);
    }
    int32_t h = zdos_fd_socket(fd);
    zdos_net_address a;
    if (h < 0 || to_net(addr, len, &a) < 0) {
        return -1;
    }
    return zdos->net->bind(h, &a) ? 0 : fail_last();
}

ZDOS_WS2_NAME int listen(int fd, int backlog) {
    int32_t l = zdos_fd_local(fd);
    if (l >= 0) {
        return zdos->files->local_listen(l, backlog < 1 ? 1 : (uint32_t)backlog) ? 0 : fail_last();
    }
    int32_t h = zdos_fd_socket(fd);
    if (h < 0) {
        return -1;
    }
    return zdos->net->listen(h, backlog < 1 ? 1 : (uint32_t)backlog) ? 0 : fail_last();
}

int accept4(int fd, struct sockaddr *addr, socklen_t *len, int flags) {
    int32_t l = zdos_fd_local(fd);
    if (l >= 0) {
        return local_accept(fd, l, addr, len, flags);
    }
    int32_t h = zdos_fd_socket(fd);
    if (h < 0) {
        return -1;
    }
    zdos_net_address peer;
    int32_t c = zdos->net->accept(h, &peer);
    if (c < 0) {
        return fail_last();
    }
    int n = zdos_fd_for_socket(c);
    if (n < 0) {
        return -1;
    }
    from_net(&peer, addr, len);
    if (flags & SOCK_NONBLOCK) {
        fcntl(n, F_SETFL, O_NONBLOCK);
    }
    return n;
}

ZDOS_WS2_NAME int accept(int fd, struct sockaddr *addr, socklen_t *len) {
    return accept4(fd, addr, len, 0);
}

ZDOS_WS2_NAME int connect(int fd, const struct sockaddr *addr, socklen_t len) {
    int32_t l = zdos_fd_local(fd);
    if (l >= 0) {
        return local_connect(l, addr, len);
    }
    int32_t h = zdos_fd_socket(fd);
    zdos_net_address a;
    if (h < 0 || to_net(addr, len, &a) < 0) {
        return -1;
    }
    return zdos->net->connect(h, &a) ? 0 : fail_last();
}

static uint32_t flags_of(int flags) {
    uint32_t f = 0;
    if (flags & MSG_PEEK) f |= ZDOS_SOCKET_PEEK;
    if (flags & MSG_DONTWAIT) f |= ZDOS_SOCKET_DONT_WAIT;
    if (flags & MSG_NOSIGNAL) f |= ZDOS_SOCKET_NO_SIGNAL;
    return f;
}

ZDOS_WS2_NAME ssize_t send(int fd, const void *buf, size_t len, int flags) {
    int32_t l = zdos_fd_local(fd);
    if (l >= 0) {
        int64_t n = zdos->files->local_send(l, buf, len, flags_of(flags));
        return n < 0 ? fail_last() : (ssize_t)n;
    }
    int32_t h = zdos_fd_socket(fd);
    if (h < 0) {
        return -1;
    }
    int64_t n = zdos->net->send(h, buf, len, flags_of(flags));
    return n < 0 ? fail_last() : (ssize_t)n;
}

ZDOS_WS2_NAME ssize_t recv(int fd, void *buf, size_t len, int flags) {
    int32_t l = zdos_fd_local(fd);
    if (l >= 0) {
        int64_t n = zdos->files->local_recv(l, buf, len, flags_of(flags));
        return n < 0 ? fail_last() : (ssize_t)n;
    }
    int32_t h = zdos_fd_socket(fd);
    if (h < 0) {
        return -1;
    }
    int64_t n = zdos->net->recv(h, buf, len, flags_of(flags));
    return n < 0 ? fail_last() : (ssize_t)n;
}

ZDOS_WS2_NAME ssize_t sendto(int fd, const void *buf, size_t len, int flags, const struct sockaddr *to, socklen_t tolen) {
    if (to == NULL || zdos_fd_local(fd) >= 0) { /* a stream: no address */
        return send(fd, buf, len, flags);
    }
    int32_t h = zdos_fd_socket(fd);
    zdos_net_address a;
    if (h < 0 || to_net(to, tolen, &a) < 0) {
        return -1;
    }
    int64_t n = zdos->net->send_to(h, buf, len, flags_of(flags), &a);
    return n < 0 ? fail_last() : (ssize_t)n;
}

ZDOS_WS2_NAME ssize_t recvfrom(int fd, void *buf, size_t len, int flags, struct sockaddr *from, socklen_t *fromlen) {
    int32_t l = zdos_fd_local(fd);
    if (l >= 0) {
        ssize_t n = recv(fd, buf, len, flags);
        if (n >= 0) put_local(l, true, from, fromlen);
        return n;
    }
    int32_t h = zdos_fd_socket(fd);
    if (h < 0) {
        return -1;
    }
    zdos_net_address a;
    int64_t n = zdos->net->recv_from(h, buf, len, flags_of(flags), &a);
    if (n < 0) {
        return fail_last();
    }
    from_net(&a, from, fromlen);
    return (ssize_t)n;
}

// Where a datagram goes out (an IP_PKTINFO of sendmsg): false without one
static bool via_of(const struct msghdr *m, zdos_net_via *via) {
    if (m->msg_control == NULL) {
        return false;
    }
    for (struct cmsghdr *c = CMSG_FIRSTHDR(m); c != NULL; c = CMSG_NXTHDR(m, c)) {
        if (c->cmsg_level != IPPROTO_IP || c->cmsg_type != IP_PKTINFO || c->cmsg_len < CMSG_LEN(sizeof(struct in_pktinfo))) continue;
        struct in_pktinfo p;
        memcpy(&p, CMSG_DATA(c), sizeof(p));
        memset(via, 0, sizeof(*via));
        // 1 is the loopback (if_nametoindex):
        via->card = p.ipi_ifindex >= 2 ? (uint8_t)(p.ipi_ifindex - 2) : ZDOS_NET_VIA_NONE;
        memcpy(via->local, &p.ipi_spec_dst, 4);
        return true;
    }
    return false;
}

// Where a datagram came in, as recvmsg's control data
static void put_via(struct msghdr *m, size_t room, const zdos_net_via *via) {
    if (m->msg_control == NULL || room < CMSG_LEN(sizeof(struct in_pktinfo))) {
        m->msg_flags |= MSG_CTRUNC;
        return;
    }
    struct in_pktinfo p = {0};
    memcpy(&p.ipi_addr, via->local, 4);
    memcpy(&p.ipi_spec_dst, via->local, 4);
    p.ipi_ifindex = via->card == ZDOS_NET_VIA_NONE ? 1 : via->card + 2;
    // Sent to a broadcast address, ours is the interface's:
    zdos_net_info info;
    for (uint32_t i = 0; via->card != ZDOS_NET_VIA_NONE && zdos->net->interface(i, &info); i++) {
        if (info.number != via->card) continue;
        memcpy(&p.ipi_spec_dst, info.address, 4);
        break;
    }
    struct cmsghdr *c = m->msg_control;
    c->cmsg_len = CMSG_LEN(sizeof(p));
    c->cmsg_level = IPPROTO_IP;
    c->cmsg_type = IP_PKTINFO;
    memcpy(CMSG_DATA(c), &p, sizeof(p));
    m->msg_controllen = (socklen_t)(room < CMSG_SPACE(sizeof(p)) ? room : CMSG_SPACE(sizeof(p)));
}

static ssize_t send_via(int fd, const void *buf, size_t len, int flags, const struct msghdr *m, const zdos_net_via *via) {
    int32_t h = zdos_fd_socket(fd);
    zdos_net_address to;
    if (h < 0) {
        return -1;
    }
    if (m->msg_name == NULL) {
        if (!zdos->net->address(h, true, &to)) return fail_last();
    } else if (to_net(m->msg_name, m->msg_namelen, &to) < 0) {
        return -1;
    }
    int64_t n = zdos->net->send_via(h, buf, len, flags_of(flags), &to, via);
    return n < 0 ? fail_last() : (ssize_t)n;
}

// The pieces of an iovec in one buffer (sendmsg), or spread from one (recvmsg)
ssize_t sendmsg(int fd, const struct msghdr *m, int flags) {
    size_t total = 0;
    for (int i = 0; i < m->msg_iovlen; i++) total += m->msg_iov[i].iov_len;
    char *buf = malloc(total > 0 ? total : 1);
    if (buf == NULL) {
        return fail(ENOMEM);
    }
    size_t at = 0;
    for (int i = 0; i < m->msg_iovlen; i++) {
        memcpy(buf + at, m->msg_iov[i].iov_base, m->msg_iov[i].iov_len);
        at += m->msg_iov[i].iov_len;
    }
    zdos_net_via via;
    if (zdos_fd_local(fd) >= 0 && m->msg_control != NULL && m->msg_controllen > 0) {
        free(buf);
        return fail(EOPNOTSUPP); /* no descriptors passed: zdos_fd_share */
    }
    ssize_t n = via_of(m, &via) ? send_via(fd, buf, total, flags, m, &via)
                                : sendto(fd, buf, total, flags, m->msg_name, m->msg_namelen);
    free(buf);
    return n;
}

ssize_t recvmsg(int fd, struct msghdr *m, int flags) {
    int32_t l = zdos_fd_local(fd);
    int32_t h = l >= 0 ? l : zdos_fd_socket(fd);
    if (h < 0) {
        return -1;
    }
    size_t total = 0;
    for (int i = 0; i < m->msg_iovlen; i++) total += m->msg_iov[i].iov_len;
    char *buf = malloc(total > 0 ? total : 1);
    if (buf == NULL) {
        return fail(ENOMEM);
    }
    zdos_net_address from;
    zdos_net_via via;
    bool info = l < 0 && *zdos_fd_pktinfo(fd);
    int64_t n = l >= 0 ? zdos->files->local_recv(l, buf, total, flags_of(flags))
                : info ? zdos->net->recv_via(h, buf, total, flags_of(flags), &from, &via)
                       : zdos->net->recv_from(h, buf, total, flags_of(flags), &from);
    if (n < 0) {
        fail_last();
        free(buf);
        return -1;
    }
    size_t at = 0;
    for (int i = 0; i < m->msg_iovlen && at < (size_t)n; i++) {
        size_t part = m->msg_iov[i].iov_len < (size_t)n - at ? m->msg_iov[i].iov_len : (size_t)n - at;
        memcpy(m->msg_iov[i].iov_base, buf + at, part);
        at += part;
    }
    free(buf);
    if (m->msg_name != NULL && l >= 0) {
        put_local(l, true, m->msg_name, &m->msg_namelen);
    } else if (m->msg_name != NULL) {
        from_net(&from, m->msg_name, &m->msg_namelen);
    }
    size_t room = m->msg_controllen;
    m->msg_controllen = 0;
    m->msg_flags = 0;
    if (info) {
        put_via(m, room, &via);
    }
    return (ssize_t)n;
}

ZDOS_WS2_NAME int shutdown(int fd, int how) {
    int32_t l = zdos_fd_local(fd);
    int32_t h = l >= 0 ? l : zdos_fd_socket(fd);
    if (h < 0) {
        return -1;
    }
    if (how < SHUT_RD || how > SHUT_RDWR) {
        return fail(EINVAL);
    }
    if (l >= 0) {
        return zdos->files->local_shutdown(l, (uint32_t)how) ? 0 : fail_last();
    }
    return zdos->net->shutdown(h, (uint32_t)how) ? 0 : fail_last();
}

static int address(int fd, bool peer, struct sockaddr *addr, socklen_t *len) {
    int32_t l = zdos_fd_local(fd);
    if (l >= 0) {
        put_local(l, peer, addr, len);
        return 0;
    }
    int32_t h = zdos_fd_socket(fd);
    if (h < 0) {
        return -1;
    }
    zdos_net_address a;
    if (!zdos->net->address(h, peer, &a)) {
        return fail_last();
    }
    from_net(&a, addr, len);
    return 0;
}

ZDOS_WS2_NAME int getsockname(int fd, struct sockaddr *addr, socklen_t *len) {
    return address(fd, false, addr, len);
}

ZDOS_WS2_NAME int getpeername(int fd, struct sockaddr *addr, socklen_t *len) {
    return address(fd, true, addr, len);
}

// The ZDOS option for level / name, 0 if there is none; ms: a struct timeval
static uint32_t option_of(int level, int name, bool *ms) {
    *ms = false;
    if (level == SOL_SOCKET) {
        switch (name) {
            case SO_REUSEADDR: return ZDOS_SO_REUSE_ADDRESS;
            case SO_KEEPALIVE: return ZDOS_SO_KEEPALIVE;
            case SO_BROADCAST: return ZDOS_SO_BROADCAST;
            case SO_ERROR: return ZDOS_SO_PENDING_ERROR;
            case SO_TYPE: return ZDOS_SO_TYPE;
            case SO_RCVTIMEO: *ms = true; return ZDOS_SO_RECV_TIMEOUT;
            case SO_SNDTIMEO: *ms = true; return ZDOS_SO_SEND_TIMEOUT;
        }
    } else if (level == IPPROTO_TCP && name == TCP_NODELAY) {
        return ZDOS_SO_NO_DELAY;
    } else if (level == IPPROTO_IP && name == IP_TTL) {
        return ZDOS_SO_TTL;
    }
    return 0;
}

ZDOS_WS2_NAME int setsockopt(int fd, int level, int name, const void *value, socklen_t len) {
    if (zdos_fd_local(fd) >= 0) {
        return level == SOL_SOCKET ? 0 : fail(ENOPROTOOPT); /* none apply: accepted */
    }
    int32_t h = zdos_fd_socket(fd);
    if (h < 0) {
        return -1;
    }
    if (level == SOL_SOCKET && (name == SO_RCVBUF || name == SO_SNDBUF)) {
        return 0; /* fixed sizes: accepted and ignored, as many systems round them anyway */
    }
    if (level == IPPROTO_IP && name == IP_PKTINFO) {
        uint32_t kind;
        if (len < sizeof(int)) return fail(EINVAL);
        if (!zdos->net->get_option(h, ZDOS_SO_TYPE, &kind)) return fail_last();
        // Only datagrams have it:
        *zdos_fd_pktinfo(fd) = kind == ZDOS_SOCKET_DATAGRAM && *(const int *)value != 0;
        return 0;
    }
    bool ms;
    uint32_t opt = option_of(level, name, &ms);
    if (opt == 0 || opt == ZDOS_SO_PENDING_ERROR || opt == ZDOS_SO_TYPE) {
        return fail(ENOPROTOOPT);
    }
    uint32_t v;
    if (ms) {
        if (len < sizeof(struct timeval)) {
            return fail(EINVAL);
        }
        const struct timeval *tv = value;
        v = (uint32_t)(tv->tv_sec * 1000 + tv->tv_usec / 1000);
    } else {
        if (len < sizeof(int)) {
            return fail(EINVAL);
        }
        v = (uint32_t)*(const int *)value;
    }
    return zdos->net->set_option(h, opt, v) ? 0 : fail_last();
}

ZDOS_WS2_NAME int getsockopt(int fd, int level, int name, void *value, socklen_t *len) {
    if (zdos_fd_local(fd) >= 0) {
        if (level != SOL_SOCKET || *len < sizeof(int)) return fail(level != SOL_SOCKET ? ENOPROTOOPT : EINVAL);
        switch (name) {
            case SO_ERROR: *(int *)value = 0; break; /* connect never waits */
            case SO_TYPE: *(int *)value = SOCK_STREAM; break;
            case SO_RCVBUF:
            case SO_SNDBUF: *(int *)value = 65536; break; /* the kernel's channel */
            default: return fail(ENOPROTOOPT);
        }
        *len = sizeof(int);
        return 0;
    }
    int32_t h = zdos_fd_socket(fd);
    if (h < 0) {
        return -1;
    }
    if (level == SOL_SOCKET && (name == SO_RCVBUF || name == SO_SNDBUF)) {
        if (*len < sizeof(int)) return fail(EINVAL);
        *(int *)value = 46720; /* the TCP window and send buffer */
        *len = sizeof(int);
        return 0;
    }
    if (level == IPPROTO_IP && name == IP_PKTINFO) {
        if (*len < sizeof(int)) return fail(EINVAL);
        *(int *)value = *zdos_fd_pktinfo(fd);
        *len = sizeof(int);
        return 0;
    }
    bool ms;
    uint32_t opt = option_of(level, name, &ms);
    if (opt == 0) {
        return fail(ENOPROTOOPT);
    }
    uint32_t v;
    if (!zdos->net->get_option(h, opt, &v)) {
        return fail_last();
    }
    if (ms) {
        if (*len < sizeof(struct timeval)) return fail(EINVAL);
        struct timeval *tv = value;
        tv->tv_sec = v / 1000;
        tv->tv_usec = (v % 1000) * 1000;
        *len = sizeof(struct timeval);
        return 0;
    }
    if (*len < sizeof(int)) return fail(EINVAL);
    int iv = (int)v;
    if (opt == ZDOS_SO_PENDING_ERROR) iv = v != 0 ? zdos_errno_from_code(v) : 0;
    if (opt == ZDOS_SO_TYPE) iv = v == ZDOS_SOCKET_STREAM ? SOCK_STREAM : SOCK_DGRAM;
    *(int *)value = iv;
    *len = sizeof(int);
    return 0;
}

/* INTERFACES: ifaddrs.h, net/if.h */
/* "lo" (127.0.0.1), then each card's interface as "netN" by its SYSTEM.CFG
   number (NETn=), with the address the group "net" reports */

typedef struct {
    struct ifaddrs ifa;
    struct sockaddr_in addr, mask, bcast;
    char name[IF_NAMESIZE];
} ifa_block;

static void ifa_name(char *out, unsigned number) {
    char digits[12];
    int n = 0;
    do {
        digits[n++] = (char)('0' + number % 10);
        number /= 10;
    } while (number != 0);
    memcpy(out, "net", 3);
    for (int i = 0; i < n; i++) out[3 + i] = digits[n - 1 - i];
    out[3 + n] = 0;
}

static void ifa_ipv4(struct sockaddr_in *sa, const uint8_t a[4]) {
    memset(sa, 0, sizeof(*sa));
    sa->sin_family = AF_INET;
    memcpy(&sa->sin_addr, a, 4);
}

static ifa_block *ifa_add(struct ifaddrs ***tail) {
    ifa_block *b = calloc(1, sizeof(*b));
    if (b == NULL) {
        return NULL;
    }
    b->ifa.ifa_name = b->name;
    b->ifa.ifa_addr = (struct sockaddr *)&b->addr;
    b->ifa.ifa_netmask = (struct sockaddr *)&b->mask;
    **tail = &b->ifa;
    *tail = &b->ifa.ifa_next;
    return b;
}

void freeifaddrs(struct ifaddrs *list) {
    while (list != NULL) {
        struct ifaddrs *next = list->ifa_next;
        free(list); /* ifa is its block's first member */
        list = next;
    }
}

int getifaddrs(struct ifaddrs **list) {
    struct ifaddrs *head = NULL, **tail = &head;
    ifa_block *b = ifa_add(&tail);
    if (b == NULL) {
        errno = ENOMEM;
        return -1;
    }
    static const uint8_t lo[4] = {127, 0, 0, 1}, lo_mask[4] = {255, 0, 0, 0};
    memcpy(b->name, "lo", 3);
    b->ifa.ifa_flags = IFF_UP | IFF_LOOPBACK | IFF_RUNNING;
    ifa_ipv4(&b->addr, lo);
    ifa_ipv4(&b->mask, lo_mask);
    zdos_net_info info;
    for (uint32_t i = 0; zdos != NULL && zdos->net->interface != NULL && zdos->net->interface(i, &info); i++) {
        if (!(info.flags & ZDOS_NET_STARTED)) {
            continue;
        }
        b = ifa_add(&tail);
        if (b == NULL) {
            freeifaddrs(head);
            errno = ENOMEM;
            return -1;
        }
        ifa_name(b->name, info.number);
        b->ifa.ifa_flags = IFF_UP | IFF_BROADCAST | IFF_MULTICAST | ((info.flags & ZDOS_NET_LINK) ? IFF_RUNNING : 0);
        ifa_ipv4(&b->addr, info.address);
        ifa_ipv4(&b->mask, info.netmask);
        uint8_t bc[4];
        for (int k = 0; k < 4; k++) bc[k] = (uint8_t)(info.address[k] | ~info.netmask[k]);
        ifa_ipv4(&b->bcast, bc);
        b->ifa.ifa_broadaddr = (struct sockaddr *)&b->bcast;
    }
    *list = head;
    return 0;
}

unsigned if_nametoindex(const char *name) {
    if (strcmp(name, "lo") == 0) {
        return 1;
    }
    zdos_net_info info;
    char own[IF_NAMESIZE];
    for (uint32_t i = 0; zdos != NULL && zdos->net->interface != NULL && zdos->net->interface(i, &info); i++) {
        ifa_name(own, info.number);
        if ((info.flags & ZDOS_NET_STARTED) && strcmp(own, name) == 0) {
            return (unsigned)info.number + 2;
        }
    }
    errno = ENXIO;
    return 0;
}

char *if_indextoname(unsigned index, char *name) {
    if (index == 1) {
        memcpy(name, "lo", 3);
        return name;
    }
    zdos_net_info info;
    for (uint32_t i = 0; index >= 2 && zdos != NULL && zdos->net->interface != NULL && zdos->net->interface(i, &info); i++) {
        if ((info.flags & ZDOS_NET_STARTED) && (unsigned)info.number + 2 == index) {
            ifa_name(name, info.number);
            return name;
        }
    }
    errno = ENXIO;
    return NULL;
}

/* One block: the list, then the names */
ZDOS_WEAK struct if_nameindex *if_nameindex(void) {
    zdos_net_info info;
    unsigned n = 1;
    for (uint32_t i = 0; zdos != NULL && zdos->net->interface != NULL && zdos->net->interface(i, &info); i++) {
        n += (info.flags & ZDOS_NET_STARTED) != 0;
    }
    struct if_nameindex *list = malloc((n + 1) * (sizeof(*list) + IF_NAMESIZE));
    if (list == NULL) {
        errno = ENOBUFS;
        return NULL;
    }
    char *names = (char *)(list + n + 1);
    unsigned k = 0;
    list[k].if_index = 1;
    list[k].if_name = names;
    memcpy(names, "lo", 3);
    k++;
    for (uint32_t i = 0; k < n && zdos->net->interface(i, &info); i++) {
        if (info.flags & ZDOS_NET_STARTED) {
            list[k].if_index = (unsigned)info.number + 2;
            list[k].if_name = names + k * IF_NAMESIZE;
            ifa_name(list[k].if_name, info.number);
            k++;
        }
    }
    list[k].if_index = 0;
    list[k].if_name = NULL;
    return list;
}

ZDOS_WEAK void if_freenameindex(struct if_nameindex *list) {
    free(list);
}
