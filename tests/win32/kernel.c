/* KERNEL: KERNEL.ZDL as programs use it. What nearly every program
   does (files, folders, a child process and its output, threads and
   their locks, memory, mappings, libraries, the environment, clocks),
   then the rest by area: INI files, waitable timers, completion ports,
   the thread pool, fibers, exceptions, the console, locales, volumes,
   jobs, ToolHelp, PSAPI, DBGHELP, NTDLL. Run with "child N" by
   itself: prints a line, ends with N */
#include <windows.h>
#include <winternl.h>
#include <tlhelp32.h>
#include <psapi.h>
#include <dbghelp.h>
#include <avrt.h>
#include <wchar.h>
#include "wt.h"
#include "zdos.h"

ZDOS_PROGRAM_FLAGS(0); /* a text program */

/* FILES AND FOLDERS: an editor's save (temporary file, then replace),
   a file manager's listing, copy, move, delete */
static const char *files(void) {
    char dir[MAX_PATH], a[MAX_PATH], b[MAX_PATH], s[64];
    beside(dir, "KTESTDIR");
    CHECK(CreateDirectoryA(dir, NULL) || GetLastError() == ERROR_ALREADY_EXISTS, "CreateDirectoryA");
    CHECK(!CreateDirectoryA(dir, NULL) && GetLastError() == ERROR_ALREADY_EXISTS, "a folder made twice");
    snprintf(a, sizeof a, "%s\\one.txt", dir);
    HANDLE f = CreateFileA(a, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    CHECK(f != INVALID_HANDLE_VALUE, "CreateFileA");
    DWORD n = 0;
    CHECK(WriteFile(f, "hello world", 11, &n, NULL) && n == 11, "WriteFile");
    CHECK(SetFilePointer(f, 6, NULL, FILE_BEGIN) == 6, "SetFilePointer");
    CHECK(WriteFile(f, "WORLD", 5, &n, NULL), "WriteFile in the middle");
    LARGE_INTEGER size;
    CHECK(GetFileSizeEx(f, &size) && size.QuadPart == 11, "GetFileSizeEx");
    CloseHandle(f);
    f = CreateFileA(a, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, 0, NULL);
    memset(s, 0, sizeof s);
    CHECK(ReadFile(f, s, sizeof s, &n, NULL) && n == 11 && strcmp(s, "hello WORLD") == 0, "read back: %s", s);
    CHECK(ReadFile(f, s, sizeof s, &n, NULL) && n == 0, "ReadFile at the end");
    snprintf(b, sizeof b, "%s\\moved.txt", dir);
    CHECK(!DeleteFileA(a) && GetLastError() == ERROR_SHARING_VIOLATION, "an open file deleted: %lu", GetLastError());
    CHECK(!MoveFileA(a, b) && GetLastError() == ERROR_SHARING_VIOLATION, "an open file moved: %lu", GetLastError());
    CloseHandle(f);
    /* opened to share its deletion: renamed and deleted, still read */
    CHECK(CopyFileA(a, b, FALSE), "CopyFileA");
    f = CreateFileA(b, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_DELETE, NULL, OPEN_EXISTING, 0, NULL);
    char c[MAX_PATH];
    snprintf(c, sizeof c, "%s\\again.txt", dir);
    CHECK(MoveFileA(b, c), "MoveFileA of a shared file: %lu", GetLastError());
    CHECK(DeleteFileA(c), "DeleteFileA of a shared file: %lu", GetLastError());
    memset(s, 0, sizeof s);
    CHECK(ReadFile(f, s, sizeof s, &n, NULL) && n == 11 && strcmp(s, "hello WORLD") == 0, "read after deleting: %s", s);
    CloseHandle(f);
    CHECK(CreateFileA(a, GENERIC_READ, 0, NULL, CREATE_NEW, 0, NULL) == INVALID_HANDLE_VALUE &&
              GetLastError() == ERROR_FILE_EXISTS,
          "CREATE_NEW on a file");
    snprintf(b, sizeof b, "%s\\two.txt", dir);
    CHECK(CopyFileA(a, b, TRUE), "CopyFileA");
    CHECK(!CopyFileA(a, b, TRUE) && GetLastError() == ERROR_FILE_EXISTS, "CopyFileA over a file");
    /* the editor's save: a temporary name, then it replaces the file */
    char tmp[MAX_PATH];
    CHECK(GetTempFileNameA(dir, "ktf", 0, tmp) != 0, "GetTempFileNameA");
    CHECK(GetFileAttributesA(tmp) != INVALID_FILE_ATTRIBUTES, "temporary file made");
    CHECK(MoveFileExA(tmp, b, MOVEFILE_REPLACE_EXISTING), "MoveFileExA over");
    int found = 0;
    WIN32_FIND_DATAA fd;
    snprintf(s, sizeof s, "%s\\*.txt", dir);
    HANDLE fh = FindFirstFileA(s, &fd);
    CHECK(fh != INVALID_HANDLE_VALUE, "FindFirstFileA");
    do
        found += strcmp(fd.cFileName, "one.txt") == 0 || strcmp(fd.cFileName, "two.txt") == 0;
    while (FindNextFileA(fh, &fd));
    CHECK(GetLastError() == ERROR_NO_MORE_FILES, "FindNextFileA's end");
    FindClose(fh);
    CHECK(found == 2, "listing found %d", found);
    CHECK(!RemoveDirectoryA(dir) && GetLastError() == ERROR_DIR_NOT_EMPTY, "a full folder removed");
    CHECK(DeleteFileA(a) && DeleteFileA(b), "DeleteFileA");
    CHECK(!DeleteFileA(a) && GetLastError() == ERROR_FILE_NOT_FOUND, "deleted twice");
    CHECK(RemoveDirectoryA(dir), "RemoveDirectoryA");
    char full[MAX_PATH], *name;
    CHECK(GetFullPathNameA("..\\x\\.\\y.txt", MAX_PATH, full, &name) && strcmp(name, "y.txt") == 0, "GetFullPathNameA: %s",
          full);
    CHECK(GetTempPathA(MAX_PATH, full) && full[strlen(full) - 1] == '\\', "GetTempPathA");
    return NULL;
}

/* A CHILD PROCESS: this program again, its output through a pipe,
   its exit code (an editor running a compiler) */
static const char *processes(void) {
    SECURITY_ATTRIBUTES sa = {sizeof sa, NULL, TRUE};
    HANDLE rd, wr;
    CHECK(CreatePipe(&rd, &wr, &sa, 0), "CreatePipe");
    SetHandleInformation(rd, HANDLE_FLAG_INHERIT, 0);
    char cmd[MAX_PATH + 16], self[MAX_PATH];
    GetModuleFileNameA(NULL, self, MAX_PATH);
    snprintf(cmd, sizeof cmd, "\"%s\" child 7", self);
    STARTUPINFOA si = {sizeof si};
    si.dwFlags = STARTF_USESTDHANDLES;
    si.hStdOutput = wr;
    si.hStdError = wr;
    si.hStdInput = GetStdHandle(STD_INPUT_HANDLE);
    PROCESS_INFORMATION pi;
    CHECK(CreateProcessA(NULL, cmd, NULL, NULL, TRUE, 0, NULL, NULL, &si, &pi), "CreateProcessA");
    CloseHandle(wr);
    char out[128] = {0};
    DWORD got = 0, n;
    while (got < sizeof out - 1 && ReadFile(rd, out + got, sizeof out - 1 - got, &n, NULL) && n)
        got += n;
    CloseHandle(rd);
    CHECK(WaitForSingleObject(pi.hProcess, 10000) == WAIT_OBJECT_0, "the child didn't end");
    DWORD code = 0;
    CHECK(GetExitCodeProcess(pi.hProcess, &code) && code == 7, "exit code %lu", (unsigned long)code);
    CHECK(strstr(out, "child says 7") != NULL, "its output: [%s]", out);
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    CHECK(!CreateProcessA("C:\\NO\\SUCH.APP", NULL, NULL, NULL, FALSE, 0, NULL, NULL, &si, &pi), "a missing program started");
    return NULL;
}

/* THREADS AND LOCKS: workers adding up under a critical section, a
   producer and consumer on an SRW lock and condition variable, events,
   a mutex, a semaphore, a wait for all */
static CRITICAL_SECTION cs;
static LONG total, interlocked;
static SRWLOCK srw = SRWLOCK_INIT;
static CONDITION_VARIABLE cv = CONDITION_VARIABLE_INIT;
static int queue_items;
static DWORD tls_slot;

static DWORD WINAPI adder(LPVOID arg) {
    TlsSetValue(tls_slot, arg);
    for (int i = 0; i < 1000; i++) {
        EnterCriticalSection(&cs);
        total++;
        LeaveCriticalSection(&cs);
        InterlockedIncrement(&interlocked);
    }
    return TlsGetValue(tls_slot) == arg ? 0 : 1;
}

static DWORD WINAPI producer(LPVOID arg) {
    (void)arg;
    for (int i = 0; i < 5; i++) {
        Sleep(2);
        AcquireSRWLockExclusive(&srw);
        queue_items++;
        ReleaseSRWLockExclusive(&srw);
        WakeConditionVariable(&cv);
    }
    return 0;
}

static const char *threads(void) {
    InitializeCriticalSection(&cs);
    tls_slot = TlsAlloc();
    CHECK(tls_slot != TLS_OUT_OF_INDEXES, "TlsAlloc");
    HANDLE t[4];
    for (int i = 0; i < 4; i++) {
        t[i] = CreateThread(NULL, 0, adder, (LPVOID)(INT_PTR)(i + 1), 0, NULL);
        CHECK(t[i] != NULL, "CreateThread");
    }
    CHECK(WaitForMultipleObjects(4, t, TRUE, 10000) == WAIT_OBJECT_0, "WaitForMultipleObjects all");
    for (int i = 0; i < 4; i++) {
        DWORD code = 9;
        GetExitCodeThread(t[i], &code);
        CHECK(code == 0, "a thread's own TLS value");
        CloseHandle(t[i]);
    }
    CHECK(total == 4000 && interlocked == 4000, "sums %ld %ld", total, interlocked);
    DeleteCriticalSection(&cs);
    TlsFree(tls_slot);
    HANDLE p = CreateThread(NULL, 0, producer, NULL, 0, NULL);
    int taken = 0;
    AcquireSRWLockExclusive(&srw);
    while (taken < 5) {
        while (queue_items == 0)
            CHECK(SleepConditionVariableSRW(&cv, &srw, 5000, 0), "SleepConditionVariableSRW");
        queue_items--;
        taken++;
    }
    ReleaseSRWLockExclusive(&srw);
    WaitForSingleObject(p, INFINITE);
    CloseHandle(p);
    HANDLE ev = CreateEventA(NULL, TRUE, FALSE, "KTESTEVENT");
    CHECK(ev && GetLastError() == 0, "CreateEventA");
    HANDLE same = CreateEventA(NULL, TRUE, FALSE, "KTESTEVENT");
    CHECK(same && GetLastError() == ERROR_ALREADY_EXISTS, "a named event opened again");
    SetEvent(same);
    CHECK(WaitForSingleObject(ev, 0) == WAIT_OBJECT_0, "one name, one event");
    ResetEvent(ev);
    CHECK(WaitForSingleObject(ev, 30) == WAIT_TIMEOUT, "ResetEvent");
    CloseHandle(same);
    CloseHandle(ev);
    HANDLE m = CreateMutexA(NULL, TRUE, NULL);
    CHECK(WaitForSingleObject(m, 0) == WAIT_OBJECT_0, "a mutex taken again by its owner");
    CHECK(ReleaseMutex(m) && ReleaseMutex(m) && !ReleaseMutex(m), "ReleaseMutex count");
    CloseHandle(m);
    HANDLE sem = CreateSemaphoreA(NULL, 2, 2, NULL);
    CHECK(WaitForSingleObject(sem, 0) == WAIT_OBJECT_0 && WaitForSingleObject(sem, 0) == WAIT_OBJECT_0 &&
              WaitForSingleObject(sem, 0) == WAIT_TIMEOUT,
          "semaphore count");
    LONG prev = 9;
    CHECK(ReleaseSemaphore(sem, 2, &prev) && prev == 0, "ReleaseSemaphore");
    CHECK(!ReleaseSemaphore(sem, 1, NULL), "a semaphore over its most");
    CloseHandle(sem);
    INIT_ONCE once = INIT_ONCE_STATIC_INIT;
    BOOL pending = FALSE;
    CHECK(InitOnceBeginInitialize(&once, 0, &pending, NULL) && pending, "InitOnceBeginInitialize");
    CHECK(InitOnceComplete(&once, 0, NULL), "InitOnceComplete");
    CHECK(InitOnceBeginInitialize(&once, 0, &pending, NULL) && !pending, "done once");
    return NULL;
}

/* MEMORY: a reserved range committed piece by piece, protected; a
   private heap; the clipboard era's movable blocks */
static const char *memory(void) {
    SYSTEM_INFO si;
    GetSystemInfo(&si);
    CHECK(si.dwPageSize == 4096 && si.dwNumberOfProcessors > 0, "GetSystemInfo");
    BYTE *r = VirtualAlloc(NULL, 1 << 20, MEM_RESERVE, PAGE_NOACCESS);
    CHECK(r != NULL, "reserve");
    CHECK(VirtualAlloc(r, 8192, MEM_COMMIT, PAGE_READWRITE) == r, "commit");
    r[0] = 1;
    r[8191] = 2;
    MEMORY_BASIC_INFORMATION mbi;
    CHECK(VirtualQuery(r, &mbi, sizeof mbi) && mbi.State == MEM_COMMIT && mbi.RegionSize >= 8192, "VirtualQuery");
    DWORD old;
    CHECK(VirtualProtect(r, 4096, PAGE_READONLY, &old) && old == PAGE_READWRITE, "VirtualProtect");
    CHECK(VirtualFree(r, 0, MEM_RELEASE), "VirtualFree");
    BYTE *only = VirtualAlloc(NULL, 65536, MEM_RESERVE, PAGE_NOACCESS);
    CHECK(only && VirtualQuery(only, &mbi, sizeof mbi) && mbi.State == MEM_RESERVE, "a reserved region");
    VirtualFree(only, 0, MEM_RELEASE);
    HANDLE h = HeapCreate(0, 0, 0);
    CHECK(h != NULL, "HeapCreate");
    char *p = HeapAlloc(h, HEAP_ZERO_MEMORY, 100);
    CHECK(p && p[99] == 0 && HeapSize(h, 0, p) >= 100, "HeapAlloc");
    p = HeapReAlloc(h, 0, p, 100000);
    CHECK(p && HeapSize(h, 0, p) >= 100000, "HeapReAlloc");
    CHECK(HeapFree(h, 0, p) && HeapDestroy(h), "HeapDestroy");
    HGLOBAL gm = GlobalAlloc(GMEM_MOVEABLE, 16);
    char *lp = GlobalLock(gm);
    CHECK(lp != NULL, "GlobalLock");
    strcpy(lp, "global");
    GlobalUnlock(gm);
    CHECK(GlobalSize(gm) >= 16 && strcmp((char *)GlobalLock(gm), "global") == 0, "GlobalSize");
    GlobalUnlock(gm);
    CHECK(GlobalFree(gm) == NULL, "GlobalFree");
    MEMORYSTATUSEX ms = {sizeof ms};
    CHECK(GlobalMemoryStatusEx(&ms) && ms.ullTotalPhys > 0 && ms.ullAvailPhys <= ms.ullTotalPhys, "GlobalMemoryStatusEx");
    return NULL;
}

/* FILE MAPPING: a file read through a view, a named shared block */
static const char *mapping(void) {
    char path[MAX_PATH];
    beside(path, "KTESTMAP.BIN");
    HANDLE f = CreateFileA(path, GENERIC_READ | GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, 0, NULL);
    CHECK(f != INVALID_HANDLE_VALUE, "CreateFileA");
    HANDLE m = CreateFileMappingA(f, NULL, PAGE_READWRITE, 0, 8192, NULL);
    CHECK(m != NULL, "CreateFileMappingA");
    char *v = MapViewOfFile(m, FILE_MAP_WRITE, 0, 0, 0);
    CHECK(v != NULL, "MapViewOfFile");
    strcpy(v + 4096, "mapped");
    CHECK(FlushViewOfFile(v, 0) && UnmapViewOfFile(v), "UnmapViewOfFile");
    CloseHandle(m);
    char s[8] = {0};
    DWORD n;
    SetFilePointer(f, 4096, NULL, FILE_BEGIN);
    CHECK(ReadFile(f, s, 6, &n, NULL) && strcmp(s, "mapped") == 0, "written through the view: %s", s);
    CHECK(GetFileSize(f, NULL) == 8192, "the file grown to the mapping");
    CloseHandle(f);
    DeleteFileA(path);
    HANDLE shm = CreateFileMappingA(INVALID_HANDLE_VALUE, NULL, PAGE_READWRITE, 0, 4096, "KTESTSHM");
    HANDLE again = OpenFileMappingA(FILE_MAP_READ, FALSE, "KTESTSHM");
    CHECK(shm && again, "a named mapping");
    char *a = MapViewOfFile(shm, FILE_MAP_WRITE, 0, 0, 0), *b = MapViewOfFile(again, FILE_MAP_READ, 0, 0, 0);
    strcpy(a, "shared");
    CHECK(b && strcmp(b, "shared") == 0, "two views, one block");
    UnmapViewOfFile(a);
    UnmapViewOfFile(b);
    CloseHandle(again);
    CloseHandle(shm);
    return NULL;
}

/* LIBRARIES, THE ENVIRONMENT, CLOCKS */
static const char *libraries(void) {
    HMODULE u = LoadLibraryA("user32.dll");
    CHECK(u != NULL, "LoadLibraryA user32");
    CHECK(GetProcAddress(u, "MessageBoxW") != NULL, "GetProcAddress");
    CHECK(GetProcAddress(u, "NoSuchFunction") == NULL && GetLastError() == ERROR_PROC_NOT_FOUND, "a missing name");
    CHECK(LoadLibraryA("nosuch.dll") == NULL && GetLastError() == ERROR_MOD_NOT_FOUND, "a missing library");
    CHECK(GetModuleHandleA("kernel32.dll") != NULL, "GetModuleHandleA kernel32");
    HMODULE self = NULL;
    CHECK(GetModuleHandleExA(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS, (LPCSTR)libraries, &self) && self == GetModuleHandleA(NULL),
          "GetModuleHandleExA by address");
    CHECK(FreeLibrary(u), "FreeLibrary");
    return NULL;
}

static const char *environment(void) {
    char s[64];
    CHECK(SetEnvironmentVariableA("KTEST_VAR", "one two"), "SetEnvironmentVariableA");
    CHECK(GetEnvironmentVariableA("KTEST_VAR", s, sizeof s) == 7 && strcmp(s, "one two") == 0, "GetEnvironmentVariableA");
    CHECK(GetEnvironmentVariableA("KTEST_VAR", s, 3) == 8, "the size needed");
    CHECK(ExpandEnvironmentStringsA("[%KTEST_VAR%]", s, sizeof s) == 10 && strcmp(s, "[one two]") == 0, "expanded: %s", s);
    SetEnvironmentVariableA("KTEST_VAR", NULL);
    CHECK(GetEnvironmentVariableA("KTEST_VAR", s, sizeof s) == 0 && GetLastError() == ERROR_ENVVAR_NOT_FOUND, "removed");
    LPWCH all = GetEnvironmentStringsW();
    CHECK(all && all[0], "GetEnvironmentStringsW");
    FreeEnvironmentStringsW(all);
    CHECK(strstr(GetCommandLineA(), ".APP") || strstr(GetCommandLineA(), ".app"), "GetCommandLineA: %s", GetCommandLineA());
    char dir[MAX_PATH];
    CHECK(GetCurrentDirectoryA(MAX_PATH, dir) && dir[1] == ':', "GetCurrentDirectoryA");
    CHECK(GetWindowsDirectoryA(dir, MAX_PATH) && GetSystemDirectoryA(dir, MAX_PATH), "the system's folders");
    return NULL;
}

static const char *clocks(void) {
    LARGE_INTEGER f, a, b;
    CHECK(QueryPerformanceFrequency(&f) && f.QuadPart > 0, "QueryPerformanceFrequency");
    QueryPerformanceCounter(&a);
    ULONGLONG t0 = GetTickCount64();
    Sleep(50);
    QueryPerformanceCounter(&b);
    ULONGLONG ms = (ULONGLONG)((b.QuadPart - a.QuadPart) * 1000 / f.QuadPart);
    CHECK(ms >= 45 && ms < 1000, "a 50 ms sleep measured %llu ms", ms);
    CHECK(GetTickCount64() - t0 >= 40, "GetTickCount64");
    SYSTEMTIME st, lt;
    GetSystemTime(&st);
    GetLocalTime(&lt);
    CHECK(st.wYear >= 2024 && lt.wYear >= 2024, "the year %u", st.wYear);
    FILETIME ft;
    GetSystemTimeAsFileTime(&ft);
    SYSTEMTIME back;
    FileTimeToSystemTime(&ft, &back);
    CHECK(back.wYear == st.wYear, "GetSystemTimeAsFileTime");
    TIME_ZONE_INFORMATION tz;
    CHECK(GetTimeZoneInformation(&tz) != TIME_ZONE_ID_INVALID, "GetTimeZoneInformation");
    return NULL;
}

/* INI FILES: a game's settings, sections whole, structs, read-only
   files to the virtual store */
static const char *ini_files(void) {
    char s[256], ini[MAX_PATH];
    beside(ini, "KTEST.INI");
    DeleteFileA(ini);
    CHECK(WritePrivateProfileStringA("Game", "Name", "\"Zig Rush\"", ini) &&
              WritePrivateProfileStringA("Game", "Level", "0x10", ini) && WritePrivateProfileStringA("Sound", "On", "1", ini),
          "WritePrivateProfileStringA");
    GetPrivateProfileStringA("Game", "Name", "", s, sizeof s, ini);
    CHECK(strcmp(s, "Zig Rush") == 0, "quotes taken off: %s", s);
    CHECK(GetPrivateProfileIntA("Game", "Level", 0, ini) == 16, "GetPrivateProfileIntA hex");
    DWORD n = GetPrivateProfileStringA(NULL, NULL, "", s, sizeof s, ini);
    CHECK(n == 11 && strcmp(s, "Game") == 0 && strcmp(s + 5, "Sound") == 0, "section names");
    WritePrivateProfileStringA("Game", "Name", NULL, ini);
    GetPrivateProfileStringA("Game", "Name", "none", s, sizeof s, ini);
    CHECK(strcmp(s, "none") == 0, "a key deleted: %s", s);
    CHECK(WritePrivateProfileSectionA("Keys", "a=1\0b=two\0", ini), "WritePrivateProfileSectionA");
    n = GetPrivateProfileSectionA("Keys", s, sizeof s, ini);
    CHECK(n == 10 && strcmp(s, "a=1") == 0 && strcmp(s + 4, "b=two") == 0, "GetPrivateProfileSectionA: %s", s);
    WritePrivateProfileSectionA("Keys", "c=3\0", ini);
    GetPrivateProfileStringA("Keys", "a", "gone", s, sizeof s, ini);
    CHECK(strcmp(s, "gone") == 0 && GetPrivateProfileIntA("Keys", "c", 0, ini) == 3, "a section replaced");
    struct {
        int x;
        short y;
    } st = {0x12345678, -2}, back = {0, 0};
    CHECK(WritePrivateProfileStructA("Keys", "St", &st, sizeof st, ini) &&
              GetPrivateProfileStructA("Keys", "St", &back, sizeof back, ini) && back.x == st.x && back.y == st.y,
          "profile structs");
    WritePrivateProfileStringA("Keys", "St", "0011", ini);
    CHECK(!GetPrivateProfileStructA("Keys", "St", &back, sizeof back, ini), "a bad struct accepted");
    WritePrivateProfileSectionA("Keys", NULL, ini);
    CHECK(GetPrivateProfileSectionA("Keys", s, sizeof s, ini) == 0, "a section deleted");
    DeleteFileA(ini);
    /* a file the user may not write (read-only) goes to
       %LOCALAPPDATA%\VirtualStore and is read from there */
    const char *ro = "C:\\TEMP\\KTESTRO.INI";
    SetFileAttributesA(ro, FILE_ATTRIBUTE_NORMAL);
    DeleteFileA(ro);
    WritePrivateProfileStringA("A", "K", "old", ro);
    SetFileAttributesA(ro, FILE_ATTRIBUTE_READONLY);
    CHECK(WritePrivateProfileStringA("A", "K", "new", ro), "a refused file written");
    GetPrivateProfileStringA("A", "K", "", s, sizeof s, ro);
    CHECK(strcmp(s, "new") == 0, "the virtual store read: %s", s);
    char vs[MAX_PATH];
    GetEnvironmentVariableA("LOCALAPPDATA", vs, sizeof vs);
    strcat(vs, "\\VirtualStore\\TEMP\\KTESTRO.INI");
    CHECK(GetFileAttributesA(vs) != INVALID_FILE_ATTRIBUTES, "no virtual store copy: %s", vs);
    DeleteFileA(vs);
    SetFileAttributesA(ro, FILE_ATTRIBUTE_NORMAL);
    DeleteFileA(ro);
    return NULL;
}

/* WAITABLE TIMERS, their completion routines */
static volatile LONG ticks;

static VOID CALLBACK on_timer(LPVOID arg, DWORD lo, DWORD hi) {
    (void)lo, (void)hi;
    InterlockedIncrement((volatile LONG *)arg);
}

static const char *waitable_timers(void) {
    HANDLE t = CreateWaitableTimerW(NULL, TRUE, NULL);
    CHECK(t != NULL, "CreateWaitableTimerW");
    LARGE_INTEGER due;
    due.QuadPart = -50 * 10000LL;
    CHECK(SetWaitableTimer(t, &due, 0, NULL, NULL, FALSE), "SetWaitableTimer");
    CHECK(WaitForSingleObject(t, 0) == WAIT_TIMEOUT, "signalled early");
    CHECK(WaitForSingleObject(t, 2000) == WAIT_OBJECT_0 && WaitForSingleObject(t, 0) == WAIT_OBJECT_0, "manual reset");
    CloseHandle(t);
    HANDLE p = CreateWaitableTimerA(NULL, FALSE, "KTESTTIMER");
    HANDLE same = OpenWaitableTimerA(TIMER_ALL_ACCESS, FALSE, "KTESTTIMER");
    CHECK(p && same, "a named timer");
    CloseHandle(same);
    due.QuadPart = -20 * 10000LL;
    CHECK(SetWaitableTimer(p, &due, 20, on_timer, (LPVOID)&ticks, FALSE), "a periodic timer");
    for (int i = 0; i < 40 && ticks < 3; i++)
        SleepEx(100, TRUE);
    CancelWaitableTimer(p);
    CHECK(ticks >= 3, "timer completion routines: %ld", ticks);
    CloseHandle(p);
    return NULL;
}

/* COMPLETION PORTS: posted packets, a file's overlapped writes */
static const char *completion_ports(void) {
    HANDLE port = CreateIoCompletionPort(INVALID_HANDLE_VALUE, NULL, 0, 0);
    CHECK(port != NULL, "CreateIoCompletionPort");
    OVERLAPPED mine = {0};
    CHECK(PostQueuedCompletionStatus(port, 5, 7, &mine), "PostQueuedCompletionStatus");
    DWORD bytes = 0;
    ULONG_PTR key = 0;
    LPOVERLAPPED ov = NULL;
    CHECK(GetQueuedCompletionStatus(port, &bytes, &key, &ov, 1000) && bytes == 5 && key == 7 && ov == &mine,
          "GetQueuedCompletionStatus");
    DWORD t0 = GetTickCount();
    CHECK(!GetQueuedCompletionStatus(port, &bytes, &key, &ov, 50) && GetLastError() == WAIT_TIMEOUT && ov == NULL &&
              GetTickCount() - t0 >= 40,
          "a time limit");
    PostQueuedCompletionStatus(port, 1, 1, NULL);
    PostQueuedCompletionStatus(port, 2, 2, NULL);
    OVERLAPPED_ENTRY e[4];
    ULONG got = 0;
    CHECK(GetQueuedCompletionStatusEx(port, e, 4, &got, 0, FALSE) && got == 2 && e[1].dwNumberOfBytesTransferred == 2,
          "GetQueuedCompletionStatusEx");
    char dat[MAX_PATH];
    beside(dat, "KTEST.DAT");
    HANDLE f = CreateFileA(dat, GENERIC_READ | GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, FILE_FLAG_OVERLAPPED, NULL);
    CHECK(f != INVALID_HANDLE_VALUE && CreateIoCompletionPort(f, port, 42, 0) == port, "a file to the port");
    OVERLAPPED w = {0};
    CHECK(WriteFile(f, "hello", 5, NULL, &w), "overlapped WriteFile");
    CHECK(GetQueuedCompletionStatus(port, &bytes, &key, &ov, 1000) && bytes == 5 && key == 42 && ov == &w, "the file's packet");
    char fin[MAX_PATH];
    CHECK(GetFinalPathNameByHandleA(f, fin, sizeof fin, 0) && strstr(fin, "KTEST.DAT"), "GetFinalPathNameByHandleA: %s", fin);
    CloseHandle(f);
    CloseHandle(port);
    DeleteFileA(dat);
    return NULL;
}

/* THE THREAD POOL: timer queues, work items, registered waits, Vista's
   work, timers, waits, I/O, simple callbacks, cleanup groups */
static volatile LONG pool_ticks, works, fired, timed_out, tp_works, tp_timer, io_bytes, bound_bytes;
static volatile DWORD wait_result = 99;
static HANDLE done;

static LONG get(volatile LONG *n) { return __atomic_load_n(n, __ATOMIC_SEQ_CST); }
static void add(volatile LONG *n) { __atomic_add_fetch(n, 1, __ATOMIC_SEQ_CST); }

static VOID NTAPI on_tick(PVOID ctx, BOOLEAN timer) {
    (void)ctx;
    if (timer)
        add(&pool_ticks);
}
static DWORD WINAPI on_work(PVOID ctx) {
    add(&works);
    SetEvent((HANDLE)ctx);
    return 0;
}
static VOID NTAPI on_wait(PVOID ctx, BOOLEAN timeout) {
    (void)ctx;
    add(timeout ? &timed_out : &fired);
}
static VOID NTAPI tp_work(PTP_CALLBACK_INSTANCE i, PVOID ctx, PTP_WORK w) {
    (void)i, (void)ctx, (void)w;
    Sleep(5);
    add(&tp_works);
}
static VOID NTAPI tp_timer_cb(PTP_CALLBACK_INSTANCE i, PVOID ctx, PTP_TIMER t) {
    (void)t;
    add(&tp_timer);
    SetEventWhenCallbackReturns(i, (HANDLE)ctx);
}
static VOID NTAPI tp_wait_cb(PTP_CALLBACK_INSTANCE i, PVOID ctx, PTP_WAIT w, TP_WAIT_RESULT r) {
    (void)i, (void)w;
    wait_result = r;
    SetEvent((HANDLE)ctx);
}
static VOID NTAPI tp_simple_cb(PTP_CALLBACK_INSTANCE i, PVOID ctx) {
    (void)i;
    SetEvent((HANDLE)ctx);
}
static VOID NTAPI on_io(PTP_CALLBACK_INSTANCE i, PVOID ctx, PVOID ov, ULONG result, ULONG_PTR bytes, PTP_IO io) {
    (void)i, (void)ov, (void)io;
    if (result == 0)
        io_bytes = (LONG)bytes;
    SetEvent((HANDLE)ctx);
}
static VOID WINAPI on_bound(DWORD err, DWORD bytes, LPOVERLAPPED ov) {
    (void)ov;
    if (err == 0)
        bound_bytes = (LONG)bytes;
    SetEvent(done);
}

static const char *thread_pool(void) {
    done = CreateEventW(NULL, FALSE, FALSE, NULL);
    HANDLE q = CreateTimerQueue(), t;
    CHECK(q && CreateTimerQueueTimer(&t, q, on_tick, NULL, 10, 20, 0), "CreateTimerQueueTimer");
    Sleep(300);
    CHECK(DeleteTimerQueueTimer(q, t, INVALID_HANDLE_VALUE), "DeleteTimerQueueTimer");
    LONG n = get(&pool_ticks);
    CHECK(n >= 5, "a periodic timer: %ld", n);
    Sleep(100);
    CHECK(get(&pool_ticks) == n, "a timer after its delete");
    CHECK(CreateTimerQueueTimer(&t, NULL, on_tick, NULL, 20, 0, 0), "a one-shot timer");
    Sleep(150);
    CHECK(get(&pool_ticks) == n + 1, "a one-shot fired other than once");
    DeleteTimerQueueTimer(NULL, t, INVALID_HANDLE_VALUE);
    DeleteTimerQueueEx(q, NULL);
    CHECK(QueueUserWorkItem(on_work, done, 0) && WaitForSingleObject(done, 2000) == WAIT_OBJECT_0 && get(&works) == 1,
          "QueueUserWorkItem");
    HANDLE ev = CreateEventW(NULL, FALSE, FALSE, NULL), w;
    CHECK(RegisterWaitForSingleObject(&w, ev, on_wait, NULL, INFINITE, 0), "RegisterWaitForSingleObject");
    SetEvent(ev);
    Sleep(100);
    SetEvent(ev);
    Sleep(100);
    UnregisterWaitEx(w, INVALID_HANDLE_VALUE);
    CHECK(get(&fired) == 2, "a registered wait");
    CHECK(RegisterWaitForSingleObject(&w, ev, on_wait, NULL, 30, WT_EXECUTEONLYONCE), "a one-shot wait");
    Sleep(200);
    UnregisterWaitEx(w, INVALID_HANDLE_VALUE);
    CHECK(get(&timed_out) == 1, "a wait's time out");
    PTP_WORK work = CreateThreadpoolWork(tp_work, NULL, NULL);
    CHECK(work != NULL, "CreateThreadpoolWork");
    for (int i = 0; i < 5; i++)
        SubmitThreadpoolWork(work);
    WaitForThreadpoolWorkCallbacks(work, FALSE);
    CloseThreadpoolWork(work);
    CHECK(get(&tp_works) == 5, "work 5 times");
    PTP_TIMER timer = CreateThreadpoolTimer(tp_timer_cb, done, NULL);
    LARGE_INTEGER due;
    due.QuadPart = -50 * 10000LL;
    FILETIME ft = {due.LowPart, (DWORD)due.HighPart};
    SetThreadpoolTimer(timer, &ft, 0, 0);
    CHECK(IsThreadpoolTimerSet(timer), "IsThreadpoolTimerSet");
    CHECK(WaitForSingleObject(done, 2000) == WAIT_OBJECT_0 && get(&tp_timer) == 1, "a pool timer");
    WaitForThreadpoolTimerCallbacks(timer, TRUE);
    CloseThreadpoolTimer(timer);
    PTP_WAIT pw = CreateThreadpoolWait(tp_wait_cb, done, NULL);
    SetThreadpoolWait(pw, ev, NULL);
    SetEvent(ev);
    CHECK(WaitForSingleObject(done, 2000) == WAIT_OBJECT_0 && wait_result == WAIT_OBJECT_0, "a pool wait");
    due.QuadPart = -30 * 10000LL;
    ft.dwLowDateTime = due.LowPart;
    ft.dwHighDateTime = (DWORD)due.HighPart;
    SetThreadpoolWait(pw, ev, &ft);
    CHECK(WaitForSingleObject(done, 2000) == WAIT_OBJECT_0 && wait_result == WAIT_TIMEOUT, "a pool wait's time out");
    WaitForThreadpoolWaitCallbacks(pw, TRUE);
    CloseThreadpoolWait(pw);
    TP_CALLBACK_ENVIRON env;
    InitializeThreadpoolEnvironment(&env);
    PTP_CLEANUP_GROUP g = CreateThreadpoolCleanupGroup();
    SetThreadpoolCallbackCleanupGroup(&env, g, NULL);
    CHECK(TrySubmitThreadpoolCallback(tp_simple_cb, done, &env) && WaitForSingleObject(done, 2000) == WAIT_OBJECT_0,
          "TrySubmitThreadpoolCallback");
    PTP_WORK gw = CreateThreadpoolWork(tp_work, NULL, &env);
    SubmitThreadpoolWork(gw);
    CloseThreadpoolCleanupGroupMembers(g, FALSE, NULL);
    CloseThreadpoolCleanupGroup(g);
    DestroyThreadpoolEnvironment(&env);
    CHECK(get(&tp_works) == 6, "a cleanup group");
    /* I/O: a pool I/O object, BindIoCompletionCallback */
    char dat[MAX_PATH];
    beside(dat, "KTESTIO.DAT");
    HANDLE io_done = CreateEventW(NULL, FALSE, FALSE, NULL);
    HANDLE f = CreateFileA(dat, GENERIC_READ | GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, FILE_FLAG_OVERLAPPED, NULL);
    PTP_IO io = CreateThreadpoolIo(f, on_io, io_done, NULL);
    CHECK(io != NULL, "CreateThreadpoolIo");
    StartThreadpoolIo(io);
    OVERLAPPED w2 = {0};
    WriteFile(f, "abcdefg", 7, NULL, &w2);
    CHECK(WaitForSingleObject(io_done, 2000) == WAIT_OBJECT_0 && io_bytes == 7, "a pool I/O callback");
    WaitForThreadpoolIoCallbacks(io, FALSE);
    CloseThreadpoolIo(io);
    CloseHandle(f);
    f = CreateFileA(dat, GENERIC_READ | GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, FILE_FLAG_OVERLAPPED, NULL);
    CHECK(BindIoCompletionCallback(f, on_bound, 0), "BindIoCompletionCallback");
    OVERLAPPED w3 = {0};
    WriteFile(f, "xyz", 3, NULL, &w3);
    CHECK(WaitForSingleObject(done, 2000) == WAIT_OBJECT_0 && bound_bytes == 3, "a bound callback");
    CloseHandle(f);
    DeleteFileA(dat);
    return NULL;
}

/* FIBERS, EXCEPTIONS, THREAD CONTEXTS, WAITS ON ADDRESSES */
static LPVOID main_fiber;
static volatile int fiber_steps;

static VOID WINAPI fiber_proc(LPVOID data) {
    for (;;) {
        if (GetFiberData() != data)
            fiber_steps = -100;
        fiber_steps++;
        SwitchToFiber(main_fiber);
    }
}

#define KTEST_CODE 0xE0004B32
static volatile int vectored_seen, continued_seen;

static LONG WINAPI on_vectored(PEXCEPTION_POINTERS p) {
    if (p->ExceptionRecord->ExceptionCode != KTEST_CODE)
        return EXCEPTION_CONTINUE_SEARCH;
    vectored_seen++;
    return EXCEPTION_CONTINUE_EXECUTION;
}
static LONG WINAPI on_continue(PEXCEPTION_POINTERS p) {
    if (p->ExceptionRecord->ExceptionCode == KTEST_CODE)
        continued_seen++;
    return EXCEPTION_CONTINUE_SEARCH;
}

static volatile LONG word;

static DWORD WINAPI waker(LPVOID arg) {
    (void)arg;
    Sleep(50);
    InterlockedExchange(&word, 7);
    WakeByAddressSingle((PVOID)&word);
    return 0;
}

static const char *fibers_exceptions(void) {
    main_fiber = ConvertThreadToFiber(NULL);
    CHECK(main_fiber && IsThreadAFiber() && GetCurrentFiber() == main_fiber, "ConvertThreadToFiber");
    LPVOID fb = CreateFiber(0, fiber_proc, (LPVOID)&fiber_steps);
    CHECK(fb != NULL, "CreateFiber");
    SwitchToFiber(fb);
    SwitchToFiber(fb);
    CHECK(fiber_steps == 2 && GetCurrentFiber() == main_fiber, "SwitchToFiber");
    DeleteFiber(fb);
    CHECK(ConvertFiberToThread() && !IsThreadAFiber(), "ConvertFiberToThread");
    PVOID vh = AddVectoredExceptionHandler(1, on_vectored);
    PVOID ch = AddVectoredContinueHandler(0, on_continue);
    CHECK(vh && ch, "AddVectoredExceptionHandler");
    RaiseException(KTEST_CODE, 0, 0, NULL);
    CHECK(vectored_seen == 1 && continued_seen == 1, "vectored handlers");
    RemoveVectoredExceptionHandler(vh);
    RemoveVectoredContinueHandler(ch);
    CONTEXT ctx;
    memset(&ctx, 0, sizeof ctx);
    ctx.ContextFlags = CONTEXT_CONTROL;
    ULONG_PTR lo = 0, hi = 0;
    GetCurrentThreadStackLimits(&lo, &hi);
    CHECK(lo < (ULONG_PTR)&ctx && (ULONG_PTR)&ctx < hi, "GetCurrentThreadStackLimits");
#if defined(__x86_64__) || defined(__i386__)
    CHECK(GetThreadContext(GetCurrentThread(), &ctx) && ctx.ContextFlags == CONTEXT_CONTROL, "GetThreadContext");
#else
    /* x86's alone: refused elsewhere */
    CHECK(!GetThreadContext(GetCurrentThread(), &ctx) && GetLastError() == ERROR_NOT_SUPPORTED, "GetThreadContext refused");
#endif
#if defined(__x86_64__)
    CHECK(ctx.Rip && ctx.Rsp, "context registers");
    STACKFRAME64 sf;
    memset(&sf, 0, sizeof sf);
    CHECK(StackWalk64(IMAGE_FILE_MACHINE_AMD64, GetCurrentProcess(), GetCurrentThread(), &sf, &ctx, NULL, NULL, NULL, NULL) &&
              sf.AddrPC.Offset == ctx.Rip,
          "StackWalk64");
#elif defined(__i386__)
    CHECK(ctx.Eip && ctx.Esp, "context registers");
#endif
    HANDLE th = CreateThread(NULL, 0, waker, NULL, 0, NULL);
    LONG zero = 0;
    while (word == 0)
        CHECK(WaitOnAddress(&word, &zero, sizeof word, 2000), "WaitOnAddress");
    WaitForSingleObject(th, INFINITE);
    CloseHandle(th);
    return NULL;
}

/* OLDER FILES: completion routines, A forms (the 16-bit era's are
   LEGACY's) */
static volatile int completions;

static VOID CALLBACK on_read(DWORD err, DWORD n, LPOVERLAPPED ov) {
    (void)ov;
    if (err == 0 && n == 3)
        completions++;
}

static const char *older_files(void) {
    char s[MAX_PATH], t[MAX_PATH];
    const char *keep = "x%NO_SUCH_VAR_KTEST%y";
    CHECK(ExpandEnvironmentStringsA(keep, s, sizeof s) == strlen(keep) + 1 && strcmp(s, keep) == 0, "an unknown variable kept");
    beside(s, "KTESTA.TMP");
    HANDLE h = CreateFileA(s, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, 0, NULL);
    DWORD put;
    WriteFile(h, "abc", 3, &put, NULL);
    CloseHandle(h);
    WIN32_FILE_ATTRIBUTE_DATA fa;
    CHECK(GetFileAttributesExA(s, GetFileExInfoStandard, &fa) && fa.nFileSizeLow == 3, "GetFileAttributesExA");
    CHECK(GetLongPathNameA(s, t, sizeof t) && GetShortPathNameA(s, t, sizeof t), "GetLongPathNameA");
    beside(t, "KTESTB.TMP");
    CHECK(MoveFileExA(s, t, MOVEFILE_REPLACE_EXISTING), "MoveFileExA");
    ULARGE_INTEGER avail, total, free_;
    char drive[4] = {t[0], ':', '\\', 0};
    CHECK(GetDiskFreeSpaceExA(drive, &avail, &total, &free_) && total.QuadPart, "GetDiskFreeSpaceExA");
    h = CreateFileA(t, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, 0, NULL);
    OVERLAPPED ov;
    memset(&ov, 0, sizeof ov);
    char buf[8];
    CHECK(ReadFileEx(h, buf, sizeof buf, &ov, on_read), "ReadFileEx");
    CHECK(SleepEx(0, TRUE) == WAIT_IO_COMPLETION && completions == 1, "ReadFileEx's routine");
    HANDLE h2 = ReOpenFile(h, GENERIC_READ, FILE_SHARE_READ, 0);
    CHECK(h2 != INVALID_HANDLE_VALUE, "ReOpenFile");
    DWORD flags = 1;
    CHECK(GetHandleInformation(h2, &flags) && flags == 0, "GetHandleInformation");
    CloseHandle(h2);
    CloseHandle(h);
    DeleteFileA(t);
    char vol[8];
    CHECK(GetVolumePathNameA("C:\\SYSTEM\\X.TXT", vol, sizeof vol) && strcmp(vol, "C:\\") == 0, "GetVolumePathNameA");
    CHECK(!CreateSymbolicLinkW(L"C:\\L", L"C:\\SYSTEM", 0) && GetLastError() == ERROR_PRIVILEGE_NOT_HELD,
          "CreateSymbolicLinkW");
    return NULL;
}

/* THE CONSOLE: another buffer's cells, the title, input, Ctrl+Break */
static BOOL WINAPI on_ctrl(DWORD ev) { return ev == CTRL_BREAK_EVENT; }

static const char *console(void) {
    HANDLE sb = CreateConsoleScreenBuffer(GENERIC_READ | GENERIC_WRITE, 0, NULL, CONSOLE_TEXTMODE_BUFFER, NULL);
    CHECK(sb != INVALID_HANDLE_VALUE, "CreateConsoleScreenBuffer");
    COORD at = {2, 1};
    DWORD done_;
    CHECK(WriteConsoleOutputCharacterA(sb, "KR2", 3, at, &done_) && done_ == 3, "WriteConsoleOutputCharacterA");
    CHECK(FillConsoleOutputAttribute(sb, 0x1E, 3, at, &done_), "FillConsoleOutputAttribute");
    char cells[4] = {0};
    WORD attrs[3];
    CHECK(ReadConsoleOutputCharacterA(sb, cells, 3, at, &done_) && strcmp(cells, "KR2") == 0 &&
              ReadConsoleOutputAttribute(sb, attrs, 3, at, &done_) && attrs[1] == 0x1E,
          "ReadConsoleOutputCharacterA");
    CHAR_INFO grid[3];
    SMALL_RECT r = {2, 1, 4, 1};
    COORD size = {3, 1}, corner = {0, 0};
    CHECK(ReadConsoleOutputW(sb, grid, size, corner, &r) && grid[2].Char.UnicodeChar == '2' && r.Right == 4,
          "ReadConsoleOutputW");
    CloseHandle(sb);
    char s[32];
    CHECK(SetConsoleTitleA("KTEST title") && GetConsoleTitleA(s, sizeof s) == 11 && strcmp(s, "KTEST title") == 0,
          "the console's title");
    HANDLE in = GetStdHandle(STD_INPUT_HANDLE);
    DWORD mode;
    if (GetConsoleMode(in, &mode)) {
        INPUT_RECORD rec, got;
        memset(&rec, 0, sizeof rec);
        rec.EventType = KEY_EVENT;
        rec.Event.KeyEvent.bKeyDown = TRUE;
        rec.Event.KeyEvent.uChar.UnicodeChar = 'q';
        CHECK(WriteConsoleInputW(in, &rec, 1, &done_) && done_ == 1, "WriteConsoleInputW");
        CHECK(ReadConsoleInputW(in, &got, 1, &done_) && got.Event.KeyEvent.uChar.UnicodeChar == 'q', "ReadConsoleInputW");
    }
    SetConsoleCtrlHandler(on_ctrl, TRUE);
    CHECK(GenerateConsoleCtrlEvent(CTRL_BREAK_EVENT, 0), "GenerateConsoleCtrlEvent");
    SetConsoleCtrlHandler(on_ctrl, FALSE);
    CHECK(AllocConsole(), "AllocConsole");
    return NULL;
}

/* LOCALES AND NUMBERS (en-US) */
static int found_month;

static BOOL CALLBACK on_month(LPWSTR s) {
    found_month = wcscmp(s, L"January") == 0;
    return TRUE;
}

static const char *locales(void) {
    char s[64];
    WCHAR w[MAX_PATH];
    CHECK(GetNumberFormatA(LOCALE_USER_DEFAULT, 0, "1234567.891", NULL, s, sizeof s) && strcmp(s, "1,234,567.89") == 0,
          "GetNumberFormatA: %s", s);
    NUMBERFMTA nf = {0, 1, 32, ".", " ", 1};
    CHECK(GetNumberFormatA(LOCALE_USER_DEFAULT, 0, "12345678.6", &nf, s, sizeof s) && strcmp(s, "1 23 45 679") == 0,
          "NUMBERFMT: %s", s);
    CHECK(GetCurrencyFormatA(LOCALE_USER_DEFAULT, 0, "1234.5", NULL, s, sizeof s) && strcmp(s, "$1,234.50") == 0,
          "GetCurrencyFormatA: %s", s);
    CHECK(GetCurrencyFormatA(LOCALE_USER_DEFAULT, 0, "-5", NULL, s, sizeof s) && strcmp(s, "($5.00)") == 0, "negative money: %s",
          s);
    CHECK(GetNumberFormatA(LOCALE_USER_DEFAULT, 0, "12x", NULL, s, sizeof s) == 0, "a bad number accepted");
    CHECK(GetLocaleInfoA(LOCALE_USER_DEFAULT, LOCALE_SDECIMAL, s, sizeof s) && strcmp(s, ".") == 0, "LOCALE_SDECIMAL");
    CHECK(EnumCalendarInfoW(on_month, LOCALE_USER_DEFAULT, CAL_GREGORIAN, CAL_SMONTHNAME1) && found_month, "EnumCalendarInfoW");
    CHECK(GetGeoInfoW(GetUserGeoID(GEOCLASS_NATION), GEO_ISO2, w, MAX_PATH, 0) == 3 && wcscmp(w, L"US") == 0, "GetGeoInfoW");
    CHECK(FoldStringW(MAP_FOLDDIGITS, L"\x0663\xFF14", -1, w, MAX_PATH) == 3 && wcscmp(w, L"34") == 0, "FoldStringW");
    CHECK(VerLanguageNameW(0x409, w, MAX_PATH) && wcscmp(w, L"English (United States)") == 0, "VerLanguageNameW");
    CHECK(GetNumberFormatEx(L"en-US", 0, L"1234.5", NULL, w, MAX_PATH) && wcscmp(w, L"1,234.50") == 0, "GetNumberFormatEx");
    CHECK(ConvertDefaultLocale(LOCALE_USER_DEFAULT) == 0x409, "ConvertDefaultLocale");
    CHECK(SetThreadLocale(0x409) && GetThreadLocale() == 0x409, "SetThreadLocale");
    /* sorted as Windows sorts names: case last, punctuation first */
    CHECK(lstrcmpA("a", "B") < 0 && lstrcmpA("a", "A") < 0 && lstrcmpiA("_x", "a") < 0, "lstrcmp's word sort");
    CHECK(CompareStringA(LOCALE_USER_DEFAULT, NORM_IGNORECASE, "abc", -1, "ABC", -1) == CSTR_EQUAL, "CompareStringA");
    return NULL;
}

/* PROCESSORS, VOLUMES, MAILSLOTS, THE MACHINE */
static const char *machine(void) {
    DWORD n = GetActiveProcessorCount(ALL_PROCESSOR_GROUPS), len = 0, cores = 0, got;
    CHECK(n && GetMaximumProcessorGroupCount() == 1, "GetActiveProcessorCount");
    GetLogicalProcessorInformation(NULL, &len);
    SYSTEM_LOGICAL_PROCESSOR_INFORMATION lpi[64];
    CHECK(len && len <= sizeof lpi && GetLogicalProcessorInformation(lpi, &len), "GetLogicalProcessorInformation");
    for (DWORD i = 0; i < len / sizeof lpi[0]; i++)
        cores += lpi[i].Relationship == RelationProcessorCore;
    CHECK(cores == n, "processor cores %lu of %lu", (unsigned long)cores, (unsigned long)n);
    len = 0;
    GetLogicalProcessorInformationEx(RelationGroup, NULL, &len);
    /* its records hold pointer-sized masks: aligned as they are */
    _Alignas(8) BYTE ex[256];
    CHECK(len && len <= sizeof ex && GetLogicalProcessorInformationEx(RelationGroup, (PSYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX)ex, &len) &&
              ((PSYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX)ex)->Group.ActiveGroupCount == 1,
          "GetLogicalProcessorInformationEx");
    GROUP_AFFINITY ga;
    CHECK(GetThreadGroupAffinity(GetCurrentThread(), &ga) && ga.Mask, "GetThreadGroupAffinity");
    FILETIME idle, kern, user;
    CHECK(GetSystemTimes(&idle, &kern, &user), "GetSystemTimes");
    ULONGLONG u1, u2;
    QueryUnbiasedInterruptTime(&u1);
    Sleep(20);
    QueryUnbiasedInterruptTime(&u2);
    CHECK(u2 > u1, "QueryUnbiasedInterruptTime");
    WCHAR vol[64], root[8], back[64], w[MAX_PATH];
    HANDLE fv = FindFirstVolumeW(vol, 64);
    CHECK(fv != INVALID_HANDLE_VALUE, "FindFirstVolumeW");
    FindVolumeClose(fv);
    CHECK(GetVolumePathNamesForVolumeNameW(vol, root, 8, &got) && root[1] == ':', "GetVolumePathNamesForVolumeNameW");
    CHECK(GetVolumeNameForVolumeMountPointW(root, back, 64) && wcscmp(back, vol) == 0, "GetVolumeNameForVolumeMountPointW");
    WCHAR vv[16];
    CHECK(GetVolumePathNameW(L"C:\\SYSTEM\\X.TXT", vv, 16) && wcscmp(vv, L"C:\\") == 0, "GetVolumePathNameW");
    HANDLE ms = CreateMailslotA("\\\\.\\mailslot\\ktest", 0, 0, NULL);
    CHECK(ms != INVALID_HANDLE_VALUE, "CreateMailslotA");
    CHECK(CreateMailslotA("\\\\.\\mailslot\\ktest", 0, 0, NULL) == INVALID_HANDLE_VALUE && GetLastError() == ERROR_ALREADY_EXISTS,
          "a mailslot twice");
    DWORD next = 0;
    CHECK(GetMailslotInfo(ms, NULL, &next, NULL, NULL) && next == MAILSLOT_NO_MESSAGE, "GetMailslotInfo");
    CloseHandle(ms);
    CHECK(GetComputerNameExW(ComputerNameDnsHostname, w, &(DWORD){MAX_PATH}) && w[0], "GetComputerNameExW");
    DWORD old;
    CHECK(SetThreadErrorMode(SEM_FAILCRITICALERRORS, &old) && GetErrorMode() == SEM_FAILCRITICALERRORS, "SetThreadErrorMode");
    SetErrorMode(old);
    DWORD handles = 0;
    CHECK(GetProcessHandleCount(GetCurrentProcess(), &handles), "GetProcessHandleCount");
    SYSTEM_POWER_STATUS ps;
    CHECK(GetSystemPowerStatus(&ps) && ps.ACLineStatus == 1, "GetSystemPowerStatus");
    REASON_CONTEXT rc = {POWER_REQUEST_CONTEXT_VERSION, POWER_REQUEST_CONTEXT_SIMPLE_STRING, {{0}}};
    HANDLE pr = PowerCreateRequest(&rc);
    CHECK(pr != INVALID_HANDLE_VALUE && PowerSetRequest(pr, PowerRequestDisplayRequired) &&
              PowerClearRequest(pr, PowerRequestDisplayRequired),
          "power requests");
    CloseHandle(pr);
    DYNAMIC_TIME_ZONE_INFORMATION tz;
    CHECK(GetDynamicTimeZoneInformation(&tz) != TIME_ZONE_ID_INVALID, "GetDynamicTimeZoneInformation");
    OSVERSIONINFOEXW v = {sizeof v};
    v.dwMajorVersion = 6;
    DWORDLONG m = VerSetConditionMask(0, VER_MAJORVERSION, VER_GREATER_EQUAL);
    CHECK(VerifyVersionInfoW(&v, VER_MAJORVERSION, m), "VerifyVersionInfoW 6+");
    v.dwMajorVersion = 99;
    CHECK(!VerifyVersionInfoW(&v, VER_MAJORVERSION, m), "VerifyVersionInfoW 99");
    USHORT pm = 1, nm = 0;
    CHECK(IsWow64Process2(GetCurrentProcess(), &pm, &nm) && pm == 0 && nm, "IsWow64Process2");
    char s[MAX_PATH];
    CHECK(GetSystemWow64DirectoryA(s, sizeof s) == 0, "GetSystemWow64Directory");
    CHECK(!IsBadStringPtrA("x", 1) && IsBadStringPtrA(NULL, 1), "IsBadStringPtrA");
    return NULL;
}

/* PROCESSES AND MODULES LISTED: ToolHelp, PSAPI, DBGHELP; jobs,
   attribute lists, delay loading, AVRT, TAPI by their DLL names */
static int module_count;

static BOOL CALLBACK on_module(PCSTR name, DWORD64 base, ULONG size, PVOID ctx) {
    (void)base, (void)size, (void)ctx;
    if (name && name[0])
        module_count++;
    return TRUE;
}

static const char *processes_listed(void) {
    HANDLE th = OpenThread(THREAD_ALL_ACCESS, FALSE, GetCurrentThreadId());
    CHECK(th && GetThreadId(th) == GetCurrentThreadId(), "OpenThread");
    PWSTR name = NULL;
    CHECK(SetThreadDescription(GetCurrentThread(), L"wt worker") == S_OK &&
              GetThreadDescription(th, &name) == S_OK && wcscmp(name, L"wt worker") == 0,
          "a thread's description");
    LocalFree(name);
    CloseHandle(th);
    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPALL, 0);
    THREADENTRY32 te = {sizeof te};
    BOOL mine = FALSE;
    for (BOOL ok = Thread32First(snap, &te); ok; ok = Thread32Next(snap, &te))
        if (te.th32ThreadID == GetCurrentThreadId() && te.th32OwnerProcessID == GetCurrentProcessId())
            mine = TRUE;
    CHECK(mine, "Thread32First");
    MODULEENTRY32 me = {sizeof me};
    CHECK(Module32First(snap, &me) && me.hModule == GetModuleHandleA(NULL) && strstr(me.szModule, "KERNEL"), "Module32First: %s",
          me.szModule);
    PROCESSENTRY32 pe = {sizeof pe};
    CHECK(Process32First(snap, &pe), "Process32First");
    CloseHandle(snap);
    HMODULE mods[32];
    DWORD got;
    WCHAR w[MAX_PATH];
    CHECK(EnumProcessModules(GetCurrentProcess(), mods, sizeof mods, &got) && got >= sizeof(HMODULE), "EnumProcessModules");
    CHECK(GetModuleBaseNameW(GetCurrentProcess(), NULL, w, MAX_PATH), "GetModuleBaseNameW");
    CHECK(EnumerateLoadedModules64(GetCurrentProcess(), on_module, NULL) && module_count, "EnumerateLoadedModules64");
    char s[MAX_PATH];
    CHECK(UnDecorateSymbolName("?draw@Shape@@QAEXXZ", s, sizeof s, UNDNAME_NAME_ONLY) && strcmp(s, "Shape::draw") == 0,
          "UnDecorateSymbolName: %s", s);
    SymSetOptions(SYMOPT_UNDNAME);
    CHECK(SymInitialize(GetCurrentProcess(), NULL, TRUE) && SymGetOptions() == SYMOPT_UNDNAME, "SymInitialize");
    SymCleanup(GetCurrentProcess());
    DWORD bt;
    GetModuleFileNameA(NULL, s, sizeof s);
    CHECK(!GetBinaryTypeA(s, &bt), "GetBinaryType of an .APP");
    HANDLE job = CreateJobObjectA(NULL, NULL);
    BOOL in = FALSE;
    CHECK(job && AssignProcessToJobObject(job, GetCurrentProcess()) && IsProcessInJob(GetCurrentProcess(), job, &in) && in,
          "AssignProcessToJobObject");
    struct {
        JOBOBJECT_BASIC_PROCESS_ID_LIST l;
        ULONG_PTR more[3];
    } ids;
    CHECK(QueryInformationJobObject(job, JobObjectBasicProcessIdList, &ids, sizeof ids, NULL) &&
              ids.l.NumberOfProcessIdsInList == 1 && ids.l.ProcessIdList[0] == GetCurrentProcessId(),
          "QueryInformationJobObject");
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION lim = {0};
    lim.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_BREAKAWAY_OK;
    CHECK(SetInformationJobObject(job, JobObjectExtendedLimitInformation, &lim, sizeof lim), "job limits");
    CloseHandle(job);
    SIZE_T size = 0;
    CHECK(!InitializeProcThreadAttributeList(NULL, 1, 0, &size) && size, "an attribute list's size");
    LPPROC_THREAD_ATTRIBUTE_LIST list = (LPPROC_THREAD_ATTRIBUTE_LIST)HeapAlloc(GetProcessHeap(), 0, size);
    HANDLE parent = GetCurrentProcess();
    CHECK(InitializeProcThreadAttributeList(list, 1, 0, &size) &&
              UpdateProcThreadAttribute(list, 0, PROC_THREAD_ATTRIBUTE_PARENT_PROCESS, &parent, sizeof parent, NULL, NULL),
          "an attribute list");
    DeleteProcThreadAttributeList(list);
    HeapFree(GetProcessHeap(), 0, list);
    /* delay loading: a descriptor laid out in memory as a linker's */
    static __attribute__((aligned(16))) unsigned char img[512];
    DWORD *desc = (DWORD *)img;
    desc[0] = 1;
    desc[1] = 64;
    desc[2] = 96;
    desc[3] = 128;
    desc[4] = 160;
    strcpy((char *)img + 64, "user32.dll");
    ULONG_PTR *iat = (ULONG_PTR *)(img + 128);
    ULONG_PTR *names = (ULONG_PTR *)(img + 160);
    names[0] = 192;
    strcpy((char *)img + 194, "GetSystemMetrics");
    void *fn = ResolveDelayLoadedAPI(img, desc, NULL, NULL, iat, 0);
    FARPROC want = GetProcAddress(LoadLibraryA("user32.dll"), "GetSystemMetrics");
    CHECK(fn && fn == (void *)want && iat[0] == (ULONG_PTR)want && *(HMODULE *)(img + 96), "ResolveDelayLoadedAPI");
    HMODULE avrt = LoadLibraryA("avrt.dll");
    CHECK(avrt && GetProcAddress(avrt, "AvSetMmThreadCharacteristicsW"), "AVRT by its name");
    DWORD task = 0;
    HANDLE mm = AvSetMmThreadCharacteristicsW(L"Pro Audio", &task);
    CHECK(mm && AvSetMmThreadPriority(mm, AVRT_PRIORITY_HIGH) && AvRevertMmThreadCharacteristics(mm), "AVRT");
    return NULL;
}

/* NTDLL: the version, statuses, a file by its NT name */
static const char *ntdll(void) {
    RTL_OSVERSIONINFOW ver;
    ver.dwOSVersionInfoSize = sizeof ver;
    CHECK(RtlGetVersion(&ver) == 0 && ver.dwMajorVersion == 10, "RtlGetVersion");
    CHECK(RtlNtStatusToDosError(0xC0000034) == ERROR_FILE_NOT_FOUND, "RtlNtStatusToDosError");
    char s[MAX_PATH];
    beside(s, "KTESTN.TMP");
    WCHAR nt[MAX_PATH] = L"\\??\\";
    MultiByteToWideChar(CP_ACP, 0, s, -1, nt + 4, MAX_PATH - 4);
    UNICODE_STRING us;
    RtlInitUnicodeString(&us, nt);
    OBJECT_ATTRIBUTES oa;
    InitializeObjectAttributes(&oa, &us, OBJ_CASE_INSENSITIVE, NULL, NULL);
    IO_STATUS_BLOCK io;
    HANDLE nf;
    CHECK(NtCreateFile(&nf, GENERIC_READ | GENERIC_WRITE, &oa, &io, NULL, 0, 0, FILE_OVERWRITE_IF, FILE_NON_DIRECTORY_FILE, NULL, 0) == 0,
          "NtCreateFile");
    CHECK(NtWriteFile(nf, NULL, NULL, NULL, &io, "hello", 5, NULL, NULL) == 0 && io.Information == 5, "NtWriteFile");
    struct {
        LARGE_INTEGER alloc, eof;
        ULONG links;
        BOOLEAN del, dir;
    } std_;
    CHECK(NtQueryInformationFile(nf, &io, &std_, sizeof std_, (FILE_INFORMATION_CLASS)5) == 0 && std_.eof.QuadPart == 5,
          "NtQueryInformationFile");
    CHECK(NtClose(nf) == 0, "NtClose");
    DeleteFileA(s);
    ULONG got = 0;
    BYTE sbi[64];
    CHECK(NtQuerySystemInformation(SystemBasicInformation, sbi, sizeof sbi, &got) == 0 && got, "NtQuerySystemInformation");
    return NULL;
}

/* ATOMS AND PIPES' STATE */
static const char *atoms_pipes(void) {
    char s[32];
    ATOM at = AddAtomA("ZigLocal");
    CHECK(at && FindAtomA("ziglocal") == at && GlobalFindAtomA("ZigLocal") == 0, "local atoms");
    CHECK(GetAtomNameA(at, s, sizeof s) == 8 && strcmp(s, "ZigLocal") == 0, "GetAtomNameA: %s", s);
    DeleteAtom(at);
    CHECK(FindAtomA("ZigLocal") == 0, "DeleteAtom");
    ATOM g = GlobalAddAtomA("ZigGlobal");
    CHECK(g && GlobalFindAtomA("ZIGGLOBAL") == g, "global atoms");
    GlobalDeleteAtom(g);
    HANDLE r, wr;
    CHECK(CreatePipe(&r, &wr, NULL, 0), "CreatePipe");
    DWORD flags = 9, out = 0, in = 0, inst = 0, mode = PIPE_READMODE_BYTE | PIPE_WAIT, n;
    CHECK(GetNamedPipeInfo(r, &flags, &out, &in, &inst) && out == 65536 && in == 65536, "GetNamedPipeInfo");
    CHECK(SetNamedPipeHandleState(r, &mode, NULL, NULL), "byte mode");
    mode = PIPE_READMODE_MESSAGE;
    CHECK(!SetNamedPipeHandleState(r, &mode, NULL, NULL), "message mode accepted");
    WriteFile(wr, "pq", 2, &n, NULL);
    DWORD avail = 0;
    CHECK(PeekNamedPipe(r, NULL, 0, NULL, &avail, NULL) && avail == 2, "PeekNamedPipe");
    CloseHandle(r);
    CloseHandle(wr);
    CHECK(!WaitNamedPipeA("\\\\.\\pipe\\none", 10) && GetLastError() == ERROR_FILE_NOT_FOUND, "WaitNamedPipeA");
    return NULL;
}

static const struct wt_case cases[] = {
    CASE(files),          CASE(processes),       CASE(threads),          CASE(memory),
    CASE(mapping),        CASE(libraries),       CASE(environment),      CASE(clocks),
    CASE(ini_files),      CASE(waitable_timers), CASE(completion_ports), CASE(thread_pool),
    CASE(fibers_exceptions), CASE(older_files),  CASE(console),          CASE(locales),
    CASE(machine),        CASE(processes_listed), CASE(ntdll),           CASE(atoms_pipes),
};

int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR cmd, int d) {
    (void)a, (void)b, (void)d;
    int code;
    if (sscanf(cmd, "child %d", &code) == 1) {
        printf("child says %d\n", code);
        fflush(stdout);
        return code;
    }
    return wt_main("KERNEL", cases, COUNT(cases));
}
