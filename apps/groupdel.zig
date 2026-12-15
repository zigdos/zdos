// GROUPDEL NAME: removes a group (root only).
const std = @import("std");
const zdos = @import("zdos/zdos.zig");
const users = @import("zdos/users.zig");

comptime {
    _ = zdos;
}

var list: users.List = .{};
var groups: users.Groups = .{};

pub fn main(args: []const u8) u8 {
    var words = std.mem.tokenizeAny(u8, args, " \t");
    const name = words.next() orelse return usage();
    if (words.next() != null) return usage();
    if (!users.isRoot()) {
        zdos.print("GROUPDEL: only root removes groups (SUDO GROUPDEL ...)\n");
        return 1;
    }
    if (std.ascii.eqlIgnoreCase(name, "root") or std.ascii.eqlIgnoreCase(name, users.admins)) {
        zdos.print("GROUPDEL: ROOT and ADMINS stay\n");
        return 1;
    }
    users.load(&list) catch |err| return failed(err);
    users.loadGroups(&groups) catch |err| return failed(err);
    const g = groups.find(name) orelse {
        zdos.printf("GROUPDEL: no group {s}\n", .{name});
        return 1;
    };
    if (list.findUid(g.gid)) |u| {
        zdos.printf("GROUPDEL: {s} is the main group of {s}\n", .{ g.name, u.name });
        return 1;
    }
    var name_buf: [users.max_name]u8 = undefined;
    const real_name = name_buf[0..@min(g.name.len, name_buf.len)];
    @memcpy(real_name, g.name[0..real_name.len]);
    _ = groups.remove(name);
    users.saveGroups(&groups) catch |err| return failed(err);
    zdos.printf("Group {s} removed\n", .{real_name});
    return 0;
}

fn failed(err: zdos.Error) u8 {
    zdos.printf("GROUPDEL: {s}\n", .{zdos.message(err)});
    return 1;
}

fn usage() u8 {
    zdos.print("GROUPDEL NAME\n");
    return 1;
}
