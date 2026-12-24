#pragma once
#pragma GCC system_header
#ifndef _ZDOS_NETDB_H_
#define _ZDOS_NETDB_H_

#include <netinet/in.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Names: numeric addresses, "localhost", then ZDOS's HOSTS.CFG and DNS (IPv4);
   getservbyname knows the common services (zdos_unix.c) */
struct addrinfo {
    int ai_flags;
    int ai_family;
    int ai_socktype;
    int ai_protocol;
    socklen_t ai_addrlen;
    struct sockaddr *ai_addr;
    char *ai_canonname;
    struct addrinfo *ai_next;
};

struct hostent {
    char *h_name;
    char **h_aliases;
    int h_addrtype;
    int h_length;
    char **h_addr_list;
};
#define h_addr h_addr_list[0]

struct servent {
    char *s_name;
    char **s_aliases;
    int s_port;
    char *s_proto;
};

struct protoent {
    char *p_name;
    char **p_aliases;
    int p_proto;
};

#define AI_PASSIVE 1
#define AI_CANONNAME 2
#define AI_NUMERICHOST 4
#define AI_NUMERICSERV 0x400
/* Taken, nothing changes: IPv4 alone */
#define AI_V4MAPPED 8
#define AI_ALL 0x10
#define AI_ADDRCONFIG 0x20
#define NI_NUMERICHOST 1
#define NI_NUMERICSERV 2
#define NI_NOFQDN 4
#define NI_NAMEREQD 8
#define NI_DGRAM 16
#define NI_MAXHOST 1025
#define NI_MAXSERV 32
#define EAI_AGAIN (-3)
#define EAI_FAIL (-4)
#define EAI_FAMILY (-6)
#define EAI_MEMORY (-10)
#define EAI_NONAME (-2)
#define EAI_SERVICE (-8)
#define EAI_SOCKTYPE (-7)
#define EAI_SYSTEM (-11)

int getaddrinfo(const char *node, const char *service, const struct addrinfo *hints, struct addrinfo **res);
void freeaddrinfo(struct addrinfo *res);
const char *gai_strerror(int code);
int getnameinfo(const struct sockaddr *addr, socklen_t len, char *host, socklen_t hostlen, char *serv, socklen_t servlen, int flags);
struct hostent *gethostbyname(const char *name);
/* AF_INET only (AF_INET6: NULL, NO_ADDRESS) */
struct hostent *gethostbyname2(const char *name, int family);
/* An address's name: HOSTS.CFG's, "localhost" or the machine's own, else
   NULL with HOST_NOT_FOUND (no reverse DNS) */
struct hostent *gethostbyaddr(const void *addr, socklen_t len, int family);
/* Into buf: 0, ERANGE when buf is too small, or ENOENT when not found
   (*err says why) */
int gethostbyname_r(const char *name, struct hostent *h, char *buf, size_t size, struct hostent **result,
                    int *err);
int gethostbyaddr_r(const void *addr, socklen_t len, int family, struct hostent *h, char *buf, size_t size,
                    struct hostent **result, int *err);
/* Why gethostbyname failed: */
extern int h_errno;
#define NETDB_INTERNAL (-1)
#define NETDB_SUCCESS 0
#define HOST_NOT_FOUND 1
#define TRY_AGAIN 2
#define NO_RECOVERY 3
#define NO_DATA 4
#define NO_ADDRESS NO_DATA
const char *hstrerror(int err);
void herror(const char *s);
struct servent *getservbyname(const char *name, const char *proto);
/* port in network order */
struct servent *getservbyport(int port, const char *proto);
/* ip icmp tcp udp ipv6 icmpv6 raw */
struct protoent *getprotobyname(const char *name);
struct protoent *getprotobynumber(int proto);

#ifdef __cplusplus
}
#endif
#endif
