/* <dxfile.h>: DirectX .x files (D3DXOF.ZDL; -ld3dxof) */
#pragma once
#pragma GCC system_header
#include "windows.h"
#include "objbase.h"
#ifdef __cplusplus
extern "C" {
#endif

/* GUIDS */
DEFINE_GUID(CLSID_CDirectXFile, 0x4516EC43, 0x8F20, 0x11D0, 0x9B, 0x6D, 0x00, 0x00, 0xC0, 0x78, 0x1B, 0xC3);
DEFINE_GUID(IID_IDirectXFile, 0x3D82AB40, 0x62DA, 0x11CF, 0xAB, 0x39, 0x00, 0x20, 0xAF, 0x71, 0xE4, 0x33);
DEFINE_GUID(IID_IDirectXFileEnumObject, 0x3D82AB41, 0x62DA, 0x11CF, 0xAB, 0x39, 0x00, 0x20, 0xAF, 0x71, 0xE4, 0x33);
DEFINE_GUID(IID_IDirectXFileSaveObject, 0x3D82AB42, 0x62DA, 0x11CF, 0xAB, 0x39, 0x00, 0x20, 0xAF, 0x71, 0xE4, 0x33);
DEFINE_GUID(IID_IDirectXFileObject, 0x3D82AB43, 0x62DA, 0x11CF, 0xAB, 0x39, 0x00, 0x20, 0xAF, 0x71, 0xE4, 0x33);
DEFINE_GUID(IID_IDirectXFileData, 0x3D82AB44, 0x62DA, 0x11CF, 0xAB, 0x39, 0x00, 0x20, 0xAF, 0x71, 0xE4, 0x33);
DEFINE_GUID(IID_IDirectXFileDataReference, 0x3D82AB45, 0x62DA, 0x11CF, 0xAB, 0x39, 0x00, 0x20, 0xAF, 0x71, 0xE4, 0x33);
DEFINE_GUID(IID_IDirectXFileBinary, 0x3D82AB46, 0x62DA, 0x11CF, 0xAB, 0x39, 0x00, 0x20, 0xAF, 0x71, 0xE4, 0x33);
DEFINE_GUID(TID_DXFILEHeader, 0x3D82AB43, 0x62DA, 0x11CF, 0xAB, 0x39, 0x00, 0x20, 0xAF, 0x71, 0xE4, 0x33);

/* RESULTS */
#ifndef MAKE_DDHRESULT
#define MAKE_DDHRESULT(code) MAKE_HRESULT(1, 0x876, code)
#endif
#define DXFILE_OK 0
#define DXFILEERR_BADOBJECT MAKE_DDHRESULT(850)
#define DXFILEERR_BADVALUE MAKE_DDHRESULT(851)
#define DXFILEERR_BADTYPE MAKE_DDHRESULT(852)
#define DXFILEERR_BADSTREAMHANDLE MAKE_DDHRESULT(853)
#define DXFILEERR_BADALLOC MAKE_DDHRESULT(854)
#define DXFILEERR_NOTFOUND MAKE_DDHRESULT(855)
#define DXFILEERR_NOTDONEYET MAKE_DDHRESULT(856)
#define DXFILEERR_FILENOTFOUND MAKE_DDHRESULT(857)
#define DXFILEERR_RESOURCENOTFOUND MAKE_DDHRESULT(858)
#define DXFILEERR_URLNOTFOUND MAKE_DDHRESULT(859)
#define DXFILEERR_BADRESOURCE MAKE_DDHRESULT(860)
#define DXFILEERR_BADFILETYPE MAKE_DDHRESULT(861)
#define DXFILEERR_BADFILEVERSION MAKE_DDHRESULT(862)
#define DXFILEERR_BADFILEFLOATSIZE MAKE_DDHRESULT(863)
#define DXFILEERR_BADFILECOMPRESSIONTYPE MAKE_DDHRESULT(864)
#define DXFILEERR_BADFILE MAKE_DDHRESULT(865)
#define DXFILEERR_PARSEERROR MAKE_DDHRESULT(866)
#define DXFILEERR_NOTEMPLATE MAKE_DDHRESULT(867)
#define DXFILEERR_BADARRAYSIZE MAKE_DDHRESULT(868)
#define DXFILEERR_BADDATAREFERENCE MAKE_DDHRESULT(869)
#define DXFILEERR_INTERNALERROR MAKE_DDHRESULT(870)
#define DXFILEERR_NOMOREOBJECTS MAKE_DDHRESULT(871)
#define DXFILEERR_BADINTRINSICS MAKE_DDHRESULT(872)
#define DXFILEERR_NOMORESTREAMHANDLES MAKE_DDHRESULT(873)
#define DXFILEERR_NOMOREDATA MAKE_DDHRESULT(874)
#define DXFILEERR_BADCACHEFILE MAKE_DDHRESULT(875)
#define DXFILEERR_NOINTERNET MAKE_DDHRESULT(876)

/* FORMS, SOURCES */
typedef DWORD DXFILEFORMAT;
#define DXFILEFORMAT_BINARY 0
#define DXFILEFORMAT_TEXT 1
#define DXFILEFORMAT_COMPRESSED 2
typedef DWORD DXFILELOADOPTIONS;
#define DXFILELOAD_FROMFILE 0
#define DXFILELOAD_FROMRESOURCE 1
#define DXFILELOAD_FROMMEMORY 2
#define DXFILELOAD_FROMSTREAM 4
#define DXFILELOAD_FROMURL 8
typedef struct _DXFILELOADRESOURCE {
    HMODULE hModule;
    LPCSTR lpName;
    LPCSTR lpType;
} DXFILELOADRESOURCE, *LPDXFILELOADRESOURCE;
typedef struct _DXFILELOADMEMORY {
    LPVOID lpMemory;
    DWORD dSize;
} DXFILELOADMEMORY, *LPDXFILELOADMEMORY;

/* INTERFACES */
typedef struct IDirectXFile IDirectXFile, *LPDIRECTXFILE;
typedef struct IDirectXFileEnumObject IDirectXFileEnumObject, *LPDIRECTXFILEENUMOBJECT;
typedef struct IDirectXFileSaveObject IDirectXFileSaveObject, *LPDIRECTXFILESAVEOBJECT;
typedef struct IDirectXFileObject IDirectXFileObject, *LPDIRECTXFILEOBJECT;
typedef struct IDirectXFileData IDirectXFileData, *LPDIRECTXFILEDATA;
typedef struct IDirectXFileDataReference IDirectXFileDataReference, *LPDIRECTXFILEDATAREFERENCE;
typedef struct IDirectXFileBinary IDirectXFileBinary, *LPDIRECTXFILEBINARY;
#undef INTERFACE
#define INTERFACE IDirectXFile
DECLARE_INTERFACE_(IDirectXFile, IUnknown) {
    /* IUnknown */
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
    /* IDirectXFile */
    STDMETHOD(CreateEnumObject)(THIS_ LPVOID source, DXFILELOADOPTIONS how, LPDIRECTXFILEENUMOBJECT *out) PURE;
    STDMETHOD(CreateSaveObject)(THIS_ LPCSTR path, DXFILEFORMAT format, LPDIRECTXFILESAVEOBJECT *out) PURE;
    STDMETHOD(RegisterTemplates)(THIS_ LPVOID data, DWORD size) PURE;
};
#undef INTERFACE
#define INTERFACE IDirectXFileEnumObject
DECLARE_INTERFACE_(IDirectXFileEnumObject, IUnknown) {
    /* IUnknown */
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
    /* IDirectXFileEnumObject */
    STDMETHOD(GetNextDataObject)(THIS_ LPDIRECTXFILEDATA *out) PURE;
    STDMETHOD(GetDataObjectById)(THIS_ REFGUID id, LPDIRECTXFILEDATA *out) PURE;
    STDMETHOD(GetDataObjectByName)(THIS_ LPCSTR name, LPDIRECTXFILEDATA *out) PURE;
};
#undef INTERFACE
#define INTERFACE IDirectXFileSaveObject
DECLARE_INTERFACE_(IDirectXFileSaveObject, IUnknown) {
    /* IUnknown */
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
    /* IDirectXFileSaveObject */
    STDMETHOD(SaveTemplates)(THIS_ DWORD n, const GUID **ids) PURE;
    STDMETHOD(CreateDataObject)(THIS_ REFGUID kind, LPCSTR name, const GUID *id, DWORD size, LPVOID data, LPDIRECTXFILEDATA *out) PURE;
    STDMETHOD(SaveData)(THIS_ LPDIRECTXFILEDATA data) PURE;
};
#undef INTERFACE
#define INTERFACE IDirectXFileObject
DECLARE_INTERFACE_(IDirectXFileObject, IUnknown) {
    /* IUnknown */
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
    /* IDirectXFileObject */
    STDMETHOD(GetName)(THIS_ LPSTR name, LPDWORD size) PURE;
    STDMETHOD(GetId)(THIS_ LPGUID id) PURE;
};
#undef INTERFACE
#define INTERFACE IDirectXFileData
DECLARE_INTERFACE_(IDirectXFileData, IDirectXFileObject) {
    /* IUnknown */
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
    /* IDirectXFileData */
    STDMETHOD(GetName)(THIS_ LPSTR name, LPDWORD size) PURE;
    STDMETHOD(GetId)(THIS_ LPGUID id) PURE;
    STDMETHOD(GetData)(THIS_ LPCSTR member, DWORD *size, void **out) PURE;
    STDMETHOD(GetType)(THIS_ const GUID **out) PURE;
    STDMETHOD(GetNextObject)(THIS_ LPDIRECTXFILEOBJECT *out) PURE;
    STDMETHOD(AddDataObject)(THIS_ LPDIRECTXFILEDATA data) PURE;
    STDMETHOD(AddDataReference)(THIS_ LPCSTR name, const GUID *id) PURE;
    STDMETHOD(AddBinaryObject)(THIS_ LPCSTR name, const GUID *id, LPCSTR mime, LPVOID data, DWORD size) PURE;
};
#undef INTERFACE
#define INTERFACE IDirectXFileDataReference
DECLARE_INTERFACE_(IDirectXFileDataReference, IDirectXFileObject) {
    /* IUnknown */
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
    /* IDirectXFileDataReference */
    STDMETHOD(GetName)(THIS_ LPSTR name, LPDWORD size) PURE;
    STDMETHOD(GetId)(THIS_ LPGUID id) PURE;
    STDMETHOD(Resolve)(THIS_ LPDIRECTXFILEDATA *out) PURE;
};
#undef INTERFACE
#define INTERFACE IDirectXFileBinary
DECLARE_INTERFACE_(IDirectXFileBinary, IDirectXFileObject) {
    /* IUnknown */
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
    /* IDirectXFileBinary */
    STDMETHOD(GetName)(THIS_ LPSTR name, LPDWORD size) PURE;
    STDMETHOD(GetId)(THIS_ LPGUID id) PURE;
    STDMETHOD(GetSize)(THIS_ DWORD *size) PURE;
    STDMETHOD(GetMimeType)(THIS_ LPCSTR *mime) PURE;
    STDMETHOD(Read)(THIS_ LPVOID out, DWORD size, LPDWORD got) PURE;
};
#undef INTERFACE
STDAPI DirectXFileCreate(LPDIRECTXFILE *out);

/* METHOD MACROS: IInterface_Method(p, ...) for C and C++ */
#if !defined(__cplusplus) || defined(CINTERFACE)
#define IDirectXFile_QueryInterface(This, riid, out) (This)->lpVtbl->QueryInterface(This, riid, out)
#define IDirectXFile_AddRef(This) (This)->lpVtbl->AddRef(This)
#define IDirectXFile_Release(This) (This)->lpVtbl->Release(This)
#define IDirectXFile_CreateEnumObject(This, source, how, out) (This)->lpVtbl->CreateEnumObject(This, source, how, out)
#define IDirectXFile_CreateSaveObject(This, path, format, out) (This)->lpVtbl->CreateSaveObject(This, path, format, out)
#define IDirectXFile_RegisterTemplates(This, data, size) (This)->lpVtbl->RegisterTemplates(This, data, size)
#else
#define IDirectXFile_QueryInterface(This, riid, out) (This)->QueryInterface(riid, out)
#define IDirectXFile_AddRef(This) (This)->AddRef()
#define IDirectXFile_Release(This) (This)->Release()
#define IDirectXFile_CreateEnumObject(This, source, how, out) (This)->CreateEnumObject(source, how, out)
#define IDirectXFile_CreateSaveObject(This, path, format, out) (This)->CreateSaveObject(path, format, out)
#define IDirectXFile_RegisterTemplates(This, data, size) (This)->RegisterTemplates(data, size)
#endif
#if !defined(__cplusplus) || defined(CINTERFACE)
#define IDirectXFileEnumObject_QueryInterface(This, riid, out) (This)->lpVtbl->QueryInterface(This, riid, out)
#define IDirectXFileEnumObject_AddRef(This) (This)->lpVtbl->AddRef(This)
#define IDirectXFileEnumObject_Release(This) (This)->lpVtbl->Release(This)
#define IDirectXFileEnumObject_GetNextDataObject(This, out) (This)->lpVtbl->GetNextDataObject(This, out)
#define IDirectXFileEnumObject_GetDataObjectById(This, id, out) (This)->lpVtbl->GetDataObjectById(This, id, out)
#define IDirectXFileEnumObject_GetDataObjectByName(This, name, out) (This)->lpVtbl->GetDataObjectByName(This, name, out)
#else
#define IDirectXFileEnumObject_QueryInterface(This, riid, out) (This)->QueryInterface(riid, out)
#define IDirectXFileEnumObject_AddRef(This) (This)->AddRef()
#define IDirectXFileEnumObject_Release(This) (This)->Release()
#define IDirectXFileEnumObject_GetNextDataObject(This, out) (This)->GetNextDataObject(out)
#define IDirectXFileEnumObject_GetDataObjectById(This, id, out) (This)->GetDataObjectById(id, out)
#define IDirectXFileEnumObject_GetDataObjectByName(This, name, out) (This)->GetDataObjectByName(name, out)
#endif
#if !defined(__cplusplus) || defined(CINTERFACE)
#define IDirectXFileSaveObject_QueryInterface(This, riid, out) (This)->lpVtbl->QueryInterface(This, riid, out)
#define IDirectXFileSaveObject_AddRef(This) (This)->lpVtbl->AddRef(This)
#define IDirectXFileSaveObject_Release(This) (This)->lpVtbl->Release(This)
#define IDirectXFileSaveObject_SaveTemplates(This, n, ids) (This)->lpVtbl->SaveTemplates(This, n, ids)
#define IDirectXFileSaveObject_CreateDataObject(This, kind, name, id, size, data, out) (This)->lpVtbl->CreateDataObject(This, kind, name, id, size, data, out)
#define IDirectXFileSaveObject_SaveData(This, data) (This)->lpVtbl->SaveData(This, data)
#else
#define IDirectXFileSaveObject_QueryInterface(This, riid, out) (This)->QueryInterface(riid, out)
#define IDirectXFileSaveObject_AddRef(This) (This)->AddRef()
#define IDirectXFileSaveObject_Release(This) (This)->Release()
#define IDirectXFileSaveObject_SaveTemplates(This, n, ids) (This)->SaveTemplates(n, ids)
#define IDirectXFileSaveObject_CreateDataObject(This, kind, name, id, size, data, out) (This)->CreateDataObject(kind, name, id, size, data, out)
#define IDirectXFileSaveObject_SaveData(This, data) (This)->SaveData(data)
#endif
#if !defined(__cplusplus) || defined(CINTERFACE)
#define IDirectXFileObject_QueryInterface(This, riid, out) (This)->lpVtbl->QueryInterface(This, riid, out)
#define IDirectXFileObject_AddRef(This) (This)->lpVtbl->AddRef(This)
#define IDirectXFileObject_Release(This) (This)->lpVtbl->Release(This)
#define IDirectXFileObject_GetName(This, name, size) (This)->lpVtbl->GetName(This, name, size)
#define IDirectXFileObject_GetId(This, id) (This)->lpVtbl->GetId(This, id)
#else
#define IDirectXFileObject_QueryInterface(This, riid, out) (This)->QueryInterface(riid, out)
#define IDirectXFileObject_AddRef(This) (This)->AddRef()
#define IDirectXFileObject_Release(This) (This)->Release()
#define IDirectXFileObject_GetName(This, name, size) (This)->GetName(name, size)
#define IDirectXFileObject_GetId(This, id) (This)->GetId(id)
#endif
#if !defined(__cplusplus) || defined(CINTERFACE)
#define IDirectXFileData_QueryInterface(This, riid, out) (This)->lpVtbl->QueryInterface(This, riid, out)
#define IDirectXFileData_AddRef(This) (This)->lpVtbl->AddRef(This)
#define IDirectXFileData_Release(This) (This)->lpVtbl->Release(This)
#define IDirectXFileData_GetName(This, name, size) (This)->lpVtbl->GetName(This, name, size)
#define IDirectXFileData_GetId(This, id) (This)->lpVtbl->GetId(This, id)
#define IDirectXFileData_GetData(This, member, size, out) (This)->lpVtbl->GetData(This, member, size, out)
#define IDirectXFileData_GetType(This, out) (This)->lpVtbl->GetType(This, out)
#define IDirectXFileData_GetNextObject(This, out) (This)->lpVtbl->GetNextObject(This, out)
#define IDirectXFileData_AddDataObject(This, data) (This)->lpVtbl->AddDataObject(This, data)
#define IDirectXFileData_AddDataReference(This, name, id) (This)->lpVtbl->AddDataReference(This, name, id)
#define IDirectXFileData_AddBinaryObject(This, name, id, mime, data, size) (This)->lpVtbl->AddBinaryObject(This, name, id, mime, data, size)
#else
#define IDirectXFileData_QueryInterface(This, riid, out) (This)->QueryInterface(riid, out)
#define IDirectXFileData_AddRef(This) (This)->AddRef()
#define IDirectXFileData_Release(This) (This)->Release()
#define IDirectXFileData_GetName(This, name, size) (This)->GetName(name, size)
#define IDirectXFileData_GetId(This, id) (This)->GetId(id)
#define IDirectXFileData_GetData(This, member, size, out) (This)->GetData(member, size, out)
#define IDirectXFileData_GetType(This, out) (This)->GetType(out)
#define IDirectXFileData_GetNextObject(This, out) (This)->GetNextObject(out)
#define IDirectXFileData_AddDataObject(This, data) (This)->AddDataObject(data)
#define IDirectXFileData_AddDataReference(This, name, id) (This)->AddDataReference(name, id)
#define IDirectXFileData_AddBinaryObject(This, name, id, mime, data, size) (This)->AddBinaryObject(name, id, mime, data, size)
#endif
#if !defined(__cplusplus) || defined(CINTERFACE)
#define IDirectXFileDataReference_QueryInterface(This, riid, out) (This)->lpVtbl->QueryInterface(This, riid, out)
#define IDirectXFileDataReference_AddRef(This) (This)->lpVtbl->AddRef(This)
#define IDirectXFileDataReference_Release(This) (This)->lpVtbl->Release(This)
#define IDirectXFileDataReference_GetName(This, name, size) (This)->lpVtbl->GetName(This, name, size)
#define IDirectXFileDataReference_GetId(This, id) (This)->lpVtbl->GetId(This, id)
#define IDirectXFileDataReference_Resolve(This, out) (This)->lpVtbl->Resolve(This, out)
#else
#define IDirectXFileDataReference_QueryInterface(This, riid, out) (This)->QueryInterface(riid, out)
#define IDirectXFileDataReference_AddRef(This) (This)->AddRef()
#define IDirectXFileDataReference_Release(This) (This)->Release()
#define IDirectXFileDataReference_GetName(This, name, size) (This)->GetName(name, size)
#define IDirectXFileDataReference_GetId(This, id) (This)->GetId(id)
#define IDirectXFileDataReference_Resolve(This, out) (This)->Resolve(out)
#endif
#if !defined(__cplusplus) || defined(CINTERFACE)
#define IDirectXFileBinary_QueryInterface(This, riid, out) (This)->lpVtbl->QueryInterface(This, riid, out)
#define IDirectXFileBinary_AddRef(This) (This)->lpVtbl->AddRef(This)
#define IDirectXFileBinary_Release(This) (This)->lpVtbl->Release(This)
#define IDirectXFileBinary_GetName(This, name, size) (This)->lpVtbl->GetName(This, name, size)
#define IDirectXFileBinary_GetId(This, id) (This)->lpVtbl->GetId(This, id)
#define IDirectXFileBinary_GetSize(This, size) (This)->lpVtbl->GetSize(This, size)
#define IDirectXFileBinary_GetMimeType(This, mime) (This)->lpVtbl->GetMimeType(This, mime)
#define IDirectXFileBinary_Read(This, out, size, got) (This)->lpVtbl->Read(This, out, size, got)
#else
#define IDirectXFileBinary_QueryInterface(This, riid, out) (This)->QueryInterface(riid, out)
#define IDirectXFileBinary_AddRef(This) (This)->AddRef()
#define IDirectXFileBinary_Release(This) (This)->Release()
#define IDirectXFileBinary_GetName(This, name, size) (This)->GetName(name, size)
#define IDirectXFileBinary_GetId(This, id) (This)->GetId(id)
#define IDirectXFileBinary_GetSize(This, size) (This)->GetSize(size)
#define IDirectXFileBinary_GetMimeType(This, mime) (This)->GetMimeType(mime)
#define IDirectXFileBinary_Read(This, out, size, got) (This)->Read(out, size, got)
#endif

#ifdef __cplusplus
}
#endif
