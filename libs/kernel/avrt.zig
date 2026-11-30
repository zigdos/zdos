// MULTIMEDIA THREADS (AVRT): Windows' boost for media threads;
// priorities are hints here (SetThreadPriority), so it only answers.
const kern = @import("../kernel.zig");
const cc = kern.cc;
const E = kern.E;
const HANDLE = kern.HANDLE;
const BOOL = kern.BOOL;
const DWORD = kern.DWORD;
const CA = ?[*:0]const u8;
const CW = ?[*:0]const u16;

const av_task: HANDLE = 0x41565254; // the task handle handed out

// A media task's handle (the task's name isn't looked at)
fn task(name: ?*const anyopaque, index: ?*DWORD) HANDLE {
    _ = name orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
    const i = index orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
    if (i.* == 0) i.* = 1;
    return av_task;
}

pub fn AvSetMmThreadCharacteristicsW(name: CW, index: ?*DWORD) callconv(cc) HANDLE {
    return task(name, index);
}

pub fn AvSetMmThreadCharacteristicsA(name: CA, index: ?*DWORD) callconv(cc) HANDLE {
    return task(name, index);
}

pub fn AvRevertMmThreadCharacteristics(h: HANDLE) callconv(cc) BOOL {
    return if (h == av_task) 1 else kern.failWith(E.INVALID_HANDLE);
}

pub fn AvSetMmThreadPriority(h: HANDLE, _: i32) callconv(cc) BOOL {
    return if (h == av_task) 1 else kern.failWith(E.INVALID_HANDLE);
}

// The share kept back for other work: Windows' default, 20%
pub fn AvQuerySystemResponsiveness(h: HANDLE, out: ?*DWORD) callconv(cc) BOOL {
    if (h != av_task) return kern.failWith(E.INVALID_HANDLE);
    (out orelse return kern.failWith(E.INVALID_PARAMETER)).* = 20;
    return 1;
}
