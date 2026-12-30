// What the engine expects of Windows and ZDOS's SDK lacks
#include <initguid.h>
#include <zdos.h>

ZDOS_PROGRAM_FLAGS(ZDOS_PROGRAM_GUI | ZDOS_PROGRAM_DPI_AWARE);

const GUID IID_IDirectSoundFXI3DL2Reverb = { 0x4b166a6a, 0x0d66, 0x43f3, { 0x80, 0xe3, 0xee, 0x62, 0x80, 0xde, 0xe1, 0xa4 } };

BOOL (WINAPI *pShell_NotifyIconW)(DWORD, void *);

int _stat(const char *path, struct _stat *out) {
    struct stat s;
    if (stat(path, &s) != 0) return -1;
    out->st_mtim = s.st_mtim;
    return 0;
}

int _wstat(const wchar_t *path, struct _stat *out) {
    char name[1024];
    if (!WideCharToMultiByte(CP_UTF8, 0, path, -1, name, sizeof(name), NULL, NULL)) return -1;
    return _stat(name, out);
}
