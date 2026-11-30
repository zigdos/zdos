/* <htmlhelp.h>: HTML Help (hhctrl): there's no help viewer here,
   HtmlHelp opens nothing (NULL) */
#pragma once
#pragma GCC system_header
#include "windows.h"
#ifdef __cplusplus
extern "C" {
#endif
#define HH_DISPLAY_TOPIC 0x0000
#define HH_HELP_FINDER 0x0000
#define HH_DISPLAY_TOC 0x0001
#define HH_DISPLAY_INDEX 0x0002
#define HH_DISPLAY_SEARCH 0x0003
#define HH_HELP_CONTEXT 0x000F
#define HH_CLOSE_ALL 0x0012
HWND WINAPI HtmlHelpW(HWND, LPCWSTR, UINT, DWORD_PTR);
HWND WINAPI HtmlHelpA(HWND, LPCSTR, UINT, DWORD_PTR);
#ifdef UNICODE
#define HtmlHelp HtmlHelpW
#else
#define HtmlHelp HtmlHelpA
#endif
#ifdef __cplusplus
}
#endif
