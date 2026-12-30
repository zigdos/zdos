// Files of a shared folder. Paths are relative to it, with '/'
// between names, "" the folder itself; links aren't followed.
const std = @import("std");
const wire = @import("wire.zig");

const system = @import("system.zig");
pub const Root = system.Root;
pub const File = system.File;
pub const List = system.List;

pub const Error = error{
    NotFound,
    NoParent, // the folder of the name
    Exists,
    Denied,
    ReadOnly,
    Full,
    NotDir,
    IsDir,
    NotEmpty,
    Invalid,
    NameTooLong,
    TooManyOpen,
    OutOfMemory,
    NotSupported,
    Busy,
    OtherDisk,
    IsLink,
    TooBig,
    Io,
};

pub fn number(err: Error) u32 {
    return switch (err) {
        error.Denied => 13,
        error.NotFound, error.NoParent => 2,
        error.Io => 5,
        error.OutOfMemory => 12,
        error.Busy => 16,
        error.Exists => 17,
        error.OtherDisk => 18,
        error.NotDir => 20,
        error.IsDir => 21,
        error.Invalid => 22,
        error.TooManyOpen => 24,
        error.TooBig => 27,
        error.Full => 28,
        error.ReadOnly => 30,
        error.NameTooLong => 36,
        error.NotEmpty => 39,
        error.IsLink => 40,
        error.NotSupported => 95,
    };
}

pub const Kind = enum { file, dir, link, other };

pub const Time = struct { sec: i64 = 0, nsec: u32 = 0 };

pub const Owner = struct { uid: u32 = 0, gid: u32 = 0 };

pub const Attr = struct {
    kind: Kind,
    id: u64,
    mode: u32, // type and permissions as on Unix
    uid: u32 = 0,
    gid: u32 = 0,
    links: u64 = 1,
    size: u64,
    blocks: u64, // of 512 bytes
    accessed: Time,
    modified: Time,
    changed: Time,
    created: Time,

    pub fn qid(a: *const Attr) wire.Qid {
        const m: u64 = @bitCast(a.modified.sec);
        return .{
            .type = switch (a.kind) {
                .dir => wire.qid_dir,
                .link => wire.qid_link,
                else => 0,
            },
            .version = @truncate(m ^ (m >> 32) ^ a.modified.nsec ^ (a.size << 7)),
            .path = a.id,
        };
    }
};

pub const Change = struct {
    mode: ?u32 = null,
    size: ?u64 = null,
    accessed: ?When = null,
    modified: ?When = null,

    pub const When = union(enum) { now, at: Time };
};

pub const Space = struct { block: u32, blocks: u64, free: u64, available: u64, files: u64 = 0, files_free: u64 = 0 };

pub const How = struct {
    read: bool = true,
    write: bool = false,
    append: bool = false,
    truncate: bool = false,
    create: bool = false,
    exclusive: bool = false,
    mode: u32 = 0o644,
};

// The folder and the name in it
pub fn split(path: []const u8) [2][]const u8 {
    const at = std.mem.lastIndexOfScalar(u8, path, '/') orelse return .{ "", path };
    return .{ path[0..at], path[at + 1 ..] };
}

pub fn validName(name: []const u8) bool {
    if (name.len == 0 or name.len > 255) return false;
    if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) return false;
    if (std.mem.indexOfAny(u8, name, "/\x00") != null) return false;
    return system.validName(name);
}
