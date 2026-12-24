/* ZDLCELL.ZDL, the ZDL suite's second library: ZDLLIB.ZDL's data
   through its GOT alone (-fno-direct-access-external-data), as Rust
   reaches data, filled from data cells (zdos-stubs --cells) */
extern int zl_counter;
extern const char zl_names[];

int *zc_counter(void) {
    return &zl_counter;
}

const char *zc_names(void) {
    return zl_names;
}

#define ZDOS_EXPORTS "zdlcell.def"
#include "zdos_exports.h"
