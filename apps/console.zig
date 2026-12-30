// CONSOLE [-k] [PROGRAM [ARGS]]: a text program in a window
// (docs/GUI.md)
const std = @import("std");
const zdos = @import("zdos/zdos.zig");
const sys = @import("zdos/system.zig");
const gdi = @import("zdos/gdi/gdi.zig");
const zwin = @import("zdos/zwin.zig");
const vt_mod = @import("ssh/vt.zig");

comptime {
    _ = zdos;
}

pub const zdos_file_version = [4]u8{ 0, 3, 1, 0 };
pub const zdos_optimize = .fast;

pub const zdos_program_flags = zdos.ProgramFlags{ .kind = .gui, .dpi = .aware };
// ZDOS 0.3's: ZWIN and what came with it
pub const zdos_api_version: u32 = 2;

const a = zdos.allocator;
const Rect = gdi.Rect;

// The text console's 16 VGA colors
const vga = [16]u32{
    0x000000, 0x0000AA, 0x00AA00, 0x00AAAA, 0xAA0000, 0xAA00AA, 0xAA5500, 0xAAAAAA,
    0x555555, 0x5555FF, 0x55FF55, 0x55FFFF, 0xFF5555, 0xFF55FF, 0xFFFF55, 0xFFFFFF,
};

// Light theme, text on the black background (the page): a light
// page, the colors darker to read on it (white: the strongest);
// other backgrounds keep VGA's (a blue panel, a gray bar)
const on_page = [16]u32{
    0xFFFFFF, 0x0000AA, 0x006E00, 0x006E78, 0xAA0000, 0x8B008B, 0x8A4B00, 0x1A1A1A,
    0x707070, 0x3030E0, 0x007E00, 0x00747E, 0xD00000, 0xB000B0, 0x946400, 0x000000,
};

fn palette(light: bool) [16]u32 {
    return if (light) on_page else vga;
}

// A cell's colors: VGA's but on the light page
fn cellColors(fg: u4, bg: u4) [2]u32 {
    if (bg == 0) return .{ colors[fg], colors[0] };
    return .{ vga[fg], vga[bg] };
}

// The text: the monospace family (Cousine, gdi's fonts) through
// FreeType, its cell an M wide and a line high; without it
// Terminus by DPI: its cell, and a factor for 3.0x
fn fontFor(dpi: u32) struct { name: []const u8, k: i32 } {
    return switch (dpi) {
        0...80 => .{ .name = "terminus-8x14", .k = 1 },
        81...108 => .{ .name = "terminus-8x16", .k = 1 },
        109...132 => .{ .name = "terminus-10x20", .k = 1 },
        133...168 => .{ .name = "terminus-12x24", .k = 1 },
        169...240 => .{ .name = "terminus-16x32", .k = 1 },
        else => .{ .name = "terminus-12x24", .k = 2 },
    };
}

var client: zwin.Client = undefined;
var win: zwin.Window = undefined;
var font: gdi.Zfn = undefined;
var fonts: ?gdi.Fonts = null;
var tt: ?*gdi.Font = null; // the TrueType one, else Terminus (font)
var tt_w: i32 = 0;
const tt_size = 14; // logical pixels: Terminus 8x16's line at 96 DPI
var k: i32 = 1;
var pad: i32 = 4;
var colors: [16]u32 = undefined;
var vt: vt_mod.Vt = undefined;
var pty: zdos.File = undefined;
var cols: u32 = 80;
var rows: u32 = 25;
var ctrl = false;
var full = false; // F11's full screen
var shift = false;
var alt = false;
var bar_w: i32 = 14;
var theme: *const gdi.Theme = &gdi.dark;

// THE SCROLLBACK: lines scrolled off the top, oldest first; a line's
// number counts from the first ever kept (dropped: gone from the front)
const history_max = 2000;
// wrapped: the text ran on into the next line
const Line = struct { cells: []vt_mod.Cell, wrapped: bool };
var history: std.ArrayListUnmanaged(Line) = .empty;
var dropped: u64 = 0;
var back: usize = 0; // lines scrolled back from the live screen

fn scrolledOff(line: []const vt_mod.Cell, wrapped: bool) void {
    const copy = a.dupe(vt_mod.Cell, line) catch return;
    if (history.items.len == history_max) {
        a.free(history.orderedRemove(0).cells);
        dropped += 1;
    } else if (back > 0) back += 1; // the view stays on its lines
    history.append(a, .{ .cells = copy, .wrapped = wrapped }) catch a.free(copy);
}

// The line numbered n: in the scrollback or on the screen
fn lineAt(n: u64) ?[]const vt_mod.Cell {
    if (n < dropped) return null;
    const i: usize = @intCast(n - dropped);
    if (i < history.items.len) return history.items[i].cells;
    const y = i - history.items.len;
    if (y < rows) return vt.cells[y * cols ..][0..cols];
    return null;
}

fn wrappedAt(n: u64) bool {
    if (n < dropped) return false;
    const i: usize = @intCast(n - dropped);
    if (i < history.items.len) return history.items[i].wrapped;
    const y = i - history.items.len;
    return y < rows and vt.wrapped[y];
}

// The number of the line at the view's top
fn viewTop() u64 {
    return dropped + history.items.len - back;
}

fn scrollTo(b: usize) void {
    const nb = @min(b, history.items.len);
    if (nb == back) return;
    back = nb;
    paintAll();
}

// THE SELECTION: from where the button went down (anchor) to the
// pointer, in reading order
const Spot = struct { line: u64, col: u32 };
var anchor: Spot = .{ .line = 0, .col = 0 };
var reach: Spot = .{ .line = 0, .col = 0 };
var has_sel = false;
var selecting = false;
var thumb_drag: ?i32 = null; // the pointer's offset into the thumb

fn before(p: Spot, q: Spot) bool {
    return p.line < q.line or (p.line == q.line and p.col < q.col);
}

fn selected(line: u64, col: u32) bool {
    if (!has_sel) return false;
    const s = if (before(reach, anchor)) reach else anchor;
    const e = if (before(reach, anchor)) anchor else reach;
    const p: Spot = .{ .line = line, .col = col };
    return !before(p, s) and before(p, Spot{ .line = e.line, .col = e.col + 1 });
}

// The cell under a point of the client area
fn spotAt(x: i32, y: i32) Spot {
    const cx = std.math.clamp(@divFloor(x - pad, cellW()), 0, @as(i32, @intCast(cols)) - 1);
    const cy = std.math.clamp(@divFloor(y - pad, cellH()), 0, @as(i32, @intCast(rows)) - 1);
    return .{ .line = viewTop() + @as(u64, @intCast(cy)), .col = @intCast(cx) };
}

fn selectionText(out: *std.ArrayListUnmanaged(u8)) void {
    const s = if (before(reach, anchor)) reach else anchor;
    const e = if (before(reach, anchor)) anchor else reach;
    var n = s.line;
    while (n <= e.line) : (n += 1) {
        const line = lineAt(n) orelse continue;
        const from: usize = if (n == s.line) @min(s.col, line.len) else 0;
        const to: usize = if (n == e.line) @min(e.col + 1, line.len) else line.len;
        var text: std.ArrayListUnmanaged(u8) = .empty;
        defer text.deinit(a);
        for (line[from..@max(from, to)]) |c| {
            var b: [4]u8 = undefined;
            const k2 = std.unicode.utf8Encode(c.ch, &b) catch 1;
            text.appendSlice(a, b[0..k2]) catch return;
        }
        // a wrapped line's text runs on, its spaces too:
        const run_on = wrappedAt(n) and to == line.len;
        out.appendSlice(a, if (run_on) text.items else std.mem.trimRight(u8, text.items, " ")) catch return;
        if (n != e.line and !run_on) out.append(a, '\n') catch return;
    }
}

fn copySelection() void {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(a);
    selectionText(&out);
    client.setClipboard(out.items) catch {};
}

fn clearSelection() void {
    if (!has_sel) return;
    has_sel = false;
    paintAll();
}
fn cellW() i32 {
    if (tt != null) return tt_w;
    return @as(i32, font.width) * k;
}

fn cellH() i32 {
    if (tt) |t| return t.line;
    return @as(i32, font.height) * k;
}

fn loadFont(dpi: u32) !void {
    const f = fontFor(dpi);
    var vb: [300]u8 = undefined;
    const drive: u8 = if (zdos.getVar("COMSPEC", &vb)) |c| c[0] else 'C';
    var pb: [80]u8 = undefined;
    const path = try std.fmt.bufPrint(&pb, "{c}:\\SYSTEM\\FONTS\\{s}.zfn", .{ drive, f.name });
    font = try gdi.Zfn.load(a, path);
    k = f.k;
    pad = (gdi.Scale{ .dpi = dpi }).px(4);
    bar_w = gdi.scrollbar.thickness(.{ .dpi = dpi });
    if (fonts == null) fonts = gdi.Fonts.init(a);
    tt = null;
    const fs = &fonts.?;
    if (fs.trueType() and fs.monoFile(400, false) != null) {
        const t = fs.get(.{ .size = tt_size, .mono = true }, dpi) catch return;
        if (!t.isTrueType()) return;
        tt = t;
        // the cell the advance rounded down, 95% of it at every scale
        // (8.4 to 8 at 100%, 12.6 to 12 at 150%), not rounded (13 at
        // 150%: wider than at 100%):
        const big = fs.get(.{ .size = 100, .mono = true }, 96) catch null;
        const ratio: f32 = if (big) |b| @as(f32, @floatFromInt(b.measure("MMMMMMMMMM"))) / 1000 else 0;
        const exact = @as(f32, tt_size) * @as(f32, @floatFromInt(dpi)) / 96 * ratio;
        tt_w = if (ratio > 0) @max(1, @as(i32, @intFromFloat(@floor(exact + 0.01)))) else @max(1, t.measure("M"));
    }
}

// The program's exit code as the console's own (ShellExecuteEx's
// starters read it); 1 for a window closed before the program ended
pub fn main(args: []const u8) u8 {
    return run(args) catch |err| {
        zdos.printf("CONSOLE: {s}\n", .{@errorName(err)});
        return 1;
    };
}

fn run(args_in: []const u8) !u8 {
    client = try zwin.Client.connect();
    defer client.disconnect();
    const info = try client.info();
    const lk = try client.look();
    colors = palette(lk.light);
    theme = if (lk.light) &gdi.light else &gdi.dark;
    screen_w = info.width;
    screen_h = info.height;
    try loadFont(info.dpi);
    // -k (cmd's /k): the window kept after the program's end
    // until a key; the program: the arguments' first word, else COMSPEC:
    var cb: [300]u8 = undefined;
    var args = std.mem.trim(u8, args_in, " ");
    const keep = std.mem.eql(u8, args, "-k") or std.mem.startsWith(u8, args, "-k ");
    if (keep) args = std.mem.trim(u8, args[2..], " ");
    const sp = std.mem.indexOfScalar(u8, args, ' ') orelse args.len;
    const prog = if (args.len > 0) args[0..sp] else zdos.getVar("COMSPEC", &cb) orelse "C:\\APPS\\COMMAND.APP";
    const prog_args = if (args.len > 0) std.mem.trim(u8, args[sp..], " ") else "-d";
    pty = try sys.termCreate(cols, rows);
    defer pty.close();
    sys.termSetLocal(pty) catch {};
    vt = try vt_mod.Vt.init(cols, rows);
    vt.tell_console = false;
    vt.scrolled_off = &scrolledOff;
    var title_buf: [96]u8 = undefined;
    const title = std.fmt.bufPrint(&title_buf, "{s}", .{std.fs.path.basenameWindows(prog)}) catch "CONSOLE";
    // a cell's room more: 80 columns whatever the frame's rounding:
    const w = @as(i32, @intCast(cols + 1)) * cellW() + 2 * pad + bar_w;
    const h = @as(i32, @intCast(rows)) * cellH() + 2 * pad;
    win = try client.create(title, -1, -1, w, h, 0);
    const task = sys.taskSpawnWith(prog, prog_args, .{ .term = pty.handle }) catch |err| {
        client.destroy(&win);
        return err;
    };
    paintAll();
    var buf: [16 * 1024]u8 = undefined;
    var cursor: [2]u32 = .{ 0, 0 };
    var ended: ?u8 = null;
    // one sleep for the program's output, its end and ZWIN's events:
    const watch = [1]@import("abi").QueueChange{.{ .handle = pty.handle, .op = 0, .events = @import("abi").QueueBits.in, .data = 0 }};
    while (true) {
        ended = sys.taskEnded(task);
        if (ended != null) break;
        var changed = false;
        _ = client.waitWith(null, &watch, &.{task}) catch return 1;
        if (drain()) changed = true;
        while (client.nextEvent()) |e| {
            if (menu.owns(e.window)) {
                menu.event(e);
                continue;
            }
            if (!event(e, task)) return 1;
            changed = true;
        }
        if (vt.x != cursor[0] or vt.y != cursor[1]) {
            if (cursor[1] < rows) vt.dirty[cursor[1]] = true;
            if (vt.y < rows) vt.dirty[vt.y] = true;
            cursor = .{ vt.x, vt.y };
            changed = true;
        }
        if (changed) {
            if (back > 0) paintAll() else paintDirty();
        }
    }
    if (keep) waitKept(task, title, ended orelse 0, &buf);
    client.destroy(&win);
    return ended orelse 0;
}

// -k: the program's last output, a line saying it ended, then the
// window as it is (scrolled, sized, copied from) until a key or close
fn waitKept(task: u32, title: []const u8, code: u8, buf: []u8) void {
    while (true) {
        var fds = [1]zdos.PollFd{.{ .handle = pty.handle, .events = zdos.Poll.in }};
        if (zdos.table().files.poll(&fds, 1, 0) <= 0) break;
        const n = pty.read(buf) catch 0;
        if (n == 0) break;
        vt.feed(buf[0..n]);
    }
    var mb: [160]u8 = undefined;
    const note = if (code == 0)
        std.fmt.bufPrint(&mb, "\r\n\x1b[0;90m[{s} ended: a key closes the window]\x1b[0m", .{title}) catch ""
    else
        std.fmt.bufPrint(&mb, "\r\n\x1b[0;90m[{s} ended ({d}): a key closes the window]\x1b[0m", .{ title, code }) catch "";
    vt.feed(note);
    vt.cursor_visible = false;
    if (back > 0) paintAll() else paintDirty();
    const K = zwin.EventKind;
    while (true) {
        const e = (client.waitEvent(1000) catch return) orelse continue;
        if (e.kind == K.close or e.kind == K.key_down or e.kind == K.char) return;
        if (menu.owns(e.window)) {
            menu.event(e);
            continue;
        }
        if (!event(e, task)) return;
        if (back > 0) paintAll() else paintDirty();
    }
}

// Typing: back to the live screen
fn send(bytes: []const u8) void {
    if (back > 0) scrollTo(0);
    pty.writeAll(bytes) catch {};
}

// False: the window goes
fn event(e: zwin.Event, task: u32) bool {
    const K = zwin.EventKind;
    switch (e.kind) {
        K.close => {
            sys.signalSend(task, zdos.Signal.hup) catch {};
            client.destroy(&win);
            return false;
        },
        K.size => {
            client.refresh(&win) catch return true;
            resize();
        },
        K.settings => {
            colors = palette(e.a != 0);
            theme = if (e.a != 0) &gdi.light else &gdi.dark;
            if (e.b != win.dpi) {
                font.free(a);
                loadFont(e.b) catch {};
            }
            if (client.info()) |now| {
                screen_w = now.width;
                screen_h = now.height;
            } else |_| {}
            client.refresh(&win) catch {};
            resize();
        },
        K.key_down, K.key_up => key(e.a, e.b, e.kind == K.key_down),
        K.wheel => {
            const clicks: i32 = @bitCast(e.a);
            const lines = @as(isize, clicks) * 3;
            scrollTo(@intCast(@max(0, @as(isize, @intCast(back)) + lines)));
        },
        K.button_down => mouseDown(e.x, e.y, e.a),
        K.button_up => if (e.a == 1) {
            selecting = false;
            thumb_drag = null;
            if (bar_pressed != .none) {
                bar_pressed = .none;
                presentBar();
            }
        },
        K.mouse_leave => if (bar_over != .none) {
            bar_over = .none;
            presentBar();
        },
        K.moved => {
            win.x = e.x;
            win.y = e.y;
        },
        K.mouse_move => mouseMove(e.x, e.y),
        K.char => {
            if (ctrl or e.a < 0x20 or e.a == 0x7F) return true;
            var b: [4]u8 = undefined;
            var n = std.unicode.utf8Encode(@intCast(e.a), &b) catch return true;
            if (alt and e.a < 0x80) {
                send("\x1b");
                n = std.unicode.utf8Encode(@intCast(e.a), &b) catch return true;
            }
            send(b[0..n]);
        },
        else => {},
    }
    return true;
}

fn key(code: u32, mods: u32, down: bool) void {
    const M = zdos.Mod;
    ctrl = mods & (M.left_ctrl | M.right_ctrl) != 0;
    shift = mods & (M.left_shift | M.right_shift) != 0;
    alt = mods & (M.left_alt | M.right_alt) != 0;
    if (!down) return;
    const S = zdos.Scan;
    const scan: u16 = switch (code) {
        0xE048 => S.up,
        0xE050 => S.down,
        0xE04D => S.right,
        0xE04B => S.left,
        0xE047 => S.home,
        0xE04F => S.end,
        0xE052 => S.insert,
        0xE053 => S.delete,
        0xE049 => S.page_up,
        0xE051 => S.page_down,
        0x3B...0x44 => @intCast(S.f1 + code - 0x3B),
        0x57 => S.f11,
        0x58 => S.f12,
        else => 0,
    };
    // F11 alone: full screen or back, as Windows Terminal (not the
    // program's; ZWIN's size event follows):
    if (scan == S.f11 and !ctrl and !shift and !alt) {
        client.setFullscreen(&win, !full) catch return;
        full = !full;
        return;
    }
    // Shift+PgUp / PgDn: the scrollback:
    if (shift and (scan == S.page_up or scan == S.page_down)) {
        const page: isize = @intCast(@max(1, rows - 1));
        const nb = @as(isize, @intCast(back)) + if (scan == S.page_up) page else -page;
        return scrollTo(@intCast(@max(0, nb)));
    }
    if (scan != 0) {
        var kb: [16]u8 = undefined;
        send(vt_mod.keyBytes(.{ .scan = scan, .char = 0, .mods = @truncate(mods) }, vt.app_cursor, &kb));
        return;
    }
    switch (code) {
        0x01 => send("\x1b"),
        0x0E => send("\x7f"),
        0x0F => send("\t"),
        0x1C, 0xE01C => send("\r"),
        else => if (ctrl) {
            const vk = zdos.win32.virtualKey(@truncate(code));
            if (shift and vk == 'C') return if (has_sel) copySelection() else copyScreen();
            if (shift and vk == 'V') return paste();
            // Ctrl+H, I, J, M, for a program that asked (xterm's
            // modifyOtherKeys): their control codes are Backspace,
            // Tab and Enter's
            if (vt.modify_keys and (vk == 'H' or vk == 'I' or vk == 'J' or vk == 'M')) {
                var b: [24]u8 = undefined;
                const m: u32 = 1 + 4 + @as(u32, if (shift) 1 else 0) + @as(u32, if (alt) 2 else 0);
                return send(std.fmt.bufPrint(&b, "\x1b[27;{d};{d}~", .{ m, @as(u32, vk) + 32 }) catch return);
            }
            if (vk >= 'A' and vk <= 'Z') send(&.{vk - 'A' + 1});
        },
    }
}

fn copyScreen() void {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(a);
    for (0..rows) |y| {
        var line: std.ArrayListUnmanaged(u8) = .empty;
        defer line.deinit(a);
        for (vt.cells[y * cols ..][0..cols]) |c| {
            var b: [4]u8 = undefined;
            const n = std.unicode.utf8Encode(c.ch, &b) catch 1;
            line.appendSlice(a, b[0..n]) catch return;
        }
        out.appendSlice(a, std.mem.trimRight(u8, line.items, " ")) catch return;
        out.append(a, '\n') catch return;
    }
    client.setClipboard(std.mem.trimRight(u8, out.items, "\n")) catch {};
}

fn paste() void {
    var buf: [8192]u8 = undefined;
    const n = client.getClipboard(&buf) catch return;
    for (buf[0..@min(n, buf.len)]) |ch| send(&.{if (ch == '\n') '\r' else ch});
}

// THE MOUSE: the bar (its thumb dragged, else a page), else the text
fn mouseDown(x: i32, y: i32, button: u32) void {
    if (button == 2) return openMenu(x, y);
    if (button != 1) return;
    if (x >= win.surface.width - bar_w) return barDown(x, y);
    const was = has_sel;
    anchor = spotAt(x, y);
    reach = anchor;
    selecting = true;
    has_sel = false;
    if (was) paintAll();
}

fn mouseMove(x: i32, y: i32) void {
    if (thumb_drag != null) return barDrag(y);
    if (!selecting) {
        // the bar's part under the pointer lit:
        const over = sb.hit(barRect(), true, barNow(), scaleNow(), x, y);
        if (over != bar_over) {
            bar_over = over;
            presentBar();
        }
        return;
    }
    // past the top or bottom: the view follows:
    if (y < pad and back < history.items.len) {
        back += 1;
    } else if (y >= win.surface.height - pad and back > 0) back -= 1;
    const r = spotAt(x, y);
    if (has_sel and r.line == reach.line and r.col == reach.col) return;
    reach = r;
    has_sel = true;
    paintAll();
}

// THE BAR: gdi's
const sb = gdi.scrollbar;
var bar_over: sb.Part = .none;
var bar_pressed: sb.Part = .none;

fn scaleNow() gdi.Scale {
    return .{ .dpi = win.dpi };
}

fn barRect() Rect {
    return Rect.xywh(win.surface.width - bar_w, 0, bar_w, win.surface.height);
}

// The scrollback as the bar's range: the view's top line its pos
fn barNow() sb.Bar {
    return .{ .min = 0, .max = @intCast(history.items.len + rows - 1), .page = rows, .pos = @intCast(history.items.len - back) };
}

fn drawBar() Rect {
    const r = barRect();
    var c = gdi.Canvas.init(&win.surface, null);
    sb.draw(&c, r, true, barNow(), bar_over, bar_pressed, theme, scaleNow());
    return r;
}

fn presentBar() void {
    const r = drawBar();
    client.present(&win, r) catch {};
}

// The bar's part pressed: a line, a page, or the thumb taken
fn barDown(x: i32, y: i32) void {
    const r = barRect();
    const part = sb.hit(r, true, barNow(), scaleNow(), x, y);
    bar_pressed = part;
    const page: isize = @intCast(@max(1, rows - 1));
    const b: isize = @intCast(back);
    switch (part) {
        .up => scrollTo(@intCast(b + 1)),
        .down => scrollTo(@intCast(@max(0, b - 1))),
        .page_up => scrollTo(@intCast(b + page)),
        .page_down => scrollTo(@intCast(@max(0, b - page))),
        .thumb => thumb_drag = y - sb.geo(r, true, barNow(), scaleNow()).thumb.top,
        .none => {},
    }
    presentBar();
}

fn barDrag(y: i32) void {
    const off = thumb_drag orelse return;
    const r = barRect();
    const g = sb.geo(r, true, barNow(), scaleNow());
    const first: usize = @intCast(sb.posAt(r, true, barNow(), scaleNow(), y - off - g.track.top));
    scrollTo(history.items.len - @min(first, history.items.len));
}

// THE MENU: the right button's
const popup = @import("zdos/popup.zig");
var menu: popup.Menu = .{};
var screen_w: i32 = 0;
var screen_h: i32 = 0;
const menu_copy = 1;
const menu_paste = 2;
const menu_all = 3;

fn openMenu(x: i32, y: i32) void {
    const fs = &(fonts orelse return);
    const f = fs.get(.{ .size = gdi.Theme.text_size, .weight = theme.text_weight }, win.dpi) catch return;
    menu.open(.{
        .client = &client,
        .theme = theme,
        .scale = scaleNow(),
        .font = f,
        .screen_w = screen_w,
        .screen_h = screen_h,
    }, &.{
        .{ .label = "Copy\tCtrl+Shift+C", .id = menu_copy, .enabled = has_sel },
        .{ .label = "Paste\tCtrl+Shift+V", .id = menu_paste },
        .{ .separator = true },
        .{ .label = "Select All", .id = menu_all },
    }, win.x + x, win.y + y, &menuChosen);
}

fn menuChosen(id: u32) void {
    switch (id) {
        menu_copy => {
            copySelection();
            clearSelection();
        },
        menu_paste => paste(),
        menu_all => {
            anchor = .{ .line = dropped, .col = 0 };
            reach = .{ .line = dropped + history.items.len + rows - 1, .col = cols - 1 };
            has_sel = true;
            paintAll();
        },
        else => {},
    }
}

// The program's output waiting on the pty, into the grid
fn drain() bool {
    var buf: [16 * 1024]u8 = undefined;
    var any = false;
    var fds = [1]zdos.PollFd{.{ .handle = pty.handle, .events = zdos.Poll.in }};
    while (zdos.table().files.poll(&fds, 1, 0) > 0) {
        const n = pty.read(&buf) catch 0;
        if (n == 0) break;
        vt.feed(buf[0..n]);
        any = true;
        const reply = vt.takeReply();
        if (reply.len > 0) pty.writeAll(reply) catch {};
        fds[0].revents = 0;
    }
    return any;
}

// A new window size: the cells it holds; the main screen's lines
// wrapped anew (rewrap), the alternate one's kept top left
fn resize() void {
    const nc: u32 = @intCast(@max(20, @divFloor(win.surface.width - 2 * pad - bar_w, cellW())));
    const nr: u32 = @intCast(@max(5, @divFloor(win.surface.height - 2 * pad, cellH())));
    if (nc != cols or nr != rows) {
        // what the pty has seen, so its cursor and ours agree:
        _ = drain();
        var next = vt.sized(nc, nr) catch return;
        if (vt.alt) {
            // the bottom rows stay, as terminals keep the cursor's:
            const skip = if (vt.y + 1 > nr) vt.y + 1 - nr else 0;
            for (0..@min(rows - skip, nr)) |y| {
                for (0..@min(cols, nc)) |x| next.cells[y * nc + x] = vt.cells[(y + skip) * cols + x];
            }
            next.x = @min(vt.x, nc - 1);
            next.y = @min(vt.y - skip, nr - 1);
            const at = rewrap(next.other, next.other_wrapped, vt.other, vt.other_wrapped, .{ vt.saved.x, vt.saved.y }, false) catch .{ 0, 0 };
            next.saved.x = at[0];
            next.saved.y = at[1];
        } else {
            const at = rewrap(next.cells, next.wrapped, vt.cells, vt.wrapped, .{ vt.x, vt.y }, vt.wrap_pending) catch .{ 0, 0 };
            next.x = at[0];
            next.y = at[1];
        }
        vt.deinit();
        vt = next;
        cols = nc;
        rows = nr;
        back = 0;
        has_sel = false; // its lines renumbered
        sys.termResizeAt(pty, cols, rows, vt.x, vt.y) catch sys.termResize(pty, cols, rows) catch {};
    }
    paintAll();
}

fn blankCell(c: vt_mod.Cell) bool {
    return c.ch == ' ' and c.bg == 0;
}

// The scrollback and the main screen (old, its cols wide) as lines
// of to's width: rows that wrapped join the next, each line split
// anew; what the screen can't hold goes to the scrollback, and back
// from it when it can. Returns the cursor's new cell.
fn rewrap(to: []vt_mod.Cell, to_wrapped: []bool, old: []const vt_mod.Cell, old_wrapped: []const bool, cursor: [2]u32, pending: bool) ![2]u32 {
    const nc: usize = to.len / to_wrapped.len;
    const nr = to_wrapped.len;
    // the screen's rows up to the cursor's or the last written:
    var last: usize = cursor[1];
    for (cursor[1] + 1..rows) |y| {
        for (old[y * cols ..][0..cols]) |c| {
            if (!blankCell(c)) {
                last = y;
                break;
            }
        }
    }
    var out: std.ArrayListUnmanaged(Line) = .empty;
    defer out.deinit(a);
    errdefer for (out.items) |l| a.free(l.cells);
    var text: std.ArrayListUnmanaged(vt_mod.Cell) = .empty;
    defer text.deinit(a);
    var at: ?usize = null; // the cursor's offset in text
    var cursor_row: usize = 0;
    var cursor_col: usize = 0;
    const kept = history.items.len;
    for (0..kept + last + 1) |i| {
        const y = i -% kept;
        const row, const wrapped = if (i < kept)
            .{ history.items[i].cells, history.items[i].wrapped }
        else
            .{ old[y * cols ..][0..cols], old_wrapped[y] };
        if (i >= kept and y == cursor[1]) at = text.items.len + cursor[0] + @intFromBool(pending);
        try text.appendSlice(a, row);
        if (wrapped and i != kept + last) continue;
        // the line, its blank end dropped, in rows of nc:
        var n = text.items.len;
        while (n > 0 and blankCell(text.items[n - 1])) n -= 1;
        const need = @max(n, if (at) |o| o + 1 else 0);
        const parts = @max(1, (need + nc - 1) / nc);
        if (at) |o| {
            cursor_row = out.items.len + o / nc;
            cursor_col = o % nc;
        }
        for (0..parts) |p| {
            const cells = try a.alloc(vt_mod.Cell, nc);
            @memset(cells, .{});
            const from = @min(p * nc, n);
            const end = @min(from + nc, n);
            @memcpy(cells[0 .. end - from], text.items[from..end]);
            out.append(a, .{ .cells = cells, .wrapped = p + 1 < parts }) catch |err| {
                a.free(cells);
                return err;
            };
        }
        text.clearRetainingCapacity();
        at = null;
    }
    // the screen's top: the last rows, the cursor's among them:
    const top = @min(out.items.len -| nr, cursor_row);
    for (history.items) |l| a.free(l.cells);
    history.clearRetainingCapacity();
    const lose = top -| history_max;
    for (out.items[0..lose]) |l| a.free(l.cells);
    dropped += lose;
    history.appendSlice(a, out.items[lose..top]) catch {
        for (out.items[lose..top]) |l| a.free(l.cells);
    };
    for (out.items[top..], 0..) |l, y| {
        if (y < nr) {
            @memcpy(to[y * nc ..][0..nc], l.cells);
            to_wrapped[y] = l.wrapped;
        }
        a.free(l.cells);
    }
    out.clearRetainingCapacity();
    return .{ @intCast(cursor_col), @intCast(cursor_row - top) };
}

fn paintAll() void {
    var c = gdi.Canvas.init(&win.surface, null);
    c.fill(win.surface.bounds(), colors[0]);
    for (vt.dirty) |*d| d.* = true;
    paintDirty();
    client.present(&win, win.surface.bounds()) catch {};
}

fn paintDirty() void {
    var changed: Rect = .{};
    for (0..rows) |y| {
        if (!vt.dirty[y]) continue;
        vt.dirty[y] = false;
        const r = Rect.xywh(pad, pad + @as(i32, @intCast(y)) * cellH(), @as(i32, @intCast(cols)) * cellW(), cellH());
        drawRow(@intCast(y));
        changed = changed.hull(r);
    }
    if (!changed.isEmpty()) changed = changed.hull(drawBar());
    if (!changed.isEmpty()) client.present(&win, changed) catch {};
}

// The view's row y: a scrollback line or the screen's
fn drawRow(y: u32) void {
    const clip = win.surface.bounds();
    const line_no = viewTop() + y;
    const top = pad + @as(i32, @intCast(y)) * cellH();
    win.surface.fill(Rect.xywh(pad, top, @as(i32, @intCast(cols)) * cellW(), cellH()), colors[0], clip);
    const row = lineAt(line_no) orelse return;
    const live = back == 0; // the screen's row y: the cursor's maybe
    for (row[0..@min(row.len, cols)], 0..) |cell, x| {
        const pair = cellColors(cell.fg, cell.bg);
        var fg = pair[0];
        var bg = pair[1];
        // the cursor: the cell's colours swapped, but on a cell with
        // a background of its own (a program's selection, swapped
        // already) a bar under it, else it would look like the rest:
        const cursor = live and vt.cursor_visible and y == vt.y and x == vt.x;
        const bar = cursor and cell.bg != 0;
        if (cursor and !bar) std.mem.swap(u32, &fg, &bg);
        if (selected(line_no, @intCast(x))) std.mem.swap(u32, &fg, &bg);
        const left = pad + @as(i32, @intCast(x)) * cellW();
        win.surface.fill(Rect.xywh(left, top, cellW(), cellH()), bg, clip);
        if (bar) {
            const h = @max(2, @divFloor(cellH(), 6));
            win.surface.fill(Rect.xywh(left, top + cellH() - h, cellW(), h), fg, clip);
        }
        if (cell.ch == ' ') continue;
        if (tt) |t| {
            var b: [4]u8 = undefined;
            const n = std.unicode.utf8Encode(cell.ch, &b) catch continue;
            var c = gdi.Canvas.init(&win.surface, null);
            t.draw(&c, left, top + t.ascent + @divFloor(t.line - t.ascent - t.descent, 2), b[0..n], fg);
            continue;
        }
        const g = font.glyph(cell.ch) orelse font.glyph(0xFFFD) orelse continue;
        win.surface.bits(g, font.rowBytes(), font.width, font.height, left, top, k, fg, clip);
    }
}
