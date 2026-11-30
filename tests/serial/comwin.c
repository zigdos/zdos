/* COMWIN [port]: COM2 (or port: COM3) through Win32's communications calls, against
   com-tests.py: PING, its PONG back (COMMTIMEOUTS: a total limit), then
   the "return at once" timeouts */
#include <windows.h>
#include <stdio.h>
#include <string.h>
#include "zdos.h"

ZDOS_PROGRAM_FLAGS(0); /* a text program */

static HANDLE port;

static int done(const char *why) {
    char b[96];
    DWORD put;
    int n = snprintf(b, sizeof b, "DONE win %s%s\r\n", why ? "FAIL " : "PASS", why ? why : "");
    WriteFile(port, b, (DWORD)n, &put, NULL);
    fputs(b, stdout);
    return why ? 1 : 0;
}

int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR c, int d) {
    (void)a, (void)b, (void)d;
    char name[16] = "COM2", path[24];
    if (c != NULL && *c != 0)
        snprintf(name, sizeof name, "%s", c);
    snprintf(path, sizeof path, "\\\\.\\%s", name);
    port = CreateFileA(path, GENERIC_READ | GENERIC_WRITE, 0, NULL, OPEN_EXISTING, 0, NULL);
    if (port == INVALID_HANDLE_VALUE) {
        printf("COMWIN: %s won't open (%lu)\n", name, (unsigned long)GetLastError());
        return 1;
    }
    DCB dcb = {sizeof dcb};
    if (!BuildCommDCBA("38400,n,8,1", &dcb))
        return done("BuildCommDCB");
    dcb.fDtrControl = DTR_CONTROL_ENABLE;
    dcb.fRtsControl = RTS_CONTROL_ENABLE;
    if (!SetCommState(port, &dcb))
        return done("SetCommState");
    DCB back = {sizeof back};
    if (!GetCommState(port, &back) || back.BaudRate != 38400 || back.ByteSize != 8)
        return done("settings not kept");
    COMMTIMEOUTS to = {0, 0, 10000, 0, 0};
    SetCommTimeouts(port, &to);
    PurgeComm(port, PURGE_RXCLEAR | PURGE_TXCLEAR);
    DWORD put = 0;
    if (!WriteFile(port, "PING win\r\n", 10, &put, NULL) || put != 10)
        return done("WriteFile");
    char buf[64];
    DWORD n = 0, got;
    while (n < sizeof buf - 1 && ReadFile(port, buf + n, 1, &got, NULL) && got == 1)
        if (buf[n++] == '\n')
            break;
    buf[n] = 0;
    if (strncmp(buf, "PONG win", 8) != 0)
        return done("no PONG");
    COMSTAT st;
    DWORD errs;
    if (!ClearCommError(port, &errs, &st) || st.cbInQue != 0)
        return done("ClearCommError");
    COMMTIMEOUTS now = {MAXDWORD, 0, 0, 0, 0};
    SetCommTimeouts(port, &now);
    DWORD t0 = GetTickCount();
    if (!ReadFile(port, buf, sizeof buf, &got, NULL) || got != 0 || GetTickCount() - t0 > 500)
        return done("read waited");
    HANDLE again = CreateFileA(name, GENERIC_READ | GENERIC_WRITE, 0, NULL, OPEN_EXISTING, 0, NULL);
    if (again != INVALID_HANDLE_VALUE)
        return done("opened twice");
    return done(NULL);
}
