/* Win32 for ZDOS: COM and OLE Automation (OLE.ZDL: OLE32 and OLEAUT32)
 * as programs use them without components: GUIDs, IUnknown, BSTR,
 * VARIANT and PROPVARIANT, COM's memory. guiddef.h, unknwn.h, wtypes.h,
 * propidl.h, oleauto.h, ole2.h and the like include this; windows.h
 * does too (not with WIN32_LEAN_AND_MEAN). Link -lole (zdos-stubs). */
#ifndef ZDOS_OBJBASE_H
#define ZDOS_OBJBASE_H
#pragma GCC system_header

#include <windows.h>

#ifdef __cplusplus
extern "C" {
#endif

/* GUIDS: guiddef.h's */
#include "guiddef.h"

/* INTERFACES: methods in WINAPI's convention, as COM's on Windows */
#define STDMETHODCALLTYPE WINAPI
#define STDMETHODVCALLTYPE
#define STDAPI EXTERN_C HRESULT STDAPICALLTYPE
#define STDAPI_(t) EXTERN_C t STDAPICALLTYPE
#define STDMETHODIMP HRESULT STDMETHODCALLTYPE
#define STDMETHODIMP_(t) t STDMETHODCALLTYPE
#define DECLSPEC_NOTHROW
#define DECLSPEC_NOVTABLE
#define DECLSPEC_UUID(x)
#define MIDL_INTERFACE(x) struct
#define interface struct
#ifdef __cplusplus
#define STDMETHOD(f) virtual HRESULT STDMETHODCALLTYPE f
#define STDMETHOD_(t, f) virtual t STDMETHODCALLTYPE f
#define PURE = 0
#define THIS_
#define THIS void
#define DECLARE_INTERFACE(i) struct i
#define DECLARE_INTERFACE_(i, b) struct i : public b
#else
#define STDMETHOD(f) HRESULT(STDMETHODCALLTYPE *f)
#define STDMETHOD_(t, f) t(STDMETHODCALLTYPE *f)
#define PURE
#define THIS_ INTERFACE *This,
#define THIS INTERFACE *This
#define DECLARE_INTERFACE(i) typedef struct i { const struct i##Vtbl *lpVtbl; } i; typedef struct i##Vtbl i##Vtbl; struct i##Vtbl
#define DECLARE_INTERFACE_(i, b) DECLARE_INTERFACE(i)
#endif

#ifdef __cplusplus
}
struct IUnknown {
    virtual HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void **out) = 0;
    virtual ULONG STDMETHODCALLTYPE AddRef(void) = 0;
    virtual ULONG STDMETHODCALLTYPE Release(void) = 0;
};
struct IClassFactory : public IUnknown {
    virtual HRESULT STDMETHODCALLTYPE CreateInstance(IUnknown *outer, REFIID riid, void **out) = 0;
    virtual HRESULT STDMETHODCALLTYPE LockServer(BOOL lock) = 0;
};
extern "C" {
#else
typedef struct IUnknown { const struct IUnknownVtbl *lpVtbl; } IUnknown;
struct IUnknownVtbl {
    HRESULT(STDMETHODCALLTYPE *QueryInterface)(IUnknown *This, REFIID riid, void **out);
    ULONG(STDMETHODCALLTYPE *AddRef)(IUnknown *This);
    ULONG(STDMETHODCALLTYPE *Release)(IUnknown *This);
};
typedef struct IClassFactory IClassFactory;
#endif
typedef IUnknown *LPUNKNOWN;
typedef IClassFactory *LPCLASSFACTORY;
static const IID IID_IUnknown __attribute__((unused)) = {0x00000000, 0x0000, 0x0000, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
static const IID IID_IClassFactory __attribute__((unused)) = {0x00000001, 0x0000, 0x0000, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};

/* TYPES */
typedef WCHAR OLECHAR;
typedef OLECHAR *LPOLESTR, *BSTR;
typedef const OLECHAR *LPCOLESTR;
#define OLESTR(s) L##s
typedef BSTR *LPBSTR;
typedef short VARIANT_BOOL;
#define VARIANT_TRUE ((VARIANT_BOOL)-1)
#define VARIANT_FALSE ((VARIANT_BOOL)0)
typedef LONG SCODE;
typedef ULONG PROPID;
typedef unsigned short VARTYPE;
typedef double DATE;
typedef union tagCY { struct { ULONG Lo; LONG Hi; }; LONGLONG int64; } CY;
typedef struct tagDEC {
    USHORT wReserved;
    BYTE scale, sign;
    ULONG Hi32;
    ULONGLONG Lo64;
} DECIMAL;
typedef struct tagBLOB { ULONG cbSize; BYTE *pBlobData; } BLOB, *LPBLOB;
typedef struct tagSAFEARRAY SAFEARRAY;
enum VARENUM {
    VT_EMPTY = 0, VT_NULL = 1, VT_I2 = 2, VT_I4 = 3, VT_R4 = 4, VT_R8 = 5, VT_CY = 6, VT_DATE = 7,
    VT_BSTR = 8, VT_DISPATCH = 9, VT_ERROR = 10, VT_BOOL = 11, VT_VARIANT = 12, VT_UNKNOWN = 13,
    VT_DECIMAL = 14, VT_I1 = 16, VT_UI1 = 17, VT_UI2 = 18, VT_UI4 = 19, VT_I8 = 20, VT_UI8 = 21,
    VT_INT = 22, VT_UINT = 23, VT_VOID = 24, VT_HRESULT = 25, VT_PTR = 26, VT_LPSTR = 30,
    VT_LPWSTR = 31, VT_FILETIME = 64, VT_BLOB = 65, VT_CLSID = 72,
    VT_VECTOR = 0x1000, VT_ARRAY = 0x2000, VT_BYREF = 0x4000, VT_RESERVED = 0x8000,
    VT_ILLEGAL = 0xffff, VT_TYPEMASK = 0xfff
};

/* VARIANT and PROPVARIANT: vt, three reserved words, the value
   (16 bytes in all on 32-bit CPUs, 24 on 64-bit) */
#define ZDOS_VARIANT_VALUES \
    LONGLONG llVal; LONG lVal; BYTE bVal; SHORT iVal; FLOAT fltVal; DOUBLE dblVal; \
    VARIANT_BOOL boolVal; SCODE scode; CY cyVal; DATE date; BSTR bstrVal; IUnknown *punkVal; \
    CHAR cVal; USHORT uiVal; ULONG ulVal; ULONGLONG ullVal; INT intVal; UINT uintVal; \
    BYTE *pbVal; SHORT *piVal; LONG *plVal; BSTR *pbstrVal; void *byref; \
    SAFEARRAY *parray; SAFEARRAY **pparray; struct IDispatch *pdispVal; \
    struct tagVARIANT *pvarVal; IUnknown **ppunkVal; VARIANT_BOOL *pboolVal; \
    DOUBLE *pdblVal; FLOAT *pfltVal; DATE *pdate; CY *pcyVal; SCODE *pscode; \
    LONGLONG *pllVal; ULONGLONG *pullVal; INT *pintVal; UINT *puintVal; \
    struct { PVOID pvRecord; PVOID pRecInfo; }
typedef double DOUBLE;
typedef struct tagVARIANT {
    VARTYPE vt;
    WORD wReserved1, wReserved2, wReserved3;
    union { ZDOS_VARIANT_VALUES; };
} VARIANT, VARIANTARG, *LPVARIANT, *LPVARIANTARG;
typedef struct tagPROPVARIANT {
    VARTYPE vt;
    WORD wReserved1, wReserved2, wReserved3;
    union {
        ZDOS_VARIANT_VALUES;
        UCHAR bValU;
        LARGE_INTEGER hVal;
        ULARGE_INTEGER uhVal;
        FILETIME filetime;
        CLSID *puuid;
        BLOB blob;
        LPSTR pszVal;
        LPWSTR pwszVal;
    };
} PROPVARIANT, *LPPROPVARIANT;
typedef const PROPVARIANT *REFPROPVARIANT;
static inline void PropVariantInit(PROPVARIANT *pv) { memset(pv, 0, sizeof *pv); }
typedef struct tagSTATPROPSTG { LPOLESTR lpwstrName; PROPID propid; VARTYPE vt; } STATPROPSTG;
typedef enum tagSTREAM_SEEK { STREAM_SEEK_SET = 0, STREAM_SEEK_CUR = 1, STREAM_SEEK_END = 2 } STREAM_SEEK;
typedef struct tagSTGMEDIUM { DWORD tymed; union { HBITMAP hBitmap; HGLOBAL hGlobal; LPOLESTR lpszFileName; IUnknown *pstm; void *pstg; }; IUnknown *pUnkForRelease; } STGMEDIUM, *LPSTGMEDIUM;
#define TYMED_HGLOBAL 1
#define TYMED_FILE 2
#define TYMED_ISTREAM 4
#define TYMED_ISTORAGE 8
#define TYMED_NULL 0

/* HRESULTS OF COM */
#define E_HANDLE ((HRESULT)0x80070006L)
#define E_ACCESSDENIED ((HRESULT)0x80070005L)
#define STG_E_INVALIDFUNCTION ((HRESULT)0x80030001L)
#define STG_E_FILENOTFOUND ((HRESULT)0x80030002L)
#define STG_E_ACCESSDENIED ((HRESULT)0x80030005L)
#define STG_E_INVALIDPOINTER ((HRESULT)0x80030009L)
#define STG_E_INSUFFICIENTMEMORY ((HRESULT)0x80030008L)
#define STG_E_INVALIDPARAMETER ((HRESULT)0x80030057L)
#define CLASS_E_NOAGGREGATION ((HRESULT)0x80040110L)
#define CLASS_E_CLASSNOTAVAILABLE ((HRESULT)0x80040111L)
#define REGDB_E_CLASSNOTREG ((HRESULT)0x80040154L)
#define CO_E_CLASSSTRING ((HRESULT)0x800401F3L)
#define CO_E_NOTINITIALIZED ((HRESULT)0x800401F0L)
#define DISP_E_BADVARTYPE ((HRESULT)0x80020008L)
#define DISP_E_TYPEMISMATCH ((HRESULT)0x80020005L)
#define DRAGDROP_S_DROP ((HRESULT)0x00040100L)
#define DRAGDROP_S_CANCEL ((HRESULT)0x00040101L)
#define DRAGDROP_S_USEDEFAULTCURSORS ((HRESULT)0x00040102L)
#define DROPEFFECT_NONE 0
#define DROPEFFECT_COPY 1
#define DROPEFFECT_MOVE 2
#define DROPEFFECT_LINK 4

#define __IUnknown_INTERFACE_DEFINED__
#define __IClassFactory_INTERFACE_DEFINED__
#define __IMalloc_INTERFACE_DEFINED__
#define __ISequentialStream_INTERFACE_DEFINED__
#define __IStream_INTERFACE_DEFINED__
#define __IEnumFORMATETC_INTERFACE_DEFINED__
#define __IDataObject_INTERFACE_DEFINED__
#define __IDropSource_INTERFACE_DEFINED__
#define __IDropTarget_INTERFACE_DEFINED__

/* OLE'S RECORDS AND INTERFACES (objidl.h, oleidl.h): data objects,
   drag and drop, streams, COM's allocator */
typedef WORD CLIPFORMAT, *LPCLIPFORMAT;
/* POINTL: windows.h's */
typedef struct tagDVTARGETDEVICE {
    DWORD tdSize;
    WORD tdDriverNameOffset, tdDeviceNameOffset, tdPortNameOffset, tdExtDevmodeOffset;
    BYTE tdData[1];
} DVTARGETDEVICE;
typedef struct tagFORMATETC { CLIPFORMAT cfFormat; DVTARGETDEVICE *ptd; DWORD dwAspect; LONG lindex; DWORD tymed; } FORMATETC, *LPFORMATETC;
typedef struct tagSTATSTG {
    LPOLESTR pwcsName;
    DWORD type;
    ULARGE_INTEGER cbSize;
    FILETIME mtime, ctime, atime;
    DWORD grfMode, grfLocksSupported;
    CLSID clsid;
    DWORD grfStateBits, reserved;
} STATSTG;
#define DVASPECT_CONTENT 1
#define DVASPECT_THUMBNAIL 2
#define DVASPECT_ICON 4
#define DATADIR_GET 1
#define DATADIR_SET 2
#define STGM_READ 0x00000000L
#define STGM_WRITE 0x00000001L
#define STGM_READWRITE 0x00000002L
#define STGM_SHARE_EXCLUSIVE 0x00000010L
#define STGM_CREATE 0x00001000L
#define STATFLAG_DEFAULT 0
#define STATFLAG_NONAME 1
#define STGTY_STREAM 2
#define OLE_E_ADVISENOTSUPPORTED ((HRESULT)0x80040003L)
#define DV_E_FORMATETC ((HRESULT)0x80040064L)
#define DV_E_TYMED ((HRESULT)0x80040069L)
#define DATA_E_FORMATETC DV_E_FORMATETC
#define DRAGDROP_E_NOTREGISTERED ((HRESULT)0x80040100L)
#define DRAGDROP_E_ALREADYREGISTERED ((HRESULT)0x80040101L)
#define DROPEFFECT_SCROLL 0x80000000
#define MK_ALT 0x20
static const IID IID_IMalloc __attribute__((unused)) = {0x00000002, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
static const IID IID_IStream __attribute__((unused)) = {0x0000000c, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
static const IID IID_ISequentialStream __attribute__((unused)) = {0x0c733a30, 0x2a1c, 0x11ce, {0xad, 0xe5, 0x00, 0xaa, 0x00, 0x44, 0x77, 0x3d}};
static const IID IID_IEnumFORMATETC __attribute__((unused)) = {0x00000103, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
static const IID IID_IDataObject __attribute__((unused)) = {0x0000010e, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
static const IID IID_IDropSource __attribute__((unused)) = {0x00000121, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
static const IID IID_IPersist __attribute__((unused)) = {0x0000010c, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
static const IID IID_IPersistFile __attribute__((unused)) = {0x0000010b, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
static const IID IID_IDropTarget __attribute__((unused)) = {0x00000122, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
/* the interfaces: C (lpVtbl, base methods repeated) and C++ */
typedef struct IAdviseSink IAdviseSink;
typedef struct IDataObject IDataObject;
typedef struct IDropSource IDropSource;
typedef struct IDropTarget IDropTarget;
typedef struct IEnumFORMATETC IEnumFORMATETC;
typedef struct IEnumSTATDATA IEnumSTATDATA;
typedef struct IMalloc IMalloc;
typedef struct IPersist IPersist;
typedef struct IPersistFile IPersistFile;
typedef struct ISequentialStream ISequentialStream;
typedef struct IStream IStream;
#undef INTERFACE
#define INTERFACE IMalloc
DECLARE_INTERFACE_(IMalloc, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD_(void *, Alloc)(THIS_ SIZE_T cb) PURE;
    STDMETHOD_(void *, Realloc)(THIS_ void *pv, SIZE_T cb) PURE;
    STDMETHOD_(void, Free)(THIS_ void *pv) PURE;
    STDMETHOD_(SIZE_T, GetSize)(THIS_ void *pv) PURE;
    STDMETHOD_(int, DidAlloc)(THIS_ void *pv) PURE;
    STDMETHOD_(void, HeapMinimize)(THIS) PURE;
};
#undef INTERFACE
#define INTERFACE ISequentialStream
DECLARE_INTERFACE_(ISequentialStream, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(Read)(THIS_ void *pv, ULONG cb, ULONG *pcbRead) PURE;
    STDMETHOD(Write)(THIS_ const void *pv, ULONG cb, ULONG *pcbWritten) PURE;
};
#undef INTERFACE
#define INTERFACE IStream
DECLARE_INTERFACE_(IStream, ISequentialStream) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
    STDMETHOD(Read)(THIS_ void *pv, ULONG cb, ULONG *pcbRead) PURE;
    STDMETHOD(Write)(THIS_ const void *pv, ULONG cb, ULONG *pcbWritten) PURE;
#endif
    STDMETHOD(Seek)(THIS_ LARGE_INTEGER move, DWORD origin, ULARGE_INTEGER *pos) PURE;
    STDMETHOD(SetSize)(THIS_ ULARGE_INTEGER size) PURE;
    STDMETHOD(CopyTo)(THIS_ IStream *to, ULARGE_INTEGER cb, ULARGE_INTEGER *read, ULARGE_INTEGER *written) PURE;
    STDMETHOD(Commit)(THIS_ DWORD flags) PURE;
    STDMETHOD(Revert)(THIS) PURE;
    STDMETHOD(LockRegion)(THIS_ ULARGE_INTEGER offset, ULARGE_INTEGER cb, DWORD type) PURE;
    STDMETHOD(UnlockRegion)(THIS_ ULARGE_INTEGER offset, ULARGE_INTEGER cb, DWORD type) PURE;
    STDMETHOD(Stat)(THIS_ STATSTG *stat, DWORD flags) PURE;
    STDMETHOD(Clone)(THIS_ IStream **out) PURE;
};
#undef INTERFACE
#define INTERFACE IEnumFORMATETC
DECLARE_INTERFACE_(IEnumFORMATETC, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(Next)(THIS_ ULONG celt, FORMATETC *rgelt, ULONG *fetched) PURE;
    STDMETHOD(Skip)(THIS_ ULONG celt) PURE;
    STDMETHOD(Reset)(THIS) PURE;
    STDMETHOD(Clone)(THIS_ IEnumFORMATETC **out) PURE;
};
#undef INTERFACE
#define INTERFACE IDataObject
DECLARE_INTERFACE_(IDataObject, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(GetData)(THIS_ FORMATETC *fmt, STGMEDIUM *medium) PURE;
    STDMETHOD(GetDataHere)(THIS_ FORMATETC *fmt, STGMEDIUM *medium) PURE;
    STDMETHOD(QueryGetData)(THIS_ FORMATETC *fmt) PURE;
    STDMETHOD(GetCanonicalFormatEtc)(THIS_ FORMATETC *in, FORMATETC *out) PURE;
    STDMETHOD(SetData)(THIS_ FORMATETC *fmt, STGMEDIUM *medium, BOOL release) PURE;
    STDMETHOD(EnumFormatEtc)(THIS_ DWORD direction, IEnumFORMATETC **out) PURE;
    STDMETHOD(DAdvise)(THIS_ FORMATETC *fmt, DWORD advf, IAdviseSink *sink, DWORD *connection) PURE;
    STDMETHOD(DUnadvise)(THIS_ DWORD connection) PURE;
    STDMETHOD(EnumDAdvise)(THIS_ IEnumSTATDATA **out) PURE;
};
#undef INTERFACE
#define INTERFACE IDropSource
DECLARE_INTERFACE_(IDropSource, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(QueryContinueDrag)(THIS_ BOOL escape, DWORD keys) PURE;
    STDMETHOD(GiveFeedback)(THIS_ DWORD effect) PURE;
};
#undef INTERFACE
#define INTERFACE IDropTarget
DECLARE_INTERFACE_(IDropTarget, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(DragEnter)(THIS_ IDataObject *data, DWORD keys, POINTL pt, DWORD *effect) PURE;
    STDMETHOD(DragOver)(THIS_ DWORD keys, POINTL pt, DWORD *effect) PURE;
    STDMETHOD(DragLeave)(THIS) PURE;
    STDMETHOD(Drop)(THIS_ IDataObject *data, DWORD keys, POINTL pt, DWORD *effect) PURE;
};
#undef INTERFACE
#define INTERFACE IPersist
DECLARE_INTERFACE_(IPersist, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(GetClassID)(THIS_ CLSID *clsid) PURE;
};
#undef INTERFACE
#define INTERFACE IPersistFile
DECLARE_INTERFACE_(IPersistFile, IPersist) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
    STDMETHOD(GetClassID)(THIS_ CLSID *clsid) PURE;
#endif
    STDMETHOD(IsDirty)(THIS) PURE;
    STDMETHOD(Load)(THIS_ LPCOLESTR name, DWORD mode) PURE;
    STDMETHOD(Save)(THIS_ LPCOLESTR name, BOOL remember) PURE;
    STDMETHOD(SaveCompleted)(THIS_ LPCOLESTR name) PURE;
    STDMETHOD(GetCurFile)(THIS_ LPOLESTR *name) PURE;
};
typedef IMalloc *LPMALLOC;
typedef IStream *LPSTREAM;
typedef IDataObject *LPDATAOBJECT;
typedef IDropSource *LPDROPSOURCE;
typedef IDropTarget *LPDROPTARGET;
typedef IEnumFORMATETC *LPENUMFORMATETC;
#ifdef __cplusplus
typedef struct IAdviseSink *LPADVISESINK;
typedef struct IEnumSTATDATA *LPENUMSTATDATA;
#else
typedef void *LPADVISESINK, *LPENUMSTATDATA;
#endif
#define DV_E_DVASPECT ((HRESULT)0x8004006BL)
#define DV_E_LINDEX ((HRESULT)0x80040068L)
#define NOERROR 0

/* COM'S START, CLASSES, MEMORY */
typedef enum tagCOINIT { COINIT_APARTMENTTHREADED = 0x2, COINIT_MULTITHREADED = 0x0, COINIT_DISABLE_OLE1DDE = 0x4, COINIT_SPEED_OVER_MEMORY = 0x8 } COINIT;
typedef enum tagCLSCTX { CLSCTX_INPROC_SERVER = 0x1, CLSCTX_INPROC_HANDLER = 0x2, CLSCTX_LOCAL_SERVER = 0x4, CLSCTX_REMOTE_SERVER = 0x10 } CLSCTX;
#define CLSCTX_INPROC (CLSCTX_INPROC_SERVER | CLSCTX_INPROC_HANDLER)
#define CLSCTX_ALL (CLSCTX_INPROC_SERVER | CLSCTX_INPROC_HANDLER | CLSCTX_LOCAL_SERVER | CLSCTX_REMOTE_SERVER)
#define CLSCTX_SERVER (CLSCTX_INPROC_SERVER | CLSCTX_LOCAL_SERVER | CLSCTX_REMOTE_SERVER)

/* OLE.ZDL's functions, in its table's order (apps/zdos/win32/ole_api.zig) */
HRESULT WINAPI CoInitialize(LPVOID);
HRESULT WINAPI CoInitializeEx(LPVOID, DWORD);
HRESULT WINAPI CoInitializeSecurity(PSECURITY_DESCRIPTOR, LONG, void *, void *, DWORD, DWORD, void *, DWORD, void *);
#define RPC_C_AUTHN_LEVEL_DEFAULT 0
#define RPC_C_AUTHN_LEVEL_NONE 1
#define RPC_C_IMP_LEVEL_DEFAULT 0
#define RPC_C_IMP_LEVEL_IDENTIFY 2
#define RPC_C_IMP_LEVEL_IMPERSONATE 3
#define EOAC_NONE 0
void WINAPI CoUninitialize(void);
HRESULT WINAPI CoCreateInstance(REFCLSID, LPUNKNOWN, DWORD, REFIID, LPVOID *);
HRESULT WINAPI CoGetClassObject(REFCLSID, DWORD, LPVOID, REFIID, LPVOID *);
HRESULT WINAPI CoCreateGuid(GUID *);
LPVOID WINAPI CoTaskMemAlloc(SIZE_T);
#define MEMCTX_TASK 1
HRESULT WINAPI CoGetMalloc(DWORD, IMalloc **);
/* ProgIDs from the registry; a malloc spy is kept, never called;
   the free-threaded marshaler is an IUnknown (one apartment) */
typedef struct IMallocSpy IMallocSpy, *LPMALLOCSPY;
HRESULT WINAPI ProgIDFromCLSID(REFCLSID, LPOLESTR *);
HRESULT WINAPI CoRegisterMallocSpy(LPMALLOCSPY);
HRESULT WINAPI CoRevokeMallocSpy(void);
HRESULT WINAPI CoCreateFreeThreadedMarshaler(LPUNKNOWN, LPUNKNOWN *);
LPVOID WINAPI CoTaskMemRealloc(LPVOID, SIZE_T);
void WINAPI CoTaskMemFree(LPVOID);
HRESULT WINAPI CLSIDFromString(LPCOLESTR, LPCLSID);
HRESULT WINAPI CLSIDFromProgID(LPCOLESTR, LPCLSID);
HRESULT WINAPI CLSIDFromProgIDEx(LPCOLESTR, LPCLSID);
HRESULT WINAPI ProgIDFromCLSID(REFCLSID, LPOLESTR *);
HRESULT WINAPI IIDFromString(LPCOLESTR, LPIID);
HRESULT WINAPI StringFromCLSID(REFCLSID, LPOLESTR *);
HRESULT WINAPI StringFromIID(REFIID, LPOLESTR *);
int WINAPI StringFromGUID2(REFGUID, LPOLESTR, int);
HRESULT WINAPI OleInitialize(LPVOID);
void WINAPI OleUninitialize(void);
HRESULT WINAPI RegisterDragDrop(HWND, LPVOID);
HRESULT WINAPI RevokeDragDrop(HWND);
HRESULT WINAPI DoDragDrop(LPVOID, LPVOID, DWORD, LPDWORD);
void WINAPI ReleaseStgMedium(LPSTGMEDIUM);
HRESULT WINAPI PropVariantClear(PROPVARIANT *);
HRESULT WINAPI PropVariantCopy(PROPVARIANT *, const PROPVARIANT *);
BSTR WINAPI SysAllocString(const OLECHAR *);
BSTR WINAPI SysAllocStringLen(const OLECHAR *, UINT);
BSTR WINAPI SysAllocStringByteLen(LPCSTR, UINT);
INT WINAPI SysReAllocString(BSTR *, const OLECHAR *);
INT WINAPI SysReAllocStringLen(BSTR *, const OLECHAR *, UINT);
void WINAPI SysFreeString(BSTR);
UINT WINAPI SysStringLen(BSTR);
UINT WINAPI SysStringByteLen(BSTR);
void WINAPI VariantInit(VARIANTARG *);
HRESULT WINAPI VariantClear(VARIANTARG *);
HRESULT WINAPI VariantCopy(VARIANTARG *, const VARIANTARG *);

#ifdef __cplusplus
}
#endif
/* C++: an interface's IID by its type (zdos_iid<I>, ZDOS_IID beside
   each interface's IID): __uuidof(I) of a type, IID_PPV_ARGS(&p) */
#if defined(__cplusplus) && !defined(RC_INVOKED)
extern "C++" {
template <class I> struct zdos_iid;
#define ZDOS_IID(I, iid) \
    template <> struct zdos_iid<I> { static const IID &get() { return iid; } };
template <class I> inline const IID &zdos_iid_of(I **) { return zdos_iid<I>::get(); }
#ifndef __uuidof
#define __uuidof(I) (zdos_iid<I>::get())
#endif
#define IID_PPV_ARGS(pp) zdos_iid_of(pp), reinterpret_cast<void **>(pp)
ZDOS_IID(IUnknown, IID_IUnknown)
ZDOS_IID(IClassFactory, IID_IClassFactory)
}
#endif
#define IFACEMETHOD(m) STDMETHOD(m)
#define IFACEMETHOD_(t, m) STDMETHOD_(t, m)
#define IFACEMETHODIMP STDMETHODIMP
#define IFACEMETHODIMP_(t) STDMETHODIMP_(t)


#endif
