/* rpc.h: RPC's UUID calls (OLE.ZDL); no remote procedure calls */
#ifndef ZDOS_RPC_H
#define ZDOS_RPC_H
#pragma GCC system_header
#include "windows.h"
#ifdef __cplusplus
extern "C" {
#endif

typedef long RPC_STATUS;
typedef unsigned short *RPC_WSTR;
typedef unsigned char *RPC_CSTR;
#ifndef UUID_DEFINED
#define UUID_DEFINED
typedef GUID UUID;
#endif
#define RPC_ENTRY WINAPI
#define RPCRTAPI
#define RPC_S_OK 0
#define RPC_S_OUT_OF_MEMORY 14
#define RPC_S_INVALID_STRING_UUID 1705
#define RPC_S_UUID_LOCAL_ONLY 1824
#define RPC_S_UUID_NO_ADDRESS 1739

RPC_STATUS RPC_ENTRY UuidCreate(UUID *);
RPC_STATUS RPC_ENTRY UuidCreateSequential(UUID *);
RPC_STATUS RPC_ENTRY UuidCreateNil(UUID *);
int RPC_ENTRY UuidIsNil(UUID *, RPC_STATUS *);
int RPC_ENTRY UuidEqual(UUID *, UUID *, RPC_STATUS *);
int RPC_ENTRY UuidCompare(UUID *, UUID *, RPC_STATUS *);
RPC_STATUS RPC_ENTRY UuidToStringW(const UUID *, RPC_WSTR *);
RPC_STATUS RPC_ENTRY UuidToStringA(const UUID *, RPC_CSTR *);
RPC_STATUS RPC_ENTRY UuidFromStringW(RPC_WSTR, UUID *);
RPC_STATUS RPC_ENTRY UuidFromStringA(RPC_CSTR, UUID *);
RPC_STATUS RPC_ENTRY RpcStringFreeW(RPC_WSTR *);
RPC_STATUS RPC_ENTRY RpcStringFreeA(RPC_CSTR *);
#ifdef UNICODE
#define UuidToString UuidToStringW
#define UuidFromString UuidFromStringW
#define RpcStringFree RpcStringFreeW
#else
#define UuidToString UuidToStringA
#define UuidFromString UuidFromStringA
#define RpcStringFree RpcStringFreeA
#endif

#ifdef __cplusplus
}
#endif
#endif
