/* <shlwapi.h>: the shell's light API (SHLWAPI.ZDL): paths, strings,
   the registry in one call, associations, colours, URLs; a DLL's
   version records (DllGetVersion) */
#pragma once
#pragma GCC system_header
#include "windows.h"
#include "objbase.h"
#ifdef __cplusplus
extern "C" {
#endif
typedef struct _DLLVERSIONINFO { DWORD cbSize, dwMajorVersion, dwMinorVersion, dwBuildNumber, dwPlatformID; } DLLVERSIONINFO;
typedef struct _DLLVERSIONINFO2 { DLLVERSIONINFO info1; DWORD dwFlags; ULONGLONG ullVersion; } DLLVERSIONINFO2;
typedef HRESULT(CALLBACK *DLLGETVERSIONPROC)(DLLVERSIONINFO *);
#define DLLVER_PLATFORM_WINDOWS 0x00000001
#define DLLVER_PLATFORM_NT 0x00000002
#ifndef RC_INVOKED

/* PATHS */
BOOL WINAPI PathFileExistsW(LPCWSTR);
BOOL WINAPI PathFileExistsA(LPCSTR);
BOOL WINAPI PathIsDirectoryW(LPCWSTR);
BOOL WINAPI PathIsDirectoryA(LPCSTR);
BOOL WINAPI PathIsDirectoryEmptyW(LPCWSTR);
LPWSTR WINAPI PathFindFileNameW(LPCWSTR);
LPSTR WINAPI PathFindFileNameA(LPCSTR);
LPWSTR WINAPI PathFindExtensionW(LPCWSTR);
LPSTR WINAPI PathFindExtensionA(LPCSTR);
BOOL WINAPI PathRemoveFileSpecW(LPWSTR);
BOOL WINAPI PathRemoveFileSpecA(LPSTR);
LPWSTR WINAPI PathAddBackslashW(LPWSTR);
LPSTR WINAPI PathAddBackslashA(LPSTR);
LPWSTR WINAPI PathRemoveBackslashW(LPWSTR);
LPSTR WINAPI PathRemoveBackslashA(LPSTR);
BOOL WINAPI PathCanonicalizeW(LPWSTR, LPCWSTR);
BOOL WINAPI PathCanonicalizeA(LPSTR, LPCSTR);
LPWSTR WINAPI PathCombineW(LPWSTR, LPCWSTR, LPCWSTR);
LPSTR WINAPI PathCombineA(LPSTR, LPCSTR, LPCSTR);
BOOL WINAPI PathAppendW(LPWSTR, LPCWSTR);
BOOL WINAPI PathAppendA(LPSTR, LPCSTR);
BOOL WINAPI PathIsRelativeW(LPCWSTR);
BOOL WINAPI PathIsRelativeA(LPCSTR);
BOOL WINAPI PathIsRootW(LPCWSTR);
BOOL WINAPI PathIsRootA(LPCSTR);
void WINAPI PathStripPathW(LPWSTR);
void WINAPI PathStripPathA(LPSTR);
BOOL WINAPI PathStripToRootW(LPWSTR);
void WINAPI PathRemoveExtensionW(LPWSTR);
void WINAPI PathRemoveExtensionA(LPSTR);
BOOL WINAPI PathRenameExtensionW(LPWSTR, LPCWSTR);
BOOL WINAPI PathRenameExtensionA(LPSTR, LPCSTR);
BOOL WINAPI PathAddExtensionW(LPWSTR, LPCWSTR);
BOOL WINAPI PathQuoteSpacesW(LPWSTR);
BOOL WINAPI PathUnquoteSpacesW(LPWSTR);
BOOL WINAPI PathMatchSpecW(LPCWSTR, LPCWSTR);
BOOL WINAPI PathMatchSpecA(LPCSTR, LPCSTR);
LPWSTR WINAPI PathGetArgsW(LPCWSTR);
void WINAPI PathRemoveArgsW(LPWSTR);
LPWSTR WINAPI PathSkipRootW(LPCWSTR);
BOOL WINAPI PathIsUNCW(LPCWSTR);
BOOL WINAPI PathIsNetworkPathW(LPCWSTR);
BOOL WINAPI PathIsURLW(LPCWSTR);
int WINAPI PathGetDriveNumberW(LPCWSTR);
LPWSTR WINAPI PathBuildRootW(LPWSTR, int);
BOOL WINAPI PathIsPrefixW(LPCWSTR, LPCWSTR);
BOOL WINAPI PathIsSameRootW(LPCWSTR, LPCWSTR);
int WINAPI PathCommonPrefixW(LPCWSTR, LPCWSTR, LPWSTR);
BOOL WINAPI PathRelativePathToW(LPWSTR, LPCWSTR, DWORD, LPCWSTR, DWORD);
LPWSTR WINAPI PathFindNextComponentW(LPCWSTR);
void WINAPI PathRemoveBlanksW(LPWSTR);
BOOL WINAPI PathCompactPathExW(LPWSTR, LPCWSTR, UINT, DWORD);
HRESULT WINAPI PathCreateFromUrlW(LPCWSTR, LPWSTR, DWORD *, DWORD);
HRESULT WINAPI UrlCreateFromPathW(LPCWSTR, LPWSTR, DWORD *, DWORD);
BOOL WINAPI PathFindOnPathW(LPWSTR, LPCWSTR *);

/* STRINGS */
int WINAPI StrCmpW(LPCWSTR, LPCWSTR);
int WINAPI StrCmpIW(LPCWSTR, LPCWSTR);
int WINAPI StrCmpNW(LPCWSTR, LPCWSTR, int);
int WINAPI StrCmpNIW(LPCWSTR, LPCWSTR, int);
int WINAPI StrCmpNA(LPCSTR, LPCSTR, int);
int WINAPI StrCmpNIA(LPCSTR, LPCSTR, int);
BOOL WINAPI StrIsIntlEqualW(BOOL, LPCWSTR, LPCWSTR, int);
BOOL WINAPI ChrCmpIW(WCHAR, WCHAR);
LPWSTR WINAPI StrStrW(LPCWSTR, LPCWSTR);
LPWSTR WINAPI StrStrIW(LPCWSTR, LPCWSTR);
LPSTR WINAPI StrStrA(LPCSTR, LPCSTR);
LPSTR WINAPI StrStrIA(LPCSTR, LPCSTR);
LPWSTR WINAPI StrChrW(LPCWSTR, WCHAR);
LPWSTR WINAPI StrChrIW(LPCWSTR, WCHAR);
LPSTR WINAPI StrChrA(LPCSTR, WORD);
LPSTR WINAPI StrChrIA(LPCSTR, WORD);
int WINAPI StrCmpIA(LPCSTR, LPCSTR);
int WINAPI StrCmpA(LPCSTR, LPCSTR);
int WINAPI StrCmpCA(LPCSTR, LPCSTR);
int WINAPI StrCmpICA(LPCSTR, LPCSTR);
int WINAPI StrCmpCW(LPCWSTR, LPCWSTR);
int WINAPI StrCmpICW(LPCWSTR, LPCWSTR);
int WINAPI StrSpnA(LPCSTR, LPCSTR);
LPWSTR WINAPI StrRChrW(LPCWSTR, LPCWSTR, WCHAR);
LPWSTR WINAPI StrRChrIW(LPCWSTR, LPCWSTR, WCHAR);
LPWSTR WINAPI StrPBrkW(LPCWSTR, LPCWSTR);
int WINAPI StrSpnW(LPCWSTR, LPCWSTR);
int WINAPI StrCSpnW(LPCWSTR, LPCWSTR);
int WINAPI StrCSpnA(LPCSTR, LPCSTR);
LPWSTR WINAPI StrCpyW(LPWSTR, LPCWSTR);
LPWSTR WINAPI StrCpyNW(LPWSTR, LPCWSTR, int);
LPWSTR WINAPI StrCatW(LPWSTR, LPCWSTR);
LPWSTR WINAPI StrCatBuffW(LPWSTR, LPCWSTR, int);
LPWSTR WINAPI StrNCatW(LPWSTR, LPCWSTR, int);
LPWSTR WINAPI StrDupW(LPCWSTR);
LPSTR WINAPI StrDupA(LPCSTR);
HRESULT WINAPI SHStrDupW(LPCWSTR, LPWSTR *);
HRESULT WINAPI SHStrDupA(LPCSTR, LPWSTR *);
int WINAPI StrToIntW(LPCWSTR);
int WINAPI StrToIntA(LPCSTR);
BOOL WINAPI StrToIntExW(LPCWSTR, DWORD, int *);
BOOL WINAPI StrToIntExA(LPCSTR, DWORD, int *);
BOOL WINAPI StrToInt64ExW(LPCWSTR, DWORD, LONGLONG *);
BOOL WINAPI StrTrimW(LPWSTR, LPCWSTR);
BOOL WINAPI StrTrimA(LPSTR, LPCSTR);
int WINAPI StrCmpLogicalW(LPCWSTR, LPCWSTR);
LPWSTR WINAPI StrFormatByteSizeW(LONGLONG, LPWSTR, UINT);
LPSTR WINAPI StrFormatByteSize64A(LONGLONG, LPSTR, UINT);
HRESULT WINAPI StrFormatByteSizeEx(ULONGLONG, DWORD, LPWSTR, UINT);
LPWSTR WINAPI StrFormatKBSizeW(LONGLONG, LPWSTR, UINT);
HRESULT WINAPI StrRetToBufW(void *, const void *, LPWSTR, UINT);
HRESULT WINAPI StrRetToStrW(void *, const void *, LPWSTR *);
int WINAPI SHAnsiToUnicode(LPCSTR, LPWSTR, int);
int WINAPI SHUnicodeToAnsi(LPCWSTR, LPSTR, int);
/* the C library's (cdecl, C's va_list) */
int wnsprintfW(LPWSTR, int, LPCWSTR, ...);
int wnsprintfA(LPSTR, int, LPCSTR, ...);
int wvnsprintfW(LPWSTR, int, LPCWSTR, va_list);
int wvnsprintfA(LPSTR, int, LPCSTR, va_list);

/* THE REGISTRY IN ONE CALL */
LSTATUS WINAPI SHGetValueW(HKEY, LPCWSTR, LPCWSTR, DWORD *, void *, DWORD *);
LSTATUS WINAPI SHGetValueA(HKEY, LPCSTR, LPCSTR, DWORD *, void *, DWORD *);
LSTATUS WINAPI SHSetValueW(HKEY, LPCWSTR, LPCWSTR, DWORD, LPCVOID, DWORD);
LSTATUS WINAPI SHDeleteKeyW(HKEY, LPCWSTR);
LSTATUS WINAPI SHDeleteValueW(HKEY, LPCWSTR, LPCWSTR);
LSTATUS WINAPI SHQueryValueExW(HKEY, LPCWSTR, DWORD *, DWORD *, void *, DWORD *);
LSTATUS WINAPI SHRegGetValueW(HKEY, LPCWSTR, LPCWSTR, DWORD, DWORD *, void *, DWORD *);

/* THE REST */
BOOL WINAPI IsOS(DWORD);
HRESULT WINAPI AssocQueryStringW(DWORD, DWORD, LPCWSTR, LPCWSTR, LPWSTR, DWORD *);
void WINAPI ColorRGBToHLS(COLORREF, WORD *, WORD *, WORD *);
COLORREF WINAPI ColorHLSToRGB(WORD, WORD, WORD);
COLORREF WINAPI ColorAdjustLuma(COLORREF, int, BOOL);
HRESULT WINAPI UrlEscapeW(LPCWSTR, LPWSTR, DWORD *, DWORD);
HRESULT WINAPI UrlUnescapeW(LPWSTR, LPWSTR, DWORD *, DWORD);
BOOL WINAPI UrlIsW(LPCWSTR, DWORD);
typedef struct { const IID *piid; DWORD dwOffset; } QITAB, *LPQITAB;
#define QITABENT(Cthis, Ifoo) { &IID_##Ifoo, (DWORD)((char *)(Ifoo *)((Cthis *)8) - (char *)8) }
HRESULT WINAPI QISearch(void *, const QITAB *, REFIID, void **);
HRESULT WINAPI SHAutoComplete(HWND, DWORD);
HRESULT WINAPI SHCreateStreamOnFileW(LPCWSTR, DWORD, struct IStream **);
HRESULT WINAPI SHCreateStreamOnFileEx(LPCWSTR, DWORD, DWORD, BOOL, struct IStream *, struct IStream **);
HRESULT WINAPI SHLoadIndirectString(LPCWSTR, LPWSTR, UINT, void **);
int WINAPI GetMenuPosFromID(HMENU, UINT);
HRESULT WINAPI HashData(const BYTE *, DWORD, BYTE *, DWORD);
#endif

#define STIF_DEFAULT 0x00000000L
#define STIF_SUPPORT_HEX 0x00000001L
#define URL_ESCAPE_SPACES_ONLY 0x04000000
#define URL_ESCAPE_PERCENT 0x00001000
#define URL_UNESCAPE_INPLACE 0x00100000
#define URLIS_URL 0
#define URLIS_FILEURL 3
#define SHACF_DEFAULT 0x00000000
#define SHACF_FILESYSTEM 0x00000001
#define SHACF_URLALL 0x00000006
#define SHACF_FILESYS_ONLY 0x00000010
#define SHACF_FILESYS_DIRS 0x00000020
#define SHACF_URLHISTORY 0x00000002
#define SHACF_URLMRU 0x00000004
#define SHACF_USETAB 0x00000008
#define SHACF_VIRTUAL_NAMESPACE 0x00000040
#define SHACF_AUTOSUGGEST_FORCE_ON 0x10000000
#define SHACF_AUTOSUGGEST_FORCE_OFF 0x20000000
#define SHACF_AUTOAPPEND_FORCE_ON 0x40000000
#define SHACF_AUTOAPPEND_FORCE_OFF 0x80000000
#define OS_WINDOWS 0
#define OS_NT 1
#define OS_WIN2000ORGREATER 7
#define OS_XPORGREATER 18
#define OS_PROFESSIONAL 20
#define OS_WOW6432 30
#define ASSOCF_NONE 0x00000000
#define ASSOCF_INIT_NOREMAPCLSID 0x00000001
#define ASSOCF_NOTRUNCATE 0x00000020
#define ASSOCF_VERIFY 0x00000040
#define ASSOCF_INIT_IGNOREUNKNOWN 0x00000400
typedef enum { ASSOCSTR_COMMAND = 1, ASSOCSTR_EXECUTABLE, ASSOCSTR_FRIENDLYDOCNAME, ASSOCSTR_FRIENDLYAPPNAME, ASSOCSTR_NOOPEN, ASSOCSTR_SHELLNEWVALUE, ASSOCSTR_DDECOMMAND, ASSOCSTR_DDEIFEXEC, ASSOCSTR_DDEAPPLICATION, ASSOCSTR_DDETOPIC, ASSOCSTR_INFOTIP, ASSOCSTR_QUICKTIP, ASSOCSTR_TILEINFO, ASSOCSTR_CONTENTTYPE, ASSOCSTR_DEFAULTICON } ASSOCSTR;
/* URLS' escaping */
#define URL_UNESCAPE_AS_UTF8 0x00040000
#define URL_ESCAPE_AS_UTF8 0x00040000
#define URL_ESCAPE_URI_COMPONENT 0x00080000
#define URL_ESCAPE_SEGMENT_ONLY 0x00002000
#define URL_BROWSER_MODE 0x02000000
#define URL_UNESCAPE 0x10000000
#define URL_ESCAPE_UNSAFE 0x20000000
#define URL_DONT_SIMPLIFY 0x08000000
#define URL_PLUGGABLE_PROTOCOL 0x40000000

#define SRRF_RT_REG_SZ 0x00000002
typedef enum { SFBS_FLAGS_ROUND_TO_NEAREST_DISPLAYED_DIGIT = 0x0001, SFBS_FLAGS_TRUNCATE_UNDISPLAYED_DECIMAL_DIGITS = 0x0002 } SFBS_FLAGS;
#define SRRF_RT_REG_DWORD 0x00000010
#define SRRF_RT_ANY 0x0000ffff

#ifdef UNICODE
#define PathFileExists PathFileExistsW
#define PathIsDirectory PathIsDirectoryW
#define PathFindFileName PathFindFileNameW
#define PathFindExtension PathFindExtensionW
#define PathRemoveFileSpec PathRemoveFileSpecW
#define PathAddBackslash PathAddBackslashW
#define PathRemoveBackslash PathRemoveBackslashW
#define PathCanonicalize PathCanonicalizeW
#define PathCombine PathCombineW
#define PathAppend PathAppendW
#define PathIsRelative PathIsRelativeW
#define PathIsRoot PathIsRootW
#define PathStripPath PathStripPathW
#define PathRemoveExtension PathRemoveExtensionW
#define PathRenameExtension PathRenameExtensionW
#define PathMatchSpec PathMatchSpecW
#define StrStr StrStrW
#define StrStrI StrStrIW
#define StrChr StrChrW
#define StrCmpN StrCmpNW
#define StrCmpNI StrCmpNIW
#define StrDup StrDupW
#define StrToInt StrToIntW
#define StrToIntEx StrToIntExW
#define StrTrim StrTrimW
#define SHGetValue SHGetValueW
#define wnsprintf wnsprintfW
#define wvnsprintf wvnsprintfW
#else
#define PathFileExists PathFileExistsA
#define PathIsDirectory PathIsDirectoryA
#define PathFindFileName PathFindFileNameA
#define PathFindExtension PathFindExtensionA
#define PathRemoveFileSpec PathRemoveFileSpecA
#define PathAddBackslash PathAddBackslashA
#define PathRemoveBackslash PathRemoveBackslashA
#define PathCanonicalize PathCanonicalizeA
#define PathCombine PathCombineA
#define PathAppend PathAppendA
#define PathIsRelative PathIsRelativeA
#define PathIsRoot PathIsRootA
#define PathStripPath PathStripPathA
#define PathRemoveExtension PathRemoveExtensionA
#define PathRenameExtension PathRenameExtensionA
#define PathMatchSpec PathMatchSpecA
#define StrStr StrStrA
#define StrStrI StrStrIA
#define StrChr StrChrA
#define StrCmpN StrCmpNA
#define StrCmpNI StrCmpNIA
#define StrDup StrDupA
#define StrToInt StrToIntA
#define StrToIntEx StrToIntExA
#define StrTrim StrTrimA
#define SHGetValue SHGetValueA
#define wnsprintf wnsprintfA
#define wvnsprintf wvnsprintfA
#endif
#define StrCmpI StrCmpIW
#define StrSpn StrSpnW
#define StrCSpn StrCSpnW
#define StrRetToBuf StrRetToBufW
#define UrlIsFileUrlW(u) UrlIsW((u), URLIS_FILEURL)
#define UrlIsFileUrl UrlIsFileUrlW
#define StrPBrk StrPBrkW
#define StrRChr StrRChrW
#define StrChrI StrChrIW
#define StrCmp StrCmpW
#define StrCmpLogical StrCmpLogicalW
#define PathCreateFromUrl PathCreateFromUrlW
#define UrlCreateFromPath UrlCreateFromPathW
#define PathIsDirectoryEmpty PathIsDirectoryEmptyW
#define PathStripToRoot PathStripToRootW
#define PathFindNextComponent PathFindNextComponentW
#define PathCommonPrefix PathCommonPrefixW
#define PathIsPrefix PathIsPrefixW
#define PathIsSameRoot PathIsSameRootW
#define PathBuildRoot PathBuildRootW
#define PathGetDriveNumber PathGetDriveNumberW
#define PathIsNetworkPath PathIsNetworkPathW
#define PathRemoveBlanks PathRemoveBlanksW
#define PathFindOnPath PathFindOnPathW
#define StrCpy StrCpyW
#define StrCpyN StrCpyNW
#define StrCat StrCatW
#define StrCatBuff StrCatBuffW
#define StrFormatByteSize StrFormatByteSizeW
#define StrFormatKBSize StrFormatKBSizeW
#define PathAddExtension PathAddExtensionW
#define PathQuoteSpaces PathQuoteSpacesW
#define PathUnquoteSpaces PathUnquoteSpacesW
#define PathGetArgs PathGetArgsW
#define PathRemoveArgs PathRemoveArgsW
#define PathSkipRoot PathSkipRootW
#define PathIsUNC PathIsUNCW
#define PathIsURL PathIsURLW
#define PathCompactPathEx PathCompactPathExW
#define PathRelativePathTo PathRelativePathToW
#define AssocQueryString AssocQueryStringW
#define UrlEscape UrlEscapeW
#define UrlUnescape UrlUnescapeW
#define SHSetValue SHSetValueW
#define SHDeleteKey SHDeleteKeyW
#define SHDeleteValue SHDeleteValueW

/* ParseURL: a URL's scheme and the rest, pointers into the string */
typedef enum {
    URL_SCHEME_INVALID = -1, URL_SCHEME_UNKNOWN = 0, URL_SCHEME_FTP, URL_SCHEME_HTTP, URL_SCHEME_GOPHER,
    URL_SCHEME_MAILTO, URL_SCHEME_NEWS, URL_SCHEME_NNTP, URL_SCHEME_TELNET, URL_SCHEME_WAIS, URL_SCHEME_FILE,
    URL_SCHEME_MK, URL_SCHEME_HTTPS, URL_SCHEME_SHELL, URL_SCHEME_SNEWS, URL_SCHEME_LOCAL,
    URL_SCHEME_JAVASCRIPT, URL_SCHEME_VBSCRIPT, URL_SCHEME_ABOUT, URL_SCHEME_RES, URL_SCHEME_MSSHELLROOTED,
    URL_SCHEME_MSSHELLIDLIST, URL_SCHEME_MSHELP, URL_SCHEME_MSSHELLDEVICE, URL_SCHEME_WILDCARD,
    URL_SCHEME_SEARCH_MS, URL_SCHEME_SEARCH, URL_SCHEME_KNOWNFOLDER, URL_SCHEME_MAXVALUE
} URL_SCHEME;
typedef struct tagPARSEDURLW {
    DWORD cbSize;
    LPCWSTR pszProtocol;
    UINT cchProtocol;
    LPCWSTR pszSuffix;
    UINT cchSuffix;
    UINT nScheme;
} PARSEDURLW, *PPARSEDURLW;
typedef struct tagPARSEDURLA {
    DWORD cbSize;
    LPCSTR pszProtocol;
    UINT cchProtocol;
    LPCSTR pszSuffix;
    UINT cchSuffix;
    UINT nScheme;
} PARSEDURLA, *PPARSEDURLA;
HRESULT WINAPI ParseURLW(LPCWSTR, PARSEDURLW *);
HRESULT WINAPI ParseURLA(LPCSTR, PARSEDURLA *);
#ifdef UNICODE
#define ParseURL ParseURLW
#define PARSEDURL PARSEDURLW
#define PPARSEDURL PPARSEDURLW
#else
#define ParseURL ParseURLA
#define PARSEDURL PARSEDURLA
#define PPARSEDURL PPARSEDURLA
#endif

#ifdef __cplusplus
}
#endif
