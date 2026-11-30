/* OLE: OLE.ZDL and OLEAUT.ZDL as programs use them. COM's start and
   classes, the task allocator, streams, compound files (a document's),
   the Running Object Table and monikers, marshaling, the clipboard as
   data objects, error info, Windows Runtime strings; VARIANTs and
   SAFEARRAYs as automation passes them */
#include <windows.h>
#include <ole2.h>
#include <objidl.h>
#include <oleauto.h>
#include <winstring.h>
#include <roapi.h>
#include "wt.h"
#include "zdos.h"

ZDOS_PROGRAM_FLAGS(0); /* a text program */

static const CLSID clsid_test = {0x5A3D0E11, 0x2D0F, 0x4C2A, {0x9E, 0x10, 0x5A, 0x1D, 0x05, 0x00, 0x00, 0x42}};

/* AN OBJECT: IUnknown only, counted; its class factory */
typedef struct {
    const struct IUnknownVtbl *lpVtbl;
    LONG refs;
} Obj;

static HRESULT WINAPI objQuery(IUnknown *t, REFIID r, void **out) {
    if (IsEqualGUID(r, &IID_IUnknown)) {
        *out = t;
        t->lpVtbl->AddRef(t);
        return S_OK;
    }
    *out = NULL;
    return E_NOINTERFACE;
}
static ULONG WINAPI objAddRef(IUnknown *t) { return ++((Obj *)t)->refs; }
static ULONG WINAPI objRelease(IUnknown *t) { return --((Obj *)t)->refs; }
static const struct IUnknownVtbl obj_vtbl = {objQuery, objAddRef, objRelease};
static Obj obj = {&obj_vtbl, 1};

typedef struct {
    HRESULT(WINAPI *QueryInterface)(void *, REFIID, void **);
    ULONG(WINAPI *AddRef)(void *);
    ULONG(WINAPI *Release)(void *);
    HRESULT(WINAPI *CreateInstance)(void *, IUnknown *, REFIID, void **);
    HRESULT(WINAPI *LockServer)(void *, BOOL);
} FactoryVtbl;
typedef struct {
    const FactoryVtbl *lpVtbl;
    LONG refs;
} Factory;
static int made;

static HRESULT WINAPI fQuery(void *t, REFIID r, void **out) {
    if (IsEqualGUID(r, &IID_IUnknown) || IsEqualGUID(r, &IID_IClassFactory)) {
        *out = t;
        ((Factory *)t)->refs++;
        return S_OK;
    }
    *out = NULL;
    return E_NOINTERFACE;
}
static ULONG WINAPI fAddRef(void *t) { return ++((Factory *)t)->refs; }
static ULONG WINAPI fRelease(void *t) { return --((Factory *)t)->refs; }
static HRESULT WINAPI fCreate(void *t, IUnknown *outer, REFIID r, void **out) {
    (void)t;
    if (outer)
        return CLASS_E_NOAGGREGATION;
    made++;
    return objQuery((IUnknown *)&obj, r, out);
}
static HRESULT WINAPI fLock(void *t, BOOL l) {
    (void)t, (void)l;
    return S_OK;
}
static const FactoryVtbl factory_vtbl = {fQuery, fAddRef, fRelease, fCreate, fLock};
static Factory factory = {&factory_vtbl, 1};

static int bstrIs(BSTR b, const WCHAR *want) { return b && wcscmp(b, want) == 0; }

/* COM'S START, GUIDS, THE TASK ALLOCATOR */
static const char *start(void) {
    CHECK(CoInitializeEx(NULL, COINIT_APARTMENTTHREADED) == S_FALSE, "CoInitializeEx again: S_FALSE");
    CoUninitialize();
    GUID a, b;
    CHECK(CoCreateGuid(&a) == S_OK && CoCreateGuid(&b) == S_OK && !IsEqualGUID(&a, &b), "CoCreateGuid");
    WCHAR s[40];
    CHECK(StringFromGUID2(&a, s, 40) == 39 && s[0] == L'{' && s[15] == L'4', "a version 4 GUID");
    IMalloc *mal = NULL;
    CHECK(CoGetMalloc(1, &mal) == S_OK && mal, "CoGetMalloc");
    void *p = mal->lpVtbl->Alloc(mal, 100);
    CHECK(p && mal->lpVtbl->GetSize(mal, p) >= 100, "IMalloc::Alloc");
    mal->lpVtbl->Free(mal, p);
    char *q = CoTaskMemAlloc(8);
    CHECK(q != NULL, "CoTaskMemAlloc");
    q = CoTaskMemRealloc(q, 64);
    CHECK(q != NULL, "CoTaskMemRealloc");
    CoTaskMemFree(q);
    CHECK(CoInitializeSecurity(NULL, -1, NULL, NULL, RPC_C_AUTHN_LEVEL_DEFAULT, RPC_C_IMP_LEVEL_IDENTIFY, NULL, EOAC_NONE, NULL) == S_OK,
          "CoInitializeSecurity");
    return NULL;
}

/* CLASSES: one registered and made, revoked; marshaling in a stream */
static const char *classes(void) {
    DWORD cookie = 0;
    HRESULT hr = CoRegisterClassObject(&clsid_test, (IUnknown *)&factory, CLSCTX_INPROC_SERVER, REGCLS_MULTIPLEUSE, &cookie);
    CHECK(hr == S_OK, "CoRegisterClassObject 0x%08lX", hr);
    IUnknown *p = NULL;
    hr = CoCreateInstance(&clsid_test, NULL, CLSCTX_INPROC_SERVER, &IID_IUnknown, (void **)&p);
    CHECK(hr == S_OK && p == (IUnknown *)&obj && made == 1, "CoCreateInstance 0x%08lX", hr);
    p->lpVtbl->Release(p);
    CHECK(CoRevokeClassObject(cookie) == S_OK, "CoRevokeClassObject");
    hr = CoCreateInstance(&clsid_test, NULL, CLSCTX_INPROC_SERVER, &IID_IUnknown, (void **)&p);
    CHECK(hr == REGDB_E_CLASSNOTREG, "a revoked class 0x%08lX", hr);
    CHECK(factory.refs == 1, "the factory's references given back: %ld", factory.refs);
    CLSID none = {0x12345678, 0x1234, 0x1234, {1, 2, 3, 4, 5, 6, 7, 8}};
    LPOLESTR prog = NULL;
    CHECK(ProgIDFromCLSID(&none, &prog) == REGDB_E_CLASSNOTREG, "ProgIDFromCLSID of no class");
    IUnknown *ftm = NULL;
    CHECK(CoCreateFreeThreadedMarshaler(NULL, &ftm) == S_OK && ftm && ftm->lpVtbl->Release(ftm) == 0,
          "CoCreateFreeThreadedMarshaler");
    IStream *s = NULL;
    hr = CoMarshalInterThreadInterfaceInStream(&IID_IUnknown, (IUnknown *)&obj, &s);
    CHECK(hr == S_OK && s, "CoMarshalInterThreadInterfaceInStream 0x%08lX", hr);
    hr = CoGetInterfaceAndReleaseStream(s, &IID_IUnknown, (void **)&p);
    CHECK(hr == S_OK && p == (IUnknown *)&obj && obj.refs == 2, "CoGetInterfaceAndReleaseStream 0x%08lX", hr);
    p->lpVtbl->Release(p);
    APTTYPE kind;
    APTTYPEQUALIFIER q;
    CHECK(CoGetApartmentType(&kind, &q) == S_OK, "CoGetApartmentType");
    return NULL;
}

/* STREAMS: memory ones, read, cloned, class records */
static const char *streams(void) {
    IStream *s = NULL;
    HRESULT hr = CreateStreamOnHGlobal(NULL, TRUE, &s);
    CHECK(hr == S_OK && s, "CreateStreamOnHGlobal");
    ULONG n = 0;
    CHECK(s->lpVtbl->Write(s, "hello world", 11, &n) == S_OK && n == 11, "IStream::Write");
    LARGE_INTEGER zero = {0};
    ULARGE_INTEGER at;
    s->lpVtbl->Seek(s, zero, STREAM_SEEK_SET, &at);
    char buf[32] = {0};
    CHECK(s->lpVtbl->Read(s, buf, sizeof buf, &n) == S_OK && n == 11 && memcmp(buf, "hello world", 11) == 0, "IStream::Read");
    HGLOBAL h = NULL;
    CHECK(GetHGlobalFromStream(s, &h) == S_OK && h && GlobalSize(h) == 11, "GetHGlobalFromStream");
    STATSTG st;
    CHECK(s->lpVtbl->Stat(s, &st, STATFLAG_NONAME) == S_OK && st.cbSize.QuadPart == 11, "IStream::Stat");
    IStream *c = NULL;
    CHECK(s->lpVtbl->Clone(s, &c) == S_OK && c, "IStream::Clone");
    s->lpVtbl->Seek(s, zero, STREAM_SEEK_SET, NULL);
    s->lpVtbl->Write(s, "J", 1, NULL);
    c->lpVtbl->Seek(c, zero, STREAM_SEEK_SET, NULL);
    c->lpVtbl->Read(c, buf, 1, &n);
    CHECK(buf[0] == 'J', "a clone's block shared");
    c->lpVtbl->Release(c);
    s->lpVtbl->Seek(s, zero, STREAM_SEEK_SET, NULL);
    CHECK(WriteClassStm(s, &clsid_test) == S_OK, "WriteClassStm");
    s->lpVtbl->Seek(s, zero, STREAM_SEEK_SET, NULL);
    CLSID back;
    CHECK(ReadClassStm(s, &back) == S_OK && IsEqualGUID(&back, &clsid_test), "ReadClassStm");
    s->lpVtbl->Release(s);
    return NULL;
}

/* COMPOUND FILES: a document's storage filled, read back, in memory
   and on disk */
static unsigned char big[10000];

static const char *fill(IStorage *stg) {
    CHECK(WriteClassStg(stg, &clsid_test) == S_OK, "WriteClassStg");
    IStream *s = NULL;
    CHECK(stg->lpVtbl->CreateStream(stg, L"Small", STGM_CREATE | STGM_READWRITE | STGM_SHARE_EXCLUSIVE, 0, 0, &s) == S_OK,
          "IStorage::CreateStream");
    s->lpVtbl->Write(s, big, 100, NULL);
    s->lpVtbl->Release(s);
    IStorage *sub = NULL;
    CHECK(stg->lpVtbl->CreateStorage(stg, L"Sub", STGM_CREATE | STGM_READWRITE | STGM_SHARE_EXCLUSIVE, 0, 0, &sub) == S_OK,
          "IStorage::CreateStorage");
    CHECK(sub->lpVtbl->CreateStream(sub, L"Big", STGM_CREATE | STGM_READWRITE | STGM_SHARE_EXCLUSIVE, 0, 0, &s) == S_OK,
          "a storage's stream");
    s->lpVtbl->Write(s, big, sizeof big, NULL);
    s->lpVtbl->Release(s);
    sub->lpVtbl->Release(sub);
    CHECK(WriteFmtUserTypeStg(stg, CF_TEXT, L"Test Document") == S_OK, "WriteFmtUserTypeStg");
    CHECK(stg->lpVtbl->Commit(stg, STGC_DEFAULT) == S_OK, "IStorage::Commit");
    return NULL;
}

static const char *check(IStorage *stg) {
    CLSID c;
    CHECK(ReadClassStg(stg, &c) == S_OK && IsEqualGUID(&c, &clsid_test), "ReadClassStg");
    IStream *s = NULL;
    static unsigned char got[sizeof big];
    ULONG n = 0;
    CHECK(stg->lpVtbl->OpenStream(stg, L"small", NULL, STGM_READ | STGM_SHARE_EXCLUSIVE, 0, &s) == S_OK,
          "IStorage::OpenStream (any case)");
    s->lpVtbl->Read(s, got, sizeof got, &n);
    CHECK(n == 100 && memcmp(got, big, 100) == 0, "a small stream back");
    s->lpVtbl->Release(s);
    IStorage *sub = NULL;
    CHECK(stg->lpVtbl->OpenStorage(stg, L"Sub", NULL, STGM_READ | STGM_SHARE_EXCLUSIVE, NULL, 0, &sub) == S_OK,
          "IStorage::OpenStorage");
    CHECK(sub->lpVtbl->OpenStream(sub, L"Big", NULL, STGM_READ | STGM_SHARE_EXCLUSIVE, 0, &s) == S_OK, "a storage's stream back");
    s->lpVtbl->Read(s, got, sizeof got, &n);
    CHECK(n == sizeof big && memcmp(got, big, sizeof big) == 0, "a big stream back");
    s->lpVtbl->Release(s);
    sub->lpVtbl->Release(sub);
    IEnumSTATSTG *e = NULL;
    CHECK(stg->lpVtbl->EnumElements(stg, 0, NULL, 0, &e) == S_OK, "IStorage::EnumElements");
    STATSTG st;
    int count = 0;
    while (e->lpVtbl->Next(e, 1, &st, &n) == S_OK && n == 1) {
        CoTaskMemFree(st.pwcsName);
        count++;
    }
    e->lpVtbl->Release(e);
    CHECK(count == 3, "three elements (\\1CompObj, Small, Sub): %d", count);
    CLIPFORMAT cf = 0;
    LPOLESTR user = NULL;
    CHECK(ReadFmtUserTypeStg(stg, &cf, &user) == S_OK && cf == CF_TEXT && user && wcscmp(user, L"Test Document") == 0,
          "ReadFmtUserTypeStg");
    CoTaskMemFree(user);
    return NULL;
}

static const char *compound_files(void) {
    for (unsigned i = 0; i < sizeof big; i++)
        big[i] = (unsigned char)(i * 7 + i / 251);
    ILockBytes *lb = NULL;
    CHECK(CreateILockBytesOnHGlobal(NULL, TRUE, &lb) == S_OK, "CreateILockBytesOnHGlobal");
    IStorage *stg = NULL;
    CHECK(StgCreateDocfileOnILockBytes(lb, STGM_CREATE | STGM_READWRITE | STGM_SHARE_EXCLUSIVE, 0, &stg) == S_OK,
          "StgCreateDocfileOnILockBytes");
    const char *r = fill(stg);
    if (r)
        return r;
    stg->lpVtbl->Release(stg);
    CHECK(StgIsStorageILockBytes(lb) == S_OK, "StgIsStorageILockBytes");
    CHECK(StgOpenStorageOnILockBytes(lb, NULL, STGM_READ | STGM_SHARE_EXCLUSIVE, NULL, 0, &stg) == S_OK,
          "StgOpenStorageOnILockBytes");
    if ((r = check(stg)))
        return r;
    stg->lpVtbl->Release(stg);
    lb->lpVtbl->Release(lb);
    WCHAR path[MAX_PATH];
    GetModuleFileNameW(NULL, path, MAX_PATH);
    wcscpy(wcsrchr(path, L'\\') + 1, L"OLETEST.STG");
    DeleteFileW(path);
    CHECK(StgCreateDocfile(path, STGM_CREATE | STGM_READWRITE | STGM_SHARE_EXCLUSIVE, 0, &stg) == S_OK, "StgCreateDocfile");
    if ((r = fill(stg)))
        return r;
    stg->lpVtbl->Release(stg);
    CHECK(StgIsStorageFile(path) == S_OK, "StgIsStorageFile");
    CLSID c;
    CHECK(GetClassFile(path, &c) == S_OK && IsEqualGUID(&c, &clsid_test), "GetClassFile");
    CHECK(StgOpenStorage(path, NULL, STGM_READ | STGM_SHARE_DENY_WRITE, NULL, 0, &stg) == S_OK, "StgOpenStorage");
    if ((r = check(stg)))
        return r;
    stg->lpVtbl->Release(stg);
    DeleteFileW(path);
    return NULL;
}

/* THE RUNNING OBJECT TABLE, MONIKERS, ACTIVE OBJECTS */
static const char *running_objects(void) {
    IRunningObjectTable *rot = NULL;
    CHECK(GetRunningObjectTable(0, &rot) == S_OK && rot, "GetRunningObjectTable");
    IMoniker *mk = NULL, *same = NULL;
    CHECK(CreateItemMoniker(L"!", L"OleTest", &mk) == S_OK, "CreateItemMoniker");
    CreateItemMoniker(L"!", L"OLETEST", &same);
    DWORD cookie = 0;
    CHECK(rot->lpVtbl->Register(rot, 0, (IUnknown *)&obj, mk, &cookie) == S_OK && cookie, "IRunningObjectTable::Register");
    CHECK(rot->lpVtbl->IsRunning(rot, same) == S_OK, "IsRunning (any case)");
    IUnknown *got = NULL;
    CHECK(rot->lpVtbl->GetObject(rot, same, &got) == S_OK && got == (IUnknown *)&obj, "IRunningObjectTable::GetObject");
    got->lpVtbl->Release(got);
    CHECK(rot->lpVtbl->Revoke(rot, cookie) == S_OK && rot->lpVtbl->IsRunning(rot, same) == S_FALSE, "Revoke");
    LPOLESTR name = NULL;
    IMoniker *file = NULL, *comp = NULL;
    CreateFileMoniker(L"C:\\DOC.ODT", &file);
    CHECK(CreateGenericComposite(file, mk, &comp) == S_OK, "CreateGenericComposite");
    CHECK(comp->lpVtbl->GetDisplayName(comp, NULL, NULL, &name) == S_OK && wcscmp(name, L"C:\\DOC.ODT!OleTest") == 0,
          "a composite's display name");
    CoTaskMemFree(name);
    IMoniker *parsed = NULL;
    ULONG eaten = 0;
    IBindCtx *bc = NULL;
    CreateBindCtx(0, &bc);
    CHECK(MkParseDisplayName(bc, L"C:\\DOC.ODT!OleTest", &eaten, &parsed) == S_OK && eaten == 18 &&
              comp->lpVtbl->IsEqual(comp, parsed) == S_OK,
          "MkParseDisplayName");
    parsed->lpVtbl->Release(parsed);
    bc->lpVtbl->Release(bc);
    comp->lpVtbl->Release(comp);
    file->lpVtbl->Release(file);
    same->lpVtbl->Release(same);
    mk->lpVtbl->Release(mk);
    CHECK(RegisterActiveObject((IUnknown *)&obj, &clsid_test, ACTIVEOBJECT_STRONG, &cookie) == S_OK, "RegisterActiveObject");
    CHECK(GetActiveObject(&clsid_test, NULL, &got) == S_OK && got == (IUnknown *)&obj, "GetActiveObject");
    got->lpVtbl->Release(got);
    RevokeActiveObject(cookie, NULL);
    CHECK(GetActiveObject(&clsid_test, NULL, &got) == MK_E_UNAVAILABLE, "RevokeActiveObject");
    CHECK(obj.refs == 1, "the object's references given back: %ld", obj.refs);
    return NULL;
}

/* THE CLIPBOARD AS A DATA OBJECT (when there is one) */
static const char *clipboard(void) {
    if (!OpenClipboard(NULL))
        return NULL; /* no clipboard for a text program */
    EmptyClipboard();
    HGLOBAL h = GlobalAlloc(GMEM_MOVEABLE, 12);
    memcpy(GlobalLock(h), L"Clip!", 12);
    GlobalUnlock(h);
    SetClipboardData(CF_UNICODETEXT, h);
    CloseClipboard();
    IDataObject *d = NULL;
    CHECK(OleGetClipboard(&d) == S_OK && d, "OleGetClipboard");
    FORMATETC f = {CF_UNICODETEXT, NULL, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
    CHECK(d->lpVtbl->QueryGetData(d, &f) == S_OK, "QueryGetData");
    STGMEDIUM m;
    CHECK(d->lpVtbl->GetData(d, &f, &m) == S_OK && m.tymed == TYMED_HGLOBAL && wcscmp((WCHAR *)GlobalLock(m.hGlobal), L"Clip!") == 0,
          "GetData");
    GlobalUnlock(m.hGlobal);
    ReleaseStgMedium(&m);
    CHECK(OleSetClipboard(d) == S_OK && OleIsCurrentClipboard(d) == S_OK, "OleSetClipboard");
    CHECK(OleFlushClipboard() == S_OK && OleIsCurrentClipboard(d) == S_FALSE, "OleFlushClipboard");
    d->lpVtbl->Release(d);
    return NULL;
}

/* ERROR INFO, WINDOWS RUNTIME STRINGS */
static const char *errors_strings(void) {
    ICreateErrorInfo *ce = NULL;
    CHECK(CreateErrorInfo(&ce) == S_OK && ce, "CreateErrorInfo");
    ce->lpVtbl->SetDescription(ce, L"Broken");
    ce->lpVtbl->SetSource(ce, L"OleTest");
    IErrorInfo *ei = NULL;
    CHECK(ce->lpVtbl->QueryInterface(ce, &IID_IErrorInfo, (void **)&ei) == S_OK && ei, "an IErrorInfo of it");
    SetErrorInfo(0, ei);
    ei->lpVtbl->Release(ei);
    ce->lpVtbl->Release(ce);
    IErrorInfo *got = NULL;
    CHECK(GetErrorInfo(0, &got) == S_OK && got, "GetErrorInfo");
    BSTR d = NULL;
    got->lpVtbl->GetDescription(got, &d);
    CHECK(bstrIs(d, L"Broken"), "IErrorInfo::GetDescription");
    SysFreeString(d);
    got->lpVtbl->Release(got);
    CHECK(GetErrorInfo(0, &got) == S_FALSE, "the error info taken");
    HSTRING a = NULL, b = NULL, c = NULL, s = NULL, w = NULL;
    HSTRING_HEADER hd;
    CHECK(WindowsCreateString(L"Hello", 5, &a) == S_OK && WindowsGetStringLen(a) == 5, "WindowsCreateString");
    CHECK(WindowsCreateStringReference(L" World", 6, &hd, &b) == S_OK, "WindowsCreateStringReference");
    UINT32 n = 0;
    CHECK(WindowsConcatString(a, b, &c) == S_OK && wcscmp(WindowsGetStringRawBuffer(c, &n), L"Hello World") == 0 && n == 11,
          "WindowsConcatString");
    INT32 order = 1;
    WindowsCreateString(L"World", 5, &w);
    CHECK(WindowsSubstring(c, 6, &s) == S_OK && WindowsCompareStringOrdinal(s, w, &order) == S_OK && order == 0,
          "WindowsSubstring");
    CHECK(WindowsIsStringEmpty(NULL) && WindowsGetStringLen(NULL) == 0, "the empty string");
    WindowsDeleteString(a);
    WindowsDeleteString(b);
    WindowsDeleteString(c);
    WindowsDeleteString(s);
    WindowsDeleteString(w);
    void *f = NULL;
    CHECK(RoGetActivationFactory(NULL, &IID_IUnknown, &f) == REGDB_E_CLASSNOTREG, "RoGetActivationFactory of no class");
    return NULL;
}

/* VARIANTS: conversions a script host makes, dates, money */
static const char *variants(void) {
    VARIANT v, out;
    VariantInit(&v);
    VariantInit(&out);
    v.vt = VT_I4;
    v.lVal = 42;
    HRESULT hr = VariantChangeType(&out, &v, 0, VT_BSTR);
    CHECK(hr == S_OK && out.vt == VT_BSTR && bstrIs(out.bstrVal, L"42"), "VT_I4 to VT_BSTR");
    CHECK(VariantChangeType(&v, &out, 0, VT_R8) == S_OK && v.vt == VT_R8 && v.dblVal == 42.0, "VT_BSTR to VT_R8");
    VariantClear(&out);
    v.dblVal = 2.5;
    CHECK(VariantChangeType(&out, &v, 0, VT_I4) == S_OK && out.lVal == 2, "2.5 to VT_I4 (to even)");
    v.dblVal = 3.5;
    VariantChangeType(&out, &v, 0, VT_I4);
    CHECK(out.lVal == 4, "3.5 to VT_I4 (to even): %ld", out.lVal);
    v.dblVal = 1e20;
    VariantChangeType(&out, &v, 0, VT_BSTR);
    CHECK(bstrIs(out.bstrVal, L"1E+20"), "1e20 as text");
    VariantClear(&out);
    v.dblVal = 1e20;
    CHECK(VariantChangeType(&out, &v, 0, VT_I4) == DISP_E_OVERFLOW, "overflow");
    v.vt = VT_BSTR;
    v.bstrVal = SysAllocString(L"abc");
    CHECK(VariantChangeType(&out, &v, 0, VT_I4) == DISP_E_TYPEMISMATCH, "text that isn't a number");
    VariantClear(&v);
    v.vt = VT_BOOL;
    v.boolVal = VARIANT_TRUE;
    VariantChangeType(&out, &v, 0, VT_BSTR);
    CHECK(bstrIs(out.bstrVal, L"-1"), "VT_BOOL to VT_BSTR");
    VariantClear(&out);
    VariantChangeType(&out, &v, VARIANT_ALPHABOOL, VT_BSTR);
    CHECK(bstrIs(out.bstrVal, L"True"), "VARIANT_ALPHABOOL");
    VariantClear(&out);
    SYSTEMTIME st = {2024, 3, 0, 5, 14, 30, 15, 0}, back;
    double date = 0;
    CHECK(SystemTimeToVariantTime(&st, &date) && date > 45356.6 && date < 45356.61, "SystemTimeToVariantTime");
    CHECK(VariantTimeToSystemTime(date, &back) && back.wYear == 2024 && back.wMonth == 3 && back.wDay == 5 && back.wHour == 14 &&
              back.wMinute == 30 && back.wSecond == 15 && back.wDayOfWeek == 2,
          "VariantTimeToSystemTime");
    v.vt = VT_DATE;
    v.date = date;
    CHECK(VariantChangeType(&out, &v, 0, VT_BSTR) == S_OK && bstrIs(out.bstrVal, L"3/5/2024 2:30:15 PM"), "VT_DATE to VT_BSTR");
    CHECK(VariantChangeType(&v, &out, 0, VT_DATE) == S_OK && v.date > date - 0.00001 && v.date < date + 0.00001,
          "VT_BSTR to VT_DATE");
    VariantClear(&out);
    v.vt = VT_CY;
    v.cyVal.int64 = 123450;
    VariantChangeType(&out, &v, 0, VT_BSTR);
    CHECK(bstrIs(out.bstrVal, L"12.345"), "VT_CY to VT_BSTR");
    VariantClear(&out);
    return NULL;
}

/* SAFEARRAYS: a grid's bounds and order, copied, grown; strings in a
   variant */
static const char *safearrays(void) {
    SAFEARRAYBOUND bd[2] = {{3, 0}, {4, 1}};
    SAFEARRAY *sa = SafeArrayCreate(VT_I4, 2, bd);
    CHECK(sa != NULL, "SafeArrayCreate");
    LONG lo = -1, hi = -1;
    CHECK(SafeArrayGetDim(sa) == 2 && SafeArrayGetElemsize(sa) == 4, "SafeArrayGetDim");
    SafeArrayGetLBound(sa, 1, &lo);
    SafeArrayGetUBound(sa, 1, &hi);
    CHECK(lo == 0 && hi == 2, "the first dimension's bounds");
    SafeArrayGetLBound(sa, 2, &lo);
    SafeArrayGetUBound(sa, 2, &hi);
    CHECK(lo == 1 && hi == 4, "the second dimension's bounds");
    for (LONG i = 0; i < 3; i++)
        for (LONG j = 1; j <= 4; j++) {
            LONG at[2] = {i, j}, val = i * 10 + j;
            CHECK(SafeArrayPutElement(sa, at, &val) == S_OK, "SafeArrayPutElement");
        }
    LONG at[2] = {2, 3}, val = 0;
    CHECK(SafeArrayGetElement(sa, at, &val) == S_OK && val == 23, "SafeArrayGetElement");
    at[1] = 5;
    CHECK(SafeArrayGetElement(sa, at, &val) == DISP_E_BADINDEX, "an index out of bounds");
    LONG *data = NULL;
    CHECK(SafeArrayAccessData(sa, (void **)&data) == S_OK && data[1] == 11 && data[3] == 2, "the first dimension fastest");
    CHECK(SafeArrayDestroy(sa) == DISP_E_ARRAYISLOCKED, "a locked array kept");
    SafeArrayUnaccessData(sa);
    SAFEARRAY *copy = NULL;
    at[0] = 1;
    at[1] = 4;
    CHECK(SafeArrayCopy(sa, &copy) == S_OK && SafeArrayGetElement(copy, at, &val) == S_OK && val == 14, "SafeArrayCopy");
    SAFEARRAYBOUND nb = {6, 1};
    CHECK(SafeArrayRedim(copy, &nb) == S_OK, "SafeArrayRedim");
    at[1] = 6;
    val = -1;
    SafeArrayGetElement(copy, at, &val);
    CHECK(val == 0, "grown elements zero");
    at[1] = 2;
    SafeArrayGetElement(copy, at, &val);
    CHECK(val == 12, "SafeArrayRedim kept the elements: %ld", val);
    SafeArrayDestroy(copy);
    SafeArrayDestroy(sa);
    SAFEARRAY *vs = SafeArrayCreateVector(VT_BSTR, 0, 2);
    BSTR s = SysAllocString(L"two");
    LONG i = 1;
    SafeArrayPutElement(vs, &i, s);
    SysFreeString(s);
    VARIANT v, w;
    VariantInit(&v);
    VariantInit(&w);
    v.vt = VT_ARRAY | VT_BSTR;
    v.parray = vs;
    BSTR got = NULL;
    CHECK(VariantCopy(&w, &v) == S_OK && SafeArrayGetElement(w.parray, &i, &got) == S_OK && bstrIs(got, L"two"),
          "a variant's array copied");
    SysFreeString(got);
    VARTYPE vt = 0;
    CHECK(SafeArrayGetVartype(vs, &vt) == S_OK && vt == VT_BSTR, "SafeArrayGetVartype");
    VariantClear(&w);
    VariantClear(&v);
    return NULL;
}

static const struct wt_case cases[] = {
    CASE(start),           CASE(classes),   CASE(streams),        CASE(compound_files), CASE(running_objects),
    CASE(clipboard),       CASE(errors_strings), CASE(variants),  CASE(safearrays),
};

int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR c, int d) {
    (void)a, (void)b, (void)c, (void)d;
    HRESULT hr = OleInitialize(NULL);
    if (FAILED(hr)) {
        printf("OLE FAIL 1 of 1: OleInitialize 0x%08lX\n", (unsigned long)hr);
        return 1;
    }
    int r = wt_main("OLE", cases, COUNT(cases));
    OleUninitialize();
    return r;
}
