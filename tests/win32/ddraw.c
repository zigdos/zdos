/* DDRAW: DDRAW.ZDL's DirectDraw 7 as an older game uses it, without a
   window: surfaces, blits, a palette, GDI on a surface (full screen:
   compiled only) */
#define INITGUID
#include <windows.h>
#include <ddraw.h>
#include <stdio.h>
#include <string.h>
#include "wt.h"
#include "zdos.h"

ZDOS_PROGRAM_FLAGS(0); /* a text program */

#define fail(w) why("%s", w)

static int modes;

static HRESULT WINAPI onMode(LPDDSURFACEDESC2 d, LPVOID ctx) {
    (void)ctx;
    if (d->dwWidth && d->dwHeight && d->ddpfPixelFormat.dwRGBBitCount)
        modes++;
    return DDENUMRET_OK;
}

static LPDIRECTDRAWSURFACE7 make(LPDIRECTDRAW7 dd, DWORD w, DWORD h, DWORD bpp) {
    DDSURFACEDESC2 sd;
    memset(&sd, 0, sizeof sd);
    sd.dwSize = sizeof sd;
    sd.dwFlags = DDSD_CAPS | DDSD_WIDTH | DDSD_HEIGHT | DDSD_PIXELFORMAT;
    sd.ddsCaps.dwCaps = DDSCAPS_OFFSCREENPLAIN | DDSCAPS_SYSTEMMEMORY;
    sd.dwWidth = w;
    sd.dwHeight = h;
    sd.ddpfPixelFormat.dwSize = sizeof sd.ddpfPixelFormat;
    sd.ddpfPixelFormat.dwRGBBitCount = bpp;
    if (bpp == 8) {
        sd.ddpfPixelFormat.dwFlags = DDPF_RGB | DDPF_PALETTEINDEXED8;
    } else {
        sd.ddpfPixelFormat.dwFlags = DDPF_RGB;
        sd.ddpfPixelFormat.dwRBitMask = 0xFF0000;
        sd.ddpfPixelFormat.dwGBitMask = 0x00FF00;
        sd.ddpfPixelFormat.dwBBitMask = 0x0000FF;
    }
    LPDIRECTDRAWSURFACE7 s = NULL;
    if (IDirectDraw7_CreateSurface(dd, &sd, &s, NULL) != DD_OK)
        return NULL;
    return s;
}

/* A 32-bit surface's pixel (its colour bits) */
static DWORD px(LPDIRECTDRAWSURFACE7 s, int x, int y) {
    DDSURFACEDESC2 sd;
    memset(&sd, 0, sizeof sd);
    sd.dwSize = sizeof sd;
    if (IDirectDrawSurface7_Lock(s, NULL, &sd, DDLOCK_WAIT | DDLOCK_READONLY, NULL) != DD_OK)
        return 0xDEADBEEF;
    DWORD v = ((DWORD *)((BYTE *)sd.lpSurface + y * sd.lPitch))[x] & 0xFFFFFF;
    IDirectDrawSurface7_Unlock(s, NULL);
    return v;
}

static HRESULT fill(LPDIRECTDRAWSURFACE7 s, RECT *r, DWORD c) {
    DDBLTFX fx;
    memset(&fx, 0, sizeof fx);
    fx.dwSize = sizeof fx;
    fx.dwFillColor = c;
    return IDirectDrawSurface7_Blt(s, r, NULL, NULL, DDBLT_COLORFILL | DDBLT_WAIT, &fx);
}

/* Full screen with a flip chain, a window's primary with a clipper:
   never run here */
static int screens(LPDIRECTDRAW7 dd, HWND hwnd) {
    if (IDirectDraw7_SetCooperativeLevel(dd, hwnd, DDSCL_EXCLUSIVE | DDSCL_FULLSCREEN) != DD_OK)
        return 0;
    IDirectDraw7_SetDisplayMode(dd, 640, 480, 8, 0, 0);
    DDSURFACEDESC2 sd;
    memset(&sd, 0, sizeof sd);
    sd.dwSize = sizeof sd;
    sd.dwFlags = DDSD_CAPS | DDSD_BACKBUFFERCOUNT;
    sd.ddsCaps.dwCaps = DDSCAPS_PRIMARYSURFACE | DDSCAPS_FLIP | DDSCAPS_COMPLEX;
    sd.dwBackBufferCount = 1;
    LPDIRECTDRAWSURFACE7 front = NULL, back = NULL;
    if (IDirectDraw7_CreateSurface(dd, &sd, &front, NULL) != DD_OK)
        return 0;
    DDSCAPS2 caps = {DDSCAPS_BACKBUFFER, 0, 0, {0}};
    IDirectDrawSurface7_GetAttachedSurface(front, &caps, &back);
    LPDIRECTDRAWGAMMACONTROL gamma = NULL;
    if (IDirectDrawSurface7_QueryInterface(front, &IID_IDirectDrawGammaControl, (void **)&gamma) == DD_OK) {
        DDGAMMARAMP ramp;
        IDirectDrawGammaControl_GetGammaRamp(gamma, 0, &ramp);
        IDirectDrawGammaControl_SetGammaRamp(gamma, 0, &ramp);
        IDirectDrawGammaControl_Release(gamma);
    }
    for (int i = 0; i < 60; i++) {
        RECT r = {i, i, i + 100, i + 100};
        fill(back, &r, (DWORD)i);
        IDirectDrawSurface7_Flip(front, NULL, DDFLIP_WAIT);
    }
    IDirectDrawSurface7_Release(back);
    IDirectDrawSurface7_Release(front);
    IDirectDraw7_RestoreDisplayMode(dd);
    IDirectDraw7_SetCooperativeLevel(dd, hwnd, DDSCL_NORMAL);
    memset(&sd, 0, sizeof sd);
    sd.dwSize = sizeof sd;
    sd.dwFlags = DDSD_CAPS;
    sd.ddsCaps.dwCaps = DDSCAPS_PRIMARYSURFACE;
    if (IDirectDraw7_CreateSurface(dd, &sd, &front, NULL) != DD_OK)
        return 0;
    LPDIRECTDRAWCLIPPER c = NULL;
    IDirectDraw7_CreateClipper(dd, 0, &c, NULL);
    IDirectDrawClipper_SetHWnd(c, 0, hwnd);
    IDirectDrawSurface7_SetClipper(front, c);
    POINT o = {0, 0};
    ClientToScreen(hwnd, &o);
    RECT r = {o.x, o.y, o.x + 50, o.y + 50};
    fill(front, &r, 0xFF0000);
    IDirectDrawClipper_Release(c);
    IDirectDrawSurface7_Release(front);
    return 1;
}

static const char *surfaces(void) {
    LPDIRECTDRAW7 dd = NULL;
    if (DirectDrawCreateEx(NULL, (void **)&dd, &IID_IDirectDraw7, NULL) != DD_OK || !dd)
        return fail("DirectDrawCreateEx");
    if (IDirectDraw7_SetCooperativeLevel(dd, NULL, DDSCL_NORMAL) != DD_OK)
        return fail("SetCooperativeLevel");
    if (IDirectDraw7_EnumDisplayModes(dd, 0, NULL, NULL, onMode) != DD_OK || modes == 0)
        return fail("EnumDisplayModes");
    DDCAPS hal, hel;
    memset(&hal, 0, sizeof hal);
    memset(&hel, 0, sizeof hel);
    hal.dwSize = hel.dwSize = sizeof hal;
    if (IDirectDraw7_GetCaps(dd, &hal, &hel) != DD_OK || !(hal.dwCaps & DDCAPS_BLT) || !(hel.dwCKeyCaps & DDCKEYCAPS_SRCBLT))
        return fail("GetCaps");
    DDSURFACEDESC2 mode;
    memset(&mode, 0, sizeof mode);
    mode.dwSize = sizeof mode;
    if (IDirectDraw7_GetDisplayMode(dd, &mode) != DD_OK || mode.dwWidth == 0)
        return fail("GetDisplayMode");

    /* LOCK AND WRITE */
    LPDIRECTDRAWSURFACE7 s32 = make(dd, 64, 32, 32), s8 = make(dd, 16, 16, 8), src = make(dd, 8, 8, 32);
    if (!s32 || !s8 || !src)
        return fail("CreateSurface");
    DDSURFACEDESC2 sd;
    memset(&sd, 0, sizeof sd);
    sd.dwSize = sizeof sd;
    if (IDirectDrawSurface7_Lock(s32, NULL, &sd, DDLOCK_WAIT | DDLOCK_WRITEONLY, NULL) != DD_OK || !sd.lpSurface || sd.lPitch < 64 * 4)
        return fail("Lock");
    for (int y = 0; y < 32; y++)
        for (int x = 0; x < 64; x++)
            ((DWORD *)((BYTE *)sd.lpSurface + y * sd.lPitch))[x] = (DWORD)(x + y * 256);
    if (IDirectDrawSurface7_Unlock(s32, NULL) != DD_OK)
        return fail("Unlock");
    if (px(s32, 3, 2) != 3 + 2 * 256 || px(s32, 63, 31) != 63 + 31 * 256)
        return fail("Lock read back");
    if (IDirectDrawSurface7_Unlock(s32, NULL) != DDERR_NOTLOCKED)
        return fail("Unlock unlocked");

    /* COLOUR FILL */
    RECT r = {4, 4, 12, 12};
    if (fill(s32, &r, 0xFF8000) != DD_OK || px(s32, 5, 5) != 0xFF8000 || px(s32, 11, 11) != 0xFF8000 || px(s32, 12, 12) != 12 + 12 * 256)
        return fail("Blt COLORFILL");
    RECT out = {60, 0, 70, 4};
    if (fill(s32, &out, 0) != DDERR_INVALIDRECT)
        return fail("Blt outside");

    /* SOURCE COLOUR KEY */
    RECT left = {0, 0, 4, 8}, right = {4, 0, 8, 8};
    fill(src, &left, 0x123456);
    fill(src, &right, 0xABCDEF);
    DDCOLORKEY key = {0x123456, 0x123456};
    if (IDirectDrawSurface7_SetColorKey(src, DDCKEY_SRCBLT, &key) != DD_OK)
        return fail("SetColorKey");
    fill(s32, NULL, 0x111111);
    if (IDirectDrawSurface7_BltFast(s32, 20, 0, src, NULL, DDBLTFAST_SRCCOLORKEY | DDBLTFAST_WAIT) != DD_OK)
        return fail("BltFast");
    if (px(s32, 21, 1) != 0x111111 || px(s32, 26, 1) != 0xABCDEF)
        return fail("BltFast colour key");
    DDCOLORKEY back;
    if (IDirectDrawSurface7_GetColorKey(src, DDCKEY_SRCBLT, &back) != DD_OK || back.dwColorSpaceLowValue != 0x123456)
        return fail("GetColorKey");

    /* STRETCHED (2x) */
    RECT big = {0, 16, 16, 32};
    if (IDirectDrawSurface7_Blt(s32, &big, src, NULL, DDBLT_WAIT, NULL) != DD_OK)
        return fail("Blt stretch");
    if (px(s32, 0, 16) != 0x123456 || px(s32, 7, 20) != 0x123456 || px(s32, 8, 20) != 0xABCDEF || px(s32, 15, 31) != 0xABCDEF || px(s32, 16, 16) != 0x111111)
        return fail("Blt stretch pixels");
    DDBLTFX fx;
    memset(&fx, 0, sizeof fx);
    fx.dwSize = sizeof fx;
    fx.dwDDFX = DDBLTFX_MIRRORLEFTRIGHT;
    RECT mir = {40, 0, 48, 8};
    if (IDirectDrawSurface7_Blt(s32, &mir, src, NULL, DDBLT_DDFX | DDBLT_WAIT, &fx) != DD_OK || px(s32, 40, 0) != 0xABCDEF || px(s32, 47, 0) != 0x123456)
        return fail("Blt mirror");

    /* PALETTE */
    PALETTEENTRY e[256];
    memset(e, 0, sizeof e);
    e[5].peRed = 10, e[5].peGreen = 20, e[5].peBlue = 30;
    LPDIRECTDRAWPALETTE pal = NULL;
    if (IDirectDraw7_CreatePalette(dd, DDPCAPS_8BIT | DDPCAPS_ALLOW256, e, &pal, NULL) != DD_OK || !pal)
        return fail("CreatePalette");
    if (IDirectDrawSurface7_SetPalette(s8, pal) != DD_OK)
        return fail("SetPalette");
    if (IDirectDrawSurface7_SetPalette(s32, pal) != DDERR_NOTPALETTIZED)
        return fail("SetPalette 32-bit");
    PALETTEENTRY g = {0, 0, 0, 0};
    if (IDirectDrawPalette_GetEntries(pal, 0, 5, 1, &g) != DD_OK || g.peRed != 10 || g.peGreen != 20 || g.peBlue != 30)
        return fail("GetEntries");
    LPDIRECTDRAWPALETTE got = NULL;
    if (IDirectDrawSurface7_GetPalette(s8, &got) != DD_OK || got != pal)
        return fail("GetPalette");
    IDirectDrawPalette_Release(got);

    /* GDI ON A SURFACE */
    fill(s32, NULL, 0xFFFFFF);
    HDC dc = NULL;
    if (IDirectDrawSurface7_GetDC(s32, &dc) != DD_OK || !dc)
        return fail("GetDC");
    RECT box = {2, 2, 6, 6};
    FillRect(dc, &box, (HBRUSH)GetStockObject(BLACK_BRUSH));
    SetBkMode(dc, TRANSPARENT);
    SetTextColor(dc, RGB(255, 0, 0));
    TextOutA(dc, 10, 4, "DDR", 3);
    if (IDirectDrawSurface7_ReleaseDC(s32, dc) != DD_OK)
        return fail("ReleaseDC");
    if (px(s32, 3, 3) != 0 || px(s32, 0, 0) != 0xFFFFFF)
        return fail("GetDC FillRect");
    int changed = 0;
    for (int y = 0; y < 32; y++)
        for (int x = 10; x < 64; x++)
            if (px(s32, x, y) != 0xFFFFFF)
                changed++;
    if (changed == 0)
        return fail("GetDC TextOut");

    /* CLIPPER */
    LPDIRECTDRAWCLIPPER clip = NULL;
    if (IDirectDraw7_CreateClipper(dd, 0, &clip, NULL) != DD_OK || !clip)
        return fail("CreateClipper");
    struct {
        RGNDATAHEADER h;
        RECT r[1];
    } rgn = {{sizeof(RGNDATAHEADER), RDH_RECTANGLES, 1, sizeof(RECT), {0, 0, 8, 8}}, {{0, 0, 8, 8}}};
    if (IDirectDrawClipper_SetClipList(clip, (LPRGNDATA)&rgn, 0) != DD_OK)
        return fail("SetClipList");
    DWORD size = 0;
    if (IDirectDrawClipper_GetClipList(clip, NULL, NULL, &size) != DD_OK || size != sizeof rgn)
        return fail("GetClipList");
    if (IDirectDrawSurface7_SetClipper(s32, clip) != DD_OK)
        return fail("SetClipper");
    fill(s32, NULL, 0x777777);
    if (px(s32, 2, 2) != 0x777777 || px(s32, 60, 28) != 0xFFFFFF)
        return fail("clipped Blt");
    if (IDirectDrawSurface7_BltFast(s32, 0, 0, src, NULL, 0) != DDERR_BLTFASTCANTCLIP)
        return fail("BltFast with a clipper");
    IDirectDrawSurface7_SetClipper(s32, NULL);
    IDirectDrawClipper_Release(clip);

    /* OLDER INTERFACES */
    LPDIRECTDRAW dd1 = NULL;
    if (IDirectDraw7_QueryInterface(dd, &IID_IDirectDraw, (void **)&dd1) != DD_OK || !dd1)
        return fail("QueryInterface IDirectDraw");
    if (IDirectDraw_Release(dd1) == 0)
        return fail("IDirectDraw Release");
    LPDIRECTDRAWSURFACE old = NULL;
    if (IDirectDrawSurface7_QueryInterface(s8, &IID_IDirectDrawSurface, (void **)&old) != DD_OK)
        return fail("QueryInterface IDirectDrawSurface");
    DDSURFACEDESC od;
    memset(&od, 0, sizeof od);
    od.dwSize = sizeof od;
    if (IDirectDrawSurface_GetSurfaceDesc(old, &od) != DD_OK || od.dwWidth != 16 || od.ddpfPixelFormat.dwRGBBitCount != 8)
        return fail("GetSurfaceDesc");
    IDirectDrawSurface_Release(old);
    void *d3d = NULL;
    if (IDirectDraw7_QueryInterface(dd, &IID_IDirectDrawPalette, &d3d) != E_NOINTERFACE)
        return fail("QueryInterface other");

    volatile int never = 0;
    if (never && !screens(dd, GetDesktopWindow()))
        return fail("screens");

    /* RELEASED */
    IDirectDrawPalette_Release(pal);
    IDirectDrawSurface7_Release(src);
    IDirectDrawSurface7_Release(s8);
    IDirectDrawSurface7_Release(s32);
    if (IDirectDraw7_Release(dd) != 0)
        return fail("Release");
    return NULL;
}

static const struct wt_case cases[] = {CASE(surfaces)};

int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR c, int d) {
    (void)a, (void)b, (void)c, (void)d;
    return wt_main("DDRAW", cases, COUNT(cases));
}
