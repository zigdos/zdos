/* <uxtheme.h>: visual styles (UXTHEME.ZDL): off here, as on classic
   Windows: no theme opens, programs draw the classic way */
#pragma once
#pragma GCC system_header
#include "windows.h"
#ifdef __cplusplus
extern "C" {
#endif
typedef HANDLE HTHEME;
typedef HANDLE HPAINTBUFFER;
typedef struct _MARGINS { int cxLeftWidth, cxRightWidth, cyTopHeight, cyBottomHeight; } MARGINS, *PMARGINS;
typedef enum _THEMESIZE { TS_MIN, TS_TRUE, TS_DRAW } THEMESIZE;
typedef enum _BP_BUFFERFORMAT { BPBF_COMPATIBLEBITMAP, BPBF_DIB, BPBF_TOPDOWNDIB, BPBF_TOPDOWNMONODIB } BP_BUFFERFORMAT;
typedef struct _BP_PAINTPARAMS { DWORD cbSize, dwFlags; const RECT *prcExclude; const BLENDFUNCTION *pBlendFunction; } BP_PAINTPARAMS, *PBP_PAINTPARAMS;
typedef struct _DTBGOPTS { DWORD dwSize, dwFlags; RECT rcClip; } DTBGOPTS, *PDTBGOPTS;
typedef struct _DTTOPTS { DWORD dwSize, dwFlags; COLORREF crText, crBorder, crShadow; int iTextShadowType; POINT ptShadowOffset; int iBorderSize, iFontPropId, iColorPropId, iStateId; BOOL fApplyOverlay; int iGlowSize; void *pfnDrawTextCallback; LPARAM lParam; } DTTOPTS, *PDTTOPTS;
#define ETDT_DISABLE 0x00000001
#define ETDT_ENABLE 0x00000002
#define ETDT_USETABTEXTURE 0x00000004
#define ETDT_ENABLETAB (ETDT_ENABLE | ETDT_USETABTEXTURE)
#define STAP_ALLOW_NONCLIENT 0x00000001
#define STAP_ALLOW_CONTROLS 0x00000002
#define STAP_ALLOW_WEBCONTENT 0x00000004
#define OTD_FORCE_RECT_SIZING 0x00000001
#define OTD_NONCLIENT 0x00000002
#define TMT_FONT 210
#define TMT_TEXTCOLOR 3803
#define TMT_FILLCOLOR 3802
#define TMT_BORDERCOLOR 3801
#ifndef RC_INVOKED
BOOL WINAPI IsThemeActive(void);
BOOL WINAPI IsAppThemed(void);
BOOL WINAPI IsCompositionActive(void);
HTHEME WINAPI OpenThemeData(HWND, LPCWSTR);
HTHEME WINAPI OpenThemeDataEx(HWND, LPCWSTR, DWORD);
HTHEME WINAPI OpenThemeDataForDpi(HWND, LPCWSTR, UINT);
HRESULT WINAPI CloseThemeData(HTHEME);
HRESULT WINAPI SetWindowTheme(HWND, LPCWSTR, LPCWSTR);
HTHEME WINAPI GetWindowTheme(HWND);
HRESULT WINAPI EnableThemeDialogTexture(HWND, DWORD);
BOOL WINAPI IsThemeDialogTextureEnabled(HWND);
void WINAPI SetThemeAppProperties(DWORD);
DWORD WINAPI GetThemeAppProperties(void);
BOOL WINAPI IsThemePartDefined(HTHEME, int, int);
BOOL WINAPI IsThemeBackgroundPartiallyTransparent(HTHEME, int, int);
HRESULT WINAPI DrawThemeBackground(HTHEME, HDC, int, int, LPCRECT, LPCRECT);
HRESULT WINAPI DrawThemeBackgroundEx(HTHEME, HDC, int, int, LPCRECT, const DTBGOPTS *);
HRESULT WINAPI DrawThemeParentBackground(HWND, HDC, const RECT *);
HRESULT WINAPI DrawThemeText(HTHEME, HDC, int, int, LPCWSTR, int, DWORD, DWORD, LPCRECT);
/* DrawThemeTextEx's options */
#define DTT_TEXTCOLOR (1UL << 0)
#define DTT_BORDERCOLOR (1UL << 1)
#define DTT_SHADOWCOLOR (1UL << 2)
#define DTT_SHADOWTYPE (1UL << 3)
#define DTT_SHADOWOFFSET (1UL << 4)
#define DTT_BORDERSIZE (1UL << 5)
#define DTT_FONTPROP (1UL << 6)
#define DTT_COLORPROP (1UL << 7)
#define DTT_STATEID (1UL << 8)
#define DTT_CALCRECT (1UL << 9)
#define DTT_APPLYOVERLAY (1UL << 10)
#define DTT_GLOWSIZE (1UL << 11)
#define DTT_CALLBACK (1UL << 12)
#define DTT_COMPOSITED (1UL << 13)

#define THEMEAPI EXTERN_C DECLSPEC_IMPORT HRESULT STDAPICALLTYPE
#define THEMEAPI_(type) EXTERN_C DECLSPEC_IMPORT type STDAPICALLTYPE
HRESULT WINAPI DrawThemeTextEx(HTHEME, HDC, int, int, LPCWSTR, int, DWORD, LPRECT, const DTTOPTS *);
HRESULT WINAPI DrawThemeEdge(HTHEME, HDC, int, int, LPCRECT, UINT, UINT, LPRECT);
HRESULT WINAPI DrawThemeIcon(HTHEME, HDC, int, int, LPCRECT, HANDLE, int);
HRESULT WINAPI GetThemeBackgroundContentRect(HTHEME, HDC, int, int, LPCRECT, LPRECT);
HRESULT WINAPI GetThemeBackgroundExtent(HTHEME, HDC, int, int, LPCRECT, LPRECT);
HRESULT WINAPI GetThemePartSize(HTHEME, HDC, int, int, LPCRECT, THEMESIZE, SIZE *);
HRESULT WINAPI GetThemeTextExtent(HTHEME, HDC, int, int, LPCWSTR, int, DWORD, LPCRECT, LPRECT);
HRESULT WINAPI GetThemeColor(HTHEME, int, int, int, COLORREF *);
HRESULT WINAPI GetThemeMetric(HTHEME, HDC, int, int, int, int *);
HRESULT WINAPI GetThemeInt(HTHEME, int, int, int, int *);
HRESULT WINAPI GetThemeBool(HTHEME, int, int, int, BOOL *);
HRESULT WINAPI GetThemeMargins(HTHEME, HDC, int, int, int, LPCRECT, MARGINS *);
HRESULT WINAPI GetThemeFont(HTHEME, HDC, int, int, int, LOGFONTW *);
COLORREF WINAPI GetThemeSysColor(HTHEME, int);
HBRUSH WINAPI GetThemeSysColorBrush(HTHEME, int);
HRESULT WINAPI GetThemeSysFont(HTHEME, int, LOGFONTW *);
int WINAPI GetThemeSysSize(HTHEME, int);
BOOL WINAPI GetThemeSysBool(HTHEME, int);
HRESULT WINAPI BufferedPaintInit(void);
HRESULT WINAPI BufferedPaintUnInit(void);
HPAINTBUFFER WINAPI BeginBufferedPaint(HDC, const RECT *, BP_BUFFERFORMAT, BP_PAINTPARAMS *, HDC *);
HRESULT WINAPI EndBufferedPaint(HPAINTBUFFER, BOOL);
HRESULT WINAPI BufferedPaintSetAlpha(HPAINTBUFFER, const RECT *, BYTE);
HRESULT WINAPI GetCurrentThemeName(LPWSTR, int, LPWSTR, int, LPWSTR, int);
/* buffered animations: painted at once here (no animation); a
   transition's duration: none */
typedef HANDLE HANIMATIONBUFFER;
typedef enum _BP_ANIMATIONSTYLE { BPAS_NONE, BPAS_LINEAR, BPAS_CUBIC, BPAS_SINE } BP_ANIMATIONSTYLE;
typedef struct _BP_ANIMATIONPARAMS { DWORD cbSize, dwFlags; BP_ANIMATIONSTYLE style; DWORD dwDuration; } BP_ANIMATIONPARAMS, *PBP_ANIMATIONPARAMS;
HANIMATIONBUFFER WINAPI BeginBufferedAnimation(HWND, HDC, const RECT *, BP_BUFFERFORMAT, BP_PAINTPARAMS *, BP_ANIMATIONPARAMS *, HDC *, HDC *);
HRESULT WINAPI EndBufferedAnimation(HANIMATIONBUFFER, BOOL);
BOOL WINAPI BufferedPaintRenderAnimation(HWND, HDC);
HRESULT WINAPI BufferedPaintStopAllAnimations(HWND);
HRESULT WINAPI GetThemeTransitionDuration(HTHEME, int, int, int, int, DWORD *);
#ifndef TMT_TRANSITIONDURATIONS
#define TMT_TRANSITIONDURATIONS 6000
#endif
#endif
#ifdef __cplusplus
}
#endif
