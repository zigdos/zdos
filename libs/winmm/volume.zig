// The program volume, as since Vista: waveOutSetVolume for every
// stream of the program (waveOut, PlaySound, midiOut).
const std = @import("std");
const zdos = @import("zdos");

var set_value = std.atomic.Value(u32).init(0xFFFF_FFFF);
var open = [_]std.atomic.Value(i32){.init(0)} ** 16;

fn percent(v: u32) u32 {
    return @max(v & 0xFFFF, v >> 16) * 100 / 0xFFFF;
}

// A stream opened: at the program volume, and in its list
pub fn track(handle: i32) void {
    if (handle <= 0) return;
    _ = zdos.table().sound.set_stream_volume(handle, percent(set_value.load(.acquire)));
    for (&open) |*s| {
        if (s.cmpxchgStrong(0, handle, .acq_rel, .acquire) == null) return;
    }
}

// Before the stream is closed
pub fn untrack(handle: i32) void {
    if (handle <= 0) return;
    for (&open) |*s| _ = s.cmpxchgStrong(handle, 0, .acq_rel, .acquire);
}

pub fn set(v: u32) void {
    set_value.store(v, .release);
    for (&open) |*s| {
        const h = s.load(.acquire);
        if (h > 0) _ = zdos.table().sound.set_stream_volume(h, percent(v));
    }
}

pub fn get() u32 {
    return set_value.load(.acquire);
}
