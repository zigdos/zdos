/* ZDLLIB.ZDL, the library of the ZDL suite: data, thread_local, and
   descriptors used across it and the program */
#include <fcntl.h>
#include <sys/socket.h>
#include <unistd.h>

int zl_counter = 40;
const char zl_names[] = "zdllib";
static _Thread_local int tls_value = 7;

int zl_bump(void) {
    return ++zl_counter;
}

void zl_tls_set(int v) {
    tls_value = v;
}

int zl_tls_get(void) {
    return tls_value;
}

/* A descriptor of the program's */
long zl_read_fd(int fd, char *buf, long len) {
    return (long)read(fd, buf, (size_t)len);
}

/* Descriptors for the program */
int zl_open(const char *path) {
    return open(path, O_RDONLY);
}

int zl_pair(int *fds) {
    return socketpair(AF_UNIX, SOCK_STREAM, 0, fds);
}

int zl_getpid(void) {
    return (int)getpid();
}

#define ZDOS_EXPORTS "zdllib.def"
#include "zdos_exports.h"
