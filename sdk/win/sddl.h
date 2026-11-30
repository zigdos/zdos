/* <sddl.h>: SIDs as text (ADVAPI.ZDL): "S-1-5-..." and SDDL's
   two-letter names (WD, SY, BA, BU, AU ...); results LocalAlloc'd */
#pragma once
#pragma GCC system_header
#include "windows.h"
#define SDDL_REVISION_1 1
#ifndef ERROR_INVALID_SID
#define ERROR_INVALID_SID 1337L
#endif
BOOL WINAPI ConvertSidToStringSidA(PSID, LPSTR *);
BOOL WINAPI ConvertSidToStringSidW(PSID, LPWSTR *);
BOOL WINAPI ConvertStringSidToSidA(LPCSTR, PSID *);
BOOL WINAPI ConvertStringSidToSidW(LPCWSTR, PSID *);
/* security descriptors as SDDL: O:, G:, D: and S: with allow (A),
   deny (D) and audit (AU) entries; results LocalAlloc'd */
BOOL WINAPI ConvertStringSecurityDescriptorToSecurityDescriptorA(LPCSTR, DWORD, PSECURITY_DESCRIPTOR *, PULONG);
BOOL WINAPI ConvertStringSecurityDescriptorToSecurityDescriptorW(LPCWSTR, DWORD, PSECURITY_DESCRIPTOR *, PULONG);
BOOL WINAPI ConvertSecurityDescriptorToStringSecurityDescriptorA(PSECURITY_DESCRIPTOR, DWORD, SECURITY_INFORMATION, LPSTR *,
                                                                 PULONG);
BOOL WINAPI ConvertSecurityDescriptorToStringSecurityDescriptorW(PSECURITY_DESCRIPTOR, DWORD, SECURITY_INFORMATION, LPWSTR *,
                                                                 PULONG);
#ifdef UNICODE
#define ConvertSidToStringSid ConvertSidToStringSidW
#define ConvertStringSidToSid ConvertStringSidToSidW
#define ConvertStringSecurityDescriptorToSecurityDescriptor ConvertStringSecurityDescriptorToSecurityDescriptorW
#define ConvertSecurityDescriptorToStringSecurityDescriptor ConvertSecurityDescriptorToStringSecurityDescriptorW
#else
#define ConvertSidToStringSid ConvertSidToStringSidA
#define ConvertStringSidToSid ConvertStringSidToSidA
#define ConvertStringSecurityDescriptorToSecurityDescriptor ConvertStringSecurityDescriptorToSecurityDescriptorA
#define ConvertSecurityDescriptorToStringSecurityDescriptor ConvertSecurityDescriptorToStringSecurityDescriptorA
#endif
