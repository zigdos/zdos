// D3DXOF.ZDL export table in libs/d3dxof/exports.def order
// (the library checks it)
const w = @import("win32.zig");
const ole = @import("ole_api.zig");
const cc = w.cc;
const P = ?*anyopaque;

pub const Api = extern struct {
    slots: usize,

    // D3DXOF
    DirectXFileCreate: *const fn (?*P) callconv(cc) ole.HRESULT,
    DllCanUnloadNow: *const fn () callconv(cc) ole.HRESULT,
    DllGetClassObject: *const fn (?*const ole.GUID, ?*const ole.GUID, ?*P) callconv(cc) ole.HRESULT,
};
