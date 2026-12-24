/* ZDL: libraries (.ZDL) as C programs use them: data through import
   stubs, thread_local in a library, dlopen by path, descriptors that
   the program and the library share, data cells */
#include <dlfcn.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <sched.h>
#include <sys/socket.h>
#include <unistd.h>
#include "st.h"

/* ZDLLIB.ZDL's (zdllib.def), through its stubs */
extern int *__imp_zl_counter;
extern const char *__imp_zl_names;
int zl_bump(void);
void zl_tls_set(int v);
int zl_tls_get(void);
long zl_read_fd(int fd, char *buf, long len);
int zl_open(const char *path);
int zl_pair(int *fds);
int zl_getpid(void);
/* ZDLCELL.ZDL's (zdlcell.def) */
int *zc_counter(void);
const char *zc_names(void);

static void path_on(const char *rest, char *buf) {
    snprintf(buf, 64, "%c:%s", st_drive, rest);
}

static const char *data(void) {
    CHECK(*__imp_zl_counter == 40, "zl_counter %d, not 40", *__imp_zl_counter);
    CHECK(zl_bump() == 41, "zl_bump");
    CHECK(*__imp_zl_counter == 41, "zl_counter %d after zl_bump", *__imp_zl_counter);
    CHECK(strcmp(__imp_zl_names, "zdllib") == 0, "zl_names \"%s\"", __imp_zl_names);
    return NULL;
}

static void *tls_thread(void *arg) {
    int v = (int)(long)arg;
    if (zl_tls_get() != 7) return (void *)1;
    zl_tls_set(v);
    for (int i = 0; i < 1000; i++) {
        if (zl_tls_get() != v) return (void *)2;
        sched_yield();
    }
    return NULL;
}

static const char *thread_local_data(void) {
    pthread_t t[4];
    zl_tls_set(99);
    for (long i = 0; i < 4; i++) CHECK(pthread_create(&t[i], NULL, tls_thread, (void *)(i + 1)) == 0, "pthread_create");
    for (int i = 0; i < 4; i++) {
        void *r;
        pthread_join(t[i], &r);
        CHECK(r == NULL, "thread %d saw %s", i, r == (void *)1 ? "another's value first" : "its value change");
    }
    CHECK(zl_tls_get() == 99, "the first thread's value %d, not 99", zl_tls_get());
    return NULL;
}

static const char *by_path(void) {
    char path[64];
    path_on("\\DEEP\\a_rather_long_name.cp314-test.zdl", path);
    void *h = dlopen(path, RTLD_NOW);
    CHECK(h != NULL, "dlopen %s: %s", path, dlerror());
    CHECK(dlopen(path, RTLD_NOW) == h, "a second dlopen gave another copy");
    int (*bump)(void) = (int (*)(void))dlsym(h, "zl_bump");
    int *counter = dlsym(h, "zl_counter");
    CHECK(bump != NULL && counter != NULL, "dlsym: %s", dlerror());
    CHECK(*counter == 40 && bump() == 41 && *counter == 41, "its own copy: counter %d", *counter);
    CHECK(*__imp_zl_counter == 41, "the copy by name changed: %d", *__imp_zl_counter);
    CHECK(dlsym(h, "zl_none") == NULL && dlerror() != NULL, "dlsym found a name it lacks");
    int (*open_fd)(const char *) = (int (*)(const char *))dlsym(h, "zl_open");
    char text[64], buf[8] = {0};
    path_on("\\DEEP\\TEXT.TXT", text);
    int fd = open_fd != NULL ? open_fd(text) : -1;
    CHECK(fd >= 0 && read(fd, buf, 5) == 5 && memcmp(buf, "hello", 5) == 0, "the program can't read its descriptor");
    close(fd);
    path_on("\\DEEP\\none.zdl", path);
    CHECK(dlopen(path, RTLD_NOW) == NULL && dlerror() != NULL, "dlopen of no file");
    return NULL;
}

static const char *shared_fds(void) {
    char path[64], buf[16] = {0};
    path_on("\\DEEP\\TEXT.TXT", path);
    int fd = open(path, O_RDONLY);
    CHECK(fd >= 0, "open %s", path);
    CHECK(zl_read_fd(fd, buf, 5) == 5 && memcmp(buf, "hello", 5) == 0, "the library read \"%s\"", buf);
    CHECK(read(fd, buf, 6) == 6 && memcmp(buf, " world", 6) == 0, "then the program read \"%s\"", buf);
    close(fd);
    fd = zl_open(path);
    CHECK(fd >= 0, "the library's open");
    CHECK(read(fd, buf, 5) == 5 && memcmp(buf, "hello", 5) == 0, "its descriptor gave \"%s\"", buf);
    close(fd);
    int s[2];
    CHECK(zl_pair(s) == 0, "the library's socketpair");
    CHECK(write(s[0], "ping", 4) == 4, "write");
    struct pollfd p = {s[1], POLLIN, 0};
    CHECK(poll(&p, 1, 1000) == 1 && (p.revents & POLLIN), "poll on the library's socket");
    CHECK(read(s[1], buf, 4) == 4 && memcmp(buf, "ping", 4) == 0, "read \"%s\"", buf);
    close(s[0]);
    close(s[1]);
    return NULL;
}

static void *pid_thread(void *arg) {
    (void)arg;
    return (void *)(long)zl_getpid();
}

static const char *process_id(void) {
    pthread_t t;
    void *r;
    CHECK(pthread_create(&t, NULL, pid_thread, NULL) == 0, "pthread_create");
    pthread_join(t, &r);
    CHECK((int)(long)r == (int)getpid() && zl_getpid() == (int)getpid(), "getpid %d in the library's thread, %d here",
          (int)(long)r, (int)getpid());
    return NULL;
}

static const char *data_cells(void) {
#if defined(__aarch64__)
    /* ARM64's linker turns GOT loads into direct ones, which zig cc
       can't stop (no --no-relax), zdos-cargo's links can: */
    return NULL;
#endif
    CHECK(zc_counter() == __imp_zl_counter, "ZDLCELL's zl_counter at %p, ZDLLIB's at %p", (void *)zc_counter(),
          (void *)__imp_zl_counter);
    CHECK(zc_names() == __imp_zl_names, "ZDLCELL's zl_names elsewhere");
    return NULL;
}

int main(int argc, char **argv) {
    (void)argc;
    static const struct st_case cases[] = {CASE(data), CASE(thread_local_data), CASE(by_path), CASE(shared_fds), CASE(data_cells), CASE(process_id)};
    return st_main(argv[0], "ZDL", cases, COUNT(cases));
}
