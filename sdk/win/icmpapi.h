/* <icmpapi.h>: ICMP echo (IPHLPAPI, in WS2.ZDL): ZDOS's ping,
   IPv4, waited for (an Event or APC: ERROR_NOT_SUPPORTED); the
   data sent is ZDOS's own, echoed back. No IPv6:
   Icmp6CreateFile INVALID_HANDLE_VALUE. */
#pragma once
#pragma GCC system_header
#include "windows.h"
#include "ipexport.h"
#ifdef __cplusplus
extern "C" {
#endif
HANDLE WINAPI IcmpCreateFile(void);
HANDLE WINAPI Icmp6CreateFile(void);
BOOL WINAPI IcmpCloseHandle(HANDLE);
DWORD WINAPI IcmpSendEcho(HANDLE, IPAddr, LPVOID, WORD, PIP_OPTION_INFORMATION, LPVOID, DWORD, DWORD);
#ifdef PIO_APC_ROUTINE_DEFINED
DWORD WINAPI IcmpSendEcho2(HANDLE, HANDLE, PIO_APC_ROUTINE, PVOID, IPAddr, LPVOID, WORD, PIP_OPTION_INFORMATION, LPVOID, DWORD, DWORD);
#else
DWORD WINAPI IcmpSendEcho2(HANDLE, HANDLE, FARPROC, PVOID, IPAddr, LPVOID, WORD, PIP_OPTION_INFORMATION, LPVOID, DWORD, DWORD);
#endif
#ifdef __cplusplus
}
#endif
