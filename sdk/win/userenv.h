/* <userenv.h>: profiles and environment blocks (USERENV, in
   ADVAPI.ZDL) for the program's own user: the profile is
   USERPROFILE (HOME); a block is the program's variables with
   Windows' standard ones it lacks, sorted. */
#pragma once
#pragma GCC system_header
#include "windows.h"
#ifdef __cplusplus
extern "C" {
#endif
BOOL WINAPI CreateEnvironmentBlock(LPVOID *, HANDLE, BOOL);
BOOL WINAPI DestroyEnvironmentBlock(LPVOID);
BOOL WINAPI ExpandEnvironmentStringsForUserW(HANDLE, LPCWSTR, LPWSTR, DWORD);
BOOL WINAPI ExpandEnvironmentStringsForUserA(HANDLE, LPCSTR, LPSTR, DWORD);
BOOL WINAPI GetUserProfileDirectoryW(HANDLE, LPWSTR, LPDWORD);
BOOL WINAPI GetUserProfileDirectoryA(HANDLE, LPSTR, LPDWORD);
BOOL WINAPI GetProfilesDirectoryW(LPWSTR, LPDWORD);
BOOL WINAPI GetProfilesDirectoryA(LPSTR, LPDWORD);
BOOL WINAPI GetAllUsersProfileDirectoryW(LPWSTR, LPDWORD);
BOOL WINAPI GetAllUsersProfileDirectoryA(LPSTR, LPDWORD);
#ifdef UNICODE
#define ExpandEnvironmentStringsForUser ExpandEnvironmentStringsForUserW
#define GetUserProfileDirectory GetUserProfileDirectoryW
#define GetProfilesDirectory GetProfilesDirectoryW
#define GetAllUsersProfileDirectory GetAllUsersProfileDirectoryW
#else
#define ExpandEnvironmentStringsForUser ExpandEnvironmentStringsForUserA
#define GetUserProfileDirectory GetUserProfileDirectoryA
#define GetProfilesDirectory GetProfilesDirectoryA
#define GetAllUsersProfileDirectory GetAllUsersProfileDirectoryA
#endif
#ifdef __cplusplus
}
#endif
