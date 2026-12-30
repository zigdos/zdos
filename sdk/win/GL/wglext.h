/* <GL/wglext.h>: WGL's extensions OPENGL.ZDL has */
#pragma once
#pragma GCC system_header
#include "../windows.h"
#define WGL_EXT_swap_control 1
typedef BOOL (WINAPI *PFNWGLSWAPINTERVALEXTPROC)(int interval);
typedef int (WINAPI *PFNWGLGETSWAPINTERVALEXTPROC)(void);
typedef const char *(WINAPI *PFNWGLGETEXTENSIONSSTRINGARBPROC)(HDC dc);
typedef const char *(WINAPI *PFNWGLGETEXTENSIONSSTRINGEXTPROC)(void);
