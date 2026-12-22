// DRAWING ON ALL FREE CORES: this thread and jobs on the other
// cores take tiles one by one. Jobs call no ZDOS function; a busy
// core is left alone.
const std = @import("std");
const sys = @import("zdos").system;
const zdos = @import("zdos");

const most = 32; // cores used at most

const Work = struct {
    next: std.atomic.Value(usize) = .init(0),
    count: usize,
    job: *const fn (*anyopaque, usize) void,
    arg: *anyopaque,

    fn go(w: *Work) void {
        while (true) {
            const i = w.next.fetchAdd(1, .monotonic);
            if (i >= w.count) return;
            w.job(w.arg, i);
        }
    }

    fn entry(p: ?*anyopaque) callconv(zdos.cc) void {
        go(@ptrCast(@alignCast(p.?)));
    }
};

pub fn run(count: usize, job: *const fn (*anyopaque, usize) void, arg: *anyopaque) void {
    var w: Work = .{ .count = count, .job = job, .arg = arg };
    var started: u64 = 0;
    const n = @min(sys.coreCount(), most, count);
    for (1..@max(1, n)) |c| {
        sys.coreStart(@intCast(c), &Work.entry, &w) catch continue;
        started |= @as(u64, 1) << @intCast(c);
    }
    w.go();
    for (1..@max(1, n)) |c| if (started >> @intCast(c) & 1 != 0) sys.coreWait(@intCast(c));
}
