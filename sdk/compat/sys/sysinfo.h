#pragma once
#pragma GCC system_header
#ifndef _ZDOS_SYS_SYSINFO_H_
#define _ZDOS_SYS_SYSINFO_H_

#ifdef __cplusplus
extern "C" {
#endif

/* Memory and uptime as ZDOS tells them; no load, swap or process count */
struct sysinfo {
    long uptime;
    unsigned long loads[3];
    unsigned long totalram;
    unsigned long freeram;
    unsigned long sharedram;
    unsigned long bufferram;
    unsigned long totalswap;
    unsigned long freeswap;
    unsigned short procs;
    unsigned long totalhigh;
    unsigned long freehigh;
    unsigned int mem_unit;
};
int sysinfo(struct sysinfo *info);
int get_nprocs(void);
int get_nprocs_conf(void);
long get_phys_pages(void);
long get_avphys_pages(void);

#ifdef __cplusplus
}
#endif
#endif
