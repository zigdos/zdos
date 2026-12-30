// THE GL FUNCTIONS: named ones here, typed variants (glVertex3fv,
// glLighti) made by find
const std = @import("std");
const context = @import("context.zig");
const commands = @import("commands.zig");
const lists = @import("lists.zig");
const gets = @import("gets.zig");
const textures = @import("textures.zig");
const Context = context.Context;
const Error = context.Error;
const F4 = [4]f32;
const P = ?*anyopaque;
// Windows' convention
const cc: std.builtin.CallingConvention = if (@import("builtin").cpu.arch == .x86) .{ .x86_stdcall = .{} } else @import("abi").cc;

pub var current: ?*Context = null;
// The window may have a new size
pub var on_viewport: ?*const fn (c: *Context) void = null;

inline fn run(comptime name: []const u8, args: anytype) void {
    commands.call(current orelse return, name, args);
}

fn bad(e: u32) void {
    if (current) |c| c.fail(e);
}

// VARIANTS

const Group = struct { []const u8, commands.Kind, bool }; // normalized
const attributes = [_]Group{ .{ "Vertex", .vertex, false }, .{ "Color", .color, true }, .{ "SecondaryColor", .second, true }, .{ "Normal", .normal, true }, .{ "TexCoord", .coord, false }, .{ "MultiTexCoord", .coord, false }, .{ "FogCoord", .fog, false }, .{ "RasterPos", .position, false }, .{ "WindowPos", .window, false } };

// Parameters by name: the command, its leading arguments
const parameters = [_]struct { []const u8, []const u8, usize }{ .{ "Light", "light", 2 }, .{ "LightModel", "lightModel", 1 }, .{ "Material", "material", 2 }, .{ "Fog", "fog", 1 }, .{ "TexEnv", "texEnv", 2 }, .{ "TexGen", "texGen", 2 }, .{ "TexParameter", "texParameter", 2 }, .{ "PointParameter", "pointParameter", 1 } };

const matrices = [_]struct { []const u8, []const u8 }{ .{ "LoadMatrix", "loadMatrix" }, .{ "MultMatrix", "multMatrix" }, .{ "LoadTransposeMatrix", "loadMatrix" }, .{ "MultTransposeMatrix", "multMatrix" } };

fn number(v: anytype, comptime norm: bool) f32 {
    const T = @TypeOf(v);
    if (@typeInfo(T) == .float) return @floatCast(v);
    const x: f64 = @floatFromInt(v);
    if (!norm) return @floatCast(x);
    return @floatCast(@max(-1, x / @as(f64, @floatFromInt(std.math.maxInt(T)))));
}

// "Vertex3fv" is "Vertex" and "3fv"
fn rest(comptime name: []const u8, comptime base: []const u8) ?[]const u8 {
    if (!std.mem.startsWith(u8, name, base)) return null;
    const r = name[base.len..];
    if (r.len == 0 or r.len > 4) return null;
    for (r) |c| if (std.mem.indexOfScalar(u8, "1234bdfisuv", c) == null) return null;
    return r;
}

// How many values a parameter has
fn valuesOf(name: u32) usize {
    return switch (name) {
        0x1200...0x1203, 0x1600, 0x1602, 0xB53, 0xB66, 0x1004, 0x2201, 0x2501, 0x2502 => 4,
        0x1204, 0x1603, 0x8129 => 3,
        else => 1,
    };
}

fn isColor(name: u32) bool {
    return switch (name) {
        0x1200...0x1202, 0x1600, 0x1602, 0xB53, 0xB66, 0x1004, 0x2201 => true,
        else => false,
    };
}

fn attribute(comptime g: Group, comptime tail: []const u8, comptime F: type) F {
    const n = if (tail[0] >= '1' and tail[0] <= '4') tail[0] - '0' else if (g[1] == .normal) 3 else 1;
    const lead: usize = @intFromBool(std.mem.eql(u8, g[0], "MultiTexCoord"));
    const put = struct {
        inline fn put(unit: u32, v: anytype) void {
            var o: F4 = .{ 0, 0, 0, 1 };
            inline for (0..n) |i| o[i] = number(v[i], g[2]);
            if (g[1] == .coord and lead == 1 and unit < 0x84C0) return bad(Error.invalid_enum);
            run("attribute", .{ g[1], if (lead == 1) unit - 0x84C0 else 0, o });
        }
    }.put;
    const params = @typeInfo(@typeInfo(F).pointer.child).@"fn".params;
    if (tail[tail.len - 1] == 'v') {
        const A = params[lead].type.?;
        return if (lead == 1) &struct {
            fn f(u: u32, p: A) callconv(cc) void {
                put(u, p orelse return);
            }
        }.f else &struct {
            fn f(p: A) callconv(cc) void {
                put(0, p orelse return);
            }
        }.f;
    }
    const T = params[lead].type.?;
    return switch (lead * 10 + n) {
        1 => &struct {
            fn f(a: T) callconv(cc) void {
                put(0, .{a});
            }
        }.f,
        2 => &struct {
            fn f(a: T, b: T) callconv(cc) void {
                put(0, .{ a, b });
            }
        }.f,
        3 => &struct {
            fn f(a: T, b: T, c: T) callconv(cc) void {
                put(0, .{ a, b, c });
            }
        }.f,
        4 => &struct {
            fn f(a: T, b: T, c: T, d: T) callconv(cc) void {
                put(0, .{ a, b, c, d });
            }
        }.f,
        11 => &struct {
            fn f(u: u32, a: T) callconv(cc) void {
                put(u, .{a});
            }
        }.f,
        12 => &struct {
            fn f(u: u32, a: T, b: T) callconv(cc) void {
                put(u, .{ a, b });
            }
        }.f,
        13 => &struct {
            fn f(u: u32, a: T, b: T, c: T) callconv(cc) void {
                put(u, .{ a, b, c });
            }
        }.f,
        else => &struct {
            fn f(u: u32, a: T, b: T, c: T, d: T) callconv(cc) void {
                put(u, .{ a, b, c, d });
            }
        }.f,
    };
}

fn parameter(comptime command: []const u8, comptime lead: usize, comptime tail: []const u8, comptime F: type) F {
    const T = @typeInfo(@typeInfo(F).pointer.child).@"fn".params[lead].type.?;
    const list = tail[tail.len - 1] == 'v';
    const values = struct {
        fn values(name: u32, v: T) F4 {
            var o: F4 = .{ 0, 0, 0, 0 };
            if (!list) {
                o[0] = number(v, false);
                return o;
            }
            const p = v orelse return o;
            const color = isColor(name);
            for (o[0..valuesOf(name)], 0..) |*q, i| q.* = if (color) number(p[i], true) else number(p[i], false);
            return o;
        }
    }.values;
    return if (lead == 1) &struct {
        fn f(name: u32, v: T) callconv(cc) void {
            run(command, .{ name, values(name, v) });
        }
    }.f else &struct {
        fn f(target: u32, name: u32, v: T) callconv(cc) void {
            run(command, .{ target, name, values(name, v) });
        }
    }.f;
}

// What nothing here draws: an error, or 0
fn nothing(comptime F: type) F {
    const info = @typeInfo(@typeInfo(F).pointer.child).@"fn";
    const R = info.return_type.?;
    const n = info.params.len;
    comptime var A: [11]type = @splat(u32);
    inline for (info.params, 0..) |p, i| A[i] = p.type.?;
    const no = struct {
        fn no() R {
            bad(Error.invalid_operation);
            return if (R == void) {} else if (@typeInfo(R) == .optional) null else 0;
        }
    }.no;
    return switch (n) {
        0 => &struct {
            fn f() callconv(cc) R {
                return no();
            }
        }.f,
        1 => &struct {
            fn f(_: A[0]) callconv(cc) R {
                return no();
            }
        }.f,
        2 => &struct {
            fn f(_: A[0], _: A[1]) callconv(cc) R {
                return no();
            }
        }.f,
        3 => &struct {
            fn f(_: A[0], _: A[1], _: A[2]) callconv(cc) R {
                return no();
            }
        }.f,
        4 => &struct {
            fn f(_: A[0], _: A[1], _: A[2], _: A[3]) callconv(cc) R {
                return no();
            }
        }.f,
        5 => &struct {
            fn f(_: A[0], _: A[1], _: A[2], _: A[3], _: A[4]) callconv(cc) R {
                return no();
            }
        }.f,
        6 => &struct {
            fn f(_: A[0], _: A[1], _: A[2], _: A[3], _: A[4], _: A[5]) callconv(cc) R {
                return no();
            }
        }.f,
        7 => &struct {
            fn f(_: A[0], _: A[1], _: A[2], _: A[3], _: A[4], _: A[5], _: A[6]) callconv(cc) R {
                return no();
            }
        }.f,
        8 => &struct {
            fn f(_: A[0], _: A[1], _: A[2], _: A[3], _: A[4], _: A[5], _: A[6], _: A[7]) callconv(cc) R {
                return no();
            }
        }.f,
        9 => &struct {
            fn f(_: A[0], _: A[1], _: A[2], _: A[3], _: A[4], _: A[5], _: A[6], _: A[7], _: A[8]) callconv(cc) R {
                return no();
            }
        }.f,
        10 => &struct {
            fn f(_: A[0], _: A[1], _: A[2], _: A[3], _: A[4], _: A[5], _: A[6], _: A[7], _: A[8], _: A[9]) callconv(cc) R {
                return no();
            }
        }.f,
        else => &struct {
            fn f(_: A[0], _: A[1], _: A[2], _: A[3], _: A[4], _: A[5], _: A[6], _: A[7], _: A[8], _: A[9], _: A[10]) callconv(cc) R {
                return no();
            }
        }.f,
    };
}

pub fn find(comptime full: []const u8, comptime F: type) F {
    @setEvalBranchQuota(100000);
    if (@hasDecl(named, full)) return &@field(named, full);
    const name = full[2..];
    inline for (attributes) |g| if (comptime rest(name, g[0])) |tail| return attribute(g, tail, F);
    inline for (parameters) |g| if (comptime rest(name, g[0])) |tail| return parameter(g[1], g[2], tail, F);
    inline for (matrices) |g| if (comptime rest(name, g[0])) |_| {
        const T = @typeInfo(@typeInfo(F).pointer.child).@"fn".params[0].type.?;
        const across = std.mem.indexOf(u8, name, "Transpose") != null;
        return &struct {
            fn f(p: T) callconv(cc) void {
                const v = p orelse return;
                var m: context.Matrix = undefined;
                for (&m, 0..) |*o, i| o.* = @floatCast(v[if (across) (i % 4) * 4 + i / 4 else i]);
                run(g[1], .{m});
            }
        }.f;
    };
    inline for (.{ "Rotate", "Scale", "Translate" }) |base| if (comptime rest(name, base)) |_| {
        const T = @typeInfo(@typeInfo(F).pointer.child).@"fn".params[0].type.?;
        return if (comptime std.mem.eql(u8, base, "Rotate")) &struct {
            fn f(a: T, x: T, y: T, z: T) callconv(cc) void {
                run("multMatrix", .{rotation(@floatCast(a), @floatCast(x), @floatCast(y), @floatCast(z))});
            }
        }.f else &struct {
            fn f(x: T, y: T, z: T) callconv(cc) void {
                var m = context.identity;
                const v = [3]f32{ @floatCast(x), @floatCast(y), @floatCast(z) };
                const from: usize = if (comptime std.mem.eql(u8, base, "Scale")) 0 else 12;
                const step: usize = if (from == 0) 5 else 1;
                for (v, 0..) |q, i| m[from + i * step] = q;
                run("multMatrix", .{m});
            }
        }.f;
    };
    if (comptime rest(name, "Rect")) |tail| {
        const T = @typeInfo(@typeInfo(F).pointer.child).@"fn".params[0].type.?;
        return if (tail[tail.len - 1] == 'v') &struct {
            fn f(p: T, q: T) callconv(cc) void {
                const a = p orelse return;
                const b = q orelse return;
                run("rect", .{ number(a[0], false), number(a[1], false), number(b[0], false), number(b[1], false) });
            }
        }.f else &struct {
            fn f(a: T, b: T, c: T, d: T) callconv(cc) void {
                run("rect", .{ number(a, false), number(b, false), number(c, false), number(d, false) });
            }
        }.f;
    }
    inline for (.{ "Boolean", "Double", "Float", "Integer" }) |base| if (comptime std.mem.eql(u8, name, "Get" ++ base ++ "v")) {
        const T = @typeInfo(@typeInfo(F).pointer.child).@"fn".params[1].type.?;
        return &struct {
            fn f(what: u32, out: T) callconv(cc) void {
                var v: [16]f64 = undefined;
                const n = gets.get(current orelse return, what, &v) orelse return bad(Error.invalid_enum);
                const o = out orelse return;
                for (v[0..n], 0..) |q, i| o[i] = into(@TypeOf(o[0]), q, comptime std.mem.eql(u8, base, "Boolean"), gets.normalized(what));
            }
        }.f;
    };
    inline for (gets.queries) |g| if (comptime rest(name, "Get" ++ g)) |_| {
        const T = @typeInfo(@typeInfo(F).pointer.child).@"fn".params[2].type.?;
        return &struct {
            fn f(a: u32, what: u32, out: T) callconv(cc) void {
                var v: [16]f64 = undefined;
                const n = @field(gets, g)(current orelse return, a, what, &v) orelse return bad(Error.invalid_enum);
                const o = out orelse return;
                for (v[0..n], 0..) |q, i| o[i] = into(@TypeOf(o[0]), q, false, isColor(what));
            }
        }.f;
    };
    return nothing(F);
}

fn into(comptime T: type, v: f64, comptime truth: bool, norm: bool) T {
    if (truth) return @intFromBool(v != 0);
    if (@typeInfo(T) == .float) return @floatCast(v);
    const k = if (norm) v * 2147483647 else @round(v);
    return @intFromFloat(std.math.clamp(k, std.math.minInt(T), std.math.maxInt(T)));
}

fn rotation(degrees: f32, x0: f32, y0: f32, z0: f32) context.Matrix {
    const l = @sqrt(x0 * x0 + y0 * y0 + z0 * z0);
    if (l == 0) return context.identity;
    const x = x0 / l;
    const y = y0 / l;
    const z = z0 / l;
    const s = @sin(degrees * std.math.pi / 180.0);
    const c = @cos(degrees * std.math.pi / 180.0);
    const k = 1 - c;
    return .{ x * x * k + c, y * x * k + z * s, x * z * k - y * s, 0, x * y * k - z * s, y * y * k + c, y * z * k + x * s, 0, x * z * k + y * s, y * z * k - x * s, z * z * k + c, 0, 0, 0, 0, 1 };
}

fn Pointer(comptime field: []const u8, comptime sized: bool) type {
    return struct {
        fn put(size: i32, kind: u32, stride: i32, p: P) void {
            const c = current orelse return;
            const low: i32 = if (comptime std.mem.eql(u8, field, "vertex")) 2 else if (comptime std.mem.eql(u8, field, "coords")) 1 else 3;
            if (sized and (size < low or size > 4) or stride < 0) return c.fail(Error.invalid_value);
            if (commands.width(kind) == 0) return c.fail(Error.invalid_enum);
            const q = if (comptime std.mem.eql(u8, field, "coords")) &c.arrays.coords[c.arrays.active] else &@field(c.arrays, field);
            q.kind = kind;
            q.stride = @intCast(stride);
            q.at = @intFromPtr(p);
            q.buffer = c.array_buffer;
            if (sized) q.size = @intCast(size);
        }
    };
}

fn clientArray(c: *Context, what: u32) ?*context.Array {
    return switch (what) {
        0x8074 => &c.arrays.vertex,
        0x8075 => &c.arrays.normal,
        0x8076 => &c.arrays.color,
        0x8078 => &c.arrays.coords[c.arrays.active],
        0x8079 => &c.arrays.edge,
        0x8457 => &c.arrays.fog,
        0x845E => &c.arrays.second,
        else => null,
    };
}

fn bufferOf(c: *Context, target: u32) ?*context.Buffer {
    const n = switch (target) {
        0x8892 => c.array_buffer,
        0x8893 => c.element_buffer,
        else => {
            c.fail(Error.invalid_enum);
            return null;
        },
    };
    return c.shared.buffers.get(n) orelse {
        c.fail(Error.invalid_operation);
        return null;
    };
}

fn freshName(map: anytype, n: usize) u32 {
    var from: u32 = 1;
    search: while (true) {
        for (0..n) |i| if (map.contains(from + @as(u32, @intCast(i)))) {
            from += @as(u32, @intCast(i)) + 1;
            continue :search;
        };
        return from;
    }
}

fn unpacked(c: *Context, w: i32, h: i32, format: u32, kind: u32, data: P) ?[]u32 {
    if (w < 0 or h < 0 or w > context.max_size or h > context.max_size) {
        c.fail(Error.invalid_value);
        return null;
    }
    if (textures.pixelBytes(format, kind) == 0) {
        c.fail(Error.invalid_enum);
        return null;
    }
    const o = c.a.alloc(u32, @intCast(w * h)) catch {
        c.fail(Error.out_of_memory);
        return null;
    };
    if (data) |p| textures.unpack(o, @intCast(w), @intCast(h), format, kind, @ptrCast(p), &c.unpack) else @memset(o, 0);
    return o;
}

// w x h x d pixels of a volume
fn slices(c: *Context, w: i32, h: i32, d: i32, format: u32, kind: u32, data: P) ?[]u32 {
    if (@min(w, h, d) < 0 or @max(w, h, d) > context.max_depth) {
        c.fail(Error.invalid_value);
        return null;
    }
    const n = textures.pixelBytes(format, kind);
    if (n == 0) {
        c.fail(Error.invalid_enum);
        return null;
    }
    const wide: usize = @intCast(w);
    const high: usize = @intCast(h);
    const o = c.a.alloc(u32, wide * high * @as(usize, @intCast(d))) catch {
        c.fail(Error.out_of_memory);
        return null;
    };
    const s = &c.unpack;
    const from: [*]const u8 = @ptrCast(data orelse {
        @memset(o, 0);
        return o;
    });
    const step = (if (s.rows > 0) s.rows else high) * textures.pitchOf(s, wide, n);
    for (0..@intCast(d)) |z| textures.unpack(o[z * wide * high ..][0 .. wide * high], wide, high, format, kind, from + (s.skip_slices + z) * step, s);
    return o;
}

const zero4: F4 = @splat(0);
const tx = @import("../d3d/device.zig").tx;

fn compressed(c: *Context, w: i32, h: i32, format: u32, data: P) ?[]u32 {
    const n: u8 = switch (format) {
        0x83F0, 0x83F1 => 1,
        0x83F2 => 3,
        0x83F3 => 5,
        else => {
            c.fail(Error.invalid_enum);
            return null;
        },
    };
    const o = unpacked(c, w, h, 0x1908, 0x1401, null) orelse return null;
    if (data) |p| if (w > 0 and h > 0) tx.convert(o, w, h, @ptrCast(p), 0, .{ .dxt = @intCast(n) }, null);
    return o;
}

// NAMED FUNCTIONS

pub const named = struct {
    pub fn glAlphaFunc(f: u32, ref: f32) callconv(cc) void {
        run("alphaFunc", .{ f, ref });
    }
    pub fn glAreTexturesResident(n: i32, _: ?[*]const u32, out: ?[*]u8) callconv(cc) u8 {
        if (out) |o| @memset(o[0..@intCast(@max(0, n))], 1);
        return 1;
    }
    pub fn glPrioritizeTextures(_: i32, _: ?[*]const u32, _: ?[*]const f32) callconv(cc) void {}
    pub fn glArrayElement(i: i32) callconv(cc) void {
        commands.arrayElement(current orelse return, @intCast(@max(0, i)));
    }
    pub fn glBegin(mode: u32) callconv(cc) void {
        run("begin", .{mode});
    }
    pub fn glEnd() callconv(cc) void {
        run("end", .{});
    }
    pub fn glEdgeFlag(on: u8) callconv(cc) void {
        run("attribute", .{ commands.Kind.edge, 0, F4{ @floatFromInt(on), 0, 0, 0 } });
    }
    pub fn glEdgeFlagv(on: ?[*]const u8) callconv(cc) void {
        glEdgeFlag((on orelse return)[0]);
    }
    pub fn glBindTexture(target: u32, name: u32) callconv(cc) void {
        run("bindTexture", .{ target, name });
    }
    pub fn glBlendFunc(s: u32, d: u32) callconv(cc) void {
        run("blendFunc", .{ s, d, s, d });
    }
    pub fn glBlendFuncSeparate(s: u32, d: u32, sa: u32, da: u32) callconv(cc) void {
        run("blendFunc", .{ s, d, sa, da });
    }
    pub fn glBlendEquation(op: u32) callconv(cc) void {
        run("blendEquation", .{ op, op });
    }
    pub fn glBlendEquationSeparate(op: u32, op_alpha: u32) callconv(cc) void {
        run("blendEquation", .{ op, op_alpha });
    }
    pub fn glBlendColor(r: f32, g: f32, b: f32, a: f32) callconv(cc) void {
        run("blendColor", .{F4{ r, g, b, a }});
    }
    pub fn glClear(mask: u32) callconv(cc) void {
        run("clear", .{mask});
    }
    pub fn glClearColor(r: f32, g: f32, b: f32, a: f32) callconv(cc) void {
        run("clearColor", .{F4{ r, g, b, a }});
    }
    pub fn glClearDepth(z: f64) callconv(cc) void {
        run("clearDepth", .{@as(f32, @floatCast(z))});
    }
    pub fn glClearStencil(v: i32) callconv(cc) void {
        run("clearStencil", .{v});
    }
    pub fn glClipPlane(plane: u32, v: ?[*]const f64) callconv(cc) void {
        const p = v orelse return;
        run("clipPlane", .{ plane, F4{ @floatCast(p[0]), @floatCast(p[1]), @floatCast(p[2]), @floatCast(p[3]) } });
    }
    pub fn glColorMask(r: u8, g: u8, b: u8, a: u8) callconv(cc) void {
        run("colorMask", .{@as(u32, @intFromBool(r != 0)) | @as(u32, @intFromBool(g != 0)) << 1 | @as(u32, @intFromBool(b != 0)) << 2 | @as(u32, @intFromBool(a != 0)) << 3});
    }
    pub fn glColorMaterial(face: u32, mode: u32) callconv(cc) void {
        run("colorMaterial", .{ face, mode });
    }
    pub fn glCullFace(face: u32) callconv(cc) void {
        run("cullFace", .{face});
    }
    pub fn glFrontFace(way: u32) callconv(cc) void {
        run("frontFace", .{way});
    }
    pub fn glDepthFunc(f: u32) callconv(cc) void {
        run("depthFunc", .{f});
    }
    pub fn glDepthMask(on: u8) callconv(cc) void {
        run("depthMask", .{@as(u32, on)});
    }
    pub fn glDepthRange(near: f64, far: f64) callconv(cc) void {
        run("depthRange", .{ @as(f32, @floatCast(near)), @as(f32, @floatCast(far)) });
    }
    pub fn glEnable(cap: u32) callconv(cc) void {
        run("setCap", .{ cap, 1 });
    }
    pub fn glDisable(cap: u32) callconv(cc) void {
        run("setCap", .{ cap, 0 });
    }
    pub fn glIsEnabled(cap: u32) callconv(cc) u8 {
        return @intFromBool(gets.enabled(current orelse return 0, cap));
    }
    pub fn glDrawBuffer(b: u32) callconv(cc) void {
        run("drawBuffer", .{b});
    }
    pub fn glReadBuffer(_: u32) callconv(cc) void {}
    pub fn glHint(_: u32, _: u32) callconv(cc) void {}
    pub fn glLogicOp(_: u32) callconv(cc) void {}
    pub fn glPolygonStipple(_: ?[*]const u8) callconv(cc) void {}
    pub fn glSampleCoverage(_: f32, _: u8) callconv(cc) void {}
    pub fn glClearAccum(_: f32, _: f32, _: f32, _: f32) callconv(cc) void {}
    pub fn glClearIndex(_: f32) callconv(cc) void {}
    pub fn glIndexMask(_: u32) callconv(cc) void {}
    pub fn glPixelTransferf(_: u32, _: f32) callconv(cc) void {}
    pub fn glPixelTransferi(_: u32, _: i32) callconv(cc) void {}
    pub fn glLockArraysEXT(_: i32, _: i32) callconv(cc) void {}
    pub fn glUnlockArraysEXT() callconv(cc) void {}
    pub fn glFinish() callconv(cc) void {
        (current orelse return).submit();
    }
    pub fn glFlush() callconv(cc) void {
        (current orelse return).submit();
    }
    pub fn glGetError() callconv(cc) u32 {
        const c = current orelse return Error.invalid_operation;
        defer c.err = 0;
        return c.err;
    }
    pub fn glGetString(what: u32) callconv(cc) ?[*]const u8 {
        const c = current orelse return null;
        return switch (what) {
            0x1F00 => "ZDOS",
            0x1F01 => if (c.r.gpu != null) "ZDOS OpenGL, GPU" else "ZDOS OpenGL, CPU",
            0x1F02 => "1.2 ZDOS",
            0x1F03 => gets.extensions,
            else => blk: {
                c.fail(Error.invalid_enum);
                break :blk null;
            },
        };
    }
    pub fn glLineWidth(w: f32) callconv(cc) void {
        run("lineWidth", .{w});
    }
    pub fn glLineStipple(factor: i32, pattern: u16) callconv(cc) void {
        run("lineStipple", .{ factor, @as(u32, pattern) });
    }
    pub fn glPointSize(size: f32) callconv(cc) void {
        run("pointSize", .{size});
    }
    pub fn glPolygonMode(face: u32, mode: u32) callconv(cc) void {
        run("polygonMode", .{ face, mode });
    }
    pub fn glPolygonOffset(factor: f32, units: f32) callconv(cc) void {
        run("polygonOffset", .{ factor, units });
    }
    pub fn glScissor(x: i32, y: i32, w: i32, h: i32) callconv(cc) void {
        run("scissor", .{ x, y, w, h });
    }
    pub fn glShadeModel(mode: u32) callconv(cc) void {
        run("shadeModel", .{mode});
    }
    pub fn glStencilFunc(f: u32, ref: i32, mask: u32) callconv(cc) void {
        run("stencilFunc", .{ 0, f, ref, mask });
    }
    pub fn glStencilFuncSeparate(face: u32, f: u32, ref: i32, mask: u32) callconv(cc) void {
        run("stencilFunc", .{ face, f, ref, mask });
    }
    pub fn glStencilOp(a: u32, b: u32, c: u32) callconv(cc) void {
        run("stencilOp", .{ 0, a, b, c });
    }
    pub fn glStencilOpSeparate(face: u32, a: u32, b: u32, c: u32) callconv(cc) void {
        run("stencilOp", .{ face, a, b, c });
    }
    pub fn glStencilMask(mask: u32) callconv(cc) void {
        run("stencilMask", .{ 0, mask });
    }
    pub fn glStencilMaskSeparate(face: u32, mask: u32) callconv(cc) void {
        run("stencilMask", .{ face, mask });
    }
    pub fn glActiveStencilFaceEXT(face: u32) callconv(cc) void {
        run("stencilFace", .{face});
    }

    // MATRICES

    pub fn glMatrixMode(mode: u32) callconv(cc) void {
        run("matrixMode", .{mode});
    }
    pub fn glLoadIdentity() callconv(cc) void {
        run("loadMatrix", .{context.identity});
    }
    pub fn glPushMatrix() callconv(cc) void {
        run("pushMatrix", .{});
    }
    pub fn glPopMatrix() callconv(cc) void {
        run("popMatrix", .{});
    }
    pub fn glViewport(x: i32, y: i32, w: i32, h: i32) callconv(cc) void {
        if (on_viewport) |f| f(current orelse return);
        run("viewport", .{ x, y, w, h });
    }
    pub fn glFrustum(l: f64, r: f64, b: f64, t: f64, n: f64, f: f64) callconv(cc) void {
        if (n <= 0 or f <= 0 or l == r or b == t or n == f) return bad(Error.invalid_value);
        var m: context.Matrix = @splat(0);
        m[0] = @floatCast(2 * n / (r - l));
        m[5] = @floatCast(2 * n / (t - b));
        m[8] = @floatCast((r + l) / (r - l));
        m[9] = @floatCast((t + b) / (t - b));
        m[10] = @floatCast(-(f + n) / (f - n));
        m[11] = -1;
        m[14] = @floatCast(-2 * f * n / (f - n));
        run("multMatrix", .{m});
    }
    pub fn glOrtho(l: f64, r: f64, b: f64, t: f64, n: f64, f: f64) callconv(cc) void {
        if (l == r or b == t or n == f) return bad(Error.invalid_value);
        var m = context.identity;
        m[0] = @floatCast(2 / (r - l));
        m[5] = @floatCast(2 / (t - b));
        m[10] = @floatCast(-2 / (f - n));
        m[12] = @floatCast(-(r + l) / (r - l));
        m[13] = @floatCast(-(t + b) / (t - b));
        m[14] = @floatCast(-(f + n) / (f - n));
        run("multMatrix", .{m});
    }

    // ARRAYS

    pub fn glVertexPointer(n: i32, kind: u32, stride: i32, p: P) callconv(cc) void {
        Pointer("vertex", true).put(n, kind, stride, p);
    }
    pub fn glNormalPointer(kind: u32, stride: i32, p: P) callconv(cc) void {
        Pointer("normal", false).put(3, kind, stride, p);
    }
    pub fn glColorPointer(n: i32, kind: u32, stride: i32, p: P) callconv(cc) void {
        Pointer("color", true).put(n, kind, stride, p);
    }
    pub fn glSecondaryColorPointer(n: i32, kind: u32, stride: i32, p: P) callconv(cc) void {
        Pointer("second", true).put(n, kind, stride, p);
    }
    pub fn glFogCoordPointer(kind: u32, stride: i32, p: P) callconv(cc) void {
        Pointer("fog", false).put(1, kind, stride, p);
    }
    pub fn glTexCoordPointer(n: i32, kind: u32, stride: i32, p: P) callconv(cc) void {
        Pointer("coords", true).put(n, kind, stride, p);
    }
    pub fn glEdgeFlagPointer(stride: i32, p: P) callconv(cc) void {
        Pointer("edge", false).put(1, 0x1401, stride, p);
    }
    pub fn glIndexPointer(_: u32, _: i32, _: P) callconv(cc) void {}
    pub fn glEnableClientState(what: u32) callconv(cc) void {
        const c = current orelse return;
        if (what == 0x8077) return;
        (clientArray(c, what) orelse return c.fail(Error.invalid_enum)).on = true;
    }
    pub fn glDisableClientState(what: u32) callconv(cc) void {
        const c = current orelse return;
        if (what == 0x8077) return;
        (clientArray(c, what) orelse return c.fail(Error.invalid_enum)).on = false;
    }
    pub fn glClientActiveTexture(unit: u32) callconv(cc) void {
        const c = current orelse return;
        if (unit < 0x84C0 or unit >= 0x84C0 + context.units) return c.fail(Error.invalid_enum);
        c.arrays.active = unit - 0x84C0;
    }
    pub fn glInterleavedArrays(format: u32, stride: i32, p: P) callconv(cc) void {
        const c = current orelse return;
        // texture size, color size and type, normal, vertex size:
        const F = struct { u8, u8, bool, bool, u8 };
        const all = [_]F{ .{ 0, 0, false, false, 2 }, .{ 0, 0, false, false, 3 }, .{ 0, 4, false, false, 2 }, .{ 0, 4, false, false, 3 }, .{ 0, 3, true, false, 3 }, .{ 0, 0, false, true, 3 }, .{ 0, 4, true, true, 3 }, .{ 2, 0, false, false, 3 }, .{ 4, 0, false, false, 4 }, .{ 2, 4, false, false, 3 }, .{ 2, 3, true, false, 3 }, .{ 2, 0, false, true, 3 }, .{ 2, 4, true, true, 3 }, .{ 4, 4, true, true, 4 } };
        if (format < 0x2A20 or format >= 0x2A20 + all.len) return c.fail(Error.invalid_enum);
        const f = all[format - 0x2A20];
        const color: usize = if (f[1] == 0) 0 else if (f[2]) @as(usize, f[1]) * 4 else 4;
        const normal: usize = if (f[3]) 12 else 0;
        const total = @as(usize, f[0]) * 4 + color + normal + @as(usize, f[4]) * 4;
        const step: i32 = if (stride == 0) @intCast(total) else stride;
        var at = @intFromPtr(p);
        const A = &c.arrays;
        A.edge.on = false;
        A.coords[A.active].on = f[0] > 0;
        A.color.on = color > 0;
        A.normal.on = f[3];
        A.vertex.on = true;
        if (f[0] > 0) glTexCoordPointer(f[0], 0x1406, step, @ptrFromInt(at));
        at += @as(usize, f[0]) * 4;
        if (color > 0) glColorPointer(f[1], if (f[2]) 0x1406 else 0x1401, step, @ptrFromInt(at));
        at += color;
        if (f[3]) glNormalPointer(0x1406, step, @ptrFromInt(at));
        at += normal;
        glVertexPointer(f[4], 0x1406, step, @ptrFromInt(at));
    }
    pub fn glDrawArrays(mode: u32, first: i32, count: i32) callconv(cc) void {
        if (first < 0 or count < 0) return bad(Error.invalid_value);
        commands.arrays(current orelse return, mode, @intCast(first), @intCast(count), null, 0x1405);
    }
    pub fn glDrawElements(mode: u32, count: i32, kind: u32, p: P) callconv(cc) void {
        const c = current orelse return;
        if (count < 0) return c.fail(Error.invalid_value);
        if (kind != 0x1401 and kind != 0x1403 and kind != 0x1405) return c.fail(Error.invalid_enum);
        var at = @intFromPtr(p);
        if (c.element_buffer != 0) at += @intFromPtr((c.shared.buffers.get(c.element_buffer) orelse return).bytes.ptr);
        if (at == 0) return;
        commands.arrays(c, mode, 0, @intCast(count), @ptrFromInt(at), kind);
    }
    pub fn glDrawRangeElements(mode: u32, _: u32, _: u32, count: i32, kind: u32, p: P) callconv(cc) void {
        glDrawElements(mode, count, kind, p);
    }
    pub fn glMultiDrawArrays(mode: u32, first: ?[*]const i32, count: ?[*]const i32, n: i32) callconv(cc) void {
        for (0..@intCast(@max(0, n))) |i| glDrawArrays(mode, first.?[i], count.?[i]);
    }
    pub fn glMultiDrawElements(mode: u32, count: ?[*]const i32, kind: u32, p: P, n: i32) callconv(cc) void {
        const all: [*]const P = @ptrCast(@alignCast(p orelse return));
        for (0..@intCast(@max(0, n))) |i| glDrawElements(mode, count.?[i], kind, all[i]);
    }

    // BUFFERS

    pub fn glGenBuffers(n: i32, out: ?[*]u32) callconv(cc) void {
        const c = current orelse return;
        for (0..@intCast(@max(0, n))) |i| {
            const name = freshName(c.shared.buffers, 1);
            const b = c.a.create(context.Buffer) catch return c.fail(Error.out_of_memory);
            b.* = .{};
            c.shared.buffers.put(c.a, name, b) catch return c.fail(Error.out_of_memory);
            out.?[i] = name;
        }
    }
    pub fn glBindBuffer(target: u32, name: u32) callconv(cc) void {
        const c = current orelse return;
        if (name != 0 and !c.shared.buffers.contains(name)) {
            const b = c.a.create(context.Buffer) catch return c.fail(Error.out_of_memory);
            b.* = .{};
            c.shared.buffers.put(c.a, name, b) catch return c.fail(Error.out_of_memory);
        }
        switch (target) {
            0x8892 => c.array_buffer = name,
            0x8893 => c.element_buffer = name,
            else => c.fail(Error.invalid_enum),
        }
    }
    pub fn glDeleteBuffers(n: i32, names: ?[*]const u32) callconv(cc) void {
        const c = current orelse return;
        for (0..@intCast(@max(0, n))) |i| {
            const name = names.?[i];
            const e = c.shared.buffers.fetchRemove(name) orelse continue;
            c.a.free(e.value.bytes);
            c.a.destroy(e.value);
            if (c.array_buffer == name) c.array_buffer = 0;
            if (c.element_buffer == name) c.element_buffer = 0;
        }
    }
    pub fn glIsBuffer(name: u32) callconv(cc) u8 {
        return @intFromBool((current orelse return 0).shared.buffers.contains(name));
    }
    pub fn glBufferData(target: u32, size: isize, data: P, usage: u32) callconv(cc) void {
        const c = current orelse return;
        const b = bufferOf(c, target) orelse return;
        if (size < 0) return c.fail(Error.invalid_value);
        const n: usize = @intCast(size);
        if (b.bytes.len != n) {
            const new = c.a.alignedAlloc(u8, 16, n) catch return c.fail(Error.out_of_memory);
            c.a.free(b.bytes);
            b.bytes = new;
        }
        if (data) |p| @memcpy(b.bytes, @as([*]const u8, @ptrCast(p))[0..n]);
        b.usage = usage;
        b.mapped = false;
    }
    pub fn glBufferSubData(target: u32, at: isize, size: isize, data: P) callconv(cc) void {
        const c = current orelse return;
        const b = bufferOf(c, target) orelse return;
        if (at < 0 or size < 0 or at + size > b.bytes.len) return c.fail(Error.invalid_value);
        const n: usize = @intCast(size);
        @memcpy(b.bytes[@intCast(at)..][0..n], @as([*]const u8, @ptrCast(data orelse return))[0..n]);
    }
    pub fn glGetBufferSubData(target: u32, at: isize, size: isize, data: P) callconv(cc) void {
        const c = current orelse return;
        const b = bufferOf(c, target) orelse return;
        if (at < 0 or size < 0 or at + size > b.bytes.len) return c.fail(Error.invalid_value);
        const n: usize = @intCast(size);
        @memcpy(@as([*]u8, @ptrCast(data orelse return))[0..n], b.bytes[@intCast(at)..][0..n]);
    }
    pub fn glMapBuffer(target: u32, access: u32) callconv(cc) P {
        const b = bufferOf(current orelse return null, target) orelse return null;
        b.mapped = true;
        b.access = access;
        return b.bytes.ptr;
    }
    pub fn glUnmapBuffer(target: u32) callconv(cc) u8 {
        const b = bufferOf(current orelse return 0, target) orelse return 0;
        b.mapped = false;
        return 1;
    }
    pub fn glGetBufferParameteriv(target: u32, what: u32, out: ?[*]i32) callconv(cc) void {
        const c = current orelse return;
        const b = bufferOf(c, target) orelse return;
        out.?[0] = switch (what) {
            0x8764 => @intCast(b.bytes.len),
            0x8765 => @intCast(b.usage),
            0x88BB => @intCast(b.access),
            0x88BC => @intFromBool(b.mapped),
            else => return c.fail(Error.invalid_enum),
        };
    }

    // TEXTURES

    pub fn glActiveTexture(unit: u32) callconv(cc) void {
        run("activeTexture", .{unit});
    }
    pub fn glGenTextures(n: i32, out: ?[*]u32) callconv(cc) void {
        const c = current orelse return;
        for (0..@intCast(@max(0, n))) |i| {
            const name = freshName(c.shared.textures, 1);
            const o = c.a.create(textures.Object) catch return c.fail(Error.out_of_memory);
            o.* = .{};
            c.shared.textures.put(c.a, name, o) catch return c.fail(Error.out_of_memory);
            out.?[i] = name;
        }
    }
    pub fn glDeleteTextures(n: i32, names: ?[*]const u32) callconv(cc) void {
        const c = current orelse return;
        if (n <= 0) return;
        c.submit();
        for (names.?[0..@intCast(n)]) |name| {
            const e = c.shared.textures.fetchRemove(name) orelse continue;
            e.value.free(c.a);
            c.a.destroy(e.value);
            for (&c.s.texture.unit) |*u| for (&u.bound) |*b| if (b.* == name) {
                b.* = 0;
            };
        }
    }
    pub fn glIsTexture(name: u32) callconv(cc) u8 {
        const o = (current orelse return 0).shared.textures.get(name) orelse return 0;
        return @intFromBool(o.made);
    }
    pub fn glTexImage2D(target: u32, level: i32, internal: i32, w: i32, h: i32, border: i32, format: u32, kind: u32, data: P) callconv(cc) void {
        const c = current orelse return;
        if (level < 0 or border != 0) return c.fail(Error.invalid_value);
        if (@max(w, h) > context.max_size and (target == 0x8064 or target == 0x8063 or target == 0x851B)) {
            c.proxy = .{};
            return;
        }
        const o = unpacked(c, w, h, format, kind, data) orelse return;
        commands.image(c, o, 0, target, @intCast(level), @bitCast(internal), 0, 0, w, h, zero4);
    }
    pub fn glTexImage3D(target: u32, level: i32, internal: i32, w: i32, h: i32, d: i32, border: i32, format: u32, kind: u32, data: P) callconv(cc) void {
        const c = current orelse return;
        if (target != 0x806F and target != 0x8070) return c.fail(Error.invalid_enum);
        if (level < 0 or border != 0) return c.fail(Error.invalid_value);
        if (@max(w, h, d) > context.max_depth and target == 0x8070) {
            c.proxy = .{};
            return;
        }
        const o = slices(c, w, h, d, format, kind, data) orelse return;
        commands.image(c, o, 0, target, @intCast(level), @bitCast(internal), 0, 0, w, h, .{ 0, @floatFromInt(d), 0, 0 });
    }
    pub fn glTexSubImage3D(target: u32, level: i32, x: i32, y: i32, z: i32, w: i32, h: i32, d: i32, format: u32, kind: u32, data: P) callconv(cc) void {
        const c = current orelse return;
        if (target != 0x806F) return c.fail(Error.invalid_enum);
        if (level < 0) return c.fail(Error.invalid_value);
        if (data == null) return;
        const o = slices(c, w, h, d, format, kind, data) orelse return;
        commands.image(c, o, 1, target, @intCast(level), 0, x, y, w, h, .{ @floatFromInt(z), @floatFromInt(d), 0, 0 });
    }
    pub fn glCopyTexSubImage3D(target: u32, level: i32, to_x: i32, to_y: i32, z: i32, x: i32, y: i32, w: i32, h: i32) callconv(cc) void {
        run("copyTexSubImage3D", .{ target, @as(u32, @intCast(@max(0, level))), to_x, to_y, z, x, y, w, h });
    }
    pub fn glTexImage1D(target: u32, level: i32, internal: i32, w: i32, border: i32, format: u32, kind: u32, data: P) callconv(cc) void {
        glTexImage2D(target, level, internal, w, 1, border, format, kind, data);
    }
    pub fn glTexSubImage2D(target: u32, level: i32, x: i32, y: i32, w: i32, h: i32, format: u32, kind: u32, data: P) callconv(cc) void {
        const c = current orelse return;
        if (level < 0) return c.fail(Error.invalid_value);
        if (data == null) return;
        const o = unpacked(c, w, h, format, kind, data) orelse return;
        commands.image(c, o, 1, target, @intCast(level), 0, x, y, w, h, zero4);
    }
    pub fn glTexSubImage1D(target: u32, level: i32, x: i32, w: i32, format: u32, kind: u32, data: P) callconv(cc) void {
        glTexSubImage2D(target, level, x, 0, w, 1, format, kind, data);
    }
    pub fn glCompressedTexImage2D(target: u32, level: i32, internal: u32, w: i32, h: i32, _: i32, _: i32, data: P) callconv(cc) void {
        const c = current orelse return;
        if (level < 0) return c.fail(Error.invalid_value);
        const o = compressed(c, w, h, internal, data) orelse return;
        commands.image(c, o, 0, target, @intCast(level), internal, 0, 0, w, h, zero4);
    }
    pub fn glCompressedTexSubImage2D(target: u32, level: i32, x: i32, y: i32, w: i32, h: i32, format: u32, _: i32, data: P) callconv(cc) void {
        const c = current orelse return;
        if (level < 0) return c.fail(Error.invalid_value);
        const o = compressed(c, w, h, format, data) orelse return;
        commands.image(c, o, 1, target, @intCast(level), 0, x, y, w, h, zero4);
    }
    pub fn glCopyTexImage2D(target: u32, level: i32, internal: u32, x: i32, y: i32, w: i32, h: i32, _: i32) callconv(cc) void {
        run("copyTexImage", .{ target, @as(u32, @intCast(@max(0, level))), internal, x, y, w, h });
    }
    pub fn glCopyTexImage1D(target: u32, level: i32, internal: u32, x: i32, y: i32, w: i32, _: i32) callconv(cc) void {
        run("copyTexImage", .{ target, @as(u32, @intCast(@max(0, level))), internal, x, y, w, 1 });
    }
    pub fn glCopyTexSubImage2D(target: u32, level: i32, to_x: i32, to_y: i32, x: i32, y: i32, w: i32, h: i32) callconv(cc) void {
        run("copyTexSubImage", .{ target, @as(u32, @intCast(@max(0, level))), to_x, to_y, x, y, w, h });
    }
    pub fn glCopyTexSubImage1D(target: u32, level: i32, to_x: i32, x: i32, y: i32, w: i32) callconv(cc) void {
        run("copyTexSubImage", .{ target, @as(u32, @intCast(@max(0, level))), to_x, 0, x, y, w, 1 });
    }
    pub fn glGetTexImage(target: u32, level: i32, format: u32, kind: u32, out: P) callconv(cc) void {
        const c = current orelse return;
        const o = c.objectOf(c.s.texture.active, commands.kindOf(target) orelse return c.fail(Error.invalid_enum));
        const face: usize = if (target >= 0x8515 and target <= 0x851A) target - 0x8515 else 0;
        const l = o.levelOf(face, @intCast(@max(0, level))) orelse return;
        const n = textures.pixelBytes(format, kind);
        if (n == 0) return c.fail(Error.invalid_enum);
        const w: usize = @intCast(l.w);
        const pitch = textures.pitchOf(&c.pack, w, n);
        const to = @as([*]u8, @ptrCast(out orelse return)) + c.pack.skip_rows * pitch + c.pack.skip_pixels * n;
        const h: usize = @intCast(l.h);
        const step = if (o.volume and c.pack.rows > 0) c.pack.rows else h;
        const first = if (o.volume) c.pack.skip_slices * step else 0;
        for (0..@intCast(l.d)) |z| for (0..h) |y| {
            textures.packRow(l.texels[(z * h + y) * w ..][0..w], format, kind, to + (first + z * step + y) * pitch);
        };
    }

    pub fn glGetTexLevelParameteriv(target: u32, level: i32, what: u32, out: ?[*]i32) callconv(cc) void {
        const c = current orelse return;
        out.?[0] = @intFromFloat(gets.texLevel(c, target, @intCast(@max(0, level)), what) orelse return c.fail(Error.invalid_enum));
    }
    pub fn glGetTexLevelParameterfv(target: u32, level: i32, what: u32, out: ?[*]f32) callconv(cc) void {
        const c = current orelse return;
        out.?[0] = @floatCast(gets.texLevel(c, target, @intCast(@max(0, level)), what) orelse return c.fail(Error.invalid_enum));
    }

    // PIXELS

    pub fn glPixelStorei(what: u32, v: i32) callconv(cc) void {
        const c = current orelse return;
        const s = if (what >= 0xD00) &c.pack else &c.unpack;
        const n: u32 = @intCast(@max(0, v));
        switch (what) {
            0xCF0, 0xD00 => s.swap = v != 0,
            0xCF1, 0xD01 => s.lsb = v != 0,
            0xCF2, 0xD02 => s.row = n,
            0xCF3, 0xD03 => s.skip_rows = n,
            0xCF4, 0xD04 => s.skip_pixels = n,
            0xCF5, 0xD05 => if (n == 1 or n == 2 or n == 4 or n == 8) {
                s.align_ = n;
            } else c.fail(Error.invalid_value),
            0x806B, 0x806D => s.skip_slices = n,
            0x806C, 0x806E => s.rows = n,
            else => c.fail(Error.invalid_enum),
        }
    }
    pub fn glPixelStoref(what: u32, v: f32) callconv(cc) void {
        glPixelStorei(what, @intFromFloat(std.math.clamp(v, 0, 65536)));
    }
    pub fn glPixelZoom(x: f32, y: f32) callconv(cc) void {
        run("pixelZoom", .{ x, y });
    }
    pub fn glDrawPixels(w: i32, h: i32, format: u32, kind: u32, data: P) callconv(cc) void {
        const c = current orelse return;
        const o = unpacked(c, w, h, format, kind, data) orelse return;
        commands.image(c, o, 2, 0, 0, 0, 0, 0, w, h, zero4);
    }
    pub fn glBitmap(w: i32, h: i32, x: f32, y: f32, move_x: f32, move_y: f32, data: ?[*]const u8) callconv(cc) void {
        const c = current orelse return;
        if (w < 0 or h < 0 or w > context.max_size or h > context.max_size) return c.fail(Error.invalid_value);
        const o = c.a.alloc(u32, @intCast(w * h)) catch return c.fail(Error.out_of_memory);
        @memset(o, 0);
        if (data) |p| if (w > 0) {
            const s = &c.unpack;
            const bits = if (s.row > 0) s.row else @as(u32, @intCast(w));
            const pitch = std.mem.alignForward(usize, (bits + 7) / 8, s.align_);
            for (0..@intCast(h)) |r| for (0..@intCast(w)) |k| {
                const i = k + s.skip_pixels;
                const byte = p[(r + s.skip_rows) * pitch + i / 8];
                const shift: u3 = @intCast(if (s.lsb) i % 8 else 7 - i % 8);
                if (byte >> shift & 1 != 0) o[r * @as(usize, @intCast(w)) + k] = 0xFFFFFFFF;
            };
        };
        commands.image(c, o, 3, 0, 0, 0, 0, 0, w, h, .{ move_x, move_y, x, y });
    }
    pub fn glCopyPixels(x: i32, y: i32, w: i32, h: i32, kind: u32) callconv(cc) void {
        run("copyPixels", .{ x, y, w, h, kind });
    }
    pub fn glReadPixels(x: i32, y: i32, w: i32, h: i32, format: u32, kind: u32, out: P) callconv(cc) void {
        const c = current orelse return;
        if (w < 0 or h < 0) return c.fail(Error.invalid_value);
        const n = textures.pixelBytes(format, kind);
        if (n == 0) return c.fail(Error.invalid_enum);
        const wide: usize = @intCast(w);
        const pitch = textures.pitchOf(&c.pack, wide, n);
        const to = @as([*]u8, @ptrCast(out orelse return)) + c.pack.skip_rows * pitch + c.pack.skip_pixels * n;
        if (format == 0x1901 or format == 0x1902) {
            var few: [64]u32 = undefined;
            if (wide * @as(usize, @intCast(h)) <= few.len and c.peek(true, x, y, w, h, &few)) {
                for (few[0 .. wide * @as(usize, @intCast(h))], 0..) |v, i| gets.putDepth(to + i / wide * pitch + i % wide * n, kind, v, format == 0x1901);
                return;
            }
            c.finish();
            c.r.sync(true);
            for (0..@intCast(h)) |i| {
                const row = y + @as(i32, @intCast(i));
                if (row < 0 or row >= c.h) continue;
                const from = c.depthRow(row);
                for (0..wide) |k| {
                    const at = x + @as(i32, @intCast(k));
                    if (at < 0 or at >= c.w) continue;
                    gets.putDepth(to + i * pitch + k * n, kind, from[@intCast(at)], format == 0x1901);
                }
            }
            return;
        }
        const o = commands.fromScreen(c, x, y, w, h) orelse return;
        defer c.a.free(o);
        for (0..@intCast(h)) |i| textures.packRow(o[i * wide ..][0..wide], format, kind, to + i * pitch);
    }

    // LISTS

    pub fn glNewList(name: u32, mode: u32) callconv(cc) void {
        const c = current orelse return;
        if (name == 0) return c.fail(Error.invalid_value);
        if (mode != 0x1300 and mode != 0x1301) return c.fail(Error.invalid_enum);
        if (c.making != null or c.begun != null) return c.fail(Error.invalid_operation);
        const l = c.a.create(lists.List) catch return c.fail(Error.out_of_memory);
        l.* = .{};
        c.making = l;
        c.making_name = name;
        c.making_only = mode == 0x1300;
    }
    pub fn glEndList() callconv(cc) void {
        const c = current orelse return;
        const l = c.making orelse return c.fail(Error.invalid_operation);
        c.making = null;
        const e = c.shared.lists.getOrPut(c.a, c.making_name) catch {
            l.free(c.a);
            return c.fail(Error.out_of_memory);
        };
        if (e.found_existing) e.value_ptr.*.free(c.a);
        e.value_ptr.* = l;
    }
    pub fn glGenLists(n: i32) callconv(cc) u32 {
        const c = current orelse return 0;
        if (n <= 0) return 0;
        const from = freshName(c.shared.lists, @intCast(n));
        for (0..@intCast(n)) |i| {
            const l = c.a.create(lists.List) catch return 0;
            l.* = .{};
            c.shared.lists.put(c.a, from + @as(u32, @intCast(i)), l) catch return 0;
        }
        return from;
    }
    pub fn glDeleteLists(from: u32, n: i32) callconv(cc) void {
        const c = current orelse return;
        for (0..@intCast(@max(0, n))) |i| if (c.shared.lists.fetchRemove(from +% @as(u32, @intCast(i)))) |e| e.value.free(c.a);
    }
    pub fn glIsList(name: u32) callconv(cc) u8 {
        return @intFromBool((current orelse return 0).shared.lists.contains(name));
    }
    pub fn glListBase(base: u32) callconv(cc) void {
        run("listBase", .{base});
    }
    pub fn glCallList(name: u32) callconv(cc) void {
        run("callList", .{name});
    }
    pub fn glCallLists(n: i32, kind: u32, p: P) callconv(cc) void {
        const all: [*]const u8 = @ptrCast(p orelse return);
        for (0..@intCast(@max(0, n))) |i| {
            const name: u32 = switch (kind) {
                0x1407 => @as(u32, all[i * 2]) << 8 | all[i * 2 + 1],
                0x1408 => @as(u32, all[i * 3]) << 16 | @as(u32, all[i * 3 + 1]) << 8 | all[i * 3 + 2],
                0x1409 => std.mem.readInt(u32, all[i * 4 ..][0..4], .big),
                0x1404, 0x1405 => std.mem.readInt(u32, all[i * 4 ..][0..4], .little),
                else => blk: {
                    const size = commands.width(kind);
                    if (size == 0) return bad(Error.invalid_enum);
                    break :blk @bitCast(@as(i32, @intFromFloat(commands.scalar(all + i * size, kind, false))));
                },
            };
            run("callFrom", .{name});
        }
    }

    // STACKS

    pub fn glPushAttrib(mask: u32) callconv(cc) void {
        run("pushAttrib", .{mask});
    }
    pub fn glPopAttrib() callconv(cc) void {
        run("popAttrib", .{});
    }
    pub fn glPushClientAttrib(mask: u32) callconv(cc) void {
        const c = current orelse return;
        if (c.saved_client.items.len >= 16) return c.fail(Error.stack_overflow);
        c.saved_client.append(c.a, .{ .mask = mask, .arrays = c.arrays, .pack = c.pack, .unpack = c.unpack }) catch c.fail(Error.out_of_memory);
    }
    pub fn glPopClientAttrib() callconv(cc) void {
        const c = current orelse return;
        const q = c.saved_client.pop() orelse return c.fail(Error.stack_underflow);
        if (q.mask & 1 != 0) {
            c.pack = q.pack;
            c.unpack = q.unpack;
        }
        if (q.mask & 2 != 0) c.arrays = q.arrays;
    }

    // SELECTION

    pub fn glRenderMode(mode: u32) callconv(cc) i32 {
        return commands.renderMode(current orelse return 0, mode);
    }
    pub fn glSelectBuffer(n: i32, p: ?[*]u32) callconv(cc) void {
        (current orelse return).hits = (p orelse return)[0..@intCast(@max(0, n))];
    }
    pub fn glInitNames() callconv(cc) void {
        run("initNames", .{});
    }
    pub fn glPushName(name: u32) callconv(cc) void {
        run("pushName", .{name});
    }
    pub fn glPopName() callconv(cc) void {
        run("popName", .{});
    }
    pub fn glLoadName(name: u32) callconv(cc) void {
        run("loadName", .{name});
    }

    // STATE

    pub fn glGetClipPlane(plane: u32, out: ?[*]f64) callconv(cc) void {
        const c = current orelse return;
        if (plane < 0x3000 or plane >= 0x3000 + context.max_planes) return c.fail(Error.invalid_enum);
        for (0..4) |i| out.?[i] = c.s.transform.planes[plane - 0x3000][i];
    }
    pub fn glGetPointerv(what: u32, out: P) callconv(cc) void {
        const c = current orelse return;
        const q = clientArray(c, switch (what) {
            0x808E => 0x8074,
            0x808F => 0x8075,
            0x8090 => 0x8076,
            0x8092 => 0x8078,
            0x8093 => 0x8079,
            0x8456 => 0x8457,
            0x845D => 0x845E,
            else => 0,
        }) orelse return c.fail(Error.invalid_enum);
        @as(*usize, @ptrCast(@alignCast(out orelse return))).* = q.at;
    }
};
