/* D3D7: Direct3D 7 in DDRAW.ZDL as games of the time use it, drawing
   into memory surfaces: devices, states, textures, lights, depth,
   stencil, vertex buffers, and state blocks */
#define INITGUID
#include <windows.h>
#include <ddraw.h>
#include <d3d.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
#include "wt.h"
#include "zdos.h"

ZDOS_PROGRAM_FLAGS(0); /* a text program */

#define OK(x) CHECK(SUCCEEDED(hr = (x)), "%s: %lx", #x, (unsigned long)hr)

static HRESULT hr;
static LPDIRECTDRAW7 dd;
static LPDIRECT3D7 d3d;
static LPDIRECT3DDEVICE7 dev;
static LPDIRECTDRAWSURFACE7 target, depth;
static int count;

static LPDIRECTDRAWSURFACE7 make(DWORD w, DWORD h, DWORD caps, DWORD caps2, const DDPIXELFORMAT *pf, DWORD levels) {
    DDSURFACEDESC2 d;
    memset(&d, 0, sizeof d);
    d.dwSize = sizeof d;
    d.dwFlags = DDSD_CAPS | DDSD_WIDTH | DDSD_HEIGHT | DDSD_PIXELFORMAT | (levels ? DDSD_MIPMAPCOUNT : 0);
    d.dwWidth = w;
    d.dwHeight = h;
    d.dwMipMapCount = levels;
    d.ddsCaps.dwCaps = caps;
    d.ddsCaps.dwCaps2 = caps2;
    d.ddpfPixelFormat = *pf;
    LPDIRECTDRAWSURFACE7 s = NULL;
    hr = IDirectDraw7_CreateSurface(dd, &d, &s, NULL);
    return s;
}

static DDPIXELFORMAT rgb(DWORD bits, DWORD r, DWORD g, DWORD b, DWORD a) {
    DDPIXELFORMAT f = {sizeof f, DDPF_RGB | (a ? DDPF_ALPHAPIXELS : 0), 0, {bits}, {r}, {g}, {b}, {a}};
    return f;
}

#define X8 rgb(32, 0xFF0000, 0xFF00, 0xFF, 0)
#define A8 rgb(32, 0xFF0000, 0xFF00, 0xFF, 0xFF000000)

static DWORD px(LPDIRECTDRAWSURFACE7 s, int x, int y) {
    DDSURFACEDESC2 d;
    memset(&d, 0, sizeof d);
    d.dwSize = sizeof d;
    if (IDirectDrawSurface7_Lock(s, NULL, &d, DDLOCK_WAIT | DDLOCK_READONLY, NULL) != DD_OK)
        return 0xDEADBEEF;
    DWORD v = ((DWORD *)((BYTE *)d.lpSurface + y * d.lPitch))[x] & 0xFFFFFF;
    IDirectDrawSurface7_Unlock(s, NULL);
    return v;
}

/* Fills a 32-bit surface with c, its right half with c2 */
static void paint(LPDIRECTDRAWSURFACE7 s, DWORD c, DWORD c2) {
    DDSURFACEDESC2 d;
    memset(&d, 0, sizeof d);
    d.dwSize = sizeof d;
    if (IDirectDrawSurface7_Lock(s, NULL, &d, DDLOCK_WAIT, NULL) != DD_OK)
        return;
    for (DWORD y = 0; y < d.dwHeight; y++)
        for (DWORD x = 0; x < d.dwWidth; x++)
            ((DWORD *)((BYTE *)d.lpSurface + y * d.lPitch))[x] = x * 2 < d.dwWidth ? c : c2;
    IDirectDrawSurface7_Unlock(s, NULL);
}

static int near_(DWORD a, DWORD b, int by) {
    for (int i = 0; i < 24; i += 8)
        if (abs((int)(a >> i & 255) - (int)(b >> i & 255)) > by)
            return 0;
    return 1;
}

typedef struct {
    float x, y, z, rhw;
    DWORD c, s;
    float u, v;
} Flat;
#define FLAT (D3DFVF_XYZRHW | D3DFVF_DIFFUSE | D3DFVF_SPECULAR | D3DFVF_TEX1)

static HRESULT quad(float x0, float x1, float z, DWORD c) {
    Flat v[4] = {{x0, 0, z, 1, c, 0, 0, 0}, {x1, 0, z, 1, c, 0, 1, 0}, {x0, 64, z, 1, c, 0, 0, 1}, {x1, 64, z, 1, c, 0, 1, 1}};
    return IDirect3DDevice7_DrawPrimitive(dev, D3DPT_TRIANGLESTRIP, FLAT, v, 4, 0);
}

#define RS(s, v) IDirect3DDevice7_SetRenderState(dev, D3DRENDERSTATE_##s, v)
#define TSS(n, s, v) IDirect3DDevice7_SetTextureStageState(dev, n, D3DTSS_##s, v)

static HRESULT CALLBACK onDevice(LPSTR d, LPSTR n, LPD3DDEVICEDESC7 c, LPVOID p) {
    (void)d, (void)n, (void)p;
    if (c->dwMaxTextureWidth >= 256 && c->wMaxSimultaneousTextures >= 1)
        count++;
    return D3DENUMRET_OK;
}

static HRESULT CALLBACK onFormat(LPDDPIXELFORMAT f, LPVOID p) {
    (void)p;
    if (f->dwSize == sizeof *f)
        count++;
    return D3DENUMRET_OK;
}

static const char *devices(void) {
    OK(DirectDrawCreateEx(NULL, (void **)&dd, &IID_IDirectDraw7, NULL));
    OK(IDirectDraw7_SetCooperativeLevel(dd, NULL, DDSCL_NORMAL));
    OK(IDirectDraw7_QueryInterface(dd, &IID_IDirect3D7, (void **)&d3d));
    OK(IDirect3D7_EnumDevices(d3d, onDevice, NULL));
    CHECK(count == 3, "%d devices", count);
    count = 0;
    OK(IDirect3D7_EnumZBufferFormats(d3d, &IID_IDirect3DHALDevice, onFormat, NULL));
    CHECK(count >= 3, "%d depth formats", count);
    DDPIXELFORMAT f = X8;
    target = make(64, 64, DDSCAPS_OFFSCREENPLAIN | DDSCAPS_3DDEVICE, 0, &f, 0);
    CHECK(target, "target %lx", hr);
    DDPIXELFORMAT z = {sizeof z, DDPF_ZBUFFER | DDPF_STENCILBUFFER, 0, {32}, {8}, {0xFFFFFF}, {0xFF000000}, {0}};
    depth = make(64, 64, DDSCAPS_ZBUFFER, 0, &z, 0);
    CHECK(depth, "depth %lx", hr);
    OK(IDirectDrawSurface7_AddAttachedSurface(target, depth));
    CHECK(IDirect3D7_CreateDevice(d3d, &IID_IUnknown, target, &dev) != D3D_OK, "a device of no kind");
    OK(IDirect3D7_CreateDevice(d3d, &IID_IDirect3DTnLHalDevice, target, &dev));
    D3DDEVICEDESC7 c;
    OK(IDirect3DDevice7_GetCaps(dev, &c));
    CHECK(IsEqualGUID(&c.deviceGUID, &IID_IDirect3DTnLHalDevice) && c.dwMaxActiveLights == 8, "caps");
    count = 0;
    OK(IDirect3DDevice7_EnumTextureFormats(dev, onFormat, NULL));
    CHECK(count >= 10, "%d texture formats", count);
    DWORD v = 0;
    OK(IDirect3DDevice7_GetRenderState(dev, D3DRENDERSTATE_ZENABLE, &v));
    CHECK(v == D3DZB_TRUE, "ZENABLE %lu", v);
    D3DVIEWPORT7 vp;
    OK(IDirect3DDevice7_GetViewport(dev, &vp));
    CHECK(vp.dwWidth == 64 && vp.dwHeight == 64 && vp.dvMaxZ == 1, "viewport");
    RS(CULLMODE, D3DCULL_NONE);
    return NULL;
}

static const char *pixels(void) {
    CHECK(quad(0, 64, 0, 0) == D3DERR_SCENE_NOT_IN_SCENE, "drawing without a scene");
    OK(IDirect3DDevice7_Clear(dev, 0, NULL, D3DCLEAR_TARGET | D3DCLEAR_ZBUFFER, 0x204060, 1, 0));
    CHECK(px(target, 5, 5) == 0x204060, "clear %lx", px(target, 5, 5));
    OK(IDirect3DDevice7_BeginScene(dev));
    CHECK(IDirect3DDevice7_BeginScene(dev) == D3DERR_SCENE_IN_SCENE, "two scenes");
    OK(quad(0, 32, 0.5f, 0xFFFF0000));
    OK(quad(16, 48, 0.7f, 0xFF00FF00));
    OK(IDirect3DDevice7_EndScene(dev));
    CHECK(px(target, 20, 9) == 0xFF0000, "before %lx", px(target, 20, 9));
    CHECK(px(target, 31, 9) == 0xFF0000 && px(target, 32, 9) == 0x00FF00, "edge");
    CHECK(px(target, 48, 9) == 0x204060, "outside %lx", px(target, 48, 9));
    /* half-transparent blue over the scene: */
    RS(ALPHABLENDENABLE, TRUE);
    RS(SRCBLEND, D3DBLEND_SRCALPHA);
    RS(DESTBLEND, D3DBLEND_INVSRCALPHA);
    IDirect3DDevice7_BeginScene(dev);
    quad(0, 64, 0.1f, 0x800000FF);
    IDirect3DDevice7_EndScene(dev);
    CHECK(near_(px(target, 5, 5), 0x7F0080, 1), "blend %lx", px(target, 5, 5));
    RS(ALPHABLENDENABLE, FALSE);
    /* clear a rectangle: */
    D3DRECT r = {{8}, {8}, {16}, {16}};
    OK(IDirect3DDevice7_Clear(dev, 1, &r, D3DCLEAR_TARGET, 0xFFFFFF, 1, 0));
    CHECK(px(target, 8, 8) == 0xFFFFFF && px(target, 15, 15) == 0xFFFFFF && px(target, 16, 16) != 0xFFFFFF && px(target, 7, 8) != 0xFFFFFF, "cleared rectangle");
    return NULL;
}

static const char *stencils(void) {
    OK(IDirect3DDevice7_Clear(dev, 0, NULL, 7, 0, 1, 0));
    RS(STENCILENABLE, TRUE);
    RS(STENCILREF, 1);
    RS(STENCILPASS, D3DSTENCILOP_REPLACE);
    IDirect3DDevice7_BeginScene(dev);
    quad(0, 32, 0.9f, 0xFF101010);
    RS(STENCILFUNC, D3DCMP_EQUAL);
    RS(STENCILPASS, D3DSTENCILOP_KEEP);
    quad(0, 64, 0.5f, 0xFFEEEEEE);
    IDirect3DDevice7_EndScene(dev);
    RS(STENCILENABLE, FALSE);
    RS(STENCILFUNC, D3DCMP_ALWAYS);
    CHECK(px(target, 5, 5) == 0xEEEEEE && px(target, 40, 5) == 0, "stencil %lx %lx", px(target, 5, 5), px(target, 40, 5));
    return NULL;
}

static const char *textures(void) {
    DDPIXELFORMAT f = A8;
    LPDIRECTDRAWSURFACE7 t = make(16, 16, DDSCAPS_TEXTURE | DDSCAPS_MIPMAP | DDSCAPS_COMPLEX, DDSCAPS2_TEXTUREMANAGE, &f, 0);
    CHECK(t, "texture %lx", hr);
    DDSURFACEDESC2 d;
    memset(&d, 0, sizeof d);
    d.dwSize = sizeof d;
    OK(IDirectDrawSurface7_GetSurfaceDesc(t, &d));
    CHECK(d.dwMipMapCount == 5, "%lu levels", d.dwMipMapCount);
    paint(t, 0xFFFF0000, 0xFF0000FF);
    DDSCAPS2 want = {DDSCAPS_TEXTURE | DDSCAPS_MIPMAP, 0, 0, {0}};
    LPDIRECTDRAWSURFACE7 l = t, n = NULL;
    IDirectDrawSurface7_AddRef(l);
    int levels = 1;
    while (IDirectDrawSurface7_GetAttachedSurface(l, &want, &n) == DD_OK) {
        paint(n, 0xFF00FF00, 0xFF00FF00);
        IDirectDrawSurface7_Release(l);
        l = n;
        levels++;
    }
    IDirectDrawSurface7_Release(l);
    CHECK(levels == 5, "%d levels attached", levels);
    OK(IDirect3DDevice7_SetTexture(dev, 0, t));
    TSS(0, MIPFILTER, D3DTFP_POINT);
    RS(ZENABLE, FALSE);
    IDirect3DDevice7_BeginScene(dev);
    quad(0, 64, 0, 0xFF808080);
    IDirect3DDevice7_EndScene(dev);
    CHECK(near_(px(target, 10, 10), 0x800000, 1) && near_(px(target, 50, 10), 0x80, 1), "modulated %lx %lx", px(target, 10, 10), px(target, 50, 10));
    /* drawn smaller, from a green mip level: */
    IDirect3DDevice7_BeginScene(dev);
    Flat v[4] = {{0, 0, 0, 1, ~0u, 0, 0, 0}, {4, 0, 0, 1, ~0u, 0, 1, 0}, {0, 4, 0, 1, ~0u, 0, 0, 1}, {4, 4, 0, 1, ~0u, 0, 1, 1}};
    IDirect3DDevice7_DrawPrimitive(dev, D3DPT_TRIANGLESTRIP, FLAT, v, 4, 0);
    IDirect3DDevice7_EndScene(dev);
    CHECK(px(target, 1, 1) == 0x00FF00, "smaller level %lx", px(target, 1, 1));
    /* texture changed after a draw in the scene: */
    TSS(0, MIPFILTER, D3DTFP_NONE);
    paint(t, 0xFFFFFFFF, 0xFF000000);
    IDirect3DDevice7_BeginScene(dev);
    quad(0, 64, 0, 0xFFFFFFFF);
    paint(t, 0xFF123456, 0xFF123456);
    IDirect3DDevice7_EndScene(dev);
    CHECK(px(target, 10, 10) == 0xFFFFFF && px(target, 50, 10) == 0, "before the change: %lx", px(target, 10, 10));
    /* source color key: */
    DDCOLORKEY key = {0xFF123456, 0xFF123456};
    paint(t, 0xFF123456, 0xFFABCDEF);
    OK(IDirectDrawSurface7_SetColorKey(t, DDCKEY_SRCBLT, &key));
    RS(COLORKEYENABLE, TRUE);
    IDirect3DDevice7_Clear(dev, 0, NULL, D3DCLEAR_TARGET, 0x777777, 1, 0);
    IDirect3DDevice7_BeginScene(dev);
    quad(0, 64, 0, 0xFFFFFFFF);
    IDirect3DDevice7_EndScene(dev);
    RS(COLORKEYENABLE, FALSE);
    CHECK(px(target, 10, 10) == 0x777777 && px(target, 50, 10) == 0xABCDEF, "color key %lx %lx", px(target, 10, 10), px(target, 50, 10));
    LPDIRECTDRAWSURFACE7 got = NULL;
    OK(IDirect3DDevice7_GetTexture(dev, 0, &got));
    CHECK(got == t, "GetTexture");
    IDirectDrawSurface7_Release(got);
    IDirect3DDevice7_SetTexture(dev, 0, NULL);
    CHECK(IDirectDrawSurface7_Release(t) == 0, "texture held");
    /* DXT1 block, red left and blue right: */
    DDPIXELFORMAT x = {sizeof x, DDPF_FOURCC, FOURCC_DXT1, {0}, {0}, {0}, {0}, {0}};
    t = make(4, 4, DDSCAPS_TEXTURE, 0, &x, 0);
    CHECK(t, "DXT1 %lx", hr);
    OK(IDirectDrawSurface7_Lock(t, NULL, &d, DDLOCK_WAIT, NULL));
    static const BYTE block[8] = {0x00, 0xF8, 0x1F, 0x00, 0x50, 0x50, 0x50, 0x50};
    memcpy(d.lpSurface, block, 8);
    IDirectDrawSurface7_Unlock(t, NULL);
    IDirect3DDevice7_SetTexture(dev, 0, t);
    IDirect3DDevice7_BeginScene(dev);
    quad(0, 64, 0, 0xFFFFFFFF);
    IDirect3DDevice7_EndScene(dev);
    CHECK(px(target, 10, 10) == 0xFF0000 && px(target, 50, 10) == 0x0000FF, "DXT1 %lx %lx", px(target, 10, 10), px(target, 50, 10));
    IDirect3DDevice7_SetTexture(dev, 0, NULL);
    IDirectDrawSurface7_Release(t);
    return NULL;
}

static D3DMATRIX unit(void) {
    D3DMATRIX m;
    memset(&m, 0, sizeof m);
    m._11 = m._22 = m._33 = m._44 = 1;
    return m;
}

typedef struct {
    float x, y, z, nx, ny, nz;
} Lit;

static const char *lights(void) {
    D3DMATRIX m = unit();
    IDirect3DDevice7_SetTransform(dev, D3DTRANSFORMSTATE_WORLD, &m);
    IDirect3DDevice7_SetTransform(dev, D3DTRANSFORMSTATE_VIEW, &m);
    m._33 = 100.0f / 99;
    m._34 = 1;
    m._43 = -100.0f / 99;
    m._44 = 0;
    OK(IDirect3DDevice7_SetTransform(dev, D3DTRANSFORMSTATE_PROJECTION, &m));
    D3DMATERIAL7 mat;
    memset(&mat, 0, sizeof mat);
    mat.diffuse.r = 1;
    mat.diffuse.g = 0.5f;
    mat.ambient.b = 1;
    OK(IDirect3DDevice7_SetMaterial(dev, &mat));
    D3DLIGHT7 l;
    memset(&l, 0, sizeof l);
    l.dltType = D3DLIGHT_DIRECTIONAL;
    l.dcvDiffuse.r = l.dcvDiffuse.g = l.dcvDiffuse.b = 1;
    l.dvDirection.z = 1;
    OK(IDirect3DDevice7_SetLight(dev, 0, &l));
    OK(IDirect3DDevice7_LightEnable(dev, 0, TRUE));
    RS(AMBIENT, 0x404040);
    Lit v[4] = {{-2, 2, 2, 0, 0, -1}, {2, 2, 2, 0, 0, -1}, {-2, -2, 2, 0, 0, -1}, {2, -2, 2, 0, 0, -1}};
    IDirect3DDevice7_BeginScene(dev);
    OK(IDirect3DDevice7_DrawPrimitive(dev, D3DPT_TRIANGLESTRIP, D3DFVF_XYZ | D3DFVF_NORMAL, v, 4, 0));
    IDirect3DDevice7_EndScene(dev);
    CHECK(near_(px(target, 32, 32), 0xFF8040, 1), "directional %lx", px(target, 32, 32));
    /* point light in front of the center, dimmer at the corners: */
    l.dltType = D3DLIGHT_POINT;
    l.dvPosition.z = 1;
    l.dvRange = 100;
    l.dvAttenuation0 = 1;
    IDirect3DDevice7_SetLight(dev, 0, &l);
    WORD idx[6 * 256];
    static Lit g[17 * 17];
    int n = 0;
    for (int j = 0; j <= 16; j++)
        for (int i = 0; i <= 16; i++) {
            Lit q = {(i - 8) / 4.0f, (8 - j) / 4.0f, 2, 0, 0, -1};
            g[j * 17 + i] = q;
            if (i < 16 && j < 16) {
                WORD a = j * 17 + i, b[6] = {a, a + 1, a + 17, a + 1, a + 18, a + 17};
                memcpy(idx + n, b, sizeof b);
                n += 6;
            }
        }
    IDirect3DDevice7_BeginScene(dev);
    OK(IDirect3DDevice7_DrawIndexedPrimitive(dev, D3DPT_TRIANGLELIST, D3DFVF_XYZ | D3DFVF_NORMAL, g, 17 * 17, idx, n, 0));
    IDirect3DDevice7_EndScene(dev);
    CHECK(near_(px(target, 32, 32), 0xFF8040, 3), "point, middle %lx", px(target, 32, 32));
    /* corner, lit at cos = 1/3: */
    CHECK(near_(px(target, 0, 0), 0x552A40, 6), "point, corner %lx", px(target, 0, 0));
    /* the same mesh from a vertex buffer: */
    D3DVERTEXBUFFERDESC vd = {sizeof vd, 0, D3DFVF_XYZ | D3DFVF_NORMAL, 17 * 17};
    LPDIRECT3DVERTEXBUFFER7 vb = NULL;
    OK(IDirect3D7_CreateVertexBuffer(d3d, &vd, &vb, 0));
    void *p = NULL;
    DWORD size = 0;
    OK(IDirect3DVertexBuffer7_Lock(vb, DDLOCK_WAIT, &p, &size));
    CHECK(size == sizeof g, "buffer of %lu", size);
    memcpy(p, g, sizeof g);
    IDirect3DVertexBuffer7_Unlock(vb);
    DWORD before = px(target, 12, 20);
    IDirect3DDevice7_Clear(dev, 0, NULL, 7, 0, 1, 0);
    IDirect3DDevice7_BeginScene(dev);
    OK(IDirect3DDevice7_DrawIndexedPrimitiveVB(dev, D3DPT_TRIANGLELIST, vb, 0, 17 * 17, idx, n, 0));
    IDirect3DDevice7_EndScene(dev);
    CHECK(px(target, 12, 20) == before, "from a buffer %lx, not %lx", px(target, 12, 20), before);
    /* transformed and lit into a TL buffer: */
    vd.dwFVF = D3DFVF_TLVERTEX;
    LPDIRECT3DVERTEXBUFFER7 out = NULL;
    OK(IDirect3D7_CreateVertexBuffer(d3d, &vd, &out, 0));
    OK(IDirect3DVertexBuffer7_ProcessVertices(out, D3DVOP_TRANSFORM | D3DVOP_LIGHT, 0, 17 * 17, vb, 0, dev, 0));
    IDirect3DVertexBuffer7_Lock(out, DDLOCK_WAIT, &p, NULL);
    D3DTLVERTEX *tl = (D3DTLVERTEX *)p + 8 * 17 + 8;
    CHECK(fabsf(tl->sx - 32) < 0.01f && fabsf(tl->sy - 32) < 0.01f && fabsf(tl->rhw - 0.5f) < 0.001f && near_(tl->color, 0xFF8040, 1), "processed: %f %f %lx", tl->sx, tl->sy, tl->color);
    IDirect3DVertexBuffer7_Unlock(out);
    CHECK(IDirect3DVertexBuffer7_Release(vb) == 0 && IDirect3DVertexBuffer7_Release(out) == 0, "buffers held");
    /* spheres inside, crossing, and outside the frustum: */
    D3DVECTOR c[3] = {{{0}, {0}, {5}}, {{5}, {0}, {5}}, {{50}, {0}, {5}}};
    float r[3] = {1, 1, 1};
    DWORD see[3];
    OK(IDirect3DDevice7_ComputeSphereVisibility(dev, c, r, 3, 0, see));
    CHECK(see[0] == 0 && (see[1] & 3) == 1 && (see[2] & 3) == 2, "spheres %lx %lx %lx", see[0], see[1], see[2]);
    return NULL;
}

static const char *blocks(void) {
    DWORD h = 0, all = 0, v = 0;
    OK(IDirect3DDevice7_CreateStateBlock(dev, D3DSBT_ALL, &all));
    OK(IDirect3DDevice7_BeginStateBlock(dev));
    RS(AMBIENT, 0x123456);
    TSS(0, ADDRESS, D3DTADDRESS_CLAMP);
    OK(IDirect3DDevice7_EndStateBlock(dev, &h));
    IDirect3DDevice7_GetRenderState(dev, D3DRENDERSTATE_AMBIENT, &v);
    CHECK(v == 0x404040, "recorded, not set: %lx", v);
    OK(IDirect3DDevice7_ApplyStateBlock(dev, h));
    IDirect3DDevice7_GetRenderState(dev, D3DRENDERSTATE_AMBIENT, &v);
    CHECK(v == 0x123456, "applied: %lx", v);
    IDirect3DDevice7_GetTextureStageState(dev, 0, D3DTSS_ADDRESSV, &v);
    CHECK(v == D3DTADDRESS_CLAMP, "stage state: %lu", v);
    OK(IDirect3DDevice7_ApplyStateBlock(dev, all));
    IDirect3DDevice7_GetRenderState(dev, D3DRENDERSTATE_AMBIENT, &v);
    CHECK(v == 0x404040, "as before: %lx", v);
    OK(IDirect3DDevice7_DeleteStateBlock(dev, h));
    OK(IDirect3DDevice7_DeleteStateBlock(dev, all));
    CHECK(IDirect3DDevice7_ApplyStateBlock(dev, h) == D3DERR_INVALIDSTATEBLOCK, "a deleted block");
    return NULL;
}

/* Cube map of six colors, indexed by the camera-space normal */
static const char *cubes(void) {
    static const DWORD faces[6] = {DDSCAPS2_CUBEMAP_POSITIVEX, DDSCAPS2_CUBEMAP_NEGATIVEX, DDSCAPS2_CUBEMAP_POSITIVEY, DDSCAPS2_CUBEMAP_NEGATIVEY, DDSCAPS2_CUBEMAP_POSITIVEZ, DDSCAPS2_CUBEMAP_NEGATIVEZ};
    static const DWORD colors[6] = {0xFFFF0000, 0xFF00FF00, 0xFF0000FF, 0xFFFFFF00, 0xFFFF00FF, 0xFF00FFFF};
    DDPIXELFORMAT f = A8;
    LPDIRECTDRAWSURFACE7 t = make(8, 8, DDSCAPS_TEXTURE | DDSCAPS_COMPLEX, DDSCAPS2_CUBEMAP | DDSCAPS2_CUBEMAP_ALLFACES, &f, 0);
    CHECK(t, "cube %lx", hr);
    paint(t, colors[0], colors[0]);
    for (int i = 1; i < 6; i++) {
        DDSCAPS2 want = {DDSCAPS_TEXTURE, DDSCAPS2_CUBEMAP | faces[i], 0, {0}};
        LPDIRECTDRAWSURFACE7 s = NULL;
        OK(IDirectDrawSurface7_GetAttachedSurface(t, &want, &s));
        paint(s, colors[i], colors[i]);
        IDirectDrawSurface7_Release(s);
    }
    RS(LIGHTING, FALSE);
    IDirect3DDevice7_SetTexture(dev, 0, t);
    TSS(0, TEXCOORDINDEX, D3DTSS_TCI_CAMERASPACENORMAL);
    TSS(0, TEXTURETRANSFORMFLAGS, D3DTTFF_COUNT3);
    static const float dir[6][3] = {{1, 0, 0}, {-1, 0, 0}, {0, 1, 0}, {0, -1, 0}, {0, 0, 1}, {0, 0, -1}};
    for (int i = 0; i < 6; i++) {
        Lit v[4];
        for (int k = 0; k < 4; k++) {
            Lit q = {k & 1 ? 2 : -2, k & 2 ? -2 : 2, 2, dir[i][0], dir[i][1], dir[i][2]};
            v[k] = q;
        }
        IDirect3DDevice7_BeginScene(dev);
        IDirect3DDevice7_DrawPrimitive(dev, D3DPT_TRIANGLESTRIP, D3DFVF_XYZ | D3DFVF_NORMAL, v, 4, 0);
        IDirect3DDevice7_EndScene(dev);
        CHECK(px(target, 32, 32) == (colors[i] & 0xFFFFFF), "face %d: %lx", i, px(target, 32, 32));
    }
    TSS(0, TEXCOORDINDEX, 0);
    TSS(0, TEXTURETRANSFORMFLAGS, D3DTTFF_DISABLE);
    IDirect3DDevice7_SetTexture(dev, 0, NULL);
    CHECK(IDirectDrawSurface7_Release(t) == 0, "cube held");
    return NULL;
}

static const char *released(void) {
    LPDIRECT3D7 q = NULL;
    OK(IDirect3DDevice7_GetDirect3D(dev, &q));
    CHECK(q == d3d, "GetDirect3D");
    IDirect3D7_Release(q);
    CHECK(IDirect3DDevice7_Release(dev) == 0, "device held");
    CHECK(IDirectDrawSurface7_Release(target) == 0, "target held");
    CHECK(IDirectDrawSurface7_Release(depth) == 0, "depth held");
    CHECK(IDirect3D7_Release(d3d) != 0, "Direct3D gone");
    CHECK(IDirectDraw7_Release(dd) == 0, "DirectDraw held");
    return NULL;
}

static const struct wt_case cases[] = {CASE(devices), CASE(pixels), CASE(stencils), CASE(textures), CASE(lights), CASE(blocks), CASE(cubes), CASE(released)};

int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR c, int d) {
    (void)a, (void)b, (void)c, (void)d;
    return wt_main("D3D7", cases, COUNT(cases));
}
