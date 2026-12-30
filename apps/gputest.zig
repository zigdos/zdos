// GPUTEST [-l] [-n FRAMES] [-t SECONDS] [-o FILE] [TEST...]
const std = @import("std");
const zdos = @import("zdos/zdos.zig");
const gpu = @import("drv").gpu;
const report = @import("gputest/report.zig");
const suite = @import("gputest/suite.zig");
const stress = @import("gputest/stress.zig");
const frames = @import("gputest/frames.zig");
const direct3d = @import("gputest/direct3d.zig");
const opengl = @import("gputest/opengl.zig");
const hidden = @import("gputest/hidden.zig");
const display = @import("gputest/display.zig");

pub const zdos_file_version = [4]u8{ 0, 9, 0, 0 };
pub const zdos_optimize = .fast;

comptime {
    _ = zdos;
}

const Test = struct { name: []const u8, about: []const u8, run: *const fn (g: *const gpu.Gpu) u32 };
const tests = [_]Test{
    .{ .name = "basic", .about = "states, textures, and programs", .run = &suite.run },
    .{ .name = "stress", .about = "large buffers, many frames, and draws", .run = &stress.run },
    .{ .name = "hidden", .about = "objects behind others, for SECONDS", .run = &hiddenRun },
    .{ .name = "direct3d", .about = "Direct3D pictures against those of the CPU", .run = &direct3dRun },
    .{ .name = "opengl", .about = "OpenGL pictures against those of the CPU", .run = &openglRun },
    .{ .name = "refresh", .about = "the row and the rate of the display", .run = &display.refreshes },
    .{ .name = "memory", .about = "video memory changed by others", .run = &display.memory },
};

var seconds: u32 = 5;

fn hiddenRun(g: *const gpu.Gpu) u32 {
    return hidden.run(g, seconds);
}

fn direct3dRun(g: *const gpu.Gpu) u32 {
    return direct3d.run(g) catch |err| failure("direct3d", err);
}

fn openglRun(g: *const gpu.Gpu) u32 {
    return opengl.run(g) catch |err| failure("opengl", err);
}

fn failure(name: []const u8, err: anyerror) u32 {
    report.print("FAIL {s}: {s}\n", .{ name, @errorName(err) });
    return 1;
}

pub fn main(args: []const u8) u8 {
    var chosen: [tests.len]bool = @splat(false);
    var any = false;
    var words = std.mem.tokenizeScalar(u8, args, ' ');
    while (words.next()) |w| {
        if (std.mem.eql(u8, w, "-l")) return list();
        if (std.mem.eql(u8, w, "-o")) {
            report.path = words.next() orelse return usage();
        } else if (std.mem.eql(u8, w, "-n")) {
            frames.count = number(words.next()) orelse return usage();
        } else if (std.mem.eql(u8, w, "-t")) {
            seconds = number(words.next()) orelse return usage();
        } else for (tests, &chosen) |t, *c| {
            if (!std.ascii.eqlIgnoreCase(t.name, w)) continue;
            c.* = true;
            any = true;
            break;
        } else return usage();
    }
    const c = zdos.system.openGpu() orelse {
        zdos.print("No GPU driver runs; the startup messages tell why one didn't start\n");
        return 1;
    };
    defer zdos.system.closeGpu(c);
    about(c.table);
    var bad: u32 = 0;
    for (tests, chosen) |t, picked| {
        if (any and !picked) continue;
        report.print("\n{s}\n", .{t.name});
        // The file tells which one hung:
        report.save() catch {};
        bad += t.run(c.table);
    }
    report.print("\n{d} failed\n", .{bad});
    report.save() catch |err| zdos.printf("{s}: {s}\n", .{ report.path, zdos.message(err) });
    return @intFromBool(bad != 0);
}

fn number(word: ?[]const u8) ?u16 {
    const n = std.fmt.parseInt(u16, word orelse return null, 10) catch return null;
    return if (n == 0) null else n;
}

fn about(g: *const gpu.Gpu) void {
    var b: [32]u8 = undefined;
    const v = zdos_file_version;
    report.print("GPUTEST {d}.{d}.{d} on ZDOS {s}\n", .{ v[0], v[1], v[2], zdos.getVar("PLATFORM", &b) orelse "" });
    report.print("{s}", .{g.name[0..@min(g.name_len, g.name.len)]});
    if (g.memory != 0) report.print(", {d} MB", .{g.memory >> 20});
    report.print("\n", .{});
    report.print("features:", .{});
    inline for (@typeInfo(gpu.Feature).@"struct".decls) |d| {
        if (g.features & @field(gpu.Feature, d.name) != 0) report.print(" {s}", .{d.name});
    }
    report.print("\ntextures {d} up to {d}, vertex textures {d}, targets {d}\n", .{ g.textures, g.max_size, g.vertex_textures, g.max_targets });
}

fn list() u8 {
    for (tests) |t| zdos.printf("{s: <10}{s}\n", .{ t.name, t.about });
    return 0;
}

fn usage() u8 {
    zdos.print("GPUTEST [-l] [-n FRAMES] [-t SECONDS] [-o FILE] [TEST...]\n");
    return 1;
}
