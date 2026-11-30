// THE CONSOLE: the program's screen and keyboard through ZDOS's calls;
// a redirected stream is no console: GetConsoleMode fails, as programs test.
// Code pages: UTF-8. Keys as KEY_EVENT records.
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const kern = @import("../kernel.zig");
const files = @import("files.zig");
const text = @import("text.zig");
const k = zdos.kernel_api;
const cc = kern.cc;
const E = kern.E;
const HANDLE = kern.HANDLE;
const BOOL = kern.BOOL;
const DWORD = kern.DWORD;
const UINT = k.UINT;

fn C() *const abi.ConsoleApi {
    return kern.api().console;
}

var output_cp: UINT = text.CP_UTF8;
var input_cp: UINT = text.CP_UTF8;

pub fn GetConsoleCP() callconv(cc) UINT {
    return input_cp;
}

pub fn GetConsoleOutputCP() callconv(cc) UINT {
    return output_cp;
}

pub fn SetConsoleCP(cp: UINT) callconv(cc) BOOL {
    if (text.IsValidCodePage(cp) == 0) return kern.failWith(E.INVALID_PARAMETER);
    input_cp = cp;
    return 1;
}

pub fn SetConsoleOutputCP(cp: UINT) callconv(cc) BOOL {
    if (text.IsValidCodePage(cp) == 0) return kern.failWith(E.INVALID_PARAMETER);
    output_cp = cp;
    return 1;
}

// MODES: kept; ENABLE_PROCESSED_INPUT | LINE | ECHO,
// ENABLE_PROCESSED_OUTPUT | WRAP_AT_EOL to begin with
var input_mode: DWORD = 0x7;
var output_mode: DWORD = 0x3;

fn consoleFile(h: HANDLE) ?*files.File {
    const f = files.fileOf(h) orelse return null;
    if (!f.console) {
        kern.setError(E.INVALID_HANDLE);
        return null;
    }
    return f;
}

pub fn GetConsoleMode(h: HANDLE, out: *DWORD) callconv(cc) BOOL {
    const f = consoleFile(h) orelse return 0;
    out.* = if (f.fd == files.std_in) input_mode else output_mode;
    return 1;
}

pub fn SetConsoleMode(h: HANDLE, mode: DWORD) callconv(cc) BOOL {
    const f = consoleFile(h) orelse return 0;
    if (f.fd == files.std_in) input_mode = mode else output_mode = mode;
    return 1;
}

fn print(f: *const files.File, s: []const u8) void {
    emit(f, s);
}

// Text to a console's screen: kept in its buffer's cells, on the
// screen when it is the one shown
pub fn emit(f: *const files.File, s: []const u8) void {
    lock.take();
    const sc = screenOf(f);
    const shown = f.screen == active;
    trace(sc, s, shown);
    lock.give();
    if (!shown) return;
    if (f.fd == files.std_err) C().print_error(s.ptr, s.len) else C().print(s.ptr, s.len);
}

pub fn WriteConsoleW(h: HANDLE, buf: ?*const anyopaque, n: DWORD, put: ?*DWORD, _: ?*anyopaque) callconv(cc) BOOL {
    const f = files.fileOf(h) orelse return 0;
    const src: [*]const u16 = @ptrCast(@alignCast(buf orelse return kern.failWith(E.INVALID_PARAMETER)));
    var out: [1024]u8 = undefined;
    var i: usize = 0;
    while (i < n) {
        const step = @min(n - i, 256);
        print(f, zdos.win32.fromWide(src + i, @intCast(step), &out));
        i += step;
    }
    if (put) |p| p.* = n;
    return 1;
}

pub fn WriteConsoleA(h: HANDLE, buf: ?*const anyopaque, n: DWORD, put: ?*DWORD, _: ?*anyopaque) callconv(cc) BOOL {
    const f = files.fileOf(h) orelse return 0;
    const src: [*]const u8 = @ptrCast(buf orelse return kern.failWith(E.INVALID_PARAMETER));
    print(f, src[0..n]);
    if (put) |p| p.* = n;
    return 1;
}

// A line from the standard input, as UTF-16
pub fn ReadConsoleW(h: HANDLE, buf: ?*anyopaque, n: DWORD, got: *DWORD, _: ?*anyopaque) callconv(cc) BOOL {
    _ = files.fileOf(h) orelse return 0;
    const out: [*]u16 = @ptrCast(@alignCast(buf orelse return kern.failWith(E.INVALID_PARAMETER)));
    var line: [1024]u8 = undefined;
    const len = C().read_input(&line, @min(line.len, n));
    var w: [1025]u16 = undefined;
    const units = zdos.win32.toWide(line[0..len], &w);
    const m = @min(units, n);
    @memcpy(out[0..m], w[0..m]);
    got.* = @intCast(m);
    return 1;
}

// KEYS: ZDOS's (its scan codes, characters) as KEY_EVENT records

fn virtualKey(key: abi.Key) u16 {
    const S = abi.Scan;
    if (key.char == 0) return switch (key.scan) {
        S.up => 0x26,
        S.down => 0x28,
        S.right => 0x27,
        S.left => 0x25,
        S.home => 0x24,
        S.end => 0x23,
        S.insert => 0x2D,
        S.delete => 0x2E,
        S.page_up => 0x21,
        S.page_down => 0x22,
        S.f1...S.f10 => 0x70 + key.scan - S.f1,
        S.f11 => 0x7A,
        S.f12 => 0x7B,
        S.esc => 0x1B,
        else => 0,
    };
    const c = key.char;
    return switch (c) {
        'a'...'z' => c - 32,
        'A'...'Z', '0'...'9', ' ' => c,
        '\r', '\n' => 0x0D,
        8 => 0x08,
        9 => 0x09,
        27 => 0x1B,
        else => 0,
    };
}

fn controlState(key: abi.Key) DWORD {
    const M = abi.Mod;
    var s: DWORD = 0;
    if (key.mods & M.shift != 0) s |= 0x10; // SHIFT_PRESSED
    if (key.mods & M.ctrl != 0) s |= 0x08; // LEFT_CTRL_PRESSED
    if (key.mods & M.alt != 0) s |= 0x02; // LEFT_ALT_PRESSED
    if (key.mods & M.caps_lock != 0) s |= 0x80; // CAPSLOCK_ON
    if (key.mods & M.num_lock != 0) s |= 0x20; // NUMLOCK_ON
    return s;
}

fn record(key: abi.Key, out: *k.INPUT_RECORD) void {
    out.* = .{ .EventType = 1, .Event = .{
        .bKeyDown = 1,
        .wRepeatCount = 1,
        .wVirtualKeyCode = virtualKey(key),
        .wVirtualScanCode = key.scan,
        .UnicodeChar = key.char,
        .dwControlKeyState = controlState(key),
    } };
}

// A key polled ahead (Peek), given by the next read
var ahead: ?abi.Key = null;

fn nextKey(wait: bool) ?abi.Key {
    if (ahead) |key| return key;
    var key: abi.Key = undefined;
    if (wait) {
        key = C().read_key();
    } else if (!C().poll_key(&key)) return null;
    ahead = key;
    return key;
}

pub fn ReadConsoleInputW(h: HANDLE, out: *k.INPUT_RECORD, n: DWORD, got: *DWORD) callconv(cc) BOOL {
    _ = consoleFile(h) orelse return 0;
    got.* = 0;
    if (n == 0) return 1;
    if (takeWritten(out, true)) {
        got.* = 1;
        return 1;
    }
    const key = nextKey(true).?;
    ahead = null;
    record(key, out);
    got.* = 1;
    return 1;
}

pub fn PeekConsoleInputW(h: HANDLE, out: *k.INPUT_RECORD, n: DWORD, got: *DWORD) callconv(cc) BOOL {
    _ = consoleFile(h) orelse return 0;
    got.* = 0;
    if (n == 0) return 1;
    if (takeWritten(out, false)) {
        got.* = 1;
        return 1;
    }
    const key = nextKey(false) orelse return 1;
    record(key, out);
    got.* = 1;
    return 1;
}

// The same record: the character as one byte (UTF-8's first, ASCII)
pub fn PeekConsoleInputA(h: HANDLE, out: *k.INPUT_RECORD, n: DWORD, got: *DWORD) callconv(cc) BOOL {
    const ok = PeekConsoleInputW(h, out, n, got);
    if (got.* > 0 and out.Event.UnicodeChar > 0x7F) out.Event.UnicodeChar = '?';
    return ok;
}

pub fn GetNumberOfConsoleInputEvents(h: HANDLE, out: *DWORD) callconv(cc) BOOL {
    _ = consoleFile(h) orelse return 0;
    out.* = @as(DWORD, @intFromBool(nextKey(false) != null)) + writtenCount();
    return 1;
}

pub fn FlushConsoleInputBuffer(h: HANDLE) callconv(cc) BOOL {
    _ = consoleFile(h) orelse return 0;
    ahead = null;
    lock.take();
    written_n = 0;
    lock.give();
    var key: abi.Key = undefined;
    while (C().poll_key(&key)) {}
    return 1;
}

// THE SCREEN

pub fn GetConsoleScreenBufferInfo(h: HANDLE, out: *k.CONSOLE_SCREEN_BUFFER_INFO) callconv(cc) BOOL {
    const f = consoleFile(h) orelse return 0;
    const size = C().screen_size();
    lock.take();
    const sc = screenOf(f);
    const at: abi.Pos = if (f.screen == active) C().get_cursor() else .{ .col = sc.x, .row = sc.y };
    const attr = sc.attr;
    lock.give();
    const cols: i16 = @intCast(@min(size.col, 0x7FFF));
    const rows: i16 = @intCast(@min(size.row, 0x7FFF));
    out.* = .{
        .dwSize = .{ .X = cols, .Y = rows },
        .dwCursorPosition = .{ .X = @intCast(@min(at.col, 0x7FFF)), .Y = @intCast(@min(at.row, 0x7FFF)) },
        .wAttributes = attr,
        .srWindow = .{ .Left = 0, .Top = 0, .Right = cols - 1, .Bottom = rows - 1 },
        .dwMaximumWindowSize = .{ .X = cols, .Y = rows },
    };
    return 1;
}

// FOREGROUND_* and BACKGROUND_* are the VGA colors' bits, as ZDOS's
pub fn SetConsoleTextAttribute(h: HANDLE, attr: u16) callconv(cc) BOOL {
    const f = consoleFile(h) orelse return 0;
    lock.take();
    screenOf(f).attr = attr;
    lock.give();
    if (f.screen == active) color(attr);
    return 1;
}

fn color(attr: u16) void {
    C().set_color(@enumFromInt(attr & 0xF), @enumFromInt((attr >> 4) & 0xF));
}

// Ctrl+C ends the program, as ZDOS has it; handlers are kept, not called
var handlers: [8]?k.CTRL_HANDLER = @splat(null);

pub fn SetConsoleCtrlHandler(f: ?k.CTRL_HANDLER, add: BOOL) callconv(cc) BOOL {
    const h = f orelse return 1; // NULL: Ctrl+C ignored or not; ZDOS decides
    for (&handlers) |*slot| {
        if (add != 0 and slot.* == null) {
            slot.* = h;
            return 1;
        }
        if (add == 0 and slot.* == h) {
            slot.* = null;
            return 1;
        }
    }
    return if (add != 0) kern.failWith(E.NOT_ENOUGH_MEMORY) else kern.failWith(E.INVALID_PARAMETER);
}

// THE TITLE: kept (ZDOS's console has none to show)
var title: [256]u16 = @splat(0);

pub fn SetConsoleTitleW(t: ?[*:0]const u16) callconv(cc) BOOL {
    const p = t orelse return kern.failWith(E.INVALID_PARAMETER);
    const n = @min(zdos.win32.wideLen(p), title.len - 1);
    lock.take();
    defer lock.give();
    @memcpy(title[0..n], p[0..n]);
    title[n] = 0;
    return 1;
}

pub fn SetConsoleTitleA(t: ?[*:0]const u8) callconv(cc) BOOL {
    const p = t orelse return kern.failWith(E.INVALID_PARAMETER);
    var w: [256]u16 = undefined;
    _ = zdos.win32.toWide(std.mem.span(p), &w);
    return SetConsoleTitleW(@ptrCast(&w));
}

// The title's units copied (cap - 1 at most), its 0 after
pub fn GetConsoleTitleW(o: ?[*]u16, cap: DWORD) callconv(cc) DWORD {
    const p = o orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
    if (cap == 0) return 0;
    lock.take();
    defer lock.give();
    const n = @min(zdos.win32.wideLen(&title), cap - 1);
    @memcpy(p[0..n], title[0..n]);
    p[n] = 0;
    return @intCast(n);
}

pub fn GetConsoleTitleA(o: ?[*]u8, cap: DWORD) callconv(cc) DWORD {
    const p = o orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
    if (cap == 0) return 0;
    var w: [256]u16 = undefined;
    const n = GetConsoleTitleW(&w, w.len);
    var b: [800]u8 = undefined;
    const s = zdos.win32.fromWide(&w, @intCast(n), &b);
    const m = @min(s.len, cap - 1);
    @memcpy(p[0..m], s[0..m]);
    p[m] = 0;
    return @intCast(m);
}

pub fn GetConsoleWindow() callconv(cc) usize {
    return 0;
}

// Every program has ZDOS's console (a window's has it unseen): one
// to have, keep or join is always there
pub fn AllocConsole() callconv(cc) BOOL {
    return 1;
}

pub fn FreeConsole() callconv(cc) BOOL {
    return 1;
}

pub fn AttachConsole(_: DWORD) callconv(cc) BOOL {
    return 1;
}

// SCREEN BUFFERS: each a grid of cells (character, attribute) kept
// here, ZDOS's screen having no reading back; the shown one drawn
// on the screen as it changes. A buffer is the screen's size.
// Not drawn: the bottom right cell (it would scroll the screen).

const Cell = extern struct { ch: u16 = ' ', attr: u16 = 0x07 };

const Screen = struct {
    cells: []Cell = &.{},
    cols: u16 = 0,
    rows: u16 = 0,
    x: u16 = 0, // the cursor of a buffer not shown
    y: u16 = 0,
    attr: u16 = 0x07,
    used: bool = false,
    cursor_size: DWORD = 25,
    cursor_shown: bool = true,
};

const max_screens = 8;
var screens: [max_screens]Screen = @splat(.{});
var active: u8 = 0;
var lock: kern.Lock = .{};

// The screen's size now: a buffer of another size made anew (lock held)
fn fit(sc: *Screen) void {
    const size = C().screen_size();
    const cols: u16 = @intCast(@min(@max(size.col, 1), 1000));
    const rows: u16 = @intCast(@min(@max(size.row, 1), 1000));
    if (sc.cols == cols and sc.rows == rows and sc.cells.len > 0) return;
    if (sc.cells.len > 0) kern.a.free(sc.cells);
    sc.cells = kern.a.alloc(Cell, @as(usize, cols) * rows) catch &.{};
    @memset(sc.cells, .{ .attr = sc.attr });
    sc.cols = if (sc.cells.len > 0) cols else 0;
    sc.rows = if (sc.cells.len > 0) rows else 0;
    sc.x = @min(sc.x, cols -| 1);
    sc.y = @min(sc.y, rows -| 1);
}

fn screenOf(f: *const files.File) *Screen {
    const sc = &screens[@min(f.screen, max_screens - 1)];
    sc.used = true;
    fit(sc);
    return sc;
}

fn cellAt(sc: *Screen, x: usize, y: usize) ?*Cell {
    if (x >= sc.cols or y >= sc.rows) return null;
    return &sc.cells[y * sc.cols + x];
}

fn scrollUp(sc: *Screen) void {
    if (sc.rows == 0) return;
    const w: usize = sc.cols;
    std.mem.copyForwards(Cell, sc.cells[0 .. sc.cells.len - w], sc.cells[w..]);
    @memset(sc.cells[sc.cells.len - w ..], .{ .attr = sc.attr });
}

// Text written at the cursor, into the cells (lock held): ZDOS's
// console as it prints (wrapping, scrolling; escapes not kept)
fn trace(sc: *Screen, s: []const u8, shown: bool) void {
    if (sc.cols == 0) return;
    var x: usize = sc.x;
    var y: usize = sc.y;
    if (shown) {
        const at = C().get_cursor();
        x = @min(at.col, sc.cols - 1);
        y = @min(at.row, sc.rows - 1);
    }
    var it = std.unicode.Utf8View.initUnchecked(s).iterator();
    var esc = false;
    while (it.nextCodepoint()) |cp| {
        if (esc) {
            if ((cp >= 'A' and cp <= 'Z') or (cp >= 'a' and cp <= 'z')) esc = false;
            continue;
        }
        switch (cp) {
            0x1B => esc = true,
            '\n' => {
                x = 0;
                y += 1;
            },
            '\r' => x = 0,
            8 => x -|= 1,
            '\t' => x = @min((x / 8 + 1) * 8, sc.cols - 1),
            7 => {},
            else => {
                if (x >= sc.cols) {
                    x = 0;
                    y += 1;
                }
                if (y >= sc.rows) {
                    scrollUp(sc);
                    y = sc.rows - 1;
                }
                cellAt(sc, x, y).?.* = .{ .ch = if (cp > 0xFFFF) '?' else @intCast(cp), .attr = sc.attr };
                x += 1;
            },
        }
        if (y >= sc.rows) {
            scrollUp(sc);
            y = sc.rows - 1;
        }
    }
    sc.x = @intCast(@min(x, sc.cols - 1));
    sc.y = @intCast(y);
}

// Cells of row y from x on the screen (the shown buffer's; lock held),
// a run per attribute; the cursor and colour back after
fn draw(sc: *Screen, x0: usize, y: usize, n: usize) void {
    if (y >= sc.rows or x0 >= sc.cols) return;
    const end = @min(x0 + n, if (y + 1 == sc.rows) sc.cols - 1 else sc.cols);
    if (end <= x0) return;
    const was = C().get_cursor();
    var x = x0;
    while (x < end) {
        const attr = cellAt(sc, x, y).?.attr;
        var buf: [1024]u8 = undefined;
        var len: usize = 0;
        const start = x;
        while (x < end and cellAt(sc, x, y).?.attr == attr and len + 4 < buf.len) : (x += 1) {
            const c = cellAt(sc, x, y).?.ch;
            const cp: u21 = if (c < 0x20 or (c >= 0xD800 and c < 0xE000)) ' ' else c;
            len += std.unicode.utf8Encode(cp, buf[len..]) catch 0;
        }
        C().set_cursor(@intCast(start), @intCast(y));
        color(attr);
        C().print(&buf, len);
    }
    color(sc.attr);
    C().set_cursor(was.col, was.row);
}

fn drawAll(sc: *Screen) void {
    for (0..sc.rows) |y| draw(sc, 0, y, sc.cols);
}

// A COORD by value (4 bytes: X, then Y)
fn coord(v: u32) struct { x: i32, y: i32 } {
    return .{ .x = @as(i16, @bitCast(@as(u16, @truncate(v)))), .y = @as(i16, @bitCast(@as(u16, @truncate(v >> 16)))) };
}

fn packed2(x: usize, y: usize) u32 {
    return @as(u32, @as(u16, @intCast(x))) | @as(u32, @as(u16, @intCast(y))) << 16;
}

const SmallRect = k.SMALL_RECT;
const CharInfo = k.CHAR_INFO;

// THE CURSOR

pub fn SetConsoleCursorPosition(h: HANDLE, at: u32) callconv(cc) BOOL {
    const f = consoleFile(h) orelse return 0;
    const p = coord(at);
    lock.take();
    defer lock.give();
    const sc = screenOf(f);
    if (p.x < 0 or p.y < 0 or p.x >= sc.cols or p.y >= sc.rows) return kern.failWith(E.INVALID_PARAMETER);
    sc.x = @intCast(p.x);
    sc.y = @intCast(p.y);
    if (f.screen == active) C().set_cursor(@intCast(p.x), @intCast(p.y));
    return 1;
}

const CursorInfo = k.CONSOLE_CURSOR_INFO;

pub fn GetConsoleCursorInfo(h: HANDLE, o: ?*CursorInfo) callconv(cc) BOOL {
    const f = consoleFile(h) orelse return 0;
    const p = o orelse return kern.failWith(E.INVALID_PARAMETER);
    lock.take();
    defer lock.give();
    const sc = screenOf(f);
    p.* = .{ .size = sc.cursor_size, .visible = @intFromBool(sc.cursor_shown) };
    return 1;
}

pub fn SetConsoleCursorInfo(h: HANDLE, in: ?*const CursorInfo) callconv(cc) BOOL {
    const f = consoleFile(h) orelse return 0;
    const p = in orelse return kern.failWith(E.INVALID_PARAMETER);
    if (p.size < 1 or p.size > 100) return kern.failWith(E.INVALID_PARAMETER);
    lock.take();
    defer lock.give();
    const sc = screenOf(f);
    sc.cursor_size = p.size;
    sc.cursor_shown = p.visible != 0;
    if (f.screen == active) C().show_cursor(sc.cursor_shown);
    return 1;
}

// THE SIZES: a buffer is the screen, its window all of it

pub fn GetLargestConsoleWindowSize(h: HANDLE) callconv(cc) u32 {
    _ = consoleFile(h) orelse return 0;
    const size = C().screen_size();
    return packed2(@min(size.col, 0x7FFF), @min(size.row, 0x7FFF));
}

// A buffer at least the window's size is as good as asked
pub fn SetConsoleScreenBufferSize(h: HANDLE, size: u32) callconv(cc) BOOL {
    _ = consoleFile(h) orelse return 0;
    const s = coord(size);
    const now = C().screen_size();
    if (s.x < now.col or s.y < now.row) return kern.failWith(E.INVALID_PARAMETER);
    return 1;
}

// A window inside the buffer: the whole screen stays the window
pub fn SetConsoleWindowInfo(h: HANDLE, absolute: BOOL, r: ?*const SmallRect) callconv(cc) BOOL {
    _ = consoleFile(h) orelse return 0;
    const w = r orelse return kern.failWith(E.INVALID_PARAMETER);
    const now = C().screen_size();
    const l: i32 = w.Left;
    const t: i32 = w.Top;
    var rt: i32 = w.Right;
    var b: i32 = w.Bottom;
    if (absolute == 0) {
        rt += @as(i32, @intCast(now.col)) - 1;
        b += @as(i32, @intCast(now.row)) - 1;
    }
    if (l < 0 or t < 0 or rt < l or b < t or rt >= now.col or b >= now.row) return kern.failWith(E.INVALID_PARAMETER);
    return 1;
}

// CONSOLE_WINDOWED_MODE: 0
pub fn GetConsoleDisplayMode(o: ?*DWORD) callconv(cc) BOOL {
    (o orelse return kern.failWith(E.INVALID_PARAMETER)).* = 0;
    return 1;
}

pub fn GetConsoleProcessList(list: ?[*]DWORD, n: DWORD) callconv(cc) DWORD {
    const l = list orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
    if (n >= 1) l[0] = @import("threads.zig").GetCurrentProcessId();
    return 1;
}

// CELLS: a run of n from a place, row after row

fn runOf(sc: *Screen, at: u32, n: DWORD) ?struct { start: usize, len: usize } {
    const p = coord(at);
    if (p.x < 0 or p.y < 0 or p.x >= sc.cols or p.y >= sc.rows) return null;
    const start = @as(usize, @intCast(p.y)) * sc.cols + @as(usize, @intCast(p.x));
    return .{ .start = start, .len = @min(n, sc.cells.len - start) };
}

// The rows a run touches drawn (lock held)
fn drawRun(f: *const files.File, sc: *Screen, start: usize, len: usize) void {
    if (f.screen != active or len == 0) return;
    var i = start;
    while (i < start + len) {
        const y = i / sc.cols;
        const x = i % sc.cols;
        const m = @min(sc.cols - x, start + len - i);
        draw(sc, x, y, m);
        i += m;
    }
}

fn fill(h: HANDLE, ch: ?u16, attr: ?u16, n: DWORD, at: u32, put: ?*DWORD) BOOL {
    const f = consoleFile(h) orelse return 0;
    lock.take();
    defer lock.give();
    const sc = screenOf(f);
    const r = runOf(sc, at, n) orelse return kern.failWith(E.INVALID_PARAMETER);
    for (sc.cells[r.start .. r.start + r.len]) |*c| {
        if (ch) |x| c.ch = x;
        if (attr) |x| c.attr = x;
    }
    if (put) |p| p.* = @intCast(r.len);
    drawRun(f, sc, r.start, r.len);
    return 1;
}

pub fn FillConsoleOutputCharacterW(h: HANDLE, ch: u16, n: DWORD, at: u32, put: ?*DWORD) callconv(cc) BOOL {
    return fill(h, ch, null, n, at, put);
}

pub fn FillConsoleOutputCharacterA(h: HANDLE, ch: u8, n: DWORD, at: u32, put: ?*DWORD) callconv(cc) BOOL {
    return fill(h, fromByte(ch), null, n, at, put);
}

pub fn FillConsoleOutputAttribute(h: HANDLE, attr: u16, n: DWORD, at: u32, put: ?*DWORD) callconv(cc) BOOL {
    return fill(h, null, attr, n, at, put);
}

// A byte of the output code page as UTF-16
fn fromByte(b: u8) u16 {
    if (b < 0x80) return b;
    var w: [2]u16 = undefined;
    const n = text.MultiByteToWideChar(output_cp, 0, @ptrCast(&b), 1, &w, 2);
    return if (n == 1) w[0] else '?';
}

fn toByte(c: u16) u8 {
    if (c < 0x80) return @intCast(c);
    var b: [4]u8 = undefined;
    const n = text.WideCharToMultiByte(output_cp, 0, @ptrCast(&c), 1, &b, 4, null, null);
    return if (n == 1) b[0] else '?';
}

pub fn WriteConsoleOutputCharacterW(h: HANDLE, src: ?[*]const u16, n: DWORD, at: u32, put: ?*DWORD) callconv(cc) BOOL {
    const s = src orelse return kern.failWith(E.INVALID_PARAMETER);
    const f = consoleFile(h) orelse return 0;
    lock.take();
    defer lock.give();
    const sc = screenOf(f);
    const r = runOf(sc, at, n) orelse return kern.failWith(E.INVALID_PARAMETER);
    for (sc.cells[r.start .. r.start + r.len], 0..) |*c, i| c.ch = s[i];
    if (put) |p| p.* = @intCast(r.len);
    drawRun(f, sc, r.start, r.len);
    return 1;
}

pub fn WriteConsoleOutputCharacterA(h: HANDLE, src: ?[*]const u8, n: DWORD, at: u32, put: ?*DWORD) callconv(cc) BOOL {
    const s = src orelse return kern.failWith(E.INVALID_PARAMETER);
    var w: [4096]u16 = undefined;
    const m = @min(n, w.len);
    for (0..m) |i| w[i] = fromByte(s[i]);
    return WriteConsoleOutputCharacterW(h, &w, m, at, put);
}

pub fn WriteConsoleOutputAttribute(h: HANDLE, src: ?[*]const u16, n: DWORD, at: u32, put: ?*DWORD) callconv(cc) BOOL {
    const s = src orelse return kern.failWith(E.INVALID_PARAMETER);
    const f = consoleFile(h) orelse return 0;
    lock.take();
    defer lock.give();
    const sc = screenOf(f);
    const r = runOf(sc, at, n) orelse return kern.failWith(E.INVALID_PARAMETER);
    for (sc.cells[r.start .. r.start + r.len], 0..) |*c, i| c.attr = s[i];
    if (put) |p| p.* = @intCast(r.len);
    drawRun(f, sc, r.start, r.len);
    return 1;
}

fn readRun(h: HANDLE, chars: ?[*]u16, bytes: ?[*]u8, attrs: ?[*]u16, n: DWORD, at: u32, got: ?*DWORD) BOOL {
    const f = consoleFile(h) orelse return 0;
    lock.take();
    defer lock.give();
    const sc = screenOf(f);
    const r = runOf(sc, at, n) orelse return kern.failWith(E.INVALID_PARAMETER);
    for (sc.cells[r.start .. r.start + r.len], 0..) |c, i| {
        if (chars) |p| p[i] = c.ch;
        if (bytes) |p| p[i] = toByte(c.ch);
        if (attrs) |p| p[i] = c.attr;
    }
    if (got) |p| p.* = @intCast(r.len);
    return 1;
}

pub fn ReadConsoleOutputCharacterW(h: HANDLE, o: ?[*]u16, n: DWORD, at: u32, got: ?*DWORD) callconv(cc) BOOL {
    return readRun(h, o orelse return kern.failWith(E.INVALID_PARAMETER), null, null, n, at, got);
}

pub fn ReadConsoleOutputCharacterA(h: HANDLE, o: ?[*]u8, n: DWORD, at: u32, got: ?*DWORD) callconv(cc) BOOL {
    return readRun(h, null, o orelse return kern.failWith(E.INVALID_PARAMETER), null, n, at, got);
}

pub fn ReadConsoleOutputAttribute(h: HANDLE, o: ?[*]u16, n: DWORD, at: u32, got: ?*DWORD) callconv(cc) BOOL {
    return readRun(h, null, null, o orelse return kern.failWith(E.INVALID_PARAMETER), n, at, got);
}

// RECTANGLES: a CHAR_INFO grid (size, the corner coord in it) to or
// from the region, the region cut to the buffer (and told back)

fn rect(sc: *const Screen, r: *SmallRect) bool {
    r.Left = @max(r.Left, 0);
    r.Top = @max(r.Top, 0);
    r.Right = @min(r.Right, @as(i16, @intCast(sc.cols)) - 1);
    r.Bottom = @min(r.Bottom, @as(i16, @intCast(sc.rows)) - 1);
    return r.Right >= r.Left and r.Bottom >= r.Top;
}

fn grid(h: HANDLE, buf: ?[*]CharInfo, size: u32, corner: u32, region: ?*SmallRect, write: bool, wide: bool) BOOL {
    const f = consoleFile(h) orelse return 0;
    const b = buf orelse return kern.failWith(E.INVALID_PARAMETER);
    const r = region orelse return kern.failWith(E.INVALID_PARAMETER);
    const s = coord(size);
    const c = coord(corner);
    if (s.x <= 0 or s.y <= 0 or c.x < 0 or c.y < 0 or c.x >= s.x or c.y >= s.y) return kern.failWith(E.INVALID_PARAMETER);
    lock.take();
    defer lock.give();
    const sc = screenOf(f);
    const want = r.*;
    if (!rect(sc, r)) return 1;
    // the grid's part from the corner bounds it too:
    r.Right = @min(r.Right, want.Left + @as(i16, @intCast(s.x - c.x)) - 1);
    r.Bottom = @min(r.Bottom, want.Top + @as(i16, @intCast(s.y - c.y)) - 1);
    if (r.Right < r.Left or r.Bottom < r.Top) return 1;
    var y: i32 = r.Top;
    while (y <= r.Bottom) : (y += 1) {
        var x: i32 = r.Left;
        while (x <= r.Right) : (x += 1) {
            const gi: usize = @intCast((c.y + y - want.Top) * s.x + c.x + x - want.Left);
            const cell = cellAt(sc, @intCast(x), @intCast(y)).?;
            if (write) {
                cell.* = .{ .ch = if (wide) b[gi].ch else fromByte(@truncate(b[gi].ch)), .attr = b[gi].attr };
            } else {
                b[gi] = .{ .ch = if (wide) cell.ch else toByte(cell.ch), .attr = cell.attr };
            }
        }
        if (write and f.screen == active) draw(sc, @intCast(r.Left), @intCast(y), @intCast(r.Right - r.Left + 1));
    }
    return 1;
}

pub fn WriteConsoleOutputW(h: HANDLE, buf: ?[*]CharInfo, size: u32, corner: u32, region: ?*SmallRect) callconv(cc) BOOL {
    return grid(h, buf, size, corner, region, true, true);
}

pub fn WriteConsoleOutputA(h: HANDLE, buf: ?[*]CharInfo, size: u32, corner: u32, region: ?*SmallRect) callconv(cc) BOOL {
    return grid(h, buf, size, corner, region, true, false);
}

pub fn ReadConsoleOutputW(h: HANDLE, buf: ?[*]CharInfo, size: u32, corner: u32, region: ?*SmallRect) callconv(cc) BOOL {
    return grid(h, buf, size, corner, region, false, true);
}

pub fn ReadConsoleOutputA(h: HANDLE, buf: ?[*]CharInfo, size: u32, corner: u32, region: ?*SmallRect) callconv(cc) BOOL {
    return grid(h, buf, size, corner, region, false, false);
}

// A rectangle moved to dest inside the clip (the buffer without a
// clip), what it left filled with fill
fn scroll(h: HANDLE, src: ?*const SmallRect, clip_in: ?*const SmallRect, dest: u32, fill_in: ?*const CharInfo, wide: bool) BOOL {
    const f = consoleFile(h) orelse return 0;
    const from = (src orelse return kern.failWith(E.INVALID_PARAMETER)).*;
    const fc = (fill_in orelse return kern.failWith(E.INVALID_PARAMETER)).*;
    const with: Cell = .{ .ch = if (wide) fc.ch else fromByte(@truncate(fc.ch)), .attr = fc.attr };
    const d = coord(dest);
    lock.take();
    defer lock.give();
    const sc = screenOf(f);
    var s = from;
    if (!rect(sc, &s)) return 1;
    var clip: SmallRect = if (clip_in) |c| c.* else .{ .Left = 0, .Top = 0, .Right = @intCast(sc.cols - 1), .Bottom = @intCast(sc.rows - 1) };
    if (!rect(sc, &clip)) return 1;
    const w: usize = @intCast(s.Right - s.Left + 1);
    const hgt: usize = @intCast(s.Bottom - s.Top + 1);
    const copy = kern.a.alloc(Cell, w * hgt) catch return kern.failWith(E.NOT_ENOUGH_MEMORY);
    defer kern.a.free(copy);
    for (0..hgt) |j| for (0..w) |i| {
        copy[j * w + i] = cellAt(sc, @as(usize, @intCast(s.Left)) + i, @as(usize, @intCast(s.Top)) + j).?.*;
    };
    const inClip = struct {
        fn in(c: SmallRect, x: i32, y: i32) bool {
            return x >= c.Left and x <= c.Right and y >= c.Top and y <= c.Bottom;
        }
    }.in;
    // the source emptied, then the copy put down:
    for (0..hgt) |j| for (0..w) |i| {
        const x = @as(i32, s.Left) + @as(i32, @intCast(i));
        const y = @as(i32, s.Top) + @as(i32, @intCast(j));
        if (inClip(clip, x, y)) cellAt(sc, @intCast(x), @intCast(y)).?.* = with;
    };
    for (0..hgt) |j| for (0..w) |i| {
        const x = d.x + @as(i32, @intCast(i));
        const y = d.y + @as(i32, @intCast(j));
        if (x < 0 or y < 0 or !inClip(clip, x, y)) continue;
        if (cellAt(sc, @intCast(x), @intCast(y))) |c| c.* = copy[j * w + i];
    };
    if (f.screen == active) {
        var y: usize = @intCast(clip.Top);
        while (y <= clip.Bottom) : (y += 1) draw(sc, @intCast(clip.Left), y, @intCast(clip.Right - clip.Left + 1));
    }
    return 1;
}

pub fn ScrollConsoleScreenBufferW(h: HANDLE, src: ?*const SmallRect, clip: ?*const SmallRect, dest: u32, with: ?*const CharInfo) callconv(cc) BOOL {
    return scroll(h, src, clip, dest, with, true);
}

pub fn ScrollConsoleScreenBufferA(h: HANDLE, src: ?*const SmallRect, clip: ?*const SmallRect, dest: u32, with: ?*const CharInfo) callconv(cc) BOOL {
    return scroll(h, src, clip, dest, with, false);
}

// BUFFERS MADE AND SHOWN

pub fn CreateConsoleScreenBuffer(_: DWORD, _: DWORD, _: ?*const anyopaque, kind: DWORD, _: ?*anyopaque) callconv(cc) HANDLE {
    if (kind != 1) { // CONSOLE_TEXTMODE_BUFFER
        kern.setError(E.INVALID_PARAMETER);
        return kern.invalid;
    }
    lock.take();
    const n: u8 = for (screens[1..], 1..) |sc, i| {
        if (!sc.used) break @intCast(i);
    } else {
        lock.give();
        kern.setError(E.NOT_ENOUGH_MEMORY);
        return kern.invalid;
    };
    screens[n] = .{ .used = true, .attr = screens[active].attr };
    fit(&screens[n]);
    lock.give();
    return files.consoleHandle(n);
}

pub fn SetConsoleActiveScreenBuffer(h: HANDLE) callconv(cc) BOOL {
    const f = consoleFile(h) orelse return 0;
    lock.take();
    defer lock.give();
    if (f.screen == active) return 1;
    // the shown one's cursor kept, the new one's drawn:
    var shown: files.File = .{ .fd = files.std_out, .screen = active };
    const old = screenOf(&shown);
    const at = C().get_cursor();
    old.x = @intCast(@min(at.col, old.cols -| 1));
    old.y = @intCast(@min(at.row, old.rows -| 1));
    active = f.screen;
    const sc = screenOf(f);
    drawAll(sc);
    C().set_cursor(sc.x, sc.y);
    C().show_cursor(sc.cursor_shown);
    color(sc.attr);
    return 1;
}

// INPUT WRITTEN: records read before the keyboard's

const max_written = 128;
var written: [max_written]k.INPUT_RECORD = undefined;
var written_n: usize = 0;

fn writtenCount() DWORD {
    lock.take();
    defer lock.give();
    return @intCast(written_n);
}

fn takeWritten(o: *k.INPUT_RECORD, remove: bool) bool {
    lock.take();
    defer lock.give();
    if (written_n == 0) return false;
    o.* = written[0];
    if (remove) {
        std.mem.copyForwards(k.INPUT_RECORD, written[0 .. written_n - 1], written[1..written_n]);
        written_n -= 1;
    }
    return true;
}

pub fn WriteConsoleInputW(h: HANDLE, recs: ?[*]const k.INPUT_RECORD, n: DWORD, put: ?*DWORD) callconv(cc) BOOL {
    _ = consoleFile(h) orelse return 0;
    const r = recs orelse return kern.failWith(E.INVALID_PARAMETER);
    lock.take();
    defer lock.give();
    const m = @min(n, max_written - written_n);
    @memcpy(written[written_n .. written_n + m], r[0..m]);
    written_n += m;
    if (put) |p| p.* = @intCast(m);
    return 1;
}

pub fn WriteConsoleInputA(h: HANDLE, recs: ?[*]const k.INPUT_RECORD, n: DWORD, put: ?*DWORD) callconv(cc) BOOL {
    const r = recs orelse return kern.failWith(E.INVALID_PARAMETER);
    var w: [max_written]k.INPUT_RECORD = undefined;
    const m = @min(n, max_written);
    for (0..m) |i| {
        w[i] = r[i];
        if (w[i].EventType == 1) w[i].Event.UnicodeChar = fromByte(@truncate(w[i].Event.UnicodeChar));
    }
    return WriteConsoleInputW(h, &w, m, put);
}

// CTRL EVENTS: the handlers, the latest first; none taking it, the
// program ends (Windows' default handler)
pub fn GenerateConsoleCtrlEvent(event: DWORD, _: DWORD) callconv(cc) BOOL {
    if (event > 1) return kern.failWith(E.INVALID_PARAMETER);
    var i: usize = handlers.len;
    while (i > 0) {
        i -= 1;
        const f = handlers[i] orelse continue;
        if (f(event) != 0) return 1;
    }
    kern.api().programs.exit(@truncate(0xC000013A));
}
