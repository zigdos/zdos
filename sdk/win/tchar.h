/* <tchar.h>: TCHAR's text and functions, wide under UNICODE (16-bit
   wchar_t: -fshort-wchar), else narrow */
#pragma once
#pragma GCC system_header
#ifndef RC_INVOKED
#include <string.h>
#include <stdio.h>
#include <wchar.h>
#include <stdlib.h>
#include <ctype.h>
#include <wctype.h>
#endif
#ifdef UNICODE
#ifndef _UNICODE
#define _UNICODE
#endif
#endif
#ifdef _UNICODE
typedef wchar_t _TCHAR;
#define _T(x) L##x
#define _tcslen wcslen
#define _tcscpy wcscpy
#define _tcsncpy wcsncpy
#define _tcscat wcscat
#define _tcscmp wcscmp
#define _tcsicmp _wcsicmp
#define _tcsnicmp _wcsnicmp
#define _tcschr wcschr
#define _tcsrchr wcsrchr
#define _tcsstr wcsstr
#define _tcstol wcstol
#define _tcstoul wcstoul
#define _tmain wmain
#define _ttoi _wtoi
#define _tstoi _wtoi
#define _ttol _wtol
#define _tstol _wtol
#define _ttoi64 _wtoi64
#define _ttof _wtof
#define _tcstoi64 _wcstoi64
#define _tcstoui64 _wcstoui64
#define _tcstod wcstod
#define _tcsncmp wcsncmp
#define _tcsncat wcsncat
#define _tcsdup _wcsdup
#define _tcslwr _wcslwr
#define _tcsupr _wcsupr
#define _tcstok wcstok
#define _tcsspn wcsspn
#define _tcscspn wcscspn
#define _tcspbrk wcspbrk
#define _tcsnlen wcsnlen
#define _tcsinc _wcsinc
#define _tcsdec _wcsdec
#define _tcsncpy_s wcsncpy_s
#define _tcscpy_s wcscpy_s
#define _tcscat_s wcscat_s
#define _stprintf swprintf
#define _sntprintf _snwprintf
#define _vsntprintf _vsnwprintf
#define _itot _itow
#define _ltot _ltow
#define _ultot _ultow
#define _istspace iswspace
#define _istdigit iswdigit
#define _istalpha iswalpha
#define _istalnum iswalnum
#define _istxdigit iswxdigit
#define _istupper iswupper
#define _istlower iswlower
#define _totlower towlower
#define _totupper towupper
#define _TEOF WEOF
#else
typedef char _TCHAR;
#define _T(x) x
#define _tcslen strlen
#define _tcscpy strcpy
#define _tcsncpy strncpy
#define _tcscat strcat
#define _tcscmp strcmp
#define _tcsicmp strcasecmp
#define _tcsnicmp strncasecmp
#define _tcschr strchr
#define _tcsrchr strrchr
#define _tcsstr strstr
#define _tcstol strtol
#define _tcstoul strtoul
#define _tmain main
#define _ttoi atoi
#define _tstoi atoi
#define _ttol atol
#define _tstol atol
#define _ttoi64 _atoi64
#define _ttof atof
#define _tcstoi64 _strtoi64
#define _tcstoui64 _strtoui64
#define _tcstod strtod
#define _tcsncmp strncmp
#define _tcsncat strncat
#define _tcsdup _strdup
#define _tcslwr _strlwr
#define _tcsupr _strupr
#define _tcstok strtok
#define _tcsspn strspn
#define _tcscspn strcspn
#define _tcspbrk strpbrk
#define _tcsnlen strnlen
#define _tcsncpy_s strncpy_s
#define _tcscpy_s strcpy_s
#define _tcscat_s strcat_s
#define _stprintf sprintf
#define _sntprintf _snprintf
#define _vsntprintf _vsnprintf
#define _itot _itoa
#define _ltot _ltoa
#define _ultot _ultoa
#define _istspace isspace
#define _istdigit isdigit
#define _istalpha isalpha
#define _istalnum isalnum
#define _istxdigit isxdigit
#define _istupper isupper
#define _istlower islower
#define _totlower tolower
#define _totupper toupper
#define _TEOF EOF
#endif
#define _TEXT _T
typedef _TCHAR _TSCHAR, _TUCHAR, _TXCHAR;
