// SHELL.ZDL: Win32's shell (shell32's, and MPR's and HTML Help's
// calls) without Explorer's components. One copy per program.
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const s = zdos.shell_api;
const w = zdos.win32;
const Api = s.Api;
const folders = @import("shell/folders.zig");
const files = @import("shell/files.zig");
const objects = @import("shell/objects.zig");
const dialogs = @import("shell/dialogs.zig");
const browse = @import("shell/browse.zig");
const more = @import("shell/more.zig");

comptime {
    _ = zdos;
    w.checkExports(Api, @embedFile("shell/exports.def"));
}

pub const zdos_file_version = [4]u8{ 0, 2, 0, 0 };

pub const cc = w.cc;
const BOOL = w.BOOL;
const UINT = w.UINT;
const HANDLE = w.HANDLE;
const HWND = w.HWND;
const HR = i32;

pub const zdos_library: Api = blk: {
    @setEvalBranchQuota(10000);
    var t: Api = undefined;
    t.slots = abi.slotsOf(Api);
    for (@typeInfo(Api).@"struct".fields[1..]) |f| {
        const M = for (.{ @This(), folders, files, browse, objects, dialogs, more }) |m| {
            if (@hasDecl(m, f.name)) break m;
        } else @compileError("no " ++ f.name);
        @field(t, f.name) = &@field(M, f.name);
    }
    break :blk t;
};

const S_OK = w.S_OK;
const E_NOTIMPL = w.E_NOTIMPL;
const E_NOINTERFACE = w.E_NOINTERFACE;
const E_INVALIDARG = w.E_INVALIDARG;

// THE LIBRARIES BELOW: the program's copies, on first use

var kernel: ?*const zdos.kernel_api.Api = null;
var ole: ?*const zdos.ole_api.Api = null;
var comctl: ?*const zdos.comctl_api.Api = null;
var gdi: ?*const zdos.gdi_api.Api = null;

pub fn K() ?*const zdos.kernel_api.Api {
    if (kernel == null) kernel = zdos.library(zdos.kernel_api.Api, "KERNEL") catch null;
    return kernel;
}

pub fn O() ?*const zdos.ole_api.Api {
    if (ole == null) ole = zdos.library(zdos.ole_api.Api, "OLE") catch null;
    return ole;
}

pub fn C() ?*const zdos.comctl_api.Api {
    if (comctl == null) comctl = zdos.library(zdos.comctl_api.Api, "COMCTL") catch null;
    return comctl;
}

pub fn G() ?*const zdos.gdi_api.Api {
    if (gdi == null) gdi = zdos.library(zdos.gdi_api.Api, "GDI") catch null;
    return gdi;
}

pub fn lastError(code: u32) void {
    if (K()) |k| k.SetLastError(code);
}

// DROPPED FILES: WM_DROPFILES' HDROP (USER.ZDL makes it of ZWIN's drops):
// a DROPFILES, then the paths, each with its 0, a 0 after

const DROPFILES = extern struct { pFiles: u32, pt: w.POINT, fNC: BOOL, fWide: BOOL };

// The i-th path's units (UTF-16 or bytes) and their count;
// i 0xFFFFFFFF: how many paths there are, as .count
fn dropped(h: HANDLE, i: UINT) ?struct { wide: bool, at: usize, len: usize, count: UINT } {
    if (h == 0) return null;
    const df: *align(1) const DROPFILES = @ptrFromInt(h);
    const base: [*]const u8 = @ptrFromInt(h + df.pFiles);
    const wide = df.fWide != 0;
    const unit = struct {
        fn at(b: [*]const u8, k: usize, wd: bool) u16 {
            return if (wd) std.mem.readInt(u16, b[2 * k ..][0..2], .little) else b[k];
        }
    }.at;
    var at: usize = 0;
    var n: UINT = 0;
    while (true) {
        var len: usize = 0;
        while (unit(base, at + len, wide) != 0) len += 1;
        if (len == 0) return .{ .wide = wide, .at = 0, .len = 0, .count = n };
        if (n == i) return .{ .wide = wide, .at = at, .len = len, .count = n + 1 };
        at += len + 1;
        n += 1;
    }
}

// The path's length without its 0 (out null), else copied into out
// (at most max - 1 and the 0): those copied
fn DragQueryFileW(h: HANDLE, i: UINT, out: ?[*]u16, max: UINT) callconv(cc) UINT {
    const d = dropped(h, i) orelse return 0;
    if (i == 0xFFFFFFFF) return d.count;
    if (d.len == 0) return 0;
    const base: [*]const u8 = @ptrFromInt(h + @as(*align(1) const DROPFILES, @ptrFromInt(h)).pFiles);
    var wb: [1024]u16 = undefined;
    var units: []align(1) const u16 = undefined;
    if (d.wide) {
        const p: [*]align(1) const u16 = @ptrCast(base);
        units = p[d.at..][0..d.len];
    } else {
        var ub: [1024]u8 = undefined;
        const n = @min(d.len, ub.len);
        @memcpy(ub[0..n], base[d.at..][0..n]);
        units = wb[0..w.toWide(ub[0..n], &wb)];
    }
    const o = out orelse return @intCast(units.len);
    if (max == 0) return 0;
    const n = @min(units.len, max - 1);
    for (units[0..n], 0..) |c, k| o[k] = c;
    o[n] = 0;
    return @intCast(n);
}

fn DragQueryFileA(h: HANDLE, i: UINT, out: ?[*]u8, max: UINT) callconv(cc) UINT {
    if (i == 0xFFFFFFFF) return DragQueryFileW(h, i, null, 0);
    var wb: [1024]u16 = undefined;
    const n = DragQueryFileW(h, i, &wb, wb.len);
    if (n == 0) return 0;
    var ub: [3 * 1024]u8 = undefined;
    const u = w.fromWide(@ptrCast(&wb), @intCast(n), &ub);
    const o = out orelse return @intCast(u.len);
    if (max == 0) return 0;
    const k = @min(u.len, max - 1);
    @memcpy(o[0..k], u[0..k]);
    o[k] = 0;
    return @intCast(k);
}

// Where it was dropped, in the window's client area; false: outside it
fn DragQueryPoint(h: HANDLE, p: ?*w.POINT) callconv(cc) BOOL {
    if (h == 0) return 0;
    const df: *align(1) const DROPFILES = @ptrFromInt(h);
    if (p) |q| q.* = df.pt;
    return @intFromBool(df.fNC == 0);
}

fn DragFinish(h: HANDLE) callconv(cc) void {
    if (h == 0) return;
    if (K()) |k| _ = k.GlobalFree(h);
}

// WS_EX_ACCEPTFILES: USER.ZDL sends such a window ZWIN's drops of
// files as WM_DROPFILES
fn DragAcceptFiles(h: HWND, accept: BOOL) callconv(cc) void {
    const u = zdos.library(zdos.user_api.Api, "USER") catch return;
    const ex = u.GetWindowLongW(h, -20); // GWL_EXSTYLE
    const want = if (accept != 0) ex | 0x10 else ex & ~@as(i32, 0x10);
    if (want != ex) _ = u.SetWindowLongW(h, -20, want);
}

// STARTING: a program (a text one in a console window), a folder (in
// EXPLORER), a document or an address by its association in the
// registry (Settings' File types), else by an old EXPLORER.CFG's
// [open] ("TXT,LOG=KILO %f") or [protocols] ("HTTP,HTTPS=NETSURF %u")

const SE_ERR_FNF = 2;
const SE_ERR_ACCESSDENIED = 5;
const SE_ERR_NOASSOC = 31;
const started = 42;

fn drive() u8 {
    var buf: [8]u8 = undefined;
    const d = zdos.getVar("SYSTEMDRIVE", &buf) orelse return 'C';
    return if (d.len > 0) d[0] else 'C';
}

fn exists(path: []const u8) bool {
    _ = zdos.stat(path) catch return false;
    return true;
}

// An old EXPLORER.CFG's command for an extension ([open]) or an
// address's scheme ([protocols]), from %HOME%
fn opener(section: []const u8, key: []const u8, buf: []u8) ?[]const u8 {
    var hb: [300]u8 = undefined;
    const home = zdos.getVar("HOME", &hb) orelse return null;
    var pb: [340]u8 = undefined;
    const path = std.fmt.bufPrint(&pb, "{s}\\EXPLORER.CFG", .{home}) catch return null;
    const f = zdos.open(path, .read) catch return null;
    defer f.close();
    var text: [8192]u8 = undefined;
    const n = f.read(&text) catch return null;
    var in_open = false;
    var lines = std.mem.tokenizeAny(u8, text[0..n], "\r\n");
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t");
        if (line.len == 0 or line[0] == ';') continue;
        if (line[0] == '[') {
            in_open = std.ascii.eqlIgnoreCase(line, section);
            continue;
        }
        if (!in_open) continue;
        const eq = std.mem.indexOfScalar(u8, line, '=') orelse continue;
        var exts = std.mem.tokenizeAny(u8, line[0..eq], ", ");
        while (exts.next()) |x| if (std.ascii.eqlIgnoreCase(x, key)) {
            const cmd = std.mem.trim(u8, line[eq + 1 ..], " ");
            if (cmd.len > buf.len) return null;
            @memcpy(buf[0..cmd.len], cmd);
            return buf[0..cmd.len];
        };
    }
    return null;
}

// A program by name (KILO: C:\APPS\KILO.APP; explorer.exe is
// EXPLORER.APP), or the path itself
fn findProgram(name: []const u8, buf: []u8) ?[]const u8 {
    return zdos.winexec.find(name, buf);
}

const isText = zdos.winexec.isText;

// "https://..." -> https; a drive ("C:\\x") isn't one (2 letters at least)
fn schemeOf(s_: []const u8) ?[]const u8 {
    const colon = std.mem.indexOfScalar(u8, s_, ':') orelse return null;
    if (colon < 2) return null;
    for (s_[0..colon], 0..) |c, i| {
        const ok = std.ascii.isAlphabetic(c) or (i > 0 and (std.ascii.isDigit(c) or c == '+' or c == '-' or c == '.'));
        if (!ok) return null;
    }
    return s_[0..colon];
}

fn isProgram(path: []const u8) bool {
    return std.ascii.endsWithIgnoreCase(path, ".APP") or std.ascii.endsWithIgnoreCase(path, ".EXE");
}

// cmd.exe's line (/c, /k) or a batch file's, in COMMAND
fn command(args: []const u8, dir: ?[]const u8) Started {
    var sb: [300]u8 = undefined;
    return spawn(zdos.winexec.comspec(&sb), args, dir);
}

const Started = struct { code: usize, id: ?u32 = null };

// A file or folder opened as a double click would (context menus' Open)
pub fn open(path: []const u8) bool {
    return execute(null, path, "", null).code > 32;
}

// A folder in a Files window of its own (EXPLORER FOLDER); select: a
// file there, picked out (EXPLORER /select,FILE)
pub fn openFolder(path: []const u8, select: bool) bool {
    var pb: [600]u8 = undefined;
    const prog = findProgram("EXPLORER", &pb) orelse return false;
    var ab: [700]u8 = undefined;
    const args = std.fmt.bufPrint(&ab, "{s}\"{s}\"", .{ if (select) "/select," else "", path }) catch return false;
    return spawn(prog, args, null).code > 32;
}

fn execute(verb: ?[]const u8, file_in: []const u8, params: []const u8, dir: ?[]const u8) Started {
    if (verb) |v| {
        const ok = v.len == 0 or std.ascii.eqlIgnoreCase(v, "open") or std.ascii.eqlIgnoreCase(v, "runas") or std.ascii.eqlIgnoreCase(v, "explore");
        if (!ok) return .{ .code = SE_ERR_NOASSOC };
    }
    // relative names: from the folder given:
    var fb: [600]u8 = undefined;
    var file = file_in;
    if (dir) |d| if (std.mem.indexOfAny(u8, file, ":\\") == null and d.len > 0) {
        file = std.fmt.bufPrint(&fb, "{s}\\{s}", .{ d, file }) catch return .{ .code = SE_ERR_FNF };
    };
    var pb: [600]u8 = undefined;
    var prog: []const u8 = undefined;
    var args_buf: [1400]u8 = undefined;
    var args: []const u8 = params;
    if (zdos.winexec.isCmd(file_in)) {
        return command(zdos.winexec.cmdArgs(params, &args_buf) orelse return .{ .code = SE_ERR_FNF }, dir);
    }
    if (schemeOf(file_in)) |scheme| {
        // an address: its scheme's program, the registry's first:
        var rb: [600]u8 = undefined;
        if (zdos.assoc.protocolCommand(scheme, &rb)) |reg| {
            const line = zdos.assoc.split(reg, file_in, &pb, &args_buf) orelse return .{ .code = SE_ERR_NOASSOC };
            if (!exists(line.program)) return .{ .code = SE_ERR_FNF };
            return spawn(line.program, line.args, dir);
        }
        // else [protocols], %u the address:
        var cb: [400]u8 = undefined;
        const cmd = opener("[protocols]", scheme, &cb) orelse return .{ .code = SE_ERR_NOASSOC };
        const sp = std.mem.indexOfScalar(u8, cmd, ' ') orelse cmd.len;
        prog = findProgram(cmd[0..sp], &pb) orelse return .{ .code = SE_ERR_NOASSOC };
        const rest = std.mem.trim(u8, cmd[sp..], " ");
        args = if (std.mem.indexOf(u8, rest, "%u")) |at|
            std.fmt.bufPrint(&args_buf, "{s}{s}{s}", .{ rest[0..at], file_in, rest[at + 2 ..] }) catch return .{ .code = SE_ERR_FNF }
        else
            std.fmt.bufPrint(&args_buf, "{s}{s}{s}", .{ rest, if (rest.len > 0) " " else "", file_in }) catch return .{ .code = SE_ERR_FNF };
    } else if (exists(file)) {
        const st = zdos.stat(file) catch return .{ .code = SE_ERR_FNF };
        if (st.is_dir) return if (openFolder(file, false)) .{ .code = started } else .{ .code = SE_ERR_NOASSOC };
        if (isProgram(file)) {
            prog = file;
        } else if (zdos.winexec.isBatch(file)) {
            const q = if (std.mem.indexOfScalar(u8, file, ' ') != null) "\"" else "";
            const line = std.fmt.bufPrint(&args_buf, "-c {s}{s}{s} {s}", .{ q, file, q, params }) catch return .{ .code = SE_ERR_FNF };
            return command(line, dir);
        } else {
            const ext = std.fs.path.extension(file);
            // the registry first, an old [open] next;
            // text without either opens as .txt:
            var rb: [600]u8 = undefined;
            var cb: [400]u8 = undefined;
            var known = if (ext.len > 1) zdos.assoc.command(ext[1..], &rb) else null;
            const old = if (known == null and ext.len > 1) opener("[open]", ext[1..], &cb) else null;
            if (known == null and old == null and zdos.assoc.isText(file)) known = zdos.assoc.command("txt", &rb);
            if (known) |reg| {
                const line = zdos.assoc.split(reg, file, &pb, &args_buf) orelse return .{ .code = SE_ERR_NOASSOC };
                if (!exists(line.program)) return .{ .code = SE_ERR_FNF };
                return spawn(line.program, line.args, dir);
            }
            const cmd = old orelse return .{ .code = SE_ERR_NOASSOC };
            const sp = std.mem.indexOfScalar(u8, cmd, ' ') orelse cmd.len;
            prog = findProgram(cmd[0..sp], &pb) orelse return .{ .code = SE_ERR_NOASSOC };
            const rest = std.mem.trim(u8, cmd[sp..], " ");
            args = if (std.mem.indexOf(u8, rest, "%f")) |at|
                std.fmt.bufPrint(&args_buf, "{s}{s}{s}", .{ rest[0..at], file, rest[at + 2 ..] }) catch return .{ .code = SE_ERR_FNF }
            else
                std.fmt.bufPrint(&args_buf, "{s}{s}{s}", .{ rest, if (rest.len > 0) " " else "", file }) catch return .{ .code = SE_ERR_FNF };
        }
    } else {
        // a program's name without its folder or extension; a .EXE
        // as its .APP:
        prog = findProgram(file, &pb) orelse findProgram(file_in, &pb) orelse return .{ .code = SE_ERR_FNF };
        if (zdos.winexec.isBatch(prog)) {
            const line = std.fmt.bufPrint(&args_buf, "-c {s} {s}", .{ prog, params }) catch return .{ .code = SE_ERR_FNF };
            return command(line, dir);
        }
    }
    return spawn(prog, args, dir);
}

// A program started (a text one in a console window), in dir or its
// own folder
fn spawn(prog_in: []const u8, args_in: []const u8, dir: ?[]const u8) Started {
    var prog = prog_in;
    var args = args_in;
    var cwd_buf: [300]u8 = undefined;
    const old = zdos.getCwd(&cwd_buf);
    zdos.setCwd(dir orelse (std.fs.path.dirnameWindows(prog) orelse old)) catch {};
    defer zdos.setCwd(old) catch {};
    var line_buf: [2100]u8 = undefined;
    var con_buf: [40]u8 = undefined;
    // a text program in a console window of its own when there is a
    // desktop (ZWIN); else in this text screen, as it is:
    if (isText(prog) and zdos.display.server() != null) {
        const console = std.fmt.bufPrint(&con_buf, "{c}:\\APPS\\CONSOLE.APP", .{drive()}) catch return .{ .code = SE_ERR_FNF };
        const line = std.fmt.bufPrint(&line_buf, "{s} {s}", .{ prog, args }) catch return .{ .code = SE_ERR_FNF };
        prog = console;
        args = line;
    }
    const id = zdos.system.taskSpawn(prog, args) catch return .{ .code = SE_ERR_ACCESSDENIED };
    return .{ .code = started, .id = id };
}

fn wide8(p: ?[*:0]const u16, buf: []u8) ?[]const u8 {
    return if (p) |q| w.fromWide(q, -1, buf) else null;
}

fn ansi8(p: ?[*:0]const u8) ?[]const u8 {
    return if (p) |q| std.mem.span(q) else null;
}

fn ShellExecuteW(_: HWND, verb: ?[*:0]const u16, file: ?[*:0]const u16, params: ?[*:0]const u16, dir: ?[*:0]const u16, _: i32) callconv(cc) HANDLE {
    var vb: [32]u8 = undefined;
    var fb: [600]u8 = undefined;
    var pb: [1024]u8 = undefined;
    var db: [600]u8 = undefined;
    const f = wide8(file, &fb) orelse return SE_ERR_FNF;
    return execute(wide8(verb, &vb), f, wide8(params, &pb) orelse "", wide8(dir, &db)).code;
}

fn ShellExecuteA(_: HWND, verb: ?[*:0]const u8, file: ?[*:0]const u8, params: ?[*:0]const u8, dir: ?[*:0]const u8, _: i32) callconv(cc) HANDLE {
    const f = ansi8(file) orelse return SE_ERR_FNF;
    return execute(ansi8(verb), f, ansi8(params) orelse "", ansi8(dir)).code;
}

const SEE_MASK_NOCLOSEPROCESS = 0x40;
const SEE_MASK_IDLIST = 0x04;
const SYNCHRONIZE_ALL = 0x1F0FFF;

pub fn ShellExecuteExW(info: ?*s.SHELLEXECUTEINFOW) callconv(cc) BOOL {
    const i = info orelse return 0;
    i.hProcess = 0;
    var vb: [32]u8 = undefined;
    var fb: [600]u8 = undefined;
    var pb: [1024]u8 = undefined;
    var db: [600]u8 = undefined;
    var ib: [600]u8 = undefined;
    const f = (if (i.fMask & SEE_MASK_IDLIST != 0 and i.lpIDList != null) folders.pathOfPidl(i.lpIDList, &ib) else null) orelse wide8(i.lpFile, &fb) orelse {
        i.hInstApp = SE_ERR_FNF;
        lastError(2);
        return 0;
    };
    // "properties" (SEE_MASK_INVOKEIDLIST's verb): the item's box:
    if (wide8(i.lpVerb, &vb)) |v| if (std.ascii.eqlIgnoreCase(v, "properties")) {
        objects.showProperties(i.hwnd, f);
        i.hInstApp = 33;
        return 1;
    };
    const r = execute(wide8(i.lpVerb, &vb), f, wide8(i.lpParameters, &pb) orelse "", wide8(i.lpDirectory, &db));
    i.hInstApp = r.code;
    if (r.code <= 32) {
        lastError(switch (r.code) {
            SE_ERR_NOASSOC => 1155, // ERROR_NO_ASSOCIATION
            SE_ERR_ACCESSDENIED => 5,
            else => 2,
        });
        return 0;
    }
    if (i.fMask & SEE_MASK_NOCLOSEPROCESS != 0) if (r.id) |id| if (K()) |k| {
        i.hProcess = k.OpenProcess(SYNCHRONIZE_ALL, 0, id);
    };
    return 1;
}

// COMMAND LINES: Windows' rules (quotes; backslashes before a quote
// halve, an odd one makes it a quote; "" inside quotes is a quote),
// the first word to its space or closing quote. One LocalAlloc block:
// the pointers, then the strings.
fn CommandLineToArgvW(line: ?[*:0]const u16, count: ?*i32) callconv(cc) ?[*]?[*:0]u16 {
    const k = K() orelse return null;
    const c = count orelse return null;
    var prog: [300]u16 = undefined;
    var src: []const u16 = undefined;
    if (line == null or line.?[0] == 0) {
        var pb: [300]u8 = undefined;
        const n = w.toWide(zdos.programPath(&pb), &prog);
        src = prog[0..n];
    } else src = std.mem.span(line.?);
    // twice: counting, then writing:
    var units: usize = 0;
    var args: usize = 0;
    _ = split(src, null, &units, &args);
    const ptrs = (args + 1) * @sizeOf(usize);
    const block = k.LocalAlloc(0x40, ptrs + (units + args) * 2);
    if (block == 0) return null;
    const out: [*]?[*:0]u16 = @ptrFromInt(block);
    const text: [*]u16 = @ptrFromInt(block + ptrs);
    _ = split(src, .{ .ptrs = out, .text = text }, &units, &args);
    out[args] = null;
    c.* = @intCast(args);
    return out;
}

const Out = struct { ptrs: [*]?[*:0]u16, text: [*]u16 };

fn split(src: []const u16, out: ?Out, units: *usize, args: *usize) void {
    var u: usize = 0;
    var n: usize = 0;
    var i: usize = 0;
    const space = struct {
        fn f(ch: u16) bool {
            return ch == ' ' or ch == '\t';
        }
    }.f;
    // the program's name: no escapes:
    if (src.len > 0) {
        if (out) |o| o.ptrs[n] = @ptrCast(o.text + u);
        if (src[0] == '"') {
            i = 1;
            while (i < src.len and src[i] != '"') : (i += 1) {
                if (out) |o| o.text[u] = src[i];
                u += 1;
            }
            if (i < src.len) i += 1;
        } else {
            while (i < src.len and !space(src[i])) : (i += 1) {
                if (out) |o| o.text[u] = src[i];
                u += 1;
            }
        }
        if (out) |o| o.text[u] = 0;
        u += 1;
        n += 1;
    }
    while (true) {
        while (i < src.len and space(src[i])) i += 1;
        if (i >= src.len) break;
        if (out) |o| o.ptrs[n] = @ptrCast(o.text + u);
        var quoted = false;
        while (i < src.len) {
            const ch = src[i];
            if (ch == '\\') {
                var b: usize = 0;
                while (i < src.len and src[i] == '\\') : (i += 1) b += 1;
                if (i < src.len and src[i] == '"') {
                    const half = b / 2;
                    for (0..half) |_| {
                        if (out) |o| o.text[u] = '\\';
                        u += 1;
                    }
                    if (b % 2 == 1) {
                        if (out) |o| o.text[u] = '"';
                        u += 1;
                        i += 1;
                    }
                } else {
                    for (0..b) |_| {
                        if (out) |o| o.text[u] = '\\';
                        u += 1;
                    }
                }
                continue;
            }
            if (ch == '"') {
                if (quoted and i + 1 < src.len and src[i + 1] == '"') {
                    if (out) |o| o.text[u] = '"';
                    u += 1;
                    i += 2;
                    continue;
                }
                quoted = !quoted;
                i += 1;
                continue;
            }
            if (!quoted and space(ch)) break;
            if (out) |o| o.text[u] = ch;
            u += 1;
            i += 1;
        }
        if (out) |o| o.text[u] = 0;
        u += 1;
        n += 1;
    }
    units.* = u;
    args.* = n;
}

// THE SHELL'S MEMORY: an IMalloc on COM's task memory

const GUID = s.GUID;

const Malloc = extern struct { vtbl: *const MallocVtbl };

const MallocVtbl = extern struct {
    QueryInterface: *const fn (*Malloc, ?*const GUID, ?*?*anyopaque) callconv(cc) HR,
    AddRef: *const fn (*Malloc) callconv(cc) u32,
    Release: *const fn (*Malloc) callconv(cc) u32,
    Alloc: *const fn (*Malloc, usize) callconv(cc) ?*anyopaque,
    Realloc: *const fn (*Malloc, ?*anyopaque, usize) callconv(cc) ?*anyopaque,
    Free: *const fn (*Malloc, ?*anyopaque) callconv(cc) void,
    GetSize: *const fn (*Malloc, ?*anyopaque) callconv(cc) usize,
    DidAlloc: *const fn (*Malloc, ?*anyopaque) callconv(cc) i32,
    HeapMinimize: *const fn (*Malloc) callconv(cc) void,
};

const IID_IUnknown = GUID{ .Data1 = 0, .Data2 = 0, .Data3 = 0, .Data4 = .{ 0xC0, 0, 0, 0, 0, 0, 0, 0x46 } };
const IID_IMalloc = GUID{ .Data1 = 0x00000002, .Data2 = 0, .Data3 = 0, .Data4 = .{ 0xC0, 0, 0, 0, 0, 0, 0, 0x46 } };

const malloc_impl = struct {
    fn query(self: *Malloc, iid: ?*const GUID, out: ?*?*anyopaque) callconv(cc) HR {
        const o = out orelse return E_INVALIDARG;
        const id = iid orelse return E_INVALIDARG;
        if (std.meta.eql(id.*, IID_IUnknown) or std.meta.eql(id.*, IID_IMalloc)) {
            o.* = self;
            return S_OK;
        }
        o.* = null;
        return E_NOINTERFACE;
    }
    fn one(_: *Malloc) callconv(cc) u32 {
        return 1;
    }
    fn alloc(_: *Malloc, n: usize) callconv(cc) ?*anyopaque {
        return (O() orelse return null).CoTaskMemAlloc(n);
    }
    fn realloc(_: *Malloc, p: ?*anyopaque, n: usize) callconv(cc) ?*anyopaque {
        return (O() orelse return null).CoTaskMemRealloc(p, n);
    }
    fn free(_: *Malloc, p: ?*anyopaque) callconv(cc) void {
        (O() orelse return).CoTaskMemFree(p);
    }
    fn size(_: *Malloc, _: ?*anyopaque) callconv(cc) usize {
        // not known: -1, as Windows' "can't tell":
        return std.math.maxInt(usize);
    }
    fn did(_: *Malloc, p: ?*anyopaque) callconv(cc) i32 {
        return if (p == null) -1 else -1;
    }
    fn minimize(_: *Malloc) callconv(cc) void {}
};

const malloc_vtbl: MallocVtbl = .{
    .QueryInterface = malloc_impl.query,
    .AddRef = malloc_impl.one,
    .Release = malloc_impl.one,
    .Alloc = malloc_impl.alloc,
    .Realloc = malloc_impl.realloc,
    .Free = malloc_impl.free,
    .GetSize = malloc_impl.size,
    .DidAlloc = malloc_impl.did,
    .HeapMinimize = malloc_impl.minimize,
};

var the_malloc: Malloc = .{ .vtbl = &malloc_vtbl };

fn SHGetMalloc(out: ?*?*anyopaque) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    o.* = &the_malloc;
    return S_OK;
}


fn SHCreateStdEnumFmtEtc(_: UINT, _: ?*const anyopaque, out: ?*?*anyopaque) callconv(cc) HR {
    if (out) |o| o.* = null;
    return E_NOTIMPL;
}


// NETWORK RESOURCES: no network neighbourhood

const ERROR_NO_NETWORK = 1222;

fn WNetOpenEnumW(_: u32, _: u32, _: u32, _: ?*anyopaque, out: ?*HANDLE) callconv(cc) u32 {
    if (out) |o| o.* = 0;
    return ERROR_NO_NETWORK;
}

fn WNetOpenEnumA(scope: u32, kind: u32, usage: u32, r: ?*anyopaque, out: ?*HANDLE) callconv(cc) u32 {
    return WNetOpenEnumW(scope, kind, usage, r, out);
}

fn WNetEnumResourceW(_: HANDLE, n: ?*u32, _: ?*anyopaque, _: ?*u32) callconv(cc) u32 {
    if (n) |p| p.* = 0;
    return ERROR_NO_NETWORK;
}

fn WNetEnumResourceA(h: HANDLE, n: ?*u32, buf: ?*anyopaque, size: ?*u32) callconv(cc) u32 {
    return WNetEnumResourceW(h, n, buf, size);
}

fn WNetCloseEnum(_: HANDLE) callconv(cc) u32 {
    return 0;
}

fn WNetGetResourceInformationW(_: ?*anyopaque, _: ?*anyopaque, _: ?*u32, system: ?*?[*]u16) callconv(cc) u32 {
    if (system) |p| p.* = null;
    return ERROR_NO_NETWORK;
}

fn WNetGetResourceParentW(_: ?*anyopaque, _: ?*anyopaque, _: ?*u32) callconv(cc) u32 {
    return ERROR_NO_NETWORK;
}

fn WNetAddConnection2W(_: ?*anyopaque, _: ?[*:0]const u16, _: ?[*:0]const u16, _: u32) callconv(cc) u32 {
    return ERROR_NO_NETWORK;
}

fn WNetCancelConnection2W(_: ?[*:0]const u16, _: u32, _: BOOL) callconv(cc) u32 {
    return 2250; // ERROR_NOT_CONNECTED
}

// HTML HELP: no viewer (no window)

fn HtmlHelpW(_: HWND, _: ?[*:0]const u16, _: UINT, _: usize) callconv(cc) HWND {
    return 0;
}

fn HtmlHelpA(_: HWND, _: ?[*:0]const u8, _: UINT, _: usize) callconv(cc) HWND {
    return 0;
}

// THE NOTIFICATION AREA: none on ZDOS's desktop; icons are taken (as
// when Explorer shows them hidden), app bars refused

fn Shell_NotifyIconW(_: u32, data: ?*anyopaque) callconv(cc) w.BOOL {
    return @intFromBool(data != null);
}

fn Shell_NotifyIconA(_: u32, data: ?*anyopaque) callconv(cc) w.BOOL {
    return @intFromBool(data != null);
}

fn SHAppBarMessage(_: u32, _: ?*anyopaque) callconv(cc) usize {
    return 0;
}

// FINDEXECUTABLE: the program that opens file (relative: in dir), by
// its association, or the file itself if it is a program; above 32
// when found, else SE_ERR_NOASSOC (31) or ERROR_FILE_NOT_FOUND (2)
fn findExecutable(file: []const u8, dir: ?[]const u8, out: []u8) struct { code: usize, path: []const u8 } {
    var fb: [600]u8 = undefined;
    const rel = !(file.len > 1 and file[1] == ':') and !(file.len > 0 and (file[0] == '\\' or file[0] == '/'));
    const full = if (rel and dir != null) std.fmt.bufPrint(&fb, "{s}\\{s}", .{ dir.?, file }) catch file else file;
    _ = zdos.stat(full) catch return .{ .code = 2, .path = "" };
    const ext = std.fs.path.extension(full);
    if (std.ascii.eqlIgnoreCase(ext, ".APP") or std.ascii.eqlIgnoreCase(ext, ".EXE")) {
        const n = @min(full.len, out.len);
        @memcpy(out[0..n], full[0..n]);
        return .{ .code = 42, .path = out[0..n] };
    }
    if (ext.len < 2) return .{ .code = 31, .path = "" };
    var rb: [600]u8 = undefined;
    const cmd = zdos.assoc.command(ext[1..], &rb) orelse return .{ .code = 31, .path = "" };
    var ab: [700]u8 = undefined;
    const line = zdos.assoc.split(cmd, full, out, &ab) orelse return .{ .code = 31, .path = "" };
    return .{ .code = 42, .path = line.program };
}

pub fn FindExecutableW(file: ?[*:0]const u16, dir: ?[*:0]const u16, out: ?[*]u16) callconv(cc) HANDLE {
    var fb: [600]u8 = undefined;
    var db: [600]u8 = undefined;
    const f = w.fromWide(file orelse return 2, -1, &fb);
    const d: ?[]const u8 = if (dir) |x| w.fromWide(x, -1, &db) else null;
    var pb: [600]u8 = undefined;
    const r = findExecutable(f, d, &pb);
    if (out) |o| {
        // MAX_PATH units, as the caller's buffer holds:
        const n = w.toWide(r.path, o[0..259]);
        o[n] = 0;
    }
    return r.code;
}

pub fn FindExecutableA(file: ?[*:0]const u8, dir: ?[*:0]const u8, out: ?[*]u8) callconv(cc) HANDLE {
    var pb: [600]u8 = undefined;
    const r = findExecutable(std.mem.span(file orelse return 2), if (dir) |x| std.mem.span(x) else null, &pb);
    if (out) |o| {
        const n = @min(r.path.len, 259);
        @memcpy(o[0..n], r.path[0..n]);
        o[n] = 0;
    }
    return r.code;
}

// exported, except in zig build test (where every library's would
// clash):
comptime {
    if (!@import("builtin").is_test) @export(zdos.named(Api, zdos_library), .{ .name = "zdos_library" });
}
