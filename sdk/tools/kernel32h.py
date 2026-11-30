#!/usr/bin/env python3
"""Write sdk/src/zdos_kernel32.h, KERNEL.ZDL's C prototypes, from the
table in apps/zdos/win32/kernel_api.zig (Zig types as Windows' C
types; OVERRIDES where Windows' own differ, as LARGE_INTEGER)."""

from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[2]
API = ROOT / "apps/zdos/win32/kernel_api.zig"
OUT = ROOT / "sdk/src/zdos_kernel32.h"

SCALARS = {
    "D": "DWORD", "B": "BOOL", "H": "HANDLE", "CW": "LPCWSTR", "PW": "LPWSTR",
    "CA": "LPCSTR", "PA": "LPSTR", "PV": "LPVOID", "UINT": "UINT", "LONG": "LONG",
    "WORD": "WORD", "ATOM": "ATOM", "i32": "int", "u32": "ULONG", "u8": "BOOLEAN",
    "u16": "WORD", "usize": "SIZE_T", "i64": "LONGLONG", "u64": "ULONGLONG",
    "void": "VOID", "noreturn": "DECLSPEC_NORETURN VOID",
}
POINTERS = {
    "D": "LPDWORD", "H": "PHANDLE", "B": "LPBOOL", "LONG": "PLONG", "i32": "PLONG",
    "i64": "PLARGE_INTEGER", "u64": "PULARGE_INTEGER", "usize": "PSIZE_T", "WORD": "LPWORD",
    "PV": "LPVOID *",
}
CALLBACKS = {
    "THREAD_START": "LPTHREAD_START_ROUTINE", "COPY_PROGRESS": "LPPROGRESS_ROUTINE",
    "INIT_ONCE_FN": "PINIT_ONCE_FN", "CTRL_HANDLER": "PHANDLER_ROUTINE",
    "TOP_FILTER": "LPTOP_LEVEL_EXCEPTION_FILTER", "FLS_CALLBACK": "PFLS_CALLBACK_FUNCTION",
    "LOCALE_ENUM": "LOCALE_ENUMPROCW",
}
# The Zig records' C names (pointers to them: X *, const X *)
RECORDS = {
    "OSVERSIONINFOEXW": "OSVERSIONINFOW", "OSVERSIONINFOEXA": "OSVERSIONINFOA",
}

# Windows' own prototypes where they differ from the mapping
OVERRIDES = {
    "SetFilePointerEx": "BOOL WINAPI SetFilePointerEx(HANDLE, LARGE_INTEGER, PLARGE_INTEGER, DWORD)",
    "GetFileAttributesExW": "BOOL WINAPI GetFileAttributesExW(LPCWSTR, GET_FILEEX_INFO_LEVELS, LPVOID)",
    "FindFirstFileExW": "HANDLE WINAPI FindFirstFileExW(LPCWSTR, FINDEX_INFO_LEVELS, LPVOID, FINDEX_SEARCH_OPS, LPVOID, DWORD)",
    "FindFirstStreamW": "HANDLE WINAPI FindFirstStreamW(LPCWSTR, STREAM_INFO_LEVELS, LPVOID, DWORD)",
    "HeapQueryInformation": "BOOL WINAPI HeapQueryInformation(HANDLE, HEAP_INFORMATION_CLASS, PVOID, SIZE_T, PSIZE_T)",
    "HeapSetInformation": "BOOL WINAPI HeapSetInformation(HANDLE, HEAP_INFORMATION_CLASS, PVOID, SIZE_T)",
    "GetProcessAffinityMask": "BOOL WINAPI GetProcessAffinityMask(HANDLE, PDWORD_PTR, PDWORD_PTR)",
    "SetThreadAffinityMask": "DWORD_PTR WINAPI SetThreadAffinityMask(HANDLE, DWORD_PTR)",
    "SetProcessAffinityMask": "BOOL WINAPI SetProcessAffinityMask(HANDLE, DWORD_PTR)",
    "FormatMessageW": "DWORD WINAPI FormatMessageW(DWORD, LPCVOID, DWORD, DWORD, LPWSTR, DWORD, va_list *)",
    "FormatMessageA": "DWORD WINAPI FormatMessageA(DWORD, LPCVOID, DWORD, DWORD, LPSTR, DWORD, va_list *)",
    "RaiseException": "VOID WINAPI RaiseException(DWORD, DWORD, DWORD, const ULONG_PTR *)",
    "UnhandledExceptionFilter": "LONG WINAPI UnhandledExceptionFilter(PVOID)",
    "GetModuleHandleW": "HMODULE WINAPI GetModuleHandleW(LPCWSTR)",
    "GetModuleHandleA": "HMODULE WINAPI GetModuleHandleA(LPCSTR)",
    "GetModuleHandleExW": "BOOL WINAPI GetModuleHandleExW(DWORD, LPCWSTR, HMODULE *)",
    "GetModuleFileNameW": "DWORD WINAPI GetModuleFileNameW(HMODULE, LPWSTR, DWORD)",
    "GetModuleFileNameA": "DWORD WINAPI GetModuleFileNameA(HMODULE, LPSTR, DWORD)",
    "LoadLibraryW": "HMODULE WINAPI LoadLibraryW(LPCWSTR)",
    "LoadLibraryA": "HMODULE WINAPI LoadLibraryA(LPCSTR)",
    "LoadLibraryExW": "HMODULE WINAPI LoadLibraryExW(LPCWSTR, HANDLE, DWORD)",
    "LoadLibraryExA": "HMODULE WINAPI LoadLibraryExA(LPCSTR, HANDLE, DWORD)",
    "FreeLibrary": "BOOL WINAPI FreeLibrary(HMODULE)",
    "FreeLibraryAndExitThread": "DECLSPEC_NORETURN VOID WINAPI FreeLibraryAndExitThread(HMODULE, DWORD)",
    "GetProcAddress": "FARPROC WINAPI GetProcAddress(HMODULE, LPCSTR)",
    "DisableThreadLibraryCalls": "BOOL WINAPI DisableThreadLibraryCalls(HMODULE)",
    "GetConsoleWindow": "HWND WINAPI GetConsoleWindow(void)",
    "LocalAlloc": "HLOCAL WINAPI LocalAlloc(UINT, SIZE_T)",
    "LocalReAlloc": "HLOCAL WINAPI LocalReAlloc(HLOCAL, SIZE_T, UINT)",
    "LocalFree": "HLOCAL WINAPI LocalFree(HLOCAL)",
    "GlobalAlloc": "HGLOBAL WINAPI GlobalAlloc(UINT, SIZE_T)",
    "GlobalReAlloc": "HGLOBAL WINAPI GlobalReAlloc(HGLOBAL, SIZE_T, UINT)",
    "GlobalFree": "HGLOBAL WINAPI GlobalFree(HGLOBAL)",
    "MultiByteToWideChar": "int WINAPI MultiByteToWideChar(UINT, DWORD, LPCCH, int, LPWSTR, int)",
    "WideCharToMultiByte": "int WINAPI WideCharToMultiByte(UINT, DWORD, LPCWCH, int, LPSTR, int, LPCCH, LPBOOL)",
    "CompareStringW": "int WINAPI CompareStringW(LCID, DWORD, LPCWCH, int, LPCWCH, int)",
    "CompareStringOrdinal": "int WINAPI CompareStringOrdinal(LPCWCH, int, LPCWCH, int, BOOL)",
    "LCMapStringW": "int WINAPI LCMapStringW(LCID, DWORD, LPCWSTR, int, LPWSTR, int)",
    "LCMapStringEx": "int WINAPI LCMapStringEx(LPCWSTR, DWORD, LPCWSTR, int, LPWSTR, int, LPVOID, LPVOID, LPARAM)",
    "GetStringTypeW": "BOOL WINAPI GetStringTypeW(DWORD, LPCWCH, int, LPWORD)",
    "GetLocaleInfoW": "int WINAPI GetLocaleInfoW(LCID, LCTYPE, LPWSTR, int)",
    "GetLocaleInfoA": "int WINAPI GetLocaleInfoA(LCID, LCTYPE, LPSTR, int)",
    "GetEnvironmentStringsW": "LPWCH WINAPI GetEnvironmentStringsW(void)",
    "FreeEnvironmentStringsW": "BOOL WINAPI FreeEnvironmentStringsW(LPWCH)",
    "CreateProcessW": "BOOL WINAPI CreateProcessW(LPCWSTR, LPWSTR, LPSECURITY_ATTRIBUTES, LPSECURITY_ATTRIBUTES, BOOL, DWORD, LPVOID, LPCWSTR, LPSTARTUPINFOW, LPPROCESS_INFORMATION)",
    "CreateProcessA": "BOOL WINAPI CreateProcessA(LPCSTR, LPSTR, LPSECURITY_ATTRIBUTES, LPSECURITY_ATTRIBUTES, BOOL, DWORD, LPVOID, LPCSTR, LPSTARTUPINFOA, LPPROCESS_INFORMATION)",
    "GetDiskFreeSpaceExW": "BOOL WINAPI GetDiskFreeSpaceExW(LPCWSTR, PULARGE_INTEGER, PULARGE_INTEGER, PULARGE_INTEGER)",
    "GetFileSizeEx": "BOOL WINAPI GetFileSizeEx(HANDLE, PLARGE_INTEGER)",
    "QueryPerformanceCounter": "BOOL WINAPI QueryPerformanceCounter(LARGE_INTEGER *)",
    "QueryPerformanceFrequency": "BOOL WINAPI QueryPerformanceFrequency(LARGE_INTEGER *)",
    "K32GetProcessMemoryInfo": "BOOL WINAPI K32GetProcessMemoryInfo(HANDLE, LPVOID, DWORD)",
    "QueryDepthSList": "USHORT WINAPI QueryDepthSList(PSLIST_HEADER)",
    "SleepConditionVariableSRW": "BOOL WINAPI SleepConditionVariableSRW(PCONDITION_VARIABLE, PSRWLOCK, DWORD, ULONG)",
    "zdos_kernel_resources": "BOOL WINAPI zdos_kernel_resources(const void *, SIZE_T)",
    "FindResourceW": "HRSRC WINAPI FindResourceW(HMODULE, LPCWSTR, LPCWSTR)",
    "FindResourceA": "HRSRC WINAPI FindResourceA(HMODULE, LPCSTR, LPCSTR)",
    "FindResourceExW": "HRSRC WINAPI FindResourceExW(HMODULE, LPCWSTR, LPCWSTR, WORD)",
    "LoadResource": "HGLOBAL WINAPI LoadResource(HMODULE, HRSRC)",
    "LockResource": "LPVOID WINAPI LockResource(HGLOBAL)",
    "SizeofResource": "DWORD WINAPI SizeofResource(HMODULE, HRSRC)",
    "FreeResource": "BOOL WINAPI FreeResource(HGLOBAL)",
    "GetSystemTimes": "BOOL WINAPI GetSystemTimes(LPFILETIME, LPFILETIME, LPFILETIME)",
}


def ctype(t: str) -> str:
    t = t.strip()
    if t in SCALARS:
        return SCALARS[t]
    opt = t.startswith("?")
    if opt:
        t = t[1:]
    if t in CALLBACKS:
        return CALLBACKS[t]
    m = re.fullmatch(r"\*(const )?(k\.)?([A-Za-z0-9_]+)", t)
    if m:
        const, _, name = m.groups()
        if name in POINTERS and not const:
            return POINTERS[name]
        if name == "anyopaque":
            return "LPCVOID" if const else "LPVOID"
        rec = RECORDS.get(name, name)
        if name in ("SLIST_ENTRY",):
            return "PSLIST_ENTRY"
        return f"{'const ' if const else ''}{rec} *"
    m = re.fullmatch(r"\[\*(?::0)?\](const )?([A-Za-z0-9_]+)", t)
    if m:
        const, name = m.groups()
        base = {"u16": "WCHAR", "u8": "CHAR", "usize": "ULONG_PTR", "H": "HANDLE", "WORD": "WORD"}[name]
        return f"{'const ' if const else ''}{base} *"
    m = re.fullmatch(r"\*\?(\[\*\])?(.+)", t)  # out-pointers to pointers
    if m:
        inner = m.group(2)
        return {"u16": "LPWSTR *", "u8": "LPSTR *", "anyopaque": "LPVOID *"}.get(inner, "LPVOID *")
    sys.exit(f"kernel32h: no C type for {t!r}")


def main() -> None:
    src = API.read_text()
    body = src[src.index("pub const Api = extern struct {"):]
    body = body[: body.index("\n};")]
    out = [
        "/* KERNEL.ZDL's functions: made by sdk/tools/kernel32h.py from",
        " * apps/zdos/win32/kernel_api.zig, in its table's order. Don't edit. */",
        "#ifndef ZDOS_KERNEL32_H",
        "#define ZDOS_KERNEL32_H",
        "#ifndef RC_INVOKED",
        "#include <stdarg.h>",
        "#endif",
        "",
    ]
    for line in body.splitlines():
        sect = re.match(r"\s*// (.+)", line)
        if sect:
            out.append(f"/* {sect.group(1)} */")
            continue
        m = re.match(r"\s*(\w+): \*const fn \((.*)\) callconv\(cc\) (.+),$", line)
        if not m:
            continue
        name, params, ret = m.groups()
        if name in OVERRIDES:
            out.append(f"WINBASEAPI {OVERRIDES[name]};")
            continue
        args = []
        depth = 0
        cur = ""
        for ch in params:
            if ch == "," and depth == 0:
                args.append(cur)
                cur = ""
                continue
            depth += ch in "([" and 1 or 0
            depth -= ch in ")]" and 1 or 0
            cur += ch
        if cur.strip():
            args.append(cur)
        cargs = ", ".join(ctype(x) for x in args) or "void"
        out.append(f"WINBASEAPI {ctype(ret)} WINAPI {name}({cargs});")
    out += ["", "#endif", ""]
    OUT.write_text("\n".join(out))
    print(f"{OUT.relative_to(ROOT)}: {sum(1 for l in out if l.startswith('WINBASEAPI'))} functions")


if __name__ == "__main__":
    main()
