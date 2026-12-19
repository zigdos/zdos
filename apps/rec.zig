// REC [-y] FILE.WAV [SECONDS] [RATE] [mono] [INPUT]: records to a WAV file
const std = @import("std");
const zdos = @import("zdos/zdos.zig");
const sound = @import("zdos/sound.zig");
const system = @import("zdos/system.zig");

comptime {
    _ = zdos;
}

pub const zdos_file_version = [4]u8{ 0, 4, 0, 0 };

const head_len = 44;
const max_data: u64 = 0xFFFF_FFFF - head_len; // RIFF sizes are 32-bit

var buf: [64 * 1024]u8 align(2) = undefined;

pub fn main(args: []const u8) u8 {
    // the file, quoted when its name has blanks:
    var all = std.mem.trim(u8, args, " ");
    const yes = std.ascii.startsWithIgnoreCase(all, "-y ");
    if (yes) all = std.mem.trimLeft(u8, all[3..], " ");
    const quoted = all.len > 1 and all[0] == '"';
    const from: usize = if (quoted) 1 else 0;
    const end = std.mem.indexOfScalarPos(u8, all, from, if (quoted) '"' else ' ') orelse all.len;
    const name = all[from..end];
    if (name.len == 0) return usage();
    var seconds: ?u32 = null;
    var rate: ?u32 = null;
    var channels: u16 = 2;
    var input: ?[]const u8 = null;
    var words = std.mem.tokenizeScalar(u8, if (end < all.len) all[end + 1 ..] else "", ' ');
    while (words.next()) |w| {
        if (std.ascii.eqlIgnoreCase(w, "mono")) {
            channels = 1;
            continue;
        }
        const n = std.fmt.parseInt(u32, w, 10) catch {
            if (input != null) return usage();
            input = w;
            continue;
        };
        if (seconds == null) {
            seconds = n;
        } else if (rate == null) {
            rate = n;
        } else return usage();
    }
    if (!yes and !mayWrite(name)) return 1;
    return record(name, input, seconds orelse 0, rate orelse 48000, channels);
}

fn usage() u8 {
    zdos.print("Usage: REC [-y] file.wav [seconds] [rate] [mono] [input]\n  -y: overwrite without asking\n  0 seconds: until Ctrl+C; rate 8000-192000 Hz (48000)\n");
    var i: u32 = 0;
    while (sound.inputInfo(i)) |in| : (i += 1) {
        if (i == 0) zdos.print("Inputs:\n");
        zdos.printf("  {s: <10} {s}, {s}{s}\n", .{
            in.id[0..in.id_len], sound.kindName(in.kind), in.name[0..in.name_len], if (in.plugged == 0) ": not plugged in" else "",
        });
    }
    return 1;
}

// A new file, or the user agrees to lose the old one
fn mayWrite(name: []const u8) bool {
    const old = zdos.stat(name) catch return true;
    if (old.is_dir) return true; // open tells
    zdos.printf("Overwrite {s}? (Y/N) ", .{name});
    return system.askYes();
}

fn record(name: []const u8, input: ?[]const u8, seconds: u32, rate: u32, channels: u16) u8 {
    system.catchCtrlC(true);
    defer system.catchCtrlC(false);
    // The input first: without one no file is made
    const in = sound.openInput(input, rate, channels, 16) catch |err| return failed(switch (err) {
        error.NotSupported => "no sound card that records",
        error.NotConnected => if (input == null) "no microphone (SNDINPUT=)" else "no such input (REC lists them)",
        error.InvalidArgument => "the rate is 8000-192000 Hz",
        error.AccessDenied => "the card is busy (with another input, or playing)",
        else => zdos.message(err),
    });
    defer in.close();
    const f = zdos.open(name, .write) catch |err| return failed(zdos.message(err));
    const block = channels * 2;
    f.writeAll(&header(0, rate, channels)) catch |err| {
        f.close();
        return failed(zdos.message(err));
    };
    const from = in.info() catch sound.DeviceInfo{};
    zdos.printf("{s}: {s}, {d} Hz, {s}  (Ctrl+C ends)\n", .{ name, from.id[0..from.id_len], rate, if (channels == 1) "mono" else "stereo" });

    const most = max_data - max_data % block;
    const want = if (seconds == 0) most else @min(@as(u64, seconds) * rate * block, most);
    var done: u64 = 0;
    var peak: u32 = 0;
    var problem: ?[]const u8 = null;
    while (done < want and !system.ctrlCPressed(true)) {
        // Read once 100 ms are there, Ctrl+C looked for meanwhile:
        const left = want - done;
        const ready = in.available() catch |err| {
            problem = if (err == error.NotConnected) "the microphone was pulled out" else zdos.message(err);
            break;
        };
        if (ready < @min(left, rate / 10 * block)) {
            zdos.sleep(10);
            continue;
        }
        const n = in.read(buf[0..@intCast(@min(left, buf.len))]) catch |err| {
            problem = zdos.message(err);
            break;
        };
        for (std.mem.bytesAsSlice(i16, buf[0..n])) |s| peak = @max(peak, @abs(s));
        f.writeAll(buf[0..n]) catch |err| {
            problem = zdos.message(err);
            break;
        };
        done += n;
    }
    // The sizes, now known (also after a failed write):
    finish(f, header(@intCast(done), rate, channels)) catch |err| {
        if (problem == null) problem = zdos.message(err);
    };
    const tenths = done * 10 / (rate * block);
    zdos.printf("{d}.{d} s, peak {d}%\n", .{ tenths / 10, tenths % 10, peak * 100 / 32768 });
    if (problem) |p| return failed(p);
    return 0;
}

fn finish(f: zdos.File, head: [head_len]u8) zdos.Error!void {
    {
        errdefer f.close();
        try f.seek(0);
        try f.writeAll(&head);
    }
    return f.closeChecked();
}

fn header(data: u32, rate: u32, channels: u16) [head_len]u8 {
    var h: [head_len]u8 = undefined;
    h[0..4].* = "RIFF".*;
    std.mem.writeInt(u32, h[4..8], data + head_len - 8, .little);
    h[8..16].* = "WAVEfmt ".*;
    std.mem.writeInt(u32, h[16..20], 16, .little);
    std.mem.writeInt(u16, h[20..22], 1, .little); // PCM
    std.mem.writeInt(u16, h[22..24], channels, .little);
    std.mem.writeInt(u32, h[24..28], rate, .little);
    std.mem.writeInt(u32, h[28..32], rate * channels * 2, .little);
    std.mem.writeInt(u16, h[32..34], channels * 2, .little);
    std.mem.writeInt(u16, h[34..36], 16, .little);
    h[36..40].* = "data".*;
    std.mem.writeInt(u32, h[40..44], data, .little);
    return h;
}

fn failed(why: []const u8) u8 {
    zdos.printf("REC: {s}\n", .{why});
    return 1;
}
