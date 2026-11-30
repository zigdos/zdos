/* timerfd and inotify: descriptors one library thread feeds.
 * A timerfd is an eventfd's counter, the expirations added to it.
 * An inotify instance is a pipe: once ZDOS's change counter moves
 * and the changes settle, its watches are listed again and the
 * differences written as inotify_event records. A rename is a
 * delete and a create (no IN_MOVED_* pairs); a file written to and
 * left alone is IN_MODIFY then IN_CLOSE_WRITE. */
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/eventfd.h>
#include <sys/inotify.h>
#include <sys/stat.h>
#include <sys/timerfd.h>
#include <time.h>
#include <unistd.h>
#include "zdos.h"
#include "zdos_internal.h"

int32_t zdos_fd_poll_handle(int fd); /* zdos_fs.c */

static int fail(int e) {
    errno = e;
    return -1;
}

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;

static uint64_t ns_of(const struct timespec *t) {
    return (uint64_t)t->tv_sec * 1000000000ULL + (uint64_t)t->tv_nsec;
}

static struct timespec ts_of(uint64_t ns) {
    struct timespec t = {(time_t)(ns / 1000000000ULL), (long)(ns % 1000000000ULL)};
    return t;
}

static uint64_t now_on(clockid_t clock) {
    struct timespec t;
    clock_gettime(clock, &t);
    return ns_of(&t);
}

/* TIMERS */

struct timer {
    int fd;
    int32_t handle; /* the counter, the thread's own handle */
    clockid_t clock;
    bool armed;
    uint64_t next; /* on clock */
    uint64_t interval;
    struct timer *link;
};

static struct timer *timers;
static pthread_cond_t timer_wake;
static bool timer_thread_up;

static struct timer *timer_of(int fd) {
    for (struct timer *t = timers; t != NULL; t = t->link)
        if (t->fd == fd) return t;
    return NULL;
}

static void *timer_thread(void *arg) {
    (void)arg;
    pthread_mutex_lock(&lock);
    for (;;) {
        uint64_t wait = UINT64_MAX;
        for (struct timer *t = timers; t != NULL; t = t->link) {
            if (!t->armed) continue;
            uint64_t now = now_on(t->clock);
            if (now >= t->next) {
                /* expired, perhaps several times: */
                uint64_t n = 1;
                if (t->interval != 0) {
                    n += (now - t->next) / t->interval;
                    t->next += n * t->interval;
                } else {
                    t->armed = false;
                }
                zdos->files->write(t->handle, &n, sizeof n);
            }
            if (t->armed && t->next - now_on(t->clock) < wait) wait = t->next - now_on(t->clock);
        }
        if (wait == UINT64_MAX) {
            pthread_cond_wait(&timer_wake, &lock);
        } else {
            struct timespec until = ts_of(now_on(CLOCK_MONOTONIC) + wait);
            pthread_cond_timedwait(&timer_wake, &lock, &until);
        }
    }
    return NULL;
}

int timerfd_create(int clock, int flags) {
    if (clock != CLOCK_REALTIME && clock != CLOCK_MONOTONIC && clock != CLOCK_BOOTTIME) return fail(EINVAL);
    if (flags & ~(TFD_NONBLOCK | TFD_CLOEXEC)) return fail(EINVAL);
    struct timer *t = calloc(1, sizeof *t);
    if (t == NULL) return fail(ENOMEM);
    int fd = eventfd(0, (flags & TFD_NONBLOCK ? EFD_NONBLOCK : 0) | (flags & TFD_CLOEXEC ? EFD_CLOEXEC : 0));
    if (fd < 0) {
        free(t);
        return -1;
    }
    t->handle = zdos->files->dup(zdos_fd_poll_handle(fd));
    if (t->handle < 0) {
        close(fd);
        free(t);
        return fail(EMFILE);
    }
    t->fd = fd;
    t->clock = clock == CLOCK_REALTIME ? CLOCK_REALTIME : CLOCK_MONOTONIC;
    pthread_mutex_lock(&lock);
    zdos_close_hook = zdos_fd_closed;
    if (!timer_thread_up) {
        pthread_condattr_t ca;
        pthread_condattr_init(&ca);
        pthread_condattr_setclock(&ca, CLOCK_MONOTONIC);
        pthread_cond_init(&timer_wake, &ca);
        pthread_t th;
        if (pthread_create(&th, NULL, timer_thread, NULL) != 0) {
            pthread_mutex_unlock(&lock);
            zdos->files->close(t->handle);
            close(fd);
            free(t);
            return fail(EAGAIN);
        }
        pthread_detach(th);
        timer_thread_up = true;
    }
    t->link = timers;
    timers = t;
    pthread_mutex_unlock(&lock);
    return fd;
}

static void time_left(const struct timer *t, struct itimerspec *out) {
    uint64_t now = now_on(t->clock);
    uint64_t left = t->armed ? (t->next > now ? t->next - now : 1) : 0;
    out->it_value = ts_of(left);
    out->it_interval = ts_of(t->interval);
}

int timerfd_settime(int fd, int flags, const struct itimerspec *value, struct itimerspec *old) {
    if (value == NULL) return fail(EFAULT);
    if (flags & ~(TFD_TIMER_ABSTIME | TFD_TIMER_CANCEL_ON_SET)) return fail(EINVAL);
    if (value->it_value.tv_nsec < 0 || value->it_value.tv_nsec >= 1000000000L || value->it_interval.tv_nsec < 0 ||
        value->it_interval.tv_nsec >= 1000000000L)
        return fail(EINVAL);
    pthread_mutex_lock(&lock);
    struct timer *t = timer_of(fd);
    if (t == NULL) {
        pthread_mutex_unlock(&lock);
        return fail(EINVAL);
    }
    if (old != NULL) time_left(t, old);
    uint64_t v = ns_of(&value->it_value);
    t->interval = ns_of(&value->it_interval);
    t->armed = v != 0;
    if (t->armed) t->next = flags & TFD_TIMER_ABSTIME ? v : now_on(t->clock) + v;
    pthread_cond_signal(&timer_wake);
    pthread_mutex_unlock(&lock);
    return 0;
}

int timerfd_gettime(int fd, struct itimerspec *value) {
    if (value == NULL) return fail(EFAULT);
    pthread_mutex_lock(&lock);
    struct timer *t = timer_of(fd);
    if (t != NULL) time_left(t, value);
    pthread_mutex_unlock(&lock);
    return t != NULL ? 0 : fail(EINVAL);
}

/* INOTIFY */

/* A watched folder's entry, or a watched file itself */
struct seen {
    char *name;
    bool dir;
    int64_t size;
    time_t mtime;
    mode_t mode;
};

struct watch {
    int wd;
    uint32_t mask;
    char *path;
    bool dir;
    bool gone;
    struct seen self;
    struct seen *list; /* a folder's entries */
    size_t count;
    struct watch *link;
};

struct notify {
    int fd;        /* the program's: the pipe's reading end */
    int out;       /* the thread's writing end (non-blocking) */
    int next_wd;
    bool overflow; /* events lost: IN_Q_OVERFLOW before the next */
    struct watch *watches;
    struct notify *link;
};

static struct notify *notifies;
static bool watcher_up;
/* the change counter when the watcher was started (read before it
   runs: a change made meanwhile is still told) */
static uint32_t watcher_from;

static struct notify *notify_of(int fd) {
    for (struct notify *n = notifies; n != NULL; n = n->link)
        if (n->fd == fd) return n;
    return NULL;
}

static bool look(const char *path, struct seen *out) {
    struct stat st;
    if (stat(path, &st) != 0) return false;
    out->dir = S_ISDIR(st.st_mode);
    out->size = st.st_size;
    out->mtime = st.st_mtime;
    out->mode = st.st_mode;
    return true;
}

static void forget_list(struct seen *list, size_t count) {
    for (size_t i = 0; i < count; i++) free(list[i].name);
    free(list);
}

/* A folder's entries now (NULL, 0: none or unreadable) */
static struct seen *list_folder(const char *path, size_t *count) {
    *count = 0;
    DIR *d = opendir(path);
    if (d == NULL) return NULL;
    size_t cap = 0;
    struct seen *list = NULL;
    struct dirent *e;
    char full[PATH_MAX];
    while ((e = readdir(d)) != NULL) {
        if (strcmp(e->d_name, ".") == 0 || strcmp(e->d_name, "..") == 0) continue;
        if (*count == cap) {
            cap = cap ? cap * 2 : 32;
            struct seen *more = realloc(list, cap * sizeof *list);
            if (more == NULL) break;
            list = more;
        }
        struct seen *s = &list[*count];
        memset(s, 0, sizeof *s);
        snprintf(full, sizeof full, "%s/%s", path, e->d_name);
        look(full, s);
        s->name = strdup(e->d_name);
        if (s->name != NULL) ++*count;
    }
    closedir(d);
    return list;
}

static void emit(struct notify *n, int wd, uint32_t mask, const char *name) {
    char buf[sizeof(struct inotify_event) + NAME_MAX + 8];
    struct inotify_event *ev = (struct inotify_event *)buf;
    size_t len = 0;
    if (name != NULL) {
        /* the name NUL-padded to a multiple of the record's alignment: */
        len = strlen(name) + 1;
        len = (len + sizeof(struct inotify_event) - 1) / sizeof(struct inotify_event) * sizeof(struct inotify_event);
        if (len > NAME_MAX + 8) return;
    }
    if (n->overflow) {
        struct inotify_event q = {-1, IN_Q_OVERFLOW, 0, 0};
        if (write(n->out, &q, sizeof q) != (ssize_t)sizeof q) return;
        n->overflow = false;
    }
    memset(buf, 0, sizeof(struct inotify_event) + len);
    ev->wd = wd;
    ev->mask = mask;
    ev->cookie = 0;
    ev->len = (uint32_t)len;
    if (name != NULL) memcpy(ev->name, name, strlen(name));
    size_t total = sizeof(struct inotify_event) + len;
    if (write(n->out, buf, total) != (ssize_t)total) n->overflow = true;
}

static const struct seen *find_seen(const struct seen *list, size_t count, const char *name) {
    for (size_t i = 0; i < count; i++)
        if (strcmp(list[i].name, name) == 0) return &list[i];
    return NULL;
}

static void changed_file(struct notify *n, struct watch *w, const struct seen *was, const struct seen *now,
                         const char *name) {
    uint32_t dir = now->dir ? IN_ISDIR : 0;
    if (was->mtime != now->mtime || was->size != now->size) {
        if (w->mask & IN_MODIFY) emit(n, w->wd, IN_MODIFY | dir, name);
        if (w->mask & IN_CLOSE_WRITE && !now->dir) emit(n, w->wd, IN_CLOSE_WRITE, name);
    } else if (was->mode != now->mode && w->mask & IN_ATTRIB) {
        emit(n, w->wd, IN_ATTRIB | dir, name);
    }
}

/* A watch looked at again: its differences as events */
static void rescan(struct notify *n, struct watch *w) {
    if (w->gone) return;
    struct seen now;
    if (!look(w->path, &now)) {
        if (w->mask & IN_DELETE_SELF) emit(n, w->wd, IN_DELETE_SELF, NULL);
        emit(n, w->wd, IN_IGNORED, NULL);
        w->gone = true;
        return;
    }
    if (!w->dir) {
        changed_file(n, w, &w->self, &now, NULL);
        w->self = now;
        return;
    }
    size_t count;
    struct seen *list = list_folder(w->path, &count);
    for (size_t i = 0; i < count; i++) {
        const struct seen *was = find_seen(w->list, w->count, list[i].name);
        uint32_t dir = list[i].dir ? IN_ISDIR : 0;
        if (was == NULL) {
            if (w->mask & IN_CREATE) emit(n, w->wd, IN_CREATE | dir, list[i].name);
        } else {
            changed_file(n, w, was, &list[i], list[i].name);
        }
    }
    for (size_t i = 0; i < w->count; i++) {
        if (find_seen(list, count, w->list[i].name) == NULL && w->mask & IN_DELETE)
            emit(n, w->wd, IN_DELETE | (w->list[i].dir ? IN_ISDIR : 0), w->list[i].name);
    }
    forget_list(w->list, w->count);
    w->list = list;
    w->count = count;
    w->self = now;
}

static void *watcher(void *arg) {
    (void)arg;
    const uint32_t *word = zdos->files->changes != NULL ? zdos->files->changes() : NULL;
    uint32_t seen = watcher_from;
    for (;;) {
        if (word != NULL) {
            zdos->threads->futex_wait(word, seen, -1, 0xFFFFFFFF);
            /* settled: a tenth of a second without changes: */
            uint32_t v = __atomic_load_n(word, __ATOMIC_ACQUIRE);
            while (zdos->threads->futex_wait(word, v, 100, 0xFFFFFFFF) != ZDOS_ERROR_TIMED_OUT)
                v = __atomic_load_n(word, __ATOMIC_ACQUIRE);
            if (v == seen) continue;
            seen = v;
        } else {
            /* an older ZDOS without the counter: every half second: */
            struct timespec half = {0, 500000000L};
            nanosleep(&half, NULL);
        }
        pthread_mutex_lock(&lock);
        for (struct notify *n = notifies; n != NULL; n = n->link)
            for (struct watch *w = n->watches; w != NULL; w = w->link) rescan(n, w);
        pthread_mutex_unlock(&lock);
    }
    return NULL;
}

int inotify_init1(int flags) {
    if (flags & ~(IN_NONBLOCK | IN_CLOEXEC)) return fail(EINVAL);
    struct notify *n = calloc(1, sizeof *n);
    if (n == NULL) return fail(ENOMEM);
    int fds[2];
    if (pipe(fds) != 0) {
        free(n);
        return -1;
    }
    fcntl(fds[1], F_SETFL, O_NONBLOCK);
    if (flags & IN_NONBLOCK) fcntl(fds[0], F_SETFL, O_NONBLOCK);
    n->fd = fds[0];
    n->out = fds[1];
    n->next_wd = 1;
    pthread_mutex_lock(&lock);
    zdos_close_hook = zdos_fd_closed;
    if (!watcher_up) {
        pthread_t th;
        const uint32_t *word = zdos->files->changes != NULL ? zdos->files->changes() : NULL;
        watcher_from = word != NULL ? __atomic_load_n(word, __ATOMIC_ACQUIRE) : 0;
        if (pthread_create(&th, NULL, watcher, NULL) != 0) {
            pthread_mutex_unlock(&lock);
            close(fds[0]);
            close(fds[1]);
            free(n);
            return fail(EMFILE);
        }
        pthread_detach(th);
        watcher_up = true;
    }
    n->link = notifies;
    notifies = n;
    pthread_mutex_unlock(&lock);
    return fds[0];
}

int inotify_init(void) {
    return inotify_init1(0);
}

static void free_watch(struct watch *w) {
    forget_list(w->list, w->count);
    free(w->path);
    free(w);
}

int inotify_add_watch(int fd, const char *path, uint32_t mask) {
    if (path == NULL) return fail(EFAULT);
    if ((mask & IN_ALL_EVENTS) == 0) return fail(EINVAL);
    struct seen self;
    if (!look(path, &self)) return -1;
    if (mask & IN_ONLYDIR && !self.dir) return fail(ENOTDIR);
    char *full = realpath(path, NULL);
    if (full == NULL) return -1;
    pthread_mutex_lock(&lock);
    struct notify *n = notify_of(fd);
    if (n == NULL) {
        pthread_mutex_unlock(&lock);
        free(full);
        return fail(EINVAL);
    }
    /* the same path again: its mask replaced, or added to: */
    for (struct watch *w = n->watches; w != NULL; w = w->link) {
        if (!w->gone && strcmp(w->path, full) == 0) {
            w->mask = mask & IN_MASK_ADD ? w->mask | mask : mask;
            int wd = w->wd;
            pthread_mutex_unlock(&lock);
            free(full);
            return wd;
        }
    }
    struct watch *w = calloc(1, sizeof *w);
    if (w == NULL) {
        pthread_mutex_unlock(&lock);
        free(full);
        return fail(ENOMEM);
    }
    w->wd = n->next_wd++;
    w->mask = mask;
    w->path = full;
    w->dir = self.dir;
    w->self = self;
    if (w->dir) w->list = list_folder(full, &w->count);
    w->link = n->watches;
    n->watches = w;
    int wd = w->wd;
    pthread_mutex_unlock(&lock);
    return wd;
}

int inotify_rm_watch(int fd, int wd) {
    pthread_mutex_lock(&lock);
    struct notify *n = notify_of(fd);
    struct watch **p = n != NULL ? &n->watches : NULL;
    while (p != NULL && *p != NULL && (*p)->wd != wd) p = &(*p)->link;
    if (p == NULL || *p == NULL) {
        pthread_mutex_unlock(&lock);
        return fail(EINVAL);
    }
    struct watch *w = *p;
    *p = w->link;
    if (!w->gone) emit(n, wd, IN_IGNORED, NULL);
    free_watch(w);
    pthread_mutex_unlock(&lock);
    return 0;
}

/* CLOSING: a timerfd's or inotify instance's descriptor (close's
   hook, with the directory descriptors') */

void zdos_fd_closed(int fd) {
    zdos_dirfd_forget(fd);
    pthread_mutex_lock(&lock);
    for (struct timer **p = &timers; *p != NULL; p = &(*p)->link) {
        if ((*p)->fd != fd) continue;
        struct timer *t = *p;
        *p = t->link;
        zdos->files->close(t->handle);
        free(t);
        break;
    }
    struct notify *gone = NULL;
    for (struct notify **p = &notifies; *p != NULL; p = &(*p)->link) {
        if ((*p)->out == fd) (*p)->out = -1;
        if ((*p)->fd != fd) continue;
        gone = *p;
        *p = gone->link;
        break;
    }
    pthread_mutex_unlock(&lock);
    if (gone == NULL) return;
    while (gone->watches != NULL) {
        struct watch *w = gone->watches;
        gone->watches = w->link;
        free_watch(w);
    }
    if (gone->out >= 0) close(gone->out);
    free(gone);
}
