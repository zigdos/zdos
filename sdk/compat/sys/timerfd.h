#pragma once
#pragma GCC system_header
#ifndef _ZDOS_SYS_TIMERFD_H_
#define _ZDOS_SYS_TIMERFD_H_

#include <time.h>
#include <fcntl.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Not on ZDOS: timerfd_create fails (ENOSYS) */
#define TFD_CLOEXEC O_CLOEXEC
#define TFD_NONBLOCK O_NONBLOCK
#define TFD_TIMER_ABSTIME 1
#define TFD_TIMER_CANCEL_ON_SET 2
int timerfd_create(int clock, int flags);
int timerfd_settime(int fd, int flags, const struct itimerspec *value, struct itimerspec *old);
int timerfd_gettime(int fd, struct itimerspec *value);

#ifdef __cplusplus
}
#endif
#endif
