// What the protocols have in common
pub const Flag = struct {
    pub const read: u32 = 0x1;
    pub const write: u32 = 0x2;
    pub const creat: u32 = 0x8;
    pub const trunc: u32 = 0x10;
    pub const excl: u32 = 0x20;
};

// S_IFMT
pub const Mode = struct {
    pub const kind: u32 = 0o170000;
    pub const dir: u32 = 0o040000;
    pub const link: u32 = 0o120000;
    pub const file: u32 = 0o100000;
};

pub const Attrs = struct {
    size: ?u64 = null,
    uid: ?u32 = null,
    gid: ?u32 = null,
    mode: ?u32 = null,
    atime: ?u32 = null,
    mtime: ?u32 = null,

    pub fn isDir(x: Attrs) bool {
        return if (x.mode) |m| m & Mode.kind == Mode.dir else false;
    }

    pub fn isLink(x: Attrs) bool {
        return if (x.mode) |m| m & Mode.kind == Mode.link else false;
    }
};

// The reply to a read or write sent ahead
pub const Reply = struct {
    id: u32,
    status: ?u32 = null, // null: data
    data: []const u8 = "", // valid until the next reply
};
