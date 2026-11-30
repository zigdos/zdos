/* <winstring.h>: Windows Runtime strings (OLE.ZDL, as combase's):
 * counted, immutable, shared; null is the empty one */
#pragma once
#pragma GCC system_header
#include <windows.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct HSTRING__ *HSTRING;
typedef struct HSTRING_HEADER { union { PVOID Reserved1; char Reserved2[sizeof(void *) == 8 ? 24 : 20]; } Reserved; } HSTRING_HEADER;
typedef struct HSTRING_BUFFER__ *HSTRING_BUFFER;
#define E_BOUNDS ((HRESULT)0x8000000BL)
#define E_STRING_NOT_NULL_TERMINATED ((HRESULT)0x80000017L)

HRESULT WINAPI WindowsCreateString(PCWSTR, UINT32, HSTRING *);
HRESULT WINAPI WindowsCreateStringReference(PCWSTR, UINT32, HSTRING_HEADER *, HSTRING *);
HRESULT WINAPI WindowsDeleteString(HSTRING);
HRESULT WINAPI WindowsDuplicateString(HSTRING, HSTRING *);
UINT32 WINAPI WindowsGetStringLen(HSTRING);
PCWSTR WINAPI WindowsGetStringRawBuffer(HSTRING, UINT32 *);
BOOL WINAPI WindowsIsStringEmpty(HSTRING);
HRESULT WINAPI WindowsStringHasEmbeddedNull(HSTRING, BOOL *);
HRESULT WINAPI WindowsCompareStringOrdinal(HSTRING, HSTRING, INT32 *);
HRESULT WINAPI WindowsConcatString(HSTRING, HSTRING, HSTRING *);
HRESULT WINAPI WindowsSubstring(HSTRING, UINT32, HSTRING *);
HRESULT WINAPI WindowsSubstringWithSpecifiedLength(HSTRING, UINT32, UINT32, HSTRING *);
HRESULT WINAPI WindowsTrimStringStart(HSTRING, HSTRING, HSTRING *);
HRESULT WINAPI WindowsTrimStringEnd(HSTRING, HSTRING, HSTRING *);
HRESULT WINAPI WindowsReplaceString(HSTRING, HSTRING, HSTRING, HSTRING *);
HRESULT WINAPI WindowsPreallocateStringBuffer(UINT32, WCHAR **, HSTRING_BUFFER *);
HRESULT WINAPI WindowsPromoteStringBuffer(HSTRING_BUFFER, HSTRING *);
HRESULT WINAPI WindowsDeleteStringBuffer(HSTRING_BUFFER);

#ifdef __cplusplus
}
#endif
