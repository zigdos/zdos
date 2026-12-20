// Allwinner D1: its SD card controllers. They run from the
// 24 MHz crystal: no PLL to set.
const fdt = @import("../fdt.zig");
const clock = @import("../clock.zig");
const memory = @import("../memory.zig");
const sd = @import("../../../drivers/sd/card.zig");
const sunxi = @import("../../../drivers/sd/sunxi.zig");
const soc = @import("soc.zig");

pub fn stopWatchdog(n: *const fdt.Node) void {
    const r = n.reg() orelse return;
    memory.addDevice(r.start & ~@as(u64, 4095), 4096);
    const mode: usize = @intCast(r.start + 0x18);
    const was = soc.read(mode);
    if (was & 1 != 0) soc.write(mode, 0x16AA << 16 | was & 0xFFFE); // a key above
}

var hosts: [3]sunxi.SunxiMmc = undefined;
var count: usize = 0;

pub fn startCard(_: *const fdt.Node, base: usize) sd.Error!sd.Host {
    const unit = soc.tree.?.baseLike("allwinner,sun20i-d1-ccu") orelse return error.Failed;
    const i = (base - 0x402_0000) / 0x1000; // which of them
    if (i > 2 or count == hosts.len) return error.NoCard;
    memory.addDevice(unit, 4096);
    const bit = @as(u32, 1) << @intCast(i);
    soc.change(unit + 0x84C, 0, bit << 16 | bit); // out of reset, its bus clock
    const h = &hosts[count];
    count += 1;
    h.* = .{ .base = base, .module_clock = unit + 0x830 + 4 * i };
    clock.delayUs(100);
    return h.init();
}
