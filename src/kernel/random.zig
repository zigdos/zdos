// Random bytes for keys, ports, and IDs. One 32-byte key that
// everything unpredictable is hashed into: the firmware's
// generator (UEFI), the CPU's, the moments of interrupts, and
// what the last run left in \SYSTEM\RANDOM.BIN. Output is the
// key hashed with a counter; then the key is replaced, so that
// it tells nothing of what was given before.
const std = @import("std");
const builtin = @import("builtin");
const platform = @import("../platform.zig");
const arch = @import("../arch.zig");
const fs = @import("fs.zig");
const Sha256 = std.crypto.hash.sha2.Sha256;

const file = "\\SYSTEM\\RANDOM.BIN";
const saved_size = 64;

var key: [32]u8 = @splat(0);
var lock = std.atomic.Value(bool).init(false);
// Moments of interrupts, per core (tasks.zig); lost updates
// do no harm
var moments: [16]u64 = @splat(0);

// An interrupt came on this core
pub inline fn event(core: usize) void {
    const m = &moments[core % moments.len];
    m.* = std.math.rotl(u64, m.*, 11) ^ arch.timestamp();
}

// data unpredictable to others, as far as it is
pub fn add(data: []const u8) void {
    const was = take();
    defer give(was);
    var h = Sha256.init(.{});
    h.update(&key);
    h.update(data);
    stir(&h);
    h.final(&key);
}

pub fn fill(out: []u8) void {
    var done: usize = 0;
    while (done < out.len) { // in steps: interrupts are off meanwhile
        const len = @min(out.len - done, 128);
        step(out[done..][0..len]);
        done += len;
    }
}

fn step(out: []u8) void {
    const was = take();
    defer give(was);
    var h = Sha256.init(.{});
    h.update(&key);
    stir(&h);
    h.final(&key);
    var block: [32]u8 = undefined;
    var n: u64 = 0;
    var done: usize = 0;
    while (done < out.len) : (n += 1) {
        expand(n, &block);
        const len = @min(block.len, out.len - done);
        @memcpy(out[done..][0..len], block[0..len]);
        done += len;
    }
    expand(std.math.maxInt(u64), &block);
    key = block;
}

fn expand(n: u64, out: *[32]u8) void {
    var h = Sha256.init(.{});
    h.update(&key);
    h.update(std.mem.asBytes(&n));
    h.final(out);
}

fn stir(h: *Sha256) void {
    h.update(std.mem.asBytes(&moments));
    for (0..4) |_| {
        const t = arch.timestamp();
        h.update(std.mem.asBytes(&t));
        if (arch.hardwareRandom()) |v| h.update(std.mem.asBytes(&v));
    }
}

// Interrupts off while held: an interrupted holder would keep
// its core's others spinning
fn take() usize {
    const was = if (@hasDecl(platform, "switching")) platform.switching.disable() else 0;
    while (lock.cmpxchgWeak(false, true, .acquire, .monotonic) != null) std.atomic.spinLoopHint();
    return was;
}

fn give(was: usize) void {
    lock.store(false, .release);
    if (@hasDecl(platform, "switching")) platform.switching.restore(was);
}

// At startup: what the last run saved, and at once another for
// the next one, so that none is used twice
pub fn load() void {
    if (platform.firmwareRandom()) |v| add(&v);
    const d = fs.bootDrive() orelse return;
    if (fs.openFile(d, file, .read)) |f| {
        defer fs.close(f);
        var buf: [saved_size]u8 = undefined;
        const n = platform.storage.read(f, &buf) catch 0;
        add(buf[0..n]);
        // Its time is the last start's or end's:
        var path: fs.Path = .{};
        path.set(file);
        var info: platform.EntryInfo = undefined;
        if (fs.entryInfo(d, &path, &info)) platform.wallclock.notBefore(info.modified) else |_| {}
    } else |_| {}
    if (platform.clock.now()) |t| add(std.mem.asBytes(&t));
    save();
}

// At startup and before turning off; not on a drive that can't
// be written
pub fn save() void {
    const d = fs.bootDrive() orelse return;
    if (d.letter < 'C') return; // a floppy
    var buf: [saved_size]u8 = undefined;
    fill(&buf);
    const f = fs.openFile(d, file, .write) catch return;
    _ = platform.storage.write(f, &buf) catch {};
    fs.close(f);
    var path: fs.Path = .{};
    path.set(file);
    fs.setMode(d, &path, 0o600) catch {};
}
