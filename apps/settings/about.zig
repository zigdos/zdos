const std = @import("std");
const builtin = @import("builtin");
const app = @import("../settings.zig");
const zdos = @import("../zdos/zdos.zig");
const sys = @import("../zdos/system.zig");
const gdi = @import("../zdos/gdi/gdi.zig");

const Rect = gdi.Rect;
const common = @import("common.zig");
const Geo = common.Geo;
const Line = common.Line;
const Page = common.Page;
const State = common.State;
const addText = common.addText;
const addWrapped = common.addWrapped;
const max_lines = common.max_lines;

// ABOUT: the version, edition, CPU, memory and drives

pub fn addLine(st: *State, label: []const u8, value: []const u8, heading: bool) void {
    if (st.line_count == max_lines) return;
    var l: Line = .{ .heading = heading };
    l.label_len = @min(label.len, l.label.len);
    @memcpy(l.label[0..l.label_len], label[0..l.label_len]);
    l.value_len = @min(value.len, l.value.len);
    @memcpy(l.value[0..l.value_len], value[0..l.value_len]);
    st.lines[st.line_count] = l;
    st.line_count += 1;
}

pub fn sizeText(buf: []u8, n: u64) []const u8 {
    const mb = n / (1024 * 1024);
    if (mb >= 1024) {
        const tenths = n * 10 / (1024 * 1024 * 1024);
        return std.fmt.bufPrint(buf, "{d}.{d} GB", .{ tenths / 10, tenths % 10 }) catch "";
    }
    if (mb > 0) return std.fmt.bufPrint(buf, "{d} MB", .{mb}) catch "";
    return std.fmt.bufPrint(buf, "{d} KB", .{n / 1024}) catch "";
}

pub const cpu_kind = switch (builtin.cpu.arch) {
    .aarch64 => "ARM64",
    .riscv64 => "RISC-V",
    .x86_64 => "x86-64",
    else => "x86",
};

pub fn build(st: *State) void {
    const si = zdos.systemInfo();
    var b: [120]u8 = undefined;
    const v = si.os_version;
    addLine(st, "Version", std.fmt.bufPrint(&b, "ZDOS {d}.{d}.{d}.{d}", .{ v[0], v[1], v[2], v[3] }) catch "", false);
    var pb: [64]u8 = undefined;
    const platform = zdos.getVar("PLATFORM", &pb) orelse "";
    const edition = if (std.ascii.startsWithIgnoreCase(platform, "bios"))
        "BIOS"
    else if (std.ascii.startsWithIgnoreCase(platform, "metal")) "Metal" else "UEFI";
    addLine(st, "Edition", std.fmt.bufPrint(&b, "{s}, {s}", .{ edition, cpu_kind }) catch "", false);
    addLine(st, "CPU", if (si.cpuName().len > 0) si.cpuName() else "unknown", false);
    const cores = sys.coreCount();
    const cs = if (si.cpu_mhz != 0)
        std.fmt.bufPrint(&b, "{d}, about {d} MHz", .{ cores, si.cpu_mhz }) catch ""
    else
        std.fmt.bufPrint(&b, "{d}", .{cores}) catch "";
    addLine(st, "Cores", cs, false);
    addLine(st, "Memory", sizeText(&b, si.total_memory), false);
    addLine(st, "", "Drives", true);
    var i: u32 = 0;
    while (sys.driveAt(i)) |d| : (i += 1) {
        if (d.letter == 0 or d.hidden) continue;
        var lb: [4]u8 = undefined;
        const letter = std.fmt.bufPrint(&lb, "{c}:", .{d.letter}) catch "";
        if (!d.ready) {
            addLine(st, letter, if (d.floppy or d.removable) "no disk" else "not ready", false);
            continue;
        }
        var sb: [24]u8 = undefined;
        const fs = zdos.fileSystemName(d.file_system);
        const val = std.fmt.bufPrint(&b, "{s}, {s}{s}{s}{s}", .{
            if (fs.len > 0) fs else "unknown",
            sizeText(&sb, d.size),
            if (d.label().len > 0) ", " else "",
            d.label(),
            if (d.boot) " (boot)" else "",
        }) catch "";
        addLine(st, letter, val, false);
    }
}

// THE PAGE'S PLACE: its widgets and texts from y0; its height
pub fn place(st: *State, p: Page, g: Geo, y0: i32) i32 {
    const s = app.s;
    const x0 = g.x0;
    const cw = g.cw;
    const rh = g.rh;
    var y = y0;
    const vw = cw - s.px(96);
    for (st.lines[0..st.line_count]) |*l| {
        if (l.heading) {
            y += s.px(8);
            addText(st, p, Rect.xywh(x0, y, cw, rh), l.value[0..l.value_len], .bold);
            y += rh;
            continue;
        }
        addText(st, p, Rect.xywh(x0, y, s.px(96), rh), l.label[0..l.label_len], .dim);
        y = addWrapped(st, p, x0 + s.px(96), y, vw, rh, l.value[0..l.value_len], .plain);
    }
    return y - y0;
}
