// The clipboard (text: ZWIN keeps it as UTF-8), and copies of
// KERNEL.ZDL's Global* functions for its own use (the same blocks).
const std = @import("std");
const core = @import("../user.zig");
const zdos = @import("zdos");
const w = zdos.win32;
const cc = w.cc;
const a = core.a;

// GLOBAL MEMORY: a handle is the block's data; its size before it

const header = 16;

pub fn GlobalAlloc(_: w.UINT, size: usize) callconv(cc) w.HANDLE {
    const mem = a.alignedAlloc(u8, 16, header + size) catch return 0;
    std.mem.writeInt(usize, mem[0..@sizeOf(usize)], size, .little);
    @memset(mem[header..], 0);
    return @intFromPtr(mem.ptr) + header;
}

fn block(h: w.HANDLE) []align(16) u8 {
    const base: [*]align(16) u8 = @ptrFromInt(h - header);
    const size = std.mem.readInt(usize, base[0..@sizeOf(usize)], .little);
    return base[0 .. header + size];
}

pub fn GlobalSize(h: w.HANDLE) callconv(cc) usize {
    if (h == 0) return 0;
    return block(h).len - header;
}

pub fn GlobalLock(h: w.HANDLE) callconv(cc) usize {
    return h;
}

pub fn GlobalUnlock(h: w.HANDLE) callconv(cc) w.BOOL {
    _ = h;
    return 0; // not locked any more
}

pub fn GlobalFree(h: w.HANDLE) callconv(cc) w.HANDLE {
    if (h != 0) a.free(block(h));
    return 0;
}

// THE CLIPBOARD

var open = false;
var given: w.HANDLE = 0; // GetClipboardData's, the clipboard's own
var opened_by: w.HWND = 0; // OpenClipboard's window
var owner: w.HWND = 0; // EmptyClipboard's: this program's window

pub fn OpenClipboard(h: w.HWND) callconv(cc) w.BOOL {
    if (open or !core.ensure()) return 0;
    open = true;
    opened_by = h;
    return 1;
}

pub fn GetOpenClipboardWindow() callconv(cc) w.HWND {
    return if (open) opened_by else 0;
}

// This program's window that emptied it last (another program's: 0)
pub fn GetClipboardOwner() callconv(cc) w.HWND {
    if (owner != 0 and core.wndOf(owner) == null) owner = 0;
    return owner;
}

pub fn GetClipboardViewer() callconv(cc) w.HWND {
    return viewer;
}

// The formats there, in turn: text as CF_UNICODETEXT, CF_TEXT; 0 after
pub fn EnumClipboardFormats(format: w.UINT) callconv(cc) w.UINT {
    if (!open or IsClipboardFormatAvailable(w.CF_UNICODETEXT) == 0) return 0;
    return switch (format) {
        0 => w.CF_UNICODETEXT,
        w.CF_UNICODETEXT => w.CF_TEXT,
        else => 0,
    };
}

// The first of the list there; 0: the clipboard empty, -1: none
pub fn GetPriorityClipboardFormat(list: ?[*]const w.UINT, n: i32) callconv(cc) i32 {
    if (CountClipboardFormats() == 0) return 0;
    const l = list orelse return -1;
    for (l[0..@intCast(@max(n, 0))]) |f| {
        if (IsClipboardFormatAvailable(f) != 0) return @intCast(f);
    }
    return -1;
}

pub fn CloseClipboard() callconv(cc) w.BOOL {
    if (!open) return 0;
    open = false;
    return 1;
}

pub fn EmptyClipboard() callconv(cc) w.BOOL {
    if (!open) return 0;
    owner = opened_by;
    setText("");
    return 1;
}

// The text taken over: copied to ZWIN, the block freed
pub fn SetClipboardData(format: w.UINT, h: w.HANDLE) callconv(cc) w.HANDLE {
    if (!open or h == 0) return 0;
    const data = block(h)[header..];
    var buf: [65536]u8 = undefined;
    const text: []const u8 = switch (format) {
        w.CF_UNICODETEXT => w.fromWide(@ptrCast(@alignCast(data.ptr)), @intCast(std.mem.indexOfScalar(u16, @as([*]const u16, @ptrCast(@alignCast(data.ptr)))[0 .. data.len / 2], 0) orelse data.len / 2), &buf),
        w.CF_TEXT => data[0 .. std.mem.indexOfScalar(u8, data, 0) orelse data.len],
        else => return 0,
    };
    setText(text);
    _ = GlobalFree(h);
    return h; // as Windows (the block the system's now)
}

pub fn GetClipboardData(format: w.UINT) callconv(cc) w.HANDLE {
    if (!open) return 0;
    var buf: [65536]u8 = undefined;
    const text = getText(&buf);
    if (given != 0) given = GlobalFree(given);
    switch (format) {
        w.CF_TEXT => {
            given = GlobalAlloc(0, text.len + 1);
            if (given == 0) return 0;
            const out: [*]u8 = @ptrFromInt(given);
            @memcpy(out[0..text.len], text);
            out[text.len] = 0;
        },
        w.CF_UNICODETEXT => {
            var wide: [65537]u16 = undefined;
            const n = w.toWide(text, &wide);
            given = GlobalAlloc(0, (n + 1) * 2);
            if (given == 0) return 0;
            const out: [*]u16 = @ptrFromInt(given);
            @memcpy(out[0 .. n + 1], wide[0 .. n + 1]);
        },
        else => return 0,
    }
    return given;
}

pub fn IsClipboardFormatAvailable(format: w.UINT) callconv(cc) w.BOOL {
    if (format != w.CF_TEXT and format != w.CF_UNICODETEXT) return 0;
    if (!core.ensure()) return 0;
    var one: [1]u8 = undefined;
    const n = core.client.getClipboard(&one) catch return 0;
    return @intFromBool(n > 0);
}

// For the edit control

pub fn setText(text: []const u8) void {
    if (!core.ensure()) return;
    core.client.setClipboard(text) catch return;
    last_hash = std.hash.Wyhash.hash(0, text);
    changed();
}

pub fn getText(buf: []u8) []u8 {
    if (!core.ensure()) return buf[0..0];
    const n = core.client.getClipboard(buf) catch return buf[0..0];
    return buf[0..@min(n, buf.len)];
}

// CHANGES: a number that grows with each change seen (this program's,
// or the text found different), listeners told (WM_CLIPBOARDUPDATE)
var sequence: w.DWORD = 1;
var last_hash: u64 = 0;
var listeners: std.ArrayListUnmanaged(w.HWND) = .empty;

fn changed() void {
    sequence +%= 1;
    for (listeners.items) |h| core.post(h, 0x031D, 0, 0); // WM_CLIPBOARDUPDATE
    if (viewer != 0) core.post(viewer, 0x0308, 0, 0); // WM_DRAWCLIPBOARD
}

// THE VIEWERS' CHAIN (older than listeners): the last one set is told
// (WM_DRAWCLIPBOARD) and passes it on to the one before (its own job)
var viewer: w.HWND = 0;

pub fn SetClipboardViewer(h: w.HWND) callconv(cc) w.HWND {
    const before = viewer;
    viewer = h;
    if (h != 0) core.post(h, 0x0308, 0, 0); // told at once, as Windows
    return before;
}

// h leaves; next takes its place (the chain told: WM_CHANGECBCHAIN)
pub fn ChangeClipboardChain(h: w.HWND, next: w.HWND) callconv(cc) w.BOOL {
    if (viewer == h) {
        viewer = next;
    } else if (viewer != 0) {
        // WM_CHANGECBCHAIN:
        _ = core.SendMessageW(viewer, 0x030D, h, @bitCast(next));
    }
    return 1;
}

pub fn GetClipboardSequenceNumber() callconv(cc) w.DWORD {
    var buf: [65536]u8 = undefined;
    const h = std.hash.Wyhash.hash(0, getText(&buf));
    if (h != last_hash) {
        last_hash = h;
        sequence +%= 1;
    }
    return sequence;
}

pub fn CountClipboardFormats() callconv(cc) i32 {
    // text: CF_TEXT and CF_UNICODETEXT:
    return if (IsClipboardFormatAvailable(w.CF_UNICODETEXT) != 0) 2 else 0;
}

pub fn AddClipboardFormatListener(h: w.HWND) callconv(cc) w.BOOL {
    if (h == 0) return 0;
    for (listeners.items) |l| if (l == h) return 1;
    listeners.append(core.a, h) catch return 0;
    return 1;
}

pub fn RemoveClipboardFormatListener(h: w.HWND) callconv(cc) w.BOOL {
    for (listeners.items, 0..) |l, i| if (l == h) {
        _ = listeners.swapRemove(i);
        return 1;
    };
    return 0;
}

// REGISTERED FORMATS: a number from 0xC000 per name (case ignored);
// their data stays in the program (only text reaches ZWIN)
var format_names: std.ArrayListUnmanaged([]u8) = .empty;

fn registerFormat(name: []const u8) w.UINT {
    if (name.len == 0) return 0;
    for (format_names.items, 0..) |n, i| if (std.ascii.eqlIgnoreCase(n, name)) return @intCast(0xC000 + i);
    if (format_names.items.len >= 0x3FFF) return 0;
    const copy = core.a.dupe(u8, name) catch return 0;
    format_names.append(core.a, copy) catch {
        core.a.free(copy);
        return 0;
    };
    return @intCast(0xC000 + format_names.items.len - 1);
}

pub fn RegisterClipboardFormatW(name: ?[*:0]const u16) callconv(cc) w.UINT {
    var buf: [512]u8 = undefined;
    return registerFormat(w.fromWide(name orelse return 0, -1, &buf));
}

pub fn RegisterClipboardFormatA(name: ?[*:0]const u8) callconv(cc) w.UINT {
    return registerFormat(std.mem.span(name orelse return 0));
}

fn formatName(format: w.UINT) ?[]const u8 {
    if (format < 0xC000 or format - 0xC000 >= format_names.items.len) return null;
    return format_names.items[format - 0xC000];
}

pub fn GetClipboardFormatNameW(format: w.UINT, out: ?[*]u16, max: i32) callconv(cc) i32 {
    const n = formatName(format) orelse return 0;
    const o = out orelse return 0;
    if (max <= 0) return 0;
    var wide: [512]u16 = undefined;
    const len = @min(w.toWide(n, &wide), @as(usize, @intCast(max - 1)));
    @memcpy(o[0..len], wide[0..len]);
    o[len] = 0;
    return @intCast(len);
}

pub fn GetClipboardFormatNameA(format: w.UINT, out: ?[*]u8, max: i32) callconv(cc) i32 {
    const n = formatName(format) orelse return 0;
    const o = out orelse return 0;
    if (max <= 0) return 0;
    const len = @min(n.len, @as(usize, @intCast(max - 1)));
    @memcpy(o[0..len], n[0..len]);
    o[len] = 0;
    return @intCast(len);
}
