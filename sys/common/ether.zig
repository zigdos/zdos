// What the Ethernet drivers of chips share: registers, the PHY
// (clause 22), the card's address, frames in fixed buffers.
const std = @import("std");
const builtin = @import("builtin");
const drv = @import("drv");
pub const cc = drv.cc;

pub var api: *const drv.Api = undefined;

pub const frame_max = 1514;
pub const buffer_size = 2048;

// REGISTERS: whole words, in order with memory

pub fn rd(a: usize) u32 {
    const v: u32 = switch (builtin.cpu.arch) {
        .aarch64 => asm volatile ("ldr %[v:w], [%[a]]\n dmb sy"
            : [v] "=r" (-> u32),
            : [a] "r" (a),
            : "memory"
        ),
        .riscv64 => @truncate(asm volatile ("lwu %[v], 0(%[a])\n fence iorw, iorw"
            : [v] "=r" (-> u64),
            : [a] "r" (a),
            : "memory"
        )),
        else => @compileError("ARM64 and RISC-V only"),
    };
    return v;
}

pub fn wr(a: usize, v: u32) void {
    barrier();
    switch (builtin.cpu.arch) {
        .aarch64 => asm volatile ("str %[v:w], [%[a]]"
            :
            : [v] "r" (v),
              [a] "r" (a),
            : "memory"
        ),
        .riscv64 => asm volatile ("sw %[v], 0(%[a])"
            :
            : [v] "r" (@as(u64, v)),
              [a] "r" (a),
            : "memory"
        ),
        else => @compileError("ARM64 and RISC-V only"),
    }
}

pub fn change(a: usize, clear: u32, set: u32) void {
    wr(a, rd(a) & ~clear | set);
}

// What the CPU wrote and read before comes before what follows,
// for the device too
pub fn barrier() void {
    if (builtin.cpu.arch == .aarch64) asm volatile ("dsb sy" ::: "memory") else asm volatile ("fence iorw, iorw" ::: "memory");
}

pub fn untilClear(a: usize, bits: u32, ms: u32) bool {
    for (0..ms * 100) |_| {
        if (rd(a) & bits == 0) return true;
        api.delay_us(10);
    }
    return false;
}

// THE DEVICE TREE

pub fn property(dev: *const drv.Device, name: []const u8, buf: []u8) ?[]const u8 {
    if (api.slots * @sizeOf(usize) < @offsetOf(drv.Api, "board_property")) return null;
    const n = api.board_property(dev, name.ptr, name.len, buf.ptr, buf.len);
    return if (n < 0) null else buf[0..@min(@as(usize, @intCast(n)), buf.len)];
}

pub fn has(dev: *const drv.Device, name: []const u8) bool {
    return property(dev, name, &.{}) != null;
}

pub fn cell(dev: *const drv.Device, name: []const u8) ?u32 {
    var b: [4]u8 = undefined;
    const v = property(dev, name, &b) orelse return null;
    return if (v.len == 4) std.mem.readInt(u32, &b, .big) else null;
}

// The card's address: the firmware's, in the tree or left in
// the card (`left`), else one made up
pub fn address(dev: *const drv.Device, left: [6]u8) [6]u8 {
    var mac: [6]u8 = undefined;
    for ([_][]const u8{ "local-mac-address", "mac-address" }) |name| {
        const v = property(dev, name, &mac) orelse continue;
        if (v.len == 6 and good(mac)) return mac;
    }
    if (good(left)) return left;
    const now = api.now();
    const seed = std.hash.Murmur2_32.hashUint64(@as(u64, @bitCast(now.sec)) << 30 ^ now.nsec ^ dev.bars[0]);
    mac = .{ 0x02, 0x5A, undefined, undefined, undefined, undefined }; // locally given
    std.mem.writeInt(u32, mac[2..6], seed, .big);
    return mac;
}

fn good(mac: [6]u8) bool {
    return mac[0] & 1 == 0 and !std.mem.allEqual(u8, &mac, 0);
}

// THE PHY

pub const Link = struct { up: bool = false, speed: u32 = 0, full: bool = false };

pub const Phy = struct {
    base: usize, // the MAC's registers
    read: *const fn (base: usize, phy: u5, reg: u5) u16,
    write: *const fn (base: usize, phy: u5, reg: u5, v: u16) void,
    at: u5 = 0,
    id: u32 = 0,
    invert: [3]bool = @splat(false), // the transmit clock at 10, 100, 1000 Mbit/s
    adjust: bool = false,
    link: Link = .{},
    looked: u64 = 0,

    fn get(self: *const Phy, reg: u5) u16 {
        return self.read(self.base, self.at, reg);
    }

    fn set(self: *const Phy, reg: u5, v: u16) void {
        self.write(self.base, self.at, reg, v);
    }

    // Found, its clock delays as the tree wants (`mode` where
    // there is none), negotiating anew
    pub fn start(self: *Phy, dev: *const drv.Device, mode: []const u8) bool {
        if (!self.find(dev)) return false;
        var buf: [16]u8 = undefined;
        const m = std.mem.sliceTo(property(dev, "phy-mode", &buf) orelse mode, 0);
        const both = std.mem.eql(u8, m, "rgmii-id");
        const receive = both or std.mem.eql(u8, m, "rgmii-rxid");
        const send = both or std.mem.eql(u8, m, "rgmii-txid");
        const broadcom = self.id >> 16 == 0x600D;
        if (broadcom) self.reset();
        if (broadcom) self.startBroadcom(receive, send);
        if (self.id & ~@as(u32, 0xF) == 0x001C_C910) self.startRealtek(receive, send);
        if (self.id == 0x0000_011A or self.id & ~@as(u32, 0xFF) == 0x4F51_E900) self.startMotorcomm(dev, receive, send);
        if (!broadcom) self.reset();
        self.set(0, 1 << 12 | 1 << 9); // negotiate
        return true;
    }

    fn find(self: *Phy, dev: *const drv.Device) bool {
        if (cell(dev, "phy/reg")) |n| if (n < 32 and self.answers(@intCast(n))) return true;
        for (0..32) |i| if (self.answers(@intCast(i))) return true;
        return false;
    }

    fn answers(self: *Phy, at: u5) bool {
        self.at = at;
        const high = self.get(2);
        const low = self.get(3);
        self.id = @as(u32, high) << 16 | low;
        return self.id != 0 and self.id != 0xFFFF_FFFF;
    }

    fn reset(self: *Phy) void {
        self.set(0, 1 << 15);
        for (0..50) |_| {
            api.delay_us(10_000);
            if (self.get(0) & 1 << 15 == 0) return;
        }
    }

    // BCM54xx: shadow registers behind 0x18 and 0x1C
    fn startBroadcom(self: *Phy, receive: bool, send: bool) void {
        self.set(0x18, 0x7007);
        const misc = self.get(0x18) & 0x7EF8;
        self.set(0x18, 1 << 15 | 7 | misc | bit(receive, 8));
        self.set(0x1C, 3 << 10);
        const clock = self.get(0x1C) & 0x1FF;
        self.set(0x1C, 1 << 15 | 3 << 10 | clock | bit(send, 9));
    }

    // RTL8211F: page 0xD08
    fn startRealtek(self: *Phy, receive: bool, send: bool) void {
        const page = self.get(0x1F);
        self.set(0x1F, 0xD08);
        self.set(0x11, self.get(0x11) & ~@as(u16, 1 << 8) | bit(send, 8));
        self.set(0x15, self.get(0x15) & ~@as(u16, 1 << 3) | bit(receive, 3));
        self.set(0x1F, page);
    }

    // YT8521 and YT8531: registers behind 0x1E
    fn startMotorcomm(self: *Phy, dev: *const drv.Device, receive: bool, send: bool) void {
        var in = if (receive) cell(dev, "phy/rx-internal-delay-ps") orelse 1950 else 0;
        const out = if (send) cell(dev, "phy/tx-internal-delay-ps") orelse 1950 else 0;
        const far = in >= 1900 and (in - 1900) % 150 == 0; // a fixed step of 1.9 ns
        if (far) in -= 1900;
        _ = self.extended(0xA001, 1 << 8, bit(far, 8));
        _ = self.extended(0xA003, 0xF << 10 | 0xF, steps(in) << 10 | steps(out));
        self.adjust = has(dev, "phy/motorcomm,tx-clk-adj-enabled");
        for (&self.invert, [_][]const u8{ "10", "100", "1000" }) |*v, speed| {
            var name: [40]u8 = undefined;
            v.* = has(dev, std.fmt.bufPrint(&name, "phy/motorcomm,tx-clk-{s}-inverted", .{speed}) catch unreachable);
        }
        if (self.id == 0x0000_011A) return;
        // How hard the YT8531 drives its lines, by their voltage
        const low = self.extended(0xA001, 0, 0) >> 4 & 3 >= 2;
        if (strength(dev, "phy/motorcomm,rx-clk-drv-microamp", low)) |s| _ = self.extended(0xA010, 7 << 13, s << 13);
        if (strength(dev, "phy/motorcomm,rx-data-drv-microamp", low)) |s| _ = self.extended(0xA010, 1 << 12 | 3 << 4, s >> 2 << 12 | (s & 3) << 4);
    }

    fn extended(self: *Phy, reg: u16, clear: u16, set_: u16) u16 {
        self.set(0x1E, reg);
        const v = self.get(0x1F) & ~clear | set_;
        if (clear != 0) self.set(0x1F, v);
        return v;
    }

    // Twice a second, from link_up: true if it changed
    pub fn look(self: *Phy) bool {
        const now = api.millis();
        if (now -% self.looked < 500) return false;
        self.looked = now;
        const was = self.link;
        _ = self.get(1); // a lost link stays until read
        self.link = if (self.get(1) & (1 << 2 | 1 << 5) == 1 << 2 | 1 << 5) self.negotiated() else .{};
        if (std.meta.eql(was, self.link)) return false;
        if (self.link.up and self.adjust) {
            const i: usize = if (self.link.speed == 1000) 2 else if (self.link.speed == 100) 1 else 0;
            _ = self.extended(0xA003, 1 << 14, bit(self.invert[i], 14));
        }
        return true;
    }

    fn negotiated(self: *Phy) Link {
        const fast = self.get(9) << 2 & self.get(10); // ours and theirs
        if (fast & 3 << 10 != 0) return .{ .up = true, .speed = 1000, .full = fast & 1 << 11 != 0 };
        const both = self.get(4) & self.get(5);
        if (both & 3 << 7 != 0) return .{ .up = true, .speed = 100, .full = both & 1 << 8 != 0 };
        return .{ .up = true, .speed = 10, .full = both & 1 << 6 != 0 };
    }
};

fn bit(on: bool, n: u4) u16 {
    return @as(u16, @intFromBool(on)) << n;
}

fn steps(ps: u32) u16 {
    return @intCast(@min((ps + 75) / 150, 15));
}

fn strength(dev: *const drv.Device, name: []const u8, low: bool) ?u16 {
    const at_1800 = [_]u16{ 1200, 2100, 2700, 2910, 3110, 3600, 3970, 4350 };
    const at_3300 = [_]u16{ 3070, 4080, 4370, 4680, 5020, 5450, 5740, 6140 };
    const wanted = cell(dev, name) orelse return null;
    for (if (low) at_1800 else at_3300, 0..) |ua, i| if (ua == wanted) return @intCast(i);
    return null;
}

// THE CARD

pub fn cardOf(mac: [6]u8, name: []const u8, ctx: *anyopaque, f: struct {
    send: *const fn (?*anyopaque, [*]const u8, usize) callconv(cc) bool,
    receive: *const fn (?*anyopaque, [*]u8, usize) callconv(cc) isize,
    link_up: *const fn (?*anyopaque) callconv(cc) bool,
}) drv.NetCard {
    var c: drv.NetCard = .{ .ctx = ctx, .mac = mac, .name_len = @intCast(name.len), .name = @splat(0), .send = f.send, .receive = f.receive, .link_up = f.link_up };
    @memcpy(c.name[0..name.len], name);
    return c;
}

pub fn register(card: *const drv.NetCard, dev: *const drv.Device, control: drv.NetControl, on: drv.NetPromiscuous) bool {
    if (!api.register_net(card)) return false;
    _ = api.net_interrupts(card, dev, control);
    _ = api.net_promiscuous(card, on);
    return true;
}

pub fn log(comptime fmt: []const u8, args: anytype) void {
    var line: [96]u8 = undefined;
    const text = std.fmt.bufPrint(&line, fmt, args) catch return;
    api.log(text.ptr, text.len);
}

// A frame into a buffer, short ones padded: its length there
pub fn fill(buffer: [*]u8, frame: []const u8) u32 {
    const n = @max(frame.len, 60);
    @memcpy(buffer[0..frame.len], frame);
    @memset(buffer[frame.len..n], 0);
    return @intCast(n);
}
