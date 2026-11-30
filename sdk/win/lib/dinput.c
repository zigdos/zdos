/* -ldinput's static part, as dinput8.lib's: the data formats */
#include "dinput.h"

#define AXIS (DIDFT_AXIS | DIDFT_ANYINSTANCE)
#define BUTTON (DIDFT_BUTTON | DIDFT_ANYINSTANCE)
#define POV (DIDFT_POV | DIDFT_ANYINSTANCE)
#define OPT DIDFT_OPTIONAL
#define POS DIDOI_ASPECTPOSITION

/* MOUSE: DIMOUSESTATE, DIMOUSESTATE2 */
static DIOBJECTDATAFORMAT mouse[] = {
    {&GUID_XAxis, DIMOFS_X, AXIS, 0},
    {&GUID_YAxis, DIMOFS_Y, AXIS, 0},
    {&GUID_ZAxis, DIMOFS_Z, OPT | AXIS, 0},
    {0, DIMOFS_BUTTON0, BUTTON, 0},
    {0, DIMOFS_BUTTON1, BUTTON, 0},
    {0, DIMOFS_BUTTON2, OPT | BUTTON, 0},
    {0, DIMOFS_BUTTON3, OPT | BUTTON, 0},
    {0, DIMOFS_BUTTON4, OPT | BUTTON, 0},
    {0, DIMOFS_BUTTON5, OPT | BUTTON, 0},
    {0, DIMOFS_BUTTON6, OPT | BUTTON, 0},
    {0, DIMOFS_BUTTON7, OPT | BUTTON, 0},
};
const DIDATAFORMAT c_dfDIMouse = {sizeof(DIDATAFORMAT), sizeof(DIOBJECTDATAFORMAT), DIDF_RELAXIS,
                                  sizeof(DIMOUSESTATE), 7, mouse};
const DIDATAFORMAT c_dfDIMouse2 = {sizeof(DIDATAFORMAT), sizeof(DIOBJECTDATAFORMAT), DIDF_RELAXIS,
                                   sizeof(DIMOUSESTATE2), 11, mouse};

/* KEYBOARD: 256 keys by DIK_ code */
#define K(n) {&GUID_Key, n, OPT | DIDFT_BUTTON | DIDFT_MAKEINSTANCE(n), 0}
#define K8(n) K(n), K(n + 1), K(n + 2), K(n + 3), K(n + 4), K(n + 5), K(n + 6), K(n + 7)
#define K64(n) K8(n), K8(n + 8), K8(n + 16), K8(n + 24), K8(n + 32), K8(n + 40), K8(n + 48), K8(n + 56)
static DIOBJECTDATAFORMAT keys[256] = {K64(0), K64(64), K64(128), K64(192)};
const DIDATAFORMAT c_dfDIKeyboard = {sizeof(DIDATAFORMAT), sizeof(DIOBJECTDATAFORMAT), DIDF_RELAXIS, 256, 256, keys};

/* JOYSTICKS: DIJOYSTATE, DIJOYSTATE2 (every object optional) */
#define B(n) {0, DIJOFS_BUTTON(n), OPT | BUTTON, 0}
#define B8(n) B(n), B(n + 1), B(n + 2), B(n + 3), B(n + 4), B(n + 5), B(n + 6), B(n + 7)
#define B32(n) B8(n), B8(n + 8), B8(n + 16), B8(n + 24)
#define AXES(at, flags)                                         \
    {&GUID_XAxis, at, OPT | AXIS, flags}, {&GUID_YAxis, at + 4, OPT | AXIS, flags}, \
    {&GUID_ZAxis, at + 8, OPT | AXIS, flags}, {&GUID_RxAxis, at + 12, OPT | AXIS, flags}, \
    {&GUID_RyAxis, at + 16, OPT | AXIS, flags}, {&GUID_RzAxis, at + 20, OPT | AXIS, flags}, \
    {&GUID_Slider, at + 24, OPT | AXIS, flags}, {&GUID_Slider, at + 28, OPT | AXIS, flags}
#define POVS                                                   \
    {&GUID_POV, DIJOFS_POV(0), OPT | POV, 0}, {&GUID_POV, DIJOFS_POV(1), OPT | POV, 0}, \
    {&GUID_POV, DIJOFS_POV(2), OPT | POV, 0}, {&GUID_POV, DIJOFS_POV(3), OPT | POV, 0}
static DIOBJECTDATAFORMAT joy[] = {AXES(0, POS), POVS, B32(0)};
const DIDATAFORMAT c_dfDIJoystick = {sizeof(DIDATAFORMAT), sizeof(DIOBJECTDATAFORMAT), DIDF_ABSAXIS,
                                     sizeof(DIJOYSTATE), sizeof(joy) / sizeof(joy[0]), joy};
static DIOBJECTDATAFORMAT joy2[] = {
    AXES(0, POS), POVS, B32(0), B32(32), B32(64), B32(96),
    AXES(176, DIDOI_ASPECTVELOCITY), AXES(208, DIDOI_ASPECTACCEL), AXES(240, DIDOI_ASPECTFORCE),
};
const DIDATAFORMAT c_dfDIJoystick2 = {sizeof(DIDATAFORMAT), sizeof(DIOBJECTDATAFORMAT), DIDF_ABSAXIS,
                                      sizeof(DIJOYSTATE2), sizeof(joy2) / sizeof(joy2[0]), joy2};
