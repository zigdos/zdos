/* LEGACY: LEGACY.ZDL, the old calls programs still import from USER32,
   KERNEL32, GDI32 and TAPI32: DDE string and data handles, 16-bit era
   files, TAPI without lines, found through those DLLs' names
   (metafiles: not recorded yet) */
#include <windows.h>
#include <ddeml.h>
#include <dde.h>
#include <tapi.h>
#include "wt.h"
#include "zdos.h"

ZDOS_PROGRAM_FLAGS(0); /* a text program */

/* DDE: string handles (A and W, kept and freed), a data handle's
   bytes, packed lParams, no server to talk to */
static const char *dde(void) {
    DWORD inst = 0;
    CHECK(DdeInitializeW(&inst, NULL, APPCMD_CLIENTONLY, 0) == DMLERR_NO_ERROR, "DdeInitializeW");
    HSZ h = DdeCreateStringHandleW(inst, L"Topic", CP_WINUNICODE);
    WCHAR ws[16];
    char s[16];
    CHECK(h && DdeQueryStringW(inst, h, ws, 16, CP_WINUNICODE) == 5 && wcscmp(ws, L"Topic") == 0, "DdeQueryStringW");
    CHECK(DdeQueryStringA(inst, h, s, sizeof s, CP_WINANSI) == 5 && strcmp(s, "Topic") == 0, "DdeQueryStringA of a W handle");
    CHECK(DdeKeepStringHandle(inst, h) && DdeFreeStringHandle(inst, h) && DdeQueryStringA(inst, h, s, sizeof s, 0) == 5,
          "DdeKeepStringHandle");
    DdeFreeStringHandle(inst, h);
    CHECK(DdeQueryStringA(inst, h, s, sizeof s, 0) == 0, "a freed string handle");
    CHECK(DdeConnect(inst, NULL, NULL, NULL) == NULL && DdeGetLastError(inst) == DMLERR_NO_CONV_ESTABLISHED, "DdeConnect");
    HDDEDATA dh = DdeCreateDataHandle(inst, (LPBYTE) "xxhello", 6, 2, NULL, CF_TEXT, 0);
    DWORD n = 0;
    LPBYTE p = DdeAccessData(dh, &n);
    CHECK(dh && p && n == 6 && memcmp(p, "hello", 6) == 0, "DdeAccessData");
    DdeUnaccessData(dh);
    CHECK(DdeGetData(dh, NULL, 0, 0) == 6 && DdeGetData(dh, (LPBYTE)s, sizeof s, 1) == 5 && strcmp(s, "ello") == 0, "DdeGetData");
    CHECK(DdeFreeDataHandle(dh), "DdeFreeDataHandle");
    DdeUninitialize(inst);
    inst = 0;
    CHECK(DdeInitializeA(&inst, NULL, APPCMD_CLIENTONLY, 0) == DMLERR_NO_ERROR, "DdeInitializeA");
    HSZ h1 = DdeCreateStringHandleA(inst, "Battle", CP_WINANSI);
    HSZ h2 = DdeCreateStringHandleA(inst, "BATTLE", CP_WINANSI);
    CHECK(DdeQueryStringA(inst, h1, s, sizeof s, CP_WINANSI) == 6 && DdeCmpStringHandles(h1, h2) == 0, "A handles, any case");
    CHECK(DdeConnectList(inst, h1, h1, NULL, NULL) == NULL && DdeGetLastError(inst) == DMLERR_NO_CONV_ESTABLISHED,
          "DdeConnectList");
    DdeFreeStringHandle(inst, h1);
    DdeFreeStringHandle(inst, h2);
    DdeUninitialize(inst);
    LPARAM lp = PackDDElParam(WM_DDE_ACK, 7, 9);
    UINT_PTR lo = 0, hi = 0;
    CHECK(UnpackDDElParam(WM_DDE_ACK, lp, &lo, &hi) && lo == 7 && hi == 9 && FreeDDElParam(WM_DDE_ACK, lp), "PackDDElParam");
    return NULL;
}

/* 16-BIT ERA FILES beside the program */
static const char *files_16bit(void) {
    char path[MAX_PATH], s[8];
    beside(path, "LEGACY.TXT");
    OFSTRUCT of;
    HFILE f = OpenFile(path, &of, OF_CREATE | OF_WRITE);
    CHECK(f != HFILE_ERROR && _lwrite(f, "hello", 5) == 5 && _lclose(f) == 0, "OpenFile create");
    f = _lopen(path, OF_READ);
    CHECK(f != HFILE_ERROR && _lread(f, s, 5) == 5 && memcmp(s, "hello", 5) == 0, "_lopen, _lread");
    CHECK(_llseek(f, 1, 0) == 1 && _lread(f, s, 2) == 2 && memcmp(s, "el", 2) == 0, "_llseek");
    _lclose(f);
    f = _lcreat(path, 0);
    CHECK(f != HFILE_ERROR && _hwrite(f, "abc", 3) == 3 && _lclose(f) == 0, "_lcreat truncates, _hwrite");
    f = _lopen(path, OF_READ);
    CHECK(_hread(f, s, sizeof s) == 3, "_hread after _lcreat");
    _lclose(f);
    CHECK(OpenFile(path, &of, OF_EXIST) != HFILE_ERROR && OpenFile(path, &of, OF_DELETE) != HFILE_ERROR &&
              OpenFile(path, &of, OF_EXIST) == HFILE_ERROR,
          "OpenFile exist, delete");
    return NULL;
}

/* TAPI: no lines; the calls found by their DLLs' names */
static const char *tapi_partners(void) {
    HMODULE tapi = LoadLibraryA("TAPI32.DLL");
    LONG(WINAPI * line_init)(LPHLINEAPP, HINSTANCE, LINECALLBACK, LPCSTR, LPDWORD) =
        (LONG(WINAPI *)(LPHLINEAPP, HINSTANCE, LINECALLBACK, LPCSTR, LPDWORD))GetProcAddress(tapi, "lineInitialize");
    HLINEAPP app = NULL;
    DWORD lines = 99;
    CHECK(line_init && line_init(&app, NULL, NULL, "LEGACY", &lines) == 0 && lines == 0 && app, "lineInitialize");
    HLINE line;
    CHECK(lineOpenA(app, 0, &line, 0x20000, 0, 0, 0, 0, NULL) == (LONG)LINEERR_BADDEVICEID, "lineOpenA");
    lineShutdown(app);
    CHECK(GetProcAddress(LoadLibraryA("USER32.DLL"), "DdeInitializeA") && GetProcAddress(LoadLibraryA("KERNEL32.DLL"), "_lopen") &&
              GetProcAddress(LoadLibraryA("GDI32.DLL"), "CloseMetaFile"),
          "LEGACY's calls by their DLLs' names");
    return NULL;
}

static const struct wt_case cases[] = {CASE(dde), CASE(files_16bit), CASE(tapi_partners)};

int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR c, int d) {
    (void)a, (void)b, (void)c, (void)d;
    return wt_main("LEGACY", cases, COUNT(cases));
}
