/* Joysticks: USB gamepads plugged in at SDL_Init or the first query;
   an unplugged one reads as at rest. Any axes, one hat */
#include "sdl12_internal.h"
#include "zdos.h"

#include <string.h>

#define MAX_PADS 8

struct _SDL_Joystick {
    int opened;
    int nth; /* among pads with the same vendor and product */
    zdos_gamepad pad;
};

static struct _SDL_Joystick pads[MAX_PADS];
static int count = -1;
static int events = SDL_ENABLE;

static int scan(struct _SDL_Joystick *out)
{
    int n = 0;
    for (; n < MAX_PADS && zdos->keyb->gamepad(n, &out[n].pad); n++) {
        out[n].opened = out[n].nth = 0;
        for (int i = 0; i < n; i++) out[n].nth += out[i].pad.vendor == out[n].pad.vendor && out[i].pad.product == out[n].pad.product;
    }
    return n;
}

static Uint8 hat_of(const zdos_gamepad *p)
{
    static const Uint8 hats[8] = {SDL_HAT_UP, SDL_HAT_RIGHTUP, SDL_HAT_RIGHT, SDL_HAT_RIGHTDOWN,
                                  SDL_HAT_DOWN, SDL_HAT_LEFTDOWN, SDL_HAT_LEFT, SDL_HAT_LEFTUP};
    return p->hat < 0 ? SDL_HAT_CENTERED : hats[(p->hat + 2250) / 4500 % 8];
}

int SDL_NumJoysticks(void)
{
    if (count < 0) count = scan(pads);
    return count;
}

static int valid(int i)
{
    if (i >= 0 && i < SDL_NumJoysticks()) return 1;
    SDL_SetError("There are %d joysticks available", count);
    return 0;
}

const char *SDL_JoystickName(int i)
{
    if (!valid(i)) return NULL;
    return pads[i].pad.name[0] ? pads[i].pad.name : "Gamepad";
}

SDL_Joystick *SDL_JoystickOpen(int i)
{
    if (!valid(i)) return NULL;
    pads[i].opened++;
    return &pads[i];
}

int SDL_JoystickOpened(int i) { return i >= 0 && i < count && pads[i].opened > 0; }
int SDL_JoystickIndex(SDL_Joystick *j) { return j ? (int)(j - pads) : -1; }
int SDL_JoystickNumAxes(SDL_Joystick *j) { return j ? __builtin_popcount(j->pad.has_axes) : -1; }
int SDL_JoystickNumBalls(SDL_Joystick *j) { return j ? 0 : -1; }
int SDL_JoystickNumHats(SDL_Joystick *j) { return j ? j->pad.has_hat : -1; }
int SDL_JoystickNumButtons(SDL_Joystick *j) { return j ? j->pad.button_count : -1; }

/* Stores the new state, pushes the changes as events */
static void update(struct _SDL_Joystick *j, const zdos_gamepad *now)
{
    const zdos_gamepad was = j->pad;
    Uint8 which = (Uint8)(j - pads);
    SDL_Event e;
    j->pad = *now;
    if (events != SDL_ENABLE) return;
    for (int i = 0, axis = 0; i < 8; i++) {
        if (!(now->has_axes >> i & 1)) continue;
        if (now->axes[i] != was.axes[i]) {
            e.jaxis = (SDL_JoyAxisEvent){SDL_JOYAXISMOTION, which, (Uint8)axis, now->axes[i]};
            SDL12_Push(&e);
        }
        axis++;
    }
    if (hat_of(now) != hat_of(&was)) {
        e.jhat = (SDL_JoyHatEvent){SDL_JOYHATMOTION, which, 0, hat_of(now)};
        SDL12_Push(&e);
    }
    for (int i = 0; i < now->button_count; i++) {
        Uint8 down = now->buttons >> i & 1;
        if (down == (was.buttons >> i & 1)) continue;
        e.jbutton = (SDL_JoyButtonEvent){down ? SDL_JOYBUTTONDOWN : SDL_JOYBUTTONUP, which, (Uint8)i, down ? SDL_PRESSED : SDL_RELEASED};
        SDL12_Push(&e);
    }
}

void SDL_JoystickUpdate(void)
{
    struct _SDL_Joystick now[MAX_PADS];
    int any = 0, n;
    for (int i = 0; i < count; i++) any |= pads[i].opened;
    if (!any) return;
    n = scan(now);
    for (int i = 0; i < count; i++) {
        zdos_gamepad rest = pads[i].pad;
        const zdos_gamepad *p = &rest;
        if (!pads[i].opened) continue;
        memset(rest.axes, 0, sizeof(rest.axes));
        if (rest.xbox) rest.axes[2] = rest.axes[5] = -32767; /* triggers at rest */
        rest.buttons = 0, rest.hat = -1;
        for (int k = 0; k < n; k++)
            if (now[k].nth == pads[i].nth && now[k].pad.vendor == rest.vendor && now[k].pad.product == rest.product) p = &now[k].pad;
        update(&pads[i], p);
    }
}

int SDL_JoystickEventState(int state)
{
    if (state != SDL_QUERY) events = state;
    return events;
}

Sint16 SDL_JoystickGetAxis(SDL_Joystick *j, int a)
{
    for (int i = 0; j && i < 8; i++)
        if (j->pad.has_axes >> i & 1 && a-- == 0) return j->pad.axes[i];
    return 0;
}

Uint8 SDL_JoystickGetHat(SDL_Joystick *j, int h) { return j && h == 0 ? hat_of(&j->pad) : SDL_HAT_CENTERED; }
int SDL_JoystickGetBall(SDL_Joystick *j, int b, int *dx, int *dy) { (void)j, (void)b, (void)dx, (void)dy; return -1; }
Uint8 SDL_JoystickGetButton(SDL_Joystick *j, int b) { return j && b >= 0 && b < 32 ? j->pad.buttons >> b & 1 : 0; }

void SDL_JoystickClose(SDL_Joystick *j)
{
    if (j && j->opened > 0) j->opened--;
}

void SDL12_JoystickQuit(void)
{
    count = -1;
}
