/* src/include/port/zdos.h */

/*
 * No fork: the postmaster starts its children as new programs
 * (EXEC_BACKEND), as on Windows. One address space: they use its
 * shared memory where it is (zdos_shmem.c).
 */
#define EXEC_BACKEND

#define PLATFORM_DEFAULT_SYNC_METHOD	SYNC_METHOD_FSYNC
