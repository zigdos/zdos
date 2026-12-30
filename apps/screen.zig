// SCREEN [WxH]: lists the screen modes, or switches to one
const std = @import("std");
const zdos = @import("zdos/zdos.zig");
const gfx = @import("zdos/gfx.zig");

comptime {
    _ = zdos;
}

pub const zdos_file_version = [4]u8{ 0, 2, 0, 0 };

const columns = 4;

pub fn main(args: []const u8) u8 {
    const size = std.mem.trim(u8, args, " ");
    if (size.len > 0) return change(size);
    var buf: [64]gfx.ScreenSize = undefined;
    const modes = gfx.modes(&buf);
    if (modes.len == 0) {
        zdos.print("No screen modes known (no graphics)\n");
        return 1;
    }
    const now = gfx.screen() catch null;
    zdos.print("Screen modes (for RESOLUTION in SYSTEM.CFG); [res] is current\n");
    if (gfx.canSetMode()) zdos.print("SCREEN WxH switches at once\n");
    // Down the columns, smallest first:
    const rows = (modes.len + columns - 1) / columns;
    for (0..rows) |r| {
        for (0..columns) |c| {
            const i = c * rows + r;
            if (i >= modes.len) break;
            const m = modes[i];
            const current = if (now) |s| s.width == m.width and s.height == m.height else false;
            // " WxH " or "[WxH]", so the sizes stay in line:
            var text: [24]u8 = undefined;
            const open: u8 = if (current) '[' else ' ';
            const close: u8 = if (current) ']' else ' ';
            const cell = std.fmt.bufPrint(&text, "{c}{d}x{d}{c}", .{ open, m.width, m.height, close }) catch "?";
            if (c > 0) zdos.print("   ");
            zdos.printf("{s: <11}", .{cell});
        }
        zdos.print("\n");
    }
    return 0;
}

fn change(size: []const u8) u8 {
    const x = std.mem.indexOfAny(u8, size, "xX") orelse return usage();
    const w = std.fmt.parseInt(u32, size[0..x], 10) catch return usage();
    const h = std.fmt.parseInt(u32, size[x + 1 ..], 10) catch return usage();
    if (w == 0 or h == 0) return usage();
    var buf: [64]gfx.ScreenSize = undefined;
    for (gfx.modes(&buf)) |m| {
        if (m.width == w and m.height == h) break;
    } else {
        zdos.printf("No mode {d}x{d}; SCREEN lists them\n", .{ w, h });
        return 1;
    }
    if (!gfx.canSetMode()) {
        zdos.printf("Only the firmware switches this screen: set RESOLUTION={d}x{d} in SYSTEM.CFG and restart\n", .{ w, h });
        return 1;
    }
    gfx.setMode(w, h) catch |err| {
        zdos.printf("{d}x{d}: {s}\n", .{ w, h, zdos.message(err) });
        return 1;
    };
    return 0;
}

fn usage() u8 {
    zdos.print("SCREEN [WxH]\n");
    return 1;
}
