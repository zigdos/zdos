// PALETTES AND CLIPPERS: a palette's 2 to 256 entries (an 8-bit
// primary's shown again when they change), a clipper's rectangles
// or window (its client area on the screen).
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../ddraw.zig");
const surface = @import("surface.zig");
const d = core.d;
const cc = core.cc;
const a = core.a;
const HRESULT = core.HRESULT;
const DWORD = core.DWORD;
const BOOL = core.BOOL;
const HWND = core.HWND;
const RECT = core.RECT;
const GUID = core.GUID;
const P = core.P;

pub const DDPCAPS_4BIT = 0x1;
pub const DDPCAPS_8BITENTRIES = 0x2;
pub const DDPCAPS_8BIT = 0x4;
pub const DDPCAPS_INITIALIZE = 0x8;
pub const DDPCAPS_PRIMARYSURFACE = 0x10;
pub const DDPCAPS_ALLOW256 = 0x40;
pub const DDPCAPS_1BIT = 0x100;
pub const DDPCAPS_2BIT = 0x200;
pub const DDPCAPS_ALPHA = 0x400; // alpha in the entry flags

const Entry = zdos.gdi_api.PALETTEENTRY;

// The system palette (GDI's): an 8-bit surface's colours without one
pub fn systemLut() *const [256]u32 {
    const S = struct {
        var lut: [256]u32 = undefined;
        var done = false;
    };
    if (!S.done) {
        var e: [256]Entry = undefined;
        const n = if (core.G()) |g| g.GetSystemPaletteEntries(0, 0, 256, &e) else 0;
        for (&S.lut, 0..) |*x, i| {
            x.* = if (i < n) @as(u32, e[i].r) << 16 | @as(u32, e[i].g) << 8 | e[i].b else @intCast(i * 0x010101);
        }
        S.done = true;
    }
    return &S.lut;
}

pub const Palette = struct {
    face: core.Face(Palette) = undefined,
    refs: u32 = 1,
    caps: DWORD,
    n: u16,
    entries: [256]Entry = @splat(.{ .r = 0, .g = 0, .b = 0, .flags = 0 }),
    lut: [256]u32 = @splat(0),
    alpha: bool = false,
    alphas: [256]u8 = @splat(255),

    pub const vtbls = [1]*const anyopaque{&vt};

    pub fn create(flags: DWORD, init: ?*const anyopaque) error{ OutOfMemory, Invalid }!*Palette {
        const n: u16 = if (flags & DDPCAPS_8BIT != 0) 256 else if (flags & DDPCAPS_4BIT != 0) 16 else if (flags & DDPCAPS_2BIT != 0) 4 else if (flags & DDPCAPS_1BIT != 0) 2 else return error.Invalid;
        const p = a.create(Palette) catch return error.OutOfMemory;
        p.* = .{ .caps = flags, .n = n };
        p.face = .{ .vtbl = &vt, .obj = p };
        if (init) |src| p.set(flags, 0, n, src) else p.relut();
        return p;
    }

    pub fn iface(p: *Palette) P {
        return &p.face;
    }

    fn set(p: *Palette, flags: DWORD, base: u32, count: u32, src: *const anyopaque) void {
        const k = @min(count, p.n -| base);
        if (flags & DDPCAPS_8BITENTRIES != 0) {
            const b: [*]const u8 = @ptrCast(src);
            for (0..k) |i| p.entries[base + i] = .{ .r = b[i], .g = b[i], .b = b[i], .flags = 0 };
        } else {
            const e: [*]align(1) const Entry = @ptrCast(src);
            for (0..k) |i| p.entries[base + i] = e[i];
        }
        p.relut();
    }

    fn relut(p: *Palette) void {
        for (&p.lut, p.entries) |*x, e| x.* = @as(u32, e.r) << 16 | @as(u32, e.g) << 8 | e.b;
        p.alpha = p.caps & DDPCAPS_ALPHA != 0;
        if (p.alpha) for (&p.alphas, p.entries) |*x, e| {
            x.* = e.flags;
        };
    }

    pub fn addRef(p: *Palette) void {
        p.refs += 1;
    }

    pub fn release(p: *Palette) u32 {
        p.refs -= 1;
        if (p.refs > 0) return p.refs;
        a.destroy(p);
        return 0;
    }

    const Self = core.Face(Palette);

    pub const calls = struct {
        pub fn QueryInterface(f: *Self, iid: ?*const GUID, out: ?*P) callconv(cc) HRESULT {
            const o = out orelse return core.E_POINTER;
            o.* = null;
            if (!core.eq(iid, core.IID_IUnknown) and !core.eq(iid, core.IID_IDirectDrawPalette)) return core.E_NOINTERFACE;
            f.obj.refs += 1;
            o.* = f;
            return core.DD_OK;
        }
        pub fn AddRef(f: *Self) callconv(cc) u32 {
            f.obj.refs += 1;
            return f.obj.refs;
        }
        pub fn Release(f: *Self) callconv(cc) u32 {
            return f.obj.release();
        }
        pub fn GetCaps(f: *Self, out: ?*DWORD) callconv(cc) HRESULT {
            (out orelse return core.DDERR_INVALIDPARAMS).* = f.obj.caps & ~@as(DWORD, DDPCAPS_INITIALIZE);
            return core.DD_OK;
        }
        pub fn GetEntries(f: *Self, flags: DWORD, base: DWORD, count: DWORD, out: ?*anyopaque) callconv(cc) HRESULT {
            const p = f.obj;
            const o = out orelse return core.DDERR_INVALIDPARAMS;
            if (base >= p.n or count > p.n - base) return core.DDERR_INVALIDPARAMS;
            if ((flags | p.caps) & DDPCAPS_8BITENTRIES != 0) {
                const b: [*]u8 = @ptrCast(o);
                for (0..count) |i| b[i] = p.entries[base + i].r;
            } else {
                const e: [*]align(1) Entry = @ptrCast(o);
                for (0..count) |i| e[i] = p.entries[base + i];
            }
            return core.DD_OK;
        }
        pub fn Initialize(_: *Self, _: P, _: DWORD, _: ?*const anyopaque) callconv(cc) HRESULT {
            return core.DDERR_ALREADYINITIALIZED;
        }
        pub fn SetEntries(f: *Self, flags: DWORD, base: DWORD, count: DWORD, in: ?*const anyopaque) callconv(cc) HRESULT {
            const p = f.obj;
            const src = in orelse return core.DDERR_INVALIDPARAMS;
            if (base >= p.n or count > p.n - base) return core.DDERR_INVALIDPARAMS;
            p.set(flags | (p.caps & DDPCAPS_8BITENTRIES), base, count, src);
            surface.paletteChanged(p);
            return core.DD_OK;
        }
    };

    const vt = core.vtable(&.{ "QueryInterface", "AddRef", "Release", "GetCaps", "GetEntries", "Initialize", "SetEntries" }, .{calls});
};

// CLIPPERS

const DDERR_REGIONTOOSMALL = core.hr(0x88760000 | 566);
const DDERR_CLIPPERISUSINGHWND = core.hr(0x88760000 | 567);
const RDH_RECTANGLES = 1;

pub const Clipper = struct {
    face: core.Face(Clipper) = undefined,
    refs: u32 = 1,
    hwnd: HWND = 0,
    rects: ?[]RECT = null,

    pub const vtbls = [1]*const anyopaque{&vt};

    pub fn create(_: ?*anyopaque) ?*Clipper {
        const c = a.create(Clipper) catch return null;
        c.* = .{};
        c.face = .{ .vtbl = &vt, .obj = c };
        return c;
    }

    pub fn iface(c: *Clipper) P {
        return &c.face;
    }

    pub fn addRef(c: *Clipper) void {
        c.refs += 1;
    }

    pub fn release(c: *Clipper) u32 {
        c.refs -= 1;
        if (c.refs > 0) return c.refs;
        if (c.rects) |r| a.free(r);
        a.destroy(c);
        return 0;
    }

    // The window's client area on the screen
    pub fn windowRect(h: HWND) ?RECT {
        const u = core.U() orelse return null;
        var r: RECT = .{};
        if (u.GetClientRect(h, &r) == 0) return null;
        var o: zdos.win32.POINT = .{};
        _ = u.ClientToScreen(h, &o);
        return r.offset(o.x, o.y);
    }

    // Its rectangles (screen coordinates for a window's): one if a
    // window's, into buf; null: none set
    pub fn list(c: *const Clipper, buf: *[1]RECT) ?[]const RECT {
        if (c.hwnd != 0) {
            buf[0] = windowRect(c.hwnd) orelse return &.{};
            return buf[0..1];
        }
        return c.rects;
    }

    const Self = core.Face(Clipper);

    pub const calls = struct {
        pub fn QueryInterface(f: *Self, iid: ?*const GUID, out: ?*P) callconv(cc) HRESULT {
            const o = out orelse return core.E_POINTER;
            o.* = null;
            if (!core.eq(iid, core.IID_IUnknown) and !core.eq(iid, core.IID_IDirectDrawClipper)) return core.E_NOINTERFACE;
            f.obj.refs += 1;
            o.* = f;
            return core.DD_OK;
        }
        pub fn AddRef(f: *Self) callconv(cc) u32 {
            f.obj.refs += 1;
            return f.obj.refs;
        }
        pub fn Release(f: *Self) callconv(cc) u32 {
            return f.obj.release();
        }
        pub fn GetClipList(f: *Self, within: ?*const RECT, out: ?*anyopaque, size: ?*DWORD) callconv(cc) HRESULT {
            const sz = size orelse return core.DDERR_INVALIDPARAMS;
            var buf: [1]RECT = undefined;
            const all = f.obj.list(&buf) orelse return core.DDERR_NOCLIPLIST;
            var n: usize = 0;
            var bound: RECT = .{};
            for (all) |r| {
                const x = if (within) |wr| r.intersect(wr.*) else r;
                if (x.isEmpty()) continue;
                bound = if (n == 0) x else bound.hull(x);
                n += 1;
            }
            const need = @sizeOf(d.RGNDATAHEADER) + n * @sizeOf(RECT);
            const o = out orelse {
                sz.* = @intCast(need);
                return core.DD_OK;
            };
            if (sz.* < need) {
                sz.* = @intCast(need);
                return DDERR_REGIONTOOSMALL;
            }
            const head: *align(1) d.RGNDATAHEADER = @ptrCast(o);
            head.* = .{ .dwSize = @sizeOf(d.RGNDATAHEADER), .iType = RDH_RECTANGLES, .nCount = @intCast(n), .nRgnSize = @intCast(n * @sizeOf(RECT)), .rcBound = bound };
            const rs: [*]align(1) RECT = @ptrFromInt(@intFromPtr(o) + @sizeOf(d.RGNDATAHEADER));
            var i: usize = 0;
            for (all) |r| {
                const x = if (within) |wr| r.intersect(wr.*) else r;
                if (x.isEmpty()) continue;
                rs[i] = x;
                i += 1;
            }
            sz.* = @intCast(need);
            return core.DD_OK;
        }
        pub fn GetHWnd(f: *Self, out: ?*HWND) callconv(cc) HRESULT {
            (out orelse return core.DDERR_INVALIDPARAMS).* = f.obj.hwnd;
            return core.DD_OK;
        }
        pub fn Initialize(_: *Self, _: P, _: DWORD) callconv(cc) HRESULT {
            return core.DD_OK;
        }
        pub fn IsClipListChanged(_: *Self, out: ?*BOOL) callconv(cc) HRESULT {
            (out orelse return core.DDERR_INVALIDPARAMS).* = 0;
            return core.DD_OK;
        }
        pub fn SetClipList(f: *Self, rgn: ?*const anyopaque, _: DWORD) callconv(cc) HRESULT {
            const c = f.obj;
            if (c.hwnd != 0) return DDERR_CLIPPERISUSINGHWND;
            if (c.rects) |r| a.free(r);
            c.rects = null;
            const g = rgn orelse return core.DD_OK;
            const head: *align(1) const d.RGNDATAHEADER = @ptrCast(g);
            if (head.iType != RDH_RECTANGLES) return core.DDERR_INVALIDCLIPLIST;
            const rs: [*]align(1) const RECT = @ptrFromInt(@intFromPtr(g) + head.dwSize);
            const list_ = a.alloc(RECT, head.nCount) catch return core.DDERR_OUTOFMEMORY;
            for (list_, 0..) |*r, i| r.* = rs[i];
            c.rects = list_;
            return core.DD_OK;
        }
        pub fn SetHWnd(f: *Self, _: DWORD, h: HWND) callconv(cc) HRESULT {
            const c = f.obj;
            if (c.rects) |r| a.free(r);
            c.rects = null;
            c.hwnd = h;
            return core.DD_OK;
        }
    };

    const vt = core.vtable(&.{ "QueryInterface", "AddRef", "Release", "GetClipList", "GetHWnd", "Initialize", "IsClipListChanged", "SetClipList", "SetHWnd" }, .{calls});
};
