/* <commoncontrols.h>: IImageList, IImageList2 and the system lists' ids */
#pragma once
#pragma GCC system_header
#include "objbase.h"
#include "commctrl.h"

#ifdef __cplusplus
extern "C" {
#endif

#define SHIL_LARGE 0
#define SHIL_SMALL 1
#define SHIL_EXTRALARGE 2
#define SHIL_SYSSMALL 3
#define SHIL_JUMBO 4
#define SHIL_LAST SHIL_JUMBO

typedef struct IImageList IImageList;
static const IID IID_IImageList __attribute__((unused)) = {0x46EB5926, 0x582E, 0x4017, {0x9F, 0xDF, 0xE8, 0x99, 0x8D, 0xAA, 0x09, 0x50}};

#undef INTERFACE
#define INTERFACE IImageList
DECLARE_INTERFACE_(IImageList, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(Add)(THIS_ HBITMAP image, HBITMAP mask, int *index) PURE;
    STDMETHOD(ReplaceIcon)(THIS_ int i, HICON icon, int *index) PURE;
    STDMETHOD(SetOverlayImage)(THIS_ int image, int overlay) PURE;
    STDMETHOD(Replace)(THIS_ int i, HBITMAP image, HBITMAP mask) PURE;
    STDMETHOD(AddMasked)(THIS_ HBITMAP image, COLORREF mask, int *index) PURE;
    STDMETHOD(Draw)(THIS_ IMAGELISTDRAWPARAMS *params) PURE;
    STDMETHOD(Remove)(THIS_ int i) PURE;
    STDMETHOD(GetIcon)(THIS_ int i, UINT flags, HICON *icon) PURE;
    STDMETHOD(GetImageInfo)(THIS_ int i, IMAGEINFO *info) PURE;
    STDMETHOD(Copy)(THIS_ int dst, IUnknown *src_list, int src, UINT flags) PURE;
    STDMETHOD(Merge)(THIS_ int i1, IUnknown *list2, int i2, int dx, int dy, REFIID riid, void **out) PURE;
    STDMETHOD(Clone)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD(GetImageRect)(THIS_ int i, RECT *rect) PURE;
    STDMETHOD(GetIconSize)(THIS_ int *cx, int *cy) PURE;
    STDMETHOD(SetIconSize)(THIS_ int cx, int cy) PURE;
    STDMETHOD(GetImageCount)(THIS_ int *count) PURE;
    STDMETHOD(SetImageCount)(THIS_ UINT count) PURE;
    STDMETHOD(SetBkColor)(THIS_ COLORREF color, COLORREF *old) PURE;
    STDMETHOD(GetBkColor)(THIS_ COLORREF *color) PURE;
    STDMETHOD(BeginDrag)(THIS_ int track, int dx, int dy) PURE;
    STDMETHOD(EndDrag)(THIS) PURE;
    STDMETHOD(DragEnter)(THIS_ HWND lock, int x, int y) PURE;
    STDMETHOD(DragLeave)(THIS_ HWND lock) PURE;
    STDMETHOD(DragMove)(THIS_ int x, int y) PURE;
    STDMETHOD(SetDragCursorImage)(THIS_ IUnknown *list, int drag, int dx, int dy) PURE;
    STDMETHOD(DragShowNolock)(THIS_ BOOL show) PURE;
    STDMETHOD(GetDragImage)(THIS_ POINT *pt, POINT *hotspot, REFIID riid, void **out) PURE;
    STDMETHOD(GetItemFlags)(THIS_ int i, DWORD *flags) PURE;
    STDMETHOD(GetOverlayImage)(THIS_ int overlay, int *index) PURE;
};
#undef INTERFACE

typedef struct IImageList2 IImageList2;
static const IID IID_IImageList2 __attribute__((unused)) = {0x192B9D83, 0x58FC, 0x457B, {0x90, 0xA0, 0x2B, 0x82, 0xA8, 0xB5, 0xDA, 0xE1}};
static const CLSID CLSID_ImageList __attribute__((unused)) = {0x7C476BA2, 0x02B1, 0x48F4, {0x80, 0x48, 0xB2, 0x46, 0x19, 0xDD, 0xC0, 0x58}};

typedef struct tagIMAGELISTSTATS {
    DWORD cbSize;
    int cAlloc;
    int cUsed;
    int cStandby;
} IMAGELISTSTATS;

#define ILIF_ALPHA 0x00000001
#define ILIF_LOWQUALITY 0x00000002
#define ILFIP_ALWAYS 0x00000000
#define ILFIP_FROMSTANDBY 0x00000001
#define ILR_DEFAULT 0x0000
#define ILGOS_ALWAYS 0x00000000
#define ILGOS_FROMSTANDBY 0x00000001

#define INTERFACE IImageList2
DECLARE_INTERFACE_(IImageList2, IImageList) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
    STDMETHOD(Add)(THIS_ HBITMAP image, HBITMAP mask, int *index) PURE;
    STDMETHOD(ReplaceIcon)(THIS_ int i, HICON icon, int *index) PURE;
    STDMETHOD(SetOverlayImage)(THIS_ int image, int overlay) PURE;
    STDMETHOD(Replace)(THIS_ int i, HBITMAP image, HBITMAP mask) PURE;
    STDMETHOD(AddMasked)(THIS_ HBITMAP image, COLORREF mask, int *index) PURE;
    STDMETHOD(Draw)(THIS_ IMAGELISTDRAWPARAMS *params) PURE;
    STDMETHOD(Remove)(THIS_ int i) PURE;
    STDMETHOD(GetIcon)(THIS_ int i, UINT flags, HICON *icon) PURE;
    STDMETHOD(GetImageInfo)(THIS_ int i, IMAGEINFO *info) PURE;
    STDMETHOD(Copy)(THIS_ int dst, IUnknown *src_list, int src, UINT flags) PURE;
    STDMETHOD(Merge)(THIS_ int i1, IUnknown *list2, int i2, int dx, int dy, REFIID riid, void **out) PURE;
    STDMETHOD(Clone)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD(GetImageRect)(THIS_ int i, RECT *rect) PURE;
    STDMETHOD(GetIconSize)(THIS_ int *cx, int *cy) PURE;
    STDMETHOD(SetIconSize)(THIS_ int cx, int cy) PURE;
    STDMETHOD(GetImageCount)(THIS_ int *count) PURE;
    STDMETHOD(SetImageCount)(THIS_ UINT count) PURE;
    STDMETHOD(SetBkColor)(THIS_ COLORREF color, COLORREF *old) PURE;
    STDMETHOD(GetBkColor)(THIS_ COLORREF *color) PURE;
    STDMETHOD(BeginDrag)(THIS_ int track, int dx, int dy) PURE;
    STDMETHOD(EndDrag)(THIS) PURE;
    STDMETHOD(DragEnter)(THIS_ HWND lock, int x, int y) PURE;
    STDMETHOD(DragLeave)(THIS_ HWND lock) PURE;
    STDMETHOD(DragMove)(THIS_ int x, int y) PURE;
    STDMETHOD(SetDragCursorImage)(THIS_ IUnknown *list, int drag, int dx, int dy) PURE;
    STDMETHOD(DragShowNolock)(THIS_ BOOL show) PURE;
    STDMETHOD(GetDragImage)(THIS_ POINT *pt, POINT *hotspot, REFIID riid, void **out) PURE;
    STDMETHOD(GetItemFlags)(THIS_ int i, DWORD *flags) PURE;
    STDMETHOD(GetOverlayImage)(THIS_ int overlay, int *index) PURE;
#endif
    STDMETHOD(Resize)(THIS_ int cx, int cy) PURE;
    STDMETHOD(GetOriginalSize)(THIS_ int i, DWORD flags, int *cx, int *cy) PURE;
    STDMETHOD(SetOriginalSize)(THIS_ int i, int cx, int cy) PURE;
    STDMETHOD(SetCallback)(THIS_ IUnknown *callback) PURE;
    STDMETHOD(GetCallback)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD(ForceImagePresent)(THIS_ int i, DWORD flags) PURE;
    STDMETHOD(DiscardImages)(THIS_ int first, int last, DWORD flags) PURE;
    STDMETHOD(PreloadImages)(THIS_ IMAGELISTDRAWPARAMS *params) PURE;
    STDMETHOD(GetStatistics)(THIS_ IMAGELISTSTATS *stats) PURE;
    STDMETHOD(Initialize)(THIS_ int cx, int cy, UINT flags, int initial, int grow) PURE;
    STDMETHOD(Replace2)(THIS_ int i, HBITMAP image, HBITMAP mask, IUnknown *unk, DWORD flags) PURE;
    STDMETHOD(ReplaceFromImageList)(THIS_ int i, IImageList *source, int src, IUnknown *unk, DWORD flags) PURE;
};
#undef INTERFACE

#ifdef __cplusplus
}
extern "C++" {
ZDOS_IID(IImageList, IID_IImageList)
ZDOS_IID(IImageList2, IID_IImageList2)
}
#endif
