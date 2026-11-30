/* <objidl.h>: COM's storage and naming (OLE.ZDL): ILockBytes,
 * IStorage and compound files, IPersistStream and IPersistStorage,
 * monikers, bind contexts, the Running Object Table; their
 * functions, class registration, marshaling in one process. */
#pragma once
#pragma GCC system_header
#include "objbase.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ILockBytes ILockBytes;
typedef struct IStorage IStorage;
typedef struct IEnumSTATSTG IEnumSTATSTG;
typedef struct IPersistStream IPersistStream;
typedef struct IPersistStorage IPersistStorage;
typedef struct IMoniker IMoniker;
typedef struct IEnumMoniker IEnumMoniker;
typedef struct IBindCtx IBindCtx;
typedef struct IRunningObjectTable IRunningObjectTable;
typedef LPOLESTR *SNB;
typedef ILockBytes *LPLOCKBYTES;
typedef IStorage *LPSTORAGE;
typedef IEnumSTATSTG *LPENUMSTATSTG;
typedef IPersistStream *LPPERSISTSTREAM;
typedef IPersistStorage *LPPERSISTSTORAGE;
typedef IMoniker *LPMONIKER;
typedef IEnumMoniker *LPENUMMONIKER;
typedef IBindCtx *LPBC, *LPBINDCTX;
typedef IRunningObjectTable *LPRUNNINGOBJECTTABLE;

static const IID IID_ILockBytes __attribute__((unused)) = {0x0000000A, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
static const IID IID_IStorage __attribute__((unused)) = {0x0000000B, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
static const IID IID_IEnumSTATSTG __attribute__((unused)) = {0x0000000D, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
static const IID IID_IBindCtx __attribute__((unused)) = {0x0000000E, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
static const IID IID_IMoniker __attribute__((unused)) = {0x0000000F, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
static const IID IID_IRunningObjectTable __attribute__((unused)) = {0x00000010, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
static const IID IID_IEnumMoniker __attribute__((unused)) = {0x00000102, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
static const IID IID_IPersistStream __attribute__((unused)) = {0x00000109, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
static const IID IID_IPersistStorage __attribute__((unused)) = {0x0000010A, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};

#define STGM_DIRECT 0x00000000L
#define STGM_TRANSACTED 0x00010000L
#define STGM_SIMPLE 0x08000000L
#define STGM_SHARE_DENY_NONE 0x00000040L
#define STGM_SHARE_DENY_READ 0x00000030L
#define STGM_SHARE_DENY_WRITE 0x00000020L
#define STGM_PRIORITY 0x00040000L
#define STGM_DELETEONRELEASE 0x04000000L
#define STGM_CONVERT 0x00020000L
#define STGM_FAILIFTHERE 0x00000000L
#define STGM_NOSCRATCH 0x00100000L
#define STGTY_STORAGE 1
#define STGTY_LOCKBYTES 3
#define STGTY_PROPERTY 4
#define STGC_DEFAULT 0
#define STGC_OVERWRITE 1
#define STGC_ONLYIFCURRENT 2
#define STGMOVE_MOVE 0
#define STGMOVE_COPY 1
#define STGFMT_STORAGE 0
#define STGFMT_DOCFILE 5
#define STG_E_FILEALREADYEXISTS ((HRESULT)0x80030050L)
#define STG_E_INVALIDNAME ((HRESULT)0x800300FCL)
#define STG_E_INVALIDHEADER ((HRESULT)0x800300FBL)
#define STG_E_READFAULT ((HRESULT)0x8003001EL)
#define STG_E_WRITEFAULT ((HRESULT)0x8003001DL)
#define STG_E_MEDIUMFULL ((HRESULT)0x80030070L)
#define STG_E_DOCFILECORRUPT ((HRESULT)0x80030109L)
#define STG_E_SEEKERROR ((HRESULT)0x80030019L)
#define MK_E_UNAVAILABLE ((HRESULT)0x800401E3L)
#define MK_E_SYNTAX ((HRESULT)0x800401E4L)
#define MK_E_NOOBJECT ((HRESULT)0x800401E5L)
#define MK_E_INVALIDEXTENSION ((HRESULT)0x800401E6L)
#define MK_E_NOINVERSE ((HRESULT)0x800401ECL)
#define MK_E_NOPREFIX ((HRESULT)0x800401EEL)
#define MK_E_NEEDGENERIC ((HRESULT)0x800401E2L)
#define MK_S_REDUCED_TO_SELF ((HRESULT)0x000401E2L)
#define MK_S_US ((HRESULT)0x000401E6L)
#define MK_S_MONIKERALREADYREGISTERED ((HRESULT)0x000401E7L)
#define CO_E_OBJNOTREG ((HRESULT)0x800401FBL)
#define RPC_E_CALL_COMPLETE ((HRESULT)0x80010117L)
#define RPC_S_CALLPENDING ((HRESULT)0x80010115L)
#define ROTFLAGS_REGISTRATIONKEEPSALIVE 0x1
#define ROTFLAGS_ALLOWANYCLIENT 0x2
#define MKSYS_NONE 0
#define MKSYS_GENERICCOMPOSITE 1
#define MKSYS_FILEMONIKER 2
#define MKSYS_ITEMMONIKER 4
#define MSHLFLAGS_NORMAL 0
#define MSHLFLAGS_TABLESTRONG 1
#define MSHLFLAGS_TABLEWEAK 2
#define MSHCTX_LOCAL 0
#define MSHCTX_INPROC 3
#define REGCLS_SINGLEUSE 0
#define REGCLS_MULTIPLEUSE 1
#define REGCLS_MULTI_SEPARATE 2
#define REGCLS_SUSPENDED 4
#define REGCLS_SURROGATE 8
#define COWAIT_WAITALL 1
#define COWAIT_ALERTABLE 2
#define COWAIT_INPUTAVAILABLE 4

typedef enum _APTTYPE { APTTYPE_CURRENT = -1, APTTYPE_STA = 0, APTTYPE_MTA = 1, APTTYPE_NA = 2, APTTYPE_MAINSTA = 3 } APTTYPE;
typedef enum _APTTYPEQUALIFIER { APTTYPEQUALIFIER_NONE = 0 } APTTYPEQUALIFIER;
typedef struct tagBIND_OPTS { DWORD cbStruct; DWORD grfFlags; DWORD grfMode; DWORD dwTickCountDeadline; } BIND_OPTS, *LPBIND_OPTS;
typedef PVOID CO_MTA_USAGE_COOKIE;

#undef INTERFACE
#define INTERFACE ILockBytes
DECLARE_INTERFACE_(ILockBytes, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(ReadAt)(THIS_ ULARGE_INTEGER at, void *pv, ULONG cb, ULONG *read) PURE;
    STDMETHOD(WriteAt)(THIS_ ULARGE_INTEGER at, const void *pv, ULONG cb, ULONG *written) PURE;
    STDMETHOD(Flush)(THIS) PURE;
    STDMETHOD(SetSize)(THIS_ ULARGE_INTEGER size) PURE;
    STDMETHOD(LockRegion)(THIS_ ULARGE_INTEGER at, ULARGE_INTEGER cb, DWORD type) PURE;
    STDMETHOD(UnlockRegion)(THIS_ ULARGE_INTEGER at, ULARGE_INTEGER cb, DWORD type) PURE;
    STDMETHOD(Stat)(THIS_ STATSTG *stat, DWORD flags) PURE;
};
#undef INTERFACE
#define INTERFACE IEnumSTATSTG
DECLARE_INTERFACE_(IEnumSTATSTG, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(Next)(THIS_ ULONG n, STATSTG *out, ULONG *got) PURE;
    STDMETHOD(Skip)(THIS_ ULONG n) PURE;
    STDMETHOD(Reset)(THIS) PURE;
    STDMETHOD(Clone)(THIS_ IEnumSTATSTG **out) PURE;
};
#undef INTERFACE
#define INTERFACE IStorage
DECLARE_INTERFACE_(IStorage, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(CreateStream)(THIS_ const OLECHAR *name, DWORD mode, DWORD r1, DWORD r2, IStream **out) PURE;
    STDMETHOD(OpenStream)(THIS_ const OLECHAR *name, void *r1, DWORD mode, DWORD r2, IStream **out) PURE;
    STDMETHOD(CreateStorage)(THIS_ const OLECHAR *name, DWORD mode, DWORD r1, DWORD r2, IStorage **out) PURE;
    STDMETHOD(OpenStorage)(THIS_ const OLECHAR *name, IStorage *priority, DWORD mode, SNB exclude, DWORD r, IStorage **out) PURE;
    STDMETHOD(CopyTo)(THIS_ DWORD n, const IID *exclude, SNB names, IStorage *dest) PURE;
    STDMETHOD(MoveElementTo)(THIS_ const OLECHAR *name, IStorage *dest, const OLECHAR *new_name, DWORD flags) PURE;
    STDMETHOD(Commit)(THIS_ DWORD flags) PURE;
    STDMETHOD(Revert)(THIS) PURE;
    STDMETHOD(EnumElements)(THIS_ DWORD r1, void *r2, DWORD r3, IEnumSTATSTG **out) PURE;
    STDMETHOD(DestroyElement)(THIS_ const OLECHAR *name) PURE;
    STDMETHOD(RenameElement)(THIS_ const OLECHAR *old_name, const OLECHAR *new_name) PURE;
    STDMETHOD(SetElementTimes)(THIS_ const OLECHAR *name, const FILETIME *ctime, const FILETIME *atime, const FILETIME *mtime) PURE;
    STDMETHOD(SetClass)(THIS_ REFCLSID clsid) PURE;
    STDMETHOD(SetStateBits)(THIS_ DWORD bits, DWORD mask) PURE;
    STDMETHOD(Stat)(THIS_ STATSTG *stat, DWORD flags) PURE;
};
#undef INTERFACE
#define INTERFACE IPersistStream
DECLARE_INTERFACE_(IPersistStream, IPersist) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
    STDMETHOD(GetClassID)(THIS_ CLSID *clsid) PURE;
#endif
    STDMETHOD(IsDirty)(THIS) PURE;
    STDMETHOD(Load)(THIS_ IStream *stm) PURE;
    STDMETHOD(Save)(THIS_ IStream *stm, BOOL clear_dirty) PURE;
    STDMETHOD(GetSizeMax)(THIS_ ULARGE_INTEGER *size) PURE;
};
#undef INTERFACE
#define INTERFACE IPersistStorage
DECLARE_INTERFACE_(IPersistStorage, IPersist) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
    STDMETHOD(GetClassID)(THIS_ CLSID *clsid) PURE;
#endif
    STDMETHOD(IsDirty)(THIS) PURE;
    STDMETHOD(InitNew)(THIS_ IStorage *stg) PURE;
    STDMETHOD(Load)(THIS_ IStorage *stg) PURE;
    STDMETHOD(Save)(THIS_ IStorage *stg, BOOL same_as_load) PURE;
    STDMETHOD(SaveCompleted)(THIS_ IStorage *stg) PURE;
    STDMETHOD(HandsOffStorage)(THIS) PURE;
};
#undef INTERFACE
#define INTERFACE IEnumMoniker
DECLARE_INTERFACE_(IEnumMoniker, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(Next)(THIS_ ULONG n, IMoniker **out, ULONG *got) PURE;
    STDMETHOD(Skip)(THIS_ ULONG n) PURE;
    STDMETHOD(Reset)(THIS) PURE;
    STDMETHOD(Clone)(THIS_ IEnumMoniker **out) PURE;
};
#undef INTERFACE
#define INTERFACE IRunningObjectTable
DECLARE_INTERFACE_(IRunningObjectTable, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(Register)(THIS_ DWORD flags, IUnknown *obj, IMoniker *name, DWORD *cookie) PURE;
    STDMETHOD(Revoke)(THIS_ DWORD cookie) PURE;
    STDMETHOD(IsRunning)(THIS_ IMoniker *name) PURE;
    STDMETHOD(GetObject)(THIS_ IMoniker *name, IUnknown **out) PURE;
    STDMETHOD(NoteChangeTime)(THIS_ DWORD cookie, FILETIME *time) PURE;
    STDMETHOD(GetTimeOfLastChange)(THIS_ IMoniker *name, FILETIME *time) PURE;
    STDMETHOD(EnumRunning)(THIS_ IEnumMoniker **out) PURE;
};
#undef INTERFACE
#define INTERFACE IBindCtx
DECLARE_INTERFACE_(IBindCtx, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(RegisterObjectBound)(THIS_ IUnknown *obj) PURE;
    STDMETHOD(RevokeObjectBound)(THIS_ IUnknown *obj) PURE;
    STDMETHOD(ReleaseBoundObjects)(THIS) PURE;
    STDMETHOD(SetBindOptions)(THIS_ BIND_OPTS *opts) PURE;
    STDMETHOD(GetBindOptions)(THIS_ BIND_OPTS *opts) PURE;
    STDMETHOD(GetRunningObjectTable)(THIS_ IRunningObjectTable **out) PURE;
    STDMETHOD(RegisterObjectParam)(THIS_ LPOLESTR key, IUnknown *obj) PURE;
    STDMETHOD(GetObjectParam)(THIS_ LPOLESTR key, IUnknown **out) PURE;
    STDMETHOD(EnumObjectParam)(THIS_ void **out) PURE;
    STDMETHOD(RevokeObjectParam)(THIS_ LPOLESTR key) PURE;
};
#undef INTERFACE
#define INTERFACE IMoniker
DECLARE_INTERFACE_(IMoniker, IPersistStream) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
    STDMETHOD(GetClassID)(THIS_ CLSID *clsid) PURE;
    STDMETHOD(IsDirty)(THIS) PURE;
    STDMETHOD(Load)(THIS_ IStream *stm) PURE;
    STDMETHOD(Save)(THIS_ IStream *stm, BOOL clear_dirty) PURE;
    STDMETHOD(GetSizeMax)(THIS_ ULARGE_INTEGER *size) PURE;
#endif
    STDMETHOD(BindToObject)(THIS_ IBindCtx *bc, IMoniker *left, REFIID riid, void **out) PURE;
    STDMETHOD(BindToStorage)(THIS_ IBindCtx *bc, IMoniker *left, REFIID riid, void **out) PURE;
    STDMETHOD(Reduce)(THIS_ IBindCtx *bc, DWORD how_far, IMoniker **left, IMoniker **out) PURE;
    STDMETHOD(ComposeWith)(THIS_ IMoniker *right, BOOL only_if_not_generic, IMoniker **out) PURE;
    STDMETHOD(Enum)(THIS_ BOOL forward, IEnumMoniker **out) PURE;
    STDMETHOD(IsEqual)(THIS_ IMoniker *other) PURE;
    STDMETHOD(Hash)(THIS_ DWORD *hash) PURE;
    STDMETHOD(IsRunning)(THIS_ IBindCtx *bc, IMoniker *left, IMoniker *newly_running) PURE;
    STDMETHOD(GetTimeOfLastChange)(THIS_ IBindCtx *bc, IMoniker *left, FILETIME *time) PURE;
    STDMETHOD(Inverse)(THIS_ IMoniker **out) PURE;
    STDMETHOD(CommonPrefixWith)(THIS_ IMoniker *other, IMoniker **out) PURE;
    STDMETHOD(RelativePathTo)(THIS_ IMoniker *other, IMoniker **out) PURE;
    STDMETHOD(GetDisplayName)(THIS_ IBindCtx *bc, IMoniker *left, LPOLESTR *name) PURE;
    STDMETHOD(ParseDisplayName)(THIS_ IBindCtx *bc, IMoniker *left, LPOLESTR name, ULONG *eaten, IMoniker **out) PURE;
    STDMETHOD(IsSystemMoniker)(THIS_ DWORD *mksys) PURE;
};
#undef INTERFACE

/* STREAMS AND LOCK BYTES ON AN HGLOBAL; COMPOUND FILES (MS-CFB:
   transacted mode works as direct mode) */
HRESULT WINAPI CreateStreamOnHGlobal(HGLOBAL, BOOL, LPSTREAM *);
HRESULT WINAPI GetHGlobalFromStream(LPSTREAM, HGLOBAL *);
HRESULT WINAPI CreateILockBytesOnHGlobal(HGLOBAL, BOOL, LPLOCKBYTES *);
HRESULT WINAPI GetHGlobalFromILockBytes(LPLOCKBYTES, HGLOBAL *);
HRESULT WINAPI WriteClassStm(LPSTREAM, REFCLSID);
HRESULT WINAPI ReadClassStm(LPSTREAM, CLSID *);
HRESULT WINAPI OleSaveToStream(LPPERSISTSTREAM, LPSTREAM);
HRESULT WINAPI OleLoadFromStream(LPSTREAM, REFIID, LPVOID *);
HRESULT WINAPI StgCreateDocfileOnILockBytes(ILockBytes *, DWORD, DWORD, IStorage **);
HRESULT WINAPI StgOpenStorageOnILockBytes(ILockBytes *, IStorage *, DWORD, SNB, DWORD, IStorage **);
HRESULT WINAPI StgCreateDocfile(const WCHAR *, DWORD, DWORD, IStorage **);
HRESULT WINAPI StgOpenStorage(const WCHAR *, IStorage *, DWORD, SNB, DWORD, IStorage **);
HRESULT WINAPI StgIsStorageFile(const WCHAR *);
HRESULT WINAPI StgIsStorageILockBytes(ILockBytes *);
HRESULT WINAPI ReadClassStg(LPSTORAGE, CLSID *);
HRESULT WINAPI WriteClassStg(LPSTORAGE, REFCLSID);
HRESULT WINAPI WriteFmtUserTypeStg(LPSTORAGE, CLIPFORMAT, LPOLESTR);
HRESULT WINAPI ReadFmtUserTypeStg(LPSTORAGE, CLIPFORMAT *, LPOLESTR *);
HRESULT WINAPI SetConvertStg(LPSTORAGE, BOOL);
HRESULT WINAPI GetClassFile(LPCOLESTR, CLSID *);

/* CLASSES THE PROGRAM REGISTERS, LIFETIMES */
HRESULT WINAPI CoRegisterClassObject(REFCLSID, LPUNKNOWN, DWORD, DWORD, LPDWORD);
HRESULT WINAPI CoRevokeClassObject(DWORD);
HRESULT WINAPI CoResumeClassObjects(void);
HRESULT WINAPI CoSuspendClassObjects(void);
ULONG WINAPI CoAddRefServerProcess(void);
ULONG WINAPI CoReleaseServerProcess(void);
HRESULT WINAPI CoGetTreatAsClass(REFCLSID, LPCLSID);
HRESULT WINAPI CoTreatAsClass(REFCLSID, REFCLSID);
HRESULT WINAPI CoLockObjectExternal(LPUNKNOWN, BOOL, BOOL);
HRESULT WINAPI CoDisconnectObject(LPUNKNOWN, DWORD);
void WINAPI CoFreeUnusedLibraries(void);
void WINAPI CoFreeUnusedLibrariesEx(DWORD, DWORD);
void WINAPI CoFreeAllLibraries(void);

/* THE RUNNING OBJECT TABLE, BIND CONTEXTS, MONIKERS (file, item,
   composite; "path!item" display names) */
HRESULT WINAPI GetRunningObjectTable(DWORD, LPRUNNINGOBJECTTABLE *);
HRESULT WINAPI CreateBindCtx(DWORD, LPBC *);
HRESULT WINAPI CreateFileMoniker(LPCOLESTR, LPMONIKER *);
HRESULT WINAPI CreateItemMoniker(LPCOLESTR, LPCOLESTR, LPMONIKER *);
HRESULT WINAPI CreateGenericComposite(LPMONIKER, LPMONIKER, LPMONIKER *);
HRESULT WINAPI MkParseDisplayName(LPBC, LPCOLESTR, ULONG *, LPMONIKER *);
HRESULT WINAPI CoGetObject(LPCWSTR, BIND_OPTS *, REFIID, void **);

/* MARSHALING IN ONE PROCESS (an object's address) */
HRESULT WINAPI CoGetMarshalSizeMax(ULONG *, REFIID, LPUNKNOWN, DWORD, LPVOID, DWORD);
HRESULT WINAPI CoMarshalInterface(LPSTREAM, REFIID, LPUNKNOWN, DWORD, LPVOID, DWORD);
HRESULT WINAPI CoUnmarshalInterface(LPSTREAM, REFIID, LPVOID *);
HRESULT WINAPI CoReleaseMarshalData(LPSTREAM);
HRESULT WINAPI CoMarshalInterThreadInterfaceInStream(REFIID, LPUNKNOWN, LPSTREAM *);
HRESULT WINAPI CoGetInterfaceAndReleaseStream(LPSTREAM, REFIID, LPVOID *);

/* THE APARTMENT (one, the main one) */
HRESULT WINAPI CoGetApartmentType(APTTYPE *, APTTYPEQUALIFIER *);
HRESULT WINAPI CoGetObjectContext(REFIID, LPVOID *);
HRESULT WINAPI CoGetContextToken(ULONG_PTR *);
HRESULT WINAPI CoGetCallContext(REFIID, void **);
HRESULT WINAPI CoSetProxyBlanket(IUnknown *, DWORD, DWORD, OLECHAR *, DWORD, DWORD, void *, DWORD);
HRESULT WINAPI CoQueryProxyBlanket(IUnknown *, DWORD *, DWORD *, LPOLESTR *, DWORD *, DWORD *, void **, DWORD *);
HRESULT WINAPI CoAllowSetForegroundWindow(IUnknown *, LPVOID);
HRESULT WINAPI CoFileTimeNow(FILETIME *);
HRESULT WINAPI CoWaitForMultipleHandles(DWORD, DWORD, ULONG, LPHANDLE, LPDWORD);
HRESULT WINAPI CoIncrementMTAUsage(CO_MTA_USAGE_COOKIE *);
HRESULT WINAPI CoDecrementMTAUsage(CO_MTA_USAGE_COOKIE);
HRESULT WINAPI CoRegisterInitializeSpy(IUnknown *, ULARGE_INTEGER *);
HRESULT WINAPI CoRevokeInitializeSpy(ULARGE_INTEGER);

#ifdef __cplusplus
}
extern "C++" {
ZDOS_IID(IStream, IID_IStream)
ZDOS_IID(IStorage, IID_IStorage)
ZDOS_IID(ILockBytes, IID_ILockBytes)
ZDOS_IID(IMoniker, IID_IMoniker)
ZDOS_IID(IBindCtx, IID_IBindCtx)
ZDOS_IID(IRunningObjectTable, IID_IRunningObjectTable)
ZDOS_IID(IPersistStream, IID_IPersistStream)
ZDOS_IID(IPersistStorage, IID_IPersistStorage)
}
#endif
