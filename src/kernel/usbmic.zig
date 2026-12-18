// USB microphones (metal) as record.zig inputs
const std = @import("std");
const platform = @import("../platform.zig");
const drv = @import("drv.zig");
const drivers = @import("drivers.zig");
const con = @import("console.zig");

const mics = platform.usb_audio;

var inputs: [mics.max]drv.SoundInput = undefined;

// Each place is an input, with no inputs while it is empty
pub fn start() void {
    for (&inputs, 0..) |*in, i| {
        in.* = .{
            .ctx = @ptrFromInt(i + 1),
            .inputs = 0,
            .name_len = 0,
            .name = @splat(0),
            .plugged = plugged,
            .start = begin,
            .read = read,
            .stop = stop,
            .set_volume = setVolume,
        };
        _ = drivers.registerSoundInput(in);
    }
}

// The hot-plug task: microphones plugged in and pulled out,
// recordings started and stopped
pub fn service() void {
    var news: [mics.max * 2]mics.News = undefined;
    for (news[0..mics.service(&news)]) |x| {
        if (con.getCursor().col != 0) con.print("\n");
        con.printf("USB: microphone {s} ({s})\n", .{ if (x.came) "found" else "removed", mics.name(x.index) });
    }
    for (&inputs, 0..) |*in, i| {
        const here = mics.present(i);
        if (here == (in.inputs != 0)) continue;
        const name = mics.name(i);
        @memcpy(in.name[0..name.len], name);
        in.name_len = @intCast(name.len);
        in.inputs = if (here) 1 << drv.sound_input.usb else 0;
    }
}

fn index(ctx: ?*anyopaque) usize {
    return @intFromPtr(ctx) - 1;
}

fn plugged(ctx: ?*anyopaque, _: u32) callconv(drv.cc) bool {
    return mics.present(index(ctx));
}

fn begin(ctx: ?*anyopaque, _: u32, rate: u32) callconv(drv.cc) bool {
    return mics.start(index(ctx), rate);
}

fn read(ctx: ?*anyopaque, buf: [*]u8, len: usize) callconv(drv.cc) usize {
    return mics.read(index(ctx), buf[0..len]);
}

fn stop(ctx: ?*anyopaque) callconv(drv.cc) void {
    mics.stop(index(ctx));
}

fn setVolume(ctx: ?*anyopaque, percent: u32) callconv(drv.cc) void {
    mics.setVolume(index(ctx), percent);
}
