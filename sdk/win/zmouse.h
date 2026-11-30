/* <zmouse.h>: the wheel's messages (windows.h has them); the old
   MSH_ names */
#pragma once
#pragma GCC system_header
#include "windows.h"
#ifndef WHEEL_DELTA
#define WHEEL_DELTA 120
#endif
#define MSH_MOUSEWHEEL L"MSWHEEL_ROLLMSG"
#define MSH_WHEELSUPPORT L"MSH_WHEELSUPPORT_MSG"
#define MSH_SCROLL_LINES L"MSH_SCROLL_LINES_MSG"
#define MOUSEZ_CLASSNAME L"MouseZ"
#define MOUSEZ_TITLE L"Magellan MSWHEEL"
