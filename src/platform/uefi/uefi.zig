// Platform backend on UEFI firmware (see platform.zig).
// ExitBootServices is never called: the
// firmware's drivers keep running the hardware.
const std = @import("std");
const uefi = std.os.uefi;
const builtin = @import("builtin");
const x86_cpu = @import("../../arch/x86_cpu.zig");

pub const console = @import("console.zig");
pub const storage = @import("storage.zig");
pub const memory = @import("memory.zig");
pub const clock = @import("clock.zig");
pub const graphics = @import("graphics.zig");
pub const boot = @import("boot.zig");
pub const disk = @import("rawdisk.zig");
// Other CPU cores, through the firmware (platform.cores)
pub const cores = @import("cores.zig");
// The network card, through the firmware (platform.net)
pub const net = @import("net.zig");
// Tasks switch only inside ZDOS (platform.switching)
pub const switching = @import("switching.zig");
const screen_mode = @import("screen_mode.zig");
// Devices for .SYS drivers (kernel/drivers.zig)
pub const own_drivers = struct {
    pub const scan = @import("pci.zig").scan;
    // The firmware mapped it:
    pub fn mapDevice(_: u64, _: u64) bool {
        return true;
    }
};

pub const name = "UEFI";
pub const config = @import("config.zig");
const efi_random = @import("../efi_random.zig");
pub const firmwareRandom = efi_random.get;
const riscv = builtin.cpu.arch == .riscv64;
pub const cpu_features = if (riscv) @import("../vector_riscv64.zig") else struct {};

pub const power = struct {
    pub fn shutdown() noreturn {
        uefi.system_table.runtime_services.resetSystem(.reset_shutdown, .success, 0, null);
    }

    pub fn restart() noreturn {
        uefi.system_table.runtime_services.resetSystem(.reset_cold, .success, 0, null);
    }
};

pub fn init() void {
    // AVX for programs; tasks switch only inside calls, which
    // keep no AVX registers, so nothing more is saved:
    if (builtin.cpu.arch == .x86_64) _ = x86_cpu.enableAvx();
    if (riscv) cpu_features.useHere();
    efi_random.capture();
    console.init();
    // The firmware resets the machine after 5
    // minutes unless the watchdog is disabled
    _ = uefi.system_table.boot_services.?.setWatchdogTimer(0, 0, 0, null);
    storage.init();
    clock.init();
}

// After SYSTEM.CFG, before FONT= sizes the text to the screen
pub fn configure(get: *const fn (name: []const u8) ?[]const u8) void {
    const value = get("RESOLUTION") orelse return;
    const g = console.gop() orelse return;
    screen_mode.record(g);
    screen_mode.apply(g, value) catch |err| screen_mode.report(value, err, &console.write);
}
