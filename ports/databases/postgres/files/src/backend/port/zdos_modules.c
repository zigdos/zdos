/*-------------------------------------------------------------------------
 *
 * zdos_modules.c
 *	  ZDOS loads no libraries: the modules (plpgsql, the conversions ...)
 *	  are linked into postgres, with a table of their functions by name
 *	  that the build makes; dfmgr.c finds them here.
 *
 * src/backend/port/zdos_modules.c
 *
 *-------------------------------------------------------------------------
 */
#include "postgres.h"

typedef struct
{
	const char *name;
	void	   *address;
} ZdosModuleSym;

typedef struct
{
	const char *module;			/* plpgsql */
	const ZdosModuleSym *syms;	/* ends with a NULL name */
} ZdosModule;

/* Without the build's table (zdos_builtin.c): none */
__attribute__((weak)) const ZdosModule zdos_module_table[] = {{NULL, NULL}};

extern void *zdos_module_open(const char *path);
extern void *zdos_module_sym(void *module, const char *name);

/* The module that path names ($libdir/plpgsql.so, plpgsql), or NULL */
void *
zdos_module_open(const char *path)
{
	const char *base = path;
	size_t		len;

	for (const char *p = path; *p; p++)
		if (*p == '/' || *p == '\\' || *p == ':')
			base = p + 1;
	len = strlen(base);
	if (len > strlen(DLSUFFIX) && strcmp(base + len - strlen(DLSUFFIX), DLSUFFIX) == 0)
		len -= strlen(DLSUFFIX);
	for (const ZdosModule *m = zdos_module_table; m->module != NULL; m++)
		if (strlen(m->module) == len && strncmp(m->module, base, len) == 0)
			return (void *) m;
	return NULL;
}

void *
zdos_module_sym(void *module, const char *name)
{
	const ZdosModule *m = module;

	for (const ZdosModuleSym *s = m->syms; s->name != NULL; s++)
		if (strcmp(s->name, name) == 0)
			return s->address;
	return NULL;
}
