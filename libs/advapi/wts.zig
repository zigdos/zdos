// WTSAPI32: ZDOS's one session, the console's (1, as KERNEL's
// ProcessIdToSessionId), always active; on this computer only.
// Session changes never come: registering for them just succeeds.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../advapi.zig");
const blocks = @import("netapi.zig");
const cc = zdos.win32.cc;

const ERROR_NOT_ENOUGH_MEMORY = 8;
const ERROR_NOT_SUPPORTED = 50;
const ERROR_INVALID_PARAMETER = 87;
const ERROR_INVALID_HANDLE = 6;
const ERROR_FILE_NOT_FOUND = 2;

const WTS_CURRENT_SERVER_HANDLE: usize = 0;
const WTS_CURRENT_SESSION: u32 = 0xFFFFFFFF;
const session: u32 = 1;
const WTSActive = 0;

const Info = enum(u32) {
    initial_program = 0,
    application_name = 1,
    working_directory = 2,
    session_id = 4,
    user_name = 5,
    win_station_name = 6,
    domain_name = 7,
    connect_state = 8,
    client_name = 10,
    client_protocol_type = 16,
    _,
};

fn fail(e: u32) i32 {
    core.setLast(e);
    return 0;
}

const Answer = union(enum) { text: []const u8, dword: u32, ushort: u16 };

fn answer(info: u32, buf: []u8) ?Answer {
    return switch (@as(Info, @enumFromInt(info))) {
        .initial_program, .application_name, .working_directory, .client_name => .{ .text = "" },
        .session_id => .{ .dword = session },
        .user_name => .{ .text = core.userName(buf) },
        .win_station_name => .{ .text = "Console" },
        // local accounts: the computer's name:
        .domain_name => .{ .text = core.computerName(buf) },
        .connect_state => .{ .dword = WTSActive },
        // 0: the console:
        .client_protocol_type => .{ .ushort = 0 },
        _ => null,
    };
}

fn query(server: usize, id: u32, info: u32, out: ?*?*anyopaque, bytes: ?*u32, wide: bool) i32 {
    const o = out orelse return fail(ERROR_INVALID_PARAMETER);
    const n = bytes orelse return fail(ERROR_INVALID_PARAMETER);
    if (server != WTS_CURRENT_SERVER_HANDLE) return fail(ERROR_INVALID_HANDLE);
    if (id != WTS_CURRENT_SESSION and id != session) return fail(ERROR_FILE_NOT_FOUND);
    var buf: [128]u8 = undefined;
    const ans = answer(info, &buf) orelse return fail(ERROR_NOT_SUPPORTED);
    switch (ans) {
        .text => |t| {
            const units = if (wide) (std.unicode.calcUtf16LeLen(t) catch t.len) + 1 else t.len + 1;
            const size = units * @as(usize, if (wide) 2 else 1);
            const m = blocks.alloc(size) orelse return fail(ERROR_NOT_ENOUGH_MEMORY);
            if (wide) {
                const ws: [*]u16 = @ptrCast(m);
                _ = zdos.win32.toWide(t, ws[0..units]);
            } else @memcpy(m[0..t.len], t);
            o.* = m;
            n.* = @intCast(size);
        },
        .dword => |v| {
            const m = blocks.alloc(4) orelse return fail(ERROR_NOT_ENOUGH_MEMORY);
            std.mem.writeInt(u32, m[0..4], v, .little);
            o.* = m;
            n.* = 4;
        },
        .ushort => |v| {
            const m = blocks.alloc(2) orelse return fail(ERROR_NOT_ENOUGH_MEMORY);
            std.mem.writeInt(u16, m[0..2], v, .little);
            o.* = m;
            n.* = 2;
        },
    }
    return 1;
}

pub fn WTSQuerySessionInformationW(server: usize, id: u32, info: u32, out: ?*?*anyopaque, bytes: ?*u32) callconv(cc) i32 {
    return query(server, id, info, out, bytes, true);
}

pub fn WTSQuerySessionInformationA(server: usize, id: u32, info: u32, out: ?*?*anyopaque, bytes: ?*u32) callconv(cc) i32 {
    return query(server, id, info, out, bytes, false);
}

pub fn WTSFreeMemory(p: ?*anyopaque) callconv(cc) void {
    blocks.free(p);
}

// WTS_SESSION_INFOW / A: the console's alone
fn SessionInfo(comptime C: type) type {
    return extern struct { SessionId: u32, pWinStationName: ?[*:0]C, State: u32 };
}

fn enumerate(comptime C: type, server: usize, version: u32, out: ?*?*anyopaque, count: ?*u32) i32 {
    const o = out orelse return fail(ERROR_INVALID_PARAMETER);
    const c = count orelse return fail(ERROR_INVALID_PARAMETER);
    if (server != WTS_CURRENT_SERVER_HANDLE) return fail(ERROR_INVALID_HANDLE);
    if (version != 1) return fail(ERROR_INVALID_PARAMETER);
    const S = SessionInfo(C);
    const name = "Console";
    const m = blocks.alloc(@sizeOf(S) + (name.len + 1) * @sizeOf(C)) orelse return fail(ERROR_NOT_ENOUGH_MEMORY);
    const text: [*]C = @ptrCast(@alignCast(m + @sizeOf(S)));
    for (name, 0..) |ch, i| text[i] = ch;
    text[name.len] = 0;
    @as(*S, @ptrCast(m)).* = .{ .SessionId = session, .pWinStationName = @ptrCast(text), .State = WTSActive };
    o.* = m;
    c.* = 1;
    return 1;
}

pub fn WTSEnumerateSessionsW(server: usize, _: u32, version: u32, out: ?*?*anyopaque, count: ?*u32) callconv(cc) i32 {
    return enumerate(u16, server, version, out, count);
}

pub fn WTSEnumerateSessionsA(server: usize, _: u32, version: u32, out: ?*?*anyopaque, count: ?*u32) callconv(cc) i32 {
    return enumerate(u8, server, version, out, count);
}

pub fn WTSRegisterSessionNotification(_: usize, _: u32) callconv(cc) i32 {
    return 1;
}

pub fn WTSRegisterSessionNotificationEx(_: usize, _: usize, _: u32) callconv(cc) i32 {
    return 1;
}

pub fn WTSUnRegisterSessionNotification(_: usize) callconv(cc) i32 {
    return 1;
}

pub fn WTSUnRegisterSessionNotificationEx(_: usize, _: usize) callconv(cc) i32 {
    return 1;
}
