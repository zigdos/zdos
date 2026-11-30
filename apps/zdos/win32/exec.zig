// WINDOWS' COMMANDS AS ZDOS'S (CreateProcess, ShellExecute): cmd.exe
// is COMSPEC (COMMAND; /c LINE its -c, /k its -k), NAME.EXE missing
// is NAME.APP, a .BAT or .CMD file runs in COMMAND; text programs are
// told apart for a console window
const std = @import("std");
const zdos = @import("../zdos.zig");

pub const Command = struct {
    program: []const u8,
    args: []const u8,
    text: bool, // a text program: a console window, if wanted
};

pub const Buffers = struct {
    prog: [600]u8 = undefined,
    args: [2100]u8 = undefined,
    spec: [300]u8 = undefined,
};

fn exists(path: []const u8) bool {
    const st = zdos.stat(path) catch return false;
    return !st.is_dir;
}

fn drive() u8 {
    var buf: [8]u8 = undefined;
    const d = zdos.getVar("SYSTEMDRIVE", &buf) orelse return 'C';
    return if (d.len > 0) d[0] else 'C';
}

// COMSPEC, else \APPS\COMMAND.APP
pub fn comspec(buf: []u8) []const u8 {
    if (zdos.getVar("COMSPEC", buf)) |c| if (c.len > 0) return c;
    return std.fmt.bufPrint(buf, "{c}:\\APPS\\COMMAND.APP", .{drive()}) catch "C:\\APPS\\COMMAND.APP";
}

fn baseName(path: []const u8) []const u8 {
    const at = std.mem.lastIndexOfAny(u8, path, ":\\/") orelse return path;
    return path[at + 1 ..];
}

// cmd, cmd.exe, C:\Windows\System32\cmd.exe ...
pub fn isCmd(name: []const u8) bool {
    const b = baseName(name);
    return std.ascii.eqlIgnoreCase(b, "cmd") or std.ascii.eqlIgnoreCase(b, "cmd.exe");
}

pub fn isBatch(name: []const u8) bool {
    return std.ascii.endsWithIgnoreCase(name, ".BAT") or std.ascii.endsWithIgnoreCase(name, ".CMD");
}

// cmd's switches as COMMAND's: /c LINE -c LINE, /k LINE -k LINE,
// the rest (/s /q /d /a /u /e: /f: /v: /t:) dropped; LINE's outer
// quotes taken off, as /s does
pub fn cmdArgs(args: []const u8, out: []u8) ?[]const u8 {
    var rest = std.mem.trim(u8, args, " \t");
    while (rest.len >= 2 and rest[0] == '/') {
        const c = std.ascii.toLower(rest[1]);
        if (c == 'c' or c == 'k') {
            var line = std.mem.trim(u8, rest[2..], " \t");
            if (line.len >= 2 and line[0] == '"' and line[line.len - 1] == '"') line = line[1 .. line.len - 1];
            return std.fmt.bufPrint(out, "-{c} {s}", .{ c, line }) catch null;
        }
        const end = std.mem.indexOfAny(u8, rest, " \t") orelse rest.len;
        rest = std.mem.trimLeft(u8, rest[end..], " \t");
    }
    return "";
}

// Whether a program is a text one: ZDOS's header flags, or a PE's
// subsystem 3 (console)
pub fn isText(path: []const u8) bool {
    const f = zdos.open(path, .read) catch return false;
    defer f.close();
    var h: [512]u8 = undefined;
    const n = f.read(&h) catch 0;
    if (n >= 64 and h[0] == 'M' and h[1] == 'Z') {
        const pe = std.mem.readInt(u32, h[0x3C..0x40], .little);
        if (pe + 94 > n or !std.mem.eql(u8, h[pe..][0..4], "PE\x00\x00")) return false;
        return std.mem.readInt(u16, h[pe + 92 ..][0..2], .little) == 3;
    }
    if (n < 16) return false;
    const flags: zdos.ProgramFlags = @bitCast(std.mem.readInt(u32, h[12..16], .little));
    return flags.kind == .text;
}

// name with each of exts in dir (or as it is), the first there
fn tryIn(dir: []const u8, name: []const u8, exts: []const []const u8, buf: []u8) ?[]const u8 {
    for (exts) |x| {
        const sep = if (dir.len > 0 and dir[dir.len - 1] != '\\') "\\" else "";
        const p = std.fmt.bufPrint(buf, "{s}{s}{s}{s}", .{ dir, if (dir.len > 0) sep else "", name, x }) catch continue;
        if (exists(p)) return p;
    }
    return null;
}

// A program or batch file by Windows' name: as given, else
// NAME.EXE as NAME.APP; a name without a folder looked for in the
// current one, PATH's, then \APPS; without an extension, .APP, .CMD
// and .BAT tried
pub fn find(name_in: []const u8, buf: []u8) ?[]const u8 {
    const name = std.mem.trim(u8, name_in, "\" ");
    if (name.len == 0) return null;
    const exe = std.ascii.endsWithIgnoreCase(name, ".EXE");
    const stem = if (exe) name[0 .. name.len - 4] else name;
    const has_ext = std.mem.indexOfScalar(u8, baseName(name), '.') != null;
    const exts: []const []const u8 = if (exe) &.{ ".EXE", ".APP" } else if (has_ext) &.{""} else &.{ ".APP", ".CMD", ".BAT" };
    const stem_of = if (exe) stem else name;
    const in_dir = std.mem.indexOfAny(u8, name, ":\\/") != null;
    if (in_dir) return tryIn("", stem_of, exts, buf);
    if (tryIn("", stem_of, exts, buf)) |p| return p;
    var vb: [1024]u8 = undefined;
    if (zdos.getVar("PATH", &vb)) |path| {
        var it = std.mem.tokenizeScalar(u8, path, ';');
        while (it.next()) |d| if (tryIn(std.mem.trim(u8, d, " "), stem_of, exts, buf)) |p| return p;
    }
    var ab: [8]u8 = undefined;
    const apps = std.fmt.bufPrint(&ab, "{c}:\\APPS", .{drive()}) catch return null;
    return tryIn(apps, stem_of, exts, buf);
}

// What to start for a Windows program name and its arguments; null:
// none found (the name passed on as it is)
pub fn translate(name: []const u8, args: []const u8, b: *Buffers) ?Command {
    if (isCmd(name)) {
        const a = cmdArgs(args, &b.args) orelse return null;
        return .{ .program = comspec(&b.spec), .args = a, .text = true };
    }
    const path = find(name, &b.prog) orelse return null;
    if (isBatch(path)) {
        const q = if (std.mem.indexOfScalar(u8, path, ' ') != null) "\"" else "";
        const a = std.fmt.bufPrint(&b.args, "-c {s}{s}{s}{s}{s}", .{ q, path, q, if (args.len > 0) " " else "", args }) catch return null;
        return .{ .program = comspec(&b.spec), .args = a, .text = true };
    }
    return .{ .program = path, .args = args, .text = isText(path) };
}
