// IImageList and IImageList2 on an image list (HIMAGELIST_
// QueryInterface, ImageList_CoCreateInstance, SHELL's system lists)

const std = @import("std");
const zdos = @import("zdos");
const core = @import("../comctl.zig");
const images = @import("images.zig");
const w = zdos.win32;
const cc = core.cc;
const a = core.a;
const BOOL = w.BOOL;
const UINT = w.UINT;
const HANDLE = w.HANDLE;
const COLORREF = w.COLORREF;
const HR = i32;
const P = ?*anyopaque;
const GUID = w.GUID;

const S_OK = w.S_OK;
const E_FAIL = w.E_FAIL;
const E_NOTIMPL = w.E_NOTIMPL;
const E_INVALIDARG = w.E_INVALIDARG;
const E_OUTOFMEMORY = w.E_OUTOFMEMORY;
const E_NOINTERFACE = w.E_NOINTERFACE;
const CLASS_E_NOAGGREGATION = w.CLASS_E_NOAGGREGATION;
const REGDB_E_CLASSNOTREG = w.REGDB_E_CLASSNOTREG;

const IID_IUnknown: GUID = .{ .Data1 = 0, .Data2 = 0, .Data3 = 0, .Data4 = .{ 0xC0, 0, 0, 0, 0, 0, 0, 0x46 } };
const IID_IImageList: GUID = .{ .Data1 = 0x46EB5926, .Data2 = 0x582E, .Data3 = 0x4017, .Data4 = .{ 0x9F, 0xDF, 0xE8, 0x99, 0x8D, 0xAA, 0x09, 0x50 } };
const IID_IImageList2: GUID = .{ .Data1 = 0x192B9D83, .Data2 = 0x58FC, .Data3 = 0x457B, .Data4 = .{ 0x90, 0xA0, 0x2B, 0x82, 0xA8, 0xB5, 0xDA, 0xE1 } };
const CLSID_ImageList: GUID = .{ .Data1 = 0x7C476BA2, .Data2 = 0x02B1, .Data3 = 0x48F4, .Data4 = .{ 0x80, 0x48, 0xB2, 0x46, 0x19, 0xDD, 0xC0, 0x58 } };

// An object: the list it stands for; owns it (made by
// ImageList_CoCreateInstance) or not (a program's or the shell's)
const Obj = extern struct {
    vtbl: *const Vtbl,
    list: usize,
    refs: u32,
    own: bool,
};

const same = w.sameGuid;

fn self(p: *anyopaque) *Obj {
    return @ptrCast(@alignCast(p));
}

// A list given as an IUnknown: one of these objects, or a handle
fn listArg(p: P) usize {
    const u = p orelse return 0;
    if (images.listOf(@intFromPtr(u)) != null) return @intFromPtr(u);
    const o = self(u);
    return if (o.vtbl == &vtbl) o.list else 0;
}

fn made(list: usize, own: bool, riid: ?*const GUID, out: ?*P) HR {
    const o = out orelse return E_INVALIDARG;
    o.* = null;
    const id = riid orelse return E_INVALIDARG;
    if (!same(id, IID_IUnknown) and !same(id, IID_IImageList) and !same(id, IID_IImageList2)) return E_NOINTERFACE;
    const obj = a.create(Obj) catch return E_OUTOFMEMORY;
    obj.* = .{ .vtbl = &vtbl, .list = list, .refs = 1, .own = own };
    o.* = obj;
    return S_OK;
}

pub fn HIMAGELIST_QueryInterface(h: usize, riid: ?*const anyopaque, out: ?*P) callconv(cc) HR {
    if (images.listOf(h) == null) {
        if (out) |o| o.* = null;
        return E_INVALIDARG;
    }
    return made(h, false, @ptrCast(@alignCast(riid)), out);
}

// CLSID_ImageList: an empty list, sized by IImageList2::Initialize
pub fn ImageList_CoCreateInstance(clsid: ?*const anyopaque, outer: P, riid_any: ?*const anyopaque, out: ?*P) callconv(cc) HR {
    if (out) |o| o.* = null;
    const riid: ?*const GUID = @ptrCast(@alignCast(riid_any));
    const id: *const GUID = @ptrCast(@alignCast(clsid orelse return E_INVALIDARG));
    if (!same(id, CLSID_ImageList)) return REGDB_E_CLASSNOTREG;
    if (outer != null) return CLASS_E_NOAGGREGATION;
    // ILC_COLOR32 | ILC_MASK, 16 x 16 till Initialize:
    const h = images.ImageList_Create(16, 16, 0x21, 0, 4);
    if (h == 0) return E_OUTOFMEMORY;
    const r = made(h, true, riid, out);
    if (r != S_OK) _ = images.ImageList_Destroy(h);
    return r;
}

fn hr(ok: bool) HR {
    return if (ok) S_OK else E_FAIL;
}

fn L(p: *anyopaque) usize {
    return self(p).list;
}

const Vtbl = extern struct {
    QueryInterface: *const fn (*anyopaque, ?*const GUID, ?*P) callconv(cc) HR = &queryInterface,
    AddRef: *const fn (*anyopaque) callconv(cc) u32 = &addRef,
    Release: *const fn (*anyopaque) callconv(cc) u32 = &release,
    Add: *const fn (*anyopaque, HANDLE, HANDLE, ?*i32) callconv(cc) HR = &add,
    ReplaceIcon: *const fn (*anyopaque, i32, HANDLE, ?*i32) callconv(cc) HR = &replaceIcon,
    SetOverlayImage: *const fn (*anyopaque, i32, i32) callconv(cc) HR = &setOverlayImage,
    Replace: *const fn (*anyopaque, i32, HANDLE, HANDLE) callconv(cc) HR = &replace,
    AddMasked: *const fn (*anyopaque, HANDLE, COLORREF, ?*i32) callconv(cc) HR = &addMasked,
    Draw: *const fn (*anyopaque, ?*const anyopaque) callconv(cc) HR = &draw,
    Remove: *const fn (*anyopaque, i32) callconv(cc) HR = &remove,
    GetIcon: *const fn (*anyopaque, i32, UINT, ?*HANDLE) callconv(cc) HR = &getIcon,
    GetImageInfo: *const fn (*anyopaque, i32, ?*anyopaque) callconv(cc) HR = &getImageInfo,
    Copy: *const fn (*anyopaque, i32, P, i32, UINT) callconv(cc) HR = &copy,
    Merge: *const fn (*anyopaque, i32, P, i32, i32, i32, ?*const GUID, ?*P) callconv(cc) HR = &merge,
    Clone: *const fn (*anyopaque, ?*const GUID, ?*P) callconv(cc) HR = &clone,
    GetImageRect: *const fn (*anyopaque, i32, ?*w.RECT) callconv(cc) HR = &getImageRect,
    GetIconSize: *const fn (*anyopaque, ?*i32, ?*i32) callconv(cc) HR = &getIconSize,
    SetIconSize: *const fn (*anyopaque, i32, i32) callconv(cc) HR = &setIconSize,
    GetImageCount: *const fn (*anyopaque, ?*i32) callconv(cc) HR = &getImageCount,
    SetImageCount: *const fn (*anyopaque, UINT) callconv(cc) HR = &setImageCount,
    SetBkColor: *const fn (*anyopaque, COLORREF, ?*COLORREF) callconv(cc) HR = &setBkColor,
    GetBkColor: *const fn (*anyopaque, ?*COLORREF) callconv(cc) HR = &getBkColor,
    BeginDrag: *const fn (*anyopaque, i32, i32, i32) callconv(cc) HR = &beginDrag,
    EndDrag: *const fn (*anyopaque) callconv(cc) HR = &endDrag,
    DragEnter: *const fn (*anyopaque, w.HWND, i32, i32) callconv(cc) HR = &dragEnter,
    DragLeave: *const fn (*anyopaque, w.HWND) callconv(cc) HR = &dragLeave,
    DragMove: *const fn (*anyopaque, i32, i32) callconv(cc) HR = &dragMove,
    SetDragCursorImage: *const fn (*anyopaque, P, i32, i32, i32) callconv(cc) HR = &setDragCursorImage,
    DragShowNolock: *const fn (*anyopaque, BOOL) callconv(cc) HR = &dragShowNolock,
    GetDragImage: *const fn (*anyopaque, ?*w.POINT, ?*w.POINT, ?*const GUID, ?*P) callconv(cc) HR = &getDragImage,
    GetItemFlags: *const fn (*anyopaque, i32, ?*u32) callconv(cc) HR = &getItemFlags,
    GetOverlayImage: *const fn (*anyopaque, i32, ?*i32) callconv(cc) HR = &getOverlayImage,
    // IIMAGELIST2:
    Resize: *const fn (*anyopaque, i32, i32) callconv(cc) HR = &setIconSize,
    GetOriginalSize: *const fn (*anyopaque, i32, u32, ?*i32, ?*i32) callconv(cc) HR = &getOriginalSize,
    SetOriginalSize: *const fn (*anyopaque, i32, i32, i32) callconv(cc) HR = &notImpl3,
    SetCallback: *const fn (*anyopaque, P) callconv(cc) HR = &notImpl1,
    GetCallback: *const fn (*anyopaque, ?*const GUID, ?*P) callconv(cc) HR = &getCallback,
    ForceImagePresent: *const fn (*anyopaque, i32, u32) callconv(cc) HR = &okIndex,
    DiscardImages: *const fn (*anyopaque, i32, i32, u32) callconv(cc) HR = &okRange,
    PreloadImages: *const fn (*anyopaque, ?*const anyopaque) callconv(cc) HR = &okPtr,
    GetStatistics: *const fn (*anyopaque, ?*anyopaque) callconv(cc) HR = &getStatistics,
    Initialize: *const fn (*anyopaque, i32, i32, UINT, i32, i32) callconv(cc) HR = &initialize,
    Replace2: *const fn (*anyopaque, i32, HANDLE, HANDLE, P, u32) callconv(cc) HR = &replace2,
    ReplaceFromImageList: *const fn (*anyopaque, i32, P, i32, P, u32) callconv(cc) HR = &replaceFromImageList,
};
const vtbl: Vtbl = .{};

fn queryInterface(p: *anyopaque, riid: ?*const GUID, out: ?*P) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    const id = riid orelse return E_INVALIDARG;
    if (same(id, IID_IUnknown) or same(id, IID_IImageList) or same(id, IID_IImageList2)) {
        self(p).refs += 1;
        o.* = p;
        return S_OK;
    }
    o.* = null;
    return E_NOINTERFACE;
}

fn addRef(p: *anyopaque) callconv(cc) u32 {
    self(p).refs += 1;
    return self(p).refs;
}

fn release(p: *anyopaque) callconv(cc) u32 {
    const o = self(p);
    o.refs -= 1;
    if (o.refs > 0) return o.refs;
    if (o.own) _ = images.ImageList_Destroy(o.list);
    a.destroy(o);
    return 0;
}

fn index(i: i32, out: ?*i32) HR {
    if (out) |o| o.* = i;
    return hr(i >= 0);
}

fn add(p: *anyopaque, image: HANDLE, mask: HANDLE, out: ?*i32) callconv(cc) HR {
    return index(images.ImageList_Add(L(p), image, mask), out);
}

fn replaceIcon(p: *anyopaque, i: i32, icon: HANDLE, out: ?*i32) callconv(cc) HR {
    return index(images.ImageList_ReplaceIcon(L(p), i, icon), out);
}

fn setOverlayImage(p: *anyopaque, image: i32, overlay: i32) callconv(cc) HR {
    return hr(images.ImageList_SetOverlayImage(L(p), image, overlay) != 0);
}

fn replace(p: *anyopaque, i: i32, image: HANDLE, mask: HANDLE) callconv(cc) HR {
    return hr(images.ImageList_Replace(L(p), i, image, mask) != 0);
}

fn addMasked(p: *anyopaque, image: HANDLE, key: COLORREF, out: ?*i32) callconv(cc) HR {
    return index(images.ImageList_AddMasked(L(p), image, key), out);
}

// IMAGELISTDRAWPARAMS: its himl is this list's
fn draw(p: *anyopaque, params: ?*const anyopaque) callconv(cc) HR {
    const dp: *const zdos.comctl_api.IMAGELISTDRAWPARAMS = @ptrCast(@alignCast(params orelse return E_INVALIDARG));
    var c = dp.*;
    c.himl = L(p);
    return hr(images.ImageList_DrawIndirect(&c) != 0);
}

fn remove(p: *anyopaque, i: i32) callconv(cc) HR {
    return hr(images.ImageList_Remove(L(p), i) != 0);
}

fn getIcon(p: *anyopaque, i: i32, flags: UINT, out: ?*HANDLE) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    o.* = images.ImageList_GetIcon(L(p), i, flags);
    return hr(o.* != 0);
}

fn getImageInfo(p: *anyopaque, i: i32, info: ?*anyopaque) callconv(cc) HR {
    return hr(images.ImageList_GetImageInfo(L(p), i, @ptrCast(@alignCast(info))) != 0);
}

fn copy(p: *anyopaque, dst: i32, src_list: P, src: i32, flags: UINT) callconv(cc) HR {
    const from = listArg(src_list);
    if (from == 0) return E_INVALIDARG;
    return hr(images.ImageList_Copy(L(p), dst, from, src, flags) != 0);
}

fn merge(p: *anyopaque, first: i32, list2: P, second: i32, dx: i32, dy: i32, riid: ?*const GUID, out: ?*P) callconv(cc) HR {
    if (out) |o| o.* = null;
    const other = listArg(list2);
    if (other == 0) return E_INVALIDARG;
    const h = images.ImageList_Merge(L(p), first, other, second, dx, dy);
    if (h == 0) return E_FAIL;
    const r = made(h, true, riid, out);
    if (r != S_OK) _ = images.ImageList_Destroy(h);
    return r;
}

fn clone(p: *anyopaque, riid: ?*const GUID, out: ?*P) callconv(cc) HR {
    if (out) |o| o.* = null;
    const h = images.ImageList_Duplicate(L(p));
    if (h == 0) return E_OUTOFMEMORY;
    const r = made(h, true, riid, out);
    if (r != S_OK) _ = images.ImageList_Destroy(h);
    return r;
}

// Image i's place in the list's picture: a row of them
fn getImageRect(p: *anyopaque, i: i32, rect: ?*w.RECT) callconv(cc) HR {
    const r = rect orelse return E_INVALIDARG;
    var info: zdos.comctl_api.IMAGEINFO = undefined;
    if (images.ImageList_GetImageInfo(L(p), i, &info) == 0) return E_FAIL;
    r.* = info.rcImage;
    return S_OK;
}

fn getIconSize(p: *anyopaque, cx: ?*i32, cy: ?*i32) callconv(cc) HR {
    return hr(images.ImageList_GetIconSize(L(p), cx, cy) != 0);
}

fn setIconSize(p: *anyopaque, cx: i32, cy: i32) callconv(cc) HR {
    return hr(images.ImageList_SetIconSize(L(p), cx, cy) != 0);
}

fn getImageCount(p: *anyopaque, out: ?*i32) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    o.* = images.ImageList_GetImageCount(L(p));
    return S_OK;
}

fn setImageCount(p: *anyopaque, n: UINT) callconv(cc) HR {
    return hr(images.ImageList_SetImageCount(L(p), n) != 0);
}

fn setBkColor(p: *anyopaque, c: COLORREF, old: ?*COLORREF) callconv(cc) HR {
    const before = images.ImageList_SetBkColor(L(p), c);
    if (old) |o| o.* = before;
    return S_OK;
}

fn getBkColor(p: *anyopaque, out: ?*COLORREF) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    o.* = images.ImageList_GetBkColor(L(p));
    return S_OK;
}

fn beginDrag(p: *anyopaque, i: i32, dx: i32, dy: i32) callconv(cc) HR {
    return hr(images.ImageList_BeginDrag(L(p), i, dx, dy) != 0);
}

fn endDrag(_: *anyopaque) callconv(cc) HR {
    images.ImageList_EndDrag();
    return S_OK;
}

fn dragEnter(_: *anyopaque, h: w.HWND, x: i32, y: i32) callconv(cc) HR {
    return hr(images.ImageList_DragEnter(h, x, y) != 0);
}

fn dragLeave(_: *anyopaque, h: w.HWND) callconv(cc) HR {
    return hr(images.ImageList_DragLeave(h) != 0);
}

fn dragMove(_: *anyopaque, x: i32, y: i32) callconv(cc) HR {
    return hr(images.ImageList_DragMove(x, y) != 0);
}

fn setDragCursorImage(_: *anyopaque, list: P, i: i32, dx: i32, dy: i32) callconv(cc) HR {
    const h = listArg(list);
    if (h == 0) return E_INVALIDARG;
    return hr(images.ImageList_SetDragCursorImage(h, i, dx, dy) != 0);
}

fn dragShowNolock(_: *anyopaque, show: BOOL) callconv(cc) HR {
    return hr(images.ImageList_DragShowNolock(show) != 0);
}

fn getDragImage(_: *anyopaque, at: ?*w.POINT, hot: ?*w.POINT, riid: ?*const GUID, out: ?*P) callconv(cc) HR {
    if (out) |o| o.* = null;
    const h = images.ImageList_GetDragImage(at, hot);
    if (h == 0) return E_FAIL;
    return made(h, false, riid, out);
}

// ILIF_ALPHA for a 32-bit list's images
fn getItemFlags(p: *anyopaque, i: i32, out: ?*u32) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    if (i < 0 or i >= images.ImageList_GetImageCount(L(p))) return E_INVALIDARG;
    o.* = if (images.ImageList_GetFlags(L(p)) & 0xFE == 0x20) 1 else 0;
    return S_OK;
}

fn getOverlayImage(p: *anyopaque, overlay: i32, out: ?*i32) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    const l = images.listOf(L(p)) orelse return E_FAIL;
    if (overlay < 1 or overlay > l.overlays.len) return E_INVALIDARG;
    o.* = l.overlays[@intCast(overlay - 1)];
    return hr(o.* >= 0);
}

fn getOriginalSize(p: *anyopaque, _: i32, _: u32, cx: ?*i32, cy: ?*i32) callconv(cc) HR {
    return getIconSize(p, cx, cy);
}

fn notImpl3(_: *anyopaque, _: i32, _: i32, _: i32) callconv(cc) HR {
    return E_NOTIMPL;
}

fn notImpl1(_: *anyopaque, _: P) callconv(cc) HR {
    return E_NOTIMPL;
}

fn getCallback(_: *anyopaque, _: ?*const GUID, out: ?*P) callconv(cc) HR {
    if (out) |o| o.* = null;
    return E_FAIL;
}

// Every image is kept as given: present, nothing to discard
fn okIndex(_: *anyopaque, _: i32, _: u32) callconv(cc) HR {
    return S_OK;
}

fn okRange(_: *anyopaque, _: i32, _: i32, _: u32) callconv(cc) HR {
    return S_OK;
}

fn okPtr(_: *anyopaque, _: ?*const anyopaque) callconv(cc) HR {
    return S_OK;
}

// IMAGELISTSTATS: cbSize, cAlloc, cUsed, cStandby
fn getStatistics(p: *anyopaque, out: ?*anyopaque) callconv(cc) HR {
    const s: *[4]u32 = @ptrCast(@alignCast(out orelse return E_INVALIDARG));
    const l = images.listOf(L(p)) orelse return E_FAIL;
    s.* = .{ 16, @intCast(l.cap), @intCast(l.count), 0 };
    return S_OK;
}

// A list made empty again, its size and flags as asked
fn initialize(p: *anyopaque, cx: i32, cy: i32, flags: UINT, initial: i32, grow: i32) callconv(cc) HR {
    const o = self(p);
    const h = images.ImageList_Create(cx, cy, flags, initial, grow);
    if (h == 0) return E_OUTOFMEMORY;
    if (o.own) _ = images.ImageList_Destroy(o.list);
    o.list = h;
    o.own = true;
    return S_OK;
}

fn replace2(p: *anyopaque, i: i32, image: HANDLE, mask: HANDLE, _: P, _: u32) callconv(cc) HR {
    return replace(p, i, image, mask);
}

fn replaceFromImageList(p: *anyopaque, i: i32, src_list: P, src: i32, _: P, _: u32) callconv(cc) HR {
    const from = listArg(src_list);
    if (from == 0) return E_INVALIDARG;
    // ILCF_MOVE is 0; copying (ILCF_SWAP would swap):
    const icon = images.ImageList_GetIcon(from, src, 0);
    if (icon == 0) return E_FAIL;
    defer _ = core.user.DestroyIcon(icon);
    return hr(images.ImageList_ReplaceIcon(L(p), i, icon) >= 0);
}
