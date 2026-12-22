/* D3DXOF: DirectX .x files in D3DXOF.ZDL: one read from memory,
   walked, saved as text and binary, and read back */
#define INITGUID
#include <windows.h>
#include <dxfile.h>
#include <stdio.h>
#include <string.h>
#include "wt.h"
#include "zdos.h"

ZDOS_PROGRAM_FLAGS(0); /* a text program */

#define OK(x) CHECK(SUCCEEDED(hr = (x)), "%s: %lx", #x, (unsigned long)hr)

DEFINE_GUID(TID_Mesh, 0x3D82AB44, 0x62DA, 0x11CF, 0xAB, 0x39, 0x00, 0x20, 0xAF, 0x71, 0xE4, 0x33);
DEFINE_GUID(TID_Mine, 0x11223344, 0x62DA, 0x11CF, 0xAB, 0x39, 0x00, 0x20, 0xAF, 0x71, 0xE4, 0x33);

static const char templates[] = "xof 0302txt 0064\n"
    "template Mine {<11223344-62DA-11cf-AB39-0020AF71E433> DWORD n; array FLOAT v[n]; STRING s; [...]}\n";
static const char text[] = "xof 0302txt 0064\n"
    "Mine first { 3; 1.5, 2.5, 3.5; \"a word\"; }\n"
    "Frame body {\n Mesh m { 3; 0.0;0.0;0.0;, 1.0;0.0;0.0;, 0.0;1.0;0.0;; 1; 3;0,1,2;; }\n {first}\n}\n";

static HRESULT hr;

static const char *walk(LPDIRECTXFILE x, void *source, DWORD how) {
    LPDIRECTXFILEENUMOBJECT e = NULL;
    LPDIRECTXFILEDATA d = NULL, r = NULL;
    LPDIRECTXFILEOBJECT o = NULL;
    LPDIRECTXFILEDATAREFERENCE ref = NULL;
    const GUID *type;
    char name[32];
    DWORD n = sizeof name;
    void *p;
    OK(IDirectXFile_CreateEnumObject(x, source, how, &e));
    OK(IDirectXFileEnumObject_GetNextDataObject(e, &d));
    OK(IDirectXFileData_GetName(d, name, &n));
    CHECK(!strcmp(name, "first"), "name %s", name);
    OK(IDirectXFileData_GetType(d, &type));
    CHECK(IsEqualGUID(type, &TID_Mine), "type");
    OK(IDirectXFileData_GetData(d, NULL, &n, &p));
    CHECK(n == 16 + sizeof(char *) && *(DWORD *)p == 3 && ((float *)p)[3] == 3.5f, "data of %lu", n);
    OK(IDirectXFileData_GetData(d, "s", &n, &p));
    char *s;
    memcpy(&s, p, sizeof s);
    CHECK(!strcmp(s, "a word"), "string %s", s);
    IDirectXFileData_Release(d);
    OK(IDirectXFileEnumObject_GetNextDataObject(e, &d));
    OK(IDirectXFileData_GetNextObject(d, &o));
    LPDIRECTXFILEDATA m = NULL;
    OK(IDirectXFileObject_QueryInterface(o, &IID_IDirectXFileData, (void **)&m));
    IDirectXFileObject_Release(o);
    OK(IDirectXFileData_GetType(m, &type));
    CHECK(IsEqualGUID(type, &TID_Mesh), "mesh type");
    OK(IDirectXFileData_GetData(m, "nFaces", &n, &p));
    CHECK(n == 4 && *(DWORD *)p == 1, "nFaces");
    IDirectXFileData_Release(m);
    OK(IDirectXFileData_GetNextObject(d, &o));
    CHECK(IDirectXFileObject_QueryInterface(o, &IID_IDirectXFileData, (void **)&m) == E_NOINTERFACE, "a reference as data");
    OK(IDirectXFileObject_QueryInterface(o, &IID_IDirectXFileDataReference, (void **)&ref));
    OK(IDirectXFileDataReference_Resolve(ref, &r));
    n = sizeof name;
    OK(IDirectXFileData_GetName(r, name, &n));
    CHECK(!strcmp(name, "first"), "resolved to %s", name);
    IDirectXFileData_Release(r);
    IDirectXFileDataReference_Release(ref);
    IDirectXFileObject_Release(o);
    CHECK(IDirectXFileData_GetNextObject(d, &o) == DXFILEERR_NOMOREOBJECTS, "more in the frame");
    IDirectXFileData_Release(d);
    CHECK(IDirectXFileEnumObject_GetNextDataObject(e, &d) == DXFILEERR_NOMOREOBJECTS, "more objects");
    OK(IDirectXFileEnumObject_GetDataObjectByName(e, "body", &d));
    CHECK(IDirectXFileEnumObject_Release(e) == 0, "held");
    IDirectXFileData_Release(d); /* outlives the enum object */
    return NULL;
}

/* Saves the objects in source to path */
static const char *copy(LPDIRECTXFILE x, void *source, const char *path, DXFILEFORMAT f) {
    LPDIRECTXFILEENUMOBJECT e = NULL;
    LPDIRECTXFILESAVEOBJECT s = NULL;
    LPDIRECTXFILEDATA d = NULL;
    const GUID *ids[1] = {&TID_Mine};
    OK(IDirectXFile_CreateEnumObject(x, source, DXFILELOAD_FROMMEMORY, &e));
    OK(IDirectXFile_CreateSaveObject(x, path, f, &s));
    OK(IDirectXFileSaveObject_SaveTemplates(s, 1, ids));
    while (IDirectXFileEnumObject_GetNextDataObject(e, &d) == DXFILE_OK) {
        OK(IDirectXFileSaveObject_SaveData(s, d));
        IDirectXFileData_Release(d);
    }
    IDirectXFileEnumObject_Release(e);
    CHECK(IDirectXFileSaveObject_Release(s) == 0, "saving held");
    return NULL;
}

static const char *files(void) {
    LPDIRECTXFILE x = NULL;
    DXFILELOADMEMORY m = {(void *)text, sizeof text - 1};
    LPDIRECTXFILEENUMOBJECT e;
    const char *r;
    char path[MAX_PATH];
    OK(DirectXFileCreate(&x));
    CHECK(IDirectXFile_CreateEnumObject(x, &m, DXFILELOAD_FROMMEMORY, &e) == DXFILEERR_NOTEMPLATE, "no template");
    OK(IDirectXFile_RegisterTemplates(x, (void *)templates, sizeof templates - 1));
    if ((r = walk(x, &m, DXFILELOAD_FROMMEMORY)))
        return r;
    beside(path, "T.X");
    if ((r = copy(x, &m, path, DXFILEFORMAT_TEXT)) || (r = walk(x, path, DXFILELOAD_FROMFILE)))
        return r;
    if ((r = copy(x, &m, path, DXFILEFORMAT_BINARY)) || (r = walk(x, path, DXFILELOAD_FROMFILE)))
        return r;
    DeleteFileA(path);
    CHECK(IDirectXFile_CreateEnumObject(x, path, DXFILELOAD_FROMFILE, &e) == DXFILEERR_FILENOTFOUND, "a file not there");
    CHECK(IDirectXFile_Release(x) == 0, "held");
    return NULL;
}

static const struct wt_case cases[] = {CASE(files)};

int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR c, int d) {
    (void)a, (void)b, (void)c, (void)d;
    return wt_main("D3DXOF", cases, COUNT(cases));
}
