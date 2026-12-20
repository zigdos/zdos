// The firmware's random generator (EFI_RNG_PROTOCOL), asked
// once while the firmware runs: for kernel/random.zig
const std = @import("std");
const uefi = std.os.uefi;

var bytes: ?[32]u8 = null;

pub fn capture() void {
    const bs = uefi.system_table.boot_services orelse return;
    var ptr: ?*anyopaque = null;
    if (bs.locateProtocol(&uefi.protocol.Rng.guid, null, &ptr) != .success) return;
    const rng: *const uefi.protocol.Rng = @ptrCast(@alignCast(ptr orelse return));
    var b: [32]u8 = undefined;
    if (rng.getRNG(null, b.len, &b) == .success) bytes = b;
}

pub fn get() ?[32]u8 {
    defer bytes = null;
    return bytes;
}
