#pragma once
#pragma GCC system_header
#ifndef _ZDOS_SYS_PERSONALITY_H_
#define _ZDOS_SYS_PERSONALITY_H_

#ifdef __cplusplus
extern "C" {
#endif

/* One: PER_LINUX (0xffffffff asks); any other fails with EINVAL */
#define PER_LINUX 0x0000
#define ADDR_NO_RANDOMIZE 0x0040000
int personality(unsigned long persona);

#ifdef __cplusplus
}
#endif
#endif
