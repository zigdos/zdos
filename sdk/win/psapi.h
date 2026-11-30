/* <psapi.h>: KERNEL.ZDL's K32 functions: this process's modules and
   memory, the system's numbers */
#pragma once
#pragma GCC system_header
#include "windows.h"
typedef struct _PROCESS_MEMORY_COUNTERS {
    DWORD cb, PageFaultCount;
    SIZE_T PeakWorkingSetSize, WorkingSetSize, QuotaPeakPagedPoolUsage, QuotaPagedPoolUsage;
    SIZE_T QuotaPeakNonPagedPoolUsage, QuotaNonPagedPoolUsage, PagefileUsage, PeakPagefileUsage;
} PROCESS_MEMORY_COUNTERS, *PPROCESS_MEMORY_COUNTERS;
#define GetProcessMemoryInfo(p, c, n) K32GetProcessMemoryInfo((p), (c), (n))
#ifdef __cplusplus
extern "C" {
#endif
typedef struct _MODULEINFO { LPVOID lpBaseOfDll; DWORD SizeOfImage; LPVOID EntryPoint; } MODULEINFO, *LPMODULEINFO;
typedef struct _PERFORMANCE_INFORMATION {
    DWORD cb;
    SIZE_T CommitTotal, CommitLimit, CommitPeak, PhysicalTotal, PhysicalAvailable, SystemCache;
    SIZE_T KernelTotal, KernelPaged, KernelNonpaged, PageSize;
    DWORD HandleCount, ProcessCount, ThreadCount;
} PERFORMANCE_INFORMATION, *PPERFORMANCE_INFORMATION;
typedef struct _PSAPI_WORKING_SET_EX_INFORMATION { PVOID VirtualAddress; ULONG_PTR VirtualAttributes; } PSAPI_WORKING_SET_EX_INFORMATION, *PPSAPI_WORKING_SET_EX_INFORMATION;
BOOL WINAPI K32EnumProcessModules(HANDLE, HMODULE *, DWORD, LPDWORD);
BOOL WINAPI K32GetModuleInformation(HANDLE, HMODULE, LPMODULEINFO, DWORD);
DWORD WINAPI K32GetModuleFileNameExW(HANDLE, HMODULE, LPWSTR, DWORD);
DWORD WINAPI K32GetModuleBaseNameW(HANDLE, HMODULE, LPWSTR, DWORD);
DWORD WINAPI K32GetMappedFileNameW(HANDLE, LPVOID, LPWSTR, DWORD);
BOOL WINAPI K32QueryWorkingSetEx(HANDLE, PVOID, DWORD);
BOOL WINAPI K32GetPerformanceInfo(PPERFORMANCE_INFORMATION, DWORD);
#define EnumProcessModules K32EnumProcessModules
#define GetModuleInformation K32GetModuleInformation
#define GetModuleFileNameExW K32GetModuleFileNameExW
#define GetModuleBaseNameW K32GetModuleBaseNameW
#define GetMappedFileNameW K32GetMappedFileNameW
#define QueryWorkingSetEx K32QueryWorkingSetEx
#define GetPerformanceInfo K32GetPerformanceInfo
#ifdef UNICODE
#define GetModuleFileNameEx GetModuleFileNameExW
#define GetModuleBaseName GetModuleBaseNameW
#define GetMappedFileName GetMappedFileNameW
#endif
#ifdef __cplusplus
}
#endif
