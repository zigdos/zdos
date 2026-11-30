#pragma once
#pragma GCC system_header
#ifndef _ZDOS_SYS_IOCTL_H_
#define _ZDOS_SYS_IOCTL_H_

#ifdef __cplusplus
extern "C" {
#endif

/* TIOCGWINSZ: the screen's size in characters; FIONREAD: bytes of a key
   already read but not yet taken (raw terminal input) */
#define TIOCGWINSZ 0x5413
#define FIONREAD 0x541B
/* A COM port's modem lines (TIOCM_*): get, set, set bits, clear bits */
#define TIOCMGET 0x5415
#define TIOCMBIS 0x5416
#define TIOCMBIC 0x5417
#define TIOCMSET 0x5418
#define TIOCM_DTR 0x002
#define TIOCM_RTS 0x004
#define TIOCM_CTS 0x020
#define TIOCM_CAR 0x040
#define TIOCM_CD TIOCM_CAR
#define TIOCM_RNG 0x080
#define TIOCM_RI TIOCM_RNG
#define TIOCM_DSR 0x100

struct winsize {
    unsigned short ws_row;
    unsigned short ws_col;
    unsigned short ws_xpixel;
    unsigned short ws_ypixel;
};

int ioctl(int fd, unsigned long request, ...);

#ifdef __cplusplus
}
#endif

#endif
