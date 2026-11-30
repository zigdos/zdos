/* <pathcch.h>: the newer path functions (Windows 8's PathCch*): the
   output's size given, an HRESULT back (S_OK; E_INVALIDARG;
   HRESULT_FROM_WIN32(ERROR_INSUFFICIENT_BUFFER) when it doesn't fit).
   Inline, on SHLWAPI's Path* (paths up to MAX_PATH there). */
#pragma once
#pragma GCC system_header
#include "windows.h"
#include "shlwapi.h"
#ifndef RC_INVOKED
#include <string.h>
#endif
#ifdef __cplusplus
extern "C" {
#endif
#define PATHCCH_MAX_CCH 0x8000
#define PATHCCH_NONE 0x00000000
#define PATHCCH_ALLOW_LONG_PATHS 0x00000001
#define PATHCCH_FORCE_ENABLE_LONG_NAME_PROCESS 0x00000002
#define PATHCCH_FORCE_DISABLE_LONG_NAME_PROCESS 0x00000004
#define PATHCCH_DO_NOT_NORMALIZE_SEGMENTS 0x00000008
#define PATHCCH_ENSURE_IS_EXTENDED_LENGTH_PATH 0x00000010
#define PATHCCH_ENSURE_TRAILING_SLASH 0x00000020
#define ZDOS_PATHCCH_SMALL HRESULT_FROM_WIN32(122) /* ERROR_INSUFFICIENT_BUFFER */

/* t (a result) into out of cch */
static inline HRESULT zdos_pathcch_out(PWSTR out, size_t cch, PCWSTR t) {
    size_t n = wcslen(t);
    if (n + 1 > cch) { if (cch) out[0] = 0; return ZDOS_PATHCCH_SMALL; }
    memmove(out, t, (n + 1) * sizeof(WCHAR));
    return S_OK;
}

/* the path in a work buffer, op on it, the result out */
#define ZDOS_PATHCCH_INPLACE(op)                                           \
    WCHAR work[MAX_PATH];                                                  \
    if (!path || cch == 0 || cch > PATHCCH_MAX_CCH) return E_INVALIDARG;   \
    if (wcslen(path) >= MAX_PATH) return ZDOS_PATHCCH_SMALL;               \
    wcscpy(work, path);                                                    \
    op;                                                                    \
    return zdos_pathcch_out(path, cch, work);

static inline HRESULT PathCchCombineEx(PWSTR out, size_t cch, PCWSTR a, PCWSTR b, ULONG flags) {
    WCHAR work[MAX_PATH];
    (void)flags;
    if (!out || cch == 0 || cch > PATHCCH_MAX_CCH) return E_INVALIDARG;
    if (!PathCombineW(work, a, b)) { out[0] = 0; return E_INVALIDARG; }
    return zdos_pathcch_out(out, cch, work);
}
static inline HRESULT PathCchCombine(PWSTR out, size_t cch, PCWSTR a, PCWSTR b) { return PathCchCombineEx(out, cch, a, b, 0); }
static inline HRESULT PathCchAppendEx(PWSTR path, size_t cch, PCWSTR more, ULONG flags) {
    WCHAR copy[MAX_PATH];
    if (!path || wcslen(path) >= MAX_PATH) return E_INVALIDARG;
    wcscpy(copy, path);
    return PathCchCombineEx(path, cch, copy, more, flags);
}
static inline HRESULT PathCchAppend(PWSTR path, size_t cch, PCWSTR more) { return PathCchAppendEx(path, cch, more, 0); }
static inline HRESULT PathCchCanonicalizeEx(PWSTR out, size_t cch, PCWSTR in, ULONG flags) {
    WCHAR work[MAX_PATH];
    (void)flags;
    if (!out || !in || cch == 0 || cch > PATHCCH_MAX_CCH) return E_INVALIDARG;
    if (!PathCanonicalizeW(work, in)) return E_INVALIDARG;
    return zdos_pathcch_out(out, cch, work);
}
static inline HRESULT PathCchCanonicalize(PWSTR out, size_t cch, PCWSTR in) { return PathCchCanonicalizeEx(out, cch, in, 0); }
/* S_OK: one added; S_FALSE: one was there */
static inline HRESULT PathCchAddBackslashEx(PWSTR path, size_t cch, PWSTR *end, size_t *left) {
    if (!path || cch == 0 || cch > PATHCCH_MAX_CCH) return E_INVALIDARG;
    size_t n = wcslen(path);
    HRESULT hr = S_FALSE;
    if (n == 0 || path[n - 1] != L'\\') {
        if (n + 2 > cch) return ZDOS_PATHCCH_SMALL;
        path[n++] = L'\\';
        path[n] = 0;
        hr = S_OK;
    }
    if (end) *end = path + n;
    if (left) *left = cch - n;
    return hr;
}
static inline HRESULT PathCchAddBackslash(PWSTR path, size_t cch) { return PathCchAddBackslashEx(path, cch, 0, 0); }
/* S_OK: one removed; S_FALSE: none (a root's stays) */
static inline HRESULT PathCchRemoveBackslashEx(PWSTR path, size_t cch, PWSTR *end, size_t *left) {
    if (!path || cch == 0 || cch > PATHCCH_MAX_CCH) return E_INVALIDARG;
    size_t n = wcslen(path);
    HRESULT hr = S_FALSE;
    if (n > 0 && path[n - 1] == L'\\' && !PathIsRootW(path)) { path[--n] = 0; hr = S_OK; }
    if (end) *end = path + n;
    if (left) *left = cch - n;
    return hr;
}
static inline HRESULT PathCchRemoveBackslash(PWSTR path, size_t cch) { return PathCchRemoveBackslashEx(path, cch, 0, 0); }
/* S_OK: removed; S_FALSE: nothing to remove */
static inline HRESULT PathCchRemoveFileSpec(PWSTR path, size_t cch) {
    if (!path || cch == 0 || cch > PATHCCH_MAX_CCH) return E_INVALIDARG;
    return PathRemoveFileSpecW(path) ? S_OK : S_FALSE;
}
static inline HRESULT PathCchStripToRoot(PWSTR path, size_t cch) {
    if (!path || cch == 0 || cch > PATHCCH_MAX_CCH) return E_INVALIDARG;
    size_t n = wcslen(path);
    if (!PathStripToRootW(path)) return E_INVALIDARG;
    return wcslen(path) != n ? S_OK : S_FALSE;
}
static inline HRESULT PathCchRemoveExtension(PWSTR path, size_t cch) {
    if (!path || cch == 0 || cch > PATHCCH_MAX_CCH) return E_INVALIDARG;
    size_t n = wcslen(path);
    PathRemoveExtensionW(path);
    return wcslen(path) != n ? S_OK : S_FALSE;
}
static inline HRESULT PathCchAddExtension(PWSTR path, size_t cch, PCWSTR ext) {
    if (!ext) return E_INVALIDARG;
    if (*PathFindExtensionW(path)) return S_FALSE; /* one already */
    ZDOS_PATHCCH_INPLACE(if (!PathAddExtensionW(work, ext)) return E_INVALIDARG)
}
static inline HRESULT PathCchRenameExtension(PWSTR path, size_t cch, PCWSTR ext) {
    if (!ext) return E_INVALIDARG;
    ZDOS_PATHCCH_INPLACE(if (!PathRenameExtensionW(work, ext)) return E_INVALIDARG)
}
/* the extension's '.' (or the end), in path's first cch */
static inline HRESULT PathCchFindExtension(PCWSTR path, size_t cch, PCWSTR *ext) {
    if (!ext) return E_INVALIDARG;
    *ext = 0;
    if (!path || cch == 0 || cch > PATHCCH_MAX_CCH || wcsnlen(path, cch) == cch) return E_INVALIDARG;
    *ext = PathFindExtensionW(path);
    return S_OK;
}
static inline BOOL PathCchIsRoot(PCWSTR path) { return path && *path && PathIsRootW(path); }
static inline HRESULT PathCchSkipRoot(PCWSTR path, PCWSTR *rest) {
    if (!path || !rest) return E_INVALIDARG;
    *rest = PathSkipRootW(path);
    return *rest ? S_OK : E_INVALIDARG;
}
/* \\?\ off; S_FALSE: there was none */
static inline HRESULT PathCchStripPrefix(PWSTR path, size_t cch) {
    if (!path || cch == 0 || cch > PATHCCH_MAX_CCH) return E_INVALIDARG;
    if (wcsncmp(path, L"\\\\?\\UNC\\", 8) == 0) { memmove(path + 2, path + 8, (wcslen(path + 8) + 1) * sizeof(WCHAR)); return S_OK; }
    if (wcsncmp(path, L"\\\\?\\", 4) == 0 && path[4] && path[5] == L':') { memmove(path, path + 4, (wcslen(path + 4) + 1) * sizeof(WCHAR)); return S_OK; }
    return S_FALSE;
}
/* the result in new memory (LocalFree) */
static inline HRESULT PathAllocCombine(PCWSTR a, PCWSTR b, ULONG flags, PWSTR *out) {
    WCHAR work[MAX_PATH];
    if (!out) return E_INVALIDARG;
    *out = 0;
    HRESULT hr = PathCchCombineEx(work, MAX_PATH, a, b, flags);
    if (FAILED(hr)) return hr;
    size_t n = (wcslen(work) + 1) * sizeof(WCHAR);
    *out = (PWSTR)LocalAlloc(LMEM_FIXED, n);
    if (!*out) return E_OUTOFMEMORY;
    memcpy(*out, work, n);
    return S_OK;
}
static inline HRESULT PathAllocCanonicalize(PCWSTR in, ULONG flags, PWSTR *out) {
    WCHAR work[MAX_PATH];
    if (!out) return E_INVALIDARG;
    *out = 0;
    HRESULT hr = PathCchCanonicalizeEx(work, MAX_PATH, in, flags);
    if (FAILED(hr)) return hr;
    size_t n = (wcslen(work) + 1) * sizeof(WCHAR);
    *out = (PWSTR)LocalAlloc(LMEM_FIXED, n);
    if (!*out) return E_OUTOFMEMORY;
    memcpy(*out, work, n);
    return S_OK;
}
#undef ZDOS_PATHCCH_INPLACE
#ifdef __cplusplus
}
#endif
