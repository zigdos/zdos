/* <dbghelp.h>: KERNEL.ZDL's DBGHELP: images' headers, the stack walked;
   no symbol files read (symbols, lines: not found), no crash dumps
   written (MiniDumpWriteDump fails) */
#pragma once
#pragma GCC system_header
#include "windows.h"
#ifdef __cplusplus
extern "C" {
#endif
typedef enum _MINIDUMP_TYPE {
    MiniDumpNormal = 0x00000000, MiniDumpWithDataSegs = 0x00000001, MiniDumpWithFullMemory = 0x00000002,
    MiniDumpWithHandleData = 0x00000004, MiniDumpWithThreadInfo = 0x00001000
} MINIDUMP_TYPE;
typedef struct _MINIDUMP_EXCEPTION_INFORMATION { DWORD ThreadId; PEXCEPTION_POINTERS ExceptionPointers; BOOL ClientPointers; } MINIDUMP_EXCEPTION_INFORMATION, *PMINIDUMP_EXCEPTION_INFORMATION;
typedef void *PMINIDUMP_USER_STREAM_INFORMATION, *PMINIDUMP_CALLBACK_INFORMATION;
BOOL WINAPI MiniDumpWriteDump(HANDLE, DWORD, HANDLE, MINIDUMP_TYPE, PMINIDUMP_EXCEPTION_INFORMATION, PMINIDUMP_USER_STREAM_INFORMATION, PMINIDUMP_CALLBACK_INFORMATION);
PIMAGE_NT_HEADERS WINAPI ImageNtHeader(PVOID);
PVOID WINAPI ImageDirectoryEntryToData(PVOID, BOOLEAN, USHORT, PULONG);
#define SYMOPT_CASE_INSENSITIVE 0x00000001
#define SYMOPT_UNDNAME 0x00000002
#define SYMOPT_DEFERRED_LOADS 0x00000004
#define SYMOPT_LOAD_LINES 0x00000010
#define SYMOPT_FAIL_CRITICAL_ERRORS 0x00000200
#define SYMOPT_NO_PROMPTS 0x00080000
BOOL WINAPI SymInitialize(HANDLE, PCSTR, BOOL);
BOOL WINAPI SymInitializeW(HANDLE, PCWSTR, BOOL);
BOOL WINAPI SymCleanup(HANDLE);
DWORD WINAPI SymSetOptions(DWORD);
DWORD WINAPI SymGetOptions(void);
BOOL WINAPI SymSetSearchPathW(HANDLE, PCWSTR);
BOOL WINAPI SymGetSearchPathW(HANDLE, PWSTR, DWORD);
BOOL WINAPI SymRefreshModuleList(HANDLE);
#define MAX_SYM_NAME 2000
typedef struct _SYMBOL_INFO {
    ULONG SizeOfStruct, TypeIndex;
    ULONG64 Reserved[2];
    ULONG Index, Size;
    ULONG64 ModBase;
    ULONG Flags;
    ULONG64 Value, Address;
    ULONG Register, Scope, Tag, NameLen, MaxNameLen;
    CHAR Name[1];
} SYMBOL_INFO, *PSYMBOL_INFO;
typedef struct _IMAGEHLP_LINE64 { DWORD SizeOfStruct; PVOID Key; DWORD LineNumber; PCHAR FileName; DWORD64 Address; } IMAGEHLP_LINE64, *PIMAGEHLP_LINE64;
typedef struct _IMAGEHLP_SYMBOL64 { DWORD SizeOfStruct; DWORD64 Address; DWORD Size, Flags, MaxNameLength; CHAR Name[1]; } IMAGEHLP_SYMBOL64, *PIMAGEHLP_SYMBOL64;
BOOL WINAPI SymFromAddr(HANDLE, DWORD64, DWORD64 *, PSYMBOL_INFO);
BOOL WINAPI SymGetSymFromAddr64(HANDLE, DWORD64, DWORD64 *, PIMAGEHLP_SYMBOL64);
BOOL WINAPI SymGetLineFromAddr64(HANDLE, DWORD64, PDWORD, PIMAGEHLP_LINE64);
BOOL WINAPI SymGetModuleInfo64(HANDLE, DWORD64, PVOID);
PVOID WINAPI SymFunctionTableAccess64(HANDLE, DWORD64);
DWORD64 WINAPI SymGetModuleBase64(HANDLE, DWORD64);
typedef BOOL(CALLBACK *PENUMLOADED_MODULES_CALLBACK64)(PCSTR, DWORD64, ULONG, PVOID);
BOOL WINAPI EnumerateLoadedModules64(HANDLE, PENUMLOADED_MODULES_CALLBACK64, PVOID);
/* STACKFRAME64 as Microsoft's compiler lays it out, on x86 too */
typedef enum { AddrMode1616, AddrMode1632, AddrModeReal, AddrModeFlat } ADDRESS_MODE;
typedef struct _tagADDRESS64 { DWORD64 Offset; WORD Segment; ADDRESS_MODE Mode; } ADDRESS64, *LPADDRESS64;
typedef struct _KDHELP64 { DWORD64 Thread; DWORD ThCallbackStack, ThCallbackBStore, NextCallback, FramePointer; DWORD64 KiCallUserMode, KeUserCallbackDispatcher, SystemRangeStart, KiUserExceptionDispatcher, StackBase, StackLimit; DWORD BuildVersion, RetpolineStubFunctionTableSize; DWORD64 RetpolineStubFunctionTable; DWORD RetpolineStubOffset, RetpolineStubSize; DWORD64 Reserved0[2]; } KDHELP64, *PKDHELP64;
typedef struct _tagSTACKFRAME64 {
    ADDRESS64 AddrPC, AddrReturn, AddrFrame, AddrStack, AddrBStore;
    PVOID FuncTableEntry;
#if !defined(_WIN64) && !defined(__x86_64__) && !defined(__aarch64__) && !defined(__riscv)
    DWORD Padding;
#endif
    DWORD64 Params[4];
    BOOL Far, Virtual;
    DWORD64 Reserved[3];
    KDHELP64 KdHelp;
} STACKFRAME64, *LPSTACKFRAME64;
typedef PVOID PREAD_PROCESS_MEMORY_ROUTINE64, PFUNCTION_TABLE_ACCESS_ROUTINE64, PGET_MODULE_BASE_ROUTINE64, PTRANSLATE_ADDRESS_ROUTINE64;
BOOL WINAPI StackWalk64(DWORD, HANDLE, HANDLE, LPSTACKFRAME64, PVOID, PREAD_PROCESS_MEMORY_ROUTINE64, PFUNCTION_TABLE_ACCESS_ROUTINE64, PGET_MODULE_BASE_ROUTINE64, PTRANSLATE_ADDRESS_ROUTINE64);
#define UNDNAME_COMPLETE 0x0000
#define UNDNAME_NAME_ONLY 0x1000
DWORD WINAPI UnDecorateSymbolName(PCSTR, PSTR, DWORD, DWORD);
#ifdef __cplusplus
}
#endif
