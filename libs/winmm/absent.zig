// DEVICES ZDOS HASN'T: MIDI in, mixers, recording (none counted,
// opening one MMSYSERR_BADDEVICEID, any handle invalid); MIDI's and
// MCI's error texts; DefDriverProc's answers
const std = @import("std");
const zdos = @import("zdos");
const w = zdos.win32;
const cc = w.cc;
const UINT = w.UINT;
const BOOL = w.BOOL;
const HANDLE = w.HANDLE;
const MMRESULT = u32;

const MMSYSERR_BADDEVICEID = 2;
const MMSYSERR_INVALHANDLE = 5;
const MMSYSERR_NODRIVER = 6;
const MMSYSERR_INVALPARAM = 11;

// MIDI IN

pub fn midiInOpen(out: ?*HANDLE, _: UINT, _: usize, _: usize, _: u32) callconv(cc) MMRESULT {
    if (out) |o| o.* = 0;
    return MMSYSERR_BADDEVICEID;
}

pub fn midiInClose(_: HANDLE) callconv(cc) MMRESULT {
    return MMSYSERR_INVALHANDLE;
}

pub fn midiInReset(_: HANDLE) callconv(cc) MMRESULT {
    return MMSYSERR_INVALHANDLE;
}

pub fn midiInStart(_: HANDLE) callconv(cc) MMRESULT {
    return MMSYSERR_INVALHANDLE;
}

pub fn midiInStop(_: HANDLE) callconv(cc) MMRESULT {
    return MMSYSERR_INVALHANDLE;
}

pub fn midiInAddBuffer(_: HANDLE, _: ?*anyopaque, _: UINT) callconv(cc) MMRESULT {
    return MMSYSERR_INVALHANDLE;
}

pub fn midiInPrepareHeader(_: HANDLE, _: ?*anyopaque, _: UINT) callconv(cc) MMRESULT {
    return MMSYSERR_INVALHANDLE;
}

pub fn midiInUnprepareHeader(_: HANDLE, _: ?*anyopaque, _: UINT) callconv(cc) MMRESULT {
    return MMSYSERR_INVALHANDLE;
}

pub fn midiInGetDevCapsW(_: usize, _: ?*anyopaque, _: UINT) callconv(cc) MMRESULT {
    return MMSYSERR_BADDEVICEID;
}

pub fn midiInGetDevCapsA(_: usize, _: ?*anyopaque, _: UINT) callconv(cc) MMRESULT {
    return MMSYSERR_BADDEVICEID;
}

pub fn midiInGetID(_: HANDLE, _: ?*UINT) callconv(cc) MMRESULT {
    return MMSYSERR_INVALHANDLE;
}

pub fn midiInMessage(_: HANDLE, _: UINT, _: usize, _: usize) callconv(cc) MMRESULT {
    return MMSYSERR_INVALHANDLE;
}

// MIDI's error texts

fn midiText(e: MMRESULT) []const u8 {
    return switch (e) {
        0 => "The command was successful.",
        MMSYSERR_BADDEVICEID => "There is no MIDI device.",
        MMSYSERR_INVALHANDLE => "The handle is not valid.",
        64 => "The header was not prepared.", // MIDIERR_UNPREPARED
        65 => "The data is still playing.", // MIDIERR_STILLPLAYING
        else => "Unknown error.",
    };
}

fn giveText(t: []const u8, out: ?[*]u8, n: UINT, wide: bool) MMRESULT {
    const o = out orelse return MMSYSERR_INVALPARAM;
    if (n == 0) return MMSYSERR_INVALPARAM;
    if (wide) {
        const p: [*]u16 = @ptrCast(@alignCast(o));
        const k = w.toWide(t, p[0 .. n - 1]);
        p[k] = 0;
    } else {
        const k = @min(t.len, n - 1);
        @memcpy(o[0..k], t[0..k]);
        o[k] = 0;
    }
    return 0;
}

pub fn midiOutGetErrorTextA(e: MMRESULT, out: ?[*]u8, n: UINT) callconv(cc) MMRESULT {
    return giveText(midiText(e), out, n, false);
}

pub fn midiOutGetErrorTextW(e: MMRESULT, out: ?[*]u16, n: UINT) callconv(cc) MMRESULT {
    return giveText(midiText(e), @ptrCast(out), n, true);
}

pub fn midiInGetErrorTextA(e: MMRESULT, out: ?[*]u8, n: UINT) callconv(cc) MMRESULT {
    return giveText(midiText(e), out, n, false);
}

pub fn midiInGetErrorTextW(e: MMRESULT, out: ?[*]u16, n: UINT) callconv(cc) MMRESULT {
    return giveText(midiText(e), @ptrCast(out), n, true);
}

// MIXERS: none (by a handle: an invalid one; by a device: none there)

const MIXER_OBJECTF_HANDLE: u32 = 0x80000000;

fn mixerAnswer(flags: u32) MMRESULT {
    return if (flags & MIXER_OBJECTF_HANDLE != 0) MMSYSERR_INVALHANDLE else MMSYSERR_BADDEVICEID;
}

pub fn mixerGetID(_: HANDLE, id: ?*UINT, flags: u32) callconv(cc) MMRESULT {
    if (id) |p| p.* = 0;
    return if (flags & MIXER_OBJECTF_HANDLE != 0) MMSYSERR_INVALHANDLE else MMSYSERR_NODRIVER;
}

pub fn mixerGetDevCapsW(_: usize, _: ?*anyopaque, _: UINT) callconv(cc) MMRESULT {
    return MMSYSERR_BADDEVICEID;
}

pub fn mixerGetLineInfoW(_: HANDLE, _: ?*anyopaque, flags: u32) callconv(cc) MMRESULT {
    return mixerAnswer(flags);
}

pub fn mixerGetLineControlsW(_: HANDLE, _: ?*anyopaque, flags: u32) callconv(cc) MMRESULT {
    return mixerAnswer(flags);
}

pub fn mixerGetControlDetailsW(_: HANDLE, _: ?*anyopaque, flags: u32) callconv(cc) MMRESULT {
    return mixerAnswer(flags);
}

pub fn mixerMessage(_: HANDLE, _: UINT, _: usize, _: usize) callconv(cc) MMRESULT {
    return MMSYSERR_INVALHANDLE;
}

// RECORDING

pub fn waveInMessage(_: HANDLE, _: UINT, _: usize, _: usize) callconv(cc) MMRESULT {
    return MMSYSERR_INVALHANDLE;
}

// MCI'S ERRORS: a text per MCIERR_ code (MCIERR_BASE 256 up); false
// for a code it doesn't know

pub fn mciText(e: u32) ?[]const u8 {
    return switch (e) {
        0 => "The command was carried out.",
        257 => "The MCI device ID is not valid.",
        259 => "The device does not know this command parameter.",
        261 => "The device does not know this command.",
        262 => "The media device has a problem.",
        263 => "The device is not open or MCI does not know it.",
        264 => "There is not enough memory for this.",
        265 => "The device name is in use already.",
        266 => "The device's driver could not be loaded.",
        267 => "The command string is empty.",
        268 => "The output string was too long for its buffer.",
        270 => "A number in the command is not valid.",
        273 => "The command needs a parameter.",
        274 => "The MCI device does not support this command.",
        275 => "The file was not found.",
        276 => "The device is not ready.",
        277 => "MCI had an internal error.",
        278 => "The device's driver had an error.",
        279 => "The command can't be used with all.",
        281 => "No device type is known for the file's extension.",
        282 => "A parameter's value is outside its range.",
        289 => "The alias is in use already.",
        293 => "The time format is not known.",
        294 => "A closing quote is missing.",
        296 => "The file is not in a format the device knows.",
        297 => "The parameter block is missing.",
        304 => "The device needs a file name.",
        306 => "The device is not installed.",
        else => null,
    };
}

pub fn mciGetErrorStringA(e: u32, out: ?[*]u8, n: UINT) callconv(cc) BOOL {
    const t = mciText(e) orelse return 0;
    return @intFromBool(giveText(t, out, n, false) == 0);
}

// INSTALLABLE DRIVERS: DefDriverProc's answers (loading, opening
// and enabling succeed; configuring isn't offered)
pub fn DefDriverProc(_: usize, _: HANDLE, msg: UINT, _: isize, _: isize) callconv(cc) isize {
    return switch (msg) {
        1...6 => 1, // DRV_LOAD ... DRV_FREE
        9, 10 => 1, // DRV_INSTALL, DRV_REMOVE: DRVCNF_OK
        else => 0, // DRV_QUERYCONFIGURE, DRV_CONFIGURE: none
    };
}
