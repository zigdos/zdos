// Included first in every source
#pragma once
#define _stdcall __stdcall
#define sethostname winsock_sethostname
#include <winsock2.h>
#include <ws2tcpip.h>
#undef gethostname
#undef sethostname
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <unistd.h>
#include <objbase.h>
#undef far
#undef near

#define FIELD_OFFSET(type, field) ((LONG)offsetof(type, field))
#define CreateFileMapping CreateFileMappingA
#define NI_DGRAM 0x10
#define ERROR_INVALID_OPERATION 4317
#define _popen popen
#define _pclose pclose
#define BEGIN_INTERFACE
#define END_INTERFACE
typedef char *HPSTR;
#define BFFM_SETSTATUSTEXTA (WM_USER + 100)
#define BFFM_SETSELECTIONA (WM_USER + 102)
#define BFFM_SETSTATUSTEXT BFFM_SETSTATUSTEXTA
#define BFFM_SETSELECTION BFFM_SETSELECTIONA

struct ip_mreq { struct in_addr imr_multiaddr, imr_interface; };
struct ipv6_mreq { struct in6_addr ipv6mr_multiaddr; unsigned ipv6mr_interface; };
#define IP_ADD_MEMBERSHIP 12
#define IPV6_JOIN_GROUP 12

#define ERROR_BAD_EXE_FORMAT 193
#define ERROR_DC_NOT_FOUND 1425
#define ERROR_INVALID_PIXEL_FORMAT 2000
#define WGL_SWAP_MAIN_PLANE 1
#define CALG_MD4 0x8002

#define SPI_GETMOUSE 3
#define SPI_SETMOUSE 4
#define RIDEV_NOHOTKEYS 0x200
#define RIDEV_APPKEYS 0x400
#define MOUSE_MOVE_ABSOLUTE 1
#define RI_MOUSE_BUTTON_1_DOWN 0x001
#define RI_MOUSE_BUTTON_1_UP 0x002
#define RI_MOUSE_BUTTON_2_DOWN 0x004
#define RI_MOUSE_BUTTON_2_UP 0x008
#define RI_MOUSE_BUTTON_3_DOWN 0x010
#define RI_MOUSE_BUTTON_3_UP 0x020
#define RI_MOUSE_BUTTON_4_DOWN 0x040
#define RI_MOUSE_BUTTON_4_UP 0x080
#define RI_MOUSE_BUTTON_5_DOWN 0x100
#define RI_MOUSE_BUTTON_5_UP 0x200
#ifndef VK_SNAPSHOT
#define VK_SNAPSHOT 0x2C
#endif
#define LLKHF_ALTDOWN 0x20
typedef struct {
    DWORD vkCode, scanCode, flags, time;
    ULONG_PTR dwExtraInfo;
} KBDLLHOOKSTRUCT;

#define _mkdir(path) mkdir(path, 0755)
static inline char *_mktemp(char *name) { return (char *)0; }
struct _stat { struct timespec st_mtim; };
int _stat(const char *path, struct _stat *s);
int _wstat(const wchar_t *path, struct _stat *s);

// fragstats.c has a type of this name
#ifdef FRAGSTATS
#define stat frag_stat
#endif

#define VREFRESH 116
#define SC_SCREENSAVE 0xF140
#define SC_MONITORPOWER 0xF170
#define GET_SC_WPARAM(w) ((int)(w) & 0xFFF0)
#define ERROR_DEVICE_NOT_CONNECTED 1167
#define ERROR_DEVICE_NOT_AVAILABLE 4319
#define TOUCHEVENTF_DOWN 2
#define TOUCHEVENTF_UP 4
#define TOUCHINPUTMASKF_CONTACTAREA 4
#define APPCOMMAND_BROWSER_STOP 4
#define APPCOMMAND_BROWSER_FAVORITES 6
#define APPCOMMAND_VOLUME_MUTE 8
#define APPCOMMAND_VOLUME_DOWN 9
#define APPCOMMAND_VOLUME_UP 10
#define APPCOMMAND_MEDIA_NEXTTRACK 11
#define APPCOMMAND_MEDIA_PREVIOUSTRACK 12
#define APPCOMMAND_MEDIA_STOP 13
#define APPCOMMAND_MEDIA_PLAY_PAUSE 14
