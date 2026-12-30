// 9P2000.L messages for P9SRV and P9.SYS, little-endian: size, type,
// tag, then the fields of each
const std = @import("std");

pub const Op = struct {
    pub const error_ = 6;
    pub const statfs = 8;
    pub const lopen = 12;
    pub const lcreate = 14;
    pub const readlink = 22;
    pub const getattr = 24;
    pub const setattr = 26;
    pub const readdir = 40;
    pub const fsync = 50;
    pub const mkdir = 72;
    pub const renameat = 74;
    pub const unlinkat = 76;
    pub const version = 100;
    pub const auth = 102;
    pub const attach = 104;
    pub const flush = 108;
    pub const walk = 110;
    pub const read = 116;
    pub const write = 118;
    pub const clunk = 120;
    pub const remove = 122;
    // Only with zdos_version, where names may be paths:
    pub const look = 200; // fid path: attributes
    pub const list = 202; // fid offset count: entries with attributes
    pub const open = 204; // fid newfid flags mode path: attributes
    pub const shares = 206; // afid: count, (name, writable)...
};

pub const std_version = "9P2000.L";
pub const zdos_version = "9P2000.L.zdos";

pub const no_fid = 0xFFFF_FFFF;
pub const no_tag = 0xFFFF;
pub const head_bytes = 7;
// Header of read and write messages
pub const io_bytes = 24;

pub const Qid = struct { type: u8, version: u32, path: u64 };
pub const qid_dir = 0x80;
pub const qid_auth = 0x08;
pub const qid_link = 0x02;

// Linux values on every system
pub const Flag = struct {
    pub const access = 3;
    pub const write_only = 1;
    pub const read_write = 2;
    pub const create = 0o100;
    pub const exclusive = 0o200;
    pub const truncate = 0o1000;
    pub const append = 0o2000;
    pub const remove_dir = 0x200;
    pub const remove_any = 0x400; // zdos_version
};

pub const Set = struct {
    pub const mode = 1;
    pub const uid = 2;
    pub const gid = 4;
    pub const size = 8;
    pub const atime = 16;
    pub const mtime = 32;
    pub const ctime = 64;
    pub const atime_given = 128;
    pub const mtime_given = 256;
};

pub const Reader = struct {
    data: []const u8,
    at: usize = 0,

    pub fn int(r: *Reader, comptime T: type) error{Malformed}!T {
        const b = try r.bytes(@sizeOf(T));
        return std.mem.readInt(T, b[0..@sizeOf(T)], .little);
    }

    pub fn bytes(r: *Reader, n: usize) error{Malformed}![]const u8 {
        if (n > r.data.len - r.at) return error.Malformed;
        defer r.at += n;
        return r.data[r.at..][0..n];
    }

    pub fn text(r: *Reader) error{Malformed}![]const u8 {
        return r.bytes(try r.int(u16));
    }
};

pub const Writer = struct {
    buf: []u8,
    at: usize = 0,

    pub fn int(w: *Writer, comptime T: type, v: T) void {
        std.mem.writeInt(T, w.buf[w.at..][0..@sizeOf(T)], v, .little);
        w.at += @sizeOf(T);
    }

    pub fn text(w: *Writer, s: []const u8) void {
        w.int(u16, @intCast(s.len));
        w.bytes(s);
    }

    pub fn bytes(w: *Writer, s: []const u8) void {
        @memcpy(w.buf[w.at..][0..s.len], s);
        w.at += s.len;
    }

    pub fn qid(w: *Writer, q: Qid) void {
        w.int(u8, q.type);
        w.int(u32, q.version);
        w.int(u64, q.path);
    }

    pub fn room(w: *const Writer) usize {
        return w.buf.len - w.at;
    }
};

// THE KEY
pub const least_key = 8; // characters, for servers
// Both sides prove they have it without sending it: HMAC-SHA256
// over a random number of each and the folder

pub const Mac = std.crypto.auth.hmac.sha2.HmacSha256;
pub const nonce_bytes = 32;
pub const proof_bytes = nonce_bytes + Mac.mac_length;

pub fn proof(key: []const u8, side: []const u8, server: []const u8, client: []const u8, name: []const u8) [Mac.mac_length]u8 {
    var out: [Mac.mac_length]u8 = undefined;
    var m = Mac.init(key);
    for ([_][]const u8{ side, server, client, name }) |x| m.update(x);
    m.final(&out);
    return out;
}

// P9.KEY: a line with this computer's key, which also opens
// others with the same one, and HOST=KEY lines. host "": its own
pub fn keyFor(text: []const u8, host: []const u8) []const u8 {
    var own: []const u8 = "";
    var it = std.mem.tokenizeAny(u8, text, "\r\n");
    while (it.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t");
        if (line.len == 0) continue;
        const of = keyHost(line);
        if (of.len == 0) {
            if (own.len == 0) own = line;
        } else if (std.ascii.eqlIgnoreCase(of, host)) return line[of.len + 1 ..];
    }
    return own;
}

// Before the '=' of HOST=KEY; not the '=' a key ends with
pub fn keyHost(line: []const u8) []const u8 {
    const eq = std.mem.indexOfScalar(u8, line, '=') orelse return "";
    return if (std.mem.trim(u8, line[eq..], "=").len > 0) line[0..eq] else "";
}

test keyFor {
    const text = "own key==\r\n\n nas=other\n10.0.0.2=third=\n";
    try std.testing.expectEqualStrings("own key==", keyFor(text, ""));
    try std.testing.expectEqualStrings("own key==", keyFor(text, "x"));
    try std.testing.expectEqualStrings("other", keyFor(text, "NAS"));
    try std.testing.expectEqualStrings("third=", keyFor(text, "10.0.0.2"));
    try std.testing.expectEqualStrings("", keyFor("a=b", ""));
}
