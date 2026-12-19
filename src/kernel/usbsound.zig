// USB sound devices (metal): microphones as record.zig inputs,
// outputs as sound.zig cards
const std = @import("std");
const platform = @import("../platform.zig");
const drv = @import("drv.zig");
const drivers = @import("drivers.zig");
const sound = @import("sound.zig");
const con = @import("console.zig");

const usb = platform.usb_audio; // outputs from usb.max on

var inputs: [usb.max]drv.SoundInput = undefined;
var outputs: [usb.max]drv.SoundCard = undefined;

// Each place is an input, with no inputs while it is empty
pub fn start() void {
    for (&inputs, 0..) |*in, i| {
        in.* = .{
            .ctx = @ptrFromInt(i + 1),
            .inputs = 0,
            .name_len = 0,
            .name = @splat(0),
            .plugged = plugged,
            .start = beginInput,
            .read = read,
            .stop = stop,
            .set_volume = setVolume,
        };
        _ = drivers.registerSoundInput(in);
    }
    for (&outputs, usb.max..) |*out, i| {
        out.* = .{
            .ctx = @ptrFromInt(i + 1),
            .name_len = 0,
            .name = @splat(0),
            .start = beginOutput,
            .write = write,
            .queued = queued,
            .stop = stop,
            .set_volume = setVolume,
        };
    }
}

// The hot-plug task: devices plugged in and pulled out, streams
// started and stopped
pub fn service() void {
    var news: [usb.max * 4]usb.News = undefined;
    for (news[0..usb.service(&news)]) |x| {
        const is_out = x.index >= usb.max;
        // Also one replaced at once: the new one starts anew
        if (is_out and !x.came) sound.usbOutput(x.index - usb.max, null);
        if (con.getCursor().col != 0) con.print("\n");
        con.printf("USB: {s} {s} ({s})\n", .{ if (is_out) "sound output" else "microphone", if (x.came) "found" else "removed", usb.name(x.index) });
    }
    for (&inputs, 0..) |*in, i| {
        const here = usb.present(i);
        if (here == (in.inputs != 0)) continue;
        in.name_len = setName(&in.name, usb.name(i));
        in.inputs = if (here) 1 << drv.sound_input.usb else 0;
    }
    for (&outputs, 0..) |*out, i| {
        const here = usb.present(usb.max + i);
        if (here == (drivers.usb_outputs[i] != null)) continue;
        if (here) out.name_len = setName(&out.name, usb.name(usb.max + i));
        sound.usbOutput(i, if (here) out else null);
    }
}

fn setName(to: *[32]u8, name: []const u8) u8 {
    @memcpy(to[0..name.len], name);
    return @intCast(name.len);
}

fn index(ctx: ?*anyopaque) usize {
    return @intFromPtr(ctx) - 1;
}

fn plugged(ctx: ?*anyopaque, _: u32) callconv(drv.cc) bool {
    return usb.present(index(ctx));
}

fn beginInput(ctx: ?*anyopaque, _: u32, rate: u32) callconv(drv.cc) bool {
    return usb.start(index(ctx), rate);
}

fn beginOutput(ctx: ?*anyopaque, rate: u32) callconv(drv.cc) bool {
    return usb.start(index(ctx), rate);
}

fn read(ctx: ?*anyopaque, buf: [*]u8, len: usize) callconv(drv.cc) usize {
    return usb.read(index(ctx), buf[0..len]);
}

fn write(ctx: ?*anyopaque, data: [*]const u8, len: usize) callconv(drv.cc) usize {
    return usb.write(index(ctx), data[0..len]);
}

fn queued(ctx: ?*anyopaque) callconv(drv.cc) usize {
    return usb.queued(index(ctx));
}

fn stop(ctx: ?*anyopaque) callconv(drv.cc) void {
    usb.stop(index(ctx));
}

fn setVolume(ctx: ?*anyopaque, percent: u32) callconv(drv.cc) void {
    usb.setVolume(index(ctx), percent);
}
