#pragma once
#pragma GCC system_header
#ifndef _ZDOS_SYS_WAIT_H_
#define _ZDOS_SYS_WAIT_H_

#include <sys/types.h>
#include <signal.h>

#ifdef __cplusplus
extern "C" {
#endif

/* The status as on Linux: exit code << 8, or the signal that ended it */
#define WNOHANG 1
#define WUNTRACED 2
#define WEXITSTATUS(s) (((s) >> 8) & 0xff)
#define WTERMSIG(s) ((s) & 0x7f)
#define WSTOPSIG(s) WEXITSTATUS(s)
#define WIFEXITED(s) (WTERMSIG(s) == 0)
#define WIFSIGNALED(s) (WTERMSIG(s) != 0 && WTERMSIG(s) != 0x7f)
#define WIFSTOPPED(s) (((s) & 0xff) == 0x7f)

/* pid > 0: that child; -1 (or 0): any child */
pid_t waitpid(pid_t pid, int *status, int options);
pid_t wait(int *status);
/* rusage: zeros (ZDOS keeps no child's times) */
struct rusage;
pid_t wait3(int *status, int options, struct rusage *usage);
pid_t wait4(pid_t pid, int *status, int options, struct rusage *usage);

/* waitid: P_PID or P_ALL (P_PGID: P_ALL, no groups), WEXITED, WNOHANG */
typedef enum { P_ALL, P_PID, P_PGID } idtype_t;
#define WSTOPPED WUNTRACED
#define WEXITED 4
#define WCONTINUED 8
#define WNOWAIT 0x01000000 /* EINVAL: a status is taken once */
int waitid(idtype_t type, id_t id, siginfo_t *info, int options);

#ifdef __cplusplus
}
#endif

#endif
