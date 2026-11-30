#pragma once
#pragma GCC system_header
#ifndef _ZDOS_SEMAPHORE_H_
#define _ZDOS_SEMAPHORE_H_

#include <stdint.h>
#include <time.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Counting semaphores on a futex word (as many as memory holds; all
   zeros: one at 0). Named ones (sem_open) are the program's own, not
   seen by others. sem_wait ends with EINTR for a signal. */
typedef struct {
    uint32_t value; /* the count, + 0x80000000 while someone waits */
} sem_t;

#ifndef SEM_VALUE_MAX
#define SEM_VALUE_MAX 0x7fffffff
#endif

int sem_init(sem_t *sem, int shared, unsigned value);
int sem_destroy(sem_t *sem);
int sem_wait(sem_t *sem);
int sem_trywait(sem_t *sem);
int sem_timedwait(sem_t *sem, const struct timespec *abstime);
int sem_post(sem_t *sem);
int sem_getvalue(sem_t *sem, int *value);
#define SEM_FAILED ((sem_t *)0)
/* flags O_CREAT (then mode and value) and O_EXCL */
sem_t *sem_open(const char *name, int flags, ...);
int sem_close(sem_t *sem);
int sem_unlink(const char *name);

#ifdef __cplusplus
}
#endif

#endif
