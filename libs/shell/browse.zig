// THE FOLDER CHOOSER (SHBrowseForFolder): a dialog of the folder's
// path (typed or chosen), the places on the left (Home, Desktop, the
// drives), its folders (a double click opens one, ".." goes up), OK
// and Cancel buttons. The program's callback hears BFFM_INITIALIZED
// and BFFM_SELCHANGED, and may send BFFM_SETSELECTION and BFFM_ENABLEOK.
// The result is an item ID list of the path.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../shell.zig");
const folders = @import("folders.zig");
const places = @import("places.zig");
const s = zdos.shell_api;
const w = zdos.win32;
const cc = core.cc;
const HWND = w.HWND;
const UINT = w.UINT;
const WPARAM = w.WPARAM;
const LPARAM = w.LPARAM;

const ID_TITLE = 100;
const ID_PATH = 101;
const ID_LIST = 102;
const ID_PLACES = 103;
const ID_UP = 104;
const IDOK = 1;
const IDCANCEL = 2;

const BFFM_INITIALIZED = 1;
const BFFM_SELCHANGED = 2;
const BFFM_ENABLEOK = w.WM_USER + 101;
const BFFM_SETSELECTIONA = w.WM_USER + 102;
const BFFM_SETSELECTIONW = w.WM_USER + 103;
const BFFM_SETSTATUSTEXTW = w.WM_USER + 104;
const BFFM_SETOKTEXT = w.WM_USER + 105;
const BFFM_SETEXPANDED = w.WM_USER + 106;

const BFFCALLBACK = *const fn (HWND, UINT, LPARAM, LPARAM) callconv(cc) i32;

var user: ?*const zdos.user_api.Api = null;

fn U() ?*const zdos.user_api.Api {
    if (user == null) user = zdos.library(zdos.user_api.Api, "USER") catch null;
    return user;
}

// One chooser at a time (it's modal)
const State = struct {
    info: *s.BROWSEINFOW,
    path: [600]u8 = undefined,
    path_len: usize = 0,
    result: ?*anyopaque = null,

    fn get(st: *const State) []const u8 {
        return st.path[0..st.path_len];
    }

    fn set(st: *State, p: []const u8) void {
        const n = @min(p.len, st.path.len);
        @memcpy(st.path[0..n], p[0..n]);
        st.path_len = n;
    }
};

var state: ?*State = null;

// THE TEMPLATE: built in memory, as a DIALOG resource

const Template = struct {
    buf: [1024]u8 align(4) = undefined,
    len: usize = 0,

    fn align4(t: *Template) void {
        while (t.len % 4 != 0) t.u8_(0);
    }

    fn u8_(t: *Template, v: u8) void {
        t.buf[t.len] = v;
        t.len += 1;
    }

    fn u16_(t: *Template, v: u16) void {
        std.mem.writeInt(u16, t.buf[t.len..][0..2], v, .little);
        t.len += 2;
    }

    fn u32_(t: *Template, v: u32) void {
        std.mem.writeInt(u32, t.buf[t.len..][0..4], v, .little);
        t.len += 4;
    }

    fn str(t: *Template, text: []const u8) void {
        var wide: [128]u16 = undefined;
        const n = w.toWide(text, &wide);
        for (wide[0..n]) |c| t.u16_(c);
        t.u16_(0);
    }

    // an item: one of the built-in classes (0x80 button ... 0x83 list box)
    fn item(t: *Template, style: u32, x: i16, y: i16, cx: i16, cy: i16, id: u16, class: u16, text: []const u8) void {
        t.align4();
        t.u32_(style | w.WS_CHILD | w.WS_VISIBLE);
        t.u32_(0);
        for ([_]i16{ x, y, cx, cy }) |v| t.u16_(@bitCast(v));
        t.u16_(id);
        t.u16_(0xFFFF);
        t.u16_(class);
        t.str(text);
        t.u16_(0);
    }
};

const DS_SETFONT = 0x40;
const DS_MODALFRAME = 0x80;
const WS_CAPTION = 0x00C00000;
const WS_SYSMENU = 0x00080000;
const WS_POPUP = 0x80000000;
const WS_TABSTOP = 0x00010000;
const WS_BORDER = 0x00800000;
const ES_AUTOHSCROLL = 0x80;
const BS_DEFPUSHBUTTON = 1;
const LBS_NOINTEGRALHEIGHT = 0x100;

fn template(t: *Template, title: []const u8) void {
    t.u32_(DS_SETFONT | DS_MODALFRAME | WS_POPUP | WS_CAPTION | WS_SYSMENU);
    t.u32_(0);
    t.u16_(7); // items
    for ([_]i16{ 0, 0, 320, 207 }) |v| t.u16_(@bitCast(v));
    t.u16_(0); // no menu
    t.u16_(0); // the dialog class
    t.str("Browse For Folder");
    t.u16_(8);
    t.str("MS Shell Dlg");
    t.item(0, 7, 7, 306, 18, ID_TITLE, 0x82, title);
    t.item(WS_TABSTOP, 7, 28, 16, 14, ID_UP, 0x80, "\u{2191}");
    t.item(ES_AUTOHSCROLL | WS_TABSTOP | WS_BORDER, 27, 28, 286, 14, ID_PATH, 0x81, "");
    t.item(w.LBS_NOTIFY | LBS_NOINTEGRALHEIGHT | WS_TABSTOP, 7, 46, 64, 134, ID_PLACES, 0x83, "");
    t.item(w.LBS_NOTIFY | LBS_NOINTEGRALHEIGHT | 0x10 | 0x40 | w.WS_VSCROLL | WS_TABSTOP | WS_BORDER, 76, 46, 237, 134, ID_LIST, 0x83, ""); // LBS_OWNERDRAWFIXED, LBS_HASSTRINGS
    t.item(BS_DEFPUSHBUTTON | WS_TABSTOP, 209, 186, 50, 14, IDOK, 0x80, "OK");
    t.item(WS_TABSTOP, 263, 186, 50, 14, IDCANCEL, 0x80, "Cancel");
}

// THE LIST: "..", the folder's folders by name (the drives are
// among the places)

fn addLine(h: HWND, text: []const u8) void {
    const u = U() orelse return;
    var wide: [300]u16 = undefined;
    _ = w.toWide(text, &wide);
    _ = u.SendDlgItemMessageW(h, ID_LIST, w.LB_ADDSTRING, 0, @bitCast(@intFromPtr(&wide)));
}

fn byName(_: void, x: []const u8, y: []const u8) bool {
    return std.ascii.lessThanIgnoreCase(x, y);
}

fn fill(h: HWND, st: *State) void {
    const u = U() orelse return;
    _ = u.SendDlgItemMessageW(h, ID_LIST, w.LB_RESETCONTENT, 0, 0);
    var wide: [600]u16 = undefined;
    _ = w.toWide(st.get(), &wide);
    _ = u.SetDlgItemTextW(h, ID_PATH, @ptrCast(&wide));
    places.mark(h, ID_PLACES, st.get());
    if (st.path_len > 3) addLine(h, "..");
    var arena = std.heap.ArenaAllocator.init(zdos.allocator);
    defer arena.deinit();
    const ar = arena.allocator();
    var dirs: std.ArrayListUnmanaged([]const u8) = .empty;
    if (zdos.openDir(st.get())) |d| {
        defer d.close();
        var e: zdos.DirEntry = undefined;
        while (d.next(&e) catch false) {
            const n = e.name();
            if (!e.is_dir or n.len == 0 or n[0] == '.') continue;
            dirs.append(ar, std.fmt.allocPrint(ar, "{s}\\", .{n}) catch continue) catch continue;
        }
    } else |_| {}
    std.mem.sort([]const u8, dirs.items, {}, byName);
    for (dirs.items) |n| addLine(h, n);
    tell(h, st, BFFM_SELCHANGED);
}

fn tell(h: HWND, st: *State, msg: UINT) void {
    const f = st.info.lpfn orelse return;
    const cb: BFFCALLBACK = @ptrCast(@alignCast(f));
    if (msg == BFFM_SELCHANGED) {
        const pidl = folders.pidlOf(st.get()) orelse return;
        defer folders.ILFree(pidl);
        _ = cb(h, msg, @bitCast(@intFromPtr(pidl)), st.info.lParam);
        return;
    }
    _ = cb(h, msg, 0, st.info.lParam);
}

// Into a line of the list: "..", a folder, a drive
fn enter(h: HWND, st: *State, line: []const u8) void {
    var nb: [600]u8 = undefined;
    if (std.mem.eql(u8, line, "..")) {
        const p = std.mem.trimRight(u8, st.get(), "\\");
        const cut = std.mem.lastIndexOfScalar(u8, p, '\\') orelse return;
        st.set(if (cut <= 2) p[0 .. cut + 1] else p[0..cut]);
    } else if (line.len == 3 and line[1] == ':') {
        st.set(line);
    } else {
        const name = std.mem.trimRight(u8, line, "\\");
        const base = st.get();
        const sep = if (base.len > 0 and base[base.len - 1] == '\\') "" else "\\";
        st.set(std.fmt.bufPrint(&nb, "{s}{s}{s}", .{ base, sep, name }) catch return);
    }
    fill(h, st);
}

fn lineAt(h: HWND, i: usize, buf: []u8) ?[]const u8 {
    const u = U() orelse return null;
    var wide: [300]u16 = undefined;
    const n = u.SendDlgItemMessageW(h, ID_LIST, w.LB_GETTEXT, i, @bitCast(@intFromPtr(&wide)));
    if (n < 0) return null;
    return w.fromWide(@ptrCast(&wide), @intCast(n), buf);
}

// The path field's text: where OK goes (a folder that's there)
fn typed(h: HWND, st: *State) bool {
    const u = U() orelse return false;
    var wide: [600]u16 = undefined;
    const n = u.GetDlgItemTextW(h, ID_PATH, &wide, wide.len);
    var buf: [600]u8 = undefined;
    const p = std.mem.trim(u8, w.fromWide(@ptrCast(&wide), @intCast(n), &buf), " ");
    const d = zdos.openDir(p) catch return false;
    d.close();
    st.set(p);
    return true;
}

fn proc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) isize {
    const st = state orelse return 0;
    const u = U() orelse return 0;
    switch (msg) {
        w.WM_INITDIALOG => {
            places.fill(h, ID_PLACES);
            fill(h, st);
            tell(h, st, BFFM_INITIALIZED);
            return 1;
        },
        0x0134 => return places.color(h, ID_PLACES, lp), // WM_CTLCOLORLISTBOX
        0x002C => { // WM_MEASUREITEM: the folders' rows
            places.measure(h, lp);
            return 1;
        },
        // WM_DRAWITEM:
        0x002B => return @intFromBool(places.drawEntry(ID_LIST, lp, true)),
        w.WM_COMMAND => {
            const id = wp & 0xFFFF;
            const code = wp >> 16;
            // Up, the folder's parent:
            if (id == ID_UP) {
                if (places.parentOf(st.get())) |p| {
                    var pb: [600]u8 = undefined;
                    @memcpy(pb[0..p.len], p);
                    st.set(pb[0..p.len]);
                    fill(h, st);
                }
                return 1;
            }
            // a place chosen, its folders shown:
            if (id == ID_PLACES and code == 1) { // LBN_SELCHANGE
                const i = u.SendDlgItemMessageW(h, ID_PLACES, w.LB_GETCURSEL, 0, 0);
                const p = places.at(i) orelse return 1;
                if (!std.ascii.eqlIgnoreCase(p, st.get())) {
                    st.set(p);
                    fill(h, st);
                }
                return 1;
            }
            if (id == ID_LIST and code == w.LBN_DBLCLK) {
                const i = u.SendDlgItemMessageW(h, ID_LIST, w.LB_GETCURSEL, 0, 0);
                var lb: [300]u8 = undefined;
                if (i >= 0) if (lineAt(h, @intCast(i), &lb)) |line| enter(h, st, line);
                return 1;
            }
            if (id == IDOK) {
                if (!typed(h, st)) return 1;
                st.result = folders.pidlOf(st.get());
                if (st.info.pszDisplayName) |out| {
                    const base = std.fs.path.basenameWindows(st.get());
                    const n = w.toWide(if (base.len > 0) base else st.get(), out[0..s.MAX_PATH]);
                    out[n] = 0;
                }
                _ = u.EndDialog(h, 1);
                return 1;
            }
            if (id == IDCANCEL) {
                _ = u.EndDialog(h, 0);
                return 1;
            }
        },
        // the program's callback asking:
        BFFM_SETSELECTIONW, BFFM_SETSELECTIONA => {
            var buf: [600]u8 = undefined;
            const p: []const u8 = if (wp != 0)
                (if (msg == BFFM_SETSELECTIONW) w.fromWide(@ptrFromInt(@as(usize, @bitCast(lp))), -1, &buf) else std.mem.span(@as([*:0]const u8, @ptrFromInt(@as(usize, @bitCast(lp))))))
            else
                folders.pathOfPidl(@ptrFromInt(@as(usize, @bitCast(lp))), &buf) orelse return 1;
            const d = zdos.openDir(p) catch return 1;
            d.close();
            st.set(p);
            fill(h, st);
            return 1;
        },
        BFFM_ENABLEOK => {
            if (u.GetDlgItem(h, IDOK) != 0) _ = u.EnableWindow(u.GetDlgItem(h, IDOK), @intFromBool(lp != 0));
            return 1;
        },
        BFFM_SETSTATUSTEXTW, BFFM_SETOKTEXT, BFFM_SETEXPANDED => return 1,
        else => {},
    }
    return 0;
}

pub fn SHBrowseForFolderW(info: ?*s.BROWSEINFOW) callconv(cc) ?*anyopaque {
    const i = info orelse return null;
    const u = U() orelse return null;
    if (state != null) return null;
    var st: State = .{ .info = i };
    // where it starts: the root's folder, else the current one:
    var rb: [600]u8 = undefined;
    if (folders.pathOfPidl(i.pidlRoot, &rb)) |p| st.set(p) else st.set(zdos.getCwd(&rb));
    var title_buf: [256]u8 = undefined;
    const title = if (i.lpszTitle) |t| w.fromWide(t, -1, &title_buf) else "";
    var t: Template = .{};
    template(&t, title);
    state = &st;
    defer state = null;
    _ = u.DialogBoxIndirectParamW(0, &t.buf, i.hwndOwner, proc, 0);
    return st.result;
}
