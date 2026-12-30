// Shaders (gpu.Ins) as the TGSI text virglrenderer reads
const std = @import("std");
const gpu = @import("drv").gpu;

const Out = std.io.FixedBufferStream([]u8).Writer;

const every = [_][]const u8{ "xxxx", "yyyy", "zzzz", "wwww" };

const Names = struct { vertex: bool, sh: *const gpu.Shader };

fn has(sh: *const gpu.Shader, bit: u32) bool {
    return sh.uses & bit != 0;
}

fn mask(w: Out, m: u8) !void {
    if (m & 15 == 15) return;
    try w.writeByte('.');
    for ("xyzw", 0..) |c, i| if (m >> @intCast(i) & 1 != 0) try w.writeByte(c);
}

fn shape(s: u8) []const u8 {
    return switch (@as(gpu.Shape, @enumFromInt(s))) {
        .cube => "CUBE",
        .volume => "3D",
        else => "2D",
    };
}

fn index(w: Out, relative: u16, address: usize, i: u32) !void {
    if (relative != 0) try w.print("[ADDR[{d}].x+{d}]", .{ address, i }) else try w.print("[{d}]", .{i});
}

fn dst(w: Out, n: Names, d: *const gpu.Dst) !void {
    switch (d.file) {
        .temp => {
            try w.writeAll("TEMP");
            try index(w, d.relative, 3, d.index);
        },
        .output => {
            // Those before the varyings, or the depth, may be left out:
            var i: u32 = d.index;
            if (n.vertex) {
                if (i > gpu.Slot.point_size and !has(n.sh, 16)) i -= 1;
            } else if (i == gpu.Slot.depth) i = @max(n.sh.outputs, 1);
            try w.print("OUT[{d}]", .{i});
            if (!n.vertex and d.index == gpu.Slot.depth) return w.writeAll(".z");
        },
        else => return error.BadShader,
    }
    try mask(w, d.mask);
}

fn src(w: Out, n: Names, s: *const gpu.Src, address: usize) !void {
    if (s.negate != 0) try w.writeByte('-');
    if (s.absolute != 0) try w.writeByte('|');
    switch (s.file) {
        .temp => {
            try w.writeAll("TEMP");
            try index(w, s.relative, address, s.index);
        },
        .constant => {
            try w.writeAll("CONST[0]");
            try index(w, s.relative, address, s.index);
        },
        .immediate => try w.print("IMM[{d}]", .{s.index}),
        .input => {
            // Fragment: the varyings first, then position, facing:
            var i: u32 = s.index;
            if (!n.vertex and i == gpu.Slot.facing) {
                try w.print("TEMP[{d}]", .{n.sh.temps});
            } else {
                if (!n.vertex) i = switch (i) {
                    gpu.Slot.position => n.sh.inputs,
                    else => i - gpu.Slot.varying,
                };
                try w.print("IN[{d}]", .{i});
            }
        },
        else => return error.BadShader,
    }
    try w.writeByte('.');
    for (0..4) |i| try w.writeByte("xyzw"[s.swizzle >> @intCast(i * 2) & 3]);
    if (s.absolute != 0) try w.writeByte('|');
}

const Info = struct { name: []const u8, sources: u8, texture: bool = false };

fn info(op: gpu.Op) ?Info {
    return switch (op) {
        .mov => .{ .name = "MOV", .sources = 1 },
        .add => .{ .name = "ADD", .sources = 2 },
        .mul => .{ .name = "MUL", .sources = 2 },
        .mad => .{ .name = "MAD", .sources = 3 },
        .dp2 => .{ .name = "DP2", .sources = 2 },
        .dp3 => .{ .name = "DP3", .sources = 2 },
        .dp4 => .{ .name = "DP4", .sources = 2 },
        .min => .{ .name = "MIN", .sources = 2 },
        .max => .{ .name = "MAX", .sources = 2 },
        .slt => .{ .name = "SLT", .sources = 2 },
        .sge => .{ .name = "SGE", .sources = 2 },
        .seq => .{ .name = "SEQ", .sources = 2 },
        .sne => .{ .name = "SNE", .sources = 2 },
        .rcp => .{ .name = "RCP", .sources = 1 },
        .rsq => .{ .name = "RSQ", .sources = 1 },
        .sqrt => .{ .name = "SQRT", .sources = 1 },
        .exp2 => .{ .name = "EX2", .sources = 1 },
        .log2 => .{ .name = "LG2", .sources = 1 },
        .pow => .{ .name = "POW", .sources = 2 },
        .sin => .{ .name = "SIN", .sources = 1 },
        .cos => .{ .name = "COS", .sources = 1 },
        .frc => .{ .name = "FRC", .sources = 1 },
        .flr => .{ .name = "FLR", .sources = 1 },
        .lrp => .{ .name = "LRP", .sources = 3 },
        .cmp => .{ .name = "CMP", .sources = 3 },
        .ddx => .{ .name = "DDX", .sources = 1 },
        .ddy => .{ .name = "DDY", .sources = 1 },
        .tex => .{ .name = "TEX", .sources = 1, .texture = true },
        .tex_bias => .{ .name = "TXB", .sources = 1, .texture = true },
        .tex_level => .{ .name = "TXL", .sources = 1, .texture = true },
        .tex_grad => .{ .name = "TXD", .sources = 3, .texture = true },
        else => null,
    };
}

// Where an IF goes when false, an ELSE to its end: instruction
// numbers counting the address loads
fn target(sh: *const gpu.Shader, from: usize) u32 {
    var depth: u32 = 0;
    var i = from + 1;
    while (i < sh.count) : (i += 1) switch (sh.code[i].op) {
        .@"if" => depth += 1,
        .@"else" => if (depth == 0 and sh.code[from].op == .@"if") break,
        .end_if => {
            if (depth == 0) break;
            depth -= 1;
        },
        else => {},
    };
    return @intCast(i);
}

// The text with its end 0; null if it doesn't fit or is wrong
pub fn text(sh: *const gpu.Shader, vertex: bool, out: []u8) ?[]const u8 {
    var stream = std.io.fixedBufferStream(out);
    write(stream.writer(), .{ .vertex = vertex, .sh = sh }) catch return null;
    return stream.getWritten();
}

fn write(w: Out, n: Names) !void {
    const sh = n.sh;
    const relative = has(sh, 32);
    if (n.vertex) {
        try w.writeAll("VERT\n");
        for (0..sh.inputs) |i| try w.print("DCL IN[{d}]\n", .{i});
        try w.writeAll("DCL OUT[0], POSITION\n");
        const sized: u32 = @intFromBool(has(sh, 16));
        if (sized != 0) try w.writeAll("DCL OUT[1], PSIZE\n");
        for (0..sh.outputs) |i| try w.print("DCL OUT[{d}], GENERIC[{d}]\n", .{ i + 1 + sized, i });
    } else {
        try w.writeAll("FRAG\n");
        if (sh.outputs > 1) {} else try w.writeAll("PROPERTY FS_COLOR0_WRITES_ALL_CBUFS 0\n");
        for (0..sh.inputs) |i| try w.print("DCL IN[{d}], GENERIC[{d}], {s}\n", .{ i, i, if (sh.flat >> @intCast(i) & 1 != 0) "CONSTANT" else "PERSPECTIVE" });
        if (has(sh, 4)) try w.print("DCL IN[{d}], POSITION, LINEAR\n", .{sh.inputs});
        if (has(sh, 8)) try w.print("DCL IN[{d}], FACE, CONSTANT\n", .{sh.inputs + @intFromBool(has(sh, 4))});
        const colors = @max(sh.outputs, 1);
        for (0..colors) |i| try w.print("DCL OUT[{d}], COLOR[{d}]\n", .{ i, i });
        if (has(sh, 2)) try w.print("DCL OUT[{d}], POSITION\n", .{colors});
    }
    var shapes: [32]u8 = @splat(0);
    for (sh.code[0..sh.count]) |*i| {
        if (info(i.op)) |o| if (o.texture) {
            shapes[i.sampler & 31] = i.shape;
        };
    }
    for (0..32) |i| if (sh.samplers >> @intCast(i) & 1 != 0) try w.print("DCL SAMP[{d}]\n", .{i});
    for (0..32) |i| if (sh.samplers >> @intCast(i) & 1 != 0) try w.print("DCL SVIEW[{d}], {s}, FLOAT\n", .{ i, shape(shapes[i]) });
    if (sh.constants > 0) try w.print("DCL CONST[0][0..{d}]\n", .{sh.constants - 1});
    // The host reads the facing only as a scalar: a temp has it:
    const faced = !n.vertex and has(sh, 8);
    if (faced) try w.print("DCL TEMP[{d}], LOCAL\n", .{sh.temps});
    if (sh.temps > 0) try w.print("DCL TEMP[0..{d}]{s}\n", .{ sh.temps - 1, if (relative) ", ARRAY(1)" else ", LOCAL" });
    if (relative) try w.writeAll("DCL ADDR[0..3]\n");
    if (sh.immediates) |imm| for (imm[0..sh.immediate_count], 0..) |v, i| {
        const b: [4]u32 = @bitCast(v);
        try w.print("IMM[{d}] FLT32 {{0x{x:0>8}, 0x{x:0>8}, 0x{x:0>8}, 0x{x:0>8}}}\n", .{ i, b[0], b[1], b[2], b[3] });
    };
    if (faced) try w.print("MOV TEMP[{d}], IN[{d}].xxxx\n", .{ sh.temps, sh.inputs + @intFromBool(has(sh, 4)) });
    for (sh.code[0..sh.count], 0..) |*i, at| {
        if (relative) {
            for (&i.src, 0..) |*s, k| if (s.file != .none and s.relative != 0) {
                try w.print("ARL ADDR[{d}].x, TEMP[{d}].{s}\n", .{ k, (s.relative - 1) / 4, every[(s.relative - 1) % 4] });
            };
            if (i.dst.file != .none and i.dst.relative != 0)
                try w.print("ARL ADDR[3].x, TEMP[{d}].{s}\n", .{ (i.dst.relative - 1) / 4, every[(i.dst.relative - 1) % 4] });
        }
        const o = info(i.op) orelse {
            switch (i.op) {
                .kill => {
                    try w.writeAll("KILL_IF ");
                    try src(w, n, &i.src[0], 0);
                },
                .@"if" => {
                    try w.writeAll("IF ");
                    try src(w, n, &i.src[0], 0);
                    try w.print(" :{d}", .{target(sh, at)});
                },
                .@"else" => try w.print("ELSE :{d}", .{target(sh, at)}),
                .end_if => try w.writeAll("ENDIF"),
                .loop => try w.writeAll("BGNLOOP :0"),
                .end_loop => try w.writeAll("ENDLOOP :0"),
                .brk => try w.writeAll("BRK"),
                .cont => try w.writeAll("CONT"),
                .end => try w.writeAll("END"),
                else => return error.BadShader,
            }
            try w.writeByte('\n');
            continue;
        };
        try w.print("{s}{s} ", .{ o.name, if (i.dst.saturate != 0) "_SAT" else "" });
        try dst(w, n, &i.dst);
        for (i.src[0..o.sources], 0..) |s, k| {
            try w.writeAll(", ");
            var one = s;
            if (i.op == .rsq) {
                one.absolute = 1;
                one.negate = 0;
            }
            try src(w, n, &one, k);
        }
        if (o.texture) try w.print(", SAMP[{d}], {s}", .{ i.sampler, shape(i.shape) });
        try w.writeByte('\n');
    }
    if (sh.count == 0 or sh.code[sh.count - 1].op != .end) try w.writeAll("END\n");
    try w.writeByte(0);
}
