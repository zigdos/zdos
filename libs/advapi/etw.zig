// EVENT TRACING: no sessions here, so no provider is ever enabled.
// Providers register and write (events dropped, as Windows drops
// those no session wants); starting, opening or controlling a
// session is ERROR_NOT_SUPPORTED, one asked about is not there.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../advapi.zig");
const cc = zdos.win32.cc;

const E_INVALID_HANDLE = 6;
const E_INVALID_PARAMETER = 87;
const E_NOT_SUPPORTED = 50;
const E_WMI_INSTANCE_NOT_FOUND = 4201;
const invalid: u64 = std.math.maxInt(u64);

// REGHANDLEs: any number but 0
var next = std.atomic.Value(u32).init(1);

// EVENTS (manifest providers)

pub fn EventRegister(guid: ?*const anyopaque, _: ?*const anyopaque, _: ?*anyopaque, out: ?*u64) callconv(cc) u32 {
    if (guid == null) return E_INVALID_PARAMETER;
    (out orelse return E_INVALID_PARAMETER).* = next.fetchAdd(1, .monotonic);
    return 0;
}

pub fn EventUnregister(h: u64) callconv(cc) u32 {
    return if (h == 0) E_INVALID_HANDLE else 0;
}

pub fn EventWrite(h: u64, _: ?*const anyopaque, _: u32, _: ?*const anyopaque) callconv(cc) u32 {
    return if (h == 0) E_INVALID_HANDLE else 0;
}

pub fn EventWriteTransfer(h: u64, _: ?*const anyopaque, _: ?*const anyopaque, _: ?*const anyopaque, _: u32, _: ?*const anyopaque) callconv(cc) u32 {
    return if (h == 0) E_INVALID_HANDLE else 0;
}

pub fn EventWriteEx(h: u64, _: ?*const anyopaque, _: u64, _: u32, _: ?*const anyopaque, _: ?*const anyopaque, _: u32, _: ?*const anyopaque) callconv(cc) u32 {
    return if (h == 0) E_INVALID_HANDLE else 0;
}

pub fn EventWriteString(h: u64, _: u8, _: u64, _: ?[*:0]const u16) callconv(cc) u32 {
    return if (h == 0) E_INVALID_HANDLE else 0;
}

pub fn EventSetInformation(h: u64, _: i32, _: ?*anyopaque, _: u32) callconv(cc) u32 {
    return if (h == 0) E_INVALID_HANDLE else 0;
}

pub fn EventEnabled(_: u64, _: ?*const anyopaque) callconv(cc) u8 {
    return 0;
}

pub fn EventProviderEnabled(_: u64, _: u8, _: u64) callconv(cc) u8 {
    return 0;
}

pub fn EventActivityIdControl(_: u32, id: ?*[16]u8) callconv(cc) u32 {
    if (id) |p| p.* = @splat(0);
    return 0;
}

// CLASSIC PROVIDERS (WMI): registered, never enabled (no logger)

pub fn RegisterTraceGuidsW(_: ?*const anyopaque, _: ?*anyopaque, guid: ?*const anyopaque, _: u32, _: ?*anyopaque, _: ?[*:0]const u16, _: ?[*:0]const u16, out: ?*u64) callconv(cc) u32 {
    if (guid == null) return E_INVALID_PARAMETER;
    (out orelse return E_INVALID_PARAMETER).* = next.fetchAdd(1, .monotonic);
    return 0;
}

pub fn RegisterTraceGuidsA(cb: ?*const anyopaque, ctx: ?*anyopaque, guid: ?*const anyopaque, n: u32, list: ?*anyopaque, _: ?[*:0]const u8, _: ?[*:0]const u8, out: ?*u64) callconv(cc) u32 {
    return RegisterTraceGuidsW(cb, ctx, guid, n, list, null, null, out);
}

pub fn UnregisterTraceGuids(h: u64) callconv(cc) u32 {
    return if (h == 0) E_INVALID_HANDLE else 0;
}

pub fn GetTraceLoggerHandle(_: ?*anyopaque) callconv(cc) u64 {
    core.setLast(E_INVALID_HANDLE);
    return invalid;
}

pub fn GetTraceEnableFlags(_: u64) callconv(cc) u32 {
    core.setLast(E_INVALID_HANDLE);
    return 0;
}

pub fn GetTraceEnableLevel(_: u64) callconv(cc) u8 {
    core.setLast(E_INVALID_HANDLE);
    return 0;
}

pub fn TraceEvent(_: u64, _: ?*anyopaque) callconv(cc) u32 {
    return E_INVALID_HANDLE;
}

// SESSIONS AND CONSUMERS: none

pub fn StartTraceW(_: ?*u64, _: ?[*:0]const u16, _: ?*anyopaque) callconv(cc) u32 {
    return E_NOT_SUPPORTED;
}

pub fn StartTraceA(_: ?*u64, _: ?[*:0]const u8, _: ?*anyopaque) callconv(cc) u32 {
    return E_NOT_SUPPORTED;
}

pub fn ControlTraceW(_: u64, _: ?[*:0]const u16, _: ?*anyopaque, _: u32) callconv(cc) u32 {
    return E_WMI_INSTANCE_NOT_FOUND;
}

pub fn ControlTraceA(_: u64, _: ?[*:0]const u8, _: ?*anyopaque, _: u32) callconv(cc) u32 {
    return E_WMI_INSTANCE_NOT_FOUND;
}

pub fn StopTraceW(_: u64, _: ?[*:0]const u16, _: ?*anyopaque) callconv(cc) u32 {
    return E_WMI_INSTANCE_NOT_FOUND;
}

pub fn QueryTraceW(_: u64, _: ?[*:0]const u16, _: ?*anyopaque) callconv(cc) u32 {
    return E_WMI_INSTANCE_NOT_FOUND;
}

pub fn EnableTraceEx2(_: u64, _: ?*const anyopaque, _: u32, _: u8, _: u64, _: u64, _: u32, _: ?*anyopaque) callconv(cc) u32 {
    return E_INVALID_HANDLE;
}

pub fn OpenTraceW(_: ?*anyopaque) callconv(cc) u64 {
    core.setLast(E_NOT_SUPPORTED);
    return invalid;
}

pub fn ProcessTrace(_: ?[*]const u64, _: u32, _: ?*const anyopaque, _: ?*const anyopaque) callconv(cc) u32 {
    return E_INVALID_HANDLE;
}

pub fn CloseTrace(_: u64) callconv(cc) u32 {
    return E_INVALID_HANDLE;
}
