// SFTP [sftp://[USER@]HOST[:PORT]/FOLDER]: the folders of SSH
// servers in a window
const std = @import("std");
const zdos = @import("zdos/zdos.zig");
const remote = @import("remote/app.zig");
const servers = @import("remote/servers.zig");
const session = @import("sftp/session.zig");

comptime {
    _ = zdos;
}

pub const zdos_file_version = [4]u8{ 0, 7, 0, 0 };

pub const zdos_program_flags = zdos.ProgramFlags{ .kind = .gui, .dpi = .aware };
pub const zdos_api_version: u32 = 2;

pub const std_options: std.Options = .{
    .cryptoRandomSeed = zdos.randomBytes,
    .crypto_always_getrandom = true,
};

// What remote/ asks of a protocol
pub const link = struct {
    pub const name = "SFTP";
    pub const config = "SFTP.CFG";
    pub const scheme = "sftp";
    pub const port = 22;
    pub const has_user = true;
    pub const key_label = "Key file";
    pub const key_is_file = true;
    pub const key_folder = ".SSH";
    pub const piece = 32768;
    pub const send_piece = 32000; // with its header, one channel packet
    pub const proto = @import("sftp/proto.zig");

    pub fn open(sv: *const servers.Server) anyerror!*proto.Client {
        var user_buf: [64]u8 = undefined;
        const user = if (sv.user.len > 0) sv.user.get() else zdos.getVar("USER", &user_buf) orelse "root";
        session.why_len = 0;
        const s = try session.open(.{ .host = sv.host.get(), .port = sv.port, .user = user, .key = sv.key.get() });
        errdefer {
            s.close();
            s.deinit();
        }
        const c = try zdos.allocator.create(proto.Client);
        errdefer zdos.allocator.destroy(c);
        c.* = .{ .s = s };
        try c.start();
        return c;
    }

    // Why it didn't open
    pub fn why(err: anyerror) []const u8 {
        if (session.why_len > 0) return session.why[0..session.why_len];
        // a new host key turned down: nothing more to say:
        if (err == error.HostKeyRejected) return "Canceled";
        return proto.errorText(err);
    }
};

pub fn main(args: []const u8) u8 {
    remote.run(std.mem.trim(u8, args, " \"\r\n")) catch |err| {
        zdos.printf("SFTP: {s}\n", .{@errorName(err)});
        return 1;
    };
    return 0;
}
