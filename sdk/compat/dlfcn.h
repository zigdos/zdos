#pragma once
#pragma GCC system_header
#ifndef _ZDOS_DLFCN_H_
#define _ZDOS_DLFCN_H_

#ifdef __cplusplus
extern "C" {
#endif

/* dlopen("zlib") or ("ZLIB.ZDL"): a library by name, as import stubs load
   them; a path or a longer name: the library at that path. The handle is its
   export table; dlsym finds a slot by its name. Libraries stay until the
   program ends (dlclose does nothing). dlopen(NULL) gives the program
   itself: dlsym on it or on RTLD_DEFAULT looks in the tables the program
   registered (statically linked functions found by name, as sdl12-compat
   finds SDL2's), then in the libraries opened:

       static const zdos_dlsym_entry sdl2[] = {
           ZDOS_DLSYM(SDL_Init), ZDOS_DLSYM(SDL_Quit), {NULL, NULL}};
       __attribute__((constructor)) static void sdl2_table(void) {
           zdos_dlsym_register(sdl2);
       }

   Up to 16 tables, searched from the last registered; RTLD_NEXT finds
   nothing. (zdos_unix.c) */
#define RTLD_LAZY 1
#define RTLD_NOW 2
#define RTLD_GLOBAL 0x100
#define RTLD_LOCAL 0
#define RTLD_DEFAULT ((void *)0)
#define RTLD_NEXT ((void *)-1)

void *dlopen(const char *file, int mode);
void *dlsym(void *handle, const char *name);
int dlclose(void *handle);
char *dlerror(void);
/* 0: no symbol tables to find addr in */
typedef struct {
    const char *dli_fname;
    void *dli_fbase;
    const char *dli_sname;
    void *dli_saddr;
} Dl_info;
int dladdr(const void *addr, Dl_info *info);

/* zdos: a table of names and addresses, ended by {NULL, NULL};
   it must stay (static). 0, or -1 when 16 are registered already. */
typedef struct {
    const char *name;
    void *address;
} zdos_dlsym_entry;
#define ZDOS_DLSYM(f) {#f, (void *)&(f)}
int zdos_dlsym_register(const zdos_dlsym_entry *table);

#ifdef __cplusplus
}
#endif
#endif
