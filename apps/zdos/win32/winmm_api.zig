// WINMM.ZDL's export table (MSACM32's too), in
// libs/winmm/exports.def's order (the library checks it)
const w = @import("win32.zig");
const cc = w.cc;
const BOOL = w.BOOL;
const UINT = w.UINT;
const HANDLE = w.HANDLE;
const HWND = w.HWND;
const MMRESULT = u32;
const DWORD = w.DWORD;

pub const WAVEFORMATEX = extern struct {
    wFormatTag: u16,
    nChannels: u16,
    nSamplesPerSec: u32,
    nAvgBytesPerSec: u32,
    nBlockAlign: u16,
    wBitsPerSample: u16,
    cbSize: u16,
};

// MSACM32's stream header; the driver's part 10 DWORDs (15 on 64-bit)
pub const ACMSTREAMHEADER = extern struct {
    cbStruct: u32,
    fdwStatus: u32,
    dwUser: usize,
    pbSrc: ?[*]u8,
    cbSrcLength: u32,
    cbSrcLengthUsed: u32,
    dwSrcUser: usize,
    pbDst: ?[*]u8,
    cbDstLength: u32,
    cbDstLengthUsed: u32,
    dwDstUser: usize,
    dwReservedDriver: [if (@sizeOf(usize) == 8) 15 else 10]u32,
};

pub const WAVEHDR = extern struct {
    lpData: ?[*]u8,
    dwBufferLength: u32,
    dwBytesRecorded: u32,
    dwUser: usize,
    dwFlags: u32,
    dwLoops: u32,
    lpNext: ?*WAVEHDR,
    reserved: usize,
};

// A MIDI buffer: system exclusive bytes, or a stream's events
pub const MIDIHDR = extern struct {
    lpData: ?[*]u8,
    dwBufferLength: u32,
    dwBytesRecorded: u32,
    dwUser: usize,
    dwFlags: u32,
    lpNext: ?*MIDIHDR,
    reserved: usize,
    dwOffset: u32,
    dwReserved: [8]usize,
};

pub const WAVEOUTCAPSW = extern struct { wMid: u16, wPid: u16, vDriverVersion: u32, szPname: [32]u16, dwFormats: u32, wChannels: u16, wReserved1: u16, dwSupport: u32 };
pub const WAVEOUTCAPSA = extern struct { wMid: u16, wPid: u16, vDriverVersion: u32, szPname: [32]u8, dwFormats: u32, wChannels: u16, wReserved1: u16, dwSupport: u32 };
pub const MMTIME = extern struct { wType: u32, u: u32, extra: u32 = 0 };
pub const TIMECAPS = extern struct { wPeriodMin: u32, wPeriodMax: u32 };
pub const TIMECALLBACK = *const fn (UINT, UINT, usize, usize, usize) callconv(cc) void;

// MMIO's file information and RIFF chunk
pub const MMIOINFO = extern struct {
    dwFlags: u32,
    fccIOProc: u32,
    pIOProc: usize,
    wErrorRet: UINT,
    htask: usize,
    cchBuffer: i32,
    pchBuffer: ?[*]u8,
    pchNext: ?[*]u8,
    pchEndRead: ?[*]u8,
    pchEndWrite: ?[*]u8,
    lBufOffset: i32,
    lDiskOffset: i32,
    adwInfo: [3]u32,
    dwReserved1: u32,
    dwReserved2: u32,
    hmmio: usize,
};

// LPMMIOPROC: (MMIOINFO *, message, lParam1, lParam2)
pub const IOPROC = *const fn (?*MMIOINFO, UINT, isize, isize) callconv(cc) isize;

pub const MMCKINFO = extern struct { ckid: u32, cksize: u32, fccType: u32, dwDataOffset: u32, dwFlags: u32 };

pub const Api = extern struct {
    slots: usize,

    // WINMM
    DefDriverProc: *const fn (usize, HANDLE, UINT, isize, isize) callconv(cc) isize,
    PlaySoundA: *const fn (?[*:0]const u8, HANDLE, u32) callconv(cc) BOOL,
    PlaySoundW: *const fn (?[*:0]const u16, HANDLE, u32) callconv(cc) BOOL,
    auxGetDevCapsA: *const fn (usize, ?*anyopaque, UINT) callconv(cc) MMRESULT,
    auxGetNumDevs: *const fn () callconv(cc) UINT,
    auxSetVolume: *const fn (UINT, u32) callconv(cc) MMRESULT,
    joyGetDevCapsA: *const fn (usize, ?*anyopaque, UINT) callconv(cc) MMRESULT,
    joyGetDevCapsW: *const fn (usize, ?*anyopaque, UINT) callconv(cc) MMRESULT,
    joyGetNumDevs: *const fn () callconv(cc) UINT,
    joyGetPos: *const fn (UINT, ?*anyopaque) callconv(cc) MMRESULT,
    joyGetPosEx: *const fn (UINT, ?*anyopaque) callconv(cc) MMRESULT,
    mciGetDeviceIDA: *const fn (?[*:0]const u8) callconv(cc) u32,
    mciGetDeviceIDW: *const fn (?[*:0]const u16) callconv(cc) u32,
    mciGetErrorStringA: *const fn (u32, ?[*]u8, UINT) callconv(cc) BOOL,
    mciGetErrorStringW: *const fn (u32, ?[*]u16, UINT) callconv(cc) BOOL,
    mciSendCommandA: *const fn (UINT, UINT, usize, usize) callconv(cc) u32,
    mciSendCommandW: *const fn (UINT, UINT, usize, usize) callconv(cc) u32,
    mciSendStringA: *const fn (?[*:0]const u8, ?[*]u8, UINT, HWND) callconv(cc) u32,
    mciSendStringW: *const fn (?[*:0]const u16, ?[*]u16, UINT, HWND) callconv(cc) u32,
    midiInAddBuffer: *const fn (HANDLE, ?*anyopaque, UINT) callconv(cc) MMRESULT,
    midiInClose: *const fn (HANDLE) callconv(cc) MMRESULT,
    midiInGetDevCapsA: *const fn (usize, ?*anyopaque, UINT) callconv(cc) MMRESULT,
    midiInGetDevCapsW: *const fn (usize, ?*anyopaque, UINT) callconv(cc) MMRESULT,
    midiInGetErrorTextA: *const fn (MMRESULT, ?[*]u8, UINT) callconv(cc) MMRESULT,
    midiInGetErrorTextW: *const fn (MMRESULT, ?[*]u16, UINT) callconv(cc) MMRESULT,
    midiInGetID: *const fn (HANDLE, ?*UINT) callconv(cc) MMRESULT,
    midiInGetNumDevs: *const fn () callconv(cc) UINT,
    midiInMessage: *const fn (HANDLE, UINT, usize, usize) callconv(cc) MMRESULT,
    midiInOpen: *const fn (?*HANDLE, UINT, usize, usize, u32) callconv(cc) MMRESULT,
    midiInPrepareHeader: *const fn (HANDLE, ?*anyopaque, UINT) callconv(cc) MMRESULT,
    midiInReset: *const fn (HANDLE) callconv(cc) MMRESULT,
    midiInStart: *const fn (HANDLE) callconv(cc) MMRESULT,
    midiInStop: *const fn (HANDLE) callconv(cc) MMRESULT,
    midiInUnprepareHeader: *const fn (HANDLE, ?*anyopaque, UINT) callconv(cc) MMRESULT,
    midiOutCacheDrumPatches: *const fn (HANDLE, UINT, ?*anyopaque, UINT) callconv(cc) MMRESULT,
    midiOutCachePatches: *const fn (HANDLE, UINT, ?*anyopaque, UINT) callconv(cc) MMRESULT,
    midiOutClose: *const fn (HANDLE) callconv(cc) MMRESULT,
    midiOutGetDevCapsA: *const fn (usize, ?*anyopaque, UINT) callconv(cc) MMRESULT,
    midiOutGetDevCapsW: *const fn (usize, ?*anyopaque, UINT) callconv(cc) MMRESULT,
    midiOutGetErrorTextA: *const fn (MMRESULT, ?[*]u8, UINT) callconv(cc) MMRESULT,
    midiOutGetErrorTextW: *const fn (MMRESULT, ?[*]u16, UINT) callconv(cc) MMRESULT,
    midiOutGetID: *const fn (HANDLE, ?*UINT) callconv(cc) MMRESULT,
    midiOutGetNumDevs: *const fn () callconv(cc) UINT,
    midiOutGetVolume: *const fn (HANDLE, ?*u32) callconv(cc) MMRESULT,
    midiOutLongMsg: *const fn (HANDLE, ?*MIDIHDR, UINT) callconv(cc) MMRESULT,
    midiOutMessage: *const fn (HANDLE, UINT, usize, usize) callconv(cc) MMRESULT,
    midiOutOpen: *const fn (?*HANDLE, UINT, usize, usize, u32) callconv(cc) MMRESULT,
    midiOutPrepareHeader: *const fn (HANDLE, ?*MIDIHDR, UINT) callconv(cc) MMRESULT,
    midiOutReset: *const fn (HANDLE) callconv(cc) MMRESULT,
    midiOutSetVolume: *const fn (HANDLE, u32) callconv(cc) MMRESULT,
    midiOutShortMsg: *const fn (HANDLE, u32) callconv(cc) MMRESULT,
    midiOutUnprepareHeader: *const fn (HANDLE, ?*MIDIHDR, UINT) callconv(cc) MMRESULT,
    midiStreamClose: *const fn (HANDLE) callconv(cc) MMRESULT,
    midiStreamOpen: *const fn (?*HANDLE, ?*UINT, u32, usize, usize, u32) callconv(cc) MMRESULT,
    midiStreamOut: *const fn (HANDLE, ?*MIDIHDR, UINT) callconv(cc) MMRESULT,
    midiStreamPause: *const fn (HANDLE) callconv(cc) MMRESULT,
    midiStreamPosition: *const fn (HANDLE, ?*MMTIME, UINT) callconv(cc) MMRESULT,
    midiStreamProperty: *const fn (HANDLE, ?*anyopaque, u32) callconv(cc) MMRESULT,
    midiStreamRestart: *const fn (HANDLE) callconv(cc) MMRESULT,
    midiStreamStop: *const fn (HANDLE) callconv(cc) MMRESULT,
    mixerClose: *const fn (HANDLE) callconv(cc) MMRESULT,
    mixerGetControlDetailsA: *const fn (HANDLE, ?*anyopaque, u32) callconv(cc) MMRESULT,
    mixerGetControlDetailsW: *const fn (HANDLE, ?*anyopaque, u32) callconv(cc) MMRESULT,
    mixerGetDevCapsA: *const fn (usize, ?*anyopaque, UINT) callconv(cc) MMRESULT,
    mixerGetDevCapsW: *const fn (usize, ?*anyopaque, UINT) callconv(cc) MMRESULT,
    mixerGetID: *const fn (HANDLE, ?*UINT, u32) callconv(cc) MMRESULT,
    mixerGetLineControlsA: *const fn (HANDLE, ?*anyopaque, u32) callconv(cc) MMRESULT,
    mixerGetLineControlsW: *const fn (HANDLE, ?*anyopaque, u32) callconv(cc) MMRESULT,
    mixerGetLineInfoA: *const fn (HANDLE, ?*anyopaque, u32) callconv(cc) MMRESULT,
    mixerGetLineInfoW: *const fn (HANDLE, ?*anyopaque, u32) callconv(cc) MMRESULT,
    mixerGetNumDevs: *const fn () callconv(cc) UINT,
    mixerMessage: *const fn (HANDLE, UINT, usize, usize) callconv(cc) MMRESULT,
    mixerOpen: *const fn (?*HANDLE, UINT, usize, usize, u32) callconv(cc) MMRESULT,
    mixerSetControlDetails: *const fn (HANDLE, ?*anyopaque, u32) callconv(cc) MMRESULT,
    mmioAdvance: *const fn (usize, ?*MMIOINFO, UINT) callconv(cc) MMRESULT,
    mmioAscend: *const fn (usize, ?*MMCKINFO, UINT) callconv(cc) u32,
    mmioClose: *const fn (usize, UINT) callconv(cc) u32,
    mmioCreateChunk: *const fn (usize, ?*MMCKINFO, UINT) callconv(cc) u32,
    mmioDescend: *const fn (usize, ?*MMCKINFO, ?*const MMCKINFO, UINT) callconv(cc) u32,
    mmioFlush: *const fn (usize, UINT) callconv(cc) MMRESULT,
    mmioGetInfo: *const fn (usize, ?*MMIOINFO, UINT) callconv(cc) MMRESULT,
    mmioInstallIOProcA: *const fn (u32, ?IOPROC, u32) callconv(cc) ?IOPROC,
    mmioInstallIOProcW: *const fn (u32, ?IOPROC, u32) callconv(cc) ?IOPROC,
    mmioOpenA: *const fn (?[*:0]const u8, ?*MMIOINFO, u32) callconv(cc) usize,
    mmioOpenW: *const fn (?[*:0]const u16, ?*MMIOINFO, u32) callconv(cc) usize,
    mmioRead: *const fn (usize, ?[*]u8, i32) callconv(cc) i32,
    mmioRenameA: *const fn (?[*:0]const u8, ?[*:0]const u8, ?*const MMIOINFO, u32) callconv(cc) MMRESULT,
    mmioRenameW: *const fn (?[*:0]const u16, ?[*:0]const u16, ?*const MMIOINFO, u32) callconv(cc) MMRESULT,
    mmioSeek: *const fn (usize, i32, i32) callconv(cc) i32,
    mmioSendMessage: *const fn (usize, UINT, isize, isize) callconv(cc) isize,
    mmioSetBuffer: *const fn (usize, ?[*]u8, i32, UINT) callconv(cc) MMRESULT,
    mmioSetInfo: *const fn (usize, ?*const MMIOINFO, UINT) callconv(cc) MMRESULT,
    mmioStringToFOURCCA: *const fn (?[*:0]const u8, UINT) callconv(cc) u32,
    mmioStringToFOURCCW: *const fn (?[*:0]const u16, UINT) callconv(cc) u32,
    mmioWrite: *const fn (usize, ?[*]const u8, i32) callconv(cc) i32,
    sndPlaySoundA: *const fn (?[*:0]const u8, u32) callconv(cc) BOOL,
    sndPlaySoundW: *const fn (?[*:0]const u16, u32) callconv(cc) BOOL,
    timeBeginPeriod: *const fn (UINT) callconv(cc) MMRESULT,
    timeEndPeriod: *const fn (UINT) callconv(cc) MMRESULT,
    timeGetDevCaps: *const fn (?*TIMECAPS, UINT) callconv(cc) MMRESULT,
    timeGetSystemTime: *const fn (?*MMTIME, UINT) callconv(cc) MMRESULT,
    timeGetTime: *const fn () callconv(cc) u32,
    timeKillEvent: *const fn (UINT) callconv(cc) MMRESULT,
    timeSetEvent: *const fn (UINT, UINT, usize, usize, UINT) callconv(cc) MMRESULT,
    waveInAddBuffer: *const fn (HANDLE, ?*WAVEHDR, UINT) callconv(cc) MMRESULT,
    waveInClose: *const fn (HANDLE) callconv(cc) MMRESULT,
    waveInGetDevCapsA: *const fn (usize, ?*anyopaque, UINT) callconv(cc) MMRESULT,
    waveInGetDevCapsW: *const fn (usize, ?*anyopaque, UINT) callconv(cc) MMRESULT,
    waveInGetErrorTextA: *const fn (MMRESULT, ?[*]u8, UINT) callconv(cc) MMRESULT,
    waveInGetErrorTextW: *const fn (MMRESULT, ?[*]u16, UINT) callconv(cc) MMRESULT,
    waveInGetNumDevs: *const fn () callconv(cc) UINT,
    waveInMessage: *const fn (HANDLE, UINT, usize, usize) callconv(cc) MMRESULT,
    waveInOpen: *const fn (?*HANDLE, UINT, ?*const anyopaque, usize, usize, u32) callconv(cc) MMRESULT,
    waveInPrepareHeader: *const fn (HANDLE, ?*WAVEHDR, UINT) callconv(cc) MMRESULT,
    waveInReset: *const fn (HANDLE) callconv(cc) MMRESULT,
    waveInStart: *const fn (HANDLE) callconv(cc) MMRESULT,
    waveInStop: *const fn (HANDLE) callconv(cc) MMRESULT,
    waveInUnprepareHeader: *const fn (HANDLE, ?*WAVEHDR, UINT) callconv(cc) MMRESULT,
    waveOutBreakLoop: *const fn (HANDLE) callconv(cc) MMRESULT,
    waveOutClose: *const fn (HANDLE) callconv(cc) MMRESULT,
    waveOutGetDevCapsA: *const fn (usize, ?*WAVEOUTCAPSA, UINT) callconv(cc) MMRESULT,
    waveOutGetDevCapsW: *const fn (usize, ?*WAVEOUTCAPSW, UINT) callconv(cc) MMRESULT,
    waveOutGetErrorTextA: *const fn (MMRESULT, ?[*]u8, UINT) callconv(cc) MMRESULT,
    waveOutGetErrorTextW: *const fn (MMRESULT, ?[*]u16, UINT) callconv(cc) MMRESULT,
    waveOutGetID: *const fn (HANDLE, ?*UINT) callconv(cc) MMRESULT,
    waveOutGetNumDevs: *const fn () callconv(cc) UINT,
    waveOutGetPosition: *const fn (HANDLE, ?*MMTIME, UINT) callconv(cc) MMRESULT,
    waveOutGetVolume: *const fn (HANDLE, ?*u32) callconv(cc) MMRESULT,
    waveOutMessage: *const fn (HANDLE, UINT, usize, usize) callconv(cc) MMRESULT,
    waveOutOpen: *const fn (?*HANDLE, UINT, ?*align(1) const WAVEFORMATEX, usize, usize, u32) callconv(cc) MMRESULT,
    waveOutPause: *const fn (HANDLE) callconv(cc) MMRESULT,
    waveOutPrepareHeader: *const fn (HANDLE, ?*WAVEHDR, UINT) callconv(cc) MMRESULT,
    waveOutReset: *const fn (HANDLE) callconv(cc) MMRESULT,
    waveOutRestart: *const fn (HANDLE) callconv(cc) MMRESULT,
    waveOutSetVolume: *const fn (HANDLE, u32) callconv(cc) MMRESULT,
    waveOutUnprepareHeader: *const fn (HANDLE, ?*WAVEHDR, UINT) callconv(cc) MMRESULT,
    waveOutWrite: *const fn (HANDLE, ?*WAVEHDR, UINT) callconv(cc) MMRESULT,

    // MSACM32
    acmDriverClose: *const fn (usize, DWORD) callconv(cc) MMRESULT,
    acmDriverDetailsA: *const fn (usize, ?*ACMDRIVERDETAILSA, DWORD) callconv(cc) MMRESULT,
    acmDriverDetailsW: *const fn (usize, ?*ACMDRIVERDETAILSW, DWORD) callconv(cc) MMRESULT,
    acmDriverEnum: *const fn (?*const anyopaque, usize, DWORD) callconv(cc) MMRESULT,
    acmDriverID: *const fn (usize, ?*usize, DWORD) callconv(cc) MMRESULT,
    acmDriverOpen: *const fn (?*usize, usize, DWORD) callconv(cc) MMRESULT,
    acmFilterEnumA: *const fn (usize, ?*anyopaque, ?*const anyopaque, usize, DWORD) callconv(cc) MMRESULT,
    acmFilterEnumW: *const fn (usize, ?*anyopaque, ?*const anyopaque, usize, DWORD) callconv(cc) MMRESULT,
    acmFormatDetailsA: *const fn (usize, ?*ACMFORMATDETAILSA, DWORD) callconv(cc) MMRESULT,
    acmFormatDetailsW: *const fn (usize, ?*ACMFORMATDETAILSW, DWORD) callconv(cc) MMRESULT,
    acmFormatEnumA: *const fn (usize, ?*ACMFORMATDETAILSA, ?*const anyopaque, usize, DWORD) callconv(cc) MMRESULT,
    acmFormatEnumW: *const fn (usize, ?*ACMFORMATDETAILSW, ?*const anyopaque, usize, DWORD) callconv(cc) MMRESULT,
    acmFormatSuggest: *const fn (usize, ?*const WAVEFORMATEX, ?*WAVEFORMATEX, DWORD, DWORD) callconv(cc) MMRESULT,
    acmFormatTagDetailsA: *const fn (usize, ?*ACMFORMATTAGDETAILSA, DWORD) callconv(cc) MMRESULT,
    acmFormatTagDetailsW: *const fn (usize, ?*ACMFORMATTAGDETAILSW, DWORD) callconv(cc) MMRESULT,
    acmFormatTagEnumA: *const fn (usize, ?*ACMFORMATTAGDETAILSA, ?*const anyopaque, usize, DWORD) callconv(cc) MMRESULT,
    acmFormatTagEnumW: *const fn (usize, ?*ACMFORMATTAGDETAILSW, ?*const anyopaque, usize, DWORD) callconv(cc) MMRESULT,
    acmGetVersion: *const fn () callconv(cc) DWORD,
    acmMetrics: *const fn (usize, u32, ?*anyopaque) callconv(cc) MMRESULT,
    acmStreamClose: *const fn (usize, DWORD) callconv(cc) MMRESULT,
    acmStreamConvert: *const fn (usize, ?*ACMSTREAMHEADER, DWORD) callconv(cc) MMRESULT,
    acmStreamOpen: *const fn (?*usize, usize, ?*const WAVEFORMATEX, ?*const WAVEFORMATEX, ?*const anyopaque, usize, usize, DWORD) callconv(cc) MMRESULT,
    acmStreamPrepareHeader: *const fn (usize, ?*ACMSTREAMHEADER, DWORD) callconv(cc) MMRESULT,
    acmStreamReset: *const fn (usize, DWORD) callconv(cc) MMRESULT,
    acmStreamSize: *const fn (usize, DWORD, ?*DWORD, DWORD) callconv(cc) MMRESULT,
    acmStreamUnprepareHeader: *const fn (usize, ?*ACMSTREAMHEADER, DWORD) callconv(cc) MMRESULT,
};

// MSACM32'S DETAILS, A and W (T: u8 or u16)
pub fn ACMFORMATTAGDETAILS(comptime T: type) type {
    return extern struct {
        cbStruct: u32,
        dwFormatTagIndex: u32,
        dwFormatTag: u32,
        cbFormatSize: u32,
        fdwSupport: u32,
        cStandardFormats: u32,
        szFormatTag: [48]T,
    };
}

pub fn ACMFORMATDETAILS(comptime T: type) type {
    return extern struct {
        cbStruct: u32,
        dwFormatIndex: u32,
        dwFormatTag: u32,
        fdwSupport: u32,
        pwfx: ?*WAVEFORMATEX,
        cbwfx: u32,
        szFormat: [128]T,
    };
}

pub fn ACMDRIVERDETAILS(comptime T: type) type {
    return extern struct {
        cbStruct: u32,
        fccType: u32,
        fccComp: u32,
        wMid: u16,
        wPid: u16,
        vdwACM: u32,
        vdwDriver: u32,
        fdwSupport: u32,
        cFormatTags: u32,
        cFilterTags: u32,
        hicon: HANDLE,
        szShortName: [32]T,
        szLongName: [128]T,
        szCopyright: [80]T,
        szLicensing: [128]T,
        szFeatures: [512]T,
    };
}

pub const ACMFORMATTAGDETAILSA = ACMFORMATTAGDETAILS(u8);
pub const ACMFORMATTAGDETAILSW = ACMFORMATTAGDETAILS(u16);
pub const ACMFORMATDETAILSA = ACMFORMATDETAILS(u8);
pub const ACMFORMATDETAILSW = ACMFORMATDETAILS(u16);
pub const ACMDRIVERDETAILSA = ACMDRIVERDETAILS(u8);
pub const ACMDRIVERDETAILSW = ACMDRIVERDETAILS(u16);

comptime {
    const std = @import("std");
    const p = @sizeOf(usize);
    std.debug.assert(@sizeOf(ACMFORMATTAGDETAILSA) == 72 and @sizeOf(ACMFORMATTAGDETAILSW) == 120);
    std.debug.assert(@sizeOf(ACMFORMATDETAILSA) == if (p == 8) 160 else 152);
    std.debug.assert(@sizeOf(ACMFORMATDETAILSW) == if (p == 8) 288 else 280);
    std.debug.assert(@sizeOf(ACMDRIVERDETAILSA) == if (p == 8) 928 else 920);
    std.debug.assert(@sizeOf(ACMDRIVERDETAILSW) == if (p == 8) 1808 else 1800);
    std.debug.assert(@sizeOf(MMIOINFO) == if (p == 8) 112 else 72);
}
