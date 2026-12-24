// Import stubs for C programs calling a .ZDL's functions by name
// (run by bin/zdos-stubs):
//   zdl-stubs <x86_64 | x86 | arm64 | riscv64> <NAME> <functions.txt> <out.s>
// Each stub jumps through the table; an entry in .zdos_imports makes
// the program's start-up load NAME.ZDL and fill the table in. A data
// slot ("D name", exports.def's D(name)) gets a pointer __imp_name
// instead, set at start-up from .zdos_data_imports.
// With "cells" after out.s: a data cell named name for each data slot
// instead (code that
// reaches data through its GOT, Rust's), nothing else.
const std = @import("std");

pub fn main() !void {
    var gpa: std.heap.GeneralPurposeAllocator(.{}) = .init;
    const alloc = gpa.allocator();
    const args = try std.process.argsAlloc(alloc);
    if (args.len != 5 and !(args.len == 6 and std.mem.eql(u8, args[5], "cells"))) {
        std.debug.print("usage: zdl-stubs <x86_64 | x86 | arm64 | riscv64> <NAME> <functions.txt> <out.s> [cells]\n", .{});
        std.process.exit(1);
    }
    const arch = args[1];
    const name = args[2];
    const list = try std.fs.cwd().readFileAlloc(alloc, args[3], 1 << 20);
    var out: std.ArrayListUnmanaged(u8) = .{};
    const w = out.writer(alloc);

    const ptr: usize = if (std.mem.eql(u8, arch, "x86")) 4 else 8;
    const word = if (ptr == 4) ".long" else ".quad";
    if (args.len == 6) {
        try cells(w, ptr, name, list);
        try std.fs.cwd().writeFile(.{ .sub_path = args[4], .data = out.items });
        return;
    }
    try w.print("# Import stubs for {s}.ZDL (sdk/tools/zdl-stubs.zig)\n", .{name});
    try w.print(".section .rodata\nzdos_{s}_name:\n    .asciz \"{s}\"\n", .{ name, name });
    try w.print(".section .bss\n.balign {d}\n.global zdos_{s}_table\n.hidden zdos_{s}_table\nzdos_{s}_table:\n    .zero {d}\n", .{ ptr, name, name, name, ptr });
    try w.print(".section .zdos_imports,\"aw\"\n.balign {d}\n    {s} zdos_{s}_name\n    {s} zdos_{s}_table\n", .{ ptr, word, name, word, name });
    // The C runtime the program offers its libraries: an entry with
    // an empty name; the reference also links it in:
    try w.print("    {s} zdos_{s}_runtime_name\n    {s} zdos_runtime_offer\n", .{ word, name, word });
    try w.print(".section .rodata\nzdos_{s}_runtime_name:\n    .byte 0\n", .{name});
    try w.print(".text\n", .{});

    var slot: usize = 1;
    // a name in several slots (one function for each): a stub once:
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var lines = std.mem.tokenizeAny(u8, list, "\r\n");
    while (lines.next()) |raw| {
        var line = std.mem.trim(u8, raw, " \t");
        if (line.len == 0 or line[0] == '#' or line[0] == '/' or line[0] == '*') continue;
        // exports.def's X(name):
        if (std.mem.startsWith(u8, line, "X(") and std.mem.endsWith(u8, line, ")")) line = line[2 .. line.len - 1];
        const off = slot * ptr;
        // a slot without a stub (exports.def's P(name)):
        if (std.mem.eql(u8, line, "-") or std.mem.startsWith(u8, line, "P(")) {
            slot += 1;
            continue;
        }
        if (std.mem.startsWith(u8, line, "D ")) {
            try data(w, ptr, name, std.mem.trim(u8, line[2..], " \t"), slot);
            slot += 1;
            continue;
        }
        var names = std.mem.tokenizeAny(u8, line, " \t");
        while (names.next()) |fname| {
            if ((try seen.getOrPut(alloc, fname)).found_existing) continue;
            try stub(w, arch, name, fname, off);
        }
        slot += 1;
    }
    try std.fs.cwd().writeFile(.{ .sub_path = args[4], .data = out.items });
}

// A cell per data slot: the table, the slot; start-up points what
// points at the cell to the data
fn cells(w: anytype, ptr: usize, name: []const u8, list: []const u8) !void {
    const word = if (ptr == 4) ".long" else ".quad";
    try w.print("# Data cells for {s}.ZDL (sdk/tools/zdl-stubs.zig)\n.section .zdos_data_cells,\"aw\"\n", .{name});
    var slot: usize = 1;
    var lines = std.mem.tokenizeAny(u8, list, "\r\n");
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t");
        if (line.len == 0 or line[0] == '#' or line[0] == '/' or line[0] == '*') continue;
        if (std.mem.startsWith(u8, line, "D ")) {
            const sym = std.mem.trim(u8, line[2..], " \t");
            try w.print(".balign 8\n.global {s}\n{s}:\n    {s} zdos_{s}_table\n    {s} {d}\n", .{ sym, sym, word, name, word, slot });
            if (ptr == 4) try w.print("    .long 0\n    .long 0\n", .{});
        }
        slot += 1;
    }
}

fn data(w: anytype, ptr: usize, name: []const u8, sym: []const u8, slot: usize) !void {
    const word = if (ptr == 4) ".long" else ".quad";
    try w.print(".section .bss\n.balign {d}\n.global __imp_{s}\n__imp_{s}:\n    .zero {d}\n", .{ ptr, sym, sym, ptr });
    try w.print(".section .zdos_data_imports,\"aw\"\n.balign {d}\n    {s} zdos_{s}_table\n    {s} {d}\n    {s} __imp_{s}\n", .{ ptr, word, name, word, slot, word, sym });
    try w.print(".text\n", .{});
}

fn stub(w: anytype, arch: []const u8, name: []const u8, line: []const u8, off: usize) !void {
    {
        try w.print(".global {s}\n.type {s}, @function\n{s}:\n", .{ line, line, line });
        if (std.mem.eql(u8, arch, "x86_64")) {
            // r11: scratch in both conventions (rax: a variadic call's count):
            try w.print("    movq zdos_{s}_table(%rip), %r11\n    jmp *{d}(%r11)\n", .{ name, off });
        } else if (std.mem.eql(u8, arch, "x86")) {
            // No pc-relative loads in 32-bit code: the return address finds it:
            try w.print("    call 1f\n1:  popl %eax\n    movl zdos_{s}_table-1b(%eax), %eax\n    jmp *{d}(%eax)\n", .{ name, off });
        } else if (std.mem.eql(u8, arch, "arm64")) {
            try w.print("    adrp x16, zdos_{s}_table\n    ldr x16, [x16, :lo12:zdos_{s}_table]\n    ldr x16, [x16, #{d}]\n    br x16\n", .{ name, name, off });
        } else if (std.mem.eql(u8, arch, "riscv64")) {
            // A table past 255 slots: too far for a load's 12-bit offset
            try w.print("    lla t3, zdos_{s}_table\n    ld t3, 0(t3)\n", .{name});
            if (off < 2048) {
                try w.print("    ld t3, {d}(t3)\n    jr t3\n", .{off});
            } else {
                try w.print("    li t4, {d}\n    add t3, t3, t4\n    ld t3, 0(t3)\n    jr t3\n", .{off});
            }
        } else {
            std.debug.print("unknown CPU {s}\n", .{arch});
            std.process.exit(1);
        }
    }
}
