#pragma once
#pragma GCC system_header
#ifndef _ZDOS_FCNTL_H_
#define _ZDOS_FCNTL_H_

#include <sys/types.h>

#ifdef __cplusplus
extern "C" {
#endif

#define O_RDONLY 0
#define O_WRONLY 1
#define O_RDWR 2
#define O_ACCMODE 0003
#define O_CREAT 0100
#define O_EXCL 0200
#define O_TRUNC 01000
#define O_APPEND 02000
#define O_NONBLOCK 04000 /* pipes: read fails with EAGAIN instead of waiting */
#define O_CLOEXEC 02000000 /* accepted; descriptors are never inherited anyway */
#define O_NOCTTY 0400 /* accepted; no controlling terminals (a COM port: /dev/ttyS0 ...) */
/* DOS compilers' text / binary flags: ZDOS files are always binary (no
   CR LF translation), so both are accepted and do nothing */
#define O_BINARY 0
#define O_TEXT 0

/* mode is ignored: ZDOS files have only a read-only attribute (see chmod) */
int open(const char *pathname, int flags, ...);

/* openat: O_DIRECTORY gives a directory descriptor (for the *at
   functions and fdopendir); O_NOFOLLOW is accepted (no links to follow) */
#define O_DIRECTORY 0200000
#define O_NOFOLLOW 0400000
/* The current directory for the *at functions (Linux's values) */
#define AT_FDCWD (-100)
#define AT_SYMLINK_NOFOLLOW 0x100
#define AT_REMOVEDIR 0x200
#define AT_EACCESS 0x200 /* faccessat's: no other IDs to check */
#define AT_SYMLINK_FOLLOW 0x400
#define AT_EMPTY_PATH 0x1000 /* fstatat with "": the descriptor itself */
int openat(int dirfd, const char *path, int flags, ...);
int creat(const char *pathname, mode_t mode);

/* F_DUPFD: dup to the lowest free descriptor >= arg;
   F_GETFL / F_SETFL: O_APPEND and O_NONBLOCK; F_GETFD /
   F_SETFD accepted (FD_CLOEXEC changes nothing:
   programs started get only the standard streams) */
#define F_DUPFD 0
#define F_GETFD 1
#define F_SETFD 2
#define F_GETFL 3
#define F_SETFL 4
#define F_DUPFD_CLOEXEC 1030
#define FD_CLOEXEC 1

/* Record locks: files->lock on the range, as flock's (the open
   file's, between programs too). F_UNLCK frees a range locked as
   such. F_GETLK tries the lock: F_UNLCK if it is free, else
   l_pid -1 (ZDOS doesn't say who holds it). */
#define F_GETLK 5
#define F_SETLK 6
#define F_SETLKW 7
#define F_RDLCK 0
#define F_WRLCK 1
#define F_UNLCK 2
struct flock {
    short l_type;
    short l_whence;
    off_t l_start;
    off_t l_len; /* 0: to the end of the file and beyond */
    pid_t l_pid;
};
int fcntl(int fd, int cmd, ...);

/* posix_fallocate grows the file to offset + len; the advice is taken
   and changes nothing. Both return the error. */
#define POSIX_FADV_NORMAL 0
#define POSIX_FADV_RANDOM 1
#define POSIX_FADV_SEQUENTIAL 2
#define POSIX_FADV_WILLNEED 3
#define POSIX_FADV_DONTNEED 4
#define POSIX_FADV_NOREUSE 5
int posix_fallocate(int fd, off_t offset, off_t len);
int posix_fadvise(int fd, off_t offset, off_t len, int advice);

#ifdef __cplusplus
}
#endif

#endif
