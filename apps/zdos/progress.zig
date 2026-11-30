// PROGRESS LINES (-P) of ZIP and TAR, for a program driving them, on
// the standard output, one a line:
//   T BYTES FILES   the work's total, before it starts
//   F NAME          the file in hand
//   B BYTES         done so far (every 64 KiB, and at each file's end)
//   E TEXT          what failed (the program then ends with 1)
const zdos = @import("zdos.zig");

pub var on = false;
var done: u64 = 0;
var told: u64 = 0;

pub fn total(bytes: u64, files: u64) void {
    if (on) zdos.printf("T {d} {d}\n", .{ bytes, files });
}

pub fn file(name: []const u8) void {
    if (on) zdos.printf("F {s}\n", .{name});
}

pub fn add(n: usize) void {
    done += n;
    if (on and done - told >= 64 * 1024) flush();
}

// A file's end: the count as it is
pub fn flush() void {
    if (!on or told == done) return;
    told = done;
    zdos.printf("B {d}\n", .{done});
}

pub fn fail(comptime fmt: []const u8, args: anytype) void {
    if (!on) return;
    zdos.print("E ");
    zdos.printf(fmt, args);
    zdos.print("\n");
}
