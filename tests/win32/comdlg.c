/* COMDLG: COMDLG.ZDL as programs use it, run under ZWIN: the Open
   and Save dialogs, colour and font, answered from another thread as
   a user would (OK, Cancel); results and CommDlgExtendedError; file
   titles */
#include <windows.h>
#include <commdlg.h>
#include "wt.h"
#include "zdos.h"

ZDOS_PROGRAM_FLAGS(0); /* a text program: its windows under ZWIN */

static DWORD main_thread;

/* The main thread's visible window, once there (by its title if
   there is one, up to a minute on a slow machine), gets WM_COMMAND id
   (a dialog's button pressed), again each second while it stays */
struct press {
    UINT id;
    const WCHAR *title;
};

static BOOL CALLBACK first_visible(HWND h, LPARAM lp) {
    if (IsWindowVisible(h)) {
        *(HWND *)lp = h;
        return FALSE;
    }
    return TRUE;
}

static DWORD WINAPI presser(LPVOID arg) {
    struct press *p = arg;
    for (int i = 0; i < 1200; i++) {
        Sleep(50);
        HWND h = p->title ? FindWindowW(NULL, p->title) : NULL;
        if (!h)
            EnumThreadWindows(main_thread, first_visible, (LPARAM)&h);
        if (!h)
            continue;
        Sleep(150);
        for (int k = 0; k < 30 && IsWindow(h); k++) {
            PostMessageW(h, WM_COMMAND, MAKEWPARAM(p->id, BN_CLICKED), 0);
            for (int w = 0; w < 20 && IsWindow(h); w++)
                Sleep(50);
        }
        return 1;
    }
    return 0;
}

static HANDLE press_later(struct press *p) { return CreateThread(NULL, 0, presser, p, 0, NULL); }

static void joined(HANDLE t) {
    WaitForSingleObject(t, 120000);
    CloseHandle(t);
}

/* OPEN: cancelled; then OK on a file named beforehand */
static const char *open_file(void) {
    WCHAR file[MAX_PATH] = L"";
    OPENFILENAMEW of = {sizeof of};
    of.lpstrFile = file;
    of.nMaxFile = MAX_PATH;
    of.lpstrFilter = L"Programs\0*.APP\0All files\0*.*\0";
    of.lpstrTitle = L"WT Open";
    of.Flags = OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST | OFN_EXPLORER;
    static struct press cancel = {IDCANCEL, L"WT Open"};
    HANDLE t = press_later(&cancel);
    BOOL r = GetOpenFileNameW(&of);
    joined(t);
    CHECK(!r && CommDlgExtendedError() == 0, "cancelled: %d, error %lu", r, (unsigned long)CommDlgExtendedError());
    GetModuleFileNameW(NULL, file, MAX_PATH);
    static struct press ok = {IDOK, L"WT Open"};
    t = press_later(&ok);
    r = GetOpenFileNameW(&of);
    joined(t);
    CHECK(r, "OK on an existing file: error %lu", (unsigned long)CommDlgExtendedError());
    WCHAR self[MAX_PATH];
    GetModuleFileNameW(NULL, self, MAX_PATH);
    CHECK(_wcsicmp(file, self) == 0, "the file chosen: %ls", file);
    CHECK(of.nFileOffset > 0 && _wcsicmp(file + of.nFileOffset, wcsrchr(self, L'\\') + 1) == 0, "nFileOffset");
    CHECK(of.nFileExtension > of.nFileOffset && _wcsicmp(file + of.nFileExtension, L"APP") == 0, "nFileExtension");
    return NULL;
}

/* SAVE: the default extension added to a name typed beforehand */
static const char *save_file(void) {
    WCHAR file[MAX_PATH] = L"notes";
    OPENFILENAMEW of = {sizeof of};
    of.lpstrFile = file;
    of.nMaxFile = MAX_PATH;
    of.lpstrFilter = L"Text\0*.txt\0";
    of.lpstrDefExt = L"txt";
    of.lpstrTitle = L"WT Save";
    of.Flags = OFN_OVERWRITEPROMPT | OFN_EXPLORER;
    static struct press ok = {IDOK, L"WT Save"};
    HANDLE t = press_later(&ok);
    BOOL r = GetSaveFileNameW(&of);
    joined(t);
    CHECK(r, "GetSaveFileNameW: error %lu", (unsigned long)CommDlgExtendedError());
    size_t n = wcslen(file);
    CHECK(n > 10 && _wcsicmp(file + n - 10, L"\\notes.txt") == 0, "the name with its extension: %ls", file);
    return NULL;
}

/* COLOUR, FONT: OK keeps the colour given; Cancel says nothing wrong */
static const char *colour_font(void) {
    static COLORREF custom[16];
    CHOOSECOLORW cc = {sizeof cc};
    cc.rgbResult = RGB(10, 20, 30);
    cc.lpCustColors = custom;
    cc.Flags = CC_RGBINIT | CC_FULLOPEN;
    static struct press ok = {IDOK, NULL};
    HANDLE t = press_later(&ok);
    BOOL r = ChooseColorW(&cc);
    joined(t);
    CHECK(r && cc.rgbResult == RGB(10, 20, 30), "ChooseColorW: %d %06lX", r, (unsigned long)cc.rgbResult);
    LOGFONTW lf = {0};
    lf.lfHeight = -12;
    wcscpy(lf.lfFaceName, L"Arial");
    CHOOSEFONTW cf = {sizeof cf};
    cf.lpLogFont = &lf;
    cf.Flags = CF_INITTOLOGFONTSTRUCT | CF_SCREENFONTS;
    static struct press cancel = {IDCANCEL, NULL};
    t = press_later(&cancel);
    r = ChooseFontW(&cf);
    joined(t);
    CHECK(!r && CommDlgExtendedError() == 0, "ChooseFontW cancelled: %d, error %lu", r, (unsigned long)CommDlgExtendedError());
    return NULL;
}

/* FILE TITLES: the name part, and the size when short */
static const char *file_titles(void) {
    char s[64];
    CHECK(GetFileTitleA("C:\\GAMES\\UT.EXE", s, sizeof s) == 0 && strcmp(s, "UT.EXE") == 0, "GetFileTitleA: %s", s);
    CHECK(GetFileTitleA("C:\\GAMES\\UT.EXE", s, 3) == 7, "GetFileTitleA's size");
    WCHAR w[64];
    CHECK(GetFileTitleW(L"D:\\a b\\c.txt", w, 64) == 0 && wcscmp(w, L"c.txt") == 0, "GetFileTitleW");
    return NULL;
}

static const struct wt_case cases[] = {CASE(file_titles), CASE(open_file), CASE(save_file), CASE(colour_font)};

int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR c, int d) {
    (void)a, (void)b, (void)c, (void)d;
    main_thread = GetCurrentThreadId();
    return wt_main("COMDLG", cases, COUNT(cases));
}
