/* <prsht.h>: property sheets (COMCTL.ZDL): pages of dialogs in tabs,
   OK, Cancel and Apply below */
#pragma once
#pragma GCC system_header
#include "windows.h"
#include "commctrl.h"
#ifdef __cplusplus
extern "C" {
#endif
struct _PSP;
typedef struct _PSP *HPROPSHEETPAGE;
struct _PROPSHEETPAGEW;
typedef UINT(CALLBACK *LPFNPSPCALLBACKW)(HWND, UINT, struct _PROPSHEETPAGEW *);
typedef int(CALLBACK *PFNPROPSHEETCALLBACK)(HWND, UINT, LPARAM);
typedef struct _PROPSHEETPAGEW {
    DWORD dwSize, dwFlags;
    HINSTANCE hInstance;
    union { LPCWSTR pszTemplate; const DLGTEMPLATE *pResource; };
    union { HICON hIcon; LPCWSTR pszIcon; };
    LPCWSTR pszTitle;
    DLGPROC pfnDlgProc;
    LPARAM lParam;
    LPFNPSPCALLBACKW pfnCallback;
    UINT *pcRefParent;
    LPCWSTR pszHeaderTitle, pszHeaderSubTitle;
    HANDLE hActCtx;
    union { HBITMAP hbmHeader; LPCWSTR pszbmHeader; };
} PROPSHEETPAGEW, *LPPROPSHEETPAGEW;
typedef const PROPSHEETPAGEW *LPCPROPSHEETPAGEW;
typedef struct _PROPSHEETHEADERW {
    DWORD dwSize, dwFlags;
    HWND hwndParent;
    HINSTANCE hInstance;
    union { HICON hIcon; LPCWSTR pszIcon; };
    LPCWSTR pszCaption;
    UINT nPages;
    union { UINT nStartPage; LPCWSTR pStartPage; };
    union { LPCPROPSHEETPAGEW ppsp; HPROPSHEETPAGE *phpage; };
    PFNPROPSHEETCALLBACK pfnCallback;
    union { HBITMAP hbmWatermark; LPCWSTR pszbmWatermark; };
    HPALETTE hplWatermark;
    union { HBITMAP hbmHeader; LPCWSTR pszbmHeader; };
} PROPSHEETHEADERW, *LPPROPSHEETHEADERW;
typedef const PROPSHEETHEADERW *LPCPROPSHEETHEADERW;
typedef struct _PSHNOTIFY { NMHDR hdr; LPARAM lParam; } PSHNOTIFY, *LPPSHNOTIFY;
INT_PTR WINAPI PropertySheetW(LPCPROPSHEETHEADERW);
HPROPSHEETPAGE WINAPI CreatePropertySheetPageW(LPCPROPSHEETPAGEW);
BOOL WINAPI DestroyPropertySheetPage(HPROPSHEETPAGE);
/* A forms: the same, with ANSI (UTF-8) strings */
struct _PROPSHEETPAGEA;
typedef UINT(CALLBACK *LPFNPSPCALLBACKA)(HWND, UINT, struct _PROPSHEETPAGEA *);
typedef struct _PROPSHEETPAGEA {
    DWORD dwSize, dwFlags;
    HINSTANCE hInstance;
    union { LPCSTR pszTemplate; const DLGTEMPLATE *pResource; };
    union { HICON hIcon; LPCSTR pszIcon; };
    LPCSTR pszTitle;
    DLGPROC pfnDlgProc;
    LPARAM lParam;
    LPFNPSPCALLBACKA pfnCallback;
    UINT *pcRefParent;
    LPCSTR pszHeaderTitle, pszHeaderSubTitle;
    HANDLE hActCtx;
    union { HBITMAP hbmHeader; LPCSTR pszbmHeader; };
} PROPSHEETPAGEA, *LPPROPSHEETPAGEA;
typedef const PROPSHEETPAGEA *LPCPROPSHEETPAGEA;
typedef struct _PROPSHEETHEADERA {
    DWORD dwSize, dwFlags;
    HWND hwndParent;
    HINSTANCE hInstance;
    union { HICON hIcon; LPCSTR pszIcon; };
    LPCSTR pszCaption;
    UINT nPages;
    union { UINT nStartPage; LPCSTR pStartPage; };
    union { LPCPROPSHEETPAGEA ppsp; HPROPSHEETPAGE *phpage; };
    PFNPROPSHEETCALLBACK pfnCallback;
    union { HBITMAP hbmWatermark; LPCSTR pszbmWatermark; };
    HPALETTE hplWatermark;
    union { HBITMAP hbmHeader; LPCSTR pszbmHeader; };
} PROPSHEETHEADERA, *LPPROPSHEETHEADERA;
typedef const PROPSHEETHEADERA *LPCPROPSHEETHEADERA;
INT_PTR WINAPI PropertySheetA(LPCPROPSHEETHEADERA);
HPROPSHEETPAGE WINAPI CreatePropertySheetPageA(LPCPROPSHEETPAGEA);
#define PSCB_INITIALIZED 1
#define PSCB_PRECREATE 2
#define PSPCB_ADDREF 0
#define PSPCB_RELEASE 1
#define PSPCB_CREATE 2
#define PropSheet_Changed(d, p) SendMessageW((d), PSM_CHANGED, (WPARAM)(p), 0)
#define PropSheet_UnChanged(d, p) SendMessageW((d), PSM_UNCHANGED, (WPARAM)(p), 0)
#define PropSheet_SetCurSel(d, h, i) SendMessageW((d), PSM_SETCURSEL, (WPARAM)(i), (LPARAM)(h))
#define PropSheet_GetTabControl(d) (HWND)SendMessageW((d), PSM_GETTABCONTROL, 0, 0)
#define PropSheet_GetCurrentPageHwnd(d) (HWND)SendMessageW((d), PSM_GETCURRENTPAGEHWND, 0, 0)
#define PropSheet_SetWizButtons(d, f) PostMessageW((d), PSM_SETWIZBUTTONS, 0, (LPARAM)(f))
#ifdef UNICODE
#define PROPSHEETPAGE PROPSHEETPAGEW
#define LPPROPSHEETPAGE LPPROPSHEETPAGEW
#define LPCPROPSHEETPAGE LPCPROPSHEETPAGEW
#define PROPSHEETHEADER PROPSHEETHEADERW
#define LPPROPSHEETHEADER LPPROPSHEETHEADERW
#define LPCPROPSHEETHEADER LPCPROPSHEETHEADERW
#define PropertySheet PropertySheetW
#define CreatePropertySheetPage CreatePropertySheetPageW
#else
#define PROPSHEETPAGE PROPSHEETPAGEA
#define LPPROPSHEETPAGE LPPROPSHEETPAGEA
#define LPCPROPSHEETPAGE LPCPROPSHEETPAGEA
#define PROPSHEETHEADER PROPSHEETHEADERA
#define LPPROPSHEETHEADER LPPROPSHEETHEADERA
#define LPCPROPSHEETHEADER LPCPROPSHEETHEADERA
#define PropertySheet PropertySheetA
#define CreatePropertySheetPage CreatePropertySheetPageA
#endif
#ifdef __cplusplus
}
#endif
