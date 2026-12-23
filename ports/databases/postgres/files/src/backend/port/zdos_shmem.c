/*-------------------------------------------------------------------------
 *
 * zdos_shmem.c
 *	  Shared memory on ZDOS: one address space, so the postmaster's own
 *	  memory is shared. Its children (EXEC_BACKEND) get its address and use
 *	  it where it is; it goes when the postmaster ends.
 *
 * src/backend/port/zdos_shmem.c
 *
 *-------------------------------------------------------------------------
 */
#include "postgres.h"

#include <sys/mman.h>
#include <unistd.h>

#include "miscadmin.h"
#include "storage/dsm.h"
#include "storage/ipc.h"
#include "port/atomics.h"
#include "storage/pg_shmem.h"
#include "utils/guc_hooks.h"

/* the table of dynamic segments' handles (end of file) */
#define ZDOS_DSM_TABLE 256

unsigned long UsedShmemSegID = 0;
void	   *UsedShmemSegAddr = NULL;
static Size UsedShmemSegSize = 0;

/* Its creator, the postmaster, frees it at its end */
static void
zdos_SharedMemoryDelete(int status, Datum shmaddr)
{
	if (UsedShmemSegAddr != NULL && munmap(UsedShmemSegAddr, UsedShmemSegSize) < 0)
		elog(LOG, "munmap(%p, %zu) failed: %m", UsedShmemSegAddr, UsedShmemSegSize);
	UsedShmemSegAddr = NULL;
}

/* No other server's memory can be seen: the postmaster.pid lock is the check */
bool
PGSharedMemoryIsInUse(unsigned long id1, unsigned long id2)
{
	return false;
}

PGShmemHeader *
PGSharedMemoryCreate(Size size, PGShmemHeader **shim)
{
	void	   *memAddress;
	PGShmemHeader *hdr;

	Assert(size > MAXALIGN(sizeof(PGShmemHeader)));

	if (huge_pages == HUGE_PAGES_ON)
		ereport(ERROR,
				(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
				 errmsg("huge pages not supported on this platform")));

	/* A restart (crash recovery) gets a new block */
	if (UsedShmemSegAddr != NULL)
	{
		zdos_SharedMemoryDelete(0, (Datum) 0);
		UsedShmemSegSize = 0;
	}

	memAddress = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	if (memAddress == MAP_FAILED)
		ereport(FATAL,
				(errmsg("could not create shared memory segment: %m"),
				 errdetail("Failed system call was mmap(size=%zu).", size),
				 errhint("This error usually means that PostgreSQL's request "
						 "for a shared memory segment exceeded available memory. "
						 "To reduce the request size (currently %zu bytes), reduce "
						 "PostgreSQL's shared memory usage, perhaps by reducing "
						 "shared_buffers or max_connections.",
						 size)));

	hdr = (PGShmemHeader *) memAddress;
	hdr->creatorPID = getpid();
	hdr->magic = PGShmemMagic;
	hdr->dsm_control = 0;
	hdr->device = 0;
	hdr->inode = 0;
	hdr->totalsize = size;
	/* after the header: the table of segment handles (below) */
	hdr->freeoffset = MAXALIGN(sizeof(PGShmemHeader)) + MAXALIGN(ZDOS_DSM_TABLE);
	memset((char *) memAddress + MAXALIGN(sizeof(PGShmemHeader)), 0, ZDOS_DSM_TABLE);

	UsedShmemSegAddr = memAddress;
	UsedShmemSegSize = size;
	UsedShmemSegID = 1;

	on_shmem_exit(zdos_SharedMemoryDelete, (Datum) 0);

	*shim = hdr;
	return hdr;
}

#ifdef EXEC_BACKEND

/* A child: the postmaster's block, at the address it was given */
void
PGSharedMemoryReAttach(void)
{
	PGShmemHeader *hdr = (PGShmemHeader *) UsedShmemSegAddr;

	Assert(hdr != NULL);
	Assert(IsUnderPostmaster);

	if (hdr->magic != PGShmemMagic)
		elog(FATAL, "reattaching to shared memory returned non-PostgreSQL memory");

	dsm_set_control_handle(hdr->dsm_control);
}

void
PGSharedMemoryNoReAttach(void)
{
	Assert(IsUnderPostmaster);
	UsedShmemSegAddr = NULL;
}

#endif							/* EXEC_BACKEND */

/* A child leaves the block to its creator */
void
PGSharedMemoryDetach(void)
{
	if (!IsUnderPostmaster)
		return;
	UsedShmemSegAddr = NULL;
}

/* GUC check_hook for huge_page_size */
bool
check_huge_page_size(int *newval, void **extra, GucSource source)
{
	if (*newval != 0)
	{
		GUC_check_errdetail("huge_page_size must be 0 on this platform.");
		return false;
	}
	return true;
}

void
GetHugePageSize(Size *hugepagesize, int *mmap_flags)
{
	if (hugepagesize)
		*hugepagesize = 0;
	if (mmap_flags)
		*mmap_flags = 0;
}

/*
 * The handles of dynamic shared memory segments (dsm_impl_zdos): the
 * postmaster's, in a table at the main segment's start, for its children.
 */
#define ZDOS_DSM_SEGMENTS 8

typedef struct
{
	dsm_handle	handle;			/* 0: free */
	void	   *address;
	Size		size;
} ZdosDsm;

StaticAssertDecl(ZDOS_DSM_SEGMENTS * sizeof(ZdosDsm) <= ZDOS_DSM_TABLE,
				 "ZDOS_DSM_TABLE too small");

static ZdosDsm *
zdos_dsm_table(void)
{
	if (UsedShmemSegAddr == NULL)
		return NULL;
	return (ZdosDsm *) ((char *) UsedShmemSegAddr + MAXALIGN(sizeof(PGShmemHeader)));
}

bool
zdos_dsm_register(dsm_handle handle, void *address, Size size)
{
	ZdosDsm    *t = zdos_dsm_table();

	if (t == NULL)
		return false;
	for (int i = 0; i < ZDOS_DSM_SEGMENTS; i++)
	{
		if (t[i].handle == 0)
		{
			t[i].address = address;
			t[i].size = size;
			pg_write_barrier();
			t[i].handle = handle;
			return true;
		}
	}
	return false;
}

bool
zdos_dsm_find(dsm_handle handle, void **address, Size *size)
{
	ZdosDsm    *t = zdos_dsm_table();

	if (t == NULL || handle == 0)
		return false;
	for (int i = 0; i < ZDOS_DSM_SEGMENTS; i++)
	{
		if (t[i].handle == handle)
		{
			pg_read_barrier();
			*address = t[i].address;
			*size = t[i].size;
			return true;
		}
	}
	return false;
}

void
zdos_dsm_forget(dsm_handle handle)
{
	ZdosDsm    *t = zdos_dsm_table();

	for (int i = 0; t != NULL && i < ZDOS_DSM_SEGMENTS; i++)
		if (t[i].handle == handle)
			t[i].handle = 0;
}
