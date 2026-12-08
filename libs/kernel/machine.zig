// THE MACHINE: processors as Windows groups them (one group, one
// NUMA node, one package; each ZDOS core a processor core; the caches
// from CPUID), the system's times and clock, power (no battery; no
// sleep to keep off), the console's session.
const std = @import("std");
const builtin = @import("builtin");
const zdos = @import("zdos");
const kern = @import("../kernel.zig");
const clock = @import("clock.zig");
const threads = @import("threads.zig");
const sync = @import("sync.zig");
const k = zdos.kernel_api;
const cc = kern.cc;
const E = kern.E;
const HANDLE = kern.HANDLE;
const BOOL = kern.BOOL;
const DWORD = kern.DWORD;
const WORD = u16;
const FILETIME = k.FILETIME;

const x86 = builtin.cpu.arch == .x86 or builtin.cpu.arch == .x86_64;
const ptr = @sizeOf(usize);

// THE PROCESSORS

fn cores() u32 {
    return @min(@max(1, kern.api().cores.count()), @bitSizeOf(usize));
}

fn allMask() usize {
    const n = cores();
    return if (n >= @bitSizeOf(usize)) std.math.maxInt(usize) else (@as(usize, 1) << @intCast(n)) - 1;
}

const Cache = struct { level: u8, ways: u8, line: u16, size: u32, kind: u32, share: u32 };

fn cpuid(leaf: u32, sub: u32) [4]u32 {
    var a: u32 = undefined;
    var b: u32 = undefined;
    var c: u32 = undefined;
    var d: u32 = undefined;
    asm volatile ("cpuid"
        : [a] "={eax}" (a),
          [b] "={ebx}" (b),
          [c] "={ecx}" (c),
          [d] "={edx}" (d),
        : [l] "{eax}" (leaf),
          [s] "{ecx}" (sub),
    );
    return .{ a, b, c, d };
}

// The caches CPUID tells (Intel's leaf 4, AMD's 0x8000001D: one
// format), at most 8
fn caches(out: *[8]Cache) usize {
    if (!x86) return 0;
    const vendor = cpuid(0, 0);
    const amd = vendor[1] == 0x68747541; // "Auth"
    const leaf: u32 = if (amd) 0x8000001D else 4;
    if (amd and cpuid(0x80000000, 0)[0] < leaf) return 0;
    if (!amd and vendor[0] < 4) return 0;
    var n: usize = 0;
    var i: u32 = 0;
    while (i < 16 and n < out.len) : (i += 1) {
        const r = cpuid(leaf, i);
        const kind = r[0] & 0x1F;
        if (kind == 0) break;
        const ways = (r[1] >> 22) + 1;
        const parts = ((r[1] >> 12) & 0x3FF) + 1;
        const line = (r[1] & 0xFFF) + 1;
        const sets = r[2] + 1;
        out[n] = .{
            .level = @intCast((r[0] >> 5) & 7),
            .ways = if (r[0] & (1 << 9) != 0) 0xFF else @intCast(@min(ways, 0xFE)),
            .line = @intCast(line),
            .size = ways * parts * line * sets,
            // CacheUnified 0, Instruction 1, Data 2:
            .kind = switch (kind) {
                1 => 2,
                2 => 1,
                else => 0,
            },
            .share = ((r[0] >> 14) & 0xFFF) + 1,
        };
        n += 1;
    }
    return n;
}

// A cache's cores from core c: those sharing it (by its count)
fn shareMask(share: u32, c: u32) usize {
    const n = cores();
    const s = @max(1, @min(share, n));
    const first = c / s * s;
    var m: usize = 0;
    var i = first;
    while (i < first + s and i < n) : (i += 1) m |= @as(usize, 1) << @intCast(i);
    return m;
}

// The relations, in Windows' order: each core, then caches, the
// package, the node
const Item = struct { rel: u32, mask: usize, cache: ?Cache = null };

fn items(out: []Item) usize {
    var n: usize = 0;
    var cs: [8]Cache = undefined;
    const nc = caches(&cs);
    const count = cores();
    var c: u32 = 0;
    while (c < count) : (c += 1) {
        if (n == out.len) return n;
        out[n] = .{ .rel = 0, .mask = @as(usize, 1) << @intCast(c) };
        n += 1;
        for (cs[0..nc]) |x| {
            // a cache once, at the first core sharing it:
            if (shareMask(x.share, c) & ((@as(usize, 1) << @intCast(c)) - 1) != 0) continue;
            if (n == out.len) return n;
            out[n] = .{ .rel = 2, .mask = shareMask(x.share, c), .cache = x };
            n += 1;
        }
    }
    if (n + 2 > out.len) return n;
    out[n] = .{ .rel = 3, .mask = allMask() };
    out[n + 1] = .{ .rel = 1, .mask = allMask() };
    return n + 2;
}

const Classic = extern struct {
    mask: usize,
    rel: u32,
    body: [16]u8 align(@alignOf(usize)),
};

pub fn GetLogicalProcessorInformation(buf: ?*anyopaque, len: ?*DWORD) callconv(cc) BOOL {
    const l = len orelse return kern.failWith(E.INVALID_PARAMETER);
    var list: [200]Item = undefined;
    const n = items(&list);
    const need: DWORD = @intCast(n * @sizeOf(Classic));
    if (buf == null or l.* < need) {
        l.* = need;
        return kern.failWith(E.INSUFFICIENT_BUFFER);
    }
    const out: [*]align(1) Classic = @ptrCast(buf.?);
    for (list[0..n], 0..) |x, i| {
        var r: Classic = .{ .mask = x.mask, .rel = x.rel, .body = @splat(0) };
        if (x.cache) |c| {
            r.body[0] = c.level;
            r.body[1] = c.ways;
            std.mem.writeInt(u16, r.body[2..4], c.line, .little);
            std.mem.writeInt(u32, r.body[4..8], c.size, .little);
            std.mem.writeInt(u32, r.body[8..12], c.kind, .little);
        }
        out[i] = r;
    }
    l.* = need;
    return 1;
}

// GROUP_AFFINITY
pub const Group = k.GROUP_AFFINITY;

// The Ex records: Relationship, Size, then the relation's body
fn exSize(rel: u32) usize {
    const g = @sizeOf(Group);
    return 8 + @as(usize, switch (rel) {
        0, 3 => 24 + g, // PROCESSOR_RELATIONSHIP
        1 => 24 + g, // NUMA_NODE_RELATIONSHIP
        2 => 32 + g, // CACHE_RELATIONSHIP
        else => 24 + 40 + ptr, // GROUP_RELATIONSHIP, one group
    });
}

fn putGroup(b: []u8, mask: usize) void {
    const g: Group = .{ .mask = mask, .group = 0 };
    @memcpy(b[0..@sizeOf(Group)], std.mem.asBytes(&g));
}

fn exRecord(b: []u8, rel: u32, x: ?Item) void {
    @memset(b, 0);
    std.mem.writeInt(u32, b[0..4], rel, .little);
    std.mem.writeInt(u32, b[4..8], @intCast(b.len), .little);
    const body = b[8..];
    switch (rel) {
        0, 3 => {
            std.mem.writeInt(u16, body[22..24], 1, .little);
            putGroup(body[24..], x.?.mask);
        },
        1 => {
            std.mem.writeInt(u16, body[22..24], 1, .little);
            putGroup(body[24..], x.?.mask);
        },
        2 => {
            const c = x.?.cache.?;
            body[0] = c.level;
            body[1] = c.ways;
            std.mem.writeInt(u16, body[2..4], c.line, .little);
            std.mem.writeInt(u32, body[4..8], c.size, .little);
            std.mem.writeInt(u32, body[8..12], c.kind, .little);
            std.mem.writeInt(u16, body[30..32], 1, .little);
            putGroup(body[32..], x.?.mask);
        },
        else => {
            std.mem.writeInt(u16, body[0..2], 1, .little);
            std.mem.writeInt(u16, body[2..4], 1, .little);
            body[24] = @intCast(cores());
            body[25] = @intCast(cores());
            std.mem.writeInt(usize, body[24 + 40 ..][0..ptr], allMask(), .little);
        },
    }
}

const RelationAll = 0xFFFF;

pub fn GetLogicalProcessorInformationEx(want: DWORD, buf: ?*anyopaque, len: ?*DWORD) callconv(cc) BOOL {
    const l = len orelse return kern.failWith(E.INVALID_PARAMETER);
    var list: [200]Item = undefined;
    const n = items(&list);
    var need: usize = 0;
    const groups = want == RelationAll or want == 4;
    for (list[0..n]) |x| {
        if (want == RelationAll or want == x.rel or (want == 6 and x.rel == 1)) need += exSize(x.rel);
    }
    if (groups) need += exSize(4);
    if (buf == null or l.* < need) {
        l.* = @intCast(need);
        return kern.failWith(E.INSUFFICIENT_BUFFER);
    }
    const out: [*]u8 = @ptrCast(buf.?);
    var at: usize = 0;
    for (list[0..n]) |x| {
        if (!(want == RelationAll or want == x.rel or (want == 6 and x.rel == 1))) continue;
        const s = exSize(x.rel);
        exRecord(out[at .. at + s], x.rel, x);
        at += s;
    }
    if (groups) exRecord(out[at .. at + exSize(4)], 4, null);
    l.* = @intCast(need);
    return 1;
}

const ALL_PROCESSOR_GROUPS = 0xFFFF;

pub fn GetActiveProcessorCount(group: WORD) callconv(cc) DWORD {
    return if (group == 0 or group == ALL_PROCESSOR_GROUPS) cores() else 0;
}

pub fn GetMaximumProcessorCount(group: WORD) callconv(cc) DWORD {
    return GetActiveProcessorCount(group);
}

pub fn GetMaximumProcessorGroupCount() callconv(cc) WORD {
    return 1;
}

pub fn GetNumaHighestNodeNumber(out: ?*u32) callconv(cc) BOOL {
    (out orelse return kern.failWith(E.INVALID_PARAMETER)).* = 0;
    return 1;
}

pub fn GetNumaNodeProcessorMaskEx(node: WORD, out: ?*Group) callconv(cc) BOOL {
    const o = out orelse return kern.failWith(E.INVALID_PARAMETER);
    if (node != 0) return kern.failWith(E.INVALID_PARAMETER);
    o.* = .{ .mask = allMask(), .group = 0 };
    return 1;
}

// Threads' masks: ZDOS's set_affinity, the last set kept to tell
const Kept = struct { tid: u32, mask: usize };
var kept: [64]Kept = @splat(.{ .tid = 0, .mask = 0 });
var kept_lock: kern.Lock = .{};

fn keptMask(tid: u32) usize {
    kept_lock.take();
    defer kept_lock.give();
    for (kept[0..]) |x| if (x.tid == tid) return x.mask;
    return allMask();
}

fn keep(tid: u32, mask: usize) void {
    kept_lock.take();
    defer kept_lock.give();
    for (&kept) |*x| if (x.tid == tid or x.tid == 0) {
        x.* = .{ .tid = tid, .mask = mask };
        return;
    };
    kept[tid % kept.len] = .{ .tid = tid, .mask = mask };
}

pub fn GetThreadGroupAffinity(h: HANDLE, out: ?*Group) callconv(cc) BOOL {
    const o = out orelse return kern.failWith(E.INVALID_PARAMETER);
    const tid = threads.GetThreadId(h);
    if (tid == 0) return kern.failWith(E.INVALID_HANDLE);
    o.* = .{ .mask = keptMask(tid), .group = 0 };
    return 1;
}

pub fn SetThreadGroupAffinity(h: HANDLE, in: ?*const Group, prev: ?*Group) callconv(cc) BOOL {
    const g = in orelse return kern.failWith(E.INVALID_PARAMETER);
    if (g.group != 0 or g.mask & allMask() == 0) return kern.failWith(E.INVALID_PARAMETER);
    const tid = threads.GetThreadId(h);
    if (tid == 0) return kern.failWith(E.INVALID_HANDLE);
    if (prev) |p| p.* = .{ .mask = keptMask(tid), .group = 0 };
    _ = kern.api().cores.set_affinity(tid, g.mask & allMask());
    keep(tid, g.mask & allMask());
    return 1;
}

// x86's descriptor tables: not for programs here
pub fn GetThreadSelectorEntry(_: HANDLE, _: DWORD, _: ?*anyopaque) callconv(cc) BOOL {
    return kern.failWith(E.NOT_SUPPORTED);
}

// TIMES: ZDOS's since startup, kernel time with the idle in it (as
// Windows counts it); cycles: the CPU time at a nominal 1 GHz

pub fn GetSystemTimes(idle: ?*FILETIME, kernel: ?*FILETIME, user: ?*FILETIME) callconv(cc) BOOL {
    var t: @import("abi").CpuTimes = .{ .total_ms = 0, .idle_ms = 0 };
    kern.api().tasks.times(&t);
    if (idle) |p| p.* = clock.split(t.idle_ms * 10_000);
    if (kernel) |p| p.* = clock.split(t.idle_ms * 10_000);
    if (user) |p| p.* = clock.split((t.total_ms -| t.idle_ms) * 10_000);
    return 1;
}

pub fn GetSystemTimeAdjustment(adj: ?*DWORD, inc: ?*DWORD, disabled: ?*BOOL) callconv(cc) BOOL {
    if (adj) |p| p.* = 156250;
    if (inc) |p| p.* = 156250;
    if (disabled) |p| p.* = 1;
    return 1;
}

fn cycles(f: FILETIME, g: FILETIME) u64 {
    return (clock.join(f) + clock.join(g)) * 100;
}

pub fn QueryThreadCycleTime(h: HANDLE, out: ?*u64) callconv(cc) BOOL {
    const o = out orelse return kern.failWith(E.INVALID_PARAMETER);
    var c: FILETIME = .{};
    var e: FILETIME = .{};
    var kt: FILETIME = .{};
    var ut: FILETIME = .{};
    if (threads.GetThreadTimes(h, &c, &e, &kt, &ut) == 0) return 0;
    o.* = cycles(kt, ut);
    return 1;
}

pub fn QueryProcessCycleTime(h: HANDLE, out: ?*u64) callconv(cc) BOOL {
    const o = out orelse return kern.failWith(E.INVALID_PARAMETER);
    var c: FILETIME = .{};
    var e: FILETIME = .{};
    var kt: FILETIME = .{};
    var ut: FILETIME = .{};
    if (threads.GetProcessTimes(h, &c, &e, &kt, &ut) == 0) return 0;
    o.* = cycles(kt, ut);
    return 1;
}

// 100 ns units since startup (no sleep to leave out)
pub fn QueryUnbiasedInterruptTime(out: ?*u64) callconv(cc) BOOL {
    (out orelse return kern.failWith(E.INVALID_PARAMETER)).* = kern.api().time.nanos() / 100;
    return 1;
}

// UTC is ZDOS's one time
pub fn SetSystemTime(s: ?*const k.SYSTEMTIME) callconv(cc) BOOL {
    return clock.SetLocalTime(s orelse return kern.failWith(E.INVALID_PARAMETER));
}

// DYNAMIC_TIME_ZONE_INFORMATION: TIME_ZONE_INFORMATION, the key's
// name, DynamicDaylightTimeDisabled
pub fn GetDynamicTimeZoneInformation(out: ?*anyopaque) callconv(cc) DWORD {
    const b: [*]u8 = @ptrCast(out orelse return 0xFFFFFFFF);
    @memset(b[0..432], 0);
    const r = clock.GetTimeZoneInformation(@ptrCast(@alignCast(b)));
    const key: *[128]u16 = @ptrCast(@alignCast(b + 172));
    _ = zdos.win32.toWide("UTC", key);
    return r;
}

pub fn GetTimeZoneInformationForYear(_: WORD, _: ?*const anyopaque, out: ?*k.TIME_ZONE_INFORMATION) callconv(cc) BOOL {
    _ = clock.GetTimeZoneInformation(out orelse return kern.failWith(E.INVALID_PARAMETER));
    return 1;
}

// POWER: on the mains, no battery known; requests kept as events
// (nothing here sleeps on its own)

const PowerStatus = k.SYSTEM_POWER_STATUS;

pub fn GetSystemPowerStatus(out: ?*PowerStatus) callconv(cc) BOOL {
    const o = out orelse return kern.failWith(E.INVALID_PARAMETER);
    o.* = .{ .ac = 1, .battery = 128, .percent = 255, .saver = 0, .life = 0xFFFFFFFF, .full = 0xFFFFFFFF };
    return 1;
}

pub fn PowerCreateRequest(_: ?*const anyopaque) callconv(cc) HANDLE {
    const h = sync.CreateEventW(null, 1, 0, null);
    return if (h == 0) kern.invalid else h;
}

fn request(h: HANDLE, kind: u32) BOOL {
    if (kind > 3) return kern.failWith(E.INVALID_PARAMETER);
    _ = kern.get(anyopaque, h, .event) orelse return 0;
    return 1;
}

pub fn PowerSetRequest(h: HANDLE, kind: u32) callconv(cc) BOOL {
    return request(h, kind);
}

pub fn PowerClearRequest(h: HANDLE, kind: u32) callconv(cc) BOOL {
    return request(h, kind);
}

// One user at the console: session 1, Windows' first user session
pub fn WTSGetActiveConsoleSessionId() callconv(cc) DWORD {
    return 1;
}
