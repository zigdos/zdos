/* <wincrypt.h>: CryptoAPI (ADVAPI.ZDL): a provider (any: the same
   one), hashes MD5, SHA-1, SHA-256, SHA-384, SHA-512 and HMACs of
   them; AES-128 and -256 (CBC, ECB; PKCS #5 padding) and RC4 keys,
   made, derived from a hash, imported and exported as
   PLAINTEXTKEYBLOBs. No RSA (no key pairs or signatures), no
   certificates. CRYPT32's (in ADVAPI.ZDL): Base64 (PEM headers too)
   and hex text, CryptMem*, DPAPI (dpapi.h). */
#pragma once
#pragma GCC system_header
#include "windows.h"
#include "dpapi.h"
#ifdef __cplusplus
extern "C" {
#endif
typedef ULONG_PTR HCRYPTPROV, HCRYPTKEY, HCRYPTHASH;
typedef unsigned int ALG_ID;
#define PROV_RSA_FULL 1
#define PROV_RSA_AES 24
#define CRYPT_VERIFYCONTEXT 0xF0000000
#define CRYPT_NEWKEYSET 0x00000008
#define CRYPT_SILENT 0x00000040
#define CALG_MD5 0x00008003
#define CALG_SHA1 0x00008004
#define CALG_SHA 0x00008004
#define CALG_SHA_256 0x0000800c
#define CALG_SHA_384 0x0000800d
#define CALG_SHA_512 0x0000800e
#define HP_ALGID 0x0001
#define HP_HASHVAL 0x0002
#define HP_HASHSIZE 0x0004
#define MS_ENH_RSA_AES_PROV_W L"Microsoft Enhanced RSA and AES Cryptographic Provider"
#define CALG_HMAC 0x00008009
#define CALG_RC2 0x00006602
#define CALG_RC4 0x00006801
#define CALG_AES_128 0x0000660e
#define CALG_AES_192 0x0000660f
#define CALG_AES_256 0x00006610
#define CALG_AES 0x00006611
#define HP_HMAC_INFO 0x0005
#define KP_IV 1
#define KP_SALT 2
#define KP_PADDING 3
#define KP_MODE 4
#define KP_PERMISSIONS 6
#define KP_ALGID 7
#define KP_BLOCKLEN 8
#define KP_KEYLEN 9
#define KP_EFFECTIVE_KEYLEN 19
#define PKCS5_PADDING 1
#define CRYPT_MODE_CBC 1
#define CRYPT_MODE_ECB 2
#define CRYPT_EXPORTABLE 0x00000001
#define CRYPT_NO_SALT 0x00000010
#define CRYPT_IPSEC_HMAC_KEY 0x00000100
#define AT_KEYEXCHANGE 1
#define AT_SIGNATURE 2
#define SIMPLEBLOB 0x1
#define PUBLICKEYBLOB 0x6
#define PRIVATEKEYBLOB 0x7
#define PLAINTEXTKEYBLOB 0x8
#define CUR_BLOB_VERSION 2
#define PP_ENUMALGS 1
#define PP_ENUMCONTAINERS 2
#define PP_IMPTYPE 3
#define PP_NAME 4
#define PP_VERSION 5
#define PP_CONTAINER 6
#define PP_PROVTYPE 16
#define PP_ENUMALGS_EX 22
#define PP_UNIQUE_CONTAINER 36
#define CRYPT_FIRST 1
#define CRYPT_NEXT 2
#define CRYPT_IMPL_SOFTWARE 2
#define NTE_BAD_KEY ((HRESULT)0x80090003L)
#define NTE_BAD_DATA ((HRESULT)0x80090005L)
#define NTE_BAD_ALGID ((HRESULT)0x80090008L)
#define NTE_BAD_TYPE ((HRESULT)0x8009000AL)
#define NTE_NO_KEY ((HRESULT)0x8009000DL)
#define MS_ENHANCED_PROV_W L"Microsoft Enhanced Cryptographic Provider v1.0"
#define MS_STRONG_PROV_W L"Microsoft Strong Cryptographic Provider"
#define MS_ENH_RSA_AES_PROV_A "Microsoft Enhanced RSA and AES Cryptographic Provider"
typedef struct _PUBLICKEYSTRUC { BYTE bType; BYTE bVersion; WORD reserved; ALG_ID aiKeyAlg; } BLOBHEADER, PUBLICKEYSTRUC;
typedef struct _HMAC_Info { ALG_ID HashAlgid; BYTE *pbInnerString; DWORD cbInnerString; BYTE *pbOuterString; DWORD cbOuterString; } HMAC_INFO, *PHMAC_INFO;
typedef struct _PROV_ENUMALGS { ALG_ID aiAlgid; DWORD dwBitLen; DWORD dwNameLen; CHAR szName[20]; } PROV_ENUMALGS;
typedef struct _PROV_ENUMALGS_EX {
    ALG_ID aiAlgid;
    DWORD dwDefaultLen, dwMinLen, dwMaxLen, dwProtocols, dwNameLen;
    CHAR szName[20];
    DWORD dwLongNameLen;
    CHAR szLongName[40];
} PROV_ENUMALGS_EX;
BOOL WINAPI CryptGenKey(HCRYPTPROV, ALG_ID, DWORD, HCRYPTKEY *);
BOOL WINAPI CryptDeriveKey(HCRYPTPROV, ALG_ID, HCRYPTHASH, DWORD, HCRYPTKEY *);
BOOL WINAPI CryptDestroyKey(HCRYPTKEY);
BOOL WINAPI CryptDuplicateKey(HCRYPTKEY, DWORD *, DWORD, HCRYPTKEY *);
BOOL WINAPI CryptEncrypt(HCRYPTKEY, HCRYPTHASH, BOOL, DWORD, BYTE *, DWORD *, DWORD);
BOOL WINAPI CryptDecrypt(HCRYPTKEY, HCRYPTHASH, BOOL, DWORD, BYTE *, DWORD *);
BOOL WINAPI CryptImportKey(HCRYPTPROV, const BYTE *, DWORD, HCRYPTKEY, DWORD, HCRYPTKEY *);
BOOL WINAPI CryptExportKey(HCRYPTKEY, HCRYPTKEY, DWORD, DWORD, BYTE *, DWORD *);
BOOL WINAPI CryptSetKeyParam(HCRYPTKEY, DWORD, const BYTE *, DWORD);
BOOL WINAPI CryptGetKeyParam(HCRYPTKEY, DWORD, BYTE *, DWORD *, DWORD);
BOOL WINAPI CryptSetHashParam(HCRYPTHASH, DWORD, const BYTE *, DWORD);
BOOL WINAPI CryptGetUserKey(HCRYPTPROV, DWORD, HCRYPTKEY *);
BOOL WINAPI CryptSignHashW(HCRYPTHASH, DWORD, LPCWSTR, DWORD, BYTE *, DWORD *);
BOOL WINAPI CryptSignHashA(HCRYPTHASH, DWORD, LPCSTR, DWORD, BYTE *, DWORD *);
BOOL WINAPI CryptVerifySignatureW(HCRYPTHASH, const BYTE *, DWORD, HCRYPTKEY, LPCWSTR, DWORD);
BOOL WINAPI CryptVerifySignatureA(HCRYPTHASH, const BYTE *, DWORD, HCRYPTKEY, LPCSTR, DWORD);
BOOL WINAPI CryptGetProvParam(HCRYPTPROV, DWORD, BYTE *, DWORD *, DWORD);
BOOL WINAPI CryptSetProvParam(HCRYPTPROV, DWORD, const BYTE *, DWORD);
BOOL WINAPI CryptEnumProvidersW(DWORD, DWORD *, DWORD, DWORD *, LPWSTR, DWORD *);
BOOL WINAPI CryptEnumProvidersA(DWORD, DWORD *, DWORD, DWORD *, LPSTR, DWORD *);
BOOL WINAPI CryptGetDefaultProviderW(DWORD, DWORD *, DWORD, LPWSTR, DWORD *);
BOOL WINAPI CryptGetDefaultProviderA(DWORD, DWORD *, DWORD, LPSTR, DWORD *);
#define MS_DEF_PROV_W L"Microsoft Base Cryptographic Provider v1.0"
BOOL WINAPI CryptAcquireContextW(HCRYPTPROV *, LPCWSTR, LPCWSTR, DWORD, DWORD);
BOOL WINAPI CryptAcquireContextA(HCRYPTPROV *, LPCSTR, LPCSTR, DWORD, DWORD);
BOOL WINAPI CryptReleaseContext(HCRYPTPROV, DWORD);
BOOL WINAPI CryptGenRandom(HCRYPTPROV, DWORD, BYTE *);
BOOL WINAPI CryptCreateHash(HCRYPTPROV, ALG_ID, HCRYPTKEY, DWORD, HCRYPTHASH *);
BOOL WINAPI CryptHashData(HCRYPTHASH, const BYTE *, DWORD, DWORD);
BOOL WINAPI CryptGetHashParam(HCRYPTHASH, DWORD, BYTE *, DWORD *, DWORD);
BOOL WINAPI CryptDestroyHash(HCRYPTHASH);
BOOL WINAPI CryptDuplicateHash(HCRYPTHASH, DWORD *, DWORD, HCRYPTHASH *);
#define CryptAcquireContext CryptAcquireContextW
#define CRYPT_STRING_BASE64HEADER 0x00000000
#define CRYPT_STRING_BASE64 0x00000001
#define CRYPT_STRING_BINARY 0x00000002
#define CRYPT_STRING_BASE64REQUESTHEADER 0x00000003
#define CRYPT_STRING_HEX 0x00000004
#define CRYPT_STRING_HEXASCII 0x00000005
#define CRYPT_STRING_BASE64_ANY 0x00000006
#define CRYPT_STRING_ANY 0x00000007
#define CRYPT_STRING_HEX_ANY 0x00000008
#define CRYPT_STRING_BASE64X509CRLHEADER 0x00000009
#define CRYPT_STRING_HEXADDR 0x0000000a
#define CRYPT_STRING_HEXASCIIADDR 0x0000000b
#define CRYPT_STRING_HEXRAW 0x0000000c
#define CRYPT_STRING_STRICT 0x20000000
#define CRYPT_STRING_NOCRLF 0x40000000
#define CRYPT_STRING_NOCR 0x80000000
/* HEXASCII and the address forms: ERROR_INVALID_PARAMETER */
BOOL WINAPI CryptBinaryToStringA(const BYTE *, DWORD, DWORD, LPSTR, DWORD *);
BOOL WINAPI CryptBinaryToStringW(const BYTE *, DWORD, DWORD, LPWSTR, DWORD *);
BOOL WINAPI CryptStringToBinaryA(LPCSTR, DWORD, DWORD, BYTE *, DWORD *, DWORD *, DWORD *);
BOOL WINAPI CryptStringToBinaryW(LPCWSTR, DWORD, DWORD, BYTE *, DWORD *, DWORD *, DWORD *);
LPVOID WINAPI CryptMemAlloc(ULONG);
LPVOID WINAPI CryptMemRealloc(LPVOID, ULONG);
VOID WINAPI CryptMemFree(LPVOID);
#ifdef UNICODE
#define CryptBinaryToString CryptBinaryToStringW
#define CryptStringToBinary CryptStringToBinaryW
#define CryptSignHash CryptSignHashW
#define CryptVerifySignature CryptVerifySignatureW
#define CryptEnumProviders CryptEnumProvidersW
#define CryptGetDefaultProvider CryptGetDefaultProviderW
#else
#define CryptBinaryToString CryptBinaryToStringA
#define CryptStringToBinary CryptStringToBinaryA
#define CryptSignHash CryptSignHashA
#define CryptVerifySignature CryptVerifySignatureA
#define CryptEnumProviders CryptEnumProvidersA
#define CryptGetDefaultProvider CryptGetDefaultProviderA
#endif
#define MS_ENH_RSA_AES_PROV MS_ENH_RSA_AES_PROV_W
#define MS_DEF_PROV MS_DEF_PROV_W
#ifdef __cplusplus
}
#endif
