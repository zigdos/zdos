/*
  Simple DirectMedia Layer: the ZDOS joystick backend, USB gamepads and
  joysticks read from the kernel.

  This software is provided 'as-is', under the zlib license.
*/
#include "../../SDL_internal.h"

#ifdef SDL_JOYSTICK_ZDOS

#include "SDL_events.h"
#include "SDL_joystick.h"
#include "SDL_timer.h"
#include "../SDL_sysjoystick.h"
#include "../SDL_joystick_c.h"

#include "zdos.h"

#define MAX_PADS 8
#define LOOK_MS 250 /* hotplug polling interval */

/* nth: index among pads with the same vendor and product */
typedef struct
{
    SDL_JoystickID instance;
    int nth;
    zdos_gamepad pad;
} Pad;

struct joystick_hwdata
{
    Pad pad;
};

static Pad pads[MAX_PADS];
static int pad_count;
static Uint64 next_look;

static int Scan(Pad *out)
{
    int n = 0;
    while (n < MAX_PADS && zdos->keyb->gamepad(n, &out[n].pad)) {
        out[n].nth = 0;
        out[n].instance = -1;
        for (int i = 0; i < n; i++) {
            if (out[i].pad.vendor == out[n].pad.vendor && out[i].pad.product == out[n].pad.product) {
                out[n].nth++;
            }
        }
        n++;
    }
    return n;
}

static Pad *Find(Pad *list, int n, const Pad *p)
{
    for (int i = 0; i < n; i++) {
        if (list[i].pad.vendor == p->pad.vendor && list[i].pad.product == p->pad.product && list[i].nth == p->nth) {
            return &list[i];
        }
    }
    return NULL;
}

static void ZDOS_JoystickDetect(void)
{
    Pad old[MAX_PADS];
    const int old_count = pad_count;
    const Uint64 now = SDL_GetTicks64();

    if (now < next_look) {
        return;
    }
    next_look = now + LOOK_MS;
    SDL_memcpy(old, pads, sizeof(old));
    pad_count = Scan(pads);
    for (int i = 0; i < pad_count; i++) {
        const Pad *was = Find(old, old_count, &pads[i]);
        pads[i].instance = was ? was->instance : SDL_GetNextJoystickInstanceID();
    }
    for (int i = 0; i < old_count; i++) {
        if (!Find(pads, pad_count, &old[i])) {
            SDL_PrivateJoystickRemoved(old[i].instance);
        }
    }
    for (int i = 0; i < pad_count; i++) {
        if (!Find(old, old_count, &pads[i])) {
            SDL_PrivateJoystickAdded(pads[i].instance);
        }
    }
}

static int ZDOS_JoystickInit(void)
{
    pad_count = 0;
    next_look = 0;
    ZDOS_JoystickDetect();
    return 0;
}

static int ZDOS_JoystickGetCount(void)
{
    return pad_count;
}

static const char *ZDOS_JoystickGetDeviceName(int device_index)
{
    const char *name = pads[device_index].pad.name;
    return *name ? name : "Gamepad";
}

static const char *ZDOS_JoystickGetDevicePath(int device_index)
{
    return NULL;
}

static int ZDOS_JoystickGetDeviceSteamVirtualGamepadSlot(int device_index)
{
    return -1;
}

static int ZDOS_JoystickGetDevicePlayerIndex(int device_index)
{
    return -1;
}

static void ZDOS_JoystickSetDevicePlayerIndex(int device_index, int player_index)
{
}

static SDL_JoystickGUID ZDOS_JoystickGetDeviceGUID(int device_index)
{
    const zdos_gamepad *p = &pads[device_index].pad;
    return SDL_CreateJoystickGUID(SDL_HARDWARE_BUS_USB, p->vendor, p->product, 0, NULL, p->name, 0, 0);
}

static SDL_JoystickID ZDOS_JoystickGetDeviceInstanceID(int device_index)
{
    return pads[device_index].instance;
}

static int ZDOS_JoystickOpen(SDL_Joystick *joystick, int device_index)
{
    const Pad *p = &pads[device_index];
    struct joystick_hwdata *hw = (struct joystick_hwdata *)SDL_calloc(1, sizeof(*hw));

    if (!hw) {
        return SDL_OutOfMemory();
    }
    hw->pad = *p;
    joystick->hwdata = hw;
    joystick->instance_id = p->instance;
    joystick->naxes = 0;
    for (int i = 0; i < 8; i++) {
        joystick->naxes += p->pad.has_axes >> i & 1;
    }
    joystick->nbuttons = p->pad.button_count;
    joystick->nhats = p->pad.has_hat;
    return 0;
}

static int ZDOS_JoystickRumble(SDL_Joystick *joystick, Uint16 low_frequency_rumble, Uint16 high_frequency_rumble)
{
    return SDL_Unsupported();
}

static int ZDOS_JoystickRumbleTriggers(SDL_Joystick *joystick, Uint16 left_rumble, Uint16 right_rumble)
{
    return SDL_Unsupported();
}

static Uint32 ZDOS_JoystickGetCapabilities(SDL_Joystick *joystick)
{
    return 0;
}

static int ZDOS_JoystickSetLED(SDL_Joystick *joystick, Uint8 red, Uint8 green, Uint8 blue)
{
    return SDL_Unsupported();
}

static int ZDOS_JoystickSendEffect(SDL_Joystick *joystick, const void *data, int size)
{
    return SDL_Unsupported();
}

static int ZDOS_JoystickSetSensorsEnabled(SDL_Joystick *joystick, SDL_bool enabled)
{
    return SDL_Unsupported();
}

static void ZDOS_JoystickUpdate(SDL_Joystick *joystick)
{
    static const Uint8 hats[8] = {
        SDL_HAT_UP, SDL_HAT_RIGHTUP, SDL_HAT_RIGHT, SDL_HAT_RIGHTDOWN,
        SDL_HAT_DOWN, SDL_HAT_LEFTDOWN, SDL_HAT_LEFT, SDL_HAT_LEFTUP
    };
    Pad now[MAX_PADS];
    const Pad *found;
    const zdos_gamepad *p;
    int axis = 0;

    if (!joystick->hwdata) {
        return;
    }
    found = Find(now, Scan(now), &joystick->hwdata->pad);
    if (!found) {
        return; /* unplugged; Detect reports the removal */
    }
    p = &found->pad;
    for (int i = 0; i < 8; i++) {
        if (p->has_axes >> i & 1) {
            SDL_PrivateJoystickAxis(joystick, axis++, p->axes[i]);
        }
    }
    if (p->has_hat) {
        SDL_PrivateJoystickHat(joystick, 0, p->hat < 0 ? SDL_HAT_CENTERED : hats[(p->hat + 2250) / 4500 % 8]);
    }
    for (int i = 0; i < p->button_count; i++) {
        SDL_PrivateJoystickButton(joystick, i, p->buttons >> i & 1 ? SDL_PRESSED : SDL_RELEASED);
    }
}

static void ZDOS_JoystickClose(SDL_Joystick *joystick)
{
    SDL_free(joystick->hwdata);
    joystick->hwdata = NULL;
}

static void ZDOS_JoystickQuit(void)
{
    pad_count = 0;
}

static void Map(SDL_InputMapping *m, EMappingKind kind, int target)
{
    m->kind = kind;
    m->target = (Uint8)target;
}

/* Xbox pads share one mapping; others come from SDL_gamecontrollerdb.h */
static SDL_bool ZDOS_JoystickGetGamepadMapping(int device_index, SDL_GamepadMapping *out)
{
    if (!pads[device_index].pad.xbox) {
        return SDL_FALSE;
    }
    SDL_zerop(out);
    Map(&out->a, EMappingKind_Button, 0);
    Map(&out->b, EMappingKind_Button, 1);
    Map(&out->x, EMappingKind_Button, 2);
    Map(&out->y, EMappingKind_Button, 3);
    Map(&out->leftshoulder, EMappingKind_Button, 4);
    Map(&out->rightshoulder, EMappingKind_Button, 5);
    Map(&out->back, EMappingKind_Button, 6);
    Map(&out->start, EMappingKind_Button, 7);
    Map(&out->guide, EMappingKind_Button, 8);
    Map(&out->leftstick, EMappingKind_Button, 9);
    Map(&out->rightstick, EMappingKind_Button, 10);
    Map(&out->dpup, EMappingKind_Hat, SDL_HAT_UP);
    Map(&out->dpright, EMappingKind_Hat, SDL_HAT_RIGHT);
    Map(&out->dpdown, EMappingKind_Hat, SDL_HAT_DOWN);
    Map(&out->dpleft, EMappingKind_Hat, SDL_HAT_LEFT);
    Map(&out->leftx, EMappingKind_Axis, 0);
    Map(&out->lefty, EMappingKind_Axis, 1);
    Map(&out->lefttrigger, EMappingKind_Axis, 2);
    Map(&out->rightx, EMappingKind_Axis, 3);
    Map(&out->righty, EMappingKind_Axis, 4);
    Map(&out->righttrigger, EMappingKind_Axis, 5);
    return SDL_TRUE;
}

SDL_JoystickDriver SDL_ZDOS_JoystickDriver = {
    ZDOS_JoystickInit,
    ZDOS_JoystickGetCount,
    ZDOS_JoystickDetect,
    ZDOS_JoystickGetDeviceName,
    ZDOS_JoystickGetDevicePath,
    ZDOS_JoystickGetDeviceSteamVirtualGamepadSlot,
    ZDOS_JoystickGetDevicePlayerIndex,
    ZDOS_JoystickSetDevicePlayerIndex,
    ZDOS_JoystickGetDeviceGUID,
    ZDOS_JoystickGetDeviceInstanceID,
    ZDOS_JoystickOpen,
    ZDOS_JoystickRumble,
    ZDOS_JoystickRumbleTriggers,
    ZDOS_JoystickGetCapabilities,
    ZDOS_JoystickSetLED,
    ZDOS_JoystickSendEffect,
    ZDOS_JoystickSetSensorsEnabled,
    ZDOS_JoystickUpdate,
    ZDOS_JoystickClose,
    ZDOS_JoystickQuit,
    ZDOS_JoystickGetGamepadMapping
};

#endif /* SDL_JOYSTICK_ZDOS */
