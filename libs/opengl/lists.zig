// DISPLAY LISTS: the commands as words, a number and the arguments
const std = @import("std");
const commands = @import("commands.zig");
const context = @import("context.zig");
const Context = context.Context;

pub const List = struct {
    words: std.ArrayListUnmanaged(u32) = .empty,
    blobs: std.ArrayListUnmanaged([]u32) = .empty,

    pub fn free(l: *List, a: std.mem.Allocator) void {
        l.words.deinit(a);
        for (l.blobs.items) |b| a.free(b);
        l.blobs.deinit(a);
        a.destroy(l);
    }
};

const names = blk: {
    @setEvalBranchQuota(10000);
    var n: []const [:0]const u8 = &.{};
    for (@typeInfo(commands.listed).@"struct".decls) |d| n = n ++ .{d.name};
    break :blk n;
};

fn number(comptime name: []const u8) u32 {
    @setEvalBranchQuota(100000);
    inline for (names, 0..) |n, i| if (comptime std.mem.eql(u8, n, name)) return i;
    @compileError(name ++ " is not listed");
}

pub fn record(c: *Context, comptime name: []const u8, args: anytype) void {
    const l = c.making.?;
    const params = @typeInfo(@TypeOf(@field(commands.listed, name))).@"fn".params;
    l.words.append(c.a, comptime number(name)) catch return c.fail(context.Error.out_of_memory);
    inline for (params[1..], 0..) |p, i| {
        const v: p.type.? = args[i];
        const w: [@sizeOf(p.type.?) / 4]u32 = if (@typeInfo(p.type.?) == .@"enum") .{@intFromEnum(v)} else @bitCast(v);
        l.words.appendSlice(c.a, &w) catch return c.fail(context.Error.out_of_memory);
    }
}

pub fn run(c: *Context, l: *const List) void {
    if (c.nesting >= 64) return;
    c.nesting += 1;
    defer c.nesting -= 1;
    var at: usize = 0;
    const w = l.words.items;
    while (at < w.len) {
        const op = w[at];
        at += 1;
        switch (op) {
            inline 0...names.len - 1 => |i| {
                const f = @field(commands.listed, names[i]);
                const params = @typeInfo(@TypeOf(f)).@"fn".params;
                comptime var types: [params.len]type = undefined;
                inline for (params, 0..) |p, k| types[k] = p.type.?;
                var args: std.meta.Tuple(&types) = undefined;
                args[0] = c;
                inline for (types[1..], 1..) |T, k| {
                    args[k] = if (@typeInfo(T) == .@"enum") @enumFromInt(w[at]) else @bitCast(w[at..][0 .. @sizeOf(T) / 4].*);
                    at += @sizeOf(T) / 4;
                }
                @call(.auto, f, args);
            },
            else => return,
        }
    }
}
