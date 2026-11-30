/* <lm.h>: NETAPI32 (in ADVAPI.ZDL): buffers, the workstation (in
   the workgroup WORKGROUP), USERS.CFG's users (levels 0 and 1).
   ZDOS shares no folders and maps no network drives: NetShareEnum
   and NetUseEnum list nothing. lmcons.h ... lmerr.h are this. */
#pragma once
#pragma GCC system_header
#include "windows.h"
#ifdef __cplusplus
extern "C" {
#endif
typedef DWORD NET_API_STATUS;
typedef LPWSTR LMSTR;
typedef LPCWSTR LMCSTR;
#ifndef NET_API_FUNCTION
#define NET_API_FUNCTION WINAPI
#endif
#define CNLEN 15
#define LM20_CNLEN 15
#define DNLEN CNLEN
#define UNLEN 256
#define PWLEN 256
#define GNLEN UNLEN
#define NNLEN 80
#define MAX_PREFERRED_LENGTH ((DWORD)-1)
#define NERR_Success 0
#define NERR_BASE 2100
#define NERR_BufTooSmall (NERR_BASE + 23)
#define NERR_InvalidComputer (NERR_BASE + 251)
#define NERR_UserNotFound (NERR_BASE + 121)
#define NERR_GroupNotFound (NERR_BASE + 120)
#define NERR_NetNameNotFound (NERR_BASE + 210)
#define NERR_UseNotFound (NERR_BASE + 150)
#define PLATFORM_ID_DOS 300
#define PLATFORM_ID_OS2 400
#define PLATFORM_ID_NT 500
#define PLATFORM_ID_OSF 600
#define PLATFORM_ID_VMS 700
NET_API_STATUS NET_API_FUNCTION NetApiBufferAllocate(DWORD, LPVOID *);
NET_API_STATUS NET_API_FUNCTION NetApiBufferFree(LPVOID);
NET_API_STATUS NET_API_FUNCTION NetApiBufferSize(LPVOID, LPDWORD);
typedef struct _WKSTA_INFO_100 {
    DWORD wki100_platform_id;
    LMSTR wki100_computername;
    LMSTR wki100_langroup;
    DWORD wki100_ver_major;
    DWORD wki100_ver_minor;
} WKSTA_INFO_100, *PWKSTA_INFO_100, *LPWKSTA_INFO_100;
typedef struct _WKSTA_INFO_102 {
    DWORD wki102_platform_id;
    LMSTR wki102_computername;
    LMSTR wki102_langroup;
    DWORD wki102_ver_major;
    DWORD wki102_ver_minor;
    LMSTR wki102_lanroot;
    DWORD wki102_logged_on_users;
} WKSTA_INFO_102, *PWKSTA_INFO_102, *LPWKSTA_INFO_102;
NET_API_STATUS NET_API_FUNCTION NetWkstaGetInfo(LMSTR, DWORD, LPBYTE *);
typedef enum _NETSETUP_JOIN_STATUS {
    NetSetupUnknownStatus = 0,
    NetSetupUnjoined,
    NetSetupWorkgroupName,
    NetSetupDomainName
} NETSETUP_JOIN_STATUS, *PNETSETUP_JOIN_STATUS;
NET_API_STATUS NET_API_FUNCTION NetGetJoinInformation(LPCWSTR, LPWSTR *, PNETSETUP_JOIN_STATUS);
typedef struct _SHARE_INFO_0 { LMSTR shi0_netname; } SHARE_INFO_0, *PSHARE_INFO_0, *LPSHARE_INFO_0;
typedef struct _SHARE_INFO_1 { LMSTR shi1_netname; DWORD shi1_type; LMSTR shi1_remark; } SHARE_INFO_1, *PSHARE_INFO_1, *LPSHARE_INFO_1;
typedef struct _SHARE_INFO_2 {
    LMSTR shi2_netname;
    DWORD shi2_type;
    LMSTR shi2_remark;
    DWORD shi2_permissions;
    DWORD shi2_max_uses;
    DWORD shi2_current_uses;
    LMSTR shi2_path;
    LMSTR shi2_passwd;
} SHARE_INFO_2, *PSHARE_INFO_2, *LPSHARE_INFO_2;
#define STYPE_DISKTREE 0
#define STYPE_PRINTQ 1
#define STYPE_DEVICE 2
#define STYPE_IPC 3
#define STYPE_SPECIAL 0x80000000
NET_API_STATUS NET_API_FUNCTION NetShareEnum(LMSTR, DWORD, LPBYTE *, DWORD, LPDWORD, LPDWORD, LPDWORD);
typedef struct _USE_INFO_0 { LMSTR ui0_local; LMSTR ui0_remote; } USE_INFO_0, *PUSE_INFO_0, *LPUSE_INFO_0;
typedef struct _USE_INFO_1 {
    LMSTR ui1_local;
    LMSTR ui1_remote;
    LMSTR ui1_password;
    DWORD ui1_status;
    DWORD ui1_asg_type;
    DWORD ui1_refcount;
    DWORD ui1_usecount;
} USE_INFO_1, *PUSE_INFO_1, *LPUSE_INFO_1;
NET_API_STATUS NET_API_FUNCTION NetUseEnum(LMSTR, DWORD, LPBYTE *, DWORD, LPDWORD, LPDWORD, LPDWORD);
typedef struct _USER_INFO_0 { LPWSTR usri0_name; } USER_INFO_0, *PUSER_INFO_0, *LPUSER_INFO_0;
typedef struct _USER_INFO_1 {
    LPWSTR usri1_name;
    LPWSTR usri1_password;
    DWORD usri1_password_age;
    DWORD usri1_priv;
    LPWSTR usri1_home_dir;
    LPWSTR usri1_comment;
    DWORD usri1_flags;
    LPWSTR usri1_script_path;
} USER_INFO_1, *PUSER_INFO_1, *LPUSER_INFO_1;
#define USER_PRIV_GUEST 0
#define USER_PRIV_USER 1
#define USER_PRIV_ADMIN 2
#define UF_SCRIPT 0x0001
#define UF_ACCOUNTDISABLE 0x0002
#define UF_PASSWD_NOTREQD 0x0020
#define UF_NORMAL_ACCOUNT 0x0200
#define UF_DONT_EXPIRE_PASSWD 0x10000
NET_API_STATUS NET_API_FUNCTION NetUserGetInfo(LPCWSTR, LPCWSTR, DWORD, LPBYTE *);
#ifdef __cplusplus
}
#endif
