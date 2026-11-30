// TELEPHONY (TAPI32): no telephone lines, as on a PC without a modem;
// programs start TAPI and find none.
const w = @import("zdos").win32;
const cc = w.cc;
const HANDLE = w.HANDLE;
const DWORD = w.DWORD;
const PV = ?*anyopaque;
const CA = ?[*:0]const u8;
const CW = ?[*:0]const u16;

const LINEERR_BADDEVICEID: DWORD = 0x80000002;
const LINEERR_INVALAPPHANDLE: DWORD = 0x80000014;
const LINEERR_INVALCALLHANDLE: DWORD = 0x80000018;
const LINEERR_INVALLINEHANDLE: DWORD = 0x8000002B;
const LINEERR_INVALPOINTER: DWORD = 0x80000035;

const line_app: usize = 0x7A41; // the one HLINEAPP handed out

pub fn lineInitialize(app: ?*usize, _: HANDLE, _: PV, _: CA, devices: ?*DWORD) callconv(cc) DWORD {
    const a = app orelse return LINEERR_INVALPOINTER;
    const n = devices orelse return LINEERR_INVALPOINTER;
    a.* = line_app;
    n.* = 0;
    return 0;
}

pub fn lineShutdown(app: usize) callconv(cc) DWORD {
    return if (app == line_app) 0 else LINEERR_INVALAPPHANDLE;
}

// Every device number is out of range: there are none
pub fn lineNegotiateAPIVersion(_: usize, _: DWORD, _: DWORD, _: DWORD, _: ?*DWORD, _: PV) callconv(cc) DWORD {
    return LINEERR_BADDEVICEID;
}

pub fn lineGetDevCaps(_: usize, _: DWORD, _: DWORD, _: DWORD, _: PV) callconv(cc) DWORD {
    return LINEERR_BADDEVICEID;
}

pub fn lineOpen(_: usize, _: DWORD, _: ?*usize, _: DWORD, _: DWORD, _: usize, _: DWORD, _: DWORD, _: PV) callconv(cc) DWORD {
    return LINEERR_BADDEVICEID;
}

pub fn lineTranslateAddress(_: usize, _: DWORD, _: DWORD, _: CA, _: DWORD, _: DWORD, _: PV) callconv(cc) DWORD {
    return LINEERR_BADDEVICEID;
}

// No line was opened, so no line or call handle is good
pub fn lineClose(_: usize) callconv(cc) DWORD {
    return LINEERR_INVALLINEHANDLE;
}

pub fn lineMakeCall(_: usize, _: ?*usize, _: CA, _: DWORD, _: PV) callconv(cc) DWORD {
    return LINEERR_INVALLINEHANDLE;
}

pub fn lineGetID(_: usize, _: DWORD, _: usize, _: DWORD, _: PV, _: CA) callconv(cc) DWORD {
    return LINEERR_INVALLINEHANDLE;
}

pub fn lineAnswer(_: usize, _: CA, _: DWORD) callconv(cc) DWORD {
    return LINEERR_INVALCALLHANDLE;
}

pub fn lineDrop(_: usize, _: CA, _: DWORD) callconv(cc) DWORD {
    return LINEERR_INVALCALLHANDLE;
}

pub fn lineDeallocateCall(_: usize) callconv(cc) DWORD {
    return LINEERR_INVALCALLHANDLE;
}

pub fn lineGetCallStatus(_: usize, _: PV) callconv(cc) DWORD {
    return LINEERR_INVALCALLHANDLE;
}

// the A names tapi32 also exports:
pub const lineGetDevCapsA = lineGetDevCaps;
pub const lineOpenA = lineOpen;
pub const lineMakeCallA = lineMakeCall;
pub const lineGetIDA = lineGetID;
pub const lineTranslateAddressA = lineTranslateAddress;

// TAPI 2.0's start and the W forms (no lines either way)
pub fn lineInitializeExA(app: ?*usize, _: HANDLE, _: PV, _: CA, devices: ?*DWORD, version: ?*DWORD, _: PV) callconv(cc) DWORD {
    const r = lineInitialize(app, 0, null, null, devices);
    if (r == 0) if (version) |v| {
        if (v.* == 0 or v.* > 0x00030001) v.* = 0x00030001;
    };
    return r;
}

pub fn lineInitializeExW(app: ?*usize, inst: HANDLE, cb: PV, _: CW, devices: ?*DWORD, version: ?*DWORD, params: PV) callconv(cc) DWORD {
    return lineInitializeExA(app, inst, cb, null, devices, version, params);
}

pub fn lineGetDevCapsW(_: usize, _: DWORD, _: DWORD, _: DWORD, _: PV) callconv(cc) DWORD {
    return LINEERR_BADDEVICEID;
}

pub fn lineOpenW(_: usize, _: DWORD, _: ?*usize, _: DWORD, _: DWORD, _: usize, _: DWORD, _: DWORD, _: PV) callconv(cc) DWORD {
    return LINEERR_BADDEVICEID;
}

pub fn lineTranslateAddressW(_: usize, _: DWORD, _: DWORD, _: CW, _: DWORD, _: DWORD, _: PV) callconv(cc) DWORD {
    return LINEERR_BADDEVICEID;
}

pub fn lineMakeCallW(_: usize, _: ?*usize, _: CW, _: DWORD, _: PV) callconv(cc) DWORD {
    return LINEERR_INVALLINEHANDLE;
}

pub fn lineGetIDW(_: usize, _: DWORD, _: usize, _: DWORD, _: PV, _: CW) callconv(cc) DWORD {
    return LINEERR_INVALLINEHANDLE;
}
