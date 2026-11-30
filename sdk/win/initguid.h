/* <initguid.h>: DEFINE_GUID defines the GUIDs it names */
#pragma once
#pragma GCC system_header
#define INITGUID
#include "objbase.h"
#undef DEFINE_GUID
#define DEFINE_GUID(name, l, w1, w2, b1, b2, b3, b4, b5, b6, b7, b8) \
    ZDOS_GUID_DEF name = {l, w1, w2, {b1, b2, b3, b4, b5, b6, b7, b8}}
