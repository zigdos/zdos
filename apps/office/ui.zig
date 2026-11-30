// Keys, prompts, boxes, clipboard, files
const std = @import("std");
const zdos = @import("../zdos/zdos.zig");
const zwin = @import("../zdos/zwin.zig");
const screen = @import("screen.zig");
const text = @import("text.zig");

const Color = screen.Color;
const Scan = zdos.Scan;

// KEYS

pub const K = struct {
    // Above every code point:
    pub const up: u32 = 0x200001;
    pub const down: u32 = 0x200002;
    pub const left: u32 = 0x200003;
    pub const right: u32 = 0x200004;
    pub const home: u32 = 0x200005;
    pub const end: u32 = 0x200006;
    pub const insert: u32 = 0x200007;
    pub const delete: u32 = 0x200008;
    pub const page_up: u32 = 0x200009;
    pub const page_down: u32 = 0x20000A;
    pub const enter: u32 = 0x20000B;
    pub const tab: u32 = 0x20000C;
    pub const backspace: u32 = 0x20000D;
    pub const esc: u32 = 0x20000E;
    // F1 is f(1):
    pub const f_base: u32 = 0x200010;
    // Ctrl+A is ctrl('a'):
    pub const ctrl_base: u32 = 0x200100;
    pub const resized: u32 = 0x200200;
};

pub fn f(n: u32) u32 {
    return K.f_base + n;
}

pub fn ctrl(c: u8) u32 {
    return K.ctrl_base + (std.ascii.toLower(c) - 'a');
}

pub const Key = struct {
    code: u32,
    shift: bool = false,
    ctrl: bool = false,
    alt: bool = false,

    // Text typed (a code point from U+0020 on):
    pub fn char(k: Key) ?u21 {
        if (k.code < 0x20 or k.code > 0x10FFFF or (k.code >= 0x7F and k.code < 0xA0)) return null;
        if (k.code >= 0xD800 and k.code <= 0xDFFF) return null;
        return @intCast(k.code);
    }
};

fn decode(z: zdos.Key) ?Key {
    var k: Key = .{ .code = 0, .shift = z.shift(), .ctrl = z.ctrl(), .alt = z.alt() };
    if (z.scan != 0) {
        k.code = switch (z.scan) {
            Scan.up => K.up,
            Scan.down => K.down,
            Scan.left => K.left,
            Scan.right => K.right,
            Scan.home => K.home,
            Scan.end => K.end,
            Scan.insert => K.insert,
            Scan.delete => K.delete,
            Scan.page_up => K.page_up,
            Scan.page_down => K.page_down,
            Scan.esc => K.esc,
            Scan.f11 => f(11),
            Scan.f12 => f(12),
            Scan.resized, Scan.redraw => K.resized,
            else => if (z.scan >= Scan.f1 and z.scan <= Scan.f10) f(z.scan - Scan.f1 + 1) else 0,
        };
        if (k.code != 0) return k;
    }
    const c: u32 = z.char;
    if (c == 0) return null;
    // Ctrl with a letter, as the letter or its control code:
    if (k.ctrl and c < 128 and std.ascii.isAlphabetic(@intCast(c))) {
        k.code = ctrl(@intCast(c));
        return k;
    }
    if (k.ctrl and c >= 1 and c <= 26) {
        k.code = K.ctrl_base + c - 1;
        return k;
    }
    k.code = switch (c) {
        8, 127 => K.backspace,
        9 => K.tab,
        10, 13 => K.enter,
        27 => K.esc,
        1...7, 11, 12, 14...26 => K.ctrl_base + c - 1,
        else => c,
    };
    return k;
}

pub fn read() Key {
    while (true) {
        if (decode(zdos.readKey())) |k| return k;
    }
}

pub fn poll() ?Key {
    while (zdos.pollKey()) |z| {
        if (decode(z)) |k| return k;
    }
    return null;
}

// LOOK

pub const Look = struct { fg: Color, bg: Color };
pub const box_look: Look = .{ .fg = .black, .bg = .light_gray };
pub const alarm_look: Look = .{ .fg = .white, .bg = .red };
pub const pick_look: Look = .{ .fg = .white, .bg = .blue };
pub const field_look: Look = .{ .fg = .black, .bg = .cyan };

// Draws what is under the boxes:
pub var redraw: *const fn () void = noRedraw;

fn noRedraw() void {}

const Box = struct { x: u32, y: u32, w: u32, h: u32, look: Look };

fn frameBox(title: []const u8, inner_w: usize, inner_h: usize, look: Look) Box {
    redraw();
    const w: u32 = @intCast(@min(inner_w + 4, screen.cols));
    const h: u32 = @intCast(@min(inner_h + 2, screen.rows -| 1));
    const x = (screen.cols - w) / 2;
    const y = (screen.rows -| h) / 2;
    screen.fill(x, y, w, h, ' ', look.fg, look.bg);
    var i = x + 1;
    while (i + 1 < x + w) : (i += 1) {
        screen.put(i, y, 0x2550, look.fg, look.bg);
        screen.put(i, y + h - 1, 0x2550, look.fg, look.bg);
    }
    var j = y + 1;
    while (j + 1 < y + h) : (j += 1) {
        screen.put(x, j, 0x2551, look.fg, look.bg);
        screen.put(x + w - 1, j, 0x2551, look.fg, look.bg);
    }
    screen.put(x, y, 0x2554, look.fg, look.bg);
    screen.put(x + w - 1, y, 0x2557, look.fg, look.bg);
    screen.put(x, y + h - 1, 0x255A, look.fg, look.bg);
    screen.put(x + w - 1, y + h - 1, 0x255D, look.fg, look.bg);
    if (title.len > 0) {
        const tw: u32 = @intCast(@min(screen.textWidth(title) + 2, w -| 4));
        const tx = x + (w - tw) / 2;
        _ = screen.text(tx, y, " ", 1, look.fg, look.bg);
        _ = screen.text(tx + 1, y, title, tw -| 2, look.fg, look.bg);
        _ = screen.text(tx + tw - 1, y, " ", 1, look.fg, look.bg);
    }
    return .{ .x = x + 2, .y = y + 1, .w = w -| 4, .h = h -| 2, .look = look };
}

fn widest(lines: []const []const u8, min: usize) usize {
    var w = min;
    for (lines) |l| w = @max(w, screen.textWidth(l));
    return w;
}

// Lines in a box until a key; true: Enter, Space or y
pub fn message(title: []const u8, lines: []const []const u8, warn: bool) bool {
    const hint = "Press a key";
    const b = frameBox(title, widest(lines, hint.len), lines.len + 2, if (warn) alarm_look else box_look);
    for (lines, 0..) |l, i| _ = screen.text(b.x, b.y + @as(u32, @intCast(i)), l, b.w, b.look.fg, b.look.bg);
    _ = screen.text(b.x, b.y + b.h - 1, hint, b.w, b.look.fg, b.look.bg);
    screen.flush(null);
    const k = read();
    return k.code == K.enter or k.code == ' ' or k.code == 'y' or k.code == 'Y';
}

pub const Answer = enum { yes, no, cancel };

pub fn ask(title: []const u8, line: []const u8) Answer {
    const hint = "Y: yes   N: no   Esc: cancel";
    const b = frameBox(title, @max(screen.textWidth(line), hint.len), 3, alarm_look);
    _ = screen.text(b.x, b.y, line, b.w, b.look.fg, b.look.bg);
    _ = screen.text(b.x, b.y + 2, hint, b.w, b.look.fg, b.look.bg);
    screen.flush(null);
    while (true) {
        const k = read();
        switch (k.code) {
            'y', 'Y', K.enter => return .yes,
            'n', 'N' => return .no,
            K.esc => return .cancel,
            else => {},
        }
    }
}

// A list to pick from; its index or null (Esc). A letter goes to
// the next item starting with it
pub fn choose(title: []const u8, items: []const []const u8, start: usize) ?usize {
    if (items.len == 0) return null;
    var cur = @min(start, items.len - 1);
    var top: usize = 0;
    while (true) {
        const visible = @min(items.len, @as(usize, screen.rows -| 6));
        const b = frameBox(title, @min(widest(items, 20), screen.cols -| 6), visible, box_look);
        if (cur < top) top = cur;
        if (cur >= top + b.h) top = cur + 1 - b.h;
        for (0..b.h) |i| {
            const n = top + i;
            if (n >= items.len) break;
            const look = if (n == cur) pick_look else box_look;
            _ = screen.text(b.x - 1, b.y + @as(u32, @intCast(i)), " ", 1, look.fg, look.bg);
            _ = screen.text(b.x, b.y + @as(u32, @intCast(i)), items[n], b.w + 1, look.fg, look.bg);
        }
        screen.flush(null);
        const k = read();
        switch (k.code) {
            K.up => cur = if (cur == 0) items.len - 1 else cur - 1,
            K.down => cur = if (cur + 1 == items.len) 0 else cur + 1,
            K.page_up => cur -|= b.h,
            K.page_down => cur = @min(cur + b.h, items.len - 1),
            K.home => cur = 0,
            K.end => cur = items.len - 1,
            K.enter => return cur,
            K.esc => return null,
            else => if (k.char()) |c| if (c < 128 and std.ascii.isAlphanumeric(@intCast(c))) {
                for (1..items.len + 1) |d| {
                    const n = (cur + d) % items.len;
                    const it = std.mem.trimLeft(u8, items[n], " ");
                    if (it.len > 0 and std.ascii.toLower(it[0]) == std.ascii.toLower(@intCast(c))) {
                        cur = n;
                        break;
                    }
                }
            },
        }
    }
}

// THE PROMPT LINE

pub const Line = struct {
    buf: [1024]u8 = undefined,
    len: usize = 0,
    // A byte offset:
    caret: usize = 0,
    // The first character shown:
    scroll: usize = 0,

    pub fn set(self: *Line, s: []const u8) void {
        const n = @min(s.len, self.buf.len);
        @memcpy(self.buf[0..n], s[0..n]);
        self.len = n;
        self.caret = n;
        self.scroll = 0;
    }

    pub fn slice(self: *const Line) []const u8 {
        return self.buf[0..self.len];
    }

    // False: a key the line doesn't take
    pub fn edit(self: *Line, k: Key) bool {
        switch (k.code) {
            K.left => self.caret = text.prev(self.slice(), self.caret),
            K.right => if (self.caret < self.len) {
                self.caret += text.glyphAt(self.slice(), self.caret).len;
            },
            K.home => self.caret = 0,
            K.end => self.caret = self.len,
            K.backspace => if (self.caret > 0) {
                const p = text.prev(self.slice(), self.caret);
                self.remove(p, self.caret);
                self.caret = p;
            },
            K.delete => if (self.caret < self.len) {
                self.remove(self.caret, self.caret + text.glyphAt(self.slice(), self.caret).len);
            },
            else => {
                const c = k.char() orelse return false;
                if (k.ctrl and !k.alt) return false;
                var b: [4]u8 = undefined;
                const s = text.encode(c, &b);
                if (self.len + s.len > self.buf.len) return true;
                std.mem.copyBackwards(u8, self.buf[self.caret + s.len .. self.len + s.len], self.buf[self.caret..self.len]);
                @memcpy(self.buf[self.caret..][0..s.len], s);
                self.len += s.len;
                self.caret += s.len;
            },
        }
        return true;
    }

    fn remove(self: *Line, from: usize, to: usize) void {
        std.mem.copyForwards(u8, self.buf[from .. self.len - (to - from)], self.buf[to..self.len]);
        self.len -= to - from;
    }

    // At x, y in width cells; the caret's screen column
    pub fn draw(self: *Line, x: u32, y: u32, width: u32, look: Look) u32 {
        const s = self.slice();
        const caret_chars = text.width(s[0..self.caret]);
        if (caret_chars < self.scroll) self.scroll = caret_chars;
        if (width > 0 and caret_chars >= self.scroll + width) self.scroll = caret_chars + 1 - width;
        const from = text.cut(s, self.scroll).len;
        _ = screen.text(x, y, s[from..], width, look.fg, look.bg);
        return x + @as(u32, @intCast(caret_chars - self.scroll));
    }
};

var prompt_line: Line = .{};

// A line typed at the screen's bottom; null: Esc
pub fn prompt(label: []const u8, initial: []const u8) ?[]const u8 {
    prompt_line.set(initial);
    while (true) {
        redraw();
        const y = screen.rows - 1;
        const lw: u32 = @intCast(@min(screen.textWidth(label), screen.cols / 2));
        _ = screen.text(0, y, label, lw, field_look.fg, field_look.bg);
        const cx = prompt_line.draw(lw, y, screen.cols - lw - 1, field_look);
        screen.flush(.{ cx, y });
        const k = read();
        switch (k.code) {
            K.enter => return prompt_line.slice(),
            K.esc => return null,
            K.resized => _ = screen.resize(),
            else => _ = prompt_line.edit(k),
        }
    }
}

// CLIPBOARD: the window server's, when the program runs under it

pub fn clipSet(s: []const u8) void {
    var c = zwin.Client.connect() catch return;
    defer c.disconnect();
    c.setClipboard(s) catch {};
}

// The clipboard's text, in a's memory; null: none
pub fn clipGet(a: std.mem.Allocator) ?[]u8 {
    var c = zwin.Client.connect() catch return null;
    defer c.disconnect();
    var small: [1]u8 = undefined;
    const n = c.getClipboard(&small) catch return null;
    if (n == 0) return null;
    const buf = a.alloc(u8, n) catch return null;
    const got = c.getClipboard(buf) catch {
        a.free(buf);
        return null;
    };
    return buf[0..@min(got, n)];
}

// FILES

pub fn readFile(a: std.mem.Allocator, path: []const u8) ![]u8 {
    const file = try zdos.open(path, .read);
    defer file.close();
    const size = try file.size();
    if (size > 256 * 1024 * 1024) return error.OutOfMemory;
    const buf = try a.alloc(u8, @intCast(size));
    errdefer a.free(buf);
    var done: usize = 0;
    while (done < buf.len) {
        const n = try file.read(buf[done..]);
        if (n == 0) break;
        done += n;
    }
    return buf[0..done];
}

pub fn writeFile(path: []const u8, data: []const u8) zdos.Error!void {
    const file = try zdos.open(path, .write);
    const written = blk: {
        file.writeAll(data) catch |e| break :blk e;
        file.setSize(data.len) catch |e| break :blk e;
    };
    const closed = file.closeChecked();
    try written;
    try closed;
}

pub fn errorText(err: anyerror) []const u8 {
    inline for (@typeInfo(zdos.Error).error_set.?) |e| {
        if (err == @field(zdos.Error, e.name)) return zdos.message(@field(zdos.Error, e.name));
    }
    return switch (err) {
        error.OutOfMemory => "out of memory",
        error.BadZip => "not a ZIP package",
        error.BadXml => "damaged XML",
        error.Unsupported => "a kind of package not supported",
        error.NotDocument => "not a word-processing document",
        error.NotWorkbook => "not a workbook",
        error.HasTables => "the sheet has tables: rows and columns stay",
        else => @errorName(err),
    };
}

// "C:\DOCS\A.DOCX" -> ".docx" (lower case)
pub fn extension(buf: []u8, path: []const u8) []const u8 {
    const base_at = if (std.mem.lastIndexOfAny(u8, path, "\\/:")) |i| i + 1 else 0;
    const dot = std.mem.lastIndexOfScalar(u8, path[base_at..], '.') orelse return "";
    const e = path[base_at + dot ..];
    const n = @min(e.len, buf.len);
    for (0..n) |i| buf[i] = std.ascii.toLower(e[i]);
    return buf[0..n];
}

pub fn baseName(path: []const u8) []const u8 {
    const at = if (std.mem.lastIndexOfAny(u8, path, "\\/:")) |i| i + 1 else 0;
    return path[at..];
}

// The argument, maybe in double quotes:
pub fn argument(args: []const u8) ?[]const u8 {
    const a = std.mem.trim(u8, args, " \t\r\n");
    if (a.len == 0) return null;
    if (a[0] == '"') {
        const end = std.mem.indexOfScalarPos(u8, a, 1, '"') orelse a.len;
        return if (end > 1) a[1..end] else null;
    }
    const end = std.mem.indexOfAny(u8, a, " \t") orelse a.len;
    return a[0..end];
}
