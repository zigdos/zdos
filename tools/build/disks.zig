// The disk images and release zips from build/<edition>/; run by
// build.zig in the source folder:
//   disks images <edition> [<Pi 4 firmware folder>]
//   disks test-disks
//   disks release <version> [<Pi 4 firmware folder>]
//   disks minix-system <edition> <image>
// Writes partition tables and Minix drives itself, so it works on macOS.
const std = @import("std");
const files = @import("files.zig");
const fat = @import("fat.zig");
const partitions = @import("partitions.zig");
const firmware = @import("firmware.zig");
const minix = @import("minix.zig");

// ZDOS's Minix driver runs here: its platform is this computer.
pub const zdos_platform = .host;
pub const zdos_host_backend = minix.backend;
const fmt = files.fmt;
const eql = files.eql;
const inFolder = files.inFolder;
// 2,000,000,000 bytes: files on Minix drives end at 2 GiB
const system_disk_sectors = 2_000_000_000 / 512;
const sectors_per_mib = 2048;
const kib_per_mib = 1024;
const efi_partition_size_mib = 64;

pub fn main() void {
    const args = files.commandLine();
    left_out = excludedFromImg();
    if ((args.len == 3 or args.len == 4) and eql(args[1], "images")) {
        if (eql(args[2], "bios-x86")) return biosImages();
        uefiImage(args[2]);
        // install.sh copies them:
        left_out = &.{};
        listFiles(args[2], if (args.len == 4) args[3] else firmware.findRpi4());
    } else if (args.len == 2 and eql(args[1], "test-disks")) {
        testDisks();
    } else if (args.len == 4 and eql(args[1], "minix-system")) {
        minix.mkfs(args[3], systemSizeMib((1 + efi_partition_size_mib) * sectors_per_mib) * kib_per_mib);
        fillSystem(args[3], args[2], false);
        minix.finish();
    } else if ((args.len == 3 or args.len == 4) and eql(args[1], "release")) {
        release(args[2], if (args.len == 4) args[3] else firmware.rpi4());
    } else {
        files.fail("usage: disks images <edition>, disks test-disks, disks release <version> [<Pi 4 firmware>]", .{});
    }
}

// C: from start to the end, in whole MiB, without the GPT's backup
fn systemSizeMib(start: u64) u32 {
    return @intCast((system_disk_sectors - start - sectors_per_mib / 2) / sectors_per_mib);
}

// DRIVE C:

// Not all programs fit on 1.44 MB any more.
const floppy_apps = [_][]const u8{ "COMMAND.APP", "SYS.APP" };

// See put. The floppy gets only floppy_apps; a missing one stops the build.
fn fillSystem(drive: []const u8, e: []const u8, floppy: bool) void {
    if (floppy) {
        for (floppy_apps) |app| put(drive, "/APPS", &.{fmt("build/{s}/APPS/{s}", .{ e, app })});
        put(drive, "/CONF", &.{"conf/SYSTEM.CFG"});
        put(drive, "/SCRIPTS", &.{"scripts/AUTOEXEC.CMD"});
    } else {
        put(drive, "/APPS", inFolder(fmt("build/{s}/APPS", .{e}), ""));
        put(drive, "/APPS", inFolder(fmt("build/{s}/APPS_3RD", .{e}), ""));
        put(drive, "/GAMES", inFolder(fmt("build/{s}/GAMES", .{e}), ""));
        // the big games' files, the same for all editions:
        put(drive, "/GAMES", inFolder("build/GAMES", ""));
        // Multi-file programs, each in its folder:
        put(drive, "/PROGRAMS", inFolder(fmt("build/{s}/PROGRAMS", .{e}), ""));
        put(drive, "/LIBS", inFolder(fmt("build/{s}/LIBS", .{e}), ""));
        put(drive, "/LIBS", inFolder(fmt("build/{s}/LIBS_3RD", .{e}), ""));
        put(drive, "/SYSTEM/DRIVERS", inFolder(fmt("build/{s}/DRIVERS", .{e}), ""));
        put(drive, "/SYSTEM/DRIVERS", inFolder(fmt("build/{s}/DRIVERS_3RD", .{e}), ""));
        put(drive, "/SYSTEM", inFolder(fmt("build/{s}/SYSTEM", .{e}), ""));
        // every user's Programs, Startup; the ports' shortcuts:
        put(drive, "/SYSTEM/Menu", inFolder("menu", ""));
        put(drive, "/SYSTEM/Menu", inFolder(fmt("build/{s}/MENU_3RD", .{e}), ""));
        put(drive, "/DATA", inFolder("build/DATA", ""));
        put(drive, "/DATA", inFolder("data", ""));
        put(drive, "/SYSTEM/FONTS", inFolder("fonts/terminal", ".zfn"));
        put(drive, "/SYSTEM/FONTS", inFolder("fonts/codepages", ".zcp"));
        put(drive, "/SYSTEM/TTF", ttfFonts());
        put(drive, "/SYSTEM/KEYB", inFolder("keyb", ".ZKB"));
        put(drive, "/SCRIPTS", inFolder("scripts", ""));
        put(drive, "/CONF", inFolder("conf", ""));
        // the ports' configuration; their SERVICES.CFG lines merged:
        put(drive, "/CONF", conf3rd(e));
        put(drive, "/DOCS", &.{"README.md"});
        put(drive, "/DOCS", inFolder("docs", ""));
        put(drive, "/DOCS", inFolder(fmt("build/{s}/DOCS_3RD", .{e}), ""));
    }
    put(drive, "/TEMP", &.{}); // TEMP= in SYSTEM.CFG
}

// CONF_3RD: the ports' files and folders for \CONF, and SERVICES.CFG
// as conf/'s with their SERVICES.CFG's lines after it
fn conf3rd(e: []const u8) []const []const u8 {
    const dir = fmt("build/{s}/CONF_3RD", .{e});
    var out = std.ArrayList([]const u8).init(std.heap.page_allocator);
    for (inFolder(dir, "")) |f| {
        if (!std.ascii.eqlIgnoreCase(std.fs.path.basename(f), "SERVICES.CFG")) {
            out.append(f) catch files.fail("out of memory", .{});
            continue;
        }
        const merged_dir = fmt("build/{s}/CONF_MERGED", .{e});
        files.makeDir(merged_dir);
        const base = files.read("conf/SERVICES.CFG");
        const more = files.read(f);
        const sep: []const u8 = if (base.len > 0 and base[base.len - 1] != '\n') "\n" else "";
        const merged = fmt("{s}/SERVICES.CFG", .{merged_dir});
        files.write(merged, fmt("{s}{s}{s}", .{ base, sep, more }));
        out.append(merged) catch files.fail("out of memory", .{});
    }
    return out.items;
}

// TrueType and OpenType fonts for \SYSTEM\TTF: fonts/TTF's and those
// in $ZDOS_PORTS_SRC/TTF (unset: ../TTF), at any depth there; variable
// fonts ("Variable" in the name) left out except for some renamed ones.
fn ttfFonts() []const []const u8 {
    var out = std.ArrayList([]const u8).init(files.gpa);
    const src = std.process.getEnvVarOwned(files.gpa, "ZDOS_PORTS_SRC") catch "..";
    for ([_][]const u8{ "fonts/TTF", fmt("{s}/TTF", .{src}) }) |dir| addFonts(dir, &out);
    return out.items;
}

fn addFonts(dir: []const u8, out: *std.ArrayList([]const u8)) void {
    if (!files.isDir(dir)) return;
    for (files.list(dir)) |name| {
        const path = fmt("{s}/{s}", .{ dir, name });
        if (files.isDir(path)) {
            addFonts(path, out);
            continue;
        }
        const font = std.ascii.endsWithIgnoreCase(name, ".ttf") or std.ascii.endsWithIgnoreCase(name, ".otf");
        if (!font or std.ascii.indexOfIgnoreCase(name, "variable") != null) continue;
        out.append(path) catch files.fail("out of memory", .{});
    }
}

// FAT SYSTEM DISK AND BOOT FLOPPY (BIOS)

fn biosImages() void {
    const sys = "build/bios-x86/ZIGDOS.SYS";

    // System disk (MBR): p1 FAT32, active -> C:. The boot sector needs
    // -h = the partition's start. mkfs.fat leaves sectors 2 and 8 free for
    // part 2 of the boot code:
    const p1 = "build/bios-x86/p1.img";
    const system_size_mib = systemSizeMib(sectors_per_mib);
    const system_size_sectors = @as(u64, system_size_mib) * sectors_per_mib;
    fat.mkfs(p1, "32", "ZDOS", system_size_mib * kib_per_mib, &.{ "-h", "2048" });
    fat.makeBootable(p1, "build/bios-x86/vbr32.bin", sys);
    fillSystem(p1, "bios-x86", false);
    partitions.mbr("build/bios-x86/system.img", system_disk_sectors, "build/bios-x86/mbr.bin", &.{
        .{ .start = 2048, .size = system_size_sectors, .image = p1, .mbr_type = 0x0C, .bootable = true },
    });
    files.remove(p1);

    // Boot floppy (1.44 MB, FAT12, no partition table):
    const floppy = "build/bios-x86/floppy.img";
    fat.mkfs(floppy, "12", "ZIGDOS", 1440, &.{});
    fat.makeBootable(floppy, "build/bios-x86/vbr16.bin", sys);
    fillSystem(floppy, "bios-x86", true);
}

// MINIX SYSTEM DISK (UEFI, METAL)

// system.img (GPT):
//   p1 EFI System Partition (FAT32), only \EFI\BOOT -> no letter
//   p2 Minix V3 -> C:
fn uefiImage(e: []const u8) void {
    const boot = if (std.mem.endsWith(u8, e, "x86_64")) "BOOTX64.EFI" else if (std.mem.endsWith(u8, e, "riscv64")) "BOOTRISCV64.EFI" else "BOOTAA64.EFI";
    const p1 = fmt("build/{s}/p1.img", .{e});
    const p2 = fmt("build/{s}/p2.mfs", .{e});
    const efi_size_sectors = efi_partition_size_mib * sectors_per_mib;
    const system_start = sectors_per_mib + efi_size_sectors;
    const system_size_mib = systemSizeMib(system_start);
    const system_size_sectors = @as(u64, system_size_mib) * sectors_per_mib;
    fat.mkfs(p1, "32", "EFI", efi_partition_size_mib * kib_per_mib, &.{});
    put(p1, "/EFI/BOOT", &.{fmt("build/{s}/{s}", .{ e, boot })});
    fat.attrib(p1, "+s", fmt("::/EFI/BOOT/{s}", .{boot}));
    minix.mkfs(p2, system_size_mib * kib_per_mib);
    fillSystem(p2, e, false);
    minix.finish();
    partitions.gpt(fmt("build/{s}/system.img", .{e}), system_disk_sectors, &.{
        .{ .start = sectors_per_mib, .size = efi_size_sectors, .image = p1, .gpt_type = partitions.efi_system, .name = "EFI System" },
        .{ .start = system_start, .size = system_size_sectors, .image = p2, .gpt_type = partitions.linux_data, .name = "zdos" },
    });
    files.remove(p1);
    files.remove(p2);
}

// TEST DISKS

// In build/test-disks/, for all editions; the run scripts attach them
// with ZDOS_TEST_DISKS=1.
fn testDisks() void {
    const dir = "build/test-disks";
    files.remove(dir);
    files.makeDir(dir);
    const ext2 = dir ++ "/ext2.part";
    const hidden = dir ++ "/hidden.part.img";
    const usb = dir ++ "/usb.part.img";
    mkext2(ext2, "DATA", 64 * 1024);
    fat.mkfs(hidden, "16", "RECOVERY", 16 * 1024, &.{});
    fat.text(hidden, "::/RECOVER.TXT", "Recovery data\n");
    fat.mkfs(usb, "16", "USB", 16 * 1024, &.{});
    fat.text(usb, "::/USB.TXT", "A USB stick\n");

    // gpt.img (UEFI, metal):
    //   p1 ext2 -> D:
    //   p2 GPT attributes 62, 63 (hidden, no letter) -> no letter
    partitions.gpt(dir ++ "/gpt.img", 82 * sectors_per_mib, &.{
        .{ .start = 2048, .size = 131072, .image = ext2, .gpt_type = partitions.linux_data, .name = "Data" },
        .{ .start = 133120, .size = 32768, .image = hidden, .name = "Recovery", .attrs = (1 << 62) | (1 << 63) },
    });
    // mbr.img (BIOS):
    //   p1 ext2 -> D:
    //   p5 FAT16, logical, of a "hidden" type -> no letter
    partitions.mbr(dir ++ "/mbr.img", 84 * sectors_per_mib, null, &.{
        .{ .start = 2048, .size = 131072, .image = ext2, .mbr_type = 0x83 },
        .{ .start = 133120, .size = 34816, .mbr_type = 0x05 },
        .{ .start = 135168, .size = 32768, .image = hidden, .mbr_type = 0x16, .logical = true },
    });
    // usb.img (x86-64):
    partitions.mbr(dir ++ "/usb.img", 20 * sectors_per_mib, null, &.{
        .{ .start = 2048, .size = 32768, .image = usb, .mbr_type = 0x06 },
    });
    for ([_][]const u8{ ext2, hidden, usb }) |part| files.remove(part);
}

fn mkext2(img: []const u8, label: []const u8, kib: u32) void {
    files.remove(img);
    files.run(&.{ "mke2fs", "-q", "-F", "-t", "ext2", "-L", label, img, fmt("{d}k", .{kib}) });
}

// RELEASE ZIPS

// With SHA256SUMS-<version>-ZDOS. Each is put together in a
// folder of its name, removed once zipped.
fn release(version: []const u8, rpi4_firmware: []const u8) void {
    var sums = std.ArrayList(u8).init(files.gpa);

    for ([_][]const u8{ "metal-x86_64", "metal-arm64", "metal-riscv64", "bios-x86", "uefi-x86_64", "uefi-arm64", "uefi-riscv64" }) |e| {
        const dir = fmt("dist/zdos-{s}-{s}", .{ version, e });
        files.remove(dir);
        files.copy(fmt("run-{s}.sh", .{e}), fmt("{s}/run-{s}.sh", .{ dir, e }));
        files.copy(fmt("build/{s}/system.img", .{e}), fmt("{s}/zdos-{s}.img", .{ dir, e }));
        if (std.mem.endsWith(u8, e, "x86_64")) firmware.qemu("x86_64", fmt("{s}/firmware", .{dir}));
        if (std.mem.endsWith(u8, e, "arm64")) firmware.qemu("arm64", fmt("{s}/firmware", .{dir}));
        if (std.mem.endsWith(u8, e, "riscv64")) firmware.qemu("riscv64", fmt("{s}/firmware", .{dir}));
        zip(dir, &sums);
    }

    for (sticks) |st| {
        const dir = fmt("dist/zdos-{s}-usb-{s}", .{ version, st.name });
        stickFolder(dir, st, if (st.pi) rpi4_firmware else null);
        zip(dir, &sums);
    }

    files.write(fmt("dist/SHA256SUMS-{s}-ZDOS", .{version}), sums.items);
}

// Files and folders of C: that put skips
var left_out: []const []const u8 = &.{};

// Those the ports name: exclude_from_img="..." in their build.sh
fn excludedFromImg() []const []const u8 {
    const start = "\nexclude_from_img=\"";
    var out = std.ArrayList([]const u8).init(files.gpa);
    for (inFolder("ports", "")) |kind| {
        if (!files.isDir(kind)) continue;
        for (inFolder(kind, "")) |port| {
            const script = fmt("{s}/build.sh", .{port});
            if (!files.exists(script)) continue;
            const text = files.read(script);
            const at = (std.mem.indexOf(u8, text, start) orelse continue) + start.len;
            const end = std.mem.indexOfAnyPos(u8, text, at, "\"\n") orelse text.len;
            if (end == text.len or text[end] != '"') files.fail("{s}: exclude_from_img isn't one line", .{script});
            var paths = std.mem.tokenizeScalar(u8, text[at..end], ' ');
            while (paths.next()) |p| out.append(p) catch files.fail("out of memory", .{});
        }
    }
    return out.items;
}

fn isLeftOut(path: []const u8) bool {
    for (left_out) |p| {
        if (std.ascii.eqlIgnoreCase(std.mem.trimLeft(u8, path, "/"), p)) return true;
    }
    return false;
}

// For a stick or card (install.sh): edition.txt and drive C: in
// files/; for the Pi also its firmware, without Readme.md
const Stick = struct { name: []const u8, edition: []const u8, boot: []const u8, pi: bool };
const sticks = [_]Stick{
    .{ .name = "metal-x86_64", .edition = "metal-x86_64", .boot = "BOOTX64.EFI", .pi = false },
    .{ .name = "metal-rpi4u", .edition = "metal-arm64", .boot = "BOOTAA64.EFI", .pi = true },
    .{ .name = "metal-riscv64", .edition = "metal-riscv64", .boot = "BOOTRISCV64.EFI", .pi = false },
    .{ .name = "uefi-x86_64", .edition = "uefi-x86_64", .boot = "BOOTX64.EFI", .pi = false },
    .{ .name = "uefi-rpi4u", .edition = "uefi-arm64", .boot = "BOOTAA64.EFI", .pi = true },
    .{ .name = "uefi-riscv64", .edition = "uefi-riscv64", .boot = "BOOTRISCV64.EFI", .pi = false },
};

fn stickFolder(dir: []const u8, st: Stick, rpi4_firmware: ?[]const u8) void {
    files.remove(dir);
    files.copy("install.sh", fmt("{s}/install.sh", .{dir}));
    files.write(fmt("{s}/edition.txt", .{dir}), fmt("{s}\n", .{st.name}));
    if (rpi4_firmware) |fw| files.copyTreeExcept(fw, fmt("{s}/files", .{dir}), &.{ "Readme.md", "files" });
    put(fmt("{s}/files", .{dir}), "/EFI/BOOT", &.{fmt("build/{s}/{s}", .{ st.edition, st.boot })});
    fillSystem(fmt("{s}/files", .{dir}), st.edition, false);
}

// build/<edition>/files.txt for install.sh, a line per file: its place
// on the stick, a tab, and its source (none: an empty folder)
var listed: std.StringArrayHashMap([]const u8) = undefined;

fn listFiles(e: []const u8, rpi4_firmware: ?[]const u8) void {
    listed = .init(files.gpa);
    for (sticks) |st| {
        if (!eql(st.edition, e)) continue;
        if (st.pi) if (rpi4_firmware) |fw| {
            for (files.list(fw)) |name| {
                if (!eql(name, "Readme.md") and !eql(name, "files")) put(".list", "", &.{fmt("{s}/{s}", .{ fw, name })});
            }
        };
        put(".list", "/EFI/BOOT", &.{fmt("build/{s}/{s}", .{ e, st.boot })});
    }
    fillSystem(".list", e, false);
    var out = std.ArrayList(u8).init(files.gpa);
    var it = listed.iterator();
    while (it.next()) |f| out.writer().print("{s}\t{s}\n", .{ f.key_ptr.*, f.value_ptr.* }) catch files.fail("out of memory", .{});
    files.write(fmt("build/{s}/files.txt", .{e}), out.items);
}

// Notes the checksum in sums, and removes the folder.
fn zip(dir: []const u8, sums: *std.ArrayList(u8)) void {
    const name = std.fs.path.basename(dir);
    const zip_name = fmt("{s}.zip", .{name});
    files.remove(fmt("{s}.zip", .{dir}));
    files.runIn(std.fs.path.dirname(dir), &.{ "zip", "-qr", zip_name, name });
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(files.read(fmt("{s}.zip", .{dir})), &hash, .{});
    sums.writer().print("{s}  {s}\n", .{ std.fmt.fmtSliceHexLower(&hash), zip_name }) catch unreachable;
    files.remove(dir);
}

// COPYING INTO IMAGES

// Into a FAT image (*.img, mtools), a Minix image (*.mfs), the list
// (.list), or a folder.
// In name order: ZDOS lists some folders (SYSTEM\KEYB) in the order
// their files were written.
fn put(drive: []const u8, to: []const u8, from: []const []const u8) void {
    const image = std.mem.endsWith(u8, drive, ".img");
    const minix_image = std.mem.endsWith(u8, drive, ".mfs");
    const list = eql(drive, ".list");
    if (list) {
        if (from.len == 0) listed.put(to, "") catch files.fail("out of memory", .{});
    } else if (image) fat.mkdirs(drive, to) else if (minix_image) minix.mkdirs(drive, to) else files.makeDir(fmt("{s}{s}", .{ drive, to }));
    for (from) |f| {
        const name = std.fs.path.basename(f);
        if (isLeftOut(fmt("{s}/{s}", .{ to, name }))) continue;
        if (files.isDir(f)) {
            put(drive, fmt("{s}/{s}", .{ to, name }), inFolder(f, ""));
        } else if (list) {
            listed.put(fmt("{s}/{s}", .{ to, name }), f) catch files.fail("out of memory", .{});
        } else if (minix_image) {
            minix.copy(drive, f, fmt("{s}/{s}", .{ to, name }));
        } else if (image) {
            files.run(&.{ "mcopy", "-D", "o", "-i", drive, f, fmt("::{s}/{s}", .{ to, name }) });
        } else {
            files.copy(f, fmt("{s}{s}/{s}", .{ drive, to, name }));
        }
    }
}
