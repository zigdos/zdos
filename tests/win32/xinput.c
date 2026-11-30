/* XINPUT: XINPUT.ZDL as a game polls it: no controller for any user,
   a wrong user refused, vibration and enabling accepted. Built with
   -lxinput */
#include <windows.h>
#include <xinput.h>
#include "wt.h"
#include "zdos.h"

ZDOS_PROGRAM_FLAGS(0); /* a text program */

#define fail(w, r) why("%s: [%lu]", w, (unsigned long)(r))

static const char *no_controllers(void) {
    XINPUT_STATE st;
    if (XInputGetState(0, &st) != ERROR_DEVICE_NOT_CONNECTED)
        return fail("XInputGetState", 0);
    if (XInputGetState(XUSER_MAX_COUNT, &st) != ERROR_BAD_ARGUMENTS)
        return fail("XInputGetState user", 0);
    XINPUT_CAPABILITIES xc;
    for (DWORD u = 0; u < XUSER_MAX_COUNT; u++)
        if (XInputGetCapabilities(u, XINPUT_FLAG_GAMEPAD, &xc) != ERROR_DEVICE_NOT_CONNECTED)
            return fail("XInputGetCapabilities", u);
    XINPUT_VIBRATION v = {0, 0};
    if (XInputSetState(1, &v) != ERROR_DEVICE_NOT_CONNECTED)
        return fail("XInputSetState", 0);
    XInputEnable(TRUE);

    return NULL;
}

static const struct wt_case cases[] = {CASE(no_controllers)};

int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR c, int d) {
    (void)a, (void)b, (void)c, (void)d;
    return wt_main("XINPUT", cases, COUNT(cases));
}
