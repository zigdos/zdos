// GROUPADD [NAME [-g GID]]: adds a group (root only).
// Without a name: lists the groups.
const std = @import("std");
const zdos = @import("zdos/zdos.zig");
const users = @import("zdos/users.zig");

comptime {
    _ = zdos;
}

var list: users.List = .{};
var groups: users.Groups = .{};

pub fn main(args: []const u8) u8 {
    users.load(&list) catch |err| return failed(err);
    users.loadGroups(&groups) catch |err| return failed(err);
    var words = std.mem.tokenizeAny(u8, args, " \t");
    const name = words.next() orelse {
        zdos.print("GROUP      GID  MEMBERS\n");
        for (groups.groups[0..groups.count]) |g| {
            zdos.printf("{s:<9} {d:>4}  {s}\n", .{ g.name, g.gid, g.members });
        }
        return 0;
    };
    var gid: ?u32 = null;
    while (words.next()) |sw| {
        if (!std.ascii.eqlIgnoreCase(sw, "-g")) return usage();
        const text = words.next() orelse return usage();
        gid = users.List.parseUid(text) orelse {
            zdos.printf("GROUPADD: {s} is no group number (1 and up; 0 is root)\n", .{text});
            return 1;
        };
    }
    if (!users.isRoot()) {
        zdos.print("GROUPADD: only root adds groups (SUDO GROUPADD ...)\n");
        return 1;
    }
    if (!users.validName(name)) {
        zdos.print("GROUPADD: a name is letters, digits, _ . - (up to 32), starting with a letter or _\n");
        return 1;
    }
    if (groups.find(name) != null) {
        zdos.printf("GROUPADD: {s} exists (USERMOD -g sets members)\n", .{name});
        return 1;
    }
    // User and group names differ:
    if (list.find(name)) |u| {
        zdos.printf("GROUPADD: {s} is a user name\n", .{u.name});
        return 1;
    }
    const n = gid orelse groups.nextGid(&list);
    if (groups.findGid(n)) |other| {
        zdos.printf("GROUPADD: group {s} has {d}\n", .{ other.name, n });
        return 1;
    }
    if (list.findUid(n)) |u| {
        zdos.printf("GROUPADD: {d} is the user number of {s}\n", .{ n, u.name });
        return 1;
    }
    if (!groups.add(name, n)) {
        zdos.print("GROUPADD: too many groups\n");
        return 1;
    }
    users.saveGroups(&groups) catch |err| return failed(err);
    zdos.printf("Group {s} added (gid {d})\n", .{ name, n });
    return 0;
}

fn failed(err: zdos.Error) u8 {
    zdos.printf("GROUPADD: {s}\n", .{zdos.message(err)});
    return 1;
}

fn usage() u8 {
    zdos.print("GROUPADD [NAME [-g GID]]\n");
    return 1;
}
