// SERVICES: the service control manager on ZDOS's services
// (\CONF\SERVICES.CFG's NAME=true lines; the program NAME.APP, run as
// root, apart from any session). A service's name is its program's;
// AUTO_START is "true", DEMAND_START "false". Creating, changing and
// deleting one edits SERVICES.CFG (root's). A program ZDOS runs as a
// service may take Windows' service side: StartServiceCtrlDispatcher
// runs its ServiceMain; ZDOS's stop (TERM) reaches its
// handler as SERVICE_CONTROL_STOP.
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const core = @import("../advapi.zig");
const cc = zdos.win32.cc;
const a = zdos.allocator;

const E_ACCESS_DENIED = 5;
const E_INVALID_HANDLE = 6;
const E_INVALID_PARAMETER = 87;
const E_INSUFFICIENT_BUFFER = 122;
const E_INVALID_LEVEL = 124;
const E_MORE_DATA = 234;
const E_INVALID_SERVICE_CONTROL = 1052;
const E_SERVICE_ALREADY_RUNNING = 1056;
const E_SERVICE_DOES_NOT_EXIST = 1060;
const E_SERVICE_NOT_ACTIVE = 1062;
const E_FAILED_SERVICE_CONTROLLER_CONNECT = 1063;
const E_SERVICE_EXISTS = 1073;
const E_INVALID_DATA = 13;

const SERVICE_WIN32_OWN_PROCESS = 0x10;
const SERVICE_AUTO_START = 2;
const SERVICE_DEMAND_START = 3;
const SERVICE_DISABLED = 4;
const SERVICE_STOPPED = 1;
const SERVICE_START_PENDING = 2;
const SERVICE_STOP_PENDING = 3;
const SERVICE_RUNNING = 4;
const SERVICE_ACCEPT_STOP = 1;
const SERVICE_CONTROL_STOP = 1;
const SERVICE_CONTROL_INTERROGATE = 4;
const SERVICE_ACTIVE = 1;
const SERVICE_INACTIVE = 2;

fn fail(e: u32) i32 {
    core.setLast(e);
    return 0;
}

fn S() *const abi.ServicesApi {
    return zdos.table().services;
}

// HANDLES: the manager's, a service's (its name)

const manager_tag: u32 = 0x4D435353; // "SSCM"
const service_tag: u32 = 0x56435353; // "SSCV"
const Handle = struct { tag: u32, name: [32]u8 = @splat(0), len: usize = 0 };

fn handleOf(h: usize, tag: u32) ?*Handle {
    if (h == 0) return null;
    const x: *Handle = @ptrFromInt(h);
    return if (x.tag == tag) x else null;
}

fn newHandle(tag: u32, name: []const u8) usize {
    const x = a.create(Handle) catch {
        core.setLast(8);
        return 0;
    };
    x.* = .{ .tag = tag };
    const n = @min(name.len, x.name.len);
    @memcpy(x.name[0..n], name[0..n]);
    x.len = n;
    return @intFromPtr(x);
}

fn narrowW(p: ?[*:0]const u16, buf: []u8) []const u8 {
    return zdos.win32.fromWide(p orelse return "", -1, buf);
}

fn spanA(p: ?[*:0]const u8) []const u8 {
    return if (p) |s| std.mem.span(s) else "";
}

// A remote machine's name (not "\\\\" + this one): not reached
fn local(machine: []const u8) bool {
    const m = std.mem.trimLeft(u8, machine, "\\");
    if (m.len == 0) return true;
    var b: [64]u8 = undefined;
    const n = zdos.table().programs.get_var("COMPUTERNAME", 12, &b, b.len);
    return n > 0 and std.ascii.eqlIgnoreCase(m, b[0..@intCast(@min(n, b.len))]);
}

fn openManager(machine: []const u8) usize {
    if (!local(machine)) {
        core.setLast(1722); // RPC_S_SERVER_UNAVAILABLE
        return 0;
    }
    return newHandle(manager_tag, "");
}

pub fn OpenSCManagerW(machine: ?[*:0]const u16, _: ?[*:0]const u16, _: u32) callconv(cc) usize {
    var b: [128]u8 = undefined;
    return openManager(narrowW(machine, &b));
}

pub fn OpenSCManagerA(machine: ?[*:0]const u8, _: ?[*:0]const u8, _: u32) callconv(cc) usize {
    return openManager(spanA(machine));
}

pub fn CloseServiceHandle(h: usize) callconv(cc) i32 {
    const x = handleOf(h, manager_tag) orelse handleOf(h, service_tag) orelse return fail(E_INVALID_HANDLE);
    x.tag = 0;
    a.destroy(x);
    return 1;
}

// SERVICES.CFG's services, by index

fn infoOf(name: []const u8) ?abi.ServiceInfo {
    var i: u32 = 0;
    var out: abi.ServiceInfo = .{};
    while (S().info(i, &out)) : (i += 1) {
        if (std.ascii.eqlIgnoreCase(out.name[0..out.name_len], name)) return out;
    }
    return null;
}

fn openService(m: usize, name: []const u8) usize {
    _ = handleOf(m, manager_tag) orelse {
        core.setLast(E_INVALID_HANDLE);
        return 0;
    };
    const info = infoOf(name) orelse {
        core.setLast(E_SERVICE_DOES_NOT_EXIST);
        return 0;
    };
    return newHandle(service_tag, info.name[0..info.name_len]);
}

pub fn OpenServiceW(m: usize, name: ?[*:0]const u16, _: u32) callconv(cc) usize {
    var b: [128]u8 = undefined;
    return openService(m, narrowW(name, &b));
}

pub fn OpenServiceA(m: usize, name: ?[*:0]const u8, _: u32) callconv(cc) usize {
    return openService(m, spanA(name));
}

// SERVICE_STATUS (7 DWORDs), SERVICE_STATUS_PROCESS (9) of info
fn status(info: abi.ServiceInfo, out: [*]u8, process: bool) void {
    const running = info.task != 0;
    const v = [9]u32{
        SERVICE_WIN32_OWN_PROCESS,
        if (running) SERVICE_RUNNING else SERVICE_STOPPED,
        if (running) SERVICE_ACCEPT_STOP else 0,
        0,
        0,
        0,
        0,
        info.task,
        0,
    };
    const n: usize = if (process) 9 else 7;
    for (v[0..n], 0..) |x, i| std.mem.writeInt(u32, out[i * 4 ..][0..4], x, .little);
}

fn serviceInfo(h: usize) ?abi.ServiceInfo {
    const x = handleOf(h, service_tag) orelse {
        core.setLast(E_INVALID_HANDLE);
        return null;
    };
    return infoOf(x.name[0..x.len]) orelse {
        core.setLast(E_SERVICE_DOES_NOT_EXIST);
        return null;
    };
}

pub fn QueryServiceStatus(h: usize, out: ?*anyopaque) callconv(cc) i32 {
    const info = serviceInfo(h) orelse return 0;
    status(info, @ptrCast(out orelse return fail(E_INVALID_PARAMETER)), false);
    return 1;
}

// SC_STATUS_PROCESS_INFO (0) only
pub fn QueryServiceStatusEx(h: usize, level: u32, out: ?[*]u8, size: u32, need: ?*u32) callconv(cc) i32 {
    if (level != 0) return fail(E_INVALID_LEVEL);
    const info = serviceInfo(h) orelse return 0;
    if (need) |p| p.* = 36;
    if (size < 36) return fail(E_INSUFFICIENT_BUFFER);
    status(info, out orelse return fail(E_INVALID_PARAMETER), true);
    return 1;
}

// STARTING AND STOPPING (admins')

pub fn StartServiceW(h: usize, _: u32, _: ?*anyopaque) callconv(cc) i32 {
    const info = serviceInfo(h) orelse return 0;
    if (info.task != 0) return fail(E_SERVICE_ALREADY_RUNNING);
    if (!S().start(&info.name, info.name_len)) return fail(E_ACCESS_DENIED);
    return 1;
}

pub fn StartServiceA(h: usize, n: u32, args: ?*anyopaque) callconv(cc) i32 {
    return StartServiceW(h, n, args);
}

pub fn ControlService(h: usize, control: u32, out: ?*anyopaque) callconv(cc) i32 {
    const info = serviceInfo(h) orelse return 0;
    switch (control) {
        SERVICE_CONTROL_STOP => {
            if (info.task == 0) return fail(E_SERVICE_NOT_ACTIVE);
            if (!S().stop(&info.name, info.name_len)) return fail(E_ACCESS_DENIED);
            if (out) |o| {
                status(info, @ptrCast(o), false);
                std.mem.writeInt(u32, @as([*]u8, @ptrCast(o))[4..8], SERVICE_STOP_PENDING, .little);
            }
        },
        SERVICE_CONTROL_INTERROGATE => {
            if (info.task == 0) return fail(E_SERVICE_NOT_ACTIVE);
            if (out) |o| status(info, @ptrCast(o), false);
        },
        else => return fail(E_INVALID_SERVICE_CONTROL),
    }
    return 1;
}

// LISTS: ENUM_SERVICE_STATUS(_PROCESS) entries (two names' pointers,
// the status), the names after them in the same buffer

fn enumerate(m: usize, state: u32, out: ?[*]u8, size: u32, need: ?*u32, count: ?*u32, resume_at: ?*u32, process: bool, wide: bool) i32 {
    _ = handleOf(m, manager_tag) orelse return fail(E_INVALID_HANDLE);
    const p: usize = @sizeOf(usize);
    const entry: usize = 2 * p + (if (process) @as(usize, 36) else 28);
    const entry_al = std.mem.alignForward(usize, entry, p);
    var list: [64]abi.ServiceInfo = undefined;
    var n: usize = 0;
    var i: u32 = if (resume_at) |r| r.* else 0;
    while (n < list.len) : (i += 1) {
        var info: abi.ServiceInfo = .{};
        if (!S().info(i, &info)) break;
        const running = info.task != 0;
        if (state == SERVICE_ACTIVE and !running) continue;
        if (state == SERVICE_INACTIVE and running) continue;
        list[n] = info;
        n += 1;
    }
    const unit: usize = if (wide) 2 else 1;
    var total: usize = n * entry_al;
    for (list[0..n]) |info| total += 2 * (info.name_len + 1) * unit;
    if (need) |q| q.* = @intCast(total);
    if (count) |q| q.* = 0;
    if (out == null or size < total) return fail(E_MORE_DATA);
    const o = out.?;
    var text = n * entry_al;
    for (list[0..n], 0..) |info, k| {
        const e = o + k * entry_al;
        const name = info.name[0..info.name_len];
        var ptrs: [2]usize = undefined;
        for (&ptrs) |*ptr| {
            ptr.* = @intFromPtr(o + text);
            for (name, 0..) |c, j| {
                if (wide) std.mem.writeInt(u16, (o + text + j * 2)[0..2], c, .little) else o[text + j] = c;
            }
            if (wide) std.mem.writeInt(u16, (o + text + name.len * 2)[0..2], 0, .little) else o[text + name.len] = 0;
            text += (name.len + 1) * unit;
        }
        @memcpy(e[0..p], std.mem.asBytes(&ptrs[0]));
        @memcpy(e[p .. 2 * p], std.mem.asBytes(&ptrs[1]));
        status(info, e + 2 * p, process);
    }
    if (count) |q| q.* = @intCast(n);
    if (resume_at) |r| r.* = 0;
    return 1;
}

pub fn EnumServicesStatusExW(m: usize, level: u32, _: u32, state: u32, out: ?[*]u8, size: u32, need: ?*u32, count: ?*u32, resume_at: ?*u32, _: ?[*:0]const u16) callconv(cc) i32 {
    if (level != 0) return fail(E_INVALID_LEVEL);
    return enumerate(m, state, out, size, need, count, resume_at, true, true);
}

pub fn EnumServicesStatusExA(m: usize, level: u32, _: u32, state: u32, out: ?[*]u8, size: u32, need: ?*u32, count: ?*u32, resume_at: ?*u32, _: ?[*:0]const u8) callconv(cc) i32 {
    if (level != 0) return fail(E_INVALID_LEVEL);
    return enumerate(m, state, out, size, need, count, resume_at, true, false);
}

pub fn EnumServicesStatusW(m: usize, _: u32, state: u32, out: ?[*]u8, size: u32, need: ?*u32, count: ?*u32, resume_at: ?*u32) callconv(cc) i32 {
    return enumerate(m, state, out, size, need, count, resume_at, false, true);
}

pub fn EnumServicesStatusA(m: usize, _: u32, state: u32, out: ?[*]u8, size: u32, need: ?*u32, count: ?*u32, resume_at: ?*u32) callconv(cc) i32 {
    return enumerate(m, state, out, size, need, count, resume_at, false, false);
}

// QUERY_SERVICE_CONFIG: type, start, error control, then five
// strings' pointers (path, group, dependencies, account, display
// name) around the tag; the strings after it
fn queryConfig(h: usize, out: ?[*]u8, size: u32, need: ?*u32, wide: bool) i32 {
    const info = serviceInfo(h) orelse return 0;
    const p: usize = @sizeOf(usize);
    const head = std.mem.alignForward(usize, 12, p) + 2 * p + std.mem.alignForward(usize, 4, p) + 3 * p;
    const name = info.name[0..info.name_len];
    var pb: [48]u8 = undefined;
    const path = std.fmt.bufPrint(&pb, "{s}.APP", .{name}) catch name;
    const strs = [5][]const u8{ path, "", "", "LocalSystem", name };
    const unit: usize = if (wide) 2 else 1;
    var total = head;
    for (strs) |s| total += (s.len + 2) * unit; // dependencies: double 0
    if (need) |q| q.* = @intCast(total);
    if (out == null or size < total) return fail(E_INSUFFICIENT_BUFFER);
    const o = out.?;
    @memset(o[0..total], 0);
    std.mem.writeInt(u32, o[0..4], SERVICE_WIN32_OWN_PROCESS, .little);
    std.mem.writeInt(u32, o[4..8], if (info.enabled != 0) SERVICE_AUTO_START else SERVICE_DEMAND_START, .little);
    std.mem.writeInt(u32, o[8..12], 1, .little); // SERVICE_ERROR_NORMAL
    var at = head;
    // the pointers: path, group, (the tag), dependencies, account, name:
    const slots = [5]usize{
        std.mem.alignForward(usize, 12, p),
        std.mem.alignForward(usize, 12, p) + p,
        std.mem.alignForward(usize, 12, p) + 2 * p + std.mem.alignForward(usize, 4, p),
        std.mem.alignForward(usize, 12, p) + 3 * p + std.mem.alignForward(usize, 4, p),
        std.mem.alignForward(usize, 12, p) + 4 * p + std.mem.alignForward(usize, 4, p),
    };
    for (strs, slots) |s, slot| {
        const ptr = @intFromPtr(o + at);
        @memcpy(o[slot .. slot + p], std.mem.asBytes(&ptr));
        for (s, 0..) |c, j| {
            if (wide) std.mem.writeInt(u16, (o + at + j * 2)[0..2], c, .little) else o[at + j] = c;
        }
        at += (s.len + 2) * unit;
    }
    return 1;
}

pub fn QueryServiceConfigW(h: usize, out: ?[*]u8, size: u32, need: ?*u32) callconv(cc) i32 {
    return queryConfig(h, out, size, need, true);
}

pub fn QueryServiceConfigA(h: usize, out: ?[*]u8, size: u32, need: ?*u32) callconv(cc) i32 {
    return queryConfig(h, out, size, need, false);
}

// SERVICE_CONFIG_DESCRIPTION (1) and the rest: none kept (a NULL
// pointer, Windows' "no description")
fn queryConfig2(h: usize, out: ?[*]u8, size: u32, need: ?*u32) i32 {
    _ = serviceInfo(h) orelse return 0;
    const p: usize = @sizeOf(usize);
    if (need) |q| q.* = @intCast(p);
    if (out == null or size < p) return fail(E_INSUFFICIENT_BUFFER);
    @memset(out.?[0..p], 0);
    return 1;
}

pub fn QueryServiceConfig2W(h: usize, _: u32, out: ?[*]u8, size: u32, need: ?*u32) callconv(cc) i32 {
    return queryConfig2(h, out, size, need);
}

pub fn QueryServiceConfig2A(h: usize, _: u32, out: ?[*]u8, size: u32, need: ?*u32) callconv(cc) i32 {
    return queryConfig2(h, out, size, need);
}

// EDITING SERVICES.CFG: a line per service, NAME=true / false

fn cfgPath(buf: []u8) []const u8 {
    var b: [300]u8 = undefined;
    const n = zdos.table().programs.get_var("COMSPEC", 7, &b, b.len);
    const d: u8 = if (n > 1 and b[1] == ':') b[0] else 'C';
    return std.fmt.bufPrint(buf, "{c}:\\CONF\\SERVICES.CFG", .{d}) catch "C:\\CONF\\SERVICES.CFG";
}

// The file with name's line set (start: "true"/"false"), added, or
// taken out (null)
fn editCfg(name: []const u8, start: ?bool, must_exist: bool) u32 {
    var pb: [64]u8 = undefined;
    const path = cfgPath(&pb);
    const F = zdos.table().files;
    var text: std.ArrayListUnmanaged(u8) = .empty;
    defer text.deinit(a);
    const fd = F.open(path.ptr, path.len, .read);
    if (fd >= 0) {
        var buf: [4096]u8 = undefined;
        while (true) {
            const n = F.read(fd, &buf, buf.len);
            if (n <= 0) break;
            text.appendSlice(a, buf[0..@intCast(n)]) catch break;
        }
        F.close(fd);
    }
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(a);
    var found = false;
    var lines = std.mem.splitScalar(u8, text.items, '\n');
    while (lines.next()) |raw| {
        if (raw.len == 0 and lines.peek() == null) break;
        const line = std.mem.trimRight(u8, raw, "\r");
        const t = std.mem.trim(u8, line, " \t");
        const eq = std.mem.indexOfScalar(u8, t, '=');
        if (t.len > 0 and t[0] != '#' and t[0] != ';' and eq != null and std.ascii.eqlIgnoreCase(std.mem.trim(u8, t[0..eq.?], " \t"), name)) {
            found = true;
            const s = start orelse continue;
            // the scheduling words after the value stay:
            var words = std.mem.tokenizeAny(u8, t[eq.? + 1 ..], " \t");
            _ = words.next();
            out.writer(a).print("{s}={s}", .{ name, if (s) "true" else "false" }) catch return 8;
            while (words.next()) |w| out.writer(a).print(" {s}", .{w}) catch return 8;
            out.appendSlice(a, "\r\n") catch return 8;
            continue;
        }
        out.appendSlice(a, line) catch return 8;
        out.appendSlice(a, "\r\n") catch return 8;
    }
    if (!found) {
        if (must_exist) return E_SERVICE_DOES_NOT_EXIST;
        const s = start orelse return E_SERVICE_DOES_NOT_EXIST;
        out.writer(a).print("{s}={s}\r\n", .{ name, if (s) "true" else "false" }) catch return 8;
    } else if (!must_exist) return E_SERVICE_EXISTS;
    const wd = F.open(path.ptr, path.len, .write);
    if (wd < 0) return E_ACCESS_DENIED;
    const n = F.write(wd, out.items.ptr, out.items.len);
    F.close(wd);
    return if (n == @as(i64, @intCast(out.items.len))) 0 else E_ACCESS_DENIED;
}

// The service's name is its program's (NAME.APP on the path); the
// binary path, account and password aren't kept
fn createService(m: usize, name: []const u8, start_type: u32) usize {
    _ = handleOf(m, manager_tag) orelse {
        core.setLast(E_INVALID_HANDLE);
        return 0;
    };
    if (name.len == 0 or name.len > 31 or std.mem.indexOfAny(u8, name, " =\\/:") != null) {
        core.setLast(123); // ERROR_INVALID_NAME
        return 0;
    }
    const e = editCfg(name, start_type == SERVICE_AUTO_START, false);
    if (e != 0) {
        core.setLast(e);
        return 0;
    }
    return newHandle(service_tag, name);
}

pub fn CreateServiceW(m: usize, name: ?[*:0]const u16, _: ?[*:0]const u16, _: u32, _: u32, start_type: u32, _: u32, _: ?[*:0]const u16, _: ?[*:0]const u16, _: ?*u32, _: ?[*:0]const u16, _: ?[*:0]const u16, _: ?[*:0]const u16) callconv(cc) usize {
    var b: [128]u8 = undefined;
    return createService(m, narrowW(name, &b), start_type);
}

pub fn CreateServiceA(m: usize, name: ?[*:0]const u8, _: ?[*:0]const u8, _: u32, _: u32, start_type: u32, _: u32, _: ?[*:0]const u8, _: ?[*:0]const u8, _: ?*u32, _: ?[*:0]const u8, _: ?[*:0]const u8, _: ?[*:0]const u8) callconv(cc) usize {
    return createService(m, spanA(name), start_type);
}

pub fn DeleteService(h: usize) callconv(cc) i32 {
    const x = handleOf(h, service_tag) orelse return fail(E_INVALID_HANDLE);
    const e = editCfg(x.name[0..x.len], null, true);
    return if (e == 0) 1 else fail(e);
}

// The start type only (SERVICE_NO_CHANGE: 0xFFFFFFFF)
fn changeConfig(h: usize, start_type: u32) i32 {
    const x = handleOf(h, service_tag) orelse return fail(E_INVALID_HANDLE);
    if (start_type == 0xFFFFFFFF) return 1;
    const on = switch (start_type) {
        SERVICE_AUTO_START => true,
        SERVICE_DEMAND_START, SERVICE_DISABLED => false,
        else => return fail(E_INVALID_PARAMETER),
    };
    const e = editCfg(x.name[0..x.len], on, true);
    return if (e == 0) 1 else fail(e);
}

pub fn ChangeServiceConfigW(h: usize, _: u32, start_type: u32, _: u32, _: ?[*:0]const u16, _: ?[*:0]const u16, _: ?*u32, _: ?[*:0]const u16, _: ?[*:0]const u16, _: ?[*:0]const u16, _: ?[*:0]const u16) callconv(cc) i32 {
    return changeConfig(h, start_type);
}

pub fn ChangeServiceConfigA(h: usize, _: u32, start_type: u32, _: u32, _: ?[*:0]const u8, _: ?[*:0]const u8, _: ?*u32, _: ?[*:0]const u8, _: ?[*:0]const u8, _: ?[*:0]const u8, _: ?[*:0]const u8) callconv(cc) i32 {
    return changeConfig(h, start_type);
}

// Descriptions, failure actions ...: accepted, not kept
pub fn ChangeServiceConfig2W(h: usize, _: u32, _: ?*anyopaque) callconv(cc) i32 {
    _ = handleOf(h, service_tag) orelse return fail(E_INVALID_HANDLE);
    return 1;
}

pub fn ChangeServiceConfig2A(h: usize, _: u32, _: ?*anyopaque) callconv(cc) i32 {
    _ = handleOf(h, service_tag) orelse return fail(E_INVALID_HANDLE);
    return 1;
}

// The database's lock: one, nothing waits on it here
pub fn LockServiceDatabase(m: usize) callconv(cc) usize {
    _ = handleOf(m, manager_tag) orelse {
        core.setLast(E_INVALID_HANDLE);
        return 0;
    };
    return 0x53434C4B; // "SCLK"
}

pub fn UnlockServiceDatabase(lock: usize) callconv(cc) i32 {
    return if (lock == 0x53434C4B) 1 else fail(1071); // ERROR_INVALID_SERVICE_LOCK
}

// A service's security: as a file's (no DACL: everyone's); set: kept
// as ZDOS's admin rule (start and stop: admins)
pub fn QueryServiceObjectSecurity(h: usize, _: u32, out: ?[*]u8, size: u32, need: ?*u32) callconv(cc) i32 {
    _ = handleOf(h, service_tag) orelse handleOf(h, manager_tag) orelse return fail(E_INVALID_HANDLE);
    return core.openDescriptor(out, size, need);
}

pub fn SetServiceObjectSecurity(h: usize, _: u32, _: ?*anyopaque) callconv(cc) i32 {
    _ = handleOf(h, service_tag) orelse handleOf(h, manager_tag) orelse return fail(E_INVALID_HANDLE);
    return 1;
}

// THE SERVICE'S SIDE: a program ZDOS started as a service

const Entry = extern struct { name: ?*const anyopaque, proc: ?*const anyopaque };
const ServiceMain = *const fn (u32, ?*const anyopaque) callconv(cc) void;
const HandlerEx = *const fn (u32, u32, ?*anyopaque, ?*anyopaque) callconv(cc) u32;
const Handler = *const fn (u32) callconv(cc) void;

const max_services = 8;
const Running = struct {
    name: [32]u16 = @splat(0),
    name8: [32]u8 = @splat(0), // the A dispatcher's argv[0]
    wide: bool = true,
    main: ?ServiceMain = null,
    handler: ?*const anyopaque = null,
    ex: bool = false,
    ctx: ?*anyopaque = null,
    state: std.atomic.Value(u32) = .init(SERVICE_START_PENDING),
    argv: [2]?*const anyopaque = .{ null, null },
};
var mains: [max_services]Running = undefined;
var running_n: usize = 0;
var stop_asked = std.atomic.Value(u32).init(0);
var news = std.atomic.Value(u32).init(0);

fn onSignal(_: i32) callconv(abi.cc) void {
    stop_asked.store(1, .release);
    _ = news.fetchAdd(1, .release);
    _ = zdos.table().threads.futex_wake(&news.raw, 64, 0xFFFFFFFF);
}

// Whether ZDOS runs this program as one of its services
fn startedAsService() bool {
    const me = zdos.table().tasks.id();
    var i: u32 = 0;
    var info: abi.ServiceInfo = .{};
    while (S().info(i, &info)) : (i += 1) {
        if (info.task == me) return true;
    }
    return false;
}

fn serviceThread(arg: ?*anyopaque) callconv(cc) u32 {
    const r: *Running = @ptrCast(@alignCast(arg.?));
    r.argv[0] = if (r.wide) @ptrCast(&r.name) else @ptrCast(&r.name8);
    r.main.?(1, @ptrCast(&r.argv));
    return 0;
}

fn dispatch(table: ?*const anyopaque, wide: bool) i32 {
    const t: [*]const Entry = @ptrCast(@alignCast(table orelse return fail(E_INVALID_PARAMETER)));
    if (!startedAsService()) return fail(E_FAILED_SERVICE_CONTROLLER_CONNECT);
    const k = core.kernelTable() orelse return fail(E_FAILED_SERVICE_CONTROLLER_CONNECT);
    running_n = 0;
    var i: usize = 0;
    while (t[i].proc != null and running_n < max_services) : (i += 1) {
        const r = &mains[running_n];
        r.* = .{ .main = @ptrCast(@alignCast(t[i].proc.?)), .wide = wide };
        if (t[i].name) |n| {
            if (wide) {
                const s: [*:0]const u16 = @ptrCast(@alignCast(n));
                const len = @min(std.mem.len(s), r.name.len - 1);
                @memcpy(r.name[0..len], s[0..len]);
            } else {
                const s: [*:0]const u8 = @ptrCast(n);
                const len = @min(std.mem.len(s), r.name.len - 1);
                for (s[0..len], 0..) |c, j| r.name[j] = c;
                @memcpy(r.name8[0..len], s[0..len]);
            }
        }
        running_n += 1;
    }
    if (running_n == 0) return fail(E_INVALID_DATA);
    const one: u64 = 1;
    zdos.table().signals.set_handler(&onSignal, one << abi.Signal.term | one << abi.Signal.int, 0);
    for (mains[0..running_n]) |*r| {
        const th = k.CreateThread(null, 0, &serviceThread, r, 0, null);
        if (th != 0) _ = k.CloseHandle(th) else r.state.store(SERVICE_STOPPED, .release);
    }
    // until every service says it stopped; a stop passed on once:
    var told = false;
    while (true) {
        const seen = news.load(.acquire);
        var all_stopped = true;
        for (mains[0..running_n]) |*r| {
            if (r.state.load(.acquire) != SERVICE_STOPPED) all_stopped = false;
        }
        if (all_stopped) return 1;
        if (stop_asked.load(.acquire) != 0 and !told) {
            told = true;
            for (mains[0..running_n]) |*r| {
                const hp = r.handler orelse continue;
                if (r.ex) {
                    _ = @as(HandlerEx, @ptrCast(@alignCast(hp)))(SERVICE_CONTROL_STOP, 0, null, r.ctx);
                } else @as(Handler, @ptrCast(@alignCast(hp)))(SERVICE_CONTROL_STOP);
            }
        }
        _ = zdos.table().threads.futex_wait(&news.raw, seen, 500, 0xFFFFFFFF);
    }
}

pub fn StartServiceCtrlDispatcherW(table: ?*const anyopaque) callconv(cc) i32 {
    return dispatch(table, true);
}

pub fn StartServiceCtrlDispatcherA(table: ?*const anyopaque) callconv(cc) i32 {
    return dispatch(table, false);
}

// The status handle: the running service's entry (by name; with
// one service, that one)
fn register(name: []const u16, handler: ?*const anyopaque, ex: bool, ctx: ?*anyopaque) usize {
    for (mains[0..running_n]) |*r| {
        const n = std.mem.indexOfScalar(u16, &r.name, 0) orelse r.name.len;
        if (running_n == 1 or std.mem.eql(u16, r.name[0..n], name)) {
            r.handler = handler;
            r.ex = ex;
            r.ctx = ctx;
            return @intFromPtr(r);
        }
    }
    core.setLast(E_SERVICE_DOES_NOT_EXIST);
    return 0;
}

fn wideName(p: ?*const anyopaque, wide: bool, buf: []u16) []const u16 {
    const q = p orelse return buf[0..0];
    if (wide) {
        const s: [*:0]const u16 = @ptrCast(@alignCast(q));
        return s[0..@min(std.mem.len(s), buf.len)];
    }
    const s: [*:0]const u8 = @ptrCast(q);
    const n = @min(std.mem.len(s), buf.len);
    for (s[0..n], 0..) |c, j| buf[j] = c;
    return buf[0..n];
}

pub fn RegisterServiceCtrlHandlerW(name: ?[*:0]const u16, handler: ?*const anyopaque) callconv(cc) usize {
    var b: [32]u16 = undefined;
    return register(wideName(name, true, &b), handler, false, null);
}

pub fn RegisterServiceCtrlHandlerA(name: ?[*:0]const u8, handler: ?*const anyopaque) callconv(cc) usize {
    var b: [32]u16 = undefined;
    return register(wideName(name, false, &b), handler, false, null);
}

pub fn RegisterServiceCtrlHandlerExW(name: ?[*:0]const u16, handler: ?*const anyopaque, ctx: ?*anyopaque) callconv(cc) usize {
    var b: [32]u16 = undefined;
    return register(wideName(name, true, &b), handler, true, ctx);
}

pub fn RegisterServiceCtrlHandlerExA(name: ?[*:0]const u8, handler: ?*const anyopaque, ctx: ?*anyopaque) callconv(cc) usize {
    var b: [32]u16 = undefined;
    return register(wideName(name, false, &b), handler, true, ctx);
}

// The state it reports (SERVICE_STATUS' second DWORD) is kept: the
// dispatcher returns once all are SERVICE_STOPPED
pub fn SetServiceStatus(h: usize, st: ?*const anyopaque) callconv(cc) i32 {
    for (mains[0..running_n]) |*r| {
        if (@intFromPtr(r) != h) continue;
        const s: [*]const u8 = @ptrCast(st orelse return fail(E_INVALID_PARAMETER));
        r.state.store(std.mem.readInt(u32, s[4..8], .little), .release);
        _ = news.fetchAdd(1, .release);
        _ = zdos.table().threads.futex_wake(&news.raw, 64, 0xFFFFFFFF);
        return 1;
    }
    return fail(E_INVALID_HANDLE);
}
