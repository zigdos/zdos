// The RISC-V kernel as a UEFI application, for build.zig: Zig 0.14
// links no PE files for RISC-V.
//   elf2efi <kernel ELF> <out.EFI>
// The ELF file is position-independent, laid out by
// src/boot/riscv64/kernel.ld from address 0x1000. Its sections become
// .text, .rdata, and .data; its relative relocations .reloc.
const std = @import("std");
const elf = std.elf;
const files = @import("files.zig");
const fail = files.fail;

const page = 4096; // the PE sections' alignment in memory
const file_align = 512;
const header_size = 1024;
const sections_at = 0x40 + 4 + 20 + 240; // after the DOS, COFF, and optional headers
const r_riscv_relative = 3;

const Part = struct {
    name: []const u8,
    flags: u32, // code 0x20, data 0x40, execute, read, write
    start: usize = 0,
    end: usize = 0, // in memory
    filled: usize = 0, // the end of what the file holds
};

var parts = [_]Part{
    .{ .name = ".text", .flags = 0x6000_0020 },
    .{ .name = ".rdata", .flags = 0x4000_0040 },
    .{ .name = ".data", .flags = 0xC000_0040 },
};

// The image from address 0, .bss included
var image: []u8 = undefined;

fn get(comptime T: type, bytes: []const u8, at: usize) T {
    if (at + @sizeOf(T) > bytes.len) fail("elf2efi: the ELF file is cut short", .{});
    return std.mem.bytesToValue(T, bytes[at..][0..@sizeOf(T)]);
}

fn alignUp(n: usize, to: usize) usize {
    return std.mem.alignForward(usize, n, to);
}

pub fn main() void {
    const args = files.commandLine();
    if (args.len != 3) fail("usage: elf2efi <kernel ELF> <out.EFI>", .{});
    const in = files.read(args[1]);
    const head = get(elf.Elf64_Ehdr, in, 0);
    if (!std.mem.eql(u8, head.e_ident[0..4], "\x7fELF") or head.e_ident[4] != 2 or head.e_machine != .RISCV or head.e_type != .DYN)
        fail("{s} is not a position-independent RISC-V ELF file", .{args[1]});

    const relocations = load(in, head);
    const reloc = baseRelocations(relocations);
    files.write(args[2], peFile(@intCast(head.e_entry), reloc));
}

// SECTIONS: copied into image; the relocations' place in the file
fn load(in: []const u8, head: elf.Elf64_Ehdr) []const u8 {
    var list = std.ArrayList(elf.Elf64_Shdr).init(files.gpa);
    var rela: []const u8 = &.{};
    var top: usize = 0;
    for (0..head.e_shnum) |i| {
        const s = get(elf.Elf64_Shdr, in, @intCast(head.e_shoff + i * head.e_shentsize));
        if (s.sh_flags & elf.SHF_ALLOC == 0 or s.sh_size == 0) continue;
        if (s.sh_flags & elf.SHF_TLS != 0) fail("elf2efi: the kernel has thread_local data", .{});
        list.append(s) catch fail("out of memory", .{});
        top = @max(top, @as(usize, @intCast(s.sh_addr + s.sh_size)));
        if (s.sh_type == elf.SHT_RELA) rela = in[@intCast(s.sh_offset)..][0..@intCast(s.sh_size)];
    }
    image = files.gpa.alloc(u8, alignUp(top, page)) catch fail("out of memory", .{});
    @memset(image, 0);
    for (list.items) |s| {
        const start: usize = @intCast(s.sh_addr);
        const end = start + @as(usize, @intCast(s.sh_size));
        if (start < page) fail("elf2efi: a section in the headers' page", .{});
        const part = &parts[if (s.sh_flags & elf.SHF_EXECINSTR != 0) 0 else if (s.sh_flags & elf.SHF_WRITE == 0) 1 else 2];
        if (part.end == 0 or start < part.start) part.start = start;
        part.end = @max(part.end, end);
        if (s.sh_type == elf.SHT_NOBITS) continue;
        part.filled = @max(part.filled, end);
        @memcpy(image[start..end], in[@intCast(s.sh_offset)..][0..@intCast(s.sh_size)]);
    }
    var last: usize = page;
    for (&parts) |p| {
        if (p.end == 0) fail("elf2efi: no {s}", .{p.name});
        if (p.start % page != 0 or p.start < last) fail("elf2efi: {s} at 0x{x}: not on pages of its own", .{ p.name, p.start });
        last = p.end;
    }
    return rela;
}

// RELOCATIONS: the values for address 0 written into the image, and
// .reloc's blocks, one per page: its address, the block's size, and a
// word for each place (type 10: 64 bits), an even number of them
fn baseRelocations(rela: []const u8) []const u8 {
    var places = std.ArrayList(u32).init(files.gpa);
    var at: usize = 0;
    while (at < rela.len) : (at += @sizeOf(elf.Elf64_Rela)) {
        const r = get(elf.Elf64_Rela, rela, at);
        if (r.r_type() != r_riscv_relative) fail("elf2efi: relocation type {d} at 0x{x}", .{ r.r_type(), r.r_offset });
        const place: usize = @intCast(r.r_offset);
        if (place + 8 > image.len) fail("elf2efi: a relocation outside the image", .{});
        std.mem.writeInt(i64, image[place..][0..8], r.r_addend, .little);
        places.append(@intCast(place)) catch fail("out of memory", .{});
    }
    std.mem.sort(u32, places.items, {}, std.sort.asc(u32));

    var out = std.ArrayList(u8).init(files.gpa);
    const w = out.writer();
    var i: usize = 0;
    while (i < places.items.len) {
        const base = places.items[i] & ~@as(u32, page - 1);
        var n = i;
        while (n < places.items.len and places.items[n] < base + page) n += 1;
        const words = alignUp(n - i, 2);
        w.writeInt(u32, base, .little) catch unreachable;
        w.writeInt(u32, @intCast(8 + 2 * words), .little) catch unreachable;
        for (places.items[i..n]) |p| w.writeInt(u16, @intCast(10 << 12 | (p - base)), .little) catch unreachable;
        if (words != n - i) w.writeInt(u16, 0, .little) catch unreachable;
        i = n;
    }
    return out.items;
}

// THE PE FILE

fn peFile(entry: u32, reloc: []const u8) []const u8 {
    const reloc_at = alignUp(parts[2].end, page);
    const image_end = alignUp(reloc_at + @max(reloc.len, 1), page);
    var out = std.ArrayList(u8).init(files.gpa);
    out.appendNTimes(0, header_size) catch fail("out of memory", .{});
    const count = parts.len + 1;

    var offsets: [count]usize = undefined;
    for (&parts, 0..) |p, i| offsets[i] = add(&out, image[p.start..p.filled]);
    offsets[count - 1] = add(&out, reloc);

    var stream = std.io.fixedBufferStream(out.items[0..header_size]);
    const w = stream.writer();
    header(w, entry, reloc_at, reloc.len, image_end) catch fail("elf2efi: no room for the headers", .{});
    std.debug.assert(stream.pos == sections_at);
    for (&parts, 0..) |p, i| {
        section(w, p.name, p.flags, p.start, p.end - p.start, offsets[i], p.filled - p.start) catch fail("elf2efi: no room for the headers", .{});
    }
    // Read only, and not needed once loaded (discardable):
    section(w, ".reloc", 0x4200_0040, reloc_at, reloc.len, offsets[count - 1], reloc.len) catch fail("elf2efi: no room for the headers", .{});
    return out.items;
}

// At the next file position that is a multiple of file_align
fn add(out: *std.ArrayList(u8), bytes: []const u8) usize {
    const at = out.items.len;
    out.appendSlice(bytes) catch fail("out of memory", .{});
    out.appendNTimes(0, alignUp(out.items.len, file_align) - out.items.len) catch fail("out of memory", .{});
    return at;
}

fn header(w: anytype, entry: u32, reloc_at: usize, reloc_len: usize, image_end: usize) !void {
    const text = parts[0];
    // The DOS header, only the place of the PE one:
    try w.writeAll("MZ");
    try w.writeByteNTimes(0, 0x3C - 2);
    try w.writeInt(u32, 0x40, .little);
    // COFF (RISC-V 64, executable, large addresses, no symbols):
    try w.writeAll("PE\x00\x00");
    try w.writeInt(u16, 0x5064, .little);
    try w.writeInt(u16, parts.len + 1, .little);
    try w.writeByteNTimes(0, 12); // date, symbols
    try w.writeInt(u16, 240, .little);
    try w.writeInt(u16, 0x022E, .little);
    // The optional header, PE32+:
    try w.writeInt(u16, 0x20B, .little);
    try w.writeInt(u16, 0, .little); // linker version
    try w.writeInt(u32, @intCast(alignUp(text.filled - text.start, file_align)), .little);
    try w.writeInt(u32, @intCast(alignUp(parts[1].filled - parts[1].start, file_align) + alignUp(parts[2].filled - parts[2].start, file_align)), .little);
    try w.writeInt(u32, @intCast(parts[2].end - parts[2].filled), .little);
    try w.writeInt(u32, entry, .little);
    try w.writeInt(u32, @intCast(text.start), .little);
    try w.writeInt(u64, 0, .little); // image base
    try w.writeInt(u32, page, .little);
    try w.writeInt(u32, file_align, .little);
    try w.writeByteNTimes(0, 16); // versions: system, image, subsystem, Win32
    try w.writeInt(u32, @intCast(image_end), .little);
    try w.writeInt(u32, header_size, .little);
    try w.writeInt(u32, 0, .little); // checksum
    try w.writeInt(u16, 10, .little); // subsystem: UEFI application
    try w.writeInt(u16, 0x0040, .little); // may be loaded anywhere
    try w.writeByteNTimes(0, 36); // stack and heap sizes, loader flags
    try w.writeInt(u32, 16, .little); // directories: only the 6th, .reloc
    try w.writeByteNTimes(0, 5 * 8);
    try w.writeInt(u32, @intCast(reloc_at), .little);
    try w.writeInt(u32, @intCast(reloc_len), .little);
    try w.writeByteNTimes(0, 10 * 8);
}

fn section(w: anytype, name: []const u8, flags: u32, at: usize, len: usize, file_at: usize, file_len: usize) !void {
    var padded: [8]u8 = @splat(0);
    @memcpy(padded[0..name.len], name);
    try w.writeAll(&padded);
    try w.writeInt(u32, @intCast(len), .little);
    try w.writeInt(u32, @intCast(at), .little);
    try w.writeInt(u32, @intCast(alignUp(file_len, file_align)), .little);
    try w.writeInt(u32, if (file_len == 0) 0 else @intCast(file_at), .little);
    try w.writeByteNTimes(0, 12);
    try w.writeInt(u32, flags, .little);
}
