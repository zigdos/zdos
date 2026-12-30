// 9P for the window of remote/
const std = @import("std");
const zdos = @import("../zdos/zdos.zig");
const servers = @import("../remote/servers.zig");
const worker = @import("../remote/worker.zig");

pub const name = "P9CLIENT";
pub const config = "P9CLIENT.CFG";
pub const scheme = "9p";
pub const port = 5640;
pub const has_user = false;
pub const key_label = "Key";
pub const key_is_file = false;
pub const key_folder = "";
pub const piece = proto.piece;
pub const send_piece = proto.piece;
pub const proto = @import("client.zig");

pub fn open(sv: *const servers.Server) anyerror!*proto.Client {
    var key_buf: [256]u8 = undefined;
    defer std.crypto.secureZero(u8, &key_buf);
    var key = sv.key.get();
    while (true) {
        return proto.Client.open(zdos.allocator, sv.host.get(), sv.port, key) catch |err| {
            const title = switch (err) {
                error.NeedsKey => "Key",
                error.WrongKey => "Key (again)",
                else => return err,
            };
            var tb: [400]u8 = undefined;
            const text = std.fmt.bufPrint(&tb, "The key of {s}:", .{sv.host.get()}) catch "";
            key = worker.askSecret(title, text, false, &key_buf) orelse return error.Canceled;
            continue;
        };
    }
}

pub const why = proto.errorText;
