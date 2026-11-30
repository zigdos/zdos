/* <wincred.h>: the user's credentials (ADVAPI.ZDL), kept in the
   user's registry (HKCU\Software\ZDOS\Credentials, not encrypted:
   the hive is the user's file); attributes aren't kept. What
   CredRead and CredEnumerate give is one block for CredFree.
   Link -ladvapi. */
#pragma once
#pragma GCC system_header
#include "windows.h"
#ifdef __cplusplus
extern "C" {
#endif
#define CRED_TYPE_GENERIC 1
#define CRED_TYPE_DOMAIN_PASSWORD 2
#define CRED_TYPE_DOMAIN_CERTIFICATE 3
#define CRED_TYPE_DOMAIN_VISIBLE_PASSWORD 4
#define CRED_TYPE_GENERIC_CERTIFICATE 5
#define CRED_TYPE_DOMAIN_EXTENDED 6
#define CRED_PERSIST_NONE 0
#define CRED_PERSIST_SESSION 1
#define CRED_PERSIST_LOCAL_MACHINE 2
#define CRED_PERSIST_ENTERPRISE 3
#define CRED_PRESERVE_CREDENTIAL_BLOB 0x1
#define CRED_ENUMERATE_ALL_CREDENTIALS 0x1
#define CRED_MAX_CREDENTIAL_BLOB_SIZE (5 * 512)
#define CRED_MAX_STRING_LENGTH 256
#define CRED_MAX_GENERIC_TARGET_NAME_LENGTH 32767
#define CRED_MAX_USERNAME_LENGTH (256 + 1 + 256)
typedef struct _CREDENTIAL_ATTRIBUTEW { LPWSTR Keyword; DWORD Flags; DWORD ValueSize; LPBYTE Value; } CREDENTIAL_ATTRIBUTEW, *PCREDENTIAL_ATTRIBUTEW;
typedef struct _CREDENTIALW {
    DWORD Flags;
    DWORD Type;
    LPWSTR TargetName;
    LPWSTR Comment;
    FILETIME LastWritten;
    DWORD CredentialBlobSize;
    LPBYTE CredentialBlob;
    DWORD Persist;
    DWORD AttributeCount;
    PCREDENTIAL_ATTRIBUTEW Attributes;
    LPWSTR TargetAlias;
    LPWSTR UserName;
} CREDENTIALW, *PCREDENTIALW;
typedef const CREDENTIALW *PCCREDENTIALW;
BOOL WINAPI CredWriteW(PCREDENTIALW, DWORD);
BOOL WINAPI CredReadW(LPCWSTR, DWORD, DWORD, PCREDENTIALW *);
BOOL WINAPI CredDeleteW(LPCWSTR, DWORD, DWORD);
BOOL WINAPI CredEnumerateW(LPCWSTR, DWORD, DWORD *, PCREDENTIALW **);
VOID WINAPI CredFree(PVOID);
#ifdef UNICODE
#define CREDENTIAL CREDENTIALW
#define PCREDENTIAL PCREDENTIALW
#define CREDENTIAL_ATTRIBUTE CREDENTIAL_ATTRIBUTEW
#define CredWrite CredWriteW
#define CredRead CredReadW
#define CredDelete CredDeleteW
#define CredEnumerate CredEnumerateW
#endif
#ifdef __cplusplus
}
#endif
