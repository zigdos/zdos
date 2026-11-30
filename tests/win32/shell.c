/* SHELL: SHELL.ZDL as programs use it: known folders (settings,
   documents), a folder tree copied, moved and deleted by
   SHFileOperation, a program started and waited for, files' types and
   icons, the desktop folder's paths, network connections, free space.
   Run with "child N" by itself: ends with N */
#include <windows.h>
#include <shellapi.h>
#include <commctrl.h>
#include <shlobj.h>
#include <knownfolders.h>
#include <winnetwk.h>
#include <commoncontrols.h>
#include "wt.h"
#include "zdos.h"

ZDOS_PROGRAM_FLAGS(0); /* a text program */

static int is_dir(const WCHAR *p) {
    DWORD a = GetFileAttributesW(p);
    return a != INVALID_FILE_ATTRIBUTES && (a & FILE_ATTRIBUTE_DIRECTORY);
}

/* KNOWN FOLDERS: where a program keeps its settings and documents */
static const char *folders(void) {
    WCHAR p[MAX_PATH], q[MAX_PATH];
    CHECK(SHGetFolderPathW(NULL, CSIDL_APPDATA | CSIDL_FLAG_CREATE, NULL, 0, p) == S_OK && is_dir(p), "CSIDL_APPDATA: %ls", p);
    CHECK(SHGetFolderPathW(NULL, CSIDL_PERSONAL, NULL, 0, p) == S_OK && p[1] == L':', "CSIDL_PERSONAL");
    PWSTR known = NULL;
    CHECK(SHGetKnownFolderPath(&FOLDERID_LocalAppData, 0, NULL, &known) == S_OK, "SHGetKnownFolderPath");
    GetEnvironmentVariableW(L"LOCALAPPDATA", q, MAX_PATH);
    CHECK(_wcsicmp(known, q) == 0, "FOLDERID_LocalAppData %ls, LOCALAPPDATA %ls", known, q);
    CoTaskMemFree(known);
    CHECK(SHGetSpecialFolderPathW(NULL, p, CSIDL_DESKTOPDIRECTORY, FALSE), "SHGetSpecialFolderPathW");
    PIDLIST_ABSOLUTE id = NULL;
    CHECK(SHGetSpecialFolderLocation(NULL, CSIDL_APPDATA, &id) == S_OK && id, "SHGetSpecialFolderLocation");
    CHECK(SHGetPathFromIDListW(id, q) && SHGetFolderPathW(NULL, CSIDL_APPDATA, NULL, 0, p) == S_OK && _wcsicmp(p, q) == 0,
          "SHGetPathFromIDListW");
    ILFree(id);
    CHECK(SHGetFolderPathW(NULL, 0x7777, NULL, 0, p) != S_OK, "an unknown CSIDL");
    return NULL;
}

/* FILE OPERATIONS: a tree made, copied, moved, deleted */
static const char *file_operations(void) {
    WCHAR base[MAX_PATH], tree[MAX_PATH], f[MAX_PATH];
    GetModuleFileNameW(NULL, base, MAX_PATH);
    *wcsrchr(base, L'\\') = 0;
    swprintf(tree, MAX_PATH, L"%ls\\SHTREE\\a\\b", base);
    int made = SHCreateDirectoryExW(NULL, tree, NULL);
    CHECK(made == ERROR_SUCCESS && is_dir(tree), "SHCreateDirectoryExW %d: %ls", made, tree);
    CHECK(SHCreateDirectoryExW(NULL, tree, NULL) == ERROR_ALREADY_EXISTS, "made twice");
    swprintf(f, MAX_PATH, L"%ls\\x.txt", tree);
    HANDLE h = CreateFileW(f, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, 0, NULL);
    DWORD n;
    WriteFile(h, "x", 1, &n, NULL);
    CloseHandle(h);
    WCHAR from[MAX_PATH + 1] = {0}, to[MAX_PATH + 1] = {0};
    swprintf(from, MAX_PATH, L"%ls\\SHTREE", base);
    swprintf(to, MAX_PATH, L"%ls\\SHCOPY", base);
    SHFILEOPSTRUCTW op = {0};
    op.wFunc = FO_COPY;
    op.pFrom = from;
    op.pTo = to;
    op.fFlags = FOF_SILENT | FOF_NOCONFIRMATION | FOF_NOERRORUI | FOF_NOCONFIRMMKDIR;
    CHECK(SHFileOperationW(&op) == 0 && !op.fAnyOperationsAborted, "FO_COPY");
    swprintf(f, MAX_PATH, L"%ls\\SHCOPY\\a\\b\\x.txt", base);
    CHECK(GetFileAttributesW(f) != INVALID_FILE_ATTRIBUTES, "the copy's file");
    WCHAR moved[MAX_PATH + 1] = {0};
    swprintf(moved, MAX_PATH, L"%ls\\SHMOVED", base);
    op.wFunc = FO_MOVE;
    op.pFrom = to;
    op.pTo = moved;
    CHECK(SHFileOperationW(&op) == 0 && !is_dir(to) && is_dir(moved), "FO_MOVE");
    WCHAR both[2 * MAX_PATH + 2] = {0};
    size_t k = wcslen(from) + 1;
    wcscpy(both, from);
    wcscpy(both + k, moved); /* two names, then the double zero */
    op.wFunc = FO_DELETE;
    op.pFrom = both;
    op.pTo = NULL;
    CHECK(SHFileOperationW(&op) == 0 && !is_dir(from) && !is_dir(moved), "FO_DELETE of two trees");
    return NULL;
}

/* STARTING A PROGRAM: this one again, waited for; a missing one */
static const char *execute(void) {
    WCHAR self[MAX_PATH];
    GetModuleFileNameW(NULL, self, MAX_PATH);
    SHELLEXECUTEINFOW sei = {sizeof sei};
    sei.fMask = SEE_MASK_NOCLOSEPROCESS | SEE_MASK_FLAG_NO_UI;
    sei.lpFile = self;
    sei.lpParameters = L"child 3";
    sei.nShow = SW_HIDE;
    CHECK(ShellExecuteExW(&sei) && sei.hProcess, "ShellExecuteExW");
    CHECK(WaitForSingleObject(sei.hProcess, 10000) == WAIT_OBJECT_0, "the program didn't end");
    DWORD code = 0;
    CHECK(GetExitCodeProcess(sei.hProcess, &code) && code == 3, "its exit code %lu", (unsigned long)code);
    CloseHandle(sei.hProcess);
    INT_PTR r = (INT_PTR)ShellExecuteW(NULL, L"open", L"C:\\NO\\SUCH.APP", NULL, NULL, SW_SHOW);
    CHECK(r <= 32, "a missing program started: %ld", (long)r);
    return NULL;
}

/* FILES' TYPES AND ICONS, THE DESKTOP FOLDER */
static const char *file_info(void) {
    SHFILEINFOW fi;
    memset(&fi, 0, sizeof fi);
    CHECK(SHGetFileInfoW(L".txt", FILE_ATTRIBUTE_NORMAL, &fi, sizeof fi, SHGFI_USEFILEATTRIBUTES | SHGFI_TYPENAME) && fi.szTypeName[0],
          "a .txt file's type name");
    HIMAGELIST il = (HIMAGELIST)SHGetFileInfoW(L"C:\\", 0, &fi, sizeof fi, SHGFI_SYSICONINDEX | SHGFI_SMALLICON);
    CHECK(il != NULL, "the system image list");
    memset(&fi, 0, sizeof fi);
    CHECK(SHGetFileInfoW(L"C:\\SYSTEM", 0, &fi, sizeof fi, SHGFI_ATTRIBUTES | SHGFI_DISPLAYNAME) && (fi.dwAttributes & SFGAO_FOLDER),
          "a folder's attributes");
    CHECK(SHGetFileInfoW(L"C:\\SYSTEM", 0, &fi, sizeof fi, SHGFI_ICON | SHGFI_SMALLICON) && fi.hIcon, "an icon");
    DestroyIcon(fi.hIcon);
    IShellFolder *desk = NULL;
    CHECK(SHGetDesktopFolder(&desk) == S_OK && desk, "SHGetDesktopFolder");
    PIDLIST_RELATIVE id = NULL;
    ULONG eaten = 0;
    CHECK(desk->lpVtbl->ParseDisplayName(desk, NULL, NULL, L"C:\\SYSTEM", &eaten, &id, NULL) == S_OK && id, "ParseDisplayName");
    WCHAR back[MAX_PATH];
    CHECK(SHGetPathFromIDListW((PCIDLIST_ABSOLUTE)id, back) && _wcsicmp(back, L"C:\\SYSTEM") == 0, "the path back: %ls", back);
    ILFree(id);
    desk->lpVtbl->Release(desk);
    SHSTOCKICONINFO info;
    memset(&info, 0, sizeof info);
    info.cbSize = sizeof info;
    CHECK(SHGetStockIconInfo(SIID_FOLDER, SHGSI_SYSICONINDEX, &info) == S_OK && info.iSysImageIndex >= 0 && info.szPath[0],
          "SHGetStockIconInfo");
    return NULL;
}

/* NETWORK CONNECTIONS (none), FREE SPACE, THE SHELL'S ALLOCATOR */
static const char *odds(void) {
    WCHAR remote[MAX_PATH];
    DWORD n = MAX_PATH;
    CHECK(WNetGetConnectionW(L"C:", remote, &n) == ERROR_NOT_CONNECTED, "WNetGetConnectionW");
    ULARGE_INTEGER avail, total, free_;
    CHECK(SHGetDiskFreeSpaceExW(L"C:\\", &avail, &total, &free_) && total.QuadPart, "SHGetDiskFreeSpaceExW");
    IMalloc *m = NULL;
    CHECK(SHGetMalloc(&m) == S_OK && m, "SHGetMalloc");
    m->lpVtbl->Release(m);
    return NULL;
}

/* THE SYSTEM LISTS as IImageList (a file manager's icons), the
   taskbar's progress, a known folder into a buffer, the program's
   application ID */
static const char *shell_objects(void) {
    IImageList *small = NULL;
    CHECK(SHGetImageList(SHIL_SMALL, &IID_IImageList, (void **)&small) == S_OK && small, "SHGetImageList");
    int n = 0, cx = 0, cy = 0;
    CHECK(small->lpVtbl->GetImageCount(small, &n) == S_OK && n > 0, "GetImageCount: %d", n);
    CHECK(small->lpVtbl->GetIconSize(small, &cx, &cy) == S_OK && cx >= 16 && cx == cy, "GetIconSize: %d", cx);
    SHFILEINFOW fi;
    HIMAGELIST sys = (HIMAGELIST)SHGetFileInfoW(L"C:\\", 0, &fi, sizeof fi, SHGFI_SYSICONINDEX | SHGFI_SMALLICON);
    HICON icon = NULL;
    CHECK(sys && small->lpVtbl->GetIcon(small, fi.iIcon, ILD_NORMAL, &icon) == S_OK && icon, "the drive's icon");
    DestroyIcon(icon);
    small->lpVtbl->Release(small);
    CoInitialize(NULL);
    ITaskbarList3 *tb = NULL;
    CHECK(CoCreateInstance(&CLSID_TaskbarList, NULL, CLSCTX_INPROC_SERVER, &IID_ITaskbarList3, (void **)&tb) == S_OK && tb,
          "CLSID_TaskbarList");
    CHECK(tb->lpVtbl->HrInit(tb) == S_OK && tb->lpVtbl->SetProgressState(tb, NULL, TBPF_NORMAL) == S_OK &&
              tb->lpVtbl->SetProgressValue(tb, NULL, 30, 100) == S_OK,
          "ITaskbarList3's progress");
    tb->lpVtbl->Release(tb);
    CoUninitialize();
    WCHAR ex[MAX_PATH];
    PWSTR known = NULL;
    CHECK(SHGetFolderPathEx(&FOLDERID_Documents, 0, NULL, ex, MAX_PATH) == S_OK &&
              SHGetKnownFolderPath(&FOLDERID_Documents, 0, NULL, &known) == S_OK && wcscmp(ex, known) == 0,
          "SHGetFolderPathEx: %ls", ex);
    CoTaskMemFree(known);
    CHECK(SHGetFolderPathEx(&FOLDERID_Documents, 0, NULL, ex, 3) == HRESULT_FROM_WIN32(ERROR_INSUFFICIENT_BUFFER),
          "SHGetFolderPathEx's short buffer");
    CHECK(IsUserAnAdmin() == TRUE, "IsUserAnAdmin (root)");
    PWSTR id = NULL;
    CHECK(GetCurrentProcessExplicitAppUserModelID(&id) == E_FAIL, "no application ID yet");
    CHECK(SetCurrentProcessExplicitAppUserModelID(L"ZDOS.Tests.Shell") == S_OK &&
              GetCurrentProcessExplicitAppUserModelID(&id) == S_OK && wcscmp(id, L"ZDOS.Tests.Shell") == 0,
          "the application ID");
    CoTaskMemFree(id);
    return NULL;
}

static const struct wt_case cases[] = {CASE(folders), CASE(file_operations), CASE(execute), CASE(file_info), CASE(odds),
                                       CASE(shell_objects)};

int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR cmd, int d) {
    (void)a, (void)b, (void)d;
    int code;
    if (sscanf(cmd, "child %d", &code) == 1)
        return code;
    CoInitialize(NULL);
    int r = wt_main("SHELL", cases, COUNT(cases));
    CoUninitialize();
    return r;
}
