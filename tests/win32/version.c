/* VERSION: VERSION.ZDL as an About box or an installer reads a file's
   version: its size, the fixed part, the translation, a string; a
   file that isn't there */
#include <windows.h>
#include "wt.h"
#include "zdos.h"

ZDOS_PROGRAM_FLAGS(0); /* a text program */

static const char *versions(void) {
    /* VERSION.ZDL's own: 0.1.0.0 */
    const WCHAR *path = L"C:\\LIBS\\VERSION.ZDL";
    DWORD handle = 9;
    DWORD size = GetFileVersionInfoSizeW(path, &handle);
    CHECK(size > 0 && handle == 0, "GetFileVersionInfoSizeW");
    BYTE *block = HeapAlloc(GetProcessHeap(), 0, size);
    CHECK(GetFileVersionInfoW(path, 0, size, block), "GetFileVersionInfoW");
    VS_FIXEDFILEINFO *fixed = NULL;
    UINT len = 0;
    CHECK(VerQueryValueW(block, L"\\", (void **)&fixed, &len) && len == sizeof *fixed, "VerQueryValueW of \\");
    CHECK(fixed->dwSignature == 0xFEEF04BD && fixed->dwFileVersionMS == 0x00000001 && fixed->dwFileVersionLS == 0,
          "the fixed part %08lX %08lX", (unsigned long)fixed->dwFileVersionMS, (unsigned long)fixed->dwFileVersionLS);
    struct {
        WORD lang, cp;
    } *tr = NULL;
    CHECK(VerQueryValueW(block, L"\\VarFileInfo\\Translation", (void **)&tr, &len) && len >= 4, "the translation");
    WCHAR key[64];
    swprintf(key, 64, L"\\StringFileInfo\\%04x%04x\\FileVersion", tr->lang, tr->cp);
    WCHAR *text = NULL;
    CHECK(VerQueryValueW(block, key, (void **)&text, &len) && text && wcsncmp(text, L"0.1", 3) == 0, "the FileVersion string");
    CHECK(!VerQueryValueW(block, L"\\StringFileInfo\\040904b0\\NoSuchKey", (void **)&text, &len), "a missing key");
    HeapFree(GetProcessHeap(), 0, block);
    char a[MAX_PATH];
    GetModuleFileNameA(NULL, a, MAX_PATH);
    /* a program without a version: none, as Windows says it */
    CHECK(GetFileVersionInfoSizeA(a, NULL) == 0 && GetLastError() == ERROR_RESOURCE_TYPE_NOT_FOUND, "a program without a version");
    CHECK(GetFileVersionInfoSizeW(L"C:\\NO\\SUCH.ZDL", &handle) == 0 && GetLastError() == ERROR_FILE_NOT_FOUND, "a missing file");
    return NULL;
}

static const struct wt_case cases[] = {CASE(versions)};

int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR c, int d) {
    (void)a, (void)b, (void)c, (void)d;
    return wt_main("VERSION", cases, COUNT(cases));
}
