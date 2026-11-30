/* GUIRUN: the window suites, one after another, under ZWIN (started
   as \SYSTEM\ZWIN D:\GUIRUN); each waited for two minutes at most,
   then ended and said so; "GUIRUN DONE" in RESULTS.TXT after them */
#include <windows.h>
#include "wt.h"
#include "zdos.h"

ZDOS_PROGRAM_FLAGS(0); /* a text program */

static const char *suites[] = {"USER", "COMCTL", "COMDLG"};

int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR c, int d) {
    (void)a, (void)b, (void)c, (void)d;
    char path[MAX_PATH], name[16], line[64];
    for (int i = 0; i < COUNT(suites); i++) {
        snprintf(name, sizeof name, "%s.APP", suites[i]);
        beside(path, name);
        STARTUPINFOA si = {sizeof si};
        PROCESS_INFORMATION pi;
        if (!CreateProcessA(path, NULL, NULL, NULL, FALSE, 0, NULL, NULL, &si, &pi)) {
            snprintf(line, sizeof line, "%s FAIL 1 of 1: not started (error %lu)", suites[i], (unsigned long)GetLastError());
            wt_line(line);
            continue;
        }
        if (WaitForSingleObject(pi.hProcess, 120000) != WAIT_OBJECT_0) {
            TerminateProcess(pi.hProcess, 1);
            snprintf(line, sizeof line, "%s FAIL 1 of 1: still running after 2 minutes", suites[i]);
            wt_line(line);
        }
        CloseHandle(pi.hThread);
        CloseHandle(pi.hProcess);
    }
    wt_line("GUIRUN DONE");
    return 0;
}
