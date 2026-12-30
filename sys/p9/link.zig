// A server over TCP, named by DRIVES= ([M=]HOST[:PORT][/FOLDER])
const std = @import("std");
const drv = @import("drv");
const wire = @import("wire");
const Mac = wire.Mac;
const nonce_bytes = wire.nonce_bytes;
const proof_bytes = wire.proof_bytes;
const proof = wire.proof;

const default_port = 5640;
const connect_ms = 3_000;
const answer_ms = 15_000;
const start_ms = 5_000; // the same, before it has let us in
const pause_ms = 2_000; // after a server that kept us waiting

pub const Error = error{Lost};

pub const Link = struct {
    host: [64]u8 = undefined,
    host_len: usize = 0,
    port: u16 = default_port,
    folder: [64]u8 = undefined,
    folder_len: usize = 0,
    handle: ?*anyopaque = null,
    failed_at: ?u64 = null,
    connections: u32 = 0, // fids are of one of them
    owed: u32 = 0, // answers nobody waits for
    patience: u32 = start_ms,

    pub fn parse(text: []const u8) ?Link {
        var l: Link = .{};
        const slash = std.mem.indexOfScalar(u8, text, '/') orelse text.len;
        const colon = std.mem.indexOfScalar(u8, text[0..slash], ':') orelse slash;
        const host = text[0..colon];
        const folder = if (slash < text.len) text[slash + 1 ..] else "";
        if (host.len == 0 or host.len > l.host.len or folder.len > l.folder.len) return null;
        if (colon < slash) l.port = std.fmt.parseInt(u16, text[colon + 1 .. slash], 10) catch return null;
        @memcpy(l.host[0..host.len], host);
        l.host_len = host.len;
        @memcpy(l.folder[0..folder.len], folder);
        l.folder_len = folder.len;
        return l;
    }

    pub fn same(l: *const Link, o: *const Link) bool {
        return l.port == o.port and std.ascii.eqlIgnoreCase(l.host[0..l.host_len], o.host[0..o.host_len]) and std.mem.eql(u8, l.folderName(), o.folderName());
    }

    pub fn folderName(l: *const Link) []const u8 {
        return l.folder[0..l.folder_len];
    }

    pub fn label(l: *const Link) []const u8 {
        return if (l.folder_len > 0) l.folderName() else l.host[0..l.host_len];
    }

    // Still connected, as far as this end knows
    pub fn alive(l: *Link, api: *const drv.Api) bool {
        const h = l.handle orelse return false;
        if (l.owed > 0) return true; // read with the next answer
        var b: [1]u8 = undefined;
        // Nothing can have come but the end:
        if (api.tcp_receive(h, &b, 1, 0) == 0) return true;
        l.close(api);
        return false;
    }

    pub fn open(l: *Link, api: *const drv.Api) Error!void {
        if (l.failed_at) |t| if (api.millis() -% t < pause_ms) return error.Lost;
        const from = api.millis();
        l.handle = api.tcp_open(&l.host, l.host_len, l.port, connect_ms) orelse {
            if (api.millis() -% from > connect_ms / 2) l.failed_at = api.millis();
            return error.Lost;
        };
        l.failed_at = null;
        l.patience = start_ms;
        l.connections +%= 1;
        l.owed = 0;
    }

    pub fn ready(l: *Link) void {
        l.patience = answer_ms;
    }

    pub fn close(l: *Link, api: *const drv.Api) void {
        api.tcp_close(l.handle orelse return);
        l.handle = null;
    }

    pub fn lost(l: *Link, api: *const drv.Api) Error {
        l.close(api);
        return error.Lost;
    }

    fn silent(l: *Link, api: *const drv.Api) Error {
        l.failed_at = api.millis();
        return l.lost(api);
    }

    pub fn send(l: *Link, api: *const drv.Api, data: []const u8) Error!void {
        const h = l.handle orelse return error.Lost;
        const from = api.millis();
        if (api.tcp_send(h, data.ptr, data.len, l.patience)) return;
        return if (api.millis() -% from < l.patience) l.lost(api) else l.silent(api);
    }

    pub fn receive(l: *Link, api: *const drv.Api, buf: []u8) Error!void {
        const h = l.handle orelse return error.Lost;
        var got: usize = 0;
        while (got < buf.len) {
            const n = api.tcp_receive(h, buf[got..].ptr, buf.len - got, l.patience);
            if (n == 0) return l.silent(api);
            if (n < 0) return l.lost(api);
            got += @intCast(n);
        }
    }
};

// THE KEY

pub const Proof = struct {
    out: [proof_bytes]u8, // for the server
    expected: [Mac.mac_length]u8, // from it

    pub fn make(key: []const u8, folder: []const u8, nonce: *const [nonce_bytes]u8, unique: []const u8) Proof {
        var p: Proof = undefined;
        var own: [Mac.mac_length]u8 = undefined;
        Mac.create(&own, unique, key);
        p.out[0..nonce_bytes].* = own;
        p.out[nonce_bytes..].* = proof(key, "client", nonce, &own, folder);
        p.expected = proof(key, "server", nonce, &own, folder);
        return p;
    }
};
