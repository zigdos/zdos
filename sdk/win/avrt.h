/* <avrt.h>: multimedia threads (KERNEL.ZDL: answered, priorities
   are hints in ZDOS) */
#pragma once
#pragma GCC system_header
#include "windows.h"
typedef enum _AVRT_PRIORITY {
    AVRT_PRIORITY_VERYLOW = -2,
    AVRT_PRIORITY_LOW,
    AVRT_PRIORITY_NORMAL,
    AVRT_PRIORITY_HIGH,
    AVRT_PRIORITY_CRITICAL
} AVRT_PRIORITY,
    *PAVRT_PRIORITY;
HANDLE WINAPI AvSetMmThreadCharacteristicsA(LPCSTR, LPDWORD);
HANDLE WINAPI AvSetMmThreadCharacteristicsW(LPCWSTR, LPDWORD);
BOOL WINAPI AvRevertMmThreadCharacteristics(HANDLE);
BOOL WINAPI AvSetMmThreadPriority(HANDLE, AVRT_PRIORITY);
BOOL WINAPI AvQuerySystemResponsiveness(HANDLE, PULONG);
#ifdef UNICODE
#define AvSetMmThreadCharacteristics AvSetMmThreadCharacteristicsW
#else
#define AvSetMmThreadCharacteristics AvSetMmThreadCharacteristicsA
#endif
