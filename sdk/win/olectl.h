/* <olectl.h>: OLE controls' and self-registration's codes (pictures,
   property pages: not in ZDOS's OLE) */
#pragma once
#pragma GCC system_header
#include "ole2.h"
#include "oleauto.h"
#define SELFREG_E_FIRST MAKE_SCODE(SEVERITY_ERROR, FACILITY_ITF, 0x200)
#define SELFREG_E_TYPELIB (SELFREG_E_FIRST + 0)
#define SELFREG_E_CLASS (SELFREG_E_FIRST + 1)
#define CTL_E_ILLEGALFUNCTIONCALL ((HRESULT)0x800A0005L)
#define CLASS_E_NOTLICENSED ((HRESULT)0x80040112L)
