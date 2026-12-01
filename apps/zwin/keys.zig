// UEFI's keys as presses and releases: the firmware gives
// keystrokes only, so a key counts as held while it repeats
const std = @import("std");
const zdos = @import("../zdos/zdos.zig");
const gfx = @import("../zdos/gfx.zig");

const M = zdos.Mod;
const S = zdos.Scan;

// Held after a key's first keystroke, then after each repeat:
const first_hold_ms: u64 = 300;
const repeat_hold_ms: u64 = 150;
// A modifier, also between the keys of a shortcut (Alt+Tab):
const mod_hold_ms: u64 = 500;

// Key events failed (not supported): keystrokes from now on
var firmware = false;

// Each held key's set-1 code and when it goes up
const Held = struct { code: u16, until: u64 };
var held: [16]Held = undefined;
var held_len: usize = 0;

// The events made, not yet read
var events: [64]gfx.KeyEvent = undefined;
var events_start: usize = 0;
var events_len: usize = 0;
// The modifiers held now, as the events say
var mods: u16 = 0;

// The characters typed, as gfx.textInput gives them
var text: [64]u8 = undefined;
var text_len: usize = 0;

const modifiers = [_]struct { bit: u16, code: u16 }{
    .{ .bit = M.left_ctrl, .code = 0x1D },
    .{ .bit = M.right_ctrl, .code = 0xE01D },
    .{ .bit = M.left_shift, .code = 0x2A },
    .{ .bit = M.right_shift, .code = 0x36 },
    .{ .bit = M.left_alt, .code = 0x38 },
    .{ .bit = M.right_alt, .code = 0xE038 },
    .{ .bit = M.left_logo, .code = 0xE05B },
    .{ .bit = M.right_logo, .code = 0xE05C },
};

// The next key event: the kernel's, else one made here
pub fn next() ?gfx.KeyEvent {
    if (!firmware) {
        if (gfx.keyEvent()) |e| return e else |err| {
            if (err != error.NotSupported) return null;
            firmware = true;
            read();
            // keystrokes stay queued for the text from now on:
            _ = gfx.textInput(text[0..0]);
        }
    }
    if (events_len == 0) {
        read();
        release(zdos.millis(), null);
    }
    if (events_len == 0) return null;
    const e = events[events_start];
    events_start = (events_start + 1) % events.len;
    events_len -= 1;
    return e;
}

pub fn textInput(buf: []u8) []u8 {
    if (!firmware) return gfx.textInput(buf);
    const n = @min(buf.len, text_len);
    @memcpy(buf[0..n], text[0..n]);
    std.mem.copyForwards(u8, text[0 .. text_len - n], text[n..text_len]);
    text_len -= n;
    return buf[0..n];
}

// How long ZWIN may wait: until the next key goes up
pub fn waitMs(ms: u32) u32 {
    if (!firmware or held_len == 0) return ms;
    const now = zdos.millis();
    var least: u64 = ms;
    for (held[0..held_len]) |h| least = @min(least, h.until -| now);
    return @intCast(@max(least, 1));
}

// The keystrokes waiting, into events (room for each kept):
fn read() void {
    while (events.len - events_len >= modifiers.len + 4) {
        const k = zdos.pollKey() orelse return;
        const now = zdos.millis();
        // a modifier the keystroke hasn't is up already:
        for (modifiers) |m| {
            if (k.mods & m.bit == 0 and mods & m.bit != 0) up(m.code);
        }
        for (modifiers) |m| {
            if (k.mods & m.bit != 0) hold(m.code, now + mod_hold_ms);
        }
        const code = codeOf(k);
        if (code != 0) {
            // another key's press ends the one held before:
            release(now, code);
            const again = isHeld(code);
            hold(code, now + if (again) repeat_hold_ms else first_hold_ms);
            if (again) push(code, true, true);
        }
        if (k.char >= 0x20 and k.char != 0x7F) addText(k.char);
    }
}

fn isHeld(code: u16) bool {
    for (held[0..held_len]) |h| if (h.code == code) return true;
    return false;
}

fn isModifier(code: u16) bool {
    for (modifiers) |m| if (m.code == code) return true;
    return false;
}

// Held until then; a new one goes down:
fn hold(code: u16, until: u64) void {
    for (held[0..held_len]) |*h| {
        if (h.code == code) {
            h.until = @max(h.until, until);
            return;
        }
    }
    if (held_len == held.len) return;
    held[held_len] = .{ .code = code, .until = until };
    held_len += 1;
    push(code, true, false);
}

// The keys due go up, keys before modifiers; with a key
// pressed, every other key but the modifiers too:
fn release(now: u64, pressed: ?u16) void {
    for (0..2) |pass| {
        var i: usize = 0;
        while (i < held_len) {
            const h = held[i];
            const modifier = isModifier(h.code);
            const other = pressed != null and pressed.? != h.code;
            const due = h.until <= now or (!modifier and other);
            if (modifier == (pass == 1) and due) {
                up(h.code);
            } else i += 1;
        }
    }
}

fn up(code: u16) void {
    for (held[0..held_len], 0..) |h, i| {
        if (h.code != code) continue;
        held[i] = held[held_len - 1];
        held_len -= 1;
        push(code, false, false);
        return;
    }
}

// An event, its mods from before it (as the kernel's):
fn push(code: u16, pressed: bool, repeat: bool) void {
    if (events_len == events.len) return;
    events[(events_start + events_len) % events.len] = .{ .code = code, .pressed = pressed, .repeat = repeat, .mods = mods };
    events_len += 1;
    for (modifiers) |m| {
        if (m.code != code) continue;
        if (pressed) mods |= m.bit else mods &= ~m.bit;
    }
}

fn addText(cp: u16) void {
    var b: [4]u8 = undefined;
    const n = std.unicode.utf8Encode(cp, &b) catch return;
    if (text_len + n > text.len) return;
    @memcpy(text[text_len..][0..n], b[0..n]);
    text_len += n;
}

// A keystroke's set-1 code (US positions); 0: none
fn codeOf(k: zdos.Key) u16 {
    switch (k.scan) {
        S.up => return 0xE048,
        S.down => return 0xE050,
        S.left => return 0xE04B,
        S.right => return 0xE04D,
        S.home => return 0xE047,
        S.end => return 0xE04F,
        S.insert => return 0xE052,
        S.delete => return 0xE053,
        S.page_up => return 0xE049,
        S.page_down => return 0xE051,
        S.f11 => return 0x57,
        S.f12 => return 0x58,
        S.esc => return 0x01,
        else => {},
    }
    if (k.scan >= S.f1 and k.scan <= S.f10) return 0x3B + k.scan - S.f1;
    if (k.scan != 0) return 0;
    const c = k.char;
    // Ctrl+letter comes as 1 to 26:
    if (c >= 1 and c <= 26 and k.mods & M.ctrl != 0) return letter(@intCast('a' + c - 1));
    switch (c) {
        '\r' => return 0x1C,
        0x08 => return 0x0E,
        '\t' => return 0x0F,
        0x1B => return 0x01,
        0x7F => return 0xE053,
        ' ' => return 0x39,
        '0', ')' => return 0x0B,
        else => {},
    }
    if (c >= '1' and c <= '9') return 0x02 + c - '1';
    if (c >= 'a' and c <= 'z') return letter(@intCast(c));
    if (c >= 'A' and c <= 'Z') return letter(@intCast(c + 0x20));
    const punct = "!@#$%^&*(-_=+[{]};:'\"`~\\|,<.>/?";
    const codes = [_]u8{ 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A, 0x0C, 0x0C, 0x0D, 0x0D, 0x1A, 0x1A, 0x1B, 0x1B, 0x27, 0x27, 0x28, 0x28, 0x29, 0x29, 0x2B, 0x2B, 0x33, 0x33, 0x34, 0x34, 0x35, 0x35 };
    if (c < 0x80) {
        if (std.mem.indexOfScalar(u8, punct, @intCast(c))) |i| return codes[i];
    }
    return 0;
}

fn letter(c: u8) u16 {
    const rows = "qwertyuiop\x00\x00\x00\x00asdfghjkl\x00\x00\x00\x00\x00zxcvbnm";
    const i = std.mem.indexOfScalar(u8, rows, c) orelse return 0;
    return @intCast(0x10 + i);
}
