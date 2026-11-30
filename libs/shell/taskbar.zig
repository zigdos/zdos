// ITaskbarList, 2, 3 and 4 (CLSID_TaskbarList): ZWIN's taskbar
// shows every window; tabs, progress, thumbnails and overlays are
// taken and not shown

const std = @import("std");
const zdos = @import("zdos");
const w = zdos.win32;
const cc = w.cc;
const GUID = zdos.shell_api.GUID;
const HR = i32;
const HWND = w.HWND;
const P = ?*anyopaque;

const S_OK = w.S_OK;
const E_INVALIDARG = w.E_INVALIDARG;
const E_NOINTERFACE = w.E_NOINTERFACE;

const guid = w.guid;

const IID_IUnknown = guid(0, 0, 0, .{ 0xC0, 0, 0, 0, 0, 0, 0, 0x46 });
const IID_ITaskbarList = guid(0x56FDF342, 0xFD6D, 0x11D0, .{ 0x95, 0x8A, 0x00, 0x60, 0x97, 0xC9, 0xA0, 0x90 });
const IID_ITaskbarList2 = guid(0x602D4995, 0xB13A, 0x429B, .{ 0xA6, 0x6E, 0x19, 0x35, 0xE4, 0x4F, 0x43, 0x17 });
const IID_ITaskbarList3 = guid(0xEA1AFB91, 0x9E28, 0x4B86, .{ 0x90, 0xE9, 0x9E, 0x9F, 0x8A, 0x5E, 0xEF, 0xAF });
const IID_ITaskbarList4 = guid(0xC43DC798, 0x95D1, 0x4BEA, .{ 0x90, 0x30, 0xBB, 0x99, 0xE2, 0x98, 0x3A, 0x1A });
pub const CLSID_TaskbarList = guid(0x56FDF344, 0xFD6D, 0x11D0, .{ 0x95, 0x8A, 0x00, 0x60, 0x97, 0xC9, 0xA0, 0x90 });

const Obj = extern struct { vtbl: *const Vtbl };

const Vtbl = extern struct {
    QueryInterface: *const fn (*Obj, ?*const GUID, ?*P) callconv(cc) HR = &query,
    AddRef: *const fn (*Obj) callconv(cc) u32 = &refs,
    Release: *const fn (*Obj) callconv(cc) u32 = &refs,
    // ITaskbarList:
    HrInit: *const fn (*Obj) callconv(cc) HR = &ok0,
    AddTab: *const fn (*Obj, HWND) callconv(cc) HR = &ok1,
    DeleteTab: *const fn (*Obj, HWND) callconv(cc) HR = &ok1,
    ActivateTab: *const fn (*Obj, HWND) callconv(cc) HR = &activate,
    SetActiveAlt: *const fn (*Obj, HWND) callconv(cc) HR = &ok1,
    // ITaskbarList2:
    MarkFullscreenWindow: *const fn (*Obj, HWND, w.BOOL) callconv(cc) HR = &ok2,
    // ITaskbarList3:
    SetProgressValue: *const fn (*Obj, HWND, u64, u64) callconv(cc) HR = &progress,
    SetProgressState: *const fn (*Obj, HWND, u32) callconv(cc) HR = &ok2u,
    RegisterTab: *const fn (*Obj, HWND, HWND) callconv(cc) HR = &ok2h,
    UnregisterTab: *const fn (*Obj, HWND) callconv(cc) HR = &ok1,
    SetTabOrder: *const fn (*Obj, HWND, HWND) callconv(cc) HR = &ok2h,
    SetTabActive: *const fn (*Obj, HWND, HWND, u32) callconv(cc) HR = &ok3,
    ThumbBarAddButtons: *const fn (*Obj, HWND, u32, P) callconv(cc) HR = &okButtons,
    ThumbBarUpdateButtons: *const fn (*Obj, HWND, u32, P) callconv(cc) HR = &okButtons,
    ThumbBarSetImageList: *const fn (*Obj, HWND, usize) callconv(cc) HR = &okList,
    SetOverlayIcon: *const fn (*Obj, HWND, w.HANDLE, ?[*:0]const u16) callconv(cc) HR = &okOverlay,
    SetThumbnailTooltip: *const fn (*Obj, HWND, ?[*:0]const u16) callconv(cc) HR = &okText,
    SetThumbnailClip: *const fn (*Obj, HWND, ?*const w.RECT) callconv(cc) HR = &okClip,
    // ITaskbarList4:
    SetTabProperties: *const fn (*Obj, HWND, u32) callconv(cc) HR = &ok2u,
};
const vtbl: Vtbl = .{};
var taskbar = Obj{ .vtbl = &vtbl };

const same = w.sameGuid;

// The one object (static: no counts)
pub fn create(id: ?*const GUID, out: ?*P) HR {
    return query(&taskbar, id, out);
}

fn query(self: *Obj, id: ?*const GUID, out: ?*P) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    if (same(id, IID_IUnknown) or same(id, IID_ITaskbarList) or same(id, IID_ITaskbarList2) or
        same(id, IID_ITaskbarList3) or same(id, IID_ITaskbarList4))
    {
        o.* = self;
        return S_OK;
    }
    o.* = null;
    return E_NOINTERFACE;
}

fn refs(_: *Obj) callconv(cc) u32 {
    return 1;
}

fn activate(_: *Obj, h: HWND) callconv(cc) HR {
    const u = zdos.library(zdos.user_api.Api, "USER") catch return S_OK;
    _ = u.SetForegroundWindow(h);
    return S_OK;
}

fn ok0(_: *Obj) callconv(cc) HR {
    return S_OK;
}

fn ok1(_: *Obj, _: HWND) callconv(cc) HR {
    return S_OK;
}

fn ok2(_: *Obj, _: HWND, _: w.BOOL) callconv(cc) HR {
    return S_OK;
}

fn ok2u(_: *Obj, _: HWND, _: u32) callconv(cc) HR {
    return S_OK;
}

fn ok2h(_: *Obj, _: HWND, _: HWND) callconv(cc) HR {
    return S_OK;
}

fn ok3(_: *Obj, _: HWND, _: HWND, _: u32) callconv(cc) HR {
    return S_OK;
}

fn progress(_: *Obj, _: HWND, _: u64, _: u64) callconv(cc) HR {
    return S_OK;
}

fn okButtons(_: *Obj, _: HWND, _: u32, _: P) callconv(cc) HR {
    return S_OK;
}

fn okList(_: *Obj, _: HWND, _: usize) callconv(cc) HR {
    return S_OK;
}

fn okOverlay(_: *Obj, _: HWND, _: w.HANDLE, _: ?[*:0]const u16) callconv(cc) HR {
    return S_OK;
}

fn okText(_: *Obj, _: HWND, _: ?[*:0]const u16) callconv(cc) HR {
    return S_OK;
}

fn okClip(_: *Obj, _: HWND, _: ?*const w.RECT) callconv(cc) HR {
    return S_OK;
}
