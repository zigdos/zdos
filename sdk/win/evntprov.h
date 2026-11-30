/* <evntprov.h>: event providers (ADVAPI.ZDL). No tracing sessions
   here, so no provider is ever enabled: events written are dropped,
   as Windows drops those no session wants. Link -ladvapi. */
#pragma once
#pragma GCC system_header
#include "windows.h"
#ifdef __cplusplus
extern "C" {
#endif
typedef ULONGLONG REGHANDLE, *PREGHANDLE;
typedef struct _EVENT_DESCRIPTOR {
    USHORT Id;
    UCHAR Version, Channel, Level, Opcode;
    USHORT Task;
    ULONGLONG Keyword;
} EVENT_DESCRIPTOR, *PEVENT_DESCRIPTOR;
typedef const EVENT_DESCRIPTOR *PCEVENT_DESCRIPTOR;
typedef struct _EVENT_DATA_DESCRIPTOR {
    ULONGLONG Ptr;
    ULONG Size;
    ULONG Reserved;
} EVENT_DATA_DESCRIPTOR, *PEVENT_DATA_DESCRIPTOR;
typedef struct _EVENT_FILTER_DESCRIPTOR { ULONGLONG Ptr; ULONG Size; ULONG Type; } EVENT_FILTER_DESCRIPTOR, *PEVENT_FILTER_DESCRIPTOR;
typedef enum _EVENT_INFO_CLASS { EventProviderBinaryTrackInfo, EventProviderSetReserved1, EventProviderSetTraits, EventProviderUseDescriptorType, MaxEventInfo } EVENT_INFO_CLASS;
typedef VOID(NTAPI *PENABLECALLBACK)(LPCGUID, ULONG, UCHAR, ULONGLONG, ULONGLONG, PEVENT_FILTER_DESCRIPTOR, PVOID);
#define EVENT_ACTIVITY_CTRL_GET_ID 1
#define EVENT_ACTIVITY_CTRL_SET_ID 2
#define EVENT_ACTIVITY_CTRL_CREATE_ID 3
static inline void EventDataDescCreate(PEVENT_DATA_DESCRIPTOR d, const VOID *p, ULONG n) {
    d->Ptr = (ULONGLONG)(ULONG_PTR)p;
    d->Size = n;
    d->Reserved = 0;
}
static inline void EventDescCreate(PEVENT_DESCRIPTOR e, USHORT id, UCHAR version, UCHAR channel, UCHAR level, USHORT task, UCHAR opcode, ULONGLONG keyword) {
    e->Id = id;
    e->Version = version;
    e->Channel = channel;
    e->Level = level;
    e->Task = task;
    e->Opcode = opcode;
    e->Keyword = keyword;
}
ULONG WINAPI EventRegister(LPCGUID, PENABLECALLBACK, PVOID, PREGHANDLE);
ULONG WINAPI EventUnregister(REGHANDLE);
ULONG WINAPI EventWrite(REGHANDLE, PCEVENT_DESCRIPTOR, ULONG, PEVENT_DATA_DESCRIPTOR);
ULONG WINAPI EventWriteTransfer(REGHANDLE, PCEVENT_DESCRIPTOR, LPCGUID, LPCGUID, ULONG, PEVENT_DATA_DESCRIPTOR);
ULONG WINAPI EventWriteEx(REGHANDLE, PCEVENT_DESCRIPTOR, ULONG64, ULONG, LPCGUID, LPCGUID, ULONG, PEVENT_DATA_DESCRIPTOR);
ULONG WINAPI EventWriteString(REGHANDLE, UCHAR, ULONGLONG, PCWSTR);
ULONG WINAPI EventSetInformation(REGHANDLE, EVENT_INFO_CLASS, PVOID, ULONG);
BOOLEAN WINAPI EventEnabled(REGHANDLE, PCEVENT_DESCRIPTOR);
BOOLEAN WINAPI EventProviderEnabled(REGHANDLE, UCHAR, ULONGLONG);
ULONG WINAPI EventActivityIdControl(ULONG, LPGUID);
#ifdef __cplusplus
}
#endif
