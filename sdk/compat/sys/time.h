#pragma once
#pragma GCC system_header
#ifndef _ZDOS_SYS_TIME_H_
#define _ZDOS_SYS_TIME_H_

#include <sys/types.h>

#ifdef __cplusplus
extern "C" {
#endif

struct timeval {
    time_t tv_sec;
    suseconds_t tv_usec;
};

struct timezone {
    int tz_minuteswest;
    int tz_dsttime;
};

/* Seconds since 1970 from the local clock (ZDOS has no time zone); the
   microseconds come from the millisecond counter. tz is ignored. */
int gettimeofday(struct timeval *tv, void *tz);
/* Sets the modification time to times[1] (NULL: now); times[0], the access
   time, is not kept */
int utimes(const char *path, const struct timeval times[2]);
/* utimes of an open file (ENOSYS on a ZDOS without files->fset_time) */
int futimes(int fd, const struct timeval times[2]);
/* utimes: no links */
int lutimes(const char *path, const struct timeval times[2]);
/* clock_settime's (tz is ignored) */
int settimeofday(const struct timeval *tv, const void *tz);

/* BSD's arithmetic */
#define timerclear(t) ((t)->tv_sec = (t)->tv_usec = 0)
#define timerisset(t) ((t)->tv_sec || (t)->tv_usec)
#define timercmp(a, b, op) \
    ((a)->tv_sec == (b)->tv_sec ? (a)->tv_usec op (b)->tv_usec : (a)->tv_sec op (b)->tv_sec)
#define timeradd(a, b, r) \
    do { \
        (r)->tv_sec = (a)->tv_sec + (b)->tv_sec; \
        (r)->tv_usec = (a)->tv_usec + (b)->tv_usec; \
        if ((r)->tv_usec >= 1000000) { \
            (r)->tv_sec++; \
            (r)->tv_usec -= 1000000; \
        } \
    } while (0)
#define timersub(a, b, r) \
    do { \
        (r)->tv_sec = (a)->tv_sec - (b)->tv_sec; \
        (r)->tv_usec = (a)->tv_usec - (b)->tv_usec; \
        if ((r)->tv_usec < 0) { \
            (r)->tv_sec--; \
            (r)->tv_usec += 1000000; \
        } \
    } while (0)
#define timespecclear(t) ((t)->tv_sec = (t)->tv_nsec = 0)
#define timespecisset(t) ((t)->tv_sec || (t)->tv_nsec)
#define timespeccmp(a, b, op) \
    ((a)->tv_sec == (b)->tv_sec ? (a)->tv_nsec op (b)->tv_nsec : (a)->tv_sec op (b)->tv_sec)
#define timespecadd(a, b, r) \
    do { \
        (r)->tv_sec = (a)->tv_sec + (b)->tv_sec; \
        (r)->tv_nsec = (a)->tv_nsec + (b)->tv_nsec; \
        if ((r)->tv_nsec >= 1000000000L) { \
            (r)->tv_sec++; \
            (r)->tv_nsec -= 1000000000L; \
        } \
    } while (0)
#define timespecsub(a, b, r) \
    do { \
        (r)->tv_sec = (a)->tv_sec - (b)->tv_sec; \
        (r)->tv_nsec = (a)->tv_nsec - (b)->tv_nsec; \
        if ((r)->tv_nsec < 0) { \
            (r)->tv_sec--; \
            (r)->tv_nsec += 1000000000L; \
        } \
    } while (0)
#define TIMEVAL_TO_TIMESPEC(tv, ts) \
    do { \
        (ts)->tv_sec = (tv)->tv_sec; \
        (ts)->tv_nsec = (tv)->tv_usec * 1000; \
    } while (0)
#define TIMESPEC_TO_TIMEVAL(tv, ts) \
    do { \
        (tv)->tv_sec = (ts)->tv_sec; \
        (tv)->tv_usec = (ts)->tv_nsec / 1000; \
    } while (0)

/* ITIMER_REAL (SIGALRM) only, the task's one timer (alarm's too) */
#define ITIMER_REAL 0
#define ITIMER_VIRTUAL 1
#define ITIMER_PROF 2
struct itimerval {
    struct timeval it_interval;
    struct timeval it_value;
};
int setitimer(int which, const struct itimerval *value, struct itimerval *old);
int getitimer(int which, struct itimerval *value);

#ifdef __cplusplus
}
#endif

#endif
