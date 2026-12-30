/* GDI: GDI.ZDL as programs paint, on memory DCs read back by pixel:
   shapes and their edges, text and fonts, a DC's state and origins,
   stretching, DIB sections (8 and 32 bits), palettes, paths, fills,
   masks, regions, the display's and an information DC */
#include <windows.h>
#include <usp10.h>
#include "wt.h"
#include "zdos.h"

ZDOS_PROGRAM_FLAGS(0); /* a text program */

#define fail(w) why("%s", w)

#define RED RGB(255, 0, 0)
#define GREEN RGB(0, 255, 0)
#define BLUE RGB(0, 0, 255)
#define WHITE RGB(255, 255, 255)
#define BLACK RGB(0, 0, 0)

static int points;

static VOID CALLBACK count_point(int x, int y, LPARAM lp) {
    (void)x, (void)y, (void)lp;
    points++;
}

static void clear(HDC dc) {
    PatBlt(dc, 0, 0, 32, 32, WHITENESS);
}

static WORD ramp[3][256];

static int fonts;

static int CALLBACK count_font(const LOGFONTA *lf, const TEXTMETRICA *tm, DWORD kind, LPARAM lp) {
    (void)tm, (void)kind, (void)lp;
    if (lf->lfFaceName[0])
        fonts++;
    return 1;
}

/* A 64 x 64 32-bit memory DC, white; its bits in *bits */
static HDC canvas(DWORD **bits) {
    BITMAPINFO bi = {{sizeof(BITMAPINFOHEADER), 64, -64, 1, 32, BI_RGB, 0, 0, 0, 0, 0}};
    HDC dc = CreateCompatibleDC(NULL);
    HBITMAP bm = CreateDIBSection(dc, &bi, DIB_RGB_COLORS, (void **)bits, NULL, 0);
    SelectObject(dc, bm);
    PatBlt(dc, 0, 0, 64, 64, WHITENESS);
    return dc;
}

static void done(HDC dc) {
    HBITMAP bm = (HBITMAP)GetCurrentObject(dc, OBJ_BITMAP);
    DeleteDC(dc);
    DeleteObject(bm);
}

/* SHAPES: a rectangle's pen and brush, an ellipse, lines' ends */
static const char *shapes(void) {
    DWORD *bits;
    HDC dc = canvas(&bits);
    CHECK(GetDeviceCaps(dc, BITSPIXEL) == 32, "a DIB section DC's BITSPIXEL");
    HPEN pen = CreatePen(PS_SOLID, 1, BLUE);
    HBRUSH br = CreateSolidBrush(RED);
    HGDIOBJ op = SelectObject(dc, pen), ob = SelectObject(dc, br);
    CHECK(Rectangle(dc, 10, 10, 20, 20), "Rectangle");
    /* the outline inside the box, right and bottom outside it */
    CHECK(GetPixel(dc, 10, 10) == BLUE && GetPixel(dc, 19, 19) == BLUE && GetPixel(dc, 15, 15) == RED, "a rectangle's pen, brush");
    CHECK(GetPixel(dc, 20, 15) == WHITE && GetPixel(dc, 15, 20) == WHITE, "right and bottom outside");
    CHECK(Ellipse(dc, 30, 30, 50, 50), "Ellipse");
    CHECK(GetPixel(dc, 40, 40) == RED && GetPixel(dc, 31, 31) == WHITE, "an ellipse's middle and corner");
    MoveToEx(dc, 0, 5, NULL);
    CHECK(LineTo(dc, 10, 5), "LineTo");
    CHECK(GetPixel(dc, 0, 5) == BLUE && GetPixel(dc, 9, 5) == BLUE && GetPixel(dc, 10, 5) == WHITE, "a line without its end");
    POINT now;
    CHECK(GetCurrentPositionEx(dc, &now) && now.x == 10 && now.y == 5, "the current position");
    RECT r = {50, 0, 60, 10};
    CHECK(FillRect(dc, &r, (HBRUSH)GetStockObject(BLACK_BRUSH)) && GetPixel(dc, 55, 5) == BLACK, "FillRect");
    CHECK(bits[5 * 64 + 55] == 0, "the bits under the DC");
    SelectObject(dc, op);
    SelectObject(dc, ob);
    DeleteObject(pen);
    DeleteObject(br);
    done(dc);
    return NULL;
}

/* TEXT: a font made and measured, drawn, aligned */
static const char *text(void) {
    DWORD *bits;
    HDC dc = canvas(&bits);
    LOGFONTA lf = {0};
    lf.lfHeight = -16;
    strcpy(lf.lfFaceName, "Arial");
    HFONT f = CreateFontIndirectA(&lf);
    CHECK(f != NULL, "CreateFontIndirectA");
    HGDIOBJ of = SelectObject(dc, f);
    TEXTMETRICA tm;
    CHECK(GetTextMetricsA(dc, &tm) && tm.tmHeight >= 16 && tm.tmHeight < 30 && tm.tmAscent + tm.tmDescent == tm.tmHeight,
          "GetTextMetricsA: %ld", tm.tmHeight);
    SIZE wide, thin;
    CHECK(GetTextExtentPoint32A(dc, "WWW", 3, &wide) && GetTextExtentPoint32A(dc, "iii", 3, &thin) && wide.cx > thin.cx &&
              wide.cy == tm.tmHeight,
          "GetTextExtentPoint32A %ld %ld", wide.cx, thin.cx);
    char face[32];
    CHECK(GetTextFaceA(dc, sizeof face, face) > 0, "GetTextFaceA");
    SetTextColor(dc, BLACK);
    SetBkMode(dc, TRANSPARENT);
    RECT r = {0, 0, 64, 32};
    int h = DrawTextA(dc, "Hi", -1, &r, DT_CENTER | DT_VCENTER | DT_SINGLELINE);
    CHECK(h > 0, "DrawTextA");
    int dark = 0;
    for (int i = 0; i < 64 * 32; i++)
        dark += (bits[i] & 0xFFFFFF) != 0xFFFFFF;
    CHECK(dark > 10, "text drawn: %d pixels", dark);
    RECT calc = {0, 0, 0, 0};
    CHECK(DrawTextA(dc, "one\ntwo", -1, &calc, DT_CALCRECT) && calc.bottom >= 2 * tm.tmHeight, "DT_CALCRECT's two lines");
    CHECK(SetTextAlign(dc, TA_RIGHT | TA_BOTTOM) == TA_LEFT && GetTextAlign(dc) == (TA_RIGHT | TA_BOTTOM), "SetTextAlign");
    CHECK(TextOutA(dc, 60, 60, "x", 1), "TextOutA");
    SelectObject(dc, of);
    DeleteObject(f);
    HGDIOBJ sys = GetStockObject(DEFAULT_GUI_FONT);
    LOGFONTA got;
    CHECK(sys && GetObjectA(sys, sizeof got, &got) == sizeof got && got.lfFaceName[0], "DEFAULT_GUI_FONT");
    done(dc);
    return NULL;
}

/* UNISCRIBE: a line laid out as an editor does: runs, shaped and
   placed, caret positions and back, word starts, drawn */
static const char *uniscribe(void) {
    DWORD *bits;
    HDC dc = canvas(&bits);
    LOGFONTW lf = {0};
    lf.lfHeight = -14;
    wcscpy(lf.lfFaceName, L"Arial");
    HFONT f = CreateFontIndirectW(&lf);
    HGDIOBJ of = SelectObject(dc, f);
    const WCHAR *s = L"Hi \x043C\x0438\x0440 7";
    int n = (int)wcslen(s);
    SCRIPT_ITEM items[8];
    int count = 0;
    CHECK(ScriptItemize(s, n, 7, NULL, NULL, items, &count) == S_OK && count >= 2 && items[count].iCharPos == n,
          "ScriptItemize: %d runs", count);
    SCRIPT_CACHE cache = NULL;
    int total = 0;
    for (int k = 0; k < count; k++) {
        int at = items[k].iCharPos, len = items[k + 1].iCharPos - at;
        WORD glyphs[16], clusters[16];
        SCRIPT_VISATTR attrs[16];
        int ng = 0, adv[16];
        GOFFSET offs[16];
        ABC abc;
        CHECK(ScriptShape(dc, &cache, s + at, len, 16, &items[k].a, glyphs, clusters, attrs, &ng) == S_OK && ng == len,
              "ScriptShape run %d", k);
        CHECK(ScriptPlace(dc, &cache, glyphs, ng, attrs, &items[k].a, adv, offs, &abc) == S_OK, "ScriptPlace run %d", k);
        SIZE sz;
        GetTextExtentPoint32W(dc, s + at, len, &sz);
        CHECK(abc.abcB == (UINT)sz.cx, "run %d: %u wide, GDI %ld", k, abc.abcB, sz.cx);
        int x = 0, cp = -1, trailing = 0;
        CHECK(ScriptCPtoX(len - 1, FALSE, len, ng, clusters, attrs, adv, &items[k].a, &x) == S_OK &&
                  ScriptXtoCP(x + 1, len, ng, clusters, attrs, adv, &items[k].a, &cp, &trailing) == S_OK && cp == len - 1,
              "caret to x and back: %d", cp);
        CHECK(ScriptTextOut(dc, &cache, total, 4, 0, NULL, &items[k].a, NULL, 0, glyphs, ng, adv, NULL, offs) == S_OK,
              "ScriptTextOut run %d", k);
        total += abc.abcB;
    }
    SCRIPT_LOGATTR la[16];
    CHECK(ScriptBreak(s, n, &items[0].a, la) == S_OK && la[3].fWordStop && la[2].fWhiteSpace && !la[1].fWordStop,
          "ScriptBreak's word starts");
    int dark = 0;
    for (int i = 0; i < 64 * 32; i++)
        dark += (bits[i] & 0xFFFFFF) != 0xFFFFFF;
    CHECK(dark > 10, "drawn: %d pixels", dark);
    ScriptFreeCache(&cache);
    SelectObject(dc, of);
    DeleteObject(f);
    done(dc);
    return NULL;
}

/* A DC'S STATE: SaveDC and RestoreDC, the viewport's origin, maps */
static const char *dc_state(void) {
    DWORD *bits;
    HDC dc = canvas(&bits);
    int saved = SaveDC(dc);
    CHECK(saved > 0, "SaveDC");
    SetTextColor(dc, RED);
    SetViewportOrgEx(dc, 20, 20, NULL);
    SetPixel(dc, 0, 0, GREEN);
    CHECK(bits[20 * 64 + 20] == 0x00FF00, "the viewport's origin moved the pixel");
    POINT p = {5, 5};
    CHECK(LPtoDP(dc, &p, 1) && p.x == 25 && p.y == 25, "LPtoDP");
    CHECK(RestoreDC(dc, saved) && GetTextColor(dc) == BLACK, "RestoreDC");
    POINT o;
    CHECK(GetViewportOrgEx(dc, &o) && o.x == 0 && o.y == 0, "the origin restored");
    HRGN clip = CreateRectRgn(0, 0, 10, 10);
    SelectClipRgn(dc, clip);
    RECT box;
    CHECK(GetClipBox(dc, &box) == SIMPLEREGION && box.right == 10, "GetClipBox");
    PatBlt(dc, 0, 0, 64, 64, BLACKNESS);
    CHECK(GetPixel(dc, 5, 5) == BLACK && bits[20 * 64 + 20] == 0x00FF00, "drawing clipped");
    SelectClipRgn(dc, NULL);
    DeleteObject(clip);
    CHECK(SetMapMode(dc, MM_TEXT) == MM_TEXT && GetMapMode(dc) == MM_TEXT, "MM_TEXT");
    done(dc);
    return NULL;
}

/* STRETCHING, DIB BITS: a 2 x 2 checker blown up; bits read back */
static const char *stretch_bits(void) {
    DWORD *bits;
    HDC dc = canvas(&bits);
    DWORD src[4] = {0xFF0000, 0x0000FF, 0x0000FF, 0xFF0000};
    BITMAPINFO bi = {{sizeof(BITMAPINFOHEADER), 2, -2, 1, 32, BI_RGB, 0, 0, 0, 0, 0}};
    CHECK(StretchDIBits(dc, 0, 0, 32, 32, 0, 0, 2, 2, src, &bi, DIB_RGB_COLORS, SRCCOPY) > 0, "StretchDIBits");
    CHECK(GetPixel(dc, 5, 5) == RED && GetPixel(dc, 25, 5) == BLUE && GetPixel(dc, 25, 25) == RED, "stretched");
    HDC mem = CreateCompatibleDC(dc);
    HBITMAP half = CreateCompatibleBitmap(dc, 16, 16);
    SelectObject(mem, half);
    SetStretchBltMode(mem, COLORONCOLOR);
    CHECK(StretchBlt(mem, 0, 0, 16, 16, dc, 0, 0, 32, 32, SRCCOPY), "StretchBlt down");
    CHECK(GetPixel(mem, 2, 2) == RED && GetPixel(mem, 13, 2) == BLUE, "halved");
    DWORD back[16 * 16];
    BITMAPINFO bq = {{sizeof(BITMAPINFOHEADER), 16, -16, 1, 32, BI_RGB, 0, 0, 0, 0, 0}};
    DeleteDC(mem);
    CHECK(GetDIBits(dc, half, 0, 16, back, &bq, DIB_RGB_COLORS) == 16 && (back[2 * 16 + 13] & 0xFFFFFF) == 0x0000FF,
          "GetDIBits");
    BITMAP bm;
    CHECK(GetObjectA(half, sizeof bm, &bm) == sizeof bm && bm.bmWidth == 16, "GetObject of a bitmap");
    DeleteObject(half);
    done(dc);
    return NULL;
}

/* PALETTES: made, selected, realized, read back; PALETTEINDEX */
static const char *palettes(void) {
    struct {
        WORD version, count;
        PALETTEENTRY e[4];
    } lp = {0x300, 4, {{255, 0, 0, 0}, {0, 255, 0, 0}, {0, 0, 255, 0}, {10, 20, 30, 0}}};
    HPALETTE pal = CreatePalette((LOGPALETTE *)&lp);
    if (!pal || GetObjectType(pal) != OBJ_PAL)
        return fail("CreatePalette");
    WORD n = 0;
    if (GetObject(pal, sizeof n, &n) != 2 || n != 4)
        return fail("GetObject");
    HDC dc = CreateCompatibleDC(NULL);
    HBITMAP bmp = CreateCompatibleBitmap(dc, 8, 8);
    HGDIOBJ oldbmp = SelectObject(dc, bmp);
    HPALETTE old = SelectPalette(dc, pal, FALSE);
    if (old != GetStockObject(DEFAULT_PALETTE))
        return fail("SelectPalette");
    if (RealizePalette(dc) == GDI_ERROR)
        return fail("RealizePalette");
    PALETTEENTRY e[4];
    if (GetPaletteEntries(pal, 0, 4, e) != 4 || e[3].peBlue != 30)
        return fail("GetPaletteEntries");
    PALETTEENTRY blue = {0, 0, 200, 0};
    if (SetPaletteEntries(pal, 2, 1, &blue) != 1)
        return fail("SetPaletteEntries");
    if (GetNearestPaletteIndex(pal, RGB(250, 10, 0)) != 0)
        return fail("GetNearestPaletteIndex");
    if (!ResizePalette(pal, 8) || GetPaletteEntries(pal, 0, 0, NULL) != 8)
        return fail("ResizePalette");
    PALETTEENTRY sys[256];
    if (GetSystemPaletteEntries(dc, 0, 256, sys) != 256 || sys[255].peRed != 255)
        return fail("GetSystemPaletteEntries");
    HBRUSH br = CreateSolidBrush(PALETTEINDEX(2));
    RECT r = {0, 0, 8, 8};
    FillRect(dc, &r, br);
    if (GetPixel(dc, 1, 1) != RGB(0, 0, 200))
        return fail("PALETTEINDEX brush");
    SetPixel(dc, 2, 2, PALETTERGB(1, 2, 3));
    if (GetPixel(dc, 2, 2) != RGB(1, 2, 3))
        return fail("PALETTERGB");
    HPALETTE ht = CreateHalftonePalette(dc);
    if (!ht || GetPaletteEntries(ht, 0, 0, NULL) != 256)
        return fail("CreateHalftonePalette");
    SelectPalette(dc, old, FALSE);
    SelectObject(dc, oldbmp);
    DeleteObject(br);
    DeleteObject(bmp);
    DeleteDC(dc);
    if (!DeleteObject(pal) || !DeleteObject(ht) || GetObjectType(pal) != 0)
        return fail("DeleteObject");
    return NULL;
}

/* PATHS, FILLS, MASKS, POLYGON REGIONS, THE GAMMA RAMP */
static const char *paths_fills(void) {
    HDC dc = CreateCompatibleDC(NULL);
    HBITMAP bm = CreateCompatibleBitmap(dc, 32, 32);
    if (!dc || !bm)
        return fail("memory DC");
    SelectObject(dc, bm);
    HBRUSH red = CreateSolidBrush(RED), green = CreateSolidBrush(GREEN), blue = CreateSolidBrush(BLUE);

    /* a triangle's path, filled: */
    clear(dc);
    BeginPath(dc);
    MoveToEx(dc, 2, 2, NULL);
    LineTo(dc, 20, 2);
    LineTo(dc, 2, 20);
    CloseFigure(dc);
    if (!EndPath(dc))
        return fail("EndPath");
    if (GetPixel(dc, 10, 2) != WHITE)
        return fail("a path's line drawn");
    if (GetPath(dc, NULL, NULL, 0) != 3)
        return fail("GetPath count");
    HGDIOBJ old = SelectObject(dc, red);
    if (!FillPath(dc))
        return fail("FillPath");
    if (GetPixel(dc, 5, 5) != RED || GetPixel(dc, 18, 18) != WHITE)
        return fail("FillPath pixels");
    if (FillPath(dc))
        return fail("FillPath without a path");

    /* a line's path, stroked: */
    BeginPath(dc);
    MoveToEx(dc, 0, 25, NULL);
    LineTo(dc, 30, 25);
    EndPath(dc);
    if (!StrokePath(dc) || GetPixel(dc, 10, 25) != BLACK || GetPixel(dc, 10, 27) != WHITE)
        return fail("StrokePath");

    /* a rectangle's path as the clip: */
    clear(dc);
    BeginPath(dc);
    Rectangle(dc, 0, 0, 10, 10);
    EndPath(dc);
    if (!SelectClipPath(dc, RGN_COPY))
        return fail("SelectClipPath");
    SelectObject(dc, blue);
    PatBlt(dc, 0, 0, 32, 32, PATCOPY);
    if (GetPixel(dc, 5, 5) != BLUE)
        return fail("SelectClipPath inside");
    SelectClipRgn(dc, NULL);
    if (GetPixel(dc, 15, 15) != WHITE)
        return fail("SelectClipPath outside");

    /* a flood fill inside a black outline: */
    clear(dc);
    SelectObject(dc, GetStockObject(NULL_BRUSH));
    SelectObject(dc, GetStockObject(BLACK_PEN));
    Rectangle(dc, 4, 4, 20, 20);
    SelectObject(dc, green);
    if (!ExtFloodFill(dc, 10, 10, BLACK, FLOODFILLBORDER))
        return fail("ExtFloodFill");
    if (GetPixel(dc, 10, 10) != GREEN || GetPixel(dc, 5, 18) != GREEN)
        return fail("ExtFloodFill inside");
    if (GetPixel(dc, 4, 10) != BLACK || GetPixel(dc, 25, 25) != WHITE)
        return fail("ExtFloodFill outside");
    if (ExtFloodFill(dc, 4, 10, BLACK, FLOODFILLBORDER))
        return fail("ExtFloodFill on the border");

    /* MaskBlt: red where the mask's left half is 1, else kept: */
    HDC src = CreateCompatibleDC(NULL);
    HBITMAP sbm = CreateCompatibleBitmap(dc, 32, 32);
    SelectObject(src, sbm);
    SelectObject(src, red);
    PatBlt(src, 0, 0, 32, 32, PATCOPY);
    BYTE bits[32 * 4];
    for (int i = 0; i < 32; i++)
        bits[i * 4] = bits[i * 4 + 1] = 0xFF, bits[i * 4 + 2] = bits[i * 4 + 3] = 0;
    HBITMAP mask = CreateBitmap(32, 32, 1, 1, bits);
    clear(dc);
    if (!MaskBlt(dc, 0, 0, 32, 32, src, 0, 0, mask, 0, 0, MAKEROP4(SRCCOPY, 0x00AA0029)))
        return fail("MaskBlt");
    if (GetPixel(dc, 5, 5) != RED || GetPixel(dc, 25, 5) != WHITE)
        return fail("MaskBlt pixels");

    /* SetPixelV, read back: */
    if (!SetPixelV(dc, 3, 3, RGB(1, 2, 3)) || GetPixel(dc, 3, 3) != RGB(1, 2, 3))
        return fail("SetPixelV");

    /* a polygon region: the triangle, not its box: */
    POINT tri[3] = {{2, 2}, {20, 2}, {2, 20}};
    INT count = 3;
    HRGN rgn = CreatePolyPolygonRgn(tri, &count, 1, ALTERNATE);
    if (!rgn || !PtInRegion(rgn, 5, 5) || PtInRegion(rgn, 18, 18))
        return fail("CreatePolyPolygonRgn");
    DeleteObject(rgn);

    /* LineDDA: each point but the end: */
    if (!LineDDA(0, 0, 10, 4, count_point, 0) || points != 10)
        return fail("LineDDA");

    /* the gamma ramp: the identity, then as set: */
    if (!GetDeviceGammaRamp(dc, ramp) || ramp[1][128] != 128 * 257)
        return fail("GetDeviceGammaRamp identity");
    ramp[2][10] = 1234;
    if (!SetDeviceGammaRamp(dc, ramp))
        return fail("SetDeviceGammaRamp");
    memset(ramp, 0, sizeof ramp);
    if (!GetDeviceGammaRamp(dc, ramp) || ramp[2][10] != 1234 || ramp[0][255] != 0xFFFF)
        return fail("GetDeviceGammaRamp as set");

    SelectObject(dc, old);
    DeleteDC(src);
    DeleteDC(dc);
    DeleteObject(sbm);
    DeleteObject(bm);
    DeleteObject(mask);
    DeleteObject(red);
    DeleteObject(green);
    DeleteObject(blue);
    return NULL;
}

/* THE DISPLAY'S DC, FONTS LISTED, 8-BIT DIB SECTIONS AND TABLES */
static const char *dib_sections(void) {
    /* GDI: the display's DC, fonts in A form */
    HDC disp = CreateDCW(L"DISPLAY", NULL, NULL, NULL);
    if (!disp)
        return fail("CreateDCW");
    EnumFontsA(disp, NULL, count_font, 0);
    if (fonts == 0)
        return fail("EnumFontsA");
    DeleteDC(disp);

    /* GDI: an 8-bit DIB section (red, blue) onto a 32-bit bitmap */
    struct {
        BITMAPINFOHEADER h;
        RGBQUAD c[2];
    } bi = {{sizeof(BITMAPINFOHEADER), 4, -2, 1, 8, BI_RGB, 0, 0, 0, 2, 0}, {{0, 0, 255, 0}, {255, 0, 0, 0}}};
    HDC src = CreateCompatibleDC(NULL), dst = CreateCompatibleDC(NULL);
    BYTE *bits = NULL;
    HBITMAP dib = CreateDIBSection(src, (BITMAPINFO *)&bi, DIB_RGB_COLORS, (void **)&bits, NULL, 0);
    if (!dib || !bits)
        return fail("8-bit CreateDIBSection");
    static const BYTE rows[8] = {0, 1, 0, 1, 1, 1, 0, 0}; /* 4-byte rows */
    memcpy(bits, rows, 8);
    HBITMAP rgb = CreateCompatibleBitmap(dst, 4, 2);
    SelectObject(src, dib);
    SelectObject(dst, rgb);
    BitBlt(dst, 0, 0, 4, 2, src, 0, 0, SRCCOPY);
    if (GetPixel(dst, 0, 0) != RGB(255, 0, 0) || GetPixel(dst, 1, 0) != RGB(0, 0, 255) || GetPixel(dst, 0, 1) != RGB(0, 0, 255))
        return fail("8-bit blit");
    RGBQUAD table[256];
    if (GetDIBColorTable(src, 0, 256, table) != 256 || table[0].rgbRed != 255)
        return fail("GetDIBColorTable");
    RGBQUAD green = {0, 255, 0, 0};
    if (SetDIBColorTable(src, 0, 1, &green) != 1)
        return fail("SetDIBColorTable");
    BitBlt(dst, 0, 0, 4, 2, src, 0, 0, SRCCOPY);
    if (GetPixel(dst, 0, 0) != RGB(0, 255, 0))
        return fail("blit after SetDIBColorTable");
    DIBSECTION ds;
    if (GetObject(dib, sizeof ds, &ds) != sizeof ds || ds.dsBm.bmBitsPixel != 8 || ds.dsBm.bmWidthBytes != 4)
        return fail("GetObject of an 8-bit DIB section");
    DeleteDC(src);
    DeleteDC(dst);
    DeleteObject(dib);
    DeleteObject(rgb);
    return NULL;
}

/* AN INFORMATION DC: text measured without drawing */
static const char *info_dc(void) {
    HDC ic = CreateICA("DISPLAY", NULL, NULL, NULL);
    CHECK(ic != NULL, "CreateICA");
    SIZE sz;
    INT cw[2];
    CHECK(GetTextExtentPointA(ic, "Hi", 2, &sz) && sz.cx > 0 && GetCharWidthA(ic, 'A', 'B', cw) && cw[0] > 0, "A text measures");
    DeleteDC(ic);
    return NULL;
}

/* Without ZWIN, before anything else of USER */
static const char *dpi_aware_first(void) {
    CHECK(SetProcessDPIAware(), "SetProcessDPIAware");
    return NULL;
}

static const struct wt_case cases[] = {
    CASE(dpi_aware_first),
    CASE(shapes), CASE(text), CASE(dc_state), CASE(stretch_bits), CASE(palettes), CASE(paths_fills), CASE(dib_sections),
    CASE(info_dc), CASE(uniscribe),
};

int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR c, int d) {
    (void)a, (void)b, (void)c, (void)d;
    return wt_main("GDI", cases, COUNT(cases));
}
