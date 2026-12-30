// Builds ZDOS's editions into build/<edition>/.
//   zig build [EDITION]
//   zig build test-disks | dist [-Dversion=...]
//   zig build test: the libraries' host tests (libs/host_tests.zig)
// Editions: x86_64, arm64, riscv64 (metal), uefi-x86_64, uefi-arm64,
// uefi-riscv64, x86 (BIOS).
// Needs Zig 0.14, dosfstools and mtools; zip for dist, binutils for x86.
const std = @import("std");
const builtin = @import("builtin");

comptime {
    if (builtin.zig_version.major != 0 or builtin.zig_version.minor != 14)
        @compileError("ZDOS needs Zig 0.14");
}

// EDITIONS

// The entry file (main.zig, main_uefi.zig, main_bios.zig) names the
// platform backend to src/platform.zig.
const Platform = enum { bios, uefi, metal };

const Edition = struct {
    name: []const u8, // zig build <name>
    folder: []const u8, // build/<folder>
    arch: std.Target.Cpu.Arch,
    platform: Platform,
    linker_script: []const u8, // the programs'
};

// Chips' Ethernet drivers: only where such chips are
fn hasDriver(e: Edition, stem: []const u8) bool {
    const arch: std.Target.Cpu.Arch = if (std.mem.eql(u8, stem, "genet")) .aarch64 else if (std.mem.eql(u8, stem, "dwmac") or std.mem.eql(u8, stem, "k1emac")) .riscv64 else return true;
    return e.platform == .metal and e.arch == arch;
}

const editions = [_]Edition{
    .{ .name = "x86", .folder = "bios-x86", .arch = .x86, .platform = .bios, .linker_script = "sdk/linkers/app-x86.ld" },
    .{ .name = "uefi-x86_64", .folder = "uefi-x86_64", .arch = .x86_64, .platform = .uefi, .linker_script = "sdk/linkers/app-x86_64.ld" },
    .{ .name = "uefi-arm64", .folder = "uefi-arm64", .arch = .aarch64, .platform = .uefi, .linker_script = "sdk/linkers/app-arm64.ld" },
    .{ .name = "x86_64", .folder = "metal-x86_64", .arch = .x86_64, .platform = .metal, .linker_script = "sdk/linkers/app-x86_64.ld" },
    .{ .name = "arm64", .folder = "metal-arm64", .arch = .aarch64, .platform = .metal, .linker_script = "sdk/linkers/app-arm64.ld" },
    .{ .name = "uefi-riscv64", .folder = "uefi-riscv64", .arch = .riscv64, .platform = .uefi, .linker_script = "sdk/linkers/app-riscv64.ld" },
    .{ .name = "riscv64", .folder = "metal-riscv64", .arch = .riscv64, .platform = .metal, .linker_script = "sdk/linkers/app-riscv64.ld" },
};

// BUILD STEPS

pub fn build(b: *std.Build) void {
    const on_mac = b.graph.host.result.os.tag == .macos;
    const binutils = b.option([]const u8, "binutils-prefix", "Prefix of GNU as, ld and objcopy for the x86 edition (default: none; x86_64-elf- on macOS)") orelse
        if (on_mac) "x86_64-elf-" else "";
    // Without -Dversion: ZDOS's own, its first two numbers (0.2)
    const zdos_version = @import("src/kernel/version.zig").zdos;
    const version = b.option([]const u8, "version", "Version in the names of the release zips (default: src/kernel/version.zig's, as 0.2)") orelse
        b.fmt("{d}.{d}", .{ zdos_version[0], zdos_version[1] });
    const rpi4_firmware = b.option([]const u8, "rpi4-firmware", "The Raspberry Pi 4 UEFI firmware folder, for the release and install.sh");
    const disks = hostTool(b, "disks");
    const release = runInSources(b, disks, &.{ "release", version });
    if (rpi4_firmware) |fw| release.addArg(fw);
    b.step("dist", "The release zips in dist/ (-Dversion=...)").dependOn(&release.step);
    b.step("test-disks", "Extra disks for testing in QEMU (the run scripts attach them with ZDOS_TEST_DISKS=1)").dependOn(&runInSources(b, disks, &.{"test-disks"}).step);
    // build/host/mkmfs3: Minix volumes on the host (the tests, USB sticks)
    const mkmfs3 = mkmfs3Tool(b);
    b.step("mkmfs3", "The host's Minix formatter (build/host/mkmfs3)").dependOn(mkmfs3);
    b.getInstallStep().dependOn(mkmfs3);
    // build/host/mfsdir: a Minix image holding a folder (tools/disk/mkimage.py)
    const mfsdir = b.addUpdateSourceFiles();
    mfsdir.addCopyFileToSource(hostTool(b, "mfsdir").getEmittedBin(), "build/host/mfsdir");
    b.step("mfsdir", "A Minix image from a folder (build/host/mfsdir)").dependOn(&mfsdir.step);
    // the libraries' pure parts on the host, through their export
    // tables (libs/host_tests.zig and the libraries' tests.zig):
    const host_abi = b.createModule(.{ .root_source_file = b.path("src/kernel/abi.zig"), .target = b.graph.host });
    const host_zdos = b.createModule(.{ .root_source_file = b.path("apps/zdos/zdos.zig"), .target = b.graph.host });
    host_zdos.addImport("abi", host_abi);
    const host_tests = b.addTest(.{ .root_module = b.createModule(.{ .root_source_file = b.path("libs/host_tests.zig"), .target = b.graph.host }) });
    host_tests.root_module.addImport("abi", host_abi);
    host_tests.root_module.addImport("zdos", host_zdos);
    host_tests.root_module.addImport("zpng", b.createModule(.{ .root_source_file = b.path("apps/vendor/zpng/src/zpng.zig"), .target = b.graph.host }));
    host_tests.root_module.addImport("zjpeg", b.createModule(.{ .root_source_file = b.path("apps/vendor/zjpeg/src/root.zig"), .target = b.graph.host }));
    const testing = b.step("test", "The libraries' host tests");
    testing.dependOn(&b.addRunArtifact(host_tests).step);
    // Math without SSE, as 32-bit programs of the host:
    if (b.graph.host.result.cpu.arch == .x86_64 and b.graph.host.result.os.tag == .linux) {
        const old_cpu = b.resolveTargetQuery(.{ .cpu_arch = .x86, .os_tag = .linux, .cpu_model = .{ .explicit = &std.Target.x86.cpu.i686 } });
        const x87 = b.addTest(.{ .root_module = b.createModule(.{ .root_source_file = b.path("tests/sdk/x87.zig"), .target = old_cpu, .optimize = .ReleaseFast }) });
        x87.root_module.addImport("x87", b.createModule(.{ .root_source_file = b.path("apps/zdos/x87.zig"), .target = old_cpu, .optimize = .ReleaseFast }));
        testing.dependOn(&b.addRunArtifact(x87).step);
    }

    for (editions) |e| {
        const images = runInSources(b, disks, &.{ "images", e.folder });
        if (rpi4_firmware) |fw| if (e.arch == .aarch64) images.addArg(fw);
        images.step.dependOn(compile(b, e, binutils));
        const edition = b.step(e.name, b.fmt("The {s} edition (build/{s})", .{ e.name, e.folder }));
        edition.dependOn(&images.step);
        edition.dependOn(mkmfs3);
        b.getInstallStep().dependOn(&images.step);
        release.step.dependOn(&images.step);
    }
}

// Programs of apps/ that go to C:\SYSTEM, not on the PATH:
fn isSystemApp(stem: []const u8) bool {
    for ([_][]const u8{ "zwin", "logon" }) |name| {
        if (std.mem.eql(u8, stem, name)) return true;
    }
    return false;
}

fn compile(b: *std.Build, e: Edition, binutils: []const u8) *std.Build.Step {
    const dir = b.fmt("build/{s}", .{e.folder});
    const out = b.addUpdateSourceFiles();
    // A program removed from apps/ goes from APPS/ too:
    out.step.dependOn(&b.addRemoveDirTree(b.path(b.fmt("{s}/APPS", .{dir}))).step);
    out.step.dependOn(&b.addRemoveDirTree(b.path(b.fmt("{s}/SYSTEM", .{dir}))).step);

    // KERNEL
    var query: std.Target.Query = .{ .cpu_arch = e.arch, .os_tag = .freestanding };
    // BIOS edition: no MMX / SSE, runs on every CPU from the Pentium Pro on.
    if (e.arch == .x86) query.cpu_model = .{ .explicit = &std.Target.x86.cpu.i686 };
    const target = b.resolveTargetQuery(query);
    const copying: Copying = .init(b, target);
    const kernel_options = b.addOptions();
    kernel_options.addOption(i64, "build_day", @divFloor(std.time.timestamp(), 86400)); // from 1970

    var boot_code: ?std.Build.LazyPath = null;
    if (e.arch == .x86) {
        const kernel = b.addExecutable(.{
            .name = "kernel",
            .root_module = b.createModule(.{ .root_source_file = b.path("src/main_bios.zig"), .target = target, .optimize = modeOf(b, "src/main_bios.zig") }),
        });
        copying.addTo(kernel.root_module);
        kernel.setLinkerScript(b.path("src/boot/bios/kernel.ld"));
        kernel.root_module.addOptions("build_options", kernel_options);
        const run = b.addRunArtifact(hostTool(b, "bios-boot"));
        run.addArg(binutils);
        run.addFileArg(kernel.getEmittedBin());
        run.addDirectoryArg(b.path("src/boot/bios"));
        for ([_][]const u8{ "stage2.s", "mbr.s", "vbr16.s", "vbr32.s", "vbrmfs.s" }) |s| run.addFileInput(b.path(b.fmt("src/boot/bios/{s}", .{s})));
        const files = run.addOutputDirectoryArg("bios-boot");
        for ([_][]const u8{ "ZIGDOS.SYS", "mbr.bin", "vbr16.bin", "vbr32.bin", "vbrmfs.bin" }) |f| out.addCopyFileToSource(files.path(b, f), b.fmt("{s}/{s}", .{ dir, f }));
        boot_code = files;
    } else {
        const name = switch (e.arch) {
            .x86_64 => "BOOTX64",
            .riscv64 => "BOOTRISCV64",
            else => "BOOTAA64",
        };
        // No PE files for RISC-V in Zig 0.14: an ELF kernel, converted
        const convert = e.arch == .riscv64;
        const kernel_target = if (convert) target else b.resolveTargetQuery(.{ .cpu_arch = e.arch, .os_tag = .uefi });
        const source = if (e.platform == .metal) "src/main.zig" else "src/main_uefi.zig";
        const kernel = b.addExecutable(.{
            .name = name,
            .root_module = b.createModule(.{
                .root_source_file = b.path(source),
                .target = kernel_target,
                .optimize = modeOf(b, source),
                // Metal takes interrupts on the kernel's stack: no red zone.
                .red_zone = if (e.platform == .metal and e.arch == .x86_64) false else null,
                .unwind_tables = if (convert) .none else null,
            }),
        });
        kernel.root_module.addOptions("build_options", kernel_options);
        if (convert) copying.addTo(kernel.root_module) else {
            // PE files take no second memcpy: all of the runtime library:
            kernel.bundle_compiler_rt = false;
            kernel.root_module.addObjectFile(runtime(b, kernel_target, "compiler_rt.zig"));
        }
        if (e.platform == .metal) kernel.root_module.addAnonymousImport("default_font.zfn", .{ .root_source_file = b.path("fonts/terminal/spleen-12x24.zfn") });
        var image = kernel.getEmittedBin();
        if (convert) {
            kernel.entry = .{ .symbol_name = "zdos_efi_start" };
            kernel.pie = true;
            kernel.setLinkerScript(b.path("src/boot/riscv64/kernel.ld"));
            const run = b.addRunArtifact(hostTool(b, "elf2efi"));
            run.addFileArg(kernel.getEmittedBin());
            image = run.addOutputFileArg(b.fmt("{s}.EFI", .{name}));
        }
        out.addCopyFileToSource(image, b.fmt("{s}/{s}.EFI", .{ dir, name }));
    }

    // ZIG APPS AND GAMES
    const abi = b.createModule(.{ .root_source_file = b.path("src/kernel/abi.zig"), .target = target, .optimize = .ReleaseSmall });
    const zdos = b.createModule(.{ .root_source_file = b.path("apps/zdos/zdos.zig"), .target = target, .optimize = .ReleaseSmall });
    zdos.addImport("abi", abi);
    // The 3D libraries, for GPUTEST:
    const three_d = b.addWriteFiles();
    for ([_][]const u8{ "d3d", "opengl" }) |name| _ = three_d.addCopyDirectory(b.path(b.fmt("libs/{s}", .{name})), name, .{});
    const three_d_root = three_d.add("libs.zig", "pub const dev = @import(\"d3d/device.zig\");\npub const api = @import(\"opengl/api.zig\");\npub const context = @import(\"opengl/context.zig\");\n");
    for ([_][2][]const u8{ .{ "apps", "APPS" }, .{ "games", "GAMES" } }) |folder| {
        for (sourceFiles(b, folder[0])) |source| {
            const stem = std.fs.path.stem(source);
            const is_zig = std.mem.endsWith(u8, source, ".zig");
            const mod = b.createModule(.{
                .root_source_file = if (is_zig) b.path(source) else null,
                .target = target,
                .optimize = modeOf(b, source),
                .red_zone = if (e.arch == .x86_64) false else null,
                .stack_protector = if (is_zig) null else false,
                .unwind_tables = .none, // the linker scripts keep .eh_frame (C++ exceptions)
                // Argon2's std.Thread has no freestanding version:
                .single_threaded = if (is_zig and usesArgon2(stem)) true else null,
            });
            if (is_zig) {
                // The games get apps/zdos as module "zdos":
                mod.addImport("abi", abi);
                if (std.mem.eql(u8, folder[0], "games")) mod.addImport("zdos", zdos);
                if (std.mem.eql(u8, stem, "gputest")) {
                    const libs = b.createModule(.{ .root_source_file = three_d_root });
                    libs.addImport("abi", abi);
                    mod.addImport("libs", libs);
                    mod.addImport("drv", abi);
                }
                // ZWIN of the UEFI edition makes key releases itself:
                if (std.mem.eql(u8, stem, "zwin")) {
                    const edition = b.addOptions();
                    edition.addOption(bool, "uefi", e.platform == .uefi);
                    mod.addOptions("edition", edition);
                }
                // SYS and FDISK of the BIOS edition embed its boot code:
                if (boot_code) |code| {
                    if (std.mem.eql(u8, stem, "sys")) {
                        mod.addAnonymousImport("vbr16.bin", .{ .root_source_file = code.path(b, "vbr16.bin") });
                        mod.addAnonymousImport("vbr32.bin", .{ .root_source_file = code.path(b, "vbr32.bin") });
                        mod.addAnonymousImport("vbrmfs.bin", .{ .root_source_file = code.path(b, "vbrmfs.bin") });
                    }
                    if (std.mem.eql(u8, stem, "fdisk")) {
                        mod.addAnonymousImport("mbr.bin", .{ .root_source_file = code.path(b, "mbr.bin") });
                    }
                }
            } else {
                mod.addCSourceFile(.{ .file = b.path(source), .flags = &.{"-ffreestanding"} });
                mod.addIncludePath(b.path("sdk/src"));
            }
            copying.addTo(mod);
            const exe = b.addExecutable(.{ .name = stem, .root_module = mod });
            exe.entry = .{ .symbol_name = "zdos_entry" };
            exe.pie = true;
            exe.setLinkerScript(b.path(e.linker_script));
            const app = flatApp(b, exe);
            const name = std.ascii.allocUpperString(b.allocator, stem) catch @panic("OOM");
            const to = if (isSystemApp(stem)) "SYSTEM" else folder[1];
            out.addCopyFileToSource(app, b.fmt("{s}/{s}/{s}.APP", .{ dir, to, name }));
        }
    }

    // LIBRARIES (.ZDL) AND DRIVERS (.SYS)
    const drv = b.createModule(.{ .root_source_file = b.path("src/kernel/drv.zig"), .target = target, .optimize = .ReleaseSmall });
    for ([_][3][]const u8{ .{ "libs", "LIBS", "ZDL" }, .{ "sys", "DRIVERS", "SYS" } }) |kind| {
        out.step.dependOn(&b.addRemoveDirTree(b.path(b.fmt("{s}/{s}", .{ dir, kind[1] }))).step);
        for (sourceFiles(b, kind[0])) |source| {
            const stem = std.fs.path.stem(source);
            const is_lib = std.mem.eql(u8, kind[0], "libs");
            if (!is_lib and !hasDriver(e, stem)) continue;
            const mod = b.createModule(.{
                .root_source_file = b.path(source),
                .target = target,
                .optimize = modeOf(b, source),
                .red_zone = if (e.arch == .x86_64) false else null,
                .single_threaded = if (is_lib and std.mem.eql(u8, stem, "zcrypt")) true else null,
            });
            if (is_lib) {
                mod.addImport("abi", abi);
                mod.addImport("zdos", zdos);
                // GDI+'s codecs: the vendored PNG and JPEG ones
                if (std.mem.eql(u8, stem, "gdiplus")) {
                    mod.addImport("zpng", b.createModule(.{ .root_source_file = b.path("apps/vendor/zpng/src/zpng.zig"), .target = target, .optimize = modeOf(b, source) }));
                    mod.addImport("zjpeg", b.createModule(.{ .root_source_file = b.path("apps/vendor/zjpeg/src/root.zig"), .target = target, .optimize = modeOf(b, source) }));
                }
            } else mod.addImport("drv", drv);
            // The messages, shared with P9SRV:
            if (!is_lib and std.mem.eql(u8, stem, "p9")) mod.addImport("wire", b.createModule(.{ .root_source_file = b.path("apps/p9srv/wire.zig") }));
            copying.addTo(mod);
            const exe = b.addExecutable(.{ .name = stem, .root_module = mod });
            exe.entry = if (is_lib) .disabled else .{ .symbol_name = "zdos_driver_init" };
            exe.pie = true;
            const script = std.mem.replaceOwned(u8, b.allocator, e.linker_script, "app-", if (is_lib) "lib-" else "sys-") catch @panic("OOM");
            exe.setLinkerScript(b.path(script));
            const bin = b.addObjCopy(exe.getEmittedBin(), .{ .format = .bin });
            const name = std.ascii.allocUpperString(b.allocator, stem) catch @panic("OOM");
            out.addCopyFileToSource(bin.getOutput(), b.fmt("{s}/{s}/{s}.{s}", .{ dir, kind[1], name, kind[2] }));
        }
    }

    // C APPS (apps/posix, on the C SDK)
    const sdk_sources = [_][]const u8{ "zdos_crt0.c", "zdos_libc.c", "zdos_fs.c", "zdos_posix.c", "zdos_setjmp.c", "zdos_mathl.c", "zdos_math_x87.c", "zdos_wchar.c", "zdos_unix.c", "zdos_regex.c", "zdos_net.c", "zdos_complex.c", "zdos_fenv.c", "zdos_cxx.c", "zdos_tls.c", "zdos_display.c", "zdos_input.c", "zdos_audio.c", "zdos_linux.c", "zdos_kqueue.c", "zdos_fdwatch.c", "zdos_extras.c" };
    const libm_sources = sourceFiles(b, "sdk/src/libm");
    // Pre-included headers by full path, so the build cache follows them:
    const libm_flags = &.{ "-ffreestanding", "-fno-builtin", "-D_IEEE_LIBM", "-D__HAVE_LONG_DOUBLE", "-include", b.pathFromRoot("sdk/compat/sys/cdefs.h"), "-include", b.pathFromRoot("sdk/compat/endian.h"), "-w" };
    const libml_sources = sourceFiles(b, "sdk/src/libml");
    for (sourceFiles(b, "apps/posix")) |source| {
        if (!std.mem.endsWith(u8, source, ".c")) continue;
        const stem = std.fs.path.stem(source);
        const mod = b.createModule(.{
            .target = target,
            .optimize = modeOf(b, source),
            .red_zone = if (e.arch == .x86_64) false else null,
            .stack_protector = false,
            .unwind_tables = .none,
        });
        copying.addTo(mod);
        const flags = &.{ "-ffreestanding", "-fno-builtin" };
        mod.addCSourceFile(.{ .file = b.path(source), .flags = flags });
        for (sdk_sources) |s| mod.addCSourceFile(.{ .file = b.path(b.fmt("sdk/src/{s}", .{s})), .flags = flags });
        for (libm_sources) |s| {
            if (!std.mem.endsWith(u8, s, ".c")) continue;
            if (e.arch == .x86 and x87Replaced(std.fs.path.basename(s))) continue;
            mod.addCSourceFile(.{ .file = b.path(s), .flags = libm_flags });
        }
        for (libml_sources) |s| {
            if (std.mem.endsWith(u8, s, ".c")) mod.addCSourceFile(.{ .file = b.path(s), .flags = flags });
        }
        mod.addIncludePath(b.path("sdk/compat"));
        mod.addIncludePath(b.path("sdk/src"));
        mod.addIncludePath(b.path("sdk/src/libm"));
        const exe = b.addExecutable(.{ .name = stem, .root_module = mod });
        exe.entry = .{ .symbol_name = "zdos_entry" };
        exe.pie = true;
        exe.setLinkerScript(b.path(e.linker_script));
        const app = flatApp(b, exe);
        const name = std.ascii.allocUpperString(b.allocator, stem) catch @panic("OOM");
        out.addCopyFileToSource(app, b.fmt("{s}/APPS/{s}.APP", .{ dir, name }));
    }
    return &out.step;
}

// HELPERS

// ELF -> the flat .APP ZDOS loads. objcopy's file has no permission
// to run, this one has.
fn flatApp(b: *std.Build, exe: *std.Build.Step.Compile) std.Build.LazyPath {
    const flat = b.addObjCopy(exe.getEmittedBin(), .{ .format = .bin });
    const r = b.allocator.create(Runnable) catch @panic("OOM");
    r.* = .{
        .step = std.Build.Step.init(.{ .id = .custom, .name = b.fmt("mode of {s}", .{exe.name}), .owner = b, .makeFn = Runnable.make }),
        .from = flat.getOutput(),
        .file = .{ .step = &r.step },
    };
    r.step.dependOn(&flat.step);
    return .{ .generated = .{ .file = &r.file } };
}

const Runnable = struct {
    step: std.Build.Step,
    from: std.Build.LazyPath,
    file: std.Build.GeneratedFile,

    fn make(step: *std.Build.Step, _: std.Build.Step.MakeOptions) !void {
        const r: *Runnable = @fieldParentPtr("step", step);
        const path = r.from.getPath2(step.owner, step);
        if (std.fs.has_executable_bit) {
            const f = try std.fs.cwd().openFile(path, .{});
            defer f.close();
            try f.chmod(0o755);
        }
        r.file.path = path;
    }
};

// Drivers fast, the rest small, unless the main source file has
// zdos_optimize = .fast or .small (in C: in a comment)
fn modeOf(b: *std.Build, source: []const u8) std.builtin.OptimizeMode {
    const text = b.build_root.handle.readFileAlloc(b.allocator, source, 16 << 20) catch @panic("can't read a source file");
    if (std.mem.indexOf(u8, text, "zdos_optimize = .fast") != null) return .ReleaseFast;
    if (std.mem.indexOf(u8, text, "zdos_optimize = .small") != null) return .ReleaseSmall;
    return if (std.mem.startsWith(u8, source, "sys")) .ReleaseFast else .ReleaseSmall;
}

// Fast memcpy and memmove for small programs: their own copy bytes
const Copying = struct {
    parts: [2]std.Build.LazyPath,

    fn init(b: *std.Build, target: std.Build.ResolvedTarget) Copying {
        return .{ .parts = .{ runtime(b, target, "compiler_rt/memcpy.zig"), runtime(b, target, "compiler_rt/memmove.zig") } };
    }

    fn addTo(c: Copying, m: *std.Build.Module) void {
        for (c.parts) |part| m.addObjectFile(part);
    }
};

// A part of the Zig runtime library, built fast
fn runtime(b: *std.Build, target: std.Build.ResolvedTarget, file: []const u8) std.Build.LazyPath {
    const triple = target.result.zigTriple(b.allocator) catch @panic("OOM");
    // -fno-builtin: no calls of itself; std.Build has no such option:
    const make = b.addSystemCommand(&.{ b.graph.zig_exe, "build-obj", "-target", triple, "-OReleaseFast", "-fno-builtin", "-ffunction-sections", "-fPIC", "-fstrip", "-fno-unwind-tables" });
    if (target.result.cpu.arch == .x86) make.addArg("-mcpu=i686");
    if (target.result.cpu.arch == .x86_64) make.addArg("-mno-red-zone");
    const object = make.addPrefixedOutputFileArg("-femit-bin=", b.fmt("{s}.o", .{std.fs.path.stem(file)}));
    make.addFileArg(.{ .cwd_relative = b.graph.zig_lib_directory.join(b.allocator, &.{file}) catch @panic("OOM") });
    return object;
}

// NetBSD's rint / lrint family, replaced on x86 by zdos_math_x87.c
fn x87Replaced(file: []const u8) bool {
    for ([_][]const u8{ "s_rint.c", "s_rintf.c", "lrint.c", "lrintf.c", "llrint.c", "llrintf.c" }) |name| {
        if (std.mem.eql(u8, file, name)) return true;
    }
    return false;
}

// Programs that use Argon2: std is built single-threaded for them
fn usesArgon2(stem: []const u8) bool {
    for ([_][]const u8{ "login", "logon", "passwd", "adduser", "su", "sudo", "sshd", "sshtest" }) |name| {
        if (std.mem.eql(u8, stem, name)) return true;
    }
    return false;
}

fn hostTool(b: *std.Build, name: []const u8) *std.Build.Step.Compile {
    // libc: localtime_r for the Minix drives' file times (minix.zig)
    const module = b.createModule(.{ .root_source_file = b.path(b.fmt("tools/build/{s}.zig", .{name})), .target = b.graph.host, .optimize = .ReleaseSafe, .link_libc = true });
    module.addImport("zdos_fs", b.createModule(.{ .root_source_file = b.path("src/host_fs.zig"), .target = b.graph.host, .optimize = .ReleaseSafe }));
    module.addImport("mkmfs3", b.createModule(.{ .root_source_file = b.path("tools/disk/mkmfs3-host.zig"), .target = b.graph.host, .optimize = .ReleaseSafe }));
    return b.addExecutable(.{ .name = name, .root_module = module });
}

fn mkmfs3Tool(b: *std.Build) *std.Build.Step {
    const module = b.createModule(.{ .root_source_file = b.path("tools/disk/mkmfs3-host.zig"), .target = b.graph.host, .optimize = .ReleaseSafe });
    const exe = b.addExecutable(.{ .name = "mkmfs3", .root_module = module });
    const copy = b.addUpdateSourceFiles();
    copy.addCopyFileToSource(exe.getEmittedBin(), "build/host/mkmfs3");
    return &copy.step;
}

// Runs every time: it works on build/ directly.
fn runInSources(b: *std.Build, tool: *std.Build.Step.Compile, args: []const []const u8) *std.Build.Step.Run {
    const run = b.addRunArtifact(tool);
    run.addArgs(args);
    run.setCwd(b.path("."));
    run.has_side_effects = true;
    return run;
}

fn sourceFiles(b: *std.Build, folder: []const u8) []const []const u8 {
    var list: std.ArrayListUnmanaged([]const u8) = .{};
    var dir = b.build_root.handle.openDir(folder, .{ .iterate = true }) catch @panic("no source folder");
    defer dir.close();
    var it = dir.iterate();
    while (it.next() catch @panic("can't read a source folder")) |entry| {
        if (entry.kind != .file) continue;
        // zig build test's, not libraries:
        if (std.mem.eql(u8, entry.name, "host_tests.zig") or std.mem.eql(u8, entry.name, "test_util.zig")) continue;
        if (std.mem.endsWith(u8, entry.name, ".zig") or std.mem.endsWith(u8, entry.name, ".c")) {
            list.append(b.allocator, b.pathJoin(&.{ folder, entry.name })) catch @panic("OOM");
        }
    }
    return list.items;
}
