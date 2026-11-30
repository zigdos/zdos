/* GDIPLUS: GDIPLUS.ZDL through gdiplus.h's classes, as a C++ program
   draws on bitmaps: fills, anti-aliasing, pens, gradients, paths,
   text, LockBits, PNG through a stream, DrawImage, HBITMAPs, regions,
   matrices */
#define UNICODE
#include <windows.h>
#include <objidl.h>
#include <gdiplus.h>
#include <stdio.h>
#include <string.h>
#include "wt.h"
#include "zdos.h"

using namespace Gdiplus;

ZDOS_PROGRAM_FLAGS(0); /* a text program */

#define fail(w) why("%s", w)


static ARGB px(Bitmap &b, int x, int y) {
    Color c;
    b.GetPixel(x, y, &c);
    return c.GetValue();
}

static bool encoder(const WCHAR *mime, CLSID *out) {
    UINT n = 0, size = 0;
    GetImageEncodersSize(&n, &size);
    if (size == 0) return false;
    ImageCodecInfo *list = (ImageCodecInfo *)new BYTE[size];
    GetImageEncoders(n, size, list);
    bool found = false;
    for (UINT i = 0; i < n; i++)
        if (wcscmp(list[i].MimeType, mime) == 0) {
            *out = list[i].Clsid;
            found = true;
        }
    delete[] (BYTE *)list;
    return found;
}

static const char *drawing(void) {
    /* FILLS: GDI+'s pixel centres on whole numbers */
    Bitmap bm(64, 64, PixelFormat32bppARGB);
    CHECK(bm.GetLastStatus() == Ok && bm.GetWidth() == 64, "Bitmap");
    Graphics g(&bm);
    g.Clear(Color(255, 255, 255, 255));
    SolidBrush red(Color(255, 255, 0, 0));
    g.FillRectangle(&red, 10, 10, 20, 20);
    CHECK(px(bm, 15, 15) == 0xFFFF0000 && px(bm, 9, 15) == 0xFFFFFFFF && px(bm, 30, 15) == 0xFFFFFFFF, "FillRectangle");
    g.SetSmoothingMode(SmoothingModeAntiAlias);
    SolidBrush blue(Color(255, 0, 0, 255));
    g.FillEllipse(&blue, 34, 34, 20, 20);
    CHECK(px(bm, 44, 44) == 0xFF0000FF, "FillEllipse");
    bool partial = false;
    for (int x = 33; x < 37; x++) {
        ARGB v = px(bm, x, 44);
        if (v != 0xFFFFFFFF && v != 0xFF0000FF) partial = true;
    }
    CHECK(partial, "anti-aliasing");
    g.SetSmoothingMode(SmoothingModeNone);
    Pen pen(Color(255, 0, 128, 0), 3.0f);
    g.DrawLine(&pen, 0, 60, 63, 60);
    CHECK((px(bm, 32, 60) & 0xFFFFFF) == 0x008000 && (px(bm, 32, 56) & 0xFFFFFF) == 0xFFFFFF, "DrawLine");

    /* GRADIENTS AND PATHS */
    Bitmap gb(100, 10, PixelFormat32bppARGB);
    Graphics gg(&gb);
    LinearGradientBrush lg(Point(0, 0), Point(100, 0), Color(255, 0, 0, 0), Color(255, 255, 255, 255));
    gg.FillRectangle(&lg, 0, 0, 100, 10);
    ARGB l0 = px(gb, 1, 5) & 0xFF, l1 = px(gb, 98, 5) & 0xFF, lm = px(gb, 50, 5) & 0xFF;
    CHECK(l0 < 20 && l1 > 235 && lm > 100 && lm < 155, "LinearGradientBrush");
    GraphicsPath path;
    path.AddLine(0, 0, 30, 0);
    path.AddLine(30, 0, 0, 30);
    path.CloseFigure();
    Bitmap pb(32, 32, PixelFormat32bppARGB);
    Graphics pg(&pb);
    pg.Clear(Color(0, 0, 0, 0));
    pg.FillPath(&red, &path);
    CHECK(px(pb, 3, 3) == 0xFFFF0000 && px(pb, 28, 28) == 0, "FillPath");

    /* TEXT */
    FontFamily ff(L"Arial");
    CHECK(ff.GetLastStatus() == Ok, "FontFamily");
    Font font(&ff, 12, FontStyleRegular, UnitPixel);
    RectF bounds;
    g.MeasureString(L"Hello", -1, &font, PointF(0, 0), &bounds);
    CHECK(bounds.Width > 10 && bounds.Height > 8, "MeasureString");
    Bitmap tb(80, 20, PixelFormat32bppARGB);
    Graphics tg(&tb);
    tg.Clear(Color(255, 255, 255, 255));
    SolidBrush black(Color(255, 0, 0, 0));
    tg.DrawString(L"Hello", -1, &font, PointF(2, 2), &black);
    int dark = 0;
    for (int y = 0; y < 20; y++)
        for (int x = 0; x < 80; x++)
            if ((px(tb, x, y) & 0xFF) < 128) dark++;
    CHECK(dark > 20, "DrawString");

    /* PIXELS: another format by LockBits; PNG through a stream */
    BitmapData d;
    Rect r(0, 0, 64, 64);
    CHECK(bm.LockBits(&r, ImageLockModeRead, PixelFormat24bppRGB, &d) == Ok, "LockBits");
    BYTE *p0 = (BYTE *)d.Scan0 + 15 * d.Stride + 15 * 3;
    CHECK(p0[2] == 255 && p0[1] == 0 && p0[0] == 0, "LockBits pixels");
    bm.UnlockBits(&d);
    CLSID png;
    CHECK(encoder(L"image/png", &png), "PNG encoder");
    IStream *st = NULL;
    CHECK(CreateStreamOnHGlobal(NULL, TRUE, &st) == S_OK, "CreateStreamOnHGlobal");
    CHECK(bm.Save(st, &png, NULL) == Ok, "Save PNG");
    LARGE_INTEGER zero;
    zero.QuadPart = 0;
    st->Seek(zero, STREAM_SEEK_SET, NULL);
    Bitmap *back = Bitmap::FromStream(st);
    CHECK(back && back->GetLastStatus() == Ok && back->GetWidth() == 64, "FromStream");
    CHECK(px(*back, 15, 15) == 0xFFFF0000, "PNG pixels");
    delete back;
    st->Release();

    /* IMAGES, HBITMAPS */
    Bitmap sb(8, 8, PixelFormat32bppARGB);
    Graphics sg(&sb);
    sg.Clear(Color(255, 0, 255, 0));
    Bitmap db(16, 16, PixelFormat32bppARGB);
    Graphics dg(&db);
    dg.Clear(Color(0, 0, 0, 0));
    dg.DrawImage(&sb, 0, 0, 16, 16);
    CHECK((px(db, 8, 8) & 0xFFFFFF) == 0x00FF00, "DrawImage");
    HBITMAP hb = NULL;
    CHECK(bm.GetHBITMAP(Color(255, 255, 255, 255), &hb) == Ok && hb, "GetHBITMAP");
    Bitmap fromh(hb, NULL);
    CHECK((px(fromh, 15, 15) & 0xFFFFFF) == 0xFF0000, "FromHBITMAP");
    DeleteObject(hb);

    /* REGIONS, MATRICES */
    Region rg(Rect(0, 0, 10, 10));
    rg.Union(Rect(20, 20, 10, 10));
    CHECK(rg.IsVisible(25, 25) && !rg.IsVisible(15, 15), "Region");
    Matrix m;
    m.Translate(5, 0);
    m.Scale(2, 2);
    PointF q(1, 1);
    m.TransformPoints(&q, 1);
    CHECK(q.X == 7 && q.Y == 2, "Matrix");
    return NULL;
}

static const struct wt_case cases[] = {CASE(drawing)};

int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR c, int d) {
    (void)a, (void)b, (void)c, (void)d;
    GdiplusStartupInput in;
    ULONG_PTR token;
    if (GdiplusStartup(&token, &in, NULL) != Ok) {
        wt_line("GDIPLUS FAIL 1 of 1: GdiplusStartup");
        return 1;
    }
    int r = wt_main("GDIPLUS", cases, COUNT(cases));
    GdiplusShutdown(token);
    return r;
}
