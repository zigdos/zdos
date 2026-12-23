/* UNIXSOCK: AF_UNIX stream sockets as programs use them: pairs,
   named listeners, threads, non-blocking calls, poll and epoll,
   shutdown, and a connection from another program */
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stdlib.h>
#include <sys/epoll.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <unistd.h>
#include "st.h"

extern char **environ;

static socklen_t addr_of(struct sockaddr_un *a, const char *name) {
    memset(a, 0, sizeof *a);
    a->sun_family = AF_UNIX;
    strcpy(a->sun_path, name);
    return (socklen_t)sizeof *a;
}

static int listener(const char *name) {
    struct sockaddr_un a;
    int s = socket(AF_UNIX, SOCK_STREAM, 0);
    if (s < 0) return -1;
    if (bind(s, (struct sockaddr *)&a, addr_of(&a, name)) < 0 || listen(s, 8) < 0) {
        close(s);
        return -1;
    }
    return s;
}

static int dial(const char *name) {
    struct sockaddr_un a;
    int s = socket(AF_UNIX, SOCK_STREAM, 0);
    if (s < 0) return -1;
    if (connect(s, (struct sockaddr *)&a, addr_of(&a, name)) < 0) {
        int e = errno;
        close(s);
        errno = e;
        return -1;
    }
    return s;
}

/* PAIR: both ways, then one end closed: the end of data, a broken pipe */
static const char *pair(void) {
    int sv[2];
    char buf[16];
    CHECK(socketpair(AF_UNIX, SOCK_STREAM, 0, sv) == 0, "socketpair");
    CHECK(write(sv[0], "ping", 4) == 4, "write 0");
    CHECK(read(sv[1], buf, sizeof buf) == 4 && memcmp(buf, "ping", 4) == 0, "read 1");
    CHECK(send(sv[1], "pong", 4, 0) == 4, "send 1");
    CHECK(recv(sv[0], buf, sizeof buf, 0) == 4 && memcmp(buf, "pong", 4) == 0, "recv 0");
    close(sv[1]);
    CHECK(read(sv[0], buf, sizeof buf) == 0, "read after close: end");
    errno = 0;
    CHECK(send(sv[0], "x", 1, MSG_NOSIGNAL) < 0 && errno == EPIPE, "send after close: EPIPE");
    close(sv[0]);
    return NULL;
}

/* NAMES: bind, listen, connect, accept, the names, the errors */
static const char *names(void) {
    int l = listener("/tmp/st-names");
    CHECK(l >= 0, "listener");
    CHECK(listener("/tmp/st-names") < 0 && errno == EADDRINUSE, "the same name again: EADDRINUSE");
    CHECK(dial("/tmp/st-none") < 0 && errno == ENOENT, "no listener: ENOENT");
    int c = dial("/tmp/st-names");
    CHECK(c >= 0, "connect");
    struct sockaddr_un a;
    socklen_t n = sizeof a;
    int s = accept(l, (struct sockaddr *)&a, &n);
    CHECK(s >= 0 && a.sun_family == AF_UNIX, "accept");
    n = sizeof a;
    CHECK(getpeername(c, (struct sockaddr *)&a, &n) == 0 && strcmp(a.sun_path, "/tmp/st-names") == 0,
          "getpeername: %s", a.sun_path);
    n = sizeof a;
    CHECK(getsockname(s, (struct sockaddr *)&a, &n) == 0 && strcmp(a.sun_path, "/tmp/st-names") == 0,
          "getsockname: %s", a.sun_path);
    char buf[8];
    CHECK(write(c, "abc", 3) == 3 && read(s, buf, sizeof buf) == 3, "data");
    int e = 0;
    n = sizeof e;
    CHECK(getsockopt(c, SOL_SOCKET, SO_ERROR, &e, &n) == 0 && e == 0, "SO_ERROR");
    close(c);
    close(s);
    close(l);
    l = listener("/tmp/st-names");
    CHECK(l >= 0, "the name free again after close");
    close(l);
    return NULL;
}

/* THREADS: an echo server thread, 1 MB through it, blocking calls */
#define BIG (1 << 20)
static void *echo(void *arg) {
    int s = accept(*(int *)arg, NULL, NULL);
    char *buf = malloc(65536);
    ssize_t n;
    while ((n = read(s, buf, 65536)) > 0) {
        for (ssize_t done = 0; done < n;) {
            ssize_t w = write(s, buf + done, (size_t)(n - done));
            if (w <= 0) goto out;
            done += w;
        }
    }
out:
    free(buf);
    close(s);
    return NULL;
}

static void *feed(void *arg) {
    int c = *(int *)arg;
    unsigned char *data = malloc(BIG);
    for (int i = 0; i < BIG; i++) data[i] = (unsigned char)(i * 7);
    for (int done = 0; done < BIG;) {
        ssize_t w = write(c, data + done, (size_t)(BIG - done));
        if (w <= 0) break;
        done += (int)w;
    }
    shutdown(c, SHUT_WR);
    free(data);
    return NULL;
}

static const char *threads(void) {
    int l = listener("/tmp/st-echo");
    CHECK(l >= 0, "listener");
    pthread_t server, writer;
    pthread_create(&server, NULL, echo, &l);
    int c = dial("/tmp/st-echo");
    CHECK(c >= 0, "connect");
    pthread_create(&writer, NULL, feed, &c);
    unsigned char *buf = malloc(65536);
    long got = 0, bad = -1;
    ssize_t n;
    while ((n = read(c, buf, 65536)) > 0) {
        for (ssize_t i = 0; i < n && bad < 0; i++)
            if (buf[i] != (unsigned char)((got + i) * 7)) bad = got + i;
        got += n;
    }
    free(buf);
    pthread_join(writer, NULL);
    pthread_join(server, NULL);
    close(c);
    close(l);
    CHECK(got == BIG && bad < 0, "echoed %ld of %d bytes, first wrong at %ld", got, BIG, bad);
    return NULL;
}

/* NONBLOCKING: accept and read EAGAIN, writes until full, poll, peek */
static const char *nonblocking(void) {
    int l = listener("/tmp/st-nb");
    CHECK(l >= 0, "listener");
    CHECK(fcntl(l, F_SETFL, O_NONBLOCK) == 0, "fcntl");
    CHECK(accept(l, NULL, NULL) < 0 && errno == EAGAIN, "accept with none: EAGAIN");
    int c = dial("/tmp/st-nb");
    struct pollfd p = {l, POLLIN, 0};
    CHECK(poll(&p, 1, 1000) == 1 && (p.revents & POLLIN), "poll: a connection waits");
    int s = accept4(l, NULL, NULL, SOCK_NONBLOCK);
    CHECK(s >= 0, "accept4");
    char buf[4096];
    CHECK(read(s, buf, sizeof buf) < 0 && errno == EAGAIN, "read with none: EAGAIN");
    CHECK(recv(c, buf, sizeof buf, MSG_DONTWAIT) < 0 && errno == EAGAIN, "MSG_DONTWAIT: EAGAIN");
    long sent = 0;
    memset(buf, 'x', sizeof buf);
    for (;;) {
        ssize_t w = write(s, buf, sizeof buf);
        if (w < 0) break;
        sent += w;
    }
    CHECK(errno == EAGAIN && sent >= 4096, "writes until full: %ld, then EAGAIN", sent);
    p = (struct pollfd){s, POLLOUT, 0};
    CHECK(poll(&p, 1, 0) == 0, "poll: full, no POLLOUT");
    CHECK(recv(c, buf, 8, MSG_PEEK) == 8 && recv(c, buf, 8, MSG_PEEK) == 8, "MSG_PEEK twice");
    long got = 0;
    ssize_t n;
    while (got < sent && (n = read(c, buf, sizeof buf)) > 0) got += n;
    CHECK(got == sent, "read %ld of %ld", got, sent);
    CHECK(poll(&p, 1, 0) == 1 && (p.revents & POLLOUT), "poll: room again");
    close(s);
    close(c);
    close(l);
    return NULL;
}

/* EPOLL: a listener, a connection's data, its end */
static const char *events(void) {
    int l = listener("/tmp/st-ep");
    CHECK(l >= 0, "listener");
    int ep = epoll_create1(0);
    struct epoll_event ev = {.events = EPOLLIN, .data.fd = l}, got[4];
    CHECK(epoll_ctl(ep, EPOLL_CTL_ADD, l, &ev) == 0, "epoll_ctl listener");
    CHECK(epoll_wait(ep, got, 4, 0) == 0, "nothing yet");
    int c = dial("/tmp/st-ep");
    CHECK(epoll_wait(ep, got, 4, 1000) == 1 && got[0].data.fd == l, "listener ready");
    int s = accept(l, NULL, NULL);
    ev.data.fd = s;
    ev.events = EPOLLIN | EPOLLRDHUP;
    CHECK(epoll_ctl(ep, EPOLL_CTL_ADD, s, &ev) == 0, "epoll_ctl connection");
    write(c, "hi", 2);
    int n = epoll_wait(ep, got, 4, 1000);
    CHECK(n == 1 && got[0].data.fd == s && (got[0].events & EPOLLIN), "data ready: %d", n);
    char buf[8];
    read(s, buf, sizeof buf);
    close(c);
    n = epoll_wait(ep, got, 4, 1000);
    CHECK(n == 1 && (got[0].events & (EPOLLHUP | EPOLLIN)), "end seen: %d %x", n, n > 0 ? got[0].events : 0);
    CHECK(read(s, buf, sizeof buf) == 0, "read: end");
    close(s);
    close(ep);
    close(l);
    return NULL;
}

/* SHUTDOWN: one way closed, the other still open */
static const char *half(void) {
    int sv[2];
    char buf[8];
    CHECK(socketpair(AF_UNIX, SOCK_STREAM, 0, sv) == 0, "socketpair");
    CHECK(shutdown(sv[0], SHUT_WR) == 0, "shutdown");
    CHECK(read(sv[1], buf, sizeof buf) == 0, "the other end reads the end");
    CHECK(write(sv[1], "back", 4) == 4 && read(sv[0], buf, sizeof buf) == 4, "still open the other way");
    close(sv[0]);
    close(sv[1]);
    return NULL;
}

/* PROGRAMS: another program connects and sends back what it gets */
static const char *argv0;
static const char *programs(void) {
    int l = listener("/tmp/st-prog");
    CHECK(l >= 0, "listener");
    char *args[] = {(char *)argv0, "--child", NULL};
    pid_t pid;
    CHECK(posix_spawn(&pid, argv0, NULL, NULL, args, environ) == 0, "posix_spawn %s", argv0);
    int s = accept(l, NULL, NULL);
    CHECK(s >= 0, "accept");
    CHECK(write(s, "from parent", 11) == 11, "write");
    char buf[32] = {0};
    ssize_t n = read(s, buf, sizeof buf - 1);
    int status = -1;
    waitpid(pid, &status, 0);
    close(s);
    close(l);
    CHECK(n == 11 && strcmp(buf, "from parent") == 0, "echo: %zd \"%s\"", n, buf);
    CHECK(WIFEXITED(status) && WEXITSTATUS(status) == 0, "child status %d", status);
    return NULL;
}

static int child(void) {
    int c = dial("/tmp/st-prog");
    if (c < 0) return 1;
    char buf[32];
    ssize_t n = read(c, buf, sizeof buf);
    if (n <= 0 || write(c, buf, (size_t)n) != n) return 2;
    close(c);
    return 0;
}

static const struct st_case cases[] = {CASE(pair),   CASE(names), CASE(threads), CASE(nonblocking),
                                       CASE(events), CASE(half),  CASE(programs)};

int main(int argc, char **argv) {
    if (argc > 1 && strcmp(argv[1], "--child") == 0) return child();
    signal(SIGPIPE, SIG_IGN);
    argv0 = argv[0];
    return st_main(argv[0], "UNIXSOCK", cases, COUNT(cases));
}
