// RICH EDIT (RichEdit50W, RichEdit20W/A; KERNEL gives USER for
// MSFTEDIT, RICHED20 and RICHED32): the multi-line edit control
// with the rich one's messages, wrapped at words unless
// EM_SETTARGETDEVICE's width is 1. Text streamed in (EM_STREAMIN):
// plain, or RTF made plain (paragraphs, tabs, \'hh and \u
// characters, a field's shown text; the font, colour and style
// tables and hidden parts dropped). Formatting (colours, zoom,
// styles, URL detection, event masks): taken, not shown.
const std = @import("std");
const core = @import("../user.zig");
const controls = @import("controls.zig");
const zdos = @import("zdos");
const w = zdos.win32;
const cc = w.cc;
const Wnd = core.Wnd;
const a = core.a;
const HWND = w.HWND;
const UINT = w.UINT;
const WPARAM = w.WPARAM;
const LPARAM = w.LPARAM;
const LRESULT = w.LRESULT;

const U = w.WM_USER;
const EM_EXLIMITTEXT = U + 53;
const EM_GETEVENTMASK = U + 59;
const EM_SETBKGNDCOLOR = U + 67;
const EM_SETCHARFORMAT = U + 68;
const EM_SETEVENTMASK = U + 69;
const EM_SETTARGETDEVICE = U + 72;
const EM_STREAMIN = U + 73;
const EM_SETOPTIONS = U + 77;
const EM_AUTOURLDETECT = U + 91;
const EM_SHOWSCROLLBAR = U + 96;
const EM_SETTEXTEX = U + 97;
const EM_SETEDITSTYLE = U + 204;
const EM_GETZOOM = U + 224;
const EM_SETZOOM = U + 225;

const SF_TEXT = 0x0001;
const SF_RTF = 0x0002;
const SF_UNICODE = 0x0010;

const EDITSTREAMCALLBACK = *const fn (usize, [*]u8, i32, *i32) callconv(cc) u32;
const EDITSTREAM = extern struct { dwCookie: usize, dwError: u32, pfnCallback: ?EDITSTREAMCALLBACK };

var event_mask: u32 = 0;

pub fn register() void {
    for ([_][]const u8{ "RichEdit50W", "RichEdit20W", "RichEdit20A", "RICHEDIT" }) |name|
        core.registerBuiltin(name, w.CS_DBLCLKS, proc, 0, 0);
}

fn proc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    switch (msg) {
        w.WM_NCCREATE => {
            // the edit control, of many lines, wrapped:
            if (core.wndOf(h)) |x| x.style |= w.ES_MULTILINE;
            const r = controls.editProc(h, msg, wp, lp);
            if (r != 0) controls.editRich(h, true);
            return r;
        },
        EM_SETTARGETDEVICE => {
            controls.editRich(h, lp != 1);
            return 1;
        },
        EM_STREAMIN => return streamIn(h, wp, lp),
        EM_SETEVENTMASK => {
            const old = event_mask;
            event_mask = @truncate(@as(usize, @bitCast(lp)));
            return @intCast(old);
        },
        EM_GETEVENTMASK => return @intCast(event_mask),
        EM_SETBKGNDCOLOR, EM_SETCHARFORMAT, EM_SETOPTIONS, EM_AUTOURLDETECT, EM_SHOWSCROLLBAR, EM_SETEDITSTYLE, EM_EXLIMITTEXT => return 0,
        EM_SETZOOM => return 1,
        EM_GETZOOM => {
            if (wp != 0) @as(*i32, @ptrFromInt(wp)).* = 0;
            if (lp != 0) @as(*i32, @ptrFromInt(@as(usize, @bitCast(lp)))).* = 0;
            return 1;
        },
        EM_SETTEXTEX => return controls.editProc(h, w.WM_SETTEXT, 0, lp),
        else => {},
    }
    return controls.editProc(h, msg, wp, lp);
}

// The program's stream read whole, its text the control's
fn streamIn(h: HWND, wp: WPARAM, lp: LPARAM) LRESULT {
    const es: *EDITSTREAM = @ptrFromInt(@as(usize, @bitCast(lp)));
    const cb = es.pfnCallback orelse return 0;
    var data: std.ArrayListUnmanaged(u8) = .empty;
    defer data.deinit(a);
    var buf: [4096]u8 = undefined;
    while (data.items.len < 4 << 20) {
        var got: i32 = 0;
        es.dwError = cb(es.dwCookie, &buf, buf.len, &got);
        if (es.dwError != 0 or got <= 0) break;
        data.appendSlice(a, buf[0..@intCast(got)]) catch break;
    }
    var text: std.ArrayListUnmanaged(u8) = .empty;
    defer text.deinit(a);
    if (wp & SF_RTF != 0) {
        plain(data.items, &text);
    } else if (wp & SF_UNICODE != 0) {
        const n = data.items.len / 2;
        var i: usize = 0;
        while (i < n) : (i += 1) {
            const c = std.mem.readInt(u16, data.items[2 * i ..][0..2], .little);
            var e: [4]u8 = undefined;
            const k = std.unicode.utf8Encode(c, &e) catch continue;
            text.appendSlice(a, e[0..k]) catch break;
        }
    } else {
        text.appendSlice(a, data.items) catch {};
    }
    controls.editSetAll(h, text.items);
    return @intCast(data.items.len);
}

// RTF: its text, plain (lines as \r\n)
const skipped = [_][]const u8{ "fonttbl", "colortbl", "stylesheet", "info", "pict", "header", "footer", "headerl", "headerr", "footerl", "footerr", "listtable", "listoverridetable", "rsidtbl", "xmlnstbl", "themedata", "colorschememapping", "latentstyles", "datastore", "generator", "object", "fldinst" };

fn put(out: *std.ArrayListUnmanaged(u8), cp: u21) void {
    var e: [4]u8 = undefined;
    const k = std.unicode.utf8Encode(cp, &e) catch return;
    out.appendSlice(a, e[0..k]) catch {};
}

// cp1252's 0x80-0x9F (the RTF default's \'hh)
const cp1252_80 = [32]u21{ 0x20AC, 0x81, 0x201A, 0x192, 0x201E, 0x2026, 0x2020, 0x2021, 0x2C6, 0x2030, 0x160, 0x2039, 0x152, 0x8D, 0x17D, 0x8F, 0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x2DC, 0x2122, 0x161, 0x203A, 0x153, 0x9D, 0x17E, 0x178 };

fn plain(rtf: []const u8, out: *std.ArrayListUnmanaged(u8)) void {
    var depth: usize = 0;
    var skip_from: ?usize = null; // a skipped group's depth: its text dropped
    var uc: usize = 1; // \ucN: characters after a \u to drop
    var drop: usize = 0;
    var group_start = false; // a group's first word: is it a destination?
    var i: usize = 0;
    while (i < rtf.len) {
        const c = rtf[i];
        switch (c) {
            '{' => {
                depth += 1;
                group_start = true;
                i += 1;
            },
            '}' => {
                if (skip_from) |s| if (depth == s) {
                    skip_from = null;
                };
                depth -|= 1;
                group_start = false;
                i += 1;
            },
            '\\' => {
                i += 1;
                if (i >= rtf.len) break;
                const d = rtf[i];
                if (std.ascii.isAlphabetic(d)) {
                    const start = i;
                    while (i < rtf.len and std.ascii.isAlphabetic(rtf[i])) i += 1;
                    const word = rtf[start..i];
                    var param: ?i32 = null;
                    const ps = i;
                    if (i < rtf.len and (rtf[i] == '-' or std.ascii.isDigit(rtf[i]))) {
                        i += 1;
                        while (i < rtf.len and std.ascii.isDigit(rtf[i])) i += 1;
                        param = std.fmt.parseInt(i32, rtf[ps..i], 10) catch null;
                    }
                    if (i < rtf.len and rtf[i] == ' ') i += 1;
                    const first = group_start;
                    group_start = false;
                    if (skip_from != null) continue;
                    if (first) for (skipped) |sk| {
                        if (std.mem.eql(u8, word, sk)) {
                            skip_from = depth;
                            break;
                        }
                    };
                    if (skip_from != null) continue;
                    if (std.mem.eql(u8, word, "par") or std.mem.eql(u8, word, "line") or std.mem.eql(u8, word, "sect") or std.mem.eql(u8, word, "row")) {
                        out.appendSlice(a, "\r\n") catch {};
                    } else if (std.mem.eql(u8, word, "tab") or std.mem.eql(u8, word, "cell")) {
                        out.append(a, '\t') catch {};
                    } else if (std.mem.eql(u8, word, "uc")) {
                        uc = @intCast(@max(0, param orelse 1));
                    } else if (std.mem.eql(u8, word, "u")) {
                        var v = param orelse 0;
                        if (v < 0) v += 65536;
                        put(out, @intCast(@min(v, 0xFFFF)));
                        drop = uc;
                    } else if (std.mem.eql(u8, word, "emdash")) {
                        put(out, 0x2014);
                    } else if (std.mem.eql(u8, word, "endash")) {
                        put(out, 0x2013);
                    } else if (std.mem.eql(u8, word, "bullet")) {
                        put(out, 0x2022);
                    } else if (std.mem.eql(u8, word, "lquote")) {
                        put(out, 0x2018);
                    } else if (std.mem.eql(u8, word, "rquote")) {
                        put(out, 0x2019);
                    } else if (std.mem.eql(u8, word, "ldblquote")) {
                        put(out, 0x201C);
                    } else if (std.mem.eql(u8, word, "rdblquote")) {
                        put(out, 0x201D);
                    }
                    continue;
                }
                // control symbols:
                i += 1;
                if (d == '*') {
                    // an optional destination: not shown:
                    if (group_start and skip_from == null) skip_from = depth;
                    continue;
                }
                group_start = false;
                if (skip_from != null) {
                    if (d == '\'') i += 2;
                    continue;
                }
                switch (d) {
                    '\\', '{', '}' => out.append(a, d) catch {},
                    '~' => put(out, 0xA0),
                    '_' => put(out, 0x2011),
                    '\'' => {
                        if (i + 2 <= rtf.len) {
                            const b = std.fmt.parseInt(u8, rtf[i .. i + 2], 16) catch 0x3F;
                            i += 2;
                            if (drop > 0) {
                                drop -= 1;
                            } else {
                                put(out, if (b >= 0x80 and b < 0xA0) cp1252_80[b - 0x80] else b);
                            }
                        }
                    },
                    '\r', '\n' => out.appendSlice(a, "\r\n") catch {},
                    else => {},
                }
            },
            '\r', '\n' => i += 1,
            else => {
                group_start = false;
                i += 1;
                if (skip_from != null) continue;
                if (drop > 0) {
                    drop -= 1;
                    continue;
                }
                out.append(a, c) catch {};
            },
        }
    }
}
