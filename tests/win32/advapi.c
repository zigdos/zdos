/* ADVAPI: ADVAPI.ZDL as programs use it. The registry as settings
   (typed values, listing, the machine's version keys), old calls, a
   key saved and loaded; SIDs, accounts, ACLs, SDDL; CNG and CryptoAPI
   against published vectors; services, credentials, the event log,
   tracing, tokens; USERENV, WTSAPI32 and NETAPI32's user, session
   and computer; CRYPT32's text forms and DPAPI */
#include <windows.h>
#include <sddl.h>
#include <aclapi.h>
#include <bcrypt.h>
#include <wincrypt.h>
#include <wincred.h>
#include <evntprov.h>
#include <userenv.h>
#include <wtsapi32.h>
#include <lm.h>
#include <wctype.h>
#include "wt.h"
#include "zdos.h"

ZDOS_PROGRAM_FLAGS(0); /* a text program */

#define KEY "Software\\ZDOSTEST"

/* bytes a are the hex text's */
static int same(const BYTE *a, const char *hex, DWORD n) {
    for (DWORD i = 0; i < n; i++) {
        unsigned v;
        if (sscanf(hex + 2 * i, "%2x", &v) != 1 || a[i] != v)
            return 0;
    }
    return 1;
}

/* SETTINGS: a program's key, its typed values back, listed, removed */
static const char *registry(void) {
    RegDeleteTreeA(HKEY_CURRENT_USER, KEY);
    HKEY k, sub;
    DWORD disp = 0;
    CHECK(RegCreateKeyExA(HKEY_CURRENT_USER, KEY, 0, NULL, 0, KEY_ALL_ACCESS, NULL, &k, &disp) == ERROR_SUCCESS &&
              disp == REG_CREATED_NEW_KEY,
          "RegCreateKeyExA");
    DWORD v = 1234;
    BYTE bin[3] = {1, 2, 3};
    CHECK(RegSetValueExA(k, "Count", 0, REG_DWORD, (BYTE *)&v, 4) == 0 &&
              RegSetValueExA(k, "Name", 0, REG_SZ, (const BYTE *)"Zig", 4) == 0 &&
              RegSetValueExA(k, "Dirs", 0, REG_MULTI_SZ, (const BYTE *)"a\0bc\0", 6) == 0 &&
              RegSetValueExA(k, "Path", 0, REG_EXPAND_SZ, (const BYTE *)"%TEMP%\\x", 9) == 0 &&
              RegSetValueExA(k, "Blob", 0, REG_BINARY, bin, 3) == 0,
          "RegSetValueExA");
    CHECK(RegCreateKeyExA(k, "Window", 0, NULL, 0, KEY_ALL_ACCESS, NULL, &sub, &disp) == 0, "a subkey");
    RegCloseKey(sub);
    DWORD type = 0, out = 0, size = 4;
    CHECK(RegQueryValueExA(k, "Count", NULL, &type, (BYTE *)&out, &size) == 0 && type == REG_DWORD && out == 1234,
          "RegQueryValueExA DWORD");
    char s[64];
    size = 2;
    CHECK(RegQueryValueExA(k, "Name", NULL, &type, (BYTE *)s, &size) == ERROR_MORE_DATA && size == 4, "the size needed");
    size = sizeof s;
    CHECK(RegQueryValueExA(k, "Name", NULL, &type, (BYTE *)s, &size) == 0 && strcmp(s, "Zig") == 0 && type == REG_SZ,
          "RegQueryValueExA text");
    WCHAR ws[16];
    size = sizeof ws;
    CHECK(RegQueryValueExW(k, L"Name", NULL, &type, (BYTE *)ws, &size) == 0 && wcscmp(ws, L"Zig") == 0 && size == 8,
          "an A value read as W");
    size = sizeof s;
    CHECK(RegGetValueA(k, NULL, "Path", RRF_RT_REG_SZ, &type, s, &size) == 0 && !strchr(s, '%'), "RegGetValueA expanded: %s", s);
    size = sizeof s;
    CHECK(RegQueryValueExA(k, "Dirs", NULL, &type, (BYTE *)s, &size) == 0 && type == REG_MULTI_SZ && strcmp(s + 2, "bc") == 0,
          "REG_MULTI_SZ");
    CHECK(RegQueryValueExA(k, "None", NULL, NULL, NULL, NULL) == ERROR_FILE_NOT_FOUND, "a missing value");
    DWORD subkeys = 0, values = 0, longest = 0;
    CHECK(RegQueryInfoKeyA(k, NULL, NULL, NULL, &subkeys, NULL, NULL, &values, &longest, NULL, NULL, NULL) == 0 && subkeys == 1 &&
              values == 5 && longest == 5,
          "RegQueryInfoKeyA %lu %lu %lu", (unsigned long)subkeys, (unsigned long)values, (unsigned long)longest);
    int seen = 0;
    for (DWORD i = 0;; i++) {
        char name[32];
        DWORD n = sizeof name;
        LONG r = RegEnumValueA(k, i, name, &n, NULL, NULL, NULL, NULL);
        if (r == ERROR_NO_MORE_ITEMS)
            break;
        CHECK(r == 0 && n == strlen(name), "RegEnumValueA");
        seen++;
    }
    CHECK(seen == 5, "values listed: %d", seen);
    char name[32];
    DWORD n = sizeof name;
    CHECK(RegEnumKeyExA(k, 0, name, &n, NULL, NULL, NULL, NULL) == 0 && strcmp(name, "Window") == 0, "RegEnumKeyExA");
    n = sizeof name;
    CHECK(RegEnumKeyExA(k, 1, name, &n, NULL, NULL, NULL, NULL) == ERROR_NO_MORE_ITEMS, "a listing's end");
    CHECK(RegDeleteValueA(k, "Blob") == 0 && RegQueryValueExA(k, "Blob", NULL, NULL, NULL, NULL) == ERROR_FILE_NOT_FOUND,
          "RegDeleteValueA");
    CHECK(RegDeleteKeyA(HKEY_CURRENT_USER, KEY) != 0, "a key with a subkey deleted");
    RegCloseKey(k);
    CHECK(RegDeleteTreeA(HKEY_CURRENT_USER, KEY) == 0, "RegDeleteTreeA");
    CHECK(RegOpenKeyExA(HKEY_CURRENT_USER, KEY, 0, KEY_READ, &k) == ERROR_FILE_NOT_FOUND, "the key gone");
    /* what programs read of the machine: Windows' version */
    size = sizeof s;
    CHECK(RegGetValueA(HKEY_LOCAL_MACHINE, "SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion", "ProductName", RRF_RT_REG_SZ,
                       NULL, s, &size) == 0 &&
              s[0],
          "ProductName");
    DWORD major = 0;
    size = 4;
    CHECK(RegGetValueA(HKEY_LOCAL_MACHINE, "SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion", "CurrentMajorVersionNumber",
                       RRF_RT_REG_DWORD, NULL, &major, &size) == 0 &&
              major == 10,
          "CurrentMajorVersionNumber");
    return NULL;
}

/* OLDER CALLS: a key's default value; values by subkey, typed */
static const char *registry_older(void) {
    HKEY k;
    char s[64];
    CHECK(RegCreateKeyA(HKEY_CURRENT_USER, KEY, &k) == 0, "RegCreateKeyA");
    CHECK(RegSetValueA(k, "Sub", REG_SZ, "hello", 5) == 0, "RegSetValueA");
    LONG len = sizeof s;
    CHECK(RegQueryValueA(k, "Sub", s, &len) == 0 && strcmp(s, "hello") == 0 && len == 6, "RegQueryValueA: %s", s);
    RegCloseKey(k);
    DWORD v = 1234, out = 0, size = sizeof out;
    CHECK(RegSetKeyValueA(HKEY_CURRENT_USER, KEY, "Count", REG_DWORD, &v, sizeof v) == 0 &&
              RegGetValueA(HKEY_CURRENT_USER, KEY, "Count", RRF_RT_REG_DWORD, NULL, &out, &size) == 0 && out == 1234,
          "RegSetKeyValueA, RegGetValueA");
    size = sizeof out;
    CHECK(RegGetValueA(HKEY_CURRENT_USER, KEY, "Count", RRF_RT_REG_SZ, NULL, &out, &size) == ERROR_UNSUPPORTED_TYPE,
          "RegGetValueA's type check");
    CHECK(RegDeleteKeyValueW(HKEY_CURRENT_USER, L"Software\\NOSUCHKEY", L"x") == ERROR_FILE_NOT_FOUND, "RegDeleteKeyValueW");
    RegDeleteTreeA(HKEY_CURRENT_USER, KEY);
    return NULL;
}

/* A KEY SAVED to a file, loaded under another name, unloaded */
static const char *registry_files(void) {
    WCHAR file[MAX_PATH];
    GetTempPathW(MAX_PATH, file);
    wcscat(file, L"ZDOSTEST.REG");
    DeleteFileW(file);
    HKEY k, sub;
    CHECK(RegCreateKeyExW(HKEY_CURRENT_USER, L"Software\\ZDOSTEST", 0, NULL, 0, KEY_ALL_ACCESS, NULL, &k, NULL) == 0 &&
              RegCreateKeyExW(k, L"sub", 0, NULL, 0, KEY_ALL_ACCESS, NULL, &sub, NULL) == 0,
          "RegCreateKeyExW");
    DWORD v = 42;
    CHECK(RegSetValueExW(k, L"v", 0, REG_DWORD, (BYTE *)&v, 4) == 0 &&
              RegSetValueExW(sub, L"s", 0, REG_SZ, (const BYTE *)L"text", 10) == 0,
          "RegSetValueExW");
    RegCloseKey(sub);
    CHECK(RegSaveKeyW(k, file, NULL) == 0, "RegSaveKeyW");
    CHECK(RegSaveKeyW(k, file, NULL) == ERROR_ALREADY_EXISTS, "RegSaveKeyW again");
    RegCloseKey(k);
    RegDeleteTreeW(HKEY_CURRENT_USER, L"Software\\ZDOSTEST");
    RegDeleteKeyW(HKEY_CURRENT_USER, L"Software\\ZDOSTEST");
    CHECK(RegLoadKeyW(HKEY_CURRENT_USER, L"Software\\ZDOSTEST2", file) == 0, "RegLoadKeyW");
    WCHAR s[16];
    DWORD size = sizeof s, vs = 4;
    v = 0;
    CHECK(RegGetValueW(HKEY_CURRENT_USER, L"Software\\ZDOSTEST2\\sub", L"s", RRF_RT_REG_SZ, NULL, s, &size) == 0 &&
              wcscmp(s, L"text") == 0 &&
              RegGetValueW(HKEY_CURRENT_USER, L"Software\\ZDOSTEST2", L"v", RRF_RT_REG_DWORD, NULL, &v, &vs) == 0 && v == 42,
          "the loaded key's values");
    CHECK(RegUnLoadKeyW(HKEY_CURRENT_USER, L"Software\\ZDOSTEST2") == 0 &&
              RegOpenKeyExW(HKEY_CURRENT_USER, L"Software\\ZDOSTEST2", 0, KEY_READ, &k) == ERROR_FILE_NOT_FOUND,
          "RegUnLoadKeyW");
    DeleteFileW(file);
    return NULL;
}

/* SIDS AND ACCOUNTS: text both ways, the user by name and back */
static const char *sids_accounts(void) {
    PSID sid = NULL;
    LPSTR text = NULL;
    CHECK(ConvertStringSidToSidA("S-1-1-0", &sid) && ConvertSidToStringSidA(sid, &text) && strcmp(text, "S-1-1-0") == 0,
          "S-1-1-0");
    LocalFree(text);
    LocalFree(sid);
    LPWSTR wtext = NULL;
    CHECK(ConvertStringSidToSidW(L"BA", &sid) && ConvertSidToStringSidW(sid, &wtext) && wcscmp(wtext, L"S-1-5-32-544") == 0,
          "BA");
    LocalFree(wtext);
    LocalFree(sid);
    CHECK(!ConvertStringSidToSidA("X-1-2", &sid) && GetLastError() == ERROR_INVALID_SID, "bad SID text");
    char user[64], name[64], dom[64];
    DWORD n = sizeof user;
    CHECK(GetUserNameA(user, &n) && n == strlen(user) + 1, "GetUserNameA");
    _Alignas(8) BYTE usid[64]; /* a SID: 32-bit fields */
    DWORD sl = sizeof usid, dl = sizeof dom, nl;
    SID_NAME_USE use;
    CHECK(LookupAccountNameA(NULL, user, usid, &sl, dom, &dl, &use) && use == SidTypeUser, "LookupAccountNameA %s", user);
    nl = sizeof name;
    dl = sizeof dom;
    CHECK(LookupAccountSidA(NULL, usid, name, &nl, dom, &dl, &use) && strcmp(name, user) == 0, "LookupAccountSidA: %s", name);
    sl = 0;
    CHECK(!LookupAccountNameA(NULL, "Everyone", NULL, &sl, NULL, &dl, &use) && sl == 12, "the size of Everyone");
    PSECURITY_DESCRIPTOR sd = NULL;
    PSID owner = NULL;
    CHECK(GetNamedSecurityInfoA("C:\\SYSTEM", SE_FILE_OBJECT, OWNER_SECURITY_INFORMATION, &owner, NULL, NULL, NULL, &sd) == 0 &&
              owner && EqualSid(owner, usid),
          "GetNamedSecurityInfoA");
    LocalFree(sd);
    CHECK(GetNamedSecurityInfoA("C:\\NO\\SUCH.TXT", SE_FILE_OBJECT, OWNER_SECURITY_INFORMATION, &owner, NULL, NULL, NULL, &sd) ==
              ERROR_FILE_NOT_FOUND,
          "GetNamedSecurityInfoA of a missing file");
    return NULL;
}

/* ACLS AND DESCRIPTORS: from entries, from SDDL, built part by part */
static const char *acls(void) {
    char user[64];
    DWORD n = sizeof user;
    GetUserNameA(user, &n);
    _Alignas(8) BYTE usid[64]; /* a SID: 32-bit fields */
    char dom[64];
    DWORD sl = sizeof usid, dl = sizeof dom;
    SID_NAME_USE use;
    LookupAccountNameA(NULL, user, usid, &sl, dom, &dl, &use);
    EXPLICIT_ACCESS_A ea[2] = {0};
    ea[0].grfAccessPermissions = GENERIC_READ;
    ea[0].grfAccessMode = GRANT_ACCESS;
    ea[0].Trustee.TrusteeForm = TRUSTEE_IS_NAME;
    ea[0].Trustee.ptstrName = "Everyone";
    ea[1].grfAccessPermissions = GENERIC_WRITE;
    ea[1].grfAccessMode = DENY_ACCESS;
    ea[1].Trustee.TrusteeForm = TRUSTEE_IS_SID;
    ea[1].Trustee.ptstrName = (LPSTR)usid;
    PACL acl = NULL;
    CHECK(SetEntriesInAclA(2, ea, NULL, &acl) == 0 && acl, "SetEntriesInAclA");
    ACL_SIZE_INFORMATION si;
    void *ace;
    CHECK(GetAclInformation(acl, &si, sizeof si, AclSizeInformation) && si.AceCount == 2 && GetAce(acl, 0, &ace) &&
              ((BYTE *)ace)[0] == ACCESS_DENIED_ACE_TYPE,
          "deny first");
    LocalFree(acl);
    PSECURITY_DESCRIPTOR sd = NULL;
    ULONG size = 0;
    CHECK(ConvertStringSecurityDescriptorToSecurityDescriptorA("O:BAG:BAD:(A;;GA;;;SY)(A;;GR;;;WD)", SDDL_REVISION_1, &sd,
                                                                &size) &&
              sd && size == GetSecurityDescriptorLength(sd) && IsValidSecurityDescriptor(sd),
          "SDDL to a descriptor");
    BOOL present = FALSE, defaulted = FALSE;
    PACL dacl = NULL;
    CHECK(GetSecurityDescriptorDacl(sd, &present, &dacl, &defaulted) && present && dacl && dacl->AceCount == 2, "its DACL");
    LPSTR text = NULL;
    CHECK(ConvertSecurityDescriptorToStringSecurityDescriptorA(
              sd, SDDL_REVISION_1, OWNER_SECURITY_INFORMATION | GROUP_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION, &text,
              NULL) &&
              strcmp(text, "O:BAG:BAD:(A;;GA;;;SY)(A;;GR;;;WD)") == 0,
          "a descriptor to SDDL: %s", text ? text : "");
    LocalFree(text);
    SECURITY_DESCRIPTOR_CONTROL ctl;
    DWORD rev;
    _Alignas(8) BYTE abs[64]; /* an absolute descriptor: pointers */
    PSID owner = NULL;
    CHECK(ConvertStringSidToSidA("S-1-5-32-544", &owner) && InitializeSecurityDescriptor(abs, SECURITY_DESCRIPTOR_REVISION) &&
              SetSecurityDescriptorOwner(abs, owner, FALSE) && SetSecurityDescriptorDacl(abs, TRUE, dacl, FALSE) &&
              IsValidSecurityDescriptor(abs) && GetSecurityDescriptorControl(abs, &ctl, &rev) && (ctl & SE_DACL_PRESENT),
          "a descriptor built");
    DWORD rel_len = 0;
    CHECK(!MakeSelfRelativeSD(abs, NULL, &rel_len) && GetLastError() == ERROR_INSUFFICIENT_BUFFER && rel_len,
          "MakeSelfRelativeSD's size");
    BYTE rel[256];
    PSID back = NULL;
    BOOL dflt;
    CHECK(rel_len <= sizeof rel && MakeSelfRelativeSD(abs, rel, &rel_len) && GetSecurityDescriptorOwner(rel, &back, &dflt) &&
              EqualSid(back, owner),
          "MakeSelfRelativeSD");
    LocalFree(owner);
    LocalFree(sd);
    return NULL;
}

/* CNG: random numbers, PBKDF2-HMAC-SHA256 ("password", "salt", 1
   round), AES-128 (FIPS-197), a key as a blob, a hash duplicated */
static const char *cng(void) {
    UCHAR r[16] = {0}, r2[16] = {0};
    CHECK(BCryptGenRandom(NULL, r, 16, BCRYPT_USE_SYSTEM_PREFERRED_RNG) == 0 &&
              BCryptGenRandom(NULL, r2, 16, BCRYPT_USE_SYSTEM_PREFERRED_RNG) == 0 && memcmp(r, r2, 16) != 0,
          "BCryptGenRandom");
    BCRYPT_ALG_HANDLE sha, aes;
    CHECK(BCryptOpenAlgorithmProvider(&sha, BCRYPT_SHA256_ALGORITHM, NULL, BCRYPT_ALG_HANDLE_HMAC_FLAG) == 0, "SHA-256");
    UCHAR dk[32];
    CHECK(BCryptDeriveKeyPBKDF2(sha, (PUCHAR) "password", 8, (PUCHAR) "salt", 4, 1, dk, 32, 0) == 0 &&
              same(dk, "120fb6cffcf8b32c", 8),
          "BCryptDeriveKeyPBKDF2");
    BCryptCloseAlgorithmProvider(sha, 0);
    CHECK(BCryptOpenAlgorithmProvider(&aes, BCRYPT_AES_ALGORITHM, NULL, 0) == 0, "AES");
    BCryptSetProperty(aes, BCRYPT_CHAINING_MODE, (PUCHAR)BCRYPT_CHAIN_MODE_ECB, sizeof BCRYPT_CHAIN_MODE_ECB, 0);
    UCHAR key[16], pt[16], ct[16], ct2[16], blob[64];
    for (int i = 0; i < 16; i++) {
        key[i] = (UCHAR)i;
        pt[i] = (UCHAR)(i * 0x11);
    }
    BCRYPT_KEY_HANDLE k, k2;
    ULONG got = 0;
    CHECK(BCryptGenerateSymmetricKey(aes, &k, NULL, 0, key, 16, 0) == 0 &&
              BCryptEncrypt(k, pt, 16, NULL, NULL, 0, ct, 16, &got, 0) == 0 && got == 16 && same(ct, "69c4e0d8", 4),
          "AES-128");
    CHECK(BCryptExportKey(k, NULL, BCRYPT_KEY_DATA_BLOB, blob, sizeof blob, &got, 0) == 0 && got == 28 &&
              BCryptImportKey(aes, NULL, BCRYPT_KEY_DATA_BLOB, &k2, NULL, 0, blob, got, 0) == 0,
          "a key blob");
    BCryptEncrypt(k2, pt, 16, NULL, NULL, 0, ct2, 16, &got, 0);
    CHECK(memcmp(ct, ct2, 16) == 0, "the imported key");
    BCryptDestroyKey(k);
    BCryptDestroyKey(k2);
    BCryptCloseAlgorithmProvider(aes, 0);
    BCRYPT_HASH_HANDLE h1, h2;
    UCHAR d1[32], d2[32];
    BCryptOpenAlgorithmProvider(&sha, BCRYPT_SHA256_ALGORITHM, NULL, 0);
    BCryptCreateHash(sha, &h1, NULL, 0, NULL, 0, 0);
    BCryptHashData(h1, (PUCHAR) "abc", 3, 0);
    CHECK(BCryptDuplicateHash(h1, &h2, NULL, 0, 0) == 0, "BCryptDuplicateHash");
    BCryptHashData(h1, (PUCHAR) "def", 3, 0);
    BCryptHashData(h2, (PUCHAR) "def", 3, 0);
    BCryptFinishHash(h1, d1, 32, 0);
    BCryptFinishHash(h2, d2, 32, 0);
    CHECK(memcmp(d1, d2, 32) == 0 && same(d1, "bef57ec7f53a6d40beb640a780a639c83bc29ac8a9816f1fc6c5c6dcd93c4721", 32),
          "SHA-256 of abcdef");
    BCryptDestroyHash(h1);
    BCryptDestroyHash(h2);
    BCryptCloseAlgorithmProvider(sha, 0);
    ULONG count = 0;
    BCRYPT_ALGORITHM_IDENTIFIER *algs = NULL;
    CHECK(BCryptEnumAlgorithms(BCRYPT_HASH_OPERATION, &count, &algs, 0) == 0 && count >= 3, "BCryptEnumAlgorithms");
    BCryptFreeBuffer(algs);
    return NULL;
}

/* CRYPTOAPI: MD5 and SHA-1 of "abc", AES vectors, a password's key,
   an RFC 2202 HMAC, random bytes */
static const char *cryptoapi(void) {
    HCRYPTPROV prov;
    CHECK(CryptAcquireContextW(&prov, NULL, MS_ENH_RSA_AES_PROV_W, PROV_RSA_AES, CRYPT_VERIFYCONTEXT), "CryptAcquireContextW");
    BYTE out[64];
    DWORD n;
    const struct {
        ALG_ID alg;
        DWORD len;
        const char *hex;
    } sums[2] = {{CALG_MD5, 16, "900150983cd24fb0d6963f7d28e17f72"}, {CALG_SHA1, 20, "a9993e364706816aba3e25717850c26c9cd0d89d"}};
    for (int i = 0; i < 2; i++) {
        HCRYPTHASH h;
        n = sizeof out;
        CHECK(CryptCreateHash(prov, sums[i].alg, 0, 0, &h) && CryptHashData(h, (const BYTE *)"abc", 3, 0) &&
                  CryptGetHashParam(h, HP_HASHVAL, out, &n, 0) && n == sums[i].len && same(out, sums[i].hex, n),
              "a digest of abc (%d)", i);
        CryptDestroyHash(h);
    }
    BYTE r1[16] = {0}, r2[16] = {0};
    CHECK(CryptGenRandom(prov, 16, r1) && CryptGenRandom(prov, 16, r2) && memcmp(r1, r2, 16) != 0, "CryptGenRandom");
    struct {
        BLOBHEADER h;
        DWORD n;
        BYTE key[32];
    } blob = {{PLAINTEXTKEYBLOB, CUR_BLOB_VERSION, 0, CALG_AES_128}, 16, {0}};
    for (int i = 0; i < 32; i++)
        blob.key[i] = (BYTE)i;
    static const BYTE plain[16] = {0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88, 0x99, 0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0xff};
    const char *want[2] = {"69c4e0d86a7b0430d8cdb78070b4c55a", "8ea2b7ca516745bfeafc49904b496089"};
    for (int k = 0; k < 2; k++) {
        blob.h.aiKeyAlg = k ? CALG_AES_256 : CALG_AES_128;
        blob.n = k ? 32 : 16;
        HCRYPTKEY key;
        CHECK(CryptImportKey(prov, (BYTE *)&blob, 12 + blob.n, 0, 0, &key), "CryptImportKey");
        DWORD mode = CRYPT_MODE_ECB;
        CHECK(CryptSetKeyParam(key, KP_MODE, (BYTE *)&mode, 0), "CryptSetKeyParam");
        BYTE buf[16];
        memcpy(buf, plain, 16);
        n = 16;
        CHECK(CryptEncrypt(key, 0, FALSE, 0, buf, &n, sizeof buf) && n == 16 && same(buf, want[k], 16), "AES vector %d", k);
        CHECK(CryptDecrypt(key, 0, FALSE, 0, buf, &n) && memcmp(buf, plain, 16) == 0, "AES vector %d back", k);
        CryptDestroyKey(key);
    }
    HCRYPTHASH h;
    CHECK(CryptCreateHash(prov, CALG_SHA_256, 0, 0, &h) && CryptHashData(h, (const BYTE *)"password", 8, 0), "CryptCreateHash");
    HCRYPTKEY dk;
    CHECK(CryptDeriveKey(prov, CALG_AES_256, h, 0, &dk), "CryptDeriveKey");
    CryptDestroyHash(h);
    n = sizeof out;
    CHECK(CryptExportKey(dk, 0, PLAINTEXTKEYBLOB, 0, out, &n) && n == 44 &&
              same(out + 12, "5e884898da28047151d0e56f8dc6292773603d0d6aabbdd62a11ef721d1542d8", 32),
          "the derived key");
    const char *msg = "hello world 12345";
    BYTE text[48];
    memcpy(text, msg, 17);
    n = 17;
    CHECK(CryptEncrypt(dk, 0, TRUE, 0, NULL, &n, 0) && n == 32, "CryptEncrypt's size");
    n = 17;
    CHECK(CryptEncrypt(dk, 0, TRUE, 0, text, &n, sizeof text) && n == 32 && memcmp(text, msg, 17) != 0, "CryptEncrypt");
    CHECK(CryptDecrypt(dk, 0, TRUE, 0, text, &n) && n == 17 && memcmp(text, msg, 17) == 0, "CryptDecrypt");
    CryptDestroyKey(dk);
    struct {
        BLOBHEADER h;
        DWORD n;
        BYTE key[4];
    } hk = {{PLAINTEXTKEYBLOB, CUR_BLOB_VERSION, 0, CALG_RC2}, 4, {'J', 'e', 'f', 'e'}};
    HCRYPTKEY mk;
    CHECK(CryptImportKey(prov, (BYTE *)&hk, sizeof hk, 0, CRYPT_IPSEC_HMAC_KEY, &mk), "an HMAC key");
    CHECK(CryptCreateHash(prov, CALG_HMAC, mk, 0, &h), "CryptCreateHash HMAC");
    HMAC_INFO info = {CALG_SHA1, NULL, 0, NULL, 0};
    CHECK(CryptSetHashParam(h, HP_HMAC_INFO, (BYTE *)&info, 0), "CryptSetHashParam");
    const char *data = "what do ya want for nothing?";
    CHECK(CryptHashData(h, (const BYTE *)data, (DWORD)strlen(data), 0), "CryptHashData HMAC");
    n = sizeof out;
    CHECK(CryptGetHashParam(h, HP_HASHVAL, out, &n, 0) && n == 20 && same(out, "effcdf6ae5eb2fa2d27416d5f184df9c259a7c79", 20),
          "HMAC-SHA1");
    CryptDestroyHash(h);
    CryptDestroyKey(mk);
    HCRYPTKEY uk;
    CHECK(!CryptGetUserKey(prov, AT_KEYEXCHANGE, &uk) && GetLastError() == (DWORD)NTE_NO_KEY, "CryptGetUserKey");
    n = sizeof out;
    CHECK(CryptGetProvParam(prov, PP_NAME, out, &n, 0) && strcmp((char *)out, MS_ENH_RSA_AES_PROV_A) == 0, "CryptGetProvParam");
    CryptReleaseContext(prov, 0);
    return NULL;
}

/* SERVICES: the list, a service's status and configuration */
static const char *services(void) {
    SC_HANDLE m = OpenSCManagerW(NULL, NULL, SC_MANAGER_ENUMERATE_SERVICE);
    CHECK(m != NULL, "OpenSCManagerW");
    DWORD need = 0, count = 0, resume = 0;
    CHECK(!EnumServicesStatusExW(m, SC_ENUM_PROCESS_INFO, SERVICE_WIN32, SERVICE_STATE_ALL, NULL, 0, &need, &count, &resume, NULL) &&
              GetLastError() == ERROR_MORE_DATA,
          "EnumServicesStatusExW's size");
    static _Alignas(8) BYTE list[8192]; /* records with pointers */
    CHECK(need <= sizeof list, "too many services");
    CHECK(EnumServicesStatusExW(m, SC_ENUM_PROCESS_INFO, SERVICE_WIN32, SERVICE_STATE_ALL, list, sizeof list, &need, &count, &resume,
                                NULL),
          "EnumServicesStatusExW");
    if (count > 0) {
        ENUM_SERVICE_STATUS_PROCESSW *e = (ENUM_SERVICE_STATUS_PROCESSW *)list;
        SC_HANDLE s = OpenServiceW(m, e->lpServiceName, SERVICE_QUERY_STATUS | SERVICE_QUERY_CONFIG);
        CHECK(s != NULL, "OpenServiceW");
        SERVICE_STATUS st;
        CHECK(QueryServiceStatus(s, &st) && st.dwServiceType == SERVICE_WIN32_OWN_PROCESS &&
                  st.dwCurrentState == e->ServiceStatusProcess.dwCurrentState,
              "QueryServiceStatus");
        static BYTE cfg[1024];
        CHECK(QueryServiceConfigW(s, (LPQUERY_SERVICE_CONFIGW)cfg, sizeof cfg, &need) &&
                  ((LPQUERY_SERVICE_CONFIGW)cfg)->lpBinaryPathName,
              "QueryServiceConfigW");
        CloseServiceHandle(s);
    }
    CHECK(!OpenServiceW(m, L"NOSUCHSVC", SERVICE_QUERY_STATUS) && GetLastError() == ERROR_SERVICE_DOES_NOT_EXIST,
          "a missing service");
    CloseServiceHandle(m);
    SERVICE_TABLE_ENTRYW table[] = {{L"ADVAPI", NULL}, {NULL, NULL}};
    CHECK(!StartServiceCtrlDispatcherW(table) && GetLastError() == ERROR_FAILED_SERVICE_CONTROLLER_CONNECT,
          "StartServiceCtrlDispatcherW outside a service");
    return NULL;
}

/* CREDENTIALS: written, read, listed, deleted */
static const char *credentials(void) {
    CREDENTIALW c;
    memset(&c, 0, sizeof c);
    c.Type = CRED_TYPE_GENERIC;
    c.TargetName = L"ZDOSTEST:advapi";
    c.UserName = L"tester";
    c.CredentialBlob = (LPBYTE) "secret";
    c.CredentialBlobSize = 6;
    c.Persist = CRED_PERSIST_LOCAL_MACHINE;
    CHECK(CredWriteW(&c, 0), "CredWriteW");
    PCREDENTIALW got;
    CHECK(CredReadW(L"zdostest:ADVAPI", CRED_TYPE_GENERIC, 0, &got), "CredReadW, its name's case aside");
    CHECK(got->CredentialBlobSize == 6 && memcmp(got->CredentialBlob, "secret", 6) == 0 && got->UserName &&
              wcscmp(got->UserName, L"tester") == 0 && got->Persist == CRED_PERSIST_LOCAL_MACHINE,
          "its fields");
    CredFree(got);
    DWORD count = 0;
    PCREDENTIALW *all;
    CHECK(CredEnumerateW(L"ZDOSTEST:*", 0, &count, &all) && count >= 1 && wcscmp(all[0]->TargetName, L"ZDOSTEST:advapi") == 0,
          "CredEnumerateW");
    CredFree(all);
    CHECK(CredDeleteW(L"ZDOSTEST:advapi", CRED_TYPE_GENERIC, 0), "CredDeleteW");
    CHECK(!CredReadW(L"ZDOSTEST:advapi", CRED_TYPE_GENERIC, 0, &got) && GetLastError() == ERROR_NOT_FOUND, "deleted");
    return NULL;
}

/* THE EVENT LOG, TRACING, TOKENS */
static const char *events_tokens(void) {
    HANDLE src = RegisterEventSourceW(NULL, L"ADVAPI");
    LPCWSTR msg = L"hello";
    CHECK(src && ReportEventW(src, EVENTLOG_INFORMATION_TYPE, 0, 1, NULL, 1, 0, &msg, NULL) && DeregisterEventSource(src),
          "an event source");
    HANDLE log = OpenEventLogA(NULL, "Application");
    DWORD records = 9;
    CHECK(log && GetNumberOfEventLogRecords(log, &records) && records == 0 && CloseEventLog(log), "the event log");
    static const GUID id = {0x1b2c3d4e, 0x5f60, 0x4718, {0x89, 0x9a, 0xab, 0xbc, 0xcd, 0xde, 0xef, 0xf0}};
    REGHANDLE h = 0;
    CHECK(EventRegister(&id, NULL, NULL, &h) == 0 && h, "EventRegister");
    EVENT_DESCRIPTOR d;
    EventDescCreate(&d, 1, 0, 0, 4, 0, 0, 0);
    EVENT_DATA_DESCRIPTOR data;
    EventDataDescCreate(&data, "x", 2);
    CHECK(EventWrite(h, &d, 1, &data) == 0 && !EventEnabled(h, &d), "EventWrite");
    CHECK(EventUnregister(h) == 0, "EventUnregister");
    LUID l;
    CHECK(LookupPrivilegeValueW(NULL, L"SeDebugPrivilege", &l), "LookupPrivilegeValueW");
    WCHAR name[64];
    DWORD n = 64;
    CHECK(LookupPrivilegeNameW(NULL, &l, name, &n) && wcscmp(name, L"SeDebugPrivilege") == 0 && n == 16, "LookupPrivilegeNameW");
    HANDLE t, dup;
    CHECK(OpenProcessToken(GetCurrentProcess(), TOKEN_ALL_ACCESS, &t) &&
              DuplicateTokenEx(t, TOKEN_ALL_ACCESS, NULL, SecurityImpersonation, TokenPrimary, &dup) && !IsTokenRestricted(dup),
          "DuplicateTokenEx");
    TOKEN_ELEVATION el = {0};
    DWORD got = 0;
    CHECK(GetTokenInformation(t, TokenElevation, &el, sizeof el, &got) && got == sizeof el, "TokenElevation");
    HW_PROFILE_INFOW p;
    CHECK(GetCurrentHwProfileW(&p) && p.szHwProfileGuid[0] == L'{' && wcslen(p.szHwProfileGuid) == 38, "GetCurrentHwProfileW");
    return NULL;
}

/* a before b, names compared as Windows sorts a block (upper case) */
static int env_before(const WCHAR *a, const WCHAR *b) {
    for (;; a++, b++) {
        WCHAR x = *a == L'=' ? 0 : towupper(*a), y = *b == L'=' ? 0 : towupper(*b);
        if (x != y)
            return x < y;
        if (x == 0)
            return 0;
    }
}

/* THE USER, THE SESSION, THE COMPUTER: an installer's look at where
   it runs, the environment it hands a child */
static const char *user_session(void) {
    HANDLE tok = NULL;
    CHECK(OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &tok), "OpenProcessToken");
    WCHAR prof[MAX_PATH], var[MAX_PATH], all[MAX_PATH];
    DWORD n = 1;
    CHECK(!GetUserProfileDirectoryW(tok, prof, &n) && GetLastError() == ERROR_INSUFFICIENT_BUFFER && n > 1, "too small a buffer");
    n = MAX_PATH;
    CHECK(GetUserProfileDirectoryW(tok, prof, &n), "GetUserProfileDirectoryW");
    CHECK(GetEnvironmentVariableW(L"USERPROFILE", var, MAX_PATH) && wcscmp(prof, var) == 0, "the profile is %%USERPROFILE%%");
    n = MAX_PATH;
    CHECK(GetProfilesDirectoryW(all, &n) && wcsncmp(prof, all, wcslen(all)) == 0 && prof[wcslen(all)] == L'\\',
          "the profiles' folder holds it");
    WCHAR ex[MAX_PATH];
    CHECK(ExpandEnvironmentStringsForUserW(tok, L"%USERPROFILE%\\Desktop", ex, MAX_PATH) && wcsncmp(ex, prof, wcslen(prof)) == 0,
          "ExpandEnvironmentStringsForUserW");
    LPVOID env = NULL;
    CHECK(CreateEnvironmentBlock(&env, tok, FALSE) && env, "CreateEnvironmentBlock");
    int profile = 0, entries = 0;
    const WCHAR *last = NULL;
    for (const WCHAR *p = env; *p; p += wcslen(p) + 1) {
        entries++;
        if (_wcsnicmp(p, L"USERPROFILE=", 12) == 0)
            profile = wcscmp(p + 12, prof) == 0;
        if (last && last[0] != L'=' && p[0] != L'=')
            CHECK(env_before(last, p), "the block sorted");
        last = p;
    }
    CHECK(entries > 3 && profile, "the block's USERPROFILE");
    CHECK(DestroyEnvironmentBlock(env), "DestroyEnvironmentBlock");
    WCHAR user[UNLEN + 1];
    n = UNLEN + 1;
    CHECK(GetUserNameW(user, &n), "GetUserNameW");
    LPWSTR text = NULL;
    DWORD bytes = 0;
    CHECK(WTSQuerySessionInformationW(WTS_CURRENT_SERVER_HANDLE, WTS_CURRENT_SESSION, WTSUserName, &text, &bytes) &&
              wcscmp(text, user) == 0 && bytes == (wcslen(user) + 1) * 2,
          "WTSUserName");
    WTSFreeMemory(text);
    DWORD *id = NULL, sid = 0;
    CHECK(WTSQuerySessionInformationW(WTS_CURRENT_SERVER_HANDLE, WTS_CURRENT_SESSION, WTSSessionId, (LPWSTR *)&id, &bytes) &&
              bytes == 4 && ProcessIdToSessionId(GetCurrentProcessId(), &sid) && *id == sid,
          "WTSSessionId");
    WTSFreeMemory(id);
    CHECK(WTSQuerySessionInformationW(WTS_CURRENT_SERVER_HANDLE, WTS_CURRENT_SESSION, WTSWinStationName, &text, &bytes) &&
              wcscmp(text, L"Console") == 0,
          "WTSWinStationName");
    WTSFreeMemory(text);
    CHECK(WTSRegisterSessionNotification(NULL, NOTIFY_FOR_THIS_SESSION) && WTSUnRegisterSessionNotification(NULL), "notices");
    WCHAR comp[64];
    n = 64;
    CHECK(GetComputerNameW(comp, &n), "GetComputerNameW");
    WKSTA_INFO_100 *wk = NULL;
    CHECK(NetWkstaGetInfo(NULL, 100, (LPBYTE *)&wk) == NERR_Success && wcscmp(wk->wki100_computername, comp) == 0 &&
              wk->wki100_platform_id == PLATFORM_ID_NT && wk->wki100_ver_major == 10,
          "NetWkstaGetInfo");
    DWORD size = 0;
    CHECK(NetApiBufferSize(wk, &size) == NERR_Success && size >= sizeof *wk, "NetApiBufferSize");
    NetApiBufferFree(wk);
    LPWSTR group = NULL;
    NETSETUP_JOIN_STATUS js;
    CHECK(NetGetJoinInformation(NULL, &group, &js) == NERR_Success && js == NetSetupWorkgroupName && wcscmp(group, L"WORKGROUP") == 0,
          "NetGetJoinInformation");
    NetApiBufferFree(group);
    LPBYTE shares = NULL;
    DWORD got = 9, total = 9;
    CHECK(NetShareEnum(NULL, 1, &shares, MAX_PREFERRED_LENGTH, &got, &total, NULL) == NERR_Success && got == 0 && total == 0,
          "NetShareEnum");
    USER_INFO_1 *ui = NULL;
    CHECK(NetUserGetInfo(NULL, user, 1, (LPBYTE *)&ui) == NERR_Success && _wcsicmp(ui->usri1_name, user) == 0 &&
              ui->usri1_password == NULL,
          "NetUserGetInfo");
    NetApiBufferFree(ui);
    CHECK(NetUserGetInfo(NULL, L"nosuchuser", 0, (LPBYTE *)&ui) == NERR_UserNotFound, "an unknown user");
    CloseHandle(tok);
    return NULL;
}

/* KEPT SECRETS: a password stored with DPAPI, a key in Base64 */
static const char *dpapi_text(void) {
    char text[64];
    DWORD n = sizeof text;
    CHECK(CryptBinaryToStringA((const BYTE *)"foobar", 6, CRYPT_STRING_BASE64, text, &n) && n == 10 &&
              strcmp(text, "Zm9vYmFy\r\n") == 0,
          "CryptBinaryToStringA (RFC 4648)");
    BYTE bin[16];
    DWORD bn = sizeof bin, skip = 1, fmt = 9;
    CHECK(CryptStringToBinaryA("Zm9vYg==", 0, CRYPT_STRING_BASE64_ANY, bin, &bn, &skip, &fmt) && bn == 4 && memcmp(bin, "foob", 4) == 0 &&
              fmt == CRYPT_STRING_BASE64,
          "CryptStringToBinaryA");
    WCHAR hex[64];
    n = 64;
    CHECK(CryptBinaryToStringW((const BYTE *)"\x01\xab", 2, CRYPT_STRING_HEXRAW | CRYPT_STRING_NOCRLF, hex, &n) && wcscmp(hex, L"01ab") == 0,
          "CryptBinaryToStringW (hex)");
    DATA_BLOB in = {12, (BYTE *)"hunter2 pass"}, salt = {4, (BYTE *)"salt"}, out, back;
    CHECK(CryptProtectData(&in, L"Mail password", &salt, NULL, NULL, CRYPTPROTECT_UI_FORBIDDEN, &out) && out.cbData > in.cbData,
          "CryptProtectData");
    CHECK(memmem(out.pbData, out.cbData, "hunter2", 7) == NULL, "the blob hides it");
    LPWSTR desc = NULL;
    CHECK(CryptUnprotectData(&out, &desc, &salt, NULL, NULL, 0, &back) && back.cbData == 12 && memcmp(back.pbData, "hunter2 pass", 12) == 0 &&
              desc && wcscmp(desc, L"Mail password") == 0,
          "CryptUnprotectData");
    LocalFree(back.pbData);
    LocalFree(desc);
    DATA_BLOB other = {5, (BYTE *)"pepper"};
    CHECK(!CryptUnprotectData(&out, NULL, &other, NULL, NULL, 0, &back) && GetLastError() == ERROR_INVALID_DATA, "other entropy");
    out.pbData[out.cbData / 2] ^= 1;
    CHECK(!CryptUnprotectData(&out, NULL, &salt, NULL, NULL, 0, &back) && GetLastError() == ERROR_INVALID_DATA, "a changed blob");
    LocalFree(out.pbData);
    char mem[32] = "a secret in memory, 32 bytes...";
    CHECK(CryptProtectMemory(mem, sizeof mem, CRYPTPROTECTMEMORY_SAME_PROCESS) && memcmp(mem, "a secret", 8) != 0 &&
              CryptUnprotectMemory(mem, sizeof mem, CRYPTPROTECTMEMORY_SAME_PROCESS) && strcmp(mem, "a secret in memory, 32 bytes...") == 0,
          "CryptProtectMemory");
    return NULL;
}

static const struct wt_case cases[] = {
    CASE(registry), CASE(registry_older), CASE(registry_files), CASE(sids_accounts), CASE(acls),
    CASE(cng),      CASE(cryptoapi),      CASE(services),       CASE(credentials),   CASE(events_tokens),
    CASE(user_session), CASE(dpapi_text),
};

int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR c, int d) {
    (void)a, (void)b, (void)c, (void)d;
    return wt_main("ADVAPI", cases, COUNT(cases));
}
