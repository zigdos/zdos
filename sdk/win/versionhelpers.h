/* <versionhelpers.h>: is this Windows that version or later? By
   GetVersionExW (ZDOS answers as Windows 10). Inline, as Windows'. */
#pragma once
#pragma GCC system_header
#include "windows.h"
#ifndef RC_INVOKED
#include <string.h>
#endif
static inline BOOL IsWindowsVersionOrGreater(WORD major, WORD minor, WORD sp) {
    OSVERSIONINFOEXW v;
    memset(&v, 0, sizeof v);
    v.dwOSVersionInfoSize = sizeof v;
    if (!GetVersionExW((LPOSVERSIONINFOW)&v)) return FALSE;
    if (v.dwMajorVersion != major) return v.dwMajorVersion > major;
    if (v.dwMinorVersion != minor) return v.dwMinorVersion > minor;
    return v.wServicePackMajor >= sp;
}
static inline BOOL IsWindowsXPOrGreater(void) { return IsWindowsVersionOrGreater(5, 1, 0); }
static inline BOOL IsWindowsXPSP1OrGreater(void) { return IsWindowsVersionOrGreater(5, 1, 1); }
static inline BOOL IsWindowsXPSP2OrGreater(void) { return IsWindowsVersionOrGreater(5, 1, 2); }
static inline BOOL IsWindowsXPSP3OrGreater(void) { return IsWindowsVersionOrGreater(5, 1, 3); }
static inline BOOL IsWindowsVistaOrGreater(void) { return IsWindowsVersionOrGreater(6, 0, 0); }
static inline BOOL IsWindowsVistaSP1OrGreater(void) { return IsWindowsVersionOrGreater(6, 0, 1); }
static inline BOOL IsWindowsVistaSP2OrGreater(void) { return IsWindowsVersionOrGreater(6, 0, 2); }
static inline BOOL IsWindows7OrGreater(void) { return IsWindowsVersionOrGreater(6, 1, 0); }
static inline BOOL IsWindows7SP1OrGreater(void) { return IsWindowsVersionOrGreater(6, 1, 1); }
static inline BOOL IsWindows8OrGreater(void) { return IsWindowsVersionOrGreater(6, 2, 0); }
static inline BOOL IsWindows8Point1OrGreater(void) { return IsWindowsVersionOrGreater(6, 3, 0); }
static inline BOOL IsWindowsThresholdOrGreater(void) { return IsWindowsVersionOrGreater(10, 0, 0); }
static inline BOOL IsWindows10OrGreater(void) { return IsWindowsVersionOrGreater(10, 0, 0); }
static inline BOOL IsWindowsServer(void) { return FALSE; }
