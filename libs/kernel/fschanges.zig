// CHANGES TO FILES AND FOLDERS: ZDOS's counter (files.changes) of every
// change on every drive.
// Folder watches (apc.zig) and change notifications (files.zig) look at
// their folders again only once it moved.
// A thread of KERNEL's waits on it (no time spent meanwhile) and, once
// changes settle (a quiet tenth of a second), wakes KERNEL's waits.
// Without the counter (an older ZDOS): every half second.
const std = @import("std");
const kern = @import("../kernel.zig");
const sync = @import("sync.zig");

var word: ?*const u32 = null;
var asked = false;
var started = std.atomic.Value(bool).init(false);

pub fn counter() ?*const u32 {
    if (!asked) {
        word = kern.api().files.changes();
        asked = true;
    }
    return word;
}

pub fn available() bool {
    return counter() != null;
}

// The count now (0 without the counter)
pub fn now() u32 {
    const w = counter() orelse return 0;
    return @atomicLoad(u32, w, .acquire);
}

// Whether a folder last looked at when the count was seen needs a look
pub fn moved(seen: u32) bool {
    return counter() == null or now() != seen;
}

// Until the count isn't seen (or ms), then until a tenth of a second
// passes without another change
pub fn waitChange(seen: u32, ms: i32) void {
    const w = counter() orelse {
        kern.api().time.sleep(500);
        return;
    };
    if (now() == seen) _ = kern.api().threads.futex_wait(w, seen, ms, 0xFFFFFFFF);
    settle(w);
}

fn settle(w: *const u32) void {
    while (true) {
        const v = @atomicLoad(u32, w, .acquire);
        if (kern.api().threads.futex_wait(w, v, 100, 0xFFFFFFFF) == .timed_out) return;
    }
}

// The thread that wakes KERNEL's waits after changes (once)
pub fn start() void {
    const w = counter() orelse return;
    if (started.swap(true, .acq_rel)) return;
    const id = kern.api().threads.create(&watcher, @ptrCast(@constCast(w)), 64 * 1024, -1);
    if (id < 0) {
        started.store(false, .release);
        return;
    }
    _ = kern.api().threads.detach(@intCast(id));
}

fn watcher(arg: ?*anyopaque) callconv(@import("abi").cc) usize {
    const w: *const u32 = @ptrCast(@alignCast(arg.?));
    while (true) {
        const v = @atomicLoad(u32, w, .acquire);
        _ = kern.api().threads.futex_wait(w, v, -1, 0xFFFFFFFF);
        settle(w);
        sync.changed(); // waits on watches and change handles look again
    }
}
