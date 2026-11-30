/* <winver.h>: files' version information (VERSION.ZDL): a ZDOS file's
   is its header's version and its name */
#pragma once
#pragma GCC system_header
#include "windows.h"
#ifdef __cplusplus
extern "C" {
#endif
typedef struct tagVS_FIXEDFILEINFO {
    DWORD dwSignature, dwStrucVersion, dwFileVersionMS, dwFileVersionLS, dwProductVersionMS, dwProductVersionLS;
    DWORD dwFileFlagsMask, dwFileFlags, dwFileOS, dwFileType, dwFileSubtype, dwFileDateMS, dwFileDateLS;
} VS_FIXEDFILEINFO;
#define VS_FFI_SIGNATURE 0xFEEF04BDL
#define VS_FFI_STRUCVERSION 0x00010000L
#define VS_FFI_FILEFLAGSMASK 0x0000003FL
#define VS_FF_DEBUG 0x00000001L
#define VS_FF_PRERELEASE 0x00000002L
#define VOS_NT_WINDOWS32 0x00040004L
#define VFT_UNKNOWN 0x00000000L
#define VFT_APP 0x00000001L
#define VFT_DLL 0x00000002L
#define VFT_DRV 0x00000003L
#define VFT_FONT 0x00000004L
#define VFT_VXD 0x00000005L
#define VFT_STATIC_LIB 0x00000007L
#define VFT2_UNKNOWN 0x00000000L
#define VS_FF_PATCHED 0x00000004L
#define VS_FF_PRIVATEBUILD 0x00000008L
#define VS_FF_INFOINFERRED 0x00000010L
#define VS_FF_SPECIALBUILD 0x00000020L
#define VOS_UNKNOWN 0x00000000L
#define VOS_NT 0x00040000L
#define VOS__WINDOWS32 0x00000004L
#define VOS_WINDOWS32 0x00000004L
#define VS_VERSION_INFO 1
#define VS_USER_DEFINED 100
#ifndef RC_INVOKED
DWORD WINAPI GetFileVersionInfoSizeW(LPCWSTR, LPDWORD);
DWORD WINAPI GetFileVersionInfoSizeA(LPCSTR, LPDWORD);
BOOL WINAPI GetFileVersionInfoW(LPCWSTR, DWORD, DWORD, LPVOID);
BOOL WINAPI GetFileVersionInfoA(LPCSTR, DWORD, DWORD, LPVOID);
DWORD WINAPI GetFileVersionInfoSizeExW(DWORD, LPCWSTR, LPDWORD);
BOOL WINAPI GetFileVersionInfoExW(DWORD, LPCWSTR, DWORD, DWORD, LPVOID);
BOOL WINAPI VerQueryValueW(LPCVOID, LPCWSTR, LPVOID *, PUINT);
BOOL WINAPI VerQueryValueA(LPCVOID, LPCSTR, LPVOID *, PUINT);
#endif
#define FILE_VER_GET_LOCALISED 0x01
#define FILE_VER_GET_NEUTRAL 0x02
#ifdef UNICODE
#define GetFileVersionInfoSize GetFileVersionInfoSizeW
#define GetFileVersionInfo GetFileVersionInfoW
#define GetFileVersionInfoSizeEx GetFileVersionInfoSizeExW
#define GetFileVersionInfoEx GetFileVersionInfoExW
#define VerQueryValue VerQueryValueW
#else
#define GetFileVersionInfoSize GetFileVersionInfoSizeA
#define GetFileVersionInfo GetFileVersionInfoA
#define VerQueryValue VerQueryValueA
#endif
#ifdef __cplusplus
}
#endif
