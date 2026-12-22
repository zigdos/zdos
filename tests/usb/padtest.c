/* PADTEST: the plugged-in gamepad through WINMM, XINPUT, and DINPUT,
   then DONE; pad-tests.py checks the lines */
#include <windows.h>
#include <mmsystem.h>
#include <dinput.h>
#include <xinput.h>
#include <stdio.h>
#include <string.h>
#include "zdos.h"

ZDOS_PROGRAM_FLAGS(0); /* a text program */

static GUID pad;
static int pads;

static BOOL CALLBACK found(LPCDIDEVICEINSTANCEA i, LPVOID p) {
    (void)p;
    if (pads++ == 0)
        pad = i->guidInstance;
    printf("DINPUT device %s type %lx\n", i->tszProductName, (unsigned long)i->dwDevType);
    return DIENUM_CONTINUE;
}

static void winmm(void) {
    JOYCAPSA c;
    JOYINFOEX j = {sizeof j, JOY_RETURNALL};
    if (joyGetPosEx(JOYSTICKID1, &j) != JOYERR_NOERROR || joyGetDevCapsA(JOYSTICKID1, &c, sizeof c) != JOYERR_NOERROR) {
        printf("WINMM none\n");
        return;
    }
    printf("WINMM %s axes %u caps %x buttons %u\n", c.szPname, c.wNumAxes, c.wCaps, c.wNumButtons);
    printf("WINMM at %lu %lu %lu %lu %lu %lu pov %lu pressed %lx\n", (unsigned long)j.dwXpos, (unsigned long)j.dwYpos,
           (unsigned long)j.dwZpos, (unsigned long)j.dwRpos, (unsigned long)j.dwUpos, (unsigned long)j.dwVpos,
           (unsigned long)j.dwPOV, (unsigned long)j.dwButtons);
}

static void dinput(void) {
    LPDIRECTINPUT8A di;
    LPDIRECTINPUTDEVICE8A d;
    DIDEVCAPS caps = {sizeof caps};
    DIPROPRANGE range = {{sizeof range, sizeof range.diph, 0, DIPH_DEVICE}, -1000, 1000};
    DIPROPDWORD size = {{sizeof size, sizeof size.diph, 0, DIPH_DEVICE}, 16};
    DIJOYSTATE s;
    DIJOYSTATE2 s2;
    HRESULT r;
    if (DirectInput8Create(GetModuleHandleA(NULL), DIRECTINPUT_VERSION, &IID_IDirectInput8A, (void **)&di, NULL) != DI_OK)
        return;
    IDirectInput8_EnumDevices(di, DI8DEVCLASS_GAMECTRL, found, NULL, DIEDFL_ATTACHEDONLY);
    if (pads == 0 || IDirectInput8_CreateDevice(di, &pad, &d, NULL) != DI_OK) {
        printf("DINPUT none\n");
        return;
    }
    IDirectInputDevice8_GetCapabilities(d, &caps);
    printf("DINPUT axes %lu buttons %lu povs %lu\n", (unsigned long)caps.dwAxes, (unsigned long)caps.dwButtons, (unsigned long)caps.dwPOVs);
    r = IDirectInputDevice8_SetDataFormat(d, &c_dfDIJoystick);
    r |= IDirectInputDevice8_SetProperty(d, DIPROP_RANGE, &range.diph);
    r |= IDirectInputDevice8_SetProperty(d, DIPROP_BUFFERSIZE, &size.diph);
    r |= IDirectInputDevice8_Acquire(d);
    r |= IDirectInputDevice8_Poll(d);
    r |= IDirectInputDevice8_GetDeviceState(d, sizeof s, &s);
    printf("DINPUT result %lx at %ld %ld %ld %ld %ld %ld pov %ld pressed", (unsigned long)r, (long)s.lX, (long)s.lY, (long)s.lZ, (long)s.lRx,
           (long)s.lRy, (long)s.lRz, (long)s.rgdwPOV[0]);
    for (int i = 0; i < 32; i++)
        if (s.rgbButtons[i])
            printf(" %d", i);
    IDirectInputDevice8_Unacquire(d);
    r = IDirectInputDevice8_SetDataFormat(d, &c_dfDIJoystick2);
    r |= IDirectInputDevice8_Acquire(d);
    r |= IDirectInputDevice8_GetDeviceState(d, sizeof s2, &s2);
    printf("\nDINPUT second %lx at %ld %ld pov %ld\n", (unsigned long)r, (long)s2.lX, (long)s2.lY, (long)s2.rgdwPOV[0]);
    fflush(stdout);

    /* Buffered events until the test releases the pad and pulls it out: */
    DIDEVICEOBJECTDATA e[16];
    int events = 0;
    for (DWORD end = GetTickCount() + 20000; GetTickCount() < end; Sleep(10)) {
        DWORD n = 16;
        r = IDirectInputDevice8_GetDeviceData(d, sizeof e[0], e, &n, 0);
        if (FAILED(r))
            break;
        for (DWORD i = 0; i < n; i++)
            events += e[i].dwOfs == DIJOFS_X && (LONG)e[i].dwData > -5 && (LONG)e[i].dwData < 5;
        if (n)
            printf("DINPUT EVENTS\n"), fflush(stdout);
    }
    printf("DINPUT events %d then %lx, again %lx\n", events, (unsigned long)(DWORD)r, (unsigned long)(DWORD)IDirectInputDevice8_Acquire(d));
}

static void xinput(void) {
    XINPUT_STATE s;
    XINPUT_CAPABILITIES c;
    XINPUT_KEYSTROKE k;
    if (XInputGetState(0, &s) != ERROR_SUCCESS) {
        printf("XINPUT none\n");
        return;
    }
    printf("XINPUT buttons %x triggers %u %u at %d %d %d %d\n", s.Gamepad.wButtons, s.Gamepad.bLeftTrigger, s.Gamepad.bRightTrigger,
           s.Gamepad.sThumbLX, s.Gamepad.sThumbLY, s.Gamepad.sThumbRX, s.Gamepad.sThumbRY);
    printf("XINPUT caps %lu second user %lu\n", (unsigned long)XInputGetCapabilities(0, 0, &c), (unsigned long)XInputGetState(1, &s));
    printf("XINPUT keys");
    while (XInputGetKeystroke(XUSER_INDEX_ANY, 0, &k) == ERROR_SUCCESS)
        printf(" %x", k.VirtualKey);
    printf("\n");
}

int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR c, int d) {
    (void)a, (void)b, (void)c, (void)d;
    winmm();
    xinput();
    dinput();
    printf("PADTEST DONE\n");
    return 0;
}
