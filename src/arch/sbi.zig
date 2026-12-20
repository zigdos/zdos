// The RISC-V supervisor binary interface (SBI): calls to the
// machine-mode firmware under UEFI and ZDOS.
const Result = struct { err: i64, value: u64 };

const success = 0;

pub const Extension = enum(u64) {
    base = 0x10,
    time = 0x54494D45,
    ipi = 0x735049,
    remote_fence = 0x52464E43,
    harts = 0x48534D,
    console = 0x4442434E,
};

// Arguments from a0, the function in a6, the extension in a7;
// only a0 and a1 change.
fn call(ext: Extension, func: u64, a: [3]u64) Result {
    var value: u64 = undefined;
    const err = asm volatile ("ecall"
        : [err] "={x10}" (-> i64),
          [value] "={x11}" (value),
        : [a0] "{x10}" (a[0]),
          [a1] "{x11}" (a[1]),
          [a2] "{x12}" (a[2]),
          [func] "{x16}" (func),
          [ext] "{x17}" (@intFromEnum(ext)),
        : "memory"
    );
    return .{ .err = err, .value = value };
}

pub fn has(ext: Extension) bool {
    const r = call(.base, 3, .{ @intFromEnum(ext), 0, 0 });
    return r.err == success and r.value != 0;
}

// THE CPU: vendor and architecture IDs

pub fn vendorId() u64 {
    return call(.base, 4, .{ 0, 0, 0 }).value;
}

pub fn archId() u64 {
    return call(.base, 5, .{ 0, 0, 0 }).value;
}

pub fn implementationId() u64 {
    return call(.base, 6, .{ 0, 0, 0 }).value;
}

// TIMER AND HARTS

// The timer interrupt once the counter reaches `at`; the
// pending one ends.
pub fn setTimer(at: u64) void {
    _ = call(.time, 0, .{ at, 0, 0 });
}

// A software interrupt on one hart
pub fn sendIpi(hart: u64) void {
    _ = call(.ipi, 0, .{ 1, hart, 0 });
}

// fence.i on every running hart (a mask base of -1: all)
pub fn fenceCodeEverywhere() void {
    _ = call(.remote_fence, 0, .{ 0, ~@as(u64, 0), 0 });
}

// `hart` starts at `entry` with translation and interrupts off,
// its number in a0 and arg in a1.
pub fn startHart(hart: u64, entry: usize, arg: usize) bool {
    return call(.harts, 0, .{ hart, entry, arg }).err == success;
}

pub fn hartRuns(hart: u64) bool {
    const r = call(.harts, 2, .{ hart, 0, 0 });
    return r.err == success and r.value == 0;
}

// DEBUG CONSOLE

pub fn consolePut(c: u8) void {
    _ = call(.console, 2, .{ c, 0, 0 });
}

pub fn consoleGet() ?u8 {
    var c: u8 = 0;
    const r = call(.console, 1, .{ 1, @intFromPtr(&c), 0 });
    if (r.err != success or r.value == 0) return null;
    return @as(*volatile u8, &c).*;
}
