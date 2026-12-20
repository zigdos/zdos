// The RISC-V entry of both UEFI-started editions. Zig 0.14 links
// no PE files for RISC-V: the kernel is a freestanding ELF file
// (kernel.ld) that tools/build/elf2efi.zig makes a UEFI
// application, so Zig's own UEFI start code is missing.
const std = @import("std");
const uefi = std.os.uefi;

// Floating point on (sstatus.FS), round to nearest, no flags
comptime {
    asm (
        \\.text
        \\.balign 4
        \\.globl zdos_efi_start
        \\zdos_efi_start:
        \\    li t0, 0x6000
        \\    csrs sstatus, t0
        \\    fscsr zero
        \\    tail zdos_efi_main
    );
}

export fn zdos_efi_main(handle: uefi.Handle, table: *uefi.tables.SystemTable) callconv(.c) noreturn {
    uefi.handle = handle;
    uefi.system_table = table;
    @import("root").main();
}

// The UEFI edition's panic: on the firmware's console, then
// back to the firmware
pub fn panic(msg: []const u8, _: ?usize) noreturn {
    const st = uefi.system_table;
    var text: [512]u16 = undefined;
    const room = @min(msg.len, text.len - 3);
    const n = std.unicode.utf8ToUtf16Le(&text, msg[0..room]) catch 0;
    text[n..][0..3].* = .{ '\r', '\n', 0 };
    if (st.con_out) |out| _ = out.outputString(text[0 .. n + 2 :0]);
    if (st.boot_services) |bs| _ = bs.exit(uefi.handle, .aborted, 0, null);
    while (true) asm volatile ("wfi");
}
