// DDRAW.ZDL's export table (DDRAW: DirectDraw), in
// libs/ddraw/exports.def's order (the library checks it), and the
// records DirectDraw's interfaces take, in Windows' layout.
const ole = @import("ole_api.zig");
const w = @import("win32.zig");
const cc = w.cc;
const HRESULT = ole.HRESULT;
const GUID = ole.GUID;
const P = ?*anyopaque;
const DWORD = u32;

// DirectDrawEnumerate(Ex)'s callbacks: a device's GUID (null: the
// primary display), its description and name, the program's value
// (and its monitor)
pub const ENUMA = *const fn (?*GUID, [*:0]const u8, [*:0]const u8, P) callconv(cc) w.BOOL;
pub const ENUMW = *const fn (?*GUID, [*:0]const u16, [*:0]const u16, P) callconv(cc) w.BOOL;
pub const ENUMEXA = *const fn (?*GUID, [*:0]const u8, [*:0]const u8, P, usize) callconv(cc) w.BOOL;
pub const ENUMEXW = *const fn (?*GUID, [*:0]const u16, [*:0]const u16, P, usize) callconv(cc) w.BOOL;

pub const Api = extern struct {
    slots: usize,

    // DDRAW
    AcquireDDThreadLock: *const fn () callconv(cc) void,
    CompleteCreateSysmemSurface: *const fn (P) callconv(cc) DWORD,
    D3DParseUnknownCommand: *const fn (P, ?*P) callconv(cc) HRESULT,
    DDGetAttachedSurfaceLcl: *const fn (P, P, ?*P) callconv(cc) HRESULT,
    DDInternalLock: *const fn (P, ?*P) callconv(cc) HRESULT,
    DDInternalUnlock: *const fn (P) callconv(cc) HRESULT,
    DSoundHelp: *const fn (usize, P, DWORD) callconv(cc) HRESULT,
    DirectDrawCreate: *const fn (?*const GUID, ?*P, P) callconv(cc) HRESULT,
    DirectDrawCreateClipper: *const fn (DWORD, ?*P, P) callconv(cc) HRESULT,
    DirectDrawCreateEx: *const fn (?*const GUID, ?*P, ?*const GUID, P) callconv(cc) HRESULT,
    DirectDrawEnumerateA: *const fn (?ENUMA, P) callconv(cc) HRESULT,
    DirectDrawEnumerateExA: *const fn (?ENUMEXA, P, DWORD) callconv(cc) HRESULT,
    DirectDrawEnumerateExW: *const fn (?ENUMEXW, P, DWORD) callconv(cc) HRESULT,
    DirectDrawEnumerateW: *const fn (?ENUMW, P) callconv(cc) HRESULT,
    DllCanUnloadNow: *const fn () callconv(cc) HRESULT,
    DllGetClassObject: *const fn (?*const GUID, ?*const GUID, ?*P) callconv(cc) HRESULT,
    GetDDSurfaceLocal: *const fn (P, P, ?*P) callconv(cc) HRESULT,
    GetOLEThunkData: *const fn (DWORD) callconv(cc) usize,
    GetSurfaceFromDC: *const fn (w.HDC, ?*P, ?*w.HDC) callconv(cc) HRESULT,
    RegisterSpecialCase: *const fn (DWORD, DWORD, DWORD, DWORD) callconv(cc) HRESULT,
    ReleaseDDThreadLock: *const fn () callconv(cc) void,
    SetAppCompatData: *const fn (DWORD, DWORD) callconv(cc) HRESULT,
};

// RECORDS

pub const DDCOLORKEY = extern struct { low: DWORD = 0, high: DWORD = 0 };

pub const DDPIXELFORMAT = extern struct {
    dwSize: DWORD = @sizeOf(DDPIXELFORMAT),
    dwFlags: DWORD = 0,
    dwFourCC: DWORD = 0,
    // also dwZBufferBitDepth, dwAlphaBitDepth ...:
    dwRGBBitCount: DWORD = 0,
    dwRBitMask: DWORD = 0,
    dwGBitMask: DWORD = 0,
    dwBBitMask: DWORD = 0,
    dwRGBAlphaBitMask: DWORD = 0,
};

pub const DDSCAPS2 = extern struct { dwCaps: DWORD = 0, dwCaps2: DWORD = 0, dwCaps3: DWORD = 0, dwCaps4: DWORD = 0 };

// What DDSURFACEDESC and DDSURFACEDESC2 share: all but the caps
pub const DescHead = extern struct {
    dwSize: DWORD,
    dwFlags: DWORD,
    dwHeight: DWORD,
    dwWidth: DWORD,
    // also dwLinearSize:
    lPitch: i32,
    // also dwDepth (DESC2), dwZBufferBitDepth's place (DESC):
    dwBackBufferCount: DWORD,
    // also dwMipMapCount, dwZBufferBitDepth, dwSrcVBHandle:
    dwRefreshRate: DWORD,
    dwAlphaBitDepth: DWORD,
    dwReserved: DWORD,
    lpSurface: ?*anyopaque,
    ddckCKDestOverlay: DDCOLORKEY,
    ddckCKDestBlt: DDCOLORKEY,
    ddckCKSrcOverlay: DDCOLORKEY,
    ddckCKSrcBlt: DDCOLORKEY,
    ddpfPixelFormat: DDPIXELFORMAT,
};

pub const DDSURFACEDESC = extern struct { head: DescHead, ddsCaps: DWORD };
pub const DDSURFACEDESC2 = extern struct { head: DescHead, ddsCaps: DDSCAPS2, dwTextureStage: DWORD };

pub const DDBLTFX = extern struct {
    dwSize: DWORD,
    dwDDFX: DWORD,
    dwROP: DWORD,
    dwDDROP: DWORD,
    dwRotationAngle: DWORD,
    dwZBufferOpCode: DWORD,
    dwZBufferLow: DWORD,
    dwZBufferHigh: DWORD,
    dwZBufferBaseDest: DWORD,
    dwZDestConstBitDepth: DWORD,
    // unions of a DWORD and a surface (pointer-sized):
    dwZDestConst: usize,
    dwZSrcConstBitDepth: DWORD,
    dwZSrcConst: usize,
    dwAlphaEdgeBlendBitDepth: DWORD,
    dwAlphaEdgeBlend: DWORD,
    dwReserved: DWORD,
    dwAlphaDestConstBitDepth: DWORD,
    dwAlphaDestConst: usize,
    dwAlphaSrcConstBitDepth: DWORD,
    dwAlphaSrcConst: usize,
    // dwFillColor, dwFillDepth, dwFillPixel, lpDDSPattern:
    dwFillColor: usize,
    ddckDestColorkey: DDCOLORKEY,
    ddckSrcColorkey: DDCOLORKEY,
};

// DDCAPS as DirectX 7 has it (older ones: a shorter start of it)
pub const DDCAPS = extern struct {
    dwSize: DWORD,
    dwCaps: DWORD,
    dwCaps2: DWORD,
    dwCKeyCaps: DWORD,
    dwFXCaps: DWORD,
    dwFXAlphaCaps: DWORD,
    dwPalCaps: DWORD,
    dwSVCaps: DWORD,
    dwAlphaBltConstBitDepths: DWORD,
    dwAlphaBltPixelBitDepths: DWORD,
    dwAlphaBltSurfaceBitDepths: DWORD,
    dwAlphaOverlayConstBitDepths: DWORD,
    dwAlphaOverlayPixelBitDepths: DWORD,
    dwAlphaOverlaySurfaceBitDepths: DWORD,
    dwZBufferBitDepths: DWORD,
    dwVidMemTotal: DWORD,
    dwVidMemFree: DWORD,
    dwMaxVisibleOverlays: DWORD,
    dwCurrVisibleOverlays: DWORD,
    dwNumFourCCCodes: DWORD,
    dwAlignBoundarySrc: DWORD,
    dwAlignSizeSrc: DWORD,
    dwAlignBoundaryDest: DWORD,
    dwAlignSizeDest: DWORD,
    dwAlignStrideAlign: DWORD,
    dwRops: [8]DWORD,
    ddsOldCaps: DWORD,
    dwMinOverlayStretch: DWORD,
    dwMaxOverlayStretch: DWORD,
    dwMinLiveVideoStretch: DWORD,
    dwMaxLiveVideoStretch: DWORD,
    dwMinHwCodecStretch: DWORD,
    dwMaxHwCodecStretch: DWORD,
    dwReserved1: DWORD,
    dwReserved2: DWORD,
    dwReserved3: DWORD,
    dwSVBCaps: DWORD,
    dwSVBCKeyCaps: DWORD,
    dwSVBFXCaps: DWORD,
    dwSVBRops: [8]DWORD,
    dwVSBCaps: DWORD,
    dwVSBCKeyCaps: DWORD,
    dwVSBFXCaps: DWORD,
    dwVSBRops: [8]DWORD,
    dwSSBCaps: DWORD,
    dwSSBCKeyCaps: DWORD,
    dwSSBFXCaps: DWORD,
    dwSSBRops: [8]DWORD,
    dwMaxVideoPorts: DWORD,
    dwCurrVideoPorts: DWORD,
    dwSVBCaps2: DWORD,
    dwNLVBCaps: DWORD,
    dwNLVBCaps2: DWORD,
    dwNLVBCKeyCaps: DWORD,
    dwNLVBFXCaps: DWORD,
    dwNLVBRops: [8]DWORD,
    ddsCaps: DDSCAPS2,
};

pub const DDDEVICEIDENTIFIER2 = extern struct {
    szDriver: [512]u8,
    szDescription: [512]u8,
    liDriverVersion: u64,
    dwVendorId: DWORD,
    dwDeviceId: DWORD,
    dwSubSysId: DWORD,
    dwRevision: DWORD,
    guidDeviceIdentifier: GUID,
    // DDDEVICEIDENTIFIER ends here:
    dwWHQLLevel: DWORD,
};

pub const DDGAMMARAMP = extern struct { red: [256]u16, green: [256]u16, blue: [256]u16 };

pub const RGNDATAHEADER = extern struct { dwSize: DWORD, iType: DWORD, nCount: DWORD, nRgnSize: DWORD, rcBound: w.RECT };

comptime {
    const std = @import("std");
    const ptr = @sizeOf(usize);
    std.debug.assert(@sizeOf(DDPIXELFORMAT) == 32);
    std.debug.assert(@sizeOf(DDSURFACEDESC) == if (ptr == 8) 120 else 108);
    std.debug.assert(@sizeOf(DDSURFACEDESC2) == if (ptr == 8) 136 else 124);
    std.debug.assert(@sizeOf(DDCAPS) == 380);
    std.debug.assert(@sizeOf(DDBLTFX) == if (ptr == 8) 128 else 100);
}
