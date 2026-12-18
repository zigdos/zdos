// VOLUME [-R] [0-100]: the sound card's output volume, for every
// program, or the recording volume (-R)
const std = @import("std");
const zdos = @import("zdos/zdos.zig");
const sound = @import("zdos/sound.zig");

comptime {
    _ = zdos;
}

pub const zdos_file_version = [4]u8{ 0, 4, 0, 0 };

pub fn main(args: []const u8) u8 {
    var words = std.mem.tokenizeAny(u8, args, " \t");
    var recording = false;
    var level: ?u32 = null;
    while (words.next()) |w| {
        if (std.ascii.eqlIgnoreCase(w, "-r")) {
            recording = true;
            continue;
        }
        const percent = std.fmt.parseInt(u32, std.mem.trimRight(u8, w, "%"), 10) catch 101;
        if (percent > 100 or level != null) return usage();
        level = percent;
    }
    const none = if (recording) "no sound card that records" else "no sound card";
    if (level) |percent| {
        const set = if (recording) sound.setInputVolume(percent) else sound.setVolume(percent);
        set catch |err| return failed(if (err == error.NotSupported) none else zdos.message(err));
    }
    const now = (if (recording) sound.inputVolume() else sound.volume()) orelse return failed(none);
    zdos.printf("{s} {d}%\n", .{ if (recording) "Recording volume" else "Volume", now });
    return 0;
}

fn usage() u8 {
    zdos.print("Usage: VOLUME [-R] [0-100]\n  -R: the recording volume\n");
    return 1;
}

fn failed(why: []const u8) u8 {
    zdos.printf("VOLUME: {s}\n", .{why});
    return 1;
}
