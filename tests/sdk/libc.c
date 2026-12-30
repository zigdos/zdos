/* LIBC: the C library's run-time parts as programs use them: an
   event loop's timer and file watches (timerfd, inotify, poll) on
   the Minix system drive and the FAT test drive, long names on
   each, a thread waiting for a signal, the BSD and glibc extras,
   one wall clock in all programs */
#include <fcntl.h>
#include <netdb.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/inotify.h>
#include <sys/stat.h>
#include <sys/statfs.h>
#include <sys/statvfs.h>
#include <stdbool.h>
#include <sys/time.h>
#include <sys/timerfd.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include <wordexp.h>
#include "st.h"

static char base[64]; /* the test drive's folder, "D:/LIBCTEST" */

static uint64_t ms_now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (uint64_t)t.tv_sec * 1000 + (uint64_t)t.tv_nsec / 1000000;
}

/* TIMERS: a periodic one in a poll loop, then disarmed */
static const char *timers(void) {
    int t = timerfd_create(CLOCK_MONOTONIC, TFD_NONBLOCK);
    CHECK(t >= 0, "timerfd_create");
    struct itimerspec v = {{0, 50000000}, {0, 50000000}};
    CHECK(timerfd_settime(t, 0, &v, NULL) == 0, "timerfd_settime");
    uint64_t start = ms_now(), total = 0, n;
    while (total < 5 && ms_now() - start < 3000) {
        struct pollfd p = {t, POLLIN, 0};
        CHECK(poll(&p, 1, 1000) >= 0, "poll");
        if (p.revents & POLLIN && read(t, &n, sizeof n) == (ssize_t)sizeof n)
            total += n;
    }
    uint64_t took = ms_now() - start;
    CHECK(total >= 5 && took >= 200 && took < 2000, "5 expirations in %llu ms (%llu)", (unsigned long long)took,
          (unsigned long long)total);
    struct itimerspec left;
    CHECK(timerfd_gettime(t, &left) == 0 && left.it_interval.tv_nsec == 50000000, "timerfd_gettime");
    struct itimerspec off = {{0, 0}, {0, 0}};
    CHECK(timerfd_settime(t, 0, &off, NULL) == 0, "disarmed");
    while (read(t, &n, sizeof n) > 0) {
    }
    struct pollfd p = {t, POLLIN, 0};
    CHECK(poll(&p, 1, 200) == 0, "nothing after disarming");
    errno = 0;
    CHECK(read(t, &n, sizeof n) < 0 && errno == EAGAIN, "non-blocking read: EAGAIN");
    close(t);
    /* a one-shot, blocking: */
    t = timerfd_create(CLOCK_REALTIME, 0);
    struct itimerspec once = {{0, 0}, {0, 30000000}};
    timerfd_settime(t, 0, &once, NULL);
    CHECK(read(t, &n, sizeof n) == (ssize_t)sizeof n && n == 1, "a one-shot's read: %llu", (unsigned long long)n);
    close(t);
    return NULL;
}

/* Events read from an inotify descriptor within ms: their masks
   or'ed, the names seen joined */
static uint32_t gather(int fd, int ms, char *names, size_t cap) {
    uint32_t all = 0;
    names[0] = 0;
    uint64_t until = ms_now() + (uint64_t)ms;
    char buf[4096];
    while (ms_now() < until) {
        struct pollfd p = {fd, POLLIN, 0};
        if (poll(&p, 1, 200) <= 0)
            continue;
        ssize_t got = read(fd, buf, sizeof buf);
        for (ssize_t at = 0; at < got;) {
            struct inotify_event *e = (struct inotify_event *)(buf + at);
            all |= e->mask;
            if (e->len && strlen(names) + e->len + 2 < cap) {
                strcat(names, e->name);
                strcat(names, " ");
            }
            at += (ssize_t)(sizeof *e + e->len);
        }
    }
    return all;
}

/* FILE WATCHES on a folder of drive: a file made, written, removed;
   a folder made */
static const char *watch_in(const char *folder) {
    mkdir(folder, 0755);
    int fd = inotify_init1(IN_NONBLOCK);
    CHECK(fd >= 0, "inotify_init1");
    int wd = inotify_add_watch(fd, folder, IN_CREATE | IN_DELETE | IN_MODIFY | IN_CLOSE_WRITE);
    CHECK(wd > 0, "inotify_add_watch %s", folder);
    char path[128], names[512];
    snprintf(path, sizeof path, "%s/new.txt", folder);
    FILE *f = fopen(path, "w");
    CHECK(f, "fopen %s", path);
    fputs("one", f);
    fclose(f);
    uint32_t m = gather(fd, 1500, names, sizeof names);
    CHECK(m & IN_CREATE && strstr(names, "new.txt"), "IN_CREATE: %x %s", m, names);
    sleep(1); /* a later modification time: */
    f = fopen(path, "a");
    fputs(" two", f);
    fclose(f);
    m = gather(fd, 1500, names, sizeof names);
    CHECK(m & IN_MODIFY && m & IN_CLOSE_WRITE, "IN_MODIFY, IN_CLOSE_WRITE: %x", m);
    unlink(path);
    snprintf(path, sizeof path, "%s/sub", folder);
    mkdir(path, 0755);
    m = gather(fd, 1500, names, sizeof names);
    CHECK(m & IN_DELETE && m & IN_CREATE && m & IN_ISDIR && strstr(names, "sub"), "IN_DELETE, a folder's IN_CREATE: %x %s",
          m, names);
    rmdir(path);
    CHECK(inotify_rm_watch(fd, wd) == 0, "inotify_rm_watch");
    m = gather(fd, 300, names, sizeof names);
    CHECK(m & IN_IGNORED, "IN_IGNORED: %x", m);
    close(fd);
    rmdir(folder);
    return NULL;
}

static const char *watch_minix(void) {
    return watch_in("C:/TEMP/LIBCWAT");
}

static const char *watch_fat(void) {
    char folder[96];
    snprintf(folder, sizeof folder, "%s/WATCH", base);
    return watch_in(folder);
}

/* LONG NAMES as pathconf and statvfs tell them: Minix keeps the
   first 60 bytes of up to 255 (as Minix 3: the full name finds the
   file again), FAT 255 characters (768 bytes of UTF-8), ext2 255
   bytes; one more refused */
static const char *longest_in(const char *folder) {
    struct statfs fs;
    struct statvfs sv;
    CHECK(statfs(folder, &fs) == 0 && statvfs(folder, &sv) == 0, "statfs(%s)", folder);
    bool minix = fs.f_type == 0x4d5a, fat = fs.f_type == 0x4d44;
    long most = pathconf(folder, _PC_NAME_MAX);
    CHECK(most == (fat ? 768 : 255), "pathconf(%s): %ld", folder, most);
    CHECK(pathconf(folder, _PC_NO_TRUNC) == !minix && (long)sv.f_namemax == (minix ? 60 : most), "%s: kept %lu",
          folder, (unsigned long)sv.f_namemax);
    if (fat)
        most = 255;
    char name[400];
    int at = snprintf(name, sizeof name, "%s/", folder);
    memset(name + at, 'n', (size_t)most);
    name[at + most] = 0;
    int fd = open(name, O_CREAT | O_WRONLY, 0644);
    CHECK(fd >= 0, "%ld bytes in %s", most, folder);
    close(fd);
    struct stat st;
    CHECK(stat(name, &st) == 0, "found again by the name given");
    if (minix) {
        name[at + 60] = 0;
        CHECK(stat(name, &st) == 0, "kept as its first 60 bytes");
        name[at + 60] = 'n';
    }
    unlink(name);
    name[at + most] = 'n';
    name[at + most + 1] = 0;
    errno = 0;
    CHECK(open(name, O_CREAT | O_WRONLY, 0644) < 0 && errno == ENAMETOOLONG, "%ld bytes in %s: ENAMETOOLONG", most + 1,
          folder);
    return NULL;
}

static const char *long_names(void) {
    const char *r = longest_in("C:/TEMP");
    return r ? r : longest_in(base);
}

/* A SIGNAL WAITED FOR by a thread that blocks it, as a server's
   signal thread does */
static void *raiser(void *arg) {
    (void)arg;
    usleep(100000);
    kill(getpid(), SIGUSR1);
    return NULL;
}

static const char *signal_wait(void) {
    sigset_t set;
    sigemptyset(&set);
    sigaddset(&set, SIGUSR1);
    CHECK(pthread_sigmask(SIG_BLOCK, &set, NULL) == 0, "pthread_sigmask");
    pthread_t th;
    pthread_create(&th, NULL, raiser, NULL);
    int sig = 0;
    CHECK(sigwait(&set, &sig) == 0 && sig == SIGUSR1, "sigwait: %d", sig);
    pthread_join(th, NULL);
    struct timespec brief = {0, 100000000};
    errno = 0;
    CHECK(sigtimedwait(&set, NULL, &brief) < 0 && errno == EAGAIN, "sigtimedwait times out");
    pthread_sigmask(SIG_UNBLOCK, &set, NULL);
    return NULL;
}

/* EXTRAS: strings, numbers, words, names as programs take them */
static const char *extras(void) {
    char buf[8];
    CHECK(strlcpy(buf, "truncated", sizeof buf) == 9 && strcmp(buf, "truncat") == 0, "strlcpy");
    char line[] = "a,b,,c", *p = line, *tok;
    int n = 0;
    while ((tok = strsep(&p, ",")) != NULL)
        n++;
    CHECK(n == 4, "strsep: %d", n);
    unsigned short seed[3] = {1, 2, 3};
    double d = erand48(seed);
    CHECK(d >= 0 && d < 1, "erand48");
    wordexp_t w;
    CHECK(wordexp("one 'two three' four", &w, 0) == 0 && w.we_wordc == 3 && strcmp(w.we_wordv[1], "two three") == 0,
          "wordexp");
    wordfree(&w);
    struct protoent *pe = getprotobyname("tcp");
    CHECK(pe && pe->p_proto == 6, "getprotobyname");
    struct in_addr lo = {htonl(0x7F000001)};
    struct hostent *he = gethostbyaddr(&lo, sizeof lo, AF_INET);
    CHECK(he && he->h_name[0], "gethostbyaddr(127.0.0.1)");
    char tmpl[64];
    snprintf(tmpl, sizeof tmpl, "%s/tmXXXXXX.dat", base);
    int fd = mkstemps(tmpl, 4);
    CHECK(fd >= 0 && strstr(tmpl, ".dat"), "mkstemps: %s", tmpl);
    CHECK(dprintf(fd, "%d", 42) == 2, "dprintf");
    close(fd);
    unlink(tmpl);
    return NULL;
}

/* An open file, deleted or renamed: new files must not touch it */
static const char *deleted_in(const char *folder) {
    enum { SIZE = 300000 };
    static char buf[SIZE];
    char gone[64], moved[64], to[64], next[64];
    struct stat st;
    snprintf(gone, sizeof gone, "%s/gone.tmp", folder);
    snprintf(moved, sizeof moved, "%s/moved.tmp", folder);
    snprintf(to, sizeof to, "%s/renamed file.tmp", folder);
    int fd = open(gone, O_CREAT | O_TRUNC | O_RDWR, 0644), fd2 = open(gone, O_RDONLY);
    int mv = open(moved, O_CREAT | O_TRUNC | O_RDWR, 0644);
    CHECK(fd >= 0 && fd2 >= 0 && mv >= 0, "opened");
    memset(buf, 'a', SIZE);
    CHECK(write(fd, buf, SIZE) == SIZE && write(mv, "one", 3) == 3, "written");
    CHECK(unlink(gone) == 0 && stat(gone, &st) != 0, "the name is gone at once");
    CHECK(rename(moved, to) == 0 && write(mv, " two", 4) == 4, "renamed while open");
    memset(buf, 'b', SIZE);
    for (int i = 0; i < 4; i++) {
        snprintf(next, sizeof next, "%s/next%d.tmp", folder, i);
        int n = open(next, O_CREAT | O_TRUNC | O_WRONLY, 0644);
        CHECK(n >= 0 && write(n, buf, SIZE) == SIZE && close(n) == 0, "a file after it");
    }
    CHECK(write(fd, "end", 3) == 3, "written after the delete");
    close(fd);
    memset(buf, 0, SIZE);
    long got = read(fd2, buf, SIZE), same = 0;
    while (same < got && buf[same] == 'a') same++;
    CHECK(got == SIZE && same == SIZE, "read back: %ld bytes, %ld of them its own", got, same);
    CHECK(read(fd2, buf, SIZE) == 3 && memcmp(buf, "end", 3) == 0, "and what came later");
    CHECK(fstat(fd2, &st) == 0 && st.st_size == SIZE + 3, "fstat: %ld", (long)st.st_size);
    close(fd2);
    close(mv);
    CHECK(stat(to, &st) == 0 && st.st_size == 7, "the renamed one: %ld bytes", (long)st.st_size);
    unlink(to);
    for (int i = 0; i < 4; i++) {
        snprintf(next, sizeof next, "%s/next%d.tmp", folder, i);
        CHECK(stat(next, &st) == 0 && st.st_size == SIZE, "next%d: %ld bytes", i, (long)st.st_size);
        unlink(next);
    }
    return NULL;
}

static const char *open_deleted(void) {
    const char *r = deleted_in("C:/TEMP");
    return r ? r : deleted_in(base);
}

/* The wall clock less the monotonic one, in microseconds */
static long long clock_offset(void) {
    struct timeval tv;
    struct timespec mono;
    gettimeofday(&tv, NULL);
    clock_gettime(CLOCK_MONOTONIC, &mono);
    return (long long)tv.tv_sec * 1000000 + tv.tv_usec - ((long long)mono.tv_sec * 1000000 + mono.tv_nsec / 1000);
}

/* WALL CLOCK: another program's agrees with this one's, below the
   second; time() has gettimeofday's second */
static const char *argv0;
static const char *wall_clock(void) {
    struct timeval tv;
    gettimeofday(&tv, NULL);
    time_t t = time(NULL);
    CHECK(t == tv.tv_sec || t == tv.tv_sec + 1, "time() %lld, gettimeofday %lld", (long long)t, (long long)tv.tv_sec);
    int p[2];
    CHECK(pipe(p) == 0, "pipe");
    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_adddup2(&fa, p[1], 1);
    char *args[] = {(char *)argv0, "--clock", NULL};
    pid_t pid;
    extern char **environ;
    CHECK(posix_spawn(&pid, argv0, &fa, NULL, args, environ) == 0, "posix_spawn %s", argv0);
    close(p[1]);
    char buf[64] = {0};
    ssize_t n = read(p[0], buf, sizeof buf - 1);
    close(p[0]);
    waitpid(pid, NULL, 0);
    long long theirs = n > 0 ? atoll(buf) : 0, ours = clock_offset();
    long long diff = theirs > ours ? theirs - ours : ours - theirs;
    CHECK(n > 0 && diff < 20000, "the other program's clock %lld us apart (\"%s\")", diff, buf);
    return NULL;
}

static const struct st_case cases[] = {CASE(timers),      CASE(watch_minix), CASE(watch_fat),
                                       CASE(long_names),  CASE(open_deleted),  CASE(signal_wait), CASE(extras),
                                       CASE(wall_clock)};

int main(int argc, char **argv) {
    if (argc > 1 && strcmp(argv[1], "--clock") == 0) {
        printf("%lld\n", clock_offset());
        return 0;
    }
    argv0 = argv[0];
    /* the program's drive: the FAT test disk */
    snprintf(base, sizeof base, "%c:/LIBCTEST", argv[0][1] == ':' ? argv[0][0] : 'D');
    mkdir(base, 0755);
    int r = st_main(argv[0], "LIBC", cases, COUNT(cases));
    rmdir(base);
    return r;
}
