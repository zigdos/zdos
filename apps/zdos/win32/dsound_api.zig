// DSOUND.ZDL's export table, in libs/dsound/exports.def's order
// (the library checks it)
const ole = @import("ole_api.zig");
const w = @import("win32.zig");
const cc = w.cc;
const B = w.BOOL;
const D = w.DWORD;
const HR = ole.HRESULT;
const GUID = ole.GUID;
const P = ?*anyopaque;

// The enumerations' callbacks: device, description, module, context
pub const ENUMA = ?*const fn (?*const GUID, ?[*:0]const u8, ?[*:0]const u8, P) callconv(cc) B;
pub const ENUMW = ?*const fn (?*const GUID, ?[*:0]const u16, ?[*:0]const u16, P) callconv(cc) B;

pub const D3DVECTOR = extern struct { x: f32 = 0, y: f32 = 0, z: f32 = 0 };

// DSCAPS: the device; 24 words
pub const DSCAPS = extern struct {
    dwSize: D,
    dwFlags: D,
    dwMinSecondarySampleRate: D,
    dwMaxSecondarySampleRate: D,
    dwPrimaryBuffers: D,
    // hardware's mixing, 3D buffers and memory: none here
    hw: [12]D,
    dwTotalHwMemBytes: D,
    dwFreeHwMemBytes: D,
    dwMaxContigFreeHwMemBytes: D,
    dwUnlockTransferRateHwBuffers: D,
    dwPlayCpuOverheadSwBuffers: D,
    dwReserved1: D,
    dwReserved2: D,
};

// DSBUFFERDESC: DirectX 7's (DSBUFFERDESC1) ends before the 3D
// algorithm
pub const DSBUFFERDESC = extern struct {
    dwSize: D,
    dwFlags: D,
    dwBufferBytes: D,
    dwReserved: D,
    lpwfxFormat: ?[*]const u8,
    guid3DAlgorithm: GUID,
};
pub const DSBUFFERDESC1_SIZE = @offsetOf(DSBUFFERDESC, "guid3DAlgorithm");

pub const DSBCAPS = extern struct {
    dwSize: D,
    dwFlags: D,
    dwBufferBytes: D,
    dwUnlockTransferRate: D,
    dwPlayCpuOverhead: D,
};

pub const DSBPOSITIONNOTIFY = extern struct { dwOffset: D, hEventNotify: w.HANDLE };

pub const DS3DBUFFER = extern struct {
    dwSize: D,
    vPosition: D3DVECTOR,
    vVelocity: D3DVECTOR,
    dwInsideConeAngle: D,
    dwOutsideConeAngle: D,
    vConeOrientation: D3DVECTOR,
    lConeOutsideVolume: i32,
    flMinDistance: f32,
    flMaxDistance: f32,
    dwMode: D,
};

pub const DS3DLISTENER = extern struct {
    dwSize: D,
    vPosition: D3DVECTOR,
    vVelocity: D3DVECTOR,
    flDistanceFactor: f32,
    flRolloffFactor: f32,
    flDopplerFactor: f32,
    vOrientFront: D3DVECTOR,
    vOrientTop: D3DVECTOR,
};

pub const Api = extern struct {
    slots: usize,

    // DSOUND
    DirectSoundCreate: *const fn (?*const GUID, ?*P, P) callconv(cc) HR,
    DirectSoundEnumerateA: *const fn (ENUMA, P) callconv(cc) HR,
    DirectSoundEnumerateW: *const fn (ENUMW, P) callconv(cc) HR,
    DllCanUnloadNow: *const fn () callconv(cc) HR,
    DllGetClassObject: *const fn (?*const GUID, ?*const GUID, ?*P) callconv(cc) HR,
    DirectSoundCaptureCreate: *const fn (?*const GUID, ?*P, P) callconv(cc) HR,
    DirectSoundCaptureEnumerateA: *const fn (ENUMA, P) callconv(cc) HR,
    DirectSoundCaptureEnumerateW: *const fn (ENUMW, P) callconv(cc) HR,
    GetDeviceID: *const fn (?*const GUID, ?*GUID) callconv(cc) HR,
    DirectSoundFullDuplexCreate: *const fn (?*const GUID, ?*const GUID, P, P, w.HWND, D, ?*P, ?*P, ?*P, P) callconv(cc) HR,
    DirectSoundCreate8: *const fn (?*const GUID, ?*P, P) callconv(cc) HR,
    DirectSoundCaptureCreate8: *const fn (?*const GUID, ?*P, P) callconv(cc) HR,
};
