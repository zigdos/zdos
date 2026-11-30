/* SHLWAPI: SHLWAPI.ZDL's calls that need the system (its paths and
   strings are zig build test's): files and folders by path, settings
   by SHSetValue and SHGetValue, file streams */
#include <windows.h>
#include <shlwapi.h>
#include <stdint.h>
#include "wt.h"
#include "zdos.h"

ZDOS_PROGRAM_FLAGS(0); /* a text program */

static const char *paths_on_disk(void) {
    WCHAR self[MAX_PATH], dir[MAX_PATH];
    GetModuleFileNameW(NULL, self, MAX_PATH);
    CHECK(PathFileExistsW(self) && !PathFileExistsW(L"C:\\NO\\SUCH.TXT"), "PathFileExistsW");
    CHECK(PathIsDirectoryW(L"C:\\SYSTEM") && !PathIsDirectoryW(self), "PathIsDirectoryW");
    wcscpy(dir, self);
    PathRemoveFileSpecW(dir);
    PathAppendW(dir, L"SHEMPTY");
    CreateDirectoryW(dir, NULL);
    CHECK(PathIsDirectoryEmptyW(dir), "PathIsDirectoryEmptyW");
    RemoveDirectoryW(dir);
    WCHAR find[MAX_PATH] = L"COMMAND.APP";
    CHECK(PathFindOnPathW(find, NULL) && wcschr(find, L'\\'), "PathFindOnPathW: %ls", find);
    return NULL;
}

static const char *settings(void) {
    const WCHAR *key = L"Software\\ZDOSTEST\\Shlwapi";
    SHDeleteKeyW(HKEY_CURRENT_USER, L"Software\\ZDOSTEST");
    DWORD v = 7;
    CHECK(SHSetValueW(HKEY_CURRENT_USER, key, L"Level", REG_DWORD, &v, 4) == 0, "SHSetValueW DWORD");
    CHECK(SHSetValueW(HKEY_CURRENT_USER, key, L"Name", REG_SZ, L"Zig", 8) == 0, "SHSetValueW text");
    DWORD type = 0, got = 0, size = 4;
    CHECK(SHGetValueW(HKEY_CURRENT_USER, key, L"Level", &type, &got, &size) == 0 && type == REG_DWORD && got == 7, "SHGetValueW");
    WCHAR s[16];
    size = sizeof s;
    CHECK(SHRegGetValueW(HKEY_CURRENT_USER, key, L"Name", SRRF_RT_REG_SZ, NULL, s, &size) == 0 && wcscmp(s, L"Zig") == 0,
          "SHRegGetValueW");
    size = 4;
    CHECK(SHRegGetValueW(HKEY_CURRENT_USER, key, L"Name", SRRF_RT_REG_DWORD, NULL, &got, &size) != 0, "SHRegGetValueW's type check");
    CHECK(SHDeleteValueW(HKEY_CURRENT_USER, key, L"Level") == 0 &&
              SHGetValueW(HKEY_CURRENT_USER, key, L"Level", NULL, NULL, NULL) == ERROR_FILE_NOT_FOUND,
          "SHDeleteValueW");
    CHECK(SHDeleteKeyW(HKEY_CURRENT_USER, L"Software\\ZDOSTEST") == 0, "SHDeleteKeyW with its subkeys");
    HKEY k;
    CHECK(RegOpenKeyExW(HKEY_CURRENT_USER, key, 0, KEY_READ, &k) == ERROR_FILE_NOT_FOUND, "the keys gone");
    return NULL;
}

static const char *file_streams(void) {
    WCHAR path[MAX_PATH];
    GetModuleFileNameW(NULL, path, MAX_PATH);
    PathRemoveFileSpecW(path);
    PathAppendW(path, L"SHSTREAM.BIN");
    IStream *s = NULL;
    CHECK(SHCreateStreamOnFileEx(path, STGM_CREATE | STGM_WRITE, FILE_ATTRIBUTE_NORMAL, TRUE, NULL, &s) == S_OK, "a stream to write");
    ULONG n = 0;
    CHECK(s->lpVtbl->Write(s, "stream data", 11, &n) == S_OK && n == 11, "IStream::Write");
    s->lpVtbl->Release(s);
    CHECK(SHCreateStreamOnFileW(path, STGM_READ, &s) == S_OK, "SHCreateStreamOnFileW");
    STATSTG st;
    char buf[16] = {0};
    CHECK(s->lpVtbl->Stat(s, &st, STATFLAG_NONAME) == S_OK && st.cbSize.QuadPart == 11, "IStream::Stat");
    CHECK(s->lpVtbl->Read(s, buf, sizeof buf, &n) == S_OK && n == 11 && memcmp(buf, "stream data", 11) == 0, "IStream::Read");
    s->lpVtbl->Release(s);
    CHECK(SHCreateStreamOnFileW(L"C:\\NO\\SUCH.BIN", STGM_READ, &s) != S_OK, "a missing file's stream");
    DeleteFileW(path);
    return NULL;
}

/* WNSPRINTF as Windows' own programs reach it: by GetProcAddress, in
   Windows' calling convention; the size limit with the terminator */
#if defined(__x86_64__)
#define WIN_CONV __attribute__((ms_abi))
#else
#define WIN_CONV
#endif
/* an argument's slot: pointer-sized (8 bytes on x64 and ARM64) */
typedef uintptr_t slot_t;
typedef int(WIN_CONV *wnsp_a)(char *, int, const char *, ...);
typedef int(WIN_CONV *wnsp_w)(WCHAR *, int, const WCHAR *, ...);
typedef int(WINAPI *wvnsp_a)(char *, int, const char *, const void *);

static const char *wnsprintf_(void) {
    HMODULE shl = LoadLibraryA("SHLWAPI.DLL");
    wnsp_a na = (wnsp_a)GetProcAddress(shl, "wnsprintfA");
    wnsp_w nw = (wnsp_w)GetProcAddress(shl, "wnsprintfW");
    wvnsp_a vna = (wvnsp_a)GetProcAddress(shl, "wvnsprintfA");
    CHECK(na && nw && vna, "GetProcAddress");
    char s[64];
    WCHAR ws[64];
    int n = na(s, sizeof s, "%s-%d-%x-%c-%u-%s-%d", "a", 1, 0x2b, 'c', 4u, "five", -6);
    CHECK(strcmp(s, "a-1-2b-c-4-five--6") == 0 && n == 18, "wnsprintfA: %s", s);
    n = na(s, 5, "%s", "abcdefgh");
    CHECK(strcmp(s, "abcd") == 0 && n == 4, "wnsprintfA's limit: %s", s);
    CHECK(na(s, 0, "x") == -1, "wnsprintfA size 0");
    n = nw(ws, 64, L"%d:%s", 42, L"w");
    CHECK(n == 4 && ws[0] == '4' && ws[3] == 'w', "wnsprintfW");
    slot_t args[2] = {(slot_t)5, (slot_t)(uintptr_t) "x"};
    n = vna(s, sizeof s, "%d%s", args);
    CHECK(strcmp(s, "5x") == 0 && n == 2, "wvnsprintfA: %s", s);
    return NULL;
}

static const struct wt_case cases[] = {CASE(paths_on_disk), CASE(settings), CASE(file_streams), CASE(wnsprintf_)};

int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR c, int d) {
    (void)a, (void)b, (void)c, (void)d;
    return wt_main("SHLWAPI", cases, COUNT(cases));
}
