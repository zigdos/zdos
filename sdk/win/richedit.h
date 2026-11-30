/* <richedit.h>: the Rich Edit control (formatted text, MSFTEDIT's
   RICHEDIT50W): its class names, messages and records. The control
   itself isn't in ZDOS yet (creating one fails). */
#pragma once
#pragma GCC system_header
#include "windows.h"
#include "commctrl.h"
#ifdef __cplusplus
extern "C" {
#endif
#define RICHEDIT_CLASSA "RichEdit20A"
#define RICHEDIT_CLASSW L"RichEdit20W"
#define RICHEDIT_CLASS10A "RICHEDIT"
#define MSFTEDIT_CLASS L"RICHEDIT50W"
#ifdef UNICODE
#define RICHEDIT_CLASS RICHEDIT_CLASSW
#else
#define RICHEDIT_CLASS RICHEDIT_CLASSA
#endif

/* MESSAGES */
#define EM_CANPASTE (WM_USER + 50)
#define EM_DISPLAYBAND (WM_USER + 51)
#define EM_EXGETSEL (WM_USER + 52)
#define EM_EXLIMITTEXT (WM_USER + 53)
#define EM_EXLINEFROMCHAR (WM_USER + 54)
#define EM_EXSETSEL (WM_USER + 55)
#define EM_FINDTEXT (WM_USER + 56)
#define EM_FORMATRANGE (WM_USER + 57)
#define EM_GETCHARFORMAT (WM_USER + 58)
#define EM_GETEVENTMASK (WM_USER + 59)
#define EM_GETOLEINTERFACE (WM_USER + 60)
#define EM_GETPARAFORMAT (WM_USER + 61)
#define EM_GETSELTEXT (WM_USER + 62)
#define EM_HIDESELECTION (WM_USER + 63)
#define EM_PASTESPECIAL (WM_USER + 64)
#define EM_REQUESTRESIZE (WM_USER + 65)
#define EM_SELECTIONTYPE (WM_USER + 66)
#define EM_SETBKGNDCOLOR (WM_USER + 67)
#define EM_SETCHARFORMAT (WM_USER + 68)
#define EM_SETEVENTMASK (WM_USER + 69)
#define EM_SETOLECALLBACK (WM_USER + 70)
#define EM_SETPARAFORMAT (WM_USER + 71)
#define EM_SETTARGETDEVICE (WM_USER + 72)
#define EM_STREAMIN (WM_USER + 73)
#define EM_STREAMOUT (WM_USER + 74)
#define EM_GETTEXTRANGE (WM_USER + 75)
#define EM_FINDWORDBREAK (WM_USER + 76)
#define EM_SETOPTIONS (WM_USER + 77)
#define EM_GETOPTIONS (WM_USER + 78)
#define EM_FINDTEXTEX (WM_USER + 79)
#define EM_SETUNDOLIMIT (WM_USER + 82)
#define EM_REDO (WM_USER + 84)
#define EM_CANREDO (WM_USER + 85)
#define EM_AUTOURLDETECT (WM_USER + 91)
#define EM_GETTEXTEX (WM_USER + 94)
#define EM_GETTEXTLENGTHEX (WM_USER + 95)
#define EM_SETTEXTMODE (WM_USER + 89)
#define EM_GETTEXTMODE (WM_USER + 90)
#define EM_SETTEXTEX (WM_USER + 97)
#define EM_SETZOOM (WM_USER + 225)
#define EM_GETZOOM (WM_USER + 224)
#define EM_SETEDITSTYLE (WM_USER + 204)
#define EM_GETEDITSTYLE (WM_USER + 205)
#define SES_EMULATESYSEDIT 1
#define SES_BEEPONMAXTEXT 2
#define SES_EXTENDBACKCOLOR 4
#define SES_NOIME 128
#define SES_USECRLF 0x00002000
#define SES_HIDEGRIDLINES 0x00020000
#define AURL_ENABLEURL 1
#define AURL_ENABLEEMAILADDR 2
#define AURL_ENABLETELNO 4
#define AURL_ENABLEEAURLS 8
#define AURL_ENABLEDRIVELETTERS 16
#define AURL_DISABLEMIXEDLGC 32
#define EM_GETEDITSTYLE (WM_USER + 205)
#define EM_GETSCROLLPOS (WM_USER + 221)
#define EM_SETSCROLLPOS (WM_USER + 222)
#define EM_SETFONTSIZE (WM_USER + 223)

/* NOTIFICATIONS, the event mask */
#define EN_MSGFILTER 0x0700
#define EN_REQUESTRESIZE 0x0701
#define EN_SELCHANGE 0x0702
#define EN_DROPFILES 0x0703
#define EN_PROTECTED 0x0704
#define EN_LINK 0x070b
#define ENM_NONE 0x00000000
#define ENM_CHANGE 0x00000001
#define ENM_UPDATE 0x00000002
#define ENM_SCROLL 0x00000004
#define ENM_KEYEVENTS 0x00010000
#define ENM_MOUSEEVENTS 0x00020000
#define ENM_REQUESTRESIZE 0x00040000
#define ENM_SELCHANGE 0x00080000
#define ENM_LINK 0x04000000

/* CHARACTER AND PARAGRAPH FORMATS */
#define CFM_BOLD 0x00000001
#define CFM_ITALIC 0x00000002
#define CFM_UNDERLINE 0x00000004
#define CFM_STRIKEOUT 0x00000008
#define CFM_PROTECTED 0x00000010
#define CFM_LINK 0x00000020
#define CFM_SIZE 0x80000000
#define CFM_COLOR 0x40000000
#define CFM_FACE 0x20000000
#define CFM_OFFSET 0x10000000
#define CFM_CHARSET 0x08000000
#define CFM_BACKCOLOR 0x04000000
#define CFM_WEIGHT 0x00400000
#define CFE_BOLD 0x0001
#define CFE_ITALIC 0x0002
#define CFE_UNDERLINE 0x0004
#define CFE_STRIKEOUT 0x0008
#define CFE_PROTECTED 0x0010
#define CFE_LINK 0x0020
#define CFE_AUTOCOLOR 0x40000000
#define CFE_AUTOBACKCOLOR 0x04000000
#define SCF_DEFAULT 0x0000
#define SCF_SELECTION 0x0001
#define SCF_WORD 0x0002
#define SCF_ALL 0x0004
#define PFM_STARTINDENT 0x00000001
#define PFM_RIGHTINDENT 0x00000002
#define PFM_OFFSET 0x00000004
#define PFM_ALIGNMENT 0x00000008
#define PFM_TABSTOPS 0x00000010
#define PFM_NUMBERING 0x00000020
#define PFM_SPACEBEFORE 0x00000040
#define PFM_SPACEAFTER 0x00000080
#define PFM_LINESPACING 0x00000100
#define PFA_LEFT 1
#define PFA_RIGHT 2
#define PFA_CENTER 3
#define PFA_JUSTIFY 4
#define MAX_TAB_STOPS 32
typedef struct _charformatw {
    UINT cbSize;
    DWORD dwMask, dwEffects;
    LONG yHeight, yOffset;
    COLORREF crTextColor;
    BYTE bCharSet, bPitchAndFamily;
    WCHAR szFaceName[LF_FACESIZE];
} CHARFORMATW;
typedef struct _charformat2w {
    UINT cbSize;
    DWORD dwMask, dwEffects;
    LONG yHeight, yOffset;
    COLORREF crTextColor;
    BYTE bCharSet, bPitchAndFamily;
    WCHAR szFaceName[LF_FACESIZE];
    WORD wWeight;
    SHORT sSpacing;
    COLORREF crBackColor;
    LCID lcid;
    DWORD dwReserved;
    SHORT sStyle;
    WORD wKerning;
    BYTE bUnderlineType, bAnimation, bRevAuthor, bReserved1;
} CHARFORMAT2W;
typedef struct _paraformat {
    UINT cbSize;
    DWORD dwMask;
    WORD wNumbering, wEffects;
    LONG dxStartIndent, dxRightIndent, dxOffset;
    WORD wAlignment;
    SHORT cTabCount;
    LONG rgxTabs[MAX_TAB_STOPS];
} PARAFORMAT;
typedef struct _paraformat2 {
    UINT cbSize;
    DWORD dwMask;
    WORD wNumbering, wEffects;
    LONG dxStartIndent, dxRightIndent, dxOffset;
    WORD wAlignment;
    SHORT cTabCount;
    LONG rgxTabs[MAX_TAB_STOPS];
    LONG dySpaceBefore, dySpaceAfter, dyLineSpacing;
    SHORT sStyle;
    BYTE bLineSpacingRule, bOutlineLevel;
    WORD wShadingWeight, wShadingStyle, wNumberingStart, wNumberingStyle, wNumberingTab, wBorderSpace, wBorderWidth, wBorders;
} PARAFORMAT2;
#define CHARFORMAT CHARFORMATW
#define CHARFORMAT2 CHARFORMAT2W

/* RANGES, TEXT, STREAMS */
typedef struct _charrange { LONG cpMin, cpMax; } CHARRANGE;
typedef struct _textrangew { CHARRANGE chrg; LPWSTR lpstrText; } TEXTRANGEW;
typedef struct _findtextexw { CHARRANGE chrg; LPCWSTR lpstrText; CHARRANGE chrgText; } FINDTEXTEXW;
typedef struct _gettextex { DWORD cb, flags; UINT codepage; LPCSTR lpDefaultChar; LPBOOL lpUsedDefChar; } GETTEXTEX;
typedef struct _gettextlengthex { DWORD flags; UINT codepage; } GETTEXTLENGTHEX;
typedef struct _settextex { DWORD flags; UINT codepage; } SETTEXTEX;
typedef DWORD(CALLBACK *EDITSTREAMCALLBACK)(DWORD_PTR, LPBYTE, LONG, LONG *);
typedef struct _editstream { DWORD_PTR dwCookie; DWORD dwError; EDITSTREAMCALLBACK pfnCallback; } EDITSTREAM;
typedef struct _enlink { NMHDR nmhdr; UINT msg; WPARAM wParam; LPARAM lParam; CHARRANGE chrg; } ENLINK;
typedef struct _selchange { NMHDR nmhdr; CHARRANGE chrg; WORD seltyp; } SELCHANGE;
#define TEXTRANGE TEXTRANGEW
#define FINDTEXTEX FINDTEXTEXW
#define SF_TEXT 0x0001
#define SF_RTF 0x0002
#define SF_RTFNOOBJS 0x0003
#define SF_TEXTIZED 0x0004
#define SF_UNICODE 0x0010
#define SFF_SELECTION 0x8000
#define ST_DEFAULT 0
#define ST_KEEPUNDO 1
#define ST_SELECTION 2
#define ST_NEWCHARS 4
#define ST_UNICODE 8
#define GT_DEFAULT 0
#define GT_USECRLF 1
#define GT_SELECTION 2
#define GTL_DEFAULT 0
#define GTL_USECRLF 1
#define GTL_PRECISE 2
#define GTL_NUMCHARS 8
#define GTL_NUMBYTES 16
#define TM_PLAINTEXT 1
#define TM_RICHTEXT 2
#define ECO_AUTOVSCROLL 0x00000040
#define ECO_AUTOHSCROLL 0x00000080
#define ECO_NOHIDESEL 0x00000100
#define ECO_READONLY 0x00000800
#define ECO_WANTRETURN 0x00001000
#define ECO_SELECTIONBAR 0x01000000
#define ECOOP_SET 0x0001
#define ECOOP_OR 0x0002
#define ECOOP_AND 0x0003
#define ECOOP_XOR 0x0004
#ifdef __cplusplus
}
#endif
