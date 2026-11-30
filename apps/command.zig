// COMMAND.APP: the ZDOS command interpreter; sources in apps/command/.
const std = @import("std");
const zdos = @import("zdos/zdos.zig");
const sys = @import("zdos/system.zig");
const shell = @import("command/shell.zig");
const batch = @import("command/batch.zig");
const vars = @import("command/vars.zig");
const term = @import("command/term.zig");

comptime {
    _ = zdos;
}

pub const zdos_file_version = [4]u8{ 0, 3, 0, 0 };

pub fn main(args: []const u8) u8 {
    // Ctrl+C stops commands and batch files, not the interpreter:
    sys.catchCtrlC(true);
    term.clearBreak();

    var permanent = false;
    var login = false;
    var autoexec = true;
    var rest = std.mem.trim(u8, args, " \t");
    while (rest.len >= 2 and rest[0] == '-') {
        const end = std.mem.indexOfAny(u8, rest, " \t") orelse rest.len;
        const word = rest[0..end];
        const is = std.ascii.eqlIgnoreCase;
        if (is(word, "-c")) {
            batch.runPromptLine(unquoted(std.mem.trim(u8, rest[end..], " \t")));
            return shell.exitCode() orelse vars.errorlevel;
        } else if (is(word, "-k")) {
            // the line, then the prompt (cmd's /k):
            batch.runPromptLine(unquoted(std.mem.trim(u8, rest[end..], " \t")));
            if (shell.exitCode()) |code| return code;
            return shell.interactive(.secondary, false);
        } else if (is(word, "-p")) {
            permanent = true;
        } else if (is(word, "-l")) {
            login = true;
        } else if (is(word, "-a")) {
            // AUTOEXEC.CMD alone (LOGIN.APP, at startup, as root):
            batch.runAutoexec();
            return vars.errorlevel;
        } else if (is(word, "-d")) {
            autoexec = false;
        } else {
            zdos.print("Invalid switch - ");
            zdos.print(word);
            zdos.print("\nCOMMAND [-p | -l] [-d] [-c line | -k line] [-a]\n");
            return 1;
        }
        rest = std.mem.trim(u8, rest[end..], " \t");
    }
    return shell.interactive(if (permanent) .permanent else if (login) .login else .secondary, autoexec);
}

// A line that is one quoted word (as the C library passes -c's
// argument): unquoted by its rule (2n backslashes and a quote: n and
// the word's end; 2n+1: n and a quote); else the line as it is
var line_buf: [4096]u8 = undefined;

fn unquoted(line: []const u8) []const u8 {
    if (line.len < 2 or line[0] != '"') return line;
    var n: usize = 0;
    var i: usize = 1;
    while (i < line.len) {
        var k: usize = 0;
        while (i + k < line.len and line[i + k] == '\\') k += 1;
        if (i + k < line.len and line[i + k] == '"') {
            if (n + k / 2 + 1 > line_buf.len) return line;
            @memset(line_buf[n .. n + k / 2], '\\');
            n += k / 2;
            i += k;
            if (k % 2 == 0) {
                // its end: the whole line, or not one word:
                return if (i + 1 == line.len) line_buf[0..n] else line;
            }
            line_buf[n] = '"';
            n += 1;
            i += 1;
            continue;
        }
        if (n + k + 1 > line_buf.len) return line;
        @memset(line_buf[n .. n + k], '\\');
        n += k;
        i += k;
        if (i < line.len) {
            line_buf[n] = line[i];
            n += 1;
            i += 1;
        }
    }
    return line;
}
