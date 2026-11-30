/* <muiload.h>: a program's language resources (MUI files beside it).
   Not loaded on ZDOS (resources of PE files): none found, the program
   keeps its own (built-in) resources */
#pragma once
#pragma GCC system_header
#include "windows.h"
#define MUI_LANGUAGE_ID 0x4
#define MUI_LANGUAGE_NAME 0x8
static inline HINSTANCE LoadMUILibraryW(LPCWSTR path, DWORD flags, LANGID lang) {
    (void)path; (void)flags; (void)lang;
    SetLastError(2); /* ERROR_FILE_NOT_FOUND */
    return NULL;
}
static inline HINSTANCE LoadMUILibraryA(LPCSTR path, DWORD flags, LANGID lang) {
    (void)path; (void)flags; (void)lang;
    SetLastError(2);
    return NULL;
}
static inline BOOL FreeMUILibrary(HMODULE m) { (void)m; return TRUE; }
#ifdef UNICODE
#define LoadMUILibrary LoadMUILibraryW
#else
#define LoadMUILibrary LoadMUILibraryA
#endif
