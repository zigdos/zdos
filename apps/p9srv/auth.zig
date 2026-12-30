// The key (wire.zig), from the side of the server
const std = @import("std");
const system = @import("system.zig");
const wire = @import("wire.zig");
const Mac = wire.Mac;
const nonce_bytes = wire.nonce_bytes;
const proof = wire.proof;
pub const proof_bytes = wire.proof_bytes;

pub const Auth = struct {
    nonce: [nonce_bytes]u8,
    name: [256]u8 = undefined, // the folder, as the client wrote it
    name_len: usize,
    answer: ?[Mac.mac_length]u8 = null, // null: not proved yet

    pub fn start(folder: []const u8) error{NameTooLong}!Auth {
        var a: Auth = .{ .nonce = undefined, .name_len = folder.len };
        if (folder.len > a.name.len) return error.NameTooLong;
        @memcpy(a.name[0..folder.len], folder);
        system.random(&a.nonce);
        return a;
    }

    pub fn isFor(a: *const Auth, folder: []const u8) bool {
        return a.answer != null and std.mem.eql(u8, a.name[0..a.name_len], folder);
    }

    // For the client: the number, then the answer
    pub fn text(a: *const Auth) []const u8 {
        return if (a.answer) |*x| x else &a.nonce;
    }

    // The client's number and its proof
    pub fn prove(a: *Auth, key: []const u8, data: *const [proof_bytes]u8) bool {
        const own = data[0..nonce_bytes];
        const name = a.name[0..a.name_len];
        const right = proof(key, "client", &a.nonce, own, name);
        if (!std.crypto.utils.timingSafeEql([Mac.mac_length]u8, right, data[nonce_bytes..].*)) return false;
        a.answer = proof(key, "server", &a.nonce, own, name);
        return true;
    }
};
