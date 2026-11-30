/* <oleauto.h>: OLE Automation (OLEAUT.ZDL): IDispatch, safe arrays,
 * variants changed (strings as en-US; DECIMAL not converted), dates,
 * error info, active objects; type libraries (MSFT .tlb files and
 * TYPELIB resources) for identity, names and registering, their
 * members and Invoke not read (E_NOTIMPL). */
#pragma once
#pragma GCC system_header
#include "objbase.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct IDispatch IDispatch;
typedef struct ITypeInfo ITypeInfo;
typedef struct ITypeLib ITypeLib;
typedef struct IErrorInfo IErrorInfo;
typedef struct ICreateErrorInfo ICreateErrorInfo;
typedef struct ISupportErrorInfo ISupportErrorInfo;
typedef IDispatch *LPDISPATCH;
typedef ITypeInfo *LPTYPEINFO;
typedef ITypeLib *LPTYPELIB;
typedef IErrorInfo *LPERRORINFO;
typedef ICreateErrorInfo *LPCREATEERRORINFO;
typedef ISupportErrorInfo *LPSUPPORTERRORINFO;
typedef LONG DISPID;
typedef DISPID MEMBERID;
typedef DWORD HREFTYPE;

static const IID IID_IDispatch __attribute__((unused)) = {0x00020400, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
static const IID IID_ITypeInfo __attribute__((unused)) = {0x00020401, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
static const IID IID_ITypeLib __attribute__((unused)) = {0x00020402, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
static const IID IID_IErrorInfo __attribute__((unused)) = {0x1CF2B120, 0x547D, 0x101B, {0x8E, 0x65, 0x08, 0x00, 0x2B, 0x2B, 0xD1, 0x19}};
static const IID IID_ICreateErrorInfo __attribute__((unused)) = {0x22F03340, 0x547D, 0x101B, {0x8E, 0x65, 0x08, 0x00, 0x2B, 0x2B, 0xD1, 0x19}};
static const IID IID_ISupportErrorInfo __attribute__((unused)) = {0xDF0B3D60, 0x548F, 0x101B, {0x8E, 0x65, 0x08, 0x00, 0x2B, 0x2B, 0xD1, 0x19}};

/* SAFE ARRAYS: bounds kept right-most first */
typedef struct tagSAFEARRAYBOUND { ULONG cElements; LONG lLbound; } SAFEARRAYBOUND, *LPSAFEARRAYBOUND;
struct tagSAFEARRAY { USHORT cDims; USHORT fFeatures; ULONG cbElements; ULONG cLocks; PVOID pvData; SAFEARRAYBOUND rgsabound[1]; };
typedef SAFEARRAY *LPSAFEARRAY;
#define FADF_AUTO 0x0001
#define FADF_STATIC 0x0002
#define FADF_EMBEDDED 0x0004
#define FADF_FIXEDSIZE 0x0010
#define FADF_RECORD 0x0020
#define FADF_HAVEIID 0x0040
#define FADF_HAVEVARTYPE 0x0080
#define FADF_BSTR 0x0100
#define FADF_UNKNOWN 0x0200
#define FADF_DISPATCH 0x0400
#define FADF_VARIANT 0x0800

/* IDISPATCH */
typedef struct tagDISPPARAMS { VARIANTARG *rgvarg; DISPID *rgdispidNamedArgs; UINT cArgs; UINT cNamedArgs; } DISPPARAMS;
typedef struct tagEXCEPINFO {
    WORD wCode, wReserved;
    BSTR bstrSource, bstrDescription, bstrHelpFile;
    DWORD dwHelpContext;
    PVOID pvReserved;
    HRESULT(STDMETHODCALLTYPE *pfnDeferredFillIn)(struct tagEXCEPINFO *);
    SCODE scode;
} EXCEPINFO, *LPEXCEPINFO;
#define DISPID_UNKNOWN (-1)
#define DISPID_VALUE 0
#define DISPID_PROPERTYPUT (-3)
#define DISPID_NEWENUM (-4)
#define DISPATCH_METHOD 0x1
#define DISPATCH_PROPERTYGET 0x2
#define DISPATCH_PROPERTYPUT 0x4
#define DISPATCH_PROPERTYPUTREF 0x8
#define MEMBERID_NIL DISPID_UNKNOWN

#undef INTERFACE
#define INTERFACE IDispatch
DECLARE_INTERFACE_(IDispatch, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(GetTypeInfoCount)(THIS_ UINT *n) PURE;
    STDMETHOD(GetTypeInfo)(THIS_ UINT i, LCID lcid, ITypeInfo **out) PURE;
    STDMETHOD(GetIDsOfNames)(THIS_ REFIID riid, LPOLESTR *names, UINT n, LCID lcid, DISPID *ids) PURE;
    STDMETHOD(Invoke)(THIS_ DISPID id, REFIID riid, LCID lcid, WORD flags, DISPPARAMS *params, VARIANT *result, EXCEPINFO *excep, UINT *arg_err) PURE;
};
#undef INTERFACE

/* ERROR INFO (OLE.ZDL's: one per program here) */
#define INTERFACE IErrorInfo
DECLARE_INTERFACE_(IErrorInfo, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(GetGUID)(THIS_ GUID *guid) PURE;
    STDMETHOD(GetSource)(THIS_ BSTR *source) PURE;
    STDMETHOD(GetDescription)(THIS_ BSTR *description) PURE;
    STDMETHOD(GetHelpFile)(THIS_ BSTR *file) PURE;
    STDMETHOD(GetHelpContext)(THIS_ DWORD *context) PURE;
};
#undef INTERFACE
#define INTERFACE ICreateErrorInfo
DECLARE_INTERFACE_(ICreateErrorInfo, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(SetGUID)(THIS_ REFGUID guid) PURE;
    STDMETHOD(SetSource)(THIS_ LPOLESTR source) PURE;
    STDMETHOD(SetDescription)(THIS_ LPOLESTR description) PURE;
    STDMETHOD(SetHelpFile)(THIS_ LPOLESTR file) PURE;
    STDMETHOD(SetHelpContext)(THIS_ DWORD context) PURE;
};
#undef INTERFACE
#define INTERFACE ISupportErrorInfo
DECLARE_INTERFACE_(ISupportErrorInfo, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(InterfaceSupportsErrorInfo)(THIS_ REFIID riid) PURE;
};
#undef INTERFACE
HRESULT WINAPI SetErrorInfo(ULONG, IErrorInfo *);
HRESULT WINAPI GetErrorInfo(ULONG, IErrorInfo **);
HRESULT WINAPI CreateErrorInfo(ICreateErrorInfo **);

/* TYPE LIBRARIES */
typedef enum tagSYSKIND { SYS_WIN16 = 0, SYS_WIN32 = 1, SYS_MAC = 2, SYS_WIN64 = 3 } SYSKIND;
typedef enum tagTYPEKIND { TKIND_ENUM = 0, TKIND_RECORD, TKIND_MODULE, TKIND_INTERFACE, TKIND_DISPATCH, TKIND_COCLASS, TKIND_ALIAS, TKIND_UNION, TKIND_MAX } TYPEKIND;
typedef enum tagREGKIND { REGKIND_DEFAULT = 0, REGKIND_REGISTER = 1, REGKIND_NONE = 2 } REGKIND;
typedef struct tagTLIBATTR { GUID guid; LCID lcid; SYSKIND syskind; WORD wMajorVerNum; WORD wMinorVerNum; WORD wLibFlags; } TLIBATTR, *LPTLIBATTR;
typedef struct tagTYPEDESC { union { struct tagTYPEDESC *lptdesc; void *lpadesc; HREFTYPE hreftype; }; VARTYPE vt; } TYPEDESC;
typedef struct tagIDLDESC { ULONG_PTR dwReserved; USHORT wIDLFlags; } IDLDESC;
typedef struct tagTYPEATTR {
    GUID guid;
    LCID lcid;
    DWORD dwReserved;
    MEMBERID memidConstructor, memidDestructor;
    LPOLESTR lpstrSchema;
    ULONG cbSizeInstance;
    TYPEKIND typekind;
    WORD cFuncs, cVars, cImplTypes, cbSizeVft, cbAlignment, wTypeFlags, wMajorVerNum, wMinorVerNum;
    TYPEDESC tdescAlias;
    IDLDESC idldescType;
} TYPEATTR, *LPTYPEATTR;
#define TYPEFLAG_FAPPOBJECT 0x01
#define TYPEFLAG_FCANCREATE 0x02
#define TYPEFLAG_FDUAL 0x40
#define TYPEFLAG_FOLEAUTOMATION 0x100
#define TYPE_E_ELEMENTNOTFOUND ((HRESULT)0x8002802BL)
#define TYPE_E_CANTLOADLIBRARY ((HRESULT)0x80029C4AL)
#define TYPE_E_LIBNOTREGISTERED ((HRESULT)0x8002801DL)
#define TYPE_E_UNSUPFORMAT ((HRESULT)0x80028019L)
#define TYPE_E_REGISTRYACCESS ((HRESULT)0x8002801CL)
#define DISP_E_OVERFLOW ((HRESULT)0x8002000AL)
#define DISP_E_BADINDEX ((HRESULT)0x8002000BL)
#define DISP_E_ARRAYISLOCKED ((HRESULT)0x8002000DL)
#define DISP_E_UNKNOWNNAME ((HRESULT)0x80020006L)
#define DISP_E_MEMBERNOTFOUND ((HRESULT)0x80020003L)
#define DISP_E_EXCEPTION ((HRESULT)0x80020009L)
#define DISP_E_PARAMNOTFOUND ((HRESULT)0x80020004L)
#define DISP_E_BADPARAMCOUNT ((HRESULT)0x8002000EL)

#define INTERFACE ITypeInfo
DECLARE_INTERFACE_(ITypeInfo, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(GetTypeAttr)(THIS_ TYPEATTR **attr) PURE;
    STDMETHOD(GetTypeComp)(THIS_ void **out) PURE;
    STDMETHOD(GetFuncDesc)(THIS_ UINT i, void **out) PURE;
    STDMETHOD(GetVarDesc)(THIS_ UINT i, void **out) PURE;
    STDMETHOD(GetNames)(THIS_ MEMBERID id, BSTR *names, UINT max, UINT *n) PURE;
    STDMETHOD(GetRefTypeOfImplType)(THIS_ UINT i, HREFTYPE *ref) PURE;
    STDMETHOD(GetImplTypeFlags)(THIS_ UINT i, INT *flags) PURE;
    STDMETHOD(GetIDsOfNames)(THIS_ LPOLESTR *names, UINT n, MEMBERID *ids) PURE;
    STDMETHOD(Invoke)(THIS_ PVOID obj, MEMBERID id, WORD flags, DISPPARAMS *params, VARIANT *result, EXCEPINFO *excep, UINT *arg_err) PURE;
    STDMETHOD(GetDocumentation)(THIS_ MEMBERID id, BSTR *name, BSTR *doc, DWORD *context, BSTR *help_file) PURE;
    STDMETHOD(GetDllEntry)(THIS_ MEMBERID id, int kind, BSTR *dll, BSTR *name, WORD *ordinal) PURE;
    STDMETHOD(GetRefTypeInfo)(THIS_ HREFTYPE ref, ITypeInfo **out) PURE;
    STDMETHOD(AddressOfMember)(THIS_ MEMBERID id, int kind, PVOID *out) PURE;
    STDMETHOD(CreateInstance)(THIS_ IUnknown *outer, REFIID riid, PVOID *out) PURE;
    STDMETHOD(GetMops)(THIS_ MEMBERID id, BSTR *mops) PURE;
    STDMETHOD(GetContainingTypeLib)(THIS_ ITypeLib **lib, UINT *index) PURE;
    STDMETHOD_(void, ReleaseTypeAttr)(THIS_ TYPEATTR *attr) PURE;
    STDMETHOD_(void, ReleaseFuncDesc)(THIS_ void *desc) PURE;
    STDMETHOD_(void, ReleaseVarDesc)(THIS_ void *desc) PURE;
};
#undef INTERFACE
#define INTERFACE ITypeLib
DECLARE_INTERFACE_(ITypeLib, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD_(UINT, GetTypeInfoCount)(THIS) PURE;
    STDMETHOD(GetTypeInfo)(THIS_ UINT i, ITypeInfo **out) PURE;
    STDMETHOD(GetTypeInfoType)(THIS_ UINT i, TYPEKIND *kind) PURE;
    STDMETHOD(GetTypeInfoOfGuid)(THIS_ REFGUID guid, ITypeInfo **out) PURE;
    STDMETHOD(GetLibAttr)(THIS_ TLIBATTR **attr) PURE;
    STDMETHOD(GetTypeComp)(THIS_ void **out) PURE;
    STDMETHOD(GetDocumentation)(THIS_ INT i, BSTR *name, BSTR *doc, DWORD *context, BSTR *help_file) PURE;
    STDMETHOD(IsName)(THIS_ LPOLESTR name, ULONG hash, BOOL *found) PURE;
    STDMETHOD(FindName)(THIS_ LPOLESTR name, ULONG hash, ITypeInfo **infos, MEMBERID *ids, USHORT *found) PURE;
    STDMETHOD_(void, ReleaseTLibAttr)(THIS_ TLIBATTR *attr) PURE;
};
#undef INTERFACE

/* VARIANTS CHANGED */
#define VARIANT_NOVALUEPROP 0x01
#define VARIANT_ALPHABOOL 0x02
#define VARIANT_NOUSEROVERRIDE 0x04
#define VARIANT_LOCALBOOL 0x10
#define VAR_DATEVALUEONLY 0x02
#define VAR_TIMEVALUEONLY 0x01
#define VARCMP_LT 0
#define VARCMP_EQ 1
#define VARCMP_GT 2
#define VARCMP_NULL 3
#define ACTIVEOBJECT_STRONG 0
#define ACTIVEOBJECT_WEAK 1

/* OLEAUT.ZDL's functions added (apps/zdos/win32/oleaut_api.zig) */
HRESULT WINAPI VariantCopyInd(VARIANT *, const VARIANTARG *);
HRESULT WINAPI VariantChangeType(VARIANTARG *, const VARIANTARG *, USHORT, VARTYPE);
HRESULT WINAPI VariantChangeTypeEx(VARIANTARG *, const VARIANTARG *, LCID, USHORT, VARTYPE);
INT WINAPI VariantTimeToSystemTime(DOUBLE, LPSYSTEMTIME);
INT WINAPI SystemTimeToVariantTime(LPSYSTEMTIME, DOUBLE *);
INT WINAPI DosDateTimeToVariantTime(USHORT, USHORT, DOUBLE *);
INT WINAPI VariantTimeToDosDateTime(DOUBLE, USHORT *, USHORT *);
HRESULT WINAPI VarI4FromStr(LPCOLESTR, LCID, ULONG, LONG *);
HRESULT WINAPI VarR8FromStr(LPCOLESTR, LCID, ULONG, DOUBLE *);
HRESULT WINAPI VarBoolFromStr(LPCOLESTR, LCID, ULONG, VARIANT_BOOL *);
HRESULT WINAPI VarCyFromStr(LPCOLESTR, LCID, ULONG, CY *);
HRESULT WINAPI VarDateFromStr(LPCOLESTR, LCID, ULONG, DATE *);
HRESULT WINAPI VarBstrFromBool(VARIANT_BOOL, LCID, ULONG, BSTR *);
HRESULT WINAPI VarBstrFromCy(CY, LCID, ULONG, BSTR *);
HRESULT WINAPI VarBstrFromDate(DATE, LCID, ULONG, BSTR *);
HRESULT WINAPI VarBstrFromR8(DOUBLE, LCID, ULONG, BSTR *);
HRESULT WINAPI VarBstrFromI4(LONG, LCID, ULONG, BSTR *);
HRESULT WINAPI VarBstrCmp(BSTR, BSTR, LCID, ULONG);
HRESULT WINAPI VarBstrCat(BSTR, BSTR, BSTR *);
HRESULT WINAPI VarNeg(LPVARIANT, LPVARIANT);
HRESULT WINAPI VarNot(LPVARIANT, LPVARIANT);
HRESULT WINAPI DispGetIDsOfNames(ITypeInfo *, OLECHAR **, UINT, DISPID *);
HRESULT WINAPI DispInvoke(void *, ITypeInfo *, DISPID, WORD, DISPPARAMS *, VARIANT *, EXCEPINFO *, UINT *);
HRESULT WINAPI RegisterActiveObject(IUnknown *, REFCLSID, DWORD, DWORD *);
HRESULT WINAPI RevokeActiveObject(DWORD, void *);
HRESULT WINAPI GetActiveObject(REFCLSID, void *, IUnknown **);
HRESULT WINAPI OleCreatePropertyFrame(HWND, UINT, UINT, LPCOLESTR, ULONG, IUnknown **, ULONG, CLSID *, LCID, DWORD, LPVOID);
HRESULT WINAPI SafeArrayAllocDescriptor(UINT, SAFEARRAY **);
HRESULT WINAPI SafeArrayAllocDescriptorEx(VARTYPE, UINT, SAFEARRAY **);
HRESULT WINAPI SafeArrayAllocData(SAFEARRAY *);
SAFEARRAY *WINAPI SafeArrayCreate(VARTYPE, UINT, SAFEARRAYBOUND *);
SAFEARRAY *WINAPI SafeArrayCreateEx(VARTYPE, UINT, SAFEARRAYBOUND *, PVOID);
SAFEARRAY *WINAPI SafeArrayCreateVector(VARTYPE, LONG, ULONG);
SAFEARRAY *WINAPI SafeArrayCreateVectorEx(VARTYPE, LONG, ULONG, PVOID);
HRESULT WINAPI SafeArrayDestroyData(SAFEARRAY *);
HRESULT WINAPI SafeArrayDestroyDescriptor(SAFEARRAY *);
HRESULT WINAPI SafeArrayDestroy(SAFEARRAY *);
UINT WINAPI SafeArrayGetDim(SAFEARRAY *);
UINT WINAPI SafeArrayGetElemsize(SAFEARRAY *);
HRESULT WINAPI SafeArrayGetLBound(SAFEARRAY *, UINT, LONG *);
HRESULT WINAPI SafeArrayGetUBound(SAFEARRAY *, UINT, LONG *);
HRESULT WINAPI SafeArrayLock(SAFEARRAY *);
HRESULT WINAPI SafeArrayUnlock(SAFEARRAY *);
HRESULT WINAPI SafeArrayAccessData(SAFEARRAY *, void **);
HRESULT WINAPI SafeArrayUnaccessData(SAFEARRAY *);
HRESULT WINAPI SafeArrayPtrOfIndex(SAFEARRAY *, LONG *, void **);
HRESULT WINAPI SafeArrayGetElement(SAFEARRAY *, LONG *, void *);
HRESULT WINAPI SafeArrayPutElement(SAFEARRAY *, LONG *, void *);
HRESULT WINAPI SafeArrayCopyData(SAFEARRAY *, SAFEARRAY *);
HRESULT WINAPI SafeArrayCopy(SAFEARRAY *, SAFEARRAY **);
HRESULT WINAPI SafeArrayRedim(SAFEARRAY *, SAFEARRAYBOUND *);
HRESULT WINAPI SafeArrayGetVartype(SAFEARRAY *, VARTYPE *);
HRESULT WINAPI SafeArraySetIID(SAFEARRAY *, REFGUID);
HRESULT WINAPI SafeArrayGetIID(SAFEARRAY *, GUID *);
HRESULT WINAPI LoadTypeLibEx(LPCOLESTR, REGKIND, ITypeLib **);
HRESULT WINAPI LoadTypeLib(LPCOLESTR, ITypeLib **);
HRESULT WINAPI LoadRegTypeLib(REFGUID, WORD, WORD, LCID, ITypeLib **);
HRESULT WINAPI RegisterTypeLib(ITypeLib *, LPCOLESTR, LPCOLESTR);
HRESULT WINAPI UnRegisterTypeLib(REFGUID, WORD, WORD, LCID, SYSKIND);
HRESULT WINAPI QueryPathOfRegTypeLib(REFGUID, USHORT, USHORT, LCID, BSTR *);

#define V_VT(v) ((v)->vt)
#define V_UNION(v, m) ((v)->m)
#define V_I2(v) ((v)->iVal)
#define V_I4(v) ((v)->lVal)
#define V_I8(v) ((v)->llVal)
#define V_UI1(v) ((v)->bVal)
#define V_UI4(v) ((v)->ulVal)
#define V_R8(v) ((v)->dblVal)
#define V_R4(v) ((v)->fltVal)
#define V_CY(v) ((v)->cyVal)
#define V_DATE(v) ((v)->date)
#define V_BOOL(v) ((v)->boolVal)
#define V_BSTR(v) ((v)->bstrVal)
#define V_UNKNOWN(v) ((v)->punkVal)
#define V_DISPATCH(v) ((IDispatch *)(v)->punkVal)
#define V_ERROR(v) ((v)->scode)
#define V_ISBYREF(v) ((v)->vt & VT_BYREF)
#define V_ISARRAY(v) ((v)->vt & VT_ARRAY)
#define V_ARRAY(v) (*(SAFEARRAY **)&(v)->byref)


/* currency (CY: ten-thousandths) */
HRESULT WINAPI VarCyFromR8(DOUBLE, CY *);
HRESULT WINAPI VarCyFromI4(LONG, CY *);
HRESULT WINAPI VarR8FromCy(CY, DOUBLE *);
HRESULT WINAPI VarI4FromCy(CY, LONG *);

#ifdef __cplusplus
}
extern "C++" {
ZDOS_IID(IDispatch, IID_IDispatch)
ZDOS_IID(ITypeInfo, IID_ITypeInfo)
ZDOS_IID(ITypeLib, IID_ITypeLib)
ZDOS_IID(IErrorInfo, IID_IErrorInfo)
ZDOS_IID(ICreateErrorInfo, IID_ICreateErrorInfo)
ZDOS_IID(ISupportErrorInfo, IID_ISupportErrorInfo)
}
#endif
