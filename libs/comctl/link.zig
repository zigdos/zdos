// LINKS (SysLink): text with <a href="URL" id="ID">text</a> links in
// the hot-light colour, underlined, wrapped at the control's width.
// A click on a link, or Enter on the focused one, sends NM_CLICK or
// NM_RETURN with NMLINK (its index, id, URL) to the parent.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../comctl.zig");
const w = zdos.win32;
const cc = core.cc;
const a = core.a;
const HWND = w.HWND;
const UINT = w.UINT;
const WPARAM = w.WPARAM;
const LPARAM = w.LPARAM;
const LRESULT = w.LRESULT;
const U = w.WM_USER;

const LM_HITTEST = U + 0x300;
const LM_GETIDEALHEIGHT = U + 0x301;
const LM_SETITEM = U + 0x302;
const LM_GETITEM = U + 0x303;
const LIF_ITEMINDEX = 0x1;
const LIF_STATE = 0x2;
const LIF_ITEMID = 0x4;
const LIF_URL = 0x8;
const LIS_FOCUSED = 0x1;
const LIS_ENABLED = 0x2;
const LIS_VISITED = 0x4;
const NM_CLICK: i32 = -2;
const NM_RETURN: i32 = -4;
const WM_NOTIFY = 0x004E;
const max_id = 48;
const max_url = 2048 + 32 + 4;

const LITEM = extern struct {
    mask: UINT,
    iLink: i32,
    state: UINT,
    stateMask: UINT,
    szID: [max_id]u16,
    szUrl: [max_url]u16,
};
const NMLINK = extern struct { hdr: extern struct { hwndFrom: HWND, idFrom: usize, code: i32 }, item: LITEM };
const LHITTESTINFO = extern struct { pt: w.POINT, item: LITEM };

// A run of the text: plain, or a link's (its index)
const Run = struct { text: []u16, link: ?usize = null, rect: w.RECT = .{} };
const Link = struct { id: []u16, url: []u16, state: UINT = LIS_ENABLED };

const Ctl = struct {
    runs: std.ArrayListUnmanaged(Run) = .empty,
    links: std.ArrayListUnmanaged(Link) = .empty,
    font: w.HANDLE = 0,
    focus: usize = 0,

    fn clear(c: *Ctl) void {
        for (c.runs.items) |r| a.free(r.text);
        for (c.links.items) |l| {
            a.free(l.id);
            a.free(l.url);
        }
        c.runs.clearRetainingCapacity();
        c.links.clearRetainingCapacity();
    }
};

pub fn register() void {
    core.register("SysLink", proc);
}

// An attribute's value in a tag (name="value" or name='value')
fn attr(tag: []const u16, name: []const u8) []const u16 {
    var i: usize = 0;
    while (i + name.len < tag.len) : (i += 1) {
        var same = true;
        for (name, 0..) |ch, k| {
            if (std.ascii.toLower(@truncate(tag[i + k])) != ch) {
                same = false;
                break;
            }
        }
        if (!same) continue;
        var j = i + name.len;
        while (j < tag.len and tag[j] == ' ') j += 1;
        if (j >= tag.len or tag[j] != '=') continue;
        j += 1;
        while (j < tag.len and tag[j] == ' ') j += 1;
        if (j >= tag.len) return &.{};
        const q = tag[j];
        if (q == '"' or q == '\'') {
            const end = std.mem.indexOfScalarPos(u16, tag, j + 1, q) orelse tag.len;
            return tag[j + 1 .. end];
        }
        var end = j;
        while (end < tag.len and tag[end] != ' ') end += 1;
        return tag[j..end];
    }
    return &.{};
}

fn startsTag(t: []const u16, i: usize, name: []const u8) bool {
    if (i + name.len > t.len) return false;
    for (name, 0..) |ch, k| if (std.ascii.toLower(@truncate(t[i + k])) != ch) return false;
    return true;
}

fn parse(c: *Ctl, text: []const u16) void {
    c.clear();
    var i: usize = 0;
    var plain_from: usize = 0;
    while (i < text.len) {
        if (text[i] == '<' and (startsTag(text, i + 1, "a ") or startsTag(text, i + 1, "a>"))) {
            const tag_end = std.mem.indexOfScalarPos(u16, text, i, '>') orelse break;
            const close = blk: {
                var k = tag_end + 1;
                while (k + 3 < text.len) : (k += 1) if (text[k] == '<' and text[k + 1] == '/' and (text[k + 2] == 'a' or text[k + 2] == 'A') and text[k + 3] == '>') break :blk k;
                break :blk text.len;
            };
            if (i > plain_from) c.runs.append(a, .{ .text = a.dupe(u16, text[plain_from..i]) catch return }) catch return;
            const tag = text[i + 1 .. tag_end];
            c.links.append(a, .{ .id = a.dupe(u16, attr(tag, "id")) catch return, .url = a.dupe(u16, attr(tag, "href")) catch return }) catch return;
            c.runs.append(a, .{ .text = a.dupe(u16, text[tag_end + 1 .. close]) catch return, .link = c.links.items.len - 1 }) catch return;
            i = @min(text.len, close + 4);
            plain_from = i;
            continue;
        }
        i += 1;
    }
    if (plain_from < text.len) c.runs.append(a, .{ .text = a.dupe(u16, text[plain_from..]) catch return }) catch {};
}

fn ctlOf(h: HWND) ?*Ctl {
    return core.state(Ctl, h);
}

fn paint(h: HWND, c: *Ctl) void {
    const u = core.user;
    const g = core.gdi;
    var ps: w.PAINTSTRUCT = undefined;
    const dc = u.BeginPaint(h, &ps);
    defer _ = u.EndPaint(h, &ps);
    var r: w.RECT = undefined;
    _ = u.GetClientRect(h, &r);
    // the parent's background (WM_CTLCOLORSTATIC's brush, else the face):
    const br: w.HANDLE = @bitCast(u.SendMessageW(u.GetParent(h), 0x0138, dc, @bitCast(h)));
    _ = g.zdos_gdi_fill_rect(dc, &r, if (br != 0) br else g.zdos_gdi_sys_color_brush(15));
    const old = g.SelectObject(dc, if (c.font != 0) c.font else g.GetStockObject(17));
    defer _ = g.SelectObject(dc, old);
    _ = g.SetBkMode(dc, 1);
    var x: i32 = 0;
    var y: i32 = 0;
    var line: i32 = 16;
    for (c.runs.items) |*run| {
        var sz: w.SIZE = undefined;
        _ = g.GetTextExtentPoint32W(dc, run.text.ptr, @intCast(run.text.len), &sz);
        line = @max(line, sz.cy);
        if (x > 0 and x + sz.cx > r.right) {
            x = 0;
            y += line;
        }
        run.rect = .{ .left = x, .top = y, .right = x + sz.cx, .bottom = y + sz.cy };
        _ = g.SetTextColor(dc, if (run.link != null) g.zdos_gdi_sys_color(26) else g.zdos_gdi_sys_color(8)); // COLOR_HOTLIGHT, COLOR_WINDOWTEXT
        _ = g.TextOutW(dc, x, y, run.text.ptr, @intCast(run.text.len));
        if (run.link != null) {
            const ul = g.CreateSolidBrush(g.zdos_gdi_sys_color(26));
            const ur: w.RECT = .{ .left = x, .top = y + sz.cy - 1, .right = x + sz.cx, .bottom = y + sz.cy };
            _ = g.zdos_gdi_fill_rect(dc, &ur, ul);
            _ = g.DeleteObject(ul);
        }
        x += sz.cx;
    }
}

fn linkAt(c: *const Ctl, x: i32, y: i32) ?usize {
    for (c.runs.items) |run| {
        const l = run.link orelse continue;
        if (x >= run.rect.left and x < run.rect.right and y >= run.rect.top and y < run.rect.bottom) return l;
    }
    return null;
}

fn fillItem(c: *const Ctl, i: usize, it: *LITEM) void {
    const l = c.links.items[i];
    it.iLink = @intCast(i);
    it.state = l.state;
    it.szID = @splat(0);
    it.szUrl = @splat(0);
    @memcpy(it.szID[0..@min(l.id.len, max_id - 1)], l.id[0..@min(l.id.len, max_id - 1)]);
    @memcpy(it.szUrl[0..@min(l.url.len, max_url - 1)], l.url[0..@min(l.url.len, max_url - 1)]);
}

fn notify(h: HWND, c: *const Ctl, i: usize, code: i32) void {
    var nm: NMLINK = undefined;
    const id: usize = @bitCast(core.user.GetWindowLongPtrW(h, -12)); // GWLP_ID
    nm.hdr = .{ .hwndFrom = h, .idFrom = id, .code = code };
    nm.item.mask = LIF_ITEMINDEX | LIF_STATE | LIF_ITEMID | LIF_URL;
    nm.item.stateMask = 0;
    fillItem(c, i, &nm.item);
    c.links.items[i].state |= LIS_VISITED;
    _ = core.user.SendMessageW(core.user.GetParent(h), WM_NOTIFY, id, @bitCast(@intFromPtr(&nm)));
}

fn proc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    const u = core.user;
    if (msg == w.WM_NCCREATE) {
        if (core.make(Ctl, h) == 0) return 0;
        const cs: *const w.CREATESTRUCTW = @ptrFromInt(@as(usize, @bitCast(lp)));
        if (ctlOf(h)) |c| if (cs.lpszName != 0) parse(c, std.mem.span(@as([*:0]const u16, @ptrFromInt(cs.lpszName))));
        return u.DefWindowProcW(h, msg, wp, lp);
    }
    const c = ctlOf(h) orelse return u.DefWindowProcW(h, msg, wp, lp);
    const mx: i32 = @as(i16, @bitCast(@as(u16, @truncate(@as(usize, @bitCast(lp))))));
    const my: i32 = @as(i16, @bitCast(@as(u16, @truncate(@as(usize, @bitCast(lp)) >> 16))));
    switch (msg) {
        w.WM_NCDESTROY => {
            c.clear();
            c.runs.deinit(a);
            c.links.deinit(a);
            core.drop(Ctl, h);
            return u.DefWindowProcW(h, msg, wp, lp);
        },
        w.WM_SETTEXT => {
            const r = u.DefWindowProcW(h, msg, wp, lp);
            const p: ?[*:0]const u16 = @ptrFromInt(@as(usize, @bitCast(lp)));
            parse(c, if (p) |t| std.mem.span(t) else &.{});
            _ = u.InvalidateRect(h, null, 1);
            return r;
        },
        w.WM_SETFONT => {
            c.font = wp;
            if (lp != 0) _ = u.InvalidateRect(h, null, 1);
            return 0;
        },
        w.WM_GETFONT => return @bitCast(c.font),
        w.WM_PAINT => {
            paint(h, c);
            return 0;
        },
        w.WM_ERASEBKGND => return 1,
        w.WM_GETDLGCODE => return 0x0080, // DLGC_WANTCHARS
        w.WM_LBUTTONUP => {
            if (linkAt(c, mx, my)) |i| {
                c.focus = i;
                notify(h, c, i, NM_CLICK);
            }
            return 0;
        },
        w.WM_SETCURSOR => {
            var pt: w.POINT = undefined;
            _ = u.GetCursorPos(&pt);
            _ = u.ScreenToClient(h, &pt);
            if (linkAt(c, pt.x, pt.y) != null) {
                _ = u.SetCursor(u.LoadCursorW(0, 32649)); // IDC_HAND
                return 1;
            }
            return u.DefWindowProcW(h, msg, wp, lp);
        },
        w.WM_KEYDOWN => {
            if (wp == 0x0D and c.links.items.len > 0) notify(h, c, @min(c.focus, c.links.items.len - 1), NM_RETURN);
            if (wp == 0x09 and c.links.items.len > 0) c.focus = (c.focus + 1) % c.links.items.len;
            return 0;
        },
        LM_SETITEM, LM_GETITEM => {
            const it: *LITEM = @ptrFromInt(@as(usize, @bitCast(lp)));
            if (it.mask & LIF_ITEMINDEX == 0 or it.iLink < 0) return 0;
            const i: usize = @intCast(it.iLink);
            if (i >= c.links.items.len) return 0;
            if (msg == LM_GETITEM) {
                fillItem(c, i, it);
                return 1;
            }
            const l = &c.links.items[i];
            if (it.mask & LIF_STATE != 0) l.state = (l.state & ~it.stateMask) | (it.state & it.stateMask);
            if (it.mask & LIF_URL != 0) {
                a.free(l.url);
                l.url = a.dupe(u16, std.mem.sliceTo(&it.szUrl, 0)) catch &.{};
            }
            if (it.mask & LIF_ITEMID != 0) {
                a.free(l.id);
                l.id = a.dupe(u16, std.mem.sliceTo(&it.szID, 0)) catch &.{};
            }
            _ = u.InvalidateRect(h, null, 1);
            return 1;
        },
        LM_HITTEST => {
            const hi: *LHITTESTINFO = @ptrFromInt(@as(usize, @bitCast(lp)));
            const i = linkAt(c, hi.pt.x, hi.pt.y) orelse return 0;
            hi.item.mask = LIF_ITEMINDEX | LIF_STATE | LIF_ITEMID | LIF_URL;
            fillItem(c, i, &hi.item);
            return 1;
        },
        LM_GETIDEALHEIGHT => {
            var bottom: i32 = 16;
            for (c.runs.items) |run| bottom = @max(bottom, run.rect.bottom);
            return bottom;
        },
        else => return u.DefWindowProcW(h, msg, wp, lp),
    }
}
