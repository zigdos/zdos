/* <usp10.h>: Uniscribe (GDI.ZDL's: left to right, a glyph per
   UTF-16 unit) */
#pragma once
#pragma GCC system_header
#include <windows.h>

#define USP_E_SCRIPT_NOT_IN_FONT ((HRESULT)0x80040200L)
#define SSA_FALLBACK 0x00000020

typedef void *SCRIPT_CACHE;

typedef struct tag_SCRIPT_CONTROL {
    DWORD uDefaultLanguage : 16;
    DWORD fContextDigits : 1;
    DWORD fInvertPreBoundDir : 1;
    DWORD fInvertPostBoundDir : 1;
    DWORD fLinkStringBefore : 1;
    DWORD fLinkStringAfter : 1;
    DWORD fNeutralOverride : 1;
    DWORD fNumericOverride : 1;
    DWORD fLegacyBidiClass : 1;
    DWORD fMergeNeutralItems : 1;
    DWORD fReserved : 7;
} SCRIPT_CONTROL;

typedef struct tag_SCRIPT_STATE {
    WORD uBidiLevel : 5;
    WORD fOverrideDirection : 1;
    WORD fInhibitSymSwap : 1;
    WORD fCharShape : 1;
    WORD fDigitSubstitute : 1;
    WORD fInhibitLigate : 1;
    WORD fDisplayZWG : 1;
    WORD fArabicNumContext : 1;
    WORD fGcpClusters : 1;
    WORD fReserved : 1;
    WORD fEngineReserved : 2;
} SCRIPT_STATE;

typedef struct tag_SCRIPT_ANALYSIS {
    WORD eScript : 10;
    WORD fRTL : 1;
    WORD fLayoutRTL : 1;
    WORD fLinkBefore : 1;
    WORD fLinkAfter : 1;
    WORD fLogicalOrder : 1;
    WORD fNoGlyphIndex : 1;
    SCRIPT_STATE s;
} SCRIPT_ANALYSIS;

typedef struct tag_SCRIPT_ITEM {
    int iCharPos;
    SCRIPT_ANALYSIS a;
} SCRIPT_ITEM;

typedef struct tag_SCRIPT_VISATTR {
    WORD uJustification : 4;
    WORD fClusterStart : 1;
    WORD fDiacritic : 1;
    WORD fZeroWidth : 1;
    WORD fReserved : 1;
    WORD fShapeReserved : 8;
} SCRIPT_VISATTR;

typedef struct tagGOFFSET {
    LONG du;
    LONG dv;
} GOFFSET;

typedef struct tag_SCRIPT_LOGATTR {
    BYTE fSoftBreak : 1;
    BYTE fWhiteSpace : 1;
    BYTE fCharStop : 1;
    BYTE fWordStop : 1;
    BYTE fInvalid : 1;
    BYTE fReserved : 3;
} SCRIPT_LOGATTR;

typedef struct {
    int cBytes;
    WORD wgBlank;
    WORD wgDefault;
    WORD wgInvalid;
    WORD wgKashida;
    int iKashidaWidth;
} SCRIPT_FONTPROPERTIES;

typedef struct {
    DWORD langid : 16;
    DWORD fNumeric : 1;
    DWORD fComplex : 1;
    DWORD fNeedsWordBreaking : 1;
    DWORD fNeedsCaretInfo : 1;
    DWORD bCharSet : 8;
    DWORD fControl : 1;
    DWORD fPrivateUseArea : 1;
    DWORD fNeedsCharacterJustify : 1;
    DWORD fInvalidGlyph : 1;
    DWORD fInvalidLogAttr : 1;
    DWORD fCDM : 1;
    DWORD fAmbiguousCharSet : 1;
    DWORD fClusterSizeVaries : 1;
    DWORD fRejectInvalid : 1;
} SCRIPT_PROPERTIES;

typedef struct {
    DWORD NationalDigitLanguage : 16;
    DWORD TraditionalDigitLanguage : 16;
    DWORD DigitSubstitute : 8;
    DWORD dwReserved;
} SCRIPT_DIGITSUBSTITUTE;

#define SIC_COMPLEX 1
#define SIC_ASCIIDIGIT 2
#define SIC_NEUTRAL 4
#define SGCM_RTL 1

HRESULT WINAPI ScriptItemize(const WCHAR *, int, int, const SCRIPT_CONTROL *, const SCRIPT_STATE *, SCRIPT_ITEM *, int *);
HRESULT WINAPI ScriptLayout(int, const BYTE *, int *, int *);
HRESULT WINAPI ScriptShape(HDC, SCRIPT_CACHE *, const WCHAR *, int, int, SCRIPT_ANALYSIS *, WORD *, WORD *, SCRIPT_VISATTR *, int *);
HRESULT WINAPI ScriptPlace(HDC, SCRIPT_CACHE *, const WORD *, int, const SCRIPT_VISATTR *, SCRIPT_ANALYSIS *, int *, GOFFSET *, ABC *);
HRESULT WINAPI ScriptTextOut(const HDC, SCRIPT_CACHE *, int, int, UINT, const RECT *, const SCRIPT_ANALYSIS *, const WCHAR *, int, const WORD *, int, const int *, const int *, const GOFFSET *);
HRESULT WINAPI ScriptCPtoX(int, BOOL, int, int, const WORD *, const SCRIPT_VISATTR *, const int *, const SCRIPT_ANALYSIS *, int *);
HRESULT WINAPI ScriptXtoCP(int, int, int, const WORD *, const SCRIPT_VISATTR *, const int *, const SCRIPT_ANALYSIS *, int *, int *);
HRESULT WINAPI ScriptFreeCache(SCRIPT_CACHE *);
HRESULT WINAPI ScriptBreak(const WCHAR *, int, const SCRIPT_ANALYSIS *, SCRIPT_LOGATTR *);
HRESULT WINAPI ScriptGetFontProperties(HDC, SCRIPT_CACHE *, SCRIPT_FONTPROPERTIES *);
HRESULT WINAPI ScriptGetProperties(const SCRIPT_PROPERTIES ***, int *);
HRESULT WINAPI ScriptIsComplex(const WCHAR *, int, DWORD);
HRESULT WINAPI ScriptJustify(const SCRIPT_VISATTR *, const int *, int, int, int, int *);
HRESULT WINAPI ScriptGetLogicalWidths(const SCRIPT_ANALYSIS *, int, int, const int *, const WORD *, const SCRIPT_VISATTR *, int *);
HRESULT WINAPI ScriptGetCMap(HDC, SCRIPT_CACHE *, const WCHAR *, int, DWORD, WORD *);
HRESULT WINAPI ScriptGetGlyphABCWidth(HDC, SCRIPT_CACHE *, WORD, ABC *);
HRESULT WINAPI ScriptCacheGetHeight(HDC, SCRIPT_CACHE *, long *);
HRESULT WINAPI ScriptRecordDigitSubstitution(LCID, SCRIPT_DIGITSUBSTITUTE *);
HRESULT WINAPI ScriptApplyDigitSubstitution(const SCRIPT_DIGITSUBSTITUTE *, SCRIPT_CONTROL *, SCRIPT_STATE *);
