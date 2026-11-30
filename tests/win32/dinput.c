/* DINPUT: DINPUT.ZDL's DirectInput 8 as a game uses it, in a text
   program: the keyboard and mouse, data formats, buffered data, no
   controllers. Built with -ldinput */
#include <windows.h>
#include <objbase.h>
#include <dinput.h>
#include <xinput.h>
#include <stdio.h>
#include <string.h>
#include "wt.h"
#include "zdos.h"

ZDOS_PROGRAM_FLAGS(0); /* a text program */

#define fail(w, r) why("%s: [%08lX]", w, (unsigned long)(r))

struct found {
    int keyboards, mice, other;
};

static BOOL CALLBACK device(LPCDIDEVICEINSTANCEA d, LPVOID ref) {
    struct found *f = (struct found *)ref;
    if (d->dwSize != sizeof(DIDEVICEINSTANCEA))
        f->other++;
    else if (IsEqualGUID(&d->guidInstance, &GUID_SysKeyboard) && GET_DIDEVICE_TYPE(d->dwDevType) == DI8DEVTYPE_KEYBOARD)
        f->keyboards++;
    else if (IsEqualGUID(&d->guidInstance, &GUID_SysMouse) && GET_DIDEVICE_TYPE(d->dwDevType) == DI8DEVTYPE_MOUSE)
        f->mice++;
    else
        f->other++;
    return DIENUM_CONTINUE;
}

struct objs {
    int axes, buttons, keys;
};

static BOOL CALLBACK object(LPCDIDEVICEOBJECTINSTANCEA o, LPVOID ref) {
    struct objs *n = (struct objs *)ref;
    if (o->dwType & DIDFT_AXIS)
        n->axes++;
    if ((o->dwType & DIDFT_BUTTON) && IsEqualGUID(&o->guidType, &GUID_Button))
        n->buttons++;
    if (IsEqualGUID(&o->guidType, &GUID_Key))
        n->keys++;
    return DIENUM_CONTINUE;
}

static const char *keyboard_mouse(void) {
    HINSTANCE inst = GetModuleHandleA(NULL);
    LPDIRECTINPUT8A di = NULL;
    HRESULT r;

    /* DirectInput 8: an older version refused, 0x0800 taken: */
    r = DirectInput8Create(inst, 0x0700, &IID_IDirectInput8A, (void **)&di, NULL);
    if (r != DIERR_OLDDIRECTINPUTVERSION || di)
        return fail("DirectInput8Create 0x0700", r);
    r = DirectInput8Create(inst, DIRECTINPUT_VERSION, &IID_IDirectInput8A, (void **)&di, NULL);
    if (r != DI_OK || !di)
        return fail("DirectInput8Create", r);

    /* the devices: one keyboard, one mouse; no game controllers: */
    struct found f = {0, 0, 0};
    r = IDirectInput8_EnumDevices(di, DI8DEVCLASS_ALL, device, &f, DIEDFL_ATTACHEDONLY);
    if (r != DI_OK || f.keyboards != 1 || f.mice != 1 || f.other != 0)
        return fail("EnumDevices", r);
    struct found g = {0, 0, 0};
    IDirectInput8_EnumDevices(di, DI8DEVCLASS_GAMECTRL, device, &g, DIEDFL_ATTACHEDONLY);
    if (g.keyboards + g.mice + g.other != 0)
        return fail("EnumDevices GAMECTRL", 0);
    if (IDirectInput8_GetDeviceStatus(di, &GUID_SysMouse) != DI_OK ||
        IDirectInput8_GetDeviceStatus(di, &GUID_Joystick) != DIERR_DEVICENOTREG)
        return fail("GetDeviceStatus", 0);

    /* KEYBOARD: c_dfDIKeyboard, acquired, 256 bytes of state */
    LPDIRECTINPUTDEVICE8A kb = NULL;
    r = IDirectInput8_CreateDevice(di, &GUID_SysKeyboard, &kb, NULL);
    if (r != DI_OK || !kb)
        return fail("CreateDevice keyboard", r);
    BYTE keys[256];
    r = IDirectInputDevice8_Acquire(kb);
    if (r != DIERR_INVALIDPARAM)
        return fail("Acquire without a format", r);
    r = IDirectInputDevice8_SetDataFormat(kb, &c_dfDIKeyboard);
    if (r != DI_OK)
        return fail("SetDataFormat keyboard", r);
    r = IDirectInputDevice8_GetDeviceState(kb, sizeof keys, keys);
    if (r != DIERR_NOTACQUIRED)
        return fail("GetDeviceState not acquired", r);
    r = IDirectInputDevice8_SetCooperativeLevel(kb, NULL, DISCL_NONEXCLUSIVE | DISCL_BACKGROUND);
    if (r != DI_OK)
        return fail("SetCooperativeLevel keyboard", r);
    if (IDirectInputDevice8_SetCooperativeLevel(kb, NULL, DISCL_EXCLUSIVE | DISCL_NONEXCLUSIVE) != DIERR_INVALIDPARAM)
        return fail("SetCooperativeLevel both", 0);
    r = IDirectInputDevice8_Acquire(kb);
    if (r != DI_OK)
        return fail("Acquire keyboard", r);
    if (IDirectInputDevice8_Acquire(kb) != DI_NOEFFECT)
        return fail("Acquire again", 0);
    memset(keys, 0x55, sizeof keys);
    r = IDirectInputDevice8_GetDeviceState(kb, sizeof keys, keys);
    if (r != DI_OK)
        return fail("GetDeviceState keyboard", r);
    for (int i = 0; i < 256; i++)
        if (keys[i] != 0 && keys[i] != 0x80)
            return fail("key state", i);
    if (IDirectInputDevice8_GetDeviceState(kb, 128, keys) != DIERR_INVALIDPARAM)
        return fail("GetDeviceState size", 0);

    /* the keys: objects, a name, a scan code, capabilities: */
    struct objs n = {0, 0, 0};
    IDirectInputDevice8_EnumObjects(kb, object, &n, DIDFT_ALL);
    DIDEVCAPS caps = {sizeof caps};
    r = IDirectInputDevice8_GetCapabilities(kb, &caps);
    if (r != DI_OK || n.keys < 101 || caps.dwButtons != (DWORD)n.keys || !(caps.dwFlags & DIDC_ATTACHED))
        return fail("keyboard objects", n.keys);
    DIPROPSTRING name = {{sizeof name, sizeof name.diph, DIK_ESCAPE, DIPH_BYOFFSET}};
    r = IDirectInputDevice8_GetProperty(kb, DIPROP_KEYNAME, &name.diph);
    if (r != DI_OK || wcscmp(name.wsz, L"Esc") != 0)
        return fail("DIPROP_KEYNAME", r);
    DIPROPDWORD scan = {{sizeof scan, sizeof scan.diph, DIK_UP, DIPH_BYOFFSET}};
    r = IDirectInputDevice8_GetProperty(kb, DIPROP_SCANCODE, &scan.diph);
    if (r != DI_OK || scan.dwData != 0xE048)
        return fail("DIPROP_SCANCODE", scan.dwData);
    DIDEVICEOBJECTINSTANCEA oi = {sizeof oi};
    r = IDirectInputDevice8_GetObjectInfo(kb, &oi, DIK_SPACE, DIPH_BYOFFSET);
    if (r != DI_OK || strcmp(oi.tszName, "Space") != 0 || DIDFT_GETINSTANCE(oi.dwType) != DIK_SPACE)
        return fail("GetObjectInfo", r);
    DIDEVICEINSTANCEA info = {sizeof info};
    r = IDirectInputDevice8_GetDeviceInfo(kb, &info);
    if (r != DI_OK || strcmp(info.tszProductName, "Keyboard") != 0 || !IsEqualGUID(&info.guidInstance, &GUID_SysKeyboard))
        return fail("GetDeviceInfo keyboard", r);
    if (IDirectInputDevice8_Poll(kb) != DI_NOEFFECT)
        return fail("Poll", 0);

    /* no force feedback: */
    LPDIRECTINPUTEFFECT effect = (LPDIRECTINPUTEFFECT)1;
    r = IDirectInputDevice8_CreateEffect(kb, &GUID_ConstantForce, NULL, &effect, NULL);
    if (r != DIERR_UNSUPPORTED || effect)
        return fail("CreateEffect", r);

    /* MOUSE: c_dfDIMouse2, buffered: the size set and read back */
    LPDIRECTINPUTDEVICE8A mouse = NULL;
    r = IDirectInput8_CreateDevice(di, &GUID_SysMouse, &mouse, NULL);
    if (r != DI_OK || !mouse)
        return fail("CreateDevice mouse", r);
    if (IDirectInputDevice8_SetDataFormat(mouse, &c_dfDIMouse2) != DI_OK)
        return fail("SetDataFormat mouse", 0);
    DIPROPDWORD size = {{sizeof size, sizeof size.diph, 0, DIPH_DEVICE}, 64};
    r = IDirectInputDevice8_SetProperty(mouse, DIPROP_BUFFERSIZE, &size.diph);
    if (r != DI_OK)
        return fail("SetProperty DIPROP_BUFFERSIZE", r);
    size.dwData = 0;
    r = IDirectInputDevice8_GetProperty(mouse, DIPROP_BUFFERSIZE, &size.diph);
    if (r != DI_OK || size.dwData != 64)
        return fail("GetProperty DIPROP_BUFFERSIZE", size.dwData);
    DIPROPDWORD mode = {{sizeof mode, sizeof mode.diph, 0, DIPH_DEVICE}};
    r = IDirectInputDevice8_GetProperty(mouse, DIPROP_AXISMODE, &mode.diph);
    if (r != DI_OK || mode.dwData != DIPROPAXISMODE_REL)
        return fail("DIPROP_AXISMODE", r);
    struct objs m = {0, 0, 0};
    IDirectInputDevice8_EnumObjects(mouse, object, &m, DIDFT_ALL);
    if (m.axes != 3 || m.buttons < 3)
        return fail("mouse objects", m.axes * 100 + m.buttons);
    struct objs ax = {0, 0, 0};
    IDirectInputDevice8_EnumObjects(mouse, object, &ax, DIDFT_AXIS);
    if (ax.axes != 3 || ax.buttons != 0)
        return fail("EnumObjects DIDFT_AXIS", 0);
    DIPROPDWORD gran = {{sizeof gran, sizeof gran.diph, DIMOFS_Z, DIPH_BYOFFSET}};
    r = IDirectInputDevice8_GetProperty(mouse, DIPROP_GRANULARITY, &gran.diph);
    if (r != DI_OK || gran.dwData != WHEEL_DELTA)
        return fail("wheel granularity", gran.dwData);
    if (IDirectInputDevice8_SetCooperativeLevel(mouse, NULL, DISCL_NONEXCLUSIVE | DISCL_BACKGROUND) != DI_OK)
        return fail("SetCooperativeLevel mouse", 0);
    r = IDirectInputDevice8_Acquire(mouse);
    if (r != DI_OK)
        return fail("Acquire mouse", r);
    DIMOUSESTATE2 ms;
    r = IDirectInputDevice8_GetDeviceState(mouse, sizeof ms, &ms);
    if (r != DI_OK)
        return fail("GetDeviceState mouse", r);
    DIDEVICEOBJECTDATA data[8];
    DWORD count = 8;
    r = IDirectInputDevice8_GetDeviceData(mouse, sizeof data[0], data, &count, 0);
    if (r != DI_OK || count > 8)
        return fail("GetDeviceData", r);
    count = INFINITE;
    r = IDirectInputDevice8_GetDeviceData(mouse, sizeof data[0], NULL, &count, 0);
    if (r != DI_OK)
        return fail("GetDeviceData flush", r);
    if (IDirectInputDevice8_SetProperty(mouse, DIPROP_BUFFERSIZE, &size.diph) != DIERR_ACQUIRED)
        return fail("SetProperty acquired", 0);
    IDirectInputDevice8_Unacquire(mouse);
    if (IDirectInputDevice8_GetDeviceState(mouse, sizeof ms, &ms) != DIERR_NOTACQUIRED)
        return fail("GetDeviceState unacquired", 0);
    IDirectInputDevice8_Release(mouse);
    IDirectInputDevice8_Unacquire(kb);
    IDirectInputDevice8_Release(kb);
    IDirectInput8_Release(di);

    /* DirectInput 7: its interfaces, not 8's; DX3-sized lists: */
    LPDIRECTINPUT7A di7 = NULL;
    r = DirectInputCreateEx(inst, 0x0700, &IID_IDirectInput7A, (void **)&di7, NULL);
    if (r != DI_OK || !di7)
        return fail("DirectInputCreateEx", r);
    LPDIRECTINPUTDEVICE7A k7 = NULL;
    r = IDirectInput7_CreateDeviceEx(di7, &GUID_SysKeyboard, &IID_IDirectInputDevice7A, (void **)&k7, NULL);
    if (r != DI_OK || !k7)
        return fail("CreateDeviceEx", r);
    void *k8 = NULL;
    if (IDirectInputDevice7_QueryInterface(k7, &IID_IDirectInputDevice8A, &k8) != DIERR_NOINTERFACE || k8)
        return fail("QueryInterface Device8 of 7", 0);
    IDirectInputDevice7_Release(k7);
    IDirectInput7_Release(di7);

    /* COM: CLSID_DirectInput8, Initialize */
    CoInitialize(NULL);
    LPDIRECTINPUT8W dw = NULL;
    r = CoCreateInstance(&CLSID_DirectInput8, NULL, CLSCTX_INPROC_SERVER, &IID_IDirectInput8W, (void **)&dw);
    if (r != S_OK || !dw)
        return fail("CoCreateInstance", r);
    LPDIRECTINPUTDEVICE8W kw = NULL;
    if (IDirectInput8_CreateDevice(dw, &GUID_SysKeyboard, &kw, NULL) != DIERR_NOTINITIALIZED)
        return fail("CreateDevice uninitialized", 0);
    r = IDirectInput8_Initialize(dw, inst, DIRECTINPUT_VERSION);
    if (r != DI_OK)
        return fail("Initialize", r);
    r = IDirectInput8_CreateDevice(dw, &GUID_SysKeyboard, &kw, NULL);
    DIDEVICEINSTANCEW wi = {sizeof wi};
    if (r != DI_OK || IDirectInputDevice8_GetDeviceInfo(kw, &wi) != DI_OK || wcscmp(wi.tszInstanceName, L"Keyboard") != 0)
        return fail("W device", r);
    IDirectInputDevice8_Release(kw);
    IDirectInput8_Release(dw);
    CoUninitialize();

    return NULL;
}

static const struct wt_case cases[] = {CASE(keyboard_mouse)};

int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR c, int d) {
    (void)a, (void)b, (void)c, (void)d;
    return wt_main("DINPUT", cases, COUNT(cases));
}
