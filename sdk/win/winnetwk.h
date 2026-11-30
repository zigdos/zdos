/* <winnetwk.h>: network resources (MPR). There's no network
   neighbourhood here: enumerations end at once (ERROR_NO_NETWORK);
   every drive is local (its connection: ERROR_NOT_CONNECTED). */
#pragma once
#pragma GCC system_header
#include "windows.h"
#ifdef __cplusplus
extern "C" {
#endif
typedef struct _NETRESOURCEW { DWORD dwScope, dwType, dwDisplayType, dwUsage; LPWSTR lpLocalName, lpRemoteName, lpComment, lpProvider; } NETRESOURCEW, *LPNETRESOURCEW;
typedef struct _NETRESOURCEA { DWORD dwScope, dwType, dwDisplayType, dwUsage; LPSTR lpLocalName, lpRemoteName, lpComment, lpProvider; } NETRESOURCEA, *LPNETRESOURCEA;
DWORD WINAPI WNetOpenEnumW(DWORD, DWORD, DWORD, LPNETRESOURCEW, LPHANDLE);
DWORD WINAPI WNetOpenEnumA(DWORD, DWORD, DWORD, LPNETRESOURCEA, LPHANDLE);
DWORD WINAPI WNetEnumResourceW(HANDLE, LPDWORD, LPVOID, LPDWORD);
DWORD WINAPI WNetEnumResourceA(HANDLE, LPDWORD, LPVOID, LPDWORD);
DWORD WINAPI WNetCloseEnum(HANDLE);
DWORD WINAPI WNetAddConnection2W(LPNETRESOURCEW, LPCWSTR, LPCWSTR, DWORD);
DWORD WINAPI WNetAddConnection2A(LPNETRESOURCEA, LPCSTR, LPCSTR, DWORD);
DWORD WINAPI WNetCancelConnection2W(LPCWSTR, DWORD, BOOL);
DWORD WINAPI WNetGetResourceInformationW(LPNETRESOURCEW, LPVOID, LPDWORD, LPWSTR *);
DWORD WINAPI WNetGetResourceInformationA(LPNETRESOURCEA, LPVOID, LPDWORD, LPSTR *);
DWORD WINAPI WNetGetResourceParentW(LPNETRESOURCEW, LPVOID, LPDWORD);
DWORD WINAPI WNetGetResourceParentA(LPNETRESOURCEA, LPVOID, LPDWORD);
DWORD WINAPI WNetAddConnection3W(HWND, LPNETRESOURCEW, LPCWSTR, LPCWSTR, DWORD);
DWORD WINAPI WNetCancelConnection2A(LPCSTR, DWORD, BOOL);
DWORD WINAPI WNetGetConnectionW(LPCWSTR, LPWSTR, LPDWORD);
DWORD WINAPI WNetGetConnectionA(LPCSTR, LPSTR, LPDWORD);
DWORD WINAPI WNetGetUniversalNameW(LPCWSTR, DWORD, LPVOID, LPDWORD);
DWORD WINAPI WNetGetUniversalNameA(LPCSTR, DWORD, LPVOID, LPDWORD);
DWORD WINAPI WNetGetUserW(LPCWSTR, LPWSTR, LPDWORD);
#define UNIVERSAL_NAME_INFO_LEVEL 0x00000001
#define REMOTE_NAME_INFO_LEVEL 0x00000002
typedef struct _UNIVERSAL_NAME_INFOW { LPWSTR lpUniversalName; } UNIVERSAL_NAME_INFOW, *LPUNIVERSAL_NAME_INFOW;
typedef struct _UNIVERSAL_NAME_INFOA { LPSTR lpUniversalName; } UNIVERSAL_NAME_INFOA, *LPUNIVERSAL_NAME_INFOA;
#define ERROR_BAD_DEVICE 1200
#define ERROR_NOT_CONNECTED 2250
#define RESOURCE_CONNECTED 0x00000001
#define RESOURCE_GLOBALNET 0x00000002
#define RESOURCE_REMEMBERED 0x00000003
#define RESOURCE_CONTEXT 0x00000005
#define RESOURCETYPE_ANY 0x00000000
#define RESOURCETYPE_DISK 0x00000001
#define RESOURCETYPE_PRINT 0x00000002
#define RESOURCEUSAGE_CONNECTABLE 0x00000001
#define RESOURCEUSAGE_CONTAINER 0x00000002
#define RESOURCEUSAGE_ALL 0x00000013
#define RESOURCEDISPLAYTYPE_GENERIC 0x00000000
#define RESOURCEDISPLAYTYPE_DOMAIN 0x00000001
#define RESOURCEDISPLAYTYPE_SERVER 0x00000002
#define RESOURCEDISPLAYTYPE_SHARE 0x00000003
#define RESOURCEDISPLAYTYPE_NETWORK 0x00000006
#define CONNECT_UPDATE_PROFILE 0x00000001
#define CONNECT_INTERACTIVE 0x00000008
#define ERROR_NO_NETWORK 1222
#define ERROR_EXTENDED_ERROR 1208
#ifdef UNICODE
#define NETRESOURCE NETRESOURCEW
#define LPNETRESOURCE LPNETRESOURCEW
#define WNetOpenEnum WNetOpenEnumW
#define WNetAddConnection2 WNetAddConnection2W
#define WNetCancelConnection2 WNetCancelConnection2W
#define WNetEnumResource WNetEnumResourceW
#define WNetGetResourceInformation WNetGetResourceInformationW
#define WNetGetResourceParent WNetGetResourceParentW
#define WNetAddConnection3 WNetAddConnection3W
#define WNetGetConnection WNetGetConnectionW
#define WNetGetUniversalName WNetGetUniversalNameW
#define WNetGetUser WNetGetUserW
#define UNIVERSAL_NAME_INFO UNIVERSAL_NAME_INFOW
#else
#define NETRESOURCE NETRESOURCEA
#define LPNETRESOURCE LPNETRESOURCEA
#define WNetOpenEnum WNetOpenEnumA
#define WNetAddConnection2 WNetAddConnection2A
#define WNetEnumResource WNetEnumResourceA
#define WNetGetResourceInformation WNetGetResourceInformationA
#define WNetGetResourceParent WNetGetResourceParentA
#define WNetCancelConnection2 WNetCancelConnection2A
#define WNetGetConnection WNetGetConnectionA
#define WNetGetUniversalName WNetGetUniversalNameA
#define UNIVERSAL_NAME_INFO UNIVERSAL_NAME_INFOA
#endif
#ifdef __cplusplus
}
#endif
