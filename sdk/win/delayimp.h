/* <delayimp.h>: MSVC's delay-loaded DLLs (loaded on first use). ZDOS
   programs load their libraries at start: the records, the hooks'
   names; nothing calls them */
#pragma once
#pragma GCC system_header
#include "windows.h"
#ifdef __cplusplus
extern "C" {
#endif
typedef struct DelayLoadProc { BOOL fImportByName; union { LPCSTR szProcName; DWORD dwOrdinal; }; } DelayLoadProc;
typedef struct DelayLoadInfo {
    DWORD cb;
    const void *pidd;
    FARPROC *ppfn;
    LPCSTR szDll;
    DelayLoadProc dlp;
    HMODULE hmodCur;
    FARPROC pfnCur;
    DWORD dwLastError;
} DelayLoadInfo, *PDelayLoadInfo;
typedef enum { dliStartProcessing, dliNoteStartProcessing = dliStartProcessing, dliNotePreLoadLibrary, dliNotePreGetProcAddress, dliFailLoadLib, dliFailGetProc, dliNoteEndProcessing } dliNotification;
typedef FARPROC(WINAPI *PfnDliHook)(unsigned, PDelayLoadInfo);
#define VcppException(sev, err) ((sev) | (FACILITY_VISUALCPP << 16) | err)
#define FACILITY_VISUALCPP 0x6D
/* every library loads at start here: nothing delayed to load */
static inline HRESULT WINAPI __HrLoadAllImportsForDll(LPCSTR dll) { (void)dll; return S_OK; }
#ifdef __cplusplus
}
#endif
