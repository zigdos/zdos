// THE PLACES of the file and folder choosers: a list box on their
// left (Home, Desktop, each drive by its label), as EXPLORER's chooser has;
// the files' list then holds the folder's items only
const std = @import("std");
const zdos = @import("zdos");
const w = zdos.win32;
const HWND = w.HWND;

const max = 32;
var paths: [max][300]u8 = undefined;
var lens: [max]usize = @splat(0);
var count: usize = 0;

fn add(h: HWND, id: i32, label: []const u8, path: []const u8) void {
    const u = zdos.library(zdos.user_api.Api, "USER") catch return;
    if (count == max or path.len > paths[0].len) return;
    @memcpy(paths[count][0..path.len], path);
    lens[count] = path.len;
    count += 1;
    var wide: [300]u16 = undefined;
    const n = w.toWide(label[0..@min(label.len, 290)], wide[0..299]);
    wide[n] = 0;
    _ = u.SendDlgItemMessageW(h, id, w.LB_ADDSTRING, 0, @bitCast(@intFromPtr(&wide)));
}

fn isDir(p: []const u8) bool {
    const d = zdos.openDir(p) catch return false;
    d.close();
    return true;
}

// The places into list box id (made without LBS_SORT)
pub fn fill(h: HWND, id: i32) void {
    const u = zdos.library(zdos.user_api.Api, "USER") catch return;
    _ = u.SendDlgItemMessageW(h, id, w.LB_RESETCONTENT, 0, 0);
    count = 0;
    var hb: [300]u8 = undefined;
    if (zdos.getVar("HOME", &hb)) |home| if (isDir(home)) {
        add(h, id, "Home", home);
        var db: [300]u8 = undefined;
        if (std.fmt.bufPrint(&db, "{s}\\Desktop", .{home})) |desk| {
            if (isDir(desk)) add(h, id, "Desktop", desk);
        } else |_| {}
    };
    var letters: [26]u8 = undefined;
    for (zdos.getDrives(&letters)) |d| {
        const up = std.ascii.toUpper(d);
        const info = zdos.driveInfo(up) catch continue;
        var lb: [80]u8 = undefined;
        const name = info.label();
        const label = std.fmt.bufPrint(&lb, "{s} ({c}:)", .{ if (name.len > 0) name else if (info.floppy) "Floppy" else "Drive", up }) catch continue;
        var rb: [3]u8 = .{ up, ':', '\\' };
        add(h, id, label, &rb);
    }
}

// The place at row i
pub fn at(i: isize) ?[]const u8 {
    if (i < 0 or i >= count) return null;
    const k: usize = @intCast(i);
    return paths[k][0..lens[k]];
}

// WM_CTLCOLORLISTBOX for the places' list (lp): the dialog's own
// background (a panel, not a field), a brush of its colour (kept,
// one per colour); 0 for other lists
var panel_brush: usize = 0;
var panel_color: u32 = 0xFFFFFFFF;

pub fn color(h: HWND, id: i32, lp: isize) isize {
    const u = zdos.library(zdos.user_api.Api, "USER") catch return 0;
    if (u.GetDlgItem(h, id) != @as(usize, @bitCast(lp))) return 0;
    const g = zdos.library(zdos.gdi_api.Api, "GDI") catch return 0;
    const c = g.zdos_gdi_sys_color(15); // COLOR_BTNFACE: the dialogs'
    if (c != panel_color or panel_brush == 0) {
        panel_brush = g.CreateSolidBrush(c);
        panel_color = c;
    }
    return @bitCast(panel_brush);
}

// THE ITEMS' LIST (owner-drawn: LBS_OWNERDRAWFIXED | LBS_HASSTRINGS):
// each row ZDOS's icon (a folder, "..", a program, a file) and its
// name (a folder's without its "\")

const DRAWITEMSTRUCT = extern struct { CtlType: u32, CtlID: u32, itemID: u32, itemAction: u32, itemState: u32, hwndItem: HWND, hDC: usize, rcItem: w.RECT, itemData: usize };
const MEASUREITEMSTRUCT = extern struct { CtlType: u32, CtlID: u32, itemID: u32, itemWidth: u32, itemHeight: u32, itemData: usize };

// WM_MEASUREITEM: a row 12 dialog units high (16 pixels at least)
pub fn measure(h: HWND, lp: isize) void {
    const u = zdos.library(zdos.user_api.Api, "USER") catch return;
    const mi: *MEASUREITEMSTRUCT = @ptrFromInt(@as(usize, @bitCast(lp)));
    var r: w.RECT = .{ .left = 0, .top = 0, .right = 0, .bottom = 12 };
    _ = u.MapDialogRect(h, &r);
    mi.itemHeight = @intCast(@max(16, r.bottom));
}

// WM_DRAWITEM of list id: true if it was its (folders: each row a
// folder, as Browse for Folder's, named without the "\")
pub fn drawEntry(id: i32, lp: isize, folders: bool) bool {
    const di: *const DRAWITEMSTRUCT = @ptrFromInt(@as(usize, @bitCast(lp)));
    if (di.CtlID != @as(u32, @bitCast(id)) or di.itemID == 0xFFFFFFFF) return false;
    const u = zdos.library(zdos.user_api.Api, "USER") catch return true;
    const g = zdos.library(zdos.gdi_api.Api, "GDI") catch return true;
    var wide: [300]u16 = undefined;
    const n = u.SendMessageW(di.hwndItem, w.LB_GETTEXT, di.itemID, @bitCast(@intFromPtr(&wide)));
    if (n < 0) return true;
    var nb: [600]u8 = undefined;
    const line = w.fromWide(@ptrCast(&wide), @intCast(n), &nb);
    const folder = folders or std.mem.eql(u8, line, "..") or std.mem.endsWith(u8, line, "\\");
    const program = std.ascii.endsWithIgnoreCase(line, ".APP") or std.ascii.endsWithIgnoreCase(line, ".EXE");
    const name = if (std.mem.endsWith(u8, line, "\\") and line.len > 1) line[0 .. line.len - 1] else line;
    const r = di.rcItem;
    const sel = di.itemState & 1 != 0; // ODS_SELECTED
    // COLOR_HIGHLIGHT:
    if (sel) _ = g.zdos_gdi_fill_rect(di.hDC, &r, g.zdos_gdi_sys_color_brush(13));
    const size = @max(8, r.bottom - r.top - 6);
    const icon = u.zdos_user_kind_icon(if (folder) 0 else if (program) 2 else 1, size);
    if (icon != 0) _ = u.DrawIconEx(di.hDC, r.left + 6, r.top + @divFloor(r.bottom - r.top - size, 2), icon, size, size, 0, 0, 3); // DI_NORMAL
    const old = g.SelectObject(di.hDC, @bitCast(u.SendMessageW(di.hwndItem, 0x0031, 0, 0))); // WM_GETFONT
    defer _ = g.SelectObject(di.hDC, old);
    _ = g.SetBkMode(di.hDC, 1); // TRANSPARENT
    // COLOR_HIGHLIGHTTEXT, COLOR_WINDOWTEXT:
    _ = g.SetTextColor(di.hDC, g.zdos_gdi_sys_color(if (sel) 14 else 8));
    var tr: w.RECT = .{ .left = r.left + 6 + size + 8, .top = r.top, .right = r.right - 4, .bottom = r.bottom };
    var tw: [300]u16 = undefined;
    const k = w.toWide(name, &tw);
    _ = g.zdos_gdi_draw_text_w(di.hDC, &tw, @intCast(k), &tr, w.DT_SINGLELINE | w.DT_VCENTER | w.DT_NOPREFIX | 0x8000); // DT_END_ELLIPSIS
    return true;
}

// Up from path: its parent folder, or null at a drive's root
pub fn parentOf(path: []const u8) ?[]const u8 {
    const p = std.mem.trimRight(u8, path, "\\");
    const cut = std.mem.lastIndexOfScalar(u8, p, '\\') orelse return null;
    return if (cut <= 2) path[0 .. cut + 1] else p[0..cut];
}

// The row of the place path is (exactly) selected, else none: a
// place clicked from inside it goes there
pub fn mark(h: HWND, id: i32, path: []const u8) void {
    const u = zdos.library(zdos.user_api.Api, "USER") catch return;
    var row: isize = -1;
    const want = std.mem.trimRight(u8, path, "\\");
    for (0..count) |k| {
        if (std.ascii.eqlIgnoreCase(std.mem.trimRight(u8, paths[k][0..lens[k]], "\\"), want)) row = @intCast(k);
    }
    _ = u.SendDlgItemMessageW(h, id, w.LB_SETCURSEL, @bitCast(row), 0);
}
