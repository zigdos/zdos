/* <oleacc.h>: accessible objects (OLE.ZDL's: none given out) */
#pragma once
#pragma GCC system_header
#include "windows.h"
#include "oleauto.h"
#define OBJID_TITLEBAR ((LONG)0xFFFFFFFE)
#define OBJID_SIZEGRIP ((LONG)0xFFFFFFF9)
#define OBJID_CURSOR ((LONG)0xFFFFFFF7)
#define OBJID_ALERT ((LONG)0xFFFFFFF6)
#define OBJID_SOUND ((LONG)0xFFFFFFF5)
#define OBJID_QUERYCLASSNAMEIDX ((LONG)0xFFFFFFF4)
#define OBJID_NATIVEOM ((LONG)0xFFFFFFF0)

typedef struct IAccessible IAccessible;
STDAPI AccessibleChildren(IAccessible *, LONG, LONG, VARIANT *, LONG *);
STDAPI AccessibleObjectFromWindow(HWND, DWORD, REFIID, void **);
STDAPI CreateStdAccessibleObject(HWND, LONG, REFIID, void **);
STDAPI_(LRESULT) LresultFromObject(REFIID, WPARAM, LPUNKNOWN);
STDAPI ObjectFromLresult(LRESULT, REFIID, WPARAM, void **);
