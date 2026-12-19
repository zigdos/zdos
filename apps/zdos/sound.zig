// Sound (group sound): the PC speaker; samples need a sound card or
// USB device (not_supported without one).
const zdos = @import("zdos.zig");
const abi = @import("abi");

const Error = zdos.Error;

fn api() *const zdos.Api {
    return zdos.table();
}

// 20-20000 Hz until the next call; 0: silence.
pub fn tone(hz: u32) Error!void {
    return zdos.check(api().sound.tone(hz));
}

// A short pulse per period: quieter on a real speaker, silent in QEMU
// (it plays only square waves).
pub fn softTone(hz: u32) Error!void {
    return zdos.check(api().sound.soft_tone(hz));
}

pub fn beep(hz: u32, ms: u32) Error!void {
    return zdos.check(api().sound.beep(hz, ms));
}

// rate Hz, channels 1-2, bits 8 or 16 (interleaved).
pub const Output = struct {
    handle: i32,

    pub fn write(self: Output, data: []const u8) Error!usize {
        const n = api().sound.write(self.handle, data.ptr, data.len);
        if (n < 0) return zdos.lastError();
        return @intCast(n);
    }

    // Queued and not yet heard.
    pub fn queued(self: Output) usize {
        return api().sound.queued(self.handle);
    }

    // Its own volume, 0-100 (linear, under the card volume).
    pub fn setVolume(self: Output, percent: u32) Error!void {
        return zdos.check(api().sound.set_stream_volume(self.handle, percent));
    }

    // Plays what is queued first, unless drop.
    pub fn close(self: Output, drop: bool) void {
        api().sound.close(self.handle, drop);
    }
};

pub fn open(rate: u32, channels: u32, bits: u32) Error!Output {
    const h = api().sound.open(rate, channels, bits);
    if (h < 0) return zdos.lastError();
    return .{ .handle = h };
}

pub fn setVolume(percent: u32) Error!void {
    return zdos.check(api().sound.set_volume(percent));
}

// MIXER= and SOUNDRATE= until the next start (admins): mixing
// for the next open, the rate when nothing plays
pub fn configure(mixer: bool, rate: []const u8) Error!void {
    return zdos.check(api().sound.configure(mixer, rate.ptr, rate.len));
}

// A recording (openInput).
pub const Input = struct {
    handle: i32,

    // Whole frames, waiting for at least one; 0: a signal came.
    pub fn read(self: Input, buf: []u8) Error!usize {
        const n = api().sound.read(self.handle, buf.ptr, buf.len);
        if (n < 0) return zdos.lastError();
        return @intCast(n);
    }

    // Bytes read gives without waiting. NotConnected: the device
    // was pulled out.
    pub fn available(self: Input) Error!usize {
        const n = api().sound.available(self.handle);
        if (n == 0) try zdos.check(api().programs.last_error() == .none);
        return n;
    }

    // The input it records (what auto chose).
    pub fn info(self: Input) Error!DeviceInfo {
        var out: DeviceInfo = .{};
        try zdos.check(api().sound.recorded_input(self.handle, &out));
        return out;
    }

    pub fn close(self: Input) void {
        api().sound.close(self.handle, true);
    }
};

// The input with this ID (inputInfo), null: the one set; rate,
// channels, and bits as open. NotConnected: there is no such input.
pub fn openInput(id: ?[]const u8, rate: u32, channels: u32, bits: u32) Error!Input {
    const from = id orelse "";
    const h = api().sound.open_input(from.ptr, from.len, rate, channels, bits);
    if (h < 0) return zdos.lastError();
    return .{ .handle = h };
}

// The recording volume, 0-100.
pub fn setInputVolume(percent: u32) Error!void {
    return zdos.check(api().sound.set_input_volume(percent));
}

// null without a card that records.
pub fn inputVolume() ?u32 {
    const v = api().sound.input_volume();
    return if (v < 0) null else @intCast(v);
}

// SNDINPUT= until the next start (admins), for the next recording:
// an ID or auto.
pub fn setInput(id: []const u8) Error!void {
    return zdos.check(api().sound.set_input(id.ptr, id.len));
}

// null without a card that records.
pub fn input(buf: []u8) ?[]const u8 {
    const n = api().sound.input(buf.ptr, buf.len);
    return if (n < 0) null else buf[0..@intCast(n)];
}

pub const DeviceInfo = abi.SoundDeviceInfo;

// The index-th input, null past the last.
pub fn inputInfo(index: u32) ?DeviceInfo {
    var out: DeviceInfo = .{};
    return if (api().sound.input_info(index, &out)) out else null;
}

// A kind (abi.sound_input) in words.
pub fn kindName(kind: u32) []const u8 {
    return switch (kind) {
        abi.sound_input.headset => "Headset or microphone jack",
        abi.sound_input.builtin => "Built-in microphone",
        abi.sound_input.line => "Line in",
        abi.sound_input.usb => "USB microphone",
        else => "Input",
    };
}

// SNDOUTPUT= until the next start (admins), at once: an ID or auto.
pub fn setOutput(id: []const u8) Error!void {
    return zdos.check(api().sound.set_output(id.ptr, id.len));
}

// null without a card.
pub fn output(buf: []u8) ?[]const u8 {
    const n = api().sound.output(buf.ptr, buf.len);
    return if (n < 0) null else buf[0..@intCast(n)];
}

// The index-th output, null past the last.
pub fn outputInfo(index: u32) ?DeviceInfo {
    var out: DeviceInfo = .{};
    return if (api().sound.output_info(index, &out)) out else null;
}

// A kind (abi.sound_output) in words.
pub fn outputName(kind: u32) []const u8 {
    return switch (kind) {
        abi.sound_output.both => "Speakers and headphones",
        abi.sound_output.headphones => "Headphones only",
        abi.sound_output.speakers => "Speakers only",
        abi.sound_output.usb => "USB",
        else => "Output",
    };
}

// 0-100; null without a card.
pub fn volume() ?u32 {
    const v = api().sound.volume();
    return if (v < 0) null else @intCast(v);
}
