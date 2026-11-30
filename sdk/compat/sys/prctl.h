#pragma once
#pragma GCC system_header
#ifndef _ZDOS_SYS_PRCTL_H_
#define _ZDOS_SYS_PRCTL_H_

#ifdef __cplusplus
extern "C" {
#endif

/* PR_SET_NAME and PR_GET_NAME (pthread_setname_np's: names read back
   empty); the others fail with EINVAL */
#define PR_SET_PDEATHSIG 1
#define PR_GET_PDEATHSIG 2
#define PR_GET_DUMPABLE 3
#define PR_SET_DUMPABLE 4
#define PR_SET_NAME 15
#define PR_GET_NAME 16
#define PR_SET_NO_NEW_PRIVS 38
#define PR_GET_NO_NEW_PRIVS 39
int prctl(int option, ...);

#ifdef __cplusplus
}
#endif
#endif
