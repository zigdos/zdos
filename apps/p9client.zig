// P9CLIENT [9p://HOST[:PORT]/SHARE/FOLDER]: the folders of 9P
// servers in a window
const std = @import("std");
const zdos = @import("zdos/zdos.zig");
const remote = @import("remote/app.zig");

comptime {
    _ = zdos;
}

pub const zdos_file_version = [4]u8{ 0, 1, 0, 0 };

pub const zdos_program_flags = zdos.ProgramFlags{ .kind = .gui, .dpi = .aware };
pub const zdos_api_version: u32 = 2;

pub const link = @import("p9client/link.zig");

pub fn main(args: []const u8) u8 {
    remote.run(std.mem.trim(u8, args, " \"\r\n")) catch |err| {
        zdos.printf("P9CLIENT: {s}\n", .{@errorName(err)});
        return 1;
    };
    return 0;
}
